# Email (Postmoogle)

> **Looking for homeserver outbound email (password resets and notifications)?**
> This page is about **Postmoogle**, a bridge that turns Matrix rooms into
> incoming and outgoing email mailboxes. For Synapse and MAS outbound SMTP
> settings (`SMTP_HOST`, `SMTP_FROM`, `eigenmatrix email test`), see
> [docs/email.md](../email.md).

The email bridge is [Postmoogle](https://gitlab.com/etke.cc/postmoogle), an
SMTP server and Matrix bot that turns Matrix rooms into email mailboxes. Its
bot is `@postmoogle:example.com` and its command prefix is `!pm`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

Postmoogle runs an SMTP listener and logs into Synapse as
`@postmoogle:example.com`, delivering incoming mail into Matrix rooms and
sending outgoing email from those rooms.

Bridged:

- Incoming SMTP email for mailboxes under `BRIDGE_EMAIL_DOMAIN` delivered into
  bound Matrix rooms (including subjects, text/HTML bodies, and attachments up
  to `BRIDGE_EMAIL_MAX_SIZE` MB).
- Outgoing email replies sent from Matrix rooms directly via MX lookup or
  through an optional outbound SMTP smart host (`BRIDGE_EMAIL_RELAY_HOST`).
- Native Matrix end-to-end encryption in mailbox rooms using Postmoogle's own
  built-in crypto store backed by its dedicated PostgreSQL database
  (`synapse_bridge_email`).

Not bridged:

- Historical mail import (bridges new SMTP mail only; no backfill).
- Double puppeting (not supported; left out of `BRIDGE_DOUBLE_PUPPET`).

## Switch it on

**Requires `AUTH=synapse`:** Postmoogle logs in as `@postmoogle:example.com`
using Matrix password login (`m.login.password`). It is **not supported with
`AUTH=mas`**: both `./eigenmatrix up` and `./eigenmatrix mas check` refuse
`BRIDGE_EMAIL=true` when `AUTH=mas` is enabled.

Add `BRIDGE_EMAIL=true` and your mail domain to `integrations.env`, then run
`./eigenmatrix up`:

    BRIDGE_EMAIL=true
    BRIDGE_EMAIL_DOMAIN=example.com
    BRIDGE_EMAIL_SMTP_PORT=2525

Settings in `integrations.env`:

| Setting | Default | Meaning |
|---|---|---|
| `BRIDGE_EMAIL_DOMAIN` | `MATRIX_SERVER_NAME` | Mail domain for bridged mailboxes |
| `BRIDGE_EMAIL_SMTP_PORT` | `2525` | Local TCP port (**1024 or higher**, published on `BIND_ADDRESS`, default `127.0.0.1`) for incoming SMTP connections; must not collide with `CALLS_TCP_PORT` or `COTURN_PORT` |
| `BRIDGE_EMAIL_MAX_SIZE` | `10` | Maximum email size in MB (minimum `1`) |
| `BRIDGE_EMAIL_ADMINS` | `BRIDGE_ADMIN` | Space- or comma-separated Matrix admin user IDs (allowed users are managed in Matrix with `!pm users`) |
| `BRIDGE_EMAIL_RELAY_HOST` | unset | Optional outbound SMTP smart host |
| `BRIDGE_EMAIL_RELAY_PORT` | `587` | Outbound SMTP relay TCP port (when `BRIDGE_EMAIL_RELAY_HOST` is set) |
| `BRIDGE_EMAIL_RELAY_USERNAME` | unset | Optional outbound SMTP relay username (requires `BRIDGE_EMAIL_RELAY_HOST`) |

Store an optional outbound relay password in the secrets folder rather than
`integrations.env`:

    ./eigenmatrix secrets set BRIDGE_EMAIL_RELAY_PASSWORD

### Refused mautrix settings and secret isolation

- **`BRIDGE_EMAIL_USERS`**, **`BRIDGE_EMAIL_RELAY=true`**,
  **`BRIDGE_EMAIL_HISTORY`**, and **`BRIDGE_EMAIL_ENCRYPTION=on` /
  `required`** are **refused** (allowed users are managed with `!pm users`,
  outbound relaying uses `BRIDGE_EMAIL_RELAY_HOST`, Postmoogle bridges new
  mail only, and room E2EE is handled natively by Postmoogle).
- If you enable **`BRIDGE_ENCRYPTION=on`** (or `required`) globally alongside
  `BRIDGE_EMAIL=true`, you must set **`BRIDGE_EMAIL_ENCRYPTION=off`** in
  `integrations.env` explicitly.
- **Secret isolation:** Postmoogle reads its rendered environment file from
  `SECRETS_DIR/bridges/email/.env` (mounted **read-only** at `/data/.env`),
  and connects to Synapse through the internal `edge:18008` listener. Its
  generated bot password (`SECRETS_DIR/bridges/email.bot_password`), AES data
  key (`SECRETS_DIR/bridges/email.data_secret`), and database password
  (`SECRETS_DIR/bridges/email.db_password`) live outside the container mount
  and never appear in `compose.yaml`, `docker inspect`, or container logs.
- **No `custom/bridges/email.yaml`:** `./eigenmatrix config explain email` and
  `config show --generated-only email` are refused. `./eigenmatrix config show
  email` prints the rendered `.env` file with all credentials redacted.
- **Logging:** logs to container stdout at level `INFO`
  (`./eigenmatrix logs bridge-email`).

## Log in

There is no remote account login step. Eigenmatrix provisions the
`@postmoogle:example.com` account on Synapse and Postmoogle authenticates
automatically at startup.

To set up your first mailbox:

1. Create a Matrix room (encrypted or unencrypted) and invite
   `@postmoogle:example.com`.
2. Send `!pm help` in the room to verify the bot answers and list available
   commands.
3. Bind an email address to the room, for example:

       !pm mailbox inbox

   Messages addressed to `inbox@<BRIDGE_EMAIL_DOMAIN>` now arrive in that room.

## Using it

### Inbound and outbound mail routing

- **Inbound mail:** `bridge-email` publishes `BRIDGE_EMAIL_SMTP_PORT` (default
  `2525`) on `BIND_ADDRESS` (default `127.0.0.1`). Forward external port 25
  traffic from your firewall, router, or mail gateway to that port, and
  publish DNS `MX` records for `BRIDGE_EMAIL_DOMAIN`.
- **Outbound mail:** without `BRIDGE_EMAIL_RELAY_HOST`, Postmoogle delivers
  directly to destination MX servers (which requires unblocked outbound port
  25 and proper `SPF`, `DKIM`, and reverse DNS `PTR` records). On networks
  that block outbound port 25, configure `BRIDGE_EMAIL_RELAY_HOST`,
  `BRIDGE_EMAIL_RELAY_PORT`, `BRIDGE_EMAIL_RELAY_USERNAME`, and
  `./eigenmatrix secrets set BRIDGE_EMAIL_RELAY_PASSWORD`.

### Useful commands

Sent in a room with `@postmoogle:example.com` (**send `!pm help` to confirm
commands in your running version**):

| Command | What it does |
|---|---|
| `!pm help` | Lists available commands |
| `!pm mailbox <localpart>` | Binds `<localpart>@<BRIDGE_EMAIL_DOMAIN>` to the current room |
| `!pm send` | Starts composing an outgoing email from the room |
| `!pm users` | Manages allowed Matrix users (admins only) |
| `!pm dkim` | Shows or manages DKIM DNS key settings (admins only) |
| `!pm delete` | Unbinds the mailbox from the current room |

Run `./eigenmatrix bridge health` (or `--json`) to check container state,
Synapse registration validity, and SMTP listener availability on
`BRIDGE_EMAIL_SMTP_PORT`.

## Log out and disconnect

Postmoogle does not use mautrix `list-logins` / `logout`.

- To stop bridging a mailbox, send `!pm delete` in the room or remove
  `@postmoogle:example.com` from it.
- To disable the bridge, set `BRIDGE_EMAIL=false` in `integrations.env` and
  run `./eigenmatrix up`.

## Limits and risks

- **Incompatible with `AUTH=mas`:** Postmoogle requires `AUTH=synapse`. If you
  plan to migrate to MAS later, disable `BRIDGE_EMAIL` first.
- **Email deliverability:** self-hosting SMTP requires valid `MX`, `SPF`,
  `DKIM`, and (for direct delivery) `PTR` DNS records. Many residential and
  cloud providers block outbound TCP port 25; use `BRIDGE_EMAIL_RELAY_HOST`
  with an external SMTP provider if outbound port 25 is blocked.
- **Spam and open-relay hygiene:** expose only inbound delivery for
  `BRIDGE_EMAIL_DOMAIN` and keep `BRIDGE_EMAIL_ADMINS` restricted to trusted
  administrators.

## Tested with this tool

Started in the automated test suite (`new-bridges`): refused settings
(`BRIDGE_EMAIL_USERS`, `BRIDGE_EMAIL_SMTP_PORT` below 1024, and `mas check`
refusal under `AUTH=mas`), safe `.env` quoting of special characters in
`BRIDGE_EMAIL_RELAY_PASSWORD`, secret isolation (`email.bot_password`,
`email.data_secret`, zero leaks in `compose.yaml`, `docker inspect`, or logs),
dedicated PostgreSQL database (`synapse_bridge_email`), hardened container
bounds, `edge:18008` blocking `/_synapse/admin/`, SMTP `220` banner on
`BRIDGE_EMAIL_SMTP_PORT`, `./eigenmatrix bridge health --json`, and `doctor`
checks pass. Real internet email delivery has not been tested in CI.

Sources:

- <https://gitlab.com/etke.cc/postmoogle>
