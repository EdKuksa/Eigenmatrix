# Terminal interface (TUI)

Eigenmatrix includes a full-screen, keyboard-first terminal interface (TUI)
built on top of the `eigenmatrix` CLI. It guides first-time setup, multi-client
and bridge configuration with an inline **Details & Implications** pane, and
provides a 10-tab live Control Center for running servers.

The TUI ships as prebuilt static Linux binaries (`bin/eigenmatrix-tui-linux-amd64`
and `bin/eigenmatrix-tui-linux-arm64`) verified against `bin/SHA256SUMS`. It
requires no host compiler, runtime library, browser, or extra open ports.

![Eigenmatrix Guided Setup Wizard — Web Clients Studio](images/tui-setup.png)

## Ways to run Eigenmatrix

| Command | When to use it |
|---|---|
| `./eigenmatrix` (on a terminal) | Launches the TUI automatically; opens the **Setup Mode Chooser** (**Standard Quick Setup** vs **9-Step Advanced Setup**) when `config.env` does not exist yet, or the 10-tab Server Control Center when `config.env` exists |
| `./eigenmatrix tui` | Launches the TUI explicitly |
| `./eigenmatrix tui --build` | Compiles the TUI from `tui/` with Go 1.23+ into `.tools/eigenmatrix-tui-local` and launches it |
| `./eigenmatrix <command>` | Runs any CLI command directly without starting the TUI (`up`, `status`, `doctor`, `backup`, and so on) |
| `./eigenmatrix setup` | Headless line-by-line setup prompt for minimal terminals or scripted runs |

When stdin or stdout is not a terminal (piped commands, cron jobs, systemd
units, CI), `./eigenmatrix` with no arguments prints CLI usage and exits `0`.
Set `EIGENMATRIX_NO_TUI=1` to force CLI usage even on an interactive terminal.

## Standard (Quick) Setup vs Advanced Setup

When `config.env` does not exist yet, the TUI opens with a **Setup Mode Chooser**
so newcomers do not need to know Matrix internals up front:

### Standard Setup (Quick — 4 screens)

1. **Domain & Basics:** Enter `MATRIX_SERVER_NAME` (subdomains, durable
   `DATA_DIR`, and Unraid `99:100` vs Linux unprivileged `RUN_UID`/`RUN_GID` are
   auto-detected).
2. **Reverse Proxy:** Choose **Built-in Traefik v3** (`PROXY_MODE=bundled` with
   automatic Let's Encrypt HTTP-01 / TLS-ALPN-01 / DNS-01) or an **existing
   external proxy** (NPM, Caddy, nginx, Traefik — press `[r]` for a ready-to-paste
   Proxy Recipe).
3. **Engine Preference & Workload:** Pick **`Auto (Recommended)`** to let
   Eigenmatrix probe your CPU, RAM, disk, and OS and select the best engine and
   topology automatically — **or explicitly choose `Synapse`, `Tuwunel`, or
   `Continuwuity`** and still receive a full hardware-tuned auto-configuration
   for that server.
4. **Smart Recommendation & Launch:** Review measured hardware, recommended
   engine/topology, estimated RAM footprint, and plain-English reasoning. Press
   `Enter` to save & launch, `[e]` to switch engines and re-run auto-config
   live, `[r]` to inspect proxy recipes, or `[a]` to open **Advanced Setup**
   with every Standard answer preserved.

## Guided Setup Wizard (9 steps)

Advanced Setup walks through nine steps to create or edit `config.env` and
`integrations.env` while preserving comments, `LOCAL_*` variables, and redacted
secrets:

1. **Identity:** `MATRIX_SERVER_NAME` and `HOMESERVER` (`synapse`, `tuwunel`,
   or `continuwuity`, locked after first start), `MATRIX_HOMESERVER_HOST`, and
   `ENABLE_WELLKNOWN` ([homeserver.md](homeserver.md), [setup.md](setup.md)).
2. **Storage:** `DATA_DIR`, optional separate `MEDIA_DIR`, `BACKUP_DIR`,
   non-root `RUN_UID`/`RUN_GID`, and optional `age` backup encryption
   (`BACKUP_ENCRYPT_TO`; [backups.md](backups.md)).
3. **Proxy:** Compare built-in **Traefik v3** (`bundled`), localhost ports
   (`127.0.0.1`), a shared Docker network (`PROXY_NETWORK` / `PROXY_CONTAINER`),
   and a remote proxy over internal HTTPS (`PROXY_TLS`), with live forward
   targets and `[r]` **Proxy Recipe** modal for NPM, Caddy, nginx, and Traefik
   ([reverse-proxy.md](reverse-proxy.md)).
4. **Auth:** Choose built-in passwords, Synapse with OIDC, or the Matrix
   Authentication Service (`AUTH=mas`, gated to `HOMESERVER=synapse`), plus
   `REGISTRATION` and `ENABLE_FEDERATION`
   ([authentication.md](authentication.md)).
5. **Clients (Web Clients Studio):** Multi-select any combination of the 8 web
   clients (Element Web, Hydrogen, Cinny, Sable, SchildiChat Web, FluffyChat
   Web, Commet Web, WizardChat) with `Space`, edit any client's subdomain and
   port with `Enter`, and inspect live reverse-proxy targets with hostname and
   port collision detection ([clients.md](clients.md)).
6. **Calls:** Configure LiveKit MatrixRTC (`ENABLE_CALLS`), bundled `coturn`
   (`ENABLE_COTURN`), `matrix-hookshot` (`ENABLE_WEBHOOKS`), and native
   GitHub, GitLab, and Jira forge integrations with router and DNS reminders
   ([calls.md](calls.md), [turn.md](turn.md), [webhooks.md](webhooks.md)).
7. **Bridges (Bridges Studio):** Toggle any of the 15 bridges with capability
   badges (`[E2BE]`, `[Native-E2EE]`, `[No-E2BE]`, `[Double-Puppet]`,
   `[Relay]`, `[BlueBubbles]`, `[API-Key]`, `[Heisenbridge]`, `[Postmoogle]`).
   Press `Enter` on any bridge to configure access
   (`BRIDGE_<NAME>_USERS`), admins (`BRIDGE_<NAME>_ADMINS`), history backfill
   (`BRIDGE_<NAME>_HISTORY`), relay mode (`BRIDGE_<NAME>_RELAY`),
   end-to-bridge encryption (`BRIDGE_<NAME>_ENCRYPTION`), and bridge-specific
   settings. Press `G` (or `g`) for global bridge defaults (`BRIDGE_ADMIN`,
   `BRIDGE_ENCRYPTION`, `BRIDGE_DOUBLE_PUPPET`) with a live inheritance
   preview ([bridges/README.md](bridges/README.md)).
8. **Bots & Scaling:** Two sub-sections toggled with `s`:
   - **Bots, Push & AI (default view):** Enable Draupnir moderation, Sygnal
     push gateway, ntfy UnifiedPush, Maubot (plus non-webhook Forgejo OAuth),
     Baibot AI chatbot, Fetchery Matrix Bot, and Matrix Music Bot. When
     `ENABLE_CALLS` is off, pressing `6` in this sub-section jumps straight to
     Step 6 Calls so you can enable LiveKit for Matrix Music Bot
     ([ecosystem.md](ecosystem.md)).
   - **Scaling, Topology & Redis (press `s`):**
     - **Hardware Card & Workload Profile (`w` / `A`):** Detects host CPU/RAM
       (respecting cgroup limits); press `w` to toggle the workload profile
       panel and compute a topology recommendation, and `A` to apply it.
     - **9-Preset Selector & Advanced Editor (`a`):** Pick any of the 9
       built-in topologies (`standard`, `lightweight`, `client`, `federation`,
       `media`, `bridge`, `balanced`, `high-throughput`, `custom`) or press `a`
       for per-role worker counts and resource limits ([workers.md](workers.md)).
     - **Managed Valkey vs External Redis (`t`):** Configure managed Valkey
       persistence/memory or external Redis host, TLS, ACL username, DB index,
       and `REDIS_NETWORK`. When `REDIS_MODE=external`, press `t` to run a live
       `eigenmatrix redis check --json` test on existing configs (on a new
       install before `config.env` is saved in Step 9, `t` displays a hint to
       save first and run `eigenmatrix redis check`).
9. **Review:** Inspect the redacted diff of `config.env` and
   `integrations.env`, run read-only `preflight` and `config plan --diff`
   change preview, then choose **Save Config Only** or **Save & Run `up`**.
   Immediately after the first successful `eigenmatrix up`, the TUI opens the
   **Create Your Matrix Admin Account** prompt on Tab `4` (`Users`) with
   `--admin` enabled and hands off to `eigenmatrix user add <name> --admin` on
   the terminal to set your password securely (or press `Esc` to skip and create
   it later).

The right-hand **Details & Implications** pane updates with every selection,
explaining what each setting does, why to choose each option, and what DNS,
router, storage, or security implications apply.

## Server Control Center (10 tabs)

![Eigenmatrix Server Control Center Dashboard](images/tui-dashboard.png)

When `config.env` exists, the TUI opens into ten Control Center tabs (switch
with `1`–`9`, `0`, `Tab` / `Shift+Tab`, or `[` / `]`):

| Tab | Key | What it shows and does |
|---|---|---|
| Dashboard | `1` | Live `status --json --stats` readiness, compact Topology/Redis/PostgreSQL status bar (`s` jumps to Scaling & Topology), per-container CPU %, memory usage/limit, uptime, version, storage bars (`DATA_DIR`, `MEDIA_DIR`, `BACKUP_DIR`, `docker_root`), backup/secrets/updates badges, and quick actions (`u` up, `r` restart, `d` down, `s` scaling, `p` plan, `R` refresh) ([monitoring.md](monitoring.md)) |
| Config & Clients | `2` | Four sub-views (`Left`/`Right`): **Settings** (`/` search, `a`/`t` toggle `all` / `shown` / `advanced` tiers, `Enter` inline edit—opening the Configure Service modal automatically when enabling a service with missing required settings—or TTY `secrets set`, `z` open the **Config Rollback** snapshot browser), **Clients** (manage all 8 web clients, subdomains, install/disable/update/rollback), **Scaling & Topology** (detailed below), and **Change Preview** (`config plan --diff --json`). Press `w` from Settings, Clients, or Change Preview to open the Setup Wizard (`w` is disabled inside Scaling & Topology) ([clients.md](clients.md), [workers.md](workers.md), [reference.md](reference.md)) |
| Bridges & Bots | `3` | Live `bridge health --json` probes across all 15 bridges, Hookshot, and ecosystem services; press `c` (or `Enter` when `off`) to configure required settings and secrets in a guided modal, `t` for smart toggle (checks prerequisites and opens Configure when required fields are missing), `u` to apply with `eigenmatrix up`, `r` to restart, `l` for logs, or jump into Bridges Studio (`b`) or Step 8 (`e`) ([bridges/README.md](bridges/README.md), [ecosystem.md](ecosystem.md)) |
| Users | `4` | Account list, prompted `user add` (`a`) with `--admin`, suspend/unsuspend (`s`/`u`), invite codes (`i`), active device/session inspection and revocation (`d`/`Enter`), and guided `user offboard` (`o`, always previews `--dry-run` before confirming) ([users.md](users.md), [admin.md](admin.md)) |
| Rooms & Reports | `5` | Two sub-views (`Left`/`Right`): **Rooms** (`/` search, `b`/`u` block/unblock, `D` delete; press `Enter` for the room detail view, where `j` join, `m` make-admin, and `M` open room media are also available) and **Reported Content** (`D` delete report; press `Enter` for the report detail view, where `B` block room and `Q` quarantine room media are also available) ([admin.md](admin.md)) |
| Media | `6` | Browse media by user or room (`s` toggle scope, `/` set target), `x` quarantine single item, `u` unquarantine, `p`/`P` protect/unprotect, `D` delete permanently, `Q` quarantine all items in scope ([admin.md](admin.md)) |
| Federation | `7` | Aggregate Synapse user/room/media counts (`stats --json`) alongside remote federation destinations (`Enter` inspect details, `x` reset retry backoff) ([admin.md](admin.md)) |
| Updates | `8` | Eigenmatrix SemVer `upgrade-check`, `update --check --json`, pre-update impact preview (`update --plan --json` showing recreated services, coordinated backup stops, downtime expectation, and `safe` vs `warn-forward-db` rollback safety), confirmed `update` (`U`), and `last-good*` rollback generations (`Enter`) ([updating.md](updating.md)) |
| Disaster Recovery | `9` | Live (`b`) and `--coordinated` (`c`) backups, verify (`v`), isolated restore drill (`d`), `age` key creation, archive list (`[age]` vs `[plain]`), and the 4-step **Guided Restoration Wizard** (`w` or `Enter` on an archive, with `[f]` to toggle `--force` before TTY handoff) ([backups.md](backups.md), [recovery.md](recovery.md)) |
| Troubleshooting | `0` | Three sub-views (`Left`/`Right`): **Network & TLS** (`troubleshoot --json`: DNS, federation, port 443 TLS certificate issuer/expiry/days remaining, sanitized recent container errors), **Doctor Checks** (filter `a` all, `f` FAIL, `w` hint, `o` ok, `s` skip), and **Logs & Secrets** (`secrets status`, `e` enable encryption, `Enter` follow live logs or renew a secret) ([troubleshooting.md](troubleshooting.md), [security.md](security.md)) |

![Eigenmatrix Scaling & Topology Control Center](images/tui-topology.png)

### Scaling & Topology controls (Tab `2`)

Inside Tab `2` (**Scaling & Topology**), the TUI renders live per-worker CPU,
memory, health, and restart counts alongside Redis reachability and a
PostgreSQL connection bar (`topology status --json` and `redis status --json`):

- `+` / `-`: scale the selected worker role up or down by one instance.
- `P`: open the **Preset Picker** modal covering all 9 built-in topologies plus
  any saved named topologies (`custom:<name>` in `DATA_DIR/topologies/`; press
  `X` on a saved custom entry to delete it).
- `c`: open the **Custom Topology Editor** modal to edit per-role counts,
  `SYNAPSE_STREAM_WRITERS_MODE`, `SYNAPSE_DB_CP_MAX`, memory/CPU caps, and save
  named custom topologies.
- `M`: open the **Redis Mode / Migration** modal to switch between Managed
  Valkey (`VALKEY_PERSISTENCE`, `VALKEY_MAXMEMORY`) and External Redis
  (`REDIS_HOST`, `REDIS_PORT`, `REDIS_USERNAME`, `REDIS_TLS`, CA/mTLS paths,
  `REDIS_DB`, `REDIS_NETWORK`) and run a live `eigenmatrix redis check` test
  before applying.
- `d`: open the **Topology Diagram & Technical Details** modal displaying an
  ASCII routing diagram and redacted derived `stream_writers`, worker duties,
  `edge` route map, and PostgreSQL connection budget (`topology details --json`).
- `l`, `x`, `X`, `D`, `p`, `u`: follow logs (`l`), restart selected worker or
  Valkey (`x`), purge retained Valkey data (`X`), run `doctor` (`D`), preview
  `config plan` (`p`), or run `up` (`u`).
- **External Redis lifecycle gating:** When `REDIS_MODE=external` is active,
  the Redis row is labeled `[EXTERNAL]` and container restart/purge controls
  (`x`, `X`) are disabled on that row because Eigenmatrix never restarts,
  flushes, or mutates an external Redis instance.

![Eigenmatrix Rooms & Moderation Control Center](images/tui-admin.png)

## Keyboard shortcuts and SSH usage

The TUI communicates over pure VT100/ANSI on your terminal PTY and works over
SSH, `mosh`, `tmux`, `screen`, and the Unraid Web Terminal. Mouse capture stays
off by default so native terminal text selection and copy-paste work normally.

- `Up` / `Down` or `j` / `k`: move selection
- `Left` / `Right` or `h` / `l`: switch sub-views or cycle options
- `Tab` / `Shift+Tab` or `]` / `[`: next or previous step / tab (or toggle modal option)
- `1`–`9`, `0`: jump directly to any Control Center tab
- `Enter` / `Space`: edit field, toggle checkbox, inspect item, or run action
- `/`: search settings (tab `2`), rooms (tab `5`), or set media target (tab `6`)
- `a` / `t`: cycle settings visibility tier (`all` / `shown` / `advanced`) in tab `2`
- `x`: quarantine selected media item (tab `6`) or reset federation retry backoff (tab `7`)
- `f`: toggle `--force` during Step 3 of the Guided Restoration Wizard (tab `9`)
- `R`: refresh live data in the active tab
- `V`: toggle **Verbose / CLI Activity Mode** (docks a live CLI Activity strip showing in-flight commands, elapsed time, and recent exit codes/errors; also pauses TTY handoff commands on exit `0` so you can read full output before returning to the TUI). Pass `./eigenmatrix tui --verbose` (or `EIGENMATRIX_TUI_VERBOSE=1`) to start with it enabled.
- `L`: open the full-screen **CLI Activity Inspector** to browse every CLI command run in the session and inspect sanitized error excerpts (`c` clears completed entries)
- `?`: open or close the Details & Implications drawer on narrow screens (such as `80x24`)
- `Esc` / `q`: go back or quit

Responsive layout and accessibility:

- Terminals 100 columns or wider display the main pane and **Details &
  Implications** pane side-by-side.
- Narrower terminals (including `80x24` SSH windows) switch automatically to a
  single-pane compact layout with a `?` drawer.
- Set `NO_COLOR` in the environment to render in plain monochrome ASCII without ANSI colors.

## Config snapshots and rollback

Before every TUI config write (Setup Wizard Step 9 save, Tab `2` Settings edits, Tab `3` `[c]` Configure / `[t]` toggles, and mutating CLI config commands such as `topology set`), the TUI snapshots the previous `config.env` and `integrations.env` into `.config-backups/` next to `config.env` (mode `0700`/`0600`, gitignored, retaining the 10 most recent snapshots):

- **Automatic rollback prompt on `eigenmatrix up` failure:** If `eigenmatrix up` exits non-zero and the on-disk config differs from the latest snapshot, the TUI automatically opens the **Config Rollback** overlay showing a secret-redacted diff. Press **`z`** to restore the previous config, **`u`** to restore and immediately re-run `eigenmatrix up`, or **`Esc`** to keep the current config.
- **Anytime snapshot browser:** From Tab `2` (`Config & Clients` → `Settings`), press **`z`** at any time to browse saved snapshots, preview redacted diffs, and roll back to any prior point.

## Security model

Every state change, lock, permission check, and secret operation stays inside
the bash `eigenmatrix` CLI:

- **Pre-execution verification:** Before running any TUI binary, `./eigenmatrix`
  runs `check_code_exposure`, refuses symlinks and group/world-writable binaries
  or parent directories, enforces root ownership when running as root, and
  verifies the prebuilt binary against `bin/SHA256SUMS` with `sha256sum`.
- **Zero direct secret or Docker access:** The TUI never reads `SECRETS_DIR`,
  service-writable folders, or the Docker socket directly. Existing settings
  are loaded via `eigenmatrix config state --json` (redacted through
  `redact_settings_file`), and redacted entries are preserved untouched on save.
- **Terminal hygiene:** Untrusted Synapse strings (room names, topics, display
  names, abuse reports, device names, log excerpts) are stripped of ANSI/OSC
  escape sequences and control characters before rendering.
- **Direct TTY handoff:** Commands that prompt for secrets or passphrases, or
  stream long-running output (`secrets set`, `secrets enable`, `backup-key
  create`, `user add`, `user offboard`, `client install|update|rollback`, `up`,
  `update`, `rollback`, `backup`, `backup verify [--drill]`, `restore`, `logs`),
  release raw mode and hand the real TTY directly to `eigenmatrix`, so
  passphrases and secrets never enter TUI memory. If a non-`logs` TTY command
  exits non-zero (or finishes while Verbose mode `V` is enabled), the TUI pauses
  on the real terminal until you press `Enter` so the full CLI output and
  scrollback remain visible before returning to the alt-screen.

## Building from source

To compile the TUI locally instead of using the committed static binary in
`bin/` (requires Go 1.23 or newer):

    ./eigenmatrix tui --build

This builds a static Go binary (with CGO disabled and local Go toolchain) into
`.tools/eigenmatrix-tui-local` (ignored by git) and launches it. To regenerate
both release binaries (`linux/amd64`, `linux/arm64`) and `bin/SHA256SUMS`:

    ./tui/build.sh
