# Running on Unraid

Unraid works well for Eigenmatrix. A few details differ from a standard Linux
server, mostly around share paths, umask, and the Appdata Backup plugin.

## Installing, start to finish

1. Open the Unraid terminal (`>_` icon, top right).
2. Confirm Docker is enabled and `docker compose version` works
   ([Requirements on Unraid](#requirements-on-unraid)).
3. Clone Eigenmatrix onto a persistent share (never `/root` or `/tmp`, which
   live in RAM):

       umask 022
       cd /mnt/user/appdata
       git clone <repository-url> eigenmatrix
       cd eigenmatrix

4. Configure the server with the interactive TUI (`./eigenmatrix`) or CLI
   assistant (`./eigenmatrix setup`), or copy `config.example.env` to
   `config.env` (`chmod 600 config.env`) and set your hostnames plus the Unraid
   values ([Settings for Unraid](#settings-for-unraid)):

       DATA_DIR=/mnt/user/appdata/matrix
       RUN_UID=99
       RUN_GID=100
       PROXY_NETWORK=proxynet
       PROXY_CONTAINER=<your reverse proxy container name>

   All containers (including `mautrix` bridges) run non-root as `99:100`
   (`nobody:users`) from PID 1 so Unraid shares and Appdata Backup stay clean.

   **No Nginx Proxy Manager / Caddy on Unraid?** You can use Eigenmatrix's
   built-in Traefik v3 reverse proxy instead (`PROXY_MODE=bundled`) with
   Unraid-safe ports that never collide with Unraid's WebGUI (port-forward
   `80 -> 18080` and `443 -> 18443` on your router, or use
   `PROXY_ACME_CHALLENGE=dns` so port 80 does not need to be forwarded at all):

       PROXY_MODE=bundled
       PROXY_ACME_EMAIL=admin@example.com
       PROXY_ACME_CHALLENGE=http
       PROXY_HTTP_PORT=18080
       PROXY_HTTPS_PORT=18443

   If you already run Nginx Proxy Manager or Caddy on Unraid, run
   `./eigenmatrix proxy recipe npm` (or `caddy`) after configuring `config.env`
   for exact copy-paste host entries ([reverse-proxy.md](reverse-proxy.md)).
   If you publish external web ports directly instead of using `PROXY_NETWORK`
   or `PROXY_MODE=bundled`, verify those ports are free first
   ([ports.md](ports.md#before-you-start-are-the-ports-free)).
5. Start the stack and create your admin account:

       ./eigenmatrix up
       ./eigenmatrix user add alice --admin

6. Create DNS records and reverse proxy entries
   ([setup.md](setup.md#step-1-dns), [reverse-proxy.md](reverse-proxy.md)),
   then verify externally with `./eigenmatrix doctor`.
7. Configure backups before relying on the server—especially the Appdata Backup
   hook if you use that plugin ([Backups](#backups)).

Manage the stack through `./eigenmatrix` (CLI or TUI), not from Unraid's Docker
tab ([In the Unraid interface](#in-the-unraid-interface)).

## Where the data goes

Set `DATA_DIR` to a folder inside `appdata`:

    DATA_DIR=/mnt/user/appdata/matrix

**Prefer an SSD cache pool over the spinning array.** PostgreSQL performance
and disk spin-down both benefit. If your `appdata` share is set to stay on a
cache pool (mover disabled for it), you can bypass the FUSE share layer:

    DATA_DIR=/mnt/cache/appdata/matrix

To keep the database on your cache pool while storing large Matrix media on the
array, create the media directory first, set its ownership to `RUN_UID:RUN_GID`
(`99:100`), and set `MEDIA_DIR`:

    mkdir -p /mnt/user/matrix-media
    chown 99:100 /mnt/user/matrix-media
    chmod 700 /mnt/user/matrix-media
    # in config.env:
    MEDIA_DIR=/mnt/user/matrix-media

`eigenmatrix` refuses a `MEDIA_DIR` owned by another user or missing on disk
(for example when the array is stopped), and refuses symlinks inside service
folders ([storage.md](storage.md#media-on-another-disk)). Move existing media
with `./eigenmatrix media move` ([storage.md](storage.md#moving-the-media)).

## Where the script goes

Clone the repository into `/mnt/user/appdata/eigenmatrix` (not `/root` or
`/tmp`) so `config.env`, `integrations.env`, `custom/`, and `.tools/` survive
reboots.

**Umask and permissions:** Unraid's root shell defaults to umask `0000`, which
makes freshly cloned or pulled files world-writable. Run `umask 022` before
`git clone`, and use `./eigenmatrix self-update` (or `(umask 022 && git pull && chmod -R go-w .)`)
when updating—`self-update` enforces `umask 022` and tightens permissions
automatically. If world-writable permissions do occur, the next **mutating**
`eigenmatrix` run as root (such as `./eigenmatrix up` or `./eigenmatrix self-update`)
automatically tightens root-owned checkout and settings files (`600`), refusing
only if another user owns them (such as after Tools -> New Permissions). Read-only
commands (`./eigenmatrix` TUI, `status`, `doctor`) refuse to run as root until
permissions are tightened—run `chmod -R go-w .` in the checkout directory (or run
`./eigenmatrix up`) first.
`DATA_DIR` is automatically created root-owned mode `700`; `appdata` itself
stays `777 nobody:users`. See [security.md](security.md#on-unraid) for share
SMB/NFS export checks in `doctor`.

## Settings for Unraid

    DATA_DIR=/mnt/user/appdata/matrix
    RUN_UID=99
    RUN_GID=100
    PROXY_NETWORK=proxynet

- **`RUN_UID=99`, `RUN_GID=100`:** Unraid's `nobody:users`. `DATA_DIR` is
  root-owned (`700`), while service-writable folders inside it are owned by
  `99:100`.
- **`PROXY_NETWORK=proxynet`:** connects `edge` directly to your containerized
  reverse proxy (Nginx Proxy Manager, SWAG, Traefik) without publishing web
  ports on the host. When `PROXY_NETWORK` is set, host web ports
  (`SYNAPSE_PORT`, `ELEMENT_PORT`, `WELLKNOWN_PORT`, etc.) are **not** bound on
  the host, so only non-web published ports (such as `COTURN_PORT`,
  `COTURN_RELAY_PORTS`, `CALLS_TCP_PORT`/`CALLS_UDP_PORT`, or
  `BRIDGE_EMAIL_SMTP_PORT`) can collide with other host services. Without
  `PROXY_NETWORK`, check that your configured web ports
  are free before running `up`
  ([setup.md](setup.md#more-than-one-server-on-one-machine)).

## Requirements on Unraid

- Docker enabled (Settings -> Docker).
- The `docker compose` CLI plugin: confirm with `docker compose version`. If
  missing, install **Compose Manager Plus** from Community Applications (you do
  not need to define a stack inside the plugin UI; `eigenmatrix` only invokes
  `docker compose`).
- `bash`, `curl`, `openssl`, and `setpriv` are included with Unraid.

## In the Unraid interface

Stack containers appear on the Docker tab (`matrix-synapse-1`,
`matrix-postgres-1`, etc.) without Unraid templates, so Unraid's **Edit** and
**Update** buttons do not apply. Start, stop, configure, and update them with
`./eigenmatrix` (CLI or TUI) only.

## Starting at boot

All containers use `restart: unless-stopped`, so Docker starts them when the
array and Docker service start. If the array or pool holding `DATA_DIR` is not
started, Docker will not create empty bind directories and `eigenmatrix`
refuses commands via `.config.env.server` until the data is mounted
([troubleshooting.md](troubleshooting.md#the-servers-data-is-not-where-it-was)).
If secrets are encrypted on disk, see [Encrypted secrets](#encrypted-secrets).

## Encrypted secrets

To keep secrets encrypted on disk and unlocked into tmpfs (`/run`) only while
running ([security.md](security.md#secrets-kept-encrypted-on-disk)):

    cd /mnt/user/appdata/eigenmatrix
    ./eigenmatrix secrets enable --save /boot/config/matrix-secrets.key

Because `/root` lives in RAM on Unraid, store an unattended unlock key on the
flash drive (`/boot/config/`) or on a dedicated USB device mounted with
Unassigned Devices. If your flash drive is backed up by Appdata Backup or
Unraid Connect, always create a separate backup key stored off-host
(`./eigenmatrix backup-key create`) and keep an off-host copy of the secrets
key too.

After a reboot, `/run` is empty, so every service that reads secrets
(`postgres`, `synapse`, Synapse workers, `valkey`, `mas`, `coturn`, `livekit`,
`lk-jwt`, `hookshot`, `draupnir`, `sygnal`, `ntfy`, `maubot`, `baibot`,
`fetchery-bot`, `music-bot`, and bridges) stays stopped until unlocked
(`./eigenmatrix secrets unlock && ./eigenmatrix up`).

Install `contrib/unraid/start-at-boot.sh` to run `eigenmatrix boot` at boot
([security.md](security.md#starting-at-boot-or-saying-that-it-waits)):

- **With User Scripts:** schedule `/mnt/user/appdata/eigenmatrix/contrib/unraid/start-at-boot.sh`
  to run **At Startup of Array**.
- **Without User Scripts:** append to `/boot/config/go`:

      ( until [ -x /mnt/user/appdata/eigenmatrix/contrib/unraid/start-at-boot.sh ]; do sleep 10; done
        /mnt/user/appdata/eigenmatrix/contrib/unraid/start-at-boot.sh ) >/dev/null 2>&1 &

The script unlocks and starts the stack unattended when the key is available,
waits for readiness, logs to syslog (`eigenmatrix`), and sends Unraid
notifications if a passphrase/key is required (`Matrix server waiting for its
key`), if Synapse is slow to answer, or if any service fails to become ready.
Set `SECRETS_LOCKED_COMMAND` in `config.env` to trigger an external alert as
well.

### Encrypted array and pools

Encrypted secrets protect `SECRETS_DIR`; protecting PostgreSQL data, media, and
bridge databases against physical disk theft requires Unraid's encrypted array
or pool devices
([security.md](security.md#two-layers-the-secrets-store-and-disk-encryption)).
`./eigenmatrix doctor` inspects the `dm-crypt` device stack behind every disk
and pool holding `DATA_DIR`, `MEDIA_DIR`, `SECRETS_DIR`, and `BACKUP_DIR`—so
encrypt every disk/pool a share's mover may touch.

## Reverse proxy on the same server

### A proxy in a container: the shared network

Set `PROXY_NETWORK` and `PROXY_CONTAINER` in `config.env` so `up` creates the
bridge network (never Unraid's macvlan `br0`) and attaches your proxy container
automatically without restarting it
([reverse-proxy.md](reverse-proxy.md#the-shared-network-proxy_network)):

    PROXY_NETWORK=proxynet
    PROXY_CONTAINER=<proxy container name from the Docker tab>

**Keep the network attached across proxy updates:**

- Under **Settings -> Docker**, set **Preserve user defined networks** to
  **Yes** so Unraid does not drop `proxynet` on reboot.
- In your proxy container's Unraid template (**Edit -> Additional Networks**),
  select `proxynet` after running `./eigenmatrix up` once, so template edits
  and container updates keep the attachment.
- Alternatively, schedule `./eigenmatrix proxy-attach` in User Scripts (for
  example `*/5 * * * *`; it is a silent no-op while already attached).

### Without it

Point your proxy at the Unraid server's LAN IP and the ports configured in
`config.env` with `BIND_ADDRESS=0.0.0.0`
([reverse-proxy.md](reverse-proxy.md#nginx-proxy-manager)). Set `PROXY_TRUSTED`
to the proxy IP if `doctor` warns that `edge` does not trust it, and consider
`PROXY_TLS=true` if you want encryption on that hop.

## Calls: the bundled relay on Unraid

Bundled coturn (`ENABLE_COTURN=true`) runs with host networking (`matrix-coturn-1`
on the Docker tab) and needs no Unraid template ([turn.md](turn.md)).

- **Port 3478 conflicts:** Nextcloud AIO Talk uses port `3478`. Check with
  `ss -lntu | grep 3478` and set `COTURN_PORT=3479` if taken.
- **Dynamic DNS:** use `COTURN_EXTERNAL_IP=detect` (default) or point it at an
  existing DDNS hostname (`COTURN_EXTERNAL_IP=turn.example.com`).

### If you already run coturn from Community Applications

Bundled coturn's default media range (`49160-49459`) overlaps typical Community
Applications ranges (`49152-65535`). Either:

- **Share your existing relay:** leave `ENABLE_COTURN=false` and configure
  `TURN_URIS` and `./eigenmatrix secrets set TURN_SHARED_SECRET`
  ([turn.md](turn.md#using-a-relay-you-already-run)).
- **Run both side by side:** give bundled coturn non-overlapping ports
  (for example `COTURN_PORT=3579`, `COTURN_RELAY_PORTS=40000-40299`) and
  forward both on your router.
- **Switch to bundled coturn:** stop the Community Applications container,
  remove `TURN_URIS`/`TURN_SHARED_SECRET`, set `ENABLE_COTURN=true`, and update
  your router's UDP media port forward to match `COTURN_RELAY_PORTS`.

### Running coturn from Community Applications

If you prefer running coturn as a standalone Community Applications container
instead of `ENABLE_COTURN=true`, use **Host** networking, pre-create
`turnserver.conf` before starting the container, avoid port `3478` if another
app uses it, and wire it into `config.env` following
[turn.md](turn.md#using-a-relay-you-already-run).

## Backups

Always back up with `./eigenmatrix backup` so PostgreSQL dumps, secrets,
`versions.lock`, and configs match in a single restorable archive
([backups.md](backups.md)).

### What the plugin does on its defaults

Left unconfigured, Unraid's **Appdata Backup** plugin stops and tars each
`matrix-*` container individually—stopping PostgreSQL under a running Synapse,
capturing mismatched timestamps, and omitting `SECRETS_DIR`, `config.env`, and
`versions.lock`. Its archives cannot be restored with `eigenmatrix restore`.
(Its "Auto-Update" log note for template-less containers is harmless; only
`eigenmatrix update` changes stack versions.)

### Recommended: the plugin runs `eigenmatrix backup`

`contrib/unraid/appdata-backup-hook.sh` integrates directly with Appdata Backup
so the plugin skips `matrix-*` containers (`pre-container-backup` exits `2`)
and invokes `./eigenmatrix backup` once per run into `<backup set>/matrix/`:

1. Open **Settings -> Appdata Backup -> Custom scripts**.
2. Set both **Pre-backup script** and **Pre-container-backup script** to
   `/mnt/user/appdata/eigenmatrix/contrib/unraid/appdata-backup-hook.sh` (if you
   already have a pre-container-backup script, end it with
   `exec /mnt/user/appdata/eigenmatrix/contrib/unraid/appdata-backup-hook.sh "$@"`).
3. Optionally set **Update container after backup?** to **No** for each
   `matrix-*` container to keep logs clean, then save.
4. Confirm with `./eigenmatrix doctor`, which reads the plugin configuration
   and verifies both hook slots.

Set `BACKUP_COORDINATED=true` in `config.env` if you want the hook to take
coordinated snapshots. On failure (or exit `3` when a stopped service does not
recover), the hook sends an Unraid notification. To restore, pass the
`matrix-backup-*.tar.gz[.age]` archive inside the plugin's backup set directly
to `./eigenmatrix restore` (do not use the plugin's Restore tab).

Note: the pre-backup hook does not fire under Backup type **Flash only**
(`doctor` flags this), and one hook serves one `config.env` (schedule
additional servers via User Scripts below).

### Alternative: `eigenmatrix backup` on a schedule of its own

Set **Skip? = Yes** for all `matrix-*` containers in Appdata Backup (or use the
pre-container hook only), set `BACKUP_DIR` and `BACKUP_KEEP` in `config.env`,
and run `/mnt/user/appdata/eigenmatrix/eigenmatrix backup` on a User Scripts
schedule ([backups.md](backups.md#on-a-schedule)). Do not group `matrix-*`
containers in Appdata Backup—grouped tarballs still omit `SECRETS_DIR`,
`config.env`, and `versions.lock` and cannot be restored with
`eigenmatrix restore`.

### Encrypted backups

Run `./eigenmatrix backup-key create` once ([backups.md](backups.md#encrypted-backups))
so every archive—including Appdata Backup hook sets—is encrypted with `age`.
Never store the backup private key in `/root` (RAM), `/mnt/user/appdata`, the
backup share, or `/boot` (often included in flash backups). Keep it off-host,
or on a dedicated unbacked-up share (`--save /mnt/user/keys/matrix-backup-key.txt`)
with an off-host copy.

## Virtual machines are not required

Eigenmatrix runs as plain Docker containers and does not require hardware
virtualization or a VM.
