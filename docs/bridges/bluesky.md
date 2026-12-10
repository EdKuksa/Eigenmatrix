# Bluesky

The bridge is mautrix-bluesky. Its bot is `@blueskybot:example.com` and its
command prefix, for rooms other than your management room, is `!bsky`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

Direct messages only (upstream: "A Matrix-Bluesky DM puppeting bridge").
Posts and feeds are not bridged.

Upstream publishes no feature list for this bridge (its README has the
link to one commented out), so which message features work is not
documented upstream.

## Switch it on

`BRIDGE_BLUESKY=true` in `integrations.env`, then `./eigenmatrix up`. It needs no
settings of its own.

History: `BRIDGE_BLUESKY_HISTORY` (`none` by default) gives each new
chat's room its last messages; set it before you log in
([README.md](README.md#message-history)). Not tried with history on.

## Log in

1. Start a direct chat with `@blueskybot:example.com`.
2. Send `login`.
3. When asked, send your Bluesky *PDS* domain (the server your account
   lives on). If you do not run your own, it is probably `bsky.social`.
4. Send your account's email address or handle (for example
   `username.bsky.social`, or your own domain if you connected one).
5. Send your password. If your account has two-factor authentication,
   create an app password in Bluesky and send that instead.
6. The bot tells you the login worked and bridges recent chats.

## Using it

### How chats appear

After login the bridge bridges your recent chats and invites you. Each
Bluesky user appears as a ghost user.

### Start a new chat

Not documented upstream, and the bridge's source has no command for it.
Start the conversation in Bluesky; it then appears in Matrix.

### Useful commands

**Not confirmed against a running bot**
([README.md](README.md#what-every-bridge-page-leaves-out)).

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `cancel` | Cancels a login or other action in progress |
| `login` | Logs in (see above) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out |
| `id` | Shows the current room's chat ID |
| `unbridge` | Unlinks the current room |

## Log out and disconnect

Send `list-logins` to see your login ID, then `logout <login ID>`.

If you used an app password, you can also delete it in Bluesky's settings.

## Limits and risks

- Upstream documents no ban or terms-of-service warning for Bluesky.
- Upstream documents no feature list, so limits are unknown.
- No phone needs to stay online.

## Tested with this tool

Never started with this tool; see [The bridges](README.md#the-bridges).

Sources:

- <https://docs.mau.fi/bridges/go/bluesky/index.html>
- <https://docs.mau.fi/bridges/go/bluesky/authentication.html>
- <https://github.com/mautrix/bluesky> (README)
