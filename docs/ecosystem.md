# Ecosystem services

Eigenmatrix can run seven optional ecosystem services alongside Synapse:
Draupnir (moderation), Sygnal (push gateway), ntfy (UnifiedPush server),
Maubot (modular bot host, with non-webhook Forgejo OAuth support), Baibot
(end-to-end encrypted AI chatbot), Fetchery Matrix Bot (media requests,
approvals, and download webhooks), and Matrix Music Bot (Element Call audio
playback).

Each service runs unprivileged as `RUN_UID:RUN_GID` with a read-only root
file system, all Linux capabilities dropped, and `no-new-privileges:true`.
Secret-bearing configs and credentials stay in `SECRETS_DIR` (mode `0600`,
mounted read-only) and never in `DATA_DIR` or `compose.yaml`.

## Overview

| Service | Settings file | `AUTH=mas` | Public proxy port (`edge`) | Secrets (`SECRETS_DIR`) | Backed up |
|---|---|---|---|---|---|
| Draupnir (`ENABLE_DRAUPNIR`) | `integrations.env` | Refused (`AUTH=synapse` only) | None | `draupnir_access_token`, `draupnir_config.yaml` | `DATA_DIR/draupnir/` |
| Sygnal (`ENABLE_SYGNAL`) | `config.env` | Supported | `SYGNAL_PORT` (`8088`, `/_matrix/push/v1/notify` only) | `sygnal_vapid.pem`, `sygnal_config.yaml`, `sygnal/*` | `SECRETS_DIR` + `custom/sygnal.yaml` |
| ntfy (`ENABLE_NTFY`) | `config.env` | Supported | `NTFY_PORT` (`8089`, WebSockets) | None | `DATA_DIR/ntfy/` |
| Maubot (`ENABLE_MAUBOT`) + Forgejo Bot | `integrations.env` | Supported | `MAUBOT_PORT` (`8090`) | `maubot_admin_password`, `maubot_admin_hash`, `maubot_config.yaml`, `maubot_db_password`, `maubot_forgejo.yaml`, `forgejo_oauth_client_secret` | `DATA_DIR/maubot/` + `db/maubot.dump` |
| Baibot (`ENABLE_AI_BOT`) | `integrations.env` | Refused (`AUTH=synapse` + `PASSWORDS=true`) | None | `ai_bot_api_key`, `baibot_bot_password`, `baibot_session_key`, `baibot_config_key`, `baibot_recovery_passphrase`, `baibot_config.yaml` | `DATA_DIR/baibot/` |
| Fetchery Bot (`ENABLE_FETCHERY_BOT`) | `integrations.env` | Manual `FETCHERY_BOT_ACCESS_TOKEN` | None (`127.0.0.1:8098` direct loopback when `PROXY_NETWORK` and `FETCHERY_NETWORK` unset) | `fetchery_bot_access_token`, `fetchery_bot_secret_key`, `fetchery_bot_webhook_secret`, optional `fetchery_guest_token` | `DATA_DIR/fetchery-bot/` |
| Music Bot (`ENABLE_MUSIC_BOT`) | `integrations.env` | Manual `MUSIC_BOT_ACCESS_TOKEN` | None (requires `ENABLE_CALLS=true`) | `music_bot_access_token`, `musicbot_config.toml` | `DATA_DIR/musicbot/data/` (audio cache excluded) |

## Draupnir moderation bot

**Requires `AUTH=synapse`.** `ENABLE_DRAUPNIR=true` provisions its Synapse
admin bot through the Synapse Admin API login endpoint and is refused when
`AUTH=mas` is configured.

Set in `integrations.env`:

```env
ENABLE_DRAUPNIR=true
DRAUPNIR_USERNAME=draupnir
DRAUPNIR_PROTECT_ALL_JOINED=true
DRAUPNIR_AUTOJOIN=true
```

On `eigenmatrix up`, Eigenmatrix creates the Synapse admin bot account
`@draupnir:example.com`, stores its access token in
`SECRETS_DIR/draupnir_access_token`, and renders
`SECRETS_DIR/draupnir_config.yaml`. If `DRAUPNIR_MANAGEMENT_ROOM` is empty,
Eigenmatrix creates a private management room owned by the bot and records
its room ID in `DATA_DIR/draupnir/management_room` (outside the container's
writable `DATA_DIR/draupnir/storage` mount).

## Sygnal push notification gateway

Set in `config.env`:

```env
ENABLE_SYGNAL=true
SYGNAL_HOST=push.example.com
SYGNAL_PORT=8088
```

Reverse proxy `https://push.example.com` to `edge` on `SYGNAL_PORT`. `edge`
exposes **only** `/_matrix/push/v1/notify` and returns HTTP 404 for every
other path.

By default Eigenmatrix generates a WebPush VAPID key in
`SECRETS_DIR/sygnal_vapid.pem` and configures `org.matrix.webpush`. To add
APNs or FCM apps, define them in `custom/sygnal.yaml` and place credential
files under `SECRETS_DIR/sygnal/` (mounted read-only at
`/run/secrets/sygnal`). `custom/sygnal.yaml` is strictly validated before
merging ([customizing.md](customizing.md#sygnal-customsygnalyaml)):

- Must be a YAML mapping and cannot override `http` (Eigenmatrix manages
  `bind_addresses` and `port`).
- Refuses inline PEM blocks (`-----BEGIN`), inline values in secret keys
  (`api_key`, `secret`, `password`, `private_key`, `token`, `fcm_secret`,
  `client_secret`, `key`, `cert`), file-path keys (`certfile`, `keyfile`,
  `vapid_private_key`, `api_key_file`, `service_account_file`) outside
  `/run/secrets/sygnal/` (or `/run/secrets/sygnal_vapid_key`), embedded
  credentials in `proxy` URLs, YAML anchors/aliases/merge keys, and custom
  YAML tags.

## ntfy UnifiedPush server

Set in `config.env`:

```env
ENABLE_NTFY=true
NTFY_HOST=ntfy.example.com
NTFY_PORT=8089
NTFY_AUTH_DEFAULT_ACCESS=deny-all
NTFY_UPSTREAM_BASE_URL=https://ntfy.sh
```

Reverse proxy `https://ntfy.example.com` to `edge` on `NTFY_PORT` with
WebSocket support enabled. `DATA_DIR/ntfy/data` stores the SQLite cache and
user databases (`cache.db` and `user.db`) and is included in backups and
restores. Set `NTFY_UPSTREAM_BASE_URL=""` to disable upstream iOS
UnifiedPush forwarding.

## Maubot and Forgejo Bot

Set in `integrations.env`:

```env
ENABLE_MAUBOT=true
MAUBOT_HOST=maubot.example.com
MAUBOT_PORT=8090
MAUBOT_ADMIN_USER=admin
```

Maubot gets its own PostgreSQL role and database (`<DB_NAME>_maubot`) in
both bundled and external PostgreSQL modes, backed up and restored with the
stack. Reverse proxy `https://maubot.example.com` to `edge` on
`MAUBOT_PORT`. The generated admin password is kept in
`SECRETS_DIR/maubot_admin_password`, and the management UI is served at
`https://maubot.example.com/_matrix/maubot/`.

To enable the non-webhook Forgejo OAuth integration template (requires
`ENABLE_MAUBOT=true`), set in `integrations.env`:

```env
ENABLE_FORGEJO_BOT=true
FORGEJO_URL=https://git.example.com
FORGEJO_OAUTH_CLIENT_ID=your-client-id
```

Store the required OAuth client secret in the secrets store (refused in
`integrations.env`):

```bash
./eigenmatrix secrets set FORGEJO_OAUTH_CLIENT_SECRET
```

Eigenmatrix writes `SECRETS_DIR/maubot_forgejo.yaml` (mode `0600`) with the
Forgejo OAuth redirect URI
`https://maubot.example.com/_matrix/maubot/plugin/forgejo/oauth` and
`!forgejo` command settings.

## Baibot AI chatbot

**Requires `AUTH=synapse` with `PASSWORDS=true`** (refused under `AUTH=mas`
or `PASSWORDS=false`). Set in `integrations.env`:

```env
ENABLE_AI_BOT=true
AI_BOT_USERNAME=ai
AI_BOT_PROVIDER=openai
AI_BOT_MODEL=gpt-4o-mini
```

Store the provider API key (required for `openai` and `anthropic`; optional
for local `ollama` and `openai-compatible`):

```bash
./eigenmatrix secrets set AI_BOT_API_KEY
```

For `ollama` or `openai-compatible`, also set `AI_BOT_BASE_URL`.

- **Commands and access rules:** Baibot responds to the `!bai` command
  prefix. By default, `AI_BOT_ALLOWED_USERS` grants `use` and `invite` (plus
  `manage-config` at power level 50+) to local accounts (`@*:example.com`).
  Bot admins (`access.admin_patterns`) automatically include
  `@<EIGENMATRIX_ADMIN_USER>:<MATRIX_SERVER_NAME>` plus any `@user:server`
  entries in `BRIDGE_ADMIN`.
- **Provisioning and storage:** Eigenmatrix provisions `@ai:example.com`,
  connects Baibot through `edge`'s internal `:18008` listener, keeps its
  generated bot password and encryption keys in `SECRETS_DIR/`, and persists
  the E2EE crypto store in `DATA_DIR/baibot/`.

## Fetchery Matrix bot (`fetchery-matrix`)

Fetchery Matrix bot connects your Matrix rooms to a Fetchery instance for media
requests, approval prompts, and download webhook notifications. Its public OCI
image (`git.mert.in/hickoryandcherry/fetchery-matrix`) is digest-pinned in
`components.lock` and can be overridden with `FETCHERY_BOT_VERSION` or
`FETCHERY_BOT_IMAGE` ([updating.md](updating.md#pinning)).

Set in `integrations.env`:

```env
ENABLE_FETCHERY_BOT=true
FETCHERY_BOT_USERNAME=fetchery
FETCHERY_URL=http://fetchery:8080
FETCHERY_PUBLIC_URL=https://fetchery.example.com
FETCHERY_BOT_NOTIFY_ROOM=!notify:example.com
FETCHERY_BOT_APPROVERS_ROOM=!approvers:example.com
FETCHERY_BOT_ALLOWED_SENDERS=:example.com
FETCHERY_BOT_AUTO_JOIN=false
```

- **Safe defaults:** When `FETCHERY_BOT_ALLOWED_SENDERS` is empty, Eigenmatrix
  restricts commands to local accounts (`:<MATRIX_SERVER_NAME>`).
  `FETCHERY_BOT_AUTO_JOIN` defaults to `false`, and you can further scope
  commands with `FETCHERY_BOT_ALLOWED_ROOMS`.
- **Per-user linking & opt-in DM alerts:** Each user sends `!link fyt_<token>`
  in an encrypted DM with `@fetchery:<domain>` (minted in Fetchery under their
  user menu › **Assistant & tokens**). Users can also individually opt in to
  private DM alerts for their requests via `!notify on` (defaulting to
  `approval`, `import`, and `grab`; approvers/admins can also add `request`,
  `issue`, or `all`), turn them off anytime with `!notify off`, and view every
  command with `!help`.
- **Account provisioning (`AUTH=synapse` vs `AUTH=mas`):**
  - Under `AUTH=synapse`, `eigenmatrix up` automatically registers
    `@fetchery:example.com` and writes `SECRETS_DIR/fetchery_bot_access_token`.
  - Under `AUTH=mas`, create the bot account in MAS, obtain an access token,
    and store it before running `eigenmatrix up`:

    ```bash
    ./eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN
    ```

- **Secrets:** Eigenmatrix automatically generates `FETCHERY_BOT_SECRET_KEY`
  and `FETCHERY_BOT_WEBHOOK_SECRET` in `SECRETS_DIR/` (mounted read-only under
  `/run/secrets/`). Optionally store a guest API token with
  `./eigenmatrix secrets set FETCHERY_GUEST_TOKEN`.
- **Webhook port and networking:** `fetchery-bot` listens internally on port
  `8090` (with `/healthz`) protected by `FETCHERY_BOT_WEBHOOK_SECRET`, and is
  never routed through `edge` or attached to `PROXY_NETWORK`:
  - **Both `PROXY_NETWORK` and `FETCHERY_NETWORK` unset:** `fetchery-bot`
    publishes `127.0.0.1:${FETCHERY_BOT_WEBHOOK_PORT}` (default `8098`)
    directly on loopback, ignoring `BIND_ADDRESS` and `PROXY_TLS`
    ([ports.md](ports.md)).
  - **`FETCHERY_NETWORK` set:** attaches `fetchery-bot` to that existing
    external Docker bridge or overlay network so a local Fetchery container
    reaches `http://fetchery-bot:8090` directly without publishing a host
    port. When `URL_PREVIEWS=true`, `FETCHERY_NETWORK`'s subnet is added to
    Synapse's `url_preview_ip_range_blacklist`
    ([networking.md](networking.md)).
  - **`PROXY_NETWORK` set without `FETCHERY_NETWORK`:** no host port is
    published and `fetchery-bot` is not joined to `PROXY_NETWORK` (it listens
    only on `<COMPOSE_PROJECT>_default:8090`). Set `FETCHERY_NETWORK` to let
    a Fetchery container deliver webhooks in this layout.
- **Data and backups:** Persistent bot data lives in `DATA_DIR/fetchery-bot/`
  and is included in `eigenmatrix backup` and `eigenmatrix restore`.

## Matrix Music Bot (`matrix-music-bot`)

Matrix Music Bot joins Element Call (MatrixRTC) rooms to stream audio queues.
It requires `ENABLE_CALLS=true` (LiveKit and `lk-jwt-service`;
[calls.md](calls.md)). Its public OCI image
(`git.mert.in/hickoryandcherry/matrix-music-bot`) is digest-pinned in
`components.lock` and can be overridden with `MUSIC_BOT_VERSION` or
`MUSIC_BOT_IMAGE`.

Set in `integrations.env`:

```env
ENABLE_MUSIC_BOT=true
MUSIC_BOT_USERNAME=musicbot
MUSIC_BOT_AUTO_ACCEPT_INVITES=false
MUSIC_BOT_CACHE_MAX_MB=1024
```

- **Account provisioning (`AUTH=synapse` vs `AUTH=mas`):**
  - Under `AUTH=synapse`, `eigenmatrix up` automatically provisions
    `@musicbot:example.com`, stores `SECRETS_DIR/music_bot_access_token`, and
    renders `SECRETS_DIR/musicbot_config.toml` (mode `0600`).
  - Under `AUTH=mas`, create the bot account in MAS, obtain an access token,
    and store it before running `eigenmatrix up`:

    ```bash
    ./eigenmatrix secrets set MUSIC_BOT_ACCESS_TOKEN
    ```

- **Network isolation (`!play` SSRF mitigation):** Because a music bot fetches
  user-supplied media URLs, `music-bot` is never attached to the main stack
  network (`<COMPOSE_PROJECT>_default`). Instead, Eigenmatrix places only
  `music-bot` and `edge` (internal `:18008`) on a dedicated
  `${COMPOSE_PROJECT}_musicbot` network so it can reach Matrix client/media APIs
  without any path to PostgreSQL, Valkey, MAS, Synapse's admin API, or bridges;
  MatrixRTC LiveKit signaling is reached externally via `CALLS_HOST`
  (`LIVEKIT_SERVICE_URL`) ([networking.md](networking.md)). If you want the bot
  to stream from a local media server container (such as Navidrome or Jellyfin),
  set `MUSIC_BOT_MEDIA_NETWORK` to an existing bridge or overlay Docker network;
  that network attaches only to `music-bot` and never to Synapse.
- **Per-user media sources (DM configuration):** Any user can start a direct
  message with `@musicbot:<domain>` and run `!source add`, `!source login`, or
  `!source plexlink` to configure their own personal Jellyfin, Emby, or Plex
  servers privately (no room Moderator required). When that user runs `!play`,
  `!search`, `!playlists`, or `!playplaylist` in any shared Element Call room,
  the bot resolves sources per sender in precedence order
  `personal -> room -> global` without exposing personal tokens to other users.
  Room Moderators (`PL >= 50`) can still configure shared `--room` or
  `--global` sources. Set `MUSIC_BOT_AUTO_ACCEPT_INVITES=true` if you want the
  bot to automatically accept DMs and room invites.
- **Storage, audio cache, and backups:**
  - `DATA_DIR/musicbot/data/` holds saved queues, media sources (`0600`), and
    the E2EE crypto store and is included in `eigenmatrix backup` and `restore`.
  - `DATA_DIR/musicbot/logs/` holds bot and call worker logs.
  - `DATA_DIR/scratch/musicbot/` provides a disk-backed `/tmp/musicbot_audio`
    scratch directory configured in `always_delete` mode: downloaded audio
    files are deleted automatically after playback (and on skip/remove/clear/
    stop/shutdown), stale files are purged on container startup, and
    `MUSIC_BOT_CACHE_MAX_MB` (`200` to `10240` MiB, default `1024`) enforces a
    hard disk safety cap while keeping streams off RAM and out of backups.

## Health checks (`doctor`)

`./eigenmatrix doctor` checks every enabled ecosystem service in its
`ecosystem` section ([monitoring.md](monitoring.md#the-checks)):

| Service | `doctor` check IDs | What is verified |
|---|---|---|
| Draupnir | `draupnir-service` | Container running and healthy |
| Sygnal | `sygnal-dns`, `sygnal-service` | `SYGNAL_HOST` resolves; container healthy; `/_matrix/push/v1/notify` returns 405 (method) and `/` returns 404 through `edge` |
| ntfy | `ntfy-dns`, `ntfy-service` | `NTFY_HOST` resolves; container healthy; `/v1/health` returns `"healthy":true` through `edge` |
| Maubot (+ Forgejo Bot) | `maubot-dns`, `maubot-service`, `forgejo-reachable` | `MAUBOT_HOST` resolves; container healthy; `/_matrix/maubot/v1/features` answers through `edge`; `FORGEJO_URL/api/v1/version` reachable when `ENABLE_FORGEJO_BOT=true` |
| Baibot | `baibot-service` | Container running and healthy (`session.json` present) |
| Fetchery Bot | `fetchery-bot-running`, `fetchery-bot-health` | Container running and `/healthz` healthy |
| Music Bot | `music-bot-running`, `music-bot-calls-dep` | Container running and healthy; `ENABLE_CALLS=true` with `livekit` and `lk-jwt` running |
