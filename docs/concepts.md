# Concepts

A few ideas come up on almost every page. Each is explained once, here.

## Server name and homeserver host

Three names matter, and the first one is permanent.

| Setting | Example | Meaning |
|---|---|---|
| `MATRIX_SERVER_NAME` | `example.com` | Appears in every user ID: `@alice:example.com`. Cannot be changed later. |
| `MATRIX_HOMESERVER_HOST` | `matrix.example.com` | Where the homeserver actually answers. |
| `ELEMENT_HOST` | `element.example.com` | Where the default web client is served. |

Your accounts are named after the bare domain, while the homeserver answers
at `matrix.example.com`. Other servers and Matrix clients find it by fetching
two lookup files from `https://example.com/.well-known/matrix/`. The
`wellknown` service serves them (`ENABLE_WELLKNOWN`, on by default; needed
whenever the two names differ), and your reverse proxy routes that path to it.
The bare domain must resolve and answer HTTPS on that path, even without a
website there; if a site already lives there, add only that path.

The server file tells other servers to use port 443:

    {"m.server": "matrix.example.com:443"}

So you need no SRV record and no port 8448.

A server cannot change its name. A backup restores only onto a `config.env`
with the same `MATRIX_SERVER_NAME`.

## Proxied and DNS-only names

Behind Cloudflare or another CDN, each DNS record is either proxied (traffic
passes through the CDN; orange cloud in Cloudflare) or DNS only (points
straight at your IP address; grey cloud).

A CDN proxies web traffic (HTTPS and WebSocket), not the raw UDP and plain TCP
that call media uses. Every web name can be proxied, while the TURN relay's
name must be DNS only. Group calls also have a web name (`rtc`), which can be
proxied because call media goes directly to your public address rather than
through `rtc`. `turn` is the only name that must not be proxied.

Your home address stays hidden behind proxied web names, but is visible through
`turn` and to other participants in a call. Which name needs which setting, and
the certificate/upload rules: [setup.md](setup.md#behind-cloudflare-or-another-cdn).

## The TURN relay and group calls

There are two separate calling systems, and you can run both.

| | Classic one-to-one calls | Group calls and Element X calls |
|---|---|---|
| Used by | Element Web and classic Element mobile apps, for one-to-one calls | Element Call: group calls in Element Web, and every call in Element X |
| What the stack runs | a TURN relay, `coturn` (`ENABLE_COTURN=true`), or an external relay | a LiveKit media server and `lk-jwt` (`ENABLE_CALLS=true`), MatrixRTC |
| How media travels | peer to peer, or through the relay when peers cannot connect directly | to the media server, which forwards it to participants |
| What it needs outside the stack | a DNS-only name and two port forwards | one web name behind your reverse proxy and two port forwards |
| Page | [turn.md](turn.md) | [calls.md](calls.md) |

MatrixRTC calls do not use the TURN relay. Which client uses which system:
[calls.md](calls.md#what-works-with-it).

## How people sign in

By default the homeserver keeps accounts and passwords itself (`AUTH=synapse`),
with optional direct OIDC sign-in. With `AUTH=mas`, the Matrix Authentication
Service owns accounts, sign-in, and sessions on its own public hostname and
database, and can delegate sign-in to an OIDC provider; Synapse checks every
access token with it. A server migrated from Synapse auth with `mas migrate`
can return via `mas revert` before anyone signs in through MAS; once accounts
sign in through MAS, the server stays on it
([authentication.md](authentication.md)).

## The two settings files

Core server settings live in `config.env`: names, database, web clients,
workers, calls, push services (`ENABLE_SYGNAL`, `ENABLE_NTFY`), and versions.
Optional integrations live in `integrations.env` next to it: the 15 bridges,
`matrix-hookshot` webhooks, and the six ecosystem bots (`ENABLE_DRAUPNIR`,
`ENABLE_MAUBOT`, `ENABLE_FORGEJO_BOT`, `ENABLE_AI_BOT`, `ENABLE_FETCHERY_BOT`,
`ENABLE_MUSIC_BOT`). If you use none of those, you do not need
`integrations.env`. To start using it:

    cp integrations.example.env integrations.env

Both files use `KEY=value` syntax, are ignored by git, and should be `chmod 600`
because they may hold passwords (`doctor` warns if they are group- or
world-readable; [security.md](security.md#the-checkout-and-the-settings-files)).
Override their paths with `EIGENMATRIX_CONFIG` and `EIGENMATRIX_INTEGRATIONS`
(each named file must exist). Edit either file and run `./eigenmatrix up`;
re-running `up` with nothing changed does nothing.

Each setting belongs strictly to one file; placing a setting in the other file
stops every command and names where it belongs.

### Nothing is silently ignored

Every command validates both files before changing anything:

- **Unknown names fail fast:** a typo (such as `ENABLE_FEDERATON=false`) or
  wrong case stops `eigenmatrix` with the file, every unknown name, and the
  closest valid setting (`did you mean ENABLE_FEDERATION?`). Quickstart
  settings live in `config.example.env` and `integrations.example.env`;
  `./eigenmatrix settings` and [reference.md](reference.md#settings) list every
  setting.
- **Values are type-checked even when disabled:** invalid booleans
  (`ENABLE_CALLS=ture`), non-numeric ports, URLs where hostnames are expected,
  or unsupported values (`DATABASE=mysql`) fail before any write.
- **Allowed non-settings:** only standard proxy/Docker variables (`HTTP_PROXY`,
  `HTTPS_PROXY`, `NO_PROXY`, `ALL_PROXY` and lowercase forms, `CURL_CA_BUNDLE`,
  `SSL_CERT_FILE`, `SSL_CERT_DIR`, `DOCKER_HOST`, `DOCKER_CONTEXT`,
  `DOCKER_CONFIG`, `DOCKER_CERT_PATH`, `DOCKER_TLS_VERIFY`) and your own
  `LOCAL_*` helper variables are allowed in the files:

      LOCAL_DOMAIN=example.com
      MATRIX_SERVER_NAME=$LOCAL_DOMAIN
      MATRIX_HOMESERVER_HOST=matrix.$LOCAL_DOMAIN

Settings passed through the process environment still apply and are validated
(files take precedence), and `status`, `versions`, and `doctor` list every
setting sourced from the environment so overrides stay visible.

## What is precious and what is generated

You maintain `config.env` and optional `integrations.env` (plus any overrides
under `custom/`). `eigenmatrix` generates everything else.

**Precious** (cannot be rebuilt from settings alone; saved by
`./eigenmatrix backup` — see [backups.md](backups.md#what-is-saved)):

- **Secrets and signing key** in `SECRETS_DIR` (or `secrets.age`), above all
  `signing.key`, which is your server's cryptographic Matrix identity, plus MAS
  encryption keys and bridge registrations.
- **Databases:** Synapse's database, MAS's database (`AUTH=mas`), Maubot's
  database, and each bridge's database or SQLite file.
- **Uploaded media** in the media store (`DATA_DIR/synapse/media_store/` or
  `MEDIA_DIR`; [storage.md](storage.md)).
- **Service state:** persistent data for bridges, ecosystem bots, `ntfy`,
  persistent `valkey`, saved named custom topologies, and auth/double-puppet
  state markers.
- **Pinned versions (`versions.lock`):** the exact image digests running on
  this host. Without it, the next `up` pins offline from `components.lock`
  under the default `UPDATE_CHANNEL=release`, or queries upstream registries
  under `UPDATE_CHANNEL=latest` ([updating.md](updating.md)).
- **Your settings and overrides:** `config.env`, `integrations.env`, and
  `custom/` ([customizing.md](customizing.md)).

**Generated** (rebuilt from settings on `up`, `render`, and `restore`):
`compose.yaml`, `homeserver.yaml`, worker YAMLs, `edge.conf`, web client
configs, lookup files, call/TURN/webhook/MAS/ecosystem configs, and bridge
`config.yaml` files (built fresh from each image's example config while keeping
bridge-generated keys;
[bridges/README.md](bridges/README.md#what-the-tool-manages)). Hand edits to
generated files are overwritten; change settings or `custom/` instead.

Nothing important lives inside containers: every container mounts its state
from `DATA_DIR`, so containers can be recreated freely. For the exact path and
purpose of every file and folder, see [files.md](files.md).
