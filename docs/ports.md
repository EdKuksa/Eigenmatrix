# Ports

Every port this stack uses, in one place: which ones your router must
forward and how, which ones only your reverse proxy talks to, and which
never leave the server.

Run `./eigenmatrix status` to see the ports your own setup uses. The numbers
below are the defaults; most live in `config.env`, while `WEBHOOKS_PORT`,
`MAUBOT_PORT`, `FETCHERY_BOT_WEBHOOK_PORT`, `BRIDGE_EMAIL_SMTP_PORT`, and
`BRIDGE_IRC_PORT` live in `integrations.env`.

## 1. Forward on your router

These are the only ports that must be reachable from the internet directly.
For TURN and LiveKit media ports, forward each external port to the **same**
internal port number on the machine running the stack. For Postmoogle
(`BRIDGE_EMAIL_SMTP_PORT`), routers typically forward external port `25` to
`BRIDGE_EMAIL_SMTP_PORT` (default `2525`, which binds `BIND_ADDRESS`, default
`127.0.0.1` — bind a LAN IP or `0.0.0.0` to receive directly from a router, or
relay from a local MTA on `127.0.0.1`).

| Port (default) | Protocol | Needed when | For | Setting |
|---|---|---|---|---|
| 80 | TCP | `PROXY_MODE=bundled` (HTTP redirect / `PROXY_ACME_CHALLENGE=http`) | bundled Traefik v3 HTTP entrypoint (set e.g. `18080` on Unraid and forward `80 -> 18080`) | `PROXY_HTTP_PORT` |
| 443 | TCP | always | all web traffic, to your reverse proxy (or bundled Traefik v3; set e.g. `18443` on Unraid and forward `443 -> 18443`) | `PROXY_HTTPS_PORT` (bundled) or your proxy's |
| 3478 | TCP and UDP | `ENABLE_COTURN=true` | TURN relay: one-to-one calls | `COTURN_PORT` |
| 49160-49459 | UDP | `ENABLE_COTURN=true` | TURN relay: the relayed media | `COTURN_RELAY_PORTS` |
| 7881 | TCP | `ENABLE_CALLS=true` | group calls and Element X calls: media when UDP is blocked | `CALLS_TCP_PORT` |
| 7882 | UDP | `ENABLE_CALLS=true` | group calls and Element X calls: media | `CALLS_UDP_PORT` |
| 2525 | TCP | `BRIDGE_EMAIL=true` (receiving external SMTP) | Postmoogle incoming SMTP (binds `BIND_ADDRESS`, default `127.0.0.1`; forward external port `25` or relay from a local MTA; [bridges/email.md](bridges/email.md)) | `BRIDGE_EMAIL_SMTP_PORT` (`integrations.env`) |

Nothing else. In particular:

- **No port 8448.** Other Matrix servers reach yours on 443, because the
  lookup files on your main domain tell them to.
- **Other bridges and webhooks need no forwards.** All other bridges connect
  outwards; webhooks arrive through the reverse proxy. Only the optional email
  bridge (`BRIDGE_EMAIL=true`, Postmoogle) listens for incoming SMTP.
- **A plain text-chat server needs only 443**, which you already forward if
  you run a reverse proxy.

### Adding the forwards

Give the machine running the stack a fixed LAN address (a DHCP reservation),
so the forwards keep pointing at it. On most routers, create one port-forward
entry per applicable row above (name, external port/range, server LAN IP,
internal port/range, and protocol).

**UniFi Network:** open **Settings -> Policy Engine -> Policy Table -> Create
New Policy**, switch the policy type to **Port Forwarding**, and enter one rule
per row (writing ranges as `49160-49459`, source `Any`, on your WAN interface).
The same Policy Table also supports local **DNS Host (A)** records if you want
a stable LAN hostname for your server.

## 2. Reached by your reverse proxy only

Plain HTTP, published on `BIND_ADDRESS` (default `127.0.0.1`) by `edge`,
the stack's one way in, which passes each request on to its service
([reverse-proxy.md](reverse-proxy.md#what-edge-does)). With
`PROXY_NETWORK` none of them is published: the proxy reaches them by name
on its Docker network. With `PROXY_TLS=true` they speak HTTPS.
[reverse-proxy.md](reverse-proxy.md#between-the-proxy-and-the-stack)
compares the three. Do **not** forward these on the router. Each gets a
proxy host with HTTPS in front ([reverse-proxy.md](reverse-proxy.md)).

| Port (default) | Public address it serves | Needed when | Setting |
|---|---|---|---|
| 8008 | `https://matrix.example.com/` | always | `SYNAPSE_PORT` |
| 8080 | `https://element.example.com/` | `ENABLE_ELEMENT=true` (default) | `ELEMENT_PORT` |
| 8081 | `https://example.com/.well-known/matrix/` | `ENABLE_WELLKNOWN=true` (default) | `WELLKNOWN_PORT` |
| 8082 | `https://rtc.example.com/` (WebSockets on) | `ENABLE_CALLS=true` | `CALLS_PORT` |
| 8084 | `https://hooks.example.com/` | `ENABLE_WEBHOOKS=true` | `WEBHOOKS_PORT` (`integrations.env`) |
| 8085 | `https://auth.example.com/` (the sign-in service) | `AUTH=mas` | `MAS_PORT` |
| 8088 | `https://push.example.com/` (Sygnal push gateway) | `ENABLE_SYGNAL=true` | `SYGNAL_PORT` |
| 8089 | `https://ntfy.example.com/` (WebSockets on; ntfy UnifiedPush) | `ENABLE_NTFY=true` | `NTFY_PORT` |
| 8090 | `https://maubot.example.com/` (Maubot management UI) | `ENABLE_MAUBOT=true` | `MAUBOT_PORT` (`integrations.env`) |
| 8091 | `https://hydrogen.example.com/` (Hydrogen web client) | `ENABLE_HYDROGEN=true` | `HYDROGEN_PORT` |
| 8092 | `https://cinny.example.com/` (Cinny web client) | `ENABLE_CINNY=true` | `CINNY_PORT` |
| 8093 | `https://sable.example.com/` (Sable web client) | `ENABLE_SABLE=true` | `SABLE_PORT` |
| 8094 | `https://schildichat.example.com/` (SchildiChat Web client) | `ENABLE_SCHILDICHAT=true` | `SCHILDICHAT_PORT` |
| 8095 | `https://fluffychat.example.com/` (FluffyChat Web client) | `ENABLE_FLUFFYCHAT=true` | `FLUFFYCHAT_PORT` |
| 8096 | `https://commet.example.com/` (Commet Web client) | `ENABLE_COMMET=true` | `COMMET_PORT` |
| 8097 | `https://wizardchat.example.com/` (WizardChat web client) | `ENABLE_WIZARDCHAT=true` | `WIZARDCHAT_PORT` |

With `AUTH=mas`, `edge` passes the classic login routes on `SYNAPSE_PORT`
to the sign-in service and everything else to the homeserver
([authentication.md](authentication.md#how-sign-in-works)).

With `BIND_ADDRESS=0.0.0.0` (or a LAN address) and neither `PROXY_NETWORK` nor
`PROXY_TLS=true`, these ports are open to your whole local network without
encryption, and `status` and `doctor` warn about it. The ways to close it, and
what each protects against:
[reverse-proxy.md](reverse-proxy.md#between-the-proxy-and-the-stack).

**Fetchery bot loopback webhook port (`8098`, `FETCHERY_BOT_WEBHOOK_PORT` in
`integrations.env`):** unlike the 16 `edge` roles above, `fetchery-bot` is
never routed through `edge` or attached to `PROXY_NETWORK`. When
`ENABLE_FETCHERY_BOT=true` and both `PROXY_NETWORK` and `FETCHERY_NETWORK` are
unset, `fetchery-bot` publishes port `8098` directly on `127.0.0.1`
(`127.0.0.1:8098 -> fetchery-bot:8090`), ignoring `BIND_ADDRESS` and
`PROXY_TLS`. When `FETCHERY_NETWORK` is set, Fetchery reaches
`http://fetchery-bot:8090` directly over that shared network with no host port
published ([ecosystem.md](ecosystem.md#fetchery-matrix-bot-fetchery-matrix)).

The call media ports of section 1 are always published on all addresses,
because the router forwards them to the host's LAN address. The TURN
relay's are open on all addresses too: it runs on the host's network by
default (`COTURN_NETWORK=host`), and with `bridge` Docker publishes them
([turn.md](turn.md#host-or-bridge-networking)). `PROXY_NETWORK` and
`PROXY_TLS` do not change them.

## 3. Inside the stack only

Never published; listed so that a port scan or a log line makes sense.

| Port | Service |
|---|---|
| 5432 | PostgreSQL (bundled database) |
| 6379 | Managed Valkey replication bus (`valkey:6379`, when `REDIS_MODE=managed` or `auto` with Synapse workers; [workers.md](workers.md)) |
| 7880 | LiveKit signalling, behind the bundled call proxy |
| 8080 | `lk-jwt` (call authorisation service, behind `rtc-proxy`), `draupnir` (`/healthz` health listener), `wellknown`, `rtc-proxy`, `ntfy`, `mas`, and the seven extra web clients (behind `edge`) |
| 8083, 8084, 8085, 8086, 9093 | Synapse worker HTTP listeners (`synapse-worker-*`/`synapse-client-*` on `8083`, `synapse-federation-reader-*` on `8084`, `synapse-media-worker` on `8085`, `synapse-event-persister-*` on `8086`) and internal HTTP replication/health listener (`9093` on main and workers), behind `edge` ([workers.md](workers.md)) |
| 18008 | `edge` internal-only homeserver/media proxy, opened whenever `ENABLE_AI_BOT=true`, `ENABLE_MUSIC_BOT=true`, `BRIDGE_EMAIL=true`, or the Synapse media worker is enabled (never exposed to `PROXY_NETWORK`) |
| 8090 | Fetchery Matrix bot internal webhook and `/healthz` listener (`ENABLE_FETCHERY_BOT=true`; [ecosystem.md](ecosystem.md#fetchery-matrix-bot-fetchery-matrix)) |
| 9993 | webhook service (`hookshot`), as the homeserver reaches it |
| 5000 | Sygnal push gateway, behind `edge` (`ENABLE_SYGNAL=true`) |
| 29316 | Maubot management and plugin server, behind `edge` (`ENABLE_MAUBOT=true`) |
| 8081 | the sign-in service's admin API and health check, for `eigenmatrix` (`AUTH=mas`) |
| 80, 8008, 9000 | `element` (`80`), `synapse` (`8008`), and `hookshot` (`9000`) behind `edge` |
| 9898 (or `BRIDGE_IRC_PORT`), 113, 29300s | bridges inside the stack: Heisenbridge defaults to `9898` (plus optional built-in identd on `113` when `BRIDGE_IRC_IDENTD=true`); mautrix bridges use ports in the `29300`s |

## Before you start: are the ports free?

    ss -lntu | grep -E ':(2525|3478|7881|7882|8008|808[0124589]|809[0-8]) '

No output means free. Anything listed is in use by another program: pick
another number with the setting from the tables, and use that number
wherever the docs show the default. Common clashes:

- **3478** is used by Nextcloud Talk and by most other TURN servers.
- **8080 and 8081** are popular with other web applications.
- **49152-65535** is the default range of a separately installed coturn;
  the bundled relay's default range lies inside it. If you run both, give
  the bundled one a port and a range of its own
  ([unraid.md](unraid.md#if-you-already-run-coturn-from-community-applications)).

`up` checks this itself before it creates anything, and names the port,
what holds it and the setting to change
([setup.md](setup.md#more-than-one-server-on-one-machine)).

## Checking from outside

- TCP ports: from a phone on mobile data or an online port checker, the
  forwarded TCP ports should accept a connection.
- UDP ports cannot be checked that way. A call between two devices on
  different networks is the test.
- `./eigenmatrix doctor` checks what can be checked from the server itself:
  the relay's ports at `COTURN_HOST`, and the call media TCP port at the
  address the media server announces (`CALLS_PUBLIC_IP`, or the one it
  found when it started), never at `CALLS_HOST`, which may point at a CDN.
  It prints the address it tried and where that came from. From the server
  these checks reach your own public address only if the router supports
  NAT loopback, so a failure there is not conclusive; a port checker from
  outside is. For the call UDP port, `doctor` reports after a call whether
  participants connected over UDP ([calls.md](calls.md#checking-it)).

## Outgoing connections

The stack also connects out, which matters only behind a strict outgoing
firewall: HTTPS (443) and, for some servers, 8448 to other Matrix servers;
the networks your bridges talk to; with `AUTH=mas` and a provider, the
provider's issuer (the sign-in service fetches its metadata, keys and
tokens there, and `doctor` its metadata); image registries when installing
or updating; and DNS. With `COTURN_EXTERNAL_IP=detect` the TURN relay asks
for your public address once a minute (`COTURN_ADDRESS_CHECK`): normally two
HTTPS requests (443), to `one.one.one.one` and `checkip.amazonaws.com`, and
only if those do not settle it also `api.ipify.org` and three DNS queries (53)
to OpenDNS, Google and Cloudflare. `./eigenmatrix doctor` makes the same
lookup when it needs your public address. See
[turn.md](turn.md#detecting-the-address).
