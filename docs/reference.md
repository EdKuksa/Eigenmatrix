# Commands and settings

Every command and every setting, made from `eigenmatrix` itself by
`test/make-reference.sh`: the commands from its help text, the settings
from its settings table. Do not edit this page by hand; the settings check
(`test/check-settings.sh`) fails when it differs from what the script
prints. The quickstart files `config.example.env` and
`integrations.example.env` list the everyday settings; this page and
`./eigenmatrix settings` list every setting, and topic pages explain how
they work together.

## Commands

    Usage: eigenmatrix <command> [args]

config.env describes the server; the optional integrations.env next to it
switches on bridges and webhooks. Run 'setup' for a new install, or edit
them and run 'up'.

### Setup

See [setup.md](setup.md).

| Command | What it does |
|---|---|
| `tui [--build] [--no-mouse]` | Launch the interactive terminal interface for guided setup, bridge configuration and live server control (also launched when 'eigenmatrix' is run with no arguments on an interactive terminal; --build: compile from source into .tools/; --no-mouse: keyboard only) |
| `setup [--allow-volatile]` | Interactive first-run assistant: asks for server identity, hostnames, durable storage, reverse proxy layout, sign-in, backup encryption and optional features, writes a minimal config.env (600), runs preflight and prints DNS and proxy next steps without starting anything (--allow-volatile: accept an in-memory DATA_DIR) |
| `preflight [--allow-volatile]` | Read-only host and configuration check: host tools, Docker Engine and Compose versions, architecture, RUN_UID and setpriv, config validity, durable storage and free space, planned ports, and advisory DNS checks; writes nothing and starts no container |

### Running

| Command | What it does |
|---|---|
| `up` | Make the running stack match config.env and integrations.env: first-time setup, configuration changes, adding or removing bridges and webhooks |
| `up --plan [--diff] [--json]` | Preview what 'up' would change and which services would restart, update, be created or be removed, without writing any file or touching any container (same as 'config plan'; see [customizing.md](customizing.md)) |
| `up --reregister <bridge>` | The same, and confirm a change of that bridge's registration that leaves users or data behind (its id, bot or user names; see [bridges/README.md](bridges/README.md)) |
| `up --confirm-encryption-off <bridge\|all>` | The same, and confirm turning encryption off on that bridge (or all bridges), which stops it working in already-encrypted rooms (see [bridges/README.md](bridges/README.md)) |
| `up --take-over` | The same, and replace the containers of another folder's server with the same COMPOSE_PROJECT (at a terminal 'up' asks instead). While they run, most other commands refuse, and the ones that only read say whose server they show (see [setup.md](setup.md)) |
| `up --replace-lost <what> [--yes]` | The same, and make anew a lost key of a server with data, when there is no backup to put it back from: signing-key, sign-in-keys or webhooks-key. Says what is lost and asks first (--yes: without asking); see [troubleshooting.md](troubleshooting.md) |
| `down` | Stop the stack (data is kept) |
| `restart [service]` | Restart everything, or one service |
| `status [--json] [--stats]` | Show containers and basic health checks, including the TURN relay if it is on; exit 3 when a service is not running or not healthy. --json: one JSON document for monitoring (see [monitoring.md](monitoring.md)). --stats: include live per-container CPU, memory, uptime and storage breakdown (see [admin.md](admin.md)) |
| `logs [service]` | Follow logs |

### Versions

| Command | What it does |
|---|---|
| `versions` | Show which version of each component is in use and why |
| `update [--no-backup] [--force-space]` | Move unpinned components to components.lock (under UPDATE_CHANNEL=release, never downgrading components ahead of the release) or look up newer releases (UPDATE_CHANNEL=latest); if anything changes, take a coordinated backup, record, apply and check readiness (--force-space: as for backup) |
| `update --check [--exit-code] [--json]` | Report which components have an update waiting, without changing anything (offline under UPDATE_CHANNEL=release). --exit-code: exit 10 when an update is waiting, 1 on error; --json: one JSON document |
| `update --plan [--json]` | Read-only pre-update impact report: shows which components would update, which services restart or stop during the pre-update coordinated backup, rollback safety and upgrade compatibility without modifying files, pulling images or taking a backup |
| `self-update [--reset]` | Update this Eigenmatrix git checkout safely under umask 022 (git fetch + fast-forward pull + chmod go-w, preserving config.env, integrations.env, custom/ and .config-backups/). Pass --reset when upstream history was rebased or squashed |
| `upgrade-check [--json]` | Read-only release compatibility check: validates release.json against DATA_DIR/.eigenmatrix-version, schema versions and POSTGRES_MAJOR; exits 1 on downgrade or incompatible state |
| `rollback [--to last-good\|last-good.1\|last-good.2] [--force]` | Go back to the versions from before the last update, or to a saved last-good state (shows a redacted settings diff without overwriting config.env or integrations.env) |

### Media

See [storage.md](storage.md).

| Command | What it does |
|---|---|
| `media` | Where the media is, how much there is (uploaded here, copies of other servers' media, link previews), the disk it is on, how long copies are kept, and old copies a move left or a restore set aside |
| `media move [--delete-old] [--force-space] [--accept-target]` | After MEDIA_DIR was changed in config.env: stop the homeserver, copy the media there and compare, switch to it, start again. The old copy is kept, marked as old, unless --delete-old (or asked at a terminal), once the homeserver is ready. Cut short, run it again (--accept-target: take the copy as it is when it differs, after it was shown how) |
| `media adopt [--yes] [--old-lost]` | Take what you copied into MEDIA_DIR yourself as the media, after showing what the old place has that it lacks (asks first): marks it, marks the old place as an old copy, starts the server. The old place must be readable (its disk mounted), unless --old-lost |
| `media delete-old [<folder>] [--yes]` | Delete an old copy a move left (asks first; --yes: without asking) |
| `media delete-old --set-aside [--yes]` | Delete what restores set aside in the media folders |
| `media purge-remote <days>` | Delete the copies of other servers' media that nobody here opened for that many days, once (see REMOTE_MEDIA_KEEP_DAYS for doing it all the time) |
| `media list --user <user> \| --room <room_id> [--limit <n>] [--json]` | List media uploaded by a user or referenced in a room (see [admin.md](admin.md)) |
| `media quarantine <server>/<media_id> \| --room <room_id> \| --user <user>` | Quarantine one media item, or all media of a room or user, blocking downloads |
| `media unquarantine <server>/<media_id>` | Remove quarantine from a media item |
| `media protect\|unprotect <media_id>` | Mark or unmark local media as protected from quarantine |
| `media delete <server>/<media_id> [--yes]` | Permanently delete one media item via the Synapse admin API (asks first; --yes without a terminal) |

### Backups

| Command | What it does |
|---|---|
| `backup [--no-media] [--output DIR] [--coordinated\|--live] [--force-space]` | Write one archive with the databases, keys, secrets, bridges and media (into BACKUP_DIR unless --output); encrypted once a backup key exists (see backup-key). --coordinated stops the homeserver, the sign-in service, bridges and webhooks while it is taken, so that its parts are of one moment; --live stops none of them (the default unless BACKUP_COORDINATED=true). Refused when the disks are too full for it, before anything stops; --force-space goes ahead all the same |
| `backup encrypt <archive>...` | Encrypt archives made before encryption was on, and delete the readable originals |
| `backup verify [archive] [--identity FILE\|-] [--secrets-identity FILE\|-] [--drill] [--force-space]` | Check that an archive is intact (and decrypts with the key, when encrypted) without changing the server. --drill also restores every database dump into an isolated scratch PostgreSQL container, checks table counts, signing key and media count, and starts a scratch homeserver with federation and bridges off to check /health (see [backups.md](backups.md)) |
| `restore <archive> [--force] [--take-over] [--force-space] [--identity FILE\|-] [--secrets-identity FILE\|-]` | Rebuild the server in DATA_DIR (and MEDIA_DIR) from an archive and start it. --force sets an existing DATA_DIR (and the media in MEDIA_DIR) aside first; --force-space as for backup; --take-over is as for up; an encrypted archive needs its private key (--identity, BACKUP_IDENTITY, the secrets key, or pasted at the terminal); encrypted secrets theirs (see secrets) |
| `backup-key` | Show whether backups are encrypted, to which keys, and when a key was last shown to open one |
| `backup-key create [--save FILE] [--add\|--replace] [--pq]` | Make a backup key: from the next backup on, archives are encrypted to it. The private key is shown once (or written to FILE); store it away from this server |
| `backup-key add <public key>` | Also encrypt to a key made elsewhere (age1...) |
| `backup-key check [--identity FILE] [archive]` | Prove a key opens the newest encrypted archive (all of it), without restoring |
| `backup-key off` | Stop encrypting backups |

### Secrets

See [security.md](security.md).

| Command | What it does |
|---|---|
| `secrets` | Show whether the secrets are kept encrypted on disk, whether they are open, and which key opens them |
| `secrets enable --save FILE [--passphrase] \| --identity FILE \| --command CMD` | Keep them encrypted on disk from now on, opened into memory only while the server runs; the key: a new one in FILE (optionally behind a passphrase), a key file, or one a command prints (a password manager) |
| `secrets unlock [--identity FILE\|-] [--no-prompt]` | Open them into memory (after a reboot); --no-prompt asks for nothing and exits 75 when the key needs a person (a passphrase, a missing key file, ...) |
| `secrets lock` | Stop the server and close them |
| `secrets save` | Write what changed in the folder in memory to the encrypted store now (status and doctor say when it has changes the store does not) |
| `secrets rotate --save FILE [--passphrase] \| --identity FILE \| --command CMD` | Encrypt them to a new key instead |
| `secrets add-key <public key>` | Also encrypt them to a key kept elsewhere (age1...) |
| `secrets off` | Back to readable files on disk |
| `secrets set <NAME>` | Keep an external secret (such as DB_ADMIN_PASSWORD, TURN_SHARED_SECRET, OIDC_CLIENT_SECRET, SMTP_PASSWORD, REDIS_PASSWORD, AI_BOT_API_KEY, bot tokens, or database passwords; see [security.md#secret-settings](security.md#secret-settings)) in the secrets folder instead of a settings file (asked for, or read from standard input); starts again what uses it |
| `secrets move [<NAME>...]` | Move those the settings files hold there, unchanged |
| `secrets unset <NAME>` | Remove one from the secrets folder |
| `secrets renew --list` | List the generated secrets active on this server that can be renewed, and the identity/encryption keys that are never renewed |
| `secrets renew <NAME>...` | Regenerate one or more generated secrets, apply them with 'up', and prove each old credential is refused by its running service (exits non-zero if any proof fails) |
| `boot [--locked-command CMD]` | For a boot script: open them without a person and start the server; when that cannot be done, run SECRETS_LOCKED_COMMAND (and CMD) once per boot and exit 75. Not kept encrypted: only waits for the services Docker starts |

### Accounts

See [users.md](users.md).

| Command | What it does |
|---|---|
| `user list [--all]` | Accounts: admin, state, type, last seen |
| `user show <name>` | One account: state, admin, email addresses, its link to the sign-in provider |
| `user add <name> [--admin] [--generate]` | Create an account (prompts for a password, or --generate makes one up and shows it once) |
| `user password <name> [--generate] [--keep-sessions]` | Set a new password; signs out every device |
| `user lock\|unlock <name>` | Stop or allow signing in (everything is kept) |
| `user suspend\|unsuspend <name>` | Read-only: may sign in and read, not send or join |
| `user devices <name> [--json]` | List devices of an account (see [admin.md](admin.md)) |
| `user logout-device <name> <device_id>` | Sign out one device of an account |
| `user logout-all <name> [--yes]` | Sign out every device of an account (asks first; --yes without a terminal) |
| `user deactivate <name> [--erase] [--yes]` | Close an account (asks first); for good, but with AUTH=mas, where reactivate opens it again |
| `user reactivate <name>` | Open a deactivated account again (AUTH=mas) |
| `user admin <name> on\|off` | Grant or remove server admin rights |
| `user email <name> [<address> \| --remove <address>]` | List its email addresses, or add one (counted as confirmed: where a password reset goes) or remove one |
| `user link <name> <subject>` | Sign in to it through the sign-in provider (OIDC_ISSUER) as the person with that subject (the provider's id for them) |
| `user link --from-file <file>` | The same for many: one "<name> <subject>" per line, all checked first, none made if one is wrong |
| `user unlink <name>` | Remove its link to the provider |
| `user unlink --all [--yes]` | Remove every account's link (another provider) |
| `user sign-out <name>` | End every session of the account |
| `user offboard <name> [--deactivate [--erase]] [--dry-run] [--yes]` | Log out of enabled bridges, end Matrix sessions, lock (or deactivate) the account, drop double puppeting and print a per-area summary |
| `invite create [--uses N] [--expires DAYS\|never]` | A sign-up code (needs REGISTRATION=invite) |
| `invite list` | Invite codes and their use |
| `invite revoke <code>` | Withdraw a code |
| `invite revoke --all-unused` | Withdraw every code that can still be used |

### Sign-in

See [authentication.md](authentication.md).

| Command | What it does |
|---|---|
| `auth` | Who signs people in, the sign-in provider and the addresses to register at it, whether passwords sign in |
| `auth emergency on\|off` | The way back in when the provider cannot be reached (PASSWORDS=false): on lets passwords sign in until off (then: user password <admin>); off lists the sessions opened meanwhile |
| `auth issuer-moved [--yes]` | OIDC_ISSUER is the same provider at a new address: the accounts keep their links (AUTH=synapse) |

### Sign-in through the Matrix Authentication Service (AUTH=mas; see [authentication.md](authentication.md))

| Command | What it does |
|---|---|
| `mas` | Show how this server signs people in, and where a move to the sign-in service stands |
| `mas check` | Whether a server on Synapse's own sign-in can move to the sign-in service, and what would carry over (a trial of the move into a scratch database) |
| `mas migrate [--dry-run] [--no-backup]` | Move its accounts, passwords and sessions there and switch AUTH=mas: a backup first, the homeserver stopped for the copy, checked after. --dry-run copies into a scratch database only |
| `mas revert` | Back to Synapse's own sign-in, while the sign-in service has not been used since the move |

### Email (SMTP_HOST; see [email.md](email.md))

| Command | What it does |
|---|---|
| `email` | Show how the server sends email, and who sends which (the homeserver, the sign-in service) |
| `email password [--remove]` | Keep the mail server's password (SMTP_USER's) in the secrets folder (asked for, or read from standard input); starts again what uses it |
| `email test <address>` | Send one message to <address> through the mail server, as the server would; no stack needed |

### An external database server (DATABASE=external; see [database.md](database.md))

| Command | What it does |
|---|---|
| `db sql [--with-verifiers]` | Print the SQL that makes each part's role and database there, for an administrator of yours (without DB_ADMIN_USER they are yours to make); with --with-verifiers also the lines that set their passwords, as verifiers (never the passwords themselves), and the markers that tell eigenmatrix they are this server's |
| `db adopt [--yes]` | Mark the roles and databases of this server's names there that carry no marker as its own (after a list, and a typed confirmation), so that 'up' uses them; refused for a role that may do more than log in to its own database |

### Between the reverse proxy and the stack (PROXY_CONTAINER, PROXY_TLS; see [reverse-proxy.md](reverse-proxy.md))

| Command | What it does |
|---|---|
| `proxy-attach` | Make PROXY_NETWORK if it is missing and connect the reverse proxy's container to it if it is not on it (as 'up' does); silent when all is in place. Exit 0: it was on it; 2: connected now; 1: could not |
| `proxy recipe <npm\|caddy\|nginx\|traefik> [--output FILE]` | Print (or write) a ready-to-paste external reverse proxy configuration populated from your live config.env and integrations.env |
| `proxy-tls` | Show the stack's certificate authority and certificate: until when, for which names |
| `proxy-tls ca` | Print the authority's certificate, which the reverse proxy verifies the stack with |
| `proxy-tls renew [--new-ca]` | Make a new certificate now (with --new-ca also a new authority, which the proxy must be given) and apply it as 'up' does |

### Web clients

| Command | What it does |
|---|---|
| `client list [--json]` | List all 8 supported web clients with enabled, installed, running, healthy, host, port, proxy target, version and image status |
| `client enable <name> [--host <subdomain>] [--port <port>]` | Validate unique subdomain and port and enable the web client in config.env without starting it |
| `client install <name> [--host <subdomain>] [--port <port>]` | Validate unique subdomain and port, enable the web client in config.env, apply via 'up' and print DNS and reverse proxy targets |
| `client disable <name>` | Disable the web client in config.env and remove its container and edge route while keeping its host setting and files |
| `client uninstall <name> [--purge] [--yes]` | Disable and remove the web client container and edge route; --purge also removes its DATA_DIR files and unsets its config.env entries |
| `client configure <name> [--host <subdomain>] [--port <port>]` | Show the web client's configuration and proxy target, or update its host/port and apply if running |
| `client update [<name>]` | Update one or all enabled web clients to the latest pinned or channel build while preserving rollback state |
| `client rollback [<name>]` | Roll back one or all enabled web clients to their previous recorded version or Commet bundle |

### Synapse worker topology

See [workers.md](workers.md).

| Command | What it does |
|---|---|
| `topology list [--json]` | List all built-in Synapse worker topology presets and any saved custom topologies |
| `topology status [--json]` | Show configured vs running topology, drift, per-worker live status and restart counts, replication, PostgreSQL connections, Redis health, and advisory alerts |
| `topology recommend [options] [--json]` | Detect cgroup-aware host CPU/RAM and recommend a workload-appropriate Synapse worker topology (--users, --active-users, --devices-per-user, --federation, --large-rooms, --bridges, --bridge-backfill, --media, --preference) |
| `recommend [options] [--json]` | Probe host CPU, RAM, disk, and OS and recommend a complete auto-configured stack (engine plus hardware-tuned topology) for auto, synapse, tuwunel, or continuwuity (--homeserver, --users, --federation, --bridges, --calls, --mas, --media, --preference) |
| `topology set <preset\|custom\|custom:<name>> [options] [--dry-run]` | Validate and atomically update topology settings in config.env without restarting containers (--client, --generic, --fed-reader, --fed-sender, --event-persister, --media, --appservice, --background, --redis, --mem-limit, --main-mem-limit, --cpus, --cp-max, --stream-writers) |
| `topology details [--json]` | Show a read-only, secret-redacted view of derived worker services, ports, instance_map, stream_writers, Redis dependency, and database pool |
| `topology save-custom <name>` | Save the currently resolved worker topology as a named custom topology under DATA_DIR/topologies/ |
| `topology delete-custom <name>` | Delete a saved named custom topology from DATA_DIR/topologies/ |

### Redis / Valkey bus

See [workers.md](workers.md).

| Command | What it does |
|---|---|
| `redis status [--json]` | Show effective Redis mode, dependents, settings, retained data status, and live health metrics |
| `redis check [--json]` | Validate Redis DNS, TCP, TLS, auth, version, non-cluster mode, DB, and Pub/Sub from the container network (read-only; never modifies keys) |
| `redis purge-data [--yes]` | Delete retained DATA_DIR/valkey after disabling or migrating away from managed Valkey |

### Administration

| Command | What it does |
|---|---|
| `bridge list` | Show running and available bridges, and who may use each |
| `bridge show <name>` | Show who may use a bridge, its admins, relay mode, history, double puppeting and encryption, as set and as in its config now, and its custom file |
| `bridge health [--json]` | Check live container health, registration validity, Synapse appservice ping, and encryption for every enabled bridge and matrix-hookshot |
| `bridge double-puppet allow <ID>` | Let double puppeting act for an account again that 'user lock' or 'user deactivate' took out of it (checked first; the homeserver restarts) |
| `bridge double-puppet remove <ID>` | Take an account out of double puppeting at once (only the homeserver restarts; checked after) |
| `bridge double-puppet rotate [--sign-out]` | A new token for double puppeting; --sign-out also ends every session of the listed accounts |
| `doctor [--json]` | Check DNS, the lookup files, federation, the TURN relay, calls and webhooks through their public names, how the reverse proxy reaches the stack, which custom files are in effect, admin access for the account commands, the last backup and whether backups are encrypted, and whether the data, the backups and swap are on encrypted storage, and the data and the backups on storage that survives a reboot (on Unraid also the Appdata Backup plugin's settings). --json: one JSON document, each check with a stable id |
| `diagnose [--output FILE] [--anonymize] [--keep-ids]` | Write one archive (600) to attach to a report of a problem: versions, the host, status, doctor, the settings and configuration, the last lines of each service's log; secrets, tokens, addresses and user names replaced (--keep-ids keeps addresses and user names, --anonymize also replaces the server's names). Read it before you share it ([troubleshooting.md](troubleshooting.md)) |
| `troubleshoot [--json]` | Run bounded DNS, federation, TLS certificate and recent container error probes (secrets masked; works even before 'up' for DNS and certificates; see [admin.md](admin.md)) |

### Moderation & Operations

See [admin.md](admin.md).

| Command | What it does |
|---|---|
| `room list [--search <q>] [--limit <n>] [--json]` | List rooms on this server (with optional search filter) |
| `room show <room_id> [--json]` | Show room details, members and block status |
| `room join <room_id> <user>` | Join a local user to a room |
| `room make-admin <room_id> <user>` | Grant room admin (power level 100) to a local user |
| `room block\|unblock <room_id>` | Block or unblock a room |
| `room delete <room_id> [--purge] [--block] [--yes]` | Delete a room via the Synapse admin API (asks first; --yes without a terminal) |
| `report list [--limit <n>] [--json]` | List user-submitted abuse and event reports |
| `report show <report_id> [--json]` | Show full details of one event report |
| `report delete <report_id> [--yes]` | Delete an event report (asks first; --yes without a terminal) |
| `federation list [--limit <n>] [--json]` | List remote federation destinations and retry state |
| `federation show <destination> [--json]` | Show federation state for one remote server |
| `federation reset <destination>` | Reset federation retry backoff for a remote server |
| `stats [--json]` | Show aggregated user, room, media and federation counts |

### Custom files (custom/ next to config.env; see [customizing.md](customizing.md))

| Command | What it does |
|---|---|
| `config check` | Merge and check custom/synapse.yaml, custom/element.json and custom/element-assets as 'up' would, Synapse's own check included, writing nothing; exit 1 when one is refused |
| `config plan [--diff] [--json]` | Render into a private temporary directory and report what 'up' would change and which services would restart, update, be created or be removed, without writing any file or touching any container. --diff: show redacted unified diffs of changed configuration files; --json: one JSON document (see [customizing.md](customizing.md)) |
| `config show synapse\|element\|<bridge>\|webhooks [--generated-only]` | Print a service's rendered configuration as it was written (secrets hidden); on standard error, whether a custom file changed since. --generated-only: what eigenmatrix generates from the settings, without the custom file |
| `config explain synapse\|element\|<bridge> <key>` | Say where the value of a key comes from: a setting, eigenmatrix itself, a custom file and its line, or the program's own default. A key is written as in eigenmatrix_remove: a.b.c, or a JSON list of its parts |
| `config state [--json]` | Show redacted configuration state (file paths, existence, initialisation, secrets lock state and redacted settings values); works before config.env exists |

### Other

| Command | What it does |
|---|---|
| `init` | Generate secrets, keys and configuration without starting |
| `render` | Re-generate configuration without applying it |
| `settings [--json]` | List every setting config.env and integrations.env may hold, with its file, kind of value, default and description (--json: schema-1 JSON with bridge capabilities) |
| `version [--json]` | Show this tool's version, and the commit of its git checkout (+changes when a tracked file differs from it); also --version. --json: schema-1 JSON with release metadata and installed version (works without config.env) |

Set EIGENMATRIX_CONFIG to use a config file other than ./config.env, and
EIGENMATRIX_INTEGRATIONS for an integrations file other than integrations.env
in the same folder as the config file.

Exit codes of up, update, rollback, restore, restart, boot and status, and
of the commands that end by starting the stack with up (proxy-tls renew,
secrets enable, off, set, move and unset, email password): 0 when every
service the settings switch on is ready; 1 when the command failed (a
refusal, a docker compose error); 3 when it did its work but a service is
not ready, each named on a line 'not ready (<service>): ...', or (up, boot)
eigenmatrix's internal account cannot be used (an error line says why). boot also
exits 75 (waits for a person) and 76 (the homeserver not answering yet),
secrets unlock --no-prompt 75. mas migrate and mas revert exit 3 too when
the move or the way back is done but another service is not ready.
status --json and doctor --json exit as they do without --json. update
--check never exits 3: it exits 0, or with --exit-code 10 when an update is
waiting and 1 when a lookup failed and none is waiting.

## Settings

Each setting goes in one of the two settings files
([concepts.md](concepts.md#the-two-settings-files)): `server` means
`config.env` only, `integrations` means `integrations.env` only. A value
must be of the setting's kind (below), whatever else is switched on, and one
line of plain text (no line break, tab or other control character).
`BRIDGE_<NAME>` stands for one
setting per bridge, the bridge's name in capitals: `BRIDGE_WHATSAPP`,
`BRIDGE_SIGNAL_VERSION`. Settings marked *(advanced)* are accepted and checked
like any other, but left out of the short quickstart `config.example.env` and
`integrations.example.env`. `./eigenmatrix settings` prints the same table,
with the bridge rows written out.

### Identity

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `HOMESERVER` | server | synapse\|tuwunel\|continuwuity | `synapse` | Matrix homeserver engine: synapse (Python/PostgreSQL with workers and MAS), tuwunel (Rust/RocksDB), or continuwuity (Rust/RocksDB). Permanent after first start. |
| `TUWUNEL_IMAGE` | server | image |  | Override the full Tuwunel container image reference when HOMESERVER=tuwunel. *(advanced)* |
| `CONTINUWUITY_IMAGE` | server | image |  | Override the full Continuwuity container image reference when HOMESERVER=continuwuity. *(advanced)* |
| `MATRIX_SERVER_NAME` | server | servername |  | Matrix server name used in user IDs (cannot be changed after first start). |
| `MATRIX_HOMESERVER_HOST` | server | host |  | Public hostname where the Synapse homeserver answers. |
| `ELEMENT_HOST` | server | host |  | Public hostname for the Element Web client. |
| `ALLOW_EXAMPLE_DOMAIN` | server | bool | `false` | Allow example.com domain names (used by tests; skips the placeholder guard). *(hidden; not in examples)* |

### What to run

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `ENABLE_ELEMENT` | server | bool | `true` | Run the bundled Element Web client. |
| `ENABLE_WELLKNOWN` | server | bool | `true` | Serve /.well-known/matrix/server and /client lookup files. |
| `ENABLE_FEDERATION` | server | bool | `true` | Allow federation with other Matrix servers. |
| `TRUSTED_KEY_SERVER` | server | servername | `matrix.org` | Trusted key server Synapse asks for remote signing keys. *(advanced)* |
| `REGISTRATION` | server | closed\|invite | `closed` | Account sign-up policy: closed (admin adds users) or invite (invite codes). |
| `EIGENMATRIX_ADMIN_USER` | server | localpart | `eigenmatrix-admin` | Localpart of the internal admin account eigenmatrix uses for Synapse admin API calls. *(advanced)* |

### Sign-in: Synapse itself, or the Matrix Authentication Service (MAS)

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `AUTH` | server | synapse\|mas | `synapse` | Sign-in backend: synapse (built-in) or mas (Matrix Authentication Service). |
| `MAS_HOST` | server | host |  | Public hostname for the Matrix Authentication Service when AUTH=mas. |
| `MAS_PORT` | server | port | `8085` | Local port published for MAS behind your reverse proxy. *(advanced)* |
| `PASSWORDS` | server | bool | `true` | Allow password sign-in (false requires an OIDC provider). *(advanced)* |
| `OIDC_ISSUER` | server | url |  | OpenID Connect issuer URL for external single sign-on. |
| `OIDC_NAME` | server | text |  | Display label shown on the sign-in button for the OIDC provider. *(advanced)* |
| `OIDC_CLIENT_ID` | server | text |  | Client ID registered for this server at the OIDC provider. |
| `OIDC_AUTH_METHOD` | server | client_secret_basic\|client_secret_post\|none | `client_secret_basic` | How the OIDC client secret is sent to the provider (client_secret_basic, client_secret_post, or none). *(advanced)* |
| `OIDC_SCOPES` | server | scopes | `openid,profile,email` | Comma-separated OIDC scopes requested at sign-in. *(advanced)* |
| `OIDC_DISCOVERY` | server | oidc\|insecure | `oidc` | OIDC metadata validation mode: oidc (strict HTTPS) or insecure (private network). *(advanced)* |
| `OIDC_LOCALPART_CLAIM` | server | claim | `preferred_username` | OIDC claim mapped to the Matrix username (none to omit). *(advanced)* |
| `OIDC_DISPLAYNAME_CLAIM` | server | claim | `name` | OIDC claim mapped to the account display name (none to omit). *(advanced)* |
| `OIDC_EMAIL_CLAIM` | server | claim | `email` | OIDC claim mapped to the account email address (none to omit). *(advanced)* |
| `OIDC_SIGNUP` | server | existing\|anyone | `existing` | Whether first OIDC sign-in creates an account: existing only or anyone. *(advanced)* |
| `OIDC_ON_CONFLICT` | server | fail\|add\|replace\|set | `fail` | How MAS handles an OIDC username matching an existing account (fail, add, replace, or set). *(advanced)* |
| `OIDC_BACKCHANNEL_LOGOUT` | server | do_nothing\|logout_browser_only\|logout_all | `do_nothing` | Back-channel logout behavior when the OIDC provider signs a user out. *(advanced)* |

### Where things live

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `DATA_DIR` | server | path | `./data` | Directory holding all server state: database, media, and generated configuration. |
| `MEDIA_DIR` | server | path |  | Separate directory outside DATA_DIR for the Synapse media store (must exist beforehand). *(advanced)* |
| `SECRETS_DIR` | server | path |  | Directory holding generated secrets and keys (defaults to DATA_DIR/secrets). *(advanced)* |
| `SECRETS_IDENTITY` | server | path |  | Path to the age private key file that unlocks encrypted secrets at boot. *(advanced)* |
| `SECRETS_IDENTITY_COMMAND` | server | text |  | Command that prints the age private key to unlock encrypted secrets at boot. *(advanced)* |
| `SECRETS_IDENTITY_TIMEOUT` | server | count | `60` | Timeout in seconds for SECRETS_IDENTITY_COMMAND. *(advanced)* |
| `SECRETS_LOCKED_COMMAND` | server | text |  | Notification command run once per boot when encrypted secrets cannot unlock automatically. *(advanced)* |
| `SECRETS_LOCKED_TIMEOUT` | server | count | `60` | Timeout in seconds for SECRETS_LOCKED_COMMAND. *(advanced)* |
| `BACKUP_DIR` | server | path | `./backups` | Directory where eigenmatrix backup writes archives. |
| `BACKUP_KEEP` | server | count |  | Number of newest backup archives to keep (empty keeps all). |
| `BACKUP_MAX_AGE_DAYS` | server | days | `8` | Days before doctor warns that the last backup is stale (0 disables the check). *(advanced)* |
| `BACKUP_COORDINATED` | server | bool | `false` | Stop services during backup for a point-in-time archive instead of live backup. *(advanced)* |
| `DISK_WARN_PERCENT` | server | percent | `15` | Free disk space or inode percentage below which doctor warns (0 disables). *(advanced)* |
| `DISK_FAIL_PERCENT` | server | percent | `5` | Free disk space or inode percentage below which doctor fails (0 disables). *(advanced)* |
| `BACKUP_ENCRYPT_TO` | server | recipients |  | Space-separated age public keys or recipients file path for encrypted backups. *(advanced)* |
| `BACKUP_IDENTITY` | server | path |  | Path to an age private key file on this host for verifying and restoring encrypted backups. *(advanced)* |
| `RUN_UID` | server | id |  | Unprivileged user ID that containers run as (must not be 0). |
| `RUN_GID` | server | id |  | Unprivileged group ID that containers run as. |
| `BIND_SELINUX_LABEL` | server | off\|shared | `off` | Apply shared SELinux container labels (:z and chcon) to bind mounts and secrets. *(advanced)* |

### Database

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `DATABASE` | server | bundled\|external | `bundled` | PostgreSQL mode: bundled container or external server. *(advanced)* |
| `DB_HOST` | server | dbhost |  | Hostname or IP of the external PostgreSQL server reachable from containers. *(advanced)* |
| `DB_PORT` | server | port | `5432` | TCP port of the external PostgreSQL server. *(advanced)* |
| `DB_ADMIN_USER` | server | text |  | External PostgreSQL role used to create per-service roles and databases. *(advanced)* |
| `DB_ADMIN_PASSWORD` | server | secret |  | Password for DB_ADMIN_USER (or keep in the secrets folder via secrets set). *(advanced)* |
| `DB_ADMIN_DATABASE` | server | text | `postgres` | Database name DB_ADMIN_USER connects to when running admin queries. *(advanced)* |
| `DB_SSLMODE` | server | disable\|require\|verify-ca\|verify-full |  | TLS verification mode for external PostgreSQL (defaults to disable on private networks, verify-full otherwise). *(advanced)* |
| `DB_SSL_CA` | server | path |  | Path to a PEM CA certificate for verifying the external PostgreSQL server. *(advanced)* |
| `DB_NAME` | server | text | `synapse` | Base database name on external PostgreSQL (prefixes MAS and bridge databases). *(advanced)* |

### Network & Reverse Proxy

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `PROXY_MODE` | server | external\|bundled | `external` | Reverse proxy mode: external (bring your own NPM, Caddy, nginx, or Traefik) or bundled (built-in Traefik v3 with automatic ACME HTTPS). |
| `PROXY_ACME_EMAIL` | server | text |  | Contact email for ACME / Lets Encrypt certificates when PROXY_MODE=bundled. |
| `PROXY_ACME_CHALLENGE` | server | http\|tls\|dns | `http` | ACME challenge when PROXY_MODE=bundled: http (port 80), tls (TLS-ALPN-01 on port 443), or dns (Lego DNS-01 provider). |
| `PROXY_ACME_DNS_PROVIDER` | server | text |  | Lego DNS-01 provider code when PROXY_ACME_CHALLENGE=dns (such as cloudflare, route53, duckdns, porkbun, or hetzner). |
| `PROXY_HTTP_PORT` | server | port | `80` | Public host HTTP port published by bundled Traefik v3 (use a custom port such as 18080 on Unraid if port 80 is in use). |
| `PROXY_HTTPS_PORT` | server | port | `443` | Public host HTTPS port published by bundled Traefik v3 (use a custom port such as 18443 on Unraid if port 443 is in use). |
| `PROXY_TRUSTED_PROXIES` | server | cidrlist |  | Comma-separated upstream CDN or load-balancer CIDRs trusted by bundled Traefik v3 for forwarded headers. *(advanced)* |
| `TRAEFIK_IMAGE` | server | image |  | Override the full bundled Traefik v3 container image reference. *(advanced)* |
| `BIND_ADDRESS` | server | ipv4 | `127.0.0.1` | Host IPv4 address where web ports bind (127.0.0.1 for a local reverse proxy). |
| `SYNAPSE_PORT` | server | port | `8008` | Local port forwarding to the Synapse homeserver. |
| `ELEMENT_PORT` | server | port | `8080` | Local port forwarding to the Element Web client. |
| `WELLKNOWN_PORT` | server | port | `8081` | Local port forwarding to the /.well-known/matrix/* server. |
| `PROXY_NETWORK` | server | dockernet |  | Existing Docker network shared with a containerized reverse proxy (skips publishing web ports). |
| `PROXY_CONTAINER` | server | container |  | Name of the reverse proxy container to attach automatically to PROXY_NETWORK. |
| `PROXY_TLS` | server | bool | `false` | Serve HTTPS with a stack-managed certificate between the reverse proxy and the edge container. |
| `PROXY_TLS_NAMES` | server | tlsnames |  | Comma-separated hostnames or IPs added to the PROXY_TLS certificate. *(advanced)* |
| `PROXY_TRUSTED` | server | cidrlist |  | Comma-separated proxy IP addresses or CIDRs trusted for X-Forwarded-For. *(advanced)* |
| `NETWORK_SUBNET` | server | subnet |  | Private IPv4 CIDR (/16 to /28) for the internal Docker network. *(advanced)* |
| `EXTRA_CA_FILE` | server | path |  | Path to a PEM file of extra certificate authorities trusted by Synapse and MAS. *(advanced)* |
| `MAX_UPLOAD_SIZE` | server | size | `50M` | Maximum file upload size accepted by Synapse and the edge proxy. |

### What the homeserver does for the people on it

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `PRESENCE` | server | bool | `true` | Show users as online, idle, or offline. *(advanced)* |
| `ROOM_DIRECTORY_PUBLIC` | server | bool | `false` | Allow reading the public room directory without signing in or over federation. *(advanced)* |
| `PROFILES_PUBLIC` | server | bool | `true` | Allow anyone to look up user display names and avatars (false limits lookups to local users sharing a room). *(advanced)* |
| `URL_PREVIEWS` | server | bool | `false` | Fetch posted URLs on the server to generate link previews (blocks private addresses). *(advanced)* |
| `REMOTE_MEDIA_KEEP_DAYS` | server | count |  | Days to keep unopened remote media copies (empty keeps them indefinitely). *(advanced)* |

### Synapse workers (optional single-host scaling; [workers.md](workers.md))

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `SYNAPSE_TOPOLOGY` | server | topology | `standard` | Synapse worker topology preset (standard, lightweight, client, federation, media, bridge, balanced, high-throughput, custom, or custom:<name>). *(advanced)* |
| `SYNAPSE_TOPOLOGY_REVISION` | server | text |  | Pinned topologies.json registry revision last applied for a preset. *(advanced)* |
| `SYNAPSE_WORKERS` | server | workers | `0` | Number of Synapse generic_worker containers (0 to 8) load-balanced by edge for client sync, client requests, and incoming federation. *(advanced)* |
| `SYNAPSE_CLIENT_WORKERS` | server | workers | `0` | Number of dedicated client/sync worker containers (0 to 8, synapse-client-1..N; mutually exclusive with SYNAPSE_WORKERS). *(advanced)* |
| `SYNAPSE_FEDERATION_READERS` | server | workers4 | `0` | Number of dedicated inbound federation reader worker containers (0 to 4, synapse-federation-reader-1..N). *(advanced)* |
| `SYNAPSE_FEDERATION_SENDERS` | server | workers4 | `0` | Number of sharded outbound federation sender worker containers (0 to 4). *(advanced)* |
| `SYNAPSE_FEDERATION_SENDER` | server | bool | `false` | Run a dedicated outbound federation sender worker (synapse-federation-sender). *(advanced)* |
| `SYNAPSE_EVENT_PERSISTERS` | server | workers4 | `0` | Number of dedicated event persistence worker containers (0 to 4, synapse-event-persister-1..N). *(advanced)* |
| `SYNAPSE_MEDIA_WORKER` | server | bool | `false` | Run a dedicated Synapse media_repository worker (synapse-media-worker) handling uploads, downloads, thumbnails, and URL previews. *(advanced)* |
| `SYNAPSE_APPSERVICE_WORKER` | server | bool | `false` | Run a dedicated Synapse appservice notification worker (synapse-appservice-worker) for bridges and bots. *(advanced)* |
| `SYNAPSE_BACKGROUND_WORKER` | server | bool | `false` | Run a dedicated Synapse background worker (synapse-background-worker) for background tasks, pushers, user directory, and appservice notifications. *(advanced)* |
| `SYNAPSE_STREAM_WRITERS_MODE` | server | swmode | `auto` | How Synapse stream writers are assigned: auto (derived from topology), main (keep non-media writers on main), or offload (offload eligible writers to workers). *(advanced)* |
| `SYNAPSE_WORKER_MEM_LIMIT` | server | memlimit |  | Optional Docker memory limit for each Synapse worker container (- for unlimited, or 256m to 32g). *(advanced)* |
| `SYNAPSE_MAIN_MEM_LIMIT` | server | memlimit |  | Optional Docker memory limit for the Synapse main container (- for unlimited, or 256m to 64g). *(advanced)* |
| `SYNAPSE_WORKER_CPUS` | server | cpulimit |  | Optional Docker CPU limit for each Synapse worker container (- for unlimited, or 0.25 to 32). *(advanced)* |
| `SYNAPSE_DB_CP_MIN` | server | dbpool | `5` | Minimum PostgreSQL connection pool size (cp_min, 1 to 50) per Synapse process. *(advanced)* |
| `SYNAPSE_DB_CP_MAX` | server | dbpool_auto | `auto` | Maximum PostgreSQL connection pool size (cp_max) per Synapse process: auto (10 for <=4 workers, 8 for 5-8, 7 for 9+) or 1 to 50. *(advanced)* |

### Redis / Valkey replication bus ([workers.md](workers.md))

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `REDIS_MODE` | server | redismode | `auto` | Redis bus mode: auto (managed when required, disabled otherwise), disabled, managed (bundled Valkey), or external. *(advanced)* |
| `REDIS_EXPLICIT` | server | bool | `false` | Retain managed or external Redis even when no enabled component requires it. *(advanced)* |
| `VALKEY_IMAGE` | server | image |  | Override the full Valkey replication bus container image reference. *(advanced)* |
| `VALKEY_PERSISTENCE` | server | valkeypersist | `none` | Managed Valkey persistence mode: none (in-memory only), rdb (snapshots), or aof (append-only file). *(advanced)* |
| `VALKEY_MAXMEMORY` | server | valkeymem | `256m` | Memory limit for the managed Valkey container (64m to 8g). *(advanced)* |
| `REDIS_HOST` | server | dbhost |  | Hostname or IP address of the external Redis or Valkey server reachable from containers. *(advanced)* |
| `REDIS_PORT` | server | port | `6379` | TCP port of the external Redis or Valkey server. *(advanced)* |
| `REDIS_USERNAME` | server | redisuser |  | Optional Redis 6+ ACL username for authenticating to the external Redis server (requires REDIS_PASSWORD). *(advanced)* |
| `REDIS_DB` | server | redisdb | `0` | Logical Redis database index (0 to 15) for the external Redis server. *(advanced)* |
| `REDIS_TLS` | server | redistls | `auto` | TLS mode for external Redis: auto (false on private networks, true on public hosts), true, or false (private network only). *(advanced)* |
| `REDIS_TLS_CA` | server | path |  | Path to a PEM CA certificate file for verifying the external Redis server TLS certificate. *(advanced)* |
| `REDIS_TLS_CLIENT_CERT` | server | path |  | Path to a PEM client certificate file for mutual TLS with the external Redis server (requires REDIS_TLS_CLIENT_KEY). *(advanced)* |
| `REDIS_NETWORK` | server | dockernet |  | Existing external Docker network attached to Synapse and workers to reach a local external Redis container. *(advanced)* |

### Email: the account the server sends it through ([email.md](email.md))

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `SMTP_HOST` | server | mailhost |  | Mail server hostname for password resets, address verification, and notifications. *(advanced)* |
| `SMTP_PORT` | server | port |  | Mail server TCP port (defaults from SMTP_TLS: 587, 465, or 25). *(advanced)* |
| `SMTP_TLS` | server | starttls\|tls\|none | `starttls` | Mail transport security: starttls, tls, or none (private network only). *(advanced)* |
| `SMTP_USER` | server | text |  | Username for authenticating to the SMTP server. *(advanced)* |
| `SMTP_FROM` | server | mailfrom |  | Sender address shown on outgoing emails (such as `Matrix <matrix@example.com>`). *(advanced)* |
| `EMAIL_NOTIFICATIONS` | server | bool | `false` | Send email notifications for missed messages. *(advanced)* |

### Voice and video calls: the bundled relay, or one you run

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `ENABLE_COTURN` | server | bool | `false` | Run the bundled coturn TURN relay for classic one-to-one voice and video calls. |
| `COTURN_HOST` | server | host |  | Public DNS hostname of the bundled TURN relay (must resolve directly, not proxied). |
| `COTURN_PORT` | server | port | `3478` | Listening port (TCP and UDP) for the bundled TURN relay. *(advanced)* |
| `COTURN_RELAY_PORTS` | server | portrange | `49160-49459` | UDP port range forwarded for coturn media relay traffic. *(advanced)* |
| `COTURN_EXTERNAL_IP` | server | externalip | `detect` | Public address announced by coturn: detect, a fixed IPv4/IPv6 or public/private pair, or a DNS name to follow. *(advanced)* |
| `COTURN_ADDRESS_CHECK` | server | count | `60` | Seconds between external address checks when COTURN_EXTERNAL_IP is detect or a DNS name. *(advanced)* |
| `COTURN_NETWORK` | server | host\|bridge | `host` | Docker network mode for coturn: host or bridge. *(advanced)* |
| `COTURN_ALLOWED_PEER_IP` | server | iplist |  | Comma-separated private IP addresses or ranges coturn is allowed to relay to. *(advanced)* |
| `TURN_URIS` | server | text |  | Comma-separated URIs of an external TURN relay you already run. *(advanced)* |
| `TURN_SHARED_SECRET` | server | secret |  | Shared auth secret for the external TURN relay (or keep via secrets set). *(advanced)* |

### Group calls and Element X calls

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `ENABLE_CALLS` | server | bool | `false` | Run LiveKit and lk-jwt-service for group calls and Element X calls (MatrixRTC). |
| `CALLS_HOST` | server | host |  | Public hostname for MatrixRTC call services behind your reverse proxy. |
| `CALLS_PORT` | server | port | `8082` | Local port forwarding HTTPS/WebSocket call traffic to the calls proxy. *(advanced)* |
| `CALLS_TCP_PORT` | server | port | `7881` | Direct TCP media port forwarded on your router to LiveKit. *(advanced)* |
| `CALLS_UDP_PORT` | server | port | `7882` | Direct UDP media port forwarded on your router to LiveKit. *(advanced)* |
| `CALLS_PUBLIC_IP` | server | ipv4 |  | Fixed public IPv4 for LiveKit ICE candidates (empty discovers automatically). *(advanced)* |
| `CALLS_PROXY_ADDRESS` | server | proxyaddr |  | Override IP address (or host-gateway) for call containers to reach your public hostnames without NAT loopback. *(advanced)* |

### The web client (Element Web)

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `ELEMENT_BRAND` | server | text | `Element` | Brand name displayed throughout the Element Web interface. *(advanced)* |
| `ELEMENT_THEME` | server | light\|dark | `dark` | Default Element Web theme (light or dark) when the browser states no preference. *(advanced)* |
| `ELEMENT_SERVER_CHOICE` | server | bool | `false` | Allow users to sign in to a different homeserver from this Element Web instance. *(advanced)* |
| `ELEMENT_PERMALINK_PREFIX` | server | weburl |  | Base HTTPS URL for share links in Element Web (empty uses matrix.to). *(advanced)* |
| `ELEMENT_ROOM_DIRECTORY_SERVERS` | server | serverlist |  | Comma-separated server names offered in Element Web room directory. *(advanced)* |
| `ELEMENT_INTEGRATIONS` | server | off\|element | `off` | Element Web integration manager: off or element (hosted integration manager). *(advanced)* |
| `ELEMENT_JITSI_DOMAIN` | server | host |  | Jitsi Meet hostname for Element Web group calls when ENABLE_CALLS=false. *(advanced)* |
| `ELEMENT_LOGO` | server | assetname |  | Filename in custom/element-assets/ used as the Element Web sign-in logo. *(advanced)* |
| `ELEMENT_BACKGROUND` | server | assetname |  | Filename in custom/element-assets/ used as the Element Web sign-in background. *(advanced)* |

### Additional web clients

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `ENABLE_HYDROGEN` | server | bool | `false` | Run the Hydrogen lightweight Matrix web client on its own subdomain. *(advanced)* |
| `HYDROGEN_HOST` | server | host |  | Public hostname for the Hydrogen web client (must be unique across services). *(advanced)* |
| `HYDROGEN_PORT` | server | port | `8091` | Local port forwarding to the Hydrogen web client. *(advanced)* |
| `HYDROGEN_VERSION` | server | tag |  | Pin the Hydrogen web client container version tag. *(advanced)* |
| `HYDROGEN_IMAGE` | server | image |  | Override the full Hydrogen web client container image reference. *(advanced)* |
| `ENABLE_CINNY` | server | bool | `false` | Run the Cinny Matrix web client on its own subdomain. *(advanced)* |
| `CINNY_HOST` | server | host |  | Public hostname for the Cinny web client (must be unique across services). *(advanced)* |
| `CINNY_PORT` | server | port | `8092` | Local port forwarding to the Cinny web client. *(advanced)* |
| `CINNY_VERSION` | server | tag |  | Pin the Cinny web client container version tag. *(advanced)* |
| `CINNY_IMAGE` | server | image |  | Override the full Cinny web client container image reference. *(advanced)* |
| `ENABLE_SABLE` | server | bool | `false` | Run the Sable Matrix web client on its own subdomain. *(advanced)* |
| `SABLE_HOST` | server | host |  | Public hostname for the Sable web client (must be unique across services). *(advanced)* |
| `SABLE_PORT` | server | port | `8093` | Local port forwarding to the Sable web client. *(advanced)* |
| `SABLE_VERSION` | server | tag |  | Pin the Sable web client container version tag. *(advanced)* |
| `SABLE_IMAGE` | server | image |  | Override the full Sable web client container image reference. *(advanced)* |
| `ENABLE_SCHILDICHAT` | server | bool | `false` | Run the SchildiChat Web client on its own subdomain. *(advanced)* |
| `SCHILDICHAT_HOST` | server | host |  | Public hostname for the SchildiChat Web client (must be unique across services). *(advanced)* |
| `SCHILDICHAT_PORT` | server | port | `8094` | Local port forwarding to the SchildiChat Web client. *(advanced)* |
| `SCHILDICHAT_VERSION` | server | tag |  | Pin the SchildiChat Web client container version tag. *(advanced)* |
| `SCHILDICHAT_IMAGE` | server | image |  | Override the full SchildiChat Web client container image reference. *(advanced)* |
| `ENABLE_FLUFFYCHAT` | server | bool | `false` | Run the FluffyChat Web client on its own subdomain. *(advanced)* |
| `FLUFFYCHAT_HOST` | server | host |  | Public hostname for the FluffyChat Web client (must be unique across services). *(advanced)* |
| `FLUFFYCHAT_PORT` | server | port | `8095` | Local port forwarding to the FluffyChat Web client. *(advanced)* |
| `FLUFFYCHAT_VERSION` | server | tag |  | Pin the FluffyChat Web client container version tag. *(advanced)* |
| `FLUFFYCHAT_IMAGE` | server | image |  | Override the full FluffyChat Web client container image reference. *(advanced)* |
| `ENABLE_COMMET` | server | bool | `false` | Run the Commet Web client static bundle on its own subdomain. *(advanced)* |
| `COMMET_HOST` | server | host |  | Public hostname for the Commet Web client (must be unique across services). *(advanced)* |
| `COMMET_PORT` | server | port | `8096` | Local port forwarding to the Commet Web client. *(advanced)* |
| `COMMET_VERSION` | server | tag |  | Select the Commet Web static bundle release version. *(advanced)* |
| `COMMET_IMAGE` | server | image |  | Override the nginx container image reference serving the Commet Web static bundle. *(advanced)* |
| `ENABLE_WIZARDCHAT` | server | bool | `false` | Run the WizardChat Matrix web client on its own subdomain. *(advanced)* |
| `WIZARDCHAT_HOST` | server | host |  | Public hostname for the WizardChat web client (must be unique across services). *(advanced)* |
| `WIZARDCHAT_PORT` | server | port | `8097` | Local port forwarding to the WizardChat web client. *(advanced)* |
| `WIZARDCHAT_VERSION` | server | tag |  | Pin the WizardChat web client container version tag. *(advanced)* |
| `WIZARDCHAT_IMAGE` | server | image |  | Override the full WizardChat web client container image reference. *(advanced)* |

### Push notifications and UnifiedPush

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `ENABLE_SYGNAL` | server | bool | `false` | Run the Sygnal Matrix push notification gateway behind edge. *(advanced)* |
| `SYGNAL_IMAGE` | server | image |  | Override the full Sygnal push gateway container image reference. *(advanced)* |
| `SYGNAL_HOST` | server | host |  | Public hostname for the Sygnal push notification gateway (required when ENABLE_SYGNAL=true). *(advanced)* |
| `SYGNAL_PORT` | server | port | `8088` | Local port forwarding push notifications to Sygnal. *(advanced)* |
| `ENABLE_NTFY` | server | bool | `false` | Run the ntfy UnifiedPush and push notification server behind edge. *(advanced)* |
| `NTFY_IMAGE` | server | image |  | Override the full ntfy container image reference. *(advanced)* |
| `NTFY_HOST` | server | host |  | Public hostname for the ntfy UnifiedPush server (required when ENABLE_NTFY=true). *(advanced)* |
| `NTFY_PORT` | server | port | `8089` | Local port forwarding HTTP and WebSocket traffic to ntfy. *(advanced)* |
| `NTFY_AUTH_DEFAULT_ACCESS` | server | deny-all\|write-only\|read-write | `deny-all` | Default ntfy topic access policy for unauthenticated users (deny-all, write-only, or read-write). *(advanced)* |
| `NTFY_UPSTREAM_BASE_URL` | server | url | `https://ntfy.sh` | Optional upstream ntfy server URL for iOS UnifiedPush polling (empty disables upstream forwarding). *(advanced)* |

### Versions

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `UPDATE_CHANNEL` | server | release\|latest | `release` | Component update source: release (tested components.lock) or latest (upstream registries). |
| `SYNAPSE_VERSION` | server | tag |  | Pin the Synapse version tag (overrides versions.lock and update). *(advanced)* |
| `SYNAPSE_IMAGE` | server | image |  | Override the full Synapse container image reference. *(advanced)* |
| `ELEMENT_VERSION` | server | tag |  | Pin the Element Web version tag. *(advanced)* |
| `ELEMENT_IMAGE` | server | image |  | Override the full Element Web container image reference. *(advanced)* |
| `POSTGRES_MAJOR` | server | count | `17` | Major PostgreSQL version for the bundled database container. *(advanced)* |
| `POSTGRES_IMAGE` | server | image |  | Override the full PostgreSQL container image reference. *(advanced)* |
| `NGINX_IMAGE` | server | image |  | Override the full nginx container image reference used for edge, lookup, and calls proxy. *(advanced)* |
| `COTURN_VERSION` | server | tag |  | Pin the coturn version tag. *(advanced)* |
| `COTURN_IMAGE` | server | image |  | Override the full coturn container image reference. *(advanced)* |
| `LIVEKIT_VERSION` | server | tag |  | Pin the LiveKit server version tag. *(advanced)* |
| `LIVEKIT_IMAGE` | server | image |  | Override the full LiveKit server container image reference. *(advanced)* |
| `LK_JWT_VERSION` | server | tag |  | Pin the lk-jwt-service version tag. *(advanced)* |
| `LK_JWT_IMAGE` | server | image |  | Override the full lk-jwt-service container image reference. *(advanced)* |
| `MAS_VERSION` | server | tag |  | Pin the Matrix Authentication Service version tag. *(advanced)* |
| `MAS_IMAGE` | server | image |  | Override the full Matrix Authentication Service container image reference. *(advanced)* |
| `HEALTH_TIMEOUT` | server | count | `600` | Seconds update, rollback, restore, and coordinated backup wait for services to become healthy. *(advanced)* |
| `COMPOSE_PROJECT` | server | project | `matrix` | Docker Compose project name and container prefix (change to run multiple stacks). *(advanced)* |

### Logs of the services

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `LOG_MAX_SIZE` | server | size | `10M` | Maximum size per Docker json-file log before rotation. *(advanced)* |
| `LOG_MAX_FILES` | server | count | `5` | Maximum number of rotated Docker json-file logs kept per service. *(advanced)* |
| `SYNAPSE_LOG_LEVEL` | server | info\|warning\|debug | `info` | Synapse log verbosity: info, warning, or debug (troubleshooting only). *(advanced)* |

### Bridges

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `BRIDGE_<NAME>` | integrations | bool | `false` | Enable this bridge (true or false). |
| `BRIDGE_<NAME>_VERSION` | integrations | tag |  | Pin the version tag for this bridge. *(advanced)* |
| `BRIDGE_<NAME>_IMAGE` | integrations | image |  | Override the full container image reference for this bridge. *(advanced)* |
| `BRIDGE_<NAME>_USERS` | integrations | bridgeusers | `all` | Who may log in to this bridge: all local users, or Matrix IDs and *:domain patterns. |
| `BRIDGE_<NAME>_ADMINS` | integrations | bridgeadmins |  | Admins for this bridge (Matrix IDs, *:domain, or none; defaults to BRIDGE_ADMIN). |
| `BRIDGE_<NAME>_RELAY` | integrations | bool | `false` | Allow bridge relay mode so one login relays messages from other room members. *(advanced)* |
| `BRIDGE_<NAME>_HISTORY` | integrations | history |  | Backfill history for newly bridged rooms: none, recent, or a message count. |
| `BRIDGE_<NAME>_ENCRYPTION` | integrations | off\|on\|required |  | Per-bridge end-to-bridge encryption override (off, on, or required). *(advanced)* |
| `BRIDGE_ADMIN` | integrations | bridgeadmins |  | Default bridge admins (Matrix IDs, *:domain, or none) for bridges without their own admins setting. |
| `BRIDGE_ENCRYPTION` | integrations | off\|on\|required | `off` | Default end-to-bridge encryption mode for bridges: off, on, or required. |
| `BRIDGE_DOUBLE_PUPPET` | integrations | bool | `false` | Enable double puppeting so messages sent from native apps appear as your Matrix account. |
| `BRIDGE_DOUBLE_PUPPET_USERS` | integrations | localusers |  | Space- or comma-separated local Matrix user IDs allowed to use double puppeting. |
| `BRIDGE_DOUBLE_PUPPET_ADMINS` | integrations | bool | `false` | Allow server admins to be listed in BRIDGE_DOUBLE_PUPPET_USERS. *(advanced)* |
| `BRIDGE_IMESSAGE_USER` | integrations | userid |  | The single Matrix user ID served by the iMessage bridge. |
| `BRIDGE_IMESSAGE_BLUEBUBBLES_URL` | integrations | text |  | Reachable BlueBubbles Server URL (http:// or https:// host:port) on your Mac for iMessage. |
| `BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD` | integrations | secret |  | BlueBubbles Server password for iMessage (or keep via secrets set). |
| `BRIDGE_TELEGRAM_API_ID` | integrations | apiid |  | Telegram API api_id number required when BRIDGE_TELEGRAM=true. |
| `BRIDGE_IRC_OWNER` | integrations | userid |  | Matrix user ID of the Heisenbridge IRC owner (defaults to first Matrix ID in BRIDGE_ADMIN, or first local user to DM the bot). *(advanced)* |
| `BRIDGE_IRC_PORT` | integrations | port | `9898` | Internal appservice TCP port used by Heisenbridge inside the stack network. *(advanced)* |
| `BRIDGE_IRC_IDENTD` | integrations | bool | `false` | Enable Heisenbridge built-in identd service on port 113. *(advanced)* |
| `BRIDGE_EMAIL_DOMAIN` | integrations | host |  | Email domain for bridged Postmoogle mailboxes (defaults to MATRIX_SERVER_NAME). *(advanced)* |
| `BRIDGE_EMAIL_SMTP_PORT` | integrations | port | `2525` | Local SMTP TCP port published for incoming Postmoogle email. *(advanced)* |
| `BRIDGE_EMAIL_MAX_SIZE` | integrations | count | `10` | Maximum email size in megabytes accepted by Postmoogle. *(advanced)* |
| `BRIDGE_EMAIL_RELAY_HOST` | integrations | mailhost |  | Optional outbound SMTP relay hostname for Postmoogle. *(advanced)* |
| `BRIDGE_EMAIL_RELAY_PORT` | integrations | port | `587` | Outbound SMTP relay TCP port for Postmoogle when BRIDGE_EMAIL_RELAY_HOST is set. *(advanced)* |
| `BRIDGE_EMAIL_RELAY_USERNAME` | integrations | text |  | Optional outbound SMTP relay username for Postmoogle. *(advanced)* |

### Webhooks into rooms

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `ENABLE_WEBHOOKS` | integrations | bool | `false` | Run matrix-hookshot to post incoming HTTP webhooks into Matrix rooms. |
| `WEBHOOKS_HOST` | integrations | host |  | Public hostname used in generated webhook URLs. |
| `WEBHOOKS_PORT` | integrations | port | `8084` | Local port forwarding webhook requests to matrix-hookshot. |
| `WEBHOOKS_ALLOW_JS` | integrations | bool | `false` | Allow sandboxed JavaScript transformations on incoming webhook payloads. *(advanced)* |
| `WEBHOOKS_GITHUB` | integrations | bool | `false` | Enable native GitHub App integration in matrix-hookshot. *(advanced)* |
| `WEBHOOKS_GITHUB_APP_ID` | integrations | text |  | GitHub App ID required when WEBHOOKS_GITHUB=true. *(advanced)* |
| `WEBHOOKS_GITHUB_KEY_FILE` | integrations | path |  | Path to the GitHub App private key PEM file (staged into SECRETS_DIR/hookshot_github.pem). *(advanced)* |
| `WEBHOOKS_GITHUB_OAUTH_CLIENT_ID` | integrations | text |  | Optional GitHub App OAuth client ID for user sign-in via /bridge_oauth/. *(advanced)* |
| `WEBHOOKS_GITLAB` | integrations | bool | `false` | Enable native GitLab integration in matrix-hookshot. *(advanced)* |
| `WEBHOOKS_GITLAB_URL` | integrations | url | `https://gitlab.com` | Base URL of the GitLab instance (defaults to https://gitlab.com; supports self-hosted GitLab). *(advanced)* |
| `WEBHOOKS_JIRA` | integrations | bool | `false` | Enable native Jira integration in matrix-hookshot. *(advanced)* |
| `WEBHOOKS_JIRA_OAUTH_CLIENT_ID` | integrations | text |  | Optional Jira Cloud OAuth client ID for user sign-in via /bridge_oauth/. *(advanced)* |
| `WEBHOOKS_VERSION` | integrations | tag |  | Pin the matrix-hookshot version tag. *(advanced)* |
| `WEBHOOKS_IMAGE` | integrations | image |  | Override the full matrix-hookshot container image reference. *(advanced)* |

### Bots and moderation

| Setting | File | Value | Default | Description |
|---|---|---|---|---|
| `ENABLE_DRAUPNIR` | integrations | bool | `false` | Run the Draupnir Matrix moderation bot. *(advanced)* |
| `DRAUPNIR_IMAGE` | integrations | image |  | Override the full Draupnir container image reference. *(advanced)* |
| `DRAUPNIR_USERNAME` | integrations | text | `draupnir` | Localpart of the dedicated Synapse admin bot user used by Draupnir. *(advanced)* |
| `DRAUPNIR_MANAGEMENT_ROOM` | integrations | text |  | Management room ID or alias for Draupnir (empty auto-creates a private management room and records its room ID in DATA_DIR/draupnir/management_room). *(advanced)* |
| `DRAUPNIR_PROTECT_ALL_JOINED` | integrations | bool | `true` | Protect every room Draupnir joins automatically. *(advanced)* |
| `DRAUPNIR_AUTOJOIN` | integrations | bool | `true` | Automatically join rooms when invited by a member of the Draupnir management room. *(advanced)* |
| `ENABLE_MAUBOT` | integrations | bool | `false` | Run the Maubot modular Matrix bot host behind edge. *(advanced)* |
| `MAUBOT_IMAGE` | integrations | image |  | Override the full Maubot container image reference. *(advanced)* |
| `MAUBOT_HOST` | integrations | host |  | Public hostname for Maubot management UI and plugin endpoints (required when ENABLE_MAUBOT=true). *(advanced)* |
| `MAUBOT_PORT` | integrations | port | `8090` | Local port forwarding HTTP requests to Maubot. *(advanced)* |
| `MAUBOT_ADMIN_USER` | integrations | text | `admin` | Username for the Maubot management UI administrator account. *(advanced)* |
| `ENABLE_FORGEJO_BOT` | integrations | bool | `false` | Enable non-webhook Forgejo OAuth integration template for Maubot (requires ENABLE_MAUBOT=true). *(advanced)* |
| `FORGEJO_URL` | integrations | url |  | Base URL of the Forgejo instance used by the Maubot Forgejo bot (required when ENABLE_FORGEJO_BOT=true). *(advanced)* |
| `FORGEJO_OAUTH_CLIENT_ID` | integrations | text |  | OAuth2 client ID registered on Forgejo for the Maubot Forgejo bot (required when ENABLE_FORGEJO_BOT=true). *(advanced)* |
| `ENABLE_AI_BOT` | integrations | bool | `false` | Run the Baibot AI chatbot on this Matrix server. *(advanced)* |
| `AI_BOT_IMAGE` | integrations | image |  | Override the full Baibot container image reference. *(advanced)* |
| `AI_BOT_USERNAME` | integrations | text | `ai` | Localpart of the dedicated Synapse bot user used by Baibot. *(advanced)* |
| `AI_BOT_PROVIDER` | integrations | openai\|anthropic\|ollama\|openai-compatible | `openai` | AI provider backend for Baibot: openai, anthropic, ollama, or openai-compatible. *(advanced)* |
| `AI_BOT_BASE_URL` | integrations | url |  | Base API URL for the Baibot AI provider (required for ollama and openai-compatible). *(advanced)* |
| `AI_BOT_MODEL` | integrations | text | `gpt-4o-mini` | Model identifier used by Baibot for text generation. *(advanced)* |
| `AI_BOT_ALLOWED_USERS` | integrations | text |  | Space- or comma-separated Matrix user patterns allowed to use Baibot (empty defaults to local server users). *(advanced)* |
| `ENABLE_FETCHERY_BOT` | integrations | bool | `false` | Run the Fetchery Matrix bot for media requests, approvals, and download webhooks. *(advanced)* |
| `FETCHERY_BOT_IMAGE` | integrations | image |  | Override the full Fetchery Matrix bot container image reference. *(advanced)* |
| `FETCHERY_BOT_VERSION` | integrations | tag |  | Pin the Fetchery Matrix bot version tag. *(advanced)* |
| `FETCHERY_BOT_USERNAME` | integrations | text | `fetchery` | Localpart of the Matrix bot account used by the Fetchery bot. *(advanced)* |
| `FETCHERY_URL` | integrations | url |  | Base URL of the Fetchery API reachable from fetchery-bot (required when ENABLE_FETCHERY_BOT=true). *(advanced)* |
| `FETCHERY_PUBLIC_URL` | integrations | url |  | Optional public Fetchery URL used for user-facing links in Matrix messages. *(advanced)* |
| `FETCHERY_NETWORK` | integrations | dockernet |  | Optional existing Docker network shared with a local Fetchery container (skips publishing the loopback webhook port). *(advanced)* |
| `FETCHERY_BOT_NOTIFY_ROOM` | integrations | text |  | Optional Matrix room ID or alias for Fetchery download and status notifications. *(advanced)* |
| `FETCHERY_BOT_APPROVERS_ROOM` | integrations | text |  | Optional Matrix room ID or alias for Fetchery request approval prompts. *(advanced)* |
| `FETCHERY_BOT_ALLOWED_ROOMS` | integrations | text |  | Optional comma-separated Matrix room IDs where Fetchery bot commands are allowed. *(advanced)* |
| `FETCHERY_BOT_ALLOWED_SENDERS` | integrations | text |  | Optional comma-separated @user:server or :domain allowlist for Fetchery bot commands (empty defaults to :MATRIX_SERVER_NAME). *(advanced)* |
| `FETCHERY_BOT_AUTO_JOIN` | integrations | bool | `false` | Automatically join rooms when invited by an allowed sender. *(advanced)* |
| `FETCHERY_BOT_WEBHOOK_PORT` | integrations | port | `8098` | Loopback host port (127.0.0.1) forwarding Fetchery webhooks to fetchery-bot when PROXY_NETWORK and FETCHERY_NETWORK are unset. *(advanced)* |
| `ENABLE_MUSIC_BOT` | integrations | bool | `false` | Run the network-isolated Matrix Music Bot for Element Call rooms (requires ENABLE_CALLS=true). *(advanced)* |
| `MUSIC_BOT_IMAGE` | integrations | image |  | Override the full Matrix Music Bot container image reference. *(advanced)* |
| `MUSIC_BOT_VERSION` | integrations | tag |  | Pin the Matrix Music Bot version tag. *(advanced)* |
| `MUSIC_BOT_USERNAME` | integrations | text | `musicbot` | Localpart of the Matrix bot account used by Matrix Music Bot. *(advanced)* |
| `MUSIC_BOT_AUTO_ACCEPT_INVITES` | integrations | bool | `false` | Automatically accept room invitations in Matrix Music Bot. *(advanced)* |
| `MUSIC_BOT_CACHE_MAX_MB` | integrations | count | `1024` | Maximum on-disk audio cache size in MiB for Matrix Music Bot (200 to 10240). *(advanced)* |
| `MUSIC_BOT_MEDIA_NETWORK` | integrations | dockernet |  | Optional existing Docker network attached only to music-bot for reaching local media servers (never attached to Synapse). *(advanced)* |
| `MUSIC_BOT_ADMIN_USERS` | integrations | text |  | Optional comma-separated Matrix user IDs always granted bot admin privileges (empty inherits BRIDGE_ADMIN when set). *(advanced)* |
| `MUSIC_BOT_REQUEST_POLICY` | integrations | everyone\|allowlist\|mods | `everyone` | Default room policy for who can request and play songs (overridable per room via !perms). *(advanced)* |
| `MUSIC_BOT_CONTROL_POLICY` | integrations | everyone\|allowlist\|mods | `mods` | Default room policy for who can stop, skip, clear, or adjust volume (overridable per room via !perms). *(advanced)* |

### Refused in the settings files

Kept in the secrets folder (`SECRETS_DIR`), never set in `config.env` or `integrations.env`:

| Name | Description |
|---|---|
| `POSTGRES_PASSWORD` | Generated superuser password for the bundled PostgreSQL container. |
| `REGISTRATION_SHARED_SECRET` | Generated shared secret Synapse uses for admin-driven account creation. |
| `HOMESERVER_REGISTRATION_TOKEN` | Generated invite registration token for Tuwunel or Continuwuity when REGISTRATION=invite. |
| `MACAROON_SECRET_KEY` | Generated signing key for Synapse access macaroons. |
| `FORM_SECRET` | Generated secret protecting Synapse web form submissions. |
| `COTURN_SHARED_SECRET` | Generated shared authentication secret between Synapse and bundled coturn. |
| `LIVEKIT_API_KEY` | Generated API key ID for LiveKit and lk-jwt-service. |
| `LIVEKIT_API_SECRET` | Generated API signing secret for LiveKit and lk-jwt-service. |
| `CALLS_AS_TOKEN` | Generated appservice token used by lk-jwt-service to call Synapse. |
| `CALLS_HS_TOKEN` | Generated homeserver token used by Synapse to call lk-jwt-service. |
| `WEBHOOKS_AS_TOKEN` | Generated appservice token used by matrix-hookshot to call Synapse. |
| `WEBHOOKS_HS_TOKEN` | Generated homeserver token used by Synapse to call matrix-hookshot. |
| `EIGENMATRIX_AS_TOKEN` | Generated appservice token for the internal eigenmatrix admin integration. |
| `EIGENMATRIX_HS_TOKEN` | Generated homeserver token for the internal eigenmatrix admin integration. |
| `EIGENMATRIX_ADMIN_TOKEN` | Generated access token for the internal eigenmatrix admin account. |
| `DOUBLE_PUPPET_AS_TOKEN` | Generated shared appservice token for bridge double puppeting. |
| `DOUBLE_PUPPET_HS_TOKEN` | Generated shared homeserver token for bridge double puppeting. |
| `DIGEST_KEY` | Generated secret mixed into local config, password, and email-check digests so stored hashes do not reveal secrets. |
| `MAS_ENCRYPTION_SECRET` | Generated encryption key for MAS database secrets and cookies. |
| `MAS_SHARED_SECRET` | Generated shared secret between Synapse and MAS. |
| `MAS_ADMIN_CLIENT_SECRET` | Generated OAuth2 client secret used by eigenmatrix for MAS admin API calls. |
| `OIDC_CLIENT_SECRET` | OIDC provider client secret stored via eigenmatrix secrets set OIDC_CLIENT_SECRET. |
| `SMTP_PASSWORD` | SMTP server password stored via eigenmatrix email password. |
| `BRIDGE_TELEGRAM_API_HASH` | Telegram API hash stored via eigenmatrix secrets set BRIDGE_TELEGRAM_API_HASH. |
| `BRIDGE_EMAIL_RELAY_PASSWORD` | Postmoogle outbound SMTP relay password stored via eigenmatrix secrets set BRIDGE_EMAIL_RELAY_PASSWORD. |
| `WEBHOOKS_GITHUB_WEBHOOK_SECRET` | GitHub App webhook secret stored via eigenmatrix secrets set WEBHOOKS_GITHUB_WEBHOOK_SECRET. |
| `WEBHOOKS_GITHUB_OAUTH_SECRET` | GitHub App OAuth client secret stored via eigenmatrix secrets set WEBHOOKS_GITHUB_OAUTH_SECRET. |
| `WEBHOOKS_GITLAB_WEBHOOK_SECRET` | GitLab webhook secret stored via eigenmatrix secrets set WEBHOOKS_GITLAB_WEBHOOK_SECRET. |
| `WEBHOOKS_JIRA_WEBHOOK_SECRET` | Jira webhook secret stored via eigenmatrix secrets set WEBHOOKS_JIRA_WEBHOOK_SECRET. |
| `WEBHOOKS_JIRA_OAUTH_SECRET` | Jira Cloud OAuth client secret stored via eigenmatrix secrets set WEBHOOKS_JIRA_OAUTH_SECRET. |
| `FORGEJO_OAUTH_CLIENT_SECRET` | Forgejo OAuth2 client secret for Maubot stored via eigenmatrix secrets set FORGEJO_OAUTH_CLIENT_SECRET. |
| `AI_BOT_API_KEY` | AI provider API key for Baibot stored via eigenmatrix secrets set AI_BOT_API_KEY. |
| `DRAUPNIR_ACCESS_TOKEN` | Provisioned Synapse access token for the Draupnir moderation bot account. |
| `MAUBOT_ADMIN_PASSWORD` | Generated administrator password for the Maubot management UI. |
| `MAUBOT_SHARED_SECRET` | Generated Maubot crypto database pickle key. |
| `MAUBOT_UNSHARED_SECRET` | Generated Maubot server secret used to sign management API tokens. |
| `BAIBOT_BOT_PASSWORD` | Generated Synapse account password for the Baibot AI chatbot. |
| `BAIBOT_SESSION_KEY` | Generated 32-byte hex encryption key for Baibot session persistence. |
| `BAIBOT_CONFIG_KEY` | Generated 32-byte hex encryption key for Baibot account data config. |
| `BAIBOT_RECOVERY_PASSPHRASE` | Generated E2EE key backup recovery passphrase for Baibot. |
| `FETCHERY_BOT_ACCESS_TOKEN` | Matrix access token for Fetchery bot (auto-provisioned under AUTH=synapse, or set via eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN under AUTH=mas). |
| `FETCHERY_BOT_SECRET_KEY` | Generated 32-byte hex encryption key for Fetchery bot credential storage. |
| `FETCHERY_BOT_WEBHOOK_SECRET` | Generated 32-byte hex HMAC secret protecting Fetchery bot webhook endpoints. |
| `FETCHERY_GUEST_TOKEN` | Optional Fetchery guest API token stored via eigenmatrix secrets set FETCHERY_GUEST_TOKEN. |
| `MUSIC_BOT_ACCESS_TOKEN` | Matrix access token for Matrix Music Bot (auto-provisioned under AUTH=synapse, or set via eigenmatrix secrets set MUSIC_BOT_ACCESS_TOKEN under AUTH=mas). |
| `VALKEY_PASSWORD` | Generated authentication password for the internal Valkey replication bus. |
| `SYNAPSE_WORKER_SECRET` | Generated shared secret for HTTP replication between Synapse main and worker containers. |
| `REDIS_PASSWORD` | External Redis authentication password stored via eigenmatrix secrets set REDIS_PASSWORD. |
| `REDIS_TLS_CLIENT_KEY` | External Redis mutual-TLS client private key (PEM) stored via eigenmatrix secrets set REDIS_TLS_CLIENT_KEY. |
| `PROXY_ACME_DNS_ENV` | Lego DNS-01 provider credential lines (KEY=VALUE) for bundled Traefik v3 stored via eigenmatrix secrets set PROXY_ACME_DNS_ENV. |
| `SYNAPSE_DB_PASSWORD` | Synapse PostgreSQL role password (generated, or set via eigenmatrix secrets set). |
| `MAS_DB_PASSWORD` | MAS PostgreSQL role password (generated, or set via eigenmatrix secrets set). |
| `MAUBOT_DB_PASSWORD` | Maubot PostgreSQL role password (generated, or set via eigenmatrix secrets set). |
| `BRIDGE_<NAME>_DB_PASSWORD` | Bridge PostgreSQL role password (generated, or set via eigenmatrix secrets set). |

### Not settings, but allowed in the files

Exported to the programs eigenmatrix runs (docker, curl, openssl):
`HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY`, `ALL_PROXY`, `http_proxy`, `https_proxy`, `no_proxy`, `all_proxy`, `CURL_CA_BUNDLE`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `DOCKER_HOST`, `DOCKER_CONTEXT`, `DOCKER_CONFIG`, `DOCKER_CERT_PATH`, `DOCKER_TLS_VERIFY`.

The settings in the tables above are not exported to them: a program eigenmatrix runs is given what it needs explicitly.

Variables of your own, for use in other values, if their names start with `LOCAL_` (not exported either). Any other name is refused.

### Kinds of value

| Kind | What the value must be |
|---|---|
| text | anything (not checked) |
| path | anything (not checked) |
| bridgelist | anything (not checked) |
| secret | anything (not checked): a password of another system, which may be kept in the secrets folder instead of a settings file (`eigenmatrix secrets set`; see [security.md](security.md#secret-settings)) |
| bool | true or false |
| port | a port number from 1 to 65535 |
| portrange | a range of ports such as 49160-49459, the lower port first |
| count | a whole number of at least 1 |
| workers | a whole number from 0 to 8 without leading zeros |
| workers4 | a whole number from 0 to 4 without leading zeros |
| topology | one of standard, lightweight, client, federation, media, bridge, balanced, high-throughput, custom, or custom:<name> (lower-case letters, digits, '-' and '_', up to 32 characters) |
| swmode | auto, main, or offload |
| memlimit | - or a memory limit from 256m to 64g (such as 512m or 2g) |
| cpulimit | - or a CPU limit from 0.25 to 32 (such as 0.5, 1.5, or 4) |
| dbpool | a whole number from 1 to 50 without leading zeros |
| dbpool_auto | auto, or a whole number from 1 to 50 without leading zeros |
| redismode | auto, disabled, managed, or external |
| valkeypersist | none, rdb, or aof |
| valkeymem | a memory size from 64m to 8g (such as 256m or 1g) |
| redisuser | printable ASCII characters without spaces, quotes, backslash, or control characters |
| redisdb | a whole number from 0 to 15 without leading zeros |
| redistls | auto, true, or false |
| apiid | the api_id Telegram gives the application, a number such as 1234567 |
| days | a whole number of days, 0 for none |
| percent | a whole number from 0 to 50 |
| id | a numeric user or group ID |
| host | a plain DNS name (no https://, port or path) |
| servername | a DNS name, optionally with :port (no https:// or path) |
| dbhost | a host name or IP address reachable from containers (no port: that is DB_PORT) |
| ipv4 | an IPv4 address such as 203.0.113.10 |
| subnet | a private IPv4 range such as 10.123.0.0/24, written with its first address: inside 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16, from /16 (65536 addresses) to /28 (16) |
| mailhost | the host name or IP address of a mail server (no port: that is SMTP_PORT) |
| mailfrom | an email address such as matrix@example.com, or a name and an address such as Matrix <matrix@example.com> (no quotes, '%' or '\\') |
| dockernet | the name of a Docker network: letters, digits, '_', '.' and '-' |
| container | the name of a Docker container, as 'docker ps' shows it under NAMES (letters, digits, '_', '.' and '-'), not its ID, which changes whenever the container is made anew |
| tlsnames | DNS names and IPv4 addresses separated by commas, such as proxy.example.internal,192.0.2.10 |
| cidrlist | IP addresses or address ranges (CIDR, such as 192.0.2.10 or 192.0.2.0/24 or fd00::/64) separated by commas, none of them /0 (every address) |
| proxyaddr | an IP address, or host-gateway |
| iplist | IP addresses separated by commas |
| externalip | 'detect', an IP address or a DNS name |
| size | a size such as 50M: a number from 1, without leading zeros, optionally followed by K, M, G or T |
| tag | a version tag such as v1.2.3 (letters, digits, '.', '_' and '-') |
| image | an image reference such as registry.example.com/name:tag |
| project | a Docker Compose project name: lower-case letters, digits, '-' and '_', starting with a letter or digit |
| recipients | age public keys (age1...) separated by spaces, or the path of an age recipients file (starting with / or ./) |
| localpart | a plain lower-case account name such as eigenmatrix-admin |
| userid | the full ID of an account on this server, such as @alice:example.com (@, a plain lower-case account name, a colon and MATRIX_SERVER_NAME) |
| bridgeusers | all (every account on this server), or full Matrix IDs such as @alice:example.com and whole servers written *:example.com, separated by spaces or commas (not * or a bare server name) |
| bridgeadmins | none, or full Matrix IDs such as @alice:example.com and whole servers written *:example.com, separated by spaces or commas (not * or a bare server name) |
| localusers | full IDs of accounts on this server, such as @alice:example.com, separated by spaces or commas (no patterns, no other server's accounts) |
| history | none, recent or a number of messages from 1 to 10000 |
| url | an address starting with https:// (or http://), such as https://sso.example.com/application/o/matrix/, without spaces or quotes |
| weburl | an address starting with https://, such as https://chat.example.com: a host name, optionally a port and a path (no query, '#', spaces or quotes) |
| assetname | the name of a file in custom/element-assets, such as logo.svg: letters, digits, '.', '_' and '-', not starting with a dot |
| serverlist | server names separated by commas, such as example.org,matrix.example.net (each a DNS name, optionally with :port) |
| scopes | OAuth scopes separated by commas or spaces, such as openid,profile,email (openid among them) |
| claim | the name of a claim of the provider's ID token, such as preferred_username (letters, digits, '_', '.' for a nested one), or none |
| a\|b\|... | one of the values named |
