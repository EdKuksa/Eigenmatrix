# Facebook Messenger (Meta)

The bridge is mautrix-meta. Its bot is `@facebookbot:example.com` and its
command prefix, for rooms other than your management room, is `!fb`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

The bridge logs in to your Facebook Messenger account the way the Facebook
or Messenger website does.

**Instagram is not included.** Upstream split Instagram out into a separate
bridge (its changelog: "Removed Instagram support from the
mautrix-meta bridge. Only mautrix-instagram can be used for Instagram now.").
`BRIDGE_META` runs the Messenger bridge. See "Instagram" under "Switch it
on".

Bridged, according to upstream's feature list:

- Messenger one-to-one and group chats, both ordinary and end-to-end
  encrypted ones.
- Text, formatting, replies, mentions, images, videos, GIFs, stickers,
  files and voice messages; reactions, edits and unsends; typing
  notifications and read receipts. Polls in groups (ordinary chats).
- Chat names and pictures, members and admins.
- Message history for ordinary chats.

Not bridged (from upstream's feature list):

- Sending locations from Matrix; live location sharing; product shares.
- Per-chat nicknames.
- Presence (online status).
- In encrypted chats: polls, and story, reel, profile and product shares;
  reading the chat backup (older history); changing the chat's name or
  picture from Matrix.
- Calls are not in upstream's feature list.

## Switch it on

`BRIDGE_META=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

History: `BRIDGE_META_HISTORY` (`none` by default) gives each new chat's
room its last messages; set it before you log in
([README.md](README.md#message-history)). Not tried with history on.

### Instagram

Upstream publishes the Instagram bridge in the same image repository, with
an `ig-` prefix on the tag: `dock.mau.dev/mautrix/meta:ig-latest`. This tool
runs one Meta bridge, so `BRIDGE_META_IMAGE` pointed at that tag on a fresh
install would run Instagram *instead of* Messenger, never both. Its bot would
be `@instagrambot:example.com` and its login `login instagram` (cookies from
instagram.com: `sessionid`, `csrftoken`, `mid`, `ig_did`, `ds_user_id`).
None of this has been tried with this tool. Do not switch an existing
Messenger bridge to it: the two keep different configurations.

## Log in

1. Start a direct chat with `@facebookbot:example.com`.
2. Send `login facebook` (if you use facebook.com) or `login messenger` (if
   you use messenger.com). The bot asks you to paste cookies.
3. Open that website in a private browser window. Do not log in yet.
4. Open the developer tools (F12), **Network** tab. Choose the "XHR"
   request type and search for `graphql`.
5. Log in normally.
6. Right-click one of the `graphql` requests and choose Copy (Chrome) or
   Copy Value (Firefox), then **Copy as cURL**. On Windows, choose "Copy as
   cURL (POSIX)", not "(Windows)".
   - Instead, you can send the cookies `datr`, `c_user`, `sb` and `xs` as a
     JSON object of names and values.
7. Paste the copied text to the bot.
8. The bot tells you the login worked and syncs recent chats.

Upstream also offers `login messenger-lite`, which asks for your username
and password instead of cookies; follow the bot's instructions for it. The
bridge's source also lists `messenger-lite-android`. Upstream recommends
mautrix-manager for this login; not tried with this tool.

Turn on two-factor authentication on the account first; see "Limits and
risks".

## Using it

### How chats appear

After login the bridge creates rooms for recent chats and invites you.
New chats get a room when a message arrives or when you are added to one.
Each Messenger user appears as a ghost user. Upstream supports sharing one
group room between several Matrix users who are each logged in.

### Start a new chat

- Upstream supports starting a chat by inviting a Messenger ghost user to a
  new Matrix room.
- `search <name>` and `start-chat <identifier>` (or `pm`) also exist; what
  `start-chat` expects is not documented upstream (the bridge's source
  expects a numeric Facebook ID).

### Encrypted and ordinary chats

Messenger has both kinds of chat. In a direct chat's room,
`toggle-encryption` switches between sending over Messenger's end-to-end
encryption and sending unencrypted. This is about Messenger's side, not
Matrix's.

### Useful commands

**Not confirmed against a running bot**
([README.md](README.md#what-every-bridge-page-leaves-out)); `toggle-encryption`
is the one Messenger command from the bridge's source.

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `cancel` | Cancels a login or other action in progress |
| `login <facebook\|messenger\|messenger-lite>` | Logs in (see above) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out |
| `search <query>` | Searches for users |
| `start-chat <identifier>` (or `pm`) | Starts a chat |
| `create-group` | Creates a group for the current room |
| `toggle-encryption` | Switches a direct chat between encrypted and unencrypted Messenger |
| `id` | Shows the current room's chat ID |
| `unbridge` | Unlinks the current room |

## Log out and disconnect

Send `list-logins` to see your login ID, then `logout <login ID>`.

## Limits and risks

- Upstream: "**N.B.** In some cases, Meta may decide your account has
  suspicious activity and block you until you do some tasks like completing
  a captcha, adding a phone number or resetting your password. It is
  recommended to have two-factor authentication enabled to reduce the risk
  of such blocks."
- No phone needs to stay online.
- Instagram needs a different bridge (see above).

## Tested with this tool

Never started with this tool; see [The bridges](README.md#the-bridges).

Sources:

- <https://docs.mau.fi/bridges/go/meta/index.html>
- <https://docs.mau.fi/bridges/go/meta/authentication.html>
- <https://docs.mau.fi/bridges/general/initial-config.html> (Instagram split)
- <https://docs.mau.fi/bridges/general/docker-setup.html> (`ig-` image tags)
- <https://github.com/mautrix/meta/blob/main/ROADMAP.md>
- <https://github.com/mautrix/meta/blob/main/CHANGELOG.md>
