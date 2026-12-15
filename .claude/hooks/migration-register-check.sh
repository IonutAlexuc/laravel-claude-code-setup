#!/bin/bash
# Stop hook — a migration bound for production needs its register row.
#
# Wired in .claude/settings.json. CLAUDE.md § Migrations: anything bound for
# production gets a row in docs/production_migrations.md in the same commit
# (staging is dump-restored, so the register is the only record of the
# forward path). This checks every migration added since origin/main —
# committed, staged or untracked — and blocks the end of the turn while one
# of them is not named in the register.
#
# Exit 2 = keep working; stderr goes to the model. `stop_hook_active` means
# this hook already blocked once this turn — let it end rather than loop.

input="$(cat)"
[ "$(jq -r '.stop_hook_active // false' <<<"$input")" = "true" ] && exit 0

cwd="$(jq -r '.cwd // ""' <<<"$input")"
cd "${cwd:-.}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
cd "$root" || exit 0

register="docs/production_migrations.md"
[ -f "$register" ] || exit 0
git rev-parse --verify --quiet origin/main >/dev/null || exit 0

missing=""
while IFS= read -r file; do
  [ -n "$file" ] || continue
  [ -f "$file" ] || continue
  name="$(basename "$file" .php)"
  grep -qF "$name" "$register" || missing="$missing  - $name"$'\n'
done < <(
  {
    git diff --name-only --diff-filter=A origin/main...HEAD -- database/migrations
    git diff --name-only --diff-filter=A --cached -- database/migrations
    git ls-files --others --exclude-standard -- database/migrations
  } 2>/dev/null | sort -u
)

[ -z "$missing" ] && exit 0

{
  echo "migration-register-check: these migrations are not in $register:"
  printf '%s' "$missing"
  echo "Add a row for each (schema / data, reversible, what it assumes, any manual production step) before ending the turn."
} >&2
exit 2
