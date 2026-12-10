# Files and folders

Every file and folder the tool reads or makes, and what it is. Ownership and
file modes live in [security.md](security.md); backup inclusion lives in
[backups.md](backups.md#what-is-saved); precious vs generated roles live in
[concepts.md](concepts.md#what-is-precious-and-what-is-generated).

## In the checkout

| Path | What it is |
|---|---|
| `eigenmatrix` | The Bash CLI script. |
| `bin/` | Prebuilt static Linux TUI binaries (`eigenmatrix-tui-linux-amd64`, `eigenmatrix-tui-linux-arm64`) and `bin/SHA256SUMS` verified before launch ([tui.md](tui.md)). |
| `tui/` | Go source code for the interactive TUI and `./tui/build.sh` ([tui.md](tui.md#building-from-source)). |
| `components.lock` | Pinned tags and digests for every component under `UPDATE_CHANNEL=release` ([updating.md](updating.md)). |
| `topologies.json` | Schema-versioned registry defining all 8 Synapse worker roles and all 9 built-in scaling presets ([workers.md](workers.md)). |
| `release.json` | Machine-readable release metadata (`version`, `config_schema`, `state_schema`, `backup_format`, `min_upgrade_from`, supported PostgreSQL majors, pinned static artifacts). |
| `config.example.env`, `integrations.example.env` | Quickstart templates offering everyday settings for `config.env` and `integrations.env`. |
| `config.env` | Your core server settings (mode `600`, written by the TUI, `setup`, or copied from `config.example.env`). |
| `integrations.env` | Optional settings for bridges, webhooks, and ecosystem bots (mode `600`, copied from `integrations.example.env`). |
| `custom/` | Optional user overrides: `custom/synapse.yaml`, `custom/element.json`, `custom/<client>.json`, `custom/element-assets/`, `custom/bridges/<name>.yaml`, and `custom/sygnal.yaml` ([customizing.md](customizing.md)). |
| `config.env.from-backup`, `integrations.env.from-backup`, `custom.from-backup/` | Written by `restore` when your local settings or `custom/` differ from the archive's copy ([backups.md](backups.md#which-configenv-is-used)). |
| `.config.env.server` | Server identity stamp (mode `600`, no secret) recording `SERVER_NAME`, `DATA_DIR`, signing key ID/public key (`SIGNING_KEY`, plus `NEXT_SIGNING_KEY` during `--replace-lost signing-key`), and `CREATED`. Named after the real path of `EIGENMATRIX_CONFIG` (e.g. `.other.env.server`); refuses an unmounted/empty `DATA_DIR` or mismatched signing key ([troubleshooting.md](troubleshooting.md#the-servers-data-is-not-where-it-was)). |
| `.config.env.backup-enc-declined` | Temporary marker (mode `600`, no secret) written by `setup` when backup encryption is declined before `DATA_DIR` exists; moved into `DATA_DIR/backup-keys.state` on first `up`/`init`. |
| `.tools/` | Pinned `age` binary fetched on first use ([backups.md](backups.md#the-encryption-tool)), plus `.tools/eigenmatrix-tui-local` when compiled locally with `./eigenmatrix tui --build`. |
| `contrib/` | Unraid Appdata Backup hook and systemd/Unraid boot helpers for encrypted secrets. |
| `data/` | Default `DATA_DIR`. |
| `backups/` | Default `BACKUP_DIR`. |

`config.env`, `integrations.env`, `custom/`, the `.from-backup` copies, `data/`,
`backups/`, `.tools/`, the stamp, and anything ending in `.env`, `.key`, or
`.pem` are ignored by git.

## In DATA_DIR

Everything the server owns lives under `DATA_DIR` (default `./data`; on Unraid,
put it in your `appdata` share: [unraid.md](unraid.md#where-the-data-goes)).

| Path | What it is |
|---|---|
| `secrets/` | Secrets folder (`SECRETS_DIR` may place it elsewhere): one file per secret/key including `signing.key`, bridge registrations, `sygnal_config.yaml`/`sygnal_vapid.pem`/`sygnal/` (Sygnal push gateway), and `hookshot_config.yml` when native GitHub/GitLab/Jira is enabled ([security.md](security.md#secrets)), plus up to three `last-good*` rollback snapshots (`last-good/`, `last-good.1/`, `last-good.2/`; [updating.md](updating.md#last-known-working-states-last-good)). |
| `secrets.age` | Encrypted archive replacing `secrets/` after `eigenmatrix secrets enable`; decrypted into `/run/eigenmatrix/<COMPOSE_PROJECT>-<id>` while running. |
| `store-id` | Random host-local ID naming the in-memory `tmpfs` secrets folder (no secret; excluded from backups and preserved across restores). |
| `.eigenmatrix.lock` | Advisory `flock` lock file (mode `600`, no secret) held by mutating commands so concurrent runs serialize safely. |
| `versions.lock` | Exact pinned component images and digests currently in use. |
| `versions.lock.previous` | Component versions from before the last update (used by `rollback`). |
| `.eigenmatrix-version` | Atomic release stamp (mode `600`, no secret) recording Eigenmatrix version, schema levels, backup format, PostgreSQL major, Synapse version, and UTC timestamp. |
| `.eigenmatrix-topology` | Atomic topology stamp (mode `600`, no secret) recording the active preset/custom topology ID, worker role counts, Redis mode, and redacted Redis endpoint hash ([workers.md](workers.md)). |
| `topologies/` | Saved named custom topologies (`DATA_DIR/topologies/<name>.json`, mode `600`, no secrets) selected via `SYNAPSE_TOPOLOGY=custom:<name>`. Backed up and restored ([workers.md](workers.md#topology-cli-reference)). |
| `compose.yaml` | Generated Docker Compose file. |
| `backup-keys.state` | Backup encryption state: reminder flags, whether encryption was declined in `setup`, and when a key last opened a backup (no secret). |
| `backup.last` | Last backup result on this host (time, archive, size, encrypted, media flag, or failure reason) reported by `status` and `doctor` (no secret). |
| `backup.state` | Last `backup verify` and `backup verify --drill` outcomes reported by `status` and `doctor` (kept across restores, never backed up, no secret). |
| `backup.stopped` | Temporary marker written only while a coordinated backup has services stopped; cleared on resume or recovered by `up`/`boot`. |
| `media.moving`, `media.retired` | State markers (mode `600`, no secrets) tracking an in-progress `eigenmatrix media move` and listing retired old media copies until removed with `eigenmatrix media delete-old` ([storage.md](storage.md)). |
| `synapse/` | Generated `homeserver.yaml` (with `custom/synapse.yaml` merged in; SMTP password stays in `SECRETS_DIR/synapse_email.yaml`), generated `log.config`, and `media_store/` (moved to `MEDIA_DIR` when set; [storage.md](storage.md#media-on-another-disk)). |
| `postgres/` | Bundled PostgreSQL database files (`DATABASE=bundled` only). |
| `element/` | Generated `config.json` (merged with `custom/element.json`), `custom/` copy of `custom/element-assets/`, and `custom.checked` merge record when `custom/element.json` is present. |
| `clients/<name>/` | Generated configs (`config.json`, `default.conf`, `custom.checked`) for enabled extra web clients (`hydrogen`, `cinny`, `sable`, `schildichat`, `fluffychat`, `commet`, `wizardchat`), plus versioned static bundles (`<version>/`, `current`, `previous`) for `commet`. |
| `wellknown/` | Generated `/.well-known/matrix/*` lookup files and nginx config. |
| `bridges/<name>/` | Service-writable state for each bridge (logs, iMessage SQLite DB); `config.yaml` and `registration.yaml` live in `SECRETS_DIR/bridges/<name>/`. |
| `bridges/<name>.custom.checked` | Merge digest and warnings record when `custom/bridges/<name>.yaml` is present (no secret). |
| `calls/` | Generated LiveKit and `rtc-proxy` configs (`ENABLE_CALLS=true`). |
| `coturn/` | Generated `turnserver.conf` and `run.sh` start wrapper (`ENABLE_COTURN=true`). |
| `hookshot/` | Generated `config.yml` when only generic webhooks are enabled; when native GitHub, GitLab, or Jira is enabled, the config holds secrets and lives at `SECRETS_DIR/hookshot_config.yml` instead ([webhooks.md](webhooks.md)). |
| `workers/` | Generated YAML configs for active Synapse workers (`worker_<n>.yaml`, `client_<n>.yaml`, `federation_reader_<n>.yaml`, `federation_sender.yaml` or `federation_sender_<n>.yaml`, `event_persister_<n>.yaml`, `media_repository.yaml`, `appservice_worker.yaml`, `background_worker.yaml`; [workers.md](workers.md)). No secrets (`valkey.conf`, `valkey_password`, `synapse_worker_secret`, and external Redis credentials live in `SECRETS_DIR`). |
| `valkey/` | Persistent managed Valkey RDB/AOF snapshots when `VALKEY_PERSISTENCE` is `rdb` or `aof`. Backed up and restored; preserved on mode switch until `eigenmatrix redis purge-data` ([workers.md](workers.md#managed-valkey-redis_modemanaged)). |
| `draupnir/` | Draupnir moderation bot writable `storage/` and `management_room` ID file (config and token live in `SECRETS_DIR`; [ecosystem.md](ecosystem.md#draupnir-moderation-bot)). |
| `ntfy/` | Generated `server.yml` and writable `data/` (`cache.db`, `user.db`, backed up and restored; [ecosystem.md](ecosystem.md#ntfy-unifiedpush-server)). |
| `maubot/` | Generated non-secret files and writable plugin/crypto data (secret-bearing config and admin password live in `SECRETS_DIR`; database lives in PostgreSQL `<DB_NAME>_maubot`; [ecosystem.md](ecosystem.md#maubot-and-forgejo-bot)). |
| `baibot/` | Persistent E2EE crypto store and bot state for Baibot (credentials and provider API key live in `SECRETS_DIR`; [ecosystem.md](ecosystem.md#baibot-ai-chatbot)). |
| `fetchery-bot/` | Persistent SQLite state and settings for Fetchery Matrix Bot, backed up and restored (tokens and HMAC secrets live in `SECRETS_DIR`; [ecosystem.md](ecosystem.md#fetchery-matrix-bot-fetchery-matrix)). |
| `musicbot/` | Matrix Music Bot persistent `data/` (`saved_queues.json`, `media_sources.json`, `crypto/`, backed up and restored) and `logs/` (secret-bearing config and token live in `SECRETS_DIR`; [ecosystem.md](ecosystem.md#matrix-music-bot-matrix-music-bot)). |
| `mas/` | Generated `config.yaml` (no secrets; secrets live in `SECRETS_DIR`, data in `<DB_NAME>_mas`), plus `migration.fingerprint` on servers migrated via `mas migrate` ([authentication.md](authentication.md)). |
| `auth.state` | Records `AUTH=mas` activation, migration progress, pre-migration backup path, and revert state (no secret). |
| `double-puppet.excluded` | Accounts removed from double puppeting by `user lock` or `user deactivate` until re-allowed ([bridges/README.md](bridges/README.md#double-puppeting)). |
| `auth-emergency` | Temporary marker (not backed up, no secret) active while `eigenmatrix auth emergency on` allows emergency password login ([authentication.md](authentication.md#the-way-back-in)). |
| `oidc.issuer` | Recorded OIDC issuer for `AUTH=synapse` account links ([authentication.md](authentication.md#a-new-issuer)). |
| `edge/` | Generated `edge.conf`, `start.sh` (without `PROXY_NETWORK`), and `nginx-checked` validation digest (`PROXY_TLS` certificates and keys live in `SECRETS_DIR`; [reverse-proxy.md](reverse-proxy.md#what-edge-does)). |
| `ca/` | Merged CA bundles (`synapse.pem`, `mas.pem`) when `EXTRA_CA_FILE` is set ([security.md](security.md#your-own-certificate-authority)). |
| `synapse-filter/` | Generated `eigenmatrix_logfilter.py` scrubbing SMTP passwords from Synapse logs ([email.md](email.md#the-logs)). |
| `email.checked` | Digest of the last verified SMTP host, user, and password so `up` re-tests only on change (no secret). |
| `calls/.instructions-shown`, `hookshot/.instructions-shown`, `mas/.instructions-shown`, `maubot.instructions-shown` | Empty markers recording that one-time post-enable instructions were shown. |
| `scratch/synapse/`, `scratch/synapse-*/`, `scratch/bridge-<name>/`, `scratch/musicbot/` | Disk-backed `/tmp` directories (mode `700`, excluded from backups, including `/tmp/musicbot_audio` capped by `MUSIC_BOT_CACHE_MAX_MB`). Recreated empty whenever `up`, `update`, or `rollback` starts a service and pruned when disabled; only `scratch/` itself may be a mount point. |
| `.backup-<time>.<random>/` | Temporary staging folder for database dumps during `backup`; removed on completion. |
| `.diagnose.<random>/` | Temporary staging folder (mode `700`, excluded from backups) during `diagnose`; cleaned up on exit or on the next `diagnose` run (`doctor` flags stale leftovers). |

Nothing important lives inside containers: every container mounts its state
from `DATA_DIR`, so containers can be removed and recreated freely.

## Elsewhere

| Path | What it is |
|---|---|
| `BACKUP_DIR` (default `./backups`) | `matrix-backup-<UTC time>.tar.gz` archives, or `.tar.gz.age` + `.age.sha256` once a backup key exists ([backups.md](backups.md)). |
| `<Backup destination>/ab_<date>_<time>/matrix/` | On Unraid with the Appdata Backup hook: archive and `SHA256SUMS` per plugin run ([unraid.md](unraid.md#recommended-the-plugin-runs-eigenmatrix-backup)). |
| `SECRETS_DIR` | Secrets folder when placed outside `DATA_DIR`; when encrypted, its archive is `SECRETS_DIR.age` next to it. |
| `/run/eigenmatrix/<COMPOSE_PROJECT>-<id>/` | In-memory `tmpfs` mount holding decrypted secrets, `.recipients`, and `.store-state` while running; gone on reboot. |
| `DATA_DIR.before-restore-<time>`, `SECRETS_DIR.before-restore-<time>` | Previous server data set aside by `restore --force`; remove manually once verified. |
| Key file you name | Private `age` key written by `backup-key create --save FILE` or `secrets enable --save FILE` outside `DATA_DIR`, `BACKUP_DIR`, and `SECRETS_DIR`. |
| `eigenmatrix-diagnose-<date>-<code>.tar.gz` | Redacted diagnostic bundle (mode `600`) written to the working directory or `--output` path ([troubleshooting.md](troubleshooting.md#a-diagnostic-bundle)). |

No file is created in `/tmp`.
