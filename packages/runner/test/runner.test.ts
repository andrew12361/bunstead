import { afterEach, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { z } from "zod";
import { defineAction, defineActions } from "@spacestead/app-sdk";
import {
  configFromEnvAndArgs,
  createRunnerFetch,
  loadAppActions,
  startRunner,
} from "../src";

const actions = defineActions({
  getCount: defineAction({
    description: "Read the counter",
    input: z.object({}),
    output: z.object({ count: z.number() }),
    handler: (_args, ctx) => {
      ctx.db().exec(
        "CREATE TABLE IF NOT EXISTS counter (id INTEGER PRIMARY KEY, value INTEGER NOT NULL)",
      );
      const row = ctx.db()
        .query("SELECT value FROM counter WHERE id = 1")
        .get() as { value: number } | null;
      return { count: row?.value ?? 0 };
    },
  }),
  slow: defineAction({
    input: z.object({}),
    output: z.object({ ok: z.boolean() }),
    handler: async (_args, ctx) => {
      await Bun.sleep(100);
      return { ok: !ctx.signal.aborted };
    },
  }),
});

const closers: Array<() => void> = [];
afterEach(() => {
  while (closers.length) closers.pop()?.();
});

function makeRunner(timeout = 1_000) {
  const runner = createRunnerFetch({
    actions,
    appId: "hello-dashboard",
    dbPath: ":memory:",
    actionTimeoutMs: timeout,
  });
  closers.push(runner.close);
  return runner;
}

describe("runner", () => {
  test("health and manifest expose the gateway contract", async () => {
    const runner = makeRunner();

    const health = await runner.fetch(new Request("http://runner/health"));
    expect(health.status).toBe(200);
    expect(health.headers.get("x-request-id")).toBeTruthy();
    expect(await health.json()).toMatchObject({
      ok: true,
      appId: "hello-dashboard",
    });

    const manifest = await runner.fetch(
      new Request("http://runner/manifest"),
    );
    const body = (await manifest.json()) as {
      actions: Array<{ name: string; inputSchema?: unknown }>;
    };
    expect(body.actions.map((action) => action.name)).toEqual([
      "getCount",
      "slow",
    ]);
    expect(body.actions[0]?.inputSchema).toBeTruthy();
  });

  test("POST /actions dispatches with ctx.db()", async () => {
    const runner = makeRunner();
    const response = await runner.fetch(
      new Request("http://runner/actions", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-request-id": "gateway-123",
        },
        body: JSON.stringify({ action: "getCount", args: {} }),
      }),
    );

    expect(response.status).toBe(200);
    expect(response.headers.get("x-request-id")).toBe("gateway-123");
    expect(await response.json()).toEqual({ count: 0 });
  });

  test("structured errors cover invalid JSON, unknown actions, and validation", async () => {
    const runner = makeRunner();

    const invalidJson = await runner.fetch(
      new Request("http://runner/actions", {
        method: "POST",
        body: "{nope",
      }),
    );
    expect(invalidJson.status).toBe(400);
    expect(await invalidJson.json()).toMatchObject({
      error: { code: "invalid_json" },
    });

    const unknown = await runner.fetch(
      new Request("http://runner/actions", {
        method: "POST",
        body: JSON.stringify({ action: "missing", args: {} }),
      }),
    );
    expect(unknown.status).toBe(404);
    expect(await unknown.json()).toMatchObject({
      error: { code: "unknown_action" },
    });
  });

  test("action timeout returns 504", async () => {
    const runner = makeRunner(10);
    const response = await runner.fetch(
      new Request("http://runner/actions", {
        method: "POST",
        body: JSON.stringify({ action: "slow", args: {} }),
      }),
    );
    expect(response.status).toBe(504);
    expect(await response.json()).toMatchObject({
      error: { code: "action_timeout" },
    });
  });

  test("startRunner binds an ephemeral localhost port", async () => {
    const runner = startRunner({
      actions,
      appId: "hello-dashboard",
      dbPath: ":memory:",
      port: 0,
    });
    closers.push(runner.stop);

    const response = await fetch(`${runner.url}/health`);
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ ok: true });
  });

  test("loadAppActions loads a module path and config parses env/CLI", async () => {
    const dir = mkdtempSync(join(tmpdir(), "spacestead-runner-"));
    closers.push(() => rmSync(dir, { recursive: true, force: true }));
    const modulePath = join(dir, "actions.ts");
    const sdkPath = join(process.cwd(), "../app-sdk/src/index.ts");
    const zodPath = join(process.cwd(), "node_modules/zod/index.js");
    writeFileSync(
      modulePath,
      `
        import { defineAction, defineActions } from ${JSON.stringify(sdkPath)};
        import { z } from ${JSON.stringify(zodPath)};
        export const actions = defineActions({
          ping: defineAction({
            input: z.object({}),
            output: z.object({ pong: z.boolean() }),
            handler: () => ({ pong: true }),
          }),
        });
      `,
    );

    const loaded = await loadAppActions(modulePath);
    expect(Object.keys(loaded)).toEqual(["ping"]);

    expect(
      configFromEnvAndArgs(
        {
          APP_ID: "hello-dashboard",
          APP_DB_PATH: "/data/app.db",
          PORT: "4317",
          ACTION_TIMEOUT_MS: "5000",
        },
        [modulePath],
      ),
    ).toMatchObject({
      appModule: modulePath,
      appId: "hello-dashboard",
      dbPath: "/data/app.db",
      host: "127.0.0.1",
      port: 4317,
      actionTimeoutMs: 5000,
    });
  });
});
