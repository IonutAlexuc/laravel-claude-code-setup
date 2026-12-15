---
paths:
  - "resources/views/help/**"
  - "resources/views/components/help/**"
  - "config/help.php"
  - "app/Http/Controllers/HelpController.php"
  - "tests/Feature/Help/**"
---

Details CLAUDE.md § "UI Conventions" → "In-app help — the panel, never a modal".

### In-app help — the panel, never a modal

**UI-005**: How-to text lives in the help panel and nowhere else
(`docs/help_panel_spec.md`, text in `docs/help_content.md`). One section = one
partial under `resources/views/help/{buyer,supplier,manager,shared}/`, listed in
`config/help.php` with the pages it is the context for (a route, a route + wizard
`step`, or a route + My Company `tab`). The panel (`<x-help.panel>`, mounted once
per layout outside the `<aside>`) opens on the current page's section. The page
carries only the shell: the text comes from `help.show` on first open, so help
words never count as page text (keep it that way — tests `assertDontSee` page
copy).

- New page that needs help → write the partial (plain `<p>` / `<h4>` / `<ul>`;
  the panel styles it with prose; at most 3 bullets per block), add the entry
  and its key to `order`. `tests/Feature/Help/HelpPanelTest.php` checks partial,
  routes and title.
- A button that should open help on a section: `$store.help.show('key')`
  (`<x-wizard.step-help>` is the example). No help modal, no inline help block —
  rule 13 of `BladeSourceConventionsTest` fails on a `step-*-help` modal.
- Changing what a page does? Update its section in the same commit.
