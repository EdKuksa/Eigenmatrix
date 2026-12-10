# Scaling Synapse with workers

> **Engine note:** Worker topologies and Redis/Valkey replication apply only to
> `HOMESERVER=synapse`. Rust engines (`HOMESERVER=tuwunel` and
> `HOMESERVER=continuwuity`) are multi-threaded single-process servers and do
> not use worker pools ([homeserver.md](homeserver.md#choosing-a-homeserver-engine)).

By default, Eigenmatrix runs Synapse as a single monolith container
(`SYNAPSE_TOPOLOGY=standard`) with no Redis replication bus and minimal memory
overhead. When a single-host server grows to handle busy concurrent clients,
large federated rooms, high media volume, or heavy bridge traffic, you can scale
Synapse across up to 16 specialized worker processes backed by either a managed
Valkey container or an external Redis/Valkey server.

All topology and Redis settings live in `config.env` and require zero changes to
your external reverse proxy ([reverse-proxy.md](reverse-proxy.md)).

## Architecture and worker roles

```text
Internet (HTTPS 443)
   |
Your reverse proxy
   |
edge (fail-closed NGINX gateway, validated with `nginx -t` before apply)
   |-- client /sync, reads, keys, devices -----> synapse-worker-* or synapse-client-* (:8083)
   |-- inbound federation & remote keys -------> synapse-federation-reader-* (:8084)
   |-- room event writes (MurmurHash2 room ID)-> synapse-event-persister-* (:8086)
   |-- /_matrix/*/media/* (MAX_UPLOAD_SIZE) ---> synapse-media-worker (:8085) <== MEDIA_DIR (rw)
   |-- other endpoints & /_synapse/client/ ----> synapse (main, :8008)
   |-- /_synapse/admin/ -----------------------> blocked externally (404); internal-only on main
   '-- edge:18008 (internal stacks/bots) ------> media worker + main

Internal stack network (<COMPOSE_PROJECT>_default):
   synapse (main) <=== HTTP replication (:9093, worker_replication_secret) ===> all workers
   synapse + workers <=== Redis Pub/Sub (:6379) ===> valkey (managed) or external Redis
   synapse + workers <=== PostgreSQL (:5432) ======> postgres (bundled or external)
```

Synapse supports 8 distinct worker roles in Eigenmatrix (`topologies.json`), up
to a combined ceiling of 16 worker containers:

| Role | Setting (`custom`) | Count | Synapse app | Listener | Routing affinity | Est. RAM / CPU | Responsibility |
|---|---|---|---|---|---|---|---|
| `generic` | `SYNAPSE_WORKERS` | `0`–`8` | `synapse.app.generic_worker` | `8083` | `request` | ~320 MiB / 0.5 | Combined client `/sync`, client reads, inbound federation, and fallback duties (mutually exclusive with `client`) |
| `client` | `SYNAPSE_CLIENT_WORKERS` | `0`–`8` | `synapse.app.generic_worker` | `8083` | `request` | ~300 MiB / 0.5 | Dedicated client `/sync`, reads, filters, devices, and E2EE key endpoints (mutually exclusive with `generic`) |
| `federation_reader` | `SYNAPSE_FEDERATION_READERS` | `0`–`4` | `synapse.app.generic_worker` | `8084` | `request` | ~320 MiB / 0.5 | Dedicated inbound federation transactions and remote server key queries |
| `federation_sender` | `SYNAPSE_FEDERATION_SENDERS` | `0`–`4` | `synapse.app.generic_worker` | `9093` | `sharded` | ~256 MiB / 0.4 | Sharded outbound federation delivery and remote backoff queues (`SYNAPSE_FEDERATION_SENDER=true` selects 1) |
| `event_persister` | `SYNAPSE_EVENT_PERSISTERS` | `0`–`4` | `synapse.app.generic_worker` | `8086` | `room_id` | ~384 MiB / 0.75 | Event DAG persistence (`events`, `receipts`, `device_lists`, `thread_subscriptions`) |
| `media` | `SYNAPSE_MEDIA_WORKER` | `0`–`1` | `synapse.app.media_repository` | `8085` | `path` | ~384 MiB / 0.5 | Media uploads, downloads, thumbnailing, and URL previews with exclusive read-write access to `MEDIA_DIR` |
| `appservice` | `SYNAPSE_APPSERVICE_WORKER` | `0`–`1` | `synapse.app.generic_worker` | `9093` | `none` | ~224 MiB / 0.3 | Isolates application service transaction delivery for bridges and bots |
| `background` | `SYNAPSE_BACKGROUND_WORKER` | `0`–`1` | `synapse.app.generic_worker` | `9093` | `none` | ~256 MiB / 0.4 | Background tasks, pushers, user directory, and single-writer ephemeral streams |

### Internal `edge` routing and pre-apply gate

`edge` splits worker-capable traffic inside `<COMPOSE_PROJECT>_default`, so your
external reverse proxy keeps forwarding `https://matrix.example.com/` to `edge`
on `SYNAPSE_PORT` (`8008`) without modification:

- **Client and federation pools:** When multiple `generic`/`client` workers
  (`:8083`) or `federation_reader` workers (`:8084`) are active, `edge`
  distributes requests evenly with NGINX `split_clients "$request_id"`.
- **Room-ID MurmurHash2 affinity:** When `SYNAPSE_EVENT_PERSISTERS` is `2` or
  higher, `edge` extracts the room ID from `/_matrix/client/(r0|v3)/rooms/<room_id>`
  and hashes it deterministically via NGINX `split_clients` (MurmurHash2) so all
  event writes for the same room hit the same `event_persister` (`:8086`),
  minimizing lock contention across sharded writers.
- **Media routing and internal `edge:18008`:** When `SYNAPSE_MEDIA_WORKER=true`,
  `edge` sends `/_matrix/media/`, `/_matrix/client/v1/media/`, and
  `/_matrix/federation/v1/media/` to `synapse-media-worker:8085` (enforcing
  `MAX_UPLOAD_SIZE` before proxying). Internal bridges and ecosystem bots
  automatically switch their internal homeserver URL to `http://edge:18008` so
  media uploads and downloads continue working transparently.
- **Pre-apply `nginx -t` gate:** Before writing `DATA_DIR/edge/edge.conf`,
  Eigenmatrix validates the candidate configuration offline (`--network none`)
  with `nginx -t` inside `NGINX_IMAGE`. `eigenmatrix doctor` repeats this
  offline validation and verifies that `edge.conf` references only active
  worker containers (`edge-worker-routes`).

### Stream writers and HTTP replication

- **Single-writer vs multi-writer `stream_writers`:**
  - Multi-writer streams (`events`, `receipts`, `device_lists`,
    `thread_subscriptions`) are assigned to `event_persister_1..N` whenever
    event persisters are active, and `edge.conf` routes room writes, read
    receipts, read markers, and thread subscriptions to those persisters with
    room-ID affinity.
  - Replication-forwarded ephemeral streams (`account_data`, `presence`) are
    offloaded to `background_worker` when a background worker is enabled on
    `client`, `balanced`, `high-throughput`, or `offload` mode. Streams whose
    client/admin HTTP writes must hit the stream writer directly (`to_device`,
    `typing`, `push_rules`, `quarantined_media_changes`, and `receipts` when no
    event persister is active) remain on Synapse main so direct client and admin
    API requests never fail with `AssertionError`.
  - Control offloading behavior with `SYNAPSE_STREAM_WRITERS_MODE` (`auto`
    derives from the topology, `main` keeps all stream writers on main, and
    `offload` offloads all eligible writers).
- **Internal replication port `9093`:** Main `synapse` and every worker expose
  HTTP replication on internal port `9093` listed in `instance_map`,
  authenticated with `worker_replication_secret_path: /run/secrets/worker_replication_secret`
  (`SYNAPSE_WORKER_SECRET`).
- **Optional container limits:** Bound container resources per host with
  `SYNAPSE_MAIN_MEM_LIMIT` (`256m`–`64g`), `SYNAPSE_WORKER_MEM_LIMIT`
  (`256m`–`32g`), and `SYNAPSE_WORKER_CPUS` (`0.25`–`32`).

## Built-in topology presets

Eigenmatrix ships 9 topology presets defined in `topologies.json` (tracked via
`SYNAPSE_TOPOLOGY` and pinned to a registry revision with
`SYNAPSE_TOPOLOGY_REVISION`):

| Preset | Worker breakdown | Total workers | Est. RAM | Est. CPU | Default `cp_max` (Synapse PG conns) | Redis required | Best-fit workload |
|---|---|---:|---|---|---|---|---|
| `standard` | None (monolith) | 0 | 0.5–1.5 GiB | 1 core | `10` (~10) | No | Personal, family, and small private servers |
| `lightweight` | 1× `generic` | 1 | 1.0–2.0 GiB | 2 cores | `10` (~20) | Yes | Small 2–4 GiB hosts seeing `/sync` stutter from background jobs or light federation |
| `client` | 2× `client`, 1× `background` | 3 | 1.8–3.5 GiB | 4 cores | `10` (~40) | Yes | Active local user bases with many concurrent desktop and mobile devices |
| `federation` | 2× `federation_reader`, 2× `federation_sender`, 1× `event_persister` | 5 | 2.5–5.0 GiB | 4 cores | `8` (~48) | Yes | Heavily federated servers, including personal servers in large public rooms |
| `media` | 1× `client`, 1× `media`, 1× `background` | 3 | 1.8–4.0 GiB | 4 cores | `10` (~40) | Yes | Photo, video, voice note, and URL-preview heavy servers |
| `bridge` | 1× `client`, 1× `event_persister`, 1× `media`, 1× `appservice` | 4 | 2.2–4.5 GiB | 4 cores | `10` (~50) | Yes | Multi-bridge servers with history backfill and high bridged-room volume |
| `balanced` | 2× `generic`, 1× `federation_sender`, 1× `event_persister`, 1× `media`, 1× `background` | 6 | 3.0–6.0 GiB | 6 cores | `8` (~56) | Yes | Growing communities with mixed local clients, federation, media, and bridges |
| `high-throughput` | 3× `client`, 2× `federation_reader`, 2× `federation_sender`, 2× `event_persister`, 1× `media`, 1× `appservice`, 1× `background` | 12 | 6.0–12.0 GiB | 8 cores | `7` (~91) | Yes | High-concurrency single-host deployments with large federated rooms and sustained write bursts |
| `custom` | Operator-defined per-role counts (`0`–`16` total) | 0–16 | 0.5–12.0+ GiB | 2+ cores | `auto` (`10`/`8`/`7`) | When workers > 0 | Targeted bottleneck tuning or reusable named topologies (`custom:<name>`) |

## Topology CLI reference

Manage and inspect topologies from the CLI, or in the TUI from Tab `2 Config`
-> **Scaling & Topology** and Setup Step 8 (`8. Bots & Scaling`; press `s` to
switch to Scaling, Topology & Redis; [tui.md](tui.md)):

| Command | What it does |
|---|---|
| `./eigenmatrix topology list [--json]` | Lists all 9 built-in presets (with worker counts, RAM/CPU/PG estimates, and Redis requirements) plus any saved custom topologies in `DATA_DIR/topologies/` |
| `./eigenmatrix topology recommend [options] [--json]` | Inspects host hardware (respecting cgroup v1/v2 CPU quotas and memory limits in containers/VMs) and workload flags to recommend a preset with reasoning and warnings |
| `./eigenmatrix topology status [--json]` | Compares configured topology (`config.env`) against the running stack (`DATA_DIR/.eigenmatrix-topology`), flags topology drift, and reports live per-worker health, Redis status, and PostgreSQL connections |
| `./eigenmatrix topology details [--json]` | Prints redacted derived architecture details: active roles, `stream_writers`, worker duties, `edge` route summary, Redis mode, and PostgreSQL connection budget |
| `./eigenmatrix topology set <target> [options] [--dry-run]` | Validates and writes topology settings into `config.env` (`--dry-run` previews the exact diff and projected PG connections without modifying `config.env`) |
| `./eigenmatrix topology save-custom <name>` | Saves the current custom role layout into `DATA_DIR/topologies/<name>.json` so you can select it later as `SYNAPSE_TOPOLOGY=custom:<name>` |
| `./eigenmatrix topology delete-custom <name>` | Deletes a saved custom topology from `DATA_DIR/topologies/<name>.json` (refuses if active in `config.env`) |

### `topology recommend` workload flags

```bash
./eigenmatrix topology recommend \
  --users 50 \
  --active-users 20 \
  --devices-per-user 3 \
  --federation heavy \
  --large-rooms true \
  --bridges few \
  --bridge-backfill false \
  --media moderate \
  --preference balanced
```

Accepted flag values:

- `--users N`, `--active-users N`, `--devices-per-user N`: positive integer estimates
- `--federation none|light|moderate|heavy`, `--large-rooms true|false`
- `--bridges none|few|many`, `--bridge-backfill true|false`
- `--media low|moderate|heavy`
- `--preference efficiency|balanced|performance`
- `--json`: machine-readable `schema: 1` output

### `topology set` flags

`topology set <preset|custom|custom:<name>>` accepts `--dry-run` plus:

- Per-role flags (only when `<target>` is `custom`): `--generic N`,
  `--client N`, `--fed-reader N`, `--fed-sender N`, `--event-persister N`,
  `--media true|false`, `--appservice true|false`, `--background true|false`
- Shared tuning flags: `--redis auto|disabled|managed|external`,
  `--mem-limit SIZE` (or `-`), `--main-mem-limit SIZE` (or `-`),
  `--cpus N` (or `-`), `--cp-max N|auto`,
  `--stream-writers auto|main|offload`

Switching to a built-in preset clears explicit per-role overrides in `config.env`
and records `SYNAPSE_TOPOLOGY_REVISION`. After `topology set`, review the impact
with `./eigenmatrix config plan --diff` and apply with `./eigenmatrix up`.

## Managed Valkey vs external Redis

Synapse workers require a Redis-compatible Pub/Sub replication bus. Control how
Eigenmatrix provides it with `REDIS_MODE`:

- `REDIS_MODE=auto` (default): runs the managed Valkey container when workers
  are enabled, and keeps Redis disabled on monolithic `standard`.
- `REDIS_MODE=managed`: runs the bundled Valkey container.
- `REDIS_MODE=external`: connects Synapse and workers to your own external
  Redis (6.0+) or Valkey (7.2+) server.
- `REDIS_MODE=disabled`: disables Redis (refused if workers are enabled).
- `REDIS_EXPLICIT=true`: keeps managed or external Redis configured even when
  no enabled component requires it.

### Managed Valkey (`REDIS_MODE=managed`)

Eigenmatrix runs the digest-pinned `valkey/valkey:8-alpine` image
(`VALKEY_IMAGE` overrides it) inside `<COMPOSE_PROJECT>_default` on port `6379`
with `requirepass` (`SECRETS_DIR/valkey_password` and `SECRETS_DIR/valkey.conf`,
zero inline secrets) and `maxmemory-policy noeviction`.

| Setting | Default | Purpose |
|---|---|---|
| `VALKEY_MAXMEMORY` | `256m` | Memory cap for the managed Valkey container (`64m` to `8g`) |
| `VALKEY_PERSISTENCE` | `none` | `none` (in-memory only), `rdb` (periodic snapshots), or `aof` (append-only file) |
| `VALKEY_IMAGE` | pinned `valkey/valkey:8-alpine` | Optional full container image override |

- **Backups and restores:** When `VALKEY_PERSISTENCE` is `rdb` or `aof`, Valkey
  stores data in `DATA_DIR/valkey/`, which `eigenmatrix backup` archives and
  `eigenmatrix restore` restores ([recovery.md](recovery.md)).
- **Data retention and cleanup:** Switching from managed Valkey to `external`
  or `disabled` stops and removes the `valkey` container while preserving
  `DATA_DIR/valkey/` on disk so nothing is lost accidentally. When you do not
  need the retained files, remove them explicitly with:

```bash
./eigenmatrix redis purge-data          # interactive confirmation
./eigenmatrix redis purge-data --yes    # non-interactive
```

### External Redis or Valkey (`REDIS_MODE=external`)

To use an existing Redis (6.0+) or Valkey (7.2+) instance, set
`REDIS_MODE=external` and `REDIS_HOST` in `config.env`, and store credentials
in `SECRETS_DIR` via `eigenmatrix secrets set`:

| Setting / Secret | Default | Purpose |
|---|---|---|
| `REDIS_HOST` | — | Hostname or IP reachable from containers (required for `external`) |
| `REDIS_PORT` | `6379` | TCP port of the external Redis/Valkey server |
| `REDIS_USERNAME` | — | Optional Redis 6+ ACL username (requires `REDIS_PASSWORD`) |
| `REDIS_PASSWORD` (secret) | — | Stored via `./eigenmatrix secrets set REDIS_PASSWORD` (never written in `config.env`) |
| `REDIS_DB` | `0` | Logical database index (`0` to `15`) |
| `REDIS_TLS` | `auto` | `auto` (`false` on private networks, `true` on public hosts), `true`, or `false` (private networks only) |
| `REDIS_TLS_CA` | — | Path to PEM CA certificate for verifying the server certificate |
| `REDIS_TLS_CLIENT_CERT` | — | Path to PEM client certificate for mutual TLS (requires `REDIS_TLS_CLIENT_KEY`) |
| `REDIS_TLS_CLIENT_KEY` (secret) | — | PEM client private key stored via `./eigenmatrix secrets set REDIS_TLS_CLIENT_KEY` |
| `REDIS_NETWORK` | — | Existing external Docker bridge/overlay network to reach a local external Redis container |

Important requirements and safeguards for external Redis:

- **Strict TLS verification:** When TLS is enabled, Eigenmatrix enforces TLS
  1.2+ with strict certificate and hostname (SAN) verification. Unencrypted
  connections (`REDIS_TLS=false`) to public IP addresses are refused after DNS
  resolution.
- **External Docker network isolation:** `REDIS_NETWORK` attaches Synapse and
  workers to an existing bridge or overlay Docker network (Eigenmatrix never
  creates or deletes it). When `URL_PREVIEWS=true`, Eigenmatrix automatically
  adds `REDIS_NETWORK`'s subnet to Synapse's `url_preview_ip_range_blacklist`
  ([networking.md](networking.md)).
- **Standalone instances only (no Cluster or Sentinel):** Synapse's worker
  replication bus does not support Redis Cluster or Redis Sentinel failover.
  `eigenmatrix redis check` fails closed if the server reports
  `cluster_enabled:1`. Point `REDIS_HOST` to a standalone Redis 6.0+ or Valkey
  7.2+ instance.
- **Shared-instance channel prefix:** Synapse namespaces its Pub/Sub channels
  under `MATRIX_SERVER_NAME`. Multiple servers sharing one standalone instance
  remain isolated as long as each has a distinct `MATRIX_SERVER_NAME`.
- **Minimum Redis 6+ ACL permissions:** The ACL user needs `AUTH`, `PING`,
  `SELECT` (when `REDIS_DB` > 0), and `SUBSCRIBE`, `UNSUBSCRIBE`, `PUBLISH` on
  channels `<MATRIX_SERVER_NAME>` and `<MATRIX_SERVER_NAME>/*`. Denying `INFO`
  in the ACL is non-fatal: `redis check` and `doctor` record a note and skip
  version/memory inspection while still verifying Pub/Sub round-trip delivery.
- **Non-mutation guarantee:** Eigenmatrix never flushes, restarts, reconfigures,
  or deletes keys on an external Redis server. The `redis check` Pub/Sub probe
  writes zero keys.

### Checking Redis and atomic bus cutover

```bash
./eigenmatrix redis check [--json]
./eigenmatrix redis status [--json]
```

- `eigenmatrix redis check` launches an ephemeral, hardened probe inside
  `SYNAPSE_IMAGE` on the container network to test DNS, TCP, TLS, AUTH/PING
  latency, version, standalone (non-cluster) mode, `SELECT`, and an end-to-end
  two-connection Pub/Sub round-trip on `<MATRIX_SERVER_NAME>/__eigenmatrix_probe_*`.
- `eigenmatrix up` runs this check fail-closed as a pre-flight gate before
  mutating live configs or containers whenever `REDIS_MODE=external` is active
  with workers.
- **Atomic cutover (`managed <-> external`):** Whenever the effective Redis mode
  or endpoint changes compared to `DATA_DIR/.eigenmatrix-topology`,
  `eigenmatrix up` stops main `synapse` and all active workers before recreating
  them on the new bus so no split-brain replication occurs.

## PostgreSQL connection budgeting and scaling ceiling

Every Synapse process (main plus each worker) maintains its own PostgreSQL
connection pool bounded by `SYNAPSE_DB_CP_MIN` (default `5`) and
`SYNAPSE_DB_CP_MAX`:

- `SYNAPSE_DB_CP_MAX=auto` (default) scales automatically by worker count:
  `10` for 0–4 workers, `8` for 5–8 workers, and `7` for 9 or more workers.
  You can also set an explicit integer (`1` to `50`).
- Eigenmatrix computes the projected PostgreSQL connection budget as:
  `cp_max * (1 + workers) + (10 if AUTH=mas) + (10 if ENABLE_MAUBOT) + (5 * db_bridges) + 25 reserve`.
- **Bundled PostgreSQL (`DATABASE=bundled`):** When workers are enabled (or the
  projected budget exceeds 100), Eigenmatrix automatically sets PostgreSQL
  `max_connections` to `max(200 + 30 * workers, projected_budget + 40)`.
- **External PostgreSQL (`DATABASE=external`):** Eigenmatrix never modifies an
  external PostgreSQL server. `eigenmatrix doctor` runs a read-only
  `db-connections` check comparing `SHOW max_connections` (and `pg_stat_activity`
  when permitted) against the projected budget and fails or hints when headroom
  is insufficient ([database.md](database.md)).
- **Single-host scaling ceiling:** Adding workers helps only while host CPU
  cores, RAM, and PostgreSQL IOPS have headroom. Beyond roughly 8–12 workers on
  one host, PostgreSQL CPU/IOPS, `max_connections`, and Redis Pub/Sub fan-out
  become the bottleneck, and over-sharding on modest hardware increases tail
  latency via context-switching and memory pressure. Eigenmatrix enforces a
  ceiling of 16 workers and intentionally does not manage multi-host clusters
  ([support.md](support.md#scope-and-limitations)).

## Security model, operations, and backups

- **Internal network only:** `valkey` and all worker containers attach only to
  `<COMPOSE_PROJECT>_default` (plus `REDIS_NETWORK` when external Redis uses a
  local Docker network). None publish host ports or attach to `PROXY_NETWORK`.
- **No inline secrets:** `SECRETS_DIR/valkey.conf` (containing the Valkey
  password from `SECRETS_DIR/valkey_password`) is mounted read-only into
  `valkey` at `/etc/valkey/valkey.conf`. `SECRETS_DIR/synapse_worker_secret`
  and external Redis credentials (`SECRETS_DIR/redis_password`,
  `SECRETS_DIR/redis_tls_client_key`, plus staged `REDIS_TLS_CA` and
  `REDIS_TLS_CLIENT_CERT` PEMs under `DATA_DIR/ca/`) are mounted read-only
  under `/run/secrets/` (`worker_replication_secret`, `redis_password`,
  `redis_ca.crt`, `redis_client.crt`, `redis_client.key`). Zero secrets appear
  in `compose.yaml`, `homeserver.yaml`, `DATA_DIR/workers/*.yaml`, or
  `docker inspect`.
- **Hardened containers:** `valkey` and every worker run as `RUN_UID:RUN_GID`
  with `read_only: true`, `cap_drop: ALL`, and `no-new-privileges:true`
  ([security.md](security.md#what-each-container-may-do)). Non-media workers
  never mount `MEDIA_DIR`; only `synapse-media-worker` mounts it read-write.
- **Secret rotation:** Rotate internal replication secrets in place with
  `./eigenmatrix secrets renew valkey_password` or
  `./eigenmatrix secrets renew synapse_worker_secret`.
- **Health checks and planning:** `eigenmatrix status`, `topology status`, and
  `doctor` verify every active worker, `edge-worker-routes`, `topology-drift`,
  `db-connections`, `valkey-running`/`valkey-ping`, or
  `redis-external-reach`/`redis-tls`/`redis-memory`
  ([monitoring.md](monitoring.md#the-checks)). `config plan` and `update --plan`
  predict worker and Valkey restarts before applying changes.
- **Coordinated backups:** `eigenmatrix backup --coordinated` stops all active
  workers before `synapse` (and restarts them after `synapse` is healthy) so
  PostgreSQL dumps, media archives, and optional Valkey RDB/AOF snapshots stay
  consistent.

## Workload recipes

Each recipe below is valid `config.env` syntax or a ready-to-run CLI workflow.
Apply configuration edits with `./eigenmatrix config plan --diff` followed by
`./eigenmatrix up`.

### 1. Selecting a built-in preset

Pick any preset from the [Built-in topology presets](#built-in-topology-presets)
table (`standard`, `lightweight`, `client`, `federation`, `media`, `bridge`,
`balanced`, or `high-throughput`), keep `REDIS_MODE=auto`, and optionally add
per-container memory or CPU limits:

```env
SYNAPSE_TOPOLOGY=balanced
REDIS_MODE=auto
SYNAPSE_MAIN_MEM_LIMIT=2g
SYNAPSE_WORKER_MEM_LIMIT=1g
SYNAPSE_WORKER_CPUS=1.5
```

### 2. Named custom topology (`custom:<name>`)

Build a tailored role mix, preview it, save it to
`DATA_DIR/topologies/homelab-fed.json`, and apply it:

```bash
./eigenmatrix topology set custom \
  --client 1 --fed-reader 2 --fed-sender 1 --event-persister 1 \
  --media true --background true --dry-run

./eigenmatrix topology set custom \
  --client 1 --fed-reader 2 --fed-sender 1 --event-persister 1 \
  --media true --background true

./eigenmatrix topology save-custom homelab-fed
./eigenmatrix topology set custom:homelab-fed
./eigenmatrix up
```

### 3. Managed Valkey with RDB persistence

Keep the bundled Valkey replication bus with an explicit 512 MiB memory cap and
RDB snapshots stored in `DATA_DIR/valkey/` (included in backups):

```env
SYNAPSE_TOPOLOGY=balanced
REDIS_MODE=managed
VALKEY_PERSISTENCE=rdb
VALKEY_MAXMEMORY=512m
```

### 4. External TLS + ACL Redis

Connect Synapse workers to an external standalone Redis 6+ or Valkey 7.2+
server over verified TLS with an ACL user:

```env
SYNAPSE_TOPOLOGY=balanced
REDIS_MODE=external
REDIS_HOST=redis.internal.example.com
REDIS_PORT=6379
REDIS_USERNAME=synapse-matrix
REDIS_DB=0
REDIS_TLS=true
REDIS_TLS_CA=/etc/ssl/certs/internal-ca.pem
```

Store the password in `SECRETS_DIR`, verify connectivity from the container
network, and apply:

```bash
./eigenmatrix secrets set REDIS_PASSWORD
./eigenmatrix redis check
./eigenmatrix up
```

### 5. Scaling workers up, down, or returning to monolith (`standard`)

Switch cleanly between presets or return to the single-process monolith at any
time without database migration or data loss:

```bash
# Preview returning to monolith
./eigenmatrix topology set standard --dry-run

# Apply in config.env and reconcile containers
./eigenmatrix topology set standard
./eigenmatrix config plan --diff
./eigenmatrix up

# Optional: remove retained DATA_DIR/valkey/ if RDB/AOF persistence was used
./eigenmatrix redis purge-data --yes
```

`eigenmatrix up` removes `valkey` and stale worker containers via
`--remove-orphans`, cleans up `DATA_DIR/workers/`, `SECRETS_DIR/valkey.conf`,
and worker scratch folders, removes the `redis:` and `instance_map:` blocks from
`homeserver.yaml`, and restores `edge` to route directly to main `synapse`.
