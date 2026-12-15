#!/bin/bash
# Convention guard for Edit / Write — main session and subagents.
#
# Wired as a PreToolUse hook in .claude/settings.json. It rejects, at write
# time, four things CLAUDE.md forbids and the test suite would only catch (or
# not catch at all) much later:
#
#   ARCH-022   a new file under any partials/ folder
#   CODE-020   `use RefreshDatabase` in a test
#   mail       Mail::…->send( outside a Job / console command
#   UI-004     a native title= tooltip on an HTML element in a Blade view
#   ARCH-007   an inline validate() in a controller
#   config     env() outside config/
#   analytics  umami.track instead of rfqTrack
#   database   a new migration whose filename is hand-dated
#
# (What a migration may contain is checked on the whole file, after the
# write — post-edit.sh.)
#
# The content rules compare the text going in with the text it replaces, so
# an edit that merely carries an existing occurrence along is not blocked —
# only one that ADDS an occurrence. Exit 2 = block; stderr goes to the model.

input="$(cat)"
tool="$(jq -r '.tool_name // ""' <<<"$input")"
path="$(jq -r '.tool_input.file_path // ""' <<<"$input")"
[ -n "$path" ] || exit 0

deny() {
  echo "convention-guard: $1" >&2
  exit 2
}

case "$tool" in
  Write)
    new="$(jq -r '.tool_input.content // ""' <<<"$input")"
    old=""
    [ -f "$path" ] && old="$(cat "$path")"
    ;;
  Edit)
    new="$(jq -r '.tool_input.new_string // ""' <<<"$input")"
    old="$(jq -r '.tool_input.old_string // ""' <<<"$input")"
    ;;
  *) exit 0 ;;
esac

# ARCH-022 / ARCH-038: the partials list only shrinks.
if [ "$tool" = "Write" ] && [ ! -e "$path" ] \
  && grep -Eq '/resources/views/(.*/)?partials/' <<<"$path"; then
  deny "ARCH-022 — no new file under a partials/ folder. Make it a component (components/<area>/…, @props) or a page-local _name.blade.php beside its page."
fi

count() {
  perl -0777 -ne 'BEGIN { $re = shift @ARGV } $n = () = /$re/g; END { print $n + 0 }' "$1"
}

adds() {
  [ "$(count "$1" <<<"$new")" -gt "$(count "$1" <<<"$old")" ]
}

case "$path" in
  */tests/*.php)
    adds '(?m)^\s*use\s+[\w\\]*RefreshDatabase\b' \
      && deny "CODE-020 — never RefreshDatabase (migrate:fresh from empty fails). Use DatabaseTransactions."
    ;;
esac

# Migrations: `php artisan make:migration` names the file. A hand-written
# name is how a hand-dated timestamp gets in (CLAUDE.md § Database) — the
# date must be yesterday / today / tomorrow (UTC vs local) and not midnight.
if [ "$tool" = "Write" ] && [ ! -e "$path" ]; then
  case "$path" in
    */database/migrations/*.php)
      name="$(basename "$path")"
      grep -Eq '^[0-9]{4}_[0-9]{2}_[0-9]{2}_[0-9]{6}_[a-z0-9_]+\.php$' <<<"$name" \
        || deny "migration filename '$name' is not <Y_m_d_His>_<snake_name>.php. Create it with \`php artisan make:migration\`."
      ok=0
      for shift in -1 +0 +1; do
        day="$(date -v"${shift}"d +%Y_%m_%d 2>/dev/null || date -d "${shift} day" +%Y_%m_%d 2>/dev/null)"
        [ "${name:0:10}" = "$day" ] && ok=1
      done
      [ "$ok" = 1 ] || deny "migration '$name' is hand-dated — its timestamp is not today's. Use the real one from \`php artisan make:migration\` (CLAUDE.md § Database)."
      [ "${name:11:6}" = "000000" ] && deny "migration '$name' has a made-up 000000 time. Use the real timestamp from \`php artisan make:migration\`."
      ;;
  esac
fi

# The PHP rules below read code, not prose: a comment that explains the rule
# ("not env() — …") must not trip it.
code_only() {
  perl -pe 's{^\s*(?://|\*|/\*|#(?!\[)).*$}{}; s{\s//\s.*$}{}'
}
adds_code() {
  [ "$(code_only <<<"$new" | count "$1")" -gt "$(code_only <<<"$old" | count "$1")" ]
}

case "$path" in
  */app/Http/Controllers/*.php)
    adds_code '(?:\$request|request\(\)|\$this)->validate\(' \
      && deny "ARCH-007 — no inline validate() in a controller. Every write endpoint has its own FormRequest under app/Http/Requests/<role>/."
    ;;
esac

case "$path" in
  */app/*.php|*/routes/*.php|*/resources/views/*.blade.php)
    adds_code '(?<![\w>:$@])env\(' \
      && deny "env() outside config/ returns null once the config is cached. Add a key under config/ and read it with config()."
    ;;
esac

case "$path" in
  */resources/views/components/umami/*) ;;
  */resources/views/*|*/resources/js/*)
    adds 'umami\.track\(' \
      && deny "track through rfqTrack(…), never umami.track — it is dead on Turbo visits and skips the admin / secret-URL guards (.claude/rules/analytics.md)."
    ;;
esac

case "$path" in
  */app/Jobs/*|*/app/Console/*) ;;
  */app/*.php)
    adds '(?s)Mail::(?:(?!;).)*?->send\(' \
      && deny "Mail::…->send() pins a PHP-FPM worker on SMTP. Use ->queue() (CLAUDE.md § Email & queues); a must-not-lose path goes in a Job."
    ;;
esac

case "$path" in
  */resources/views/emails/*|*/resources/views/vendor/mail/*) ;;
  *.blade.php)
    adds '(?s)<(?!x-|iframe\b)[a-z][\w-]*\b[^<>]*\s:?title\s*=' \
      && deny "UI-004 — no native title= tooltip. Use the in-app popover (relative group/<name> + group-hover/<name>); an icon-only control takes aria-label."
    ;;
esac

exit 0
