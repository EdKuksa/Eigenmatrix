# Web clients

Eigenmatrix manages eight Matrix web clients side by side, each on its own
subdomain and isolated behind `edge`. You can run one client, several clients
at once, or none at all (for servers used only from desktop and mobile apps).

All eight web clients share subdomain and port management, automatic homeserver
configuration, `custom/<client>.json` merging, and the `eigenmatrix client`
lifecycle commands. Built-in branding, sign-in controls, and custom asset
hosting (`ELEMENT_*` settings and `custom/element-assets/`) apply to
[Element Web](#element-web) only.

## Available web clients

| Name | Label | Delivery | Default port | Settings | Default image / source |
|---|---|---|---|---|---|
| `element` | Element Web | container | `8080` | `ENABLE_ELEMENT`, `ELEMENT_HOST`, `ELEMENT_PORT`, `ELEMENT_VERSION`, `ELEMENT_IMAGE` | `vectorim/element-web` |
| `hydrogen` | Hydrogen | container | `8091` | `ENABLE_HYDROGEN`, `HYDROGEN_HOST`, `HYDROGEN_PORT`, `HYDROGEN_VERSION`, `HYDROGEN_IMAGE` | `ghcr.io/element-hq/hydrogen-web` |
| `cinny` | Cinny | container | `8092` | `ENABLE_CINNY`, `CINNY_HOST`, `CINNY_PORT`, `CINNY_VERSION`, `CINNY_IMAGE` | `ghcr.io/cinnyapp/cinny` |
| `sable` | Sable | container | `8093` | `ENABLE_SABLE`, `SABLE_HOST`, `SABLE_PORT`, `SABLE_VERSION`, `SABLE_IMAGE` | `ghcr.io/sableclient/sable` |
| `schildichat` | SchildiChat Web | container | `8094` | `ENABLE_SCHILDICHAT`, `SCHILDICHAT_HOST`, `SCHILDICHAT_PORT`, `SCHILDICHAT_VERSION`, `SCHILDICHAT_IMAGE` | `ghcr.io/schildichat/schildichat-web` |
| `fluffychat` | FluffyChat Web | container | `8095` | `ENABLE_FLUFFYCHAT`, `FLUFFYCHAT_HOST`, `FLUFFYCHAT_PORT`, `FLUFFYCHAT_VERSION`, `FLUFFYCHAT_IMAGE` | `ghcr.io/etkecc/fluffychat-web` |
| `commet` | Commet Web | static bundle + nginx | `8096` | `ENABLE_COMMET`, `COMMET_HOST`, `COMMET_PORT`, `COMMET_VERSION`, `COMMET_IMAGE` | Pinned release tarball (`release.json`) served by hardened `nginx` |
| `wizardchat` | WizardChat | container | `8097` | `ENABLE_WIZARDCHAT`, `WIZARDCHAT_HOST`, `WIZARDCHAT_PORT`, `WIZARDCHAT_VERSION`, `WIZARDCHAT_IMAGE` | `registry.gitlab.com/wizardchat/wizardchat` |

Every client container runs unprivileged with a read-only root file system,
all Linux capabilities dropped (`cap_drop: ALL`), and `no-new-privileges:true`:
Element Web runs as its image's unprivileged `nginx` user, while the other
seven web clients run as `RUN_UID:RUN_GID`
([security.md](security.md#what-each-container-may-do)).
`eigenmatrix` generates each enabled client's configuration automatically so it
defaults to your homeserver (`MATRIX_SERVER_NAME` / `MATRIX_HOMESERVER_HOST`).

## Selecting clients during setup

- **Interactive TUI (`./eigenmatrix`):** Step 5 (**Web Clients Studio**) lets
  you toggle any combination of the 8 web clients with `Space`, edit any
  client's subdomain and port with `Enter`, and inspect live reverse-proxy
  targets with collision checks before writing `config.env`
  ([tui.md](tui.md#guided-setup-wizard-9-steps)).
- **Direct configuration (`config.env`):** Enable any combination of clients in
  `config.env`, assign each a unique subdomain, and run `./eigenmatrix up`:

```env
ENABLE_ELEMENT=true
ELEMENT_HOST=element.example.com

ENABLE_CINNY=true
CINNY_HOST=cinny.example.com

ENABLE_HYDROGEN=true
HYDROGEN_HOST=hydrogen.example.com

ENABLE_COMMET=true
COMMET_HOST=commet.example.com
```

Only `ENABLE_ELEMENT` defaults to `true`; every other web client defaults to
`false`. To run a headless server with no web client at all, set
`ENABLE_ELEMENT=false`.

## Managing clients after install

Add, remove, reconfigure, update, or roll back any web client at any time
without touching Synapse, PostgreSQL, MAS, or bridges. In the TUI, open tab
`2 Config` and switch to the **Clients** sub-view with `Left` / `Right`; from
the CLI, use `eigenmatrix client`:

```bash
./eigenmatrix client list [--json]
./eigenmatrix client enable cinny --host cinny.example.com [--port 8092]
./eigenmatrix client install cinny --host cinny.example.com [--port 8092]
./eigenmatrix client configure cinny [--host chat.example.com] [--port 8092]
./eigenmatrix client disable cinny
./eigenmatrix client uninstall cinny [--purge] [--yes]
./eigenmatrix client update [cinny]
./eigenmatrix client rollback [cinny]
```

| Subcommand | What it does |
|---|---|
| `client list [--json]` | Shows all 8 clients with enabled, installed, running, healthy, host, port, proxy target, and version state (`schema: 1` JSON with `--json`). |
| `client enable <name>` | Validates host/port uniqueness, writes `ENABLE_<NAME>=true` and `<NAME>_HOST` (defaulting to `<name>.<MATRIX_SERVER_NAME>`) in `config.env`, and prints the reverse-proxy target without starting the container yet. |
| `client install <name>` | Validates and enables the client in `config.env`, runs `eigenmatrix up` to pull/start it (downloading and verifying the tarball for Commet), and prints the DNS and reverse-proxy target. |
| `client configure <name>` | With no flags, prints the client's current settings, proxy target, data folder, and `custom/<name>.json` path. With `--host` and/or `--port`, validates uniqueness, updates `config.env`, and applies the change if the stack is running. |
| `client disable <name>` | Sets `ENABLE_<NAME>=false` and stops/removes the container via `up`, keeping the host setting and `DATA_DIR/clients/<name>/` files on disk for easy re-enabling. |
| `client uninstall <name>` | Stops and removes the container. With `--purge` (prompts on a terminal, requires `--yes` non-interactively), also removes `DATA_DIR/clients/<name>/` (or `DATA_DIR/element/`) and unsets the client's host/port entries in `config.env`. |
| `client update [<name>]` | Updates one enabled client (or all enabled clients when `<name>` is omitted) to the target version in `components.lock` (or `release.json` for Commet), without touching Synapse or other services. |
| `client rollback [<name>]` | Rolls one enabled client (or all enabled clients) back to its previous recorded version in `versions.lock.previous` (or previous verified static bundle for Commet). |

## Distinct subdomains and collision protection

Every enabled web client must have its own distinct subdomain and port. Before
writing `config.env` or starting containers, `eigenmatrix` refuses any host
name that collides with:

- `MATRIX_HOMESERVER_HOST`,
- `MAS_HOST` (when `AUTH=mas`),
- `CALLS_HOST`, `COTURN_HOST`, `WEBHOOKS_HOST`, `SYGNAL_HOST`, `NTFY_HOST`,
  `MAUBOT_HOST`, or
- any other enabled web client's `*_HOST`.

Each client's port (`ELEMENT_PORT`, `HYDROGEN_PORT`, `CINNY_PORT`, `SABLE_PORT`,
`SCHILDICHAT_PORT`, `FLUFFYCHAT_PORT`, `COMMET_PORT`, `WIZARDCHAT_PORT`) is
always checked for collisions against every other enabled `edge` role. When
`PROXY_NETWORK` is unset, `client` commands and `eigenmatrix up` also check
against direct host-published ports (`CALLS_TCP_PORT`, `COTURN_PORT`,
`BRIDGE_EMAIL_SMTP_PORT`), and `eigenmatrix up` checks against
`FETCHERY_BOT_WEBHOOK_PORT` (when `FETCHERY_NETWORK` is also unset) as well as
`edge`'s internal `:18008` port when enabled.

## DNS and reverse proxy targets

For each enabled client, add a DNS `A` or `CNAME` record pointing its subdomain
at your reverse proxy (ordinary HTTPS; safe to proxy behind a CDN like
`element`, see [setup.md](setup.md#step-1-dns)).

`eigenmatrix` routes every enabled client through `edge` on its dedicated port:

| Reverse proxy layout | Upstream target (`eigenmatrix client configure <name>` prints the exact value) |
|---|---|
| Localhost proxy (`BIND_ADDRESS=127.0.0.1`, default) | `http://127.0.0.1:<PORT>` (for example `http://127.0.0.1:8092` for Cinny) |
| Shared Docker network (`PROXY_NETWORK`) | `http://<COMPOSE_PROJECT>-<name>:<PORT>` (for example `http://matrix-cinny:8092`) |
| Internal HTTPS (`PROXY_TLS=true`) | `https://<this host>:<PORT>` or `https://<COMPOSE_PROJECT>-<name>:<PORT>` |

With `PROXY_TLS=true`, `edge` automatically terminates internal HTTPS for every
enabled client port using the stack's managed internal TLS certificate and CA,
requiring no extra certificate work per client. For external HTTPS reverse
proxy entries (nginx, Caddy, Nginx Proxy Manager), follow the web client recipe
in [reverse-proxy.md](reverse-proxy.md) using the client's subdomain and port
above.

## Customizing client configuration

To merge additional upstream JSON options into a client's generated
`config.json`, place a JSON object file at `custom/<name>.json` next to
`config.env` (for example `custom/cinny.json`, `custom/hydrogen.json`,
`custom/element.json`) and run `./eigenmatrix up`. Changing a client's
configuration restarts only that client container. See
[customizing.md](customizing.md#the-web-client-customelementjson) for Element
Web and [customizing.md](customizing.md#other-web-clients-customclientjson) for
the other seven web clients.

## Commet Web static bundle verification

Commet Web (`ENABLE_COMMET=true`) does not ship an upstream container image.
Instead, `eigenmatrix` downloads the release archive pinned in `release.json`
(`artifacts.commet_web`) and serves it from a hardened read-only `nginx`
container:

- **Pinned SHA-256 verification:** `eigenmatrix` downloads only over HTTPS
  (`--proto =https --proto-redir =https`, max 5 redirects, max 128 MiB) and
  verifies the archive's SHA-256 digest against `release.json` before
  extracting anything. Any mismatch fails closed and deletes the temporary
  download.
- **Archive safety checks:** Before extraction, `eigenmatrix` inspects the
  tarball listing and refuses archives with more than 5,000 entries, more than
  256 MiB total size, absolute paths, `..` traversal, control characters,
  symlinks, hard links, device nodes, or setuid/setgid bits.
- **Atomic switching and rollback:** Extracted bundles are stored by version
  under `DATA_DIR/clients/commet/<version>/`, with atomic `current` and
  `previous` symlinks (retaining at most one previous version). Running
  `./eigenmatrix client rollback commet` swaps `current` and `previous`
  atomically and restarts only the `commet` nginx container.

## Updating and rolling back clients

Web clients are stateless containers (or verified static files for Commet), so
updating or rolling back one client never restarts Synapse, PostgreSQL, MAS, or
bridges, and never touches database schemas:

```bash
# Update a single client
./eigenmatrix client update cinny

# Update all enabled clients
./eigenmatrix client update

# Roll back a single client to its previous recorded version
./eigenmatrix client rollback cinny
```

Pinned clients (`<NAME>_VERSION` or `<NAME>_IMAGE` set in `config.env`) are
left untouched by both `client update` and `eigenmatrix update`
([updating.md](updating.md#pinning)). Full stack updates (`eigenmatrix update`)
also include all unpinned enabled web clients.

## Element Web

With `ENABLE_ELEMENT=true` (the default), the stack serves Element Web at
`https://ELEMENT_HOST` and writes its `config.json` from `config.env`.

**These settings apply to Element Web only** (except `ELEMENT_BRAND`, which
also sets the application name in Synapse emails when explicitly changed from
its default). The other seven web clients, Element X, Element Desktop, and
mobile apps have their own settings and do not read Element Web's
`config.json`. **A hidden button is not a server rule either:** what the server
allows (who may create an account, which servers it talks to) is controlled by
`REGISTRATION`, `AUTH`, and `ENABLE_FEDERATION` across every client.

Changing an `ELEMENT_*` setting and running `./eigenmatrix up` restarts only
`element`; the homeserver keeps running, and browsers pick up the new settings
on reload.

### Element Web settings

| Setting | Default | What it does |
|---|---|---|
| `ELEMENT_BRAND` | `Element` | The app's name, shown throughout Element Web (`brand`). |
| `ELEMENT_THEME` | `dark` | `light` or `dark` (`default_theme`). **The browser's light or dark preference wins**: Element follows the browser's mode whenever it states one, and uses this theme only when it states none. A theme a user picks in Element's settings stays theirs. |
| `ELEMENT_SERVER_CHOICE` | `false` | `true` lets people sign in to another homeserver from this web client (`disable_custom_urls: false`). With `false` the sign-in page offers this server only. |
| `ELEMENT_PERMALINK_PREFIX` | empty | Share links ("Copy link", "Share room") point at this address, such as `https://element.example.com`, instead of `https://matrix.to` (`permalink_prefix`). Only people who can reach that address can open such a link. |
| `ELEMENT_ROOM_DIRECTORY_SERVERS` | empty | Servers whose public rooms the room directory offers, separated by commas, such as `example.com,matrix.org` (`room_directory.servers`). Empty: this server only. Element always lists this server first. |
| `ELEMENT_INTEGRATIONS` | `off` | The integration manager, where bots, bridges and widgets are added from Element Web. `off`: none. `element`: Element's hosted one, `scalar.vector.im`. |
| `ELEMENT_JITSI_DOMAIN` | empty | A Jitsi server for group calls, such as `meet.example.com`, used when `ENABLE_CALLS=false` (`jitsi.preferred_domain`). Refused with `ENABLE_CALLS=true`, which never uses it. See [Calls](#calls). |
| `ELEMENT_LOGO` | empty | The logo on the sign-in page: the name of a picture (`svg`, `png`, `jpg`, `jpeg`, `webp`, `gif`, `ico`, or `avif`) in `custom/element-assets/`, such as `logo.svg` (`branding.auth_header_logo_url`). Empty: Element's default. See [Your own logo and background](#your-own-logo-and-background). |
| `ELEMENT_BACKGROUND` | empty | The picture behind the sign-in page, the same way (`branding.welcome_background_url`). Empty: Element's default. |

Every setting is listed with its value kind in
[reference.md](reference.md#the-web-client-element-web).

### Services of Element's vendor

Element Web falls back to services its vendor hosts when its config does not
name others. Eigenmatrix switches off the ones a user would reach without
choosing to:

| What | Element's default | Here |
|---|---|---|
| Integration manager | `scalar.vector.im`, which the app signs in to when someone opens it | off, unless `ELEMENT_INTEGRATIONS=element` |
| Conference server for group calls | `meet.element.io` (Jitsi), when Element Call is not used | not offered: see [Calls](#calls) |
| Homeservers in the room directory | `matrix.org` in the image's sample config | this server, or `ELEMENT_ROOM_DIRECTORY_SERVERS` |

Element does not use an analytics service, bug report server, map tile server,
or identity server unless its config names one, and Eigenmatrix names none of
them; parts of the app that need the last two are hidden (see
[What the app offers](#what-the-app-offers)).

Left as Element ships them (only links a user chooses to follow): help pages,
desktop/mobile download links on `element.io` and app stores, and `matrix.to`
for share links (`ELEMENT_PERMALINK_PREFIX` changes those). When a one-to-one
call cannot connect and no TURN relay is configured, Element would normally ask
whether to try `matrix.org`'s public relay; the client lookup file Eigenmatrix
writes (`ENABLE_WELLKNOWN=true`) switches that off
(`io.element.voip.disable_fallback_ice`) for Element Web and Element Desktop,
so such a call fails unless a TURN relay ([turn.md](turn.md)) is configured.

### Calls

- **`ENABLE_CALLS=true`:** every call goes through Element Call and this
  server's LiveKit media server ([calls.md](calls.md)). Element starts no Jitsi
  call then, so `ELEMENT_JITSI_DOMAIN` is refused with it.
- **`ENABLE_CALLS=false` and `ELEMENT_JITSI_DOMAIN` set:** a group call is a
  Jitsi conference on that server. One-to-one calls are classic calls through
  the TURN relay ([turn.md](turn.md)).
- **`ENABLE_CALLS=false`, no `ELEMENT_JITSI_DOMAIN`, and
  `ELEMENT_INTEGRATIONS=off` (the default):** Element has no setting for "no
  conference server" (an empty one means `meet.element.io`), so Eigenmatrix
  switches widgets off (`UIFeature.widgets`). That hides:
  - the call buttons in rooms with more than two people (one-to-one calls stay);
  - widgets at the top of a room, `/addwidget`, and the stickers button.

  The room's **Extensions** panel still lists widgets added from another client
  (including a Jitsi conference) and opens them from their own addresses; its
  **Add extensions** button notes that no integration manager is configured.

Three settings bring group calls or widgets back:

- `ENABLE_CALLS=true`: group calls through Element Call on this server (widgets
  come back too).
- `ELEMENT_JITSI_DOMAIN`: group calls on that Jitsi server, and widgets.
  `ELEMENT_JITSI_DOMAIN=meet.element.io` is allowed if you want Element's own
  Jitsi server.
- `ELEMENT_INTEGRATIONS=element`: widgets for the integration manager's sake;
  a group call then uses `meet.element.io`.

### The sign-in page

Element Web's sign-in page shows only the buttons this server can stand behind:

| Button | Shown when |
|---|---|
| Create account | `AUTH=synapse`: `REGISTRATION=invite`. `AUTH=mas`: `REGISTRATION=invite` with `PASSWORDS=true`, the only case where MAS has a sign-up page. With a sign-in provider (`OIDC_ISSUER`, `OIDC_SIGNUP=anyone`), accounts are created on first sign-in from **Sign in** ([authentication.md](authentication.md#who-gets-an-account)), so no button is needed. |
| Forgot password | When a reset can be sent by email: `SMTP_HOST` set and `PASSWORDS=true` ([email.md](email.md#who-sends-what)). Without email an admin sets a new password ([users.md](users.md)). |
| Guest access | Never: the homeserver has no guest accounts. |
| Sign in with email or phone number | Never (`disable_3pid_login`): people sign in with their account name. With `AUTH=mas`, they sign in on MAS's own page. |
| Password form | When passwords sign in (`PASSWORDS=true`, or while [the way back in](authentication.md#the-way-back-in) is open). With `AUTH=synapse` and an OIDC provider, a button for `OIDC_NAME` appears alongside or alone (`PASSWORDS=false`); the homeserver advertises this, not `config.json`. |

These follow the settings they depend on; changing `AUTH`, `REGISTRATION`,
`PASSWORDS`, or `SMTP_HOST` in a way that alters the sign-in page restarts
`element` too.

### What the app offers

Parts of Element Web that cannot work on this server are hidden:

| Part | Hidden | Why |
|---|---|---|
| Email addresses and phone numbers in account settings (`UIFeature.thirdPartyId`) | unless `AUTH=synapse` with `SMTP_HOST` set | Without email the homeserver cannot confirm an address; with it, people add their reset address here ([email.md](email.md#a-reset-needs-an-address-on-the-account)). Phone numbers are never confirmed (no SMS). With `AUTH=mas`, Element links to MAS's account page instead. |
| Discovery settings and inviting by email (`UIFeature.identityServer`) | always | Requires an identity server; none is set up and public ones are third-party services. |
| Sharing a location (`UIFeature.locationSharing`) | with `ENABLE_WELLKNOWN=true` | Needs a map tile server, which neither `config.json` nor the generated client lookup file names. With `ENABLE_WELLKNOWN=false`, your own lookup file may name one, so the button stays. Received locations are still displayed. |

### Your own logo and background

Place image, CSS, or HTML files in `custom/element-assets/` next to
`config.env` ([customizing.md](customizing.md)) and reference the logo and
background in `config.env`:

```env
ELEMENT_LOGO=logo.svg
ELEMENT_BACKGROUND=background.jpg
```

with matching files at `custom/element-assets/logo.svg` and
`custom/element-assets/background.jpg`.

`edge` serves every file in `custom/element-assets/` at
`https://ELEMENT_HOST/custom/<name>`. Element's `config.json` references
`ELEMENT_LOGO` and `ELEMENT_BACKGROUND` with a file-content digest
(`custom/logo.svg?v=1a2b3c4d`) so browsers reload updated images automatically.

- **Allowed files:** regular files with extensions `svg`, `png`, `jpg`, `jpeg`,
  `webp`, `gif`, `ico`, `avif`, `css`, or `html`, at most 5 MB each and 20 MB
  total, with names using only letters, digits, `.`, `_`, and `-`. No
  subdirectories, symlinks, hard links, or files containing any server secret.
  `ELEMENT_LOGO` and `ELEMENT_BACKGROUND` must name a picture (not `css` or
  `html`). Any violation stops `up` before anything is written.
- **What restarts:** adding, changing, or removing another file is served
  without a restart. Changing `ELEMENT_LOGO` or `ELEMENT_BACKGROUND`, or
  replacing either picture file, updates `config.json` and restarts only
  `element`.
- **Same-origin sandboxing:** files under `/custom/` are served from Element's
  own origin. Opening a file directly (such as a link to an `.svg` or `.html`)
  receives `Content-Security-Policy: sandbox` so scripts cannot run or touch
  sessions, and `Cache-Control: no-cache` so updates appear immediately.
  Images, stylesheets, and pages fetched by Element are unaffected. **A welcome
  or home page is different:** Element injects its HTML into the app itself
  where the sandbox does not apply, so reference only pages you wrote yourself.

Other assets in `custom/element-assets/` can be referenced from
`custom/element.json`, such as
`"embedded_pages": {"welcome_url": "custom/welcome.html"}`. For additional
upstream options (welcome pages, custom themes, footer links, self-hosted
integration managers), see Element Web's
[docs/config.md](https://github.com/element-hq/element-web/blob/develop/docs/config.md)
and [customizing.md](customizing.md#the-web-client-customelementjson).
