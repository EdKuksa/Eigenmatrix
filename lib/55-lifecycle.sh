# shellcheck shell=bash
# -------------------------------------------------------------- commands ----

prepare() { # everything short of starting containers; safe to repeat
  check_tools
  check_run_ids
  # Before anything is written (prepare_checks asks again, for mas_preflight).
  check_proxy_network
  check_redis_network
  check_fetchery_network
  check_music_bot_media_network
  check_proxy_container
  check_network_subnet
  ensure_secrets
  bk_promote_declined
  resolve_versions
  prepare_checks
  auth_check
  # The custom files, before anything is written (the renderers check them
  # again with the registrations as they are then; at no cost when they are
  # the same).
  custom_check_image "$SYNAPSE_IMAGE" ""
  # (Before the registration is written: the accounts it would name.)
  double_puppet_precheck
  render_all
  selinux_label_secrets
}

# What stops 'up' (and 'render', 'update', ...) before anything is written,
# once the settings are loaded, the secrets open and the images resolved.
# Also run, with AUTH=mas, by the checks of a move to the sign-in service
# (mas_preflight), so that nothing the move's own 'up' would refuse is found
# only after the homeserver was stopped.
prepare_checks() {
  check_synapse_version
  check_mas_version
  initialised || check_external_db
  oidc_secret_check
  webhooks_secret_check
  ecosystem_secret_check
  redis_secret_check
  email_password_check
  extra_ca_expiry_check
  email_signin_check "set the right one with 'eigenmatrix email password' (or SMTP_USER); nothing was changed"
  check_proxy_network
  check_redis_network
  check_fetchery_network
  check_music_bot_media_network
  check_network_subnet
  if [ "$CMD_UP_LIVE" = 1 ] && redis_external && synapse_workers_enabled; then
    redis_preflight_check
  fi
}

# Synapse reads its secrets from files (registration_shared_secret_path and
# the rest) from 1.126 on. An older one would not fail but ignore those
# options and run without its secrets, so it is refused (when its version is
# known: the image is here and has a version label).
check_synapse_version() {
  hs_is_synapse || return 0
  local v; v="$(local_version "$SYNAPSE_IMAGE")"
  [ -n "$v" ] || v="$(ref_tag "$SYNAPSE_IMAGE")"
  [[ $v =~ ^v?([0-9]+)\.([0-9]+) ]] || return 0
  local maj=$((10#${BASH_REMATCH[1]})) min=$((10#${BASH_REMATCH[2]}))
  if (( maj == 0 || (maj == 1 && min < 126) )); then
    die "$SYNAPSE_IMAGE is Synapse $v, which cannot read its secrets from files; eigenmatrix needs 1.126 or newer"
  fi
  # The sign-in service works with Synapse 1.136 and newer (its docs).
  if [ "$AUTH" = mas ] && (( maj == 1 && min < 136 )); then
    die "$SYNAPSE_IMAGE is Synapse $v; the Matrix Authentication Service (AUTH=mas) needs Synapse 1.136 or newer"
  fi
  # End-to-bridge encryption uses MSC4190 without experimental flags, which
  # Synapse supports from 1.141 on.
  if any_bridge_encryption_on && (( maj == 1 && min < 141 )); then
    die "$SYNAPSE_IMAGE is Synapse $v; bridge encryption (msc4190) needs Synapse 1.141 or newer"
  fi
}

# The sign-in service reads its database password from a file
# (database.password_file) from 1.22 on; an older one ignores the option and
# cannot connect. Refused when its version is known.
check_mas_version() {
  [ "$AUTH" = mas ] || return 0
  local v; v="$(local_version "$MAS_IMAGE")"
  [[ $v =~ ^v?([0-9]+)\.([0-9]+) ]] || return 0
  if (( BASH_REMATCH[1] == 0 || (BASH_REMATCH[1] == 1 && BASH_REMATCH[2] < 22) )); then
    die "$MAS_IMAGE is the Matrix Authentication Service $v, which cannot read its database password from a file; eigenmatrix needs 1.22 or newer"
  fi
}

# ------------------------------------------ one server per compose project ----
#
# Docker tells stacks apart by the compose project name (COMPOSE_PROJECT). A
# second server on this machine with a DATA_DIR of its own but the same name
# would replace the first one's containers. Compose records on each container
# the folder of the compose file it was made from (the label
# com.docker.compose.project.working_dir; eigenmatrix's is DATA_DIR/compose.yaml,
# so that is DATA_DIR). Only
# DATA_DIR counts: a checkout moved, or a second config.env naming the same
# DATA_DIR, is the same server.

# Whether <path> exists, as far as this user can see: yes, no, or unknown (a
# folder above it that this user may not look into).
path_known() { # <path>
  local p="$1"
  [ ! -e "$p" ] || { echo yes; return 0; }
  while p="$(dirname "$p")"; [ "$p" != / ] && [ ! -e "$p" ]; do :; done
  if [ -x "$p" ]; then echo no; else echo unknown; fi
}

# Is <dir> the folder <in>, also by another name: a trailing slash, a link,
# or Unraid's /mnt/user and /mnt/cache views of one folder (which have file
# numbers of their own: a file made in one shows up in the other, where a
# copy shows nothing)? 0 yes, 1 no, 2 cannot tell: the test file needs a
# user who may write in <in> and look into <dir>, and a command that only
# reads may run as one who cannot.
same_dir() { # <dir> <in>
  local d="${1%/}" t="${2%/}" probe r=1 kd kt
  [ "$d" != "$t" ] || return 0
  kd="$(path_known "$d")"; kt="$(path_known "$t")"
  [ "$kd" != no ] && [ "$kt" != no ] || return 1
  [ "$kd" = yes ] && [ "$kt" = yes ] || return 2
  [ -d "$d" ] && [ -d "$t" ] || return 1
  [ ! "$d" -ef "$t" ] || return 0
  [ -x "$d" ] || return 2
  probe="$(mktemp "$t/.eigenmatrix-same-folder.XXXXXX" 2>/dev/null)" || return 2
  [ ! -e "$d/${probe##*/}" ] || r=0
  rm -f -- "$probe"
  return "$r"
}
# Is <dir> DATA_DIR (same_dir)?
same_folder() { same_dir "$1" "$DATA_DIR"; } # <dir>

# Another server with this COMPOSE_PROJECT: the containers of that name made
# from another folder than DATA_DIR (their ids in STACK_OTHER_IDS, the
# folders, one per line, empty for one Docker did not record, in
# STACK_OTHER_DIRS; a folder same_folder could not tell about counts as
# another, and is named so, STACK_OTHER_UNSURE). Containers that are stopped
# count too: Docker may start them again. (The secrets in memory need no
# such check: each server has a folder of its own, store_id_path.)
STACK_OTHER_IDS=""; STACK_OTHER_DIRS=""; declare -A STACK_OTHER_UNSURE=()
stack_other_containers() {
  local id dir rows r; declare -A verdict=()
  STACK_OTHER_IDS=""; STACK_OTHER_DIRS=""; STACK_OTHER_UNSURE=()
  rows="$(docker ps -a --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
            --format '{{.ID}}{{"\t"}}{{.Label "com.docker.compose.project.working_dir"}}' 2>/dev/null)" || rows=""
  while IFS=$'\t' read -r id dir; do
    [ -n "$id" ] || continue
    if [ -z "${verdict[x$dir]:-}" ]; then
      r=1; [ -z "$dir" ] || { same_folder "$dir" && r=0 || r=$?; }
      case "$r" in 0) verdict[x$dir]=same ;; 2) verdict[x$dir]=other; STACK_OTHER_UNSURE[x$dir]=1 ;; *) verdict[x$dir]=other ;; esac
    fi
    [ "${verdict[x$dir]}" = other ] || continue
    STACK_OTHER_IDS="$STACK_OTHER_IDS $id"
    case $'\n'"$STACK_OTHER_DIRS"$'\n' in *$'\n'"$dir"$'\n'*) ;; *) STACK_OTHER_DIRS="$STACK_OTHER_DIRS"$'\n'"$dir" ;; esac
  done <<<"$rows"
  STACK_OTHER_DIRS="${STACK_OTHER_DIRS#$'\n'}"
  return 0
}
stack_other_found() { [ -n "$STACK_OTHER_IDS" ]; }
# Is it certainly another server's (not only containers from a folder that
# same_folder could not tell about)?
stack_other_sure() {
  local dir
  while IFS= read -r dir; do [ -n "${STACK_OTHER_UNSURE[x$dir]:-}" ] || return 0; done <<<"$STACK_OTHER_DIRS"
  return 1
}
# One of the folders it runs from is gone (moved away): it has no settings
# of its own left to run eigenmatrix with.
stack_other_gone() {
  local dir
  while IFS= read -r dir; do
    [ -n "$dir" ] && [ -z "${STACK_OTHER_UNSURE[x$dir]:-}" ] && [ "$(path_known "$dir")" = no ] && return 0
  done <<<"$STACK_OTHER_DIRS"
  return 1
}

# The first lines of every message about it: whose the server is (the
# folders its containers were made from) and what this folder is.
stack_other_what() {
  local dir list=""
  while IFS= read -r dir; do
    if [ -z "$dir" ]; then list="$list"$'\n'"    (a folder Docker did not record)"
    elif [ -n "${STACK_OTHER_UNSURE[x$dir]:-}" ]; then list="$list"$'\n'"    $dir (perhaps this very folder by another name: only a user who may write in DATA_DIR can tell, and the user '$(id -un)' may not; run eigenmatrix as root to know)"
    elif [ "$(path_known "$dir")" = no ]; then list="$list"$'\n'"    $dir (that folder no longer exists)"
    else list="$list"$'\n'"    $dir"; fi
  done <<<"$STACK_OTHER_DIRS"
  if stack_other_sure; then
    echo "the compose project '$COMPOSE_PROJECT' (COMPOSE_PROJECT) is in use by a server that runs from another folder (its containers, running or stopped, were made there):$list"
  else
    echo "the compose project '$COMPOSE_PROJECT' (COMPOSE_PROJECT) has containers (running or stopped) made from a folder that may be another one:$list"
  fi
  echo "This server's folder (DATA_DIR) is $DATA_DIR."
}

# Before anything that would replace containers of COMPOSE_PROJECT made from
# another folder: they are another server's, or this one's from before its
# folder moved. <how>: ask (up, restore, boot: at a terminal, no by default;
# without one refused, unless --take-over, TAKE_OVER=1, says to go ahead) or
# refuse (every other command that would read, stop or change that server's
# containers as if they were this one's; see stack_owner_guard). <option>:
# the command line that takes over without a terminal. Once per run. A
# takeover removes those containers in stack_start_check, so the next run
# finds nothing to ask; it leaves that server's secrets in memory alone (they
# are in a folder of that server's own).
TAKE_OVER=0; STACK_OWNER_CHECKED=0; STACK_TAKEOVER_IDS=""
stack_owner_check() { # ask|refuse [<option>]
  [ "$STACK_OWNER_CHECKED" = 0 ] || return 0
  stack_other_containers
  stack_other_found || { STACK_OWNER_CHECKED=1; return 0; }
  local ans what
  what="$(stack_other_what)"
  if [ "$1" = refuse ]; then
    if stack_other_sure; then
      what="$what
This command would act on that server's containers as if they were this one's, so it stops here; nothing was changed."
    else
      what="$what
eigenmatrix cannot tell whether those containers are this server's, so this command stops here; nothing was changed. Run it as root (or as the owner of DATA_DIR) to tell."
    fi
    if stack_other_gone; then
      what="$what
The folder it ran from no longer exists, so there are no settings of its own to run eigenmatrix with: 'eigenmatrix up' takes the name over for this folder (it asks first), or 'docker compose -p $COMPOSE_PROJECT down' removes those containers."
    else
      what="$what
To work on that server, run eigenmatrix with its own settings (the config.env that names that folder as DATA_DIR). To run this server next to it, give this one a COMPOSE_PROJECT and ports of its own in $CONFIG_FILE (docs/setup.md#more-than-one-server-on-one-machine). To take the name over for this folder instead, run 'eigenmatrix up' (it asks first)."
    fi
    die "$what"
  fi
  what="$what
Going ahead replaces that server's containers with this one's: its data stays on disk in the folder above, but is no longer served.
To run this server next to that one instead, give it a COMPOSE_PROJECT and ports of its own in $CONFIG_FILE (docs/setup.md#more-than-one-server-on-one-machine)."
  if [ "$TAKE_OVER" != 1 ]; then
    [ -t 0 ] || die "$what
Without a terminal nothing is taken over; nothing was changed. To take it over (this server's folder moved, for example): $2"
    echo "$what" >&2
    read -rp "Take over '$COMPOSE_PROJECT' for this folder? [y/N] " ans || ans=""
    case "$ans" in y|Y|yes|Yes|YES) ;; *) die "not taken over; the containers of '$COMPOSE_PROJECT' were left as they are" ;; esac
  fi
  warn "taking over '$COMPOSE_PROJECT' for $DATA_DIR: the containers that ran from the other folder are replaced"
  STACK_TAKEOVER_IDS="$STACK_OTHER_IDS"; STACK_OWNER_CHECKED=1
}

# Every command, from main once the settings are read and the lock is held,
# before it writes anything: what it may do while the containers of
# COMPOSE_PROJECT are another folder's server (stack_other_containers).
# Everything not named here is refused (stack_owner_check refuse), a command
# added later too, until it is named.
#   ask    up, restore, boot: they ask themselves (stack_owner_check ask)
#          once they have read their options (--take-over), before they
#          write anything; boot only where it has something to start (its
#          secrets kept encrypted), after it has checked that DATA_DIR is
#          there; with readable secrets it says whose the containers are
#          (stack_owner_note) and waits for none of them. 'proxy-tls
#          renew' and 'secrets enable', which end in 'up', are refused:
#          taking over is for 'up' to ask.
#   read   the commands that only read (CMD_READS_ONLY: status, logs,
#          doctor, versions, bridge list, secrets status) go ahead, saying
#          first whose server they look at (stack_owner_note); doctor counts
#          it as a failure.
#   none   the ones that use neither the containers nor the running server:
#          backup-key (its keys and settings), backup encrypt (archives),
#          update --check (the registries), proxy-attach (the network and the
#          proxy's container), proxy-tls and proxy-tls ca (this server's
#          certificates, in its own secrets), and the help: of any command
#          (-h, --help or help first), and of a subcommand (-h or --help
#          right after it, alone: 'user add --help'; each prints it, or stops
#          at it with its usage, before it does anything). settings never
#          gets here.
# The secrets, in memory or on disk, are each server's own (store_id_path):
# they decide nothing here.
stack_owner_guard() { # <command> <args>...
  local cmd="$1"; shift
  # (Whose folder in memory is this server's, now that the lock is held.)
  store_id_refresh
  # (Only a name in main's spelling: an unknown one is the dispatcher's to
  # name.)
  [[ $cmd =~ ^[a-z]+(-[a-z]+)*$ ]] && declare -F "cmd_${cmd//-/_}" >/dev/null || return 0
  case "${1:-}" in -h|--help|help) return 0 ;; esac
  case "$cmd" in
    user|invite|secrets|mas|proxy-tls|backup-key|bridge) if [ $# -eq 2 ]; then case "$2" in -h|--help) return 0 ;; esac; fi ;;
  esac
  case "$cmd" in
    restore|boot|backup-key|proxy-attach) return 0 ;;
    up) [ "$CMD_READS_ONLY" = 1 ] || return 0 ;;
    backup) [ "${1:-}" != encrypt ] && [ "${1:-}" != verify ] || return 0 ;;
    update) case " $* " in *" --check "*|*" --plan "*) return 0 ;; esac ;;
    proxy-tls) case "${1:-}" in ""|ca) return 0 ;; esac ;;
  esac
  if [ "$CMD_READS_ONLY" = 1 ]; then stack_owner_note; return 0; fi
  stack_owner_check refuse
}

# A command that only reads, while the containers of COMPOSE_PROJECT are
# another folder's: said first, on standard error, so that what follows is
# not taken for this server's. (Not marked as checked: should it ever come
# to change something, stack_owner_check still stops it.)
STACK_OWNER_OTHER=0
stack_owner_note() {
  stack_other_containers
  stack_other_found || return 0
  STACK_OWNER_OTHER=1
  local shows="What this command shows of a running server (its containers, their logs and health, what answers on its ports) is that server's, not this folder's."
  stack_other_sure || shows="If they are another folder's, what this command shows of a running server (its containers, their logs and health, what answers on its ports) is that server's."
  warn "$(stack_other_what)
$shows
To look at that server, run eigenmatrix with its own settings (the config.env that names that folder as DATA_DIR). To run this server next to it, give this one a COMPOSE_PROJECT and ports of its own in $CONFIG_FILE (docs/setup.md#more-than-one-server-on-one-machine)."
}

# Right before the first container is created or replaced, with the compose
# file written: every port the stack publishes is free or held by this
# project's own containers (stack_ports_check); no container of another
# folder appeared since the command checked at its start (another folder's
# eigenmatrix holds a lock of its own, so its 'up' may have run meanwhile, and
# compose would replace those containers unasked); the stack's network can be
# made anew if NETWORK_SUBNET changed. Then a confirmed takeover removes the
# other folder's containers, and that network goes (stack_net_renew).
stack_start_check() {
  stack_ports_check
  local id taken=" $STACK_TAKEOVER_IDS "
  stack_other_containers
  for id in $STACK_OTHER_IDS; do
    case "$taken" in *" $id "*) ;; *) die "$(stack_other_what)
It started while this command ran, after the command checked whose the name is; nothing of it was changed. Run the command again (it asks first)." ;; esac
  done
  stack_net_renew check
  if [ -n "$STACK_TAKEOVER_IDS" ]; then
    # shellcheck disable=SC2086
    docker rm -f $STACK_TAKEOVER_IDS >/dev/null || die "could not remove the containers of '$COMPOSE_PROJECT' that ran from another folder"
    STACK_TAKEOVER_IDS=""
  fi
  stack_net_renew
}

# The ports the compose file publishes ('docker compose config' lists a range
# port by port), and the relay's own port when it runs on the host's network
# (not its relay ports then: it skips one in use, where Docker would fail to
# publish it): lines of "<proto> <address> <port> <service>", the address *
# for every address.
stack_wanted_ports() {
  compose config 2>/dev/null | awk '
    function flush() { if (pub != "") print proto, (ip == "" ? "*" : ip), pub, svc; pub = ""; ip = ""; proto = "tcp" }
    /^services:/ { in_s = 1; next }
    /^[^ ]/ { flush(); in_s = 0 }
    !in_s { next }
    /^  [^ ]/ { flush(); svc = $1; sub(/:$/, "", svc); ports = 0; next }
    /^    [^ ]/ { flush(); ports = 0 }
    /^    ports:/ { ports = 1; next }
    /^    network_mode: host$/ { print "host - - " svc }
    !ports { next }
    /^      - / { flush(); sub(/^      - /, "        ") }
    /^        host_ip:/ { ip = $2 }
    /^        published:/ { pub = $2; gsub(/"/, "", pub) }
    /^        protocol:/ { proto = $2 }
    END { flush() }
  ' | while read -r proto addr port svc; do
    if [ "$proto" != host ]; then echo "$proto $addr $port $svc"; continue; fi
    [ "$svc" = coturn ] || continue
    echo "tcp * $COTURN_PORT coturn"; echo "udp * $COTURN_PORT coturn"
  done
}

# What holds this machine's ports, other than this project's own containers:
# lines of "<proto> <address> <first> <last> <holder>". <wanted>: the lines
# of stack_wanted_ports. Whose a port is, is decided from Docker's records,
# the same whoever runs eigenmatrix; root only adds names:
#   - a port a running container publishes (its HostConfig.PortBindings) is
#     that container's: another project's is reported by name, this
#     project's is this server's; a listening socket on it ('ss', one call)
#     is Docker's proxy for it, so already accounted for;
#   - a listening socket on a port wanted by a service of this project that
#     runs on the host's network (the relay), while that container runs, is
#     that service's;
#   - any other listening socket is something else's. Naming it needs root:
#     ss shows the program, and /proc the container it runs in, if any.
# A stopped container holds nothing, whoever's it is.
port_holders() { # <wanted>
  local tpl rows name pid cid prog proto addr port last
  # One line per port a container publishes, "bind <running> <project>
  # <port>/<proto> <address> <host port> <name>", and one for a container on
  # the host's network, "host <running> <project> <service> - - <name>"; "-"
  # for an empty field, "*" for every address.
  tpl='{{$r := .State.Running}}{{$p := or (index .Config.Labels "com.docker.compose.project") "-"}}{{$n := .Name}}'
  tpl+='{{if eq .HostConfig.NetworkMode "host"}}host {{$r}} {{$p}} {{or (index .Config.Labels "com.docker.compose.service") "-"}} - - {{$n}}{{"\n"}}{{end}}'
  tpl+='{{range $k, $v := .HostConfig.PortBindings}}{{range $v}}bind {{$r}} {{$p}} {{$k}} {{or .HostIp "*"}} {{or .HostPort "-"}} {{$n}}{{"\n"}}{{end}}{{end}}'
  rows="$(docker ps -aq 2>/dev/null | xargs -r docker inspect -f "$tpl" 2>/dev/null || true)"
  {
    # Docker's records: the ports other projects' running containers publish.
    echo "$rows" | awk -v p="$COMPOSE_PROJECT" '$1 == "bind" && $2 == "true" && $3 != p && $6 != "-" {
        split($4, k, "/"); lo = $6; hi = $6
        if (index($6, "-")) { lo = substr($6, 1, index($6, "-") - 1); hi = substr($6, index($6, "-") + 1) }
        n = $7; sub(/^\//, "", n)
        print k[2], $5, lo, hi, "-", "container " n
      }'
    # Listening sockets that no running container accounts for.
    if command -v ss >/dev/null 2>&1; then
      ss -Hlntup 2>/dev/null | awk '{
          a = $5; port = a; sub(/.*:/, "", port); sub(/:[^:]*$/, "", a)
          name = "-"; pid = "-"
          if (match($0, /users:\(\("[^"]*",pid=[0-9]+/)) {
            u = substr($0, RSTART + 9, RLENGTH - 9); name = u; sub(/",pid=.*/, "", name); pid = u; sub(/.*pid=/, "", pid)
          }
          print $1, a, port, port, pid, name
        }' | awk -v p="$COMPOSE_PROJECT" '
          function norm(a) { gsub(/[][]/, "", a); sub(/%.*/, "", a); return a }
          function wild(a) { return a == "*" || a == "0.0.0.0" || a == "::" || a == "" }
          function clash(a, b) { a = norm(a); b = norm(b); return wild(a) || wild(b) || a == b }
          FNR == 1 { f++ }
          f == 1 { if (NF >= 4) svcport[$4, $1, $3] = 1; next }
          f == 2 {
            if ($1 == "bind" && $2 == "true" && $6 != "-") {
              split($4, k, "/"); lo = $6; hi = $6
              if (index($6, "-")) { lo = substr($6, 1, index($6, "-") - 1); hi = substr($6, index($6, "-") + 1) }
              nb++; bp[nb] = k[2]; ba[nb] = $5; blo[nb] = lo; bhi[nb] = hi
            }
            if ($1 == "host" && $2 == "true" && $3 == p) hostsvc[$4] = 1
            next
          }
          {
            for (i = 1; i <= nb; i++) if (bp[i] == $1 && $3 + 0 >= blo[i] + 0 && $3 + 0 <= bhi[i] + 0 && clash($2, ba[i])) next
            for (s in hostsvc) if ((s, $1, $3) in svcport) next
            print
          }' <(echo "${1:-}") <(echo "$rows") -
    fi
  } | {
    declare -A seen=()
    while read -r proto addr port last pid prog; do
      case "$prog" in "container "*) echo "$proto $addr $port $last $prog"; continue ;; esac
      if [ "$pid" = - ]; then echo "$proto $addr $port $port a program (not named: run eigenmatrix as root to see which)"; continue; fi
      if [ -z "${seen[$pid]:-}" ]; then
        cid="$(grep -oE '[0-9a-f]{64}' "/proc/$pid/cgroup" 2>/dev/null | head -1 || true)"
        if [ -z "$cid" ]; then seen[$pid]="program $prog (process $pid)"
        else
          name="$(docker inspect -f '{{.Name}}' "$cid" 2>/dev/null || true)"
          seen[$pid]="container ${name#/} (its program $prog, on the host's network)"
        fi
      fi
      echo "$proto $addr $port $port ${seen[$pid]}"
    done
  }
}

# The ports this configuration plans to publish, computed directly from the
# settings without rendering compose.yaml: same "<proto> <address> <port>
# <service>" lines as stack_wanted_ports, for 'preflight'.
planned_wanted_ports() {
  local role p
  if [ "$PROXY_MODE" = bundled ]; then
    echo "tcp * $PROXY_HTTP_PORT traefik"
    echo "tcp * $PROXY_HTTPS_PORT traefik"
  elif [ -z "$PROXY_NETWORK" ]; then
    for role in $(edge_roles); do
      echo "tcp $BIND_ADDRESS $(edge_port "$role") edge"
    done
  fi
  if [ "$ENABLE_COTURN" = true ]; then
    echo "tcp * $COTURN_PORT coturn"
    echo "udp * $COTURN_PORT coturn"
    if [ "$COTURN_NETWORK" != host ]; then
      for ((p = COTURN_MIN_PORT; p <= COTURN_MAX_PORT; p++)); do
        echo "udp * $p coturn"
      done
    fi
  fi
  if [ "$ENABLE_CALLS" = true ]; then
    echo "tcp * $CALLS_TCP_PORT livekit"
    echo "udp * $CALLS_UDP_PORT livekit"
  fi
  case " $BRIDGES " in *" email "*)
    echo "tcp $BIND_ADDRESS $BRIDGE_EMAIL_SMTP_PORT bridge-email" ;;
  esac
  if [ "$ENABLE_FETCHERY_BOT" = true ] && [ -z "$FETCHERY_NETWORK" ] && [ -z "$PROXY_NETWORK" ]; then
    echo "tcp 127.0.0.1 $FETCHERY_BOT_WEBHOOK_PORT fetchery-bot"
  fi
}

# Ports in <wanted> that are held by something other than this project's own
# containers: one indented description line per conflict, empty when all free.
ports_conflicts() { # <wanted>
  local wanted="$1" holders names="" n
  [ -n "$wanted" ] || return 0
  holders="$(port_holders "$wanted" | sort -u)"
  [ -n "$holders" ] || return 0
  # The settings that choose ports: "<name> <first> <last>".
  for n in "${SETTING_ALL[@]}"; do
    case "${SETTING_KIND[$n]}" in
      port) [ -z "${!n:-}" ] || names="$names$n ${!n} ${!n}"$'\n' ;;
      portrange) [[ ${!n:-} =~ ^([0-9]+)-([0-9]+)$ ]] && names="$names$n ${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"$'\n' ;;
    esac
  done
  awk '
    function norm(a) { gsub(/[][]/, "", a); sub(/%.*/, "", a); return a }
    function wild(a) { return a == "*" || a == "0.0.0.0" || a == "::" || a == "" }
    function clash(a, b) { a = norm(a); b = norm(b); return wild(a) || wild(b) || a == b }
    FILENAME == ARGV[1] { setting[++ns] = $1; slo[ns] = $2; shi[ns] = $3; next }
    FILENAME == ARGV[2] { h++; hp[h] = $1; ha[h] = $2; hlo[h] = $3; hhi[h] = $4; $1 = $2 = $3 = $4 = ""; sub(/^ +/, ""); hw[h] = $0; next }
    {
      for (i = 1; i <= h; i++) {
        if (hp[i] != $1 || $3 + 0 < hlo[i] + 0 || $3 + 0 > hhi[i] + 0 || !clash($2, ha[i])) continue
        s = "the published port of the service " $4
        for (j = 1; j <= ns; j++) if ($3 + 0 >= slo[j] + 0 && $3 + 0 <= shi[j] + 0) { s = setting[j]; break }
        k = s SUBSEP $1 SUBSEP hw[i]
        if (!(k in first)) { first[k] = $3; order[++no] = k; addr[k] = norm($2) }
        count[k]++
      }
    }
    END {
      for (o = 1; o <= no; o++) {
        k = order[o]; split(k, f, SUBSEP)
        more = (count[k] > 1 ? " (and " count[k] - 1 " more of its ports)" : "")
        print "    " first[k] "/" f[2] more " on " (addr[k] == "*" ? "every address" : addr[k]) ": in use by " f[3] "; set by " f[1]
      }
    }' <(printf '%s' "$names") <(echo "$holders") <(echo "$wanted")
}

# Every port this server publishes is free, or held by this project's own
# containers; otherwise stop before anything is created, naming the port, its
# holder and the setting that chooses it.
stack_ports_check() {
  local n
  n="$(ports_conflicts "$(stack_wanted_ports)")"
  [ -z "$n" ] || die "ports this server publishes are in use by something else:
$n
Give this server other ports in $(settings_files) (or stop what holds them); nothing was created or changed."
}

# Quote a value safely for a bash-sourced .env file (plain, single-quoted, or
# escaped double-quoted — matching settings_file_removable).
env_quote() {
  local v="$1"
  if [[ $v =~ ^[A-Za-z0-9._/@:+,-]+$ ]]; then
    printf '%s' "$v"
  elif [[ $v != *\'* ]]; then
    printf "'%s'" "$v"
  else
    v="${v//\\/\\\\}"
    v="${v//\"/\\\"}"
    v="${v//\$/\\\$}"
    v="${v//\`/\\\`}"
    printf '"%s"' "$v"
  fi
}

# Read-only pre-start check: host tools, Docker/Compose, architecture, user
# IDs/setpriv, config/networking, storage durability and free space, planned
# ports, and advisory DNS checks. Writes nothing and starts no container.
cmd_preflight() {
  local allow_volatile=0 ok=0 bad=0 hints=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --allow-volatile) allow_volatile=1 ;;
      -h|--help|help) echo "usage: eigenmatrix preflight [--allow-volatile]"; return 0 ;;
      *) die "usage: eigenmatrix preflight [--allow-volatile]" ;;
    esac
    shift
  done

  pre_emit() {
    local tag="$1" first=1 line; shift
    while [ $# -gt 0 ]; do
      while IFS= read -r line; do
        if [ "$first" = 1 ]; then printf '  %-5s %s\n' "$tag" "$line"; first=0
        else printf '        %s\n' "$line"; fi
      done <<<"$1"
      shift
    done
  }
  pre_ok()   { ok=$((ok + 1));       pre_emit ok   "$@"; }
  pre_hint() { hints=$((hints + 1)); pre_emit hint "$@"; }
  pre_fail() { bad=$((bad + 1));     pre_emit FAIL "$@"; }

  echo "Preflight check ($CONFIG_FILE; server $MATRIX_SERVER_NAME):"
  echo
  echo "Host and Docker:"
  local miss=()
  command -v curl >/dev/null 2>&1 || miss+=("curl")
  command -v openssl >/dev/null 2>&1 || miss+=("openssl")
  tar -c --sort=name --numeric-owner -f /dev/null -C / --no-recursion . >/dev/null 2>&1 || miss+=("GNU tar 1.28+")
  if [ ${#miss[@]} -eq 0 ]; then
    pre_ok "host tools (GNU coreutils, findutils, tar, curl, openssl)"
  else
    pre_fail "missing required host tools: $(printf '%s, ' "${miss[@]}" | sed 's/, $//') (see docs/hosts.md)"
  fi

  local arch; arch="$(uname -m 2>/dev/null || echo unknown)"
  case "$arch" in
    x86_64|amd64|aarch64|arm64) pre_ok "architecture: $arch" ;;
    *) pre_hint "architecture: $arch (images are published for amd64 and arm64; some images may lack $arch builds)" ;;
  esac

  local docker_ok=0
  if ! command -v docker >/dev/null 2>&1; then
    pre_fail "docker is not installed (see docs/hosts.md)"
  else
    local dhost dv eng_ver api comps os root dbad=0
    dhost="$(docker_host)"
    case "$dhost" in
      ""|unix://*) ;;
      *) pre_fail "Docker is reached at $dhost, not a local socket (run eigenmatrix on the Docker host)"; dbad=1 ;;
    esac
    if [ "$dbad" = 0 ]; then
      dv="$(docker version --format '{{.Server.Version}}|{{.Server.APIVersion}}|{{range .Server.Components}}{{.Name}},{{end}}' 2>/dev/null)" || dv=""
      if [ -z "$dv" ]; then
        case "$(docker --version 2>/dev/null || true)" in
          [Pp]odman*) pre_fail "$DOCKER_PODMAN" ;;
          *) pre_fail "Docker Engine did not answer (is the daemon running, or do you need sudo?)" ;;
        esac
        dbad=1
      else
        eng_ver="${dv%%|*}"; dv="${dv#*|}"
        api="${dv%%|*}"; comps="${dv#*|}"
        case "$comps" in *Podman*) pre_fail "$DOCKER_PODMAN"; dbad=1 ;; esac
        if [ "$dbad" = 0 ] && [[ $api =~ ^[0-9]+(\.[0-9]+)*$ ]] && ! version_at_least "$api" "$DOCKER_API_MIN"; then
          pre_fail "Docker Engine speaks API $api; eigenmatrix needs API $DOCKER_API_MIN or newer (Docker Engine 25+; docs/hosts.md)"
          dbad=1
        fi
        if [ "$dbad" = 0 ]; then
          docker_info
          os="${DOCKER_INFO%%|*}"; root="${DOCKER_INFO##*|}"
          case "$os" in "Docker Desktop"*) pre_fail "Docker Desktop is not supported (docs/hosts.md#not-supported)"; dbad=1 ;; esac
          case "$DOCKER_SECOPTS" in *" name=rootless"*) pre_fail "rootless Docker is not supported (docs/hosts.md#not-supported)"; dbad=1 ;; esac
          case "$DOCKER_SECOPTS" in *" name=userns"*) pre_fail "Docker userns-remap is not supported (docs/hosts.md#not-supported)"; dbad=1 ;; esac
          case "$root" in /var/snap/docker/*)
            pre_hint "Docker runs from a snap ($root): DATA_DIR, SECRETS_DIR and this checkout must be under /home, /media or /mnt (docs/hosts.md#docker-from-a-snap)" ;;
          esac
        fi
        if [ "$dbad" = 0 ]; then
          docker_ok=1
          pre_ok "Docker Engine $eng_ver (API $api)"
        fi
      fi
    fi

    local cv
    if cv="$(docker compose version --short 2>/dev/null)" && [ -n "$cv" ]; then
      cv="${cv#v}"; cv="${cv%%[-+]*}"
      if [[ $cv =~ ^[0-9]+(\.[0-9]+)*$ ]] && ! version_at_least "$cv" "$COMPOSE_TESTED"; then
        pre_hint "Docker Compose $cv (tested with $COMPOSE_TESTED and newer; older versions also restart dependent services; docs/hosts.md)"
      else
        pre_ok "Docker Compose $cv"
      fi
    else
      pre_fail "the 'docker compose' plugin is required (see docs/hosts.md)"
    fi
  fi

  echo
  echo "User and permissions:"
  if [ "$RUN_UID" = 0 ]; then
    pre_fail "RUN_UID=0 does not work: PostgreSQL and Synapse switch to their own users when started as root; set RUN_UID and RUN_GID to an unprivileged user or leave them unset"
  else
    local uid_note="$RUN_IDS_AUTO"
    pre_ok "service user: $RUN_UID:$RUN_GID${uid_note:+ ($uid_note)}"
  fi
  if [ "$(id -u)" = 0 ]; then
    if [ "$RUN_UID" != 0 ]; then
      if setpriv "--reuid=$RUN_UID" "--regid=$RUN_GID" --clear-groups --inh-caps=-all --no-new-privs -- true >/dev/null 2>&1; then
        pre_ok "setpriv can switch to $RUN_UID:$RUN_GID"
      else
        pre_fail "'setpriv' from util-linux is required to switch to $RUN_UID:$RUN_GID when running as root (see docs/hosts.md)"
      fi
    fi
  else
    if [ "$RUN_UID" != "$(id -u)" ] || [ "$RUN_GID" != "$(id -g)" ]; then
      pre_hint "running as $(id -u):$(id -g) while RUN_UID:RUN_GID is $RUN_UID:$RUN_GID (run as root or match your UID/GID)"
    else
      pre_ok "running as unprivileged user $(id -u):$(id -g)"
    fi
  fi
  if [ "$BIND_SELINUX_LABEL" = off ] && selinux_enforcing; then
    pre_hint "$SELINUX_HINT"
  fi

  echo
  echo "Configuration and network:"
  pre_ok "configuration valid ($CONFIG_FILE)"
  local err=""
  if [ -n "$NETWORK_SUBNET" ]; then
    if [ "$docker_ok" = 1 ]; then
      if err="$(check_network_subnet 2>&1)"; then pre_ok "NETWORK_SUBNET=$NETWORK_SUBNET"
      else pre_fail "${err#error: }"; fi
    else
      pre_hint "NETWORK_SUBNET=$NETWORK_SUBNET (syntax valid, but Docker overlap checks were skipped because Docker Engine did not answer)"
    fi
  fi
  if [ -n "$PROXY_NETWORK" ]; then
    if [ "$docker_ok" = 1 ]; then
      if err="$(check_proxy_network 2>&1)"; then pre_ok "PROXY_NETWORK=$PROXY_NETWORK"
      else pre_fail "${err#error: }"; fi
      if [ -n "$PROXY_CONTAINER" ]; then
        if err="$(check_proxy_container 2>&1)"; then pre_ok "PROXY_CONTAINER=$PROXY_CONTAINER"
        else pre_fail "${err#error: }"; fi
      fi
    else
      pre_hint "PROXY_NETWORK=$PROXY_NETWORK (Docker checks were skipped because Docker Engine did not answer)"
    fi
  fi

  echo
  echo "Storage and free space:"
  local data_disks="" data_dev="" bak_disks="" bak_dev="" t f shared_disk=0 a b
  st_location "$DATA_DIR"
  data_disks="$ST_DISKS"
  data_dev="$(space_dev "$DATA_DIR" 2>/dev/null || true)"
  if [ -n "$ST_VOLATILE" ]; then
    if [ "$allow_volatile" = 1 ]; then
      pre_hint "DATA_DIR ($DATA_DIR) is in $ST_VOLATILE (allowed by --allow-volatile; data is lost at reboot)"
    else
      pre_fail "DATA_DIR ($DATA_DIR) does not survive a reboot: it is in $ST_VOLATILE. Move it to a disk (or pass --allow-volatile for temporary testing)"
    fi
  elif [ "$ST_STATE" = unknown ]; then
    pre_hint "cannot tell whether DATA_DIR ($DATA_DIR) is on durable storage: $ST_WHY"
  else
    local st_desc="$ST_DESC"
    pre_ok "DATA_DIR ($DATA_DIR) is on durable storage${st_desc:+ ($st_desc)}"
  fi
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    f="${t##* }"; t="${t% *}"
    if store_on; then
      case "$t/" in "$SECRETS_RUNTIME"/*|"$SECRETS_HOME"/*) continue ;; esac
    fi
    if [ "$allow_volatile" = 1 ]; then
      pre_hint "$t, inside DATA_DIR ($DATA_DIR), is in memory $f (allowed by --allow-volatile)"
    else
      pre_fail "$t, inside DATA_DIR ($DATA_DIR), does not survive a reboot: it is in memory $f"
    fi
  done <<<"$ST_LOST_INSIDE"

  local secrets_in_data=0
  case "$SECRETS_HOME/" in "$DATA_DIR"/*) secrets_in_data=1 ;; esac
  if [ "$secrets_in_data" = 0 ]; then
    st_location "$SECRETS_HOME"
    if [ -n "$ST_VOLATILE" ]; then
      if [ "$allow_volatile" = 1 ]; then
        pre_hint "SECRETS_DIR ($SECRETS_HOME) is in $ST_VOLATILE (allowed by --allow-volatile; secrets are lost at reboot)"
      else
        pre_fail "SECRETS_DIR ($SECRETS_HOME) does not survive a reboot: it is in $ST_VOLATILE. Move it to a disk"
      fi
    elif [ "$ST_STATE" = unknown ]; then
      pre_hint "cannot tell whether SECRETS_DIR ($SECRETS_HOME) is on durable storage: $ST_WHY"
    else
      local st_desc="$ST_DESC"
      pre_ok "SECRETS_DIR ($SECRETS_HOME) is on durable storage${st_desc:+ ($st_desc)}"
    fi
  fi

  if [ "$MEDIA_SEPARATE" = 1 ]; then
    st_location "$MEDIA_DIR"
    if [ -n "$ST_VOLATILE" ]; then
      if [ "$allow_volatile" = 1 ]; then
        pre_hint "MEDIA_DIR ($MEDIA_DIR) is in $ST_VOLATILE (allowed by --allow-volatile; uploads are lost at reboot)"
      else
        pre_fail "MEDIA_DIR ($MEDIA_DIR) does not survive a reboot: it is in $ST_VOLATILE. Move it to a disk"
      fi
    elif [ "$ST_STATE" = unknown ]; then
      pre_hint "cannot tell whether MEDIA_DIR ($MEDIA_DIR) is on durable storage: $ST_WHY"
    else
      local st_desc="$ST_DESC"
      pre_ok "MEDIA_DIR ($MEDIA_DIR) is on durable storage${st_desc:+ ($st_desc)}"
    fi
  fi

  st_location "$BACKUP_DIR"
  bak_disks="$ST_DISKS"
  bak_dev="$(space_dev "$BACKUP_DIR" 2>/dev/null || true)"
  if [ -n "$ST_VOLATILE" ]; then
    pre_hint "BACKUP_DIR ($BACKUP_DIR) is in $ST_VOLATILE: backups written there are lost at reboot; set BACKUP_DIR to a folder on a disk"
  else
    shared_disk=0
    if [ -n "$data_dev" ] && [ "$data_dev" = "$bak_dev" ]; then
      shared_disk=1
    else
      for a in $data_disks; do
        for b in $bak_disks; do
          [ "$a" != "$b" ] || shared_disk=1
        done
      done
    fi
    if [ "$ST_STATE" = unknown ]; then
      pre_hint "cannot tell whether BACKUP_DIR ($BACKUP_DIR) is on durable storage: $ST_WHY"
      [ "$shared_disk" = 0 ] || pre_hint "BACKUP_DIR ($BACKUP_DIR) is on the same file system as DATA_DIR: copy backups to another machine (docs/backups.md#a-copy-on-another-machine)"
    elif [ "$shared_disk" = 1 ]; then
      pre_hint "BACKUP_DIR ($BACKUP_DIR) is on the same disk or file system as DATA_DIR: copy backups to another machine (docs/backups.md#a-copy-on-another-machine)"
    else
      local st_desc="$ST_DESC"
      pre_ok "BACKUP_DIR ($BACKUP_DIR) is on separate durable storage${st_desc:+ ($st_desc)}"
    fi
  fi

  local label path dev seen=" " total free mnt itotal ifree pct ipct names
  local -A who=() where=()
  for label in DATA_DIR MEDIA_DIR BACKUP_DIR docker; do
    case "$label" in
      MEDIA_DIR) [ "$MEDIA_SEPARATE" = 1 ] || continue; path="$MEDIA_DIR" ;;
      docker) [ "$docker_ok" = 1 ] || continue; path="${DOCKER_INFO##*|}"; [ -n "$path" ] && [ "$path" != "$DOCKER_INFO" ] || continue; label="Docker's root folder" ;;
      *) path="${!label}" ;;
    esac
    dev="$(space_dev "$path" 2>/dev/null)" || continue
    case "$seen" in *" $dev "*) ;; *) seen="$seen$dev "; where[$dev]="$path" ;; esac
    who[$dev]="${who[$dev]:+${who[$dev]}, }$label"
  done
  for dev in $seen; do
    names="${who[$dev]}"; path="${where[$dev]}"
    total=""; free=""; mnt=""
    read -r total free mnt < <(space_df k "$path" || true) || true
    if [ -z "${free:-}" ] || [ "${total:-0}" = 0 ]; then
      pre_hint "cannot tell how much free space is available for $names"
      continue
    fi
    pct=$(( free * 100 / total ))
    if ! space_need "$path" $((256 * 1024 * 1024)); then
      pre_fail "free space for $names: $SPACE_NEED_MSG"
    elif [ "$pct" -lt "$((10#$DISK_FAIL_PERCENT))" ]; then
      pre_fail "free space for $names: $pct% of $(space_human $((total * 1024))) free ($(space_human $((free * 1024))) at $mnt; under DISK_FAIL_PERCENT=$((10#$DISK_FAIL_PERCENT))%)"
    elif [ "$pct" -lt "$((10#$DISK_WARN_PERCENT))" ]; then
      pre_hint "free space for $names: $pct% of $(space_human $((total * 1024))) free ($(space_human $((free * 1024))) at $mnt; under DISK_WARN_PERCENT=$((10#$DISK_WARN_PERCENT))%)"
    else
      pre_ok "free space for $names: $pct% of $(space_human $((total * 1024))) free ($(space_human $((free * 1024))) at $mnt)"
    fi
    itotal=""; ifree=""
    read -r itotal ifree mnt < <(space_df i "$path" || true) || true
    if [ -n "${ifree:-}" ] && [ "${itotal:-0}" -gt 0 ]; then
      ipct=$(( ifree * 100 / itotal ))
      if [ "$ipct" -lt "$((10#$DISK_FAIL_PERCENT))" ]; then
        pre_fail "inodes for $names: $ipct% free ($ifree remaining at $mnt)"
      elif [ "$ipct" -lt "$((10#$DISK_WARN_PERCENT))" ]; then
        pre_hint "inodes for $names: $ipct% free ($ifree remaining at $mnt)"
      fi
    fi
  done

  echo
  echo "Planned ports:"
  local wanted conflicts line summary has_ss=0
  ! command -v ss >/dev/null 2>&1 || has_ss=1
  wanted="$(planned_wanted_ports)"
  if [ -z "$wanted" ]; then
    pre_ok "no host ports published (using PROXY_NETWORK=$PROXY_NETWORK)"
  else
    summary="$(awk '{ k = $3 "/" $1; if (!(k in seen)) { seen[k] = 1; list[++n] = k } }
      END {
        if (n <= 8) { for (i = 1; i <= n; i++) printf "%s%s", (i > 1 ? ", " : ""), list[i] }
        else { for (i = 1; i <= 6; i++) printf "%s%s", (i > 1 ? ", " : ""), list[i]; printf " (+%d more)", n - 6 }
        printf "\n"
      }' <<<"$wanted")"
    conflicts="$(ports_conflicts "$wanted")"
    if [ -n "$conflicts" ]; then
      while IFS= read -r line; do
        [ -n "$line" ] || continue
        line="${line#"${line%%[![:space:]]*}"}"
        pre_fail "port $line"
      done <<<"$conflicts"
    fi
    if [ "$has_ss" = 0 ] && [ "$docker_ok" = 0 ]; then
      pre_hint "cannot verify planned ports ($summary): neither 'ss' (iproute2) nor Docker Engine is available"
    elif [ "$has_ss" = 0 ]; then
      pre_hint "planned ports not fully verified ($summary): 'ss' (iproute2) is not installed, so non-Docker host listeners could not be checked"
    elif [ "$docker_ok" = 0 ]; then
      pre_hint "planned ports not fully verified ($summary): Docker Engine did not answer, so other containers' published ports could not be checked"
    elif [ -z "$conflicts" ]; then
      pre_ok "planned ports are free: $summary"
    fi
  fi

  echo
  echo "DNS (advisory):"
  local hosts=() h seen_h=" " addr
  hosts+=("$MATRIX_HOMESERVER_HOST")
  [ "$ENABLE_WELLKNOWN" != true ] || hosts+=("${MATRIX_SERVER_NAME%%:*}")
  [ "$ENABLE_ELEMENT" != true ] || hosts+=("$ELEMENT_HOST")
  local _c
  for _c in $EXTRA_CLIENTS; do
    ! client_enabled "$_c" || hosts+=("$(client_host "$_c")")
  done
  [ "$AUTH" != mas ] || [ -z "$MAS_HOST" ] || hosts+=("$MAS_HOST")
  [ "$ENABLE_CALLS" != true ] || [ -z "$CALLS_HOST" ] || hosts+=("$CALLS_HOST")
  [ "$ENABLE_COTURN" != true ] || [ -z "$COTURN_HOST" ] || hosts+=("$COTURN_HOST")
  [ "$ENABLE_WEBHOOKS" != true ] || [ -z "$WEBHOOKS_HOST" ] || hosts+=("$WEBHOOKS_HOST")
  [ "$ENABLE_SYGNAL" != true ] || [ -z "$SYGNAL_HOST" ] || hosts+=("$SYGNAL_HOST")
  [ "$ENABLE_NTFY" != true ] || [ -z "$NTFY_HOST" ] || hosts+=("$NTFY_HOST")
  [ "$ENABLE_MAUBOT" != true ] || [ -z "$MAUBOT_HOST" ] || hosts+=("$MAUBOT_HOST")
  for h in "${hosts[@]}"; do
    case "$seen_h" in *" $h "*) continue ;; esac
    seen_h="$seen_h$h "
    addr="$(getent ahosts "$h" 2>/dev/null | head -1 | awk '{print $1}' || true)"
    if [ -n "$addr" ]; then
      pre_ok "DNS: $h resolves to $addr"
    else
      pre_hint "DNS: $h does not resolve yet (create the DNS record before running 'eigenmatrix doctor')"
    fi
  done

  echo
  echo "Preflight result: $ok passed, $bad failed$([ "$hints" = 0 ] || echo ", $hints hint(s)")"
  [ "$bad" = 0 ]
}

# Interactive prompt helpers for 'eigenmatrix setup' (work with both a terminal
# and piped stdin without needing script(1)).
setup_read() { # <varname> <prompt> [<default>]
  local _var="$1" _prompt="$2" _def="${3-}" _ans=""
  if [ -n "$_def" ]; then
    printf '%s [%s]: ' "$_prompt" "$_def"
  else
    printf '%s: ' "$_prompt"
  fi
  if ! IFS= read -r _ans; then
    echo
    die "setup stopped: end of input (no file was written)"
  fi
  [ -t 0 ] || printf '%s\n' "$_ans"
  _ans="${_ans#"${_ans%%[![:space:]]*}"}"
  _ans="${_ans%"${_ans##*[![:space:]]}"}"
  if [ -z "$_ans" ] && [ -n "$_def" ]; then _ans="$_def"; fi
  printf -v "$_var" '%s' "$_ans"
}

setup_yesno() { # <varname> <prompt> <y|n>
  local _var="$1" _prompt="$2" _def="$3" _ans="" _hint="[y/N]"
  [ "$_def" != y ] || _hint="[Y/n]"
  while :; do
    printf '%s %s: ' "$_prompt" "$_hint"
    if ! IFS= read -r _ans; then
      echo
      die "setup stopped: end of input (no file was written)"
    fi
    [ -t 0 ] || printf '%s\n' "$_ans"
    _ans="${_ans#"${_ans%%[![:space:]]*}"}"
    _ans="${_ans%"${_ans##*[![:space:]]}"}"
    [ -n "$_ans" ] || _ans="$_def"
    case "${_ans,,}" in
      y|yes) printf -v "$_var" '%s' true; return 0 ;;
      n|no)  printf -v "$_var" '%s' false; return 0 ;;
      *) echo "  Please answer y or n." ;;
    esac
  done
}

setup_ask_kind() { # <varname> <prompt> <default> <kind> [optional]
  local _var="$1" _prompt="$2" _def="$3" _kind="$4" _opt="${5:-}" _v=""
  while :; do
    setup_read _v "$_prompt" "$_def"
    if [ -z "$_v" ]; then
      if [ "$_opt" = optional ]; then printf -v "$_var" '%s' ""; return 0; fi
      echo "  A value is required."
      continue
    fi
    if [[ $_v == *[[:cntrl:]]* ]]; then
      echo "  Invalid: value must not contain control characters."
      continue
    fi
    if ! setting_value_ok "$_kind" "$_v"; then
      echo "  Invalid: must be $_WANT."
      continue
    fi
    case "$_kind" in
      host|servername)
        case "$_v" in
          *example.com*)
            if [ "${ALLOW_EXAMPLE_DOMAIN:-}" != true ]; then
              echo "  Invalid: example.com is a placeholder; enter your own domain."
              continue
            fi ;;
        esac ;;
    esac
    printf -v "$_var" '%s' "$_v"
    return 0
  done
}

setup_next_steps() { # <backup_enc_wanted: true|false>
  local want_enc="$1" step=1
  cat <<EOF

Next steps:
  1. DNS records (A, AAAA, or CNAME to your reverse proxy unless noted):
       $MATRIX_HOMESERVER_HOST   (homeserver)
EOF
  [ "$ENABLE_ELEMENT" != true ] || echo "       $ELEMENT_HOST   (web client)"
  local _c
  for _c in $EXTRA_CLIENTS; do
    ! client_enabled "$_c" || echo "       $(client_host "$_c")   ($(client_label "$_c"))"
  done
  [ "$ENABLE_WELLKNOWN" != true ] || echo "       ${MATRIX_SERVER_NAME%%:*}   (/.well-known/matrix/ lookup files)"
  [ "$AUTH" != mas ] || echo "       $MAS_HOST   (sign-in service)"
  [ "$ENABLE_CALLS" != true ] || echo "       $CALLS_HOST   (group calls, WebSocket)"
  [ "$ENABLE_COTURN" != true ] || echo "       $COTURN_HOST   (TURN relay: real public IP, DNS only / not proxied by a CDN)"
  [ "$ENABLE_WEBHOOKS" != true ] || echo "       $WEBHOOKS_HOST   (webhooks)"
  [ "$ENABLE_SYGNAL" != true ] || echo "       $SYGNAL_HOST   (Sygnal push gateway)"
  [ "$ENABLE_NTFY" != true ] || echo "       $NTFY_HOST   (ntfy UnifiedPush server, WebSocket)"
  [ "$ENABLE_MAUBOT" != true ] || echo "       $MAUBOT_HOST   (Maubot bot host)"

  if [ -n "$PROXY_NETWORK" ]; then
    echo "  2. Reverse proxy (on Docker network $PROXY_NETWORK; see docs/reverse-proxy.md):"
  else
    echo "  2. Reverse proxy targets (see docs/reverse-proxy.md):"
  fi
  echo "       https://$MATRIX_HOMESERVER_HOST  ->  $(proxy_target homeserver)"
  [ "$ENABLE_ELEMENT" != true ] || echo "       https://$ELEMENT_HOST  ->  $(proxy_target element)"
  for _c in $EXTRA_CLIENTS; do
    ! client_enabled "$_c" || echo "       https://$(client_host "$_c")  ->  $(proxy_target "$_c")"
  done
  [ "$ENABLE_WELLKNOWN" != true ] || echo "       https://$MATRIX_SERVER_NAME/.well-known/matrix/  ->  $(proxy_target wellknown)"
  [ "$AUTH" != mas ] || echo "       https://$MAS_HOST  ->  $(proxy_target mas)"
  if [ "$ENABLE_CALLS" = true ]; then
    echo "       https://$CALLS_HOST  ->  $(proxy_target calls)   (with WebSocket support)"
    echo "       Router ports: $CALLS_TCP_PORT/TCP and $CALLS_UDP_PORT/UDP forwarded to this host (docs/calls.md)"
  fi
  if [ "$ENABLE_COTURN" = true ]; then
    echo "       Router ports: $COTURN_PORT (TCP and UDP) and $COTURN_RELAY_PORTS (UDP) forwarded to this host (docs/turn.md)"
  fi
  [ "$ENABLE_WEBHOOKS" != true ] || echo "       https://$WEBHOOKS_HOST  ->  $(proxy_target webhooks)"
  [ "$ENABLE_SYGNAL" != true ] || echo "       https://$SYGNAL_HOST  ->  $(proxy_target sygnal)"
  [ "$ENABLE_NTFY" != true ] || echo "       https://$NTFY_HOST  ->  $(proxy_target ntfy)   (with WebSocket support)"
  [ "$ENABLE_MAUBOT" != true ] || echo "       https://$MAUBOT_HOST  ->  $(proxy_target maubot)"
  [ "$PROXY_TLS" != true ] || echo "       Verify the stack certificate with: ./eigenmatrix proxy-tls ca"

  step=3
  if [ -n "$OIDC_ISSUER" ]; then
    echo "  $step. Set the OIDC client secret: ./eigenmatrix secrets set OIDC_CLIENT_SECRET"
    step=$((step + 1))
  fi
  echo "  $step. Start the stack:            ./eigenmatrix up"
  step=$((step + 1))
  if [ "$AUTH" = mas ]; then
    echo "  $step. Create accounts via MAS:    see docs/authentication.md"
  else
    echo "  $step. Create your first admin:    ./eigenmatrix user add <name> --admin"
  fi
  step=$((step + 1))
  if [ "$want_enc" = true ]; then
    echo "  $step. Create your backup key:     ./eigenmatrix backup-key create"
    step=$((step + 1))
  fi
  echo "  $step. Check from the outside:     ./eigenmatrix doctor"
  integrations_note
}

setup_check_location() { # <path> <data_dir>
  local DATA_DIR="$2"
  st_location "$1"
}

# Atomically place a new file without overwriting an existing file or symlink
# (falls back to mv -n on filesystems that do not support hardlinks).
setup_place_new() { # <tmp> <target>
  local src="$1" dst="$2"
  if ln -- "$src" "$dst" 2>/dev/null; then
    rm -f -- "$src"
    return 0
  fi
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    rm -f -- "$src"
    return 1
  fi
  mv -n -- "$src" "$dst" 2>/dev/null && [ ! -e "$src" ] && return 0
  rm -f -- "$src"
  return 1
}

_setup_tmp_cfg="" _setup_tmp_int="" _setup_tmp_dec=""
_setup_cleanup() {
  [ -z "$_setup_tmp_cfg" ] || rm -f -- "$_setup_tmp_cfg" 2>/dev/null || true
  [ -z "$_setup_tmp_int" ] || rm -f -- "$_setup_tmp_int" 2>/dev/null || true
  [ -z "$_setup_tmp_dec" ] || rm -f -- "$_setup_tmp_dec" 2>/dev/null || true
  _setup_tmp_cfg="" _setup_tmp_int="" _setup_tmp_dec=""
}

# Interactive first-run assistant: writes a minimal config.env (600), runs
# read-only preflight, and prints exact DNS and reverse-proxy next steps
# without creating DATA_DIR or starting any container.
cmd_setup() {
  local allow_volatile=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --allow-volatile) allow_volatile=1 ;;
      -h|--help|help) echo "usage: eigenmatrix setup [--allow-volatile]"; return 0 ;;
      *) die "usage: eigenmatrix setup [--allow-volatile]" ;;
    esac
    shift
  done

  [ ! -e "$CONFIG_FILE" ] && [ ! -L "$CONFIG_FILE" ] \
    || die "$CONFIG_FILE already exists; 'eigenmatrix setup' never overwrites an existing config file. Edit $CONFIG_FILE directly, or move it aside to start over"
  local cfg_dir; cfg_dir="$(dirname -- "$CONFIG_FILE")"
  [ -d "$cfg_dir" ] || die "folder $cfg_dir does not exist"
  [ -w "$cfg_dir" ] || die "cannot write to $cfg_dir"

  local proj="${COMPOSE_PROJECT:-}"
  [ -n "$proj" ] || proj="${SETTING_DEFAULT[COMPOSE_PROJECT]}"

  cat <<EOF
Eigenmatrix first-run setup
This assistant creates a minimal $CONFIG_FILE (mode 600) and checks your host
without creating data directories or starting any container.

EOF

  # 1. Server identity
  local s_server_name="" s_base=""
  echo "1. Server identity"
  echo "   This domain becomes every user's Matrix ID: @name:<server>"
  echo "   WARNING: MATRIX_SERVER_NAME is permanent and CANNOT be changed later."
  setup_ask_kind s_server_name "   Server name (e.g. yourdomain.org)" "" servername
  s_base="${s_server_name%%:*}"

  # 2. Public hostnames
  local s_hs_host="" s_enable_element=true s_element_host="" s_enable_wellknown=true wk_def=y
  echo
  echo "2. Public names"
  setup_ask_kind s_hs_host "   Homeserver host (MATRIX_HOMESERVER_HOST)" "matrix.$s_base" host
  setup_yesno s_enable_element "   Run the Element Web client (ENABLE_ELEMENT)?" y
  if [ "$s_enable_element" = true ]; then
    setup_ask_kind s_element_host "   Element Web host (ELEMENT_HOST)" "element.$s_base" host
  fi
  [ "$s_server_name" != "$s_hs_host" ] || wk_def=n
  setup_yesno s_enable_wellknown "   Serve /.well-known/matrix/ lookup files (ENABLE_WELLKNOWN)?" "$wk_def"

  # 3. Durable storage
  local s_data_dir="" s_data_resolved="" s_backup_dir="" resolved=""
  echo
  echo "3. Durable storage"
  while :; do
    setup_read s_data_dir "   Data directory (DATA_DIR)" "./data"
    if [ -z "$s_data_dir" ] || [[ $s_data_dir == *[[:cntrl:]]* ]]; then
      echo "  Invalid: DATA_DIR must be a plain path."
      continue
    fi
    case "$s_data_dir" in /*) resolved="$s_data_dir" ;; *) resolved="$SELF_DIR/${s_data_dir#./}" ;; esac
    resolved="${resolved%"${resolved##*[!/]}"}"
    case "$resolved" in *//*|*/./*|*/../*|*/.|*/..) resolved="$(realpath -ms -- "$resolved")"; [ "$resolved" != / ] || resolved="" ;; esac
    if [ -z "$resolved" ] || [ "$resolved" = / ]; then
      echo "  Invalid: DATA_DIR must be a folder of its own, not /."
      continue
    fi
    case "$resolved" in *[:,]*)
      echo "  Invalid: DATA_DIR must not contain ':' or ',' (Docker mount syntax)."
      continue ;;
    esac
    setup_check_location "$resolved" "$resolved"
    if [ -n "$ST_VOLATILE" ]; then
      if [ "$allow_volatile" = 1 ]; then
        echo "   Warning: DATA_DIR ($resolved) is in $ST_VOLATILE (allowed by --allow-volatile; data is lost at reboot)."
        s_data_resolved="$resolved"
        break
      fi
      echo "   Refused: DATA_DIR ($resolved) is in $ST_VOLATILE and disappears on reboot."
      echo "   Choose a path on a durable disk (or run with --allow-volatile for temporary testing)."
      continue
    fi
    s_data_resolved="$resolved"
    break
  done

  while :; do
    setup_read s_backup_dir "   Backup directory (BACKUP_DIR)" "./backups"
    if [ -z "$s_backup_dir" ] || [[ $s_backup_dir == *[[:cntrl:]]* ]]; then
      echo "  Invalid: BACKUP_DIR must be a plain path."
      continue
    fi
    case "$s_backup_dir" in /*) resolved="$s_backup_dir" ;; *) resolved="$SELF_DIR/${s_backup_dir#./}" ;; esac
    setup_check_location "$resolved" "$s_data_resolved"
    if [ -n "$ST_VOLATILE" ]; then
      echo "   Note: BACKUP_DIR ($resolved) is in $ST_VOLATILE; backups there are lost at reboot."
    fi
    break
  done

  # 4. Reverse proxy layout
  local proxy_choice="" s_bind_addr="127.0.0.1" s_proxy_net="" s_proxy_ctr="" s_proxy_tls=false s_proxy_tls_names=""
  echo
  echo "4. Reverse proxy layout"
  echo "   1) Ports on 127.0.0.1 (reverse proxy on this host, outside Docker) [default]"
  echo "   2) Shared Docker network (reverse proxy in a container: PROXY_NETWORK)"
  echo "   3) HTTPS to another host (reverse proxy on another machine: PROXY_TLS=true)"
  while :; do
    setup_read proxy_choice "   Layout (1, 2, or 3)" "1"
    case "$proxy_choice" in
      1) break ;;
      2)
        while :; do
          setup_ask_kind s_proxy_net "   Docker network name (PROXY_NETWORK)" "" dockernet
          case "$s_proxy_net" in
            bridge|host|none)
              echo "  Invalid: '$s_proxy_net' is one of Docker's built-in networks; use a user-created bridge network."
              continue ;;
            "${proj}_default")
              echo "  Invalid: '$s_proxy_net' is this stack's own network; name the reverse proxy's network instead."
              continue ;;
          esac
          break
        done
        while :; do
          setup_ask_kind s_proxy_ctr "   Reverse proxy container name (PROXY_CONTAINER, optional)" "" container optional
          if [ -n "$s_proxy_ctr" ] && [[ $s_proxy_ctr =~ ^${proj}-(synapse|postgres|element|wellknown|coturn|livekit|lk-jwt|rtc-proxy|hookshot|mas|edge|bridge-[a-z0-9]+)-[0-9]+$ ]]; then
            echo "  Invalid: '$s_proxy_ctr' is a container of this stack; name the reverse proxy's container."
            continue
          fi
          break
        done
        break ;;
      3)
        s_proxy_tls=true
        setup_ask_kind s_bind_addr "   Bind address on this host (BIND_ADDRESS)" "0.0.0.0" ipv4
        setup_ask_kind s_proxy_tls_names "   Proxy TLS names/IPs (PROXY_TLS_NAMES, optional)" "" tlsnames optional
        break ;;
      *) echo "  Please enter 1, 2, or 3." ;;
    esac
  done

  # 5. Authentication, registration and federation
  local auth_choice="" s_auth=synapse s_mas_host="" s_oidc_issuer="" s_oidc_client_id="" mas_oidc=false
  local s_registration=closed s_federation=true
  echo
  echo "5. Authentication, registration and federation"
  echo "   1) Local Synapse accounts (AUTH=synapse) [default]"
  echo "   2) Synapse with direct OIDC provider (AUTH=synapse + OIDC)"
  echo "   3) Matrix Authentication Service (AUTH=mas, optional OIDC)"
  while :; do
    setup_read auth_choice "   Sign-in method (1, 2, or 3)" "1"
    case "$auth_choice" in
      1) s_auth=synapse; break ;;
      2)
        s_auth=synapse
        while :; do
          setup_ask_kind s_oidc_issuer "   OIDC issuer URL (OIDC_ISSUER)" "" url
          case "$s_oidc_issuer" in
            https://*) break ;;
            *) echo "  Invalid: OIDC_ISSUER must start with https:// (required by OIDC_DISCOVERY=oidc)." ;;
          esac
        done
        setup_ask_kind s_oidc_client_id "   OIDC client ID (OIDC_CLIENT_ID)" "" text
        break ;;
      3)
        s_auth=mas
        while :; do
          setup_ask_kind s_mas_host "   Sign-in service host (MAS_HOST)" "auth.$s_base" host
          case "$s_mas_host" in
            *.*) ;;
            *) echo "  Invalid: MAS_HOST must be a full DNS name containing a dot (for example auth.$s_base)."; continue ;;
          esac
          if [ "$s_mas_host" = "$s_hs_host" ] || [ "$s_mas_host" = "$s_element_host" ]; then
            echo "  Invalid: MAS_HOST must have a host name of its own."
            continue
          fi
          break
        done
        setup_yesno mas_oidc "   Configure an upstream OIDC provider for MAS?" n
        if [ "$mas_oidc" = true ]; then
          while :; do
            setup_ask_kind s_oidc_issuer "   OIDC issuer URL (OIDC_ISSUER)" "" url
            case "$s_oidc_issuer" in
              https://*) break ;;
              *) echo "  Invalid: OIDC_ISSUER must start with https:// (required by OIDC_DISCOVERY=oidc)." ;;
            esac
          done
          setup_ask_kind s_oidc_client_id "   OIDC client ID (OIDC_CLIENT_ID)" "" text
        fi
        break ;;
      *) echo "  Please enter 1, 2, or 3." ;;
    esac
  done
  setup_ask_kind s_registration "   Registration mode (closed or invite)" "closed" "closed|invite"
  setup_yesno s_federation "   Allow federation with other Matrix servers (ENABLE_FEDERATION)?" y

  # 6. One-time backup encryption choice
  local s_backup_enc=false
  echo
  echo "6. Backup encryption"
  echo "   Backups hold the signing key, database dumps and every secret."
  setup_yesno s_backup_enc "   Encrypt backups with a recovery key?" n
  if [ "$s_backup_enc" = true ]; then
    echo "   After 'eigenmatrix up', run './eigenmatrix backup-key create' to create your recovery key"
    echo "   (or set BACKUP_ENCRYPT_TO in $CONFIG_FILE)."
  else
    echo "   Recorded: backup-encryption reminders will stay off. You can enable encryption at any time"
    echo "   with './eigenmatrix backup-key create'."
  fi

  # 7. Optional features
  local s_calls=false s_calls_host="" s_coturn=false s_coturn_host="" s_webhooks=false s_webhooks_host=""
  echo
  echo "7. Optional features"
  setup_yesno s_calls "   Enable group calls and Element X calls (ENABLE_CALLS)?" n
  if [ "$s_calls" = true ]; then
    while :; do
      setup_ask_kind s_calls_host "   Calls host (CALLS_HOST)" "rtc.$s_base" host
      if [ "$s_auth" = mas ] && [ "$s_calls_host" = "$s_mas_host" ]; then
        echo "  Invalid: CALLS_HOST must differ from MAS_HOST ($s_mas_host)."
        continue
      fi
      break
    done
  fi
  setup_yesno s_coturn "   Enable bundled TURN relay for classic calls (ENABLE_COTURN)?" n
  if [ "$s_coturn" = true ]; then
    while :; do
      setup_ask_kind s_coturn_host "   TURN relay host (COTURN_HOST)" "turn.$s_base" host
      if [ "$s_auth" = mas ] && [ "$s_coturn_host" = "$s_mas_host" ]; then
        echo "  Invalid: COTURN_HOST must differ from MAS_HOST ($s_mas_host)."
        continue
      fi
      break
    done
  fi
  setup_yesno s_webhooks "   Enable webhooks into rooms (ENABLE_WEBHOOKS, in integrations.env)?" n
  if [ "$s_webhooks" = true ]; then
    while :; do
      setup_ask_kind s_webhooks_host "   Webhooks host (WEBHOOKS_HOST)" "hooks.$s_base" host
      case "$s_webhooks_host" in
        *.*) ;;
        *) echo "  Invalid: WEBHOOKS_HOST must be a full DNS name containing a dot (for example hooks.$s_base)."; continue ;;
      esac
      if [ "$s_auth" = mas ] && [ "$s_webhooks_host" = "$s_mas_host" ]; then
        echo "  Invalid: WEBHOOKS_HOST must differ from MAS_HOST ($s_mas_host)."
        continue
      fi
      break
    done
  fi
  echo "   Note: bridges to other chat networks live in integrations.env"
  echo "   (copy integrations.example.env to integrations.env)."

  # Write minimal config.env (identity + settings that differ from defaults).
  _setup_tmp_cfg="" _setup_tmp_int="" _setup_tmp_dec=""
  trap '_setup_cleanup' EXIT INT TERM
  emit_if_changed() { # <name> <value>
    local n="$1" v="$2" def="${SETTING_DEFAULT[$1]:-}"
    [ -n "$v" ] || return 0
    [ "$v" != "$def" ] || return 0
    printf '%s=%s\n' "$n" "$(env_quote "$v")"
  }
  _setup_tmp_cfg="$(mktemp "$CONFIG_FILE.XXXXXX")" || die "cannot write next to $CONFIG_FILE"
  {
    echo "# Generated by eigenmatrix setup. See config.example.env for all settings."
    printf 'MATRIX_SERVER_NAME=%s\n' "$(env_quote "$s_server_name")"
    printf 'MATRIX_HOMESERVER_HOST=%s\n' "$(env_quote "$s_hs_host")"
    if [ "$s_enable_element" = true ]; then
      printf 'ELEMENT_HOST=%s\n' "$(env_quote "$s_element_host")"
    else
      emit_if_changed ENABLE_ELEMENT false
    fi
    emit_if_changed ENABLE_WELLKNOWN "$s_enable_wellknown"
    emit_if_changed DATA_DIR "$s_data_dir"
    emit_if_changed BACKUP_DIR "$s_backup_dir"
    emit_if_changed BIND_ADDRESS "$s_bind_addr"
    emit_if_changed PROXY_NETWORK "$s_proxy_net"
    emit_if_changed PROXY_CONTAINER "$s_proxy_ctr"
    emit_if_changed PROXY_TLS "$s_proxy_tls"
    emit_if_changed PROXY_TLS_NAMES "$s_proxy_tls_names"
    emit_if_changed AUTH "$s_auth"
    emit_if_changed MAS_HOST "$s_mas_host"
    emit_if_changed OIDC_ISSUER "$s_oidc_issuer"
    emit_if_changed OIDC_CLIENT_ID "$s_oidc_client_id"
    emit_if_changed REGISTRATION "$s_registration"
    emit_if_changed ENABLE_FEDERATION "$s_federation"
    emit_if_changed ENABLE_CALLS "$s_calls"
    emit_if_changed CALLS_HOST "$s_calls_host"
    emit_if_changed ENABLE_COTURN "$s_coturn"
    emit_if_changed COTURN_HOST "$s_coturn_host"
  } > "$_setup_tmp_cfg" || die "could not write $CONFIG_FILE"
  chmod 600 "$_setup_tmp_cfg"
  setup_place_new "$_setup_tmp_cfg" "$CONFIG_FILE" \
    || die "$CONFIG_FILE appeared while setup was running; refusing to overwrite"
  _setup_tmp_cfg=""
  echo
  info "wrote minimal configuration to $CONFIG_FILE (mode 600)"

  if [ "$s_webhooks" = true ]; then
    if [ -e "$INTEGRATIONS_FILE" ] || [ -L "$INTEGRATIONS_FILE" ]; then
      warn "$INTEGRATIONS_FILE already exists; left unchanged. Add ENABLE_WEBHOOKS=true and WEBHOOKS_HOST=$s_webhooks_host there yourself"
    else
      _setup_tmp_int="$(mktemp "$INTEGRATIONS_FILE.XXXXXX")" || die "cannot write next to $INTEGRATIONS_FILE"
      {
        echo "# Generated by eigenmatrix setup. See integrations.example.env for all settings."
        echo "ENABLE_WEBHOOKS=true"
        printf 'WEBHOOKS_HOST=%s\n' "$(env_quote "$s_webhooks_host")"
      } > "$_setup_tmp_int" || die "could not write $INTEGRATIONS_FILE"
      chmod 600 "$_setup_tmp_int"
      if setup_place_new "$_setup_tmp_int" "$INTEGRATIONS_FILE"; then
        _setup_tmp_int=""
        info "wrote webhooks configuration to $INTEGRATIONS_FILE (mode 600)"
      else
        _setup_tmp_int=""
        warn "$INTEGRATIONS_FILE appeared while setup was running; left unchanged. Add ENABLE_WEBHOOKS=true and WEBHOOKS_HOST=$s_webhooks_host there yourself"
      fi
    fi
  fi

  local dec_file; dec_file="$(backup_enc_declined_file)"
  if [ "$s_backup_enc" = false ]; then
    if [ -L "$dec_file" ]; then
      die "refusing to overwrite symlink $dec_file"
    fi
    if [ -e "$dec_file" ] && ! bk_declined_marker_ok "$dec_file"; then
      die "refusing to overwrite untrusted $dec_file"
    fi
    _setup_tmp_dec="$(mktemp "$dec_file.XXXXXX")" || die "cannot write next to $CONFIG_FILE"
    printf 'declined %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$_setup_tmp_dec" || die "could not write $dec_file"
    chmod 600 "$_setup_tmp_dec"
    if [ -e "$dec_file" ]; then
      mv -f -- "$_setup_tmp_dec" "$dec_file" || die "cannot place $dec_file"
    else
      setup_place_new "$_setup_tmp_dec" "$dec_file" || die "cannot place $dec_file"
    fi
    _setup_tmp_dec=""
  else
    ! bk_declined_marker_ok "$dec_file" || rm -f -- "$dec_file"
  fi
  trap - EXIT INT TERM

  # If EIGENMATRIX_INTEGRATIONS points to a file that does not exist (and
  # webhooks were not enabled to create it), warn and ignore it for preflight
  # so load_config does not abort right after writing config.env.
  if [ -n "${EIGENMATRIX_INTEGRATIONS:-}" ] && [ ! -f "$INTEGRATIONS_FILE" ]; then
    warn "EIGENMATRIX_INTEGRATIONS names $INTEGRATIONS_FILE, which does not exist; ignoring it for preflight"
    EIGENMATRIX_INTEGRATIONS=""
    INTEGRATIONS_FILE="$(dirname -- "$CONFIG_FILE")/integrations.env"
  fi

  # Run read-only preflight on the newly written configuration (no DATA_DIR
  # created, no containers started).
  echo
  CMD_READS_ONLY=1
  load_config
  local pf_rc=0 pf_args=()
  [ "$allow_volatile" = 0 ] || pf_args+=(--allow-volatile)
  cmd_preflight ${pf_args[@]+"${pf_args[@]}"} || pf_rc=$?
  setup_next_steps "$s_backup_enc"
  if [ "$pf_rc" != 0 ]; then
    echo
    warn "preflight reported issue(s) above; resolve them before running 'eigenmatrix up'"
  fi
  return "$pf_rc"
}

cmd_init() {
  [ $# -eq 0 ] || die "usage: eigenmatrix init"
  prepare
  info "configuration written to $DATA_DIR"
  cat <<EOF

Next steps:
  1. Start the stack:            ./eigenmatrix up      (also sets up any bridges you switched on)
EOF
  if [ "$AUTH" = mas ]; then
    echo "  2. Accounts come from the sign-in service (AUTH=mas; see docs/authentication.md)"
  else
    echo "  2. Create your first user:     ./eigenmatrix user add <name> --admin"
  fi
  if [ -n "$PROXY_NETWORK" ]; then
    echo "  3. Point your reverse proxy, on the Docker network $PROXY_NETWORK, at these names (see docs/reverse-proxy.md):"
  else
    echo "  3. Point your reverse proxy at these ports (see docs/reverse-proxy.md):"
  fi
  echo "       https://$MATRIX_HOMESERVER_HOST  ->  $(proxy_target homeserver)"
  [ "$ENABLE_ELEMENT" = true ] && echo "       https://$ELEMENT_HOST  ->  $(proxy_target element)"
  local _c
  for _c in $EXTRA_CLIENTS; do
    ! client_enabled "$_c" || echo "       https://$(client_host "$_c")  ->  $(proxy_target "$_c")"
  done
  [ "$ENABLE_WELLKNOWN" = true ] && echo "       https://$MATRIX_SERVER_NAME/.well-known/matrix/  ->  $(proxy_target wellknown)"
  if [ "$ENABLE_COTURN" = true ]; then
    echo "     For calls: a DNS record for $COTURN_HOST (not proxied by a CDN) and, on"
    echo "     your router, port $COTURN_PORT (TCP and UDP) and $COTURN_RELAY_PORTS (UDP)"
    echo "     forwarded to this host (see docs/turn.md)."
  fi
  if [ "$ENABLE_CALLS" = true ]; then
    echo "       https://$CALLS_HOST  ->  $(proxy_target calls)   (with WebSocket support)"
    echo "     and forward $CALLS_TCP_PORT/TCP and $CALLS_UDP_PORT/UDP on your router to this host (see docs/calls.md)"
  fi
  [ "$AUTH" != mas ] || echo "       https://$MAS_HOST  ->  $(proxy_target mas)   (the sign-in service, AUTH=mas)"
  [ "$PROXY_TLS" != true ] || echo "     It verifies the stack's certificate with the authority './eigenmatrix proxy-tls ca' prints."
  echo "  4. Check it from the outside:  ./eigenmatrix doctor"
  integrations_note
}

# Said once, after the first setup, while there is no integrations file:
# where the optional extras are switched on. Nothing is created.
integrations_note() {
  [ ! -f "$INTEGRATIONS_FILE" ] || return 0
  cat <<EOF

Optional: bridges to other chat networks and webhooks into rooms are
switched on in a second file, $INTEGRATIONS_FILE.
You do not need it otherwise; to use it, copy integrations.example.env to
that name, edit it and run 'eigenmatrix up' again (see docs/bridges/README.md and
docs/webhooks.md).
EOF
}

cmd_render() {
  [ $# -eq 0 ] || die "usage: eigenmatrix render"
  initialised || die "not initialised yet; run 'eigenmatrix up' (or 'init') first"
  prepare
  info "configuration re-generated; run 'eigenmatrix up' to apply"
}

# <may-be-locked>: the command needs no secret ('status', 'down', 'logs',
# 'versions', 'bridge list'), so encrypted secrets that are not open are no
# reason to stop; the rest needs them open.
require_init() {
  [ -f "$COMPOSE_FILE" ] && initialised || die "not set up yet; run 'eigenmatrix up' first"
  if [ "$CMD_READS_ONLY" = 1 ]; then read_only_secrets
  elif [ "${1:-}" = may-be-locked ] && store_locked; then secure_data_dir; else ensure_secrets; fi
  resolve_versions
}

# The commands that only read (CMD_READS_ONLY: status, doctor, diagnose,
# versions, bridge list, logs, config, secrets status) change nothing:
# DATA_DIR is not made, no mode or owner is tightened (what is not as
# eigenmatrix sets it is named; the next command that changes something
# tightens it), no temporary file is cleared away. The services' folders and
# what eigenmatrix keeps are looked at as for doctor (perm_survey check).
secure_data_dir_read() {
  [ -d "$DATA_DIR" ] || return 0
  run_lock
  local list
  SVC_SOFT=1 perm_survey check
  if [ ${#PERM_LOOSE[@]} -gt 0 ]; then
    list="$(printf '%s, ' "${PERM_LOOSE[@]}")"
    warn "permissions under $DATA_DIR let other users read or change files (see docs/security.md); this command changes nothing, the next 'eigenmatrix up' tightens them: ${list%, }"
  fi
  if [ ${#PERM_BAD[@]} != 0 ]; then
    warn "left alone by this command, and refused by 'eigenmatrix up' until it is put right: $(printf '%s; ' "${PERM_BAD[@]}")"
  fi
  return 0
}

# The secrets as a command that only reads finds them, making nothing: none
# is made for a part switched on since the last 'up' (ensure_secrets does
# that), nothing derived is written, the store is not sealed. Locked, or
# not there yet: nothing is read.
read_only_secrets() {
  secure_data_dir
  ! store_locked || return 0
  ! store_on || runtime_current
  [ -d "$SECRETS_DIR" ] || return 0
  load_secrets
  load_secret_settings
  derive_turn
}

# With Synapse's own sign-in, up makes sure of eigenmatrix's internal account
# (admin_token) as soon as the homeserver answers, before it waits for the
# other services: made by the first up, so its name is taken from then on.
# Once there is a working token this only asks the homeserver, and changes
# nothing. If it cannot (the name is taken by an account eigenmatrix did
# not create, say), up has still done its work: it says why, and exits
# EXIT_UNREADY (INTERNAL_ACCOUNT_BAD, ready_exit), as for a service that is
# not ready. Under strict_run, so that a step of it that fails (writing the
# token, say) stops it, and is counted. 'boot' runs up in a process of its
# own, and does this itself afterwards (UP_INTERNAL_LATER), to keep the
# outcome.
INTERNAL_ACCOUNT_BAD=0; UP_INTERNAL_LATER=0
up_internal_account() {
  hs_is_synapse || return 0
  [ "$AUTH" != mas ] || return 0
  strict_run admin_token
  [ "$STRICT_RC" = 0 ] || INTERNAL_ACCOUNT_BAD=1
}

# Provision the @postmoogle:<server> Matrix bot account on Synapse when
# BRIDGE_EMAIL=true (Postmoogle authenticates with m.login.password).
up_email_bridge_account() { # [start_deferred: 0/1]
  local start_deferred="${1:-0}"
  case " $BRIDGES " in *" email "*) ;; *) return 0 ;; esac
  [ "$AUTH" != mas ] || return 0
  [ "$INTERNAL_ACCOUNT_BAD" = 0 ] || return 0
  local pw_file="$SECRETS_DIR/bridges/email.bot_password" bot="@postmoogle:$MATRIX_SERVER_NAME" pw out rc=0
  [ -f "$pw_file" ] || return 0
  pw="$(<"$pw_file")"
  [ -n "$pw" ] || return 0
  load_secrets
  if [ -z "$ADMIN_TOKEN" ]; then
    ADMIN_TOKEN="${EIGENMATRIX_ADMIN_TOKEN:-}"
  fi
  [ -n "$ADMIN_TOKEN" ] || admin_token || { warn "bridge 'email': no admin token to provision $bot"; return 0; }
  out="$(api_input "$ADMIN_TOKEN" | users_api info "$bot" 2>/dev/null)" || rc=$?
  [ "$rc" = 0 ] || { warn "bridge 'email': could not check bot account $bot on the homeserver"; return 0; }
  if [ "$out" = missing ]; then
    info "bridge 'email': creating Matrix bot account $bot"
    api_input "$ADMIN_TOKEN" | users_api create postmoogle 0 >/dev/null 2>&1 \
      || { warn "bridge 'email': could not create Matrix bot account $bot"; return 0; }
    api_input "$ADMIN_TOKEN" "$pw" | users_api set "$bot" '{}' >/dev/null 2>&1 \
      || { warn "bridge 'email': could not set password for Matrix bot account $bot"; return 0; }
    if [ "$start_deferred" = 1 ]; then
      compose up -d bridge-email >/dev/null 2>&1 || true
    else
      compose restart bridge-email >/dev/null 2>&1 || true
    fi
  elif [ "$start_deferred" = 1 ]; then
    compose up -d bridge-email >/dev/null 2>&1 || true
  fi
}

# Provision the Draupnir admin bot account (@$DRAUPNIR_USERNAME:$MATRIX_SERVER_NAME),
# obtain its Synapse access token, and create a private management room when needed.
up_draupnir_account() { # [start_deferred: 0/1]
  local start_deferred="${1:-0}"
  [ "$ENABLE_DRAUPNIR" = true ] || return 0
  [ "$AUTH" != mas ] || return 0
  [ "$INTERNAL_ACCOUNT_BAD" = 0 ] || return 0
  local bot="@$DRAUPNIR_USERNAME:$MATRIX_SERVER_NAME" tok_file="$SECRETS_DIR/draupnir_access_token"
  local tok="" out rc=0 need_render=0
  load_secrets
  if [ -z "$ADMIN_TOKEN" ]; then
    ADMIN_TOKEN="${EIGENMATRIX_ADMIN_TOKEN:-}"
  fi
  [ -n "$ADMIN_TOKEN" ] || admin_token || { warn "draupnir: no admin token to provision $bot"; return 0; }
  out="$(api_input "$ADMIN_TOKEN" | users_api info "$bot" 2>/dev/null)" || rc=$?
  [ "$rc" = 0 ] || { warn "draupnir: could not check bot account $bot on the homeserver"; return 0; }
  if [ "$out" = missing ]; then
    info "draupnir: creating Synapse admin bot account $bot"
    api_input "$ADMIN_TOKEN" | users_api create "$DRAUPNIR_USERNAME" 1 >/dev/null 2>&1 \
      || { warn "draupnir: could not create admin bot account $bot"; return 0; }
  fi
  [ ! -f "$tok_file" ] || tok="$(<"$tok_file")"
  if [ -z "$tok" ] || [ "$tok" = pending ]; then
    out="$(api_input "$ADMIN_TOKEN" | users_api bot-login "$bot" 2>/dev/null)" || { warn "draupnir: could not issue access token for $bot"; return 0; }
    case "$out" in
      ok$'\t'*)
        IFS=$'\t' read -r _ tok _ <<<"$out"
        set_secret DRAUPNIR_ACCESS_TOKEN "$tok"
        need_render=1 ;;
      *) warn "draupnir: could not issue access token for $bot"; return 0 ;;
    esac
  fi
  if [ -z "$DRAUPNIR_MANAGEMENT_ROOM" ] && [ ! -f "$DATA_DIR/draupnir/management_room" ]; then
    out="$(api_input "$tok" | users_api room-create "Draupnir Management" 2>/dev/null)" || true
    case "$out" in
      ok$'\t'*)
        local rid="${out#*$'\t'}"
        if [[ $rid =~ ^![A-Za-z0-9._=/-]+(:[A-Za-z0-9.:-]+)?$ ]]; then
          info "draupnir: created private management room ($rid)"
          printf '%s\n' "$rid" | write_file "$DATA_DIR/draupnir/management_room"
          need_render=1
        else
          warn "draupnir: homeserver returned an invalid room ID; set DRAUPNIR_MANAGEMENT_ROOM explicitly"
        fi ;;
      *) warn "draupnir: could not auto-create private management room; set DRAUPNIR_MANAGEMENT_ROOM explicitly" ;;
    esac
  fi
  if [ "$need_render" = 1 ]; then
    render_draupnir
    render_compose
    store_seal
    compose up -d draupnir >/dev/null 2>&1 || true
  elif [ "$start_deferred" = 1 ]; then
    compose up -d draupnir >/dev/null 2>&1 || true
  fi
}

# Provision the Baibot bot account (@$AI_BOT_USERNAME:$MATRIX_SERVER_NAME) on Synapse.
up_baibot_account() { # [start_deferred: 0/1]
  local start_deferred="${1:-0}"
  [ "$ENABLE_AI_BOT" = true ] || return 0
  [ "$AUTH" != mas ] || return 0
  [ "$INTERNAL_ACCOUNT_BAD" = 0 ] || return 0
  local bot="@$AI_BOT_USERNAME:$MATRIX_SERVER_NAME" pw_file="$SECRETS_DIR/baibot_bot_password"
  local pw="" out rc=0
  [ -f "$pw_file" ] || return 0
  pw="$(<"$pw_file")"
  [ -n "$pw" ] || return 0
  load_secrets
  if [ -z "$ADMIN_TOKEN" ]; then
    ADMIN_TOKEN="${EIGENMATRIX_ADMIN_TOKEN:-}"
  fi
  [ -n "$ADMIN_TOKEN" ] || admin_token || { warn "baibot: no admin token to provision $bot"; return 0; }
  out="$(api_input "$ADMIN_TOKEN" | users_api info "$bot" 2>/dev/null)" || rc=$?
  [ "$rc" = 0 ] || { warn "baibot: could not check bot account $bot on the homeserver"; return 0; }
  if [ "$out" = missing ]; then
    info "baibot: creating Matrix bot account $bot"
    api_input "$ADMIN_TOKEN" | users_api create "$AI_BOT_USERNAME" 0 >/dev/null 2>&1 \
      || { warn "baibot: could not create Matrix bot account $bot"; return 0; }
    api_input "$ADMIN_TOKEN" "$pw" | users_api set "$bot" '{}' >/dev/null 2>&1 \
      || { warn "baibot: could not set password for Matrix bot account $bot"; return 0; }
  fi
  if [ "$start_deferred" = 1 ]; then
    compose up -d baibot >/dev/null 2>&1 || true
  fi
}

# Provision the Fetchery bot account (@$FETCHERY_BOT_USERNAME:$MATRIX_SERVER_NAME)
# and obtain its Synapse access token under AUTH=synapse.
up_fetchery_bot_account() { # [start_deferred: 0/1]
  local start_deferred="${1:-0}"
  [ "$ENABLE_FETCHERY_BOT" = true ] || return 0
  [ "$AUTH" != mas ] || return 0
  [ "$INTERNAL_ACCOUNT_BAD" = 0 ] || return 0
  local bot="@$FETCHERY_BOT_USERNAME:$MATRIX_SERVER_NAME" tok_file="$SECRETS_DIR/fetchery_bot_access_token"
  local tok="" out rc=0 need_render=0
  load_secrets
  if [ -z "$ADMIN_TOKEN" ]; then
    ADMIN_TOKEN="${EIGENMATRIX_ADMIN_TOKEN:-}"
  fi
  [ -n "$ADMIN_TOKEN" ] || admin_token || { warn "fetchery-bot: no admin token to provision $bot"; return 0; }
  out="$(api_input "$ADMIN_TOKEN" | users_api info "$bot" 2>/dev/null)" || rc=$?
  [ "$rc" = 0 ] || { warn "fetchery-bot: could not check bot account $bot on the homeserver"; return 0; }
  if [ "$out" = missing ]; then
    info "fetchery-bot: creating Matrix bot account $bot"
    api_input "$ADMIN_TOKEN" | users_api create "$FETCHERY_BOT_USERNAME" 0 >/dev/null 2>&1 \
      || { warn "fetchery-bot: could not create Matrix bot account $bot"; return 0; }
  fi
  [ ! -f "$tok_file" ] || tok="$(<"$tok_file")"
  if [ -z "$tok" ] || [ "$tok" = pending ]; then
    local _tmp_pw=""
    _tmp_pw="$(gen_password)"
    if api_input "$ADMIN_TOKEN" "$_tmp_pw" | users_api set "$bot" '{}' >/dev/null 2>&1 \
       && out="$(api_input "" "$_tmp_pw" | users_api bot-device-login "$bot" "Fetchery Bot" 2>/dev/null)"; then
      case "$out" in
        ok$'\t'*)
          IFS=$'\t' read -r _ tok _ <<<"$out"
          set_secret FETCHERY_BOT_ACCESS_TOKEN "$tok"
          need_render=1 ;;
        *) warn "fetchery-bot: could not issue device-bound access token for $bot"; return 0 ;;
      esac
    else
      warn "fetchery-bot: could not issue device-bound access token for $bot (if PASSWORDS=false, run 'eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN')"
      return 0
    fi
  fi
  if [ "$need_render" = 1 ]; then
    load_secrets
    render_fetchery_bot
    render_compose
    store_seal
    compose up -d fetchery-bot >/dev/null 2>&1 || true
  elif [ "$start_deferred" = 1 ]; then
    compose up -d fetchery-bot >/dev/null 2>&1 || true
  fi
}

# Provision the Matrix Music Bot account (@$MUSIC_BOT_USERNAME:$MATRIX_SERVER_NAME)
# and obtain its Synapse access token under AUTH=synapse.
up_music_bot_account() { # [start_deferred: 0/1]
  local start_deferred="${1:-0}"
  [ "$ENABLE_MUSIC_BOT" = true ] || return 0
  [ "$AUTH" != mas ] || return 0
  [ "$INTERNAL_ACCOUNT_BAD" = 0 ] || return 0
  local bot="@$MUSIC_BOT_USERNAME:$MATRIX_SERVER_NAME" tok_file="$SECRETS_DIR/music_bot_access_token"
  local tok="" out rc=0 need_render=0
  load_secrets
  if [ -z "$ADMIN_TOKEN" ]; then
    ADMIN_TOKEN="${EIGENMATRIX_ADMIN_TOKEN:-}"
  fi
  [ -n "$ADMIN_TOKEN" ] || admin_token || { warn "music-bot: no admin token to provision $bot"; return 0; }
  out="$(api_input "$ADMIN_TOKEN" | users_api info "$bot" 2>/dev/null)" || rc=$?
  [ "$rc" = 0 ] || { warn "music-bot: could not check bot account $bot on the homeserver"; return 0; }
  if [ "$out" = missing ]; then
    info "music-bot: creating Matrix bot account $bot"
    api_input "$ADMIN_TOKEN" | users_api create "$MUSIC_BOT_USERNAME" 0 >/dev/null 2>&1 \
      || { warn "music-bot: could not create Matrix bot account $bot"; return 0; }
  fi
  [ ! -f "$tok_file" ] || tok="$(<"$tok_file")"
  if [ -z "$tok" ] || [ "$tok" = pending ]; then
    local _tmp_pw=""
    _tmp_pw="$(gen_password)"
    if api_input "$ADMIN_TOKEN" "$_tmp_pw" | users_api set "$bot" '{}' >/dev/null 2>&1 \
       && out="$(api_input "" "$_tmp_pw" | users_api bot-device-login "$bot" "Matrix Music Bot" 2>/dev/null)"; then
      case "$out" in
        ok$'\t'*)
          IFS=$'\t' read -r _ tok _ <<<"$out"
          set_secret MUSIC_BOT_ACCESS_TOKEN "$tok"
          need_render=1 ;;
        *) warn "music-bot: could not issue device-bound access token for $bot"; return 0 ;;
      esac
    else
      warn "music-bot: could not issue device-bound access token for $bot (if PASSWORDS=false, run 'eigenmatrix secrets set MUSIC_BOT_ACCESS_TOKEN')"
      return 0
    fi
  fi
  if [ "$need_render" = 1 ]; then
    load_secrets
    render_music_bot
    render_compose
    store_seal
    compose up -d music-bot >/dev/null 2>&1 || true
  elif [ "$start_deferred" = 1 ]; then
    compose up -d music-bot >/dev/null 2>&1 || true
  fi
}

CMD_UP_LIVE=0
UP_USAGE="usage: eigenmatrix up [--plan [--diff] [--json]] [--take-over] [--reregister <bridge>]... [--confirm-encryption-off <bridge|all>]... [--replace-lost <what>... [--yes]]"
cmd_up() {
  local first=0 plan=0 plan_diff=0 plan_json=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --plan) plan=1; shift ;;
      --diff) plan_diff=1; shift ;;
      --json) plan_json=1; shift ;;
      --reregister)
        [ $# -ge 2 ] || die "$UP_USAGE"
        case " $BRIDGES " in *" $2 "*) ;; *) die "--reregister $2: no bridge '$2' is switched on (switched on: $([ -n "$BRIDGES" ] && echo "$BRIDGES" || echo none))" ;; esac
        REREGISTER="$REREGISTER $2"; shift 2 ;;
      --confirm-encryption-off)
        [ $# -ge 2 ] || die "$UP_USAGE"
        if [ "$2" != all ]; then
          case " $BRIDGES " in *" $2 "*) ;; *) die "--confirm-encryption-off $2: no bridge '$2' is switched on (switched on: $([ -n "$BRIDGES" ] && echo "$BRIDGES" || echo none))" ;; esac
        fi
        CONFIRM_ENCRYPTION_OFF="$CONFIRM_ENCRYPTION_OFF $2"; shift 2 ;;
      --take-over) TAKE_OVER=1; shift ;;
      --replace-lost)
        [ $# -ge 2 ] || die "$UP_USAGE"
        case " $REPLACE_KINDS " in *" $2 "*) ;; *) die "--replace-lost $2: it takes one of: $REPLACE_KINDS" ;; esac
        replace_lost_wanted "$2" || REPLACE_LOST="$REPLACE_LOST $2"; shift 2 ;;
      --yes) REPLACE_YES=1; shift ;;
      *) die "$UP_USAGE" ;;
    esac
  done
  if [ "$plan" = 1 ]; then
    [ "$TAKE_OVER" = 0 ] && [ -z "$REREGISTER" ] && [ -z "$CONFIRM_ENCRYPTION_OFF" ] && [ -z "$REPLACE_LOST" ] && [ "$REPLACE_YES" = 0 ] \
      || die "--plan cannot be combined with --take-over, --reregister, --confirm-encryption-off, --replace-lost or --yes ($UP_USAGE)"
    config_plan_entry "$plan_diff" "$plan_json"
    return 0
  fi
  [ "$plan_diff" = 0 ] && [ "$plan_json" = 0 ] || die "--diff and --json require --plan ($UP_USAGE)"
  [ "$REPLACE_YES" = 0 ] || [ -n "$REPLACE_LOST" ] || die "--yes confirms --replace-lost; without it there is nothing to confirm"
  # (A way back in left open when PASSWORDS became true: nothing to keep open.)
  if [ "$PASSWORDS" = true ] && [ -f "$(auth_emergency_file)" ]; then
    rm -f "$(auth_emergency_file)"; info "PASSWORDS=true: the marker of emergency sign-in is removed (passwords sign in anyway)"
  fi
  initialised || first=1
  check_tools
  stack_owner_check ask "eigenmatrix up --take-over"
  # Every lost key to be made anew, checked and confirmed before anything is
  # written.
  replace_lost_plan
  [ "$BIND_SELINUX_LABEL" != off ] || ! selinux_enforcing || warn "$SELINUX_HINT"
  # PROXY_CONTAINER: the network made if missing, before edge's config, which
  # trusts the addresses of that network (edge_trusted).
  [ -z "$PROXY_CONTAINER" ] || proxy_network_make
  CMD_UP_LIVE=1
  prepare
  CMD_UP_LIVE=0
  stack_start_check
  # Everything the homeserver reads at start is in place before this one
  # 'compose up' (bridges_prepare), so it starts at most once.
  bridges_prepare die
  db_apps_ensure
  # PROXY_CONTAINER: the network made if missing, the proxy on it (warns only).
  proxy_attach || true
  space_up_warn
  # Atomic Redis bus cutover: if Redis mode or endpoint changed versus the
  # deployed topology stamp (or running valkey state), stop all running Synapse
  # and worker containers first so every process cuts over to the new bus
  # together with zero split-brain replication.
  redis_atomic_cutover_stop
  scratch_before_up
  local _defer_email=0 _defer_draupnir=0 _defer_baibot=0 _defer_fetchery=0 _defer_music=0 _scale_args=()
  case " $ADDED_BRIDGES " in *" email "*) _defer_email=1; _scale_args+=(--scale bridge-email=0) ;; esac
  if [ "$ENABLE_DRAUPNIR" = true ]; then
    local _dtok=""
    [ ! -f "$SECRETS_DIR/draupnir_access_token" ] || _dtok="$(<"$SECRETS_DIR/draupnir_access_token")"
    if [ -z "$_dtok" ] || [ "$_dtok" = pending ] || { [ -z "$DRAUPNIR_MANAGEMENT_ROOM" ] && [ ! -f "$DATA_DIR/draupnir/management_room" ]; }; then
      _defer_draupnir=1; _scale_args+=(--scale draupnir=0)
    fi
  fi
  if [ "$ENABLE_AI_BOT" = true ] && ! svc_test "$DATA_DIR/baibot/session.json"; then
    _defer_baibot=1; _scale_args+=(--scale baibot=0)
  fi
  if hs_is_synapse && [ "$ENABLE_FETCHERY_BOT" = true ] && [ "$AUTH" != mas ]; then
    local _ftok=""
    [ ! -f "$SECRETS_DIR/fetchery_bot_access_token" ] || _ftok="$(<"$SECRETS_DIR/fetchery_bot_access_token")"
    if [ -z "$_ftok" ] || [ "$_ftok" = pending ]; then
      _defer_fetchery=1; _scale_args+=(--scale fetchery-bot=0)
    fi
  fi
  if hs_is_synapse && [ "$ENABLE_MUSIC_BOT" = true ] && [ "$AUTH" != mas ]; then
    local _mtok=""
    [ ! -f "$SECRETS_DIR/music_bot_access_token" ] || _mtok="$(<"$SECRETS_DIR/music_bot_access_token")"
    if [ -z "$_mtok" ] || [ "$_mtok" = pending ]; then
      _defer_music=1; _scale_args+=(--scale music-bot=0)
    fi
  fi
  if [ "${#_scale_args[@]}" -gt 0 ]; then
    compose up -d "${_scale_args[@]}" --remove-orphans
  else
    compose up -d --remove-orphans
  fi
  # Started: from now on a missing DATA_DIR is this server's disk (see
  # "the server stamp").
  stamp_put
  # The services read the folder in memory now: a readable leftover goes.
  retire_plain_secrets
  scratch_prune
  # (A coordinated backup cut short: what it stopped runs again now.)
  backup_marker_recover up
  info "waiting for the services to become ready (the homeserver up to 120 seconds)"
  # The homeserver first, then (eigenmatrix's internal account made) the
  # others: what is left of the 120 seconds, at least READY_REST, as in one wait for all.
  local t0=$SECONDS rest hs_svc; hs_svc="$(hs_service_name)"
  if stack_ready 120 "$hs_svc"; then
    if hs_is_synapse; then
      [ "$UP_INTERNAL_LATER" = 1 ] || up_internal_account
      up_email_bridge_account "$_defer_email"
      up_draupnir_account "$_defer_draupnir"
      up_baibot_account "$_defer_baibot"
      up_fetchery_bot_account "$_defer_fetchery"
      up_music_bot_account "$_defer_music"
    fi
    rest=$((120 - (SECONDS - t0))); [ "$rest" -ge "$READY_REST" ] || rest="$READY_REST"
    stack_ready "$rest" || true
  else
    stack_ready 0 || true
  fi
  # (Without the homeserver these checks cannot tell anything: warnings only.)
  local on_error=die; ! ready_failed "$hs_svc" || on_error=warn
  bridges_added_notes
  if hs_is_synapse; then
    registrations_verify "$on_error"
    double_puppet_load_held
    double_puppet_verify "$on_error"
  fi
  bridges_verify "$on_error"
  status_show
  if [ "$ENABLE_CALLS" = true ] && [ ! -f "$DATA_DIR/calls/.instructions-shown" ]; then
    calls_instructions
    : | write_file "$DATA_DIR/calls/.instructions-shown"
  fi
  if [ "$ENABLE_WEBHOOKS" = true ] && ! svc_test "$DATA_DIR/hookshot/.instructions-shown"; then
    webhooks_instructions
    : | write_file "$DATA_DIR/hookshot/.instructions-shown"
  fi
  if [ "$AUTH" = mas ] && [ ! -f "$DATA_DIR/mas/.instructions-shown" ]; then
    mas_instructions
    : | write_file "$DATA_DIR/mas/.instructions-shown"
  fi
  if [ "$ENABLE_MAUBOT" = true ] && [ ! -f "$DATA_DIR/maubot.instructions-shown" ]; then
    maubot_instructions
    : | write_file "$DATA_DIR/maubot.instructions-shown"
  fi
  [ "$first" = 0 ] || integrations_note
  ! auth_emergency_on || warn "$(auth_emergency_note)"
  ! element_x_shut_out || warn "$(element_x_note)"
  [ -z "$OIDC_ISSUER" ] || [ "$OIDC_DISCOVERY" != insecure ] || warn "$(oidc_insecure_note)"
  local open_codes; open_codes="$(open_invite_codes)"
  [ -z "$open_codes" ] || [ "$open_codes" = 0 ] || warn "$(open_invite_note "$open_codes")"
  last_good_save
  version_stamp_write
  topology_stamp_write
  ready_report
  double_puppet_report
}

# What the operator still has to do outside this stack for webhooks.
maubot_instructions() {
  cat <<EOF

Maubot is switched on. To finish (details: docs/ecosystem.md):

  1. DNS and reverse proxy:
       https://$MAUBOT_HOST  ->  $(proxy_target maubot)

  2. Management UI:
       https://$MAUBOT_HOST/_matrix/maubot/
       Username: $MAUBOT_ADMIN_USER
       Password: kept in $SECRETS_DIR/maubot_admin_password
EOF
  if [ "$ENABLE_FORGEJO_BOT" = true ]; then
    cat <<EOF

  3. Forgejo Bot (non-webhook OAuth integration):
       OAuth2 Redirect URI: $(maubot_forgejo_redirect_uri)
       Plugin config template: $SECRETS_DIR/maubot_forgejo.yaml (mode 0600)
       Commands in Matrix rooms: !forgejo help
EOF
  fi
}

webhooks_instructions() {
  cat <<EOF

Webhooks are switched on. To finish (details: docs/webhooks.md):

  1. DNS: $WEBHOOKS_HOST must resolve to your public address, like your other
     names. With a CDN in front, this name may be proxied.

  2. Reverse proxy: one more host:
       https://$WEBHOOKS_HOST  ->  $(proxy_target webhooks)

  3. In a room you want messages in (an unencrypted one): invite
     $(webhooks_bot), make it a Moderator, then send
       !hookshot webhook <name>
     The bot sends you the webhook's URL in a direct message. Anything that
     POSTs JSON to that URL appears in the room.

Then check with: ./eigenmatrix doctor
EOF
}

doctor_webhooks() { # adds to cmd_doctor's ok/bad counters; uses its check()
  local addr code
  echo
  CK_SECTION=webhooks
  echo "Checking webhooks through https://$WEBHOOKS_HOST from this machine:"
  addr="$(getent ahosts "$WEBHOOKS_HOST" 2>/dev/null | head -1 | cut -d' ' -f1 || true)"
  if [ -n "$addr" ]; then
    ck ok webhooks-dns "$WEBHOOKS_HOST resolves to $addr"
  else
    ck FAIL webhooks-dns "$WEBHOOKS_HOST does not resolve (add the DNS record)"
    return 0
  fi
  check webhooks-service "webhook service answers"          "https://$WEBHOOKS_HOST/live" '"ok":true'
  # An unknown hook id: hookshot itself answers 404 "Webhook not found",
  # which shows the webhook path reaches it. Nothing is posted anywhere.
  code="$(curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{}' \
    "$(webhooks_url_prefix)eigenmatrix-doctor-check" 2>/dev/null || true)"
  if [ "$code" = 404 ] && curl -s -m 10 -X POST -H 'Content-Type: application/json' -d '{}' \
       "$(webhooks_url_prefix)eigenmatrix-doctor-check" 2>/dev/null | grep -q 'Webhook not found'; then
    ck ok webhooks-route "webhook URLs reach the webhook service"
  else
    ck FAIL webhooks-route "webhook URLs reach the webhook service  ($(webhooks_url_prefix)<id> answered ${code:-nothing}, expected hookshot's 404 for an unknown hook)"
  fi
}

# What the operator still has to set up outside this host for calls.
calls_instructions() {
  cat <<EOF

Calls are switched on. Three things remain to be done outside this stack
(details: docs/calls.md):

  1. DNS: $CALLS_HOST must resolve to your public address, like your other
     names. With a CDN in front, this name may be proxied (it is HTTPS and
     WebSocket); the media ports below always go to your real address.

  2. Reverse proxy: one more host, with WebSocket support switched on:
       https://$CALLS_HOST  ->  $(proxy_target calls)

  3. Router: forward these ports to this host:
       $CALLS_TCP_PORT/TCP   call media over TCP
       $CALLS_UDP_PORT/UDP   call media over UDP

Then check with: ./eigenmatrix doctor
EOF
}

cmd_versions() {
  [ $# -eq 0 ] || die "usage: eigenmatrix versions"
  check_tools
  read_only_secrets
  resolve_versions
  note_env_settings
  local name iv vv
  vrow() {
    local ver="" tag=""
    if [ -n "$3" ]; then
      ver="$(local_version "$3")"
      if [ -z "$ver" ]; then
        tag="$(ref_tag "$3")"
        case "$tag" in ""|latest) ;; *) ver="$tag" ;; esac
      fi
    fi
    printf "%-17s %-12s %-30s %s\n" "$1" "$(printf '%s' "$ver" | cut -c1-12)" "$2" "${3:-(not recorded yet: 'eigenmatrix up' records it)}"
  }
  printf "%-17s %-12s %-30s %s\n" COMPONENT VERSION SOURCE IMAGE
  ! hs_is_synapse || vrow synapse "$(image_source synapse "$SET_SYNAPSE_IMAGE" "$SET_SYNAPSE_VERSION" "$(pin_file SYNAPSE_IMAGE SYNAPSE_VERSION "$SET_SYNAPSE_IMAGE")")" "$SYNAPSE_IMAGE"
  [ "$ENABLE_ELEMENT" != true ] || vrow element "$(image_source element "$SET_ELEMENT_IMAGE" "$SET_ELEMENT_VERSION" "$(pin_file ELEMENT_IMAGE ELEMENT_VERSION "$SET_ELEMENT_IMAGE")")" "$ELEMENT_IMAGE"
  local _c _u _ci _cv _cv_cur
  for _c in $EXTRA_CLIENTS; do
    client_enabled "$_c" || continue
    _u="${_c^^}"
    if [ "$_c" = commet ]; then
      _cv_cur="$(commet_current_version 2>/dev/null || true)"
      [ -n "$_cv_cur" ] || _cv_cur="$(commet_target_version 2>/dev/null || true)"
      printf "%-17s %-12s %-30s %s\n" "client-commet" "$(printf '%s' "${_cv_cur:--}" | cut -c1-12)" \
        "$([ -n "$SET_COMMET_VERSION" ] && echo "COMMET_VERSION ($(setting_file COMMET_VERSION))" || echo "release.json (static bundle)")" \
        "${CLIENT_IMAGE[commet]:-$NGINX_IMAGE}"
    else
      _ci="$(client_set_image "$_c")"; _cv="$(client_set_version "$_c")"
      vrow "client-$_c" "$(image_source "client-$_c" "$_ci" "$_cv" "$(pin_file "${_u}_IMAGE" "${_u}_VERSION" "$_ci")")" "${CLIENT_IMAGE[$_c]:-}"
    fi
  done
  [ "$DATABASE" != bundled ] || ! postgres_needed || vrow postgres "$(image_source postgres "$SET_POSTGRES_IMAGE" "" "$(setting_file POSTGRES_IMAGE)")" "$POSTGRES_IMAGE"
  vrow nginx "$(image_source nginx "$SET_NGINX_IMAGE" "" "$(setting_file NGINX_IMAGE)")" "$NGINX_IMAGE"
  [ "$ENABLE_COTURN" != true ] || vrow coturn "$(image_source coturn "$SET_COTURN_IMAGE" "$SET_COTURN_VERSION" "$(pin_file COTURN_IMAGE COTURN_VERSION "$SET_COTURN_IMAGE")")" "$COTURN_IMAGE"
  if [ "$ENABLE_CALLS" = true ]; then
    vrow livekit "$(image_source livekit "$SET_LIVEKIT_IMAGE" "$SET_LIVEKIT_VERSION" "$(pin_file LIVEKIT_IMAGE LIVEKIT_VERSION "$SET_LIVEKIT_IMAGE")")" "$LIVEKIT_IMAGE"
    vrow lk-jwt "$(image_source lk-jwt "$SET_LK_JWT_IMAGE" "$SET_LK_JWT_VERSION" "$(pin_file LK_JWT_IMAGE LK_JWT_VERSION "$SET_LK_JWT_IMAGE")")" "$LK_JWT_IMAGE"
  fi
  if [ "$ENABLE_WEBHOOKS" = true ]; then
    vrow hookshot "$(image_source hookshot "$SET_WEBHOOKS_IMAGE" "$SET_WEBHOOKS_VERSION" \
      "$(pin_file WEBHOOKS_IMAGE WEBHOOKS_VERSION "$SET_WEBHOOKS_IMAGE")")" "$WEBHOOKS_IMAGE"
  fi
  [ "$AUTH" != mas ] || vrow mas "$(image_source mas "$SET_MAS_IMAGE" "$SET_MAS_VERSION" \
    "$(pin_file MAS_IMAGE MAS_VERSION "$SET_MAS_IMAGE")")" "$MAS_IMAGE"
  [ "$ENABLE_DRAUPNIR" != true ] || vrow draupnir "$(image_source draupnir "$SET_DRAUPNIR_IMAGE" "" "$(setting_file DRAUPNIR_IMAGE)")" "$DRAUPNIR_IMAGE"
  [ "$ENABLE_SYGNAL" != true ] || vrow sygnal "$(image_source sygnal "$SET_SYGNAL_IMAGE" "" "$(setting_file SYGNAL_IMAGE)")" "$SYGNAL_IMAGE"
  [ "$ENABLE_NTFY" != true ] || vrow ntfy "$(image_source ntfy "$SET_NTFY_IMAGE" "" "$(setting_file NTFY_IMAGE)")" "$NTFY_IMAGE"
  [ "$ENABLE_MAUBOT" != true ] || vrow maubot "$(image_source maubot "$SET_MAUBOT_IMAGE" "" "$(setting_file MAUBOT_IMAGE)")" "$MAUBOT_IMAGE"
  [ "$ENABLE_AI_BOT" != true ] || vrow baibot "$(image_source baibot "$SET_AI_BOT_IMAGE" "" "$(setting_file AI_BOT_IMAGE)")" "$AI_BOT_IMAGE"
  [ "$ENABLE_FETCHERY_BOT" != true ] || vrow fetchery-bot "$(image_source fetchery-bot "$SET_FETCHERY_BOT_IMAGE" "$SET_FETCHERY_BOT_VERSION" "$(pin_file FETCHERY_BOT_IMAGE FETCHERY_BOT_VERSION "$SET_FETCHERY_BOT_IMAGE")")" "$FETCHERY_BOT_IMAGE"
  [ "$ENABLE_MUSIC_BOT" != true ] || vrow music-bot "$(image_source music-bot "$SET_MUSIC_BOT_IMAGE" "$SET_MUSIC_BOT_VERSION" "$(pin_file MUSIC_BOT_IMAGE MUSIC_BOT_VERSION "$SET_MUSIC_BOT_IMAGE")")" "$MUSIC_BOT_IMAGE"
  ! redis_managed || vrow valkey "$(image_source valkey "$SET_VALKEY_IMAGE" "" "$(setting_file VALKEY_IMAGE)")" "$VALKEY_IMAGE"
  [ "$PROXY_MODE" != bundled ] || vrow traefik "$(image_source traefik "$SET_TRAEFIK_IMAGE" "" "$(setting_file TRAEFIK_IMAGE)")" "$TRAEFIK_IMAGE"
  [ "$HOMESERVER" != tuwunel ] || vrow tuwunel "$(image_source tuwunel "$SET_TUWUNEL_IMAGE" "" "$(setting_file TUWUNEL_IMAGE)")" "$TUWUNEL_IMAGE"
  [ "$HOMESERVER" != continuwuity ] || vrow continuwuity "$(image_source continuwuity "$SET_CONTINUWUITY_IMAGE" "" "$(setting_file CONTINUWUITY_IMAGE)")" "$CONTINUWUITY_IMAGE"
  for name in $BRIDGES; do
    iv="$(bridge_var "$name" IMAGE)"; vv="$(bridge_var "$name" VERSION)"
    vrow "bridge-$name" "$(image_source "bridge-$name" "${!iv:-}" "${!vv:-}" \
      "$(pin_file "$iv" "$vv" "${!iv}")")" "$(bridge_image "$name")"
  done
  if [ -f "$PREVIOUS_LOCK" ] && ! same_lock "$PREVIOUS_LOCK" "$LOCK_FILE"; then
    echo
    echo "The versions from before the last update or rollback are saved in"
    echo "$PREVIOUS_LOCK; 'eigenmatrix rollback' switches back to them."
  fi
}

# Wait until the homeserver reports healthy and answers its client API.
# Returns non-zero, with the reason in HS_FAILURE, if it does not.
HS_FAILURE=""
homeserver_ready() { # <seconds>
  local limit="$1" waited=0 id restarts first="" hs_svc
  local url; url="$(web_base homeserver)"
  hs_svc="$(hs_service_name)"
  id="$(compose ps -q "$hs_svc" 2>/dev/null || true)"
  while [ "$waited" -lt "$limit" ]; do
    if { ! hs_is_synapse || [ "$(web_code homeserver /health)" = 200 ]; } \
       && web_curl homeserver /_matrix/client/versions -s -m 8 2>/dev/null | grep -q '"versions"'; then
      return 0
    fi
    if [ -n "$id" ]; then
      restarts="$(docker inspect -f '{{.RestartCount}}' "$id" 2>/dev/null || echo 0)"
      [ -n "$first" ] || first="$restarts"
      if [ $((restarts - first)) -ge 3 ]; then
        HS_FAILURE="it keeps crashing (restarted $((restarts - first)) times while waiting)"; return 1
      fi
    fi
    sleep 2; waited=$((waited + 2))
  done
  HS_FAILURE="it did not report healthy and answer $url/_matrix/client/versions within $limit seconds"
  return 1
}

# ------------------------------------------------------------- readiness ----
#
# Is every service this configuration selects (each service of the compose
# file) ready? One answer for up, update, rollback, restore, boot and status:
#   synapse    the homeserver answers /health and its client API
#   mas        its health check answers (asked from the homeserver's
#              container) and the homeserver's login route reaches it
#   hookshot   it is healthy and has connected to the homeserver (/ready)
#   the rest   the container runs, and one with a Docker health check is
#              healthy; a bridge must also have run for READY_SETTLE seconds,
#              so that one that exits soon after it starts is seen, and so
#              must any container Docker started again after it stopped
# A container that keeps crashing (restarted 3 times while waiting) is not
# waited for any longer. stack_ready leaves one "<service>|<reason>" per
# service that is not ready in READY_BAD; ready_report says them, one line
# each. The commands that start the stack exit EXIT_UNREADY when one is left.
EXIT_UNREADY=3
READY_SETTLE=10   # seconds a bridge must have run
READY_REST=90     # seconds the other services get once the homeserver answers
READY_BAD=(); READY_SHOWN=0; READY_QUIET=0
declare -A READY_C=() READY_R0=() READY_CRASH=()

# The services of the compose file, in its order.
ready_services() {
  [ -f "$COMPOSE_FILE" ] || return 0
  awk '/^services:/ {s = 1; next} /^[^ #]/ {s = 0}
       s && /^  [A-Za-z0-9][A-Za-z0-9_.-]*:[ \t]*$/ {sub(/^  /, ""); sub(/:.*/, ""); print}' "$COMPOSE_FILE"
}

# What a service is, for the lines that name it.
ready_label() { # <service>
  case "$1" in
    synapse) echo "the homeserver" ;;
    tuwunel|continuwuity) echo "the homeserver ($1)" ;;
    traefik) echo "the bundled reverse proxy (Traefik)" ;;
    postgres) echo "the database" ;;
    mas) echo "the sign-in service" ;;
    homeserver-proxy) echo "the homeserver's front (it hands the sign-in routes to the sign-in service)" ;;
    edge) echo "the stack's way in (edge)" ;;
    element) echo "the web client" ;;
    hydrogen|cinny|sable|schildichat|fluffychat|commet|wizardchat) echo "web client '$(client_label "$1")'" ;;
    wellknown) echo "the lookup files' server" ;;
    coturn) echo "the TURN relay" ;;
    livekit) echo "the call media server" ;;
    lk-jwt) echo "the call authorisation service" ;;
    rtc-proxy) echo "the calls' front" ;;
    hookshot) echo "the webhook service" ;;
    draupnir) echo "Draupnir moderation bot" ;;
    sygnal) echo "Sygnal push gateway" ;;
    ntfy) echo "ntfy UnifiedPush server" ;;
    maubot) echo "Maubot bot host" ;;
    baibot) echo "Baibot AI chatbot" ;;
    fetchery-bot) echo "Fetchery Matrix bot" ;;
    music-bot) echo "Matrix Music Bot" ;;
    valkey) echo "the Valkey replication bus" ;;
    synapse-worker-*) echo "Synapse generic worker ${1#synapse-worker-}" ;;
    synapse-client-*) echo "Synapse client worker ${1#synapse-client-}" ;;
    synapse-federation-reader-*) echo "Synapse federation reader ${1#synapse-federation-reader-}" ;;
    synapse-federation-sender) echo "Synapse outbound federation sender" ;;
    synapse-federation-sender-*) echo "Synapse outbound federation sender ${1#synapse-federation-sender-}" ;;
    synapse-event-persister-*) echo "Synapse event persister ${1#synapse-event-persister-}" ;;
    synapse-media-worker) echo "Synapse media repository worker" ;;
    synapse-appservice-worker) echo "Synapse appservice worker" ;;
    synapse-background-worker) echo "Synapse background worker" ;;
    bridge-*) echo "bridge '${1#bridge-}'" ;;
    *) echo "$1" ;;
  esac
}

# One look at the stack's containers: READY_C[<service>] is
# "<state>|<health>|<restarts>|<started at>|<exit code>|<restart policy>".
ready_look() {
  local ids svc rest
  READY_C=()
  ids="$(compose ps -aq 2>/dev/null || true)"
  [ -n "$ids" ] || return 0
  # shellcheck disable=SC2086
  while IFS='|' read -r svc rest; do
    [ -z "$svc" ] || READY_C[$svc]="$rest"
  done < <(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}|{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.RestartCount}}|{{.State.StartedAt}}|{{.State.ExitCode}}|{{.HostConfig.RestartPolicy.Name}}' $ids 2>/dev/null || true)
}

# At boot (READY_GRACE seconds from the start of the wait), a container that
# Docker starts by itself when the daemon starts (restart policy always or
# unless-stopped) may not have been started yet: it is waited for that
# long. (Docker does not say whether one was stopped by hand: such a one
# is waited for too.) Elsewhere, and after that, it is named at once.
READY_GRACE=0; READY_T0=0
READY_BOOT_GRACE=30
ready_grace() { # <state> <restart policy>: 1 wait for it, 2 do not
  [ "$1" != dead ] && [ "$READY_GRACE" -gt 0 ] && [ $((SECONDS - READY_T0)) -lt "$READY_GRACE" ] || return 2
  case "$2" in always|unless-stopped) R_WHY="$R_WHY; Docker may not have started it yet"; return 1 ;; esac
  return 2
}

# The container of <service>, as ready_look saw it: 0 ready, 1 not (yet:
# starting, restarting, waiting for its health check), 2 not, and not worth
# waiting for: it keeps crashing (READY_CRASH), or it is not running and
# Docker will not start it again (stopped, never started, none). The
# reason in R_WHY.
# <settle>: the seconds it must have run, always or only if Docker has
# started it again after it stopped (restarted: it crashed).
R_WHY=""
ready_container() { # <service> <settle> <always|restarted> [nohealth]
  local st health restarts started code policy age
  if [ -z "${READY_C[$1]-}" ]; then R_WHY="it has no container"; return 2; fi
  IFS='|' read -r st health restarts started code policy <<<"${READY_C[$1]}"
  [ -n "${READY_R0[$1]-}" ] || READY_R0[$1]="$restarts"
  if [ $((restarts - READY_R0[$1])) -ge 3 ]; then
    R_WHY="it keeps crashing (restarted $((restarts - READY_R0[$1])) times while waiting)"; READY_CRASH[$1]=1; return 2
  fi
  case "$st" in
    running) ;;
    restarting) R_WHY="it stopped (exit code $code) and is being started again"; return 1 ;;
    exited|dead) R_WHY="it is not running (it stopped with exit code $code)"; ready_grace "$st" "$policy"; return $? ;;
    created) R_WHY="its container was made but not started"; ready_grace "$st" "$policy"; return $? ;;
    *) R_WHY="it is $st"; return 1 ;;
  esac
  if [ "${4:-}" != nohealth ]; then
    case "$health" in
      ""|healthy) ;;
      starting) R_WHY="its health check has not passed yet"; return 1 ;;
      *) R_WHY="its health check fails ($health)"; return 1 ;;
    esac
  fi
  # (One Docker started again after it stopped: always, also in one look.)
  local need=0
  [ "$3" != always ] || need="$2"
  [ "$restarts" = 0 ] || need="$READY_SETTLE"
  if [ "$need" -gt 0 ]; then
    age=$(( $(date +%s) - $(date -d "$started" +%s 2>/dev/null || echo 0) ))
    if [ "$age" -lt "$need" ]; then
      if [ "$restarts" = 0 ]; then R_WHY="it was started only $age seconds ago"
      else R_WHY="it stopped, and Docker started it again $age seconds ago ($restarts times in all)"; fi
      return 1
    fi
  fi
  return 0
}

# One service: 0 ready, 1 not (yet), 2 not and not worth waiting for; R_WHY.
ready_check() { # <service> <settle seconds: 0 when not waiting>
  local rc=0 route
  case "$1" in
    synapse)
      # (Its own answers count, not Docker's health check, which runs only
      # every 15 seconds.)
      ready_container synapse 0 always nohealth || return $?
      if [ "$(web_code homeserver /health)" = 200 ] \
         && web_curl homeserver /_matrix/client/versions -s -m 8 2>/dev/null | grep -q '"versions"'; then
        return 0
      fi
      R_WHY="it does not answer $(web_base homeserver)/health and its client API" ;;
    tuwunel|continuwuity)
      ready_container "$1" 0 always nohealth || return $?
      if web_curl homeserver /_matrix/client/versions -s -m 8 2>/dev/null | grep -q '"versions"'; then
        return 0
      fi
      R_WHY="it does not answer $(web_base homeserver)/_matrix/client/versions" ;;
    mas)
      ready_container mas "$2" restarted || return $?
      if ! mas_health; then
        R_WHY="its health check does not answer (asked from the homeserver's container)"; return 1
      fi
      route="$(mas_route_status)"
      [ "$route" != "the sign-in service" ] || return 0
      R_WHY="the login route on the homeserver's port does not reach it (it is answered by: $route)" ;;
    hookshot)
      # Ready once it has connected to the homeserver with its registration's
      # token: /ready. (/live, its Docker health check, only says the process
      # runs: it answers 200 while the homeserver refuses the service.)
      ready_container hookshot "$2" restarted || return $?
      [ "$(web_code webhooks /ready)" != 200 ] || return 0
      R_WHY="it runs, but has not connected to the homeserver (its /ready does not answer)" ;;
    bridge-*) ready_container "$1" "$2" always || rc=$?; return "$rc" ;;
    *) ready_container "$1" "$2" restarted || rc=$?; return "$rc" ;;
  esac
  return 1
}

# Wait up to <seconds> (0: look once, no waiting) until every service, or
# the ones named, is ready; with a wait of at least READY_REST seconds, the
# others get READY_REST seconds more once the homeserver answers. A service
# that is not worth waiting for (ready_container) is named at once. Fails if
# one is not: READY_BAD.
stack_ready() { # <seconds> [service...]
  local limit="$1" settle=0 svc rc deadline hs_svc pending=() still=()
  local -A why=()
  shift
  hs_svc="$(hs_service_name)"
  READY_BAD=(); READY_SHOWN=0; READY_R0=(); READY_CRASH=(); READY_T0=$SECONDS
  if [ $# -gt 0 ]; then pending=("$@"); else mapfile -t pending < <(ready_services); fi
  [ "${#pending[@]}" -gt 0 ] || return 0
  [ "$limit" = 0 ] || settle="$READY_SETTLE"
  deadline=$((SECONDS + limit))
  while :; do
    ready_look
    still=()
    for svc in "${pending[@]}"; do
      rc=0; ready_check "$svc" "$settle" || rc=$?
      case "$rc" in
        # (The others' time once the homeserver answers: only for a wait at
        # least that long; a shorter one, or one look, keeps its limit.)
        0) [ "$svc" != "$hs_svc" ] || [ "$limit" -lt "$READY_REST" ] || [ $((SECONDS + READY_REST)) -le "$deadline" ] \
             || deadline=$((SECONDS + READY_REST)) ;;
        2) READY_BAD+=("$svc|$R_WHY") ;;
        *) still+=("$svc"); why[$svc]="$R_WHY" ;;
      esac
    done
    pending=(${still[@]+"${still[@]}"})
    [ "${#pending[@]}" -gt 0 ] || break
    [ "$SECONDS" -lt "$deadline" ] || break
    # Without the homeserver nothing else gets ready.
    ! ready_failed "$hs_svc" || break
    sleep 2
  done
  for svc in ${pending[@]+"${pending[@]}"}; do
    READY_BAD+=("$svc|${why[$svc]}$([ "$limit" = 0 ] || echo " (waited up to $limit seconds)")")
  done
  [ "${#READY_BAD[@]}" = 0 ]
}

ready_failed() { # <service>: is it in READY_BAD?
  local item
  for item in ${READY_BAD[@]+"${READY_BAD[@]}"}; do [ "${item%%|*}" != "$1" ] || return 0; done
  return 1
}
ready_reason() { # <service>: its reason in READY_BAD
  local item
  for item in ${READY_BAD[@]+"${READY_BAD[@]}"}; do [ "${item%%|*}" != "$1" ] || { echo "${item#*|}"; return 0; }; done
}

# One line per service that is not ready, on standard error (once).
ready_report() {
  local item svc
  [ "$READY_SHOWN" = 0 ] && [ "$READY_QUIET" = 0 ] || return 0
  READY_SHOWN=1
  for item in ${READY_BAD[@]+"${READY_BAD[@]}"}; do
    svc="${item%%|*}"
    echo "not ready ($svc): $(ready_label "$svc"): ${item#*|}; see 'eigenmatrix logs $svc'" >&2
  done
}
# The services that are not ready, by name, on one line.
ready_names() {
  local item out=""
  for item in ${READY_BAD[@]+"${READY_BAD[@]}"}; do out="$out, ${item%%|*}"; done
  echo "${out#, }"
}
# The end of up, update, rollback and status (main): EXIT_UNREADY when a
# service is not ready.
ready_exit() {
  [ "${#READY_BAD[@]}" -gt 0 ] || [ "$INTERNAL_ACCOUNT_BAD" = 1 ] || return 0
  ready_report
  exit "$EXIT_UNREADY"
}

# Start the stack on the versions now in versions.lock and make sure the
# homeserver comes back. <what> is "update" or "rollback".
apply_versions() {
  local what="$1" up_rc=0
  [ -z "$PROXY_CONTAINER" ] || proxy_network_make
  prepare
  stack_start_check
  if [ "$what" = update ]; then info "applying the new versions"; else info "switching to those versions"; fi
  bridges_prepare warn
  db_apps_ensure
  # A failure here (for example a bridge waiting for a homeserver that never
  # becomes healthy) is reported below together with the homeserver's state.
  proxy_attach || true
  scratch_before_up
  compose up -d --remove-orphans || up_rc=$?
  [ "$up_rc" != 0 ] || stamp_put
  [ "$up_rc" != 0 ] || retire_plain_secrets
  [ "$up_rc" != 0 ] || scratch_prune
  local hs_svc; hs_svc="$(hs_service_name)"
  info "waiting for the homeserver to become healthy (up to $HEALTH_TIMEOUT seconds)"
  if ! stack_ready "$HEALTH_TIMEOUT" "$hs_svc"; then
    echo >&2
    compose ps -a --format 'table {{.Service}}\t{{.State}}\t{{.Status}}' >&2 || true
    echo >&2
    ready_report
    # Applied, but the homeserver is not ready: EXIT_UNREADY. With an error
    # from docker compose as well, the command failed: 1.
    if [ "$up_rc" = 0 ]; then
      echo "the $what is applied, but the homeserver is not healthy: $(ready_reason "$hs_svc")." >&2
    else
      echo "error: docker compose reported an error while starting the stack (above), and the homeserver is not healthy after the $what: $(ready_reason "$hs_svc")." >&2
    fi
    echo "  Look at its log:   eigenmatrix logs $hs_svc   (or: docker compose -p $COMPOSE_PROJECT -f $COMPOSE_FILE logs $hs_svc)" >&2
    if [ "$what" = update ]; then
      echo "  Go back:           eigenmatrix rollback" >&2
      echo "  The versions from before the update are in $PREVIOUS_LOCK." >&2
      echo "  If the new Synapse already changed the database, rollback says so and you" >&2
      echo "  need the backup taken before the update instead (see docs/updating.md)." >&2
    else
      echo "  If the log says the database is too new, this Synapse cannot use it:" >&2
      echo "  restore the backup taken before the update (eigenmatrix restore <archive> --force," >&2
      echo "  see docs/backups.md)." >&2
      echo "  To return to the newer versions instead, run 'eigenmatrix rollback' again." >&2
    fi
    if [ "$up_rc" = 0 ]; then exit "$EXIT_UNREADY"; fi
    exit 1
  fi
  info "the homeserver is healthy and answers its client API"
  stamp_put
  if [ "$up_rc" != 0 ]; then
    info "starting the rest of the stack again now that the homeserver is up"
    if ! compose up -d --remove-orphans; then
      if [ "$what" = update ]; then
        die "docker compose could not start everything after the update, the second time either (see the message above). The homeserver runs on the new versions; 'eigenmatrix rollback' goes back to the ones from before the update"
      fi
      die "docker compose could not start everything after the rollback, the second time either (see the message above). The homeserver runs; 'eigenmatrix rollback' again returns to the newer versions"
    fi
    retire_plain_secrets
    scratch_prune
  fi
  bridges_added_notes
  registrations_verify warn
  double_puppet_load_held
  double_puppet_verify warn
  info "waiting for the other services to become ready (up to $READY_REST seconds)"
  stack_ready "$READY_REST" || true
  bridges_verify warn
  echo
  status_show
}

# The last word of update and rollback: applied and ready, or applied but a
# service is not ready (named; main exits EXIT_UNREADY).
versions_verdict() { # <update|rollback>
  if [ "${#READY_BAD[@]}" = 0 ]; then
    echo
    info "the $1 is applied and every service is ready"
    return 0
  fi
  echo >&2
  ready_report
  if [ "$1" = update ]; then
    echo "the update is applied, but not every service is ready: $(ready_names). It did not succeed: 'eigenmatrix rollback' goes back to the versions from before the update (in $PREVIOUS_LOCK)." >&2
  else
    echo "the rollback is applied, but not every service is ready: $(ready_names). 'eigenmatrix rollback' again returns to the newer versions; a service that cannot use what a newer release wrote needs the backup taken before the update (see docs/updating.md)." >&2
  fi
}

# Every bridge that is switched on, its config built with the image
# versions.lock names for it (update: the new one; rollback, with LOCK_FILE
# the lock it returns to: the older one), writing nothing (bridge_build
# check), before the backup and before anything stops or changes.
bridges_check_images() { # <update|rollback>
  local name what="update was not applied"
  [ "$1" = update ] || what="rollback was not made"
  for name in $BRIDGES; do
    bridge_build "$name" check "the $what: change custom/bridges/$name.yaml, or keep that bridge on the version it has (BRIDGE_${name^^}_VERSION or BRIDGE_${name^^}_IMAGE), then $1 again"
  done
}

UPDATE_SAVED=""; UPDATE_NEW=""
update_abort() { # EXIT trap while new versions are looked up, and while the backup runs
  if [ -n "$UPDATE_SAVED" ] && [ -f "$UPDATE_SAVED" ]; then
    mv -f "$UPDATE_SAVED" "$LOCK_FILE"
    warn "the update stopped before anything was applied; versions.lock is unchanged"
  fi
  if [ -n "$UPDATE_NEW" ] && [ -f "$UPDATE_NEW" ]; then
    rm -f "$UPDATE_NEW"
    warn "the update stopped before anything was applied; versions.lock is unchanged"
  fi
}

cmd_update() {
  local check=0 plan=0 backup=1 arg key img name old_synapse json=0
  local usage="usage: eigenmatrix update [--no-backup] [--force-space] | update --check [--exit-code] [--json] | update --plan [--json]"
  for arg in "$@"; do
    case "$arg" in
      --check) check=1 ;;
      --plan) plan=1 ;;
      --no-backup) backup=0 ;;
      --force-space) SPACE_FORCE=1 ;;
      --exit-code) CHECK_EXIT_CODE=1 ;;
      --json) json=1 ;;
      *) die "$usage" ;;
    esac
  done
  [ "$check$plan" != 11 ] || die "$usage"
  if [ "$plan" = 1 ]; then
    [ "$backup" = 1 ] && [ "$SPACE_FORCE" = 0 ] && [ "$CHECK_EXIT_CODE" = 0 ] || die "$usage"
  elif [ "$check" = 0 ]; then
    [ "$CHECK_EXIT_CODE$json" = 00 ] || die "$usage"
  fi
  check_tools
  if [ "$check" = 1 ]; then update_check; return; fi
  if [ "$plan" = 1 ]; then update_plan; return; fi
  initialised || die "not set up yet; run 'eigenmatrix up' first"
  check_network_subnet
  ensure_secrets

  # 1. Resolve target releases, and check what would refuse them, before
  #    anything stops: an update that is refused, or finds nothing newer,
  #    takes no backup and stops nothing. Until they are all recorded, any
  #    failure puts the old lock file back, so nothing changes by accident.
  [ "$UPDATE_CHANNEL" != release ] || [ -f "$MANIFEST_FILE" ] || die "component manifest $MANIFEST_FILE does not exist"
  touch "$LOCK_FILE"
  UPDATE_SAVED="$LOCK_FILE.before-update"
  cp "$LOCK_FILE" "$UPDATE_SAVED"
  trap update_abort EXIT
  # Each lookup runs in a child process that records its result itself. On
  # a signal, let the running one finish before the lock file is put back,
  # or it would record its result after that.
  trap 'exit 130' INT; trap 'exit 143' TERM
  if [ "$UPDATE_CHANNEL" = release ]; then
    info "checking release $(manifest_release) ($(basename "$MANIFEST_FILE")) for everything not pinned in $(settings_files)"
    local cur man cmp_rc out
    for key in $(unpinned_keys); do
      cur="$(lock_get_in "$UPDATE_SAVED" "$key")"
      man="$(manifest_get "$key")"
      if [ -z "$man" ] || [ -z "$cur" ]; then
        lock_forget "$key"
        continue
      fi
      cmp_rc=0; ref_compare "$cur" "$man" || cmp_rc=$?
      if [ "$cmp_rc" = 3 ] && ! docker image inspect "$man" >/dev/null 2>&1; then
        local cur_v=""
        cur_v="$(local_version "$cur")"; [ -n "$cur_v" ] || cur_v="$(ref_tag "$cur")"
        if ref_floating_tag "$man" || [ -z "$cur_v" ]; then
          out="$(docker pull -q "$man" 2>&1 >/dev/null)" || die "could not pull $man: ${out:-docker gave no reason}"
          cmp_rc=0; ref_compare "$cur" "$man" || cmp_rc=$?
        fi
      fi
      case "$cmp_rc" in
        0) ;; # already on the same build digest
        1) lock_forget "$key" ;;
        *) info "$key: ahead of this release; kept until a release catches up" ;;
      esac
    done
  else
    for key in $(unpinned_keys); do lock_forget "$key"; done
    info "looking up the newest releases for everything not pinned in $(settings_files)"
  fi
  resolve_versions
  for name in $BRIDGES; do img="$(bridge_image "$name")"; done
  # A custom/synapse.yaml the Synapse to run refuses stops the update here,
  # with the old versions.lock put back (update_abort).
  custom_check_image "$SYNAPSE_IMAGE" "the update was not applied: change the file, then update again"
  # So does a custom file of a bridge the bridge's new image refuses (a
  # setting it no longer knows, a value it no longer takes): every bridge
  # that is switched on is built with its new image, writing nothing.
  bridges_check_images update
  trap - EXIT INT TERM

  local commet_upd=0 commet_cur=""
  if [ "$ENABLE_COMMET" = true ] && [ -z "$SET_COMMET_VERSION" ]; then
    release_meta_load
    commet_cur="$(commet_current_version 2>/dev/null || true)"
    [ -z "$RELEASE_COMMET_VERSION" ] || [ "$commet_cur" = "$RELEASE_COMMET_VERSION" ] || commet_upd=1
  fi
  if same_lock "$UPDATE_SAVED" "$LOCK_FILE" && [ "$commet_upd" = 0 ]; then
    rm -f "$UPDATE_SAVED"; UPDATE_SAVED=""
    if [ "$UPDATE_CHANNEL" = release ]; then
      info "everything not pinned in $(settings_files) is already on release $(manifest_release) (or ahead of it); nothing to apply"
    else
      info "everything not pinned in $(settings_files) is already on the newest release; nothing to apply"
    fi
    return 0
  fi
  info "changes (the old versions are saved in $PREVIOUS_LOCK once applied):"
  print_lock_changes "$UPDATE_SAVED" "$LOCK_FILE"
  [ "$commet_upd" = 0 ] || printf "    %-17s %s -> %s\n" "client-commet" "${commet_cur:-(none)}" "$RELEASE_COMMET_VERSION"

  # 2. A coordinated backup of the server as it is, with the old
  #    versions.lock in place (the new one waits beside it), then at once:
  # 3. Apply.
  UPDATE_NEW="$LOCK_FILE.update"
  mv -f "$LOCK_FILE" "$UPDATE_NEW"; mv -f "$UPDATE_SAVED" "$LOCK_FILE"; UPDATE_SAVED=""
  trap update_abort EXIT
  if [ "$backup" = 0 ]; then
    warn "not taking a backup (--no-backup)"
  else
    # Coordinated: the update restarts the stack anyway, and this is the
    # backup to go back to.
    info "taking a coordinated backup before updating"
    # Not "cmd_backup || die": inside || bash ignores errexit in the whole
    # call, so a failing step in the middle of the backup would go unnoticed.
    local brc=0
    set +e; ( set -e; BACKUP_CALLER=update; cmd_backup --coordinated ); brc=$?; set -e
    [ "$brc" != "$EXIT_UNREADY" ] || die "the backup is written, but a service it stopped is not ready again (named above), so nothing was updated. See 'eigenmatrix status'"
    [ "$brc" = 0 ] || die "the backup failed, so nothing was updated. Fix the problem above, or run 'eigenmatrix update --no-backup' to update without one"
  fi
  cp "$LOCK_FILE" "$PREVIOUS_LOCK"; mv -f "$UPDATE_NEW" "$LOCK_FILE"; UPDATE_NEW=""
  trap - EXIT
  [ "$commet_upd" = 0 ] || commet_bundle_ensure update

  #    Apply, and make sure the homeserver comes back.
  apply_versions update

  # 4. Say whether 'rollback' can still work without the backup.
  old_synapse="$(lock_get_in "$PREVIOUS_LOCK" synapse)"
  if [ -n "$old_synapse" ] && [ "$old_synapse" != "$(lock_get synapse)" ]; then
    echo
    if synapse_can_run_on_db "$old_synapse"; then
      info "rollback: possible without restoring a backup ($SCHEMA_NOTE)"
    else
      case $? in
        1) warn "rollback: Synapse changed the database; going back now needs the backup taken before the update ($SCHEMA_NOTE)" ;;
        *) warn "rollback: $SCHEMA_NOTE" ;;
      esac
    fi
  fi
  echo
  cmd_versions
  versions_verdict update
  last_good_save
  version_stamp_write
  topology_stamp_write
  double_puppet_report
}

# ------------------------------------------------------- last-good states ----
#
# Up to 3 last-known-working snapshots kept inside SECRETS_DIR (last-good,
# last-good.1, last-good.2; mode 700, files 600), so they are encrypted when
# secrets are encrypted, backed up cleanly, and never store plaintext secrets
# from config.env or integrations.env. Each holds versions.lock, redacted
# config.env + keyed config.hash, optional redacted integrations.env + keyed
# integrations.hash, tool (version + commit) and when (UTC timestamp).

_last_good_canonical_stream() {
  local line rec="" key="" has_rec=0
  REDACT_Q=""; REDACT_CONT=0
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$REDACT_CONT" = 1 ]; then
      rec+=$'\n'"$line"
      redact_scan_state "$REDACT_Q" "$line"
    else
      [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
      rec="$line"
      has_rec=1
      redact_scan_state "" "$line"
    fi
    if [ "$REDACT_CONT" = 0 ]; then
      key=""
      if [[ $rec =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)\+?= ]]; then
        key="${BASH_REMATCH[2]}"
      fi
      printf '%s\t%s\0' "$key" "$rec"
      rec=""; has_rec=0
    fi
  done
  if [ "$has_rec" = 1 ]; then
    key=""
    if [[ $rec =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)\+?= ]]; then
      key="${BASH_REMATCH[2]}"
    fi
    printf '%s\t%s\0' "$key" "$rec"
  fi
}

last_good_canonical() { # [<file>]
  if [ $# -gt 0 ]; then _last_good_canonical_stream < "$1"
  else _last_good_canonical_stream; fi | LC_ALL=C sort -z -s -t $'\t' -k1,1
}

last_good_hash() { # <file>
  local key="${DIGEST_KEY:-}"
  if [ -z "$key" ] && [ -r "$(secret_file DIGEST_KEY)" ]; then
    key="$(cat "$(secret_file DIGEST_KEY)" 2>/dev/null || true)"
  fi
  [ -n "$key" ] || die "internal error: no DIGEST_KEY for last-good hash"
  { printf '%s\n' "$key"; last_good_canonical "$1"; } | sha256sum | cut -c1-64
}

last_good_same() { # <snapshot dir>
  local d="$1" h=""
  [ -d "$d" ] && [ -f "$d/config.env" ] && [ -f "$d/config.hash" ] && [ -f "$d/tool" ] || return 1
  if [ -f "$LOCK_FILE" ]; then
    [ -f "$d/versions.lock" ] && cmp -s "$LOCK_FILE" "$d/versions.lock" || return 1
  else
    [ ! -f "$d/versions.lock" ] || [ ! -s "$d/versions.lock" ] || return 1
  fi
  [ -f "$CONFIG_FILE" ] || return 1
  h="$(last_good_hash "$CONFIG_FILE")" || exit 1
  [ "$(cat "$d/config.hash" 2>/dev/null || true)" = "$h" ] || return 1
  cmp -s <(last_good_canonical "$d/config.env") <(redact_settings_file "$CONFIG_FILE" | last_good_canonical) || return 1
  if [ -f "$INTEGRATIONS_FILE" ]; then
    [ -f "$d/integrations.env" ] && [ -f "$d/integrations.hash" ] || return 1
    h="$(last_good_hash "$INTEGRATIONS_FILE")" || exit 1
    [ "$(cat "$d/integrations.hash" 2>/dev/null || true)" = "$h" ] || return 1
    cmp -s <(last_good_canonical "$d/integrations.env") <(redact_settings_file "$INTEGRATIONS_FILE" | last_good_canonical) || return 1
  else
    [ ! -f "$d/integrations.env" ] && [ ! -f "$d/integrations.hash" ] || return 1
  fi
  [ "$(cat "$d/tool" 2>/dev/null || true)" = "$(tool_version)" ]
}

last_good_save() {
  [ "${#READY_BAD[@]}" = 0 ] && [ "$INTERNAL_ACCOUNT_BAD" = 0 ] && [ -z "$DOUBLE_PUPPET_REFUSED" ] || return 0
  [ -d "$SECRETS_DIR" ] && [ -f "$CONFIG_FILE" ] || return 0
  # Idempotent: when versions.lock, settings files and tool match the current
  # last-good snapshot, keep existing generations untouched and do not re-seal.
  if last_good_same "$SECRETS_DIR/last-good"; then return 0; fi
  local stage=""
  stage="$(mktemp -d "$SECRETS_DIR/.eigenmatrix-new.last-good.XXXXXX")" || die "could not create staging folder in $SECRETS_DIR"
  chmod 00700 "$stage"
  if ! (
    umask 077 &&
    { if [ -f "$LOCK_FILE" ]; then cat "$LOCK_FILE" > "$stage/versions.lock"; else : > "$stage/versions.lock"; fi; } &&
    redact_settings_file "$CONFIG_FILE" > "$stage/config.env" &&
    last_good_hash "$CONFIG_FILE" > "$stage/config.hash" &&
    { [ ! -f "$INTEGRATIONS_FILE" ] || { redact_settings_file "$INTEGRATIONS_FILE" > "$stage/integrations.env" && last_good_hash "$INTEGRATIONS_FILE" > "$stage/integrations.hash"; }; } &&
    tool_version > "$stage/tool" &&
    date -u +%Y-%m-%dT%H:%M:%SZ > "$stage/when" &&
    chmod 00600 "$stage"/*
  ); then
    rm -rf -- "$stage"
    die "could not stage last-good snapshot in $SECRETS_DIR (is the disk full?); existing last-good snapshots are unchanged"
  fi
  rm -rf -- "$SECRETS_DIR/last-good.2"
  [ ! -d "$SECRETS_DIR/last-good.1" ] || mv -- "$SECRETS_DIR/last-good.1" "$SECRETS_DIR/last-good.2"
  [ ! -d "$SECRETS_DIR/last-good" ]   || mv -- "$SECRETS_DIR/last-good" "$SECRETS_DIR/last-good.1"
  mv -- "$stage" "$SECRETS_DIR/last-good"
  store_seal
  MASK_LOADED=0
}

# Advance shell quoting and backslash-continuation state across <text>, starting
# from quote state <q> ("" | "'" | "$'" | '"'). Sets REDACT_Q and REDACT_CONT
# (1 if the next line continues this value, 0 otherwise).
REDACT_Q=""; REDACT_CONT=0
redact_scan_state() { # <q> <text>
  local q="$1" s="$2" i=0 len="${#2}" c esc=0
  while [ "$i" -lt "$len" ]; do
    c="${s:i:1}"
    if [ "$q" = "'" ]; then
      [ "$c" != "'" ] || q=""
    elif [ "$q" = "\$'" ]; then
      if [ "$esc" = 1 ]; then esc=0
      elif [ "$c" = '\' ]; then esc=1
      elif [ "$c" = "'" ]; then q=""
      fi
    elif [ "$q" = '"' ]; then
      if [ "$esc" = 1 ]; then esc=0
      elif [ "$c" = '\' ]; then esc=1
      elif [ "$c" = '"' ]; then q=""
      fi
    else
      if [ "$esc" = 1 ]; then esc=0
      elif [ "$c" = '\' ]; then esc=1
      elif [ "$c" = '$' ] && [ $((i + 1)) -lt "$len" ] && [ "${s:i+1:1}" = "'" ]; then
        q="\$'"; i=$((i + 1))
      elif [ "$c" = "'" ] || [ "$c" = '"' ]; then q="$c"
      elif [ "$c" = '#' ] && { [ "$i" = 0 ] || [[ ${s:i-1:1} =~ [[:space:]] ]]; }; then
        break
      fi
    fi
    i=$((i + 1))
  done
  REDACT_Q="$q"
  if [ -n "$q" ] || [ "$esc" = 1 ]; then REDACT_CONT=1; else REDACT_CONT=0; fi
}

# Print a settings file with secret setting values, operator LOCAL_* variables,
# command-based secret getters, URL credentials and multi-line continuations of
# redacted values redacted (and any known secret value masked), for
# 'rollback --to last-good*'.
redact_settings_file() { # <file>
  local line prefix name op val upper kind use
  REDACT_Q=""; REDACT_CONT=0
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$REDACT_CONT" = 1 ]; then
      redact_scan_state "$REDACT_Q" "$line"
      continue
    fi
    if [[ $line =~ ^([[:space:]]*#*[[:space:]]*(export[[:space:]]+)?)([A-Za-z_][A-Za-z0-9_]*)(\+?=)(.*)$ ]]; then
      prefix="${BASH_REMATCH[1]}"
      name="${BASH_REMATCH[3]}"
      op="${BASH_REMATCH[4]}"
      val="${BASH_REMATCH[5]}"
      upper="${name^^}"
      kind="${SETTING_KIND[$name]:-}"
      use="${SETTING_USE[$name]:-}"
      if [ "$kind" = secret ] || [ "$use" = secret ] \
         || [ "$name" = SECRETS_IDENTITY_COMMAND ] || [ "$name" = SECRETS_LOCKED_COMMAND ] \
         || [[ $name == LOCAL_* ]] \
         || { [ -z "$use" ] && [[ $upper =~ (PASSWORD|SECRET|TOKEN|KEY|HASH|PASS) ]]; }; then
        printf '%s%s%s<redacted>\n' "$prefix" "$name" "$op"
        case "$prefix" in *'#'*) ;; *) redact_scan_state "" "$val" ;; esac
        continue
      fi
    fi
    printf '%s\n' "$line"
  done < "$1" | sed -E 's#://[^/[:space:]'\''"]+@#://<redacted>@#g' | secret_mask
}

last_good_file_diff() { # <snap file> <cur file> <snap label> <cur label>
  local sf="$1" cf="$2" sl="$3" cl="$4" d="" rc=0 hf="" h=""
  if [ -f "$sf" ] && [ -f "$cf" ]; then
    hf="${sf%.env}.hash"
    if [ -f "$hf" ]; then
      h="$(last_good_hash "$cf")" || exit 1
      if [ "$(cat "$hf" 2>/dev/null || true)" = "$h" ] \
         && cmp -s <(last_good_canonical "$sf") <(redact_settings_file "$cf" | last_good_canonical); then
        return 1
      fi
    fi
    d="$(diff -u -L "$sl" -L "$cl" <(redact_settings_file "$sf") <(redact_settings_file "$cf") 2>/dev/null)" || rc=$?
    case "$rc" in
      0)
        if [ -f "$hf" ]; then
          [ "$(cat "$hf" 2>/dev/null || true)" = "$h" ] && return 1
        else
          cmp -s "$sf" "$cf" && return 1
        fi
        printf -- '--- %s\n+++ %s\n(differs only in redacted secret values)\n' "$sl" "$cl"
        ;;
      1) printf '%s\n' "$d" ;;
      *) warn "could not compute settings diff for $cl (diff exited $rc)"; return 1 ;;
    esac
    return 0
  elif [ -f "$sf" ]; then
    d="$(diff -u -L "$sl" -L "$cl (missing)" <(redact_settings_file "$sf") /dev/null 2>/dev/null)" || rc=$?
    if [ "$rc" -le 1 ]; then printf '%s\n' "$d"
    else warn "could not compute settings diff for $cl (diff exited $rc)"; return 1; fi
    return 0
  elif [ -f "$cf" ]; then
    d="$(diff -u -L "$sl (missing)" -L "$cl" /dev/null <(redact_settings_file "$cf") 2>/dev/null)" || rc=$?
    if [ "$rc" -le 1 ]; then printf '%s\n' "$d"
    else warn "could not compute settings diff for $cl (diff exited $rc)"; return 1; fi
    return 0
  fi
  return 1
}

last_good_settings_diff() { # <snap dir> <label>
  local dir="$1" label="$2" out="" part=""
  if part="$(last_good_file_diff "$dir/config.env" "$CONFIG_FILE" "$label/config.env" "$(basename "$CONFIG_FILE")")"; then
    out+="$part"$'\n'
  fi
  if part="$(last_good_file_diff "$dir/integrations.env" "$INTEGRATIONS_FILE" "$label/integrations.env" "$(basename "$INTEGRATIONS_FILE")")"; then
    out+="$part"$'\n'
  fi
  printf '%s' "$out"
}

cmd_rollback() {
  local force=0 to="" key old_synapse cur_synapse rc restored managed pinned
  local usage="usage: eigenmatrix rollback [--to last-good|last-good.1|last-good.2] [--force]"
  while [ $# -gt 0 ]; do
    case "$1" in
      --force) force=1; shift ;;
      --to) [ $# -ge 2 ] || die "$usage"; to="$2"; shift 2 ;;
      --to=*) to="${1#--to=}"; shift ;;
      *) die "$usage" ;;
    esac
  done
  if [ -n "$to" ]; then
    case "$to" in last-good|last-good.1|last-good.2) ;; *) die "--to $to: expected last-good, last-good.1 or last-good.2" ;; esac
  fi
  check_tools
  initialised || die "not set up yet; run 'eigenmatrix up' first"
  check_network_subnet
  ensure_secrets

  local target_lock="$PREVIOUS_LOCK" target_desc="the versions recorded before the last update" snap_dir="" cfg_diff=""
  if [ -n "$to" ]; then
    snap_dir="$SECRETS_DIR/$to"
    [ -d "$snap_dir" ] && [ -f "$snap_dir/versions.lock" ] \
      || die "nothing to roll back to: $to does not exist (saved after a successful 'up', 'update' or 'rollback')"
    target_lock="$snap_dir/versions.lock"
    target_desc="$to (recorded $(cat "$snap_dir/when" 2>/dev/null || echo unknown), $(cat "$snap_dir/tool" 2>/dev/null || echo unknown))"
    cfg_diff="$(last_good_settings_diff "$snap_dir" "$to")"
  else
    [ -f "$PREVIOUS_LOCK" ] || die "nothing to roll back to: $PREVIOUS_LOCK does not exist (it is written by 'eigenmatrix update')"
  fi

  if same_lock "$target_lock" "$LOCK_FILE"; then
    if [ -n "$to" ] && [ -n "$cfg_diff" ]; then
      info "versions already match $target_desc; settings differ (your settings files were not overwritten):"
      printf '%s' "$cfg_diff"
      return 0
    fi
    die "nothing to roll back: ${to:-$PREVIOUS_LOCK} is the same as versions.lock"
  fi

  # The versions to return to: the target lock file, plus the entries it
  # does not have (components recorded since, for example one switched on
  # after the update), so that nothing has to be looked up.
  restored="$LOCK_FILE.rollback"
  cp "$target_lock" "$restored"
  if [ -f "$LOCK_FILE" ]; then
    for key in $(cut -d= -f1 "$LOCK_FILE"); do
      [ -n "$(lock_get_in "$restored" "$key")" ] || echo "$key=$(lock_get "$key")" >> "$restored"
    done
  fi
  # Pinned and switched-off components do not change, whatever the files say.
  managed="$(unpinned_keys | words)"; pinned="$(pinned_keys | words)"
  local differs=0
  for key in $managed; do [ "$(lock_get_in "$restored" "$key")" = "$(lock_get "$key")" ] || differs=1; done
  if [ "$differs" = 0 ]; then
    rm -f "$restored"
    if [ -n "$to" ] && [ -n "$cfg_diff" ]; then
      info "every unpinned component already matches $target_desc; settings differ (your settings files were not overwritten):"
      printf '%s' "$cfg_diff"
      return 0
    fi
    die "nothing to roll back: for every component that is switched on and not pinned${pinned:+ (pinned: $pinned)}, ${to:-$PREVIOUS_LOCK} names the same version as versions.lock"
  fi
  touch "$LOCK_FILE"

  info "rolling back to $target_desc:"
  print_lock_changes "$LOCK_FILE" "$restored" $managed
  [ -z "$pinned" ] || info "pinned in $(settings_files), so they keep the version set there: $pinned"

  # Synapse cannot run on a database a newer release has changed beyond what
  # it understands. Check before touching anything.
  old_synapse="$(lock_get_in "$restored" synapse)"; cur_synapse="$(lock_get synapse)"
  if ! key_pinned synapse && [ -n "$old_synapse" ] && [ "$old_synapse" != "$cur_synapse" ]; then
    info "checking whether Synapse $(show_version "$old_synapse") can use the database as it is now"
    # An external database is read with the PostgreSQL client image.
    [ "$DATABASE" != external ] || [ -n "$POSTGRES_IMAGE" ] || resolve_postgres
    rc=0; synapse_can_run_on_db "$old_synapse" || rc=$?
    case "$rc" in
      0) info "$SCHEMA_NOTE" ;;
      1) if [ "$force" = 1 ]; then
           warn "$SCHEMA_NOTE; trying anyway (--force)"
         else
           rm -f "$restored"
           die "$SCHEMA_NOTE.
The newer Synapse has already upgraded the database, and the older one would refuse to start.
Restore the backup taken before the update instead (eigenmatrix restore <archive> --force;
see docs/backups.md). Nothing was changed.
('eigenmatrix rollback${to:+ --to $to} --force' tries anyway.)"
         fi ;;
      *) warn "$SCHEMA_NOTE; if the older Synapse refuses to start, restore the backup taken before the update" ;;
    esac
  fi
  if ! key_pinned postgres && [ -n "$(lock_get_in "$restored" postgres)" ] && [ "$(lock_get_in "$restored" postgres)" != "$(lock_get postgres)" ]; then
    info "PostgreSQL goes back to an earlier release (a change of major version is refused: see docs/updating.md)"
  fi
  local b
  for b in $BRIDGES; do
    key_pinned "bridge-$b" && continue
    if [ "$(lock_get_in "$restored" "bridge-$b")" != "$(lock_get "bridge-$b")" ]; then
      warn "bridge '$b' goes back too; a bridge whose newer version changed its database may refuse to start (check 'eigenmatrix logs bridge-$b' afterwards)"
    fi
  done
  if [ "$AUTH" = mas ] && ! key_pinned mas && [ "$(lock_get_in "$restored" mas)" != "$(lock_get mas)" ]; then
    warn "the sign-in service (MAS) goes back too. It starts on a database a newer release has changed (its log names the changes it does not know), but it does not use what only that release wrote; if it refuses to start, restore the backup taken before the update (check 'eigenmatrix logs mas' afterwards)"
  fi

  # A custom/synapse.yaml the Synapse to run refuses stops the rollback.
  local rc_check=0 check_image
  check_image="$(lock_get_in "$restored" synapse)"
  ! key_pinned synapse || check_image="$(resolve_image synapse matrixdotorg/synapse latest "$SET_SYNAPSE_IMAGE" "$SET_SYNAPSE_VERSION")"
  ( custom_check_image "$check_image" "the rollback was not made: change the file, then roll back again" ) || rc_check=$?
  # And the bridges, each built with the image it would go back to.
  [ "$rc_check" != 0 ] || ( LOCK_FILE="$restored"; SYNAPSE_IMAGE="$check_image"; bridges_check_images rollback ) || rc_check=$?
  if [ "$rc_check" != 0 ]; then rm -f "$restored"; exit "$rc_check"; fi

  # Swap the two files, so a second rollback returns to the newer versions.
  cp "$LOCK_FILE" "$LOCK_FILE.tmp-rollback"
  mv -f "$restored" "$LOCK_FILE"
  mv -f "$LOCK_FILE.tmp-rollback" "$PREVIOUS_LOCK"
  apply_versions rollback
  echo
  cmd_versions
  versions_verdict rollback
  last_good_save
  if [ -n "$to" ]; then
    echo
    if [ -n "$cfg_diff" ]; then
      info "settings diff between $to and your current settings (secrets redacted; your files were not overwritten):"
      printf '%s' "$cfg_diff"
    else
      info "settings in $to match your current settings files"
    fi
  fi
  double_puppet_report
}
cmd_down()    { [ $# -eq 0 ] || die "usage: eigenmatrix down"; check_tools; require_init may-be-locked; compose down; }
cmd_restart() {
  check_tools; require_init
  # ('compose restart' does nothing, and says nothing, without containers.)
  [ -n "$(compose ps -aq 2>/dev/null || true)" ] \
    || die "the server has no containers (taken down with 'eigenmatrix down', or never started): there is nothing to restart. 'eigenmatrix up' starts it"
  # 'compose restart' starts a container again as it is, with its mounts: a
  # bridge whose container still uses another folder as /data than the one
  # its files are in (the secrets folder moved: 'secrets enable', 'secrets
  # off', a new SECRETS_DIR) would start with the old one. 'up' makes it
  # again instead.
  local name id src
  enabled_bridges
  for name in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do
    if [ $# -gt 0 ]; then case " $* " in *" bridge-$name "*) ;; *) continue ;; esac; fi
    # shellcheck disable=SC2046
    for id in $(docker ps -aq $(bridge_filter "$name")); do
      src="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Source}}{{end}}{{end}}' "$id")"
      [ "$src" = "$(bridge_dir "$name")" ] \
        || die "bridge '$name': its container uses $src as /data, but its files are in $(bridge_dir "$name") now, so 'restart' would start it with the wrong folder. 'eigenmatrix up' makes it again with that folder (it starts once). Nothing was restarted"
    done
  done
  compose restart "$@"
  # Ready: the services named (their names among the arguments), or all.
  local svc wanted=()
  for svc in $(ready_services); do case " $* " in *" $svc "*) wanted+=("$svc") ;; esac; done
  info "waiting for ${wanted[*]:-the services} to become ready (up to 120 seconds)"
  stack_ready 120 ${wanted[@]+"${wanted[@]}"} || true
}
cmd_logs()    { check_tools; require_init may-be-locked; run_unlock; compose logs -f --tail=100 "$@"; }

http_code() { local c; c="$(curl -s -m 8 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null)" || true; echo "${c:-000}"; }

STATUS_STATS=0
declare -A STAT_CPU=() STAT_MEM_USAGE=() STAT_MEM_LIMIT=() STAT_MEM_PERC=() STAT_UPTIME=()

status_uptime_human() { # <seconds>
  local s="$1"
  if ! [[ $s =~ ^[0-9]+$ ]]; then echo "-"; return 0; fi
  if [ "$s" -ge 86400 ]; then
    printf '%dd %dh' $((s / 86400)) $(((s % 86400) / 3600))
  elif [ "$s" -ge 3600 ]; then
    printf '%dh %dm' $((s / 3600)) $(((s % 3600) / 60))
  elif [ "$s" -ge 60 ]; then
    printf '%dm %ds' $((s / 60)) $((s % 60))
  else
    printf '%ds' "$s"
  fi
}

_stat_clean() {
  local v="$1"
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v%"${v##*[![:space:]]}"}"
  case "$v" in ""|--|N/A|n/a) echo "" ;; *) echo "$v" ;; esac
}

status_collect_stats() {
  STAT_CPU=(); STAT_MEM_USAGE=(); STAT_MEM_LIMIT=(); STAT_MEM_PERC=(); STAT_UPTIME=()
  local rids cname svc started running sep up now_ep cpu mem mperc mu ml
  local -A cname_to_svc=()
  rids="$(compose ps -q 2>/dev/null || true)"
  [ -n "$rids" ] || return 0
  now_ep="$(date -u +%s)"
  # shellcheck disable=SC2086
  while IFS='|' read -r cname svc started running; do
    cname="${cname#/}"
    [ -n "$cname" ] && [ -n "$svc" ] || continue
    cname_to_svc[$cname]="$svc"
    if [ "$running" = true ] && [ -n "$started" ] && [[ $started != 0001-* ]]; then
      sep="$(date -u -d "$started" +%s 2>/dev/null || true)"
      if [[ $sep =~ ^[0-9]+$ ]]; then
        up=$((now_ep - sep))
        [ "$up" -ge 0 ] || up=0
        STAT_UPTIME[$svc]="$up"
      fi
    fi
  done < <(timeout 5 docker inspect -f '{{.Name}}|{{index .Config.Labels "com.docker.compose.service"}}|{{.State.StartedAt}}|{{.State.Running}}' $rids 2>/dev/null || true)
  # shellcheck disable=SC2086
  while IFS=$'\t' read -r cname cpu mem mperc; do
    cname="${cname#/}"
    svc="${cname_to_svc[$cname]:-}"
    [ -n "$svc" ] || continue
    cpu="$(_stat_clean "${cpu%\%}")"
    mperc="$(_stat_clean "${mperc%\%}")"
    mu=""; ml=""
    if [[ $mem == *" / "* ]]; then
      mu="$(_stat_clean "${mem%% / *}")"
      ml="$(_stat_clean "${mem#* / }")"
    elif [ -n "$mem" ]; then
      mu="$(_stat_clean "$mem")"
    fi
    STAT_CPU[$svc]="$cpu"
    STAT_MEM_USAGE[$svc]="$mu"
    STAT_MEM_LIMIT[$svc]="$ml"
    STAT_MEM_PERC[$svc]="$mperc"
  done < <(timeout 10 docker stats --no-stream --format '{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}' $rids 2>/dev/null || true)
}

status_docker_root() {
  local droot
  droot="$(timeout 5 docker info --format '{{.DockerRootDir}}' 2>/dev/null || true)"
  if [ -z "$droot" ] && [ -d /var/lib/docker ]; then droot=/var/lib/docker; fi
  printf '%s' "$droot"
}

status_df_stats() { # <path> -> "<used_bytes> <avail_bytes> <total_bytes> <free_percent>"
  local p="$1" out="" tk="" uk="" ak=""
  [ -n "$p" ] || return 1
  p="$(space_where "$p")"
  while :; do
    out="$(st_cmd df -Pk -- "$p" 2>/dev/null | awk 'NR == 2 { print $2, $3, $4 }')" || out=""
    if [[ $out =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]]; then
      read -r tk uk ak <<<"$out"
      if [ "$tk" -gt 0 ]; then
        echo "$((uk * 1024)) $((ak * 1024)) $((tk * 1024)) $((ak * 100 / tk))"
        return 0
      fi
    fi
    [ "$p" != / ] || return 1
    p="$(dirname -- "$p")"
  done
}

status_storage_entry_json() { # <path>
  local p="$1" used="" avail="" total="" fp=""
  if [ -z "$p" ]; then
    printf '{"path": null, "used_bytes": null, "avail_bytes": null, "total_bytes": null, "free_percent": null}'
    return 0
  fi
  read -r used avail total fp < <(status_df_stats "$p" || true) || true
  printf '{"path": %s, "used_bytes": %s, "avail_bytes": %s, "total_bytes": %s, "free_percent": %s}' \
    "$(json_str "$p")" "$(json_num "$used")" "$(json_num "$avail")" "$(json_num "$total")" "$(json_num "$fp")"
}

status_json_storage() {
  local droot; droot="$(status_docker_root)"
  printf '{\n    "data_dir": %s,\n    "media_dir": %s,\n    "backup_dir": %s,\n    "docker_root": %s\n  }' \
    "$(status_storage_entry_json "$DATA_DIR")" \
    "$(status_storage_entry_json "$MEDIA_DIR")" \
    "$(status_storage_entry_json "$BACKUP_DIR")" \
    "$(status_storage_entry_json "$droot")"
}

status_show_stats() {
  local svc cpu mu ml mp up droot label p used avail total fp
  status_collect_stats
  echo
  echo "Resource usage:"
  printf '  %-20s %-8s %-22s %-8s %s\n' "SERVICE" "CPU %" "MEMORY" "MEM %" "UPTIME"
  while IFS= read -r svc; do
    [ -n "$svc" ] || continue
    cpu="${STAT_CPU[$svc]:--}"
    mu="${STAT_MEM_USAGE[$svc]:-}"
    ml="${STAT_MEM_LIMIT[$svc]:-}"
    mp="${STAT_MEM_PERC[$svc]:--}"
    up="${STAT_UPTIME[$svc]:-}"
    local mem_disp="-"
    [ -z "$mu" ] || mem_disp="$mu${ml:+ / $ml}"
    printf '  %-20s %-8s %-22s %-8s %s\n' "$svc" \
      "$([ "$cpu" = - ] && echo "-" || echo "${cpu}%")" \
      "$mem_disp" \
      "$([ "$mp" = - ] && echo "-" || echo "${mp}%")" \
      "$(status_uptime_human "$up")"
  done < <(ready_services)
  droot="$(status_docker_root)"
  echo
  echo "Storage:"
  for label in data_dir media_dir backup_dir docker_root; do
    case "$label" in
      data_dir)    p="$DATA_DIR" ;;
      media_dir)   p="$MEDIA_DIR" ;;
      backup_dir)  p="$BACKUP_DIR" ;;
      docker_root) p="$droot" ;;
    esac
    used=""; avail=""; total=""; fp=""
    [ -z "$p" ] || read -r used avail total fp < <(status_df_stats "$p" || true) || true
    if [ -n "$total" ]; then
      printf '  %-12s %-32s %s used / %s total (%s free, %s%%)\n' \
        "$label" "$p" "$(space_human "$used")" "$(space_human "$total")" "$(space_human "$avail")" "$fp"
    else
      printf '  %-12s %s (unavailable)\n' "$label" "${p:--}"
    fi
  done
}

cmd_status() {
  STATUS_STATS=0
  local a
  for a in "$@"; do
    case "$a" in
      --json) ;;
      --stats) STATUS_STATS=1 ;;
      -h|--help) echo "usage: eigenmatrix status [--json] [--stats]"; return 0 ;;
      *) die "usage: eigenmatrix status [--json] [--stats]" ;;
    esac
  done
  if [ "$JSON_OUT" = 1 ]; then
    check_tools; require_init may-be-locked
    note_env_settings
    stack_ready 0 || true
    status_json
    return 0
  fi
  tool_version
  status_show
  [ "$STATUS_STATS" = 0 ] || status_show_stats
  # One look, no waiting: a service that is not running or not healthy is
  # named, and the exit code is EXIT_UNREADY (main).
  stack_ready 0 || ready_report
}

# The document of 'status --json' (docs/monitoring.md): what stack_ready 0
# found (READY_C, READY_BAD), each service's image, the web services as the
# reverse proxy reaches them (web_code, as status shows them), the bridges,
# the secrets and the last backup. Its exit_code is the one main exits with
# (ready_exit). With --stats, adds per-service resource metrics and storage.
status_json() {
  local svc st health restarts started code policy state ready items="" ids img imgid fin since v storage_tail=""
  local -A image=() image_id=() finished=()
  mask_load
  [ "$STATUS_STATS" = 0 ] || status_collect_stats
  ids="$(compose ps -aq 2>/dev/null || true)"
  if [ -n "$ids" ]; then
    # shellcheck disable=SC2086
    while IFS='|' read -r svc img imgid fin; do
      [ -z "$svc" ] || { image[$svc]="$img"; image_id[$svc]="$imgid"; finished[$svc]="$fin"; }
    done < <(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}|{{.Config.Image}}|{{.Image}}|{{.State.FinishedAt}}' $ids 2>/dev/null || true)
  fi
  while IFS= read -r svc; do
    [ -n "$svc" ] || continue
    st=""; health=""; started=""; since=""
    if [ -n "${READY_C[$svc]-}" ]; then
      IFS='|' read -r st health restarts started code policy <<<"${READY_C[$svc]}"
      case "$st" in
        running) case "$health" in unhealthy) state=unhealthy ;; starting) state=starting ;; *) state=running ;; esac
                 since="$started" ;;
        restarting) state=starting; since="$started" ;;
        *) state=stopped; since="${finished[$svc]-}" ;;
      esac
    else
      state=missing
    fi
    case "$since" in 0001-*) since="" ;; esac
    if ready_failed "$svc"; then ready=0; else ready=1; fi
    v=""; [ -z "${image[$svc]-}" ] || v="$(local_version "${image[$svc]}")"
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$svc"), \"state\": \"$state\", \"ready\": $(json_bool "$ready")"
    items+=", \"health\": $([ -n "$health" ] && json_str "$health" || echo null)"
    items+=", \"image\": $([ -n "${image[$svc]-}" ] && json_mstr "${image[$svc]}" || echo null)"
    items+=", \"version\": $([ -n "$v" ] && json_mstr "$v" || echo null)"
    items+=", \"since\": $([ -n "$since" ] && json_str "$since" || echo null)"
    items+=", \"reason\": $(ready_failed "$svc" && json_mstr "$(ready_reason "$svc")" || echo null)"
    if [ "$STATUS_STATS" = 1 ]; then
      items+=", \"cpu_percent\": $(json_float "${STAT_CPU[$svc]-}")"
      items+=", \"mem_usage\": $([ -n "${STAT_MEM_USAGE[$svc]-}" ] && json_str "${STAT_MEM_USAGE[$svc]}" || echo null)"
      items+=", \"mem_limit\": $([ -n "${STAT_MEM_LIMIT[$svc]-}" ] && json_str "${STAT_MEM_LIMIT[$svc]}" || echo null)"
      items+=", \"mem_percent\": $(json_float "${STAT_MEM_PERC[$svc]-}")"
      items+=", \"uptime_seconds\": $(json_num "${STAT_UPTIME[$svc]-}")"
    fi
    items+="}"
  done < <(ready_services)
  [ "$STATUS_STATS" = 0 ] || storage_tail=$',\n  "storage": '"$(status_json_storage)"
  json_write "{
  \"schema\": $JSON_SCHEMA,
  $(json_tool),
  \"server_name\": $(json_str "$MATRIX_SERVER_NAME"),
  \"ready\": $(json_bool "$([ "${#READY_BAD[@]}" = 0 ] && echo 1)"),
  \"exit_code\": $([ "${#READY_BAD[@]}" = 0 ] && echo 0 || echo "$EXIT_UNREADY"),
  \"busy\": $(json_bool "$LOCK_BUSY"),
  \"services\": [$items
  ],
  \"bridges\": [$(status_json_bridges)
  ],
  \"endpoints\": [$(status_json_endpoints)
  ],
  \"sign_in\": {\"auth\": \"$AUTH\", \"provider\": $(json_bool "$([ -n "$OIDC_ISSUER" ] && echo 1)"), \"passwords\": $(json_bool "$PASSWORD_LOGIN"), \"emergency\": $(json_bool "$(auth_emergency_on && echo 1)")},
  \"secrets\": {\"encrypted\": $(json_bool "$(store_on && echo 1)"), \"locked\": $(json_bool "$(store_locked && echo 1)"), \"saved\": $(if store_on && store_unlocked; then json_bool "$(store_ahead || echo 1)"; else echo null; fi)},
  \"backup\": $(status_json_backup),
  \"media\": {\"path\": $(json_str "$MEDIA_DIR"), \"separate\": $(json_bool "$MEDIA_SEPARATE"), \"present\": $(json_bool "$(st_cmd test -d "$MEDIA_DIR" && echo 1)")},
  \"file_systems\": [$(status_json_fs)
  ]$storage_tail
}"
}

# The file systems of DATA_DIR, MEDIA_DIR (outside DATA_DIR) and BACKUP_DIR,
# each once, as status_space shows them: the folders on it, where it is
# mounted, its size and what is free (bytes), and the share that is free.
status_json_fs() {
  local label path dev seen=" " total="" free="" mnt="" items="" roles r
  declare -A who=() where=()
  for label in DATA_DIR MEDIA_DIR BACKUP_DIR; do
    case "$label" in MEDIA_DIR) [ "$MEDIA_SEPARATE" = 1 ] || continue ;; esac
    path="${!label}"
    dev="$(space_dev "$path")" || continue
    case "$seen" in *" $dev "*) ;; *) seen="$seen$dev "; where[$dev]="$path" ;; esac
    who[$dev]="${who[$dev]:+${who[$dev]} }$label"
  done
  for dev in $seen; do
    path="${where[$dev]}"; total=""; free=""; mnt=""
    read -r total free mnt < <(space_df k "$path" || true) || true
    roles=""; for r in ${who[$dev]}; do roles+="${roles:+, }$(json_str "$r")"; done
    if [ -n "${free:-}" ] && [ "${total:-0}" != 0 ]; then
      items+="${items:+,}"$'\n'"    {\"roles\": [$roles], \"path\": $(json_str "$path"), \"mount\": $(json_str "$mnt"), \"size_bytes\": $((total * 1024)), \"free_bytes\": $((free * 1024)), \"free_percent\": $((free * 100 / total))}"
    else
      items+="${items:+,}"$'\n'"    {\"roles\": [$roles], \"path\": $(json_str "$path"), \"mount\": null, \"size_bytes\": null, \"free_bytes\": null, \"free_percent\": null}"
    fi
  done
  printf '%s' "$items"
}

# The bridges switched on: whether eigenmatrix can use each (not left out:
# bridges_trouble), its container's state and whether it is ready.
status_json_bridges() {
  local name items="" st on why
  [ "$(store_locked && echo 1)" = 1 ] || enabled_bridges
  for name in $BRIDGES; do
    on=0; case " ${ENABLED_BRIDGES[*]-} " in *" $name "*) on=1 ;; esac
    st=missing
    if [ -n "${READY_C[bridge-$name]-}" ]; then
      case "${READY_C[bridge-$name]%%|*}" in running) st=running ;; restarting) st=starting ;; *) st=stopped ;; esac
    fi
    why="${BRIDGE_TROUBLE[$name]-}"
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$name"), \"enabled\": $(json_bool "$on"), \"state\": \"$st\""
    items+=", \"ready\": $(json_bool "$(ready_failed "bridge-$name" || [ "$st" = missing ] || echo 1)")"
    items+=", \"problem\": $([ -n "$why" ] && json_mstr "$why" || echo null)}"
  done
  printf '%s' "$items"
}

# Each web service as the reverse proxy reaches it (as status shows them):
# the address and the HTTP status it answers with (000: none). Not asked
# while the secrets are locked (status does not either).
status_json_endpoints() {
  local items="" l role path
  ! store_locked || return 0
  l="homeserver /_matrix/client/versions"
  [ "$ENABLE_FEDERATION" != true ] || l+=$'\n'"homeserver /_matrix/federation/v1/version"
  [ "$ENABLE_ELEMENT" != true ] || l+=$'\n'"element /"
  local _c
  for _c in $EXTRA_CLIENTS; do
    ! client_enabled "$_c" || l+=$'\n'"$_c /"
  done
  [ "$ENABLE_WELLKNOWN" != true ] || l+=$'\n'"wellknown /.well-known/matrix/server"
  [ "$ENABLE_CALLS" != true ] || l+=$'\n'"calls /livekit/sfu/"$'\n'"calls /livekit/jwt/healthz"
  [ "$ENABLE_WEBHOOKS" != true ] || l+=$'\n'"webhooks /live"
  [ "$ENABLE_SYGNAL" != true ] || l+=$'\n'"sygnal /_matrix/push/v1/notify"
  [ "$ENABLE_NTFY" != true ] || l+=$'\n'"ntfy /v1/health"
  [ "$ENABLE_MAUBOT" != true ] || l+=$'\n'"maubot /_matrix/maubot/v1/features"
  while read -r role path; do
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$role"), \"url\": $(json_mstr "$(web_base "$role")$path"), \"code\": $(json_str "$(web_code "$role" "$path")")}"
  done <<<"$l"
  printf '%s' "$items"
}

# The last backup, from the record status reads (status_backup_record), plus
# separate verification and restore-drill records (DATA_DIR/backup.state).
status_json_backup_state() {
  local v_json=null d_json=null
  if [ -e "$BACKUP_STATE" ] && [ ! -r "$BACKUP_STATE" ]; then
    printf '"verify": null, "drill": null'
    return 0
  fi
  local vt="" varch="" vmode="" vdays="" vft="" vfarch="" vfmode="" vfreason="" vlast="" vfailed=0
  read -r vt varch vmode <<<"$(backup_state_verify_ok)"
  read -r vft vfarch vfmode vfreason <<<"$(backup_state_verify_failed)"
  vlast="$(backup_state_verify_last)"
  [ "$vlast" != failed ] || vfailed=1
  [ -z "$vt" ] || vdays="$(backup_age_days "$vt")"
  v_json="$(printf '{"last_at": %s, "mode": %s, "archive": %s, "age_days": %s, "last_failed": %s, "failed_at": %s, "failed_reason": %s}' \
    "$([ -n "$vt" ] && json_str "$vt" || echo null)" \
    "$([ -n "$vmode" ] && json_str "$vmode" || echo null)" \
    "$([ -n "$varch" ] && json_mstr "$varch" || echo null)" \
    "$(json_num "$vdays")" \
    "$(json_bool "$vfailed")" \
    "$([ "$vfailed" = 1 ] && [ -n "$vft" ] && json_str "$vft" || echo null)" \
    "$([ "$vfailed" = 1 ] && [ -n "$vfreason" ] && json_mstr "$vfreason" || echo null)")"

  local dt="" darch="" ddays="" dft="" dfarch="" dfstep="" dlast="" dfailed=0 dstatus=""
  read -r dt darch <<<"$(backup_state_drill_ok)"
  read -r dft dfarch dfstep <<<"$(backup_state_drill_failed)"
  dlast="$(backup_state_drill_last)"
  if [ "$dlast" = failed ]; then dfailed=1; dstatus=failed
  elif [ "$dlast" = ok ]; then dstatus=ok; fi
  [ -z "$dt" ] || ddays="$(backup_age_days "$dt")"
  d_json="$(printf '{"last_at": %s, "archive": %s, "age_days": %s, "status": %s, "last_failed": %s, "failed_at": %s, "failed_step": %s}' \
    "$([ -n "$dt" ] && json_str "$dt" || echo null)" \
    "$([ -n "$darch" ] && json_mstr "$darch" || echo null)" \
    "$(json_num "$ddays")" \
    "$([ -n "$dstatus" ] && json_str "$dstatus" || echo null)" \
    "$(json_bool "$dfailed")" \
    "$([ "$dfailed" = 1 ] && [ -n "$dft" ] && json_str "$dft" || echo null)" \
    "$([ "$dfailed" = 1 ] && [ -n "$dfstep" ] && json_str "$dfstep" || echo null)")"

  printf '"verify": %s, "drill": %s' "$v_json" "$d_json"
}

status_json_backup() {
  local t ft days stale=0 last_failed=0
  if [ -e "$BACKUP_RECORD" ] && [ ! -r "$BACKUP_RECORD" ]; then echo null; return 0; fi
  t="$(backup_record_get ok_time)"; ft="$(backup_record_get failed_time)"
  [ -z "$ft" ] || [ "$(backup_record_get last)" != failed ] || last_failed=1
  days=""; [ -z "$t" ] || days="$(backup_age_days "$t")"
  if [ -z "$t" ] || { [ "$BACKUP_MAX_AGE_DAYS" -gt 0 ] && [ -n "$days" ] && [ "$days" -ge "$BACKUP_MAX_AGE_DAYS" ]; }; then stale=1; fi
  printf '{"last_at": %s, "last_kind": %s, "age_days": %s, "stale": %s, "encrypted": %s, "last_failed": %s, "failed_at": %s, %s}' \
    "$([ -n "$t" ] && json_str "$t" || echo null)" \
    "$([ -n "$t" ] && json_str "$(backup_kind_word "$(backup_record_get ok_coordinated)")" || echo null)" \
    "$(json_num "$days")" "$(json_bool "$stale")" \
    "$([ -n "$t" ] && json_bool "$([ "$(backup_record_get ok_encrypted)" = yes ] && echo 1)" || echo null)" \
    "$(json_bool "$last_failed")" "$([ "$last_failed" = 1 ] && json_str "$ft" || echo null)" \
    "$(status_json_backup_state)"
}

# What 'status' shows; also at the end of up, update and rollback.
status_show() {
  check_tools; require_init may-be-locked
  ! auth_emergency_on || { auth_emergency_note; echo; }
  note_env_settings
  compose ps --format 'table {{.Service}}\t{{.State}}\t{{.Status}}'
  if store_locked; then
    echo
    echo "secrets                 LOCKED: kept encrypted in $SECRETS_STORE and not open, so the services that"
    echo "                        read them cannot start. 'eigenmatrix secrets unlock', then 'eigenmatrix up'"
    # (the proxy's container needs no secret)
    if [ -n "$PROXY_NETWORK" ] && [ -n "$PROXY_CONTAINER" ]; then
      echo "reverse proxy           on the Docker network $PROXY_NETWORK"
      status_proxy_container
    fi
    return 0
  fi
  bridges_trouble
  # Each web service as the reverse proxy reaches it (web_base).
  echo
  echo "homeserver client API   $(web_base homeserver)  ->  $(web_code homeserver /_matrix/client/versions)"
  [ "$ENABLE_FEDERATION" = true ] && echo "homeserver federation   $(web_base homeserver)  ->  $(web_code homeserver /_matrix/federation/v1/version)"
  [ "$ENABLE_ELEMENT" = true ] && echo "web client              $(web_base element)  ->  $(web_code element /)"
  local _c
  for _c in $EXTRA_CLIENTS; do
    ! client_enabled "$_c" || printf '%-23s %s  ->  %s\n' "web client ($_c)" "$(web_base "$_c")" "$(web_code "$_c" /)"
  done
  [ "$ENABLE_WELLKNOWN" = true ] && echo "lookup files            $(web_base wellknown)  ->  $(web_code wellknown /.well-known/matrix/server)"
  [ "$ENABLE_COTURN" != true ] || status_coturn
  if [ "$ENABLE_CALLS" = true ]; then
    echo "call media server       $(web_base calls)/livekit/sfu/  ->  $(web_code calls /livekit/sfu/)"
    echo "call authorisation      $(web_base calls)/livekit/jwt/  ->  $(web_code calls /livekit/jwt/healthz)"
    echo "                        media ports $CALLS_TCP_PORT/tcp and $CALLS_UDP_PORT/udp"
    calls_media_address
    if [ -n "$MEDIA_ADDR" ]; then
      echo "                        announced at $MEDIA_ADDR ($MEDIA_SRC)"
    else
      echo "                        announced address not known yet (not in the media server's log)"
    fi
  fi
  if [ "$ENABLE_WEBHOOKS" = true ]; then
    echo "webhooks                $(web_base webhooks)/live  ->  $(web_code webhooks /live)   (public: $(webhooks_url_prefix)<id>)"
  fi
  if [ "$ENABLE_DRAUPNIR" = true ]; then
    echo "draupnir                @$DRAUPNIR_USERNAME:$MATRIX_SERVER_NAME   (management room: $(draupnir_management_room_value))"
  fi
  if [ "$ENABLE_SYGNAL" = true ]; then
    echo "sygnal push gateway     $(web_base sygnal)/_matrix/push/v1/notify  ->  $(web_code sygnal /_matrix/push/v1/notify)   (public: https://$SYGNAL_HOST/_matrix/push/v1/notify)"
  fi
  if [ "$ENABLE_NTFY" = true ]; then
    echo "ntfy UnifiedPush        $(web_base ntfy)/v1/health  ->  $(web_code ntfy /v1/health)   (public: https://$NTFY_HOST)"
  fi
  if [ "$ENABLE_MAUBOT" = true ]; then
    echo "maubot                  $(web_base maubot)/_matrix/maubot/v1/features  ->  $(web_code maubot /_matrix/maubot/v1/features)   (public: https://$MAUBOT_HOST/_matrix/maubot/)"
    if [ "$ENABLE_FORGEJO_BOT" = true ]; then
      echo "forgejo bot             OAuth redirect URI $(maubot_forgejo_redirect_uri)   (commands: !forgejo)"
    fi
  fi
  if [ "$ENABLE_AI_BOT" = true ]; then
    echo "baibot AI chatbot       @$AI_BOT_USERNAME:$MATRIX_SERVER_NAME   (provider: $AI_BOT_PROVIDER, model: $AI_BOT_MODEL)"
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ]; then
    local _fb_hook
    if [ -n "$FETCHERY_NETWORK" ]; then
      _fb_hook="network $FETCHERY_NETWORK (http://fetchery-bot:8090/webhook)"
    elif [ -z "$PROXY_NETWORK" ]; then
      _fb_hook="http://127.0.0.1:$FETCHERY_BOT_WEBHOOK_PORT/webhook"
    else
      _fb_hook="internal (http://fetchery-bot:8090/webhook)"
    fi
    echo "fetchery-bot            @$FETCHERY_BOT_USERNAME:$MATRIX_SERVER_NAME   (Fetchery: $FETCHERY_URL, webhook: $_fb_hook)"
  fi
  if [ "$ENABLE_MUSIC_BOT" = true ]; then
    echo "music-bot               @$MUSIC_BOT_USERNAME:$MATRIX_SERVER_NAME   (cache limit: ${MUSIC_BOT_CACHE_MAX_MB}MB, isolated network: ${COMPOSE_PROJECT}_musicbot${MUSIC_BOT_MEDIA_NETWORK:+, media: $MUSIC_BOT_MEDIA_NETWORK})"
  fi
  if [ "$AUTH" = mas ]; then status_mas
  elif [ -n "$OIDC_ISSUER" ] && [ "$(auth_state_get mode)" != mas ]; then
    echo "sign-in provider        $OIDC_ISSUER, through the homeserver$([ "$PASSWORDS" = true ] && echo ', and local passwords' || echo ' only')"
    echo "                        provider's redirect URI $(synapse_oidc_callback_url)"
    ! oidc_backchannel_on || echo "                        back-channel logout URI $(synapse_oidc_backchannel_url)"
  elif [ "$(auth_state_get mode)" = mas ]; then
    echo "sign-in                 AUTH=$AUTH is set, but this server signs in through the sign-in service (AUTH=mas); set it again"
  fi
  status_proxy_hop
  status_secrets
  status_backups
  status_space
  status_appdata_backup
  return 0
}

