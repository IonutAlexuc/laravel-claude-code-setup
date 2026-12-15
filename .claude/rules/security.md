---
paths:
  - "app/Http/Controllers/**"
  - "app/Http/Requests/**"
  - "app/Http/Middleware/**"
  - "app/Policies/**"
  - "app/Models/**"
  - "routes/web.php"
  - "routes/web/**"
  - "routes/auth.php"
  - "resources/views/rfq/**"
  - "app/Support/{HtmlSanitizer,TiptapHtml,CloudflareIps,CanonicalUrl}.php"
  - "app/Providers/{AppServiceProvider,RateLimitServiceProvider}.php"
---

Details CLAUDE.md § "Security" (and holds the one full statement of the "Rich-text Sanitisation Policy" of § "View Structure" and of the rate-limit rule of § "Routing").

## Security

The codebase has been through a 34-ticket security audit (SEC-001 …
SEC-034). The rules below are the lessons; following them is what
keeps new code from re-introducing the bugs we just closed.

### Authorization — IDOR is the #1 risk

**Route-model binding does NOT authorise.** A route declared as
`/buyer/projects/{project}` will happily hand a `Project` to the
controller even when the model belongs to another buyer. Authorisation
is a separate, mandatory step.

Rules:

- **Every** controller method that accepts a route-bound model has to
  authorise. Three valid ways, in preference order:
  1. **FormRequest::authorize()** delegating to a Policy:
     `return $this->user()->can('update', $offer);`
  2. Inline `$this->authorize('update', $offer);` (when no FormRequest).
  3. `abort_unless($x->company_id === auth()->user()->company_id, 403)`
     **only** when the rule is too narrow for a policy ability (e.g.
     parent/child route binding mismatch).
- **Pure ownership** = a focused ability like `OfferPolicy::ownedBy()`
  (ARCH-006). Use it for endpoints where the only question is "is this
  MY resource?" (destroyDraft, downloadMyOwn). Anything that changes what
  was offered is state-aware even when it looks like a file chore: offer
  media upload / delete go through `OfferPolicy::manageMedia` (SEC-056) and
  the submit through `OfferPolicy::submit` (SEC-050) — ownership alone let
  a seller change a Submitted, Won or Lost offer.
- **State-aware** = a fuller policy ability like
  `OfferPolicy::update / withdraw / award`. Use it when status, project
  state, or company-status also gate access.
- **Don't gate on visibility alone** (SEC-001). "Supplier can view a
  Buyer profile" is NOT "any authenticated supplier can view any
  Buyer". The relationship gate — has the supplier ever offered /
  matched / been invited / been awarded by this buyer? — is what
  belongs in the policy.
- **Re-check ownership on EVERY action against a thread/conversation**
  (SEC-018). Authorising `show()` doesn't authorise `reply()` — both
  must call the same `authorizeThreadSupplier()` helper.

### Mass assignment — keep `$fillable` honest

**SEC-010 / SEC-011.** A model's `$fillable` is the public-write
surface. **Never** put a column in `$fillable` that a normal user
should not be able to change:

| Model     | Forbidden in $fillable                                          |
|-----------|-----------------------------------------------------------------|
| `User`    | `role`, `status`, `email_verified_at`, `company_id`             |
| `Company` | `status`, `approved_at`, `approved_by`, `admin_notes`, `verified_at`, `verified_by` |
| `Project` | `buyer_company_id`, `status` (set only by lifecycle Actions)    |
| `Offer`   | `status` (set only by OfferService / SubmitOfferAction)         |

Set these via explicit setters, observers, or dedicated admin
endpoints. A `$user->fill($request->all())` call somewhere is the
classic foothold for "user upgrades self to admin" — and the
`$fillable` list is the only thing standing in the way.

### Rich text & XSS

**ARCH-018 / SEC-006 / SEC-007 / SEC-008 / SEC-027 / SEC-030.** One
rule: **sanitise ONCE, at the write boundary**. This is the one full
statement of the "Rich-text Sanitisation Policy" (CLAUDE.md § "View
Structure" points here):

- Controllers / FormRequests call `App\Support\HtmlSanitizer::clean($input)`
  before persisting (project descriptions, buyer "about", site pages).
- Model accessors (`get<Name>HtmlAttribute`) return the stored value
  as-is — they do NOT re-run the sanitizer. Do NOT call
  `HtmlSanitizer::clean()` from an accessor.
- Views echo the sanitised content via `{!! $model->field_html !!}` only.
  Plain-text fields keep using `{{ }}`.
- **Never** `{!! $rawColumn !!}` against unsanitised input.

Adding a new rich-text column? Three steps:

1. Sanitise on save in the controller / FormRequest.
2. Add an accessor (use `App\Support\TiptapHtml` for Tiptap-produced
   markup).
3. Echo with `{!! ... !!}` in views.

Further points:

- For plain-text content with line-breaks: `@nl2br($value)` directive
  (SEC-030). Equivalent to `{!! nl2br(e($value)) !!}` but immune to
  the "escape then concat" footgun.
- **No SVG** in user-uploaded images. SVG can carry inline scripts —
  it's stored XSS waiting to happen. SVG is rejected by the
  `mimes:jpg,jpeg,png,webp` rule in `StoreCompanyMediaRequest`,
  `Admin\Company\UpdateCompanyRequest` and both `UploadAvatarRequest`s;
  mirror that for any new image upload (SEC-005).
- Token-page views render `*_html` accessors, not raw columns
  (SEC-008). External recipients are the highest-trust audience to
  protect, not the lowest.

### File uploads & downloads

**SEC-003 / SEC-019 / SEC-025.** File handling is its own attack
surface:

- **Whitelist the collection name** on upload — never accept
  `{collection}` from the URL without checking it against a
  ALLOWED_COLLECTIONS array. The collection becomes a path segment;
  unbounded values let an attacker write outside the intended folder.
- **Whitelist MIME types per collection.** PDFs go to documents,
  STEP files go to drawings_3d, etc. Mixing JPGs into a CAD
  collection is a smell.
- **Every file response carries** `X-Content-Type-Options: nosniff`
  and `X-Frame-Options: DENY`. The repo's `FileController` does
  this — don't roll a new download endpoint without those headers
  (SEC-019).
- **NDA-gated downloads** go through `FilePolicy` (SEC-025). Don't
  serve from `Storage::disk('local')->download()` bypassing the
  authorise step.
- File-name displayed in UI ≠ stored filename. The displayed name
  comes from `media->file_name` (the original), but the stored path
  uses the UUID-based Spatie convention — never use the original
  filename as a path segment.

### Rate limiting — every public endpoint

**SEC-012 / SEC-013 / SEC-014 / SEC-021 / SEC-022 / SEC-024 / SEC-026.**
(The one full statement; CLAUDE.md § "Routing → Throttle / rate limit"
points here.) Any endpoint that:

1. Sends mail,
2. Writes to the DB,
3. Runs a CPU-intensive operation (PDF gen, SOAP call, image transform),
4. Confirms whether a piece of info is "registered" (email, VAT),

needs a throttle — every public unauthenticated endpoint that does work
needs an explicit one. Limiters are registered in
`app/Providers/RateLimitServiceProvider.php` (ARCH-075 — one table, by section):

```php
RateLimiter::for('rfq-token',       fn ($r) => Limit::perMinute(30)->by($r->ip()));
RateLimiter::for('rfq-token-write', fn ($r) => Limit::perMinute(5)->by($r->ip()));
RateLimiter::for('contact-form',    fn ($r) => Limit::perMinutes(10, 5)->by($r->ip()));
RateLimiter::for('password-reset',  fn ($r) => Limit::perMinutes(10, 5)->by(
    strtolower((string) $r->input('email')) . '|' . $r->ip()
));
RateLimiter::for('email-lookup',    fn ($r) => Limit::perMinute(20)
    ->by((string) ($r->user()?->id ?: $r->ip())));
```

Apply via `->middleware('throttle:<limiter-name>')`. Group-level
throttle applies to every route in the group; route-level adds an
additional bucket on top:

```php
Route::prefix('rfq')->middleware('throttle:rfq-token')->group(function () {
    Route::post('/invite/{token}/offer', …)
        ->middleware('throttle:rfq-token-write')   // tighter, write-only
        ->name('token.offer.submit');
});
```

Decision table for the bucket key:

| Endpoint type           | Key by                          | Limit example  |
|-------------------------|---------------------------------|----------------|
| Anonymous public (token)| `$request->ip()`                | 30/min read, 5/min write |
| Sends mail to attacker-controlled email | `email + IP` (see `password-reset`) | 5 per 10 min   |
| Writes to DB            | `$request->ip()`                | ≤ 5/min        |
| Reads "is X registered" / "sensitive" data | user id, fall back to IP | ≥ 20/min (20/min today) |
| Outbound SOAP / API     | user id                         | 5/min          |

Always:
- Apply the throttle at the group level (`->middleware('throttle:rfq-token')`)
  AND add a tighter route-level bucket on write actions
  (`->middleware('throttle:rfq-token-write')`).
- Document the new limiter with a `// SEC-XXX:` rationale comment.
- Don't key by the token / API key itself — an attacker who has the
  token can use one key, so the limit needs to bite on IP or
  request-shape too.

### Information disclosure

**SEC-021 / SEC-022 / SEC-016.** Three classes of leak:

1. **Email enumeration.** Registration, password-reset, invite, and
   `/api/suppliers/lookup-email` all must respond identically whether
   the email exists or not. Different status codes / different
   response bodies / different timing all leak. Return the same
   200 / 204 / `success: true` shape; do the actual mail/check
   asynchronously when applicable.
2. **VAT enumeration.** Same rule for VAT lookups via VIES.
3. **Pre-award contact privacy.** Suppliers see buyer contacts as
   `Nagy B.` (first letter of last name) until contract award.
   Mirrored for buyers viewing supplier contacts. Don't render
   full names + phone numbers before `Project::status === Awarded`
   (SEC-016 + CLAUDE.md § "Pre-award vs post-award"). The **email** is never
   shown to the counterpart, pre- or post-award (2026-10-29) — name, job
   title and the plan-gated phone only; messaging is the channel (rule 28
   of `BladeSourceConventionsTest`).

### SQL injection — Postgres `ilike` patterns

**SEC-023.** Eloquent's bound parameters protect against classic
SQL injection, BUT `LIKE / ILIKE` patterns interpolate `%` and `_`
as wildcards. User input concatenated into a pattern is a
denial-of-service risk (a `%%%%%` pattern can pin the planner) and
in some cases a content-leak vector.

```php
// ✗ raw user input
->where('name', 'ilike', '%' . $request->input('q') . '%')

// ✓ escape wildcards first
$q = addcslashes($request->input('q'), '%_\\');
$query->where('name', 'ilike', '%' . $q . '%');
```

**Whitelist sort columns** the same way:

```php
// ✓
$sort = in_array($request->input('sort'), ['name', 'created_at']) 
    ? $request->input('sort') 
    : 'name';
```

Never feed `$request->input('orderBy')` directly to `->orderBy()` —
even if Eloquent escapes the value, an attacker can re-order results
to expose otherwise-paginated data.

### Validation — enums and route params

**SEC-028 / SEC-033.** Two patterns:

1. **Query params bound to an enum** must always be validated against the
   enum's `values()` before they reach a `where()` — an unvalidated value
   makes Postgres throw, which is a 500. The `status` filter in
   `Admin\UserController::index` used to do this — fixed under SEC-028.

   **What to do when validation fails depends on the verb:**

   - **Writes (POST / PATCH / DELETE)** → **422**. Swallowing bad input on
     a write loses data.
   - **GET list filters** → **fall back to the default filter**, don't
     error. A stale bookmark, a link pasted in a chat, or a value dropped
     from the enum in a later release should not produce an error page —
     the request is meaningless, not hostile, and nothing is lost by
     ignoring a filter. The fallback must be **visible**: the pill-tabs /
     filter bar renders the filter that was actually applied, so the user
     can see the page ignored their input. A fallback that leaves the UI
     claiming the requested filter is active is the "silently falls
     through" failure this rule exists to prevent.

   Both existing implementations follow the GET rule —
   `Admin\UserController::index` falls back to `UserStatus::Active`,
   `Admin\ManagerController::index` falls back to `null`.
2. **Route params named after a column** must reference a column
   that actually exists. SEC-033 caught
   `Buyer\BuyerSupplierViewController::eligibleProjects` referencing
   non-existent columns, causing a 500 at runtime when a supplier
   visited their own eligible-projects page. Run the query in tinker
   before shipping a new query method.

### Redirect-after-login

**SEC-020.** `redirect()->intended($default)` reads from the session
intended-URL. An attacker who can plant a malicious URL there (e.g.
a buyer impersonator session) can redirect the victim to a different
role's surface. Always validate the intended URL against the
authenticating user's role prefix before honouring it. The one
implementation is the `App\Http\Controllers\Auth\Concerns\RedirectsIntendedByRole`
trait (login, email verification, password confirmation share it) — use it,
don't re-roll the check. Its shape:

```php
// intendedForRole(): pull the intended URL; honour it only inside the
// role's prefix or a role-agnostic path, else go to the fallback.
$intended = $request->session()->pull('url.intended');
if ($intended) {
    $path = parse_url($intended, PHP_URL_PATH) ?: '';
    if (str_starts_with($path, $this->rolePrefix($role)) || $this->isRoleAgnosticPath($path)) {
        return redirect()->to($intended);
    }
}
return redirect()->to($fallback);

private function rolePrefix(UserRole $role): string
{
    return match ($role) {
        UserRole::Admin    => '/admin/',
        UserRole::Buyer    => '/buyer/',
        UserRole::Supplier => '/supplier/',
        UserRole::Manager  => '/manager/',
    };
}
```

Role-agnostic paths: `/profile`, `/pages/`, `/account/roles/` (the last
added 2026-11-13 — the account-level role pages authorise themselves via
`AccountPolicy::addRole`). Multi-role accounts: "own role" widens to the
roles the account **holds** — `heldRoleForIntended()` names the held role
whose prefix contains the URL so the login switches to it first; with
several held roles and a foreign, non-agnostic intended URL, the login
forgets it before the role picker (`docs/multi_role_accounts_spec.md` § 4.3).

### Audit logging for privileged actions

**SEC-004.** Every action that changes another user's state, an
admin's own state, or a privileged setting **must** write an audit
log entry via `activity_log()`. Existing event types:

- `impersonation.start / .end` — admin impersonating another user.
- `company.approved / .rejected / .suspended` — admin gating.
- `project.awarded / .cancelled` — buyer terminal states.
- `offer.submitted / .resubmitted / .withdrawn` — supplier lifecycle.
- `external.offer.received` — token-page submission.

When adding a new privileged action (admin user-edit, admin
data-export, etc.) write the audit log entry **inside the action /
service**, not the controller — so a script-level call from tinker
or a queued job still logs.

**What "inside" means — the call AND the timing (CODE-079).** The
`activity_log()` call is issued from the Action / Service class itself; that
is what keeps a tinker or queued-job caller logged. And it runs **inside the
`DB::transaction` that makes the change** — a privileged change and its audit
row succeed or fail together:

- `activity_log()` inserts through Eloquent on the same connection, so a
  rollback (the Action's own, or a caller's outer transaction) removes the row
  with the change it records — no "phantom" rows, no `afterCommit` needed.
- It does not swallow errors: a failed insert throws, the transaction rolls
  back and the change is undone. Never wrap it in a try/catch inside a
  transaction — on Postgres a failed statement aborts the transaction, and a
  swallowed one resurfaces later as "current transaction is aborted".
- **Not `DB::afterCommit(fn () => activity_log(…))`** for the change itself:
  if that late insert fails, or the process dies between the commit and the
  callback, the award / approval stands with no audit row. `AwardProjectAction`
  (`project.awarded`), `ApproveCompanyAction`
  (`company.*`), `ApplyRecipientPreferencesToUserAction` and
  `Mail\RecordSesEventAction` (`user.notification_preferences_changed`) did
  this until CODE-079 moved them into the transaction.

`DB::afterCommit` (or `->afterCommit()` on a job) stays for what lives outside
the database and must not happen unless the commit did — queueing mail,
dispatching jobs (`NotifyAwardJob`), busting a cache — and for an audit row
that records such an outside effect (`invitation.inviter_notified` is written
with the inviter mail it describes). The self-service preference writes follow
the same rule (CODE-082): `UpdateOwnNotificationPreferencesAction` (the
Notifications page) and `ChangeRecipientPreferencesAction` (the token page and
RFC 8058 one-click — the GDPR `email_preference_changes` row and the account
mirror) write the change and its row in one transaction; the two controllers
only build the new preferences from the request.

### Tokens & external (anonymous) flows

**SEC-012 / SEC-017 / SEC-024.** The `/rfq/invite/{token}` family is
public — the token IS the auth. Rules:

- **The FormRequest::authorize()** validates the token AND all
  preconditions (deadline / NDA / already-submitted). The controller
  body assumes the request got past authorize.
- **State-mutating endpoints are POST**, not GET (SEC-017).
- **Don't return different errors based on token validity** —
  expired token, NDA-required project, already-submitted offer
  should each have distinct HTTP statuses (422 / 403 / 409) so the
  legitimate supplier sees what's wrong, but the bodies stay terse.
- **NDA endpoints are state-gated.** SEC-024: the NDA accept POST
  used to run a heavy DomPDF render in-band on cancelled/awarded
  projects. Always gate state-changing endpoints on the project
  being in an actionable state (`Published` or `BiddingOpen`),
  not just on token validity.

### Production hardening

**SEC-015 / SEC-031.**

- `APP_DEBUG=false` is enforced at boot in production
  (`AppServiceProvider::boot` aborts if it's true). Don't add a
  bypass.
- **`SESSION_SECURE_COOKIE=true`** in production. Trusted proxies
  declared so Laravel knows it's behind TLS termination (SEC-031).
- **Trusted proxies = Cloudflare's ranges only** (SEC-051):
  `App\Http\Middleware\TrustProxies` + `App\Support\CloudflareIps`, plus
  `TRUSTED_PROXIES` (`*` ignored in production); X-Forwarded-For / -Proto
  only, never -Host / -Port. `trustHosts()` = APP_URL's host, and every
  generated URL is pinned to APP_URL (`App\Support\CanonicalUrl`) outside
  local / testing. Never build a mailed link from request headers.
- **Never log secrets.** `request()->all()` in a Log call can dump
  passwords, tokens. Use `request()->except(['password', 'token', '_token'])`.

### Subscription & external service calls

**SEC-026.** Synchronous calls to external services (VIES SOAP for
VAT validation, etc.) inside a web request:

- Are throttled at the LOWEST limit you can justify (5/min/user is
  enough for a normal VAT check).
- Have a timeout configured at the HTTP client level — don't let a
  hung VIES connection take down a PHP-FPM worker.
- Fall back gracefully on failure — VAT-not-verified is a state, not
  an error to bubble up.

If the call doesn't need a synchronous response (notification mails,
matching runs), queue the job. `Mail::to(...)->queue(...)` instead
of `->send(...)` — see CancelProjectAction for the pattern.

### Security review checklist for new endpoints

Before merging a new POST / PATCH / DELETE endpoint, walk through:

- [ ] FormRequest exists and `authorize()` delegates to a Policy.
- [ ] Policy ability is registered in `AppServiceProvider::boot`.
- [ ] If the input affects a privileged column, that column is **not**
      in `$fillable`.
- [ ] Rich-text inputs go through `HtmlSanitizer::clean()` before save.
- [ ] File inputs validate MIME + collection name against a whitelist.
- [ ] If the endpoint is anonymous, it has a `throttle:<limiter>`.
- [ ] If the endpoint sends mail, the queue is used (`->queue()`).
- [ ] If the action changes another user's state, an `activity_log()`
      call captures the change.
- [ ] If the input is a string going into `LIKE` / `ILIKE`, wildcards
      are escaped via `addcslashes($value, '%_\\')`.
- [ ] If the response varies based on existence of a record, it
      doesn't leak (see Information Disclosure above).
- [ ] If a redirect honours session intended-URL, the URL is validated
      against the user's role prefix.
