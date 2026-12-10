# Updating

Nothing in the stack changes version by itself. Versions change only when you
run `eigenmatrix update`, `eigenmatrix client update`, or change a pinned
version in `config.env` / `integrations.env` and run `eigenmatrix up`. This
page explains the three layers you update, how versions are chosen, what goes
down during an update, how to roll back, and how to move the bundled PostgreSQL
to a new major version. Keep the stack updated: a federating server should get
security releases promptly.

## The three layers to update

Operators update three separate layers independently:

| Layer | How you update it | What it changes | Expected downtime |
|---|---|---|---|
| **1. Host OS & Docker** | Your OS package manager (`apt`, `dnf`, Unraid OS) and Docker Engine updates | Kernel, host packages, Docker daemon, reverse proxy | Only if Docker restarts or the host reboots (if secrets are encrypted on disk, unlock after reboot with `eigenmatrix secrets unlock` or `up`) |
| **2. Eigenmatrix release** | `./eigenmatrix self-update` (or `(umask 022 && git pull)`), `./eigenmatrix upgrade-check`, `./eigenmatrix up` | The `eigenmatrix` script, static TUI binaries, `release.json`, and `components.lock` | Zero for `self-update` and `upgrade-check`; `up` restarts only services whose rendered config changed and never alters existing `versions.lock` entries |
| **3. Container images & bundles** | `./eigenmatrix update --check`, `./eigenmatrix update --plan`, `./eigenmatrix update` (or `./eigenmatrix client update [<name>]` for web clients only) | Container images in `versions.lock` (Synapse, PostgreSQL minor, MAS, bridges, web clients, ecosystem services, Valkey) and the pinned Commet Web static bundle | Brief downtime during the pre-update coordinated backup and container recreate (zero Synapse downtime for `client update`) |

## How versions are chosen

For each component (Synapse, all enabled web clients, PostgreSQL, the
lookup-file web server, Valkey when workers are enabled, the TURN relay, the
two call services, the webhook service, the sign-in service with `AUTH=mas`,
ecosystem services, and each bridge) the image comes from the first of these
that exists:

1. An image set in `config.env`, for example `SYNAPSE_IMAGE=...` (for
   bridges and webhooks: in `integrations.env`, see below).
2. A version set there, for example `SYNAPSE_VERSION=v1.166.0`.
3. The entry recorded in `DATA_DIR/versions.lock`.
4. Under `UPDATE_CHANNEL=release` (the default): the entry in
   `components.lock` (the set of components this release of `eigenmatrix` was
   tested with). Under `UPDATE_CHANNEL=latest` (or if a component is missing
   from `components.lock`): the newest release from the floating tag, looked
   up in the registry and recorded in `versions.lock`.

Step 4 records the image by its digest (`@sha256:...`), not by a floating tag
alone, so restarts and `up` keep running exactly the same build. To see what
is in use and where each choice came from:

    ./eigenmatrix versions

The `SOURCE` column distinguishes pinned settings (`config.env` /
`integrations.env`), `components.lock (release 1.0.0)`, `versions.lock
(recorded)` (an entry recorded in `versions.lock` that differs from the
current `components.lock`), and `latest (looked up)`.

PostgreSQL is tracked within one major version only, `POSTGRES_MAJOR`
(default 17): `components.lock` carries entries per supported major
(`postgres.17`, `postgres.18`), so `update` picks up 17.x releases but never
moves to 18. See
[Moving PostgreSQL to a new major version](#moving-postgresql-to-a-new-major-version).

### Update channels (`UPDATE_CHANNEL`)

- `UPDATE_CHANNEL=release` (default): unpinned components come from
  `components.lock`, shipped with `eigenmatrix`. `update --check` compares
  `versions.lock` against `components.lock` completely offline (no registry
  lookups). `update` moves unpinned components to `components.lock` and never
  downgrades a component whose recorded version is ahead of the manifest (it
  keeps that entry and prints `<component>: ahead of this release; kept until
  a release catches up`).
- `UPDATE_CHANNEL=latest`: unpinned components follow upstream floating tags
  (`latest`, `17-alpine`, `1-alpine`), looked up directly in the registries.

## Pinning

Set a version in `config.env` to keep a component where it is:

    SYNAPSE_VERSION=v1.166.0
    ELEMENT_VERSION=v1.12.36

or name an image outright (a mirror, a fork, a digest):

    SYNAPSE_IMAGE=registry.example.com/synapse:custom

Bridges, the webhook service, and ecosystem bots are pinned the same way, next
to their other settings in `integrations.env` (`BRIDGE_WHATSAPP_VERSION=<version tag>`,
`WEBHOOKS_VERSION=<version tag>`, `FETCHERY_BOT_VERSION=<version tag>`,
`MUSIC_BOT_VERSION=<version tag>`, or `..._IMAGE`). Under
`UPDATE_CHANNEL=release`, `fetchery-bot` (`git.mert.in/hickoryandcherry/fetchery-matrix`)
and `music-bot` (`git.mert.in/hickoryandcherry/matrix-music-bot`) follow their
digest-pinned entries in `components.lock` and participate in standard
`update --check`, `update --plan`, `update`, and `rollback`.

A pinned component is never touched by `update` or `rollback`. To change it,
edit the value and run `./eigenmatrix up`. To let `update` manage it again,
remove the line and run `./eigenmatrix update`.

## Checking for updates

    ./eigenmatrix update --check

For each component this shows the version recorded in `versions.lock`, the
target version (`components.lock` under `UPDATE_CHANNEL=release`, or the
newest upstream release under `UPDATE_CHANNEL=latest`), and one of:

| Status | Meaning |
|---|---|
| `up to date` | the recorded image matches the release manifest (or the newest upstream build under `latest`) |
| `update available` | a newer release is waiting; `update` applies it |
| `ahead of this release; kept until a release catches up` | under `UPDATE_CHANNEL=release`, the recorded image is ahead of `components.lock` (or cannot be shown older), so `update` keeps it |
| `pinned in config.env` (or `integrations.env`) | `update` leaves it alone; the target release is shown for information |
| `not recorded yet` | nothing is recorded; the next `up` records it |
| `not checked` | under `latest`, the registry refused because of its rate limit; try again later |
| `could not look up` | under `latest`, the registry did not answer; nothing is known |

It changes nothing: not `versions.lock`, not the running containers. Under
`UPDATE_CHANNEL=release` it makes no network requests. With `--exit-code`, it
exits 10 when an update is waiting, 1 on error (a missing manifest or a
failed lookup), and 0 otherwise; `--json` prints one JSON document. Without
`--exit-code`, it exits 0 even when some components could not be checked, and
says so.

Under `UPDATE_CHANNEL=latest`, how it asks: a HEAD request to the registry for the tag's manifest returns
its digest without downloading anything; Docker Hub does not count such
requests as pulls (it still refuses them once the limit is used up). If
that does not work (for example a registry that needs a login), it uses
`docker buildx imagetools inspect`, which reads only the manifest with
docker's own login. Without buildx it falls back to pulling the tag, which
downloads the image but still changes nothing else; it does not pull when
the registry has refused because of its rate limit. Readable
versions come from the images' version labels (Synapse, Element), the
versions their images record (PostgreSQL, nginx), or the release tag in
`components.lock`; images with none of those are shown by the start of their
digest.

Behind an HTTPS proxy: the HEAD requests are made with `curl`, which follows
the usual `https_proxy` setting of the shell you run `eigenmatrix` in. Pulls
are made by the Docker daemon, which uses its own proxy settings.

Docker Hub limits anonymous pulls per address, and a busy host can use them
up. If the check or an update says the registry refused with "too many
requests", wait and try again later, or log in with `docker login`. `update`
only pulls an image when it is not on the host already.

## Previewing impact (`update --plan`)

Before applying an update, preview the exact blast radius without changing
files, pulling images, or stopping any container:

    ./eigenmatrix update --plan
    ./eigenmatrix update --plan --json

`update --plan` reports:

- every component that has an update waiting (current vs target version);
- every container that will be recreated;
- every service that the pre-update coordinated backup will briefly stop;
- whether downtime is expected and why; and
- per-component rollback safety (`warn-forward-db` for `synapse`, `mas`, and
  `bridge-*`, vs `safe` for other components; note that `maubot` also uses
  PostgreSQL and may run schema migrations).

In the TUI, tab `8` (**Updates**) displays `upgrade-check`, `update --check`,
and `update --plan` side by side before you confirm `[U]`
([tui.md](tui.md#server-control-center-10-tabs)).

## Updating

    ./eigenmatrix update

When at least one unpinned component has a newer version, `update` runs through
these stages in order:

1. **Resolve and validate (zero downtime):** resolves target versions for all
   unpinned components (from `components.lock` under `UPDATE_CHANNEL=release`,
   preserving any component already ahead of the manifest, or from upstream
   registries under `UPDATE_CHANNEL=latest`). If `custom/synapse.yaml` exists,
   the target Synapse image validates it; each enabled bridge builds and
   validates its config with its target image and `custom/bridges/<name>.yaml`.
   If nothing is newer, `update` stops here (exits `0`, takes no backup, stops
   nothing). If any validation fails or the command is interrupted,
   `versions.lock` is restored untouched.
2. **Coordinated pre-update backup (brief full homeserver pause):** prints what
   will change and takes a coordinated backup (`eigenmatrix backup --coordinated`,
   regardless of `BACKUP_COORDINATED`) unless `--no-backup` is passed. It stops
   bridges, Hookshot, ecosystem services and bots (`draupnir`, `ntfy`, `maubot`,
   `baibot`, `fetchery-bot`, `music-bot`), all running Synapse workers, main
   `synapse`, `mas` (when `AUTH=mas`), and persistent managed `valkey` (when
   `VALKEY_PERSISTENCE` is `rdb` or `aof`) while dumping PostgreSQL and staging
   non-media state, then restarts them before streaming media
   ([backups.md](backups.md#live-or-coordinated)). If the backup fails or a
   stopped service does not come back ready, nothing is updated.
3. **Save lock and recreate changed containers:** copies the prior lock file to
   `DATA_DIR/versions.lock.previous` and applies the new versions. Only
   containers whose image or rendered config changed are recreated:
   - **Synapse & workers:** `valkey` (when managed) starts before Synapse; main
     `synapse` starts first, runs any database schema migrations, and is waited
     on until healthy and answering `/_matrix/client/versions` (up to
     `HEALTH_TIMEOUT` seconds, default `600`, failing fast on crash loops).
     Workers reconnect once main `synapse` is healthy ([workers.md](workers.md)).
   - **MAS (`AUTH=mas`):** brief sign-in pause while `mas` recreates and runs
     any migrations; existing valid tokens resume once healthy.
   - **Bridges & ecosystem services (`maubot`, `draupnir`, `ntfy`, `sygnal`,
     `baibot`, `fetchery-bot`, `music-bot`, `hookshot`):** recreated
     independently; bridges must remain up for at least 10 seconds to catch
     immediate crash loops.
   - **Stateless services (all 8 web clients, `edge`, `wellknown`, `coturn`,
     `livekit`, `lk-jwt`, `rtc-proxy`):** recreate in seconds (active voice or
     video calls drop only if `coturn` or `livekit` itself updates).
4. **Health gate, schema check, and `last-good` snapshot:** waits up to 90
   seconds beyond Synapse for all remaining services to report ready.
   - On success (exit `0`), saves a new `last-good` snapshot in `SECRETS_DIR`,
     checks Synapse's `schema_compat_version` to tell you immediately whether
     in-place `rollback` remains possible (or requires restoring the pre-update
     backup), prints the new versions, and finishes with
     `==> the update is applied and every service is ready`.
   - If any service is not ready, prints `not ready (<service>): ...` with its
     log command, names `eigenmatrix rollback`, leaves `versions.lock.previous`
     and the backup intact, and exits `3` (it never rolls back automatically).

## Updating or rolling back individual web clients

Web clients are stateless, so you can update or roll back one client (or all
enabled clients) without touching Synapse, PostgreSQL, MAS, or bridges, and
with zero homeserver downtime ([clients.md](clients.md#updating-and-rolling-back-clients)):

    ./eigenmatrix client update [name]
    ./eigenmatrix client rollback [name]

For Commet Web (`ENABLE_COMMET=true`), `client update commet` downloads and
verifies the SHA-256 pinned tarball from `release.json`, and `client rollback
commet` swaps the atomic `current` / `previous` bundle symlink back to the
previous version.

## Rolling back

    ./eigenmatrix rollback

puts `versions.lock.previous` back and applies it, with the same checks
and exit codes as `update`. The two files are swapped, so running
`rollback` a second time returns to the newer versions. Pinned components keep their pinned
version either way; `rollback` names them and lists only the components
that really change. A component recorded after the update (for example a
bridge switched on since) is not in `versions.lock.previous`; it keeps the
version it has, so `rollback` never needs to look anything up.
With a `custom/synapse.yaml`, the Synapse it would go back to checks the
configuration with it first, and each bridge it changes (every bridge that
is switched on is built) is built with the image it goes back to, as
`update` does; refused, nothing changes.

### Last-known-working states (`last-good`)

After every successful `up`, `update` or `rollback` (exit 0, all required
services ready), `eigenmatrix` saves a snapshot inside `SECRETS_DIR/last-good`
whenever `versions.lock`, `config.env`, `integrations.env` or the tool version
changed, keeping up to three generations (`last-good`, `last-good.1`,
`last-good.2`, mode 700, files mode 600). Each snapshot holds `versions.lock`,
redacted `config.env` + keyed `config.hash`, optional redacted
`integrations.env` + keyed `integrations.hash`, `tool` (version and commit) and
`when` (UTC timestamp). Because they live inside `SECRETS_DIR` and store
redacted settings alongside keyed digests, they are encrypted with the secrets
store when encryption is enabled, included in backups, and never write
`config.env` secrets to disk.

To roll back to a saved working state:

    ./eigenmatrix rollback --to last-good
    ./eigenmatrix rollback --to last-good.1
    ./eigenmatrix rollback --to last-good.2

This restores `versions.lock` from that snapshot (with the same Synapse schema
compatibility check unless `--force`) and prints a redacted diff between the
snapshot's settings and your current `config.env` and `integrations.env`. It
never overwrites your settings files; apply any settings changes you want by
hand and run `./eigenmatrix up`.

**The limit: Synapse cannot always go back.** A new Synapse release may
change the database schema when it first starts, and Synapse does not
support downgrading across such changes. Synapse records in the database the
oldest schema version that can still read it (`schema_compat_version`), and
an older Synapse refuses to start when that is newer than what it knows.

`rollback` reads both numbers before changing anything:

- If the older Synapse can still read the database, it says so and goes
  ahead.
- If it cannot, it stops and changes nothing. Going back then means
  restoring the backup `update` took (`eigenmatrix restore <archive> --force`,
  see [backups.md](backups.md)), which also brings back the old
  `versions.lock` and loses whatever happened on the server since then. `rollback --force` tries anyway; expect
  Synapse to refuse to start.
- If it cannot tell (for example the database is not reachable), it warns
  and goes ahead; the health check then reports whether Synapse started.

This works the same with an external database (`DATABASE=external`).

`update` runs the same check right after a successful update, so you know at
once whether a rollback would still work.

Other components:

- **All 8 web clients, the lookup-file server, `edge`, in-memory `valkey`,
  `sygnal`, the TURN relay, and the call services** keep no persistent database
  and go back freely.
- **Hookshot, `ntfy`, `draupnir`, `baibot`, `fetchery-bot`, `music-bot`, and
  persistent `valkey` (`VALKEY_PERSISTENCE` set to `rdb` or `aof`)** keep local
  state under `DATA_DIR/`; an older release may not accept what a newer one
  wrote, so check `./eigenmatrix logs <service>` after rolling back.
- **The sign-in service (`AUTH=mas`)** applies forward-only database
  migrations when a newer release starts, and `rollback` warns automatically
  when it goes back; if an older release refuses to start on the migrated
  database, restore the pre-update backup and check `./eigenmatrix logs mas`.
- **Maubot (`ENABLE_MAUBOT=true`)** also uses its own PostgreSQL database and
  may apply schema migrations on upgrade (`rollback` does not emit an automatic
  warning for it); inspect `./eigenmatrix logs maubot` after downgrading and
  restore the pre-update backup if the older release refuses the database.
- **PostgreSQL** only moves within one major version, which shares the same
  data format. `eigenmatrix` refuses to start a PostgreSQL whose major version
  differs from the one that made the database files.
- **Bridges** keep their own databases and, like Synapse, may refuse to start
  on a database a newer version has changed. `rollback` warns when a bridge
  goes back; check `./eigenmatrix logs bridge-<name>` afterwards.

## What restarts when

`up`, `update` and `rollback` start a service again exactly when its image,
its compose settings or a file it reads at start changed, and leave
everything else running. A second `up` with nothing changed restarts
nothing. Run `./eigenmatrix config plan` (or `./eigenmatrix up --plan`, with
optional `--diff` or `--json`) to preview which services would restart,
update, be created or be removed before running `up`
([customizing.md](customizing.md#checking-showing-and-explaining)). The files
each service reads at start:

| Service | Restarted (recreated) when one of these changes |
|---|---|
| `synapse` | `homeserver.yaml` (with `custom/synapse.yaml` merged in), `log.config`, and its files in the secrets folder: `signing.key`, its own secrets, the database password file, the TURN secret, and every registration in `secrets/appservices/` (each bridge's, the webhook service's, the call service's, double puppeting's: a change of `BRIDGE_DOUBLE_PUPPET_USERS` restarts the homeserver alone); with `AUTH=mas` the secret it shares with the sign-in service, and `MAS_HOST`, which is in `homeserver.yaml` because the homeserver reads the sign-in service's address only when it starts; with `AUTH=synapse`, the sign-in settings it reads (`PASSWORDS`, all `OIDC_*` settings including `OIDC_BACKCHANNEL_LOGOUT`, and emergency access) and the provider's client secret ([authentication.md](authentication.md)); while it sends email, the email settings and the mail server's password (`synapse_email.yaml`, [email.md](email.md)); with `EXTRA_CA_FILE`, that file and its list of authorities ([security.md](security.md#your-own-certificate-authority)) |
| `element` | `element/config.json`, made from `MATRIX_SERVER_NAME`, `MATRIX_HOMESERVER_HOST`, every `ELEMENT_` setting (`ELEMENT_BRAND`, `ELEMENT_THEME`, `ELEMENT_SERVER_CHOICE`, `ELEMENT_PERMALINK_PREFIX`, `ELEMENT_ROOM_DIRECTORY_SERVERS`, `ELEMENT_INTEGRATIONS`, `ELEMENT_JITSI_DOMAIN`, `ELEMENT_LOGO`, `ELEMENT_BACKGROUND` and the pictures they name), `custom/element.json`, `ENABLE_CALLS`, `ENABLE_WELLKNOWN`, and `AUTH`, `REGISTRATION`, `PASSWORDS` and `SMTP_HOST` where they show or hide "Create account", "Forgot password?" or the email addresses ([clients.md](clients.md#element-web)). The other files of `custom/element-assets` restart nothing: they are served as they are asked for |
| `wellknown` | `wellknown/default.conf` (the lookup files themselves are read on every request) |
| `coturn` | `coturn/turnserver.conf`, `coturn/run.sh` and its secret |
| `livekit`, `rtc-proxy` | `calls/livekit.yaml` and the key file, `calls/rtc-proxy.conf` |
| `lk-jwt` | the key file and the call service's registration |
| `hookshot` | `hookshot/config.yml`, its registration and its key in the secrets folder |
| `mas` | `mas/config.yaml` and its files in the secrets folder (with `AUTH=mas`; the provider's settings and client secret restart only this one, the `SMTP_` settings and the mail server's password too), and with `EXTRA_CA_FILE` that file and its list of authorities |
| `edge` | `edge/edge.conf` (your web ports, `PROXY_NETWORK`, `PROXY_TRUSTED`, the services and web clients switched on, worker routing, `AUTH`, `MAX_UPLOAD_SIZE`), `edge/start.sh`, and with `PROXY_TLS` its certificate, key and authority |
| `valkey`, `synapse-worker-*`, `synapse-client-*`, `synapse-federation-reader-*`, `synapse-federation-sender` / `synapse-federation-sender-*`, `synapse-event-persister-*`, `synapse-media-worker`, `synapse-appservice-worker`, `synapse-background-worker` | `SYNAPSE_TOPOLOGY`, per-role worker counts, `SYNAPSE_STREAM_WRITERS_MODE`, `SYNAPSE_DB_CP_MIN`/`MAX`, container resource limits, `REDIS_*` / `VALKEY_*` settings, `homeserver.yaml`, worker YAML files, `SECRETS_DIR/valkey.conf`, or `SECRETS_DIR/synapse_worker_secret` ([workers.md](workers.md)) |
| `hydrogen`, `cinny`, `sable`, `schildichat`, `fluffychat`, `commet`, `wizardchat` | that client's `DATA_DIR/clients/<name>/config.json`, `custom/<name>.json`, or (for Commet) the active static bundle ([clients.md](clients.md)) |
| `draupnir`, `sygnal`, `ntfy`, `maubot`, `baibot`, `fetchery-bot`, `music-bot` | that service's rendered config or environment in `DATA_DIR/` or `SECRETS_DIR/`, or its secret/override files ([ecosystem.md](ecosystem.md)) |
| `bridge-<name>` | its `config.yaml`, built from the settings eigenmatrix manages (its `BRIDGE_<NAME>_USERS`, `_ADMINS`, `_RELAY` and `_HISTORY`, `BRIDGE_ADMIN`, and double puppeting switched on or off), its image's example config and `custom/bridges/<name>.yaml` (see [bridges/README.md](bridges/README.md#what-the-tool-manages)), and its registration |

So a registration whose content changes, with the same file name, restarts
the homeserver once: for example new webhook or call tokens (after you
remove their files from the secrets folder, `up` makes new ones), a bridge set up again
under the same name, or a bridge setting that is in its registration (the
bridge's address or ephemeral events, for example), whose registration `up`
makes again with the same tokens; that restarts the bridge as well (see
[Settings that are in the registration](bridges/README.md#settings-that-are-in-the-registration)).
Adding or removing a bridge restarts the homeserver once too.

Once means once per `up`, however many of these come together (a bridge
added and a homeserver setting changed, say, or webhooks switched on and a
bridge added): everything the homeserver reads at start (its own config, the
webhook and call registrations, the registrations of bridges added, changed
or switched off in that run) is in place before the one `docker compose up`
that starts or recreates containers. New bridges are set up before it too:
that needs their image and the database server (started on its own if it is
not running yet), not the homeserver. A bridge's own files are only ever
written while it is stopped.

After every `up` eigenmatrix checks that the homeserver accepts the token of
every registration on disk, and that every bridge answers it (an appservice
ping); it says which one if not, instead of leaving a service whose
requests are refused. For a bridge whose registration was made or changed
in that `up`, no answer, or a homeserver that does not accept the bridge's
bot as one of its users, makes `up` fail.

## On a schedule

There is no separate update script: scheduling is one `eigenmatrix` command in
cron (or, on Unraid, in the User Scripts plugin). Use the full path to
`eigenmatrix`; the examples assume the tool is in `/opt/eigenmatrix`. Put
`EIGENMATRIX_CONFIG=/path/to/config.env` in front of the command if the config
file is not next to the script.

### Be told when something is newer (recommended)

`update --check` changes nothing, so it is safe to run unattended. With
`--exit-code`, it exits `10` when an update is waiting, `1` on error (a missing
manifest or failed lookup), and `0` when everything is up to date (never `3`).
Without `--exit-code`, it exits `0` even when updates are waiting and reports
them on stdout.

Weekly, to a log file:

    # Mondays at 06:30
    30 6 * * 1  /opt/eigenmatrix/eigenmatrix update --check >> /var/log/matrix-update-check.log 2>&1

To be told only when there is something to do, check for exit code `10` so cron
mails you the report only when updates are waiting (or when exit code `1`
indicates a check error):

    30 6 * * 1  out="$(/opt/eigenmatrix/eigenmatrix update --check --exit-code 2>&1)"; rc=$?; [ "$rc" -ne 0 ] && echo "$out"

On Unraid, as a User Scripts script with a weekly schedule, sending an Unraid
notification when exit code `10` is returned:

    #!/bin/bash
    out="$(/mnt/user/appdata/eigenmatrix/eigenmatrix update --check --exit-code 2>&1)"
    rc=$?
    if [ "$rc" -eq 10 ]; then
      /usr/local/emhttp/webGui/scripts/notify -e "eigenmatrix" -i normal \
        -s "Matrix: updates available" \
        -d "$(echo "$out" | grep 'update(s) available')" \
        -m "$out"
    elif [ "$rc" -ne 0 ]; then
      /usr/local/emhttp/webGui/scripts/notify -e "eigenmatrix" -i warning \
        -s "Matrix: update check failed (exit $rc)" \
        -m "$out"
    fi

Then apply the update yourself, when you have a few minutes to look at the
result: `./eigenmatrix update`.

### Update automatically

    # Sundays at 04:10
    10 4 * * 0  /opt/eigenmatrix/eigenmatrix update >> /var/log/matrix-update.log 2>&1

`update` is built to run unattended: it takes a backup before it applies
anything and updates nothing if the backup fails, changes nothing (and
takes no backup) when nothing is newer, waits
for every service to come back when it applied something, and exits
non-zero with the reason if anything is wrong, so cron's mail or a log
watcher can catch it: 1 when the update itself failed (the backup, a
lookup, docker compose; the reason on a line `error: ...`), 3 when it
applied the new versions but a service is not ready (each on a line
`not ready (<service>): ...`), 0 when everything is ready. With nothing
newer it checks no service: a service that is down then goes unnoticed
until `status` (exit 3) or the next update that applies something. What
it does not do is undo a bad update by itself: when a service does not
come back it names `eigenmatrix rollback`, and someone has to run that.
For a server other people rely on, the notification above plus a manual
`update` is the safer habit. Set `BACKUP_KEEP` so that unattended backups
do not fill the disk (see [backups.md](backups.md)).

A scheduled job does not see the proxy settings of your login shell. Behind
an HTTPS proxy, set `https_proxy` in the crontab or the script.

On Unraid, nothing else updates these containers. The Docker tab's
"Update" and the Appdata Backup plugin's "Update containers after backup?"
go through Unraid's own template mechanism, which does not apply to Compose
stacks. The versions in `versions.lock` change only through
`eigenmatrix update`, `eigenmatrix client update`, and `eigenmatrix rollback`.
See [unraid.md](unraid.md#what-the-plugin-does-on-its-defaults).

### Updating Eigenmatrix itself

The commands above update the server's components (Synapse, Element, the
bridges and so on), not this tool. To see which version of the tool you
run:

    ./eigenmatrix version

It prints the version (for example `eigenmatrix 1.0.0`) and, in a git
checkout, the commit, with `+changes` when a tracked file differs from it.
`--version` does the same, and `status` and `doctor` show the same line
first. A backup records the version and the commit in its `manifest.txt`.

To get a newer `eigenmatrix`:

    cd /opt/eigenmatrix
    ./eigenmatrix self-update
    ./eigenmatrix upgrade-check
    ./eigenmatrix update --plan
    ./eigenmatrix up
    ./eigenmatrix update

`self-update` fetches from `origin` and fast-forwards the checkout under
`umask 022`, removes any group/other write bits (`chmod -R go-w`) so root
shells with umask `0000` (such as Unraid) never leave world-writable files
behind, verifies `bin/SHA256SUMS`, and preserves untracked operator files
(`config.env`, `integrations.env`, `custom/`, `.config-backups/`). Pass
`--reset` (`./eigenmatrix self-update --reset`) if upstream history was
rebased or squashed. You can also run `(umask 022 && git pull && chmod -R go-w .)`
directly.

`upgrade-check` verifies `release.json` against `DATA_DIR/.eigenmatrix-version`,
schema versions and `POSTGRES_MAJOR` without changing anything, and refuses
downgrades or incompatible jumps. `update --plan` shows which components would
update, which services restart or stop during the pre-update coordinated
backup, and rollback safety without modifying files, pulling images or taking
a backup. Both support `--json` (see [monitoring.md](monitoring.md)).

(The umask keeps the files git writes from becoming writable by every
user, which a root shell with umask `0000`, as some systems give root,
would do. Without it, a mutating `eigenmatrix` command run as root (such as
`./eigenmatrix up`) takes that write access away again and says so, while
read-only commands (`./eigenmatrix` TUI, `status`, `doctor`) refuse until you
tighten permissions with `chmod -R go-w .` or run `./eigenmatrix up`; see
[security.md](security.md#the-checkout-and-the-settings-files).)

Updating the tool (`git pull`) and running `up` never changes entries already
recorded in `versions.lock`: `up` applies only what the tool itself renders
differently, restarting only the services that change (see
[What restarts when](#what-restarts-when)). When `SYNAPSE_TOPOLOGY` names a
built-in preset, `config.env` records `SYNAPSE_TOPOLOGY_REVISION` from
`topologies.json`; `eigenmatrix topology status` and `config plan` surface
any preset revision differences before you apply them so a tool update never
surprises you with silent worker-count changes. Running `eigenmatrix update`
afterwards moves unpinned components to the new release's `components.lock`.
Do this by hand, not on a schedule.

## Moving PostgreSQL to a new major version

Applies to `DATABASE=bundled` only. With an external database, upgrade it
the way you normally upgrade that server.

PostgreSQL cannot open data files made by another major version, so moving
from, say, 17 to 18 means dumping the databases with the old version and
restoring them into a new, empty one. `eigenmatrix` will not start the wrong
version by accident: if `POSTGRES_MAJOR` does not match the database files,
`up` stops and points here.

The steps below use the default `COMPOSE_PROJECT=matrix` and
`DATA_DIR=./data`; replace them with your own values. `$DC` stands for the
compose command for the stack (the compose file names the database password
file in the secrets folder, so it needs nothing from the environment):

    DC="docker compose -p matrix -f ./data/compose.yaml"

Plan for some minutes of downtime: the homeserver is stopped from step 2 to
step 7.

**1. Check where you are.** The major version that made the files:

    cat ./data/postgres/pgdata/PG_VERSION

and make sure the homeserver is healthy (`./eigenmatrix status`).

**2. Back up, and stop everything except the database.**

    ./eigenmatrix backup
    ./eigenmatrix down
    $DC up -d --wait postgres

**3. Dump the roles and every database** (one role and one database for
the homeserver, the sign-in service, Maubot, and each PostgreSQL-backed bridge;
see [database.md](database.md#one-role-per-part)), with the old version still
running:

    mkdir -m 700 pg-upgrade
    $DC exec -T postgres pg_dumpall -U postgres --roles-only > pg-upgrade/roles.sql
    for db in $($DC exec -T postgres psql -U postgres -d postgres -tAc \
        "SELECT datname FROM pg_database WHERE NOT datistemplate AND datname <> 'postgres'"); do
      $DC exec -T postgres pg_dump -U postgres -Fc "$db" > "pg-upgrade/$db.dump"
    done
    ls -l pg-upgrade

Each file should be well above zero bytes. The folder is yours alone: the
dumps hold everything in the databases, and `roles.sql` the roles'
passwords (as PostgreSQL keeps them, hashed). Step 8 deletes it.

**4. Stop the old database and move its files aside** (keep them until you
are sure; they are your way back):

    ./eigenmatrix down
    mv ./data/postgres ./data/postgres-old

**5. Choose the new major version.** In `config.env`:

    POSTGRES_MAJOR=18

(If you set `POSTGRES_IMAGE`, change it to an image of the new major too.)
Then let `eigenmatrix` look up that release and write the new compose file,
without starting anything:

    ./eigenmatrix render

**6. Start the new, empty database and restore into it:**

    $DC up -d --wait postgres
    { echo '\set ON_ERROR_STOP on'; grep -v 'ROLE postgres' pg-upgrade/roles.sql; } \
      | $DC exec -T postgres psql -U postgres -d postgres -q && echo "restored the roles"
    for f in pg-upgrade/*.dump; do
      $DC exec -T postgres pg_restore -U postgres -d postgres --create --clean --if-exists --exit-on-error < "$f" \
        && echo "restored $f"
    done

Every line should say `restored`. The roles come first, with their
passwords, all but the administrator's (`postgres`, which the new server has
already). `--create` recreates each database with the same settings (UTF8,
`C` locale), owner and access as the original.

**7. Start everything and check:**

    ./eigenmatrix up
    ./eigenmatrix versions       # postgres now shows 18.x
    cat ./data/postgres/pgdata/PG_VERSION

Sign in with a client and look at a room with history.

**8. Clean up** once you are satisfied:

    rm -r ./data/postgres-old pg-upgrade

**Going back** before step 8, if something is wrong:

    ./eigenmatrix down
    rm -r ./data/postgres
    mv ./data/postgres-old ./data/postgres
    # set POSTGRES_MAJOR (and POSTGRES_IMAGE, if set) back in config.env
    ./eigenmatrix up

`eigenmatrix rollback` does not undo this procedure: it only switches image
versions, and database files cannot be turned back into the old format. If
the lock file it returns to names a PostgreSQL of another major version than
`POSTGRES_MAJOR` and the database files, `eigenmatrix` looks up the right one
instead, and it never starts PostgreSQL on files from another major version.
