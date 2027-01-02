# Spacestead design language

Spacestead is a professional developer tool, and its interface now follows
the conventions of one: the visual system is **Postman-influenced** — a
dense 13px interface on white and light-gray surfaces, hairline borders,
small radii, a tree sidebar, browser-like tabs, split builder/response
panes, color-coded status pills, a dark console, and a bottom status bar —
while keeping Spacestead's own white + orange identity. No third-party
assets, logos, or trademarks are used; the borrowed ideas are interaction
patterns, mapped onto Spacestead concepts:

| API-tool pattern | Spacestead mapping |
| --- | --- |
| Top bar: workspace switcher, global search, New/Import, settings, account | Instance switcher, centered search (Ctrl/⌘K), Invite, orange **New app**, account menu |
| Left sidebar: Collections → requests tree with filter, collapsible | **Spaces → apps** tree with status dots, filter box, collapse toggle (persisted) |
| Environments / History | Templates, Schedules, Activity (recent runs) in the same sidebar |
| Browser-like request tabs | App workspace tabs: Preview / Code / Data / Logs / Versions / Schedules / Security / Settings (sticky, horizontally scrollable) |
| Method pill (color-coded) + URL + Send | `BUILD` pill + prompt box + Build button on Home; status pills color-coded like methods |
| Request builder \| response split | Builder chat \| preview split panes |
| Response status/time/size bar | Preview bar: status, `/apps/<slug> · v<n>`, Open app |
| Console drawer | Dark worker-log console panel under the preview and on the Logs tab |
| Key-value editors (params/headers/env) | Secrets/env key-value rows (`.bs-kv`) |
| Bottom status bar | Health, space/app counts, Scheduler/System links, self-hosted marker |
| Dense tables, hover states, empty states | 13px tables with sticky headers, row hover, dashed empty states |

Product-shape references remain **Lovable** (prompt-first home, chat +
preview + code + versions, Plan/Build/Chat, publish as its own step) and
**Replit** (editor, console, database, secrets, rollback, templates).
Feature mapping to stages lives in
[roadmap.md](roadmap.md#feature-completeness-matrix).

## Tokens

Defined as CSS custom properties in `apps/control/assets/css/app.css`
(`--bs-*`) and mirrored into the single daisyUI **light** theme for core
components. Light theme only; code/log panels and the auth brand panel are
deliberately dark, like a tool console.

| Token | Value | Use |
| --- | --- | --- |
| `--bs-canvas` | `#fbfbfb` | Page background |
| `--bs-rail` | `#f9f9f9` | Sidebar, table headers, status bar |
| `--bs-panel` | `#ffffff` | Top bar, cards, inputs, tables |
| `--bs-panel-2` / `-3` | `#f5f5f5` / `#ededed` | Hover / active surfaces, chips |
| `--bs-line` / `--bs-line-strong` | `#e6e6e6` / `#d4d4d4` | Hairline borders |
| `--bs-ink` / `--bs-ink-2` / `--bs-muted` | `#212121` / `#424242` / `#6b6b6b` | Text hierarchy |
| `--bs-orange-bright` | `#ff6c37` | Accent: active tab/nav bar, focus, logo gradient |
| `--bs-orange` | `#c2410c` | Primary fills (white text, 5.2:1) |
| `--bs-orange-strong` | `#b23c0a` | Orange text/links on white |
| `--bs-orange-soft` / `-line` | `#fff1ea` / `#ffc9b0` | Tinted active backgrounds/borders |
| `--bs-console` | `#1e1e1e` | Logs, code editor, JSON, toasts, auth brand |

Status colors follow the method-pill palette: deployed/enabled/succeeded
green, draft/archived/disabled gray, ready/running/pending amber,
failed/expired/revoked red, member blue. Every status also carries a dot,
so color is never the only signal.

## Type, spacing, shape

- **13px base UI**, 12.5px secondary, 11px uppercase section/table labels,
  18px page titles, 16px prompt/auth inputs. Mono for slugs, URLs, file
  paths, code, and logs.
- **4pt spacing grid**; 32px desktop controls (28px small), 6px control
  radius, 8px card radius, hairline borders, near-flat shadows (popovers
  and toasts only).
- Legacy Tailwind size/spacing utilities are densified in CSS so older
  templates land on the same scale without markup churn.
- Icons are inline Heroicons (SVG); no emoji. Focus is a visible orange
  ring; hover/active/disabled states are defined for every control;
  `prefers-reduced-motion` disables transitions.

## Components

Buttons (primary orange, secondary bordered, danger), inputs/selects/
textareas with orange focus ring, segmented Plan/Build/Chat control,
status pills, cards (app cards with initial tile + mono slug + status
footer), tables in `.bs-table-wrap` (sticky header, row hover), tabs,
account dropdown menu, dark toasts (bottom-right), dashed empty states,
skeleton shimmer class, key-value rows, file tree, chat bubbles (user
tinted, assistant ruled), preview frame with URL bar, dark console.

## Responsive rules

Breakpoints: **1180px** (narrower tree/workspace), **1023px** (workspace
panes stack, builder un-sticks), **768px** (mobile), **400px** (small
phones). Verified at 1440, 834 (tablet), 390, and 360 with zero horizontal
overflow on every page.

Mobile (≤768px) is a first-class layout, not a shrunk desktop:

- **Bottom navigation** (Home, Apps, Schedules, Search, Settings) with
  safe-area padding; sidebar and status bar hide.
- Top bar collapses: search becomes an icon, Invite hides, New app and
  account stay.
- **Chat/preview toggle** in the app workspace — one pane at a time,
  labeled with the current tab; tabs scroll horizontally.
- Page actions go full-width; cards stack; the prompt box stays primary.
- Tables scroll inside their container at natural column width with a
  **sticky first column** — never squished, never page overflow.
- Touch targets ≥44px (buttons/tabs/inputs), 16px input text so iOS does
  not zoom on focus, `viewport-fit=cover` + safe-area insets.
- Auth becomes a compact dark brand strip over the form.

## Shell behavior (assets/js/app.js)

Sidebar collapse persisted in `localStorage`; tree filter narrows
spaces/apps live; Ctrl/⌘K focuses global search; account menu closes on
outside click; builder mode segmented control syncs with its radios;
mobile pane toggle switches chat/preview. All progressive enhancement —
every page works as plain server-rendered forms without JS.
