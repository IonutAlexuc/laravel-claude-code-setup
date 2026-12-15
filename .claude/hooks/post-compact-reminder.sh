#!/bin/bash
# SessionStart hook (matcher: compact) — the working rules, again.
#
# Wired in .claude/settings.json. After a context compaction the summary keeps
# the task and loses the manner: on 2026-11-06 the replies drifted to English.
# stdout of a SessionStart hook is added to the model's context.

cat <<'EOF'
Context was just compacted. The working rules still hold:
- Reply to Ionuț in Romanian. Code, UI copy, commit messages and docs stay English.
- Short status after edits; no long recaps.
- Application code (app/, database/, routes/, resources/, tests/) goes to the named agents in .claude/agents — CLAUDE.md § Agents; plan first, wait for approval.
- No browser / DevTools verification unless he asks. No test runs mid-work — only when he asks, through test-runner.
- Docs and .claude/ go straight to dev. Application code reaches dev only through a pull request that Ionuț merges (CLAUDE.md § Agents, "Pull requests"); a polish round is ONE PR at its end. Never push to main, deploy to staging or production unless he says so in this conversation.
- Re-read MEMORY.md entries that match the task before acting on a summary's version of them.
EOF
