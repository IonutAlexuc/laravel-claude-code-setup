# How I build a production app with Claude Code

This repo shows the Claude Code setup I use every day on **RFQ inTradeFairs**,
a B2B procurement platform. I am the only developer. The app has been live
since November 2026.

The files here are real. They are copied from the private repo, with server
details and internal notes removed, and some of them cut down to samples.
The app code stays private. A small slice of it is in [`examples/`](examples/),
so you can see the rules being followed in real code.

**The app:** Laravel 13, PHP 8.3, PostgreSQL 16, Redis, Horizon. Blade,
Alpine.js, Turbo and Tailwind on the front end. Docker in dev and in
production.

**The size:** about 4,600 commits since April 2026, about 4,400 Feature tests
plus 90 browser (Dusk) tests, and 330 audit tickets tracked by code (316
closed). Counted from the repo on 15 December 2026.

---

## The idea in one paragraph

A model forgets rules. So I write each rule once, explain it once, teach it
with a skill, and enforce the important ones with a hook. Agents do the work
in separate roles. Every change reaches the main branch as a pull request,
with CI on it, and I merge it myself.

![Claude Code multi-agent setup: orchestrator, subagents, hooks and CI](docs/diagrams/agents-orchestration.png)

The diagram source is [`docs/diagrams/agents-orchestration.mmd`](docs/diagrams/agents-orchestration.mmd)
(Mermaid). The SVG version is next to it.

---

## The layers

Each layer answers a different question.

| Layer | Where | Answers | Can it block? |
|---|---|---|---|
| Rulebook | [`CLAUDE.md`](CLAUDE.md) | What are the rules of this project? | No |
| Path-scoped rules | [`.claude/rules/`](.claude/rules/) | What is the detail of a rule, for the file I am touching? | No |
| Skills | [`.claude/skills/`](.claude/skills/) | What steps do I follow for this kind of task? | No |
| Agents | [`.claude/agents/`](.claude/agents/) | Who does this piece of work, with which tools? | Only by their tool list |
| Hooks | [`.claude/hooks/`](.claude/hooks/) + [`settings.json`](.claude/settings.json) | What must never happen? | **Yes** |
| PR + CI | [`.github/workflows/ci.yml`](.github/workflows/ci.yml) | Does the change build and pass the tests? | It reports. I merge. |

### 1. The rulebook — `CLAUDE.md`

Claude Code loads this file in every session. It is the law of the project:
the design rules, the reason behind each one, and a ticket code
(`ARCH-NN`, `SEC-NN`, `CODE-NN`, `PERF-NN`, `UI-NNN`).

Most rules are one to three lines. For example:

```markdown
### Money — `decimal:4` always

**CODE-001 / CODE-012**: Eloquent casts for money columns use
`decimal:4`, never `float`. IEEE-754 binary floats silently break
the DB's decimal precision, leaking rounding errors into totals,
awarded values and audit-log entries.
```

The ticket code is the link to everything else. `git grep CODE-001` shows the
code, the comments and the commits for that rule. The same code is in the
commit message (`fix(CODE-001): …`) and in the audit file, `REVIEW.md`.

Three long sections live in [`.claude/docs/`](.claude/docs/) and are imported
into `CLAUDE.md`: the domain glossary, the commit conventions and the agents.

The `CLAUDE.md` here is a **sample**. The real file is about 900 lines. This
copy keeps every section, with one to four of its rules word for word, and
says how many were cut. The glossary is shortened the same way.

### 2. Path-scoped rules — `.claude/rules/`

Each file holds the detail of one `CLAUDE.md` section: examples, tables, the
longer "why". Its frontmatter has a `paths:` list. Claude Code loads the file
only when the model reads or edits a matching file.

```yaml
---
paths:
  - "app/Http/Controllers/**"
  - "app/Http/Requests/**"
  - "app/Policies/**"
  - "routes/web/**"
---
```

So an agent that edits a controller gets the security rules. An agent that
edits an email template gets the mail rules. The context stays small and
relevant.

There are 10 rule files: security, migrations, routing, mail and queues,
performance, Blade views, testing, UI, the in-app help panel and analytics.

### 3. Skills — `.claude/skills/`

A rule says what good code looks like. A skill is the recipe to get there.
Each skill is a folder with a `SKILL.md`. Its description tells the model when
to use it. Its body gives the steps in order, and a list of mistakes we
already made, as anti-patterns.

The full set has 15 skills. Five are here:

- [`create-write-endpoint`](.claude/skills/create-write-endpoint/SKILL.md) —
  a new POST / PUT / PATCH / DELETE: route → FormRequest → Policy →
  Action or Service → thin controller → audit log → test.
- [`add-policy-ability`](.claude/skills/add-policy-ability/SKILL.md) —
  a new authorization rule, and its tests.
- [`write-feature-test`](.claude/skills/write-feature-test/SKILL.md) —
  how a test is set up in this project.
- [`add-data-migration`](.claude/skills/add-data-migration/SKILL.md) —
  any migration: naming, idempotency, `down()`, cache busting.
- [`rfq-review-conventions`](.claude/skills/rfq-review-conventions/SKILL.md) —
  the review checklist, by ticket code.

### 4. Agents — `.claude/agents/`

An agent is a subagent with a fixed role. Its frontmatter sets the model, the
tools it may use, the skills it loads and its own hooks. The body is the
standing brief for that role.

| Agent | Model | Does | Edits? |
|---|---|---|---|
| [`implementer`](.claude/agents/implementer.md) | Opus | One ticket end to end (backend, UI, tests), on its own branch, in a git worktree | yes |
| [`test-writer`](.claude/agents/test-writer.md) | Opus | Tests from the spec, not from the code, so a misread requirement shows up red | tests only |
| [`reviewer`](.claude/agents/reviewer.md) | Opus | Reviews the diff: project rules, correctness, missing tests | no |
| [`security-auditor`](.claude/agents/security-auditor.md) | Opus | Authorization, IDOR, mass assignment, file access, rate limits, XSS, data leaks | no |
| [`migration-reviewer`](.claude/agents/migration-reviewer.md) | Opus | Every new migration: safe on production data, locks, rollback, manual steps | no |
| [`test-runner`](.claude/agents/test-runner.md) | Sonnet | Runs the suite when I ask, and sorts each failure: code bug, test bug or flaky | no |
| [`copy-reviewer`](.claude/agents/copy-reviewer.md) | Opus | A cold read of a public page: would a stranger understand it, is every claim true | no |

Above them is the **orchestrator**: the main session I talk to, on the most
capable model. It does not write application code. It plans, writes the brief
for each agent, picks one or two agents by risk, reads their diffs and
reports, drops false alarms and opens the pull request. The volume work runs
on cheaper models in isolated worktrees.

The reviewer cannot edit and must name a line for every finding. It is not
the agent that wrote the code, so it does not grade its own homework.

### 5. Hooks — `.claude/hooks/`

A hook is a shell script that Claude Code runs on an event: before a tool,
after a tool, at the end of a turn, or at session start. It reads the planned
action as JSON and can allow it, refuse it, or ask me. A hook does not depend
on the model remembering the rule.

The ones that matter most:

| Hook | When | What it does |
|---|---|---|
| [`agent-guard.sh`](.claude/hooks/agent-guard.sh) | before any tool of an agent | Agents never deploy, push, open a remote shell, read `.env`, wipe a database or run tests (except `test-runner`) |
| [`session-guard.sh`](.claude/hooks/session-guard.sh) | before any shell command | Refuses what is never right (wiping the test database). **Asks me** before what is sometimes right but cannot be undone: `reset --hard`, a force push, a production script, a push to `main` |
| [`convention-guard.sh`](.claude/hooks/convention-guard.sh) | before any edit | Refuses an edit that *adds* a forbidden pattern: inline `validate()` in a controller, `RefreshDatabase` in a test, `Mail::send` in a request, `env()` outside `config/`, a hand-dated migration |
| [`post-edit.sh`](.claude/hooks/post-edit.sh) | after any edit | `php -l` on PHP, a syntax check on JS and CSS, the migration rules |
| Stop gates | end of a turn | The turn cannot end while a Blade view fails to compile, a migration is missing from the production register, a listener is not registered, or an audit event is not documented |

When a hook refuses, the message names the rule, the ticket code and the fix.
For example:

```
convention-guard: CODE-020 — never RefreshDatabase (migrate:fresh from empty
fails). Use DatabaseTransactions.
```

So the agent corrects itself on the next step. The agent guard also says
*"Do not work around it — stop and say so in your report"*. Without that line,
a blocked agent tends to try another way to reach the same result.

All hooks are wired in [`settings.json`](.claude/settings.json), except
`agent-guard.sh` and the implementer's own Stop hooks, which sit in each
agent's frontmatter.

### 6. Pull request + CI

No change to app code, database, routes, views or tests reaches `dev` without
a pull request. Only I merge. Merge commit, never squash: the commits with a
ticket prefix are the audit trail.

[CI](.github/workflows/ci.yml) runs on every pull request into `dev`:

- **Lint:** `php -l`, `composer validate`, every Blade view compiled and
  linted, the front-end build.
- **Feature tests:** real Postgres and Redis, the pull request's new
  migrations applied on top of a schema fixture, the whole suite in parallel.

CI only reports. The orchestrator reads the result before it tells me a pull
request is ready.

---

## One rule through every layer

The rule "tests never use `RefreshDatabase`" (CODE-020: `migrate:fresh` on an
empty database fails, because one migration needs seeded rows):

| Layer | What it does with the rule |
|---|---|
| `CLAUDE.md` | States it: "**Never `RefreshDatabase`.**" |
| `rules/testing.md` | Explains why, and how the test database is built instead |
| skill `write-feature-test` | Puts `DatabaseTransactions` in the test skeleton |
| agent `test-writer` | Has that skill preloaded |
| hook `convention-guard.sh` | Refuses any edit that adds `use RefreshDatabase` |
| CI | Restores a schema fixture instead of migrating from empty |

---

## My workflow

1. **The need** comes from talks with users. I plan the feature with an agent,
   in a few rounds, and write a spec under `docs/` for anything large.
2. **The brief.** The orchestrator writes a short, self-contained brief and
   starts the right agent.
3. **The work.** The `implementer` works on its own branch, in its own git
   worktree, with the hooks on. It writes the tests and commits them unrun.
4. **The review.** A different agent reviews the diff: `reviewer`, plus
   `security-auditor` or `migration-reviewer` when the change needs it. Two
   rounds at most. If they still disagree, it comes to me.
5. **The pull request** goes into `dev`, with what the reviewers found, the CI
   result and what to check by hand.
6. **I read it, test it in the app and merge it.**
7. **Deploy** to production only when I say so. Agents never deploy.

Small fixes from my own walks through the app go in batches: one branch per
round, one pull request at the end.

---

## The code sample — `examples/`

One full slice: **a buyer rejects a supplier's offer.** It shows the pipeline
from `CLAUDE.md` § Architecture.

| File | Role |
|---|---|
| [`routes/web/buyer.php`](examples/routes/web/buyer.php) | One area route file: middleware → prefix → name → group, throttles with a `SEC-` comment |
| [`RejectOfferRequest.php`](examples/app/Http/Requests/Buyer/Offer/RejectOfferRequest.php) | FormRequest: `authorize()` delegates to the Policy, `rules()` validates |
| [`OfferPolicy.php`](examples/app/Policies/OfferPolicy.php) | A sample of five abilities: pure ownership (`ownedBy`) and state-aware (`update`, `withdraw`, `reject`, `award`) |
| [`OfferController.php`](examples/app/Http/Controllers/Buyer/OfferController.php) | Thin controller (two of its actions): calls the Action, maps the result to a redirect |
| [`RejectOfferAction.php`](examples/app/Actions/RejectOfferAction.php) | One transaction: status flip, message, audit log. Mail is queued after the commit |
| [`OfferPolicyRejectTest.php`](examples/tests/Feature/Policies/OfferPolicyRejectTest.php) | The refusals: another company, an inactive offer, a closed RFQ, a supplier. 403, nothing written, no mail |
| [`RejectOfferActionTest.php`](examples/tests/Feature/Actions/RejectOfferActionTest.php) | The side effects of the Action |

These files do not run on their own. They need the rest of the app.

---

## Using this setup in your own project

You can copy the structure. You cannot copy the files as they are: the rules,
hooks and agents are written for this Laravel app, its folders and its Docker
setup. If you open this repo in Claude Code, the hooks in `settings.json` will
run, and most of them will simply find nothing to check.

A good starting point is the shape:

1. A short `CLAUDE.md`: each rule in a few lines, with its reason and a code.
2. The detail in `.claude/rules/`, scoped with `paths:`.
3. A skill for each task you repeat.
4. Agents with narrow tools: one that writes, others that only read.
5. Hooks for the rules that must never break, with messages that name the fix.
6. Pull requests with CI, and a human who merges.

---

Ionuț Alexuc · solo developer and CTO, RFQ inTradeFairs
