# Bunstead

**A self-hosted home for AI-built dashboards and small apps.**

Bunstead is an early-stage, self-hosted AI app platform designed for Unraid and other home servers. The intended experience is simple: each user has a space, describes a dashboard or app in chat, and the platform builds, versions, runs, and schedules it.

> **Status: Stage 1 skeleton.** Bunstead is not yet a usable AI app platform. Stage 1 establishes the repository, Phoenix control plane, container packaging, and project documentation. Authentication, spaces, AI generation, integrated Bun app execution through the gateway, and scheduling are planned stages, not current features. A standalone Bun app SDK, runner, and example dashboard exist as Stage 1 prototypes, but Phoenix does not supervise or proxy them yet. See the [roadmap](docs/roadmap.md) for the stage gates.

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

## Stage 1 scope

Stage 1 is a skeleton whose only job is to prove the packaging path end to end:

- Phoenix application that boots and serves a placeholder page and health endpoint.
- Standalone Bun app SDK (`packages/app-sdk`), runner (`packages/runner`), and example dashboard (`examples/hello-dashboard`) proving the action contract outside the gateway.
- Dockerfile producing one image containing Phoenix and Bun.
- GitHub Actions workflow that builds the image and publishes it to GHCR.
- Unraid template referencing the GHCR image, one web port, and a persistent `/data` volume.
- Product, architecture, security, and roadmap documentation (this repository's `docs/`).

Everything else — accounts, spaces, the AI builder, generated-app runtime, scheduler — arrives in later stages, each with a feedback gate before the next begins. The [roadmap](docs/roadmap.md) defines what "done" means at each gate so progress claims stay checkable.

## Planned installation (image not yet published)

Once Stage 1 CI/GHCR verification is complete, installation on Unraid is intended to be:

1. Install from the Unraid template (or add a container manually) using the GHCR image.
2. Map a persistent appdata directory to `/data`.
3. Set the web port and required environment variables (for example, a secret key base; AI provider keys arrive with the builder stage).
4. Open the web UI and complete first-run setup (planned with the accounts stage).

The intended image is `ghcr.io/andrew12361/bunstead:latest`, with the draft Unraid template at `unraid/bunstead.xml`. Do not treat the image as available until the Stage 1 gate evidence in the roadmap is satisfied.

## Development

The Phoenix control plane lives in `apps/control`; Bun packages live in `packages/` and the example app in `examples/hello-dashboard`. With Elixir 1.20.x, Erlang/OTP 29.x, and Bun 1.4.x installed, run `make test` for the full local suite or `make dev` for the Phoenix server.

## Data and backups

All persistent state is designed to live under a single `/data` volume: control-plane database, per-app source/builds/databases, secrets, and logs. That makes backup a matter of snapshotting one directory consistently. The layout and restore procedure are specified in [docs/architecture.md](docs/architecture.md#data-layout) and [docs/security.md](docs/security.md#backup-and-restore).

## Security posture

Generated code is treated as untrusted, even when a trusted user prompted for it. Bun processes provide crash isolation, not a security sandbox. Bunstead's initial target is a single household of trusted users on a home server; it is **not** designed for untrusted public multi-tenancy. Read [docs/security.md](docs/security.md) before exposing an instance beyond your LAN or tailnet.

## License

MIT. See [LICENSE](LICENSE). The licensing rationale is in [docs/product.md](docs/product.md#licensing).
