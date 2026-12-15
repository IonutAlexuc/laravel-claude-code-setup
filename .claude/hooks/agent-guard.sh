#!/bin/bash
# Guard for the project subagents (.claude/agents/*.md).
#
# Wired as a PreToolUse hook in each agent's frontmatter, so it binds the
# agents only — the main session still deploys when Ionuț says so.
# Exit 2 = block the call; stderr goes back to the agent.
#
#   agent-guard.sh            production, remote shells, push, .env, destructive DB
#   agent-guard.sh no-tests   the above + no test runs (every agent but test-runner;
#                             CLAUDE.md § Agents: the suite runs once, when asked)

mode="${1:-}"
input="$(cat)"
tool="$(jq -r '.tool_name // ""' <<<"$input")"

deny() {
  echo "agent-guard: $1 is blocked for subagents. Do not work around it — stop and say so in your report." >&2
  exit 2
}

if [ "$tool" = "Bash" ]; then
  cmd="$(jq -r '.tool_input.command // ""' <<<"$input")"
  scrubbed="${cmd//.env.example/}"

  grep -Eq 'deploy-prod|pull-prod-db' <<<"$cmd" && deny "a production script"
  grep -Eq '(^|[^[:alnum:]_./-])(ssh|scp|sftp|rsync)([[:space:]]|$)' <<<"$cmd" && deny "a remote shell / copy"
  grep -Eq 'git[^|;&]*[[:space:]]push([[:space:]]|$)' <<<"$cmd" && deny "git push (the orchestrator merges and pushes)"
  grep -Eq 'docker-compose\.(prod|staging)' <<<"$cmd" && deny "the prod / staging compose file"
  grep -Eq '(^|[^[:alnum:]_-])\.env([^[:alnum:]_]|$)' <<<"$scrubbed" && deny ".env"
  grep -Eq 'migrate:(fresh|refresh|reset)|db:wipe' <<<"$cmd" && deny "a destructive database command"

  if [ "$mode" = "no-tests" ]; then
    grep -Eq 'artisan[[:space:]]+(test|dusk)|(^|[[:space:]/])(phpunit|paratest)([[:space:]]|$)|bin/dusk' <<<"$cmd" \
      && deny "running tests (write them, commit them unrun)"
  fi
  exit 0
fi

path="$(jq -r '.tool_input.file_path // ""' <<<"$input")"
base="$(basename "$path")"

case "$base" in
  .env.example) ;;
  .env|.env.*) deny ".env" ;;
esac

if [ "$tool" != "Read" ]; then
  case "$base" in
    docker-compose.prod.yml|docker-compose.staging.yml) deny "editing the prod / staging compose file" ;;
  esac
fi

exit 0
