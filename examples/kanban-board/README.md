# Kanban board example

A default Spacestead showcase app demonstrating CRUD mutations and forms:
three columns (To do / Doing / Done) with seeded cards, an add-card form,
drag-and-drop plus arrow-button moves, delete, tag/search filtering, and
per-column counts. Teal/blue accents inside the white/orange shell; columns
snap-scroll horizontally on phones.

- `server/actions.ts` exports `getBoard`, `createCard`, `moveCard`, and
  `deleteCard` actions (Zod-validated via `defineAction`). Every mutation
  returns the full board so the client re-renders from server truth.
- Cards live in the runner-injected per-app SQLite database through
  `ctx.db()`. Ten realistic demo cards are seeded idempotently on first run
  (guarded by a `meta` flag, so deleting every card does not re-seed);
  due dates are offsets from first run so the demo never looks stale.
- `client/` is a React + TypeScript page using the typed
  `@spacestead/app-sdk/client` proxy, which POSTs `{ action, args }` to
  `./actions`.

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
APP_ID=kanban-board \
APP_MODULE=../../examples/kanban-board/server/actions.ts \
APP_DB_PATH=../../examples/kanban-board/kanban-board.db \
HOST=127.0.0.1 \
PORT=4317 \
bun run start
```

Then:

```bash
curl http://127.0.0.1:4317/health
curl -X POST http://127.0.0.1:4317/actions \
  -H 'content-type: application/json' \
  -d '{"action":"getBoard","args":{}}'
curl -X POST http://127.0.0.1:4317/actions \
  -H 'content-type: application/json' \
  -d '{"action":"createCard","args":{"title":"Prepare sprint demo","tag":"Product","priority":"high"}}'
```

Security note: the runner is process isolation only, not a sandbox. Generated
app code must be treated as trusted until stronger isolation is added.
