# Spacestead architecture

This document describes the chosen architecture and the planned design. Stage 2 implements accounts/sessions/spaces/registry; Stage 3 the Bun runtime; Stage 4 the AI builder; Stage 5 scheduling (implemented, CI/GHCR verified); a Stage 6 platform pass adds search, per-app secrets, app export, backups/audit/system surfaces and schedule webhooks (implemented locally). Components marked **planned** do not exist yet. See [blueprint-gap-analysis.md](blueprint-gap-analysis.md). See [roadmap.md](roadmap.md) for sequencing and [ADR 0001](decisions/0001-elixir-control-plane-bun-apps.md) for the decision record.

## Overview

```text
┌──────────────────────────── one container image ────────────────────────────┐
│                                                                             │
│  Elixir / Phoenix control plane                                             │
│  ├── Web UI: auth, spaces, app registry, builder chat [implemented]      │
│  ├── AI builder orchestration                            [implemented]      │
│  ├── App registry + versions/deployments [implemented]      │
│  ├── Scheduler (purpose-built, SQLite) + run executor        [implemented]  │
│  └── Action gateway: authn/authz, dispatch                    [implemented]      │
│              │                                                              │
│              ├── serves built React/TypeScript bundles                      │
│              └── forwards {action, args} JSON to Bun workers                │
│                                                                             │
│  Bun app workers (one supervised process per running app)    [implemented]      │
│  ├── TypeScript backend actions (defineAction + Zod schemas)                │
│  └── per-app SQLite database via injected ctx.db()                          │
│                                                                             │
└──────────────────────────────────┬──────────────────────────────────────────┘
                                   │
                              /data volume
```

### Why this split

- **Elixir/Phoenix owns the platform**: long-lived supervision, concurrency, scheduling, and authorization are exactly OTP's strengths, and the control plane is the part that must never be generated code.
- **Bun owns generated apps**: React + TypeScript frontends and TypeScript actions are what AI models generate most reliably today, Bun starts fast enough for short-lived action invocations, and its built-in SQLite fits per-app databases. This mirrors the Muse spaces model.
- **One image initially**: Phoenix and the Bun binary ship together; Elixir supervises Bun worker processes inside the container. This avoids requiring access to the host Docker socket (a serious privilege escalation path) just to launch sibling containers. Splitting into multiple images is a later option if isolation requirements grow.

## Components

### Control plane (Elixir/Phoenix)

Responsibilities, in stage order:

1. **Stage 1:** boot, placeholder page, health endpoint.
2. **Stage 2 (implemented):** user accounts, sessions, spaces, first-run setup, app registry metadata.
3. **Stage 3 (implemented):** action gateway, Bun worker supervision (on-demand start, health check, capped-backoff restart, 15-minute idle stop), immutable versions under `$SPACESTEAD_DATA_DIR/apps/<app-id>/versions/<n>/{source,dist}` with `app.db` outside versions, template build/deploy/rollback, read-only Code/Data tabs, worker Logs tab.
4. **Stage 4 (implemented):** AI builder orchestration — provider abstraction (Anthropic, OpenAI, OpenAI-compatible/local), encrypted provider key, budget/usage tracking, Plan/Build/Chat runs, structured file-operation validation, repair loop, diffs, audit entries.
5. **Stage 5 (implemented):** purpose-built SQLite scheduler — schedule definitions, idempotent occurrence claiming, direct Bun action invocation, run history.
6. **Stage 6 (in progress; platform pass implemented locally):** global search (`/search`), per-app secrets, app ZIP export, Backups UI (manual snapshots + documented manual restore), audit log UI, System page, schedule notification webhooks. Share roles, Git sync, metrics time series and harder isolation remain planned/documented out.

The control plane is hand-written, reviewed code. AI never generates control-plane code at runtime.

### Generated apps (Bun)

Each app is a directory with a fixed template shape:

```text
app/
├── client/            React + TypeScript UI (built to static bundle)
├── server/
│   ├── actions.ts     defineAction handlers with Zod request/response schemas
│   └── schema.ts      Drizzle schema for the app's SQLite database
├── package.json       constrained, allowlisted dependencies
└── app.db             per-app SQLite database (runtime state, not source)
```

Spacestead provides its own small SDK (implemented, Stage 1/3) with:

- `defineAction({ request, response, handler })` — typed action definitions;
- a typed client proxy so React calls actions as functions while transport stays JSON;
- `ctx.db()` — injected access to the app's own SQLite database; handlers never open arbitrary database files;
- build conventions so the builder and runtime agree on output locations.

This SDK is Spacestead's own; it is modeled on, but not compatible with, any proprietary space SDK.

### Action gateway

The browser posts JSON to Phoenix, never to Bun directly:

```json
{ "action": "getDashboard", "args": {} }
```

Phoenix authenticates the user, authorizes them against the space/app (other users get 404), and proxies to the app's Bun worker over loopback HTTP with an `x-request-id`, a 1 MiB body limit, a 35s timeout, same-origin checks, and CSP headers on served client files. Static serving is traversal-safe. The worker validates arguments against the action's Zod schema before the handler runs.

Scheduled invocations bypass the browser but use the same worker dispatch: the executor ensures the app's worker is running and POSTs `{action, args}` to its loopback `/actions` endpoint with an `x-request-id` and the same 35s timeout. Authorization is enforced when the schedule is created/run (owner-scoped; other users get 404); the run's input, output/error, and duration are recorded in run history.

### Worker supervision

- One Bun process per running app version, supervised from Elixir (Port/MuonTrap-style), started on demand and stopped when idle (policy at Stage 3).
- A crashed or hung worker is killed and restarted without affecting the control plane or other apps; in-flight requests fail cleanly.
- Resource limits (CPU time, memory, output size, wall-clock timeout per action) are enforced by the supervisor; see [security.md](security.md).

## Data layout

All persistent state lives under one volume, `/data` (mapped to Unraid appdata):

```text
/data/
├── control/                 control-plane database and state
├── spaces/
│   └── <space-id>/
│       └── apps/
│           └── <app-id>/
│               ├── versions/
│               │   └── <version>/    immutable source + build output
│               ├── current -> versions/<version>
│               ├── app.db            per-app SQLite database
│               └── logs/
├── secrets/                 encrypted provider keys and app secrets
├── backups/                 optional local backup snapshots
└── logs/                    control-plane logs (or stdout only; Stage 6)
```

Rules:

- **Versions are immutable.** An edit creates a new version directory; deployment flips the `current` pointer. Rollback flips it back.
- **App databases outlive versions.** `app.db` sits outside version directories so code rollback does not silently roll back data. Schema migrations run explicitly during deployment, after a database snapshot (see lifecycle below).
- **Secrets are separate from app directories** so exporting an app never exports its secrets by accident.
- **IDs, not names, in paths.** Renaming a space or app never moves files.

### Control-plane database

SQLite via Ecto for zero-configuration single-container operation. Stage 5 resolved the scheduler-engine decision in favor of a **purpose-built durable scheduler on SQLite** (option c): no Oban, no bundled Postgres. IANA timezone data comes from the `tzdata` package with autoupdate disabled, so scheduling never needs network access at runtime.

## App lifecycle, versioning, rollback

```text
draft ──► building ──► validating ──► ready ──► deployed ──► archived
              │             │
              └──── failed ─┘   (previous deployed version keeps serving)
```

1. **Draft:** builder writes source into a staging version directory.
2. **Building:** Bun builds the client bundle and server actions; dependency installation is restricted to an allowlist (see [security.md](security.md)).
3. **Validating:** typecheck, schema/action contract checks, a smoke invocation of read actions against a scratch copy of the database, and static checks (no forbidden APIs). Failures return to the builder for a bounded repair loop, then surface to the user.
4. **Ready:** version is immutable and content-hashed.
5. **Deployed:** snapshot `app.db`, run migrations, flip `current`, start/restart the worker, run a health action. Any failure restores the snapshot and the previous pointer.
6. **Rollback:** flip `current` to a prior version. Data rollback is a separate, explicit operation using the pre-deploy snapshot, because code and data versions are independent.
7. **Archived:** worker stopped, schedules disabled, source and database retained until the user deletes them.

Every transition is recorded with actor (user, builder, scheduler), timestamp, and input/output summary, so "what changed and when" is always answerable.

## Scheduling model

Schedules are first-class control-plane records, not cron entries inside apps. Implemented in Stage 5 (`Spacestead.Scheduling`):

- **Definition:** owner (user/space/app), target action name and JSON args (object, max 16 KiB), kind (one-time, interval ≥60s, daily, weekly, monthly, 5-field cron with `*`/lists/ranges/steps/names and Vixie dom/dow OR semantics), IANA timezone (default UTC), enabled flag, overlap policy (`skip` default / `allow`), missed-run policy (`run_once` default / `skip`). Reminder/agent-task kinds remain planned.
- **Next run:** `next_run_at` is computed in UTC from the definition and timezone. DST: nonexistent local times shift forward by the gap; ambiguous times fire at the first occurrence only; monthly days a month lacks are skipped. Disabled schedules have no next run; editing recomputes it from now (interval phase resets); a one-time schedule disables itself after firing.
- **Occurrences:** a supervised scheduler GenServer ticks every 15s (configurable; disabled in tests) and claims due occurrences in a transaction that conditionally advances `next_run_at` only if it still equals the claimed occurrence, inserting a run with a unique occurrence key (`schedule_id:scheduled_for`). A crash or racing claimant therefore cannot double-fire an occurrence. Occurrences missed during downtime (past a 120s grace window, or a backlog) coalesce: `run_once` executes once for the earliest missed occurrence and advances past the backlog; `skip` records a skipped run. Overlap `skip` records a skipped run while a previous run is still running.
- **Execution:** claimed and manual runs share one executor path, async under a task supervisor: ensure the Bun worker, POST `{action, args}` to loopback `/actions` with a request id and 35s timeout. Run-now is an explicit user action (works when disabled, bypasses overlap). Runs left `running` by a restart are marked failed by stale-run recovery.
- **Run history:** every occurrence records scheduled time, trigger (scheduled/manual), status (`running`/`succeeded`/`failed`/`skipped`), start/finish, duration, input, and output (capped 64 KiB) or error. Visible on the central Schedules page (recent runs = Activity), the app Schedules tab, and each schedule's edit page.
- **User control:** schedules are listed centrally and per app, can be edited/disabled/removed/run now, are owner-scoped (other users get 404), capped at 100 per user, and are never created without an explicit user action. Create/update/enable/disable/delete/run-now write audit entries.
- **Notification delivery (Stage 6 pass):** a schedule may carry an optional `webhook_url`; after a run succeeds or fails, the executor POSTs a JSON summary (5s timeout, redirects not followed) and records delivery status/code/error/time on the run row, separate from execution status. Skipped runs do not notify. LAN endpoints are deliberately allowed (trusted household); see security.md.

## AI provider abstraction

The builder talks to model providers through a single internal behaviour (Elixir) so providers are interchangeable:

Implemented in Stage 4:

- **Providers:** Anthropic Messages API, OpenAI Chat Completions, and any OpenAI-compatible endpoint (custom base URL, including local models; key optional for keyless local endpoints). HTTP via OTP `:httpc` + Jason, TLS peer verification.
- **Configuration:** provider/model/base URL/budget/confirm-toggle are admin settings; the API key is AES-256-GCM encrypted in the control DB with a key derived from `SECRET_KEY_BASE`, masked in the UI, and never exposed to generated apps or workers. `SPACESTEAD_AI_*` environment variables override settings.
- **Builder contract:** the model receives the SDK contract system prompt, current source (truncated to a context budget), and the user's request; Build mode returns strict JSON `{summary, files: [{path, content}], notes}` — never shell commands. Validation enforces path allowlist (client/, server/, package.json, README.md, tsconfig.json), file count/size caps, dependency allowlist (react, react-dom, zod, @spacestead/app-sdk), and a forbidden-API scan (fs, child_process, process.env, eval). Files stage into a new immutable version over the current source; Bun builds; failures feed back for up to 2 repair attempts; success deploys (or awaits confirmation if the admin enabled confirm-before-deploy).
- **Runs:** async under a Task supervisor, one active run per app (partial unique index), per-run timeout, status polling endpoint, per-run diff (summary + capped unified diff), token/cost-estimate recording, monthly budget cap pre-check, audit entries, secret redaction in messages/errors/logs.
- **Modes:** Plan returns a plan with no file changes (approve → Build), Chat answers with app context and no changes, Build generates.
- **No provider lock-in in app code:** generated apps contain no provider SDKs or keys. If an app needs AI at runtime, that goes through a gateway-mediated capability with explicit grants (planned, post-Stage 4).

## Platform surfaces (Stage 6 pass)

- **Search:** `/search?q=` matches the signed-in user's own spaces, apps and schedules (name/slug/description/action), owner-scoped in the context layer.
- **Per-app secrets:** `app_secrets` rows hold AES-256-GCM ciphertext (key derived from `SECRET_KEY_BASE`, domain-separated from the AI key). The UI is write-only/masked; values are injected at worker spawn as `SPACESTEAD_SECRET_<NAME>` and changing one stops the worker so the next request respawns with fresh env. Exports never include secrets.
- **App export:** `GET /spaces/:space_id/apps/:id/export` returns a ZIP (`:zip` stdlib) of the current version's `source/`, `app.db` if present, and a `spacestead-export.json` manifest. Build output and logs are excluded; re-import is a separate workspace concern.
- **Backups:** Settings → Backups lists boot snapshots (newest 5, pre-migration) and manual snapshots, creates one now via `VACUUM INTO`, and lets admins download. Snapshots cover the control database only. Restore is a documented manual procedure (stop container, replace the control DB, same `SECRET_KEY_BASE`) — deliberately no one-click restore of the live database.

## Observability

- **Health:** `/health` (process up) from Stage 1; returns 200 only when the control database answers.
- **Logs:** structured logs to stdout for container tooling; per-app worker logs retained under the app directory with size caps.
- **Audit:** append-only record of builder runs, schedule changes, secret create/update/delete, app exports, and backup create/download. UI at `/settings/audit` (admin: all entries; member: own; paginated).
- **Run history (implemented, Stage 5):** scheduled and manual action invocations with inputs/outputs/errors (and webhook delivery status) in the Schedules UI.
- **System page (implemented, Stage 6 pass):** `/settings/system` shows counts (users/spaces/apps/versions/schedules/runs/audit entries; scoped for members), control + per-app database sizes, running workers, version and uptime. It is a point-in-time summary; a metrics time series / Prometheus exposition remains planned.

## Packaging and delivery

- **Image:** one GHCR image containing the Phoenix release and the Bun binary, built by GitHub Actions on merge/tag. Tags: immutable version tags plus `latest` for convenience; Unraid template defaults to a version tag once releases exist.
- **Unraid template:** image, web port, `/data` appdata mapping, environment variables (`SECRET_KEY_BASE` — required, validated at boot to be 64+ characters and not a placeholder; `PHX_HOST` for invite-link URLs, with advanced `PHX_URL_PORT`/`PHX_SCHEME` for port remaps and reverse proxies; `PUID`/`PGID` defaulting to Unraid's 99:100). There is deliberately no `PORT` variable in the template: the container always listens on 4000 and only the host port mapping changes. No Docker socket, no privileged mode, no host networking.
- **Runtime identity:** the entrypoint starts as root only to create/chown the data directories (recursively, and only when ownership actually mismatches) and the release tmp directory, then drops to `PUID:PGID` via `setpriv`. `RELEASE_TMP=/tmp/spacestead-release` (mode 0700, owned by the runtime user) is where the release generates `sys.config`; the release default under `/app` is not writable as 99:100. `/app` itself is never chowned — the release only reads it. The image installs `procps` because Debian slim's util-linux lacks `kill`, which worker shutdown shells out to.
- **Path configuration:** the image does not bake in `SPACESTEAD_*` path variables; code defaults match the image layout (`/data`, `/opt/spacestead`, `bun` on PATH), so legacy `BUNSTEAD_*` customizations are not shadowed. A relative `DATABASE_PATH` resolves under the data directory. If both `control/bunstead.db` and `control/spacestead.db` exist, the legacy database wins and boot logs a warning (deterministic choice over size/mtime heuristics).
- **Release overlays:** there is no `apps/control/rel/` yet; if one is added it must be copied in the Dockerfile before `mix release` (noted there), or it silently will not ship.
- **Upgrades:** pull new image, restart; control-plane migrations run at boot with a pre-migration backup of the control database. Downgrade path is restore-from-backup, documented honestly rather than promised as seamless.
- **Multi-arch:** build for the architectures home servers actually use (amd64 first; arm64 when CI cost/benefit makes sense).

## Explicit non-goals for the architecture

- Arbitrary container orchestration or Docker-socket access.
- Loading generated Elixir code into the control plane.
- Public multi-tenant isolation (would require per-app containers/microVMs; revisit only if the product direction changes).
- Real-time collaboration on one app by multiple users.
