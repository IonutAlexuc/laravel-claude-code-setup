---
description: >-
  Use this skill when adding a new endpoint in the RFQ platform that MUTATES state — POST / PUT / PATCH / DELETE. Covers the full pipeline: route placement → FormRequest with delegated authorize → Policy ability → Action vs Service vs controller decision tree → thin controller → audit log → feature test. NOT for GET / read-only endpoints; for those, a thin controller + view is enough.
---

# Create Write Endpoint

## When to use

Anytime a request mutates persistent state: creates / updates / deletes a row, dispatches mail, writes an audit log, transitions a status. If the endpoint is purely `GET` and produces a view, this skill is overkill — just add the controller method.

Triggers covering most cases:

- "Add a button that does X" → almost always a new write endpoint
- "Make this status transition possible from the UI"
- "Wire up the form for <feature>"
- "Add a POST that accepts <payload>"

For anonymous (token / no-auth) write endpoints, **use the `add-public-endpoint` skill instead** — the threat model differs (rate limiter strategy, enumeration, token validation in FormRequest).

## The full pipeline — in order

```
routes/web/<role>.php     ──┐
                            ├── 1. Route declaration
                            │
app/Http/Requests/...       ├── 2. FormRequest (authorize + rules)
                            │
app/Policies/...            ├── 3. Policy ability (add-policy-ability skill)
AppServiceProvider          │     (Gate::policy / Gate::define registration)
                            │
app/Actions/...             ├── 4. Action OR Service OR inline
app/Services/...            │     (decision tree below)
                            │
app/Http/Controllers/...    ├── 5. Thin controller method
                            │     (<15 lines; no business logic)
                            │
activity_log(...)           ├── 6. Audit log inside Action/Service
                            │     (SEC-004 — required if privileged)
                            │
tests/Feature/...           └── 7. Feature test
                                   (DatabaseTransactions + Mail::fake)
```

Skip steps only with a reason. The reviewer will check every one.

---

## Step 1 — Route

Routes live under `routes/web/<role>.php`:

| File | Scope | Middleware applied at the group level |
|---|---|---|
| `routes/web/buyer.php` | `/buyer/*` + `/guides/*` | `['auth', 'verified', 'role:buyer']` |
| `routes/web/supplier.php` | `/supplier/*` | `['auth', 'verified', 'role:supplier']` |
| `routes/web/manager.php` | `/manager/*` | `['auth', 'verified', 'role:manager']` |
| `routes/web/admin.php` | `/admin/*` | `['auth', 'role:admin']` |
| `routes/web/public.php` | anonymous flows (`/rfq/invite/{token}`, contact, …) | none + per-route `throttle:` |
| `routes/web/shared.php` | cross-role authenticated pages (`/api/suppliers/*`, `/files/*`, `/profile`, …) | per group — mostly `['auth', 'verified']`, `role:` lists where needed |

Routes that only an approved company may hit go inside the nested `RequireApprovedCompany` group of the role file (CLAUDE.md § "Group wrappers").

Skeleton (inside the appropriate role group):

```php
Route::post('/offers/{offer}/request-revision', [Buyer\OfferController::class, 'requestRevision'])
    ->name('offers.request-revision');
```

Naming: route name is `<area>.<resource>.<action>` (kebab-case action). The group prefix (`buyer.`) auto-prepends, so write only `offers.request-revision`. Custom actions are `POST /<resource>/{x}/<action>` (CLAUDE.md § "Resource verbs").

**Throttle**: authenticated role routes usually need no per-route throttle. Add a named limiter when the endpoint fans out mail or does costly work even for a signed-in user (`throttle:invite-supplier`, `throttle:offer-media-upload` — all in `app/Providers/RateLimitServiceProvider.php`). Anonymous / token endpoints always do — see `add-public-endpoint`.

---

## Step 2 — FormRequest

**ARCH-007**: no `$request->validate(...)` calls in controllers. Every write endpoint has its own FormRequest under `app/Http/Requests/<Role>/<Group>/<Verb><Resource>Request.php`.

The simplest real shape — `app/Http/Requests/Buyer/Offer/RequestRevisionRequest.php`:

```php
<?php

namespace App\Http\Requests\Buyer\Offer;

use Illuminate\Foundation\Http\FormRequest;

/**
 * SEC-032 / ARCH-007: covers Buyer\OfferController::requestRevision.
 * authorize() owns the whole check — the controller body is just dispatch.
 */
class RequestRevisionRequest extends FormRequest
{
    public function authorize(): bool
    {
        return $this->user()->can('requestRevision', $this->route('offer'));
    }

    public function rules(): array
    {
        return [
            'revision_message' => 'nullable|string|max:2000',
        ];
    }
}
```

When an HTTP status other than 403 is the honest answer, `authorize()` keeps it explicit — condensed from `app/Http/Requests/Buyer/Project/InviteSupplierRequest.php`:

```php
public function authorize(): bool
{
    $project = $this->route('project');

    if (! $this->user()->can('manage', $project)) {     // ARCH-048: owner write gate
        return false;
    }

    // A Gate cannot say "wrong state" — 422 with the reason.
    abort_unless($this->user()->can('requestQuotes', $project), 422, 'This RFQ is no longer open for bidding.');

    // Nothing to do — 409, one uniform body (SEC-021).
    abort_if(RfqInviteeContact::isNamedOn($project, (int) $this->input('user_id')), 409, self::ALREADY_ASKED);

    return true;
}
```

Rules:

- **One FormRequest per write endpoint.** Wizard / multi-shape endpoints branch on a route param inside a single FormRequest (see `UploadProjectMediaRequest` branching on `collection`; `UpdateOfferStepRequest` branching on `step`).
- **`authorize()` delegates to a Policy** whenever the rule is "can this user act on this resource?". Re-implementing the rule inline is ARCH-008's anti-pattern.
- **Status-semantic aborts stay in `authorize()`** — past deadline (`422`), already-submitted (`409`), suspended (`403`) — with explicit `abort(<code>, '<message>')`.
- **Rich-text fields** (description, message body): validate as `string` here, sanitize in the Action / Service via `HtmlSanitizer::clean()` (ARCH-018). Do not sanitize in the FormRequest — that's the boundary the cast/Action owns.

Existing models to copy: `app/Http/Requests/Buyer/Offer/RequestRevisionRequest.php`, `app/Http/Requests/Buyer/Project/InviteSupplierRequest.php`, `app/Http/Requests/Buyer/Project/CancelProjectRequest.php`.

---

## Step 3 — Policy ability

**ARCH-008 / ARCH-006**: the FormRequest's `authorize()` delegates to a Policy ability; inline `abort_unless($x->owner_id === auth()->id(), 403)` is a code smell.

Use the **`add-policy-ability`** skill for this step. It covers pure-ownership (`ownedBy`) vs state-aware abilities, explicit `Gate::policy` / `Gate::define` registration in `AppServiceProvider`, calling the ability from FormRequest / controller / Blade, the `before()` rule, Policy tests under `tests/Feature/Policies/`, and the anti-patterns.

Minimum for this pipeline: the ability exists, it is registered, it is state-aware whenever status / project state / company status matters, and it has a Policy test per fail-path.

---

## Step 4 — Action vs Service vs controller (decision tree)

This is the most-fudged step in code reviews. Pick correctly:

```
Does the workflow cross MULTIPLE aggregates / write to MULTIPLE tables
in a single transactional unit?
│
├── YES → ACTION
│        app/Actions/<Verb><Subject>Action.php (or app/Actions/<Domain>/…)
│        with one public execute(...) / handle(...) method.
│        Example: AwardProjectAction
│          - winning Offer → Won, the award snapshot on the Project
│          - all competing Offers → Lost
│          - Project → Awarded
│          - activity_log('project.awarded') (CODE-079)
│          ALL inside one DB::transaction(...) under row locks; after commit:
│          - NotifyAwardJob (queued): MessageThread + Message, winner /
│            loser / buyer-confirmation mails
│
└── NO → Is the logic stateful but bounded to a SINGLE aggregate, and
         is it reusable across multiple endpoints (controller methods,
         tinker scripts, queued jobs)?
         │
         ├── YES → SERVICE
         │        app/Services/<Subject>Service.php with multiple methods.
         │        Example: OfferService::createOrUpdateDraft(),
         │                 OfferService::submit(), ::submitExternal()
         │        Owns the offer draft/submit lifecycle; called from
         │        SubmitOfferAction / SubmitExternalOfferAction and jobs.
         │        New operations on an existing aggregate go on its
         │        Service, not a fresh class.
         │
         └── NO → INLINE in the controller (max ~15 lines including
                  return).
                  Trivial CRUD: validated input → ->update() / ->create() →
                  redirect. No mail, no audit log, no multi-step.
```

Heuristics (when the tree is ambiguous):

- **Dispatches mail?** → Action. Mail dispatch needs eager-loading + after-commit ordering; controllers shouldn't manage that.
- **Writes `activity_log(...)`?** → Action or Service. SEC-004 says the log call lives in the action layer so script/job dispatch still logs.
- **Touches >1 model?** → Action.
- **>15 lines?** → Action even if "logically trivial" — long methods become hiding spots for ARCH violations.

**Action skeleton** — the shape of `app/Actions/RequestRevisionAction.php`, condensed:

```php
<?php

namespace App\Actions;

/**
 * Buyer requests a revision on a submitted offer. One transaction: status
 * flip + revisions_history append + audit log + thread message. The
 * supplier mail is queued AFTER the transaction commits.
 */
class RequestRevisionAction
{
    public function __construct(
        private readonly OfferRevisionHistoryService $revisions,
    ) {}

    public function execute(Offer $offer, User $buyer, ?string $message = null, array $fieldsRequested = [], ?string $ip = null): void
    {
        $offer->loadMissing('project');
        $project = $offer->project;

        DB::transaction(function () use ($offer, $buyer, $message, $fieldsRequested, $ip, $project) {
            // 1. Mutations
            $entry = $this->revisions->buildRequestRevisionEntry($offer, $buyer, $message ?? '', $fieldsRequested, $ip);
            $offer->update([
                'status'                 => OfferStatus::UnderRevision,
                'buyer_revision_message' => $message,
                'revisions_history'      => $this->revisions->withAppended($offer->revisions_history ?? [], $entry),
            ]);

            // 2. Audit log (SEC-004 / CODE-013) — inside the transaction
            activity_log('offer.revision_requested', $offer, $buyer, [
                'offer_id'   => $offer->id,
                'rfq_number' => $project->project_code,
                'reason'     => $message,
                // … see docs/audit_log_spec.md
            ]);
        });

        // 3. Side effects AFTER commit. The `redis` queue has
        //    `after_commit => true` (config/queue.php), but tests run on
        //    `sync` (`after_commit => false`) — dispatching outside the
        //    closure gives post-commit ordering on every connection.
        //    Recipient = the offer's owner (CLAUDE.md § "Fan-out pattern").
        foreach ($offer->supplierRecipients() as $supplierUser) {
            Mail::to($supplierUser->notificationEmail())
                ->queue(new NotifySupplierRevisionRequested($supplierUser, $offer, $project, $buyer));
        }
    }
}
```

For a heavier fan-out, hand the post-commit work to a queued Job, as `AwardProjectAction` does with `NotifyAwardJob` (CODE-073). Buyer-side mail always goes to ONE person, `Project::buyerContact()` — never a company fan-out (see `create-mailable`).

Read the top docblocks of `app/Actions/AwardProjectAction.php` and `app/Actions/CancelProjectAction.php` for the side-effect manifest pattern.

---

## Step 5 — Controller (thin)

```php
// app/Http/Controllers/Buyer/OfferController.php
public function requestRevision(RequestRevisionRequest $request, Offer $offer)
{
    $this->requestRevisionAction->execute(
        offer:   $offer,
        buyer:   auth()->user(),
        message: $request->input('revision_message'),
        ip:      $request->ip(),
    );

    return redirect()
        ->route('buyer.projects.offers', $offer->project)
        ->with('status', 'revision-requested');
}
```

Rules:

- **No business logic.** No `if ($status === ...)` branching that mutates. No mail dispatch. No `activity_log()`. The Action owns those.
- **No `$request->validate(...)`** (ARCH-007). The FormRequest already validated.
- **No `$this->authorize(...)`.** The FormRequest's `authorize()` already ran. Calling it again is double-auth.
- **<15 lines** is a working ceiling. If you're approaching it, you have logic that belongs in an Action.
- **Resolve the Action from the container** — a method parameter or a constructor-injected property (as `OfferController` does); either way Laravel builds its dependencies.

---

## Step 6 — Audit log (if privileged)

**SEC-004**: every action that changes another user's state, an admin's own state, or a privileged setting MUST call `activity_log()`.

```php
activity_log(
    'project.cancelled',         // event_type — dotted namespace
    $project,                    // subject Model
    $actor,                      // actor User, null for system
    [                            // metadata — flat keys, see audit_log_spec.md
        'rfq_number'    => $project->project_code,
        'project_title' => $project->title,
        'reason'        => $reason,
    ],
    [                            // optional subject_snapshot
        'rfq_number'      => $project->project_code,
        'title'           => $project->title,
        'status_at_event' => $project->status->value,
    ],
);
```

Common event_type prefixes in the code today: `project.*`, `offer.*`, `external.*`, `company.*`, `user.*`, `nda.*`, `supplier.*`, `impersonation.*`, `auth.*`, `plan.*`, `lead.*`. `git grep -h "activity_log('" app/ | sort` lists them all; `docs/audit_log_spec.md` holds the metadata schemas.

**Adding a new event_type?** → use the `audit-log-event` skill — there are two downstream consumers (admin UI + buyer timeline) that branch on `event_type` and must be updated together.

The call lives in the **Action / Service**, never in the controller, so tinker-driven and queued-job-driven dispatch also logs — inside the same `DB::transaction` as the change, so both succeed or fail together (CODE-079); `DB::afterCommit` only for mail / jobs / cache that leave the database. Timing rule: `.claude/rules/security.md` § "Audit logging for privileged actions".

---

## Step 7 — Feature test

```php
<?php

namespace Tests\Feature\Buyer;

use App\Enums\OfferStatus;
use App\Mail\NotifySupplierRevisionRequested;
use App\Models\Company;
use App\Models\Offer;
use App\Models\Project;
use App\Models\User;
use Illuminate\Foundation\Testing\DatabaseTransactions;
use Illuminate\Support\Facades\Mail;
use Tests\Concerns\BuildsMultiRoleCompanies;
use Tests\Concerns\BuildsSupplierProfiles;
use Tests\TestCase;

class RequestRevisionEndpointTest extends TestCase
{
    use BuildsMultiRoleCompanies;
    use BuildsSupplierProfiles;
    use DatabaseTransactions;

    public function test_owner_can_request_revision_and_audit_is_logged(): void
    {
        Mail::fake();

        $buyerCo = Company::factory()->buyer()->approved()->create();
        $buyer   = User::factory()->buyer()->create(['company_id' => $buyerCo->id]);
        $project = Project::factory()->published()->for($buyerCo, 'buyerCompany')
            ->create(['created_by' => $buyer->id]);       // the RFQ's owner (Project::isOwnedByBuyer)
        $seller  = $this->sellerOn(Company::factory()->supplier()->approved()->create());
        $offer   = Offer::factory()->for($project)->forSeller($seller)->create();   // Submitted

        $this->actingAs($buyer)
            ->post(route('buyer.offers.request-revision', $offer), ['revision_message' => 'Sharpen the price.'])
            ->assertRedirect(route('buyer.projects.offers', $project));

        // 1. State changed
        $this->assertSame(OfferStatus::UnderRevision, $offer->fresh()->status);

        // 2. Mail queued to the offer's owner (Offer::supplierRecipients)
        Mail::assertQueued(NotifySupplierRevisionRequested::class, fn ($m) => $m->hasTo($seller->email));

        // 3. Audit log written (SEC-004)
        $this->assertDatabaseHas('activity_logs', [
            'event_type'    => 'offer.revision_requested',
            'subject_type'  => Offer::class,
            'subject_id'    => $offer->id,
            'actor_user_id' => $buyer->id,
        ]);
    }

    public function test_other_buyer_gets_403(): void
    {
        $offer = Offer::factory()->create();
        $other = User::factory()->buyer()->create();

        $this->actingAs($other)
            ->post(route('buyer.offers.request-revision', $offer))
            ->assertForbidden();
    }
}
```

This example passes as written against the current schema (run 2026-11-20). It
mirrors `tests/Feature/Actions/RequestRevisionActionTest.php` (the Action) and
`tests/Feature/Offer/SupplierMessageKeptOnRevisionTest.php` (the route).
`created_by` is the RFQ's owner — `OfferPolicy::requestRevision` asks
`Project::isOwnedByBuyer()`, which falls back to the company's primary buyer
only when `created_by` is null. `sellerOn()` (from `BuildsSupplierProfiles`)
needs `BuildsMultiRoleCompanies` beside it.

Three assertion classes that should always be present:

1. **State**: `assertDatabaseHas(...)` on the table the action wrote to.
2. **Side effects**: `Mail::assertQueued(...)`, `Notification::assertSentTo(...)` — assert what the Action dispatched.
3. **Audit**: `assertDatabaseHas('activity_logs', ['event_type' => '...', ...])` — proves SEC-004 wiring.

Plus at least one **negative** test: wrong-role / wrong-state user gets 403/409/422.

See the `write-feature-test` skill for factory chains, fakes, and N+1 patterns.

---

## Anti-patterns specific to RFQ

| ❌ Don't | ✅ Do |
|---|---|
| `$request->validate([...])` in controller | FormRequest with `rules()` (ARCH-007) |
| `abort_unless($x->owner_id === auth()->id(), 403)` | Policy ability + `$this->user()->can(...)` (ARCH-008) |
| Business logic in controller (status mutations, mail dispatch, audit) | Action / Service; controller stays under ~15 lines |
| `activity_log()` call in the controller | Inside the Action / Service (SEC-004 — script/job dispatch also needs to log) |
| `Mail::to(...)->send(...)` inside a request | `->queue(...)` — never block on SMTP (see `create-mailable`) |
| Forget to wrap mutations in `DB::transaction` when multiple tables change | `DB::transaction(function () { ... })` wrapping the whole multi-aggregate write |
| `activity_log` outside the transaction, or in `DB::afterCommit` | Inside the transaction — the mutation and its log commit or roll back together (CODE-079, see Step 6) |
| Mail dispatch INSIDE the transaction closure (sync queue path) | Dispatch after the closure returns; the Redis queue has `after_commit => true` anyway |
| Skip the negative-auth test | Always test at least one "wrong user gets 403/409/422" case |
| One Action with two `execute*()` methods (`executeAccept` + `executeReject`) | Two separate Actions — Actions are single-purpose |
| Type-hint a Service in the controller for a multi-aggregate workflow | Type-hint the Action; the Action injects whatever Services it needs |

---

## Checklist — copy into the PR description

Mirror of the CLAUDE.md § "Security review checklist for new endpoints" with the routing + audit additions:

- [ ] Route placed under the correct `routes/web/<role>.php`
- [ ] FormRequest exists; `authorize()` delegates to a Policy ability
- [ ] Policy ability covers ownership + state-aware rules
- [ ] Decision: inline / Service / Action — and the right one was picked
- [ ] If Action: multi-aggregate writes inside `DB::transaction`
- [ ] Privileged column NOT in `$fillable` (SEC-010 / SEC-011)
- [ ] Rich-text fields sanitised once via `HtmlSanitizer::clean()` at the Action boundary (ARCH-018)
- [ ] If endpoint sends mail: `Mail::to(...)->queue(...)`, eager-loaded recipient
- [ ] If state changes another user / a privileged setting: `activity_log()` inside the Action
- [ ] LIKE/ILIKE inputs: wildcards escaped via `addcslashes($v, '%_\\')`
- [ ] Response doesn't leak existence (uniform error for "not found" vs "no access")
- [ ] Feature test asserts: state + mail queued + activity_log row + 403 negative case

---

## Related files

- `CLAUDE.md` § "Controllers — thin HTTP adapters", § "FormRequest is mandatory", § "Authorization via Policies", § "Activity log", § "Audit logging for privileged actions", § "Security review checklist for new endpoints" — the source of truth
- `app/Actions/RequestRevisionAction.php` — compact Action: transaction + audit + post-commit mail
- `app/Actions/AwardProjectAction.php` — heavier Action: row locks, post-commit audit, `NotifyAwardJob` fan-out
- `app/Services/OfferService.php` — canonical Service (offer draft/submit lifecycle)
- `app/Http/Requests/Buyer/Offer/RequestRevisionRequest.php` — canonical FormRequest with `authorize()` delegation
- `app/Http/Requests/Buyer/Project/InviteSupplierRequest.php` — FormRequest with explicit 422 / 409 aborts
- `app/Http/Requests/Buyer/Project/UploadProjectMediaRequest.php` — wizard / multi-shape pattern (branches on `collection`)
- `app/Policies/OfferPolicy.php`, `app/Policies/ProjectPolicy.php` — ownership + state-aware abilities
- Related skills: `add-policy-ability` (Policy step), `create-mailable` (mail step), `audit-log-event` (new event_type), `write-feature-test` (test step), `add-public-endpoint` (anonymous variant)
