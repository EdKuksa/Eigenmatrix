# Bridges

A bridge connects your Matrix account to another chat network, so those
conversations appear as Matrix rooms. Eigenmatrix manages 15 bridges: 12 from
the mautrix family (WhatsApp, Signal, Telegram, Discord, Slack, Google
Messages, Google Voice, Meta, Twitter/X, Bluesky, LinkedIn, and iMessage) plus
three non-mautrix bridges — Heisenbridge (IRC), Steam (`matrix-steam-bridge`),
and Postmoogle (Email).

This page covers what is shared across bridges: switching one on and off, its
files, settings, versions, and what to know before you start. Each bridge also
has a page of its own on how to log in and use it; see
[The bridges](#the-bridges) below.

## Where the settings go

Bridges are optional, so their settings go in the second settings file,
`integrations.env`, next to `config.env`; webhooks
([webhooks.md](../webhooks.md)) and ecosystem bots
([ecosystem.md](../ecosystem.md)) use the same file. If you want no bridges or
integrations, you never create it. To start using bridges:

    cp integrations.example.env integrations.env

Every setting on this page goes in that file; in `config.env` it is
refused. How the two files work together:
[concepts.md](../concepts.md#the-two-settings-files).

## Turning bridges on and off

Every available bridge has a line in `integrations.example.env`, switched
off:

    BRIDGE_WHATSAPP=false     # WhatsApp
    BRIDGE_SIGNAL=false       # Signal
    BRIDGE_TELEGRAM=false     # Telegram (also needs API credentials)
    BRIDGE_DISCORD=false      # Discord
    BRIDGE_SLACK=false        # Slack
    BRIDGE_GMESSAGES=false    # Google Messages (SMS and RCS)
    BRIDGE_META=false         # Facebook Messenger (Instagram: see meta.md)
    BRIDGE_TWITTER=false      # Twitter / X direct messages
    BRIDGE_BLUESKY=false      # Bluesky direct messages
    BRIDGE_LINKEDIN=false     # LinkedIn messages
    BRIDGE_IMESSAGE=false     # iMessage: needs a Mac, see imessage.md
    BRIDGE_GVOICE=false       # Google Voice (SMS, MMS, calls)
    BRIDGE_IRC=false          # IRC (Heisenbridge bouncer-style bridge)
    BRIDGE_STEAM=false        # Steam (friends and direct messages)
    BRIDGE_EMAIL=false        # Email (Postmoogle SMTP-to-Matrix bridge)

Set the ones you want to `true` and run:

    ./eigenmatrix up

That is the whole procedure. `up` sets up any bridge that is switched on and
not running yet, and stops any running bridge you switched off. To see the
current state:

    ./eigenmatrix bridge list
    ./eigenmatrix bridge show <name>
    ./eigenmatrix bridge health
    ./eigenmatrix bridge health --json

Which bridges run in the automated test suite is in the table under
[The bridges](#the-bridges). iMessage, IRC, Steam, and Email have special
requirements; see their individual pages before switching them on.

## What happens when a bridge is added

1. **Database:** Every bridge except **iMessage** (SQLite) and **IRC**
   (Heisenbridge, stateless) gets a PostgreSQL database of its own,
   `synapse_bridge_<name>` (with an external database, `DB_NAME_bridge_<name>`),
   and a role of the same name that owns it and may open no other database
   ([database.md](../database.md#one-role-per-part)). On an external server
   without an administrator you make them as `eigenmatrix db sql` prints
   ([database.md](../database.md#without-an-administrator)). If the bundled
   database server is not running yet, it is started on its own first.
2. **Configuration and registration:**
   - **The 12 mautrix bridges:** Eigenmatrix builds `config.yaml` from the
     image's example config, the managed settings, and your
     `custom/bridges/<name>.yaml` if present, writes it into
     `SECRETS_DIR/bridges/<name>/`, and runs the image to generate
     `registration.yaml` from it ([What the tool manages](#what-the-tool-manages)).
   - **Heisenbridge (`irc`), Steam (`steam`), and Postmoogle (`email`):**
     Eigenmatrix renders their configuration and `registration.yaml` directly
     from `integrations.env` (no image-driven YAML merge and no
     `custom/bridges/<name>.yaml`).
3. **Registration install and start:** The registration is copied into
   `SECRETS_DIR/appservices/<name>.yaml`, the homeserver starts or restarts
   once to load it, and the bridge starts once the homeserver is healthy.

All of this happens before `up` starts or recreates any container, so the
homeserver starts once with everything it reads at start in place. Because the
homeserver reads registrations only at startup, it restarts whenever any
registration changes or a bridge is switched on or off. Nothing else restarts
for it. See [What restarts when](../updating.md#what-restarts-when).

### Where a bridge's files are

Bridge tokens, database passwords, and generated keys live inside the secrets
folder (`DATA_DIR/secrets/bridges/` or `SECRETS_DIR/bridges/`), never in
`compose.yaml` or `DATA_DIR/bridges/`:

| Bridge group | In `SECRETS_DIR/bridges/` | Container mount | In `DATA_DIR/bridges/<name>/` |
|---|---|---|---|
| 12 mautrix bridges | `<name>/config.yaml`, `<name>/registration.yaml` (`.disabled` when off), `<name>.db_password` (except iMessage) | `/data` (read-write) | `/bridge`: file logs (`logs/bridge.log`, Discord `logs/mautrix-discord.log`, none for iMessage) and iMessage's SQLite DB (`mautrix-imessage.db`) |
| Steam (`steam`) | `steam/config.yaml`, `steam/registration.yaml` (`.disabled` when off), `steam.keys` (mode 600, outside container mount), `steam.db_password` | `/data` (read-write) | `/bridge` (stdout logging only) |
| IRC (`irc`, Heisenbridge) | `irc/registration.yaml` (`.disabled` when off) | `/data` (**read-only**) | No database and no file logs (configured via CLI flags; state lives in Matrix) |
| Email (`email`, Postmoogle) | `email/.env`, `email/registration.yaml` (`.disabled` when off), `email.bot_password`, `email.data_secret`, `email.db_password` (outside container mount) | `/data` (**read-only**) | No file logs (dedicated PostgreSQL DB; optional relay password via `secrets set`) |

Each bridge's folder in the secrets folder is mode `700`, owned by the
services' user (`RUN_UID:RUN_GID`), with files at most `600`. Its container
receives only its own subfolder (`bridges/<name>/`); extra root-owned secret
files (`<name>.db_password`, `steam.keys`, `email.bot_password`,
`email.data_secret`) stay outside container-mounted folders.

While secrets are [kept encrypted](../security.md#secrets-kept-encrypted-on-disk),
the secrets folder lives in memory
(`/run/eigenmatrix/<COMPOSE_PROJECT>-<id>/bridges/<name>/`) and in the
encrypted store, never on disk; what a mautrix bridge rewrites when it starts
is sealed back to the store by `up` or the next `eigenmatrix` command. Helper
containers that build or validate configs mount only the bridge's folder and
an in-memory tmpfs for temporary writes: nothing is written to a Docker volume
or container layer
([security.md](../security.md#the-containers-eigenmatrix-starts)).

**Logging:**
- The 10 bridgev2 mautrix bridges (`whatsapp`, `signal`, `telegram`, `slack`,
  `gmessages`, `meta`, `twitter`, `bluesky`, `linkedin`, `gvoice`) log at level
  `debug` to the console (`eigenmatrix logs bridge-<name>`) and to
  `DATA_DIR/bridges/<name>/logs/bridge.log` (`/bridge/logs/bridge.log`).
- Discord logs to the console and `DATA_DIR/bridges/discord/logs/mautrix-discord.log`.
- iMessage logs to the console only (its file log is disabled so nothing is
  written under `/data`).
- Heisenbridge (`irc`), Steam (`steam`, level `info`), and Postmoogle
  (`email`, level `INFO`) log to container stdout/stderr only
  (`eigenmatrix logs bridge-<name>`).

For mautrix bridges, `logging.writers` is managed by eigenmatrix so file logs
never land in the secrets folder. A bridge's sign-in session to the remote
network is stored in its database (`synapse_bridge_<name>`, or
`DATA_DIR/bridges/imessage/mautrix-imessage.db` for iMessage), not in
`config.yaml` ([security.md](../security.md#what-still-holds-a-secret-and-why)).

## Logging in to a bridge

Logging in belongs to each person and happens inside Matrix rather than in
`integrations.env`:

1. Start a direct chat with the bridge's bot (`up` prints its Matrix ID, for
   example `@whatsappbot:example.com`).
2. Send `help` to see what the bot offers.
3. Send the bridge's login command and follow the bot's instructions.

The first direct chat you open with a mautrix or Steam bot becomes your
*management room*, where commands need no prefix. In any other room, prefix
commands with the bridge's prefix (for example `!wa help`). Heisenbridge
(`irc`) and Postmoogle (`email`) are managed directly in Matrix without a
remote account login step; iMessage requires no Matrix login.

| Bridge | Send to the bot | Then |
|---|---|---|
| [WhatsApp](whatsapp.md) | `login qr` (or `login phone`) | Scan the code under Linked devices in WhatsApp on the phone |
| [Signal](signal.md) | `login` | Scan the code under Linked Devices in Signal on the phone |
| [Telegram](telegram.md) | `login qr`, `login phone <number>` or `login bot <token>` | Scan under Settings, Devices, Link Desktop Device, or enter the code Telegram sends |
| [Discord](discord.md) | `login-qr`, `login-token user <token>` or `login-token bot <token>` | Scan with the Discord mobile app and approve, or paste a token |
| [Slack](slack.md) | `login token <token> <cookie>` or `login app` | Values from the Slack web app, or from a Slack app you create |
| [Google Messages](gmessages.md) | `login google` | Paste a request copied from the browser, then tap an emoji on the phone |
| [Google Voice](gvoice.md) | `login` | Paste Google Voice session cookies copied from a private browser window |
| [Facebook Messenger](meta.md) | `login facebook` or `login messenger` | Paste a request copied from the browser |
| [Twitter / X](twitter.md) | `login cookies <ct0> <auth_token>` | Two cookie values from the website |
| [Bluesky](bluesky.md) | `login` | Answer the bot: server, handle or email, password |
| [LinkedIn](linkedin.md) | `login cookies` | Paste a request copied from the browser |
| [iMessage](imessage.md) | nothing | No login; set up BlueBubbles Server on the Mac and settings in `integrations.env` |
| [IRC (Heisenbridge)](irc.md) | `addnet` / `addserver` / `open <network>` | Manage IRC networks in Matrix DM with `@heisenbridge:example.com` |
| [Steam](steam.md) | `login` | Sign in with your Steam account and Steam Guard confirmation |
| [Email (Postmoogle)](email.md) | `!pm mailbox <name>` | Invite `@postmoogle:example.com` to a room and bind a mailbox under `BRIDGE_EMAIL_DOMAIN` |

## The bridges

Nine of the 15 bridges run in the automated test suite (`test/run.sh`):
WhatsApp and Signal across the core, permissions, encryption, double-puppeting,
and backup/restore scenarios; Telegram, Discord, and iMessage in `bridge-list`
(and `secret-settings`); and Google Voice, Heisenbridge IRC, Steam, and
Postmoogle Email in `new-bridges`. No bridge is logged in to a real third-party
network in CI, so remote messaging flows are not automated.

| Page | Network | How you log in | Tested with this tool |
|---|---|---|---|
| [whatsapp.md](whatsapp.md) | WhatsApp chats and groups | QR code or pairing code from the phone | Started in CI; bot answered, permissions, E2BE, double puppeting, encrypted secrets, backup/restore |
| [signal.md](signal.md) | Signal chats and groups | QR code from the phone | Started in CI; bot answered, permissions, E2BE, double puppeting, encrypted secrets, backup/restore |
| [telegram.md](telegram.md) | Telegram chats, groups and channels | QR code, phone code or bot token; needs API keys first | Started in CI (`bridge-list`, `secret-settings`); container bounds, appservice ping, idempotent `up` |
| [discord.md](discord.md) | Discord DMs, servers and channels | QR code from the app, or a token | Started in CI (`bridge-list`); container bounds, appservice ping, idempotent `up`, bot answered |
| [slack.md](slack.md) | Slack channels and DMs | Token and cookie from the web app, or a Slack app | Settings validated; container not started in CI |
| [gmessages.md](gmessages.md) | SMS and RCS through Google Messages on an Android phone | Browser cookies, then a tap on the phone | Settings validated; container not started in CI |
| [gvoice.md](gvoice.md) | Google Voice SMS and MMS (with call/voicemail notes) | Browser cookies | Started in CI (`new-bridges`); container bounds, DB, appservice ping, `bridge health` |
| [meta.md](meta.md) | Facebook Messenger (Instagram is a separate bridge) | Browser cookies | Settings validated; container not started in CI |
| [twitter.md](twitter.md) | Twitter / X direct messages | Two browser cookies | Settings validated (including E2BE refusal); container not started in CI |
| [bluesky.md](bluesky.md) | Bluesky direct messages | Handle and password | Settings validated; container not started in CI |
| [linkedin.md](linkedin.md) | LinkedIn messages | Browser cookies | Settings validated; container not started in CI |
| [imessage.md](imessage.md) | iMessage, through a Mac | No login; BlueBubbles Server on a Mac | Started in CI (`bridge-list`); SQLite DB, container bounds, appservice ping, bot answered (no Mac) |
| [irc.md](irc.md) | IRC networks via Heisenbridge | Managed in Matrix DM with `@heisenbridge` | Started in CI (`new-bridges`); stateless (no DB), container bounds, appservice ping, `bridge health` |
| [steam.md](steam.md) | Steam friends and direct messages | Steam login and Steam Guard | Started in CI (`new-bridges`); `steam.keys` isolation, DB, container bounds, appservice ping, `bridge health` |
| [email.md](email.md) | Email mailboxes via Postmoogle SMTP | Create mailboxes via `!pm` commands | Started in CI (`new-bridges`); DB, secret isolation, SMTP 220 banner, `AUTH=mas` refusal, `bridge health` |

The six mautrix bridgev2 bridges not started in CI share the same image layout
and config builder as WhatsApp, Signal, Telegram, and Google Voice, but their
runtime behavior against upstream services is not exercised in the test suite.

### What every bridge page leaves out

Each bridge page covers what it bridges, switching it on, logging in, using it,
logging out, its limits and risks, how far it is tested, and upstream sources.
What is shared across bridges is documented once here:

- **Settings, versions, and switching off:** [Settings](#settings),
  [Versions](#versions), [Switching a bridge off](#switching-a-bridge-off).
- **Switching it on:** `BRIDGE_<NAME>=true` in `integrations.env`, then
  `./eigenmatrix up`. A bridge page lists extra settings only when its bridge
  requires or offers them.
- **Access control, relay mode, history, double puppeting, and encryption:**
  [Who may use a bridge](#who-may-use-a-bridge), [Relay mode](#relay-mode),
  [Message history](#message-history), [Double puppeting](#double-puppeting),
  [Encryption](#encryption). Each page notes in one line how history behaves on
  that network.
- **Logging out:**
  - Mautrix bridgev2 bridges and Steam: send `list-logins` to see your login
    ID, then `logout <login ID>`.
  - Discord: send `logout`.
  - iMessage: no login step; switch `BRIDGE_IMESSAGE=false` or stop BlueBubbles.
  - IRC (Heisenbridge): remove networks/servers (`delserver`, `delnet`) in DM
    with `@heisenbridge`.
  - Email (Postmoogle): unbind mailboxes with `!pm delete` or remove
    `@postmoogle` from the room.
- **Commands:** For bridges not logged in to a live network in CI, send `help`
  to the bot to confirm the exact commands offered by your running version.

## Settings

All settings below go in `integrations.env` (except secret-store-only values,
stored via `./eigenmatrix secrets set`):

| Setting | Meaning |
|---|---|
| `BRIDGE_<NAME>` | `true` or `false`: whether that bridge runs |
| `BRIDGE_ADMIN` | Default admins for bridges without their own `BRIDGE_<NAME>_ADMINS`: full Matrix IDs (`@alice:example.com`) and whole servers (`*:example.com`), separated by spaces or commas, or `none`. `*` alone and bare server names are refused. (Used as the fallback first MXID for `BRIDGE_IRC_OWNER`, and as default for `BRIDGE_EMAIL_ADMINS`; not used by iMessage.) |
| `BRIDGE_<NAME>_USERS` | Who may log in to that bridge: `all` (default: every local account on `MATRIX_SERVER_NAME`), or full Matrix IDs and `*:example.com`, separated by spaces or commas. Refused for `imessage`, `irc`, and `email`. See [Who may use a bridge](#who-may-use-a-bridge) |
| `BRIDGE_<NAME>_ADMINS` | Who may administer that bridge, in the same form, or `none`; unset falls back to `BRIDGE_ADMIN`. Refused for `imessage` and `irc`. (For `email`, sets Postmoogle's admin list.) |
| `BRIDGE_<NAME>_RELAY` | `true` lets a bridge admin enable relay mode in a room; `false` (default): off. Refused for `discord`, `imessage`, `irc`, and `email`. See [Relay mode](#relay-mode) |
| `BRIDGE_<NAME>_HISTORY` | History imported when a chat is first bridged: `none`, `recent`, or `1` to `10000` messages. `recent` is refused for `discord`; all values are refused for `irc` and `email`. See [Message history](#message-history) |
| `BRIDGE_ENCRYPTION`, `BRIDGE_<NAME>_ENCRYPTION` | Managed end-to-bridge encryption (`msc4190`): `off` (default), `on`, or `required`; per-bridge overrides global. Requires Synapse 1.141+; refused for `imessage`, `twitter`, `irc`, and `email`. See [Encryption](#encryption) |
| `BRIDGE_DOUBLE_PUPPET`, `BRIDGE_DOUBLE_PUPPET_USERS`, `BRIDGE_DOUBLE_PUPPET_ADMINS` | Double puppeting for explicitly listed local accounts. Not supported for `imessage`, `irc`, or `email`. See [Double puppeting](#double-puppeting) |
| `BRIDGE_TELEGRAM_API_ID` | Telegram only, required: your Telegram app's `api_id`. Its `api_hash` (`BRIDGE_TELEGRAM_API_HASH`) is stored via `./eigenmatrix secrets set BRIDGE_TELEGRAM_API_HASH`. See [telegram.md](telegram.md) |
| `BRIDGE_IMESSAGE_USER`, `BRIDGE_IMESSAGE_BLUEBUBBLES_URL`, `BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD` | iMessage only, all required (password may be kept via `./eigenmatrix secrets set BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD`). See [imessage.md](imessage.md) |
| `BRIDGE_IRC_OWNER` | IRC (Heisenbridge) only: Matrix user ID of the bridge owner (defaults to first Matrix ID in `BRIDGE_ADMIN`, or first local user to DM `@heisenbridge`). See [irc.md](irc.md) |
| `BRIDGE_IRC_PORT` | IRC (Heisenbridge) only: internal appservice TCP port inside the stack network (default `9898`; must be `1024` or higher) |
| `BRIDGE_IRC_IDENTD` | IRC (Heisenbridge) only: `true` or `false` (default `false`) to enable the built-in identd listener on port 113 inside the container |
| `BRIDGE_EMAIL_DOMAIN` | Email (Postmoogle) only: mail domain for bridged mailboxes (defaults to `MATRIX_SERVER_NAME`). See [email.md](email.md) |
| `BRIDGE_EMAIL_SMTP_PORT` | Email (Postmoogle) only: local TCP port published on `BIND_ADDRESS` for incoming SMTP (default `2525`; must be `1024` or higher) |
| `BRIDGE_EMAIL_MAX_SIZE` | Email (Postmoogle) only: maximum email size in MB (default `10`; minimum `1`) |
| `BRIDGE_EMAIL_RELAY_HOST`, `BRIDGE_EMAIL_RELAY_PORT`, `BRIDGE_EMAIL_RELAY_USERNAME` | Email (Postmoogle) only: optional outbound SMTP smart host, TCP port (default `587`), and username. Store the optional relay password via `./eigenmatrix secrets set BRIDGE_EMAIL_RELAY_PASSWORD` (never in `integrations.env`) |
| `BRIDGE_<NAME>_VERSION` | Pin that bridge to a version tag |
| `BRIDGE_<NAME>_IMAGE` | Override the full container image reference for that bridge |

`<NAME>` is the bridge name in capitals, for example `BRIDGE_WHATSAPP_VERSION`.
The value format for every setting is in [reference.md](../reference.md#bridges).

Any other setting starting with `BRIDGE_`, in either file, stops `eigenmatrix`
with an error naming it, its file, and the closest valid name if there is one
([concepts.md](../concepts.md#nothing-is-silently-ignored)).

### Bridge-specific settings

For the **12 mautrix bridges**, extra YAML keys go in
`custom/bridges/<name>.yaml` next to `config.env`
([customizing.md](../customizing.md#the-bridges-custombridges)):

    # custom/bridges/whatsapp.yaml
    bridge:
      command_prefix: "!wa"

It is merged into `config.yaml` at every `up`, and
`./eigenmatrix config explain <name> <key>` shows where any key comes from.

Heisenbridge (`irc`), Steam (`steam`), and Postmoogle (`email`) render their
configuration directly from `integrations.env` rather than merging a
`custom/bridges/<name>.yaml` file. For those three bridges,
`config explain <name>` and `config show --generated-only <name>` are refused.
`./eigenmatrix config show <name>` works for all 15 bridges with secrets hidden
(showing `registration.yaml` for `irc`, `.env` for `email`, and `config.yaml`
for `steam` and the 12 mautrix bridges).

### What the tool manages

For the **12 mautrix bridges**, at every `up` eigenmatrix builds `config.yaml`
afresh from the image's example config, the managed settings below, and your
`custom/bridges/<name>.yaml`, then validates it with the bridge image in a
network-disabled container. Any hand edit to `config.yaml` is overwritten at
the next `up`, and removing a key from `custom/bridges/<name>.yaml` returns it
to the bridge's default. Random keys the bridge generated on first start
(encryption `pickle_key`, `provisioning.shared_secret`, media signing keys,
Discord's `avatar_proxy_key`) are preserved from the existing `config.yaml`.

For **Heisenbridge (`irc`)**, **Steam (`steam`)**, and **Postmoogle (`email`)**,
eigenmatrix renders `registration.yaml` and the bridge's config file (`.env`
for `email`, `config.yaml` for `steam`, CLI flags for `irc`) directly from
`integrations.env` on every `up`, preserving `as_token`/`hs_token` and
persisted keys (`SECRETS_DIR/bridges/steam.keys`, `email.bot_password`,
`email.data_secret`).

For the 12 mautrix bridges, eigenmatrix owns these keys and refuses a custom
file that sets any of them
([customizing.md](../customizing.md#the-bridges-custombridges) lists all
refused and warned keys):

| Key | Comes from |
|---|---|
| `homeserver.address` | the tool: the homeserver of this stack |
| `homeserver.domain` | `MATRIX_SERVER_NAME` |
| `appservice.address` | the tool, from the port of the image's example config |
| `appservice.hostname`, `appservice.port` | the tool |
| `bridge.permissions` | `BRIDGE_<NAME>_USERS`, `BRIDGE_<NAME>_ADMINS`, and `BRIDGE_ADMIN` ([Who may use a bridge](#who-may-use-a-bridge)) |
| `bridge.relay.enabled`, `bridge.relay.admin_only`, `bridge.relay.default_relays` (not Discord) | `BRIDGE_<NAME>_RELAY` |
| `backfill.enabled`, `backfill.max_initial_messages` (Discord: `bridge.backfill.forward_limits.initial`) | `BRIDGE_<NAME>_HISTORY` |
| `encryption.allow`, `encryption.default`, `encryption.require`, `encryption.msc4190`, `encryption.self_sign`, `encryption.appservice` (Discord: `bridge.encryption.{allow,default,require,msc4190,appservice}`; not iMessage or Twitter) | `BRIDGE_ENCRYPTION` and `BRIDGE_<NAME>_ENCRYPTION` ([Encryption](#encryption)) |
| `double_puppet.secrets` (Discord: `bridge.login_shared_secret_map`) | `BRIDGE_DOUBLE_PUPPET` and `BRIDGE_DOUBLE_PUPPET_USERS`: double puppeting's token from the secrets folder, or empty |
| `double_puppet.servers`, `double_puppet.allow_discovery` (Discord: `bridge.double_puppet_server_map`, `bridge.double_puppet_allow_discovery`; iMessage: `bridge.double_puppet_server_url`) | the tool: none, and off (double puppeting for this server only) |
| `database.type`, `database.uri` (Discord: `appservice.database.type`, `appservice.database.uri`) | `DATABASE` and `DB_*` settings |
| `appservice.as_token`, `appservice.hs_token` | the bridge's registration |
| `network.api_id`, `network.api_hash` (Telegram) | `BRIDGE_TELEGRAM_API_ID`, `BRIDGE_TELEGRAM_API_HASH` |
| `logging.writers` (Discord also `logging.directory`, `logging.file_name_format`) | the tool: redirects file logs to `/bridge/logs/` |

For iMessage, the managed keys are `homeserver.address`, `homeserver.domain`,
`homeserver.websocket_proxy`, `appservice.hostname`, `appservice.port`,
`appservice.database`, `imessage.platform`, `imessage.bluebubbles_url`,
`imessage.bluebubbles_password`, `bridge.user`, `bridge.relay`,
`bridge.backfill.enable`, `bridge.backfill.initial_limit`,
`appservice.as_token`, `appservice.hs_token`, and `logging.writers`
([imessage.md](imessage.md)).

The bridge's `appservice.id`, bot username, and user name template are not
refused in a mautrix custom file, but changing them requires `--reregister`
([Settings that are in the registration](#settings-that-are-in-the-registration)).

A mautrix bridge rewrites `config.yaml` at startup, so `up` never edits the
file under a running bridge:

- It compares the semantic content of the new config with the current one; if
  unchanged, nothing is written and the bridge is not restarted.
- If changed, `up` stops that bridge, replaces `config.yaml` atomically (owned
  by `RUN_UID:RUN_GID`, mode `600`), and starts the bridge again.
- Before starting a mautrix bridge whose config changed, `up` marks
  `config.yaml` with mtime `2000-01-01 00:00 UTC` so it can detect when the
  bridge has read and rewritten it, then verifies every managed key survived
  startup (failing on `up` or warning on `update`/`rollback` if a key was
  dropped or the bridge did not read its config within two minutes).
- Afterwards `up` verifies that Synapse accepts each bridge's token and can
  reach the bridge (an appservice ping, or whoami + SMTP listener check for
  Postmoogle), warning if an existing bridge does not answer within two minutes
  and failing if a newly registered or re-registered bridge fails.

A changed setting that does not alter the registration restarts only that
bridge, not Synapse.

To inspect a bridge's live config with secrets hidden, run
`./eigenmatrix config show <name>`.

### Settings that are in the registration

A mautrix bridge writes `registration.yaml` from its config when set up, and
Synapse loads it at startup. On every `up`, eigenmatrix lets each mautrix
bridge's image generate a throwaway registration from the candidate config
(without touching the running bridge) and compares it semantically with the
active registration. If unchanged, nothing is written and nothing restarts.

| Setting in `config.yaml` | What it is in the registration | On a change |
|---|---|---|
| `appservice.address` (from `appservice.port`) | `url`, where the homeserver reaches the bridge | updated automatically by `up` |
| `appservice.ephemeral_events` | `receive_ephemeral` or `push_ephemeral`, and `de.sorunome.msc2409.push_ephemeral` | updated automatically by `up` |
| `encryption.appservice` (bridgev2 only) | `org.matrix.msc3202` | updated automatically by `up` |
| `encryption.msc4190` (`bridge.encryption.msc4190` on Discord; not iMessage) | `io.element.msc4190` | updated automatically by `up` |
| `appservice.bot.username` | the bot's entry in `namespaces.users` | refused unless confirmed |
| `appservice.username_template` (`bridge.username_template` on Discord/iMessage) | bridged users' entry in `namespaces.users` | refused unless confirmed |
| `appservice.id` | `id` | refused unless confirmed |
| `homeserver.domain` (`MATRIX_SERVER_NAME`) | both entries in `namespaces.users` | refused unless confirmed |

For iMessage, eigenmatrix fills in `url` (`http://bridge-imessage:29332`)
because the image leaves it empty. For Heisenbridge (`irc`), Steam (`steam`),
and Postmoogle (`email`), eigenmatrix renders `registration.yaml` directly
(keeping existing `as_token`/`hs_token`), updating Synapse automatically if a
registration field changes (such as `BRIDGE_IRC_PORT` or `BRIDGE_STEAM_ENCRYPTION`).

**Updated automatically by `up`:** the bridge stops, the new registration is
written keeping the existing `as_token`, `hs_token`, and `sender_localpart`,
Synapse's copy is updated, Synapse restarts once, and the bridge starts after
it.

**Refused unless confirmed (mautrix bridges):** changing the bot username, user
name template, or appservice `id` strands existing bot rooms, ghost users, or
database records:

- **Bot username:** the old bot stays in existing rooms while the new bot is
  not in them.
- **User name template:** existing ghosts stay in rooms while the bridge creates
  duplicate ghosts under the new template.
- **Appservice `id`:** bridgev2 bridges key logins, rooms, and ghosts by `id`,
  so a new `id` starts empty while old rows sit unused in the database.

`up` stops before changing anything and shows the old and new values. Undo the
change in `custom/bridges/<name>.yaml`, or confirm explicitly (best before
anyone logs in):

    ./eigenmatrix up --reregister <name>

`update` and `rollback` never apply an orphaning registration change: they
leave that bridge unchanged and warn.

## Who may use a bridge

Access control depends on the bridge family:

- **11 mautrix bridges (all except iMessage) and Steam (`steam`):** set
  `BRIDGE_<NAME>_USERS` and `BRIDGE_<NAME>_ADMINS` (or global `BRIDGE_ADMIN`)
  in `integrations.env`:

      BRIDGE_WHATSAPP_USERS=@alice:example.com, @bob:example.com
      BRIDGE_WHATSAPP_ADMINS=@alice:example.com
      BRIDGE_SIGNAL_USERS=all

  - `BRIDGE_<NAME>_USERS` defaults to `all` (every account on
    `MATRIX_SERVER_NAME`), or takes space-/comma-separated full Matrix IDs and
    whole servers (`*:example.com`). `*` alone and bare server names are
    refused. Accounts on other servers can use the bridge only if listed
    explicitly or via `*:<server>`.
  - `BRIDGE_<NAME>_ADMINS` takes the same form or `none`; unset falls back to
    `BRIDGE_ADMIN`. Admins can use the bridge plus admin commands such as
    enabling relay mode in a room.
  - For the 11 mautrix bridges, eigenmatrix writes `bridge.permissions` with
    each user at `user` level, each admin at `admin` level, and no `*` entry:
    anyone not listed is ignored.
  - For **Steam (`steam`)**, eigenmatrix writes `"*": relay` as the base entry
    alongside your `BRIDGE_STEAM_USERS` (`user`) and `BRIDGE_STEAM_ADMINS`
    (`admin`). Because `bridge.relay.enabled` is `false` unless
    `BRIDGE_STEAM_RELAY=true` and an admin runs `set-relay` in a room, unlisted
    users still cannot log in or talk through the bridge by default.
- **iMessage (`imessage`):** serves the single account in
  `BRIDGE_IMESSAGE_USER`; `BRIDGE_IMESSAGE_USERS` and `BRIDGE_IMESSAGE_ADMINS`
  are refused.
- **IRC (`irc`, Heisenbridge):** controlled by `BRIDGE_IRC_OWNER` (defaults to
  the first Matrix ID in `BRIDGE_ADMIN`, or the first local user to DM
  `@heisenbridge:example.com`) and managed inside Matrix. `BRIDGE_IRC_USERS`
  and `BRIDGE_IRC_ADMINS` are refused.
- **Email (`email`, Postmoogle):** admins come from `BRIDGE_EMAIL_ADMINS` (or
  `BRIDGE_ADMIN`), while allowed users are managed inside Matrix with
  `!pm users`. `BRIDGE_EMAIL_USERS` is refused.

Removing someone from `BRIDGE_<NAME>_USERS` does not log them out of the remote
network; their session stays in the bridge's database. Run
`./eigenmatrix user offboard <name>` ([users.md](../users.md#offboarding-a-user))
before removing them, or have them log out first while they still have access.

To inspect who may use every bridge, run `./eigenmatrix bridge list`. For full
settings and live config state of one bridge:

    ./eigenmatrix bridge show whatsapp

### Relay mode

Relaying lets one person's login on the remote network forward messages from
Matrix users who have no login there, prefixed with their name. The remote
network sees all relayed messages as coming from that one account.

- **10 bridgev2 mautrix bridges and Steam:** `BRIDGE_<NAME>_RELAY=false`
  (default) keeps `bridge.relay.enabled: false`. `BRIDGE_<NAME>_RELAY=true`
  lets a bridge admin make their own login the relay for a room (`set-relay`;
  `admin_only: true`, `default_relays: []`).
- **Discord:** relays through Discord webhooks configured by any bridge user
  allowed to manage webhooks in the channel
  ([discord.md](discord.md#let-people-without-a-discord-login-talk-in-a-channel)).
  `BRIDGE_DISCORD_RELAY=true` is refused.
- **iMessage:** `BRIDGE_IMESSAGE_RELAY=true` is refused; relay mode stays off.
- **IRC (Heisenbridge):** relaybot rooms are configured directly inside Matrix
  with `@heisenbridge`; `BRIDGE_IRC_RELAY=true` is refused.
- **Email (Postmoogle):** outbound SMTP relaying uses `BRIDGE_EMAIL_RELAY_HOST`
  instead of mautrix relay mode; `BRIDGE_EMAIL_RELAY=true` is refused.

### Message history

Message history (upstream: *backfill*) controls how many recent messages a
newly bridged room receives. Set it before logging in: older messages can only
be imported into new, empty rooms, and imported messages and media grow
Synapse's database and media store.

| `BRIDGE_<NAME>_HISTORY` | Bridgev2 mautrix & Steam | Discord | iMessage | IRC & Email |
|---|---|---|---|---|
| `none` | `backfill.enabled: false` (default) | `bridge.backfill.forward_limits.initial` set to `0` (default) | `bridge.backfill.enable: false` | refused (not applicable) |
| `recent` | `backfill.enabled: true`, `max_initial_messages` default (`50`) | refused (no built-in default count) | `bridge.backfill.enable: true`, `initial_limit` default (`100`, default) | refused |
| `1` to `10000` | `backfill.enabled: true`, `max_initial_messages` set to that number | that number for DMs, channels, and threads | `bridge.backfill.enable: true`, `initial_limit` set to that number | refused |

Unset, the default is `none` (except iMessage, which defaults to `recent`).
Other backfill keys (catch-up limits, threads, Slack's `network.backfill`)
stay at upstream defaults and may be tuned in `custom/bridges/<name>.yaml` for
mautrix bridges (with a warning).

### Double puppeting

Double puppeting lets a bridge act as your own Matrix account so messages sent
from the remote network's native app appear as you instead of a ghost, and new
chat invites are accepted automatically. It is off by default and enabled only
for explicitly listed local accounts:

    BRIDGE_DOUBLE_PUPPET=true
    BRIDGE_DOUBLE_PUPPET_USERS=@alice:example.com @bob:example.com

Eigenmatrix creates one shared appservice registration,
`SECRETS_DIR/appservices/doublepuppet.yaml`
(<https://docs.mau.fi/bridges/general/double-puppeting.html>), whose token is
stored in `SECRETS_DIR/double_puppet_as_token` and whose `namespaces.users`
lists only those exact local Matrix IDs. Every bridge that supports double
puppeting (the 10 bridgev2 mautrix bridges, Discord, and Steam; Twitter is
untested upstream) receives `as_token:<token>` for this server only, with other
servers and discovery disabled. **iMessage**, **IRC (Heisenbridge)**, and
**Email (Postmoogle)** do not support shared double puppeting and are left out
(`bridge list` shows this).

**Who can act as whom.** Any bridge holding the token (or anyone who obtains
its config or secrets folder) can act as any listed account without password or
confirmation:

- act in every room the account is in (read unencrypted messages, send, join,
  leave, invite, edit profile/settings);
- deactivate or erase the account and delete its devices;
- replace its cross-signing keys (taking over its encryption identity);
- under `AUTH=synapse`, log in as it to create sessions that outlive removing
  the account or rotating the token (only `user sign-out`, `user lock`, or
  `user deactivate` ends them), and use the admin API if the account is a
  server admin (under `AUTH=mas`, an appservice never gets admin rights);
- operate without rate limits, and (except logging in) even while locked or
  deactivated.

It cannot change the account's password. Protections enforced by eigenmatrix:

- List only accounts that want it, by exact local ID: no `all`, no
  `*:<server>`, no remote users, and never eigenmatrix's own internal account.
- Before writing the registration, `up` verifies every listed account against
  Synapse. Accounts that do not exist yet, bridge bots, ghosts, locked or
  deactivated accounts (in Synapse or MAS), and server admins without
  `BRIDGE_DOUBLE_PUPPET_ADMINS=true` are excluded. When Synapse is not running
  yet (first `up`, after `down`, or after `restore`), `up` starts Synapse
  without listed accounts first, verifies them, writes the registration, and
  restarts Synapse once.
- Server admins require `BRIDGE_DOUBLE_PUPPET_ADMINS=true`; `user add --admin`
  and `user admin <name> on` refuse a listed account without it.
- `user lock`, `user deactivate`, and `user offboard` immediately exclude a
  listed account in `DATA_DIR/double-puppet.excluded` (backed up), rewrite the
  registration, restart Synapse, and probe Synapse to confirm the token cannot
  act as that account (printing `<ID> is STILL PUPPETABLE` and exiting
  non-zero if any step failed). `./eigenmatrix bridge double-puppet remove
  @alice:example.com` removes an account without locking it.
- `user unlock`, `user reactivate`, and toggling `BRIDGE_DOUBLE_PUPPET` do not
  re-enable an excluded account; run
  `./eigenmatrix bridge double-puppet allow @alice:example.com` (or remove it
  from `BRIDGE_DOUBLE_PUPPET_USERS`, run `up`, and re-add it later).
- `user show` and `doctor` query Synapse live rather than trusting files on
  disk. `user sign-out` does not stop double puppeting.

Changing `BRIDGE_DOUBLE_PUPPET_USERS` restarts only Synapse. Toggling
`BRIDGE_DOUBLE_PUPPET` restarts Synapse and the bridges that support it. To
rotate the token after a suspected leak:

    ./eigenmatrix bridge double-puppet rotate --sign-out

This generates a new token, restarts Synapse and the eligible bridges, and
with `--sign-out` ends all sessions of currently listed accounts (anyone
removed from the list since a suspected leak needs manual `user sign-out` and
cross-signing device re-verification).

### Encryption

End-to-bridge encryption (E2BE) encrypts bridged Matrix rooms between your
Matrix client and the bridge. It is off by default (`BRIDGE_ENCRYPTION=off`)
and can be set globally or per bridge in `integrations.env`:

    BRIDGE_ENCRYPTION=on
    BRIDGE_SIGNAL_ENCRYPTION=required

- **`off`** (default): `allow: false`, `default: false`, `require: false`,
  `msc4190: false`, `appservice: false` (and `self_sign: false` on bridgev2 and
  Steam).
- **`on`**: `allow: true`, `default: true`, `require: false`, `msc4190: true`,
  `appservice: false` (and `self_sign: true` on bridgev2 and Steam; Discord's
  older framework has no `self_sign` key). New bridged rooms are encrypted by
  default and the bridge bot creates and self-signs its device.
- **`required`**: same as `on`, plus `require: true` so the bridge drops
  unencrypted messages.

Other encryption keys (`pickle_key`, `delete_keys`, `verification_levels`,
`rotation`, `allow_key_sharing`) stay at upstream defaults; `pickle_key` is
preserved across rebuilds, updates, and backups (in `config.yaml` for mautrix
bridges and in `SECRETS_DIR/bridges/steam.keys` for Steam).

**Synapse version and `AUTH=mas`.** Managed bridge encryption requires Synapse
1.141 or newer (`up` refuses older versions). It always sets `msc4190: true`
under both `AUTH=synapse` and `AUTH=mas` so a later `eigenmatrix mas migrate`
works seamlessly. Enabling `msc4190` updates `registration.yaml` with
`io.element.msc4190: true` automatically and restarts Synapse once. `mas check`
and `mas migrate` inspect enabled bridges and refuse if any has `allow: true`
without `msc4190: true`.

**Unsupported bridges and global `BRIDGE_ENCRYPTION=on`.** Four bridges do not
support managed mautrix `msc4190` encryption and refuse `on` / `required`:

- **iMessage (`imessage`):** lacks `msc4190` support (incompatible with
  `AUTH=mas`).
- **Twitter/X (`twitter`):** upstream does not implement encryption.
- **IRC (`irc`, Heisenbridge):** does not support MSC4190 encryption.
- **Email (`email`, Postmoogle):** manages room encryption natively with its
  own built-in bot crypto store rather than mautrix `msc4190`.

If you enable `BRIDGE_ENCRYPTION=on` (or `required`) globally alongside any of
these four bridges, explicitly set that bridge's override to `off` in
`integrations.env` (`BRIDGE_IMESSAGE_ENCRYPTION=off`,
`BRIDGE_TWITTER_ENCRYPTION=off`, `BRIDGE_IRC_ENCRYPTION=off`, or
`BRIDGE_EMAIL_ENCRYPTION=off`).

**Turning encryption off.** Existing encrypted rooms stay encrypted even if
you turn encryption off, and setting `allow: false` breaks the bridge in those
rooms. If a bridge's `config.yaml` has `allow: true` (including Steam) and your
settings change it back to `off`, `eigenmatrix up` refuses until you confirm
explicitly:

    ./eigenmatrix up --confirm-encryption-off <bridge>
    ./eigenmatrix up --confirm-encryption-off all

**Security limits.** End-to-bridge encryption protects Matrix traffic in
transit and in Synapse's room event database, but it is **not** end-to-end
encryption to the remote person:

1. **Encryption terminates at the bridge.** The bridge decrypts and re-encrypts
   between Matrix and the remote network's transport.
2. **The bridge handles plaintext** while translating messages.
3. **Not retroactive.** Enabling encryption applies only to new rooms and new
   messages.
4. **Shared host exposure.** When Synapse and the bridge share a host, a host
   compromise exposes plaintext in bridge memory, `pickle_key`, and the crypto
   store.

**Backup and restore.** For PostgreSQL bridges, the crypto store lives in
`DB_NAME_bridge_<name>` and `pickle_key` lives in
`SECRETS_DIR/bridges/<name>/config.yaml` (or `SECRETS_DIR/bridges/steam.keys`
for Steam). Backups save and restore both together. Restoring an older backup
loses Olm/Megolm ratchet state created after the snapshot, so recent messages
may fail to decrypt until clients re-request keys
([backups.md](../backups.md#restoring)).

### What each bridge can do

| Bridge | Framework | Users and admins | Relay mode | History | Double puppeting | E2BE (`msc4190`) | `custom/bridges/<name>.yaml` | Works with `AUTH=mas` |
|---|---|---|---|---|---|---|---|---|
| WhatsApp | bridgev2 (mautrix) | lists | `BRIDGE_WHATSAPP_RELAY` | `none`, `recent`, a number | yes | yes (`self_sign`) | yes | yes |
| Signal | bridgev2 (mautrix) | lists | `BRIDGE_SIGNAL_RELAY` | `none`, `recent`, a number (+ phone transfer) | yes | yes (`self_sign`) | yes | yes |
| Telegram | bridgev2 (mautrix) | lists | `BRIDGE_TELEGRAM_RELAY` | `none`, `recent`, a number | yes | yes (`self_sign`) | yes | yes |
| Discord | older mautrix-go | lists | webhooks only (no switch) | `none`, a number | yes | yes (no `self_sign`) | yes | yes |
| Slack, Google Messages, Google Voice, Meta, Bluesky, LinkedIn | bridgev2 (mautrix) | lists | `BRIDGE_<NAME>_RELAY` | `none`, `recent`, a number | yes | yes (`self_sign`) | yes | yes |
| Twitter | bridgev2 (mautrix) | lists | `BRIDGE_TWITTER_RELAY` | `none`, `recent`, a number | untested upstream | no (refused) | yes | yes (unencrypted only) |
| iMessage | older mautrix-imessage | one account (`BRIDGE_IMESSAGE_USER`) | off (refused) | `none`, `recent`, a number | no | no (refused; no `msc4190`) | yes | yes (unencrypted only) |
| Steam | `matrix-steam-bridge` (bridgev2) | lists | `BRIDGE_STEAM_RELAY` | `none`, `recent`, a number | yes | yes (`self_sign`) | no (rendered directly) | yes |
| IRC (Heisenbridge) | Heisenbridge | `BRIDGE_IRC_OWNER` + Matrix admin room | relaybot rooms (in Matrix) | n/a (stateless; refused) | no | no (refused) | no (CLI flags + registration) | yes (unencrypted only) |
| Email (Postmoogle) | Postmoogle | `BRIDGE_EMAIL_ADMINS` + Matrix `!pm users` | outbound SMTP smart host (`BRIDGE_EMAIL_RELAY_HOST`) | n/a (new mail only; refused) | no | native bot E2EE (refuses mautrix E2BE) | no (`.env` rendered directly) | **no** (refused; password login) |
| Hookshot (webhooks) | matrix-hookshot | n/a | n/a | n/a | n/a | no | no | yes |

Twitter's double puppeting rests on its source alone (upstream's feature list
marks it as not done) and is untested against X itself.

The automated test suite verifies config and registration generation, access
lists, double-puppeting token scope, E2BE `msc4190` startup and switch-off
refusal, `mas check`/`mas migrate`, backup/restore preserving `pickle_key`,
isolated databases, container bounds, and `bridge health --json` across the
nine bridges started in CI; none have been logged in to a live remote network
in CI.

## Versions

With nothing pinned, each bridge's image digest is resolved from
`components.lock` (under `UPDATE_CHANNEL=release`, the default) or looked up
upstream (`UPDATE_CHANNEL=latest`), recorded in `DATA_DIR/versions.lock`, and
kept on that exact build until you run `./eigenmatrix update`. To choose a
version yourself:

    BRIDGE_WHATSAPP_VERSION=<version tag>

Run `./eigenmatrix versions` to see what is in use and where it came from.
Mautrix and Steam bots also report their version if you send `version`.

## Switching a bridge off

Set its line to `false` in `integrations.env` and run `./eigenmatrix up`. The
bridge stops, its container is removed, its registration is renamed to
`registration.yaml.disabled`, and Synapse forgets it. Its data folder and
database stay intact so switching it back on later restores it with existing
logins and rooms (bringing its registration up to date while keeping tokens if
anything changed while it was off).

To delete a bridge permanently:

1. Log out or disconnect first so the remote network forgets the linked device
   or session (each bridge's page explains how).
2. Switch it off (`BRIDGE_<NAME>=false`) and run `./eigenmatrix up`.
3. Remove both folders: `DATA_DIR/bridges/<name>` and
   `SECRETS_DIR/bridges/<name>` (while secrets are kept encrypted, remove the
   subfolder under `/run/eigenmatrix/<COMPOSE_PROJECT>-<id>/bridges/` and run
   any `eigenmatrix` command to seal the store).
4. For PostgreSQL bridges (every bridge except **iMessage** and **IRC**): drop
   the database `synapse_bridge_<name>` (or `DB_NAME_bridge_<name>` on an
   external server) and its role of the same name, and remove
   `SECRETS_DIR/bridges/<name>.db_password`.
5. Remove any extra secret files for non-mautrix bridges:
   - **Steam:** `SECRETS_DIR/bridges/steam.keys`
   - **Email (Postmoogle):** `SECRETS_DIR/bridges/email.bot_password`,
     `SECRETS_DIR/bridges/email.data_secret`, and (if set)
     `./eigenmatrix secrets unset BRIDGE_EMAIL_RELAY_PASSWORD`

## Things to know

- Some networks restrict third-party clients and can flag or ban accounts used
  through a bridge. Each bridge's page quotes upstream warnings; weigh that
  risk per network.
- A bridge stores remote network sessions in its database
  (`synapse_bridge_<name>`, or `DATA_DIR/bridges/imessage/mautrix-imessage.db`
  for iMessage; IRC stores network settings in Matrix account data and rooms).
  Protect the database like any credential store; backups include both secrets
  and databases.
- Everyone a bridge allows uses their own remote login; one person's login
  never exposes another's chats (except in rooms where relay mode is enabled).
- **Ghosts.** Each remote person appears in Matrix as a bridge-controlled user
  (*ghost* or *puppet*), for example `@whatsapp_...:example.com`.
- **Double puppeting** is off unless enabled for specific local accounts
  ([Double puppeting](#double-puppeting)). Without it, you accept each new room
  invite yourself and messages sent from native apps appear as a ghost.
- **Message history** (*backfill*) is `none` by default (except iMessage,
  default `recent` / 100 messages). Set it before logging in
  ([Message history](#message-history),
  <https://docs.mau.fi/bridges/general/backfill.html>).
- **Direct chats listed under "Rooms":** upstream explains why at
  <https://docs.mau.fi/bridges/general/troubleshooting.html#why-are-direct-messages-showing-up-under-rooms-instead-of-people>.
- **End-to-bridge encryption** is off by default (`BRIDGE_ENCRYPTION=off`) and
  available globally or per bridge (`on` or `required`, Synapse 1.141+, always
  with `msc4190: true`; unsupported on `imessage`, `twitter`, `irc`, and
  `email`). Remember encryption terminates at the bridge: see
  [Encryption](#encryption).
- **The bot does not answer?** Check `./eigenmatrix bridge health` and
  [troubleshooting.md](../troubleshooting.md#bridges).
- Upstream also offers mautrix-manager
  (<https://github.com/mautrix/manager>), a helper app for cookie and token
  logins on mautrix bridges. It has not been tested with this tool.
