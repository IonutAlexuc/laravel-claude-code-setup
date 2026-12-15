---
description: Use this skill when adding a feature test under `tests/Feature/` in the RFQ platform. Covers the base class, the mandatory `DatabaseTransactions` trait (never `RefreshDatabase` — CODE-020), factory patterns, Mail/Notification faking, query-count assertions, parallel runs, and the test DB setup quirks specific to this project.
---

# Write Feature Test

## Quick start

```php
<?php

namespace Tests\Feature\<Group>;

use App\Models\Company;
use App\Models\User;
use Illuminate\Foundation\Testing\DatabaseTransactions;
use Tests\TestCase;

class <Feature>Test extends TestCase
{
    use DatabaseTransactions;

    public function test_<scenario>(): void
    {
        // Arrange
        $buyerCo = Company::factory()->buyer()->approved()->create();
        $user    = User::factory()->buyer()->create(['company_id' => $buyerCo->id]);

        // Act
        $this->actingAs($user)->get(route('buyer.dashboard'))
            // Assert
            ->assertOk();
    }
}
```

## DB trait — `DatabaseTransactions`, always

Every DB-touching test uses **`DatabaseTransactions`** (CLAUDE.md § Testing, CODE-020). There is no second option: the project has zero `RefreshDatabase` usages and must keep it that way.

Why: `migrate:fresh` cannot build this schema from empty — `2026_04_18_170000_restructure_categories_taxonomy` inserts rows with `parent_id = 5`, which only the CSV seeder provides, so a fresh migrate dies on the `categories.parent_id` foreign key. The test DB (`rfq_testing` on `postgres-test`) is instead a dump of the dev schema + lookup data, and each test runs inside a transaction that rolls back.

If the test DB itself gets broken (schema drift, a bad re-seed), rebuild it with the dump/restore procedure in CLAUDE.md § Testing — don't reach for `RefreshDatabase` or `migrate:fresh`.

## Factory patterns

Factories live in `database/factories/` (`Company`, `User`, `Project`, `Offer`, `RfqInvitee`, `SupplierProfile`, `BuyerProfile`, `ProjectSupplierMatch`, `Message`, `MessageThread`, …) — `ls` it before hand-building a row. Common chains:

```php
// Approved buyer with one user
$buyer = Company::factory()->buyer()->approved()->create();
$buyerUser = User::factory()->buyer()->create(['company_id' => $buyer->id]);

// Approved supplier (default state is `pending`)
$supplier = Company::factory()->supplier()->approved()->create();

// Published project owned by the buyer
$project = Project::factory()
    ->for($buyer, 'buyerCompany')
    ->published()
    ->create();

// Private project (visibility gate matters for some flows)
$project = Project::factory()
    ->for($buyer, 'buyerCompany')
    ->published()
    ->create(['visibility' => \App\Enums\ProjectVisibility::Private]);
```

Offers: use `OfferFactory` (CODE-062) — it writes unguarded, so lifecycle columns such as `status` keep working whatever `$fillable` says. Default is a registered Submitted offer on a published RFQ.

```php
$offer = Offer::factory()
    ->for($project)
    ->forSeller($supplierUser)          // company + supplier_profile_id + submitted_by
    ->status(OfferStatus::UnderRevision)
    ->create();
```

A registered offer needs a seller profile (`offers_registered_has_seller_chk`); `User::factory()->supplier()->withSupplierProfile()` gives the user one, and the `Tests\Concerns\BuildsSupplierProfiles` trait has `sellerOn($company)`, `offerBy($seller, $project)`, `askSeller(...)` for the common per-seller fixtures (see also the other traits in `tests/Concerns/`), and `tests/TestCase.php` back-fills a profile for legacy `Offer::create` fixtures. For a model without a factory, use `Model::create([...])` with every NOT NULL column — the test DB enforces them.

## Mail / Notification faking

Always fake outbound side-effects unless the test specifically asserts the queue/SMTP path.

```php
public function test_invite_sends_notification(): void
{
    Notification::fake();
    Mail::fake();

    // ... act ...

    Notification::assertSentTo($recipient, SupplierMatchedNotification::class);
    Mail::assertQueued(OfferSubmittedMail::class, fn ($m) =>
        $m->project->id === $project->id);
}
```

For Mailables, prefer `assertQueued` over `assertSent`. Reason: RFQ dispatches via `Mail::to(...)->queue(...)` at the call-site (see `CLAUDE.md` § Email notifications — "Dispatched via `Mail::to(...)->queue(...)`, never `->send(...)`"). The queueing is at the dispatch site, not on the Mailable class — so `assertQueued` is the correct assertion regardless of whether the Mailable itself implements `ShouldQueue` (most don't; only the digest Mailables do).

## acting as / auth

```php
// Acting as a user for HTTP tests
$this->actingAs($user)->get(...)->assertOk();

// For JSON endpoints (e.g. AJAX from blade)
$this->actingAs($user)
    ->postJson(route('buyer.projects.invite', $project), ['user_id' => $sellerUser->id])
    ->assertOk();

// Authorization that requires verified email
User::factory()->buyer()->create([
    'company_id'        => $buyerCo->id,
    'email_verified_at' => now(),
]);
```

If the route is gated by a Policy or FormRequest::authorize(), the test will get 403 unless the user matches the policy. Common gotchas in RFQ:

- `Project::factory()->published()` doesn't set `visibility` — for routes gated on `visibility === 'private'`, pass it explicitly: `->create(['visibility' => ProjectVisibility::Private])`.
- `Company::factory()->buyer()` doesn't auto-approve — chain `->approved()` for routes that require approval.

## Query-count assertions (N+1 guards)

Pin eager-loading shapes against regression:

```php
public function test_award_page_renders_without_n_plus_1(): void
{
    // ... setup ...

    DB::enableQueryLog();
    $this->actingAs($buyerUser)->get(route('buyer.projects.award', $project))->assertOk();
    $queries = DB::getQueryLog();
    DB::disableQueryLog();

    $lazyUserSelects = collect($queries)
        ->filter(fn ($q) => preg_match('/select \* from "users" where "users"\."id" = \?/i', $q['query']))
        ->count();

    $this->assertSame(0, $lazyUserSelects, 'Award page should not lazy-load contact User');
}
```

See `tests/Feature/Buyer/AwardPageEagerLoadTest.php` for the canonical pattern + the "allow 1 baseline Company query for layout" caveat.

## Cache + memoization clearing

Tests that mutate cached lookup data must clear `LookupCache`:

```php
protected function setUp(): void
{
    parent::setUp();
    Cache::flush();              // bust LookupCache
    Category::resetWalkUpCache(); // per-request memoization
}
```

Without this, the first test fills the cache; the second test sees stale data from the first.

## Running tests

```bash
# All tests
docker compose exec -T php-fpm php artisan test

# Single file
docker compose exec -T php-fpm php artisan test tests/Feature/Buyer/AwardPageEagerLoadTest.php

# Filter by name
docker compose exec -T php-fpm php artisan test --filter='test_award_page'

# Parallel (ParaTest) — whole suite
docker compose exec -T php-fpm php artisan test --parallel --processes=6
```

Parallel runs (CLAUDE.md § "Parallel runs"): `App\Providers\ParallelTestingServiceProvider` clones each worker's database from `rfq_testing` with `CREATE DATABASE … TEMPLATE` and drops it at the end. Postgres refuses to clone a database with open sessions, so don't run a sequential suite or tinker against `rfq_testing` at the same time.

## Anti-patterns specific to RFQ

| ❌ Don't | ✅ Do |
|---|---|
| `RefreshDatabase` — ever | `DatabaseTransactions` — `migrate:fresh` cannot build this schema (CODE-020) |
| `Offer::create([... 'status' => ...])` | `Offer::factory()->status(...)` (CODE-062) |
| Skip `Notification::fake()` / `Mail::fake()` | Fake every outbound side-effect unless asserting it |
| `Project::factory()->create()` without setting `visibility` when route requires Private | Pass `->create(['visibility' => ProjectVisibility::Private])` explicitly |
| `Company::factory()->buyer()` without `->approved()` for routes requiring approval | Chain `->approved()` |
| Forgetting `Cache::flush()` in `setUp()` when test mutates cached data | Bust both `Cache::flush()` and any per-instance memoizers |
| Asserting against raw HTML strings (brittle) | Assert routes return `assertOk()`, then optionally `assertSeeText('expected copy')` |
| Hardcoding category IDs in fixtures | Look up by slug; or use `DB::table('categories')->insertGetId(...)` and capture |
| Adding test for the model's relations themselves | Eloquent relations are framework — test the BEHAVIOR that uses them |

## Test directory layout

Group by domain area. Actual folders on disk (run `ls tests/Feature/`
to refresh):

```
tests/Feature/
├── Account/        — own account + My Company pages (roles, profiles, cards)
├── Actions/        — App\Actions\* coverage (subfolders mirror app/Actions/)
├── Admin/          — admin surfaces
├── Auth/           — login / register / password reset / 2FA
├── Buyer/          — buyer-side surfaces
├── Casts/          — custom Eloquent casts
├── Compliance/     — compliance documents
├── Components/     — Blade x-components
├── Console/        — artisan commands
├── Conventions/    — static repo-convention guards
├── Email/          — email preferences
├── Enums/          — enum helpers / palettes
├── Events/         — trade-fair events (directory, sync, logos)
├── Feedback/       — feedback widget
├── Help/           — help panel
├── Invite/         — platform invitations
├── Jobs/           — queued jobs
├── Mails/          — Mailable rendering + static mail gates
├── Manager/        — manager role
├── Migrations/     — data-migration / backfill checks
├── Models/         — model-level helpers (walk-up, query scopes)
├── Offer/          — offer lifecycle
├── Ops/            — deploy / ops guards
├── Performance/    — N+1 + cache regression guards (PERF-*)
├── Policies/       — authorization gates
├── Pricing/        — plan / pricing gates
├── Public/         — public pages
├── Rfq/            — token-page flow (external suppliers)
├── Rules/          — custom validation rules
├── Security/       — SEC-* regression tests
├── Services/       — App\Services\* coverage
├── Supplier/       — supplier-side surfaces
└── Views/          — Blade source conventions (BladeSourceConventionsTest)
```

Pick the most specific folder and mirror its namespace (`Tests\Feature\Services`). Create a new folder only with a real first test, never empty. A few loose files still sit at the `tests/Feature/` root — don't add to them.

## Related files

- `tests/TestCase.php` — base class (CODE-034: back-fills a seller profile on legacy registered-offer fixtures)
- `phpunit.xml` — test DB config (`postgres-test` host, `rfq_testing` database)
- Existing examples:
  - `tests/Feature/Models/CategoryWalkUpTest.php` — model unit-style tests
  - `tests/Feature/Buyer/InviteSupplierNotificationTest.php` — controller + notification
  - `tests/Feature/Casts/IntArrayCastTest.php` — custom cast tests
  - `tests/Feature/Components/OfferSummaryComponentTest.php` — Blade component
- `tests/Feature/HelpersTest.php` — helper functions
