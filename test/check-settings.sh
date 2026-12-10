#!/usr/bin/env bash
# The settings self-check: SETTINGS_TABLE in eigenmatrix must be the whole truth
# about the settings, and the example files and docs must agree with it.
#
#   test/check-settings.sh [<repository>]
#
# Prints one line per problem and exits 1 if there is any. Needs bash, grep,
# sed and awk; no Docker. The test suite runs it (scenario settings-check).
#
# What it checks, and why that is enough:
#  - eigenmatrix runs with 'set -u', so reading a variable that may be unset
#    either crashes (caught by any test that reaches it) or uses one of the
#    forms that tolerate it: ${NAME:-...}, ${NAME-...}, ${NAME:?...},
#    ${NAME:+...}, ${NAME:=...} and so on. Every such read in eigenmatrix's own
#    code must be of a declared name, or of one of the few INTERNAL variables
#    below. A new setting read the old way (FOO="${FOO:-default}") without a
#    row in the table fails here; with a row, a default of its own besides the
#    table's fails here too.
#  - Every declared entry in SETTINGS_TABLE (shown, advanced, hidden, secret)
#    has a non-empty description.
#  - Every declared setting is read somewhere (the bridge rows: through
#    bridge_var for each suffix), and every generated secret is declared.
#  - config.example.env and integrations.example.env offer exactly the
#    settings the table marks as offered (shown), each in its own
#    file, and nothing else (no advanced, hidden or undeclared settings); every
#    shown bridge has its on/off line and every shown bridge suffix one example.
#  - Every NAME=value written in README.md and docs/ names something
#    eigenmatrix accepts.
#  - docs/reference.md is exactly what test/make-reference.sh prints from
#    eigenmatrix's help text and this table, so the page cannot drift from
#    the tool.
set -euo pipefail

REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CTL="$REPO/eigenmatrix"
CTL_FILES=("$CTL")
if [ -d "$REPO/lib" ]; then
  for _lf in "$REPO"/lib/[0-9][0-9]-*.sh; do [ -f "$_lf" ] && CTL_FILES+=("$_lf"); done
fi
PROBLEMS=0
problem() { echo "settings check: $*"; PROBLEMS=$((PROBLEMS + 1)); }
# A loop reads a process substitution: whether that worked is asked after
# the loop (fed), so that a check that could not look does not pass. A grep
# that finds nothing (1) is no failure (grep_ok).
fed() { wait "$!" || problem "$1 could not be read (exit $?)"; }
grep_ok() { grep "$@" || [ $? = 1 ]; }

# Variables eigenmatrix reads although they may be unset, which are not
# settings:
#   EIGENMATRIX_CONFIG, EIGENMATRIX_INTEGRATIONS  from the environment: which
#                     files to read (see 'eigenmatrix help')
#   EIGENMATRIX_MANIFEST  from the environment: path to components.lock (tests
#                     point it at a local manifest)
#   EIGENMATRIX_RELEASE   from the environment: path to release.json (tests
#                     point mutated script copies at the repo's release.json)
#   EIGENMATRIX_TOPOLOGIES  from the environment: path to topologies.json (tests
#                     point at a local topology registry)
#   SUDO_UID, SUDO_GID  set by sudo; used to pick RUN_UID/RUN_GID as root
#   MEDIA_ADDR        the call media address, found by a function (doctor)
#   RELAY_FROM        where the running relay got its address (status, doctor)
#   PG_TOOLS_IMAGE    the client image for an external database server
#   API_SECRET        a password handed to a single admin API call
#   EIGENMATRIX_APPDATA_BACKUP_CONFIG  from the environment: where Unraid's Appdata
#                     Backup plugin keeps its settings (doctor reads them; tests
#                     point it at sample files)
#   EIGENMATRIX_UNRAID_SHARES  from the environment: where Unraid keeps each
#                     share's settings (doctor reads their export settings;
#                     tests point it at sample files)
#   EIGENMATRIX_SYSFS, EIGENMATRIX_PROC_SWAPS  from the environment: where sysfs
#                     and the list of swap areas are (doctor's disk encryption
#                     section reads them; tests point them at a fake tree)
#   EIGENMATRIX_HW_ROOT  from the environment: root directory containing proc/
#                     and sys/fs/cgroup/ for hardware detection tests
#   EIGENMATRIX_LOCK_FD, EIGENMATRIX_RELAUNCHED, EIGENMATRIX_SAID  from the
#                     environment of a run eigenmatrix started again itself
#                     (relaunch), holding the lock
#   EIGENMATRIX_SELINUX_ENFORCE  from the environment: the file that says
#                     whether SELinux is enforcing (tests point it at a sample)
#   EIGENMATRIX_NO_TUI    from the environment: suppress launching the TUI
#                     when eigenmatrix is run with no arguments
#   BASH_VERSINFO, BASH_VERSION  bash's own, checked before anything else
#   DOCKER_HOST       from the environment: where Docker is (a daemon on
#                     another machine is refused)
INTERNAL="EIGENMATRIX_CONFIG EIGENMATRIX_INTEGRATIONS EIGENMATRIX_MANIFEST EIGENMATRIX_RELEASE EIGENMATRIX_TOPOLOGIES EIGENMATRIX_NO_TUI SUDO_UID SUDO_GID MEDIA_ADDR RELAY_FROM PG_TOOLS_IMAGE API_SECRET EIGENMATRIX_APPDATA_BACKUP_CONFIG EIGENMATRIX_UNRAID_SHARES EIGENMATRIX_SYSFS EIGENMATRIX_PROC_SWAPS EIGENMATRIX_HW_ROOT EIGENMATRIX_LOCK_FD EIGENMATRIX_RELAUNCHED EIGENMATRIX_SAID EIGENMATRIX_SELINUX_ENFORCE BASH_VERSINFO BASH_VERSION DOCKER_HOST"
# NAME= written in the docs that is deliberately not a setting: the typos the
# docs use to show what happens with one.
DOC_TYPOS="BRIDGE_WHATSAP ENABLE_FEDERATON"

# ------------------------------------------------------------ the table ----

declare -A FILE=() KIND=() DEF=() USE=() DESC=()
SETTINGS=()      # shown, advanced and hidden, in table order
PASSTHROUGH=""
while read -r name file kind def use desc; do
  case "$name" in ''|'#'*) continue ;; esac
  if [ "$use" = passthrough ]; then PASSTHROUGH="$PASSTHROUGH $name"; continue; fi
  [ -z "${USE[$name]+x}" ] || problem "$name is declared twice"
  FILE[$name]="$file"; KIND[$name]="$kind"; USE[$name]="$use"; DESC[$name]="$desc"
  [ "$def" = - ] && DEF[$name]="" || DEF[$name]="$def"
  [ -n "$desc" ] || problem "$name has no description in SETTINGS_TABLE"
  case "$use" in
    shown|advanced|hidden) SETTINGS+=("$name") ;;
    secret) ;;
    *) problem "$name has an unknown use '$use'" ;;
  esac
done < <("$CTL" settings)
fed "the table (eigenmatrix settings)"
[ "${#SETTINGS[@]}" -gt 0 ] || { problem "'eigenmatrix settings' listed no settings"; exit 1; }

KNOWN_BRIDGES="$(sed -n 's/^KNOWN_BRIDGES="\(.*\)"$/\1/p' "$CTL")"
[ -n "$KNOWN_BRIDGES" ] || problem "KNOWN_BRIDGES not found in eigenmatrix"
BRIDGE_KEYS=""
for b in $KNOWN_BRIDGES; do u="${b^^}"; BRIDGE_KEYS="$BRIDGE_KEYS BRIDGE_${u//-/_}"; done
# The bridge rows: BRIDGE_<NAME> and BRIDGE_<NAME>_<SUFFIX>, as declared.
SUFFIXES=""
read -r first_key _ <<<"$BRIDGE_KEYS"
for name in "${SETTINGS[@]}"; do
  case "$name" in "${first_key}_"*) SUFFIXES="$SUFFIXES ${name#"${first_key}"_}" ;; esac
done
is_family() { # <name>: one of the expanded bridge rows?
  local k s
  for k in $BRIDGE_KEYS; do
    [ "$1" = "$k" ] && return 0
    for s in $SUFFIXES; do [ "$1" = "${k}_$s" ] && return 0; done
  done
  return 1
}

# ------------------------------------------------------ eigenmatrix's code ----

# eigenmatrix without comment lines, the table itself, and the bodies of quoted
# here-documents (scripts and files written for the containers, which
# eigenmatrix does not expand). Line numbers are kept.
code() {
  awk '
    skip_table { if ($0 ~ /^'"'"'$/) skip_table = 0; next }
    /^SETTINGS_TABLE='"'"'/ { skip_table = 1; next }
    heredoc != "" { t = $0; sub(/^\t+/, "", t); if (t == heredoc) heredoc = ""; next }
    /^[[:space:]]*#/ { next }
    {
      print NR ": " $0
      if (match($0, /<<-?[[:space:]]*['"'"'"\\][A-Za-z_]+/)) {
        h = substr($0, RSTART, RLENGTH); sub(/^<<-?[[:space:]]*['"'"'"\\]/, "", h); heredoc = h
      }
    }' "${CTL_FILES[@]}"
}
CODE="$(code)"

# Reads that tolerate an unset variable: declared or internal names only.
while IFS= read -r name; do
  [ -n "${USE[$name]+x}" ] && continue
  case " $INTERNAL " in *" $name "*) continue ;; esac
  problem "eigenmatrix reads $name as a possibly unset variable, but it is not declared in SETTINGS_TABLE (line $(grep -m1 -E "\\\$\{$name(:?[-?=+])" <<<"$CODE" | cut -d: -f1))"
done < <(grep_ok -oE '(^|[^\\])\$\{[A-Z][A-Z0-9_]*:?[-?=+]' <<<"$CODE" | sed -E 's/^.?\$\{//; s/:?[-?=+]$//' | sort -u)
fed "the reads of possibly unset variables"

# A declared setting with a default of its own outside the table.
while IFS= read -r line; do
  [[ $line =~ ([A-Z][A-Z0-9_]*)=\"\$\{([A-Z][A-Z0-9_]*):-[^\$\}] ]] || continue
  name="${BASH_REMATCH[1]}"
  [ "$name" = "${BASH_REMATCH[2]}" ] && [ -n "${DEF[$name]:-}" ] || continue
  problem "$name gets a default in eigenmatrix's code as well as in SETTINGS_TABLE (line ${line%%:*}); keep the one in the table"
done < <(grep_ok -E '[A-Z][A-Z0-9_]*="\$\{[A-Z][A-Z0-9_]*:-' <<<"$CODE")
fed "the defaults in the code"

# Every declared setting is read.
for name in "${SETTINGS[@]}"; do
  is_family "$name" && continue
  grep -qE "\\\$\{?$name([^A-Za-z0-9_]|\$)" <<<"$CODE" || problem "$name is declared but eigenmatrix never reads it"
done
for s in $SUFFIXES; do
  grep -qE "bridge_var \"[^\"]*\" $s([^A-Za-z0-9_]|\$)" <<<"$CODE" \
    || problem "BRIDGE_<NAME>_$s is declared but eigenmatrix never reads it (no bridge_var ... $s)"
done
grep -qE '"BRIDGE_\$\{[a-z_]+//-/_\}"' <<<"$CODE" || problem "BRIDGE_<NAME> is declared but its reading in load_config was not found"

# Generated secrets and the iMessage settings are declared as what they are.
written="$(grep -oE '(add_secret|set_secret) [A-Z][A-Z0-9_]+|echo "[A-Z][A-Z0-9_]+=\$\((rand|openssl)' <<<"$CODE" \
  | sed -E 's/^(add_secret|set_secret) //; s/^echo "//; s/=.*//' | sort -u)"
for name in $written; do
  [ "${USE[$name]:-}" = secret ] || problem "eigenmatrix generates the secret $name, but SETTINGS_TABLE does not declare it as one"
done
for name in "${!USE[@]}"; do
  [ "${USE[$name]}" = secret ] || continue
  # (One of the kind 'secret' is not generated: 'eigenmatrix secrets set'
  # writes it, as any setting of that kind.)
  [ "${KIND[$name]}" != secret ] || continue
  grep -qx "$name" <<<"$written" || problem "$name is declared as a generated secret, but eigenmatrix never writes it"
done
for name in $(sed -n 's/^IMESSAGE_SETTINGS="\(.*\)"$/\1/p' "${CTL_FILES[@]}"); do
  [ "${FILE[$name]:-}" = integrations ] || problem "IMESSAGE_SETTINGS names $name, which is not a declared integrations setting"
done

# -------------------------------------------------------- example files ----

# The names an example file offers: NAME= lines, commented out or not.
offered() { sed -nE 's/^#?[[:space:]]?([A-Za-z_][A-Za-z0-9_]*)=.*/\1/p' "$1" | sort -u; }
check_example() { # <file> <server|integrations>
  local f="$REPO/$1" want="$2" name found s k
  found=" $(offered "$f" | xargs) "
  for name in $found; do
    if [ -z "${USE[$name]+x}" ]; then problem "$1 offers $name, which is not declared in SETTINGS_TABLE"; continue; fi
    case "${USE[$name]}" in
      shown) ;;
      *) problem "$1 offers $name, which SETTINGS_TABLE marks as ${USE[$name]}" ;;
    esac
    [ "${FILE[$name]}" = "$want" ] || problem "$1 offers $name, which belongs in the ${FILE[$name]} file"
  done
  for name in "${SETTINGS[@]}"; do
    [ "${FILE[$name]}" = "$want" ] || continue
    case "${USE[$name]}" in shown) ;; *) continue ;; esac
    is_family "$name" && continue
    case "$found" in *" $name "*) ;; *) problem "$1 does not offer $name (declared ${USE[$name]} in SETTINGS_TABLE)" ;; esac
  done
  [ "$want" = integrations ] || return 0
  for k in $BRIDGE_KEYS; do
    [ "${USE[$k]}" = shown ] || continue
    case "$found" in *" $k "*) ;; *) problem "$1 has no on/off line for $k" ;; esac
  done
  for s in $SUFFIXES; do
    [ "${USE[${first_key}_$s]}" = shown ] || continue
    case "$found" in *_"$s "*) ;; *) problem "$1 has no example of BRIDGE_<NAME>_$s" ;; esac
  done
}
check_example config.example.env server
check_example integrations.example.env integrations

# ----------------------------------------------------------------- docs ----

while IFS=: read -r file name; do
  case " $DOC_TYPOS $PASSTHROUGH EIGENMATRIX_CONFIG EIGENMATRIX_INTEGRATIONS EIGENMATRIX_NO_TUI EIGENMATRIX_TUI_NO_MOUSE EIGENMATRIX_TUI_VERBOSE " in *" $name "*) continue ;; esac
  case "$name" in LOCAL_*) continue ;; esac
  case "${USE[$name]:-}" in
    shown|advanced|hidden) ;;
    '') problem "${file#"$REPO"/} sets $name, which eigenmatrix does not know" ;;
    *) problem "${file#"$REPO"/} sets $name, which is ${USE[$name]} (refused in the settings files)" ;;
  esac
done < <(grep_ok -roE '\b[A-Z][A-Z0-9]*(_[A-Z0-9]+)+=' "$REPO/README.md" "$REPO/docs" --include='*.md' | sed 's/=$//' | sort -u)
fed "the NAME= in the docs"

# ------------------------------------------------------ the reference ----

# docs/reference.md is made from eigenmatrix by make-reference.sh, next to this
# script, and must be exactly what it prints.
REFERENCE="$REPO/docs/reference.md"
MAKE_REFERENCE="$(dirname "${BASH_SOURCE[0]}")/make-reference.sh"
if [ ! -f "$REFERENCE" ]; then
  problem "docs/reference.md is missing; make it with: test/make-reference.sh > docs/reference.md"
elif ! generated="$("$MAKE_REFERENCE" "$REPO")"; then
  problem "test/make-reference.sh failed, so docs/reference.md could not be compared"
elif [ "$generated" != "$(cat "$REFERENCE")" ]; then
  problem "docs/reference.md differs from what test/make-reference.sh prints from eigenmatrix's help text and SETTINGS_TABLE; make it again: test/make-reference.sh > docs/reference.md"
fi

# ---------------------------------------------------- release metadata ----

EM_VERSION="$(sed -n 's/^EIGENMATRIX_VERSION=//p' "${CTL_FILES[@]}" | head -1)"
BK_FORMAT="$(sed -n 's/^BACKUP_FORMAT=\([0-9][0-9]*\).*/\1/p' "${CTL_FILES[@]}" | head -1)"
RELEASE_JSON="$REPO/release.json"
COMPONENTS_LOCK="$REPO/components.lock"

if [ -z "$EM_VERSION" ]; then
  problem "EIGENMATRIX_VERSION not found in eigenmatrix"
elif [ -z "$BK_FORMAT" ]; then
  problem "BACKUP_FORMAT not found in eigenmatrix"
fi

if [ ! -f "$RELEASE_JSON" ] || [ -L "$RELEASE_JSON" ]; then
  problem "release.json is missing or a symbolic link"
else
  rel_ver=""; rel_bf=""
  if command -v python3 >/dev/null 2>&1; then
    if ! rel_out="$(python3 - "$RELEASE_JSON" <<'PY'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    d = json.load(fh)
if not isinstance(d, dict):
    raise ValueError("top-level JSON must be an object")
print(d.get("version", ""))
print(d.get("backup_format", ""))
PY
    )"; then
      problem "release.json is not valid JSON"
    else
      rel_ver="$(sed -n '1p' <<<"$rel_out")"
      rel_bf="$(sed -n '2p' <<<"$rel_out")"
    fi
  elif command -v jq >/dev/null 2>&1; then
    if ! rel_out="$(jq -r '(.version // ""), (.backup_format // "")' "$RELEASE_JSON" 2>/dev/null)"; then
      problem "release.json is not valid JSON"
    else
      rel_ver="$(sed -n '1p' <<<"$rel_out")"
      rel_bf="$(sed -n '2p' <<<"$rel_out")"
    fi
  else
    rel_ver="$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$RELEASE_JSON" | head -1)"
    rel_bf="$(sed -n 's/^[[:space:]]*"backup_format"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$RELEASE_JSON" | head -1)"
  fi
  if [ -n "$EM_VERSION" ] && [ -n "$rel_ver" ] && [ "$rel_ver" != "$EM_VERSION" ]; then
    problem "release.json version ($rel_ver) does not match EIGENMATRIX_VERSION ($EM_VERSION)"
  elif [ -n "$EM_VERSION" ] && [ -z "$rel_ver" ]; then
    problem "release.json does not declare top-level version"
  fi
  if [ -n "$BK_FORMAT" ] && [ -n "$rel_bf" ] && [ "$rel_bf" != "$BK_FORMAT" ]; then
    problem "release.json backup_format ($rel_bf) does not match BACKUP_FORMAT ($BK_FORMAT)"
  elif [ -n "$BK_FORMAT" ] && [ -z "$rel_bf" ]; then
    problem "release.json does not declare top-level backup_format"
  fi
fi

if [ ! -f "$COMPONENTS_LOCK" ] || [ -L "$COMPONENTS_LOCK" ]; then
  problem "components.lock is missing or a symbolic link"
else
  man_rel="$(sed -n 's/^# *release=//p' "$COMPONENTS_LOCK" | head -1)"
  if [ -n "$EM_VERSION" ] && [ "$man_rel" != "$EM_VERSION" ]; then
    problem "components.lock release (${man_rel:-missing}) does not match EIGENMATRIX_VERSION ($EM_VERSION)"
  fi
fi

TOPOLOGIES_JSON="$REPO/topologies.json"
if [ ! -f "$TOPOLOGIES_JSON" ] || [ -L "$TOPOLOGIES_JSON" ]; then
  problem "topologies.json is missing or a symbolic link"
else
  if command -v python3 >/dev/null 2>&1; then
    topo_err="$(python3 - "$TOPOLOGIES_JSON" <<'PY' 2>&1
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    d = json.load(fh)
if not isinstance(d, dict):
    raise ValueError("top-level JSON must be an object")
if d.get("schema") != 1:
    raise ValueError(f"schema must be 1 (got {d.get('schema')!r})")
for k in ("registry_revision", "min_synapse_version"):
    if not isinstance(d.get(k), str) or not d[k]:
        raise ValueError(f"missing or empty {k}")
roles = d.get("worker_roles")
want_roles = {"generic", "client", "federation_reader", "federation_sender", "event_persister", "media", "appservice", "background"}
if not isinstance(roles, dict) or set(roles.keys()) != want_roles:
    raise ValueError(f"worker_roles mismatch: got {sorted(roles.keys()) if isinstance(roles, dict) else type(roles)}")
presets = d.get("presets")
if not isinstance(presets, list):
    raise ValueError("presets must be a list")
want_presets = ["standard", "lightweight", "client", "federation", "media", "bridge", "balanced", "high-throughput", "custom"]
got_ids = [p.get("id") for p in presets if isinstance(p, dict)]
if got_ids != want_presets:
    raise ValueError(f"presets mismatch: expected {want_presets}, got {got_ids}")
req_meta = {"id", "name", "summary", "intended_workload", "requires_redis", "roles", "stream_writers",
            "db_cp_min", "db_cp_max", "est_ram_mib_min", "est_ram_mib_max", "est_cpu_cores",
            "min_host_ram_mib", "min_host_cpus", "benefits", "bottlenecks", "tradeoffs",
            "unsuitable_when", "scaling_paths", "migration_notes"}
single_writers = {"typing", "to_device", "account_data", "presence", "push_rules"}
non_http_bg_forbidden = {"typing", "to_device", "push_rules", "receipts"}
for p in presets:
    missing = req_meta - set(p.keys())
    if missing:
        raise ValueError(f"preset {p.get('id')} missing keys: {sorted(missing)}")
    if set(p["roles"].keys()) != want_roles:
        raise ValueError(f"preset {p['id']} roles keys mismatch")
    for sw_k, sw_v in p["stream_writers"].items():
        if not isinstance(sw_v, list) or len(sw_v) == 0:
            raise ValueError(f"preset {p['id']} stream_writers.{sw_k} must be non-empty list")
        if sw_k in single_writers and len(sw_v) != 1:
            raise ValueError(f"preset {p['id']} single-writer stream {sw_k} has {len(sw_v)} writers")
        if sw_k in non_http_bg_forbidden and "background_worker" in sw_v:
            raise ValueError(f"preset {p['id']} must not assign direct-write stream {sw_k} to non-HTTP background_worker")
        if sw_k == "quarantined_media_changes" and "media_repository" in sw_v:
            raise ValueError(f"preset {p['id']} must not assign quarantined_media_changes to media_repository (Admin API runs on main)")
PY
    )" || problem "topologies.json validation failed: $topo_err"
  elif command -v jq >/dev/null 2>&1; then
    if ! jq -e '.schema == 1 and (.registry_revision | length > 0) and ([.presets[].id] == ["standard","lightweight","client","federation","media","bridge","balanced","high-throughput","custom"])' "$TOPOLOGIES_JSON" >/dev/null 2>&1; then
      problem "topologies.json failed schema or preset validation"
    fi
  fi
fi

if [ "$PROBLEMS" = 0 ]; then
  echo "settings check: ok (${#SETTINGS[@]} settings; eigenmatrix's code, both example files, the docs, docs/reference.md, release.json, components.lock and topologies.json agree)"
fi
[ "$PROBLEMS" = 0 ]
