# Twitter / X

The bridge is mautrix-twitter. Its bot is `@twitterbot:example.com` and its
command prefix, for rooms other than your management room, is `!twitter`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

Direct messages only (upstream: "A Matrix-Twitter DM puppeting bridge").
Posts, replies to posts and timelines are not bridged.

Bridged, according to upstream's feature list:

- Text, images, videos and GIFs, in both directions.
- Reactions, in both directions.
- Typing notifications and read receipts from Matrix to X.
- Profile pictures.

Not bridged:

- Formatting (upstream: "not supported by Twitter").
- Message history, upstream says: neither older messages when a room is
  created nor messages missed while the bridge was down (but see
  `BRIDGE_TWITTER_HISTORY` below).
- Typing notifications and read receipts from X to Matrix.
- Starting a chat by inviting a ghost user to a Matrix room.
- End-to-end encryption in Matrix rooms (upstream lists it as not done;
  `BRIDGE_TWITTER_ENCRYPTION=on` and `required` are refused). If you set
  `BRIDGE_ENCRYPTION=on` globally alongside `BRIDGE_TWITTER=true`, set
  `BRIDGE_TWITTER_ENCRYPTION=off` to leave Twitter unencrypted
  ([README.md](README.md#encryption)).

## Switch it on

`BRIDGE_TWITTER=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

History: `BRIDGE_TWITTER_HISTORY` (`none` by default) may be set: the
bridge's source fetches a conversation's messages for a new room, though
upstream's feature list still marks history as not done (below). Not
tried with history on ([README.md](README.md#message-history)).

## Log in

1. Start a direct chat with `@twitterbot:example.com`.
2. Log in to X (<https://twitter.com>) in a private browser window.
3. Press F12 to open the developer tools.
4. Open the **Application** tab (Chrome) or **Storage** tab (Firefox).
5. In the sidebar, open **Cookies** and select `https://twitter.com`.
6. Find the values of the cookies `ct0` and `auth_token`.
7. Send `login cookies <ct0 value> <auth_token value>` to the bot.
8. Close the private window.

Upstream also recommends mautrix-manager for this login, which extracts the
cookies for you; not tried with this tool. The bridge's source also lists
`password`, `google` and `apple` login methods; they are not documented
upstream. Send `login` to see which methods your version offers.

## Using it

### How chats appear

After login, upstream says "Recent chats should now get portals
automatically. Other chats will get portals as you receive messages."
Each X user appears as a ghost user.

### Start a new chat

Not documented upstream. The bridge's source has `start-chat <username>`
(or `pm`), which looks the user up by their X username; not tried.
Otherwise, start the conversation in X; it then appears in Matrix when a
message arrives.

### Useful commands

**Not confirmed against a running bot**
([README.md](README.md#what-every-bridge-page-leaves-out)).

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `cancel` | Cancels a login or other action in progress |
| `login cookies` | Logs in (see above) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out |
| `start-chat <username>` (or `pm`) | Starts a DM |
| `id` | Shows the current room's chat ID |
| `unbridge` | Unlinks the current room |

### Double puppeting

Upstream's feature list still marks using your own Matrix account for
messages sent from other X clients as not done, but the bridge's source
marks your own messages as yours, which is what double puppeting needs:
with `BRIDGE_DOUBLE_PUPPET=true` this bridge gets the token like the
others ([README.md](README.md#double-puppeting)). Not tried with this
tool.

## Log out and disconnect

Send `list-logins` to see your login ID, then `logout <login ID>`.

## Limits and risks

- Upstream documents no ban or terms-of-service warning for X.
- The bridge can be rate-limited by X; its source has the message "X is
  rate limiting requests, try again later".
- No phone needs to stay online.
- See "What it bridges" for missing features.

## Tested with this tool

Never started with this tool; see [The bridges](README.md#the-bridges).

Sources:

- <https://docs.mau.fi/bridges/go/twitter/index.html>
- <https://docs.mau.fi/bridges/go/twitter/authentication.html>
- <https://github.com/mautrix/twitter/blob/main/ROADMAP.md>
