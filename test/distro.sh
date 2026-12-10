#!/usr/bin/env bash
# Run the test suite under another distribution's programs, on this
# machine's Docker: each distribution of the table below is a container
# with only its own packages (and Docker's command line and Compose plugin,
# this machine's), in which test/run.sh runs as it would on such a host.
#
#   test/distro.sh                       the quick set under every distribution of the table
#   test/distro.sh <name>...             under these (see --list)
#   test/distro.sh <name>... -- <run.sh arguments>
#                                        other scenarios (names or numbers), --jobs, --keep ...
#   test/distro.sh --list                the table
#   test/distro.sh --build <name>...     build the images again (a newer base image)
#
# Settings (environment): the MXT_* settings of test/run.sh (MXT_PREFIX,
# MXT_PORT_BASE, MXT_NET_BASE, MXT_UID, MXT_GID, ...), passed on (the rows
# run one after another, so each gives its networks the same ranges);
# MXT_SCRATCH is the folder for all of them (a folder per distribution in
# it; it must not exist yet), and MXT_BIND is Docker's bridge gateway (see test/README.md,
# "Other distributions").
#
# The container shares nothing with the machine but Docker's socket, the
# checkout (and the git folders it uses), the scratch folder, each at the
# same path as on the machine, so that what eigenmatrix mounts into a
# service names the same place for Docker. It has a network of its own
# (never the host's): the stacks' ports are published on Docker's bridge
# gateway, where it reaches them. The scenarios that need the machine's own
# namespaces (its ports and their programs, its mounts, a tmpfs eigenmatrix
# mounts for the services) are refused (DISTRO_REFUSED).
set -euo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$TEST_DIR/.." && pwd)"

# name | base image | kind | packages
#   kind  run      test/run.sh in it
#         run44    the same, with eigenmatrix run by the image's bash 4.4
#                  (first in PATH, /usr/local/bin) and test/run.sh by the
#                  packages' newer bash (/bin/bash), as the suite needs 5.1
#         refused  eigenmatrix must refuse to start, saying the text in the
#                  last column (what is missing)
#         verify   systemd-analyze verify of contrib/systemd
# The table every release is tested with is DISTRO_RELEASE.
DISTRO_TABLE="
debian13   | debian:13     | run     | apt: bash ca-certificates curl openssl jq git procps iproute2 util-linux bsdutils e2fsprogs gzip tar
debian12   | debian:12     | run     | apt: bash ca-certificates curl openssl jq git procps iproute2 util-linux bsdutils e2fsprogs gzip tar
ubuntu2604 | ubuntu:26.04  | run     | apt: bash ca-certificates curl openssl jq git procps iproute2 util-linux bsdutils e2fsprogs gzip tar
ubuntu2404 | ubuntu:24.04  | run     | apt: bash ca-certificates curl openssl jq git procps iproute2 util-linux bsdutils e2fsprogs gzip tar
ubuntu2204 | ubuntu:22.04  | run     | apt: bash ca-certificates curl openssl jq git procps iproute2 util-linux bsdutils e2fsprogs gzip tar
alma9      | almalinux:9   | run     | dnf: bash ca-certificates openssl jq git procps-ng iproute util-linux e2fsprogs gzip tar findutils diffutils gawk sed hostname
fedora     | fedora:latest | run     | dnf: bash ca-certificates openssl jq git procps-ng iproute util-linux e2fsprogs gzip tar findutils diffutils gawk sed hostname
alpinegnu  | alpine:3.25   | run     | apk: bash ca-certificates curl openssl jq git coreutils util-linux util-linux-misc findutils grep sed gawk procps-ng iproute2 tar gzip diffutils e2fsprogs
alpine     | alpine:3.25   | refused | apk: bash ca-certificates curl openssl jq git
bash44     | bash:4.4      | run44   | apk: bash ca-certificates curl openssl jq git coreutils util-linux util-linux-misc findutils grep sed gawk procps-ng iproute2 tar gzip diffutils e2fsprogs
bash43     | bash:4.3      | refused | apk: ca-certificates curl openssl jq git coreutils util-linux findutils grep sed gawk tar
systemd    | debian:13     | verify  | apt: systemd
"
DISTRO_RELEASE="debian13 debian12 ubuntu2604 ubuntu2404 ubuntu2204 alma9 fedora alpinegnu bash44 alpine bash43 systemd"
# What a refused one must say.
declare -A DISTRO_SAYS=(
  [alpine]="basic programs lack what eigenmatrix uses"
  [bash43]="eigenmatrix needs bash 4.4 or newer"
)
# Scenarios that need this machine's own namespaces: the ports and the
# programs that hold them (non-root, two-servers), the file systems
# (storage-report), a tmpfs eigenmatrix mounts for the services, which in
# a container is the container's (the secrets kept encrypted).
DISTRO_REFUSED="non-root two-servers storage-report secrets-encrypt secrets-restore mas-restore mas-migrate-enc proxy-tls boot-locked bridge-files"

usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; }
row() { awk -F'|' -v n="$1" '{ gsub(/^ +| +$/, "", $1) } $1 == n { for (i = 2; i <= NF; i++) { gsub(/^ +| +$/, "", $i); printf "%s%s", $i, (i < NF ? "|" : "\n") } }' <<<"$DISTRO_TABLE"; }
names() { awk -F'|' 'NF > 1 { gsub(/ /, "", $1); print $1 }' <<<"$DISTRO_TABLE"; }
image_of() { echo "eigenmatrix-test-distro:$1"; }

build() { # <name>
  local base kind pkgs mgr inst
  IFS='|' read -r base kind pkgs <<<"$(row "$1")"
  mgr="${pkgs%%:*}"; pkgs="${pkgs#*: }"
  case "$mgr" in
    apt) inst="apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $pkgs && rm -rf /var/lib/apt/lists/*" ;;
    dnf) inst="dnf install -y $pkgs && dnf clean all" ;;
    apk) inst="apk add --no-cache $pkgs" ;;
  esac
  echo "== building $(image_of "$1") from $base"
  printf 'FROM %s\nRUN %s\nLABEL eigenmatrix.test=distro\n' "$base" "$inst" | docker build -q -t "$(image_of "$1")" - >/dev/null
}

# The host paths the container needs, each at the same path: the checkout,
# git's folders when they are elsewhere (a worktree), the scratch folder.
MOUNTS=()
mounts() {
  local d common gitdir
  MOUNTS=(-v "$REPO:$REPO")
  if command -v git >/dev/null 2>&1 && common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
     && gitdir="$(git -C "$REPO" rev-parse --absolute-git-dir 2>/dev/null)"; then
    case "$common" in "$REPO"/*) ;; *) MOUNTS+=(-v "$common:$common:ro") ;; esac
    case "$gitdir" in "$REPO"/*|"$common") ;; *) MOUNTS+=(-v "$gitdir:$gitdir") ;; esac
  fi
  MOUNTS+=(-v "$SCRATCH:$SCRATCH")
  # Docker's socket, command line and Compose plugin: this machine's, which
  # are what the suite is about (static programs, as Docker's are).
  local sock="${DOCKER_HOST:-unix:///var/run/docker.sock}" cli plugin
  [ "${sock#unix://}" != "$sock" ] || { echo "test/distro.sh needs a local Docker socket (DOCKER_HOST=$sock)" >&2; exit 1; }
  cli="$(readlink -f "$(command -v docker)")"
  plugin="$(docker info --format '{{range .ClientInfo.Plugins}}{{if eq .Name "compose"}}{{.Path}}{{end}}{{end}}' 2>/dev/null)"
  [ -n "$plugin" ] || { echo "test/distro.sh: the docker compose plugin is not found" >&2; exit 1; }
  MOUNTS+=(-v "${sock#unix://}:/var/run/docker.sock" -v "$cli:/usr/local/bin/docker:ro"
           -v "$(readlink -f "$plugin"):/usr/local/libexec/docker/cli-plugins/docker-compose:ro")
}

# The MXT_* settings of this environment, for the container.
ENVS=()
envs() { # <name>
  local v
  ENVS=()
  while IFS= read -r v; do ENVS+=(-e "$v"); done < <(compgen -e | grep '^MXT_' | grep -vxE 'MXT_SCRATCH|MXT_BIND|MXT_DISTRO')
  ENVS+=(-e "MXT_SCRATCH=$SCRATCH/$1" -e "MXT_BIND=$GATEWAY" -e "MXT_DISTRO=$1" -e "TMPDIR=$SCRATCH/tmp-$1" -e TERM=dumb)
}

in_distro() { # <name> <command...>
  local name="$1"; shift
  mkdir -p "$SCRATCH/tmp-$name"; chmod 1777 "$SCRATCH/tmp-$name"
  envs "$name"
  docker run --rm -i --name "${MXT_PREFIX:-mxtest}-distro-$name" --label eigenmatrix.test=distro \
    "${MOUNTS[@]}" "${ENVS[@]}" -w "$REPO" "$(image_of "$name")" "$@"
}

# --------------------------------------------------------------- the run ----

WANT=(); RUN_ARGS=(); REBUILD=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --list) printf '%s\n' "$DISTRO_TABLE" | sed '/^$/d'; echo "release: $DISTRO_RELEASE"; exit 0 ;;
    --build) REBUILD=1; shift ;;
    --) shift; RUN_ARGS=("$@"); break ;;
    -*) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
    *) names | grep -qxF -- "$1" || { echo "no distribution '$1' (see --list)" >&2; exit 2; }; WANT+=("$1"); shift ;;
  esac
done
[ ${#WANT[@]} -gt 0 ] || read -r -a WANT <<<"$DISTRO_RELEASE"
[ ${#RUN_ARGS[@]} -gt 0 ] || RUN_ARGS=(--quick)

# What run.sh is asked for: --quick or scenarios by name or number, never
# one of DISTRO_REFUSED, never the whole suite or an area (which hold them).
# shellcheck source=test/lib.sh
. "$TEST_DIR/lib.sh"
# shellcheck source=test/scenarios.sh
. "$TEST_DIR/scenarios.sh"
sel=0; prev=""
for a in "${RUN_ARGS[@]}"; do
  [ "$prev" != --jobs ] || { prev=""; continue; }
  prev="$a"
  case "$a" in
    --quick) sel=1 ;;
    --area|--areas|--clean|--list|--groups) echo "test/distro.sh runs --quick or scenarios by name, not $a" >&2; exit 2 ;;
    -*) ;;
    *) s="$a"; [[ $a =~ ^[0-9]+$ ]] && s="${SCENARIOS[$((a - 1))]:-}"
       [ -n "$s" ] || continue
       sel=1
       case " $DISTRO_REFUSED " in *" $s "*) echo "test/distro.sh: $s needs this machine's own namespaces; run it with test/run.sh" >&2; exit 2 ;; esac ;;
  esac
done
[ "$sel" = 1 ] || { echo "test/distro.sh runs --quick or scenarios by name: give them after --" >&2; exit 2; }
case " ${RUN_ARGS[*]} " in *" --skip-lookups "*) ;; *) RUN_ARGS+=(--skip-lookups) ;; esac

SCRATCH="${MXT_SCRATCH:-${TMPDIR:-/tmp}/eigenmatrix-test-distro}"
[ ! -e "$SCRATCH" ] || { echo "$SCRATCH exists; remove it or set MXT_SCRATCH to another folder" >&2; exit 1; }
mkdir -p "$SCRATCH"; chmod 711 "$SCRATCH"
# (Kept with --keep: a failed scenario's stack and logs are in it.)
rc=0
case " ${RUN_ARGS[*]} " in *" --keep "*) KEEP=1 ;; *) KEEP=0 ;; esac
trap '[ "$KEEP" = 1 ] || rm -rf -- "${SCRATCH:?}"' EXIT
GATEWAY="$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}')"
mounts

declare -A RESULT=()
for name in "${WANT[@]}"; do
  IFS='|' read -r _ kind _ <<<"$(row "$name")"
  if [ "$REBUILD" = 1 ] || ! docker image inspect "$(image_of "$name")" >/dev/null 2>&1; then build "$name"; fi
  echo "== $name ($kind)"
  case "$kind" in
    run|run44)
      runner=(test/run.sh); [ "$kind" = run ] || runner=(/bin/bash test/run.sh)
      if in_distro "$name" "${runner[@]}" "${RUN_ARGS[@]}"; then RESULT[$name]=ok
      else RESULT[$name]=FAIL; rc=1; fi
      [ "$KEEP" = 1 ] || in_distro "$name" "${runner[@]}" --clean >/dev/null 2>&1 || true ;;
    refused)
      out="$(in_distro "$name" ./eigenmatrix status 2>&1 || true)"
      if grep -qF -- "${DISTRO_SAYS[$name]}" <<<"$out"; then RESULT[$name]=ok; echo "  ok    refused: $(head -n 1 <<<"$out")"
      else RESULT[$name]=FAIL; rc=1; echo "  FAIL  not refused with '${DISTRO_SAYS[$name]}':"; sed 's/^/          | /' <<<"$out" | head -5; fi ;;
    verify)
      # (A stand-in docker.service: the units require it. Their ExecStart
      # names /opt/eigenmatrix, as installed: this checkout there.)
      if in_distro "$name" bash -c 'ln -s "$PWD" /opt/eigenmatrix && cp contrib/systemd/*.service contrib/systemd/*.timer /etc/systemd/system/ \
           && printf "[Unit]\nDescription=stand-in\n[Service]\nExecStart=/bin/true\n" > /etc/systemd/system/docker.service \
           && cd /etc/systemd/system && systemd-analyze verify $(cd "$OLDPWD/contrib/systemd" && ls)'; then
        RESULT[$name]=ok; echo "  ok    systemd-analyze verify: contrib/systemd"
      else RESULT[$name]=FAIL; rc=1; echo "  FAIL  systemd-analyze verify: contrib/systemd"; fi ;;
  esac
done

echo
echo "Distributions"
for name in "${WANT[@]}"; do printf '  %-5s %s\n' "${RESULT[$name]}" "$name"; done
[ "$KEEP" = 0 ] || echo "Kept (--keep): $SCRATCH; test/run.sh --clean in a distribution's container, then remove it."
exit "$rc"
