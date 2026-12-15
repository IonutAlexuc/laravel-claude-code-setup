---
paths:
  - "resources/views/**"
  - "resources/js/**"
  - "resources/css/**"
  - "tailwind.config.js"
  - "app/Enums/{Offer,Project,Company,RfqInvitee}Status.php"
---

Details CLAUDE.md § "UI Conventions". "Rule N" = `tests/Feature/Views/BladeSourceConventionsTest.php`. The help panel (UI-005) and Umami analytics detail sit in `help-panel.md` / `analytics.md`, loaded by their own files.

## UI Conventions

### Role accent colors (canonical)

| Role | Token | Hex | Feel |
|---|---|---|---|
| Buyer | `buyer-accent` | `#34C759` | macOS green |
| Supplier | `supplier-accent` | `#BF5AF2` | macOS purple |
| Admin | `admin-accent` | `#007AFF` | macOS blue |
| Manager | `manager-accent` | `#4F46E5` | indigo (oversees buyers + suppliers) |

Tokens in `tailwind.config.js`: `bg-<role>-accent`, `text-<role>-accent`,
`bg-<role>-accent-light` (tint), `…-hover` — never a hex or raw `indigo-600`
where a token exists. Manager's neutral companion is `slate` (role pills
`bg-slate-100 text-manager-accent`); its accent covers the manager sidebar,
profile, dashboard, the impersonation banner while a Manager acts
(`bg-manager-accent`) and `<x-wizard.combo-select accent="manager">`; the mail
theme uses the same indigo (`resources/views/vendor/mail/html/themes/manager.css`).
Role-agnostic components take a `role` / `accent` prop and map it to the token
(`components/invite/*`: `match($role){…'manager'=>'manager-accent'…}`) — never
sniff `auth()->user()` inside the component.

### Award status color — yellow-400, not green

An award is a thing that *happened*, not a role: gold whoever looks — "Awarded"
badge and "View Award →" supplier button `bg-yellow-400 text-yellow-900`, audit
award dot `bg-yellow-400`, "won" verb `text-yellow-600`. Buyer green and
supplier violet are role colours for that role's actions and headers — so the
buyer's "Award Contract" *action* button on the offers comparison stays green.

### Pills

Two flavours, different roles — don't mix them. **Never render either by hand**
(ARCH-001 / ARCH-021 closed 19+ inline duplicates); the component owns size,
label, palette, icon.

- **`<x-cert-pill :name>`** — one axis: held (`bg-blue-50 text-blue-600`) vs
  `status="missing"` (`bg-red-50 text-red-500`); `inline` adds `align-middle`.
- **`<x-offer-status-badge :status>`** (ARCH-037) / **`<x-project-status-badge
  :status>`** (ARCH-052) — palette from the enum's `badgeClasses()`, no palette
  of their own; a new case updates the enum first. `compact` = table-row size
  (`px-2 py-0.5 text-[10px]`). Offer: `label="…"` overrides the enum label (the
  admin offer pages keep Lost and Rejected apart), default slot = leading icon,
  `buyer` = buyer-view Rejected (see the palette below). Project: text from
  `badgeLabel()` ("RFQ Cancelled"), header size with icon by default,
  `:icon="false"` for count pills. Rule 16 fails on a hand-rendered offer badge,
  and its project half on a view that reads the palette or re-tabulates it by
  status value.
- **`<x-project.category-pills>`** (UI-034) — a category path as indigo pills.
  The component owns the markup AND the levels: `compact` = the last 2 levels
  (list rows, cards), `full` = the whole path (an RFQ's or an offer's identity
  line / header). Pass the path and the variant; never `array_slice` the
  category parts in the caller, never draw a category pill by hand (the token
  page had a third style). `bare` drops the wrapper when the caller's own flex
  row also holds other chips. The guard added under UI-034 fails on a
  hand-rolled category-path pill.

### Select dropdowns — Alpine, never native `<select>`

**UI-003**: every selection control in a user-facing form is
`<x-wizard.combo-select>` (`components/wizard/combo-select.blade.php` — props
there) — a native `<select>` renders OS chrome, unthemed and unsearchable.
Rule 6 fails on a native one.

- **Self-posting** (default): pass `name` → own hidden input. **Parent-bound**:
  omit `name`, add `x-model="var"` (`x-modelable`) when a sibling reveal depends
  on the choice (the token-page "Other (specify)" lead-time / warranty fields in
  `rfq/token-page.blade.php`).
- **`accent` matches the surface** — buyer green (default), supplier violet,
  manager indigo; rule 20 requires a literal `accent="supplier"` under
  `supplier/` (shared multi-role forms take `:accent` as a prop).
- Search appears by itself above 10 options; `force-search` shows it on a short
  list (r27-12: the offer forms' Incoterms / Payment terms).
- The bespoke pickers (`country-multiselect`, `cert-multiselect`,
  `category-picker`, `date-picker`) stay — flags, chips, calendars.
- **File-scoped exception (decided 2026-07-30):** the hour/minute `<select>`s of
  `components/wizard/date-picker.blade.php` and
  `supplier/offers/_date-time-picker-panel.blade.php` stay native (the OS wheel
  wins for a fixed 24×60 space, especially on mobile) — only those two files,
  the exact allowlist of rule 6 (`docs/mobile_remediation_plan.md` § 6.1). A new
  native `<select>` anywhere else in a user-facing form is a UI-003 violation.
- Admin-only filter bars may keep native selects for now (UI-003 is enforced on
  user-facing forms first); convert opportunistically.

### Tooltips — in-app hover popover, never native `title=`

**UI-004**: a tooltip is always the in-app popover — the browser's `title="…"`
renders as unstyled OS chrome with a ~1s delay (same reasoning as UI-003).

```blade
<span class="relative group/xyz cursor-pointer">
    DAP
    <span class="hidden sm:block pointer-events-none absolute top-full left-1/2 -translate-x-1/2 mt-1.5
                 w-max max-w-[260px] px-2.5 py-1.5 rounded-lg text-xs text-gray-800 bg-white
                 border border-gray-200 shadow-md leading-relaxed text-center
                 opacity-0 group-hover/xyz:opacity-100 transition-opacity duration-100 z-20">Delivered at Place</span>
</span>
```

**Named group** (`group/vis`, `group/inco` — a bare `group` collides with an
ancestor group); `hidden sm:block` (hover means nothing on touch — keep the
label self-sufficient on mobile; rule 2); `pointer-events-none` so it can't eat
its own hover; above (`bottom-full mb-1.5`) or below (`top-full mt-1.5`); `z-20`
clears sibling cards. Canonical: the Public/Private badge in
`components/project/header-badges.blade.php` (`group/vis`), the Incoterms /
Payment metrics in `components/award/summary-panel.blade.php`. `title` on a
non-tooltip element (an icon-only button's accessible name, no popover wanted)
is fine.

### In-app help — the panel, never a modal

**UI-005**, stated in CLAUDE.md; detail in `.claude/rules/help-panel.md`.

### Analytics — Umami through `rfqTrack`

Stated in CLAUDE.md; detail in `.claude/rules/analytics.md`.

### Company identity line

`<x-company-line>` renders **🇩🇪 DE · Bauer Präzisionstechnik** (flag + uppercase
ISO2 + display name), optionally `· Markus B.` where attributing to a person
matters (messaging, activity): `:company` (needs `country` eager-loaded, else
the flag is silently omitted), `:user` (`· First L.`), `compact` (dense rows),
`nameClass` (default `text-gray-900 font-medium`). Never `<x-country-flag …>
{{ $company->trade_name }}` by hand — the drift that gave 19+ pill duplicates
pre-ARCH-001. Display name `trade_name ?: legal_name` is
`$company->display_name` (`Company::displayName()`, ARCH-067): headings, titles
and mail lines read it, rows use the component (fallback + truncation);
`test_views_do_not_compose_the_company_display_name` guards the views. A
`DB::table()` row has no accessor — compose it there.

### Status colour palette (per enum)

`OfferStatus` / `ProjectStatus` / `CompanyStatus` / `RfqInviteeStatus` own their
palette in `badgeClasses()` — read the enum; never hardcode it elsewhere.
Semantic logic: green = good outcome, amber = needs attention, red = failed /
final-bad, gray = inactive / final-neutral, blue / indigo / purple = mid-flow
(offer Submitted uses `bg-supplier-accent/10 text-supplier-accent`). Everything
is `bg-<color>-50` so chips read at small sizes — except **Awarded / Won, the
only solid colour: award gold `bg-yellow-400 text-yellow-900`**. The decisions:

- **ProjectCancelled** (offer) = cancel red `bg-red-50 text-red-600`, the same as
  `ProjectStatus::Cancelled` (r9 item 16); Withdrawn `bg-red-50 text-red-500`;
  Lost / Rejected / Expired stay gray `bg-gray-100 text-gray-400`.
- **Rejected, buyer / admin view** = `bg-red-50 text-red-600`, label "Rejected" —
  `badgeClasses(buyerView: true)`, i.e. `<x-offer-status-badge … buyer />`
  (r16-14); **never** on a supplier / manager / token surface (rule 16).

### Deadline colouring

Project deadlines (Q&A / Offer / Decision), classified by the `$pmDeadlineState`
closure in `resources/views/components/project/header-meta.blade.php` — use the component:

| State | Dot | Label text | Time text |
|---|---|---|---|
| Project cancelled or awarded (overrides all) | `bg-gray-300` | `text-gray-400` | `text-gray-400` |
| Deadline passed | `bg-red-400` | `text-red-600` | `text-red-400` |
| Within 48h (soon) | `bg-orange-400` | `text-orange-600` | `text-orange-400` |
| > 48h away (fine) | `bg-green-400` | `text-gray-900` | `text-gray-500` |

Cancelled overrides everything — a past deadline of a cancelled project is gray,
not red. Awarded is final and overrides the same way (2026-10-26): its "Bidding
closed" keeps the wording but reads gray; only a cancelled project drops the
"closed" text.

Supplier offer-list rows (`supplier/offers/_offer_identity.blade.php`, the
identity block of every My Offers tab) use a **compact inline scheme**, text
colour only, no dot: within 48h → `text-orange-500` on "Deadline {date}";
passed → `text-red-500`, the date replaced by "Passed"; decision date passed →
`text-red-500` on "Decision {date}"; otherwise inherited `text-gray-400`. (This
section once described a 24h-red / 48h-amber scheme in a
`supplier/offers/_list.blade.php` that no longer exists — corrected 2026-10-08.)

Both schemes read `display_timezone()` — the viewer's `timezone`, UTC when none;
the buyer's zone on the token page (r28-25). Header surfaces (header card,
project show, supplier project card) use `<x-project.header-meta>`, offer-list
rows `_offer_identity`. **Don't invent a third palette.**
