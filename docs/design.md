# Spacestead design language

Spacestead should look and feel like a professional developer product, not an
admin panel. The reference points, chosen deliberately:

- **OpenHands** for the visual language: dark, dense, IDE-like surfaces;
  chat panel beside a tabbed workspace; yellow primary, blue accent.
- **Lovable** for the product shape: prompt-first home, project = chat +
  live preview + code + version history, Plan/Build/Chat modes, publish
  as a separate step from preview, sharing roles, Git sync, security scans.
- **Replit** for workspace completeness: editor, console/logs, database,
  secrets, checkpoints/rollback, deployments, templates/imports.

Spacestead is none of these products; it borrows their proven shapes and
runs them self-hosted on the owner's hardware. Feature mapping to stages
lives in [roadmap.md](roadmap.md#feature-completeness-matrix).

## Tokens

Defined as CSS custom properties in `apps/control/assets/css/app.css`
(`--bs-*`) and mirrored into the single daisyUI dark theme for core
components (flash messages). There is no light theme; the product is
dark-first like its references.

| Token | Value | Use |
| --- | --- | --- |
| `--bs-bg` | `#0d0d10` | App background |
| `--bs-rail` | `#0a0a0d` | Icon rail, log panels |
| `--bs-panel` | `#16161b` | Sidebar, cards, inputs |
| `--bs-panel-2` | `#1c1c22` | Raised surfaces, hover, chips |
| `--bs-line` | `#2d2d36` | Borders, dividers |
| `--bs-ink` | `#f2f2f5` | Primary text |
| `--bs-muted` | `#9b9ba8` | Secondary text, labels |
| `--bs-yellow` | `#ffe165` | Primary actions, active nav, logo |
| `--bs-blue` | `#277dff` | Accent, links, focus rings |
| `--bs-green` | `#4ade80` | Healthy / running / accepted |
| `--bs-red` | `#ff6b6b` | Errors, destructive, revoked |

Typography: Inter with system fallbacks. Headings are extrabold with tight
tracking; body text is 15px; labels are 14px bold muted; section eyebrows
are 11px uppercase with wide tracking. Monospace (ui-monospace) is used
for logs, URLs, and code.

Shape: 10px radius on controls, 12px on inputs, 16–20px on cards and the
prompt box, pill radius on status/stage badges. Borders are 1px
`--bs-line`; shadows are not used for elevation — surface contrast is.

## Layout rules

- **Shell** (authenticated): 64px icon rail + 248px sidebar + main column
  with a topbar (title, subtitle, Invite / + New app actions). Below
  1024px the sidebar hides and the rail carries navigation.
- **Sidebar**: product/instance name, search (disabled, planned),
  primary nav (Home, Projects, Templates [planned], Activity and
  Schedules [real since Stage 5, linking to `/schedules`], People,
  Settings), spaces list with color dots and app counts, server-health
  card, current user with log out.
- **Home** is prompt-first: "What do you want to build?", a large prompt
  box with suggestion chips, then the project grid, then spaces.
- **Project cards**: thumbnail strip, name, `space · /slug · version`,
  description, status pill, Open/Edit.
- **App workspace**: tab bar (Preview, Code, Data, Logs, Versions,
  Schedules, Settings), chat panel with Plan/Build/Chat modes on the
  left, preview frame + log panel on the right.
- **Settings** is a hub of section cards (General, People & invites,
  AI providers, Secrets, Backups, Security, System), each showing real
  state or its stage.
- **Auth** (setup/login/register) is split-screen: brand panel with the
  product promises and server-health card on the left, form on the right.

## Honesty rules (non-negotiable)

Professional does not mean pretending. The UI must never fake capability:

1. A control for an unimplemented stage renders **disabled** with a
   `Stage N` badge (`.bs-stage`) and a tooltip naming the stage.
2. Status pills reflect real registry/runtime state only. "Running"
   appears only when a worker is actually running (Stage 3+).
3. The prompt box states what submitting does *today* (Stage 2: creates a
   draft project) next to the control, not in fine print elsewhere.
4. Health indicators report only what was actually checked (the control
   plane rendered this page from its database), never invented uptime,
   versions, or backup times.
5. Historical data is labeled historical; current state is labeled
   current. (See product principles in [product.md](product.md).)

## Components

Shared classes live in `app.css` with the `bs-` prefix: `.bs-shell`,
`.bs-rail`, `.bs-sidebar`, `.bs-nav-item`, `.bs-topbar`, `.bs-btn`
(`-primary`, `-sm`, `-danger`), `.bs-input`/`.bs-select`/`.bs-textarea`,
`.bs-card`, `.bs-pill` with per-status modifiers, `.bs-table`,
`.bs-prompt`, `.bs-chip`, `.bs-tabs`/`.bs-tab`, `.bs-mode`,
`.bs-preview-frame`, `.bs-log`, `.bs-auth`. Shared HEEx components:
`Layouts.app`, `Layouts.auth`, `FormHelpers.status_pill/1`,
`FormHelpers.project_card/1`.

Icons are Heroicons via the `<.icon>` component. No inline `<script>` in
templates; interactive behavior (prompt chips) lives in `assets/js/app.js`.
