# Claude Skills — RFQ Platform

This directory holds project-scoped skills that Claude Code consumes automatically. Each subdirectory contains one `SKILL.md` with a YAML frontmatter `description` Claude uses to decide when the skill applies, plus the body — a focused playbook for one type of task.

> **Public copy:** only five skills are in this repo — `create-write-endpoint`,
> `add-policy-ability`, `write-feature-test`, `add-data-migration` and
> `rfq-review-conventions`. The others are listed so you can see the full set.

## Active skills

### Creation skills

| Skill | When to invoke |
|---|---|
| `create-write-endpoint` | Adding a POST / PUT / PATCH / DELETE endpoint that mutates state (route → FormRequest → Policy → Action/Service → controller → audit → test) |
| `add-policy-ability` | Adding or changing an authorization rule — Policy ability (ownership vs state-aware), `Gate::policy` / `Gate::define` registration, `before()` rule, Policy tests |
| `add-public-endpoint` | Adding an UNAUTHENTICATED endpoint — token pages, contact form, password reset, public API (rate limiter + token-as-auth + enumeration hygiene) |
| `create-mailable` | Adding a new `\App\Mail\*` class + email template (theme, envelope, `<x-mail::message>`, dispatch-site queueing) |
| `audit-log-event` | Adding a new `event_type` to `activity_log()` — coordinated update across helper call site + spec doc + timeline component |
| `add-status-case` | Adding a new case to OfferStatus / ProjectStatus / etc. — the 7 places that always partially drift |
| `add-model-column` | Adding a new column to an existing model — migration + factory + `$fillable` + `$casts` + validation + view + audit |
| `add-wizard-step` | Adding / splitting / removing a step in the buyer-project or supplier-offer wizard — route regex + step indicator + FormRequest branch + per-step Action + StepResult |
| `add-blade-component` | Creating or editing a Blade component under `resources/views/components/` |
| `add-pill-tabs` | Adding a horizontal tab/filter bar to a list page — projects nav, offers nav, messages inbox (icon + label + count badge pills) |
| `add-jsonb-fk-column` | Adding a JSONB column that holds an array of FK ids — `IntArrayCast` vs `'array'` decision |
| `add-data-migration` | Adding any DB migration — schema, backfill, column change (LookupCache bust + idempotent up()) |
| `write-feature-test` | Writing a feature test under `tests/Feature/` (DatabaseTransactions + factory chains + N+1 guards) |

### Review skills

| Skill | When to invoke |
|---|---|
| `rfq-review-conventions` | Reviewing a branch / PR / commit for RFQ-specific conventions (ARCH/SEC/CODE/PERF ticket compliance) — complements the built-in `code-reviewer` agent |

### How the skills compose

The creation skills and the review skill form a closed loop:

```
write code        → create-* / add-* skills prescribe how
review code       → rfq-review-conventions cites the tickets the
                    creation skills exist to satisfy
fix findings      → review surfaces issues → cited skill says how
                    to remediate
```

A typical flow:
1. User asks for a feature → invoke `create-write-endpoint`
2. After implementation → invoke `rfq-review-conventions` for self-check
3. Findings reference companion skills for fix patterns

## Conventions

- **Project scope only** — every skill here applies to RFQ specifically. Generic Laravel tips belong in `~/.claude/skills/` (personal), not here.
- **No line numbers** — cite files by path and CLAUDE.md by section name; line numbers rot on the next edit.
- **Reference concrete files** — skills cite actual paths (`app/Casts/IntArrayCast.php`, `app/Support/LookupCache.php`) so Claude can verify the pattern in code, not just trust the prose.
- **Document anti-patterns** — what NOT to do is often more useful than what to do. Each skill has an explicit "Anti-patterns" section.
- **Cite commits when introducing a convention** — gives readers (and future Claude sessions) the historical context. E.g. "IntArrayCast was introduced in batch-3 / commit `b914082` to fix the bug from commit `2b040e2`."

## Adding a new skill

1. Create `.claude/skills/<name>/SKILL.md` with frontmatter:
   ```yaml
   ---
   name: <name>
   description: Use this skill when [trigger]. Covers [scope].
   ---
   ```
2. The `description` is **how Claude finds the skill** — phrase it as "Use when …", not "Creates …".
3. Write the body as a playbook: when to use, structure, conventions, anti-patterns, testing.
4. Commit and push — the skill is discoverable to every Claude session that opens this repo.

## Editing an existing skill

When the project introduces a new convention (or retires an old one), update the relevant skill in the same PR. Skills drift if they aren't kept in sync with code reality.

## Validating skills

Use the `anthropic-skills:skill-creator` skill (built into Claude Code) to audit, improve, or eval an existing SKILL.md. It runs benchmarks and surfaces ambiguity.
