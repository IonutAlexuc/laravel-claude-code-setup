#!/bin/bash
# Stop hook — every audit event_type is in the spec.
#
# Wired in .claude/settings.json and in the implementer's own Stop (worktree).
# CLAUDE.md § Activity log: the admin activity-log UI and the buyer / supplier
# timelines both branch on `event_type`, and docs/audit_log_spec.md is where
# each type's metadata shape is written down. A type that is logged but not
# documented is one nobody knows how to render, filter or keep private.
#
# Reads every `activity_log(<first argument>` under app/ and takes the dotted
# string literals in it (a ternary or a match gives several). A type passed
# as a variable cannot be checked. Each literal must appear in the spec in
# backticks. Whole tree, not just the diff — the list is short.
# Exit 2 = keep working; stderr goes to the model.

input="$(cat)"
[ "$(jq -r '.stop_hook_active // false' <<<"$input")" = "true" ] && exit 0

cwd="$(jq -r '.cwd // ""' <<<"$input")"
cd "${cwd:-.}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
cd "$root" || exit 0

spec="docs/audit_log_spec.md"
[ -f "$spec" ] && [ -d app ] || exit 0

missing=""
while IFS= read -r type; do
  [ -n "$type" ] || continue
  grep -qF "\`$type\`" "$spec" && continue
  where="$(grep -rlF "'$type'" app 2>/dev/null | head -2 | tr '\n' ' ')"
  missing="$missing  - $type  ($where)"$'\n'
done < <(
  grep -rl 'activity_log(' app 2>/dev/null | xargs perl -0777 -ne '
    while (/(?<![\w>\$])activity_log\(\s*([^,]{1,160})/g) {
      my $arg = $1;
      print "$1\n" while $arg =~ /\x27([a-z0-9_]+(?:\.[a-z0-9_]+)+)\x27/g;
    }
  ' 2>/dev/null | sort -u
)

[ -z "$missing" ] && exit 0

{
  echo "audit-event-docs-check: these event types are logged but not documented in $spec:"
  printf '%s' "$missing"
  echo "Add a section for each (who writes it, subject, actor, metadata JSON, who sees it) — the audit-log-event skill has the steps."
} >&2
exit 2
