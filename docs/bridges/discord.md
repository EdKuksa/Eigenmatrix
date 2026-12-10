# Discord

The bridge is mautrix-discord. Its bot is `@discordbot:example.com` and its
command prefix, for rooms other than your management room, is `!discord`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

This bridge is built on the older mautrix framework, so its commands and
configuration differ from most of the other bridges (for example
`login-qr` instead of `login qr`).

## What it bridges

The bridge logs in as your Discord account, or as a Discord bot you create.

Bridged, according to upstream's feature list:

- Direct messages and group DMs.
- Servers (upstream and the bot call them *guilds*) and their channels and
  threads, once you ask for a server to be bridged (see "Using it").
- Text, formatting, media and files, replies, threads, reactions and
  deletions; custom emojis and embeds from Discord; read status.
- Channel names, pictures and descriptions, from Discord to Matrix.

Not bridged:

- Starting a new Discord DM from Matrix.
- Membership changes (invite, join, leave, kick) and role permissions.
- Presence (online status).
- Custom emojis sent from Matrix.
- Typing notifications from Discord work only partly (upstream: "DMs work
  after you type in them").
- Interactive components (such as buttons) in Discord messages.
- Calls are not in upstream's feature list.

## Switch it on

`BRIDGE_DISCORD=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

Optional settings, all keys of the bridge's config, set in
`custom/bridges/discord.yaml`
([customizing.md](../customizing.md#the-bridges-custombridges);
not tried with this tool):

- How many recent DMs get a room right after login:
  `bridge.startup_private_channel_create_limit` (5 in the image's example
  config).
- Messages missed while the bridge was down:
  `bridge.backfill.forward_limits.missed` (0, off, in the image's example
  config).

History: `BRIDGE_DISCORD_HISTORY` is `none` (the default; upstream: "the
limit is 0") or a number of messages for each new direct chat, channel and
thread room; set it before you log in
([README.md](README.md#message-history)). Not tried with history on.

Encryption: `BRIDGE_DISCORD_ENCRYPTION` (or `BRIDGE_ENCRYPTION`) configures
`bridge.encryption.{allow,default,require,msc4190,appservice}` on Discord's
older framework; unlike bridgev2 bridges, this framework has no `self_sign` key
([README.md](README.md#encryption)).

## Log in

Start a direct chat with `@discordbot:example.com`, then use one of these
three methods.

**QR code** (needs the Discord mobile app):

1. Send `login-qr`.
2. Scan the QR code with the Discord mobile app.
3. Approve the login in the app.
4. If the bot answers with a "bad request" error that mentions a captcha,
   the bridge cannot handle it; use a token instead.

The app can be uninstalled afterwards.

**Your account's token:**

1. Log in to Discord in a private browser window. (Closing the window later
   makes the browser forget the token without ending the session.)
2. Press F12 (Cmd+Shift+I on a Mac) to open the developer tools.
3. Open the **Network** tab and filter for `api`.
4. Reload the page (F5, or Cmd+R).
5. Click any successful request, for example `library`. Under **Request
   Headers**, find `Authorization`, right-click it and copy the value.
6. Send `login-token user <token>` to the bot.
7. Close the private window.

**A Discord bot** (does not use your own account):

1. Create an application at <https://discord.com/developers/applications>.
2. In its **Bot** section, add a bot and copy the token.
3. Under **Privileged Gateway Intents**, switch on "server members intent"
   and "message content intent".
4. Send `login-token bot <token>`.
5. To add the bot to a server: OAuth2, **URL Generator**, select only the
   `bot` scope, choose permissions, and open the generated link. Upstream
   recommends at least "Send Messages", "Create Public Threads", "Send
   Messages in Threads", "Read Message History" and "Add Reactions", plus
   "Manage Webhooks" for `set-relay --create`. Selecting any scope other than
   `bot` makes Discord ask for a redirect address.

The bot also accepts `login-token oauth <token>`; this is not documented
upstream.

## Using it

### How chats appear

After login the bridge creates rooms for a few recent DMs (the limit in
"Switch it on") and invites you. Other DMs get a room when a message
arrives. Each Discord user appears as a ghost user.

### Bridge a whole server

Servers are not bridged until you ask:

1. Send `guilds status`. The bot lists your servers with their IDs and
   bridging status.
2. Send `guilds bridge <server ID>`. The bridge creates a Matrix space for
   the server and invites you; a channel's room is created when a message
   arrives in it.
3. To create every channel's room at once, send
   `guilds bridge <server ID> --entire` instead.

To change what is bridged later, send `guilds bridging-mode <server ID>
<mode>`, where the mode is one of (the bot's own words):

- `nothing`: "never bridge any messages (default when unbridged)"
- `if-portal-exists`: "bridge messages in existing portals, but drop
  messages in unbridged channels"
- `create-on-message`: "bridge all messages and create portals if necessary
  on incoming messages (default after bridging)"
- `everything`: "bridge all messages and create portals proactively on
  bridge startup (default if bridged with `--entire`)"

`guilds unbridge <server ID>` stops bridging a server and deletes its
channel rooms. If you left a server's space, `rejoin-space <server ID>` asks
for a new invite (`rejoin-space dms` for the DM space).

### Bridge a single channel into a room you choose

1. Invite `@discordbot:example.com` to the Matrix room.
2. In that room, send `!discord bridge <channel ID>`.
   - If the channel already has a room, add `--replace` to move it here
     (`--replace=delete` also deletes the old room).
   - The bot answers "Channel not found" if your login cannot see the
     channel.

Upstream does not say how to find a channel ID; Discord shows IDs when its
Developer Mode setting is on. `unbridge` in the room undoes the link.

### Let people without a Discord login talk in a channel

Discord's relay works with *webhooks* (Discord's way of posting messages
under any name). Someone must still be logged in to the bridge.
There is no switch for it in the bridge, so `BRIDGE_DISCORD_RELAY` cannot
be set: any user of the bridge whose login may manage webhooks in the
channel can do this ([README.md](README.md#relay-mode)).

1. Bridge the room first (above).
2. In the room, send `!discord set-relay --create [name]` to create a
   webhook (your login needs the right to manage webhooks), or
   `!discord set-relay --url <webhook URL>` to use one you made.
   The webhook's name may not contain "discord".
3. `unset-relay` stops it; `unset-relay --delete` also deletes the webhook.

Matrix users who have not logged in then appear in Discord under their own
names. Their avatars need the bridge's `public_address` setting, a public
https address where Discord can reach the bridge; this tool does not publish
the bridge, so avatars will be missing. Messages from people who *have*
logged in go through their own account. Relaying has not been tried with
this tool. Details: <https://docs.mau.fi/bridges/go/discord/relay.html>.

### Useful commands

Sent in the management room. This list was confirmed against the running
bot (mautrix-discord v0.7.7, development build), as an ordinary user:

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `version` | Shows the bridge version |
| `cancel` | Cancels an action in progress |
| `login-qr` | Logs in with a QR code |
| `login-token <user\|bot\|oauth> <token>` | Logs in with a token |
| `logout` | "Forget the stored Discord auth token" |
| `ping` | Checks the connection to Discord |
| `disconnect`, `reconnect` | Disconnects from Discord without logging out, and back |
| `guilds <status\|bridge\|unbridge\|bridging-mode> [server ID]` | Server bridging (see above); `guilds help` explains it once you are logged in |
| `rejoin-space <server ID\|main\|dms>` | Asks for a new invite to a space you left |
| `bridge [--replace[=delete]] <channel ID>` | Links the current room to a channel |
| `create-portal <channel ID>` | Creates a room for a channel |
| `unbridge` | Unlinks the current room |
| `delete-portal` | Unlinks the current room and removes all Matrix users from it |
| `set-relay [room ID] --create [name]` or `--url <URL>` | Relay webhook for a room |
| `unset-relay [--delete]` | Stops relaying |
| `commands search <query>`, `commands help <command>` | Shows Discord bot commands (slash commands) and their parameters |
| `exec <command> [arg=value ...]` | Runs a Discord bot command |

## Log out and disconnect

Send `logout`. To stop the bridge from connecting without forgetting the
login, send `disconnect` (and `reconnect` later).

## Limits and risks

- Upstream: "**N.B.** Discord may ban users who are too suspicious. The
  bridge shouldn't be too suspicious by default, but if you want to avoid
  any risk, use a bot account."
- A QR login may meet a captcha, which the bridge does not support.
- A bot login sees only what the bot sees: the servers it was added to.
- No phone needs to stay online.
- See "What it bridges" for missing features.

## Tested with this tool

Started by `eigenmatrix up` in the automated test suite (`bridge-list`) with
its config and registration in the secrets folder
([Where a bridge's files are](README.md#where-a-bridges-files-are)): container
bounds, appservice ping, idempotent `up`, file log redirection to
`/bridge/logs/mautrix-discord.log`, and refused settings
(`BRIDGE_DISCORD_RELAY=true` and `BRIDGE_DISCORD_HISTORY=recent`) are
verified. The bot answers `help` and `version`, and registration regeneration
(ephemeral events and bot username confirmed with `up --reregister`, with user
name template `bridge.username_template`) keeps the same tokens. It has not
been logged in to Discord through this tool.

Sources:

- <https://docs.mau.fi/bridges/go/discord/index.html>
- <https://docs.mau.fi/bridges/go/discord/authentication.html>
- <https://docs.mau.fi/bridges/go/discord/bridging-rooms.html>
- <https://docs.mau.fi/bridges/go/discord/relay.html>
- <https://github.com/mautrix/discord/blob/main/ROADMAP.md>
