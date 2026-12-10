#!/usr/bin/env bash
# Every check of 'doctor' has a stable id (docs/monitoring.md, "The
# checks"): this check fails when a check line of doctor is printed without
# one (an 'echo "  ok ..."' in doctor's code instead of a call of ck, with
# any label: one that is not a state, such as warn, too), when
# an id is not a plain kebab-case word, and when the ids in eigenmatrix and
# the table in docs/monitoring.md differ (an id missing from either, or
# listed twice).
#
#   test/check-doctor-ids.sh [<repository>]
#
# Prints one line per difference and exits 1 if there is any. Needs bash,
# sed, grep and awk; no Docker. The test suite runs it (scenario
# settings-check).
set -euo pipefail

REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CTL="$REPO/eigenmatrix"
CTL_FILES=("$CTL")
if [ -d "$REPO/lib" ]; then
  for _lf in "$REPO"/lib/[0-9][0-9]-*.sh; do [ -f "$_lf" ] && CTL_FILES+=("$_lf"); done
fi
DOC="$REPO/docs/monitoring.md"
bad=0
problem() { echo "$*"; bad=1; }

# The code of doctor: cmd_doctor and the functions it calls for its lines
# (doctor_*, st_*, backup_marker_doctor), as "<function> <line>".
doctor_code() {
  awk '/^[a-z_][a-z0-9_]*\(\) *\{/ { fn = $1; sub(/\(\).*/, "", fn) }
       /^}/ { print fn " " $0; fn = ""; next }
       fn ~ /^(cmd_doctor|doctor_.*|st_.*|backup_marker_doctor)$/ { print fn " " $0 }' "${CTL_FILES[@]}"
}

# 1. Check lines printed by hand.
while read -r fn line; do
  problem "$fn prints a check line without an id (use ck): $line"
done < <(doctor_code | grep -E "(echo|printf) +[\"']  [A-Za-z]+ {2,}" || true)

# 2. The ids in the code: ck <state> <id>, check <id> (cmd_doctor's), and
# doctor_issuer <id>.
ids_code="$(doctor_code | awk '{
    s = $0
    while (match(s, /(^|[^A-Za-z0-9_])ck (ok|FAIL|hint|note|skip) [^ ]+/)) {
      t = substr(s, RSTART, RLENGTH); sub(/.*ck [A-Za-z]+ /, "", t); print $1 " " t
      s = substr(s, RSTART + RLENGTH)
    }
    if (match($0, /(^|[^A-Za-z0-9_])(check|doctor_issuer) [^ ]+ "/)) {
      t = substr($0, RSTART, RLENGTH); sub(/^[^a-z]*(check|doctor_issuer) /, "", t); sub(/ "$/, "", t)
      if ($1 != "cmd_doctor" || t != "()") print $1 " " t
    }
  }')"
code_set=""
while read -r fn id; do
  [ -n "$id" ] || continue
  # (The two helpers that take an id: cmd_doctor's check, doctor_issuer.)
  case "$fn:$id" in doctor_issuer:'"$id"'|cmd_doctor:'"$1"') continue ;; esac
  [[ $id =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || { problem "$fn: the id $id is not a kebab-case word"; continue; }
  code_set+="$id"$'\n'
done <<<"$ids_code"
code_set="$(printf '%s' "$code_set" | LC_ALL=C sort -u)"

# 3. The table of the docs: | `<section>` | `<id>` | ... |
doc_ids="$(sed -n 's/^| `[a-z-]*` | `\([a-z0-9-]*\)` |.*/\1/p' "$DOC")"
while read -r id; do
  [ -z "$id" ] || problem "docs/monitoring.md lists the id $id more than once"
done < <(LC_ALL=C sort <<<"$doc_ids" | uniq -d)
doc_set="$(LC_ALL=C sort -u <<<"$doc_ids")"

while read -r id; do
  [ -z "$id" ] || problem "the id $id is in eigenmatrix but not in docs/monitoring.md"
done < <(LC_ALL=C comm -23 <(printf '%s\n' "$code_set") <(printf '%s\n' "$doc_set"))
while read -r id; do
  [ -z "$id" ] || problem "docs/monitoring.md lists the id $id, which eigenmatrix does not have"
done < <(LC_ALL=C comm -13 <(printf '%s\n' "$code_set") <(printf '%s\n' "$doc_set"))

[ -n "$code_set" ] || problem "no id found in eigenmatrix's doctor code"
if [ "$bad" = 0 ]; then
  echo "doctor ids: ok ($(wc -l <<<"$code_set") ids, each in docs/monitoring.md)"
fi
exit "$bad"
