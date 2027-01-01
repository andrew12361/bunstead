# Hello dashboard example

Minimal Stage 1 Spacestead app:

- `server/actions.ts` exports `getDashboard` and `increment` actions.
- Actions use the runner-injected per-app SQLite database through `ctx.db()`.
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

## Run through the Stage 1 runner

From the repository root:

```bash
cd packages/runner
APP_ID=hello-dashboard \
APP_MODULE=../../examples/hello-dashboard/server/actions.ts \
APP_DB_PATH=../../examples/hello-dashboard/hello-dashboard.db \
HOST=127.0.0.1 \
PORT=4317 \
bun run start
```

Then:

```bash
curl http://127.0.0.1:4317/health
curl http://127.0.0.1:4317/manifest
curl -X POST http://127.0.0.1:4317/actions \
  -H 'content-type: application/json' \
  -d '{"action":"increment","args":{"by":1}}'
```

The runner does not serve the static client in Stage 1; the Elixir gateway is
expected to serve `dist/client` and proxy `./actions` to the runner after
authentication and authorization.

Security note: the runner is process isolation only, not a sandbox. Generated
app code must be treated as trusted until stronger isolation is added.
