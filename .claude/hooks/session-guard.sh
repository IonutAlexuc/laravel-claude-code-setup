#!/bin/bash
# Guard for every Bash call in the project — main session and subagents.
#
# Wired as a PreToolUse hook in .claude/settings.json. The subagents carry the
# stricter agent-guard.sh on top (it denies what this one only asks about).
#
#   deny (exit 2)  destructive artisan DB commands, `sed -n`, a second test
#                  run while one is in progress
#   ask            git commands that discard work or rewrite a remote, docker /
#                  SQL commands that delete a database, production scripts (a deploy also reports stale built assets),
#                  ssh / scp / rsync to the production or staging server,
#                  a push to main — Ionuț confirms each one
#
# Heredoc bodies and `-m "…"` messages are scrubbed first, so a commit message
# that names one of these commands does not trip the guard.

input="$(cat)"
[ "$(jq -r '.tool_name // ""' <<<"$input")" = "Bash" ] || exit 0

cmd="$(jq -r '.tool_input.command // ""' <<<"$input")"
cwd="$(jq -r '.cwd // ""' <<<"$input")"

scrubbed="$(perl -0777 -pe '
  s/<<-?\s*([\x27"]?)(\w+)\1.*?\n\s*\2\b//sg;
  s/\s-m\s+"(?:[^"\\]|\\.)*"//sg;
  s/\s-m\s+\x27[^\x27]*\x27//sg;
' <<<"$cmd")"

deny() {
  echo "session-guard: $1" >&2
  exit 2
}

ask() {
  jq -n --arg reason "session-guard: $1" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $reason}}'
  exit 0
}

# CODE-020 / OPS-014: the dev, test and Dusk databases are dump-restored; a
# fresh migrate from empty fails and a wipe loses the seed.
grep -Eq 'artisan[^|;&]*[[:space:]](migrate:(fresh|refresh|reset)|db:wipe)' <<<"$scrubbed" \
  && deny "destructive database command (migrate:fresh / refresh / reset, db:wipe). The databases are dump-restored — see docs/dev_environment.md. If Ionuț really wants it, he runs it himself."

grep -Eq '(^|[|;&(`[:space:]])sed[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*-[a-zA-Z]*n[a-zA-Z]*([[:space:]]|$)' <<<"$scrubbed" \
  && deny "no \`sed -n\` — read a line range with the Read tool (offset / limit)."

# One suite at a time (CLAUDE.md § Testing, § Agents): two runs against
# rfq_testing corrupt each other's data and both come back red for no reason.
# This never starts or forbids a run — it only refuses a second one.
if ! grep -Eq '^[[:space:]]*(pgrep|ps|grep|rg)([[:space:]]|$)' <<<"$scrubbed" \
  && grep -Eq 'artisan[[:space:]]+(test|dusk)([[:space:]]|$)|(^|[[:space:]/])(phpunit|paratest)([[:space:]]|$)|bin/dusk\.sh' <<<"$scrubbed"; then
  running="$(pgrep -fl 'artisan (test|dusk)|paratest|vendor/bin/phpunit|bin/dusk\.sh' 2>/dev/null | head -3)"
  [ -n "$running" ] && deny "a test run is already in progress — one suite at a time against rfq_testing. Wait for it (or stop it), then run this one.
$running"
fi

# Commands that throw away what cannot be got back: uncommitted work (Ionuț
# edits this checkout by hand too), pushed history, the dev databases' volumes.
grep -Eq 'git[^|;&]*[[:space:]]reset[^|;&]*[[:space:]]--hard' <<<"$scrubbed" \
  && ask "git reset --hard discards every uncommitted change in the checkout."
if grep -Eq 'git[^|;&]*[[:space:]]clean[^|;&]*[[:space:]]-[a-zA-Z]*f' <<<"$scrubbed" \
  && ! grep -Eq 'git[^|;&]*[[:space:]]clean[^|;&]*[[:space:]](-[a-zA-Z]*n|--dry-run)' <<<"$scrubbed"; then
  ask "git clean -f deletes untracked files for good."
fi
grep -Eq 'git[^|;&]*[[:space:]]checkout([[:space:]]+[^|;&[:space:]]+)*[[:space:]]+(--[[:space:]]|\.([[:space:]]|$))' <<<"$scrubbed" \
  && ask "git checkout of paths discards the uncommitted changes in them."
if grep -Eq 'git[^|;&]*[[:space:]]restore[[:space:]]' <<<"$scrubbed"; then
  if ! grep -Eq 'git[^|;&]*[[:space:]]restore[^|;&]*[[:space:]](--staged|-S)([[:space:]]|$)' <<<"$scrubbed" \
    || grep -Eq 'git[^|;&]*[[:space:]]restore[^|;&]*[[:space:]](--worktree|-W)([[:space:]]|$)' <<<"$scrubbed"; then
    ask "git restore discards the uncommitted changes in those paths."
  fi
fi
grep -Eq 'git[^|;&]*[[:space:]]stash[[:space:]]+(drop|clear)([[:space:]]|$)' <<<"$scrubbed" \
  && ask "git stash drop / clear deletes stashed work."
grep -Eq 'git[^|;&]*[[:space:]]push[^|;&]*[[:space:]](--force|--force-with-lease[^[:space:]]*|-[a-zA-Z]*f[a-zA-Z]*|\+[^[:space:]]+)([[:space:]]|$)' <<<"$scrubbed" \
  && ask "a force push rewrites the remote branch."
grep -Eq 'git[^|;&]*[[:space:]]branch[^|;&]*[[:space:]]-[a-zA-Z]*D' <<<"$scrubbed" \
  && ask "git branch -D deletes a branch even when it is not merged."

grep -Eq 'docker([[:space:]]+compose|-compose)[^|;&]*[[:space:]]down[^|;&]*[[:space:]](-v|--volumes)([[:space:]]|$)' <<<"$scrubbed" \
  && ask "docker compose down -v deletes the volumes — the dev, test and Dusk databases with them."
grep -Eq 'docker[[:space:]]+(volume[[:space:]]+(rm|prune)|system[[:space:]]+prune)([[:space:]]|$)' <<<"$scrubbed" \
  && ask "this deletes docker volumes — the dev databases live in them."
grep -Eq '(^|[^[:alnum:]_-])dropdb([[:space:]]|$)' <<<"$scrubbed" \
  && ask "dropdb deletes a whole database."
# SQL usually travels inside quotes or a heredoc, so this one reads the raw command.
if grep -Eq '(^|[^[:alnum:]_-])(psql|tinker)([[:space:]]|$)' <<<"$cmd" \
  && grep -Eiq 'DROP[[:space:]]+(DATABASE|SCHEMA|TABLE)|TRUNCATE[[:space:]]' <<<"$cmd"; then
  ask "SQL that drops or truncates (DROP DATABASE / SCHEMA / TABLE, TRUNCATE)."
fi

# public/build is served from git: a deploy without `npm run build` ships the
# old CSS / JS. Compares origin/main (what deploy-prod.sh ships) with the last
# commit that rebuilt the assets. A changed Blade may carry a Tailwind class
# the built CSS does not have, so it is reported too — as a maybe.
stale_assets() {
  local dir="${cwd:-.}" built src views
  git -C "$dir" rev-parse --verify --quiet origin/main >/dev/null || return 0
  built="$(git -C "$dir" log -1 --format=%h origin/main -- public/build 2>/dev/null)"
  [ -n "$built" ] || return 0
  src="$(git -C "$dir" diff --name-only "$built" origin/main -- resources/js resources/css \
    tailwind.config.js vite.config.js postcss.config.js package.json package-lock.json 2>/dev/null | grep -c .)"
  views="$(git -C "$dir" diff --name-only "$built" origin/main -- resources/views 2>/dev/null | grep -c .)"
  if [ "$src" -gt 0 ]; then
    echo " ASSETS ARE STALE: $src JS / CSS / build-config file(s) changed on origin/main since the last build ($built) — run npm run build, commit public/build and merge it first."
  elif [ "$views" -gt 0 ]; then
    echo " Assets may be stale: $views Blade file(s) changed on origin/main since the last build ($built) — a new Tailwind class would be missing from the built CSS."
  fi
}

if grep -Eq 'deploy-prod' <<<"$scrubbed"; then
  ask "a production deploy. Run it only if Ionuț asked for it in this conversation.$(stale_assets)"
fi

grep -Eq 'pull-prod-db' <<<"$scrubbed" \
  && ask "a production script. Run it only if Ionuț asked for it in this conversation."

# A direct remote shell on production or staging can do everything the deploy
# script does, without its guards. (Public copy: the real hosts and key name
# are replaced by documentation placeholders - RFC 5737 addresses.)
if grep -Eq '(^|[^[:alnum:]_./-])(ssh|scp|sftp|rsync)([[:space:]]|$)' <<<"$scrubbed"; then
  grep -Eq '203\.0\.113\.10|id_ed25519_example_prod|EXAMPLE_PROD_(SSH|KEY)|app-prod-1' <<<"$scrubbed" \
    && ask "a remote shell / copy on the PRODUCTION server. Only when Ionuț asked for it in this conversation."
  grep -Eq '198\.51\.100\.20' <<<"$scrubbed" \
    && ask "a remote shell / copy on the STAGING server. Only when Ionuț asked for it in this conversation."
fi

if grep -Eq 'git[^|;&]*[[:space:]]push([[:space:]]|$)' <<<"$scrubbed"; then
  branch="$(git -C "${cwd:-.}" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  if grep -Eq 'git[^|;&]*[[:space:]]push[^|;&]*[[:space:]:+]main([[:space:]]|$)' <<<"$scrubbed" \
    || grep -Eq 'git[^|;&]*[[:space:]](checkout|switch)[[:space:]]+main([[:space:]]|$)' <<<"$scrubbed" \
    || [ "$branch" = "main" ]; then
    ask "a push to main (production / staging path). Only when Ionuț said to deploy."
  fi
fi

exit 0
