# Helpers for the eigenmatrix test suite. Sourced by test/run.sh.
# shellcheck shell=bash

# ------------------------------------------------------------- settings ----
# Everything machine-specific can be set from the environment.

MXT_PORT_BASE="${MXT_PORT_BASE:-28300}"           # uses MXT_PORT_BASE .. +329 (MXT_PORT_SPAN)
MXT_PREFIX="${MXT_PREFIX:-mxtest}"                # compose project prefix
MXT_UID="${MXT_UID:-$(id -u)}"                    # RUN_UID for the stacks
MXT_GID="${MXT_GID:-$(id -g)}"                    # RUN_GID for the stacks
MXT_SCRATCH="${MXT_SCRATCH:-${TMPDIR:-/tmp}/eigenmatrix-test}"
MXT_BIND="${MXT_BIND:-127.0.0.1}"                 # BIND_ADDRESS for the stacks
MXT_DISTRO="${MXT_DISTRO:-}"                     # set by test/distro.sh: the suite runs in its container, whose mounts Docker does not see
MXT_DOMAIN="${MXT_DOMAIN:-mx-test.internal}"      # made-up server name
MXT_EXTPG_NAME="${MXT_EXTPG_NAME:-$MXT_PREFIX-extpg}"
MXT_EXTPG_HOST="${MXT_EXTPG_HOST:-}"              # default: Docker's bridge gateway
MXT_EXTPG_PORT="${MXT_EXTPG_PORT:-$((MXT_PORT_BASE + 50))}"
# Component defaults from components.lock (overridable via MXT_* env vars).
_MXT_MANIFEST="${REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/components.lock"
_mxt_mref() { sed -n "s|^$1=||p" "$_MXT_MANIFEST" 2>/dev/null | head -1; }
_mxt_mimg() { local r; r="$(_mxt_mref "$1")"; echo "${r%@*}"; }
_mxt_mtag() { local r; r="$(_mxt_mimg "$1")"; echo "${r##*:}"; }

MXT_EXTPG_IMAGE="${MXT_EXTPG_IMAGE:-$(_mxt_mimg postgres.17)}"
MXT_WAIT="${MXT_WAIT:-120}"                       # seconds to wait for health
MXT_NET_BASE="${MXT_NET_BASE:-10.200.0.0/13}"      # the private range the Docker networks of a run take their ranges from (mxt_subnet)

# Images every stack is pinned to (defaults read from components.lock), so that
# a run makes no registry lookups (Docker Hub allows anonymous users 100 pulls
# per hour). Missing ones are pulled once before the run. Only the versions
# scenario looks versions up.
MXT_SYNAPSE_VERSION="${MXT_SYNAPSE_VERSION:-$(_mxt_mtag synapse)}"
MXT_ELEMENT_VERSION="${MXT_ELEMENT_VERSION:-$(_mxt_mtag element)}"
MXT_POSTGRES_IMAGE="${MXT_POSTGRES_IMAGE:-$(_mxt_mimg postgres.17)}"
MXT_NGINX_IMAGE="${MXT_NGINX_IMAGE:-$(_mxt_mimg nginx)}"
MXT_COTURN_IMAGE="${MXT_COTURN_IMAGE:-$(_mxt_mimg coturn)}"          # relay-address & update-rollback scenarios
MXT_HOOKSHOT_IMAGE="${MXT_HOOKSHOT_IMAGE:-$(_mxt_mimg hookshot)}"    # restart-rules scenario
MXT_HOOKS_PORT="$((MXT_PORT_BASE + 67))"          # its webhook port
MXT_LIVEKIT_IMAGE="${MXT_LIVEKIT_IMAGE:-$(_mxt_mimg livekit)}"       # permissions scenario
MXT_LK_JWT_IMAGE="${MXT_LK_JWT_IMAGE:-$(_mxt_mimg lk-jwt)}"          # permissions scenario
MXT_VALKEY_IMAGE="${MXT_VALKEY_IMAGE:-$(_mxt_mimg valkey)}"          # synapse-workers, topology-presets & external-redis scenarios
MXT_FETCHERY_BOT_IMAGE="${MXT_FETCHERY_BOT_IMAGE:-$(_mxt_mimg fetchery-bot)}" # first-party-bots scenario
MXT_MUSIC_BOT_IMAGE="${MXT_MUSIC_BOT_IMAGE:-$(_mxt_mimg music-bot)}"          # first-party-bots scenario
MXT_TRAEFIK_IMAGE="${MXT_TRAEFIK_IMAGE:-$(_mxt_mimg traefik)}"                # bundled-traefik scenario
MXT_TUWUNEL_IMAGE="${MXT_TUWUNEL_IMAGE:-$(_mxt_mimg tuwunel)}"                # homeserver-tuwunel & bundled-traefik scenarios
MXT_CONTINUWUITY_IMAGE="${MXT_CONTINUWUITY_IMAGE:-$(_mxt_mimg continuwuity)}" # homeserver-continuwuity scenario
MXT_BRIDGE_TAG="${MXT_BRIDGE_TAG:-}"              # empty: each bridge's tag from components.lock
MXT_TEST_BRIDGES="whatsapp signal"                # the bridges the scenarios use
# The update-and-rollback scenario updates the bundled TURN relay, whose image
# is on GitHub's registry (not Docker Hub) and keeps no data: from an older
# build to the release build and back.
MXT_COTURN_REPO="ghcr.io/coturn/coturn"
MXT_COTURN_OLD_TAG="${MXT_COTURN_OLD_TAG:-4.19.1}"     # an older release of it
# Sign-in through the Matrix Authentication Service (the mas scenarios): its
# image, an older release the update scenario updates from, a stand-in
# OpenID Connect provider (a container of the suite's own, published on
# Docker's bridge gateway so that the host and the stack's containers reach
# it at the same address).
MXT_MAS_IMAGE="${MXT_MAS_IMAGE:-$(_mxt_mimg mas)}"
MXT_MAS_REPO="ghcr.io/element-hq/matrix-authentication-service"
MXT_MAS_OLD_TAG="${MXT_MAS_OLD_TAG:-1.29.0}"
MXT_OIDC_IMAGE="${MXT_OIDC_IMAGE:-ghcr.io/navikt/mock-oauth2-server:7.0.2}"
MXT_OIDC_NAME="$MXT_PREFIX-oidc"
MXT_OIDC_PORT="$((MXT_PORT_BASE + 37))"
MXT_OIDC_HOST="${MXT_OIDC_HOST:-}"                # default: Docker's bridge gateway
# The reverse proxies the docs give recipes for (scenarios proxy-nginx,
# proxy-caddy, proxy-npm), each from its official image at the version
# docs/reverse-proxy.md names.
MXT_RP_NGINX_IMAGE="${MXT_RP_NGINX_IMAGE:-nginx:1.31.10-alpine}"
MXT_RP_CADDY_IMAGE="${MXT_RP_CADDY_IMAGE:-caddy:2.11.9-alpine}"
MXT_RP_NPM_IMAGE="${MXT_RP_NPM_IMAGE:-jc21/nginx-proxy-manager:2.17.1}"

mxt_bridge_image() {
  if [ -n "$MXT_BRIDGE_TAG" ]; then echo "dock.mau.dev/mautrix/$1:$MXT_BRIDGE_TAG"
  else _mxt_mimg "bridge-$1"; fi
}

pinned_images() {
  local b
  echo "matrixdotorg/synapse:$MXT_SYNAPSE_VERSION" "vectorim/element-web:$MXT_ELEMENT_VERSION" \
       "$MXT_POSTGRES_IMAGE" "$MXT_NGINX_IMAGE" "$MXT_EXTPG_IMAGE"
  for b in $MXT_TEST_BRIDGES; do echo "$(mxt_bridge_image "$b")"; done
}

# Write the pins into the current stack's config.
pin_images() {
  cfg_set SYNAPSE_VERSION "$MXT_SYNAPSE_VERSION"
  cfg_set ELEMENT_VERSION "$MXT_ELEMENT_VERSION"
  cfg_set POSTGRES_IMAGE "$MXT_POSTGRES_IMAGE"
  cfg_set NGINX_IMAGE "$MXT_NGINX_IMAGE"
  # (A bridge's image is pinned where it is switched on: cfg_set.)
}

unpin_images() {
  local b k
  for k in SYNAPSE_VERSION ELEMENT_VERSION POSTGRES_IMAGE NGINX_IMAGE; do cfg_unset "$k"; done
  for b in $MXT_TEST_BRIDGES; do cfg_unset "$(bridge_key "$b")_IMAGE"; done
}

bridge_key() { echo "BRIDGE_$(echo "$1" | tr '[:lower:]-' '[:upper:]_')"; }

# Label put on the containers the suite starts itself (outside compose).
MXT_LABEL="eigenmatrix-test=$MXT_PREFIX"

# Host to reach published ports on.
mxt_host() { if [ "$MXT_BIND" = 0.0.0.0 ]; then echo 127.0.0.1; else echo "$MXT_BIND"; fi; }

# --------------------------------------------------------------- output ----

PASSED=0; FAILED=0
SCENARIO_FAILED=0
LOG_DIR=""

if [ -t 1 ]; then C_OK=$'\e[32m'; C_BAD=$'\e[31m'; C_DIM=$'\e[2m'; C_OFF=$'\e[0m'
else C_OK=""; C_BAD=""; C_DIM=""; C_OFF=""; fi

say()  { echo "$*"; }
note() { echo "  ${C_DIM}..    $*${C_OFF}"; }
# A part of a scenario that cannot be tried on this machine or in this run,
# and why: the scenario goes on (and may pass), and the run lists the part at
# its end; with --no-skips it makes the run fail (test/run.sh).
SKIP_PARTS=()
skip_part() { SKIP_PARTS+=("$*"); echo "  skip  $*"; }
pass() { PASSED=$((PASSED + 1)); echo "  ${C_OK}ok${C_OFF}    $1"; }
fail() {
  FAILED=$((FAILED + 1)); SCENARIO_FAILED=1
  echo "  ${C_BAD}FAIL${C_OFF}  $1"
  shift
  local line
  for line in "$@"; do printf '%s\n' "$line" | sed 's/^/          /'; done
}

# check <description> <command...>: passes when the command succeeds.
check() {
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

# check_eq <description> <expected> <actual>
check_eq() {
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "expected: $2" "actual:   $3"; fi
}

# check_ne <description> <unexpected> <actual>
check_ne() {
  if [ "$2" != "$3" ]; then pass "$1"; else fail "$1" "did not expect: $2"; fi
}

# check_has <description> <needle> <haystack>
check_has() {
  case "$3" in
    *"$2"*) pass "$1" ;;
    *) fail "$1" "expected to find: $2" "in: $(printf '%s' "$3" | tail -5)" ;;
  esac
}

# check_lacks <description> <needle> <haystack>
check_lacks() {
  case "$3" in
    *"$2"*) fail "$1" "did not expect to find: $2" ;;
    *) pass "$1" ;;
  esac
}

# A step is something a scenario needs in order to go on (not an assertion
# in itself). If it fails, the scenario stops.
#   step <description> <command...> || return 1
step() {
  local desc="$1"; shift
  if "$@"; then note "$desc"; return 0; fi
  fail "$desc (could not continue)"
  return 1
}

# ---------------------------------------------------------------- stacks ----
#
# A stack is a scratch folder with a config.env and a compose project of its
# own. use_stack selects one; the helpers below then act on it.

STACKS=()          # stacks this run created, for cleanup
declare -A STACK_FAILED=()

stack_project() { echo "$MXT_PREFIX-$1"; }
stack_dir()     { echo "$MXT_SCRATCH/$1"; }

# The suite uses MXT_PORT_SPAN ports from MXT_PORT_BASE. Every stack has
# offsets of its own (none shares one with another stack, so no scenario
# depends on another's stack being gone): stack_ports, the homeserver, web
# client and lookup files (a stack without the last two repeats an offset of
# its own), and stack_extra_ports, everything else it publishes. A few are
# the suite's own containers' (MXT_SHARED_OFFSETS). preflight checks that
# no offset is given twice, and that every one a run needs is free.
MXT_PORT_SPAN=360
MXT_SHARED_OFFSETS="37 50 66"   # the stand-in provider, the external PostgreSQL, the stand-in registry
stack_ports() {
  case "$1" in
    main)    echo "8 80 81" ;;
    ext)     echo "18 90 91" ;;
    extown)  echo "243 244 244" ;;  # no web client or lookup files
    exttls)  echo "240 241 241" ;;  # no web client or lookup files
    unknown) echo "28 92 93" ;;
    guard)   echo "38 94 95" ;;
    callscfg) echo "48 96 97" ;;
    hookscfg) echo "58 98 99" ;;
    callsdoc) echo "68 70 71" ;;
    ratelim) echo "69 82 83" ;;
    settings) echo "84 85 86" ;;
    relayaddr) echo "75 76 77" ;;
    abhook) echo "100 101 102" ;;
    perm) echo "0 1 2" ;;
    nonroot) echo "11 12 13" ;;
    encbak) echo "14 15 16" ;;
    svcdir) echo "22 23 24" ;;
    encsec) echo "43 44 45" ;;
    mascfg) echo "106 107 108" ;;   # starts no container
    lookups) echo "113 114 115" ;;
    masauth) echo "17 19 20" ;;
    masnew) echo "55 57 57" ;;      # no web client or lookup files
    masusers) echo "110 111 111" ;; # no web client or lookup files
    masmig) echo "120 121 122" ;;
    masenc) echo "130 131 131" ;;   # no web client or lookup files
    twosrv) echo "140 141 141" ;;   # no web client or lookup files
    pxdef) echo "170 171 172" ;;    # starts no container
    pxnet) echo "173 174 175" ;;
    pxnet2) echo "181 182 182" ;;   # no web client or lookup files
    pxtls) echo "183 184 185" ;;
    pxmas) echo "190 191 191" ;;    # no web client or lookup files
    pxctr) echo "195 196 197" ;;    # (nothing published but the stand-in proxy: PROXY_NETWORK)
    pxctr2) echo "199 199 199" ;;   # no web client or lookup files
    brfiles) echo "150 150 150" ;;  # no web client or lookup files
    secset) echo "154 155 155" ;;   # no web client or lookup files
    storage) echo "160 161 162" ;;  # starts no container
    lockw) echo "163 164 165" ;;    # starts no container
    hostchk) echo "103 104 105" ;;  # starts no container
    bootlk) echo "147 148 148" ;;   # no web client or lookup files
    dbroles) echo "149 149 149" ;;  # no web client or lookup files
    callsreg) echo "133 133 133" ;; # no web client or lookup files
    custom) echo "30 31 31" ;;      # no lookup files
    customtab) echo "32 33 34" ;;   # starts no container
    pxreal) echo "39 59 79" ;;
    email) echo "35 36 40" ;;
    emailmas) echo "41 41 41" ;;   # no web client or lookup files
    mout) echo "200 201 202" ;;
    misdisk) echo "151 152 152" ;;  # no web client or lookup files
    ssodir) echo "205 206 207" ;;
    mediadir) echo "210 211 211" ;; # no web client or lookup files
    stknet) echo "204 204 204" ;;   # no web client or lookup files
    bdrill) echo "212 213 213" ;;   # no web client or lookup files
    cfgplan) echo "214 215 216" ;;
    secren) echo "220 220 220" ;;   # no web client or lookup files
    secrenmas) echo "228 228 228" ;; # no web client or lookup files
    secrenext) echo "230 230 230" ;; # no web client or lookup files
    brenc) echo "231 232 232" ;;     # no web client or lookup files
    offboard) echo "235 235 235" ;; # no web client or lookup files
    offboardmas) echo "236 236 236" ;; # no web client or lookup files
    setupchk) echo "218 219 238" ;;
    tuichk) echo "239 239 239" ;;    # starts no container
    upcompat) echo "246 247 248" ;;
    mclients) echo "250 251 252" ;;
    newbr)    echo "260 261 262" ;;
    ecosvc)   echo "270 271 272" ;;
    admops)   echo "280 281 282" ;;
    synwrk)   echo "290 291 292" ;;
    topo)     echo "300 301 302" ;;
    extredis) echo "310 311 312" ;;
    fpbots)   echo "320 321 322" ;;
    tfbund)   echo "330 331 332" ;;
    tuwunel)  echo "340 341 342" ;;
    contwu)   echo "350 351 352" ;;
    recchk)   echo "356 356 356" ;;  # starts no container
    *) echo "unknown stack $1" >&2; return 1 ;;
  esac
}
stack_extra_ports() {
  case "$1" in
    main)      echo "67" ;;                     # webhooks (MXT_HOOKS_PORT)
    lookups)   echo "60 61 62 63 64 65" ;;      # the update scenario's relay and relay ports
    abhook)    echo "78" ;;                     # the sign-in service (mas-switch)
    callsdoc)  echo "72 73 74" ;;               # calls
    nonroot)   echo "146" ;;                    # a throwaway listener, for the port check
    relayaddr) echo "87 88 89" ;;               # the relay
    perm)      echo "3 4 5 6 7 9 10" ;;         # calls +3 to +5, relay +6, +9 and +10, webhooks +7
    svcdir)    echo "25 26 27 29" ;;            # relay +25 to +27, webhooks +29
    encsec)    echo "46 47 49 51 52 53 54" ;;   # calls +46, +47 and +49, relay +51 to +53, webhooks +54
    masauth)   echo "21 139" ;;                 # the sign-in service +21, webhooks +139 (mas-restore)
    masnew)    echo "56" ;;                     # the sign-in service
    masusers)  echo "112" ;;                    # the sign-in service
    masmig)    echo "123 124 125 126 127" ;;    # the sign-in service +123, calls +124 to +126, webhooks +127
    masenc)    echo "132" ;;                    # the sign-in service
    twosrv)    echo "142 143 144 145" ;;        # the second server's homeserver +142, relay +143 to +145
    pxnet)     echo "176 177 178 179 180 166 167" ;;   # calls +176 to +178, webhooks +179, the test proxy +180, its HTTPS +166, the tunnel +167
    pxtls)     echo "186 187 188 189 193 168 169" ;;   # calls +186 to +188, webhooks +189, the test proxy +193, its HTTPS +168, the tunnel +169
    pxmas)     echo "192 194" ;;                # the sign-in service +192, the test proxy +194
    pxctr)     echo "198" ;;                    # the stand-in proxy of PROXY_CONTAINER
    callsreg)  echo "134 135 136 137" ;;        # calls +134 to +136, webhooks +137
    customtab) echo "156 157 158 159" ;;       # calls +156 to +158, the sign-in service +159 (never started)
    mout)      echo "203" ;;                    # its own stand-in registry
    pxreal)    echo "109 116 117 118 119 128 129 138" ;;   # calls +109, +116, +117, webhooks +118, the sign-in service +119, the proxy's HTTPS +128, the tunnel +129, Nginx Proxy Manager's API +138
    emailmas)  echo "42" ;;                     # the sign-in service
    misdisk)   echo "153" ;;                    # webhooks
    ssodir)    echo "208 209" ;;                # its own stand-in provider +208, the sign-in service +209
    exttls)    echo "242" ;;                    # the sign-in service
    extown)    echo "245" ;;                    # the sign-in service
    cfgplan)   echo "217" ;;                    # webhooks (and alternate subnet slot)
    secren)    echo "221 222 223 224 225 226 227" ;; # calls +221..+223, relay +224..+226, webhooks +227
    secrenmas) echo "229" ;;                    # the sign-in service
    brenc)     echo "234" ;;                    # the sign-in service
    offboardmas) echo "237" ;;                  # the sign-in service
    upcompat) echo "249" ;;                     # coturn port slot for update --plan
    mclients) echo "253 254 255 256 257 258 259" ;; # hydrogen +253, cinny +254, sable +255, schildichat +256, fluffychat +257, commet +258, wizardchat +259
    newbr)    echo "263 264" ;;                 # webhooks +263, bridge-email smtp +264
    ecosvc)   echo "273 274 275 276" ;;         # sygnal +273, ntfy +274, maubot +275, mock forgejo +276
    extredis) echo "313" ;;                     # external Redis test network subnet slot
    fpbots)   echo "323 324 325 326" ;;         # calls +323..+325, fetchery-bot webhook +326
    tfbund)   echo "333 334" ;;                 # bundled Traefik HTTP +333, HTTPS +334
    tuwunel)  echo "343 344 345" ;;             # calls +343..+345
    contwu)   echo "353 354 355" ;;             # calls +353..+355
  esac
}
# The offset of a stack's first extra port, and so on: stack_extra <stack> <n>.
stack_extra() { local p; read -r -a p <<<"$(stack_extra_ports "$1")"; echo "$((MXT_PORT_BASE + p[$2 - 1]))"; }

# Docker networks. Every network a run makes has a range of its own, so that
# none takes one from Docker's address pools: each stack's (NETWORK_SUBNET)
# and the suite's own (MXT_PROXY_NET, MXT_RP_NET). Each is the /27 of one
# port of the run in MXT_NET_BASE, by number: a stack's is its homeserver
# port's, a network of the suite's the port of a container on it. No two
# stacks or networks of a run have a port in common, nor do two runs with
# port ranges of their own, so neither do their ranges (with the default
# /13, for any two ports less than 16384 apart). A /27, as a stack with
# every service needs 26 addresses (docs/networking.md). Scenario
# stack-network starts its stack on Docker's choice, the default.
mxt_subnet() { # <port>
  local IFS=. b n p="${MXT_NET_BASE#*/}" slots
  read -r -a b <<<"${MXT_NET_BASE%/*}"
  n=$(( (10#${b[0]} << 24) | (10#${b[1]} << 16) | (10#${b[2]} << 8) | 10#${b[3]} ))
  n=$(( n & ~((1 << (32 - 10#$p)) - 1) & 0xFFFFFFFF ))
  slots=$(( 1 << (32 - 10#$p - 5) ))
  n=$(( n + ($1 % slots) * 32 ))
  echo "$(( (n >> 24) & 255 )).$(( (n >> 16) & 255 )).$(( (n >> 8) & 255 )).$(( n & 255 ))/27"
}
stack_subnet() { local p; read -r -a p <<<"$(stack_ports "$1")"; mxt_subnet "$((MXT_PORT_BASE + p[0]))"; } # <stack>
# A network of the suite's own (a stand-in's, a reverse proxy's), labelled,
# on the range of a port of the run that the container on it uses (an
# offset of stack_extra_ports or MXT_SHARED_OFFSETS), or on a range given
# as such (a part of one of these). Further options go to docker network
# create.
mxt_net_create() { # <name> <port | a.b.c.d/n> [options...]
  local name="$1" r="$2"; shift 2
  case "$r" in */*) ;; *) r="$(mxt_subnet "$r")" ;; esac
  docker network create --label "$MXT_LABEL" --subnet "$r" "$@" "$name" >/dev/null
}

use_stack() {
  STACK="$1"
  PROJECT="$(stack_project "$1")"
  SDIR="$(stack_dir "$1")"
  CFG="$SDIR/config.env"
  INT="$SDIR/integrations.env"   # the optional integrations file (absent unless a scenario writes it)
  DATA="$SDIR/data"
  local p; read -r -a p <<<"$(stack_ports "$1")"
  SYN_PORT=$((MXT_PORT_BASE + p[0]))
  EL_PORT=$((MXT_PORT_BASE + p[1]))
  WK_PORT=$((MXT_PORT_BASE + p[2]))
  HS="http://$(mxt_host):$SYN_PORT"
}

# Create a fresh scratch folder for the current stack with a config built
# from config.example.env.
new_stack() {
  use_stack "$1"
  [ ! -e "$SDIR" ] || { echo "scratch folder $SDIR already exists" >&2; return 1; }
  mkdir -p "$SDIR"
  touch "$SDIR/.eigenmatrix-test"
  case " ${STACKS[*]} " in *" $1 "*) ;; *) STACKS+=("$1") ;; esac
  cp "$REPO/config.example.env" "$CFG"
  cfg_set MATRIX_SERVER_NAME "$MXT_DOMAIN"
  cfg_set MATRIX_HOMESERVER_HOST "matrix.$MXT_DOMAIN"
  cfg_set ELEMENT_HOST "element.$MXT_DOMAIN"
  stack_local_settings
}

# The settings that keep a stack in its own corner of the machine.
stack_local_settings() {
  cfg_set DATA_DIR "$DATA"
  cfg_set COMPOSE_PROJECT "$PROJECT"
  cfg_set RUN_UID "$MXT_UID"
  cfg_set RUN_GID "$MXT_GID"
  cfg_set BIND_ADDRESS "$MXT_BIND"
  cfg_set SYNAPSE_PORT "$SYN_PORT"
  cfg_set ELEMENT_PORT "$EL_PORT"
  cfg_set WELLKNOWN_PORT "$WK_PORT"
  cfg_set BACKUP_DIR "$SDIR/backups"
  cfg_set NETWORK_SUBNET "$(stack_subnet "$STACK")"
  pin_images
}

# The file a setting goes in: the integrations' settings (BRIDGE_*,
# ENABLE_WEBHOOKS, WEBHOOKS_*), given for a config file, go in the
# integrations.env next to it (made on first use), as eigenmatrix refuses
# them in config.env; everything else in the file named.
cfg_file_for() { # <file> <KEY>
  case "${1##*/}:$2" in
    config.env:BRIDGE_*|config.env:ENABLE_WEBHOOKS|config.env:WEBHOOKS_*) echo "${1%/*}/integrations.env" ;;
    *) echo "$1" ;;
  esac
}

# cfg_set KEY VALUE: replace any line setting KEY (commented or not) with
# KEY='VALUE', in CFG or, for an integration's setting, in the
# integrations.env next to it (cfg_file_for). Values must not contain a
# single quote. cfg_set_raw writes into CFG itself, whatever the key.
# A test bridge's on/off line brings its pinned image (MXT_BRIDGE_TAG) into
# the same file, unless the file pins it already.
cfg_set() {
  local f b k; f="$(cfg_file_for "$CFG" "$1")"
  [ -f "$f" ] || : > "$f"
  CFG="$f" cfg_set_raw "$@" || return 1
  for b in $MXT_TEST_BRIDGES; do
    k="$(bridge_key "$b")"
    [ "$1" = "$k" ] && ! grep -q "^${k}_IMAGE=" "$f" || continue
    CFG="$f" cfg_set_raw "${k}_IMAGE" "$(mxt_bridge_image "$b")"
  done
}
cfg_set_raw() {
  case "$2" in *"'"*) echo "cfg_set: single quotes are not supported in values" >&2; return 1 ;; esac
  cfg_unset_raw "$1"
  printf "%s='%s'\n" "$1" "$2" >> "$CFG"
}

# cfg_set_q KEY VALUE: the same for any value (quotes, line breaks), written
# as bash's printf %q quotes it.
cfg_set_q() {
  cfg_unset "$1"
  printf '%s=%q\n' "$1" "$2" >> "$CFG"
}

cfg_unset() {
  local f; f="$(cfg_file_for "$CFG" "$1")"
  [ ! -f "$f" ] || CFG="$f" cfg_unset_raw "$1"
}
cfg_unset_raw() {
  { grep -Ev "^#?$1=" "$CFG" || true; } > "$CFG.tmp"
  mv "$CFG.tmp" "$CFG"
}

# cfg_get KEY: the value cfg_set wrote for KEY (empty if none).
cfg_get() {
  local f; f="$(cfg_file_for "$CFG" "$1")"
  [ ! -f "$f" ] || sed -n "s/^$1='\(.*\)'\$/\1/p" "$f" | tail -1
}

# The stamp eigenmatrix writes next to the settings file (the server they
# run, where its data is), one of its lines, and removing it: a scenario that
# empties DATA_DIR on purpose to start a new server there does that too.
stamp_of() { echo "$(dirname "$CFG")/.$(basename "$CFG").server"; }
stamp_get() { sed -n "s/^$1=//p" "$(stamp_of)" 2>/dev/null | head -1; } # <KEY>
stamp_forget() { rm -f -- "$(stamp_of)"; }

# cfg_bridges "<names>": switch on exactly these bridges, one
# BRIDGE_<NAME>='true' line each, in the integrations.env next to CFG;
# cfg_bridges_on lists the ones switched on.
cfg_bridges() {
  local b f; f="$(cfg_file_for "$CFG" BRIDGE_)"
  [ -f "$f" ] || : > "$f"
  { grep -Ev "^BRIDGE_[A-Z_]+='true'\$" "$f" || true; } > "$f.tmp"
  mv "$f.tmp" "$f"
  for b in $1; do cfg_set "$(bridge_key "$b")" true; done
}
cfg_bridges_on() {
  local f; f="$(cfg_file_for "$CFG" BRIDGE_)"
  [ ! -f "$f" ] || sed -n "s/^BRIDGE_\([A-Z_]*\)='true'\$/\1/p" "$f" | tr '[:upper:]_' '[:lower:]-' | xargs
}

# The current stack's settings files and custom/ as they are, kept under
# <name> in its folder, and put back (an integrations.env or custom/ that was
# not there removed).
settings_keep() { # <name>
  cp -p "$CFG" "$SDIR/.keep-$1.cfg"
  if [ -f "$INT" ]; then cp -p "$INT" "$SDIR/.keep-$1.int"; else rm -f "$SDIR/.keep-$1.int"; fi
  rm -rf -- "$SDIR/.keep-$1.custom"; [ ! -d "$SDIR/custom" ] || cp -a -- "$SDIR/custom" "$SDIR/.keep-$1.custom"
}
settings_back() { # <name>
  cp -p "$SDIR/.keep-$1.cfg" "$CFG"
  if [ -f "$SDIR/.keep-$1.int" ]; then cp -p "$SDIR/.keep-$1.int" "$INT"; else rm -f "$INT"; fi
  rm -rf -- "$SDIR/custom"; [ ! -d "$SDIR/.keep-$1.custom" ] || cp -a -- "$SDIR/.keep-$1.custom" "$SDIR/custom"
}

# The same for the integrations file, which is created on first use.
int_set()   { local CFG="$INT"; [ -f "$CFG" ] || : > "$CFG"; cfg_set "$@"; }
int_unset() { local CFG="$INT"; [ ! -f "$CFG" ] || cfg_unset "$@"; }

# Run eigenmatrix against the current stack. Its output goes to a log file;
# CTL_LOG names it and CTL_OUT holds it. Every name eigenmatrix declares (see
# 'eigenmatrix settings') is removed from the caller's environment first, so
# only the scratch config counts.
# CTL_ENV: extra NAME=value settings for the eigenmatrix process (normally none).
# CTL_BIN: another copy of eigenmatrix to run (normally the repository's).
# CTL_UMASK: the umask it runs with (normally the one the suite was started
# with, MXT_CALLER_UMASK; eigenmatrix must not depend on it).
# CTL_AS: a command that runs it as another user (normally none: this one).
CTL_N=0; CTL_ENV=(); CTL_BIN=""; CTL_UMASK=""; CTL_AS=()
CTL_UNSET=""   # the declared names, read from eigenmatrix once
ctl() {
  CTL_N=$((CTL_N + 1))
  CTL_LOG="$LOG_DIR/$(printf '%03d' "$CTL_N")-$STACK-$1.log"
  local rc=0
  vol_watch_start
  [ -n "$CTL_UNSET" ] || CTL_UNSET=" $("$REPO/eigenmatrix" settings | awk '$1 !~ /^#/ && $5 != "passthrough" {print $1}' | xargs) EIGENMATRIX_INTEGRATIONS "
  (
    for v in $(compgen -e); do
      case "$CTL_UNSET" in *" $v "*) unset "$v" ;; esac
    done
    export EIGENMATRIX_CONFIG="$CFG"   # integrations.env, if any, is the one next to it
    if [ -n "$CTL_BIN" ] && [ ! -e "$(dirname "$CTL_BIN")/release.json" ]; then
      export EIGENMATRIX_RELEASE="$REPO/release.json"
    fi
    if [ -n "$CTL_BIN" ] && [ ! -e "$(dirname "$CTL_BIN")/topologies.json" ]; then
      export EIGENMATRIX_TOPOLOGIES="$REPO/topologies.json"
    fi
    # Not the real Appdata Backup plugin's settings, on an Unraid test machine;
    # the unraid-backup scenario points it at sample files with CTL_ENV.
    export EIGENMATRIX_APPDATA_BACKUP_CONFIG="$MXT_SCRATCH/no-appdata-backup-plugin.json"
    umask "${CTL_UMASK:-${MXT_CALLER_UMASK:-022}}"
    exec ${CTL_AS[@]+"${CTL_AS[@]}"} env ${CTL_ENV[@]+"${CTL_ENV[@]}"} "${CTL_BIN:-$REPO/eigenmatrix}" "$@"
  ) >"$CTL_LOG" 2>&1 || rc=$?
  CTL_OUT="$(cat "$CTL_LOG")"
  return "$rc"
}

# Like ctl, but print the tail of its log when it fails (for steps).
ctl_ok() {
  if ctl "$@"; then return 0; fi
  echo "          eigenmatrix $* failed; last lines of $CTL_LOG:"
  tail -15 "$CTL_LOG" | sed 's/^/          | /'
  return 1
}

compose_p() { docker compose -p "$PROJECT" -f "$DATA/compose.yaml" "$@"; }

# Containers of the current stack's compose project.
stack_containers() {
  docker ps -aq --filter "label=com.docker.compose.project=$PROJECT"
}

# "service started-at restarts=N" for every container of the stack, sorted.
# A restart or a recreation changes the start time; the restart count tells
# a restart by Docker's restart policy (a crash) from one by eigenmatrix.
start_times() {
  local ids; ids="$(stack_containers)"
  [ -n "$ids" ] || return 0
  # shellcheck disable=SC2086
  docker inspect --format '{{index .Config.Labels "com.docker.compose.service"}} {{.State.StartedAt}} restarts={{.RestartCount}}' $ids | sort
}

# starts_in_output <service>: how often docker compose reported starting a
# container of the service during the last eigenmatrix run (a recreation and a
# restart count once each). Docker's own event log is no use for this: it
# keeps only the last few hundred events of the whole machine.
starts_in_output() { grep -cE "Container $PROJECT-$1-[0-9]+ +Started([[:space:]]|\$)" <<<"$CTL_OUT" || true; }

# Service names of running containers, space separated and sorted.
running_services() {
  local ids; ids="$(docker ps -q --filter "label=com.docker.compose.project=$PROJECT")"
  [ -n "$ids" ] || return 0
  # shellcheck disable=SC2086
  docker inspect --format '{{index .Config.Labels "com.docker.compose.service"}}' $ids | sort | xargs
}

# Wait until every container of the stack is running and ready: one with a
# health check reports healthy, one without is asked directly (see
# service_ready). "Running" alone is not enough: a bridge is running long
# before it has rewritten its config and answers, and assertions that compare
# state before and after a command must not start while it is still doing so.
# Polls until MXT_WAIT seconds have passed; prints the states it ended with.
wait_healthy() {
  local deadline=$((SECONDS + MXT_WAIT)) states bad svc
  while :; do
    states="$(container_states)"
    bad="$(echo "$states" | awk '$2 != "running" || ($3 != "-" && $3 != "healthy")')"
    if [ -n "$states" ] && [ -z "$bad" ]; then
      bad=""
      for svc in $(awk '$3 == "-" {print $1}' <<<"$states"); do
        service_ready "$svc" || bad="$bad $svc"
      done
      [ -n "$bad" ] || { echo "$states"; return 0; }
    fi
    [ "$SECONDS" -lt "$deadline" ] || break
    sleep 2
  done
  echo "$states"
  [ -z "$bad" ] || echo "not ready:$(echo "$bad" | awk '{print $1}' | xargs)"
  return 1
}

# service_ready <service>: a service without a health check of its own does
# its job. Bridges: the homeserver can ping them (they are past start-up,
# which includes rewriting their config). The web servers: they answer.
mas_health_here() { compose_p exec -T synapse curl -fsS -m 5 -o /dev/null http://mas:8081/health >/dev/null 2>&1 </dev/null; }
# With PROXY_NETWORK or PROXY_TLS the web services publish nothing: they are
# asked through the stack's edge, from inside it (edge_code).
edge_code() { # <port> <path>
  local scheme=http; ! grep -q ' ssl;' "$DATA/edge/edge.conf" 2>/dev/null || scheme=https
  compose_p exec -T edge curl -sk -m 10 -o /dev/null -w '%{http_code}' "$scheme://127.0.0.1:$1$2" </dev/null 2>/dev/null || true
}
web_ready() { # <port> <path>
  if [ -f "$DATA/edge/edge.conf" ]; then [ "$(edge_code "$1" "$2")" = 200 ]
  else code_is 200 "http://$(mxt_host):$1$2"; fi
}
service_ready() {
  case "$1" in
    bridge-*)  as_ping "${1#bridge-}" ;;
    element)   web_ready "$EL_PORT" /config.json ;;
    wellknown) web_ready "$WK_PORT" /.well-known/matrix/server ;;
    # (The sign-in service's image has no shell or HTTP client for a health
    # check of its own, and the check is on its internal listener: asked
    # from the homeserver's container, as eigenmatrix does.)
    mas)       mas_health_here ;;
    *)         return 0 ;;
  esac
}

# ------------------------------------------------------- "nothing changed" ----
#
# data_snapshot [dir]: what eigenmatrix manages under DATA_DIR (default: the
# current stack's), one line per path: type, mode, owner, SHA-256 for files,
# path. Compare a snapshot from before a command with one from after it to
# show the command changed nothing eigenmatrix is responsible for.
#
# Everything is included except state the running services write themselves,
# by a fixed rule rather than by the paths one run happened to see:
#   - the database and media stores: postgres/, synapse/media_store/
#   - service logs and pid files: any logs/ folder, *.log, *.log.<n>, *.pid
#   - SQLite databases and their journals: *.db, *.db-*, *.sqlite*
#   - caches: any cache/ or .cache/ folder
#   - eigenmatrix's lock file, .eigenmatrix.lock, which names the run that holds
#     it (each command that changes something writes it)
# eigenmatrix never writes the others (it only creates the two stores), so
# leaving them out hides nothing it does; a new file anywhere else, a changed
# mode or a stray temporary file still shows. Bridge configs are included:
# a bridge rewrites its own only when it starts, which start_times catches.
data_snapshot() {
  local root="${1:-$DATA}" type mode own path
  [ -d "$root" ] || return 0
  (cd "$root" && find . \( -path ./postgres -o -path ./synapse/media_store -o -path "./scratch/*/*" \
        -o -name logs -o -name cache -o -name .cache \) -prune \
      -o -type f \( -name '*.log' -o -name '*.log.[0-9]*' -o -name '*.pid' -o -name .eigenmatrix.lock \
        -o -name '*.db' -o -name '*.db-*' -o -name '*.sqlite*' \) \
      -o -printf '%y %m %u:%g %p\n' | LC_ALL=C sort -k4 \
    | while read -r type mode own path; do
        if [ "$type" = f ]; then
          echo "$type $mode $own $(sha256sum < "$path" | cut -c1-64) $path"
        else
          echo "$type $mode $own - $path"
        fi
      done)
}

# The lines that differ between two snapshots, for a failure message.
snapshot_diff() { diff <(echo "$1") <(echo "$2") | grep '^[<>]' | head -20; }

# check_unchanged <description> <snapshot before> [dir]
check_unchanged() {
  local after; after="$(data_snapshot "${3:-}")"
  if [ "$2" = "$after" ]; then pass "$1"; else fail "$1" "$(snapshot_diff "$2" "$after")"; fi
}

# Show that data_snapshot ignores what services write and sees what eigenmatrix
# manages, on a made-up DATA_DIR in the scratch folder.
check_snapshot_rule() {
  local d="$MXT_SCRATCH/snapshot-rule" base f
  rm -rf -- "$d"
  mkdir -p "$d"/{postgres/pgdata,synapse/media_store/local_content,secrets/appservices,secrets/bridges/signal,bridges/signal/logs,bridges/imessage}
  for f in secrets/postgres_password compose.yaml versions.lock synapse/homeserver.yaml secrets/signing.key \
           secrets/appservices/signal.yaml secrets/bridges/signal/config.yaml secrets/bridges/signal/registration.yaml; do
    echo "$f" > "$d/$f"
  done
  chmod 600 "$d/secrets/postgres_password"
  base="$(data_snapshot "$d")"
  # What the services write while they run.
  echo row >> "$d/postgres/pgdata/base"
  echo img > "$d/synapse/media_store/local_content/x"
  echo line >> "$d/bridges/signal/logs/bridge.log"
  echo old > "$d/bridges/signal/logs/bridge-2026-01-01T00-00-00.000.log"
  echo 1 > "$d/synapse/homeserver.pid"
  echo line > "$d/bridges/imessage/bridge.log.1"
  echo db > "$d/bridges/imessage/mautrix-imessage.db"
  echo wal > "$d/bridges/imessage/mautrix-imessage.db-wal"
  mkdir -p "$d/bridges/imessage/.cache" && echo c > "$d/bridges/imessage/.cache/x"
  if [ "$base" = "$(data_snapshot "$d")" ]; then pass "snapshot rule: what services write is left out"
  else fail "snapshot rule: what services write is left out" "$(snapshot_diff "$base" "$(data_snapshot "$d")")"; fi
  # What eigenmatrix manages: each change, made to a copy, must show.
  local change
  for change in "a changed secret:echo x >> secrets/postgres_password" \
                "a changed mode:chmod 644 secrets/postgres_password" \
                "a changed bridge config:echo x >> secrets/bridges/signal/config.yaml" \
                "a removed registration:rm secrets/appservices/signal.yaml" \
                "a new file:echo x > synapse/homeserver.yaml.tmp" \
                "a new bridge folder:mkdir bridges/nosuchbridge"; do
    rm -rf -- "$d.copy"; cp -a "$d" "$d.copy"
    (cd "$d.copy" && eval "${change#*:}")
    if [ "$base" != "$(data_snapshot "$d.copy")" ]; then pass "snapshot rule sees ${change%%:*}"
    else fail "snapshot rule sees ${change%%:*}" "the snapshot did not change"; fi
  done
  rm -rf -- "$d" "$d.copy"
}

# -------------------------------------------------------- modular source ----
#
# eigenmatrix sources lib/[0-9][0-9]-*.sh at runtime. These helpers copy the
# full script+lib tree for fault-injection/isolation tests and stream the
# combined source for pure-function extraction without weakening any assertion.
em_src_cat() { cat "$REPO/eigenmatrix" "$REPO"/lib/[0-9][0-9]-*.sh; }
em_copy_tree() { # <dest_dir>
  local dst="$1"
  mkdir -p "$dst" && cp -p "$REPO/eigenmatrix" "$dst/eigenmatrix" \
    && rm -rf "$dst/lib" && cp -r "$REPO/lib" "$dst/lib" \
    && chmod 755 "$dst/eigenmatrix"
}
em_copy_sed() { # <dest_dir> <sed args...>
  local dst="$1"; shift
  em_copy_tree "$dst" || return 1
  sed -i "$@" "$dst/eigenmatrix" "$dst"/lib/[0-9][0-9]-*.sh
}
em_diff_count() { # <dest_dir>: total changed lines across eigenmatrix and lib/*.sh
  local dst="$1" c=0 n f
  n="$(diff "$REPO/eigenmatrix" "$dst/eigenmatrix" | grep -c '^[<>]' || true)"; c=$((c + n))
  for f in "$REPO"/lib/[0-9][0-9]-*.sh; do
    n="$(diff "$f" "$dst/lib/$(basename "$f")" | grep -c '^[<>]' || true)"
    c=$((c + n))
  done
  printf '%s\n' "$c"
}

# -------------------------------------------------------- permissions ----
#
# The permission model as eigenmatrix declares it (PERMISSIONS in eigenmatrix),
# one row per line: path type owner mode how.
perm_table() { em_src_cat | sed -n "/^PERMISSIONS='/,/^'/p" | sed '1d;$d'; }

# The paths a row of PERMISSIONS stands for, '*' expanded (nullglob on):
# under DATA_DIR (<root>), or for '@secrets' rows under the secrets folder
# (PERM_SECRETS, default <root>/secrets). Left in PERM_PATHS.
PERM_SECRETS=""
PERM_STORE=""   # the encrypted secrets store ('@store'; default <root>/secrets.age)
perm_paths() { # <root> <pattern>
  local s="${PERM_SECRETS:-$1/secrets}"
  # shellcheck disable=SC2206
  case "$2" in
    .) PERM_PATHS=("$1") ;;
    @store) PERM_PATHS=("${PERM_STORE:-$1/secrets.age}") ;;
    @secrets) PERM_PATHS=("$s") ;;
    @secrets/*) PERM_PATHS=("$s"/${2#@secrets/}) ;;
    *) PERM_PATHS=("$1"/$2) ;;
  esac
}

# perm_mismatches [dir]: every path of PERMISSIONS that exists under DATA_DIR
# (or the secrets folder) and differs from its row, one line each (nothing if
# all match). Owners: 'me' is the user running the suite, 'run'
# MXT_UID:MXT_GID; a 'cap' row only limits the mode.
PERM_ME=""   # who 'me' is in perm_mismatches (default: the user running the suite)
perm_mismatches() {
  local root="${1:-$DATA}" pat type who mode how p have own want ng
  ng="$(shopt -p nullglob || true)"; shopt -s nullglob
  while read -r pat type who mode how; do
    [ -n "$pat" ] || continue
    perm_paths "$root" "$pat"
    for p in "${PERM_PATHS[@]}"; do
      [ -e "$p" ] && [ ! -L "$p" ] || continue
      case "$type" in d) [ -d "$p" ] || continue ;; f) [ -f "$p" ] || continue ;; esac
      read -r have own < <(stat -c '%a %u:%g' "$p")
      if [ "$who" = me ]; then want="${PERM_ME:-$(id -u):$(id -g)}"; else want="$MXT_UID:$MXT_GID"; fi
      if [ "$how" = cap ]; then
        [ $((8#$have & ~8#$mode)) = 0 ] || echo "${p#"$root"/} has mode $have, more than $mode"
      else
        [ "$have" = "$mode" ] || echo "${p#"$root"/} has mode $have, not $mode"
        [ "$own" = "$want" ] || echo "${p#"$root"/} belongs to $own, not $want"
      fi
    done
  done < <(perm_table)
  eval "$ng"
}

# perm_open [dir]: what under DATA_DIR a group or other users may change, or
# other users may read, beyond the few files and folders PERMISSIONS opens
# on purpose (644 and 755 rows). What the services keep in their own folders
# is left out: the database, the media store's contents, bridge logs.
perm_open() {
  local root="${1:-$DATA}"
  (cd "$root" && find . \( -path ./postgres/pgdata -o -path './synapse/media_store/*' -o -path './scratch/*/*' -o -path './bridges/*/logs' \) -prune \
      -o ! -type l \( -perm /022 -o -perm -004 \) -printf '%m %p\n' \
    | grep -vE '^(644|755) \./(element/config\.json|element/custom(/[^/]+)?|wellknown/default\.conf|wellknown/html(/\.well-known(/matrix(/(server|client))?)?)?|calls/(livekit\.yaml|rtc-proxy\.conf)|mas/config\.yaml|edge/(edge\.conf|start\.sh)|secrets/proxy_tls(_ca)?\.crt)$' || true)
}

# perm_loosen [dir]: make every path of PERMISSIONS that exists 777 (folders)
# or 666 (files), as an install made under umask 0000 had them, or worse.
perm_loosen() {
  local root="${1:-$DATA}" pat type rest p ng
  ng="$(shopt -p nullglob || true)"; shopt -s nullglob
  while read -r pat type rest; do
    [ -n "$pat" ] || continue
    perm_paths "$root" "$pat"
    for p in "${PERM_PATHS[@]}"; do
      [ ! -L "$p" ] || continue
      if [ "$type" = d ] && [ -d "$p" ]; then chmod 777 "$p"; elif [ "$type" = f ] && [ -f "$p" ]; then chmod 666 "$p"; fi
    done
  done < <(perm_table)
  eval "$ng"
}

# ------------------------------------------------------- secret leak scan ----
#
# No secret may be anywhere but the secrets folder, except where
# docs/security.md says so, with the reason. The exceptions, one rule per
# line: a path under DATA_DIR (a shell pattern; <b> stands for one bridge's
# name) and what may be in it:
#   appservice-<b>   the tokens of that bridge's own registration
#   database         the database password
#   livekit_api_key  the media server's key name (not a secret: every access
#                    token a client gets names it)
# (The bridges' files are in the secrets folder since #41: no exception.)
SECRET_EXCEPTIONS='
calls/livekit.yaml                       livekit_api_key
'

# Every secret value, "<what><tab><value>" per line, from the secrets folder
# (PERM_SECRETS, default DATA_DIR/secrets): each generated secret, the secret
# part of each key, each registration's two tokens, the secret settings kept
# there (settings/), the keys each bridge made for itself (its config:
# bridge-<b>-<key>); plus <what>=<value> arguments (secrets of config.env).
# Values under 8 characters are left out.
secret_values() { # [<what>=<value>...]
  local s="${PERM_SECRETS:-$DATA/secrets}" f n v e
  for f in "$s"/settings/*; do
    [ -f "$f" ] || continue
    n="${f##*/}"; [ "$n" != db_admin_password ] || n=database
    printf '%s\t%s\n' "$n" "$(cat "$f")"
  done
  for f in "$s"/bridges/*.db_password; do
    [ -f "$f" ] || continue
    n="${f##*/}"; printf 'database-bridge-%s\t%s\n' "${n%.db_password}" "$(cat "$f")"
  done
  for f in "$s"/bridges/*/config.yaml; do
    [ -f "$f" ] || continue
    n="${f%/config.yaml}"; n="${n##*/}"
    awk -v b="$n" '$1 ~ /^(shared_secret|signing_key|server_key|pickle_key|avatar_proxy_key):$/ {
        v = $NF; gsub(/["\047]/, "", v); k = $1; sub(/:$/, "", k)
        if (length(v) >= 16 && v != "generate") printf "bridge-%s-%s\t%s\n", b, k, v }' "$f"
  done
  for f in "$s"/*; do
    [ -f "$f" ] || continue
    n="${f##*/}"
    case "$n" in
      .eigenmatrix-new.*|synapse.pgpass|livekit_keys.yaml) continue ;;   # temporary; derived from the others
      db_passwords_applied|db_names) continue ;;   # digests made with digest_key, names: no secret
      signing.key) v="$(awk '{print $3}' "$f")"; printf 'signing.key\t%s\n' "$v" ;;
      hookshot_passkey.pem) grep -v '^-----' "$f" | sed 's/^/hookshot_passkey\t/' ;;
      proxy_tls_ca.key|proxy_tls.key) grep -v '^-----' "$f" | sed "s/^/${n%.key}\t/" ;;
      *.crt) continue ;;   # the PROXY_TLS certificates: public
      mas_signing_key.pem) grep -v '^-----' "$f" | sed 's/^/mas_signing_key\t/' ;;
      postgres_password) printf 'database\t%s\n' "$(cat "$f")" ;;
      # (With an external database, DB_ADMIN_PASSWORD from config.env, which
      # the operator put there.)
      mas_db_password) [ "$(cat "$f")" != "$(cfg_get DB_ADMIN_PASSWORD)" ] || continue; printf '%s\t%s\n' "$n" "$(cat "$f")" ;;
      *) printf '%s\t%s\n' "$n" "$(cat "$f")" ;;
    esac
  done
  for f in "$s"/appservices/*.yaml; do
    [ -f "$f" ] || continue
    n="${f##*/}"; n="appservice-${n%.yaml}"
    for e in as_token hs_token; do
      printf '%s\t%s\n' "$n" "$(sed -n "s/^$e: *//p" "$f" | head -1 | tr -d "\"'")"
    done
  done
  for e in "$@"; do printf '%s\t%s\n' "${e%%=*}" "${e#*=}"; done
}

# May <what> be in <path under DATA_DIR>? (SECRET_EXCEPTIONS)
secret_allowed() { # <path> <what>
  local pat whats b="" w
  case "$1" in bridges/*/*) b="${1#bridges/}"; b="${b%%/*}" ;; esac
  while read -r pat whats; do
    [ -n "$pat" ] || continue
    case "$pat" in *'<b>'*) [ -n "$b" ] || continue; pat="${pat//<b>/$b}"; whats="${whats//<b>/$b}" ;; esac
    # shellcheck disable=SC2053
    [[ $1 == $pat ]] || continue
    for w in $whats; do [ "$w" = "$2" ] && return 0; done
  done <<<"$SECRET_EXCEPTIONS"
  return 1
}

# secret_scan [<what>=<value>...]: every place outside the secrets folder that
# shows a secret and is not an exception, one line each, naming the place and
# what it holds (never the value): the files under DATA_DIR (the database and
# the media store left out), 'docker inspect' of each container of the stack
# (all of it: environment, command, labels, mounts), their logs, and the
# command lines of every process on this machine.
secret_scan() {
  local what v f rel c svc w="$MXT_SCRATCH/.secret-scan"
  rm -rf -- "$w"; mkdir -p "$w/inspect" "$w/logs"
  # What docker shows of each container, and the process list, once.
  for c in $(stack_containers); do
    svc="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.service"}}' "$c")"
    docker inspect "$c" > "$w/inspect/$svc"
    docker logs "$c" > "$w/logs/$svc" 2>&1 || true
  done
  ps -eww -o args= > "$w/processes"
  # Each value reaches grep in a file (the suite's files are private), never
  # on a command line. One pass over every file for all values at once
  # (DATA_DIR may be on a slow file system); then, for each value, only the
  # files that hold any (in the same order).
  secret_values "$@" | awk -F '\t' 'length($2) >= 8' > "$w/pairs"
  cut -f2- "$w/pairs" > "$w/all"
  { find "$DATA" \( -path "${PERM_SECRETS:-$DATA/secrets}" -o -path "$DATA/postgres" -o -path "$DATA/synapse/media_store" \) -prune \
      -o -type f -print0 2>/dev/null; printf '%s\0' "$w"/inspect/* "$w"/logs/* "$w/processes"; } \
    | xargs -0 -r grep -lF -f "$w/all" 2>/dev/null | tr '\n' '\0' > "$w/hits" || true
  while IFS=$'\t' read -r what v; do
    printf '%s\n' "$v" > "$w/value"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      case "$f" in
        "$w"/inspect/*) echo "docker inspect of ${f##*/} shows $what" ;;
        "$w"/logs/*) echo "the log of ${f##*/} shows $what" ;;
        "$w/processes") echo "a command line on this machine shows $what" ;;
        *) rel="${f#"$DATA"/}"; secret_allowed "$rel" "$what" || echo "file $rel holds $what" ;;
      esac
    done < <(xargs -0 -r grep -lF -f "$w/value" < "$w/hits" 2>/dev/null)
  done < "$w/pairs"
  rm -rf -- "$w"
  vol_leaks
}

# secret_scan looks once, afterwards: it cannot see a command or a container
# that lived for a moment while eigenmatrix ran. secret_watch_start <file
# holding a value> samples, again and again until secret_watch_stop, the
# command lines and the environments (/proc/<pid>/environ: the suite runs
# as root) of every process on this machine, every container's
# command ('docker ps -a --no-trunc') and all of 'docker inspect' of each
# container eigenmatrix starts for a moment for the current stack (its label
# eigenmatrix.oneoff=<project>, see 'oneoff' in eigenmatrix). The value
# reaches grep in a file, never on a command line. secret_watch_stop sets
# SECRET_WATCH_HITS to each place that showed it (once each, a line each)
# and SECRET_WATCH_SEEN to the number of samples that found such a
# container (0: the watch saw none, so it proves nothing).
SECRET_WATCH_DIR=""; SECRET_WATCH_PIDS=""; SECRET_WATCH_SEEN=0; SECRET_WATCH_HITS=""
secret_watch_start() { # <file holding the value>
  local d="$MXT_SCRATCH/.secret-watch"
  rm -rf -- "$d"; mkdir -p "$d"; cp "$1" "$d/value"; : > "$d/hits"; : > "$d/seen"
  SECRET_WATCH_DIR="$d"
  ( while [ ! -e "$d/stop" ]; do
      if ps -eww -o args= | grep -qF -f "$d/value"; then echo "a command line on this machine ('ps')" >> "$d/hits"; fi
      if grep -qsF -f "$d/value" /proc/[0-9]*/environ; then echo "the environment of a process on this machine (/proc/<pid>/environ)" >> "$d/hits"; fi
      sleep 0.02
    done ) &
  SECRET_WATCH_PIDS="$!"
  ( while [ ! -e "$d/stop" ]; do
      if docker ps -a --no-trunc --format '{{.Command}}' 2>/dev/null | grep -qF -f "$d/value"; then
        echo "a container's command ('docker ps -a --no-trunc')" >> "$d/hits"
      fi
      ids="$(docker ps -aq --filter "label=eigenmatrix.oneoff=$PROJECT" 2>/dev/null)"
      if [ -n "$ids" ]; then
        echo x >> "$d/seen"
        # shellcheck disable=SC2086
        if docker inspect $ids 2>/dev/null | grep -qF -f "$d/value"; then
          echo "'docker inspect' of a container eigenmatrix started for a moment" >> "$d/hits"
        fi
      fi
    done ) &
  SECRET_WATCH_PIDS="$SECRET_WATCH_PIDS $!"
}
secret_watch_stop() {
  local p d="$SECRET_WATCH_DIR"
  [ -n "$d" ] || return 0
  touch "$d/stop"
  for p in $SECRET_WATCH_PIDS; do wait "$p" 2>/dev/null || true; done
  SECRET_WATCH_SEEN="$(grep -c . "$d/seen" || true)"
  SECRET_WATCH_HITS="$(sort -u "$d/hits")"
  rm -rf -- "$d"; SECRET_WATCH_DIR=""; SECRET_WATCH_PIDS=""
}

# Docker makes an anonymous volume, on disk under its own data folder, for a
# folder an image declares as a VOLUME that a container does not mount
# otherwise; '--rm' removes it only when the container ends normally. No
# container of a stack, and none eigenmatrix starts for a moment (its label
# eigenmatrix.oneoff=<project>, see 'oneoff' in eigenmatrix), may get one, with
# readable or with encrypted secrets: secret_scan and persistent_scan report
# every volume mounted into one since the group's first eigenmatrix run. They
# are found in Docker's events, which a 'docker events' of the group's own
# records from then on (vol_watch_start, from ctl; stopped by its process ID
# at the end of the group). A volume is only looked at to say whether it is
# still there, and only one mounted into a container of the current stack.
VOL_WATCH_PID=""; VOL_WATCH_LOG=""; VOL_WATCH_FROM=0; VOL_WATCH_SHELL=""
# From now on only (after a scenario made one on purpose, to see it found).
vol_watch_mark() { sleep 1; VOL_WATCH_FROM="$(wc -l < "$VOL_WATCH_LOG" 2>/dev/null || echo 0)"; }
vol_watch_start() {
  # (Only the group's own shell starts it, the first to get here: a
  # scenario's subshell would leave it behind.)
  [ -n "$VOL_WATCH_SHELL" ] || VOL_WATCH_SHELL="$BASHPID"
  [ "$BASHPID" = "$VOL_WATCH_SHELL" ] || return 0
  if [ -n "$VOL_WATCH_PID" ] && kill -0 "$VOL_WATCH_PID" 2>/dev/null; then return 0; fi
  VOL_WATCH_LOG="$MXT_SCRATCH/.docker-events"
  # (With no descriptor of the group's but its own file: one it kept open,
  # such as the pipe to the scenario's log, would never reach its end.)
  # It ends with the group's shell, however that ends (a group killed
  # outright cannot stop it), and its process ID is kept beside its log, so
  # that removing the scratch folder stops one left behind all the same
  # (vol_watch_reap).
  local owner="$BASHPID"
  ( for fd in /proc/"$BASHPID"/fd/*; do
      fd="${fd##*/}"; [ "$fd" -gt 2 ] 2>/dev/null && eval "exec $fd>&-" 2>/dev/null || true
    done
    # (Nor the group's output: a pipe to a tee that waits for its end.)
    exec </dev/null >/dev/null 2>&1
    docker events --filter type=container --filter type=volume --format '{{json .}}' </dev/null >> "$VOL_WATCH_LOG" 2>/dev/null &
    w=$!
    echo "$w" > "$VOL_WATCH_LOG.pid"
    trap 'kill "$w" 2>/dev/null; rm -f "$VOL_WATCH_LOG.pid"; exit 0' TERM INT HUP
    while kill -0 "$owner" 2>/dev/null && kill -0 "$w" 2>/dev/null; do sleep 2 & wait $!; done
    kill "$w" 2>/dev/null; rm -f "$VOL_WATCH_LOG.pid" ) &
  VOL_WATCH_PID=$!
  # Not one of the scenario's jobs: a 'wait' of its own does not wait for it
  # (stopped by vol_watch_stop, also when the group is stopped).
  disown "$VOL_WATCH_PID" 2>/dev/null || true
  sleep 1   # subscribed before the command it is to watch
}
vol_watch_stop() {
  [ -z "$VOL_WATCH_PID" ] || kill "$VOL_WATCH_PID" 2>/dev/null || true
  VOL_WATCH_PID=""
}
# Stop a group's 'docker events' that outlived it (its process ID beside its
# log in <folder> or a group folder in it), and only that program.
vol_watch_reap() { # <folder>
  local f p
  for f in "$1"/.docker-events.pid "$1"/*/.docker-events.pid; do
    [ -f "$f" ] || continue
    p="$(cat "$f" 2>/dev/null || true)"
    if [ -n "$p" ] && tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q '^docker events '; then
      kill "$p" 2>/dev/null || true
      for _ in 1 2 3 4 5; do kill -0 "$p" 2>/dev/null || break; sleep 1; done
    fi
    rm -f "$f"
  done
}
# One line per volume mounted into a container of the current stack (its
# compose project) or into one eigenmatrix started for it, naming the volume,
# where it was mounted, the image, and whether it is still there.
vol_leaks() {
  [ -n "$VOL_WATCH_LOG" ] && [ -s "$VOL_WATCH_LOG" ] || return 0
  sleep 1   # (the events of the last command written out)
  local mine c v d img state
  mine="$(jq -r --arg p "$PROJECT" 'select(.Type == "container" and .Action == "create")
      | select(.Actor.Attributes["com.docker.compose.project"] == $p or .Actor.Attributes["eigenmatrix.oneoff"] == $p)
      | .Actor.ID + " " + (.Actor.Attributes.image // "?")' "$VOL_WATCH_LOG" 2>/dev/null || true)"
  [ -n "$mine" ] || return 0
  tail -n "+$((VOL_WATCH_FROM + 1))" "$VOL_WATCH_LOG" | jq -r 'select(.Type == "volume" and .Action == "mount")
      | (.Actor.Attributes.container // "") + " " + .Actor.ID + " " + (.Actor.Attributes.destination // "?")' 2>/dev/null \
    | while read -r c v d; do
        img="$(awk -v c="$c" '$1 == c { print $2; exit }' <<<"$mine")"
        [ -n "$img" ] || continue
        state="removed since"; if docker volume inspect "$v" >/dev/null 2>&1; then state="still there"; fi
        echo "a Docker volume ($v, $state) was mounted at $d into a container of $img"
      done
}

# The same for secrets kept encrypted, on disk: every secret value in every
# file of the stack on persistent storage (all of DATA_DIR, the database and
# the media store included, and the servers a restore set aside next to it;
# BACKUP_DIR; the settings files), one line per file and value that is not an
# exception (SECRET_EXCEPTIONS, and PERSIST_EXCEPTIONS for what the scan of
# the files leaves out: the database holds the access token of every device,
# eigenmatrix's own among them; docs/security.md). Values from the folder in
# memory (PERM_SECRETS).
PERSIST_EXCEPTIONS='
postgres/*                               eigenmatrix_admin_token
'
persistent_scan() { # [<what>=<value>...]
  local what v f rel w="$MXT_SCRATCH/.persist-scan" places=("$DATA" "$SDIR/backups" "$CFG") d
  [ ! -f "$INT" ] || places+=("$INT")
  for d in "$DATA".before-restore-*; do [ ! -d "$d" ] || places+=("$d"); done
  rm -rf -- "$w"; mkdir -p "$w"
  secret_values "$@" | awk -F '\t' 'length($2) >= 8' > "$w/pairs"
  cut -f2- "$w/pairs" > "$w/all"
  # One pass over every file for all values at once (the database has many
  # files, and the share's file system is slow); then, for the few files
  # that hold any, which values.
  find "${places[@]}" -type f -print0 2>/dev/null | xargs -0 -r grep -lF -f "$w/all" 2>/dev/null > "$w/files" || true
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    rel="${f#"$DATA"/}"
    case "$f" in "$DATA".before-restore-*/*) rel="${f#"$DATA".before-restore-*/}" ;; esac
    while IFS=$'\t' read -r what v; do
      printf '%s\n' "$v" > "$w/value"
      grep -qF -f "$w/value" "$f" 2>/dev/null || continue
      SECRET_EXCEPTIONS="$SECRET_EXCEPTIONS$PERSIST_EXCEPTIONS" secret_allowed "$rel" "$what" || echo "file $f holds $what"
    done < "$w/pairs"
  done < "$w/files"
  rm -rf -- "$w"
  vol_leaks
}

# The folder in memory eigenmatrix opens encrypted secrets into: of the
# current stack (named after its compose project and the id in its
# DATA_DIR/store-id, once there is one), and whether it is mounted
# (eigenmatrix's tmpfs). Every such folder of a project (runtimes_of): the
# ones of each id.
# The marker 'eigenmatrix boot' leaves (marker_of) is the project's.
runtime_of() { # [project]
  local id=""
  [ -z "${DATA:-}" ] || [ ! -f "$DATA/store-id" ] || id="$(tr -cd 'a-z0-9' < "$DATA/store-id")"
  echo "/run/eigenmatrix/${1:-$PROJECT}${id:+-$id}"
}
runtimes_of() { # [project]
  local p="${1:-$PROJECT}" d
  for d in "/run/eigenmatrix/$p"-*; do
    [ -e "$d" ] || continue
    [[ ${d##*/} =~ ^$p-[a-z0-9]{12}$ ]] && echo "$d"
  done
  return 0
}
marker_of() { echo "$(runtime_of "$@").locked"; } # [project]
runtime_mounted_at() { [ "$(findmnt -rn -o FSTYPE,SOURCE --mountpoint "$1" 2>/dev/null | tail -1)" = "tmpfs eigenmatrix-secrets" ]; }
# Unmount it (only eigenmatrix's tmpfs, only at that path) and remove the folder,
# and the marker 'eigenmatrix boot' leaves beside it (<path>.locked: this
# project's only) while the secrets wait for a person, as a reboot would.
# /run/eigenmatrix itself is left: a eigenmatrix of another group may be making
# its folder there at this moment (mkdir -p, then mkdir); the run removes it,
# if empty, once every group is done (remove_runtime_parent).
remove_runtime() { # <path>
  local i
  for i in 1 2 3; do runtime_mounted_at "$1" || break; umount "$1" 2>/dev/null || break; done
  rmdir "$1" 2>/dev/null || true
  rm -f "$1.locked"
}
remove_runtime_parent() { rmdir "$(dirname "$(runtime_of x)")" 2>/dev/null || true; }   # /run/eigenmatrix, if nothing else is in it

container_states() {
  local ids; ids="$(stack_containers)"
  [ -n "$ids" ] || return 0
  # shellcheck disable=SC2086
  docker inspect --format '{{index .Config.Labels "com.docker.compose.service"}} {{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}-{{end}}' $ids | sort
}

# What each service may do: the table in docs/security.md ("What each
# container may do"), written out again here so that a change to eigenmatrix's
# own table (SERVICE_BOUNDS) has to be made in both. Columns: the service
# (bridge: every bridge-<name>); the user it runs as (run: RUN_UID:RUN_GID;
# image: the image's own, which is not root; root: root until it drops to
# RUN_UID itself); the capabilities it keeps; the paths it has in memory
# (tmpfs), each with its size and whose it is (run: RUN_UID's, 700; any:
# 1777). Every one of them: no-new-privileges, every other capability
# dropped, its own file system read-only, and Docker's json-file log with
# LOG_MAX_SIZE and LOG_MAX_FILES.
# The homeserver and the bridges have their /tmp on disk instead: their
# scratch folder, DATA_DIR/scratch/<service>.
MXT_BOUNDS='
postgres    run    -                                /tmp=16m:run,/var/run/postgresql=1m:run
synapse     run    -                                -
tuwunel     run    -                                -
continuwuity run   -                                -
element     image  -                                /etc/nginx/conf.d=1m:any,/tmp=16m:any
hydrogen    run    -                                /tmp=16m:run
cinny       run    -                                /run=1m:run,/var/cache/nginx=16m:run
sable       run    -                                /config=1m:run,/data=1m:run
schildichat run    -                                /run=1m:run,/var/cache/nginx=16m:run
fluffychat  run    -                                -
commet      run    -                                /run=1m:run,/var/cache/nginx=16m:run
wizardchat  run    -                                /run=1m:run,/var/cache/nginx=16m:run
wellknown   run    -                                /run=1m:run,/var/cache/nginx=16m:run
edge        run    -                                /run=1m:run,/tmp=1m:run,/var/cache/nginx=64m:run
traefik     run    -                                /tmp=16m:run
rtc-proxy   run    -                                /run=1m:run,/var/cache/nginx=16m:run
coturn      run    NET_BIND_SERVICE                 /var/lib/coturn=1m:run,/var/tmp=4m:run
livekit     run    -                                -
lk-jwt      run    -                                -
hookshot    run    -                                -
mas         run    -                                -
bridge      run    -                                -
bridge-irc  run    -                                -
bridge-steam run   -                                /app/logs=1m:run
bridge-email run   -                                -
draupnir    run    -                                -
sygnal      run    -                                -
ntfy        run    -                                -
maubot      run    -                                -
baibot      run    -                                -
fetchery-bot run   -                                /tmp=64m:run
music-bot   run    -                                /tmp=64m:run
valkey      run    -                                /data=1m:run,/tmp=64m:run
synapse-worker run -                                -
'
# check_bounds [<max-size> <max-file>]: every container of the stack runs as
# MXT_BOUNDS says, with those log limits (by default eigenmatrix's: 10M, 5).
check_bounds() {
  local size="${1:-10M}" files="${2:-5}" ids id svc row user caps tmpfs want got bad=""
  ids="$(stack_containers)"
  [ -n "$ids" ] || { fail "every container runs with only what it needs" "no container"; return 0; }
  for id in $ids; do
    svc="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$id")"
    row="$(awk -v s="$svc" '$1 == s { print $2, $3, $4 }' <<<"$MXT_BOUNDS")"
    if [ -z "$row" ]; then
      case "$svc" in
        bridge-*) row="$(awk -v s="bridge" '$1 == s { print $2, $3, $4 }' <<<"$MXT_BOUNDS")" ;;
        synapse-worker-*|synapse-client-*|synapse-federation-reader-*|synapse-federation-sender|synapse-federation-sender-*|synapse-event-persister-*|synapse-media-worker|synapse-appservice-worker|synapse-background-worker)
          row="$(awk -v s="synapse-worker" '$1 == s { print $2, $3, $4 }' <<<"$MXT_BOUNDS")" ;;
      esac
    fi
    if [ -z "$row" ]; then bad="$bad
$svc: not in MXT_BOUNDS"; continue; fi
    read -r user caps tmpfs <<<"$row"
    case "$user" in
      run) user="$MXT_UID:$MXT_GID" ;;
      root) user="" ;;
      image) user="$(docker image inspect -f '{{.Config.User}}' "$(docker inspect -f '{{.Config.Image}}' "$id")")"
        case "$user" in ''|0|0:*|root|root:*) user="(the image's user, not root: found '$user')" ;; esac ;;
    esac
    if [ "$svc" = valkey ]; then
      local _vk_data
      _vk_data="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Type}} {{.Source}} {{.RW}}{{end}}{{end}}' "$id")"
      if [ "$_vk_data" = "bind $DATA/valkey true" ]; then
        tmpfs="/tmp=64m:run"
      fi
    fi
    want="user=$user nnp=no-new-privileges:true drop=ALL add=$caps ro=true tmpfs=$tmpfs log=json-file size=$size files=$files"
    got="$(docker inspect -f '{{.Config.User}}|{{join .HostConfig.SecurityOpt ","}}|{{join .HostConfig.CapDrop ","}}|{{join .HostConfig.CapAdd ","}}|{{.HostConfig.ReadonlyRootfs}}|{{range $k, $v := .HostConfig.Tmpfs}}{{$k}}={{$v}};{{end}}|{{.HostConfig.LogConfig.Type}}|{{index .HostConfig.LogConfig.Config "max-size"}}|{{index .HostConfig.LogConfig.Config "max-file"}}' "$id" 2>/dev/null)"
    got="$(awk -F'|' -v uid="$MXT_UID" '
      function sorted(s,  a, n, i, j, t, r) {
        gsub(/CAP_/, "", s); n = split(s, a, ",")
        for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (a[j] < a[i]) { t = a[i]; a[i] = a[j]; a[j] = t }
        r = ""; for (i = 1; i <= n; i++) if (a[i] != "") r = r (r == "" ? "" : ",") a[i]
        return r == "" ? "-" : r
      }
      # Each tmpfs as path=size:whose (run: mode 0700, owned by RUN_UID; any: 1777).
      function tmpfs(s,  a, n, i, p, o, sz, m, u, k, w, r) {
        n = split(s, a, ";"); r = ""
        for (i = 1; i <= n; i++) {
          if (a[i] == "") continue
          p = substr(a[i], 1, index(a[i], "=") - 1); o = substr(a[i], index(a[i], "=") + 1)
          sz = ""; m = ""; u = ""
          k = split(o, w, ",")
          for (j = 1; j <= k; j++) { if (w[j] ~ /^size=/) sz = substr(w[j], 6); if (w[j] ~ /^mode=/) m = substr(w[j], 6); if (w[j] ~ /^uid=/) u = substr(w[j], 5) }
          if (m == "0700" && u == uid) who = "run"; else if (m == "1777" && u == "") who = "any"; else who = "mode" m "uid" u
          r = r (r == "" ? "" : ",") p "=" sz ":" who
        }
        return sorted(r)
      }
      { printf "user=%s nnp=%s drop=%s add=%s ro=%s tmpfs=%s log=%s size=%s files=%s", $1, $2, sorted($3), sorted($4), $5, tmpfs($6), $7, $8, $9 }' <<<"$got")"
    [ "$got" = "$want" ] || bad="$bad
$svc: expected $want
$svc: found    $got"
    case "$svc" in synapse|synapse-worker-*|synapse-client-*|synapse-federation-reader-*|synapse-federation-sender|synapse-federation-sender-*|synapse-event-persister-*|synapse-media-worker|synapse-appservice-worker|synapse-background-worker|bridge-*)
      got="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/tmp"}}{{.Type}} {{.Source}} {{.RW}}{{end}}{{end}}' "$id")"
      [ "$got" = "bind $DATA/scratch/$svc true" ] || bad="$bad
$svc: /tmp is not its scratch folder on disk (bind $DATA/scratch/$svc true): $got"
    esac
  done
  if [ -z "$bad" ]; then pass "every container runs with only what it needs (docker inspect: user, no-new-privileges, capabilities, read-only, tmpfs, log limits $size x $files)"
  else fail "every container runs with only what it needs (docker inspect)" "${bad#?}"; fi
}


# The containers eigenmatrix starts for a moment (oneoff), looked at while
# they run: oneoff_watch_start follows Docker's events for the ones of the
# current stack (label eigenmatrix.oneoff=<project>) and inspects each as
# soon as it is created, oneoff_watch_stop ends that, and check_oneoff_bounds
# says whether every one ran with no new privileges, every capability
# dropped and its own file system read-only, keeping at most one of the
# named sets of ONEOFF_CAPS (docs/security.md, "The containers eigenmatrix
# starts"): a bridge's helpers CHOWN, DAC_OVERRIDE and FOWNER
# (bridge-files), the check of custom/synapse.yaml as root and the build
# of a bridge's config from its folder DAC_READ_SEARCH (read-as-root). One it saw
# created but could not inspect (gone by then) fails it: it is not known to
# have been checked.
ONEOFF_WATCH_PID=""; ONEOFF_WATCH_LOG=""
oneoff_watch_start() {
  ONEOFF_WATCH_LOG="$SDIR/.oneoff-watch"; : > "$ONEOFF_WATCH_LOG"
  ( exec </dev/null >/dev/null 2>&1
    docker events --filter type=container --filter event=create --filter "label=eigenmatrix.oneoff=$PROJECT" --format '{{.Actor.ID}}' \
      | while read -r c; do
          docker inspect -f '{{.Config.Image}}|{{.Config.User}}|{{index .Config.Labels "eigenmatrix.task"}}|{{join .HostConfig.SecurityOpt ","}}|{{join .HostConfig.CapDrop ","}}|{{join .HostConfig.CapAdd ","}}|{{.HostConfig.ReadonlyRootfs}}' "$c" >> "$ONEOFF_WATCH_LOG" 2>/dev/null \
            || echo "gone|$c" >> "$ONEOFF_WATCH_LOG"
        done ) &
  ONEOFF_WATCH_PID=$!
  disown "$ONEOFF_WATCH_PID" 2>/dev/null || true
  sleep 1   # subscribed before the command it is to watch
}
oneoff_watch_stop() {
  [ -n "$ONEOFF_WATCH_PID" ] || return 0
  sleep 1
  pkill -P "$ONEOFF_WATCH_PID" 2>/dev/null || true
  kill "$ONEOFF_WATCH_PID" 2>/dev/null || true
  ONEOFF_WATCH_PID=""
}
check_oneoff_bounds() { # <description> [<a set that must have been seen>...]
  local desc="$1" bad set
  shift
  bad="$(awk -F'|' '
    $1 == "gone" { print "a container eigenmatrix started for a moment (" $2 ") was gone before it could be looked at"; next }
    { add = $6; gsub(/CAP_/, "", add); n = split(add, a, ","); s = ""
      for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (a[j] < a[i]) { t = a[i]; a[i] = a[j]; a[j] = t }
      for (i = 1; i <= n; i++) s = s (s == "" ? "" : ",") a[i]
      ok = ($4 == "no-new-privileges:true" && $5 == "ALL" && $7 == "true")
      if (s == "CHOWN,DAC_OVERRIDE,FOWNER") ok = ok && $1 ~ /mautrix/
      else if (s == "DAC_READ_SEARCH") ok = ok && (($3 == "custom-synapse" && ($2 == "0:0" || $2 == "")) || $1 ~ /mautrix/)
      else if (s != "") ok = 0
      if (!ok) print $0 }' "$ONEOFF_WATCH_LOG")"
  if [ ! -s "$ONEOFF_WATCH_LOG" ] || [ "$(grep -vc '^gone|' "$ONEOFF_WATCH_LOG")" = 0 ]; then
    fail "$desc" "no container of eigenmatrix's own was seen while it ran"; return 0
  fi
  for set in "$@"; do
    case "$set" in
      bridge-files) grep -qE '\|((CAP_)?(CHOWN|DAC_OVERRIDE|FOWNER),?){3}\|' "$ONEOFF_WATCH_LOG" || bad="$bad
no container with the set bridge-files was seen" ;;
      read-as-root) grep -q 'DAC_READ_SEARCH|' "$ONEOFF_WATCH_LOG" || bad="$bad
no container with the set read-as-root was seen" ;;
    esac
  done
  if [ -z "$bad" ]; then pass "$desc ($(grep -vc '^gone|' "$ONEOFF_WATCH_LOG") looked at while they ran)"
  else fail "$desc" "${bad#$'\n'}"; fi
}


# What the services write into their scratch folders (DATA_DIR/scratch, their
# /tmp on disk), watched with inotifywait while a command runs: each file
# written there, and whether it held a bridge's config (its tokens), looked
# at the moment it was closed. scratch_watch_files lists them, one per line:
# '<path below scratch/> <tokens|->'.
SCRATCH_WATCH_PID=""; SCRATCH_WATCH_LOG=""
scratch_watch_start() {
  SCRATCH_WATCH_LOG="$SDIR/.scratch-watch"; : > "$SCRATCH_WATCH_LOG"
  command -v inotifywait >/dev/null 2>&1 || return 1
  ( exec </dev/null >/dev/null 2>&1
    inotifywait -m -r -q -e close_write,moved_to --format '%w%f' "$DATA/scratch" \
      | while IFS= read -r f; do
          t=-; ! grep -qsE '^ *(as_token|hs_token):' "$f" || t=tokens
          echo "${f#"$DATA/scratch/"} $t" >> "$SCRATCH_WATCH_LOG"
        done ) &
  SCRATCH_WATCH_PID=$!
  disown "$SCRATCH_WATCH_PID" 2>/dev/null || true
  sleep 1   # (its watches set before the command it is to watch)
}
scratch_watch_stop() {
  [ -n "$SCRATCH_WATCH_PID" ] || return 0
  sleep 1
  pkill -P "$SCRATCH_WATCH_PID" 2>/dev/null || true
  kill "$SCRATCH_WATCH_PID" 2>/dev/null || true
  SCRATCH_WATCH_PID=""
}
scratch_watch_files() { sort -u "$SCRATCH_WATCH_LOG" 2>/dev/null || true; }

# ------------------------------------------------------------------ http ----

http_code() { curl -s -m 10 -o /dev/null -w '%{http_code}' "$@" 2>/dev/null || true; }
http_body() { curl -s -m 10 "$@" 2>/dev/null || true; }
# Synapse's admin API, which edge keeps from the public: from inside the
# homeserver's container, as eigenmatrix calls it, with <token> (passed on
# standard input, not on a command line).
syn_admin_body() { printf 'Authorization: Bearer %s\n' "$1" | compose_p exec -T synapse curl -s -m 10 -H @- "http://localhost:8008$2" 2>/dev/null || true; } # <token> <path>
syn_admin_code() { printf 'Authorization: Bearer %s\n' "$1" | compose_p exec -T synapse curl -s -m 10 -o /dev/null -w '%{http_code}' -H @- "http://localhost:8008$2" 2>/dev/null || true; } # <token> <path>

# Retry a command until it succeeds, for up to <seconds>.
retry() {
  local secs="$1" i; shift
  for ((i = 0; i < secs; i += 2)); do "$@" >/dev/null 2>&1 && return 0; sleep 2; done
  "$@" >/dev/null 2>&1
}

code_is() { [ "$(http_code "${@:2}")" = "$1" ]; }

# --------------------------------------------------------------- bridges ----

# A bridge's folder in the secrets folder (PERM_SECRETS, default
# DATA_DIR/secrets): its config.yaml and registration.
bridge_folder() { echo "${PERM_SECRETS:-$DATA/secrets}/bridges/$1"; }
# bridge_cfg_value <bridge> <yq path>: a value of its config, read with the yq
# in the image it runs.
bridge_cfg_value() {
  docker run --rm --network none --entrypoint yq -v "$(bridge_folder "$1"):/data:ro" "$(cfg_get "$(bridge_key "$1")_IMAGE")" e "$2" /data/config.yaml
}

# reg_value <bridge> <key>: a top-level value from the bridge's registration.
reg_value() {
  local f
  f="$(bridge_folder "$1")/registration.yaml"; [ -f "$f" ] || f="$f.disabled"
  sed -n "s/^$2: *//p" "$f" | head -1 | tr -d "\"'"
}

# whoami with the bridge's appservice token: the user ID if the homeserver
# knows the registration, nothing otherwise.
as_whoami() {
  http_body -H "Authorization: Bearer $(reg_value "$1" as_token)" "$HS/_matrix/client/v3/account/whoami" | jq -r '.user_id // empty'
}

# Ask the homeserver to ping the bridge: proves both directions work.
as_ping() {
  local id tok
  id="$(reg_value "$1" id)"; tok="$(reg_value "$1" as_token)"
  [ "$(http_code -X POST -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' \
        -d '{}' "$HS/_matrix/client/v1/appservice/$id/ping")" = 200 ]
}

# The appservice's own user (sender_localpart in the registration).
as_sender_id() { echo "@$(reg_value "$1" sender_localpart):$MXT_DOMAIN"; }

# The bridge's bot, as named in its config (read with the yq in its image).
bot_id() {
  local img
  img="$(docker inspect --format '{{.Config.Image}}' "$(compose_p ps -aq "bridge-$1" 2>/dev/null | head -1)" 2>/dev/null || true)"
  [ -n "$img" ] || img="$(mxt_bridge_image "$1")"
  echo "@$(docker run --rm --entrypoint yq -v "$(bridge_folder "$1"):/data:ro" "$img" e '.appservice.bot.username' /data/config.yaml):$MXT_DOMAIN"
}

# The homeserver has an account for the bridge's bot.
bot_known() { code_is 200 "$HS/_matrix/client/v3/profile/$2"; }

# Assertions shared by the scenarios that add a bridge.
check_bridge_running() {
  local name="$1" bot; bot="$(bot_id "$name")"
  check "bridge-$name: registration handed to the homeserver" \
    cmp -s "$(bridge_folder "$name")/registration.yaml" "${PERM_SECRETS:-$DATA/secrets}/appservices/$name.yaml"
  check_has "bridge-$name: listed in homeserver.yaml" "/run/secrets/appservice-$name" "$(cat "$DATA/synapse/homeserver.yaml")"
  check_eq "bridge-$name: homeserver accepts its appservice token" "$(as_sender_id "$name")" "$(as_whoami "$name")"
  check "bridge-$name: homeserver reaches the bridge (appservice ping)" retry 60 as_ping "$name"
  check "bridge-$name: bot account $bot known to the homeserver" retry 60 bot_known "$name" "$bot"
}

# --------------------------------------------------------------- accounts ----

# make_user <name> <password> [--admin], through 'eigenmatrix user add'.
make_user() {
  local n="$1" pw="$2"; shift 2
  printf '%s\n%s\n' "$pw" "$pw" | ctl user add "$n" "$@"
}

# A made-up client address per request. Synapse allows 5 logins (and a few
# sign-ups) per address before it slows them to about one in five minutes;
# it reads the address from X-Forwarded-For, as behind a reverse proxy. Each
# account still has a limit of its own (5 logins), which the scenarios keep to.
fwd() { echo "X-Forwarded-For: 10.$((RANDOM % 250)).$((RANDOM % 250)).$((RANDOM % 250 + 1))"; }

# login_raw <name> <password>: the homeserver's answer to a password login.
login_raw() {
  jq -cn --arg u "$1" --arg p "$2" '{type: "m.login.password", identifier: {type: "m.id.user", user: $u}, password: $p}' \
    | curl -s -m 10 -X POST -H 'Content-Type: application/json' -H "$(fwd)" --data @- "$HS/_matrix/client/v3/login" 2>/dev/null || true
}

# login <name> <password>: prints the access token, or nothing.
login() { login_raw "$1" "$2" | jq -r '.access_token // empty'; }

# login_error <name> <password>: the error code of a refused login, or "ok".
login_error() { login_raw "$1" "$2" | jq -r 'if .access_token then "ok" else (.errcode // "none") end'; }

# register_with_code <name> <password> <invite code>: sign up over the client
# API the way an app does (a registration token, then the dummy stage).
# Prints the new user ID, or the error code that stopped it.
register_with_code() {
  local s r ip; ip="$(fwd)"
  s="$(curl -s -m 10 -X POST -H 'Content-Type: application/json' -H "$ip" -d '{}' "$HS/_matrix/client/v3/register" | jq -r '.session // empty')"
  r="$(jq -cn --arg u "$1" --arg p "$2" --arg t "$3" --arg s "$s" \
        '{username: $u, password: $p, auth: {type: "m.login.registration_token", token: $t, session: $s}}' \
      | curl -s -m 10 -X POST -H 'Content-Type: application/json' -H "$ip" --data @- "$HS/_matrix/client/v3/register")"
  if [ -n "$(jq -r '.errcode // empty' <<<"$r")" ]; then jq -r .errcode <<<"$r"; return 0; fi
  jq -cn --arg u "$1" --arg p "$2" --arg s "$s" '{username: $u, password: $p, auth: {type: "m.login.dummy", session: $s}}' \
    | curl -s -m 10 -X POST -H 'Content-Type: application/json' -H "$ip" --data @- "$HS/_matrix/client/v3/register" \
    | jq -r '.user_id // .errcode // "incomplete"'
}

# ---------------------------------------------------------------- safety ----

port_in_use() { # <host> <port>
  # A listener, as ss sees it. Connecting to find out is the fallback only: a
  # port in the ephemeral range can connect to itself (the kernel may pick the
  # same port as the source), and the closed connection then holds the port
  # for a minute, so that Docker cannot publish it.
  if command -v ss >/dev/null 2>&1; then
    [ -z "$(ss -Hltn "sport = :$2" 2>/dev/null)" ] || return 0
  else
    (exec 3<>"/dev/tcp/$1/$2") 2>/dev/null && return 0
  fi
  docker ps --format '{{.Ports}}' | tr ',' '\n' | grep -Eq "[:.]$2->" && return 0
  return 1
}

# Remove a scratch folder, but only one this suite created. Files in it may
# belong to RUN_UID; if this user cannot delete them, a short-lived container
# (from an image already on the machine) does it.
remove_scratch() {
  local d="$1" img
  [ -e "$d" ] || return 0
  [ -f "$d/.eigenmatrix-test" ] || { echo "refusing to remove $d: not created by the test suite" >&2; return 1; }
  vol_watch_reap "$d"
  rm -rf -- "$d" 2>/dev/null && return 0
  img="$(docker image ls -q "$MXT_EXTPG_IMAGE" | head -1)"
  [ -n "$img" ] || img="$(docker image ls -q nginx | head -1)"
  if [ -n "$img" ]; then
    docker run --rm --user 0 --entrypoint sh -v "$d:/x" "$img" -c 'rm -rf /x/* /x/.[!.]* /x/..?*' >/dev/null 2>&1 || true
  fi
  rm -rf -- "$d" 2>/dev/null || { echo "could not remove $d" >&2; return 1; }
}

# Take down one stack: its compose project, anything left with its project
# label, and its scratch folder (in MXT_SCRATCH, its group's folder during a
# run). Touches nothing else.
remove_stack() {
  use_stack "$1"
  local ids nets d
  # The email scenario's stand-in mail server, on the stack's network,
  # sso-direct's own stand-in provider, stack-network's container and
  # network beside the stack's (mxt-netguest), and external-redis's
  # standalone container and network (mxt-extredis).
  ids="$(docker ps -aq --filter "label=$MXT_LABEL" --filter "label=mxt-mailsink=$PROJECT") $(docker ps -aq --filter "label=$MXT_LABEL" --filter "label=mxt-ssoidp=$PROJECT") $(docker ps -aq --filter "label=$MXT_LABEL" --filter "label=mxt-netguest=$PROJECT") $(docker ps -aq --filter "label=$MXT_LABEL" --filter "label=mxt-extredis=$PROJECT")"
  ids="$(echo $ids)"
  # shellcheck disable=SC2086
  [ -z "$ids" ] || docker rm -f -v $ids >/dev/null 2>&1 || true
  if [ -f "$DATA/compose.yaml" ]; then
    compose_p down -v --remove-orphans --timeout 5 >/dev/null 2>&1 || true
  fi
  ids="$(stack_containers) $(docker ps -aq --filter "label=eigenmatrix.oneoff=$PROJECT")"; ids="$(echo $ids)"
  # shellcheck disable=SC2086
  [ -z "$ids" ] || docker rm -f -v $ids >/dev/null 2>&1 || true
  nets="$(docker network ls -q --filter "label=com.docker.compose.project=$PROJECT")"
  nets="$nets $(docker network ls -q --filter "label=eigenmatrix.oneoff=$PROJECT")"
  nets="$nets $(docker network ls -q --filter "label=$MXT_LABEL" --filter "label=mxt-netguest=$PROJECT")"
  nets="$nets $(docker network ls -q --filter "label=$MXT_LABEL" --filter "label=mxt-extredis=$PROJECT")"; nets="$(echo $nets)"
  # shellcheck disable=SC2086
  [ -z "$nets" ] || docker network rm $nets >/dev/null 2>&1 || true
  # The folders in memory of a stack whose secrets were kept encrypted.
  for d in $(runtimes_of); do remove_runtime "$d"; done
  rm -f "$(marker_of)"
  remove_scratch "$SDIR"
}

# The stand-in sign-in provider, only if it carries this suite's label.
oidc_exists() { [ -n "$(docker ps -aq --filter "name=^/$MXT_OIDC_NAME\$" --filter "label=$MXT_LABEL")" ]; }
remove_oidc() { if oidc_exists; then docker rm -f -v "$MXT_OIDC_NAME" >/dev/null 2>&1 || true; fi; }

# The reverse proxy's network and a stand-in reverse proxy, for the
# PROXY_NETWORK and PROXY_TLS scenarios: one network for all of them, made by
# the suite with its label, and an
# nginx container on it (MXT_NGINX_IMAGE) that forwards public names, given
# as Host headers on one published port, the way an operator's proxy would.
MXT_PROXY_NET="$MXT_PREFIX-proxynet"
MXT_PROXY_NAME="$MXT_PREFIX-proxy"
proxynet_exists() { [ -n "$(docker network ls -q --filter "name=^$MXT_PROXY_NET\$" --filter "label=$MXT_LABEL")" ]; }
# (Its range: the stand-in proxy's port of scenario proxy-network, mxt_subnet.)
ensure_proxynet() { proxynet_exists || mxt_net_create "$MXT_PROXY_NET" "$(stack_extra pxnet 5)"; }
proxynet_gateway() { docker network inspect "$MXT_PROXY_NET" -f '{{(index .IPAM.Config 0).Gateway}}'; }
testproxy_exists() { [ -n "$(docker ps -aq --filter "name=^/$MXT_PROXY_NAME\$" --filter "label=$MXT_LABEL")" ]; }
remove_testproxy() { if testproxy_exists; then docker rm -f -v "$MXT_PROXY_NAME" >/dev/null 2>&1 || true; fi; }
# Only once no container is on it any more (a stack's edge leaves with its stack).
remove_proxynet() {
  local n
  remove_testproxy
  # (and non-root's stand-in proxy for PROXY_CONTAINER, which is on it)
  if nrproxy_exists; then docker rm -f -v "$MXT_NR_PROXY" >/dev/null 2>&1 || true; fi
  if proxynet_exists; then docker network rm "$MXT_PROXY_NET" >/dev/null 2>&1 || true; fi
  # (and the macvlan network scenario proxy-config makes for a moment)
  n="$(docker network ls -q --filter "name=^$MXT_PREFIX-macvlan\$" --filter "label=$MXT_LABEL")"
  [ -z "$n" ] || docker network rm "$n" >/dev/null 2>&1 || true
}
# start_testproxy <published port> <folder with default.conf (and ca.crt)>:
# the stand-in proxy, made anew.
start_testproxy() { # <port> <config folder> [<its HTTPS port>] [<extra network>]
  local tls=()
  remove_testproxy
  chmod 755 "$2"; chmod 644 "$2"/*
  [ -z "${3:-}" ] || tls=(-p "$(mxt_host):$3:8443")
  docker create --name "$MXT_PROXY_NAME" --label "$MXT_LABEL" --network "$MXT_PROXY_NET" \
    -p "$(mxt_host):$1:8080" ${tls[@]+"${tls[@]}"} -v "$2:/etc/nginx/conf.d:ro" "$MXT_NGINX_IMAGE" >/dev/null || return 1
  if [ -n "${4:-}" ]; then docker network connect "$4" "$MXT_PROXY_NAME" || { remove_testproxy; return 1; }; fi
  docker start "$MXT_PROXY_NAME" >/dev/null || { remove_testproxy; return 1; }
  retry 20 curl -s -m 2 -o /dev/null "http://$(mxt_host):$1/" || { remove_testproxy; return 1; }
}
# PROXY_CONTAINER (scenario proxy-container, and non-root): a stand-in
# reverse proxy on Docker's default bridge network, as an operator's proxy
# container often is, which eigenmatrix connects to the network. The network
# of scenario proxy-container is made by eigenmatrix, so it carries
# eigenmatrix's label (made for one of this suite's projects), not the suite's.
MXT_CTR_NET="$MXT_PREFIX-ctrnet"
MXT_CTR_PROXY="$MXT_PREFIX-ctrproxy"
# non-root's (group proxy): the helpers below act on MXT_CTR_PROXY, which
# that scenario sets to this name for its steps.
MXT_NR_PROXY="$MXT_PREFIX-nrproxy"
nrproxy_exists() { [ -n "$(docker ps -aq --filter "name=^/$MXT_NR_PROXY\$" --filter "label=$MXT_LABEL")" ]; }
ctrnet_exists() {
  case "$(docker network inspect -f '{{.Name}} {{index .Labels "eigenmatrix.made-for"}}' "$MXT_CTR_NET" 2>/dev/null)" in
    "$MXT_CTR_NET $MXT_PREFIX-"*) return 0 ;;
  esac
  [ -n "$(docker network ls -q --filter "name=^$MXT_CTR_NET\$" --filter "label=$MXT_LABEL")" ]
}
ctrproxy_exists() { [ -n "$(docker ps -aq --filter "name=^/$MXT_CTR_PROXY\$" --filter "label=$MXT_LABEL")" ]; }
remove_ctrproxy() { if ctrproxy_exists; then docker rm -f -v "$MXT_CTR_PROXY" >/dev/null 2>&1 || true; fi; }
# Once the stacks on it are gone.
remove_ctrnet() {
  local ids
  remove_ctrproxy
  # (and the stand-ins scenario proxy-container makes under other names:
  # a proxy of another compose project, a container of another stack's)
  ids="$(docker ps -aq --filter "label=$MXT_LABEL" --filter "label=mxt-ctr-standin")"
  # shellcheck disable=SC2086
  [ -z "$ids" ] || docker rm -f -v $ids >/dev/null 2>&1 || true
  if ctrnet_exists; then docker network rm "$MXT_CTR_NET" >/dev/null 2>&1 || true; fi
}

# The reverse proxies of docs/reverse-proxy.md (scenarios proxy-nginx,
# proxy-caddy and proxy-npm, group pxreal): one at a time, in a container of
# the suite's (MXT_RP_NAME) on a network of their own (MXT_RP_NET), which no
# other group uses.
MXT_RP_NET="$MXT_PREFIX-rpnet"
MXT_RP_NAME="$MXT_PREFIX-rproxy"
rpnet_exists() { [ -n "$(docker network ls -q --filter "name=^$MXT_RP_NET\$" --filter "label=$MXT_LABEL")" ]; }
# (Its range: the proxy's HTTPS port, mxt_subnet.)
ensure_rpnet() { rpnet_exists || mxt_net_create "$MXT_RP_NET" "$(stack_extra pxreal 6)"; }
rpnet_gateway() { docker network inspect "$MXT_RP_NET" -f '{{(index .IPAM.Config 0).Gateway}}' 2>/dev/null; }
rproxy_exists() { [ -n "$(docker ps -aq --filter "name=^/$MXT_RP_NAME\$" --filter "label=$MXT_LABEL")" ]; }
remove_rproxy() { if rproxy_exists; then docker rm -f -v "$MXT_RP_NAME" >/dev/null 2>&1 || true; fi; }
remove_rpnet() {
  remove_rproxy
  if rpnet_exists; then docker network rm "$MXT_RP_NET" >/dev/null 2>&1 || true; fi
}
# ctr_start_proxy <published port> <folder with default.conf> [docker run options...]:
# the stand-in proxy, made anew (the way an image update makes a container
# anew: from its own settings, so on Docker's default bridge network only).
# With the port -, it publishes nothing.
ctr_start_proxy() {
  local port="$1" dir="$2" pub=(); shift 2
  remove_ctrproxy
  chmod 755 "$dir"; chmod 644 "$dir"/*
  [ "$port" = - ] || pub=(-p "$(mxt_host):$port:8080")
  docker run -d --name "$MXT_CTR_PROXY" --label "$MXT_LABEL" ${pub[@]+"${pub[@]}"} \
    -v "$dir:/etc/nginx/conf.d:ro" "$@" "$MXT_NGINX_IMAGE" >/dev/null || return 1
  # (Listening is enough: off the network its resolver does not answer yet.)
  retry 20 docker exec "$MXT_CTR_PROXY" sh -c 'netstat -ltn | grep -q ":8080 "'
}
# What the stand-in proxy gets from <url> (from inside it).
ctrproxy_get() { docker exec "$MXT_CTR_PROXY" curl -s -m 10 "$@" 2>/dev/null || true; }
# The networks the stand-in proxy is on, sorted; its ID and start time.
ctrproxy_networks() { docker inspect -f '{{range $n, $e := .NetworkSettings.Networks}}{{$n}} {{end}}' "$MXT_CTR_PROXY" 2>/dev/null | xargs -n1 | sort | xargs; }
# Its identity apart from MXT_CTR_NET: ID, start, restarts, published ports
# and every other network with its address.
ctrproxy_identity() {
  docker inspect -f "{{.Id}} {{.State.StartedAt}} restarts={{.RestartCount}} ports={{json .HostConfig.PortBindings}} {{range \$n, \$e := .NetworkSettings.Networks}}{{if ne \$n \"$MXT_CTR_NET\"}}{{\$n}}={{\$e.IPAddress}} {{end}}{{end}}" "$MXT_CTR_PROXY" 2>/dev/null
}

# The external PostgreSQL server, only if it carries this suite's label.
extpg_exists() { [ -n "$(docker ps -aq --filter "name=^/$MXT_EXTPG_NAME\$" --filter "label=$MXT_LABEL")" ]; }
remove_extpg() { if extpg_exists; then docker rm -f -v "$MXT_EXTPG_NAME" >/dev/null 2>&1 || true; fi; }

# quiet <command...>: run it without its standard output (for steps, whose
# own output must not be redirected).
quiet() { "$@" >/dev/null; }

# Docker Hub limits anonymous pulls per address and hour. Print how many are
# left (empty if that cannot be found out). Asking does not count as a pull.
hub_pulls_left() {
  local tok
  tok="$(curl -s -m 10 "https://auth.docker.io/token?service=registry.docker.io&scope=repository:ratelimitpreview/test:pull" 2>/dev/null | jq -r '.token // empty' 2>/dev/null || true)"
  [ -n "$tok" ] || return 0
  curl -s -m 10 -I -H "Authorization: Bearer $tok" https://registry-1.docker.io/v2/ratelimitpreview/test/manifests/latest 2>/dev/null \
    | tr -d '\r' | sed -n 's/^ratelimit-remaining: *\([0-9]*\).*/\1/Ip' | head -1
}

# ------------------------------------------------- registry at its limit ----
#
# A stand-in for registries that have used up this address's allowance: an
# HTTPS proxy (test/fake-registry.py, run with the python in the Synapse image
# the stacks use) that answers every registry the way Docker Hub does then.
# eigenmatrix reaches it through the usual proxy settings, so its code runs
# unchanged and nothing leaves the machine.

MXT_FAKEREG_NAME="$MXT_PREFIX-fakereg"
MXT_FAKEREG_PORT="$((MXT_PORT_BASE + 66))"

fakereg_exists() { [ -n "$(docker ps -aq --filter "name=^/$MXT_FAKEREG_NAME\$" --filter "label=$MXT_LABEL")" ]; }
remove_fakereg() { if fakereg_exists; then docker rm -f -v "$MXT_FAKEREG_NAME" >/dev/null 2>&1 || true; fi; }

# start_fakereg <folder for its certificates>
start_fakereg() {
  local d="$1" h
  mkdir -p "$d" || return 1
  openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=eigenmatrix test CA" \
    -keyout "$d/ca.key" -out "$d/ca.pem" >/dev/null 2>&1 || return 1
  openssl req -newkey rsa:2048 -nodes -subj "/CN=registry-1.docker.io" \
    -keyout "$d/leaf.key" -out "$d/leaf.csr" >/dev/null 2>&1 || return 1
  printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\n' \
    "$(for h in registry-1.docker.io auth.docker.io ghcr.io dock.mau.dev mau.dev; do printf 'DNS:%s,' "$h"; done | sed 's/,$//')" > "$d/ext.cnf"
  openssl x509 -req -in "$d/leaf.csr" -CA "$d/ca.pem" -CAkey "$d/ca.key" -CAcreateserial -days 1 \
    -extfile "$d/ext.cnf" -out "$d/leaf.pem" >/dev/null 2>&1 || return 1
  chmod 644 "$d"/*.pem "$d"/*.key
  docker run -d --name "$MXT_FAKEREG_NAME" --label "$MXT_LABEL" -p "$(mxt_host):$MXT_FAKEREG_PORT:8080" \
    -v "$TEST_DIR/fake-registry.py:/fake-registry.py:ro" -v "$d:/w:ro" \
    --entrypoint python "matrixdotorg/synapse:$MXT_SYNAPSE_VERSION" -u /fake-registry.py >/dev/null || return 1
  retry 20 docker exec "$MXT_FAKEREG_NAME" python -c 'import socket; socket.create_connection(("127.0.0.1", 8080), 2)'
}

# Send the next eigenmatrix runs (curl and docker buildx in them) through it.
use_fakereg() { # <folder with its certificates>
  local d="$1" p="http://$(mxt_host):$MXT_FAKEREG_PORT"
  CTL_ENV=(https_proxy="$p" HTTPS_PROXY="$p" no_proxy= NO_PROXY= CURL_CA_BUNDLE="$d/ca.pem" SSL_CERT_FILE="$d/ca.pem")
}
stop_using_fakereg() { CTL_ENV=(); }

# The requests the stand-in has answered, one line each: host, method, path.
fakereg_log() { docker logs "$MXT_FAKEREG_NAME" 2>/dev/null | grep -v '^listening' || true; }

# Python code run on a JSON document (the host has no Python), in a
# throwaway container of the Synapse image, with no network: the document
# in <file> is `d`, and what the code prints is what the caller compares.
# Fails when the file is not exactly one JSON document.
json_py() { # <file> <python code>
  docker run --rm -i --network none --label "$MXT_LABEL" --entrypoint python \
    "matrixdotorg/synapse:$MXT_SYNAPSE_VERSION" -I -c "import json, sys
d = json.load(sys.stdin)
$2" < "$1"
}

# ------------------------------------------------- this run's own processes ----
#
# A test signals or waits for only what it started itself, never for a
# pattern over the processes of the machine (other runs', anybody's). A
# process is this run's when its environment holds this stack's settings
# file (EIGENMATRIX_CONFIG=$CFG, in this run's scratch folder: ctl and the
# scenarios hand it to every eigenmatrix they start; a command eigenmatrix
# runs for a test gets it from that test, as in "EIGENMATRIX_CONFIG=$CFG
# sleep ...") and its parents lead to this scenario's shell ($$); with
# 'any', the environment alone, for a command meant to leave eigenmatrix's
# reach (put in a session of its own and outliving its parent).
own_is_descendant() { # <pid>
  local p="$1" n=0
  while [ -n "$p" ] && [ "$p" -gt 1 ] && [ "$n" -lt 64 ]; do
    [ "$p" != "$$" ] || return 0
    p="$(awk '/^PPid:/ { print $2 }' "/proc/$p/status" 2>/dev/null)" || return 1
    n=$((n + 1))
  done
  return 1
}
own_pids() { # <regular expression over the command line> [any]
  local f p c
  # (Those with this run's settings file first, in one pass: only their
  # command lines are read.)
  for f in $(grep -lsxzF "EIGENMATRIX_CONFIG=$CFG" /proc/[0-9]*/environ); do
    p="${f%/environ}"
    c="$({ tr '\0' ' ' < "$p/cmdline"; } 2>/dev/null)" || continue
    c="${c% }"
    [[ $c =~ $1 ]] || continue
    [ "${2:-}" = any ] || own_is_descendant "${p#/proc/}" || continue
    echo "${p#/proc/}"
  done
}
own_running() { [ -n "$(own_pids "$@")" ]; } # <regular expression> [any]
# The one of them whose parent is not one of them: the command itself, not
# one of its subshells (which have the same command line).
own_pid() { # <regular expression> [any]
  local pids p pp
  pids=" $(own_pids "$@" | xargs) "
  for p in $pids; do
    pp="$(awk '/^PPid:/ { print $2 }' "/proc/$p/status" 2>/dev/null)" || continue
    case "$pids" in *" $pp "*) ;; *) echo "$p"; return 0 ;; esac
  done
  return 1
}
