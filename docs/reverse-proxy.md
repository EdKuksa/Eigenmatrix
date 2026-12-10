# Reverse proxy

Eigenmatrix supports two reverse-proxy modes via `PROXY_MODE` in `config.env`:

- **No existing reverse proxy (`PROXY_MODE=bundled`):** Eigenmatrix runs a
  hardened, non-root **Traefik v3** container that automatically obtains and
  renews Let's Encrypt HTTPS certificates (`HTTP-01`, `TLS-ALPN-01`, or **100+
  built-in Lego `DNS-01` providers** such as Cloudflare, DuckDNS, Route53,
  Porkbun, and Hetzner) and routes every enabled Matrix hostname to `edge` over
  the internal Docker network — with **zero `/var/run/docker.sock` mount**.
- **Existing reverse proxy (`PROXY_MODE=external`, default):** Keep your
  existing Nginx Proxy Manager (NPM), Caddy, nginx, or external Traefik and
  generate exact copy-paste configs populated from your live `config.env` with:

      ./eigenmatrix proxy recipe npm
      ./eigenmatrix proxy recipe caddy
      ./eigenmatrix proxy recipe nginx
      ./eigenmatrix proxy recipe traefik

  You can also press `[r]` inside the TUI Proxy step to view or save your
  recipe directly.

## Built-in reverse proxy (Traefik v3 + Let's Encrypt)

Set `PROXY_MODE=bundled` in `config.env` when you want Eigenmatrix to terminate
public HTTPS directly (cannot be combined with `PROXY_NETWORK`,
`PROXY_CONTAINER`, or `PROXY_TLS=true`):

    PROXY_MODE=bundled
    PROXY_ACME_EMAIL=admin@example.com
    PROXY_ACME_CHALLENGE=http
    PROXY_HTTP_PORT=80
    PROXY_HTTPS_PORT=443

### Challenge modes (`PROXY_ACME_CHALLENGE`)

- **`http` (default):** Standard Let's Encrypt HTTP-01 on `PROXY_HTTP_PORT`
  (requires port 80 reachable from the internet; redirects all HTTP to HTTPS).
- **`tls`:** Let's Encrypt TLS-ALPN-01 on `PROXY_HTTPS_PORT` (only port 443
  needed).
- **`dns`:** Let's Encrypt DNS-01 using any of the 100+ Lego providers built
  into the official `traefik:v3` image — ideal when your ISP blocks port 80,
  when running behind split-horizon LAN DNS, or on Unraid:

      PROXY_ACME_CHALLENGE=dns
      PROXY_ACME_DNS_PROVIDER=cloudflare

  Store the provider's API credentials inside the secrets store (never in
  `config.env` or `docker inspect`):

      ./eigenmatrix secrets set PROXY_ACME_DNS_ENV

  Enter one or more key/value lines required by your Lego DNS provider (for
  example `CF_DNS_API_TOKEN` for Cloudflare or `DUCKDNS_TOKEN` for DuckDNS).
  Traefik loads the file from `/run/secrets/proxy_acme_dns_env` at startup
  (parsed line-by-line without shell evaluation so tokens containing `$`, `;`,
  `&`, or `#` are preserved verbatim) and stores ACME certificates in
  `DATA_DIR/proxy/traefik/acme/acme.json` (`0600`, `RUN_UID`), which persists
  across reboots even under encrypted `secrets.age` and is automatically
  included in `./eigenmatrix backup`. Traefik communicates with `edge` over an
  isolated internal Docker network (`traefik_edge`) and is not attached to the
  main stack network.

### TLS, timeouts, custom ports & Unraid

Bundled Traefik enforces **TLS 1.2 minimum** with strict SNI (`sniStrict: true`)
and AEAD cipher suites, attaches an **HSTS** header (`max-age=31536000`) to
every HTTPS router, and sets `600s` read/write/response-header timeouts so
long-lived Matrix `/sync` polls and Element Call / ntfy WebSockets stay open
cleanly.

Traefik listens on unprivileged ports `:8080` and `:8443` internally as
`RUN_UID:RUN_GID` (`read_only: true`, `cap_drop: ALL`, `pids_limit: 512`), while
Docker publishes `PROXY_HTTP_PORT` and `PROXY_HTTPS_PORT`. On Unraid (where the
WebGUI occupies 80/443), set custom host ports such as `PROXY_HTTP_PORT=18080`
and `PROXY_HTTPS_PORT=18443` and port-forward `80 -> 18080` and `443 -> 18443`
on your router — or use `PROXY_ACME_CHALLENGE=dns` so port 80 does not need to
be forwarded at all.

If a CDN or load balancer sits in front of bundled Traefik, add its CIDRs to
`PROXY_TRUSTED_PROXIES`.

---

## External reverse proxy (`PROXY_MODE=external`)

Your external reverse proxy terminates HTTPS for the world and forwards each
name to the stack. By default the stack's side of that is plain HTTP on ports
published on `BIND_ADDRESS` (`127.0.0.1`). Run
`./eigenmatrix proxy recipe <npm|caddy|nginx|traefik>` for an exact config
populated with your domains and enabled services, or follow the verified
recipes below (each recipe is verified automatically by the
[test suite](../test/README.md)). See
[Between the proxy and the stack](#between-the-proxy-and-the-stack) for
`PROXY_NETWORK` and `PROXY_TLS`, and
[Tailscale (Serve and Funnel)](#tailscale-serve-and-funnel) for Tailscale.

## What to route

`edge` serves up to 16 web roles, each on its own port: 6 core services, 7
optional extra web clients, and 3 optional ecosystem HTTP services.

### Core services

| Public address | Forward to | Needed |
|---|---|---|
| `https://MATRIX_HOMESERVER_HOST/` | `http://HOST:SYNAPSE_PORT` (`8008`) | always: client and federation traffic |
| `https://ELEMENT_HOST/` | `http://HOST:ELEMENT_PORT` (`8080`) | with Element Web (`ENABLE_ELEMENT=true`, default) |
| `https://MATRIX_SERVER_NAME/.well-known/matrix/` | `http://HOST:WELLKNOWN_PORT` (`8081`) | with the lookup files (`ENABLE_WELLKNOWN=true`, default). Only this path; the rest of your main domain is untouched. |
| `https://CALLS_HOST/` | `http://HOST:CALLS_PORT` (`8082`), with WebSocket upgrades allowed | with `ENABLE_CALLS=true` |
| `https://WEBHOOKS_HOST/` | `http://HOST:WEBHOOKS_PORT` (`8084`) | with `ENABLE_WEBHOOKS=true` |
| `https://MAS_HOST/` | `http://HOST:MAS_PORT` (`8085`) | with `AUTH=mas` ([authentication.md](authentication.md)). The homeserver's entry stays as it is: `edge` hands older clients' sign-in routes (`/_matrix/client/*/login`, `/logout`, `/refresh`) to MAS ([What edge does](#what-edge-does)). |

### Extra web clients and ecosystem services

Add a standard HTTPS proxy entry (like the Element Web recipe below) for each
optional web client or ecosystem service you enable:

| Role | Public address | Forward to (default port) | Settings file | Notes |
|---|---|---|---|---|
| `hydrogen` | `https://HYDROGEN_HOST/` | `http://HOST:HYDROGEN_PORT` (`8091`) | `config.env` | `ENABLE_HYDROGEN=true` ([clients.md](clients.md)) |
| `cinny` | `https://CINNY_HOST/` | `http://HOST:CINNY_PORT` (`8092`) | `config.env` | `ENABLE_CINNY=true` |
| `sable` | `https://SABLE_HOST/` | `http://HOST:SABLE_PORT` (`8093`) | `config.env` | `ENABLE_SABLE=true` |
| `schildichat` | `https://SCHILDICHAT_HOST/` | `http://HOST:SCHILDICHAT_PORT` (`8094`) | `config.env` | `ENABLE_SCHILDICHAT=true` |
| `fluffychat` | `https://FLUFFYCHAT_HOST/` | `http://HOST:FLUFFYCHAT_PORT` (`8095`) | `config.env` | `ENABLE_FLUFFYCHAT=true` |
| `commet` | `https://COMMET_HOST/` | `http://HOST:COMMET_PORT` (`8096`) | `config.env` | `ENABLE_COMMET=true` |
| `wizardchat` | `https://WIZARDCHAT_HOST/` | `http://HOST:WIZARDCHAT_PORT` (`8097`) | `config.env` | `ENABLE_WIZARDCHAT=true` |
| `sygnal` | `https://SYGNAL_HOST/` | `http://HOST:SYGNAL_PORT` (`8088`) | `config.env` | `ENABLE_SYGNAL=true` ([ecosystem.md](ecosystem.md)); `edge` exposes only `/_matrix/push/v1/notify` |
| `ntfy` | `https://NTFY_HOST/` | `http://HOST:NTFY_PORT` (`8089`) | `config.env` | `ENABLE_NTFY=true`; allow WebSocket upgrades |
| `maubot` | `https://MAUBOT_HOST/` | `http://HOST:MAUBOT_PORT` (`8090`) | `integrations.env` | `ENABLE_MAUBOT=true` |

Most ports live in `config.env`; `WEBHOOKS_PORT` and `MAUBOT_PORT` live in
`integrations.env` ([ports.md](ports.md#2-reached-by-your-reverse-proxy-only)).
Until `./eigenmatrix up` has run, these addresses answer with error 502 (Bad
Gateway), which only means nothing is listening behind the proxy yet.

`HOST` is the machine running the stack as seen from the proxy: with the
proxy on the same machine outside Docker, `127.0.0.1`. For a proxy in a
container or on another machine, `127.0.0.1` does not work (inside the
proxy's container it means the container itself), and publishing the plain
ports on the network is the weakest choice: see
[Between the proxy and the stack](#between-the-proxy-and-the-stack) for
`PROXY_NETWORK` (forward to names instead of `HOST:PORT`) and `PROXY_TLS`
(`https://` instead of `http://`). The examples below are for the default.

The DNS records for these names are in [setup.md](setup.md#step-1-dns).

## Settings the proxy needs

- **Large request bodies** on the homeserver's entry. Allow at least
  `MAX_UPLOAD_SIZE` (nginx: `client_max_body_size 50M;`): a lower limit
  refuses uploads the homeserver would take. Above `MAX_UPLOAD_SIZE`,
  `edge` refuses an upload itself ([What edge does](#what-edge-does)).
- **Forwarded headers.** Put the address the proxy saw last in
  `X-Forwarded-For` (or only that address there), and take no address a client wrote (in `X-Forwarded-For`,
  `X-Real-IP` or `Forwarded`) for the client's own. The stack believes the
  proxy only if it trusts it: one on this machine or on the shared network
  by itself, one elsewhere once its address is in `PROXY_TRUSTED`
  ([The client's address](#the-clients-address)).
- **Nothing to block.** The homeserver's admin API and its other internal
  addresses answer 404 already ([What edge does](#what-edge-does)).
  Blocking more in your proxy is up to you; keep `/_synapse/client/`,
  which has pages people open.
- **Long-lived requests.** Apps wait for new messages in requests that
  stay open for as long as the app asks, usually 30 seconds; a read
  timeout of 90 seconds avoids spurious errors.
- **No path rewriting** for `/_matrix` and `/_synapse/client`.
- **The call services' entry** allows WebSocket upgrades and has a read
  timeout of at least two minutes: the signalling connection stays open for
  the whole call. The bundled `rtc-proxy` does the path routing
  (`/livekit/jwt/` and `/livekit/sfu/`), so no path rules are needed in your
  proxy.
- **No sign-in page in front.** With `AUTH=mas`, put no forward-auth proxy
  (an Authentik outpost, oauth2-proxy) in front of the homeserver's or the
  sign-in service's name: apps and other servers call them without a
  browser ([authentication.md](authentication.md#how-sign-in-works)).
- **Certificates.** Federation needs HTTPS with a certificate other
  servers trust. A CDN's origin-only certificate is fine as long as the CDN
  is in front ([setup.md](setup.md#behind-cloudflare-or-another-cdn)). The
  certificate for the bare domain must cover the bare domain itself (a
  wildcard for `*.example.com` alone does not).

## What edge does

Whatever the layout, your proxy reaches the stack through one small nginx
container of the stack, `edge`: it serves every web port and passes each
request on to its service, which publishes nothing itself
([the layouts](#the-three-layouts)). On the way:

- **The homeserver's internal APIs stay inside.** Every address under
  `/_synapse/` answers 404, except `/_synapse/client/`, the homeserver's
  pages for people (single sign-on, the password reset link, the link to
  stop notification e-mails). That keeps the homeserver's admin API
  (`/_synapse/admin/`) and, with `AUTH=mas`, its API for the sign-in
  service off the internet. `eigenmatrix` and the other services reach the
  homeserver inside the stack; [users.md](users.md#the-admin-api) says how
  you reach the admin API yourself.
- **Uploads above `MAX_UPLOAD_SIZE`** (to the homeserver's
  `/_matrix/media/.../upload`) are refused with 413 before any of the
  body is passed on, with the homeserver's own error (`M_TOO_LARGE` in
  JSON), so apps show their usual message. Other requests pass whatever their size, each service
  judging its own.
- **With `AUTH=mas`, the older clients' sign-in routes** on the homeserver's
  port (`/_matrix/client/*/login`, `/logout`, `/refresh`) go to the sign-in
  service.
- **Synapse worker routing** ([workers.md](workers.md)): when Synapse workers
  are enabled, `edge` routes client sync/read traffic to client or generic
  workers (`:8083`), incoming federation to federation readers (`:8084`), media
  uploads/downloads/thumbnails/previews to the media worker (`:8085`), and
  room-write endpoints to event persisters (`:8086`) using nginx `split_clients`
  (request-ID load balancing for client and federation pools; deterministic
  room-ID hash affinity for event persisters).
- **Internal homeserver listener (`:18008`)**: when `ENABLE_AI_BOT=true`,
  `ENABLE_MUSIC_BOT=true`, `BRIDGE_EMAIL=true`, or the Synapse media worker is
  enabled, `edge` opens an unexposed internal listener on port `18008` so
  internal bots, bridges, and services reach Synapse (and `synapse-media-worker`
  for media) on the stack network while blocking `/_synapse/*`. When
  `PROXY_NETWORK` is set, `edge` explicitly denies `PROXY_NETWORK` subnets on
  `:18008`.
- **Service-specific path rules**:
  - `sygnal`: exposes **only** `/_matrix/push/v1/notify`; every other path
    returns 404.
  - `webhooks`: forwards `/bridge_oauth/` (rewriting the prefix away) when
    native GitHub or Jira OAuth is configured, and returns 404 otherwise.
  - `element`: serves `/custom/` (`custom/element-assets/`) with
    `Content-Security-Policy: sandbox`, `X-Content-Type-Options: nosniff`, and
    `Cache-Control: no-cache` ([clients.md](clients.md#your-own-logo-and-background)).
- **The client's address** is the one `edge` decides, as below.
- **Nothing else a client says about earlier hops** reaches a service: `edge`
  removes `Forwarded`, `X-Forwarded-Host`, `X-Forwarded-Port`,
  `X-Forwarded-Server`, `X-Forwarded-Prefix`, `X-Forwarded-Scheme`,
  `X-Forwarded-Ssl`, `X-Forwarded-Uri`, `X-Forwarded-Method`,
  `X-Forwarded-Client-Cert`, `X-Original-URL` and
  `X-Original-Forwarded-For`, and sets `X-Forwarded-Proto` to `https` and
  `X-Real-IP` to the client's address.

`edge`'s log (`./eigenmatrix logs edge`) has a line per request with the
client's address, the hop it came from and the path without its query
(some clients put their access token there). `eigenmatrix` tests every
nginx config it writes (`edge`, `rtc-proxy`, `wellknown`, and extra-client
nginx configs such as Commet Web) with `nginx -t` in the nginx image before
replacing the file; one nginx refuses stops `up` with nginx's message, and
nothing is started or restarted.

The call services' entry passes only what call clients use: the
authorisation service's endpoints under `/livekit/jwt/`, and the media
server's signalling connection under `/livekit/sfu/` (`/rtc` and `/rtc/v1`,
each with its `/validate` check), and its room API, which the
authorisation service reaches at that public address with the server's
key. The media server's other APIs (recording, streaming in, phone calls,
agents) answer 404.

### The client's address

The homeserver counts some limits per client address, sign-ins above all
(after five in a short time it slows further ones from that address to
about one every five minutes), and records the address of each session. It
takes the address from the `X-Forwarded-For` header your proxy adds. A
client can send that header too, and some proxies (Nginx Proxy Manager
among them) add their own entry to what the client sent instead of
replacing it. The homeserver reads the first address of the header, so on
its own it would let a client choose the address it is counted under, and
get round the limits.

So `edge` believes `X-Forwarded-For` only from the hops it trusts, and
gives the homeserver and every other service exactly one address: the last
one in the header that is not a trusted hop's. From any other hop, the hop
itself is the client.

| Layout | Trusted without a setting |
|---|---|
| Published ports (the default, and `PROXY_TLS` without `PROXY_NETWORK`) | a proxy on this machine: connections from the machine itself to the published ports arrive from the stack network's gateway, which `edge` reads when it starts; so, usually, do those of a container on this machine that connects to the machine's address (it depends on Docker's settings) |
| Shared network (`PROXY_NETWORK`) | the containers on that network, but not its gateway: what reaches your proxy from this machine arrives from there |
| A proxy on another machine | nothing |

`PROXY_TRUSTED` adds addresses or address ranges, separated by commas: your
proxy's address as the stack sees it, such as `PROXY_TRUSTED=192.0.2.20`.
IPv6 ranges of the shared network are not trusted by themselves; name them
there if your proxy reaches `edge` over IPv6. `edge` reads the shared
network's ranges when `up` writes its config: after making that network
anew with another range, run `./eigenmatrix up`.

A proxy that is not trusted works, but the homeserver then counts every
client as the proxy: the sign-in limit applies to all of them together, and
session lists show the proxy's address. A program on this machine that
connects to the published ports (and usually a container here that reaches
them by the machine's address), and on the shared network any container
there, is trusted like a proxy: it can name any address.

A trusted proxy is trusted to report the address it saw honestly. `edge`
sees only what the proxy sends: if the proxy took an address a client wrote
for the client's own (in `X-Forwarded-For`, `X-Real-IP`, `Forwarded` or a
header of a CDN) and put it last in `X-Forwarded-For`, it looks to `edge`
exactly like an address the proxy saw, and `edge` cannot tell. The proxy's
configuration is what makes it honest: the entries on this page do that
(for Nginx Proxy Manager with [the line every host
needs](#nginx-proxy-manager)).

`./eigenmatrix doctor` sends a request through your public name with a
made-up address of its own in each of `X-Forwarded-For`, `X-Real-IP` and
`Forwarded` (a different one in each) and reads which address `edge` took
for it:

- ok: the address your proxy saw for this machine;
- a hint naming the hop `edge` does not trust: if that is your proxy, put
  its address in `PROXY_TRUSTED`;
- a failure when one of the made-up addresses was believed, naming the
  header: a trusted range takes in this machine, or a trusted proxy takes
  a client's header for the client's address (or passes `X-Forwarded-For`
  on unchanged).

`status` lists who is trusted. The sign-in service has a rule of its own
([authentication.md](authentication.md#sign-in-limits-and-people-on-your-own-network)).

## nginx

For nginx on the stack's machine, outside Docker. Each block is for one
public name; leave out the ones for services you do not run (calls,
webhooks, the sign-in service). Add your certificate to each block
(`ssl_certificate` and `ssl_certificate_key`), or once in the `http` block
for all of them.

<!-- recipe: nginx -->

    # The homeserver
    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name matrix.example.com;
        client_max_body_size 50M;

        location / {
            proxy_pass http://127.0.0.1:8008;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_read_timeout 90s;
        }
    }

    # The web client
    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name element.example.com;

        location / {
            proxy_pass http://127.0.0.1:8080;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }
    }

    # The lookup files on the bare domain, and 404 for every other address
    # there. If example.com has a server block already (your website, which
    # answers the rest), add only the /.well-known/matrix/ location to it.
    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name example.com;

        location /.well-known/matrix/ {
            proxy_pass http://127.0.0.1:8081;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }

        location / {
            return 404;
        }
    }

    # The call services (ENABLE_CALLS=true)
    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name rtc.example.com;

        location / {
            proxy_pass http://127.0.0.1:8082;
            proxy_http_version 1.1;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection "upgrade";
            proxy_buffering off;
            proxy_read_timeout 120s;
            proxy_send_timeout 120s;
        }
    }

    # The webhook service (ENABLE_WEBHOOKS=true)
    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name hooks.example.com;

        location / {
            proxy_pass http://127.0.0.1:8084;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }
    }

    # The sign-in service (AUTH=mas)
    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name auth.example.com;

        location / {
            proxy_pass http://127.0.0.1:8085;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }
    }

    # Plain HTTP on port 80: to HTTPS, for people typing a name into a
    # browser (Matrix apps and other servers use HTTPS only)
    server {
        listen 80;
        listen [::]:80;
        server_name matrix.example.com element.example.com example.com
                    rtc.example.com hooks.example.com auth.example.com;
        return 301 https://$host$request_uri;
    }


What the lines do:

- `X-Forwarded-For $remote_addr` replaces whatever the client sent with
  the address nginx saw, so a client cannot name an address of its own.
- `listen [::]:443` answers over IPv6 too, for names with an IPv6 address
  (an AAAA record); without it, IPv6 visitors reach whatever else listens
  there. The server on port 80 only sends browsers to HTTPS; Matrix apps
  and other servers never use it, so it is optional.
- `client_max_body_size 50M` lets uploads up to `MAX_UPLOAD_SIZE` through
  (it must be at least that). With the same value, nginx refuses a bigger
  upload itself, with 413 and a page of its own instead of the Matrix
  error `edge` would give behind it. Without the line nginx refuses
  anything above 1 MB.
- `proxy_read_timeout 90s`: apps wait for new messages in requests that
  the homeserver keeps open up to the time the app asks for; nginx's own
  default, 60 seconds, would cut the longer ones.
- The call services' entry passes WebSocket upgrades, which the
  signalling connection of a call uses.
- The homeserver's entry stays the same with `AUTH=mas`: the stack's own
  front on `SYNAPSE_PORT` sends the older clients' sign-in routes to the
  sign-in service.

**Tested with** `nginx:1.31.10-alpine` (scenario `proxy-nginx` in
[test/README.md](../test/README.md)), using this exact block with the test
domain, ports, and certificate.

## Caddy

For Caddy on the stack's machine, outside Docker. Caddy gets the
certificates itself and passes WebSocket upgrades by itself. Leave out the
names of the services you do not run.

<!-- recipe: caddy -->

    matrix.example.com {
        reverse_proxy 127.0.0.1:8008
    }
    element.example.com {
        reverse_proxy 127.0.0.1:8080
    }
    example.com {
        handle /.well-known/matrix/* {
            reverse_proxy 127.0.0.1:8081
        }
    }
    rtc.example.com {
        reverse_proxy 127.0.0.1:8082
    }
    hooks.example.com {
        reverse_proxy 127.0.0.1:8084
    }
    auth.example.com {
        reverse_proxy 127.0.0.1:8085
    }

If `example.com` has a site block already, put the `handle` block into it.

- Caddy has no upload limit of its own: an upload above `MAX_UPLOAD_SIZE`
  is refused by the stack's front, `edge`, with 413 and the homeserver's
  own error (`M_TOO_LARGE`).
- It sets `X-Forwarded-For` to the address it saw and drops what a client
  sent there (it believes a client's only from the ranges in its
  `trusted_proxies` option, which this does not set).
- It has no timeout of its own, so the long requests apps make to wait
  for new messages need no line.
- On the bare domain every other address answers with an empty page
  (200), not 404.

**Tested with** `caddy:2.11.9-alpine` (scenario `proxy-caddy`), with a
certificate from Caddy's own test authority in place of a public one.

## Nginx Proxy Manager

"Stack host" below is the name or address of the machine running
`eigenmatrix`, as reachable from Nginx Proxy Manager (see `HOST` above, and
set `BIND_ADDRESS=0.0.0.0`). Nginx Proxy Manager runs in a container, so
with it on the same machine the shared network is the better way:
[what changes then](#nginx-proxy-manager-in-the-other-layouts). Use the same certificate for
every host.

**Every host below needs this line in its Advanced tab**, whatever else
goes there:

<!-- recipe: npm-every-host -->

    set_real_ip_from unix:;

Nginx Proxy Manager believes an `X-Real-IP` header from any client that
connects from a private address (your local network, or Docker's) and
from the address ranges of Cloudflare and CloudFront: it then takes the
address in that header as the client's and passes it on. Such a client
could choose the address the homeserver counts it under, and the stack
cannot tell ([The client's address](#the-clients-address)). The line
replaces Nginx Proxy Manager's built-in trusted ranges (the private ones
and Cloudflare's and CloudFront's), for this host, with `unix:`, which in
nginx means connections over a UNIX socket only. Nginx Proxy Manager takes
none of those, so it believes no client's `X-Real-IP`: not one from your
network, and not one from the machine itself either (a tunnel such as
cloudflared, `tailscale serve` or an SSH forward that connects to it at
`127.0.0.1`, as one does with Nginx Proxy Manager on the host's network).
What it assumes: that the address Nginx Proxy Manager sees is the
visitor's, or a hop's whose visitors may all count as one (a tunnel, a
CDN). On a host that serves your website too (the bare domain, case B
below) it applies to the website as well. For each such host, Nginx Proxy
Manager's own logs and its access lists then see the address that
connected to it.

Behind Cloudflare: Nginx Proxy Manager uses its Cloudflare ranges only to
believe `X-Real-IP`, which, according to Cloudflare's documentation of the
headers it adds, Cloudflare does not set; whether Cloudflare passes on one
a visitor sends is not tested. So without the line the stack already counts
visitors as the Cloudflare server they came through (unless one writes
`X-Real-IP` itself and Cloudflare passes it on), and with it nothing that
worked changes; Nginx Proxy Manager's logs and access lists see that
Cloudflare server too. If you have set Nginx Proxy Manager up to take
visitors' addresses from Cloudflare (`CF-Connecting-IP` from Cloudflare's
ranges), the line ends that for these hosts; such a setup is not covered
here.

Whether the stack trusts Nginx Proxy Manager reached that way, by the
stack host's address, depends on Docker: from a container on the same
machine its connections usually arrive from the stack network's gateway,
which `edge` trusts ([The client's address](#the-clients-address)). Once
the entries below work, run `./eigenmatrix doctor`. If its hint names an
address `edge` does not trust and that is Nginx Proxy Manager's, put it in
`config.env` as `PROXY_TRUSTED=<that address>` and run `./eigenmatrix up`
(only `edge` restarts); otherwise the homeserver counts every visitor as
Nginx Proxy Manager. A container's address can change when the container
is made anew; then `doctor` names the new one. On the shared network none
of this is needed.

**Homeserver**

1. Hosts, Proxy Hosts, Add Proxy Host.
2. Domain Names: `matrix.example.com`.
3. Scheme `http`, Forward Hostname: the stack host, Forward Port: `8008`.
4. Turn **Websockets Support** on. Turn **Block Common Exploits** off: its
   rules can reject legitimate Matrix requests, which shows up later as odd
   failures in some rooms or with federation.
5. SSL tab: choose your certificate, turn on **Force SSL**.
6. Advanced tab: the line above, and

   <!-- recipe: npm-homeserver -->

       client_max_body_size 50M;
       proxy_read_timeout 90s;

   Use at least `MAX_UPLOAD_SIZE` from `config.env`. With the same value,
   Nginx Proxy Manager refuses a bigger upload itself, with 413 and a page
   of its own instead of the Matrix error `edge` would give behind it. Its
   own limit, without the line, is 2000 MB.

**Web client**

1. Add Proxy Host, Domain Names: `element.example.com`.
2. Scheme `http`, the stack host, port `8080`.
3. SSL tab: certificate and Force SSL.
4. Advanced tab: the line above.

**Lookup files on the bare domain**

This is the entry for `example.com` itself, not for a subdomain (see
[concepts.md](concepts.md#server-name-and-homeserver-host) for why). Look
in your Proxy Hosts list for one whose domain is exactly `example.com`,
then follow the case that applies.

*Case A: there is no proxy host for `example.com`* (nothing is served on
the bare domain). Create one that sends the whole domain to the lookup
service:

1. Add Proxy Host, Domain Names: `example.com`.
2. Scheme `http`, Forward Hostname: the stack host, Forward Port: `8081`.
3. SSL tab: a certificate that covers the bare domain (a wildcard for
   `*.example.com` alone does not), and **Force SSL**.
4. Advanced tab: the line above.
5. Save.

Only the two lookup files exist there; every other address on the bare
domain answers 404, which is fine.

*Case B: a proxy host for `example.com` already exists* (a website lives
there). Add one path to it:

1. Open that proxy host, Custom Locations tab, Add Location.
2. Location: `/.well-known/matrix/`
3. Scheme `http`, Forward Hostname: the stack host, Forward Port: `8081`.
4. Advanced tab of the proxy host (not of the location): the line above.
5. Save.

Only that path goes to the stack; the rest of the site keeps working as
before.

**Call services** (with `ENABLE_CALLS=true`)

1. Hosts, Proxy Hosts, Add Proxy Host.
2. Domain Names: `rtc.example.com`.
3. Scheme `http`, Forward Hostname: the stack host, Forward Port: `8082`.
4. Turn on **Websockets Support**. Leave **Block Common Exploits** off.
5. SSL tab: your certificate, **Force SSL**.
6. Advanced tab: the line above, and

   <!-- recipe: npm-calls -->

       proxy_read_timeout 120s;
       proxy_send_timeout 120s;
       proxy_buffering off;

**Webhooks** (with `ENABLE_WEBHOOKS=true`)

1. Hosts, Proxy Hosts, Add Proxy Host.
2. Domain Names: `hooks.example.com`.
3. Scheme `http`, Forward Hostname: the stack host, Forward Port: `8084`.
4. Websockets Support is not needed. Leave **Block Common Exploits** off.
5. SSL tab: your certificate, **Force SSL**.
6. Advanced tab: the line above.

**Sign-in service** (with `AUTH=mas`)

1. Hosts, Proxy Hosts, Add Proxy Host.
2. Domain Names: `auth.example.com`.
3. Scheme `http`, Forward Hostname: the stack host, Forward Port: `8085`.
4. Websockets Support is not needed. Leave **Block Common Exploits** off.
5. SSL tab: your certificate, **Force SSL**.
6. Advanced tab: the line above.

When you are done, the Proxy Hosts list should have these entries:

<!-- recipe: npm-hosts -->

| Domain | Forward port | Websockets | Block Common Exploits | Advanced |
|---|---|---|---|---|
| `matrix.example.com` | 8008 | on | off | the line above, `npm-homeserver` |
| `element.example.com` | 8080 | off | off | the line above |
| `example.com` | 8081 (whole host, or the one location) | off | off | the line above |
| `rtc.example.com` (calls) | 8082 | on | off | the line above, `npm-calls` |
| `hooks.example.com` (webhooks) | 8084 | off | off | the line above |
| `auth.example.com` (`AUTH=mas`) | 8085 | off | off | the line above |

(`npm-homeserver` and `npm-calls` are the lines of steps 6 above.)

**Tested with** `jc21/nginx-proxy-manager:2.17.1` (scenario `proxy-npm`):
each host of this table made through Nginx Proxy Manager's API with these
switches and Advanced lines, case A for the bare domain, with a
certificate of the test's own uploaded as a custom certificate. The
clicks in its pages are not tested: each switch named here is one field
of a host there.

## Between the proxy and the stack

Visitors always reach your reverse proxy over HTTPS. This section is about
the hop behind it, from the proxy to the stack's web services (the
homeserver, the web client, the lookup files, the call services, webhooks
and the sign-in service). It carries what the visitors send: passwords at
sign-in, access tokens on every request, and the content of unencrypted
rooms. The TURN relay's and the call media ports are not part of it; they
are published the same way in every layout ([ports.md](ports.md)).

### The three layouts

| Layout | Settings | The web ports | The hop |
|---|---|---|---|
| **Loopback** (default) | none | published on `127.0.0.1` | plain HTTP, inside the machine |
| **Shared network** | `PROXY_NETWORK=<the proxy's Docker network>` | not published at all; the proxy reaches them by name on its Docker network | plain HTTP, inside the machine, on that network |
| **HTTPS** | `PROXY_TLS=true` (with `BIND_ADDRESS` and `PROXY_TLS_NAMES` for a proxy elsewhere) | published on `BIND_ADDRESS`, HTTPS only | encrypted, and the proxy can verify it reached this stack |

Both settings together give the shared network with HTTPS on it.

In every layout a small nginx container of the stack, `edge`, is the one
way in. It listens on the usual port numbers (`SYNAPSE_PORT` and the
others), passes each request on to its service (bodies of any size but
uploads above `MAX_UPLOAD_SIZE`, WebSockets), and the services behind it publish nothing
([What edge does](#what-edge-does)). With neither setting it publishes
those ports in plain HTTP on `BIND_ADDRESS`. With `PROXY_NETWORK`, only
`edge` joins that network: the other containers there reach the web ports
and nothing else of the stack.

Publishing the plain-HTTP ports on the network (`BIND_ADDRESS=0.0.0.0` or
a LAN address, neither setting) works, but `status` and `doctor` warn
about it.

### What each protects, and against whom

| Who | Loopback | Plain HTTP on the network | Shared network | HTTPS |
|---|---|---|---|---|
| Someone on the internet | no access | no access (unless the router forwards these ports, which the setup never asks for) | no access | no access |
| A device on your local network | cannot connect | connects to every web service directly, bypassing anything the proxy restricts; on the path between a proxy elsewhere and the stack it reads and can change the traffic | cannot connect | connects, but only over HTTPS; cannot read or change the proxy's traffic |
| Another container on the server | cannot connect (unless it uses host networking) | connects | only containers on the proxy's network connect, to the web ports only | connects, over HTTPS only |
| Another user logged in on the server | connects | connects | connects to `edge`'s address on the Docker network | connects, over HTTPS only |
| root on the server | everything | everything | everything | everything |

Two things hold whatever the layout:

- **root on the server reads everything regardless**: the database (every
  message of unencrypted rooms, the access tokens), the secrets folder
  (the stack's TLS key among them), and the traffic of any process. None
  of these layouts protects against the machine's own administrator.
  Passwords are stored only as hashes; they exist in the clear only in
  transit, in the request that signs in or sets them.
- **Nobody without an account gains anything a visitor does not have** by
  reaching a web port: the services ask for the same tokens and passwords
  there as through the proxy. What they gain is a way around the proxy, and
  in the plain layouts a look at other people's traffic.

On a shared Docker network, a container with the `NET_RAW` capability
(which Docker grants by default) may be able to redirect other
containers' traffic on that network to itself; HTTPS on top
(`PROXY_TLS=true` with `PROXY_NETWORK`) keeps it from reading or changing
the hop. That attack is not tested here.

### Which to choose

- **The proxy runs on the same machine, outside Docker** (nginx or Caddy
  installed on the host): the default.
- **The proxy runs in a container on the same machine** (Nginx Proxy
  Manager, SWAG, Caddy or Traefik in Docker, the usual case on Unraid):
  `PROXY_NETWORK`. Add `PROXY_TLS=true` if other containers you do not
  trust share that network.
- **The proxy runs on another machine**: `PROXY_TLS=true`, with
  `BIND_ADDRESS` set to the LAN address the proxy reaches (or `0.0.0.0`)
  and `PROXY_TLS_NAMES` set to the name or address it connects to,
  and `PROXY_TRUSTED` set to the proxy's own address, so that the stack
  believes the client addresses it passes on
  ([The client's address](#the-clients-address)).

### The shared network (PROXY_NETWORK)

The proxy's container has to be on that network. A container can be on
several networks at once: joining this one takes nothing away from the
networks and published ports it already has, so its other routes keep
working. One thing does change, by Docker's doing: a container that was on
none of the networks made with `docker network create` gets Docker's own
DNS server (`127.0.0.11` in its `/etc/resolv.conf`), which answers the
names of the containers on those networks and passes every other lookup on
to the host's DNS server as before. A proxy that reads its DNS server once,
when it starts, keeps the one it read until it is restarted; such a proxy
may not find the stack's names until then (`eigenmatrix` does not restart
it). There are two ways to put it there.

**You connect it.** With `PROXY_NETWORK` alone, the network is yours:
`eigenmatrix` never creates or removes it, refuses to start if it does not
exist, and leaves the proxy's container alone:

    docker network create proxynet
    docker network connect proxynet <the proxy's container>

If the proxy's container is on a network made with `docker network create`
already, use that one; `docker inspect -f '{{json .NetworkSettings.Networks}}' <the proxy's container>`
lists them. Docker's own `bridge`, `host` and `none` networks are refused
(containers there have no names), and so are macvlan and ipvlan networks,
which give a container an address on your local network.

**eigenmatrix connects it.** Also set `PROXY_CONTAINER` to the proxy
container's name, as `docker ps` shows it under NAMES (not its ID: the ID
changes whenever the container is made anew, the name does not):

    PROXY_NETWORK=proxynet
    PROXY_CONTAINER=nginx-proxy-manager

Then every `./eigenmatrix up` (and `restore`, which ends in it; `update` and
`rollback` run the same step before they start the stack, which the test
suite does not try), before it starts the stack:

- makes the network if Docker has none of that name: a plain bridge
  network, labelled `eigenmatrix.made-for=<COMPOSE_PROJECT>`. A network that
  exists is used as it is, and refused for the same reasons as above. If
  Docker has no address range left for another network, `up` stops and
  says so; make the network yourself then, with `--subnet` and a free
  range;
- connects the proxy's container to it when it is not on it
  (`docker network connect`). A stopped container is connected too, and is
  on the network when it starts.

When everything is in place it does nothing and prints nothing.
Connecting it is the only thing `eigenmatrix` does to the proxy's container:
it never starts, stops, restarts or recreates it, and otherwise never
touches a container it did not make. If Docker has no container of that
name, or the container cannot join a network (it runs with `--network
host`, `none` or `container:...`), or Docker refuses, `up` says so and goes
on: the server itself is fine. A container of this server, or of another
`eigenmatrix` server (any of its services, its database and bridges
included), is refused before anything is written: on that network it would
be reached past `edge`.

`eigenmatrix` never removes the network, not even one it made (`down` leaves
it too): the proxy and other servers use it, and a stopped container whose
network was removed cannot start until it is connected again. `status`
says when `eigenmatrix` made it; `docker network rm proxynet` removes it once
nothing is on it.

Two servers may name the same network and the same proxy container. When
both connect it at the same moment (two `up`s, or a scheduled
`proxy-attach` during an `up`), the one whose connection Docker makes
reports it; the other finds the container in place and says nothing.

**A proxy that Docker could not start.** If the network is removed while
the proxy's container is stopped (for example by the host when Docker
starts), the container still names the removed network and Docker cannot
start it: its start fails with "network ... not found". The next `up` (or
`proxy-attach`) makes the network again and connects the container, which
mends that, but does not start the container: it says so, with the
command (`docker start <the proxy's container>`), and every later `up`,
`proxy-attach`, `status` and `doctor` say so too until it runs. Whether a
host removes such networks at a reboot depends on the host; this case is
tested by removing the network by hand, not with a reboot.

The same goes for a proxy's container that keeps restarting (it exits as
soon as it starts) or is paused: Docker counts both as running, but
neither serves. `up` and `proxy-attach` warn on every run while it lasts,
`status` shows it, and `doctor` fails a restarting one (with its restart
count and last exit code) and hints at a paused one. `eigenmatrix` does
nothing to the container either way.

**When the proxy's container is made anew** (an update of its image, a
changed setting in a container manager such as Unraid's Docker tab), the
new container has only the networks in its own settings, so it is off
this one, and the proxy cannot reach the stack until it is connected
again. `status` shows it and `doctor` fails the check, naming the command;
neither changes anything. What puts it back:

- `./eigenmatrix proxy-attach`: that and nothing else. It prints nothing and
  exits 0 when the container is on the network, exits 2 when it connected
  it now, and 1 when it could not (saying why). It is cheap enough to run
  from cron every few minutes, or after the proxy's updates:

      */5 * * * *  /opt/eigenmatrix/eigenmatrix proxy-attach

  (with `EIGENMATRIX_CONFIG=/path/to/config.env` in front if the config file
  is not next to the script, as in [updating.md](updating.md#on-a-schedule)).

- the next `./eigenmatrix up`.

Without `PROXY_CONTAINER`, connect it yourself again, or add the network
to the container's own settings so that it is made with it.

On that network `edge` answers to one name per enabled web role, formed as
`<COMPOSE_PROJECT>-<role>` (default prefix `matrix-`), on that role's port:

| Public address | Forward to (defaults) |
|---|---|
| `https://MATRIX_HOMESERVER_HOST/` | `http://matrix-homeserver:8008` |
| `https://ELEMENT_HOST/` | `http://matrix-element:8080` |
| `https://MATRIX_SERVER_NAME/.well-known/matrix/` | `http://matrix-wellknown:8081` |
| `https://CALLS_HOST/` | `http://matrix-calls:8082` (WebSocket upgrades allowed) |
| `https://WEBHOOKS_HOST/` | `http://matrix-webhooks:8084` |
| `https://MAS_HOST/` | `http://matrix-mas:8085` |
| Extra web clients (`hydrogen`..`wizardchat`) | `http://matrix-<client>:8091`..`8097` |
| `https://SYGNAL_HOST/` / `NTFY_HOST` / `MAUBOT_HOST` | `http://matrix-sygnal:8088`, `http://matrix-ntfy:8089` (WebSockets), `http://matrix-maubot:8090` |

`./eigenmatrix up` and `status` print these targets for your settings. Two
stacks on one network have different project names, so their names do not
clash, and their port numbers may be the same. `BIND_ADDRESS` has no use
then (nothing is published); any value but `127.0.0.1` is refused, so that
it does not suggest otherwise.

`doctor` checks that `edge` is on the network, that no other container
there uses its names, which other containers are on it, and that every
name answers from a throwaway container on that network (made from
`edge`'s own image); with `PROXY_CONTAINER`, also that the proxy's
container is on it.

`edge` gets a new address on the network when it is made again (for
example when a setting changes). A proxy that looks the names up once, at
its start, keeps the old one: configure it to look them up again (the
nginx example below does; Caddy and Nginx Proxy Manager do it by
themselves).

### HTTPS to the stack (PROXY_TLS)

With `PROXY_TLS=true`, `edge` serves every web port over HTTPS only (TLS
1.2 and 1.3); a plain-HTTP request is answered with error 400 and goes no
further. Its certificate is signed by a certificate authority of the
stack's own, which the proxy verifies it with. A proxy that cannot verify
may connect without verifying: the hop is still encrypted, but the proxy
would not notice a machine posing as the stack.

### The certificate

`eigenmatrix` makes both with `openssl` into the secrets folder, so they are
in every backup and, with the secrets kept encrypted, in the encrypted
store ([security.md](security.md)):

| File | What | Lifetime |
|---|---|---|
| `proxy_tls_ca.crt` | the authority's certificate: give it to the proxy | 10 years |
| `proxy_tls_ca.key` | its key: only `eigenmatrix` reads it | |
| `proxy_tls.crt`, `proxy_tls.key` | `edge`'s certificate and key | 1 year |

`edge`'s certificate is renewed, with a new key, by the first
`./eigenmatrix up` (or `render`, `update`, `rollback`) when less than 30 days
are left, when the names it is for change, or when it does not match the
authority. Only `edge` restarts then; the proxy notices nothing, because
the authority stays. `doctor` hints when fewer than 30 days are left and
fails when it has ended. Run `up` from time to time, or from a scheduled
task, so this happens.

The certificate is for:

- `localhost` and `127.0.0.1`;
- `BIND_ADDRESS`, when it is one address (not `0.0.0.0`);
- with `PROXY_NETWORK`, every name of the table above;
- each name and IPv4 address in `PROXY_TLS_NAMES` (commas between them):
  the name or address your proxy connects to. A proxy on another machine
  that connects to `192.0.2.10` needs `192.0.2.10` here unless it is
  `BIND_ADDRESS`; one that connects to `server.example.internal` needs that
  name.

The commands:

    ./eigenmatrix proxy-tls                    # until when, for which names, the authority's fingerprint
    ./eigenmatrix proxy-tls ca > matrix-ca.crt # the authority's certificate, for the proxy
    ./eigenmatrix proxy-tls renew              # a new certificate now, applied as 'up' does
    ./eigenmatrix proxy-tls renew --new-ca     # a new authority too

After `--new-ca`, the proxy stops verifying the stack until it has the
new `matrix-ca.crt`. `up` warns a year before the authority ends.

Trust the authority for the connection to the stack only, as the examples
below do. Do not add it to the proxy machine's system-wide certificates:
whoever has its key (root on this server, or a backup and its key) could
then pose as any site to that machine.

### Proxy entries for the other layouts

What changes from the entries above is only where the proxy forwards to,
and with HTTPS how it verifies. Everything else (body size, headers,
timeouts, WebSockets for the call services) stays as it is.

#### nginx in the other layouts

With nginx in a container on the shared network, look the names up through
Docker's resolver on every request, so that a new `edge` is found
(the names are those of the table above, for `COMPOSE_PROJECT=matrix`):

<!-- recipe: nginx-network -->

    # Once, in the http block (or at the top of a file in conf.d/):
    resolver 127.0.0.11 valid=10s ipv6=off;

    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name matrix.example.com;
        client_max_body_size 50M;

        location / {
            set $stack http://matrix-homeserver:8008;
            proxy_pass $stack;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_read_timeout 90s;
        }
    }

    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name element.example.com;

        location / {
            set $stack http://matrix-element:8080;
            proxy_pass $stack;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }
    }

    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name example.com;

        location /.well-known/matrix/ {
            set $stack http://matrix-wellknown:8081;
            proxy_pass $stack;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }

        location / {
            return 404;
        }
    }

    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name rtc.example.com;

        location / {
            set $stack http://matrix-calls:8082;
            proxy_pass $stack;
            proxy_http_version 1.1;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection "upgrade";
            proxy_buffering off;
            proxy_read_timeout 120s;
            proxy_send_timeout 120s;
        }
    }

    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name hooks.example.com;

        location / {
            set $stack http://matrix-webhooks:8084;
            proxy_pass $stack;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }
    }

    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name auth.example.com;

        location / {
            set $stack http://matrix-mas:8085;
            proxy_pass $stack;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }
    }

    # Plain HTTP on port 80: to HTTPS, for people typing a name into a
    # browser (Matrix apps and other servers use HTTPS only)
    server {
        listen 80;
        listen [::]:80;
        server_name matrix.example.com element.example.com example.com
                    rtc.example.com hooks.example.com auth.example.com;
        return 301 https://$host$request_uri;
    }


With `PROXY_TLS=true`, in every entry (of this one or of the one for the
published ports) write `https://` in place of `http://` where it forwards
to the stack, and add these lines right after `proxy_pass`:

<!-- recipe: nginx-tls -->

            proxy_ssl_verify on;
            proxy_ssl_trusted_certificate /etc/nginx/matrix-ca.crt;
            proxy_ssl_server_name on;

`/etc/nginx/matrix-ca.crt` is the authority's certificate
(`./eigenmatrix proxy-tls ca`). nginx checks the certificate against the
name or address it forwards to: with a proxy on another machine,
`https://192.0.2.10:8008` needs that address in the certificate
(`BIND_ADDRESS` or `PROXY_TLS_NAMES`).

**Tested** (scenario `proxy-nginx`): on the shared network, and over
HTTPS from an address of its own, as a proxy on another machine reaches
the stack, with the proxy's address in `PROXY_TRUSTED`. There the test
forwards to `edge` by a name in `PROXY_TLS_NAMES` (on the stack's Docker
network), not by an address; nginx verifying the certificate by an IP
address is tested by scenario `proxy-tls` with a stand-in proxy. nginx
installed on another machine is not tested.

#### Caddy in the other layouts

Caddy looks names up on every connection by itself. On the shared network:

<!-- recipe: caddy-network -->

    matrix.example.com {
        reverse_proxy matrix-homeserver:8008
    }
    element.example.com {
        reverse_proxy matrix-element:8080
    }
    example.com {
        handle /.well-known/matrix/* {
            reverse_proxy matrix-wellknown:8081
        }
    }
    rtc.example.com {
        reverse_proxy matrix-calls:8082
    }
    hooks.example.com {
        reverse_proxy matrix-webhooks:8084
    }
    auth.example.com {
        reverse_proxy matrix-mas:8085
    }

With `PROXY_TLS=true`, forward to `https://` and verify with the
authority, here for a proxy on another machine that reaches the stack at
`192.0.2.10` (on the shared network, the names above in place of the
address):

<!-- recipe: caddy-tls -->

    (matrix_stack) {
        transport http {
            tls_trust_pool file /etc/caddy/matrix-ca.crt
        }
    }
    matrix.example.com {
        reverse_proxy https://192.0.2.10:8008 {
            import matrix_stack
        }
    }
    element.example.com {
        reverse_proxy https://192.0.2.10:8080 {
            import matrix_stack
        }
    }
    example.com {
        handle /.well-known/matrix/* {
            reverse_proxy https://192.0.2.10:8081 {
                import matrix_stack
            }
        }
    }
    rtc.example.com {
        reverse_proxy https://192.0.2.10:8082 {
            import matrix_stack
        }
    }
    hooks.example.com {
        reverse_proxy https://192.0.2.10:8084 {
            import matrix_stack
        }
    }
    auth.example.com {
        reverse_proxy https://192.0.2.10:8085 {
            import matrix_stack
        }
    }

To an `https://` address Caddy sends that address, not the public name, in
the `Host` header; the stack does not depend on it (the tests pass either
way), so no `header_up` line is needed.

**Tested** (scenario `proxy-caddy`): on the shared network; over HTTPS from
an address of its own, as a proxy on another machine reaches the stack,
with the proxy's address in `PROXY_TRUSTED` (there the test forwards to
`edge` by a name in `PROXY_TLS_NAMES` on the stack's Docker network); and
over HTTPS to an address, the published ports at `BIND_ADDRESS`, which the
certificate names as an IP address.

#### Nginx Proxy Manager in the other layouts

Connect Nginx Proxy Manager's container to the network (name it in
`PROXY_CONTAINER` and `up` does it, or `docker network connect proxynet
<its container>`; on Unraid as in
[unraid.md](unraid.md#a-proxy-in-a-container-the-shared-network)), and in
each proxy host:

- **Shared network**: Scheme `http`, Forward Hostname the name from the
  table (`matrix-homeserver`), Forward Port the same number as before.
- **With `PROXY_TLS=true`**: Scheme `https`, the same hostname and port.
  Nginx Proxy Manager then connects over HTTPS **without verifying** the
  certificate (its templates set no `proxy_ssl_verify`). To verify, copy
  `matrix-ca.crt` into its data folder and add to the host's Advanced tab:

  <!-- recipe: npm-tls -->

      proxy_ssl_verify on;
      proxy_ssl_trusted_certificate /data/matrix-ca.crt;
      proxy_ssl_server_name on;

Each proxy host changes by itself: one already saved keeps working as it
was until you save it with the new values, and a saved host takes effect
at once, with no restart of Nginx Proxy Manager. The Advanced lines apply
to the whole host; copy the certificate file first, as nginx does not load
a host that names a missing one. "Websockets Support", the other switches
and the line every host needs stay as they were. Nginx Proxy Manager
finds `edge` by name without a restart, and also an `edge` made anew: it
forwards through variables with a resolver of Docker's, which it asks
again every 10 seconds.

**Tested** (scenario `proxy-npm`): by the stack host's address (published
ports), on the shared network, and on the shared network with
`PROXY_TLS=true` and the three lines. A proxy on another machine is not
tested.

### Switching an existing install

**To the shared network** (the proxy runs in a container on this machine):

1. Find or make the proxy's network and connect the proxy's container to
   it, or leave both to `up` with `PROXY_CONTAINER` (see
   [above](#the-shared-network-proxy_network)).
2. In `config.env`: `PROXY_NETWORK=<that network>` (and
   `PROXY_CONTAINER=<the proxy's container>` if `up` is to connect it), and
   `BIND_ADDRESS` back to `127.0.0.1` (or remove the line).
3. `./eigenmatrix up`. It makes `edge` again, on that network and with no
   published port: a few seconds without the web services. Nothing else
   restarts.
4. In the proxy, change each host's forward target to the name `up`
   printed (`http://matrix-homeserver:8008` and so on).
5. `./eigenmatrix doctor`.

The old `HOST:PORT` targets stop working at step 3, so do step 4 right
after it.

**To HTTPS** (the proxy runs on another machine):

1. In `config.env`: `PROXY_TLS=true`, and `PROXY_TLS_NAMES` with the name
   or address the proxy connects to, if that is not `BIND_ADDRESS`, and
   `PROXY_TRUSTED` with the proxy's address.
2. `./eigenmatrix up`. It makes the authority and the certificate and
   makes `edge` again, on the same port numbers, HTTPS only. Nothing else
   restarts.
3. `./eigenmatrix proxy-tls ca > matrix-ca.crt`, copy it to the proxy, and
   change each entry to `https://` with verification (above).
4. `./eigenmatrix doctor`.

Between steps 2 and 3 the proxy's plain-HTTP requests are refused (400).

**Both at once, or one added to the other**: set both, `up`, then the
proxy's entries. Adding `PROXY_TLS` to `PROXY_NETWORK` (or the other way
round) restarts only `edge`.

**Back to the default**: remove the settings (and set `BIND_ADDRESS` as
you need it), `./eigenmatrix up`, point the proxy at `HOST:PORT` again.
`edge` publishes the plain-HTTP ports on `BIND_ADDRESS` again. The
authority and the certificate stay in the secrets folder, so turning
`PROXY_TLS` on again later needs no new trust in the proxy.

## Checking

Once the stack is running:

    curl https://example.com/.well-known/matrix/server

It must print `{"m.server": "matrix.example.com:443"}`. What anything else
means: [troubleshooting.md](troubleshooting.md#a-check-of-doctor-fails).

Then:

    ./eigenmatrix doctor

It requests the client API, the federation API, both lookup files, the
published signing keys, and Element Web through your public names and reports
what failed. When enabled, it also checks calls, webhooks, `AUTH=mas`, every
extra web client (`DNS` and `config.json`), and the HTTP ecosystem services
(`sygnal`, `ntfy`, and `maubot`). For an independent federation check, use the
public Matrix federation tester.

### What the tests check

The automated test suite runs the nginx, Caddy, and Nginx Proxy Manager
recipes above directly from this page (substituting only test domains, ports,
and certificates); see [test/README.md](../test/README.md) for coverage
details.

## Tailscale (Serve and Funnel)

**Not tested by the automated test suite.** A tailnet requires an account and
key, so none of these layouts are exercised automatically; verify any Tailscale
setup with `./eigenmatrix doctor`.

### Tailscale Serve (tailnet-only)

`tailscale serve` terminates HTTPS on the host's tailnet name
(`<device>.<tailnet>.ts.net`, using Tailscale-managed certificates) and
forwards requests to local ports:

    tailscale serve --bg --https=443 http://127.0.0.1:8008

Key proxy behavior to keep in mind:

- Serve replaces `X-Forwarded-For` with the connecting tailnet device's address
  (`100.64.0.0/10`) and sets `X-Forwarded-Proto: https` and `X-Forwarded-Host`.
  It passes WebSocket upgrades and imposes no upload limit or read timeout of
  its own.
- Serve verifies `https://` backends against the system trust store only (no
  custom CA option; `https+insecure://` skips verification), so it cannot
  verify Eigenmatrix's internal `PROXY_TLS=true` CA.
- `--set-path` maps specific paths (such as `/.well-known/matrix/`) on one
  hostname to another local port.
- Running Serve on the host forwarding to `127.0.0.1` (default) or in a
  container on `PROXY_NETWORK` is trusted automatically by `edge`
  ([The client's address](#the-clients-address)). Never add `100.64.0.0/10` to
  `PROXY_TRUSTED`: every device on the tailnet could then spoof its client IP.
- Do not expose plain-HTTP ports directly on a tailnet IP via `BIND_ADDRESS`
  without HTTPS in front; Matrix clients and servers require HTTPS (use Serve,
  or nginx/Caddy from the recipes above with a certificate obtained via DNS
  challenge).
- One device has one `*.ts.net` hostname (though Serve can listen on extra
  ports). Because `MATRIX_SERVER_NAME` is permanent
  ([concepts.md](concepts.md#server-name-and-homeserver-host)), use your own
  domain if you may move off a `*.ts.net` name later.

For a tailnet-only server: federation reaches only peers inside the tailnet,
external webhooks cannot reach the host, apps need Tailscale active (outbound
push notifications still work), calls require `CALLS_PUBLIC_IP` set to the
tailnet address (untested), and `AUTH=mas` counts each tailnet address as an
independent public client
([authentication.md](authentication.md#sign-in-limits-and-people-on-your-own-network)).

### Tailscale Funnel (public)

Funnel exposes a Serve address to the public internet, but Tailscale limits
Funnel to **three ports (`443`, `8443`, `10000`)** on the `*.ts.net` hostname
only (no custom domains, TLS only, fixed bandwidth limits). Those three ports
must cover every public HTTP role you enable (homeserver plus `/.well-known/`,
web clients, calls, MAS, webhooks, and `sygnal`/`ntfy`/`maubot`), so enabling
extra web clients or optional HTTP services quickly hits the 3-port ceiling.
Call media (UDP and plain TCP) and TURN cannot pass through Funnel at all.
