---
paths:
  - "tests/**"
  - "phpunit.xml"
  - "bin/dusk*.sh"
  - ".env.dusk.example"
  - "app/Providers/ParallelTestingServiceProvider.php"
---

Details CLAUDE.md § "Testing".

## Testing

### `DatabaseTransactions`, not `RefreshDatabase`

**CODE-020 learning**: the migration set has a data-dependency on
seeded category rows (`2026_04_18_170000_restructure_categories_taxonomy`
inserts records with `parent_id = 5`, which the CSV seeder populates).
A fresh `migrate:fresh` from an empty database fails with a foreign
key violation on `categories.parent_id`.

The test DB (`rfq_testing`) is pre-loaded by copying the schema + seed
data from `rfq_platform` (see the CODE-020 commit body for the
one-shot setup). Tests then use `DatabaseTransactions` so each test
wraps in a transaction and rolls back — no `migrate:fresh` needed.

```php
use Illuminate\Foundation\Testing\DatabaseTransactions;

class MyServiceTest extends TestCase
{
    use DatabaseTransactions;
    // ...
}
```

**Don't use `RefreshDatabase`** in new tests until the migration
ordering is fixed. If you re-seed the test DB and break the schema,
the recovery procedure (dump/restore from `postgres-rfq` into
`postgres-test-rfq`, including why it uses bare `docker exec` and why the
`2>/dev/null` is mandatory) is in
[`docs/dev_environment.md`](../../docs/dev_environment.md) § 1.

### Parallel runs

`php artisan test --parallel --processes=6` works (ParaTest, dev dependency since
2026-11-19). Laravel would give each worker an EMPTY `rfq_testing_test_<n>` and
migrate it — impossible here (CODE-020) — so
`App\Providers\ParallelTestingServiceProvider` clones each worker's database
from `rfq_testing` (`CREATE DATABASE … TEMPLATE`) and drops it at the end.
Postgres refuses to clone a database with open sessions: don't run a
sequential suite (or tinker against `rfq_testing`) at the same time.

### Mail + queue assertions

For actions that fan-out mail:

```php
Mail::fake();
app(AwardProjectAction::class)->execute(...);
Mail::assertQueued(AwardWinnerMail::class, 1);
Mail::assertQueued(AwardBuyerConfirmationMail::class, $buyerUserCount);
Mail::assertQueued(AwardLoserMail::class, $loserCount);
```

For actions that queue jobs: `Queue::fake()` + `Queue::assertPushed(JobClass::class)`.

### Factories must match schema

When renaming or dropping a column in a migration, **fix the factory in the
same commit** — a stale factory breaks half the suite at
`Company::factory()->create()` time. Full statement and the CODE-020 history:
`.claude/rules/migrations.md` § "Factories must match schema".

### Test directory layout

Actual folders on disk today (`ls tests/Feature/` to refresh — list
refreshed 2026-11-20; a few loose `*Test.php` files also sit directly in
`tests/Feature/`):

```
tests/Feature/Account/         — account / My Company / role-grant flows
tests/Feature/Actions/         — *ActionTest.php (AwardProjectAction, …) + Actions/Offer/ for per-step tests
tests/Feature/Admin/           — admin-area HTTP tests
tests/Feature/Auth/            — login / register / password reset
tests/Feature/Buyer/           — buyer-role HTTP tests
tests/Feature/Casts/           — custom Eloquent cast tests (IntArrayCast, …)
tests/Feature/Compliance/
tests/Feature/Components/      — Blade x-component tests
tests/Feature/Console/         — artisan command tests
tests/Feature/Conventions/
tests/Feature/Email/
tests/Feature/Enums/
tests/Feature/Events/
tests/Feature/Feedback/
tests/Feature/Help/            — HelpPanelTest (UI-005)
tests/Feature/Invite/
tests/Feature/Jobs/
tests/Feature/Mails/           — Mailable tests (MailRerouteTest, …)
tests/Feature/Manager/         — manager-role HTTP tests
tests/Feature/Migrations/      — migration tests
tests/Feature/Models/          — model-level helpers (walk-up, query scopes)
tests/Feature/Offer/           — offer lifecycle
tests/Feature/Ops/
tests/Feature/Performance/     — PERF-* assertions (query counts, etc.)
tests/Feature/Policies/        — policy-only tests (Gate-level regression coverage)
tests/Feature/Pricing/
tests/Feature/Public/
tests/Feature/Rfq/             — token-page HTTP tests (anonymous flow)
tests/Feature/Rules/
tests/Feature/Security/        — SEC-* regression tests
tests/Feature/Services/        — *ServiceTest.php (OfferService, MatchingService, …)
tests/Feature/Supplier/        — supplier-role HTTP tests
tests/Feature/Views/           — BladeSourceConventionsTest (static Blade-source rules)
```

New tests go under the matching subfolder; mirror the namespace
(`Tests\Feature\Services`) to keep IDE autocompletion happy.
Don't scaffold empty folders — create a new folder with the first real test.

### Browser tests (Laravel Dusk)

Dusk drives a **real browser** (Selenium) against the served app — use it
for end-to-end journeys the Feature suite can't exercise (Alpine wizards,
real mail round-trips, Turbo navigation). **Dusk = E2E journeys; business
logic + edge cases still belong in Feature tests.** Spec:
`docs/dusk_browser_testing_spec.md`; local setup (the `.env.dusk.local`
with dev's `APP_KEY`, the pinned `selenium` service in the gitignored
`docker-compose.override.yml`): [`docs/dev_environment.md`](../../docs/dev_environment.md) § 2.

**Run:**

```bash
bin/dusk.sh                          # full Browser suite
bin/dusk.sh --filter=AuthSmokeTest   # one class / method
```

`bin/dusk.sh` brings up the `selenium` container, ensures the `rfq_dusk`
DB exists (provisioning it via `bin/dusk-db-refresh.sh` if absent), builds
Vite assets + removes `public/hot`, then runs `php artisan dusk` inside
`php-fpm`.

**Aborted-run recovery (Gotcha A):** `php artisan dusk` swaps `.env` →
`.env.dusk.local` for the run; a killed run leaves the dev app on the Dusk
env (pointing at `rfq_dusk`!). `bin/dusk.sh` traps EXIT and restores `.env`
from `.env.backup`; if you ran `dusk` by hand, `mv .env.backup .env`.

**DB isolation:** `rfq_dusk` on `postgres-test-rfq`, provisioned by
dump/restore from dev (never `migrate:fresh` — CODE-020). Tests isolate
with `DatabaseTruncation`, but `DuskTestCase` **overrides
`truncateDatabaseTables()`** because Laravel 13's trait runs `migrate:fresh`
(the forbidden path) — it forces the migrated flag and only truncates
transactional tables. `mailpit-rfq` is the **shared dev Mailpit**: the
`MailpitClient` helper is read-only (never deletes) and every assertion is
keyed by unique-per-test data.

Tests live in `tests/Browser/`; page objects in `Concerns/`
(`RegistersCompany`, `PublishesRfqViaWizard`, `SubmitsOfferViaWizard`,
`CreatesOffers`), Mailpit wrapper in `Support/`. Interactable elements get
a minimal `dusk="…"` attribute; tests reference `@name`.

### Lint the compiled views after a Blade edit

Detail (the gate command, why not to pipe it through `tail`, the `\'` footgun,
rule 8 of `BladeSourceConventionsTest`): `.claude/rules/blade-views.md`
§ "Lint the compiled views after a Blade edit".

### Query counting in tests

Detail: `.claude/rules/performance.md` § "Query counting in tests".
