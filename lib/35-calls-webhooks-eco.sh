# shellcheck shell=bash
# ------------------------------------------------------------ TURN relay ----

# This network's public IPv4 address, as services on the internet see it.
#
# One implementation for two places: the relay's wrapper run.sh (written into
# it by render_coturn; runs inside the coturn image under its POSIX sh, dash)
# and 'doctor' (lookup_public_address runs it with sh on this machine). It is
# also evaluated below, for mx_unusable_ipv4. So: POSIX sh only, no 'local'
# (its variables start with mx_), and only tools the coturn image has: dig,
# openssl, timeout, sed, awk, grep, tr, head. The image has no curl or wget,
# so HTTPS requests go through 'openssl s_client'.
#
# The sources, asked in this order until an address is confirmed:
#   cloudflare-https  https://one.one.one.one/cdn-cgi/trace   (Cloudflare)
#   amazon-https      https://checkip.amazonaws.com/          (Amazon)
#   ipify-https       https://api.ipify.org/                  (ipify)
#   opendns-dns       myip.opendns.com, asked of OpenDNS      (Cisco)
#   google-dns        o-o.myaddr.l.google.com TXT, of Google  (Google)
#   cloudflare-dns    whoami.cloudflare TXT CH, of 1.1.1.1     (Cloudflare)
#
# The rule: an address is confirmed when two sources run by different
# operators give it, at least one of them over HTTPS, and it is a public IPv4
# address. Why:
# - A network can intercept outgoing DNS (a router redirecting port 53 to
#   its own resolver is common). The DNS services are then never reached:
#   the interceptor, or the resolver it forwards to, asks on its own behalf,
#   and the answer is that resolver's address, not this network's. Two DNS
#   services can agree on that wrong address, because the same resolver
#   asked both. An HTTPS answer cannot be altered on the way: the certificate
#   is verified, and a request that does not reach the real service fails
#   instead of answering wrongly. So DNS answers alone never confirm an
#   address, they can only back an HTTPS one.
# - One service can be wrong or down, so one answer is never enough; a
#   second operator must agree. (Cloudflare over HTTPS and over DNS count as
#   one operator.)
# - HTTPS comes first because it is the trustworthy channel. The DNS
#   sources are only asked when the HTTPS ones have not settled it (one of
#   them down, or them disagreeing), so a normal check makes two requests.
# - The relay hands out IPv4 addresses only, so IPv6 answers do not count;
#   neither do private, carrier-grade NAT or reserved ones.
#
# mx_public_address prints one line per source asked ('answer <source>:
# <what it said>'), then either 'found <address>' and 'from <which sources
# agreed>', or 'note <why nothing was confirmed>'. It fails in the latter case.
MX_ADDRESS_CODE=""
read -r -d '' MX_ADDRESS_CODE <<'EOF' || true
MX_SOURCES='cloudflare-https amazon-https ipify-https opendns-dns google-dns cloudflare-dns'

# Why clients on the internet cannot reach this IPv4 address; prints nothing
# and fails for one they can.
mx_unusable_ipv4() {
  case "$1" in
    0.*|10.*|127.*|169.254.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*)
      echo "a private address, not reachable from the internet" ;;
    100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*)
      echo "in 100.64.0.0/10, carrier-grade NAT: the provider shares one public address among many customers and cannot forward ports to this network, so calls through the relay cannot work from the internet" ;;
    22[4-9].*|23[0-9].*|24[0-9].*|25[0-5].*)
      echo "a multicast or reserved address" ;;
    *) return 1 ;;
  esac
}

mx_is_ipv4() {
  printf '%s\n' "$1" | grep -Eqx '(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])){3}'
}

# The body of an HTTPS GET over IPv4 with the certificate verified for the
# host name; empty unless the reply is 200. <host> <path>
mx_https() {
  printf 'GET %s HTTP/1.0\r\nHost: %s\r\nUser-Agent: eigenmatrix\r\nConnection: close\r\n\r\n' "$2" "$1" \
    | timeout 8 openssl s_client -4 -quiet -verify_return_error -verify_hostname "$1" \
        -servername "$1" -connect "$1:443" 2>/dev/null \
    | tr -d '\r' | sed -n '1{/^HTTP\/1\.[01] 200/!q;}; 1,/^$/d; p'
}

# What one source says this network's address is (one line, or nothing).
mx_ask() {
  case "$1" in
    cloudflare-https) mx_https one.one.one.one /cdn-cgi/trace ;;
    amazon-https)     mx_https checkip.amazonaws.com / ;;
    ipify-https)      mx_https api.ipify.org / ;;
    opendns-dns)      dig +short +time=2 +tries=1 -4 @resolver1.opendns.com myip.opendns.com A ;;
    google-dns)       dig +short +time=2 +tries=1 -4 @ns1.google.com o-o.myaddr.l.google.com TXT ;;
    cloudflare-dns)   dig +short +time=2 +tries=1 -4 @1.1.1.1 whoami.cloudflare TXT CH ;;
  esac 2>/dev/null | tr -d '"' | sed 's/^ip=//' | grep -E '^[0-9A-Fa-f:.]+$' | head -n 1
}

mx_public_address() {
  mx_seen=''
  for mx_s in $MX_SOURCES; do
    mx_a="$(mx_ask "$mx_s")"
    if [ -z "$mx_a" ]; then
      echo "answer $mx_s: no answer"; continue
    elif ! mx_is_ipv4 "$mx_a"; then
      echo "answer $mx_s: $mx_a, not an IPv4 address (not counted)"; continue
    elif mx_why="$(mx_unusable_ipv4 "$mx_a")"; then
      echo "answer $mx_s: $mx_a, $mx_why (not counted)"; continue
    fi
    echo "answer $mx_s: $mx_a"
    mx_seen="$mx_seen$mx_a $mx_s
"
    # Only the address just given can have become confirmed.
    mx_by="$(printf '%s' "$mx_seen" | awk -v a="$mx_a" '
      $1 != a { next }
      { by = by (by == "" ? "" : " and ") $2; split($2, s, "-"); op[s[1]] = 1; if (s[2] == "https") tls = 1 }
      END { n = 0; for (o in op) n++; if (n >= 2 && tls) print by }')"
    if [ -n "$mx_by" ]; then
      echo "found $mx_a"
      echo "from $mx_by"
      return 0
    fi
  done
  mx_n="$(printf '%s' "$mx_seen" | grep -c .)"
  mx_d="$(printf '%s' "$mx_seen" | awk '{ print $1 }' | sort -u | grep -c .)"
  if [ "$mx_n" = 0 ]; then
    echo "note no service answered with a public IPv4 address: no internet access yet, outgoing HTTPS and DNS blocked, or a network without IPv4 (the relay hands out IPv4 addresses only)"
  elif [ "$mx_n" = 1 ]; then
    echo "note only one service answered with a public IPv4 address; it takes two, run by different operators"
  elif [ "$mx_d" = 1 ] && printf '%s' "$mx_seen" | grep -q -- '-https$'; then
    echo "note only one operator gave a public IPv4 address; it takes two"
  elif [ "$mx_d" = 1 ]; then
    echo "note no HTTPS service confirmed the address the DNS services gave; DNS answers alone are not believed, because a network that intercepts DNS makes them wrong (is outgoing HTTPS blocked?)"
  else
    echo "note the services disagree, and no address was given by two operators with one of them over HTTPS (a network that intercepts DNS makes the DNS answers wrong)"
  fi
  return 1
}
EOF
eval "$MX_ADDRESS_CODE"

# With the bundled relay on, the homeserver's TURN settings follow from it.
derive_turn() {
  [ "$ENABLE_COTURN" = true ] || return 0
  TURN_URIS="turn:$COTURN_HOST:$COTURN_PORT?transport=udp,turn:$COTURN_HOST:$COTURN_PORT?transport=tcp"
  TURN_SHARED_SECRET="$COTURN_SHARED_SECRET"
}

render_coturn() {
  local d="$DATA_DIR/coturn"
  if [ "$ENABLE_COTURN" != true ]; then svc_rm "$d/turnserver.conf" "$d/run.sh"; return 0; fi
  ensure_dir "$d"
  local a
  {
    cat <<EOF
# Generated by eigenmatrix from config.env. Edit config.env and run
# 'eigenmatrix up' instead of editing this file.

listening-port=$COTURN_PORT
# Media is relayed through this UDP range. It must match the ports forwarded
# on the router (and, with bridge networking, the ports Docker publishes).
min-port=$COTURN_MIN_PORT
max-port=$COTURN_MAX_PORT
EOF
    if [ "$COTURN_EXTERNAL_MODE" = address ]; then
      cat <<EOF
# The public address handed to clients. Behind a router doing address
# translation the relay cannot see this address itself.
external-ip=$COTURN_EXTERNAL_IP
EOF
    else
      cat <<'EOF'
# The public address handed to clients is found by the wrapper run.sh, which
# passes it as --external-ip, checks it again regularly and restarts the
# relay when it has changed (see compose.yaml).
EOF
    fi
    cat <<EOF

# Authentication: only short-lived credentials made by the homeserver from a
# shared secret are accepted. There are no user accounts. The secret is not
# in this file: the wrapper run.sh adds it, from /run/secrets, to the copy of
# this file the relay reads, which is in the container's memory only.
realm=$COTURN_HOST
use-auth-secret
# Add a checksum attribute to every message; WebRTC clients expect it.
fingerprint
# Nonces expire after 10 minutes, which limits replaying captured requests.
stale-nonce=600

# No TLS listener: no certificate is configured, and clients reach this relay
# on plain UDP and TCP (call media is encrypted end to end anyway).
no-tls

# Calls only need UDP relaying. TCP relaying (RFC 6062) would let the relay
# open TCP connections to arbitrary hosts on a client's behalf.
no-tcp-relay

# At most this many relayed sessions per credential, and in total.
user-quota=12
total-quota=1200

# Left at coturn's defaults, which are the safe choice: no admin console
# (CLI) and no web admin, no DTLS, no NAT behaviour discovery (RFC 5780, can
# amplify traffic), no old-style STUN replies, no version string in replies.
# Do not switch any of these on.

# Never relay to private, loopback, link-local or otherwise special address
# ranges: without this the relay would let anyone holding a call credential
# reach machines on this network.
no-multicast-peers
denied-peer-ip=0.0.0.0-0.255.255.255
denied-peer-ip=10.0.0.0-10.255.255.255
denied-peer-ip=100.64.0.0-100.127.255.255
denied-peer-ip=127.0.0.0-127.255.255.255
denied-peer-ip=169.254.0.0-169.254.255.255
denied-peer-ip=172.16.0.0-172.31.255.255
denied-peer-ip=192.0.0.0-192.0.0.255
denied-peer-ip=192.0.2.0-192.0.2.255
denied-peer-ip=192.88.99.0-192.88.99.255
denied-peer-ip=192.168.0.0-192.168.255.255
denied-peer-ip=198.18.0.0-198.19.255.255
denied-peer-ip=198.51.100.0-198.51.100.255
denied-peer-ip=203.0.113.0-203.0.113.255
denied-peer-ip=224.0.0.0-255.255.255.255
denied-peer-ip=::1
denied-peer-ip=::ffff:0.0.0.0-::ffff:255.255.255.255
denied-peer-ip=64:ff9b::-64:ff9b::ffff:ffff
denied-peer-ip=64:ff9b:1::-64:ff9b:1:ffff:ffff:ffff:ffff:ffff
denied-peer-ip=2001::-2001:1ff:ffff:ffff:ffff:ffff:ffff:ffff
denied-peer-ip=2002::-2002:ffff:ffff:ffff:ffff:ffff:ffff:ffff
denied-peer-ip=fc00::-fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff
denied-peer-ip=fe80::-febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff
EOF
    if [ -n "$COTURN_ALLOWED_PEER_IP" ]; then
      echo "# Exceptions from COTURN_ALLOWED_PEER_IP (checked before the denials above)."
      for a in $COTURN_ALLOWED_PEER_IP; do echo "allowed-peer-ip=$a"; done
    fi
    cat <<'EOF'

# Log to the container's output ('eigenmatrix logs coturn'), one line per event.
log-file=stdout
simple-log
# Keep runtime files inside the container's scratch space; it runs as an
# unprivileged user that cannot write to /var/run.
pidfile=/var/tmp/turnserver.pid
userdb=/var/tmp/turndb
EOF
  } | write_file "$d/turnserver.conf"

  # The relay starts through a small wrapper, run.sh. It adds the shared
  # secret to the relay's settings (coturn reads it from its config or its
  # command line only, never from a file of its own). With a given address it
  # then starts the relay; otherwise it finds the address (the public-address
  # lookup, or what the DNS name resolves to), starts the relay with it,
  # checks again every COTURN_ADDRESS_CHECK seconds and restarts the relay
  # when a new address has been seen twice in a row.
  {
    cat <<EOF
#!/bin/sh
# Generated by eigenmatrix from config.env; do not edit.
MODE='$COTURN_EXTERNAL_MODE'
NAME='$([ "$COTURN_EXTERNAL_MODE" != name ] || echo "$COTURN_EXTERNAL_IP")'
BRIDGE='$([ "$COTURN_NETWORK" = bridge ] && echo yes || echo no)'
EOF
    cat <<'EOF'

# The relay reads a copy of turnserver.conf with the shared secret added,
# made here in the container's memory (/var/tmp is a tmpfs) and readable by
# this user only: the secret is in no file on the host but the secrets
# folder, and on no command line (every user of the host can read those in
# its process list).
CONF="${TMPDIR:-/var/tmp}/turnserver.conf"
if ! ( umask 077 && secret="$(cat /run/secrets/turn_shared_secret)" && [ -n "$secret" ] \
       && { cat /etc/coturn/turnserver.conf && printf 'static-auth-secret=%s\n' "$secret"; } > "$CONF" ); then
  echo "eigenmatrix: could not write $CONF with the secret from /run/secrets/turn_shared_secret" >&2
  exit 1
fi

# With the address given (it is in turnserver.conf): start the relay. With
# bridge networking, allow its own container address as a peer: when both
# ends of a call use this relay, each one's peer is the other's relayed
# address, which the relay maps back to that address (a private one, denied
# in turnserver.conf). Only the relay itself listens there.
if [ "$MODE" = address ]; then
  set -- -c "$CONF" --log-file=stdout
  [ "$BRIDGE" != yes ] || set -- "$@" "--allowed-peer-ip=$(hostname -i | cut -d' ' -f1)"
  exec turnserver "$@"
fi
EOF
    if [ "$COTURN_EXTERNAL_MODE" != address ]; then
      cat <<'EOF'
INTERVAL="${ADDRESS_CHECK_INTERVAL:-60}"
RETRY=10
OUT="${TMPDIR:-/var/tmp}/eigenmatrix-lookup"

# --- The public-address lookup, shared with 'eigenmatrix doctor' ---
EOF
      printf '%s\n' "$MX_ADDRESS_CODE"
      cat <<'EOF'
# --- End of the shared lookup ---

# One look at the address. Prints 'found <address>' for each usable address,
# 'from <where it came from>', and 'note <text>' for what to log.
lookup() {
  if [ "$MODE" = name ]; then
    # Private and loopback answers (a local DNS override, for example) are
    # refused: clients on the internet could not reach them.
    for a in $(dig +short +time=3 +tries=2 A "$NAME" 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | sort); do
      if why="$(mx_unusable_ipv4 "$a")"; then
        echo "note $NAME resolves to $a, $why; ignoring it"
      else
        echo "found $a"
      fi
    done
    echo "from $NAME"
  else
    mx_public_address | sed 's/^answer /note   /'
  fi
}

# Runs lookup in the background and waits for it, so that a stop request is
# handled at once even while a lookup is waiting for an answer. Sets FOUND
# (the usable addresses, one per line) and FROM; fails when none is usable.
ask() {
  lookup > "$OUT" 2>/dev/null &
  lpid=$!
  wait "$lpid"
  lpid=""
  FOUND="$(sed -n 's/^found //p' "$OUT")"
  FROM="$(sed -n 's/^from //p' "$OUT")"
  [ -n "$FOUND" ]
}
notes() { sed -n 's/^note /eigenmatrix: /p' "$OUT" >&2; }

pid=""; lpid=""
trap '[ -z "$lpid" ] || kill "$lpid" 2>/dev/null; [ -z "$pid" ] || kill "$pid" 2>/dev/null; exit 0' TERM INT

if ! ( : > "$OUT" ) 2>/dev/null; then
  echo "eigenmatrix: cannot write $OUT (the container needs a writable /var/tmp)" >&2
  exit 1
fi

# Never start with an address that is not confirmed: wait for one.
until ask; do
  notes
  if [ "$MODE" = name ]; then
    echo "eigenmatrix: waiting for $NAME to resolve to a public address" >&2
  else
    echo "eigenmatrix: waiting for this network's public address to be confirmed; the relay starts once it is (next try in $RETRY seconds)" >&2
  fi
  sleep "$RETRY" & wait $!
done
notes
ip="$(echo "$FOUND" | head -n1)"; from="$FROM"

while :; do
  echo "eigenmatrix: starting the relay with public address $ip (from $from)"
  set -- -c "$CONF" --log-file=stdout "--external-ip=$ip"
  [ "$BRIDGE" != yes ] || set -- "$@" "--allowed-peer-ip=$(hostname -i | cut -d' ' -f1)"
  turnserver "$@" &
  pid=$!
  seen=""; changed=no
  while kill -0 "$pid" 2>/dev/null; do
    sleep "$INTERVAL" & wait $!
    # A failed or undecided check keeps the relay on the address it has.
    ask || continue
    # A name with several addresses: no change while ours is still listed.
    if echo "$FOUND" | grep -qxF "$ip"; then seen=""; continue; fi
    new="$(echo "$FOUND" | head -n1)"
    # Act on a new answer only once it has been seen twice in a row.
    if [ "$new" != "$seen" ]; then seen="$new"; continue; fi
    if [ "$MODE" = name ]; then
      echo "eigenmatrix: $NAME now resolves to $new (was $ip); restarting the relay"
    else
      notes
      echo "eigenmatrix: this network's public address is now $new (was $ip; confirmed on two checks in a row); restarting the relay"
    fi
    ip="$new"; from="$FROM"; changed=yes
    kill "$pid" 2>/dev/null
    break
  done
  wait "$pid" 2>/dev/null
  # The relay stopped on its own: leave, and let Docker restart the container.
  [ "$changed" = yes ] || exit 1
done
EOF
    fi
  } | write_file "$d/run.sh"
}

# The first 16 characters of a file's SHA-256 (svc_io for one in a service's
# folder: call it as 'x="$(file_digest ...)" || exit', as files_digest).
file_digest() {
  if [ -n "$PLAN_SHADOW" ]; then
    local sf; sf="$(plan_target "$1")"
    if [ -n "${PLAN_REMOVED[$1]:-}" ]; then return 0
    elif [ -f "$sf" ]; then sha256sum < "$sf" | cut -c1-16; return 0
    fi
  fi
  if svc_split "$1"; then svc_io sum "$1" || true; echo "${SVC_OUT:0:16}"; else sha256sum < "$1" | cut -c1-16; fi
}

compose_coturn() {
  cat <<EOF

  coturn:
    image: $COTURN_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      # Every file it reads at start: its config, its wrapper and its secret
      # (compose_labels).
      eigenmatrix.config: "$LABEL_COTURN"
    # The wrapper adds the secret to the relay's settings, then starts it with
    # its public address (render_coturn).
    entrypoint: ["/bin/sh", "/etc/coturn/run.sh"]
EOF
  if [ "$COTURN_EXTERNAL_MODE" != address ]; then
    cat <<EOF
    environment:
      ADDRESS_CHECK_INTERVAL: "$COTURN_ADDRESS_CHECK"
EOF
  fi
  service_secrets < <(echo "turn_shared_secret $SECRETS_DIR/turn_shared_secret")
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/coturn/turnserver.conf" /etc/coturn/turnserver.conf ro)
$(compose_bind "$DATA_DIR/coturn/run.sh" /etc/coturn/run.sh ro)
EOF
  compose_bounds coturn
  if [ "$COTURN_NETWORK" = host ]; then
    cat <<'EOF'
    network_mode: host
EOF
  else
    # Published on every address: clients on the internet connect directly.
    cat <<EOF
    ports:
      - "$COTURN_PORT:$COTURN_PORT/udp"
      - "$COTURN_PORT:$COTURN_PORT/tcp"
      - "$COTURN_MIN_PORT-$COTURN_MAX_PORT:$COTURN_MIN_PORT-$COTURN_MAX_PORT/udp"
EOF
  fi
}

# Send a STUN binding request and wait for a success reply. Plain bash, so it
# needs no tools: <udp|tcp> <host> <port>
stun_probe() {
  timeout 5 bash -c '
    exec 3<>"/dev/$0/$1/$2" || exit 1
    # type 0x0001 (binding request), length 0, magic cookie, 12-byte id
    printf "\x00\x01\x00\x00\x21\x12\xa4\x42eigenm-probe" >&3
    head -c 2 <&3 | od -An -tx1
  ' "$1" "$2" "$3" 2>/dev/null | tr -d ' \n' | grep -qx 0101
}

stun_answers() { # <host> <port>: which transports answer, for status lines
  local out="" p
  for p in udp tcp; do
    if stun_probe "$p" "$1" "$2"; then out="$out $p ok,"; else out="$out $p NO ANSWER,"; fi
  done
  out="${out%,}"; echo "${out# }"
}

# The running container of a service of this stack, if any: <service>
service_container() {
  command -v docker >/dev/null 2>&1 || return 0
  docker ps -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
    --filter "label=com.docker.compose.service=$1" 2>/dev/null | head -1 || true
}

# Which public address the running relay hands to clients, when the wrapper
# finds it (COTURN_EXTERNAL_IP=detect or a DNS name): from the wrapper's
# latest "starting the relay" log line, else from the relay's command line.
# Sets RELAY_STATE (stopped, waiting: no address confirmed yet, or running),
# RELAY_ADDR and RELAY_FROM (where the wrapper got it).
coturn_running_address() {
  RELAY_STATE=stopped; RELAY_ADDR=""; RELAY_FROM=""
  local id line
  id="$(service_container coturn)"; [ -n "$id" ] || return 0
  RELAY_STATE=running
  line="$(docker logs "$id" 2>&1 | grep -E '^eigenmatrix: (starting the relay with public address|waiting for) ' | tail -1)" || true
  case "$line" in
    "eigenmatrix: waiting for "*) RELAY_STATE=waiting; return 0 ;;
    *"starting the relay with public address "*)
      line="${line#*starting the relay with public address }"
      RELAY_ADDR="${line%% *}"
      line="${line#"$RELAY_ADDR"}"; line="${line# (}"; RELAY_FROM="${line%)}" ;;
  esac
  if [ -z "$RELAY_ADDR" ]; then
    RELAY_ADDR="$(docker top "$id" -o pid,args 2>/dev/null | grep -o -- '--external-ip=[0-9.]*' | tail -1 | cut -d= -f2)" || true
    [ -z "$RELAY_ADDR" ] || RELAY_FROM="the relay's command line"
  fi
}

status_coturn() {
  local addr="public address $COTURN_EXTERNAL_IP" follows
  echo "TURN relay              turn:$COTURN_HOST:$COTURN_PORT  ->  $(stun_answers 127.0.0.1 "$COTURN_PORT")"
  if [ "$COTURN_EXTERNAL_MODE" = address ]; then
    echo "                        relay ports $COTURN_RELAY_PORTS/udp, $COTURN_NETWORK networking, $addr"
    return 0
  fi
  echo "                        relay ports $COTURN_RELAY_PORTS/udp, $COTURN_NETWORK networking"
  follows="looked up and checked every ${COTURN_ADDRESS_CHECK}s"
  [ "$COTURN_EXTERNAL_MODE" != name ] || follows="follows $COTURN_EXTERNAL_IP, checked every ${COTURN_ADDRESS_CHECK}s"
  coturn_running_address
  case "$RELAY_STATE" in
    stopped) addr="public address $follows (relay not running)" ;;
    waiting) addr="NO public address confirmed yet: the relay is waiting ('./eigenmatrix logs coturn')" ;;
    *) if [ -n "$RELAY_ADDR" ]; then
         addr="public address $RELAY_ADDR (${RELAY_FROM:-source unknown}); $follows"
       else
         addr="public address $follows (could not tell which one the relay uses)"
       fi ;;
  esac
  echo "                        $addr"
}

resolve4() { getent ahostsv4 "$1" 2>/dev/null | head -1 | cut -d' ' -f1 || true; }

is_ipv4() { [[ "$1" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; }

# An address that clients on the internet cannot reach: private, loopback,
# link-local, carrier-grade NAT, multicast or reserved (mx_unusable_ipv4).
is_private_ipv4() { mx_unusable_ipv4 "$1" >/dev/null; }

# This network's public IPv4 address, by the same lookup the relay's wrapper
# uses with COTURN_EXTERNAL_IP=detect (MX_ADDRESS_CODE), run with sh as it is
# in the relay's image. Sets PUBLIC_LOOKUP (empty: not confirmed),
# PUBLIC_LOOKUP_FROM (which services agreed) and PUBLIC_LOOKUP_NOTES (what
# each service answered, and why nothing was confirmed).
PUBLIC_LOOKUP=""; PUBLIC_LOOKUP_FROM=""; PUBLIC_LOOKUP_NOTES=""; PUBLIC_LOOKUP_DONE=0
lookup_public_address() {
  [ "$PUBLIC_LOOKUP_DONE" = 0 ] || return 0
  PUBLIC_LOOKUP_DONE=1
  local out
  out="$(sh -c "$MX_ADDRESS_CODE"$'\n''mx_public_address' 2>/dev/null)" || true
  PUBLIC_LOOKUP="$(sed -n 's/^found //p' <<< "$out" | head -n1)"
  PUBLIC_LOOKUP_FROM="$(sed -n 's/^from //p' <<< "$out")"
  PUBLIC_LOOKUP_NOTES="$(sed -n 's/^answer //p; s/^note //p' <<< "$out")"
}

# The running media server's container, if any.
livekit_container() { service_container livekit; }

# The public address the media server found itself when it started (STUN),
# from its "using external IPs" log line: entries are "public/local". Empty
# when it is not running, its log no longer has that line, or the address
# found is not a public one.
livekit_logged_address() {
  local id a
  id="$(livekit_container)"; [ -n "$id" ] || return 0
  a="$(docker logs "$id" 2>&1 | grep 'using external IPs' | tail -1 \
       | sed -n 's/.*"ips": *\["\([0-9.]*\)[/"].*/\1/p')" || true
  if is_ipv4 "$a" && ! is_private_ipv4 "$a"; then echo "$a"; fi
}

# The address the media server announces to clients for its media ports, and
# where that came from: CALLS_PUBLIC_IP, else what the media server found
# when it started, else (with lookup=lookup) this network's public address.
# Never CALLS_HOST, which may point at a CDN. Sets MEDIA_ADDR, MEDIA_SRC.
calls_media_address() { # [lookup]
  MEDIA_ADDR=""; MEDIA_SRC=""
  if [ -n "$CALLS_PUBLIC_IP" ]; then
    MEDIA_ADDR="$CALLS_PUBLIC_IP"; MEDIA_SRC="CALLS_PUBLIC_IP"; return 0
  fi
  MEDIA_ADDR="$(livekit_logged_address)"
  if [ -n "$MEDIA_ADDR" ]; then MEDIA_SRC="found by the media server at start, from its log"; return 0; fi
  [ "${1:-}" = lookup ] || return 0
  lookup_public_address
  if [ -n "$PUBLIC_LOOKUP" ]; then MEDIA_ADDR="$PUBLIC_LOOKUP"; MEDIA_SRC="public-address lookup"; fi
}

# Open a TCP connection: <host> <port>. Prints why it failed.
tcp_connect() {
  local err rc=0
  err="$(timeout 5 bash -c 'exec 3<>"/dev/tcp/$0/$1"' "$1" "$2" 2>&1)" || rc=$?
  [ "$rc" != 0 ] || return 0
  case "$rc:$err" in
    124:*)            echo "no answer within 5 seconds (timeout)" ;;
    *[Rr]efused*)     echo "connection refused" ;;
    *"No route"*)     echo "no route to host" ;;
    *[Uu]nreachable*) echo "network unreachable" ;;
    *)                echo "connection failed" ;;
  esac
  return 1
}

# Whether the running relay hands out the address it should, when the
# wrapper finds it: <this network's public address now, or empty> <where from>
doctor_coturn_address() { # adds to cmd_doctor's ok/bad counters
  local why lines=() l
  if [ "$COTURN_EXTERNAL_MODE" = detect ] && [ -z "$1" ]; then
    lines=("could not confirm this network's public address from this machine. The"
      "lookup takes two services run by different operators to give the same"
      "public IPv4 address, at least one of them over HTTPS (docs/turn.md):")
    while IFS= read -r l; do lines+=("  $l"); done <<< "$PUBLIC_LOOKUP_NOTES"
    ck hint relay-public-address "${lines[@]}"
  fi
  coturn_running_address
  case "$RELAY_STATE" in
    stopped)
      ck FAIL relay-address "the relay is not running ('./eigenmatrix up' starts it)"; return 0 ;;
    waiting)
      lines=("the relay has not started: it is waiting for its public address to be confirmed")
      [ -z "$1" ] || lines+=("(this machine finds $1; can the relay's container reach the internet?).")
      ck FAIL relay-address "${lines[@]}" "'./eigenmatrix logs coturn' shows what each lookup answered"; return 0 ;;
  esac
  if [ -z "$RELAY_ADDR" ]; then
    echo "  (could not tell which public address the relay was started with)"
  elif why="$(mx_unusable_ipv4 "$RELAY_ADDR")"; then
    ck FAIL relay-address "the relay hands out $RELAY_ADDR, $why"
  elif [ -z "$1" ] || [ "$1" = "$RELAY_ADDR" ] || { [ "$COTURN_EXTERNAL_MODE" = name ] \
         && getent ahostsv4 "$COTURN_EXTERNAL_IP" 2>/dev/null | cut -d' ' -f1 | grep -qxF "$RELAY_ADDR"; }; then
    ck ok relay-address "relay hands out public address $RELAY_ADDR (${RELAY_FROM:-source unknown})"
  else
    ck FAIL relay-address "relay hands out $RELAY_ADDR (${RELAY_FROM:-source unknown})," \
      "but this network's public address is now $1 ($2)." \
      "The relay switches by itself once it has seen the new address on two checks" \
      "in a row, $COTURN_ADDRESS_CHECK seconds apart; if this persists, see './eigenmatrix logs coturn'"
  fi
}

doctor_coturn() { # adds to cmd_doctor's ok/bad counters
  local addr p public="" from=""
  CK_SECTION=relay
  echo
  echo "Checking the TURN relay at $COTURN_HOST:$COTURN_PORT from this machine:"
  if [ "$COTURN_EXTERNAL_MODE" = name ]; then
    public="$(resolve4 "$COTURN_EXTERNAL_IP")"; from="what COTURN_EXTERNAL_IP=$COTURN_EXTERNAL_IP resolves to"
  elif [ "$COTURN_EXTERNAL_MODE" = detect ]; then
    lookup_public_address; public="$PUBLIC_LOOKUP"; from="public-address lookup: $PUBLIC_LOOKUP_FROM agree"
  fi
  [ "$COTURN_EXTERNAL_MODE" = address ] || doctor_coturn_address "$public" "$from"
  addr="$(resolve4 "$COTURN_HOST")"
  if [ -n "$addr" ]; then
    ck ok relay-dns "$COTURN_HOST resolves to $addr"
  else
    ck FAIL relay-dns "$COTURN_HOST does not resolve to an IPv4 address"
    return 0
  fi
  if [ "$COTURN_EXTERNAL_MODE" = address ] && [ "${COTURN_EXTERNAL_IP%%/*}" != "$addr" ]; then
    ck FAIL relay-dns-direct "COTURN_EXTERNAL_IP is ${COTURN_EXTERNAL_IP%%/*} but the name resolves to $addr (proxied by a CDN, or out of date?)"
  elif [ "$COTURN_EXTERNAL_MODE" != address ]; then
    # The relay's name must point straight at this network. Without a list
    # of CDN providers, the sign of a proxied name is that it resolves to
    # something other than this network's public address.
    if [ -z "$public" ]; then
      echo "  (could not determine this network's public address to compare $COTURN_HOST with)"
    elif is_private_ipv4 "$addr"; then
      ck hint relay-dns-direct "$COTURN_HOST resolves to $addr, a private address, here (a local DNS entry?);" \
        "the checks below then go to the relay directly, not through the port forward"
    elif [ "$public" != "$addr" ]; then
      ck hint relay-dns-direct "$COTURN_HOST resolves to $addr, but this network's public address" \
        "appears to be $public ($from)." \
        "If the name is proxied by a CDN, set it to DNS only: the relay's UDP" \
        "and TCP cannot pass through a CDN (docs/turn.md)"
    fi
  fi
  if stun_probe udp "$COTURN_HOST" "$COTURN_PORT"; then ck ok relay-udp "relay answers on udp port $COTURN_PORT"
  else ck FAIL relay-udp "relay does not answer on udp port $COTURN_PORT"; fi
  if stun_probe tcp "$COTURN_HOST" "$COTURN_PORT"; then ck ok relay-tcp "relay answers on tcp port $COTURN_PORT"
  else ck FAIL relay-tcp "relay does not answer on tcp port $COTURN_PORT"; fi
  ck note relay-loopback "from inside your own network these checks rely on the router" \
    "looping its public address back; the real test is a call from" \
    "a phone on mobile data (docs/turn.md)"
}

doctor_calls() { # adds to cmd_doctor's ok/bad counters; uses its check()
  CK_SECTION=calls
  echo
  echo "Checking calls through https://$CALLS_HOST from this machine:"
  check calls-lookup "client lookup file names the call service" "https://$MATRIX_SERVER_NAME/.well-known/matrix/client" "$(calls_jwt_url)"
  if [ "$(http_code "$(calls_jwt_url)/healthz")" = 200 ]; then
    ck ok calls-authorisation "call authorisation service answers"
  else
    ck FAIL calls-authorisation "call authorisation service answers  ($(calls_jwt_url)/healthz)"
  fi
  check calls-media-server "call media server answers"                 "https://$CALLS_HOST/livekit/sfu/" "OK"
  check calls-offered "homeserver offers the call service"        "https://$MATRIX_HOMESERVER_HOST/_matrix/client/versions" "org.matrix.msc4143"
  local host_addr why rc=0
  host_addr="$(resolve4 "$CALLS_HOST")"
  if [ -z "$host_addr" ]; then
    ck FAIL calls-dns "$CALLS_HOST does not resolve to an IPv4 address from this machine. A record" \
      "created recently may still be cached as missing here; see" \
      "docs/troubleshooting.md#a-name-does-not-resolve"
  fi
  if [ -n "$CALLS_PROXY_ADDRESS" ]; then
    ck note calls-proxy-address "CALLS_PROXY_ADDRESS=$CALLS_PROXY_ADDRESS is set: the call authorisation service reaches" \
      "$CALLS_HOST, $MATRIX_SERVER_NAME and $MATRIX_HOMESERVER_HOST at that address" \
      "instead of through DNS. The checks here use DNS, as clients do"
  fi

  # The media ports are reached at the address the media server announces,
  # never through CALLS_HOST, which may be proxied by a CDN.
  calls_media_address lookup
  if [ -z "$MEDIA_ADDR" ]; then
    ck skip calls-media-tcp "media port $CALLS_TCP_PORT/TCP not checked: could not determine the public address the" \
      "media server announces (CALLS_PUBLIC_IP is empty, the media server's log names" \
      "none, and the public-address lookup failed or its answers disagreed)"
  else
    if why="$(tcp_connect "$MEDIA_ADDR" "$CALLS_TCP_PORT")"; then
      ck ok calls-media-tcp "media port $CALLS_TCP_PORT/TCP accepts connections at $MEDIA_ADDR ($MEDIA_SRC)"
    else
      ck FAIL calls-media-tcp "media port $CALLS_TCP_PORT/TCP at $MEDIA_ADDR ($MEDIA_SRC): $why"
    fi
    if is_private_ipv4 "$MEDIA_ADDR"; then
      ck hint calls-media-address "$MEDIA_ADDR is a private address: only devices inside your network can reach" \
        "it. For calls from the internet, CALLS_PUBLIC_IP must be your public address"
    elif [ -n "$why" ]; then
      ck note calls-media-loopback "this machine reaches its own public address only if the router passes" \
        "connections to it back inside (NAT loopback). Without that, this check" \
        "fails even when the forward works; then test from outside your network"
    fi
    if [ -n "$host_addr" ] && [ "$host_addr" != "$MEDIA_ADDR" ]; then
      ck note calls-dns-direct "$CALLS_HOST resolves to $host_addr, not $MEDIA_ADDR (a CDN or a local DNS entry;" \
        "fine for that name, which carries HTTPS only)"
    elif [ -n "$host_addr" ]; then
      # DNS only, straight at this network. If the proxy's certificate is one
      # only a CDN trusts, clients reject it: the name has to be proxied.
      curl -s -m 10 -o /dev/null "https://$CALLS_HOST/livekit/sfu/" 2>/dev/null || rc=$?
      if [ "$rc" = 60 ]; then
        ck hint calls-dns-direct "$CALLS_HOST points straight at $MEDIA_ADDR and its certificate is not trusted:" \
          "with a certificate only your CDN trusts (an origin certificate), the name" \
          "probably needs to be proxied by the CDN (docs/setup.md, \"Behind Cloudflare" \
          "or another CDN\")"
      fi
    fi
    if [ "$MEDIA_SRC" != "public-address lookup" ] && [ -z "$CALLS_PUBLIC_IP" ]; then
      lookup_public_address
      if [ -n "$PUBLIC_LOOKUP" ] && [ "$PUBLIC_LOOKUP" != "$MEDIA_ADDR" ]; then
        ck hint calls-media-address-changed "the media server found $MEDIA_ADDR when it started, but this network's public" \
          "address now appears to be $PUBLIC_LOOKUP; if it changed, './eigenmatrix restart livekit'"
      fi
    fi
  fi
  doctor_calls_udp
}

# Whether call participants reached the media server over UDP. Nothing can
# probe the UDP port from here (it answers only inside a call), but the media
# server logs each participant's connection type and selected address pair.
doctor_calls_udp() {
  local id lines udp=0 udp_out=0 tcp=0 l r
  id="$(livekit_container)"
  [ -z "$id" ] || lines="$(docker logs "$id" 2>&1 | grep '"connectionType"' | grep 'participant active')" || true
  if [ -z "${lines:-}" ]; then
    echo "  (the UDP media port $CALLS_UDP_PORT cannot be probed from here; after a call, doctor reads"
    echo "   from the media server's log how participants connected; see docs/calls.md)"
    return 0
  fi
  while IFS= read -r l; do
    case "$l" in
      *'"connectionType": "udp"'*)
        udp=$((udp+1))
        # The participant's side of the pair in use; a private address, or
        # this network's own public one, means it was inside the network.
        r="$(echo "$l" | sed -n 's/.*\[remote\]\[selected:[^"]* udp[46]* [a-z]* \([0-9.]*\):[0-9]*.*/\1/p')"
        if is_ipv4 "$r" && ! is_private_ipv4 "$r" && [ "$r" != "${MEDIA_ADDR:-}" ]; then udp_out=$((udp_out+1)); fi ;;
      *'"connectionType": "tcp"'*) tcp=$((tcp+1)) ;;
    esac
  done <<< "$lines"
  if [ "$udp_out" -gt 0 ]; then
    ck ok calls-media-udp "media port $CALLS_UDP_PORT/UDP: $udp_out participant(s) from outside your network connected over UDP" \
      "since the media server started (from its log)"
  elif [ "$udp" -gt 0 ]; then
    ck note calls-media-udp "media port $CALLS_UDP_PORT/UDP: $udp participant(s) connected over UDP since the media server" \
      "started, all from inside your network; that does not test the forward"
  else
    ck note calls-media-udp "media port $CALLS_UDP_PORT/UDP: no participant connected over UDP since the media server" \
      "started ($tcp over TCP): the UDP forward may be missing, or their networks block UDP"
  fi
}

# ----------------------------------------------------------------- calls ----
#
# Group calls and Element X calls use MatrixRTC with a LiveKit media server
# (SFU). Three services run when ENABLE_CALLS=true:
#   livekit    the media server; media flows directly to it on CALLS_TCP_PORT
#              and CALLS_UDP_PORT, which the operator forwards on the router
#   lk-jwt     the MatrixRTC authorisation service: hands out LiveKit tokens
#              to users of this homeserver. Runs as an application service,
#              so Synapse also proxies /_matrix/client/v1/rtc/livekit to it.
#   rtc-proxy  a small nginx that puts both behind one port (CALLS_PORT, on
#              edge), so the reverse proxy needs one host entry:
#              https://CALLS_HOST
#              /livekit/sfu/  -> livekit: the signalling WebSocket, and the
#                                room API for lk-jwt (with the key)
#              /livekit/jwt/  -> lk-jwt: the endpoints clients use only

calls_sfu_url() { echo "wss://$CALLS_HOST/livekit/sfu"; }
calls_jwt_url() { echo "https://$CALLS_HOST/livekit/jwt"; }

CALLS_REGISTRATION=matrix-rtc.yaml

synapse_calls_config() {
  cat <<EOF

# Calls (MatrixRTC with LiveKit). See docs/calls.md.
experimental_features:
  # Room summaries, used to join calls in rooms one is not in yet (older
  # Synapse releases only; newer ones have it built in)
  msc3266_enabled: true
  # MatrixRTC: the transports endpoint clients use to find the media server
  msc4143_enabled: true
  # state_after in sync, so clients track call membership reliably (older
  # Synapse releases only; newer ones have it built in)
  msc4222_enabled: true
  # Lets the authorisation service check room membership without joining
  msc4502_enabled: true
  # Proxies /rtc/livekit on the client and federation APIs to that service
  msc4512_enabled: true

# Delayed events (MSC4140): a call membership is ended automatically when a
# client disappears, so calls do not get stuck.
max_event_delay_duration: 24h

rc_message:
  # At least the end-to-end key sharing rate of a call, with headroom
  per_second: 0.5
  burst_count: 30

rc_delayed_event_mgmt:
  # At least the call heartbeat rate (every 5 seconds), with headroom
  per_second: 1
  burst_count: 20

matrix_rtc:
  transports:
    - type: livekit
      url: "$(calls_sfu_url)"
      livekit_service_url: "$(calls_jwt_url)"
    - type: m.livekit
      url: "$(calls_sfu_url)"
EOF
}

# The call service's user namespace: the local users it may act as. It acts
# as a user in that user's call only, but the homeserver lets its token act
# as any user the namespace matches, through every API a user has (the admin
# API too, for a server admin with AUTH=synapse). So it leaves out what never
# joins a call: eigenmatrix's own account (EIGENMATRIX_ADMIN_USER), the
# accounts of every other application service (each registration's sender
# and user namespace: every registration the homeserver loads, one put there
# by hand too, and the bridges switched off), and the webhook service's bot
# whether it is switched on or not (the accounts stay). Human server admins
# are not left out: anyone may start a call.
#
# The registrations are read, and the pattern made and checked, by
# calls_namespace_py in a container of the Synapse image without a network,
# with the YAML reader and the regular expressions Synapse uses itself. Its
# input is on standard input (the registrations hold tokens), each one as
# '<length of its name> <length of its content>', a newline, its name and
# its content (lengths in bytes). It prints 'ok <pattern>', or
# 'refused <name>' and a line saying why and what to change.
calls_namespace_py() {
  cat <<'PY'
import sys, re, yaml
try:
    import re._parser as sre
except ImportError:
    import sre_parse as sre

admin, server = sys.argv[1], sys.argv[2]
data = sys.stdin.buffer.read()
regs, pos = [], 0
while pos < len(data):
    nl = data.index(b"\n", pos)
    a, b = (int(n) for n in data[pos:nl].split())
    pos = nl + 1
    regs.append((data[pos:pos + a].decode("utf-8", "replace"), data[pos + a:pos + a + b]))
    pos += a + b

def refuse(name, why):
    print("refused %s" % name)
    print(why)
    sys.exit(0)

def backrefs(p):
    # A reference to a group by number or name (\1, (?P=n), (?(1)...)).
    if isinstance(p, sre.SubPattern):
        for op, av in p.data:
            if str(op) in ("GROUPREF", "GROUPREF_EXISTS") or backrefs(av):
                return True
    elif isinstance(p, (list, tuple)):
        return any(backrefs(x) for x in p)
    return False

srv = re.escape(server)
probe = "@=eigenmatrix-calls-check=:" + server
parts = ["@%s:%s$" % (re.escape(admin), srv), "@hookshot:%s$" % srv]
for name, content in regs:
    try:
        d = yaml.safe_load(content)
    except yaml.YAMLError as e:
        refuse(name, "it is not valid YAML (%s)" % " ".join(str(e).split()))
    if not isinstance(d, dict):
        refuse(name, "it is not a registration (a YAML mapping)")
    sender = d.get("sender_localpart")
    if not isinstance(sender, str) or not sender:
        refuse(name, "it has no sender_localpart")
    parts.append("@%s:%s$" % (re.escape(sender), srv))
    ns = d.get("namespaces")
    users = ns.get("users") if isinstance(ns, dict) else None
    if ns is not None and not isinstance(ns, dict) or users is not None and not isinstance(users, list):
        refuse(name, "its namespaces are not a mapping with a list of users")
    for u in users or []:
        rx = u.get("regex") if isinstance(u, dict) else None
        if not isinstance(rx, str):
            refuse(name, "an entry of its user namespace has no regex")
        try:
            c = re.compile(rx)
            parsed = sre.parse(rx)
        except re.error as e:
            refuse(name, "its user namespace %r is not a regular expression (%s)" % (rx, e))
        if c.flags & ~re.UNICODE:
            refuse(name, "its user namespace %r sets flags for the whole pattern ((?i) and the like), which eigenmatrix cannot "
                         "combine with the others; write them for a part of it instead, (?i:...)" % rx)
        if c.groupindex or backrefs(parsed):
            refuse(name, "its user namespace %r has a named group or refers back to a group, which eigenmatrix cannot "
                         "combine with the others; write it without" % rx)
        if c.match("") or c.match(probe):
            refuse(name, "its user namespace %r matches every account of this server (even a made-up one, %s), which would leave "
                         "the call service none; make it match only that service's own accounts" % (rx, probe))
        parts.append(rx)
pattern = "^(?!%s)@[^:]+:%s$" % ("|".join("(?:%s)" % p for p in parts), srv)
c = re.compile(pattern)
if not c.match(probe) or c.match("@%s:%s" % (admin, server)):
    print("refused (the pattern)")
    print("internal error: the pattern does not work: %s" % pattern)
    sys.exit(0)
print("ok " + pattern)
PY
}

# One input of calls_namespace_py: <name> <content> on standard output.
calls_namespace_item() {
  local LC_ALL=C
  printf '%s %s\n%s%s' "${#1}" "${#2}" "$1" "$2"
}

# The registrations of this server as input for calls_namespace_py: every one
# the homeserver loads but the call service's own, and those of the bridges
# switched off. Double puppeting's is given as its own user only: its
# namespace is people's accounts, which the call service acts for too.
calls_namespace_input() {
  local f sf name reg
  while IFS= read -r f; do
    [ "${f##*/}" != "$CALLS_REGISTRATION" ] || continue
    if [ "${f##*/}" = "$DOUBLE_PUPPET_REGISTRATION" ]; then calls_namespace_item "$f" "sender_localpart: $DOUBLE_PUPPET_SENDER"; continue; fi
    sf="$(plan_src "$f")" || die "cannot read $f"
    reg="$(cat -- "$sf")" || die "cannot read $f"
    calls_namespace_item "$f" "$reg"
  done < <(synapse_registrations)
  for name in $(bridge_folders); do
    f="$(bridge_dir "$name")/registration.yaml.disabled"
    if ! svc_test "$(bridge_dir "$name")/registration.yaml" && svc_read "$f" reg; then
      calls_namespace_item "$f" "$reg"
    fi
  done
}

# The same from the registrations in a restore's staging folder (the layouts
# of every backup format), named by their place in the archive.
restore_namespace_input() { # <staging folder>
  local f d
  for f in "$1"/secrets/appservices/*.yaml "$1"/synapse/appservices/*.yaml; do
    [ -f "$f" ] && [ "${f##*/}" != "$CALLS_REGISTRATION" ] || continue
    if [ "${f##*/}" = "$DOUBLE_PUPPET_REGISTRATION" ]; then calls_namespace_item "the archive's ${f#"$1"/}" "sender_localpart: $DOUBLE_PUPPET_SENDER"; continue; fi
    calls_namespace_item "the archive's ${f#"$1"/}" "$(cat -- "$f")"
  done
  for d in "$1"/secrets/bridges/*/ "$1"/bridges/*/; do
    [ ! -f "$d/registration.yaml" ] && [ -f "$d/registration.yaml.disabled" ] || continue
    calls_namespace_item "the archive's ${d#"$1"/}registration.yaml.disabled" "$(cat -- "$d/registration.yaml.disabled")"
  done
}

# The pattern for the input on standard input (calls_namespace_input), in
# CALLS_USERS_RE; on a refusal, eigenmatrix stops, naming the registration
# (and saying <what then>, if given).
CALLS_USERS_RE=""
calls_namespace_check() { # [<what then>]
  local out why then="${1:-, then run this again}" img="$SYNAPSE_IMAGE"
  if [ -n "$PLAN_SHADOW" ] && ! docker image inspect "$img" >/dev/null 2>&1; then
    local run_img=""
    run_img="$(docker ps -a --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" --filter "label=com.docker.compose.service=synapse" --format '{{.Image}}' 2>/dev/null | head -n 1 || true)"
    if [ -n "$run_img" ] && docker image inspect "$run_img" >/dev/null 2>&1; then
      warn "$img is not pulled locally yet; checking call service namespace with the running Synapse image ($run_img)"
      img="$run_img"
    else
      die "$img is not pulled locally and cannot check call service namespace without pulling; pull it or run 'eigenmatrix up'"
    fi
  fi
  out="$(oneoff "$img" -i --network none --user "$RUN_UID:$RUN_GID" --label eigenmatrix.task=calls-namespace \
    --entrypoint python -- -c "$(calls_namespace_py)" "$EIGENMATRIX_ADMIN_USER" "$MATRIX_SERVER_NAME")" \
    || die "could not work out the call service's user namespace with $img"
  case "$out" in
    "ok "*) CALLS_USERS_RE="${out#ok }" ;;
    "refused "*)
      why="${out#*$'\n'}"; out="${out%%$'\n'*}"
      die "the call service's registration leaves out the accounts of every other application service, and cannot for ${out#refused }: $why. Change or remove that registration$then" ;;
    *) die "could not work out the call service's user namespace with $SYNAPSE_IMAGE: $out" ;;
  esac
}

render_calls() {
  local d="$DATA_DIR/calls" reg="$SECRETS_DIR/appservices/$CALLS_REGISTRATION"
  if [ "$ENABLE_CALLS" != true ]; then
    # Generated files only; the generated secrets stay in SECRETS_DIR.
    plan_rm "$reg" "$d/livekit.yaml" "$d/rtc-proxy.conf" "$d/.instructions-shown"
    [ -n "$PLAN_SHADOW" ] || rmdir "$d" 2>/dev/null || true
    return 0
  fi
  ensure_dir "$d"

  # The authorisation service as an application service: it acts for the
  # local users in a call (it restarts and sends their delayed leave events,
  # with the user_id parameter), looks up room memberships (a scope, no
  # user), receives no events, and Synapse proxies the rtc/livekit API paths
  # to it. Its user namespace (calls_namespace_py) is every local user but
  # eigenmatrix's own account and the accounts of the other application
  # services. The registration holds the two tokens (Synapse reads
  # them from it and nowhere else), so it is in the secrets folder; the
  # service reads the same file (LIVEKIT_AS_REGISTRATION_FILE).
  # The namespace is worked out again only when what it is made of changed:
  # the registration keeps a digest of that (with DIGEST_KEY: the input holds
  # tokens) beside it, so an 'up' with nothing changed starts no container.
  local q="'" users_re="" input sum
  input="$(calls_namespace_input && echo .)" || exit
  input="${input%.}"
  [ -n "$DIGEST_KEY" ] || die "internal error: no DIGEST_KEY for the call service's user namespace"
  sum="$({ printf '%s\n' "$DIGEST_KEY" "$EIGENMATRIX_ADMIN_USER" "$MATRIX_SERVER_NAME"; calls_namespace_py; printf '%s' "$input"; } | sha256sum | cut -c1-64)"
  if [ -f "$reg" ] && [ "$(sed -n 's/^# user namespace of: //p' "$reg")" = "$sum" ]; then
    users_re="$(sed -n "s/^      regex: '\\(.*\\)'\$/\\1/p" "$reg")"
  fi
  if [ -z "$users_re" ]; then
    calls_namespace_check < <(printf '%s' "$input")
    users_re="${CALLS_USERS_RE//$q/$q$q}"   # a YAML single-quoted string
  fi
  write_file "$reg" <<EOF
# Generated by eigenmatrix (ENABLE_CALLS=true). Do not edit.
# user namespace of: $sum
id: matrix-rtc-authorisation
as_token: "$CALLS_AS_TOKEN"
hs_token: "$CALLS_HS_TOKEN"
sender_localpart: _matrix_rtc
url: null
rate_limited: false
namespaces:
  users:
    - exclusive: false
      regex: '$users_re'
io.element.msc4502.scopes:
  - "urn:matrix:client:io.element.msc4502:rooms:is_joined"
io.element.msc4512.proxy_prefix: rtc/livekit
io.element.msc4512.proxy_url: "http://lk-jwt:8080"
EOF

  {
    cat <<EOF
# Generated by eigenmatrix from config.env. Do not edit.
# The API key and its secret are in the key file, from the secrets folder.
# (webhook.api_key below is the key's name, not its secret: every access
# token a client gets names it.)
port: 7880
key_file: /run/secrets/livekit_keys
logging:
  level: info
rtc:
  tcp_port: $CALLS_TCP_PORT
  udp_port: $CALLS_UDP_PORT
EOF
    if [ -n "$CALLS_PUBLIC_IP" ]; then
      cat <<EOF
  use_external_ip: false
  node_ip: "$CALLS_PUBLIC_IP"
EOF
    else
      # Learn the public address via STUN at start. The self-check that
      # follows needs the router's port forward and NAT loopback, which many
      # home routers lack, and the forward may not exist yet: skip it.
      cat <<'EOF'
  use_external_ip: true
  skip_external_ip_validation: true
EOF
    fi
    cat <<EOF
turn:
  enabled: false
room:
  # Only the authorisation service creates rooms, and only for local users.
  auto_create: false
webhook:
  api_key: "$LIVEKIT_API_KEY"
  urls:
    - http://lk-jwt:8080/sfu_webhook
EOF
  } | write_file "$d/livekit.yaml"

  nginx_write "$d/rtc-proxy.conf" <<'EOF'
# Generated by eigenmatrix. Do not edit.
map $http_upgrade $connection_upgrade { default upgrade; '' close; }

server {
  listen 8080;
  server_name _;
  # Docker's resolver, so this starts even before the services it fronts.
  resolver 127.0.0.11 valid=10s ipv6=off;
  set $livekit http://livekit:7880;
  set $lk_jwt  http://lk-jwt:8080;

  proxy_http_version 1.1;
  proxy_set_header Host $host;
  # edge's values, passed on as they are: the client's address, the one edge
  # believes, and HTTPS.
  proxy_set_header X-Forwarded-For $http_x_forwarded_for;
  proxy_set_header X-Forwarded-Proto $http_x_forwarded_proto;
  proxy_set_header X-Real-IP $http_x_real_ip;

  # The authorisation service: only the endpoints clients use.
  location ~ ^/livekit/jwt(/(sfu/get|get_token|delegate_delayed_leave|healthz))$ {
    proxy_pass $lk_jwt$1;
  }
  location /livekit/jwt/ { return 404; }
  location /livekit/sfu/ { return 404; }

  # LiveKit: only what clients use, the signalling WebSocket and the check a
  # client makes when it fails (/rtc, /rtc/v1, each with /validate); its room
  # API, which the authorisation service reaches at the public address
  # (LIVEKIT_URL is its only one), with the key; and its health answer at /
  # (for 'eigenmatrix doctor'). Its other server APIs (egress, ingress, SIP,
  # agent dispatch), WHIP and the agents' WebSocket are not public.
  location ~ ^/livekit/sfu(/rtc(/v1)?(/validate)?|/twirp/livekit\.RoomService/[A-Za-z]+|/)$ {
    rewrite ^/livekit/sfu(/.*)$ $1 break;
    proxy_pass $livekit;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;
    proxy_buffering off;
    proxy_read_timeout 120s;
    proxy_send_timeout 120s;
  }

  location = /healthz { access_log off; return 200 "ok\n"; }
  location / { return 404; }
}
EOF
}

compose_calls() {
  local h extra_hosts=""
  if [ -n "$CALLS_PROXY_ADDRESS" ]; then
    # For routers without NAT loopback: reach the public names through the
    # reverse proxy directly.
    extra_hosts="    extra_hosts:"
    for h in $(printf '%s\n' "$CALLS_HOST" "$MATRIX_SERVER_NAME" "$MATRIX_HOMESERVER_HOST" | sort -u); do
      extra_hosts="$extra_hosts
      - \"$h:$CALLS_PROXY_ADDRESS\""
    done
  fi
  cat <<EOF

  livekit:
    image: $LIVEKIT_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    command: ["--config", "/etc/livekit.yaml"]
    labels:
      eigenmatrix.config: "$LABEL_LIVEKIT"
EOF
  service_secrets < <(echo "livekit_keys $SECRETS_DIR/livekit_keys.yaml")
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/calls/livekit.yaml" /etc/livekit.yaml ro)
    ports:
      # Media goes straight to these, from the internet: forward both on the
      # router. The host and container port must be the same number.
      - "$CALLS_TCP_PORT:$CALLS_TCP_PORT/tcp"
      - "$CALLS_UDP_PORT:$CALLS_UDP_PORT/udp"
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:7880/"]
      interval: 15s
      timeout: 5s
      retries: 5
EOF
  compose_bounds livekit
  cat <<EOF

  lk-jwt:
    image: $LK_JWT_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      # It reads its key and its registration (both tokens) at start.
      eigenmatrix.config: "$LABEL_LK_JWT"
    environment:
      LIVEKIT_URL: "$(calls_sfu_url)"
      LIVEKIT_KEY_FILE: /run/secrets/livekit_keys
      LIVEKIT_FULL_ACCESS_HOMESERVERS: "$MATRIX_SERVER_NAME"
      LIVEKIT_HS_SERVER_NAME: "$MATRIX_SERVER_NAME"
      LIVEKIT_AS_REGISTRATION_FILE: "/run/secrets/$(reg_secret_name "$CALLS_REGISTRATION")"
      LIVEKIT_CS_API_URL_OVERRIDES: "$MATRIX_SERVER_NAME=http://$(hs_service_name):8008"
EOF
  service_secrets < <(printf '%s\n' "livekit_keys $SECRETS_DIR/livekit_keys.yaml" \
    "$(reg_secret_name "$CALLS_REGISTRATION") $SECRETS_DIR/appservices/$CALLS_REGISTRATION")
  [ -z "$extra_hosts" ] || echo "$extra_hosts"
  compose_bounds lk-jwt
  cat <<EOF

  rtc-proxy:
    image: $NGINX_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$(file_digest "$DATA_DIR/calls/rtc-proxy.conf")"
    volumes:
$(compose_bind "$DATA_DIR/calls/rtc-proxy.conf" /etc/nginx/conf.d/default.conf ro)
    # (The reverse proxy reaches it through edge, see "the way in".)
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/healthz"]
      interval: 15s
      timeout: 5s
      retries: 5
EOF
  compose_bounds rtc-proxy
}

# -------------------------------------------------------------- webhooks ----
#
# Webhooks into rooms: matrix-hookshot with its generic webhooks only. It is
# an application service: Synapse reaches it on port 9993 inside the stack,
# and its webhook listener (port 9000) is served by edge on WEBHOOKS_PORT for
# the reverse proxy, which serves it as https://WEBHOOKS_HOST. A user invites the
# bot to a room and says '!hookshot webhook <name>'; the bot answers with the
# hook's secret URL in a direct message. Hooks are kept in room state and the
# bot's account data on the homeserver, so hookshot itself keeps no database.
# Without Redis it cannot do encryption: webhook rooms must be unencrypted.

WEBHOOKS_REGISTRATION=hookshot.yaml
webhooks_url_prefix() { echo "https://$WEBHOOKS_HOST/webhook/"; }
webhooks_bot() { echo "@hookshot:$MATRIX_SERVER_NAME"; }
webhooks_has_native() { [ "$WEBHOOKS_GITHUB" = true ] || [ "$WEBHOOKS_GITLAB" = true ] || [ "$WEBHOOKS_JIRA" = true ]; }
webhooks_has_oauth() {
  [ "$ENABLE_WEBHOOKS" = true ] || return 1
  { [ "$WEBHOOKS_GITHUB" = true ] && [ -n "$WEBHOOKS_GITHUB_OAUTH_CLIENT_ID" ]; } \
    || { [ "$WEBHOOKS_JIRA" = true ] && [ -n "$WEBHOOKS_JIRA_OAUTH_CLIENT_ID" ]; }
}
webhooks_config_file() {
  if webhooks_has_native; then echo "$SECRETS_DIR/hookshot_config.yml"; else echo "$DATA_DIR/hookshot/config.yml"; fi
}

webhooks_secret_check() {
  [ "$ENABLE_WEBHOOKS" = true ] || return 0
  if [ "$WEBHOOKS_GITHUB" = true ]; then
    [ -n "$WEBHOOKS_GITHUB_WEBHOOK_SECRET" ] || die "WEBHOOKS_GITHUB=true requires WEBHOOKS_GITHUB_WEBHOOK_SECRET in the secrets folder: eigenmatrix secrets set WEBHOOKS_GITHUB_WEBHOOK_SECRET"
    if [ -n "$WEBHOOKS_GITHUB_OAUTH_CLIENT_ID" ] && [ -z "$WEBHOOKS_GITHUB_OAUTH_SECRET" ]; then
      die "WEBHOOKS_GITHUB_OAUTH_CLIENT_ID requires WEBHOOKS_GITHUB_OAUTH_SECRET in the secrets folder: eigenmatrix secrets set WEBHOOKS_GITHUB_OAUTH_SECRET"
    fi
  fi
  if [ "$WEBHOOKS_GITLAB" = true ]; then
    [ -n "$WEBHOOKS_GITLAB_WEBHOOK_SECRET" ] || die "WEBHOOKS_GITLAB=true requires WEBHOOKS_GITLAB_WEBHOOK_SECRET in the secrets folder: eigenmatrix secrets set WEBHOOKS_GITLAB_WEBHOOK_SECRET"
  fi
  if [ "$WEBHOOKS_JIRA" = true ]; then
    [ -n "$WEBHOOKS_JIRA_WEBHOOK_SECRET" ] || die "WEBHOOKS_JIRA=true requires WEBHOOKS_JIRA_WEBHOOK_SECRET in the secrets folder: eigenmatrix secrets set WEBHOOKS_JIRA_WEBHOOK_SECRET"
    if [ -n "$WEBHOOKS_JIRA_OAUTH_CLIENT_ID" ] && [ -z "$WEBHOOKS_JIRA_OAUTH_SECRET" ]; then
      die "WEBHOOKS_JIRA_OAUTH_CLIENT_ID requires WEBHOOKS_JIRA_OAUTH_SECRET in the secrets folder: eigenmatrix secrets set WEBHOOKS_JIRA_OAUTH_SECRET"
    fi
  fi
  return 0
}

render_webhooks() {
  local d="$DATA_DIR/hookshot" reg="$SECRETS_DIR/appservices/$WEBHOOKS_REGISTRATION" pass="$SECRETS_DIR/hookshot_passkey.pem"
  local gh_key="$SECRETS_DIR/hookshot_github.pem" cfg_out
  if [ "$ENABLE_WEBHOOKS" != true ]; then
    # Generated files only. The key stays, and so do the tokens in
    # SECRETS_DIR and the hooks themselves (they live on the homeserver).
    plan_rm "$reg" "$SECRETS_DIR/hookshot_config.yml"
    svc_rm "$d/config.yml" "$d/.instructions-shown"
    return 0
  fi
  ensure_dir "$d"
  webhooks_secret_check

  # Hookshot encrypts the tokens it stores with this key, and refuses to
  # start without one. Made once, for a service that has not run yet
  # (webhooks_state_evidence); it is part of the backup.
  if [ ! -s "$pass" ]; then
    if [ -n "$PLAN_SHADOW" ]; then
      if [ "$DATABASE" = bundled ] && db_ready; then
        local ev; ev="$(webhooks_state_evidence)"
        [ -z "$ev" ] || lost_key webhooks-key "$pass" "the webhook service has stored data ($ev)" \
          "- To start everything else meanwhile: set ENABLE_WEBHOOKS=false in $INTEGRATIONS_FILE and run 'eigenmatrix up'."
      fi
      PLAN_NEW_SECRETS[hookshot]="${PLAN_NEW_SECRETS[hookshot]:+${PLAN_NEW_SECRETS[hookshot]} }hookshot_passkey.pem"
      printf 'placeholder-hookshot-passkey\n' | write_file "$pass"
    else
      local ev; ev="$(webhooks_state_evidence)"
      [ -z "$ev" ] || lost_key webhooks-key "$pass" "the webhook service has stored data ($ev)" \
        "- To start everything else meanwhile: set ENABLE_WEBHOOKS=false in $INTEGRATIONS_FILE and run 'eigenmatrix up'."
      info "generating the webhook service's key in $pass"
      local key
      key="$(openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 2>/dev/null)" && [ -n "$key" ] \
        || die "could not generate $pass"
      printf '%s\n' "$key" | write_file "$pass"
    fi
  fi

  # Stage the GitHub App private key PEM into SECRETS_DIR when GitHub is enabled.
  if [ "$WEBHOOKS_GITHUB" = true ]; then
    if [ -n "$WEBHOOKS_GITHUB_KEY_FILE" ]; then
      cat -- "$WEBHOOKS_GITHUB_KEY_FILE" | write_file "$gh_key"
    elif [ ! -f "$gh_key" ] || [ -L "$gh_key" ] || [ ! -s "$gh_key" ]; then
      die "WEBHOOKS_GITHUB=true needs a GitHub App private key PEM: set WEBHOOKS_GITHUB_KEY_FILE in $INTEGRATIONS_FILE or place a regular file at $gh_key"
    fi
  fi

  local rx_dom="${MATRIX_SERVER_NAME//./\\.}" ns_users=""
  [ "$WEBHOOKS_GITHUB" != true ] || ns_users+=$'\n'"    - regex: '^@_github_.*:${rx_dom}\$'"$'\n'"      exclusive: true"
  [ "$WEBHOOKS_GITLAB" != true ] || ns_users+=$'\n'"    - regex: '^@_gitlab_.*:${rx_dom}\$'"$'\n'"      exclusive: true"
  [ "$WEBHOOKS_JIRA" != true ]   || ns_users+=$'\n'"    - regex: '^@_jira_.*:${rx_dom}\$'"$'\n'"      exclusive: true"
  [ -n "$ns_users" ] || ns_users=" []"

  # Both the homeserver and the service read their tokens from this file only,
  # so it is in the secrets folder, mounted into both.
  write_file "$reg" <<EOF
# Generated by eigenmatrix (ENABLE_WEBHOOKS=true). Do not edit.
id: matrix-hookshot
as_token: "$WEBHOOKS_AS_TOKEN"
hs_token: "$WEBHOOKS_HS_TOKEN"
namespaces:
  users:${ns_users}
  aliases: []
  rooms: []
sender_localpart: hookshot
url: "http://hookshot:9993"
rate_limited: false
receive_ephemeral: true
EOF

  # When native integrations are enabled, config.yml contains webhook/OAuth
  # secrets and MUST live in SECRETS_DIR (never in DATA_DIR).
  cfg_out="$(webhooks_config_file)"
  if webhooks_has_native; then
    svc_rm "$d/config.yml"
  else
    plan_rm "$SECRETS_DIR/hookshot_config.yml"
  fi

  {
    cat <<EOF
# Generated by eigenmatrix from your settings. Do not edit; change them and run
# 'eigenmatrix up'. See docs/webhooks.md.
bridge:
  domain: "$MATRIX_SERVER_NAME"
  url: "$(internal_hs_url)"
  mediaUrl: "https://$MATRIX_HOMESERVER_HOST"
  port: 9993
  bindAddress: 0.0.0.0
passFile: /run/secrets/hookshot_passkey
logging:
  level: info
  colorize: false
  json: false
listeners:
  # Webhook and optional OAuth listener (port 9000); internal appservice port
  # 9993 is never exposed publicly.
  - port: 9000
    bindAddress: 0.0.0.0
    resources:
      - webhooks
bot:
  displayname: Webhooks
# Accounts on this server may use the bot and create webhooks; nobody else.
permissions:
  - actor: "$MATRIX_SERVER_NAME"
    services:
      - service: "*"
        level: manageConnections
generic:
  enabled: true
  urlPrefix: "$(webhooks_url_prefix)"
  # Answer a POST only once the message is in the room, so a sender sees a
  # failure (HTTP 500) instead of a 202 for a message that never arrives.
  waitForComplete: true
  # Code that turns a payload into a message, set per hook in the room.
  # Runs in a sandbox, but anyone who may create hooks may run it.
  allowJsTransformationFunctions: $(yaml_bool "$WEBHOOKS_ALLOW_JS")
EOF
    if [ "$WEBHOOKS_GITHUB" = true ]; then
      local gh_id="$WEBHOOKS_GITHUB_APP_ID"
      cat <<EOF
github:
  auth:
    id: $(yaml_str "$gh_id")
    privateKeyFile: /run/secrets/hookshot_github_key
  webhook:
    secret: $(yaml_str "$WEBHOOKS_GITHUB_WEBHOOK_SECRET")
EOF
      if [ -n "$WEBHOOKS_GITHUB_OAUTH_CLIENT_ID" ]; then
        cat <<EOF
  oauth:
    client_id: $(yaml_str "$WEBHOOKS_GITHUB_OAUTH_CLIENT_ID")
    client_secret: $(yaml_str "$WEBHOOKS_GITHUB_OAUTH_SECRET")
    redirect_uri: "https://$WEBHOOKS_HOST/bridge_oauth/github/oauth"
EOF
      fi
    fi
    if [ "$WEBHOOKS_GITLAB" = true ]; then
      local gl_url="${WEBHOOKS_GITLAB_URL%/}" gl_name
      gl_name="${gl_url#*://}"; gl_name="${gl_name%%/*}"; gl_name="${gl_name%%:*}"
      [ -n "$gl_name" ] || gl_name="gitlab"
      cat <<EOF
gitlab:
  instances:
    $(yaml_str "$gl_name"):
      url: $(yaml_str "$gl_url")
  webhook:
    secret: $(yaml_str "$WEBHOOKS_GITLAB_WEBHOOK_SECRET")
    publicUrl: "https://$WEBHOOKS_HOST/gitlab/webhook"
EOF
    fi
    if [ "$WEBHOOKS_JIRA" = true ]; then
      cat <<EOF
jira:
  webhook:
    secret: $(yaml_str "$WEBHOOKS_JIRA_WEBHOOK_SECRET")
EOF
      if [ -n "$WEBHOOKS_JIRA_OAUTH_CLIENT_ID" ]; then
        cat <<EOF
  oauth:
    client_id: $(yaml_str "$WEBHOOKS_JIRA_OAUTH_CLIENT_ID")
    client_secret: $(yaml_str "$WEBHOOKS_JIRA_OAUTH_SECRET")
    redirect_uri: "https://$WEBHOOKS_HOST/bridge_oauth/jira/oauth"
EOF
      fi
    fi
  } | write_file "$cfg_out"
}

compose_webhooks() {
  local cfg_arg="/data/config.yml"
  ! webhooks_has_native || cfg_arg="/run/secrets/hookshot_config"
  cat <<EOF

  hookshot:
    image: $WEBHOOKS_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      # Every file it reads at start: its config, its registration and its keys.
      eigenmatrix.config: "$LABEL_WEBHOOKS"
    depends_on:
$(compose_hs_depends_on)
    # Its config, and its registration (with both tokens) from the secrets.
    command: ["$cfg_arg", "/run/secrets/$(reg_secret_name "$WEBHOOKS_REGISTRATION")"]
EOF
  service_secrets < <(
    printf '%s\n' "hookshot_passkey $SECRETS_DIR/hookshot_passkey.pem"
    printf '%s\n' "$(reg_secret_name "$WEBHOOKS_REGISTRATION") $SECRETS_DIR/appservices/$WEBHOOKS_REGISTRATION"
    ! webhooks_has_native || printf '%s\n' "hookshot_config $SECRETS_DIR/hookshot_config.yml"
    [ "$WEBHOOKS_GITHUB" != true ] || printf '%s\n' "hookshot_github_key $SECRETS_DIR/hookshot_github.pem"
  )
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/hookshot" /data ro)
    healthcheck:
      # The image has no curl or wget; node can fetch.
      test: ["CMD", "node", "-e", "fetch('http://127.0.0.1:9000/live').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 20s
EOF
  compose_bounds hookshot
}

# ------------------------------------------------------- ecosystem services ----
#
# Optional ecosystem services:
#   - Draupnir moderation bot (ENABLE_DRAUPNIR)
#   - Sygnal push notification gateway (ENABLE_SYGNAL)
#   - ntfy UnifiedPush and push server (ENABLE_NTFY)
#   - Maubot modular bot host + non-webhook Forgejo OAuth template (ENABLE_MAUBOT, ENABLE_FORGEJO_BOT)
#   - Baibot AI chatbot (ENABLE_AI_BOT)
#
# All secret-bearing configs and keys stay in SECRETS_DIR (mode 0600, mounted :ro),
# never inside DATA_DIR or container-writable folders.

ecosystem_secret_check() {
  if [ "$ENABLE_FORGEJO_BOT" = true ]; then
    [ -n "$FORGEJO_OAUTH_CLIENT_SECRET" ] \
      || die "ENABLE_FORGEJO_BOT=true requires FORGEJO_OAUTH_CLIENT_SECRET in the secrets folder: eigenmatrix secrets set FORGEJO_OAUTH_CLIENT_SECRET"
  fi
  if [ "$ENABLE_AI_BOT" = true ]; then
    case "$AI_BOT_PROVIDER" in
      openai|anthropic)
        [ -n "$AI_BOT_API_KEY" ] \
          || die "ENABLE_AI_BOT=true with AI_BOT_PROVIDER=$AI_BOT_PROVIDER requires AI_BOT_API_KEY in the secrets folder: eigenmatrix secrets set AI_BOT_API_KEY" ;;
    esac
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ] && { [ "$AUTH" = mas ] || hs_is_rust; }; then
    [ -n "${FETCHERY_BOT_ACCESS_TOKEN:-}" ] && [ "$FETCHERY_BOT_ACCESS_TOKEN" != pending ] \
      || die "ENABLE_FETCHERY_BOT=true with $([ "$AUTH" = mas ] && echo AUTH=mas || echo "HOMESERVER=$HOMESERVER") requires FETCHERY_BOT_ACCESS_TOKEN in the secrets folder: eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN"
  fi
  if [ "$ENABLE_MUSIC_BOT" = true ] && { [ "$AUTH" = mas ] || hs_is_rust; }; then
    [ -n "${MUSIC_BOT_ACCESS_TOKEN:-}" ] && [ "$MUSIC_BOT_ACCESS_TOKEN" != pending ] \
      || die "ENABLE_MUSIC_BOT=true with $([ "$AUTH" = mas ] && echo AUTH=mas || echo "HOMESERVER=$HOMESERVER") requires MUSIC_BOT_ACCESS_TOKEN in the secrets folder: eigenmatrix secrets set MUSIC_BOT_ACCESS_TOKEN"
  fi
  return 0
}

draupnir_management_room_value() { # [strict: 0|1]
  local strict="${1:-0}" mf="" sz=0 saved=""
  if [ -n "$DRAUPNIR_MANAGEMENT_ROOM" ]; then
    printf '%s\n' "$DRAUPNIR_MANAGEMENT_ROOM"
    return 0
  fi
  if [ -n "$PLAN_SHADOW" ] && [ -e "$PLAN_SHADOW/data/draupnir/management_room" ]; then
    mf="$PLAN_SHADOW/data/draupnir/management_room"
  elif [ -e "$DATA_DIR/draupnir/management_room" ] || [ -L "$DATA_DIR/draupnir/management_room" ]; then
    mf="$DATA_DIR/draupnir/management_room"
  fi
  if [ -n "$mf" ]; then
    if [ -L "$mf" ] || [ ! -f "$mf" ]; then
      [ "$strict" != 1 ] || die "$mf must be a regular file (not a symbolic link)"
      echo "(invalid)"
      return 0
    fi
    sz="$(stat -c %s -- "$mf" 2>/dev/null || echo 9999)"
    if [ "$sz" -gt 512 ]; then
      [ "$strict" != 1 ] || die "$mf is unexpectedly large ($sz bytes); remove it or set DRAUPNIR_MANAGEMENT_ROOM"
      echo "(invalid)"
      return 0
    fi
    saved="$(<"$mf")"
    saved="${saved%$'\n'}"
    saved="${saved%$'\r'}"
    if [[ $saved =~ ^![A-Za-z0-9._=/-]+(:[A-Za-z0-9.:-]+)?$ ]]; then
      printf '%s\n' "$saved"
      return 0
    fi
    [ "$strict" != 1 ] || die "$mf does not hold a valid Matrix room ID; remove it or set DRAUPNIR_MANAGEMENT_ROOM"
    echo "(invalid)"
    return 0
  fi
  if [ "$strict" = 1 ]; then
    printf '!pending:invalid\n'
  else
    printf '(not created yet)\n'
  fi
}

render_draupnir() {
  local d="$DATA_DIR/draupnir" cfg="$SECRETS_DIR/draupnir_config.yaml" tok="$SECRETS_DIR/draupnir_access_token"
  if [ "$ENABLE_DRAUPNIR" != true ]; then
    plan_rm "$cfg"
    return 0
  fi
  [ -n "$PLAN_SHADOW" ] || ensure_dir "$d" "$d/storage"
  if [ ! -s "$tok" ]; then
    if [ -n "$PLAN_SHADOW" ]; then
      PLAN_NEW_SECRETS[draupnir]="${PLAN_NEW_SECRETS[draupnir]:+${PLAN_NEW_SECRETS[draupnir]} }draupnir_access_token"
      printf 'plan-placeholder-draupnir-token\n' | write_file "$tok"
    else
      # Placeholder so compose.yaml secret mount is valid while first 'up'
      # starts Synapse before up_draupnir_account provisions the real token.
      printf 'pending\n' | write_file "$tok"
    fi
  fi
  local mroom; mroom="$(draupnir_management_room_value 1)" || exit 1
  {
    cat <<EOF
# Generated by eigenmatrix (ENABLE_DRAUPNIR=true). Do not edit; change
# integrations.env and run 'eigenmatrix up'.
homeserverUrl: "$(internal_hs_url)"
rawHomeserverUrl: "http://$(hs_service_name):8008"
dataPath: "/data/storage"
managementRoom: $(yaml_str "$mroom")
autojoinOnlyIfManager: $(yaml_bool "$DRAUPNIR_AUTOJOIN")
EOF
    if [ "$DRAUPNIR_AUTOJOIN" != true ]; then
      echo 'acceptInvitesFromSpace: "!noop:invalid"'
    fi
    cat <<EOF
protectAllJoinedRooms: $(yaml_bool "$DRAUPNIR_PROTECT_ALL_JOINED")
verifyPermissionsOnStartup: true
noop: false
logLevel: "INFO"
health:
  healthz:
    enabled: true
    port: 8080
    address: "127.0.0.1"
    endpoint: "/healthz"
    healthyStatus: 200
    unhealthyStatus: 418
EOF
  } | write_file "$cfg"
}

compose_draupnir() {
  cat <<EOF

  draupnir:
    image: $DRAUPNIR_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$LABEL_DRAUPNIR"
    depends_on:
$(compose_hs_depends_on)
    environment:
      SQLITE_TMPDIR: /data/storage
    command: ["bot", "--draupnir-config", "/run/secrets/draupnir_config", "--access-token-path", "/run/secrets/draupnir_access_token"]
EOF
  service_secrets < <(
    printf '%s\n' "draupnir_config $SECRETS_DIR/draupnir_config.yaml"
    printf '%s\n' "draupnir_access_token $SECRETS_DIR/draupnir_access_token"
  )
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/draupnir/storage" /data/storage)
      - type: tmpfs
        target: /data
        tmpfs:
          size: 1048576
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/healthz"]
      interval: 15s
      timeout: 5s
      retries: 8
      start_period: 20s
EOF
  compose_bounds draupnir
}

render_sygnal() {
  local cfg="$SECRETS_DIR/sygnal_config.yaml" vapid="$SECRETS_DIR/sygnal_vapid.pem" cred_dir="$SECRETS_DIR/sygnal" f
  if [ "$ENABLE_SYGNAL" != true ]; then
    plan_rm "$cfg"
    return 0
  fi
  if [ -z "$PLAN_SHADOW" ]; then
    ensure_dir "$cred_dir"
    for f in "$cred_dir"/*; do
      [ -f "$f" ] && [ ! -L "$f" ] || continue
      settle_perm "$f"
    done
  fi
  if [ ! -s "$vapid" ]; then
    if [ -n "$PLAN_SHADOW" ]; then
      PLAN_NEW_SECRETS[sygnal]="${PLAN_NEW_SECRETS[sygnal]:+${PLAN_NEW_SECRETS[sygnal]} }sygnal_vapid.pem"
      printf 'plan-placeholder-sygnal-vapid-key\n' | write_file "$vapid"
    else
      info "generating Sygnal WebPush VAPID key in $vapid"
      local vkey
      vkey="$(openssl ecparam -name prime256v1 -genkey -noout 2>/dev/null)" && [ -n "$vkey" ] \
        || die "could not generate $vapid"
      printf '%s\n' "$vkey" | write_file "$vapid"
    fi
  fi
  local mail_domain="${MATRIX_SERVER_NAME%%:*}"
  if custom_read "sygnal.yaml"; then
    local merged img="$SYGNAL_IMAGE"
    if [ -n "$PLAN_SHADOW" ] && ! docker image inspect "$img" >/dev/null 2>&1; then
      die "custom/sygnal.yaml exists, but $img is not cached locally yet so 'config plan' cannot validate or merge it; run 'eigenmatrix up' (or pull $img) first"
    fi
    merged="$(printf '%s' "$CUSTOM_TEXT" | oneoff "$img" -i --network none --user "$RUN_UID:$RUN_GID" --entrypoint python -- -c '
import re, sys, yaml

mail_domain = sys.argv[1]
raw = sys.stdin.read()

if "-----BEGIN" in raw:
    sys.stderr.write("custom/sygnal.yaml must not contain inline PEM keys or certificates; place credential files under SECRETS_DIR/sygnal/ and reference /run/secrets/sygnal/<file>\n")
    sys.exit(1)

class StrictSygnalLoader(yaml.SafeLoader):
    def compose_node(self, parent, index):
        if self.check_event(yaml.AliasEvent):
            raise yaml.YAMLError("YAML aliases/anchors are not allowed in custom/sygnal.yaml")
        ev = self.peek_event()
        if getattr(ev, "anchor", None):
            raise yaml.YAMLError("YAML anchors are not allowed in custom/sygnal.yaml")
        if getattr(ev, "tag", None) and not ev.tag.startswith("tag:yaml.org,2002:"):
            raise yaml.YAMLError("custom YAML tags are not allowed in custom/sygnal.yaml")
        return super().compose_node(parent, index)

for k in list(StrictSygnalLoader.yaml_implicit_resolvers):
    StrictSygnalLoader.yaml_implicit_resolvers[k] = [
        r for r in StrictSygnalLoader.yaml_implicit_resolvers[k] if r[0] != "tag:yaml.org,2002:merge"
    ]

try:
    custom = yaml.load(raw, Loader=StrictSygnalLoader)
except Exception as e:
    sys.stderr.write("invalid YAML in custom/sygnal.yaml: %s\n" % e)
    sys.exit(1)

if custom is None:
    custom = {}
if not isinstance(custom, dict):
    sys.stderr.write("custom/sygnal.yaml must be a YAML mapping\n")
    sys.exit(1)
if "http" in custom:
    sys.stderr.write("custom/sygnal.yaml must not override http (eigenmatrix manages bind_addresses and port)\n")
    sys.exit(1)

secret_keys = {"api_key", "secret", "password", "private_key", "token", "fcm_secret", "client_secret", "key", "cert"}
path_keys = {"certfile", "keyfile", "vapid_private_key", "api_key_file", "service_account_file"}
url_cred_re = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*://[^/@\s]+@")

def scan_secrets(obj, path=""):
    if isinstance(obj, dict):
        for k, v in obj.items():
            ks = str(k)
            kl = ks.lower()
            here = (path + "." + ks) if path else ks
            if kl in secret_keys and isinstance(v, str) and v.strip():
                if not v.startswith("/run/secrets/sygnal/"):
                    sys.stderr.write("custom/sygnal.yaml: %s must not contain an inline secret; place credential files under SECRETS_DIR/sygnal/ and reference /run/secrets/sygnal/<file>\n" % here)
                    sys.exit(1)
            if kl in path_keys and isinstance(v, str) and v.strip():
                if not (v.startswith("/run/secrets/sygnal/") or v == "/run/secrets/sygnal_vapid_key"):
                    sys.stderr.write("custom/sygnal.yaml: %s must point to a file under /run/secrets/sygnal/\n" % here)
                    sys.exit(1)
            if isinstance(v, str) and "-----BEGIN" in v:
                sys.stderr.write("custom/sygnal.yaml: %s must not contain inline PEM material\n" % here)
                sys.exit(1)
            scan_secrets(v, here)
    elif isinstance(obj, list):
        for i, item in enumerate(obj):
            scan_secrets(item, "%s[%d]" % (path, i))

scan_secrets(custom)

if "proxy" in custom and custom["proxy"] is not None:
    if not isinstance(custom["proxy"], str):
        sys.stderr.write("custom/sygnal.yaml: proxy must be a URL string or null\n")
        sys.exit(1)
    if url_cred_re.search(custom["proxy"]):
        sys.stderr.write("custom/sygnal.yaml: proxy URL must not embed credentials\n")
        sys.exit(1)

apps = custom.get("apps")
if apps is not None and not isinstance(apps, dict):
    sys.stderr.write("custom/sygnal.yaml: apps must be a YAML mapping\n")
    sys.exit(1)
if not apps:
    apps = {
        "org.matrix.webpush": {
            "type": "webpush",
            "vapid_private_key": "/run/secrets/sygnal_vapid_key",
            "vapid_contact_email": "mailto:push@" + mail_domain,
        }
    }
cfg = {
    "http": {"bind_addresses": ["0.0.0.0"], "port": 5000},
    "log": {
        "setup": {
            "version": 1,
            "formatters": {"normal": {"format": "%(asctime)s [%(process)d] %(levelname)-5s %(name)s %(message)s"}},
            "handlers": {"stdout": {"class": "logging.StreamHandler", "formatter": "normal", "stream": "ext://sys.stdout"}},
            "root": {"handlers": ["stdout"], "level": "INFO"},
        },
        "access": {"x_forwarded_for": True},
    },
    "apps": apps,
}
if "proxy" in custom:
    cfg["proxy"] = custom["proxy"]
sys.stdout.write("# Generated by eigenmatrix (ENABLE_SYGNAL=true; merged with custom/sygnal.yaml).\n")
yaml.safe_dump(cfg, sys.stdout, sort_keys=False)
' "$mail_domain" 2>&1)" || die "could not process custom/sygnal.yaml:
$(printf '%s\n' "$merged" | secret_mask | sed 's/^/  /')"
    printf '%s\n' "$merged" | write_file "$cfg"
    return 0
  fi
  cat <<EOF | write_file "$cfg"
# Generated by eigenmatrix (ENABLE_SYGNAL=true). Do not edit; add APNs/FCM
# app entries in custom/sygnal.yaml and credential files in SECRETS_DIR/sygnal/.
http:
  bind_addresses: ["0.0.0.0"]
  port: 5000
log:
  setup:
    version: 1
    formatters:
      normal:
        format: "%(asctime)s [%(process)d] %(levelname)-5s %(name)s %(message)s"
    handlers:
      stdout:
        class: logging.StreamHandler
        formatter: normal
        stream: ext://sys.stdout
    root:
      handlers: [stdout]
      level: INFO
  access:
    x_forwarded_for: true
apps:
  org.matrix.webpush:
    type: webpush
    vapid_private_key: /run/secrets/sygnal_vapid_key
    vapid_contact_email: "mailto:push@$mail_domain"
EOF
}

compose_sygnal() {
  local cred_dir="$SECRETS_DIR/sygnal" f binds=""
  if [ -d "$cred_dir" ] && [ ! -L "$cred_dir" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      binds+=$'\n'"$(compose_bind "$f" "/run/secrets/sygnal/${f##*/}" ro)"
    done < <(find "$cred_dir" -mindepth 1 -maxdepth 1 -type f 2>/dev/null | LC_ALL=C sort)
  fi
  cat <<EOF

  sygnal:
    image: $SYGNAL_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$LABEL_SYGNAL"
    environment:
      SYGNAL_CONF: /run/secrets/sygnal_config
EOF
  service_secrets < <(
    printf '%s\n' "sygnal_config $SECRETS_DIR/sygnal_config.yaml"
    printf '%s\n' "sygnal_vapid_key $SECRETS_DIR/sygnal_vapid.pem"
  )
  if [ -n "$binds" ]; then
    printf '    volumes:%s\n' "$binds"
  fi
  cat <<EOF
    healthcheck:
      test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/health', timeout=3)"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 10s
EOF
  compose_bounds sygnal
}

render_ntfy() {
  local d="$DATA_DIR/ntfy" cfg="$DATA_DIR/ntfy/server.yml"
  if [ "$ENABLE_NTFY" != true ]; then
    plan_rm "$cfg"
    return 0
  fi
  ensure_dir "$d"
  [ -n "$PLAN_SHADOW" ] || ensure_dir "$d/data"
  {
    cat <<EOF
# Generated by eigenmatrix (ENABLE_NTFY=true). Do not edit; change config.env
# and run 'eigenmatrix up'.
base-url: "https://$NTFY_HOST"
listen-http: ":8080"
behind-proxy: true
cache-file: "/var/lib/ntfy/cache.db"
auth-file: "/var/lib/ntfy/user.db"
auth-default-access: "$NTFY_AUTH_DEFAULT_ACCESS"
EOF
    if [ -n "$NTFY_UPSTREAM_BASE_URL" ]; then
      printf 'upstream-base-url: %s\n' "$(yaml_str "$NTFY_UPSTREAM_BASE_URL")"
    fi
  } | write_file "$cfg"
}

compose_ntfy() {
  cat <<EOF

  ntfy:
    image: $NTFY_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$LABEL_NTFY"
    command: ["serve", "--config", "/etc/ntfy/server.yml"]
    volumes:
$(compose_bind "$DATA_DIR/ntfy/server.yml" /etc/ntfy/server.yml ro)
$(compose_bind "$DATA_DIR/ntfy/data" /var/lib/ntfy)
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/v1/health"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 10s
EOF
  compose_bounds ntfy
}

maubot_forgejo_redirect_uri() {
  echo "https://$MAUBOT_HOST/_matrix/maubot/plugin/forgejo/oauth"
}

render_maubot() {
  local d="$DATA_DIR/maubot" cfg="$SECRETS_DIR/maubot_config.yaml" fg="$SECRETS_DIR/maubot_forgejo.yaml"
  local hfile="$SECRETS_DIR/maubot_admin_hash"
  if [ "$ENABLE_MAUBOT" != true ]; then
    plan_rm "$cfg" "$fg"
    return 0
  fi
  [ -n "$PLAN_SHADOW" ] || ensure_dir "$d" "$d/plugins" "$d/dbs" "$d/trash"

  # Cache bcrypt hash of MAUBOT_ADMIN_PASSWORD in SECRETS_DIR/maubot_admin_hash
  # so Maubot runs cleanly with -n (--no-update) and read_only: true.
  local pw_sig cur_sig="" cur_hash="" hsrc="" bhash=""
  pw_sig="$(printf '%s\n%s\n' "$DIGEST_KEY" "$MAUBOT_ADMIN_PASSWORD" | sha256sum | cut -c1-64)"
  hsrc="$(plan_src "$hfile" 2>/dev/null || true)"
  if [ -n "$hsrc" ] && [ -f "$hsrc" ]; then
    read -r cur_sig cur_hash < "$hsrc" || true
  fi
  if [ "$cur_sig" = "$pw_sig" ] && [[ $cur_hash == \$2[ayb]\$* ]]; then
    bhash="$cur_hash"
  elif [ -n "$PLAN_SHADOW" ]; then
    bhash='$2b$12$planplaceholderhash00000000000000000000000000000000000'
  else
    bhash="$(printf '%s\n' "$MAUBOT_ADMIN_PASSWORD" | oneoff "$MAUBOT_IMAGE" -i --network none --user "$RUN_UID:$RUN_GID" --entrypoint python3 -- -c '
import sys, bcrypt
pw = sys.stdin.read().rstrip("\r\n").encode("utf-8")
print(bcrypt.hashpw(pw, bcrypt.gensalt()).decode("utf-8"))
')" && [[ $bhash == \$2[ayb]\$* ]] || die "could not hash MAUBOT_ADMIN_PASSWORD with $MAUBOT_IMAGE"
    printf '%s %s\n' "$pw_sig" "$bhash" | write_file "$hfile"
  fi

  local db_uri
  db_uri="postgresql://$(urlenc "$(role_of maubot)"):$(urlenc "$(db_password_of maubot)")@$(uri_hostport "$DB_HOST" "$DB_PORT")/$(urlenc "$(db_of maubot)")?$(bridge_db_tls)"
  cat <<EOF | write_file "$cfg"
# Generated by eigenmatrix (ENABLE_MAUBOT=true). Do not edit; change
# integrations.env and run 'eigenmatrix up'.
database: $(yaml_str "$db_uri")
crypto_db_pickle_key: $(yaml_str "$MAUBOT_SHARED_SECRET")
crypto_database: default
database_opts:
  min_size: 1
  max_size: 10
plugin_directories:
  upload: /data/plugins
  load:
    - /data/plugins
  trash: /data/trash
plugin_databases:
  sqlite: /data/dbs
  postgres: default
  postgres_max_conns_per_plugin: 3
  postgres_opts: {}
server:
  hostname: 0.0.0.0
  port: 29316
  public_url: "https://$MAUBOT_HOST"
  ui_base_path: /_matrix/maubot
  plugin_base_path: /_matrix/maubot/plugin/
  override_resource_path: /opt/maubot/frontend
  unshared_secret: $(yaml_str "$MAUBOT_UNSHARED_SECRET")
homeservers:
  $(yaml_str "$MATRIX_SERVER_NAME"):
    url: "$(internal_hs_url)"
    secret: null
admins:
  root: ""
  $(yaml_str "$MAUBOT_ADMIN_USER"): $(yaml_str "$bhash")
api_features:
  login: true
  plugin: true
  plugin_upload: true
  instance: true
  instance_database: true
  client: true
  client_proxy: true
  client_auth: true
  dev_open: true
  log: true
logging:
  version: 1
  formatters:
    normal:
      format: "[%(asctime)s] [%(levelname)s@%(name)s] %(message)s"
  handlers:
    console:
      class: logging.StreamHandler
      formatter: normal
  loggers:
    maubot:
      level: INFO
    mau:
      level: INFO
    aiohttp:
      level: WARNING
  root:
    level: INFO
    handlers: [console]
EOF

  if [ "$ENABLE_FORGEJO_BOT" = true ]; then
    local redir; redir="$(maubot_forgejo_redirect_uri)"
    cat <<EOF | write_file "$fg"
# Generated by eigenmatrix (ENABLE_FORGEJO_BOT=true). Kept in SECRETS_DIR (0600).
# Non-webhook Forgejo OAuth integration template for Maubot:
#   1. Register an OAuth2 application in Forgejo with Redirect URI:
#        $redir
#   2. Sign in to https://$MAUBOT_HOST/_matrix/maubot/ as $MAUBOT_ADMIN_USER
#      (password in SECRETS_DIR/maubot_admin_password).
#   3. Upload the Forgejo plugin (.mbp) and create an instance with these settings,
#      then use !forgejo commands in Matrix rooms (no inbound webhooks required).
base_url: $(yaml_str "${FORGEJO_URL%/}")
oauth:
  client_id: $(yaml_str "$FORGEJO_OAUTH_CLIENT_ID")
  client_secret: $(yaml_str "$FORGEJO_OAUTH_CLIENT_SECRET")
  redirect_uri: $(yaml_str "$redir")
webhooks:
  enabled: false
command_prefix: "!forgejo"
EOF
  else
    plan_rm "$fg"
  fi
}

compose_maubot() {
  cat <<EOF

  maubot:
    image: $MAUBOT_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    entrypoint: ["python3", "-m", "maubot"]
    command: ["-n", "-c", "/run/secrets/maubot_config"]
    labels:
      eigenmatrix.config: "$LABEL_MAUBOT"
    depends_on:
EOF
  if [ "$DATABASE" = bundled ]; then
    cat <<EOF
      postgres:
        condition: service_healthy
EOF
  fi
  cat <<EOF
$(compose_hs_depends_on)
EOF
  service_secrets < <(
    printf '%s\n' "maubot_config $SECRETS_DIR/maubot_config.yaml"
  )
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/maubot" /data)$(bridge_ca_bind)
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:29316/_matrix/maubot/v1/features"]
      interval: 15s
      timeout: 5s
      retries: 6
      start_period: 15s
EOF
  compose_bounds maubot
}

render_baibot() {
  local d="$DATA_DIR/baibot" cfg="$SECRETS_DIR/baibot_config.yaml"
  if [ "$ENABLE_AI_BOT" != true ]; then
    plan_rm "$cfg"
    return 0
  fi
  [ -n "$PLAN_SHADOW" ] || ensure_dir "$d"

  local base_url="" api_key_yaml="null" max_ctx=128000 extra_temp=""
  case "$AI_BOT_PROVIDER" in
    openai)
      base_url="${AI_BOT_BASE_URL:-https://api.openai.com/v1}"
      api_key_yaml="$(yaml_str "$AI_BOT_API_KEY")" ;;
    anthropic)
      base_url="${AI_BOT_BASE_URL:-https://api.anthropic.com/v1}"
      api_key_yaml="$(yaml_str "$AI_BOT_API_KEY")" ;;
    ollama)
      base_url="${AI_BOT_BASE_URL%/}"
      [[ $base_url == */v1 ]] || base_url="$base_url/v1"
      [ -z "$AI_BOT_API_KEY" ] || api_key_yaml="$(yaml_str "$AI_BOT_API_KEY")"
      max_ctx=32768
      extra_temp="          temperature: 1.0"$'\n' ;;
    openai-compatible)
      base_url="$AI_BOT_BASE_URL"
      [ -z "$AI_BOT_API_KEY" ] || api_key_yaml="$(yaml_str "$AI_BOT_API_KEY")"
      extra_temp="          temperature: 1.0"$'\n' ;;
  esac

  local allowed_yaml="" item
  if [ -z "$AI_BOT_ALLOWED_USERS" ]; then
    allowed_yaml="        - $(yaml_str "@*:$MATRIX_SERVER_NAME")"
  else
    while IFS= read -r item; do
      [ -n "$item" ] || continue
      allowed_yaml+="${allowed_yaml:+$'\n'}        - $(yaml_str "$item")"
    done < <(list_items "$AI_BOT_ALLOWED_USERS")
    [ -n "$allowed_yaml" ] || allowed_yaml="        - $(yaml_str "@*:$MATRIX_SERVER_NAME")"
  fi

  local admins_yaml="    - $(yaml_str "@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME")"
  while IFS= read -r item; do
    case "$item" in
      @*:*)
        [ "$item" = "@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME" ] || admins_yaml+=$'\n'"    - $(yaml_str "$item")" ;;
    esac
  done < <(list_items "$BRIDGE_ADMIN")

  {
    cat <<EOF
# Generated by eigenmatrix (ENABLE_AI_BOT=true). Do not edit; change
# integrations.env and run 'eigenmatrix up'.
homeserver:
  server_name: $(yaml_str "$MATRIX_SERVER_NAME")
  url: "http://edge:18008"
user:
  mxid_localpart: $(yaml_str "$AI_BOT_USERNAME")
  password: $(yaml_str "$BAIBOT_BOT_PASSWORD")
  name: $(yaml_str "$AI_BOT_USERNAME")
  avatar: null
  encryption:
    recovery_passphrase: $(yaml_str "$BAIBOT_RECOVERY_PASSPHRASE")
    recovery_reset_allowed: false
command_prefix: "!bai"
room:
  post_join_self_introduction_enabled: true
  catch_up_tolerance_seconds: 300
access:
  admin_patterns:
$admins_yaml
persistence:
  data_dir_path: "/data"
  session_encryption_key: $(yaml_str "$BAIBOT_SESSION_KEY")
  config_encryption_key: $(yaml_str "$BAIBOT_CONFIG_KEY")
agents:
  static_definitions:
    - id: "default"
      provider: $(yaml_str "$AI_BOT_PROVIDER")
      config:
        base_url: $(yaml_str "$base_url")
        api_key: $api_key_yaml
        text_generation:
          model_id: $(yaml_str "$AI_BOT_MODEL")
${extra_temp}          max_response_tokens: 4096
          max_context_tokens: $max_ctx
initial_global_config:
  handler:
    catch_all: "static/default"
    text_generation: "static/default"
  access_rules:
    - effect: allow
      permissions: [use, invite]
      users:
$allowed_yaml
    - effect: allow
      permissions: [manage-config]
      users:
$allowed_yaml
      min_power_level: 50
logging: "warn,mxlink=info,baibot=info"
EOF
  } | write_file "$cfg"
}

compose_baibot() {
  cat <<EOF

  baibot:
    image: $AI_BOT_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$LABEL_BAIBOT"
    depends_on:
$(compose_hs_depends_on with_edge)
    environment:
      BAIBOT_CONFIG_FILE_PATH: /run/secrets/baibot_config
EOF
  service_secrets < <(
    printf '%s\n' "baibot_config $SECRETS_DIR/baibot_config.yaml"
  )
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/baibot" /data)
    healthcheck:
      test: ["CMD-SHELL", "pidof baibot >/dev/null && test -f /data/session.json"]
      interval: 15s
      timeout: 5s
      retries: 6
      start_period: 20s
EOF
  compose_bounds baibot
}

fetchery_guest_token_present() {
  [ -n "${FETCHERY_GUEST_TOKEN:-}" ] && [ -s "$SECRETS_DIR/fetchery_guest_token" ]
}

check_fetchery_network() {
  [ "$ENABLE_FETCHERY_BOT" = true ] && [ -n "$FETCHERY_NETWORK" ] || return 0
  local found driver
  found="$(docker network inspect -f '{{.Name}} {{.Driver}}' "$FETCHERY_NETWORK" 2>/dev/null || true)"
  if [ "${found%% *}" != "$FETCHERY_NETWORK" ]; then
    die "FETCHERY_NETWORK=$FETCHERY_NETWORK: Docker has no network of that name. Eigenmatrix joins an existing external network and never creates or removes it; create it or fix FETCHERY_NETWORK in $INTEGRATIONS_FILE"
  fi
  driver="${found#* }"
  case "$driver" in
    bridge|overlay) ;;
    *) die "FETCHERY_NETWORK=$FETCHERY_NETWORK is a $driver network: attaching fetchery-bot to a $driver network would expose it directly on the LAN. Use a bridge or overlay Docker network" ;;
  esac
}

check_music_bot_media_network() {
  [ "$ENABLE_MUSIC_BOT" = true ] && [ -n "$MUSIC_BOT_MEDIA_NETWORK" ] || return 0
  local found driver
  found="$(docker network inspect -f '{{.Name}} {{.Driver}}' "$MUSIC_BOT_MEDIA_NETWORK" 2>/dev/null || true)"
  if [ "${found%% *}" != "$MUSIC_BOT_MEDIA_NETWORK" ]; then
    die "MUSIC_BOT_MEDIA_NETWORK=$MUSIC_BOT_MEDIA_NETWORK: Docker has no network of that name. Eigenmatrix joins an existing external media network and never creates or removes it; create it or fix MUSIC_BOT_MEDIA_NETWORK in $INTEGRATIONS_FILE"
  fi
  driver="${found#* }"
  case "$driver" in
    bridge|overlay) ;;
    *) die "MUSIC_BOT_MEDIA_NETWORK=$MUSIC_BOT_MEDIA_NETWORK is a $driver network: attaching music-bot to a $driver network would expose it directly on the LAN. Use a bridge or overlay Docker network" ;;
  esac
}

render_fetchery_bot() {
  local d="$DATA_DIR/fetchery-bot" tok="$SECRETS_DIR/fetchery_bot_access_token"
  if [ "$ENABLE_FETCHERY_BOT" != true ]; then
    return 0
  fi
  [ -n "$PLAN_SHADOW" ] || ensure_dir "$d"
  if [ ! -s "$tok" ]; then
    if [ -n "$PLAN_SHADOW" ]; then
      PLAN_NEW_SECRETS[fetchery-bot]="${PLAN_NEW_SECRETS[fetchery-bot]:+${PLAN_NEW_SECRETS[fetchery-bot]} }fetchery_bot_access_token"
      printf 'plan-placeholder-fetchery-token\n' | write_file "$tok"
    else
      # Placeholder so compose.yaml secret mount is valid while first 'up'
      # starts Synapse before up_fetchery_bot_account provisions the real token.
      printf 'pending\n' | write_file "$tok"
    fi
  fi
}

compose_fetchery_bot() {
  local allowed_senders="${FETCHERY_BOT_ALLOWED_SENDERS:-:$MATRIX_SERVER_NAME}"
  cat <<EOF

  fetchery-bot:
    image: $FETCHERY_BOT_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$LABEL_FETCHERY_BOT"
    depends_on:
$(compose_hs_depends_on)
    environment:
      MATRIX_HOMESERVER: $(compose_str "$(internal_hs_url)")
      MATRIX_ACCESS_TOKEN_FILE: /run/secrets/fetchery_bot_access_token
      MATRIX_USER_ID: $(compose_str "@$FETCHERY_BOT_USERNAME:$MATRIX_SERVER_NAME")
      MATRIX_ALLOWED_SENDERS: $(compose_str "$allowed_senders")
      MATRIX_AUTO_JOIN: $(compose_str "$FETCHERY_BOT_AUTO_JOIN")
      FETCHERY_URL: $(compose_str "${FETCHERY_URL%/}")
      BOT_SECRET_KEY_FILE: /run/secrets/fetchery_bot_secret_key
      WEBHOOK_BIND: "0.0.0.0:8090"
      WEBHOOK_SECRET_FILE: /run/secrets/fetchery_bot_webhook_secret
      DATA_DIR: /data
      SQLITE_TMPDIR: /tmp
EOF
  [ -z "$FETCHERY_PUBLIC_URL" ]         || echo "      FETCHERY_PUBLIC_URL: $(compose_str "${FETCHERY_PUBLIC_URL%/}")"
  [ -z "$FETCHERY_BOT_NOTIFY_ROOM" ]    || echo "      MATRIX_NOTIFY_ROOM: $(compose_str "$FETCHERY_BOT_NOTIFY_ROOM")"
  [ -z "$FETCHERY_BOT_APPROVERS_ROOM" ] || echo "      MATRIX_APPROVERS_ROOM: $(compose_str "$FETCHERY_BOT_APPROVERS_ROOM")"
  [ -z "$FETCHERY_BOT_ALLOWED_ROOMS" ]  || echo "      MATRIX_ALLOWED_ROOMS: $(compose_str "$FETCHERY_BOT_ALLOWED_ROOMS")"
  if fetchery_guest_token_present; then
    echo "      FETCHERY_GUEST_TOKEN_FILE: /run/secrets/fetchery_guest_token"
  fi
  service_secrets < <(
    printf '%s\n' "fetchery_bot_access_token $SECRETS_DIR/fetchery_bot_access_token"
    printf '%s\n' "fetchery_bot_secret_key $SECRETS_DIR/fetchery_bot_secret_key"
    printf '%s\n' "fetchery_bot_webhook_secret $SECRETS_DIR/fetchery_bot_webhook_secret"
    ! fetchery_guest_token_present || printf '%s\n' "fetchery_guest_token $SECRETS_DIR/fetchery_guest_token"
  )
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/fetchery-bot" /data)
EOF
  if [ -n "$FETCHERY_NETWORK" ]; then
    cat <<'EOF'
    networks:
      default: {}
      fetchery: {}
EOF
  elif [ -z "$PROXY_NETWORK" ]; then
    cat <<EOF
    ports:
      - "127.0.0.1:${FETCHERY_BOT_WEBHOOK_PORT}:8090"
EOF
  fi
  cat <<EOF
    healthcheck:
      test: ["CMD", "curl", "-fsS", "http://127.0.0.1:8090/healthz"]
      interval: 15s
      timeout: 5s
      retries: 6
      start_period: 15s
EOF
  compose_bounds fetchery-bot
}

render_music_bot() {
  local d="$DATA_DIR/musicbot" cfg="$SECRETS_DIR/musicbot_config.toml" tok_file="$SECRETS_DIR/music_bot_access_token"
  if [ "$ENABLE_MUSIC_BOT" != true ]; then
    plan_rm "$cfg"
    return 0
  fi
  [ -n "$PLAN_SHADOW" ] || ensure_dir "$d" "$d/data" "$d/logs"
  local tok="${MUSIC_BOT_ACCESS_TOKEN:-}"
  if [ -z "$tok" ] && [ -s "$tok_file" ]; then
    tok="$(<"$tok_file")"
  fi
  if [ -z "$tok" ]; then
    if [ -n "$PLAN_SHADOW" ]; then
      PLAN_NEW_SECRETS[music-bot]="${PLAN_NEW_SECRETS[music-bot]:+${PLAN_NEW_SECRETS[music-bot]} }music_bot_access_token"
      tok="plan-placeholder-music-bot-token"
      PLAN_SHADOW_SECRETS+=("$tok")
    else
      # Placeholder so musicbot_config.toml is valid while first 'up' starts
      # Synapse before up_music_bot_account provisions the real token.
      tok="pending"
    fi
  fi
  local cache_bytes=$(( 10#$MUSIC_BOT_CACHE_MAX_MB * 1048576 ))
  local _mb_admins_raw="${MUSIC_BOT_ADMIN_USERS:-}"
  if [ -z "$_mb_admins_raw" ] && [ -n "${BRIDGE_ADMIN:-}" ]; then
    _mb_admins_raw="$BRIDGE_ADMIN"
  fi
  local _mb_admins_toml="" _mb_u
  if [ -n "$_mb_admins_raw" ]; then
    local -a _mb_arr=()
    IFS=',' read -ra _mb_arr <<< "$_mb_admins_raw"
    for _mb_u in "${_mb_arr[@]}"; do
      _mb_u="${_mb_u#"${_mb_u%%[![:space:]]*}"}"
      _mb_u="${_mb_u%"${_mb_u##*[![:space:]]*}"}"
      [ -n "$_mb_u" ] || continue
      _mb_admins_toml+="${_mb_admins_toml:+, }$(toml_str "$_mb_u")"
    done
  fi
  {
    cat <<EOF
# Generated by eigenmatrix (ENABLE_MUSIC_BOT=true). Do not edit; change
# integrations.env and run 'eigenmatrix up'.
[matrix]
homeserver = "http://edge:18008"
user_id = $(toml_str "@$MUSIC_BOT_USERNAME:$MATRIX_SERVER_NAME")
access_token = $(toml_str "$tok")

[bot]
auto_accept_invites = $MUSIC_BOT_AUTO_ACCEPT_INVITES
require_mod_for_admin_commands = true
admin_users = [$_mb_admins_toml]
default_request_policy = $(toml_str "$MUSIC_BOT_REQUEST_POLICY")
default_control_policy = $(toml_str "$MUSIC_BOT_CONTROL_POLICY")

[paths]
audio_dir = "/tmp/musicbot_audio"
saved_queues_file = "/app/data/saved_queues.json"
media_sources_file = "/app/data/media_sources.json"
permissions_file = "/app/data/permissions.json"
crypto_store_dir = "/app/data/crypto"

[audio]
cache_mode = "always_delete"
cache_max_bytes = $cache_bytes
cache_delete_after_playback = true
cache_delete_on_shutdown = true

[ui]
rich_formatting = true

[logging]
file = "/app/logs/musicbot.log"
clean_file = "/app/logs/musicbot.clean.log"
EOF
  } | write_file "$cfg"
}

compose_music_bot() {
  cat <<EOF

  music-bot:
    image: $MUSIC_BOT_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$LABEL_MUSIC_BOT"
    depends_on:
$(compose_hs_depends_on with_edge)
    networks:
      musicbot: {}
EOF
  [ -z "$MUSIC_BOT_MEDIA_NETWORK" ] || echo "      musicbot_media: {}"
  cat <<EOF
    environment:
      CONFIG_FILE: /run/secrets/musicbot_config
      WORKER_LOG_FILE: /app/logs/call_worker.log
      HOME: /tmp
      XDG_CACHE_HOME: /tmp
      PYTHONUNBUFFERED: "1"
      LIVEKIT_SERVICE_URL: $(compose_str "$(calls_jwt_url)")
EOF
  service_secrets < <(
    printf '%s\n' "musicbot_config $SECRETS_DIR/musicbot_config.toml"
  )
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/musicbot/data" /app/data)
$(compose_bind "$DATA_DIR/musicbot/logs" /app/logs)
$(compose_bind "$(scratch_dir music-bot)" /tmp/musicbot_audio)
    healthcheck:
      test: ["CMD", "pgrep", "-f", "[p]ython3.*main\\\\.py"]
      interval: 15s
      timeout: 5s
      retries: 6
      start_period: 25s
EOF
  compose_bounds music-bot
}

