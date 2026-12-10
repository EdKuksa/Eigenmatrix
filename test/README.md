# Tests

Automated integration tests running the real `eigenmatrix` against real
containers on spare ports inside an isolated scratch directory, plus six
offline static self-checks and two manifest/reference generators.

    test/run.sh                 # all 79 scenarios across 44 groups in parallel
    test/run.sh 4               # one scenario, by number ...
    test/run.sh bridge-list 7   # ... or by name; several are fine
    test/run.sh --area settings # all scenarios in an area (comma-separated for several)
    test/run.sh --quick         # fixed 10-scenario smoke set (~10 minutes)
    test/run.sh --list          # canonical live catalog of all 79 scenarios and areas
    test/run.sh --areas         # all 14 areas with their scenarios
    test/run.sh --groups        # all 44 execution groups and stack names
    test/run.sh --jobs 2        # at most 2 groups at a time
    test/run.sh --sequential    # one group at a time (--jobs 1), for smaller hosts
    test/run.sh --keep          # leave a failed scenario's stack up for inspection
    test/run.sh --skip-lookups  # omit the versions scenario (Docker Hub lookups)
    test/run.sh --no-skips      # fail if any scenario or sub-check is skipped
    test/run.sh --clean         # remove leftovers from an earlier --keep run

Each assertion prints one line (`ok` or `FAIL` with expected vs found). The
run prints a per-scenario summary sorted by duration plus any skips
([Skips](#skips)), exits non-zero on failure, and names failed scenarios ready
to rerun. Output from every `eigenmatrix` call and scenario is saved under
`MXT_SCRATCH/logs/` (preserved with `--keep`).

### Static checks and generators (no Docker required)

| Script | What it checks or generates |
|---|---|
| `test/check-settings.sh` | Verifies all 392 settings across `SETTINGS_TABLE`, `eigenmatrix`, `config.example.env`, `integrations.example.env`, docs, `docs/reference.md`, `release.json`, `components.lock`, and `topologies.json` |
| `test/check-links.sh` | Verifies every relative Markdown link and `#anchor`, every `docs/` path referenced in scripts/examples, and all 15 `docs/bridges/<name>.md` pages |
| `test/check-recipes.sh` | Validates all reverse-proxy `<!-- recipe: ... -->` blocks and tested image tags in `docs/reverse-proxy.md` (`--print <id>` extracts blocks for `proxy-*` scenarios) |
| `test/check-bounds.sh` | Verifies container capability and tmpfs bounds match across `SERVICE_BOUNDS` (`eigenmatrix`), `MXT_BOUNDS` (`test/lib.sh`), and `docs/security.md` |
| `test/check-doctor-ids.sh` | Verifies every `doctor` check uses `ck` with a unique kebab-case ID matching the table in `docs/monitoring.md` |
| `test/check-tui.sh` | Verifies `bin/eigenmatrix-tui-linux-{amd64,arm64}` match `bin/SHA256SUMS`, TUI guide settings exist in `SETTINGS_TABLE`, and runs `go vet` / `go test` when Go is installed |
| `test/make-reference.sh` | Generates `docs/reference.md` from `eigenmatrix help`, `SETTINGS_TABLE`, and `setting_value_ok` |
| `test/make-manifest.sh` | Resolves component image digests and prints or writes (`--write`) `components.lock` |

## Which tests to run for a change

Every scenario belongs to one or more of the 14 areas (`SCENARIO_AREAS` in
`test/scenarios.sh`; inspect with `test/run.sh --areas`). During development,
run the offline static checks, `--quick` (`QUICK_SCENARIOS`: `fresh-install`,
`accounts`, `idempotent-up`, `unknown-bridge`, `restart-rules`,
`placeholder-guard`, `settings-check`, `settings-names`, `lock-wait`, `tui`),
and the areas covering your change.

Before a release, run the full 79-scenario suite with `--no-skips` and run
`test/distro.sh` across the distribution matrix
([Other distributions](#other-distributions)). On Unraid, no single filesystem
satisfies both `two-servers` (needs `/mnt/user` FUSE dual-view) and
`unraid-backup` (needs `chattr` immutable support), so run the full suite with
`MXT_SCRATCH` on `/mnt/user` and rerun `unraid-backup` with `MXT_SCRATCH` on a
native filesystem that supports `chattr`.

| What changed | Run |
|---|---|
| `up`, rendering, `config plan`, restart rules, locks, file modes, folders, `doctor` | `--area core` |
| Account commands, invites, `user offboard`, `admin-ops` (rooms/reports/media/federation) | `--area accounts` (plus `mas` when touching `AUTH=mas`) |
| Bridges (all 15), `integrations.env`, bridge encryption, `bridge health` | `--area bridges` |
| `versions`, `update`, `rollback`, `upgrade-check`, `release.json`, `components.lock` | `--area versions` |
| `backup`, `backup verify [--drill]`, `restore`, backup keys | `--area backup` |
| Secrets folder, encrypted store, `secrets set`/`move`/`renew`, leak checks | `--area secrets` |
| Matrix Authentication Service (`AUTH=mas`, `mas` commands, direct OIDC) | `--area mas` |
| Reverse proxies (`PROXY_NETWORK`, `PROXY_TLS`, `PROXY_CONTAINER`, `docs/reverse-proxy.md`) | `--area proxy` (`test/check-recipes.sh` offline) |
| Calls (LiveKit, `lk-jwt`, coturn) | `--area calls` |
| Webhooks (`matrix-hookshot`, native GitHub/GitLab/Jira) | `--area webhooks` |
| Extra web clients (all 8 clients, `client` CLI, Commet bundle) | `multi-clients` (or `--area core,proxy,settings`) |
| Ecosystem services (Draupnir, Sygnal, ntfy, Maubot, Baibot) | `ecosystem-services` (or `--area core,secrets,backup,proxy`) |
| First-party bots (`fetchery-bot`, `music-bot`) | `first-party-bots` (or `--area core,secrets,calls,backup,proxy`) |
| Synapse workers, topology presets, Valkey, external Redis | `synapse-workers topology-presets external-redis` |
| TUI (`tui/`, `bin/`, `settings --json`, `config state --json`) | `tui` (`test/check-tui.sh` offline) |
| Unraid Appdata Backup hook or boot script | `--area unraid` |
| `boot`, locked secrets after reboot, missing `DATA_DIR` | `--area boot` |
| `SETTINGS_TABLE` (392 settings), examples, docs, bounds, `doctor` IDs | `--area settings` (plus all 6 `test/check-*.sh` offline) |
| Multiple servers (`COMPOSE_PROJECT`, `--take-over`) | `--area two-servers` |
| Test harness (`test/run.sh`, `test/lib.sh`) | `--quick`, plus any touched scenarios |
| Several of the above | `--area a,b,...` |

Every scenario must declare valid areas in `SCENARIO_AREAS`; `test/run.sh`
refuses to start if a scenario has no area or an unknown one.

## Skips

A scenario that cannot run on the host (for example, it needs root or Docker
Hub rate-limits lookups) returns `77` (`SKIP_RC`) with `SKIP_REASON`. A
scenario that skips only part of its checks calls `skip_part "<reason>"` and
continues. Skips are listed at the end and exit `0` unless `--no-skips` (or
`MXT_NO_SKIPS=1`) is set, which turns any skip into a failure. Scenarios
omitted explicitly (`--skip-lookups`) are listed as left out, not skipped.

## What it needs

- **Linux** with Docker Engine 25+ and the `docker compose` plugin.
- **Bash 5.1 or newer** for `test/run.sh` (uses `wait -p`; `eigenmatrix` itself
  is tested on Bash 4.4 via `test/distro.sh`).
- **Tools:** `curl`, `openssl`, `jq`, `git`, `python3` (used by local test
  fixtures and JSON assertions); root plus util-linux `script`, `findmnt`, and
  `mountpoint` for tmpfs/mount scenarios (`secrets-encrypt`, `secrets-restore`,
  `boot-locked`, `media-dir`).
- **Disk and images:** every stack pins its images from `components.lock` (see
  `MXT_*` variables below). A full 79-scenario run pulls Synapse, MAS,
  PostgreSQL, nginx, LiveKit, `lk-jwt`, coturn (two tags), Valkey, 8 web
  clients, 9 bridge images (WhatsApp, Signal, Telegram, Discord, iMessage,
  Google Voice, Heisenbridge IRC, Steam, Postmoogle Email), Hookshot, 7
  ecosystem services (Draupnir, Sygnal, ntfy, Maubot, Baibot, Fetchery Bot,
  Matrix Music Bot), 3 reverse proxies (nginx, Caddy, Nginx Proxy Manager ~1.3
  GB), and a mock OIDC provider — plan for roughly 10–15 GB of local image cache
  for the full suite (far less for `--quick` or individual areas). Missing
  images are pulled once and reused across runs.
- **330 free TCP ports** (`MXT_PORT_SPAN=330`, `MXT_PORT_BASE` to
  `MXT_PORT_BASE + 329`). Every stack and helper has dedicated offsets
  (`stack_ports`, `stack_extra_ports` in `test/lib.sh`); `test/run.sh` checks
  for collisions and busy ports before starting. Keep the range below
  `net.ipv4.ip_local_port_range` (usually `32768–60999`) so ephemeral outbound
  connections do not collide with Docker publishes.
- **Persistent scratch filesystem:** place `MXT_SCRATCH` on a real disk
  (for example `/var/tmp/...`), not a tmpfs `/tmp`, because `doctor` checks
  that `DATA_DIR` is not in memory. `MXT_SCRATCH` must not exist yet.

### Registry requests

With images already pulled, a full run makes four Docker Hub lookup requests
(all in `versions`, which checks remaining quota first and reports
`SKIP (rate limited)` if fewer than four remain), plus a few lookups to
`dock.mau.dev` and `ghcr.io` (`update-rollback`). `registry-limit` uses a local
stand-in (`test/fake-registry.py`) and touches no remote registry. Use
`--skip-lookups` (`MXT_SKIP_LOOKUPS=1`) to omit `versions`, or
`MXT_SKIP_PULL_CHECK=1` if authenticated with Docker Hub. Encryption tests
fetch the pinned `age` binary (~15 MB) once into `.tools/`.

## Groups and parallel runs

Scenarios run in **44 groups** (`MXT_GROUPS` and `GROUP_SCENARIOS` in
`test/scenarios.sh`; inspect with `test/run.sh --groups`). Each group runs in
its own process and scratch folder (`MXT_SCRATCH/<group>`) with reset shell
state between scenarios; scenarios within a group share a stack where safe.
Groups share only the host, local Docker images, and two per-run helper
containers started on demand (`<prefix>-extpg` external PostgreSQL and
`<prefix>-oidc` mock OIDC provider).

| Group | Stacks | Scenarios | Focus |
|---|---|---|---|
| `encsec` | `encsec` | 28, 29 | Encrypted secrets store, crash safety, reboot, restore, Unraid hook |
| `main` | `main`, `unknown` | 1–8, 11, 12, 59 | Shared core stack: install, accounts, bridges, restart rules, registration, access |
| `dbroles` | `dbroles` | 50 | Per-service PostgreSQL role isolation and tampering recovery |
| `brfiles` | `brfiles` | 46 | Bridge files in `SECRETS_DIR`, encrypted store, simulated reboot |
| `masmig` | `masmig` | 36 | `AUTH=synapse` to `AUTH=mas` migration, failure recovery, revert |
| `masauth` | `masauth`, `masnew` | 32, 33, 34 | `AUTH=mas` stack: routes, backup/restore (plain/live/encrypted/new host), update |
| `proxy` | `nonroot`, `pxdef`, `pxnet`, `pxnet2`, `pxtls`, `pxmas` | 24, 39–42 | Non-root user, `PROXY_NETWORK`, `PROXY_TLS`, `PROXY_MAS` on shared proxy net |
| `svcdir` | `svcdir` | 26 | Symlink and foreign-ownership traps inside service-writable folders |
| `secset` | `secset` | 47 | `secrets set`/`unset`, secret settings across external DB and restore |
| `perm` | `perm` | 23, 27 | File/dir mode tightening across umasks and zero-secret-leak scans |
| `masusers` | `masusers` | 35 | `AUTH=mas` user/invite/admin CLI and password-off flows |
| `encbak` | `encbak` | 25 | Encrypted backups (`age`), tamper detection, key rotation, restore |
| `masenc` | `masenc` | 37 | MAS migration on external PostgreSQL with encrypted secrets |
| `ext` | `ext`, `extown`, `exttls` | 13, 64 | External PostgreSQL (admin, non-admin `db sql`, TLS verification & rotation) |
| `abhook` | `abhook` | 22, 31 | Unraid Appdata Backup hook (`chattr`), MAS switch guard |
| `twosrv` | `twosrv` | 38 | Second server on same `COMPOSE_PROJECT`, port guards, `--take-over` |
| `misdisk` | `misdisk` | 57 | Missing/empty/swapped `DATA_DIR` guards and key recovery |
| `pxctr` | `pxctr`, `pxctr2` | 43 | `PROXY_CONTAINER` dedicated network lifecycle |
| `bootlk` | `bootlk` | 45 | `eigenmatrix boot` and Unraid boot script with locked encrypted secrets (root) |
| `light` | `guard`, `callscfg`, `hookscfg`, `callsdoc`, `ratelim`, `relayaddr`, `settings`, `mascfg`, `storage`, `lockw`, `hostchk`, `tuichk` | 14–21, 30, 44, 48, 56, 70 | Fast validation, config guards, fake-registry, storage/host mocks, `flock`, TUI |
| `lookups` | `lookups` | 9, 10 | **Exclusive:** live registry lookups (`versions`) and TURN `update`/`rollback` |
| `callsreg` | `callsreg` | 49 | LiveKit + `lk-jwt` + Hookshot + bridge registration and routes |
| `pxreal` | `pxreal` | 51, 52, 53 | Live reverse-proxy recipe tests against nginx, Caddy, and Nginx Proxy Manager |
| `custom` | `custom`, `customtab` | 54 | `custom/synapse.yaml`, `custom/element.json`, `custom/bridges/*.yaml` merge & rules |
| `email` | `email`, `emailmas` | 55 | Outbound SMTP (`email test`, Synapse & MAS) with local `smtp-sink.py` |
| `mout` | `mout` | 58 | Machine-readable `--json` output, redaction, and `diagnose` archive hygiene |
| `ssodir` | `ssodir` | 61 | Direct Synapse OIDC SSO (`AUTH=synapse`) and migration to `AUTH=mas` |
| `mediadir` | `mediadir` | 62 | Separate `MEDIA_DIR`, `media move`, tmpfs space guards (root) |
| `stknet` | `stknet` | 63 | Stack network subnet allocation and conflict detection |
| `bdrill` | `bdrill` | 65 | `backup verify` and `backup verify --drill` against good and corrupt archives |
| `secren` | `secren`, `secrenmas`, `secrenext` | 66 | `secrets renew` across Synapse, MAS, and external PostgreSQL stacks |
| `cfgplan` | `cfgplan` | 67 | Read-only `config plan` / `up --plan` (`--diff`, `--json`) accuracy |
| `offboard` | `offboard`, `offboardmas` | 68 | `user offboard` across Synapse and MAS with bridges and double puppeting |
| `brenc` | `brenc` | 60 | Managed bridge E2BE (`msc4190`), switch-off confirmation, MAS check, backup |
| `setupchk` | `setupchk` | 69 | Non-interactive `setup`, `preflight`, volatile `DATA_DIR` refusal |
| `upcompat` | `upcompat` | 71 | `version --json`, `release.json`, `.eigenmatrix-version`, `upgrade-check`, `update --plan` |
| `mclients` | `mclients` | 72 | All 8 web clients simultaneously, `client` CLI, Commet SHA-256 bundle/rollback |
| `newbr` | `newbr` | 73 | Google Voice, Heisenbridge IRC, Steam, Postmoogle Email, native Hookshot, `bridge health` |
| `ecosvc` | `ecosvc` | 74 | Draupnir, Sygnal, ntfy, Maubot + Forgejo OAuth, Baibot: bounds, DB, backup, `doctor` |
| `admops` | `admops` | 75 | `status --stats`, suspend, devices/logout, rooms, reports, media quarantine, federation |
| `synwrk` | `synwrk` | 76 | Opt-in Synapse worker scaling, Valkey auth, `edge` splitting, coordinated backup, scale-down |
| `topo` | `topo` | 77 | Topology presets, workload recommender, custom topologies, room-ID routing |
| `extredis` | `extredis` | 78 | External TLS+ACL Redis preflight, deployment, managed/external migration |
| `fpbots` | `fpbots` | 79 | First-party `fetchery-bot` and `music-bot`: isolation, auto-provisioning, bounds, backup |

`lookups` is marked in `GROUP_EXCLUSIVE` and runs alone after all other groups
because its lookups can update floating tags used elsewhere. Running a single
scenario (`test/run.sh no-secret-leaks`) automatically brings up any stack or
prerequisite it depends on (`secrets-restore` pulls in `secrets-encrypt`;
`integrations-file` pulls in `bridge-list`).

### Options

- `--jobs N` (`MXT_JOBS=N`): run at most `N` groups concurrently. Default: one
  group per 2 CPUs and per 2 GiB of `MemAvailable`, capped at 8
  (`MXT_CPUS_PER_JOB`, `MXT_MB_PER_JOB`, `MXT_JOBS_MAX`).
- `--sequential` (`--jobs 1`): run one group at a time, streaming output live
  in group order (`--groups`).

Parallel runs buffer each scenario's output until completion so group logs
never interleave (a `-> [n] name started` line marks start). Logs live in
`MXT_SCRATCH/logs/<number>-<name>.log` and `MXT_SCRATCH/logs/<group>/`. Ctrl-C
or `SIGTERM` stops all groups and cleans up everything the run created.

### What a parallel run needs

- **Memory:** each active group uses roughly 500–800 MB (a full stack with
  optional services uses ~600 MB; worker/multi-client stacks use more). The
  default job calculation budgets 2 GiB per group (`MXT_MB_PER_JOB`).
- **Docker networks:** every stack and helper network receives a deterministic
  `/27` subnet inside `MXT_NET_BASE` (`10.200.0.0/13`, via `mxt_subnet` in
  `test/lib.sh`) derived from its port offset, so parallel runs do not exhaust
  Docker's default address pools. Only `stack-network` and `proxy-container`
  draw from Docker's default pools. `test/run.sh` refuses to start if
  `MXT_NET_BASE` overlaps an existing Docker network or host route.
- **Ports and CPUs:** 330 ports (`MXT_PORT_SPAN=330`) regardless of `--jobs`,
  and ~2 CPUs per concurrent group during container startup.

## Scenarios

Run `./test/run.sh --list` for the canonical live catalog of all **79
scenarios**, `./test/run.sh --areas` for the **14 areas**, and
`./test/run.sh --groups` for the **44 groups**. The table below summarizes
coverage by subsystem:

| Subsystem | Scenarios (count) | What is verified |
|---|---|---|
| Core, setup, CLI, storage & TUI | `1` `fresh-install`, `4` `idempotent-up`, `11` `restart-rules`, `14` `placeholder-guard`, `24` `non-root`, `26` `service-folders`, `38` `two-servers`, `44` `storage-report`, `48` `lock-wait`, `54` `custom-files`, `55` `email`, `56` `host-checks`, `57` `missing-disk`, `58` `machine-output`, `62` `media-dir`, `67` `config-plan`, `69` `setup-assistant`, `70` `tui` (18) | First install, idempotency, exact restart rules, `edge` internal route blocking, non-root execution, service-folder symlink traps, multi-stack collision guards, storage/host checks, `flock`, custom config merges, outbound SMTP, missing `DATA_DIR` guards, `--json` & `diagnose` hygiene, `MEDIA_DIR` moves, read-only `config plan`, `setup`/`preflight`, static TUI binary & guide checks |
| Settings & static checks | `20` `settings-check`, `21` `settings-names` (2) | Runs `check-settings.sh`, `check-links.sh`, `check-bounds.sh`, `check-doctor-ids.sh`, `check-recipes.sh`; verifies unknown setting names, wrong files, and invalid values are refused |
| Accounts, offboarding & admin ops | `2` `accounts`, `3` `user-admin`, `68` `user-offboard`, `75` `admin-ops` (4) | Account creation/login, invite codes, internal admin protection, `user offboard` (Synapse & MAS with double puppeting), `status --stats`, suspend/devices/logout, rooms, reports, media quarantine, federation, `troubleshoot` |
| Database | `13` `external-db`, `50` `db-roles`, `64` `external-db-tls` (3) | External PostgreSQL with and without admin (`db sql`), per-service least-privilege roles, TLS verification and CA rotation, password redaction from PG logs |
| Bridges & webhooks | `5` `bridge-list`, `6` `bridge-settings`, `7` `integrations-file`, `8` `unknown-bridge`, `12` `bridge-registration`, `16` `webhooks-config`, `46` `bridge-files`, `59` `bridge-access`, `60` `bridge-encryption`, `73` `new-bridges` (10) | Lifecycle and bounds for 9 running bridges (WhatsApp, Signal, Telegram, Discord, iMessage, Google Voice, IRC, Steam, Email), `integrations.env` validation, registration updates & `--reregister`, `SECRETS_DIR` file layout, access lists, double puppeting, E2BE (`msc4190`), native Hookshot GitHub/GitLab/Jira + `/bridge_oauth/`, `bridge health --json` |
| Secrets & boot | `23` `permissions`, `27` `no-secret-leaks`, `28` `secrets-encrypt`, `29` `secrets-restore`, `45` `boot-locked`, `47` `secret-settings`, `66` `secrets-renew` (7) | Strict modes across umasks, zero leaks in files/`docker inspect`/logs/cmdline, encrypted secrets in tmpfs (`age`), crash recovery, `boot` with locked store, `secrets set`/`unset`, `secrets renew` across Synapse/MAS/external DB |
| Backups & Unraid | `22` `unraid-backup`, `25` `encrypted-backup`, `65` `backup-drill` (3) | Plain and `age`-encrypted backups, tamper/corruption rejection, key rotation, isolated `backup verify --drill`, Unraid Appdata Backup hook and `chattr` checks |
| Authentication & MAS | `30` `mas-config`, `31` `mas-switch`, `32` `mas`, `33` `mas-restore`, `34` `mas-update`, `35` `mas-users`, `36` `mas-migrate`, `37` `mas-migrate-enc`, `61` `sso-direct` (9) | `AUTH=mas` config guards, OIDC sign-in and routes, MAS user/invite management, live/coordinated/encrypted backup & restore, MAS update/rollback, `mas migrate` + crash recovery + revert, direct Synapse OIDC SSO |
| Reverse proxies & networking | `39` `proxy-config`, `40` `proxy-network`, `41` `proxy-tls`, `42` `proxy-mas`, `43` `proxy-container`, `51` `proxy-nginx`, `52` `proxy-caddy`, `53` `proxy-npm`, `63` `stack-network` (9) | `PROXY_NETWORK`, `PROXY_TLS`, `PROXY_CONTAINER`, live recipe verification against real nginx, Caddy, and Nginx Proxy Manager containers, deterministic stack subnets |
| Calls & TURN | `15` `calls-config`, `17` `calls-doctor`, `19` `relay-address`, `49` `calls-registration` (4) | Call/TURN config validation, `doctor` announced-address check, `COTURN_EXTERNAL_IP=detect`, LiveKit + `lk-jwt` appservice registration and routes |
| Versions & upgrades | `9` `versions`, `10` `update-rollback`, `18` `registry-limit`, `71` `upgrade-compat` (4) | `versions.lock` pinning, live registry lookups, TURN `update` & `rollback`, rate-limit handling, `version --json`, `release.json`, `.eigenmatrix-version`, `upgrade-check`, `update --plan` |
| Web clients, ecosystem & bots | `72` `multi-clients`, `74` `ecosystem-services`, `79` `first-party-bots` (3) | All 8 web clients simultaneously + Commet static bundle/rollback; Draupnir, Sygnal, ntfy, Maubot + Forgejo OAuth, Baibot; `fetchery-bot` and `music-bot` (network isolation, bounds, backup/restore) |
| Workers, topologies & Redis | `76` `synapse-workers`, `77` `topology-presets`, `78` `external-redis` (3) | Opt-in Synapse worker scaling with Valkey auth, `edge` route & room-ID splitting, topology presets & recommender, external TLS+ACL Redis preflight & migration, clean scale-down to monolith |

## Other distributions

`test/distro.sh` runs `test/run.sh` inside clean distribution containers
against the host's Docker daemon (mounting the host's static `docker` and
`docker compose` binaries read-only):

    test/distro.sh                         # quick set across every distro in the table
    test/distro.sh debian12 alma9          # specific distributions
    test/distro.sh alma9 -- restart-rules  # specific scenarios
    test/distro.sh --build alpinegnu       # rebuild a test distro image
    test/distro.sh --list                  # show the distribution table

The table covers Debian 13 and 12, Ubuntu 26.04, 24.04, and 22.04, AlmaLinux
9, Fedora (`fedora:latest`), and Alpine 3.25 with GNU tools (`run`: `--quick`
passes), Alpine with `bash:4.4` (`run44`: `eigenmatrix` runs under Bash 4.4
while `test/run.sh` uses newer Bash), Alpine busybox and `bash:4.3` (`refused`:
`eigenmatrix` must refuse to start), and Debian 13 systemd (`verify`:
`systemd-analyze verify` on `contrib/systemd`). See
[docs/hosts.md](../docs/hosts.md).

Because each container has its own mount and network namespaces (reaching
stacks via Docker's bridge gateway in `MXT_BIND`), scenarios that inspect host
ports, filesystems, or tmpfs mounts (`DISTRO_REFUSED`: `non-root`,
`two-servers`, `storage-report`, `secrets-encrypt`, `secrets-restore`,
`mas-restore`, `mas-migrate-enc`, `proxy-tls`, `boot-locked`, `bridge-files`)
are refused by `test/distro.sh` and must be run directly with `test/run.sh`.

## Settings

All optional environment variables (`test/lib.sh` and `test/run.sh`):

| Variable | Default | Meaning |
|---|---|---|
| `MXT_PORT_BASE` | `28300` | First of the 330 TCP ports (`MXT_PORT_SPAN=330`) published by stacks and helpers; keep below `net.ipv4.ip_local_port_range` |
| `MXT_PREFIX` | `mxtest` | Compose project and helper container prefix (`<prefix>-main`, `<prefix>-extpg`, ...) |
| `MXT_UID`, `MXT_GID` | current user | `RUN_UID` and `RUN_GID` for test stacks (for example `99` and `100` on Unraid) |
| `MXT_SCRATCH` | `$TMPDIR/eigenmatrix-test` | Scratch directory (must not exist yet; use a persistent disk path such as `/var/tmp/...`, not tmpfs) |
| `MXT_DOMAIN` | `mx-test.internal` | Synthetic Matrix server name used in test stacks |
| `MXT_WAIT` | `120` | Seconds to wait for service health checks |
| `MXT_JOBS` | from CPUs and RAM | Concurrent group limit (same as `--jobs`) |
| `MXT_CPUS_PER_JOB`, `MXT_MB_PER_JOB`, `MXT_JOBS_MAX` | `2`, `2048`, `8` | Parameters for automatic `--jobs` sizing |
| `MXT_NET_BASE` | `10.200.0.0/13` | Private IPv4 CIDR (`/8`–`/19`) carved into `/27` subnets per stack port |
| `MXT_BIND` | `127.0.0.1` | `BIND_ADDRESS` for test stacks |
| `MXT_DISTRO` | empty | Set by `test/distro.sh` inside distro containers |
| `MXT_EXTPG_NAME`, `MXT_EXTPG_HOST`, `MXT_EXTPG_PORT`, `MXT_EXTPG_IMAGE` | `<prefix>-extpg`, bridge gateway, `+50`, `components.lock` | Throwaway external PostgreSQL helper container |
| `MXT_OIDC_IMAGE`, `MXT_OIDC_HOST` | `ghcr.io/navikt/mock-oauth2-server:7.0.2`, bridge gateway | Stand-in OIDC provider (`<prefix>-oidc` on `+37`) |
| `MXT_SYNAPSE_VERSION`, `MXT_ELEMENT_VERSION` | `components.lock` | Pinned Synapse and Element Web tags |
| `MXT_POSTGRES_IMAGE`, `MXT_NGINX_IMAGE`, `MXT_VALKEY_IMAGE` | `components.lock` | Pinned bundled PostgreSQL, nginx, and Valkey images |
| `MXT_COTURN_IMAGE`, `MXT_COTURN_OLD_TAG` | `components.lock`, `4.19.1` | TURN relay image and older tag for `update-rollback` |
| `MXT_MAS_IMAGE`, `MXT_MAS_OLD_TAG` | `components.lock`, `1.29.0` | MAS image and older tag for `mas-update` |
| `MXT_HOOKSHOT_IMAGE`, `MXT_LIVEKIT_IMAGE`, `MXT_LK_JWT_IMAGE` | `components.lock` | Pinned Hookshot, LiveKit, and `lk-jwt` images |
| `MXT_FETCHERY_BOT_IMAGE`, `MXT_MUSIC_BOT_IMAGE` | `components.lock` | Pinned first-party bot images (`first-party-bots`) |
| `MXT_BRIDGE_TAG` | empty (`components.lock`) | Optional tag override for mautrix bridge images |
| `MXT_RP_NGINX_IMAGE`, `MXT_RP_CADDY_IMAGE`, `MXT_RP_NPM_IMAGE` | `nginx:1.31.10-alpine`, `caddy:2.11.9-alpine`, `jc21/nginx-proxy-manager:2.17.1` | Reverse-proxy recipe test images (`proxy-nginx`, `proxy-caddy`, `proxy-npm`) |
| `MXT_SKIP_LOOKUPS`, `MXT_NO_SKIPS`, `MXT_SKIP_PULL_CHECK` | `0`, `0`, `0` | Omit `versions`, fail on any skip, or skip Docker Hub quota check |

Example isolated run:

    MXT_PORT_BASE=18300 MXT_PREFIX=mxc MXT_UID=1000 MXT_GID=1000 \
    MXT_SCRATCH=/var/tmp/mxc-test test/run.sh --quick

## What it touches

The suite touches only resources carrying its `MXT_PREFIX` labels and
`MXT_SCRATCH` directory (marked with `.eigenmatrix-test`, mode `711` so
`RUN_UID` can traverse into group subfolders): compose stacks, helper
containers (`<prefix>-extpg`, `<prefix>-oidc`, `<prefix>-fakereg`,
`<prefix>-proxy`, `<prefix>-rproxy`), test networks (`<prefix>-proxynet`,
`<prefix>-rpnet`, `<prefix>-ctrnet`, `mxt-netguest`), and tmpfs mounts at
`/run/eigenmatrix/<prefix>-<stack>`. It never runs `docker * prune` and never
removes images. Each group monitors `docker events` so `secret_scan` and
`persistent_scan` verify zero anonymous Docker volumes are created by stack or
`oneoff` containers. If leftovers remain from an interrupted run, `test/run.sh`
stops and directs you to run `test/run.sh --clean`.

## Writing "nothing changed" checks

- Wait with `wait_healthy` or `retry` before comparing state; never use fixed
  `sleep` calls.
- Compare container restarts with `start_times` (start timestamp and restart
  count per service).
- Compare managed files with `data_snapshot` and `check_unchanged` (which
  excludes service-owned runtime state such as `postgres/`,
  `synapse/media_store/`, `logs/`, `cache/`, `.cache/`, and `*.db*` / `*.log*`
  by rule; extend `data_snapshot` rather than adding ad-hoc exclusions).
- Keep groups isolated: any scenario touching global tags or machine-wide
  names belongs in `GROUP_EXCLUSIVE`. Restore shared stack settings even on
  early failure.

## Not covered

- **Live external internet checks:** real Matrix federation, public DNS and
  HTTPS checks in `doctor`, real email delivery across internet MX servers,
  and live WebRTC/TURN media traversal beyond container startup and IP
  detection.
- **Third-party bridge network logins:** 9 bridges (WhatsApp, Signal, Telegram,
  Discord, iMessage, Google Voice, Heisenbridge IRC, Steam, and Postmoogle
  Email) are started and verified in CI, while 6 mautrix bridgev2 bridges
  (Slack, Google Messages, Meta, Twitter/X, Bluesky, and LinkedIn) are verified
  for settings/validation without starting their containers. No bridge is
  logged in to a real remote network in CI, and iMessage runs without a Mac or
  BlueBubbles Server.
- **Interactive terminal prompts and real reboots:** TTY prompts (`backup-key
  create`, `secrets enable --save`, interactive `setup`), `--pq` age keys,
  real OS reboots with `contrib/systemd` or `contrib/unraid`, and kernels
  without `noswap`.
- **Database and migration edge cases:** Synapse schema-migration rollbacks or
  mid-upgrade crashes, real client apps (Element Web / Element X) completing
  browser OIDC sign-in against MAS, upstream OIDC providers with strict HTTPS
  discovery or back-channel logout, and `on_conflict` policies `set`/`replace`.
- **External reverse proxies and topologies:** a reverse proxy running on a
  separate host, overlay networks, HTTP/2 or HTTP/3 proxy tuning, Nginx Proxy
  Manager UI clicks, and third-party proxies without tested recipes (Traefik,
  SWAG, and Tailscale; see [docs/reverse-proxy.md](../docs/reverse-proxy.md)).
