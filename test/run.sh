#!/usr/bin/env bash
# Run eigenmatrix against real containers on spare ports and check the results.
#
#   test/run.sh                    all scenarios, several groups at a time
#   test/run.sh <scenario>...      some, by number or name (see --list)
#   test/run.sh --area <a>[,<b>]   the scenarios of those areas (see --areas)
#   test/run.sh --quick            a fixed smoke set, about ten minutes
#   test/run.sh --jobs N ...       run N groups at a time (default: from CPUs and memory)
#   test/run.sh --sequential ...   one group at a time (--jobs 1), for small machines
#   test/run.sh --keep ...         leave a failed scenario's stack up
#   test/run.sh --skip-lookups     leave out the versions scenario (Docker Hub requests)
#   test/run.sh --no-skips ...     fail the run if a scenario, or a part of one, is skipped
#   test/run.sh --list             the scenarios, with their areas
#   test/run.sh --areas            the areas, with their scenarios
#   test/run.sh --groups           how the scenarios are grouped
#   test/run.sh --clean            remove what an earlier --keep run left
#
# Settings (environment): MXT_JOBS, MXT_PORT_BASE, MXT_PREFIX, MXT_UID,
# MXT_GID, MXT_SCRATCH, MXT_BIND, MXT_EXTPG_NAME, MXT_EXTPG_HOST,
# MXT_EXTPG_PORT, MXT_EXTPG_IMAGE, MXT_SYNAPSE_VERSION, MXT_ELEMENT_VERSION,
# MXT_POSTGRES_IMAGE, MXT_NGINX_IMAGE, MXT_BRIDGE_TAG, MXT_COTURN_OLD_TAG,
# MXT_COTURN_IMAGE, MXT_SKIP_LOOKUPS, MXT_NO_SKIPS. See test/README.md.
# Needs bash 5.1 or newer (wait -p), checked before bash reads the rest.
if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 5 ] \
   || { [ "${BASH_VERSINFO[0]}" -eq 5 ] && [ "${BASH_VERSINFO[1]}" -lt 1 ]; }; then
  echo "test/run.sh needs bash 5.1 or newer; this is bash ${BASH_VERSION:-(unknown)}" >&2
  exit 1
fi
set -euo pipefail
# eigenmatrix runs with the umask the suite was started with (MXT_UMASK, see
# lib.sh's ctl); the suite's own files (scratch folders, config files) are
# private, as an operator's should be.
MXT_CALLER_UMASK="$(umask)"
umask 077

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$TEST_DIR/.." && pwd)"
# shellcheck source=test/lib.sh
. "$TEST_DIR/lib.sh"
# shellcheck source=test/scenarios.sh
. "$TEST_DIR/scenarios.sh"

KEEP=0; CLEAN_ONLY=0; INTERRUPTED=0
JOBS="${MXT_JOBS:-}"
MXT_SKIP_LOOKUPS="${MXT_SKIP_LOOKUPS:-0}"
MXT_NO_SKIPS="${MXT_NO_SKIPS:-0}"
declare -A SKIP=()   # scenario -> reason, decided before the run
declare -A LEFT_OUT=()   # scenario -> the option that leaves it out (not a skip)
SELECTED=(); AREAS_WANTED=()
# The run's scratch folder. Each group works in a folder of its own in it
# (MXT_SCRATCH is set to that in the group's process); the logs are in logs/.
MXT_ROOT="$MXT_SCRATCH"

usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; }

list_scenarios() {
  local i
  for i in "${!SCENARIOS[@]}"; do
    printf '  %2d  %-20s %-24s %s\n' "$((i + 1))" "${SCENARIOS[i]}" "$(tr ' ' , <<<"${SCENARIO_AREAS[${SCENARIOS[i]}]:-}")" "${SCENARIO_TITLE[${SCENARIOS[i]}]}"
  done
}

list_areas() {
  local a s line n
  for a in $AREAS; do
    line=""; n=0
    for s in "${SCENARIOS[@]}"; do
      case " ${SCENARIO_AREAS[$s]:-} " in *" $a "*) line="$line, ${SCEN_N[$s]} $s"; n=$((n + 1)) ;; esac
    done
    printf '  %-12s %2d  %s\n' "$a" "$n" "${line#, }"
  done
}

# Every scenario has one or more areas, each one of AREAS (test/scenarios.sh).
check_areas() {
  local s a bad=0
  for s in "${SCENARIOS[@]}"; do
    [ -n "${SCENARIO_AREAS[$s]:-}" ] || { echo "test/scenarios.sh gives $s no area (SCENARIO_AREAS)" >&2; bad=1; }
    for a in ${SCENARIO_AREAS[$s]:-}; do
      case " $AREAS " in *" $a "*) ;; *) echo "test/scenarios.sh gives $s the area '$a', which is not in AREAS" >&2; bad=1 ;; esac
    done
  done
  for s in "${!SCENARIO_AREAS[@]}"; do
    case " ${SCENARIOS[*]} " in *" $s "*) ;; *) echo "test/scenarios.sh gives areas to '$s', which is not a scenario" >&2; bad=1 ;; esac
  done
  return "$bad"
}

# The scenarios of these areas (comma-separated).
pick_area() { # <areas>
  local a s
  for a in ${1//,/ }; do
    case " $AREAS " in *" $a "*) ;; *) echo "unknown area '$a'; see test/run.sh --areas" >&2; return 1 ;; esac
    for s in "${SCENARIOS[@]}"; do
      case " ${SCENARIO_AREAS[$s]:-} " in *" $a "*) echo "$s" ;; esac
    done
  done
}

declare -A SCEN_N=()   # scenario -> its number
for i in "${!SCENARIOS[@]}"; do SCEN_N[${SCENARIOS[i]}]=$((i + 1)); done

list_groups() {
  local g s line
  for g in "${MXT_GROUPS[@]}"; do
    line=""
    for s in ${GROUP_SCENARIOS[$g]}; do line="$line, ${SCEN_N[$s]} $s"; done
    printf '  %-9s stacks: %s\n' "$g" "${GROUP_STACKS[$g]}"
    printf '            %s\n' "${line#, }"
    [ -z "${GROUP_EXCLUSIVE[$g]:-}" ] || printf '            runs alone: %s\n' "${GROUP_EXCLUSIVE[$g]}"
  done
}

pick() { # number or name -> name
  local a="$1" s
  if [[ "$a" =~ ^[0-9]+$ ]] && [ "$a" -ge 1 ] && [ "$a" -le "${#SCENARIOS[@]}" ]; then
    echo "${SCENARIOS[a - 1]}"; return 0
  fi
  for s in "${SCENARIOS[@]}"; do [ "$s" = "$a" ] && { echo "$s"; return 0; }; done
  echo "unknown scenario '$a'; see test/run.sh --list" >&2
  return 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --list)    list_scenarios; exit 0 ;;
    --areas)   list_areas; exit 0 ;;
    --groups)  list_groups; exit 0 ;;
    --keep)    KEEP=1 ;;
    --skip-lookups) MXT_SKIP_LOOKUPS=1 ;;
    --no-skips) MXT_NO_SKIPS=1 ;;
    --quick)   SELECTED+=($QUICK_SCENARIOS) ;;
    --area)    [ $# -ge 2 ] || { echo "--area needs one or more areas; see test/run.sh --areas" >&2; exit 2; }; AREAS_WANTED+=("$2"); shift ;;
    --area=*)  AREAS_WANTED+=("${1#--area=}") ;;
    --clean)   CLEAN_ONLY=1 ;;
    --sequential) JOBS=1 ;;
    --jobs)    [ $# -ge 2 ] || { echo "--jobs needs a number" >&2; exit 2; }; JOBS="$2"; shift ;;
    --jobs=*)  JOBS="${1#--jobs=}" ;;
    -*)        echo "unknown option $1" >&2; usage >&2; exit 2 ;;
    *)         SELECTED+=("$(pick "$1")") ;;
  esac
  shift
done
for a in ${AREAS_WANTED[@]+"${AREAS_WANTED[@]}"}; do
  picked="$(pick_area "$a")" || exit 2
  [ -n "$picked" ] || { echo "--area '$a' names no scenario; see test/run.sh --areas" >&2; exit 2; }
  SELECTED+=($picked)
done
case "$MXT_NO_SKIPS" in 0|1) ;; *) echo "MXT_NO_SKIPS must be 0 or 1; got '$MXT_NO_SKIPS'" >&2; exit 2 ;; esac
if [ -n "$JOBS" ] && ! [[ "$JOBS" =~ ^[1-9][0-9]*$ ]]; then
  echo "--jobs (MXT_JOBS) must be a number of groups, 1 or more; got '$JOBS'" >&2; exit 2
fi
# A scenario that works on what an earlier one left brings that one along.
if [ ${#SELECTED[@]} -eq 0 ]; then
  SELECTED=("${SCENARIOS[@]}")
else
  added=1
  while [ "$added" = 1 ]; do
    added=0
    for s in "${SELECTED[@]}"; do
      n="${SCENARIO_NEEDS[$s]:-}"
      if [ -n "$n" ] && [[ " ${SELECTED[*]} " != *" $n "* ]]; then
        echo "$s works on what $n leaves: running $n too"
        SELECTED+=("$n"); added=1
      fi
    done
  done
  ordered=()
  for s in "${SCENARIOS[@]}"; do case " ${SELECTED[*]} " in *" $s "*) ordered+=("$s") ;; esac; done
  SELECTED=("${ordered[@]}")
fi

# Every stack, and the group it belongs to.
ALL_STACKS=(); declare -A STACK_GROUP=()
for g in "${MXT_GROUPS[@]}"; do
  for s in ${GROUP_STACKS[$g]}; do ALL_STACKS+=("$s"); STACK_GROUP[$s]="$g"; done
done

# The groups this run starts, in the order they start, and their scenarios.
RUN_GROUPS=(); declare -A RUN_LIST=()
for g in "${MXT_GROUPS[@]}"; do
  RUN_LIST[$g]=""
  for s in ${GROUP_SCENARIOS[$g]}; do
    case " ${SELECTED[*]} " in *" $s "*) RUN_LIST[$g]="${RUN_LIST[$g]} $s" ;; esac
  done
  [ -z "${RUN_LIST[$g]}" ] || RUN_GROUPS+=("$g")
done
run_uses() { # <helper>: does a group of this run use it?
  local g
  for g in "${RUN_GROUPS[@]}"; do [ "${GROUP_HELPERS[$g]:-}" != "$1" ] || return 0; done
  return 1
}

# How many groups at a time when --jobs does not say: one per MXT_CPUS_PER_JOB
# processors and per MXT_MB_PER_JOB megabytes of available memory, at most
# MXT_JOBS_MAX (test/README.md, "Groups and parallel runs").
MXT_CPUS_PER_JOB="${MXT_CPUS_PER_JOB:-2}"
MXT_MB_PER_JOB="${MXT_MB_PER_JOB:-2048}"
MXT_JOBS_MAX="${MXT_JOBS_MAX:-8}"
JOBS_WHY=""
default_jobs() { # sets JOBS and JOBS_WHY
  local cpus mem n m
  cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
  mem="$(awk '/^MemAvailable:/ {print int($2 / 1024)}' /proc/meminfo 2>/dev/null || true)"
  n=$((cpus / MXT_CPUS_PER_JOB))
  if [ -n "$mem" ]; then m=$((mem / MXT_MB_PER_JOB)); [ "$m" -ge "$n" ] || n=$m; fi
  [ "$n" -le "$MXT_JOBS_MAX" ] || n=$MXT_JOBS_MAX
  [ "$n" -ge 1 ] || n=1
  JOBS_WHY="from $cpus processors and ${mem:-?} MB of available memory"
  JOBS=$n
}

# ----------------------------------------------------------------- clean ----

# Take down the stacks of the given groups (all at once: each is a compose
# project of its own), but not those in KEPT.
declare -A KEPT=()   # stack -> 1, left up for inspection (--keep)
remove_groups_stacks() { # <group>...
  local g s
  for g in "$@"; do
    for s in ${GROUP_STACKS[$g]}; do
      [ -z "${KEPT[$s]:-}" ] || continue
      ( MXT_SCRATCH="$MXT_ROOT/$g"; remove_stack "$s" ) >/dev/null 2>&1 &
    done
  done
  wait
}

# Leftovers of an earlier run, by this suite's names and labels only.
leftovers() {
  local s
  for s in "${ALL_STACKS[@]}"; do
    [ -z "$(docker ps -aq --filter "label=com.docker.compose.project=$(stack_project "$s")")" ] || echo "containers of compose project $(stack_project "$s")"
    [ -z "$(docker network ls -q --filter "label=com.docker.compose.project=$(stack_project "$s")")" ] || echo "networks of compose project $(stack_project "$s")"
    runtimes_of "$(stack_project "$s")" | sed 's/^/the secrets folder in memory /'
    [ ! -e "$(marker_of "$(stack_project "$s")")" ] || echo "the boot marker $(marker_of "$(stack_project "$s")")"
  done
  ! extpg_exists || echo "container $MXT_EXTPG_NAME"
  ! fakereg_exists || echo "container $MXT_FAKEREG_NAME"
  [ -z "$(docker ps -aq --filter "name=^/$TWO_HOLDER\$" --filter "label=$MXT_LABEL")" ] || echo "container $TWO_HOLDER"
  ! testproxy_exists || echo "container $MXT_PROXY_NAME"
  ! proxynet_exists || echo "network $MXT_PROXY_NET"
  ! nrproxy_exists || echo "container $MXT_NR_PROXY"
  ! ctrproxy_exists || echo "container $MXT_CTR_PROXY"
  ! ctrnet_exists || echo "network $MXT_CTR_NET"
  ! rproxy_exists || echo "container $MXT_RP_NAME"
  ! rpnet_exists || echo "network $MXT_RP_NET"
  [ -z "$(docker ps -aq --filter "label=$MXT_LABEL" --filter label=mxt-ctr-standin)" ] || echo "stand-in containers of proxy-container"
  [ -z "$(docker ps -aq --filter "label=$MXT_LABEL" --filter label=mxt-mailsink)" ] || echo "stand-in mail servers of the email scenario"
  [ -z "$(docker ps -aq --filter "label=$MXT_LABEL" --filter label=mxt-ssoidp)" ] || echo "the stand-in provider of the sso-direct scenario"
  [ -z "$(docker ps -aq --filter "label=$MXT_LABEL" --filter label=mxt-netguest)$(docker network ls -q --filter "label=$MXT_LABEL" --filter label=mxt-netguest)" ] || echo "the containers and networks of scenarios stack-network and settings-names beside a stack's"
  [ -z "$(docker ps -aq --filter "label=$MXT_LABEL" --filter label=mxt-extredis)$(docker network ls -q --filter "label=$MXT_LABEL" --filter label=mxt-extredis)" ] || echo "the external Redis container and network of scenario external-redis"
  [ -z "$(docker network ls -q --filter "name=^$MXT_PREFIX-macvlan\$" --filter "label=$MXT_LABEL")" ] || echo "network $MXT_PREFIX-macvlan"
  ! oidc_exists || echo "container $MXT_OIDC_NAME"
  if [ -n "$(docker ps -aq --filter "name=^/$MXT_EXTPG_NAME\$")" ] && ! extpg_exists; then
    echo "container $MXT_EXTPG_NAME (not created by this suite; choose another MXT_EXTPG_NAME)"
  fi
  [ ! -e "$MXT_ROOT" ] || echo "scratch folder $MXT_ROOT"
}

if [ "$CLEAN_ONLY" = 1 ]; then
  if [ -e "$MXT_ROOT" ] && [ ! -f "$MXT_ROOT/.eigenmatrix-test" ]; then
    echo "refusing to touch $MXT_ROOT: it was not created by the test suite" >&2; exit 1
  fi
  remove_groups_stacks "${MXT_GROUPS[@]}"
  remove_extpg
  remove_oidc
  remove_fakereg
  remove_proxynet
  remove_ctrnet
  remove_rpnet
  two_unhold
  remove_runtime_parent
  [ ! -e "$MXT_ROOT" ] || remove_scratch "$MXT_ROOT"
  left="$(leftovers)"
  if [ -n "$left" ]; then echo "still present:"; echo "$left" | sed 's/^/  /'; exit 1; fi
  echo "clean"
  exit 0
fi

# -------------------------------------------------------------- preflight ----

# The first and last address of an IPv4 range, as numbers.
ip4_bounds() { # <a.b.c.d/n>
  local IFS=. o n p="${1#*/}"
  read -r -a o <<<"${1%/*}"
  n=$(( (10#${o[0]} << 24) | (10#${o[1]} << 16) | (10#${o[2]} << 8) | 10#${o[3]} ))
  n=$(( n & ~((1 << (32 - 10#$p)) - 1) & 0xFFFFFFFF ))
  echo "$n $(( n + (1 << (32 - 10#$p)) - 1 ))"
}
# The ranges of the run's networks (mxt_subnet in test/lib.sh) lie in
# MXT_NET_BASE, a private IPv4 range eigenmatrix accepts a NETWORK_SUBNET
# in that holds at least MXT_PORT_SPAN /27s (/8 to /19), and no Docker
# network and no route of this machine uses the range of any port of the run
# (a stack, or a network of the suite's, mxt_net_create): each that does is
# named, and the run does not start. (Nothing of this run exists yet:
# leftovers stop it earlier.)
net_ranges_check() {
  local r name subs w lo hi a b bad=0 wanted=() o1 o2 o3 o4 p n
  if ! [[ $MXT_NET_BASE =~ ^(10|172|192)\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})/([1-9][0-9]?)$ ]] \
     || { o1=${BASH_REMATCH[1]}; o2=${BASH_REMATCH[2]}; o3=${BASH_REMATCH[3]}; o4=${BASH_REMATCH[4]}; p=${BASH_REMATCH[5]}
          (( o2 > 255 || o3 > 255 || o4 > 255 || p > 19 )) \
          || (( (1 << (32 - p - 5)) < MXT_PORT_SPAN )) \
          || ! case "$o1" in
                 10) (( p >= 8 )) ;;
                 172) (( o2 >= 16 && o2 <= 31 && p >= 12 )) ;;
                 192) (( o2 == 168 && p >= 16 )) ;;
               esac \
          || { n=$(( (o1 << 24) | (o2 << 16) | (o3 << 8) | o4 )); (( (n & ((1 << (32 - p)) - 1)) != 0 )); }; }; then
    echo "MXT_NET_BASE=$MXT_NET_BASE must be a private IPv4 range of /8 to /19 in 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16, written with its first address (test/README.md)" >&2
    return 1
  fi
  # The ranges of all the run's ports, MXT_PORT_SPAN /27s from that of
  # MXT_PORT_BASE: one stretch of MXT_NET_BASE, or two where it wraps round.
  local blo bhi first last
  read -r blo bhi <<<"$(ip4_bounds "$MXT_NET_BASE")"
  read -r first a <<<"$(ip4_bounds "$(mxt_subnet "$MXT_PORT_BASE")")"
  read -r a last <<<"$(ip4_bounds "$(mxt_subnet "$((MXT_PORT_BASE + MXT_PORT_SPAN - 1))")")"
  if (( first <= last )); then wanted=("$first $last"); else wanted=("$first $bhi" "$blo $last"); fi
  while read -r name subs; do
    for r in $subs; do
      [[ $r =~ ^[0-9.]+/[0-9]+$ ]] || continue
      read -r lo hi <<<"$(ip4_bounds "$r")"
      for w in "${wanted[@]}"; do
        read -r a b <<<"$w"
        (( a <= hi && lo <= b )) || continue
        echo "the Docker network $name ($r) is on a range of this run's ports (mxt_subnet of $MXT_PORT_BASE to $((MXT_PORT_BASE + MXT_PORT_SPAN - 1)) in MXT_NET_BASE=$MXT_NET_BASE): choose another MXT_PORT_BASE, or set MXT_NET_BASE to a range no network uses (test/README.md)" >&2
        bad=1
        break
      done
    done
  done < <(docker network ls -q | xargs -r docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' 2>/dev/null || true)
  local ifc dst gw flags ref use metric mask rest bits
  if [ -r /proc/net/route ]; then
    while read -r ifc dst gw flags ref use metric mask rest; do
      [[ $dst =~ ^[0-9A-Fa-f]{8}$ && $mask =~ ^[0-9A-Fa-f]{8}$ ]] || continue
      [ "$mask" != 00000000 ] || continue
      [[ ! $ifc =~ ^(docker0|br-[0-9a-f]{12})$ ]] || continue
      n=$((16#$mask)); bits=0
      while [ "$n" -gt 0 ]; do bits=$((bits + (n & 1))); n=$((n >> 1)); done
      r="$((16#${dst:6:2})).$((16#${dst:4:2})).$((16#${dst:2:2})).$((16#${dst:0:2}))/$bits"
      read -r lo hi <<<"$(ip4_bounds "$r")"
      for w in "${wanted[@]}"; do
        read -r a b <<<"$w"
        (( a <= hi && lo <= b )) || continue
        echo "this machine routes $r to $ifc, which overlaps a range of this run's ports (mxt_subnet of $MXT_PORT_BASE to $((MXT_PORT_BASE + MXT_PORT_SPAN - 1)) in MXT_NET_BASE=$MXT_NET_BASE): choose another MXT_PORT_BASE, or set MXT_NET_BASE to a range no network or route uses (test/README.md)" >&2
        bad=1
        break
      done
    done < /proc/net/route
  fi
  [ "$bad" = 0 ]
}

preflight() {
  local t bad=0 s p g left_pulls
  for t in docker curl jq openssl git; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t" >&2; bad=1; }
  done
  docker compose version >/dev/null 2>&1 || { echo "missing: the docker compose plugin" >&2; bad=1; }
  # Run as root from a checkout others can change, eigenmatrix would tighten
  # it in the middle of the run (or refuse); the suite does not do that to it.
  if [ "$(id -u)" = 0 ] && [ -n "$(find "$REPO" ! -type l -perm -0002 -print -quit)" ]; then
    echo "other users can change files in $REPO; eigenmatrix, run from it as root, would change their modes. First: chmod -R go-w $REPO" >&2; bad=1
  fi
  # Every scenario is in exactly one group, on one of its stacks.
  for s in "${SCENARIOS[@]}"; do
    t=""
    for g in "${MXT_GROUPS[@]}"; do case " ${GROUP_SCENARIOS[$g]} " in *" $s "*) t="$t $g" ;; esac; done
    [ "$(wc -w <<<"$t")" = 1 ] || { echo "test/scenarios.sh puts $s in the groups:${t:- none}" >&2; bad=1; continue; }
    case " ${GROUP_STACKS[${t# }]} " in *" ${SCENARIO_STACK[$s]} "*) ;; *) echo "test/scenarios.sh: $s is on stack ${SCENARIO_STACK[$s]}, which is not one of group${t}'s" >&2; bad=1 ;; esac
  done
  check_areas || bad=1
  [ "$bad" = 0 ] || return 1

  local left; left="$(leftovers)"
  if [ -n "$left" ]; then
    echo "Found leftovers of an earlier run:" >&2
    echo "$left" | sed 's/^/  /' >&2
    echo "Remove them with test/run.sh --clean (or set MXT_PREFIX / MXT_SCRATCH)." >&2
    return 1
  fi

  # Every stack's ports are its own (test/lib.sh, stack_ports and
  # stack_extra_ports): no offset may be given twice, and every one is
  # within the range the suite uses.
  local all=() dup
  for s in "${ALL_STACKS[@]}"; do
    # (A stack without a web client or lookup files repeats an offset of its own.)
    all+=($(printf '%s\n' $(stack_ports "$s") $(stack_extra_ports "$s") | sort -un))
  done
  all+=($MXT_SHARED_OFFSETS)
  dup="$(printf '%s\n' "${all[@]}" | sort -n | uniq -d | xargs)"
  if [ -n "$dup" ]; then echo "test/lib.sh gives these port offsets to more than one stack: $dup" >&2; bad=1; fi
  for p in "${all[@]}"; do
    [ "$p" -lt "$MXT_PORT_SPAN" ] || { echo "port offset $p is outside the suite's range (MXT_PORT_SPAN=$MXT_PORT_SPAN)" >&2; bad=1; }
  done

  local ports=()
  for g in "${RUN_GROUPS[@]}"; do
    for s in ${GROUP_STACKS[$g]}; do
      [ "$s" != guard ] || continue
      use_stack "$s"; ports+=("$SYN_PORT" "$EL_PORT" "$WK_PORT")
      for p in $(stack_extra_ports "$s"); do ports+=("$((MXT_PORT_BASE + p))"); done
    done
  done
  case " ${SELECTED[*]} " in *" registry-limit "*) ports+=("$MXT_FAKEREG_PORT") ;; esac
  if run_uses oidc; then   # the stand-in provider
    [ -n "$MXT_OIDC_HOST" ] || MXT_OIDC_HOST="$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}')"
    if port_in_use "$MXT_OIDC_HOST" "$MXT_OIDC_PORT"; then echo "port $MXT_OIDC_HOST:$MXT_OIDC_PORT is in use (set MXT_PORT_BASE)" >&2; bad=1; fi
  fi
  for p in "${ports[@]}"; do
    if port_in_use "$(mxt_host)" "$p"; then echo "port $p is in use (set MXT_PORT_BASE to move the range)" >&2; bad=1; fi
  done
  if run_uses extpg; then
    [ -n "$MXT_EXTPG_HOST" ] || MXT_EXTPG_HOST="$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}')"
    if port_in_use "$MXT_EXTPG_HOST" "$MXT_EXTPG_PORT"; then
      echo "port $MXT_EXTPG_HOST:$MXT_EXTPG_PORT is in use (set MXT_EXTPG_PORT)" >&2; bad=1
    fi
  fi
  # Ports in the kernel's range for the local end of outgoing connections:
  # any program on this machine may get one of them for a connection (to a
  # container, through Docker's proxy, say), and while that connection is
  # open, and for a minute after it closes, Docker cannot publish the port
  # ("address already in use"); a scenario then fails at random. Said, not
  # refused (ports in use are refused above).
  local eph_lo eph_hi
  if read -r eph_lo eph_hi </proc/sys/net/ipv4/ip_local_port_range 2>/dev/null \
     && [ "$MXT_PORT_BASE" -le "$eph_hi" ] && [ $((MXT_PORT_BASE + MXT_PORT_SPAN - 1)) -ge "$eph_lo" ]; then
    echo "note: ports $MXT_PORT_BASE-$((MXT_PORT_BASE + MXT_PORT_SPAN - 1)) are in this machine's range for outgoing connections ($eph_lo-$eph_hi, net.ipv4.ip_local_port_range): a connection that happens to use one of them makes Docker refuse to publish it for a while, and a scenario fails. Set MXT_PORT_BASE so that the range ends below $eph_lo." >&2
  fi
  if [ "$JOBS" -gt 1 ] && ! command -v flock >/dev/null 2>&1; then
    echo "missing tool: flock (util-linux), which keeps the output of groups that run at the same time apart; or run with --sequential" >&2; bad=1
  fi
  [ "$bad" = 0 ] || return 1

  # Every stack runs on pinned images. Pull the missing ones once, now
  # (before the groups start, so no two of them pull the same image).
  local img missing=()
  local wanted; wanted="$(pinned_images)"
  # The update scenario's relay: an older build and the newest (from GitHub's
  # registry, not Docker Hub).
  case " ${SELECTED[*]} " in *" update-rollback "*)
    wanted="$wanted $MXT_COTURN_REPO:$MXT_COTURN_OLD_TAG $MXT_COTURN_IMAGE" ;;
  esac
  # The relay-address scenario runs the relay's wrapper in the coturn image.
  case " ${SELECTED[*]} " in *" relay-address "*|*" two-servers "*) wanted="$wanted $MXT_COTURN_IMAGE" ;; esac
  # The restart-rules and config-plan scenarios switch the webhook service on.
  case " ${SELECTED[*]} " in *" restart-rules "*|*" missing-disk "*|*" config-plan "*) wanted="$wanted $MXT_HOOKSHOT_IMAGE" ;; esac
  # The permissions and secrets-renew scenarios run every optional part.
  case " ${SELECTED[*]} " in *" permissions "*|*" no-secret-leaks "*|*" secrets-encrypt "*|*" secrets-restore "*|*" secrets-renew "*)
    wanted="$wanted $MXT_HOOKSHOT_IMAGE $MXT_COTURN_IMAGE $MXT_LIVEKIT_IMAGE $MXT_LK_JWT_IMAGE" ;;
  esac
  # secrets-renew also runs a MAS stack.
  case " ${SELECTED[*]} " in *" secrets-renew "*) wanted="$wanted $MXT_MAS_IMAGE" ;; esac
  # The service-folders scenario runs the relay and the webhook service.
  case " ${SELECTED[*]} " in *" service-folders "*) wanted="$wanted $MXT_HOOKSHOT_IMAGE $MXT_COTURN_IMAGE" ;; esac
  # The sign-in scenarios: the sign-in service, the stand-in provider and (for
  # the update) an older release of the service, all from GitHub's registry.
  # (settings-names writes the service's config, which needs its image.)
  case " ${SELECTED[*]} " in *" mas-switch "*|*" settings-names "*|*" mas "*|*" mas-restore "*|*" mas-update "*|*" mas-users "*|*" mas-migrate "*|*" mas-migrate-enc "*) wanted="$wanted $MXT_MAS_IMAGE" ;; esac
  run_uses oidc && wanted="$wanted $MXT_OIDC_IMAGE"
  case " ${SELECTED[*]} " in *" sso-direct "*) wanted="$wanted $MXT_MAS_IMAGE $MXT_OIDC_IMAGE" ;; esac
  # The move's stack runs the webhook service and calls.
  case " ${SELECTED[*]} " in *" mas-migrate "*) wanted="$wanted $MXT_HOOKSHOT_IMAGE $MXT_LIVEKIT_IMAGE $MXT_LK_JWT_IMAGE" ;; esac
  case " ${SELECTED[*]} " in *" mas-update "*) wanted="$wanted $MXT_MAS_REPO:$MXT_MAS_OLD_TAG" ;; esac
  # The way-in scenarios: calls and webhooks behind the edge, the sign-in service.
  case " ${SELECTED[*]} " in *" proxy-network "*|*" proxy-tls "*) wanted="$wanted $MXT_HOOKSHOT_IMAGE $MXT_LIVEKIT_IMAGE $MXT_LK_JWT_IMAGE" ;; esac
  case " ${SELECTED[*]} " in *" proxy-mas "*) wanted="$wanted $MXT_MAS_IMAGE" ;; esac
  # The reverse proxies of the docs, in front of a stack with every web service.
  case " ${SELECTED[*]} " in *" proxy-nginx "*|*" proxy-caddy "*|*" proxy-npm "*)
    wanted="$wanted $MXT_HOOKSHOT_IMAGE $MXT_LIVEKIT_IMAGE $MXT_LK_JWT_IMAGE $MXT_MAS_IMAGE" ;; esac
  case " ${SELECTED[*]} " in *" proxy-nginx "*) wanted="$wanted $MXT_RP_NGINX_IMAGE" ;; esac
  case " ${SELECTED[*]} " in *" proxy-caddy "*) wanted="$wanted $MXT_RP_CADDY_IMAGE" ;; esac
  case " ${SELECTED[*]} " in *" proxy-npm "*) wanted="$wanted $MXT_RP_NPM_IMAGE" ;; esac
  case " ${SELECTED[*]} " in *" synapse-workers "*|*" topology-presets "*|*" external-redis "*) wanted="$wanted $MXT_VALKEY_IMAGE" ;; esac
  case " ${SELECTED[*]} " in *" first-party-bots "*) wanted="$wanted $MXT_LIVEKIT_IMAGE $MXT_LK_JWT_IMAGE $MXT_FETCHERY_BOT_IMAGE $MXT_MUSIC_BOT_IMAGE" ;; esac
  for img in $wanted; do docker image inspect "$img" >/dev/null 2>&1 || missing+=("$img"); done
  for img in "${missing[@]}"; do
    echo "pulling $img (once; later runs use the local copy)"
    docker pull -q "$img" >/dev/null || { echo "could not pull $img" >&2; return 1; }
  done

  # The versions scenario makes four Docker Hub requests. Skip it if they
  # would be refused, rather than fail halfway.
  case " ${SELECTED[*]} " in *" versions "*)
    if [ "$MXT_SKIP_LOOKUPS" = 1 ]; then
      LEFT_OUT[versions]="--skip-lookups"
    elif [ "${MXT_SKIP_PULL_CHECK:-0}" != 1 ]; then
      left_pulls="$(hub_pulls_left)"
      if [ -n "$left_pulls" ] && [ "$left_pulls" -lt 4 ]; then
        SKIP[versions]="rate limited: Docker Hub allows $left_pulls more anonymous pulls this hour, it needs 4"
      fi
    fi ;;
  esac

  # Groups at a time: no more than there are groups to run side by side.
  local side=0
  for g in "${RUN_GROUPS[@]}"; do [ -n "${GROUP_EXCLUSIVE[$g]:-}" ] || side=$((side + 1)); done
  [ "$side" -ge 1 ] || side=1
  if [ "$JOBS" -gt "$side" ]; then JOBS=$side; fi
  net_ranges_check || return 1
}

if [ -n "$JOBS" ]; then JOBS_WHY="--jobs or MXT_JOBS"; else default_jobs; fi
preflight || exit 1

# ------------------------------------------------------------------ groups ----

# A group, in a process of its own: its scenarios one after another, in its
# own scratch folder; then its stacks taken down (or kept, with --keep). What
# it found goes to $MXT_ROOT/.results/<group>, one line per scenario:
#   R <number> <passed> <failed> <skipped 0|1> <summary line>
# then "K <stack>" for each stack kept, and "D" when it is done.
# With STREAM=1 (one group at a time) each scenario's lines are shown as they
# come; otherwise all of them at once when it ends, so that the lines of
# groups that run at the same time never mix. Either way they are kept in
# $MXT_ROOT/logs/<number>-<scenario>.log.
STREAM=0
PRINT_LOCK=""
show() { # <file>: print it whole, while no other group prints
  if [ -n "$PRINT_LOCK" ]; then flock "$PRINT_LOCK" cat "$1"; else cat "$1"; fi
}

# Every scenario starts from the same shell state, whatever the one before it
# in its group did or where it stopped: what the helpers read (a copy of
# eigenmatrix to run, its environment, umask and user; the secrets folder and
# call ports perm_* and secret_scan look at), the umask, the folder and
# nullglob. What scenarios hand on on purpose stays (MXT_ADMIN_PW,
# ENC_KEY and the like, SHARED_STATE, STACKS). Groups run
# in processes of their own, so nothing passes from one group to another.
RUN_CWD="$PWD"
reset_scenario_state() {
  CTL_ENV=(); CTL_BIN=""; CTL_UMASK=""; CTL_AS=()
  PERM_SECRETS=""; PERM_STORE=""; PERM_ME=""
  FULL_CALLS_PORT=""; FULL_HOOKS_PORT=""
  SKIP_REASON=""; SKIP_PARTS=()
  umask 077
  shopt -u nullglob
  cd "$RUN_CWD"
}

run_scenario() { # <scenario>: its header, its lines and its result; sets SC_RC
  local s="$1"
  echo
  echo "[${SCEN_N[$s]}] $s: ${SCENARIO_TITLE[$s]}"
  SCENARIO_FAILED=0; SC_RC=0
  reset_scenario_state
  if [ -n "${LEFT_OUT[$s]:-}" ]; then
    SC_RC=$SKIP_RC; SKIP_REASON="left out on request (${LEFT_OUT[$s]})"
  elif [ -n "${SKIP[$s]:-}" ]; then
    SC_RC=$SKIP_RC; SKIP_REASON="${SKIP[$s]}"
  else
    # Called in an || list on purpose: a failing command inside a scenario
    # must not end the run. Assertions record failures; steps return 1.
    "scenario_$s" || SC_RC=$?
  fi
  if [ "$SC_RC" = "$SKIP_RC" ] && [ "$SCENARIO_FAILED" = 0 ]; then
    if [ -n "${LEFT_OUT[$s]:-}" ]; then echo "  OUT   $SKIP_REASON"; else echo "  SKIP  $SKIP_REASON"; fi
  elif [ "$SC_RC" != 0 ] && [ "$SCENARIO_FAILED" = 0 ]; then
    fail "could not run (the shared stack or its scratch folder is not usable)"
  fi
}

# The stacks a scenario works on.
scenario_stacks() { # <scenario>
  echo "${SCENARIO_STACK[$1]}"
  case "$1" in unknown-bridge) echo unknown ;; external-db-tls) echo extown ;; mas-restore) echo masnew ;; proxy-network) echo pxnet2 ;; esac
}
# What Docker says when it has no address pool left for a new network.
POOL_EXHAUSTED='all predefined address pools have been fully subnetted|could not find an available, non-overlapping IPv4 address pool'

run_group() { # <group> <scenario>...
  local g="$1" s n out t0 p0 f0 res line st i later tee_fd tee_pid
  shift
  set +m
  trap - EXIT
  # Stopped by the run (Ctrl-C, or a TERM): stop what this group started in
  # the background too (calls-doctor's listener); the run cleans up.
  trap 'kill $(jobs -p) 2>/dev/null; vol_watch_stop; exit 143' TERM
  trap 'kill $(jobs -p) 2>/dev/null; vol_watch_stop; exit 130' INT
  MXT_SCRATCH="$MXT_ROOT/$g"
  mkdir -p "$MXT_SCRATCH"; touch "$MXT_SCRATCH/.eigenmatrix-test"
  # This group's own 'docker events' (lib.sh, vol_watch_start).
  VOL_WATCH_SHELL="$BASHPID"; VOL_WATCH_PID=""; VOL_WATCH_LOG=""; VOL_WATCH_FROM=0
  res="$MXT_ROOT/.results/$g"
  local all=("$@") done_stacks=" "
  for ((i = 0; i < ${#all[@]}; i++)); do
    s="${all[i]}"
    n="${SCEN_N[$s]}"
    out="$MXT_ROOT/logs/$(printf '%02d' "$n")-$s.log"
    LOG_DIR="$MXT_ROOT/logs/$g/$(printf '%02d' "$n")-$s"; mkdir -p "$LOG_DIR"
    t0=$SECONDS; p0=$PASSED; f0=$FAILED
    if [ "$STREAM" = 1 ]; then
      # (The tee is started apart, so that its process ID is known: a
      # scenario that starts a program in the background changes $!.)
      exec {tee_fd}> >(tee "$out"); tee_pid=$!
      run_scenario "$s" >&"$tee_fd" 2>&1
      exec {tee_fd}>&-
      wait "$tee_pid" || true
    else
      if [ -n "$PRINT_LOCK" ]; then flock "$PRINT_LOCK" printf '%s\n' "-> [$n] $s started"; fi
      run_scenario "$s" > "$out" 2>&1
      show "$out"
    fi
    # Docker out of networks: a problem of the machine, said as such.
    if grep -rqsE "$POOL_EXHAUSTED" "$LOG_DIR" "$out"; then echo "E $n" >> "$res"; fi
    # What was skipped, left out and how long it took, for the lists at the
    # end of the run (one line each: P, X, T).
    for line in ${SKIP_PARTS[@]+"${SKIP_PARTS[@]}"}; do echo "P $n $line" >> "$res"; done
    echo "T $n $((SECONDS - t0))" >> "$res"
    if [ "$SC_RC" = "$SKIP_RC" ] && [ "$SCENARIO_FAILED" = 0 ] && [ -n "${LEFT_OUT[$s]:-}" ]; then
      echo "X $n ${LEFT_OUT[$s]}" >> "$res"
      echo "R $n 0 0 0 OUT   [$n] $s (left out: ${LEFT_OUT[$s]})" >> "$res"
    elif [ "$SC_RC" = "$SKIP_RC" ] && [ "$SCENARIO_FAILED" = 0 ]; then
      line="SKIP  [$n] $s ($SKIP_REASON)"
      echo "R $n $((PASSED - p0)) $((FAILED - f0)) 1 $line" >> "$res"
    else
      if [ "$SCENARIO_FAILED" = 1 ]; then
        for st in $(scenario_stacks "$s"); do STACK_FAILED[$st]=1; done
        [ "$s" = mas-restore ] && unset 'STACK_FAILED[masnew]'
        line="FAIL  [$n] $s ($((SECONDS - t0))s)$([ "$SC_RC" = 0 ] || echo ', stopped early')"
      else
        line="ok    [$n] $s ($((SECONDS - t0))s)"
      fi
      echo "R $n $((PASSED - p0)) $((FAILED - f0)) 0 $line" >> "$res"
    fi
    # A stack no later scenario of the group works on is taken down now
    # (containers and network: Docker's address pools are limited), or kept
    # with --keep if a scenario on it failed.
    later=" "
    for st in "${all[@]:i+1}"; do later="$later$(scenario_stacks "$st" | xargs) "; done
    for st in "${STACKS[@]}"; do
      case "$done_stacks$later" in *" $st "*) continue ;; esac
      done_stacks="$done_stacks$st "
      if [ "$KEEP" = 1 ] && [ -n "${STACK_FAILED[$st]:-}" ]; then echo "K $st" >> "$res"; continue; fi
      remove_stack "$st" >/dev/null 2>&1 || true
    done
  done
  # What the group made besides its stacks (unless a stack of it is kept).
  if [ -n "${GROUP_END[$g]:-}" ] && ! grep -q '^K ' "$res" 2>/dev/null; then ${GROUP_END[$g]} >/dev/null 2>&1 || true; fi
  # The group's 'docker events' (lib.sh, vol_watch_start).
  vol_watch_stop
  echo "D" >> "$res"
}

# --------------------------------------------------------------- the run ----

declare -A CHILD=()   # pid -> group, of the groups running
declare -A STARTED=() # group -> 1
stop_groups() {
  local pid i
  [ ${#CHILD[@]} -gt 0 ] || return 0
  for pid in "${!CHILD[@]}"; do kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true; done
  for i in $(seq 1 30); do
    for pid in "${!CHILD[@]}"; do kill -0 "$pid" 2>/dev/null || unset "CHILD[$pid]"; done
    [ ${#CHILD[@]} -gt 0 ] || break
    sleep 1
  done
  for pid in "${!CHILD[@]}"; do kill -KILL -- "-$pid" 2>/dev/null || true; done
  wait 2>/dev/null || true
}

cleanup() {
  local g s line kept=() left
  for g in "${RUN_GROUPS[@]}"; do
    [ -f "$MXT_ROOT/.results/$g" ] || continue
    while read -r line; do case "$line" in "K "*) KEPT[${line#K }]=1; kept+=("${line#K }") ;; esac; done < "$MXT_ROOT/.results/$g"
  done
  remove_groups_stacks "${RUN_GROUPS[@]}"
  local keep_extpg=0 keep_oidc=0
  for s in "${kept[@]}"; do
    case "${GROUP_HELPERS[${STACK_GROUP[$s]}]:-}" in extpg) keep_extpg=1 ;; oidc) keep_oidc=1 ;; esac
  done
  [ "$keep_extpg" = 1 ] || remove_extpg
  [ "$keep_oidc" = 1 ] || remove_oidc
  remove_fakereg
  two_unhold
  remove_proxynet   # (a kept stack's edge stays on it, and it stays too)
  remove_ctrnet     # (the same)
  if [ ${#kept[@]} -gt 0 ]; then
    echo
    echo "Kept for inspection (--keep):"
    for s in "${kept[@]}"; do
      MXT_SCRATCH="$MXT_ROOT/${STACK_GROUP[$s]}" use_stack "$s"
      echo "  $s: $SDIR  (compose project $PROJECT)"
      echo "      EIGENMATRIX_CONFIG=$CFG $REPO/eigenmatrix status"
    done
    ! extpg_exists || echo "  external database container: $MXT_EXTPG_NAME"
    ! oidc_exists || echo "  stand-in sign-in provider: $MXT_OIDC_NAME"
    echo "  logs of every eigenmatrix run, and each scenario's lines: $MXT_ROOT/logs"
    echo "Remove them with: test/run.sh --clean"
  else
    remove_runtime_parent
    [ ! -f "$MXT_ROOT/.eigenmatrix-test" ] || remove_scratch "$MXT_ROOT" || true
    left="$(leftovers)"
    if [ -n "$left" ]; then
      # Something a stopped group's last command made after the first pass.
      remove_groups_stacks "${RUN_GROUPS[@]}"; remove_runtime_parent
      left="$(leftovers)"
      [ -z "$left" ] || { echo "still present after cleanup (remove with test/run.sh --clean):"; echo "$left" | sed 's/^/  /'; }
    fi
  fi
}

on_exit() {
  local rc=$?
  trap - EXIT INT TERM
  [ "$INTERRUPTED" = 0 ] || { echo; echo "interrupted; stopping every group and cleaning up"; }
  stop_groups
  cleanup
  exit "$rc"
}

trap on_exit EXIT
trap 'INTERRUPTED=1; exit 130' INT TERM

mkdir -p "$MXT_ROOT"; touch "$MXT_ROOT/.eigenmatrix-test"
# The services' user of non-root and service-folders reaches into its
# group's folder (those scenarios open it to 711, as they did the scratch
# folder when there were no groups); the folder of the run lets it through.
chmod 711 "$MXT_ROOT"
mkdir -p "$MXT_ROOT/logs" "$MXT_ROOT/.results"
LOG_DIR="$MXT_ROOT/logs/run"; mkdir -p "$LOG_DIR"
[ "$JOBS" = 1 ] && STREAM=1 || PRINT_LOCK="$MXT_ROOT/.print.lock"

side=0; for g in "${RUN_GROUPS[@]}"; do [ -n "${GROUP_EXCLUSIVE[$g]:-}" ] || side=$((side + 1)); done
echo "eigenmatrix tests: ${#SELECTED[@]} scenario(s) in ${#RUN_GROUPS[@]} group(s), $JOBS at a time ($JOBS_WHY); ports $MXT_PORT_BASE-$((MXT_PORT_BASE + MXT_PORT_SPAN - 1)), projects $MXT_PREFIX-*, uid:gid $MXT_UID:$MXT_GID"
echo "scratch: $MXT_ROOT"
[ "$STREAM" = 1 ] || echo "(groups run side by side: each scenario's lines are shown together when it is done)"

T_START=$SECONDS

# What every group needs, made once before they start: the age program
# eigenmatrix fetches on first use (into .tools/ next to it; groups fetching it
# at the same time would replace each other's copy while it runs), the
# external PostgreSQL and the stand-in sign-in provider.
for g in "${RUN_GROUPS[@]}"; do
  case " ${RUN_LIST[$g]} " in *" encrypted-backup "*|*" backup-drill "*|*" secrets-encrypt "*|*" mas-restore "*|*" mas-migrate-enc "*) ;; *) continue ;; esac
  if ! ls "$REPO"/.tools/age-*/age >/dev/null 2>&1; then
    STACK=age; CFG="$MXT_ROOT/age-fetch.env"
    cp "$REPO/config.example.env" "$CFG"
    cfg_set MATRIX_SERVER_NAME "$MXT_DOMAIN"; cfg_set MATRIX_HOMESERVER_HOST "matrix.$MXT_DOMAIN"; cfg_set ELEMENT_HOST "element.$MXT_DOMAIN"
    cfg_set DATA_DIR "$MXT_ROOT/age-fetch/data"; cfg_set BACKUP_DIR "$MXT_ROOT/age-fetch/backups"; cfg_set COMPOSE_PROJECT "$MXT_PREFIX-age"
    mkdir -p "$MXT_ROOT/age-fetch"
    ctl_ok backup-key create --save "$MXT_ROOT/age-fetch/key.txt" || { echo "could not fetch age (see above)" >&2; exit 1; }
    rm -rf -- "$MXT_ROOT/age-fetch" "$CFG"
  fi
  break
done
if run_uses extpg && ! extpg_exists; then
  start_extpg || { echo "could not start the external PostgreSQL ($MXT_EXTPG_NAME)" >&2; exit 1; }
fi
if run_uses oidc; then
  start_oidc || { echo "could not start the stand-in sign-in provider ($MXT_OIDC_NAME)" >&2; exit 1; }
fi

# Start groups in their order, JOBS at a time; one that must run alone
# (GROUP_EXCLUSIVE) waits until no other runs, and runs by itself.
set -m
queue=("${RUN_GROUPS[@]}")
alone=0
while [ ${#queue[@]} -gt 0 ] || [ ${#CHILD[@]} -gt 0 ]; do
  while [ ${#queue[@]} -gt 0 ] && [ ${#CHILD[@]} -lt "$JOBS" ] && [ "$alone" = 0 ]; do
    g="${queue[0]}"
    if [ -n "${GROUP_EXCLUSIVE[$g]:-}" ]; then
      # Not beside another: after every group that can run side by side.
      others=0; for q in "${queue[@]}"; do [ -n "${GROUP_EXCLUSIVE[$q]:-}" ] || others=1; done
      if [ "$others" = 1 ]; then queue=("${queue[@]:1}" "$g"); continue; fi
      [ ${#CHILD[@]} = 0 ] || break
    fi
    [ -z "${GROUP_EXCLUSIVE[$g]:-}" ] || alone=1
    queue=("${queue[@]:1}")
    # shellcheck disable=SC2086
    run_group "$g" ${RUN_LIST[$g]} </dev/null &
    CHILD[$!]="$g"; STARTED[$g]=1
  done
  [ ${#CHILD[@]} -gt 0 ] || continue
  pid=""
  wait -n -p pid "${!CHILD[@]}" 2>/dev/null || true
  if [ -n "$pid" ] && [ -n "${CHILD[$pid]:-}" ]; then
    [ -z "${GROUP_EXCLUSIVE[${CHILD[$pid]}]:-}" ] || alone=0
    unset "CHILD[$pid]"
  fi
done
set +m

# ---------------------------------------------------------------- summary ----

RESULTS=(); PASSED=0; FAILED=0; SKIPPED=0; POOL_HIT=""
SKIPS=(); PARTS=(); OUTS=(); TIMES=()
for g in "${RUN_GROUPS[@]}"; do
  f="$MXT_ROOT/.results/$g"; done_ok=0; got=" "
  if [ -f "$f" ]; then
    while read -r kind n rest; do
      case "$kind" in
        R) read -r p fl sk line <<<"$rest"
           RESULTS+=("$(printf '%03d' "$n") $line"); PASSED=$((PASSED + p)); FAILED=$((FAILED + fl)); SKIPPED=$((SKIPPED + sk)); got="$got${SCENARIOS[n - 1]} "
           [ "$sk" = 0 ] || SKIPS+=("$(printf '%03d' "$n") ${line#SKIP  }") ;;
        P) PARTS+=("$(printf '%03d' "$n") [$n] ${SCENARIOS[n - 1]}: $rest") ;;
        X) OUTS+=("$(printf '%03d' "$n") [$n] ${SCENARIOS[n - 1]} ($rest)") ;;
        T) TIMES+=("$rest $n") ;;
        D) done_ok=1 ;;
        E) POOL_HIT="$POOL_HIT$n " ;;
      esac
    done < "$f"
  fi
  for s in ${RUN_LIST[$g]}; do
    case "$got" in *" $s "*) continue ;; esac
    n="${SCEN_N[$s]}"
    RESULTS+=("$(printf '%03d' "$n") FAIL  [$n] $s (did not finish: its group stopped$([ "$done_ok" = 1 ] || echo ' unexpectedly'))")
    FAILED=$((FAILED + 1))
  done
done

total=$((SECONDS - T_START))
echo
echo "Summary"
printf '%s\n' "${RESULTS[@]}" | sort | cut -d' ' -f2- | sed 's/^/  /'
if [ ${#TIMES[@]} -gt 0 ]; then
  echo
  echo "Durations, longest first"
  printf '%s\n' "${TIMES[@]}" | sort -k1,1rn -k2,2n | while read -r t n; do
    printf '  %3dm%02ds  [%s] %s\n' $((t / 60)) $((t % 60)) "$n" "${SCENARIOS[n - 1]}"
  done
fi
if [ ${#SKIPS[@]} -gt 0 ]; then
  echo
  echo "Skipped scenarios$([ "$MXT_NO_SKIPS" = 0 ] || echo ' (--no-skips: each fails the run)')"
  printf '%s\n' "${SKIPS[@]}" | sort | cut -d' ' -f2- | sed 's/^/  /'
fi
if [ ${#PARTS[@]} -gt 0 ]; then
  echo
  echo "Skipped parts of scenarios that ran$([ "$MXT_NO_SKIPS" = 0 ] || echo ' (--no-skips: each fails the run)')"
  printf '%s\n' "${PARTS[@]}" | sort -s -k1,1 | cut -d' ' -f2- | sed 's/^/  /'
fi
if [ ${#OUTS[@]} -gt 0 ]; then
  echo
  echo "Left out on request (not skips)"
  printf '%s\n' "${OUTS[@]}" | sort | cut -d' ' -f2- | sed 's/^/  /'
fi
echo
echo "$PASSED passed, $FAILED failed, $SKIPPED scenario(s) and ${#PARTS[@]} part(s) skipped$([ ${#OUTS[@]} = 0 ] || echo ", ${#OUTS[@]} left out") in $((total / 60))m$((total % 60))s"
SKIPS_FAIL=0
if [ "$MXT_NO_SKIPS" = 1 ] && [ $((SKIPPED + ${#PARTS[@]})) -gt 0 ]; then
  SKIPS_FAIL=1
  echo "--no-skips (MXT_NO_SKIPS=1): the run fails, because of the skips listed above"
fi
if [ -n "$POOL_HIT" ]; then
  POOL_HIT="$(for n in $(printf "%s\n" $POOL_HIT | sort -un); do printf " [%s] %s," "$n" "${SCENARIOS[n - 1]}"; done)"
  echo
  echo "Environment problem: Docker ran out of network address pools (\"all predefined address pools have been fully subnetted\") during${POOL_HIT%,}."
  echo "Their failures are that, not eigenmatrix (only the stack of stack-network and the network of proxy-container take a range from those pools; test/README.md, \"What a parallel run needs\"): free networks, or add pools in Docker's daemon.json."
fi
if [ "$FAILED" != 0 ]; then
  failed_names="$(printf '%s\n' "${RESULTS[@]}" | sort | sed -n 's/^[0-9]* FAIL  \[[0-9]*\] \([^ ]*\) .*/\1/p' | xargs)"
  echo "Run the failed ones again on their own with: test/run.sh $failed_names"
fi
[ "$FAILED" = 0 ] && [ "$SKIPS_FAIL" = 0 ]
