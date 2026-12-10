#!/usr/bin/env bash
# The recipe check: the reverse proxy configurations in the docs are what the
# test suite runs. Each is a code block in a page under docs/, right after a
# line
#
#     <!-- recipe: <id> -->
#
# (indented like the block's list item, if it is in one). The scenarios
# proxy-nginx, proxy-caddy and proxy-npm take each block from the page with
# 'test/check-recipes.sh --print <id>' and run it.
#
#   test/check-recipes.sh [<repository>]               check every recipe
#   test/check-recipes.sh --print <id> [<repository>]  print one, as written
#
# The check fails when a marker has no block after it, when an id is marked
# twice, when a scenario asks for an id no page marks, when a marked id is
# used by no scenario, or when the proxies' images in test/lib.sh
# (MXT_RP_*_IMAGE) and the docs' "Tested with" lines differ. A block is the indented code block after the
# marker (its indentation removed), or the table there. Needs bash and awk;
# no Docker. The test suite runs it (scenario settings-check).
set -euo pipefail

print=""
if [ "${1:-}" = --print ]; then print="${2:?--print needs a recipe id}"; shift 2; fi
REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# Every recipe of the docs: "<file>:<line> <id>" lines, then each block
# between lines "-- <id>" and "-- end".
extract() {
  local f
  for f in "$REPO"/docs/*.md "$REPO"/docs/*/*.md; do
    [ -e "$f" ] || continue
    awk -v file="${f#"$REPO"/}" '
      function flush() { if (id != "") { while (n > 0 && body[n] == "") n--; print "-- " id " " file ":" at; for (i = 1; i <= n; i++) print body[i]; print "-- end" } id = ""; n = 0; mode = "" }
      match($0, /^ *<!-- recipe: [a-z0-9-]+ -->$/) {
        flush(); ind = index($0, "<") - 1; id = $0; sub(/^ *<!-- recipe: /, "", id); sub(/ -->$/, "", id); at = NR; next
      }
      id != "" {
        pre = sprintf("%" (ind + 4) "s", "")
        if ($0 ~ /^ *$/) { if (mode != "") body[++n] = ""; next }
        if (mode != "table" && substr($0, 1, ind + 4) == pre) { mode = "code"; body[++n] = substr($0, ind + 5); next }
        if (mode != "code" && $0 ~ /^\|/) { mode = "table"; body[++n] = $0; next }
        flush()
      }
      END { flush() }' "$f"
  done
}

if [ -n "$print" ]; then
  out="$(extract | awk -v id="$print" '$1 == "--" && $2 == id { on = 1; next } on && $0 == "-- end" { exit } on { print }')"
  [ -n "$out" ] || { echo "recipe check: no recipe '$print' in the docs" >&2; exit 1; }
  printf '%s\n' "$out"
  exit 0
fi

PROBLEMS=0
problem() { echo "recipe check: $*"; PROBLEMS=$((PROBLEMS + 1)); }
# A loop reads a process substitution: whether that worked is asked after
# the loop (fed), so that a check that could not look does not pass. A grep
# that finds nothing (1) is no failure (grep_ok).
fed() { wait "$!" || problem "$1 could not be read (exit $?)"; }
grep_ok() { grep "$@" || [ $? = 1 ]; }
all="$(extract)"
declare -A AT=()
while read -r _ id where; do
  if [ -n "${AT[$id]:-}" ]; then problem "$where: recipe '$id' is marked again (first at ${AT[$id]})"; continue; fi
  AT[$id]="$where"
  [ -n "$(awk -v id="$id" '$1 == "--" && $2 == id { on = 1; next } on && $0 == "-- end" { exit } on && NF { print; exit }' <<<"$all")" ] \
    || problem "$where: recipe '$id' has no code block or table after its marker"
done < <(grep_ok '^-- [a-z0-9-]* ' <<<"$all")
fed "the recipe markers"
# The ids the scenarios run (px_recipe <id> in test/scenarios.sh).
used="$(grep -o 'px_recipe [a-z0-9-][a-z0-9-]*' "$REPO/test/scenarios.sh" | cut -d' ' -f2 | sort -u)"
for id in $used; do [ -n "${AT[$id]:-}" ] || problem "test/scenarios.sh runs recipe '$id', which no page under docs/ marks"; done
for id in "${!AT[@]}"; do grep -qxF -- "$id" <<<"$used" || problem "${AT[$id]}: recipe '$id' is run by no scenario"; done
# The images the scenarios run (MXT_RP_*_IMAGE in test/lib.sh) are the ones
# the docs' "Tested with" lines name, and every such line names one of them.
imgs="$(sed -n 's/^MXT_RP_[A-Z]*_IMAGE="\$[{]MXT_RP_[A-Z]*_IMAGE:-\(.*\)[}]"$/\1/p' "$REPO/test/lib.sh")"
[ -n "$imgs" ] || problem "test/lib.sh names no MXT_RP_*_IMAGE"
tested="$(grep -ho '\*\*Tested with\*\* `[^`]*`' "$REPO"/docs/*.md | sed 's/.*`\(.*\)`/\1/' | sort -u)"
for i in $imgs; do grep -qxF -- "$i" <<<"$tested" || problem "test/lib.sh runs $i, which no \"Tested with\" line in docs/ names"; done
for i in $tested; do grep -qxF -- "$i" <<<"$imgs" || problem "docs/ say \"Tested with\" $i, which test/lib.sh does not run"; done
[ "$PROBLEMS" = 0 ] || exit 1
