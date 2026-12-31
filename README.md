# Bunstead

**A self-hosted home for AI-built dashboards and small apps.**

Bunstead is an early-stage, self-hosted AI app platform designed for Unraid and other home servers. The intended experience is simple: each user has a space, describes a dashboard or app in chat, and the platform builds, versions, runs, and schedules it.

> **Status: Stage 2 in progress.** The Phoenix control plane now has first-run admin setup, invite-only accounts, sessions, per-user spaces, and an app registry. AI generation, integrated Bun app execution through the gateway, and scheduling are planned stages, not current features. A standalone Bun app SDK, runner, and example dashboard exist as prototypes, but Phoenix does not supervise or proxy them yet. The published GHCR image may lag this repository until the Stage 2 changes pass CI and publish. See the [roadmap](docs/roadmap.md) for the stage gates.

## Chosen architecture

Bunstead uses a hybrid design modeled on Muse spaces:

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
- Professional product shell ([design language](docs/design.md)): dark IDE-style layout, prompt-first home (creates draft projects until the Stage 4 builder), project grid, app workspace shell, and settings hub; future-stage surfaces are disabled and stage-labeled.
- Standalone Bun app SDK (`packages/app-sdk`), runner (`packages/runner`), and example dashboard (`examples/hello-dashboard`) proving the action contract outside the gateway.
- Dockerfile producing one image containing Phoenix and Bun.
- GitHub Actions workflow that builds the image and publishes it to GHCR.
- Unraid template referencing the GHCR image, one web port, and a persistent `/data` volume.
- Product, architecture, security, design, and roadmap documentation (this repository's `docs/`).

The AI builder, generated-app runtime, and scheduler arrive in later stages, each with a feedback gate before the next begins. The [roadmap](docs/roadmap.md) defines what "done" means at each gate so progress claims stay checkable.

## Installation

On Unraid:

1. Install from the Unraid template (or add a container manually) using the GHCR image.
2. Map a persistent appdata directory to `/data`.
3. Set the web port and required environment variables (for example, a secret key base; AI provider keys arrive with the builder stage).
4. Open the web UI and complete first-run setup to create the admin account and first space.

The image is `ghcr.io/andrew12361/bunstead:latest`, with the Unraid template at `unraid/bunstead.xml`.

## Development

The Phoenix control plane lives in `apps/control`; Bun packages live in `packages/` and the example app in `examples/hello-dashboard`. With Elixir 1.20.x, Erlang/OTP 29.x, and Bun 1.4.x installed, run `make test` for the full local suite or `make dev` for the Phoenix server.

## Data and backups

All persistent state is designed to live under a single `/data` volume: control-plane database, per-app source/builds/databases, secrets, and logs. That makes backup a matter of snapshotting one directory consistently. The layout and restore procedure are specified in [docs/architecture.md](docs/architecture.md#data-layout) and [docs/security.md](docs/security.md#backup-and-restore).

## Security posture

Generated code is treated as untrusted, even when a trusted user prompted for it. Bun processes provide crash isolation, not a security sandbox. Bunstead's initial target is a single household of trusted users on a home server; it is **not** designed for untrusted public multi-tenancy. Read [docs/security.md](docs/security.md) before exposing an instance beyond your LAN or tailnet.

## License

MIT. See [LICENSE](LICENSE). The licensing rationale is in [docs/product.md](docs/product.md#licensing).
