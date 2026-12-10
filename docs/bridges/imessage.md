# iMessage

The bridge is mautrix-imessage. Its bot is `@imessagebot:example.com` and
its command prefix, for rooms other than your management room, is `!im`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

Apple offers no way into iMessage except from its own devices. This bridge
therefore needs a Mac that stays on, awake and signed in to iMessage with the
Apple ID you want to bridge. It is a different kind of setup from the other
bridges, and less proven: read this page before switching it on.

## What it bridges

### What runs where

- **On the Mac:** [BlueBubbles Server](https://bluebubbles.app), a separate
  open-source app that makes iMessage available over HTTP and a websocket.
  You install and run it yourself. eigenmatrix installs nothing on the Mac.
- **On this server:** the bridge, mautrix-imessage, from
  `dock.mau.dev/mautrix/imessage`, as the service `bridge-imessage` in the
  stack, using the bridge's BlueBubbles connector. The bridge connects out to
  BlueBubbles; the homeserver reaches the bridge inside the stack. The Mac
  never connects to this server.

So this server must be able to reach BlueBubbles on the Mac, for example at
the Mac's LAN address when both are on the same network (give the Mac a fixed
address). That connection carries your messages and the BlueBubbles password,
so keep it on a network you trust, or use https.

### Features

Upstream's feature table for the BlueBubbles connector (the one this tool
uses) marks these as working:

- From Matrix: text, media and files, replies, reactions (iMessage calls
  them *tapbacks*), deletions, read receipts and typing notifications;
  edits and unsends with macOS Ventura or later.
- From iMessage: text, media and files, replies, tapbacks, edits and unsends
  (BlueBubbles Server 1.9.6 or later), read receipts, typing notifications,
  contact and group details, members added and removed, and history
  (without tapbacks).

Not supported (upstream's "Misc" list):

- Starting a chat by inviting an iMessage ghost user to a new Matrix room
  (use `pm` instead, below).
- Double puppeting with the `login-matrix` command.

## Switch it on

1. On the Mac: sign in to Messages, install BlueBubbles Server and go through
   its setup. Note the server password and the port (1234 unless you changed
   it). BlueBubbles' optional Private API adds features such as reactions but
   requires disabling System Integrity Protection on the Mac; the bridge
   works without it.
2. In `integrations.env`:

        BRIDGE_IMESSAGE=true
        BRIDGE_IMESSAGE_USER=@alice:example.com
        BRIDGE_IMESSAGE_BLUEBUBBLES_URL=http://192.0.2.10:1234
        BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD='the BlueBubbles password'

   `up` stops with a message naming what is missing or wrong before it
   changes anything.
3. Run `./eigenmatrix up`.

Bridge-specific settings: the three above, all required (the password may
be kept in the secrets folder instead, see below). History:
`BRIDGE_IMESSAGE_HISTORY` is `recent` by default, the bridge's own: a new
chat's room gets up to its last 100 messages from the Mac; `none` or a
number change that ([README.md](README.md#message-history)). Double
puppeting is not possible with this bridge, so `BRIDGE_DOUBLE_PUPPET`
leaves it out, and its relay mode stays off. Anything else in its
config goes in `custom/bridges/imessage.yaml`, as for the other bridges
([customizing.md](../customizing.md#the-bridges-custombridges)).

## Log in

There is no `login` step. The bridge belongs to `BRIDGE_IMESSAGE_USER` and
invites that account to a room for each chat.

## Using it

### How chats appear

The bridge creates a room for each chat at startup and when a message
arrives, and invites `BRIDGE_IMESSAGE_USER`. Each contact appears as a ghost
user.

### Start a new chat

Send `pm <phone number or address>` to `@imessagebot:example.com`. Upstream
describes it as "Creates a new PM with the specified number or address."

### Useful commands

The bot answers `help` (confirmed with this tool, without a Mac). The other
commands below come from the bridge's source code and have not been tried,
because no Mac was available:

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `pm <number or address>` | Starts a new chat |
| `search-contacts <query>` | Searches contacts by name, phone and email (BlueBubbles only) |
| `refresh-contacts` | Reloads the cached contacts (BlueBubbles only) |

### How it differs from the other bridges

- **One user.** The bridge serves the one account in `BRIDGE_IMESSAGE_USER`,
  whose Apple ID is on the Mac. `BRIDGE_ADMIN` does not apply; other people on
  your server cannot use it.
- **No managed encryption.** `BRIDGE_IMESSAGE_ENCRYPTION=on` and `required`
  are refused: mautrix-imessage lacks `msc4190` support, so it cannot use
  encryption under `AUTH=mas` ([README.md](README.md#encryption)). If you set
  `BRIDGE_ENCRYPTION=on` globally alongside `BRIDGE_IMESSAGE=true`, set
  `BRIDGE_IMESSAGE_ENCRYPTION=off` to leave iMessage unencrypted.
- **Its own database file.** The bridge supports only SQLite, so its data is
  in `DATA_DIR/bridges/imessage/mautrix-imessage.db` and no PostgreSQL
  database `synapse_bridge_imessage` is created. `eigenmatrix` sets the database's
  path to that folder (`/bridge` in the container), not to its folder in
  the secrets folder, where its config is. `eigenmatrix backup` saves that
  folder. A SQLite file copied while it is written may not open, so every
  backup, live ones too, stops this bridge for the copy of its folder and
  starts it again right after: a few seconds, also when the copy fails. If
  it was not running, it is not started
  ([backups.md](../backups.md#live-or-coordinated)). What BlueBubbles
  sends meanwhile was not checked (no Mac). The SQLite backup pause is covered
  in the test suite (`mas-restore`).
- **Its log.** It logs at level `debug` to the console only, which Docker
  keeps (`eigenmatrix logs bridge-imessage`; on disk in Docker's own folder).
  Its default config also names a file log, `./logs/mautrix-imessage.log`,
  which the image's start script deletes before the bridge starts, and
  `eigenmatrix` leaves it to do so. The BlueBubbles connector talks to the Mac
  with the password in the address of each request; whether a debug log
  shows those addresses was not checked (no Mac): see
  [security.md](../security.md#what-still-holds-a-secret-and-why).
- **What eigenmatrix manages** in its `config.yaml`: the homeserver's address
  and server name, the listening port (the homeserver talks to it over plain
  HTTP, so no websocket proxy is used), the database's path,
  `imessage.platform: bluebubbles`, the
  BlueBubbles address and password, and `bridge.user`. The BlueBubbles
  password can be kept in the secrets folder instead of `integrations.env`
  (`./eigenmatrix secrets set BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD`;
  [security.md](../security.md#secret-settings)). The bridge leaves the
  address in its registration empty; eigenmatrix fills it in, as upstream's
  instructions say to do by hand, also when it makes the registration again
  after a change (see
  [Settings that are in the registration](README.md#settings-that-are-in-the-registration);
  on this bridge the user name template is `bridge.username_template`).
- **When BlueBubbles cannot be reached** (the Mac is asleep or off, or the
  address is wrong), the bot still answers, but the bridge logs
  "Error in iMessage connection", exits (at once, or after a connection
  timeout of a minute or two) and Docker starts it again. So it keeps
  retrying, and `eigenmatrix status` may show it restarting. Check
  `eigenmatrix logs bridge-imessage`.

### Other ways upstream offers, not set up by eigenmatrix

Upstream's setup guides on docs.mau.fi run the bridge on the Mac itself
(reading the Messages database directly, or through Barcelona on a Mac with
SIP disabled) and connect it to the homeserver through a websocket proxy,
mautrix-wsproxy, running next to the homeserver. eigenmatrix does not set that
up; follow docs.mau.fi if you want it.

## Log out and disconnect

There is no login to log out of. To stop bridging, set `BRIDGE_IMESSAGE=false`
and run `./eigenmatrix up`; the Apple ID stays signed in on the Mac until you
sign it out there. Stopping BlueBubbles Server on the Mac also cuts the
bridge off.

## Limits and risks

- The Mac must stay on, awake, signed in to iMessage and running BlueBubbles
  Server. While it is not, nothing is bridged and the bridge keeps
  restarting (see above).
- The connection to BlueBubbles carries your messages and its password; keep
  it on a trusted network or use https.
- Upstream documents no ban or terms-of-service warning for iMessage.

### Upstream status

- The [mautrix/imessage](https://github.com/mautrix/imessage) repository is
  active only infrequently and is built on the older mautrix bridge framework,
  which is why its configuration differs from the bridgev2 bridges.
- The BlueBubbles connector is part of the bridge's code and of the published
  Linux image, and upstream's feature table (ROADMAP.md) marks more features
  as working with it than with the Mac connectors. It is **not** covered by
  the setup guides on docs.mau.fi, which describe only the Mac,
  Mac-without-SIP, iOS and Android SMS setups. Its only instructions, a
  README in the source, run it through Beeper's `bbctl` rather than a
  self-hosted homeserver. Running it as eigenmatrix does is therefore supported
  by the code, not by a documented upstream recipe.
- Barcelona, used by the Mac-without-SIP setup, is unmaintained
  (upstream's feature table says so).
- `dock.mau.dev/mautrix/imessage` publishes `latest` and per-commit tags, no
  release version tags.

## Tested with this tool

Started in the automated test suite (`bridge-list`, `secret-settings`,
`bridge-encryption`) on Linux without a Mac, with its config and registration
in the secrets folder
([Where a bridge's files are](README.md#where-a-bridges-files-are)): `up`
refuses missing, malformed, or unsupported settings (`BRIDGE_IMESSAGE_USERS`,
`BRIDGE_IMESSAGE_ADMINS`, `BRIDGE_IMESSAGE_RELAY=true`,
`BRIDGE_IMESSAGE_ENCRYPTION=on`); `BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD` works
via `secrets set`; its SQLite database is created in
`DATA_DIR/bridges/imessage/mautrix-imessage.db`; its file log is removed from
config and absent from the secrets folder; container bounds, appservice ping,
and idempotent `up` pass. The bot joins a chat and answers `help`, and
registration regeneration keeps the same tokens with the address filled in.

Not tested, because no Mac is available in CI: anything involving a real
BlueBubbles Server or iMessage. Whether messages, media, contacts and
reactions flow in practice is unverified here.

Sources:

- <https://github.com/mautrix/imessage> (README and ROADMAP.md)
- <https://docs.mau.fi/bridges/go/imessage/index.html>
