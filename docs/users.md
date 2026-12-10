# Accounts and invite codes

    ./eigenmatrix user list
    ./eigenmatrix user add alice --generate
    ./eigenmatrix invite create

Manage every local account from the command line without external admin tools
or `curl` calls. `eigenmatrix` talks to Synapse's internal admin API using its
own internal account ([The internal account](#the-internal-account)).

Pass local names as `alice` or `@alice:example.com`. Accounts on remote
servers cannot be managed here ([People from other servers](#people-from-other-servers)).

All commands work under both `AUTH=synapse` (default) and `AUTH=mas`; see
[authentication.md](authentication.md#accounts) for mode-specific behavior.

## The commands

`user list`, `user show`, `user add`, `user password`, `user devices`,
`user logout-device`, `user logout-all`, `user sign-out`, `user lock`,
`user unlock`, `user suspend`, `user unsuspend`, `user deactivate`,
`user reactivate`, `user admin`, `user email`, `user link`, `user unlink`,
`user offboard`, and `invite create`, `invite list`, `invite revoke`. Full
command syntax is in [reference.md](reference.md#accounts).

Every command exits non-zero on refusal or failure. Non-interactive runs work
when you supply confirmation flags or stdin inputs: `--yes` for `deactivate`,
`logout-all`, and `offboard`, and `--generate` or a password on stdin for
`add` and `password`.

## Adding people

    ./eigenmatrix user add alice
    ./eigenmatrix user add alice --generate
    ./eigenmatrix user add bob --admin

`user add` prompts for a password twice (or reads one line from stdin without a
terminal). `--generate` creates a strong password and prints it once without
saving it.

`--admin` grants server admin rights (manage all local accounts and rooms via
admin APIs or admin tools). Toggle admin rights later with
`./eigenmatrix user admin <name> on|off`.

With `PASSWORDS=false` ([authentication.md](authentication.md#passwords-on-or-off)),
`user add` creates a passwordless account and refuses `--generate`; link it to
the user's identity provider subject next.

## One account, devices, sessions, and provider links

    ./eigenmatrix user show alice
    ./eigenmatrix user devices alice [--json]
    ./eigenmatrix user logout-device alice DEVICEID
    ./eigenmatrix user logout-all alice [--yes]
    ./eigenmatrix user sign-out alice
    ./eigenmatrix user link alice <subject>
    ./eigenmatrix user link --from-file people.txt
    ./eigenmatrix user unlink alice

- **`user show`** displays account state, admin flag, type, email addresses,
  double-puppeting status, and (when `OIDC_ISSUER` is set) provider link.
- **`user devices`** lists an account's devices (`--json` emits a `schema: 1`
  JSON object; see [monitoring.md](monitoring.md)). Under `AUTH=mas`, it also
  notes that sessions are managed by MAS.
- **`user logout-device <name> <device_id>`** removes a single device under
  `AUTH=synapse`. Under `AUTH=mas`, MAS owns sessions and devices, so
  `user logout-device` fails closed and directs you to `user logout-all`.
- **`user logout-all <name> [--yes]`** and **`user sign-out <name>`** both end
  every active device and session of the account (including MAS sessions under
  `AUTH=mas`). `user logout-all` asks you to confirm by typing the account name
  (or `--yes` non-interactively); `user sign-out` executes immediately without
  a prompt and reminds you if double puppeting still applies. Neither stops
  double puppeting, because the bridges' shared token is not a user session
  ([bridges/README.md](bridges/README.md#double-puppeting)): use `user lock`,
  `bridge double-puppet remove`, or remove the account from
  `BRIDGE_DOUBLE_PUPPET_USERS` and run `up`.
- **`user link` / `user unlink`** associate or remove an OIDC provider subject
  (`--from-file` links a batch atomically; `user unlink --all` clears all
  links). `user unlink` leaves active sessions open; follow with
  `user sign-out` or `user logout-all` if needed. See
  [authentication.md](authentication.md#linking-an-account).

## Invite codes

By default, nobody can self-register (`REGISTRATION=closed`). Only `closed` and
`invite` are supported. To enable invite codes:

1. Set `REGISTRATION=invite` in `config.env` and run `./eigenmatrix up`.
2. Create a code:

       ./eigenmatrix invite create

   Defaults to one use and 7 days (`--uses <N>`, `--expires <days|never>`).
   It prints the code, expiry, and registration URL.
3. Inspect or revoke codes:

       ./eigenmatrix invite list
       ./eigenmatrix invite revoke <code_id>
       ./eigenmatrix invite revoke --all-unused

   Revoking a code does not affect accounts already created with it.

`invite create` refuses while `REGISTRATION=closed` or before `up` applies
`REGISTRATION=invite`. Switching back to `REGISTRATION=closed` disables
password sign-up with existing codes; under `AUTH=mas` with an OIDC provider,
existing unused codes still allow first-time OIDC sign-up until revoked with
`invite revoke --all-unused`
([authentication.md](authentication.md#who-gets-an-account)).

## Resetting a password

    ./eigenmatrix user password alice
    ./eigenmatrix user password alice --generate

Prompts twice (or reads stdin) or generates a one-time password. By default,
every session is signed out; pass `--keep-sessions` to leave active devices
signed in. Signing out devices without key backup can lose undecrypted message
history.

Refused when `PASSWORDS=false` unless emergency password access is active
([authentication.md](authentication.md#the-way-back-in)). With email enabled
(`SMTP_HOST`), users can also self-reset passwords via "Forgot password?"
([email.md](email.md)).

## Email addresses

    ./eigenmatrix user email alice
    ./eigenmatrix user email alice alice@example.org
    ./eigenmatrix user email alice --remove alice@example.org

Email addresses are used for self-service password resets ([email.md](email.md)).
Addresses added with `user email` are marked confirmed immediately without
sending a verification email, and duplicate addresses across accounts are
refused. Works under both `AUTH=synapse` and `AUTH=mas`, with or without
`SMTP_HOST`.

## Lock, suspend, deactivate, or reactivate

| Action | Can sign in | Can send, join, invite | Reversible | Keeps rooms and history |
|---|---|---|---|---|
| **lock** | No (active sessions stop) | No | Yes (`user unlock`) | Yes |
| **suspend** | Yes (read-only) | No (may still leave rooms / redact own messages) | Yes (`user unsuspend`) | Yes |
| **deactivate** | No | No | `AUTH=synapse`: no; `AUTH=mas`: yes (`user reactivate`) | Leaves all rooms; messages stay in rooms |

- **Lock (`user lock` / `user unlock`):** immediately blocks compromised or
  paused accounts without removing rooms or memberships.
- **Suspend (`user suspend` / `user unsuspend`):** puts an account in read-only
  mode.
- **Deactivate (`user deactivate`):** signs out all sessions, removes email
  addresses (and password under `AUTH=synapse`), leaves every room, rejects
  pending invites, and keeps the localpart permanently reserved. Prompts for
  the username (or `--yes`).
- **Reactivate (`user reactivate <name>`):** under `AUTH=mas`, reopens a
  deactivated account with its previous password and clears the erased flag
  (the user must be re-invited to rooms). Under `AUTH=synapse`, deactivation is
  permanent and `user reactivate` refuses.

**Double puppeting:** locking or deactivating an account listed in
`BRIDGE_DOUBLE_PUPPET_USERS` also excludes it from double puppeting, restarts
Synapse alone, and verifies that the double-puppeting token can no longer act
as the account (reporting `STILL PUPPETABLE` and exiting non-zero if
verification fails). Unlocking or reactivating does not re-enable double
puppeting ([bridges/README.md](bridges/README.md#double-puppeting)).
`user admin <name> on` refuses double-puppeted accounts unless
`BRIDGE_DOUBLE_PUPPET_ADMINS=true`. Neither `lock` nor `deactivate` logs the
user out of remote bridge networks; use [`user offboard`](#offboarding-a-user)
to handle everything together.

### What --erase does, and does not

    ./eigenmatrix user deactivate alice --erase

Marks the account as erased: clears its display name and avatar and hides its
message content from users who join rooms later. It does **not** remove copies
already visible to current room members, copies on federated servers, uploaded
files in the media store, or earlier backups.

### Offboarding a user

    ./eigenmatrix user offboard alice --dry-run
    ./eigenmatrix user offboard alice
    ./eigenmatrix user offboard alice --deactivate --erase --yes

`user offboard` runs the full offboarding sequence in both `AUTH=synapse` and
`AUTH=mas` modes and prints a five-part summary:

1. **Remote-network bridge logins (first):** while the user still has bridge
   permission, queries and logs out active logins via each mautrix bridge's
   provisioning API. Non-provisioning bridges are reported explicitly:
   - **`imessage`:** single-user bridge; prompts you to disable
     `BRIDGE_IMESSAGE` or change `BRIDGE_IMESSAGE_USER`.
   - **`irc` (Heisenbridge):** manual step to remove the user's IRC connections
     in `@heisenbridge:<MATRIX_SERVER_NAME>`.
   - **`email` (Postmoogle):** manual step to review mailboxes and remove the
     user from `BRIDGE_EMAIL_ADMINS` and Postmoogle rooms.
   - Unreachable or disabled-provisioning bridges are flagged without aborting
     the remaining Matrix lock/revocation steps (exits non-zero if any
     automated bridge logout failed).
2. **Matrix authentication, sessions, and double puppeting:** locks the account
   and ends all active sessions by default (or deactivates with `--deactivate`
   / `--erase`), excludes it from double puppeting if applicable, restarts
   Synapse, and verifies token refusal.
3. **Five-area report:** Matrix auth/sessions (including an OIDC reminder that
   disabling here does not disable the upstream identity provider), double
   puppeting status, per-bridge logout counts/manual actions, matching
   `integrations.env` settings to clean up, and retained data (bridge DB rows,
   portal rooms, Synapse media/history, federated copies, backups).

`--dry-run` inspects everything without making changes. Without `--dry-run`,
`offboard` requires typing the account name (or `--yes`).

## Safety rules

`eigenmatrix` refuses:

- locking, suspending, deactivating, offboarding, or removing admin rights from
  the last active human server admin (eigenmatrix's internal account and bots
  do not count);
- modifying its own internal account (`EIGENMATRIX_ADMIN_USER`);
- modifying application-service accounts: bridge bots, bridged remote-network
  users, the call authorization bot, and the Hookshot webhook bot;
- managing accounts on remote servers.

`user list` classifies accounts in its `TYPE` column:

- `person`: regular user accounts;
- `bot`: application-service bots (bridges, calls, webhooks) and accounts with
  `bot` or `support` user type (as well as dedicated bot accounts created for
  ecosystem bots such as Draupnir, Baibot, Fetchery bot, and Matrix Music Bot);
- `internal`: eigenmatrix's internal admin account;
- `bridge`: bridged remote-network accounts (omitted by default and counted at
  the bottom; pass `user list --all` to list them).

## People from other servers

Remote users (`@sam:matrix.org`) do not need accounts on your server; invite or
message them by full Matrix ID whenever `ENABLE_FEDERATION=true` (default).

## The internal account

To call Synapse's admin API without storing a human admin's password,
`eigenmatrix` creates its own internal account (`@eigenmatrix-admin:<domain>`,
customizable via `EIGENMATRIX_ADMIN_USER` before first `up`):

- Created on the first `up` under `AUTH=synapse` via shared-secret registration
  as a server admin with user type `support` (hidden from the user directory)
  and a discarded random password.
- On a fresh server with `REGISTRATION=invite`, someone registering in the
  brief window before the internal account is created could claim the name
  (handled below).
- Its token is stored in `SECRETS_DIR/eigenmatrix_admin_token` (mode `600`,
  never printed).
- Under `AUTH=synapse`, `eigenmatrix` mints fresh tokens as needed via its own
  narrowly scoped appservice registration
  (`SECRETS_DIR/appservices/eigenmatrix.yaml`, namespace restricted solely to
  the internal account). Treat `eigenmatrix_as_token` as admin-equivalent:
  rotate it with `./eigenmatrix secrets renew` or by removing
  `eigenmatrix_as_token` and `eigenmatrix_hs_token` and running `up`.
- `doctor` checks internal admin access without minting or displaying tokens,
  and backups preserve the account, token, and registration.

If `EIGENMATRIX_ADMIN_USER` is already taken by an account `eigenmatrix` did
not create (not user type `support`), `up` refuses to take it over and exits 3
([troubleshooting.md](troubleshooting.md#not-ready-service)). Set
`EIGENMATRIX_ADMIN_USER` to an unused localpart and rerun `up`. If the internal
account was deactivated or stripped of admin rights outside `eigenmatrix`,
choose a new `EIGENMATRIX_ADMIN_USER`, remove
`SECRETS_DIR/eigenmatrix_admin_token`, and run `up`.

Under `AUTH=mas`, the internal account uses a MAS admin client instead of a
Synapse appservice registration; see
[authentication.md](authentication.md#accounts).

## The admin API

Synapse's admin API (`/_synapse/admin/`) is blocked on public endpoints by
`edge` ([reverse-proxy.md](reverse-proxy.md#what-edge-does)). For operations
beyond `eigenmatrix`'s CLI:

- **From the host** (passing the token on stdin so it never appears in process
  arguments):

      docker exec -i matrix-synapse-1 curl -s -H @- \
        http://localhost:8008/_synapse/admin/v2/users/@alice:example.com \
        <<< "Authorization: Bearer <the token>"

  Replace `matrix` with your `COMPOSE_PROJECT` if changed.

- **From a browser admin UI** (such as synapse-admin) over an SSH tunnel:

      docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' matrix-synapse-1
      ssh -L 18008:<container-ip>:8008 you@server

  Then point the tool at `http://localhost:18008` (the container IP changes
  when the container is recreated).
