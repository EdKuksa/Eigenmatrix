# TURN relay for calls

One-to-one voice and video calls in Element Web and the classic Element
mobile apps need a TURN relay whenever the two people cannot reach each other
directly, which is most of the time.

There are two ways to get one:

- **Let the stack run it** (the easy path): set `ENABLE_COTURN=true` and a
  few values in `config.env`. The tool runs
  [coturn](https://github.com/coturn/coturn), generates its secret and
  configures the homeserver to use it.
- **Use a relay you already run**: set `TURN_URIS` and `TURN_SHARED_SECRET`.
  See [Using a relay you already run](#using-a-relay-you-already-run).

Use one or the other. If `ENABLE_COTURN=true` and either `TURN_URIS` or
`TURN_SHARED_SECRET` is set, `eigenmatrix` stops with an error rather than
guess which one you meant.

Group calls and the Element X apps use another system, a LiveKit media
server ([calls.md](calls.md)). How the two differ:
[concepts.md](concepts.md#the-turn-relay-and-group-calls).

## How it fits together

    caller  <-- UDP/TCP -->  TURN relay  <-- UDP/TCP -->  callee
                                 ^
                                 |  shared secret
                             homeserver

- Clients talk to the relay **directly**. It is not web traffic, so it does
  not go through your reverse proxy, and it cannot go through a CDN.
- The homeserver and the relay share a secret. The homeserver uses it to hand
  each client short-lived credentials; the relay accepts only those.

## The bundled relay

### 1. DNS record

Create the record for the relay, for example `turn.example.com`: an A
record with your **real public address**, or a CNAME to a name that already
follows it, and **DNS only** behind a CDN. The record and why it must not
be proxied: [setup.md](setup.md#step-1-dns).

Publishing this name reveals your public address to anyone who looks it up.
That is unavoidable for a relay you host yourself.

### 2. config.env

    ENABLE_COTURN=true
    COTURN_HOST=turn.example.com

Everything else has a default (the defaults, and the kind of value each
takes: [reference.md](reference.md#voice-and-video-calls-the-bundled-relay-or-one-you-run)):

| Setting | Meaning |
|---|---|
| `COTURN_PORT` | Listening port, TCP and UDP. Pick another if something on this host already uses it; Nextcloud AIO's Talk container does. |
| `COTURN_RELAY_PORTS` | UDP ports that carry the media. The default range, 300 ports, serves a small server comfortably (each call uses a few). |
| `COTURN_EXTERNAL_IP` | The public address the relay hands to clients: `detect` (default), a fixed IPv4/IPv6 address or `public/private` pair, or a DNS name to follow. See [The public address](#the-public-address). |
| `COTURN_ADDRESS_CHECK` | Seconds between external address checks when `COTURN_EXTERNAL_IP` is `detect` or a DNS name (default `60`). |
| `COTURN_NETWORK` | `host` or `bridge`. See [Host or bridge networking](#host-or-bridge-networking). |
| `COTURN_ALLOWED_PEER_IP` | Private addresses the relay may forward to anyway. See [Hardening](#hardening). |
| `COTURN_VERSION`, `COTURN_IMAGE` | Pin the coturn version tag or override the full container image reference. |

Then:

    ./eigenmatrix up

The first run generates the relay's shared secret into the secrets folder
(`DATA_DIR/secrets`; you never type it), writes
`DATA_DIR/coturn/turnserver.conf`, starts the relay and sets the
homeserver's TURN settings to

    turn:turn.example.com:3478?transport=udp
    turn:turn.example.com:3478?transport=tcp

with the generated secret. Neither `turnserver.conf` nor `homeserver.yaml`
holds it: both services read the file `turn_shared_secret`, mounted
read-only. coturn takes the secret only from its config or its command
line, so the relay starts through a small wrapper (`coturn/run.sh`) that
adds it to a copy of `turnserver.conf` in the container's memory (see
[security.md](security.md#secrets)). Change any relay setting and run `up`
again: the relay is recreated, and the homeserver too if the addresses it
hands out changed. Nothing else restarts. `turnserver.conf` is written anew
on every `up`: do not edit it by hand; change `config.env` instead. Set
`ENABLE_COTURN=false` and run `up` to remove the relay; its secret stays in
the secrets folder for next time.

### 3. Router port forwards

Forward `COTURN_PORT` (3478, TCP and UDP) and `COTURN_RELAY_PORTS`
(49160-49459, UDP) to the machine running the stack; how, on most routers
and on UniFi: [ports.md](ports.md#adding-the-forwards). Keep the range
identical in `config.env` and on the router. No forward is needed for TLS
(5349): the bundled relay does not offer TLS. Call media is encrypted end
to end regardless.

### The public address

Most home connections sit behind a router that translates addresses, so the
relay cannot see its own public address. It has to be told, or it hands
clients an address they cannot reach and calls fail.

- `COTURN_EXTERNAL_IP=detect` (default): detects your public IPv4 address at
  start and checks every `COTURN_ADDRESS_CHECK` seconds (default `60`),
  restarting coturn after two consecutive changed readings. See
  [Detecting the address](#detecting-the-address).
- `COTURN_EXTERNAL_IP=203.0.113.10` (fixed address): accepts a fixed IPv4
  address, an IPv6 address (such as `2001:db8::10`), or coturn's
  `public/private` mapping syntax (such as `203.0.113.10/192.168.1.50` when
  multiple local interfaces are present). Edit and run `up` if the address
  changes.
- `COTURN_EXTERNAL_IP=turn.example.com` (follow a DNS name): resolves the name
  every `COTURN_ADDRESS_CHECK` seconds and restarts coturn (~1 s interruption
  to active calls) after two consecutive changed readings plus DNS TTL.
  IPv4-only; private and CGNAT (`100.64.0.0/10`) answers are refused (so avoid
  split-horizon LAN answers for this name), and transient lookup failures keep
  the current address.

`./eigenmatrix status` shows the active mode and current announced address;
`./eigenmatrix doctor` flags when it has drifted from your live public IP.

#### Detecting the address

With `COTURN_EXTERNAL_IP=detect`, `DATA_DIR/coturn/run.sh` queries up to six
sources in order (`cloudflare-https` `one.one.one.one/cdn-cgi/trace`,
`amazon-https` `checkip.amazonaws.com`, `ipify-https` `api.ipify.org`, plus
`opendns-dns`, `google-dns`, and `cloudflare-dns`) and accepts a public IPv4
address only when **two sources run by different operators agree and at least
one is HTTPS**. Normally the first two HTTPS requests succeed and agree.
Requiring at least one HTTPS answer protects against routers that intercept
outgoing port-53 DNS.

- **Unconfirmed at startup** (offline, disagreement, only DNS, blocked HTTPS,
  or IPv6-only): coturn waits and retries every 10 seconds without guessing;
  `./eigenmatrix logs coturn` shows each source's answer. Set a fixed
  `COTURN_EXTERNAL_IP` or DNS name if outgoing HTTPS is blocked or IPv6-only.
- **Unconfirmed later:** coturn keeps running on its current address; a new
  confirmed address takes effect after two consecutive checks.
- **Private / CGNAT (`100.64.0.0/10`):** rejected. If your router's WAN IP is
  in `100.64.0.0/10`, your ISP uses carrier-grade NAT and cannot forward ports
  to a home relay.

`./eigenmatrix doctor` uses the same multi-source rule from the host.

### Host or bridge networking

- `host` (default): the relay uses the machine's network directly. Any port
  range works, there is no per-port overhead, and the relay sees real client
  addresses. The listening port and relay range must be free on the host.
- `bridge`: the relay runs on the stack's own network and Docker publishes
  the listening port and **every** relay port, one by one. That is fine for a
  small range (a few hundred or fewer) and keeps the relay off the host's
  network. `eigenmatrix` warns above 1000 ports.

Either way the ports are reachable on all of the host's addresses; that is
the point of a relay.

### Hardening

The generated `turnserver.conf` explains each line. In short:

- Only short-lived credentials made by the homeserver from the shared secret
  are accepted. There are no user accounts.
- No TCP relaying (calls do not use it), no admin console, no web admin, no
  TLS listener, no version string in replies.
- The relay refuses to forward traffic to private, loopback, link-local,
  carrier-grade NAT, documentation and multicast ranges (IPv4 and IPv6).
  Without this, anyone holding a call credential could use the relay to
  reach machines on your network.

`COTURN_ALLOWED_PEER_IP` makes exceptions for specific addresses. When does
that matter? When both ends of a call go through this relay, or both people
are on the same network as the relay, the relay ends up forwarding to its
own address, which is a private one:

- With `bridge` networking this is handled for you: the relay's own
  container address is allowed automatically, and only the relay listens
  there.
- With `host` networking, calls between two people on your own network may
  need `COTURN_ALLOWED_PEER_IP=<this machine's LAN address>`. Be aware that
  this lets credential holders send UDP to anything listening on that
  address, so only add it if such calls fail without it.

### Checking it

    ./eigenmatrix status     # the relay answers on UDP and TCP on this machine
    ./eigenmatrix doctor     # the public name resolves and the relay answers there

`doctor` resolves `COTURN_HOST`, compares it with a fixed `COTURN_EXTERNAL_IP`
if you set one, and sends a STUN request over UDP and over TCP to the public
name. With `COTURN_EXTERNAL_IP=detect` or a DNS name, it first checks the
address the running relay hands out against your public address now (the
same lookup as the relay's, or what that name resolves to), and fails when
they differ or when the relay is still waiting for an address. It then
compares the name with that public address and prints a hint when they
differ: the usual reason is a name still proxied by a CDN, which must be
DNS only. A local DNS entry for the name gives the same hint. When the
public address cannot be confirmed, `doctor` says so, lists what each
service answered, and does not compare. Run from inside your own network,
the STUN requests rely on your router
sending traffic for its public address back inside ("hairpin" or "NAT
loopback"); some routers do not, and a failure there does not prove the
relay is unreachable from outside. The real test is a call, see
[Checking it works](#checking-it-works).

`./eigenmatrix logs coturn` shows the relay's log.

## Using a relay you already run

Leave `ENABLE_COTURN=false` and point the homeserver at an external relay. You
need a DNS name pointing to your real public IP (DNS-only behind a CDN), a
listening port (default `3478` TCP/UDP) and UDP relay range (such as
`49152-65535`) forwarded on your router, and a shared secret (`openssl rand
-hex 32`).

### coturn configuration

Minimal `turnserver.conf` with core hardening (no TCP relaying, no multicast,
block private peer ranges; add `allowed-peer-ip=<relay LAN IP>` only if
same-LAN calls require it):

    listening-port=3478
    listening-ip=0.0.0.0
    min-port=49152
    max-port=65535
    realm=turn.example.com
    use-auth-secret
    static-auth-secret=<the shared secret>
    fingerprint
    external-ip=<your public address>
    no-tcp-relay
    no-multicast-peers
    denied-peer-ip=10.0.0.0-10.255.255.255
    denied-peer-ip=172.16.0.0-172.31.255.255
    denied-peer-ip=192.168.0.0-192.168.255.255
    denied-peer-ip=127.0.0.0-127.255.255.255

Keep `external-ip` current if your public IP changes (for Unraid Community
Applications coturn, see
[unraid.md](unraid.md#running-coturn-from-community-applications)), and keep
the relay port range identical on the router.

### Telling the homeserver

Set `TURN_URIS` in `config.env`:

    TURN_URIS=turn:turn.example.com:3478?transport=udp,turn:turn.example.com:3478?transport=tcp

Store the shared secret in the secrets store (recommended, so it stays out of
`config.env`), then run `up`:

    ./eigenmatrix secrets set TURN_SHARED_SECRET
    ./eigenmatrix up

`TURN_SHARED_SECRET` is also accepted in `config.env` (`chmod 600 config.env`)
if you prefer keeping it there; in either case `eigenmatrix` writes it into
the secrets folder (`turn_shared_secret`) for Synapse to read
([security.md](security.md#secret-settings)).

## Checking it works

- From outside your network, confirm the listening port answers:
  `nc -vz turn.example.com 3478` (with the bundled relay,
  `./eigenmatrix doctor` checks UDP and TCP)
- Place a call between two accounts on different networks, for example a
  phone on mobile data and a computer at home. If it connects and you can
  hear each other, the relay is doing its job.
- The relay's log shows a session and an allocation for each call.

What a failing call usually means:
[troubleshooting.md](troubleshooting.md#calls-through-the-turn-relay).
