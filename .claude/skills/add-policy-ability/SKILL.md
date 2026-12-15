---
name: add-policy-ability
description: Use this skill when adding or changing an authorization rule in the RFQ platform — a new ability on an existing Policy (`OfferPolicy`, `ProjectPolicy`, `MessagePolicy`, …), a new Policy class, or a named `Gate::define` gate. Covers pure-ownership vs state-aware abilities, explicit registration in `AppServiceProvider`, calling the ability from a FormRequest / controller / Blade, the `before()` hook rule, Policy tests under `tests/Feature/Policies/`, and the RFQ-specific anti-patterns. Usually reached from step 3 of `create-write-endpoint`.
---

# Add Policy Ability

## When to use

- A write endpoint needs an authorization rule (step 3 of `create-write-endpoint`).
- You found an inline `abort_unless($x->owner_id === auth()->id(), 403)` and are promoting it (ARCH-008 / ARCH-006).
- A visibility rule changes ("who may see / act on X") — decide explicitly which side of pre-award / post-award it lives on (CLAUDE.md § "Pre-award vs post-award").

CLAUDE.md § "Authorization via Policies" and § "Authorization — IDOR is the #1 risk" are the law; this skill is the procedure. Route-model binding does NOT authorise — every controller method that takes a bound model needs one of these checks.

---

## Pure ownership vs state-aware

The two flavours coexist on the same Policy and have **different jobs**:

| Flavour | Naming convention | Answers | Use when |
|---|---|---|---|
| **Pure ownership** | `ownedBy(User, $resource): bool` | "Is this MY resource?" — IDOR check only | The endpoint's only auth concern is ownership — opening one's own edit form, reading one's own row |
| **State-aware** | `update / submit / withdraw / award / requestRevision / manageMedia / deleteDraft …` (verb matching the action) | "Can this user TAKE THIS ACTION on this resource right now?" — ownership + status + project state + company status | The endpoint's auth depends on lifecycle state |

Real shape, from `app/Policies/OfferPolicy.php` (condensed):

```php
// Pure ownership — MY offer is the one on MY seller profile (supplier
// profiles spec § 2 F); the company check stays as a belt.
public function ownedBy(User $user, Offer $offer): bool
{
    return $offer->supplier_company_id === $user->company_id
        && $offer->isOwnedBySeller($user);
}

// State-aware — builds on ownedBy(), then adds the lifecycle rules.
public function update(User $user, Offer $offer): bool
{
    if (! $this->ownedBy($user, $offer)) {
        return false;
    }
    if (! $offer->status->isEditable()) {
        return false;
    }
    if ($offer->project->offer_deadline && now()->gt($offer->project->offer_deadline)) {
        return false;
    }
    if (! in_array($offer->project->status, ProjectStatus::biddableSet(), true)) {
        return false;
    }
    return $user->company?->status === CompanyStatus::Approved;
}
```

Rules:

- **Don't fold state into `ownedBy()`** — keep the IDOR check narrow so every "is mine?" endpoint can reuse it; state rules go on the action-specific ability (`deleteDraft` = `ownedBy` + Draft, ARCH-069).
- **State-aware abilities call `ownedBy()`**, not a paraphrased copy of it — paraphrased checks drift.
- **Anything that changes what was offered is state-aware**, even when it looks like a file chore: offer media upload / delete go through `manageMedia` (SEC-056), the submit through `submit` (SEC-050). Ownership alone let a seller change a Submitted, Won or Lost offer.
- **Don't gate on visibility alone** (SEC-001) — the relationship (offered / matched / invited / awarded) belongs in the policy.
- **Per person, not per company**: since supplier / buyer profiles, a colleague's offer, match or RFQ is not "mine" (`OfferPolicyPerSellerTest`, `ProjectPolicy::manage` = the RFQ's owner, ARCH-048).
- Use the enums' set helpers (`ProjectStatus::biddableSet()`, `activeSet()`) — never literal status arrays (CODE-003).
- An ability may return `Illuminate\Auth\Access\Response` instead of `bool` when the refusal needs a message (`ProjectPolicy::create / publish`, `OfferPolicy::submit`). HTTP statuses a Gate can't express (422 past deadline, 409 already-submitted) stay in the FormRequest's `authorize()` as explicit `abort()` (ARCH-007).

---

## Registration

Every model Policy is registered explicitly in `AppServiceProvider::boot()`:

```php
// app/Providers/AppServiceProvider.php
Gate::policy(Media::class,   FilePolicy::class);
Gate::policy(Company::class, CompanyPolicy::class);
Gate::policy(Project::class, ProjectPolicy::class);
Gate::policy(Offer::class,   OfferPolicy::class);
Gate::policy(Message::class, MessagePolicy::class);
Gate::policy(User::class,    AdminPolicy::class);
// … SupplierProfile, BuyerProfile, BuyerSupplierList, NdaSigningRequest
```

**One line per Policy / Model pair.** Don't rely on Laravel's name-guessing: several pairs don't follow the `<Model>Policy` convention (`Media` → `FilePolicy`, `User` → `AdminPolicy`), and the explicit list is what a reviewer reads.

**Abilities that don't fit a model binding are named gates.** `User::class` is already bound to `AdminPolicy`, so abilities over people (`ManagerPolicy`, `AccountPolicy`) are registered as distinct `Gate::define('manager-grant-role', [ManagerPolicy::class, 'grantRole'])` entries and called as `$this->user()->can('manager-grant-role', $target)`.

Verify after adding a Policy:

```bash
grep -nE 'Gate::(policy|define)' app/Providers/AppServiceProvider.php
ls app/Policies/      # every class appears above, as a policy or as named gates
```

---

## Calling the ability

From a FormRequest's `authorize()` (the default for writes — CLAUDE.md § "FormRequest is mandatory"):

```php
return $this->user()->can('update', $offer);
```

From a controller (when there's no FormRequest — reads, mostly):

```php
$this->authorize('update', $offer);   // throws 403 on fail
```

From a Blade view (CLAUDE.md § "Authorization in views"):

```blade
@can('update', $offer)
    <button>Edit</button>
@endcan
```

All three resolve to the same Policy method. Don't call it twice on one request (FormRequest **and** controller) — that's double-auth.

---

## `before()` hook — scoped, never a super-user

A Policy's `before(User $user, string $ability)` runs ahead of every ability; `true` allows, `false` denies, `null` falls through.

One Policy uses it today: `MessagePolicy::before()` lets an admin through every message ability (`return $user->role === UserRole::Admin ? true : null;`). Nowhere else has a global admin bypass — admins act on other accounts through impersonation (`impersonation.start` / `.end`, SEC-004) and then carry that user's exact permissions.

If a new requirement needs an admin override, scope it to read abilities on that one Policy:

```php
public function before(User $user, string $ability): ?bool
{
    if ($user->role === UserRole::Admin && in_array($ability, ['view', 'listThreads'], true)) {
        return true;    // admins read; mutations still hit the per-ability check
    }
    return null;
}
```

Never `return $user->role === UserRole::Admin` unconditionally on a Policy with write abilities.

---

## Testing the Policy

Policy tests live in `tests/Feature/Policies/<Model>Policy<Ability>Test.php` and call `$user->can('<ability>', $resource)` directly, without HTTP. They are the regression net for the ABILITY: a controller refactor can stop calling the Policy, and the HTTP test alone won't notice which rule broke.

```php
class OfferPolicyUpdateTest extends TestCase
{
    use DatabaseTransactions;   // CODE-020 — never RefreshDatabase

    public function test_seller_can_update_own_draft_offer(): void
    {
        [$seller, $offer] = $this->sellerWithOffer(OfferStatus::Draft);
        $this->assertTrue($seller->can('update', $offer));
    }

    public function test_seller_cannot_update_submitted_offer(): void
    {
        [$seller, $offer] = $this->sellerWithOffer(OfferStatus::Submitted);
        $this->assertFalse($seller->can('update', $offer));
    }

    public function test_colleague_cannot_update_another_sellers_offer(): void { /* … */ }
    public function test_seller_cannot_update_after_offer_deadline(): void { /* … */ }
    public function test_unapproved_company_cannot_update(): void { /* … */ }
}
```

One test per fail-path in the ability's body plus one happy path. Build offers with `Offer::factory()->forSeller($seller)->status(...)` (CODE-062). Copy from `tests/Feature/Policies/OfferPolicyViewTest.php` (SEC-002 pattern) and `OfferPolicyPerSellerTest.php`.

---

## Anti-patterns specific to RFQ Policies

| Don't | Do |
|---|---|
| Inline `abort_unless($x->owner_id === auth()->id(), 403)` | Promote to a Policy ability — ARCH-008 |
| Rely on name-guessing instead of `Gate::policy(...)` | Register explicitly in `AppServiceProvider::boot()` |
| Bind a second Policy to `User::class` | Named `Gate::define('<area>-<verb>', [XPolicy::class, 'method'])` |
| Fold state into `ownedBy()` | Keep `ownedBy()` narrow; state goes on action-specific abilities |
| Gate an offer-content change (media, submit) on `ownedBy` alone | State-aware ability — SEC-050 / SEC-056 |
| Treat "same company" as "mine" | Per-seller / per-owner check — supplier & buyer profiles |
| Add a `before()` super-user bypass | Admins act via impersonation; scoped read override only |
| Skip Policy tests because "the HTTP test covers it" | Policy tests pin the ability, HTTP tests pin the endpoint |

---

## Related files

- `CLAUDE.md` § "Authorization via Policies", § "Authorization — IDOR is the #1 risk", § "Authorization in views", § "Pre-award vs post-award" — the source of truth
- `app/Policies/OfferPolicy.php` — `ownedBy` + state-aware abilities, the canonical example
- `app/Policies/ProjectPolicy.php` — `manage` (owner) vs `view`, `Response`-returning abilities
- `app/Policies/MessagePolicy.php` — the one `before()` hook
- `app/Policies/ManagerPolicy.php`, `app/Policies/AccountPolicy.php` — named-gate abilities
- `app/Providers/AppServiceProvider.php` — `Gate::policy(...)` / `Gate::define(...)` registration
- `tests/Feature/Policies/` — Policy tests
- Related skills: `create-write-endpoint` (the pipeline this step belongs to), `write-feature-test`, `rfq-review-conventions`
