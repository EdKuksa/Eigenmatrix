# Setup walk-through

From nothing to a federating homeserver. The examples use `example.com` as
the server name; replace it with your domain throughout. For an interactive
full-screen TUI with **Standard (Quick) Setup** (hardware-probed engine &
topology recommendations) and a **9-step Advanced Setup Wizard**, run
`./eigenmatrix` on a terminal ([tui.md](tui.md)).

## Before you start

You need:

- A Linux machine with Docker Engine 25+, the `docker compose` plugin (tested
  with 2.40+), bash 4.4+, the GNU basic programs (`coreutils`, `findutils`,
  `util-linux`, `tar`), `curl`, and `openssl` ([hosts.md](hosts.md)).
- A domain whose DNS you control.
- An HTTPS reverse proxy — either Eigenmatrix's optional built-in **Traefik v3**
  with automatic Let's Encrypt (`PROXY_MODE=bundled`), or an existing proxy
  such as Nginx Proxy Manager, Caddy, Traefik, or nginx (`PROXY_MODE=external`
  with `./eigenmatrix proxy recipe <tool>`; [reverse-proxy.md](reverse-proxy.md)).
- Ports 80 and 443 reaching the proxy from the internet (or DNS-01 when using
  `PROXY_MODE=bundled` with `PROXY_ACME_CHALLENGE=dns`).

Decide your homeserver engine (`HOMESERVER`: `synapse`, `tuwunel`, or
`continuwuity`; [homeserver.md](homeserver.md#choosing-a-homeserver-engine))
and three core names first (`MATRIX_SERVER_NAME`, `MATRIX_HOMESERVER_HOST`,
`ELEMENT_HOST`); both `HOMESERVER` and `MATRIX_SERVER_NAME` are permanent once
initialized ([concepts.md](concepts.md#server-name-and-homeserver-host)).

## Step 1: DNS

Create these records with your DNS provider. The first three are required now;
the others are needed only for the optional features you enable.

| Name | Type | Points to | Used for |
|---|---|---|---|
| `matrix` | A or CNAME | the public address of your reverse proxy | the homeserver |
| `element` (and any additional web clients) | A or CNAME | the same | Element Web (`ENABLE_ELEMENT`, on by default) and any additional enabled web clients (`hydrogen`, `cinny`, `sable`, `schildichat`, `fluffychat`, `commet`, `wizardchat`; [clients.md](clients.md)) |
| `@` (the bare domain) | A (usually exists already) | the public address of your reverse proxy, or wherever your main site is served | the two lookup files under `/.well-known/matrix/` ([concepts.md](concepts.md#server-name-and-homeserver-host)) |
| `rtc` | A or CNAME | the same as `matrix` | group and Element X calls (`ENABLE_CALLS`, Step 5) |
| `hooks` | A or CNAME | the same as `matrix` | webhooks and GitHub/GitLab/Jira integrations (`ENABLE_WEBHOOKS`, [webhooks.md](webhooks.md)) |
| `turn` | A or CNAME, **not proxied by a CDN** | your real public address | the TURN relay for classic one-to-one calls (`ENABLE_COTURN`, Step 5) |
| `auth` | A or CNAME | the same as `matrix` | the sign-in service, `MAS_HOST` (`AUTH=mas`, [authentication.md](authentication.md)) |
| `push`, `ntfy`, `maubot` | A or CNAME | the same as `matrix` | optional Sygnal push gateway (`SYGNAL_HOST`), ntfy UnifiedPush (`NTFY_HOST`), and Maubot (`MAUBOT_HOST`; [ecosystem.md](ecosystem.md)) |

Use an A record for a fixed IP, or a CNAME pointing to a dynamic-DNS name (or
your bare domain if dynamic DNS updates it) for a changing IP. No SRV records
and no port 8448 are needed for federation.

### Behind Cloudflare or another CDN

Every web hostname can be proxied; only `turn` must be **DNS only** because a
CDN does not carry raw UDP/TCP call media
([concepts.md](concepts.md#proxied-and-dns-only-names)).

| Name | Used for | Setting | Why |
|---|---|---|---|
| `example.com`, `matrix`, `element` (and extra web clients), `hooks`, `auth`, `push`, `maubot` | HTTPS web traffic | proxied | ordinary HTTPS |
| `rtc`, `ntfy` | call signalling / UnifiedPush | proxied | HTTPS and WebSocket (WebSockets must be allowed; Cloudflare allows them by default) |
| `turn` | relayed call media | **DNS only** | raw UDP and TCP, which an HTTP proxy cannot carry |

Notes when behind a CDN:

- **Use one setting across web names:** if your proxy presents a CDN-only
  certificate (such as a Cloudflare Origin Certificate), every web name must be
  proxied; with publicly trusted certificates (such as Let's Encrypt), either
  setting works. `doctor` warns if `rtc` is DNS only with an untrusted
  certificate, or if `turn` resolves to a different address than your public IP.
- **Uploads** are capped by the CDN (see [Uploads](#uploads)).

Check that your records resolve before continuing:

    getent hosts matrix.example.com element.example.com example.com

Each name must print an address (creating a proxy host later does not create
DNS records). Create every record before anything queries it so resolvers do
not cache negative answers; see
[troubleshooting.md](troubleshooting.md#a-name-does-not-resolve).

## Step 2: Configure and start

    umask 022
    git clone <this repo> eigenmatrix && cd eigenmatrix
    ./eigenmatrix          # interactive 9-step Guided Setup TUI (recommended)
    # or for headless line-by-line prompts:
    ./eigenmatrix setup

The TUI walks through all nine setup steps and writes both `config.env` and
`integrations.env` ([tui.md](tui.md)). `./eigenmatrix setup` runs line-by-line
prompts for minimal terminals, writes a minimal `config.env` (mode `600`, never
overwriting an existing file), runs read-only `./eigenmatrix preflight`, and
prints the exact DNS and reverse-proxy entries without touching `DATA_DIR`.

Or copy the example file and edit it by hand:

    cp config.example.env config.env && chmod 600 config.env

Run `./eigenmatrix preflight` at any time to validate host requirements,
storage durability, free space, ports, and DNS without modifying files or
starting containers. Both `setup` and `preflight` refuse an in-memory
`DATA_DIR` (`tmpfs`/`ramfs`/`rootfs`) unless `--allow-volatile` is passed for
temporary testing.

`umask 022` keeps the checkout non-world-writable from the start (when run as
root, `eigenmatrix` strips world/group write bits if needed), and `chmod 600`
protects passwords in `config.env` ([security.md](security.md)).

Set your core names in `config.env`:

    MATRIX_SERVER_NAME=example.com
    MATRIX_HOMESERVER_HOST=matrix.example.com
    ELEMENT_HOST=element.example.com

Choose how your reverse proxy reaches the stack:

| Proxy runs... | Set |
|---|---|
| on this host, outside Docker | nothing (`BIND_ADDRESS=127.0.0.1`, the default) |
| in a container on this host | `PROXY_NETWORK=<the Docker network the proxy's container is on>` |
| on another machine | `BIND_ADDRESS=0.0.0.0` (or the LAN address), `PROXY_TLS=true` and, if needed, `PROXY_TLS_NAMES` |

See [reverse-proxy.md](reverse-proxy.md#between-the-proxy-and-the-stack) for
the security tradeoffs and recipes. (`BIND_ADDRESS=0.0.0.0` without `PROXY_TLS`
exposes plain HTTP on the LAN; `status` and `doctor` warn when it is set.)

On Unraid also set `RUN_UID=99` and `RUN_GID=100`, and put `DATA_DIR` on a
share such as `/mnt/user/appdata/matrix` ([unraid.md](unraid.md)).

Check that the default local ports (`8008`, `8080`, `8081`) are free
([ports.md](ports.md#before-you-start-are-the-ports-free)); override collisions
with `SYNAPSE_PORT`, `ELEMENT_PORT`, or `WELLKNOWN_PORT`. Every setting is
validated strictly before anything runs (typos, wrong types, and helper
variables without a `LOCAL_` prefix are refused;
[concepts.md](concepts.md#nothing-is-silently-ignored),
[reference.md](reference.md#settings)).

Containers run as `RUN_UID:RUN_GID` (never root). When `eigenmatrix` runs as
root with `RUN_UID` unset, it picks the owner of existing data, else the
`sudo` user, else `99:100` on Unraid, else `991:991`, and prints its choice on
the first run.

Start the stack:

    ./eigenmatrix up

The first `up` generates secrets and the server's signing key, pins component
digests into `versions.lock` (offline from `components.lock` under the default
`UPDATE_CHANNEL=release`, or from upstream registries under
`UPDATE_CHANNEL=latest`), starts every enabled service, and prints a status
table (all lines should show `200`). It also notes `integrations.env`, the
optional second settings file for bridges, webhooks, and ecosystem bots; leave
it aside until you want those integrations.

Create your admin account:

    ./eigenmatrix user add alice --admin

More on accounts and invite codes: [users.md](users.md).

## Step 3: Reverse proxy

Map your three public HTTPS hostnames (`matrix`, `element`, and bare-domain
`/.well-known/matrix/`) to `edge` using the Nginx Proxy Manager, nginx, or
Caddy recipes in [reverse-proxy.md](reverse-proxy.md), then verify the lookup
files ([reverse-proxy.md](reverse-proxy.md#checking)).

## Step 4: Check from the outside

    ./eigenmatrix doctor

Every line should report `ok` (including TURN/calls when enabled). See
[troubleshooting.md](troubleshooting.md) for `fail`, `hint`, `note`, and `skip`
meanings. Open `https://element.example.com`, sign in as `@alice:example.com`,
and join a public room on another server to confirm federation.

## Step 5: Calls (optional)

For classic one-to-one calls with the bundled TURN relay:

    ENABLE_COTURN=true
    COTURN_HOST=turn.example.com

Run `./eigenmatrix up` and forward `3478` TCP+UDP and `49160-49459` UDP on your
router (or point at an existing relay with `TURN_URIS` and
`TURN_SHARED_SECRET`; [turn.md](turn.md)).

For group calls and Element X calls (MatrixRTC / LiveKit):

    ENABLE_CALLS=true
    CALLS_HOST=rtc.example.com

Run `./eigenmatrix up` and complete the three steps it prints:

| What | Value |
|---|---|
| DNS record | `rtc` (A or CNAME), like `matrix`. Check with `getent hosts rtc.example.com`. |
| Proxy host | `https://rtc.example.com` to `edge` port `8082` with **Websockets Support** on ([reverse-proxy.md](reverse-proxy.md)) |
| Router port forwards | `7881` TCP and `7882` UDP to the stack's host |

Details and checks: [calls.md](calls.md).

## Router: every port forward in one place

Web traffic enters only through your reverse proxy on port 443. Only optional
call services (`coturn` and LiveKit) need direct router forwards; see
[ports.md](ports.md#1-forward-on-your-router).

## Uploads

Three limits apply to every upload, and the smallest wins:

1. `MAX_UPLOAD_SIZE` in `config.env`.
2. Your reverse proxy's request-size limit.
3. Any CDN in front (Cloudflare's free and Pro plans cap uploads at 100 MB).

## More than one server on one machine

Docker separates stacks by `COMPOSE_PROJECT` (default `matrix`). To run a
second server on the same host, give it its own `config.env` (a second checkout
or `EIGENMATRIX_CONFIG`) with:

- its own `COMPOSE_PROJECT` (for example `matrix2`);
- its own `DATA_DIR`, `BACKUP_DIR`, and (if set) `SECRETS_DIR`;
- its own published ports (`SYNAPSE_PORT`, `ELEMENT_PORT`, `WELLKNOWN_PORT`,
  and any enabled extras; [ports.md](ports.md)), unless both stacks join a
  shared `PROXY_NETWORK` where container names carry `COMPOSE_PROJECT`
  (`matrix-homeserver`, `matrix2-homeserver`) and no web ports are published
  ([reverse-proxy.md](reverse-proxy.md#the-shared-network-proxy_network));
- its own `NETWORK_SUBNET` when many stacks share one host
  ([networking.md](networking.md)).

Before creating containers, `up` and `restore` check both **port collisions**
(refusing before changing anything if a published port is held by another
process or container) and **stack ownership** (containers of this
`COMPOSE_PROJECT` running from a different `DATA_DIR`). Only `DATA_DIR`
identity counts (a symlink, moved checkout, or Unraid `/mnt/user` vs
`/mnt/cache` view of the same directory is the same server; an unprivileged
user who cannot write `DATA_DIR` is warned to run as root to verify).

When another server owns `COMPOSE_PROJECT`:

- **Takeover (`up`, `restore`, interactive `boot` with encrypted secrets):**
  prompts on a terminal before replacing the other server's containers (default
  no; non-interactive runs require `--take-over`, so `contrib/` boot scripts
  never take over). The other server's containers are removed only at the final
  step, its `DATA_DIR` stays on disk untouched, and its encrypted `tmpfs`
  secrets store stays isolated.
- **All other mutating commands refuse** and change nothing, naming the other
  server's folder and this server's `DATA_DIR` (so `backup`, `down`, `restart`,
  `update`, `user`, `secrets`, and so on never touch the wrong stack).
- **Read-only commands proceed with a warning** on stderr (`status`, `logs`,
  `doctor`, `versions`, and similar); `doctor` also records a failure.
- **Container-independent commands proceed normally** (`backup-key`,
  `backup encrypt`, `backup verify`, `update --check`, `update --plan`,
  `proxy-attach`, `proxy-tls`, `proxy-tls ca`, `settings`, and `--help`).

On Unraid, the Appdata Backup hook skips containers of `COMPOSE_PROJECT` from
another `DATA_DIR`, and `eigenmatrix backup` refuses in that run
([unraid.md](unraid.md#backups)).

## After setup

- **Backups:** create an encryption key (`./eigenmatrix backup-key create`,
  store the private key off-host), take a backup, verify it
  (`./eigenmatrix backup-key check`), and schedule `./eigenmatrix backup`
  ([backups.md](backups.md)).
- **Encrypted secrets at rest (optional):** run
  `./eigenmatrix secrets enable --save <key file outside DATA_DIR and BACKUP_DIR>`
  (ideally before the first `up`) to keep secrets encrypted on disk and opened
  into `tmpfs` only while running
  ([security.md](security.md#secrets-kept-encrypted-on-disk)).
- **Users and email:** create accounts (`./eigenmatrix user add <name> --generate`),
  enable invite registration (`REGISTRATION=invite`; [users.md](users.md)), and
  configure SMTP for self-service password resets ([email.md](email.md)).
- **Web clients, bridges, webhooks & ecosystem:** add extra web clients with
  `./eigenmatrix client install <name> --host <subdomain>`
  ([clients.md](clients.md)), enable any of the 15 bridges
  ([bridges/README.md](bridges/README.md)), configure Hookshot webhooks
  ([webhooks.md](webhooks.md)), or enable ecosystem services
  ([ecosystem.md](ecosystem.md)).
- **Scaling & operations:** scale Synapse on a busy host with worker presets
  and Valkey/Redis ([workers.md](workers.md)), use an external PostgreSQL
  server ([database.md](database.md)), and manage day-two operations from the
  CLI or Control Center TUI ([admin.md](admin.md), [tui.md](tui.md)).
