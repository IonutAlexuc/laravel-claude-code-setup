#!/bin/bash
# Stop hook — every listener is registered by hand.
#
# Wired in .claude/settings.json and in the implementer's own Stop (worktree).
# CODE-063: event discovery is off, so a class under app/Listeners that
# AppServiceProvider::boot() does not name is never called — and nothing
# fails: the mail is simply not sent, the company never activated.
#
# Checks every file under app/Listeners, not only new ones (there are few,
# and a listener whose registration was deleted is the same bug).
# Exit 2 = keep working; stderr goes to the model.

input="$(cat)"
[ "$(jq -r '.stop_hook_active // false' <<<"$input")" = "true" ] && exit 0

cwd="$(jq -r '.cwd // ""' <<<"$input")"
cd "${cwd:-.}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
cd "$root" || exit 0
[ -d app/Listeners ] && [ -d app/Providers ] || exit 0

missing=""
while IFS= read -r file; do
  [ -n "$file" ] || continue
  class="$(basename "$file" .php)"
  grep -rqE "(^|[^[:alnum:]_])${class}::class" app/Providers bootstrap/app.php 2>/dev/null \
    || missing="$missing  - $file"$'\n'
done < <(find app/Listeners -name '*.php' -type f | sort)

[ -z "$missing" ] && exit 0

{
  echo "listener-registration-check: these listeners are not registered — event discovery is off (CODE-063), so they never run:"
  printf '%s' "$missing"
  echo "Add Event::listen(<Event>::class, <Listener>::class) in AppServiceProvider::boot(), or delete the class if it is dead."
} >&2
exit 2
