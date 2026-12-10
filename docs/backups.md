# Backups

    ./eigenmatrix backup
    ./eigenmatrix restore backups/matrix-backup-20260101T030000Z.tar.gz

`backup` writes one self-contained archive with everything needed to rebuild
the server on a fresh host. `restore` rebuilds a working, running server from
that archive.

## Plain or encrypted

Every archive holds sensitive server material: the federation signing key,
generated passwords and tokens, user password hashes and sessions, bridge
logins, and webhook/bot keys. Backups are meant to be copied off-host, so two
formats exist:

| | Plain (default) | Encrypted |
|---|---|---|
| File | `matrix-backup-<UTC time>.tar.gz` | `matrix-backup-<UTC time>.tar.gz.age`, plus `.sha256` sidecar |
| Confidentiality | readable by anyone with the file | readable only with the `age` private key |
| Enabled by | default on fresh installs | `./eigenmatrix backup-key create` (once) |
| Restore requires | the archive | the archive and the private key |

During `./eigenmatrix setup`, the assistant asks once whether to create a
backup encryption key. Declining records `declined` in
`DATA_DIR/backup-keys.state` so unencrypted-backup reminders stay quiet; you
can still enable encryption any time with `./eigenmatrix backup-key create`.

**Enable encryption before copying backups off the machine**
([Encrypted backups](#encrypted-backups)).

## What is saved

Backups are written to `BACKUP_DIR` (default `./backups` next to `eigenmatrix`).
Every Format 1 archive contains:

| Entry | Contents |
|---|---|
| `db/synapse.dump` | Homeserver database: accounts, rooms, messages, state. |
| `db/mas.dump` | With `AUTH=mas`: MAS database (started concurrently with `synapse.dump`; use `--coordinated` for an exact single-point snapshot, [authentication.md](authentication.md#backups)). |
| `db/maubot.dump` | With `ENABLE_MAUBOT=true`: Maubot PostgreSQL database. |
| `db/bridge_<name>.dump` | Each PostgreSQL-backed bridge's database (`imessage` uses local SQLite in `bridges/imessage/`; `irc` is stateless). |
| `secrets/` or `secrets.age` | The entire `SECRETS_DIR` (`signing.key`, database/service passwords, tokens, appservice registrations, bridge configs, MAS keys, secret settings), or `secrets.age` as-is when [secrets are kept encrypted](#with-the-secrets-kept-encrypted). |
| `synapse/` | Generated Synapse config and `media_store/` (sourced from `MEDIA_DIR` when separate, stored under the same path; [storage.md](storage.md#backups-and-restores)). |
| `bridges/<name>/` | Per-bridge data folders (including `imessage`'s SQLite database and `bridge-irc` / other bridge state; `bridges/*/logs` excluded). |
| `mas/`, `auth.state` | With `AUTH=mas`: MAS state folder and auth-mode state record. |
| `draupnir/`, `ntfy/`, `maubot/`, `baibot/`, `fetchery-bot/`, `musicbot/data/` | Persistent state folders for enabled ecosystem services and bots (`musicbot/logs` and audio cache excluded). |
| `valkey/` | Managed Valkey RDB/AOF snapshots when `VALKEY_PERSISTENCE` is `rdb` or `aof`. |
| `topologies/` | Saved custom Synapse topologies (`DATA_DIR/topologies/`). |
| `double-puppet.excluded`, `oidc.issuer` | Double-puppeting exclusion list and `AUTH=synapse` OIDC issuer record (`auth-emergency` is deliberately excluded). |
| `versions.lock` | Digest-pinned component versions running at backup time. |
| `config.env`, `integrations.env` | Copies of your settings files. |
| `custom/` | Your [custom files](customizing.md): `custom/synapse.yaml`, `custom/element.json`, `custom/<client>.json`, `custom/element-assets/`, `custom/sygnal.yaml`, and `custom/bridges/`. |
| `manifest.txt` | Format version (`1`), timestamp, server name, database/auth mode, component images, database/role map, coordination/media flags, unpacked size estimates, and eigenmatrix version/commit. |
| `media.taken` | Exact archived media entry count, verified by `restore` before replacing anything. |

**Dump and archive order:** `pg_dump` runs first for `synapse` (in parallel
with `mas` when `AUTH=mas`), then `maubot` (when enabled), then each
PostgreSQL-backed bridge sequentially. Files are archived afterward. Dumps are
staged inside a private temporary directory in `DATA_DIR` (never in
`BACKUP_DIR`) and deleted when the archive completes. Free space in both
`DATA_DIR` and `BACKUP_DIR` is checked before anything stops
([storage.md](storage.md#free-space); `--force-space` overrides). Raw
`DATA_DIR/postgres/` files are never copied directly.

Disabled bridges whose folders remain on disk are still saved so re-enabling
them after restore works cleanly.

## Live or coordinated

| | Live (default) | Coordinated |
|---|---|---|
| Trigger | `./eigenmatrix backup` or `--live` | `./eigenmatrix backup --coordinated`, `BACKUP_COORDINATED=true`, and automatically before `update` and `mas migrate` |
| Services stopped | Only file-state services for seconds during their folder copy (SQLite bridges like `imessage`, plus running `draupnir`, `ntfy`, `maubot`, `baibot`, `fetchery-bot`, `music-bot`, and persistent `valkey`) | Bridges, `hookshot`, ecosystem services/bots, all Synapse workers, `synapse`, `mas`, and persistent `valkey`; PostgreSQL stays running |
| Cross-service consistency | Each dump/folder is consistent individually, not across services | Single consistent moment across all databases and state folders |
| Server availability | Homeserver stays up | Homeserver briefly unavailable during dumps and non-media staging |

**Live backups** keep Synapse, MAS, and PostgreSQL online. Messages, sessions,
or uploads written during the backup may appear in one dump and not another.
File-state services (SQLite bridges like `imessage` and persistent ecosystem
folders `draupnir`, `ntfy`, `maubot`, `baibot`, `fetchery-bot`, `music-bot`,
and `valkey`) are each paused briefly for a clean folder copy and immediately
resumed.

**Coordinated backups** stop writers in dependency order before dumping:

1. Bridges (`bridge-*`), `hookshot`, ecosystem services and bots (`draupnir`,
   `ntfy`, `maubot`, `baibot`, `fetchery-bot`, `music-bot`), and all running
   Synapse worker containers (`synapse-worker-*`, `synapse-client-*`,
   `synapse-federation-reader-*`, `synapse-federation-sender` /
   `synapse-federation-sender-*`, `synapse-event-persister-*`,
   `synapse-media-worker`, `synapse-appservice-worker`,
   `synapse-background-worker`).
2. Homeserver (`synapse`).
3. Sign-in service (`mas`, when `AUTH=mas`).
4. Managed Valkey (`valkey`), when `VALKEY_PERSISTENCE` is `rdb` or `aof`
   (in-memory `valkey` is left running).

PostgreSQL, `edge`, web clients, `wellknown`, `coturn`, `livekit`, `lk-jwt`,
and `sygnal` keep running. After the dumps and non-media files (including
thumbnails) are staged, stopped services restart in reverse order and are
verified healthy (up to `HEALTH_TIMEOUT` seconds). Only after services are back
online are immutable media trees (`local_content`, `remote_content`,
`url_cache`) streamed into the archive as `RUN_UID` without following symlinks
([security.md](security.md#what-a-service-puts-in-its-own-folder)), keeping
downtime independent of media-store size (`media_taken=after-stopped`).

**Failure and crash safety:**

- Only services that were running before the backup are stopped and restarted.
  If anything fails or `Ctrl-C`/`TERM` arrives while stopped, `backup` restarts
  every stopped service before exiting. If the archive succeeded but a service
  fails to become ready again, the archive is kept and `backup` exits `3` (a
  failed backup exits `1`).
- If the host loses power or `eigenmatrix` is killed (`kill -9`) mid-backup,
  `DATA_DIR/backup.stopped` records the stopped services and staging folder;
  `status` and `doctor` flag it, and `./eigenmatrix up` or `./eigenmatrix boot`
  restarts them and cleans up.

Use **coordinated** backups for nightly schedules, pre-update snapshots, and
host migrations; use **live** backups for frequent daytime snapshots when zero
homeserver downtime is required.

Archives are written mode `600` inside `BACKUP_DIR` (created mode `700`;
`backup` warns if an existing folder is writable by other users). Archives are
marked Format 1 ([support.md](support.md#backup-archive-format-compatibility)).

### Options

    ./eigenmatrix backup --no-media         # omit media_store / MEDIA_DIR
    ./eigenmatrix backup --output /mnt/usb  # write to another directory
    ./eigenmatrix backup --coordinated      # stop writers for a consistent snapshot
    ./eigenmatrix backup --live             # override BACKUP_COORDINATED=true

`--no-media` produces a small archive when media is backed up separately. When
`MEDIA_DIR` is separate, restoring a `--no-media` archive leaves `MEDIA_DIR`
untouched ([storage.md](storage.md#backups-and-restores)). Set
`BACKUP_COORDINATED=true` in `config.env` to make coordinated mode the default
for scheduled runs and the Unraid hook.

### Keeping a limited number

    BACKUP_KEEP=7

Keeps the newest `N` archives (plain and encrypted combined, along with
`.sha256` sidecars) in the destination folder after each successful backup.
Leave empty to keep all archives.

## Encrypted backups

    ./eigenmatrix backup-key create

Generates an `age` key pair, displays the private key (`AGE-SECRET-KEY-1...`)
once, asks you to confirm its last six characters, and writes the public key to
`config.env`:

    BACKUP_ENCRYPT_TO="age1..."

From then on, every backup—including `update` snapshots and the Unraid hook—is
encrypted unattended using the public key. **Store the private key off the
server** (password manager, printed copy, or offline USB media); without it,
encrypted archives cannot be decrypted by anyone.

To write the private key directly to a file (mode `600`, refused inside
`DATA_DIR` or `BACKUP_DIR`) instead of printing it:

    ./eigenmatrix backup-key create --save /media/usb/matrix-backup-key.txt

### What protects what

| Threat | Plain backups | Encrypted backups |
|---|---|---|
| Leaked backup copy (NAS, cloud, lost disk) | full exposure | protected without the private key |
| Corrupted or truncated archive | may unpack damaged data | rejected by authentication before any change |
| Lost backup disk | lost | lost (keep off-host copies) |
| Lost private key | n/a | **all encrypted archives unrecoverable** |
| Compromised root on the running host | exposed | **not protected** (live data/secrets are readable) |

### Where to keep the private key

Keeping the private key off-host is strongest: `restore` and `backup-key check`
prompt for it or accept `--identity`. Alternatively, set
`BACKUP_IDENTITY=/root/matrix-backup-key.txt` (outside `DATA_DIR` and
`BACKUP_DIR`; set automatically by `--save`) so each backup is read back and
verified immediately after writing and restores run unattended—while still
keeping an off-host copy. On Unraid, `/root` lives in RAM; see
[unraid.md](unraid.md#encrypted-backups).

### Checking that your key opens the backups

    ./eigenmatrix backup
    ./eigenmatrix backup-key check --identity /media/usb/matrix-backup-key.txt

Decrypts and reads the entire newest (or named) archive without restoring
anything (`--identity -` reads the key from stdin). Run after creating or
moving your key; `status` and `doctor` track when a key last verified a backup.

### Several keys

    ./eigenmatrix backup-key create --add --save /media/usb2/second-key.txt
    ./eigenmatrix backup-key add age1...

Encrypts archives to every public key in `BACKUP_ENCRYPT_TO` (space-separated
keys, or a path to an `age` recipients file). Any single matching private key
decrypts the archive. `--pq` generates a post-quantum hybrid key
(ML-KEM-768 + X25519; requires `age` 1.3+, cannot be mixed with classic keys).

### Rotating the key

    ./eigenmatrix backup-key create --replace

Encrypts new archives to the new key only. Keep the old private key until every
older archive encrypted to it has expired or been deleted.

### Older plain archives

Existing plain archives are not rewritten automatically (`doctor` counts them).
Delete them or encrypt them in place after verifying your key:

    ./eigenmatrix backup encrypt backups/matrix-backup-20260101T030000Z.tar.gz

Writes the `.age` + `.sha256` pair and removes the plain file (remember to
delete any plain copies already replicated off-host).

### Turning it off

    ./eigenmatrix backup-key off

Clears `BACKUP_ENCRYPT_TO` intentionally. Simply deleting the line from
`config.env` causes `backup` to refuse rather than silently falling back to
plain archives.

### The encryption tool

Archives are streamed directly through [age](https://age-encryption.org)
(format `age-encryption.org/v1`, authenticated 64 KiB chunks) so no unencrypted
temporary archive touches disk. `eigenmatrix` downloads the checksum-verified
`age` `v1.3.2` binary into `.tools/` on first use and falls back to `age` /
`age-keygen` on `PATH` on offline hosts.

### Opening an archive by hand

    age --decrypt -i matrix-backup-key.txt -o matrix-backup-20260101T030000Z.tar.gz \
        matrix-backup-20260101T030000Z.tar.gz.age
    tar -tzf matrix-backup-20260101T030000Z.tar.gz
    sha256sum -c matrix-backup-20260101T030000Z.tar.gz.age.sha256

Delete any decrypted `.tar.gz` as soon as you finish inspecting or restoring
it.

### With the secrets kept encrypted

When [secrets are kept encrypted on disk](security.md#secrets-kept-encrypted-on-disk),
archives store `secrets.age` instead of plain `secrets/` (`secrets=store` in
`manifest.txt`) and are **always encrypted** (to `BACKUP_ENCRYPT_TO` if set, or
otherwise to the secrets store's recipients). Keep an off-host copy of the
secrets store recovery key (`secrets add-key`), because restoring `secrets.age`
always requires it.

## On a schedule

Cron (for the user that runs `eigenmatrix`, usually root):

    # nightly at 03:17
    17 3 * * *  /opt/eigenmatrix/eigenmatrix backup >> /var/log/matrix-backup.log 2>&1

Or daily without media plus weekly full backups:

    17 3 * * 1-6  /opt/eigenmatrix/eigenmatrix backup --no-media >> /var/log/matrix-backup.log 2>&1
    17 3 * * 0    /opt/eigenmatrix/eigenmatrix backup >> /var/log/matrix-backup.log 2>&1

Prefix with `EIGENMATRIX_CONFIG=/path/to/config.env` if your config is outside
the checkout. On systemd hosts, install
`contrib/systemd/eigenmatrix-backup.service` and
`contrib/systemd/eigenmatrix-backup.timer` into `/etc/systemd/system/`, set the
checkout path in `ExecStart`, and run `systemctl daemon-reload && systemctl enable --now eigenmatrix-backup.timer`.

### Is it still running?

Every backup run updates `DATA_DIR/backup.last` (timestamp, path, size,
encryption/media/coordination flags; failures are recorded separately without
erasing the last good run). `status` displays it in one line, and `doctor`
fails on a failed last backup and hints if the newest backup is missing or
older than `BACKUP_MAX_AGE_DAYS` (default `8`; `0` disables).

### On Unraid

Use the Appdata Backup hook in `contrib/unraid/` or a User Scripts schedule;
see [unraid.md](unraid.md#backups).

### A copy on another machine

A backup on the same disk as `DATA_DIR` does not survive disk failure (`doctor`
warns). Copy `BACKUP_DIR` off-host (`rsync`, `rclone`, or NAS replication)
after each run; see [recovery.md](recovery.md#copying-backups-off-the-machine)
for concrete recipes and off-host restore drills.

## Verifying and drilling backups

    ./eigenmatrix backup verify
    ./eigenmatrix backup verify backups/matrix-backup-20260101T030000Z.tar.gz.age --identity /media/usb/matrix-backup-key.txt
    ./eigenmatrix backup verify --drill

`backup verify` tests the newest (or named) archive without touching the live
stack:

- **Plain archive (`.tar.gz`):** checks `.sha256` if present, reads the full
  compressed tar stream, and verifies `manifest.txt`, `db/synapse.dump`, and
  `signing.key`.
- **Encrypted archive (`.tar.gz.age`):** checks `.sha256`, decrypts via
  `--identity` / `BACKUP_IDENTITY` / prompt, and authenticates the entire tar
  stream.
- **Restore drill (`--drill`):** runs integrity/decrypt verification, unpacks
  into a private temporary directory, verifies `media.taken` counts and
  `signing.key` against the live server, restores every `db/*.dump` into a
  scratch PostgreSQL container on an isolated internal-only Docker network,
  confirms non-zero tables in Synapse (and MAS if present), boots a scratch
  Synapse container (federation disabled, no published ports) until `/health`
  returns `200`, and cleans up all scratch resources on exit.

Results are stored in `DATA_DIR/backup.state` and surfaced by `status` and
`doctor` (hinting if verification is older than 30 days or a drill is older
than 90 days).

## Restoring

    ./eigenmatrix restore <archive>
    ./eigenmatrix restore <archive>.age --identity /media/usb/matrix-backup-key.txt

1. **Unpack and verify:** decrypts (via `--identity`, `BACKUP_IDENTITY`,
   secrets key, or terminal prompt), checks `manifest.txt`, `media.taken`,
   `MATRIX_SERVER_NAME` equality, and matching `AUTH` mode (`mas` vs
   `synapse`). Nothing is modified if any check fails.
2. **Protect existing data:** refuses if `DATA_DIR` already holds a server
   unless `--force` is passed, which stops the stack and moves existing data
   aside to `DATA_DIR.before-restore-<time>` (and `SECRETS_DIR.before-restore-<time>`
   if separate).
3. **Restore files and secrets:** restores `SECRETS_DIR` (or opens and seals
   `secrets.age` in memory if encrypted secrets are active), `synapse/`,
   `MEDIA_DIR`, `bridges/`, `mas/`, ecosystem service folders, `valkey/`,
   `topologies/`, and `versions.lock` with proper ownership and permissions
   ([security.md](security.md)).
4. **Restore databases:** creates each database fresh (`UTF8`, `C` locale,
   `template0`) under this host's `DB_NAME` and role isolation
   ([database.md](database.md#one-role-per-part)) and runs `pg_restore`.
5. **Start and verify:** starts the pinned versions from `versions.lock` and
   fails unless Synapse reports healthy.

**Encrypted bridges and restore:** restoring an older archive loses Olm/Megolm
ratchet state created after the backup; recent messages may need clients to
re-request room keys.

### Which config.env is used

**Yours, always.** `restore` never overwrites an existing `config.env`,
`integrations.env`, or `custom/`; differing archive copies are written beside
them as `*.from-backup` (git-ignored) for comparison.

On a clean host with **no `config.env` yet**, `restore` extracts `config.env`
(plus `integrations.env` and `custom/` if present, validated against the
[custom-file safety rules](customizing.md#who-may-change-the-files)) and stops
so you can adjust host-specific paths, ports, UID/GID, and key paths before
running `restore` again.

## Moving to a new host

Take a coordinated backup right before cutover so every database, worker,
bridge, bot, MAS, and persistent Valkey snapshot matches one moment—never stop
individual containers manually:

    ./eigenmatrix backup --coordinated

Then follow the clean-host restore runbook in
[recovery.md](recovery.md#1-lost-or-replaced-host) to copy the archive, seed
and adjust `config.env` on the new host, restore, verify with `status` and
`doctor`, repoint your reverse proxy, and stop the old host
(`./eigenmatrix down`) so two instances never run under the same server name.

Note on [secret settings](security.md#secret-settings): secrets stored in
`SECRETS_DIR` (such as `DB_ADMIN_PASSWORD`) travel inside the archive's secrets
folder rather than `config.env`. If your new host's `config.env` also sets the
same secret directly, `restore` refuses until you remove the duplicate line
(change it afterward with `./eigenmatrix secrets set` if needed).

## External database

Backups and restores work identically with `DATABASE=external` using a matching
`postgres:<major>-alpine` client container over `DB_SSLMODE`
([database.md](database.md#tls)). Only this server's own databases (`<DB_NAME>`,
`<DB_NAME>_mas`, `<DB_NAME>_maubot`, and `<DB_NAME>_bridge_<name>`) are dumped,
each as its own role (no admin credentials needed for backup).

On restore:

- **With `DB_ADMIN_USER`:** missing roles are created and databases marked for
  this server ([database.md](database.md#names)) are dropped and recreated
  (requiring `--force` if non-empty; unlike `DATA_DIR`, replaced external
  databases are not kept aside).
- **Without `DB_ADMIN_USER`:** target roles and empty databases must already
  exist with matching passwords; `restore` checks upfront and prints the setup
  SQL if anything is missing ([database.md](database.md#without-an-administrator)).
- Restoring into an older PostgreSQL major version than `postgres_server` in
  `manifest.txt` is refused before any change.

### Switching between bundled and external

Archives restore cleanly across `DATABASE=bundled` and `DATABASE=external`:

1. `./eigenmatrix backup --coordinated`, then `./eigenmatrix down`.
2. Update `DATABASE` and `DB_*` in `config.env` (set `DB_ADMIN_USER` when
   moving to external PostgreSQL or a new `DB_NAME`; you can clear it afterward).
3. `./eigenmatrix restore <archive> --force`.
