import {
  ActionError,
  defineAction,
  defineActions,
  type ActionContext,
} from "@spacestead/app-sdk";
import { z } from "zod";

/**
 * Household Dashboard — a Spacestead showcase app.
 *
 * Demonstrates typed actions over the per-app SQLite database: aggregate
 * stats, a 7-day activity series, and three mutations (complete a chore,
 * restock a grocery, log an activity). Demo data is seeded once, with dates
 * relative to "now", only when the tables are empty.
 */

const activityKind = z.enum(["chore", "grocery", "event", "home", "note"]);

const dashboardSchema = z.object({
  title: z.string(),
  generatedAt: z.string(),
  stats: z.object({
    choresDoneThisWeek: z.number().int().nonnegative(),
    choresPending: z.number().int().nonnegative(),
    groceriesLow: z.number().int().nonnegative(),
    upcomingEvents: z.number().int().nonnegative(),
    homeTempF: z.number(),
    humidityPct: z.number().int().nonnegative(),
    energyKwhToday: z.number().nonnegative(),
  }),
  weeklyActivity: z.array(
    z.object({
      date: z.string(), // YYYY-MM-DD (local)
      label: z.string(), // e.g. "Mon"
      count: z.number().int().nonnegative(),
    }),
  ),
  pendingChores: z.array(
    z.object({
      id: z.number().int(),
      title: z.string(),
      assignee: z.string(),
      dueAt: z.string(),
      overdue: z.boolean(),
    }),
  ),
  lowStock: z.array(
    z.object({
      id: z.number().int(),
      name: z.string(),
      quantity: z.number().nonnegative(),
      unit: z.string(),
      threshold: z.number().nonnegative(),
    }),
  ),
  upcomingEvents: z.array(
    z.object({
      id: z.number().int(),
      title: z.string(),
      startsAt: z.string(),
      location: z.string(),
    }),
  ),
  recentActivity: z.array(
    z.object({
      id: z.number().int(),
      kind: activityKind,
      label: z.string(),
      actor: z.string(),
      createdAt: z.string(),
    }),
  ),
});

type Dashboard = z.output<typeof dashboardSchema>;

/** Local-midnight start of the day `daysAgo` days before today. */
function startOfDay(daysAgo: number, now = new Date()): Date {
  const d = new Date(now);
  d.setHours(0, 0, 0, 0);
  d.setDate(d.getDate() - daysAgo);
  return d;
}

/** A timestamp `daysAgo` days back (negative = future) at a given local hour. */
function at(daysAgo: number, hour: number, minute = 0, now = new Date()): string {
  const d = startOfDay(daysAgo, now);
  d.setHours(hour, minute, 0, 0);
  return d.toISOString();
}

function ensureSchema(ctx: ActionContext): void {
  ctx.db().exec(`
    CREATE TABLE IF NOT EXISTS chores (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      assignee TEXT NOT NULL,
      due_at TEXT NOT NULL,
      done_at TEXT,
      created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS groceries (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      quantity REAL NOT NULL DEFAULT 0,
      unit TEXT NOT NULL,
      threshold REAL NOT NULL DEFAULT 1,
      updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      starts_at TEXT NOT NULL,
      location TEXT NOT NULL DEFAULT ''
    );
    CREATE TABLE IF NOT EXISTS activity (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      kind TEXT NOT NULL,
      label TEXT NOT NULL,
      actor TEXT NOT NULL,
      created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS home_metrics (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      temp_f REAL NOT NULL,
      humidity_pct INTEGER NOT NULL,
      energy_kwh_today REAL NOT NULL,
      updated_at TEXT NOT NULL
    );
  `);
  seedIfEmpty(ctx);
}

/** Seed realistic demo data once — only when every table is empty. */
function seedIfEmpty(ctx: ActionContext): void {
  const db = ctx.db();
  const counts = db
    .query(
      `SELECT (SELECT COUNT(*) FROM chores) AS chores,
              (SELECT COUNT(*) FROM groceries) AS groceries,
              (SELECT COUNT(*) FROM events) AS events,
              (SELECT COUNT(*) FROM activity) AS activity`,
    )
    .get() as { chores: number; groceries: number; events: number; activity: number };
  if (counts.chores + counts.groceries + counts.events + counts.activity > 0) return;

  const now = new Date();
  const insertChore = db.query(
    "INSERT INTO chores (title, assignee, due_at, done_at, created_at) VALUES (?, ?, ?, ?, ?)",
  );
  const insertGrocery = db.query(
    "INSERT INTO groceries (name, quantity, unit, threshold, updated_at) VALUES (?, ?, ?, ?, ?)",
  );
  const insertEvent = db.query(
    "INSERT INTO events (title, starts_at, location) VALUES (?, ?, ?)",
  );
  const insertActivity = db.query(
    "INSERT INTO activity (kind, label, actor, created_at) VALUES (?, ?, ?, ?)",
  );

  const seed = db.transaction(() => {
    // Chores: a week of completed work plus a short pending list.
    const doneChores: Array<[string, string, number, number]> = [
      // title, assignee, daysAgo done, hour
      ["Vacuum living room", "Alex", 6, 10],
      ["Clean bathrooms", "Sam", 6, 15],
      ["Laundry — lights", "Alex", 5, 9],
      ["Mow the lawn", "Jordan", 5, 16],
      ["Wipe kitchen counters", "Sam", 4, 8],
      ["Take out recycling", "Jordan", 4, 19],
      ["Laundry — darks", "Alex", 3, 11],
      ["Clean out the fridge", "Sam", 3, 14],
      ["Water the plants", "Jordan", 2, 8],
      ["Vacuum bedrooms", "Alex", 2, 17],
      ["Mop kitchen floor", "Sam", 1, 10],
      ["Empty dishwasher", "Jordan", 1, 21],
      ["Make beds", "Alex", 0, 8],
      ["Feed the cat", "Sam", 0, 7],
    ];
    for (const [title, assignee, daysAgo, hour] of doneChores) {
      insertChore.run(title, assignee, at(daysAgo, 20, 0, now), at(daysAgo, hour, 0, now), at(daysAgo + 1, 9, 0, now));
      insertActivity.run("chore", `Completed “${title}”`, assignee, at(daysAgo, hour, 0, now));
    }

    const pendingChores: Array<[string, string, number, number]> = [
      // title, assignee, daysAgo due (negative = future), hour
      ["Take bins to the curb", "Jordan", 0, 19],
      ["Clean the oven", "Sam", -1, 11],
      ["Laundry — towels", "Alex", -1, 15],
      ["Wash the car", "Jordan", -2, 10],
      ["Organize pantry", "Sam", -4, 13],
    ];
    for (const [title, assignee, daysAgo, hour] of pendingChores) {
      insertChore.run(title, assignee, at(daysAgo, hour, 0, now), null, at(1, 9, 0, now));
    }

    // Groceries: a few low (quantity <= threshold), the rest comfortable.
    const groceries: Array<[string, number, string, number]> = [
      ["Milk", 1, "gal", 1],
      ["Eggs", 4, "count", 6],
      ["Coffee beans", 1, "bag", 1],
      ["Paper towels", 2, "rolls", 2],
      ["Chicken breast", 3, "lb", 2],
      ["Rice", 5, "lb", 2],
      ["Cheddar", 2, "blocks", 1],
      ["Dish soap", 3, "bottles", 1],
      ["Apples", 9, "count", 4],
      ["Olive oil", 2, "bottles", 1],
    ];
    for (const [name, quantity, unit, threshold] of groceries) {
      insertGrocery.run(name, quantity, unit, threshold, at(1, 18, 0, now));
    }

    // Events in the coming week.
    const events: Array<[string, number, number, number, string]> = [
      // title, daysFromNow, hour, minute, location
      ["Dentist appointment", 1, 9, 30, "Bright Smiles Dental"],
      ["Soccer practice", 2, 17, 0, "Riverside Field"],
      ["Book club", 3, 19, 0, "Maya's place"],
      ["Farmers market run", 5, 9, 0, "Downtown"],
      ["Family dinner", 6, 18, 30, "Home"],
    ];
    for (const [title, daysFromNow, hour, minute, location] of events) {
      insertEvent.run(title, at(-daysFromNow, hour, minute, now), location);
    }

    // Extra activity so the feed and weekly chart feel lived-in.
    const extra: Array<[string, string, string, number, number]> = [
      ["grocery", "Bought groceries — 14 items", "Alex", 5, 18],
      ["home", "Thermostat set to 70°F", "Sam", 4, 7],
      ["event", "Added “Book club” to the calendar", "Sam", 3, 20],
      ["grocery", "Restocked dish soap", "Jordan", 2, 12],
      ["note", "Package delivered to the porch", "Alex", 1, 14],
      ["home", "Energy use down 8% this week", "Home", 0, 9],
    ];
    for (const [kind, label, actor, daysAgo, hour] of extra) {
      insertActivity.run(kind, label, actor, at(daysAgo, hour, 0, now));
    }

    db.query(
      "INSERT OR IGNORE INTO home_metrics (id, temp_f, humidity_pct, energy_kwh_today, updated_at) VALUES (1, ?, ?, ?, ?)",
    ).run(70.5, 44, 18.6, now.toISOString());
  });
  seed();
}

function readDashboard(ctx: ActionContext): Dashboard {
  ensureSchema(ctx);
  const db = ctx.db();
  const now = new Date();
  const weekStart = startOfDay(6, now).toISOString();
  const weekEnd = startOfDay(-7, now).toISOString();

  const stats = db
    .query(
      `SELECT
         (SELECT COUNT(*) FROM chores WHERE done_at IS NOT NULL AND done_at >= ?) AS chores_done,
         (SELECT COUNT(*) FROM chores WHERE done_at IS NULL) AS chores_pending,
         (SELECT COUNT(*) FROM groceries WHERE quantity <= threshold) AS groceries_low,
         (SELECT COUNT(*) FROM events WHERE starts_at >= ? AND starts_at < ?) AS upcoming_events`,
    )
    .get(weekStart, now.toISOString(), weekEnd) as {
    chores_done: number;
    chores_pending: number;
    groceries_low: number;
    upcoming_events: number;
  };

  const metrics = db
    .query("SELECT temp_f, humidity_pct, energy_kwh_today FROM home_metrics WHERE id = 1")
    .get() as { temp_f: number; humidity_pct: number; energy_kwh_today: number } | null;

  // Weekly activity: bucket the last 7 local days in JS so day boundaries
  // match the viewer's calendar rather than UTC.
  const activityRows = db
    .query("SELECT created_at FROM activity WHERE created_at >= ?")
    .all(weekStart) as Array<{ created_at: string }>;
  const countsByDay = new Map<string, number>();
  for (const row of activityRows) {
    const d = new Date(row.created_at);
    const key = `${d.getFullYear()}-${d.getMonth()}-${d.getDate()}`;
    countsByDay.set(key, (countsByDay.get(key) ?? 0) + 1);
  }
  const weeklyActivity = Array.from({ length: 7 }, (_, i) => {
    const day = startOfDay(6 - i, now);
    const key = `${day.getFullYear()}-${day.getMonth()}-${day.getDate()}`;
    return {
      date: `${day.getFullYear()}-${String(day.getMonth() + 1).padStart(2, "0")}-${String(day.getDate()).padStart(2, "0")}`,
      label: day.toLocaleDateString("en-US", { weekday: "short" }),
      count: countsByDay.get(key) ?? 0,
    };
  });

  const pendingChores = (
    db
      .query(
        "SELECT id, title, assignee, due_at FROM chores WHERE done_at IS NULL ORDER BY due_at ASC LIMIT 8",
      )
      .all() as Array<{ id: number; title: string; assignee: string; due_at: string }>
  ).map((row) => ({
    id: row.id,
    title: row.title,
    assignee: row.assignee,
    dueAt: row.due_at,
    overdue: new Date(row.due_at).getTime() < now.getTime(),
  }));

  const lowStock = (
    db
      .query(
        `SELECT id, name, quantity, unit, threshold FROM groceries
         WHERE quantity <= threshold ORDER BY (quantity - threshold) ASC, name ASC LIMIT 8`,
      )
      .all() as Array<{ id: number; name: string; quantity: number; unit: string; threshold: number }>
  ).map((row) => ({ ...row }));

  const upcomingEvents = (
    db
      .query(
        "SELECT id, title, starts_at, location FROM events WHERE starts_at >= ? ORDER BY starts_at ASC LIMIT 6",
      )
      .all(now.toISOString()) as Array<{ id: number; title: string; starts_at: string; location: string }>
  ).map((row) => ({ id: row.id, title: row.title, startsAt: row.starts_at, location: row.location }));

  const recentActivity = (
    db
      .query(
        "SELECT id, kind, label, actor, created_at FROM activity ORDER BY created_at DESC, id DESC LIMIT 10",
      )
      .all() as Array<{ id: number; kind: string; label: string; actor: string; created_at: string }>
  ).map((row) => ({
    id: row.id,
    kind: activityKind.parse(row.kind),
    label: row.label,
    actor: row.actor,
    createdAt: row.created_at,
  }));

  return {
    title: "Household Dashboard",
    generatedAt: now.toISOString(),
    stats: {
      choresDoneThisWeek: stats.chores_done,
      choresPending: stats.chores_pending,
      groceriesLow: stats.groceries_low,
      upcomingEvents: stats.upcoming_events,
      homeTempF: metrics?.temp_f ?? 70,
      humidityPct: metrics?.humidity_pct ?? 45,
      energyKwhToday: metrics?.energy_kwh_today ?? 0,
    },
    weeklyActivity,
    pendingChores,
    lowStock,
    upcomingEvents,
    recentActivity,
  };
}

function logActivity(ctx: ActionContext, kind: string, label: string, actor: string): void {
  ctx
    .db()
    .query("INSERT INTO activity (kind, label, actor, created_at) VALUES (?, ?, ?, ?)")
    .run(kind, label, actor, new Date().toISOString());
}

export const actions = defineActions({
  getDashboard: defineAction({
    description: "Read household stats, weekly activity, chores, low stock, events, and the activity feed",
    input: z.object({}),
    output: dashboardSchema,
    handler: (_args, ctx) => readDashboard(ctx),
  }),

  completeChore: defineAction({
    description: "Mark a pending chore done and log it to the activity feed",
    input: z.object({ id: z.number().int().positive() }),
    output: dashboardSchema,
    handler: ({ id }, ctx) => {
      ensureSchema(ctx);
      const chore = ctx
        .db()
        .query("SELECT title, assignee, done_at FROM chores WHERE id = ?")
        .get(id) as { title: string; assignee: string; done_at: string | null } | null;
      if (!chore) throw new ActionError("not_found", `No chore with id ${id}`, { status: 404 });
      if (!chore.done_at) {
        ctx
          .db()
          .query("UPDATE chores SET done_at = ? WHERE id = ?")
          .run(new Date().toISOString(), id);
        logActivity(ctx, "chore", `Completed “${chore.title}”`, chore.assignee);
      }
      return readDashboard(ctx);
    },
  }),

  restockItem: defineAction({
    description: "Add stock to a grocery item and log it to the activity feed",
    input: z.object({
      id: z.number().int().positive(),
      amount: z.number().positive().max(100).default(4),
    }),
    output: dashboardSchema,
    handler: ({ id, amount }, ctx) => {
      ensureSchema(ctx);
      const item = ctx
        .db()
        .query("SELECT name, unit FROM groceries WHERE id = ?")
        .get(id) as { name: string; unit: string } | null;
      if (!item) throw new ActionError("not_found", `No grocery item with id ${id}`, { status: 404 });
      ctx
        .db()
        .query("UPDATE groceries SET quantity = quantity + ?, updated_at = ? WHERE id = ?")
        .run(amount, new Date().toISOString(), id);
      logActivity(ctx, "grocery", `Restocked ${item.name} (+${amount} ${item.unit})`, "You");
      return readDashboard(ctx);
    },
  }),

  addActivity: defineAction({
    description: "Log a household activity note to the feed",
    input: z.object({
      label: z.string().trim().min(1).max(140),
      actor: z.string().trim().min(1).max(40).default("You"),
      kind: activityKind.default("note"),
    }),
    output: dashboardSchema,
    handler: ({ label, actor, kind }, ctx) => {
      ensureSchema(ctx);
      logActivity(ctx, kind, label, actor);
      return readDashboard(ctx);
    },
  }),
});

export type HouseholdDashboardActions = typeof actions;
