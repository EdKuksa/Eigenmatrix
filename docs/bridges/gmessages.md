# Google Messages (SMS and RCS)

The bridge is mautrix-gmessages. Its bot is `@gmessagesbot:example.com` and
its command prefix, for rooms other than your management room, is `!gm`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

The bridge pairs with the Google Messages app on an Android phone, the same
way Google Messages for web does. Messages still go through the phone, so
they are sent as the phone's SMS, MMS or RCS messages. *RCS* is the newer
chat standard that adds features such as reactions and typing
notifications.

Bridged, according to upstream's feature list:

- One-to-one and group conversations.
- Text, media and files, in both directions.
- With RCS only: replies, reactions, typing notifications and read
  receipts.
- Deletions, but only on your own device.

Not bridged:

- Upstream's feature list names nothing else; calls are not in it.
- Google Fi's "sync to your Google Account" mode. Upstream: you "must choose
  the normal mode where RCS chats are available".

## Switch it on

`BRIDGE_GMESSAGES=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

History: `BRIDGE_GMESSAGES_HISTORY` (`none` by default) gives each new
conversation's room its last messages from the phone; set it before you
log in ([README.md](README.md#message-history)). Not tried with history
on.

## Log in

Upstream's QR code login does not work (Google disabled it). Use the Google
account login:

1. Start a direct chat with `@gmessagesbot:example.com`.
2. Send `login google`.
3. In a **private** browser window, open this address and sign in with your
   Google account:
   <https://accounts.google.com/AccountChooser?continue=https://messages.google.com/web/config>
   - The private window keeps the browser from changing the cookies, and the
     bridge does not support cookies for several accounts at once.
   - Upstream: "You also can't use a browser with Device Bound Session
     Credentials enabled." Firefox works; Chrome can switch the feature off
     in its flags.
   - Do not go anywhere else in that window.
4. Open the developer tools (F12), **Network** tab. Reload the page if the
   list is empty.
5. Right-click the `/web/config` request and copy it as cURL. On Windows,
   choose the "(bash)" version, not "(cmd)".
6. Paste that text to the bot.
7. Open Google Messages on the phone and tap the emoji the bot sent.
8. The bot tells you the login worked.

Upstream also suggests mautrix-manager for this login, which extracts the
cookies for you; not tried with this tool.

## Using it

### How chats appear

After login the bridge creates rooms for your recent conversations and
invites you. The number is the bridge setting
`network.initial_chat_sync_count` (25 in upstream's example configuration).
Other conversations get a room when a message arrives. Each contact appears
as a ghost user.

### Start a new chat

- Upstream supports starting a chat by inviting a ghost user to a new
  Matrix room.
- `start-chat <phone number>` (or `pm`) also exists. Not documented
  upstream; the bridge's source accepts a phone number.

### Groups

The bridge's source has group creation (`create-group` in a Matrix room);
not documented upstream.

### Useful commands

**Not confirmed against a running bot**
([README.md](README.md#what-every-bridge-page-leaves-out)).

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `cancel` | Cancels a login or other action in progress |
| `login google` | Logs in (see above) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out |
| `start-chat <phone number>` (or `pm`) | Starts a chat |
| `create-group` | Creates a group for the current room |
| `id` | Shows the current room's conversation ID |
| `unbridge` | Unlinks the current room |

## Log out and disconnect

Upstream: "Simply run the `logout` management command." With this version
of the framework that is:

Send `list-logins` to see your login ID, then `logout <login ID>`.

You can also remove the paired device in Google Messages on the phone.

## Limits and risks

- The phone must stay on and online. Upstream (in its older QR login
  section): "As all messages are proxied through the app, your phone must be
  connected to the internet for the bridge to work."
- Opening Google Messages for web in a browser can take over from the
  bridge; the bridge's `network.aggressive_reconnect` setting controls
  whether it takes the session back.
- Upstream documents no ban or terms-of-service warning for Google Messages.
- RCS features need RCS on both sides; otherwise messages go as SMS or MMS
  with fewer features.

## Tested with this tool

Never started with this tool; see [The bridges](README.md#the-bridges).

Sources:

- <https://docs.mau.fi/bridges/go/gmessages/index.html>
- <https://docs.mau.fi/bridges/go/gmessages/authentication.html>
- <https://github.com/mautrix/gmessages/blob/main/ROADMAP.md>
