# LinkedIn

The bridge is mautrix-linkedin. Its bot is `@linkedinbot:example.com` and
its command prefix, for rooms other than your management room, is
`!linkedin`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

LinkedIn messages (one-to-one and group conversations). Posts and the feed
are not bridged.

Bridged, according to upstream's feature list:

- Text, mentions, files, images, GIFs and videos (videos from Matrix are
  sent as files); voice messages from LinkedIn.
- Edits, deletions and reactions, in both directions.
- Typing notifications and read receipts.
- Message history, and messages in real time.
- Conversation titles; names and pictures of people.

Not bridged:

- Replies and voice messages from Matrix.
- Formatting (upstream: "LinkedIn does not support rich formatting") and
  stickers.
- Presence (upstream: "impossible for now").
- Membership changes and room name or picture changes made on the Matrix
  side.
- Starting a chat by inviting a ghost user to a Matrix room.

## Switch it on

`BRIDGE_LINKEDIN=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

History: `BRIDGE_LINKEDIN_HISTORY` (`none` by default) gives each new
conversation's room its last messages; set it before you log in
([README.md](README.md#message-history)). Not tried with history on.

Upstream's feature list marks **multi-user support** and **shared group
chat portals** as not done. Plan on one person on your server using this
bridge; whether several can is not documented upstream.

## Log in

Upstream recommends mautrix-manager over the bot commands for this bridge;
it has not been tried with this tool. With the bot:

1. Start a direct chat with `@linkedinbot:example.com`.
2. Send `login cookies`.
3. Open <https://www.linkedin.com> in a private browser window and log in
   normally.
   - Use Chrome, or change the browser's user agent to the one the bridge
     uses. Upstream: "LinkedIn doesn't like cookies being used by different
     user agents." The bridge's user agent is in its source:
     <https://github.com/mautrix/linkedin/blob/main/pkg/linkedingo/client.go#L30>.
4. Open the developer tools (F12), **Network** tab. Choose the "XHR"
   request type and search for `graphql`.
5. Right-click one of the requests, choose Copy, then **Copy as cURL**.
6. Paste the copied text to the bot.
7. The bot tells you the login worked and bridges recent chats.

The bridge's source also lists a `password` login method (email or phone
and password); it is not documented upstream.

## Using it

### How chats appear

After login the bridge creates rooms for your conversations and invites
you. New conversations get a room when you are added or a message arrives.
Each LinkedIn member appears as a ghost user.

### Start a new chat

Not documented upstream. The bridge's source has `search <name>` and
`start-chat <LinkedIn user ID>` (or `pm`); not tried.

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
| `search <query>` | Searches for people |
| `start-chat <user ID>` (or `pm`) | Starts a conversation |
| `id` | Shows the current room's conversation ID |
| `unbridge` | Unlinks the current room |

## Log out and disconnect

Send `list-logins` to see your login ID, then `logout <login ID>`.

## Limits and risks

- Upstream documents no ban or terms-of-service warning for LinkedIn.
- Cookies taken from a browser with a different user agent may stop
  working (see "Log in").
- No phone needs to stay online.
- See "What it bridges" and "Switch it on" for missing features.

## Tested with this tool

Never started with this tool; see [The bridges](README.md#the-bridges).

Sources:

- <https://docs.mau.fi/bridges/go/linkedin/index.html>
- <https://docs.mau.fi/bridges/go/linkedin/authentication.html>
- <https://github.com/mautrix/linkedin/blob/main/ROADMAP.md>
