# shellcheck shell=bash
# -------------------------------------------- what each service may do ----
#
# Every service runs with as little as its image lets it (docs/security.md,
# "What each container may do"), and keeps a bounded log. compose_bounds
# prints these lines for each:
#   security_opt no-new-privileges  no program it runs gains a privilege (a
#                set-user-ID file, file capabilities);
#   cap_drop ALL no Linux capability but those the table gives it;
#   read_only    its own file system cannot be written: it writes to its
#                folders (its mounts) and to the tmpfs the table gives it, in
#                memory and gone with the container, nowhere else;
#   logging      Docker's json-file log, a new file at LOG_MAX_SIZE, at most
#                LOG_MAX_FILES of them (the oldest is removed).
# Found by running each image so, not assumed: its start script and the
# service itself fail with "Read-only file system" or "Operation not
# permitted" where it needs more (the test suite checks every running
# container against this table: check_bounds in test/lib.sh). Columns:
#   service  the compose service; bridge stands for each bridge-<name>
#   caps     the capabilities it keeps (- for none):
#              bridge  the image's start script runs as root: it gives /data
#                      (the bridge's folder, RUN_UID's, 700) to UID:GID with
#                      chown -R (CHOWN; DAC_OVERRIDE to enter the folder and,
#                      where the config still names the image's old log file,
#                      to rewrite it with yq), then starts the bridge as
#                      UID:GID with su-exec (SETUID, SETGID). The bridge itself
#                      runs with none.
#              coturn  its image gives the relay's program the capability to
#                      listen on low ports (a file capability). The kernel
#                      runs such a program only while that capability is in
#                      the container's bounding set, so it is kept there;
#                      no-new-privileges keeps the program from getting it
#                      (it runs with none, and its ports are 1024 or above).
#   tmpfs    what it writes outside its mounts: path=size, comma-separated
#            (- for none). The homeserver's and the bridges' /tmp is a
#            folder on disk instead (scratch_dir), mounted with their folders.
#   owner    whose the tmpfs are: run (RUN_UID:RUN_GID, 700; the service
#            runs as that user) or any (1777: the image's own user, or root
#            and the bridge user both)
# Every service runs as RUN_UID:RUN_GID ('user:' in its block), except
# element (the image's own user, nginx, not root) and the bridges (root
# Every container runs directly as RUN_UID:RUN_GID (except element, which uses
# its image's built-in non-root nginx user) with no-new-privileges, cap_drop ALL,
# read_only: true, bounded tmpfs, and pids_limit.
SERVICE_BOUNDS='
postgres    -                              /var/run/postgresql=1m,/tmp=16m       run
synapse     -                              -                                     run
tuwunel     -                              -                                     run
continuwuity -                             -                                     run
element     -                              /tmp=16m,/etc/nginx/conf.d=1m         any
hydrogen    -                              /tmp=16m                              run
cinny       -                              /var/cache/nginx=16m,/run=1m          run
sable       -                              /config=1m,/data=1m                   run
schildichat -                              /var/cache/nginx=16m,/run=1m          run
fluffychat  -                              -                                     run
commet      -                              /var/cache/nginx=16m,/run=1m          run
wizardchat  -                              /var/cache/nginx=16m,/run=1m          run
wellknown   -                              /var/cache/nginx=16m,/run=1m          run
edge        -                              /var/cache/nginx=64m,/run=1m,/tmp=1m  run
traefik     -                              /tmp=16m                              run
rtc-proxy   -                              /var/cache/nginx=16m,/run=1m          run
coturn      NET_BIND_SERVICE               /var/lib/coturn=1m,/var/tmp=4m        run
livekit     -                              -                                     run
lk-jwt      -                              -                                     run
hookshot    -                              -                                     run
mas         -                              -                                     run
bridge      -                              -                                     run
bridge-irc  -                              -                                     run
bridge-steam -                             /app/logs=1m                          run
bridge-email -                             -                                     run
draupnir    -                              -                                     run
sygnal      -                              -                                     run
ntfy        -                              -                                     run
maubot      -                              -                                     run
baibot      -                              -                                     run
fetchery-bot -                             /tmp=64m                              run
music-bot   -                              /tmp=64m                              run
valkey      -                              /data=1m,/tmp=64m                     run
synapse-worker -                           -                                     run
'

service_pids_limit() { # <service>
  case "$1" in
    postgres|synapse|synapse-worker|tuwunel|continuwuity|livekit|traefik) echo 512 ;;
    *) echo 256 ;;
  esac
}

compose_bounds() { # <service>
  local row caps tmpfs owner item path size opts
  row="$(awk -v s="$1" '$1 == s { print $2, $3, $4 }' <<<"$SERVICE_BOUNDS")"
  [ -n "$row" ] || die "internal: no row for '$1' in SERVICE_BOUNDS"
  read -r caps tmpfs owner <<<"$row"
  cat <<EOF
    security_opt:
      - "no-new-privileges:true"
    cap_drop:
      - ALL
EOF
  if [ "$caps" != - ]; then
    echo "    cap_add:"
    tr , '\n' <<<"$caps" | sed 's/^/      - /'
  fi
  echo "    read_only: true"
  echo "    pids_limit: $(service_pids_limit "$1")"
  if [ "$tmpfs" != - ]; then
    local _tmpfs_items=()
    for item in ${tmpfs//,/ }; do
      path="${item%%=*}"; size="${item#*=}"
      if [ "$1" = valkey ] && [ "$VALKEY_PERSISTENCE" != none ] && [ "$path" = /data ]; then
        continue
      fi
      _tmpfs_items+=("$path=$size")
    done
    if [ "${#_tmpfs_items[@]}" -gt 0 ]; then
      opts="mode=1777"; [ "$owner" != run ] || opts="mode=0700,uid=$RUN_UID,gid=$RUN_GID"
      echo "    tmpfs:"
      for item in "${_tmpfs_items[@]}"; do
        path="${item%%=*}"; size="${item#*=}"
        echo "      - \"$path:rw,nosuid,nodev,size=$size,$opts\""
      done
    fi
  fi
  if [ "$1" = synapse ] && [ -n "$EFF_MAIN_MEM_LIMIT" ]; then
    echo "    mem_limit: $EFF_MAIN_MEM_LIMIT"
  elif [ "$1" = synapse-worker ]; then
    [ -z "$EFF_WORKER_MEM_LIMIT" ] || echo "    mem_limit: $EFF_WORKER_MEM_LIMIT"
    [ -z "$EFF_WORKER_CPUS" ] || echo "    cpus: $EFF_WORKER_CPUS"
  fi
  cat <<EOF
    logging:
      driver: json-file
      options:
        max-size: "$LOG_MAX_SIZE"
        max-file: "$LOG_MAX_FILES"
EOF
}

# The homeserver's and each bridge's /tmp: a folder on disk of its own,
# DATA_DIR/scratch/<service> (RUN_UID's, 700), not memory, as an upload
# or a converted video can be large. Synapse keeps an upload there until it
# has all of it, a bridge the media it converts. Nothing in it outlives the
# container that wrote it, and no container that uses it ever has it
# emptied under it:
#   scratch_layout   (render_compose) the folders of the services in
#                    compose.yaml (SCRATCH_KEEP) are there; any other one
#                    goes, unless its container still runs;
#   scratch_before_up  (right before the 'compose up' of up, update and
#                    rollback) each service that up is about to start gets
#                    an empty folder: one that is not running, and one that
#                    runs but is to be made again (its compose config hash
#                    differs), which is stopped first. One that runs and
#                    stays keeps its folder as it is, and so does one that a
#                    coordinated backup cut short has stopped (it is started
#                    as it was: backup_marker_recover);
#   scratch_prune    (after that 'compose up') the folders of the services
#                    that are gone, such as a bridge switched off in this run.
# "Runs" includes a container Docker is restarting. Only scratch/ itself may
# be a mount (docs/files.md); a folder in it that is a mount all the same is
# emptied in place, never renamed. It is not backed up and nothing looks
# inside it.
scratch_name() { if [ "$1" = music-bot ]; then echo musicbot; else echo "$1"; fi; }
scratch_dir() { echo "$DATA_DIR/scratch/$(scratch_name "$1")"; } # <service>
SCRATCH_KEEP=""
# The services whose container runs or is restarting, ' a b ' (with spaces
# around each).
scratch_running() {
  [ -f "$COMPOSE_FILE" ] || { echo " "; return 0; }
  echo " $(compose ps -a --format '{{.Service}} {{.State}}' 2>/dev/null | awk '$2 == "running" || $2 == "restarting" { print $1 }' | words) "
}
# The contents of <folder> removed, following no link: as its owner (the
# services' user, setpriv as svc_io) where that suffices, then as this user
# for what is left (something the service made another user's). A folder in
# it the service left without access for its owner (mode 000) is opened
# first, so that it does not stop eigenmatrix.
scratch_clear() { # <folder>
  [ -n "$SVC_OWNERS" ] || svc_prepare
  ( cd -P -- "$1" 2>/dev/null || exit 1
    ${SVC_AS[@]+"${SVC_AS[@]}"} find . -mindepth 1 -type d ! -perm -u=rwx -exec chmod u+rwx {} \; 2>/dev/null || true
    ${SVC_AS[@]+"${SVC_AS[@]}"} find . -mindepth 1 -delete 2>/dev/null || true
    [ -z "$(find . -mindepth 1 -print -quit 2>/dev/null)" ] || find . -mindepth 1 -delete )
}
# <path> (in DATA_DIR/scratch) gone, or, a mount, emptied in place: renamed
# away within DATA_DIR/scratch, which only root can change, then removed.
scratch_drop() { # <path> [keep]: keep: made again empty, as its service's
  local old="$DATA_DIR/scratch/.old-${1##*/}-$$"
  if [ -d "$1" ] && [ ! -L "$1" ] && { mountpoint -q -- "$1" 2>/dev/null || [ "$(stat -c %d -- "$1")" != "$(stat -c %d -- "$DATA_DIR/scratch")" ]; }; then
    scratch_clear "$1" || die "could not empty $1, a scratch folder (mounted there)"
    return 0
  fi
  if [ -d "$1" ] && [ ! -L "$1" ]; then
    mv -T -- "$1" "$old" && scratch_clear "$old" && rmdir -- "$old" || die "could not remove $1, a scratch folder"
  else
    rm -f -- "$1" || die "could not remove $1"
  fi
  [ "${2:-}" != keep ] || ensure_dir "$1"
}
scratch_layout() { # <service>...: the ones in compose.yaml
  local s p running keep_names=" "
  SCRATCH_KEEP="$*"
  ensure_dir "$DATA_DIR/scratch"
  running="$(scratch_running)"
  for s in $* $running; do keep_names+="$(scratch_name "$s") "; done
  for p in "$DATA_DIR"/scratch/* "$DATA_DIR"/scratch/.old-*; do
    [ -e "$p" ] || [ -L "$p" ] || continue
    case "$keep_names" in *" ${p##*/} "*) ;; *) scratch_drop "$p" ;; esac
  done
  for s in "$@"; do ensure_dir "$(scratch_dir "$s")"; done
}
scratch_before_up() {
  [ -n "$SCRATCH_KEEP" ] || return 0
  local s line state have want backup stop=() empty=()
  local -A st=() hash=()
  backup=" $(backup_marker_get stopped || true) "
  while read -r s state have; do
    if [ -n "$s" ]; then st[$s]="$state"; hash[$s]="$have"; fi
  done \
    < <(compose ps -a --format '{{.Service}} {{.State}} {{.Label "com.docker.compose.config-hash"}}' 2>/dev/null)
  while read -r s want; do
    case " $SCRATCH_KEEP " in *" $s "*) ;; *) continue ;; esac
    case "$backup" in *" $s "*) continue ;; esac
    case "${st[$s]-}" in
      running|restarting) [ "${hash[$s]-}" != "$want" ] || continue; stop+=("$s") ;;
    esac
    empty+=("$s")
  done < <(compose config --hash '*' 2>/dev/null)
  [ ${#stop[@]} = 0 ] || compose stop "${stop[@]}" >/dev/null 2>&1 || die "could not stop ${stop[*]}"
  for s in ${empty[@]+"${empty[@]}"}; do scratch_drop "$(scratch_dir "$s")" keep; done
}
scratch_prune() {
  [ -d "$DATA_DIR/scratch" ] && [ -n "$SCRATCH_KEEP" ] || return 0
  local p s running keep_names=" "
  running="$(scratch_running)"
  for s in $SCRATCH_KEEP $running; do keep_names+="$(scratch_name "$s") "; done
  for p in "$DATA_DIR"/scratch/*; do
    [ -e "$p" ] || [ -L "$p" ] || continue
    case "$keep_names" in *" ${p##*/} "*) continue ;; esac
    scratch_drop "$p"
  done
}

compose_clients() {
  local c d img cfg_hash hc_test commet_ver=""
  for c in $EXTRA_CLIENTS; do
    client_enabled "$c" || continue
    d="$DATA_DIR/clients/$c"
    img="${CLIENT_IMAGE[$c]}"
    case "$c" in
      hydrogen)
        cfg_hash="$(file_digest "$d/config.json")"
        hc_test='["CMD", "curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:8080/"]' ;;
      cinny)
        cfg_hash="$(files_digest "$d/config.json" "$d/default.conf")"
        hc_test='["CMD", "curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:8080/"]' ;;
      sable)
        cfg_hash="$(file_digest "$d/config.json")"
        hc_test='["CMD", "curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:8080/"]' ;;
      schildichat)
        cfg_hash="$(files_digest "$d/config.json" "$d/default.conf")"
        hc_test='["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/"]' ;;
      fluffychat)
        cfg_hash="$(file_digest "$d/config.json")"
        hc_test='["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/health"]' ;;
      commet)
        commet_ver="$(commet_current_version 2>/dev/null || true)"
        [ -n "$commet_ver" ] || commet_ver="$(commet_target_version)"
        cfg_hash="$(files_digest "$d/config.json" "$d/default.conf"):$commet_ver"
        hc_test='["CMD", "curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:8080/"]' ;;
      wizardchat)
        cfg_hash="$(files_digest "$d/config.json" "$d/default.conf")"
        hc_test='["CMD", "curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:8080/health"]' ;;
    esac
    cat <<EOF

  $c:
    image: $img
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$cfg_hash"
    volumes:
EOF
    case "$c" in
      hydrogen)
        compose_bind "$d/config.json" /config.json.bundled ro ;;
      cinny)
        compose_bind "$d/config.json" /app/config.json ro
        compose_bind "$d/default.conf" /etc/nginx/conf.d/default.conf ro ;;
      sable)
        compose_bind "$d/config.json" /app/config.json ro ;;
      schildichat)
        compose_bind "$d/config.json" /app/config.json ro
        compose_bind "$d/default.conf" /etc/nginx/conf.d/default.conf ro ;;
      fluffychat)
        compose_bind "$d/config.json" /home/sws/public/config.json ro ;;
      commet)
        compose_bind "$d/default.conf" /etc/nginx/conf.d/default.conf ro
        compose_bind "$d/$commet_ver" /usr/share/nginx/html ro
        compose_bind "$d/config.json" /etc/nginx/commet-config.json ro ;;
      wizardchat)
        compose_bind "$d/config.json" /usr/share/nginx/html/config.json ro
        compose_bind "$d/default.conf" /etc/nginx/conf.d/default.conf ro ;;
    esac
    cat <<EOF
    healthcheck:
      test: $hc_test
      interval: 10s
      timeout: 5s
      retries: 6
      start_period: 10s
EOF
    compose_bounds "$c"
  done
}

# The labels of the services whose files are in their own folders, worked out
# before the compose file is written (files_digest).
LABEL_SYNAPSE=""; LABEL_COTURN=""; LABEL_WEBHOOKS=""; LABEL_LIVEKIT=""; LABEL_LK_JWT=""; LABEL_MAS=""
LABEL_DRAUPNIR=""; LABEL_SYGNAL=""; LABEL_NTFY=""; LABEL_MAUBOT=""; LABEL_BAIBOT=""
LABEL_FETCHERY_BOT=""; LABEL_MUSIC_BOT=""
LABEL_BRIDGE_IRC=""; LABEL_BRIDGE_STEAM=""; LABEL_BRIDGE_EMAIL=""
LABEL_VALKEY=""
declare -A LABEL_WORKERS=()
compose_valkey() {
  cat <<EOF

  valkey:
    image: $VALKEY_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    command: ["valkey-server", "/etc/valkey/valkey.conf"]
    labels:
      eigenmatrix.config: "$LABEL_VALKEY"
EOF
  service_secrets < <(echo "valkey_password $(secret_file VALKEY_PASSWORD)")
  cat <<EOF
    volumes:
$(compose_bind "$SECRETS_DIR/valkey.conf" /etc/valkey/valkey.conf ro)
EOF
  if [ "$VALKEY_PERSISTENCE" != none ]; then
    compose_bind "$DATA_DIR/valkey" /data
  fi
  cat <<EOF
    healthcheck:
      test: ["CMD-SHELL", "REDISCLI_AUTH=\"\$\$(cat /run/secrets/valkey_password)\" valkey-cli -h 127.0.0.1 -p 6379 ping | grep -qx PONG"]
      interval: 10s
      timeout: 5s
      retries: 10
      start_period: 10s
EOF
  compose_bounds valkey
}
compose_synapse_workers() {
  local svc wname wapp hport extra_env email_arg=""
  ! synapse_sends_email || email_arg=', "-c", "/run/secrets/synapse_email"'
  extra_env="$(compose_ca_env synapse)$(synapse_log_filter_env)"
  for svc in $(synapse_worker_services); do
    wname="$(synapse_worker_name "$svc")"
    wapp="$(synapse_worker_app "$svc")"
    hport="$(synapse_worker_health_port "$svc")"
    cat <<EOF

  $svc:
    image: $SYNAPSE_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "${LABEL_WORKERS[$svc]}"
EOF
    service_secrets < <(synapse_secrets)
    cat <<EOF
    depends_on:
EOF
    if [ "$DATABASE" = bundled ]; then
      cat <<EOF
      postgres:
        condition: service_healthy
EOF
    fi
    if redis_managed; then
      cat <<EOF
      valkey:
        condition: service_healthy
EOF
    fi
    cat <<EOF
      synapse:
        condition: service_healthy
    entrypoint: ["python3", "-m", "$wapp", "-c", "/data/homeserver.yaml", "-c", "/workers/$wname.yaml"$email_arg]
EOF
    if [ -n "$extra_env" ]; then
      printf '    environment:%s\n' "$extra_env"
    fi
    cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/synapse/homeserver.yaml" /data/homeserver.yaml ro)
$(compose_bind "$DATA_DIR/synapse/$SYNAPSE_LOG_CONFIG" "/data/$SYNAPSE_LOG_CONFIG" ro)
EOF
    if [ "$svc" = synapse-media-worker ]; then
      compose_bind "$MEDIA_DIR" "$(media_store_path)"
    fi
    cat <<EOF
$(compose_bind "$DATA_DIR/workers/$wname.yaml" "/workers/$wname.yaml" ro)
$(compose_bind "$(scratch_dir "$svc")" /tmp)$(compose_ca_bind synapse)$(compose_db_ca_bind)$(compose_redis_tls_binds)$(synapse_log_filter_bind)
EOF
    if redis_external && [ -n "$REDIS_NETWORK" ]; then
      cat <<'EOF'
    networks:
      - default
      - redis
EOF
    fi
    cat <<EOF
    healthcheck:
      test: ["CMD", "curl", "-fsS", "http://127.0.0.1:$hport/health"]
      interval: 15s
      timeout: 5s
      retries: 10
      start_period: 30s
EOF
    compose_bounds synapse-worker
  done
}
# --- Rust homeservers: Tuwunel & Continuwuity (conduwuit-family) -----------
render_rust_homeserver() {
  hs_is_rust || return 0
  local hd="$DATA_DIR/homeserver" dbd="$DATA_DIR/homeserver/db"
  ensure_dir "$hd"
  [ -n "$PLAN_SHADOW" ] || ensure_dir "$dbd"
  local max_bytes; max_bytes="$(size_bytes "$MAX_UPLOAD_SIZE")"
  local allow_reg=false
  [ "$REGISTRATION" != invite ] || allow_reg=true
  # Split custom/homeserver.toml (when present) into leading bare [global]
  # keys (emitted before any [global.*] sub-tables so they stay in [global])
  # and explicit [table] sections (emitted after generated sub-tables).
  local custom_global="" custom_tables=""
  if [ -f "$CUSTOM_DIR/homeserver.toml" ] && [ ! -L "$CUSTOM_DIR/homeserver.toml" ]; then
    local _in_tbl=0 _cl
    while IFS= read -r _cl || [ -n "$_cl" ]; do
      if [ "$_in_tbl" -eq 0 ] && [[ "$_cl" =~ ^[[:space:]]*\[ ]]; then
        _in_tbl=1
      fi
      if [ "$_in_tbl" -eq 0 ]; then
        custom_global+="$_cl"$'\n'
      else
        custom_tables+="$_cl"$'\n'
      fi
    done < "$CUSTOM_DIR/homeserver.toml"
  fi
  {
    cat <<EOF
# Generated by eigenmatrix for $HOMESERVER. Do not edit; change config.env and run 'eigenmatrix render'.
[global]
server_name = "$MATRIX_SERVER_NAME"
database_path = "/var/lib/homeserver"
address = ["0.0.0.0"]
port = [8008]
max_request_size = $max_bytes
allow_federation = $ENABLE_FEDERATION
allow_registration = $allow_reg
allow_encryption = true
allow_local_presence = $PRESENCE
allow_incoming_presence = $PRESENCE
allow_outgoing_presence = $PRESENCE
allow_public_room_directory_over_federation = $ROOM_DIRECTORY_PUBLIC
allow_public_room_directory_without_auth = $ROOM_DIRECTORY_PUBLIC
trusted_servers = ["$TRUSTED_KEY_SERVER"]
EOF
    if [ "$HOMESERVER" = continuwuity ]; then
      echo 'allow_check_for_updates = false'
    fi
    if [ "$REGISTRATION" = invite ]; then
      echo 'registration_token_file = "/run/secrets/homeserver_registration_token"'
    fi
    if [ "$ENABLE_COTURN" = true ]; then
      cat <<EOF
turn_uris = ["turn:$COTURN_HOST:$COTURN_PORT?transport=udp", "turn:$COTURN_HOST:$COTURN_PORT?transport=tcp"]
turn_secret_file = "/run/secrets/turn_shared_secret"
EOF
    elif [ -n "$TURN_URIS" ]; then
      local _tu _tulist=""
      for _tu in ${TURN_URIS//,/ }; do
        _tulist+="${_tulist:+, }\"$_tu\""
      done
      echo "turn_uris = [$_tulist]"
      [ -z "${TURN_SHARED_SECRET:-}" ] || echo 'turn_secret_file = "/run/secrets/turn_shared_secret"'
    fi
    if [ -n "$custom_global" ]; then
      echo
      echo "# Global keys from custom/homeserver.toml"
      printf '%s' "$custom_global"
    fi
    if [ "$ENABLE_CALLS" = true ]; then
      if [ "$HOMESERVER" = tuwunel ]; then
        cat <<EOF

[global.well_known]
client = "https://$MATRIX_HOMESERVER_HOST"
server = "$MATRIX_HOMESERVER_HOST:443"
livekit_url = "https://$CALLS_HOST/livekit/jwt"
EOF
      else
        cat <<EOF

[global.well_known]
client = "https://$MATRIX_HOMESERVER_HOST"
server = "$MATRIX_HOMESERVER_HOST:443"

[global.matrix_rtc]
foci = [{ type = "livekit", livekit_service_url = "https://$CALLS_HOST/livekit/jwt" }]
EOF
      fi
    fi
    if [ "$HOMESERVER" = tuwunel ] && ! grep -qE '^[[:space:]]*\[global\.database\.pool\]' <<<"$custom_tables"; then
      cat <<'EOF'

[global.database.pool]
# Bounded so Tuwunel fits cleanly inside the container pids_limit (512) even on
# 16+ core hosts where its default auto-scaled pool (1024 workers) hits EAGAIN.
max_workers = 128
EOF
    fi
    if [ -n "$custom_tables" ]; then
      echo
      echo "# Sections from custom/homeserver.toml"
      printf '%s' "$custom_tables"
    fi
  } | write_file "$hd/config.toml"
}

compose_rust_homeserver() {
  hs_is_rust || return 0
  local svc img env_var
  svc="$(hs_service_name)"
  if [ "$HOMESERVER" = tuwunel ]; then
    img="$TUWUNEL_IMAGE"; env_var="TUWUNEL_CONFIG"
  else
    img="$CONTINUWUITY_IMAGE"; env_var="CONDUWUIT_CONFIG"
  fi
  cat <<EOF

  $svc:
    image: $img
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$LABEL_HOMESERVER"
EOF
  local _rsecs=()
  if [ "$REGISTRATION" = invite ]; then
    _rsecs+=("homeserver_registration_token $(secret_file HOMESERVER_REGISTRATION_TOKEN)")
  fi
  if [ "$ENABLE_COTURN" = true ] || [ -n "$TURN_URIS" ]; then
    if [ -f "$SECRETS_DIR/turn_shared_secret" ]; then
      _rsecs+=("turn_shared_secret $SECRETS_DIR/turn_shared_secret")
    fi
  fi
  if [ "${#_rsecs[@]}" -gt 0 ]; then
    service_secrets < <(printf '%s\n' "${_rsecs[@]}")
  fi
  cat <<EOF
    environment:
      $env_var: /etc/homeserver/config.toml
      HOME: /tmp$(compose_ca_env synapse)
    volumes:
$(compose_bind "$DATA_DIR/homeserver/config.toml" /etc/homeserver/config.toml ro)
$(compose_bind "$DATA_DIR/homeserver/db" /var/lib/homeserver)
$(compose_bind "$(scratch_dir "$svc")" /tmp)$(compose_ca_bind synapse)
EOF
  if [ "$HOMESERVER" = tuwunel ]; then
    cat <<'EOF'
    healthcheck:
      test: ["CMD", "tuwunel", "--health-check"]
      interval: 15s
      timeout: 5s
      retries: 10
      start_period: 20s
EOF
  fi
  compose_bounds "$svc"
}

render_compose() {
  COMPOSE_SECRETS=()
  [ -n "$PLAN_SHADOW" ] || [ "$DATABASE" != bundled ] || ! postgres_needed || ensure_dir "$DATA_DIR/postgres"
  # The labels first (files_digest reads files in a service's folder as
  # svc_io does, and a refusal must end eigenmatrix, which it cannot from
  # inside the here-documents below).
  LABEL_SYNAPSE=""; LABEL_HOMESERVER=""
  if hs_is_synapse; then
    LABEL_SYNAPSE="$(synapse_digest)" || exit
  else
    local _hs_files=("$DATA_DIR/homeserver/config.toml")
    [ "$REGISTRATION" != invite ] || _hs_files+=("$(secret_file HOMESERVER_REGISTRATION_TOKEN)")
    LABEL_HOMESERVER="$(files_digest "${_hs_files[@]}")" || exit
  fi
  if [ "$ENABLE_COTURN" = true ]; then
    LABEL_COTURN="$(files_digest "$DATA_DIR/coturn/turnserver.conf" "$DATA_DIR/coturn/run.sh" "$SECRETS_DIR/turn_shared_secret")" || exit
  fi
  if [ "$ENABLE_CALLS" = true ]; then
    LABEL_LIVEKIT="$(files_digest "$DATA_DIR/calls/livekit.yaml" "$SECRETS_DIR/livekit_keys.yaml")" || exit
    LABEL_LK_JWT="$(files_digest "$SECRETS_DIR/livekit_keys.yaml" "$SECRETS_DIR/appservices/$CALLS_REGISTRATION")" || exit
  fi
  if [ "$ENABLE_WEBHOOKS" = true ]; then
    local wh_files=("$(webhooks_config_file)" "$SECRETS_DIR/appservices/$WEBHOOKS_REGISTRATION" "$SECRETS_DIR/hookshot_passkey.pem")
    [ "$WEBHOOKS_GITHUB" != true ] || wh_files+=("$SECRETS_DIR/hookshot_github.pem")
    LABEL_WEBHOOKS="$(files_digest "${wh_files[@]}")" || exit
  fi
  if [ "$AUTH" = mas ]; then
    local mas_files; mapfile -t mas_files < <(mas_files)
    LABEL_MAS="$(files_digest "${mas_files[@]}")" || exit
  fi
  if [ "$ENABLE_DRAUPNIR" = true ]; then
    LABEL_DRAUPNIR="$(files_digest "$SECRETS_DIR/draupnir_config.yaml" "$SECRETS_DIR/draupnir_access_token")" || exit
  fi
  if [ "$ENABLE_SYGNAL" = true ]; then
    local syg_files=("$SECRETS_DIR/sygnal_config.yaml" "$SECRETS_DIR/sygnal_vapid.pem") _sf
    if [ -d "$SECRETS_DIR/sygnal" ] && [ ! -L "$SECRETS_DIR/sygnal" ]; then
      while IFS= read -r _sf; do
        [ -n "$_sf" ] && syg_files+=("$_sf")
      done < <(find "$SECRETS_DIR/sygnal" -mindepth 1 -maxdepth 1 -type f 2>/dev/null | LC_ALL=C sort)
    fi
    LABEL_SYGNAL="$(files_digest "${syg_files[@]}")" || exit
  fi
  if [ "$ENABLE_NTFY" = true ]; then
    LABEL_NTFY="$(files_digest "$DATA_DIR/ntfy/server.yml")" || exit
  fi
  if [ "$ENABLE_MAUBOT" = true ]; then
    local mb_files=("$SECRETS_DIR/maubot_config.yaml")
    ! db_tls_verifies || [ -z "$DB_SSL_CA$EXTRA_CA_FILE" ] || mb_files+=("$(bridge_ca_file)")
    LABEL_MAUBOT="$(files_digest "${mb_files[@]}")" || exit
  fi
  if [ "$ENABLE_AI_BOT" = true ]; then
    LABEL_BAIBOT="$(files_digest "$SECRETS_DIR/baibot_config.yaml")" || exit
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ]; then
    local fb_files=("$SECRETS_DIR/fetchery_bot_access_token" "$SECRETS_DIR/fetchery_bot_secret_key" "$SECRETS_DIR/fetchery_bot_webhook_secret")
    ! fetchery_guest_token_present || fb_files+=("$SECRETS_DIR/fetchery_guest_token")
    LABEL_FETCHERY_BOT="$(files_digest "${fb_files[@]}")" || exit
  fi
  if [ "$ENABLE_MUSIC_BOT" = true ]; then
    LABEL_MUSIC_BOT="$(files_digest "$SECRETS_DIR/musicbot_config.toml")" || exit
  fi
  LABEL_VALKEY=""; LABEL_WORKERS=()
  if redis_managed; then
    [ -n "$PLAN_SHADOW" ] || [ "$VALKEY_PERSISTENCE" = none ] || ensure_dir "$DATA_DIR/valkey"
    LABEL_VALKEY="$(files_digest "$SECRETS_DIR/valkey.conf" "$(secret_file VALKEY_PASSWORD)")" || exit
  fi
  if synapse_workers_enabled; then
    local _ws _wn _syn_files=()
    mapfile -t _syn_files < <(synapse_files)
    for _ws in $(synapse_worker_services); do
      _wn="$(synapse_worker_name "$_ws")"
      LABEL_WORKERS[$_ws]="$(files_digest "${_syn_files[@]}" "$DATA_DIR/workers/$_wn.yaml")" || exit
    done
  fi
  local edge_files=("$DATA_DIR/edge/edge.conf") n f
  [ -n "$PROXY_NETWORK" ] || edge_files+=("$DATA_DIR/edge/start.sh")
  if [ "$PROXY_TLS" = true ]; then
    while read -r n f; do edge_files+=("$f"); done < <(proxy_tls_secrets)
  fi
  LABEL_EDGE="$(files_digest "${edge_files[@]}")" || exit
  LABEL_TRAEFIK=""
  if [ "$PROXY_MODE" = bundled ]; then
    local tf_files=("$DATA_DIR/proxy/traefik/traefik.yml" "$DATA_DIR/proxy/traefik/dynamic.yml")
    [ "$PROXY_ACME_CHALLENGE" != dns ] || tf_files+=("$(secret_file PROXY_ACME_DNS_ENV)")
    LABEL_TRAEFIK="$(files_digest "${tf_files[@]}")" || exit
  fi
  # With TLS to an external database server and DB_SSL_CA or EXTRA_CA_FILE,
  # each bridge checks the server's certificate against DB_SSL_CA's copy,
  # or the homeserver's list of authorities (db_ca_path), and starts again
  # when it changes.
  LABEL_BRIDGE_CA=""
  if db_tls_verifies && [ -n "$DB_SSL_CA$EXTRA_CA_FILE" ]; then LABEL_BRIDGE_CA="$(files_digest "$(bridge_ca_file)")" || exit; fi
  [ "$PLAN_BRIDGES_SET" = 1 ] || enabled_bridges
  LABEL_BRIDGE_IRC=""; LABEL_BRIDGE_STEAM=""; LABEL_BRIDGE_EMAIL=""
  local _eb _bf=() _ps=""
  for _eb in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do
    case "$_eb" in
      irc)
        _bf=()
        if _ps="$(plan_src "$SECRETS_DIR/appservices/irc.yaml" 2>/dev/null)" || [ -f "$SECRETS_DIR/appservices/irc.yaml" ]; then
          _bf+=("$SECRETS_DIR/appservices/irc.yaml")
        fi
        [ "${#_bf[@]}" -eq 0 ] || LABEL_BRIDGE_IRC="$(files_digest "${_bf[@]}")" || exit ;;
      steam)
        _bf=()
        if { [ -n "$PLAN_SHADOW" ] && plan_src "$(bridge_dir steam)/config.yaml" >/dev/null 2>&1; } || svc_test "$(bridge_dir steam)/config.yaml"; then
          _bf+=("$(bridge_dir steam)/config.yaml")
        fi
        if _ps="$(plan_src "$SECRETS_DIR/appservices/steam.yaml" 2>/dev/null)" || [ -f "$SECRETS_DIR/appservices/steam.yaml" ]; then
          _bf+=("$SECRETS_DIR/appservices/steam.yaml")
        fi
        [ -z "$LABEL_BRIDGE_CA" ] || _bf+=("$(bridge_ca_file)")
        [ "${#_bf[@]}" -eq 0 ] || LABEL_BRIDGE_STEAM="$(files_digest "${_bf[@]}")" || exit ;;
      email)
        _bf=()
        if { [ -n "$PLAN_SHADOW" ] && plan_src "$(bridge_dir email)/.env" >/dev/null 2>&1; } || svc_test "$(bridge_dir email)/.env"; then
          _bf+=("$(bridge_dir email)/.env")
        fi
        if _ps="$(plan_src "$SECRETS_DIR/appservices/email.yaml" 2>/dev/null)" || [ -f "$SECRETS_DIR/appservices/email.yaml" ]; then
          _bf+=("$SECRETS_DIR/appservices/email.yaml")
        fi
        [ -z "$LABEL_BRIDGE_CA" ] || _bf+=("$(bridge_ca_file)")
        [ "${#_bf[@]}" -eq 0 ] || LABEL_BRIDGE_EMAIL="$(files_digest "${_bf[@]}")" || exit ;;
    esac
  done
  # Both folders of each bridge are there before it is started (Docker does
  # not make them).
  if [ -z "$PLAN_SHADOW" ]; then
    local b
    for b in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do ensure_dir "$DATA_DIR/bridges" "$(bridge_data_dir "$b")"; done
    local scratch=("$(hs_service_name)") _w
    for _w in $(synapse_worker_services); do scratch+=("$_w"); done
    for b in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do scratch+=("bridge-$b"); done
    [ "$ENABLE_MUSIC_BOT" != true ] || scratch+=(music-bot)
    scratch_layout "${scratch[@]}"
  fi
  {
    cat <<EOF
# Generated by eigenmatrix. Do not edit; change config.env and run 'eigenmatrix render'.
name: $COMPOSE_PROJECT

services:
EOF

    if [ "$DATABASE" = bundled ] && postgres_needed; then
      cat <<EOF
  postgres:
    image: $POSTGRES_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
EOF
      local _pg_max_conn
      _pg_max_conn="$(pg_bundled_max_connections)"
      if [ -n "$_pg_max_conn" ]; then
        echo "    command: [\"postgres\", \"-c\", \"max_connections=$_pg_max_conn\"]"
      fi
      # Its secret is read once, so no label follows its content; one names
      # the secrets folder, so that the container is made again, mounting it
      # from there, when it is somewhere else (SECRETS_DIR changed, or the
      # secrets kept encrypted, in memory, or back; see files_digest).
      printf '    labels:\n      eigenmatrix.secrets: %s\n' "$(compose_str "$SECRETS_DIR")"
      cat <<EOF
    environment:
      # The password of its administrator, postgres: read once, when the
      # database is first made (eigenmatrix then removes it from the role,
      # which it uses through the container's socket only).
      POSTGRES_PASSWORD_FILE: /run/secrets/postgres_password
      POSTGRES_INITDB_ARGS: "--encoding=UTF8 --lc-collate=C --lc-ctype=C"
      PGDATA: /var/lib/postgresql/data/pgdata
EOF
      service_secrets < <(echo "postgres_password $(secret_file POSTGRES_PASSWORD)")
      # The image declares a volume: up to PostgreSQL 17 the folder the data is
      # in, /var/lib/postgresql/data, from 18 the one above it. The first is
      # DATA_DIR/postgres, the second a small folder in memory that holds
      # nothing, so Docker makes no volume of its own for either, and the data
      # (PGDATA) is in DATA_DIR/postgres/pgdata whatever the major version.
      cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/postgres" /var/lib/postgresql/data)
      - type: tmpfs
        target: /var/lib/postgresql
        tmpfs:
          size: 1048576
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres -d postgres"]
      interval: 10s
      timeout: 5s
      retries: 12
EOF
      compose_bounds postgres
    fi

    ! redis_managed || compose_valkey

    if hs_is_rust; then
      compose_rust_homeserver
    else
    cat <<EOF

  synapse:
    image: $SYNAPSE_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      # Every file it reads at start (synapse_files): homeserver.yaml, the log
      # config, and its secrets: the signing key, the database password, each
      # registration in the secrets folder's appservices/ and the rest.
      eigenmatrix.config: "$LABEL_SYNAPSE"
EOF
    service_secrets < <(synapse_secrets)
    if [ "$DATABASE" = bundled ] || { synapse_workers_enabled && redis_managed; }; then
      echo "    depends_on:"
      if [ "$DATABASE" = bundled ]; then
        cat <<EOF
      postgres:
        condition: service_healthy
EOF
      fi
      if synapse_workers_enabled && redis_managed; then
        cat <<EOF
      valkey:
        condition: service_healthy
EOF
      fi
    fi
    cat <<EOF
$(compose_synapse_command)
    environment:
      SYNAPSE_CONFIG_PATH: /data/homeserver.yaml$(compose_ca_env synapse)$(synapse_log_filter_env)
    volumes:
$(compose_bind "$DATA_DIR/synapse" /data)$(compose_media_bind)
$(compose_bind "$(scratch_dir synapse)" /tmp)$(compose_ca_bind synapse)$(compose_db_ca_bind)$(compose_redis_tls_binds)$(synapse_log_filter_bind)
EOF
    if synapse_workers_enabled && redis_external && [ -n "$REDIS_NETWORK" ]; then
      cat <<'EOF'
    networks:
      - default
      - redis
EOF
    fi
    cat <<EOF
    # No published port: the reverse proxy reaches it through edge.
    healthcheck:
      test: ["CMD", "curl", "-fsS", "http://localhost:8008/health"]
      interval: 15s
      timeout: 5s
      retries: 10
      start_period: 30s
EOF
    compose_bounds synapse

    ! synapse_workers_enabled || compose_synapse_workers
    fi

    if [ "$ENABLE_ELEMENT" = true ]; then
      cat <<EOF

  element:
    image: $ELEMENT_IMAGE
    restart: unless-stopped
    labels:
      # The image copies its config at start, so a changed config needs a new container.
      eigenmatrix.config: "$(file_digest "$DATA_DIR/element/config.json")"
    volumes:
$(compose_bind "$DATA_DIR/element/config.json" /app/config.json ro)
$(compose_bind "$DATA_DIR/element/custom" /app/custom ro)
EOF
      compose_bounds element
    fi

    compose_clients

    if [ "$ENABLE_WELLKNOWN" = true ]; then
      cat <<EOF

  wellknown:
    image: $NGINX_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      # nginx reads default.conf at start; the lookup files (html/) on every request.
      eigenmatrix.config: "$(files_digest "$DATA_DIR/wellknown/default.conf")"
    volumes:
$(compose_bind "$DATA_DIR/wellknown/default.conf" /etc/nginx/conf.d/default.conf ro)
$(compose_bind "$DATA_DIR/wellknown/html" /usr/share/nginx/html ro)
EOF
      compose_bounds wellknown
    fi

    [ "$ENABLE_COTURN" != true ] || compose_coturn
    [ "$ENABLE_CALLS" != true ] || compose_calls
    [ "$ENABLE_WEBHOOKS" != true ] || compose_webhooks
    [ "$AUTH" != mas ] || compose_mas
    [ "$ENABLE_DRAUPNIR" != true ] || compose_draupnir
    [ "$ENABLE_SYGNAL" != true ] || compose_sygnal
    [ "$ENABLE_NTFY" != true ] || compose_ntfy
    [ "$ENABLE_MAUBOT" != true ] || compose_maubot
    [ "$ENABLE_AI_BOT" != true ] || compose_baibot
    [ "$ENABLE_FETCHERY_BOT" != true ] || compose_fetchery_bot
    [ "$ENABLE_MUSIC_BOT" != true ] || compose_music_bot
    compose_edge
    compose_traefik

    local name
    for name in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do
      compose_bridge "$name"
    done
    compose_secrets_section
    compose_stack_network
    compose_proxy_network
    compose_redis_network
    compose_bot_networks
  } | write_file "$COMPOSE_FILE"
}

compose_bridge() { # <name>
  local name="$1" fw owner
  fw="$(bridge_framework "$name")"
  case "$fw" in
    irc)
      owner="$(bridge_irc_owner)"
      cat <<EOF

  bridge-irc:
    image: $(bridge_image irc)
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
EOF
      [ -z "$LABEL_BRIDGE_IRC" ] || printf '    labels:\n      eigenmatrix.config: "%s"\n' "$LABEL_BRIDGE_IRC"
      cat <<EOF
    depends_on:
$(compose_hs_depends_on)
    command:
      - "-c"
      - "/data/registration.yaml"
      - "-p"
      - "$BRIDGE_IRC_PORT"
EOF
      if [ -n "$owner" ]; then
        printf '      - "-o"\n      - %s\n' "$(compose_str "$owner")"
      fi
      if [ "$BRIDGE_IRC_IDENTD" = true ]; then
        echo '      - "-i"'
      fi
      cat <<EOF
      - "$(internal_hs_url)"
    volumes:
      - type: bind
        source: $(compose_str "$(bridge_dir irc)")
        target: /data
        read_only: true
        bind:
          create_host_path: false$(compose_bind_label_line)
$(compose_bind "$(scratch_dir bridge-irc)" /tmp)
    healthcheck:
      test: ["CMD", "python3", "-c", "import socket; s=socket.create_connection(('127.0.0.1', $BRIDGE_IRC_PORT), 3); s.close()"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 15s
EOF
      compose_bounds bridge-irc
      return 0 ;;
    steam)
      cat <<EOF

  bridge-steam:
    image: $(bridge_image steam)
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    entrypoint: ["/app/steam"]
    command: ["-c", "/data/config.yaml"]
EOF
      [ -z "$LABEL_BRIDGE_STEAM" ] || printf '    labels:\n      eigenmatrix.config: "%s"\n' "$LABEL_BRIDGE_STEAM"
      cat <<EOF
    depends_on:
$(compose_hs_depends_on)
    environment:
      HOME: /tmp
    volumes:
      - type: bind
        source: $(compose_str "$(bridge_dir steam)")
        target: /data
        bind:
          create_host_path: false$(compose_bind_label_line)
      - type: bind
        source: $(compose_str "$(bridge_data_dir steam)")
        target: $BRIDGE_DATA_MOUNT
        bind:
          create_host_path: false$(compose_bind_label_line)
$(compose_bind "$(scratch_dir bridge-steam)" /tmp)$(bridge_ca_bind)
    healthcheck:
      test: ["CMD", "bash", "-c", "exec 3<>/dev/tcp/127.0.0.1/$STEAM_PORT"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 25s
EOF
      compose_bounds bridge-steam
      return 0 ;;
    email)
      cat <<EOF

  bridge-email:
    image: $(bridge_image email)
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    working_dir: /data
EOF
      [ -z "$LABEL_BRIDGE_EMAIL" ] || printf '    labels:\n      eigenmatrix.config: "%s"\n' "$LABEL_BRIDGE_EMAIL"
      cat <<EOF
    depends_on:
$(compose_hs_depends_on with_edge)
    ports:
      - "$BIND_ADDRESS:$BRIDGE_EMAIL_SMTP_PORT:$BRIDGE_EMAIL_SMTP_PORT"
    volumes:
      - type: bind
        source: $(compose_str "$(bridge_dir email)")
        target: /data
        read_only: true
        bind:
          create_host_path: false$(compose_bind_label_line)
$(compose_bind "$(scratch_dir bridge-email)" /tmp)$(bridge_ca_bind)
EOF
      compose_bounds bridge-email
      return 0 ;;
  esac
  cat <<EOF

  bridge-$name:
    image: $(bridge_image "$name")
    restart: unless-stopped$(bridge_ca_label)
    user: "$RUN_UID:$RUN_GID"
    working_dir: /data
    entrypoint: ["/bin/sh", "-c"]
    command:
      - 'for b in "/usr/bin/mautrix-$name" "/usr/local/bin/mautrix-$name" /usr/bin/mautrix-* /usr/local/bin/mautrix-*; do [ -x "\$\$b" ] && exec "\$\$b" -c /data/config.yaml; done; if command -v python3 >/dev/null 2>&1 && python3 -c "import mautrix_${name//-/_}" >/dev/null 2>&1; then exec python3 -m "mautrix_${name//-/_}" -c /data/config.yaml; fi; echo "eigenmatrix: no mautrix binary found in image for $name" >&2; exit 1'
    depends_on:
$(compose_hs_depends_on)
    environment:
      HOME: /tmp
    volumes:
      # Its config and registration, which hold its tokens and the database
      # password: its folder in the secrets folder, at /data, where the image
      # reads and writes them. A folder, as it renames a new config over the
      # old one. Never made by Docker: a missing folder (the secrets locked)
      # stops the bridge instead of giving it an empty one.
      - type: bind
        source: $(compose_str "$(bridge_dir "$name")")
        target: /data
        bind:
          create_host_path: false$(compose_bind_label_line)
      # Its own folder, for anything else it keeps in files: a log file, if
      # one is switched on, and the iMessage bridge's database.
      - type: bind
        source: $(compose_str "$(bridge_data_dir "$name")")
        target: $BRIDGE_DATA_MOUNT
        bind:
          create_host_path: false$(compose_bind_label_line)
      # Its scratch folder (scratch_dir), for the media it converts.
$(compose_bind "$(scratch_dir "bridge-$name")" /tmp)$(bridge_ca_bind)
EOF
  compose_bounds bridge
}

# --------------------------------------------------------------- bridges ----

# Bridges from the mautrix family share one setup pattern: the image writes a
# default config on its first run, generates a registration file on its
# second, and runs normally after that. Every image of the family reads and
# writes /data/config.yaml and /data/registration.yaml, and runs in /data.
#
# Each bridge has two folders:
#   bridge_dir       SECRETS_DIR/bridges/<name>: config.yaml (its tokens, the
#                    database password and the keys it generates itself:
#                    provisioning secret, media signing keys, the pickle key of
#                    its encryption store) and registration.yaml (its tokens;
#                    registration.yaml.disabled while it is switched off).
#                    The container's /data. In memory while the secrets are
#                    kept encrypted, and written back to the store after the
#                    bridge rewrote it at its start (store_seal in
#                    bridges_verify, and in every later command).
#   bridge_data_dir  DATA_DIR/bridges/<name>: everything else it keeps in
#                    files, at BRIDGE_DATA_MOUNT in the container: the file
#                    log the image keeps (BRIDGE_LOG_FILES), and the iMessage
#                    bridge's SQLite database (bridge_managed_expr points
#                    it there). The others keep their data, the sign-ins to
#                    the other networks among it, in their PostgreSQL
#                    database.
# Both are the bridge user's (RUN_UID) and only that folder of the secrets
# folder is in its container. eigenmatrix reads and writes in them as svc_io
# does.
BRIDGE_DATA_MOUNT=/bridge
bridge_dir() { echo "$SECRETS_DIR/bridges/$1"; } # <name>
bridge_data_dir() { echo "$DATA_DIR/bridges/$1"; } # <name>

# A bridge is enabled once its registration file exists: ENABLED_BRIDGES.
# (A registration.yaml that is a link or not the bridge's ends eigenmatrix; a
# command that only reads leaves that bridge out and names it instead,
# bridges_trouble.)
ENABLED_BRIDGES=()
enabled_bridges() {
  local name rc
  ENABLED_BRIDGES=()
  for name in $(bridge_folders); do
    [ -z "${BRIDGE_TROUBLE[$name]-}" ] || continue
    rc=0
    if [ "$CMD_READS_ONLY" = 1 ]; then
      SVC_SOFT=1 svc_io test "$(bridge_dir "$name")/registration.yaml" || rc=$?
      [ "$rc" != 3 ] || { BRIDGE_TROUBLE[$name]="$SVC_REFUSAL"; continue; }
    else
      svc_test "$(bridge_dir "$name")/registration.yaml" || rc=$?
    fi
    [ "$rc" != 0 ] || ENABLED_BRIDGES+=("$name")
  done
}

# What a command that only reads could not use in a bridge's folder (a link,
# a file with a second name, ...): said, and that bridge left out, while the
# rest of the command goes on. A command that changes something stops there
# instead (svc_io).
CMD_READS_ONLY=0
OFFBOARD_SOFT_BRIDGES=0
# 1 for a command that starts services (main): the Compose version note.
CMD_STARTS=0
bridges_trouble() {
  local name
  for name in "${!BRIDGE_TROUBLE[@]}"; do
    warn "bridge '$name' is left out: ${BRIDGE_TROUBLE[$name]}. 'eigenmatrix up' refuses to go on until it is put right"
  done
}

# The homeserver's copy of each bridge's registration is the bridge's own file
# (made by bridge_setup), so a registration made again reaches the homeserver.
render_bridge_registrations() {
  local name
  enabled_bridges
  for name in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do
    install_file "$(bridge_dir "$name")/registration.yaml" "$SECRETS_DIR/appservices/$name.yaml"
  done
}

# eigenmatrix's own registration, with Synapse's own sign-in: its user
# namespace is exactly the internal account (EIGENMATRIX_ADMIN_USER), so its
# token (EIGENMATRIX_AS_TOKEN) logs in as that account and as no other
# (m.login.application_service, admin_token), needing no password. Nothing
# is sent to it (no url), and it has no rate limit. With AUTH=mas the
# homeserver has no login of its own, and the sign-in service gives
# eigenmatrix its access (admin_token_mas): no registration then.
INTERNAL_REGISTRATION=eigenmatrix.yaml
render_internal_registration() {
  hs_is_synapse || return 0
  local reg="$SECRETS_DIR/appservices/$INTERNAL_REGISTRATION" rx
  if [ "$AUTH" = mas ]; then plan_rm "$reg"; return 0; fi
  [ -n "$EIGENMATRIX_AS_TOKEN" ] && [ -n "$EIGENMATRIX_HS_TOKEN" ] || die "internal error: no tokens for eigenmatrix's own registration"
  # (A regular expression for the one account: its dots, plus signs and the
  # like escaped.)
  rx="$(printf '@%s:%s' "$EIGENMATRIX_ADMIN_USER" "$MATRIX_SERVER_NAME" | sed 's#[].[+*?^$(){}|/\\-]#\\&#g')"
  write_file "$reg" <<EOF
# Generated by eigenmatrix. Do not edit.
# eigenmatrix's access to its internal account: this token logs in as that
# account only, and needs no password (see docs/users.md).
id: eigenmatrix
as_token: "$EIGENMATRIX_AS_TOKEN"
hs_token: "$EIGENMATRIX_HS_TOKEN"
sender_localpart: _eigenmatrix
url: null
rate_limited: false
namespaces:
  users:
    - exclusive: false
      regex: '^$rx\$'
  aliases: []
  rooms: []
EOF
}

# Double puppeting (docs/bridges/README.md#double-puppeting): one
# registration of eigenmatrix's own, whose token the bridges that can use
# it get in their config (bridge_managed_expr), so that a bridge acts for
# a listed account as that account. Its user namespace is exactly the
# accounts BRIDGE_DOUBLE_PUPPET_USERS names, less those on the exclusion
# record and those held back until checked (double_puppet_loaded), each a
# regular expression for
# that one ID (its dots, plus signs and the like escaped), never a pattern:
# the homeserver lets the token act for an account in the namespace even
# when that account is locked or deactivated, and with Synapse's own
# sign-in also with its admin rights. Not exclusive: the accounts stay
# their people's. Nothing is sent to it (no url), no rate limit. With it
# switched off, no listed account, or no bridge that can use it switched on,
# there is no registration (the token stays in the secrets folder, as the
# calls' do); with every listed account left out, it names none (users: []).
# While it is on, an entry of the exclusion record whose account is no
# longer listed goes.
DOUBLE_PUPPET_REGISTRATION=doublepuppet.yaml
DOUBLE_PUPPET_SENDER=_eigenmatrix_doublepuppet
render_double_puppet() {
  local reg="$SECRETS_DIR/appservices/$DOUBLE_PUPPET_REGISTRATION" b any=0 u gone="" ids=()
  # (Only while it is on: switched off, the record stays as it is.)
  if [ "$BRIDGE_DOUBLE_PUPPET" = true ] && [ -z "$PLAN_SHADOW" ]; then
    while IFS= read -r u; do double_puppet_listed "$u" || gone+=" $u"; done < <(double_puppet_excluded)
    [ -z "$gone" ] || double_puppet_unexclude $gone
  fi
  for b in $BRIDGES; do ! double_puppet_for "$b" || any=1; done
  if [ "$any" = 0 ]; then plan_rm "$reg"; return 0; fi
  mapfile -t ids < <(double_puppet_loaded)
  double_puppet_reg_write ${ids[@]+"${ids[@]}"}
}

render_all() {
  ensure_secrets
  render_webhooks
  render_mas
  render_draupnir
  render_sygnal
  render_ntfy
  render_maubot
  render_baibot
  render_fetchery_bot
  render_music_bot
  ensure_dir "$DATA_DIR/synapse"
  render_bridge_registrations
  render_internal_registration
  render_double_puppet
  # After the other registrations, which its namespace leaves out.
  render_calls
  # Made once; before render_compose, whose labels are digests of the files
  # each service reads, this key too, and before render_synapse, which has
  # Synapse check its configuration with it when there is a custom file.
  ensure_signing_key
  render_synapse
  render_synapse_workers
  render_rust_homeserver
  render_element
  render_clients
  render_wellknown
  render_coturn
  render_edge
  render_traefik
  render_ca_bundles
  render_valkey_conf
  render_compose
  # Kept encrypted: the signing key made just now, the registrations and
  # the rest are in the store before any service starts with them, so a
  # crash from here on cannot leave the server with an identity the store
  # does not have.
  store_seal
  MASK_LOADED=0
}

# The server's signing key, made once by Synapse's own tool, which prints it
# (nothing is mounted, and the container has no network).
ensure_signing_key() {
  hs_is_synapse || return 0
  local key="$SECRETS_DIR/signing.key" out
  if [ -f "$key" ]; then return 0; fi
  signing_key_guard
  info "generating the server signing key in $key (back it up; it is this server's identity)"
  # (In place of a lost one, up --replace-lost: never under the old one's id.)
  local old_id="" tries=0 id
  ! replace_lost_done signing-key || { old_id="$(stamp_get SIGNING_KEY)"; old_id="${old_id%% *}"; old_id="${old_id#ed25519:}"; }
  while :; do
    out="$(oneoff "$SYNAPSE_IMAGE" --network none --user "$RUN_UID:$RUN_GID" --entrypoint generate_signing_key --)" \
      || die "could not generate the signing key with $SYNAPSE_IMAGE"
    case "$out" in "ed25519 "?*) ;; *) die "$SYNAPSE_IMAGE did not print a signing key" ;; esac
    out="$(head -n 1 <<<"$out")"
    [ -n "$old_id" ] || break
    read -r _ id _ <<<"$out"
    [ "$id" = "$old_id" ] || break
    tries=$((tries + 1)); [ "$tries" -lt 5 ] || die "$SYNAPSE_IMAGE made a key with the old one's id ($old_id) five times; nothing was changed"
  done
  if replace_lost_done signing-key; then
    # The old key listed, the new one announced in the stamp
    # (NEXT_SIGNING_KEY), the key in place (and, kept encrypted, in the
    # store), the stamp naming it: in this order, so that a stop at any point
    # leaves what the next run accepts (stamp_verify takes only the key the
    # stamp announced) or a key still missing (--replace-lost again).
    local print
    print="$(signing_key_print <(printf '%s\n' "$out"))" || die "cannot read the signing key $SYNAPSE_IMAGE made"
    old_signing_key_keep
    stamp_next "$print"
    printf '%s\n' "$out" | write_file "$key"
    store_seal
    stamp_put
  else
    printf '%s\n' "$out" | write_file "$key"
  fi
}

# ------------------------------------------------------------- the media ----
#
# The homeserver's media store (uploads, the copies of other servers' media,
# link previews) is in DATA_DIR (DATA_DIR/synapse/media_store) unless
# MEDIA_DIR names a folder elsewhere, a larger disk or a share for one. Such
# a folder is mounted into the homeserver at /media, never made by Docker
# (compose_bind), and never made by eigenmatrix either: a disk that is not
# mounted must not look like an empty media store. eigenmatrix leaves a
# mark in it (MEDIA_MARKER_NAME: the server's name and its signing key's
# public half, no secret) the first time it uses it, and from then on
# refuses one that is missing, empty or another server's (media_guard), as
# it refuses a DATA_DIR that is not there (stamp_guard). The stamp records
# where the media is (MEDIA_DIR=, only while it is outside DATA_DIR), so a
# changed MEDIA_DIR with the media still in the old place is refused too:
# 'eigenmatrix media move' moves it (media_move). The place a move left
# gets a tombstone (MEDIA_RETIRED_NAME: where the media went, and when) in
# place of its mark, and is refused as MEDIA_DIR from then on: an old copy
# never becomes the media again by a setting changed back. Backups take
# the media from wherever it is, under the same names
# (synapse/media_store/...), and a restore puts it into this host's
# MEDIA_DIR, wherever that is.
MEDIA_DEFAULT_REL=synapse/media_store
MEDIA_SEPARATE=0                  # 1: MEDIA_DIR is a folder outside DATA_DIR
MEDIA_MARKER_NAME=.eigenmatrix-media
MEDIA_RETIRED_NAME=.eigenmatrix-media-retired
MEDIA_TARGET=/media               # where the homeserver has MEDIA_DIR
MEDIA_MOVING_NAME=media.moving    # in DATA_DIR while a move is under way
MEDIA_RETIRED_LIST=media.retired  # in DATA_DIR: the old copies moves left, one place a line
MEDIA_HELP="docs/storage.md#media-on-another-disk"

# MEDIA_DIR as given: a full path, outside DATA_DIR, the checkout, the
# backups and the secrets folder (and none of them inside it). Empty, or
# DATA_DIR's own media folder, is the default place.
load_media_config() {
  local d="$DATA_DIR/$MEDIA_DEFAULT_REL" p
  MEDIA_SEPARATE=0
  [ -n "$MEDIA_DIR" ] || { MEDIA_DIR="$d"; return 0; }
  case "$MEDIA_DIR" in *[[:cntrl:]]*) die "MEDIA_DIR holds a control character (a line break, a tab); choose a folder without one" ;; esac
  case "$MEDIA_DIR" in /*) ;; *) die "MEDIA_DIR ($MEDIA_DIR) must be a full path, starting with /" ;; esac
  MEDIA_DIR="${MEDIA_DIR%"${MEDIA_DIR##*[!/]}"}"
  case "$MEDIA_DIR" in *//*|*/./*|*/../*|*/.|*/..) MEDIA_DIR="$(realpath -ms -- "$MEDIA_DIR")" ;; esac
  case "$MEDIA_DIR" in ""|/) die "MEDIA_DIR must be a folder of its own, not /" ;; esac
  case "$MEDIA_DIR" in *[:,]*)
    die "MEDIA_DIR is $MEDIA_DIR, which holds ':' or ','; Docker cannot mount a folder whose path holds either. Choose a folder without them" ;;
  esac
  [ "$MEDIA_DIR" != "$d" ] || return 0
  ! path_inside "$MEDIA_DIR" "$DATA_DIR" \
    || die "MEDIA_DIR ($MEDIA_DIR) is inside DATA_DIR ($DATA_DIR); leave it unset for $d, or put it outside DATA_DIR"
  ! path_inside "$DATA_DIR" "$MEDIA_DIR" || die "DATA_DIR ($DATA_DIR) must not be inside MEDIA_DIR ($MEDIA_DIR)"
  ! path_inside "$MEDIA_DIR" "$SELF_DIR" \
    || die "MEDIA_DIR ($MEDIA_DIR) is inside the folder eigenmatrix is in ($SELF_DIR); put it outside"
  for p in BACKUP_DIR SECRETS_DIR SECRETS_HOME; do
    if path_inside "$MEDIA_DIR" "${!p}" || path_inside "${!p}" "$MEDIA_DIR"; then
      die "MEDIA_DIR ($MEDIA_DIR) and $p (${!p}) must not be inside one another; give each a folder of its own"
    fi
  done
  MEDIA_SEPARATE=1
}

# What the homeserver is given (render_compose, synapse_yaml).
media_store_path() { if [ "$MEDIA_SEPARATE" = 1 ]; then echo "$MEDIA_TARGET"; else echo /data/media_store; fi; }
compose_media_bind() { [ "$MEDIA_SEPARATE" = 0 ] || printf '\n%s' "$(compose_bind "$MEDIA_DIR" "$MEDIA_TARGET")"; }

# A path as a pattern of find -path that matches only itself.
find_path_quote() { printf '%s' "$1" | sed 's/[][*?\\]/\\&/g'; }

# Is <place> outside DATA_DIR (a MEDIA_DIR of its own)?
media_outside() { ! path_inside "$1" "$DATA_DIR"; }

# The media store's folders the homeserver writes, and what else may be in
# a media folder, at its top, that is not media: the mark and the
# tombstone, what a restore set aside or is unpacking (restore_media_*),
# write_file's new files, and the folders file systems and NAS systems
# keep there (lost+found, .snapshot, #recycle, @eaDir). Never copied,
# archived or counted as media.
MEDIA_PARTS="local_content local_thumbnails remote_content remote_thumbnail url_cache url_cache_thumbnails"
media_not_media() { # <name at the top of a media folder>
  case "$1" in
    "$MEDIA_MARKER_NAME"|"$MEDIA_RETIRED_NAME"|lost+found|.snapshot|'#recycle'|@eaDir|.restore.*|.before-restore-*|.eigenmatrix-new.*) return 0 ;;
  esac
  return 1
}

# The media store is the homeserver's own folder: it can put anything in it,
# and, in DATA_DIR, put a link in its place. So eigenmatrix never reads,
# writes, removes or gives away anything inside it as root (docs/security.md,
# "What a service puts in its own folder"). Everything in it is done by
# media_run: the folder is entered as root without following a link the
# service could have put on the way (media_enter), checked where the kernel
# keeps the working directory, and the work then runs there as
# RUN_UID:RUN_GID (setpriv, as svc_io does), so a link planted inside leads
# only where the homeserver itself may go. Root only looks at the top folder
# (stat) and keeps its own records in DATA_DIR (media.moving, media.retired,
# the stamp).
#
# media_enter <folder>: the working directory, that folder, checked: DATA_DIR's
# own media folder entered from DATA_DIR/synapse by name, refused if it is a
# link; a MEDIA_DIR of its own (its parent is not the service's) entered by
# its path. Then it must be a folder of RUN_UID's. 1 when it is not there,
# 3 (the reason on standard error) when it is refused.
media_enter() { # <folder>
  local f="$1" top
  if [ "$f" = "$DATA_DIR/$MEDIA_DEFAULT_REL" ]; then
    cd -P -- "$DATA_DIR/synapse" 2>/dev/null || return 1
    top="$(readlink /proc/self/cwd)"
    if [ -L media_store ]; then echo "error: $f is a symbolic link; eigenmatrix does not follow links in the homeserver's folder (see docs/security.md)" >&2; return 3; fi
    [ -d media_store ] || return 1
    cd -P -- media_store 2>/dev/null || return 1
    [ "$(readlink /proc/self/cwd)" = "$top/media_store" ] \
      || { echo "error: $f was replaced by a link while it was opened; eigenmatrix does not follow it (see docs/security.md)" >&2; return 3; }
  else
    [ -d "$f" ] || return 1
    cd -P -- "$f" 2>/dev/null || return 1
  fi
  # (Not RUN_UID's and empty, but for lost+found: an empty mount point, a
  # disk not mounted; taken as an empty folder, as it holds nothing.)
  if [ "$(id -u)" = 0 ] && [ "$(stat -c %u .)" != "$RUN_UID" ]; then
    [ -n "$(find . -mindepth 1 -maxdepth 1 ! -name lost+found -print -quit 2>/dev/null)" ] || return 1
    echo "error: $f belongs to user $(stat -c %u .), not to RUN_UID ($RUN_UID), whose media folder it is: give it to that user (chown $RUN_UID:$RUN_GID $(printf '%q' "$f")) and run this again" >&2; return 3; 
  fi
}
# A media folder of its own that is to be used (made the media, the copy's
# target, a restore's): RUN_UID's, or refused, naming the chown to run. (An
# empty one of another user is otherwise taken as a disk not mounted.)
media_owner_check() { # <folder>
  [ "$(id -u)" = 0 ] && [ -d "$1" ] || return 0
  [ "$(stat -L -c %u -- "$1")" = "$RUN_UID" ] \
    || die "$1 belongs to user $(stat -L -c %u -- "$1"), not to RUN_UID ($RUN_UID), whose media folder it is to be: give it to that user (chown $RUN_UID:$RUN_GID $(printf '%q' "$1")) and run this again. Nothing was changed"
}
# media_run <folder> <bash code> [args...]: <code> run by bash as RUN_UID in
# <folder> (media_enter), its arguments $1...; with MEDIA_RUN_TO, that folder
# entered the same way and open on descriptor 5 (/proc/self/fd/5: the copy's
# target). Returns the code's exit status, 1 when the folder is not there; a
# refusal ends eigenmatrix (exit 3), or with MEDIA_SOFT=1 returns 3.
MEDIA_RUN_TO=""; MEDIA_SOFT=0
media_run() { # <folder> <code> [args...]
  local folder="$1" code="$2" rc=0
  shift 2
  [ -n "$SVC_OWNERS" ] || svc_prepare
  (
    if [ -n "$MEDIA_RUN_TO" ]; then media_enter "$MEDIA_RUN_TO" || exit "$(( $? == 1 ? 6 : 3 ))"; exec 5<.; fi
    media_enter "$folder" || exit
    exec ${SVC_AS[@]+"${SVC_AS[@]}"} env -i PATH="$PATH" LC_ALL=C bash --noprofile --norc -c "set -u; umask 077; $code" media_run "$@"
  ) || rc=$?
  [ "$rc" != 3 ] || [ "$MEDIA_SOFT" = 1 ] || exit 3
  return "$rc"
}

# Has <folder> a media file (anything but the above, and folders)?
media_has_files() { # <folder>
  [ -n "$(media_run "$1" 'find . -mindepth 1 \( '"$(media_prune_expr)"' \) -prune -o ! -type d -print -quit 2>/dev/null' || true)" ]
}
# What is not media, at the top of a media folder, as find's expression
# (relative to the folder: ./<name>).
media_prune_expr() {
  local n out=""
  for n in "$MEDIA_MARKER_NAME" "$MEDIA_RETIRED_NAME" lost+found .snapshot '#recycle' @eaDir '.restore.*' '.before-restore-*' '.eigenmatrix-new.*'; do
    out+="-path $(printf '%q' "./$n") -o "
  done
  printf '%s-false' "$out"
}
# Is <folder> empty, but for a file system's lost+found (or not there)?
media_dir_empty() { [ -z "$(media_run "$1" 'find . -mindepth 1 -maxdepth 1 ! -name lost+found -print -quit 2>/dev/null' || true)" ]; }
# Does <folder> hold only what a media store holds?
media_looks_like_store() { # <folder>
  local n
  while IFS= read -r -d '' n; do
    n="${n#./}"
    case " $MEDIA_PARTS " in *" $n "*) continue ;; esac
    media_not_media "$n" || return 1
  done < <(media_run "$1" 'find . -mindepth 1 -maxdepth 1 -print0 2>/dev/null' || true)
  return 0
}

# The size of a folder's media: "<bytes> <files> <entries>": the regular
# files and their bytes (what a copy is checked by: a folder's own size
# differs between file systems, and empty folders do not matter), and every
# file, folder and link (the inodes a copy takes). "0 0 0" when it is not
# there.
media_tree_size() { # <folder>
  local out
  out="$(media_run "$1" 'find . -mindepth 1 \( '"$(media_prune_expr)"' \) -prune -o -printf "%y %s\n" 2>/dev/null' || true)"
  awk '$1 == "f" { b += $2; f++ } NF { n++ } END { printf "%d %d %d\n", b, f, n }' <<<"$out"
}
# Its regular files, "<size> <path>" a line, sorted (for comparing two copies).
media_file_list() { # <folder>
  media_run "$1" 'find . -mindepth 1 \( '"$(media_prune_expr)"' \) -prune -o -type f -printf "%s %P\n" 2>/dev/null | LC_ALL=C sort' || true
}

# A file of eigenmatrix's at the top of a media folder (the mark, the
# tombstone), read as RUN_UID, never through a link, with control
# characters made visible; nothing when there is none.
media_file_read() { # <folder> <name>
  media_run "$1" '[ ! -L "$1" ] && [ -f "$1" ] && cat -v -- "$1"' "$2" || true
}
# Is there such a file (a regular file, not a link)?
media_file_there() { media_run "$1" '[ ! -L "$1" ] && [ -f "$1" ]' "$2"; } # <folder> <name>
# One written as RUN_UID: a new file (mktemp, made only by it), checked through
# its descriptor, then renamed over the name (a link there is replaced, never
# followed). Its content on standard input.
media_file_write() { # <folder> <name>
  media_run "$1" '
    t="$(mktemp ./.eigenmatrix-new.XXXXXX)" || { echo "cannot write in this folder" >&2; exit 4; }
    trap "rm -f -- \"\$t\"" EXIT
    exec 4<>"$t" || exit 4
    [ "$(readlink /proc/self/fd/4)" = "$(readlink /proc/self/cwd)/${t#./}" ] && [ -f /proc/self/fd/4 ] \
      && [ "$(stat -L -c %u:%h /proc/self/fd/4)" = "$(id -u):1" ] || { echo "$t was replaced while it was written" >&2; exit 4; }
    cat >&4 && chmod 600 /proc/self/fd/4 && exec 4>&- && mv -fT -- "$t" "$1" || exit 4
    trap - EXIT' "$2"
}
media_file_rm() { media_run "$1" 'rm -f -- "$1"' "$2"; } # <folder> <name>

media_marker() { echo "$MEDIA_DIR/$MEDIA_MARKER_NAME"; }
media_marker_get() { # <KEY> [<folder>]
  media_file_read "${2:-$MEDIA_DIR}" "$MEDIA_MARKER_NAME" | sed -n "s/^$1=//p" | head -1
}
# The mark, written when it is missing or says something else (the signing
# key made anew: stamp_put). Only for a folder outside DATA_DIR, as RUN_UID.
media_marker_put() {
  [ "$MEDIA_SEPARATE" = 1 ] && [ -d "$MEDIA_DIR" ] || return 0
  local key="" text
  [ ! -f "$SECRETS_DIR/signing.key" ] || key="$(signing_key_print "$SECRETS_DIR/signing.key" 2>/dev/null)" || key=""
  [ -n "$key" ] || key="$(stamp_get SIGNING_KEY)"
  text="# The media store of the Matrix server $MATRIX_SERVER_NAME, written by eigenmatrix: it
# refuses to use this folder for another server, and an empty folder in its place
# (a disk that is not mounted). Not a secret. See docs/storage.md.
SERVER_NAME=$MATRIX_SERVER_NAME
SIGNING_KEY=$key"
  [ "$text" != "$(media_file_read "$MEDIA_DIR" "$MEDIA_MARKER_NAME")" ] || return 0
  printf '%s\n' "$text" | media_file_write "$MEDIA_DIR" "$MEDIA_MARKER_NAME" \
    || die "could not write the mark $(media_marker) (as $RUN_UID:$RUN_GID)"
}
# Whose is the mark in <folder>? Nothing (and 1) when it is this server's,
# or there is none; else what it names.
media_foreign() { # <folder>
  local text name key mine
  text="$(media_file_read "$1" "$MEDIA_MARKER_NAME")"
  [ -n "$text" ] || return 1
  name="$(sed -n 's/^SERVER_NAME=//p' <<<"$text" | head -1)"; key="$(sed -n 's/^SIGNING_KEY=//p' <<<"$text" | head -1)"; mine="$(stamp_get SIGNING_KEY)"
  if [ "$name" != "$MATRIX_SERVER_NAME" ] || { [ -n "$key" ] && [ -n "$mine" ] && [ "$key" != "$mine" ] && [ "$key" != "$(stamp_get NEXT_SIGNING_KEY)" ]; }; then
    echo "the server ${name:-?}${key:+ with the signing key ${key%% *}}"
    return 0
  fi
  return 1
}

# A place a move left: its tombstone, what it says.
media_retired_get() { media_file_read "$1" "$MEDIA_RETIRED_NAME" | sed -n "s/^$2=//p" | head -1; } # <folder> <KEY>
media_retired() { media_file_there "$1" "$MEDIA_RETIRED_NAME"; } # <folder>: is it an old copy?
# The old copies moves left that are still there (their tombstone in place).
media_retired_places() {
  local p
  [ -f "$DATA_DIR/$MEDIA_RETIRED_LIST" ] || return 0
  while IFS= read -r p; do
    [ -n "$p" ] && st_cmd test -d "$p" && MEDIA_SOFT=1 media_retired "$p" && echo "$p"
  done < "$DATA_DIR/$MEDIA_RETIRED_LIST" | awk '!seen[$0]++'
}
# <from> retired once the media is in <to>: listed first (so that a cut
# short here leaves it known), then the tombstone written and the mark
# removed, as RUN_UID. Safe to run again.
media_retire() { # <from> <to>
  media_retired_list_put "$( { media_retired_places; echo "$1"; } | awk '!seen[$0]++')"
  media_retired "$1" || printf '# An old copy of the media of the Matrix server %s, left here by\n# eigenmatrix media move: eigenmatrix refuses it as MEDIA_DIR. Delete it with\n# eigenmatrix media delete-old. Not a secret.\nSERVER_NAME=%s\nMOVED_TO=%s\nMOVED_AT=%s\n' \
      "$MATRIX_SERVER_NAME" "$MATRIX_SERVER_NAME" "$2" "$(utc_now)" | media_file_write "$1" "$MEDIA_RETIRED_NAME" \
    || die "could not write $1/$MEDIA_RETIRED_NAME (which marks the old copy as old); run 'eigenmatrix media move' again"
  media_file_rm "$1" "$MEDIA_MARKER_NAME" || die "could not remove the mark in $1; run 'eigenmatrix media move' again"
}
media_retired_list_put() { # <places, one a line>
  if [ -n "$1" ]; then printf '%s\n' "$1" | write_file "$DATA_DIR/$MEDIA_RETIRED_LIST"
  else rm -f -- "$DATA_DIR/$MEDIA_RETIRED_LIST"; fi
}

# The folder ready for the homeserver (render_synapse): DATA_DIR's own made
# as any service folder; one outside DATA_DIR is never made (media_guard
# has refused a missing one) and must be RUN_UID's (media_enter); it gets
# mode 700 and the mark, as RUN_UID.
media_prepare() {
  if [ "$MEDIA_SEPARATE" = 0 ]; then ensure_dir "$MEDIA_DIR"; return 0; fi
  [ -d "$MEDIA_DIR" ] || die "MEDIA_DIR ($MEDIA_DIR) is not there; eigenmatrix does not make it (see $MEDIA_HELP)"
  media_owner_check "$MEDIA_DIR"
  media_run "$MEDIA_DIR" '[ "$(stat -c %a .)" = 700 ] || chmod 700 .' || die "could not give $MEDIA_DIR mode 700"
  media_marker_put
}

# Where the stamp says the media is: MEDIA_DIR= in it, else DATA_DIR's own
# folder; nothing without a stamp (no server has run with these settings).
media_stamp_place() {
  [ -f "$STAMP_FILE" ] || return 0
  local m; m="$(stamp_get MEDIA_DIR)"
  echo "${m:-$DATA_DIR/$MEDIA_DEFAULT_REL}"
}
# The stamp pointed at <place> (MEDIA_DIR= for one outside DATA_DIR, no
# line for DATA_DIR's own), without the signing key: a move switches the
# place before anything starts.
media_stamp_set() { # <place>
  [ -f "$STAMP_FILE" ] || return 0
  local text
  text="$(grep -v '^MEDIA_DIR=' "$STAMP_FILE")"
  if media_outside "$1"; then text="$(printf '%s\n' "$text" | sed "/^DATA_DIR=/a\\
MEDIA_DIR=$(printf '%s' "$1" | sed 's/[\\&]/\\&/g')")"; fi
  ( umask 077; printf '%s\n' "$text" > "$STAMP_FILE.new" && mv -f -- "$STAMP_FILE.new" "$STAMP_FILE" ) \
    || { rm -f -- "$STAMP_FILE.new"; die "could not write $STAMP_FILE; run 'eigenmatrix media move' again"; }
}

media_foreign_die() { # <folder> <what it names>
  die "the media in $1 is not this server's: its mark ($1/$MEDIA_MARKER_NAME) names $2, and this is $MATRIX_SERVER_NAME. Nothing was created, changed or started.
  - If MEDIA_DIR was changed by mistake, or another disk is mounted in its place, set it right and run this again.
  - If this folder is to hold this server's media from now on, empty it (or delete the mark if it holds this server's media) and run this again.
  See $MEDIA_HELP"
}

media_retired_die() { # <folder> <what names it>
  die "$2 ($1) is an old copy of the media, which a move left there on $(media_retired_get "$1" MOVED_AT); the media is in $(media_retired_get "$1" MOVED_TO). Nothing was created, changed or started.
  - Set MEDIA_DIR to where the media is (empty for DATA_DIR's own folder).
  - To move the media back here: delete the old copy first ('eigenmatrix media delete-old $(printf '%q' "$1")'), then 'eigenmatrix media move'.
  See docs/storage.md#moving-the-media"
}
# The old copies moves left that are still there (their tombstone in place).

# The mount wording, for a place this server kept its media in.
media_unmounted_die() { # <label and folder> <what is wrong> <more lines>
  die "this server's media is not there: is the disk, pool or share it is on mounted (on Unraid: is the array started)? Nothing was created, changed or started.
  $1 $2, but the server ${MATRIX_SERVER_NAME} kept its media there before ($STAMP_FILE).
  - Mount it, then run this again.$3
  See $MEDIA_HELP"
}

# Before a command that may start the homeserver or read its media (main,
# holding the lock): the media is where the settings say, and it is this
# server's. Refused, before anything is written:
#   - a media move cut short (MEDIA_MOVING_NAME in DATA_DIR);
#   - a media folder that is a link, or not RUN_UID's (media_enter);
#   - a MEDIA_DIR (or DATA_DIR's own folder) that a move left: an old copy;
#   - MEDIA_DIR outside DATA_DIR that is not there, empty or without its
#     mark once this server has used it, or another server's;
#   - MEDIA_DIR changed while the media is still in the place the stamp
#     names, whatever the new place holds, or while that place, on a disk
#     of its own, is not mounted.
media_guard() {
  local cur="$MEDIA_DIR" was what="" who moving="$DATA_DIR/$MEDIA_MOVING_NAME" label=MEDIA_DIR p
  if [ -f "$moving" ]; then
    die "a move of the media was cut short ($(sed -n 's/^from=//p' "$moving" | cat -v) to $(sed -n 's/^to=//p' "$moving" | cat -v)): run 'eigenmatrix media move' again to finish it. Nothing was created, changed or started. See docs/storage.md#moving-the-media"
  fi
  [ "$MEDIA_SEPARATE" = 1 ] || label="DATA_DIR's own media folder"
  was="$(media_stamp_place)"
  # (A folder that is a link or of another user is refused here, by media_run.)
  for p in "$cur" ${was:+"$was"}; do [ ! -d "$p" ] && [ ! -L "$p" ] || media_run "$p" true || true; done
  ! media_retired "$cur" || media_retired_die "$cur" "$label"
  if [ "$MEDIA_SEPARATE" = 1 ]; then
    if who="$(media_foreign "$cur")"; then media_foreign_die "$cur" "$who"
    elif media_file_there "$cur" "$MEDIA_MARKER_NAME"; then :
    elif [ ! -d "$cur" ]; then what="is not there"
    elif [ "$was" = "$cur" ]; then
      if media_dir_empty "$cur"; then what="is empty"; else what="has no mark ($MEDIA_MARKER_NAME) of this server in it"; fi
    elif ! media_dir_empty "$cur" && ! media_looks_like_store "$cur"; then
      die "MEDIA_DIR ($cur) holds files that are not a media store, and no mark of this server: eigenmatrix uses an empty folder, or one with a media store in it. Choose another folder, or empty this one. Nothing was created, changed or started"
    fi
    if [ -n "$what" ]; then
      [ "$was" != "$cur" ] || media_unmounted_die "MEDIA_DIR ($cur, set in $CONFIG_FILE)" "$what" "
  - If the media is lost: restore a backup ('eigenmatrix restore <archive> --force')."
      die "MEDIA_DIR ($cur, set in $CONFIG_FILE) is not there: is the disk, pool or share it is on mounted? eigenmatrix does not make it, so that a disk that is not mounted is never taken for an empty folder: make the folder (or mount its disk), then run this again. Nothing was created, changed or started. See $MEDIA_HELP"
    fi
  fi
  # MEDIA_DIR changed: the place the stamp names still holds the media (or,
  # on a disk of its own, is not mounted). A tombstone there means a move
  # has finished with it.
  [ -n "$was" ] && [ "$was" != "$cur" ] || return 0
  ! media_retired "$was" || return 0
  if media_outside "$was" && { [ ! -d "$was" ] || ! media_file_there "$was" "$MEDIA_MARKER_NAME"; }; then
    media_unmounted_die "The media's folder ($was)" "$([ -d "$was" ] && echo "has no mark of this server" || echo "is not there")" "
  - Then 'eigenmatrix media move' moves the media to MEDIA_DIR ($cur), or set MEDIA_DIR back.
  - If that media is lost for good: restore a backup into this MEDIA_DIR ('eigenmatrix restore <archive> --force'),
    or, if MEDIA_DIR holds a copy of it from elsewhere, 'eigenmatrix media adopt --old-lost'."
  fi
  [ -d "$was" ] && media_has_files "$was" || return 0
  if [ -d "$cur" ] && media_has_files "$cur"; then
    die "the media is in $was, and MEDIA_DIR names $cur, which holds media too: eigenmatrix does not choose between them. Nothing was created, changed or started.
  - To keep using $was: set MEDIA_DIR back in $CONFIG_FILE.
  - If $cur is a complete copy you made yourself: 'eigenmatrix media adopt' takes it (and marks $was as an old copy).
  - 'eigenmatrix media move' moves the media into a folder that holds none.
  See docs/storage.md#moving-the-media"
  fi
  die "the media is in $was, but MEDIA_DIR names $cur$([ "$MEDIA_SEPARATE" = 1 ] || echo " (DATA_DIR's own folder)"), which has none. Nothing was created, changed or started.
  - To move it there: 'eigenmatrix media move' (the homeserver is stopped while it copies).
  - Or set MEDIA_DIR back in $CONFIG_FILE.
  See docs/storage.md#moving-the-media"
}

# --------------------------------------------------------------- free space ----
#
# A backup, a restore, update's backup and a media move need room: each adds
# what it will write to a plan (space_plan_add: a path, bytes, entries), per
# file system, and checks it before anything stops (space_plan_check). A
# shortfall is refused, saying how much is needed and how much is free, and
# where; --force-space goes ahead anyway, saying so. df -Pk and df -Pi are
# read for each, and every look at a path is bounded (st_cmd, as in doctor:
# a network share that does not answer is "cannot tell", never a hang); a
# file system that reports no inodes at all (some do: btrfs, ZFS, network
# shares) has no inode limit that can be checked, which is not taken for
# "full".
SPACE_FORCE=0
SPACE_NEED_MSG=""
# The nearest folder of <path> that exists (df needs one).
space_where() { # <path>
  local p="$1"
  while [ "$p" != / ] && ! st_cmd test -e "$p"; do p="$(dirname -- "$p")"; done
  echo "$p"
}
# The device of <path>'s file system (or of the nearest folder that exists).
space_dev() { st_cmd stat -L -c %d -- "$(space_where "$1")"; } # <path>
# df's numbers for the file system of <path>: "<total> <free> <mount point>",
# in KiB (k) or inodes (i).
space_df() { # <k|i> <path>
  local out
  out="$(st_cmd df -P"$1" -- "$(space_where "$2")" | awk 'NR == 2 { m = $6; for (i = 7; i <= NF; i++) m = m " " $i; print $2, $4, m }')" || return 1
  [[ $out =~ ^[0-9]+\ [0-9]+\ / ]] || return 1
  echo "$out"
}
# A size for messages: 1.5 GB and the like (1024-based, as df -h).
space_human() { # <bytes>
  awk -v b="$1" 'BEGIN { split("bytes KB MB GB TB PB", u, " "); i = 1; while (b >= 1024 && i < 6) { b /= 1024; i++ }
    if (i == 1) printf "%d %s\n", b, u[i]; else printf "%.1f %s\n", b, u[i] }'
}
# Is there room on <path>'s file system for <bytes> (and <entries>)? Yes when
# df cannot tell. No: SPACE_NEED_MSG says what is short.
space_need() { # <path> <bytes> [<entries>]
  local total="" free="" mnt="" need ins="${3:-0}"
  SPACE_NEED_MSG=""
  read -r total free mnt < <(space_df k "$1" || true) || true
  [ -n "${free:-}" ] || return 0
  need=$(( ($2 + 1023) / 1024 ))
  if [ "$need" -gt "$free" ]; then
    SPACE_NEED_MSG="$(space_human $((need * 1024))) needed on the file system mounted at $mnt (for $1), $(space_human $((free * 1024))) free"
    return 1
  fi
  [ "$ins" -gt 0 ] || return 0
  read -r total free mnt < <(space_df i "$1" || true) || true
  [ -n "${free:-}" ] && [ "${total:-0}" -gt 0 ] || return 0
  if [ "$ins" -gt "$free" ]; then
    SPACE_NEED_MSG="$ins files and folders to be written on the file system mounted at $mnt (for $1), room for $free more (inodes)"
    return 1
  fi
}
# The plan: per file system (its device), the first path, bytes and entries.
declare -A SPACE_PATH=() SPACE_BYTES=() SPACE_ENTRIES=()
space_plan_add() { # <path> <bytes> [<entries>]
  local dev; dev="$(space_dev "$1")" || return 0
  [ -n "${SPACE_PATH[$dev]:-}" ] || { SPACE_PATH[$dev]="$1"; SPACE_BYTES[$dev]=0; SPACE_ENTRIES[$dev]=0; }
  SPACE_BYTES[$dev]=$(( SPACE_BYTES[$dev] + $2 )); SPACE_ENTRIES[$dev]=$(( SPACE_ENTRIES[$dev] + ${3:-0} ))
}
space_plan_check() { # <what is refused> <how the need was worked out>
  local dev short=""
  for dev in "${!SPACE_PATH[@]}"; do
    space_need "${SPACE_PATH[$dev]}" "${SPACE_BYTES[$dev]}" "${SPACE_ENTRIES[$dev]}" || short+=$'\n'"  - $SPACE_NEED_MSG"
  done
  SPACE_PATH=(); SPACE_BYTES=(); SPACE_ENTRIES=()
  [ -n "$short" ] || return 0
  if [ "$SPACE_FORCE" = 1 ]; then
    warn "not enough free space for $1 ($2):$short
  Going on all the same (--force-space): a file system that fills up half way fails it, and leaves what it wrote until then"
    return 0
  fi
  die "not enough free space for $1 ($2):$short
  Nothing was stopped or changed. Make room (docs/storage.md#free-space), or run it again with --force-space to go ahead all the same"
}
# up: a file system of DATA_DIR or MEDIA_DIR under DISK_FAIL_PERCENT is said
# loudly; up starts all the same (a full disk is a reason to make room, not
# to leave the server down).
space_up_warn() {
  local p total="" free="" mnt="" seen=" " dev
  for p in "$DATA_DIR" "$MEDIA_DIR"; do
    dev="$(space_dev "$p")" || continue
    case "$seen" in *" $dev "*) continue ;; esac; seen="$seen$dev "
    read -r total free mnt < <(space_df k "$p" || true) || true
    [ -n "${free:-}" ] && [ "${total:-0}" -gt 0 ] || continue
    [ $(( free * 100 / total )) -lt "$((10#$DISK_FAIL_PERCENT))" ] || continue
    warn "the file system of $p (at $mnt) has $(( free * 100 / total ))% free, $(space_human $((free * 1024))): under DISK_FAIL_PERCENT ($((10#$DISK_FAIL_PERCENT))%). The database, uploads and backups may fail any moment: make room (docs/storage.md#free-space)"
  done
}

# ------------------------------------------------------- media commands ----

MEDIA_USAGE="usage: eigenmatrix media                              where the media is, how much there is, old copies
       eigenmatrix media move [--delete-old] [--force-space] [--accept-target]
                                              move it to where MEDIA_DIR names (after changing it)
       eigenmatrix media adopt [--yes] [--old-lost]
                                              take the media you copied into MEDIA_DIR yourself
       eigenmatrix media delete-old [<folder>] [--yes]
                                              delete an old copy a move left
       eigenmatrix media delete-old --set-aside [--yes]
                                              delete what restores set aside in the media folders
       eigenmatrix media purge-remote <days>  delete the copies of other servers' media not used for <days> days
       eigenmatrix media list --user <user> | --room <room_id> [--limit <n>] [--json]
                                              list media uploaded by a user or referenced in a room
       eigenmatrix media quarantine <server>/<media_id> | --room <room_id> | --user <user>
                                              quarantine one media item, or all media of a room or user
       eigenmatrix media unquarantine <server>/<media_id>
                                              remove quarantine from a media item
       eigenmatrix media protect <media_id> | unprotect <media_id>
                                              mark or unmark local media as safe from quarantine
       eigenmatrix media delete <server>/<media_id> [--yes]
                                              permanently delete a media item via the Synapse admin API"
# How long 'media' counts the files of one folder before it says "more than".
MEDIA_COUNT_TIMEOUT=30

cmd_media() {
  local sub="${1:-}"; [ $# -eq 0 ] || shift
  case "$sub" in
    -h|--help|help) echo "$MEDIA_USAGE"; return 0 ;;
  esac
  hs_require_rest_admin media
  case "$sub" in
    ""|show) [ $# -eq 0 ] || die "$MEDIA_USAGE"; media_show ;;
    move) media_move "$@" ;;
    adopt) media_adopt "$@" ;;
    delete-old) media_delete_old "$@" ;;
    purge-remote) media_purge_remote "$@" ;;
    list) media_list "$@" ;;
    quarantine) media_quarantine "$@" ;;
    unquarantine) media_unquarantine "$@" ;;
    protect|unprotect) media_protect "$sub" "$@" ;;
    delete) media_delete "$@" ;;
    *) die "$MEDIA_USAGE" ;;
  esac
}

# The media's size per part of the store, counted (as RUN_UID) for at most
# <seconds>: lines "<part> <bytes> <files>", then "complete" or "cut".
media_count() { # <folder> <seconds>
  local out
  out="$(MEDIA_SOFT=1 media_run "$1" 'set +o pipefail
    timeout -k 1 "$1" find . -mindepth 1 \( '"$(media_prune_expr)"' \) -prune -o ! -type d -printf "%s %P\n" 2>/dev/null \
      | awk "{ split(\$2, p, \"/\"); b[p[1]] += \$1; n[p[1]]++ } END { for (k in b) print k, b[k], n[k] }"
    case "${PIPESTATUS[0]}" in 124|137) echo cut ;; *) echo complete ;; esac' "$2" || true)"
  printf '%s\n' "$out"
}
# The size of a whole folder in a media folder (or of the folder itself:
# .), counted as RUN_UID for at most MEDIA_COUNT_TIMEOUT seconds: "<size>",
# or "more than <size>".
media_folder_size() { # <media folder> [<name in it>]
  local out b
  out="$(MEDIA_SOFT=1 media_run "$1" 'set +o pipefail
    [ ! -L "$2" ] || { echo "0 complete"; exit 0; }
    b="$(timeout -k 1 "$1" find "$2" -mindepth 1 ! -type d -printf "%s\n" 2>/dev/null | awk "{ b += \$1 } END { printf \"%d\", b }")"
    case "${PIPESTATUS[0]}" in 124|137) echo "${b:-0} cut" ;; *) echo "${b:-0} complete" ;; esac' "$MEDIA_COUNT_TIMEOUT" "${2:-.}" || true)"
  b="${out%% *}"; [[ $b =~ ^[0-9]+$ ]] || b=0
  case "$out" in *cut) echo "more than $(space_human "$b")" ;; *) space_human "$b" ;; esac
}
# What restores set aside, or left half unpacked, in a media folder: one
# name a line.
media_set_aside() { # <folder>
  MEDIA_SOFT=1 media_run "$1" 'find . -mindepth 1 -maxdepth 1 \( -name ".before-restore-*" -o -name ".restore.*" \) -printf "%P\n" 2>/dev/null' || true
}

# 'eigenmatrix media': where it is, the file system under it, its size
# (local uploads, copies of other servers' media, link previews), how long
# the copies are kept, and the old copies moves left and what restores set
# aside, with their sizes.
media_show() {
  local total="" free="" mnt="" line part b n cut=0 kind p
  declare -A mb=() mn=()
  if [ "$MEDIA_SEPARATE" = 1 ]; then kind="MEDIA_DIR, outside DATA_DIR"; else kind="in DATA_DIR"; fi
  echo "Media: $MEDIA_DIR ($kind)"
  if ! st_cmd test -d "$MEDIA_DIR"; then
    echo "  not there$([ "$MEDIA_SEPARATE" = 0 ] || echo ": is its disk mounted?")"
    return 0
  fi
  read -r total free mnt < <(space_df k "$MEDIA_DIR" || true) || true
  [ -z "$free" ] || echo "  file system: $mnt, $(space_human $((total * 1024))), $(space_human $((free * 1024))) free"
  for part in local remote preview other; do mb[$part]=0; mn[$part]=0; done
  while read -r line; do
    case "$line" in
      cut) cut=1; continue ;; complete|"") continue ;;
    esac
    read -r part b n <<<"$line"
    case "$part" in
      local_content|local_thumbnails) part=local ;;
      remote_content|remote_thumbnail) part=remote ;;
      url_cache|url_cache_thumbnails) part=preview ;;
      *) part=other ;;
    esac
    mb[$part]=$(( mb[$part] + b )); mn[$part]=$(( mn[$part] + n ))
  done < <(media_count "$MEDIA_DIR" "$MEDIA_COUNT_TIMEOUT")
  local more=""; [ "$cut" = 0 ] || more="more than "
  b=$(( mb[local] + mb[remote] + mb[preview] + mb[other] )); n=$(( mn[local] + mn[remote] + mn[preview] + mn[other] ))
  echo "  in all: $more$(space_human "$b") in $more$n files"
  echo "    uploaded here:                    $(space_human "${mb[local]}") in ${mn[local]} files (with their thumbnails)"
  echo "    copies of other servers' media:   $(space_human "${mb[remote]}") in ${mn[remote]} files (with their thumbnails)"
  echo "    link previews:                    $(space_human "${mb[preview]}") in ${mn[preview]} files"
  [ "${mn[other]}" = 0 ] || echo "    other files:                      $(space_human "${mb[other]}") in ${mn[other]} files"
  [ "$cut" = 0 ] || echo "  (counting stopped after $MEDIA_COUNT_TIMEOUT seconds: there is more than this)"
  if [ -n "$REMOTE_MEDIA_KEEP_DAYS" ]; then
    echo "  copies of other servers' media not used for $((10#$REMOTE_MEDIA_KEEP_DAYS)) days are deleted by the homeserver (REMOTE_MEDIA_KEEP_DAYS)"
  else
    echo "  copies of other servers' media are kept (REMOTE_MEDIA_KEEP_DAYS is empty); 'eigenmatrix media purge-remote <days>' deletes old ones once"
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    echo "  an old copy a move left: $p ($(media_folder_size "$p"), moved to $(media_retired_get "$p" MOVED_TO) on $(media_retired_get "$p" MOVED_AT)); 'eigenmatrix media delete-old' deletes it"
  done < <(media_retired_places)
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    echo "  set aside by a restore: $MEDIA_DIR/$(printf '%s' "$p" | cat -v) ($(media_folder_size "$MEDIA_DIR" "$p")); 'eigenmatrix media delete-old --set-aside' deletes it"
  done < <(media_set_aside "$MEDIA_DIR")
}

# 'eigenmatrix media purge-remote <days>': the homeserver deletes its copies
# of other servers' media that nobody here opened for <days> days (its
# admin API, once), and says how many; eigenmatrix says what that freed.
media_purge_remote() {
  [ $# -eq 1 ] && [[ $1 =~ ^[0-9]{1,5}$ ]] && (( 10#$1 <= 36500 )) || die "$MEDIA_USAGE (days: 0 to 36500)"
  local days=$((10#$1)) ts before after deleted
  check_tools; require_init
  admin_token
  before="$(media_remote_bytes)"
  ts=$(( ($(date +%s) - days * 86400) * 1000 ))
  [ "$ts" -gt 0 ] || die "$days days ago is before 1970; give fewer days"
  info "asking the homeserver to delete its copies of other servers' media not used for $days days"
  deleted="$(api purge-remote "$ts")"
  after="$(media_remote_bytes)"
  info "deleted $deleted cached file(s); the copies of other servers' media took $(space_human "$before") and take $(space_human "$after") now (freed $(space_human $(( before > after ? before - after : 0 ))))"
}
media_remote_bytes() {
  local s=0 line b
  while read -r line; do
    case "$line" in remote_content\ *|remote_thumbnail\ *) read -r _ b _ <<<"$line"; s=$((s + b)) ;; esac
  done < <(media_count "$MEDIA_DIR" "$MEDIA_COUNT_TIMEOUT")
  echo "$s"
}

media_list() {
  local scope="" target="" limit=100 out
  while [ $# -gt 0 ]; do
    case "$1" in
      --user) [ $# -ge 2 ] || die "$MEDIA_USAGE"; [ -z "$scope" ] || die "give only one of --user or --room"; scope=user; target="$2"; shift 2 ;;
      --room) [ $# -ge 2 ] || die "$MEDIA_USAGE"; [ -z "$scope" ] || die "give only one of --user or --room"; scope=room; target="$2"; shift 2 ;;
      --limit) [ $# -ge 2 ] || die "$MEDIA_USAGE"; limit="$2"; shift 2 ;;
      --json) shift ;;
      -h|--help) echo "$MEDIA_USAGE"; return 0 ;;
      *) die "$MEDIA_USAGE" ;;
    esac
  done
  [ -n "$scope" ] || die "media list requires --user <user> or --room <room_id>"
  validate_limit "$limit"
  if [ "$scope" = user ]; then
    parse_user "$target"
    target="$USER_ID"
  else
    validate_room_id "$target"
  fi
  check_tools; require_init; admin_token
  out="$(api media-list "$scope" "$target" "$limit" "$JSON_OUT")"
  if [ "$JSON_OUT" = 1 ]; then
    json_write_masked "$out"
  else
    printf '%s\n' "$out" | secret_mask
  fi
}

media_quarantine() {
  local kind="" arg1="" arg2="" out n
  while [ $# -gt 0 ]; do
    case "$1" in
      --room) [ $# -ge 2 ] || die "$MEDIA_USAGE"; [ -z "$kind" ] || die "give only one target for media quarantine"; kind=room; arg1="$2"; shift 2 ;;
      --user) [ $# -ge 2 ] || die "$MEDIA_USAGE"; [ -z "$kind" ] || die "give only one target for media quarantine"; kind=user; arg1="$2"; shift 2 ;;
      -h|--help) echo "$MEDIA_USAGE"; return 0 ;;
      -*) die "$MEDIA_USAGE" ;;
      *) [ -z "$kind" ] || die "give only one target for media quarantine"; kind=item; arg1="$1"; shift ;;
    esac
  done
  [ -n "$kind" ] || die "media quarantine requires <server>/<media_id>, --room <room_id>, or --user <user>"
  case "$kind" in
    item) validate_media_ref "$arg1"; arg1="$MEDIA_REF_SERVER"; arg2="$MEDIA_REF_ID" ;;
    room) validate_room_id "$arg1" ;;
    user) parse_user "$arg1"; arg1="$USER_ID" ;;
  esac
  check_tools; require_init; admin_token
  if [ "$kind" = item ]; then
    out="$(api media-quarantine item "$arg1" "$arg2")"
    info "quarantined media $arg1/$arg2"
  else
    out="$(api media-quarantine "$kind" "$arg1")"
    n="${out#*$'\t'}"
    info "quarantined ${n:-0} media item(s) for $kind $arg1"
  fi
}

media_unquarantine() {
  [ $# -eq 1 ] && [ "${1#-}" = "$1" ] || die "$MEDIA_USAGE"
  validate_media_ref "$1"
  check_tools; require_init; admin_token
  api media-unquarantine "$MEDIA_REF_SERVER" "$MEDIA_REF_ID" >/dev/null
  info "removed quarantine from $MEDIA_REF_SERVER/$MEDIA_REF_ID"
}

media_protect() { # protect|unprotect <media_id>
  local op="$1"; shift
  [ $# -eq 1 ] && [ "${1#-}" = "$1" ] || die "$MEDIA_USAGE"
  validate_media_id "$1"
  check_tools; require_init; admin_token
  api media-protect "$op" "$1" >/dev/null
  if [ "$op" = protect ]; then
    info "protected media $1 from quarantine"
  else
    info "removed quarantine protection from media $1"
  fi
}

media_delete() {
  local ref="" yes=0 a out
  for a in "$@"; do
    case "$a" in
      --yes) yes=1 ;;
      -h|--help) echo "$MEDIA_USAGE"; return 0 ;;
      -*) die "$MEDIA_USAGE" ;;
      *) [ -z "$ref" ] || die "$MEDIA_USAGE"; ref="$a" ;;
    esac
  done
  [ -n "$ref" ] || die "media delete requires <server>/<media_id>"
  validate_media_ref "$ref"
  check_tools; require_init; admin_token
  confirm "Permanently delete media $MEDIA_REF_SERVER/$MEDIA_REF_ID? Type $MEDIA_REF_ID to confirm:" "$MEDIA_REF_ID" "$yes"
  out="$(api media-delete "$MEDIA_REF_SERVER" "$MEDIA_REF_ID")"
  [ "$out" != missing ] || die "media '$MEDIA_REF_SERVER/$MEDIA_REF_ID' was not found"
  info "deleted media $MEDIA_REF_SERVER/$MEDIA_REF_ID (removed ${out#*$'\t'} item(s))"
}

# The media's files copied from <from> to <to>, as RUN_UID: in <from>
# (media_run), with <to> open on descriptor 5, one top-level entry at a
# time, skipping what is not media (media_not_media). Modes, times and links
# kept (a link is copied as a link, never followed); the copy is the
# services' user's as it is made, nothing is given away afterwards. A
# second run copies again over what is there.
media_copy() { # <from> <to>
  local skip="" n
  for n in "$MEDIA_MARKER_NAME" "$MEDIA_RETIRED_NAME" lost+found .snapshot '#recycle' @eaDir '.restore.*' '.before-restore-*' '.eigenmatrix-new.*'; do
    skip+=" ! -name $(printf '%q' "$n")"
  done
  MEDIA_RUN_TO="$2" media_run "$1" '
    find . -mindepth 1 -maxdepth 1'"$skip"' -print0 | while IFS= read -r -d "" e; do
      cp -dR --preserve=mode,timestamps,links -- "$e" /proc/self/fd/5/ || exit 1
    done' \
    || die "could not copy the media from $1 to $2 (see above); the media in $1 is untouched. Run 'eigenmatrix media move' again once the problem is fixed"
}

# Where the media is to go: MEDIA_DIR, there (a folder of its own is never
# made, DATA_DIR's own is made as a service folder), RUN_UID's.
media_target_ready() { # <to>
  if [ "$MEDIA_SEPARATE" = 1 ]; then
    [ -d "$1" ] || die "MEDIA_DIR ($1) is not there: make the folder (or mount its disk) first; eigenmatrix does not make it. Nothing was changed"
    media_owner_check "$1"
  else
    ensure_dir "$1"
  fi
  media_run "$1" true || die "cannot work in $1 as $RUN_UID:$RUN_GID"
}

# 'eigenmatrix media move': the media from where the stamp says it is (or
# where a move that was cut short took it from) to MEDIA_DIR. A recorded
# sequence, in DATA_DIR/media.moving (from=, to=, state=):
#   copying  the space checked, the homeserver stopped, the copy made
#            (again from the start, over what is there, on a second run)
#            and checked: its regular files, their number and bytes. When
#            the source lost files since a run was cut short (the
#            homeserver ran meanwhile), the target holds more: that is
#            said and taken; when it differs otherwise, --accept-target
#            takes it as it is, after showing how;
#   copied   the copy checked: the mark written in the new place, the old
#            place retired (listed, its tombstone, its mark gone), the stamp
#            pointed at the new place, media.moving removed. A run that
#            finds this state does only this, never copies again.
# Only then is the server started ('up'); the old copy is deleted only
# once the homeserver is ready on the new place, with --delete-old (or
# when asked at a terminal). Every command that starts the homeserver
# refuses while media.moving is there. All of it in the media folders as
# RUN_UID (media_run).
media_move() {
  local del=0 accept=0 a from to state="" moving="$DATA_DIR/$MEDIA_MOVING_NAME" bytes files entries have_b have_f have_n f_b f_f t_b t_f who
  for a in "$@"; do
    case "$a" in
      --delete-old) del=1 ;;
      --force-space) SPACE_FORCE=1 ;;
      --accept-target) accept=1 ;;
      *) die "$MEDIA_USAGE" ;;
    esac
  done
  [ "$accept" = 0 ] || [ "$del" = 0 ] || die "--accept-target takes a copy that lacks what the old place has; --delete-old would delete the old place, which may hold the only copy of it: give one of them, and delete the old copy later ('eigenmatrix media delete-old') once you have looked"
  check_tools; require_init
  to="$MEDIA_DIR"
  if [ -f "$moving" ]; then
    from="$(sed -n 's/^from=//p' "$moving" | head -1)"; a="$(sed -n 's/^to=//p' "$moving" | head -1)"; state="$(sed -n 's/^state=//p' "$moving" | head -1)"
    [ "$a" = "$to" ] || die "a move of the media to $a was cut short, but MEDIA_DIR names $to: set MEDIA_DIR to $a in $CONFIG_FILE and run 'eigenmatrix media move' again to finish it. Nothing was changed"
    info "going on with the move of the media from $from to $to, which was cut short ($state)"
  else
    [ "$accept" = 0 ] || die "--accept-target goes on with a move that was cut short; there is none"
    from="$(media_stamp_place)"
    [ -n "$from" ] || die "this server has not been started with these settings yet, so there is no media to move: 'eigenmatrix up' uses MEDIA_DIR as it is"
    [ "$from" != "$to" ] || die "the media is in $to already, where MEDIA_DIR names: there is nothing to move"
  fi
  if [ "$state" != copied ]; then
    # The source by the guard's rules: there, not a link, RUN_UID's, this
    # server's, not an old copy.
    if [ ! -d "$from" ] && [ ! -L "$from" ]; then media_unmounted_die "The media's folder ($from)" "is not there" " Nothing was moved."; fi
    media_run "$from" true || media_unmounted_die "The media's folder ($from)" "$([ -d "$from" ] && echo "is empty" || echo "is not there")" " Nothing was moved."
    if media_retired "$from"; then media_retired_die "$from" "The media's folder"
    elif media_outside "$from"; then
      if who="$(media_foreign "$from")"; then media_foreign_die "$from" "$who"; fi
      media_file_there "$from" "$MEDIA_MARKER_NAME" || media_unmounted_die "The media's folder ($from)" \
        "$(media_dir_empty "$from" && echo "is empty" || echo "has no mark ($MEDIA_MARKER_NAME) of this server in it")" " Nothing was moved."
    fi
    # The target: there, not a link, RUN_UID's, not this one by another path,
    # not another server's, not an old copy, no media yet.
    if path_inside "$to" "$from" || path_inside "$from" "$to"; then die "$from and $to are inside one another; the media cannot be moved between them. Nothing was changed"; fi
    if [ -d "$to" ] && [ "$(media_run "$from" 'stat -c %d:%i .')" = "$(media_run "$to" 'stat -c %d:%i .')" ]; then
      die "$from and $to are the same folder (by two paths); there is nothing to move. Nothing was changed"
    fi
    if [ "$MEDIA_SEPARATE" = 1 ] && [ ! -d "$to" ]; then
      die "MEDIA_DIR ($to) is not there: make the folder (or mount its disk) first; eigenmatrix does not make it. Nothing was changed"
    fi
    if [ -d "$to" ]; then
      [ "$MEDIA_SEPARATE" = 0 ] || media_owner_check "$to"
      media_run "$to" true || true
      if who="$(media_foreign "$to")"; then media_foreign_die "$to" "$who"; fi
      if media_retired "$to"; then
        die "$to holds an old copy of the media that a move left there on $(media_retired_get "$to" MOVED_AT). A move copies into a folder without media only: delete the old copy first ('eigenmatrix media delete-old $(printf '%q' "$to")'), then run this again. Nothing was changed"
      fi
      if [ "$state" != copying ] && media_has_files "$to"; then
        die "MEDIA_DIR ($to) holds media already; the move copies into a folder without media only. Empty it, or choose another one; if it is a complete copy you made yourself, 'eigenmatrix media adopt' takes it. Nothing was changed"
      fi
    fi
    # Room for what is not there yet (all of it, or what a move cut short
    # has not copied), with a block for each file and folder.
    read -r bytes files entries < <(media_tree_size "$from")
    have_b=0; have_f=0; have_n=0; [ ! -d "$to" ] || read -r have_b have_f have_n < <(media_tree_size "$to")
    a=$(( entries > have_n ? entries - have_n : 0 ))
    space_plan_add "$to" $(( (bytes > have_b ? bytes - have_b : 0) + a * 4096 )) "$a"
    space_plan_check "the move of the media to $to" "its size, $(space_human "$bytes") in $files files, $entries files and folders in all, and 4 KB for each"

    printf 'from=%s\nto=%s\nstate=copying\n' "$from" "$to" | write_file "$moving"
    local _mstop=()
    mapfile -t _mstop < <(running_synapse_containers)
    if [ "${#_mstop[@]}" -gt 0 ]; then
      info "stopping the homeserver and any running workers for the move"
      docker stop "${_mstop[@]}" >/dev/null 2>&1 || die "could not stop the homeserver; nothing was moved (run 'eigenmatrix media move' again)"
    fi
    media_target_ready "$to"
    info "copying $(space_human "$bytes") in $files files from $from to $to"
    media_copy "$from" "$to"
    read -r f_b f_f _ < <(media_tree_size "$from"); read -r t_b t_f _ < <(media_tree_size "$to")
    if [ "$f_b $f_f" != "$t_b $t_f" ]; then media_move_differs "$from" "$to" "$accept"; fi
    info "copied and compared: $t_f files, $(space_human "$t_b")"
    printf 'from=%s\nto=%s\nstate=copied\n' "$from" "$to" | write_file "$moving"
  fi
  # The switch, before anything starts: the new place marked, the old one
  # retired (also when a cut short left that half done), the stamp pointed
  # at the new place.
  media_marker_put
  [ ! -d "$from" ] || media_retire "$from" "$to"
  media_stamp_set "$to"
  rm -f -- "$moving"
  info "the media is in $to from now on; $from is an old copy"
  info "starting the server with the media in $to"
  cmd_up
  if [ "$del" = 0 ] && [ -t 0 ]; then
    local ans
    read -rp "Delete the old copy in $from ($(media_folder_size "$from"))? Type 'delete' to delete it: " ans || ans=""
    [ "$ans" != delete ] || del=1
  fi
  if [ "$del" = 1 ]; then
    if ready_failed synapse; then
      warn "the homeserver is not ready on the new place, so the old copy in $from is kept; delete it later with 'eigenmatrix media delete-old'"
    else
      media_delete_old --yes "$from"
    fi
  else
    info "the old copy is kept in $from ($(media_folder_size "$from")): 'eigenmatrix media delete-old' deletes it once you no longer want it"
  fi
}
# The copy in <to> is not file for file what <from> holds. When <to> holds
# every file of <from>, as it is (the source lost files since a move was cut
# short, the homeserver running meanwhile), that is said and taken. Else
# the difference is shown, and only --accept-target goes on.
media_move_differs() { # <from> <to> <accept 1/0>
  local fl tl missing extra
  fl="$(media_file_list "$1")"; tl="$(media_file_list "$2")"
  missing="$(LC_ALL=C comm -23 <(printf '%s\n' "$fl" | grep .) <(printf '%s\n' "$tl" | grep .) || true)"
  extra="$(LC_ALL=C comm -13 <(printf '%s\n' "$fl" | grep .) <(printf '%s\n' "$tl" | grep .) || true)"
  if [ -z "$missing" ]; then
    warn "$2 holds $(grep -c . <<<"$extra") file(s) that $1 no longer has (removed there since the move was cut short, while the homeserver ran); they are kept, the rest is the same:
$(head -n 10 <<<"$extra" | sed 's/^[0-9]* /  /' | cat -v)$([ "$(grep -c . <<<"$extra")" -le 10 ] || echo "
  ...")"
    return 0
  fi
  local how="$(grep -c . <<<"$missing") file(s) of $1 are not in $2 as they are (and $(grep -c . <<<"$extra" || true) there are not in $1):
$(head -n 10 <<<"$missing" | sed 's/^[0-9]* /  /' | cat -v)"
  if [ "$3" = 1 ]; then
    warn "the copy in $2 is not the same as $1, and is taken as it is (--accept-target): $how"
    return 0
  fi
  die "the copy in $2 is not the same as $1: $how
  The media in $1 is untouched, and the homeserver stays stopped.
  - Run 'eigenmatrix media move' again: it copies again, which helps when a copy failed half way.
  - If $2 is to be taken as it is: 'eigenmatrix media move --accept-target'.
  - Or set MEDIA_DIR back to $1 and remove $DATA_DIR/$MEDIA_MOVING_NAME, which ends the move."
}

# 'eigenmatrix media adopt [--yes] [--old-lost]': MEDIA_DIR, which you filled
# yourself (a copy of the media made by hand), is taken as the media. The
# place the stamp names must be readable (there, and this server's: its
# mark, on a disk of its own), so that the copy is compared with it: what
# it has that MEDIA_DIR lacks is shown. Without it (a disk not mounted, a
# lost one) only --old-lost goes on. After a confirmation: MEDIA_DIR is
# marked, the old place retired (when it could be read), the stamp pointed
# at MEDIA_DIR, and the server started. As RUN_UID in the media folders, as
# a move; the homeserver is stopped before anything is written.
media_adopt() {
  local yes=0 lost=0 a from to="$MEDIA_DIR" who t_b t_f f_b=0 f_f=0 readable=0 missing n retired=0
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --old-lost) lost=1 ;; *) die "$MEDIA_USAGE" ;; esac; done
  check_tools; require_init
  [ ! -f "$DATA_DIR/$MEDIA_MOVING_NAME" ] || die "a move of the media was cut short: finish it first ('eigenmatrix media move')"
  from="$(media_stamp_place)"
  [ -n "$from" ] && [ "$from" != "$to" ] || die "the media is in $to already, where MEDIA_DIR names: there is nothing to adopt"
  [ -d "$to" ] || die "MEDIA_DIR ($to) is not there; nothing was changed"
  [ "$MEDIA_SEPARATE" = 0 ] || media_owner_check "$to"
  [ "$MEDIA_SEPARATE" = 1 ] || ensure_dir "$to"
  media_run "$to" true || true
  if who="$(media_foreign "$to")"; then media_foreign_die "$to" "$who"; fi
  ! media_retired "$to" || media_retired_die "$to" "MEDIA_DIR"
  media_has_files "$to" || die "MEDIA_DIR ($to) holds no media: there is nothing to adopt. Nothing was changed"
  # The place before: readable, and this server's.
  if [ -d "$from" ] && MEDIA_SOFT=1 media_run "$from" true && ! media_retired "$from"; then
    if ! media_outside "$from"; then readable=1
    elif media_file_there "$from" "$MEDIA_MARKER_NAME" && ! media_foreign "$from" >/dev/null; then readable=1; fi
  fi
  if [ "$readable" = 0 ] && [ "$lost" = 0 ]; then
    die "the place the media was in ($from) cannot be read: is its disk mounted (on Unraid: is the array started)? Mount it first, so that the copy in MEDIA_DIR is compared with it and it is marked as an old copy, then run this again. If that media is lost for good: 'eigenmatrix media adopt --old-lost'. Nothing was changed"
  fi
  read -r t_b t_f _ < <(media_tree_size "$to")
  echo "MEDIA_DIR ($to) holds $t_f files, $(space_human "$t_b")."
  if [ "$readable" = 1 ]; then
    read -r f_b f_f _ < <(media_tree_size "$from")
    echo "The place the media was in ($from) holds $f_f files, $(space_human "$f_b"); it is kept, and marked as an old copy."
    missing="$(LC_ALL=C comm -23 <(media_file_list "$from" | grep .) <(media_file_list "$to" | grep .) || true)"
    n="$(grep -c . <<<"$missing" || true)"
    if [ "$n" != 0 ]; then
      echo "$n file(s) of $from are not in MEDIA_DIR as they are there; they are lost to the server if you go ahead:"
      head -n 10 <<<"$missing" | sed 's/^[0-9]* /  /' | cat -v
      [ "$n" -le 10 ] || echo "  ... and $((n - 10)) more"
    fi
  else
    echo "The place the media was in ($from) cannot be read, and is left as it is (--old-lost): nothing is compared with it."
  fi
  confirm "Take $to as this server's media from now on? Type 'adopt' to go ahead:" adopt "$yes"
  if [ -f "$COMPOSE_FILE" ]; then compose stop synapse >/dev/null 2>&1 || die "could not stop the homeserver; nothing was changed"; fi
  media_marker_put
  if [ "$readable" = 1 ]; then media_retire "$from" "$to"; retired=1; fi
  media_stamp_set "$to"
  if [ "$retired" = 1 ]; then info "the media is in $to from now on; $from is marked as an old copy"
  else info "the media is in $to from now on; $from was left as it is"; fi
  cmd_up
}

# 'eigenmatrix media delete-old [<folder>] [--yes]': delete an old copy a
# move left, exactly: a folder with a tombstone in it (never one without,
# never the media in use, the same folder by another path included, never
# through a link), all but its lost+found, what restores set aside there
# and a NAS's own folders. Without a folder: the one old copy there is.
# After the confirmation the folder is entered again (media_enter) and
# checked to be the one confirmed (its device and inode), and the deletion
# runs there, as RUN_UID, relative to it, on its own file system only:
# nothing outside it can be reached, whatever was swapped in meanwhile.
# --set-aside: what restores set aside (.before-restore-*) or left half
# unpacked (.restore.*) in the media folder and the old copies instead,
# with a confirmation of its own, the same way.
media_delete_old() {
  local yes=0 aside=0 path="" a list n p live id names places=()
  for a in "$@"; do
    case "$a" in
      --yes) yes=1 ;;
      --set-aside) aside=1 ;;
      -*) die "$MEDIA_USAGE" ;;
      *) [ -z "$path" ] || die "$MEDIA_USAGE"; path="$a" ;;
    esac
  done
  if [ "$aside" = 1 ]; then
    [ -z "$path" ] || die "$MEDIA_USAGE"
    list=""; mapfile -t places < <(echo "$MEDIA_DIR"; media_retired_places)
    for p in "${places[@]}"; do
      while IFS= read -r n; do [ -z "$n" ] || list+="$p"$'\t'"$n"$'\n'; done < <(media_set_aside "$p")
    done
    [ -n "$list" ] || { info "nothing is set aside in the media folders"; return 0; }
    while IFS=$'\t' read -r p n; do [ -z "$n" ] || echo "  $p/$(printf '%s' "$n" | cat -v) ($(media_folder_size "$p" "$n"))"; done <<<"$list"
    confirm "Delete these? Type 'delete' to delete them:" delete "$yes"
    for p in "${places[@]}"; do
      names="$(awk -F '\t' -v p="$p" '$1 == p { print $2 }' <<<"$list")"
      [ -n "$names" ] || continue
      media_run "$p" 'while IFS= read -r n; do
          case "$n" in .before-restore-*|.restore.*) ;; *) continue ;; esac
          [ ! -L "$n" ] || continue
          rm -rf --one-file-system -- "./$n" || echo "could not delete all of $n" >&2
        done' <<<"$names" || warn "could not delete all of what is set aside in $p"
    done
    info "deleted what restores set aside in the media folders"
    return 0
  fi
  if [ -z "$path" ]; then
    list="$(media_retired_places)"
    n="$(grep -c . <<<"$list" || true)"
    [ "$n" != 0 ] || die "there is no old copy of the media to delete (none that a move left is listed in $DATA_DIR/$MEDIA_RETIRED_LIST); name its folder: 'eigenmatrix media delete-old <folder>'"
    [ "$n" = 1 ] || die "there are $n old copies of the media; name the one to delete:
$(sed 's/^/  /' <<<"$list")"
    path="$list"
  fi
  case "$path" in /*) ;; *) path="$PWD/$path" ;; esac
  path="${path%"${path##*[!/]}"}"
  [ -n "$path" ] && [ ! -L "$path" ] && [ -d "$path" ] || die "$path is not a folder (a link is not followed); nothing was deleted"
  media_retired "$path" || die "$path has no tombstone ($MEDIA_RETIRED_NAME): it is not an old copy a move left, and is not deleted"
  id="$(media_run "$path" 'stat -c %d:%i .')"
  live="$(media_stamp_place)"; [ -n "$live" ] || live="$MEDIA_DIR"
  if [ -d "$live" ] && [ "$id" = "$(MEDIA_SOFT=1 media_run "$live" 'stat -c %d:%i .' || true)" ]; then
    die "$path is the media in use ($live), and is not deleted"
  fi
  if path_inside "$live" "$path" || path_inside "$DATA_DIR" "$path" || path_inside "$SECRETS_HOME" "$path" || path_inside "$BACKUP_DIR" "$path"; then
    die "$path holds the media in use, DATA_DIR, the secrets or the backups, and is not deleted"
  fi
  confirm "Delete the old copy of the media in $path ($(media_folder_size "$path"), moved to $(media_retired_get "$path" MOVED_TO) on $(media_retired_get "$path" MOVED_AT))? Type 'delete' to delete it:" delete "$yes"
  media_run "$path" '
    [ "$(stat -c %d:%i .)" = "$1" ] || { echo "error: $2 is not the folder that was confirmed (it was replaced meanwhile); nothing was deleted" >&2; exit 3; }
    [ ! -L "$3" ] && [ -f "$3" ] || { echo "error: $2 has no tombstone any more; nothing was deleted" >&2; exit 3; }
    find . -mindepth 1 -maxdepth 1 ! -name lost+found ! -name .snapshot ! -name "#recycle" ! -name @eaDir ! -name ".before-restore-*" ! -name ".restore.*" ! -name "$3" \
      -exec rm -rf --one-file-system -- {} + || echo "could not delete all of $2; delete what is left yourself" >&2
    rm -f -- "$3"' "$id" "$path" "$MEDIA_RETIRED_NAME" || true
  media_retired "$path" && die "the old copy in $path was not deleted (see above)"
  media_retired_list_put "$(media_retired_places)"
  info "deleted the old copy of the media in $path"
  [ -z "$(media_set_aside "$path")" ] || info "what restores set aside there is kept: 'eigenmatrix media delete-old --set-aside' deletes it"
}

