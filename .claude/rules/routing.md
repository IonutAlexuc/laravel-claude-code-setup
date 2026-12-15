---
paths:
  - "routes/web.php"
  - "routes/web/**"
  - "routes/auth.php"
  - "bootstrap/app.php"
  - "app/Http/Middleware/**"
  - "app/Providers/RateLimitServiceProvider.php"
---

Details CLAUDE.md § "Routing".

## Routing

### Per-area files, not a monolith

**ARCH-020**: `routes/web.php` is a thin loader. Real routes live in
`routes/web/<area>.php`:

```
routes/web/public.php    — /, /pages/*, /how-it-works/{role}, /rfq/* token group
routes/web/admin.php     — /admin/* (role:admin, no `verified` requirement)
routes/web/buyer.php     — /buyer/*, /buyer/suppliers/*, /guides/*
routes/web/supplier.php  — /supplier/*, /supplier/guides/*
routes/web/manager.php   — /manager/* (auth, verified, role:manager)
routes/web/shared.php    — /api/suppliers/*, /files/*, /company/media/*, /profile, /user/*
routes/auth.php          — Breeze auth scaffolding (unchanged)
```

New route? Pick the file by the **role / audience**, not by the
controller's namespace. A route accessible to both buyer and admin
goes in `shared.php`, not `buyer.php` — even if it points at a
`Buyer\…` controller.

When a new area emerges (e.g. an internal /reports/ family), create
`routes/web/reports.php` and add a `require` line to `routes/web.php`.
Don't grow any of the existing files past ~250 LOC.

### Group wrappers

Every area file declares its full group on entry:

```php
Route::middleware(['auth', 'verified', 'role:buyer'])
    ->prefix('buyer')
    ->name('buyer.')
    ->group(function () {
        // …routes here…
    });
```

The four building blocks:
- `middleware([...])` — auth + verification + role gate (see below).
- `prefix('<area>')` — URL prefix.
- `name('<area>.')` — route-name prefix.
- `group(function () { … })` — the body.

For sub-groups (e.g. "buyer routes that additionally require an
approved company"), nest a second `->group()` with the extra
middleware:

```php
Route::middleware(\App\Http\Middleware\RequireApprovedCompany::class)
    ->group(function () {
        // Routes only an approved buyer can hit.
    });
```

### Middleware stack

The standard middleware chain per area:

| Area      | Stack                                                   |
|-----------|---------------------------------------------------------|
| Public    | none (or `throttle:<limiter>` where relevant)           |
| Auth-only | `auth`                                                  |
| Buyer     | `auth`, `verified`, `role:buyer`                        |
| Supplier  | `auth`, `verified`, `role:supplier`                     |
| Manager   | `auth`, `verified`, `role:manager` (`routes/web/manager.php`) |
| Admin     | `auth`, `role:admin` (no `verified` — admin email is trusted) |
| Approved-only | `RequireApprovedCompany` on top of buyer/supplier   |
| Every request (`web` group) | `EnsureUserIsActive`, appended in `bootstrap/app.php` — a signed-in account whose `status` is not `active` (suspended, disabled) is logged out on its next request; an impersonation session passes while the impersonator is active. A status compare on the user the request loads anyway — no query of its own (pinned in `tests/Feature/Performance/EnsureUserIsActiveQueryTest.php`). |

The `role:` middleware takes a comma list (`role:buyer,admin`) for
shared endpoints.

**`noindex` (CODE-085)** — `App\Http\Middleware\NoIndex` sends `X-Robots-Tag:
noindex, nofollow`. `routes/web.php` wraps admin / buyer / supplier / manager /
shared / auth.php in it, so a route added there gets it for free (GET
`/register` opts out with `withoutMiddleware('noindex')`); `public.php` sets it
per route / group on every secret-URL surface (token pages, email preferences,
managed-account activation, `/go/event/*`, `/pages/{slug}/pdf`,
`/dashboard`). A public, indexable page goes
in `App\Support\Sitemap` instead; `tests/Feature/Public/NoIndexHeaderTest.php`
fails on a GET route that is neither. Keep `public/robots.txt` in step
(`RobotsTxtTest`).

### Route names

Format: `<area>.<resource>.<action>`.

- `buyer.projects.index`
- `buyer.projects.show`
- `buyer.projects.media.upload`        ← nested resource
- `supplier.offers.edit`
- `rfq.token.offer.submit`             ← public token area uses `rfq.` prefix
- `admin.companies.show`

Always set a name — `->name('…')`. Routes without names can't be
referenced by `route()` and can't be tested with `$response->assertRedirect(route(…))`.

### Route binding

Use **route-model binding** instead of fetching by ID in the
controller:

```php
// ✓ Route::get('/projects/{project}', …)
public function show(Project $project) { … }

// ✗ Route::get('/projects/{id}', …)
public function show(int $id) {
    $project = Project::findOrFail($id);
    …
}
```

When a model uses a non-`id` route key, the model itself declares it:

```php
// app/Models/Project.php
public function getRouteKeyName(): string { return 'project_code'; }
```

For uuid-keyed media: `{media:uuid}` in the route is fine for
one-off bindings.

### Resource verbs

| HTTP | Action        | Route name suffix |
|------|---------------|-------------------|
| GET  | index / list  | `.index`          |
| GET  | create form   | `.create`         |
| POST | store         | `.store`          |
| GET  | show          | `.show`           |
| GET  | edit form     | `.edit`           |
| PATCH | update        | `.update`         |
| DELETE | destroy     | `.destroy`        |

Custom action (cancel / publish / award / withdraw) → `POST` to
`/<resource>/{x}/<action>` with name `.action`. Examples:
`buyer.projects.publish`, `buyer.projects.cancel`,
`supplier.offers.withdraw-permanently`.

Avoid `GET` for state-mutating endpoints (SEC-017).

### Wizard steps

Multi-step wizards constrain the step segment with `->where()`:

```php
Route::get('/projects/{project}/edit/{step?}',  …)
    ->name('projects.edit')
    ->where('step', '[1-6]');
Route::patch('/projects/{project}/step/{step}', …)
    ->name('projects.step.update')
    ->where('step', '[1-6]');
```

The FormRequest behind the PATCH reads `$this->route('step')` to
branch its rules (ARCH-007).

### Throttle / rate limit

**SEC-012/013/014/021/022/026**: every public unauthenticated endpoint that
does work needs an explicit throttle, applied via
`->middleware('throttle:<limiter-name>')` (group-level for the group, plus a
tighter route-level bucket on writes). Stated once, with the limiter
registrations (`app/Providers/RateLimitServiceProvider.php`, ARCH-075), the
group + route example and the bucket-key decision table, in
`.claude/rules/security.md` § "Rate limiting — every public endpoint".

### Closures vs. controller methods

Tiny route bodies (the `dashboard` redirect, the welcome page) can
stay as closures. Anything that:

- takes more than a Request + returns a redirect/view, or
- needs validation, or
- needs authorisation beyond `role:*`,

goes through a controller method. Closures don't get FormRequest
binding, can't carry inline `use` imports cleanly, and are invisible
to `php artisan route:list --columns=name,uri,middleware,action` when
debugging.

The exception in `public.php` (the `/dashboard` redirect) is intentional: they're one-shot enough that promoting them
to a controller would only add ceremony.
