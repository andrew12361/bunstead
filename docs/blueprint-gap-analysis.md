# Blueprint gap analysis

How Spacestead (Stages 1–5, plus the Stage 6 platform pass) maps to
the Spaces Blueprint (`spaces-blueprint.html`, written 2027-01-01)
and the roadmap's feature-completeness matrix. Labels are honest:
**had** = already implemented before this pass, **added now** =
implemented in the Stage 6 platform pass, **documented out** =
deliberately not built (with rationale), not silently missing.

Status date: 2027-01-01. Stage 5 scheduling is implemented and
CI/GHCR verified. The platform pass is implemented locally with
tests; its gate (including a demonstrated clean-install restore)
is still pending.

| Blueprint / roadmap feature | Had | Added now | Documented out / planned |
| --- | --- | --- | --- |
| Fixed stack: React+TS frontend, TS actions, one SQLite DB per app (§1) | Yes — template, SDK, per-app `app.db` outside versions | — | Blob/file storage per space: **out** — no upload/object store; apps keep data in `app.db`. Revisit only with a concrete need. |
| Actions contract: `defineAction`, Zod request/response, typed client, JSON RPC `{action, args}`, not SSR (§3.1–3.5) | Yes — SDK + gateway envelope, 1 MiB body, 35s timeout | — | — |
| Errors/timeouts/limits/idempotency, 404 for other users' records (§3.6) | Yes — gateway/schedule limits, owner-scoped contexts return not-found | Search, secrets, export, audit follow the same owner-scoping | — |
| Action catalog/manifest published per version (§3.7) | Partial — version manifest holds builder run id/summary | — | **Planned**: no per-action name/schema catalog yet, so the scheduler UI takes a typed action name and chat cannot discover/call actions. Runtime Zod validation remains authoritative. |
| Direct dispatch bypassing frontend (§3.8) | Scheduler invokes worker directly | Webhook delivery after scheduled/manual runs | Chat/agent invocation of actions: **out** for now (builder Chat answers, does not dispatch actions). |
| SQLite ownership, WAL + pragmas, ORM/migrations (§4.1–4.4) | Yes — runner sets WAL, `foreign_keys`, `busy_timeout`; Drizzle schema in template | — | — |
| Backup: `VACUUM INTO`, boot snapshot before migrations, retention (§4.5) | Boot snapshots of control DB, newest 5 | Backups page: list boot+manual snapshots, create now, admin download, manual snapshots exempt from boot pruning | One-click restore of the live DB: **documented out** (unsafe under a running server); restore is a documented manual procedure. Snapshots cover the control DB only — full backup is the `/data` volume. Clean-install restore demonstration still owed at the Stage 6 gate. |
| Code rollback ≠ data rollback (§4.6) | Yes — immutable versions, `app.db` outside versions, deploy/rollback pointer | Export bundles source + `app.db` together for inspection/migration | Pre-deploy `app.db` snapshot/restore UI: **planned**. |
| Scheduling: definitions vs execution, kinds, IANA tz, cron + DST (§5.1–5.5) | Yes — one-time/interval/daily/weekly/monthly/cron, Vixie dom/dow, DST shift-forward/first-occurrence | — | Reminder/agent-task schedule kinds: **out** (schedules invoke app actions only). |
| Scheduler loop, idempotent claiming, overlap/missed policies, caps (§5.3, §5.6) | Yes — 15s tick, transactional conditional advance + unique occurrence key, 100/user, min interval 60s | — | — |
| Run history with input/output (§5.7) | Yes — central + per-app + per-schedule, output capped 64 KiB | Run history now also shows webhook delivery status | — |
| Execution vs delivery separation (§5.8) | Execution status only | Optional per-schedule webhook: POST JSON on success/failure, 5s timeout, no redirects, delivery status/code/error/time recorded separately; skipped runs don't notify | Email/push/chat delivery channels: **out** — webhook is the one explicit channel; LAN endpoints allowed deliberately (SSRF-shaped, trusted household, documented in security.md). |
| Build/deploy: source layout, bundling, immutable versions + pointer (§6.1–6.3) | Yes | — | — |
| Generated-code validation + repair loop (§6.4–6.5) | Yes — path/dependency allowlists, forbidden-API scan, size caps, ≤2 repairs, diffs | — | Typecheck/smoke-action validation and security scan are the parallel workspace/builder pass, not this one. Forbidden-API scan remains a speed bump, not a sandbox. |
| Gateway: authn/authz, CSP, traversal-safe static serving (§7.1) | Yes | — | — |
| Preview vs published (§7.2) | Yes — preview/deploy/rollback of versions | — | Public/shareable app URLs, custom domains: **out** (beyond Stage 6, uncommitted). |
| Worker supervision: on-demand, health check, capped restart, idle stop (§7.3) | Yes — 15-min idle stop | System page surfaces running workers; secret changes stop the worker so it respawns with fresh env | — |
| Isolation honesty (§7.4) | Process isolation, documented as crash/accident containment | Secrets doc states an app can read/exfiltrate its own secrets | Hard sandbox (per-app containers/microVMs), egress allowlist grants, resource quotas: **documented out** of the minimum. Therefore public multi-tenancy / untrusted authors: **out** — trusted household only. |
| AI builder modes Plan/Build/Chat (§8.1) | Yes | — | Real-time collaboration on one app: **out**. |
| Structured builder output, validation, budget semantics (§8.2) | Yes — JSON file ops, monthly cap pre-check, usage tracking | — | — |
| Providers, encrypted keys, masking, env overrides, test-connection, redaction, audit (§8.3) | Yes for the provider key | Same pattern extended to per-app secrets (below); audit UI makes entries visible | Live-provider verification with a real key remains an operator check; implemented-from-docs ≠ verified. Runtime AI capability grants for apps: **out**. |
| Prompt design / injection framing (§8.4) | Yes — system prompt treats source/data as data | — | — |
| Portability / export (§9) | Runner shim exists internally (worker runner) | Owner-scoped app export ZIP: current-version `source/` + `app.db` + manifest, no secrets/build output/logs, size/file caps, audited | Git sync/export per app: **planned**. ZIP import/templates and code editing are the parallel workspace/builder pass, not this one. A standalone outside-the-platform package is not shipped. |
| Data model (§10) | users/sessions/invites/spaces/apps/versions/schedules/runs/builder/settings/audit tables, hashed tokens, Argon2 + lockout, boot backup, health endpoint | `app_secrets` table; `schedules.webhook_url`; `schedule_runs.webhook_*` delivery fields | `space_members` / share roles: **documented out of the minimum** (see below). |
| Global search / command palette (roadmap matrix) | — | `/search?q=` over the user's spaces/apps/schedules, owner-scoped, linked from home + settings | Command palette: **planned** (search page is the minimum). |
| Per-app secrets & connectors (roadmap matrix) | Provider key only | Per-app secrets: AES-GCM at rest (domain-separated derivation from `SECRET_KEY_BASE`), write-only masked UI (hub + per-app page), upsert/delete, injected as `SPACESTEAD_SECRET_<NAME>` into worker env only, audit entries, excluded from exports | Connectors (OAuth etc.): **out/planned**. |
| Audit log UI (roadmap Stage 6) | Audit entries written (builder, schedules) | `/settings/audit`: admin sees all, members their own, paginated; secret/export/backup actions now audited too | Tamper-evident/external audit shipping: **out**. |
| Metrics / observability (roadmap Stage 6) | `/health`, worker logs, run history | `/settings/system`: counts (users/spaces/apps/versions/schedules/runs/audit), DB sizes, worker status, version/uptime (member-scoped where applicable) | Metrics time series, latency/error rates, Prometheus: **planned** — System page is a point-in-time summary and says so. |
| Share roles viewer/editor per space/app (roadmap Stage 6) | Per-user spaces only; invite-only accounts | — | **Documented out of this pass**: sharing touches authorization in spaces, registry, gateway, builder, schedules, secrets and export (every owner-scoped query and 404 rule), plus invite/role UX. Doing it hastily risks cross-user leaks — the exact failure the current model prevents. It needs its own scoped pass and gate; until then, each user has their own spaces. |
| Checklist pitfalls (§11.2): fake status, sandbox claims, secrets in pages, existence leaks, traversal | Stage-labeled UI, honest docs, masked keys, 404s, safe-join | Secrets never rendered back; backup download name allowlist (no traversal); export skips symlinks | — |

## What "documented out" means

These are decisions, not oversights: hard sandboxing and public
multi-tenancy would change the architecture (per-app
containers/microVMs, quotas, egress policy) and the trust model;
share roles change every authorization query; delivery channels
beyond webhook, connectors, Git sync, a metrics pipeline, and an
action catalog are each their own scoped feature. Each would get a
roadmap entry and a gate before being built, per the stage
discipline in [roadmap.md](roadmap.md).
