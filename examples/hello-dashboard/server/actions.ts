import { defineAction, defineActions, type ActionContext } from "@spacestead/app-sdk";
import { z } from "zod";

const dashboardSchema = z.object({
  title: z.string(),
  count: z.number().int().nonnegative(),
  updatedAt: z.string().nullable(),
});

type Dashboard = z.output<typeof dashboardSchema>;

function ensureCounter(ctx: ActionContext): void {
  ctx.db().exec(`
    CREATE TABLE IF NOT EXISTS counter (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      value INTEGER NOT NULL DEFAULT 0,
      updated_at TEXT
    );
    INSERT OR IGNORE INTO counter (id, value, updated_at) VALUES (1, 0, NULL);
  `);
}

function readDashboard(ctx: ActionContext): Dashboard {
  ensureCounter(ctx);
  const row = ctx
    .db()
    .query("SELECT value, updated_at FROM counter WHERE id = 1")
    .get() as { value: number; updated_at: string | null };

  return {
    title: "Hello dashboard",
    count: row.value,
    updatedAt: row.updated_at,
  };
}

export const actions = defineActions({
  getDashboard: defineAction({
    description: "Read the hello dashboard state",
    input: z.object({}),
    output: dashboardSchema,
    handler: (_args, ctx) => readDashboard(ctx),
  }),

  increment: defineAction({
    description: "Increment the hello dashboard counter",
    input: z.object({
      by: z.number().int().min(1).max(100).default(1),
    }),
    output: dashboardSchema,
    handler: ({ by }, ctx) => {
      ensureCounter(ctx);
      const updatedAt = new Date().toISOString();
      ctx
        .db()
        .query(
          "UPDATE counter SET value = value + ?, updated_at = ? WHERE id = 1",
        )
        .run(by, updatedAt);
      return readDashboard(ctx);
    },
  }),
});

export type HelloDashboardActions = typeof actions;
