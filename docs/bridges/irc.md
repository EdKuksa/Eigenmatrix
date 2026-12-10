# IRC (Heisenbridge)

The IRC bridge is [Heisenbridge](https://github.com/hifi/heisenbridge), a
bouncer-style Matrix IRC bridge. Its bot is `@heisenbridge:example.com`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

Heisenbridge acts as an IRC bouncer inside Matrix, keeping persistent IRC
connections on behalf of Matrix users or bridging channels via relaybot rooms.

Bridged:

- One IRC connection per Matrix user per IRC network (bouncer mode), or shared
  relaybot rooms for multiple Matrix users.
- Direct messages and IRC channels, with TLS, SASL, NickServ, and CertFP
  authentication configured directly inside Matrix.
- Stateless on the bridge side: all network definitions, server lists, and
  user settings live in Matrix rooms and account data, so Heisenbridge uses
  **no PostgreSQL database**.

Not bridged:

- End-to-end encrypted Matrix rooms (Heisenbridge does not support MSC4190
  encryption; it works with `AUTH=mas` in unencrypted rooms).
- Message history backfill (stateless bridge; only live messages are bridged).
- Double puppeting (left out of `BRIDGE_DOUBLE_PUPPET`).

## Switch it on

Add `BRIDGE_IRC=true` (and optionally `BRIDGE_IRC_OWNER`) to
`integrations.env`, then run `./eigenmatrix up`:

    BRIDGE_IRC=true
    BRIDGE_IRC_OWNER=@alice:example.com

Settings in `integrations.env`:

| Setting | Default | Meaning |
|---|---|---|
| `BRIDGE_IRC_OWNER` | first Matrix ID in `BRIDGE_ADMIN` | Matrix user ID of the bridge owner (if unset and `BRIDGE_ADMIN` has no `@user:server` entry, the first local user to DM `@heisenbridge:example.com` claims ownership) |
| `BRIDGE_IRC_PORT` | `9898` | Internal appservice TCP port inside the stack network; must be **1024 or higher** (Heisenbridge runs as `RUN_UID`, not root) |
| `BRIDGE_IRC_IDENTD` | `false` | Enable the built-in identd listener on port 113 inside the container (runs as `RUN_UID` with no extra capabilities) |

### Refused mautrix settings and non-mautrix layout

Heisenbridge is configured via CLI flags and its Matrix admin room rather than
mautrix YAML:

- **`BRIDGE_IRC_USERS`**, **`BRIDGE_IRC_ADMINS`**, **`BRIDGE_IRC_RELAY`**,
  **`BRIDGE_IRC_HISTORY`**, and **`BRIDGE_IRC_ENCRYPTION=on` / `required`**
  are **refused**.
- If you enable **`BRIDGE_ENCRYPTION=on`** (or `required`) globally alongside
  `BRIDGE_IRC=true`, you must set **`BRIDGE_IRC_ENCRYPTION=off`** in
  `integrations.env` explicitly.
- **No database:** no `synapse_bridge_irc` PostgreSQL database or role is
  created.
- **No `config.yaml` or `custom/bridges/irc.yaml`:** eigenmatrix mounts
  `SECRETS_DIR/bridges/irc/registration.yaml` read-only at `/data` and passes
  `-p`, `-o`, and `-i` as container arguments. `./eigenmatrix config explain
  irc` and `config show --generated-only irc` are refused;
  `./eigenmatrix config show irc` prints the redacted registration file.
- **Logging:** logs to container stdout (`./eigenmatrix logs bridge-irc`),
  with no file log on disk.

## Log in

Heisenbridge has no single remote login command. Instead, you configure IRC
networks and your IRC identity inside Matrix:

1. Start a direct chat with `@heisenbridge:example.com` from the
   `BRIDGE_IRC_OWNER` account (or the first local user if unset).
2. Send `help` to confirm the owner room is active and see available commands.
3. Add an IRC network and server, for example:

       addnet libera
       addserver libera irc.libera.chat 6697 --tls

4. Open a network room with `open libera` to connect to the network, then set
   your nickname, SASL credentials, or NickServ auth inside that network room.

## Using it

### Channels and direct messages

- Inside a network room, send `join #channel` to join an IRC channel (the
  bridge creates a Matrix room for it and invites you).
- Send `query <nick>` in the network room to start a direct message with an
  IRC user, or accept invites when someone messages you on IRC.
- Ghost users follow the `@irc_...:example.com` namespace.

### Relaybot rooms

To share an IRC channel with Matrix users who do not maintain their own IRC
connections, invite `@heisenbridge:example.com` to an unencrypted Matrix room
and use Heisenbridge's relay commands inside the room (configured in Matrix,
not via `BRIDGE_IRC_RELAY`).

### Useful commands

Sent in your DM with `@heisenbridge:example.com` or inside a network room
(**send `help` to confirm commands in your running version**):

| Command | Where | What it does |
|---|---|---|
| `help` | Admin DM or network room | Lists available commands |
| `addnet <name>` | Admin DM | Defines an IRC network |
| `delnet <name>` | Admin DM | Removes an IRC network definition |
| `addserver <net> <host> <port> [--tls]` | Admin DM | Adds a server to a network |
| `delserver <net> <host>` | Admin DM | Removes a server from a network |
| `open <net>` | Admin DM | Opens a network room and connects to IRC |
| `join <#channel> [key]` | Network room | Joins an IRC channel |
| `part [#channel]` | Channel or network room | Leaves an IRC channel |
| `nick <nickname>` | Network room | Sets or changes your IRC nickname |
| `sasl <user> <password>` | Network room | Configures SASL authentication |

Run `./eigenmatrix bridge health` (or `--json`) to check container health,
registration validity, and Synapse appservice ping.

## Log out and disconnect

Heisenbridge does not use mautrix `list-logins` / `logout`.

- To disconnect from an IRC network, close or leave its network room, or run
  `delserver` / `delnet` in your DM with `@heisenbridge:example.com`.
- To stop the bridge completely, set `BRIDGE_IRC=false` in `integrations.env`
  and run `./eigenmatrix up`.

## Limits and risks

- **Unencrypted rooms only:** Heisenbridge cannot participate in encrypted
  Matrix rooms.
- **IRC server policies:** many IRC networks require SASL authentication or
  block connections from cloud/datacenter IP ranges. If a network requires
  identd, note that `BRIDGE_IRC_IDENTD=true` listens on port 113 inside the
  container without elevated capabilities and is not published on the host by
  default.
- **Registration updates:** changing `BRIDGE_IRC_PORT` updates
  `registration.yaml` and restarts Synapse once on the next `./eigenmatrix up`.

## Tested with this tool

Started in the automated test suite (`new-bridges`): refused mautrix settings
(`BRIDGE_IRC_RELAY=true`, etc.), stateless setup (verified no
`synapse_bridge_irc` PostgreSQL database exists), hardened container bounds,
appservice registration, `./eigenmatrix bridge health --json` appservice ping,
and `doctor` checks pass. It has not been connected to an external IRC network
through this tool.

Sources:

- <https://github.com/hifi/heisenbridge>
