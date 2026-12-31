# Bunstead roadmap and stage gates

Development proceeds in stages. Each stage ends at a **gate**: a demonstration of what was built, the evidence it works, the decisions needed, and explicit feedback from Andrew before the next stage begins. A stage is not done because code exists; it is done when its exit criteria are demonstrated.

Status labels are used consistently across the docs: **implemented** (demonstrated), **in progress**, **planned**. Nothing planned may be described as a feature.

## Stage 1 — Skeleton and packaging (in progress)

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

## Stage 2 — Accounts, spaces, app registry

Goal: the control plane becomes a real multi-user shell, still without generated code.

Scope:

- First-run setup creating the admin account; invite-only user creation.
- Sessions, password hashing, login rate limiting.
- Spaces per user; app registry records (name, owner, status) without runnable apps yet.
- Control-plane database migrations and boot-time backup of the control database.
- Basic admin settings (instance name, registration closed by default).

Exit criteria: two users with separate spaces cannot see each other's data; restart preserves state; migrations run cleanly on upgrade from the Stage 1 image.

Feedback needed: account model (household invites vs. single admin), and whether spaces are per-user only or shareable later.

## Stage 3 — Bun app runtime

Goal: a hand-written template app runs end to end through the gateway. No AI yet.

Scope:

- App template (React + TypeScript client, TypeScript actions, Drizzle/SQLite) and Bunstead SDK (`defineAction`, typed client, `ctx.db()`).
- Build pipeline: Bun builds client bundle and server actions into an immutable version directory.
- Worker supervision from Elixir: start on demand, timeouts, resource limits, crash restart, idle stop.
- Action gateway: authn/authz, envelope validation, dispatch, logging.
- Serving app frontends with CSP and origin isolation.
- Manual deploy/rollback of versions via UI or CLI.

Exit criteria: a sample dashboard (hand-written) is deployed, serves data from its own SQLite DB through actions, survives worker kill and container restart, and rolls back to a prior version. A second app cannot read the first app's data through any tested path.

Feedback needed: SDK shape, egress policy (no network by default vs. allowlist grants), and idle-worker behavior.

## Stage 4 — AI builder

Goal: prompt → working app, with versioning and repair.

Scope:

- AI provider abstraction with one hosted provider; admin-configured model and key.
- Builder loop: structured file operations → staging version → build → validate (typecheck, contract checks, smoke actions, static checks) → bounded repair attempts → deploy.
- Chat UI per space; edit-by-prompt on existing apps; visible diffs and version history.
- Token/time budgets per build; prompt/response logging with redaction.
- Confirmation policy for deploys (decided at gate entry).

Exit criteria: from a cold start, a user prompts for a non-trivial dashboard and gets a working deployed app; a follow-up prompt edits it; a deliberately broken generation fails validation without taking down the previous version; rollback works.

Feedback needed: provider/model defaults, diff/confirmation UX, and how much autonomy the builder gets before asking.

## Stage 5 — Scheduling

Goal: Muse-style schedules invoking app actions.

Scope:

- Schedule definitions (one-time, interval, daily/weekly/monthly, cron), IANA timezones, enabled flag, overlap and misfire policies.
- Occurrence claiming with idempotency keys; execution through the gateway dispatch path.
- Run history UI: scheduled time, input, output/error, delivery status.
- Engine decision at gate entry: Oban (and its database requirements) vs. purpose-built scheduler on SQLite. The model in [architecture.md](architecture.md#scheduling-model) holds either way.

Exit criteria: a daily refresh schedule fires unattended, appears in run history, does not double-fire across a container restart during its window, and can be disabled/removed from one central list.

Feedback needed: schedule kinds that matter first (action refresh vs. reminders), and notification/delivery channels.

## Stage 6 — Hardening and operations

Goal: trustworthy daily-driver status for a household.

Scope:

- Consistent backup snapshot command/endpoint; documented and tested restore.
- App export (source + database, no secrets).
- Metrics and richer observability; audit log UI.
- Resource-limit tuning, egress enforcement review, dependency allowlist process.
- Upgrade/downgrade documentation; release notes discipline; multi-arch images if warranted.

Exit criteria: backup taken from a running instance restores onto a clean install with apps, data, schedules, and users intact; the security document's controls are each either implemented or explicitly listed as limitations.

Feedback needed: whether to pursue harder isolation (per-app containers), public release readiness, and any hosted/paid direction.

## Beyond Stage 6 (uncommitted)

Ideas, not promises: shareable spaces, app marketplace/templates, runtime AI capability grants for apps, mobile-friendly PWA shell, additional AI providers including local models, per-app container isolation, public multi-tenancy. Each would get its own stage proposal and gate.

## Gate discipline

- No stage starts until the previous gate's feedback is recorded.
- Scope changes mid-stage are written into this roadmap before they are built.
- Claims in README/docs are updated at each gate to match demonstrated reality — implemented, in progress, or planned.
