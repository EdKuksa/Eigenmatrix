# shellcheck shell=bash
# --------------------------------------------------------------- backups ----
#
# A backup is one archive, matrix-backup-<UTC time>.tar.gz (encrypted with
# age: matrix-backup-<UTC time>.tar.gz.age, see "keys" above):
#   manifest.txt      what is in it and where it came from
#   config.env        a copy of the config file at the time
#   integrations.env  a copy of the integrations file, if there is one
#   custom/           custom/ (next to the config file), if there is one: the
#                     custom files and custom/element-assets
#   db/synapse.dump   the homeserver's database (pg_dump custom format)
#   db/mas.dump       with AUTH=mas: the sign-in service's database
#   db/bridge_*.dump  each bridge's database
#   secrets/          the secrets folder (SECRETS_DIR, wherever it is): every
#                     secret, the signing key, the webhook service's key, the
#                     registrations, the secret settings kept there and each
#                     bridge's config and registration (bridges/<name>/)
#   secrets.age       instead, when the secrets are kept encrypted (see "the
#                     secrets store"): the store as it is on disk, so the
#                     archive holds no readable secret of the folder. The
#                     archive is then always encrypted: to the backup keys,
#                     else to the keys of the store, as the bridges' files,
#                     config.env and the database hold secrets too
#   versions.lock, synapse/, bridges/   as they are in DATA_DIR (synapse/: the
#                     media store and the generated config; bridges/: what
#                     each bridge keeps in its own folder, logs left out)
# The database files themselves (postgres/) are never copied: a copy taken
# while the server runs may not restore, a dump always does. Everything else
# in DATA_DIR is generated from config.env and is rebuilt on restore.
# Calls: the LiveKit key and secret and the application service tokens are in
# the secrets folder, so a restored server keeps them; calls/ is generated.
# Calls in progress are not saved: the media server and its authorisation
# service keep their state in memory only.

BACKUP_FORMAT=1         # what an archive written now is, and the one restore reads
BACKUP_HAS_STORE=0      # it holds secrets.age (the store), not secrets/
BACKUP_CALLER=backup   # or "update", for the backup update takes (see backup_hint)

# For an external server: the client image to use. pg_dump refuses to dump a
# server newer than itself, and a newer one writes settings an older server
# does not know into the dump (transaction_timeout, from 17), which its
# pg_restore then fails on: the client follows the server's major version.
pg_tools_image() {
  [ "$DATABASE" = external ] || return 0
  [ -z "$PG_TOOLS_IMAGE" ] || return 0
  local num major have
  num="$(db_catalog -tAc 'SHOW server_version_num' 2>&1)" || { warn "cannot connect to PostgreSQL at $DB_HOST:$DB_PORT: $(db_error "$num")"; return 1; }
  num="${num//[!0-9]/}"; major=$((num / 10000))
  have="$(oneoff "$POSTGRES_IMAGE" --network none --entrypoint pg_dump -- --version | sed 's/[^0-9]*\([0-9]*\).*/\1/')"
  if [ "$major" != "${have:-0}" ]; then
    PG_TOOLS_IMAGE="postgres:$major-alpine"
    info "the database server runs PostgreSQL $major; using $PG_TOOLS_IMAGE for pg_dump and pg_restore"
    docker image inspect "$PG_TOOLS_IMAGE" >/dev/null 2>&1 || docker pull -q "$PG_TOOLS_IMAGE" >/dev/null || { warn "could not pull $PG_TOOLS_IMAGE"; return 1; }
  else
    PG_TOOLS_IMAGE="$POSTGRES_IMAGE"
  fi
}

db_exists() { [ "$(db_catalog -tAc "SELECT 1 FROM pg_database WHERE datname = $(sql_str "$1")")" = 1 ]; }

bridge_folders() { # every bridge that has a folder, switched on or off
  local d
  for d in "$SECRETS_DIR"/bridges/*/ "$DATA_DIR"/bridges/*/; do [ -d "$d" ] && basename "$d"; done | sort -u
  return 0
}

db_ready() { # the database server accepts connections (the real server, not initdb's)
  if [ "$DATABASE" = bundled ]; then
    compose exec -T postgres pg_isready -q -h 127.0.0.1 -U "$DB_ADMIN_USER" >/dev/null 2>&1
  else
    db_psql -tAc 'SELECT 1' >/dev/null 2>&1
  fi
}

BK_DB_LINES=""   # the manifest's database.<part> lines, from cmd_backup
BK_CUSTOM=no     # the manifest's custom= line: whether the archive holds custom/
backup_manifest() { # <databases> <media included: 1/0> <coordinated: 1/0>
  local commit; commit="$(tool_commit)"; commit="${commit:-unknown}"
  echo "# Written by 'eigenmatrix backup'. Restore with: eigenmatrix restore <this archive>"
  echo "format=$BACKUP_FORMAT"
  if [ "$BACKUP_HAS_STORE" = 1 ]; then
    echo "secrets=store"
    echo "secrets_keys=$(store_recipients | words)"
  fi
  echo "created=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "server_name=$MATRIX_SERVER_NAME"
  echo "homeserver=$HOMESERVER"
  echo "database=$DATABASE"
  [ "$AUTH" != mas ] || echo "auth=mas"
  if postgres_needed; then
    echo "postgres_server=$(db_catalog -tAc 'SHOW server_version' | tr -d '\r')"
  fi
  echo "databases=$1"
  # Each dump's part, database and owner (restore takes a dump by its part,
  # into the names and roles of the server it restores to).
  [ -z "$BK_DB_LINES" ] || printf '%s\n' "$BK_DB_LINES"
  if hs_is_rust; then echo "media=embedded"
  elif [ "$2" = 1 ]; then echo "media=included"; else echo "media=excluded"; fi
  # What it takes unpacked (bytes, files): restore checks its room by them,
  # the media where the media goes, the rest next to DATA_DIR, and the
  # databases' size for the database made from the dumps.
  echo "size_databases=$BK_SIZE_DATABASES"
  echo "size_data=$BK_SIZE_DATA"
  echo "files_data=$BK_FILES_DATA"
  # (The media's as measured before anything stopped: an estimate, for the
  # room a restore needs. What the archive holds of it: media.taken, its
  # last member.)
  if hs_is_synapse && [ "$2" = 1 ]; then echo "size_media_estimate=$BK_SIZE_MEDIA"; echo "files_media_estimate=$BK_ENTRIES_MEDIA"; fi
  # Where the media was (for information: an archive holds it under the same
  # names either way, and a restore puts it where the restoring host's
  # MEDIA_DIR is).
  if [ "$MEDIA_SEPARATE" = 1 ]; then echo "media_location=separate"; else echo "media_location=in-data"; fi
  # How the media was taken: while the server ran, or, coordinated, as
  # the uploads, other servers' media and link previews archived once the
  # services ran again, the rest while stopped.
  if hs_is_synapse && [ "$2" != 0 ]; then
    if [ "$3" = 1 ]; then echo "media_taken=after-stopped"; else echo "media_taken=while-running"; fi
  fi
  if [ "$3" = 1 ]; then echo "coordinated=yes"; else echo "coordinated=no"; fi
  echo "custom=$BK_CUSTOM"
  echo "eigenmatrix_version=$EIGENMATRIX_VERSION"
  echo "eigenmatrix_commit=$commit"
  # (Also the services a coordinated backup has stopped.)
  compose ps -a --format '{{.Service}}={{.Image}}' | sed 's/^/image./'
}

backup_archives() { # <directory>: its archives, plain and encrypted, oldest first
  local f
  # The names differ only in the time and the ending, so sorting them sorts
  # by time whatever mix of the two kinds there is.
  for f in "$1"/matrix-backup-*.tar.gz "$1"/matrix-backup-*.tar.gz.age; do [ -f "$f" ] && echo "$f"; done | LC_ALL=C sort
}

backup_prune() { # <directory> <archives to keep>
  local n i all=()
  mapfile -t all < <(backup_archives "$1")
  n=$(( ${#all[@]} - $2 ))
  for ((i = 0; i < n; i++)); do
    info "removing old backup $(basename "${all[i]}") (BACKUP_KEEP=$2)"
    rm -f "${all[i]}" "${all[i]}.sha256"
  done
}

# The record of backups, DATA_DIR/backup.last: the last backup made (ok_*)
# and the last that failed (failed_*), as name=value lines; last= says which
# of the two came last. Every backup
# writes it, whatever its folder (--output, the Unraid hook, the one
# 'update' takes); status and doctor read it. It belongs to the host, not to
# an archive: no archive holds it, and restore keeps it.
backup_record_get() { # <name>: its value, or nothing
  [ -r "$BACKUP_RECORD" ] || return 0
  sed -n "s/^$1=//p" "$BACKUP_RECORD" | tail -1
}
backup_record_put() { # <ok|failed> <name=value>...: replaces the lines of that kind
  [ -d "$DATA_DIR" ] || return 0
  local kind="$1" keep="" l; shift
  [ ! -f "$BACKUP_RECORD" ] || keep="$(grep -v -e "^${kind}_" -e '^#' -e '^last=' "$BACKUP_RECORD" || true)"
  {
    echo "# The last backup 'eigenmatrix backup' made on this host, and the last that failed."
    [ -z "$keep" ] || printf '%s\n' "$keep"
    for l; do printf '%s_%s\n' "$kind" "$(tr '\n' ' ' <<<"$l" | sed 's/ *$//')"; done
    echo "last=$kind"   # (which was written last: times may be the same second)
  } | write_file "$BACKUP_RECORD"
}
backup_record_ok() { # <archive> <encrypted: 1/0> <media: 1/0> <coordinated: 1/0>
  local yn=(no yes)
  backup_record_put ok "time=$(date -u +%Y-%m-%dT%H:%M:%SZ)" "archive=$1" "bytes=$(stat -c %s "$1")" \
    "encrypted=${yn[$2]}" "media=${yn[$3]}" "coordinated=${yn[$4]}" "version=$EIGENMATRIX_VERSION" \
    "size_dumps=$BK_SIZE_DUMPS" "size_data=$BK_SIZE_DATA" "size_media=$BK_SIZE_MEDIA"
}

# The time since <UTC time>, in words ("5 hours"); nothing when it cannot be
# read.
backup_age_words() { # <time>
  local t s
  t="$(date -u -d "$1" +%s 2>/dev/null)" || return 0
  s=$(( $(date -u +%s) - t ))
  [ "$s" -ge 0 ] || s=0
  if [ "$s" -lt 7200 ]; then echo "$((s / 60)) minutes"
  elif [ "$s" -lt 172800 ]; then echo "$((s / 3600)) hours"
  else echo "$((s / 86400)) days"; fi
}
backup_age_days() { # <time>: whole days since then, or nothing
  local t; t="$(date -u -d "$1" +%s 2>/dev/null)" || return 0
  echo $(( ($(date -u +%s) - t) / 86400 ))
}
backup_size_words() { # <bytes>
  numfmt --to=iec-i --suffix=B "$1" 2>/dev/null || echo "$1 bytes"
}
backup_time_words() { local t="${1/T/ }"; echo "${t:0:16} UTC"; } # <time>: "2026-12-03 03:17 UTC"
backup_kind_word() { if [ "$1" = yes ]; then echo coordinated; else echo live; fi; } # <coordinated: yes/no>

# The last backup made, and whether the last one failed: one line for status.
status_backup_record() {
  local t ft line
  if [ -e "$BACKUP_RECORD" ] && [ ! -r "$BACKUP_RECORD" ]; then return 0; fi
  t="$(backup_record_get ok_time)"; ft="$(backup_record_get failed_time)"
  if [ -n "$t" ]; then
    line="$(backup_time_words "$t") ($(backup_age_words "$t") ago), $(backup_size_words "$(backup_record_get ok_bytes)")"
    [ "$(backup_record_get ok_encrypted)" != yes ] || line="$line, encrypted"
    [ "$(backup_record_get ok_media)" != no ] || line="$line, without media"
    line="$line, $(backup_kind_word "$(backup_record_get ok_coordinated)")"
    line="$line, $(backup_record_get ok_archive)"
  else
    line="none made yet on this host"
  fi
  if [ -n "$ft" ] && [ "$(backup_record_get last)" = failed ]; then
    line="$line; the last one FAILED, $(backup_age_words "$ft") ago (see 'eigenmatrix doctor')"
  fi
  echo "last backup             $line"
}

# The same for doctor: the last one failed (a failure); none made yet, the
# last too old (BACKUP_MAX_AGE_DAYS), or its archive gone (hints). Adds to
# cmd_doctor's bad counter.
doctor_backup_record() {
  local t ft a days
  if [ -e "$BACKUP_RECORD" ] && [ ! -r "$BACKUP_RECORD" ]; then
    ck note backup-record "cannot read $BACKUP_RECORD, the record of the backups made (run doctor as its owner)"
    return 0
  fi
  t="$(backup_record_get ok_time)"; ft="$(backup_record_get failed_time)"
  if [ -n "$ft" ] && [ "$(backup_record_get last)" = failed ]; then
    ck FAIL backup-last-failed "the last backup, $(backup_time_words "$ft") ($(backup_age_words "$ft") ago), failed:" \
      "$(backup_record_get failed_reason)"
  fi
  if [ -z "$t" ]; then
    ck hint backup-last "no backup has been made on this host yet: 'eigenmatrix backup', best on a schedule" \
      "(docs/backups.md#on-a-schedule)"
    return 0
  fi
  a="$(backup_record_get ok_archive)"
  days="$(backup_age_days "$t")"
  if [ "$BACKUP_MAX_AGE_DAYS" -gt 0 ] && [ -n "$days" ] && [ "$days" -ge "$BACKUP_MAX_AGE_DAYS" ]; then
    ck hint backup-last "the last backup is $days days old ($(backup_time_words "$t")), BACKUP_MAX_AGE_DAYS is $BACKUP_MAX_AGE_DAYS:" \
      "is the schedule still running? (docs/backups.md#on-a-schedule)"
  else
    ck ok backup-last "last backup $(backup_time_words "$t") ($(backup_age_words "$t") ago), $(backup_size_words "$(backup_record_get ok_bytes)"), $(backup_kind_word "$(backup_record_get ok_coordinated)"): $a"
  fi
  [ -z "$a" ] || [ -e "$a" ] || ck hint backup-last-archive "the archive of the last backup, $a, is no longer there (deleted, moved, or BACKUP_KEEP)"
  return 0
}

# The record of backup verifications and restore drills, DATA_DIR/backup.state:
# bounded to at most four lines (the last line of each kind replaces the
# previous one, and the newest write sits at the bottom so order is known even
# within one second):
#   verified <utc> <archive> <integrity|decrypt>
#   verified_failed <utc> <archive> <integrity|decrypt> <reason>
#   drilled <utc> <archive> ok
#   drilled <utc> <archive> failed <step>
# Belongs to the host, not to an archive: no archive holds it, restore keeps it.
BACKUP_VERIFY_STALE_DAYS=30
BACKUP_DRILL_STALE_DAYS=90
backup_state_name() {
  local b; b="$(basename "$1")"; printf '%s\n' "${b//[[:space:]]/_}"
}
backup_state_put_verified() { # <ok|failed> <archive> <mode: integrity|decrypt> [reason]
  [ -d "$DATA_DIR" ] || return 0
  local kind="$1" arch mode="$3" reason="${4:-}" utc keep="" rc=0
  arch="$(backup_state_name "$2")"
  utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [ "$kind" = ok ]; then
    if [ -f "$BACKUP_STATE" ]; then
      [ -r "$BACKUP_STATE" ] || return 1
      keep="$(grep -v '^verified ' "$BACKUP_STATE")" || rc=$?
      [ "$rc" -le 1 ] || return 1
    fi
    { [ -z "$keep" ] || printf '%s\n' "$keep"
      printf 'verified %s %s %s\n' "$utc" "$arch" "$mode"; } | write_file "$BACKUP_STATE"
  else
    reason="$(printf '%s' "$reason" | tr '\n\r\t' '   ' | sed 's/  */ /g; s/^ //; s/ $//')"
    [ -n "$reason" ] || reason="failed"
    if [ -f "$BACKUP_STATE" ]; then
      [ -r "$BACKUP_STATE" ] || return 1
      keep="$(grep -v '^verified_failed ' "$BACKUP_STATE")" || rc=$?
      [ "$rc" -le 1 ] || return 1
    fi
    { [ -z "$keep" ] || printf '%s\n' "$keep"
      printf 'verified_failed %s %s %s %s\n' "$utc" "$arch" "$mode" "$reason"; } | write_file "$BACKUP_STATE"
  fi
}
backup_state_put_drill() { # <ok|failed> <archive> [step]
  [ -d "$DATA_DIR" ] || return 0
  local outcome="$1" arch step="${3:-unknown}" utc keep=""
  arch="$(backup_state_name "$2")"
  utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [ "$outcome" = ok ]; then
    if [ -f "$BACKUP_STATE" ]; then
      [ -r "$BACKUP_STATE" ] || return 1
      keep="$(awk '!($1 == "drilled" && $4 == "ok")' "$BACKUP_STATE")" || return 1
    fi
    { [ -z "$keep" ] || printf '%s\n' "$keep"
      printf 'drilled %s %s ok\n' "$utc" "$arch"; } | write_file "$BACKUP_STATE"
  else
    step="${step//[[:space:]]/_}"
    [ -n "$step" ] || step=unknown
    if [ -f "$BACKUP_STATE" ]; then
      [ -r "$BACKUP_STATE" ] || return 1
      keep="$(awk '!($1 == "drilled" && $4 == "failed")' "$BACKUP_STATE")" || return 1
    fi
    { [ -z "$keep" ] || printf '%s\n' "$keep"
      printf 'drilled %s %s failed %s\n' "$utc" "$arch" "$step"; } | write_file "$BACKUP_STATE"
  fi
}
backup_state_verify_ok() {
  [ -r "$BACKUP_STATE" ] || return 0
  awk '$1 == "verified" { line = $2 " " $3 " " $4 } END { if (line) print line }' "$BACKUP_STATE"
}
backup_state_verify_failed() {
  [ -r "$BACKUP_STATE" ] || return 0
  awk '$1 == "verified_failed" { r = ""; for (i = 5; i <= NF; i++) r = r (i > 5 ? " " : "") $i; line = $2 " " $3 " " $4 " " r } END { if (line) print line }' "$BACKUP_STATE"
}
backup_state_verify_last() {
  [ -r "$BACKUP_STATE" ] || return 0
  awk '$1 == "verified" { s = "ok" } $1 == "verified_failed" { s = "failed" } END { if (s) print s }' "$BACKUP_STATE"
}
backup_state_drill_ok() {
  [ -r "$BACKUP_STATE" ] || return 0
  awk '$1 == "drilled" && $4 == "ok" { line = $2 " " $3 } END { if (line) print line }' "$BACKUP_STATE"
}
backup_state_drill_failed() {
  [ -r "$BACKUP_STATE" ] || return 0
  awk '$1 == "drilled" && $4 == "failed" { line = $2 " " $3 " " $5 } END { if (line) print line }' "$BACKUP_STATE"
}
backup_state_drill_last() {
  [ -r "$BACKUP_STATE" ] || return 0
  awk '$1 == "drilled" { s = $4 } END { if (s) print s }' "$BACKUP_STATE"
}

# Verification and restore-drill lines for status.
status_backup_state() {
  if [ -e "$BACKUP_STATE" ] && [ ! -r "$BACKUP_STATE" ]; then return 0; fi
  local vt="" varch="" vmode="" vft="" vfarch="" vfmode="" vfreason="" vlast="" vline
  read -r vt varch vmode <<<"$(backup_state_verify_ok)"
  read -r vft vfarch vfmode vfreason <<<"$(backup_state_verify_failed)"
  vlast="$(backup_state_verify_last)"
  if [ -n "$vt" ]; then
    vline="$(backup_time_words "$vt") ($(backup_age_words "$vt") ago), $vmode, $varch"
  else
    vline="none yet ('eigenmatrix backup verify')"
  fi
  if [ "$vlast" = failed ] && [ -n "$vft" ]; then
    [ -n "$vt" ] || vline="none succeeded yet"
    vline="$vline; the last one FAILED ($vfmode), $(backup_age_words "$vft") ago (see 'eigenmatrix doctor')"
  fi
  echo "last verify             $vline"

  local dt="" darch="" dft="" dfarch="" dfstep="" dlast="" dline
  read -r dt darch <<<"$(backup_state_drill_ok)"
  read -r dft dfarch dfstep <<<"$(backup_state_drill_failed)"
  dlast="$(backup_state_drill_last)"
  if [ -n "$dt" ]; then
    dline="$(backup_time_words "$dt") ($(backup_age_words "$dt") ago), ok, $darch"
  else
    dline="none yet ('eigenmatrix backup verify --drill')"
  fi
  if [ "$dlast" = failed ] && [ -n "$dft" ]; then
    [ -n "$dt" ] || dline="none succeeded yet"
    dline="$dline; the last one FAILED at $dfstep, $(backup_age_words "$dft") ago (see 'eigenmatrix doctor')"
  fi
  echo "last drill              $dline"
}

# Verification and restore-drill checks for doctor.
doctor_backup_state() {
  if [ -e "$BACKUP_STATE" ] && [ ! -r "$BACKUP_STATE" ]; then
    ck note backup-state "cannot read $BACKUP_STATE, the record of backup verifications and drills (run doctor as its owner)"
    return 0
  fi
  local vt="" varch="" vmode="" vdays="" vft="" vfarch="" vfmode="" vfreason="" vlast=""
  read -r vt varch vmode <<<"$(backup_state_verify_ok)"
  read -r vft vfarch vfmode vfreason <<<"$(backup_state_verify_failed)"
  vlast="$(backup_state_verify_last)"
  if [ "$vlast" = failed ] && [ -n "$vft" ]; then
    ck FAIL backup-verify-failed "the last backup verification, $(backup_time_words "$vft") ($(backup_age_words "$vft") ago, $vfarch, $vfmode), failed: $vfreason"
  fi
  if [ -z "$vt" ]; then
    ck hint backup-verified "no backup archive has been verified yet: run 'eigenmatrix backup verify' (docs/backups.md#verifying-and-drilling-backups)"
  else
    vdays="$(backup_age_days "$vt")"
    if [ -n "$vdays" ] && [ "$vdays" -ge "$BACKUP_VERIFY_STALE_DAYS" ]; then
      ck hint backup-verified "the last backup verification ($vmode) is $vdays days old ($(backup_time_words "$vt"), $varch): run 'eigenmatrix backup verify'"
    else
      ck ok backup-verified "last backup verification ($vmode) $(backup_time_words "$vt") ($(backup_age_words "$vt") ago): $varch"
    fi
  fi

  local dt="" darch="" ddays="" dft="" dfarch="" dfstep="" dlast=""
  read -r dt darch <<<"$(backup_state_drill_ok)"
  read -r dft dfarch dfstep <<<"$(backup_state_drill_failed)"
  dlast="$(backup_state_drill_last)"
  if [ "$dlast" = failed ] && [ -n "$dft" ]; then
    ck FAIL backup-drill-failed "the last restore drill, $(backup_time_words "$dft") ($(backup_age_words "$dft") ago, $dfarch), failed at step '$dfstep'"
  fi
  if [ -z "$dt" ]; then
    ck hint backup-drill "no restore drill has been run yet: run 'eigenmatrix backup verify --drill' (docs/backups.md#verifying-and-drilling-backups)"
  else
    ddays="$(backup_age_days "$dt")"
    if [ -n "$ddays" ] && [ "$ddays" -ge "$BACKUP_DRILL_STALE_DAYS" ]; then
      ck hint backup-drill "the last restore drill is $ddays days old ($(backup_time_words "$dt"), $darch): run 'eigenmatrix backup verify --drill'"
    else
      ck ok backup-drill "last restore drill $(backup_time_words "$dt") ($(backup_age_words "$dt") ago): $darch"
    fi
  fi
  return 0
}

plain_archives() { # <directory>: how many of its archives are not encrypted
  local f n=0
  while IFS= read -r f; do is_age_file "$f" || n=$((n + 1)); done < <(backup_archives "$1")
  echo "$n"
}

# The one-time recommendation while backups are not encrypted, once for
# 'backup' and once for the backup 'update' takes.
backup_hint() { # <where: backup|update>
  bk_encryption_declined && return 0
  bk_state_has "hint $1" && return 0
  cat >&2 <<EOT

----------------------------------------------------------------------------
 This backup is not encrypted. It holds every secret of the server (signing
 key, passwords, the bridges' logins) in readable form, and backups are what
 gets copied to other disks, NAS shares and cloud storage. To encrypt every
 backup from the next one on:

     $SELF_DIR/eigenmatrix backup-key create

 See docs/backups.md. (Shown once; 'eigenmatrix status' keeps a reminder.)
----------------------------------------------------------------------------

EOT
  bk_state_add "hint $1 $(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

# Runs in a subshell, so it can be called from other commands: a failure
# returns non-zero instead of ending eigenmatrix. Errors are checked by hand
# because 'set -e' does not apply when the caller tests the result.
# A backup that does not finish is recorded as failed (backup.last), with
# what die said: die writes it into BK_DIR, which a subshell cannot lose.
cmd_backup() {
  case "${1:-}" in encrypt|verify) backup_run "$@"; return ;; esac
  local rc=0 own=0 errexit=0 sig="" traps
  if [ -z "$BK_DIR" ]; then backup_why_dir; own=1; fi
  [ -z "$BK_DIR" ] || rm -f -- "$BK_DIR/why" "$BK_DIR/done" "$BK_DIR/recorded" "$BK_DIR/usage" "$BK_DIR/kind"
  # (Not "( ... ) || rc=$?": inside that bash ignores errexit, which the
  # backup runs with wherever its caller does.)
  [[ $- == *e* ]] && errexit=1
  # Ctrl-C or TERM: the backup, which gets it too, starts again what it
  # stopped and ends; this waits for that, records it as failed and ends
  # too. (A handler, not ignored: the backup's subshell could not trap a
  # signal ignored on its way in.)
  traps="$(trap -p INT TERM)"
  trap 'sig=130' INT; trap 'sig=143' TERM
  set +e
  ( [ "$errexit" = 0 ] || set -e; backup_run "$@" )
  rc=$?
  [ "$errexit" = 0 ] || set -e
  trap - INT TERM; eval "$traps"
  [ "$rc" = 0 ] || [ -e "$BK_DIR/done" ] || [ -e "$BK_DIR/usage" ] || backup_record_failed "$rc"
  if [ "$own" = 1 ] && [ -n "$BK_DIR" ]; then rm -rf -- "$BK_DIR"; BK_DIR=""; fi
  [ -z "$sig" ] || { [ "$rc" != 0 ] || warn "interrupted after the backup was written"; exit "$sig"; }
  return "$rc"
}

# BK_DIR: a private folder (700, in TMPDIR) for why a backup failed; empty
# when none could be made (the reason is then not known).
backup_why_dir() { BK_DIR="$(mktemp -d -t eigenmatrix-backup.XXXXXX 2>/dev/null)" || BK_DIR=""; }

# 'eigenmatrix backup' (main): a run refused before the backup starts (the
# lock, whose the running server is) is a failed backup too. From the
# settings read on (before, DATA_DIR is not known), to the end.
backup_watch() {
  backup_why_dir
  trap 'backup_watch_end $?' EXIT
}
backup_watch_end() { # <exit code>
  [ "$1" = 0 ] || [ -e "$BK_DIR/done" ] || [ -e "$BK_DIR/recorded" ] || [ -e "$BK_DIR/usage" ] || backup_record_failed "$1"
  [ -z "$BK_DIR" ] || rm -rf -- "$BK_DIR"
}

# Records a failed backup, with the last thing die said; a warning when even
# that cannot be written.
backup_record_failed() { # <exit code>
  local why="" kind=()
  [ -z "$BK_DIR" ] || why="$(cat -- "$BK_DIR/why" 2>/dev/null)" || why=""
  [ -n "$why" ] || why="it stopped (exit $1)"
  # (Which kind it was, once backup_run knew: BK_DIR/kind.)
  [ -z "$BK_DIR" ] || [ ! -s "$BK_DIR/kind" ] || kind=("coordinated=$(cat -- "$BK_DIR/kind" 2>/dev/null)")
  if ( backup_record_put failed "time=$(date -u +%Y-%m-%dT%H:%M:%SZ)" "reason=$why" ${kind[@]+"${kind[@]}"} ) 2>/dev/null; then
    [ -z "$BK_DIR" ] || : > "$BK_DIR/recorded"
  else
    warn "could not record this failed backup in $BACKUP_RECORD"
  fi
}

# A command line backup does not take: refused, and no failed backup (no
# backup was tried).
backup_usage() { # <message>
  [ -z "$BK_DIR" ] || : > "$BK_DIR/usage"
  die "$1"
}

# backup_run's end, from its EXIT trap: what it stopped is started again
# (whatever made it end: a failure, Ctrl-C, TERM), and what it left half
# done is removed. A signal while this runs waits for it (BK_IN_EXIT: the
# traps stay ignored to the end).
BK_IN_EXIT=0
backup_exit() {
  BK_IN_EXIT=1
  trap '' INT TERM
  [ ${#BK_STOPPED[@]} = 0 ] || backup_resume || true
  [ -z "$BK_STAGE" ] || rm -rf "$BK_STAGE"
  [ -z "$BK_PARTIAL" ] || rm -f "$BK_PARTIAL"
  return 0
}

# A bridge that keeps its database in a file (SQLite) in its own folder
# instead of PostgreSQL, as its config names the database's type (the
# iMessage bridge's only kind). Such a file is copied with the bridge
# stopped: copied while it writes, it may not open.
bridge_db_file() { # <name>
  local f="$(bridge_dir "$1")/config.yaml" cfg t
  [ -f "$f" ] || return 1
  SVC_SOFT=1 svc_read "$f" cfg || return 1
  # (The 'type' in a 'database' mapping, at the top or under 'appservice'.)
  t="$(awk '/^[[:space:]]*(#|$)/ { next }
    { match($0, /^ */); ind = RLENGTH }
    db && ind <= dbind { db = 0 }
    /^ *database:[[:space:]]*$/ { db = 1; dbind = ind; next }
    db && $1 == "type:" { v = $2; gsub(/["\047]/, "", v); print v; exit }' <<<"$cfg")"
  case "$t" in sqlite*) return 0 ;; esac
  return 1
}

# The services of the stack that run (or are restarting), one per line.
backup_running() {
  compose ps -a --format '{{.Service}} {{.State}}' 2>/dev/null | awk '$2 == "running" || $2 == "restarting" { print $1 }'
}

# What a backup has stopped, a group of services per entry, in the order
# they were stopped; backup_resume starts them again the other way round.
# BK_BEFORE: the services that ran when the first was stopped. BK_UNREADY:
# those of them that were not ready then (one look, backup_look).
BK_STOPPED=(); BK_DOWN_AT=0; BK_NOT_BACK=""; BK_BEFORE=""; BK_UNREADY=""; BK_SINCE=""
backup_stop() { # <service>...: one group (remembered, and in the marker, before it is stopped)
  [ $# -gt 0 ] || return 0
  if [ ${#BK_STOPPED[@]} = 0 ]; then
    BK_BEFORE=" $(backup_running | words) "; BK_DOWN_AT=$SECONDS; BK_SINCE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  fi
  BK_STOPPED+=("$*")
  backup_marker_write
  compose stop "$@" >/dev/null 2>&1 || die "could not stop $*"
}

# The marker of a backup that has services stopped, DATA_DIR/backup.stopped:
# what it stopped, since when, and its stage folder. It goes once they are
# started again; if eigenmatrix dies before (kill -9, a reboot), 'up' and
# 'boot' start them and remove it (backup_marker_recover), 'status' and
# 'doctor' say so.
BACKUP_MARKER_NAME=backup.stopped
backup_marker() { echo "$DATA_DIR/$BACKUP_MARKER_NAME"; }
backup_marker_write() {
  { echo "# Services 'eigenmatrix backup' stopped for a coordinated backup; 'eigenmatrix up' starts them again if it did not."
    echo "since=$BK_SINCE"
    echo "stage=$BK_STAGE"
    echo "stopped=${BK_STOPPED[*]}"
  } | write_file "$(backup_marker)"
}
backup_marker_get() { sed -n "s/^$1=//p" "$(backup_marker)" 2>/dev/null | tail -1; } # <name>
# For 'up' (after its compose up, which started them) and 'boot' (without
# encrypted secrets: Docker leaves a stopped container stopped): starts
# what the marker names, removes it and the stage folder it names.
backup_marker_recover() { # <command>
  [ -f "$(backup_marker)" ] || return 0
  local stopped since stage out
  stopped="$(backup_marker_get stopped)"; since="$(backup_marker_get since)"; stage="$(backup_marker_get stage)"
  warn "a coordinated backup was cut short at $since, with these stopped: $stopped"
  if [ "$1" = boot ] && [ -n "$stopped" ]; then
    info "starting them again"
    # shellcheck disable=SC2086
    out="$(compose start $stopped 2>&1 >/dev/null)" || warn "docker compose could not start them: $(tail -n 1 <<<"$out")"
  fi
  case "$stage" in "$DATA_DIR"/.backup-*) rm -rf -- "$stage" ;; esac
  rm -f -- "$(backup_marker)"
}
# One line for status, a failure for doctor (adds to its counter).
backup_marker_status() {
  [ -f "$(backup_marker)" ] || return 0
  echo "backup                  CUT SHORT: a coordinated backup stopped $(backup_marker_get stopped) at $(backup_marker_get since) and did not start them again; 'eigenmatrix up' does"
}
backup_marker_doctor() {
  [ -f "$(backup_marker)" ] || return 0
  ck FAIL backup-cut-short "a coordinated backup was cut short at $(backup_marker_get since) (killed, or the host went down):" \
    "$(backup_marker_get stopped) are still stopped. 'eigenmatrix up' starts them again"
}

# Before a coordinated backup stops anything: one look at which of the
# services it is about to stop are ready. One that is not (a bridge that
# keeps crashing, say) is stopped and started like the others, but it not
# being ready afterwards is no fault of the backup.
backup_look() { # <service>...
  BK_UNREADY=""
  [ $# -gt 0 ] || return 0
  local READY_QUIET=1
  stack_ready 0 "$@" || BK_UNREADY=" $(ready_names | tr -d ,) "
  [ "$BK_UNREADY" = "" ] || info "not ready before the backup:$BK_UNREADY(stopped and started like the others)"
}

# A coordinated backup: everything that writes to the databases or the
# files is stopped, PostgreSQL keeps running. First the bridges and the
# webhook service, which act through the homeserver (what the homeserver
# has for them then waits in its own database, and is sent once they are
# back); then the homeserver, which the clients write through, and which
# asks the sign-in service about every token; then the sign-in service,
# whose own work for the homeserver (accounts and devices it hands over)
# waits in its database while the homeserver is down. The call services,
# the web client and the proxies keep nothing that a backup holds.
backup_stop_writers() {
  local run s hs_svc first=() all=() stop_valkey=0
  hs_svc="$(hs_service_name)"
  run=" $(backup_running | words) "
  for s in $run; do case "$s" in bridge-*|hookshot|draupnir|ntfy|maubot|baibot|fetchery-bot|music-bot|synapse-worker-*|synapse-client-*|synapse-federation-reader-*|synapse-federation-sender|synapse-federation-sender-*|synapse-event-persister-*|synapse-media-worker|synapse-appservice-worker|synapse-background-worker) first+=("$s") ;; esac; done
  if redis_managed && [ "$VALKEY_PERSISTENCE" != none ]; then
    case "$run" in *" valkey "*) stop_valkey=1 ;; esac
  fi
  for s in ${first[@]+"${first[@]}"} "$hs_svc" mas; do case "$run" in *" $s "*) all+=("$s") ;; esac; done
  [ "$stop_valkey" != 1 ] || all+=(valkey)
  backup_look ${all[@]+"${all[@]}"}
  info "stopping the services that write, for the time of the backup:$(printf ' %s' ${all[@]+"${all[@]}"})"
  backup_stop ${first[@]+"${first[@]}"}
  case "$run" in *" $hs_svc "*) backup_stop "$hs_svc" ;; esac
  case "$run" in *" mas "*) backup_stop mas ;; esac
  [ "$stop_valkey" != 1 ] || backup_stop valkey
  return 0
}

# docker compose start, in a session of its own: Ctrl-C at the terminal,
# or TERM to the backup's process group, does not reach it (docker compose
# acts on SIGINT even when it is ignored), so what it starts gets started.
backup_compose_start() { # <service>...
  command -v setsid >/dev/null 2>&1 || { compose start "$@" </dev/null; return; }
  setsid -w docker compose -p "$COMPOSE_PROJECT" -f "$COMPOSE_FILE" start "$@" </dev/null
}

# Start again what the backup stopped, the last stopped first (a bridge or
# the webhook service waits, by its depends_on, for the homeserver to be
# healthy), make sure each runs (started once more if not), and wait for
# them to be ready, as 'restart' does: the same check as 'up', for these
# services only. Fails when one that was ready before the backup is not
# now, naming it (BK_NOT_BACK, and the lines of ready_report); the others
# are started all the same. Ctrl-C and TERM wait for it.
backup_resume() {
  local i g s out hs_svc svcs=() held=() hs_before=0 bad
  hs_svc="$(hs_service_name)"
  trap '' INT TERM
  # (What ran before the backup, as recorded: not what runs now.)
  case "$BK_BEFORE" in *" $hs_svc "*) hs_before=1 ;; esac
  for ((i = ${#BK_STOPPED[@]} - 1; i >= 0; i--)); do
    g="${BK_STOPPED[i]}"
    # A bridge or the webhook service waits for the homeserver, and docker
    # compose starts the homeserver with it. A homeserver that was not
    # running before the backup (stopped by hand, to move the server, say)
    # stays stopped, and so do they.
    case " $g " in
      *" bridge-"*|*" hookshot "*|*" draupnir "*|*" maubot "*|*" baibot "*|*" fetchery-bot "*|*" music-bot "*|*" synapse-worker-"*|*" synapse-client-"*|*" synapse-federation-reader-"*|*" synapse-federation-sender "*|*" synapse-federation-sender-"*|*" synapse-event-persister-"*|*" synapse-media-worker "*|*" synapse-appservice-worker "*|*" synapse-background-worker "*)
        if [ "$hs_before" = 0 ]; then
          # shellcheck disable=SC2206
          held+=($g)
          warn "not started again: $g. They need the homeserver ($hs_svc), which was not running before the backup and is left stopped; 'eigenmatrix up' starts everything"
          continue
        fi ;;
    esac
    info "starting again: $g"
    # shellcheck disable=SC2206
    svcs+=($g)
    # shellcheck disable=SC2086
    out="$(backup_compose_start $g 2>&1 >/dev/null)" || warn "docker compose could not start $g: $(tail -n 1 <<<"$out")"
  done
  # Each one runs (one whose start was cut short is started once more).
  out=" $(backup_running | words) "
  for s in ${svcs[@]+"${svcs[@]}"}; do
    case "$out" in *" $s "*) ;; *) backup_compose_start "$s" >/dev/null 2>&1 || true ;; esac
  done
  BK_STOPPED=()
  rm -f -- "$(backup_marker)"
  BK_NOT_BACK=""
  if [ ${#svcs[@]} -gt 0 ]; then
    if [ "$hs_before" = 1 ]; then
      info "waiting for ${svcs[*]} to become ready (up to $HEALTH_TIMEOUT seconds)"
      stack_ready "$HEALTH_TIMEOUT" "${svcs[@]}" || BK_NOT_BACK="$(ready_names)"
    else
      # Without the homeserver (left stopped, as it was found), whether
      # they are ready cannot be asked: that they run is what was found.
      for ((i = 0; i < 30; i += 2)); do
        out=" $(backup_running | words) "; g=""
        for s in "${svcs[@]}"; do case "$out" in *" $s "*) ;; *) g=1 ;; esac; done
        [ -n "$g" ] || break
        sleep 2
      done
      out=" $(backup_running | words) "
      for s in "${svcs[@]}"; do
        case "$out" in *" $s "*) ;; *) BK_NOT_BACK="$BK_NOT_BACK, $s"; warn "$s is not running again" ;; esac
      done
      info "the homeserver ($hs_svc) was not running before the backup and is left stopped; ${svcs[*]} run again (whether they are ready needs the homeserver, and was not checked)"
    fi
  fi
  for s in ${held[@]+"${held[@]}"}; do BK_NOT_BACK="$BK_NOT_BACK, $s"; done
  BK_NOT_BACK="${BK_NOT_BACK#, }"
  # A service not ready before the backup either is named, but not held
  # against it.
  bad=""
  for s in $(tr -d , <<<"$BK_NOT_BACK"); do
    case "$BK_UNREADY" in *" $s "*) ;; *) bad="$bad, $s" ;; esac
  done
  [ "$BK_DOWN_AT" = 0 ] || info "unavailable for the backup: $((SECONDS - BK_DOWN_AT)) seconds, from the first stop until all were back"
  BK_DOWN_AT=0
  [ "$BK_IN_EXIT" = 1 ] || { trap 'exit 130' INT; trap 'exit 143' TERM; }
  [ -z "$BK_NOT_BACK" ] && return 0
  ready_report
  if [ -z "$bad" ]; then
    info "not ready, as before the backup: $BK_NOT_BACK"
    BK_NOT_BACK=""
    return 0
  fi
  BK_NOT_BACK="${bad#, }"
  return 1
}

# backup_run's archive: tar, compressed, into its partial file; encrypted
# with age as one stream when backups are (no unencrypted archive is ever
# written). BK_TAR_HEAD, when set, is a tar file whose members come first:
# it is put in front of what tar writes, without its end (BK_TAR_BLOCKS
# blocks of it), so that the two are one archive. tar's exit code in
# BK_TAR_RC, its messages in BK_TAR_ERR (a file; then also on standard
# error, but for those backup_run takes for media deleted meanwhile).
BK_TAR_RC=0; BK_TAR_HEAD=""; BK_TAR_BLOCKS=0; BK_TAR_ERR=""
# The tar that writes the archive's members: as root (tar walks folders
# without following a link: openat with O_NOFOLLOW), or, with BK_TAR_MEDIA=1,
# as RUN_UID inside the media folder (media_run), for the media a
# coordinated backup takes once the homeserver runs again.
BK_TAR_MEDIA=0
backup_tar_body() { # <tar arguments>...
  if [ "$BK_TAR_MEDIA" = 1 ]; then media_run "$MEDIA_DIR" 'exec tar -cf - "$@"' "$@"
  else LC_ALL=C tar -cf - "$@"; fi
}
# With the media (BK_TAKEN=1), the archive ends with media.taken, written
# once the media is archived: how many of the media's files and folders the
# archive holds, as tar archived them (its listing, -v, on standard error
# with its messages; BK_TAKEN_BASE: those of files.tar, written before), and
# what a restore checks what it unpacked by. tar writes in blocks of one
# (-b 1), so that its end (two blocks of zeros) is the last 1024 bytes,
# left out for the member after it.
BK_TAKEN=0; BK_TAKEN_BASE=0
backup_tar_stream() { # <tar arguments>...
  [ -z "$BK_TAR_HEAD" ] || head -c $((BK_TAR_BLOCKS * 512)) "$BK_TAR_HEAD" || exit 9
  if [ "$BK_TAKEN" = 0 ]; then backup_tar_body "$@" 2>"$BK_TAR_ERR"; echo "$?" > "$stage/tar.rc"; return 0; fi
  { backup_tar_body -b 1 -v "$@" 2>"$BK_TAR_ERR"; echo "$?" > "$stage/tar.rc"; } | head -c -1024
  local n
  n="$(grep -v '^tar: ' "$BK_TAR_ERR" | grep -c -E '^(synapse/media_store/.|\./.)' || true)"
  printf '# What this archive holds of the media (eigenmatrix backup): its files and\n# folders, as they were archived. A restore unpacks exactly as many.\nentries=%s\n' \
    "$(( BK_TAKEN_BASE + n ))" > "$stage/media.taken" || exit 9
  tar -cf - -C "$stage" media.taken
}
backup_tar() { # <tar arguments>...
  local st=() errexit=0
  BK_TAR_RC=0
  [[ $- == *e* ]] && errexit=1
  set +e
  # (LC_ALL=C: backup_run reads tar's messages.)
  rm -f "$stage/tar.rc"
  if [ "$enc" = 0 ]; then
    backup_tar_stream "$@" | gzip -c > "$partial"
    st=("${PIPESTATUS[@]}" 0)
  else
    backup_tar_stream "$@" | gzip -c | "$AGE" -e "${AGE_TO[@]}" -o "$partial"
    st=("${PIPESTATUS[@]}")
  fi
  [ "$errexit" = 0 ] || set -e
  BK_TAR_RC="$(cat "$stage/tar.rc" 2>/dev/null || echo "${st[0]}")"
  [ "${st[0]}" = 0 ] || [ "$BK_TAR_RC" != 0 ] || BK_TAR_RC="${st[0]}"
  [ "${st[1]}" = 0 ] || die "gzip could not compress the archive (exit ${st[1]})"
  [ "${st[2]}" = 0 ] || die "age could not encrypt the archive (exit ${st[2]}; see its message above)"
}

# The blocks of a tar file before its end (the first block of zeros), from
# tar's listing (LC_ALL=C: its notes are translated otherwise).
tar_blocks() { # <file>
  LC_ALL=C tar -tRf "$1" 2>/dev/null | sed -n -E 's/^block ([0-9]+): \*\* (Block of NULs|End of File) \*\*$/\1/p' | head -n 1
}

# What a backup takes, measured once (backup_run): the databases' size
# (pg_database_size) and the media's (bytes, files, and files and folders),
# before anything stops; after the dumps, what the archive takes but the
# media (the dumps, DATA_DIR's files, the secrets). The manifest and
# backup.last record them: a restore checks its room by them, and the next
# backup estimates its own.
BK_SIZE_DATABASES=0; BK_SIZE_MEDIA=0; BK_FILES_MEDIA=0; BK_ENTRIES_MEDIA=0
BK_SIZE_DUMPS=0; BK_SIZE_DATA=0; BK_FILES_DATA=0
# DATA_DIR's files a backup takes, but the media: "<bytes> <files>".
backup_data_size() {
  local q; q="$(find_path_quote "$DATA_DIR")"
  find "$DATA_DIR/" -mindepth 1 \( -path "$q/postgres" -o -path "$q/$MEDIA_DEFAULT_REL" -o -path "$q/scratch" -o -path "$q/.backup-*" \) -prune \
    -o ! -type d -printf '%s\n' 2>/dev/null | awk '{ b += $1; n++ } END { printf "%d %d\n", b, n }'
}
backup_sizes_before() { # <media 1/0>
  local list="" name
  if ! postgres_needed; then
    BK_SIZE_DATABASES=0
  elif [ "$DATABASE" = external ]; then
    BK_SIZE_DATABASES="$(db_sizes_external)"
  else
    ! hs_is_synapse || list="$(sql_str "$DB_NAME")"
    [ "$AUTH" != mas ] || list+="${list:+, }$(sql_str "$MAS_DB")"
    [ "$ENABLE_MAUBOT" != true ] || list+="${list:+, }$(sql_str "$(db_of maubot)")"
    for name in $(bridge_folders); do bridge_uses_db "$name" || continue; list+="${list:+, }$(sql_str "$(db_of bridge "$name")")"; done
    if [ -n "$list" ]; then
      BK_SIZE_DATABASES="$(db_admin -tAc "SELECT coalesce(sum(pg_database_size(datname)), 0) FROM pg_database WHERE datname IN ($list)" 2>/dev/null | tr -cd 0-9)" || BK_SIZE_DATABASES=""
    else
      BK_SIZE_DATABASES=0
    fi
  fi
  [ -n "$BK_SIZE_DATABASES" ] || BK_SIZE_DATABASES=0
  BK_SIZE_MEDIA=0; BK_FILES_MEDIA=0; BK_ENTRIES_MEDIA=0
  if hs_is_synapse && [ "$1" != 0 ]; then
    read -r BK_SIZE_MEDIA BK_FILES_MEDIA BK_ENTRIES_MEDIA < <(media_tree_size "$MEDIA_DIR")
  fi
}
# On an external server, the size of the databases a backup dumps, each
# asked by its own role (which may connect to its database, as an
# administrator may not have to, and none may be there), in one container:
# the sum, in bytes ("" if none could be asked).
db_sizes_external() {
  local part p r pw lines="" args=() name
  while read -r -a p; do
    [ "${p[0]}" != bridge ] || continue
    r="$(role_of "${p[@]}")"; pw="$(db_password_of "${p[@]}")"
    [ -n "$pw" ] || continue
    lines+="$(pgpass_line "$r" "$pw")"$'\n'; args+=("$r" "$(pg_dbname "$r")")
  done < <(db_parts)
  # (The bridges a backup dumps: those with a folder.)
  for name in $(bridge_folders); do
    bridge_uses_db "$name" || continue
    r="$(db_of bridge "$name")"; pw="$(db_password_of bridge "$name")"
    [ -n "$pw" ] || continue
    lines+="$(pgpass_line "$r" "$pw")"$'\n'; args+=("$r" "$(pg_dbname "$r")")
  done
  [ ${#args[@]} -gt 0 ] || return 0
  db_external_run "$lines" --sh 's=0; n=0
    while [ $# -gt 0 ]; do
      if b="$(psql -U "$1" -d "$2" -w -tAc "SELECT pg_database_size(current_database())" 2>/dev/null)"; then s=$((s + b)); n=$((n + 1)); fi
      shift 2
    done
    [ "$n" = 0 ] || echo "$s"' "${args[@]}" 2>/dev/null | tr -cd 0-9
}
backup_sizes_after() { # <stage>
  local b n sb sn
  BK_SIZE_DUMPS="$(find "$1/db" -type f -printf '%s\n' 2>/dev/null | awk '{ b += $1 } END { printf "%d\n", b }')"
  read -r b n < <(backup_data_size)
  sb=0; sn=0
  if [ "$SECRETS_HOME" != "$DATA_DIR/secrets" ]; then
    read -r sb sn < <(find "$SECRETS_HOME/" -mindepth 1 ! -type d -printf '%s\n' 2>/dev/null | awk '{ b += $1; n++ } END { printf "%d %d\n", b, n }')
  fi
  BK_SIZE_DATA=$(( BK_SIZE_DUMPS + b + sb )); BK_FILES_DATA=$(( n + sn + $(find "$1/db" -type f | wc -l) ))
}

# Room for a backup (backup_run), before anything stops. The dumps are
# staged in DATA_DIR, with a coordinated backup of the media also
# DATA_DIR's other files (written there first); the archive, in the output
# folder, takes the dumps, DATA_DIR's files and the media (compression is
# not counted: media is mostly compressed already). The dumps and the files
# as the last backup recorded them (backup.last), 20% more for growth;
# without a record, the dumps as half the databases' size, counted once.
# The media as measured now.
backup_space_check() { # <output folder> <media 1/0> <coordinated 1/0>
  local out="$1" dumps data files how stage
  dumps="$(backup_record_get ok_size_dumps)"; data="$(backup_record_get ok_size_data)"
  if [[ $dumps =~ ^[0-9]+$ ]] && [[ $data =~ ^[0-9]+$ ]]; then
    dumps=$(( dumps * 12 / 10 )); data=$(( data * 12 / 10 ))
    how="the dumps and files as the last backup took them and 20% more, $(space_human "$data")"
  else
    read -r files _ < <(backup_data_size)
    dumps=$(( BK_SIZE_DATABASES / 2 )); data=$(( (dumps + files) * 11 / 10 ))
    how="half the databases' size for the dumps, $(space_human "$dumps"), DATA_DIR's files, $(space_human "$files"), and 10% more"
  fi
  if hs_is_rust; then
    # Live Rust backups copy DATA_DIR/homeserver into $stage/svc-copies/homeserver;
    # coordinated Rust backups stream directly to $outdir with no extra copy.
    if [ "$3" = 0 ]; then stage="$data"; else stage="$dumps"; fi
    space_plan_add "$DATA_DIR" "$stage"
    space_plan_add "$out" "$data"
    space_plan_check "the backup" "$how"
  else
    stage="$dumps"; [ "$2" = 0 ] || [ "$3" = 0 ] || stage="$data"
    space_plan_add "$DATA_DIR" "$stage"
    space_plan_add "$out" $(( data + BK_SIZE_MEDIA * 11 / 10 ))
    space_plan_check "the backup" "$how$([ "$2" = 0 ] || echo "; the media, $(space_human "$BK_SIZE_MEDIA"), and 10% more")"
  fi
}
backup_run() {
  [ "${1:-}" != encrypt ] || { shift; backup_encrypt_run "$@"; return; }
  [ "${1:-}" != verify ] || { shift; backup_verify_run "$@"; return; }
  local media=1 outdir="$BACKUP_DIR" ts archive partial stage name db dbs rc=0 enc=0 nkeys=0 sum st=() errexit=0 coord=0 kind="" copies=() back=0
  tar_check
  [ "$BACKUP_COORDINATED" != true ] || coord=1
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-media) media=0 ;;
      --force-space) SPACE_FORCE=1 ;;
      --output) [ $# -ge 2 ] || backup_usage "--output needs a directory"; outdir="$2"; shift ;;
      --output=*) outdir="${1#--output=}" ;;
      --coordinated|--live)
        [ -z "$kind" ] || [ "$kind" = "$1" ] || backup_usage "--coordinated and --live exclude each other"
        kind="$1"; if [ "$1" = --live ]; then coord=0; else coord=1; fi ;;
      *) backup_usage "usage: eigenmatrix backup [--no-media] [--output DIR] [--coordinated|--live] [--force-space] | backup encrypt <archive>..." ;;
    esac
    shift
  done
  case "$outdir" in /*) ;; *) outdir="$PWD/$outdir" ;; esac
  BK_STAGE=""; BK_PARTIAL=""
  trap backup_exit EXIT
  trap "exit 130" INT; trap "exit 143" TERM
  [ -z "$BK_DIR" ] || { if [ "$coord" = 1 ]; then echo yes; else echo no; fi; } > "$BK_DIR/kind" 2>/dev/null || true

  # (Coordinated, it stops and starts services: the Compose version note.)
  [ "$coord" = 0 ] || CMD_STARTS=1
  check_tools
  require_init
  # Encryption is on when BACKUP_ENCRYPT_TO names keys. Once backups were
  # encrypted, an empty setting is not taken as "off": that has to be said
  # with 'backup-key off', so a lost line cannot quietly turn it off.
  if [ -n "$BACKUP_ENCRYPT_TO" ]; then
    enc=1
    nkeys="$(backup_recipients | wc -l | tr -d ' ')"
    [ "$nkeys" -gt 0 ] || die "BACKUP_ENCRYPT_TO names no key (the file $BACKUP_ENCRYPT_TO has none); nothing was written"
    age_tool
    backup_recipient_args
  elif bk_state_has encrypted; then
    die "backups of this server were encrypted, but BACKUP_ENCRYPT_TO is now empty in $CONFIG_FILE. Put the key back (see 'eigenmatrix backup-key'), or run 'eigenmatrix backup-key off' to make unencrypted backups on purpose. Nothing was written"
  fi
  # The secrets kept encrypted: the archive takes the store, and is never
  # readable, as config.env and the database hold secrets too (and a bridge's
  # database its sign-in to the other network). Without backup keys it is
  # encrypted to the store's keys.
  local store=0 to_store=0
  BACKUP_HAS_STORE=0
  if store_on; then
    store=1; BACKUP_HAS_STORE=1
    store_seal
    if [ "$enc" = 0 ]; then
      enc=1; to_store=1; AGE_TO=()
      local r
      for r in $(store_recipients); do AGE_TO+=(-r "$r"); done
      nkeys=$(( ${#AGE_TO[@]} / 2 ))
      [ "$nkeys" -gt 0 ] || die "the secrets store lists no key to encrypt the archive to; nothing was written"
      age_tool
    fi
  fi
  if postgres_needed; then
    if [ "$DATABASE" = external ]; then
      local why; why="$(db_catalog -tAc 'SELECT 1' 2>&1)" \
        || die "the database server $DB_HOST:$DB_PORT cannot be reached: $(db_error "$why")"
    else
      db_ready || die "the database is not reachable; start the stack with 'eigenmatrix up' first"
    fi
    pg_tools_image || die "cannot prepare the PostgreSQL client tools"
  fi

  # The archive holds every secret of the server: it is made 600, in a folder
  # that, if this makes it, only its owner can open (700, from the umask).
  umask 077
  mkdir -p "$outdir" || die "cannot create $outdir"
  # A folder that was there already is left as it is (it may hold more than
  # these archives), but a writable one is pointed out.
  if [ -n "$(find "$outdir" -maxdepth 0 -perm /022 2>/dev/null)" ]; then
    warn "other users can change $outdir (mode $(stat -c %a "$outdir")): they could delete these archives or put others in their place, which a restore would then use. If the folder is for these backups only: chmod 700 $outdir"
  fi
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  archive="$outdir/matrix-backup-$ts.tar.gz"
  [ ! -e "$archive" ] && [ ! -e "$archive.age" ] || die "an archive for $ts already exists in $outdir"
  [ "$enc" = 0 ] || archive="$archive.age"
  partial="$archive.partial"
  [ -w "$outdir" ] || die "cannot write to $outdir"
  # Room for it, before anything stops (the sizes measured once, for the
  # manifest too).
  backup_sizes_before "$media"
  backup_space_check "$outdir" "$media" "$coord"
  # The database dumps are staged in DATA_DIR, next to the database they come
  # from, and never in the backup folder (often a share that is copied
  # elsewhere): the archive is the only thing written there.
  stage="$(mktemp -d "$DATA_DIR/.backup-$ts.XXXXXX")" || die "cannot write to $DATA_DIR"
  BK_STAGE="$stage"; BK_PARTIAL="$partial"   # (removed by backup_exit)
  ensure_dir "$stage" "$stage/db"

  # pg_dump reads from one snapshot, so each dump is consistent in itself.
  # Live, the server keeps running, and the dumps are not of one moment:
  # the bridges' follow, and the files (media among them) are archived
  # last. Coordinated, nothing that writes runs from here until the archive
  # is written, so every part is of the same moment.
  # (What can refuse the backup, before anything stops: custom/ too, which
  # may hold only what a restore takes, custom_tree_check.)
  BK_CUSTOM=no
  if [ -e "$CUSTOM_DIR" ] || [ -L "$CUSTOM_DIR" ]; then
    custom_tree_check "$CUSTOM_DIR" custom/ "$CUSTOM_DIR/" "A backup would hold what a restore refuses; nothing was written."
    BK_CUSTOM=yes
  fi
  [ "$AUTH" != mas ] || db_exists "$MAS_DB" || die "the sign-in service's database '$MAS_DB' does not exist on $DB_HOST; run 'eigenmatrix up' first"
  [ "$coord" = 0 ] || backup_stop_writers
  dbs=""; BK_DB_LINES=""
  if hs_is_synapse; then
    if [ "$AUTH" = mas ]; then
      # The homeserver's accounts, devices and tokens and the sign-in
      # service's belong together: both dumps are started at once, to keep
      # what changes between them small. They are still two snapshots, one
      # per database.
      info "dumping databases $DB_NAME and $MAS_DB (the sign-in service's), together"
      local mas_pid mas_rc=0
      db_run --as "$(role_of mas)" pg_dump -Fc -d "$MAS_DB" > "$stage/db/mas.dump" &
      mas_pid=$!
      db_run --as "$(role_of synapse)" pg_dump -Fc -d "$DB_NAME" > "$stage/db/synapse.dump" || { wait "$mas_pid" || true; die "could not dump database $DB_NAME"; }
      wait "$mas_pid" || mas_rc=$?
      [ "$mas_rc" = 0 ] || die "could not dump database $MAS_DB"
      [ "$(head -c5 "$stage/db/mas.dump")" = PGDMP ] || die "the dump of $MAS_DB is not valid"
    else
      info "dumping database $DB_NAME"
      db_run --as "$(role_of synapse)" pg_dump -Fc -d "$DB_NAME" > "$stage/db/synapse.dump" || die "could not dump database $DB_NAME"
    fi
    [ "$(head -c5 "$stage/db/synapse.dump")" = PGDMP ] || die "the dump of $DB_NAME is not valid"
    dbs="$DB_NAME"
    BK_DB_LINES="database.synapse=$DB_NAME owner $(role_of synapse)"
    if [ "$AUTH" = mas ]; then
      dbs="$dbs $MAS_DB"
      BK_DB_LINES+=$'\n'"database.mas=$MAS_DB owner $(role_of mas)"
    fi
  fi
  if [ "$ENABLE_MAUBOT" = true ]; then
    local mb_db; mb_db="$(db_of maubot)"
    db_exists "$mb_db" || die "Maubot's database '$mb_db' does not exist on $DB_HOST; run 'eigenmatrix up' first"
    info "dumping database $mb_db"
    db_run --as "$(role_of maubot)" pg_dump -Fc -d "$mb_db" > "$stage/db/maubot.dump" || die "could not dump database $mb_db"
    [ "$(head -c5 "$stage/db/maubot.dump")" = PGDMP ] || die "the dump of $mb_db is not valid"
    dbs="${dbs:+$dbs }$mb_db"
    [ -z "$BK_DB_LINES" ] || BK_DB_LINES+=$'\n'
    BK_DB_LINES+="database.maubot=$mb_db owner $(role_of maubot)"
  fi
  if postgres_needed; then
    for name in $(bridge_folders); do
      bridge_uses_db "$name" || continue
      db="$(db_of bridge "$name")"
      ! bridge_db_file "$name" || continue   # its database is a file in its folder, saved below
      if ! db_exists "$db"; then warn "bridge '$name' has no database '$db'; saving its folder only"; continue; fi
      info "dumping database $db"
      db_run --as "$(role_of bridge "$name")" pg_dump -Fc -d "$db" > "$stage/db/bridge_$name.dump" || die "could not dump database $db"
      [ "$(head -c5 "$stage/db/bridge_$name.dump")" = PGDMP ] || die "the dump of $db is not valid"
      dbs="${dbs:+$dbs }$db"
      [ -z "$BK_DB_LINES" ] || BK_DB_LINES+=$'\n'
      BK_DB_LINES+="database.bridge_$name=$db owner $(role_of bridge "$name")"
    done
  fi

  cp "$CONFIG_FILE" "$stage/config.env" || die "cannot copy $CONFIG_FILE"
  local settings=(config.env)
  if [ -f "$INTEGRATIONS_FILE" ]; then
    cp "$INTEGRATIONS_FILE" "$stage/integrations.env" || die "cannot copy $INTEGRATIONS_FILE"
    settings+=(integrations.env)
  fi
  # custom/, whole (it is small, and no service writes it).
  if [ "$BK_CUSTOM" = yes ]; then
    cp -a "$CUSTOM_DIR" "$stage/custom" || die "cannot copy $CUSTOM_DIR"
    # (Checked again as copied: it may have changed since.)
    custom_tree_check "$stage/custom" "custom/, as copied for the backup," "$CUSTOM_DIR/" "It changed while the backup ran; nothing was written."
    settings+=(custom)
  fi
  backup_sizes_after "$stage"
  backup_manifest "$dbs" "$media" "$coord" > "$stage/manifest.txt" || die "cannot write the manifest"
  # The secrets folder, wherever it is, as secrets/ (it is small).
  # Kept encrypted: the store, as secrets.age, and nothing readable of it.
  local secrets_item=secrets
  if [ "$store" = 1 ]; then
    cp "$SECRETS_STORE" "$stage/secrets.age" || die "cannot copy $SECRETS_STORE"
    secrets_item=secrets.age
  else
    # (By tar, which walks the folders without following a link: the
    # bridges' folders in it are theirs, and a running bridge could put a
    # link in place of a folder while they are copied; cp -a would follow
    # it on the way to the files below.)
    mkdir -m 700 -- "$stage/secrets" && tar_copy "$SECRETS_DIR" "$stage/secrets" || die "cannot copy $SECRETS_DIR"
  fi

  local items=() excludes=(--exclude=synapse/homeserver.pid --exclude='bridges/*/logs' --exclude='musicbot/logs'
    --exclude='.eigenmatrix-new.*' --exclude='.eigenmatrix-same-folder.*' --exclude='.diagnose.*' --exclude='secrets/bridges/*/.*.eigenmatrix')
  if hs_is_synapse; then
    items=(synapse)
  else
    [ ! -L "$DATA_DIR/homeserver" ] || die "refusing $DATA_DIR/homeserver: it is a symbolic link"
    [ -d "$DATA_DIR/homeserver" ] && items+=(homeserver)
    [ -f "$DATA_DIR/.eigenmatrix-homeserver" ] && items+=(.eigenmatrix-homeserver)
  fi
  if [ -d "$DATA_DIR/proxy/traefik/acme" ] && [ ! -L "$DATA_DIR/proxy" ] && [ ! -L "$DATA_DIR/proxy/traefik" ] && [ ! -L "$DATA_DIR/proxy/traefik/acme" ]; then
    items+=(proxy/traefik/acme)
  fi
  [ -f "$LOCK_FILE" ] && items+=(versions.lock)
  [ -d "$DATA_DIR/bridges" ] && items+=(bridges)
  # With AUTH=mas: the sign-in service's folder, and the record of the switch.
  [ -d "$DATA_DIR/mas" ] && items+=(mas)
  [ -d "$DATA_DIR/draupnir" ] && items+=(draupnir)
  [ -d "$DATA_DIR/ntfy" ] && items+=(ntfy)
  [ -d "$DATA_DIR/maubot" ] && items+=(maubot)
  [ -d "$DATA_DIR/baibot" ] && items+=(baibot)
  [ ! -L "$DATA_DIR/fetchery-bot" ] || die "refusing $DATA_DIR/fetchery-bot: it is a symbolic link"
  [ -d "$DATA_DIR/fetchery-bot" ] && items+=(fetchery-bot)
  [ ! -L "$DATA_DIR/musicbot" ] || die "refusing $DATA_DIR/musicbot: it is a symbolic link"
  [ ! -L "$DATA_DIR/musicbot/data" ] || die "refusing $DATA_DIR/musicbot/data: it is a symbolic link"
  [ -d "$DATA_DIR/musicbot/data" ] && items+=(musicbot/data)
  [ ! -L "$DATA_DIR/valkey" ] || die "refusing $DATA_DIR/valkey: it is a symbolic link"
  [ -d "$DATA_DIR/valkey" ] && items+=(valkey)
  [ ! -L "$DATA_DIR/topologies" ] || die "refusing $DATA_DIR/topologies: it is a symbolic link"
  if [ -d "$DATA_DIR/topologies" ]; then
    local _tf
    while IFS= read -r -d '' _tf; do
      [ ! -L "$_tf" ] || die "refusing $_tf: symbolic links are not allowed in $DATA_DIR/topologies"
    done < <(find "$DATA_DIR/topologies" -mindepth 1 -print0)
    items+=(topologies)
  fi
  [ -f "$(auth_state_file)" ] && items+=("$AUTH_STATE_FILE_NAME")
  # With a provider (AUTH=synapse): the issuer its links belong to.
  [ -f "$(oidc_issuer_file)" ] && items+=("$OIDC_ISSUER_RECORD")
  # The accounts taken out of double puppeting (double_puppet_drop).
  [ -f "$(double_puppet_excluded_file)" ] && items+=("$DOUBLE_PUPPET_EXCLUDED_NAME")
  # Live: a bridge with its database in a file, if it runs, is stopped for
  # the copy of its folder into the stage (seconds) and started again; the
  # archive takes that copy, under the folder's own name. (Coordinated, it
  # is stopped already.)
  if [ "$coord" = 0 ]; then
    local running
    running=" $(backup_running | words) "
    for name in $(bridge_folders); do
      case "$running" in *" bridge-$name "*) ;; *) continue ;; esac
      [ -d "$DATA_DIR/bridges/$name" ] && bridge_db_file "$name" || continue
      info "stopping bridge '$name' for the copy of its database, a file in its folder"
      ensure_dir "$stage/bridge-copies"
      backup_look "bridge-$name"
      backup_stop "bridge-$name"
      mkdir -m 700 -- "$stage/bridge-copies/$name" && tar_copy "$DATA_DIR/bridges/$name" "$stage/bridge-copies/$name" || die "cannot copy $DATA_DIR/bridges/$name"
      rm -rf "$stage/bridge-copies/$name/logs"
      backup_resume || back=1
      copies+=("bridge-copies/$name")
      excludes+=(--anchored "--exclude=bridges/$name" --no-anchored)
    done
    [ ${#copies[@]} = 0 ] || excludes+=("--transform=s,^bridge-copies/,bridges/,S")
    local eco_svc eco_dir
    for eco_svc in draupnir ntfy maubot baibot fetchery-bot valkey; do
      case "$running" in *" $eco_svc "*) ;; *) continue ;; esac
      eco_dir="$DATA_DIR/$eco_svc"
      [ -d "$eco_dir" ] || continue
      info "stopping $eco_svc for a clean copy of its persistent state"
      ensure_dir "$stage/svc-copies"
      backup_look "$eco_svc"
      backup_stop "$eco_svc"
      mkdir -m 700 -- "$stage/svc-copies/$eco_svc" && tar_copy "$eco_dir" "$stage/svc-copies/$eco_svc" || die "cannot copy $eco_dir"
      backup_resume || back=1
      copies+=("svc-copies/$eco_svc")
      excludes+=(--anchored "--exclude=$eco_svc" --no-anchored)
    done
    case "$running" in *" music-bot "*)
      if [ -d "$DATA_DIR/musicbot/data" ]; then
        info "stopping music-bot for a clean copy of its persistent state"
        ensure_dir "$stage/svc-copies"
        backup_look music-bot
        backup_stop music-bot
        mkdir -p -m 700 -- "$stage/svc-copies/musicbot/data" && tar_copy "$DATA_DIR/musicbot/data" "$stage/svc-copies/musicbot/data" || die "cannot copy $DATA_DIR/musicbot/data"
        backup_resume || back=1
        copies+=("svc-copies/musicbot/data")
        excludes+=(--anchored "--exclude=musicbot/data" --no-anchored)
      fi ;;
    esac
    if hs_is_rust; then
      local _hs_svc; _hs_svc="$(hs_service_name)"
      case "$running" in *" $_hs_svc "*)
        if [ -d "$DATA_DIR/homeserver" ]; then
          info "stopping $_hs_svc briefly for a crash-consistent RocksDB snapshot"
          ensure_dir "$stage/svc-copies"
          backup_look "$_hs_svc"
          backup_stop "$_hs_svc"
          mkdir -m 700 -- "$stage/svc-copies/homeserver" && tar_copy "$DATA_DIR/homeserver" "$stage/svc-copies/homeserver" || die "cannot copy $DATA_DIR/homeserver"
          backup_resume || back=1
          copies+=("svc-copies/homeserver")
          excludes+=(--anchored "--exclude=homeserver" --no-anchored)
        fi ;;
      esac
    fi
    case "${copies[*]:-}" in *svc-copies/*) excludes+=("--transform=s,^svc-copies/,,S") ;; esac
  fi
  # Coordinated, with media: the uploads, the copies of other servers' media
  # and the link previews are archived once the services run again, so that
  # they are down only for the dumps and the other files (the thumbnails
  # among them). The homeserver writes each of these files once, under a
  # name of its own, and never changes it, so every file of the stopped
  # moment is archived as it was then; one deleted meanwhile (media
  # retention, an expired link preview) is not, and one added since is
  # there too, which nothing refers to. As the homeserver runs, and can put
  # a link in place of a folder at any moment, this part is written by a tar
  # that walks the folders itself, never following a link (never by a
  # list of names, whose folders on the way would be followed), and as
  # RUN_UID, inside the media folder (media_run): its stream follows the
  # rest, written while stopped, in one archive.
  # MEDIA_DIR outside DATA_DIR: its content under the same names as from
  # DATA_DIR's own folder (tar is given ./<name> there, and renames it), so
  # that an archive does not depend on where the media was; the old copy a
  # move may have left in DATA_DIR is not taken.
  local mroot="$DATA_DIR" mpre=synapse/media_store mtrans=() mitems=() separate_media="$media"
  if hs_is_rust; then
    # Rust homeservers store media inside RocksDB (homeserver/db), already
    # archived above; disable Synapse media_store split/media.taken handling
    # while keeping $media intact for backup.last reporting.
    separate_media=0
  elif [ "$MEDIA_SEPARATE" = 1 ]; then
    mroot="$MEDIA_DIR"; mpre=.
    # (The folder itself, ".", too: synapse/media_store/ as from DATA_DIR.)
    mtrans=('--transform=s,^\.\(/\|$\),synapse/media_store\1,S')
    excludes+=(--anchored --exclude=synapse/media_store "--exclude=./$MEDIA_MARKER_NAME" "--exclude=./$MEDIA_RETIRED_NAME"
      --exclude=./lost+found --exclude=./.snapshot '--exclude=./#recycle' --exclude=./@eaDir
      '--exclude=./.before-restore-*' '--exclude=./.restore.*' --no-anchored)
    [ "$separate_media" = 0 ] || mitems=("${mtrans[@]}" -C "$MEDIA_DIR" .)
  fi
  local later=() t
  if hs_is_rust; then
    :
  elif [ "$separate_media" = 0 ]; then
    excludes+=(--exclude=synapse/media_store)
  elif [ "$coord" = 1 ]; then
    for t in local_content remote_content url_cache; do
      [ ! -d "$mroot/$mpre/$t" ] || later+=("$t")
    done
  fi
  BK_TAR_ERR="$stage/tar.messages"
  if [ ${#later[@]} -gt 0 ]; then
    for t in "${later[@]}"; do excludes+=(--anchored "--exclude=$mpre/$t" --no-anchored); done
    info "writing everything but the uploads, other servers' media and link previews, while stopped"
    tar -cf "$stage/files.tar" "${excludes[@]}" -C "$stage" manifest.txt "${settings[@]}" db "$secrets_item" \
      -C "$DATA_DIR" "${items[@]}" ${mitems[@]+"${mitems[@]}"} || rc=$?
    case "$rc" in 0|1) rc=0 ;; *) die "tar failed (exit $rc)" ;; esac
    backup_resume || back=1
    info "writing the archive: the uploads, other servers' media and link previews, as $RUN_UID:$RUN_GID"
    BK_TAR_HEAD="$stage/files.tar"; BK_TAR_BLOCKS="$(tar_blocks "$BK_TAR_HEAD")"
    [ -n "$BK_TAR_BLOCKS" ] || die "cannot read back $BK_TAR_HEAD"
    local rel=(); for t in "${later[@]}"; do rel+=("./$t"); done
    BK_TAKEN_BASE="$(tar -tf "$stage/files.tar" | grep -c -E '^synapse/media_store/.' || true)"
    BK_TAKEN=1 BK_TAR_MEDIA=1 backup_tar '--transform=s,^\./,synapse/media_store/,S' "${rel[@]}"
    BK_TAR_HEAD=""
  else
    if hs_is_rust; then info "writing the archive (embedded RocksDB media)"
    elif [ "$separate_media" = 1 ]; then info "writing the archive (with media)"
    else info "writing the archive (without media)"; fi
    BK_TAKEN_BASE=0
    BK_TAKEN="$separate_media" backup_tar "${excludes[@]}" -C "$stage" manifest.txt "${settings[@]}" db "$secrets_item" ${copies[@]+"${copies[@]}"} -C "$DATA_DIR" "${items[@]}" \
      ${mitems[@]+"${mitems[@]}"}
    # Coordinated: everything is started again now, before the archive is
    # read back. One that does not come back makes the command end with
    # EXIT_UNREADY, once the archive is in place.
    if [ "$coord" = 1 ]; then backup_resume || back=1; fi
  fi
  rc="$BK_TAR_RC"
  # (Its messages; with the media, tar's listing is there too.)
  grep '^tar: ' "$BK_TAR_ERR" >&2 || true
  # GNU tar exits 1 when a file changed while it was read (new media arriving).
  case "$rc" in 0) ;; 1) warn "some files changed while they were saved; the archive is still usable" ;; *) die "tar failed (exit $rc)" ;; esac
  rm -rf "$stage"
  if [ "$enc" = 0 ]; then
    tar -tzf "$partial" >/dev/null || die "the archive did not read back correctly"
  else
    is_age_file "$partial" || die "the encrypted archive did not read back correctly"
    # Read it all back: the checksum lets anyone check a copy without the key.
    sum="$(sha256sum < "$partial" | cut -c1-64)" || die "the archive did not read back correctly"
  fi
  chmod 600 "$partial" && mv "$partial" "$archive" || die "cannot move the archive into place"
  if [ "$enc" = 1 ]; then
    printf '%s  %s\n' "$sum" "$(basename "$archive")" > "$archive.sha256" && chmod 600 "$archive.sha256" \
      || die "cannot write $archive.sha256"
    # (One line says backups were encrypted, since when: it is not added again.)
    [ "$to_store" = 1 ] || bk_state_has encrypted || bk_state_add "encrypted $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    if [ "$to_store" = 1 ]; then
      # With the store's key in a file without passphrase here, prove it
      # opens what was written (read all of it, write nothing).
      if [ -n "$SECRETS_IDENTITY" ] && [ -r "$SECRETS_IDENTITY" ] && ! is_age_file "$SECRETS_IDENTITY"; then
        local cst=()
        key_identity "$SECRETS_IDENTITY"
        [[ $- == *e* ]] && errexit=1
        set +e
        age_decrypt "$archive" 2>/dev/null | tar -tzf - >/dev/null 2>&1
        cst=("${PIPESTATUS[@]}")
        [ "$errexit" = 0 ] || set -e
        [ "${cst[0]}${cst[1]}" = 00 ] || die "the new archive $archive did not read back completely with SECRETS_IDENTITY; it is kept, but do not rely on it"
        info "checked: SECRETS_IDENTITY opens the new archive completely"
      fi
    # With the private key on this server, prove it opens what was written.
    elif [ -n "$BACKUP_IDENTITY" ] && [ -r "$BACKUP_IDENTITY" ]; then
      local mine r match=0 theirs
      key_identity "$BACKUP_IDENTITY"; mine="$(identity_recipients)"; theirs=" $(backup_recipients | words) "
      for r in $mine; do case "$theirs" in *" $r "*) match=1 ;; esac; done
      if [ -n "$mine" ] && [ "$match" = 0 ]; then
        warn "BACKUP_IDENTITY ($BACKUP_IDENTITY) is not one of the keys in BACKUP_ENCRYPT_TO, so it cannot open the new archive; the archive was not checked"
      else
        ( backup_key_check --identity "$BACKUP_IDENTITY" "$archive" >/dev/null ) \
          || die "the new archive $archive did not read back completely with BACKUP_IDENTITY (see above); it is kept, but do not rely on it"
        info "checked: BACKUP_IDENTITY opens the new archive completely"
      fi
    fi
  fi

  [ -z "$BACKUP_KEEP" ] || backup_prune "$outdir" "$BACKUP_KEEP"
  # (Written: whatever fails from here on, this backup is not a failed one.)
  [ -z "$BK_DIR" ] || : > "$BK_DIR/done"
  ( backup_record_ok "$archive" "$enc" "$media" "$coord" ) || warn "the backup is written, but could not be recorded in $BACKUP_RECORD"
  if [ "$enc" = 1 ]; then
    info "backup written: $archive ($(du -h "$archive" | cut -f1), encrypted to $nkeys key(s)$([ "$to_store" = 0 ] || echo ' of the secrets store'); SHA-256 $sum in $(basename "$archive").sha256)"
    [ "$store" = 0 ] || echo "It holds the secrets as their encrypted store: restoring it needs the key that opens them$([ "$to_store" = 1 ] || echo ', as well as the backup key')."
    [ "$to_store" = 0 ] || echo "Backups have no key of their own (BACKUP_ENCRYPT_TO), so whoever holds the secrets' key opens them; 'eigenmatrix backup-key create' gives them one (docs/backups.md)."
    local plain; plain="$(plain_archives "$outdir")"
    [ "$plain" = 0 ] || warn "$plain older archive(s) in $outdir are not encrypted and still hold every secret of the server: delete them, or encrypt them with 'eigenmatrix backup encrypt <archive>'"
  else
    info "backup written: $archive ($(du -h "$archive" | cut -f1)); it is not encrypted and contains every secret of the server, keep it private"
    backup_hint "$BACKUP_CALLER"
  fi
  # Written and recorded, but a service it stopped is not ready again
  # (named above): EXIT_UNREADY, as for 'up'.
  if [ "$back" = 1 ]; then
    echo "error: the backup is written, but not everything it stopped is ready again: $BK_NOT_BACK" >&2
    exit "$EXIT_UNREADY"
  fi
}

# 'backup encrypt <archive>...': encrypt archives made before encryption was
# switched on, to the current keys, and remove the readable originals. Only
# once a key has been shown to open a backup (backup-key check), so that
# nothing readable is given up for something nobody can open.
backup_encrypt_run() {
  [ $# -gt 0 ] || die "usage: eigenmatrix backup encrypt <archive>..."
  local f out sum verify=0 st=()
  [ -n "$BACKUP_ENCRYPT_TO" ] || die "backups are not encrypted yet; run 'eigenmatrix backup-key create' first"
  age_tool
  backup_recipient_args
  if [ -n "$BACKUP_IDENTITY" ] && [ -r "$BACKUP_IDENTITY" ]; then
    verify=1; key_identity "$BACKUP_IDENTITY"
  elif [ -z "$(bk_last_check)" ]; then
    die "no key has been shown yet to open a backup encrypted to the current keys. Run 'eigenmatrix backup', then 'eigenmatrix backup-key check' with the key you keep, then this again. Nothing was changed"
  fi
  umask 077
  for f in "$@"; do
    [ -f "$f" ] || die "no such archive: $f"
    if is_age_file "$f"; then info "$f is already encrypted"; continue; fi
    case "$f" in *.tar.gz) ;; *) die "$f is not named like a eigenmatrix archive (matrix-backup-<time>.tar.gz)" ;; esac
    out="$f.age"
    [ ! -e "$out" ] || die "$out already exists"
    tar -tzf "$f" manifest.txt >/dev/null 2>&1 || die "$f is not a readable eigenmatrix archive; it was left as it is"
    info "encrypting $f"
    "$AGE" -e "${AGE_TO[@]}" -o "$out.partial" "$f" || { rm -f "$out.partial"; die "age could not encrypt $f"; }
    if [ "$verify" = 1 ]; then
      set +e; age_decrypt "$out.partial" | cmp -s - "$f"; st=("${PIPESTATUS[@]}"); set -e
      [ "${st[0]}${st[1]}" = 00 ] || { rm -f "$out.partial"; die "the encrypted copy of $f did not decrypt to the same bytes with BACKUP_IDENTITY; $f was left as it is"; }
    fi
    sum="$(sha256sum < "$out.partial" | cut -c1-64)"
    chmod 600 "$out.partial"; touch -r "$f" "$out.partial"
    mv "$out.partial" "$out" || die "cannot move $out into place"
    printf '%s  %s\n' "$sum" "$(basename "$out")" > "$out.sha256"; chmod 600 "$out.sha256"
    rm -f "$f"
    info "$out written$([ "$verify" = 0 ] || echo ', checked with BACKUP_IDENTITY'); the readable $f is deleted"
  done
  echo "Deleting a file does not wipe its blocks on every disk (copy-on-write file systems, SSDs, and"
  echo "copies already made elsewhere keep them). Delete copies of the readable archives elsewhere too."
}

# ---------------------------------------------- backup verify & restore drill ----
#
# 'eigenmatrix backup verify [archive] [--identity FILE|-] [--secrets-identity FILE|-] [--drill] [--force-space]'
#
# Without --drill: checks the .sha256 sidecar (when present), decrypts (when
# encrypted) and reads every byte of the tar stream, checking expected archive
# entries. Never changes the server or unpacks anything.
#
# With --drill: after the integrity/decrypt check passes, unpacks into a
# private temporary staging folder, checks media count and signing key, starts
# an isolated scratch PostgreSQL container on an internal-only Docker network
# (no published ports, no anonymous volumes, no internet egress), restores
# every db/*.dump with pg_restore --exit-on-error --single-transaction, checks
# non-zero table counts in Synapse (and MAS if present), and starts a scratch
# Synapse container (federation off, no appservices/bridges, no published
# ports) to confirm http://127.0.0.1:8008/health returns 200. Bridges,
# hookshot, coturn and LiveKit are NEVER started, and live containers/files
# are NEVER touched.
BACKUP_VERIFY_USAGE="usage: eigenmatrix backup verify [archive] [--identity FILE|-] [--secrets-identity FILE|-] [--drill] [--force-space]"
DRILL_STAGE=""; DRILL_MEM_DIR=""; DRILL_NET=""; DRILL_PG_CTR=""; DRILL_SYN_CTR=""

drill_exit() {
  trap '' INT TERM
  [ -z "$DRILL_SYN_CTR" ] || docker rm -f -v "$DRILL_SYN_CTR" >/dev/null 2>&1 || true
  [ -z "$DRILL_PG_CTR" ] || docker rm -f -v "$DRILL_PG_CTR" >/dev/null 2>&1 || true
  [ -z "$DRILL_NET" ] || docker network rm "$DRILL_NET" >/dev/null 2>&1 || true
  [ -z "$DRILL_MEM_DIR" ] || rm -rf --one-file-system -- "$DRILL_MEM_DIR" 2>/dev/null || true
  [ -z "$DRILL_STAGE" ] || rm -rf --one-file-system -- "$DRILL_STAGE" 2>/dev/null || true
  DRILL_SYN_CTR=""; DRILL_PG_CTR=""; DRILL_NET=""; DRILL_MEM_DIR=""; DRILL_STAGE=""
  return 0
}

# Create an isolated internal-only scratch Docker network for a restore drill,
# picking a free /27 subnet that does not collide with any existing Docker
# network, NETWORK_SUBNET, or host route.
drill_create_network() { # <network name>
  local net="$1" used=() subs r dev start k idx oct3 oct4 cand ok
  while read -r subs; do
    for r in $subs; do [[ $r =~ ^[0-9.]+/[0-9]+$ ]] && used+=("$r"); done
  done < <(docker network ls -q 2>/dev/null | xargs -r docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' 2>/dev/null || true)
  [ -z "$NETWORK_SUBNET" ] || used+=("$NETWORK_SUBNET")
  while read -r r dev; do
    [[ $r =~ ^[0-9.]+/[0-9]+$ ]] && used+=("$r")
  done < <(host_routes)
  start=$(( ($$ * 7 + RANDOM) % 2048 ))
  for ((k = 0; k < 40; k++)); do
    idx=$(( (start + k * 13) % 2048 ))
    oct3=$(( idx / 8 ))
    oct4=$(( (idx % 8) * 32 ))
    cand="10.254.$oct3.$oct4/27"
    ok=1
    for r in ${used[@]+"${used[@]}"}; do
      if cidr_overlap "$r" "$cand"; then ok=0; break; fi
    done
    [ "$ok" = 1 ] || continue
    if docker network create --internal --subnet "$cand" --label "$ONEOFF_LABEL=$COMPOSE_PROJECT" "$net" >/dev/null 2>&1; then
      return 0
    fi
  done
  docker network create --internal --label "$ONEOFF_LABEL=$COMPOSE_PROJECT" "$net" >/dev/null 2>&1
}

# Extract the live server's signing key ("ed25519:<id> <pubkey>") from its
# running /_matrix/key/v2/server response, without needing jq.
drill_live_key_from_api() {
  if [ -n "$PROXY_NETWORK" ] && [ ! -f "$COMPOSE_FILE" ]; then return 1; fi
  local body compact vk
  body="$(web_curl homeserver /_matrix/key/v2/server -fsS -m 5 2>/dev/null)" || return 1
  compact="$(printf '%s' "$body" | tr -d ' \t\r\n')"
  vk="$(printf '%s' "$compact" | sed -n 's/.*"verify_keys":{\("ed25519:[^"]*":{"key":"[^"]*"}\).*/\1/p')"
  if [[ $vk =~ ^\"(ed25519:[^\"]+)\":\{\"key\":\"([^\"]+)\"\}$ ]]; then
    echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
    return 0
  fi
  return 1
}

# Pick the newest backup archive in BACKUP_DIR (matrix-backup-*.tar.gz[.age],
# falling back to any *.tar.gz or *.tar.gz.age there).
backup_newest_archive() { # <dir>
  local a
  a="$(backup_archives "$1" | tail -1)"
  if [ -n "$a" ]; then echo "$a"; return 0; fi
  [ -d "$1" ] || return 0
  find "$1" -maxdepth 1 -type f \( -name '*.tar.gz' -o -name '*.tar.gz.age' \) -printf '%T@ %p\n' 2>/dev/null \
    | LC_ALL=C sort -n | tail -1 | sed 's/^[^ ]* //'
}

backup_listing_complete() { # reads tar -tz listing on stdin
  local list; list="$(cat)"
  grep -qx manifest.txt <<<"$list" || return 1
  if grep -qx db/synapse.dump <<<"$list"; then
    grep -qx secrets/signing.key <<<"$list" || grep -qx secrets.age <<<"$list"
  elif grep -qx homeserver/config.toml <<<"$list"; then
    grep -q '^homeserver/db/.' <<<"$list" \
      && { grep -q '^secrets/' <<<"$list" || grep -qx secrets.age <<<"$list"; }
  else
    return 1
  fi
}

backup_verify_run() {
  local archive="" identity="" sidentity="" drill=0
  tar_check
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help|help) echo "$BACKUP_VERIFY_USAGE"; return 0 ;;
      --drill) drill=1 ;;
      --force-space) SPACE_FORCE=1 ;;
      --identity) [ $# -ge 2 ] || die "--identity needs a file (or - for standard input)"; identity="$2"; shift ;;
      --identity=*) identity="${1#--identity=}" ;;
      --secrets-identity) [ $# -ge 2 ] || die "--secrets-identity needs a file (or - for standard input)"; sidentity="$2"; shift ;;
      --secrets-identity=*) sidentity="${1#--secrets-identity=}" ;;
      -*) die "$BACKUP_VERIFY_USAGE" ;;
      *) [ -z "$archive" ] || die "$BACKUP_VERIFY_USAGE"; archive="$1" ;;
    esac
    shift
  done
  { [ "$identity" != - ] || [ "$sidentity" != - ]; } || die "only one of --identity and --secrets-identity can read standard input"

  if [ -z "$archive" ]; then
    archive="$(backup_newest_archive "$BACKUP_DIR")"
    [ -n "$archive" ] || die "no backup archive found in $BACKUP_DIR; run 'eigenmatrix backup' first, or name one"
  fi
  [ -f "$archive" ] || die "no such archive: $archive"
  case "$archive" in /*) ;; *) archive="$PWD/$archive" ;; esac

  local mode=integrity
  if is_age_file "$archive" || [[ $archive == *.age ]]; then mode=decrypt; fi

  verify_fail() { # <reason> <detail message>
    ( backup_state_put_verified failed "$archive" "$mode" "$1" ) || warn "could not record verification failure in $BACKUP_STATE"
    if [ "$drill" = 1 ]; then
      ( backup_state_put_drill failed "$archive" "$mode" ) || warn "could not record drill failure in $BACKUP_STATE"
    fi
    die "$2"
  }
  drill_fail() { # <step> <message>
    ( backup_state_put_drill failed "$archive" "$1" ) || warn "could not record drill failure in $BACKUP_STATE"
    die "restore drill failed ($1): $2"
  }

  # Step 1: Verify .sha256 sidecar if present.
  if [ -f "$archive.sha256" ]; then
    local expected actual
    expected="$(awk 'NR==1 { print $1 }' "$archive.sha256" 2>/dev/null || true)"
    if [[ ! $expected =~ ^[0-9a-fA-F]{64}$ ]]; then
      verify_fail "invalid checksum file" "$archive.sha256 is not a valid SHA-256 checksum file"
    fi
    actual="$(sha256sum < "$archive" | cut -c1-64)" || verify_fail "cannot read archive" "cannot read $archive"
    if [ "${actual,,}" != "${expected,,}" ]; then
      verify_fail "SHA-256 checksum mismatch" "$archive does not match $archive.sha256 (expected $expected, got $actual)"
    fi
    info "checksum ok: $(basename "$archive").sha256"
  fi

  # Step 2: Full readability (and decryption when encrypted) with tar -tz.
  local out st=() n tries=1 age_err have_store_id=0
  if [ "$mode" = decrypt ]; then
    age_tool
    if [ -n "$identity" ] || [ -n "$BACKUP_IDENTITY" ] || [ -z "$SECRETS_IDENTITY$SECRETS_IDENTITY_COMMAND$sidentity" ]; then
      key_identity "$identity" || die "$(key_needed_message "$archive")"
      [ -n "$identity" ] || [ -z "$SECRETS_IDENTITY$SECRETS_IDENTITY_COMMAND$sidentity" ] || tries=2
    else
      store_identity "$sidentity" || die "$(key_needed_message "$archive")"
      have_store_id=1
    fi
    info "verifying and decrypting $archive"
    while :; do
      out="$( { age_decrypt "$archive" 2> >(sed 's/^/age-said /' >&3) | tar -tzf - 2>/dev/null
                echo "exit-codes ${PIPESTATUS[0]} ${PIPESTATUS[1]}"; } 3>&1 )" || true
      read -r -a st < <(printf '%s\n' "$out" | grep '^exit-codes ' | tail -1 | cut -d' ' -f2-)
      age_err="$(printf '%s\n' "$out" | sed -n 's/^age-said //p')"
      if [ "${st[0]:-1}" != 0 ] && [ "$tries" = 2 ] && [[ $age_err == *"no identity matched"* ]]; then
        tries=1
        info "BACKUP_IDENTITY does not open it; trying the key of the secrets"
        store_identity "$sidentity" || die "$(key_needed_message "$archive")"
        have_store_id=1
        continue
      fi
      break
    done
    [ "${st[0]:-1}" = 0 ] || verify_fail "decryption failed" "$(age_failure "$archive" "$age_err")"
    [ "${st[1]:-1}" = 0 ] || verify_fail "unreadable tar archive" "$archive decrypts, but what is inside is not a readable archive"
    if ! printf '%s\n' "$out" | backup_listing_complete; then
      verify_fail "incomplete backup archive" "$archive decrypts, but is not a complete eigenmatrix backup (missing manifest.txt, homeserver database or signing key)"
    fi
    n="$(printf '%s\n' "$out" | grep -vc -e '^age-said ' -e '^exit-codes ')"
    if [ -n "$BACKUP_ENCRYPT_TO" ]; then
      local mine theirs r
      mine="$(identity_recipients)"; theirs=" $(backup_recipients | words) "
      if [ -z "$mine" ]; then
        ( bk_state_checked unknown "$archive" ) || true
      else
        for r in $mine; do
          ( bk_state_checked "$r" "$archive" ) || true
          case "$theirs" in *" $r "*) ;; *) warn "this key opens $(basename "$archive") but is not one of the keys new backups are encrypted to (BACKUP_ENCRYPT_TO): it will not open the next ones" ;; esac
        done
      fi
    fi
    ( backup_state_put_verified ok "$archive" decrypt ) || warn "could not record verification in $BACKUP_STATE"
    info "ok: $archive decrypts completely ($n entries, every part authenticated)"
  else
    [ -z "$identity" ] || warn "$archive is not encrypted; --identity is not needed"
    info "verifying $archive"
    local tar_rc=0
    out="$(tar -tzf "$archive" 2>/dev/null)" || tar_rc=$?
    [ "$tar_rc" = 0 ] || verify_fail "unreadable tar archive" "$archive is damaged, cut short or not a readable tar.gz archive"
    if ! printf '%s\n' "$out" | backup_listing_complete; then
      verify_fail "incomplete backup archive" "$archive is not a complete eigenmatrix backup (missing manifest.txt, homeserver database or signing key)"
    fi
    n="$(printf '%s\n' "$out" | grep -c .)"
    ( backup_state_put_verified ok "$archive" integrity ) || warn "could not record verification in $BACKUP_STATE"
    info "ok: $archive is intact ($n entries)"
  fi

  [ "$drill" = 1 ] || return 0

  # Step 3: Isolated restore drill (--drill).
  check_tools
  check_run_ids
  DRILL_STAGE=""; DRILL_MEM_DIR=""; DRILL_NET=""; DRILL_PG_CTR=""; DRILL_SYN_CTR=""
  trap drill_exit EXIT
  trap "exit 130" INT; trap "exit 143" TERM

  # Check free space on the staging file system before unpacking.
  local stage_parent mf mdata mdbs mmedia mfiles mhow asize
  stage_parent="$(dirname "$DATA_DIR")"
  if [ ! -d "$stage_parent" ]; then
    mkdir -p "$stage_parent" || drill_fail unpack "cannot create $stage_parent"
  fi
  if [ ! -w "$stage_parent" ] && [ -d "$DATA_DIR" ] && [ -w "$DATA_DIR" ]; then
    stage_parent="$DATA_DIR"
  fi
  if [ "$mode" = decrypt ]; then
    mf="$(set +o pipefail; age_decrypt "$archive" 2>/dev/null | tar -xzOf - --occurrence=1 manifest.txt 2>/dev/null || true)"
  else
    mf="$(set +o pipefail; tar -xzOf "$archive" --occurrence=1 manifest.txt 2>/dev/null || true)"
  fi
  mget() { sed -n "s|^$1=||p" <<<"$mf" | head -1; }
  local mhs; mhs="$(mget homeserver)"
  mdata="$(mget size_data)"; mdbs="$(mget size_databases)"
  mmedia="$(mget size_media_estimate)"; mfiles="$(mget files_media_estimate)"
  if [[ $mdata =~ ^[0-9]+$ ]] && [[ $mdbs =~ ^[0-9]+$ ]]; then
    [[ $mmedia =~ ^[0-9]+$ ]] || mmedia=0
    [[ $mfiles =~ ^[0-9]+$ ]] || mfiles=0
    local df_files; df_files="$(mget files_data | tr -cd 0-9)"; [ -n "$df_files" ] || df_files=0
    if [ "$mhs" = tuwunel ] || [ "$mhs" = continuwuity ]; then
      space_plan_add "$stage_parent" $(( (mdata * 2 + mdbs) * 11 / 10 )) $(( df_files * 2 ))
      mhow="as its manifest says: twice $(space_human "$mdata") for unpacked + drill RocksDB copy and $(space_human "$mdbs") of database in $stage_parent, and 10% more"
    else
      space_plan_add "$stage_parent" $(( (mdata + mdbs + mmedia) * 11 / 10 )) $(( df_files + mfiles ))
      mhow="as its manifest says: $(space_human "$mdata") unpacked, $(space_human "$mdbs") of database and $(space_human "$mmedia") of media in $stage_parent, and 10% more"
    fi
  else
    asize="$(stat -c %s -- "$archive")"
    space_plan_add "$stage_parent" $(( asize * 3 ))
    mhow="three times the archive's size ($(space_human "$asize")) in $stage_parent"
  fi
  if ! ( space_plan_check "the restore drill" "$mhow" ); then
    ( backup_state_put_drill failed "$archive" space ) || warn "could not record drill failure in $BACKUP_STATE"
    exit 1
  fi

  # Unpack into a private 0700 staging folder (never touching live DATA_DIR or SECRETS_DIR).
  umask 077
  if [ "$stage_parent" = "$DATA_DIR" ]; then
    DRILL_STAGE="$(mktemp -d "$DATA_DIR/.drill.XXXXXX")" || drill_fail unpack "cannot create staging folder in $DATA_DIR"
  else
    DRILL_STAGE="$(mktemp -d "$stage_parent/.$(basename "$DATA_DIR").drill.XXXXXX")" || drill_fail unpack "cannot create staging folder next to $DATA_DIR"
  fi
  chmod 700 "$DRILL_STAGE"
  local astage="$DRILL_STAGE/archive"
  mkdir -m 700 "$astage" || drill_fail unpack "cannot create $astage"
  info "unpacking $archive into temporary drill staging folder"
  if [ "$mode" = decrypt ]; then
    set +e
    age_decrypt "$archive" 2>"$DRILL_STAGE/decrypt.err" | tar -xzf - -C "$astage" --no-same-owner
    st=("${PIPESTATUS[@]}")
    set -e
    [ "${st[0]}" = 0 ] || drill_fail decrypt "$(age_failure "$archive" "$(cat "$DRILL_STAGE/decrypt.err" 2>/dev/null)")"
    [ "${st[1]}" = 0 ] || drill_fail unpack "cannot unpack $archive"
  else
    tar -xzf "$archive" -C "$astage" --no-same-owner || drill_fail unpack "cannot unpack $archive"
  fi

  # Reject symlinks, FIFOs, devices and sockets in every archive path we read.
  drill_must_be_reg() { # <path> <label>
    [ ! -L "$1" ] && [ -f "$1" ] || drill_fail unpack "archive entry '$2' is missing or not a regular file (symlink or special file refused)"
  }
  drill_must_be_dir() { # <path> <label>
    [ ! -L "$1" ] && [ -d "$1" ] || drill_fail unpack "archive entry '$2' is not a real directory (symlink or special file refused)"
  }
  drill_no_specials() { # <dir> <label>
    local bad
    bad="$(find "$1" \( -type l -o -type p -o -type s -o -type b -o -type c \) -print -quit 2>/dev/null || true)"
    [ -z "$bad" ] || drill_fail unpack "archive '$2' holds a symlink or special file (${bad#"$astage"/}); refused"
  }
  drill_must_be_reg "$astage/manifest.txt" manifest.txt
  if [ -e "$astage/media.taken" ] || [ -L "$astage/media.taken" ]; then
    drill_must_be_reg "$astage/media.taken" media.taken
  fi
  if [ -e "$astage/versions.lock" ] || [ -L "$astage/versions.lock" ]; then
    drill_must_be_reg "$astage/versions.lock" versions.lock
  fi
  dmeta() { sed -n "s|^$1=||p" "$astage/manifest.txt" | head -1; }
  local fmt arch_server arch_hs
  fmt="$(dmeta format)"
  [ "$fmt" = "$BACKUP_FORMAT" ] || drill_fail unpack "$archive has backup format '$fmt'; this eigenmatrix reads format $BACKUP_FORMAT"
  arch_server="$(dmeta server_name)"
  [ -n "$arch_server" ] || drill_fail unpack "manifest.txt has no server_name"
  arch_hs="$(dmeta homeserver)"; [ -n "$arch_hs" ] || arch_hs=synapse

  if [ "$arch_hs" = tuwunel ] || [ "$arch_hs" = continuwuity ]; then
    drill_must_be_dir "$astage/homeserver" homeserver
    drill_no_specials "$astage/homeserver" homeserver
    drill_must_be_reg "$astage/homeserver/config.toml" homeserver/config.toml
    drill_must_be_dir "$astage/homeserver/db" homeserver/db
    if [ -e "$astage/db" ] || [ -L "$astage/db" ]; then
      drill_must_be_dir "$astage/db" db
      drill_no_specials "$astage/db" db
    fi
    local d
    for d in "$astage"/db/*.dump; do
      [ -e "$d" ] || [ -L "$d" ] || continue
      drill_must_be_reg "$d" "db/$(basename "$d")"
      ( dump_part "$d" >/dev/null ) || drill_fail unpack "unknown dump $(basename "$d") in archive"
    done
    local drill_hs_img="" drill_env_var arch_hs_lock="" arch_hs_mf="" set_hs_img=""
    if [ "$arch_hs" = tuwunel ]; then
      set_hs_img="$SET_TUWUNEL_IMAGE"; drill_env_var="TUWUNEL_CONFIG"
      arch_hs_lock="$(lock_get_in "$astage/versions.lock" tuwunel)"
      arch_hs_mf="$(dmeta image.tuwunel)"
      if [ -n "$set_hs_img" ]; then drill_hs_img="$set_hs_img"
      else
        drill_hs_img="$(lock_get_in "$LOCK_FILE" tuwunel)"
        [ -n "$drill_hs_img" ] || drill_hs_img="$arch_hs_lock"
        [ -n "$drill_hs_img" ] || drill_hs_img="$arch_hs_mf"
        [ -n "$drill_hs_img" ] || drill_hs_img="$TUWUNEL_REPO:latest"
        [[ $drill_hs_img =~ ^ghcr\.io/matrix-construct/tuwunel(@sha256:[0-9a-f]{64}|:[A-Za-z0-9._-]+(@sha256:[0-9a-f]{64})?)$ ]] \
          || drill_fail unpack "untrusted Tuwunel image in archive: $drill_hs_img"
      fi
    else
      set_hs_img="$SET_CONTINUWUITY_IMAGE"; drill_env_var="CONDUWUIT_CONFIG"
      arch_hs_lock="$(lock_get_in "$astage/versions.lock" continuwuity)"
      arch_hs_mf="$(dmeta image.continuwuity)"
      if [ -n "$set_hs_img" ]; then drill_hs_img="$set_hs_img"
      else
        drill_hs_img="$(lock_get_in "$LOCK_FILE" continuwuity)"
        [ -n "$drill_hs_img" ] || drill_hs_img="$arch_hs_lock"
        [ -n "$drill_hs_img" ] || drill_hs_img="$arch_hs_mf"
        [ -n "$drill_hs_img" ] || drill_hs_img="$CONTINUWUITY_REPO:latest"
        [[ $drill_hs_img =~ ^ghcr\.io/continuwuity/continuwuity(@sha256:[0-9a-f]{64}|:[A-Za-z0-9._-]+(@sha256:[0-9a-f]{64})?)$ ]] \
          || drill_fail unpack "untrusted Continuwuity image in archive: $drill_hs_img"
      fi
    fi
    local drill_probe_img="$SET_NGINX_IMAGE" arch_ng_lock=""
    if [ -z "$drill_probe_img" ]; then
      drill_probe_img="$(lock_get_in "$LOCK_FILE" nginx)"
      if [ -z "$drill_probe_img" ]; then
        arch_ng_lock="$(lock_get_in "$astage/versions.lock" nginx)"
        if [ -n "$arch_ng_lock" ]; then
          [[ $arch_ng_lock =~ ^nginx(@sha256:[0-9a-f]{64}|:[A-Za-z0-9._-]+(@sha256:[0-9a-f]{64})?)$ ]] \
            || drill_fail unpack "untrusted nginx image in archive: $arch_ng_lock"
          drill_probe_img="$arch_ng_lock"
        fi
      fi
      [ -n "$drill_probe_img" ] || drill_probe_img="nginx:1-alpine"
    fi

    DRILL_NET="${COMPOSE_PROJECT}-drill-$$"
    drill_create_network "$DRILL_NET" || drill_fail "$arch_hs" "could not create isolated Docker network $DRILL_NET"

    # If the Rust archive also includes PostgreSQL dumps (e.g. Maubot), verify
    # every db/*.dump in an isolated scratch PostgreSQL container.
    if compgen -G "$astage/db/*.dump" >/dev/null; then
      local drill_pg_image="$SET_POSTGRES_IMAGE" arch_pg_lock="" arch_pg_mf=""
      if [ -z "$drill_pg_image" ]; then
        drill_pg_image="$(lock_get_in "$LOCK_FILE" postgres)"
        if [ -z "$drill_pg_image" ]; then
          arch_pg_lock="$(lock_get_in "$astage/versions.lock" postgres)"
          arch_pg_mf="$(dmeta image.postgres)"
          for _pimg in "$arch_pg_lock" "$arch_pg_mf"; do
            [ -n "$_pimg" ] || continue
            [[ $_pimg =~ ^postgres(@sha256:[0-9a-f]{64}|:[A-Za-z0-9._-]+(@sha256:[0-9a-f]{64})?)$ ]] \
              || drill_fail unpack "untrusted PostgreSQL image in archive: $_pimg"
            drill_pg_image="$_pimg"; break
          done
        fi
        [ -n "$drill_pg_image" ] || drill_pg_image="postgres:$POSTGRES_MAJOR-alpine"
      fi
      local pg_srv pg_srv_major pg_img_major
      pg_srv="$(dmeta postgres_server)"; pg_srv_major="${pg_srv%%.*}"
      if [[ $pg_srv_major =~ ^[0-9]+$ ]]; then
        pg_img_major="$(pg_image_major "$drill_pg_image")"
        if [[ $pg_img_major =~ ^[0-9]+$ ]] && [ "$pg_srv_major" -gt "$pg_img_major" ]; then
          drill_pg_image="postgres:$pg_srv_major-alpine"
        fi
      fi
      local drill_pg_pw; drill_pg_pw="$(rand)"
      mkdir -m 700 "$DRILL_STAGE/pgdata" "$DRILL_STAGE/pgsecrets"
      printf '%s' "$drill_pg_pw" > "$DRILL_STAGE/pgsecrets/pw"
      chmod 600 "$DRILL_STAGE/pgsecrets/pw"
      if [ "$(id -u)" = 0 ]; then
        chown "$RUN_UID:$RUN_GID" "$DRILL_STAGE/pgdata" "$DRILL_STAGE/pgsecrets" "$DRILL_STAGE/pgsecrets/pw"
      fi
      DRILL_PG_CTR="${COMPOSE_PROJECT}-drill-$$-postgres"
      info "starting scratch PostgreSQL ($drill_pg_image) to verify archived database dumps"
      ONEOFF_KEEP=1 oneoff "$drill_pg_image" -d \
        --name "$DRILL_PG_CTR" \
        --network "$DRILL_NET" --network-alias postgres \
        -u "$RUN_UID:$RUN_GID" \
        -e POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password \
        -e "POSTGRES_INITDB_ARGS=--encoding=UTF8 --lc-collate=C --lc-ctype=C" \
        -e PGDATA=/var/lib/postgresql/data/pgdata \
        -v "$DRILL_STAGE/pgdata:/var/lib/postgresql/data" \
        -v "$DRILL_STAGE/pgsecrets/pw:/run/secrets/postgres_password:ro" \
        --tmpfs "/var/run/postgresql:rw,nosuid,nodev,size=1m,mode=0700,uid=$RUN_UID,gid=$RUN_GID" \
        >/dev/null || drill_fail postgres "could not start scratch PostgreSQL container"
      local pg_up=0 i
      for ((i = 0; i < 60; i++)); do
        if docker exec "$DRILL_PG_CTR" pg_isready -q -h 127.0.0.1 -U postgres >/dev/null 2>&1; then pg_up=1; break; fi
        [ "$(docker inspect -f '{{.State.Running}}' "$DRILL_PG_CTR" 2>/dev/null || echo false)" = true ] \
          || drill_fail postgres "scratch PostgreSQL exited before becoming ready"
        sleep 1
      done
      [ "$pg_up" = 1 ] || drill_fail postgres "scratch PostgreSQL did not become ready in time"
      local dump b db tbls
      for dump in "$astage"/db/*.dump; do
        [ -f "$dump" ] || continue
        b="$(basename "$dump" .dump)"; db="$b"
        info "restoring db/$b.dump into scratch database $db"
        docker exec "$DRILL_PG_CTR" psql -v ON_ERROR_STOP=1 -U postgres -d postgres \
          -c "CREATE DATABASE $(sql_ident "$db") ENCODING 'UTF8' LC_COLLATE 'C' LC_CTYPE 'C' TEMPLATE template0;" >/dev/null \
          || drill_fail pg_restore "could not create scratch database $db"
        docker exec -i "$DRILL_PG_CTR" pg_restore -U postgres -d "$db" --no-owner --no-acl --exit-on-error --single-transaction < "$dump" \
          || drill_fail pg_restore "pg_restore failed for db/$b.dump"
        tbls="$(docker exec "$DRILL_PG_CTR" psql -U postgres -d "$db" -tAc \
          "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind IN ('r','p') AND n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%'" 2>/dev/null | tr -d '[:space:]')" || tbls=0
        [[ $tbls =~ ^[0-9]+$ ]] && [ "$tbls" -gt 0 ] || drill_fail tables "restored database $db has no tables"
        info "database $db ok: $tbls tables"
      done
    fi
    mkdir -m 700 "$DRILL_STAGE/hsdb" "$DRILL_STAGE/hstmp"
    cp -a "$astage/homeserver/db/." "$DRILL_STAGE/hsdb/" || drill_fail unpack "cannot copy archive RocksDB directory"
    cat > "$DRILL_STAGE/hs.toml" <<EOF
[global]
server_name = "$arch_server"
database_path = "/var/lib/homeserver"
address = ["0.0.0.0"]
port = [8008]
allow_federation = false
allow_registration = false
EOF
    if [ "$arch_hs" = continuwuity ]; then
      echo 'allow_check_for_updates = false' >> "$DRILL_STAGE/hs.toml"
    else
      cat >> "$DRILL_STAGE/hs.toml" <<'EOF'

[global.database.pool]
max_workers = 128
EOF
    fi
    chmod 644 "$DRILL_STAGE/hs.toml"
    if [ "$(id -u)" = 0 ]; then
      chown -R "$RUN_UID:$RUN_GID" "$DRILL_STAGE/hsdb" "$DRILL_STAGE/hstmp"
    fi
    DRILL_SYN_CTR="${COMPOSE_PROJECT}-drill-$$-$arch_hs"
    info "starting scratch $arch_hs ($drill_hs_img) on isolated network $DRILL_NET (federation off)"
    ONEOFF_KEEP=1 oneoff "$drill_hs_img" -d \
      --name "$DRILL_SYN_CTR" \
      --network "$DRILL_NET" --network-alias hs \
      -u "$RUN_UID:$RUN_GID" \
      -e "$drill_env_var=/etc/homeserver/config.toml" \
      -e "HOME=/tmp" \
      -v "$DRILL_STAGE/hs.toml:/etc/homeserver/config.toml:ro" \
      -v "$DRILL_STAGE/hsdb:/var/lib/homeserver" \
      -v "$DRILL_STAGE/hstmp:/tmp" \
      >/dev/null || drill_fail "$arch_hs" "could not start scratch $arch_hs container"

    local hs_ok=0 i timeout_s="$HEALTH_TIMEOUT" body=""
    [[ $timeout_s =~ ^[0-9]+$ ]] && [ "$timeout_s" -ge 30 ] || timeout_s=60
    for ((i = 0; i < timeout_s; i++)); do
      body="$(oneoff "$drill_probe_img" --network "$DRILL_NET" --entrypoint curl -- -fsS -m 5 http://hs:8008/_matrix/client/versions 2>/dev/null || true)"
      if [[ $body == *'"versions"'* ]]; then hs_ok=1; break; fi
      if [ "$(docker inspect -f '{{.State.Running}}' "$DRILL_SYN_CTR" 2>/dev/null || echo false)" != true ]; then
        docker logs --tail 30 "$DRILL_SYN_CTR" >&2 2>/dev/null || true
        drill_fail "$arch_hs" "scratch $arch_hs exited before answering /_matrix/client/versions"
      fi
      sleep 1
    done
    [ "$hs_ok" = 1 ] || { docker logs --tail 30 "$DRILL_SYN_CTR" >&2 2>/dev/null || true; drill_fail "$arch_hs" "scratch $arch_hs did not answer /_matrix/client/versions within ${timeout_s}s"; }
    info "$arch_hs ok: scratch homeserver opened RocksDB and answered /_matrix/client/versions"
    ( backup_state_put_drill ok "$archive" ) || warn "could not record drill success in $BACKUP_STATE"
    info "restore drill complete: $archive restored and verified in isolation (live stack untouched)"
    drill_exit
    trap - EXIT INT TERM
    return 0
  fi

  drill_must_be_dir "$astage/db" db
  drill_no_specials "$astage/db" db
  drill_must_be_reg "$astage/db/synapse.dump" db/synapse.dump
  if [ -e "$astage/synapse" ] || [ -L "$astage/synapse" ]; then
    drill_must_be_dir "$astage/synapse" synapse
    if [ -e "$astage/synapse/media_store" ] || [ -L "$astage/synapse/media_store" ]; then
      drill_must_be_dir "$astage/synapse/media_store" synapse/media_store
    fi
  fi
  local d
  for d in "$astage"/db/*.dump; do
    [ -e "$d" ] || [ -L "$d" ] || continue
    drill_must_be_reg "$d" "db/$(basename "$d")"
    ( dump_part "$d" >/dev/null ) || drill_fail unpack "unknown dump $(basename "$d") in archive"
  done

  # Prepare a private in-memory (tmpfs) folder for the drill's signing key and
  # scratch Synapse secrets so secrets.age never touches persistent disk.
  if [ -d /dev/shm ] && [ -w /dev/shm ]; then
    DRILL_MEM_DIR="$(mktemp -d /dev/shm/eigenmatrix-drill.XXXXXX)" || drill_fail unpack "cannot create temporary memory folder in /dev/shm"
  elif [ -d /run ] && [ -w /run ]; then
    DRILL_MEM_DIR="$(mktemp -d /run/eigenmatrix-drill.XXXXXX)" || drill_fail unpack "cannot create temporary memory folder in /run"
  else
    DRILL_MEM_DIR="$DRILL_STAGE/synsecrets"
    mkdir -m 700 "$DRILL_MEM_DIR" || drill_fail unpack "cannot create $DRILL_MEM_DIR"
  fi
  chmod 700 "$DRILL_MEM_DIR"

  # Locate archive signing key (extracting ONLY signing.key from secrets.age into tmpfs).
  if [ -e "$astage/secrets.age" ] || [ -L "$astage/secrets.age" ]; then
    drill_must_be_reg "$astage/secrets.age" secrets.age
    age_tool
    if [ "$have_store_id" = 0 ]; then
      store_identity "$sidentity" || drill_fail unpack "archive holds encrypted secrets (secrets.age); pass --secrets-identity FILE or set SECRETS_IDENTITY"
      have_store_id=1
    fi
    set +e
    age_decrypt "$astage/secrets.age" 2>"$DRILL_STAGE/secrets.err" \
      | tar -x -C "$DRILL_MEM_DIR" --no-same-owner --anchored './signing.key' 2>/dev/null
    st=("${PIPESTATUS[@]}")
    if [ "${st[0]}" = 0 ] && [ "${st[1]}" != 0 ] && [ ! -e "$DRILL_MEM_DIR/signing.key" ] && [ ! -L "$DRILL_MEM_DIR/signing.key" ]; then
      age_decrypt "$astage/secrets.age" 2>"$DRILL_STAGE/secrets.err" \
        | tar -x -C "$DRILL_MEM_DIR" --no-same-owner --anchored 'signing.key' 2>/dev/null
      st=("${PIPESTATUS[@]}")
    fi
    set -e
    [ "${st[0]}" = 0 ] || drill_fail unpack "$(age_failure "the archive's secrets.age" "$(cat "$DRILL_STAGE/secrets.err" 2>/dev/null)")"
    [ "${st[1]}" = 0 ] || drill_fail unpack "the archive's secrets.age opens, but has no signing.key"
    drill_must_be_reg "$DRILL_MEM_DIR/signing.key" "secrets.age signing.key"
  else
    drill_must_be_dir "$astage/secrets" secrets
    drill_no_specials "$astage/secrets" secrets
    drill_must_be_reg "$astage/secrets/signing.key" secrets/signing.key
    cp --no-dereference "$astage/secrets/signing.key" "$DRILL_MEM_DIR/signing.key" \
      || drill_fail unpack "cannot copy archive signing.key"
  fi
  chmod 600 "$DRILL_MEM_DIR/signing.key"

  # Check media file count against media.taken / manifest estimate.
  local amedia taken est got
  amedia="$(dmeta media)"
  taken="$(sed -n 's/^entries=//p' "$astage/media.taken" 2>/dev/null | head -1 || true)"
  est="$(dmeta files_media_estimate)"
  if [ "$amedia" = included ]; then
    got="$(find "$astage/synapse/media_store" -mindepth 1 2>/dev/null | wc -l | tr -d ' ')"
    if [[ $taken =~ ^[0-9]+$ ]]; then
      [ "$got" = "$taken" ] || drill_fail media "media.taken records $taken entries, but $got were unpacked"
      info "media ok: $got entries match media.taken"
    elif [ "$got" = 0 ]; then
      drill_fail media "manifest says media is included, but 0 media entries were unpacked and media.taken is missing"
    elif [[ $est =~ ^[0-9]+$ ]] && [ "$got" -lt "$est" ]; then
      warn "archive has no media.taken; $got media entries unpacked (manifest estimate: $est)"
    else
      info "media ok: $got entries unpacked (manifest estimate: ${est:-unknown})"
    fi
  else
    info "media: excluded in this archive (--no-media)"
  fi

  # Check archive signing key parses cleanly and matches the live server when available.
  local arch_pub live_pub="" live_src=""
  arch_pub="$(signing_key_print "$DRILL_MEM_DIR/signing.key" 2>/dev/null || true)"
  [ -n "$arch_pub" ] || drill_fail signing-key "archive signing.key could not be parsed as an Ed25519 key"
  if ! store_locked && [ -f "$SECRETS_DIR/signing.key" ] && [ -r "$SECRETS_DIR/signing.key" ]; then
    live_pub="$(signing_key_print "$SECRETS_DIR/signing.key" 2>/dev/null || true)"
    live_src="$SECRETS_DIR/signing.key"
  fi
  if [ -z "$live_pub" ]; then
    if live_pub="$(drill_live_key_from_api)"; then
      live_src="live /_matrix/key/v2/server"
    fi
  fi
  if [ -n "$live_pub" ]; then
    if [ "$arch_pub" != "$live_pub" ]; then
      drill_fail signing-key "archive signing key ($arch_pub) does not match live server ($live_pub from $live_src)"
    fi
    info "signing key ok: ${arch_pub%% *} matches live server ($live_src)"
  else
    info "signing key ok: ${arch_pub%% *} parses cleanly (offline verification; no live server key available)"
  fi

  # Resolve PostgreSQL and Synapse images without touching live DATA_DIR or versions.lock.
  # Prefer trusted local config/versions.lock over the archive; validate any
  # image name read from the archive against the official repository patterns.
  drill_check_archive_image() { # <kind: synapse|postgres> <image> <trusted local image>
    local kind="$1" img="$2" trusted="$3"
    [ -n "$img" ] || return 0
    [ -z "$trusted" ] || [ "$img" != "$trusted" ] || return 0
    case "$kind" in
      synapse)
        [[ $img =~ ^matrixdotorg/synapse(@sha256:[0-9a-f]{64}|:[A-Za-z0-9._-]+(@sha256:[0-9a-f]{64})?)$ ]] \
          || drill_fail unpack "untrusted Synapse image in archive: $img" ;;
      postgres)
        [[ $img =~ ^postgres(@sha256:[0-9a-f]{64}|:[A-Za-z0-9._-]+(@sha256:[0-9a-f]{64})?)$ ]] \
          || drill_fail unpack "untrusted PostgreSQL image in archive: $img" ;;
    esac
  }
  local arch_syn_lock="" arch_syn_mf="" arch_pg_lock="" arch_pg_mf=""
  arch_syn_lock="$(lock_get_in "$astage/versions.lock" synapse)"
  arch_syn_mf="$(dmeta image.synapse)"
  arch_pg_lock="$(lock_get_in "$astage/versions.lock" postgres)"
  arch_pg_mf="$(dmeta image.postgres)"
  drill_check_archive_image synapse "$arch_syn_lock" "$SET_SYNAPSE_IMAGE"
  drill_check_archive_image synapse "$arch_syn_mf" "$SET_SYNAPSE_IMAGE"
  drill_check_archive_image postgres "$arch_pg_lock" "$SET_POSTGRES_IMAGE"
  drill_check_archive_image postgres "$arch_pg_mf" "$SET_POSTGRES_IMAGE"

  local drill_pg_image="" drill_syn_image=""
  if [ -n "$SET_SYNAPSE_IMAGE" ]; then drill_syn_image="$SET_SYNAPSE_IMAGE"
  elif [ -n "$SET_SYNAPSE_VERSION" ]; then drill_syn_image="matrixdotorg/synapse:$SET_SYNAPSE_VERSION"
  else
    drill_syn_image="$(lock_get_in "$LOCK_FILE" synapse)"
    [ -n "$drill_syn_image" ] || drill_syn_image="$arch_syn_lock"
    [ -n "$drill_syn_image" ] || drill_syn_image="$arch_syn_mf"
    [ -n "$drill_syn_image" ] || drill_syn_image="matrixdotorg/synapse:latest"
  fi
  if [ -n "$SET_POSTGRES_IMAGE" ]; then drill_pg_image="$SET_POSTGRES_IMAGE"
  else
    drill_pg_image="$(lock_get_in "$LOCK_FILE" postgres)"
    [ -n "$drill_pg_image" ] || drill_pg_image="$arch_pg_lock"
    [ -n "$drill_pg_image" ] || drill_pg_image="$arch_pg_mf"
    [ -n "$drill_pg_image" ] || drill_pg_image="postgres:$POSTGRES_MAJOR-alpine"
  fi
  local pg_srv pg_srv_major pg_img_major
  pg_srv="$(dmeta postgres_server)"
  pg_srv_major="${pg_srv%%.*}"
  if [[ $pg_srv_major =~ ^[0-9]+$ ]]; then
    pg_img_major="$(pg_image_major "$drill_pg_image")"
    if [[ $pg_img_major =~ ^[0-9]+$ ]] && [ "$pg_srv_major" -gt "$pg_img_major" ]; then
      drill_pg_image="postgres:$pg_srv_major-alpine"
      info "archive came from PostgreSQL $pg_srv_major; using $drill_pg_image for the drill"
    fi
  fi

  # Create an isolated internal-only Docker network (no internet egress).
  DRILL_NET="${COMPOSE_PROJECT}-drill-$$"
  drill_create_network "$DRILL_NET" || drill_fail postgres "could not create isolated Docker network $DRILL_NET"

  # Start scratch PostgreSQL (no published ports, no anonymous volumes).
  local drill_pg_pw
  drill_pg_pw="$(rand)"
  mkdir -m 700 "$DRILL_STAGE/pgdata" "$DRILL_STAGE/pgsecrets"
  printf '%s' "$drill_pg_pw" > "$DRILL_STAGE/pgsecrets/pw"
  chmod 600 "$DRILL_STAGE/pgsecrets/pw"
  if [ "$(id -u)" = 0 ]; then
    chown "$RUN_UID:$RUN_GID" "$DRILL_STAGE/pgdata" "$DRILL_STAGE/pgsecrets" "$DRILL_STAGE/pgsecrets/pw"
  fi
  DRILL_PG_CTR="${COMPOSE_PROJECT}-drill-$$-postgres"
  info "starting scratch PostgreSQL ($drill_pg_image) on isolated network $DRILL_NET"
  ONEOFF_KEEP=1 oneoff "$drill_pg_image" -d \
    --name "$DRILL_PG_CTR" \
    --network "$DRILL_NET" --network-alias postgres \
    -u "$RUN_UID:$RUN_GID" \
    -e POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password \
    -e "POSTGRES_INITDB_ARGS=--encoding=UTF8 --lc-collate=C --lc-ctype=C" \
    -e PGDATA=/var/lib/postgresql/data/pgdata \
    -v "$DRILL_STAGE/pgdata:/var/lib/postgresql/data" \
    -v "$DRILL_STAGE/pgsecrets/pw:/run/secrets/postgres_password:ro" \
    --tmpfs "/var/run/postgresql:rw,nosuid,nodev,size=1m,mode=0700,uid=$RUN_UID,gid=$RUN_GID" \
    >/dev/null || drill_fail postgres "could not start scratch PostgreSQL container"

  local i pg_up=0
  for ((i = 0; i < 60; i++)); do
    if docker exec "$DRILL_PG_CTR" pg_isready -q -h 127.0.0.1 -U postgres >/dev/null 2>&1; then
      pg_up=1; break
    fi
    if [ "$(docker inspect -f '{{.State.Running}}' "$DRILL_PG_CTR" 2>/dev/null || echo false)" != true ]; then
      docker logs --tail 20 "$DRILL_PG_CTR" >&2 2>/dev/null || true
      drill_fail postgres "scratch PostgreSQL exited before becoming ready"
    fi
    sleep 1
  done
  [ "$pg_up" = 1 ] || { docker logs --tail 20 "$DRILL_PG_CTR" >&2 2>/dev/null || true; drill_fail postgres "scratch PostgreSQL did not become ready in time"; }

  # Restore every db/*.dump into fresh databases in the scratch PostgreSQL.
  local dump b db
  for dump in "$astage"/db/*.dump; do
    [ -f "$dump" ] || continue
    b="$(basename "$dump" .dump)"
    db="$b"
    info "restoring db/$b.dump into scratch database $db"
    docker exec "$DRILL_PG_CTR" psql -v ON_ERROR_STOP=1 -U postgres -d postgres \
      -c "CREATE DATABASE $(sql_ident "$db") ENCODING 'UTF8' LC_COLLATE 'C' LC_CTYPE 'C' TEMPLATE template0;" >/dev/null \
      || drill_fail pg_restore "could not create scratch database $db"
    docker exec -i "$DRILL_PG_CTR" pg_restore -U postgres -d "$db" --no-owner --no-acl --exit-on-error --single-transaction < "$dump" \
      || drill_fail pg_restore "pg_restore failed for db/$b.dump"
  done

  # Verify non-zero table/row counts in Synapse (and MAS if db/mas.dump is present).
  local syn_tables syn_schema syn_deltas syn_users
  syn_tables="$(docker exec "$DRILL_PG_CTR" psql -U postgres -d synapse -tAc \
    "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind IN ('r','p') AND n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%'" 2>/dev/null | tr -d '[:space:]')" || syn_tables=0
  [[ $syn_tables =~ ^[0-9]+$ ]] && [ "$syn_tables" -gt 0 ] || drill_fail tables "restored Synapse database has no tables"
  syn_schema="$(docker exec "$DRILL_PG_CTR" psql -U postgres -d synapse -tAc "SELECT count(*) FROM schema_version" 2>/dev/null | tr -d '[:space:]')" || syn_schema=""
  [[ $syn_schema =~ ^[0-9]+$ ]] && [ "$syn_schema" -gt 0 ] || drill_fail tables "restored Synapse database has no rows in schema_version"
  syn_deltas="$(docker exec "$DRILL_PG_CTR" psql -U postgres -d synapse -tAc "SELECT count(*) FROM applied_schema_deltas" 2>/dev/null | tr -d '[:space:]')" || syn_deltas=""
  [[ $syn_deltas =~ ^[0-9]+$ ]] && [ "$syn_deltas" -gt 0 ] || drill_fail tables "restored Synapse database has no rows in applied_schema_deltas"
  syn_users="$(docker exec "$DRILL_PG_CTR" psql -U postgres -d synapse -tAc "SELECT count(*) FROM users" 2>/dev/null | tr -d '[:space:]')" || syn_users=""
  [[ $syn_users =~ ^[0-9]+$ ]] || drill_fail tables "restored Synapse database has no readable users table"
  info "synapse database ok: $syn_tables tables, $syn_deltas schema deltas, $syn_users user(s)"

  if [ -f "$astage/db/mas.dump" ]; then
    local mas_tables mas_migs
    mas_tables="$(docker exec "$DRILL_PG_CTR" psql -U postgres -d mas -tAc \
      "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind IN ('r','p') AND n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%'" 2>/dev/null | tr -d '[:space:]')" || mas_tables=0
    [[ $mas_tables =~ ^[0-9]+$ ]] && [ "$mas_tables" -gt 0 ] || drill_fail tables "restored MAS database has no tables"
    mas_migs="$(docker exec "$DRILL_PG_CTR" psql -U postgres -d mas -tAc "SELECT count(*) FROM _sqlx_migrations" 2>/dev/null | tr -d '[:space:]')" || mas_migs=""
    [[ $mas_migs =~ ^[0-9]+$ ]] && [ "$mas_migs" -gt 0 ] || drill_fail tables "restored MAS database has no rows in _sqlx_migrations"
    info "mas database ok: $mas_tables tables, $mas_migs migrations"
  fi

  # Start a minimal, isolated scratch Synapse against the scratch PostgreSQL
  # (internal network only, no published ports, federation off, no appservices/bridges)
  # and confirm http://127.0.0.1:8008/health returns 200.
  # Ephemeral secrets live in DRILL_MEM_DIR (tmpfs); archive app secrets are never copied.
  mkdir -m 700 "$DRILL_STAGE/syndata" "$DRILL_STAGE/syndata/media_store" "$DRILL_STAGE/syntmp"
  local f_esc="${drill_pg_pw//\\/\\\\}"
  printf '*:*:*:*:%s\n' "${f_esc//:/\\:}" > "$DRILL_MEM_DIR/pgpass"
  local sname
  for sname in registration_shared_secret macaroon_secret_key form_secret; do
    rand > "$DRILL_MEM_DIR/$sname"
  done
  cat > "$DRILL_STAGE/syndata/homeserver.yaml" <<EOF
server_name: $(yaml_str "$arch_server")
public_baseurl: "http://127.0.0.1:8008/"
pid_file: /data/homeserver.pid
report_stats: false
listeners:
  - port: 8008
    tls: false
    type: http
    bind_addresses: ['127.0.0.1']
    resources:
      - names: [client]
        compress: false
database:
  name: psycopg2
  args:
    user: "postgres"
    passfile: /run/secrets/synapse_pgpass
    dbname: "synapse"
    host: "postgres"
    port: 5432
    cp_min: 1
    cp_max: 5
log_config: "/data/log.config"
media_store_path: /data/media_store
signing_key_path: /run/secrets/signing_key
registration_shared_secret_path: /run/secrets/registration_shared_secret
macaroon_secret_key_path: /run/secrets/macaroon_secret_key
form_secret_path: /run/secrets/form_secret
enable_registration: false
federation_domain_whitelist: []
trusted_key_servers: []
suppress_key_server_warning: true
send_federation: false
url_preview_enabled: false
EOF
  cat > "$DRILL_STAGE/syndata/log.config" <<'EOF'
version: 1
formatters:
  precise:
    format: '%(asctime)s - %(name)s - %(levelname)s - %(message)s'
handlers:
  console:
    class: logging.StreamHandler
    formatter: precise
root:
  level: WARNING
  handlers: [console]
disable_existing_loggers: false
EOF
  chmod 600 "$DRILL_MEM_DIR"/*
  chmod 644 "$DRILL_STAGE/syndata/homeserver.yaml" "$DRILL_STAGE/syndata/log.config"
  if [ "$(id -u)" = 0 ]; then
    chown -R "$RUN_UID:$RUN_GID" "$DRILL_STAGE/syndata" "$DRILL_STAGE/syntmp" "$DRILL_MEM_DIR"
  fi

  DRILL_SYN_CTR="${COMPOSE_PROJECT}-drill-$$-synapse"
  info "starting scratch Synapse ($drill_syn_image) on isolated network $DRILL_NET (federation and bridges off)"
  ONEOFF_KEEP=1 oneoff "$drill_syn_image" -d \
    --name "$DRILL_SYN_CTR" \
    --network "$DRILL_NET" \
    -u "$RUN_UID:$RUN_GID" \
    -e SYNAPSE_CONFIG_PATH=/data/homeserver.yaml \
    -v "$DRILL_STAGE/syndata:/data" \
    -v "$DRILL_STAGE/syntmp:/tmp" \
    -v "$DRILL_MEM_DIR/signing.key:/run/secrets/signing_key:ro" \
    -v "$DRILL_MEM_DIR/pgpass:/run/secrets/synapse_pgpass:ro" \
    -v "$DRILL_MEM_DIR/registration_shared_secret:/run/secrets/registration_shared_secret:ro" \
    -v "$DRILL_MEM_DIR/macaroon_secret_key:/run/secrets/macaroon_secret_key:ro" \
    -v "$DRILL_MEM_DIR/form_secret:/run/secrets/form_secret:ro" \
    -- run --no-secrets-in-config \
    >/dev/null || drill_fail synapse "could not start scratch Synapse container"

  local syn_ok=0 code timeout_s="$HEALTH_TIMEOUT"
  [[ $timeout_s =~ ^[0-9]+$ ]] && [ "$timeout_s" -ge 30 ] || timeout_s=90
  for ((i = 0; i < timeout_s; i++)); do
    code="$(docker exec "$DRILL_SYN_CTR" curl -s -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8008/health 2>/dev/null || echo 000)"
    if [ "$code" = 200 ]; then syn_ok=1; break; fi
    if [ "$(docker inspect -f '{{.State.Running}}' "$DRILL_SYN_CTR" 2>/dev/null || echo false)" != true ]; then
      docker logs --tail 30 "$DRILL_SYN_CTR" >&2 2>/dev/null || true
      drill_fail synapse "scratch Synapse exited before answering /health"
    fi
    sleep 1
  done
  [ "$syn_ok" = 1 ] || { docker logs --tail 30 "$DRILL_SYN_CTR" >&2 2>/dev/null || true; drill_fail synapse "scratch Synapse did not answer HTTP 200 on /health within ${timeout_s}s"; }

  info "synapse ok: scratch homeserver answered HTTP 200 on /health"
  ( backup_state_put_drill ok "$archive" ) || warn "could not record drill success in $BACKUP_STATE"
  info "restore drill complete: $archive restored and verified in isolation (live stack untouched)"
  drill_exit
  trap - EXIT INT TERM
}

# ---------------------------------------------------------------- restore ----

# Restore with no config file yet (a new host): take the one from the
# archive, then stop so the operator can check it before anything happens.
restore_seed_config() {
  local archive="" identity="" sidentity="" tmp
  restore_args "$@"
  [ -n "$archive" ] && [ -f "$archive" ] || die "no config file at $CONFIG_FILE, and no archive given to take one from"
  # The two files, and custom/, are taken out of the archive into a private
  # folder next to the config file, then moved into place (custom/ as
  # restore_custom does, checked before anything is moved).
  tmp="$(mktemp -d "$(dirname "$CONFIG_FILE")/.restore-config.XXXXXX")" || die "cannot write next to $CONFIG_FILE"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT
  if is_age_file "$archive"; then
    age_tool
    key_identity "$identity" || die "$(key_needed_message "$archive")"
    local st=()
    set +e
    age_decrypt "$archive" 2>"$tmp/errors" | tar -xzf - -C "$tmp" --no-same-owner config.env integrations.env custom 2>"$tmp/tar-errors"
    st=("${PIPESTATUS[@]}"); set -e
    # tar may stop reading once it has what it was asked for, so age may be
    # cut off (141).
    case "${st[0]}" in 0|141) ;; *) die "$(age_failure "$archive" "$(cat "$tmp/errors")")" ;; esac
  else
    st=(0 0)
    tar -xzf "$archive" -C "$tmp" --no-same-owner config.env integrations.env custom 2>"$tmp/tar-errors" || st[1]=$?
  fi
  # An archive without integrations.env is fine (no bridges); any other
  # error (a full disk, a damaged archive) may have left a cut-off copy,
  # which must not become the config file.
  if [ "${st[1]}" != 0 ]; then
    local errs; errs="$(grep -Ev 'Not found in archive|Exiting with failure status due to previous errors' "$tmp/tar-errors" || true)"
    [ -z "$errs" ] || die "could not take config.env out of $archive: $(head -3 <<<"$errs" | paste -sd ' '); nothing was changed"
  fi
  [ -f "$tmp/config.env" ] || die "$archive has no config.env"
  [ ! -e "$tmp/custom" ] && [ ! -L "$tmp/custom" ] || custom_archive_check "$tmp/custom"
  chmod 600 "$tmp/config.env"; mv "$tmp/config.env" "$CONFIG_FILE"
  info "there was no config file, so the one from the backup is now $CONFIG_FILE"
  if [ ! -e "$INTEGRATIONS_FILE" ] && [ -f "$tmp/integrations.env" ]; then
    chmod 600 "$tmp/integrations.env"
    mv "$tmp/integrations.env" "$INTEGRATIONS_FILE" || die "could not take integrations.env from $archive"
    info "the backup's integrations file (bridges) is now $INTEGRATIONS_FILE"
  fi
  restore_custom "$tmp"
  rm -rf "$tmp"
  echo "Check it for this host (DATA_DIR, SECRETS_DIR, BIND_ADDRESS, ports, RUN_UID/RUN_GID,"
  echo "DB_HOST for an external database), then run the same restore command again."
}

data_dir_in_use() {
  [ -e "$DATA_DIR/synapse" ] || [ -e "$DATA_DIR/homeserver" ] || [ -f "$DATA_DIR/.eigenmatrix-homeserver" ] \
    || [ -e "$DATA_DIR/bridges" ] \
    || [ -n "$(ls -A "$DATA_DIR/postgres" 2>/dev/null)" ] || secrets_dir_in_use || store_on
}

# The secrets folder on disk holds a secret (it may be outside DATA_DIR).
secrets_dir_in_use() { [ -n "$(find "$SECRETS_HOME" -type f -print -quit 2>/dev/null)" ]; }

db_table_count() { # <database>: number of tables in it (fails if it cannot be read)
  local n
  n="$(db_run psql -d "$1" -tAc "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind IN ('r','p') AND n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%'")" || return 1
  n="${n//[!0-9]/}"; [ -n "$n" ] || return 1
  echo "$n"
}

db_locale_ok() { # <database>
  [ "$(db_run psql -d "$1" -tAc "SELECT datcollate || '|' || datctype || '|' || pg_encoding_to_char(encoding) FROM pg_database WHERE datname = current_database()")" = "C|C|UTF8" ]
}

create_db_sql() { echo "CREATE DATABASE $(sql_ident "$1") ENCODING 'UTF8' LC_COLLATE 'C' LC_CTYPE 'C' TEMPLATE template0 OWNER $(sql_ident "${2:-$DB_ADMIN_USER}");"; } # <database> [owner]

# The part of the server a dump is of, from its name in the archive:
# synapse, mas, or "bridge <name>" (bridge_<name>.dump). Restore puts it
# into that part's database and role on this server (part_db, role_of), so
# it may use other names, or another server, than the backup did.
dump_part() { # <dump file>
  local b; b="$(basename "$1" .dump)"
  case "$b" in
    synapse|mas|maubot) echo "$b" ;;
    bridge_?*) echo "bridge ${b#bridge_}" ;;
    *) die "the archive holds a dump eigenmatrix does not know, db/$b.dump" ;;
  esac
}
dump_target() { local p; p="$(dump_part "$1")" || exit 1; read -r -a p <<<"$p"; part_db "${p[@]}"; } # <dump file>

# Before anything changes: can every database be (re)created and loaded?
# With an administrator (DB_ADMIN_USER, or the bundled server's) that may
# make databases, a missing one is made and, with --force, one that holds
# data is replaced. Without one, each must be there, empty, and its role log
# in with the password the backup has for it (as db_roles_check checks).
restore_check_databases() { # <staging dir> <force> <may create databases: t/f>
  local f db tables parts=() part p i=0 t why=""
  if [ "$DATABASE" = external ] && [ -z "$DB_ADMIN_USER" ]; then
    for f in "$1"/db/*.dump; do [ ! -f "$f" ] || parts+=("$(dump_part "$f")"); done
    [ ${#parts[@]} -gt 0 ] || return 0
    db_roles_read "${parts[@]}"
    for part in "${parts[@]}"; do
      read -r -a p <<<"$part"
      db="$(part_db "${p[@]}")"
      ! t="$(db_role_unreachable "$i")" || die "cannot connect to the database server $DB_HOST:$DB_PORT (DB_SSLMODE=$DB_SSLMODE): $t. Nothing was changed"
      t="$(db_role_trouble "$i" "$db")"; i=$((i + 1))
      if [ -n "$t" ]; then
        why+=$'\n\n'"-- $db, the role of $(part_what "${p[@]}"): $t"$'\n'"$(db_part_sql verifiers "${p[@]}")"
        continue
      fi
      tables="$(db_table_count "$db")" || die "cannot read database '$db' on $DB_HOST as $db"
      [ "$tables" = 0 ] || why+=$'\n\n'"-- $db holds data, and eigenmatrix has no administrator (DB_ADMIN_USER) to replace it with: empty it there$([ "$2" = 1 ] || echo " (or restore elsewhere)"):"$'\n'"DROP DATABASE $(sql_ident "$db");"$'\n'"$(create_db_sql "$db" "$db")"$'\n'"REVOKE ALL ON DATABASE $(sql_ident "$db") FROM PUBLIC;"$'\n'"COMMENT ON DATABASE $(sql_ident "$db") IS $(sql_str "$(db_mark)");"
    done
    [ -z "$why" ] || die "the roles and databases on $DB_HOST:$DB_PORT are not ready for this backup (DB_ADMIN_USER is empty, so they are yours to make). Run this there, as a role that may make roles and databases (the passwords are the backup's, as verifiers), then restore again. Nothing was changed:$why"
    return 0
  fi
  # (Only databases and roles this server made are dropped or given a
  # password: db_marks_check.)
  local targets=()
  for f in "$1"/db/*.dump; do [ ! -f "$f" ] || targets+=("$(dump_target "$f")"); done
  [ ${#targets[@]} -eq 0 ] || db_marks_check "${targets[@]}"
  for f in "$1"/db/*.dump; do
    [ -f "$f" ] || continue
    db="$(dump_target "$f")"
    if db_exists "$db"; then
      tables="$(db_table_count "$db")" || die "cannot read database '$db' on $DB_HOST as $DB_ADMIN_USER"
      if [ "$tables" != 0 ]; then
        [ "$2" = 1 ] || die "database '$db' on $DB_HOST already holds data; use --force to replace it"
        [ "$3" = t ] || die "database '$db' holds data and $DB_ADMIN_USER may not make databases, so it cannot be replaced. Empty it (or drop and recreate it) and run restore again"
      elif [ "$3" != t ] && ! db_locale_ok "$db"; then
        die "database '$db' has the wrong locale or encoding. Recreate it like this, then run restore again:
  DROP DATABASE $(sql_ident "$db"); $(create_db_sql "$db" "$db")"
      fi
    elif [ "$3" != t ]; then
      die "database '$db' does not exist and $DB_ADMIN_USER may not make roles and databases. Create it, then run restore again:
  $(create_db_sql "$db" "$db")"
    fi
  done
}

# Before anything changes: every dump can be read by the client tools that
# will load it, those of the server it goes to (pg_tools_image's for an
# external server, the bundled server's own image). pg_restore reads no
# archive of a newer pg_dump's format (PostgreSQL 17's on 16 and older, for
# one): such a backup is refused here, naming both versions, not half way
# through the restore. One container, with no network, reads them all.
restore_dumps_readable() { # <staging dir>
  local img="$POSTGRES_IMAGE" out line f ver tools why=""
  [ "$DATABASE" != external ] || img="${PG_TOOLS_IMAGE:-$POSTGRES_IMAGE}"
  compgen -G "$1/db/*.dump" >/dev/null || return 0
  # (A line each: "tools <version>", then "<file>|ok" or "<file>|<why>".)
  out="$(oneoff "$img" --network none --user "$(id -u):$(id -g)" -v "$1/db:/dumps:ro" --entrypoint sh -- -c '
    echo "tools $(pg_restore --version | sed "s/[^0-9]*//")"
    for f in /dumps/*.dump; do
      if e="$(pg_restore -l "$f" 2>&1 >/dev/null)"; then echo "${f##*/}|ok"
      else echo "${f##*/}|$(printf "%s\n" "$e" | grep -v "^[[:space:]]*\$" | tail -n 1 | sed "s/^pg_restore: //; s/^error: //")"; fi
    done' 2>&1)" || die "could not read the archive's database dumps with $img: $(tail -n 1 <<<"$out")"
  tools="$(sed -n 's/^tools //p' <<<"$out")"
  while IFS= read -r line; do
    case "$line" in tools\ *|"") continue ;; *"|ok") continue ;; esac
    f="${line%%|*}"
    # (The pg_dump version is in the dump's header, the second version there:
    # the server's comes first.)
    ver="$(head -c 4096 "$1/db/$f" | LC_ALL=C tr -c '[:print:]' '\n' | grep -oE '^[0-9]+(\.[0-9]+)+' | sed -n 2p)"
    why+=$'\n'"  db/$f: made by pg_dump ${ver:-of a newer PostgreSQL}; pg_restore ${tools:-?} cannot read it (${line#*|})"
  done <<<"$out"
  [ -z "$why" ] || die "this backup's databases cannot be loaded with the client tools of PostgreSQL ${tools%%.*} ($img), the version of the server they would go to ($([ "$DATABASE" = external ] && echo "$DB_HOST:$DB_PORT" || echo "the bundled server, POSTGRES_MAJOR")):$why
Restore onto a server of the dumps' PostgreSQL version or newer$([ "$DATABASE" = external ] || echo " (POSTGRES_MAJOR)"). Nothing was changed"
}

restore_database() { # <dump file> <may create databases: t/f>
  local dump="$1" db part p
  part="$(dump_part "$dump")" || exit 1
  read -r -a p <<<"$part"
  db="$(part_db "${p[@]}")"
  if [ "$DATABASE" = bundled ] || [ -n "$DB_ADMIN_USER" ]; then
    if db_exists "$db" && [ "$2" = t ]; then
      [ "$DATABASE" = bundled ] || { db_have; db_ours d "$db"; } \
        || die "the database $db on $DB_HOST is not recorded as this server's (marker '$(db_mark)' and db_names); eigenmatrix drops no database but its own"
      db_admin -c "DROP DATABASE $(sql_ident "$db")" >/dev/null || die "could not drop database '$db'"
      [ "$DATABASE" = bundled ] || db_known_put del d "$db"
      DB_HAVE=""
    fi
    # Its role, given the password in the restored secrets folder (or a new
    # one), and the database, which belongs to it.
    db_app_ensure "${p[@]}" set
  fi
  # Loaded as the database's own role, without the owners and grants of the
  # server it came from: everything in it belongs to that role.
  info "loading database $db"
  db_run --as "$(role_of "${p[@]}")" pg_restore -d "$db" --no-owner --no-acl --exit-on-error --single-transaction < "$dump" \
    || die "loading database '$db' failed (see the message above)"
}

cmd_restore() { ( restore_run "$@" ); }

RESTORE_USAGE="usage: eigenmatrix restore <archive> [--force] [--take-over] [--force-space] [--identity FILE|-] [--secrets-identity FILE|-]"
restore_args() { # sets archive, identity, sidentity and force in the caller (and TAKE_OVER)
  while [ $# -gt 0 ]; do
    case "$1" in
      --force) force=1 ;;
      --force-space) SPACE_FORCE=1 ;;
      --take-over) TAKE_OVER=1 ;;
      --identity) [ $# -ge 2 ] || die "--identity needs a file (or - for standard input)"; identity="$2"; shift ;;
      --identity=*) identity="${1#--identity=}" ;;
      --secrets-identity) [ $# -ge 2 ] || die "--secrets-identity needs a file (or - for standard input)"; sidentity="$2"; shift ;;
      --secrets-identity=*) sidentity="${1#--secrets-identity=}" ;;
      -*) die "$RESTORE_USAGE" ;;
      *) [ -z "$archive" ] || die "$RESTORE_USAGE"; archive="$1" ;;
    esac
    shift
  done
  { [ "$identity" != - ] || [ "$sidentity" != - ]; } || die "only one of --identity and --secrets-identity can read standard input"
}

# Where restore_run is to put the secrets: kept encrypted (1) when this host
# keeps them so or names a key for them (config.env, --secrets-identity), as
# readable files (0) otherwise.
restore_store_wanted() { store_on || [ -n "$SECRETS_IDENTITY$SECRETS_IDENTITY_COMMAND$sidentity" ]; }

# Clean up after a restore that stopped before the server was replaced: the
# staging folder, its part in memory, and a tmpfs mounted for it.
RESTORE_STAGE=""; RESTORE_RT=""; RESTORE_MOUNTED=0; RESTORE_MSTAGE=""; RESTORE_STOPPED=0; RESTORE_STOPPED_IDS=()
restore_cleanup() {
  [ -z "$RESTORE_STAGE" ] || rm -rf -- "$RESTORE_STAGE"
  [ -z "$RESTORE_MSTAGE" ] || MEDIA_SOFT=1 media_run "$MEDIA_DIR" '[ ! -L "$1" ] && rm -rf --one-file-system -- "./$1"' "$RESTORE_MSTAGE" || true
  # (Stopped for the media's unpacking, and the restore stopped before
  # anything was replaced: only the exact containers stopped are started again.)
  if [ "$RESTORE_STOPPED" = 1 ] && [ "${#RESTORE_STOPPED_IDS[@]}" -gt 0 ]; then
    echo "==> starting the homeserver again (the restore stopped before anything was replaced)" >&2
    docker start "${RESTORE_STOPPED_IDS[@]}" >/dev/null 2>&1 || echo "warning: could not start it again; 'eigenmatrix up' does" >&2
  fi
  [ -z "$RESTORE_RT" ] || rm -rf -- "$RESTORE_RT"
  [ "$RESTORE_MOUNTED" = 0 ] || runtime_unmount >/dev/null 2>&1 || true
}

# The settings files' copies from the archive, and its custom/, next to the
# config file, once nothing can refuse the restore any more: the
# operator's config.env stays in charge, the archive's copy is put next to
# it for comparison when the two differ; the same for integrations.env;
# custom/ as restore_custom says.
restore_settings_copies() { # <staging folder>
  local stage="$1"
  if [ "$(sha256sum < "$stage/config.env")" != "$(sha256sum < "$CONFIG_FILE")" ]; then
    cp "$stage/config.env" "$CONFIG_FILE.from-backup" && chmod 600 "$CONFIG_FILE.from-backup"
    warn "$CONFIG_FILE differs from the one in the backup; using yours. The backup's copy is in $CONFIG_FILE.from-backup"
  fi
  # The same for the integrations file. Having none means every integration
  # is off, so a backup that had one says so plainly.
  if [ -f "$stage/integrations.env" ]; then
    if [ ! -f "$INTEGRATIONS_FILE" ]; then
      cp "$stage/integrations.env" "$INTEGRATIONS_FILE.from-backup" && chmod 600 "$INTEGRATIONS_FILE.from-backup"
      warn "the backup has an integrations file but $INTEGRATIONS_FILE does not exist, so its bridges stay switched off (their data is restored). To use the backup's settings: mv $INTEGRATIONS_FILE.from-backup $INTEGRATIONS_FILE and run 'eigenmatrix up'"
    elif [ "$(sha256sum < "$stage/integrations.env")" != "$(sha256sum < "$INTEGRATIONS_FILE")" ]; then
      cp "$stage/integrations.env" "$INTEGRATIONS_FILE.from-backup" && chmod 600 "$INTEGRATIONS_FILE.from-backup"
      warn "$INTEGRATIONS_FILE differs from the one in the backup; using yours. The backup's copy is in $INTEGRATIONS_FILE.from-backup"
    fi
  fi

  restore_custom "$stage"
}

# custom/ as a whole, for comparison: its folders' and files' names, and
# the files' content.
custom_tree_sum() { # <folder>
  ( cd -P -- "$1" && { find . -mindepth 1 -printf '%y %P\n' | LC_ALL=C sort; find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum; } ) | sha256sum | cut -c1-64
}

# What restore may take from an archive's custom/ (unpacked into a private
# folder: the staging folder, or for restore_seed_config one next to the
# config file). tar has already left out absolute names (it takes them as
# relative, inside the folder) and refused a name with '..' (the restore
# stops there); it made links as links, and a link to a place outside the
# folder only as an empty file until the end, so nothing of the archive was
# written outside the folder. What is refused here, before anything is
# put in place: what custom/ may not hold (custom_tree_check, the same
# check as for custom/ itself, so that what backup takes restore takes:
# not a folder, a link, a device, a hard link to another file of the
# archive, too many entries or bytes). The modes are not taken: the copy is
# made 755 (folders) and 644 (files), no set-user-ID or executable file.
custom_archive_check() { # <unpacked custom/>
  custom_tree_check "$1" "the archive's custom/" custom/ "Nothing was changed."
}

# The archive's custom/ (in <folder>, unpacked), if it has one, as restore
# treats config.env, with one difference: where this host has no custom/,
# the archive's is put in place (before the custom files are checked, so
# that the check is of what will be used). A custom/ of this host's stays
# in charge: when it differs, the archive's is put beside it as
# custom.from-backup/ (one there is replaced), and when the two are the
# same nothing is written. Checked first (custom_archive_check); the copy
# is eigenmatrix's user's, with no write access for others (code_exposure).
restore_custom() { # <folder>
  local src="$1/custom" dest="$CUSTOM_DIR" tmp
  [ -e "$src" ] || [ -L "$src" ] || return 0
  custom_archive_check "$src"
  # (What a restore that was stopped half way left next to the config file.)
  rm -rf -- "$(dirname "$CUSTOM_DIR")"/.custom-restore.*
  if custom_tree; then
    [ "$(custom_tree_sum "$CUSTOM_DIR")" != "$(custom_tree_sum "$src")" ] || return 0
    dest="$CUSTOM_DIR.from-backup"
  fi
  tmp="$(mktemp -d "$(dirname "$CUSTOM_DIR")/.custom-restore.XXXXXX")" || die "cannot write next to $CUSTOM_DIR"
  if ! cp -R -P --no-preserve=all -- "$src" "$tmp/custom" || ! chown -R "$ME_IDS" -- "$tmp/custom" \
     || ! find "$tmp/custom" \( -type d -exec chmod 755 -- {} + \) -o \( -type f -exec chmod 644 -- {} + \); then
    rm -rf -- "$tmp"; die "could not copy the archive's custom/ next to $CUSTOM_DIR"
  fi
  if [ "$dest" != "$CUSTOM_DIR" ]; then rm -rf -- "$dest"; fi
  mv -T -- "$tmp/custom" "$dest" || { rm -rf -- "$tmp"; die "could not move the archive's custom/ to $dest"; }
  rmdir -- "$tmp"
  if [ "$dest" = "$CUSTOM_DIR" ]; then
    info "there was no custom/, so the backup's custom files are now in $CUSTOM_DIR"
  else
    warn "$CUSTOM_DIR differs from the one in the backup; using yours. The backup's copy is in $dest"
  fi
}

# The archive's media, unpacked into <folder> inside MEDIA_DIR (outside
# DATA_DIR), put in place: what MEDIA_DIR held set aside inside it, as
# .before-restore-<time> (a rename on its own file system), then the
# unpacked media renamed into it, all of it given to RUN_UID.
# Room for a restore, before anything is unpacked, by the archive's
# manifest (<its text>): what it takes unpacked but the media, next to
# DATA_DIR, with the databases' size for the bundled database made from the
# dumps; the media where the media goes (MEDIA_DIR, or DATA_DIR's own
# folder), files and folders included; 10% more on each. An archive whose
# manifest has no sizes (or one that could not be read): the archive's
# size, twice next to DATA_DIR, and once and 10% more in MEDIA_DIR.
restore_space_check() { # <manifest>
  local mf="$1" data dbs media files how
  mget() { sed -n "s|^$1=||p" <<<"$mf" | head -1; }
  data="$(mget size_data)"; dbs="$(mget size_databases)"; media="$(mget size_media_estimate)"; files="$(mget files_media_estimate)"
  if [[ $data =~ ^[0-9]+$ ]] && [[ $dbs =~ ^[0-9]+$ ]]; then
    [ "$DATABASE" = bundled ] || dbs=0
    [[ $media =~ ^[0-9]+$ ]] || media=0
    [[ $files =~ ^[0-9]+$ ]] || files=0
    space_plan_add "$(dirname "$DATA_DIR")" $(( (data + dbs) * 11 / 10 )) "$(mget files_data | tr -cd 0-9)"
    if [ "$media" -gt 0 ] || [ "$files" -gt 0 ]; then
      if [ "$MEDIA_SEPARATE" = 1 ]; then space_plan_add "$MEDIA_DIR" $(( media * 11 / 10 )) "$files"
      else space_plan_add "$(dirname "$DATA_DIR")" $(( media * 11 / 10 )) "$files"; fi
    fi
    how="as its manifest says: $(space_human "$data") unpacked and $(space_human "$dbs") of database next to DATA_DIR, $(space_human "$media") of media in $([ "$MEDIA_SEPARATE" = 1 ] && echo MEDIA_DIR || echo DATA_DIR), and 10% more"
  else
    local asize; asize="$(stat -c %s -- "$archive")"
    space_plan_add "$(dirname "$DATA_DIR")" $((asize * 2))
    [ "$MEDIA_SEPARATE" = 0 ] || space_plan_add "$MEDIA_DIR" $((asize * 11 / 10))
    how="the archive's size, $(space_human "$asize"), twice next to DATA_DIR$([ "$MEDIA_SEPARATE" = 0 ] || echo ", and once and 10% more in MEDIA_DIR")"
  fi
  space_plan_check "the restore" "$how"
}

restore_media_place() { # <name of the unpacked folder in MEDIA_DIR>
  local out
  out="$(media_run "$MEDIA_DIR" '
    keep() { find . -mindepth 1 -maxdepth 1 ! -name lost+found ! -name ".before-restore-*" ! -name ".restore.*" ! -name .snapshot ! -name "#recycle" ! -name @eaDir "$@"; }
    if [ -n "$(keep -print -quit)" ]; then
      a="./.before-restore-$2"
      mkdir -m 700 -- "$a" && keep -exec mv -t "$a" -- {} + || { echo "could not move all of MEDIA_DIR into $a; move the rest yourself and run restore again" >&2; exit 4; }
      echo "${a#./}"
    fi
    [ ! -L "$1" ] && [ -d "$1" ] || { echo "the unpacked media ($1) is not a folder" >&2; exit 4; }
    ( shopt -s dotglob nullglob; for f in "./$1"/*; do mv -- "$f" ./ || exit 1; done ) && rmdir -- "./$1"' "$1" "$(date -u +%Y%m%dT%H%M%SZ)")" \
    || die "cannot put the media in place in $MEDIA_DIR (see above)"
  RESTORE_MSTAGE=""
  [ -z "$out" ] || info "what was in MEDIA_DIR is set aside as $MEDIA_DIR/$out"
  media_run "$MEDIA_DIR" '[ "$(stat -c %a .)" = 700 ] || chmod 700 .' || true
}

# Unpacks the archive (the tar stream on standard input of the pipeline the
# caller makes) as two: everything but the media as root, into the staging
# folder; the media, with MEDIA_DIR outside DATA_DIR, as RUN_UID into
# MEDIA_DIR/<name> (media_run, through a named pipe the stream is copied to):
# whatever an archive holds, what is unpacked there lands only where the
# homeserver itself may write. Sets RESTORE_MEDIA_RC.
RESTORE_MEDIA_RC=0
restore_media_reader() { # <stage> <name>
  media_run "$MEDIA_DIR" '
    top="$(readlink /proc/self/cwd)"
    [ ! -L "$1" ] && cd -P -- "$1" && [ "$(readlink /proc/self/cwd)" = "$top/$1" ] || { cat >/dev/null; exit 3; }
    err="$(tar -xf - -p --no-same-owner --wildcards "synapse/media_store/*" --strip-components=2 2>&1 >/dev/null)"; rc=$?
    cat >/dev/null
    err="$(printf "%s\n" "$err" | grep -v -e "Not found in archive" -e "Exiting with failure status" | grep . || true)"
    [ -z "$err" ] || { printf "%s\n" "$err" >&2; exit 4; }
    [ "$rc" = 0 ] || [ "$rc" = 2 ]' "$2" < "$1/.media.fifo"
}

restore_run() {
  local archive="" identity="" sidentity="" force=0 meta stage ts aside="" src may_create f item i st=() fmt
  local to_store=0 arch_store=0 rt="" tries=1 keys
  tar_check
  restore_args "$@"
  [ -n "$archive" ] || die "$RESTORE_USAGE"
  # The server put in place is the one the stamp names from now on.
  STAMP_RENEW=1
  [ -f "$archive" ] || die "no such archive: $archive"
  case "$archive" in /*) ;; *) archive="$PWD/$archive" ;; esac
  check_tools
  check_run_ids
  # The archive keeps each file's mode, as the server it was taken from had
  # them; once everything is in place, ensure_secrets brings them to
  # PERMISSIONS (and says so).

  if data_dir_in_use && [ "$force" != 1 ]; then
    die "$DATA_DIR already holds a server. Restore into an empty DATA_DIR, or use --force to set the current one aside (it is kept, renamed) and replace it"
  fi
  stack_owner_check ask "eigenmatrix restore <archive> --take-over"
  # MEDIA_DIR outside DATA_DIR: there (it is never made), and not another
  # server's, even with --force (that server's media is not set aside).
  # Whether media in it is replaced (--force) depends on the archive: one
  # without media leaves it alone (below, once its manifest is read).
  local who
  if hs_is_synapse && [ "$MEDIA_SEPARATE" = 1 ]; then
    [ -d "$MEDIA_DIR" ] || die "MEDIA_DIR ($MEDIA_DIR) is not there: make the folder (or mount its disk), then restore again; eigenmatrix does not make it. Nothing was changed"
    media_owner_check "$MEDIA_DIR"
    media_run "$MEDIA_DIR" true || true
    if who="$(media_foreign "$MEDIA_DIR")"; then media_foreign_die "$MEDIA_DIR" "$who"; fi
  fi

  # The archive is unpacked next to DATA_DIR, on the same file system, so
  # moving its contents into place is instant even with a large media store.
  mkdir -p "$(dirname "$DATA_DIR")" || die "cannot create $(dirname "$DATA_DIR")"
  stage="$(mktemp -d "$(dirname "$DATA_DIR")/.$(basename "$DATA_DIR").restore.XXXXXX")" || die "cannot write next to $DATA_DIR"
  RESTORE_STAGE="$stage"
  trap restore_cleanup EXIT
  # Keep a copy of this host's external db_names (when present, before any
  # encrypted runtime wipe or secrets swap), so restore accepts target roles
  # and databases this host owns or adopted and preserves its record for the
  # target DB_NAME across the swap.
  local host_db_names=""
  if [ "$DATABASE" = external ] && [ -f "$SECRETS_DIR/db_names" ]; then
    host_db_names="$stage/.host_db_names"
    cp "$SECRETS_DIR/db_names" "$host_db_names" && chmod 600 "$host_db_names" || die "cannot copy $SECRETS_DIR/db_names"
  fi
  # Secrets to be kept encrypted never reach the disk readable: the archive's
  # secrets/ is unpacked through a link into a folder in memory (in the tmpfs,
  # mounted for it if the secrets are not open), and its secrets.age opened
  # into it.
  if restore_store_wanted; then
    to_store=1
    if ! store_unlocked; then
      runtime_mounted && runtime_wipe
      runtime_mounted || RESTORE_MOUNTED=1
      runtime_mount
    fi
    rt="$(mktemp -d "$SECRETS_RUNTIME/.restore.XXXXXX")" || die "cannot write in $SECRETS_RUNTIME"
    RESTORE_RT="$rt"
    ln -s "$rt" "$stage/secrets"
  fi
  # MEDIA_DIR outside DATA_DIR: the archive's media is unpacked as RUN_UID
  # into a folder inside it (on its file system, so that putting it in
  # place is a rename, never a copy: restore_media_reader), the rest as
  # root into the staging folder, without the media.
  local mstage="" mx=() mpid
  # (Once the room is checked: restore_space_check, below.)
  restore_media_stage() {
    hs_is_synapse && [ "$MEDIA_SEPARATE" = 1 ] || return 0
    # Nothing that can write the media folder runs while the media is
    # unpacked into it: the homeserver (the one service that mounts it) is
    # stopped first, as 'media move' stops it before it copies. Unpacking by name as RUN_UID would follow
    # a link the homeserver swapped in for a folder on the way, and RUN_UID
    # on the host reaches far more than the container does. Started again if
    # the restore stops before anything is replaced.
    local _rstop=()
    mapfile -t _rstop < <(running_synapse_containers)
    if [ "${#_rstop[@]}" -gt 0 ]; then
      info "stopping the homeserver and any running workers before the media is unpacked into MEDIA_DIR"
      docker stop "${_rstop[@]}" >/dev/null 2>&1 || die "could not stop the homeserver; nothing was changed"
      RESTORE_STOPPED=1
      RESTORE_STOPPED_IDS=("${_rstop[@]}")
    fi
    mstage="$(media_run "$MEDIA_DIR" 'd="$(mktemp -d ./.restore.XXXXXX)" && echo "${d#./}"')" && [ -n "$mstage" ] || die "cannot write in $MEDIA_DIR as $RUN_UID:$RUN_GID"
    RESTORE_MSTAGE="$mstage"
    mx=(--exclude=synapse/media_store)
  }
  # Room for it, before anything is unpacked (restore_space_check): by the
  # manifest, the archive's first file, read on its own first.
  if is_age_file "$archive"; then
    # Decrypted and unpacked as one stream into the staging folder. A wrong
    # key fails before anything is unpacked; a damaged or changed archive
    # fails at the first part that does not authenticate. Either way nothing
    # outside the staging folder has changed, and it is removed. Its key:
    # --identity, BACKUP_IDENTITY, the key of the secrets (an archive made
    # without backup keys while they were kept encrypted is encrypted to it),
    # or one pasted at the terminal.
    age_tool
    if [ -n "$identity" ] || [ -n "$BACKUP_IDENTITY" ] || [ -z "$SECRETS_IDENTITY$SECRETS_IDENTITY_COMMAND$sidentity" ]; then
      key_identity "$identity" || die "$(key_needed_message "$archive")"
      [ -n "$identity" ] || [ -z "$SECRETS_IDENTITY$SECRETS_IDENTITY_COMMAND$sidentity" ] || tries=2
    else
      store_identity "$sidentity" || die "$(key_needed_message "$archive")"
    fi
    # (A key that does not open it: no manifest, the space checked by the
    # archive's size; the unpacking below says why.)
    restore_space_check "$(set +o pipefail; age_decrypt "$archive" 2>/dev/null | tar -xzOf - --occurrence=1 manifest.txt 2>/dev/null || true)"
    restore_media_stage
    while :; do
      info "decrypting and unpacking $archive"
      set +e
      if [ -n "$mstage" ]; then
        rm -f "$stage/.media.fifo"; mkfifo -m 600 "$stage/.media.fifo" || die "cannot make a named pipe in $stage"
        restore_media_reader "$stage" "$mstage" & mpid=$!
        age_decrypt "$archive" 2>"$stage/.decrypt-errors" | gzip -dc | tee -p "$stage/.media.fifo" | tar -xf - -C "$stage" --no-same-owner --keep-directory-symlink ${mx[@]+"${mx[@]}"}
        st=("${PIPESTATUS[0]}" "$(( PIPESTATUS[1] + PIPESTATUS[2] + PIPESTATUS[3] ))")
        wait "$mpid"; RESTORE_MEDIA_RC=$?
      else
        age_decrypt "$archive" 2>"$stage/.decrypt-errors" | tar -xzf - -C "$stage" --no-same-owner --keep-directory-symlink ${mx[@]+"${mx[@]}"}
        st=("${PIPESTATUS[@]}")
      fi
      set -e
      f="$(cat "$stage/.decrypt-errors" 2>/dev/null)"; rm -f "$stage/.decrypt-errors"
      if [ "${st[0]}" != 0 ] && [ "$tries" = 2 ] && [[ $f == *"no identity matched"* ]]; then
        tries=1
        info "BACKUP_IDENTITY does not open it; trying the key of the secrets"
        store_identity "$sidentity" || die "$(key_needed_message "$archive")"
        continue
      fi
      break
    done
    [ "${st[0]}" = 0 ] || die "$(age_failure "$archive" "$f")"
    [ "${st[1]}" = 0 ] || die "cannot unpack $archive"
    [ "$RESTORE_MEDIA_RC" = 0 ] || die "cannot unpack the media of $archive into $MEDIA_DIR (as $RUN_UID:$RUN_GID, see above)"
  else
    [ -z "$identity" ] || warn "$archive is not encrypted; --identity is not needed"
    restore_space_check "$(set +o pipefail; tar -xzOf "$archive" --occurrence=1 manifest.txt 2>/dev/null || true)"
    restore_media_stage
    info "unpacking $archive"
    if [ -n "$mstage" ]; then
      rm -f "$stage/.media.fifo"; mkfifo -m 600 "$stage/.media.fifo" || die "cannot make a named pipe in $stage"
      restore_media_reader "$stage" "$mstage" & mpid=$!
      set +e
      gzip -dc < "$archive" | tee -p "$stage/.media.fifo" | tar -xf - -C "$stage" --no-same-owner --keep-directory-symlink ${mx[@]+"${mx[@]}"}
      st=("${PIPESTATUS[@]}")
      wait "$mpid"; RESTORE_MEDIA_RC=$?
      set -e
      [ "${st[0]}${st[1]}${st[2]}" = 000 ] || die "cannot unpack $archive"
      [ "$RESTORE_MEDIA_RC" = 0 ] || die "cannot unpack the media of $archive into $MEDIA_DIR (as $RUN_UID:$RUN_GID, see above)"
    else
      tar -xzf "$archive" -C "$stage" --no-same-owner --keep-directory-symlink ${mx[@]+"${mx[@]}"} || die "cannot unpack $archive"
    fi
  fi
  [ -f "$stage/manifest.txt" ] || die "$archive is not a complete eigenmatrix backup (missing manifest.txt)"
  [ "$to_store" = 0 ] || [ "$(readlink "$stage/secrets")" = "$rt" ] || die "$archive replaced the folder its secrets are unpacked into; it was not made by eigenmatrix"
  rm -f "$stage/.media.fifo"
  meta() { sed -n "s|^$1=||p" "$stage/manifest.txt" | head -1; }
  # The secrets: the encrypted store, secrets.age, or the folder, secrets/.
  fmt="$(meta format)"
  [ "$fmt" = "$BACKUP_FORMAT" ] || die "$archive has backup format '$fmt'; this eigenmatrix reads format $BACKUP_FORMAT"
  local arch_hs; arch_hs="$(meta homeserver)"; [ -n "$arch_hs" ] || arch_hs=synapse
  [ "$arch_hs" = "$HOMESERVER" ] || die "the backup is of a $arch_hs homeserver, but HOMESERVER=$HOMESERVER in $CONFIG_FILE. Set HOMESERVER=$arch_hs in $CONFIG_FILE, then restore again. Nothing was changed"
  if [ "$arch_hs" = synapse ]; then
    [ -f "$stage/db/synapse.dump" ] || die "$archive is not a complete eigenmatrix backup (missing db/synapse.dump)"
    if [ -f "$stage/secrets.age" ]; then arch_store=1
    else [ -f "$stage/secrets/signing.key" ] || die "$archive is not a complete eigenmatrix backup (it has no secrets/signing.key)"; fi
  else
    [ ! -L "$stage/homeserver" ] && [ -d "$stage/homeserver" ] && [ ! -L "$stage/homeserver/db" ] && [ -d "$stage/homeserver/db" ] && [ ! -L "$stage/homeserver/config.toml" ] && [ -f "$stage/homeserver/config.toml" ] \
      || die "$archive is not a complete $arch_hs backup (missing homeserver/config.toml or homeserver/db)"
    if [ -n "$(find "$stage/homeserver" \( -type l -o -type p -o -type s -o -type b -o -type c \) -print -quit 2>/dev/null || true)" ]; then
      die "archive homeserver/ contains a symlink or special file; refusing restore"
    fi
    if [ -f "$stage/secrets.age" ]; then arch_store=1; fi
  fi
  if [ "$arch_store" = 1 ] && [ "$to_store" = 0 ]; then
    die "the secrets in $archive are kept encrypted (its secrets.age, to the key(s) $(meta secrets_keys)), and this host keeps them as readable files. Name the key that opens them: SECRETS_IDENTITY or SECRETS_IDENTITY_COMMAND in $CONFIG_FILE (as the server had them, in the archive's config.env), or --secrets-identity FILE; then restore again. To have readable files afterwards: 'eigenmatrix secrets off'. Nothing was changed"
  fi
  if [ "$to_store" = 1 ]; then
    if [ "$arch_store" = 1 ]; then
      # Opened now, into memory, with the key of the secrets: a wrong key or
      # a changed store stops here, before anything is replaced.
      store_identity "$sidentity" || die "$(store_key_needed)"
      info "opening the archive's encrypted secrets, with $STORE_KEY_FROM"
      set +e
      age_decrypt "$stage/secrets.age" 2>"$stage/.decrypt-errors" | tar -x -C "$rt" --numeric-owner -p 2>/dev/null
      st=("${PIPESTATUS[@]}"); set -e
      f="$(cat "$stage/.decrypt-errors" 2>/dev/null)"; rm -f "$stage/.decrypt-errors"
      [ "${st[0]}" = 0 ] || die "$(age_failure "the archive's secrets.age" "$f")"
      if [ "$arch_hs" = synapse ]; then
        [ "${st[1]}" = 0 ] && [ -f "$rt/signing.key" ] && [ -s "$rt/$STORE_RECIPIENTS" ] || die "the archive's secrets.age opens, but is not a complete secrets store; nothing was changed"
      else
        [ "${st[1]}" = 0 ] && [ -s "$rt/$STORE_RECIPIENTS" ] || die "the archive's secrets.age opens, but is not a complete secrets store; nothing was changed"
      fi
    else
      # Readable secrets into a store of
      # this host's: encrypted to its key, which is checked now.
      store_identity "$sidentity" || die "$(store_key_needed)"
      keys="$(identity_recipients | words)"
      [ -n "$keys" ] || die "cannot work out the public key of $STORE_KEY_FROM; nothing was changed"
      # shellcheck disable=SC2086
      ( umask 077; printf '%s\n' $keys > "$rt/$STORE_RECIPIENTS" ) || die "cannot write in $rt"
      info "the secrets are to be kept encrypted on this host: to $(wc -w <<<"$keys") key(s) ($STORE_KEY_FROM)"
    fi
  fi
  # MEDIA_DIR outside DATA_DIR: an archive without media leaves it as it is;
  # one with media replaces media there only with --force, and only this
  # server's (the signing key in its mark is the archive's).
  local amedia; amedia="$(meta media)"
  if hs_is_synapse && [ "$MEDIA_SEPARATE" = 1 ]; then
    local akey mkey
    mkey="$(media_marker_get SIGNING_KEY)"; akey="$(signing_key_print "$stage/secrets/signing.key" 2>/dev/null || true)"
    if [ -n "$mkey" ] && [ -n "$akey" ] && [ "$mkey" != "$akey" ]; then
      media_foreign_die "$MEDIA_DIR" "the signing key ${mkey%% *}, and the archive's server has ${akey%% *}"
    fi
    if [ "$amedia" != included ]; then
      info "the archive holds no media (--no-media): MEDIA_DIR ($MEDIA_DIR) is left as it is"
    elif [ "$force" != 1 ] && media_has_files "$MEDIA_DIR"; then
      die "MEDIA_DIR ($MEDIA_DIR) already holds media. Restore into an empty one, or use --force to set it aside (it is kept, inside it, as .before-restore-<time>) and replace it"
    fi
  fi
  # What was unpacked of the media, against what the archive holds of it:
  # its last member, media.taken, written once the media was archived,
  # names exactly how many files and folders; any other number means a
  # damaged or altered archive, refused before anything is replaced.
  # Without it (an archive cut short, or not made by eigenmatrix): none
  # unpacked, while the manifest says the media is in it, is refused; fewer
  # than the manifest's estimate (counted before the backup began; the
  # homeserver deletes media meanwhile) is only said.
  local taken est got
  taken="$(sed -n 's/^entries=//p' "$stage/media.taken" 2>/dev/null | head -1 || true)"
  est="$(meta files_media_estimate)"
  if [ "$amedia" = included ]; then
    if [ -n "$mstage" ]; then
      got="$(media_run "$MEDIA_DIR" 'top="$(readlink /proc/self/cwd)"; [ ! -L "$1" ] && cd -P -- "$1" && [ "$(readlink /proc/self/cwd)" = "$top/$1" ] && find . -mindepth 1 | wc -l' "$mstage")" || got=0
    else
      got="$(find "$stage/synapse/media_store" -mindepth 1 2>/dev/null | wc -l)"
    fi
    if [[ $taken =~ ^[0-9]+$ ]]; then
      [ "$got" = "$taken" ] || die "$archive records that it holds $taken files and folders of media (its last part, media.taken), but $got were unpacked: the archive is damaged, or was changed after it was made. Nothing was changed"
    elif [ "$got" = 0 ]; then
      die "$archive's manifest says it holds the media, but none was unpacked, and it has no record of how much it holds (media.taken): it was cut short, or was not made by eigenmatrix (its media under other names). Nothing was changed"
    elif [[ $est =~ ^[0-9]+$ ]] && [ "$got" -lt "$est" ]; then
      warn "$archive has no record of how much media it holds (media.taken: an archive cut short?); $got files and folders of media were unpacked, and $est were counted before the backup began (the homeserver may have deleted some meanwhile)"
    fi
  fi
  src="$(meta server_name)"
  [ "$src" = "$MATRIX_SERVER_NAME" ] || die "the backup is of server '$src' but MATRIX_SERVER_NAME is '$MATRIX_SERVER_NAME' in $CONFIG_FILE. A server's name cannot change; set it to '$src'"
  info "backup of $src taken $(meta created) ($(meta database) database, media $(meta media))"
  # (What made it; an archive may lack the version or the commit.)
  local made; made="$(meta eigenmatrix_commit)"; [ "$made" != unknown ] || made=""
  info "made by eigenmatrix $(meta eigenmatrix_version | grep . || echo "of an unknown version")${made:+ ($made)}"
  # How the server signed people in: the archive's is the one to restore with
  # (see auth_check). A server on MAS has the sign-in service's database too.
  local arch_auth=synapse
  [ ! -f "$stage/$AUTH_STATE_FILE_NAME" ] || [ "$(sed -n 's/^mode //p' "$stage/$AUTH_STATE_FILE_NAME" | tail -1)" != mas ] || arch_auth=mas
  if [ "$arch_auth" = mas ]; then
    [ -f "$stage/db/mas.dump" ] || die "$archive is of a server that signs in through the Matrix Authentication Service, but it has no dump of that service's database (db/mas.dump); it is not a complete eigenmatrix backup"
    [ "$AUTH" = mas ] || die "the backup is of a server that signs in through the Matrix Authentication Service (AUTH=mas), but AUTH is $AUTH in $CONFIG_FILE. Its accounts are in that service: set AUTH=mas, and MAS_HOST and the other MAS_ settings as in the backup's config.env, then restore again. Nothing was changed"
  elif [ "$AUTH" = mas ]; then
    die "the backup is of a server on Synapse's own sign-in, but AUTH=mas is set in $CONFIG_FILE. Restore it with AUTH=synapse; switching to the sign-in service is a step of its own afterwards (docs/authentication.md). Nothing was changed"
  fi

  # The archive's custom/: what it may hold, now. It is put in place (or
  # beside yours), as the .from-backup copies of the settings files are,
  # only once nothing can refuse the restore any more (restore_settings_copies).
  [ ! -e "$stage/custom" ] && [ ! -L "$stage/custom" ] || custom_archive_check "$stage/custom"

  # The secret settings as the restored server will have them: from the
  # settings files, or kept in the archive's secrets folder (the
  # folder in memory, kept encrypted). In both is refused, as is what cannot
  # work, before anything changes: DB_ADMIN_PASSWORD, for one, is needed now, to
  # reach an external database.
  local n kf
  for n in $(secret_setting_names); do
    [ "${SETTING_USE[$n]}" != secret ] || continue
    kf="$stage/secrets/settings/${n,,}"
    if [ -f "$kf" ]; then
      [ -z "${SECRET_FILE_VALUE[$n]:-}" ] || die "$n is set in $(setting_source "$n"), and the backup keeps it in its secrets folder too; eigenmatrix does not choose between them. Remove it from $(setting_source "$n") to restore with the backup's, then restore again ('eigenmatrix secrets set $n' changes it afterwards). Nothing was changed"
      printf -v "$n" '%s' "$(<"$kf")"
    else
      printf -v "$n" '%s' "${SECRET_FILE_VALUE[$n]:-}"
    fi
  done
  check_secret_settings
  SECRET_SETTINGS_CHECK=1

  # Every dump is of a part this eigenmatrix knows (dump_part), or nothing
  # changes.
  local d
  for d in "$stage"/db/*.dump; do [ ! -f "$d" ] || dump_part "$d" >/dev/null; done
  if [ "$DATABASE" = bundled ] && ! postgres_needed && compgen -G "$stage/db/*.dump" >/dev/null; then
    die "archive contains PostgreSQL database dumps (db/*.dump), but this host's config has no active PostgreSQL service on HOMESERVER=$HOMESERVER. Enable the matching integration (e.g. ENABLE_MAUBOT=true in $INTEGRATIONS_FILE) before restoring so bundled postgres is started and preserved. Nothing was changed"
  fi

  # Use the versions the backup ran on (versions.lock from the archive).
  LOCK_FILE="$stage/versions.lock"
  resolve_versions

  may_create=t
  if [ "$DATABASE" = external ] && { postgres_needed || compgen -G "$stage/db/*.dump" >/dev/null; }; then
    # The parts' passwords from the archive's secrets folder, and
    # DB_ADMIN_PASSWORD from config.env or that folder (above), until the
    # secrets folder is in place. Target-server ownership checks accept
    # db_names entries from either this host or the archive.
    DB_SECRETS_DIR="$stage/secrets"
    DB_KNOWN_EXTRA="$host_db_names"
    if [ -n "$DB_ADMIN_USER" ]; then
      DB_HAVE=""; db_have
      db_has super || db_has maker || may_create=f
    else
      may_create=f
    fi
    restore_check_databases "$stage" "$force" "$may_create"
    pg_tools_image || die "cannot connect to the external database"
  fi
  restore_dumps_readable "$stage"

  # The call service's user namespace, from the archive's registrations,
  # before anything is replaced: one it cannot leave out stops the restore
  # here, not half way (render_all).
  [ "$arch_hs" != synapse ] || [ "$ENABLE_CALLS" != true ] || calls_namespace_check " in the archive, and restore again. Nothing was changed" < <(restore_namespace_input "$stage")
  # The custom files with the restored server: the archive's registrations
  # and secrets, the Synapse of its versions.lock (resolved above); this
  # host's custom/, or where it has none the archive's, still in the staging
  # folder (restore_settings_copies puts it in place).
  if [ "$arch_hs" = synapse ]; then
    ( SECRETS_DIR="$stage/secrets"; DIGEST_KEY=""
      if [ ! -e "$CUSTOM_DIR" ] && [ ! -L "$CUSTOM_DIR" ] && [ -d "$stage/custom" ]; then
        CUSTOM_DIR="$stage/custom"; CUSTOM_ASSETS="$CUSTOM_DIR/element-assets"; CUSTOM_SHOWN="the archive's custom"
      fi
      custom_check_image "$SYNAPSE_IMAGE" "change it, then restore again" ) || exit
  fi
  # Validate archived topologies/ (no symlinks, regular files only) and
  # pre-validate custom:<name> before modifying the live server.
  if [ -L "$stage/topologies" ]; then
    die "archive contains a symbolic link for topologies; refusing restore"
  elif [ -e "$stage/topologies" ] && [ ! -d "$stage/topologies" ]; then
    die "archive contains a non-directory topologies entry; refusing restore"
  elif [ -d "$stage/topologies" ]; then
    local _tf
    while IFS= read -r -d '' _tf; do
      [ ! -L "$_tf" ] || die "archive topologies/ contains a symbolic link (${_tf#"$stage"/}); refusing restore"
      [ -f "$_tf" ] || die "archive topologies/ contains a non-regular entry (${_tf#"$stage"/}); refusing restore"
    done < <(find "$stage/topologies" -mindepth 1 -print0)
  fi
  if [ -L "$stage/valkey" ]; then
    die "archive contains a symbolic link for valkey; refusing restore"
  elif [ -e "$stage/valkey" ] && [ ! -d "$stage/valkey" ]; then
    die "archive contains a non-directory valkey entry; refusing restore"
  elif [ -d "$stage/valkey" ]; then
    local _vf
    while IFS= read -r -d '' _vf; do
      [ ! -L "$_vf" ] || die "archive valkey/ contains a symbolic link (${_vf#"$stage"/}); refusing restore"
      [ -f "$_vf" ] || [ -d "$_vf" ] || die "archive valkey/ contains a special file (${_vf#"$stage"/}); refusing restore"
    done < <(find "$stage/valkey" -mindepth 1 -print0)
  fi
  local _bot_d _bot_f
  for _bot_d in fetchery-bot musicbot; do
    if [ -L "$stage/$_bot_d" ]; then
      die "archive contains a symbolic link for $_bot_d; refusing restore"
    elif [ -e "$stage/$_bot_d" ] && [ ! -d "$stage/$_bot_d" ]; then
      die "archive contains a non-directory $_bot_d entry; refusing restore"
    elif [ -d "$stage/$_bot_d" ]; then
      while IFS= read -r -d '' _bot_f; do
        [ ! -L "$_bot_f" ] || die "archive $_bot_d/ contains a symbolic link (${_bot_f#"$stage"/}); refusing restore"
        [ -f "$_bot_f" ] || [ -d "$_bot_f" ] || die "archive $_bot_d/ contains a special file (${_bot_f#"$stage"/}); refusing restore"
      done < <(find "$stage/$_bot_d" -mindepth 1 -print0)
    fi
  done
  if [ "$RESTORE_DEFER_TOPOLOGY" = 1 ]; then
    ( DATA_DIR="$stage"; SECRETS_DIR="$stage/secrets"; RESTORE_DEFER_TOPOLOGY=0; resolve_topology; resolve_redis; load_proxy_config; check_network_subnet; check_redis_network; check_fetchery_network; check_music_bot_media_network; redis_secret_check ) || exit
  else
    check_network_subnet
    check_redis_network
    check_fetchery_network
    check_music_bot_media_network
    ( SECRETS_DIR="$stage/secrets"; redis_secret_check ) || exit
  fi

  # Nothing has changed so far. From here on, the current server is replaced.
  RESTORE_STOPPED=0; RESTORE_STOPPED_IDS=()
  if data_dir_in_use; then
    ts="$(date -u +%Y%m%dT%H%M%SZ)"
    # What is in DATA_DIR is set aside, not the folder itself: its lock file
    # stays, locked by this run throughout, so a command that waits for it
    # starts once the restore is done, never half way. So does its store-id:
    # the restored server keeps this place's folder in memory (store_id_path).
    # (A link stays a link; the copy set aside is next to the folder it
    # names.) What is in it is
    # renamed, never copied: a mount point in it, or one file system for it
    # and another for the folder next to it, is refused before anything
    # changes.
    if [ -d "$DATA_DIR" ]; then
      local dev other
      aside="$DATA_DIR.before-restore-$ts"
      [ ! -L "$DATA_DIR" ] || aside="$(readlink -f -- "$DATA_DIR").before-restore-$ts"
      dev="$(stat -L -c %d -- "$DATA_DIR")"
      [ "$(stat -L -c %d -- "$(dirname -- "$aside")")" = "$dev" ] \
        || die "$DATA_DIR is a file system of its own, so restore cannot set what is in it aside as $aside without copying it; move it aside or empty it yourself and run restore again. Nothing was changed"
      other="$(find "$DATA_DIR/" -mindepth 1 -maxdepth 1 ! -name .eigenmatrix.lock -printf '%D %p\n' | awk -v d="$dev" '$1 != d { sub(/^[^ ]* /, ""); print }')"
      [ -z "$other" ] \
        || die "$(head -1 <<<"$other") is a file system of its own, so restore cannot set it aside without copying it; move it aside or empty it yourself and run restore again. Nothing was changed"
    fi
    # (What it would refuse in the services' folders is only pointed out: the
    # server is set aside, and nothing in them is read.)
    SVC_SOFT=1 secure_data_dir
    # Its secrets open in memory: written back first, so the store set aside
    # with it is complete.
    store_seal
    if [ -f "$COMPOSE_FILE" ]; then
      info "stopping the current stack"
      compose down || die "could not stop the current stack"
    fi
    if [ -n "$aside" ]; then
      info "setting the current $DATA_DIR aside as $aside"
      mkdir -m 700 -- "$aside" && chown --reference="$DATA_DIR" -- "$aside" \
        || die "could not make $aside; nothing was moved"
      find "$DATA_DIR/" -mindepth 1 -maxdepth 1 ! -name .eigenmatrix.lock ! -name "$STORE_ID_FILE" -exec mv -t "$aside" -- {} + \
        || die "could not move all of $DATA_DIR into $aside; move the rest yourself and run restore again"
    fi
    # A secrets folder outside DATA_DIR too (inside, it went with it), and
    # the encrypted store, which is next to it.
    if secrets_dir_in_use; then
      info "setting the current secrets folder $SECRETS_HOME aside as $SECRETS_HOME.before-restore-$ts"
      mv "$SECRETS_HOME" "$SECRETS_HOME.before-restore-$ts" || die "could not move $SECRETS_HOME aside; empty it yourself and run restore again"
    fi
    if store_on; then
      info "setting the current encrypted secrets $SECRETS_STORE aside as $SECRETS_STORE.before-restore-$ts"
      mv "$SECRETS_STORE" "$SECRETS_STORE.before-restore-$ts" || die "could not move $SECRETS_STORE aside; move it yourself and run restore again"
    fi
  fi
  # (Nothing refuses the restore from here on: the settings files' copies
  # and custom/ next to the config file.)
  restore_settings_copies "$stage"
  # (The folder DATA_DIR's content went into was made 700, and
  # secure_data_dir made a secrets folder outside it 700 before it was
  # moved: what is set aside, with all its secrets, stays private.)
  ensure_dir "$DATA_DIR"
  # (The first lock, if DATA_DIR did not exist before.)
  run_lock
  # What this host knows about its backup keys (checks made, encryption on)
  # belongs to the host, not to the archive: keep it.
  if [ -n "$aside" ] && [ -f "$aside/backup-keys.state" ]; then
    ( install_file "$aside/backup-keys.state" "$BACKUP_KEYS_STATE" ) || warn "could not keep $BACKUP_KEYS_STATE (see above); the restore goes on without it"
  fi
  # So does the record of the backups made here (backup.last). (Neither is
  # worth stopping a restore half way for: the subshell keeps die from ending
  # it.)
  if [ -n "$aside" ] && [ -f "$aside/backup.last" ]; then
    ( install_file "$aside/backup.last" "$BACKUP_RECORD" ) || warn "could not keep $BACKUP_RECORD (see above); the restore goes on without it"
  fi
  if [ -n "$aside" ] && [ -f "$aside/backup.state" ]; then
    ( install_file "$aside/backup.state" "$BACKUP_STATE" ) || warn "could not keep $BACKUP_STATE (see above); the restore goes on without it"
  fi
  # And the list of the old copies of the media moves left here.
  if [ -n "$aside" ] && [ -f "$aside/$MEDIA_RETIRED_LIST" ]; then
    ( install_file "$aside/$MEDIA_RETIRED_LIST" "$DATA_DIR/$MEDIA_RETIRED_LIST" ) || warn "could not keep $DATA_DIR/$MEDIA_RETIRED_LIST (see above); the restore goes on without it"
  fi
  for item in versions.lock synapse homeserver .eigenmatrix-homeserver bridges mas draupnir ntfy maubot baibot fetchery-bot musicbot valkey topologies "$AUTH_STATE_FILE_NAME" "$OIDC_ISSUER_RECORD" "$DOUBLE_PUPPET_EXCLUDED_NAME"; do
    [ -e "$stage/$item" ] || continue
    rm -rf "${DATA_DIR:?}/$item"
    mv "$stage/$item" "$DATA_DIR/$item" || die "cannot move $item into $DATA_DIR"
  done
  if [ -d "$stage/proxy/traefik/acme" ] && [ ! -L "$stage/proxy" ] && [ ! -L "$stage/proxy/traefik" ] && [ ! -L "$stage/proxy/traefik/acme" ]; then
    if [ -z "$(find "$stage/proxy/traefik/acme" \( -type l -o -type p -o -type s -o -type b -o -type c \) -print -quit 2>/dev/null || true)" ]; then
      ensure_dir "$DATA_DIR/proxy" "$DATA_DIR/proxy/traefik"
      rm -rf "${DATA_DIR:?}/proxy/traefik/acme"
      mv "$stage/proxy/traefik/acme" "$DATA_DIR/proxy/traefik/acme" || die "cannot move proxy/traefik/acme into $DATA_DIR"
      if [ "$(id -u)" = 0 ]; then
        chown -R "$RUN_UID:$RUN_GID" "$DATA_DIR/proxy/traefik/acme" || die "could not give $DATA_DIR/proxy/traefik/acme to $RUN_UID:$RUN_GID"
      fi
      chmod 700 "$DATA_DIR/proxy/traefik/acme" || true
      [ ! -f "$DATA_DIR/proxy/traefik/acme/acme.json" ] || chmod 600 "$DATA_DIR/proxy/traefik/acme/acme.json" || true
    fi
  fi
  if [ "$to_store" = 1 ]; then
    # The folder in memory holds the restored secrets only (the old server's
    # are in the store set aside), and the store is written from it: as it
    # was in the archive, or anew to this host's key, checked. (Mounted for
    # the restore, or before: then its state says whether it may be swapped.)
    [ -n "$RUNTIME_NOSWAP" ] || RUNTIME_NOSWAP="$(state_get noswap)"
    find "$SECRETS_RUNTIME" -mindepth 1 -maxdepth 1 ! -path "$rt" -exec rm -rf -- {} + || die "cannot empty $SECRETS_RUNTIME"
    ( shopt -s dotglob nullglob; mv -- "$rt"/* "$SECRETS_RUNTIME"/ ) || die "cannot move the secrets into $SECRETS_RUNTIME"
    rmdir "$rt"; RESTORE_RT=""; rm -f "$stage/secrets"
    SECRETS_DIR="$SECRETS_RUNTIME"
    RESTORE_MOUNTED=0
    mapfile -t keys < <(store_recipients)
    if [ "$arch_store" = 1 ]; then
      STORE_NEW="$(mktemp "$(dirname "$SECRETS_STORE")/.eigenmatrix-new.XXXXXX")" || die "cannot write next to $SECRETS_STORE"
      cp "$stage/secrets.age" "$STORE_NEW" && chmod 600 "$STORE_NEW" && sync "$STORE_NEW" || die "cannot write $SECRETS_STORE"
      store_commit
      state_put digest "$(store_digest "$SECRETS_RUNTIME")"
    else
      store_rekey "${keys[@]}"
      store_rekey_commit
    fi
    runtime_state_new "$STORE_KEY_FROM (restore)"
    info "the secrets are kept encrypted in $SECRETS_STORE, and open in memory at $SECRETS_RUNTIME"
  elif [ -d "$stage/secrets" ]; then
    SECRETS_DIR="$SECRETS_HOME"
    [ -d "$(dirname "$SECRETS_DIR")" ] || mkdir -p "$(dirname "$SECRETS_DIR")" || die "cannot create $(dirname "$SECRETS_DIR")"
    rm -rf "${SECRETS_DIR:?}"
    mv "$stage/secrets" "$SECRETS_DIR" || die "cannot move the secrets into $SECRETS_DIR"
  fi
  DB_SECRETS_DIR=""
  DB_KNOWN_EXTRA=""
  [ "$DATABASE" != external ] || [ -z "$host_db_names" ] || db_known_merge_target "$host_db_names"
  LOCK_FILE="$DATA_DIR/versions.lock"
  if hs_is_synapse; then
    ensure_dir "$DATA_DIR/synapse"
    [ "$MEDIA_SEPARATE" = 1 ] || ensure_dir "$MEDIA_DIR"
    chown -R "$RUN_UID:$RUN_GID" "$DATA_DIR/synapse" || die "could not give $DATA_DIR/synapse to $RUN_UID:$RUN_GID; run eigenmatrix as root"
    if [ "$MEDIA_SEPARATE" = 1 ]; then
      if [ "$amedia" = included ]; then restore_media_place "$mstage"
      else media_run "$MEDIA_DIR" '[ ! -L "$1" ] && rm -rf --one-file-system -- "./$1"' "$mstage" || true; RESTORE_MSTAGE=""; fi
    fi
  else
    ensure_dir "$DATA_DIR/homeserver" "$DATA_DIR/homeserver/db"
    if [ "$(id -u)" = 0 ]; then
      chown "$ME_IDS" "$DATA_DIR/homeserver" || true
      [ ! -f "$DATA_DIR/homeserver/config.toml" ] || chown "$ME_IDS" "$DATA_DIR/homeserver/config.toml" || true
      [ ! -f "$DATA_DIR/.eigenmatrix-homeserver" ] || chown "$ME_IDS" "$DATA_DIR/.eigenmatrix-homeserver" || true
      chown -R "$RUN_UID:$RUN_GID" "$DATA_DIR/homeserver/db" || die "could not give $DATA_DIR/homeserver/db to $RUN_UID:$RUN_GID; run eigenmatrix as root"
    fi
    chmod 700 "$DATA_DIR/homeserver/db" || true
  fi
  if [ -d "$DATA_DIR/bridges" ]; then
    chown -R "$RUN_UID:$RUN_GID" "$DATA_DIR/bridges" || die "could not give $DATA_DIR/bridges to $RUN_UID:$RUN_GID; run eigenmatrix as root"
    # The folder itself is eigenmatrix's (PERMISSIONS), and so are the records
    # of the bridges' custom files in it; each bridge's folder in it is the bridge's.
    chown "$ME_IDS" "$DATA_DIR/bridges"
    local rec
    for rec in "$DATA_DIR"/bridges/*.custom.checked; do
      if [ -f "$rec" ] && [ ! -L "$rec" ]; then chown -h "$ME_IDS" "$rec"; fi
    done
  fi
  local eco_d
  for eco_d in maubot baibot fetchery-bot valkey; do
    if [ -d "$DATA_DIR/$eco_d" ]; then
      chown -R "$RUN_UID:$RUN_GID" "$DATA_DIR/$eco_d" || die "could not give $DATA_DIR/$eco_d to $RUN_UID:$RUN_GID; run eigenmatrix as root"
      case "$eco_d" in fetchery-bot|valkey) chmod 700 "$DATA_DIR/$eco_d" || true ;; esac
    fi
  done
  if [ -d "$DATA_DIR/musicbot" ]; then
    chown "$ME_IDS" "$DATA_DIR/musicbot" || true
    chmod 700 "$DATA_DIR/musicbot" || true
    if [ -d "$DATA_DIR/musicbot/data" ]; then
      chown -R "$RUN_UID:$RUN_GID" "$DATA_DIR/musicbot/data" || die "could not give $DATA_DIR/musicbot/data to $RUN_UID:$RUN_GID; run eigenmatrix as root"
      chmod 700 "$DATA_DIR/musicbot/data" || true
    fi
    ensure_dir "$DATA_DIR/musicbot/logs"
  fi
  if [ -d "$DATA_DIR/draupnir" ]; then
    chown "$ME_IDS" "$DATA_DIR/draupnir" || true
    if [ -f "$DATA_DIR/draupnir/management_room" ] && [ ! -L "$DATA_DIR/draupnir/management_room" ]; then
      chown -h "$ME_IDS" "$DATA_DIR/draupnir/management_room" || true
      chmod 600 "$DATA_DIR/draupnir/management_room" || true
    fi
    if [ -d "$DATA_DIR/draupnir/storage" ]; then
      chown -R "$RUN_UID:$RUN_GID" "$DATA_DIR/draupnir/storage" || die "could not give $DATA_DIR/draupnir/storage to $RUN_UID:$RUN_GID; run eigenmatrix as root"
    fi
  fi
  if [ -d "$DATA_DIR/ntfy" ]; then
    chown "$ME_IDS" "$DATA_DIR/ntfy" || true
    if [ -d "$DATA_DIR/ntfy/data" ]; then
      chown -R "$RUN_UID:$RUN_GID" "$DATA_DIR/ntfy/data" || die "could not give $DATA_DIR/ntfy/data to $RUN_UID:$RUN_GID; run eigenmatrix as root"
    fi
  fi

  if [ -d "$DATA_DIR/topologies" ] && [ ! -L "$DATA_DIR/topologies" ]; then
    chown "$ME_IDS" "$DATA_DIR/topologies" || true
    chmod 700 "$DATA_DIR/topologies" || true
    local _tf
    for _tf in "$DATA_DIR"/topologies/*; do
      [ -f "$_tf" ] && [ ! -L "$_tf" ] || continue
      chown -h "$ME_IDS" "$_tf" || true
      chmod 600 "$_tf" || true
    done
  fi
  if [ "$RESTORE_DEFER_TOPOLOGY" = 1 ]; then
    RESTORE_DEFER_TOPOLOGY=0
    resolve_topology
    resolve_redis
    load_proxy_config
    ! redis_managed || [ -n "$VALKEY_IMAGE" ] || VALKEY_IMAGE="$(valkey_image)"
  fi

  # Generate the configuration from config.env and the restored secrets.
  ensure_secrets
  # (Double puppeting: no account in its registration before the 'up' that
  # follows has checked it against the accounts as they are now; a
  # restored record stays in force.)
  DOUBLE_PUPPET_HELD=""
  ! hs_is_synapse || DOUBLE_PUPPET_HELD="$(double_puppet_loaded | xargs)"
  render_all
  stack_start_check

  if [ "$DATABASE" = bundled ] && { postgres_needed || compgen -G "$stage/db/*.dump" >/dev/null; }; then
    info "starting a new database"
    compose up -d postgres || die "could not start the database"
    for i in $(seq 1 60); do db_ready && break; sleep 2; done
    db_ready || die "the database did not start; check './eigenmatrix logs postgres'"
    DB_HAVE=""
  fi
  for f in "$stage"/db/*.dump; do [ -f "$f" ] || continue; restore_database "$f" "$may_create"; done
  # (Kept encrypted: the record of the passwords given in the store too.)
  [ "$DB_RECORDED" = 0 ] || store_seal
  rm -rf "$stage"

  info "starting the server"
  cmd_up
  # (up named each service that is not ready.)
  if [ "${#READY_BAD[@]}" -gt 0 ]; then
    echo "the restore is done and the server was started, but not every service is ready: $(ready_names); 'eigenmatrix status' shows them" >&2
    exit "$EXIT_UNREADY"
  fi
  info "restore complete: $MATRIX_SERVER_NAME is running from $DATA_DIR"
}

