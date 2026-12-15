---
paths:
  - "resources/views/components/umami/**"
---

Details CLAUDE.md § "UI Conventions" → "Analytics — Umami through `rfqTrack`".

### Analytics — Umami through `rfqTrack`

`<x-umami.script>` (in the head of the public and every role layout) is the only
place the tracker loads. It is **off** for admins and impersonation sessions
(`<meta name="rfq-umami" content="off">`), and its `before-send` hook scrubs
secret URLs before they leave the browser: the token page path, password reset,
email verification / preferences, colleague activation — and keeps
only `utm_*` + a few view params in the query. A new route with a secret in its
path gets a line in that component's `PATHS`.

- Track a page or outcome with an inline `<script>window.rfqTrack && rfqTrack('name', {…});</script>`
  — **never** `umami.track` inside `DOMContentLoaded`: that never fires on a
  Turbo visit (how ~30 events stayed dead until 2026-11-09). A click is fine as
  `data-umami-event="…"`.
- An outcome known only after a redirect (a flashed status) goes in
  `<x-umami.events>`.
- Event names are dotted, `area.thing.verb`. Data never carries personal data
  (no names, emails, ids of people) — project codes and slugs are fine.
