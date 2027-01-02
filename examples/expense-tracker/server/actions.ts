import {
  ActionError,
  defineAction,
  defineActions,
  type ActionContext,
} from "@spacestead/app-sdk";
import { z } from "zod";

/** Monthly spending budget, in cents ($3,200). */
const BUDGET_CENTS = 320_000;

export const CATEGORIES = [
  "Housing",
  "Groceries",
  "Dining",
  "Transport",
  "Utilities",
  "Entertainment",
  "Health",
  "Shopping",
  "Other",
] as const;

const categorySchema = z.enum(CATEGORIES);

const expenseSchema = z.object({
  id: z.number().int().positive(),
  description: z.string(),
  category: categorySchema,
  amountCents: z.number().int().positive(),
  spentOn: z.string(),
  note: z.string().nullable(),
});

const dashboardSchema = z.object({
  title: z.string(),
  monthLabel: z.string(),
  budgetCents: z.number().int().positive(),
  monthTotalCents: z.number().int().nonnegative(),
  remainingCents: z.number().int(),
  budgetUsedPct: z.number().nonnegative(),
  monthCount: z.number().int().nonnegative(),
  last30TotalCents: z.number().int().nonnegative(),
  avgDailyCents: z.number().int().nonnegative(),
  categories: z.array(categorySchema),
  categoryBreakdown: z.array(
    z.object({
      category: categorySchema,
      totalCents: z.number().int().nonnegative(),
      count: z.number().int().nonnegative(),
      sharePct: z.number().nonnegative(),
    }),
  ),
  monthly: z.array(
    z.object({
      month: z.string(),
      label: z.string(),
      totalCents: z.number().int().nonnegative(),
      count: z.number().int().nonnegative(),
      isCurrent: z.boolean(),
    }),
  ),
  recent: z.array(expenseSchema),
});

type Dashboard = z.output<typeof dashboardSchema>;
type Category = (typeof CATEGORIES)[number];

// ---------------------------------------------------------------- dates

function pad(n: number): string {
  return String(n).padStart(2, "0");
}

function dateKey(d: Date): string {
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

function todayKey(): string {
  return dateKey(new Date());
}

function monthKey(d: Date): string {
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}`;
}

const MONTH_NAMES = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

// ---------------------------------------------------------------- schema + seed

function ensureSchema(ctx: ActionContext): void {
  ctx.db().exec(`
    CREATE TABLE IF NOT EXISTS expenses (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      description TEXT NOT NULL,
      category TEXT NOT NULL,
      amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
      spent_on TEXT NOT NULL,
      note TEXT,
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_expenses_spent_on ON expenses (spent_on);
    CREATE TABLE IF NOT EXISTS meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
  `);
}

/**
 * One month of realistic household spending: [dayOfMonth, description,
 * category, dollars]. Amounts are jittered deterministically per month so
 * the monthly chart and category bars don't look copy-pasted. Rent is fixed.
 */
const SEED_MONTH: Array<[number, string, Category, number]> = [
  [1, "Rent", "Housing", 1450],
  [1, "Gym membership", "Health", 39],
  [2, "Weekly groceries — Market Basket", "Groceries", 118.42],
  [2, "Coffee & pastry", "Dining", 14.75],
  [4, "Electric bill", "Utilities", 96.18],
  [5, "Gas station", "Transport", 48.6],
  [6, "Streaming subscriptions", "Entertainment", 27.98],
  [7, "Pharmacy", "Health", 24.31],
  [8, "Internet", "Utilities", 64.99],
  [9, "Weekly groceries — Trader Joe's", "Groceries", 132.07],
  [11, "Dinner with friends", "Dining", 68.4],
  [12, "Household supplies", "Shopping", 56.83],
  [13, "Transit pass", "Transport", 50],
  [14, "Water & sewer", "Utilities", 47.52],
  [15, "Mobile phone", "Utilities", 55],
  [16, "Weekly groceries — Market Basket", "Groceries", 104.66],
  [17, "Movie tickets", "Entertainment", 38],
  [18, "Lunch downtown", "Dining", 29.18],
  [19, "Gas station", "Transport", 52.14],
  [20, "Clothing", "Shopping", 73.45],
  [21, "Dentist copay", "Health", 40],
  [22, "Birthday gift", "Other", 45],
  [23, "Weekly groceries — Costco run", "Groceries", 156.29],
  [24, "Parking downtown", "Transport", 18],
  [25, "Takeout — Thai", "Dining", 42.87],
  [26, "Books & games", "Entertainment", 34.5],
  [27, "Home repair supplies", "Shopping", 61.2],
  [28, "Brunch", "Dining", 54.6],
];

/** Deterministic per-month jitter in [-9%, +9%]; rent (index 0) is fixed. */
function jitteredCents(dollars: number, monthOffset: number, index: number): number {
  if (index === 0) return Math.round(dollars * 100);
  const wave = Math.sin(monthOffset * 12.9898 + index * 78.233) * 0.09;
  return Math.max(100, Math.round(dollars * 100 * (1 + wave)));
}

/**
 * Seed ~3 months of demo expenses (three full prior months plus the current
 * month up to today), relative to today. Idempotent: guarded by a meta flag,
 * so deleting every expense does not resurrect the demo data.
 */
function seedIfNeeded(ctx: ActionContext): void {
  ensureSchema(ctx);
  const db = ctx.db();
  const seeded = db
    .query("SELECT value FROM meta WHERE key = 'seeded_v1'")
    .get() as { value: string } | null;
  if (seeded) return;

  const now = new Date();
  const today = now.getDate();
  const insert = db.query(
    `INSERT INTO expenses (description, category, amount_cents, spent_on, note, created_at)
     VALUES (?, ?, ?, ?, NULL, ?)`,
  );
  const createdAt = now.toISOString();

  const insertAll = db.transaction(() => {
    for (let offset = 3; offset >= 0; offset--) {
      const base = new Date(now.getFullYear(), now.getMonth() - offset, 1);
      const daysInMonth = new Date(base.getFullYear(), base.getMonth() + 1, 0).getDate();
      SEED_MONTH.forEach(([day, description, category, dollars], index) => {
        if (day > daysInMonth) return;
        if (offset === 0 && day > today) return; // current month: nothing in the future
        const spentOn = dateKey(new Date(base.getFullYear(), base.getMonth(), day));
        insert.run(
          description,
          category,
          jitteredCents(dollars, offset, index),
          spentOn,
          createdAt,
        );
      });
    }
    db.query("INSERT OR IGNORE INTO meta (key, value) VALUES ('seeded_v1', '1')").run();
  });
  insertAll();
}

// ---------------------------------------------------------------- reads

interface ExpenseRow {
  id: number;
  description: string;
  category: string;
  amount_cents: number;
  spent_on: string;
  note: string | null;
}

function readDashboard(ctx: ActionContext): Dashboard {
  seedIfNeeded(ctx);
  const db = ctx.db();
  const now = new Date();
  const currentMonth = monthKey(now);
  const cutoff30 = dateKey(new Date(now.getFullYear(), now.getMonth(), now.getDate() - 29));

  const monthRow = db
    .query(
      `SELECT COALESCE(SUM(amount_cents), 0) AS total, COUNT(*) AS count
       FROM expenses WHERE substr(spent_on, 1, 7) = ?`,
    )
    .get(currentMonth) as { total: number; count: number };

  const last30Row = db
    .query(
      `SELECT COALESCE(SUM(amount_cents), 0) AS total
       FROM expenses WHERE spent_on >= ?`,
    )
    .get(cutoff30) as { total: number };

  const breakdownRows = db
    .query(
      `SELECT category, SUM(amount_cents) AS total, COUNT(*) AS count
       FROM expenses WHERE spent_on >= ?
       GROUP BY category ORDER BY total DESC`,
    )
    .all(cutoff30) as Array<{ category: string; total: number; count: number }>;

  const monthlyRows = db
    .query(
      `SELECT substr(spent_on, 1, 7) AS month, SUM(amount_cents) AS total, COUNT(*) AS count
       FROM expenses GROUP BY month`,
    )
    .all() as Array<{ month: string; total: number; count: number }>;
  const byMonth = new Map(monthlyRows.map((r) => [r.month, r]));

  const monthly = [3, 2, 1, 0].map((offset) => {
    const d = new Date(now.getFullYear(), now.getMonth() - offset, 1);
    const key = monthKey(d);
    const row = byMonth.get(key);
    return {
      month: key,
      label: MONTH_NAMES[d.getMonth()]!.slice(0, 3),
      totalCents: row?.total ?? 0,
      count: row?.count ?? 0,
      isCurrent: offset === 0,
    };
  });

  const recentRows = db
    .query(
      `SELECT id, description, category, amount_cents, spent_on, note
       FROM expenses ORDER BY spent_on DESC, id DESC LIMIT 20`,
    )
    .all() as ExpenseRow[];

  return {
    title: "Expense Tracker",
    monthLabel: `${MONTH_NAMES[now.getMonth()]} ${now.getFullYear()}`,
    budgetCents: BUDGET_CENTS,
    monthTotalCents: monthRow.total,
    remainingCents: BUDGET_CENTS - monthRow.total,
    budgetUsedPct: Math.round((monthRow.total / BUDGET_CENTS) * 1000) / 10,
    monthCount: monthRow.count,
    last30TotalCents: last30Row.total,
    avgDailyCents: Math.round(last30Row.total / 30),
    categories: [...CATEGORIES],
    categoryBreakdown: breakdownRows.map((r) => ({
      category: r.category as Category,
      totalCents: r.total,
      count: r.count,
      sharePct:
        last30Row.total > 0
          ? Math.round((r.total / last30Row.total) * 1000) / 10
          : 0,
    })),
    monthly,
    recent: recentRows.map((r) => ({
      id: r.id,
      description: r.description,
      category: r.category as Category,
      amountCents: r.amount_cents,
      spentOn: r.spent_on,
      note: r.note,
    })),
  };
}

function csvField(value: string): string {
  return /[",\n\r]/.test(value) ? `"${value.replace(/"/g, '""')}"` : value;
}

// ---------------------------------------------------------------- actions

const spentOnSchema = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}$/, "Use YYYY-MM-DD")
  .refine((value) => {
    const [y, m, d] = value.split("-").map(Number) as [number, number, number];
    const date = new Date(y, m - 1, d);
    return (
      date.getFullYear() === y && date.getMonth() === m - 1 && date.getDate() === d
    );
  }, "Not a real calendar date")
  .refine((value) => value <= todayKey(), "Date can't be in the future");

export const actions = defineActions({
  getDashboard: defineAction({
    description:
      "Budget progress for this month, last-30-days category breakdown, monthly totals, and recent expenses. Seeds demo data on first use.",
    input: z.object({}),
    output: dashboardSchema,
    handler: (_args, ctx) => readDashboard(ctx),
  }),

  addExpense: defineAction({
    description: "Add an expense (amount in cents) and return the refreshed dashboard.",
    input: z.object({
      description: z.string().trim().min(1).max(80),
      category: categorySchema,
      amountCents: z.number().int().min(1).max(10_000_000),
      spentOn: spentOnSchema,
      note: z.string().trim().max(200).optional(),
    }),
    output: dashboardSchema,
    handler: ({ description, category, amountCents, spentOn, note }, ctx) => {
      seedIfNeeded(ctx);
      ctx
        .db()
        .query(
          `INSERT INTO expenses (description, category, amount_cents, spent_on, note, created_at)
           VALUES (?, ?, ?, ?, ?, ?)`,
        )
        .run(description, category, amountCents, spentOn, note || null, new Date().toISOString());
      return readDashboard(ctx);
    },
  }),

  deleteExpense: defineAction({
    description: "Delete one expense by id and return the refreshed dashboard.",
    input: z.object({ id: z.number().int().positive() }),
    output: dashboardSchema,
    handler: ({ id }, ctx) => {
      seedIfNeeded(ctx);
      const result = ctx.db().query("DELETE FROM expenses WHERE id = ?").run(id);
      if (result.changes === 0) {
        throw new ActionError("not_found", `No expense with id ${id}`, { status: 404 });
      }
      return readDashboard(ctx);
    },
  }),

  exportCsv: defineAction({
    description: "Export every expense as a CSV string (oldest first).",
    input: z.object({}),
    output: z.object({
      filename: z.string(),
      csv: z.string(),
      rowCount: z.number().int().nonnegative(),
    }),
    handler: (_args, ctx) => {
      seedIfNeeded(ctx);
      const rows = ctx
        .db()
        .query(
          `SELECT id, description, category, amount_cents, spent_on, note
           FROM expenses ORDER BY spent_on ASC, id ASC`,
        )
        .all() as ExpenseRow[];
      const lines = ["date,description,category,amount,note"];
      for (const row of rows) {
        lines.push(
          [
            row.spent_on,
            csvField(row.description),
            csvField(row.category),
            (row.amount_cents / 100).toFixed(2),
            csvField(row.note ?? ""),
          ].join(","),
        );
      }
      return {
        filename: `expenses-${todayKey()}.csv`,
        csv: lines.join("\n") + "\n",
        rowCount: rows.length,
      };
    },
  }),
});

export type ExpenseTrackerActions = typeof actions;
