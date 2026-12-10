#!/usr/bin/env bash
# Prints docs/reference.md, the reference of eigenmatrix's commands and
# settings, made from eigenmatrix itself: the commands from its help text
# ('eigenmatrix help'), the settings from SETTINGS_TABLE and the kinds of value
# from setting_value_ok. Nothing on that page is written by hand.
#
#   test/make-reference.sh [<repository>] > docs/reference.md
#
# test/check-settings.sh fails when the committed page differs from what this
# prints, so a change to the help text or the table needs the page made again
# in the same commit. Needs bash, sed and awk; no Docker.
set -euo pipefail

REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CTL="$REPO/eigenmatrix"
CTL_FILES=("$CTL")
if [ -d "$REPO/lib" ]; then
  for _lf in "$REPO"/lib/[0-9][0-9]-*.sh; do [ -f "$_lf" ] && CTL_FILES+=("$_lf"); done
fi

# docs/<page> in eigenmatrix's text becomes a link relative to docs/.
links() { sed -E 's#docs/(([A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+\.md)(\#[a-z0-9_-]+)?#[\1\3](\1\3)#g'; }
cell() { sed -e 's/|/\\|/g'; }

cat <<'EOF'
# Commands and settings

Every command and every setting, made from `eigenmatrix` itself by
`test/make-reference.sh`: the commands from its help text, the settings
from its settings table. Do not edit this page by hand; the settings check
(`test/check-settings.sh`) fails when it differs from what the script
prints. The quickstart files `config.example.env` and
`integrations.example.env` list the everyday settings; this page and
`./eigenmatrix settings` list every setting, and topic pages explain how
they work together.

## Commands

EOF

# The help text, in blocks separated by blank lines. A block whose second
# line is indented is a group of commands; any other block is a paragraph.
# A command whose description is missing (the help text needs at least two
# spaces between a command and its description, or the description on the
# next lines, indented) would make a row that is wrong: the script fails.
"$CTL" help | awk '
  function flush_entry() {
    if (cmd != "") {
      gsub(/[ ]+$/, "", desc)
      if (desc == "") {
        print "make-reference.sh: the help text gives no description for \"" cmd "\" (two spaces between a command and its description, or the description indented on the next line)" > "/dev/stderr"
        bad = 1
      }
      gsub(/\|/, "\\|", cmd)
      print "| `" cmd "` | " desc " |"
    }
    cmd = ""; desc = ""
  }
  function flush_block(   i, n, line, m, head, see) {
    if (nl == 0) return
    if (nl > 1 && L[2] ~ /^  [^ ]/ && L[1] !~ /^ /) {
      head = L[1]; see = ""
      if (match(head, / \(see [^)]*\)$/)) { see = substr(head, RSTART + 6, RLENGTH - 7); head = substr(head, 1, RSTART - 1) }
      print "### " head; print ""
      if (see != "") { print "See " see "."; print "" }
      print "| Command | What it does |"; print "|---|---|"
      for (i = 2; i <= nl; i++) {
        line = L[i]
        if (line ~ /^  [^ ]/) {
          flush_entry()
          line = substr(line, 3)
          if (match(line, /  +/)) { cmd = substr(line, 1, RSTART - 1); desc = substr(line, RSTART + RLENGTH) }
          else { cmd = line; desc = "" }
        } else {
          sub(/^ +/, "", line)
          desc = (desc == "" ? line : desc " " line)
        }
      }
      flush_entry(); print ""
    } else if (L[1] ~ /^Usage: /) {
      print "    " L[1]; print ""
    } else {
      for (i = 1; i <= nl; i++) print L[i]
      print ""
    }
    nl = 0
  }
  /^$/ { flush_block(); next }
  { L[++nl] = $0 }
  END { flush_block(); exit bad }
' | links

# The kinds of value, as setting_value_ok words them.
cat <<'EOF'
## Settings

Each setting goes in one of the two settings files
([concepts.md](concepts.md#the-two-settings-files)): `server` means
`config.env` only, `integrations` means `integrations.env` only. A value
must be of the setting's kind (below), whatever else is switched on, and one
line of plain text (no line break, tab or other control character).
`BRIDGE_<NAME>` stands for one
setting per bridge, the bridge's name in capitals: `BRIDGE_WHATSAPP`,
`BRIDGE_SIGNAL_VERSION`. Settings marked *(advanced)* are accepted and checked
like any other, but left out of the short quickstart `config.example.env` and
`integrations.example.env`. `./eigenmatrix settings` prints the same table,
with the bridge rows written out.

EOF

table="$(sed -n "/^SETTINGS_TABLE='\$/,/^'\$/p" "${CTL_FILES[@]}" | sed '1d;$d')"

# Settings: shown, advanced and hidden, by the table's own groups.
awk '
  /^# / { group = substr($0, 3); next }
  NF >= 5 && ($5 == "shown" || $5 == "advanced" || $5 == "hidden") {
    if (group != last) {
      if (last != "") print ""
      print "### " group; print ""
      print "| Setting | File | Value | Default | Description |"; print "|---|---|---|---|---|"
      last = group
    }
    kind = $3; gsub(/\|/, "\\|", kind)
    def = ($4 == "-" ? "" : "`" $4 "`")
    desc = ""
    for (i = 6; i <= NF; i++) desc = (i == 6 ? $i : desc " " $i)
    if (desc == "") {
      print "make-reference.sh: SETTINGS_TABLE gives no description for \"" $1 "\"" > "/dev/stderr"
      bad = 1
    }
    gsub(/\|/, "\\|", desc)
    if ($5 == "advanced") desc = desc " *(advanced)*"
    else if ($5 == "hidden") desc = desc " *(hidden; not in examples)*"
    print "| `" $1 "` | " $2 " | " kind " | " def " | " desc " |"
  }
  END { print ""; exit bad }
' <<<"$table" | links

# Secrets kept in SECRETS_DIR: refused in the files.
echo "### Refused in the settings files"
echo
echo "Kept in the secrets folder (\`SECRETS_DIR\`), never set in \`config.env\` or \`integrations.env\`:"
echo
echo "| Name | Description |"
echo "|---|---|"
awk '
  NF >= 5 && $5 == "secret" {
    desc = ""
    for (i = 6; i <= NF; i++) desc = (i == 6 ? $i : desc " " $i)
    if (desc == "") {
      print "make-reference.sh: SETTINGS_TABLE gives no description for \"" $1 "\"" > "/dev/stderr"
      bad = 1
    }
    gsub(/\|/, "\\|", desc)
    print "| `" $1 "` | " desc " |"
  }
  END { exit bad }
' <<<"$table"
echo

echo "### Not settings, but allowed in the files"
echo
echo "Exported to the programs eigenmatrix runs (docker, curl, openssl):"
sed -n '/^SETTINGS_PASSTHROUGH="/,/"$/p' "${CTL_FILES[@]}" | sed 's/^SETTINGS_PASSTHROUGH="//; s/"$//' | tr -s ' \n' '\n\n' | grep . \
  | awk '{ printf "%s`%s`", (n++ ? ", " : ""), $1 } END { print "." }'
echo
echo "The settings in the tables above are not exported to them: a program eigenmatrix runs is given what it needs explicitly."
echo
prefix="$(sed -n 's/^SETTINGS_LOCAL_PREFIX=\(.*\)$/\1/p' "${CTL_FILES[@]}")"
echo "Variables of your own, for use in other values, if their names start with \`$prefix\` (not exported either). Any other name is refused."
echo

# The kinds, from setting_value_ok.
echo "### Kinds of value"
echo
echo "| Kind | What the value must be |"
echo "|---|---|"
sed -n '/^setting_value_ok() {/,/^}/p' "${CTL_FILES[@]}" | awk '
  match($0, /^    [a-z0-9_|]+\)/) {
    k = substr($0, 5, RLENGTH - 5)
    if (k == "text|path|bridgelist|secret") {
      n = split(k, a, "|")
      for (i = 1; i <= n; i++) {
        if (a[i] == "secret") print "| secret | anything (not checked): a password of another system, which may be kept in the secrets folder instead of a settings file (`eigenmatrix secrets set`; see [security.md](security.md#secret-settings)) |"
        else print "| " a[i] " | anything (not checked) |"
      }
      next
    }
    if (match($0, /_WANT="[^"]*"/)) { w = substr($0, RSTART + 7, RLENGTH - 8); print "| " k " | " w " |" }
  }'
echo "| a\\|b\\|... | one of the values named |"
