# Signal

The bridge is mautrix-signal. Its bot is `@signalbot:example.com` and its
command prefix, for rooms other than your management room, is `!signal`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

The bridge links to your Signal account as a *linked device*, like Signal
Desktop. Your phone stays the main (primary) device.

Bridged, according to upstream's feature list:

- One-to-one chats and groups.
- Text, formatting, mentions, polls, images, voice notes, files, GIFs,
  stickers and contacts; edits, reactions and deletions; typing
  notifications and read receipts; disappearing messages.
- Group names, pictures, descriptions, members and permissions, in both
  directions.

Not bridged:

- Payment messages from Signal.
- Delivery receipts from Signal (upstream: "there's no good way to bridge
  these").
- Profile changes in real time (they are picked up when the bridge restarts
  or syncs).
- Accepting a group invite from Matrix.
- Registering the bridge as your *primary* device: you need the Signal app
  (or another Signal client) first.
- Calls are not in upstream's feature list.

## Switch it on

`BRIDGE_SIGNAL=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

History: with `BRIDGE_SIGNAL_HISTORY` set to `recent` or a number before
you log in, Signal offers at login to transfer your message history from
the phone, and new rooms get it ([README.md](README.md#message-history));
with `none` (the default) a room starts empty. Not tried with history on.

## Log in

1. In your Matrix app, start a direct chat with `@signalbot:example.com`.
2. On the phone, open Signal, go to Settings, **Linked Devices**, and add a
   new device. The camera opens.
3. Send `login` to the bot. (This version of the bot has one login method,
   `qr`, so `login` and `login qr` do the same.)
4. Scan the QR code the bot sends.
5. If history is switched on, Signal asks whether to transfer your message
   history. Choose either.
6. The bot tells you the login worked.

## Using it

### How chats appear

If you transferred history, rooms for recent chats are created and filled
straight away. Otherwise a chat gets a room when a new message arrives in
it. Each Signal contact appears as a ghost user.

### Start a new chat

- Send `start-chat <phone number, username or link>` to the bot (`pm` is a
  short form). The bot accepts "an international phone number, username,
  link or user ID" (its own error message); a phone number starts with `+`.
- `resolve-identifier <...>` only checks that the person is on Signal.
- Upstream also supports creating a chat or group by inviting a Signal ghost
  user to a new Matrix room.
- `create-group` in a Matrix room creates a Signal group for it.

### Bridge an existing chat into a room you choose

In a Matrix room, `bridge <chat ID>` links that room to an existing Signal
chat; `id` in an already bridged room shows a chat's ID. Relay mode, for
people who have not logged in, works as described for WhatsApp in
[whatsapp.md](whatsapp.md#bridge-an-existing-chat-into-a-room-you-choose),
with `BRIDGE_SIGNAL_RELAY=true`.
Not tried with this tool.

### Useful commands

Sent in the management room. This list was confirmed against the running
bot (mautrix-signal v26.11, development build), as an ordinary user:

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `version` | Shows the bridge version |
| `cancel` | Cancels a login or other action in progress |
| `login` | Logs in (see above) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out |
| `relogin <login ID>` | Logs in again to an existing login |
| `start-chat <identifier>` (or `pm`) | Starts a direct chat |
| `resolve-identifier <identifier>` | Checks that someone is on Signal |
| `create-group` | Creates a Signal group for the current room |
| `bridge [login ID] <chat ID>` | Links the current room to an existing chat |
| `create-portal [login ID] <chat ID>` | Creates a room for an existing chat |
| `id` | Shows the current room's chat ID |
| `sync-portal` | Refreshes the current room from Signal |
| `unbridge` | Unlinks the current room |
| `mute [duration]` | Mutes or unmutes the chat on Signal |
| `block-user [--report-spam]` | Blocks the other person of the current direct chat |
| `delete-chat [--for-everyone]` | Deletes the current chat on Signal |
| `discard-sender-key` | Discards the Signal-side sender key in the current group |
| `set-relay`, `unset-relay` | Relay mode on or off for the current room |
| `set-profile <login ID> <name\|avatar> [value]` | Changes your Signal name or picture |
| `import-image-pack <url>` | Imports a sticker or emoji pack |

## Log out and disconnect

Send `list-logins` to see your login ID, then `logout <login ID>`.

You can also remove the bridge under **Linked Devices** in Signal on the
phone.

## Limits and risks

- Upstream documents no ban or terms-of-service warning for Signal.
- How long the phone may stay offline before Signal unlinks the bridge is
  not documented upstream.
- Registering as the primary device is not supported by the bridge.
  Upstream recommends an official mobile app, and describes signal-cli as
  an alternative; that has not been tried with this tool.

## Tested with this tool

Started by `eigenmatrix up`; the bot answered `help`, `version` and the login
flow list. It has not been logged in to Signal through this tool.

Sources:

- <https://docs.mau.fi/bridges/go/signal/index.html>
- <https://docs.mau.fi/bridges/go/signal/authentication.html>
- <https://github.com/mautrix/signal/blob/main/ROADMAP.md>
