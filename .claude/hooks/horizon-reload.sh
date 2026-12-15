#!/bin/bash
# Stop hook — reload the dev Horizon workers after mail / queued code changed.
#
# Wired in .claude/settings.json. Horizon's workers are long-lived and keep
# running the old Mailable / Job / compiled mail view; the symptom is a queued
# mail failing on an "undefined variable" the current code clearly passes
# (found in dev). `horizon:terminate` restarts them with fresh code —
# a container restart does not. Runs whenever post-edit.sh left a `.horizon`
# marker; never blocks the turn. Docker down = skipped, marker kept.

input="$(cat)"
session="$(jq -r '.session_id // "nosession"' <<<"$input")"
marker="${TMPDIR:-/tmp}/claude-rfq-hooks/$session.horizon"
[ -f "$marker" ] || exit 0

cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0

if docker compose exec -T php-fpm bash -c 'php artisan view:clear && php artisan horizon:terminate' >/dev/null 2>&1; then
  rm -f "$marker"
  jq -n '{systemMessage: "horizon-reload: mail / queued code changed — ran view:clear + horizon:terminate in dev."}'
fi

exit 0
