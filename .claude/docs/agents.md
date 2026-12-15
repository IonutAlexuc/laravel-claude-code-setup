# Agents, pull requests, hooks

Part of `CLAUDE.md` § "Agents" — imported there with `@.claude/docs/agents.md`, so it
loads in every session and carries the same weight as the file itself.

Fixed roles live in `.claude/agents/` — spawn them by name instead of
briefing a generic agent. The main session is the orchestrator: it writes the
brief, reads the diff and the reports, and opens the pull request. **Ionuț
merges into `dev`** — see "Pull requests" below.

| Agent | Model | Does | Edits |
|---|---|---|---|
| `implementer` | Opus | One ticket or one polish batch end to end (backend + UI + its tests), own branch in a worktree | yes |
| `test-writer` | Opus | Tests from the spec, not from the code — only for a feature with a written spec | `tests/`, factories |
| `reviewer` | Opus | Diff vs `dev`: conventions, ticket codes, correctness, missing tests | no |
| `security-auditor` | Opus | Diff vs `dev`: authz / IDOR, mass assignment, files, throttles, XSS, leaks | no |
| `migration-reviewer` | Opus | Every new migration: safe on production data, locks, register row, manual steps | no |
| `test-runner` | Sonnet | Runs the suite and triages failures (code / test / flaky) | no |
| `copy-reviewer` | Opus | Cold read of public copy: would a stranger understand and act, is every claim true | no |

**Tiers** — pick by the ticket, keep it to one or two agents:

- **Polish** (a batch of small items): `implementer` → the orchestrator reads the diff.
- **Standard** ticket: `implementer` (code + tests) → `reviewer`.
- **Feature with a spec**: `implementer` → `test-writer` → `reviewer`.
- **Sensitive**: `security-auditor` when the diff touches auth, policies,
  routes, files, tokens or a public endpoint; `migration-reviewer` when it
  has a migration — beside or instead of `reviewer`.

A vertical feature goes to ONE implementer; never split a ticket between two.

**Pull requests** — no change under `app/`, `database/`,
`routes/`, `resources/` or `tests/` reaches `dev` without one, and only Ionuț
merges it:

- **Standard ticket, feature, sensitive**: one PR per ticket, from the
  implementer's branch into `dev`, opened once the review rounds are done.
- **Polish round**: ONE PR at the end of the round, never one per item. The
  round gets its own branch off `dev` (`polish/r<NN>`); the orchestrator merges
  each finished item into that branch, the main checkout stays on it so Ionuț
  tests as the items land, and the PR `polish/r<NN>` → `dev` opens when the
  list is done.
- **Direct on `dev`, no PR**: docs, this file, and everything under `.claude/`
  (rules, skills, agents, hooks).

The orchestrator pushes the branch and opens the PR with
`gh pr create --base dev` (the repository's default branch is `main` — never
leave the base to the default). The body lists the tickets or items, what the
reviewers found and what to check by hand. Merge commit, never squash: the
ticket-prefixed commits are the audit trail. After the merge the orchestrator
pulls `dev` and removes the branch and its worktree. `dev` → `main` is
unchanged — Ionuț's, at deploy.

**When a review finds something**: the orchestrator drops the false alarms
and sends the blockers, in one message, to the same implementer; the reviewer
then checks only the fixes. **Two rounds at most** — still open after the
second, it goes to Ionuț with the diff and the disagreement. Nits are fixed
in the same round or noted, never re-reviewed. A product question stops the
agent — it asks, it does not guess. An out-of-scope finding becomes a
`Pending` entry in REVIEW.md, never part of the diff.

**Tests**: agents write tests and commit them unrun. No agent weakens an
existing test to make its code pass — the `reviewer` reads every hunk under
`tests/` and reports a deleted or loosened assertion, a deleted test or a new
skip as a blocker unless the ticket changes that behaviour on purpose. Locally
the suite runs once, through `test-runner`, only when Ionuț asks (end of a polish round) — one
suite at a time. **CI** (`.github/workflows/ci.yml`) runs lint +
the Feature suite on every PR into `dev`. The orchestrator reads its result
before telling Ionuț a PR is ready, and the PR body says it. A red CI is
treated like a red `test-runner` run (`test-runner` may triage the log).
CI only reports: merging stays Ionuț's. Workflow and fixture:
`docs/dev_environment.md` § 5. Wrong code → back to the implementer; wrong test → fixed,
and every changed assertion is shown to Ionuț; flaky → one isolated re-run,
then logged in REVIEW.md and left alone.

**Hard limits** (`.claude/hooks/agent-guard.sh`, a PreToolUse hook in every
agent's frontmatter): no agent deploys, opens a remote shell, pushes, reads
or edits `.env`, edits the prod / staging compose files, runs a destructive
DB command — or runs tests, `test-runner` excepted. Production deploys are
the orchestrator's, and only when Ionuț says so. A new agent gets the same
hook.

**Project hooks** (`.claude/settings.json` — every session, agents included):

| Hook | Event | Does |
|---|---|---|
| `session-guard.sh` | PreToolUse · Bash | denies `migrate:fresh` / `refresh` / `reset`, `db:wipe`, `sed -n`, and a second test run while one is in progress; asks Ionuț before a command that discards work or data (`git reset --hard`, `clean -f`, `checkout -- …`, `restore`, `stash drop`, a force push, `branch -D`, `docker compose down -v`, `docker volume rm`, `dropdb`, `DROP` / `TRUNCATE` through psql or tinker), a production script, an `ssh` / `scp` / `rsync` to the production or staging server, or a push to `main`. The deploy question also says when `public/build` is older than the JS / CSS (stale) or the Blade views (maybe stale) on `origin/main` |
| `ticket-close-reminder.sh` | PostToolUse · Bash | after a `git commit` whose subject names a ticket still `Pending` in REVIEW.md, without REVIEW.md in the commit: tick it and amend, or say the ticket stays open |
| `convention-guard.sh` | PreToolUse · Edit, Write | denies a new `partials/` file (ARCH-022), `use RefreshDatabase` (CODE-020), `Mail::…->send(` outside a Job / command, a native `title=` in a Blade view (UI-004), an inline `validate()` in a controller (ARCH-007), `env()` outside `config/`, `umami.track` — only when the edit ADDS one; and a new migration file whose name is hand-dated |
| `migration-register-check.sh` | Stop — and the `implementer`'s own Stop, in its worktree | a migration added since `origin/main` with no row in `docs/production_migrations.md` keeps the turn open |
| `listener-registration-check.sh` | Stop — and the `implementer`'s own Stop | a class under `app/Listeners` that no provider names keeps the turn open (CODE-063: discovery is off, it would never run) |
| `audit-event-docs-check.sh` | Stop — and the `implementer`'s own Stop | an `activity_log('x.y', …)` type that `docs/audit_log_spec.md` does not name in backticks keeps the turn open (a type passed as a variable is not checked) |
| `factory-sync-check.sh` | Stop — and the `implementer`'s own Stop | a WARNING, once per session: a migration added since `origin/main` drops or renames (in `up()`) a column the table's factory still names |
| `session-start-state.sh` | SessionStart · startup | tells the session how far `dev` is ahead of `main`, what is unpushed or uncommitted, and which worktrees / unmerged branches are left over |
| `post-edit.sh` | PostToolUse · Edit, Write | `php -l` on the edited PHP file (host PHP); a syntax check on an edited JS file (`node --check` as an ES module) or CSS file (`postcss.parse` — no Tailwind, so a bad `@apply` still waits for vite build; inline JS in Blade is not covered); on a migration, no `throw` in `down()`, no factory, no Eloquent `create()`, no `now()` default; leaves a marker for the two Stop hooks below — main checkout only, never an agent's worktree |
| `blade-lint-gate.sh` | Stop | the compiled-view lint gate, once per turn that touched a Blade (~11 s); a failure keeps the turn open |
| `horizon-reload.sh` | Stop | `view:clear` + `horizon:terminate` in dev after an edit under `app/{Mail,Jobs,Notifications,Listeners}` or a mail view — code those classes merely call (a Service) still needs it by hand |
| `post-compact-reminder.sh` | SessionStart · compact | re-states the working rules (Romanian replies, agents, no deploy) after a compaction |

A hook enforces a rule already written in this file — the rule goes here
first. A hook that blocks is not worked around: fix the cause or ask.
