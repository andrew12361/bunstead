import {
  ActionError,
  defineAction,
  defineActions,
  type ActionContext,
} from "@spacestead/app-sdk";
import { z } from "zod";

/* ------------------------------------------------------------------ dates */
/** All dates are calendar days as YYYY-MM-DD strings (no time zones inside). */
const dateRe = /^\d{4}-\d{2}-\d{2}$/;
const dateInput = z
  .string()
  .regex(dateRe, "expected YYYY-MM-DD")
  .refine((d) => !Number.isNaN(Date.parse(`${d}T00:00:00Z`)), "invalid date")
  .optional();

function todayUtc(): string {
  return new Date().toISOString().slice(0, 10);
}
function shiftDay(date: string, delta: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + delta);
  return d.toISOString().slice(0, 10);
}
/** Whole days from `a` to `b` (b - a). */
function dayDiff(a: string, b: string): number {
  return Math.round(
    (Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000,
  );
}

/* ----------------------------------------------------------------- schema */
const habitSchema = z.object({
  id: z.number().int(),
  name: z.string(),
  icon: z.string(),
  cue: z.string(),
  goalPerWeek: z.number().int(),
  doneToday: z.boolean(),
  currentStreak: z.number().int().nonnegative(),
  bestStreak: z.number().int().nonnegative(),
  totalCheckins: z.number().int().nonnegative(),
  /** Last 7 days, oldest first, ending today. */
  last7: z.array(z.boolean()).length(7),
  weeklyPct: z.number().int().min(0).max(100),
});

const snapshotSchema = z.object({
  date: z.string(),
  completed: z.number().int().nonnegative(),
  total: z.number().int().nonnegative(),
  pct: z.number().int().min(0).max(100),
  longestStreak: z.number().int().nonnegative(),
  createdAt: z.string(),
});

const dashboardSchema = z.object({
  today: z.string(),
  habits: z.array(habitSchema),
  doneToday: z.number().int().nonnegative(),
  totalHabits: z.number().int().nonnegative(),
  todayPct: z.number().int().min(0).max(100),
  /** Check-ins over the last 7 days / (habits x 7). */
  weeklyPct: z.number().int().min(0).max(100),
  totalCheckins: z.number().int().nonnegative(),
  longestCurrentStreak: z.number().int().nonnegative(),
  /** 84 days (12 weeks) ending today, oldest first. */
  heatmap: z.array(
    z.object({
      date: z.string(),
      count: z.number().int().nonnegative(),
      level: z.number().int().min(0).max(4),
    }),
  ),
  lastSnapshot: snapshotSchema.nullable(),
});
type Dashboard = z.output<typeof dashboardSchema>;

const rollDaySchema = snapshotSchema.extend({
  /** True when a snapshot for this date already existed (no-op re-run). */
  alreadyRolled: z.boolean(),
  streaks: z.array(
    z.object({
      habitId: z.number().int(),
      name: z.string(),
      currentStreak: z.number().int().nonnegative(),
      bestStreak: z.number().int().nonnegative(),
    }),
  ),
});

/* ------------------------------------------------------------------- seed */
/**
 * Demo habits seeded once (only when the habits table is empty), with
 * check-in history generated relative to the first-seen "today" so streaks
 * and the 12-week heatmap always look alive on a fresh deploy.
 * `streak` = consecutive days ending today (if doneToday) or yesterday;
 * `best` = an earlier unbroken run, so best > current for some habits.
 */
const SEED = [
  { name: "Morning run", icon: "🏃", cue: "After coffee, before email", goalPerWeek: 5, doneToday: false, streak: 6, best: 14, density: 7 },
  { name: "Read 20 pages", icon: "📚", cue: "In bed, phone in the kitchen", goalPerWeek: 7, doneToday: true, streak: 12, best: 12, density: 8 },
  { name: "Meditate 10 min", icon: "🧘", cue: "Right after waking up", goalPerWeek: 7, doneToday: true, streak: 4, best: 21, density: 6 },
  { name: "Drink 2L of water", icon: "💧", cue: "Refill the bottle at lunch", goalPerWeek: 7, doneToday: false, streak: 9, best: 9, density: 8 },
  { name: "Practice guitar", icon: "🎸", cue: "After dinner, 15 minutes", goalPerWeek: 4, doneToday: false, streak: 2, best: 8, density: 5 },
] as const;

function ensureSchema(ctx: ActionContext): void {
  ctx.db().exec(`
    CREATE TABLE IF NOT EXISTS habits (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      icon TEXT NOT NULL DEFAULT '✓',
      cue TEXT NOT NULL DEFAULT '',
      goal_per_week INTEGER NOT NULL DEFAULT 7,
      created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS checkins (
      habit_id INTEGER NOT NULL REFERENCES habits(id),
      date TEXT NOT NULL,
      PRIMARY KEY (habit_id, date)
    );
    CREATE TABLE IF NOT EXISTS daily_snapshots (
      date TEXT PRIMARY KEY,
      completed INTEGER NOT NULL,
      total INTEGER NOT NULL,
      pct INTEGER NOT NULL,
      longest_streak INTEGER NOT NULL,
      streaks_json TEXT NOT NULL,
      created_at TEXT NOT NULL
    );
  `);
}

function seedIfEmpty(ctx: ActionContext, today: string): void {
  ensureSchema(ctx);
  const db = ctx.db();
  const { n } = db.query("SELECT COUNT(*) AS n FROM habits").get() as { n: number };
  if (n > 0) return; // idempotent: never re-seed over real data

  const insertHabit = db.query(
    "INSERT INTO habits (name, icon, cue, goal_per_week, created_at) VALUES (?, ?, ?, ?, ?)",
  );
  const insertCheckin = db.query(
    "INSERT OR IGNORE INTO checkins (habit_id, date) VALUES (?, ?)",
  );

  SEED.forEach((habit, idx) => {
    const info = insertHabit.run(
      habit.name, habit.icon, habit.cue, habit.goalPerWeek,
      `${shiftDay(today, -83)}T00:00:00.000Z`,
    );
    const habitId = Number(info.lastInsertRowid);
    // Days-ago offsets that are checked in.
    const checked = new Set<number>();
    const streakStart = habit.doneToday ? 0 : 1; // streak ends today or yesterday
    for (let i = 0; i < habit.streak; i++) checked.add(streakStart + i);
    const gapBeforeStreak = streakStart + habit.streak; // keep streak exact
    // Earlier "best" run, placed well clear of the current streak.
    const bestEnd = 55 + idx * 3; // days ago the best run ended
    for (let i = 0; i < habit.best; i++) checked.add(bestEnd + i);
    const bestGaps = new Set([bestEnd - 1, bestEnd + habit.best]);
    // Deterministic background pattern for the remaining days.
    for (let ago = 0; ago < 84; ago++) {
      if (ago === gapBeforeStreak || bestGaps.has(ago) || checked.has(ago)) continue;
      if (ago === 0 && !habit.doneToday) continue;
      if ((ago * 7 + idx * 13 + ((ago * idx) % 5)) % 10 < habit.density) {
        checked.add(ago);
      }
    }
    for (const ago of checked) insertCheckin.run(habitId, shiftDay(today, -ago));
  });
}

/* -------------------------------------------------------------- streak math */
interface HabitRow {
  id: number; name: string; icon: string; cue: string; goal_per_week: number;
}

function checkinDates(ctx: ActionContext, habitId: number): Set<string> {
  const rows = ctx.db()
    .query("SELECT date FROM checkins WHERE habit_id = ? ORDER BY date")
    .all(habitId) as { date: string }[];
  return new Set(rows.map((r) => r.date));
}

/** Consecutive days ending today, or yesterday if today is still pending. */
function currentStreak(dates: Set<string>, asOf: string): number {
  let cursor = dates.has(asOf) ? asOf : shiftDay(asOf, -1);
  let streak = 0;
  while (dates.has(cursor)) {
    streak++;
    cursor = shiftDay(cursor, -1);
  }
  return streak;
}

function bestStreak(dates: Set<string>): number {
  let best = 0;
  let run = 0;
  let prev: string | null = null;
  for (const date of [...dates].sort()) {
    run = prev !== null && dayDiff(prev, date) === 1 ? run + 1 : 1;
    best = Math.max(best, run);
    prev = date;
  }
  return best;
}

function habitRows(ctx: ActionContext): HabitRow[] {
  return ctx.db()
    .query("SELECT id, name, icon, cue, goal_per_week FROM habits ORDER BY id")
    .all() as HabitRow[];
}

function readSnapshot(ctx: ActionContext, date?: string) {
  const row = (date
    ? ctx.db().query("SELECT * FROM daily_snapshots WHERE date = ?").get(date)
    : ctx.db().query("SELECT * FROM daily_snapshots ORDER BY date DESC LIMIT 1").get()
  ) as {
    date: string; completed: number; total: number; pct: number;
    longest_streak: number; streaks_json: string; created_at: string;
  } | null;
  return row;
}

function readDashboard(ctx: ActionContext, today: string): Dashboard {
  seedIfEmpty(ctx, today);
  const rows = habitRows(ctx);
  const perDay = new Map<string, number>();
  let totalCheckins = 0;
  let weeklyCheckins = 0;

  const habits = rows.map((row) => {
    const dates = checkinDates(ctx, row.id);
    totalCheckins += dates.size;
    for (const d of dates) perDay.set(d, (perDay.get(d) ?? 0) + 1);
    const last7 = Array.from({ length: 7 }, (_, i) =>
      dates.has(shiftDay(today, i - 6)),
    );
    weeklyCheckins += last7.filter(Boolean).length;
    return {
      id: row.id,
      name: row.name,
      icon: row.icon,
      cue: row.cue,
      goalPerWeek: row.goal_per_week,
      doneToday: dates.has(today),
      currentStreak: currentStreak(dates, today),
      bestStreak: bestStreak(dates),
      totalCheckins: dates.size,
      last7,
      weeklyPct: Math.min(
        100,
        Math.round((last7.filter(Boolean).length / Math.max(1, row.goal_per_week)) * 100),
      ),
    };
  });

  const doneToday = habits.filter((h) => h.doneToday).length;
  const heatmap = Array.from({ length: 84 }, (_, i) => {
    const date = shiftDay(today, i - 83);
    const count = perDay.get(date) ?? 0;
    const ratio = rows.length ? count / rows.length : 0;
    const level = count === 0 ? 0 : ratio <= 0.25 ? 1 : ratio <= 0.5 ? 2 : ratio <= 0.75 ? 3 : 4;
    return { date, count, level };
  });

  const snap = readSnapshot(ctx);
  return {
    today,
    habits,
    doneToday,
    totalHabits: rows.length,
    todayPct: rows.length ? Math.round((doneToday / rows.length) * 100) : 0,
    weeklyPct: rows.length
      ? Math.round((weeklyCheckins / (rows.length * 7)) * 100)
      : 0,
    totalCheckins,
    longestCurrentStreak: Math.max(0, ...habits.map((h) => h.currentStreak)),
    heatmap,
    lastSnapshot: snap
      ? {
          date: snap.date, completed: snap.completed, total: snap.total,
          pct: snap.pct, longestStreak: snap.longest_streak,
          createdAt: snap.created_at,
        }
      : null,
  };
}

/* ----------------------------------------------------------------- actions */
export const actions = defineActions({
  getDashboard: defineAction({
    description: "Habits with streaks, today's progress, weekly % and the 12-week heatmap",
    input: z.object({ today: dateInput }),
    output: dashboardSchema,
    handler: ({ today }, ctx) => readDashboard(ctx, today ?? todayUtc()),
  }),

  toggleCheckin: defineAction({
    description: "Check in (or un-check) a habit for a day, defaults to today",
    input: z.object({
      habitId: z.number().int().positive(),
      date: dateInput,
      today: dateInput,
    }),
    output: dashboardSchema,
    handler: ({ habitId, date, today }, ctx) => {
      const day = date ?? today ?? todayUtc();
      seedIfEmpty(ctx, today ?? day);
      const habit = ctx.db()
        .query("SELECT id FROM habits WHERE id = ?").get(habitId);
      if (!habit) {
        throw new ActionError("habit_not_found", `No habit with id ${habitId}`, { status: 404 });
      }
      const existing = ctx.db()
        .query("SELECT 1 AS x FROM checkins WHERE habit_id = ? AND date = ?")
        .get(habitId, day);
      if (existing) {
        ctx.db().query("DELETE FROM checkins WHERE habit_id = ? AND date = ?").run(habitId, day);
      } else {
        ctx.db().query("INSERT INTO checkins (habit_id, date) VALUES (?, ?)").run(habitId, day);
      }
      return readDashboard(ctx, today ?? day);
    },
  }),

  addHabit: defineAction({
    description: "Add a new habit to track",
    input: z.object({
      name: z.string().trim().min(1).max(40),
      icon: z.string().trim().min(1).max(8).default("✓"),
      cue: z.string().trim().max(80).default(""),
      goalPerWeek: z.number().int().min(1).max(7).default(7),
      today: dateInput,
    }),
    output: dashboardSchema,
    handler: ({ name, icon, cue, goalPerWeek, today }, ctx) => {
      const day = today ?? todayUtc();
      seedIfEmpty(ctx, day);
      ctx.db()
        .query("INSERT INTO habits (name, icon, cue, goal_per_week, created_at) VALUES (?, ?, ?, ?, ?)")
        .run(name, icon, cue, goalPerWeek, new Date().toISOString());
      return readDashboard(ctx, day);
    },
  }),

  /**
   * Scheduled action — wire to a daily Spacestead schedule on deploy
   * (e.g. cron "5 0 * * *", just after midnight, rolling the day that
   * just ended, or "55 23 * * *" for today). Records an immutable daily
   * snapshot and recomputes streaks as of that date. "Today" flags need
   * no explicit reset: they are derived from check-in dates, so a new
   * calendar day starts unchecked by construction. Idempotent per date:
   * re-running for the same date returns the stored snapshot unchanged,
   * so a retried or duplicated schedule fire is harmless.
   */
  rollDay: defineAction({
    description: "Daily scheduled roll-up: snapshot completion and streaks for a date (idempotent per date)",
    input: z.object({ date: dateInput }),
    output: rollDaySchema,
    handler: ({ date }, ctx) => {
      const day = date ?? todayUtc();
      seedIfEmpty(ctx, day);

      const existing = readSnapshot(ctx, day);
      if (existing) {
        return {
          date: existing.date,
          completed: existing.completed,
          total: existing.total,
          pct: existing.pct,
          longestStreak: existing.longest_streak,
          createdAt: existing.created_at,
          alreadyRolled: true,
          streaks: JSON.parse(existing.streaks_json) as z.output<typeof rollDaySchema>["streaks"],
        };
      }

      const rows = habitRows(ctx);
      const streaks = rows.map((row) => {
        const dates = checkinDates(ctx, row.id);
        return {
          habitId: row.id,
          name: row.name,
          currentStreak: currentStreak(dates, day),
          bestStreak: bestStreak(dates),
          done: dates.has(day),
        };
      });
      const completed = streaks.filter((s) => s.done).length;
      const snapshot = {
        date: day,
        completed,
        total: rows.length,
        pct: rows.length ? Math.round((completed / rows.length) * 100) : 0,
        longestStreak: Math.max(0, ...streaks.map((s) => s.currentStreak)),
        createdAt: new Date().toISOString(),
      };
      const publicStreaks = streaks.map(({ done: _done, ...rest }) => rest);
      ctx.db()
        .query(
          `INSERT OR IGNORE INTO daily_snapshots
             (date, completed, total, pct, longest_streak, streaks_json, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?)`,
        )
        .run(
          snapshot.date, snapshot.completed, snapshot.total, snapshot.pct,
          snapshot.longestStreak, JSON.stringify(publicStreaks), snapshot.createdAt,
        );
      return { ...snapshot, alreadyRolled: false, streaks: publicStreaks };
    },
  }),
});

export type HabitTrackerActions = typeof actions;
