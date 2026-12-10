# Custom files

The settings files cover what most servers need. For anything else Synapse,
the web client or a bridge can do, you write the part of its configuration
you want into a custom file. `eigenmatrix` merges it into the configuration
it generates, checks the result (Synapse's with Synapse's own parser, a
bridge's with the bridge's own reading), and only then writes it.

    custom/
      synapse.yaml      added to the homeserver's homeserver.yaml
      element.json      added to Element Web's config.json
      <client>.json     added to an extra web client's config.json (hydrogen, cinny, sable, schildichat, fluffychat, commet, wizardchat)
      element-assets/   pictures and pages Element Web serves (see clients.md)
      sygnal.yaml       added to Sygnal's push gateway config (when ENABLE_SYGNAL=true)
      bridges/
        whatsapp.yaml   added to a mautrix bridge's config.yaml, one file per bridge

See [clients.md](clients.md#your-own-logo-and-background) for
`custom/element-assets/`, [below](#other-web-clients-customclientjson) for
extra web clients, [below](#sygnal-customsygnalyaml) for Sygnal, and
[below](#the-bridges-custombridges) for bridges.

`custom/` is a folder next to `config.env` (in the checkout, unless
`EIGENMATRIX_CONFIG` puts `config.env` elsewhere). It is optional: without
it, or without a file in it, `eigenmatrix` writes what it always writes and
starts no extra container. git leaves `custom/` out of the checkout's
commits.

The choices most servers make about the homeserver (presence, the public
room list, profiles, link previews, copies of other servers' files, its
log level) are settings, not custom files: [homeserver.md](homeserver.md).

## An example

    # custom/synapse.yaml
    user_directory:
      search_all_users: true
    auto_join_rooms:
      - "#welcome:example.com"
    room_list_publication_rules:
      - action: allow
        user_id: "@admin:example.com"
      - action: deny

Run `./eigenmatrix up`. The homeserver restarts once, with the new
configuration; nothing else restarts. The next `up` with nothing changed
restarts nothing and starts no container for the file.

Synapse's documentation lists what it understands:
<https://element-hq.github.io/synapse/latest/usage/configuration/config_documentation.html>.

## How the file is merged

- **A mapping is merged key by key.** `database: {args: {cp_max: 20}}` changes
  `database.args.cp_max` and keeps every other key of `database` that the
  generated file has.
- **Anything else replaces what is there**: a list as a whole (nothing is
  appended), a value, and a mapping where the generated file has a value.
- **An empty mapping** (`{}`) changes nothing: merged into a mapping of the
  generated file, or where the generated file has no such key (Synapse
  reads an empty section as one that is not there). Only for a key that is
  itself eigenmatrix's own or a setting's is it refused, as any value is.
- **`null` is written as `null`.** What it means is Synapse's: for most
  settings, the default or "off"; Synapse's check says so where null is not
  allowed.
- **Leaving out a key the generated file has:** list it under
  `eigenmatrix_remove`, a top-level key of its own:

      eigenmatrix_remove:
        - database.args.cp_min

  Each entry is a key with its parts joined by dots, or a list of the parts
  (`[some_section, "a.key.with.dots"]`). Only keys of mappings can be left
  out, never an entry of a list (a part that is a number is taken as the
  name of a key). A key the generated file does not have is refused, as is
  one the file also sets, one named twice, and one inside another named
  there. `eigenmatrix_remove` with no list, or an empty one, is refused.

The merged `homeserver.yaml` starts with a line naming `custom/synapse.yaml`,
and lines that record the merge ([below](#checking-showing-and-explaining)).
It keeps no comments. Do not edit it: the next `up` writes it again.

## What the file may not hold

Each refusal names the file and, for what eigenmatrix finds itself, the
line and the key (Synapse's own check names a key, not a line). Nothing is
changed: the homeserver keeps running as it was.

**Keys eigenmatrix sets itself**, because the rest of the tool relies on
them:

| Keys | Why |
|---|---|
| `server_name` | the server's identity; it cannot change |
| `pid_file`, `log_config`, `log_file`, `daemonize`, `print_pidfile` | files eigenmatrix writes or leaves out of backups, and how the process runs |
| `listeners`, and every other key from which Synapse makes or changes a listener or opens one of its own: `bind_port`, `unsecure_port`, `bind_host`, `no_tls`, `gzip_responses`, `tls_certificate_path`, `tls_private_key_path`, `manhole`, `manhole_settings`, `metrics_port`, `metrics_bind_host` | the homeserver's one port, which its health check, the reverse proxy, the bridges and the sign-in service use, and no other |
| `database`, `databases`, `database_path` | the database backup and restore use (`database.args.cp_min` and `cp_max` may be set here or via `SYNAPSE_DB_CP_MIN` / `SYNAPSE_DB_CP_MAX` in `config.env`) |
| `media_store_path`, `media_storage_providers`, `backup_media_store_path`, `enable_local_media_storage` | where backups and the storage checks find the media |
| `signing_key_path`, `signing_key`, `old_signing_keys`, `key_server_signing_keys_path` | the server's signing key, in the secrets folder |
| `registration_shared_secret`, `macaroon_secret_key`, `form_secret` (and their `_path` forms) | secrets in the secrets folder |
| `app_service_config_files` | the registrations of the bridges, calls and webhooks |
| `instance_map`, `stream_writers`, `redis`, `worker_*` and the other worker keys | eigenmatrix manages Synapse workers and Redis/Valkey via `SYNAPSE_TOPOLOGY`, per-role `SYNAPSE_*` settings (`SYNAPSE_WORKERS`, `SYNAPSE_CLIENT_WORKERS`, `SYNAPSE_FEDERATION_READERS`, `SYNAPSE_FEDERATION_SENDERS`, `SYNAPSE_FEDERATION_SENDER`, `SYNAPSE_EVENT_PERSISTERS`, `SYNAPSE_MEDIA_WORKER`, `SYNAPSE_APPSERVICE_WORKER`, `SYNAPSE_BACKGROUND_WORKER`, `SYNAPSE_STREAM_WRITERS_MODE`), and `REDIS_*` / `VALKEY_*` ([workers.md](workers.md)) |
| with `ENABLE_CALLS=true`: `experimental_features.msc3266_enabled`, `msc4143_enabled`, `msc4222_enabled`, `msc4502_enabled`, `msc4512_enabled`, `max_event_delay_duration`, `matrix_rtc` | calls need them |

**Keys a setting sets.** The refusal names the setting to use instead,
whether the setting is at its default (when eigenmatrix writes none of its
keys) or not:

| Keys | Setting |
|---|---|
| `public_baseurl` | `MATRIX_HOMESERVER_HOST` |
| `max_upload_size` | `MAX_UPLOAD_SIZE` |
| `enable_registration`, `registration_requires_token`, `disable_registration` | `REGISTRATION` |
| `matrix_authentication_service`, `experimental_features.msc3861` | `AUTH` |
| `oidc_providers`, `oidc_config` | `OIDC_ISSUER` and the other `OIDC_` settings ([authentication.md](authentication.md#the-provider)) |
| `password_config.enabled`, `password_config.localdb_enabled` | `PASSWORDS` |
| `sso.client_whitelist` | `OIDC_ISSUER` (with the web client, `ELEMENT_HOST`) |
| `trusted_key_servers`, `suppress_key_server_warning`, `perspectives` | `TRUSTED_KEY_SERVER` (with `ENABLE_FEDERATION=false`: `ENABLE_FEDERATION`) |
| `federation_domain_whitelist` | `ENABLE_FEDERATION`, while it is `false`. With federation on, the list is yours: it limits federation to the servers it names. |
| `turn_uris`, `turn_shared_secret`, `turn_username`, `turn_password` | `TURN_URIS` |
| `presence.enabled`, `use_presence` | `PRESENCE` |
| `allow_public_rooms_without_auth`, `allow_public_rooms_over_federation`, `restrict_public_rooms_to_local_users` | `ROOM_DIRECTORY_PUBLIC` |
| `require_auth_for_profile_requests`, `limit_profile_requests_to_users_who_share_rooms`, `allow_profile_lookup_over_federation` | `PROFILES_PUBLIC` |
| `url_preview_enabled`, `url_preview_ip_range_blacklist` | `URL_PREVIEWS` |
| `media_retention.remote_media_lifetime` | `REMOTE_MEDIA_KEEP_DAYS` |
| `email` (the whole section) | `SMTP_HOST`, while it is empty; with `AUTH=mas` and `EMAIL_NOTIFICATIONS=false`, `EMAIL_NOTIFICATIONS` (the homeserver then sends no email). See [below](#the-email-section) for the section's keys when it sends email. |

`cas_config`, `saml2_config` and `jwt_config` are refused: ways to sign in
eigenmatrix does not know of, which its account commands, `user link` and
the way back in would not cover ([authentication.md](authentication.md)).

With `URL_PREVIEWS=true`, two more are refused, as each would let the link
previews reach what they may not ([homeserver.md](homeserver.md#link-previews)):
`http_proxy` and `https_proxy` (the previews would go through that proxy,
and Synapse then ignores the addresses they may not be fetched from), and
an entry of `url_preview_ip_range_whitelist` that shares an address with
those (the refusal names the entry and the range). With previews off they
may be set.

A key that holds one of these, such as `experimental_features` with calls
on, may be set; only the keys named are refused. A value in place of the
whole mapping (`experimental_features: {}` is fine, `experimental_features:
null` is not) is refused.

**Values eigenmatrix sets that you may change:** `report_stats`,
`turn_user_lifetime`, `turn_allow_guests`, the connection pool above, and
with calls on, `rc_message` and `rc_delayed_event_mgmt`. Calls need at least
the rates eigenmatrix sets for those two ([calls.md](calls.md)); a lower one
is kept, with a warning. So is a rate that is not set any more (its section
replaced or left out): Synapse's own default then applies, which is lower.
A rate that is not a number is refused.

**Secrets.** Custom files hold none. A key that would hold one is refused:
`password`, `secret`, `token`, `key`, `pepper` (`password_config.pepper`),
`dsn` (`sentry.dsn`), `smtp_pass`, `client_secret`, and any key ending in
`_secret`, `_password`, `_pass`, `_token` or `_key`, wherever it is (in a
module's config too). Synapse itself refuses to start with a secret written
into its configuration (`--no-secrets-in-config`). eigenmatrix keeps every
secret in the secrets folder ([security.md](security.md)).

So a setting that needs a secret cannot be made in a custom file: a
sign-in provider's client secret, a module's token. The mail server's
password has a command of its own ([email.md](email.md#the-password)).

### The email section

With `SMTP_HOST` set (and with `AUTH=mas` only with
`EMAIL_NOTIFICATIONS=true`) the homeserver sends email, and eigenmatrix
writes its `email` section ([email.md](email.md)). The keys of the mail
server and the sender are the settings':

| Keys | Setting |
|---|---|
| `email.smtp_host` | `SMTP_HOST` (and `email.tlsname`: the certificate is checked for that name) |
| `email.smtp_port` | `SMTP_PORT` |
| `email.smtp_user` | `SMTP_USER` |
| `email.enable_tls`, `email.require_transport_security`, `email.force_tls` | `SMTP_TLS` |
| `email.notif_from` | `SMTP_FROM` |
| `email.app_name` | `ELEMENT_BRAND`, while it is set (not left at its default) |
| `email.enable_notifs`, `email.notif_for_new_users` | `EMAIL_NOTIFICATIONS` |
| `email.client_base_url`, `email.riot_base_url` | `ELEMENT_HOST`, with the web client on |

The rest of the section is yours: `subjects`, `app_name` while
`ELEMENT_BRAND` is not set,
`validation_token_lifetime`, `invite_client_location`,
`notif_delay_before_mail`, the templates. A template must be a file the
homeserver can read; a custom file can name one only in a folder it
already has, so Synapse's own check refuses most (including `template_dir`). `email.smtp_pass` is a secret and
refused as every one is. What you set is merged into the section in
`homeserver.yaml` and into its copy with the password, `synapse_email.yaml`
in the secrets folder, which the homeserver reads after `homeserver.yaml`.

**YAML that reads two ways** is refused: a key written twice, anchors and
aliases (`&`, `*`, `<<`), tags (`!`), more than one document (`---`), a key
that YAML reads as true, false, a number or null (`on:`; put it in quotes),
and a date as a value (put it in quotes).

## What the check finds, and what it does not

After merging, Synapse's own parser reads the result
(`python -m synapse.config`), in a container of the homeserver's image
without a network. It finds a value of the wrong kind for most settings, a
required key that is missing, and settings that do not go together; its
message is shown as it gives it.

It does not find a misspelt key: Synapse ignores keys it does not know. For
a top-level key, eigenmatrix warns when the Synapse image has no setting of
that name, and names the nearest one it has:

    warning: custom/synapse.yaml line 10: Synapse does not know the setting presense (did you mean presence?), and ignores it

Keys inside a section are not checked that way, and a setting that parses
may still do something other than you meant. The keys eigenmatrix offers
as settings are the ones it supports; what a custom file sets is passed to
Synapse as written.

## When the file is checked

Each time, all of `custom/` is checked: `custom/synapse.yaml`,
`custom/element.json`, any extra web client `custom/<client>.json`,
`custom/element-assets` (with `ELEMENT_LOGO` and `ELEMENT_BACKGROUND`),
`custom/sygnal.yaml`, and `custom/bridges/*.yaml`.

- **`up`** (and `render`, `init`): before it writes anything. A file it
  refuses leaves every generated file and every service as they were.
- **`update`**: after its lookup of the newest releases and before its
  backup, with the Synapse it is about to run (the new one, or the one it
  has), and each bridge's file with the bridge it is about to run (below):
  refused, `versions.lock` is put back as it was and nothing else changes.
- **`rollback`**: with the Synapse and the bridges it would go back to,
  before it changes anything.
- **`restore`**: with the archive's Synapse, registrations and secrets,
  before the current server is stopped or set aside. The archive holds
  `custom/`; on a host without one, the archive's is put in place first
  ([backups.md](backups.md#which-configenv-is-used)).
- **`config check`**: whenever you like, writing nothing (below).

Each check needs no container when nothing it reads changed since the
last one (the file, the generated configuration, the Synapse image); `restore`
and `config check` always check.

The files of `custom/bridges` are checked at those times for what they may
hold. A bridge's whole config, with the bridge's own reading, is built
and checked whenever `up` (or `update` and `rollback`, as they start the
stack again) is about to start or keep that bridge, before anything
restarts, and by `config check`; that needs a container of the bridge's
image every time.

## The web client: custom/element.json

The same, in JSON, for the web client's `config.json`
(Element's options: [docs/config.md](https://github.com/element-hq/element-web/blob/develop/docs/config.md)):

    {
      "show_labs_settings": true,
      "setting_defaults": { "language": "de" },
      "embedded_pages": { "welcome_url": "custom/welcome.html" },
      "branding": { "auth_footer_links": [{ "text": "Rules", "url": "https://example.com/rules" }] }
    }

- **Merged** the same way: objects key by key, anything else in place of
  what is there, `null` kept. What Element does with `null`: for a key
  whose default is an object, it keeps its default; otherwise `null` means
  none. `eigenmatrix_remove` is a list of keys, as above.
- **Refused:** a key written twice in one object, `NaN` and `Infinity`,
  comments (JSON has none), a number too large for JSON (`1e400`), text
  that cannot be written as UTF-8 (`"\ud800"`), and anything but an
  object at the top. A refusal names the file and the key; a line only
  where the file does not read as JSON at all.
- **Eigenmatrix's own:** `default_server_config` (the homeserver this web
  client signs in to), `disable_guests`, `disable_3pid_login` and
  `setting_defaults."UIFeature.identityServer"` (what the homeserver cannot
  do), `element_call` and the two video room features (calls).
- **Set by a setting** (the refusal names it): `brand` (`ELEMENT_BRAND`),
  `default_theme` (`ELEMENT_THEME`), `disable_custom_urls`
  (`ELEMENT_SERVER_CHOICE`), `room_directory.servers`
  (`ELEMENT_ROOM_DIRECTORY_SERVERS`), `permalink_prefix`
  (`ELEMENT_PERMALINK_PREFIX`), the three `integrations_*` keys
  (`ELEMENT_INTEGRATIONS`), `jitsi.preferred_domain`
  (`ELEMENT_JITSI_DOMAIN`), `branding.auth_header_logo_url` (`ELEMENT_LOGO`),
  `branding.welcome_background_url` (`ELEMENT_BACKGROUND`), and the
  `setting_defaults` keys `UIFeature.registration` (`REGISTRATION`, `AUTH`),
  `UIFeature.passwordReset` and `UIFeature.thirdPartyId` (`SMTP_HOST`,
  `AUTH`), `UIFeature.widgets`
  where eigenmatrix writes it or calls are on (`ELEMENT_INTEGRATIONS`,
  `ELEMENT_JITSI_DOMAIN`, `ENABLE_CALLS`) and `UIFeature.locationSharing`
  with `ENABLE_WELLKNOWN=true`.
- **Yours to change:** `show_labs_settings` and every key eigenmatrix does
  not write, `UIFeature.widgets` and `UIFeature.locationSharing` too where
  it does not write them (widgets: with `ELEMENT_JITSI_DOMAIN` or
  `ELEMENT_INTEGRATIONS=element`, and calls off; location sharing: with
  `ENABLE_WELLKNOWN=false`). Of the keys it knows, `show_labs_settings` must be true or
  false; `setting_defaults`, `features`, `branding`, `room_directory`,
  `jitsi`, `embedded_pages` and `sso_redirect_options` objects;
  `branding.auth_footer_links` a list; `branding.welcome_background_url` text
  or a list; `embedded_pages.welcome_url` and `home_url` text.
- **No secrets**, as above, and here for a reason more: `config.json` is
  served to everyone who opens the web client. Key names are matched in
  any style (`accessToken`, `apiKey`, `client-secret`, `Authorization`), and
  no value anywhere may be one of this server's secrets (its generated
  secrets, its tokens, the passwords of its settings): such a file is
  refused, naming the key, never the value. Two of Element's own keys read
  like secrets but are public by design, as the browser sends them to the
  service they name: `posthog.project_api_key` and `sentry.dsn`. They may
  be set.
- **Names of files:** a `custom/<name>` address that is not a file of
  `custom/element-assets` is warned about (the web client would find
  nothing there).

There is no check by Element itself: a key Element does not know, or one
it reads differently, shows only in the browser. Changing the file
restarts the web client, and nothing else.

With `ENABLE_ELEMENT=false` the file is not used (`doctor` says so), but it
is still checked for what it may hold, as a bridge's file of a bridge that
is switched off is: one it refuses stops `up` all the same.

## Other web clients: custom/<client>.json

Each of the seven additional web clients ([clients.md](clients.md)) accepts
an optional JSON override file next to `custom/element.json`:
`custom/hydrogen.json`, `custom/cinny.json`, `custom/sable.json`,
`custom/schildichat.json`, `custom/fluffychat.json`, `custom/commet.json`,
and `custom/wizardchat.json`.

- Merged key by key into `DATA_DIR/clients/<client>/config.json` (with
  `eigenmatrix_remove` support) using the same JSON syntax and secret-refusal
  checks as `custom/element.json`.
- Unlike `element.json`, eigenmatrix does not lock individual client keys or
  run client-specific schema checks; verify upstream options in the browser.
- Changing `custom/<client>.json` restarts only that client container. A file
  for a disabled client is still syntax- and secret-checked, and `doctor`
  notes that it is unused.

## Sygnal: custom/sygnal.yaml

When `ENABLE_SYGNAL=true` ([ecosystem.md](ecosystem.md#sygnal-push-notification-gateway)),
`custom/sygnal.yaml` merges APNs, FCM, or other Sygnal app definitions into
`SECRETS_DIR/sygnal_config.yaml`.

- Must be a YAML mapping and cannot override `http` (eigenmatrix manages
  `bind_addresses` and `port`).
- Refuses inline PEM blocks (`-----BEGIN`), inline secrets under secret keys
  (`api_key`, `secret`, `password`, `private_key`, `token`, `fcm_secret`,
  `client_secret`, `key`, `cert`), credential path keys (`certfile`, `keyfile`,
  `vapid_private_key`, `api_key_file`, `service_account_file`) outside
  `/run/secrets/sygnal/` (or `/run/secrets/sygnal_vapid_key`), URL credentials
  in `proxy`, YAML anchors/aliases/merge keys, and custom YAML tags.
- Place APNs/FCM credential files in `SECRETS_DIR/sygnal/` and reference them
  in `custom/sygnal.yaml` as `/run/secrets/sygnal/<file>`.

## The bridges: custom/bridges

One file per bridge, named after it as in `BRIDGE_<NAME>`, in lower case:
`custom/bridges/whatsapp.yaml`, `custom/bridges/signal.yaml`, and so on.
A file of another name in `custom/bridges` is refused, naming it.

    # custom/bridges/signal.yaml
    network:
      device_name: Home server
    bridge:
      command_prefix: "!sig"

A bridge's `config.yaml` is built afresh at every `up`, in four steps:

1. the example config of the bridge's image (its own defaults, for the
   version that runs);
2. the keys eigenmatrix manages (below);
3. `custom/bridges/<name>.yaml`, merged in;
4. the bridge's own reading of the result: its image loads the config the
   way the bridge does when it starts and generates a registration from
   it, in a container without a network, before anything restarts.

Nothing else of the `config.yaml` there is kept, apart from the few values
the bridge makes itself at its first start (below). A key you take out of
the custom file is back at the bridge's default at the next `up`; an edit by
hand to `config.yaml` is gone at the next `up`. With nothing changed, `up`
writes nothing and restarts nothing. A changed custom file restarts that
bridge and nothing else; when the change is in the bridge's registration
(its bot's name, say), the homeserver too, once, and `up` asks first where
that leaves things behind ([bridges/README.md](bridges/README.md#settings-that-are-in-the-registration)).

The keys a bridge has are in the example config of its image: `./eigenmatrix
config show <name>` prints the config a bridge runs with, and
`--generated-only` what eigenmatrix makes without the custom file.

- **Merged** as `custom/synapse.yaml` is: a mapping key by key, anything
  else in place of what is there, a list as a whole.
- **`null`** gives the bridge's own default: a bridge puts its default
  where a key's value is null. `eigenmatrix_remove` is refused, for the
  same reason: a bridge puts its default back for a key its config lacks.
- **YAML a bridge reads otherwise** is refused, besides what is refused in
  every custom file ([above](#what-the-file-may-not-hold)): a bridge reads
  its config as YAML 1.2, so a value without quotes that YAML 1.1 reads
  another way (`yes`, `no`, `on`, `off`, `1e5`, `1_000`, `0o17`, `1:30`) is
  refused, naming the key. Put text in quotes; write `true` or `false`.
- **What the bridge's reading finds:** a config it refuses stops `up` with
  what the bridge said. A key of the custom file the bridge does not know
  (a typo, or a setting a newer version of the bridge renamed or dropped)
  is refused, naming it: the bridge would leave it out. A value the bridge does not take as written, and would replace with its
  default (`bridge.relay.enabled: "yes"`, text where it wants true or
  false), is refused, naming the key. A few values the bridge checks only
  when it really starts (`homeserver.software`, say) pass this reading: such
  a bridge exits right after it starts, and `up` names it as not ready.
- **A file for a bridge that is not switched on** is checked for what it
  may hold, as above, and is not used: `doctor` and `config check` say so.
  One it refuses stops `up` all the same (and `update`, `rollback`,
  `restore`, `backup`), so that it is right before the bridge is switched
  on.
- **With a new version of a bridge** (`update`, `rollback`), its
  configuration is built with the new image before the backup and before
  anything stops: a setting of the file that the new bridge rejects or
  ignores stops the update there with nothing changed. Remove the setting from
  the file, or pin the bridge's version
  (`BRIDGE_<NAME>_VERSION`, [bridges/README.md](bridges/README.md#versions)),
  and run it again.

**Keys eigenmatrix sets itself.** Eigenmatrix manages 15 bridges. Twelve are
mautrix bridges that use `custom/bridges/<name>.yaml`, across three config
frameworks: the `newer` bridgev2 framework (WhatsApp, Signal, Telegram, Slack,
Google Messages, Meta, Twitter, Bluesky, LinkedIn, and Google Voice), the
older `discord` framework (Discord), and `imessage` (iMessage). The other
three bridges — `irc` (Heisenbridge, configured via CLI flags and
`registration.yaml`), `email` (Postmoogle, configured via `.env`), and `steam`
(matrix-steam-bridge, `config.yaml` rendered directly from `integrations.env`)
— are not mautrix YAML-merge bridges and do not merge
`custom/bridges/<name>.yaml`.

| Keys | Why |
|---|---|
| `homeserver.address`, `homeserver.websocket` (iMessage: `homeserver.websocket_proxy`) | the homeserver of this stack, which reaches the bridge directly |
| `homeserver.domain` | the server's name, `MATRIX_SERVER_NAME` |
| `appservice.address`, `appservice.hostname`, `appservice.port` (iMessage: `appservice.tls_cert`, `appservice.tls_key` too) | where the homeserver reaches the bridge |
| `appservice.as_token`, `appservice.hs_token` | the bridge's registration, which eigenmatrix writes them from |
| `database.type`, `database.uri` (Discord: `appservice.database.type`, `appservice.database.uri`; iMessage: `appservice.database`) | its own database, from `DATABASE` and the `DB_` settings; the connection pool (`database.max_open_conns` and the like) may be set |
| `logging.writers` (Discord: `logging.directory`, `logging.file_name_format` too) | the bridge logs to its container's output and to a file in its own folder |
| `env_config_prefix` (newer framework) | the bridge would take settings from its environment |
| `imessage.platform` (iMessage) | the bridge runs with BlueBubbles |
| `encryption.pickle_key`, `provisioning.shared_secret`, `public_media.signing_key`, `direct_media.server_key` (Discord: `bridge.avatar_proxy_key`, `bridge.provisioning.shared_secret`, `bridge.direct_media.server_key`) | values the bridge makes itself at its first start; eigenmatrix keeps them from then on, since another breaks what the bridge made with it (the keys of its encrypted rooms, the addresses of the files it served) |
| `bridge.login_shared_secret` (iMessage) | a secret: double puppeting is not set up for this bridge, and custom files hold no secrets |
| `double_puppet.servers`, `double_puppet.allow_discovery` (Discord: `bridge.double_puppet_server_map`, `bridge.double_puppet_allow_discovery`; iMessage: `bridge.double_puppet_server_url`) | double puppeting is for this server's accounts only: no other server, none looked up |

**Keys a setting sets** (the refusal names it):

| Keys | Setting |
|---|---|
| `bridge.permissions` (not iMessage) | `BRIDGE_<NAME>_USERS`, `BRIDGE_<NAME>_ADMINS` and `BRIDGE_ADMIN` ([bridges/README.md](bridges/README.md#who-may-use-a-bridge)) |
| `bridge.relay` (not Discord) | `BRIDGE_<NAME>_RELAY` ([bridges/README.md](bridges/README.md#relay-mode)) |
| `backfill.enabled`, `backfill.max_initial_messages` (Discord: `bridge.backfill.forward_limits.initial`; iMessage: `bridge.backfill.enable`, `bridge.backfill.initial_limit`) | `BRIDGE_<NAME>_HISTORY` ([bridges/README.md](bridges/README.md#message-history)) |
| `encryption.allow`, `encryption.default`, `encryption.require`, `encryption.msc4190`, `encryption.self_sign`, `encryption.appservice` (Discord: `bridge.encryption.allow`, `bridge.encryption.default`, `bridge.encryption.require`, `bridge.encryption.msc4190`, `bridge.encryption.appservice`) | `BRIDGE_ENCRYPTION` and `BRIDGE_<NAME>_ENCRYPTION` ([bridges/README.md](bridges/README.md#encryption)) |
| `double_puppet.secrets` (Discord: `bridge.login_shared_secret_map`) | `BRIDGE_DOUBLE_PUPPET` and `BRIDGE_DOUBLE_PUPPET_USERS`: double puppeting's token, from the secrets folder ([bridges/README.md](bridges/README.md#double-puppeting)) |
| `network.api_id`, `network.api_hash` (Telegram) | `BRIDGE_TELEGRAM_API_ID`, `BRIDGE_TELEGRAM_API_HASH` |
| `imessage.bluebubbles_url`, `imessage.bluebubbles_password`, `bridge.user` (iMessage) | `BRIDGE_IMESSAGE_BLUEBUBBLES_URL`, `BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD`, `BRIDGE_IMESSAGE_USER` |

A value in place of a mapping that holds one of these is refused, as for
the homeserver (`appservice: null` is; `appservice: {}` changes nothing).

**Allowed, with a warning**, because they often break something
([bridges/README.md](bridges/README.md#things-to-know),
[Message history](bridges/README.md#message-history),
[Encryption](bridges/README.md#encryption)):

| Keys | What it often breaks |
|---|---|
| `backfill` (Discord, iMessage: `bridge.backfill`; Slack also `network.backfill`), apart from the keys above | history is imported into the homeserver's database, which grows with it, and only for chats bridged from then on |
| `encryption` (Discord, iMessage: `bridge.encryption`), apart from the keys above | changing encryption options beyond `BRIDGE_ENCRYPTION` (such as key deletion or verification levels) can break decryption in bridged rooms; managed encryption is not supported for iMessage or Twitter |
| `public_media` (newer framework), `direct_media` (Discord: `bridge.direct_media`), apart from the keys above | the bridge serves files at addresses of its own, which the reverse proxy does not pass to it |
| `provisioning` (Discord: `bridge.provisioning`), apart from its secret above; `appservice.public_address` (newer framework) | the provisioning API lets an app sign in to the bridge for a user, and the bridge gives out addresses of its own; the reverse proxy passes neither to it |

The warning is said at every `up` that builds the config, and `doctor`
lists it. **Everything else** in a bridge's config is yours to set.

**Secrets**, as in every custom file: a key that would hold one is refused
(`network.proxy.password`, `analytics.token`), and so is any value that is
one of this server's secrets. A bridge that needs a secret of yours to
start has a setting for it (Telegram's `BRIDGE_TELEGRAM_API_HASH`, kept in
the secrets folder).

## Checking, showing and explaining

Four commands look at the settings and custom files without changing anything.
They read only (they take the shared lock, as `status` does).
`config check`, `config plan` and `config explain` need the secrets open: the
checks read the files the configuration names and compare the custom files
with every secret value, and `config plan` computes the service digests from
them.

    ./eigenmatrix config plan [--diff] [--json]
    ./eigenmatrix up --plan [--diff] [--json]

Renders the full stack configuration into a private temporary directory and
compares the result with the running containers and current files, without
writing to `DATA_DIR`, `SECRETS_DIR`, `versions.lock` or any container or
network. Both spellings do the same thing.

For each service it reports one of:

- **`unchanged`**: the running container already matches the planned image,
  compose settings and config files.
- **`restarts`**: the container would be recreated, naming why (the changed
  config files such as `synapse/homeserver.yaml` or `edge/edge.conf`,
  changed registrations, `bridge config`, `logging`, `ports`, `NETWORK_SUBNET`,
  and so on).
- **`updates`**: the service's image would change (`old -> new`), together
  with any config changes.
- **`creates`**: a newly enabled service (or one with no container yet).
- **`removes`**: a disabled service whose container would be removed as an
  orphan.

It also lists live-served files that take effect without restarting a
container (`wellknown/html/.well-known/matrix/*` and `element/custom/*`),
services whose secrets `up` would generate on first enable, unrecorded images
`up` would look up under `UPDATE_CHANNEL=latest`, and whether the stack
network would be recreated for `NETWORK_SUBNET`.

- **`--diff`**: prints redacted unified diffs of every changed rendered file
  under `DATA_DIR`. Secret keys, URL credentials and every value in the
  secrets folder are masked before diffing; files in `SECRETS_DIR` are never
  printed.
- **`--json`**: writes one JSON document on standard output (documented in
  [monitoring.md](monitoring.md#config-plan---json)).

`config plan` exits 0 when planning succeeds (whether changes exist or not)
and 1 on a validation error (such as an invalid setting, an overlapping
`NETWORK_SUBNET`, or a refused `custom/synapse.yaml`), an uninitialized
server, or locked encrypted secrets.

    ./eigenmatrix config check

Merges and checks `custom/synapse.yaml`, `custom/element.json` and
`custom/element-assets` exactly as `up` would, Synapse's own check
included, with the Synapse in use. It writes nothing in `DATA_DIR` and
makes no secret (a part switched on since the last `up` is checked without
the secrets `up` would make for it); it checks what `up` checks of
`custom/` even when there is no `custom/` (an `ELEMENT_LOGO` names a file
of it). For a bridge that is switched on it builds the bridge's config as
`up` would, the bridge's own reading included, with the bridge's image in
use; a file of a bridge that is not switched on is checked for what it may
hold, and said not to be used. It prints the warnings, says for each file
whether it is in effect, and exits 0; a refusal is printed as `up` prints
it, with exit code 1.

    ./eigenmatrix config show synapse
    ./eigenmatrix config show element
    ./eigenmatrix config show webhooks
    ./eigenmatrix config show synapse --generated-only
    ./eigenmatrix config show signal

Prints the effective configuration for `synapse` (`homeserver.yaml`),
`element` (`config.json`), `webhooks` (`DATA_DIR/hookshot/config.yml` or
`SECRETS_DIR/hookshot_config.yml`), or any enabled bridge (`config.yaml` for
mautrix bridges and `steam`, `registration.yaml` for `irc`, `.env` for
`email`) so it can be piped. Secrets (tokens, database URIs with passwords,
generated keys, Postmoogle secrets) are masked as `[hidden]` by both key name
and secret value. A line on standard error notes if a custom file has changed
since the last `up`.

`--generated-only` prints what eigenmatrix generates from the settings alone
(without the custom file) for `synapse`, `element`, and the 12 mautrix
bridges; `--generated-only` is not supported for `webhooks`, `irc`, `email`,
or `steam`. `config show` does not cover the seven extra web clients or
ecosystem services (check `DATA_DIR/clients/<name>/config.json` or
`./eigenmatrix client configure <name>`). With encrypted secrets locked,
`config show` still works for files outside `SECRETS_DIR` (masking by key name
and noting on standard error that secret values could not be compared);
targets whose config lives in `SECRETS_DIR` (bridges, native `webhooks`, and
`synapse --generated-only`) require unlocked secrets.

    ./eigenmatrix config explain synapse user_directory.search_all_users
    ./eigenmatrix config explain element '["setting_defaults", "UIFeature.registration"]'
    ./eigenmatrix config explain signal network.device_name

Supported for `synapse`, `element`, and the 12 mautrix bridges (`config explain`
is refused for `webhooks`, `irc`, `email`, and `steam`, and does not cover the
seven extra web clients or ecosystem services). It reports where a key's value
comes from with the current files (what the next `up` writes): `set by
eigenmatrix from <SETTING>`, `set by eigenmatrix (<why>)`, `from
custom/<file> line <n>`, `removed by custom/<file> (eigenmatrix_remove)`, or
`not set: Synapse's default` (or Element's; for a bridge, `the bridge's
default (its image's example config)`, or `the bridge's default
(custom/bridges/<name>.yaml line <n> sets it to null)`); for a key a setting
writes only away from its default, while that setting is at its default, `not
set: Synapse's default; the setting <SETTING> governs it`. A key is written as
in `eigenmatrix_remove`: its parts joined by dots, or a JSON list of them for
a part with a dot in it. It starts one container without a network (two for a
bridge, whose example config comes from its image).

**`doctor`** has a part on the custom files: which are in effect (with
their size and when they were last merged: when the file that holds the
record of the merge, below, was last written), the number and total size of
the files in `custom/element-assets`, and the warnings of the last merge
(a key Synapse does not know, a rate below what calls need, a
`custom/<name>` the web client would not find, a key a bridge does not
know, a bridge key allowed with a warning). A file of a bridge that is not
switched on is listed as not used. It fails when a custom
file changed since the last `up` and is not in effect, which is also the
case when `up` refused it, and when `custom/element-assets` holds other
files than the web client serves. It starts no container for this: each
merge leaves a record (the first lines of `homeserver.yaml`,
`DATA_DIR/element/custom.checked`, `DATA_DIR/bridges/<name>.custom.checked`) of what it was made of, as digests, and
its warnings, as keys and lines, never values.

## Who may change the files

eigenmatrix treats `custom/` like its own code: whoever can change a custom
file decides what the homeserver runs (Synapse loads the modules its
configuration names). As root it takes write access away from other users,
as it does for the checkout, and it refuses a file or folder in `custom/`
that belongs to another user, a link, or anything that is not a regular
file or a folder ([security.md](security.md#the-checkout-and-the-settings-files)).

`custom/` holds the custom files and what they use, and little else: at
most 1000 files and folders and 24 MB in all, each file with one name (no
hard link). A copy of a repository (`custom/.git`) or of old files does
not fit; every command that reads `custom/` refuses it, `doctor` fails on
it, and `backup` refuses it before anything stops, because `restore` takes
from an archive only what passes the same check.

`eigenmatrix backup` saves `custom/` in every archive, and `restore` puts it
back ([backups.md](backups.md#which-configenv-is-used)).
