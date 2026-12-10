# Database

When `HOMESERVER=synapse` (default), Synapse stores accounts, rooms, and
messages in PostgreSQL. Uploaded media are stored separately as files under
`DATA_DIR/synapse/media_store/` by default, or under `MEDIA_DIR` when moved to
another disk ([storage.md](storage.md#media-on-another-disk)).

When `HOMESERVER=tuwunel` or `HOMESERVER=continuwuity`, the homeserver uses
embedded **RocksDB** stored under `DATA_DIR/homeserver/db/` and does **not**
require PostgreSQL. Bundled PostgreSQL is automatically omitted unless you
enable Maubot (`ENABLE_MAUBOT=true`) or a Postgres-backed bridge
([homeserver.md](homeserver.md#choosing-a-homeserver-engine)).

Synapse automatically removes two things: the original content of redacted
messages after 7 days, and per-account last-seen times and IP addresses after
28 days. Nothing else is pruned unless you configure retention or media cleanup.

## Bundled (default)

    DATABASE=bundled

The stack runs its own PostgreSQL container using `POSTGRES_MAJOR` (`17` by
default, or `18`). Passwords are generated, databases are initialized with the
`UTF8` encoding and `C` locale Synapse requires, and data lives in
`DATA_DIR/postgres/`.

### One role per part

Each database-backed service has its own role and database. Each role owns its
database and nothing else:

| Part | Role and database | Password in `SECRETS_DIR` |
|---|---|---|
| Homeserver (`synapse`) | `synapse` | `synapse_db_password` |
| Sign-in service (`AUTH=mas`) | `synapse_mas` | `mas_db_password` |
| Maubot (`ENABLE_MAUBOT=true`) | `synapse_maubot` | `maubot_db_password` |
| PostgreSQL-backed bridges | `synapse_bridge_<name>` (for example `synapse_bridge_whatsapp`) | `bridges/<name>.db_password` |

Two bridges have no PostgreSQL database: **`imessage`** uses local SQLite, and
**`irc`** (Heisenbridge) is stateless.

No service role is a superuser or can create databases or roles, and `CONNECT`
is revoked from `PUBLIC` so one service's credentials cannot open another's
database. Services enabled later receive their role and database on the next
`up`.

The `postgres` superuser is used by `eigenmatrix` only. `postgres_password` is
consumed once at cluster initialization (`POSTGRES_PASSWORD_FILE`), after which
`eigenmatrix` clears the role's password (`PASSWORD NULL`) so `postgres` cannot
log in over TCP at all; `eigenmatrix` connects over the container's local
socket.

Passwords are sent to PostgreSQL as SCRAM-SHA-256 verifiers on `psql` stdin
with statement logging suppressed ([Passwords and the server's log](#passwords-and-the-servers-log)).
`eigenmatrix` records applied password digests in `SECRETS_DIR/db_passwords_applied`
and reconciles any missing or mismatched password file on the next `up`.

How each service reads its password:

- **Homeserver:** from a libpq password file (`synapse.pgpass`, referenced via
  `passfile` in `homeserver.yaml`).
- **Sign-in service (`mas`):** from `mas_db_password` via Docker secret.
- **Maubot:** from its mounted Docker secret config (`/run/secrets/maubot_config`).
- **PostgreSQL-backed bridges:** in `database.uri` inside their bridge config,
  except Postmoogle (`email`), which reads `POSTMOOGLE_DB_DSN` from `/data/.env`
  ([security.md](security.md#what-still-holds-a-secret-and-why)).

`./eigenmatrix doctor` verifies every role's privileges, ownership, `CONNECT`
isolation, and live login, printing corrective SQL on any mismatch.

Choose `DATABASE=bundled` unless you have a specific reason to share an
external PostgreSQL server.

## External

    DATABASE=external
    DB_HOST=db.example.com
    DB_PORT=5432
    DB_ADMIN_USER=matrix_admin
    DB_ADMIN_PASSWORD='...'
    DB_NAME=synapse
    DB_SSLMODE=verify-full

Use this to connect to an existing PostgreSQL 14–18 server (no bundled database
container runs). Services get the same isolated roles and databases, prefixed
with `DB_NAME`:

| Part | Role and database | Password in `SECRETS_DIR` |
|---|---|---|
| Homeserver (`synapse`) | `<DB_NAME>` | `synapse_db_password` |
| Sign-in service (`AUTH=mas`) | `<DB_NAME>_mas` | `mas_db_password` |
| Maubot (`ENABLE_MAUBOT=true`) | `<DB_NAME>_maubot` | `maubot_db_password` |
| PostgreSQL-backed bridges (`imessage` and `irc` excluded) | `<DB_NAME>_bridge_<name>` | `bridges/<name>.db_password` |

Each role owns only its database, holds no extra privileges, has `CONNECT`
revoked from `PUBLIC`, and carries this server's marker ([Names](#names)). On a
shared server, revoke `PUBLIC` `CONNECT` on other databases (such as `postgres`)
if you want strict separation. All generated identifiers must fit within
PostgreSQL's 63-byte limit (checked automatically).

Two management modes are supported:

- **With an administrator (`DB_ADMIN_USER` set):** `./eigenmatrix up` creates
  missing roles and databases, sets passwords, and provisions newly enabled
  services automatically.
- **Without an administrator (`DB_ADMIN_USER` empty):** you run the SQL printed
  by `./eigenmatrix db sql --with-verifiers` once, adopt the roles with
  `./eigenmatrix db adopt`, and `up` only verifies them.

`DB_ADMIN_USER` and `DB_ADMIN_PASSWORD` are used only by `eigenmatrix` itself
and are never written into any service config or container environment.

- `DB_HOST` must be reachable from inside containers (`localhost` will not work;
  use the host's LAN name or IP).
- Give each Eigenmatrix instance its own `DB_NAME`; `eigenmatrix` refuses to
  touch any role or database it did not create or adopt.

### Names

Every role and database created by `eigenmatrix` gets a PostgreSQL comment
marker naming this server:

    COMMENT ON ROLE "synapse" IS 'eigenmatrix: example.com, DB_NAME synapse';
    COMMENT ON DATABASE "synapse" IS 'eigenmatrix: example.com, DB_NAME synapse';

Because comments alone can be copied by another role, `eigenmatrix` also keeps
an authoritative list in `SECRETS_DIR/db_names` (backed up and restored with
secrets). Before using, changing, or restoring any role or database,
`eigenmatrix` checks that it carries this server's marker, is recorded in
`db_names`, and has no unexpected role members or `ADMIN` holders beyond the
creating admin role and superusers. Any foreign or unrecorded object stops `up`
before modifying anything, reporting what conflicted so you can choose a
different `DB_NAME` or run `./eigenmatrix db adopt`. `doctor` flags mismatches
under `db-role`.

When hosting multiple Eigenmatrix servers on one PostgreSQL instance, choose
non-overlapping `DB_NAME` values: no `DB_NAME` may collide with another's
reserved suffixes `_mas`, `_maubot`, `_bridge_<name>`, or `_syn2mas_check`.
`DB_ADMIN_USER` cannot match any reserved name either.

**On a PostgreSQL server shared with untrusted roles, use PostgreSQL 16 or
later.** On PostgreSQL 15 and older, any role with `CREATEROLE` can alter any
non-superuser role regardless of `ADMIN` membership.

`./eigenmatrix db adopt` claims existing roles and databases (such as ones
created manually or with `db sql`). It inspects role flags, memberships,
`ADMIN` holders, external object ownership, and database ownership, refusing
any object with elevated privileges, foreign markers, or unexpected holders.
After confirmation (`adopt` or `--yes`), it sets markers, records `db_names`,
and lets the next `up` apply the passwords in `SECRETS_DIR`. When `MAS_HOST` is
set ahead of a migration (`AUTH=synapse`), `db adopt` includes the MAS role and
database as well.

### With an administrator

`DB_ADMIN_USER` must be a superuser or hold `LOGIN CREATEROLE CREATEDB` (the
standard main user on managed PostgreSQL services):

    CREATE ROLE matrix_admin LOGIN CREATEROLE CREATEDB PASSWORD '...';

A non-superuser admin is granted temporary membership in roles it creates so it
can assign database ownership and drop databases during restore (on PostgreSQL
16+, with `INHERIT` and `SET`). The first `up` (or `init`) verifies privileges
and `C` locale before making changes.

Store `DB_ADMIN_PASSWORD` in `SECRETS_DIR` via
`./eigenmatrix secrets set DB_ADMIN_PASSWORD` (or `./eigenmatrix secrets move`)
instead of leaving it in `config.env` ([security.md](security.md#secret-settings)).
`eigenmatrix` never alters the admin role's password on PostgreSQL; change it
on PostgreSQL first, then update it here (no service restarts).

Once all roles and databases exist, `DB_ADMIN_USER` is needed only when adding
a database-backed service, rotating a role password, or restoring a backup. To
remove admin credentials from the host in between, clear `DB_ADMIN_USER` in
`config.env` and run `./eigenmatrix secrets unset DB_ADMIN_PASSWORD`.

### Without an administrator

Leave `DB_ADMIN_USER` empty. Run `./eigenmatrix up` once to generate passwords
in `SECRETS_DIR`, then print the setup SQL:

    ./eigenmatrix db sql --with-verifiers

Run the output on PostgreSQL as an admin role, stopping on the first error
(`psql` with `-v` setting `ON_ERROR_STOP`, omitting blocks for roles that
already exist). Each service block creates an
unprivileged `LOGIN` role, sets its comment marker and SCRAM-SHA-256 verifier
(omit `--with-verifiers` to set your own passwords), creates the `UTF8` / `C`
locale database from `template0`, revokes `PUBLIC` access, and cleans up the
temporary role grant:

    BEGIN;
    CREATE ROLE "synapse" LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
    COMMENT ON ROLE "synapse" IS 'eigenmatrix: example.com, DB_NAME synapse';
    ALTER ROLE "synapse" PASSWORD 'SCRAM-SHA-256$4096:...';
    GRANT "synapse" TO CURRENT_USER;
    COMMIT;
    CREATE DATABASE "synapse" ENCODING 'UTF8' LC_COLLATE 'C' LC_CTYPE 'C' TEMPLATE template0 OWNER "synapse";
    REVOKE ALL ON DATABASE "synapse" FROM PUBLIC;
    COMMENT ON DATABASE "synapse" IS 'eigenmatrix: example.com, DB_NAME synapse';
    REVOKE "synapse" FROM CURRENT_USER;

Then adopt the created roles and databases:

    ./eigenmatrix db adopt

If you chose your own role passwords instead of `--with-verifiers`, store them
in `SECRETS_DIR` before running `up`:

    ./eigenmatrix secrets set SYNAPSE_DB_PASSWORD
    ./eigenmatrix secrets set MAS_DB_PASSWORD
    ./eigenmatrix secrets set MAUBOT_DB_PASSWORD
    ./eigenmatrix secrets set BRIDGE_WHATSAPP_DB_PASSWORD  # BRIDGE_<NAME>_DB_PASSWORD

Each password is verified against the database server before being saved, and
restarts the affected service if it is already running.

On the next `up`, `eigenmatrix` verifies login, ownership, privileges, `PUBLIC`
revocation, `C` locale, markers, and `db_names`. Note that error classification
expects English PostgreSQL messages (`lc_messages`); non-English servers report
password mismatches as generic connection errors (see
[support.md](support.md#scope-and-limitations)).

### TLS

    DB_SSLMODE=verify-full
    DB_SSL_CA=/etc/ssl/db-ca.pem

`DB_SSLMODE` applies uniformly to Synapse, MAS, Maubot, all PostgreSQL-backed
bridges, and `eigenmatrix`'s own `psql`/`pg_dump`/`pg_restore` calls:

| `DB_SSLMODE` | Encrypted | Verifies certificate | What it proves |
|---|---|---|---|
| `verify-full` (recommended) | yes | trusted CA and `DB_HOST` match | traffic is encrypted and reaches the expected server |
| `verify-ca` | yes | trusted CA only | certificate is signed by a trusted CA, regardless of hostname |
| `require` | yes | no | encrypted only; vulnerable to active interception |
| `disable` | no | no | plaintext; allowed only for private-network `DB_HOST` addresses |

The default is `verify-full` for public hosts and `disable` for private
networks (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `fc00::/7`, or
single-label hostnames). `doctor` displays the negotiated TLS version and
cipher and warns on weaker modes over non-private networks.

Trusted authorities for `verify-ca` and `verify-full`:

- **`DB_SSL_CA` set:** trusted for database connections only (copied read-only
  to `DATA_DIR/ca/database.pem`). Synapse, Maubot, bridges, and `eigenmatrix`
  trust only `DB_SSL_CA`; MAS's `sqlx` client adds it to its built-in public CA
  bundle (below). Validated like `EXTRA_CA_FILE` (root-owned, CA certificates
  only, no private keys, unexpired). Refused with `require` or `disable`.
- **`DB_SSL_CA` unset:** each image's system CA bundle plus `EXTRA_CA_FILE`
  ([email.md](email.md#your-own-certificate-authority)). `doctor` warns when
  `verify-ca` is used without `DB_SSL_CA` because any public CA matches.

MAS's `sqlx` client always includes built-in public CAs alongside `DB_SSL_CA`
and does not guarantee hostname checks under `verify-ca`; keep
`DB_SSLMODE=verify-full` with a hostname matching the server certificate.

| Client | Library | TLS configuration |
|---|---|---|
| Homeserver (`synapse` and workers) | psycopg2 (libpq) | `sslmode`, `sslrootcert` in `homeserver.yaml` |
| Sign-in service (`mas`) | sqlx | `ssl_mode`, `ssl_ca_file` in MAS config |
| Maubot (`maubot`) | asyncpg | `sslmode`, `sslrootcert` in `database` URI (`/run/secrets/maubot_config`) |
| PostgreSQL-backed bridges | lib/pq / asyncpg | `sslmode`, `sslrootcert` in `database.uri` (Postmoogle: `POSTMOOGLE_DB_DSN` in `/data/.env`) |
| MAS migration (`mas check`, `mas migrate`) | sqlx (`syn2mas`) | `PGSSLMODE`, `PGSSLROOTCERT` for Synapse DB; MAS config for MAS DB |
| `eigenmatrix` (`psql`, `pg_dump`, `pg_restore`) | libpq | `PGSSLMODE`, `PGSSLROOTCERT` |

Client certificate authentication (mTLS) is not supported.

### Connection budgeting and `max_connections`

`eigenmatrix` computes a projected maximum PostgreSQL connection budget across
all enabled components:

- **Synapse main:** `SYNAPSE_DB_CP_MAX` (default from the active topology, e.g.
  `10` on `standard` or `5`–`10` on worker topologies).
- **Synapse workers:** `SYNAPSE_DB_CP_MAX` per worker process.
- **MAS (`AUTH=mas`):** `10`.
- **Maubot (`ENABLE_MAUBOT=true`):** `10`.
- **PostgreSQL-backed bridges:** `5` per enabled bridge (`imessage` and `irc`
  excluded).
- **Administrative reserve:** `25`.

How this is applied:

- **Bundled PostgreSQL (`DATABASE=bundled`):** when Synapse workers are enabled
  or the projected total exceeds PostgreSQL's default `100`, `eigenmatrix`
  automatically passes `-c max_connections=<N>` to the `postgres` container
  (at least `200`, and always at least the projected budget plus `40` headroom,
  or `200 + 30 * workers` under worker topologies).
- **External PostgreSQL (`DATABASE=external`):** `eigenmatrix` never modifies
  server settings (`ALTER SYSTEM`). Instead, `./eigenmatrix doctor` runs the
  `db-connections` check against live `max_connections` (and `pg_stat_activity`
  when readable), failing if the projected budget meets or exceeds
  `max_connections` and hinting when usage is tight (over 85%). Raise
  `max_connections` on your PostgreSQL server or lower `SYNAPSE_DB_CP_MAX` if
  it warns.

### Passwords and the server's log

`eigenmatrix` sets role passwords via locally computed SCRAM-SHA-256 verifiers
(`ALTER ROLE ... PASSWORD 'SCRAM-SHA-256$4096:<salt>$<StoredKey>:<ServerKey>'`,
computed in an offline container of the Synapse image), so plaintext passwords
never appear in SQL statements or `log_statement = 'all'` logs. Verifiers
cannot be used directly to log in, though they remain sensitive (keep server
logs private, and use strong passwords if setting your own with `secrets set`).
Administrator logins use libpq password files rather than SQL statements.

### What `eigenmatrix` does not do there

On an external server, `eigenmatrix` requires no superuser, installs no
extensions, changes no server parameters (`ALTER SYSTEM`), never changes the
administrator's password, and touches only roles and databases marked and
recorded for this server ([Names](#names)).

### Managed services

Managed PostgreSQL services (Amazon RDS, Google Cloud SQL, Azure Database for
PostgreSQL, etc.) typically provide a main user with `CREATEROLE` and
`CREATEDB`, which is sufficient for `DB_ADMIN_USER`:

- Download the provider's CA bundle, set `DB_SSL_CA`, and use
  `DB_SSLMODE=verify-full` with the provider's DNS hostname as `DB_HOST`.
- Leave `DB_SSLMODE` encrypted when services enforce TLS (such as
  `rds.force_ssl`).
- If the default `postgres` database is restricted, set `DB_ADMIN_DATABASE` to
  a database `DB_ADMIN_USER` can connect to.

## What about SQLite, MySQL or MariaDB?

- **MySQL and MariaDB** are not supported by Synapse.
- **SQLite** is unsuitable for federation or multi-process workers and is not
  offered for Synapse. Use the zero-configuration bundled PostgreSQL instead.

## Switching later

Move between `DATABASE=bundled` and `DATABASE=external` via backup and restore:
take a backup, run `down`, update `DATABASE` and `DB_*`, and run
`./eigenmatrix restore <archive> --force`
([backups.md](backups.md#switching-between-bundled-and-external)).

Upgrading bundled PostgreSQL between major versions (`POSTGRES_MAJOR`, e.g. 17
to 18) also uses dump and restore; see
[updating.md](updating.md#moving-postgresql-to-a-new-major-version).
