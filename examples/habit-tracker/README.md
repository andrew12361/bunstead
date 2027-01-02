# Habit Tracker example

Spacestead default showcase app demonstrating **scheduling**: a daily
`rollDay` action meant to be wired to a Spacestead schedule on deploy.

- `server/actions.ts` exports `getDashboard`, `toggleCheckin`, `addHabit`,
  and `rollDay` actions (green accent UI in `client/`).
- Actions use the runner-injected per-app SQLite database through `ctx.db()`
  (`habits`, `checkins`, and `daily_snapshots` tables).
- `client/` is a React + TypeScript page using the typed
  `@spacestead/app-sdk/client` proxy, which POSTs `{ action, args }` to
  `./actions`. It shows current/best streaks, a today check-in toggle,
  weekly completion %, and a 12-week calendar heatmap (CSS grid).

## Seed data

On first use (empty `habits` table) five demo habits are seeded with 12
weeks of check-in history generated relative to that day, so streaks and
the heatmap look alive immediately. Seeding is idempotent — it never runs
again once any habit exists.

## Scheduling `rollDay`

`rollDay({ date? })` records an immutable daily snapshot (completion count,
%, per-habit streaks) in `daily_snapshots` and returns a summary. Wire it
to a daily Spacestead schedule on deploy, e.g. cron `55 23 * * *` to roll
the day just ending, or `5 0 * * *` passing yesterday's date. It is
**idempotent per date**: re-running for the same date returns the stored
snapshot with `alreadyRolled: true`, so retried/duplicated schedule fires
are harmless. Today flags need no explicit reset — they are derived from
check-in dates, so a new calendar day starts unchecked by construction.
The UI's "Run rollDay now" button exercises the same action manually.

Streak rule: a current streak counts consecutive days ending today, or
ending yesterday while today is still pending.

## Commands

```bash
bun install
bun test
bun run typecheck
bun run build
```

Build output goes to `dist/client` and `dist/server`.

Security note: the runner is process isolation only, not a sandbox. Generated
app code must be treated as trusted until stronger isolation is added.
