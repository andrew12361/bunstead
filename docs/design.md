# Spacestead design language

Spacestead should look and feel like a professional developer product, not an
admin panel. The visual language is **white + orange**: a warm cream page,
white cards and sidebar, burnt-orange primary actions, warm taupe borders,
and near-black warm text — the palette of the original product mockups.
The product-shape references, chosen deliberately:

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
(`--bs-*`) and mirrored into the single daisyUI **light** theme for core
components (flash messages, buttons, inputs). The root element carries
`data-theme="light"` and `color-scheme: light`. There is no dark theme.

| Token | Value | Use |
| --- | --- | --- |
| `--bs-bg` | `#faf6ef` | Warm cream page background |
| `--bs-rail` | `#ffffff` | Icon rail |
| `--bs-panel` | `#ffffff` | Sidebar, cards, inputs, tables |
| `--bs-panel-2` | `#f7efe3` | Hover surfaces, chips, thumbnails, preview bar |
| `--bs-line` | `#e3d5c3` | Warm taupe borders, dividers |
| `--bs-ink` | `#221a14` | Near-black warm primary text |
| `--bs-muted` | `#6f5f4f` | Secondary text, labels |
| `--bs-orange` | `#c05621` | Primary button/mode fills, focus rings, active tab underline |
| `--bs-orange-strong` | `#9c4221` | Orange text: links, active nav, checks, avatar initials |
| `--bs-orange-bright` | `#dd6b20` | Decorative only: logo gradient, wordmark/space dots, chart bars |
| `--bs-orange-hover` | `#9c4221` | Primary fill on hover |
| `--bs-orange-soft` | `#fdeeda` | Tinted background behind orange text (active nav, user chat) |
| `--bs-orange-line` | `#e8b98a` | Hover/active borders |
| `--bs-green` | `#276749` | Healthy / deployed / accepted / succeeded |
| `--bs-red` | `#9b2c2c` | Errors, destructive, revoked, failed |
| `--bs-amber` | `#975a16` | Pending / running / skipped |

Contrast rules (WCAG AA): orange *text* on white or cream always uses
`--bs-orange-strong` (6.5:1 on white); `--bs-orange` is for fills with
white text (4.6:1) and non-text indicators; `--bs-orange-bright` never
carries text. Status colors are the darkened green/red/amber above, each
on a matching pale tint in pills and alerts, so they stay readable on
light surfaces. Muted text is 6.1:1 on white; placeholders use `#7d6c5a`.

Code and log panels (`.bs-log`, `.bs-json`) are light warm panels
(`#fdf6ec`) with warm dark monospace text — no dark terminal panels.

Legacy aliases: `--bs-yellow` and `--bs-blue` still exist in `app.css`,
resolving to `--bs-orange-strong` and warm amber `#b7791f`, only because
controller templates inline them. New code must use the orange tokens;
the aliases go away when those call sites are renamed.

Typography: Inter with system fallbacks. Headings are extrabold with tight
tracking; body text is 15px; labels are 14px bold muted; section eyebrows
are 11px uppercase with wide tracking. Monospace (ui-monospace) is used
for logs, URLs, and code.

Shape: 10px radius on controls, 12px on inputs, 16–20px on cards and the
prompt box, pill radius on status/stage badges. Borders are 1px
`--bs-line`; elevation is a subtle warm shadow (`--bs-shadow`, deepening
to `--bs-shadow-hover` on hoverable cards), not heavy drop shadows.

## Layout rules

- **Shell** (authenticated): 64px white icon rail + 248px white sidebar +
  main column on the cream page, with a near-white topbar (title,
  subtitle, Invite / + New app actions). Below 1024px the sidebar hides
  and the rail carries navigation.
- **Sidebar**: orange-dot wordmark and instance name, search (disabled,
  planned), primary nav (Home, Projects, Templates [planned], Activity
  and Schedules [real since Stage 5, linking to `/schedules`], People,
  Settings) with the active item on an orange tint, spaces list with
  color dots and app counts, server-health card, current user with
  log out.
- **Home** is prompt-first: "What do you want to build?", a large white
  prompt box with suggestion chips, then the project grid, then spaces.
- **Project cards**: white card, warm thumbnail strip, name,
  `space · /slug · version`, description, status pill, Open/Edit.
- **App workspace**: tab bar (Preview, Code, Data, Logs, Versions,
  Schedules, Settings) with an orange active underline, chat panel with
  Plan/Build/Chat modes on the left, preview frame + light log panel on
  the right.
- **Settings** is a hub of section cards (General, People & invites,
  AI providers, Secrets, Backups, Security, System), each showing real
  state or its stage.
- **Auth** (setup/login/register) is split-screen: warm cream brand panel
  with the product promises and a white server-health card on the left,
  white form panel on the right.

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
