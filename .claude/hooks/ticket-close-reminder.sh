#!/bin/bash
# After a `git commit` — the REVIEW.md tick travels with the fix.
#
# Wired as a PostToolUse hook (Bash) in .claude/settings.json. CLAUDE.md
# § Workflows: a commit that closes a REVIEW.md ticket flips its status in
# the SAME commit, so the file stays the canonical truth.
#
# Fires when the commit just made names a ticket (ARCH / SEC / CODE / PERF /
# OPS / UI -N) in its subject, that ticket's entry in REVIEW.md still reads
# `- [ ] **Status:** Pending`, and the commit did not touch REVIEW.md. A
# commit that did touch it is trusted (a partial fix may leave it Pending);
# a ticket with no entry, or already closed, is ignored.
# Exit 2 = stderr goes to the model.

input="$(cat)"
cmd="$(jq -r '.tool_input.command // ""' <<<"$input")"
grep -Eq 'git[^|;&]*[[:space:]]commit([[:space:]]|$)' <<<"$cmd" || exit 0

cwd="$(jq -r '.cwd // ""' <<<"$input")"
cd "${cwd:-.}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
cd "$root" || exit 0
[ -f REVIEW.md ] || exit 0

# Only a commit made by this very call — not an older HEAD after a failed commit.
age=$(( $(date +%s) - $(git log -1 --format=%ct 2>/dev/null || echo 0) ))
[ "$age" -le 120 ] || exit 0

subject="$(git log -1 --format=%s)"
tickets="$(grep -oE '\b(ARCH|SEC|CODE|PERF|OPS|UI)-[0-9]+\b' <<<"$subject" | sort -u)"
[ -n "$tickets" ] || exit 0
git diff-tree --no-commit-id --name-only -r HEAD | grep -qx 'REVIEW.md' && exit 0

pending=""
for t in $tickets; do
  status="$(awk -v t="$t" '
    !found && $0 ~ ("^#+ +" t "([^0-9]|$)") { found = 1; next }
    found && /^#+ / { exit }
    found && /\*\*Status:\*\*/ { print; exit }
  ' REVIEW.md)"
  grep -q '^- \[ \]' <<<"$status" && pending="$pending $t"
done

[ -z "$pending" ] && exit 0

{
  echo "ticket-close-reminder: commit \"$subject\" did not touch REVIEW.md, and these tickets still read Pending there:$pending"
  echo "If the commit closes them: flip the status to \`- [x] **Status:** Closed — <sha> <subject>\`, add the \"What landed\" paragraph (and the quick-list tick if listed), then amend it into this commit — before pushing. If it only works towards the ticket, leave it and say so."
} >&2
exit 2
