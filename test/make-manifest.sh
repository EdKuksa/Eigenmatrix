#!/usr/bin/env bash
# Resolves index digests for the release's component tags and prints
# components.lock (or writes it with --write).
#
#   test/make-manifest.sh [--write] [<repository>]
#
# Needs bash, curl and sed (or docker buildx imagetools inspect as a fallback).
set -euo pipefail

write=0
if [ "${1:-}" = --write ]; then write=1; shift; fi
REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CTL="$REPO/eigenmatrix"

RELEASE="$(sed -n 's/^EIGENMATRIX_VERSION=//p' "$CTL" | head -1)"
[ -n "$RELEASE" ] || { echo "make-manifest.sh: EIGENMATRIX_VERSION not found in $CTL" >&2; exit 1; }
KNOWN_BRIDGES="$(sed -n 's/^KNOWN_BRIDGES="\(.*\)"$/\1/p' "$CTL" | head -1)"
[ -n "$KNOWN_BRIDGES" ] || { echo "make-manifest.sh: KNOWN_BRIDGES not found in $CTL" >&2; exit 1; }

# Component tags for this release: "<key> <repo>:<tag>".
COMPONENTS=(
  "synapse matrixdotorg/synapse:v1.166.0"
  "element vectorim/element-web:v1.12.36"
  "postgres.17 postgres:17-alpine"
  "postgres.18 postgres:18-alpine"
  "nginx nginx:1-alpine"
  "coturn ghcr.io/coturn/coturn:4.19.2"
  "livekit livekit/livekit-server:v1.13.11"
  "lk-jwt ghcr.io/element-hq/lk-jwt-service:0.10.0"
  "hookshot ghcr.io/matrix-org/matrix-hookshot:7.6.2"
  "mas ghcr.io/element-hq/matrix-authentication-service:1.30.0"
  "bridge-whatsapp dock.mau.dev/mautrix/whatsapp:v26.11"
  "bridge-signal dock.mau.dev/mautrix/signal:v26.11"
  "bridge-telegram dock.mau.dev/mautrix/telegram:v26.11"
  "bridge-discord dock.mau.dev/mautrix/discord:v0.7.7"
  "bridge-slack dock.mau.dev/mautrix/slack:v26.11"
  "bridge-gmessages dock.mau.dev/mautrix/gmessages:v26.11"
  "bridge-meta dock.mau.dev/mautrix/meta:v26.11"
  "bridge-twitter dock.mau.dev/mautrix/twitter:v26.09"
  "bridge-bluesky dock.mau.dev/mautrix/bluesky:v25.10"
  "bridge-linkedin dock.mau.dev/mautrix/linkedin:v26.11"
  "bridge-imessage dock.mau.dev/mautrix/imessage:latest"
  "client-hydrogen ghcr.io/element-hq/hydrogen-web:v0.5.1"
  "client-cinny ghcr.io/cinnyapp/cinny:v4.12.8"
  "client-sable ghcr.io/sableclient/sable:1.22.11"
  "client-schildichat ghcr.io/schildichat/schildichat-web:latest"
  "client-fluffychat ghcr.io/etkecc/fluffychat-web:v2.11.6"
  "client-wizardchat registry.gitlab.com/wizardchat/wizardchat:v26.12.6"
  "bridge-gvoice dock.mau.dev/mautrix/gvoice:v26.11"
  "bridge-irc hif1/heisenbridge:1.15.4"
  "bridge-steam ghcr.io/jasonlaguidice/matrix-steam-bridge:1.5.0"
  "bridge-email ghcr.io/etkecc/postmoogle:v0.9.31"
  "draupnir gnuxie/draupnir:v3.2.0"
  "sygnal matrixdotorg/sygnal:v0.17.0"
  "ntfy binwiederhier/ntfy:v2.38.3"
  "maubot dock.mau.dev/maubot/maubot:v0.6.1"
  "baibot ghcr.io/etkecc/baibot:v2026.12.01.0"
  "valkey valkey/valkey:8-alpine"
  "traefik traefik:v3"
  "tuwunel ghcr.io/matrix-construct/tuwunel:latest"
  "continuwuity ghcr.io/continuwuity/continuwuity:latest"
  "fetchery-bot git.mert.in/hickoryandcherry/fetchery-matrix:main"
  "music-bot git.mert.in/hickoryandcherry/matrix-music-bot:main"
)

# Check that every bridge in KNOWN_BRIDGES is listed.
for b in $KNOWN_BRIDGES; do
  found=0
  for entry in "${COMPONENTS[@]}"; do
    [ "${entry%% *}" != "bridge-$b" ] || { found=1; break; }
  done
  [ "$found" = 1 ] || { echo "make-manifest.sh: missing bridge-$b (from KNOWN_BRIDGES)" >&2; exit 1; }
done

registry_digest() { # <repository:tag>
  local ref="$1" repo tag reg path url hdrs auth realm service scope token
  repo="${ref%:*}"; tag="${ref##*:}"
  case "${repo%%/*}" in
    *.*|*:*|localhost) reg="${repo%%/*}"; path="${repo#*/}" ;;
    *) reg=registry-1.docker.io; path="$repo"; case "$path" in */*) ;; *) path="library/$path" ;; esac ;;
  esac
  url="https://$reg/v2/$path/manifests/$tag"
  local accept=(-H "Accept: application/vnd.oci.image.index.v1+json"
                -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json"
                -H "Accept: application/vnd.oci.image.manifest.v1+json"
                -H "Accept: application/vnd.docker.distribution.manifest.v2+json")
  hdrs="$(curl -sI --suppress-connect-headers -m 20 "${accept[@]}" "$url" 2>/dev/null | tr -d '\r')" || return 1
  if echo "$hdrs" | head -1 | grep -q ' 401'; then
    auth="$(echo "$hdrs" | sed -n 's/^[Ww][Ww][Ww]-[Aa]uthenticate: *[Bb]earer *//p' | head -1)"
    realm="$(echo "$auth" | sed -n 's/.*realm="\([^"]*\)".*/\1/p')"
    service="$(echo "$auth" | sed -n 's/.*service="\([^"]*\)".*/\1/p')"
    scope="$(echo "$auth" | sed -n 's/.*scope="\([^"]*\)".*/\1/p')"
    [ -n "$realm" ] || return 1
    [ -n "$scope" ] || scope="repository:$path:pull"
    token="$(curl -s -m 20 -G "$realm" --data-urlencode "service=$service" --data-urlencode "scope=$scope" 2>/dev/null)" || return 1
    token="$(echo "$token" | sed -n 's/.*"token" *: *"\([^"]*\)".*/\1/p')"
    [ -n "$token" ] || return 1
    hdrs="$(curl -sI --suppress-connect-headers -m 20 "${accept[@]}" -H "Authorization: Bearer $token" "$url" 2>/dev/null | tr -d '\r')" || return 1
  fi
  echo "$hdrs" | head -1 | grep -q ' 200' || return 1
  echo "$hdrs" | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest: *\(sha256:[0-9a-f]\{64\}\).*/\1/p' | head -1 | grep .
}

resolve_digest() { # <repository:tag>
  local d
  if d="$(registry_digest "$1")"; then echo "$d"; return 0; fi
  if docker buildx imagetools inspect --help >/dev/null 2>&1; then
    d="$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "$1" 2>/dev/null || true)"
    case "$d" in sha256:*) echo "$d"; return 0 ;; esac
  fi
  echo "make-manifest.sh: could not resolve digest for $1" >&2
  return 1
}

generate() {
  local entry key ref digest
  cat <<EOF
# Eigenmatrix component manifest.
# release=$RELEASE
# Generated by test/make-manifest.sh. Each line is <key>=<repo>:<tag>@sha256:<digest>.
EOF
  for entry in "${COMPONENTS[@]}"; do
    key="${entry%% *}"
    ref="${entry#* }"
    digest="$(resolve_digest "$ref")"
    printf '%s=%s@%s\n' "$key" "$ref" "$digest"
  done
}

if [ "$write" = 1 ]; then
  umask 022
  tmp="$REPO/components.lock.tmp.$$"
  trap 'rm -f "$tmp"' EXIT
  generate > "$tmp"
  mv -f "$tmp" "$REPO/components.lock"
  trap - EXIT
  echo "wrote $REPO/components.lock (release $RELEASE)" >&2
else
  generate
fi
