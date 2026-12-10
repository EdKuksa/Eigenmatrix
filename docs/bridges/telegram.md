# Telegram

The bridge is mautrix-telegram. Its bot is `@telegrambot:example.com` and
its command prefix, for rooms other than your management room, is `!tg`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

The bridge logs in to Telegram as one more Telegram client on your account.

Bridged, according to upstream's feature list:

- Private chats, groups, supergroups and channels. Forum topics become a
  Matrix *space* (a group of rooms) with a room per topic.
- Text, formatting, files, custom emojis, reactions, edits and deletions,
  in both directions.
- Typing notifications; read receipts (from Telegram: direct chats only).
- Telegram chat titles, pictures, members and admins, from Telegram to
  Matrix.

Not bridged:

- Polls, games and buttons from Telegram.
- Calls, and secret chats (Telegram's end-to-end encrypted chats).
- Pinned messages and presence (online status).
- Membership changes (invite, kick, join, leave) and room name, topic or
  picture changes made on the Matrix side.

## Switch it on

Telegram needs API keys before the bridge can connect. Upstream: "The
Telegram bridge requires that you create an "app" at
<https://my.telegram.org/apps> and provide the `api_id` and `api_hash` in the
config." The keys do not give access to any account; any Telegram account
can log in through them.

1. Sign in at <https://my.telegram.org/apps> and create an app. Upstream
   notes Telegram is "often picky about the details you provide and will
   just give a generic `ERROR` popup"; if that happens, change the values
   and try again. Names without the word "telegram" probably work best.
2. Copy the `api_id` (a number) and the `api_hash` (32 letters and digits).
3. In `integrations.env`, with your own `api_id`:

        BRIDGE_TELEGRAM=true
        BRIDGE_TELEGRAM_API_ID=12345

4. Keep the hash in the secrets folder (it is asked for, and not shown):

        ./eigenmatrix secrets set BRIDGE_TELEGRAM_API_HASH

   It is never written into a settings file: one there is refused, naming
   this command ([security.md](../security.md#secret-settings)).
5. Run `./eigenmatrix up`.

History: `BRIDGE_TELEGRAM_HISTORY` (`none` by default) gives each new chat's
room its last messages from Telegram; set it before you log in
([README.md](README.md#message-history)). Not tried with history on.

`up` refuses to switch the bridge on without both, before it changes
anything, and says where to get them. eigenmatrix writes them into the
bridge's `network.api_id` and `network.api_hash`; in
`custom/bridges/telegram.yaml` those two keys are refused, naming the
settings ([customizing.md](../customizing.md#the-bridges-custombridges)).

## Log in

Start a direct chat with `@telegrambot:example.com`, then use one of these.

**QR code** (needs Telegram on a phone):

1. On the phone, open Telegram, Settings, **Devices**, and tap
   **Link Desktop Device**.
2. Send `login qr` to the bot.
3. Scan the QR code it sends.
4. If your account has a two-step verification password, the bot asks for
   it. Send it.

**Code by Telegram message:**

1. Send `login phone <your phone number>`, in international format, for
   example `login phone +<country code><number>`.
2. Telegram sends a code to another Telegram app you are logged in to. It
   does not come by SMS: you need an official Telegram app already logged
   in.
3. Send the code to the bot when it asks.
4. Send your two-step verification password if the bot asks.

**Bot token** (instead of your own account, or for relaying):

1. Create a Telegram bot with Telegram's BotFather and copy its token. It
   looks like `<bot id>:<secret>`: a number, a colon and a long string of
   letters and digits.
2. Send `login bot <token>`.
3. Bots are more limited: upstream says "chats will only sync after
   receiving a message". For relaying, upstream says to log in from a
   separate Matrix account, not your main one.

When the login works, the bot says so and starts creating rooms.

You cannot create a new Telegram account through the bridge. Sign up in a
Telegram mobile app first. Upstream: "You can safely uninstall the mobile
client after the bridge is logged in."

## Using it

### How chats appear

After login the bridge creates a room for your most recently active chats
and invites you. The number is the bridge setting `network.sync.create_limit`
(15 in upstream's example configuration); older chats get a room when a
message arrives. Groups and channels you are in become rooms; each Telegram
user appears as a ghost user. `sync-chats` fetches your chat list again.

### Start a new chat

- Send `start-chat <identifier>` to the bot (`pm` is a short form). Not
  documented upstream; the bridge's source accepts a phone number starting
  with `+`, a Telegram username, or a numeric user ID.
- Upstream also supports starting a private chat by inviting a Telegram
  ghost user to a new Matrix room.
- `join <invite link>` joins a Telegram group from an invite link.

### Bridge a group or channel into a room you choose

In a Matrix room, send `bridge <chat ID>`. Upstream: chat IDs "have the
format `<peer type>:<id>`, where peer type is `user`, `chat` or `channel`.
Supergroups are channels, `chat` is only for minigroups." The ID is the
plain positive number, without prefixes such as `-100`. `id`, sent in a room
the bridge already made, shows that chat's ID.

To let people who have not logged in talk in such a room, the bridge has
*relay mode*: a chosen login (often a Telegram bot, logged in from a
separate Matrix account) sends their messages, prefixed with their name.

1. Set `BRIDGE_TELEGRAM_RELAY=true` and name the separate account among the
   bridge's admins (`BRIDGE_TELEGRAM_ADMINS`): only admins may set a relay
   ([README.md](README.md#relay-mode)). Run `./eigenmatrix up`.
2. Log in from the separate Matrix account, for example with
   `login bot <token>`.
3. In the room, send `!tg set-relay` from that account.

Upstream
notes that small groups ("minigroups") cannot share one room between a relay
and real logins; `!tg upgrade` turns such a group into a supergroup, which
can. Relay mode has not been tried with this tool. Details:
<https://docs.mau.fi/bridges/general/relay-mode.html>.

### Useful commands

**Not confirmed against a live Telegram login**
([README.md](README.md#what-every-bridge-page-leaves-out)). The list comes from
the bridge's source code.

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `cancel` | Cancels a login or other action in progress |
| `login <qr\|phone\|bot>` | Logs in (see above) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out |
| `sync-chats` | Fetches your chat list again |
| `start-chat <identifier>` (or `pm`) | Starts a private chat |
| `join <invite link>` | Joins a group from an invite link |
| `upgrade` | Turns the current minigroup into a supergroup |
| `bridge [login ID] <chat ID>` | Links the current room to an existing chat |
| `id` | Shows the current room's chat ID |
| `unbridge` | Unlinks the current room |
| `emoji-pack <upload\|download\|list\|help>` | Moves emoji packs between Matrix and Telegram |
| `set-relay`, `unset-relay` | Relay mode on or off for the current room |

## Log out and disconnect

Send `list-logins` to see your login ID, then `logout <login ID>`.

You can also end the bridge's session in Telegram on the phone, under
Settings, **Devices**.

## Limits and risks

- Upstream: "**N.B.** While the bridge uses the official client API,
  Telegram is known to ban suspicious users, and a brand new account using a
  3rd party client is considered suspicious. Using a well-established
  account is perfectly safe. If you do get banned, Telegram usually reverts
  incorrect bans fairly quickly after emailing recover@telegram.org."
- No phone needs to stay online: Telegram has no primary device.
- A phone login code arrives only in another Telegram app, never by SMS.
- See "What it bridges" for missing features.

## Tested with this tool

Started in the automated test suite (`bridge-list`, `secret-settings`) with
`BRIDGE_TELEGRAM_API_ID` in `integrations.env` and `BRIDGE_TELEGRAM_API_HASH`
in the secrets folder: missing or malformed API credentials are refused,
managed `network.api_id`/`network.api_hash` keys in
`custom/bridges/telegram.yaml` are refused, container bounds, appservice ping,
and idempotent `up` pass. It has not been logged in to Telegram through this
tool.

Sources:

- <https://docs.mau.fi/bridges/go/telegram/index.html>
- <https://docs.mau.fi/bridges/go/telegram/authentication.html>
- <https://docs.mau.fi/bridges/general/initial-config.html> (API keys)
- <https://docs.mau.fi/bridges/general/relay-mode.html> (chat IDs, relay)
- <https://github.com/mautrix/telegram/blob/main/ROADMAP.md>
