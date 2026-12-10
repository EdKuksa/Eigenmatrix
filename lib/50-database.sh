# shellcheck shell=bash
# ------------------------------------------------------ the server stamp ----
#
# A disk that is not mounted must never look like a fresh install: DATA_DIR
# is then missing or an empty mount point, and 'up' would make a new server
# there, with a new signing key, under the same name. So once 'up' has
# started the stack (and on every 'restore') a stamp is written next to the
# settings file, outside DATA_DIR: the server's name, where its data is, and
# its signing key's id and public half (not the key). It is not a secret.
# With a stamp, every command but 'restore' refuses a DATA_DIR that is
# missing or empty before anything is written (stamp_guard), and, once the
# secrets are open, a signing key that is missing or another (stamp_verify).
# Without one (a first install, or a checkout copied without it) an existing
# server is adopted: the next 'up' writes it.
#
# Apart from the stamp, the keys whose loss changes the server's identity or
# makes what a service stored unreadable are never made anew by themselves
# for a service that has state: the signing key (signing_key_guard), the
# sign-in service's encryption secret and signing key (render_mas) and the
# webhook service's key (render_webhooks). Without a backup,
# 'up --replace-lost <what>' makes one anew on purpose, after saying what is
# lost and asking: a new signing key is made with the old one's public half
# (from the stamp) listed as an old key, which other servers then still check
# what it signed with. See docs/troubleshooting.md.

# Named after the settings file (the file itself, whatever path or link
# names it), so that two in one folder have one each.
STAMP_FILE=""
stamp_file_init() {
  STAMP_FILE="$(realpath -m -- "$CONFIG_FILE")"
  STAMP_FILE="$(dirname -- "$STAMP_FILE")/.$(basename -- "$STAMP_FILE").server"
}
STAMP_RENEW=0     # restore: the stamp is written for the server it puts in place
STAMP_RECHECK=0   # stamp_guard looks again once main holds the lock
STAMP_HELP="docs/troubleshooting.md#the-servers-data-is-not-where-it-was"
# up --replace-lost: what is to be made anew (REPLACE_LOST), --yes, and
# what was, once confirmed (REPLACED: replace_lost_plan).
REPLACE_LOST=""; REPLACE_YES=0; REPLACED=""
REPLACE_KINDS="signing-key sign-in-keys webhooks-key"
OLD_SIGNING_KEYS=old_signing_keys   # in the secrets folder: the keys signed with before

stamp_get() { sed -n "s/^$1=//p" "$STAMP_FILE" 2>/dev/null | head -1; } # <KEY>

# A signing key's id and public half, as "ed25519:<id> <public key>", the
# public key in unpadded base64 as the homeserver publishes it. The file
# holds the private seed; the public key is worked out from it by openssl.
signing_key_print() { # <signing.key>
  local alg="" id="" seed="" b
  read -r alg id seed < "$1" || [ -n "$seed" ] || return 1
  [ "$alg" = ed25519 ] && [ -n "$id" ] && [ -n "$seed" ] || return 1
  while [ $(( ${#seed} % 4 )) != 0 ]; do seed="$seed="; done
  # (An Ed25519 private key in PKCS#8: this prefix, then the 32-byte seed.
  # The public key in DER is 12 bytes of prefix, 16 characters of base64,
  # then the 32 bytes of the key.)
  b="$({ printf '\x30\x2e\x02\x01\x00\x30\x05\x06\x03\x2b\x65\x70\x04\x22\x04\x20'; printf '%s' "$seed" | base64 -d 2>/dev/null; } \
    | openssl pkey -inform DER -pubout -outform DER 2>/dev/null | base64 -w0)" || return 1
  [ "${#b}" = 60 ] || return 1
  b="${b:16}"
  echo "ed25519:$id ${b%%=*}"
}

# DATA_DIR has nothing in it but what any command makes first.
data_dir_empty() {
  [ -z "$(find "$DATA_DIR/" -mindepth 1 -maxdepth 1 ! -name .eigenmatrix.lock ! -name "$STORE_ID_FILE" ! -name lost+found -print -quit 2>/dev/null)" ]
}

# Before a command reads or writes anything (main): the server the stamp
# names has its folder. [locked]: looked at again, holding the lock.
stamp_guard() {
  [ -f "$STAMP_FILE" ] || return 0
  [ -r "$STAMP_FILE" ] || die "cannot read $STAMP_FILE (it says where this server's data is); run eigenmatrix as the user that wrote it"
  local was name what="" moved=""
  if [ ! -d "$DATA_DIR" ]; then what="is not there"
  elif data_dir_empty; then what="is empty"
  else stamp_guard_secrets "${1:-}"; return 0
  fi
  # Another eigenmatrix may be replacing what is in DATA_DIR (restore): its
  # lock file stays there meanwhile. A command that takes the lock looks
  # again once it has it; an empty mount point has no such file, and
  # nothing is written in it.
  if [ "${1:-}" != locked ] && [ "$LOCK_WANT" = exclusive ] && [ -f "$DATA_DIR/.eigenmatrix.lock" ]; then
    STAMP_RECHECK=1; return 0
  fi
  was="$(stamp_get DATA_DIR)"; name="$(stamp_get SERVER_NAME)"
  [ -z "$was" ] || [ "$was" = "$(realpath -m -- "$DATA_DIR")" ] || [ "$was" -ef "$DATA_DIR" ] \
    || moved=" The stamp names $was as its folder."
  die "this server's data is not there: is the disk, pool or share it is on mounted (on Unraid: is the array started)? Nothing was created, changed or started.
  DATA_DIR ($DATA_DIR, set in $CONFIG_FILE) $what, but the server ${name:-$MATRIX_SERVER_NAME} was set up with these settings before ($STAMP_FILE).$moved
  - Mount it, then run this again.
  - If a new server is really meant here: restore a backup into it ('eigenmatrix restore <archive>'),
    or delete $STAMP_FILE and run 'eigenmatrix up' to start one from nothing.
  See $STAMP_HELP"
}

# The same for a secrets folder outside DATA_DIR, on a disk of its own: it,
# and the encrypted store next to it, are not there, or the folder is empty.
# (A folder with files but without signing.key is a lost key: lost_key.)
# The lock waited for as above: a restore moves that folder aside too.
stamp_guard_secrets() { # [locked]
  local what name
  [ "$SECRETS_HOME" != "$DATA_DIR/secrets" ] && [ ! -e "$SECRETS_STORE" ] || return 0
  if [ ! -d "$SECRETS_HOME" ]; then what="is not there"
  elif [ -z "$(ls -A "$SECRETS_HOME" 2>/dev/null)" ]; then what="is empty"
  else return 0
  fi
  if [ "${1:-}" != locked ] && [ "$LOCK_WANT" = exclusive ] && [ -f "$DATA_DIR/.eigenmatrix.lock" ]; then
    STAMP_RECHECK=1; return 0
  fi
  name="$(stamp_get SERVER_NAME)"
  die "this server's secrets are not there: is the disk, pool or share they are on mounted (on Unraid: is the array started)? Nothing was created, changed or started.
  SECRETS_DIR ($SECRETS_HOME, set in $CONFIG_FILE) $what, but the server ${name:-$MATRIX_SERVER_NAME} was set up with these settings before ($STAMP_FILE).
  - Mount it, then run this again.
  - If its secrets are lost: put them back from a backup ('eigenmatrix restore <archive> --force').
  See $STAMP_HELP"
}

# Once the secrets are open (ensure_secrets): the signing key is the one the
# stamp names. For a restore, the stamp is written anew instead.
stamp_verify() {
  local key="$SECRETS_DIR/signing.key" have want
  if [ "$STAMP_RENEW" = 1 ]; then stamp_put; return 0; fi
  [ -f "$STAMP_FILE" ] || return 0
  want="$(stamp_get SIGNING_KEY)"
  [ -n "$want" ] || return 0
  # (Missing: signing_key_guard, which the stamp tells that the server has data.)
  [ -f "$key" ] || return 0
  have="$(signing_key_print "$key")" || die "cannot read the signing key $key (not an ed25519 key as Synapse writes it?)"
  [ "$have" != "$want" ] || return 0
  # The key made in place of the one the stamp names (up --replace-lost),
  # which the stamp announced before it was written: brought up to date.
  if [ "$have" = "$(stamp_get NEXT_SIGNING_KEY)" ]; then
    info "the signing key was made anew in place of ${want%% *}; $STAMP_FILE now names ${have%% *}"
    stamp_put; return 0
  fi
  die "the data in $DATA_DIR is not this server's: its signing key is $have, and the server
  set up with these settings ($STAMP_FILE) had $want. Nothing was changed or started.
  - If DATA_DIR or SECRETS_DIR was changed by mistake, or another disk is mounted in its place,
    set it right and run this again.
  - If this is the server these settings are to run from now on, delete $STAMP_FILE and run
    this again.
  See $STAMP_HELP"
}

# Written once 'up' (or an update or rollback) has started the stack, and by
# 'restore'; only when something in it changes. Not having it is no reason
# to stop: it is said, and the next command tries again.
# The key about to be made in place of the stamp's (up --replace-lost):
# written into the stamp first, so that the next run takes that key and no
# other (stamp_verify). stamp_put drops it again.
stamp_next() { # <print of the new key>
  [ -f "$STAMP_FILE" ] || return 0
  local text; text="$(grep -v '^NEXT_SIGNING_KEY=' "$STAMP_FILE")"$'\n'"NEXT_SIGNING_KEY=$1"
  ( umask 077; printf '%s\n' "$text" > "$STAMP_FILE.new" && mv -f -- "$STAMP_FILE.new" "$STAMP_FILE" ) \
    || { rm -f -- "$STAMP_FILE.new"; die "could not write $STAMP_FILE; nothing was replaced"; }
}
stamp_put() {
  hs_stamp_write
  local key="$SECRETS_DIR/signing.key" print created text
  [ "$LOCK_BUSY" != 1 ] && [ -f "$key" ] || return 0
  print="$(signing_key_print "$key")" || { warn "cannot read the signing key $key, so $STAMP_FILE was not written"; return 0; }
  created=""
  [ ! -f "$STAMP_FILE" ] || [ "$(stamp_get SIGNING_KEY)" != "$print" ] || created="$(stamp_get CREATED)"
  [ -n "$created" ] || created="$(utc_now)"
  text="# The server these settings run, and where its data is: written by eigenmatrix
# ('up', 'restore'). Not a secret (the signing key's public half). Without its
# data there, eigenmatrix refuses to start: see docs/files.md.
SERVER_NAME=$MATRIX_SERVER_NAME
DATA_DIR=$(realpath -m -- "$DATA_DIR")$([ "$MEDIA_SEPARATE" = 0 ] || printf "\nMEDIA_DIR=%s" "$MEDIA_DIR")
SIGNING_KEY=$print
CREATED=$created"
  # (The media folder's mark names the same key: media_marker_put.)
  media_marker_put
  [ "$text" != "$(cat "$STAMP_FILE" 2>/dev/null)" ] || return 0
  ( umask 077; printf '%s\n' "$text" > "$STAMP_FILE.new" && mv -f -- "$STAMP_FILE.new" "$STAMP_FILE" ) || { rm -f -- "$STAMP_FILE.new"; warn "could not write $STAMP_FILE, which keeps a disk that is not mounted from looking like a new install (docs/files.md); the next command tries again"; }
}

# --- lost keys

replace_lost_wanted() { case " $REPLACE_LOST " in *" $1 "*) ;; *) return 1 ;; esac; }
replace_lost_done() { case " $REPLACED " in *" $1 "*) ;; *) return 1 ;; esac; }
SIGNIN_LOST=""   # sign-in-keys: the files of the sign-in service that are missing

# What making each anew costs, said by the refusal and before it is done.
lost_key_cost() { # <what>
  case "$1" in
    signing-key)
      echo "The signing key is the server's identity: other servers check everything it signed with it."
      if [ -n "$(stamp_get SIGNING_KEY)" ]; then
        echo "  A new key is listed with the old one's public half, from $STAMP_FILE, as an old key, so"
        echo "  other servers can still check what it signed before; they learn the new key when they next ask."
      else
        echo "  There is no stamp that records the old key, so a new key cannot list it: servers that"
        echo "  have not seen it cannot check what this server signed before, and may refuse its older events."
      fi ;;
    sign-in-keys)
      local f
      [ -n "$SIGNIN_LOST" ] || SIGNIN_LOST="$(signin_lost)"
      for f in $SIGNIN_LOST; do
        case "$f" in
          */mas_encryption_secret)
            echo "With a new encryption secret, what the sign-in service encrypted in its database cannot be"
            echo "  read any more (the client secrets of its clients and of the sign-in provider, which its"
            echo "  settings hold), and people signed in to its pages in a browser sign in there again." ;;
          *)
            echo "With a new signing key, what the sign-in service signed before (the ID tokens it gave apps)"
            echo "  can no longer be checked against it; apps fetch its new key." ;;
        esac
      done ;;
    webhooks-key)
      echo "With a new key, what the webhook service encrypted with the old one cannot be read any more:"
      echo "  the tokens it keeps for other services connected to it (with only the webhooks eigenmatrix"
      echo "  sets up, little or nothing). The webhooks themselves are kept in their rooms and keep working." ;;
  esac
}

# The sign-in service's files that are missing.
signin_lost() {
  local f
  for f in "$(secret_file MAS_ENCRYPTION_SECRET)" "$SECRETS_DIR/$MAS_SIGNING_KEY"; do [ -s "$f" ] || echo "$f"; done
}

# A key is missing, and its service has data: stop, unless 'up --replace-lost'
# planned to make it anew (replace_lost_plan, which asked before anything
# was written).
lost_key() { # <what> <file> <why it is needed> [another way on]
  replace_lost_done "$1" && return 0
  die "$2 is missing, but $3.
  $(lost_key_cost "$1")
  eigenmatrix does not make a new one by itself. Nothing was started.
  - If the secrets folder is on a disk that is not mounted, mount it and run this again.
  - Otherwise put the file back from a backup ('eigenmatrix restore <archive> --force' restores
    the whole server).${4:+
  $4}
  - Without a backup: 'eigenmatrix up --replace-lost $1' makes a new one, after saying what is lost.
  See $STAMP_HELP"
}

# up --replace-lost, before anything is written: every kind named applies
# (its file is missing, its service has data, the settings use it), what
# each loses is said, and each is confirmed. A refusal or a 'no' here
# changes nothing. Then the files are made where they always are, each in
# a way a later stop (a port in use, Ctrl-C) leaves a server that a plain
# 'up' starts: the signing key with its old one listed and the stamp
# rewritten (ensure_signing_key; stamp_verify accepts the key the stamp
# announced), the others as for a new service.
replace_lost_plan() {
  [ -n "$REPLACE_LOST" ] || return 0
  # (Nothing here reads standard input but the confirmations: the checks
  # below run docker, which would take the answers typed at a terminal.)
  # The secrets, open as ensure_secrets opens them; nothing is made yet.
  secure_data_dir
  if store_on; then store_open; fi
  local w f ev db_lost=0 plan=""
  [ "$DATABASE" != bundled ] || [ -f "$(secret_file POSTGRES_PASSWORD)" ] || db_lost=1
  for w in $REPLACE_LOST; do
    ev=""
    case "$w" in
      signing-key)
        f="$SECRETS_DIR/signing.key"
        [ ! -f "$f" ] || replace_lost_there "$w" "$f"
        ev="$(signing_key_evidence)"
        if [ -z "$ev" ] && [ "$DATABASE" = external ] && synapse_db_has_data </dev/null; then
          ev="the database $DB_NAME on $DB_HOST holds a homeserver's data"
        fi ;;
      sign-in-keys)
        [ "$AUTH" = mas ] || die "--replace-lost sign-in-keys: AUTH is $AUTH, so there is no sign-in service. Nothing was changed"
        SIGNIN_LOST="$(signin_lost)"
        f="$(echo $SIGNIN_LOST)"
        [ -n "$SIGNIN_LOST" ] || replace_lost_there "$w" "$(secret_file MAS_ENCRYPTION_SECRET) and $SECRETS_DIR/$MAS_SIGNING_KEY"
        replace_lost_db_reachable "$db_lost" "$w"
        ev="$(mas_state_evidence </dev/null)"
        [ -z "$ev" ] || ev="the sign-in service has stored data ($ev)" ;;
      webhooks-key)
        [ "$ENABLE_WEBHOOKS" = true ] || die "--replace-lost webhooks-key: the webhook service is switched off (ENABLE_WEBHOOKS). Nothing was changed"
        f="$SECRETS_DIR/hookshot_passkey.pem"
        [ ! -s "$f" ] || replace_lost_there "$w" "$f"
        replace_lost_db_reachable "$db_lost" "$w"
        ev="$(webhooks_state_evidence </dev/null)"
        [ -z "$ev" ] || ev="the webhook service has stored data ($ev)" ;;
    esac
    [ -n "$ev" ] || die "--replace-lost $w: its service has no data yet, so 'eigenmatrix up' makes $f as for a new one; run it without --replace-lost. Nothing was changed"
    plan="$plan$w"$'\t'"$f"$'\t'"$ev"$'\n'
  done
  local file why
  # (The plan on its own descriptor: the answers come on standard input.)
  while IFS=$'\t' read -r w file why <&3; do
    [ -n "$w" ] || continue
    {
      echo
      echo "$file is missing, and $why."
      echo "--replace-lost $w: a new one is made."
      echo "  $(lost_key_cost "$w")"
      echo
    } >&2
    confirm "Make a new one? Type 'replace' to go ahead:" replace "$REPLACE_YES"
  done 3<<<"$plan"
  # (All confirmed: from here on each is made.)
  for w in $REPLACE_LOST; do REPLACED="$REPLACED $w"; done
}
replace_lost_there() { # <what> <file>
  die "--replace-lost $1: $2 is there, so there is nothing to replace. Nothing was changed"
}
# The database is asked whether a service has data: the bundled one has to
# run, which it cannot while the file of its init password is missing.
replace_lost_db_reachable() { # <postgres_password missing 0/1> <what>
  [ "$1" = 1 ] || return 0
  db_ready </dev/null && return 0
  die "--replace-lost $2: the database is needed to see whether that service has data, and it cannot start while $(secret_file POSTGRES_PASSWORD) is missing. A plain 'eigenmatrix up' makes that file anew (the database reads it only when it is first made) and stops at the lost key; then run this again. Nothing was changed"
}

# The old signing key's public half, from the stamp, into the secrets
# folder's list of old keys, which render_synapse names in homeserver.yaml
# (old_signing_keys): from now on it has expired.
old_signing_key_keep() {
  local old id pub f="$SECRETS_DIR/$OLD_SIGNING_KEYS"
  old="$(stamp_get SIGNING_KEY)"
  [ -n "$old" ] || { warn "no stamp records the old signing key, so it cannot be listed as an old key"; return 0; }
  id="${old%% *}"; pub="${old#* }"
  [ ! -f "$f" ] || ! grep -q "^$id " "$f" || return 0
  { [ ! -f "$f" ] || cat "$f"; printf '%s %s %s\n' "$id" "$pub" "$(date +%s)000"; } | write_file "$f"
  info "the old signing key $id is listed as an old key (old_signing_keys), from $STAMP_FILE"
}

# What shows, without a database query, that the homeserver has state a new
# signing key would cut it off from: the stamp, compose.yaml (written only
# once the key is there), the bundled database's files, stored media.
signing_key_evidence() {
  if [ -f "$STAMP_FILE" ]; then echo "the server was set up with these settings before ($STAMP_FILE)"
  elif [ -f "$COMPOSE_FILE" ]; then echo "this server has data ($COMPOSE_FILE is there)"
  elif [ "$DATABASE" = bundled ] && [ -n "$(ls -A "$DATA_DIR/postgres" 2>/dev/null)" ]; then echo "this server has data (its database is in $DATA_DIR/postgres)"
  elif [ -d "$MEDIA_DIR" ] && media_has_files "$MEDIA_DIR"; then echo "this server has data (media in $MEDIA_DIR)"
  fi
}
# An external database that Synapse has set up (fails if it cannot be read).
synapse_db_has_data() {
  local row
  row="$(db_psql -tAc "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename = 'events'" 2>&1)" \
    || die "cannot read the database $DB_NAME on $DB_HOST: $row"
  [ "${row//[!0-9]/}" != 0 ]
}

# Before a signing key is made: never by itself for a server that has
# state. (An external database with Synapse's tables: check_external_db.)
signing_key_guard() {
  local key="$SECRETS_DIR/signing.key" ev
  [ ! -f "$key" ] || return 0
  ev="$(signing_key_evidence)"
  [ -n "$ev" ] || return 0
  signing_key_lost "$ev"
}
signing_key_lost() { lost_key signing-key "$SECRETS_DIR/signing.key" "$1"; } # <why it is needed>

# Whether the homeserver's database server holds data, so that it has to be
# asked (bundled: its folder is not empty; external: always).
db_may_hold_data() { [ "$DATABASE" != bundled ] || [ -n "$(ls -A "$DATA_DIR/postgres" 2>/dev/null)" ]; }

# What shows that the sign-in service has stored data its keys protect: its
# database is there and has its tables. Prints it; nothing if not.
mas_state_evidence() {
  db_may_hold_data || return 0
  if [ -n "$PLAN_SHADOW" ]; then
    [ "$DATABASE" = bundled ] && db_ready || return 0
  else
    db_server_up "to see whether the sign-in service has data, as a key of it is missing" >&2
  fi
  local r n
  r="$(db_catalog -tAc "SELECT 1 FROM pg_database WHERE datname = $(sql_str "$MAS_DB")")" \
    || die "cannot reach the database server, to see whether the sign-in service has data (its keys are missing)"
  [ "$r" = 1 ] || return 0
  n="$(mas_db_users "$MAS_DB")" || die "cannot read the sign-in service's database $MAS_DB, to see whether it has data (its keys are missing)"
  [ "$n" -lt 0 ] || echo "its database $MAS_DB has its tables"
}

# The same for the webhook service: its bot has an account on the homeserver
# (made at its first start; what it encrypts is kept there).
webhooks_state_evidence() {
  db_may_hold_data || return 0
  if [ -n "$PLAN_SHADOW" ]; then
    [ "$DATABASE" = bundled ] && db_ready || return 0
  else
    db_server_up "to see whether the webhook service has run, as its key is missing" >&2
  fi
  local n bot; bot="$(webhooks_bot)"
  n="$(db_psql -tAc "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename = 'users'")" \
    || die "cannot read the homeserver's database, to see whether the webhook service has run (its key is missing)"
  [ "${n//[!0-9]/}" = 1 ] || return 0
  n="$(db_psql -tAc "SELECT count(*) FROM users WHERE name = $(sql_str "$bot")")" \
    || die "cannot read the homeserver's database, to see whether the webhook service has run (its key is missing)"
  [ "${n//[!0-9]/}" = 0 ] || echo "its bot $bot has an account on the homeserver"
}

# -------------------------------------------------------------- database ----

urlenc() { # percent-encode a value for use inside a connection URI
  local s="$1" out="" c i
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    case "$c" in [a-zA-Z0-9._~-]) out+="$c" ;; *) out+="$(printf '%%%02X' "'$c")" ;; esac
  done
  echo "$out"
}

PG_TOOLS_IMAGE=""   # client image for an external server; see pg_tools_image
# Where db_run finds the parts' passwords and writes its password file, if
# not the secrets folder: restore's, the archive's secrets folder, until it
# is in place.
DB_SECRETS_DIR=""
db_secrets_dir() { if [ -n "$DB_SECRETS_DIR" ]; then echo "$DB_SECRETS_DIR"; else echo "$SECRETS_DIR"; fi; }
# A role and its password db_run knows besides the parts' (the trial of the
# move to the sign-in service: its scratch database's role).
DB_EXTRA_ROLE=""; DB_EXTRA_PASSWORD=""

db_run() { # [--as <role>] <program> [args...]: run a PostgreSQL client program against the database server
  # As DB_ADMIN_USER, unless --as names another role; without one (an
  # external server whose roles you made) as the role of the database -d
  # names: each part's role has its database's name. On the bundled server
  # through the container's socket, where PostgreSQL asks no password.
  local role="$DB_ADMIN_USER" db=""
  if [ "${1:-}" = --as ]; then role="$2"; shift 2; fi
  local prog="$1" args=(); shift
  # A database name given with -d is read as connection settings when it
  # holds '=' or starts with postgres://: it goes as dbname='<name>' instead.
  while [ $# -gt 0 ]; do
    if [ "$1" = -d ] && [ $# -gt 1 ]; then db="$2"; args+=(-d "$(pg_dbname "$2")"); shift 2; else args+=("$1"); shift; fi
  done
  [ -n "$role" ] || role="$db"
  [ -n "$role" ] || die "internal: db_run without a role"
  set -- ${args[@]+"${args[@]}"}
  if [ "$DATABASE" = bundled ]; then
    compose exec -T postgres "$prog" -U "$role" "$@"
  else
    db_external_run "$(pgpass_line "$role" "$(db_role_password "$role")")" "$prog" -U "$role" "$@"
  fi
}

db_psql() { db_run psql -d "$DB_NAME" "$@"; } # psql on the homeserver's database
db_admin() { db_run psql -d "$DB_ADMIN_DATABASE" -v ON_ERROR_STOP=1 "$@"; } # psql for creating and dropping databases, as the administrator, on its own database
# A question about the server as a whole (its databases, its version): as
# the administrator, or without one as the homeserver's role.
db_catalog() {
  if [ -n "$DB_ADMIN_USER" ]; then db_admin "$@"
  elif hs_is_synapse; then db_psql -v ON_ERROR_STOP=1 "$@"
  else
    local _p=()
    read -r -a _p < <(db_parts) || true
    [ ${#_p[@]} -gt 0 ] || die "no active service requires PostgreSQL on HOMESERVER=$HOMESERVER"
    db_run --as "$(role_of "${_p[@]}")" psql -d "$(db_of "${_p[@]}")" -v ON_ERROR_STOP=1 "$@"
  fi
}

# TLS to an external server (DB_SSLMODE): require encrypts, verify-ca also
# checks that the certificate is from an authority the client trusts,
# verify-full that it is for DB_HOST too. Every client of the server gets
# the same mode: the homeserver (psycopg2, libpq), the sign-in service
# (sqlx), each bridge (lib/pq) and eigenmatrix's own calls (psql, pg_dump,
# pg_restore: libpq). With DB_SSL_CA they trust its authorities and no
# other, but for the sign-in service: its sqlx adds them to the public web
# authorities built into it, and is not promised to check the name under verify-ca (so
# verify-full is the mode to keep). (DATA_DIR/ca/database.pem, a copy, mounted read-only at
# DB_CA_TARGET; eigenmatrix's calls mount the file itself there); without,
# the authorities of their image's system list (SYSTEM_CA_BUNDLE) and
# EXTRA_CA_FILE's. Each is named as a file each reads (db_ca_path): none of
# them takes the system's list by itself. The file is named only for
# verify-ca and verify-full: libpq and lib/pq check the authority with
# require too when given one.
DB_CA_TARGET=/etc/ssl/eigenmatrix-db-ca.pem
db_tls_verifies() { [ "$DATABASE" = external ] && case "$DB_SSLMODE" in verify-*) true ;; *) false ;; esac; }
db_ssl_ca_staged() { db_tls_verifies && [ -n "$DB_SSL_CA" ]; }
# compose.yaml: DB_SSL_CA's copy for the homeserver and the sign-in service.
compose_db_ca_bind() { ! db_ssl_ca_staged || printf '\n%s' "$(compose_bind "$(extra_ca_bundle database)" "$DB_CA_TARGET" ro)"; }
db_ca_path() { # synapse | mas | bridge | tools: the authorities' file in that client's container
  if [ -n "$DB_SSL_CA" ]; then echo "$DB_CA_TARGET"; return 0; fi
  case "$1" in
    synapse|mas) if [ -n "$EXTRA_CA_FILE" ]; then echo "$EXTRA_CA_TARGET"; else echo "$SYSTEM_CA_BUNDLE"; fi ;;
    # (A bridge gets the homeserver's list, extra_ca_bundle synapse, mounted.)
    bridge) if [ -n "$EXTRA_CA_FILE" ]; then echo "$DB_CA_TARGET"; else echo "$SYSTEM_CA_BUNDLE"; fi ;;
    tools) echo /tmp/db-ca.pem ;;
  esac
}
# The settings that say so to each client: in homeserver.yaml's database
# args, the sign-in service's database section, a bridge's database address.
# (Each written at the end of the line before it, a line break first: on
# the bundled server there is nothing.)
synapse_db_tls() {
  [ "$DATABASE" = external ] || return 0
  printf '\n    sslmode: %s' "$DB_SSLMODE"
  ! db_tls_verifies || printf '\n    sslrootcert: %s' "$(db_ca_path synapse)"
}
mas_db_tls() {
  [ "$DATABASE" = external ] || return 0
  printf '\n  ssl_mode: %s' "$DB_SSLMODE"
  ! db_tls_verifies || printf '\n  ssl_ca_file: %s' "$(db_ca_path mas)"
}
bridge_db_tls() { # the end of its database address
  printf 'sslmode=%s' "$DB_SSLMODE"
  ! db_tls_verifies || printf '&sslrootcert=%s' "$(db_ca_path bridge)"
}
# compose.yaml: a bridge's list of authorities for that, mounted, and the
# label that starts it again when the list changes (LABEL_BRIDGE_CA).
bridge_ca_label() { [ -z "$LABEL_BRIDGE_CA" ] || printf '\n    labels:\n      eigenmatrix.config: "%s"' "$LABEL_BRIDGE_CA"; }
bridge_ca_bind() { [ -z "$LABEL_BRIDGE_CA" ] || printf '\n%s' "$(compose_bind "$(bridge_ca_file)" "$DB_CA_TARGET" ro)"; }
bridge_ca_file() { if db_ssl_ca_staged; then extra_ca_bundle database; else extra_ca_bundle synapse; fi; }

# A PostgreSQL client program in a container of its own against an external
# server, as RUN_UID: the passwords from <pgpass> (libpq's password file,
# written next to the secrets and mounted, then removed: on no command line
# and in no environment), TLS as DB_SSLMODE says. With --sh, a shell script
# instead (its arguments after it), with PGHOST and PGPORT set.
db_external_run() { # <pgpass lines> [--sh <script>] <program> [args...]
  local lines="$1" dir f rc=0 opts=() script="" img="$PG_TOOLS_IMAGE"; shift
  # (The commands that only read, doctor's, resolve no image themselves.)
  [ -n "$img" ] || img="$POSTGRES_IMAGE"
  [ -n "$img" ] || img="$(resolve_image postgres postgres "$POSTGRES_MAJOR-alpine" "$SET_POSTGRES_IMAGE" "")"
  if [ "$1" = --sh ]; then script="$2"; shift 2; fi
  if [ -n "$PLAN_SHADOW" ]; then
    dir="$PLAN_SHADOW/secrets"
  else
    dir="$(db_secrets_dir)"
    [ -d "$dir" ] || dir="$DATA_DIR"
  fi
  f="$(mktemp "$dir/.eigenmatrix-new.XXXXXX")" || die "cannot write in $dir"
  printf '%s\n' "$lines" > "$f" || { rm -f "$f"; die "cannot write $f"; }
  if [ "$(id -u)" = 0 ]; then chown "$RUN_UID:$RUN_GID" "$f"; fi
  opts=(-i --user "$RUN_UID:$RUN_GID" -e PGPASSFILE=/run/secrets/pgpass -e PGCONNECT_TIMEOUT=10
        -e "PGHOST=$DB_HOST" -e "PGPORT=$DB_PORT" -e "PGSSLMODE=$DB_SSLMODE" -v "$f:/run/secrets/pgpass:ro")
  # The authorities: DB_SSL_CA's alone; or the image's own (an image without
  # them adds none) and EXTRA_CA_FILE's, put together in its /tmp.
  local ca=":"
  if db_ssl_ca_staged; then
    opts+=(-e "PGSSLROOTCERT=$DB_CA_TARGET" -v "$DB_SSL_CA:$DB_CA_TARGET:ro")
  elif db_tls_verifies; then
    opts+=(-e "PGSSLROOTCERT=$(db_ca_path tools)")
    [ -z "$EXTRA_CA_FILE" ] || opts+=(-v "$EXTRA_CA_FILE:/run/extra-ca.pem:ro")
    ca="cat $SYSTEM_CA_BUNDLE /run/extra-ca.pem > $(db_ca_path tools) 2>/dev/null || true"
  fi
  if [ -n "$script" ]; then
    oneoff "$img" "${opts[@]}" --entrypoint sh -- -c "$ca; $script" sh "$@" || rc=$?
  else
    oneoff "$img" "${opts[@]}" --entrypoint sh -- -c "$ca; exec \"\$@\"" sh "$@" || rc=$?
  fi
  rm -f "$f"
  return "$rc"
}

# A setting in SQL: a name (of a database or role) in double quotes, a text
# in single quotes, with the quotes inside doubled, as PostgreSQL reads them.
sql_ident() { local d='"'; printf '"%s"' "${1//$d/$d$d}"; }
sql_str() { local q="'"; printf "'%s'" "${1//$q/$q$q}"; }
# A database name as libpq's connection settings: dbname='<name>', with '\'
# and the quote escaped by a '\'.
pg_dbname() { local b='\' q="'" s; s="${1//"$b"/"$b$b"}"; printf "dbname='%s'" "${s//"$q"/"$b$q"}"; }
# A host and port in a URI: an IPv6 address in brackets.
uri_hostport() { case "$1" in *:*) printf '[%s]:%s' "$1" "$2" ;; *) printf '%s:%s' "$1" "$2" ;; esac; } # <host> <port>
# A line of libpq's password file for any server and database, for <user>
# (* for any): '\' and ':' in a field escaped with '\'.
pgpass_line() { # <user> <password>
  local b='\' u="$1" p="$2"
  u="${u//"$b"/"$b$b"}"; p="${p//"$b"/"$b$b"}"
  printf '*:*:*:%s:%s\n' "${u//:/\\:}" "${p//:/\\:}"
}
db_bytes() { local LC_ALL=C; echo "${#1}"; } # <name>: its length in bytes
# Printable ASCII bytes only (0x20-0x7e); with <trimmed>, no leading or trailing space.
ascii_printable() { # <value> [trimmed]
  local LC_ALL=C
  if [ "${2:-}" = trimmed ]; then [[ $1 =~ ^[!-~]([\ -~]*[!-~])?$ ]]
  else [[ $1 =~ ^[\ -~]+$ ]]; fi
}

# A password as PostgreSQL keeps it: its SCRAM-SHA-256 verifier (RFC 5802,
# 7677; PostgreSQL's format SCRAM-SHA-256$<iterations>:<salt>$<StoredKey>:
# <ServerKey>, base64, a random salt of 16 bytes, 4096 iterations, as
# PostgreSQL makes them). eigenmatrix gives a role its password only so
# ('CREATE ROLE ... PASSWORD <verifier>'): the server keeps it as it is,
# and what it may write to its log (log_statement=all, or a failed
# statement) is the verifier, which does not log in. Worked out in Python,
# in the homeserver's image, without a network; the password on standard
# input. (The passwords eigenmatrix makes are hexadecimal: no SASLprep.)
SCRAM_PY='import sys, os, hashlib, hmac, base64
b = lambda x: base64.b64encode(x).decode()
for pw in sys.stdin.read().split("\n")[:-1]:
    salt = os.urandom(16)
    sp = hashlib.pbkdf2_hmac("sha256", pw.encode(), salt, 4096)
    ck = hmac.new(sp, b"Client Key", hashlib.sha256).digest()
    sk = hmac.new(sp, b"Server Key", hashlib.sha256).digest()
    print("SCRAM-SHA-256$4096:%s$%s:%s" % (b(salt), b(hashlib.sha256(ck).digest()), b(sk)))'
scram_verifiers() { # <password>...: a verifier each, a line each
  local p v n=0
  for p in "$@"; do
    ascii_printable "$p" || die "internal: a database password eigenmatrix sets is printable ASCII"
    n=$((n + 1))
  done
  v="$(printf '%s\n' "$@" | oneoff "$SYNAPSE_IMAGE" -i --network none --user "$RUN_UID:$RUN_GID" --entrypoint python -- -I -c "$SCRAM_PY")" || return 1
  [ "$(grep -cE '^SCRAM-SHA-256\$4096:[A-Za-z0-9+/=]+\$[A-Za-z0-9+/=]+:[A-Za-z0-9+/=]+$' <<<"$v")" = "$n" ] || return 1
  printf '%s\n' "$v"
}

# ------------------------------------------- the databases and their roles ----
#
# Every part of the server that keeps data in PostgreSQL has a database of
# its own there, named after DB_NAME (db_of): the homeserver's is DB_NAME,
# the sign-in service's DB_NAME_mas, each bridge's DB_NAME_bridge_<name>
# ('-' in the name as '_'), and the trial of the move to the sign-in service
# (mas_trial) uses DB_NAME_syn2mas_check. Two servers on one external
# PostgreSQL server need DB_NAMEs whose names do not overlap (not chat and
# chat_mas); the marker each role and database carries (db_mark) has a
# server stop at the other's rather than take it over.
#
# Each database belongs to a role of the same name (role_of), which logs in
# to that database and no other: no superuser, CREATEDB or CREATEROLE, and
# the other roles have no CONNECT on it (it is revoked from PUBLIC). Each
# role has a password of its own in the secrets folder, made by eigenmatrix:
# synapse_db_password, mas_db_password, bridges/<name>.db_password. A part
# logs in as its role only; the administrator's password reaches no part.
#
# The bundled server's administrator, postgres, is eigenmatrix's alone: its
# password (postgres_password) makes the server and is then removed from the
# role, so it is used through the container's socket only (db_run), where
# PostgreSQL asks no password. On an external server the administrator is
# DB_ADMIN_USER (a superuser, or a role with CREATEROLE and CREATEDB, which
# is made a member of each role it makes, so that it may make the role's
# database and act on it), used by eigenmatrix's own calls only. Without
# DB_ADMIN_USER, the roles and databases are yours to make ('eigenmatrix db
# sql' prints the statements), and eigenmatrix only checks them
# (db_roles_check). Roles and databases are made by db_app_ensure where
# missing, by 'up' before anything starts, when a bridge is set up and on
# restore; a role whose password file is missing gets a new one. A password
# goes to the server as its verifier only (scram_verifiers).
db_of() { # synapse | mas | maubot | check | bridge <name>: the database of that part
  case "$1" in
    synapse) printf '%s\n' "$DB_NAME" ;;
    mas) printf '%s\n' "${DB_NAME}_mas" ;;
    maubot) printf '%s\n' "${DB_NAME}_maubot" ;;
    check) printf '%s\n' "${DB_NAME}_syn2mas_check" ;;
    bridge) printf '%s\n' "${DB_NAME}_bridge_${2//-/_}" ;;
  esac
}
# (The sign-in service's is MAS_DB, which mas_trial sets to its scratch
# database for its own run.)
part_db() { if [ "$1" = mas ]; then printf '%s\n' "$MAS_DB"; else db_of "$@"; fi; }
role_of() { part_db "$@"; } # synapse | mas | maubot | bridge <name>: the role that part logs in as
db_password_of() { # synapse | mas | maubot | bridge <name>: that role's password
  local f sf; f="$(part_password_file "$@")"
  sf="$(plan_src "$f" 2>/dev/null || true)"
  [ -z "$sf" ] || [ ! -f "$sf" ] || printf '%s' "$(<"$sf")"
}
part_password_file() { # synapse | mas | maubot | bridge <name>: the file of the part's role's password
  local d; d="$(db_secrets_dir)"
  case "$1" in
    synapse) echo "$d/synapse_db_password" ;;
    mas) echo "$d/mas_db_password" ;;
    maubot) echo "$d/maubot_db_password" ;;
    bridge) echo "$d/bridges/$2.db_password" ;;
  esac
}
part_what() { # synapse | mas | maubot | bridge <name>
  case "$1" in synapse) echo "the homeserver" ;; mas) echo "the sign-in service" ;; maubot) echo "Maubot" ;; bridge) echo "bridge '$2'" ;; esac
}
# The parts this server's settings have a database for, a line each
# ("synapse", "mas", "maubot", "bridge <name>").
db_parts() {
  local b
  ! hs_is_synapse || echo synapse
  [ "$AUTH" != mas ] || echo mas
  [ "$ENABLE_MAUBOT" != true ] || echo maubot
  for b in $BRIDGES; do ! bridge_uses_db "$b" || echo "bridge $b"; done
}
# The password db_run gives <role>: the administrator's, a part's (by its
# role's name), or DB_EXTRA_ROLE's.
db_role_password() { # <role>
  local p b
  if [ -n "$DB_ADMIN_USER" ] && [ "$1" = "$DB_ADMIN_USER" ]; then printf '%s' "$DB_ADMIN_PASSWORD"; return 0; fi
  if [ -n "$DB_EXTRA_ROLE" ] && [ "$1" = "$DB_EXTRA_ROLE" ]; then printf '%s' "$DB_EXTRA_PASSWORD"; return 0; fi
  if [ "$1" = "$(db_of synapse)" ]; then p=(synapse)
  elif [ "$1" = "$MAS_DB" ]; then p=(mas)
  elif [ "$1" = "$(db_of maubot)" ]; then p=(maubot)
  else
    for b in $KNOWN_BRIDGES; do [ "$1" != "$(db_of bridge "$b")" ] || p=(bridge "$b"); done
  fi
  [ -n "${p[*]:-}" ] || return 0
  db_password_of "${p[@]}"
}

bridge_db_password_file() { echo "$SECRETS_DIR/bridges/$1.db_password"; } # <name>
bridge_db_password_add() { # <name>: made once, as add_secret makes the others
  local f; f="$(bridge_db_password_file "$1")"
  [ ! -f "$f" ] || return 0
  [ "$LOCK_BUSY" != 1 ] || return 0
  ensure_dir "$SECRETS_DIR/bridges"
  rand | write_file "$f"
  NEW_SECRETS="$NEW_SECRETS bridges/$1.db_password"
}

# Lossless single-line encoding for PostgreSQL names and comments crossing
# between PostgreSQL and bash, and for holders in db_names: PostgreSQL
# returns hex (encode(convert_to(..., 'UTF8'), 'hex')), and hex_to_esc
# escapes '\' and control bytes (< 0x20, 0x7f) as \xNN so field and line
# boundaries never collide with any role name or comment.
hex_encode() { # <string>: lowercase hex of its bytes
  local LC_ALL=C s="$1" i out="" c
  for (( i = 0; i < ${#s}; i++ )); do
    printf -v c '%02x' "'${s:i:1}"
    out+="$c"
  done
  printf '%s' "$out"
}
hex_to_esc() { # <hex>: decoded onto one line, '\' and control bytes as \xNN
  local LC_ALL=C h="$1" i out="" xx b
  for (( i = 0; i < ${#h}; i += 2 )); do
    xx="${h:i:2}"
    b=$((16#$xx))
    if (( b < 32 || b == 127 || b == 92 )); then
      out+="\\x$xx"
    else
      printf -v b "\\x$xx"
      out+="$b"
    fi
  done
  printf '%s' "$out"
}
db_esc() { hex_to_esc "$(hex_encode "$1")"; } # <string>
# Human-readable form of a hex-encoded PostgreSQL role name for messages
# (never for matching or storage): single-line escaped, quoted if empty or
# starting or ending with a space so it cannot vanish in a message.
db_disp_hex() { # <hex>
  local s; s="$(hex_to_esc "$1")"
  case "$s" in ""|" "*|*" ") printf '"%s"' "${s//\"/\"\"}" ;; *) printf '%s' "$s" ;; esac
}

# What the server has for this server's names (db_all_names), as the
# administrator sees it: "r <role>" and "d <database>" lines, "m <role>"
# for each role whose privileges it has (a member of it, or a superuser),
# "h <role>" when a non-superuser administrator holds membership or ADMIN
# on it, "k <database>" when it has CONNECT on the database, "super" for a
# superuser, "v <version>" (server_version_num), "maker" for one that may
# make roles and databases; "c r <role>\t<hex marker>" and
# "c d <database>\t<hex marker>" for each that carries an eigenmatrix
# marker (db_mark); "o <database>\t<hex owner>\t<hex collate|ctype|encoding>"
# for each database; "a <role>\t<hex another>" for each role but the
# administrator and the superusers that is a member of one or holds ADMIN
# on it, and "b <role>\t<hex group>" for each role one is a member of; on
# the bundled server also "admin-password" while its administrator still
# has one. Read once per run (DB_HAVE), and kept up to date by
# db_owned_make.
DB_HAVE=""
db_have() {
  [ -z "$DB_HAVE" ] || return 0
  db_server_up
  local names extra=""
  names="$(db_names_sql)"
  [ "$DATABASE" != bundled ] || extra="UNION ALL SELECT 'admin-password' FROM pg_authid WHERE rolname = current_user AND rolpassword IS NOT NULL
    UNION ALL SELECT 'public-connect' WHERE has_database_privilege('public', 'postgres', 'CONNECT')"
  DB_HAVE="$(db_admin -tA -c "SELECT 'r ' || rolname FROM pg_roles WHERE rolname IN ($names)
    UNION ALL SELECT 'd ' || datname FROM pg_database WHERE datname IN ($names)
    UNION ALL SELECT 'm ' || rolname FROM pg_roles WHERE rolname IN ($names) AND pg_has_role(current_user, oid, 'USAGE')
    UNION ALL SELECT 'h ' || g.rolname FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles x ON x.oid = a.member
      WHERE g.rolname IN ($names) AND x.rolname = current_user AND NOT x.rolsuper
    UNION ALL SELECT 'k ' || datname FROM pg_database WHERE datname IN ($names) AND has_database_privilege(current_user, oid, 'CONNECT')
    UNION ALL SELECT 'super' FROM pg_roles WHERE rolname = current_user AND rolsuper
    UNION ALL SELECT 'v ' || current_setting('server_version_num')
    UNION ALL SELECT 'maker' FROM pg_roles WHERE rolname = current_user AND rolcreaterole AND rolcreatedb
    UNION ALL SELECT 'c r ' || rolname || E'\t' || encode(convert_to(shobj_description(oid, 'pg_authid'), 'UTF8'), 'hex')
      FROM pg_roles WHERE rolname IN ($names) AND shobj_description(oid, 'pg_authid') LIKE 'eigenmatrix:%'
    UNION ALL SELECT 'c d ' || datname || E'\t' || encode(convert_to(shobj_description(oid, 'pg_database'), 'UTF8'), 'hex')
      FROM pg_database WHERE datname IN ($names) AND shobj_description(oid, 'pg_database') LIKE 'eigenmatrix:%'
    UNION ALL SELECT 'o ' || datname || E'\t' || encode(convert_to(pg_get_userbyid(datdba)::text, 'UTF8'), 'hex') || E'\t' || encode(convert_to(datcollate || '|' || datctype || '|' || pg_encoding_to_char(encoding), 'UTF8'), 'hex')
      FROM pg_database WHERE datname IN ($names)
    UNION ALL SELECT 'a ' || g.rolname || E'\t' || encode(convert_to(x.rolname::text, 'UTF8'), 'hex')
      FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles x ON x.oid = a.member
      WHERE g.rolname IN ($names) AND x.rolname <> current_user AND NOT x.rolsuper
    UNION ALL SELECT 'b ' || x.rolname || E'\t' || encode(convert_to(g.rolname::text, 'UTF8'), 'hex')
      FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles x ON x.oid = a.member
      WHERE x.rolname IN ($names) $extra" 2>&1)" \
    || if [ "$DATABASE" = bundled ]; then die "cannot read the roles and databases of the database server; check './eigenmatrix logs postgres'"
       else die "cannot connect to PostgreSQL at $DB_HOST:$DB_PORT as $DB_ADMIN_USER: $(db_error "$DB_HAVE")"; fi
  DB_HAVE="${DB_HAVE//$'\r'/}"
  return 0
}
db_has() { grep -qxF -- "$1" <<<"$DB_HAVE"; } # <line>
# Every role and database name this server's DB_NAME can use (homeserver,
# sign-in service, trial, and every non-imessage bridge in KNOWN_BRIDGES),
# a line each.
db_all_names() {
  local b
  db_of synapse
  db_of mas
  db_of maubot
  db_of check
  [ "$MAS_DB" = "$(db_of mas)" ] || [ "$MAS_DB" = "$(db_of check)" ] || printf '%s\n' "$MAS_DB"
  for b in $KNOWN_BRIDGES; do
    ! bridge_uses_db "$b" || db_of bridge "$b"
  done
}
# This server's names (db_all_names), as a list for SQL's IN (...).
db_names_sql() {
  local n out=""
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    out+="${out:+, }$(sql_str "$n")"
  done < <(db_all_names)
  printf '%s' "$out"
}
# The other roles that may act as <role> (members of it, or holding ADMIN on
# it, but the administrator and the superusers), and those it is a member
# of, from db_have: "" if none, else "<hex holders>|<hex groups>".
db_role_others() { # <role>: "<space-separated hex holders>|<space-separated hex groups>"
  local l k r o a="" b=""
  while IFS= read -r l; do
    k="${l%% *}"; l="${l#? }"; r="${l%%$'\t'*}"; o="${l#*$'\t'}"
    [ "$r" = "$1" ] || continue
    if [ "$k" = a ]; then case " $a " in *" $o "*) ;; *) a+="${a:+ }$o" ;; esac
    else case " $b " in *" $o "*) ;; *) b+="${b:+ }$o" ;; esac; fi
  done < <(grep -E '^[ab] ' <<<"$DB_HAVE")
  a="$(db_holders_foreign_hex "$1" "$a")"
  [ -z "$a$b" ] || printf '%s|%s\n' "$a" "$b"
}
# Of <hex roles> (space-separated hex strings) that may act as <role>, those
# this install does not know as allowed to: all but the administrator it
# connects as and the roles its record names for it (the administrator that
# made it, or one 'db adopt' was told of: db_known_holder).
db_holders_foreign_hex() { # <role> <space-separated hex roles>
  local role="$1" list="$2" adm_hex="" h out="" arr=()
  [ -z "$DB_ADMIN_USER" ] || adm_hex="$(hex_encode "$DB_ADMIN_USER")"
  read -r -a arr <<<"$list"
  for h in "${arr[@]}"; do
    [ -n "$h" ] || continue
    [ "$h" = "$adm_hex" ] && continue
    db_known_holder "$role" "$h" && continue
    case " $out " in *" $h "*) ;; *) out+="${out:+ }$h" ;; esac
  done
  printf '%s' "$out"
}
# Format a space-separated list of hex-encoded role names for a message.
db_hex_list_disp() { # <space-separated hex roles>
  local arr=() h out=""
  read -r -a arr <<<"$1"
  for h in "${arr[@]}"; do
    [ -n "$h" ] || continue
    out+="${out:+, }$(db_disp_hex "$h")"
  done
  printf '%s' "$out"
}

# What this install made or took as its own on an external server (db_owned_make,
# db adopt): "r <role>", "d <database>", and "h <role>\t<escaped holder>"
# lines in the secrets folder (db_names), kept with the other secrets and so
# restored with them. A role or database is this server's only if it is in it
# and carries the marker: the marker can be copied by anyone who may comment
# on a role of theirs, the record not.
DB_KNOWN_EXTRA=""
db_known_file() { echo "$(db_secrets_dir)/db_names"; }
db_known() { # r | d | h <entry>
  local f; f="$(db_known_file)"
  if [ -f "$f" ] && grep -qxF -- "$1 $2" "$f"; then return 0; fi
  [ -n "$DB_KNOWN_EXTRA" ] && [ -f "$DB_KNOWN_EXTRA" ] && grep -qxF -- "$1 $2" "$DB_KNOWN_EXTRA"
}
db_known_holder() { db_known h "$1"$'\t'"$(hex_to_esc "$2")"; } # <role> <holder hex>
db_known_holder_add() { db_known_put add h "$1"$'\t'"$(db_esc "$2")"; } # <role> <holder>
db_known_del_holders() { # <role>: remove every 'h <role>\t...' line from db_names
  local f pfx l; f="$(db_known_file)"
  [ -f "$f" ] || return 0
  pfx="h $1"$'\t'
  { while IFS= read -r l; do
      case "$l" in "$pfx"*) ;; *) printf '%s\n' "$l" ;; esac
    done < "$f"; } | sort -u | write_file "$f"
  [ -n "$DB_SECRETS_DIR" ] || store_seal
}
# Merge entries for this server's target DB_NAME (db_all_names) from <file>
# into db_names: keeps this host's record of the target server's roles and
# databases across a restore of a bundled or different-DB_NAME backup.
db_known_merge_target() { # <src file>
  [ -f "$1" ] || return 0
  local f names=() l keep="" k rest n t
  f="$(db_known_file)"
  mapfile -t names < <(db_all_names)
  while IFS= read -r l; do
    k="${l%% *}"; rest="${l#? }"
    case "$k" in
      r|d) n="$rest" ;;
      h) n="${rest%%$'\t'*}" ;;
      *) continue ;;
    esac
    for t in "${names[@]}"; do
      if [ "$n" = "$t" ]; then keep+="$l"$'\n'; break; fi
    done
  done < "$1"
  [ -n "$keep" ] || return 0
  { [ ! -f "$f" ] || cat "$f"; printf '%s' "$keep"; } | sort -u | write_file "$f"
  [ -n "$DB_SECRETS_DIR" ] || store_seal
}
db_known_put() { # add | del <r | d | h> <entry>...
  local how="$1" k="$2" f n; shift 2; f="$(db_known_file)"
  { [ ! -f "$f" ] || cat "$f"
    [ "$how" != add ] || for n; do printf '%s %s\n' "$k" "$n"; done
  } | { if [ "$how" = del ]; then local pat=(); for n; do pat+=(-e "$k $n"); done; grep -vxF "${pat[@]}" || true; else cat; fi; } \
    | sort -u | write_file "$f"
  # (Kept encrypted: in the store at once, unless it is the archive's.)
  [ -n "$DB_SECRETS_DIR" ] || store_seal
}

# The marker eigenmatrix gives each role and database it makes (COMMENT ON
# ROLE, COMMENT ON DATABASE): whose they are, this server's name and DB_NAME.
# On an external server a role or database of a part's name is used only
# if it carries this server's (db_marks_check): one made by anything else,
# or by another eigenmatrix server (DB_NAME=chat and DB_NAME=chat_mas share
# the name chat_mas), is left as it is.
db_mark() { printf 'eigenmatrix: %s, DB_NAME %s\n' "$MATRIX_SERVER_NAME" "$DB_NAME"; }
db_mark_hex_of() { # r | d <name>: hex of the eigenmatrix marker it carries ("" if none), from db_have
  local l
  while IFS= read -r l; do
    [ "${l%%$'\t'*}" != "c $1 $2" ] || { printf '%s\n' "${l#*$'\t'}"; return 0; }
  done < <(grep '^c ' <<<"$DB_HAVE")
  return 0
}
db_mark_of() { # r | d <name>: the eigenmatrix marker it carries ("" if none), single-line escaped
  local h; h="$(db_mark_hex_of "$1" "$2")"
  [ -z "$h" ] || printf '%s\n' "$(hex_to_esc "$h")"
}
db_marked() { [ "$(db_mark_hex_of "$1" "$2")" = "$(hex_encode "$(db_mark)")" ]; } # r | d <name>: it carries this server's marker
# This server's: marked as such, and in this install's record (db_known).
db_ours() { db_marked "$1" "$2" && db_known "$1" "$2"; } # r | d <name>
db_kind() { if [ "$1" = r ]; then echo role; else echo database; fi; } # r | d
# On an external server, as the administrator: each of <names> (default:
# every part's, db_parts) that is there as a role or a database is this
# server's (db_ours), and no other role may act as such a role (db_role_others),
# or eigenmatrix stops before it changes anything, naming each one and why.
db_marks_check() { # [<name>...]
  [ "$DATABASE" = external ] && [ -n "$DB_ADMIN_USER" ] || return 0
  local names=("$@") n k m mark_hex p o why="" other="" adopt=""
  if [ $# -eq 0 ]; then
    while read -r -a p; do names+=("$(part_db "${p[@]}")"); done < <(db_parts)
  fi
  [ ${#names[@]} -gt 0 ] || return 0
  db_have
  mark_hex="$(hex_encode "$(db_mark)")"
  for n in "${names[@]}"; do
    for k in r d; do
      db_has "$k $n" || continue
      if ! db_ours "$k" "$n"; then
        m="$(db_mark_hex_of "$k" "$n")"
        if [ "$m" = "$mark_hex" ]; then why+=$'\n'"  the $(db_kind "$k") $n: it carries this server's marker, but this install did not make it nor take it as its own: something else made it (a marker is only a comment, which another role may copy)"; adopt=1
        elif [ -n "$m" ]; then why+=$'\n'"  the $(db_kind "$k") $n: made by eigenmatrix for another server ('$(hex_to_esc "$m")')"; other=1
        else why+=$'\n'"  the $(db_kind "$k") $n: not made by eigenmatrix for this server (it carries no marker)"; adopt=1; fi
      fi
      [ "$k" = r ] || continue
      o="$(db_role_others "$n")"
      [ -z "${o%%|*}" ] || why+=$'\n'"  the role $n: $(db_hex_list_disp "${o%%|*}") may act as it (a member of it, or holding ADMIN on it), which only the administrator $DB_ADMIN_USER may (REVOKE $(sql_ident "$n") FROM <each>, as a superuser there)"
      [ -z "${o#*|}" ] || why+=$'\n'"  the role $n: it is a member of $(db_hex_list_disp "${o#*|}"), with what those may do (REVOKE <each> FROM $(sql_ident "$n"))"
    done
  done
  [ -n "$why" ] || return 0
  die "$DB_HOST:$DB_PORT has roles or databases of the names this server's parts use that eigenmatrix does not take as this server's, so nothing was changed:$why
Give this server another DB_NAME, whose names are free there (docs/database.md#names)$([ -z "$adopt" ] || [ -n "$other" ] || echo "; or, if they are this server's (made for it by hand, or loaded by you), take them as its own: 'eigenmatrix db adopt'")"
}
# The server's own words from a client's output: its last line that says
# something, without psql's prefix.
db_error() { grep -v -e '^[[:space:]]*$' -e '^password retrieved from file' <<<"$1" | tail -n 1 | sed -e 's/^psql: //' -e 's/^error: //'; }

# SQL run as the administrator, on standard input (so on no command line).
# A password in it is a verifier (scram_verifiers). On the bundled server
# the session also logs no statement, not even one that fails (these are a
# superuser's to set): not even the verifier reaches its log.
db_secret_sql() { # <sql>
  { if [ "$DATABASE" = bundled ]; then
      printf '%s\n' "SET log_statement = 'none';" "SET log_min_duration_statement = -1;" \
        "SET log_min_duration_sample = -1;" "SET log_transaction_sample_rate = 0;" "SET log_min_error_statement = panic;"
    fi
    printf '%s' "$1"; } | db_admin -q -f -
}

# Role <role>, with <password>, and its database <database>, made where
# missing. The database (UTF8, C locale, as Synapse needs) belongs to the
# role, and no other role may connect to it. A role or database that is
# there is left as it is (doctor checks them), but for a role that is to be
# given its password (<why>, said: see db_app_ensure), so that the part can
# log in. If that fails, the next run tries again (the record of what the
# role was given, db_pw_record, does not have it). An administrator that is
# no superuser is made a member of the role first (GRANT, which the role's
# maker may give itself): PostgreSQL lets it make a database for the role,
# and act on it, only so.
db_owned_make() { # <role> <database> <password> <what it is for> [<why it is given its password>]
  local role="$1" db="$2" sql="" made="" v
  db_have
  # (One that is there is this server's: db_marks_check.)
  db_marks_check "$role"
  if ! db_has "r $role"; then
    [ -n "$3" ] || die "there is no password for the database role $role of $4 in $SECRETS_DIR"
    v="$(scram_verifiers "$3")" || die "could not work out the verifier of the password for the database role $role"
    sql+="CREATE ROLE $(sql_ident "$role") LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD $(sql_str "$v");"$'\n'
    sql+="COMMENT ON ROLE $(sql_ident "$role") IS $(sql_str "$(db_mark)");"$'\n'
    made="role"
  elif [ -n "${5:-}" ]; then
    info "giving the database role $role of $4 its password from the secrets folder ($5)"
    if ! v="$(scram_verifiers "$3")" || ! db_secret_sql "ALTER ROLE $(sql_ident "$role") PASSWORD $(sql_str "$v");"$'\n' >/dev/null; then
      die "could not give the database role $role its password (see the message above); the next 'eigenmatrix up' tries again"
    fi
  fi
  if ! db_has super && ! db_has "m $role"; then
    # (PostgreSQL 16 on: with its privileges and SET, whatever the role's
    # maker was given by itself, createrole_self_grant.)
    local opt=""; [ "$(sed -n 's/^v //p' <<<"$DB_HAVE")" -lt 160000 ] || opt=" WITH INHERIT TRUE, SET TRUE"
    sql+="GRANT $(sql_ident "$role") TO CURRENT_USER$opt;"$'\n'
  fi
  if ! db_has "d $db"; then
    sql+="$(create_db_sql "$db" "$role")"$'\n'
    sql+="REVOKE ALL ON DATABASE $(sql_ident "$db") FROM PUBLIC;"$'\n'
    sql+="COMMENT ON DATABASE $(sql_ident "$db") IS $(sql_str "$(db_mark)");"$'\n'
    made="${made:+$made and }database"
  fi
  # (An administrator that is no superuser keeps ADMIN on a role it made,
  # on PostgreSQL 16 and later, and is a member of it, which it needs to
  # make, replace and drop the role's database: recorded as allowed, so
  # that it may stay so once DB_ADMIN_USER is emptied.)
  if [ "$DATABASE" != bundled ] && ! db_has super && { db_has "m $role" || db_has "h $role"; } && ! db_known_holder "$role" "$(hex_encode "$DB_ADMIN_USER")"; then
    db_known_holder_add "$role" "$DB_ADMIN_USER"
  fi
  [ -n "$sql" ] || return 0
  [ -z "$made" ] || info "creating the $made $db for $4"
  db_secret_sql "$sql" >/dev/null || die "could not create the ${made:-membership of the role} $db for $4 (see the message above)"
  DB_HAVE="$DB_HAVE"$'\n'"r $role"$'\n'"d $db"$'\n'"m $role"$'\n'"k $db"
  if ! db_has super; then DB_HAVE+=$'\n'"h $role"; fi
  local mark_hex; mark_hex="$(hex_encode "$(db_mark)")"
  case "$made" in *role*) DB_HAVE+=$'\n'"c r $role"$'\t'"$mark_hex"; [ "$DATABASE" = bundled ] || db_known_put add r "$role" ;; esac
  # (An administrator that is no superuser keeps ADMIN on a role it made,
  # on PostgreSQL 16 and later, and is a member of it, which it needs to
  # make, replace and drop the role's database: recorded as allowed, so
  # that it may stay so once DB_ADMIN_USER is emptied.)
  if [ "$DATABASE" != bundled ] && ! db_has super && ! db_known_holder "$role" "$(hex_encode "$DB_ADMIN_USER")"; then db_known_holder_add "$role" "$DB_ADMIN_USER"; fi
  case "$made" in *database*) DB_HAVE+=$'\n'"c d $db"$'\t'"$mark_hex"; [ "$DATABASE" = bundled ] || db_known_put add d "$db" ;; esac
}

# The database of <part> and its role, made where missing (by the
# administrator: on the bundled server, or DB_ADMIN_USER), or, on an
# external server without one, checked (db_roles_check). <set>: the role is
# given the password in the secrets folder even if it is there (restore).
db_app_ensure() { # synapse | mas | bridge <name> [set]
  local p=("$1") db what pwf new=""
  [ "$1" != bridge ] || p+=("$2")
  db="$(part_db "${p[@]}")"; what="$(part_what "${p[@]}")"
  [ "$1" != bridge ] || bridge_db_password_add "$2"
  if [ "$1" = mas ] && [ ! -f "$(secret_file MAS_DB_PASSWORD)" ]; then
    add_secret MAS_DB_PASSWORD "$(rand)"; MAS_DB_PASSWORD="$(<"$(secret_file MAS_DB_PASSWORD)")"
  fi
  if [ "$1" = maubot ] && [ ! -f "$(secret_file MAUBOT_DB_PASSWORD)" ]; then
    add_secret MAUBOT_DB_PASSWORD "$(rand)"; MAUBOT_DB_PASSWORD="$(<"$(secret_file MAUBOT_DB_PASSWORD)")"
  fi
  if [ "$DATABASE" = external ] && [ -z "$DB_ADMIN_USER" ]; then
    db_roles_check "${p[@]}"
    return 0
  fi
  # The role gets its password from the secrets folder when the record of
  # what it was given says another (a new file, one set with 'secrets set',
  # one a run that stopped half way wrote but never gave the role), when it
  # does not log in with it (DB_LOGIN_BAD), and on restore.
  local pw; pw="$(db_password_of "${p[@]}")"
  if [ "${*: -1}" = set ]; then new="it came with the backup"
  elif grep -qxF -- "$db" <<<"$DB_LOGIN_BAD"; then new="the role does not log in with it"
  elif ! db_pw_applied "$db" "$pw"; then new="the role was not given it yet"; fi
  db_owned_make "$db" "$db" "$pw" "$what" "$new"
  db_pw_applied "$db" "$pw" || db_pw_record "$db" "$pw"
  [ "$DATABASE" = bundled ] || db_owned_check "${p[@]}"
}

# The record of the password each role was given last (db_owned_make): a
# line each, "<digest> <role>", the digest made with DIGEST_KEY from the
# role and the password (no password, and nothing that tells one), in the
# secrets folder. A file whose password the record does not have is given
# to the role at the next 'up' (db_app_ensure), so a run that stopped
# between writing the file and setting the role mends itself.
db_applied_file() { echo "$SECRETS_DIR/db_passwords_applied"; }
db_pw_digest() { printf '%s\n%s\n%s\n' "$DIGEST_KEY" "$1" "$2" | sha256sum | cut -c1-64; } # <role> <password>
db_pw_applied() { # <role> <password>
  local f; f="$(db_applied_file)"
  [ -f "$f" ] && grep -qxF -- "$(db_pw_digest "$1" "$2") $1" "$f"
}
db_pw_record() { # <role> <password>
  local f d; f="$(db_applied_file)"; d="$(db_pw_digest "$1" "$2")"
  { [ ! -f "$f" ] || R="$1" awk 'BEGIN { r = ENVIRON["R"] } { l = $0; sub(/^[^ ]* /, "", l); if (l != r) print }' "$f"
    echo "$d $1"; } | write_file "$f"
  DB_RECORDED=1
}
DB_RECORDED=0

# The parts' roles that are there but do not log in with their password from
# the secrets folder ("password authentication failed"), a line each: over
# the stack's network to the bundled server (where the container's own
# socket asks no password), as the parts do; or from a container of
# eigenmatrix's own to an external one. One container for them all.
DB_LOGIN_BAD=""
db_logins_failing() {
  local parts part p r roles=() args=() lines="" out i=0
  mapfile -t parts < <(db_parts)
  db_have
  for part in "${parts[@]}"; do
    read -r -a p <<<"$part"
    r="$(role_of "${p[@]}")"
    db_has "r $r" && [ -n "$(db_password_of "${p[@]}")" ] || continue
    roles+=("$r"); args+=("$r" "$(pg_dbname "$r")")
    lines+="$(pgpass_line "$r" "$(db_password_of "${p[@]}")")"$'\n'
  done
  [ ${#roles[@]} -gt 0 ] || return 0
  local script='i=0; while [ $# -gt 0 ]; do
      if m="$(psql -U "$1" -d "$2" -w -tAc "SELECT 1" 2>&1)"; then echo "$i|ok"; else echo "$i|fail|$m" | tr "\n" " "; echo; fi
      i=$((i + 1)); shift 2
    done'
  if [ "$DATABASE" = bundled ]; then
    local f; f="$(mktemp "$SECRETS_DIR/.eigenmatrix-new.XXXXXX")" || die "cannot write in $SECRETS_DIR"
    printf '%s' "$lines" > "$f"
    if [ "$(id -u)" = 0 ]; then chown "$RUN_UID:$RUN_GID" "$f"; fi
    out="$(oneoff "$POSTGRES_IMAGE" --network "${COMPOSE_PROJECT}_default" --user "$RUN_UID:$RUN_GID" \
      -e PGPASSFILE=/run/secrets/pgpass -e PGCONNECT_TIMEOUT=10 -e PGHOST=postgres -e PGSSLMODE=disable \
      -v "$f:/run/secrets/pgpass:ro" --entrypoint sh -- -c "$script" sh "${args[@]}" 2>&1)" || true
    rm -f "$f"
  else
    out="$(db_external_run "$lines" --sh "$script" "${args[@]}" 2>&1)" || true
  fi
  for r in "${roles[@]}"; do
    ! grep -q "^$i|fail|.*password authentication failed" <<<"$out" || echo "$r"
    i=$((i + 1))
  done
}

# On an external server, as the administrator: the part's database belongs
# to its role and has the locale Synapse needs (one it made has; one that
# was there already may not).
db_owned_check() { # synapse | mas | bridge <name>
  local db l owner_h loc_h owner loc
  db="$(part_db "$@")"
  # (From what db_have read: no container of its own. A database this run
  # made is as it must be.)
  while IFS=$'\t' read -r l owner_h loc_h; do
    [ "$l" = "o $db" ] || continue
    owner="$(hex_to_esc "$owner_h")"
    loc="$(hex_to_esc "$loc_h")"
    [ "$owner_h" = "$(hex_encode "$db")" ] || die "the database $db of $(part_what "$@") on $DB_HOST belongs to $owner, not to its role $db: eigenmatrix makes it so only for a database it makes. Give it to the role ($(db_admin_fix "ALTER DATABASE $(sql_ident "$db") OWNER TO $(sql_ident "$db")"), with what is in it, or drop it, then run 'eigenmatrix up' again"
    [ "$loc_h" = "$(hex_encode "C|C|UTF8")" ] || die "the database $db on $DB_HOST has locale/encoding '$loc' but $(part_what "$@") needs C|C|UTF8. Make it again like this, then run 'eigenmatrix up' again:
  DROP DATABASE $(sql_ident "$db"); $(create_db_sql "$db" "$db")"
    return 0
  done < <(grep '^o ' <<<"$DB_HAVE")
  return 0
}
db_admin_fix() { echo "as $DB_ADMIN_USER: $1;"; } # <sql>

# On an external server without an administrator: each of <part>'s roles (or
# every part's) logs in to its database with its password from the secrets
# folder, owns it, may do nothing else, the database has the locale Synapse
# needs and no other role may connect to it. Stops eigenmatrix naming what
# is missing, and how to make it ('eigenmatrix db sql'). One container for
# them all. DB_ROLES_OUT: what each role saw, a line each: "<n>|ok|<owner
# t/f>|<hex collate|ctype|encoding>|<PUBLIC may connect>|<powers>|<both carry
# this server's marker t/f>|<hex other roles that may act as it (members,
# ADMIN; not the administrator, not superusers)>|<hex roles it is a member
# of>|<TLS version and cipher>", or "<n>|fail|<the server's words>"
# (doctor reads them).
DB_ROLES_OUT=""
db_roles_query() {
  echo "SELECT d.datdba = r.oid,
    encode(convert_to(d.datcollate || '|' || d.datctype || '|' || pg_encoding_to_char(d.encoding), 'UTF8'), 'hex'),
    has_database_privilege('public', d.oid, 'CONNECT'), r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls,
    shobj_description(r.oid, 'pg_authid') IS NOT DISTINCT FROM $(sql_str "$(db_mark)") AND shobj_description(d.oid, 'pg_database') IS NOT DISTINCT FROM $(sql_str "$(db_mark)"),
    coalesce((SELECT string_agg(DISTINCT encode(convert_to(x.rolname::text, 'UTF8'), 'hex'), ' ') FROM pg_auth_members a JOIN pg_roles x ON x.oid = a.member
      WHERE a.roleid = r.oid AND NOT x.rolsuper AND x.rolname <> $(sql_str "$DB_ADMIN_USER")), ''),
    coalesce((SELECT string_agg(DISTINCT encode(convert_to(g.rolname::text, 'UTF8'), 'hex'), ' ') FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid WHERE a.member = r.oid), ''),
    coalesce((SELECT s.version || ' ' || s.cipher FROM pg_stat_ssl s WHERE s.pid = pg_backend_pid() AND s.ssl), '')
  FROM pg_database d, pg_roles r WHERE d.datname = current_database() AND r.rolname = current_user"
}
db_roles_read() { # <part>... (as db_parts prints them): sets DB_ROLES_OUT
  local part p r lines="" args=()
  for part in "$@"; do
    read -r -a p <<<"$part"
    r="$(role_of "${p[@]}")"
    lines+="$(pgpass_line "$r" "$(db_password_of "${p[@]}")")"$'\n'
    args+=("$r" "$(pg_dbname "$r")")
  done
  # (A line each: "<number>|ok|<the query's row>" or "<number>|fail|<why>".)
  DB_ROLES_OUT="$(db_external_run "$lines" --sh 'q="$1"; shift; i=0
    while [ $# -gt 0 ]; do
      if m="$(psql -U "$1" -d "$2" -w -v ON_ERROR_STOP=1 -tA -F "|" -c "$q" 2>&1)"; then echo "$i|ok|$m"
      else echo "$i|fail|$(printf "%s\n" "$m" | grep -v -e "^[[:space:]]*\$" -e "^password retrieved" | tail -n 1 | sed -e "s/^psql: //" -e "s/^error: //")"; fi
      i=$((i + 1)); shift 2
    done' "$(db_roles_query)" "${args[@]}" 2>&1)" || true
  DB_ROLES_OUT="${DB_ROLES_OUT//$'\r'/}"
}
# What is wrong with part number <n> of the last db_roles_read, if anything
# (a line, "" if nothing).
db_role_trouble() { # <n> <role> [any: whether or not this install took it as its own]
  local row f0 f1 f2 f3 f4 f5 f6 f7
  row="$(grep -m1 "^$1|" <<<"$DB_ROLES_OUT" || true)"
  case "$row" in
    "$1|ok|"*) ;;
    "$1|fail|"*) echo "logging in to its database, with its password from the secrets folder, failed: ${row#"$1|fail|"}"; return 0 ;;
    *) echo "it could not be tried: $(db_error "$DB_ROLES_OUT")"; return 0 ;;
  esac
  IFS='|' read -r f0 f1 f2 f3 f4 f5 f6 f7 <<<"${row#"$1|ok|"}"
  [ "$f0" = t ] || { echo "its database belongs to another role"; return 0; }
  [ "$f1" = "$(hex_encode "C|C|UTF8")" ] || { echo "its database has locale/encoding '$(hex_to_esc "$f1")', not C|C|UTF8"; return 0; }
  [ "$f2" = f ] || { echo "every role may connect to its database (REVOKE ALL ON DATABASE $(sql_ident "$2") FROM PUBLIC)"; return 0; }
  [ "$f3" = f ] || { echo "it is a superuser or may make databases, roles or replicate (ALTER ROLE $(sql_ident "$2") NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS)"; return 0; }
  [ "$f4" = t ] || { echo "it or its database does not carry this server's marker, so eigenmatrix does not take them for this server's (COMMENT ON ROLE $(sql_ident "$2") IS $(sql_str "$(db_mark)"); COMMENT ON DATABASE $(sql_ident "$2") IS $(sql_str "$(db_mark)"); there, once you know they are)"; return 0; }
  # (Not for 'db adopt', which takes them as this server's.)
  [ "${3:-}" = any ] || { db_known r "$2" && db_known d "$2"; } \
    || { echo "eigenmatrix has not taken it and its database as this server's yet (a marker is only a comment, which another role may copy): once you know they are the ones made with what 'eigenmatrix db sql' printed, run 'eigenmatrix db adopt'"; return 0; }
  local others; others="$([ "${3:-}" = any ] || db_holders_foreign_hex "$2" "$f5")"
  [ -z "$others" ] || { echo "$(db_hex_list_disp "$others") may act as it (a member of it, or holding ADMIN on it), which no role but $([ -n "$DB_ADMIN_USER" ] && echo "the administrator $DB_ADMIN_USER" || echo "a superuser") may: as a superuser there, REVOKE $(sql_ident "$2") FROM <each> (GRANTED BY the role that granted it; on PostgreSQL 16 and later the role that made it keeps ADMIN on it until a superuser revokes that)"; return 0; }
  [ -z "$f6" ] || { echo "it is a member of $(db_hex_list_disp "$f6"), with what those may do (REVOKE <each> FROM $(sql_ident "$2"))"; return 0; }
}
# Whether part number <n> of the last db_roles_read could not reach the
# server at all (no connection, TLS refused, the server's own rules), rather
# than finding its role or database wrong: prints the server's words.
db_role_unreachable() { # <n>
  local row
  row="$(grep -m1 "^$1|" <<<"$DB_ROLES_OUT" || true)"
  case "$row" in
    "$1|ok|"*) return 1 ;;
    "$1|fail|"*) row="${row#"$1|fail|"}" ;;
    *) row="$(db_error "$DB_ROLES_OUT")" ;;
  esac
  case "$row" in *"password authentication failed"*|*"does not exist"*|*"permission denied for database"*) return 1 ;; esac
  printf '%s\n' "$row"
}
DB_ROLES_CHECKED=""
db_roles_check() { # [<part>]: every part's (db_parts), or one's
  local parts=() part p r i=0 t why=""
  if [ $# -gt 0 ]; then parts=("$*"); else mapfile -t parts < <(db_parts); fi
  # (Once a run for the same parts: check_external_db and up.)
  [ "$DB_ROLES_CHECKED" != "${parts[*]}" ] || return 0
  db_roles_read "${parts[@]}"
  for part in "${parts[@]}"; do
    read -r -a p <<<"$part"
    r="$(role_of "${p[@]}")"
    # (A server that cannot be reached says nothing of the roles.)
    ! t="$(db_role_unreachable "$i")" || die "cannot connect to the database server $DB_HOST:$DB_PORT (DB_SSLMODE=$DB_SSLMODE): $t"
    t="$(db_role_trouble "$i" "$r")"; i=$((i + 1))
    [ -z "$t" ] || why+=$'\n'"  $r, the role of $(part_what "${p[@]}"): $t"
  done
  [ -z "$why" ] || die "the database server $DB_HOST:$DB_PORT has not got the roles and databases this server needs, as eigenmatrix made them for this server (DB_ADMIN_USER is empty, so they are yours to make):$why
Run what 'eigenmatrix db sql --with-verifiers' prints there (with the markers, COMMENT ON ROLE and ON DATABASE, that tell eigenmatrix they are this server's), as a role that may make roles and databases (or, for a role whose password you chose, keep it here: 'eigenmatrix secrets set SYNAPSE_DB_PASSWORD', MAS_DB_PASSWORD, BRIDGE_<NAME>_DB_PASSWORD), then 'eigenmatrix up' again (docs/database.md#without-an-administrator)"
  DB_ROLES_CHECKED="${parts[*]}"
}

# Every part's role and database, before anything that uses them starts (the
# homeserver's first of all: no server makes one itself). On the bundled
# server also, once: its administrator's password removed, and the server's
# own databases closed to the roles.
db_apps_ensure() {
  postgres_needed || return 0
  local part p
  if [ "$DATABASE" = bundled ]; then
    db_have
    if db_has admin-password || db_has public-connect; then
      db_admin -q -c "ALTER ROLE CURRENT_USER PASSWORD NULL" -c "REVOKE CONNECT ON DATABASE postgres, template1 FROM PUBLIC" >/dev/null \
        || die "could not remove the password of the database server's administrator"
      DB_HAVE="$(grep -vx -e admin-password -e public-connect <<<"$DB_HAVE" || true)"
    fi
  elif [ -z "$DB_ADMIN_USER" ]; then
    db_roles_check
    return 0
  fi
  # (Before any part's is changed: each that is there is this server's.)
  db_marks_check
  DB_LOGIN_BAD="$(db_logins_failing)"
  # (A list first: what runs for each part reads standard input.)
  local parts; mapfile -t parts < <(db_parts)
  for part in "${parts[@]}"; do
    read -r -a p <<<"$part"
    db_app_ensure "${p[@]}"
  done
  DB_LOGIN_BAD=""
  # (Kept encrypted: the record in the store too.)
  [ "$DB_RECORDED" = 0 ] || store_seal
}

# What 'eigenmatrix db sql' prints: the statements that make every part's
# role and database on an external server, for a role there that may make
# roles and databases. With <verifiers>, also the line that gives each role
# its password, from the secrets folder, as its verifier (never the
# password itself).
db_sql_print() { # [verifiers]
  local part p missing=""
  echo "-- The roles and databases of the Matrix server $MATRIX_SERVER_NAME on $DB_HOST:$DB_PORT (DB_NAME=$DB_NAME)."
  echo "-- Run as a role that may make roles and databases there (CREATEROLE and CREATEDB, or a"
  echo "-- superuser), stopping at the first error: psql -v ON_ERROR_STOP=1 -f <this file>; leave out"
  echo "-- the lines of a part whose role is there already. Then 'eigenmatrix db adopt' (once), which"
  echo "-- checks them and takes them as this server's (on PostgreSQL 16 and later naming your role,"
  echo "-- which keeps ADMIN on the roles it made), and 'eigenmatrix up' (docs/database.md). The GRANT"
  echo "-- lets your role make a database that belongs to another, and is revoked at the end."
  local parts; mapfile -t parts < <(db_parts)
  for part in "${parts[@]}"; do
    read -r -a p <<<"$part"
    echo
    echo "-- $(part_what "${p[@]}")"
    db_part_sql "${1:-}" "${p[@]}"
    [ "${1:-}" != verifiers ] || [ -n "$(db_password_of "${p[@]}")" ] || missing=1
  done
  [ -z "$missing" ] || echo $'\n'"-- Some roles have no password yet: run 'eigenmatrix up' (it makes them, then stops at its check), then this again."
  return 0
}
# The statements for one part.
db_part_sql() { # <verifiers or ""> synapse | mas | bridge <name>
  local how="$1" r pw v="" q; shift
  r="$(role_of "$@")"; q="$(sql_ident "$r")"
  if [ "$how" = verifiers ]; then
    pw="$(db_password_of "$@")"
    [ -z "$pw" ] || v="$(scram_verifiers "$pw")" || die "could not work out the verifier of the password of $r"
  fi
  # (The role in one transaction: one that is there already, which someone
  # else made, gets nothing of this, not its password nor its marker.)
  echo "BEGIN;"
  echo "CREATE ROLE $q LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;"
  echo "COMMENT ON ROLE $q IS $(sql_str "$(db_mark)");"
  if [ -n "$v" ]; then echo "ALTER ROLE $q PASSWORD $(sql_str "$v");"
  elif [ "$how" = verifiers ]; then echo "-- (no password for it yet: 'eigenmatrix up' makes it in $(part_password_file "$@"))"
  else echo "-- its password: 'eigenmatrix db sql --with-verifiers' prints the line that sets it"; fi
  echo "GRANT $q TO CURRENT_USER;"
  echo "COMMIT;"
  create_db_sql "$r" "$r"
  echo "REVOKE ALL ON DATABASE $q FROM PUBLIC;"
  echo "COMMENT ON DATABASE $q IS $(sql_str "$(db_mark)");"
  echo "REVOKE $q FROM CURRENT_USER;"
}
# eigenmatrix db sql [--with-verifiers]: only reads (and, for the
# verifiers, works them out in a container of the homeserver's image).
# eigenmatrix db adopt [--yes]: db_adopt.
DB_USAGE="usage: eigenmatrix db sql [--with-verifiers] | eigenmatrix db adopt [--yes]"
cmd_db() {
  local sub="${1:-}" how=""; [ $# -eq 0 ] || shift
  case "$sub" in
    sql|adopt) ;;
    -h|--help|help) echo "$DB_USAGE"; return 0 ;;
    *) die "$DB_USAGE" ;;
  esac
  [ "$DATABASE" = external ] || die "the bundled database server's roles and databases are eigenmatrix's own ('eigenmatrix up' makes them); 'db $sub' is for DATABASE=external (docs/database.md)"
  postgres_needed || die "no active service requires PostgreSQL on HOMESERVER=$HOMESERVER"
  if [ "$sub" = adopt ]; then
    case "$*" in "") db_adopt 0 ;; --yes) db_adopt 1 ;; *) die "$DB_USAGE" ;; esac
    return 0
  fi
  case "$*" in "") ;; --with-verifiers) how=verifiers ;; *) die "$DB_USAGE" ;; esac
  if [ "$how" = verifiers ]; then
    read_only_secrets
    ! store_locked || die "the secrets are kept encrypted and are not open, so their passwords cannot be read: 'eigenmatrix secrets unlock' first"
    [ -d "$SECRETS_DIR" ] || die "there is no secrets folder yet ($SECRETS_DIR): 'eigenmatrix up' makes the passwords (and then stops at its check of the roles), then run this again"
    SYNAPSE_IMAGE="$(resolve_image synapse matrixdotorg/synapse latest "$SET_SYNAPSE_IMAGE" "$SET_SYNAPSE_VERSION")"
  fi
  db_sql_print "$how"
}
# eigenmatrix db adopt: the roles and databases of this server's names
# (each part's) on the external server that this install has not taken as
# its own (db_ours: unmarked, or marked but not in its record) are listed,
# with their owner, powers, the other roles that may act as them,
# privileges and size, and, once confirmed, marked (COMMENT ON ROLE, ON
# DATABASE) and recorded as this server's (db_known), so that 'up' uses
# them, giving each role its password from the secrets folder. Refused: one
# another eigenmatrix server marked; a role that may do more than log in
# (SUPERUSER, CREATEROLE, CREATEDB, REPLICATION, BYPASSRLS), that another
# role but the administrator and the superusers is a member of or holds
# ADMIN on, that is a member of another role, or that owns anything outside
# its database; a database that belongs to another role than its own.
# Nothing is marked or recorded then. Without an administrator: db_adopt_own.
db_adopt() { # <yes 0/1>
  [ -n "$DB_ADMIN_USER" ] || { db_adopt_own "$1"; return 0; }
  read_only_secrets
  ! store_locked || die "the secrets are kept encrypted and are not open: 'eigenmatrix secrets unlock' first"
  [ -n "$DB_ADMIN_PASSWORD" ] || die "DB_ADMIN_PASSWORD cannot be read"
  ensure_dir "$SECRETS_DIR"
  local names=() p n vals="" out k name a b c d e hself why="" list="" sql="" mark mark_hex rs=() ds=() hs=()
  while read -r -a p; do names+=("$(part_db "${p[@]}")"); done < <(db_parts)
  [ "$AUTH" = mas ] || [ -z "$MAS_HOST" ] || names+=("$MAS_DB")
  [ ${#names[@]} -gt 0 ] || die "no active service requires PostgreSQL on HOMESERVER=$HOMESERVER"
  for n in "${names[@]}"; do vals+="${vals:+, }($(sql_str "$n"))"; done
  mark="$(db_mark)"
  mark_hex="$(hex_encode "$mark")"
  # A line each, fields apart by \x1f, untrusted fields hex-encoded:
  # "r <role> <powers> <hex marker> <objects outside its database> <hex groups> <hex foreign holders> <non-super admin holds role t/f>"
  # "d <database> <hex owner> <hex marker> <size> <hex privileges> '' ''"
  out="$(db_admin -tA -F $'\x1f' -c "WITH n(name) AS (VALUES $vals)
    SELECT 'r', r.rolname, concat_ws(' ', CASE WHEN r.rolsuper THEN 'SUPERUSER' END, CASE WHEN r.rolcreaterole THEN 'CREATEROLE' END,
        CASE WHEN r.rolcreatedb THEN 'CREATEDB' END, CASE WHEN r.rolreplication THEN 'REPLICATION' END, CASE WHEN r.rolbypassrls THEN 'BYPASSRLS' END),
      encode(convert_to(coalesce(shobj_description(r.oid, 'pg_authid'), ''), 'UTF8'), 'hex'),
      (SELECT count(*) FROM pg_shdepend s WHERE s.refclassid = 'pg_authid'::regclass AND s.refobjid = r.oid AND s.deptype = 'o'
        AND s.dbid IS DISTINCT FROM (SELECT oid FROM pg_database WHERE datname = r.rolname)
        AND NOT (s.dbid = 0 AND s.classid = 'pg_database'::regclass AND s.objid IS NOT DISTINCT FROM (SELECT oid FROM pg_database WHERE datname = r.rolname)))::text,
      coalesce((SELECT string_agg(DISTINCT encode(convert_to(g.rolname::text, 'UTF8'), 'hex'), ' ') FROM pg_auth_members m JOIN pg_roles g ON g.oid = m.roleid WHERE m.member = r.oid), ''),
      coalesce((SELECT string_agg(DISTINCT encode(convert_to(x.rolname::text, 'UTF8'), 'hex'), ' ') FROM pg_auth_members m JOIN pg_roles x ON x.oid = m.member
        WHERE m.roleid = r.oid AND x.rolname <> current_user AND NOT x.rolsuper), ''),
      CASE WHEN EXISTS (SELECT 1 FROM pg_auth_members m JOIN pg_roles u ON u.oid = m.member
        WHERE m.roleid = r.oid AND u.rolname = current_user AND NOT u.rolsuper) THEN 't' ELSE 'f' END
    FROM pg_roles r JOIN n ON n.name = r.rolname
    UNION ALL
    SELECT 'd', d.datname, encode(convert_to(pg_get_userbyid(d.datdba)::text, 'UTF8'), 'hex'),
      encode(convert_to(coalesce(shobj_description(d.oid, 'pg_database'), ''), 'UTF8'), 'hex'),
      CASE WHEN has_database_privilege(d.oid, 'CONNECT') THEN pg_size_pretty(pg_database_size(d.oid)) ELSE $(sql_str "unknown (no CONNECT for $DB_ADMIN_USER)") END,
      encode(convert_to(coalesce(d.datacl::text, 'the default: every role may connect'), 'UTF8'), 'hex'), '', ''
    FROM pg_database d JOIN n ON n.name = d.datname" 2>&1)" \
    || die "cannot read the roles and databases on $DB_HOST:$DB_PORT as $DB_ADMIN_USER: $(db_error "$out")"
  out="${out//$'\r'/}"
  local a_disp b_disp d_disp e_hex e_disp
  while IFS=$'\x1f' read -r k name a b c d e hself; do
    [ -n "$k" ] || continue
    { [ "$b" = "$mark_hex" ] && db_known "$k" "$name"; } && continue
    b_disp="$(hex_to_esc "$b")"
    if [ "$k" = r ]; then
      e_hex="$(db_holders_foreign_hex "$name" "$e")"
      d_disp="$(db_hex_list_disp "$d")"
      e_disp="$(db_hex_list_disp "$e_hex")"
      list+=$'\n'"  role $name: may $([ -n "$a" ] && echo "$a" || echo "only log in")$([ -z "$d" ] || echo ", a member of $d_disp")$([ -z "$e_hex" ] || echo ", $e_disp may act as it"), $c object(s) of its own outside its database$([ "$b" != "$mark_hex" ] || echo ", carries this server's marker")"
      [ -z "$b" ] || [ "$b" = "$mark_hex" ] || { why+=$'\n'"  role $name: made by eigenmatrix for another server ('$b_disp')"; continue; }
      [ -z "$a" ] || why+=$'\n'"  role $name: it may do more than log in ($a)"
      [ -z "$d" ] || why+=$'\n'"  role $name: it is a member of $d_disp, with what those may do"
      [ -z "$e_hex" ] || why+=$'\n'"  role $name: $e_disp may act as it (a member of it, or holding ADMIN on it), which only the administrator $DB_ADMIN_USER may: as a superuser there, REVOKE $(sql_ident "$name") FROM <each> (GRANTED BY the role that granted it)"
      [ "$c" = 0 ] || why+=$'\n'"  role $name: it owns $c object(s) outside its database $name"
      [ "$b" = "$mark_hex" ] || sql+="COMMENT ON ROLE $(sql_ident "$name") IS $(sql_str "$mark");"$'\n'
      rs+=("$name")
      [ "$hself" != t ] || hs+=("${name}"$'\t'"$(db_esc "$DB_ADMIN_USER")")
    else
      a_disp="$(hex_to_esc "$a")"
      d_disp="$(hex_to_esc "$d")"
      list+=$'\n'"  database $name: owner $a_disp, size $c, privileges $d_disp$([ "$b" != "$mark_hex" ] || echo ", carries this server's marker")"
      [ -z "$b" ] || [ "$b" = "$mark_hex" ] || { why+=$'\n'"  database $name: made by eigenmatrix for another server ('$b_disp')"; continue; }
      [ "$a" = "$(hex_encode "$name")" ] || why+=$'\n'"  database $name: it belongs to $a_disp, not to its role $name"
      [ "$b" = "$mark_hex" ] || sql+="COMMENT ON DATABASE $(sql_ident "$name") IS $(sql_str "$mark");"$'\n'
      ds+=("$name")
    fi
  done <<<"$out"
  if [ -z "$list" ]; then
    info "every role and database of this server's names on $DB_HOST:$DB_PORT that is there is this server's already, or there are none: nothing to adopt"
    return 0
  fi
  echo "On $DB_HOST:$DB_PORT, of this server's names, eigenmatrix has not taken these as this server's ('$mark'):$list"
  [ -z "$why" ] || die "eigenmatrix does not adopt them, so nothing was marked:$why
A role of a part may do nothing but log in to its own database, which belongs to it, and no other role but the administrator may act as it (docs/database.md#names). Give this server another DB_NAME, or set them right there first"
  echo "Taken as this server's, they are its parts': the next 'eigenmatrix up' gives each role its password from the secrets folder, and the parts use them. Anything else that logs in as one of these roles can no longer."
  confirm "Type 'adopt' to take them as this server's:" adopt "$1"
  if [ -n "$sql" ]; then
    db_admin -q -c "BEGIN" -c "$sql" -c "COMMIT" >/dev/null || die "could not mark them (see the message above); nothing was marked. As a superuser there: $(tr '\n' ' ' <<<"$sql")"
  fi
  [ ${#rs[@]} -eq 0 ] || db_known_put add r "${rs[@]}"
  [ ${#ds[@]} -eq 0 ] || db_known_put add d "${ds[@]}"
  [ ${#hs[@]} -eq 0 ] || db_known_put add h "${hs[@]}"
  info "marked and recorded as the roles and databases of this server; 'eigenmatrix up' uses them"
}
# Without an administrator: each part's role and database, checked as
# db_roles_check checks them (as the role itself: it logs in with its
# password from the secrets folder, owns its database, may do nothing else,
# no other role but a superuser may act as it, both carry the marker), are
# listed and, once confirmed, recorded as this server's.
db_adopt_own() { # <yes 0/1>
  read_only_secrets
  ! store_locked || die "the secrets are kept encrypted and are not open: 'eigenmatrix secrets unlock' first"
  local parts=() part p r i=0 t why="" list="" rs=() hs=() row f5 o_hex o_disp h arr=()
  mapfile -t parts < <(db_parts)
  [ "$AUTH" = mas ] || [ -z "$MAS_HOST" ] || [ ! -f "$(part_password_file mas)" ] || parts+=(mas)
  db_roles_read "${parts[@]}"
  for part in "${parts[@]}"; do
    read -r -a p <<<"$part"
    r="$(role_of "${p[@]}")"
    t="$(db_role_trouble "$i" "$r" any)"; i=$((i + 1))
    if [ -n "$t" ]; then why+=$'\n'"  $r, the role of $(part_what "${p[@]}"): $t"; continue; fi
    # (The roles that may act as it: on PostgreSQL 16 and later the one that
    # made it keeps ADMIN on it. Named, for you to say they are yours.)
    row="$(grep -m1 "^$((i - 1))|ok|" <<<"$DB_ROLES_OUT")"
    IFS='|' read -r _ _ _ _ _ f5 _ _ <<<"${row#*|ok|}"
    o_hex="$(db_holders_foreign_hex "$r" "$f5")"
    if db_known r "$r" && db_known d "$r"; then
      if [ -n "$o_hex" ]; then
        why+=$'\n'"  $r, the role of $(part_what "${p[@]}"): already taken as this server's, and $(db_hex_list_disp "$o_hex") may act as it (not allowed when it was adopted): as a superuser there, REVOKE $(sql_ident "$r") FROM <each> (GRANTED BY the role that granted it)"
      fi
      continue
    fi
    o_disp="$(db_hex_list_disp "$o_hex")"
    list+=$'\n'"  role and database $r, of $(part_what "${p[@]}")$([ -z "$o_hex" ] || echo "; $o_disp may act as it (a member of it, or holding ADMIN on it): take it only if $o_disp is a role of yours")"; rs+=("$r")
    read -r -a arr <<<"$o_hex"
    for h in "${arr[@]}"; do [ -z "$h" ] || hs+=("${r}"$'\t'"$(hex_to_esc "$h")"); done
  done
  [ -z "$why" ] || die "eigenmatrix does not take them as this server's, so nothing was recorded:$why"
  if [ -z "$list" ]; then info "every part's role and database is this server's already: nothing to adopt"; return 0; fi
  echo "On $DB_HOST:$DB_PORT, these log in with their passwords from the secrets folder, carry this server's marker and are as they must be, but eigenmatrix has not taken them as this server's yet:$list"
  echo "Take them only if they are the ones made with what 'eigenmatrix db sql' printed: a marker is only a comment, which another role may copy."
  confirm "Type 'adopt' to take them as this server's:" adopt "$1"
  db_known_put add r "${rs[@]}"
  db_known_put add d "${rs[@]}"
  [ ${#hs[@]} -eq 0 ] || db_known_put add h "${hs[@]}"
  info "recorded as the roles and databases of this server; 'eigenmatrix up' uses them"
}

# Who may not make databases there, in a sentence.
db_nobody_creates() { if [ -n "$DB_ADMIN_USER" ]; then echo "$DB_ADMIN_USER may not make roles and databases"; else echo "eigenmatrix has no administrator (DB_ADMIN_USER) to make databases with"; fi; }
# doctor: the bundled server's roles, as db_app_ensure made them. Each part's
# role may do nothing but log in, owns its database, and is the only one that
# may connect to it; the administrator has no password; and the password each
# part has in the secrets folder logs in, over the stack's network as the
# part itself does.
doctor_database() { # adds to cmd_doctor's ok/bad counters
  [ -f "$COMPOSE_FILE" ] || return 0
  postgres_needed || return 0
  [ "$DATABASE" = bundled ] || { doctor_database_external; return 0; }
  local parts=() p b rows row role login extra owner public others fix net f out img
  ! hs_is_synapse || parts+=(synapse)
  [ "$AUTH" != mas ] || parts+=(mas)
  [ "$ENABLE_MAUBOT" != true ] || parts+=(maubot)
  for b in $BRIDGES; do ! bridge_uses_db "$b" || parts+=("bridge:$b"); done
  [ ${#parts[@]} -gt 0 ] || return 0
  echo
  CK_SECTION=database
  echo "The database server's roles (docs/database.md):"
  if [ -z "$(compose ps -q --status running postgres 2>/dev/null)" ]; then
    ck note db-running "the database server is not running ('eigenmatrix status' shows what runs), so its roles are not checked"
    return 0
  fi
  fix="docker compose -p $COMPOSE_PROJECT -f $COMPOSE_FILE exec postgres psql -U postgres -c"
  local values=""
  for p in "${parts[@]}"; do values+="${values:+, }($(sql_str "$(part_db ${p/:/ })"))"; done
  # One row per part: role, can log in, any power beyond that, the
  # database's owner, PUBLIC's CONNECT, the other roles that may connect.
  rows="$(db_admin -tA -F '|' -c "SELECT p.n, coalesce(r.rolcanlogin::text, 'missing'),
      coalesce((r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)::text, ''),
      coalesce(pg_get_userbyid(d.datdba)::text, 'missing'), coalesce(has_database_privilege('public', d.oid, 'CONNECT')::text, ''),
      coalesce((SELECT string_agg(o.rolname, ' ' ORDER BY o.rolname) FROM pg_roles o
        WHERE o.rolcanlogin AND NOT o.rolsuper AND o.rolname <> p.n AND has_database_privilege(o.oid, d.oid, 'CONNECT')), '')
    FROM (VALUES $values) AS p(n) LEFT JOIN pg_roles r ON r.rolname = p.n LEFT JOIN pg_database d ON d.datname = p.n
    UNION ALL SELECT '-admin', (rolpassword IS NULL)::text, '', '', '', '' FROM pg_authid WHERE rolname = current_user" 2>&1)" \
    || { ck FAIL db-roles-read "cannot read the roles of the database server: $(head -1 <<<"$rows")"; return 0; }
  while IFS='|' read -r role login extra owner public others; do
    role="${role%$'\r'}"; others="${others%$'\r'}"
    [ -n "$role" ] || continue
    if [ "$role" = -admin ]; then
      if [ "$login" = true ]; then ck ok db-admin-password "the administrator, postgres, has no password: only eigenmatrix uses it, through the container's socket"
      else ck FAIL db-admin-password "the administrator, postgres, has a password, so it can log in over the stack's network; 'eigenmatrix up' removes it"; fi
      continue
    fi
    if [ "$login" = missing ] || [ "$owner" = missing ]; then
      CK_SUBJECT="$role" ck FAIL db-role "the role or the database $role is missing; 'eigenmatrix up' makes it"; continue
    fi
    row=""
    [ "$login" = true ] || row+=" it cannot log in;"
    [ "$extra" = false ] || row+=" it is a superuser or may make databases, roles or replicate ($fix \"ALTER ROLE $role NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS\");"
    [ "$owner" = "$role" ] || row+=" its database belongs to $owner ($fix \"ALTER DATABASE $role OWNER TO $role\");"
    [ "$public" != true ] || row+=" every role may connect to its database ($fix \"REVOKE ALL ON DATABASE $role FROM PUBLIC\");"
    [ -z "$others" ] || row+=" other roles may connect to its database: $others ($fix \"REVOKE CONNECT ON DATABASE $role FROM ${others// /, }\");"
    if [ -z "$row" ]; then CK_SUBJECT="$role" ck ok db-role "$role logs in to its own database only, and may do nothing else on the server"
    else CK_SUBJECT="$role" ck FAIL db-role "role $role:${row%;}"; fi
  done <<<"$rows"
  doctor_db_connections
  # The passwords: as the parts log in, over the network.
  if store_locked || [ ! -d "$SECRETS_DIR" ]; then
    ck note db-passwords "the passwords are not tried: the secrets are not open"
    return 0
  fi
  load_secrets
  net="${COMPOSE_PROJECT}_default"
  f="$(mktemp "$SECRETS_DIR/.eigenmatrix-new.XXXXXX" 2>/dev/null)" || { ck note db-passwords "the passwords are not tried (run doctor as the user who runs eigenmatrix)"; return 0; }
  local roles=()
  for p in "${parts[@]}"; do
    roles+=("$(role_of ${p/:/ })")
    pgpass_line "${roles[-1]}" "$(db_password_of ${p/:/ })" >> "$f"
  done
  if [ "$(id -u)" = 0 ]; then chown "$RUN_UID:$RUN_GID" "$f"; fi
  # (In the server's own image, which is there: it runs.)
  img="$(docker inspect --format '{{.Config.Image}}' "$(compose ps -q postgres)" 2>/dev/null)" || img="$POSTGRES_IMAGE"
  out="$(oneoff "$img" --network "$net" --user "$RUN_UID:$RUN_GID" -e PGPASSFILE=/run/secrets/pgpass -e PGCONNECT_TIMEOUT=10 \
    -v "$f:/run/secrets/pgpass:ro" --entrypoint sh -- -c 'for r in "$@"; do
        if m="$(psql -h postgres -U "$r" -d "$r" -w -tAc "SELECT 1" 2>&1)"; then echo "ok $r"; else echo "fail $r $(echo "$m" | head -1)"; fi
      done' sh "${roles[@]}" 2>&1)" || true
  rm -f "$f"
  local i=0
  for p in "${parts[@]}"; do
    role="${roles[$i]}"; i=$((i+1))
    row="$(grep -m1 -E "^(ok|fail) $role( |\$)" <<<"$out" || true)"
    case "$row" in
      ok\ *) CK_SUBJECT="$role" ck ok db-password "the password of $role in the secrets folder logs in" ;;
      *) CK_SUBJECT="$role" ck FAIL db-password "the password of $role in the secrets folder does not log in: ${row#fail "$role" }" \
        "set it on the server again: $fix '\\password $role', and give it the password in $(part_password_file ${p/:/ })"
         ;;
    esac
  done
}


# doctor: an external server, as each part sees it. Each role logs in to its
# own database with its password from the secrets folder, owns it, may do
# nothing else, and the database has the locale Synapse needs (as
# db_roles_check checks them); the TLS the connections have; whether
# DB_SSLMODE checks the server's name; and the administrator, if any.
doctor_database_external() {
  postgres_needed || return 0
  local parts=() part p r i=0 t row tls="" n_ok=0
  mapfile -t parts < <(db_parts)
  [ ${#parts[@]} -gt 0 ] || return 0
  echo
  CK_SECTION=database
  echo "The database server $DB_HOST:$DB_PORT (DB_SSLMODE=$DB_SSLMODE; docs/database.md):"
  if store_locked || [ ! -d "$SECRETS_DIR" ]; then
    ck note db-passwords "the roles are not tried: the secrets are not open"
    return 0
  fi
  # (The administrator's password may be kept there: secret settings.)
  local SECRET_SETTINGS_CHECK=0
  load_secrets
  load_secret_settings
  db_roles_read "${parts[@]}"
  for part in "${parts[@]}"; do
    read -r -a p <<<"$part"
    r="$(role_of "${p[@]}")"
    t="$(db_role_trouble "$i" "$r")"
    if [ -z "$t" ]; then
      CK_SUBJECT="$r" ck ok db-role "$r logs in with its password from the secrets folder; it owns its database (C, UTF8), whose CONNECT is revoked from PUBLIC; it may not make roles or databases; both carry this server's marker"
      n_ok=$((n_ok + 1))
      [ -n "$tls" ] || { row="$(grep -m1 "^$i|ok|" <<<"$DB_ROLES_OUT")"; tls="${row##*|}"; [ -n "$tls" ] || tls=none; }
    elif [ -n "$DB_ADMIN_USER" ]; then
      CK_SUBJECT="$r" ck FAIL db-role "role $r: $t" "$(case "$t" in
        *"may act as it"*|*"is a member of"*) echo "revoke it on the database server as shown above" ;;
        *marker*) echo "if they are this server's: 'eigenmatrix db adopt'; otherwise give this server another DB_NAME" ;;
        *) echo "'eigenmatrix up' makes or mends what it can as $DB_ADMIN_USER (a missing password file: delete it and the next 'up' gives the role a new one)" ;;
      esac)"
    else
      CK_SUBJECT="$r" ck FAIL db-role "role $r: $t" "$(case "$t" in
        *"may act as it"*|*"is a member of"*) echo "revoke it on the database server as shown above" ;;
        *"not taken it"*) echo "once you know they are this server's: 'eigenmatrix db adopt'" ;;
        *) echo "run what 'eigenmatrix db sql --with-verifiers' prints for it on the database server" ;;
      esac)"
    fi
    i=$((i + 1))
  done
  # The TLS of eigenmatrix's own connection (pg_stat_ssl), which is the
  # parts' too: they are given the same DB_SSLMODE.
  case "$tls" in
    "") ;;
    none) if [ "$DB_SSLMODE" = disable ]; then
            ck hint db-tls "the connections to $DB_HOST are not encrypted (DB_SSLMODE=disable, for a server on a private network): the passwords and the data cross that network as they are" "DB_SSLMODE=verify-full encrypts them, with a certificate for $DB_HOST (docs/database.md#tls)"
          else ck FAIL db-tls "the connection to $DB_HOST is not encrypted, but DB_SSLMODE=$DB_SSLMODE"; fi ;;
    *) ck ok db-tls "the connections to $DB_HOST are encrypted ($tls; DB_SSLMODE=$DB_SSLMODE)" ;;
  esac
  case "$DB_SSLMODE" in require|verify-ca)
    email_host_private "$DB_HOST" \
      || ck hint db-tls-name "DB_SSLMODE=$DB_SSLMODE does not check that the certificate is $DB_HOST's$([ "$DB_SSLMODE" = verify-ca ] || echo ", nor who issued it"): whoever is in between could stand in for the server. DB_SSLMODE=verify-full checks both (docs/database.md#tls)" ;;
  esac
  # The authorities the connections trust.
  # (The sign-in service's client, sqlx, is not promised to check the name under verify-ca, and
  # adds DB_SSL_CA to the public authorities it trusts in any case.)
  [ "$DB_SSLMODE" != verify-ca ] || [ "$AUTH" != mas ] \
    || ck hint db-ssl-ca "with DB_SSLMODE=verify-ca the sign-in service is not promised to check that the certificate is for $DB_HOST, and it trusts the public authorities too$([ -z "$DB_SSL_CA" ] || echo ", DB_SSL_CA's added to them"): a certificate any of them issued, for any name, may do. DB_SSLMODE=verify-full checks the name (docs/database.md#tls)"
  if db_tls_verifies && [ -z "$DB_SSL_CA" ]; then
    ck hint db-ssl-ca "the connections trust any authority of the system's list$([ -z "$EXTRA_CA_FILE" ] || echo " and EXTRA_CA_FILE's"), the public ones included, for $DB_HOST's certificate: DB_SSL_CA names the server's own authority, which the homeserver, the bridges and eigenmatrix's own calls then trust alone$([ "$AUTH" != mas ] || echo " (the sign-in service adds it to the public authorities)") (docs/database.md#tls)"
  elif db_tls_verifies; then
    local now line t; now="$(date -u +%s)"
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      t="${line%% *}"; line="${line#* }"
      if [ "$t" -le "$now" ]; then CK_SUBJECT="${line#* | }" ck FAIL db-ssl-ca "DB_SSL_CA: ${line#* | } expired on ${line%% | *}: no connection to $DB_HOST verifies"
      elif [ "$t" -le $((now + 30 * 86400)) ]; then CK_SUBJECT="${line#* | }" ck hint db-ssl-ca "DB_SSL_CA: ${line#* | } expires on ${line%% | *}"
      else CK_SUBJECT="${line#* | }" ck ok db-ssl-ca "DB_SSL_CA: ${line#* | } (until ${line%% | *}), trusted alone by the homeserver, the bridges and eigenmatrix's own calls$([ "$AUTH" != mas ] || echo "; added to the public authorities by the sign-in service")"; fi
    done < <(extra_ca_list "$DB_SSL_CA")
  fi
  doctor_db_connections
  [ -n "$DB_ADMIN_USER" ] || return 0
  row="$(db_admin -tA -F '|' -c "SELECT rolsuper, rolcreaterole AND rolcreatedb FROM pg_roles WHERE rolname = current_user" 2>&1)" \
    || { ck FAIL db-admin "the administrator $DB_ADMIN_USER cannot log in: $(db_error "$row")" "set its password again: 'eigenmatrix secrets set DB_ADMIN_PASSWORD'"; return 0; }
  case "${row%$'\r'}" in
    t\|*) ck ok db-admin "the administrator $DB_ADMIN_USER logs in (a superuser), for eigenmatrix's own calls only" ;;
    f\|t) ck ok db-admin "the administrator $DB_ADMIN_USER logs in, and may make roles and databases, for eigenmatrix's own calls only" ;;
    *) ck FAIL db-admin "the administrator $DB_ADMIN_USER logs in, but may not make roles and databases (CREATEROLE and CREATEDB)" ;;
  esac
  [ "$n_ok" = "${#parts[@]}" ] \
    && ck note db-admin-needed "every role and database is there: the administrator is needed again only to set up a bridge, give a role a new password or restore a backup. To keep its password nowhere here, empty DB_ADMIN_USER in $CONFIG_FILE and remove DB_ADMIN_PASSWORD ('eigenmatrix secrets unset DB_ADMIN_PASSWORD', or its line); eigenmatrix then only checks the roles (docs/database.md#without-an-administrator)"
  return 0
}

# Read-only live PostgreSQL connection probe (bundled or external).
# NEVER modifies PostgreSQL; handles pg_stat_activity ACL restrictions cleanly.
PG_LIVE_MAX=""
PG_LIVE_ACTIVE=""
PG_LIVE_SOURCE="unavailable"
PG_LIVE_ERROR=""

pg_live_connections() {
  PG_LIVE_MAX=""; PG_LIVE_ACTIVE=""; PG_LIVE_SOURCE="unavailable"; PG_LIVE_ERROR=""
  [ "$CONFIG_LOADED" = 1 ] || return 1
  command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || return 1
  local out="" line="" mc="" ac="" err=""
  if [ "$DATABASE" = bundled ]; then
    local cid=""
    cid="$(compose ps -q --status running postgres 2>/dev/null | head -n 1 || true)"
    [ -n "$cid" ] || { PG_LIVE_ERROR="bundled PostgreSQL container is not running"; return 1; }
    out="$(compose exec -T postgres psql -U postgres -d postgres -tA -F '|' \
      -c "SELECT current_setting('max_connections')::int, (SELECT count(*) FROM pg_stat_activity);" 2>/dev/null | head -n 1 || true)"
    out="${out%$'\r'}"
    IFS='|' read -r mc ac <<<"$out"
    if [[ $mc =~ ^[1-9][0-9]{0,7}$ ]] && [[ $ac =~ ^(0|[1-9][0-9]{0,7})$ ]]; then
      PG_LIVE_MAX="$mc"; PG_LIVE_ACTIVE="$ac"; PG_LIVE_SOURCE="measured"
      return 0
    fi
    PG_LIVE_ERROR="could not query bundled PostgreSQL connections"
    return 1
  elif [ "$DATABASE" = external ]; then
    if store_locked || [ ! -d "$SECRETS_DIR" ]; then
      PG_LIVE_ERROR="secrets are locked"
      return 1
    fi
    local SECRET_SETTINGS_CHECK=0
    read_only_secrets
    local sdir role db pw pgpass
    sdir="$(db_secrets_dir)"
    if [ ! -d "$sdir" ] || [ ! -w "$sdir" ]; then
      PG_LIVE_ERROR="secrets directory is not writable for read-only probe"
      return 1
    fi
    local _lp=()
    read -r -a _lp < <(db_parts) || true
    role=""; db=""; pw=""
    if [ ${#_lp[@]} -gt 0 ]; then
      role="$(role_of "${_lp[@]}")"
      db="$(db_of "${_lp[@]}")"
      pw="$(db_password_of "${_lp[@]}")"
    fi
    if [ -z "$pw" ] && [ -n "$DB_ADMIN_USER" ]; then
      load_secret_settings
      if [ -n "$DB_ADMIN_PASSWORD" ]; then
        role="$DB_ADMIN_USER"; db="$DB_ADMIN_DATABASE"; pw="$DB_ADMIN_PASSWORD"
      fi
    fi
    [ -n "$pw" ] || { PG_LIVE_ERROR="database role password unavailable"; return 1; }
    pgpass="$(pgpass_line "$role" "$pw")"
    out="$(db_external_run "$pgpass" --sh '
      mc="$(psql -U "$1" -d "$2" -w -tAc "SHOW max_connections;" 2>/dev/null | tr -d "[:space:]")" || true
      printf "MAX=%s\n" "$mc"
      if ac="$(psql -U "$1" -d "$2" -w -tAc "SELECT count(*) FROM pg_stat_activity;" 2>&1)"; then
        printf "ACT=%s\n" "$(printf "%s" "$ac" | tr -d "[:space:]")"
      else
        printf "ERR=%s\n" "$(printf "%s" "$ac" | head -n 1)"
      fi
    ' "$role" "$(pg_dbname "$db")" 2>/dev/null || true)"
    while IFS= read -r line; do
      line="${line%$'\r'}"
      case "$line" in
        MAX=*) mc="${line#MAX=}" ;;
        ACT=*) ac="${line#ACT=}" ;;
        ERR=*) err="${line#ERR=}" ;;
      esac
    done <<<"$out"
    if [[ $mc =~ ^[1-9][0-9]{0,7}$ ]]; then
      PG_LIVE_MAX="$mc"
      if [[ $ac =~ ^(0|[1-9][0-9]{0,7})$ ]]; then
        PG_LIVE_ACTIVE="$ac"; PG_LIVE_SOURCE="measured"
      else
        PG_LIVE_SOURCE="permission-restricted"
        PG_LIVE_ERROR="$(printf '%s' "${err:-pg_stat_activity restricted}" | term_sanitize)"
      fi
      return 0
    fi
    PG_LIVE_ERROR="$(printf '%s' "${err:-could not connect to external PostgreSQL}" | term_sanitize)"
    return 1
  fi
  return 1
}

doctor_db_connections() {
  pg_connection_budget
  pg_live_connections || true
  if [ "$PG_LIVE_SOURCE" = measured ] && [[ $PG_LIVE_MAX =~ ^[1-9][0-9]{0,7}$ ]] && [[ $PG_LIVE_ACTIVE =~ ^(0|[1-9][0-9]{0,7})$ ]]; then
    if [ "$PG_BUDGET_TOTAL" -ge "$PG_LIVE_MAX" ]; then
      ck FAIL db-connections "projected PostgreSQL connections ($PG_BUDGET_TOTAL) meet or exceed max_connections ($PG_LIVE_MAX; active: $PG_LIVE_ACTIVE); raise max_connections or lower SYNAPSE_DB_CP_MAX"
    elif [ $(( PG_BUDGET_TOTAL * 100 )) -gt $(( PG_LIVE_MAX * 85 )) ] || [ $(( PG_LIVE_ACTIVE * 100 )) -gt $(( PG_LIVE_MAX * 80 )) ]; then
      ck hint db-connections "PostgreSQL connections are tight: active $PG_LIVE_ACTIVE / $PG_LIVE_MAX, projected max $PG_BUDGET_TOTAL (consider raising max_connections or lowering SYNAPSE_DB_CP_MAX)"
    else
      ck ok db-connections "PostgreSQL connections within capacity: active $PG_LIVE_ACTIVE / $PG_LIVE_MAX, projected max $PG_BUDGET_TOTAL"
    fi
  elif [ "$PG_LIVE_SOURCE" = permission-restricted ] && [[ $PG_LIVE_MAX =~ ^[1-9][0-9]{0,7}$ ]]; then
    if [ "$PG_BUDGET_TOTAL" -ge "$PG_LIVE_MAX" ]; then
      ck FAIL db-connections "projected PostgreSQL connections ($PG_BUDGET_TOTAL) meet or exceed max_connections ($PG_LIVE_MAX); active count restricted by pg_stat_activity permissions"
    elif [ $(( PG_BUDGET_TOTAL * 100 )) -gt $(( PG_LIVE_MAX * 85 )) ]; then
      ck hint db-connections "projected PostgreSQL connections ($PG_BUDGET_TOTAL) exceed 85% of max_connections ($PG_LIVE_MAX); active count restricted by pg_stat_activity permissions"
    else
      ck note db-connections "PostgreSQL max_connections is $PG_LIVE_MAX (projected max $PG_BUDGET_TOTAL); active connection count restricted by pg_stat_activity permissions"
    fi
  else
    local _pe="$PG_LIVE_ERROR"
    ck note db-connections "PostgreSQL connection capacity could not be read${_pe:+ ($_pe)}; projected max $PG_BUDGET_TOTAL"
  fi
}

# Before a server is set up: what 'up' will use on an external server is
# there and as it must be. With DB_ADMIN_USER: it logs in and may make roles
# and databases, and a homeserver's database already there has the locale
# Synapse needs and belongs to its role. Without: every part's role and
# database (db_roles_check). Either way a database that holds a homeserver's
# data, with no signing key here, stops it (signing_key_guard).
check_external_db() {
  [ "$DATABASE" = external ] || return 0
  postgres_needed || return 0
  info "checking the external database server $DB_HOST:$DB_PORT (DB_SSLMODE=$DB_SSLMODE)"
  local row
  if [ -n "$DB_ADMIN_USER" ]; then
    db_have
    db_has super || db_has maker \
      || die "$DB_ADMIN_USER may not make roles and databases on $DB_HOST: eigenmatrix makes a role and a database for each part of the server with it, which needs CREATEROLE and CREATEDB (or a superuser): ALTER ROLE $(sql_ident "$DB_ADMIN_USER") CREATEROLE CREATEDB; as a superuser there. Or leave DB_ADMIN_USER empty and make them yourself (docs/database.md#without-an-administrator)"
    # (First, when the database already carries this server's marker, has no
    # foreign holders, and the administrator can connect to it: a server whose
    # secrets folder is lost has lost db_names too, and the missing signing
    # key is what to say. Otherwise let db_marks_check report a foreign or
    # planted database cleanly.)
    if hs_is_synapse && db_has "d $DB_NAME" && db_marked d "$DB_NAME" && db_has "k $DB_NAME" && [ -z "$(db_role_others "$DB_NAME")" ]; then
      signing_key_db_check
    fi
    db_marks_check
    ! hs_is_synapse || signing_key_db_check
    if hs_is_synapse && db_has "d $DB_NAME"; then db_owned_check synapse; fi
  else
    db_roles_check
    ! hs_is_synapse || signing_key_db_check
  fi
}
# Without a signing key, a database Synapse has set up is a server's whose
# key is missing: no new key is made for it (signing_key_guard).
signing_key_db_check() {
  local row
  if [ ! -f "$SECRETS_DIR/signing.key" ] && { [ -z "$DB_ADMIN_USER" ] || db_has "d $DB_NAME"; }; then
    row="$(db_psql -tAc "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename = 'events'" 2>&1)" \
      || die "cannot read the database $DB_NAME on $DB_HOST: $(db_error "$row")"
    [ "${row//[!0-9]/}" = 0 ] || signing_key_lost "the database $DB_NAME on $DB_HOST holds a homeserver's data (to start a new server instead, give it an empty database)"
  fi
}

