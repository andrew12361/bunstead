# Spacestead roadmap and stage gates

The product was renamed from **Bunstead** to **Spacestead** on
2027-01-01, after the Stage 4 gate. The rename changed the product
name, repository, GHCR image, Elixir application/modules, Bun SDK
package (`@spacestead/app-sdk`), environment variables
(`SPACESTEAD_*`, with `BUNSTEAD_*` kept as aliases), and the Unraid
template, while preserving existing `/data` installs. Stage 5
(scheduling) is implemented and CI/GHCR verified. A Stage 6
platform pass (search, per-app secrets, app export, backups UI,
audit log UI, system page, schedule webhooks) is implemented
locally; see [blueprint-gap-analysis.md](blueprint-gap-analysis.md)
for what was added and what is deliberately documented out.

Development proceeds in stages. Each stage ends at a **gate**: a demonstration of what was built, the evidence it works, the decisions needed, and explicit feedback from Andrew before the next stage begins. A stage is not done because code exists; it is done when its exit criteria are demonstrated.

Status labels are used consistently across the docs: **implemented** (demonstrated), **in progress**, **planned**. Nothing planned may be described as a feature.

## Stage 1 — Skeleton and packaging (implemented)

Goal: prove the delivery path — repo → CI → GHCR image → Unraid — before building features.

Scope:

- Repository with product/architecture/security documentation.
- Phoenix control-plane skeleton in `apps/control`: boots, placeholder page, `/health`.
- Standalone Bun app SDK, runner, and example dashboard proving the `defineAction` / `{action, args}` / `ctx.db()` contract; gateway integration remains Stage 3.
- Dockerfile: one image containing Phoenix and Bun.
- GitHub Actions: build and publish the image to GHCR.
- Unraid template: image, port, `/data` volume, required environment variables.

Exit criteria (gate evidence):

- CI is green and a versioned image exists in GHCR.
- The image runs standalone (`docker run`) and serves the placeholder page and health endpoint.
- The Unraid template installs the image on a real Unraid server, or — if hardware access is unavailable — the template is validated structurally and that limitation is stated plainly.
- README install instructions match what was actually tested.

Feedback needed at gate: product name, repository visibility (public/private), image naming, and whether the packaging shape feels right.

## Stage 2 — Accounts, spaces, app registry (implemented)

Goal: the control plane becomes a real multi-user shell, still without generated code.

Scope:

- First-run setup creating the admin account; invite-only user creation.
- Sessions, password hashing, login rate limiting.
- Spaces per user; app registry records (name, owner, status) without runnable apps yet.
- Control-plane database migrations and boot-time backup of the control database.
- Basic admin settings (instance name, registration closed by default).
- Professional product shell per [design.md](design.md): OpenHands-style dark
  design language, icon rail + sidebar + topbar, split-screen auth,
  prompt-first home (submitting created a draft project until the
  Stage 4 builder; now it starts a Build run when a provider is configured), project grid, app workspace shell, settings hub.
  Future-stage surfaces render disabled with stage badges, never as
  working controls.

Exit criteria: two users with separate spaces cannot see each other's data; restart preserves state; migrations run cleanly on upgrade from the Stage 1 image.

Feedback needed: account model (household invites vs. single admin), and whether spaces are per-user only or shareable later.

## Stage 3 — Bun app runtime (implemented)

Goal: a hand-written template app runs end to end through the gateway. No AI yet.

Scope:

- App template (React + TypeScript client, TypeScript actions, Drizzle/SQLite) and Spacestead SDK (`defineAction`, typed client, `ctx.db()`).
- Build pipeline: Bun builds client bundle and server actions into an immutable version directory.
- Worker supervision from Elixir: start on demand, timeouts, resource limits, crash restart, idle stop.
- Action gateway: authn/authz, envelope validation, dispatch, logging.
- Serving app frontends with CSP and origin isolation.
- Manual deploy/rollback of versions via UI or CLI.
- App workspace becomes real: live Preview tab, Data browser (per-app
  SQLite tables/rows), Logs tab (worker + action logs), Publish flow
  (preview vs. published version are separate, Lovable-style).

Exit criteria: a sample dashboard (hand-written) is deployed, serves data from its own SQLite DB through actions, survives worker kill and container restart, and rolls back to a prior version. A second app cannot read the first app's data through any tested path.

Feedback needed: SDK shape, egress policy (no network by default vs. allowlist grants), and idle-worker behavior.

## Stage 4 — AI builder (implemented)

Goal: prompt → working app, with versioning and repair.

Scope:

Implemented:
- AI provider abstraction: Anthropic Messages API, OpenAI Chat
  Completions, and OpenAI-compatible endpoints incl. local models;
  admin-configured provider/model/base URL, API key AES-GCM encrypted at
  rest (key derived from SECRET_KEY_BASE), masked in UI, env overrides
  (SPACESTEAD_AI_*), test-connection, monthly budget cap with usage/cost
  tracking per run.
- Builder loop: structured JSON file operations → strict validation
  (path allowlist, size/count caps, dependency allowlist, forbidden-API
  scan) → staging version over current source → Bun build → up to 2
  repair attempts feeding errors back → deploy. Async runs, one per app,
  status polling, per-run timeout, audit entries, secret redaction.
- Chat UI per app with Plan / Build / Chat modes (Lovable-style): plan
  approves before code changes, chat answers without touching code,
  visible per-run diffs, version history with builder summaries.
- Prompt-first home starts a Build run when a provider is configured;
  without one it creates a draft and points at Settings.
- Confirmation policy: auto-deploy by default with rollback available;
  admin toggle for confirm-before-deploy.

Still planned within/after Stage 4 (not implemented): connectors,
security scan before publish, typecheck/smoke-action validation
beyond the Bun build + static checks. (Per-app secrets and global
search were added in the Stage 6 platform pass.)

Exit criteria: from a cold start, a user prompts for a non-trivial dashboard and gets a working deployed app; a follow-up prompt edits it; a deliberately broken generation fails validation without taking down the previous version; rollback works.

Feedback needed: provider/model defaults, diff/confirmation UX, and how much autonomy the builder gets before asking.

## Stage 5 — Scheduling (implemented, CI/GHCR verified)

Goal: Muse-style schedules invoking app actions.

Engine decision (recorded at gate entry): **purpose-built scheduler
on SQLite** — no Oban, no Postgres. A supervised GenServer ticks
every 15s and claims due occurrences transactionally.

Implemented:

- Schedule definitions: one-time, interval (min 60s), daily, weekly,
  monthly, and 5-field cron (`*`, lists, ranges, steps, month/weekday
  names; Vixie day-of-month/day-of-week OR semantics), each with an
  IANA timezone (tzdata), enabled flag, overlap policy
  (`skip` default / `allow`), and missed-run policy
  (`run_once` default / `skip`).
- DST rules: nonexistent local times shift forward by the gap
  (02:30 → 03:30 on spring-forward); ambiguous times run at the
  first occurrence only. Monthly days a month lacks are skipped.
- Occurrence claiming with idempotency keys: a transaction
  conditionally advances `next_run_at` and inserts a run with a
  unique occurrence key, so an occurrence cannot double-fire across
  ticks or restarts. Missed occurrences coalesce per policy; a
  one-time schedule disables itself after firing; runs stuck in
  `running` after a restart are marked failed.
- Execution invokes the named Bun action directly on the app worker
  (same loopback dispatch as the gateway, no browser), async under a
  task supervisor, with input/output/error/duration recorded
  (output capped at 64 KiB, args at 16 KiB, 35s timeout).
- Run history UI (scheduled time, trigger, status, input,
  output/error) on the central Schedules page (with recent-runs
  Activity), the app workspace Schedules tab, and each schedule's
  edit page. Create/edit/enable/disable/delete/run-now are
  owner-scoped; other users get 404.
- `/health` reports `stage-5-scheduling`.
- CI/GHCR verification of this stage is complete. Notification
  delivery arrived in the Stage 6 platform pass as an optional
  per-schedule webhook (POST JSON on run success/failure, delivery
  status recorded separately from execution); schedules still invoke
  app actions only — there is no reminder/agent-task kind.

Exit criteria: a daily refresh schedule fires unattended, appears in run history, does not double-fire across a container restart during its window, and can be disabled/removed from one central list.

Feedback needed: defaults (overlap skip, missed run-once, 60s minimum
interval), and whether reminder/notification delivery should follow.

## Stage 6 — Hardening and operations (in progress)

Goal: trustworthy daily-driver status for a household.

Implemented in the platform pass (locally; gate pending):

- Backups settings UI: list boot + manual snapshots, create a
  consistent snapshot now (`VACUUM INTO`), admin-only download, and
  a documented manual restore procedure (no fake one-click restore
  of the live control database). Snapshots cover the control
  database only; full restore is the whole `/data` volume.
- App export: owner-scoped ZIP of current-version source + `app.db`
  + manifest, never secrets. (Git sync/export per app remains planned;
  ZIP import is a separate workspace pass.)
- Audit log UI (`/settings/audit`, admin sees all, members their
  own, paginated) and a System page (`/settings/system`: counts,
  database sizes, worker status, health). No metrics time series /
  Prometheus exposition yet.
- Global search (`/search`, owner-scoped spaces/apps/schedules).
- Per-app secrets: AES-GCM encrypted at rest, masked write-only UI,
  injected to the worker env as `SPACESTEAD_SECRET_<NAME>`, audited.
- Schedule notification webhooks (see Stage 5 above).
- Packaging hardening pass (implemented locally; CI verification pending):
  boot as Unraid 99:100 fixed (`RELEASE_TMP` under `/tmp`, chowned by the
  entrypoint), `procps`/`kill` in the runtime image, `SECRET_KEY_BASE`
  length/placeholder validation, non-fatal boot backup, baked
  `SPACESTEAD_*` path variables removed so `BUNSTEAD_*` aliases are not
  shadowed, both-databases warning, relative `DATABASE_PATH` anchored
  under the data dir, Unraid template `PHX_HOST` guidance with advanced
  `PHX_URL_PORT`/`PHX_SCHEME` and no `PORT` variable, ownership fixing
  only on mismatch, 120s healthcheck start period, and a CI smoke job
  that boots the built image as 99:100, completes setup, deploys the
  template, and posts an increment action.

Still planned / documented out of the minimum (rationale in
[blueprint-gap-analysis.md](blueprint-gap-analysis.md)):

- Share roles per space/app (viewer/editor) — deferred: it touches
  authorization in spaces, registry, gateway, builder, schedules,
  secrets and export, and needs its own careful pass + gate.
- Git sync/export per app; metrics time series.
- Resource-limit tuning, egress enforcement review, dependency allowlist process.
- Upgrade/downgrade documentation; release notes discipline; multi-arch images if warranted.
- Demonstrated restore onto a clean install (exit criterion below).

Exit criteria: backup taken from a running instance restores onto a clean install with apps, data, schedules, and users intact; the security document's controls are each either implemented or explicitly listed as limitations.

Feedback needed: whether to pursue harder isolation (per-app containers), public release readiness, and any hosted/paid direction.

## Feature-completeness matrix

Reference products studied for feature completeness: **Lovable**
(prompt-first builder) and **Replit** (full workspace), with **OpenHands**
as the design-language reference ([design.md](design.md)). Each expected
feature is mapped to the Spacestead stage that delivers it. "Shell" means
the surface exists in the UI, disabled and stage-labeled.

| Feature (reference) | Spacestead stage | Status |
| --- | --- | --- |
| Prompt-first home with suggestion chips (Lovable) | 2 shell → 4 generation | Implemented (builds when provider configured) |
| Project grid with status (Lovable/Replit) | 2 | In progress |
| Workspaces/spaces + members, invite roles (both) | 2 | In progress |
| Settings hub: general/people/providers/secrets/backups/security/system | 2 shell | In progress |
| Live preview beside chat (Lovable) | 3 preview, 4 chat | Implemented |
| Publish separate from preview (Lovable) | 3 | Implemented (deploy/publish versions) |
| Data browser per app (Replit) | 3 | Implemented (read-only tables/rows) |
| Logs/console per app (Replit/OpenHands) | 3 | Implemented (worker logs) |
| Plan / Build / Chat modes (Lovable) | 4 | Implemented |
| Code editor / source inspection (both) | 3 read-only, 4 edit | Read-only implemented; edit planned |
| Versions, checkpoints, rollback (both) | 3 deploy/rollback, 4 history UI | Implemented (versions tab) |
| Templates / import code (both) | 3 bundled template, 4 import | Template deploy implemented; import planned |
| Secrets & connectors (Replit) | 4 → 6 platform pass | Per-app secrets implemented; connectors planned |
| AI providers, model choice, budgets (both) | 4 | Implemented |
| Security scan before publish (Lovable) | 4 | Planned |
| Global search / command palette (both) | 6 platform pass | Search implemented (`/search`); command palette planned |
| Schedules + run history / activity (Spacestead core) | 5 | Implemented, CI/GHCR verified; webhook delivery added in Stage 6 pass |
| Backups, restore, export (Replit) | 2 boot snapshots → 6 | Backups UI + manual snapshot/download + app ZIP export implemented; restore is a documented manual procedure |
| Git sync / export per app (both) | 6 | Planned |
| Share roles viewer/editor per app (Lovable) | 6 | Planned |
| Audit log (Replit) | 6 platform pass | Implemented (`/settings/audit`) |
| Custom domains / public hosting (both) | Beyond 6 | Uncommitted |
| Real-time collaboration (Replit) | Beyond 6 | Uncommitted |
| Mobile apps (Lovable) | Beyond 6 | Uncommitted |

## Beyond Stage 6 (uncommitted)

Ideas, not promises: shareable spaces, app marketplace/templates, runtime AI capability grants for apps, mobile-friendly PWA shell, additional AI providers including local models, per-app container isolation, public multi-tenancy. Each would get its own stage proposal and gate.

## Gate discipline

- No stage starts until the previous gate's feedback is recorded.
- Scope changes mid-stage are written into this roadmap before they are built.
- Claims in README/docs are updated at each gate to match demonstrated reality — implemented, in progress, or planned.
