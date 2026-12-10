<p align="center">
  <img src="docs/images/logo.svg" alt="Eigenmatrix" width="96" height="96">
</p>

<h1 align="center">Eigenmatrix</h1>

<p align="center">
  <strong>A hardened, single-host <a href="https://matrix.org">Matrix</a> stack manager with zero runtime dependencies beyond Docker Compose and Bash.</strong>
</p>

<p align="center">
  <a href="#"><img src="https://img.shields.io/badge/version-1.0.0-0ea5e9" alt="Version 1.0.0"></a>
  <a href="docs/hosts.md"><img src="https://img.shields.io/badge/linux-amd64%20%7C%20arm64-22c55e" alt="Linux amd64 | arm64"></a>
  <a href="docs/hosts.md"><img src="https://img.shields.io/badge/runtime-Docker%20Compose%20%2B%20Bash%204.4%2B-6366f1" alt="Docker Compose + Bash 4.4+"></a>
  <a href="LICENSE.md"><img src="https://img.shields.io/badge/licence-AGPL--3.0-22c55e" alt="GNU AGPL v3.0"></a>
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> &middot;
  <a href="#terminal-interface-showcase">TUI</a> &middot;
  <a href="#platform-overview">Features</a> &middot;
  <a href="#how-it-fits-together">Architecture</a> &middot;
  <a href="docs/workers.md">Topologies</a> &middot;
  <a href="docs/bridges/README.md">Bridges</a> &middot;
  <a href="#documentation-map">Docs</a>
</p>

---

Fill in `config.env` (and optionally `integrations.env`) — or walk through the
built-in full-screen terminal interface — and `eigenmatrix` generates every
secret, signing key, service configuration, and Compose file, validates the
result before touching running containers, and manages the entire stack's
day-two lifecycle. Re-running `./eigenmatrix up` is idempotent and never
overwrites secrets or keys.

Designed for self-hosters who run Docker and a reverse proxy on a Linux server,
VPS, NAS, or Unraid host without maintaining Ansible playbooks or Kubernetes.

---

## Terminal interface showcase

Run `./eigenmatrix` on any local terminal, SSH session, `tmux`, or web terminal
(including Unraid) to launch the built-in static Go TUI (verified against
`bin/SHA256SUMS`, zero host dependencies; [docs/tui.md](docs/tui.md)). On a
fresh install it starts with a **Setup Mode Chooser**:

- **Standard Setup (Quick — 4 screens):** Probes your host CPU, RAM, disk, and
  OS (Unraid vs Linux) and auto-configures the best **homeserver engine**
  (`Tuwunel` vs `Synapse`) and **topology** — or honors your explicit choice of
  `Synapse`, `Tuwunel`, or `Continuwuity` while still computing a full
  hardware-tuned auto-configuration.
- **Advanced Setup (Full — 9 steps):** Manual control over every homeserver,
  storage/UID, reverse proxy, auth, web client, call, bridge, bot, and worker
  setting, with inline **Details & Implications** explanations.

Once configured, `./eigenmatrix` opens the 10-tab **Server Control Center**.

### Live Server Control Center

Monitor per-container CPU, memory, uptime, topology/Redis status, storage
utilization, updates, and secrets state across 10 keyboard-first tabs.

![Eigenmatrix Server Control Center Dashboard](docs/images/tui-dashboard.png)

<details>
<summary><strong>More TUI screenshots:</strong> Scaling &amp; Topology, 9-Step Setup Wizard, and Day-Two Moderation</summary>

#### Scaling &amp; Topology Control Center

Switch across 9 Synapse worker topology presets or named custom layouts, scale
roles inline, inspect PostgreSQL connection budgets, and manage bundled Valkey
or external Redis with live container-network checks.

![Eigenmatrix Scaling & Topology Control Center](docs/images/tui-topology.png)

#### Guided 9-Step Setup Wizard

Configure server identity, storage, reverse proxy layout, authentication,
multi-subdomain web clients, calls, 15 bridges, ecosystem bots, and Synapse
workers with inline **Details &amp; Implications** guidance and collision checks.

![Eigenmatrix Guided Setup Wizard — Web Clients Studio](docs/images/tui-setup.png)

#### Day-Two Moderation &amp; Administration

Inspect and manage users, active device sessions, rooms, abuse reports, media
quarantine, federation queues, updates, disaster recovery, and TLS/DNS health
without exposing Synapse's admin API publicly.

![Eigenmatrix Rooms & Moderation Control Center](docs/images/tui-admin.png)

</details>

---

## Ways to run Eigenmatrix

- **Interactive TUI (`./eigenmatrix`):** Prebuilt verified static binaries for
  `linux/amd64` and `linux/arm64` in `bin/`, or compile locally with
  `./eigenmatrix tui --build` (Go 1.23+; [docs/tui.md](docs/tui.md)).
- **Interactive CLI setup (`./eigenmatrix setup`):** Line-by-line prompts that
  write `config.env`, run read-only `preflight`, and print exact DNS and proxy
  targets without touching `DATA_DIR` ([docs/setup.md](docs/setup.md)).
- **Declarative / scriptable CLI (`./eigenmatrix <command>`):** Edit
  `config.env` and optional `integrations.env` from the example files and
  automate operations with `schema: 1` `--json` outputs
  ([docs/monitoring.md](docs/monitoring.md),
  [docs/reference.md](docs/reference.md)).

---

## Platform overview

### Core homeservers, reverse proxy, authentication & single-host scaling

- **Choice of three Matrix homeserver engines (`HOMESERVER`):**
  - **Synapse (`HOMESERVER=synapse`, default):** Python + PostgreSQL reference
    server with 9 single-host worker topologies, `AUTH=mas` OIDC, and REST admin
    APIs.
  - **Tuwunel (`HOMESERVER=tuwunel`):** Fast Rust + embedded RocksDB successor
    to `conduwuit` (~80–150 MiB RAM), native Element X Simplified Sliding Sync &
    Element Call, skipping PostgreSQL unless bridges/Maubot are enabled.
  - **Continuwuity (`HOMESERVER=continuwuity`):** Active Rust + embedded RocksDB
    `conduwuit` continuation sharing the same lightweight single-process model.
  - *(Permanent once initialized — locked by `DATA_DIR/.eigenmatrix-homeserver`;
    see [docs/homeserver.md](docs/homeserver.md#choosing-a-homeserver-engine).)*
- **Built-in Traefik v3 HTTPS or external reverse proxy (`PROXY_MODE`):**
  - **No existing reverse proxy (`PROXY_MODE=bundled`):** Optional built-in
    **Traefik v3** with automatic Let's Encrypt HTTPS (`HTTP-01`, `TLS-ALPN-01`,
    or **100+ built-in Lego `DNS-01` providers** including Cloudflare, DuckDNS,
    Route53, Porkbun, and Hetzner), running non-root (`RUN_UID`), `read_only`,
    with zero `/var/run/docker.sock` mount and Unraid-safe custom ports.
  - **Existing NPM / Caddy / nginx / Traefik (`PROXY_MODE=external`):** Generate
    exact populated configs anytime via
    `./eigenmatrix proxy recipe <npm|caddy|nginx|traefik>` or press `[r]` right
    inside the TUI ([docs/reverse-proxy.md](docs/reverse-proxy.md)).
- **100% non-root container isolation:** Every container runs non-root from
  PID 1 (including `mautrix` bridges), with `no-new-privileges:true`,
  `cap_drop: ALL`, `read_only: true`, size-bounded `tmpfs`, and `pids_limit`
  bounds ([docs/security.md](docs/security.md#what-each-container-may-do)).
- **Hardware-aware stack recommendations (`./eigenmatrix recommend`):** Probes
  cgroup-aware CPU, RAM, disk, and OS to recommend the best engine + topology
  for `auto` or auto-tune any explicit engine (`synapse`, `tuwunel`,
  `continuwuity`).
- **Flexible sign-in:** Built-in password accounts, direct Synapse OIDC, or the
  **Matrix Authentication Service (`AUTH=mas`, Synapse)** with OIDC SSO (such as
  Authentik or Keycloak), emergency local recovery access, and `mas migrate` /
  `mas revert` ([docs/authentication.md](docs/authentication.md)).
- **PostgreSQL 17 or 18:** Bundled (`DATABASE=bundled`) or external
  (`DATABASE=external`, PostgreSQL 14–18), with strict per-service roles and
  databases (omitted automatically on Rust homeservers when no Postgres-backed
  bridge or Maubot is enabled; [docs/database.md](docs/database.md)).
- **Single-host Synapse worker topologies & Redis:** Start on monolithic
  `standard` and scale across 9 presets (`lightweight`, `client`, `federation`,
  `media`, `bridge`, `balanced`, `high-throughput`, `custom` / `custom:<name>`)
  covering 8 worker roles (up to 16 workers), room-ID hash affinity in `edge`,
  automatic PostgreSQL connection budgeting, and managed Valkey or standalone
  external Redis — with zero external reverse proxy changes
  ([docs/workers.md](docs/workers.md)).
- **Voice & video calls:** Optional bundled `coturn` TURN relay for classic 1:1
  calls ([docs/turn.md](docs/turn.md)) and LiveKit MatrixRTC (`lk-jwt` +
  `livekit`) for group and Element X calls ([docs/calls.md](docs/calls.md)).

### 8 multi-subdomain web clients

Run any combination of **Element Web, Hydrogen, Cinny, Sable, SchildiChat Web,
FluffyChat Web, Commet Web** (SHA-256 verified pinned static bundle served by
hardened nginx), and **WizardChat**, each on its own subdomain with collision
protection and independent `eigenmatrix client` lifecycle management without
restarting Synapse ([docs/clients.md](docs/clients.md)).

### 15 bridges & native forge integrations

- **15 chat & messaging bridges** configured in `integrations.env`:
  **WhatsApp, Signal, Telegram, Discord, Slack, Google Messages, Google Voice,
  Meta (Facebook Messenger), Twitter/X, Bluesky, LinkedIn, iMessage (via
  BlueBubbles), IRC (Heisenbridge), Steam, and Email (Postmoogle)** — with
  managed databases, end-to-bridge encryption, double puppeting, relay mode,
  and live `bridge health --json` probes
  ([docs/bridges/README.md](docs/bridges/README.md)).
- **Webhooks & git forges:** `matrix-hookshot` for generic HTTP webhooks (with
  optional sandboxed JS transforms) plus native **GitHub, GitLab, and Jira**
  integrations ([docs/webhooks.md](docs/webhooks.md)), alongside **Maubot
  Forgejo OAuth2** for non-webhook Forgejo room workflows
  ([docs/ecosystem.md](docs/ecosystem.md#maubot-and-forgejo-bot)).

### Ecosystem services

Seven optional companion services with hardened defaults and isolated
credentials ([docs/ecosystem.md](docs/ecosystem.md)):

- **Draupnir** moderation bot (auto-provisioned admin bot and management room).
- **Sygnal** push notification gateway (VAPID WebPush plus APNs/FCM overrides).
- **ntfy** UnifiedPush notification server (with WebSocket routing and backups).
- **Maubot** modular bot host (dedicated PostgreSQL role/database + Forgejo OAuth).
- **Baibot** end-to-end encrypted AI chatbot supporting **OpenAI, Anthropic,
  Ollama, and OpenAI-compatible** providers.
- **Fetchery Matrix Bot** (`fetchery-matrix`) for media requests, room approval
  prompts, and HMAC-protected download webhooks.
- **Matrix Music Bot** (`matrix-music-bot`) for Element Call (MatrixRTC) room
  audio streaming on a dedicated network-isolated `${COMPOSE_PROJECT}_musicbot`
  bridge.

### Operations, moderation & disaster recovery

- **Live telemetry & admin CLI:** Per-container CPU/RAM/uptime and storage bars
  (`status --stats`), account/device/offboard management (`user`), rooms,
  abuse reports, media quarantine, federation queues, and aggregate `stats`
  ([docs/admin.md](docs/admin.md), [docs/users.md](docs/users.md)).
- **Diagnostics & TLS verification:** `troubleshoot` (DNS, federation, port 443
  TLS expiry, redacted container errors), end-to-end public `doctor`, and
  redacted `diagnose` support bundles
  ([docs/troubleshooting.md](docs/troubleshooting.md)).
- **Safe updates & rollbacks:** Digest-pinned `components.lock` releases,
  SemVer `upgrade-check`, read-only `update --plan`, coordinated pre-update
  backups, `last-good` rollback generations, and Synapse schema compatibility
  checks ([docs/updating.md](docs/updating.md)).
- **Backups & guided restoration:** Live or `--coordinated` single-archive
  backups, `age` encryption, isolated scratch restore drills
  (`backup verify --drill`), CLI `restore`, and the TUI 4-step Guided
  Restoration Wizard ([docs/backups.md](docs/backups.md),
  [docs/recovery.md](docs/recovery.md)).

### Security architecture

- **Hardened containers:** Every container runs with a read-only root file
  system, `cap_drop: ALL`, and `no-new-privileges:true`. Core services,
  additional web clients, ecosystem bots, `bridge-irc`, `bridge-steam`, and
  `bridge-email` run directly as `RUN_UID:RUN_GID` (Element Web runs as its
  image's unprivileged `nginx` user; `coturn` adds `NET_BIND_SERVICE` in its
  bounding set; the 12 mautrix bridges start as root with `CHOWN`,
  `DAC_OVERRIDE`, `SETUID`, and `SETGID` before dropping to `RUN_UID:RUN_GID`
  via `su-exec`;
  [docs/security.md](docs/security.md#what-each-container-may-do)).
- **Secret isolation & encryption at rest:** Every secret lives in `SECRETS_DIR`
  (never inline in `compose.yaml` or `DATA_DIR`), with optional `age`-encrypted
  on-disk storage decrypted into memory (`tmpfs`) only while the server runs
  and in-place `secrets renew` rotation ([docs/security.md](docs/security.md)).
- **Fail-closed `edge` proxy:** Blocks internal admin endpoints, enforces
  trusted reverse proxy headers (`PROXY_TRUSTED`), and supports localhost
  ports, shared Docker networks (`PROXY_NETWORK` / `PROXY_CONTAINER`), or
  managed internal HTTPS (`PROXY_TLS=true`)
  ([docs/reverse-proxy.md](docs/reverse-proxy.md)).

---

## How it fits together

```mermaid
flowchart LR
    RP["Your Reverse Proxy\n(nginx / Caddy / NPM / Traefik)"] --> EDGE["edge\n(fail-closed nginx gateway)"]
    EDGE --> SYN["Synapse Main\n+ Optional Workers (8 roles)"]
    EDGE --> WEB["8 Web Clients\n& .well-known"]
    EDGE --> CALLS["Calls\n(LiveKit + lk-jwt + coturn)"]
    EDGE --> AUTH["MAS (OIDC)\n& Hookshot"]
    SYN <--> BUS["Valkey / External Redis\n& PostgreSQL 17/18"]
    SYN <--> EXT["15 Bridges\n& Ecosystem Bots"]
```

```text
internet --HTTPS 443--> your reverse proxy (nginx, Caddy, NPM, Traefik, ...)
                            |
        127.0.0.1 ports, PROXY_NETWORK, or internal HTTPS (PROXY_TLS=true)
                            |
                          edge  (fail-closed nginx gateway)
  8008 SYNAPSE_PORT   --> synapse:8008  (+ optional workers / media worker)
  8080 ELEMENT_PORT   --> element:80    * (plus 8091-8097 for 7 more web clients)
  8081 WELLKNOWN_PORT --> wellknown     * (/.well-known/matrix/*)
  8082 CALLS_PORT     --> rtc-proxy     * (/livekit/jwt/ -> lk-jwt, /livekit/sfu/ -> livekit)
  8084 WEBHOOKS_PORT  --> hookshot      * (generic webhooks + GitHub/GitLab/Jira)
  8085 MAS_PORT       --> mas           * (Matrix Authentication Service, AUTH=mas)
  8088-8090           --> sygnal / ntfy / maubot *

host-bound optional listeners (not via edge):
  $BIND_ADDRESS:2525 TCP (default 127.0.0.1) --> bridge-email (Postmoogle) *
  127.0.0.1:8098 TCP (loopback only)         --> fetchery-bot webhook * (when PROXY_NETWORK & FETCHERY_NETWORK unset)

internet --direct router forwards (optional, calls only)-->
  3478 TCP+UDP, 49160-49459 UDP  --> coturn *
  7881 TCP, 7882 UDP             --> livekit *

internal stack network only (never published):
  synapse / workers (8 roles) <--> valkey / external Redis * | postgres | mas * | bridge-* * | draupnir * | baibot * | fetchery-bot *
isolated musicbot network (${COMPOSE_PROJECT}_musicbot):
  music-bot * <--> edge:18008  (reaches LiveKit signaling via CALLS_HOST)
```

`*` marks optional services that stay off until enabled. See
[docs/ports.md](docs/ports.md) and [docs/reverse-proxy.md](docs/reverse-proxy.md)
for every port and layout.

---

## Quick start

You need a Linux host with Docker Engine 25+, the `docker compose` plugin,
Bash 4.4+, GNU coreutils/tar/findutils, `curl`, `openssl`, a domain whose DNS
you control, and an HTTPS reverse proxy
([docs/setup.md](docs/setup.md#before-you-start)).

1. **Create DNS records** for your public hostnames (`example.com`,
   `matrix.example.com`, and any web clients or optional services;
   [docs/setup.md](docs/setup.md#step-1-dns)).
2. **Clone and configure:**

```bash
umask 022
git clone <repository-url> eigenmatrix && cd eigenmatrix
./eigenmatrix                        # opens the 9-step Guided Setup TUI
./eigenmatrix up                     # generates secrets/configs and starts the stack
./eigenmatrix user add alice --admin
```

   For headless terminals or manual editing, run `./eigenmatrix setup` or copy
   `config.example.env` to `config.env` (`chmod 600 config.env`) and run
   `./eigenmatrix up`.
3. **Add reverse proxy entries** from your public HTTPS names to `edge`
   ([docs/reverse-proxy.md](docs/reverse-proxy.md)).
4. **Verify from the outside:**

```bash
./eigenmatrix doctor
./eigenmatrix troubleshoot
```

5. **Updating Eigenmatrix itself:**

```bash
./eigenmatrix self-update            # safe umask 022 git fetch/pull + chmod go-w
./eigenmatrix upgrade-check          # verify release compatibility
./eigenmatrix up                     # apply any rendered config changes
```

   *(If upstream history was rewritten or squashed, pass `--reset`: `./eigenmatrix self-update --reset`. Manual equivalent: `(umask 022 && git pull && chmod -R go-w .)`.)*

On Unraid, follow [docs/unraid.md](docs/unraid.md).

---

## Documentation map

- **Getting started:** [docs/README.md](docs/README.md) (full index) ·
  [docs/tui.md](docs/tui.md) · [docs/setup.md](docs/setup.md) ·
  [docs/concepts.md](docs/concepts.md) · [docs/hosts.md](docs/hosts.md) ·
  [docs/unraid.md](docs/unraid.md)
- **Networking & core setup:** [docs/reverse-proxy.md](docs/reverse-proxy.md) ·
  [docs/ports.md](docs/ports.md) · [docs/networking.md](docs/networking.md) ·
  [docs/database.md](docs/database.md) · [docs/homeserver.md](docs/homeserver.md) ·
  [docs/workers.md](docs/workers.md) · [docs/customizing.md](docs/customizing.md) ·
  [docs/email.md](docs/email.md)
- **Web clients & calls:** [docs/clients.md](docs/clients.md) ·
  [docs/turn.md](docs/turn.md) · [docs/calls.md](docs/calls.md)
- **Bridges, webhooks & ecosystem:**
  [docs/bridges/README.md](docs/bridges/README.md) ·
  [docs/webhooks.md](docs/webhooks.md) · [docs/ecosystem.md](docs/ecosystem.md)
- **Operations, security & recovery:** [docs/admin.md](docs/admin.md) ·
  [docs/users.md](docs/users.md) ·
  [docs/authentication.md](docs/authentication.md) ·
  [docs/updating.md](docs/updating.md) · [docs/backups.md](docs/backups.md) ·
  [docs/recovery.md](docs/recovery.md) · [docs/storage.md](docs/storage.md) ·
  [docs/monitoring.md](docs/monitoring.md) ·
  [docs/troubleshooting.md](docs/troubleshooting.md) ·
  [docs/security.md](docs/security.md)
- **Reference & project:** [docs/reference.md](docs/reference.md) ·
  [docs/files.md](docs/files.md) · [docs/support.md](docs/support.md) ·
  [SECURITY.md](SECURITY.md) · [CONTRIBUTING.md](CONTRIBUTING.md)

---

## Scope

Eigenmatrix targets hardened single-host Docker Compose deployments. It does
not manage multi-host clusters, Kubernetes, Docker Swarm, SQLite/MySQL/MariaDB
databases, public DNS/router rules, open uninvited registration, or automatic
unattended rollback after a failed update. See
[docs/support.md](docs/support.md) for the complete support matrix, technical
boundaries, and compatibility limits.

## Licence

Eigenmatrix is free software licensed under the
[GNU Affero General Public License v3.0 (AGPL-3.0-or-later)](LICENSE.md).

In short: you may use, modify, and share Eigenmatrix freely (including
commercially), provided that any modified copies you distribute or run as a
network service make their corresponding source code available under the same
AGPL-3.0 terms. The licence text in [LICENSE.md](LICENSE.md) is the authority;
this summary is not.

Copyright (C) the Eigenmatrix authors

The software this tool sets up (Synapse, Tuwunel, Continuwuity, Traefik,
PostgreSQL, web clients, bridges, and ecosystem services) is not part of this
repository and is covered by its own licences.
