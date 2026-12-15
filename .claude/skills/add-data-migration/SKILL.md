---
description: Use this skill when adding any database migration in the RFQ platform — schema changes, data backfills, column additions/removals, or seeding lookup data. Covers naming, idempotency, down() reversibility, and the LookupCache invalidation that backfill migrations need.
---

# Add Data Migration

## When in doubt — read this first

If your migration touches any column in a table that has a cached
lookup, you MUST call `\App\Support\LookupCache::forget('<key>')` at
the END of `up()`.

**Canonical key list lives in `app/Support/LookupCache.php`** — read
it before picking a key (`grep "self::remember(" app/Support/LookupCache.php`
gives the full set). Keys `forget()` doesn't recognize are no-ops, so
typos fail silent — copy from the source, don't reproduce a stale
table here.

Common keys today: `categories` (also drops the derived `categories.tree`
and the `Category` walk-up memo), `categories.parents`, `countries`,
`countries.all`, `timezones`, `industries`, `certifications`, `incoterms`,
`payment_terms`, `company_sizes`, `turnover_ranges`, `company_types`.
`flushAll()` is available if your migration touches several tables.

Without the forget call, deployed workers serve stale cached data
**forever** (`Cache::rememberForever` — only busted by admin writes,
which don't run during deploys).

## Filename convention

```
YYYY_MM_DD_HHMMSS_descriptive_snake_case.php
```

- The timestamp prefix must be later than the last existing migration's.
- Never reuse a timestamp.
- Use `php artisan make:migration <name>` — it generates the timestamp correctly.
- Name describes intent, not implementation: `add_doc_options_to_categories` not `alter_categories_table_v3`.

## up() rules

### Schema changes

Standard Laravel — wrap in `Schema::table` or `Schema::create`. For new columns on existing tables, always `->nullable()` unless you have a meaningful default for existing rows.

### Data backfills

Make them **idempotent**. A migration that runs partially (or twice — happens in dev) must produce the same end state.

```php
// ✅ Good — only updates rows that need it
DB::table('categories')
    ->where('slug', 'cnc-turning')
    ->whereNull('doc_options')   // ← idempotency guard
    ->update(['doc_options' => json_encode(['Material Cert', 'Spec sheet'])]);

// ❌ Bad — overwrites admin edits silently on every re-run
DB::table('categories')
    ->where('slug', 'cnc-turning')
    ->update(['doc_options' => json_encode([...])]);
```

For inserts use `insertOrIgnore` or `updateOrInsert` (matching on a unique key like `slug`), never `insert()` alone.

### JSONB columns holding FK ids

See `add-jsonb-fk-column` skill — never use the default `'array'` cast, always `\App\Casts\IntArrayCast::class`.

### Cache invalidation

Final step inside `up()` for any backfill touching a cached column:

```php
public function up(): void
{
    // ... backfill work ...

    \App\Support\LookupCache::forget('categories');
}
```

## down() rules

**NEVER `throw new \LogicException(...)`** in down().

Past version of `2026_05_22_075955_normalize_jsonb_id_arrays_to_int.php` did this — it blocked `migrate:rollback` for ALL newer migrations and made `migrate:fresh` impossible on dev databases. The fix was a no-op down with a comment. Don't repeat the bug.

Three valid patterns:

```php
// Pattern 1 — Reversible schema change
public function down(): void
{
    Schema::table('offers', function (Blueprint $table) {
        $table->dropColumn('latest_status_type');
    });
}

// Pattern 2 — Data-only that's idempotent on re-up
public function down(): void
{
    // Intentionally a no-op. The up() SQL is idempotent —
    // re-running it on a partial state produces the same end state,
    // so we don't need an inverse here. Restore from backup if a
    // full rollback to pre-migration data is needed.
}

// Pattern 3 — Genuinely irreversible data normalisation
public function down(): void
{
    // Intentionally a no-op. Reverting normalised data to its
    // previous shape would re-introduce the bug this migration
    // fixed. Restore from backup if rollback is genuinely needed.
}
```

## Example — full backfill skeleton

```php
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;

return new class extends Migration
{
    public function up(): void
    {
        $rows = [
            ['slug' => 'cnc-turning', 'doc_options' => ['Material Cert', 'Spec sheet']],
            ['slug' => 'cnc-milling', 'doc_options' => ['Spec sheet', 'Drawing']],
        ];

        foreach ($rows as $row) {
            DB::table('categories')
                ->where('slug', $row['slug'])
                ->whereNull('doc_options')
                ->update(['doc_options' => json_encode($row['doc_options'])]);
        }

        // CRITICAL — bust the LookupCache for any cached column we wrote to.
        \App\Support\LookupCache::forget('categories');
    }

    public function down(): void
    {
        // Intentionally a no-op. up() is idempotent (where IS NULL guard).
        // Restore from backup if pre-migration values matter.
    }
};
```

## Anti-patterns specific to RFQ

| ❌ Don't | ✅ Do |
|---|---|
| `DB::table('categories')->where('id', 988)->update(...)` — hardcoded ID couples to seed-row IDs | `DB::table('categories')->where('slug', 'cnc-turning')->update(...)` |
| Forgetting `LookupCache::forget()` on cached columns | Add it as the LAST line of `up()` |
| `throw new \LogicException` in down() | No-op down() with comment explaining why |
| DDL + data mutations in one migration | Split into schema-only migration + data-only migration |
| `'array'` cast on a JSONB column of FK ids | Use `\App\Casts\IntArrayCast::class` — see `add-jsonb-fk-column` skill |
| Overwriting existing column values on every re-run | Add `where(col, IS NULL)` guard |

## Production register

A migration bound for production gets a row in **`docs/production_migrations.md`**
in the same commit (CLAUDE.md § "Migrations — beyond filename timestamps").
Staging is dump-restored, so production is the only place migrations run in
sequence against data nobody can regenerate — the register is the only record
of that path and of any manual deploy step `artisan migrate` doesn't carry.

## Test requirement

**Never run `migrate:fresh`** — not on dev, not on `rfq_testing`. This schema
cannot be built from empty (CODE-020: the taxonomy restructure needs seeded
categories), and `migrate:fresh` against the test DB drops it. Instead:

```bash
# Apply forward on dev, then prove the rollback works and re-apply:
docker compose exec -T php-fpm php artisan migrate
docker compose exec -T php-fpm php artisan migrate:rollback --step=1
docker compose exec -T php-fpm php artisan migrate
```

Then bring `rfq_testing` level with dev — either the dump/restore procedure in
CLAUDE.md § Testing, or `php artisan migrate` with `DB_HOST=postgres-test
DB_DATABASE=rfq_testing` for a plain additive migration. The migration count
in both databases should match.

If the migration encodes business logic (taxonomy restructure, JSONB
normalisation, a backfill), add a regression test under `tests/Feature/Migrations/`
that asserts the post-migration state — see the `Backfill*Test.php` files there.

## Related files

- `app/Support/LookupCache.php` — list of cached keys, when to bust
- `app/Casts/IntArrayCast.php` — for JSONB FK array columns
- `CLAUDE.md` § "Migrations — beyond filename timestamps" — long-form rationale
- Recent good examples:
  - `database/migrations/2026_05_21_172518_add_doc_options_to_categories.php` — schema + cache bust
  - `database/migrations/2026_05_21_172550_backfill_category_doc_options_l1.php` — backfill + idempotent
