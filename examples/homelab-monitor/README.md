# Homelab Monitor example

Server / homelab status board showcasing **per-app secrets** and
**refresh/webhook-style checks**:

- Service status cards (up / degraded / down, latency, uptime %) with a
  24-check latency history bar chart per service.
- Incident/event log, seeded relative to now and appended to on refresh when
  a service is degraded/down or recovers.
- `refreshChecks` runs a check for every service: services with a real
  http(s) URL are fetched with a 2.5 s timeout (`AbortSignal.timeout`) and
  the real result (HTTP status, latency, or failure) is recorded. Seeded
  services have no URL and run in simulated mode, clearly labelled
  "Simulated demo data", so the app works fully offline.
- Settings row for a monitor URL (status page / webhook endpoint), plus
  whether the `SPACESTEAD_SECRET_MONITOR_TOKEN` app secret is configured.
  Only the boolean is ever returned to the client; when configured, the
  token is sent as an `Authorization: Bearer …` header on live checks.
- Actions: `getStatus`, `refreshChecks` (`forceSimulated` keeps it offline),
  `addService`, `updateServiceUrl` (set a URL for live checks, clear it to
  return to simulated), `updateSettings`.
- State lives in the runner-injected per-app SQLite database via `ctx.db()`;
  demo data (6 services, 24 hourly checks each, event log) is seeded
  idempotently on first use.
- `client/` is a React + TypeScript page using the typed
  `@spacestead/app-sdk/client` proxy, which POSTs `{ action, args }` to
  `./actions`. Dark slate/cyan theme, responsive down to 360 px.

## Commands

```bash
bun install
bun test            # simulated path only — no real network
bun run typecheck
bun run build
```

Build output goes to `dist/client` and `dist/server`.

## Making it live

1. Set the `SPACESTEAD_SECRET_MONITOR_TOKEN` secret for this app if your
   endpoints expect a bearer token (optional).
2. In the UI, set a real check URL on a service (or add one with a URL).
3. Hit **Refresh checks** — that service now gets a real fetch; the rest
   stay simulated until they have URLs too. Schedule `refreshChecks` from
   Spacestead if you want periodic checks / webhook-style polling.
