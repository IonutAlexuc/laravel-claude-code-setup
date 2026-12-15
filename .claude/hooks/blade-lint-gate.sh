#!/bin/bash
# Stop hook — the compiled-view lint gate, once per turn that touched a Blade.
#
# Wired in .claude/settings.json. CLAUDE.md § Testing: `view:cache` is not a
# syntax check — an unclosed component compiles to malformed PHP that only
# fails when the page is opened. This runs the gate of
# .claude/rules/blade-views.md whenever post-edit.sh left a `.blade` marker.
#
# A failure exits 2 (the turn stays open, the output goes to the model) and
# keeps the marker, so the next turn checks again. Docker down = skipped.

input="$(cat)"
session="$(jq -r '.session_id // "nosession"' <<<"$input")"
marker="${TMPDIR:-/tmp}/claude-rfq-hooks/$session.blade"
[ -f "$marker" ] || exit 0
[ "$(jq -r '.stop_hook_active // false' <<<"$input")" = "true" ] && exit 0

cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
docker compose exec -T php-fpm true >/dev/null 2>&1 || exit 0

out="$(docker compose exec -T php-fpm bash -c '
  php artisan view:clear >/dev/null
  php artisan view:cache 2>&1 >/dev/null || { echo "GATE FAIL: view:cache errored"; exit 1; }
  fail=0
  for f in storage/framework/views/*.php; do
    php -l "$f" >/dev/null 2>&1 || { echo "LINT FAIL: $f"; php -l "$f" 2>&1 | head -3; grep -m1 -o "PATH [^ ]*" "$f"; fail=1; }
  done
  php artisan view:clear >/dev/null
  exit $fail
' 2>&1)"
rc=$?

if [ $rc -eq 0 ]; then
  rm -f "$marker"
  exit 0
fi

{
  echo "blade-lint-gate: the compiled views do not lint — fix before ending the turn."
  echo "$out"
} >&2
exit 2
