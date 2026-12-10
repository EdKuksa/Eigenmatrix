# Support matrix, compatibility, and limitations

What hosts, versions, features, backup formats, and rollbacks Eigenmatrix
supports, along with its technical boundaries and untested environments.

## Supported hosts and stack minimums

Eigenmatrix runs on x86-64 (`amd64`, tested) and 64-bit ARM (`arm64`, every
pinned image, `age` binary, and `bin/eigenmatrix-tui-linux-arm64` ships an
`arm64` build; untested on ARM hardware) Linux hosts with Bash 4.4+, GNU basic
programs, Docker Engine 25+, and the `docker compose` plugin (tested with
2.40+). Tested distro userlands, SELinux, snap Docker, `sudo`, and unsupported
host setups (rootless Docker, `userns-remap`, remote Docker, Docker Desktop,
Podman, busybox, 32-bit ARM, IPv6-only hosts, `DATA_DIR` on NFS/SMB) are
documented in [hosts.md](hosts.md); Unraid specifics are in
[unraid.md](unraid.md).

### Stack minimums

| Component | Minimum | Enforcement |
|---|---|---|
| Synapse | 1.126 (1.141+ for managed bridge encryption) | Older Synapse images are refused |
| Matrix Authentication Service (`AUTH=mas`) | 1.22 | Older MAS images (without `database.password_file`) are refused |
| PostgreSQL | Bundled: 17 (default) or 18 (`POSTGRES_MAJOR`). External: 14–18 (16+ for shared servers with untrusted roles) | Bundled major version mismatches are refused |
| Redis / Valkey (with Synapse workers) | Standalone Redis 6.0+ or Valkey 7.2+ | Older external versions, Cluster, and Sentinel are refused or unsupported ([workers.md](workers.md#managed-valkey-vs-external-redis)) |
| Go (optional) | 1.23+ | Only needed to compile the TUI locally with `./eigenmatrix tui --build` ([tui.md](tui.md#building-from-source)) |

## Feature support matrix

| Feature | Status | Details |
|---|---|---|
| Synapse homeserver & worker topologies | Supported | Single-host Synapse behind `edge` (1.126+), with 9 topology presets (`standard`, `lightweight`, `client`, `federation`, `media`, `bridge`, `balanced`, `high-throughput`, `custom` / `custom:<name>`, up to 16 workers across 8 roles) backed by managed Valkey or standalone external Redis 6.0+/Valkey 7.2+ ([setup.md](setup.md), [homeserver.md](homeserver.md), [workers.md](workers.md)) |
| Bundled PostgreSQL (`DATABASE=bundled`) | Supported | PostgreSQL 17 (default) or 18, one role and database per service ([database.md](database.md#bundled-default)) |
| External PostgreSQL (`DATABASE=external`) | Supported | PostgreSQL 14–18, with or without `DB_ADMIN_USER`, TLS verification, role isolation ([database.md](database.md#external)) |
| Web clients (8 multi-subdomain clients) | Supported | Element Web (`ENABLE_ELEMENT`), Hydrogen, Cinny, Sable, SchildiChat Web, FluffyChat Web, Commet Web (SHA-256 verified static bundle), and WizardChat with independent `eigenmatrix client` lifecycle ([clients.md](clients.md)) |
| Lookup files (`ENABLE_WELLKNOWN`) | Supported | Serves `/.well-known/matrix/server` and `/.well-known/matrix/client` ([setup.md](setup.md#step-1-dns)) |
| Local sign-in (`AUTH=synapse`, `PASSWORDS=true`) | Supported | Accounts, invite codes, password resets, email ([users.md](users.md), [email.md](email.md)) |
| Direct Synapse OIDC (`AUTH=synapse` with `OIDC_ISSUER`) | Supported | One OIDC provider, account linking, emergency password recovery ([authentication.md](authentication.md#a-server-with-authsynapse-and-a-provider)) |
| Matrix Authentication Service (`AUTH=mas`) | Supported | Fresh installs and `mas migrate` / `mas revert` from Synapse auth ([authentication.md](authentication.md)) |
| Reverse-proxy layouts | Supported | Localhost ports, shared Docker network (`PROXY_NETWORK` / `PROXY_CONTAINER`), internal HTTPS (`PROXY_TLS`); recipes for nginx, Caddy, and Nginx Proxy Manager ([reverse-proxy.md](reverse-proxy.md)) |
| Bridges (15 bridges in `integrations.env`) | Partial (varies by bridge) | 15 bridges with `bridge health --json`. Automated tests cover WhatsApp and Signal end-to-end, Discord/Telegram/iMessage startup checks, and `gvoice`, `irc`, `steam`, `email` in `scenario_new-bridges`; real-network login is not automated ([bridges/README.md](bridges/README.md#the-bridges)) |
| TURN relay (`ENABLE_COTURN` or external) | Supported | Classic 1:1 voice and video calls; cross-network audio/video is a manual release check ([turn.md](turn.md)) |
| Group calls and Element X calls (`ENABLE_CALLS`) | Supported | MatrixRTC with LiveKit and `lk-jwt-service`; cross-network media is a manual release check ([calls.md](calls.md)) |
| Webhooks & forges (`ENABLE_WEBHOOKS`, matrix-hookshot) | Supported | Generic HTTP webhooks (optional JS transforms) plus native GitHub, GitLab, and Jira integrations into unencrypted rooms ([webhooks.md](webhooks.md)) |
| Ecosystem services (7 optional services) | Supported | Draupnir moderation bot, Sygnal push gateway, ntfy UnifiedPush server, Maubot (with non-webhook Forgejo OAuth), Baibot AI chatbot, Fetchery Matrix Bot, and network-isolated Matrix Music Bot ([ecosystem.md](ecosystem.md)) |
| Custom configuration overrides (`custom/`) | Supported | Validated merges for `custom/synapse.yaml`, `custom/<client>.json`, `custom/element-assets/`, `custom/bridges/`, and `custom/sygnal.yaml` ([customizing.md](customizing.md)) |
| Dry-run change & update planning (`config plan`, `up --plan`, `update --plan`, `upgrade-check`) | Supported | Predicts container creates, updates, restarts, coordinated backup stops, rollback safety, and SemVer release compatibility with `--diff` and `--json` ([customizing.md](customizing.md#checking-showing-and-explaining), [updating.md](updating.md#previewing-impact-update---plan)) |
| Backups, encryption, and restore drills (`backup`, `backup verify --drill`, `restore`) | Supported | Plain or `age`-encrypted archives, live or coordinated, isolated scratch restore drills, plus TUI 4-step Guided Restoration Wizard ([backups.md](backups.md), [recovery.md](recovery.md)) |
| Encrypted secrets on disk and renewal (`secrets enable`, `secrets renew`) | Supported | `age`-encrypted store mounted into memory (`tmpfs`), in-place credential renewal with fail-closed proof probes ([security.md](security.md#secrets-kept-encrypted-on-disk), [security.md](security.md#rotating-secrets)) |
| Admin, moderation, and user offboarding | Supported | `status --stats`, `user suspend|devices|logout-*|offboard`, `room`, `report`, `media list|quarantine|protect|delete`, `federation`, `stats`, and `troubleshoot` ([admin.md](admin.md), [users.md](users.md)) |
| Interactive terminal interface (`./eigenmatrix`, `tui`) | Supported | 9-step Guided Setup Wizard and 10-tab Server Control Center shipped as verified static Linux `amd64`/`arm64` binaries (`bin/SHA256SUMS`), SSH/web-terminal compatible, or built locally with `./eigenmatrix tui --build` ([tui.md](tui.md)) |
| Monitoring and redacted diagnostics | Supported | `schema: 1` `--json` outputs across monitoring and admin commands, plus redacted `diagnose` bundles ([monitoring.md](monitoring.md), [troubleshooting.md](troubleshooting.md#a-diagnostic-bundle)) |
| Custom upstream images (`*_IMAGE` overrides) | Unsupported (allowed) | Accepted by configuration, but container hardening and checks assume the images in `components.lock` |
| Tailscale Serve / Funnel | Untested | Documented from upstream behaviour only ([reverse-proxy.md](reverse-proxy.md#tailscale-serve-and-funnel)) |

## Scope and limitations

### Outside scope

Eigenmatrix is intentionally limited to a single-host Docker Compose homeserver.
Single-host Synapse worker topologies (up to 16 workers across 8 roles) scale up
to your host's CPU, RAM, and PostgreSQL IOPS ceiling ([workers.md](workers.md)).
It does not provide:

- Multi-host deployments, cross-host Synapse worker clusters, Kubernetes, Docker
  Swarm, or high-availability clustering.
- Redis Cluster or Redis Sentinel failover (Synapse's replication bus supports
  standalone Redis 6.0+ or Valkey 7.2+ only;
  [workers.md](workers.md#managed-valkey-vs-external-redis)).
- Databases other than PostgreSQL (no SQLite, MySQL, or MariaDB;
  [database.md](database.md#what-about-sqlite-mysql-or-mariadb)).
- Managing your DNS records, public TLS certificates, reverse proxy, router port
  forwards, host systemd/Unraid scripts, or BlueBubbles Server on a Mac
  ([reverse-proxy.md](reverse-proxy.md), [ports.md](ports.md), `contrib/`).
- Custom Synapse plugins, custom image builds, Element white-label builds, a web
  admin GUI, or mandatory Prometheus/Grafana stacks.
- Standalone Element Call guest web app, call recording, or dial-in
  ([calls.md](calls.md#what-works-with-it)).
- Open registration without invite codes ([users.md](users.md)).

### Technical boundaries and untested environments

- **Static `instance_map` restarts:** changing the active Synapse worker shape
  or switching Redis endpoints restarts Synapse main and workers atomically
  because Synapse reads `instance_map` only at startup ([workers.md](workers.md)).
- **IPv6-only hosts:** `BIND_ADDRESS` and internal stack listeners use IPv4. A
  host without IPv6 works fine; an IPv6-only host is not supported
  ([hosts.md](hosts.md#not-supported)).
- **Calls, TURN, CGNAT, and HTTP tunnels:** `coturn` (`3478` TCP+UDP,
  `49160-49459` UDP) and LiveKit media (`7881` TCP, `7882` UDP) require direct
  router port forwards and cannot pass through a reverse proxy, CDN proxy,
  Cloudflare Tunnel, or Tailscale Funnel ([turn.md](turn.md),
  [calls.md](calls.md#router),
  [reverse-proxy.md](reverse-proxy.md#tailscale-serve-and-funnel)). Hosting
  TURN or LiveKit behind CGNAT without reachable forwarded ports prevents
  external call media from connecting, and routers without NAT loopback can
  block LAN-to-LAN calls ([calls.md](calls.md#without-nat-loopback)).
- **Single-host security boundary and `16 MiB` tmpfs cap:** host root and anyone
  in the `docker` group can read running secrets from memory, files, or
  `docker exec` ([security.md](security.md#what-still-holds-a-secret-and-why)).
  The in-memory secrets store (`secrets enable`) requires root to mount `tmpfs`,
  is capped at `16 MiB` shared with bridge configs, and does not keep services'
  process memory out of unencrypted swap ([security.md](security.md#limits)).
- **No automatic rollback (`exit 3`):** `eigenmatrix update` stops and exits `3`
  if a service fails to come back rather than rolling back automatically
  ([updating.md](updating.md#update-automatically)).
- **External PostgreSQL `lc_messages` requirement:** under `DATABASE=external`,
  the password-healing login check ([database.md](database.md#without-an-administrator))
  and the `secrets renew` database password proof probe
  ([security.md](security.md#rotating-secrets)) match PostgreSQL's English
  `password authentication failed` message. Configure English `lc_messages`
  (such as `C` or `en_US.UTF-8`) on the external PostgreSQL server so failed
  logins and proof probes do not fail closed.
- **Untested environments:** SELinux enforcing on a real host
  ([hosts.md](hosts.md#selinux)), ARM64 hardware
  ([hosts.md](hosts.md#expected-to-work)), real host reboots with systemd or
  Unraid (`contrib/systemd/` passes `systemd-analyze verify` and `boot` is
  tested in simulated reboots; [test/README.md](../test/README.md#not-covered)),
  OpenSSL 1.1.1 (tested distros ship OpenSSL 3.0–4.0), `MEDIA_DIR` on NFS/SMB
  shares ([storage.md](storage.md#network-shares)), Tailscale Serve/Funnel
  ([reverse-proxy.md](reverse-proxy.md#tailscale-serve-and-funnel)), `sudo`,
  snap Docker, Docker Engine 25–28, and Docker Compose older than 2.40
  ([hosts.md](hosts.md#not-tested)).

## Bridge and ecosystem limits

- **Automated validation stops at the bridge bot:** WhatsApp and Signal have
  full suite coverage (startup, bot replies, permissions, double puppeting,
  end-to-bridge encryption, MAS migration, backup/restore); Discord, Telegram,
  and iMessage have startup checks; and `gvoice`, `irc`, `steam`, and `email`
  are verified in `scenario_new-bridges` (startup, config validation, and health
  probes). No bridge is logged into a live remote network in automated tests
  ([bridges/README.md](bridges/README.md#the-bridges)).
- **Per-bridge exclusions:**
  - **iMessage:** `BRIDGE_IMESSAGE_ENCRYPTION` (`on`/`required`) is refused
    (`mautrix-imessage` lacks `msc4190`), double puppeting is unsupported,
    `BRIDGE_IMESSAGE_USERS`/`ADMINS`/`RELAY` are refused, and it serves one
    account (`BRIDGE_IMESSAGE_USER`) via BlueBubbles Server on a Mac
    ([bridges/imessage.md](bridges/imessage.md)).
  - **Twitter/X:** `BRIDGE_TWITTER_ENCRYPTION` (`on`/`required`) is refused
    (unimplemented upstream), and double puppeting is untested upstream.
  - **Discord:** `BRIDGE_DISCORD_RELAY=true` is refused (uses Discord webhooks
    instead) and `BRIDGE_DISCORD_HISTORY=recent` is refused (use `none` or a
    numeric count; [bridges/discord.md](bridges/discord.md)).
  - **IRC (Heisenbridge):** `BRIDGE_IRC_ENCRYPTION` (`on`/`required`) is
    refused (set `BRIDGE_IRC_ENCRYPTION=off` when global
    `BRIDGE_ENCRYPTION=on`), no double puppeting, `BRIDGE_IRC_USERS`/`ADMINS`/
    `RELAY`/`HISTORY` are refused (uses `BRIDGE_IRC_OWNER` and `@heisenbridge`
    admin room), stateless with no PostgreSQL database, and `BRIDGE_IRC_PORT`
    must be `>= 1024` ([bridges/irc.md](bridges/irc.md)).
  - **Email (Postmoogle):** refused under `AUTH=mas`, manages encryption
    natively rather than mautrix `msc4190` (`BRIDGE_EMAIL_ENCRYPTION=on|required`
    refused; set `BRIDGE_EMAIL_ENCRYPTION=off` when global
    `BRIDGE_ENCRYPTION=on`), no double puppeting, `BRIDGE_EMAIL_USERS`/`RELAY`/
    `HISTORY` are refused (uses `!pm users`, `BRIDGE_EMAIL_ADMINS`, and
    `BRIDGE_EMAIL_RELAY_HOST`), and `BRIDGE_EMAIL_SMTP_PORT` must be `>= 1024`
    ([bridges/email.md](bridges/email.md)).
- **End-to-bridge encryption boundaries:** encryption terminates at the bridge
  process (which sees plaintext in memory), is not retroactive for existing
  rooms/messages, and shares host exposure with Synapse
  ([bridges/README.md](bridges/README.md#encryption)).
- **`AUTH=mas` incompatibilities:** `BRIDGE_EMAIL=true` (Postmoogle),
  `ENABLE_DRAUPNIR=true`, and `ENABLE_AI_BOT=true` (Baibot) are refused under
  `AUTH=mas` because they rely on Synapse password or Admin API login.
  `fetchery-bot` and `music-bot` work under `AUTH=mas`, but require manually
  issuing MAS access tokens and storing them with
  `eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN` / `MUSIC_BOT_ACCESS_TOKEN`
  ([ecosystem.md](ecosystem.md)).
- **Hookshot webhooks (`ENABLE_WEBHOOKS`):** unencrypted rooms only.
  Eigenmatrix runs managed Valkey or external Redis for Synapse workers, not
  wired to Hookshot encryption, and does not enable the experimental homeserver
  features Hookshot encryption requires ([webhooks.md](webhooks.md#limitations)).
  Supported integrations are generic HTTP webhooks (with optional sandboxed JS
  transforms) plus native GitHub, GitLab, and Jira; feeds, widgets, and native
  Forgejo webhooks are not configured (for Forgejo, use generic webhooks or the
  non-webhook Maubot Forgejo OAuth integration;
  [ecosystem.md](ecosystem.md#maubot-and-forgejo-bot)). Every generic webhook
  message comes from the hookshot bot, and the webhook URL is the sole
  credential.

## Backup and rollback limits

### Backup archive format compatibility

Each archive records its format version in `manifest.txt` (`format=1`, set by
`BACKUP_FORMAT` in `eigenmatrix`). `restore` and `backup verify --drill` check
the format before changing anything and refuse unknown formats.

| Archive format | Written by | Restored and drilled by | Contents and compatibility notes |
|---|---|---|---|
| `1` | `eigenmatrix 1.0.0` | `eigenmatrix 1.0.0` | Plain (`.tar.gz`) or `age`-encrypted (`.tar.gz.age` with `.sha256`). Contains `manifest.txt`, `db/*.dump`, `secrets/` or `secrets.age`, `synapse/` (with media unless `--no-media`), `bridges/`, `mas/`, `draupnir/`, `ntfy/`, `maubot/`, `baibot/`, `fetchery-bot/`, `musicbot/data/`, `valkey/`, `topologies/`, `auth.state`, `oidc.issuer`, `double-puppet.excluded`, `versions.lock`, settings copies, and `custom/`. |

Database dumps inside an archive are created with `pg_dump` in custom format.
Restore onto the same PostgreSQL major version or a newer one than
`postgres_server` in `manifest.txt`; restoring dumps from a newer PostgreSQL
major onto an older server is refused before anything changes
([backups.md](backups.md#external-database)).

### Rollback limits

`eigenmatrix rollback` swaps `versions.lock` and `versions.lock.previous`
([updating.md](updating.md#rolling-back)). `eigenmatrix rollback --to last-good`
(and `last-good.1`, `last-good.2`) restores `versions.lock` from a saved
working snapshot in `SECRETS_DIR` and prints a redacted settings diff without
overwriting `config.env` or `integrations.env`.

| Component | Reversible with `rollback`? | Limit and recovery path |
|---|---|---|
| Synapse | Only while `schema_compat_version` allows the older image | `rollback` checks both schema versions first and refuses across an incompatible database migration. Going back across one requires restoring the pre-update backup (`eigenmatrix restore <archive> --force`), which loses data written after that backup. |
| Matrix Authentication Service (`AUTH=mas`) | Warned (forward-only migrations) | MAS applies forward-only database migrations on startup. If an older release fails to start on the migrated database, restore the pre-update backup. |
| Bridges | Warned (forward-only migrations) | Each bridge migrates its own PostgreSQL database (or SQLite file for iMessage). Check `eigenmatrix logs bridge-<name>`; if an older release refuses the database, restore the pre-update backup. |
| `ntfy`, `draupnir`, `baibot`, `maubot`, `fetchery-bot`, `music-bot` | Warned / stateful | Keep state in PostgreSQL (`maubot`) or `DATA_DIR/<service>`; inspect `eigenmatrix logs <service>` after rolling back and restore the pre-update backup if an older release refuses the database or state. |
| PostgreSQL (`DATABASE=bundled`) | Minor versions only (within `POSTGRES_MAJOR`) | Minor releases share the on-disk format. Moving between major versions is a manual dump/restore procedure ([updating.md](updating.md#moving-postgresql-to-a-new-major-version)) that `rollback` does not reverse. |
| All 8 web clients, lookup files (`wellknown`), `edge`, `valkey`, `sygnal`, `hookshot`, `coturn`, LiveKit, `lk-jwt` | Yes | Stateless locally (`hookshot` stores room connections in Matrix room state; Commet uses atomic static bundles); roll back freely via `rollback` or `client rollback`. |
