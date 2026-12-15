---
paths:
  - "app/Mail/**"
  - "app/Notifications/**"
  - "app/Listeners/**"
  - "app/Jobs/{Notify,Send}*.php"
  - "app/Console/Commands/{Notify,Send}*.php"
  - "app/Support/MailReroute.php"
  - "config/mail.php"
  - "routes/console.php"
  - "resources/views/emails/**"
  - "resources/views/vendor/mail/**"
  - "resources/views/components/mail/**"
---

Details CLAUDE.md § "Email & queues" and § "Email notifications — design & style".

## Email & queues

The repo has ~25 Mailable classes wired through a published mail
theme system. The rules below cover the dispatch + queueing side;
see "Email notifications — design & style" next for the
copy / layout side.

### `Mail::to(...)->queue(...)` — always

Use `->queue()`, never `->send()`. SMTP handshakes are
network-bound and can pin a PHP-FPM worker for 5–10 seconds — the
queue worker absorbs that latency instead. The repo's queue
infrastructure (Horizon + queue-rfq container) is already provisioned.

```php
Mail::to($buyerUser->email)
    ->queue(new NotifyBuyerOfferReceived($buyerUser, $offer, $project, $isRevision));
```

Exceptions (where sync `->send()` is acceptable):
- Test code (`Mail::fake()` short-circuits anyway).
- A retry path that must not lose mail if the queue is down
  (rare — almost always queue).

### Fan-out pattern

Multi-recipient notifications (AwardProjectAction notifies the winner's
seller + each loser's seller; BuyerBroadcast notifies every bidder):

```php
$loserOffers->loadMissing(['supplierProfile.user', 'submittedBy']);   // eager-load OUTSIDE the loop
foreach ($loserOffers as $loserOffer) {
    foreach ($loserOffer->supplierRecipients() as $loserUser) {
        Mail::to($loserUser->notificationEmail())
            ->queue(new AwardLoserMail($loserUser, $loserOffer, $project, $actor));
    }
}
```

**The buyer side is never a fan-out (r20-58, Ionuț 2026-11-02).** The RFQ's
creator owns it — `Project::buyerContact()` (the creator; the company's
primary buyer only when the RFQ has no creator on record, no other fallback).
Every buyer-side mail of an RFQ (offer received / revised / withdrawn,
messages, NDA signed, documents, milestones, award confirmation, decision
reminders) goes to that one person, and every supplier-facing mail, page and
the signed NDA names them. Never `buyerCompany->primaryBuyerUser` or
`activeBuyerUsers` for an RFQ's buyer person. Colleagues see the RFQ in the app.
Pass the recipient User into the Mailable so the greeting and the
unsubscribe / manage token are theirs (58.1: a copy carrying another user's
token let the clicker opt THAT user out).

Rules:
- Eager-load users **before** the loop (else N+1 hits at the worst
  possible moment — fan-out time).
- One `Mail::to(...)` per recipient. Don't put 10 emails into one
  `to([...])` list — every recipient sees every other in `To:`.
- Per-user personalisation: pass the User into the constructor so
  the template can say "Hi {{ $user->first_name }}".

### Recipient role filtering

When fanning out, filter the audience before queueing — not in the
template. CancelProjectAction is the canonical example: only
the **owner** (seller, `Offer::supplierContact()`) of each **submitted /
under-revision offer** at an **Approved** supplier company gets the
cancellation mail — never every colleague of the company (35b09c7). Filtering happens
in the action, not the Mailable.

### `config('mail.*')` addresses

| Constant                    | Where                                  |
|-----------------------------|----------------------------------------|
| `config('mail.from.address')` | `From:` header on every outbound mail |
| `config('mail.support_address')` | `Reply-To:` header — user replies land here |
| `config('mail.admin_address')` | Admin-internal mails (contact form, registration alerts) |

Read these from `config()`, **never** `env()` — `env()` bypasses
the config cache (production runs `php artisan config:cache` so
`env()` calls return null).

### Mailable class layout

Every Mail class follows this skeleton:

```php
class NotifyBuyerOfferReceived extends Mailable
{
    use Queueable, SerializesModels, RepliesToSupport;

    public function __construct(
        public readonly User    $buyer,            // recipient
        public readonly Offer   $offer,            // primary subject
        public readonly Project $project,          // context
        public readonly bool    $isRevision = false,
        public readonly ?string $supplierMessage = null,
    ) {
        // Theme picks per-recipient palette (buyer = green,
        // supplier = purple, manager = indigo, default = orange). MUST be set in the
        // constructor — the parent Mailable reads $this->theme during
        // render.
        $this->theme = 'buyer';
    }

    public function envelope(): Envelope
    {
        return new Envelope(
            replyTo: $this->supportReplyTo(),   // ARCH-063: use App\Mail\Concerns\RepliesToSupport
            subject: $this->project->project_code . ' — New offer received',
        );
    }

    public function build(): static
    {
        // Resolve all derived data here (computed strings, formatted
        // money, eager loads, route URLs) so the Blade template stays
        // declarative.
        $project = $this->project->loadMissing(['buyerCompany']);
        // ARCH-054: never rebuild "Parent › Leaf" inline — one helper, off
        // Category::walkUp() (LookupCache, no query). pathLabel($id, null)
        // gives the full path; Category::path($id) the names as an array.
        $catLbl  = \App\Models\Category::pathLabel($project->category_id);

        return $this->markdown('emails.buyer.offer-received', compact(
            'project', 'catLbl', /* … */
        ));
    }
}
```

**Constructor → public readonly properties → automatically passed
to the template.** Don't `with([...])` extra data in `build()` —
add it as a constructor parameter so the queue serialisation
(via `SerializesModels`) handles it.

### Queue + retry semantics

- Every Mailable uses `Queueable` + `SerializesModels`. Models in
  the constructor are serialised by ID, re-fetched on dispatch.
- If a model is **deleted** between queue + dispatch, the job fails
  with `ModelNotFoundException` and lands in `failed_jobs`. Fine
  default — the buyer doesn't get a mail for a thread that no
  longer exists.
- For data that's expensive to compute (audit-log digests, weekly
  message rollups), do the computation in the constructor and pass
  the result as a readonly property — not in `build()`, which runs
  on every retry.
- A Horizon worker keeps its SMTP connection open across jobs, and the mail
  provider drops it after ~10 s idle (`451 4.4.2`), so
  `mail.mailers.smtp.ping_threshold` (5 s, read natively by Symfony's
  `EsmtpTransportFactory`) NOOP-checks and reconnects an idle connection
  before sending — change it, then `horizon:terminate`. A mail a user is
  waiting on (`TwoFactorCodeMail`) sets `$tries = 3` + `$backoff = [2, 10, 30]`
  so a transient failure costs seconds; others keep the supervisor default.

### When to queue a Job instead of a Mail

`Mail::queue` covers ~90% of cases. Use a custom `Job` when:

- The work isn't email (matching run, NDA PDF generation,
  company-deletion fan-out).
- One trigger has to fan-out into many mails AND additional work
  (e.g. `DeleteCompanyDataJob` — PERF-009 — deletes related rows
  in chunks and notifies admins).
- You need to chunk over a relation (`->chunkById(500, …)`) inside
  the dispatched unit.

Jobs go in `app/Jobs/`. Same `Queueable + SerializesModels` pattern,
single `handle()` method.

### The scheduler — nothing runs it by default

`routes/console.php` registers four daily commands: `offers:expire`,
`projects:notify-decision`, `invitations:expire`, `plans:notify-expiry`.
Registering them is not running them. Production needs the crontab entry the
spec documents; **dev needs a container, and the repo does not ship one**
(`docker-compose.override.yml` is gitignored). It fails silently — no error,
no log line; projects sit on `Published` past their decision date because only
`offers:expire` flips them (found in dev), and demo data drifts out of the
state you built it in. Container snippet and the story:
[`docs/dev_environment.md`](../../docs/dev_environment.md) § 3. To catch up a
database that has been running without one:
`docker compose exec -T php-fpm php artisan offers:expire`.

`offers:expire` also moves projects past `offer_deadline` but not yet past
`decision_date` to `BiddingClosed`, which deliberately still shows under the
buyer's **Published** tab — that is the decision window, not a terminal state.
A project sitting there is not a bug.

### Rerouting on local/staging

**SEC-049**: a non-production box wired to a real mailer must
never mail a real user. Set `MAIL_REROUTE_TO=qa@…[,other@…]` there and every
outgoing message goes to those inboxes only (Cc/Bcc dropped, subject suffixed
` · to original@recipient`, originals in `X-Original-*` headers). Production
ignores the setting and logs a warning — **prod must NOT set
`MAIL_REROUTE_TO`**. Dusk keeps it empty (its journeys assert on real
recipients). Exception: `MAIL_REROUTE_ALLOW_IN_PRODUCTION_UNTIL` honours the reroute in
production until that date only (a time-boxed escape hatch for launch week).

It is a `MessageSending` listener (`App\Support\MailReroute`), **not**
`Mail::alwaysTo()`, registered **before** `EnforceEmailPreferences`; the gate
reads the original recipient via `MailReroute::originalTo()`, so an opted-out
or disabled user is still dropped on staging. Event discovery is **off**
(`withEvents(discover: false)`, CODE-063): a new class in `app/Listeners` must
be registered in `AppServiceProvider::boot()` — `EventRegistrationTest` fails
until it is. An invalid address cancels every send (fail closed).
`Mail::fake()` bypasses the whole thing — `tests/Feature/Mails/MailRerouteTest.php`
uses the `array` transport. Why each piece is shaped this way (the subject
suffix vs mail-client threading; why not `alwaysTo`; the time-box
details): [`docs/dev_environment.md`](../../docs/dev_environment.md) § 4.

---

## Email notifications — design & style

The **full reference manual** for the look-and-feel of every Mailable
template lives at **[`docs/email_design.md`](../../docs/email_design.md)** —
read it before editing any `resources/views/emails/*.blade.php`. This
section keeps only the high-level rules that every contributor should
know without opening the full doc.

For the procedural side (constructor shape, envelope, dispatch-site
queueing), see the [`create-mailable`](../skills/create-mailable/SKILL.md) skill.

### The five rules that prevent drift

1. **Four themes**, picked in the Mailable's constructor:
   `$this->theme = 'buyer' | 'supplier' | 'manager' | 'default'`. Set in the
   **constructor**, not `build()` — parent reads it before render.
2. **Wrap the body in `<x-mail::message>`.** Open with
   `<x-mail.greeting :name="$user->first_name" />` (`<p>Hi {name},</p>`) —
   never "Hello" / "Dear", never a bare `Hi {{ … }},` line (SEC-047: a
   markdown line turns a typed `[x](url)` into a live link). A `<p>` block
   ends at a blank line (SEC-052): single-line request fields carry
   `new \App\Rules\SingleLine`, and HTML you build in PHP for `{!! !!}`
   passes user text through `mail_single_line()` before `e()`.
3. **Project identification** is always a two-line stack:
   `<x-mail.project-stack :project="$project" />` — code over title in one
   block `<p>` (the title is buyer-typed; rule 24 of `BladeSourceConventionsTest`).
4. **CTA button** uses `<x-mail::button>` with a verb + arrow:
   `View Offer →`, `Review Award →`. Theme colour is automatic.
5. **Signature span is fixed orange `#F97316`** regardless of theme —
   it's the brand mark, not the theme mark. Don't override per email.

### Subject format

`{project_code} — {verb / outcome}: {title?}`. Always lead with
the project code (em-dash, not hyphen). Non-project notifications
start with `RFQ inTradeFairs — …`. No emoji prefix; B2B product.

### Dispatch

`Mail::to($recipient)->queue(new …Mail(…))`, never `->send(...)`; eager-load
the recipient relation **before** the fan-out loop — see "`Mail::to(...)->queue(...)`
— always" and "Fan-out pattern" above.

### When in doubt

Copy `buyer/offer-received.blade.php` (buyer), `supplier/project-matched.blade.php`
(supplier), or `award/winner.blade.php` (award) — three canonical
examples. Don't invent a new layout for a new notification.

For everything else — structured-data tables, quoted counterparty
messages, italic/bold conventions, inline link colours, testing via
mailpit, the full "adding a new notification" checklist — see
[`docs/email_design.md`](../../docs/email_design.md).
