# WhatsApp

The bridge is mautrix-whatsapp. Its bot is `@whatsappbot:example.com` and
its command prefix, for rooms other than your management room, is `!wa`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

The bridge links to your WhatsApp account as a *linked device*, the same
way WhatsApp Web does. Your phone stays the main device.

Bridged, according to upstream's feature list:

- One-to-one chats, group chats, communities and the status broadcast.
- Text, formatting, media and files, locations, contacts, replies, polls
  and poll votes, reactions, deletions, typing notifications and read
  receipts.
- Group names, pictures and descriptions, from WhatsApp to Matrix.

Not bridged:

- Broadcast lists (upstream: "not currently supported on WhatsApp web").
- Changing a group's name, picture or description from Matrix.
- Presence (online status) from WhatsApp.
- Calls are not in upstream's feature list.

## Switch it on

`BRIDGE_WHATSAPP=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

History: `BRIDGE_WHATSAPP_HISTORY` (none by default; `recent` is the
bridge's 50 messages per new room) fills a new chat's room with that
chat's last messages from the phone; set it before you log in
([README.md](README.md#message-history)). Not tried with history on.

## Log in

1. In your Matrix app, start a direct chat with `@whatsappbot:example.com`.
2. Send `login qr`. The bot replies with a QR code.
   - To type a code on the phone instead of scanning, send `login phone`
     and send your phone number when the bot asks. The bot replies with an
     8-letter pairing code.
3. On the phone, open WhatsApp.
4. Tap Menu or Settings, then **Linked devices**, then link a device.
5. Point the phone at the QR code in the Matrix chat.
   - With a pairing code: tap **Link with phone number instead** and type
     the code.
   - If the code expires before you scan it, the bot says so. Send the
     login command again.
6. WhatsApp may ask for extra verification with a *passkey* (a sign-in
   key stored on your device). Follow the bot's instructions, which use
   the browser's developer tools, or use mautrix-manager. Upstream notes
   that on Linux only Chrome-based browsers can show a QR code to use a
   passkey from another device.
7. The bot tells you the login worked.

## Using it

### How chats appear

About a minute after login the bridge starts creating a Matrix room for
each chat (upstream calls these *portal rooms*) and invites you. Upstream's
default is to create rooms for all chats. Groups become group rooms; each
WhatsApp contact appears as a ghost user. New chats get a room when the
first message arrives, or when you are added to a group.

### Start a new chat

- Send `start-chat <phone number>` to the bot (`pm` is a short form). The
  bridge looks the number up on WhatsApp; use international format, for
  example `+<country code><number>`.
- Or send `resolve-identifier <phone number>` first, to only check that the
  number is on WhatsApp.
- Upstream also supports creating a chat by inviting a WhatsApp ghost user
  to a new Matrix room.

### Groups

- Send `create-group` in a Matrix room to create a WhatsApp group for it.
- `join <invite link>` joins a group from a WhatsApp invite link.
- In a group's room, `invite-link` shows the group's invite link
  (`invite-link --reset` makes a new one and revokes the old one).
- `accept`, sent as a reply to a group invite message, accepts that invite.

### Bridge an existing chat into a room you choose

In a Matrix room, `bridge <chat ID>` links that room to an existing WhatsApp
chat. `id`, sent in an already bridged room, shows a chat's ID. To let people
who have not logged in to the bridge talk in such a room, the bridge has
*relay mode*: your login sends their messages, prefixed with their name.
It is off unless `BRIDGE_WHATSAPP_RELAY=true`; then a bridge admin sends
`set-relay` in the room ([README.md](README.md#relay-mode)). Upstream describes relay mode at
<https://docs.mau.fi/bridges/general/relay-mode.html>. Relay mode has not
been tried with this tool.

### Useful commands

Sent in the management room. This list was confirmed against the running
bot (mautrix-whatsapp v26.11, development build), as an ordinary user:

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `version` | Shows the bridge version |
| `cancel` | Cancels a login or other action in progress |
| `login [qr\|phone]` | Logs in (see above) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out |
| `relogin <login ID> [qr\|phone]` | Logs in again to an existing login |
| `start-chat <phone number>` (or `pm`) | Starts a direct chat |
| `resolve-identifier <phone number>` | Checks that a number is on WhatsApp |
| `search <query>` | Searches for users |
| `create-group` | Creates a WhatsApp group for the current room |
| `join <invite link>` | Joins a group from an invite link |
| `resolve-link <link>` | Shows what a group invite or business message link points to |
| `invite-link [--reset]` | Shows the current group's invite link |
| `accept` | Accepts a group invite (as a reply to it) |
| `bridge [login ID] <chat ID>` | Links the current room to an existing chat |
| `create-portal [login ID] <chat ID>` | Creates a room for an existing chat |
| `id` | Shows the current room's chat ID |
| `sync-portal` | Refreshes the current room from WhatsApp |
| `unbridge` | Unlinks the current room |
| `mute [duration]` | Mutes or unmutes the chat on WhatsApp |
| `block-user [--report-spam]` | Blocks the other person of the current direct chat |
| `delete-chat [--for-everyone]` | Deletes the current chat on WhatsApp |
| `set-relay`, `unset-relay` | Relay mode on or off for the current room |
| `set-profile <login ID> <name\|avatar> [value]` | Changes your WhatsApp name or picture |
| `import-image-pack <url>` | Imports a sticker or emoji pack |
| `sync <group\|groups\|contacts>` | Fetches data from WhatsApp again |
| `reset-appstate <names...>` | Asks the phone to reset broken app state. This logs out all linked devices |

## Log out and disconnect

Send `list-logins` to see your login ID, then `logout <login ID>`.

You can also remove the bridge under **Linked devices** in WhatsApp on the
phone.

## Limits and risks

- Upstream: "**N.B.** WhatsApp is known to ban accounts that are too
  suspicious. Just using the bridge shouldn't cause any bans, but getting
  banned is more likely when combining the bridge with other suspicious
  activity (running WhatsApp in an Android emulator, using VoIP numbers,
  using a newly created account, initiating DMs to non-contacts, etc)."
- The phone must come online now and then. Upstream: "If the phone is
  offline for >2 weeks, linked devices will become disconnected". The
  bridge warns you if it hears nothing from the phone for over 12 days.
- Upstream warns that the bridge's logs contain your contacts' and your
  phone numbers. Remove them before you share logs.

## Tested with this tool

Started by `eigenmatrix up`; the bot answered `help`, `version` and the login
flow list. It has not been logged in to WhatsApp through this tool.

Sources:

- <https://docs.mau.fi/bridges/go/whatsapp/index.html>
- <https://docs.mau.fi/bridges/go/whatsapp/authentication.html>
- <https://github.com/mautrix/whatsapp/blob/main/ROADMAP.md>
- <https://docs.mau.fi/bridges/general/relay-mode.html>
