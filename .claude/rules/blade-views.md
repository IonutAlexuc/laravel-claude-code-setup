---
paths:
  - "resources/views/**"
  - "app/View/**"
---

Details CLAUDE.md § "View Structure" and § "Blade views — file structure", plus the compiled-view lint gate of § "Testing". The static guards cited as "rule N" live in `tests/Feature/Views/BladeSourceConventionsTest.php`.

## View Structure

### Components vs. Partials

Three kinds of shared fragment, three homes:

1. **Components** — `resources/views/components/`: cross-role UI that must
   render identically (status pills, flags, empty states, audit timelines).
   Each declares `@props([...])`. Families get a subfolder
   (`components/audit/timeline.blade.php` → `<x-audit.timeline>`); **ARCH-024**:
   the same for project-, offer-, wizard-specific ones
   (`components/project/header-card.blade.php`).
2. **View-local helpers** — `_`-prefixed, beside their parent view, never under
   `partials/` (`buyer/projects/_project_header.blade.php`, consumed via
   `@include('buyer.projects._project_header', [...])`).
3. **Legacy `partials/`** (`partials/`, `profile/partials/`, `buyer/partials/`) —
   **ARCH-022**: no new file under any `partials/` folder; when you touch one,
   move it to `components/` or to the parent role folder as a `_` file. Rule 17
   (ARCH-038) lists the four legacy files left by path; the list only shrinks.

### Rich-text Sanitisation Policy

**ARCH-018**: sanitised ONCE, at the write boundary (`HtmlSanitizer::clean()` on
save, accessor returns as-is, views echo `{!! $model->field_html !!}`). Full
statement + the three steps for a new rich-text column:
`.claude/rules/security.md` § "Rich text & XSS".

### `@include` vs `<x-...>`

**ARCH-025**: a parameterised include
(`@include('buyer.projects._status_badge', ['status' => $x])`, retired under
ARCH-052) should be the component form (`<x-project-status-badge :status="$x" />`)
— `@props` declares the contract and IDE tooling reads it. Parameter-less
fragments (`@include('partials.flash-notice')`) may stay. Opportunistic: when you
touch a parameterised `@include` for any other reason, convert it.

---

## Blade views — file structure

### Where to put a new view file

The decision tree is CLAUDE.md § "Blade views — file structure". A fragment
shared across roles is never a new `partials/` file (ARCH-022) — promote it to a
component.

### Page-level layout

```blade
@extends('layouts.buyer')   {{-- .supplier .manager .admin .public .guest .popup --}}
@section('title', 'Published Projects')
@section('content')
    {{-- header (border-l-4 title block + @can-gated primary action) → flash → content --}}
@endsection
```

`buyer/projects/index.blade.php` is the reference page. Layouts in
`resources/views/layouts/`: `buyer.blade.php`, `supplier.blade.php`,
`manager.blade.php`, `admin.blade.php` (role sidebar), `public.blade.php`
(marketing / token pages), `guest.blade.php` (login / register), `popup.blade.php` (bare
chrome for a page opened in its own window). The Breeze `app.blade.php` /
`navigation.blade.php` chain was dead and removed under ARCH-061.

### Naming

Full page: kebab-case action (`buyer/projects/index.blade.php`). Page-local
helper: `_<noun>.blade.php`. Component: kebab-case noun
(`components/cert-pill.blade.php`); family: `components/<area>/<noun>.blade.php`
(`components/wizard/date-picker.blade.php`). Wizard step: `steps/<n>.blade.php` (`buyer/projects/steps/1.blade.php`).
Underscores in folder names are fine; in file names they mean page-local —
never lift a `_` file into `components/` without renaming.

### Authorization in views

`@can` / `@cannot` against the policy (`@can('update', $offer)`) — never
re-implement the rule. A button for two roles is two `@can` blocks, not an
`@if (auth()->user()->role === …)`.

### Forms — error display + CSRF

Always `@csrf`; always `old('field')` so a validation error doesn't wipe the
form; always `@error('field') … @enderror` next to the input (`text-xs
text-red-600 mt-1`), not in a far-away summary. `<x-input-error
:messages="$errors->get('title')" />` is fine too — one style per form. File
inputs: `enctype="multipart/form-data"`, and the AJAX Spatie MediaLibrary
uploader component where possible.

### Alpine.js + shared factory functions

A component's JS factory (`x-data="rfqDatePicker()"`) is declared inside
`@once <script>function rfqDatePicker(initialIso) { return {…}; }</script> @endonce`
so it emits once per page however many instances render. Blade parses `@once`
even inside a JS comment — escape it with `@{{ … }}` or rephrase.

### `{{ }}` vs `{!! !!}`

`{{ }}` everywhere. `{!! $model->field_html !!}` only for sanitised rich text
(project descriptions, buyer "about", SitePage content — ARCH-018); never
`{!! $userInput !!}` against a raw column — sanitise on save and add an
accessor. Plain-text line breaks: `@nl2br($value)` (SEC-030), immune to the
"escape then concatenate" footgun.

### Inline class lists

Long inline Tailwind lists are the house style — don't move one into a CSS file
or a `@php $classes = …` variable to shorten markup. Past ~120 chars, prefer a
component, and inside it `$attributes->class(['base', 'bg-blue-50 text-blue-600'
=> $cond])` (see the `add-blade-component` skill).

### Modal pattern

Modals live in the page's co-located `_modals.blade.php`
(`buyer/projects/_modals.blade.php`); no new modal library. **Use
`<x-ui.modal>`** (`components/ui/modal.blade.php` — read its docblock): it
bakes in the blur + dim overlay, body scroll lock incl. the Turbo cleanup, Esc,
click-outside, the X and the transitions. Hand-rolling is how only 22% of 51
modals locked body scroll and 51% closed on click-outside. Rule 18 (UI-002,
ARCH-039) fails on a hand-rolled `fixed inset-0` overlay; its allowlist only
shrinks.

```blade
<div x-data="{ open: false }">
    <button @click="open = true">Open</button>
    <x-ui.modal state="open" maxWidth="lg">
        <x-ui.dialog-head title="Delete this draft?" tone="danger" icon="M6 18L18 6M6 6l12 12">
            The draft and its files are removed. This cannot be undone.
        </x-ui.dialog-head>
        <div class="pl-14 mt-4">…body: fields, a note…</div>
        <x-slot:footer>…Keep / Yes, Delete…</x-slot:footer>
    </x-ui.modal>
</div>
```

- **Every dialog has the same three parts (UI-033, Ionuț 2026-09-28 /
  2026-12-04):** (1) the head — `<x-ui.dialog-head>`: round icon in the
  dialog's tone, title, optional info line (props in its docblock; tone =
  red for a destructive act, amber for a reversible stop, the role accent
  for a create / edit, grey otherwise); (2) the body, aligned under the title
  with `pl-14`; (3) the buttons at the bottom. Never draw a dialog header by
  hand. Only panels that are not dialogs (lightbox, screenshot zoom, the
  full-screen category browsers, the image cropper, a document reader) skip
  the head, and they say so on the modal itself — the guard added under
  UI-033 fails on any other `<x-ui.modal>` without the head.

- Props: `state` (required — the assignable Alpine boolean), `maxWidth`
  (`sm`…`4xl`, default `lg`), `closeable` (default true; false = button-only
  dismissal), `class` overrides the card frame wholesale for panel-style
  dialogs (segmented header/body/footer instead of the `p-8` block).
- The footer slot is optional: use it when there is entered data to abandon or
  an action to decline; skip it on read-only dialogs (a Cancel next to the X is
  noise). **Buttons that submit a form stay INSIDE that form** — the default
  slot, not the footer. Or put the confirm in a separate `<form id="…">` outside
  any wrapping form and reference it with `form="…"` (the Delete-draft modal in
  `buyer/projects/wizard.blade.php`).
- **UI-002 — every modal, hand-rolled ones included, MUST while open:**
  (1) blur + dim the background (`bg-black/40 backdrop-blur-sm` — the dim alone
  isn't the house style); (2) lock body scroll by toggling `overflow-hidden` on
  `<body>` via `x-effect` keyed on the same flag as `x-show` (rule 5: never
  assign `document.body.style.overflow`). Card frame: single-block `p-8` (not a
  segmented `bg-gray-50` footer bar), `rounded-2xl shadow-xl w-full max-w-lg
  mx-4`; `max-w-md` only for terse confirms.
- **No `x-teleport`** — Turbo Drive orphans teleported nodes across visits.
- **Never emit a modal inside the sidebar `<aside>`.** Its
  `transition-transform` / `-translate-x-full` (MOB-03 mobile drawer) makes it
  the containing block for `position: fixed`, so `fixed inset-0` centres in the
  15rem sidebar (bit the feedback widget, fixed on `feat/feedback-widget-polish`).
  Trigger in the sidebar, dialog at the end of `<body>`, wired by a window event
  (`$dispatch('x-open')` ↔ `@x-open.window="open = true"`), not shared Alpine
  state — `components/feedback/{trigger,modal}.blade.php`.
- Nowhere else in the authenticated layouts is there a transformed ancestor: an
  off-centre modal outside the `<aside>` is a stale compiled-view cache
  (`php artisan view:clear` + hard reload) before it is CSS.

### Tab bars

Two patterns; don't invent a third. When adding a tab, extend the array fed to
the partial — don't open-code a tab bar.

1. **In-page section tabs** (one project's Overview / Offers / Messages / Audit)
   — inside the white content card, `border-b` underline at its top:
   `buyer/projects/_tab_bar.blade.php`.
2. **Pill-tabs for list-page filters** (Published / Draft / Awarded / Cancelled;
   All / Unread / Awaiting) — coloured pills above the card, icon + label +
   count, solid active / bordered-white idle: `buyer/projects/_projects_nav.blade.php`,
   `messages/inbox.blade.php`. Full spec (palette per semantic role, sizes,
   active-as-span, hide-zero-counts): the `add-pill-tabs` skill.

### Empty states

`<x-empty-state>` (ARCH-013), never an inline illustration + copy block — rule 26
(ARCH-057) fails on the hand-rolled `shadow-sm p-12 text-center` card. Props in
`components/empty-state.blade.php`: `title`, `message` (`body` is an alias),
`cta` + `href`, `accent`, `bare` (no card shell, for an empty state inside a
panel).

### Icons

Inline SVG, no icon library, sized with Tailwind (`w-4 h-4 shrink-0`). The
canonical SVG for a repeated icon lives in its component (page-header,
empty-state, …); once the same SVG is in 3+ places, extract it.

### Cards

`<x-card>` (ARCH-016) for the standard white card; variants via props
(`padding`, `overflow`), not inline restyling.

---

### Lint the compiled views after a Blade edit

`php artisan view:cache` is not a syntax check. Blade resolves component tags
before it knows it is inside a `<script>`, so a `<x-…>` there — even in a JS
comment — opens a component that never closes: `view:cache` writes malformed
PHP, reports success, and the page dies at render time with an unrelated
"unexpected end of file, expecting elseif or else or endif" pointing at neither
your file nor your line. Two docblock lines took both messaging modals down this
way (mobile remediation plan § 13 item 1). After any Blade change, run the gate:

```bash
docker compose exec -T php-fpm bash -c 'php artisan view:clear >/dev/null; php artisan view:cache >/dev/null || { echo "GATE FAIL: view:cache errored"; exit 1; }; fail=0; for f in storage/framework/views/*.php; do php -l "$f" >/dev/null 2>&1 || { echo "LINT FAIL: $f"; fail=1; }; done; php artisan view:clear >/dev/null; [ "$fail" = 0 ] && echo "GATE PASS"; exit $fail'
```

**Do not pipe it through `tail`**, and read its whole output. The older
`view:cache && lint && view:clear` one-liner printed `LINT FAIL: …` and then
`Compiled views cleared successfully`, so `| tail -1` showed the reassuring line
and threw the failure away — a gate that passes a page dying at render time is
worse than none. The form above makes the verdict the last line.

- A `'` inside a double-quoted component attribute is fine; a BACKSLASH-escaped
  `\'` is not — Blade escapes it again into the PHP array, the string closes
  early: `syntax error, unexpected identifier "s", expecting "]"` at the tag.
  Write the apostrophe plain or rephrase.
- Rule 8 guards the `<x-` case statically; the gate catches the rest of the
  class. Rule 8 also covers `@props([ … ])`, where the lint is no help: a
  component tag in a props docblock compiles to valid PHP, `php -l` passes and
  the page dies with `Undefined variable $component`. (A `<x-…>` inside
  `@php … @endphp` is harmless — Blade lifts those blocks out first.)
