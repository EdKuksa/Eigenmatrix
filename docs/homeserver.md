# Homeserver engines and server behavior

Eigenmatrix supports three Matrix homeserver engines selected via `HOMESERVER`
in `config.env`, plus common behavioral settings (presence, public room
directory, profile visibility, link previews, remote media retention, and
logging).

## Choosing a homeserver engine

| Capability | `HOMESERVER=synapse` *(default)* | `HOMESERVER=tuwunel` | `HOMESERVER=continuwuity` |
|---|---|---|---|
| **Runtime & Database** | Python + PostgreSQL | Rust + embedded RocksDB | Rust + embedded RocksDB |
| **Typical RAM Footprint** | ~300–800+ MiB (higher with workers) | ~80–150 MiB (single process) | ~80–150 MiB (single process) |
| **PostgreSQL Required?** | Always | Only if Maubot is enabled | Only if Maubot is enabled |
| **Element X (Sliding Sync)** | Native | Native & ultra-fast | Native & ultra-fast |
| **Element Call (MatrixRTC)** | Full | Full | Supported |
| **MAS / OIDC / SMTP / Passwordless** | Supported | Not supported (built-in auth only) | Not supported (built-in auth only) |
| **Managed Bridges, Double-Puppeting & Hookshot** | Full (all 16 bridges + Hookshot) | Not supported (Synapse only) | Not supported (Synapse only) |
| **Bots & Ecosystem** | All (`draupnir`, `baibot`, `maubot`, `sygnal`, `ntfy`, `fetchery-bot`, `music-bot`) | `maubot`, `sygnal`, `ntfy`; `fetchery-bot` & `music-bot` via manual `secrets set` tokens (`draupnir`/`baibot` require Synapse) | `maubot`, `sygnal`, `ntfy`; `fetchery-bot` & `music-bot` via manual `secrets set` tokens (`draupnir`/`baibot` require Synapse) |
| **Worker Scaling (`SYNAPSE_TOPOLOGY`)** | 9 presets, up to 16 workers | Single-process Rust (not needed) | Single-process Rust (not needed) |
| **Admin Interface** | REST `/_synapse/admin/*` + CLI | `#admins` room (`!admin ...`) | `#admins` room (`!admin ...`) |
| **Custom Config File** | `custom/synapse.yaml` | `custom/homeserver.toml` | `custom/homeserver.toml` |

Not sure which to pick? Run `./eigenmatrix recommend` (or launch the **Standard
Setup** TUI) to probe your host's CPU, RAM, and workload — it recommends the
optimal engine automatically or auto-configures whichever engine you choose.

> **Why Dendrite is not included:** Dendrite is in maintenance-only mode and
> lacks Simplified Sliding Sync (required by Element X) and MSC4140 delayed
> events (required by Element Call and Matrix Music Bot).

## Changing homeserver engines

**`HOMESERVER` is permanent once your server starts.** On the first
`./eigenmatrix up`, Eigenmatrix writes `DATA_DIR/.eigenmatrix-homeserver` and
refuses conflicting `HOMESERVER` changes because:

1. **Incompatible databases:** Synapse uses PostgreSQL while Tuwunel and
   Continuwuity use embedded RocksDB with diverged schemas.
2. **Federation identity & split-brain risk:** Moving a live federated domain
   to a new database without migrating room state causes remote servers to
   reject events.

To switch engines on a test server or perform an intentional fresh rebuild:

1. Stop the stack: `./eigenmatrix down`
2. Back up or move aside `DATA_DIR` (and `SECRETS_DIR` if separate).
3. Update `HOMESERVER` in `config.env` (`synapse`, `tuwunel`, or `continuwuity`).
4. Run `./eigenmatrix up` to initialize a clean server.

---

## What the homeserver does for the people on it

A few choices about the homeserver come up on most servers: whether people
are shown as online, who may read the list of public rooms and look up
profiles, link previews, how long copies of other servers' files are kept,
and how much the homeserver logs. Each is a setting in `config.env`.

Changing one and running `./eigenmatrix up` restarts `synapse` — and any active
Synapse workers (which share `homeserver.yaml` and `log.config`;
[workers.md](workers.md)) — once; nothing else restarts. Values are validated
before anything is written. With a setting at its default, `eigenmatrix` writes
none of its keys and Synapse's default applies. A custom file
([customizing.md](customizing.md)) may not set any of the managed keys in the
table below (including Synapse's alternate keys `use_presence` and
`restrict_public_rooms_to_local_users`): the refusal names the setting to use
instead.

## The settings

| Setting | Default | What it does | Refused `custom/synapse.yaml` keys |
|---|---|---|---|
| `PRESENCE` | `true` | People are shown as online, idle or offline. | `presence.enabled`, `use_presence` |
| `ROOM_DIRECTORY_PUBLIC` | `false` | The list of public rooms can be read without signing in, and by other servers. | `allow_public_rooms_without_auth`, `allow_public_rooms_over_federation`, `restrict_public_rooms_to_local_users` |
| `PROFILES_PUBLIC` | `true` | Anyone may look up the name and picture of an account here. | `require_auth_for_profile_requests`, `limit_profile_requests_to_users_who_share_rooms`, `allow_profile_lookup_over_federation` |
| `URL_PREVIEWS` | `false` | The homeserver fetches the links people post, to show a preview. | `url_preview_enabled`, `url_preview_ip_range_blacklist` |
| `REMOTE_MEDIA_KEEP_DAYS` | empty | Copies of other servers' files that nobody here opened for this many days are deleted. Empty keeps them. | `media_retention.remote_media_lifetime` |
| `SYNAPSE_LOG_LEVEL` | `info` | How much the homeserver logs: `info`, `warning` or `debug`. | the level in `log.config` |

Every setting is listed with its kind of value in
[reference.md](reference.md#what-the-homeserver-does-for-the-people-on-it) (`SYNAPSE_LOG_LEVEL` under its logs).

## Presence

With `PRESENCE=true` (Synapse's default) clients show whether someone is
online, idle, or offline, and when they were last active, to people who share
a room with them on this server or others. `PRESENCE=false` turns presence off
completely. Because presence traffic grows with large federated rooms, a small
server on modest hardware benefits from setting `PRESENCE=false`.

## The list of public rooms

A room whose admin publishes it ("Publish this room to the public in the
room directory" in Element) appears in this server's public room directory,
which signed-in local users can always browse.

With `ROOM_DIRECTORY_PUBLIC=true`, two more groups can read it:

- **anyone without an account** (`allow_public_rooms_without_auth`);
- **other servers** (`allow_public_rooms_over_federation`; no effect when
  `ENABLE_FEDERATION=false`).

`false` (the default) restricts the directory to signed-in local users. Your
web client can list another server's rooms (`ELEMENT_ROOM_DIRECTORY_SERVERS`,
[clients.md](clients.md#element-web)) only when that server allows federation
directory lookups. Who may publish rooms is controlled by Synapse's
`room_list_publication_rules`, which `custom/synapse.yaml` may set.

## Profiles

A profile is an account's display name and avatar. With `PROFILES_PUBLIC=true`
(Synapse's default), anyone (signed in or not, local or federated) can look up
any local account's profile by Matrix ID.

With `PROFILES_PUBLIC=false`:

- unauthenticated profile requests are refused
  (`require_auth_for_profile_requests`);
- signed-in local users see profiles only for people they share a room with
  (`limit_profile_requests_to_users_who_share_rooms`);
- other servers are refused all profile lookups
  (`allow_profile_lookup_over_federation: false`).

Room members still see each other's display names and avatars, invites still
carry profile data (controlled by `include_profile_data_on_invite` in
`custom/synapse.yaml`), and the user directory (`user_directory`) still finds
people in shared or public rooms.

## Link previews

With `URL_PREVIEWS=true`, Synapse fetches links posted in rooms and returns a
title, description, and image (stored in `media_store/url_cache` and included
in backups). `false` (default) disables previews.

Security boundaries enforced when `URL_PREVIEWS=true`:

- **Server-side fetch:** the target site sees the homeserver's IP at request
  time, and anyone posting in a room this server belongs to can trigger a
  fetch.
- **Private and internal ranges blocked:** `eigenmatrix` writes Synapse's
  recommended `url_preview_ip_range_blacklist` (`127.0.0.0/8`, `10.0.0.0/8`,
  `172.16.0.0/12`, `192.168.0.0/16`, `100.64.0.0/10`, `192.0.0.0/24`,
  `169.254.0.0/16`, `192.88.99.0/24`, `198.18.0.0/15`, `192.0.2.0/24`,
  `198.51.100.0/24`, `203.0.113.0/24`, `224.0.0.0/4`, IPv6 `::1/128`,
  `fe80::/10`, `fc00::/7`, `2001:db8::/32`, `ff00::/8`, `fec0::/10`, plus
  NAT64 `64:ff9b::/96`, `0.0.0.0/8`, and `240.0.0.0/4`; Synapse adds `0.0.0.0`,
  `::`, and IPv4-mapped IPv6 forms). Any non-private subnet used by the stack
  network, `PROXY_NETWORK`, external `REDIS_NETWORK`, or `FETCHERY_NETWORK` is
  also added automatically on `up`.
- **No whitelist overlap or proxy bypass:** `custom/synapse.yaml` may add
  domain/URL patterns via `url_preview_url_blacklist`, but any
  `url_preview_ip_range_whitelist` entry overlapping the blocked list is
  refused, and `http_proxy`/`https_proxy` in `custom/synapse.yaml` are refused
  while `URL_PREVIEWS=true` because Synapse bypasses its IP blacklist when
  using an HTTP proxy.
- **`doctor` verification:** `doctor` inspects `synapse` (and
  `synapse-media-worker` when enabled) for injected HTTP proxy environment
  variables and verifies that every subnet of the stack network,
  `PROXY_NETWORK`, `REDIS_NETWORK`, and `FETCHERY_NETWORK` is covered by the
  active `url_preview_ip_range_blacklist`.
- **End-to-end encrypted rooms:** Synapse cannot read encrypted messages, so
  clients only request previews in encrypted rooms if a user explicitly enables
  it in their client settings.

## Copies of other servers' files

When someone here opens a picture or file posted by someone on another
server, the homeserver fetches it from that server and keeps a copy
(`media_store/remote_content`), so the next person to open it gets it from
here. These copies take room on the disk and in backups: `eigenmatrix media`
shows how much, and `eigenmatrix media purge-remote <days>` deletes old ones
once ([storage.md](storage.md#how-much-media-there-is)).

With `REMOTE_MEDIA_KEEP_DAYS` set to a number of days, a copy that nobody
here has opened for that many days (or, never opened, since it was
fetched) is deleted, thumbnails included; the homeserver looks for them
every hour. Opened again later, it is fetched again from its server, if
that server still has it. Empty (the default, Synapse's too): copies are
kept for good.

This deletes nothing that belongs to this server: see the next section.

## What is deleted, and when

Three kinds of deletion are easily taken for one another:

| What | Deleted by | Default here |
|---|---|---|
| Copies of other servers' files | `REMOTE_MEDIA_KEEP_DAYS` (above) | kept |
| This server's uploads and its message history | Synapse's `media_retention.local_media_lifetime` and `retention`, in a custom file only | kept |
| Backups | `BACKUP_KEEP` ([backups.md](backups.md)) | kept |

**Uploads made here** (`media_retention.local_media_lifetime`): Synapse
deletes an upload that nobody opened for that long, thumbnails included,
every hour. It does not look at whether a message still points to the
file: the message stays, and its picture or attachment is gone for good,
also for people on other servers who had no copy yet. Profile pictures,
and files an admin quarantined or protected, are kept. There is no setting
for it, on purpose; set it in `custom/synapse.yaml` only if that is what
you want:

    media_retention:
      local_media_lifetime: 365d

**Message history** (`retention`): with `retention.enabled: true` and a
`default_policy` with a `max_lifetime`, or a room's own policy
(`m.room.retention`), Synapse hides messages older than that at once and
deletes them from its database in a job that runs once a day by default.
What it does not delete:

- state events: a room's name, topic, members and the like stay;
- the last message of a room (hidden, not deleted);
- the files attached to deleted messages, which stay in the media folder;
- the copies on other servers in the room: only a server with retention
  switched on deletes there, by the room's policy;
- the room's history in backups;
- disk space: the database reuses the room, but its files do not shrink
  until a `VACUUM FULL` of the database.

See Synapse's
[message retention policies](https://element-hq.github.io/synapse/latest/message_retention_policies.html).

**What Synapse deletes by default anyway**: the original content of a
redacted (deleted) message after 7 days (`redaction_retention_period`),
and the record of the addresses and devices accounts signed in from after
28 days (`user_ips_max_age`). A custom file may change both.

**Backups** keep what was there when they were taken. A restore brings back
whatever was deleted since, by any of the above.

## How much the homeserver logs

`SYNAPSE_LOG_LEVEL` sets the level of the homeserver's log, which
`eigenmatrix logs synapse` shows (and applies to active workers too):

- `info` (the default): each request and what the homeserver does in the
  background, one line each;
- `warning`: only what went wrong or may have;
- `debug`: much more, for finding a problem, and not for normal running.
  It writes into the log who did what, in which room and when, the text of
  messages in rooms that are not end-to-end encrypted (those of encrypted
  rooms stay encrypted), what is sent to the apps' push services (the push
  keys, and for rooms that are not encrypted the content of the
  notification), and with single sign-on set up in a custom file, the
  tokens the identity provider hands out. Use it for a while and set it
  back; the log takes at most `LOG_MAX_SIZE` times `LOG_MAX_FILES`
  ([security.md](security.md#what-each-container-may-do)), and a busy
  server fills that quickly at `debug`.

The database queries are logged at `warning` whatever the level: at
`debug` they would be every query with its values.
