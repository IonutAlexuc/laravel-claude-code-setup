---
description: Use this skill when reviewing a branch / PR / commit for RFQ-specific conventions — the project-specific layer that the built-in `code-reviewer` agent doesn't know. Indexes the ARCH/SEC/CODE/PERF ticket codes documented in `CLAUDE.md` so a review can cite them concretely, and prescribes the verification commands per category.
---

# RFQ Review Conventions

## When to use

You're reviewing code — yours or someone else's — and you need to check the RFQ-specific conventions that aren't generic Laravel best practices. Use this skill when:

- The user says "review this branch / PR / commit / change"
- You're about to commit something non-trivial and want a self-check pass
- A code-reviewer agent is being driven through this codebase — feed it this skill as project context

**This is NOT a generic code review skill.** It indexes the 50+ ticket codes (ARCH-*, SEC-*, CODE-*, PERF-*) documented in `CLAUDE.md` so reviews can cite specific tickets. For generic concerns (test coverage, naming, dead code), use the built-in code-reviewer agent — this skill complements it.

## How to use

When invoked, walk through the 7 categories below in order. For each, run the suggested grep / inspection and surface findings as `[TICKET-NN]` references so the author can grep CLAUDE.md for context. The expected output shape is at the bottom.

---

## Category 1 — Controller / FormRequest / Policy boundary

| Ticket | Check | Verification |
|---|---|---|
| **ARCH-007** | No `$request->validate(...)` in controllers; every write endpoint has a FormRequest | `git grep -n '\$request->validate(' app/Http/Controllers/` should be empty |
| **ARCH-008 / ARCH-006** | No `abort_unless($x->owner_id === auth()->id(), 403)` — promote to Policy | `git grep -nE 'abort_unless\(.*owner_id|abort_if\(.*->id\(\)' app/Http/Controllers/` |
| ARCH-007 (delegation) | FormRequest `authorize()` delegates to a Policy via `$this->user()->can(...)` | Read each `Http/Requests/*Request.php` touched in the diff |
| **ARCH-020** | New routes live under `routes/web/<role>.php`, not `routes/web.php` | Diff includes route changes only in `routes/web/<area>.php` |
| Controller thinness | New controller methods stay under ~15 lines, no business logic | Read each touched controller method |

If any check fails, the fix likely belongs to `create-write-endpoint` skill territory.

---

## Category 2 — Security checklist (mass assignment, XSS, IDOR, rate limiting)

The canonical version is at **CLAUDE.md § "Security review checklist for new endpoints"**. Citing here for quick reference:

| Ticket | Check | Verification |
|---|---|---|
| **SEC-010 / SEC-011** | Privileged columns NOT in `$fillable` — `User`: `role`, `roles`, `status`, `email_verified_at`, `company_id`; `Company`: `status`, `approved_at`, `approved_by`, `admin_notes`, `verified_at`, `verified_by`; `Project`: `buyer_company_id`, `status`, `awarded_value`; `Offer`: `status` (CLAUDE.md § "Mass assignment") | `git grep -A 40 'protected \$fillable' app/Models/<touched models>` |
| **ARCH-018 / SEC-006/007/008** | Rich-text inputs sanitised once at write boundary via `HtmlSanitizer::clean()` | Look for `description`, `message`, `body` fields in FormRequest/Action — confirm sanitize call |
| **SEC-004** | Privileged state changes call `activity_log()` inside the Action / Service | `git grep -n 'activity_log(' app/Actions/ app/Services/` for the touched files |
| **SEC-012/013/014** | Anonymous endpoints have a named RateLimiter with `// SEC-NNN:` comment | `git grep -n "RateLimiter::for" app/Providers/RateLimitServiceProvider.php` (ARCH-075) — every limiter should have a SEC-tag comment |
| **SEC-017** | State-mutating anonymous endpoints are POST, not GET | Read `routes/web/public.php` — every state-mutating route is `Route::post`/`patch`/`delete` |
| **SEC-021 / SEC-022 / SEC-026** | Email-enumeration endpoints return uniform response shape | Look for password-reset / email-lookup / register flows — same flash / status regardless of email existence |
| **SEC-024** | Token-page endpoints have a state gate (token valid + project in actionable state) | Read FormRequest `authorize()` for token routes |
| **SEC-023** | LIKE/ILIKE wildcards escaped via `addcslashes($v, '%_\\')` | `git grep -nE "ILIKE.*\\\$|like.*\\\$" app/` — every match needs prior `addcslashes` |
| SEC-020 | `redirect()->intended()` URL validated against user's role prefix | `git grep -n 'redirect()->intended' app/Http/Controllers/` |

For anonymous endpoints specifically, drive the review off `add-public-endpoint`'s checklist — it's the superset.

---

## Category 3 — Money & domain primitives

| Ticket | Check | Verification |
|---|---|---|
| **CODE-001 / CODE-012** | Money columns cast as `decimal:4`, never `float` | `git grep -nE "'(unit_price\|total_price\|negotiated_price\|submitted_price\|estimated_budget\|budget_range_m..\|awarded_value\|.*_cost)'.*=>.*'(float\|decimal:[0-3])'" app/Models/` should be empty |
| Money formatting | Views format via `format_budget_short()` (budgets) / `format_offer_money()` (offer money) helpers, not inline `number_format()` | `git grep -n "number_format(" resources/views/` — any hits on money values need helper substitution |
| **CODE-003 / ARCH-011** | No literal-string status arrays (`['submitted', 'under_revision']`) — use enum set helpers | `git grep -nE "whereIn\(.*status.*,\s*\[" app/` — every match should be `OfferStatus::values(...)` |
| **PERF-005** | Hot-path taxonomy reads go through `LookupCache` | `git grep -nE "DB::table\('(countries\|industries\|certifications\|incoterms\|payment_terms\|company_(sizes\|types)\|turnover_ranges\|categories)'\)" app/` outside `LookupCache.php` → drive through LookupCache instead |

---

## Category 4 — Performance / N+1

| Ticket | Check | Verification |
|---|---|---|
| PERF (eager loading) | List endpoints `->with([...])` matches what the view actually accesses | Pull up the controller's `->with(...)` call AND the view's `$x->relation->prop` chains — they must match |
| **PERF-001** | List views don't lazy-load relations inside `@foreach` | `git grep -nE "@foreach.*\\\$.*->[a-z]+\\?->" resources/views/` — review hits for hidden lazy-loads |
| N+1 guards | Performance-sensitive surfaces have `tests/Feature/Performance/*EagerLoadTest.php` covering them | Check whether the change touches a known-N+1-guarded surface; if yes, ensure the guard still passes (assertion-level, not just "test runs") |
| Query count | Diff doesn't introduce a new `DB::table(...)->...->get()` inside a Blade component | `git grep -n "DB::table\|DB::raw" resources/views/components/` should be empty |

---

## Category 5 — Audit logging coverage

| Ticket | Check | Verification |
|---|---|---|
| **SEC-004** | Every new privileged write calls `activity_log()` inside an Action / Service | Read each touched Action / Service — privileged writes (status transitions, mail sends, admin gating, money writes) need a log entry |
| **CODE-013** | `activity_log()` uses dotted `event_type` (`project.awarded`, not `projectAwarded`) | `git grep -n "activity_log\('" app/` — every event_type matches `^[a-z_]+\.[a-z_]+$` (possibly with a `.qualifier` third segment) |
| Spec sync | New `event_type` is also in `docs/audit_log_spec.md` § Part 5 | `diff` the touched events against the spec |
| Timeline render | New `event_type` has match arms in `resources/views/components/audit/timeline-rows.blade.php` | `grep -nE "match.*event_type" resources/views/components/audit/timeline-rows.blade.php` — every new event has an arm in `$dotColor` + `$title` |

If category 5 fails, the fix is the `audit-log-event` skill — point the author there.

---

## Category 6 — UI conventions

| Convention | Check | Verification |
|---|---|---|
| **ARCH-001 / ARCH-021** | Cert pills via `<x-cert-pill>`, status badges via `<x-offer-status-badge>` — no inline duplicates | `git grep -n 'bg-blue-50.*text-blue-600' resources/views/` outside the component → likely a hand-rolled cert pill |
| **ARCH-037 / ARCH-052** | Status palette lives only on the enum's `badgeClasses()`; new status case uses an existing semantic colour (CLAUDE.md § "Status colour palette (per enum)") | Diff includes `badgeClasses()` arm → confirm against palette table; rule 16 of `tests/Feature/Views/BladeSourceConventionsTest.php` fails on a hand-rendered badge |
| Award gold | "Award / Won" badge uses `bg-yellow-400 text-yellow-900` everywhere, regardless of role surface | `git grep -nE 'bg-(green|supplier-accent).*Award\|Award.*bg-(green|supplier-accent)' resources/views/` — should be empty |
| Deadline colours | Project-header surfaces use `<x-project.header-meta>`; supplier offer-list rows use `supplier/offers/_offer_identity.blade.php`'s inline scheme (CLAUDE.md § "Deadline colouring") — no third palette | `git grep -n 'text-red-600\|text-orange-600\|text-amber-600' resources/views/` outside header-meta + list — review each |
| **ARCH-025** | A parameterised `@include` touched in the diff is converted to an `<x-…>` component with `@props` | Diff: `@include('…', [...])` hits on touched lines |
| **ARCH-022** | No new file under any `partials/` folder | `git diff --name-only --diff-filter=A origin/dev...HEAD \| grep '/partials/'` should be empty (rule 17 of `BladeSourceConventionsTest`) |
| **UI-003 / UI-004** | No new native `<select>` in a user-facing form (use `<x-wizard.combo-select>`); no native `title=` tooltip | Diff: `<select` / `title="` on touched view lines |
| Company identity | Companies named via `<x-company-line>` / `$company->display_name` (ARCH-067), never `trade_name ?: legal_name` inline | `git grep -n "trade_name ?:" resources/views/` |

---

## Category 7 — Tests

| Check | Verification |
|---|---|
| Every new write endpoint has a feature test | Diff includes `tests/Feature/<area>/*Test.php` matching the new endpoint |
| Test uses `DatabaseTransactions`, not `RefreshDatabase` | `grep -l RefreshDatabase tests/Feature/` should be empty for new tests (CODE-020) |
| Feature test asserts state + side effect + audit row + negative auth | Read the test file: at least three `assertDatabaseHas` / `Mail::assertQueued` / `assertForbidden` calls per endpoint |
| Mailables — `assertQueued`, not `assertSent` (dispatch site queues) | `git grep -n "Mail::assertSent(" tests/` — review hits |
| Factories — `Project::factory()->published()`, `Offer::factory()->status(...)` etc. used, not hand-rolled `::create([...])` | `git grep -n "Project::create\|Offer::create" tests/Feature/` — review hits in new tests (`OfferFactory` exists, CODE-062) |

---

## Expected output shape

When invoked as a review pass, produce a structured verdict. Group findings by **severity** within **category**:

```markdown
## Review: <branch / PR title>

### High severity
- **[ARCH-007]** `Buyer\ProjectController::cancelProject` calls `$request->validate(...)` instead of using a FormRequest. — `app/Http/Controllers/Buyer/ProjectController.php:142`
- **[SEC-004]** `CancelProjectAction::execute` mutates project status but doesn't call `activity_log()`. Privileged state change must be logged. — `app/Actions/CancelProjectAction.php:34`

### Medium severity
- **[CODE-003]** Literal `['submitted', 'under_revision']` array in query. Use `OfferStatus::values(OfferStatus::activeSet())`. — `app/Http/Controllers/Supplier/OfferController.php:88`

### Low severity / style
- **[PERF-001]** New `@foreach ($offers as $offer)` block accesses `$offer->supplierCompany->country->iso2` — confirm `->with(['supplierCompany.country'])` is added at the controller. — `resources/views/buyer/projects/offers.blade.php:67`

### Verified clean
- ARCH-008 — `authorize()` delegates to Policy ✓
- SEC-017 — all state-mutating routes are POST ✓
- CODE-001 — money columns cast as decimal:4 ✓

### Out of scope
- Generic code style (delegated to built-in code-reviewer)
- Test coverage assessment (delegated)
```

Severity rubric (RFQ-specific):

- **High** — Production security risk (SEC-*), audit log gaps (SEC-004), money precision (CODE-001), broken transactional boundary, missing rate limiter on anonymous endpoint.
- **Medium** — Convention drift that won't break prod but will accumulate debt (ARCH-007 / ARCH-008 / CODE-003 / PERF-001).
- **Low** — Style + tone (friendly status copy, RFQ-voice not buyer-voice, missing `default` arm in non-throwing context).

---

## Cross-references with other skills

When a finding maps to a "how to do it right" skill, name it:

| Finding | Skill that documents the fix |
|---|---|
| ARCH-007 / ARCH-008 — controller boundary issues | `create-write-endpoint` |
| SEC-012 / SEC-013 / SEC-017 / SEC-024 — anon endpoint issues | `add-public-endpoint` |
| SEC-004 — missing activity_log | `audit-log-event` |
| CODE-001 / CODE-012 — money cast | `add-data-migration` |
| Status palette / cases missing | `add-status-case` |
| `IntArrayCast` missing on FK array column | `add-jsonb-fk-column` |
| Mailable missing theme / wrong subject format | `create-mailable` |
| Component missing props / queries DB inline | `add-blade-component` |
| Test missing assertions | `write-feature-test` |

That's the loop: this skill spots the problem, the cited skill prescribes the fix.

---

## Verification — quick command bundle

For a fast first pass over an open diff:

```bash
# Get the touched file list (against dev):
git diff --name-only origin/dev...HEAD

# Run all the high-signal greps in one shot:
echo "=== ARCH-007 (validate in controller) ===" && \
  git grep -n '\$request->validate(' app/Http/Controllers/ ; \
echo "=== ARCH-008 (inline ownership check) ===" && \
  git grep -nE 'abort_unless\(.*owner|abort_if\(.*->id\(\)' app/Http/Controllers/ ; \
echo "=== CODE-001 (float money cast) ===" && \
  git grep -nE "'(unit_price|total_price|negotiated_price|estimated_budget)'.*=>.*'float'" app/Models/ ; \
echo "=== CODE-003 (literal status array) ===" && \
  git grep -nE "whereIn\(.*'status'.*,\s*\[" app/ ; \
echo "=== SEC-023 (unescaped ILIKE) ===" && \
  git grep -nE "ILIKE.*\\\$|->where\(.*'like'" app/ ; \
echo "=== PERF-005 (LookupCache bypass) ===" && \
  git grep -nE "DB::table\('(countries|industries|certifications|incoterms)" app/ | grep -v 'LookupCache.php' ; \
echo "=== SEC-004 (Actions without activity_log) ===" && \
  for f in $(git diff --name-only origin/dev...HEAD | grep 'app/Actions/'); do \
    grep -L 'activity_log' "$f" 2>/dev/null && echo "  ⚠ $f has no activity_log call" ; \
  done
```

Pipe each into the review verdict as `[TICKET-NN]` citations with file:line.

---

## Anti-patterns specific to this skill

| ❌ Don't | ✅ Do |
|---|---|
| Cite a generic concern without a ticket code | Cite `[ARCH-NN]` / `[SEC-NN]` so the author can `grep CLAUDE.md` for context |
| Run all 7 categories sequentially even when the diff is 3 lines | Scope the review to the categories the diff actually touches |
| Replace built-in `code-reviewer` agent | Use this alongside — the built-in covers generic concerns; this skill covers RFQ specifics |
| Mark "Verified clean" without actually running the verification | Only list categories you actually checked; absence is not verification |
| Conflate severity (High = anything you don't like) | Use the rubric: prod-risk = High, debt = Medium, style = Low |

---

## Related files

- **`CLAUDE.md`** — the canonical reference. Every ticket cited above has a section there. The skill is the index; CLAUDE.md is the law.
- **`CLAUDE.md` § "Security review checklist for new endpoints"** — pre-existing checklist that this skill expands per category
- `docs/audit_log_spec.md` — for category 5 verification
- `tests/Feature/` — sample test patterns referenced in category 7
- Companion skills: `create-write-endpoint`, `add-public-endpoint`, `audit-log-event`, `add-status-case`, `add-jsonb-fk-column`, `create-mailable`, `add-blade-component`, `add-data-migration`, `write-feature-test` — the "creation" half of the loop
