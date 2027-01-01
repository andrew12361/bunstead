# @spacestead/runner

Stage 1 Bun process runner for one generated Spacestead app. The Elixir/Phoenix
control plane is expected to start one runner process per deployed app/version,
authenticate and authorize browser requests, then proxy action calls to this
runner over localhost or another private interface.

## Run

```bash
APP_ID=hello-dashboard \
APP_MODULE=../../examples/hello-dashboard/server/actions.ts \
APP_DB_PATH=./hello-dashboard.db \
HOST=127.0.0.1 \
PORT=4317 \
bun run start
```

The app module path may instead be passed as the first CLI argument:

```bash
APP_DB_PATH=./hello-dashboard.db PORT=4317 \
bun run src/cli.ts ../../examples/hello-dashboard/server/actions.ts
```

The module must export `actions` (or a default export) created with
`defineActions()` from `@spacestead/app-sdk`.

## Environment

| Variable | Default | Meaning |
| --- | --- | --- |
| `APP_MODULE` | required if no CLI arg | Path to the app actions module |
| `APP_ID` | unset | Stable app identifier echoed by health/manifest and passed in `ctx.appId` |
| `APP_DB_PATH` | `./app.db` | Per-app SQLite database path; parent directories are created |
| `HOST` | `127.0.0.1` | Bind host. Keep private; Elixir is the public gateway |
| `PORT` | `0` | Bind port; `0` chooses an ephemeral port and logs the URL |
| `ACTION_TIMEOUT_MS` | `30000` | Per-action timeout; aborts `ctx.signal` |
| `MAX_BODY_BYTES` | `1048576` | Maximum JSON request body size |

On startup the CLI logs one JSON line containing `event: "runner_started"`,
the bound `url`, app/module/database identifiers, and action names.

## HTTP contract

### `GET /health`

```json
{ "ok": true, "appId": "hello-dashboard", "uptimeMs": 123 }
```

### `GET /manifest`

Returns the app ID and action metadata. Input/output schemas are converted to
JSON Schema when Zod can represent them.

```json
{
  "appId": "hello-dashboard",
  "actions": [
    {
      "name": "getDashboard",
      "description": "Read dashboard state",
      "inputSchema": { "type": "object" },
      "outputSchema": { "type": "object" }
    }
  ]
}
```

### `POST /actions`

Request:

```json
{ "action": "increment", "args": { "by": 1 } }
```

Successful responses are the action output directly, with no envelope:

```json
{ "title": "Hello dashboard", "count": 1, "updatedAt": "..." }
```

Errors use a structured envelope and an `x-request-id` response header. The
gateway may supply `x-request-id`; otherwise the runner generates one.

```json
{
  "error": {
    "code": "validation_error",
    "message": "Action arguments failed validation",
    "requestId": "gateway-123",
    "details": { "issues": [] }
  }
}
```

Important statuses: `400` invalid JSON/request, `404` unknown action/path,
`405` wrong method, `413` body too large, `422` input validation, `500`
action/output/internal failure, and `504` action timeout.

## Security boundary

This runner is **process isolation only, not a sandbox**. It imports generated
TypeScript into the Bun process. That code can use Bun/Node filesystem,
network, environment, and subprocess APIs available to the process unless the
deployment adds stronger isolation. Stage 1 therefore assumes trusted apps,
binds to localhost by default, and expects Elixir to own authentication,
authorization, public routing, secrets policy, and process lifecycle. A
timeout aborts `ctx.signal` and stops waiting for the result; it cannot kill
synchronous or non-cooperative code inside the process.
