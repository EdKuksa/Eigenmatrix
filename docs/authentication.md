# Sign-in

Three settings control how people sign in:

- **`AUTH`**: who keeps accounts and signs people in. `synapse` (default): the
  homeserver itself. `mas`: the
  [Matrix Authentication Service](https://element-hq.github.io/matrix-authentication-service/)
  (MAS, called the sign-in service below), one additional service (`mas`) next
  to the homeserver.
- **`OIDC_ISSUER`** and the other `OIDC_*` settings: an external OpenID Connect
  provider (Authentik, Keycloak or similar). Both `AUTH=synapse` and `AUTH=mas`
  support one provider.
- **`PASSWORDS`**: whether passwords sign in (default `true`). `PASSWORDS=false`
  requires a provider as the only way in.

| `AUTH` | Provider | `PASSWORDS` | Element Web shows | Element X |
|---|---|---|---|---|
| `synapse` | none | `true` | the homeserver's password form | signs in with a password |
| `synapse` | set | `true` | the password form and a button for the provider (`OIDC_NAME`) | signs in with a password only |
| `synapse` | set | `false` | the provider's button only | **cannot sign in** |
| `mas` | none | `true` | the sign-in service's page, with a password form | the sign-in service's page |
| `mas` | set | `true` | the sign-in service's page: a password form and the provider | the same |
| `mas` | set | `false` | the sign-in service's page: the provider only | the same |

**Element X signs in through a provider only with `AUTH=mas`.** It uses OAuth
2.0 through the sign-in service or a direct password, not Synapse's built-in
SSO. With `AUTH=synapse` and `PASSWORDS=false`, Element X users cannot sign in:
`up` warns on every run, and `auth` and `doctor` report it.

`./eigenmatrix auth` prints the active sign-in mode, provider endpoints,
password policy, and account-creation rules. With neither a provider nor
`PASSWORDS=false`, `AUTH=synapse` renders identically to `AUTH` unset.

## Which one?

- **Passwords only:** `AUTH=synapse` without a provider. Simplest setup.
- **SSO for web clients and Element Desktop, minimal stack:** `AUTH=synapse`
  with a provider. Keep `PASSWORDS=true` if anyone uses Element X.
- **SSO everywhere, Element X included:** `AUTH=mas` with a provider.

What `AUTH=mas` adds:

- **Native OAuth 2.0 for newer clients.** Element X signs in through MAS and
  through your provider from there. Signing in a new device by QR code from an
  existing device is not configured by Eigenmatrix.
- **Account management pages** (`https://MAS_HOST/account/`) for passwords,
  email addresses, and active sessions.

What `AUTH=mas` costs:

- **A required dependency:** Synapse introspects every access token against
  `mas` (see [When the sign-in service is down](#when-the-sign-in-service-is-down)).
- **A second database** on the same PostgreSQL server (`synapse_mas` by
  default, with its own role; [database.md](database.md#bundled-default)).
- **An extra public hostname** (`MAS_HOST`) with its own DNS record and reverse
  proxy entry.
- **A one-way switch once used:** `up` refuses switching back to
  `AUTH=synapse`. A migrated server can run `mas revert` only until the sign-in
  service is first used ([Going back](#going-back)); after that, only restoring
  the pre-migration backup goes back.
- **Bot compatibility limits:** `BRIDGE_EMAIL`, `ENABLE_DRAUPNIR`, and
  `ENABLE_AI_BOT` are refused under `AUTH=mas`; `ENABLE_FETCHERY_BOT` and
  `ENABLE_MUSIC_BOT` require manually supplied access tokens (see
  [Bridges, webhooks and calls](#bridges-webhooks-and-calls)).

In both modes, `eigenmatrix` reaches its own internal account without a
password ([users.md](users.md#the-internal-account)), so account commands keep
working with `PASSWORDS=false`.

## How sign-in works

With `AUTH=synapse` and a provider:

    browser  ->  homeserver (https://MATRIX_HOMESERVER_HOST)  ->  your provider
                                                              <-  who signed in
    browser  <-  a one-time login token, handed to the web client
    app      ->  homeserver: the token for an access token

The web client redirects the browser to Synapse, which redirects to the
provider and receives the callback at
`https://MATRIX_HOMESERVER_HOST/_synapse/client/oidc/callback`. Synapse finds
or creates the account ([Who gets an account](#who-gets-an-account)) and hands
the web client a one-time login token. Synapse must be able to reach the
provider; the provider reaches Synapse only for
[back-channel logout](#back-channel-logout).

With `AUTH=mas`:

    app  ->  sign-in service (https://MAS_HOST)  ->  your provider
                                                 <-  who signed in
    app  <-  a token from the sign-in service
    app  ->  homeserver (https://MATRIX_HOMESERVER_HOST), with that token
             homeserver  ->  sign-in service: is this token valid, and whose?

1. Clients discover MAS via Synapse's auth metadata
   (`/_matrix/client/v1/auth_metadata`), which points to `https://MAS_HOST/`.
   The `.well-known` lookup files do not change.
2. Newer clients open MAS in a browser. Older clients call the classic login
   routes (`/_matrix/client/*/login`, `/logout`, `/refresh`) on
   `MATRIX_HOMESERVER_HOST`; `edge` routes those to `mas` inside the stack, so
   your reverse proxy entry for the homeserver does not change.
3. With a provider configured, MAS redirects the browser to the provider, then
   signs in to a linked account or prompts to confirm a new one
   ([Who gets an account](#who-gets-an-account)).
4. The client sends its MAS token to Synapse, which introspects it against
   `mas` and caches the result for up to two minutes.

**Do not put a forward-auth proxy (Authentik outpost, oauth2-proxy, etc.) in
front of `MATRIX_HOMESERVER_HOST` or `MAS_HOST`.** Matrix clients and
federating servers call those endpoints directly without a browser. Keep
`/_synapse/client` routed to Synapse unchanged
([reverse-proxy.md](reverse-proxy.md#what-to-route)).

## Settings

All sign-in settings are listed in
[reference.md](reference.md#sign-in-synapse-itself-or-the-matrix-authentication-service-mas)
and `./eigenmatrix settings`. Key settings:

| Setting | What it is |
|---|---|
| `AUTH` | `synapse` (default) or `mas`. |
| `PASSWORDS` | Whether passwords sign in (default `true`). See [Passwords on or off](#passwords-on-or-off). |
| `OIDC_*` | OpenID Connect provider settings, in either layout. See [The provider](#the-provider). |
| `REGISTRATION` | `closed` or `invite`: invite-code sign-up. See [Who gets an account](#who-gets-an-account). |
| `MAS_HOST` | With `AUTH=mas`: public hostname of the sign-in service (such as `auth.example.com`). Must be its own hostname with DNS ([setup.md](setup.md#step-1-dns)) and a reverse proxy entry ([reverse-proxy.md](reverse-proxy.md#what-to-route)), not a subpath. |
| `MAS_PORT` | Host port published by `edge` for `mas` (default `8085`). |
| `MAS_VERSION`, `MAS_IMAGE` | Pin or override the MAS image ([updating.md](updating.md#pinning)). |

`eigenmatrix` refuses invalid combinations before changing anything:
`PASSWORDS=false` without a provider; `OIDC_CLIENT_ID` without `OIDC_ISSUER`
(or vice versa); an `http://` issuer without `OIDC_DISCOVERY=insecure`; the
client secret placed directly in `config.env` or missing; `OIDC_SIGNUP=anyone`
with `REGISTRATION=invite`; under `AUTH=synapse`, `PASSWORDS=false` with
`REGISTRATION=invite`, `OIDC_ON_CONFLICT` values `add`/`set`/`replace`, and
`OIDC_BACKCHANNEL_LOGOUT=logout_browser_only`; a changed `OIDC_ISSUER` while
accounts are linked ([A new issuer](#a-new-issuer)); and under `AUTH=mas`, a
missing `MAS_HOST` or a hostname/port collision. MAS requires Synapse 1.136+
and MAS 1.22+.

Changing a provider setting restarts only the service that talks to the
provider (`synapse` with `AUTH=synapse`, `mas` with `AUTH=mas`).

### Passwords on or off

- **`PASSWORDS=true`** (default): passwords work alongside any provider, and
  `user add` / `user password` work normally. **Disabling someone at the
  provider does not block their password here**; lock or deactivate the account
  here too ([users.md](users.md)).
- **`PASSWORDS=false`**: requires a provider. Synapse (`password_config`) or
  MAS rejects password sign-ins, `user add` creates passwordless accounts ready
  to be [linked](#linking-an-account), `user password` refuses, and existing
  sessions stay valid. Eigenmatrix's internal account and bridges use
  application-service or MAS-client credentials and do not need passwords.
  **If the provider goes down, nobody can start a new session** until you open
  [the way back in](#the-way-back-in). With `AUTH=synapse`,
  `REGISTRATION=invite` is refused alongside `PASSWORDS=false`.

With email enabled ([email.md](email.md)), "Forgot password?" is available only
when `PASSWORDS=true`. Changing `PASSWORDS` restarts the auth service and
restarts Element Web if its sign-in page buttons change
([clients.md](clients.md#the-sign-in-page)).

### The way back in

When `PASSWORDS=false` and the provider is unreachable, open emergency password
sign-in:

    ./eigenmatrix auth emergency on
    ./eigenmatrix user password alice      # an admin of yours
    # sign in as alice with that password, and repair what is wrong
    ./eigenmatrix auth emergency off

`auth emergency on` re-enables passwords without editing `config.env`, restarts
`synapse` or `mas`, and writes `DATA_DIR/auth-emergency` with a timestamp.
While emergency access is open:

- **Every account that has a password can sign in with it**, including accounts
  disabled at the provider (`PASSWORDS=false` keeps existing password hashes,
  and `mas migrate` copies them). Deactivate departed accounts here too.
- With `AUTH=synapse` and email enabled, password reset by email works through
  the homeserver API even though the web client hides the button.
- **Sessions created during emergency access outlive it.** `auth emergency off`
  lists sessions created since `on` without ending them; run
  `./eigenmatrix user sign-out <name>` to terminate all sessions for an account.

While active, `status` and `up` highlight it, `doctor` notes it (and fails
after 24 hours), and Element Web shows the password form. `auth emergency off`
removes the marker and re-applies `PASSWORDS=false`. Any passwords set while
emergency mode was on remain stored but unused. With `PASSWORDS=true`,
`auth emergency on` refuses (and `up` cleans up any leftover marker).

### The provider

One OpenID Connect provider at a time, in either layout:

| Setting | What it is |
|---|---|
| `OIDC_ISSUER` | The provider's issuer **exactly** as published in `<issuer>/.well-known/openid-configuration`, trailing slash included. `doctor` compares them. |
| `OIDC_CLIENT_ID` | The client ID of the application registered at the provider. |
| Client secret | Stored outside `config.env` via `./eigenmatrix secrets set OIDC_CLIENT_SECRET` ([security.md](security.md#secret-settings)). `up` refuses until set; changing it restarts the auth service. |
| `OIDC_AUTH_METHOD` | `client_secret_basic` (default), `client_secret_post`, or `none` (public client). |
| `OIDC_SCOPES` | Default `openid,profile,email`; must include `openid`. |
| `OIDC_DISCOVERY` | `oidc` (default) requires HTTPS and strict metadata checks. `insecure` allows `http://` issuers on trusted private networks (token signatures are still verified; `up` warns and `auth`/`doctor` report it). For a private CA, keep `oidc` and set `EXTRA_CA_FILE` ([security.md](security.md#your-own-certificate-authority)). |
| `OIDC_NAME` | Provider label on the sign-in button. |
| `OIDC_LOCALPART_CLAIM`, `OIDC_DISPLAYNAME_CLAIM`, `OIDC_EMAIL_CLAIM` | Claims mapped to username, display name, and email (`none` skips a claim). |
| `OIDC_SIGNUP` | Whether first sign-in through the provider creates an account ([Who gets an account](#who-gets-an-account)). |
| `OIDC_ON_CONFLICT` | How unlinked name collisions are handled ([Names and the conflict policy](#names-and-the-conflict-policy)). |
| `OIDC_BACKCHANNEL_LOGOUT` | Back-channel logout policy ([Back-channel logout](#back-channel-logout)). |

Synapse identifies the provider by the fixed id `oidc`, so changing `OIDC_NAME`
never breaks links. MAS derives its provider ID from `OIDC_ISSUER`, so changing
the issuer creates a new provider with a new redirect URI and does not reuse
old links.

#### A new issuer

Because Synapse stores external links by subject only (without the issuer),
`eigenmatrix` records the issuer in `DATA_DIR/oidc.issuer`. `up`, `mas check`,
and `mas migrate` refuse a changed `OIDC_ISSUER` while accounts are linked
until you specify which case applies:

- **Same provider at a new URL** (subjects unchanged):

      ./eigenmatrix auth issuer-moved

  Keeps all links under the new issuer (prompts to type `moved`, or accepts
  `--yes`).
- **A different provider:**

      ./eigenmatrix user unlink --all

  Removes all links (prompts to type `unlink`, or accepts `--yes`) so you can
  re-link with `user link` (`--from-file` for batches) or let the provider
  create accounts.

### Who gets an account

Open self-registration with a password is not supported. Accounts come from
`./eigenmatrix user add`, an invite code, or the provider:

| | `OIDC_SIGNUP=existing` (default) | `OIDC_SIGNUP=anyone` |
|---|---|---|
| `REGISTRATION=closed` (default) | Only existing accounts sign in through the provider: [linked](#linking-an-account) accounts (and with `AUTH=mas` + `OIDC_ON_CONFLICT=add`, matching usernames). No new accounts are created, except under `AUTH=mas` if an earlier invite code is still unused. | **Anyone allowed by the provider gets a new account on first sign-in.** Restrict access at the provider. With `AUTH=synapse`, a name collision with an unlinked account creates a numbered account (`alice1`, `alice2`). |
| `REGISTRATION=invite` | An invite code from `./eigenmatrix invite create` creates an account with a password (`PASSWORDS=true`). With `AUTH=mas`, first sign-in through the provider also prompts for an invite code; with `AUTH=synapse`, the provider cannot create accounts here. | Refused: the provider would bypass invitations. |

With `AUTH=mas`, `OIDC_SIGNUP=existing` requires an invite code on first
provider sign-in, and `REGISTRATION=closed` blocks `invite create`. **Unused
codes created while `REGISTRATION=invite` was enabled remain valid** until
revoked; `up` warns, `doctor` counts them, and
`./eigenmatrix invite revoke --all-unused` revokes them.

Changing `REGISTRATION` restarts the auth service and restarts Element Web if
its "Create account" button changes ([clients.md](clients.md#the-sign-in-page)).
When migrating to MAS, existing Synapse invite codes do not carry over; create
new ones with `./eigenmatrix invite create`.

### Linking an account

An account is linked to a provider user by its **subject** (`sub` in the ID
token), not its username:

    ./eigenmatrix user link alice 3f2a9c7e...      # the subject
    ./eigenmatrix user link --from-file people.txt # one "<name> <subject>" per line
    ./eigenmatrix user show alice                  # shows the link
    ./eigenmatrix user unlink alice

Accounts created via the provider are linked automatically. `user link` refuses
subjects already linked to another user, a second link on the same account
(unlink first), leading/trailing whitespace, and protected internal, bot, or
bridged accounts (admins may be linked). `--from-file` validates every line
before applying any link (ignoring blank lines and `#` comments). `user list`
adds a `PROVIDER` column while a provider is configured. `user unlink` leaves
active sessions open; run `user sign-out` to end them.

**Your provider must never reuse a subject across two people.** Whoever holds
the subject gets the linked Matrix account. In Authentik, keep the default
hashed user-ID (or UUID) subject mode rather than username or email.

With `PASSWORDS=false`, link every existing account before its owner needs it;
an account with neither password nor link cannot sign in or complete
interactive auth. `user show` and `doctor` flag unlinked passwordless accounts.

### Names and the conflict policy

The localpart comes from `OIDC_LOCALPART_CLAIM` (default `preferred_username`).
If the provider omits that claim, sign-in fails (`./eigenmatrix logs mas` logs
that the localpart rendered empty).

When the claim matches an existing unlinked account, `OIDC_ON_CONFLICT` decides
what happens:

| Value | What happens |
|---|---|
| `fail` (default) | Refuses sign-in (with `OIDC_SIGNUP=anyone` and `AUTH=synapse`, creates a numbered account). Link the account with `user link`. |
| `add` | `AUTH=mas` only: always links the provider account to the existing account. |
| `set` | `AUTH=mas` only: links only if the existing account has no link to this provider yet. |
| `replace` | `AUTH=mas` only: links, replacing any existing link to this provider. |

With `AUTH=synapse`, only `fail` is allowed because Synapse's built-in name
matching (`allow_existing_users`) could match bots, bridged users, or
eigenmatrix's internal account.

With `AUTH=mas`, MAS matches only against its own accounts (people and
eigenmatrix's internal account, not appservice bots or bridged users).
**Anything other than `fail` trusts the provider's usernames completely: a
provider user whose claim matches an admin or `EIGENMATRIX_ADMIN_USER` becomes
that account on first sign-in.** Use `add`/`set`/`replace` only when usernames
are strictly controlled by you and cannot be edited by users, and ensure nobody
at the provider can claim `EIGENMATRIX_ADMIN_USER` (`eigenmatrix-admin` by
default). Set it only after migration (`up` refuses it while `AUTH=synapse`).

### Back-channel logout

`OIDC_BACKCHANNEL_LOGOUT` controls whether the server accepts OpenID Connect
back-channel logout notifications from the provider (`do_nothing` by default):

- With `AUTH=synapse`: `logout_all` accepts notifications at
  `https://MATRIX_HOMESERVER_HOST/_synapse/client/oidc/backchannel_logout` and
  signs out devices associated with that provider session (`sid`).
  `logout_browser_only` is refused.
- With `AUTH=mas`: `logout_browser_only` ends only MAS browser sessions
  (leaving Matrix apps signed in); `logout_all` also signs out apps from that
  sign-in.

Whenever `OIDC_BACKCHANNEL_LOGOUT` is not `do_nothing`, `./eigenmatrix auth`
prints the back-channel logout URI to register at the provider (for `AUTH=mas`:
`https://MAS_HOST/upstream/backchannel-logout/<provider ID>`). The provider
must be able to reach that URL.

## Setting up the provider

Register an OAuth 2.0 / OpenID Connect client at your provider:

- **Client type:** Confidential (with a client secret), or Public with
  `OIDC_AUTH_METHOD=none`.
- **Redirect URI:** `https://MATRIX_HOMESERVER_HOST/_synapse/client/oidc/callback`
  for `AUTH=synapse`, or `https://MAS_HOST/upstream/callback/<provider ID>` for
  `AUTH=mas` (set `OIDC_ISSUER` first; `./eigenmatrix auth`, `status`, and
  `doctor` print the exact redirect and back-channel logout URIs).
- **Scopes:** `openid`, `profile`, `email`, plus the username claim
  (`preferred_username` by default).
- **Signing:** Asymmetric signing key (such as RS256), not the client secret.
- **Access policy:** With `OIDC_SIGNUP=anyone`, restrict which users or groups
  may use the application.

Set `OIDC_ISSUER` and `OIDC_CLIENT_ID` in `config.env`, run
`./eigenmatrix secrets set OIDC_CLIENT_SECRET`, then `./eigenmatrix up`.
`./eigenmatrix doctor` checks provider discovery (from the `synapse` container
with `EXTRA_CA_FILE` under `AUTH=synapse`, and from the host under `AUTH=mas`).

### Authentik

1. Under **Applications -> Providers**, create an **OAuth2/OpenID Provider**:
   - **Client type:** Confidential.
   - **Redirect URIs:** strict match for the URI shown by `./eigenmatrix auth`.
   - **Signing key:** an RSA certificate (such as Authentik's self-signed
     certificate).
   - **Scopes:** `openid`, `profile`, `email` (Authentik's default mappings
     provide `preferred_username`, `name`, and `email`).
   - **Subject mode:** keep the default (changing it later breaks links).
   - **Back-channel logout URI:** if enabled, paste the URI from
     `./eigenmatrix auth`.
2. Under **Applications**, create an application linked to that provider (for
   example slug `matrix`) and bind the allowed users or groups.
3. Add to `config.env`:

       OIDC_ISSUER=https://idp.example.com/application/o/matrix/
       OIDC_CLIENT_ID=<the provider's client ID>
       OIDC_NAME=Authentik

   Then run `./eigenmatrix secrets set OIDC_CLIENT_SECRET` and
   `./eigenmatrix up`.

## A server with AUTH=synapse and a provider

1. Create the provider application with redirect URI
   `https://MATRIX_HOMESERVER_HOST/_synapse/client/oidc/callback`.
2. Set `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_NAME` (and `OIDC_SIGNUP=anyone`
   if desired) in `config.env`, run `./eigenmatrix secrets set OIDC_CLIENT_SECRET`,
   and run `./eigenmatrix up` (restarts `synapse` only).
3. Link existing accounts with `./eigenmatrix user link <name> <subject>` (or
   `--from-file`).
4. Verify with `./eigenmatrix auth` and `./eigenmatrix doctor`.
5. Once everyone signs in through the provider (and nobody needs Element X with
   a password), optionally set `PASSWORDS=false` and run `./eigenmatrix up`.

When `ENABLE_ELEMENT=true`, `https://ELEMENT_HOST/` is added to
`sso.client_whitelist` so Element Web skips Synapse's "Continue to ..."
confirmation page. The seven additional optional web clients in
[clients.md](clients.md) are not auto-whitelisted and show Synapse's
confirmation page before redirecting back.

## A new server with AUTH=mas

1. Create the DNS record ([setup.md](setup.md#step-1-dns)) and reverse proxy
   entry ([reverse-proxy.md](reverse-proxy.md#what-to-route)) for `MAS_HOST`.
2. Add to `config.env`:

       AUTH=mas
       MAS_HOST=auth.example.com

   Add `OIDC_*` settings and run `./eigenmatrix secrets set OIDC_CLIENT_SECRET`
   if using a provider.
3. Run `./eigenmatrix up`. It creates MAS secrets and the `synapse_mas`
   database, starts `mas`, routes classic login endpoints on `edge` to `mas`,
   and prints remaining external steps (DNS, proxy, redirect URI).
4. Create the first admin with `./eigenmatrix user add alice --admin`. With
   `PASSWORDS=false`, link it via `./eigenmatrix user link alice <subject>` (or
   with `OIDC_SIGNUP=anyone`, sign in once and run
   `./eigenmatrix user admin alice on`).
5. Run `./eigenmatrix doctor` to verify `mas`, its public metadata at
   `https://MAS_HOST/`, Synapse auth discovery, classic login routing, and
   provider discovery.

An existing `AUTH=synapse` server with no user accounts other than
eigenmatrix's internal account can switch directly by setting `AUTH=mas` and
running `up`. A server with user accounts must use `mas migrate` below; `up`
refuses `AUTH=mas` until migrated.

## Moving an existing server

`./eigenmatrix mas migrate` migrates an `AUTH=synapse` server to MAS using
`syn2mas` and writes `AUTH=mas` into `config.env`.

**What carries over:** all user accounts (excluding appservices) with their
passwords, admin/lock status, email addresses, linked OIDC subjects
(`synapse_idp_id: oidc`), devices, and active access tokens. People stay signed
in and their passwords continue to work. Eigenmatrix's internal admin token
keeps its admin rights, and its Synapse appservice registration is removed
(restored if you run `mas revert`).

**What does not carry over:** Synapse registration invite codes (make new ones
with `./eigenmatrix invite create`). Appservice accounts for bridges and
webhooks remain owned by Synapse.

### Before the move

1. Add `MAS_HOST` (and any `OIDC_*` settings) to `config.env`, leaving `AUTH`
   unset or `synapse` (and not set in `integrations.env` or the environment).
   Configure DNS and the reverse proxy for `MAS_HOST`.
2. If using a provider, add the MAS redirect URI printed by
   `./eigenmatrix mas check` alongside the Synapse redirect URI until you no
   longer need `mas revert`.
3. Run `./eigenmatrix mas check` (read-only). It verifies versions (Synapse
   1.136+, MAS 1.22+), secrets, account/session/invite counts, admin token,
   bridge and webhook compatibility, and runs `syn2mas` validation against a
   temporary database (`<DB_NAME>_syn2mas_check`, dropped afterward). On an
   external database without `DB_ADMIN_USER`, the check uses the empty MAS
   database directly ([database.md](database.md#without-an-administrator)).
4. Optionally run `./eigenmatrix mas migrate --dry-run` to test a full copy into
   the temporary database and measure duration without modifying the live
   server.

### The move

    ./eigenmatrix mas migrate

Steps performed in order:

1. Runs all `mas check` validations, then runs `up` under `AUTH=synapse` so any
   pending settings are applied or refused first.
2. Takes a coordinated backup ([backups.md](backups.md#live-or-coordinated));
   `--no-backup` skips it (removing the only fallback after MAS is used).
3. Creates MAS secrets, config, and database, and verifies eigenmatrix's admin
   token.
4. Stops Synapse (brief downtime begins).
5. Runs `syn2mas` to copy accounts, devices, and tokens into MAS.
6. Verifies account counts and writes `DATA_DIR/mas/migration.fingerprint`.
7. Sets `AUTH=mas` in `config.env` and runs `up` to start Synapse and MAS with
   `edge` routing classic login endpoints to MAS.
8. Verifies Synapse, MAS, auth discovery, classic login routing, admin token,
   and migrated accounts/sessions, and prints the downtime duration.

If the copy fails, Synapse restarts as before with nothing changed. If the move
is interrupted between steps 5 and 7, `./eigenmatrix mas` reports the state:
rerun `mas migrate` to finish, run `mas revert` to discard the copy, or run
`up` to resume Synapse and set the stale copy aside.

### Going back

    ./eigenmatrix mas          # check state and whether revert is still possible
    ./eigenmatrix mas revert

`mas revert` returns to `AUTH=synapse` **only while MAS has not been used
since the move** (no new sign-in, sign-out, password change, new account,
invite code, email change, or provider link). It refuses any `AUTH=mas`-only
settings (such as `OIDC_ON_CONFLICT=add`), stops Synapse and MAS, compares the
MAS database against `migration.fingerprint`, and refuses if anything changed.
Ongoing use of pre-existing sessions and internal account token refreshes do
not block revert. If unchanged, it sets `AUTH=synapse`, drops the MAS database,
restores eigenmatrix's Synapse appservice registration, and restarts Synapse.

**Once MAS has been used, `mas revert` refuses.** Going back then requires
restoring the pre-migration backup named in the refusal:

    ./eigenmatrix down
    # set AUTH=synapse in config.env (and OIDC_ON_CONFLICT=fail, or remove it)
    ./eigenmatrix restore <that archive> --force

Everything created after the backup (messages, rooms, media, accounts) is lost.
On an external database, empty the MAS database before attempting a later
`mas migrate`. Servers installed fresh with `AUTH=mas` cannot revert.

## Accounts

All account commands share the same CLI syntax in both modes
([users.md](users.md)). With `AUTH=mas`, they act on MAS via its admin API and
on Synapse for Synapse-only fields (last seen, user types, suspension).

| Command | With `AUTH=synapse` | With `AUTH=mas` |
|---|---|---|
| `user list` | from Synapse | admin, locked, and deactivated states from MAS; includes MAS-only accounts not yet seen by Synapse |
| `user add` | prompts for password (or `--generate`); passwordless if `PASSWORDS=false` | same, created in MAS (which provisions it in Synapse). Users change passwords at `https://MAS_HOST/account/` |
| `user password` | signs out all devices unless `--keep-sessions`; refused if `PASSWORDS=false` (unless emergency access is on) | same, plus ends MAS browser sessions; refused for deactivated accounts (reactivate first) |
| `user show`, `link`, `unlink` | shows/manages Synapse external IDs | shows/manages MAS upstream links |
| `user lock` | stops sign-in and active devices immediately | stops sign-in immediately; active devices stop within two minutes (Synapse token cache TTL) |
| `user unlock` | existing signed-in devices resume | user can sign in again (most clients drop invalidated sessions and prompt to sign in) |
| `user suspend`, `unsuspend` | managed in Synapse | same (suspension stays in Synapse) |
| `user deactivate` | permanent | reversible via `user reactivate`; signs out everywhere, leaves rooms, clears emails, keeps localpart reserved; supports `--erase` |
| `user reactivate` | refused (deactivation is permanent) | reopens the account with its prior password, clears erased flag (re-invite to rooms) |
| `user admin on` | immediate server admin | sets admin flag in both MAS and Synapse (see below) |
| `user admin off` | immediate | clears both flags and revokes admin-scoped and compatibility sessions |
| `invite create`, `list`, `revoke` | Synapse registration tokens | MAS registration tokens (`https://MAS_HOST/register` or first OIDC sign-in) |

**Admin rights under `AUTH=mas`:** the admin flag lets an account request admin
scope on sign-in. Only tokens issued with admin scope (such as admin tools
authenticating through MAS) hold admin rights; sessions created before the flag
was granted and classic password sessions do not. Tokens migrated from Synapse
retain their prior admin rights.

**Eigenmatrix's internal account** is a MAS account with no known password and
no MAS admin flag. Eigenmatrix calls the MAS admin API using a dedicated client
(`mas_admin_client_secret`, exchanged per run for a 5-minute in-memory token)
and calls Synapse's admin API using a dedicated admin-scoped session token
(`eigenmatrix_admin_token`, re-minted automatically if invalidated). Guard
`mas_admin_client_secret` like a database superuser password
([security.md](security.md#secrets)); it can issue sessions for any account.

## Bridges, webhooks and calls

- **Mautrix bridges and Hookshot (`webhooks`):** compatible with `AUTH=mas`.
  Appservice accounts and registration tokens stay in Synapse. Bridges must
  register users with `inhibit_login` (standard in modern mautrix-go and
  mautrix-python; verified by `mas check`). Managed bridge encryption
  ([bridges/README.md](bridges/README.md#encryption)) writes `msc4190: true`
  and `io.element.msc4190: true`, and `mas check`/`mas migrate` refuse any
  bridge with encryption enabled without `msc4190: true`. `BRIDGE_IMESSAGE`
  does not support MSC4190, so managed encryption is refused for it.
- **Calls (`ENABLE_CALLS=true`):** compatible with `AUTH=mas`; `lk-jwt`
  validates OpenID tokens with Synapse as usual.
- **Ecosystem bots and non-mautrix bridges:**
  - **Refused under `AUTH=mas`:** `BRIDGE_EMAIL=true` (Postmoogle),
    `ENABLE_DRAUPNIR=true` (Draupnir), and `ENABLE_AI_BOT=true` (Baibot) are
    refused because they rely on Synapse password login or Synapse Admin API
    login.
  - **Manual token required under `AUTH=mas`:** `ENABLE_FETCHERY_BOT=true` and
    `ENABLE_MUSIC_BOT=true` work with `AUTH=mas`, but eigenmatrix cannot
    auto-provision their bot tokens. Provision an access token for each bot
    account and store it with
    `./eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN` or
    `./eigenmatrix secrets set MUSIC_BOT_ACCESS_TOKEN` before running `up`.
  - **Compatible without extra steps:** `ENABLE_MAUBOT`, `ENABLE_SYGNAL`,
    `ENABLE_NTFY`, `BRIDGE_IRC`, and `BRIDGE_STEAM` (see
    [ecosystem.md](ecosystem.md) and [bridges/README.md](bridges/README.md)).

## When the sign-in service is down

- Active clients continue working for up to two minutes while Synapse's token
  introspection cache is warm.
- Once cached entries expire, clients receive HTTP `503` ("Unable to introspect
  the access token") and retry automatically without being signed out.
- New sign-ins, sign-outs, and token refreshes fail (OAuth 2.0 access tokens
  expire every 5 minutes, so newer clients are affected first).
- Synapse's own health check stays healthy; `status` reports `mas` separately
  and `doctor` checks `mas`'s internal `/health` listener from inside the stack
  (no reverse proxy route needed).
- If only the external OIDC provider is down, active sessions continue working;
  use [the way back in](#the-way-back-in) if `PASSWORDS=false`.

## Sign-in limits and people on your own network

MAS rate-limits password sign-ins per client IP (default burst of 3, then 1
every 20 seconds) and per account. It reads the client IP from
`X-Forwarded-For` set by `edge`
([reverse-proxy.md](reverse-proxy.md#the-clients-address)). Because MAS trusts
private RFC 1918 / loopback ranges by default, requests arriving from a private
LAN address—or when `edge` does not trust your reverse proxy—collapse to
`edge`'s own IP and share one rate-limit bucket. Internet clients each keep
their own IP as long as `edge` trusts your reverse proxy.

## Backups

`./eigenmatrix backup` dumps the MAS database alongside Synapse's, plus
`DATA_DIR/mas/`, `DATA_DIR/auth.state`, and MAS secrets
([backups.md](backups.md#what-is-saved)). Live backups dump each database
independently; use a coordinated backup
([backups.md](backups.md#live-or-coordinated)) when you want Synapse and MAS
stopped together so their snapshots match exactly. Archives from an `AUTH=mas`
server restore only with `AUTH=mas`, and `AUTH=synapse` archives restore only
with `AUTH=synapse`.

**`mas_encryption_secret` must never change.** MAS encrypts database fields
with it; replacing it breaks MAS web sessions and invalidates encrypted client
records. Always restore the secrets folder together with the database.
