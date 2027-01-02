import {
  ActionError,
  defineAction,
  defineActions,
  type ActionContext,
} from "@spacestead/app-sdk";
import { z } from "zod";

/**
 * Homelab Monitor — showcase for per-app secrets + refresh/webhook-style checks.
 *
 * Seeded services have no URL and run in clearly-labelled simulated mode, so
 * the app works offline. Give a service a real http(s) URL (addService /
 * updateServiceUrl) and refreshChecks will fetch it with a short timeout.
 * If the SPACESTEAD_SECRET_MONITOR_TOKEN app secret is configured it is sent
 * as an `Authorization: Bearer …` header; its value is never returned to the
 * client — only the `secretConfigured` boolean is.
 */

const statusEnum = z.enum(["up", "degraded", "down"]);
type Status = z.output<typeof statusEnum>;

const historyPointSchema = z.object({
  checkedAt: z.string(),
  status: statusEnum,
  latencyMs: z.number().int().nonnegative().nullable(),
});

const serviceSchema = z.object({
  id: z.number().int(),
  name: z.string(),
  description: z.string(),
  url: z.string().nullable(),
  simulated: z.boolean(),
  status: statusEnum,
  latencyMs: z.number().int().nonnegative().nullable(),
  uptimePct: z.number().min(0).max(100),
  lastCheckedAt: z.string().nullable(),
  message: z.string(),
  history: z.array(historyPointSchema),
});

const eventSchema = z.object({
  id: z.number().int(),
  createdAt: z.string(),
  level: z.enum(["info", "warning", "critical"]),
  serviceName: z.string(),
  message: z.string(),
});

const statusSchema = z.object({
  generatedAt: z.string(),
  /** True while any service is still on simulated demo data. */
  simulatedDemo: z.boolean(),
  /** Whether the monitor-token app secret is set. Never the value itself. */
  secretConfigured: z.boolean(),
  monitorUrl: z.string(),
  summary: z.object({
    total: z.number().int().nonnegative(),
    up: z.number().int().nonnegative(),
    degraded: z.number().int().nonnegative(),
    down: z.number().int().nonnegative(),
    avgLatencyMs: z.number().int().nonnegative().nullable(),
    overallUptimePct: z.number().min(0).max(100),
  }),
  services: z.array(serviceSchema),
  events: z.array(eventSchema),
});

type StatusPayload = z.output<typeof statusSchema>;

const refreshSchema = statusSchema.extend({
  checked: z.number().int().nonnegative(),
  realChecks: z.number().int().nonnegative(),
  simulatedChecks: z.number().int().nonnegative(),
});

/** Empty string clears the URL; anything else must be a real http(s) URL. */
const urlInput = z
  .string()
  .trim()
  .max(500)
  .refine((value) => {
    if (value === "") return true;
    try {
      const parsed = new URL(value);
      return parsed.protocol === "http:" || parsed.protocol === "https:";
    } catch {
      return false;
    }
  }, "Enter a valid http(s) URL, or leave it blank for simulated mode");

interface ServiceRow {
  id: number;
  name: string;
  description: string;
  url: string | null;
  simulated: number;
  demo_status: Status;
  base_latency_ms: number;
}

interface CheckRow {
  service_id: number;
  checked_at: string;
  status: Status;
  latency_ms: number | null;
  message: string;
}

const SEED_SERVICES: Array<{
  name: string;
  description: string;
  demoStatus: Status;
  baseLatencyMs: number;
}> = [
  { name: "Unraid Dashboard", description: "NAS & Docker host", demoStatus: "up", baseLatencyMs: 18 },
  { name: "Plex Media Server", description: "Movies & TV streaming", demoStatus: "up", baseLatencyMs: 24 },
  { name: "Home Assistant", description: "Lights, sensors & automations", demoStatus: "up", baseLatencyMs: 9 },
  { name: "Pi-hole DNS", description: "Network-wide ad blocking", demoStatus: "degraded", baseLatencyMs: 86 },
  { name: "Nextcloud", description: "Files & photo sync", demoStatus: "up", baseLatencyMs: 41 },
  { name: "Photo Backup", description: "Nightly offsite backup job", demoStatus: "down", baseLatencyMs: 55 },
];

function secretToken(): string | null {
  const token = process.env.SPACESTEAD_SECRET_MONITOR_TOKEN;
  return token && token.trim() !== "" ? token : null;
}

function minutesAgo(now: number, minutes: number): string {
  return new Date(now - minutes * 60_000).toISOString();
}

/** Deterministic 0..1 wobble so seeded history looks organic but stable. */
function wobble(seed: number): number {
  const x = Math.sin(seed * 127.1 + 311.7) * 43_758.5453;
  return x - Math.floor(x);
}

function seedCheck(
  serviceIndex: number,
  demoStatus: Status,
  baseLatencyMs: number,
  hoursAgo: number,
): { status: Status; latencyMs: number | null; message: string } {
  const jitter = 0.7 + wobble(serviceIndex * 100 + hoursAgo) * 0.7;
  if (demoStatus === "down") {
    if (hoursAgo <= 2) {
      return { status: "down", latencyMs: null, message: "Simulated check: no response (timeout)" };
    }
    if (hoursAgo === 9) {
      return {
        status: "degraded",
        latencyMs: Math.round(baseLatencyMs * 4.2),
        message: "Simulated check: slow response",
      };
    }
    return { status: "up", latencyMs: Math.round(baseLatencyMs * jitter), message: "Simulated check: OK" };
  }
  if (demoStatus === "degraded") {
    if (hoursAgo % 4 === 0) {
      return {
        status: "degraded",
        latencyMs: Math.round(baseLatencyMs * (1.6 + jitter * 0.5)),
        message: "Simulated check: elevated latency",
      };
    }
    return { status: "up", latencyMs: Math.round(baseLatencyMs * jitter), message: "Simulated check: OK" };
  }
  if (hoursAgo === 14 && serviceIndex % 2 === 0) {
    return {
      status: "degraded",
      latencyMs: Math.round(baseLatencyMs * 5),
      message: "Simulated check: latency spike",
    };
  }
  return { status: "up", latencyMs: Math.round(baseLatencyMs * jitter), message: "Simulated check: OK" };
}

function ensureDb(ctx: ActionContext): void {
  const db = ctx.db();
  db.exec(`
    CREATE TABLE IF NOT EXISTS services (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      description TEXT NOT NULL DEFAULT '',
      url TEXT,
      simulated INTEGER NOT NULL DEFAULT 1,
      demo_status TEXT NOT NULL DEFAULT 'up',
      base_latency_ms INTEGER NOT NULL DEFAULT 40,
      sort_order INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS checks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      service_id INTEGER NOT NULL REFERENCES services(id),
      checked_at TEXT NOT NULL,
      status TEXT NOT NULL,
      latency_ms INTEGER,
      simulated INTEGER NOT NULL DEFAULT 1,
      message TEXT NOT NULL DEFAULT ''
    );
    CREATE INDEX IF NOT EXISTS checks_service_time ON checks (service_id, checked_at);
    CREATE TABLE IF NOT EXISTS events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      created_at TEXT NOT NULL,
      level TEXT NOT NULL DEFAULT 'info',
      service_name TEXT NOT NULL DEFAULT '',
      message TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS settings (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      monitor_url TEXT NOT NULL DEFAULT ''
    );
    INSERT OR IGNORE INTO settings (id, monitor_url) VALUES (1, '');
  `);

  const existing = db.query("SELECT COUNT(*) AS n FROM services").get() as { n: number };
  if (existing.n > 0) return; // Idempotent: seed demo data exactly once.

  const now = Date.now();
  const insertService = db.query(
    `INSERT INTO services (name, description, url, simulated, demo_status, base_latency_ms, sort_order)
     VALUES (?, ?, NULL, 1, ?, ?, ?)`,
  );
  const insertCheck = db.query(
    `INSERT INTO checks (service_id, checked_at, status, latency_ms, simulated, message)
     VALUES (?, ?, ?, ?, 1, ?)`,
  );
  const insertEvent = db.query(
    "INSERT INTO events (created_at, level, service_name, message) VALUES (?, ?, ?, ?)",
  );

  const seed = db.transaction(() => {
    SEED_SERVICES.forEach((service, index) => {
      const result = insertService.run(
        service.name,
        service.description,
        service.demoStatus,
        service.baseLatencyMs,
        index,
      );
      const serviceId = Number(result.lastInsertRowid);
      // 24 hourly checks, most recent a few minutes ago, relative to now.
      for (let hoursAgo = 23; hoursAgo >= 0; hoursAgo--) {
        const check = seedCheck(index, service.demoStatus, service.baseLatencyMs, hoursAgo);
        insertCheck.run(
          serviceId,
          minutesAgo(now, hoursAgo * 60 + 4 + index * 2),
          check.status,
          check.latencyMs,
          check.message,
        );
      }
    });

    const events: Array<[number, string, string, string]> = [
      [18, "critical", "Photo Backup", "No response for 3 consecutive checks — last successful backup was yesterday."],
      [42, "warning", "Pi-hole DNS", "Latency above 140 ms; upstream resolver looks slow."],
      [185, "info", "Nextcloud", "Recovered after a brief latency spike during photo sync."],
      [320, "warning", "Pi-hole DNS", "Degraded: query latency 2× the usual baseline."],
      [540, "info", "Plex Media Server", "Transcoder warmed up; playback checks passing."],
      [900, "info", "Unraid Dashboard", "Array parity check finished with no errors."],
    ];
    for (const [ago, level, serviceName, message] of events) {
      insertEvent.run(minutesAgo(now, ago), level, serviceName, message);
    }
  });
  seed();
}

function round1(value: number): number {
  return Math.round(value * 10) / 10;
}

function readStatus(ctx: ActionContext): StatusPayload {
  ensureDb(ctx);
  const db = ctx.db();

  const settings = db.query("SELECT monitor_url FROM settings WHERE id = 1").get() as {
    monitor_url: string;
  };
  const serviceRows = db
    .query(
      `SELECT id, name, description, url, simulated, demo_status, base_latency_ms
       FROM services ORDER BY sort_order, id`,
    )
    .all() as ServiceRow[];

  let totalChecks = 0;
  let nonDownChecks = 0;

  const services = serviceRows.map((row) => {
    const checks = db
      .query(
        `SELECT service_id, checked_at, status, latency_ms, message
         FROM checks WHERE service_id = ? ORDER BY checked_at DESC, id DESC LIMIT 24`,
      )
      .all(row.id) as CheckRow[];
    const latest = checks[0];
    const uptimePct =
      checks.length === 0
        ? 100
        : round1((checks.filter((c) => c.status !== "down").length / checks.length) * 100);
    totalChecks += checks.length;
    nonDownChecks += checks.filter((c) => c.status !== "down").length;

    return {
      id: row.id,
      name: row.name,
      description: row.description,
      url: row.url,
      simulated: row.simulated === 1,
      status: latest?.status ?? row.demo_status,
      latencyMs: latest?.latency_ms ?? null,
      uptimePct,
      lastCheckedAt: latest?.checked_at ?? null,
      message: latest?.message ?? "No checks recorded yet",
      history: [...checks].reverse().map((c) => ({
        checkedAt: c.checked_at,
        status: c.status,
        latencyMs: c.latency_ms,
      })),
    };
  });

  const latencies = services
    .map((s) => s.latencyMs)
    .filter((value): value is number => value !== null);

  const events = (
    db
      .query(
        "SELECT id, created_at, level, service_name, message FROM events ORDER BY created_at DESC, id DESC LIMIT 12",
      )
      .all() as Array<{
      id: number;
      created_at: string;
      level: "info" | "warning" | "critical";
      service_name: string;
      message: string;
    }>
  ).map((row) => ({
    id: row.id,
    createdAt: row.created_at,
    level: row.level,
    serviceName: row.service_name,
    message: row.message,
  }));

  return {
    generatedAt: new Date().toISOString(),
    simulatedDemo: services.some((s) => s.simulated),
    secretConfigured: secretToken() !== null,
    monitorUrl: settings.monitor_url,
    summary: {
      total: services.length,
      up: services.filter((s) => s.status === "up").length,
      degraded: services.filter((s) => s.status === "degraded").length,
      down: services.filter((s) => s.status === "down").length,
      avgLatencyMs:
        latencies.length === 0
          ? null
          : Math.round(latencies.reduce((sum, v) => sum + v, 0) / latencies.length),
      overallUptimePct:
        totalChecks === 0 ? 100 : round1((nonDownChecks / totalChecks) * 100),
    },
    services,
    events,
  };
}

function simulatedResult(service: ServiceRow): {
  status: Status;
  latencyMs: number | null;
  message: string;
} {
  if (service.demo_status === "down") {
    return { status: "down", latencyMs: null, message: "Simulated check: no response (timeout)" };
  }
  const jitter = 0.75 + wobble(service.id * 977 + Math.floor(Date.now() / 60_000)) * 0.6;
  const latencyMs = Math.max(1, Math.round(service.base_latency_ms * jitter));
  if (service.demo_status === "degraded") {
    return {
      status: "degraded",
      latencyMs: Math.round(latencyMs * 1.8),
      message: "Simulated check: elevated latency",
    };
  }
  return { status: "up", latencyMs, message: "Simulated check: OK" };
}

async function realResult(
  service: ServiceRow,
): Promise<{ status: Status; latencyMs: number | null; message: string }> {
  const token = secretToken();
  const started = Date.now();
  try {
    const response = await fetch(service.url!, {
      method: "GET",
      redirect: "follow",
      signal: AbortSignal.timeout(2500),
      headers: {
        accept: "text/html,application/json,*/*",
        ...(token ? { authorization: `Bearer ${token}` } : {}),
      },
    });
    const latencyMs = Date.now() - started;
    // Drain/cancel the body so the connection is released promptly.
    await response.body?.cancel().catch(() => undefined);
    if (response.ok) {
      return latencyMs > 800
        ? { status: "degraded", latencyMs, message: `HTTP ${response.status} in ${latencyMs} ms (slow)` }
        : { status: "up", latencyMs, message: `HTTP ${response.status} in ${latencyMs} ms` };
    }
    return {
      status: response.status >= 500 ? "down" : "degraded",
      latencyMs,
      message: `HTTP ${response.status} in ${latencyMs} ms`,
    };
  } catch (caught) {
    const detail =
      caught instanceof Error
        ? caught.name === "TimeoutError" || caught.name === "AbortError"
          ? "timed out after 2.5 s"
          : caught.message.slice(0, 120)
        : "request failed";
    return { status: "down", latencyMs: null, message: `Check failed: ${detail}` };
  }
}

export const actions = defineActions({
  getStatus: defineAction({
    description:
      "Read service status cards, latency history, event log, monitor URL and whether the monitor-token secret is configured (boolean only)",
    input: z.object({}),
    output: statusSchema,
    handler: (_args, ctx) => readStatus(ctx),
  }),

  refreshChecks: defineAction({
    description:
      "Run a check for every service now: real fetch (2.5 s timeout, Bearer secret if configured) for services with a URL, simulated result otherwise",
    input: z.object({
      forceSimulated: z.boolean().default(false),
    }),
    output: refreshSchema,
    handler: async ({ forceSimulated }, ctx) => {
      ensureDb(ctx);
      const db = ctx.db();
      const serviceRows = db
        .query(
          `SELECT id, name, description, url, simulated, demo_status, base_latency_ms
           FROM services ORDER BY sort_order, id`,
        )
        .all() as ServiceRow[];

      let realChecks = 0;
      let simulatedChecks = 0;
      const checkedAt = new Date().toISOString();

      for (const service of serviceRows) {
        const previous = db
          .query(
            "SELECT status FROM checks WHERE service_id = ? ORDER BY checked_at DESC, id DESC LIMIT 1",
          )
          .get(service.id) as { status: Status } | null;

        const useReal = !forceSimulated && !service.simulated && service.url !== null;
        const result = useReal ? await realResult(service) : simulatedResult(service);
        if (useReal) realChecks++;
        else simulatedChecks++;

        db.query(
          `INSERT INTO checks (service_id, checked_at, status, latency_ms, simulated, message)
           VALUES (?, ?, ?, ?, ?, ?)`,
        ).run(service.id, checkedAt, result.status, result.latencyMs, useReal ? 0 : 1, result.message);

        if (result.status !== "up" || (previous && previous.status !== "up")) {
          const level =
            result.status === "down" ? "critical" : result.status === "degraded" ? "warning" : "info";
          const message =
            result.status === "up"
              ? `Recovered — ${result.message}`
              : `${result.status === "down" ? "Down" : "Degraded"} — ${result.message}`;
          db.query(
            "INSERT INTO events (created_at, level, service_name, message) VALUES (?, ?, ?, ?)",
          ).run(checkedAt, level, service.name, message);
        }
      }

      return {
        ...readStatus(ctx),
        checked: serviceRows.length,
        realChecks,
        simulatedChecks,
      };
    },
  }),

  addService: defineAction({
    description:
      "Add a service to monitor; with a URL it gets real checks, without one it stays simulated",
    input: z.object({
      name: z.string().trim().min(1).max(60),
      description: z.string().trim().max(120).default(""),
      url: urlInput.default(""),
    }),
    output: statusSchema,
    handler: ({ name, description, url }, ctx) => {
      ensureDb(ctx);
      const db = ctx.db();
      const duplicate = db.query("SELECT id FROM services WHERE name = ?").get(name);
      if (duplicate) {
        throw new ActionError("conflict", `A service named "${name}" already exists`, {
          status: 409,
        });
      }
      const nextOrder = db
        .query("SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM services")
        .get() as { n: number };
      const result = db
        .query(
          `INSERT INTO services (name, description, url, simulated, demo_status, base_latency_ms, sort_order)
           VALUES (?, ?, ?, ?, 'up', 40, ?)`,
        )
        .run(name, description, url === "" ? null : url, url === "" ? 1 : 0, nextOrder.n);
      const serviceId = Number(result.lastInsertRowid);
      db.query(
        `INSERT INTO checks (service_id, checked_at, status, latency_ms, simulated, message)
         VALUES (?, ?, 'up', ?, ?, ?)`,
      ).run(
        serviceId,
        new Date().toISOString(),
        url === "" ? 40 : null,
        url === "" ? 1 : 0,
        url === "" ? "Simulated check: OK" : "Added — run Refresh checks for a live result",
      );
      return readStatus(ctx);
    },
  }),

  updateServiceUrl: defineAction({
    description:
      "Set or clear a service URL; a URL switches it to real checks, clearing returns it to simulated mode",
    input: z.object({
      serviceId: z.number().int().positive(),
      url: urlInput,
    }),
    output: statusSchema,
    handler: ({ serviceId, url }, ctx) => {
      ensureDb(ctx);
      const db = ctx.db();
      const existing = db.query("SELECT id FROM services WHERE id = ?").get(serviceId);
      if (!existing) {
        throw new ActionError("not_found", "Service not found", { status: 404 });
      }
      db.query("UPDATE services SET url = ?, simulated = ? WHERE id = ?").run(
        url === "" ? null : url,
        url === "" ? 1 : 0,
        serviceId,
      );
      return readStatus(ctx);
    },
  }),

  updateSettings: defineAction({
    description: "Save the monitor URL shown in settings (e.g. your status-page or webhook endpoint)",
    input: z.object({ monitorUrl: urlInput }),
    output: statusSchema,
    handler: ({ monitorUrl }, ctx) => {
      ensureDb(ctx);
      ctx.db().query("UPDATE settings SET monitor_url = ? WHERE id = 1").run(monitorUrl);
      return readStatus(ctx);
    },
  }),
});

export type HomelabMonitorActions = typeof actions;
