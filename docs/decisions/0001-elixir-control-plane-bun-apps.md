# ADR 0001: Elixir control plane, Bun generated apps, one image

- **Status:** Accepted (2026-12-31)
- **Deciders:** Andrew, with Muse's recommendation

## Context

Spacestead is a self-hosted platform for Unraid/home servers where each user has a space and prompts AI to create and edit dashboards/apps, modeled on Muse spaces. It needs:

- a trustworthy platform layer: accounts, spaces, authorization, AI builder orchestration, versioning/deployments, and Muse-style scheduling;
- a generated-app layer that AI models can produce reliably and that starts fast for short-lived action invocations;
- packaging simple enough for Unraid: ideally one installable app/container with persistent appdata;
- delivery through GitHub with a GHCR image the owner can pull and run.

An earlier direction — everything, including generated dashboards, built on Elixir — was considered and superseded. Generated Elixir modules loaded into the control plane would put untrusted code inside the trusted process, and LiveView dashboards are a weaker generation target than the React/TypeScript apps models produce most reliably.

## Decision

1. **Elixir/Phoenix control plane.** Users, spaces, authentication/authorization, AI builder orchestration, app registry with immutable versions and rollback, scheduler, and the action gateway are hand-written Elixir. AI never generates control-plane code.
2. **Bun generated apps.** Each dashboard/app is a React + TypeScript frontend with TypeScript backend actions running on Bun and a per-app SQLite database, using a small Spacestead SDK (`defineAction`, Zod-validated contracts, injected `ctx.db()`). The browser calls Phoenix; Phoenix authorizes and forwards `{action, args}` JSON to the app's Bun worker. Scheduled jobs invoke actions through the same dispatch path. This is an API/RPC model, not SSR.
3. **One GHCR image initially.** The image contains the Phoenix release and the Bun binary; Elixir supervises Bun worker processes inside the container. GitHub Actions builds and publishes versioned images to GHCR. An Unraid template references the image with one port and a `/data` appdata volume.
4. **No Docker socket.** The platform does not launch sibling containers, avoiding a host-privilege escalation path.

## Consequences

Positive:

- The trusted/untrusted boundary is structural: generated code runs in separate Bun processes behind an authorizing gateway, never inside the BEAM.
- Generation quality: React/TypeScript/Bun is the stack models generate most reliably, and it matches the proven Muse spaces shape.
- Operations stay boring: one image, one volume, one port; upgrades are pull-and-restart.
- Scheduling, supervision, and concurrency live in OTP, where they are strongest.

Negative / accepted risks:

- **Process isolation is not a hard security boundary.** Inside one container, a deliberately malicious generated app may reach more than its own directory unless filesystem/egress controls hold. Mitigations are specified in [../security.md](../security.md); the product targets trusted household users, not public multi-tenancy. Per-app containers/microVMs remain a future option if direction changes.
- **Two runtimes to maintain.** Elixir and Bun versions, dependencies, and security updates both land in one image; CI must test the combination.
- **Scheduler engine is an open sub-decision.** Oban is the target for job execution, but its database requirements versus a SQLite control plane must be resolved before the scheduling stage (see [../architecture.md](../architecture.md#control-plane-database)). The scheduling model is designed to survive either choice.
- **SDK is ours to build.** There is no compatible public SDK to reuse; the template, `defineAction`, typed client, and build conventions are Spacestead deliverables (Stage 3).

## Alternatives considered

- **All-Elixir (LiveView generated dashboards):** rejected — generated code inside the trusted process, weaker AI generation target, and it abandons the proven spaces model.
- **All-Bun/Node platform:** rejected — the control plane is where OTP supervision and scheduling shine, and Andrew wants Elixir as the platform foundation.
- **Per-app Docker containers from day one:** rejected for now — requires Docker socket access (host-root-equivalent) or an external orchestrator, and complicates Unraid installation. Revisit if untrusted multi-tenancy becomes a goal.
- **Separate GHCR images for control plane and runner:** deferred — cleaner isolation story later, but two-image installs hurt the Unraid experience before the runtime design is proven.
