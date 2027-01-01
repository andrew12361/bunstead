# Spacestead product definition

## One-line definition

Spacestead is a self-hosted platform where each user has a space, prompts AI to create and edit dashboards and small apps, and runs them on their own home server — with scheduling, versioning, and data that stay on hardware they own.

## Who it is for

- **Primary:** a home-server owner (initially Unraid) who wants Muse-space-style, AI-built dashboards without giving up custody of the apps or their data.
- **Secondary:** trusted household members, each with their own space, sharing one Spacestead instance.
- **Not the target (for now):** untrusted public multi-tenancy, SaaS hosting, or enterprise deployment. The security model in [security.md](security.md) assumes users are trusted; generated code is not.

## The core experience

1. A user signs in and lands in their space.
2. They describe what they want in chat: "a dashboard tracking our home energy use," "a chore chart for the kids," "refresh this every morning at 7."
3. The AI builder generates or edits a real app: React + TypeScript frontend, TypeScript backend actions on Bun, per-app SQLite database.
4. The platform builds, validates, and deploys a new immutable version. The user can inspect what changed, roll back, and see run history.
5. Schedules invoke app actions directly — silently refreshing data or sending a reminder — without a browser being open.

Inspectability is a product feature, not a debug mode: current actions, data, schedules, source, and version history should be visible up front for every app, and historical data must never be presented as current state.

## Reference products and design bar

Spacestead is held to a professional-product bar. Feature completeness is
benchmarked against **Lovable** (prompt-first building: Plan/Build/Chat
modes, live preview, publish flow, version history, Git sync, security
scans) and **Replit** (workspace completeness: editor, console/logs,
database, secrets, checkpoints, deployments, templates/imports). The
visual design language follows **OpenHands**: dark, dense, IDE-like,
chat beside a tabbed workspace. See [design.md](design.md) for tokens
and layout rules, and the
[feature-completeness matrix](roadmap.md#feature-completeness-matrix)
for which stage delivers each expected feature. Unimplemented surfaces
appear in the shell disabled and stage-labeled — never as fake controls.

## What Spacestead is not

- **Not a general-purpose PaaS.** It runs apps it generated from its own template/SDK, not arbitrary Docker images or arbitrary repositories.
- **Not a code editor replacement.** Source is inspectable and exportable, but the primary editing loop is prompt → build → verify → deploy.
- **Not an agent runtime.** Spacestead builds and runs dashboards/apps and scheduled actions. It is not a general autonomous agent with shell access to the host.
- **Not a Muse clone.** It borrows the space model (React/TypeScript + Bun actions + SQLite + scheduler) because that model works; it has its own SDK, gateway, and control plane.

## Product principles

1. **Own your apps and data.** One `/data` volume holds everything. Export of an app's source and database must always be possible; no lock-in by design.
2. **No vaporware.** Each stage ships a verifiable slice. Documentation distinguishes implemented, in-progress, and planned behavior, and stage gates require demonstrated evidence (a booting image, a passing test, a real scheduled run) before claims are made.
3. **Generated code is untrusted.** Authorization happens in the Phoenix gateway, secrets never reach generated code unless explicitly granted, and resource limits apply per app.
4. **Manual control by default.** Schedules and automation exist only where a user created them, are visible in one place, and can be disabled or removed. Nothing runs on a schedule the user did not ask for.
5. **Boring operations.** One container, one volume, one port. Upgrades are "pull new image, restart." Backups are a directory snapshot.
6. **Feedback at stage gates.** Development proceeds in stages; each gate presents what was built, what was verified, and the decisions needed before the next stage.

## Feature map by stage

| Capability | Stage | Status |
| --- | --- | --- |
| Repo, Phoenix skeleton, Docker image, GHCR publishing, Unraid template | 1 | Implemented |
| Accounts, spaces, first-run setup, app registry (metadata only), professional shell: prompt-first home, project grid, app workspace shell, settings hub | 2 | In progress |
| Bun app runtime: template, SDK, action gateway, per-app SQLite, live preview, data browser, logs, publish | 3 | Implemented |
| AI builder: Plan/Build/Chat, prompt → generate/edit → validate → deploy, code tab, templates/import, secrets/connectors, providers/budgets, security scan, versions, rollback | 4 | Implemented (templates/import, secrets/connectors, security scan still planned) |
| Scheduling: definitions, occurrences, run history, action invocation, Activity/Schedules surfaces | 5 | Implemented locally; pending CI/GHCR verification |
| Hardening: backup/restore UI, observability, audit log, resource limits, export, Git sync, share roles | 6 | Planned |

Details and exit criteria: [roadmap.md](roadmap.md).

## Success criteria for a first useful release

A release is "useful" when the owner can, on their own Unraid server:

- install Spacestead from the template in minutes;
- create a space, prompt for a dashboard, and get a working app with persisted data;
- edit it by prompting again, see the version change, and roll back;
- schedule a refresh and see the run in history;
- back up `/data`, restore it on a fresh install, and get everything back.

Anything short of that is a development milestone, and will be labeled as such.

## Licensing

**Recommendation: MIT** for the platform code.

- The goal is a product people can run, fork, and build on; MIT maximizes adoption and matches the Elixir and Bun ecosystems' norms.
- Self-hosting is the business/usage model, so copyleft protection against hosted competitors is not a priority. If that changes, dual-licensing is easier to add later than to remove.
- Generated apps belong to the user who created them. Spacestead's license covers the platform and SDK; it should not claim rights over user-generated app source or data. The SDK/template license terms should state this explicitly when the SDK exists.
- Third-party dependencies keep their own licenses; a notices file should be added when the dependency set stabilizes.

The repository [LICENSE](../LICENSE) is MIT, copyright 2026 Andrew.
