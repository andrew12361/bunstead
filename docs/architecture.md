# Spacestead architecture

This document describes the chosen architecture and the planned design. Stage 2 implements accounts/sessions/spaces/registry; Stage 3 implements the Bun runtime and Stage 4 the AI builder, both locally awaiting their gates; components marked **planned** do not exist yet. See [roadmap.md](roadmap.md) for sequencing and [ADR 0001](decisions/0001-elixir-control-plane-bun-apps.md) for the decision record.

## Overview

```text
┌──────────────────────────── one container image ────────────────────────────┐
│                                                                             │
│  Elixir / Phoenix control plane                                             │
│  ├── Web UI: auth, spaces, app registry, builder chat [implemented]      │
│  ├── AI builder orchestration                            [implemented]      │
│  ├── App registry + versions/deployments [implemented]      │
│  ├── Scheduler + job workers (Oban target)                   [planned]      │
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
5. **Stage 5:** scheduler and job execution.
6. **Stage 6:** backup/restore tooling, metrics, audit log surfaces.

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

Scheduled invocations use the same dispatch path with a system principal, so authorization, logging, and limits apply uniformly.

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

Stage 1/2 target: SQLite via Ecto for zero-configuration single-container operation. Open decision for the scheduling stage: Oban's production-grade engine historically targets Postgres. Before Stage 5, evaluate (a) Oban's SQLite support maturity, (b) bundling Postgres inside the image, or (c) a purpose-built durable scheduler on SQLite. The scheduling *model* below is independent of that choice; the choice is a Stage 5 gate decision and must not be assumed in earlier stages.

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

Schedules are first-class control-plane records, not cron entries inside apps:

- **Definition:** owner (user/space/app), kind (`action`, `reminder`, `agent_task` — later kinds planned), target action and arguments, schedule type (one-time, interval, daily, weekly, monthly, cron expression), IANA timezone, enabled flag, overlap policy (`skip`/`queue`/`parallel`), misfire policy (`run_once`/`skip` after downtime).
- **Occurrences:** the scheduler computes `next_run_at` in UTC from the definition and timezone, claims due occurrences atomically, and enqueues execution with an idempotency key per occurrence so a crash cannot double-fire.
- **Execution:** workers (Oban target; see database decision above) invoke the action through the gateway dispatch path. Execution status and delivery status are tracked separately.
- **Run history:** every occurrence records scheduled time, start/finish, input, output or error, and delivery result. History is visible in the UI; a schedule that silently stopped working must be discoverable.
- **User control:** schedules are listed in one place per space, can be disabled/removed, and are never created without an explicit user request or confirmation.

## AI provider abstraction

The builder talks to model providers through a single internal behaviour (Elixir) so providers are interchangeable:

Implemented in Stage 4:

- **Providers:** Anthropic Messages API, OpenAI Chat Completions, and any OpenAI-compatible endpoint (custom base URL, including local models; key optional for keyless local endpoints). HTTP via OTP `:httpc` + Jason, TLS peer verification.
- **Configuration:** provider/model/base URL/budget/confirm-toggle are admin settings; the API key is AES-256-GCM encrypted in the control DB with a key derived from `SECRET_KEY_BASE`, masked in the UI, and never exposed to generated apps or workers. `SPACESTEAD_AI_*` environment variables override settings.
- **Builder contract:** the model receives the SDK contract system prompt, current source (truncated to a context budget), and the user's request; Build mode returns strict JSON `{summary, files: [{path, content}], notes}` — never shell commands. Validation enforces path allowlist (client/, server/, package.json, README.md, tsconfig.json), file count/size caps, dependency allowlist (react, react-dom, zod, @spacestead/app-sdk), and a forbidden-API scan (fs, child_process, process.env, eval). Files stage into a new immutable version over the current source; Bun builds; failures feed back for up to 2 repair attempts; success deploys (or awaits confirmation if the admin enabled confirm-before-deploy).
- **Runs:** async under a Task supervisor, one active run per app (partial unique index), per-run timeout, status polling endpoint, per-run diff (summary + capped unified diff), token/cost-estimate recording, monthly budget cap pre-check, audit entries, secret redaction in messages/errors/logs.
- **Modes:** Plan returns a plan with no file changes (approve → Build), Chat answers with app context and no changes, Build generates.
- **No provider lock-in in app code:** generated apps contain no provider SDKs or keys. If an app needs AI at runtime, that goes through a gateway-mediated capability with explicit grants (planned, post-Stage 4).

## Observability

- **Health:** `/health` (process up) from Stage 1; readiness checks (database, worker supervisor) added with the components they check.
- **Logs:** structured logs to stdout for container tooling; per-app action logs retained under the app directory with size caps.
- **Audit:** append-only record of deploys, rollbacks, schedule changes, secret grants, and admin actions.
- **Run history:** scheduled and manual action invocations with inputs/outputs (redacted where secrets are involved).
- **Metrics (planned, Stage 6):** request/action latency and error counts, worker restarts, queue depth, build success rate. Prometheus exposition is the likely format; the decision belongs to Stage 6.

## Packaging and delivery

- **Image:** one GHCR image containing the Phoenix release and the Bun binary, built by GitHub Actions on merge/tag. Tags: immutable version tags plus `latest` for convenience; Unraid template defaults to a version tag once releases exist.
- **Unraid template:** image, web port, `/data` appdata mapping, environment variables (`SECRET_KEY_BASE`, host/port settings; provider keys later). No Docker socket, no privileged mode, no host networking.
- **Upgrades:** pull new image, restart; control-plane migrations run at boot with a pre-migration backup of the control database. Downgrade path is restore-from-backup, documented honestly rather than promised as seamless.
- **Multi-arch:** build for the architectures home servers actually use (amd64 first; arm64 when CI cost/benefit makes sense).

## Explicit non-goals for the architecture

- Arbitrary container orchestration or Docker-socket access.
- Loading generated Elixir code into the control plane.
- Public multi-tenant isolation (would require per-app containers/microVMs; revisit only if the product direction changes).
- Real-time collaboration on one app by multiple users.
