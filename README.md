# Spacestead

**A self-hosted home for AI-built dashboards and small apps.**

Spacestead is an early-stage, self-hosted AI app platform designed for Unraid and other home servers. The intended experience is simple: each user has a space, describes a dashboard or app in chat, and the platform builds, versions, runs, and schedules it.

> **Status: Stages 1–5 implemented (Stage 5 scheduling CI/GHCR verified); Stage 6 platform pass implemented locally; renamed from Bunstead to Spacestead on 2027-01-01.** Accounts, spaces, the Bun runtime (immutable versions, build/deploy/rollback, supervised workers, authenticated gateway), the AI builder (configure Anthropic, OpenAI, or an OpenAI-compatible/local model in Settings, then prompt from the home page or per-app Plan/Build/Chat), scheduling (one-time, interval, daily/weekly/monthly, and cron schedules in IANA timezones invoking app actions directly, with run history and optional notification webhooks), plus global search, per-app encrypted secrets, app ZIP export, a backups UI with manual snapshots, an audit log UI, and a system page. See the [roadmap](docs/roadmap.md) for the stage gates, the [blueprint gap analysis](docs/blueprint-gap-analysis.md) for what is deliberately not built, and [Upgrading from Bunstead](#upgrading-from-bunstead) if you installed under the old name.

## Chosen architecture

Spacestead uses a hybrid design modeled on Muse spaces:

- **Elixir/Phoenix control plane** — users, spaces, AI builder orchestration, app versions and deployments, scheduling, authorization, and the action gateway.
- **Bun generated apps** — each dashboard/app has a React + TypeScript frontend, TypeScript backend actions running on Bun, and its own SQLite database.
- **One container image initially** — Phoenix and Bun ship together in one GHCR image so installation on Unraid stays simple. The control plane supervises Bun worker processes inside that container.
- **GitHub Actions + GHCR** — CI builds and publishes versioned images; an Unraid template points at the published image with persistent appdata.

The reasoning and trade-offs are recorded in [ADR 0001](docs/decisions/0001-elixir-control-plane-bun-apps.md). The full design is in [docs/architecture.md](docs/architecture.md), the product definition in [docs/product.md](docs/product.md), and the threat model in [docs/security.md](docs/security.md).

## How a generated app is intended to work

```text
Browser ──► Phoenix (auth + space authorization + action gateway)
              │
              ├── serves the app's built React/TypeScript bundle
              │
              └── forwards {action, args} JSON ──► Bun worker process
                                                      │
                                                      └── app SQLite DB

Scheduler ──► claims due occurrence ──► invokes the named Bun action directly
```

The browser never talks to a Bun worker directly, and scheduled jobs bypass the browser entirely. This is an API/RPC model, not server-side rendering: backend actions return JSON and React renders it.

## Implemented so far

Stage 1 proved the packaging path end to end, and Stage 2 adds the multi-user control-plane shell:

- Phoenix application with first-run setup, invite-only login, spaces, app registry, admin people/invites, and a health endpoint.
- Professional product shell ([design language](docs/design.md)): dark IDE-style layout, prompt-first home (starts a Build run when a provider is configured), project grid, app workspace shell, and settings hub; future-stage surfaces are disabled and stage-labeled.
- Standalone Bun app SDK (`packages/app-sdk`), runner (`packages/runner`), and example dashboard (`examples/hello-dashboard`) proving the action contract outside the gateway.
- Dockerfile producing one image containing Phoenix and Bun.
- GitHub Actions workflow that builds the image and publishes it to GHCR.
- Unraid template referencing the GHCR image, one web port, and a persistent `/data` volume.
- Product, architecture, security, design, and roadmap documentation (this repository's `docs/`).

- Scheduling (Stage 5): purpose-built SQLite scheduler (no Oban/Postgres) claiming occurrences idempotently and invoking Bun actions directly, with overlap/missed-run policies, DST-correct timezones, run history on the Schedules page and per-app tab, and optional per-schedule notification webhooks (delivery status recorded separately from execution).
- Default showcase apps: five bundled apps deployable in one click from Home / Template gallery, each with seeded demo data and a real screenshot tile — Household Dashboard (actions + SQLite aggregates), Kanban Board (CRUD + forms), Habit Tracker (scheduling; seeds a daily rollover schedule), Expense Tracker (aggregation + CSV export), Homelab Monitor (per-app secrets + refresh checks, simulated demo data labeled). Plus the hello-dashboard starter.
- Platform surfaces (Stage 6 pass): owner-scoped global search (`/search`); per-app secrets encrypted at rest and injected into the worker environment as `SPACESTEAD_SECRET_<NAME>` (Settings → Secrets); app export as a ZIP of source + `app.db` without secrets; Backups page (boot + manual `VACUUM INTO` snapshots, admin download, documented manual restore); audit log UI; System page with counts, storage and worker status.

Each stage ends at a feedback gate before the next begins. The [roadmap](docs/roadmap.md) defines what "done" means at each gate so progress claims stay checkable.

## Installation

On Unraid:

1. Install from the Unraid template (or add a container manually) using the GHCR image.
2. Map a persistent appdata directory to `/data`.
3. Set the web port and required environment variables: `SECRET_KEY_BASE` must be a long random value of at least 64 characters (generate one with `openssl rand -base64 64`; the container refuses to boot without it), and `PHX_HOST` should be the server's IP address or hostname so invite links point at the server instead of `localhost`. AI provider keys are configured in Settings or via SPACESTEAD_AI_* env vars.
4. Open the web UI and complete first-run setup to create the admin account and first space.

The image is `ghcr.io/andrew12361/spacestead:latest`, with the Unraid template at `unraid/spacestead.xml`.

## Upgrading from Bunstead

Spacestead was renamed from Bunstead on 2027-01-01. Existing installs keep
working; to move to the new image:

1. Point the container at `ghcr.io/andrew12361/spacestead:latest` (the old
   `ghcr.io/andrew12361/bunstead` image remains available for rollback but
   no longer receives updates).
2. Keep the same `/data` appdata mapping and the same `SECRET_KEY_BASE`.
   Do not rename the appdata directory.
3. Your existing control database (`/data/control/bunstead.db`) is detected
   and kept in use; fresh installs create `spacestead.db`. If you set
   `DATABASE_PATH` explicitly, leave it as is (a relative path resolves
   under `/data`). If both `bunstead.db` and `spacestead.db` exist,
   `bunstead.db` wins and the container logs a loud warning — set
   `DATABASE_PATH` explicitly if the other file holds your data.
4. `BUNSTEAD_*` environment variables are still accepted as aliases;
   `SPACESTEAD_*` wins when both are set. Rename them at your leisure.
5. Existing generated apps keep running and rebuilding: the image ships a
   `@bunstead/app-sdk` compatibility alias and an `/opt/bunstead` symlink
   for pre-rename app versions. New builds use `@spacestead/app-sdk`.
6. Sessions and the stored AI provider key survive the rename. One
   exception: `SECRET_KEY_BASE` is now validated (at least 64 characters,
   not a placeholder). If your existing value is shorter, the container
   will refuse to boot until you replace it with a generated one — that
   invalidates sessions and makes stored provider keys/app secrets
   undecryptable, so re-enter them after the change.

## Development

The Phoenix control plane lives in `apps/control`; Bun packages live in `packages/` and the example app in `examples/hello-dashboard`. With Elixir 1.20.x, Erlang/OTP 29.x, and Bun 1.4.x installed, run `make test` for the full local suite or `make dev` for the Phoenix server.

## Data and backups

All persistent state is designed to live under a single `/data` volume: control-plane database, per-app source/builds/databases, secrets, and logs. That makes backup a matter of snapshotting one directory consistently. The layout and restore procedure are specified in [docs/architecture.md](docs/architecture.md#data-layout) and [docs/security.md](docs/security.md#backup-and-restore).

## Security posture

Generated code is treated as untrusted, even when a trusted user prompted for it. Bun processes provide crash isolation, not a security sandbox. Spacestead's initial target is a single household of trusted users on a home server; it is **not** designed for untrusted public multi-tenancy. Read [docs/security.md](docs/security.md) before exposing an instance beyond your LAN or tailnet.

## License

MIT. See [LICENSE](LICENSE). The licensing rationale is in [docs/product.md](docs/product.md#licensing).
