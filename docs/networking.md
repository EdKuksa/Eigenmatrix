# The stack's network

Every service of the stack is on one Docker network that Docker Compose
makes for it, `<COMPOSE_PROJECT>_default` (`matrix_default` by default).
The services reach each other by name on it; nothing outside the stack
does, apart from your reverse proxy where [reverse-proxy.md](reverse-proxy.md)
says so. Two optional services are not on it: the TURN relay when
`COTURN_NETWORK=host` (runs on the host network) and `music-bot` (runs on its
own isolated `<COMPOSE_PROJECT>_musicbot` network).

## Its range (NETWORK_SUBNET)

By default Docker chooses the network's range of addresses, from its own
pools (`172.17.0.0/16` to `172.31.0.0/16`, then `/20` ranges in
`192.168.0.0/16`). Set `NETWORK_SUBNET` to choose it yourself:

- **A clash with a network of yours.** Docker skips the ranges this
  machine routes to when it makes the network, but a VPN or a local
  network that comes later can overlap it. The containers then cannot
  reach that network (a mail server, a sign-in provider, a database on it).
  `doctor` says so (below).
- **Many stacks on one machine.** Docker's default pools hold about 30
  networks. With many compose projects they run out, and Docker refuses
  to make the next one. A small range of your own for each stack takes
  nothing from those pools.

```
NETWORK_SUBNET=10.123.0.0/24
```

The value is a private IPv4 range in CIDR notation, written with its first
address: inside `10.0.0.0/8`, `172.16.0.0/12` or `192.168.0.0/16`, from
`/16` (65536 addresses) to `/28` (16).

### How large

Docker gives no container the first and last address of the range, and the
second is the network's gateway. Besides one address for each container of
the stack, `eigenmatrix` keeps one for its own short-lived containers (the
`email test`, `doctor`'s look at the database passwords, the move to the
sign-in service). The containers on the network:

| What | Containers |
|---|---|
| always | the homeserver, `edge` |
| `DATABASE=bundled` | PostgreSQL |
| `ENABLE_ELEMENT`, `ENABLE_WELLKNOWN` | one each |
| each additional web client (`hydrogen`, `cinny`, `sable`, `schildichat`, `fluffychat`, `commet`, `wizardchat`) | one (up to 7) |
| `ENABLE_COTURN` with `COTURN_NETWORK=bridge` | the relay |
| `ENABLE_CALLS` | three (the media server, the authorisation service, the call proxy) |
| `ENABLE_WEBHOOKS`, `AUTH=mas` | one each |
| each ecosystem service (`ENABLE_DRAUPNIR`, `ENABLE_SYGNAL`, `ENABLE_NTFY`, `ENABLE_MAUBOT`, `ENABLE_AI_BOT`, `ENABLE_FETCHERY_BOT`) | one (up to 6; `music-bot` uses its own isolated `${COMPOSE_PROJECT}_musicbot` network) |
| Synapse workers (when a worker topology is active) | managed Valkey (unless `REDIS_MODE=external`) plus each active worker (up to 16 workers + 1 Valkey = 17 containers) |
| each bridge switched on | one (up to 15) |

So the default services (five containers) need 9 addresses, and a `/28`
(16 addresses) holds them with up to 7 additional containers (for example 7
bridges). A core stack with calls, coturn (`bridge`), webhooks, MAS, Element
Web, and all 15 bridges has 26 containers and needs 30 addresses: a `/27`
(32 addresses). With every optional service enabled at maximum (all 8 web
clients, all 15 bridges, 6 default-network ecosystem services, managed Valkey,
and 16 Synapse workers) a stack reaches 56 containers and needs 60 addresses: a
`/26` (64 addresses). `up` refuses a range too small for what is switched on,
saying how many addresses it needs.

### What up checks

Before anything is written, `up` (and every command that writes the
configuration: `render`, `update`, `rollback`) refuses a `NETWORK_SUBNET`
that overlaps:

- another Docker network (it names the network; `PROXY_NETWORK` among
  them). Docker gives two networks no address in common.
- a route of this machine (it names the range and the interface): a
  local network or a VPN. The routes are the kernel's main table, as
  `ip route` shows it, without the default route and Docker's own
  bridges.

### Changing it

Docker cannot change the range of a network. When `NETWORK_SUBNET`
changes (set, changed or emptied), the next `up` says so and removes every
container of the stack together with the network (`docker compose down`),
then makes both anew on the new range. The data stays where it is; the
services are down for as long as they take to start.

A container that is not the stack's, connected to the network by hand,
keeps Docker from removing it. `up` then names it and changes nothing:
take it off with `docker network disconnect <COMPOSE_PROJECT>_default
<container>` and run `up` again.

## What follows the range

- **The client's address.** With the web ports published (no
  `PROXY_NETWORK`), `edge` trusts the network's gateway, through which a
  reverse proxy on this machine arrives, and reads it from its own routes
  each time it starts ([reverse-proxy.md](reverse-proxy.md#the-clients-address)).
- **Link previews.** With `URL_PREVIEWS=true` the
  homeserver never fetches a preview from the stack's network or any attached
  external integration network: Eigenmatrix automatically adds the subnets of
  `<COMPOSE_PROJECT>_default`, `PROXY_NETWORK`, `REDIS_NETWORK` (when
  `REDIS_MODE=external`), and `FETCHERY_NETWORK` (when
  `ENABLE_FETCHERY_BOT=true`) to Synapse's `url_preview_ip_range_blacklist`
  alongside the built-in private/reserved ranges
  ([homeserver.md](homeserver.md#link-previews)).

## Dedicated and optional external Docker networks

In addition to `<COMPOSE_PROJECT>_default` and `PROXY_NETWORK`, Eigenmatrix
supports isolated and companion Docker networks for specific integrations:

| Network / Setting | Attached services | Purpose and isolation boundary |
|---|---|---|
| `${COMPOSE_PROJECT}_musicbot` (managed automatically when `ENABLE_MUSIC_BOT=true`) | `music-bot`, `edge` (internal `18008`) | Isolates `music-bot` off `<COMPOSE_PROJECT>_default` so user-supplied `!play` URLs cannot reach PostgreSQL, Valkey, MAS, Synapse admin endpoints, or bridges; `music-bot` reaches MatrixRTC LiveKit signaling externally via `CALLS_HOST` (`LIVEKIT_SERVICE_URL`) ([ecosystem.md](ecosystem.md#matrix-music-bot-matrix-music-bot)) |
| `REDIS_NETWORK` (existing external bridge/overlay network) | `synapse` and active Synapse workers | Connects Synapse to an external Redis/Valkey container in another local Docker stack; subnet is added to `url_preview_ip_range_blacklist` ([workers.md](workers.md#external-redis-or-valkey-redis_modeexternal)) |
| `FETCHERY_NETWORK` (existing external bridge/overlay network) | `fetchery-bot` | Connects `fetchery-bot` directly to a local Fetchery container (skipping the loopback webhook port); subnet is added to `url_preview_ip_range_blacklist` ([ecosystem.md](ecosystem.md#fetchery-matrix-bot-fetchery-matrix)) |
| `MUSIC_BOT_MEDIA_NETWORK` (existing external bridge/overlay network) | `music-bot` only | Connects `music-bot` to a local media server (such as Navidrome or Jellyfin) without attaching Synapse or any other stack container to that network |

Eigenmatrix joins `REDIS_NETWORK`, `FETCHERY_NETWORK`, and
`MUSIC_BOT_MEDIA_NETWORK` as existing external `bridge` or `overlay` networks
(refusing `host`, `macvlan`, or `ipvlan` networks) and never creates or removes
them.

## doctor

In its section `network`, `doctor` shows the network's range, and fails
when `NETWORK_SUBNET` is set and the network is on another range (the next
`up` makes it anew). For each route of this machine that overlaps the
range it gives a hint, naming the route and its interface
([monitoring.md](monitoring.md#the-checks)).

## IPv6

The stack's network has IPv4 only. The services listen on IPv4 inside it
([hosts.md](hosts.md)).
