# Expense Tracker example

Default Spacestead showcase app: a household expense / budget tracker that
shows off aggregation over the per-app SQLite database. Violet accent,
mobile-responsive down to 360px.

- `server/actions.ts` exports `getDashboard`, `addExpense`, `deleteExpense`,
  and `exportCsv` actions (Zod-validated via `@spacestead/app-sdk`).
- Money is stored and returned in **cents** (`amount_cents`); the client
  formats it for display.
- On first use the app seeds ~3 months of realistic demo expenses relative to
  today (three full prior months plus the current month up to today: rent,
  groceries, utilities, dining, transport, …). Seeding is idempotent — a
  `meta` flag guards it, so deleting every expense does not resurrect the
  demo data.
- `client/` is a React + TypeScript page using the typed
  `@spacestead/app-sdk/client` proxy, which POSTs `{ action, args }` to
  `./actions`.

## What it shows

- This month's total vs. a $3,200 budget, with a progress bar that turns
  amber at 85% and red when over budget.
- Category breakdown bars for the last 30 days (share % + entry counts).
- Monthly totals chart (inline SVG) for the last four months.
- Recent entries table, add-expense form, per-row delete.
- `exportCsv` returns the full history as a CSV string; the client downloads
  it via a blob.

## Actions

| Action | Input | Output |
| --- | --- | --- |
| `getDashboard` | `{}` | Budget progress, category breakdown, monthly totals, recent entries |
| `addExpense` | `{ description, category, amountCents, spentOn, note? }` | Refreshed dashboard |
| `deleteExpense` | `{ id }` | Refreshed dashboard (404 for unknown id) |
| `exportCsv` | `{}` | `{ filename, csv, rowCount }` |

Categories: Housing, Groceries, Dining, Transport, Utilities, Entertainment,
Health, Shopping, Other. `spentOn` must be a real `YYYY-MM-DD` date, not in
the future.

## Commands

```bash
bun install
bun test
bun run typecheck
bun run build
```

Build output goes to `dist/client` and `dist/server`.
