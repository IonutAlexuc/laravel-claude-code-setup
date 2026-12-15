#!/bin/bash
# SessionStart hook (matcher: startup) — where the repository stands.
#
# Wired in .claude/settings.json. stdout of a SessionStart hook is added to
# the model's context, so a new session starts knowing what is not deployed,
# not pushed, not committed and left behind — instead of finding out halfway.
# Reads local refs only (no fetch): "origin/…" is as of the last fetch / push.
#
# Also sweeps the Stop-hook markers of sessions that ended long ago.

find "${TMPDIR:-/tmp}/claude-rfq-hooks" -type f -mtime +7 -delete 2>/dev/null

cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

count() { git rev-list --count "$1" 2>/dev/null || echo 0; }
has() { git rev-parse --verify --quiet "$1" >/dev/null; }

branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
echo "Repository state at session start (local refs, no fetch):"
echo "- On branch $branch."

if has origin/main && has origin/dev; then
  ahead="$(count origin/main..origin/dev)"
  if [ "$ahead" -gt 0 ]; then
    migrations="$(git diff --name-only --diff-filter=A origin/main...origin/dev -- database/migrations 2>/dev/null | grep -c .)"
    line="- dev is $ahead commit(s) ahead of main (not deployed)"
    [ "$migrations" -gt 0 ] && line="$line, including $migrations new migration(s)"
    echo "$line."
  else
    echo "- dev and main are level: nothing waiting to be deployed."
  fi
fi

if has "origin/$branch"; then
  unpushed="$(count "origin/$branch..HEAD")"
  [ "$unpushed" -gt 0 ] && echo "- $unpushed local commit(s) on $branch are not pushed."
fi

dirty="$(git status --porcelain 2>/dev/null | grep -c .)"
if [ "$dirty" -gt 0 ]; then
  echo "- $dirty uncommitted file(s) in the working tree — they may be Ionuț's own edits; do not discard or commit them unasked:"
  git status --porcelain 2>/dev/null | head -8 | while IFS= read -r l; do echo "    $l"; done
  [ "$dirty" -gt 8 ] && echo "    … and $((dirty - 8)) more"
fi

worktrees="$(git worktree list --porcelain 2>/dev/null | grep -c '^worktree ')"
if [ "$worktrees" -gt 1 ]; then
  echo "- $((worktrees - 1)) extra worktree(s) left from earlier agent runs:"
  git worktree list 2>/dev/null | tail -n +2 | head -5 | while IFS= read -r l; do echo "    $l"; done
fi

unmerged="$(git branch --no-merged dev --format='%(refname:short)' 2>/dev/null | grep -vE '^(main|dev)$' | head -6 | tr '\n' ' ')"
[ -n "$unmerged" ] && echo "- Local branches not merged into dev: $unmerged"

exit 0
