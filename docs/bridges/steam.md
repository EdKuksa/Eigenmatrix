# Steam

The Steam bridge is
[matrix-steam-bridge](https://github.com/jasonlaguidice/matrix-steam-bridge),
built on mautrix bridgev2 with an embedded SteamKit connector. Its bot is
`@steambot:example.com` and its command prefix, for rooms other than your
management room, is `!steam`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

The bridge signs in to your Steam account as a Steam client and bridges your
Steam friends and direct messages into Matrix rooms.

Bridged:

- Steam friends list sync on startup and one-to-one direct chat messages.
- Text, media, and online/presence status options.
- Managed end-to-bridge encryption (`msc4190`), double puppeting, relay mode,
  and message history backfill.

Not bridged:

- Steam voice chat and calls.
- Steam Store, community forums, and activity feeds.

## Switch it on

Add `BRIDGE_STEAM=true` to `integrations.env` and run `./eigenmatrix up`. The
bridge gets its own PostgreSQL role and database (`synapse_bridge_steam`)
automatically.

Standard per-bridge settings apply: `BRIDGE_STEAM_USERS`,
`BRIDGE_STEAM_ADMINS`, `BRIDGE_STEAM_HISTORY`, `BRIDGE_STEAM_RELAY`, and
`BRIDGE_STEAM_ENCRYPTION` (or global `BRIDGE_ADMIN` and `BRIDGE_ENCRYPTION`).

### How Steam differs from the 12 mautrix bridges

- **Rendered directly from `integrations.env`:** eigenmatrix writes
  `SECRETS_DIR/bridges/steam/config.yaml` and `registration.yaml` directly
  rather than merging a `custom/bridges/steam.yaml` file. `./eigenmatrix config
  explain steam` and `./eigenmatrix config show --generated-only steam` are
  refused; `./eigenmatrix config show steam` prints the rendered configuration
  with secrets hidden.
- **Persisted keys outside the container mount:** generated keys (`prov`,
  `media`, `pickle`) are stored in `SECRETS_DIR/bridges/steam.keys` (mode
  `600`, root-owned, outside `bridges/steam/`) so they survive re-renders,
  updates, and backups without being exposed in `compose.yaml`.
- **Base permissions entry:** eigenmatrix writes `"*": relay` alongside your
  `BRIDGE_STEAM_USERS` (`user`) and `BRIDGE_STEAM_ADMINS` (`admin`) entries in
  `bridge.permissions`. Relay mode stays off (`bridge.relay.enabled: false`)
  unless you set `BRIDGE_STEAM_RELAY=true` and an admin enables it in a room.
- **Logging:** logs to container stdout at level `info`
  (`./eigenmatrix logs bridge-steam`), with no file log in
  `DATA_DIR/bridges/steam/`.

## Log in

1. Start a direct chat with `@steambot:example.com`.
2. Send `help` to see the commands your version supports, then send `login`.
3. Choose the login flow the bot offers (Steam Guard QR code or Steam account
   name and password):
   - **QR code:** scan the QR code with the Steam mobile app and approve the
     sign-in.
   - **Credentials:** enter your Steam account name and password, then approve
     the Steam Guard prompt in the Steam mobile app or enter the Steam Guard
     code sent to your email.
4. Once approved, the bot confirms the login and syncs your Steam friends.

## Using it

### How chats appear

After login, the bridge syncs your Steam friends list and creates portal rooms
for conversations, inviting your Matrix account. Each Steam friend appears as
a ghost user (`@steam_...:example.com`).

### Useful commands

Sent in your management room (**not confirmed against a live Steam login**;
send `help` to see every command offered by your running version):

| Command | What it does |
|---|---|
| `help` | Lists available commands |
| `version` | Shows the bridge version |
| `cancel` | Cancels a login or other action in progress |
| `login` | Signs in to Steam (QR or credentials + Steam Guard) |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out and forgets the stored Steam session |
| `id` | Shows the current room's chat ID |
| `unbridge` | Unlinks the current room |
| `set-relay`, `unset-relay` | Turns relay mode on or off for the current room |

Run `./eigenmatrix bridge health` (or `--json`) to check container health,
registration validity, and Synapse appservice ping.

## Log out and disconnect

Send `list-logins` to `@steambot:example.com`, then send `logout <login ID>`.

You can also revoke authorized sessions in the Steam mobile app or under
**Account Details -> Steam Guard -> Manage Steam Guard** on Steam.

## Limits and risks

- **Third-party client:** `matrix-steam-bridge` connects via SteamKit rather
  than the official Steam client; evaluate the risk before using it with a
  valuable Steam account.
- **Steam Guard prompts:** Valve may require periodic Steam Guard
  re-authentication if a session expires or your server IP changes.
- **No `custom/bridges/steam.yaml`:** configuration options beyond the managed
  `integrations.env` settings are not merged via custom YAML files.

## Tested with this tool

Started in the automated test suite (`new-bridges`): dedicated PostgreSQL
database (`synapse_bridge_steam`), `SECRETS_DIR/bridges/steam.keys` isolation
outside the container mount, hardened container bounds, appservice
registration, `./eigenmatrix bridge health --json` appservice ping, and
`doctor` checks pass. It has not been logged in to a live Steam account
through this tool.

Sources:

- <https://github.com/jasonlaguidice/matrix-steam-bridge>
