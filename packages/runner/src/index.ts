import { Database } from "bun:sqlite";
import { mkdirSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { z } from "zod";
import {
  ActionError,
  dispatchAction,
  isActionDefinition,
  type ActionMap,
} from "@spacestead/app-sdk";

export interface RunnerOptions {
  actions: ActionMap;
  appId?: string;
  /** SQLite file path, or `:memory:` for tests. */
  dbPath: string;
  host?: string;
  port?: number;
  actionTimeoutMs?: number;
  maxBodyBytes?: number;
}

export interface RunnerHandle {
  server: ReturnType<typeof Bun.serve>;
  db: Database;
  url: string;
  stop(): void;
}

const DEFAULT_TIMEOUT_MS = 30_000;
const DEFAULT_MAX_BODY_BYTES = 1_048_576;

function jsonResponse(
  body: unknown,
  requestId: string,
  status = 200,
): Response {
  return Response.json(body, {
    status,
    headers: { "x-request-id": requestId },
  });
}

function errorResponse(
  error: ActionError,
  requestId: string,
): Response {
  return jsonResponse(
    {
      error: {
        code: error.code,
        message: error.message,
        requestId,
        ...(error.details === undefined ? {} : { details: error.details }),
      },
    },
    requestId,
    error.status,
  );
}

function requestIdFor(request: Request): string {
  const supplied = request.headers.get("x-request-id")?.trim();
  // Keep log/header values bounded and printable.
  if (supplied && supplied.length <= 128 && /^[\x21-\x7e]+$/.test(supplied)) {
    return supplied;
  }
  return crypto.randomUUID();
}

function openDatabase(dbPath: string): Database {
  if (dbPath !== ":memory:") {
    mkdirSync(dirname(resolve(dbPath)), { recursive: true });
  }
  const db = new Database(dbPath, { create: true });
  db.exec("PRAGMA foreign_keys = ON;");
  db.exec("PRAGMA busy_timeout = 5000;");
  if (dbPath !== ":memory:") {
    db.exec("PRAGMA journal_mode = WAL;");
  }
  return db;
}

function jsonSchema(schema: z.ZodType): unknown {
  try {
    return z.toJSONSchema(schema);
  } catch {
    return undefined;
  }
}

async function withTimeout<T>(
  promise: Promise<T>,
  timeoutMs: number,
  controller: AbortController,
): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_resolve, reject) => {
    timer = setTimeout(() => {
      controller.abort();
      reject(
        new ActionError(
          "action_timeout",
          `Action timed out after ${timeoutMs}ms`,
          { status: 504 },
        ),
      );
    }, timeoutMs);
  });

  try {
    return await Promise.race([promise, timeout]);
  } finally {
    if (timer) clearTimeout(timer);
  }
}

/**
 * Create the HTTP fetch handler without binding a port. This is the core
 * gateway contract and is directly unit-testable.
 *
 * Security note: this is process isolation only, not a sandbox. App code is
 * imported into this Bun process and can use the APIs available to it.
 */
export function createRunnerFetch(options: RunnerOptions) {
  const db = openDatabase(options.dbPath);
  const startedAt = Date.now();
  const timeoutMs = options.actionTimeoutMs ?? DEFAULT_TIMEOUT_MS;
  const maxBodyBytes = options.maxBodyBytes ?? DEFAULT_MAX_BODY_BYTES;

  const fetch = async (request: Request): Promise<Response> => {
    const requestId = requestIdFor(request);
    const url = new URL(request.url);

    try {
      if (url.pathname === "/health") {
        if (request.method !== "GET") {
          throw new ActionError("method_not_allowed", "Method not allowed", {
            status: 405,
          });
        }
        return jsonResponse(
          {
            ok: true,
            appId: options.appId ?? null,
            uptimeMs: Date.now() - startedAt,
          },
          requestId,
        );
      }

      if (url.pathname === "/manifest") {
        if (request.method !== "GET") {
          throw new ActionError("method_not_allowed", "Method not allowed", {
            status: 405,
          });
        }
        return jsonResponse(
          {
            appId: options.appId ?? null,
            actions: Object.entries(options.actions).map(([name, action]) => ({
              name,
              ...(action.description
                ? { description: action.description }
                : {}),
              inputSchema: jsonSchema(action.input),
              outputSchema: jsonSchema(action.output),
            })),
          },
          requestId,
        );
      }

      if (url.pathname !== "/actions") {
        throw new ActionError("not_found", "Not found", { status: 404 });
      }
      if (request.method !== "POST") {
        throw new ActionError("method_not_allowed", "Method not allowed", {
          status: 405,
        });
      }

      const contentLength = Number(request.headers.get("content-length"));
      if (Number.isFinite(contentLength) && contentLength > maxBodyBytes) {
        throw new ActionError("payload_too_large", "Request body too large", {
          status: 413,
        });
      }

      const text = await request.text();
      if (new TextEncoder().encode(text).byteLength > maxBodyBytes) {
        throw new ActionError("payload_too_large", "Request body too large", {
          status: 413,
        });
      }

      let envelope: unknown;
      try {
        envelope = text ? JSON.parse(text) : null;
      } catch (error) {
        throw new ActionError("invalid_json", "Request body is not valid JSON", {
          status: 400,
          cause: error,
        });
      }

      if (!envelope || typeof envelope !== "object" || Array.isArray(envelope)) {
        throw new ActionError(
          "invalid_request",
          "Body must be an object shaped like { action, args }",
          { status: 400 },
        );
      }

      const { action, args = {} } = envelope as {
        action?: unknown;
        args?: unknown;
      };
      if (typeof action !== "string" || action.length === 0) {
        throw new ActionError("invalid_request", "`action` must be a string", {
          status: 400,
        });
      }

      const controller = new AbortController();
      const result = await withTimeout(
        dispatchAction(options.actions, action, args, {
          db: () => db,
          appId: options.appId,
          requestId,
          signal: controller.signal,
        }),
        timeoutMs,
        controller,
      );

      return jsonResponse(result, requestId);
    } catch (error) {
      if (error instanceof ActionError) {
        return errorResponse(error, requestId);
      }
      console.error(`[${requestId}] runner error`, error);
      return errorResponse(
        new ActionError("internal_error", "Internal runner error", {
          status: 500,
        }),
        requestId,
      );
    }
  };

  return {
    fetch,
    db,
    close() {
      db.close();
    },
  };
}

export function startRunner(options: RunnerOptions): RunnerHandle {
  const runner = createRunnerFetch(options);
  const server = Bun.serve({
    hostname: options.host ?? "127.0.0.1",
    port: options.port ?? 0,
    fetch: runner.fetch,
  });

  return {
    server,
    db: runner.db,
    url: `http://${server.hostname}:${server.port}`,
    stop() {
      server.stop(true);
      runner.close();
    },
  };
}

function extractActions(moduleValue: unknown): ActionMap {
  const candidate =
    moduleValue && typeof moduleValue === "object"
      ? ((moduleValue as { actions?: unknown; default?: unknown }).actions ??
        (moduleValue as { default?: unknown }).default)
      : undefined;

  if (!candidate || typeof candidate !== "object" || Array.isArray(candidate)) {
    throw new Error(
      "App module must export `actions` (or a default export) created with defineActions()",
    );
  }

  for (const [name, action] of Object.entries(candidate)) {
    if (!isActionDefinition(action)) {
      throw new Error(`Exported action "${name}" is not a defineAction() result`);
    }
  }

  return candidate as ActionMap;
}

export async function loadAppActions(modulePath: string): Promise<ActionMap> {
  const absolutePath = resolve(modulePath);
  const moduleValue = await import(pathToFileURL(absolutePath).href);
  return extractActions(moduleValue);
}

function parsePositiveInt(
  value: string | undefined,
  fallback: number,
  name: string,
): number {
  if (value === undefined || value === "") return fallback;
  const parsed = Number(value);
  if (!Number.isInteger(parsed) || parsed <= 0) {
    throw new Error(`${name} must be a positive integer`);
  }
  return parsed;
}

export interface RunnerCliConfig extends RunnerOptions {
  appModule: string;
}

export function configFromEnvAndArgs(
  env: Record<string, string | undefined>,
  argv: string[],
): Omit<RunnerCliConfig, "actions"> {
  const positional = argv.filter((arg) => !arg.startsWith("--"));
  const appModule = positional[0] ?? env.APP_MODULE;
  if (!appModule) {
    throw new Error(
      "Missing app module. Set APP_MODULE or pass it as the first CLI argument.",
    );
  }

  const portValue = env.PORT;
  const port = portValue === undefined ? 0 : Number(portValue);
  if (!Number.isInteger(port) || port < 0 || port > 65_535) {
    throw new Error("PORT must be an integer between 0 and 65535");
  }

  return {
    appModule,
    appId: env.APP_ID || undefined,
    dbPath: env.APP_DB_PATH || "./app.db",
    host: env.HOST || "127.0.0.1",
    port,
    actionTimeoutMs: parsePositiveInt(
      env.ACTION_TIMEOUT_MS,
      DEFAULT_TIMEOUT_MS,
      "ACTION_TIMEOUT_MS",
    ),
    maxBodyBytes: parsePositiveInt(
      env.MAX_BODY_BYTES,
      DEFAULT_MAX_BODY_BYTES,
      "MAX_BODY_BYTES",
    ),
  };
}
