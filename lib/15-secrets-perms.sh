# shellcheck shell=bash
# ----------------------------------------------------- one-off containers ----
#
# Every container eigenmatrix starts for a moment (a bridge's yq and shell
# runs, its setup and the registration it is made to generate, Synapse's key
# and schema tools, the PostgreSQL client tools, syn2mas, doctor's look
# through the proxy network, the checks of an image) is started by oneoff,
# which runs 'docker run --rm' with the options given and adds:
#   --read-only     nothing it does is written into the container's own
#                   layer, which Docker keeps on disk (under /var/lib/docker)
#                   until the container is removed, and after a crash for good;
#   /tmp            a tmpfs, for what the tools write as scratch;
#   every folder the image declares as a VOLUME and the options do not mount:
#                   a tmpfs of its own (root's, or the --user's, 700). Without
#                   it Docker makes an anonymous volume on disk for it
#                   (/var/lib/docker/volumes), which '--rm' removes only when
#                   the container ends normally: the mautrix images declare
#                   /data, where a bridge's tools write its config;
#   no new privileges and no Linux capability (--security-opt
#                   no-new-privileges, --cap-drop ALL), as the services; a
#                   caller that needs some names a set of ONEOFF_CAPS with
#                   --caps <set> (docs/security.md, "The containers eigenmatrix
#                   starts");
#   a label         eigenmatrix.oneoff=<COMPOSE_PROJECT>, by which the test suite
#                   finds them in Docker's events.
# What such a container must know that is secret comes through a mount (of a
# file or folder in the secrets folder) or its standard input, never its
# environment or its arguments: Docker writes those to disk with the
# container's configuration while it exists.
ONEOFF_TMPFS="size=16m"
ONEOFF_LABEL="eigenmatrix.oneoff"
# A --mount bind (type=bind,src=...,dst=...[,readonly]) as -v's
# <src>:<dst>:<ro|rw>,z, which carries the SELinux label.
oneoff_mount_as_v() { # <--mount value>
  local f src="" dst="" mode=rw
  local IFS=,
  for f in $1; do
    case "$f" in
      src=*|source=*) src="${f#*=}" ;;
      dst=*|target=*|destination=*) dst="${f#*=}" ;;
      readonly|ro|readonly=true|ro=true) mode=ro ;;
    esac
  done
  printf '%s:%s:%s,z' "$src" "$dst" "$mode"
}
# The capabilities a one-off container may keep, by name (oneoff --caps):
#   bridge-files  a bridge's yq and shell runs, its config written when it
#                 is built, and the registration it generates: they run as
#                 root in the bridge's folder (RUN_UID's, 700), which needs
#                 DAC_OVERRIDE to enter and write it, and give what they
#                 wrote to RUN_UID (CHOWN; BRIDGE_OWN); a copy made with its
#                 owner and mode (cp -p, BRIDGE_REG_STAGED; BRIDGE_STAGED is
#                 given its owner, then its mode) gets the mode after the
#                 owner (FOWNER). Its image's start script does not
#                 switch user there (it ends before su-exec).
#   read-as-root  custom/synapse.yaml checked as root (custom_merge), a
#                 bridge's config built (bridge_build), which keeps keys of
#                 its config and its registration: they read files mounted
#                 read-only that are RUN_UID's, the secrets or the bridge's config
#                 (DAC_READ_SEARCH: read only).
declare -A ONEOFF_CAPS=([bridge-files]="CHOWN DAC_OVERRIDE FOWNER" [read-as-root]="DAC_READ_SEARCH")
ONEOFF_KEEP=0
ONEOFF_TIMEOUT=0
oneoff() { # <image> [docker run options...] -- [command and arguments...]
  local image="$1" opts=() targets=" " user="" v t c rm=(--rm)
  [ "$ONEOFF_KEEP" = 0 ] || rm=()
  shift
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    case "$1" in
      -v|--volume) t="${2#*:}"; targets+="${t%%:*} " ;;
      --mount) t="${2#*dst=}"; [ "$t" != "$2" ] || t="${2#*target=}"; [ "$t" != "$2" ] || t="${2#*destination=}"; targets+="${t%%,*} " ;;
      -u|--user) user="$2" ;;
    esac
    # (BIND_SELINUX_LABEL=shared: each bind with the label containers share,
    # :z. --mount takes no label, so a bind given that way becomes a -v.)
    if [ "$BIND_SELINUX_LABEL" = shared ] && [ $# -ge 2 ]; then
      case "$1 $2" in
        "-v "*|"--volume "*) t="${2#*:}"; case "$t" in *:*) set -- "$1" "$2,z" "${@:3}" ;; *) set -- "$1" "$2:z" "${@:3}" ;; esac ;;
        "--mount type=bind,"*) set -- -v "$(oneoff_mount_as_v "$2")" "${@:3}" ;;
      esac
    fi
    case "$1" in
      --caps) [ -n "${ONEOFF_CAPS[$2]-}" ] || die "internal: no ONEOFF_CAPS set '$2'"
        for c in ${ONEOFF_CAPS[$2]}; do opts+=(--cap-add "$c"); done; shift 2; continue ;;
      -v|--volume|--mount|-u|--user|-w|--workdir|-e|--env|--entrypoint|--network|--network-alias|--name|--label|--tmpfs|--memory)
        opts+=("$1" "$2"); shift 2 ;;
      *) opts+=("$1"); shift ;;
    esac
  done
  [ "${1:-}" != -- ] || shift
  # The image's own list of volumes (pulled first if it is not here: 'docker
  # run' would pull it anyway, and an unknown list cannot be covered).
  if [ -n "$PLAN_SHADOW" ]; then
    docker image inspect "$image" >/dev/null 2>&1 \
      || die "$image is not pulled locally (config plan does not pull images); pull it or run 'eigenmatrix up'"
  else
    docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image" >/dev/null \
      || die "could not pull $image"
  fi
  local vols uid=0 gid=0
  vols="$(docker image inspect -f '{{range $k, $v := .Config.Volumes}}{{println $k}}{{end}}' "$image")" \
    || die "could not read the volumes $image declares"
  if [ -n "$user" ]; then uid="${user%%:*}"; gid="${user#*:}"; [ "$gid" != "$user" ] || gid="$uid"; fi
  case "$targets" in *" /tmp "*) ;; *) opts+=(--tmpfs "/tmp:rw,nosuid,nodev,$ONEOFF_TMPFS,mode=1777") ;; esac
  targets+="/tmp "
  while IFS= read -r v; do
    [ -n "$v" ] || continue
    v="${v%/}"; [ -n "$v" ] || v=/
    case "$targets" in *" $v "*) continue ;; esac
    opts+=(--tmpfs "$v:rw,nosuid,nodev,$ONEOFF_TMPFS,mode=0700,uid=$uid,gid=$gid")
    targets+="$v "
  done <<<"$vols"
  if [ "$ONEOFF_TIMEOUT" -gt 0 ]; then
    timeout "$ONEOFF_TIMEOUT" docker run ${rm[@]+"${rm[@]}"} --read-only --cap-drop ALL --security-opt no-new-privileges:true \
      --label "$ONEOFF_LABEL=$COMPOSE_PROJECT" "${opts[@]}" "$image" "$@"
  else
    docker run ${rm[@]+"${rm[@]}"} --read-only --cap-drop ALL --security-opt no-new-privileges:true \
      --label "$ONEOFF_LABEL=$COMPOSE_PROJECT" "${opts[@]}" "$image" "$@"
  fi
}

synapse_db_compat() {
  if [ "$DATABASE" = bundled ] && [ -z "$(compose ps -q --status running postgres 2>/dev/null)" ]; then
    # (Not on a network made for another range, which only 'up' makes anew.)
    ! stack_net_stale || return 0
    compose up -d --wait postgres >/dev/null 2>&1 || return 0
  fi
  db_psql -tAc 'SELECT compat_version FROM schema_compat_version' 2>/dev/null | tr -d '[:space:]' || true
}

# Can <image> run on the database as it is now? Sets SCHEMA_NOTE and returns
# 0 (yes), 1 (no: needs the backup) or 2 (could not tell).
SCHEMA_NOTE=""
synapse_can_run_on_db() { # <image>
  local code db v; v="$(show_version "$1")"
  code="$(synapse_code_schema "$1" || true)"; db="$(synapse_db_compat)"
  # Each must be a number on its own: one missing must not pass as the other.
  case "$code" in ''|*[!0-9]*) code="" ;; esac
  case "$db" in ''|*[!0-9]*) db="" ;; esac
  if [ -z "$code" ] || [ -z "$db" ]; then
    SCHEMA_NOTE="could not read the schema versions (Synapse $v: '${code:-?}', database: '${db:-?}')"; return 2
  fi
  if [ "$db" -gt "$code" ]; then
    SCHEMA_NOTE="the database now needs a Synapse that understands schema $db or newer; Synapse $v understands up to $code"
    return 1
  fi
  SCHEMA_NOTE="Synapse $v understands schema up to $code and the database needs $db, so it can run on the current database"
  return 0
}

# coturn's own image, published on GitHub's registry.
coturn_image() { resolve_image coturn ghcr.io/coturn/coturn latest "$SET_COTURN_IMAGE" "$SET_COTURN_VERSION"; }

bridge_var() { echo "BRIDGE_$(echo "$1" | tr '[:lower:]-' '[:upper:]_')_$2"; }

bridge_repo() {
  case "$1" in
    irc)   echo "hif1/heisenbridge" ;;
    steam) echo "ghcr.io/jasonlaguidice/matrix-steam-bridge" ;;
    email) echo "ghcr.io/etkecc/postmoogle" ;;
    *)     echo "dock.mau.dev/mautrix/$1" ;;
  esac
}

bridge_uses_db() { case "$1" in imessage|irc) return 1 ;; *) return 0 ;; esac; }

bridge_is_mautrix() { case "$(bridge_framework "$1")" in newer|discord|imessage) return 0 ;; *) return 1 ;; esac; }

bridge_image() {
  local iv vv; iv="$(bridge_var "$1" IMAGE)"; vv="$(bridge_var "$1" VERSION)"
  resolve_image "bridge-$1" "$(bridge_repo "$1")" latest "${!iv:-}" "${!vv:-}"
}

need() { command -v "$1" >/dev/null 2>&1 || die "'$1' is required but not installed"; }

check_tools() {
  need docker
  docker compose version >/dev/null 2>&1 || die "the 'docker compose' plugin is required (Docker's packages: docs/hosts.md)"
  need openssl
  docker_engine_check
  [ "$CMD_STARTS" = 0 ] || compose_version_note
}

# The Docker Engine (docs/hosts.md): API 1.44 (Docker Engine 25) or newer,
# and, for a command that changes something, one eigenmatrix can work with:
# on this machine (a unix socket here, as the folders it mounts are this
# machine's), run by root (not rootless, no user namespace remapping), not
# Docker Desktop (a virtual machine of its own) and not podman. Docker from
# a snap is noted: it can mount only some folders. Asked once per run; the
# commands that only read (status, doctor, ...) ask only for the API,
# which costs one quick call, not 'docker info'. A daemon that does not
# answer is left to the command, which says so.
DOCKER_API_MIN=1.44
DOCKER_CHECKED=0
# Where Docker is reached: DOCKER_HOST, else the current context's endpoint.
docker_host() {
  local host="${DOCKER_HOST:-}"
  [ -n "$host" ] || host="$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)"
  echo "$host"
}
# Whether it is reached through a socket on this machine.
docker_local() { case "$(docker_host)" in ""|unix://*) return 0 ;; *) return 1 ;; esac; }
docker_engine_check() {
  [ "$DOCKER_CHECKED" = 0 ] || return 0
  local v api host os root
  # (First: with a daemon elsewhere, the calls below may not even answer.)
  if [ "$CMD_READS_ONLY" = 0 ]; then
    host="$(docker_host)"
    case "$host" in
      ""|unix://*) ;;
      *) die "Docker is reached at $host, not through a socket on this machine: the folders eigenmatrix writes and mounts are this machine's, which another machine's Docker does not see. Run eigenmatrix on the machine Docker runs on (docs/hosts.md#not-supported)" ;;
    esac
  fi
  v="$(docker version --format '{{.Server.APIVersion}}|{{range .Server.Components}}{{.Name}},{{end}}' 2>/dev/null)" || v=""
  if [ -z "$v" ]; then
    # (podman's docker command takes no Docker template; it says who it is.)
    case "$(docker --version 2>/dev/null)" in [Pp]odman*) die "$DOCKER_PODMAN" ;; esac
    return 0
  fi
  api="${v%%|*}"
  case "${v#*|}" in *Podman*) die "$DOCKER_PODMAN" ;; esac
  if [[ $api =~ ^[0-9]+(\.[0-9]+)*$ ]] && ! version_at_least "$api" "$DOCKER_API_MIN"; then
    die "this Docker Engine speaks API $api; eigenmatrix needs API $DOCKER_API_MIN or newer (Docker Engine 25 or newer). Update Docker (docs/hosts.md)"
  fi
  if [ "$CMD_READS_ONLY" = 0 ]; then
    docker_info
    os="${DOCKER_INFO%%|*}"; root="${DOCKER_INFO##*|}"
    case "$os" in "Docker Desktop"*)
      die "this is Docker Desktop, which runs containers in a virtual machine of its own: the files eigenmatrix gives the services would have other owners there. Use Docker Engine (docs/hosts.md#not-supported)" ;;
    esac
    case "$DOCKER_SECOPTS" in *" name=rootless"*)
      die "Docker runs rootless here, which eigenmatrix does not support: the services' files on this machine would belong to other user IDs than RUN_UID, and the secrets cannot be kept in memory. Use Docker run by root (docs/hosts.md#not-supported)" ;;
    esac
    case "$DOCKER_SECOPTS" in *" name=userns"*)
      die "Docker remaps user namespaces here (userns-remap), which eigenmatrix does not support: the services' files on this machine would belong to other user IDs than RUN_UID. Turn userns-remap off, or use another Docker host (docs/hosts.md#not-supported)" ;;
    esac
    case "$root" in /var/snap/docker/*)
      warn "Docker runs from a snap here ($root): a snap's Docker mounts only folders under /home (and /media and /mnt with its removable-media interface), so DATA_DIR, the secrets folder and this checkout must be there; /opt/eigenmatrix, as in contrib/systemd, is not (docs/hosts.md#docker-from-a-snap)" ;;
    esac
  fi
  DOCKER_CHECKED=1
}
DOCKER_PODMAN="the docker command here is podman's, which eigenmatrix does not support (its containers, users and mounts work differently). Use Docker Engine (docs/hosts.md#not-supported)"

# What 'docker info' says, once per run: "<OperatingSystem>|<SecurityOptions,
# each after a space>|<DockerRootDir>"; DOCKER_SECOPTS the middle part.
DOCKER_INFO=""; DOCKER_SECOPTS=""; DOCKER_INFO_READ=0
docker_info() {
  [ "$DOCKER_INFO_READ" = 0 ] || return 0
  DOCKER_INFO="$(docker info --format '{{.OperatingSystem}}|{{range .SecurityOptions}} {{.}}{{end}}|{{.DockerRootDir}}' 2>/dev/null || true)"
  DOCKER_SECOPTS="${DOCKER_INFO#*|}"; DOCKER_SECOPTS="${DOCKER_SECOPTS%|*}"
  DOCKER_INFO_READ=1
}

# SELinux enforcing, with Docker applying it to containers (its
# SecurityOptions name selinux): then a container reads only files labelled
# for containers, and BIND_SELINUX_LABEL=shared gives them that label
# (docs/hosts.md#selinux). EIGENMATRIX_SELINUX_ENFORCE: another file to read
# for /sys/fs/selinux/enforce (the test suite's).
selinux_enforcing() {
  [ "$(cat "${EIGENMATRIX_SELINUX_ENFORCE:-/sys/fs/selinux/enforce}" 2>/dev/null)" = 1 ] || return 1
  docker_info
  case "$DOCKER_SECOPTS" in *" name=selinux"*) return 0 ;; esac
  return 1
}
# BIND_SELINUX_LABEL=shared on a host with SELinux (enforcing or permissive).
selinux_label_wanted() { [ "$BIND_SELINUX_LABEL" = shared ] && [ -e "${EIGENMATRIX_SELINUX_ENFORCE:-/sys/fs/selinux/enforce}" ]; }
# The secrets folder labelled for containers, before the services start
# (prepare): Compose mounts the file secrets it hands the services without
# relabelling them, as it does a bind with selinux: z. Each time, as files
# come and go there (and the folder in memory is new at each unlock).
selinux_label_secrets() {
  selinux_label_wanted || return 0
  command -v chcon >/dev/null 2>&1 \
    || { warn "BIND_SELINUX_LABEL=shared, but chcon is not installed: give $SECRETS_DIR the label containers share yourself (docs/hosts.md#selinux)"; return 0; }
  chcon -R -t container_file_t -- "$SECRETS_DIR" \
    || warn "could not give $SECRETS_DIR the label containers share (chcon); the services may not read their secrets (docs/hosts.md#selinux)"
}
SELINUX_HINT="SELinux is enforcing here and BIND_SELINUX_LABEL is off: the containers cannot read the folders and files eigenmatrix mounts into them unless they are labelled for containers. Set BIND_SELINUX_LABEL=shared, or label them yourself (docs/hosts.md#selinux)"

# Compose: eigenmatrix is tested with COMPOSE_TESTED and newer. An older one
# works, but also restarts the services that depend on one it restarts (a
# bridge with the homeserver), which the restart rules (docs/concepts.md)
# do not expect. Said once, by the commands that start something.
COMPOSE_TESTED=2.40
COMPOSE_NOTED=0
compose_version_note() {
  [ "$COMPOSE_NOTED" = 0 ] || return 0
  COMPOSE_NOTED=1
  local v; v="$(docker compose version --short 2>/dev/null)" || return 0
  v="${v#v}"; v="${v%%[-+]*}"
  [[ $v =~ ^[0-9]+(\.[0-9]+)*$ ]] || return 0
  version_at_least "$v" "$COMPOSE_TESTED" \
    || warn "not tested with Compose $v; older versions also restart services that depend on a restarted one (eigenmatrix is tested with Compose $COMPOSE_TESTED and newer: docs/hosts.md)"
}

# The basic programs: GNU coreutils and findutils (busybox's lack what
# eigenmatrix uses: find -printf, realpath -m, date -d with a full date),
# looked at by what they do, once, before any command that uses them.
HOST_TOOLS_OK=0
host_tools_check() {
  [ "$HOST_TOOLS_OK" = 0 ] || return 0
  local miss=()
  find / -maxdepth 0 -printf '' >/dev/null 2>&1 || miss+=("find -printf (GNU findutils)")
  realpath -m -- /nonexistent/eigenmatrix/.. >/dev/null 2>&1 || miss+=("realpath -m (GNU coreutils)")
  [ "$(date -u -d 1970-01-02T00:00:00.5Z +%s 2>/dev/null)" = 86400 ] || miss+=("date -d (GNU coreutils)")
  stat --printf '%u' -- / >/dev/null 2>&1 || miss+=("stat --printf (GNU coreutils)")
  if [ ${#miss[@]} -gt 0 ]; then
    die "this system's basic programs lack what eigenmatrix uses: $(printf '%s, ' "${miss[@]}" | sed 's/, $//'). It needs GNU coreutils, findutils, util-linux and tar (busybox's are not enough; on Alpine: apk add bash coreutils findutils util-linux util-linux-misc tar gzip grep sed gawk curl openssl). See docs/hosts.md"
  fi
  HOST_TOOLS_OK=1
}

# GNU tar 1.28 or newer (--sort=name), for the commands that write or read
# an archive (backup, restore, the secrets store).
TAR_OK=0
tar_check() {
  [ "$TAR_OK" = 0 ] || return 0
  tar -c --sort=name --numeric-owner -f /dev/null -C / --no-recursion . >/dev/null 2>&1 \
    || die "eigenmatrix needs GNU tar 1.28 or newer (tar --sort=name), for its archives; the tar installed cannot. See docs/hosts.md"
  TAR_OK=1
}

compose() { docker compose -p "$COMPOSE_PROJECT" -f "$COMPOSE_FILE" "$@"; }

rand() { openssl rand -hex 32; }

# --------------------------------------------------------------- secrets ----
#
# Every secret and key lives in the secrets folder, SECRETS_DIR (by default
# DATA_DIR/secrets; it may be outside DATA_DIR), one small file each. The
# configuration eigenmatrix generates and compose.yaml name these files, never
# their content: each service gets exactly the files it needs, mounted
# read-only at /run/secrets/<name> (file-backed compose secrets, which are
# bind mounts), owned by the user it runs as and readable by nobody else
# (PERMISSIONS). So neither the files under DATA_DIR nor 'docker inspect'
# (environment, command, labels) show a secret. The bridges, which insist on
# holding their tokens and the database password in their own config, get a
# folder of their own in it instead (bridges/<name>, see "bridges"); what is
# still readable elsewhere is in docs/security.md, and the test suite checks
# that nothing else holds one.
#
# The folder holds four kinds of file:
#   generated  one per secret of SETTINGS_TABLE (use 'secret'), named after it
#              in lower case (POSTGRES_PASSWORD -> postgres_password), plus
#              the server's signing key (signing.key) and the webhook
#              service's key (hookshot_passkey.pem). Made once, never changed.
#   derived    written on every run from those and config.env, in the form a
#              service reads: synapse.pgpass, turn_shared_secret and
#              livekit_keys.yaml (render_secret_files), and the application
#              service registrations in appservices/ (render_calls,
#              render_webhooks, render_bridge_registrations,
#              render_internal_registration).
#   settings   settings/<name>: the secret settings (kind 'secret' in
#              SETTINGS_TABLE) the operator keeps here rather than in a
#              settings file ('eigenmatrix secrets set'; see "secret settings").
#   bridges    bridges/<name>/: each bridge's config.yaml and registration,
#              written by the bridge and by eigenmatrix (see "bridges").
# ensure_secrets is the one function that fills the folder: it makes what is
# missing, loads the values into eigenmatrix's own variables (never exported to
# the programs it runs) and writes the derived files. Only it, set_secret,
# the secret settings' commands and the bridges' functions write there.

secret_file() { echo "$SECRETS_DIR/${1,,}"; } # <NAME>: the file of a generated secret

# A generated secret, made once: nothing happens if its file exists.
NEW_SECRETS=""
add_secret() { # <NAME> <value> [bare: no newline at the end, for a reader that takes the file as it is]
  local f; f="$(secret_file "$1")"
  [ ! -f "$f" ] || return 0
  # (Not while another run holds the lock: that run makes it.)
  [ "$LOCK_BUSY" != 1 ] || return 0
  if [ "${3:-}" = bare ]; then printf '%s' "$2" | write_file "$f"; else printf '%s\n' "$2" | write_file "$f"; fi
  NEW_SECRETS="$NEW_SECRETS ${f##*/}"
  MASK_LOADED=0
}

# Set a generated secret to a value, or remove it (no value), file and
# variable both.
set_secret() { # <NAME> [value]
  local f; f="$(secret_file "$1")"
  if [ $# -ge 2 ]; then
    printf '%s\n' "$2" | write_file "$f"
    printf -v "$1" '%s' "$2"
  else
    rm -f "$f" || die "could not remove $f"
    printf -v "$1" '%s' ""
  fi
  # Kept encrypted: in the store before the value is used (a password is
  # registered with the homeserver right after this).
  store_seal
  MASK_LOADED=0
}

# Every generated secret's value into its variable (empty if it has no file).
load_secrets() {
  local name f
  for name in "${SETTING_ALL[@]}"; do
    [ "${SETTING_USE[$name]}" = secret ] || continue
    f="$(secret_file "$name")"
    if [ -f "$f" ]; then
      printf -v "$name" '%s' "$(<"$f")"
      if [ "$name" = REDIS_TLS_CLIENT_KEY ]; then
        if [ -n "${!name}" ] && ! grep -q -- '^-----BEGIN [A-Z ]*PRIVATE KEY-----' <<<"${!name}"; then
          die "$name in $f is not a valid PEM private key; set it again with 'eigenmatrix secrets set $name < /path/to/client.key'"
        fi
      elif [ "$name" = PROXY_ACME_DNS_ENV ]; then
        if [ -n "${!name}" ] && grep -q $'\r' <<<"${!name}"; then
          die "$name in $f contains carriage returns; set it again with 'eigenmatrix secrets set $name'"
        fi
      elif [ "${SETTING_KIND[$name]}" = secret ] && [[ ${!name} == *[[:cntrl:]]* ]]; then
        die "$name in $f holds more than one line, a tab or another control character; set it again with 'eigenmatrix secrets set $name'"
      fi
    else
      printf -v "$name" '%s' ""
    fi
    export -n "${name?}"
  done
}

# ------------------------------------------------------- secret settings ----
#
# The settings of the kind 'secret' (SETTINGS_TABLE) are secrets of other
# systems the operator gives eigenmatrix: DB_ADMIN_PASSWORD, TURN_SHARED_SECRET and
# BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD may be set in a settings file, or kept
# in the secrets folder instead, in settings/<name>, where they are encrypted
# with the rest while the secrets are kept encrypted. OIDC_CLIENT_SECRET
# is never in a settings file: it is kept in oidc_client_secret, which
# the sign-in service reads. 'eigenmatrix secrets set <NAME>' keeps a value
# there (and removes the setting's line from the settings file, which is
# rewritten keeping everything else), 'secrets move' moves what the settings
# files hold there, 'secrets unset' removes one from the folder. Nothing
# moves by itself. One set in both places is refused, naming both: eigenmatrix
# does not choose between them. The values are never exported to the
# programs eigenmatrix runs, never printed, and never on a command line.

# What the settings files (or the environment) set each of them to, kept by
# load_config before anything else: the variables themselves end up with
# the value in use.
declare -A SECRET_FILE_VALUE=()
secret_setting_names() { local n; for n in "${SETTING_ALL[@]}"; do [ "${SETTING_KIND[$n]}" != secret ] || echo "$n"; done; }

# Where a secret setting is kept in the secrets folder.
secret_setting_file() { # <NAME>
  case "$1" in BRIDGE_*_DB_PASSWORD) local b="${1#BRIDGE_}"; b="${b%_DB_PASSWORD}"; bridge_db_password_file "${b,,}"; return 0 ;; esac
  if [ "${SETTING_USE[$1]}" = secret ]; then secret_file "$1"; else echo "$SECRETS_DIR/settings/${1,,}"; fi
}
# A part's database password (SYNAPSE_DB_PASSWORD, MAS_DB_PASSWORD,
# BRIDGE_<NAME>_DB_PASSWORD): its part, as db_parts prints it; fails for
# any other setting.
secret_setting_part() { # <NAME>
  case "$1" in
    SYNAPSE_DB_PASSWORD) echo synapse ;;
    MAS_DB_PASSWORD) echo mas ;;
    MAUBOT_DB_PASSWORD) echo maubot ;;
    BRIDGE_*_DB_PASSWORD) local b="${1#BRIDGE_}"; b="${b%_DB_PASSWORD}"; echo "bridge ${b,,}" ;;
    *) return 1 ;;
  esac
}

# While the settings are read (load_config), before the secrets folder is
# opened: may it be kept there? Yes if its file is there (only the name is
# looked at), or if the secrets are kept encrypted (it cannot be known yet);
# and for the 'secrets' commands that put it there (SECRET_SETTINGS_CHECK=0).
secret_setting_maybe_kept() { # <NAME>
  [ "$SECRET_SETTINGS_CHECK" = 0 ] || [ -f "$SECRETS_STORE" ] || [ -f "$SECRETS_HOME/settings/${1,,}" ]
}

# The settings file (or "the environment") that sets it; nothing if none does.
secret_setting_source() { # <NAME>
  [ -z "${SECRET_FILE_VALUE[$1]:-}" ] || setting_source "$1"
}

# Each secret setting's value into its variable: the secrets folder's, else
# the settings files'. Then, unless a 'secrets' command is putting them
# right (SECRET_SETTINGS_CHECK=0), one set in both places stops eigenmatrix,
# and so does a combination that cannot work (check_secret_settings).
SECRET_SETTINGS_CHECK=1
load_secret_settings() {
  local name f both="" bad=""
  for name in $(secret_setting_names); do
    # (Never in a file: load_secrets has read it.)
    [ "${SETTING_USE[$name]}" != secret ] || continue
    f="$(secret_setting_file "$name")"
    if [ -f "$f" ]; then
      [ -z "${SECRET_FILE_VALUE[$name]:-}" ] || both="$both
  $name: in $(setting_source "$name"), and in $f"
      printf -v "$name" '%s' "$(<"$f")"
      # (One line of plain text, as in the settings files.)
      [[ ${!name} != *[[:cntrl:]]* ]] || bad="$bad
  $name, in $f"
    else
      printf -v "$name" '%s' "${SECRET_FILE_VALUE[$name]:-}"
    fi
    export -n "${name?}"
  done
  [ "$SECRET_SETTINGS_CHECK" = 1 ] || return 0
  # (The values are not shown.)
  [ -z "$bad" ] || die "these settings hold more than one line, a tab or another control character in the secrets folder; every setting is one line of plain text:$bad
  Set each again with 'eigenmatrix secrets set <NAME>'"
  [ -z "$both" ] || die "these settings are set in two places, and eigenmatrix does not choose between them:$both
  Keep one: 'eigenmatrix secrets set <NAME>' keeps a value in the secrets folder and removes
  the line from the settings file; 'eigenmatrix secrets unset <NAME>' removes the secrets
  folder's, so the settings file's is used. See docs/security.md#secret-settings"
  check_secret_settings
}

# The checks of load_config that need a secret setting's value, made once it
# is known (it may be in the secrets folder, which is opened later).
check_secret_settings() {
  local where="in $CONFIG_FILE or kept in the secrets folder"
  if [ "$DATABASE" = external ] && [ -n "$DB_ADMIN_USER" ] && [ -z "$DB_ADMIN_PASSWORD" ]; then
    die "DB_ADMIN_USER=$DB_ADMIN_USER also needs DB_ADMIN_PASSWORD, the password of $DB_ADMIN_USER on $DB_HOST: $where ('eigenmatrix secrets set DB_ADMIN_PASSWORD')"
  fi
  if [ "$DATABASE" = external ] && [ -z "$DB_ADMIN_USER" ] && [ -n "$DB_ADMIN_PASSWORD" ]; then
    die "DB_ADMIN_PASSWORD is set, but DB_ADMIN_USER is not: set DB_ADMIN_USER too, or remove the password ('eigenmatrix secrets unset DB_ADMIN_PASSWORD', or its line in $CONFIG_FILE)"
  fi
  if [ "$ENABLE_COTURN" = true ]; then
    # (One in the settings files was refused by load_coturn_config.)
    [ -z "$TURN_SHARED_SECRET" ] || die "ENABLE_COTURN=true runs a relay and sets the homeserver's TURN secret itself; TURN_SHARED_SECRET, kept in the secrets folder, is for a relay you run elsewhere. Remove it ('eigenmatrix secrets unset TURN_SHARED_SECRET'), or set ENABLE_COTURN=false to keep using that relay"
  elif [ -n "$TURN_URIS" ] && [ -z "$TURN_SHARED_SECRET" ]; then
    die "TURN_URIS is set but TURN_SHARED_SECRET is empty: set it $where ('eigenmatrix secrets set TURN_SHARED_SECRET')"
  fi
  case " $BRIDGES " in *" imessage "*)
    [ -n "$BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD" ] || die "BRIDGE_IMESSAGE=true also needs BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD, the password of BlueBubbles Server on the Mac: in $INTEGRATIONS_FILE, or kept in the secrets folder ('eigenmatrix secrets set BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD'). See docs/bridges/imessage.md" ;;
  esac
  case " $BRIDGES " in *" telegram "*)
    [ -n "$BRIDGE_TELEGRAM_API_HASH" ] || die "BRIDGE_TELEGRAM=true also needs BRIDGE_TELEGRAM_API_HASH, the api_hash of your application at $TELEGRAM_APPS, kept in the secrets folder: eigenmatrix secrets set BRIDGE_TELEGRAM_API_HASH. See docs/bridges/telegram.md" ;;
  esac
  return 0
}

ensure_secrets() {
  # First of all, before anything is read: nobody else may change DATA_DIR.
  secure_data_dir
  if store_on; then
    # Kept encrypted: open in memory, or opened now where the command may.
    store_open
  else
    [ -d "$(dirname "$SECRETS_DIR")" ] || mkdir -p "$(dirname "$SECRETS_DIR")" || die "cannot create $(dirname "$SECRETS_DIR")"
  fi
  ensure_dir "$SECRETS_DIR" "$SECRETS_DIR/appservices"
  # Holding the lock, no other run is writing there: a temporary file of
  # write_file or svc_io is one an interrupted run left behind (in the folder in
  # memory, where it would take space until the next reboot).
  [ "$LOCK_HELD" != exclusive ] || {
    find "$SECRETS_DIR" "$SECRETS_DIR/settings" "$SECRETS_DIR"/bridges/*/ -maxdepth 1 -name '.eigenmatrix-new.*' -type f -delete 2>/dev/null || true
    find "$SECRETS_DIR" -maxdepth 1 -name '.eigenmatrix-new.last-good.*' -type d -exec rm -rf -- {} + 2>/dev/null || true
  }
  plain_leftover
  # A server whose secrets are not where SECRETS_DIR says (it was changed, or
  # the folder is not there): making new ones would give it a new identity
  # and lock it out of its own database. Stop instead.
  if hs_is_synapse && [ ! -f "$SECRETS_DIR/signing.key" ] && [ ! -f "$(secret_file POSTGRES_PASSWORD)" ] && [ ! -f "$(secret_file SYNAPSE_DB_PASSWORD)" ] \
     && { [ -f "$COMPOSE_FILE" ] || [ -f "$DATA_DIR/synapse/homeserver.yaml" ]; }; then
    die "$DATA_DIR holds a server, but its secrets folder $SECRETS_DIR has neither its signing key nor its database password. If SECRETS_DIR was changed, move the folder there (or set it back); eigenmatrix does not make new secrets for a server that has some. See docs/security.md"
  fi
  # The server the stamp names, and a signing key never made anew for one
  # with data (also without a stamp).
  stamp_verify
  ! hs_is_synapse || signing_key_guard
  NEW_SECRETS=""
  # (The bundled database server's administrator's, which makes it.)
  if [ "$DATABASE" = bundled ] && postgres_needed; then add_secret POSTGRES_PASSWORD "$(rand)"; fi
  add_secret REGISTRATION_SHARED_SECRET "$(rand)"
  if hs_is_rust && [ "$REGISTRATION" = invite ]; then
    add_secret HOMESERVER_REGISTRATION_TOKEN "$(rand)"
  fi
  add_secret MACAROON_SECRET_KEY "$(rand)"
  add_secret FORM_SECRET "$(rand)"
  add_secret DIGEST_KEY "$(rand)"
  # Secrets for optional parts are made the first time the part is switched
  # on, and kept when it is switched off.
  [ "$ENABLE_COTURN" != true ] || add_secret COTURN_SHARED_SECRET "$(rand)"
  if [ "$ENABLE_CALLS" = true ]; then
    add_secret LIVEKIT_API_KEY "lk$(openssl rand -hex 8)"
    add_secret LIVEKIT_API_SECRET "$(rand)"
    add_secret CALLS_AS_TOKEN "$(rand)"
    add_secret CALLS_HS_TOKEN "$(rand)"
  fi
  if [ "$ENABLE_WEBHOOKS" = true ]; then
    add_secret WEBHOOKS_AS_TOKEN "$(rand)"
    add_secret WEBHOOKS_HS_TOKEN "$(rand)"
  fi
  if [ "$ENABLE_MAUBOT" = true ]; then
    add_secret MAUBOT_DB_PASSWORD "$(rand)"
    add_secret MAUBOT_ADMIN_PASSWORD "$(gen_password)"
    add_secret MAUBOT_SHARED_SECRET "$(rand)"
    add_secret MAUBOT_UNSHARED_SECRET "$(rand)"
  fi
  if [ "$ENABLE_AI_BOT" = true ]; then
    add_secret BAIBOT_BOT_PASSWORD "$(gen_password)"
    add_secret BAIBOT_SESSION_KEY "$(openssl rand -hex 32)"
    add_secret BAIBOT_CONFIG_KEY "$(openssl rand -hex 32)"
    add_secret BAIBOT_RECOVERY_PASSPHRASE "$(rand)"
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ]; then
    add_secret FETCHERY_BOT_SECRET_KEY "$(openssl rand -hex 32)"
    add_secret FETCHERY_BOT_WEBHOOK_SECRET "$(openssl rand -hex 32)"
  fi
  if redis_managed; then
    add_secret VALKEY_PASSWORD "$(rand)"
  fi
  if synapse_workers_enabled; then
    add_secret SYNAPSE_WORKER_SECRET "$(rand)"
  fi
  # The homeserver and each bridge have a database role of their own, with a
  # password of their own (db_app_ensure).
  add_secret SYNAPSE_DB_PASSWORD "$(rand)"
  local b
  for b in $BRIDGES; do ! bridge_uses_db "$b" || bridge_db_password_add "$b"; done
  # eigenmatrix's own registration, with Synapse's own sign-in
  # (render_internal_registration).
  if [ "$AUTH" != mas ]; then
    add_secret EIGENMATRIX_AS_TOKEN "$(rand)"
    add_secret EIGENMATRIX_HS_TOKEN "$(rand)"
  fi
  # Double puppeting's registration (render_double_puppet).
  if [ "$BRIDGE_DOUBLE_PUPPET" = true ]; then
    add_secret DOUBLE_PUPPET_AS_TOKEN "$(rand)"
    add_secret DOUBLE_PUPPET_HS_TOKEN "$(rand)"
  fi
  # (The sign-in service's are made by render_mas, once the switch to it is
  # allowed: a refused switch leaves nothing behind.)
  [ -z "$NEW_SECRETS" ] || info "generated in $SECRETS_DIR:$NEW_SECRETS"
  load_secrets
  load_secret_settings
  derive_turn
  # (A command that only reads, while another run holds the lock, writes
  # nothing: that run writes these and seals the store.)
  [ "$LOCK_BUSY" = 1 ] || render_secret_files
  BRIDGE_TROUBLE=()
  # Kept encrypted: what was made is in the store before
  # anything uses it (and what a bridge rewrote since the last command). A
  # command that only reads goes on if that fails (the folder in memory
  # full, say): the error is said, and the next command tries again.
  if [ "$LOCK_BUSY" = 1 ]; then :
  elif [ "$CMD_READS_ONLY" = 1 ]; then
    ( store_seal ) || warn "the secrets could not be written back to $SECRETS_STORE (see the error above); going on, and the next command tries again"
  else
    store_seal
  fi
}

# The derived files: the secrets in the form each service reads them.
render_secret_files() {
  # libpq's password file, which Synapse's database driver reads (passfile):
  # host:port:database:user:password, '*' for any; '\' and ':' in the
  # password escaped with '\'.
  pgpass_line "*" "$(db_password_of synapse)" | write_file "$SECRETS_DIR/synapse.pgpass"
  # The TURN secret the homeserver makes call credentials with: the bundled
  # relay's (derive_turn) or TURN_SHARED_SECRET for one run elsewhere.
  if [ -n "$TURN_URIS" ]; then
    printf '%s\n' "$TURN_SHARED_SECRET" | write_file "$SECRETS_DIR/turn_shared_secret"
  else
    plan_rm "$SECRETS_DIR/turn_shared_secret"
  fi
  # The media server's key pair, in the 'key: secret' form both the media
  # server (key_file) and the call authorisation service (LIVEKIT_KEY_FILE)
  # read.
  if [ "$ENABLE_CALLS" = true ]; then
    printf '%s: %s\n' "$LIVEKIT_API_KEY" "$LIVEKIT_API_SECRET" | write_file "$SECRETS_DIR/livekit_keys.yaml"
  else
    plan_rm "$SECRETS_DIR/livekit_keys.yaml"
  fi
  # (Valkey's config, valkey.conf, is written by render_valkey_conf from
  # render_all after prepare_checks/redis_preflight_check pass, so a failing
  # pre-flight never mutates or deletes a live valkey.conf.)
  # (The sign-in service's, mas_db_password, is written by render_mas.)
}

# Valkey replication bus configuration with authentication password, kept in
# SECRETS_DIR and mounted read-only into valkey at /etc/valkey/valkey.conf.
# Called from render_all (after prepare_checks/redis_preflight_check pass),
# plan_prepare_secrets (shadow only), and secrets_renew (for valkey_password).
render_valkey_conf() {
  if redis_managed; then
    local _vk_persist=""
    case "$VALKEY_PERSISTENCE" in
      none)
        _vk_persist='save ""
appendonly no
dir /tmp' ;;
      rdb)
        _vk_persist='dir /data
save 300 1
appendonly no' ;;
      aof)
        _vk_persist='dir /data
save ""
appendonly yes
appendfsync everysec' ;;
    esac
    write_file "$SECRETS_DIR/valkey.conf" <<EOF
# Generated by eigenmatrix. Do not edit.
bind 0.0.0.0
port 6379
protected-mode yes
requirepass $VALKEY_PASSWORD
$_vk_persist
maxmemory ${EFF_VALKEY_MAXMEMORY}b
maxmemory-policy noeviction
EOF
  else
    plan_rm "$SECRETS_DIR/valkey.conf"
  fi
}

declare -A BRIDGE_TROUBLE=()  # <name>: what a read-only command could not use in its folder (bridges_trouble)

# Whether this install has been set up: Synapse has its signing key in the
# secrets folder (or a locked encrypted store next to compose.yaml); Rust
# homeservers store their signing key in RocksDB and are initialized once
# homeserver/config.toml and compose.yaml exist.
initialised() {
  if hs_is_rust; then
    [ -f "$DATA_DIR/homeserver/config.toml" ] && [ -f "$COMPOSE_FILE" ]
  else
    [ -f "$SECRETS_DIR/signing.key" ] || { store_on && ! store_unlocked && [ -f "$COMPOSE_FILE" ]; }
  fi
}

# ----------------------------------------------------------- permissions ----
#
# Who may read and change each path eigenmatrix creates under DATA_DIR and in
# the secrets folder. This table is the one place that decides it:
# write_file, ensure_dir and tighten_permissions take modes and owners from
# it, and they refuse a path that has no row. docs/security.md has the same
# table with the reason for each row. Columns:
#   path   under DATA_DIR ('.' is DATA_DIR itself), or under SECRETS_DIR
#          ('@secrets' is SECRETS_DIR itself, in memory when the secrets
#          are kept encrypted); '@store' is that encrypted store (next to
#          the folder it replaces on disk); '@media' is MEDIA_DIR when it is
#          outside DATA_DIR; '*' stands for one name
#   type   d (folder) or f (file)
#   owner  me: the user running eigenmatrix (normally root)
#          run: RUN_UID:RUN_GID, the user the services run as
#   mode   its mode
#   how    set: eigenmatrix writes it, so it gets exactly this mode (a file
#               also this owner; a 'run' folder gets its owner from
#               own_service_folder)
#          cap: a service writes it; eigenmatrix only takes away access beyond
#               this mode and leaves its owner alone
#
# The reasoning, in short. DATA_DIR is 700, so no other user can open, rename
# or replace anything in it, least of all compose.yaml and versions.lock,
# which decide what runs as root. A container reaches the folder or file it
# mounts without the folders above it being open, so every folder is 700 and
# every file 600, except where a container reads, as a user who does not own
# it, something that holds no secret: Element Web's config.json, the call
# proxy's and edge's config, the media server's and the sign-in service's
# config (read by RUN_UID), and the lookup files and the folders above them
# (read by nginx, as RUN_UID, on every request). Those are 644 and 755. None of
# them holds a secret: the secrets are in SECRETS_DIR (700, eigenmatrix's),
# each in a file of its own that is mounted into the containers that need it,
# owned by the user they run as (run), or eigenmatrix's own (me) where only
# eigenmatrix reads it. The one folder in it a service can write to is each
# bridge's own, bridges/<name> (the bridge's user's, 700): a bridge replaces
# its config by renaming a new file over it, so it is given that folder, and
# nothing else of the secrets folder. settings/ holds the secret settings the
# operator moved out of the settings files ('eigenmatrix secrets set').
PERMISSIONS='
.                                    d  me   700  set
store-id                             f  me   600  set
compose.yaml                         f  me   600  set
versions.lock                        f  me   600  set
versions.lock.previous               f  me   600  set
.eigenmatrix.lock                      f  me   600  set
.eigenmatrix-version                 f  me   600  set
.eigenmatrix-homeserver              f  me   600  set
@secrets                             d  me   700  set
@secrets/postgres_password           f  run  600  set
@secrets/registration_shared_secret  f  run  600  set
@secrets/homeserver_registration_token f run  600  set
@secrets/macaroon_secret_key         f  run  600  set
@secrets/form_secret                 f  run  600  set
@secrets/signing.key                 f  run  600  set
@secrets/old_signing_keys             f  me   600  set
@secrets/synapse.pgpass              f  run  600  set
@secrets/turn_shared_secret          f  run  600  set
@secrets/coturn_shared_secret        f  me   600  set
@secrets/livekit_api_key             f  me   600  set
@secrets/livekit_api_secret          f  me   600  set
@secrets/livekit_keys.yaml           f  run  600  set
@secrets/calls_as_token              f  me   600  set
@secrets/calls_hs_token              f  me   600  set
@secrets/webhooks_as_token           f  me   600  set
@secrets/webhooks_hs_token           f  me   600  set
@secrets/hookshot_passkey.pem        f  run  600  set
@secrets/hookshot_config.yml         f  run  600  set
@secrets/hookshot_github.pem         f  run  600  set
@secrets/webhooks_github_webhook_secret f me 600 set
@secrets/webhooks_github_oauth_secret   f me 600 set
@secrets/webhooks_gitlab_webhook_secret f me 600 set
@secrets/webhooks_jira_webhook_secret   f me 600 set
@secrets/webhooks_jira_oauth_secret     f me 600 set
@secrets/draupnir_access_token       f  run  600  set
@secrets/draupnir_config.yaml        f  run  600  set
@secrets/sygnal_vapid.pem            f  run  600  set
@secrets/sygnal_config.yaml          f  run  600  set
@secrets/sygnal                      d  me   700  set
@secrets/sygnal/*                    f  run  600  set
@secrets/maubot_db_password          f  me   600  set
@secrets/maubot_admin_password       f  me   600  set
@secrets/maubot_admin_hash           f  me   600  set
@secrets/maubot_shared_secret        f  me   600  set
@secrets/maubot_unshared_secret      f  me   600  set
@secrets/maubot_config.yaml          f  run  600  set
@secrets/maubot_forgejo.yaml         f  me   600  set
@secrets/forgejo_oauth_client_secret f  me   600  set
@secrets/ai_bot_api_key              f  me   600  set
@secrets/baibot_bot_password         f  me   600  set
@secrets/baibot_session_key          f  me   600  set
@secrets/baibot_config_key           f  me   600  set
@secrets/baibot_recovery_passphrase  f  me   600  set
@secrets/baibot_config.yaml          f  run  600  set
@secrets/fetchery_bot_access_token   f  run  600  set
@secrets/fetchery_bot_secret_key     f  run  600  set
@secrets/fetchery_bot_webhook_secret f  run  600  set
@secrets/fetchery_guest_token        f  run  600  set
@secrets/music_bot_access_token      f  me   600  set
@secrets/musicbot_config.toml        f  run  600  set
@secrets/valkey_password             f  run  600  set
@secrets/synapse_worker_secret       f  run  600  set
@secrets/valkey.conf                 f  run  600  set
@secrets/redis_password              f  run  600  set
@secrets/redis_tls_client_key        f  run  600  set
@secrets/proxy_acme_dns_env          f  run  600  set
@secrets/eigenmatrix_as_token          f  me   600  set
@secrets/eigenmatrix_hs_token          f  me   600  set
@secrets/eigenmatrix_admin_token       f  me   600  set
@secrets/double_puppet_as_token      f  me   600  set
@secrets/double_puppet_hs_token      f  me   600  set
@secrets/digest_key                  f  me   600  set
@secrets/mas_encryption_secret       f  run  600  set
@secrets/mas_shared_secret           f  run  600  set
@secrets/mas_signing_key.pem         f  run  600  set
@secrets/mas_db_password             f  run  600  set
@secrets/synapse_db_password         f  me   600  set
@secrets/db_passwords_applied        f  me   600  set
@secrets/db_names                    f  me   600  set
@secrets/mas_admin_client_secret     f  run  600  set
@secrets/oidc_client_secret  f  run  600  set
@secrets/smtp_password               f  run  600  set
@secrets/synapse_email.yaml          f  run  600  set
@secrets/bridge_telegram_api_hash    f  me   600  set
@secrets/bridge_email_relay_password f  me   600  set
@secrets/proxy_tls_ca.key            f  me   600  set
@secrets/proxy_tls_ca.crt            f  me   644  set
@secrets/proxy_tls.key               f  run  600  set
@secrets/proxy_tls.crt               f  me   644  set
@secrets/appservices                d  me   700  set
@secrets/appservices/*.yaml          f  run  600  set
@secrets/settings                    d  me   700  set
@secrets/settings/*                  f  me   600  set
@secrets/bridges                     d  me   700  set
@secrets/bridges/*.db_password       f  me   600  set
@secrets/bridges/steam.keys          f  me   600  set
@secrets/bridges/email.bot_password  f  me   600  set
@secrets/bridges/email.data_secret   f  me   600  set
@secrets/bridges/*                   d  run  700  set
@secrets/bridges/*/config.yaml       f  run  600  cap
@secrets/bridges/*/registration.yaml f  run  600  cap
@secrets/bridges/*/registration.yaml.disabled f run 600 cap
@secrets/bridges/*/.env              f  run  600  set
@secrets/.mas-scratch                d  me   700  set
@secrets/.mas-scratch/homeserver.yaml f run  600  set
@secrets/.mas-scratch/versions.lock  f  me   600  set
@secrets/last-good                   d  me   700  set
@secrets/last-good/*                 f  me   600  set
@secrets/last-good.1                 d  me   700  set
@secrets/last-good.1/*               f  me   600  set
@secrets/last-good.2                 d  me   700  set
@secrets/last-good.2/*               f  me   600  set
@secrets/.recipients                 f  me   600  set
@secrets/.store-state                f  me   600  set
@store                               f  me   600  set
@media                               d  run  700  set
synapse                              d  run  700  set
synapse/homeserver.yaml              f  run  600  set
synapse/log.config                   f  run  600  set
synapse/media_store                  d  run  700  set
homeserver                           d  me   700  set
homeserver/config.toml               f  me   644  set
homeserver/db                        d  run  700  set
postgres                             d  run  700  set
valkey                               d  run  700  set
element                              d  me   700  set
element/config.json                  f  me   644  set
element/custom                       d  me   755  set
element/custom/*                     f  me   644  set
element/custom.checked               f  me   600  set
clients                              d  me   700  set
clients/*                            d  me   700  set
clients/*/config.json                f  me   644  set
clients/*/default.conf               f  me   644  set
clients/*/custom.checked             f  me   600  set
clients/commet/*                     d  me   755  set
wellknown                            d  me   700  set
wellknown/default.conf               f  me   644  set
wellknown/html                       d  me   755  set
wellknown/html/.well-known           d  me   755  set
wellknown/html/.well-known/matrix    d  me   755  set
wellknown/html/.well-known/matrix/*  f  me   644  set
calls                                d  me   700  set
calls/livekit.yaml                   f  me   644  set
calls/rtc-proxy.conf                 f  me   644  set
calls/.instructions-shown            f  me   600  set
coturn                               d  run  700  set
coturn/turnserver.conf               f  run  600  set
coturn/run.sh                        f  run  600  set
hookshot                             d  run  700  set
hookshot/config.yml                  f  run  600  set
hookshot/.instructions-shown        f  run  600  set
draupnir                             d  me   700  set
draupnir/storage                     d  run  700  set
draupnir/management_room             f  me   600  set
ntfy                                 d  me   700  set
ntfy/server.yml                      f  me   644  set
ntfy/data                            d  run  700  set
maubot                               d  run  700  set
maubot/plugins                       d  run  700  set
maubot/dbs                           d  run  700  set
maubot/trash                         d  run  700  set
maubot.instructions-shown            f  me   600  set
baibot                               d  run  700  set
fetchery-bot                         d  run  700  set
musicbot                             d  me   700  set
musicbot/data                        d  run  700  set
musicbot/logs                        d  run  700  set
mas                                  d  me   700  set
mas/config.yaml                      f  me   644  set
mas/.instructions-shown              f  me   600  set
mas/migration.fingerprint            f  me   600  set
edge                                 d  me   700  set
edge/edge.conf                       f  me   644  set
edge/start.sh                        f  me   644  set
edge/nginx-checked                   f  me   600  set
proxy                                d  me   700  set
proxy/traefik                        d  me   700  set
proxy/traefik/traefik.yml            f  me   644  set
proxy/traefik/dynamic.yml            f  me   644  set
proxy/traefik/acme                   d  run  700  set
proxy/traefik/acme/acme.json         f  run  600  set
ca                                   d  me   700  set
ca/*                                 f  me   644  set
synapse-filter                       d  me   700  set
synapse-filter/*                     f  me   644  set
workers                              d  me   700  set
workers/*                            f  me   644  set
.eigenmatrix-topology                f  me   600  set
topologies                           d  me   700  set
topologies/*.json                    f  me   600  set
auth.state                           f  me   600  set
double-puppet.excluded               f  me   600  set
auth-emergency                       f  me   600  set
oidc.issuer                          f  me   600  set
email.checked                        f  me   600  set
scratch                              d  me   700  set
scratch/*                            d  run  700  set
bridges                              d  me   700  set
bridges/*                            d  run  700  set
bridges/*.custom.checked             f  me   600  set
backup-keys.state                    f  me   600  set
backup.last                          f  me   600  set
backup.state                         f  me   600  set
backup.stopped                       f  me   600  set
media.moving                         f  me   600  set
media.retired                        f  me   600  set
.backup-*                            d  me   700  set
.backup-*/db                         d  me   700  set
.backup-*/bridge-copies              d  me   700  set
.backup-*/svc-copies                 d  me   700  set
'

ME_IDS="$(id -u):$(id -g)"

# A path for messages: under DATA_DIR relative to it, else in full.
perm_name() { # <path>
  case "$1" in "$DATA_DIR") echo DATA_DIR ;; "$DATA_DIR"/*) echo "${1#"$DATA_DIR"/}" ;; *) echo "$1" ;; esac
}

# perm_row <path> <d|f>: the row of PERMISSIONS for a path under DATA_DIR or
# SECRETS_DIR. Sets PERM_WHO (me or run), PERM_OWNER (uid:gid), PERM_MODE and
# PERM_HOW; fails if there is none.
perm_row() {
  local rel pat type who mode how
  rel=""
  # MEDIA_DIR outside DATA_DIR (load_media_config).
  if [ "$MEDIA_SEPARATE" = 1 ]; then
    case "$1" in "$MEDIA_DIR") rel=@media ;; "$MEDIA_DIR"/*) rel="@media/${1#"$MEDIA_DIR"/}" ;; esac
  fi
  # SECRETS_DIR first: it may be DATA_DIR/secrets.
  [ -n "$rel" ] || case "$1" in
    "$SECRETS_STORE") rel=@store ;;
    "$SECRETS_DIR") rel=@secrets ;;
    "$SECRETS_DIR"/*) rel="@secrets/${1#"$SECRETS_DIR"/}" ;;
    "$DATA_DIR") rel=. ;;
    "$DATA_DIR"/*) rel="${1#"$DATA_DIR"/}" ;;
    *) return 1 ;;
  esac
  while read -r pat type who mode how; do
    [ -n "$pat" ] && [ "$type" = "$2" ] || continue
    # '*' matches one name: the same number of levels, then the pattern.
    [ "${rel//[!\/]/}" = "${pat//[!\/]/}" ] || continue
    # shellcheck disable=SC2053
    [[ $rel == $pat ]] || continue
    PERM_WHO="$who"; PERM_MODE="$mode"; PERM_HOW="$how"; PERM_TYPE="$type"
    if [ "$who" = me ]; then PERM_OWNER="$ME_IDS"; else PERM_OWNER="$RUN_UID:$RUN_GID"; fi
    return 0
  done <<<"$PERMISSIONS"
  return 1
}

# Whether this user can give a path PERM_OWNER: root can; anyone else only
# keeps their own (eigenmatrix run by the user who owns DATA_DIR).
perm_can_chown() { [ "$(id -u)" = 0 ] || [ "$PERM_OWNER" = "$ME_IDS" ]; }

# Give an existing path its row's mode, and its owner where the row sets one
# for eigenmatrix's own paths (perm_row first). PERM_CHANGE says what changed;
# with <check>, nothing is changed and PERM_CHANGE says what would. Inside a
# service's folder the service's user does it (svc_io); what it refuses ends
# eigenmatrix, or with SVC_SOFT=1 is in PERM_REFUSED.
apply_perm() { # <path> [check]
  local mode own new act=apply SVC_ROOT SVC_SUB SVC_NAME
  PERM_CHANGE=""; PERM_REFUSED=""
  if svc_split "$1"; then
    [ -z "${2:-}" ] || act=check
    if svc_io perm "$1" "$PERM_TYPE" "$PERM_MODE" "$PERM_HOW" "$act"; then
      PERM_CHANGE="${SVC_OUT%$'\n'}"
    elif [ "$?" = 3 ]; then
      PERM_REFUSED="$SVC_REFUSAL"
    fi
    return 0
  fi
  read -r mode own < <(stat -c '%a %u:%g' "$1" 2>/dev/null) || return 0
  if [ "$PERM_HOW" = cap ]; then new="$(printf '%o' $((8#$mode & 8#$PERM_MODE)))"; else new="$PERM_MODE"; fi
  if [ "$mode" != "$new" ]; then
    # The leading zeros also clear a folder's setgid bit, which GNU chmod
    # keeps for a plain numeric mode.
    if [ -n "${2:-}" ] || chmod "00$new" "$1" 2>/dev/null; then
      PERM_CHANGE="$mode -> $new"
    else
      warn "could not give $1 mode $new (it belongs to $own); run eigenmatrix as root or change it by hand"
    fi
  fi
  # The owner too where eigenmatrix sets it: its own paths, and everything in
  # the secrets folder (a restored archive's files, or a file of the
  # services' user after RUN_UID changed, which they could not read).
  if { [ "$PERM_WHO" = me ] || [[ $1 == "$SECRETS_DIR"/* ]]; } && [ "$own" != "$PERM_OWNER" ] && perm_can_chown; then
    if [ -n "${2:-}" ] || chown "$PERM_OWNER" "$1" 2>/dev/null; then
      [ -z "$PERM_CHANGE" ] || PERM_CHANGE="$PERM_CHANGE, "
      PERM_CHANGE="${PERM_CHANGE}owner $own -> $PERM_OWNER"
    else
      warn "could not give $1 to $PERM_OWNER (it belongs to $own); run eigenmatrix as root or change it by hand"
    fi
  fi
  return 0
}

# Folders, made if missing (list parents before their children), each with
# the mode and owner of its row. A symbolic link is left alone (except
# DATA_DIR and SECRETS_DIR themselves, which may be links): eigenmatrix makes
# none. A folder inside a service's folder is made by the service's user
# (svc_io), and refused if it is a link or not a folder. (The secrets folder
# is eigenmatrix's own, as root: no service can write to it, but for the
# bridges' folders in it, which are service folders like those under
# DATA_DIR.)
ensure_dir() { # <folder>...
  local d sd
  if [ -n "$PLAN_SHADOW" ]; then
    for d in "$@"; do
      perm_row "$d" d || die "internal error: $d has no row in PERMISSIONS"
      sd="$(plan_target "$d")"
      plan_assert_shadow "$sd" "$d"
      mkdir -p "$sd" || die "could not create shadow folder for $d"
    done
    return 0
  fi
  for d in "$@"; do
    perm_row "$d" d || die "internal error: $d has no row in PERMISSIONS"
    if svc_split "$d"; then svc_io mkdir "$d" "$PERM_MODE" || die "cannot make $d: its parent folder is missing"; continue; fi
    if [ "$d" = "$DATA_DIR" ] || [ "$d" = "$SECRETS_DIR" ]; then
      [ -d "$d" ] || mkdir -p "$d"
    else
      [ -e "$d" ] || [ -L "$d" ] || mkdir "$d"
      [ ! -L "$d" ] || continue
    fi
    [ "$PERM_WHO" != run ] || own_service_folder "$d"
    apply_perm "$d"
  done
}

# A service's folder belongs to RUN_UID:RUN_GID, and so does what is in it:
# eigenmatrix works in it as that user (svc_io). The whole folder is given to
# that user only when the folder itself has another owner: when it was just
# made, or after RUN_UID or RUN_GID changed. (Not on every run: the media
# store and the database can hold very many files.) chown -R changes a link
# itself, never what it points to, and does not go into a linked folder.
own_service_folder() { # <folder>
  [ -d "$1" ] && [ ! -L "$1" ] || return 0
  [ "$(stat -c '%u:%g' "$1")" != "$RUN_UID:$RUN_GID" ] || return 0
  if [ -n "$RUN_IDS_AUTO" ]; then
    info "the containers run as $RUN_UID:$RUN_GID ($RUN_IDS_AUTO); set RUN_UID and RUN_GID in config.env to choose another user"
    RUN_IDS_AUTO=""
  fi
  chown -R -P "$RUN_UID:$RUN_GID" "$1" 2>/dev/null || warn "could not chown $1 to $RUN_UID:$RUN_GID; run eigenmatrix as root or fix it by hand"
}

# The same for paths a service made (a key, a bridge's files): once they exist,
# they get their row's mode. Silent; for what eigenmatrix has just had made.
settle_perm() { # <path>...
  [ -z "$PLAN_SHADOW" ] || return 0
  local p
  for p in "$@"; do
    if perm_row "$p" f; then apply_perm "$p"; fi
  done
}

# Every path of PERMISSIONS that exists, compared with its row: one stat of
# each, no recursion (what the services keep inside their folders, such as
# the database and the media store, is theirs). Sets PERM_LOOSE to one line
# per path that differs: "<path under DATA_DIR> (<what changes>)". With
# 'apply' it also changes them; with 'check' nothing (doctor).
#
# 'owners' changes nothing either, and stops eigenmatrix, run as root, at a
# file eigenmatrix writes as root that belongs to another user: eigenmatrix
# makes these as root, so someone else put it there, and the secrets are
# read by this script, versions.lock decides the images, and compose.yaml
# what 'down', 'restart' and 'logs' act on.
#
# Inside a service's folder the service's user looks (svc_io): a path there
# that is a link, of another type or of another owner is refused, which ends
# eigenmatrix; with SVC_SOFT=1 (doctor) each such path is in PERM_BAD instead.
perm_survey() { # <apply|check|owners>
  local how="$1" pat type rest p rel nullglob paths svc r found top inner base sub SVC_ROOT SVC_SUB SVC_NAME
  PERM_LOOSE=(); PERM_BAD=()
  nullglob="$(shopt -p nullglob || true)"; shopt -s nullglob
  while read -r pat type rest; do
    [ -n "$pat" ] || continue
    svc=0
    # Under DATA_DIR, or under the secrets folder ('@secrets/...').
    base="$DATA_DIR"; sub="$pat"
    [ "${pat#@secrets/}" = "$pat" ] || { base="$SECRETS_DIR"; sub="${pat#@secrets/}"; }
    # shellcheck disable=SC2206
    if [ "$pat" = . ]; then paths=("$DATA_DIR")
    # The secrets folder is eigenmatrix's own: looked at as root, all but the
    # bridges' folders in it (below).
    elif [ "$pat" = @secrets ]; then paths=("$SECRETS_DIR")
    elif [ "$pat" = @store ]; then paths=("$SECRETS_STORE")
    # MEDIA_DIR outside DATA_DIR: the folder and the mark in it, no deeper.
    elif [ "${pat%%/*}" = @media ]; then
      [ "$MEDIA_SEPARATE" = 1 ] || continue
      paths=("$MEDIA_DIR${pat#@media}")
    elif svc_split "$base/$sub"; then
      # Only eigenmatrix's own files concern 'owners'.
      [ "$how" != owners ] || continue
      svc=1; paths=(); top="${SVC_ROOT#"$base"/}"; inner="${sub#"$top"/}"
      for r in "$base"/$top; do
        [ -d "$r" ] || continue
        case "$SVC_NAME" in
          *[*?[]*) svc_list "$r/$inner" found; paths+=(${found[@]+"${found[@]}"}) ;;
          *) paths+=("$r/$inner") ;;
        esac
      done
    else
      # shellcheck disable=SC2206
      paths=("$base"/$sub)
    fi
    for p in ${paths[@]+"${paths[@]}"}; do
      if [ "$svc" = 0 ]; then
        if [ "$p" != "$DATA_DIR" ] && [ "$p" != "$SECRETS_DIR" ] && [ -L "$p" ]; then continue; fi
        case "$type" in d) [ -d "$p" ] || continue ;; f) [ -f "$p" ] || continue ;; esac
      fi
      perm_row "$p" "$type" || continue
      rel="$(perm_name "$p")"
      if [ "$how" = owners ]; then
        if [ "$type" = f ] && [ "$PERM_WHO" = me ] && [ "$(id -u)" = 0 ] && [ "$(stat -c '%u:%g' "$p")" != "$ME_IDS" ]; then
          eval "$nullglob"
          die "$p belongs to $(stat -c '%u:%g' "$p"), but eigenmatrix always writes it as root: another user may have put it there. Look at it before going on; if it is yours, give it to root (chown 0:0 $p) and run eigenmatrix again"
        fi
        continue
      fi
      if [ "$how" = apply ]; then apply_perm "$p"; else apply_perm "$p" check; fi
      [ -z "$PERM_CHANGE" ] || PERM_LOOSE+=("$rel ($PERM_CHANGE)")
      [ -z "$PERM_REFUSED" ] || PERM_BAD+=("$PERM_REFUSED")
    done
  done <<<"$PERMISSIONS"
  eval "$nullglob"
}

# One eigenmatrix at a time changes a server. Every command that may write
# under DATA_DIR or the secrets folder holds an exclusive lock (flock) on
# DATA_DIR/.eigenmatrix.lock for as long as it runs, and waits for one that
# another run holds, saying which (the file names it: no secret). The
# commands that only read (CMD_READS_ONLY: status, versions, bridge list,
# logs, doctor, secrets status) never wait: they hold it shared when they can
# have it at once, and otherwise (a writer runs) leave the store to the
# writer (it seals it at its end); what every command does first still runs
# (secure_data_dir's permissions, ensure_dir), each step
# safe to repeat. The file never moves while it is held (restore sets aside
# what is in DATA_DIR, not the folder). 'logs' lets go of it
# before it follows the logs. eigenmatrix never starts another eigenmatrix (it
# only starts itself again in its own place, keeping the lock: below), and
# the programs it starts end before it does, so it never waits for itself.
#
# The settings are read before the lock is taken: DATA_DIR, where the lock
# file is, and the secrets folder come from them. So a command that waited
# for another one that changed them (backup-key, secrets set or enable,
# mas migrate, a restore) would go on with what it read before it waited:
# write back an old key list, render old settings, use a secrets folder no
# longer in use. Once the lock is held, settings_current tells whether what
# load_config read is still what is there; if not, eigenmatrix reads them
# again by starting again (relaunch).
LOCK_FD_OPEN=0
LOCK_HELD=""      # exclusive or shared, once held
LOCK_BUSY=0       # a command that only reads found it held by a writer
LOCK_WANT=""      # exclusive or shared (main), for this command
LOCK_WHAT=""      # the command, for the message of a run that waits
# (LOCK_HANDED and RELAUNCHED: from a run started again, at the top.)
run_lock() { # [start]: the first time, from main
  [ -n "$LOCK_WANT" ] && [ -z "$LOCK_HELD" ] && [ "$LOCK_BUSY" = 0 ] || return 0
  # (One handed over that is not this DATA_DIR's, as the settings now name
  # another one, is let go of.)
  if [ "$LOCK_HANDED" = 1 ] && ! lock_is_current "$DATA_DIR/.eigenmatrix.lock"; then exec 9>&-; LOCK_HANDED=0; fi
  # (Before DATA_DIR exists there is nothing to protect yet; it is taken as
  # soon as secure_data_dir has made it. DATA_DIR may be a link: the file is
  # in the folder it names.)
  [ -d "$DATA_DIR" ] || return 0
  local f="$DATA_DIR/.eigenmatrix.lock" who waited=0
  if [ "$LOCK_WANT" = shared ]; then
    # (One that reads only makes no file: without one, no command that
    # changes something has run here yet.)
    [ -f "$f" ] && [ ! -L "$f" ] && [ -r "$f" ] || return 0
    exec 9<"$f" || return 0
    LOCK_FD_OPEN=1
    if flock -s -n 9 && lock_is_current "$f"; then LOCK_HELD=shared; else LOCK_BUSY=1; exec 9<&-; LOCK_FD_OPEN=0; fi
    return 0
  fi
  # A lock is only good on the file that is at its place once it is held: one
  # waited for may have been replaced or moved away meanwhile (with DATA_DIR,
  # by a restore before this run's), so then the one there now is locked.
  while :; do
    # (Made by this open if missing, 600 under eigenmatrix's umask; DATA_DIR is
    # root's and 700, so nobody else can put anything in its place.)
    [ -d "$DATA_DIR" ] || die "$DATA_DIR went away while this command waited for another eigenmatrix; nothing was changed. Run it again"
    # (A lock handed over is this file's, held all along: flock below has it
    # at once, as this open file holds it already.)
    if [ "$LOCK_HANDED" = 1 ]; then LOCK_HANDED=0; else exec 9>>"$f" || die "cannot open $f"; fi
    LOCK_FD_OPEN=1
    if ! flock -n 9; then
      if [ "$waited" = 0 ]; then
        # The file names the last command that changed something; one that
        # only reads (status, doctor) writes nothing in it.
        who="$(head -n 1 "$f" 2>/dev/null || true)"
        if { exec 8<"$f"; } 2>/dev/null; then
          if flock -s -n 8; then who="a command that only reads, such as status or doctor"; fi
          exec 8<&-
        fi
        info "waiting for another eigenmatrix to finish on this server${who:+ ($who)}; Ctrl-C stops waiting, changing nothing"
        waited=1
      fi
      flock 9 || die "could not lock $f"
    fi
    lock_is_current "$f" && break
    exec 9>&-; LOCK_FD_OPEN=0
  done
  LOCK_HELD=exclusive
  truncate -s 0 "$f" 2>/dev/null || true
  printf 'eigenmatrix %s, process %s, since %s\n' "$LOCK_WHAT" "$$" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >&9 || true
  settings_current && return 0
  # Taken later, as secure_data_dir made DATA_DIR (it was not there when
  # the command started): by now the command may have read standard input,
  # made temporary files or asked something, so it is not started again but
  # stops, before it changes anything.
  if [ "${1:-}" != start ]; then
    if [ "$waited" = 1 ]; then die "the settings changed while this command waited for another eigenmatrix, which set up this server meanwhile; this one stopped before changing anything. Run it again"; fi
    die "the settings changed while this command started, as it set up this server; it stopped before changing anything. Run it again"
  fi
  relaunch "$waited"
}

# What load_config reads from the settings files, and what the commands read
# from custom/: their checksums (with the file names; one that is not there
# has no line). A few processes (twice: the stamp before and the one under
# the lock), so a command pays next to nothing for it.
settings_stamp() {
  sha256sum -- "$CONFIG_FILE" "$INTEGRATIONS_FILE" 2>/dev/null || true
  [ ! -d "$CUSTOM_DIR" ] || find "$CUSTOM_DIR" -type f -print0 2>/dev/null | LC_ALL=C sort -z | xargs -0 -r sha256sum -- 2>/dev/null || true
}

# Once the lock is held: is what load_config read still so? The settings
# files and custom/ (their stamp taken before they were read, so a change
# while they were read counts too), whether the secrets are kept encrypted (the store,
# which decides the secrets folder), and the owner of DATA_DIR/synapse
# where that chose RUN_UID. (Whether a secret setting is kept in the
# secrets folder is looked at again anyway, under the lock, by
# load_secret_settings.)
SETTINGS_STAMP=""; STORE_SEEN=0
settings_current() {
  [ "$(settings_stamp)" = "$SETTINGS_STAMP" ] || return 1
  if [ -f "$SECRETS_STORE" ]; then [ "$STORE_SEEN" = 1 ] || return 1; else [ "$STORE_SEEN" = 0 ] || return 1; fi
  [ "$RUN_IDS_SEEN" = - ] || [ "$(data_owner)" = "$RUN_IDS_SEEN" ]
}

# Start eigenmatrix again in this process, keeping the lock. bash cannot read
# the settings again in place (load_config builds on what it read, the
# settings files export every name in them, and much is derived from them
# by now), so the command starts from the beginning, in the same folder,
# with the same arguments, and with the environment it was started with:
# /proc/<pid>/environ holds that, whatever was exported since (each entry
# ends in a NUL, so a value may hold a newline). That environment is put
# back in this shell, not handed over as arguments (which any user can read
# in /proc, and which would need room for it twice): what was exported
# since is exported no more, and what was there gets its value back (one
# bash keeps read-only, SHELLOPTS say, is left out). bash passes on by itself what it
# cannot hold as a variable (a name with a '-', an exported function). The
# open lock file stays fd 9, so no other run can take the lock in between;
# standard input, output and error stay what they were. Only from main's
# run_lock: nothing has read standard input, asked, or made anything to
# clean up yet. At most 3 times: holding the lock all along, a run started
# again finds the files changed only if something other than eigenmatrix
# keeps changing them. (It starts the eigenmatrix that is at its place now:
# one updated meanwhile, by a git pull, is the one that runs. If none can be
# started, it stops, having changed nothing.)
# Is the variable <name> read-only? (declare -p, which every bash 4 has.)
rl_readonly() { [[ $(declare -p -- "$1" 2>/dev/null) =~ ^declare\ -[a-zA-Z]*r ]]; }
# Put back the environment: each argument NAME=value exported as it is.
# Only positional parameters: a variable of its own would be one of the
# names it sets.
rl_restore() {
  while [ $# -gt 0 ]; do
    unset -v "${1%%=*}" 2>/dev/null || true
    export -- "$1"
    shift
  done
}
MAIN_ARGS=()
relaunch() { # <waited: 1 if it waited for the lock>
  local e n when="started" script
  local -A keep=()
  local env=() drop=()
  [ "${1:-0}" = 0 ] || when="waited for another eigenmatrix"
  [ "$RELAUNCHED" -lt 3 ] || die "the settings changed again each time this command read them ($RELAUNCHED times, holding the lock): something other than eigenmatrix keeps changing $(settings_files). This command changed nothing; run it again once that has stopped"
  [ -r "/proc/$$/environ" ] || die "the settings changed while this command $when, and it cannot start again with them (/proc/$$/environ cannot be read). It changed nothing; run it again"
  script="$EIGENMATRIX_SCRIPT"
  [ -r "$script" ] || die "the settings changed while this command $when, but it cannot start again with them: $script is gone. It changed nothing; run it again"
  while IFS= read -r -d '' e; do
    n="${e%%=*}"
    [[ $n =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && [ "$n" != "$e" ] || continue
    # (bash keeps SHLVL and _ itself. One it keeps read-only, such as
    # SHELLOPTS, holds this run's options by now: not passed on.)
    case "$n" in EIGENMATRIX_LOCK_FD|EIGENMATRIX_RELAUNCHED|EIGENMATRIX_SAID|SHLVL|_) continue ;; esac
    keep[$n]=1
    if rl_readonly "$n"; then drop+=("$n"); else env+=("$e"); fi
  done < "/proc/$$/environ"
  for n in $(compgen -e); do [ -n "${keep[$n]+x}" ] || rl_readonly "$n" || drop+=("$n"); done
  if [ "$RELAUNCHED" = 0 ]; then
    info "the settings changed while this command $when; starting it again with them (it keeps the lock)"
  else
    info "the settings changed again while this command $when; starting it again with them, time $((RELAUNCHED + 1)) of 3 (it keeps the lock)"
  fi
  env+=("EIGENMATRIX_LOCK_FD=9:$$" "EIGENMATRIX_RELAUNCHED=$((RELAUNCHED + 1)):$$" "EIGENMATRIX_SAID=$SAID")
  # Everything it needs from here on is in the positional parameters, worked
  # out before the environment is put back: that sets any name the caller's
  # environment holds, MAIN_ARGS, SELF_DIR or a local of this function among
  # them. Then only builtins and those parameters.
  set -- "the settings changed while this command $when, but it could not start again with them ($BASH $script). It changed nothing; run it again" \
    "$BASH" -- "$script" ${MAIN_ARGS[@]+"${MAIN_ARGS[@]}"}
  [ ${#drop[@]} = 0 ] || export -n -- "${drop[@]}"
  rl_restore "${env[@]}"
  # (The run started again makes a backup's folder of its own: backup_watch.)
  [ -z "$BK_DIR" ] || rm -rf -- "$BK_DIR"
  # (A failed exec returns only with execfail on and set -e off.)
  shopt -s execfail; set +e
  exec "${@:2}"
  set -e
  die "$1"
}
# Is the file open as fd 9 the one at <file> now (not one moved or removed)?
lock_is_current() { # <file>
  local held now
  held="$(stat -L -c %d:%i /proc/self/fd/9 2>/dev/null)" && now="$(stat -L -c %d:%i -- "$1" 2>/dev/null)" && [ "$held" = "$now" ]
}
# Let go of it (logs, before it follows the logs).
run_unlock() {
  [ "$LOCK_FD_OPEN" = 1 ] || return 0
  exec 9>&-
  LOCK_FD_OPEN=0; LOCK_HELD=""
}

# Before anything reads or writes DATA_DIR: an install made under a loose
# umask (777 folders, 666 files) is brought to PERMISSIONS, saying once what
# changed; a new DATA_DIR is made private. Every command that uses DATA_DIR
# comes through here (ensure_secrets), so the cost is one stat per path.
secure_data_dir() {
  if [ "$CMD_READS_ONLY" = 1 ]; then secure_data_dir_read; return 0; fi
  if [ ! -d "$DATA_DIR" ]; then ensure_dir "$DATA_DIR"; run_lock; return 0; fi
  # (Made by another run since main looked, or a link: locked now.)
  run_lock
  perm_survey owners
  # The services' folders first: what is in them is looked at as their user.
  # (The bridges' folders in the secrets folder too: when it is open.)
  local pat type who rest d base sub
  while read -r pat type who rest; do
    base="$DATA_DIR"; sub="$pat"
    [ "${pat#@secrets/}" = "$pat" ] || { base="$SECRETS_DIR"; sub="${pat#@secrets/}"; }
    [ "$type" = d ] && [ "$who" = run ] && ! svc_split "$base/$sub" || continue
    for d in "$base"/$sub; do own_service_folder "$d"; done
  done <<<"$PERMISSIONS"
  # A command that only reads goes on past a path in a service's folder that
  # it refuses (a bridge's file with a second hard link, say): it is named,
  # and the commands that change something stop at it.
  if [ "$CMD_READS_ONLY" = 1 ] || [ "$OFFBOARD_SOFT_BRIDGES" = 1 ]; then SVC_SOFT=1 perm_survey apply; else perm_survey apply; fi
  if [ ${#PERM_LOOSE[@]} -gt 0 ]; then
    local list; list="$(printf '%s, ' "${PERM_LOOSE[@]}")"
    info "tightened permissions that let other users read or change files under $DATA_DIR (see docs/security.md): ${list%, }"
  fi
  # Only with SVC_SOFT=1 (restore, of the server it sets aside; a command
  # that only reads): said, not refused.
  if [ ${#PERM_BAD[@]} != 0 ]; then
    if [ "$CMD_READS_ONLY" = 1 ]; then
      warn "left alone by this command, and refused by 'eigenmatrix up' until it is put right: $(printf '%s; ' "${PERM_BAD[@]}")"
    else
      warn "left alone, as eigenmatrix does not use them: $(printf '%s; ' "${PERM_BAD[@]}")"
    fi
  fi
  # Temporary files of write_file that an interrupted run left behind.
  # (Next to the encrypted store too: a new store that was never put in place.)
  find "$DATA_DIR" "$SECRETS_DIR" "$(dirname "$SECRETS_STORE")" -maxdepth 1 -name '.eigenmatrix-new.*' -type f -mmin +60 -delete 2>/dev/null || true
  # (And the test file of same_folder that an interrupted run left behind.)
  find "$DATA_DIR" -maxdepth 1 -name '.eigenmatrix-same-folder.*' -type f -mmin +60 -delete 2>/dev/null || true
}

# ------------------------------------------------- the services' folders ----
#
# Each service owns its folder (the 'run' folders of PERMISSIONS whose parent
# is eigenmatrix's: synapse/, postgres/, coturn/, hookshot/, bridges/<name>/,
# and each bridge's folder in the secrets folder, SECRETS_DIR/bridges/<name>/)
# and can put anything in it: a symbolic link to a file on the host, a folder
# or a named pipe where a file should be, a link in place of a subfolder, a
# file of another user. eigenmatrix, run as root, must not be led by that into
# reading a host file (and copying it where the service can read it), or
# writing, removing or changing the mode of one. So everything it does inside
# such a folder goes through svc_io, and nothing else opens a path there:
#  - The service's folder is reached by its path (an entry of DATA_DIR, of
#    bridges/ or of the secrets folder's bridges/, which only root can
#    change; a link there is root's own), each
#    subfolder by name from there, and the working directory is then checked
#    where the kernel keeps it (/proc/self/cwd): a link anywhere on the way
#    shows. From then on only names in that directory are used.
#  - The work runs as RUN_UID:RUN_GID (setpriv), so the kernel holds it to
#    what the service itself may do.
#  - A file is opened by name, without folders, and what was opened is
#    checked through its descriptor (/proc/self/fd): it is that name in that
#    folder, a regular file, of RUN_UID, with one link. Only then is it read,
#    from the descriptor; a mode is changed through it too.
#  - A file is written as a new one (O_EXCL), checked the same way, and
#    renamed over the old one: never written through.
# Anything else is refused, naming the path (doctor reports it too). What is
# guaranteed, and what not, is in docs/security.md.

# svc_split <path>: for a path inside a service's folder (not the folder
# itself), sets SVC_ROOT (the service's folder), SVC_SUB (the folders between,
# often empty) and SVC_NAME (the last name); fails for any other path.
svc_split() {
  local PERM_WHO PERM_OWNER PERM_MODE PERM_HOW PERM_TYPE   # perm_row's, kept from the caller's
  # Under DATA_DIR, or the secrets folder (a bridge's folder in it; it may be
  # DATA_DIR/secrets, so it comes first).
  local base="$DATA_DIR" rest pre="" c
  case "$1" in "$SECRETS_DIR"/*) base="$SECRETS_DIR" ;; esac
  rest="${1#"$base"/}"
  [ "$rest" != "$1" ] || return 1
  while [ "${rest#*/}" != "$rest" ]; do
    c="${rest%%/*}"; rest="${rest#*/}"; pre="${pre:+$pre/}$c"
    if perm_row "$base/$pre" d && [ "$PERM_WHO" = run ]; then
      SVC_ROOT="$base/$pre"; SVC_NAME="${rest##*/}"; SVC_SUB=""
      [ "$rest" = "$SVC_NAME" ] || SVC_SUB="${rest%/*}"
      return 0
    fi
  done
  return 1
}

# How the helper is run (svc_prepare, once RUN_UID is known): as RUN_UID when
# eigenmatrix is root; otherwise as this user, who may also own the files.
SVC_AS=(); SVC_OWNERS=""
svc_prepare() {
  if [ "$(id -u)" = 0 ]; then
    # (A setpriv that cannot do this, busybox's, fails here and not later.)
    setpriv "--reuid=$RUN_UID" "--regid=$RUN_GID" --clear-groups --inh-caps=-all --no-new-privs -- true >/dev/null 2>&1 \
      || die "'setpriv' from util-linux is required, one that can switch to another user (setpriv --reuid): eigenmatrix, run as root, works in the services' folders as RUN_UID. $(command -v setpriv >/dev/null 2>&1 && echo "The one installed ($(command -v setpriv)) cannot. ")See docs/hosts.md"
    SVC_AS=(setpriv "--reuid=$RUN_UID" "--regid=$RUN_GID" --clear-groups --inh-caps=-all --no-new-privs --)
    SVC_OWNERS="$RUN_UID"
  else
    SVC_AS=(); SVC_OWNERS="$RUN_UID"; [ "$(id -u)" = "$RUN_UID" ] || SVC_OWNERS="$RUN_UID $(id -u)"
  fi
}

# The helper: one operation on one name in the working directory, which
# svc_exec has checked. Runs as its own bash, as RUN_UID. Exits 0 when done,
# 1 when the name does not exist, 3 when it is refused and 4 when it failed,
# with the reason on standard output (nothing else is printed by then).
#   test           a file that passes
#   size           its size
#   mtime          when it was last modified, in whole seconds since 1970
#   mark           give it the modification time 2000-01-01 00:00:00 UTC
#                  (BRIDGE_UNREAD_TIME); prints the time it then has
#   read           its content
#   sum            its SHA-256, or 'missing'
#   list <glob>    the names matching the glob (in place of the name), sorted
#   write <mode>   replace it by standard input, unless that is what it holds
#                  with that mode and this owner
#   rm             remove it, if there
#   mv <to>        rename it (both names files that pass, or <to> missing)
#   mkdir <mode>   a folder: made if missing, given <mode>
#   perm <d|f> <mode> <set|cap> <check|apply>   its mode, as perm_row and
#                  apply_perm have it: prints '<mode> -> <new mode>' if it differs
#   perms          the same ('apply') for each line '<d|f> <mode> <set|cap>
#                  <path below this folder>' on standard input (code_tighten)
# Also used, as root and with root as the owner, on eigenmatrix's own checkout
# (code_tighten), where the same tricks keep a swapped-in link from being
# followed.
svc_helper() { # <op> <folder, as shown> <owners> <name> [args...]
  local op="$1" dir="$2" owners="$3" n="$4" here
  shift 4
  umask 077
  refuse() { echo "$dir/$1 $2; eigenmatrix does not use it (see docs/security.md)"; exit 3; } # <name> <why>
  here="$(readlink /proc/self/cwd)" && [ -n "$here" ] || { echo "cannot tell where $dir is"; exit 4; }
  # Else every name would look missing.
  [ -r . ] && [ -x . ] || { echo "$dir cannot be opened by the services' user ($owners); give it to that user (chown -R)"; exit 3; }
  # What is open on <fd> is <name> in this folder, a regular file of one of
  # the owners, with no other name. Returns 2 when the file open has no name
  # left (none in any folder): <name> was replaced or removed after it was
  # opened, as a service does when it renames a new file over its own; the
  # caller opens <name> again.
  wrong_owner() { # <name> <uid>
    if [ "$2" = 0 ] && [[ "$dir" == */bridges/* ]] && { [ "$1" = registration.yaml ] || [ "$1" = config.yaml ]; }; then
      refuse "$1" "belongs to user 0, not to $owners, whose it should be: the bridge image's start script generated it as root because it started without a registration (its tokens are not the installed ones); inspect it and remove it by hand"
    fi
    refuse "$1" "belongs to user $2, not to $owners, whose it should be: if you put it there, give it to that user (chown)"
  }
  check_fd() { # <fd> <name>
    local at st mode uid links
    at="$(readlink "/proc/self/fd/$1")"
    [ "$at" != "$here/$2 (deleted)" ] || return 2
    [ "$at" = "$here/$2" ] || refuse "$2" "was replaced by a link while it was opened"
    # (FD_PERM: its permission bits, for perm_one.)
    st="$(stat -L -c '%f %u %h %a' "/proc/self/fd/$1")" && read -r mode uid links FD_PERM <<<"$st" \
      || { echo "cannot read the state of $dir/$2"; exit 4; }
    [ "$links" != 0 ] || return 2
    [ $((16#$mode & 16#f000)) = $((16#8000)) ] || refuse "$2" "is not a regular file"
    case " $owners " in *" $uid "*) ;; *) wrong_owner "$2" "$uid" ;; esac
    # (Not for 'perms' on the checkout: git hard-links the objects of a local
    # clone, they are root's own, and that only takes write access away.)
    [ "$links" = 1 ] || [ "$op" = perms ] || refuse "$2" "has $links hard links: the same file has another name, maybe outside this folder"
  }
  # <name> opened on descriptor 3 and checked; 1 if there is none. A file
  # replaced or removed while it was being opened (check_fd returns 2) is
  # opened again, by name, and checked from the start: up to 10 times, 0.2
  # seconds apart, then refused.
  open_file() { # <name>
    local uid tries=0 rc
    while :; do
      if [ -L "$1" ]; then refuse "$1" "is a symbolic link"; fi
      [ -e "$1" ] || return 1
      [ -f "$1" ] || refuse "$1" "is not a regular file"
      # Said before opening, for a clear message (root, on the checkout, can
      # open anything); check_fd is what holds.
      if [ "$op" != perms ]; then
        uid="$(stat -c %u -- "$1")"
        case " $owners " in *" $uid "*) ;; *) wrong_owner "$1" "$uid" ;; esac
      fi
      { exec 3< "$1"; } 2>/dev/null || { [ -e "$1" ] || [ -L "$1" ] || return 1; refuse "$1" "cannot be opened by its owner"; }
      rc=0; check_fd 3 "$1" || rc=$?
      [ "$rc" = 2 ] || return 0
      exec 3<&-
      tries=$((tries + 1))
      [ "$tries" -lt 10 ] || refuse "$1" "kept being replaced while it was read (10 times in a row): something keeps changing it"
      sleep 0.2
    done
  }
  # Into the folder <name>, checked; 1 if there is none.
  enter_dir() { # <name>
    local st
    if [ -L "$1" ]; then refuse "$1" "is a symbolic link, not a folder"; fi
    [ -e "$1" ] || return 1
    [ -d "$1" ] || refuse "$1" "is not a folder"
    cd -P -- "$1" 2>/dev/null || { [ -e "$1" ] || [ -L "$1" ] || return 1; refuse "$1" "cannot be opened by its owner"; }
    [ "$(readlink /proc/self/cwd)" = "$here/$1" ] || refuse "$1" "was replaced by a link while it was opened"
    st="$(stat -c '%u %a' .)" || { echo "cannot read the state of $dir/$1"; exit 4; }
    DIR_PERM="${st#* }"; st="${st%% *}"
    case " $owners " in *" $st "*) ;; *) refuse "$1" "belongs to user $st, not to $owners, whose it should be: if you put it there, give it to that user (chown -R)" ;; esac
  }
  # The 'perm' operation on the name n; ends the shell it runs in.
  perm_one() { # <d|f> <mode> <set|cap> <check|apply>
    local have new target
    if [ "$1" = d ]; then enter_dir "$n" || exit 0; target=.; have="$DIR_PERM"
    else open_file "$n" || exit 0; target=/proc/self/fd/3; have="$FD_PERM"; fi
    if [ "$3" = cap ]; then new="$(printf '%o' $((8#$have & 8#$2)))"; else new="$2"; fi
    [ "$have" != "$new" ] || exit 0
    if [ "$4" = apply ]; then chmod "00$new" "$target" || { echo "cannot give $dir/$n mode $new"; exit 4; }; fi
    echo "$have -> $new"
    exit 0
  }
  local tmp old=0 f
  case "$op" in
    test) open_file "$n" || exit 1 ;;
    size) open_file "$n" || exit 1; stat -L -c %s /proc/self/fd/3 ;;
    mtime) open_file "$n" || exit 1; stat -L -c %Y /proc/self/fd/3 ;;
    mark)  open_file "$n" || exit 1
           TZ=UTC0 touch -c -t 200001010000.00 /proc/self/fd/3 || { echo "cannot set the time of $dir/$n"; exit 4; }
           stat -L -c %Y /proc/self/fd/3 ;;
    read) open_file "$n" || exit 1; cat <&3 || exit 4 ;;
    sum)  if open_file "$n"; then sha256sum <&3 | cut -c1-64; else echo missing; fi ;;
    list) shopt -s nullglob; for f in $n; do printf '%s\n' "$f"; done ;;
    rm)   open_file "$n" || exit 0; exec 3<&-; rm -f -- "$n" || exit 4 ;;
    mv)   open_file "$n" || exit 1; exec 3<&-
          if open_file "$1"; then exec 3<&-; fi
          mv -fT -- "$n" "$1" || exit 4 ;;
    write)
      if open_file "$n"; then old=1; fi
      tmp=".eigenmatrix-new.$$.$RANDOM$RANDOM"
      # shellcheck disable=SC2064
      trap "rm -f -- '$tmp'" EXIT
      set -C; exec 4> "$tmp" || { echo "cannot create a file in $dir"; exit 4; }; set +C
      check_fd 4 "$tmp" || refuse "$tmp" "was removed while it was being written"
      cat >&4 && chmod "$1" /proc/self/fd/4 || { echo "cannot write $dir/$n"; exit 4; }
      if [ "$old" = 1 ] && [ "$(stat -L -c '%a %u:%g' /proc/self/fd/3)" = "$1 $(id -u):$(id -g)" ] \
         && cmp -s /proc/self/fd/3 /proc/self/fd/4; then exit 0; fi
      exec 3<&- 4>&-
      mv -fT -- "$tmp" "$n" || { echo "cannot replace $dir/$n"; exit 4; }
      trap - EXIT ;;
    mkdir)
      if [ ! -e "$n" ] && [ ! -L "$n" ]; then mkdir -m "$1" -- "$n" || { echo "cannot make $dir/$n"; exit 4; }; fi
      enter_dir "$n"
      [ "$(stat -c %a .)" = "$1" ] || chmod "00$1" . || { echo "cannot give $dir/$n mode $1"; exit 4; } ;;
    perm) perm_one "$@" ;;
    perms)
      # Lines '<d|f> <mode> <set|cap> <path below this folder>' on standard
      # input, each as 'perm ... apply'; the subfolder on the way is entered
      # and checked like the folder itself. Stops at the first refusal. A
      # path gone by now (a lock file renamed away, its folder removed) is
      # skipped: nobody can change what is not there.
      local top_here="$here" top_dir="$dir" t m h rel
      while read -r t m h rel; do
        [ -n "$rel" ] || continue
        ( n="${rel##*/}"
          if [ "$n" != "$rel" ]; then
            if ! cd -P -- "${rel%/*}" 2>/dev/null; then
              [ -e "${rel%/*}" ] || [ -L "${rel%/*}" ] || exit 0
              refuse "${rel%/*}" "is not the folder it was (a symbolic link?)"
            fi
            [ "$(readlink /proc/self/cwd)" = "$top_here/${rel%/*}" ] \
              || refuse "${rel%/*}" "is not the folder it was (a symbolic link?)"
            here="$top_here/${rel%/*}"; dir="$top_dir/${rel%/*}"
          fi
          perm_one "$t" "$m" "$h" apply ) || exit "$?"
      done ;;
    *) echo "internal error: no operation '$op'"; exit 4 ;;
  esac
  exit 0
}

# Run the helper for SVC_ROOT/SVC_SUB/SVC_NAME (svc_split), in that folder:
# reached as described above, checked, then handed to the helper as its
# working directory (RUN_UID could not walk there through DATA_DIR itself).
svc_exec() { # <op> [args...]
  (
    cd -P -- "$SVC_ROOT" 2>/dev/null || exit 1
    top="$(readlink /proc/self/cwd)"; shown="$SVC_ROOT"
    if [ -n "$SVC_SUB" ]; then
      shown="$SVC_ROOT/$SVC_SUB"
      if ! cd -P -- "$SVC_SUB" 2>/dev/null; then
        [ ! -L "$SVC_SUB" ] && [ ! -e "$SVC_SUB" ] && exit 1
        echo "$SVC_ROOT/$SVC_SUB is not a folder; eigenmatrix does not use it (see docs/security.md)"; exit 3
      fi
      [ "$(readlink /proc/self/cwd)" = "$top/$SVC_SUB" ] \
        || { echo "$SVC_ROOT/$SVC_SUB is a symbolic link (or leads through one); eigenmatrix does not follow links in a service's folder (see docs/security.md)"; exit 3; }
    fi
    exec timeout 120 ${SVC_AS[@]+"${SVC_AS[@]}"} env -i PATH="$PATH" LC_ALL=C bash --noprofile --norc \
      -c "$(declare -f svc_helper)"'; svc_helper "$@"' svc_helper \
      "$1" "$shown" "$SVC_OWNERS" "$SVC_NAME" "${@:2}"
  )
}

# svc_io <op> <path> [args...]: one helper operation on a path inside a
# service's folder. Its output is in SVC_OUT. Returns 0, or 1 if the path
# does not exist; a refusal ends eigenmatrix with the reason (with SVC_SOFT=1
# it returns 3 instead, the reason in SVC_REFUSAL), and so does a failure.
# Call it from the shell whose variables are to be set, not from $(...).
SVC_OUT=""; SVC_REFUSAL=""; SVC_SOFT=0
svc_io() {
  local op="$1" p="$2" rc=0 SVC_ROOT SVC_SUB SVC_NAME
  shift 2
  svc_split "$p" || die "internal error: $p is not inside a service's folder"
  [ -n "$SVC_OWNERS" ] || svc_prepare
  SVC_OUT="$(svc_exec "$op" "$@" && echo .)" || rc=$?
  case "$rc" in
    0) SVC_OUT="${SVC_OUT%.}" ;;
    1) SVC_OUT="" ;;
    3) SVC_REFUSAL="$SVC_OUT"; SVC_OUT=""
       [ "$SVC_SOFT" = 1 ] || { echo "error: $SVC_REFUSAL" >&2; exit 3; } ;;
    124) die "$p: the operation '$op' did not finish within two minutes (a named pipe in place of a file?)" ;;
    *) [ -n "$SVC_OUT" ] || SVC_OUT="the operation '$op' failed"; die "$p: $SVC_OUT" ;;
  esac
  return "$rc"
}
svc_test() { svc_io test "$1"; } # <path>: 0 if it is a file that passes, 1 if there is none
svc_rm() {
  if [ -n "$PLAN_SHADOW" ]; then plan_rm "$@"; return 0; fi
  local p; for p in "$@"; do svc_io rm "$p" || true; done
} # <path>...: removed if there
svc_read() { # <path> <variable>: its content (empty if there is none; then 1)
  local rc=0; svc_io read "$1" || rc=$?
  printf -v "$2" '%s' "$SVC_OUT"; return "$rc"
}
svc_list() { # <folder>/<glob> <array variable>: the paths matching, sorted
  local d="${1%/*}" line
  svc_io list "$1" || true
  eval "$2=()"
  while IFS= read -r line; do
    [ -z "$line" ] || eval "$2+=(\"\$d/\$line\")"
  done <<<"$SVC_OUT"
}

