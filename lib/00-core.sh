# shellcheck shell=bash

# iMessage differs from the others: the bridge runs here, but reaches iMessage
# through BlueBubbles Server on a Mac (see docs/bridges/imessage.md). These are
# its own settings, all required when BRIDGE_IMESSAGE=true (see load_imessage_config).
IMESSAGE_SETTINGS="BRIDGE_IMESSAGE_USER BRIDGE_IMESSAGE_BLUEBUBBLES_URL BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD"

# (During a backup die also leaves its message in BK_DIR, for backup.last:
# see cmd_backup.)
BK_DIR=""
# DIE_HOOK: a function die runs first, once (bridge_build: a refusal inside the
# merge of a bridge's custom file removes the copies staged so far).
DIE_HOOK=""
die()  { if [ -n "$DIE_HOOK" ]; then local h="$DIE_HOOK"; DIE_HOOK=""; "$h" || true; fi
        echo "error: $*" >&2; [ -z "$BK_DIR" ] || printf '%s\n' "$*" > "$BK_DIR/why" 2>/dev/null || true; JSON_WHY="$*"; exit 1; }
info() { said_before "==> $*" || echo "==> $*"; }
warn() { said_before "warning: $*" || echo "warning: $*" >&2; }
# The words of standard input on one line, one space between them (what
# a bare xargs prints, without its limits on the environment's size or
# its reading of quotes).
words() {
  local line w=() a=() IFS=$' \t\n'
  while IFS= read -r line || [ -n "$line" ]; do
    read -r -a a <<<"$line" || true
    w+=(${a[@]+"${a[@]}"})
  done
  printf '%s\n' "${w[*]-}"
}
# Until main holds the lock (SAY_KEEP=1), what info and warn say is kept in
# SAID: a run started again (relaunch) is handed it as SAID_BEFORE, and does
# not say the same again (a warning about the checkout or a setting); what is
# new, or different, it says.
SAY_KEEP=1; SAID=""
said_before() { # <line>: said already by the run this one started again as?
  [ "$SAY_KEEP" = 1 ] || return 1
  SAID+="$1"$'\n'
  case $'\n'"$SAID_BEFORE" in *$'\n'"$1"$'\n'*) return 0 ;; esac
  return 1
}
# A warning said once in a run, however often what finds it runs (a
# bridge's config is built again after it is stopped, and after it started).
declare -A WARNED_ONCE=()
warn_once() { [ -n "${WARNED_ONCE[$*]-}" ] || { WARNED_ONCE[$*]=1; warn "$@"; }; }

# Runs a function of this script in a subshell with set -e in force, and
# puts its exit code in STRICT_RC (0, or the code it stopped with), instead
# of stopping. For a step whose failure is handled, not passed on as it is.
# Why not '( step ) || ...' or 'if ( step )': a command on the left of
# || or &&, after '!', or in the condition of if/while runs with set -e
# off, and so does everything it calls, subshells included, even if they
# say 'set -e' again: the step would go on past a failing command and end
# with the code of its last one. Here the subshell is a plain command, run
# while set -e is off in this shell (so that its failure does not stop
# this one) and switched on again inside it, which takes effect because
# nothing around it ignores it. The one thing that would defeat it is
# calling strict_run itself in such a place: it checks, and stops (exit 1)
# if it is.
STRICT_RC=0
strict_run() { # <function> [arg]...
  local probe=""
  set +e
  # In a place where set -e is ignored, this prints "ignored".
  probe="$(set -e; false; echo ignored)"
  if [ -n "$probe" ]; then
    set -e
    echo "error: internal: strict_run $1 was called where set -e does not apply" >&2
    exit 1
  fi
  ( set -e; "$@" )
  STRICT_RC=$?
  set -e
}

usage() {
  cat <<'EOF'
Usage: eigenmatrix <command> [args]

config.env describes the server; the optional integrations.env next to it
switches on bridges and webhooks. Run 'setup' for a new install, or edit
them and run 'up'.

Setup (see docs/setup.md)
  tui [--build] [--no-mouse]
                       Launch the interactive terminal interface for guided
                       setup, bridge configuration and live server control
                       (also launched when 'eigenmatrix' is run with no
                       arguments on an interactive terminal; --build: compile
                       from source into .tools/; --no-mouse: keyboard only)
  setup [--allow-volatile]
                       Interactive first-run assistant: asks for server
                       identity, hostnames, durable storage, reverse proxy
                       layout, sign-in, backup encryption and optional
                       features, writes a minimal config.env (600), runs
                       preflight and prints DNS and proxy next steps without
                       starting anything (--allow-volatile: accept an
                       in-memory DATA_DIR)
  preflight [--allow-volatile]
                       Read-only host and configuration check: host tools,
                       Docker Engine and Compose versions, architecture,
                       RUN_UID and setpriv, config validity, durable storage
                       and free space, planned ports, and advisory DNS checks;
                       writes nothing and starts no container

Running
  up                   Make the running stack match config.env and
                       integrations.env: first-time setup, configuration
                       changes, adding or removing bridges and webhooks
  up --plan [--diff] [--json]
                       Preview what 'up' would change and which services would
                       restart, update, be created or be removed, without
                       writing any file or touching any container (same as
                       'config plan'; see docs/customizing.md)
  up --reregister <bridge>
                       The same, and confirm a change of that bridge's
                       registration that leaves users or data behind (its
                       id, bot or user names; see docs/bridges/README.md)
  up --confirm-encryption-off <bridge|all>
                       The same, and confirm turning encryption off on that
                       bridge (or all bridges), which stops it working in
                       already-encrypted rooms (see docs/bridges/README.md)
  up --take-over       The same, and replace the containers of another
                       folder's server with the same COMPOSE_PROJECT (at a
                       terminal 'up' asks instead). While they run, most
                       other commands refuse, and the ones that only read
                       say whose server they show (see docs/setup.md)
  up --replace-lost <what> [--yes]
                       The same, and make anew a lost key of a server with
                       data, when there is no backup to put it back from:
                       signing-key, sign-in-keys or webhooks-key. Says
                       what is lost and asks first
                       (--yes: without asking); see docs/troubleshooting.md
  down                 Stop the stack (data is kept)
  restart [service]    Restart everything, or one service
  status [--json] [--stats]
                       Show containers and basic health checks, including the
                       TURN relay if it is on; exit 3 when a service is not
                       running or not healthy. --json: one JSON document for
                       monitoring (see docs/monitoring.md). --stats: include
                       live per-container CPU, memory, uptime and storage
                       breakdown (see docs/admin.md)
  logs [service]       Follow logs

Versions
  versions             Show which version of each component is in use and why
  update [--no-backup] [--force-space]
                       Move unpinned components to components.lock (under
                       UPDATE_CHANNEL=release, never downgrading components
                       ahead of the release) or look up newer releases
                       (UPDATE_CHANNEL=latest); if anything changes, take a
                       coordinated backup, record, apply and check readiness
                       (--force-space: as for backup)
  update --check [--exit-code] [--json]
                       Report which components have an update waiting, without
                       changing anything (offline under UPDATE_CHANNEL=release).
                       --exit-code: exit 10 when an update is waiting, 1 on
                       error; --json: one JSON document
  update --plan [--json]
                       Read-only pre-update impact report: shows which
                       components would update, which services restart or stop
                       during the pre-update coordinated backup, rollback
                       safety and upgrade compatibility without modifying
                       files, pulling images or taking a backup
  self-update [--reset]
                       Update this Eigenmatrix git checkout safely under
                       umask 022 (git fetch + fast-forward pull + chmod go-w,
                       preserving config.env, integrations.env, custom/ and
                       .config-backups/). Pass --reset when upstream history
                       was rebased or squashed
  upgrade-check [--json]
                       Read-only release compatibility check: validates
                       release.json against DATA_DIR/.eigenmatrix-version,
                       schema versions and POSTGRES_MAJOR; exits 1 on
                       downgrade or incompatible state
  rollback [--to last-good|last-good.1|last-good.2] [--force]
                       Go back to the versions from before the last update, or
                       to a saved last-good state (shows a redacted settings
                       diff without overwriting config.env or integrations.env)

Media (see docs/storage.md)
  media                Where the media is, how much there is (uploaded here,
                       copies of other servers' media, link previews), the
                       disk it is on, how long copies are kept, and old
                       copies a move left or a restore set aside
  media move [--delete-old] [--force-space] [--accept-target]
                       After MEDIA_DIR was changed in config.env: stop the
                       homeserver, copy the media there and compare, switch
                       to it, start again. The old copy is kept, marked as
                       old, unless --delete-old (or asked at a terminal),
                       once the homeserver is ready. Cut short, run it again
                       (--accept-target: take the copy as it is when it
                       differs, after it was shown how)
  media adopt [--yes] [--old-lost]
                       Take what you copied into MEDIA_DIR yourself as the
                       media, after showing what the old place has that it
                       lacks (asks first): marks it, marks the old place as
                       an old copy, starts the server. The old place must be
                       readable (its disk mounted), unless --old-lost
  media delete-old [<folder>] [--yes]
                       Delete an old copy a move left (asks first; --yes:
                       without asking)
  media delete-old --set-aside [--yes]
                       Delete what restores set aside in the media folders
  media purge-remote <days>
                       Delete the copies of other servers' media that nobody
                       here opened for that many days, once (see
                       REMOTE_MEDIA_KEEP_DAYS for doing it all the time)
  media list --user <user> | --room <room_id> [--limit <n>] [--json]
                       List media uploaded by a user or referenced in a room
                       (see docs/admin.md)
  media quarantine <server>/<media_id> | --room <room_id> | --user <user>
                       Quarantine one media item, or all media of a room or
                       user, blocking downloads
  media unquarantine <server>/<media_id>
                       Remove quarantine from a media item
  media protect|unprotect <media_id>
                       Mark or unmark local media as protected from quarantine
  media delete <server>/<media_id> [--yes]
                       Permanently delete one media item via the Synapse admin
                       API (asks first; --yes without a terminal)

Backups
  backup [--no-media] [--output DIR] [--coordinated|--live] [--force-space]
                       Write one archive with the databases, keys, secrets,
                       bridges and media (into BACKUP_DIR unless --output);
                       encrypted once a backup key exists (see backup-key).
                       --coordinated stops the homeserver, the sign-in
                       service, bridges and webhooks while it is taken, so
                       that its parts are of one moment; --live stops none
                       of them (the default unless BACKUP_COORDINATED=true).
                       Refused when the disks are too full for it, before
                       anything stops; --force-space goes ahead all the same
  backup encrypt <archive>...
                       Encrypt archives made before encryption was on, and
                       delete the readable originals
  backup verify [archive] [--identity FILE|-] [--secrets-identity FILE|-] [--drill] [--force-space]
                       Check that an archive is intact (and decrypts with the
                       key, when encrypted) without changing the server.
                       --drill also restores every database dump into an
                       isolated scratch PostgreSQL container, checks table
                       counts, signing key and media count, and starts a
                       scratch homeserver with federation and bridges off to
                       check /health (see docs/backups.md)
  restore <archive> [--force] [--take-over] [--force-space] [--identity FILE|-] [--secrets-identity FILE|-]
                       Rebuild the server in DATA_DIR (and MEDIA_DIR) from an
                       archive and start it. --force sets an existing DATA_DIR
                       (and the media in MEDIA_DIR) aside first;
                       --force-space as for backup;
                       --take-over is as for up; an encrypted archive needs
                       its private key (--identity, BACKUP_IDENTITY, the
                       secrets key, or pasted at the terminal); encrypted
                       secrets theirs (see secrets)
  backup-key           Show whether backups are encrypted, to which keys, and
                       when a key was last shown to open one
  backup-key create [--save FILE] [--add|--replace] [--pq]
                       Make a backup key: from the next backup on, archives
                       are encrypted to it. The private key is shown once (or
                       written to FILE); store it away from this server
  backup-key add <public key>
                       Also encrypt to a key made elsewhere (age1...)
  backup-key check [--identity FILE] [archive]
                       Prove a key opens the newest encrypted archive (all of
                       it), without restoring
  backup-key off       Stop encrypting backups

Secrets (see docs/security.md)
  secrets              Show whether the secrets are kept encrypted on disk,
                       whether they are open, and which key opens them
  secrets enable --save FILE [--passphrase] | --identity FILE | --command CMD
                       Keep them encrypted on disk from now on, opened into
                       memory only while the server runs; the key: a new one
                       in FILE (optionally behind a passphrase), a key file,
                       or one a command prints (a password manager)
  secrets unlock [--identity FILE|-] [--no-prompt]
                       Open them into memory (after a reboot); --no-prompt
                       asks for nothing and exits 75 when the key needs a
                       person (a passphrase, a missing key file, ...)
  secrets lock         Stop the server and close them
  secrets save         Write what changed in the folder in memory to the
                       encrypted store now (status and doctor say when it
                       has changes the store does not)
  secrets rotate --save FILE [--passphrase] | --identity FILE | --command CMD
                       Encrypt them to a new key instead
  secrets add-key <public key>
                       Also encrypt them to a key kept elsewhere (age1...)
  secrets off          Back to readable files on disk
  secrets set <NAME>   Keep an external secret (such as DB_ADMIN_PASSWORD,
                       TURN_SHARED_SECRET, OIDC_CLIENT_SECRET, SMTP_PASSWORD,
                       REDIS_PASSWORD, AI_BOT_API_KEY, bot tokens, or database
                       passwords; see docs/security.md#secret-settings) in the
                       secrets folder instead of a settings file (asked for, or
                       read from standard input); starts again what uses it
  secrets move [<NAME>...]
                       Move those the settings files hold there, unchanged
  secrets unset <NAME>
                       Remove one from the secrets folder
  secrets renew --list
                       List the generated secrets active on this server that
                       can be renewed, and the identity/encryption keys that
                       are never renewed
  secrets renew <NAME>...
                       Regenerate one or more generated secrets, apply them
                       with 'up', and prove each old credential is refused by
                       its running service (exits non-zero if any proof fails)
  boot [--locked-command CMD]
                       For a boot script: open them without a person and
                       start the server; when that cannot be done, run
                       SECRETS_LOCKED_COMMAND (and CMD) once per boot and
                       exit 75. Not kept encrypted: only waits for the
                       services Docker starts

Accounts (see docs/users.md)
  user list [--all]           Accounts: admin, state, type, last seen
  user show <name>            One account: state, admin, email addresses, its
                              link to the sign-in provider
  user add <name> [--admin] [--generate]
                              Create an account (prompts for a password, or
                              --generate makes one up and shows it once)
  user password <name> [--generate] [--keep-sessions]
                              Set a new password; signs out every device
  user lock|unlock <name>     Stop or allow signing in (everything is kept)
  user suspend|unsuspend <name>
                              Read-only: may sign in and read, not send or join
  user devices <name> [--json]
                              List devices of an account (see docs/admin.md)
  user logout-device <name> <device_id>
                              Sign out one device of an account
  user logout-all <name> [--yes]
                              Sign out every device of an account (asks first;
                              --yes without a terminal)
  user deactivate <name> [--erase] [--yes]
                              Close an account (asks first); for good, but
                              with AUTH=mas, where reactivate opens it again
  user reactivate <name>      Open a deactivated account again (AUTH=mas)
  user admin <name> on|off    Grant or remove server admin rights
  user email <name> [<address> | --remove <address>]
                              List its email addresses, or add one (counted as
                              confirmed: where a password reset goes) or remove one
  user link <name> <subject>  Sign in to it through the sign-in provider
                              (OIDC_ISSUER) as the person with that subject
                              (the provider's id for them)
  user link --from-file <file>
                              The same for many: one "<name> <subject>" per
                              line, all checked first, none made if one is wrong
  user unlink <name>          Remove its link to the provider
  user unlink --all [--yes]   Remove every account's link (another provider)
  user sign-out <name>        End every session of the account
  user offboard <name> [--deactivate [--erase]] [--dry-run] [--yes]
                              Log out of enabled bridges, end Matrix sessions,
                              lock (or deactivate) the account, drop double
                              puppeting and print a per-area summary
  invite create [--uses N] [--expires DAYS|never]
                              A sign-up code (needs REGISTRATION=invite)
  invite list                 Invite codes and their use
  invite revoke <code>        Withdraw a code
  invite revoke --all-unused  Withdraw every code that can still be used

Sign-in (see docs/authentication.md)
  auth                        Who signs people in, the sign-in provider and the
                              addresses to register at it, whether passwords
                              sign in
  auth emergency on|off       The way back in when the provider cannot be
                              reached (PASSWORDS=false): on lets passwords sign
                              in until off (then: user password <admin>); off
                              lists the sessions opened meanwhile
  auth issuer-moved [--yes]   OIDC_ISSUER is the same provider at a new address:
                              the accounts keep their links (AUTH=synapse)

Sign-in through the Matrix Authentication Service (AUTH=mas; see docs/authentication.md)
  mas                         Show how this server signs people in, and where a
                              move to the sign-in service stands
  mas check                   Whether a server on Synapse's own sign-in can move
                              to the sign-in service, and what would carry over
                              (a trial of the move into a scratch database)
  mas migrate [--dry-run] [--no-backup]
                              Move its accounts, passwords and sessions there
                              and switch AUTH=mas: a backup first, the
                              homeserver stopped for the copy, checked after.
                              --dry-run copies into a scratch database only
  mas revert                  Back to Synapse's own sign-in, while the sign-in
                              service has not been used since the move

Email (SMTP_HOST; see docs/email.md)
  email                       Show how the server sends email, and who sends
                              which (the homeserver, the sign-in service)
  email password [--remove]   Keep the mail server's password (SMTP_USER's) in
                              the secrets folder (asked for, or read from
                              standard input); starts again what uses it
  email test <address>        Send one message to <address> through the mail
                              server, as the server would; no stack needed

An external database server (DATABASE=external; see docs/database.md)
  db sql [--with-verifiers]   Print the SQL that makes each part's role and
                              database there, for an administrator of yours
                              (without DB_ADMIN_USER they are yours to make);
                              with --with-verifiers also the lines that set
                              their passwords, as verifiers (never the
                              passwords themselves), and the markers that
                              tell eigenmatrix they are this server's
  db adopt [--yes]            Mark the roles and databases of this server's
                              names there that carry no marker as its own
                              (after a list, and a typed confirmation), so
                              that 'up' uses them; refused for a role that
                              may do more than log in to its own database

Between the reverse proxy and the stack (PROXY_CONTAINER, PROXY_TLS; see docs/reverse-proxy.md)
  proxy-attach                Make PROXY_NETWORK if it is missing and connect
                              the reverse proxy's container to it if it is not
                              on it (as 'up' does); silent when all is in
                              place. Exit 0: it was on it; 2: connected now;
                              1: could not
  proxy recipe <npm|caddy|nginx|traefik> [--output FILE]
                              Print (or write) a ready-to-paste external reverse
                              proxy configuration populated from your live
                              config.env and integrations.env
  proxy-tls                   Show the stack's certificate authority and
                              certificate: until when, for which names
  proxy-tls ca                Print the authority's certificate, which the
                              reverse proxy verifies the stack with
  proxy-tls renew [--new-ca]  Make a new certificate now (with --new-ca also
                              a new authority, which the proxy must be given)
                              and apply it as 'up' does

Web clients
  client list [--json]        List all 8 supported web clients with enabled,
                              installed, running, healthy, host, port, proxy
                              target, version and image status
  client enable <name> [--host <subdomain>] [--port <port>]
                              Validate unique subdomain and port and enable the
                              web client in config.env without starting it
  client install <name> [--host <subdomain>] [--port <port>]
                              Validate unique subdomain and port, enable the
                              web client in config.env, apply via 'up' and
                              print DNS and reverse proxy targets
  client disable <name>       Disable the web client in config.env and remove
                              its container and edge route while keeping its
                              host setting and files
  client uninstall <name> [--purge] [--yes]
                              Disable and remove the web client container and
                              edge route; --purge also removes its DATA_DIR
                              files and unsets its config.env entries
  client configure <name> [--host <subdomain>] [--port <port>]
                              Show the web client's configuration and proxy
                              target, or update its host/port and apply if
                              running
  client update [<name>]      Update one or all enabled web clients to the
                              latest pinned or channel build while preserving
                              rollback state
  client rollback [<name>]    Roll back one or all enabled web clients to their
                              previous recorded version or Commet bundle

Synapse worker topology (see docs/workers.md)
  topology list [--json]      List all built-in Synapse worker topology presets
                              and any saved custom topologies
  topology status [--json]    Show configured vs running topology, drift,
                              per-worker live status and restart counts,
                              replication, PostgreSQL connections, Redis health,
                              and advisory alerts
  topology recommend [options] [--json]
                              Detect cgroup-aware host CPU/RAM and recommend a
                              workload-appropriate Synapse worker topology
                              (--users, --active-users, --devices-per-user,
                              --federation, --large-rooms, --bridges,
                              --bridge-backfill, --media, --preference)
  recommend [options] [--json]
                              Probe host CPU, RAM, disk, and OS and recommend
                              a complete auto-configured stack (engine plus
                              hardware-tuned topology) for auto, synapse,
                              tuwunel, or continuwuity (--homeserver, --users,
                              --federation, --bridges, --calls, --mas, --media,
                              --preference)
  topology set <preset|custom|custom:<name>> [options] [--dry-run]
                              Validate and atomically update topology settings
                              in config.env without restarting containers
                              (--client, --generic, --fed-reader, --fed-sender,
                              --event-persister, --media, --appservice,
                              --background, --redis, --mem-limit,
                              --main-mem-limit, --cpus, --cp-max,
                              --stream-writers)
  topology details [--json]   Show a read-only, secret-redacted view of derived
                              worker services, ports, instance_map,
                              stream_writers, Redis dependency, and database pool
  topology save-custom <name>
                              Save the currently resolved worker topology as a
                              named custom topology under DATA_DIR/topologies/
  topology delete-custom <name>
                              Delete a saved named custom topology from
                              DATA_DIR/topologies/

Redis / Valkey bus (see docs/workers.md)
  redis status [--json]       Show effective Redis mode, dependents, settings,
                              retained data status, and live health metrics
  redis check [--json]        Validate Redis DNS, TCP, TLS, auth, version,
                              non-cluster mode, DB, and Pub/Sub from the
                              container network (read-only; never modifies keys)
  redis purge-data [--yes]    Delete retained DATA_DIR/valkey after disabling
                              or migrating away from managed Valkey

Administration
  bridge list                 Show running and available bridges, and who may
                              use each
  bridge show <name>          Show who may use a bridge, its admins, relay
                              mode, history, double puppeting and encryption,
                              as set and as in its config now, and its
                              custom file
  bridge health [--json]      Check live container health, registration
                              validity, Synapse appservice ping, and encryption
                              for every enabled bridge and matrix-hookshot
  bridge double-puppet allow <ID>
                              Let double puppeting act for an account again
                              that 'user lock' or 'user deactivate' took out
                              of it (checked first; the homeserver restarts)
  bridge double-puppet remove <ID>
                              Take an account out of double puppeting at once
                              (only the homeserver restarts; checked after)
  bridge double-puppet rotate [--sign-out]
                              A new token for double puppeting; --sign-out
                              also ends every session of the listed accounts
  doctor [--json]      Check DNS, the lookup files, federation, the TURN
                       relay, calls and webhooks through their public names,
                       how the reverse proxy reaches the stack, which
                       custom files are in effect, admin
                       access for the account commands, the last
                       backup and whether backups are encrypted, and
                       whether the data, the backups and swap are on
                       encrypted storage, and the data and the backups on
                       storage that survives a reboot (on Unraid
                       also the Appdata Backup plugin's settings). --json: one
                       JSON document, each check with a stable id
  diagnose [--output FILE] [--anonymize] [--keep-ids]
                       Write one archive (600) to attach to a report of a
                       problem: versions, the host, status, doctor, the
                       settings and configuration, the last lines of each
                       service's log; secrets, tokens, addresses and user
                       names replaced (--keep-ids keeps addresses and user
                       names, --anonymize also replaces the server's names).
                       Read it before you share it (docs/troubleshooting.md)
  troubleshoot [--json]
                       Run bounded DNS, federation, TLS certificate and recent
                       container error probes (secrets masked; works even
                       before 'up' for DNS and certificates; see docs/admin.md)

Moderation & Operations (see docs/admin.md)
  room list [--search <q>] [--limit <n>] [--json]
                       List rooms on this server (with optional search filter)
  room show <room_id> [--json]
                       Show room details, members and block status
  room join <room_id> <user>
                       Join a local user to a room
  room make-admin <room_id> <user>
                       Grant room admin (power level 100) to a local user
  room block|unblock <room_id>
                       Block or unblock a room
  room delete <room_id> [--purge] [--block] [--yes]
                       Delete a room via the Synapse admin API (asks first;
                       --yes without a terminal)
  report list [--limit <n>] [--json]
                       List user-submitted abuse and event reports
  report show <report_id> [--json]
                       Show full details of one event report
  report delete <report_id> [--yes]
                       Delete an event report (asks first; --yes without a
                       terminal)
  federation list [--limit <n>] [--json]
                       List remote federation destinations and retry state
  federation show <destination> [--json]
                       Show federation state for one remote server
  federation reset <destination>
                       Reset federation retry backoff for a remote server
  stats [--json]       Show aggregated user, room, media and federation counts

Custom files (custom/ next to config.env; see docs/customizing.md)
  config check         Merge and check custom/synapse.yaml, custom/element.json
                       and custom/element-assets as 'up' would, Synapse's own
                       check included, writing nothing; exit 1 when one is
                       refused
  config plan [--diff] [--json]
                       Render into a private temporary directory and report
                       what 'up' would change and which services would restart,
                       update, be created or be removed, without writing any
                       file or touching any container. --diff: show redacted
                       unified diffs of changed configuration files; --json:
                       one JSON document (see docs/customizing.md)
  config show synapse|element|<bridge>|webhooks [--generated-only]
                       Print a service's rendered configuration as it was
                       written (secrets hidden); on standard error, whether a
                       custom file changed since. --generated-only: what
                       eigenmatrix generates from the settings, without the
                       custom file
  config explain synapse|element|<bridge> <key>
                       Say where the value of a key comes from: a setting,
                       eigenmatrix itself, a custom file and its line, or the
                       program's own default. A key is written as in
                       eigenmatrix_remove: a.b.c, or a JSON list of its parts
  config state [--json]
                       Show redacted configuration state (file paths,
                       existence, initialisation, secrets lock state and
                       redacted settings values); works before config.env
                       exists

Other
  init                 Generate secrets, keys and configuration without starting
  render               Re-generate configuration without applying it
  settings [--json]    List every setting config.env and integrations.env may
                       hold, with its file, kind of value, default and
                       description (--json: schema-1 JSON with bridge
                       capabilities)
  version [--json]     Show this tool's version, and the commit of its git
                       checkout (+changes when a tracked file differs from
                       it); also --version. --json: schema-1 JSON with
                       release metadata and installed version (works without
                       config.env)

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
EOF
}

