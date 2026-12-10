# Slack

The bridge is mautrix-slack. Its bot is `@slackbot:example.com` and its
command prefix, for rooms other than your management room, is `!slack`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

The bridge logs in to a Slack *workspace* (one Slack organisation) as you,
using the same session as the Slack web app, or as a Slack app you create.

Bridged, according to upstream's feature list:

- Channels (including Slack Connect channels shared between workspaces),
  group DMs and one-to-one DMs.
- Text, formatting, mentions, media and files, edits, threads (as Matrix
  threads), reactions, custom Slack emoji, deletions, typing status and
  read status.
- Channel names, topics, descriptions and members when a room is created;
  later topic and description changes.

Not bridged:

- Later changes to a channel's name.
- A room is not created at the moment you are added to a conversation; it
  is created when a message arrives.
- Calls (huddles) are not in upstream's feature list.

## Switch it on

`BRIDGE_SLACK=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

History: `BRIDGE_SLACK_HISTORY` (`none` by default) gives each new
conversation's room its last messages from Slack; how many conversations
get a room at login is a separate setting (below). Set it before you log
in ([README.md](README.md#message-history)). Not tried with history on.

## Log in

Start a direct chat with `@slackbot:example.com`, then use one of these.

**As yourself, with a token and cookie:**

1. Log in to the Slack web app in a browser (a private window is best).
2. Open the developer tools (F12). Find the token, which starts with
   `xoxc-`: it is in the page's local storage, inside `localConfig_v2`.
   Upstream gives this line for the developer tools console, with your
   workspace's ID in place of `YOUR_TEAM_ID_HERE`:

        JSON.parse(localStorage.localConfig_v2).teams.YOUR_TEAM_ID_HERE.token

3. Find the cookie named `d` in the cookie list. Its value starts with
   `xoxd-`.
4. Send `login token <token> <cookie>` to the bot.

**As a Slack app** (for relaying):

1. Create a Slack app from the bridge's manifest:
   <https://github.com/mautrix/slack/blob/main/app-manifest.yaml>.
2. Create an app-level token for it (starts with `xapp-`).
3. Install the app in your workspace to get a bot token (starts with
   `xoxb-`).
4. Send `login app` and send the two tokens when the bot asks.

Upstream recommends doing the app login from a separate Matrix account: if
you use your main account, your own messages are sent with the app's name
and picture.

The bridge's source also has an `email` login method (signing in with your
Slack email address); it is not documented upstream. Send `login` to see
which methods your version offers.

## Using it

### How chats appear

After a token login the bridge creates rooms for your recent conversations
and invites you. How many is the bridge setting
`network.backfill.conversation_count`; upstream's example configuration has
`-1`, which bridges every conversation Slack lists at sign-in. After an app
login, it bridges the chats the app is in. Each Slack user appears as a
ghost user. Upstream supports sharing one channel room between several
Matrix users who are each logged in.

### Start a new chat

- Upstream supports creating a DM by inviting a Slack ghost user to a
  Matrix room.
- `start-chat <identifier>` (or `pm`) also exists. Not documented upstream;
  the bridge's source expects a Slack member ID.

### Bridge a channel for people without a Slack login

After `login app`, `set-relay` in a bridged room sends messages from Matrix
users who have not logged in through the app, "with a custom name &
avatar" (upstream). Relay mode must be allowed first, with
`BRIDGE_SLACK_RELAY=true`, and only bridge admins may set a relay
([README.md](README.md#relay-mode)). Not tried with this tool.
Details: <https://docs.mau.fi/bridges/general/relay-mode.html>.

### Useful commands

**Not confirmed against a running bot**
([README.md](README.md#what-every-bridge-page-leaves-out)).

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `cancel` | Cancels a login or other action in progress |
| `login <token\|app>` | Logs in (see above) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out |
| `start-chat <identifier>` (or `pm`) | Starts a DM |
| `search <query>` | Searches for users |
| `bridge [login ID] <chat ID>` | Links the current room to an existing conversation |
| `id` | Shows the current room's conversation ID |
| `unbridge` | Unlinks the current room |
| `set-relay`, `unset-relay` | Relay mode on or off for the current room |

## Log out and disconnect

Send `list-logins` to see your login ID, then `logout <login ID>`.

## Limits and risks

- Upstream documents no ban or terms-of-service warning for Slack.
- No phone needs to stay online.
- See "What it bridges" for missing features.

## Tested with this tool

Never started with this tool; see [The bridges](README.md#the-bridges).

Sources:

- <https://docs.mau.fi/bridges/go/slack/index.html>
- <https://docs.mau.fi/bridges/go/slack/authentication.html>
- <https://github.com/mautrix/slack/blob/main/ROADMAP.md>
