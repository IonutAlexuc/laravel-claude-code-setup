#!/bin/bash
# After every Edit / Write — main session and subagents.
#
# Wired as a PostToolUse hook in .claude/settings.json.
#
#   1. `php -l` on an edited PHP file. A syntax error exits 2, so the model
#      sees it on the very next step instead of at the first request.
#   1b. A syntax check on an edited JS / CSS file (node / postcss). Exit 2.
#   2. On a migration: no throw in down(), no factory, no Eloquent create,
#      no now() default. Exit 2 as well.
#   3. Leaves a marker for the Stop hooks, which do the slow work once per
#      turn rather than once per edit:
#        <session>.blade    a Blade view changed    → blade-lint-gate.sh
#        <session>.horizon  mail / queued code changed → horizon-reload.sh
#
# Markers are written only for the main checkout: the dev containers mount
# that tree, so a gate run for an agent's worktree would lint the wrong files.

input="$(cat)"
path="$(jq -r '.tool_input.file_path // ""' <<<"$input")"
session="$(jq -r '.session_id // "nosession"' <<<"$input")"
[ -n "$path" ] && [ -f "$path" ] || exit 0

case "$path" in
  *.blade.php) ;;
  *.php)
    if command -v php >/dev/null 2>&1; then
      out="$(php -l "$path" 2>&1)" || {
        echo "post-edit: PHP syntax error in $path" >&2
        echo "$out" >&2
        exit 2
      }
    fi
    ;;
esac

# JS / CSS — the `php -l` of the front end: a syntax check only, ~50 ms, so a
# typo shows on the next step instead of at the next `vite build` (CI).
#   JS:  `node --check` parsing as an ES module. Not `node --check <file>`:
#        Node 24 guesses the module type and reported a broken file as OK.
#   CSS: postcss.parse catches unbalanced braces / a bad at-rule. It does not
#        run Tailwind, so a wrong `@apply` class still waits for vite build.
# Inline JS in Blade (<script>, x-data) is not covered by this or any hook.
case "$path" in
  */node_modules/*|*/vendor/*|*/public/*) ;;
  *.js|*.mjs)
    if command -v node >/dev/null 2>&1; then
      out="$(node --input-type=module --check < "$path" 2>&1)" || {
        echo "post-edit: JS syntax error in $path" >&2
        echo "$out" | grep -v '^    at ' >&2
        exit 2
      }
    fi
    ;;
  *.css)
    root="${CLAUDE_PROJECT_DIR:-.}"
    if command -v node >/dev/null 2>&1 && [ -d "$root/node_modules/postcss" ]; then
      out="$(cd "$root" && node --input-type=module -e "
        import postcss from 'postcss';
        import { readFileSync } from 'node:fs';
        const f = process.argv[1];
        try { postcss.parse(readFileSync(f, 'utf8'), { from: f }); }
        catch (e) { console.error(e.message); process.exit(1); }
      " "$path" 2>&1)" || {
        echo "post-edit: CSS syntax error in $path" >&2
        echo "$out" >&2
        exit 2
      }
    fi
    ;;
esac

# Migrations — CLAUDE.md § Migrations, "Always write down()" and "Forbidden in
# migrations". Checked on the whole file, worktrees included: the rules are
# about what the file is, not about what one edit added.
case "$path" in
  */database/migrations/*.php)
    problems="$(perl -0777 -ne '
      s{^\s*(?://|\*|/\*).*$}{}mg;
      if (/function\s+down\s*\([^)]*\)\s*(?::\s*\??\w+\s*)?(\{(?:[^{}]++|(?1))*\})/s && $1 =~ /\bthrow\b/) {
        print "  - down() throws. A throw blocks the whole rollback chain — make it a commented no-op.\n";
      }
      print "  - uses a factory. Migrations insert through DB::table().\n" if /::factory\(|\bfactory\(/;
      print "  - uses Eloquent $1::$2(). A model changes after the migration is written — use DB::table().\n"
        if /\b(?!Schema\b)([A-Z]\w*)::(create|firstOrCreate|updateOrCreate)\(/;
      print "  - now() as a column default is evaluated once, at migrate time. Use ->useCurrent().\n"
        if /->default\(\s*(?:now|today|Carbon::now|\\?Illuminate\\Support\\Carbon::now)\(/;
    ' "$path")"
    if [ -n "$problems" ]; then
      echo "post-edit: $(basename "$path") breaks the migration rules:" >&2
      echo "$problems" >&2
      exit 2
    fi
    ;;
esac

dir="$(dirname "$path")"
gitdir="$(git -C "$dir" rev-parse --absolute-git-dir 2>/dev/null)" || exit 0
case "$gitdir" in */worktrees/*) exit 0 ;; esac

markers="${TMPDIR:-/tmp}/claude-rfq-hooks"
mkdir -p "$markers"

case "$path" in
  */resources/views/*.blade.php|*/app/View/*.php) : > "$markers/$session.blade" ;;
esac

# Horizon's workers are long-lived: they keep the old class and the old
# compiled mail view until they are terminated (found in dev).
case "$path" in
  */app/Mail/*|*/app/Jobs/*|*/app/Notifications/*|*/app/Listeners/*|\
  */resources/views/emails/*|*/resources/views/vendor/mail/*|*/resources/views/components/mail/*)
    : > "$markers/$session.horizon" ;;
esac

exit 0
