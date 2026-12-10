#!/usr/bin/env bash
# The link check: every relative link in the docs, and every docs path that
# eigenmatrix, the contrib scripts, the example files and the tests name,
# leads to a file that exists and, with a #anchor, to a heading in it.
#
#   test/check-links.sh [<repository>]
#
# Prints one line per broken link and exits 1 if there is any. Needs bash,
# grep, sed and awk; no Docker. The test suite runs it (scenario
# settings-check).
#
# What it checks:
#  - In README.md, SECURITY.md, CONTRIBUTING.md, docs/**/*.md and
#    test/README.md: every [text](target)
#    outside inline code whose target has no scheme (http:, https:, ...).
#    A target is a path relative to the page, optionally with #anchor, or
#    #anchor alone for the page itself.
#  - In eigenmatrix, contrib/, config.example.env, integrations.example.env
#    and test/*.sh: every docs/<path>.md, docs/<path>.md#anchor and
#    docs/<folder>/ written there, relative to the repository.
#  - Every bridge eigenmatrix knows has its page, docs/bridges/<name>.md
#    (eigenmatrix names it as docs/bridges/$name.md).
# Anchors are made from headings as GitHub and Forgejo make them: lower
# case, punctuation other than '-' and '_' dropped, spaces as '-', and
# -1, -2, ... for a heading text that came before.
set -euo pipefail

REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PROBLEMS=0
problem() { echo "link check: $*"; PROBLEMS=$((PROBLEMS + 1)); }
# A loop reads a process substitution: whether that worked is asked after
# the loop (fed), so that a check that could not look does not pass. A grep
# that finds nothing (1) is no failure (grep_ok).
fed() { wait "$!" || problem "$1 could not be read (exit $?)"; }
grep_ok() { grep "$@" || [ $? = 1 ]; }

# The anchors of a Markdown file, one per line.
anchors() { # <file>
  awk '
    /^#+ / {
      t = $0; sub(/^#+ +/, "", t); sub(/ +#* *$/, "", t)
      t = tolower(t)
      gsub(/[^a-z0-9 _-]/, "", t)
      gsub(/ /, "-", t)
      if (t in seen) { n = seen[t]++; print t "-" n } else { seen[t] = 1; print t }
    }' "$1"
}

declare -A ANCHORS=()
anchor_ok() { # <file> <anchor>
  [ -n "${ANCHORS[$1]+x}" ] || ANCHORS[$1]="$(anchors "$1")"
  grep -qxF -- "$2" <<<"${ANCHORS[$1]}"
}

# <where it is written> <file the target resolves to> <anchor or empty>
check_target() {
  local where="$1" file="$2" anchor="$3"
  if [ ! -e "$file" ]; then problem "$where: ${file#"$REPO"/} does not exist"; return 0; fi
  [ -n "$anchor" ] || return 0
  if [ -d "$file" ]; then problem "$where: ${file#"$REPO"/} is a folder, it has no #$anchor"; return 0; fi
  anchor_ok "$file" "$anchor" || problem "$where: ${file#"$REPO"/} has no heading for #$anchor"
}

# ------------------------------------------------------------- the docs ----

pages=("$REPO/README.md" "$REPO/SECURITY.md" "$REPO/CONTRIBUTING.md" "$REPO/test/README.md")
while IFS= read -r f; do pages+=("$f"); done < <(find "$REPO/docs" -name '*.md' | sort)
fed "the list of pages"

for page in "${pages[@]}"; do
  dir="$(dirname "$page")"
  # [text](target), with inline code spans removed first. Line numbers kept.
  while IFS=: read -r line target; do
    case "$target" in
      [a-z]*:*|*'$'*) continue ;;   # external (a scheme), or code that looks like a link
    esac
    path="${target%%#*}"; anchor=""
    [ "$path" = "$target" ] || anchor="${target#*#}"
    if [ -z "$path" ]; then file="$page"; else file="$dir/$path"; fi
    check_target "${page#"$REPO"/}:$line" "$file" "$anchor"
  done < <(awk '{ l = $0; gsub(/`[^`]*`/, "", l)
                  while (match(l, /\]\([^) ]+\)/)) { print NR ":" substr(l, RSTART + 2, RLENGTH - 3); l = substr(l, RSTART + RLENGTH) } }' "$page")
  fed "the links of ${page#"$REPO"/}"
done

# ------------------------------------------- what the tool itself names ----

sources=("$REPO/eigenmatrix" "$REPO/config.example.env" "$REPO/integrations.example.env")
if [ -d "$REPO/lib" ]; then
  for f in "$REPO"/lib/[0-9][0-9]-*.sh; do [ -f "$f" ] && sources+=("$f"); done
fi
while IFS= read -r f; do sources+=("$f"); done < <(find "$REPO/contrib" "$REPO/test" -type f \( -name '*.sh' -o -name '*.service' -o -name '*.timer' \) | sort)
fed "the list of scripts"

for src in "${sources[@]}"; do
  while IFS=: read -r line ref; do
    ref="${ref%.}"
    path="${ref%%#*}"; anchor=""
    [ "$path" = "$ref" ] || anchor="${ref#*#}"
    check_target "${src#"$REPO"/}:$line" "$REPO/$path" "$anchor"
  done < <(grep_ok -noE 'docs/([A-Za-z0-9_.-]+/)*([A-Za-z0-9_.-]+\.md(#[a-z0-9_-]+)?|[A-Za-z0-9_-]+/)' "$src")
  fed "the docs paths in ${src#"$REPO"/}"
done

for b in $(sed -n 's/^KNOWN_BRIDGES="\(.*\)"$/\1/p' "$REPO/eigenmatrix"); do
  [ -f "$REPO/docs/bridges/$b.md" ] || problem "eigenmatrix: docs/bridges/$b.md (the page of a bridge it knows) does not exist"
done

if [ "$PROBLEMS" = 0 ]; then
  echo "link check: ok (${#pages[@]} pages and ${#sources[@]} scripts and examples; every link and anchor resolves)"
fi
[ "$PROBLEMS" = 0 ]
