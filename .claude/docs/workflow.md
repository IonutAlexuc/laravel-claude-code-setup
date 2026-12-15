# Workflows & commit conventions

Part of `CLAUDE.md` § "Workflows & commit conventions" — imported there with `@.claude/docs/workflow.md`, so it
loads in every session and carries the same weight as the file itself.

### Branch naming

```
fix/<TICKET-N>-<short-summary>           # bug fix or refactor for a REVIEW.md ticket
feat/<feature-name>                       # new feature without a ticket number
test/<TICKET-N>-<area>                    # adding tests only
docs/<area>-<change>                      # docs-only changes
```

Examples that landed: `fix/ARCH-006-close`, `fix/CODE-020-critical-flow-tests`,
`docs/CLAUDE-conventions-expand`.

### Commit message format

```
<type>(<TICKET-N | scope>): <short imperative>

<body explaining WHY, not what — the diff says what>

<optional: cross-references to other tickets / commits>
```

Types: `fix`, `feat`, `test`, `perf`, `refactor`, `docs`, `style`,
`chore`, `merge`.

Examples in the recent log:
- `fix(ARCH-006): close supplier offer controller — actions + query + policy`
- `test(CODE-020): cover OfferService + project actions`
- `perf(PERF-007): rewrite MatchingService::getEligibleSuppliers as a single SQL query`
- `docs(CLAUDE.md): security best practices section`

When one commit closes multiple tickets, list both:
`fix(ARCH-005, CODE-002): extract ProjectListController`.

### REVIEW.md updates

When a commit closes a ticket from REVIEW.md:

1. Flip the `- [ ] **Status:** Pending` to
   `- [x] **Status:** Closed — <commit-sha> <commit-subject>`.
2. Add a short "What landed" paragraph noting:
   - Files moved / created.
   - Acceptance criteria verification.
   - Any side fixes the test caught.
3. Update the "Priority quick-list" at the top of REVIEW.md too
   (also flip `[ ]` → `[x]`).

REVIEW.md **is** tracked (added deliberately in `0c213d8`) — commit the tick in
the same commit that closes the finding, so the file stays the canonical truth.
This note previously said the opposite; it described the state before `0c213d8`.

Findings raised after the original 108-item audit closed go under
`# 7. Post-audit findings` at the end of the file, continuing the per-prefix
numbering (`SEC-036`, `CODE-023`, …) rather than reusing a closed section.

### When to spawn a follow-up

Some changes uncover an out-of-scope issue:

- A test discovers a separate bug.
- A refactor would naturally fix something but bloats the diff.
- A migration suggests adding an index but the migration isn't
  the right place.

Open a new REVIEW.md entry (or extend an existing one) with a
clear `Status: Pending` and the rationale. Don't try to swallow
the follow-up into the current commit — diffs that grow past
their original scope become impossible to review.

### `git grep TICKET-N` is the canonical context tool

When in doubt about *why* a piece of code looks the way it does,
search for the ticket number:

```bash
git grep ARCH-006             # all code + comments referencing the ticket
git log --grep ARCH-006       # all commits referencing it
git log --oneline | grep ARCH-006
```

The combination of inline comments + commit prefixes + REVIEW.md
entry is the audit trail. If you're about to ship a change that
won't be grep-findable later, leave a `// TICKET-XXX: …` comment.
