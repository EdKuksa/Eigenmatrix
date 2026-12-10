# Recovery runbook

Start here when something breaks. Pick the failure mode below, follow the
steps, and use the linked topic page for full details.

## Guided Restoration Wizard (TUI)

When restoring an archive on an existing host interactively, open `./eigenmatrix`
and press `9` (**Disaster Recovery**), then press `w` (or `Enter` on any listed
archive in `BACKUP_DIR`) to launch the **4-step Guided Restoration Wizard**
([tui.md](tui.md#server-control-center-10-tabs)):

1. **Select Archive:** Choose any `.tar.gz` or `age`-encrypted `.tar.gz.age`
   archive in `BACKUP_DIR` (`Up`/`Down`, `Enter`).
2. **Verify Manifest:** Runs read-only `eigenmatrix backup verify <archive>`
   and displays format, size, encryption state, and manifest checks before
   touching the running server.
3. **Target Paths & Key:** Reviews target `DATA_DIR`, `MEDIA_DIR`, and
   encryption key readiness. Press `f` to toggle `--force` when replacing an
   existing live server (required to overwrite live data; leave off for clean
   targets).
4. **Launch Restore:** Releases raw mode and hands the real TTY directly to
   `eigenmatrix restore [--force] <archive>` so passphrase prompts, coordinated
   service stops (including any enabled Synapse workers), and safety checks run
   natively in the CLI.

For headless terminals, remote scripts, or restoring onto a blank replacement
host without `config.env`, use the CLI commands in the runbooks below.

## Quick decision guide

| Situation | Jump to |
|---|---|
| Host died, disk failed, or moving to a fresh machine | [1. Lost or replaced host](#1-lost-or-replaced-host) |
| Server did not start after a reboot (`LOCKED`, exit `75`) | [2. Locked at boot](#2-locked-at-boot) |
| An update broke Synapse, MAS or a bridge | [3. Failed update](#3-failed-update) |
| OIDC identity provider is down and nobody can sign in | [4. Identity provider outage](#4-identity-provider-outage) |
| `signing.key`, MAS key, hookshot key, backup key or secrets key is missing | [5. Lost signing key, backup key, or secrets key](#5-lost-signing-key-backup-key-or-secrets-key) |
| Database errors or `backup verify --drill` failed | [6. Corrupt database or failed restore drill](#6-corrupt-database-or-failed-restore-drill) |
| `DATA_DIR`, `MEDIA_DIR`, `BACKUP_DIR` or Docker root is full | [7. Full disk](#7-full-disk) |
| A user lost their devices and cannot read old encrypted messages | [8. Users' own E2EE client recovery keys](#8-users-own-e2ee-client-recovery-keys) |

## 1. Lost or replaced host

You need only:

- a Linux host meeting [hosts.md](hosts.md);
- a clean checkout of this release of `eigenmatrix`;
- your latest backup archive (`.tar.gz` or `.tar.gz.age`);
- your separately held backup private key (`AGE-SECRET-KEY-1...`), plus your
  secrets store key if secrets were kept encrypted on disk.

Steps:

1. Clone the release checkout with safe permissions:

       (umask 022 && git clone <repository-url> eigenmatrix) && cd eigenmatrix

2. **Check `age` availability on an offline host.** `eigenmatrix` downloads
   pinned `age` (`v1.3.2`) into `.tools/` on first use. If the replacement host
   has no internet access, install your distribution's `age` package so `age`
   is on `PATH`, copy `.tools/` from a trusted copy, or decrypt the archive by
   hand with restrictive permissions first:

       (umask 077 && age --decrypt -i key.txt -o backup.tar.gz backup.tar.gz.age)

   Then restore the decrypted `.tar.gz` and delete it (`rm -f backup.tar.gz`)
   as soon as the restore completes ([backups.md](backups.md#the-encryption-tool)).
   Archives that contain an encrypted secrets store (`secrets.age`) still
   require `age` on the replacement host (via your distribution's package or a
   copied `.tools/`). Restoring also pulls the digest-pinned images recorded in
   `versions.lock`, so registries must be reachable (or images loaded with
   `docker load`).
3. Run `restore` without a `config.env` yet to seed the settings files and
   `custom/` from the archive:

       ./eigenmatrix restore /path/to/matrix-backup-20260101T030000Z.tar.gz.age \
         --identity /path/to/matrix-backup-key.txt

   (Omit `--identity` to paste the key at a terminal. If secrets were kept
   encrypted and encrypted to a different key than the archive, pass
   `--secrets-identity /path/to/secrets.key` as well.) `restore` writes
   `config.env` (and `integrations.env` / `custom/` when present) and stops.
4. Edit `config.env` for the replacement host: check `DATA_DIR`, `SECRETS_DIR`,
   `MEDIA_DIR`, `BACKUP_DIR`, `BIND_ADDRESS`, `RUN_UID`/`RUN_GID`, ports,
   `DB_HOST` (with `DATABASE=external`), `BACKUP_IDENTITY`,
   `SECRETS_IDENTITY`, and `SECRETS_IDENTITY_COMMAND`. Keep
   `MATRIX_SERVER_NAME` unchanged. If `MEDIA_DIR` is set outside `DATA_DIR`,
   make sure that folder already exists and its disk or share is mounted before
   Step 5.
5. Run the same `restore` command again to load the databases, secrets, media,
   saved custom topologies (`DATA_DIR/topologies/`), managed Valkey RDB/AOF
   snapshots (`DATA_DIR/valkey/`, when `VALKEY_PERSISTENCE` is `rdb` or `aof`),
   and ecosystem bot data (`DATA_DIR/fetchery-bot/`, `DATA_DIR/musicbot/data/`,
   plus Draupnir, ntfy, Maubot, and Baibot) and start the containers. During a
   restore, `eigenmatrix` defers loading `SYNAPSE_TOPOLOGY=custom:<name>`
   until the archive's `DATA_DIR/topologies/` and `SECRETS_DIR` are staged so
   restoring a named custom topology onto a clean host succeeds on the first
   pass. If the server uses external Redis
   (`REDIS_MODE=external`) or optional companion networks (`REDIS_NETWORK`,
   `FETCHERY_NETWORK`, `MUSIC_BOT_MEDIA_NETWORK`), ensure those networks and
   endpoints are reachable on the replacement host before running Step 5.
6. Verify with `./eigenmatrix status`, `./eigenmatrix topology status`, and
   `./eigenmatrix doctor`, point your reverse proxy at the new host, and ensure
   the old host is stopped (`./eigenmatrix down`) so two homeservers never run
   with the same server name.

Full details: [backups.md](backups.md#moving-to-a-new-host).

## 2. Locked at boot

When secrets are kept encrypted on disk (`secrets enable`) and the key requires
human interaction (a passphrase, a detached key file, or a failing
`SECRETS_IDENTITY_COMMAND`), `eigenmatrix boot` leaves the services down and
exits `75`.

1. Confirm the state:

       ./eigenmatrix status

   (On systemd also check `systemctl status eigenmatrix-secrets` and
   `journalctl -u eigenmatrix-secrets`; on Unraid check the notification.)
2. Unlock the secrets at a terminal and start the stack:

       ./eigenmatrix secrets unlock
       ./eigenmatrix up

   (`./eigenmatrix up` also unlocks directly.)
3. If the key file itself is missing or damaged, unlock with a recovery key
   added via `secrets add-key` or follow
   [5. Lost signing key, backup key, or secrets key](#5-lost-signing-key-backup-key-or-secrets-key).

Full details: [security.md](security.md#after-a-reboot).

## 3. Failed update

`eigenmatrix update` takes a coordinated backup before changing versions
(stopping bridges, ecosystem bots, Hookshot, any enabled Synapse workers,
Synapse, MAS, and persistent Valkey briefly so database dumps match disk state)
and never rolls back automatically. When a service fails to come back healthy,
`update` exits `3` and names each unhealthy service.

1. Check what failed and read its logs:

       ./eigenmatrix status
       ./eigenmatrix logs <service>

2. Roll back one step to the pre-update `versions.lock.previous`:

       ./eigenmatrix rollback

3. To return to an earlier verified working snapshot (up to three generations
   kept in `SECRETS_DIR/last-good*`), run:

       ./eigenmatrix rollback --to last-good      # or last-good.1, last-good.2

   Immediately after a failed update, `last-good` matches
   `versions.lock.previous`; `last-good.1` and `last-good.2` reach older
   verified states. This restores `versions.lock` from the snapshot and prints
   a redacted diff against your current settings files without overwriting
   them.
4. If `rollback` refuses because Synapse migrated the database schema
   (`schema_compat_version`), or if MAS, Maubot, or a bridge fails to start on
   a forward-migrated database, restore the pre-update backup:

       ./eigenmatrix restore /path/to/pre-update-archive.tar.gz.age --force

   Anything written after that backup was taken is lost.

Full details: [updating.md](updating.md#rolling-back) and
[support.md](support.md#rollback-limits).

## 4. Identity provider outage

With `PASSWORDS=false`, an unreachable OIDC provider (outage, expired TLS
certificate, changed issuer URL) prevents new logins.

1. Enable emergency password sign-in without editing `config.env`:

       ./eigenmatrix auth emergency on

2. Set a temporary password on an admin account:

       ./eigenmatrix user password alice

3. Sign in with that password, diagnose and repair the provider or settings.
4. Close emergency access as soon as the provider works again (`doctor` fails
   if left on for more than 24 hours):

       ./eigenmatrix auth emergency off

5. Review every session `auth emergency off` prints and revoke temporary
   sessions with `./eigenmatrix user sign-out <user>`.

While emergency access is on, every account that still has a stored password
can sign in with it, even if disabled at the identity provider.

Full details: [authentication.md](authentication.md#the-way-back-in).

## 5. Lost signing key, backup key, or secrets key

### Lost server key (`signing.key`, MAS keys, or hookshot key)

`eigenmatrix` refuses to generate a replacement key silently when server data
exists. Recover in this order:

1. **Unmounted disk:** verify the disk, pool or share holding `DATA_DIR` and
   (if separate) `SECRETS_DIR` is mounted, then re-run `./eigenmatrix up`.
2. **Restore from backup:** `./eigenmatrix restore <archive> --force` brings
   back the original key together with consistent databases.
3. **Only when no backup exists:** generate a replacement explicitly:

       ./eigenmatrix up --replace-lost signing-key
       ./eigenmatrix up --replace-lost sign-in-keys
       ./eigenmatrix up --replace-lost webhooks-key

   Consequences:
   - `signing-key`: creates a new federation signing key and publishes the old
     public key from `.config.env.server` under `old_signing_keys` so federated
     servers can still verify older events. Without the stamp, remote servers
     may reject older events from your server.
   - `sign-in-keys`: replaces missing `mas_encryption_secret` and/or
     `mas_signing_key.pem`. Data encrypted with the old secret in MAS's
     database becomes unreadable; browser sessions and issued ID tokens are
     invalidated.
   - `webhooks-key`: replaces `hookshot_passkey.pem`. Stored external service
     tokens are lost; generic room webhooks continue working.

Full details:
[troubleshooting.md](troubleshooting.md#the-servers-data-is-not-where-it-was).

### Lost backup private key (`AGE-SECRET-KEY-1...`)

Encrypted archives written to a lost private key cannot be opened by anyone.
If the live server is still running:

1. Create a replacement key (printed once to the terminal; add `--save FILE` to
   write it to removable media) and store it off the server:

       ./eigenmatrix backup-key create --replace

2. Take a fresh backup and verify decryption with the new key (paste the saved
   key at the prompt, or pass `--identity FILE` if stored on removable media):

       ./eigenmatrix backup
       ./eigenmatrix backup-key check

Full details: [backups.md](backups.md#rotating-the-key).

### Lost secrets store key (`SECRETS_IDENTITY`)

- **Server still running (secrets open in memory):** rotate immediately while
  unlocked — `rotate` does not need the lost key while the tmpfs is open:

      ./eigenmatrix secrets rotate --save /path/to/new-secrets.key

  (Or `./eigenmatrix secrets off` to write secrets back to disk.) Store a copy
  of the new key off the server and take a fresh backup right away.
- **Server rebooted (secrets locked) and no recovery key exists:**
  `secrets.age` cannot be decrypted. Restore from an older backup whose key
  you still hold, or rebuild from scratch.

Full details: [security.md](security.md#keys).

## 6. Corrupt database or failed restore drill

If `./eigenmatrix backup verify --drill` fails (decrypt error, `pg_restore`
failure, empty tables, signing key mismatch, or scratch Synapse health failure)
or the live PostgreSQL database reports corruption:

1. Inspect live health and logs:

       ./eigenmatrix status
       ./eigenmatrix doctor
       ./eigenmatrix logs postgres
       ./eigenmatrix logs synapse

2. **Live server healthy, only the archive failed a drill:** check free space
   and database logs, take a fresh coordinated backup, and drill it:

       ./eigenmatrix backup --coordinated
       ./eigenmatrix backup verify --drill

3. **Live database corrupt:** find the newest archive that passes a drill:

       ./eigenmatrix backup verify /path/to/archive.tar.gz.age --drill \
         --identity /path/to/matrix-backup-key.txt

   Then restore that verified archive:

       ./eigenmatrix restore /path/to/archive.tar.gz.age --force \
         --identity /path/to/matrix-backup-key.txt

4. With `DATABASE=external`, check the external PostgreSQL server's own logs
   and backups first: `restore --force` drops and recreates this server's
   databases without keeping a local `.before-restore-*` copy of the database.

Full details: [backups.md](backups.md#verifying-and-drilling-backups) and
[backups.md](backups.md#restoring).

## 7. Full disk

`eigenmatrix doctor` warns when free space or inodes drop below
`DISK_WARN_PERCENT` (default 15%) and fails below `DISK_FAIL_PERCENT` (default
5%) on `DATA_DIR`, `MEDIA_DIR`, `BACKUP_DIR`, `DATA_DIR/scratch`, and Docker's
root directory. Check usage with `./eigenmatrix status --stats` and `df -h`,
then free space where it is tight:

- **`BACKUP_DIR`:** set `BACKUP_KEEP` in `config.env` to prune older archives
  automatically, copy archives off the machine, and remove old local archives
  you do not need.
- **`MEDIA_DIR` (or `DATA_DIR/synapse/media_store`):** inspect media usage with
  `./eigenmatrix media`, remove media set aside by a restore
  (`./eigenmatrix media delete-old --set-aside`), lower
  `REMOTE_MEDIA_KEEP_DAYS` for remote media
  ([homeserver.md](homeserver.md#what-is-deleted-and-when)), or move media to a
  larger disk with `./eigenmatrix media move`
  ([storage.md](storage.md#moving-the-media)).
- **`DATA_DIR`:** remove verified old `DATA_DIR.before-restore-*` directories
  (and `SECRETS_DIR.before-restore-*` when `SECRETS_DIR` is outside
  `DATA_DIR`), clean up any retired media copy
  (`./eigenmatrix media delete-old`), and never delete files inside
  `DATA_DIR/postgres/pgdata/`.
- **Docker root:** inspect with `docker system df` and remove unused old images
  manually, keeping every image listed in `DATA_DIR/versions.lock` and anything
  used by other stacks on the host.

Full details: [storage.md](storage.md#free-space).

## 8. Users' own E2EE client recovery keys

Server backups save the Synapse database, encrypted room events, and any
encrypted Secure Backup blobs stored on the homeserver. They do **not** contain
users' Element Secure Backup recovery keys, passphrases, or cross-signing
private keys.

If a user loses all signed-in devices and forgets their own recovery key or
passphrase, a server restore cannot decrypt their past end-to-end encrypted
messages. Remind users to save their own Matrix recovery key or passphrase in
a password manager or offline printout.

## Copying backups off the machine

A backup kept on the same disk as `DATA_DIR` does not survive that disk failing
(`doctor` warns about this). Always enable backup encryption first
(`./eigenmatrix backup-key create`, [backups.md](backups.md#encrypted-backups))
so copies leave the server encrypted.

### Recipe 1: `rsync` over SSH with remote checksum verification

Copy only encrypted archives and `.sha256` sidecars to another host (excluding
plain `.tar.gz` and partial files), then verify the remote copies without
putting the private key on the remote host:

    rsync -a --delete-after \
      --include='*.tar.gz.age' --include='*.tar.gz.age.sha256' --exclude='*' \
      /srv/matrix/backups/ backup@backup.example.com:/srv/matrix-backups/
    ssh backup@backup.example.com 'cd /srv/matrix-backups && sha256sum -c *.sha256'

`--delete-after` keeps the previous off-machine archives until the transfer
finishes. Run this right after `eigenmatrix backup`:

- **Cron:** chain with `&&` in the same cron line so the copy runs only when
  `eigenmatrix backup` succeeds:

      17 3 * * *  /opt/eigenmatrix/eigenmatrix backup && rsync -a --delete-after --include='*.tar.gz.age' --include='*.tar.gz.age.sha256' --exclude='*' /srv/matrix/backups/ backup@backup.example.com:/srv/matrix-backups/ && ssh backup@backup.example.com 'cd /srv/matrix-backups && sha256sum -c *.sha256'

- **systemd:** add separate `ExecStartPost=` drop-in lines to the installed
  unit with `systemctl edit eigenmatrix-backup.service` (do not edit the
  git-tracked file under `contrib/systemd/`). Use full binary paths because
  systemd does not run a shell:

      [Service]
      ExecStartPost=/usr/bin/rsync -a --delete-after --include=*.tar.gz.age --include=*.tar.gz.age.sha256 --exclude=* /srv/matrix/backups/ backup@backup.example.com:/srv/matrix-backups/
      ExecStartPost=/usr/bin/ssh backup@backup.example.com "cd /srv/matrix-backups && sha256sum -c *.sha256"

  `ExecStartPost=` runs only after `ExecStart` exits `0`.

### Recipe 2: `rclone copy` to object storage (encrypted archives only)

**Never copy plain `.tar.gz` archives to cloud or object storage.** Enable
`./eigenmatrix backup-key create` first. Encrypted `.tar.gz.age` archives are
already encrypted and authenticated with `age`, so no extra `rclone crypt`
layer is needed. Filter explicitly so only encrypted archives and their
checksums are uploaded:

    rclone copy /srv/matrix/backups remote:matrix-backups \
      --include '*.tar.gz.age' --include '*.tar.gz.age.sha256'

### Recipe 3: Unraid off-machine copy

- With the Appdata Backup plugin hook (`contrib/unraid/`,
  [unraid.md](unraid.md#backups)), point the plugin's destination to a share
  replicated to another server or NAS, or copy the backup share off the Unraid
  machine with a User Scripts job using the `rsync` recipe above.
- Store your `age` backup private key outside the Unraid array and outside the
  backup destination (for example in a password manager and on an offline
  printout).

### Drill the off-machine copy

Testing only the local archive does not prove your transfer path works.
Periodically fetch the newest archive and its `.sha256` sidecar back from your
remote host, NAS, or object store **keeping their original filenames** (the
`.sha256` file records the original archive name), verify the checksum in the
same directory, and run an isolated restore drill on the fetched copy:

    (cd /var/tmp && sha256sum -c matrix-backup-20260101T030000Z.tar.gz.age.sha256)
    ./eigenmatrix backup verify /var/tmp/matrix-backup-20260101T030000Z.tar.gz.age --drill \
      --identity /path/to/matrix-backup-key.txt
    rm -f /var/tmp/matrix-backup-20260101T030000Z.tar.gz.age \
      /var/tmp/matrix-backup-20260101T030000Z.tar.gz.age.sha256

If the archive holds an encrypted secrets store (`secrets.age`) encrypted to a
separate key not configured locally, pass `--secrets-identity /path/to/secrets.key`
to `backup verify` as well. The drill never touches the live stack and confirms
that the off-machine copy decrypts cleanly, restores into PostgreSQL, matches
your signing key, and boots Synapse
([backups.md](backups.md#verifying-and-drilling-backups)).
