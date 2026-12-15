---
paths:
  - "database/**"
---

Details CLAUDE.md § "Database" and § "Migrations — beyond filename timestamps" (plus "Factories must match schema" of § "Testing").

## Database

### Migration Filename Timestamps

New migrations **must** use the current real-time timestamp produced by
`php artisan make:migration`. Don't hand-date a migration into the past
or future. Background:

- The repository's early migrations (`2026_04_07_*`) used hand-set
  timestamps so the seed-data of the MVP would line up tidily — several
  cluster within a 10-second window because they were added in a single
  sitting.
- Later migrations use real-time timestamps. Mixing the two patterns
  creates ordering ambiguity and makes `git blame` on a migration
  filename misleading.

Going forward:

- Run `php artisan make:migration add_<thing>_to_<table>` and let
  Laravel pick the timestamp.
- If you need to merge a stack of migrations that touch the same
  table, prefer a single migration class with multiple `Schema::table`
  calls over hand-dating filenames apart.
- For pure index migrations (no data change), add a short comment
  noting which audit finding requested the index so future readers
  can correlate `REVIEW.md` items.

Out of scope: the existing `2026_04_07_*` cluster stays as-is — these
are historical artifacts of the initial seed-data pass.

---

## Migrations — beyond filename timestamps

The "Migration Filename Timestamps" rule above covers naming. These
rules cover the rest.

**Anything bound for production also gets a row in
[`docs/production_migrations.md`](../../docs/production_migrations.md), in the same
commit as the migration.** Staging is deployed by restoring a dev dump, so
migrations never run there — production is the only environment where they
execute in sequence against data nobody can regenerate, and that register is
the only record of the path.

### Always write `down()`

Reversible migrations let you `migrate:rollback` during dev iteration
and roll back a bad production deploy without dropping the DB. Two
rules:

- Every `Schema::table(...)` / `Schema::create(...)` in `up()` has a
  matching reverse in `down()`.
- Data migrations: `up()` does the insert/update, `down()` either
  reverses it (when possible) or is a no-op with a comment explaining
  why + restore-from-backup guidance for production rollbacks. **Avoid
  `throw \LogicException` in `down()`** — it blocks the entire
  `migrate:rollback` chain (including unrelated newer migrations) and
  makes `migrate:fresh` impossible on dev DBs. The no-op + comment
  pattern is forward-compatible with re-running `up()` whenever the
  `up()` SQL is idempotent (which it usually is for data normalisation
  migrations). See
  `2026_05_22_075955_normalize_jsonb_id_arrays_to_int` for the canonical
  example.

```php
public function up(): void
{
    Schema::table('offers', function (Blueprint $table) {
        $table->boolean('fully_compliant')->default(true)->after('total_price');
    });
}

public function down(): void
{
    Schema::table('offers', function (Blueprint $table) {
        $table->dropColumn('fully_compliant');
    });
}
```

For complex restructurings (rename → backfill → drop), keep the same
3-step pattern in `down()` but in reverse.

### Bust LookupCache after backfilling cached columns

`LookupCache` memoizes lookup tables (categories, countries, …) with
`rememberForever`. Backfill migrations that write to a cached column
(e.g. `categories.doc_options`, `ph_specs`, `typical_qty`) must bust
the relevant cache key at the **end of `up()`** so a deployed worker
serves fresh data:

```php
public function up(): void
{
    DB::table('categories')->where('id', 988)->update([
        'doc_options' => json_encode(['Material Cert', 'Spec sheet', …]),
    ]);

    \App\Support\LookupCache::forget('categories');
}
```

Without this, the cached payload from before the migration is served
up to forever (until an admin write triggers `LookupCache::flushAll`).
For staging environments pushed via direct DB dump-restore there is
no admin write — the stale cache persists across deploys.

### Idempotent data migrations

A data migration that runs on a partially-migrated environment can't
assume the data isn't already there. Use `updateOrInsert` for
upsertable lookup data:

```php
DB::table('certifications')->updateOrInsert(
    ['code' => 'ISO9001'],            // match
    ['name' => 'ISO 9001:2015', …],   // update
);
```

For migrations that insert if-not-exists:

```php
if (! DB::table('categories')->where('id', 5)->exists()) {
    DB::table('categories')->insert([…]);
}
```

When `insertOrIgnore` will do, prefer it — it's a single round-trip
and lets the unique constraint do the work. The matching pipeline
(`MatchingService::run`) uses `ProjectSupplierMatch::insertOrIgnore`
for the same reason.

### Schema migration vs data migration — keep them separate

A single migration class should change EITHER schema OR data, not both.

- Schema: `Schema::table` / `Schema::create` calls only.
- Data: `DB::table()` upserts / updates / deletes only.

When a feature needs both (e.g. add a column + backfill it), write
two migration files. Schema first, data second. The schema migration
stays trivially reviewable; the data migration is the one that needs
the careful idempotency check.

### Indexes — when to add a migration

(Heading of CLAUDE.md § "Performance"; stated in full here.)

Migrate an index when **either**:

1. A query that scans > 10k rows in production was identified by
   pgAdmin / `EXPLAIN ANALYZE` as a missing-index problem.
2. A new column ends up in a `WHERE`, `ORDER BY`, or `JOIN ON`
   predicate that doesn't already have an index covering it.

Always:
- Name the index explicitly (`<table>_<col>_<col>_idx`). Postgres
  auto-names are unstable across migrations.
- Add the PERF-XXX or "added because of <query>" comment (next section).
- Write the `down()` (`$table->dropIndex('<name>')`).
- For JSONB columns used in `whereJsonContains`, use a GIN index
  (PERF-013) — `DB::statement(...)`, shape below.

### Adding an index — bookmark the ticket

The migration's `up()` should have a
comment line explaining which audit finding requested it:

```php
// PERF-014: supplier discovery filters on (status, visibility) and
// sorts by offer_deadline. Without this composite the planner
// falls back to a seq scan + sort, ~120ms on 50k rows.
$table->index(['status', 'visibility', 'offer_deadline'], 'projects_status_visibility_deadline_idx');
```

For GIN / GIST indexes that can't be expressed in the Blueprint
DSL, use `DB::statement(...)` directly:

```php
public function up(): void
{
    DB::statement('CREATE INDEX companies_industry_ids_gin_idx ON companies USING gin(industry_ids)');
}
public function down(): void
{
    DB::statement('DROP INDEX IF EXISTS companies_industry_ids_gin_idx');
}
```

### `ALTER TABLE` is locking

In Postgres, adding a NOT NULL column with a default is a
table-rewrite — blocks reads/writes for the duration. For large
tables (offers, projects with > 100k rows), do it in two steps:

1. Migration A: add column as nullable, no default.
2. Data migration: backfill in chunks (`->chunkById(1000, …)`).
3. Migration B: alter to NOT NULL + add default for future inserts.

The repo isn't big enough for this to bite yet, but the pattern is
in `database/migrations/2026_04_21_120000_structured_delivery_location.php`
for the address → street_address rename.

### Forbidden in migrations

- **No factory calls.** Migrations run before factories exist
  (well, during package discovery they might, but the convention
  is data-only, no Eloquent).
- **No `Eloquent::create()`** — use `DB::table()->insert([...])`.
  Eloquent models can mutate over time; migrations should remain
  hermetic against current-state model definitions.
- **No `now()` from Carbon as a default** — bake the value:
  ```php
  // ✗ — moves on every reseed
  $table->timestamp('created_at')->default(now());
  // ✓
  $table->timestamps();  // automatic
  // or
  $table->timestamp('created_at')->useCurrent();
  ```

---

### Factories must match schema

(Heading of CLAUDE.md § "Testing"; stated in full here.)

Factories (`database/factories/*.php`) are tested through every other
test indirectly — if a factory references a column that no longer
exists, half the suite breaks at `Company::factory()->create()` time.

Audit history caught two stale columns under CODE-020:
- `CompanyFactory` had `address` (renamed to `street_address` in
  `2026_04_21_120000_structured_delivery_location`).
- `ProjectFactory` had `delivery_location` (column split into
  `delivery_country_id` + `delivery_lat`/`delivery_lng`).

When renaming or dropping a column in a migration, **fix the factory
in the same commit**. The test suite is the failure detector — keep
it sharp.
