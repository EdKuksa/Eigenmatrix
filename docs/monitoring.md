# Monitoring

Every read-only inspection, planning, and operational command supports `--json`
and emits one `schema: 1` JSON document on standard output. This page documents
the JSON output contract, the complete directory of `--json` commands, the
stable ID of every `doctor` check, exit codes, and cron/systemd/push-monitor
examples. To share a redacted report of a problem, see
[troubleshooting.md](troubleshooting.md#a-diagnostic-bundle).

## Commands supporting `--json`

| Command | Summary | Detailed schema |
|---|---|---|
| `./eigenmatrix status --json [--stats]` | Container states, bridges, endpoints, sign-in, secrets, backup/verify/drill, storage; `--stats` adds per-container CPU/memory/uptime and disk breakdown | [status --json](#status---json), [admin.md](admin.md#live-resource-metrics) |
| `./eigenmatrix doctor --json` | All public, internal, security, database, worker, Redis, and storage checks with stable IDs | [doctor --json](#doctor---json) |
| `./eigenmatrix version --json` | Tool version, git commit, schema levels, supported PostgreSQL majors, installed version | [version --json](#version---json) |
| `./eigenmatrix upgrade-check --json` | Read-only release, schema, and `POSTGRES_MAJOR` compatibility check | [upgrade-check --json](#upgrade-check---json) |
| `./eigenmatrix update --check --json [--exit-code]` | Pending component updates (offline under `UPDATE_CHANNEL=release`) | [update --check --json](#update---check---json) |
| `./eigenmatrix update --plan --json` | Pre-update blast radius, coordinated backup stops, and rollback safety | [update --plan --json](#update---plan---json) |
| `./eigenmatrix config plan --json [--diff]` (`up --plan`) | Planned container actions, file diffs, secret generation, and image lookups | [config plan --json](#config-plan---json) |
| `./eigenmatrix config state --json` | Effective parsed configuration, source files, and redacted values | [customizing.md](customizing.md) |
| `./eigenmatrix settings --json` | Full `SETTINGS_TABLE` catalog, bridge metadata, clients, and ecosystem services | [reference.md](reference.md) |
| `./eigenmatrix client list --json` | All 8 web clients with enabled state, host, port, version, and container status | [clients.md](clients.md) |
| `./eigenmatrix bridge health --json` | Per-bridge container health, registration status, and appservice reachability | [bridges/README.md](bridges/README.md) |
| `./eigenmatrix user devices <name> --json` | Devices and last-seen metadata for a local user | [users.md](users.md) |
| `./eigenmatrix room list [--search <q>] [--limit <n>] --json` / `room show <id> --json` | Room inventory, metadata, members, and block status | [admin.md](admin.md#rooms) |
| `./eigenmatrix report list [--limit <n>] --json` / `report show <id> --json` | Abuse report queue and event details | [admin.md](admin.md#event-reports) |
| `./eigenmatrix media list --user <user> \| --room <id> [--limit <n>] --json` | Per-user or per-room media inventory, quarantine, and protection status | [admin.md](admin.md#media-inspection-and-quarantine) |
| `./eigenmatrix federation list [--limit <n>] --json` / `federation show <dest> --json` | Outbound federation destinations and retry state | [admin.md](admin.md#federation-and-server-statistics) |
| `./eigenmatrix stats --json` | Aggregated user, room, media, and federation totals | [admin.md](admin.md#federation-and-server-statistics) |
| `./eigenmatrix troubleshoot --json` | DNS, federation, TLS certificate expiry, and recent masked container errors | [admin.md](admin.md#troubleshooting-probes) |
| `./eigenmatrix topology list\|status\|recommend\|details --json` | Worker topology presets, live drift, recommendations, and derived config | [workers.md](workers.md) |
| `./eigenmatrix redis status\|check --json` | Effective Redis/Valkey mode, dependents, and live reachability/ACL/TLS probe | [workers.md](workers.md) |

## The rules

- Standard output holds the document and nothing else. What the command
  would say to a person goes nowhere; warnings and errors go to standard
  error, as without `--json`.
- The exit code is the one the command has without `--json`, and the
  document holds it too (`exit_code`). A command stopped by a signal
  exits 130 (INT), 143 (TERM) or 129 (HUP), and its document is the short
  one below with that exit code; one stopped after it wrote its document
  ends with the exit code the document names.
- Every document has `"schema": 1`. Within schema 1, members may be added,
  and a list (an enum) may get new values; none is removed or renamed,
  and none changes its meaning. A program should ignore what it does not
  know.
- Every string passes the same mask as the text: a secret of this server
  is written `[a secret]`.
- Times are UTC, written `2026-12-04T10:20:30Z` (Docker's own times have
  fractions of a second).
- A command that cannot look at all (`status` on a server not set up yet,
  a setting that is refused) still writes one document, a short one, and exits 1:

      {"schema": 1, "tool_version": "1.0.0", "ok": false, "ready": false, "exit_code": 1, "error": "not set up yet; run 'eigenmatrix up' first"}

## status --json

What `status` looks at, from the server itself: each service of the
stack, the bridges, the web services as the reverse proxy reaches them, the
secrets and the last backup. It asks nothing on the internet.

    {
      "schema": 1,
      "tool_version": "1.0.0", "tool_commit": "1a2b3c4",
      "server_name": "example.com",
      "ready": false,
      "exit_code": 3,
      "busy": false,
      "services": [
        {"name": "synapse", "state": "running", "ready": true, "health": "healthy", "image": "matrixdotorg/synapse:v1.166.0@sha256:...", "version": "v1.166.0", "since": "2026-12-04T09:00:12.345Z", "reason": null},
        {"name": "bridge-signal", "state": "stopped", "ready": false, "health": null, "image": "dock.mau.dev/mautrix/signal:latest@sha256:...", "version": "v0.8.0", "since": "2026-12-04T10:02:00.001Z", "reason": "it is not running (it stopped with exit code 1)"}
      ],
      "bridges": [
        {"name": "signal", "enabled": true, "state": "stopped", "ready": false, "problem": null}
      ],
      "endpoints": [
        {"name": "homeserver", "url": "http://127.0.0.1:8008/_matrix/client/versions", "code": "200"}
      ],
      "sign_in": {"auth": "synapse", "provider": true, "passwords": true, "emergency": false},
      "secrets": {"encrypted": false, "locked": false, "saved": null},
      "backup": {"last_at": "2026-12-04T03:17:02Z", "last_kind": "live", "age_days": 0, "stale": false, "encrypted": true, "last_failed": false, "failed_at": null, "verify": {"last_at": "2026-12-04T03:20:00Z", "mode": "decrypt", "archive": "matrix-backup-20261204T031702Z.tar.gz.age", "age_days": 0, "last_failed": false, "failed_at": null, "failed_reason": null}, "drill": {"last_at": "2026-12-04T03:22:00Z", "archive": "matrix-backup-20261204T031702Z.tar.gz.age", "age_days": 0, "status": "ok", "last_failed": false, "failed_at": null, "failed_step": null}},
      "media": {"path": "/mnt/disk2/matrix-media", "separate": true, "present": true},
      "file_systems": [
        {"roles": ["DATA_DIR", "BACKUP_DIR"], "path": "/opt/eigenmatrix/data", "mount": "/", "size_bytes": 250000000000, "free_bytes": 120000000000, "free_percent": 48},
        {"roles": ["MEDIA_DIR"], "path": "/mnt/disk2/matrix-media", "mount": "/mnt/disk2", "size_bytes": 4000000000000, "free_bytes": 3100000000000, "free_percent": 77}
      ]
    }

| Member | Meaning |
|---|---|
| `ready` | Every service of the stack is ready; `exit_code` is then 0, else 3 |
| `busy` | Another `eigenmatrix` command that changes the server (an `up`, an `update`) runs at this moment: what it shows may be half way |
| `services` | Each service in `compose.yaml` by compose name: `synapse`, `postgres`, `edge`, `wellknown`, `mas`, `valkey`, Synapse workers (`synapse-worker-*`, `synapse-client-*`, `synapse-federation-reader-*`, `synapse-federation-sender` / `synapse-federation-sender-*`, `synapse-event-persister-*`, `synapse-media-worker`, `synapse-appservice-worker`, `synapse-background-worker`), web clients (`element`, `hydrogen`, `cinny`, `sable`, `schildichat`, `fluffychat`, `commet`, `wizardchat`), calls and relay (`coturn`, `livekit`, `lk-jwt`, `rtc-proxy`), `hookshot`, ecosystem services (`draupnir`, `sygnal`, `ntfy`, `maubot`, `baibot`, `fetchery-bot`, `music-bot`), and bridges (`bridge-<name>`). With `--stats`, each entry also gains `cpu_percent`, `mem_usage`, `mem_limit`, `mem_percent`, and `uptime_seconds`, and the top-level document gains `storage` ([admin.md](admin.md#live-resource-metrics)) |
| `services[].state` | `running`, `starting` (its health check has not passed yet, or Docker is starting it again), `unhealthy` (its health check fails), `stopped` (its container is there and does not run), `missing` (no container) |
| `services[].ready` | As `status` counts it: see [troubleshooting.md](troubleshooting.md#not-ready-service). A running service can be not ready (the homeserver not answering yet) |
| `services[].health` | Docker's health status, or `null` for a service without a health check |
| `services[].image`, `version` | The image its container runs, and the version the image names (`null` when it names none) |
| `services[].since` | When it started (running) or stopped (stopped); `null` when not known |
| `services[].reason` | Why it is not ready, as the line `not ready (<service>): ...` says it; `null` when ready |
| `bridges` | Each bridge switched on (`BRIDGE_<NAME>=true`). `enabled`: eigenmatrix uses it (false while it is left out: `problem` says why, or while the secrets are locked); `state` and `ready` as for its service |
| `endpoints` | Each web service as the reverse proxy reaches it, with the HTTP status it answered (`"000"`: none). Left out while the secrets are locked |
| `sign_in` | How people sign in ([authentication.md](authentication.md)): `auth`, the setting `AUTH` (`synapse` or `mas`); `provider`, whether a sign-in provider is set (`OIDC_ISSUER`); `passwords`, whether a password signs in (`PASSWORDS`, or the way back in open); `emergency`, whether the way back in is open (`auth emergency on`) |
| `secrets` | `encrypted`: kept encrypted on disk ([security.md](security.md#secrets-kept-encrypted-on-disk)); `locked`: and not open, so the services cannot start; `saved`: the encrypted store holds what the folder in memory holds (false: a reboot would lose a change, `eigenmatrix secrets save` writes it; `null` when not encrypted or locked) |
| `backup` | The last backup made on this host: `last_at` and `last_kind` (`live` or `coordinated`), its age in whole days, `stale` (none yet, or at least `BACKUP_MAX_AGE_DAYS` old), whether it was encrypted, and whether the last one failed (`last_failed`, `failed_at`), plus separate `verify` (`last_at`, `mode` (`integrity` or `decrypt`), `archive`, `age_days`, `last_failed`, `failed_at`, `failed_reason`) and `drill` (`last_at`, `archive`, `age_days`, `status` (`ok` or `failed`), `last_failed`, `failed_at`, `failed_step`) objects from `DATA_DIR/backup.state` (`null` when unreadable). `backup` is `null` when `backup.last` cannot be read |
| `media` | Where the media is: `path` (MEDIA_DIR, or DATA_DIR's own folder), `separate` (MEDIA_DIR outside DATA_DIR), `present` (the folder is there) ([storage.md](storage.md)) |
| `file_systems` | Each file system DATA_DIR, MEDIA_DIR (outside DATA_DIR) and BACKUP_DIR are on, once: `roles` (which of them), `path`, where it is mounted, its size and what is free in bytes, and the share that is free (`null` when it cannot be told) ([storage.md](storage.md#free-space)) |

`status` cannot say whether an update is waiting without asking the
registries; `update --check` does that.

## doctor --json

Every check of `doctor`, in the order the text shows them.

    {
      "schema": 1,
      "tool_version": "1.0.0", "tool_commit": null,
      "ok": false,
      "exit_code": 1,
      "counts": {"ok": 31, "fail": 1, "hint": 3, "note": 2, "skip": 0},
      "checks": [
        {"section": "public", "id": "client-api", "state": "ok", "message": "client API answers"},
        {"section": "database", "id": "db-role", "subject": "synapse", "state": "ok", "message": "synapse logs in to its own database only, and may do nothing else on the server"},
        {"section": "backups", "id": "backup-last", "state": "hint", "message": "no backup has been made on this host yet: 'eigenmatrix backup', best on a schedule (docs/backups.md#on-a-schedule)"}
      ]
    }

| Member | Meaning |
|---|---|
| `ok` | No check failed; `exit_code` is then 0, else 1 |
| `counts` | How many checks have each state |
| `checks[].state` | `ok`; `fail` (counted as a failure); `hint` (likely a mistake, or a risk worth knowing); `note` (explains a result, or what could not be checked); `skip` (not checked, and why) |
| `checks[].id` | Which check it is: stable, in the table below. A check made once per thing (a database role, a swap device, a folder) has the same id each time, and names the thing in `subject`. An id with its `subject` appears at most once |
| `checks[].message` | The line `doctor` prints, with the lines that continue it, joined |

`doctor` asks through your public names, so it needs the internet, and
takes up to a minute.

On a server that is not set up yet, `doctor` checks what it can (the
public names, the custom files, backups, permissions, secrets, storage)
and lists each part that needs the running server as `skip`, with the id
`not-set-up` and the part in `subject`.

### The checks

| Section | Id | What it checks |
|---|---|---|
| `project` | `project-other-server` | Another server's containers run under this COMPOSE_PROJECT |
| `setup` | `not-set-up` | Not checked, as the server is not set up yet (subject: the section left out) |
| `public` | `client-api` | The client API answers at the homeserver's name |
| `public` | `federation-api` | The federation API answers (ENABLE_FEDERATION) |
| `public` | `server-lookup` | The server lookup file names the homeserver |
| `public` | `signing-keys` | The signing keys are published for the server name |
| `public` | `client-lookup` | The client lookup file names the homeserver |
| `public` | `web-client` | The web client's config.json loads (ENABLE_ELEMENT) |
| `relay` | `relay-public-address` | This network's public address could be confirmed (COTURN_EXTERNAL_IP=detect) |
| `relay` | `relay-address` | The relay runs and hands out the right public address |
| `relay` | `relay-dns` | The relay's name resolves |
| `relay` | `relay-dns-direct` | The relay's name points straight at this network |
| `relay` | `relay-udp` | The relay answers on UDP |
| `relay` | `relay-tcp` | The relay answers on TCP |
| `relay` | `relay-loopback` | What these checks rely on (a note) |
| `calls` | `calls-lookup` | The client lookup file names the call service |
| `calls` | `calls-authorisation` | The call authorisation service answers |
| `calls` | `calls-media-server` | The call media server answers |
| `calls` | `calls-offered` | The homeserver offers the call service |
| `calls` | `calls-dns` | CALLS_HOST resolves |
| `calls` | `calls-proxy-address` | CALLS_PROXY_ADDRESS is set (a note) |
| `calls` | `calls-media-tcp` | The media port accepts TCP at the announced address |
| `calls` | `calls-media-address` | The announced address is a public one |
| `calls` | `calls-media-loopback` | What the media port check relies on (a note) |
| `calls` | `calls-dns-direct` | CALLS_HOST and its certificate, where it points straight at this network |
| `calls` | `calls-media-address-changed` | The public address changed since the media server started |
| `calls` | `calls-media-udp` | Participants reached the media server over UDP (from its log) |
| `webhooks` | `webhooks-dns` | WEBHOOKS_HOST resolves |
| `webhooks` | `webhooks-service` | The webhook service answers |
| `webhooks` | `webhooks-route` | Webhook URLs reach the webhook service |
| `ecosystem` | `draupnir-service` | Draupnir moderation bot container is running and healthy |
| `ecosystem` | `sygnal-dns` | `SYGNAL_HOST` resolves |
| `ecosystem` | `sygnal-service` | Sygnal push gateway is healthy and exposes only `/_matrix/push/v1/notify` through `edge` |
| `ecosystem` | `ntfy-dns` | `NTFY_HOST` resolves |
| `ecosystem` | `ntfy-service` | ntfy UnifiedPush server is healthy and `/v1/health` answers through `edge` |
| `ecosystem` | `maubot-dns` | `MAUBOT_HOST` resolves |
| `ecosystem` | `maubot-service` | Maubot bot host is healthy and `/_matrix/maubot/v1/features` answers through `edge` |
| `ecosystem` | `forgejo-reachable` | Forgejo instance configured in `FORGEJO_URL` answers HTTP requests |
| `ecosystem` | `baibot-service` | Baibot AI chatbot container is running and healthy |
| `ecosystem` | `fetchery-bot-running` | Fetchery Matrix bot container is running |
| `ecosystem` | `fetchery-bot-health` | Fetchery Matrix bot health check (`/healthz`) is healthy |
| `ecosystem` | `music-bot-running` | Matrix Music Bot container is running and healthy |
| `ecosystem` | `music-bot-calls-dep` | Matrix Music Bot call backend (`ENABLE_CALLS=true`, `livekit`, and `lk-jwt`) is running |
| `workers` | `valkey-running` | The Valkey replication bus container runs and is healthy |
| `workers` | `valkey-ping` | Valkey answers authenticated `PING` with `PONG` |
| `workers` | `topology-drift` | Running Synapse worker containers and `DATA_DIR/.eigenmatrix-topology` match the configured topology |
| `workers` | `worker-running` | Each enabled Synapse worker container runs and is healthy (subject: the worker service name) |
| `workers` | `worker-restarts` | Restart count for each enabled Synapse worker container (`hint` at 3 or more restarts; subject: the worker service name) |
| `workers` | `worker-replication` | Synapse main and all enabled worker containers answer on HTTP replication port `9093` |
| `workers` | `edge-worker-routes` | Rendered `edge.conf` passes offline `nginx -t` and references only active Synapse worker containers |
| `redis` | `redis-dependency` | Effective Redis mode satisfies all enabled dependent components (`redis_required_by()`) |
| `redis` | `redis-external-reach` | External Redis passes container-network DNS, TCP, TLS, auth, version, non-cluster, DB, and Pub/Sub validation |
| `redis` | `redis-tls` | External Redis TLS status and expiry of configured `REDIS_TLS_CA` / `REDIS_TLS_CLIENT_CERT` certificates |
| `redis` | `redis-memory` | Redis memory usage (`used_memory` vs `maxmemory`) has headroom below 85% (note if `INFO` is ACL-restricted) |
| `clients` | `client-config` | An enabled additional web client serves its generated `config.json` referencing `MATRIX_SERVER_NAME` (subject: the client name) |
| `clients` | `client-commet-bundle` | The Commet Web static bundle under `DATA_DIR/clients/commet/current` is installed and matches the configured or release version |
| `sign-in` | `mas-running` | The sign-in service runs and is healthy (AUTH=mas) |
| `sign-in` | `mas-metadata` | The sign-in service publishes its metadata |
| `sign-in` | `mas-auth-metadata` | The homeserver names it |
| `sign-in` | `mas-login-route` | The login route on the homeserver's host reaches it |
| `sign-in` | `mas-session-routes` | The logout and refresh routes reach it |
| `sign-in` | `mas-provider` | The sign-in provider answers, under its exact issuer |
| `sign-in` | `mas-provider-secret` | The provider's client secret is set |
| `sign-in` | `mas-redirect-uri` | The redirect URI the provider needs (a note) |
| `sign-in` | `mas-applied` | AUTH=mas is applied |
| `sign-in` | `sign-in-auth-setting` | AUTH is set back while the server signs in through the sign-in service |
| `sign-in` | `auth-emergency` | Emergency sign-in (`auth emergency on`) is on: a hint, a failure once on for more than 24 hours |
| `sign-in` | `auth-element-x` | Element X cannot sign in: AUTH=synapse with PASSWORDS=false (a hint) |
| `sign-in` | `auth-discovery-insecure` | OIDC_DISCOVERY=insecure: the provider's metadata is not checked (a note) |
| `sign-in` | `auth-invite-codes-open` | AUTH=mas, OIDC_SIGNUP=existing: invite codes still open make accounts through the provider (a hint) |
| `sign-in` | `auth-accounts-unreachable` | AUTH=synapse with a provider: accounts with neither a password nor a link to it (a hint; subject: none, the names are in the message) |
| `sign-in` | `auth-provider` | AUTH=synapse: the provider answers from the homeserver's container, under its exact issuer (EXTRA_CA_FILE honoured) |
| `sign-in` | `auth-provider-secret` | AUTH=synapse: the provider's client secret is set |
| `sign-in` | `auth-redirect-uri` | AUTH=synapse: the redirect URI (and back-channel logout URI) the provider needs (a note) |
| `proxy-hop` | `proxy-hop-published` | Where the web ports are published, and whether plain HTTP crosses the network |
| `proxy-hop` | `proxy-locked` | Not checked while the secrets are locked |
| `proxy-hop` | `proxy-tls-made` | PROXY_TLS has a certificate |
| `proxy-hop` | `proxy-tls-ca` | The stack's certificate authority is valid |
| `proxy-hop` | `proxy-tls-cert` | The stack's certificate is valid |
| `proxy-hop` | `proxy-tls-names` | The certificate is for every name it needs |
| `proxy-hop` | `proxy-tls-names-setting` | PROXY_TLS_NAMES, for a proxy on another machine |
| `proxy-hop` | `proxy-port` | Each published port answers over verified HTTPS (subject: the service) |
| `proxy-hop` | `proxy-network-exists` | PROXY_NETWORK exists |
| `proxy-hop` | `proxy-network-edge` | The stack's edge is on it |
| `proxy-hop` | `proxy-network-names` | No other container holds the stack's names on it |
| `proxy-hop` | `proxy-network-others` | Another container (the proxy) is on it |
| `proxy-hop` | `proxy-network-probe` | A container could be run on it to check the names |
| `proxy-hop` | `proxy-network-reach` | Each service answers from another container on it (subject: the name) |
| `proxy-hop` | `proxy-container` | The reverse proxy's container (PROXY_CONTAINER) is on the network and runs |
| `proxy-hop` | `traefik-running` | Bundled Traefik v3 container is running and passes its ping healthcheck (`PROXY_MODE=bundled`) |
| `proxy-hop` | `traefik-acme` | Bundled Traefik v3 ACME certificate store (`proxy/traefik/acme/acme.json`) exists and holds certificate state |
| `proxy-hop` | `proxy-bundled-edge` | Each internal `edge` listener answers behind bundled Traefik v3 (subject: the service) |
| `front` | `front-admin-port` | The admin API is not reachable at the homeserver's port |
| `front` | `front-admin-public` | The admin API is not reachable through the public name |
| `front` | `front-client-address` | A client cannot choose the address the homeserver counts it under |
| `network` | `stack-network` | The stack's network exists, on NETWORK_SUBNET when that is set |
| `network` | `stack-network-route` | No route of this machine overlaps the stack's network (a hint for each one that does; subject: the route) |
| `url-previews` | `previews-proxy` | No proxy in the homeserver's environment (URL_PREVIEWS) |
| `url-previews` | `previews-networks` | The stack's networks are in the addresses never previewed from |
| `url-previews` | `previews-network-lookup` | A network could be looked up (subject: the network) |
| `custom` | `custom-folder` | custom/ holds only what it may |
| `custom` | `custom-file` | A custom file is in effect (subject: the file) |
| `custom` | `custom-file-warning` | A warning of the last merge of a custom file (subject: the file and the key it is about, as `custom/synapse.yaml presence`) |
| `custom` | `custom-assets` | custom/element-assets is served as it is |
| `custom` | `custom-none` | There is no custom file |
| `database` | `db-running` | The bundled database server runs |
| `database` | `db-roles-read` | Its roles could be read |
| `database` | `db-admin-password` | Its administrator has no password |
| `database` | `db-role` | A part's role and database (subject: the role) |
| `database` | `db-connections` | Projected PostgreSQL connections against live `max_connections` and `pg_stat_activity` (note when external `pg_stat_activity` is permission-restricted) |
| `database` | `db-passwords` | Why the passwords are not tried (a note) |
| `database` | `db-password` | A part's password logs in (subject: the role) |
| `database` | `db-tls` | An external server: whether the connections are encrypted (version and cipher), or a hint that they are not |
| `database` | `db-tls-name` | An external server not on a private network: a hint when `DB_SSLMODE` does not check the certificate's name |
| `database` | `db-ssl-ca` | An external server with `verify-ca` or `verify-full`: each authority of `DB_SSL_CA` (subject: the authority), or a hint that without it any authority of the system's list is trusted; with `AUTH=mas` and `verify-ca`, a hint that the sign-in service is not promised to check the name and trusts the public authorities too |
| `database` | `db-admin` | An external server's administrator (`DB_ADMIN_USER`) logs in and may make roles and databases |
| `database` | `db-admin-needed` | An external server's roles are all there: the administrator's credentials could be removed (a note) |
| `admin-access` | `admin-access` | eigenmatrix's admin access for the account commands |
| `double-puppet` | `double-puppet-account` | An account BRIDGE_DOUBLE_PUPPET_USERS names is a person's, active (in the sign-in service and the homeserver both), no server admin unless BRIDGE_DOUBLE_PUPPET_ADMINS=true, and the token acts as it; one it must not be for that the token still acts as fails STILL PUPPETABLE (subject: the account) |
| `double-puppet` | `double-puppet-excluded` | An account `user lock` or `user deactivate` took out of double puppeting is still named in BRIDGE_DOUBLE_PUPPET_USERS, and the homeserver refuses the token for it (a hint; subject: the account) |
| `double-puppet` | `double-puppet-still-accepted` | An account on the exclusion record that the homeserver still lets the token act as: STILL PUPPETABLE (subject: the account) |
| `double-puppet` | `double-puppet-missing` | An account BRIDGE_DOUBLE_PUPPET_USERS names that does not exist yet, so it is not loaded (a hint; subject: the account) |
| `double-puppet` | `double-puppet-check` | Why the accounts double puppeting is for were not checked (a note) |
| `bridge-encryption` | `bridge-encryption` | A switched-on bridge with encryption enabled has `allow: true` and `msc4190: true` in its config and `io.element.msc4190: true` in its registration (subject: the bridge name) |
| `bridge-encryption` | `bridge-encryption-check` | Why bridge encryption was not checked, such as locked secrets (a note) |
| `backups` | `backup-record` | The record of the backups can be read |
| `backups` | `backup-last-failed` | The last backup failed |
| `backups` | `backup-last` | The last backup, and its age against BACKUP_MAX_AGE_DAYS |
| `backups` | `backup-last-archive` | The archive of the last backup is still there |
| `backups` | `backup-state` | The record of backup verifications and restore drills (`DATA_DIR/backup.state`) can be read |
| `backups` | `backup-verify-failed` | The last backup verification failed |
| `backups` | `backup-verified` | The last backup verification (`integrity` or `decrypt`), and its age (hint when none or older than 30 days) |
| `backups` | `backup-drill-failed` | The last restore drill failed, with the step that failed |
| `backups` | `backup-drill` | The last restore drill, and its age (hint when none or older than 90 days) |
| `backups` | `backup-cut-short` | A coordinated backup was cut short and left services stopped |
| `backups` | `backup-encrypted` | Backups are encrypted (omitted when backup encryption was declined during `setup`) |
| `backups` | `backup-own-key` | Backups have a key of their own |
| `backups` | `backup-key-checked` | A key was shown to open a backup |
| `backups` | `backup-identity-place` | BACKUP_IDENTITY is not kept with what it protects |
| `backups` | `backup-identity-readable` | BACKUP_IDENTITY can be read |
| `backups` | `backup-plain-archives` | No readable archive is left in BACKUP_DIR |
| `permissions` | `perm-data-dir` | DATA_DIR and what is kept in it are as eigenmatrix sets them |
| `permissions` | `perm-service-files` | Nothing in the services' folders is refused |
| `permissions` | `perm-data-writable` | DATA_DIR, compose.yaml and versions.lock are not writable by every user |
| `permissions` | `perm-code` | Only their owner can change eigenmatrix, its checkout and the settings files |
| `permissions` | `perm-settings-readable` | Other users cannot read a settings file (subject: the file) |
| `permissions` | `perm-backup-dir` | Other users cannot change BACKUP_DIR |
| `permissions` | `perm-folders-above` | No folder above DATA_DIR, SECRETS_DIR or the checkout is writable by every user |
| `permissions` | `unraid-share-settings` | The share's settings could be read (Unraid; subject: the share) |
| `permissions` | `unraid-share-smb` | The share is not exported over SMB (subject: the share) |
| `permissions` | `unraid-share-nfs` | The share is not exported over NFS (subject: the share) |
| `selinux` | `selinux-label` | SELinux enforces and BIND_SELINUX_LABEL is off |
| `secrets` | `store-plain` | The secrets are kept encrypted |
| `secrets` | `store-plain-key` | A key is set for secrets that are not encrypted |
| `secrets` | `store-file-mode` | The encrypted store is the owner's alone |
| `secrets` | `store-readable-folder` | No folder of readable secrets is left beside the store |
| `secrets` | `store-identity-place` | SECRETS_IDENTITY is not kept with what it opens |
| `secrets` | `store-identity-readable` | SECRETS_IDENTITY can be read |
| `secrets` | `store-identity-backup` | The secrets' key is not also the backup key |
| `secrets` | `store-setting-readable` | A secret setting is in a readable settings file (subject: the setting) |
| `secrets` | `store-setting-leftover` | A file restore kept, or a commented-out line, holds a secret setting (subject: the file, a space, the setting) |
| `secrets` | `store-open` | The secrets are open, in memory that is not swapped |
| `secrets` | `store-saved` | The encrypted store holds what the folder in memory holds: nothing a reboot would lose (FAIL: `eigenmatrix secrets save`) |
| `secrets` | `secrets-folder` | The secrets folder exists |
| `secrets` | `secrets-folder-mode` | The secrets folder is its owner's alone |
| `secrets` | `secrets-folder-other` | Links or pipes a bridge made in its folder |
| `secrets` | `secrets-scan` | Why the files were not searched for secrets (a note) |
| `secrets` | `secrets-volumes` | No container has a Docker volume of its own |
| `secrets` | `secrets-in-files` | No file under DATA_DIR holds a secret |
| `secrets` | `secrets-in-inspect` | `docker inspect` shows no secret |
| `secrets` | `secrets-docker-access` | Who can still read the secrets (a note) |
| `secrets` | `secret-short` | A secret of your own (DB_ADMIN_PASSWORD, TURN_SHARED_SECRET, SMTP_PASSWORD and the like) is 12 characters or longer (subject: the setting) |
| `secrets` | `diagnose-leftover` | No staging folder of a stopped `diagnose` is left in DATA_DIR (subject: the folder) |
| `disk` | `disk-encrypted` | A folder is on encrypted storage (subject: DATA_DIR, MEDIA_DIR, SECRETS_DIR or BACKUP_DIR) |
| `disk` | `survives-reboot` | A folder survives a reboot (subject: as above) |
| `disk` | `survives-reboot-inside` | Nothing mounted inside one is in memory (subject: the mount) |
| `disk` | `disk-secrets-store` | The secrets are encrypted by eigenmatrix |
| `disk` | `disk-secrets-runtime` | The folder they are opened into is in memory |
| `disk` | `disk-same` | DATA_DIR and BACKUP_DIR are not on one disk |
| `disk` | `swap` | Swap is encrypted, in memory, or off (subject: the swap device or file) |
| `space` | `media-move-cut-short` | A move of the media was cut short (`eigenmatrix media move` finishes it) |
| `space` | `media-dir-missing` | MEDIA_DIR is there (its disk mounted) |
| `space` | `media-old-copy` | An old copy of the media a move left (a hint; subject: its folder) |
| `space` | `media-set-aside` | Media a restore set aside (a hint; subject: its folder) |
| `space` | `space-free` | The share of a file system's space that is free, against DISK_WARN_PERCENT and DISK_FAIL_PERCENT (subject: the folders on it: DATA_DIR, MEDIA_DIR, BACKUP_DIR, the scratch folders, Docker's root folder) |
| `space` | `space-inodes` | The same for its inodes, where it has a limit (only below DISK_WARN_PERCENT) |
| `email` | `email-image` | The Synapse image is recorded, which the check of the mail server runs in |
| `email` | `email-remote-docker` | Docker runs on this machine, which has the file of EXTRA_CA_FILE |
| `email` | `email-server` | The mail server answers as SMTP_TLS says, from the stack's network |
| `email` | `email-password` | SMTP_USER has its password in the secrets folder |
| `email` | `email-test` | How to send a test message (a note) |
| `extra-ca` | `extra-ca-cert` | An authority of EXTRA_CA_FILE is valid, and not about to expire (subject: the authority) |
| `extra-ca` | `extra-ca-bundle` | A container gets the authorities as the file is now (subject: the service) |
| `appdata-backup` | `appdata-method` | The Appdata Backup plugin's backup type (Unraid) |
| `appdata-backup` | `appdata-flash-hook` | Its pre-backup script with Flash only |
| `appdata-backup` | `appdata-containers` | It leaves this stack's containers alone |
| `appdata-backup` | `appdata-pre-backup` | Its pre-backup script runs 'eigenmatrix backup' |
| `appdata-backup` | `appdata-update` | Its update after backup (a note) |

## update --check --json

    {
      "schema": 1,
      "tool_version": "1.0.0", "tool_commit": null,
      "updates": 1,
      "complete": true,
      "exit_code": 10,
      "components": [
        {"name": "synapse", "current": "v1.166.0", "available": "v1.167.0", "update": true, "checked": true, "status": "update available"},
        {"name": "postgres", "current": "17-alpine", "available": "17-alpine", "update": false, "checked": true, "status": "up to date"}
      ],
      "tool": {"version": "1.0.0", "update": null}
    }

| Member | Meaning |
|---|---|
| `updates` | How many components `update` would change |
| `complete` | Every component that is looked up could be; false when a registry did not answer (its rate limit, say) |
| `components[].current`, `available` | The version recorded and the newest; `null` when not known, or for a component pinned by image |
| `components[].update` | `update` changes it. A component pinned to a version is never changed: `update` is false even when a newer one exists |
| `components[].checked` | Its newest release was looked up |
| `tool.update` | Always `null`: eigenmatrix does not look up its own releases (see [updating.md](updating.md)) |

## config plan --json

Also produced by `eigenmatrix up --plan --json`. Renders into a private
temporary directory and compares with the running stack without changing
anything on disk or in Docker.

    {
      "schema": 1,
      "tool_version": "1.0.0", "tool_commit": null,
      "ok": true,
      "exit_code": 0,
      "changes": true,
      "network_change": false,
      "services": [
        {"name": "postgres", "action": "unchanged", "reasons": [], "old_image": "postgres:17-alpine", "new_image": "postgres:17-alpine"},
        {"name": "synapse", "action": "restarts", "reasons": ["synapse/homeserver.yaml"], "old_image": "matrixdotorg/synapse:v1.166.0", "new_image": "matrixdotorg/synapse:v1.166.0"},
        {"name": "hookshot", "action": "creates", "reasons": [], "old_image": null, "new_image": "ghcr.io/matrix-org/matrix-hookshot:latest"}
      ],
      "files": [
        {"path": "compose.yaml", "status": "changed", "live_served": false},
        {"path": "synapse/homeserver.yaml", "status": "changed", "live_served": false},
        {"path": "wellknown/html/.well-known/matrix/client", "status": "changed", "live_served": true}
      ],
      "secrets_to_generate": ["hookshot"],
      "image_lookups": []
    }

| Member | Meaning |
|---|---|
| `changes` | `true` when any service, network or rendered file would change; `false` when the running stack already matches |
| `network_change` | `true` when the stack network would be recreated for `NETWORK_SUBNET` |
| `services[].name` | Compose service name (`postgres`, `synapse`, `element`, `wellknown`, `edge`, `hookshot`, `mas`, `bridge-<name>`, ...) |
| `services[].action` | One of `unchanged`, `restarts`, `updates`, `creates`, `removes` |
| `services[].reasons` | List of reasons for the action (changed config files, registrations, `bridge config`, `logging`, `ports`, `image`, `NETWORK_SUBNET`, ...) |
| `services[].old_image`, `new_image` | Current container image (`null` for `creates`) and planned image (`null` for `removes`) |
| `files[].path` | Rendered file path relative to `DATA_DIR` |
| `files[].status` | One of `added`, `changed`, `removed` |
| `files[].live_served` | `true` for files served without restarting a container (`wellknown/html/.well-known/matrix/*`, `element/custom/*`) |
| `secrets_to_generate` | Services whose secrets `up` would generate |
| `image_lookups` | Unpinned, unrecorded components (`component`, `reference`) that `up` would look up |
| `diffs` | Included when `--diff` is also passed: list of `path`, `status` and redacted unified `diff` |

## version --json

Works with or without `config.env`. Reads `release.json` and peeks at
`DATA_DIR/.eigenmatrix-version` if readable.

    {
      "schema": 1,
      "version": "1.0.0",
      "commit": "1a2b3c4",
      "config_schema": 1,
      "state_schema": 1,
      "backup_format": 1,
      "min_upgrade_from": "1.0.0",
      "supported_postgres_majors": [17, 18],
      "installed_version": "1.0.0"
    }

## upgrade-check --json

Read-only compatibility check comparing `release.json` against
`DATA_DIR/.eigenmatrix-version`, schema levels and `POSTGRES_MAJOR`.

    {
      "schema": 1,
      "tool_version": "1.0.0", "tool_commit": null,
      "compatible": true,
      "status": "current",
      "exit_code": 0,
      "current_release": {
        "version": "1.0.0",
        "config_schema": 1,
        "state_schema": 1,
        "backup_format": 1,
        "min_upgrade_from": "1.0.0",
        "supported_postgres_majors": [17, 18]
      },
      "installed": {
        "version": "1.0.0",
        "config_schema": 1,
        "state_schema": 1,
        "backup_format": 1,
        "postgres_major": "17",
        "synapse_version": "v1.166.0",
        "updated_at": "2026-12-07T00:30:00Z"
      },
      "min_upgrade_from": "1.0.0",
      "checks": [
        {"id": "release-metadata", "state": "ok", "message": "release 1.0.0 (...)"}
      ],
      "remediation": null
    }

| Member | Meaning |
|---|---|
| `compatible` | `true` when safe to run or upgrade, `false` on downgrade, unsupported schema, unsupported PostgreSQL major, or malformed stamp |
| `status` | One of `fresh`, `unstamped`, `current`, `upgrade`, `downgrade`, `incompatible`, `invalid` |
| `installed` | Parsed contents of `DATA_DIR/.eigenmatrix-version`, or `null` when absent |
| `checks` | Ordered list of `{id, state, message}` compatibility checks |
| `remediation` | Recommended next step, or `null` when none is required |

## update --plan --json

Read-only pre-update impact report. Never modifies `versions.lock`, pulls
images, takes a backup or restarts containers.

    {
      "schema": 1,
      "tool_version": "1.0.0", "tool_commit": null,
      "exit_code": 0,
      "upgrade_compatible": true,
      "will_update": true,
      "updates_count": 1,
      "complete": true,
      "components": [
        {
          "name": "coturn",
          "current": "4.19.1",
          "target": "4.19.2",
          "update_available": true,
          "source": "components.lock (release 1.0.0)",
          "affected_services": ["coturn"],
          "rollback_safety": "safe",
          "note": "update available"
        }
      ],
      "affected_services": ["coturn"],
      "coordinated_backup_stops": ["synapse"],
      "downtime": {
        "expected": true,
        "reason": "Pre-update coordinated backup stops synapse before recreating coturn. Pass --no-backup to skip the backup (not recommended for database-backed services).",
        "backup_stops_services": true,
        "services_stopped": ["synapse", "coturn"]
      }
    }

| Member | Meaning |
|---|---|
| `upgrade_compatible` | Result of `upgrade-check` for the current stack |
| `will_update` | `true` when at least one unpinned component would update |
| `updates_count` | Number of components that would update |
| `components[].rollback_safety` | `warn-forward-db` for `synapse`, `mas` and `bridge-*`; `safe` for stateless services |
| `affected_services` | Deduplicated list of compose services that would be recreated |
| `coordinated_backup_stops` | Exact services stopped during the pre-update coordinated backup |
| `downtime` | Whether service downtime is expected, why, whether the coordinated backup stops services, and the deduplicated list of stopped services |

## Exit codes

| Command | 0 | 1 | 3 | 10 |
|---|---|---|---|---|
| `status`, `status --json` | every service is ready | it could not look (not set up, a refusal) | a service is not ready | |
| `doctor`, `doctor --json` | no check failed | a check failed, or it could not look | | |
| `version`, `version --json` | version printed | invalid option, or missing/corrupt `release.json` | | |
| `upgrade-check`, `upgrade-check --json` | compatible (`fresh`, `unstamped`, `current`, `upgrade`) | downgrade, incompatible, invalid stamp, or symlink refusal | | |
| `update --check` (`--json`) | always, unless it could not run (1) | | | |
| `update --check --exit-code` (`--json`) | everything is on the newest release | a lookup failed, and no update is waiting | | an update is waiting |
| `update --plan`, `update --plan --json` | plan succeeded | validation error, missing manifest, or refusal | | |
| `config plan`, `up --plan` (`--json`) | plan succeeded (with or without changes) | validation error, uninitialized server, or locked secrets | | |

The other commands' exit codes are in
[reference.md](reference.md#commands).

## Examples

A check every five minutes by cron, which mails what it prints (cron mails
the output of a job that prints something):

    */5 * * * * /opt/eigenmatrix/eigenmatrix status --json >/tmp/eigenmatrix-status.json 2>&1 || echo "matrix: not ready, see /tmp/eigenmatrix-status.json"

The same as a systemd service and timer, whose failure shows in
`systemctl --failed` and the journal:

    # /etc/systemd/system/eigenmatrix-check.service
    [Unit]
    Description=Is the Matrix server ready?

    [Service]
    Type=oneshot
    ExecStart=/opt/eigenmatrix/eigenmatrix status --json

    # /etc/systemd/system/eigenmatrix-check.timer
    [Unit]
    Description=Is the Matrix server ready, every five minutes

    [Timer]
    OnBootSec=5min
    OnUnitActiveSec=5min

    [Install]
    WantedBy=timers.target

    systemctl enable --now eigenmatrix-check.timer

A push monitor (Uptime Kuma's "Push" type, Healthchecks and the like)
gets a request when the server is ready and a failure with the reason
when not. `status --json` is enough: its exit code says ready or not, and
the services that are not ready are in the document. This script needs
nothing but `curl` and the shell:

    #!/bin/sh
    # every few minutes from cron or a systemd timer
    PUSH=https://uptime.example.com/api/push/abcdef
    if out="$(/opt/eigenmatrix/eigenmatrix status --json 2>/dev/null)"; then
      curl -fsS -m 10 "$PUSH?status=up&msg=ready" >/dev/null
    else
      rc=$?
      bad="$(printf '%s\n' "$out" | sed -n 's/.*{"name": "\([^"]*\)", "state": "[a-z]*", "ready": false.*/\1/p' | paste -sd, -)"
      curl -fsS -m 10 -G "$PUSH" --data-urlencode status=down \
        --data-urlencode "msg=exit $rc; not ready: ${bad:-see status}" >/dev/null
    fi

Each service of `services` is on a line of its own, as above, so `sed`
can pick the ones that are not ready; with `jq` the same is
`jq -r '.services[] | select(.ready | not) | .name'`.

A daily look for updates, from cron, that prints only when one is waiting:
(`update --check` holds the lock that commands changing the server hold,
so it waits while one of them, a backup say, runs.)


    0 6 * * * /opt/eigenmatrix/eigenmatrix update --check --exit-code >/dev/null 2>&1; [ $? -ne 10 ] || echo "matrix: an update is waiting: eigenmatrix update --check"

Leave `doctor` out of a check that runs every few minutes: it asks
through your public names and takes up to a minute. Once a day is enough,
and its failures are often a matter of DNS or the reverse proxy rather
than the server.
