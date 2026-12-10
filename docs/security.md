# Who can read and change the server's files

`eigenmatrix` typically runs as root and invokes `docker compose` on
`DATA_DIR/compose.yaml` with images pinned in `DATA_DIR/versions.lock`. Anyone
who can alter `eigenmatrix`, the settings files (sourced by bash),
`compose.yaml`, or `versions.lock` controls what runs on the host. Every file
and directory `eigenmatrix` creates therefore gets explicit ownership and
permissions independent of the caller's shell umask.

## Contents

- [What eigenmatrix sets](#what-eigenmatrix-sets)
- [Secrets](#secrets)
- [Secrets kept encrypted on disk](#secrets-kept-encrypted-on-disk)
- [One eigenmatrix at a time](#one-eigenmatrix-at-a-time)
- [Two layers: the secrets store and disk encryption](#two-layers-the-secrets-store-and-disk-encryption)
- [Loosened permissions: the first command tightens them](#loosened-permissions-the-first-command-tightens-them)
- [What each container may do](#what-each-container-may-do)
- [What a service puts in its own folder](#what-a-service-puts-in-its-own-folder)
- [The checkout and the settings files](#the-checkout-and-the-settings-files)
- [What `doctor` reports](#what-doctor-reports)
- [Your own certificate authority](#your-own-certificate-authority)
- [What the reverse proxy must not do](#what-the-reverse-proxy-must-not-do)
- [On Unraid](#on-unraid)

## What eigenmatrix sets

`eigenmatrix` starts with `umask 077` and applies the `PERMISSIONS` table built
into the script to every path it creates. "root" means the user running
`eigenmatrix` (normally root); "run" means `RUN_UID:RUN_GID` (on Unraid,
`99:100`).

| Path (under `DATA_DIR`) | Owner | Mode | Purpose |
|---|---|---|---|
| `DATA_DIR` itself | root | 700 | Private root container for all server state (containers bind-mount child paths directly). |
| `store-id`, `.eigenmatrix.lock`, `.eigenmatrix-version`, `.eigenmatrix-topology` | root | 600 | Tmpfs store ID, `flock` file, release stamp, and applied worker topology stamp. No secrets. |
| `compose.yaml`, `versions.lock`, `versions.lock.previous` | root | 600 | Compose definition and pinned image digests. No secrets. |
| `secrets/` (`SECRETS_DIR`) | root | 700 | All generated keys, passwords, and tokens ([Secrets](#secrets)). May live outside `DATA_DIR`. |
| `synapse/`, `synapse/media_store/` | run | 700 | Homeserver data and local media store (`MEDIA_DIR` uses `run` `700` when separate, with `.eigenmatrix-media` `run` `600`). |
| `synapse/homeserver.yaml`, `synapse/log.config` | run | 600 | Synapse configs referencing `/run/secrets/*`. No secrets. |
| `media.moving`, `media.retired` | root | 600 | Media move state and retired-copy records ([storage.md](storage.md)). |
| `postgres/` | run | 700 | Bundled PostgreSQL parent folder (`pgdata/` inside keeps PostgreSQL's own permissions). |
| `valkey/` | run | 700 | Persistent managed Valkey RDB/AOF directory when `VALKEY_PERSISTENCE` is `rdb` or `aof`. |
| `element/`, `element/config.json` | root | 700 / 644 | Element Web config (`644` so the image's `nginx` user can read it). |
| `element/custom/`, `element/custom/*`, `element/custom.checked` | root | 755 / 644 / 600 | Staged `custom/element-assets/` and merge digest marker. |
| `clients/`, `clients/*`, `clients/*/config.json`, `clients/*/default.conf`, `clients/*/custom.checked`, `clients/commet/*` | root | 700 / 700 / 644 / 644 / 600 / 755 | Generated configs for the seven additional web clients and Commet's static bundle ([clients.md](clients.md)). |
| `wellknown/`, `wellknown/default.conf`, `wellknown/html/.well-known/matrix/*` | root | 700 / 644 / 755 (dirs) & 644 (files) | Public `.well-known` lookup files read by `wellknown` (`RUN_UID`). |
| `calls/`, `calls/livekit.yaml`, `calls/rtc-proxy.conf`, `calls/.instructions-shown` | root | 700 / 644 / 644 / 600 | LiveKit and RTC proxy configs (API key ID only, never secret). |
| `coturn/`, `coturn/turnserver.conf`, `coturn/run.sh` | run | 700 / 600 / 600 | TURN relay config and wrapper script (secret injected into tmpfs at start). |
| `hookshot/`, `hookshot/config.yml`, `hookshot/.instructions-shown` | run | 700 / 600 / 600 | Hookshot config (when native GitHub/GitLab/Jira is enabled, config moves to `SECRETS_DIR/hookshot_config.yml`). |
| `draupnir/`, `draupnir/storage/`, `draupnir/management_room` | root / run / root | 700 / 700 / 600 | Draupnir moderation bot state and auto-created management room record. |
| `ntfy/`, `ntfy/server.yml`, `ntfy/data/` | root / root / run | 700 / 644 / 700 | ntfy UnifiedPush server config and attachment/message cache. |
| `maubot/`, `maubot/plugins/`, `maubot/dbs/`, `maubot/trash/`, `maubot.instructions-shown` | run (dirs) / root (marker) | 700 / 600 | Maubot plugin directory, SQLite plugin DBs, trash, and first-run marker. |
| `baibot/`, `fetchery-bot/` | run | 700 | Baibot crypto/state directory and Fetchery bot SQLite/state directory. |
| `musicbot/`, `musicbot/data/`, `musicbot/logs/` | root / run / run | 700 | Matrix Music Bot persistent data and logs (audio cache is in `scratch/musicbot/`). |
| `mas/`, `mas/config.yaml`, `mas/migration.fingerprint`, `mas/.instructions-shown` | root | 700 / 644 / 600 / 600 | MAS config (`644` for `RUN_UID`), migration fingerprint, and setup marker. |
| `edge/`, `edge/edge.conf`, `edge/start.sh`, `edge/nginx-checked` | root | 700 / 644 / 644 / 600 | Front proxy config, startup wrapper, and `nginx -t` digest cache. |
| `ca/`, `ca/*` | root | 700 / 644 | Combined CA bundles (`synapse.pem`, `mas.pem`, `database.pem`, `redis.pem`). Certificates only. |
| `synapse-filter/`, `synapse-filter/*` | root | 700 / 644 | Python log filter scrubbing `SMTP_PASSWORD` from Synapse logs ([email.md](email.md#the-logs)). |
| `workers/`, `workers/*` | root | 700 / 644 | Per-worker Synapse YAML configs ([workers.md](workers.md)). No secrets. |
| `topologies/`, `topologies/*.json` | root | 700 / 600 | Saved named custom Synapse topologies (`custom:<name>`). |
| `scratch/`, `scratch/*` | root / run | 700 | Per-service `/tmp` scratch directories (Synapse, workers, bridges, `musicbot` audio cache). Cleared safely before start; never backed up. |
| `bridges/`, `bridges/<name>/`, `bridges/*.custom.checked` | root / run / root | 700 / 700 / 600 | Per-bridge data/log folders (at `/bridge`, including `imessage` SQLite DB) and custom-merge markers. |
| `auth.state`, `double-puppet.excluded`, `auth-emergency`, `oidc.issuer`, `email.checked` | root | 600 | Auth mode, double-puppet exclusions, emergency flag, OIDC issuer, and SMTP verification digest. |
| `backup-keys.state`, `backup.last`, `backup.state`, `backup.stopped` | root | 600 | Backup encryption state, last backup record, verify/drill record, and crash-recovery marker. |
| `secrets.age` | root | 600 | Encrypted secrets store in place of `secrets/` when [encrypted on disk](#secrets-kept-encrypted-on-disk). |
| `.backup-*`, `.backup-*/db`, `.backup-*/bridge-copies`, `.backup-*/svc-copies` | root | 700 | Private temporary backup staging directories (removed on completion). |

Outside `DATA_DIR`:

| Path | Mode | Purpose |
|---|---|---|
| `BACKUP_DIR` | 700 (when created) | Backup archives (`600` for `.tar.gz`, `.tar.gz.age`, `.sha256`). Existing folders are left as-is with a warning if writable by others. |
| `.tools/` in checkout | 755 | Checksum-verified `age` binary downloaded on first use. |
| `DATA_DIR.before-restore-<time>`, `SECRETS_DIR.before-restore-<time>` | 700 | Previous installation set aside by `restore --force`. |
| `/run/eigenmatrix/<COMPOSE_PROJECT>-<id>/` | 700 (root) | In-memory tmpfs mount holding unlocked secrets plus `.recipients` and `.store-state` (`600`). |
| Private keys saved via `--save` | 600 | Backup or secrets store keys (refused inside `DATA_DIR`, `BACKUP_DIR`, or `SECRETS_DIR`). |

No file is created in `/tmp`.

## Secrets

All keys, passwords, and tokens live in `SECRETS_DIR` (`DATA_DIR/secrets` by
default, or an external directory configured via `SECRETS_DIR`). Containers
receive only the specific files they need as read-only Docker secrets under
`/run/secrets/<name>` (mode `600`, owned by `RUN_UID`). Only bridges mount
their own writable subfolder `SECRETS_DIR/bridges/<name>/` at `/data` because
bridge startup scripts rewrite `config.yaml` in place. No secret appears in
`DATA_DIR` configs, `compose.yaml`, container environment variables, or
`docker inspect`; container restart labels hash secrets with `digest_key`.

| File in `SECRETS_DIR` | Owner | Purpose and reader |
|---|---|---|
| `postgres_password` | run | Initial bundled PostgreSQL superuser password (cleared from the role after init; [database.md](database.md#one-role-per-part)). |
| `synapse_db_password`, `synapse.pgpass` | root / run | Synapse PostgreSQL password (`eigenmatrix` writes libpq `synapse.pgpass` for Synapse). |
| `db_passwords_applied`, `db_names` | root | Applied password digests and owned external DB role/database inventory (`eigenmatrix` only). |
| `registration_shared_secret`, `macaroon_secret_key`, `form_secret`, `signing.key`, `old_signing_keys` | run (first 4) / root (`old_signing_keys`) | Synapse core secrets and federation signing identity. |
| `turn_shared_secret`, `coturn_shared_secret` | run / root | TURN HMAC secret (Synapse and coturn wrapper `run.sh`). |
| `livekit_keys.yaml`, `livekit_api_key`, `livekit_api_secret` | run / root / root | LiveKit and `lk-jwt` keypair. |
| `hookshot_passkey.pem`, `hookshot_config.yml`, `hookshot_github.pem` | run | Hookshot encryption key, native-integration config (when GitHub/GitLab/Jira is enabled), and staged GitHub App PEM. |
| `webhooks_github_webhook_secret`, `webhooks_github_oauth_secret`, `webhooks_gitlab_webhook_secret`, `webhooks_jira_webhook_secret`, `webhooks_jira_oauth_secret` | root | Native Hookshot webhook/OAuth secrets (`eigenmatrix` renders them into `hookshot_config.yml`). |
| `appservices/*.yaml` | run | Appservice registrations for Synapse, `lk-jwt`, Hookshot, bridges, `eigenmatrix` (`AUTH=synapse`), and double puppeting. A registration token can act as any user in its namespace; guard `doublepuppet.yaml` ([bridges/README.md](bridges/README.md#double-puppeting)), `matrix-rtc.yaml` ([calls.md](calls.md#what-the-authorisation-service-may-do)), and `eigenmatrix.yaml` ([users.md](users.md#the-internal-account)) as high-privilege credentials. |
| `calls_as_token`, `calls_hs_token`, `webhooks_as_token`, `webhooks_hs_token`, `eigenmatrix_as_token`, `eigenmatrix_hs_token`, `double_puppet_as_token`, `double_puppet_hs_token`, `eigenmatrix_admin_token`, `digest_key` | root | Generated tokens and digest key read by `eigenmatrix` only. |
| `mas_encryption_secret`, `mas_signing_key.pem`, `mas_shared_secret`, `mas_db_password`, `mas_admin_client_secret` | run | MAS encryption key (never change), JWT signing key, Synapse shared secret, DB password, and eigenmatrix MAS admin client secret. |
| `oidc_client_secret` | run | External OIDC client secret (Synapse or MAS). |
| `smtp_password`, `synapse_email.yaml` | run | SMTP password (MAS) and isolated Synapse `email:` overlay config (`--config-path`). |
| `valkey_password`, `synapse_worker_secret`, `valkey.conf` | run | Managed Valkey password, Synapse worker HTTP replication secret, and rendered `/etc/valkey/valkey.conf`. |
| `redis_password`, `redis_tls_client_key` | run | External Redis auth password and optional mTLS client private key (Synapse, workers, `redis check`). |
| `draupnir_access_token`, `draupnir_config.yaml` | run | Draupnir admin bot access token and rendered config (`/run/secrets/draupnir_*`). |
| `sygnal_vapid.pem`, `sygnal_config.yaml`, `sygnal/` (`700`), `sygnal/*` | run (`sygnal/` dir: root) | Sygnal push gateway VAPID key, rendered config, and staged custom push key files. |
| `maubot_db_password`, `maubot_admin_password`, `maubot_admin_hash`, `maubot_shared_secret`, `maubot_unshared_secret`, `maubot_forgejo.yaml`, `forgejo_oauth_client_secret` | root | Maubot DB password, admin password/bcrypt hash, crypto/server secrets, and Forgejo OAuth template/secret (`eigenmatrix` renders them into `maubot_config.yaml`). |
| `maubot_config.yaml` | run | Rendered Maubot config mounted at `/run/secrets/maubot_config`. |
| `ai_bot_api_key`, `baibot_bot_password`, `baibot_session_key`, `baibot_config_key`, `baibot_recovery_passphrase` | root | Baibot provider API key, bot password, session/config encryption keys, and E2EE recovery passphrase (`eigenmatrix` renders them into `baibot_config.yaml`). |
| `baibot_config.yaml` | run | Rendered Baibot config mounted at `/run/secrets/baibot_config`. |
| `fetchery_bot_access_token`, `fetchery_bot_secret_key`, `fetchery_bot_webhook_secret`, `fetchery_guest_token` | run | Fetchery bot Matrix token, SQLite credential encryption key, webhook HMAC secret, and optional guest API token. |
| `music_bot_access_token`, `musicbot_config.toml` | root / run | Matrix Music Bot access token and rendered TOML config (`/run/secrets/musicbot_config`). |
| `bridge_telegram_api_hash`, `bridge_email_relay_password` | root | Telegram API hash and Postmoogle outbound SMTP relay password (`eigenmatrix` only). |
| `bridges/` (`700`), `bridges/<name>.db_password`, `bridges/steam.keys`, `bridges/email.bot_password`, `bridges/email.data_secret` | root | Bridge DB passwords, Steam keys, and Postmoogle credentials (`eigenmatrix` only). |
| `bridges/<name>/` (`700`), `bridges/email/.env` | run | Per-bridge writable `/data` directory (`config.yaml`, `registration.yaml`, mode `<= 600`) and Postmoogle `/data/.env` (`600`). |
| `settings/` (`700`), `settings/*` | root | File-or-store [secret settings](#secret-settings) moved out of `config.env`/`integrations.env`. |
| `proxy_tls_ca.key`, `proxy_tls.key`, `proxy_tls_ca.crt` (`644`), `proxy_tls.crt` (`644`) | root / run / root / root | `PROXY_TLS` internal CA key, `edge` private key, and public certificates. |
| `.mas-scratch/` (`700`), `last-good/`..`last-good.2/` (`700`) | root | Temporary `syn2mas` staging directory and up to three `last-good` rollback snapshots ([updating.md](updating.md#last-known-working-states-last-good)). |

`eigenmatrix` never exports settings or `LOCAL_*` variables into child process
environments (only proxy and Docker variables pass through); ephemeral helper
containers receive secrets over stdin rather than argv or environment variables.

### The containers eigenmatrix starts

Short-lived helper containers (`docker run --rm`, used for bridge config
building, YAML merges, `nginx -t`, external `psql`/`pg_dump`/`pg_restore`,
`syn2mas`, `email test`, `redis check`, and CA extraction) run with
`--read-only`, `--security-opt no-new-privileges`, `--cap-drop ALL` (except
narrowly scoped `ONEOFF_CAPS`: `bridge-files` = `CHOWN`, `DAC_OVERRIDE`,
`FOWNER`; `read-as-root` = `DAC_READ_SEARCH`), tmpfs at `/tmp`, and tmpfs over
any image-declared `VOLUME` not explicitly bind-mounted so no anonymous Docker
volume is ever created on disk. `doctor` fails (`secrets-volumes`) if any stack
container has an anonymous volume.

### Secret settings

Eigenmatrix defines **37** secret-kind settings (19 non-database settings and
18 external database role passwords):

| Category | Settings | Where stored |
|---|---|---|
| **File or store (3)** | `DB_ADMIN_PASSWORD`, `TURN_SHARED_SECRET`, `BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD` | May be set in `config.env`/`integrations.env` or kept in `SECRETS_DIR/settings/` via `secrets set` / `secrets move` (recommended when secrets are encrypted). |
| **Store-only: auth, email, Redis, bridges, webhooks, bots (16)** | `OIDC_CLIENT_SECRET`, `SMTP_PASSWORD` (`email password`), `BRIDGE_TELEGRAM_API_HASH`, `BRIDGE_EMAIL_RELAY_PASSWORD`, `WEBHOOKS_GITHUB_WEBHOOK_SECRET`, `WEBHOOKS_GITHUB_OAUTH_SECRET`, `WEBHOOKS_GITLAB_WEBHOOK_SECRET`, `WEBHOOKS_JIRA_WEBHOOK_SECRET`, `WEBHOOKS_JIRA_OAUTH_SECRET`, `FORGEJO_OAUTH_CLIENT_SECRET`, `AI_BOT_API_KEY`, `FETCHERY_BOT_ACCESS_TOKEN`, `FETCHERY_GUEST_TOKEN`, `MUSIC_BOT_ACCESS_TOKEN`, `REDIS_PASSWORD`, `REDIS_TLS_CLIENT_KEY` | Always stored in `SECRETS_DIR` via `./eigenmatrix secrets set <NAME>` (refused if placed in `config.env` or `integrations.env`). |
| **Store-only: external DB role passwords (18)** | `SYNAPSE_DB_PASSWORD`, `MAS_DB_PASSWORD`, `MAUBOT_DB_PASSWORD`, and `BRIDGE_<NAME>_DB_PASSWORD` for all 15 bridges (`WHATSAPP`, `SIGNAL`, `TELEGRAM`, `DISCORD`, `SLACK`, `GMESSAGES`, `META`, `TWITTER`, `BLUESKY`, `LINKEDIN`, `IMESSAGE`, `GVOICE`, `IRC`, `STEAM`, `EMAIL`) | Generated automatically in `SECRETS_DIR`, or overridden with `./eigenmatrix secrets set <NAME>` for external PostgreSQL without `DB_ADMIN_USER` ([database.md](database.md#without-an-administrator)). |

    ./eigenmatrix secrets set <NAME>       # prompts without echo, or reads stdin
    ./eigenmatrix secrets move             # moves file-or-store secrets into SECRETS_DIR
    ./eigenmatrix secrets unset <NAME>     # removes from SECRETS_DIR (refused if still required)
    ./eigenmatrix secrets                  # shows where each secret lives (never its value)

- `secrets set <NAME>` stores the secret, removes any matching line from
  `config.env`/`integrations.env` (preserving comments and permissions;
  symlinks are followed to update the target file), verifies database passwords
  against PostgreSQL before saving, and restarts only the affected service(s).
- A secret set in **both** a settings file and `SECRETS_DIR` causes commands to
  refuse until resolved with `secrets set` or `secrets unset`.
- `secrets set`, `secrets move`, and `doctor` warn about leftover secret values
  in commented lines or `*.from-backup` files so you can remove them.

### What still holds a secret, and why

Outside `SECRETS_DIR`:

- **`calls/livekit.yaml`** holds the public API key ID (not the secret).
- **`config.env` / `integrations.env`** hold any of the 3 file-or-store secrets
  you left there (keep mode `600`).
- **PostgreSQL databases** (`DATA_DIR/postgres` or external) hold access tokens,
  password hashes, and bridge remote-network sessions (and `bridges/imessage/`
  holds iMessage's SQLite DB). Protect these with full-disk encryption.
- **Plain backups** hold `SECRETS_DIR` and database dumps; enable backup
  encryption ([backups.md](backups.md#encrypted-backups)).
- **Database server logs** never receive plaintext passwords from `eigenmatrix`
  (SCRAM-SHA-256 verifiers only; [database.md](database.md#passwords-and-the-servers-log)).
- **Root and Docker group members** on the live host can always inspect running
  containers and memory; `SECRETS_DIR` protects against non-root users, share
  copies, `docker inspect`, logs, and process listings.

## Secrets kept encrypted on disk

Disabled by default. When enabled, `SECRETS_DIR` is replaced on disk by a
single `age`-encrypted file (`DATA_DIR/secrets.age` or `SECRETS_DIR.age`).
While the server runs, secrets are decrypted into a root-owned mode `700` tmpfs
mounted at `/run/eigenmatrix/<COMPOSE_PROJECT>-<id>` (with `noswap` on Linux
6.4+, flagged by `doctor` if unavailable). `<id>` is stored in
`DATA_DIR/store-id` so no two servers ever share a tmpfs mount.

### Turning it on

    ./eigenmatrix secrets enable --save /root/matrix-secrets.key         # standard Linux
    ./eigenmatrix secrets enable --save /boot/config/matrix-secrets.key  # Unraid flash

Copies secrets to tmpfs, seals `secrets.age`, verifies decryption matches
byte-for-byte, writes `SECRETS_IDENTITY` into `config.env`, recreates
secret-reading containers from tmpfs, and deletes the plaintext folder. Print
or store an off-host copy of the key (and remember deleting files does not
wipe prior SSD blocks or plain backups—rotate renewable credentials and encrypt
or delete old plain archives). Running `secrets enable` before the first `up`
generates secrets directly in tmpfs without touching disk.

### Where the key lives

| Source | Setting | Unattended boot | Protects against |
|---|---|---|---|
| Key file (`--save FILE` or `--identity FILE`, outside `DATA_DIR`/`BACKUP_DIR`) | `SECRETS_IDENTITY` | Yes | Copies of `DATA_DIR`, shares, array disks, or backups. Not a stolen host with the key attached (unless on a removable USB stick). |
| Passphrase-protected key file (`--save FILE --passphrase`) | `SECRETS_IDENTITY` | No (prompts on unlock/`up`) | Also protects against full-machine theft while powered off. |
| Key command (`--command 'CMD'`, e.g. password manager CLI) | `SECRETS_IDENTITY_COMMAND` | Only if the CLI needs no prompt | Keeps the key in your password manager rather than on local disk. |

Key commands run via `bash -c` with a `SECRETS_IDENTITY_TIMEOUT` (default `60`
seconds) and clean process-group cleanup, without `config.env`/`integrations.env`
secrets in their environment. Without any configured source, `eigenmatrix`
prompts at the terminal or accepts `secrets unlock --identity FILE|-`.

### After a reboot

After a reboot `/run` is empty. Because `compose.yaml` mounts secrets and
bind paths with `create_host_path: false`, Docker refuses to start containers
whose secret files are missing instead of creating empty directories. Unlock
and start with:

    ./eigenmatrix secrets unlock
    ./eigenmatrix up

Until unlocked, `status` reports `LOCKED`, `doctor` fails, and secret-requiring
commands refuse (`down`, `logs`, `versions`, and `bridge list` still work).

#### Starting at boot, or saying that it waits

Install `contrib/systemd/eigenmatrix-secrets.service` (systemd) or
`contrib/unraid/start-at-boot.sh` (Unraid; [unraid.md](unraid.md#encrypted-secrets))
to run `./eigenmatrix boot`:

- **Unattended key available:** unlocks secrets, runs `up`, verifies readiness,
  exits `0`.
- **Human input required:** starts nothing, prints `locked (<reason>): ...`
  (reasons: `passphrase`, `no-key`, `key-missing`, `command-failed`,
  `command-timeout`, `command-no-key`, `refused`), runs optional
  `SECRETS_LOCKED_COMMAND` once per boot (deduplicated via
  `/run/eigenmatrix/<COMPOSE_PROJECT>-<id>.locked`, passing
  `EIGENMATRIX_LOCKED_REASON`, `EIGENMATRIX_LOCKED_MESSAGE`,
  `EIGENMATRIX_START_COMMAND`, `EIGENMATRIX_SERVER_NAME`, `EIGENMATRIX_PROJECT`
  in a clean environment), and exits **`75`**.
- **Started, homeserver still booting:** exits **`76`**.
- **Another service not ready:** exits **`3`**.
- **Any other error (including unmounted `DATA_DIR`):** exits **`1`**.

Use `./eigenmatrix secrets unlock --no-prompt` in scripts to unlock without
starting containers (exits `0`, `75`, or `1`).

### What it protects, and what not

| Exposure | Plain `secrets/` | Encrypted `secrets.age` |
|---|---|---|
| Copy of `DATA_DIR`, share, or disk | All secrets exposed | Secrets protected; databases/media still need disk encryption |
| Backup archive | Exposed unless encrypted | Always encrypted |
| Stolen powered-off machine | All secrets exposed | Protected when key requires passphrase, prompt, or detached USB |
| Live root or Docker access | All secrets readable | All secrets readable in tmpfs and running containers |

For network transit between your reverse proxy and the stack, see
[reverse-proxy.md](reverse-proxy.md#what-each-protects-and-against-whom).

### Writing back, and crashes

Every secret modification by `eigenmatrix` seals `secrets.age` atomically
(write temp, fsync, rename) before any service uses the new value. Because
mautrix bridges rewrite `config.yaml` on startup, `up`/`update`/`rollback`/`restore`
wait for bridges to settle and then seal `secrets.age`. If Docker restarts a
bridge independently and it changes a file in tmpfs, `status` reports
`not saved`, `doctor` fails `store-saved`, and `./eigenmatrix secrets save` (or
the next mutating command) seals it.

### Keys

    ./eigenmatrix secrets
    ./eigenmatrix secrets rotate --save FILE [--passphrase] | --identity FILE | --command 'CMD'
    ./eigenmatrix secrets add-key age1...
    ./eigenmatrix secrets lock

`rotate` re-encrypts the store to a new key (works while unlocked even if the
old key was lost; keep the old key for older backups). `add-key` adds an
offline recovery public key. Keep `BACKUP_IDENTITY` separate from
`SECRETS_IDENTITY` (`doctor` warns if they are identical).

### Rotating secrets

Rotate generated credentials in place with fail-closed proof probes:

    ./eigenmatrix secrets renew --list
    ./eigenmatrix secrets renew <NAME>...

`secrets renew` captures old values in memory only, regenerates the named
secrets, seals `secrets.age` if encrypted, runs `up` to apply changes and
update PostgreSQL SCRAM-SHA-256 verifiers, and runs a fail-closed proof probe
for every renewed secret (exiting non-zero if any old credential is not
explicitly rejected).

#### Renewable secrets and proof probes

| Secret | Services affected | Proof probe |
|---|---|---|
| `registration_shared_secret` | `synapse` | Old HMAC rejected (`400`/`403`) on `/_synapse/admin/v1/register` (under `AUTH=mas`: container recreation verified) |
| `form_secret`, `macaroon_secret_key` | `synapse` | Container recreation and old value absent (`macaroon_secret_key` invalidates pending login tokens; access tokens stay valid) |
| `digest_key` | services with secrets | Digests recalculated, `synapse` recreated, old value absent |
| `eigenmatrix_admin_token`, `eigenmatrix_as_token` | `synapse` (and `mas` for admin token) | Old token returns `401` (`M_UNKNOWN_TOKEN`) on `/whoami`; new admin token returns `200` |
| `eigenmatrix_hs_token` | `synapse` (`AUTH=synapse`) | `synapse` recreated and old value absent from `appservices/eigenmatrix.yaml` |
| `coturn_shared_secret` (`coturn_secret`) | `coturn`, `synapse` | TCP TURN Allocate rejects old HMAC (`401`), accepts new credential, `synapse` recreated |
| `livekit_api_key`, `livekit_api_secret` | `livekit`, `lk-jwt` | `RoomService/ListRooms` rejects old HS256 JWT (`401`), accepts new (`200`), `lk-jwt` recreated |
| `calls_as_token`, `calls_hs_token` | `synapse`, `lk-jwt` | Old `as_token` returns `401` on `/whoami`; containers recreated and old `hs_token` absent |
| `webhooks_as_token`, `webhooks_hs_token` | `synapse`, `hookshot` | Old `as_token` returns `401` on `/whoami`; containers recreated and old `hs_token` absent |
| `mas_shared_secret` | `mas`, `synapse` | MAS `/oauth2/introspect` rejects old secret (`401`), accepts new (`200`), both recreated |
| `mas_admin_client_secret` | `mas` | MAS `/oauth2/token` rejects old secret (`401`), accepts new (`200`) |
| `valkey_password` | `valkey`, `synapse`, workers | `valkey` (and Synapse/workers if active) recreated; old password fails Valkey `PING`, new returns `PONG` |
| `synapse_worker_secret` | `synapse`, all enabled workers | `synapse` and all workers recreated; old value absent from `synapse_worker_secret` |
| `fetchery_bot_webhook_secret` | `fetchery-bot` | `fetchery-bot` recreated and old value absent (update the webhook secret configured in Fetchery) |
| `synapse_db_password`, `mas_db_password`, `maubot_db_password`, `bridge-<name>-db-password` | `synapse`, `mas`, `maubot`, or `bridge-<name>` | `psql` with old password asserts `password authentication failed`; new password passes `SELECT 1` |
| `bridge-<name>-tokens` | `synapse`, `bridge-<name>` | Old `as_token` returns `401` on `/whoami`; `id`/`sender_localpart` preserved; old tokens absent; appservice ping `200` |

Rotate double-puppeting tokens (`double_puppet_as_token`,
`double_puppet_hs_token`) with `./eigenmatrix bridge double-puppet rotate`
(pass `--sign-out` to end active user sessions;
[bridges/README.md](bridges/README.md#double-puppeting)).

Under `DATABASE=external`, the DB password probe expects English `lc_messages`.
Without `DB_ADMIN_USER`, `secrets renew` refuses DB passwords—change the role
password on PostgreSQL first, then run `./eigenmatrix secrets set` for
`SYNAPSE_DB_PASSWORD`, `MAS_DB_PASSWORD`, `MAUBOT_DB_PASSWORD`, or
`BRIDGE_<NAME>_DB_PASSWORD`.

#### Never renewed (always refused)

| Key | Why `secrets renew` always refuses |
|---|---|
| `signing.key` | Matrix federation identity; rotation requires `old_signing_keys` coordination |
| `mas_encryption_secret` | Encrypts MAS database records; replacing makes stored data unreadable |
| `mas_signing_key.pem` | MAS JWT signing identity; replacing invalidates all issued tokens |
| `hookshot_passkey.pem` | Encrypts stored Hookshot tokens; replacing breaks stored external tokens |
| `fetchery_bot_secret_key` | Encrypts user credentials stored in Fetchery bot's SQLite database; replacing makes stored credentials unreadable |
| `postgres_password` | Used only at initial bundled cluster creation (`postgres` role has `PASSWORD NULL` over local socket); renew per-service DB passwords instead |

External-system and manually issued secrets (`DB_ADMIN_PASSWORD`,
`TURN_SHARED_SECRET`, `OIDC_CLIENT_SECRET`, `SMTP_PASSWORD`, `REDIS_PASSWORD`,
`REDIS_TLS_CLIENT_KEY`, `AI_BOT_API_KEY`, `FORGEJO_OAUTH_CLIENT_SECRET`,
`FETCHERY_BOT_ACCESS_TOKEN`, `FETCHERY_GUEST_TOKEN`, `MUSIC_BOT_ACCESS_TOKEN`,
`WEBHOOKS_*_SECRET`, `BRIDGE_TELEGRAM_API_HASH`,
`BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD`, `BRIDGE_EMAIL_RELAY_PASSWORD`) are
rotated on their external system and updated here with
`./eigenmatrix secrets set <NAME>` (or `./eigenmatrix email password` for
`SMTP_PASSWORD`).

### Turning it off

`./eigenmatrix secrets off` writes secrets back to disk, verifies them against
tmpfs, removes `secrets.age`, restarts secret-reading containers from disk,
unmounts tmpfs, and clears `SECRETS_IDENTITY` / `SECRETS_IDENTITY_COMMAND` in
`config.env`.

### Limits

- Requires root to mount tmpfs.
- Container RAM can still be swapped unless host swap is disabled, zram, or
  encrypted ([Two layers](#two-layers-the-secrets-store-and-disk-encryption)).
- The tmpfs store is capped at 16 MiB. If a bridge fills its writable
  subfolder, mutating commands fail safely naming the offending bridge while
  read-only commands continue.

## One eigenmatrix at a time

Mutating commands hold an exclusive `flock` on `DATA_DIR/.eigenmatrix.lock`;
a second mutating command waits (`waiting for another eigenmatrix to finish...`;
Ctrl-C cancels cleanly). If settings (`config.env`, `integrations.env`,
`custom/`), encrypted-secrets state, or inferred `RUN_UID` changed while
waiting, the command automatically re-execs under the same lock (up to 3
retries).

Read-only commands take a non-blocking shared lock, never wait, and write
nothing: `status`, `doctor`, `diagnose`, `versions`, `logs` (releases before
following), `preflight`, `upgrade-check`, `stats`, `troubleshoot`, `config`
(including `plan`/`state`/`check`/`show`/`explain`), `up --plan`,
`update --plan`, `bridge` (except `double-puppet`), `client list`,
`client configure` (inspect), `db` (except `adopt`), `email` (`show`/`status`),
`secrets` (`show`/`status`, `renew --list`), `auth` (`show`/`status`), `media`
(`show`/`list`), `room` (`list`/`show`), `report` (`list`/`show`),
`federation` (`list`/`show`), `topology` (`list`/`details`/`recommend`/`status`,
`set --dry-run`), `redis` (`status`/`check`), `user devices`,
`user offboard --dry-run`, and `tui` (except `--build`).

## Two layers: the secrets store and disk encryption

`secrets enable` protects `SECRETS_DIR` only. Databases, media, and bridge
sessions live in plaintext under `DATA_DIR` and require OS full-disk encryption
(LUKS, ZFS encryption, or Unraid encrypted array/pools;
[unraid.md](unraid.md#encrypted-array-and-pools)):

| Data | Location | Protected at rest by |
|---|---|---|
| Signing key, passwords, tokens | `SECRETS_DIR` | Secrets store (`secrets enable`) and/or disk encryption |
| Databases (tokens, unencrypted rooms, bridge sessions) | `DATA_DIR/postgres`, `DATA_DIR/bridges/imessage` | Disk encryption |
| Media (uploads, avatars, thumbnails) | `DATA_DIR/synapse/media_store` or `MEDIA_DIR` | Disk encryption |
| Backups | `BACKUP_DIR` and off-host copies | Backup encryption (`backup-key create`) |
| Swap | Host swap partition/file | Encrypted swap, zram, or no swap |

End-to-end encrypted room messages remain encrypted on the server regardless.
After reboot, unlock layers in order: OS disks -> Docker -> `eigenmatrix boot`
/ `secrets unlock`.

### What `doctor` checks

The `Disk encryption` section checks `DATA_DIR`, `MEDIA_DIR`, `SECRETS_DIR`,
`BACKUP_DIR`, and `/proc/swaps`:

- **`ok` / `hint` / `note`:** reports whether every underlying device passes
  through `dm-crypt` (excluding null cipher when run as root), ZFS native
  encryption, eCryptfs/gocryptfs/fscrypt, or Unraid encrypted array/pool disks
  (hinting—never failing—when unencrypted, and noting when storage is remote
  NFS/SMB, FUSE, or times out after 5 seconds).
- **`FAIL` (`survives-reboot`):** fails if `DATA_DIR`, `MEDIA_DIR`,
  `BACKUP_DIR`, or plaintext `SECRETS_DIR` (or any mount inside them) resides
  on ephemeral in-memory storage (tmpfs, ramfs, Unraid RAM root).
- **`hint` (`disk-same`):** warns when `BACKUP_DIR` shares a disk or pool with
  `DATA_DIR` ([backups.md](backups.md#a-copy-on-another-machine)).

## Loosened permissions: the first command tightens them

Every mutating command validates existing paths against `PERMISSIONS` before
acting, tightening drifted modes in place without restarting containers and
refusing any root-owned file that belongs to another user. Service-owned
folders (`synapse/`, `postgres/`, `valkey/`, `coturn/`, `hookshot/`,
`draupnir/storage/`, `ntfy/data/`, `maubot/`, `baibot/`, `fetchery-bot/`,
`musicbot/data/`, `musicbot/logs/`, `bridges/<name>/`, and
`SECRETS_DIR/bridges/<name>/`) are chowned to `RUN_UID:RUN_GID` only when the
folder itself has a different owner (never following symlinks). Read-only
commands never modify modes and report issues in `doctor`.

## What each container may do

Every container in `compose.yaml` runs with `security_opt: no-new-privileges:true`,
`cap_drop: ALL` (except the entries below), `read_only: true` with explicit
size-bounded tmpfs mounts, `pids_limit` (`512` for `postgres`, `synapse`,
`synapse-worker`, `tuwunel`, `continuwuity`, `livekit`, and `traefik`; `256`
for all other containers), and bounded Docker `json-file` logs
([The services' logs](#the-services-logs)). This table mirrors `SERVICE_BOUNDS`
in `eigenmatrix` (see
[troubleshooting.md](troubleshooting.md#read-only-file-system-or-operation-not-permitted)
if a custom image fails with read-only or permission errors).

| Service | Runs as | Capabilities it keeps, and why | In memory (tmpfs), and why | Not tightened, and why |
|---|---|---|---|---|
| `postgres` | `RUN_UID` | none | `/var/run/postgresql` (1M): its socket; `/tmp` (16M): its start script writes a user entry there for a user its image does not know (`nss_wrapper`); and the folder its image declares from PostgreSQL 18 on, `/var/lib/postgresql`: a small folder in memory that holds nothing, mounted with its data folder (`DATA_DIR/postgres`) | |
| `synapse` | `RUN_UID` | none | none: its `/tmp` (an upload until Synapse has all of it) is a folder on disk, `scratch/synapse/`, mounted like its own folder: an upload can be as large as `MAX_UPLOAD_SIZE`, too much to keep in memory | |
| `tuwunel`, `continuwuity` | `RUN_UID` | none | none: embedded RocksDB lives in `DATA_DIR/homeserver/db` and its `/tmp` is `scratch/<service>/` on disk | |
| `synapse-worker` | `RUN_UID` | none | none: every Synapse worker role (`synapse-worker-*`, `synapse-client-*`, `synapse-federation-reader-*`, `synapse-federation-sender` / `synapse-federation-sender-*`, `synapse-event-persister-*`, `synapse-media-worker`, `synapse-appservice-worker`, `synapse-background-worker`) gets its own scratch folder on disk, `scratch/<service>/`, mounted at `/tmp` | |
| `valkey` | `RUN_UID` | none | `/data` (1M): its image declares it a volume (a tmpfs, so Docker makes no volume on disk; replaced by a bind mount of `DATA_DIR/valkey` when `VALKEY_PERSISTENCE` is `rdb` or `aof`); `/tmp` (64M): Valkey working directory (`dir /tmp` when persistence is `none`) | |
| `element` | its image's user (`nginx`) | none | `/tmp` (16M): the copy of `config.json` its start script makes, nginx's pid file and buffers; `/etc/nginx/conf.d` (1M): its start script writes nginx's config there from a template | runs as its image's own user, not `RUN_UID`: that user is not root |
| `hydrogen` | `RUN_UID` | none | `/tmp` (16M): the copy of `config.json` its start script writes, nginx's pid file and temp buffers | |
| `cinny`, `schildichat`, `commet`, `wizardchat`, `wellknown`, `rtc-proxy` | `RUN_UID` | none | `/var/cache/nginx` (16M): nginx's buffers; `/run` (1M): its pid file | |
| `sable` | `RUN_UID` | none | `/config` (1M): Caddy's autosaved runtime config; `/data` (1M): Caddy's runtime state directory | |
| `fluffychat` | `RUN_UID` | none | none: `static-web-server` serves read-only files and writes nothing outside memory | |
| `edge` | `RUN_UID` | none | `/var/cache/nginx` (64M) and `/run` (1M), as above; `/tmp` (1M): the address it trusts, which its start script writes | |
| `traefik` | `RUN_UID` | none | `/tmp` (16M): Traefik runtime temporary files; static/dynamic config is mounted read-only from `DATA_DIR/proxy/traefik/` with zero `/var/run/docker.sock` mount, and ACME certificates live in `DATA_DIR/proxy/traefik/acme/acme.json` (`0600`, `RUN_UID`) so renewals persist across reboots even under encrypted `secrets.age`. Attached only to `traefik_public` and internal `traefik_edge` (never `default`). Listens on unprivileged ports `:8080`/`:8443` internally while Docker maps `PROXY_HTTP_PORT` and `PROXY_HTTPS_PORT` | |
| `coturn` | `RUN_UID` | `NET_BIND_SERVICE`, in its bounding set only: its image gives the relay's program that capability as a file capability, and the kernel refuses to run such a program ("Operation not permitted") without it. No new privileges keeps the program from getting it: it runs with none, and its ports are 1024 or above (`COTURN_PORT` and `COTURN_RELAY_PORTS` must be) | `/var/tmp` (4M): the copy of its config with the secret that its wrapper writes, its database and pid file (`turnserver.conf` puts them there), the address lookup; `/var/lib/coturn` (1M): its image declares it a volume (a tmpfs, so Docker makes no volume on disk), unused | the capability above. The same with `COTURN_NETWORK=host` |
| `livekit`, `lk-jwt`, `hookshot`, `mas`, `bridge-irc`, `bridge-email`, `draupnir`, `sygnal`, `ntfy`, `maubot`, `baibot` | `RUN_UID` | none | none: they write nothing outside their mounts | |
| `fetchery-bot` | `RUN_UID` | none | `/tmp` (64M): SQLite temporary files | |
| `music-bot` | `RUN_UID` | none | `/tmp` (64M): Python runtime temporary files and cache; downloaded audio cache is stored on disk at `scratch/musicbot/` mounted at `/tmp/musicbot_audio` | |
| `bridge-steam` | `RUN_UID` | none | `/app/logs` (1M): its image declares it a volume (a tmpfs, so Docker makes no volume on disk); its `/tmp` is `scratch/bridge-steam/` | |
| `bridge-<name>` | `RUN_UID` | none | none: its `/tmp` (media conversion scratch) is a folder on disk, `scratch/bridge-<name>/`, as Synapse's. `eigenmatrix` prepares and owns `/data` and `/bridge` as `RUN_UID:RUN_GID` before startup and invokes the mautrix binary directly as `RUN_UID:RUN_GID` (bypassing root `/docker-run.sh` and `su-exec`) | |

Every service runs as a non-root user from PID 1 — `RUN_UID:RUN_GID` for every
container except **`element`** (which runs as its image's built-in non-root
`nginx` user). All host-networked ports (`COTURN_PORT`, `COTURN_RELAY_PORTS`)
and unprivileged bridge ports (`BRIDGE_IRC_PORT`, `BRIDGE_EMAIL_SMTP_PORT`)
must be `>= 1024`.

### The services' logs

Every service uses Docker's `json-file` driver bounded by `LOG_MAX_SIZE`
(default `10M`) and `LOG_MAX_FILES` (default `5`), overriding daemon defaults
for this stack. Changing either recreates containers on the next `up`.

## What a service puts in its own folder

Services control the contents of their own writable folders (`synapse/`,
`MEDIA_DIR`, `bridges/<name>/`, `SECRETS_DIR/bridges/<name>/`, etc.) and a
compromised service could plant symlinks, hard links, or FIFOs there.
`eigenmatrix` never reads, writes, deletes, or chowns inside any
service-writable folder as root:

- **Helper (`svc_io` / `media_run`):** navigates from a root-owned parent,
  verifies `/proc/self/cwd`, drops privileges to `RUN_UID:RUN_GID` via
  `setpriv`, opens target files with `O_NOFOLLOW`, validates the open
  descriptor via `/proc/self/fd` (regular file, owned by `RUN_UID`, link count
  1), and performs writes via exclusive temp files + atomic rename.
- **No name-based walks while running:** copies and unpacks that walk paths
  (`media move`, `restore`, `media adopt`) run only while Synapse and all
  workers are stopped; live operations (`media`, `media delete-old`, live
  media archiving) use symlink-safe directory recursion (`find`, `rm -r`,
  `tar`).
- **Fail-closed refusal:** any symlink, unexpected directory, foreign-owned
  file, or extra hard link where a managed file is expected stops mutating
  commands before any change and fails `doctor` (`perm-service-files`).

## The checkout and the settings files

Running `git clone` or `git pull` under a permissive umask (such as `0000` on
Unraid) leaves code and settings world-writable. Before reading settings,
`eigenmatrix` running as root checks the checkout, `.git`, `.tools/`,
`contrib/`, `custom/`, settings files, and `*.from-backup` copies:

- Refuses immediately if any tracked file, checkout directory, `.tools/`
  binary, `custom/` entry, or settings file is owned by another user (including
  root-squashed network shares).
- Automatically removes group/other write bits (and sets `config.env` /
  `integrations.env` to `600`) when root-owned, repeating up to 3 passes if a
  concurrent `git fetch` is writing, and reporting any tracked-file drift via
  safe git plumbing (hooks/filters disabled).
- Read-only commands (`./eigenmatrix` TUI, `status`, `doctor`) report exposure
  and refuse to run as root until tightened; run `chmod -R go-w .` in the
  checkout directory (or run a mutating command such as `./eigenmatrix up`) to
  clear group/other write bits first.

Prefer `(umask 022 && git pull)` so the world-writable window never opens.
Next to `config.env`, `.config.env.server` (`600`, no secrets) records the
server name, `DATA_DIR`, and public signing key ID to prevent starting against
an unmounted or foreign `DATA_DIR`
([troubleshooting.md](troubleshooting.md#the-servers-data-is-not-where-it-was)).

## What `doctor` reports

- **Permissions:** `FAIL` on refused service-folder entries or world-writable
  `DATA_DIR`/`compose.yaml`/`versions.lock`/checkout; `hint` on paths `up` will
  tighten, group-writable checkout, readable settings files, world-writable
  `BACKUP_DIR` or ancestor directories, and Unraid SMB/NFS share exports.
- **Secrets:** `FAIL` on loose `SECRETS_DIR` modes, secrets leaked into
  `DATA_DIR` or `docker inspect`, anonymous container volumes, locked store, or
  unsaved tmpfs changes (`store-saved`); `hint` on plaintext secrets, key
  placement/reuse, swappable tmpfs, unmoved secret settings, and leftover
  commented/backup secret lines; `note` on root/Docker access.
- **Disk encryption:** covered in [What `doctor` checks](#what-doctor-checks).

## Your own certificate authority

    EXTRA_CA_FILE=/etc/ssl/private-ca.pem

Makes Synapse (plus `email test` and `doctor`'s SMTP check) and MAS trust
additional internal CA certificates alongside each image's system bundle via
`DATA_DIR/ca/{synapse,mas}.pem` and `SSL_CERT_FILE`. Every command validates
that the file and its parent directory are root-owned and not writable by
others, contain only `CA:TRUE` PEM certificates, hold no private key, and are
unexpired (`doctor` warns 30 days before expiry). Add only CAs you control:
trusted CAs can sign certificates for any domain. For database-only or
Redis-only CAs, use `DB_SSL_CA` ([database.md](database.md#tls)) or
`REDIS_TLS_CA` ([workers.md](workers.md)).

## What the reverse proxy must not do

Because Synapse and MAS enforce per-IP rate limits using the client address
`edge` extracts from your reverse proxy
([reverse-proxy.md](reverse-proxy.md#the-clients-address)), your proxy must
never trust client-supplied `X-Forwarded-For`, `X-Real-IP`, or `Forwarded`
headers. `doctor` tests all three headers (`front-client-address`) and fails if
a spoofed address is accepted. Follow the header rules for your proxy in
[reverse-proxy.md](reverse-proxy.md#nginx-proxy-manager).

## On Unraid

- Unraid's `appdata` share is `777 nobody:users`. Keep untrusted containers off
  `appdata`, disable SMB/NFS export on `appdata` if unused (`doctor` reports
  export status), and never run **Tools -> New Permissions** on `appdata`
  (doing so reassigns checkout ownership to `nobody`, requiring
  `chown -R root:root`).
- See [unraid.md](unraid.md) for `RUN_UID=99` / `RUN_GID=100`, flash/USB key
  placement, encrypted array/pools, and Appdata Backup hook permissions.
