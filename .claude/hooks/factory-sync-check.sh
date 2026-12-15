#!/bin/bash
# Stop hook — a dropped or renamed column that a factory still sets.
#
# Wired in .claude/settings.json and in the implementer's own Stop (worktree).
# CLAUDE.md § Testing: "when renaming or dropping a column in a migration,
# fix the factory in the same commit". A stale factory does not fail where
# it is wrong — it fails every test that builds that model, later, as a
# column-not-found that looks like a broken test database.
#
# Looks at the up() of every migration added since origin/main (committed,
# staged or untracked), takes the columns it drops or renames per table, and
# reports those the table's factory still names — or, when no factory matches
# the table name, any factory that does.
#
# A WARNING, not a gate: the match is by name and can be wrong (the same
# column name in another model's factory). It speaks once per session for a
# given set of findings, then lets the turn end.

input="$(cat)"
[ "$(jq -r '.stop_hook_active // false' <<<"$input")" = "true" ] && exit 0

session="$(jq -r '.session_id // "nosession"' <<<"$input")"
cwd="$(jq -r '.cwd // ""' <<<"$input")"
cd "${cwd:-.}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
cd "$root" || exit 0
[ -d database/factories ] || exit 0
git rev-parse --verify --quiet origin/main >/dev/null || exit 0

findings=""
while IFS= read -r file; do
  [ -n "$file" ] && [ -f "$file" ] || continue
  # "table column" pairs dropped or renamed away in up().
  while read -r table column; do
    [ -n "$column" ] || continue
    # offers → OfferFactory, companies → CompanyFactory, project_supplier_matches → ProjectSupplierMatchFactory
    model="$(perl -e '$_ = shift; s/ies$/y/ or s/s$//; print join "", map { ucfirst } split /_/' "$table")"
    if [ -f "database/factories/${model}Factory.php" ]; then
      hits="$(grep -lE "['\"]${column}['\"]" "database/factories/${model}Factory.php" 2>/dev/null)"
    else
      hits="$(grep -rlE "['\"]${column}['\"]" database/factories 2>/dev/null)"
    fi
    for hit in $hits; do
      findings="$findings  - $table.$column ($(basename "$file" .php)) is still named in $hit"$'\n'
    done
  done < <(perl -0777 -ne '
    s{^\s*(?://|\*|/\*).*$}{}mg;
    next unless /function\s+up\s*\([^)]*\)\s*(?::\s*\??\w+\s*)?(\{(?:[^{}]++|(?1))*\})/s;
    my $up = $1;
    my @parts = split /(?=Schema::table\(\s*[\x27"]\w+[\x27"])/, $up;
    for my $part (@parts) {
      next unless $part =~ /^Schema::table\(\s*[\x27"](\w+)[\x27"]/;
      my $table = $1;
      while ($part =~ /->dropColumns?\(([^)]*)\)/g) {
        my $args = $1;
        print "$table $1\n" while $args =~ /[\x27"](\w+)[\x27"]/g;
      }
      print "$table $1\n" while $part =~ /->renameColumn\(\s*[\x27"](\w+)[\x27"]/g;
    }
  ' "$file" 2>/dev/null | sort -u)
done < <(
  {
    git diff --name-only --diff-filter=A origin/main...HEAD -- database/migrations
    git diff --name-only --diff-filter=A --cached -- database/migrations
    git ls-files --others --exclude-standard -- database/migrations
  } 2>/dev/null | sort -u
)

[ -z "$findings" ] && exit 0

# Once per session for this exact set of findings.
markers="${TMPDIR:-/tmp}/claude-rfq-hooks"
mkdir -p "$markers"
key="$(printf '%s' "$findings" | shasum | cut -c1-12)"
marker="$markers/$session.factory.$key"
[ -f "$marker" ] && exit 0
: > "$marker"

{
  echo "factory-sync-check (warning, shown once): a migration drops or renames a column a factory still names:"
  printf '%s' "$findings"
  echo "Fix the factory in the same commit (CLAUDE.md § Testing). If it is a different model's column of the same name, say so and carry on."
} >&2
exit 2
