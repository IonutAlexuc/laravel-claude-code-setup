---
paths:
  - "app/Queries/**"
  - "app/Services/**"
  - "app/Support/LookupCache.php"
  - "app/Observers/**"
  - "app/View/Composers/**"
  - "tests/Feature/Performance/**"
---

Details CLAUDE.md § "Performance".

## Performance

27 PERF-* tickets boiled down to these rules. They're concrete and
greppable — when a code review catches a regression here, link the
PERF number in the comment.

### Eager loading — no N+1

**The rule**: any place that iterates a Collection and accesses a
relation on each element must eager-load that relation before the
loop. Two flavours:

```php
// At query time (controller / Query object):
Project::with([
    'buyerCompany.country',
    'category.parent.parent',         // dotted chains for nested
    'offers' => fn ($q) => $q->whereIn('status', OfferStatus::values(OfferStatus::activeSet())),
])->get();

// After the fact (when you already have the model and need a relation
// the original query didn't load):
$project->loadMissing(['offers.supplierCompany', 'category']);
```

**`loadMissing` vs `load`**: prefer `loadMissing` — it's a no-op when
the relation is already loaded. `load` re-queries unconditionally,
which silently doubles the DB cost when an upstream caller already
ate it (PERF-018 closed this exact regression in `MatchingService`).

**Counts**: use `withCount` for "how many offers does this project
have?", never `$project->offers->count()` in a loop:

```php
Project::withCount([
    'offers',
    'offers as submitted_offers_count' => fn ($q) =>
        $q->whereIn('status', OfferStatus::values(OfferStatus::activeSet())),
])->get();
```

**Select specific columns** when the relation is wide and you only
need a couple:

```php
->with(['supplierDetail:company_id,certifications', 'supplierProfile:id,user_id,delivery_countries'])
```

### Caching policy

Three layers:

1. **`LookupCache`** for hot, rarely-changing reads (countries,
   industries, certifications, incoterms, payment terms, category
   parents). PERF-005 / PERF-006 / PERF-028 — stated in full in CLAUDE.md
   § "LookupCache for hot lookups"; don't re-read these tables directly in
   controllers / view composers.
2. **View Composers** for per-request data shared across views.
   PERF-001 cached the supplier/buyer sidebar counts this way.
3. **`Cache::remember` for derived data** (admin dashboard stats,
   nav badges):
   ```php
   Cache::remember('admin.dashboard.stats', 60, fn () => [/* … */]);
   ```
   Cache **arrays and scalars only** (PERF-028 — Laravel 13 unserializes any
   object as `__PHP_Incomplete_Class`), and only what something reads: the
   old `matching.project.{id}` key was written and busted for months with no
   reader (removed under PERF-030).

**Cache invalidation**:

- Keep the key namespace short and dotted: `admin.dashboard.stats`,
  `nav.badges.user.{id}`, `lookup.countries`.
- Bust on the write boundary. The repo uses Observers
  (`CompanyObserver`, `ProjectObserver`) + closure hooks in
  `AppServiceProvider::boot` to forget cache keys when relevant
  models change.
- A model that participates in caching should have a short
  `# PERF-XXX: invalidated by …` comment near the `$cacheKey` or
  on the Observer hook.

**TTLs** to pick:

| Data                                   | TTL          |
|----------------------------------------|--------------|
| Taxonomy / lookup tables               | forever (busted by admin write) |
| Admin dashboard stats                  | 60 seconds   |
| Sidebar nav badges                     | until write  |
| User-specific feature flags / prefs    | session-scoped, no cache |

### Indexes — when to add a migration

Migrate an index when a query scans > 10k rows in production
(`EXPLAIN ANALYZE`), or a new column lands in a `WHERE` / `ORDER BY` /
`JOIN ON` predicate no index covers. The full rule (explicit
`<table>_<col>_<col>_idx` name, PERF-XXX comment, `down()`, GIN for JSONB
under PERF-013, PERF-014 example) is stated once, in
`.claude/rules/migrations.md` § "Indexes — when to add a migration".

### Query counting in tests

When a regression "two queries became fourteen" is the actual bug,
catch it with a query counter:

```php
DB::enableQueryLog();
app(BuyerProjectQuery::class)->run(...);
$count = count(DB::getQueryLog());
$this->assertLessThanOrEqual(6, $count, 'Query count regression');
```

The existing `tests/Feature/Performance/` directory holds these
assertions. Don't write a perf test for every method — write one
for hot paths that have already burned us (dashboard, list pages,
matching).

### Pagination is non-negotiable above 100 rows

`->get()` on any unbounded query is a deferred memory bomb. Use:

- `->paginate(12)->withQueryString()` for buyer/supplier list pages
  (12 rows = the convention).
- `->cursorPaginate(50)` when the result set is large and the user
  always loads in order (audit log, message stream).
- `->chunk(500, fn ($rows) => …)` for queued / CLI jobs (the
  company-deletion fan-out under PERF-009 uses this).

Never load a "potentially thousands of rows" relation through `with()`
without a constraint. Use a sub-query or explicit closure:

```php
// ✗ explodes for a project with 200 invitees
$project->load('invitees');

// ✓ scoped
$project->load(['invitees' => fn ($q) => $q->where('status', 'submitted')->limit(50)]);
```

### Synchronous external calls — wrap in queues

External HTTP / SOAP / SMTP calls inside a web request are PHP-FPM
worker-killers when the upstream is slow. Rule: anything that hits
a third-party service goes through a queued Job or `Mail::queue`,
**not** `Mail::send` / `Http::get` inside the controller. SEC-026
fixed VIES — the same rule applies for any new integration (throttle,
timeout and fallback for a call that must stay synchronous:
`.claude/rules/security.md` § "Subscription & external service calls").

### `select()` early, not late

Eloquent loads every column by default. For list/index pages where
half the columns are unused, narrow at the query level:

```php
Offer::select('id', 'project_id', 'supplier_company_id', 'status',
              'total_price', 'currency', 'submitted_by')
     ->with(['project:id,project_code,title,buyer_company_id'])
     ->paginate(12);
```

Mostly a memory win, but on wide tables (offers has 30+ columns) it
shows up in `EXPLAIN ANALYZE`'s "rows read" too.
