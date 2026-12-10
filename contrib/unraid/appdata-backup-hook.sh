#!/usr/bin/env bash
# Eigenmatrix's hook for Unraid's "Appdata Backup" plugin (appdata.backup).
#
# Set this file, at its full path, as two of the plugin's scripts (Settings,
# Appdata Backup, Custom scripts):
#
#   Pre-backup script            runs 'eigenmatrix backup' into the backup set
#                                the plugin is writing, in a folder 'matrix'
#   Pre-container-backup script  answers "skip" (exit 2) for this stack's
#                                containers (its COMPOSE_PROJECT), so the
#                                plugin neither stops nor archives them; any
#                                other container is left to the plugin as
#                                before
#
# One archive per plugin run, that 'eigenmatrix restore' rebuilds a server
# from: live (nothing of the stack stops, but for seconds a bridge whose
# database is a file), or coordinated with BACKUP_COORDINATED=true in
# config.env (docs/backups.md#live-or-coordinated). A coordinated backup stops and starts
# the stack's services itself, within the pre-backup step, which the plugin
# runs to its end before it stops any container; it never stops this
# stack's, so the two never handle the same container.
# See docs/unraid.md#backups.
#
# The plugin calls the script with the step's name first: 'pre-backup' and the
# backup set's folder, 'pre-container' and a container's name. In any other
# slot it does nothing. It never answers 2 to 'pre-backup': there, 2 would
# make the plugin skip every container's backup.
#
# Which server: the eigenmatrix two folders up from this file, with its
# config.env, unless EIGENMATRIX or EIGENMATRIX_CONFIG say otherwise. The plugin
# passes no environment of its own, so to use other ones, copy this file
# outside the repository and set them in the two lines below.
EIGENMATRIX="${EIGENMATRIX:-}"
EIGENMATRIX_CONFIG="${EIGENMATRIX_CONFIG:-}"

set -u
umask 077   # the archive and its checksum files are private
here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
[ -n "$EIGENMATRIX" ] || EIGENMATRIX="$here/../../eigenmatrix"
[ -n "$EIGENMATRIX_CONFIG" ] || EIGENMATRIX_CONFIG="$(dirname "$EIGENMATRIX")/config.env"
export EIGENMATRIX_CONFIG
step="${1:-}" arg="${2:-}"

say() { echo "eigenmatrix hook: $*"; }

# An Unraid notification, when there is a way to send one. EIGENMATRIX_NOTIFY
# names another program to call instead (the tests use one of their own, so
# that a test run sends no real notification).
notify() { # <normal|alert> <subject> <message>
  local n="${EIGENMATRIX_NOTIFY:-/usr/local/emhttp/webGui/scripts/notify}"
  [ -x "$n" ] || return 0
  "$n" -e "eigenmatrix" -i "$1" -s "$2" -d "$3" >/dev/null 2>&1 || true
}

# A setting as eigenmatrix reads it: from config.env (and integrations.env,
# which may not set it), or eigenmatrix's default.
setting() { # <NAME>
  local v integrations
  integrations="${EIGENMATRIX_INTEGRATIONS:-$(dirname "$EIGENMATRIX_CONFIG")/integrations.env}"
  [ -f "$EIGENMATRIX_CONFIG" ] || return 1
  # shellcheck disable=SC1090
  v="$(set +u -a; . "$EIGENMATRIX_CONFIG" >/dev/null 2>&1; [ ! -f "$integrations" ] || . "$integrations" >/dev/null 2>&1; echo "${!1:-}")"
  [ -n "$v" ] || v="$("$EIGENMATRIX" settings 2>/dev/null | awk -v n="$1" '$1 == n { print $4 }')"
  [ -n "$v" ] && echo "$v"
}

# The server's folder, DATA_DIR, as eigenmatrix makes it whole: a relative one
# is in eigenmatrix's folder; no trailing slash, '.' or '..'.
data_dir() {
  local d
  d="$(setting DATA_DIR)" || return 1
  case "$d" in /*) ;; *) d="$(cd "$(dirname "$EIGENMATRIX")" && pwd)/${d#./}" ;; esac
  realpath -ms -- "$d"
}

# Is <dir> the folder <data dir>, also by another name: a link, or Unraid's
# /mnt/user and /mnt/cache views of one folder (which have file numbers of
# their own: a file made in one shows up in the other)? As eigenmatrix decides
# whose a running server is (its same_folder).
same_folder() { # <dir> <data dir>
  local d="${1%/}" probe r=1
  [ "$d" != "$2" ] || return 0
  [ -n "$d" ] && [ -d "$d" ] && [ -d "$2" ] || return 1
  [ ! "$d" -ef "$2" ] || return 0
  probe="$(mktemp "$2/.eigenmatrix-same-folder.XXXXXX" 2>/dev/null)" || return 1
  [ ! -e "$d/${probe##*/}" ] || r=0
  rm -f -- "$probe"
  return "$r"
}

case "$step" in
  pre-container)
    p="$(setting COMPOSE_PROJECT)" && dd="$(data_dir)" || { say "cannot read $EIGENMATRIX_CONFIG; leaving $arg to the plugin"; exit 0; }
    labels="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}|{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$arg" 2>/dev/null)" || exit 0
    [ "${labels%%|*}" = "$p" ] || exit 0
    # A container of this name made from another folder (or from one Docker
    # did not record) is another server's: 'eigenmatrix backup' refused to take
    # it for this one's (its error, in the pre-backup step and its
    # notification, says so). It is skipped all the same: the plugin would
    # stop that server's containers one by one, every run.
    dir="${labels#*|}"
    if [ -z "$dir" ] || ! same_folder "$dir" "$dd"; then
      say "$arg has the Matrix stack's name '$p' (COMPOSE_PROJECT), but was made from another folder (${dir:-one Docker did not record}), not this server's DATA_DIR ($dd): it is another server's. Not stopped or archived here (that would stop that server), and 'eigenmatrix backup' does not save it either. See docs/setup.md#more-than-one-server-on-one-machine"
      exit 2
    fi
    say "$arg is part of the Matrix stack '$p': not stopped or archived here, 'eigenmatrix backup' saves it"
    exit 2 ;;

  pre-backup)
    [ -n "$arg" ] && [ -d "$arg" ] || { say "no backup folder given"; exit 1; }
    out="$arg/matrix"
    say "eigenmatrix backup --output $out"
    rc=0; log="$("$EIGENMATRIX" backup --output "$out" 2>&1)" || rc=$?
    # 3: the backup is written, but a service it stopped (all that write, in
    # a coordinated one; a bridge whose database is a file, in a live one)
    # is not ready again. The archive is good; the server needs a look.
    if [ "$rc" = 0 ] || [ "$rc" = 3 ]; then
      echo "$log"
      # Plain (.tar.gz) and encrypted (.tar.gz.age) archives alike: the sums
      # let a copy be checked without eigenmatrix, and without the key.
      ( cd "$out" && shopt -s nullglob && files=(matrix-backup-*.tar.gz matrix-backup-*.tar.gz.age) \
        && [ ${#files[@]} -gt 0 ] && sha256sum "${files[@]}" > SHA256SUMS ) || say "could not write $out/SHA256SUMS"
      case "$log" in
        *"it is not encrypted"*) say "this archive is not encrypted and holds every secret of the server; 'eigenmatrix backup-key create' turns encryption on (docs/backups.md)" ;;
        *"encrypted to"*) say "this archive is encrypted; only its private key opens it" ;;
      esac
      [ "$rc" = 3 ] || exit 0
      say "the backup is written, but a Matrix service it stopped is not ready again"
      why="$(echo "$log" | grep -E '^(not ready|error:)' | tr '\n"' " \047" | cut -c1-1500)"
      notify alert "Matrix service not back after the backup" "eigenmatrix backup in the Appdata Backup run wrote its archive, but a service it stopped is not ready again: $why"
      exit 1
    fi
    echo "$log"
    say "eigenmatrix backup FAILED; this plugin run has no backup of the Matrix server"
    # The whole error (it says why: another server with this name, say), on
    # one line and without double quotes: Unraid keeps the text in a file of
    # name="value" lines, which a quote or a line break would cut short.
    why="$(echo "$log" | sed -n '/^error:/,$p' | tr '\n"' " \047" | cut -c1-1500)"
    [ -n "$why" ] || why="see the plugin's debug log"
    notify alert "Matrix backup failed" "eigenmatrix backup failed in the Appdata Backup run: $why"
    exit 1 ;;

  *) exit 0 ;;
esac
