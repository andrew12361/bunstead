import {
  ActionError,
  defineAction,
  defineActions,
  type ActionContext,
} from "@spacestead/app-sdk";
import { z } from "zod";

const columnSchema = z.enum(["todo", "doing", "done"]);
const prioritySchema = z.enum(["low", "medium", "high"]);

const cardSchema = z.object({
  id: z.number().int(),
  title: z.string(),
  tag: z.string(),
  priority: prioritySchema,
  due: z.string().nullable(),
  column: columnSchema,
  position: z.number().int(),
  createdAt: z.string(),
});

const boardSchema = z.object({
  cards: z.array(cardSchema),
  counts: z.object({
    todo: z.number().int().nonnegative(),
    doing: z.number().int().nonnegative(),
    done: z.number().int().nonnegative(),
    total: z.number().int().nonnegative(),
  }),
  tags: z.array(z.string()),
});

type Board = z.output<typeof boardSchema>;
type Column = z.output<typeof columnSchema>;

type CardRow = {
  id: number;
  title: string;
  tag: string;
  priority: string;
  due: string | null;
  column_name: string;
  position: number;
  created_at: string;
};

// Realistic demo board. Due dates are offsets from first run so the demo
// never looks stale, and a `meta` flag makes seeding happen exactly once —
// deleting every card will not bring the demo data back.
const SEED: Array<{
  title: string;
  tag: string;
  priority: "low" | "medium" | "high";
  dueInDays: number | null;
  column: Column;
}> = [
  { title: "Draft launch announcement", tag: "Marketing", priority: "high", dueInDays: 2, column: "todo" },
  { title: "Review onboarding flow copy", tag: "Product", priority: "medium", dueInDays: 4, column: "todo" },
  { title: "Book user interviews for Q3", tag: "Research", priority: "low", dueInDays: 9, column: "todo" },
  { title: "Fix flaky checkout test", tag: "Engineering", priority: "high", dueInDays: 1, column: "todo" },
  { title: "Build drag-and-drop prototype", tag: "Engineering", priority: "medium", dueInDays: 3, column: "doing" },
  { title: "Design empty-state illustrations", tag: "Design", priority: "medium", dueInDays: 5, column: "doing" },
  { title: "Write API migration guide", tag: "Docs", priority: "low", dueInDays: null, column: "doing" },
  { title: "Ship dark-mode toggle", tag: "Product", priority: "high", dueInDays: -2, column: "done" },
  { title: "Audit accessibility contrast", tag: "Design", priority: "medium", dueInDays: -4, column: "done" },
  { title: "Set up CI caching", tag: "Engineering", priority: "low", dueInDays: -6, column: "done" },
];

function ensureBoard(ctx: ActionContext): void {
  const db = ctx.db();
  db.exec(`
    CREATE TABLE IF NOT EXISTS cards (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      tag TEXT NOT NULL,
      priority TEXT NOT NULL CHECK (priority IN ('low','medium','high')),
      due TEXT,
      column_name TEXT NOT NULL CHECK (column_name IN ('todo','doing','done')),
      position INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
  `);

  const seeded = db
    .query("SELECT value FROM meta WHERE key = 'seeded'")
    .get() as { value: string } | null;
  if (seeded) return;

  const now = new Date();
  const insert = db.query(
    `INSERT INTO cards (title, tag, priority, due, column_name, position, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)`,
  );
  const positions: Record<Column, number> = { todo: 0, doing: 0, done: 0 };
  const seedAll = db.transaction(() => {
    for (const card of SEED) {
      const due =
        card.dueInDays === null
          ? null
          : new Date(now.getTime() + card.dueInDays * 86_400_000)
              .toISOString()
              .slice(0, 10);
      insert.run(
        card.title,
        card.tag,
        card.priority,
        due,
        card.column,
        positions[card.column]++,
        now.toISOString(),
      );
    }
    db.query("INSERT INTO meta (key, value) VALUES ('seeded', '1')").run();
  });
  seedAll();
}

function readBoard(ctx: ActionContext): Board {
  ensureBoard(ctx);
  const rows = ctx
    .db()
    .query(
      `SELECT id, title, tag, priority, due, column_name, position, created_at
       FROM cards ORDER BY column_name, position, id`,
    )
    .all() as CardRow[];

  const cards = rows.map((row) => ({
    id: row.id,
    title: row.title,
    tag: row.tag,
    priority: row.priority as z.output<typeof prioritySchema>,
    due: row.due,
    column: row.column_name as Column,
    position: row.position,
    createdAt: row.created_at,
  }));

  const counts = { todo: 0, doing: 0, done: 0, total: cards.length };
  for (const card of cards) counts[card.column] += 1;

  return {
    cards,
    counts,
    tags: [...new Set(cards.map((card) => card.tag))].sort((a, b) =>
      a.localeCompare(b),
    ),
  };
}

function requireCard(ctx: ActionContext, id: number): CardRow {
  const row = ctx
    .db()
    .query("SELECT * FROM cards WHERE id = ?")
    .get(id) as CardRow | null;
  if (!row) {
    throw new ActionError("not_found", `Card ${id} was not found`, {
      status: 404,
    });
  }
  return row;
}

function nextPosition(ctx: ActionContext, column: Column): number {
  const row = ctx
    .db()
    .query(
      "SELECT COALESCE(MAX(position), -1) + 1 AS next FROM cards WHERE column_name = ?",
    )
    .get(column) as { next: number };
  return row.next;
}

export const actions = defineActions({
  getBoard: defineAction({
    description: "Read the kanban board (seeds demo cards on first run)",
    input: z.object({}),
    output: boardSchema,
    handler: (_args, ctx) => readBoard(ctx),
  }),

  createCard: defineAction({
    description: "Add a card to the board",
    input: z.object({
      title: z.string().trim().min(1).max(140),
      tag: z.string().trim().min(1).max(32).default("General"),
      priority: prioritySchema.default("medium"),
      due: z
        .string()
        .regex(/^\d{4}-\d{2}-\d{2}$/, "due must be YYYY-MM-DD")
        .nullable()
        .default(null),
      column: columnSchema.default("todo"),
    }),
    output: boardSchema,
    handler: ({ title, tag, priority, due, column }, ctx) => {
      ensureBoard(ctx);
      ctx
        .db()
        .query(
          `INSERT INTO cards (title, tag, priority, due, column_name, position, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?)`,
        )
        .run(
          title,
          tag,
          priority,
          due,
          column,
          nextPosition(ctx, column),
          new Date().toISOString(),
        );
      return readBoard(ctx);
    },
  }),

  moveCard: defineAction({
    description: "Move a card to another column (appended at the end)",
    input: z.object({ id: z.number().int().positive(), column: columnSchema }),
    output: boardSchema,
    handler: ({ id, column }, ctx) => {
      ensureBoard(ctx);
      requireCard(ctx, id);
      ctx
        .db()
        .query("UPDATE cards SET column_name = ?, position = ? WHERE id = ?")
        .run(column, nextPosition(ctx, column), id);
      return readBoard(ctx);
    },
  }),

  deleteCard: defineAction({
    description: "Delete a card from the board",
    input: z.object({ id: z.number().int().positive() }),
    output: boardSchema,
    handler: ({ id }, ctx) => {
      ensureBoard(ctx);
      requireCard(ctx, id);
      ctx.db().query("DELETE FROM cards WHERE id = ?").run(id);
      return readBoard(ctx);
    },
  }),
});

export type KanbanBoardActions = typeof actions;
