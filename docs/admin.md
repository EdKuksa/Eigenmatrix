# Admin and Operations CLI

Eigenmatrix provides day-two Synapse administration, moderation, metrics, and
troubleshooting commands. Every read command supports `--json` and emits one
valid `schema: 1` JSON document on standard output (see
[monitoring.md](monitoring.md) for the complete JSON command directory and
schemas).

## Security model

- **Internal admin API only.** Admin requests run inside the Synapse container
  over the stack's private network using Eigenmatrix's internal admin token.
  `/_synapse/admin` is never exposed publicly, and admin tokens are passed on
  standard input rather than command-line arguments.
- **Read-only shared locks.** Inspection commands (`status --stats`,
  `user devices`, `room list`, `room show`, `report list`, `report show`,
  `media list`, `federation list`, `federation show`, `stats`, and
  `troubleshoot`) take a shared lock and write nothing to disk.
- **Strict input validation and protected accounts.** Room IDs, user IDs,
  device IDs, report IDs, media IDs, federation destinations, and `--limit`
  values are validated and URL-encoded before reaching Synapse. Eigenmatrix
  refuses all user mutations (not only suspend or sign-out, but also lock,
  password reset, deactivation, admin changes, OIDC linking, device logout, and
  offboarding) on its own internal admin account (`EIGENMATRIX_ADMIN_USER`) and
  on protected application-service/bot accounts ([users.md](users.md#safety-rules)).
- **Terminal and secret hygiene.** Untrusted Synapse fields (room names,
  topics, device names, abuse report reasons) and container log excerpts are
  stripped of ANSI escape sequences and control characters, and filtered
  through the secret mask before printing.
- **Fail-closed confirmations.** Destructive actions (`user logout-all`,
  `room delete`, `report delete`, `media delete`) ask for confirmation on a
  terminal and refuse to run without a terminal unless `--yes` is passed.

## Live resource metrics

```bash
./eigenmatrix status --stats
./eigenmatrix status --json --stats
```

Without `--stats`, `status` and `status --json` return fast health and endpoint
checks only (see [monitoring.md](monitoring.md)). With `--stats`, Eigenmatrix
queries live per-container CPU, memory, and uptime for the stack's running
containers along with storage usage for `DATA_DIR`, `MEDIA_DIR`, `BACKUP_DIR`,
and Docker's root directory:

- Each entry in `services[]` gains `cpu_percent`, `mem_usage`, `mem_limit`,
  `mem_percent`, and `uptime_seconds`.
- The top-level JSON document gains a `storage` object with `data_dir`,
  `media_dir`, `backup_dir`, and `docker_root` (`path`, `used_bytes`,
  `avail_bytes`, `total_bytes`, `free_percent`).

## Users and devices

Account lifecycle, device inspection (`user devices [--json]`), single-device
and full session logout (`user logout-device`, `user logout-all`,
`user sign-out`), suspension, locking, deactivation/reactivation, OIDC linking,
and full user offboarding are documented in [users.md](users.md).

## Rooms

```bash
./eigenmatrix room list [--search <q>] [--limit <n>] [--json]
./eigenmatrix room show '!roomid:example.com' [--json]
./eigenmatrix room join '!roomid:example.com' alice
./eigenmatrix room make-admin '!roomid:example.com' alice
./eigenmatrix room block '!roomid:example.com'
./eigenmatrix room unblock '!roomid:example.com'
./eigenmatrix room delete '!roomid:example.com' [--purge] [--block] [--yes]
```

- `room list --json` returns `{schema: 1, total_rooms, rooms: [{room_id, name, canonical_alias, joined_members, joined_local_members, version, creator, encryption, federatable, public}]}`.
- `room show --json` combines room metadata, the member list, and block status.
- `room delete` calls Synapse's asynchronous v2 delete endpoint with `--purge`
  and `--block` flags after confirmation.

## Event reports

```bash
./eigenmatrix report list [--limit <n>] [--json]
./eigenmatrix report show <report_id> [--json]
./eigenmatrix report delete <report_id> [--yes]
```

- `report list --json` returns `{schema: 1, total, reports: [{id, received_ts, room_id, event_id, user_id, sender, reason, score, name}]}`.
- `report show` displays the full report and reported event details.
- `report delete` removes the report record after confirmation.

## Media inspection and quarantine

```bash
./eigenmatrix media list --user alice [--limit <n>] [--json]
./eigenmatrix media list --room '!roomid:example.com' [--limit <n>] [--json]
./eigenmatrix media quarantine example.com/<media_id>
./eigenmatrix media quarantine --room '!roomid:example.com'
./eigenmatrix media quarantine --user alice
./eigenmatrix media unquarantine example.com/<media_id>
./eigenmatrix media protect <media_id>
./eigenmatrix media unprotect <media_id>
./eigenmatrix media delete example.com/<media_id> [--yes]
```

- `media list --user <user> --json` returns `{schema: 1, scope: "user", target, media: [{media_id, media_type, media_length, upload_name, created_ts, quarantined_by, safe_from_quarantine}]}`.
- `media list --room <room_id> --json` returns `{schema: 1, scope: "room", target, media: [{media_id, server_name, origin, ...}]}` where `origin` is `"local"` or `"remote"` and per-upload metadata fields are `null` (matching Synapse's room media endpoint).
- Quarantined items cannot be downloaded until unquarantined. Protected items
  are marked safe from quarantine.
- `media delete` permanently deletes a media item through Synapse's admin API
  after confirmation.

See [storage.md](storage.md) for on-disk media storage, `MEDIA_DIR` moves, and
remote media cache pruning.

## Federation and server statistics

```bash
./eigenmatrix federation list [--limit <n>] [--json]
./eigenmatrix federation show matrix.example.com [--json]
./eigenmatrix federation reset matrix.example.com
./eigenmatrix stats [--json]
```

- `federation list --json` returns `{schema: 1, total, destinations: [{destination, retry_last_ts, retry_interval, failure_ts, last_successful_stream_ordering}]}`.
- `federation reset` clears retry backoff for a remote server so Synapse tries
  to connect right away.
- `stats --json` aggregates user, room, media, and federation totals into
  `{schema: 1, users: {total, media_users}, rooms: {total}, media: {total_count, total_bytes}, federation: {destinations, failing}}`.

## Troubleshooting probes

```bash
./eigenmatrix troubleshoot
./eigenmatrix troubleshoot --json
```

`troubleshoot` runs fast, bounded probes on any configured stack (even before
`eigenmatrix up` for DNS and TLS checks):

- **DNS (`dns`):** resolves every configured public hostname (`homeserver`,
  `server_name`, enabled web clients, `mas`, `calls`, `coturn`, `webhooks`,
  `sygnal`, `ntfy`, `maubot`).
- **Federation (`federation`):** probes `/.well-known/matrix/server`,
  `/_matrix/federation/v1/version`, and `/_matrix/key/v2/server` when
  `ENABLE_FEDERATION=true`.
- **Certificates (`certificates`):** inspects the TLS certificate on port 443
  for each unique public hostname (`subject`, `issuer`, `not_after`,
  `days_remaining`, `ok`, `error`).
- **Recent container errors (`recent_errors`):** collects up to 10 recent
  error/critical/fatal log lines per running stack container, stripped of
  control characters and passed through the secret mask.

See [troubleshooting.md](troubleshooting.md) for full diagnostic bundles
(`diagnose`) and symptom runbooks, and [monitoring.md](monitoring.md) for JSON
output contracts.
