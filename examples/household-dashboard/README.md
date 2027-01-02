# Household Dashboard example

A Spacestead showcase app: a warm white-and-orange household dashboard that
shows off typed actions over per-app SQLite — aggregate stats, a 7-day
activity chart, and mutations that update everything live.

- `server/actions.ts` exports `getDashboard`, `completeChore`, `restockItem`,
  and `addActivity` actions (Zod-validated via `@spacestead/app-sdk`).
- Actions use the runner-injected per-app SQLite database through `ctx.db()`
  with tables for `chores`, `groceries`, `events`, `activity`, and
  `home_metrics`. Stats (chores done this week, low groceries, upcoming
  events, home temp/energy) and the weekly activity series are computed from
  those tables on every read.
- Demo data is seeded idempotently on first run — only when the tables are
  empty — with dates relative to now, so the dashboard always looks current:
  14 completed chores across the past week, 5 pending chores, 10 groceries
  (4 running low), 5 upcoming events, and a lived-in activity feed.
- `client/` is a React + TypeScript page using the typed
  `@spacestead/app-sdk/client` proxy, which POSTs `{ action, args }` to
  `./actions`. The weekly chart is pure SVG (no chart library), and the
  layout is responsive down to 360px wide.

## Commands

```bash
bun install
bun test
bun run typecheck
bun run build
```

Build output goes to `dist/client` and `dist/server`.

## Run through the runner

From the repository root:

```bash
cd packages/runner
APP_ID=household-dashboard \
APP_MODULE=../../examples/household-dashboard/server/actions.ts \
APP_DB_PATH=../../examples/household-dashboard/household-dashboard.db \
HOST=127.0.0.1 \
PORT=4318 \
bun run start
```

Then:

```bash
curl http://127.0.0.1:4318/health
curl http://127.0.0.1:4318/manifest
curl -X POST http://127.0.0.1:4318/actions \
  -H 'content-type: application/json' \
  -d '{"action":"getDashboard","args":{}}'
```

The Elixir gateway serves `dist/client` and proxies `./actions` to the runner
after authentication and authorization.

Security note: the runner is process isolation only, not a sandbox. Generated
app code must be treated as trusted until stronger isolation is added. This
app itself uses no filesystem, process, or environment access — only
`ctx.db()`.
