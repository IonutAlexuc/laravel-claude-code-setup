# RFQ Platform — Development Guidelines (sample)

> **A sample, not the whole file.** The real `CLAUDE.md` of this private
> Laravel app is about 900 lines. This copy keeps every section, but only one
> to four of its rules, word for word. A line like *"…and 6 more rules"* marks
> what was cut. Paths it names (the app code, `docs/`, most skills) are not in
> this repo. Five skills are under `.claude/skills/`, and a small code sample
> is under `examples/`.

## How to use this document

This file is the **law** — the design rules, the rationale behind them, and
the ticket codes (`ARCH-NN`, `SEC-NN`, `CODE-NN`, `PERF-NN`, `UI-NNN`) every
convention ties back to. Every rule is here, most of them in one to three
lines; read the section that matches your change before you ship it.

The **detail** — examples, skeletons, palettes, decision tables, the longer
"why" — lives in path-scoped rule files under `.claude/rules/`. Each opens
with the CLAUDE.md section it details and carries `paths:` frontmatter, so
Claude Code loads it only when it reads or edits a matching file:

| Rule file | Details § | Loads for |
|---|---|---|
| `.claude/rules/security.md` | Security (+ rich-text policy, rate limiting) | `app/Http/{Controllers,Requests,Middleware}/**`, `app/Policies/**`, `app/Models/**`, the web route files |
| `.claude/rules/testing.md` | Testing | `tests/**`, `phpunit.xml` |
| `.claude/rules/migrations.md` | Database, Migrations (+ indexes, factories) | `database/**` |
| `.claude/rules/mail-queues.md` | Email & queues | `app/Mail/**`, `app/Notifications/**`, `app/Listeners/**`, the mail views |

*…and 6 more rule files: Blade views, UI, routing, performance, the in-app
help panel and analytics.*

Three long reference sections live in `.claude/docs/` and are **imported**
(`@.claude/docs/<name>.md` under their heading): Domain glossary, Workflows &
commit conventions, Agents. An import loads in every session, exactly as if
the text were here — it is part of this file, split only to keep it readable.

For the **procedural side** of common tasks — "I'm adding a write endpoint,
what's the full pipeline?" — see `.claude/skills/`. Each subdirectory holds
a `SKILL.md` playbook that indexes back into this document by section name.

When a skill and this file (or its rule files) disagree, **this file wins** —
open a PR to update the skill. When you add a new convention, add its rule
here first (detail in the matching `.claude/rules/` file), then add or update
the skill that prescribes the workflow. One source per rule: state it fully
once and point to it elsewhere.

---

## Architecture

The repo follows a fixed pipeline for write-heavy work. Every layer
has a single responsibility — when a controller starts growing, it
nearly always means a piece of it belongs further down the stack.

### Controllers — thin HTTP adapters

A controller method should:

1. Type-hint a FormRequest (validation + authorize live there).
2. Resolve dependencies it doesn't own (Action, Service, Query) from
   the container.
3. Map the call's outcome to a redirect / view / JSON response.

That's it. Anything else (transactions, mail fan-out, mutations across
multiple aggregates, audit logging) belongs in an Action or Service.

### Actions — single transactional workflow

`app/Actions/<Workflow>Action.php`. An Action wraps one workflow that
spans multiple aggregates and has side-effects (mail, activity log,
status flips on related rows). One public method, usually named
`execute()` or `handle()`.

### FormRequest is mandatory

**ARCH-007**: no `$request->validate(` calls in controllers. Every
write endpoint has its own FormRequest under `app/Http/Requests/<role>/`.

- One FormRequest per write endpoint.
- `authorize()` owns the entire authorisation check — delegate to a
  Policy ability whenever the rule can be expressed as one.
- HTTP-status semantics that can't be expressed as a Gate (e.g. 422
  for past deadline, 409 for already-submitted) stay in `authorize()`
  with explicit `abort(<code>, '<message>')`.

### Authorization via Policies

**ARCH-008 / ARCH-006**: `$this->authorize('ability', $resource)`.
Inline `abort_unless($x->owner_id === auth()->id(), 403)` is a code
smell — promote the check to a Policy ability.

Two flavours of ability:
- **Pure ownership**: `OfferPolicy::ownedBy($user, $offer)` — answers
  only "is this MY resource?".
- **State-aware**: `OfferPolicy::update / withdraw / award /
  requestRevision` — full business rules (status + project state +
  company-status checks).

*…and 2 more: Services (one aggregate each) and Query objects for list pages.*

---

## Domain primitives

### Money — `decimal:4` always

**CODE-001 / CODE-012**: Eloquent casts for money columns use
`decimal:4`, never `float`. IEEE-754 binary floats silently break
the DB's decimal precision, leaking rounding errors into totals,
awarded values and audit-log entries.

`decimal:4` returns the value as a **string**. Views always format it
through a helper in `app/helpers/money.php` — never inline `number_format`
against a bare column.

### Status enums + set helpers

**CODE-003 / ARCH-011**: `OfferStatus`, `ProjectStatus`, etc. own
their own status sets. Never hardcode `['submitted', 'under_revision']`
arrays in controllers / queries.

```php
// ✗  whereIn('status', ['submitted', 'under_revision'])
// ✓
->whereIn('status', OfferStatus::values(OfferStatus::activeSet()))
```

### Activity log

**CODE-013**: write audit events via the `activity_log()` helper.

```php
activity_log(
    'offer.submitted',          // event_type — dotted namespace
    $offer,                     // subject Model
    $user,                      // actor User, null for system events
    [                           // metadata — flat array, consistent keys
        'rfq_number'    => $project->project_code,
        'total_price'   => round($total, 2),
        'currency'      => $offer->currency,
    ],
);
```

### Ticket-referenced comments

Every non-obvious piece of code that exists in a specific shape
because of an audit finding has an inline `// ARCH-014: …` /
`// SEC-013: …` / `// CODE-001: …` / `// PERF-007: …` comment
explaining the rationale. `git grep CODE-001` instantly tells you why
every money column is cast to `decimal:4`.

*…and 1 more: a cached lookup layer for taxonomy tables.*

---

## UI Conventions

- **Role accent colors** — One Tailwind token per role (`buyer-accent`,
  `supplier-accent`, `admin-accent`, `manager-accent`). Never a hardcoded hex
  where a token exists. Shared components take a `role` / `accent` prop; never
  sniff `auth()->user()` inside the component.
- **Pills** — Never render a status badge by hand: `<x-offer-status-badge>`,
  `<x-project-status-badge>` — palette from the enum's `badgeClasses()`,
  enforced by a source-convention test.
- **Tooltips — in-app hover popover, never native `title=`** — **UI-004**.

*…and 9 more: modals, select controls, tab bars, empty states, deadline
colours, the in-app help panel, analytics and others.*

---

## Testing

### `DatabaseTransactions`, not `RefreshDatabase`

**CODE-020**: `migrate:fresh` from empty fails (a migration depends on seeded
category rows), so the test DB is a copy of dev's schema + seed and every
test uses `DatabaseTransactions`. **Never `RefreshDatabase`.**

- **CI** — every PR into `dev` runs lint (php -l, compiled-view gate, vite
  build) and the Feature suite on GitHub Actions; it reports, Ionuț merges.
- **Factories must match schema** — When renaming or dropping a column in a
  migration, **fix the factory in the same commit**.
- **Lint the compiled views after a Blade edit** — `view:cache` is not a
  syntax check: run the compiled-view lint gate and read its whole output —
  **never pipe it through `tail`**.

*…and 4 more: parallel runs, mail / queue fakes, the test folder layout and
browser tests.*

---

## Routing

- **Per-area files, not a monolith** — **ARCH-020**: `routes/web.php` only loads
  `routes/web/{public,admin,buyer,supplier,manager,shared}.php`. Pick the file
  by role / audience, not controller namespace.
- **Route binding** — Route-model binding, never fetch-by-id in the controller
  (binding does NOT authorise — see Security).
- **Resource verbs** — Custom actions are `POST /<resource>/{x}/<action>`.
  Never `GET` for a state-mutating endpoint.
- **Throttle / rate limit** — Every public unauthenticated endpoint that does
  work needs a `throttle:<limiter>`.

*…and 5 more.*

---

## Blade views — file structure

- **Where to put a new view file** — Shared + parameterised →
  `components/<area>/<name>.blade.php`; page-local →
  `<role>/<page>/_<name>.blade.php`; full page →
  `<role>/<resource>/<action>.blade.php`. Never `partials/` (ARCH-022).
- **Authorization in views** — `@can` / `@cannot` — never re-implement a policy
  rule with a role check.
- **`{{ }}` vs `{!! !!}`** — `{{ }}` everywhere; `{!! !!}` only for a sanitised
  `*_html` accessor (ARCH-018).

*…and 9 more.*

---

## Security

The codebase has been through a 34-ticket audit (SEC-001 … SEC-034); these
are the lessons. Detail: `.claude/rules/security.md`.

### Authorization — IDOR is the #1 risk

Route-model binding does NOT authorise: **every** method taking a bound model
authorises — FormRequest `authorize()` → Policy, else `$this->authorize()`,
else a narrow `abort_unless`. Never gate on visibility alone (SEC-001).

- **Mass assignment — keep `$fillable` honest** — **SEC-010 / SEC-011**: never
  put a privileged column (role, status, ownership) in `$fillable`.
- **Rate limiting — every public endpoint** — Anything that mails, writes, burns
  CPU or confirms "is X registered" needs a throttle.
- **Information disclosure** — Same response whether an email / VAT number
  exists or not (SEC-021 / SEC-022).

*…and 8 more: rich text and XSS, file uploads, SQL `LIKE` patterns, enum
validation, redirects after login, audit logging, token flows and production
hardening.*

---

## Performance

- **Eager loading — no N+1** — Eager-load every relation a loop touches; prefer
  `loadMissing` over `load` (PERF-018); `withCount` for counts.
- **Pagination is non-negotiable above 100 rows** — No unbounded `->get()`.
- **Caching policy** — `Cache::remember` for derived data — **arrays and
  scalars only** (PERF-028); bust on the write boundary.

*…and 4 more.*

---

## Email & queues

- **`Mail::to(...)->queue(...)` — always** — Use `->queue()`, **never**
  `->send()` (SMTP pins a PHP-FPM worker).
- **`config('mail.*')` addresses** — read via `config()`, **never** `env()`.

*…and 7 more, plus a section on mail design and style.*

---

## Migrations

**Anything bound for production also gets a row in the production migration
register, in the same commit.**

- **Always write `down()`** — a data migration's `down()` may be a commented
  no-op — **never `throw` in `down()`** (it blocks the whole rollback chain).
- **Idempotent data migrations** — `updateOrInsert` / exists-check /
  `insertOrIgnore` — never assume the data is absent.
- **Forbidden in migrations** — No factories, no Eloquent `create()` (use
  `DB::table()`), no `now()` as a default.

*…and 4 more.*

---

## Domain glossary

@.claude/docs/glossary.md

---

## Time zones

**Storage**: every timestamp in the DB is UTC.
**Display**: convert to the viewer's timezone at the boundary.
**Comparisons**: do them in UTC. The viewer timezone only changes the
**display**, never the underlying ordering.

*…and the date-format helpers.*

---

## Workflows & commit conventions

@.claude/docs/workflow.md

---

## Working Style

Present a plan and wait for explicit approval before writing or modifying
files when the task involves multi-file changes, a refactor, a new feature or
a change to logic. For trivial work — single-file copy edits, class/style
tweaks, one-line fixes — proceed directly.

### Browser verification — only when asked

**Do NOT** drive the browser to verify your changes. The user verifies in
their own browser and reports back. After making a change, state plainly
what to check and stop.

---

## Agents

@.claude/docs/agents.md

---

## Skills index

| Problem | Skill |
|---|---|
| Adding a POST / PUT / PATCH / DELETE endpoint | [`create-write-endpoint`](.claude/skills/create-write-endpoint/SKILL.md) |
| Adding or changing a Policy ability / authorization rule | [`add-policy-ability`](.claude/skills/add-policy-ability/SKILL.md) |
| Adding any database migration | [`add-data-migration`](.claude/skills/add-data-migration/SKILL.md) |
| Writing a feature test | [`write-feature-test`](.claude/skills/write-feature-test/SKILL.md) |
| Reviewing a branch / PR for project conventions | [`rfq-review-conventions`](.claude/skills/rfq-review-conventions/SKILL.md) |

*…and 10 more skills in the private repo.*
