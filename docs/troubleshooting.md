# Troubleshooting

Start with the four commands below; they tell you where to look. The
tables after them gather the symptoms the other pages know about, with
their usual causes.

## First: status, troubleshoot, logs and doctor

    ./eigenmatrix status [--stats]
    ./eigenmatrix troubleshoot [--json]
    ./eigenmatrix logs [service]
    ./eigenmatrix doctor

- **`status`** shows the containers and local health checks, from the
  server itself: the homeserver (plus any enabled Synapse workers and Valkey),
  enabled web clients, the TURN relay (and the address it hands out), the media
  server and the call authorisation service, the webhook service, and ecosystem
  services. Add `--stats` for live per-container CPU, memory, uptime, and disk
  usage ([admin.md](admin.md#live-resource-metrics)). It prints the ports in
  use, names every setting taken from the environment rather than the files,
  and says LOCKED while encrypted secrets are not open
  ([security.md](security.md#after-a-reboot)). It ends with a line
  `not ready (<service>): ...` for each service that is not running or not
  healthy, and then exits 3 (0 when all are).
- **`troubleshoot`** runs fast, read-only diagnostic probes (also available in
  TUI tab `0` **Troubleshooting** -> **Network & TLS**,
  [tui.md](tui.md#server-control-center-10-tabs)):
  - **DNS resolution** for every configured public hostname (`MATRIX_SERVER_NAME`,
    `MATRIX_HOMESERVER_HOST`, enabled web clients, `MAS_HOST`, `CALLS_HOST`,
    `COTURN_HOST`, `WEBHOOKS_HOST`, `SYGNAL_HOST`, `NTFY_HOST`, `MAUBOT_HOST`).
  - **Federation endpoints** (`/.well-known/matrix/server`,
    `/_matrix/federation/v1/version`, `/_matrix/key/v2/server`) when
    `ENABLE_FEDERATION=true`.
  - **TLS certificate validation** on port 443 for every unique public hostname
    (subject, issuer, expiry timestamp, days remaining, and errors).
  - **Recent container errors** (up to 10 recent error/critical/fatal lines per
    running stack container, stripped of ANSI/OSC control characters and
    filtered through the secret mask).
  With `--json`, it outputs one `schema: 1` JSON document
  ([admin.md](admin.md#troubleshooting-probes)).
- **`logs`** follows the logs of everything, or of one service:
  `synapse`, any Synapse worker (`synapse-worker-*`, `synapse-client-*`,
  `synapse-federation-reader-*`, `synapse-federation-sender` /
  `synapse-federation-sender-*`, `synapse-event-persister-*`,
  `synapse-media-worker`, `synapse-appservice-worker`,
  `synapse-background-worker`), `valkey`, `postgres`, `mas`, `edge` (the front
  proxy, logging the client address and upstream hop for each request),
  `wellknown`, any enabled web client (`element`, `hydrogen`, `cinny`, `sable`,
  `schildichat`, `fluffychat`, `commet`, `wizardchat`), `coturn`, `livekit`,
  `lk-jwt`, `rtc-proxy`, `hookshot`, ecosystem services (`draupnir`, `sygnal`,
  `ntfy`, `maubot`, `baibot`, `fetchery-bot`, `music-bot`), and
  `bridge-<name>`.
- **`doctor`** runs all public and internal health checks: DNS, `.well-known`
  lookup files, federation, enabled web clients, the TURN relay, calls,
  webhooks, ecosystem services (`draupnir`, `sygnal`, `ntfy`, `maubot`,
  `baibot`, `fetchery-bot`, `music-bot`), Synapse workers and Valkey/Redis,
  PostgreSQL roles and `db-connections`, sign-in (`AUTH=synapse` or `AUTH=mas`),
  backups and restore drills (on Unraid also the Appdata Backup plugin),
  permissions and secrets ([security.md](security.md#what-doctor-reports)), and
  disk encryption and free space
  ([security.md](security.md#what-doctor-checks)). Every check should read
  `ok`; `note`, `hint`, and `skip` are non-fatal. See
  [monitoring.md](monitoring.md#the-checks) for every check ID,
  [turn.md](turn.md#checking-it), and [calls.md](calls.md#checking-it).

For a program (a monitor, a cron job), `status --json` and `doctor --json`
say the same as one JSON document each ([monitoring.md](monitoring.md)).
To send all of it with a report, see
[A diagnostic bundle](#a-diagnostic-bundle).

For an independent view of federation, enter your server name into the
public Matrix federation tester.

### not ready (<service>)

`up`, `update`, `rollback`, `restore`, `restart`, `boot` and `status` (and
the commands that end with `up`: see [reference.md](reference.md#commands))
check every service your settings switch on: the homeserver answers, the
sign-in service (`AUTH=mas`) answers and the homeserver's login route
reaches it, the webhook service has connected to the homeserver, and every
other container runs (healthy, where it has a health check; a bridge for
at least 10 seconds). Each one that is not ready gets a line

    not ready (bridge-signal): bridge 'signal': it keeps crashing (restarted 3 times while waiting); see 'eigenmatrix logs bridge-signal'

and the command exits 3: it did its work, but the server is not all
there. The reason says what was seen:

| Reason | Usual cause |
|---|---|
| `it keeps crashing`, `it stopped ... and is being started again` | The service exits soon after it starts; its log (the command at the end of the line) says why: a setting it refuses, a database it cannot reach, a release that cannot use what a newer one wrote (after a `rollback`) |
| `its health check has not passed yet`, `it does not answer ...` | It is still starting (a homeserver migrating its database after an update can take minutes): `status` shows when it is ready |
| `its health check fails` | It runs but does not work; its log says why |
| `it is not running`, `it has no container` | It was stopped by hand, or never made: `./eigenmatrix up` |
| sign-in service: `the login route ... does not reach it` | See [Sign-in](#sign-in) |
| webhook service: `it runs, but has not connected to the homeserver` | The homeserver refuses its tokens, or is not up: `./eigenmatrix logs hookshot` and `./eigenmatrix logs synapse` |

After `update`, `eigenmatrix rollback` goes back to the versions from
before it. A bridge that needs a sign-in it does not have yet still runs,
and counts as ready.

`up` and `boot` also exit 3 when they cannot make sure of `eigenmatrix`'s internal account
(with Synapse's own sign-in; see [users.md](users.md#the-internal-account)):
an error line says why, for example that its name is taken by an account
`eigenmatrix` did not create and `EIGENMATRIX_ADMIN_USER` has to name another.

## A diagnostic bundle

When you ask someone for help, one file can carry what they need to know
about your server:

    ./eigenmatrix diagnose

It writes `eigenmatrix-diagnose-<date>-<code>.tar.gz` into the current
folder (`--output FILE` for another name), readable by you alone (600).
It starts nothing and changes nothing: no secret is made, no mode
tightened, no version looked up. It takes about a minute, as it runs
`doctor`; a step that takes too long (5 minutes for `doctor`, one for a
service's log) is stopped, and `MANIFEST.txt` says which. In it, listed in
its `MANIFEST.txt`:

- `version.txt` and `host.txt`: eigenmatrix's version; the system, the
  processor and memory, bash, Docker and Compose, SELinux and AppArmor, the
  file systems of `DATA_DIR` and `BACKUP_DIR` with their free space. Not
  the machine's name, and no other mount.
- `status.json` and `doctor.json`: `status --json` and `doctor --json`
  ([monitoring.md](monitoring.md)).
- `settings.txt`: what `config.env`, `integrations.env` and the
  environment set, one `NAME=value` per line, without the comments. The
  value of every secret setting is `[hidden]`.
- `stamp.txt`: the server stamp next to `config.env` (the server name,
  where its data is, the signing key's id and public half: no secret).
- `containers.txt`: each container's state, health, image and digest.
- `config/`: `config/homeserver.yaml`, `config/element-config.json` (when
  Element Web is enabled), `config/mas-config.yaml` (when `AUTH=mas`),
  `config/compose.yaml`, and `config/bridge-<name>.yaml` for each enabled
  bridge (omitted while secrets are locked), all masked as `config show` masks
  them ([customizing.md](customizing.md)). Nothing else from `SECRETS_DIR` is
  included.
- `custom/`: `custom/synapse.yaml`, `custom/element.json`, and
  `custom/bridges/<name>.yaml` (masked the same way), plus
  `custom/element-assets.txt` (filenames and byte sizes in
  `custom/element-assets`).
- `logs/<service>.log`: the last 300 lines of each service's log. A line
  longer than 16384 characters is cut.

Every file is then cleaned, the same way in each, and `MANIFEST.txt` says
how often each rule replaced something:

- every secret `eigenmatrix` knows: as it is, percent-encoded, in base64
  (standard or URL-safe) and in hex: `<secret>`;
- private keys (`-----BEGIN ... PRIVATE KEY-----` blocks, age keys),
  `Authorization` headers, tokens after `Bearer`, `access_token=`,
  `loginToken=`, `ticket=` and similar parameters, `"password"` and
  similar members of JSON, the password in a URI, and the homeserver's and
  the sign-in service's tokens (`syt_...`, `mat_...`);
- the id in a webhook's URL (`/webhook/<webhook-1>`: whoever has it can
  post into its room) and in a link of the sign-in service's account
  recovery (`/recover/progress/<link-1>`). `eigenmatrix` cannot read the
  webhook ids themselves (the webhook service keeps them in the
  homeserver's database), so they are known by their place in a URL only;
- the people: e-mail addresses (`<email-1>`), public IP addresses
  (`<ip4-1>`, `<ip6-1>`) and the user part of Matrix IDs
  (`@<user-1>:example.com`). Each distinct value gets a placeholder of its
  own, the same in every file, so what belongs together can still be
  followed. Addresses that identify nobody are kept as they are: private
  ones (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `fc00::/7`), the
  shared range `100.64.0.0/10`, link-local (`169.254.0.0/16`, `fe80::/10`),
  loopback, `0.0.0.0` and the documentation ranges; so is `eigenmatrix`'s
  own account. `--keep-ids` keeps all of these as they are, for when a
  public address or a user is what is wrong.
- With `--anonymize`, also the server name and every name, address and URL
  the settings hold (by their kind), `TURN_URIS`, `ELEMENT_BRAND`, the
  sign-in provider's client id, the signing key's public half, other
  servers' names (in Matrix IDs, room IDs and aliases, URLs and federation
  destinations), the compose project in container names, and the folders
  (`<data>`, `<backups>`, `<checkout>`, ...). Without it they stay: they
  are public, and most problems are about them. It cannot replace a
  server's name in free text, room names and topics, or display names.

Before the archive is written, every file is searched again for each
secret `eigenmatrix` knows (as it is, percent-encoded once or twice,
escaped as in JSON, in base64 and in hex; also with terminal colour codes
and line breaks taken out), for private keys and for what the token rules
replace. If one is found, nothing is written: `diagnose` exits 1 and names
the file and the rule, never what it found. That is a bug of the rules;
report it without the bundle.

What it cannot look for, it says at the top of `MANIFEST.txt` and when it
runs:

- A secret shorter than 8 characters cannot be told from ordinary text, so
  it is neither replaced nor looked for: it is named (never its value).
  `doctor` gives a hint for a password of your own shorter than 12
  characters (`secret-short`); a longer one is the fix.
- While the secrets are locked ([security.md](security.md#after-a-reboot)),
  `eigenmatrix` cannot read them, so it looks for none of them: only the
  rules by pattern and by name apply. After a reboot the containers are
  still there, and their logs (from before the reboot) go into the bundle
  as they are.

Not replaced: container and image names, room and event IDs, and whatever
else a service writes into its log, such as phone numbers and names in a
bridge's. **Read the bundle before you share it**: open the archive
(`tar -xzf <file>`), read `MANIFEST.txt`, and look through `logs/` and
`settings.txt`.

A `diagnose` that was killed (or cut by a power loss) leaves its staging
folder, `DATA_DIR/.diagnose.<random>`, which holds what it had collected,
not yet cleaned: the next `diagnose` removes it, `doctor` names it
(`diagnose-leftover`), and backups leave it out.

## A check of doctor fails

| Failing check | Usual cause |
|---|---|
| client API answers | DNS for the homeserver name, or its proxy host |
| federation API answers | the proxy is blocking `/_matrix/federation` |
| server lookup file | no route for `/.well-known/matrix/` on the bare domain |
| signing keys are published | the proxy host points at the wrong port |
| client lookup file | same as the server lookup file |
| web client loads | the web client's proxy host |

Checked by hand with `curl https://example.com/.well-known/matrix/server`
([reverse-proxy.md](reverse-proxy.md#checking)):

| Answer | Usual cause |
|---|---|
| a certificate error | the bare domain is not covered by the certificate |
| 502 | the port is wrong or the stack is not running (until `up` has run, every address answers 502) |
| 404, with a custom location on an existing site | the location was not saved |

## Between the proxy and the stack

See [reverse-proxy.md](reverse-proxy.md#between-the-proxy-and-the-stack) for
setup details (`PROXY_NETWORK`, `PROXY_CONTAINER`, `PROXY_TLS`, `PROXY_TRUSTED`).

| What you see | Usual cause |
|---|---|
| `up` stops on `PROXY_NETWORK` / `PROXY_CONTAINER` / `BIND_ADDRESS` | Missing network (`docker network create <name>`, or set `PROXY_CONTAINER` so `up` creates/attaches it), `BIND_ADDRESS` set alongside `PROXY_NETWORK`, macvlan network, container using `--network host`/`none`, or `PROXY_CONTAINER` naming a stack container |
| `up` stops: `could not make the Docker network ...: Docker has no address range left` | Docker's subnet pools are exhausted: remove unused networks (`docker network ls`) or create the network manually with `--subnet` |
| 502 from proxy; `doctor` reports proxy not on `PROXY_NETWORK` | Proxy container was recreated without the shared network: run `./eigenmatrix proxy-attach` (or `docker network connect`) |
| 502 from proxy right after `up` | Proxy cached `edge`'s previous container IP: configure a dynamic `resolver` or restart the proxy |
| 502 with TLS verify error, or 400 plain HTTP sent to HTTPS port | With `PROXY_TLS=true`, forward to `https://`, trust `DATA_DIR/ca/proxy-ca.pem`, and list the hostname/IP in `PROXY_TLS_NAMES` (`./eigenmatrix proxy-tls` shows active names) |
| `doctor`: `hint  edge does not trust the hop this check came from` | Add the proxy's address named by `doctor` to `PROXY_TRUSTED` ([reverse-proxy.md](reverse-proxy.md#the-clients-address)) |
| `doctor`: `FAIL  a client can choose the address the homeserver counts it under` | `PROXY_TRUSTED` is too broad or the proxy forwards client `X-Forwarded-For`/`X-Real-IP` unchanged; restrict `PROXY_TRUSTED` to the proxy IP and follow your proxy recipe ([reverse-proxy.md](reverse-proxy.md#nginx-proxy-manager)) |
| `doctor`: `FAIL  the homeserver's admin API answers at https://...` | Proxy bypasses `edge` (`SYNAPSE_PORT`) or `edge.conf` was modified; route through `edge` and run `up` |
| `up` stops: `nginx refuses the config eigenmatrix made for ...` | Incompatible `NGINX_IMAGE` or invalid value rendered into nginx config (details printed below the message); nothing was restarted |

## A name does not resolve

    getent hosts matrix.example.com element.example.com example.com
    getent ahostsv4 rtc.example.com

Each name must print an address. A name that prints nothing does not exist
yet, or your network does not see it yet. Creating a proxy host for it
does **not** create the DNS record; that is always a separate step at your
DNS provider ([setup.md](setup.md#step-1-dns)).

When a name does not exist, resolvers remember that answer for a while
(with Cloudflare, 30 minutes), and your router usually keeps its own copy;
some routers and ad blockers answer DNS themselves. If a browser, an app or
a check asked for a name before you created its record, your network can
go on saying "does not exist" long after the record is there, while the
rest of the world already sees it. It is remembered per record type, so
the same name can resolve over IPv6 and still fail over IPv4. If that
happens:

- Confirm the record over HTTPS, which bypasses your local DNS:

      curl -s -H 'accept: application/dns-json' \
        'https://cloudflare-dns.com/dns-query?name=rtc.example.com&type=A'

  An `Answer` in the output means the record is right and only a cache is
  stale.
- Clear it by restarting the router's DNS service or the router, or wait.
- If the stale answer returns after it expired, the DNS servers your router
  forwards to still hold it. Pointing the router at a public resolver that
  already answers correctly ends that.
- A phone on your Wi-Fi uses the same local DNS. Devices on mobile data are
  not affected, which makes a phone off Wi-Fi a quick second opinion.
- For the call services, which must look up `CALLS_HOST` from inside the
  stack too: to get the server side working before the cache clears, set
  `CALLS_PROXY_ADDRESS` to an address where `https://CALLS_HOST` is answered
  with a certificate the service trusts (behind a CDN, one of the addresses
  the HTTPS lookup above returned), run `up`, and remove the line again once
  the name resolves normally ([calls.md](calls.md#without-nat-loopback)).

## Calls through the TURN relay

Logs: `./eigenmatrix logs coturn`. The relay's log shows a session and an
allocation for each call ([turn.md](turn.md#checking-it-works)).

| Symptom | Usual cause |
|---|---|
| Call rings, then fails to connect | Relay ports not forwarded, or the public address wrong (`external-ip`, or `COTURN_EXTERNAL_IP`) |
| Works at home, fails on mobile data | The same |
| Relay will not start | `turnserver.conf` missing (a folder was created instead), or the port is already in use |
| Homeserver log shows TURN errors | Shared secret differs between `config.env` and `turnserver.conf` (external relay only; the bundled relay's secret is managed for you) |
| `eigenmatrix` stops with "ENABLE_COTURN=true runs a relay..." | Both the bundled relay and `TURN_URIS`/`TURN_SHARED_SECRET` are set; keep one |
| Calls between two people at home fail, others work | The relay forwarding to its own private address is denied; see [turn.md](turn.md#hardening) |
| `status` says the relay is waiting for its address | The public address is not confirmed yet; `./eigenmatrix logs coturn` shows what each service answered ([turn.md](turn.md#detecting-the-address)) |

## Group calls and Element X calls

Logs: `./eigenmatrix logs livekit`, `./eigenmatrix logs lk-jwt`,
`./eigenmatrix logs rtc-proxy`. The last shows whether any request from the
app arrived at all: no lines for `/livekit/jwt/` while you try to join means
the app never reached the call services.

| Symptom | Usual cause |
|---|---|
| Element Web or Element X offers no call button, or says calls are not configured | `CALLS_HOST` not reachable over HTTPS, or the homeserver was not restarted (run `up`) |
| "Failed to get token" / call fails when joining | The proxy host for `CALLS_HOST`, or no NAT loopback ([calls.md](calls.md#without-nat-loopback)) |
| `OPEN_ID_ERROR` in Element X, or the call never starts joining | The device or the server cannot reach `https://CALLS_HOST`. Most often its DNS record is missing or does not resolve on your own network yet; see [A name does not resolve](#a-name-does-not-resolve) |
| Call connects, but no audio or video | `CALLS_UDP_PORT` and `CALLS_TCP_PORT` not forwarded, or `CALLS_PUBLIC_IP` wrong. `doctor` names the address the media server announces and checks the TCP port there |
| `doctor` fails the media port, but a port checker outside your network reaches it | The router has no NAT loopback, so the server cannot reach its own public address; the forward is fine |
| `doctor` says `CALLS_HOST` points straight at your address and its certificate is not trusted | The proxy presents a certificate only the CDN trusts while the name is DNS only: proxy the name through the CDN |
| Works on mobile data, fails for two devices on your home network | The router has no NAT loopback: devices inside cannot reach your public address |

## Sign-in

The provider through the homeserver (`AUTH=synapse`) or the sign-in service
(`AUTH=mas`) ([authentication.md](authentication.md)); `./eigenmatrix auth`
shows which, and the addresses to register at the provider. With
`AUTH=synapse`: `./eigenmatrix logs synapse`. With `AUTH=mas`, logs:
`./eigenmatrix logs mas`, and `./eigenmatrix logs edge` for the stack's
front, which sends the login route on the homeserver's port to it.
`status` has a line for the sign-in service's health
and for who answers the login route on the homeserver's port.

| Symptom | Usual cause |
|---|---|
| `up` refuses `AUTH=mas`, naming a number of accounts | The server has accounts on Synapse's own sign-in: move them with `mas check` and `mas migrate` ([authentication.md](authentication.md#moving-an-existing-server)) |
| `up`, `status` or `doctor` say `AUTH=synapse` is set but the server signs in through the sign-in service | A server on the sign-in service does not switch back: set `AUTH=mas` again. The ways back are in [authentication.md](authentication.md#going-back) |
| `up` says the provider's client secret is not set | Run `./eigenmatrix secrets set OIDC_CLIENT_SECRET`, or `OIDC_AUTH_METHOD=none` for an application without one |
| `doctor`: the sign-in service is not running, or not healthy | `./eigenmatrix up`, then `./eigenmatrix logs mas` |
| `doctor`: the sign-in service does not answer, or does not publish its metadata | DNS for `MAS_HOST`, or its proxy entry ([reverse-proxy.md](reverse-proxy.md#what-to-route)) |
| `doctor`: the login route on the homeserver's host does not reach the sign-in service | The homeserver's proxy entry does not forward these paths to `SYNAPSE_PORT` unchanged, or something in front answers them |
| `doctor`: the provider's issuer is not exactly `OIDC_ISSUER` | Copy the issuer from the provider's `/.well-known/openid-configuration`, trailing slash included |
| Sign-in through the provider ends on an error page; the log says a name "rendered to an empty string" | The provider does not send the claim in `OIDC_LOCALPART_CLAIM` (`preferred_username` by default) |
| Sign-in through the provider is refused for someone who has an account here | `OIDC_ON_CONFLICT=fail`, the default ([authentication.md](authentication.md#names-and-the-conflict-policy)): link the account, `eigenmatrix user link <name> <subject>` |
| `up` refuses an issuer that is not `https` | The homeserver and the sign-in service check the provider strictly by default; `OIDC_DISCOVERY=insecure` only for a provider on a private network you trust |
| `up` refuses a new `OIDC_ISSUER`, naming a number of linked accounts | `AUTH=synapse`: the links were made with the old issuer. The same provider at a new address: `./eigenmatrix auth issuer-moved`; another provider: `./eigenmatrix user unlink --all` ([authentication.md](authentication.md#a-new-issuer)) |
| Someone signs in through the provider and lands in a new account `alice1` instead of `alice` | `AUTH=synapse` with `OIDC_SIGNUP=anyone`: their account here is not linked to them. Link it (`user link alice <subject>`); deactivate the stray one ([authentication.md](authentication.md#who-gets-an-account)) |
| `up` warns that invite codes can still be used | `AUTH=mas`, `OIDC_SIGNUP=existing`, `REGISTRATION=closed`: codes made earlier still make accounts through the provider. `./eigenmatrix invite revoke --all-unused` |
| Someone whose link was removed with Synapse's admin API (not `eigenmatrix user unlink`) still signs in through the provider | `AUTH=synapse`: the homeserver goes on using the link it remembers until it restarts. Remove links with `eigenmatrix user unlink`, which makes it forget them, or restart it once (`./eigenmatrix restart synapse`) |
| Nobody can sign in: the provider is down and `PASSWORDS=false` | Open the way back in: `./eigenmatrix auth emergency on`, then `user password` for an admin; `auth emergency off` afterwards ([authentication.md](authentication.md#the-way-back-in)) |
| Sign-in through the provider ends on the homeserver's page "registrations are disabled" | `AUTH=synapse` with `OIDC_SIGNUP=existing`: the person has no account here linked to them. Link one (`user link`) or set `OIDC_SIGNUP=anyone` ([authentication.md](authentication.md#who-gets-an-account)) |
| `doctor`: the provider does not answer from the homeserver's container | `AUTH=synapse` with a provider: the homeserver cannot reach the issuer, or does not trust its certificate (`EXTRA_CA_FILE`) |
| Apps get `503` "Unable to introspect the access token" | The sign-in service is down or unreachable from the homeserver ([authentication.md](authentication.md#when-the-sign-in-service-is-down)) |
| An account command says the sign-in service did not accept eigenmatrix's client | The running service has another secret than the secrets folder: `./eigenmatrix up` applies it |
| An account command says `AUTH=mas` is not applied yet | Run `./eigenmatrix up` first |
| A locked account's apps still work for a while | Normal: they stop within two minutes |

## Bridges

- **The bot does not answer?** Check `./eigenmatrix status` (or
  `./eigenmatrix bridge health`), verify `./eigenmatrix bridge show <name>`
  lists your account ([bridges/README.md](bridges/README.md#who-may-use-a-bridge)),
  and read `./eigenmatrix logs bridge-<name>`.
- `up` stops on a bridge setting that changes the bridge's bot, user names,
  or id: [bridges/README.md](bridges/README.md#settings-that-are-in-the-registration).
- iMessage, when BlueBubbles cannot be reached:
  [bridges/imessage.md](bridges/imessage.md#how-it-differs-from-the-other-bridges).

| Message or symptom | Cause, and what to do |
|---|---|
| `restart` refuses a bridge: `its container uses ... as /data, but its files are in ... now` | Its container was created before `SECRETS_DIR` moved (`secrets enable`, `secrets off`, or changed `SECRETS_DIR`): run `./eigenmatrix up` to recreate it |
| `could not write .../...: the folder in memory ... is full; the most of it is in .../bridges/<name>` | A bridge filled the 16 MiB tmpfs secrets store with files of its own: remove stray files from that bridge folder and retry |
| After a reboot with encrypted secrets, bridges do not run (or `bridge list` reports running bridges unknown) | The encrypted secrets store is locked: run `./eigenmatrix secrets unlock` and `./eigenmatrix up` ([security.md](security.md#after-a-reboot)) |

## Synapse workers, Redis and PostgreSQL limits

Start with `./eigenmatrix topology status`, `./eigenmatrix redis check`, and
`./eigenmatrix doctor` ([workers.md](workers.md)).

| Symptom or message | Cause, and what to do |
|---|---|
| `doctor` fails `topology-drift` or `topology status` shows `DRIFT` | `config.env` changed topology, worker counts, or Redis mode since the last `up`. Run `./eigenmatrix config plan --diff` and `./eigenmatrix up` to reconcile (changing worker roles restarts Synapse main and workers atomically because `instance_map` is static) |
| `edge-worker-routes` fails in `doctor` | `DATA_DIR/edge/edge.conf` references an inactive worker or failed offline `nginx -t`. Run `./eigenmatrix up` to regenerate and re-validate `edge.conf` |
| `redis check` or `up` fails TLS verification (`REDIS_HOST` / `REDIS_TLS`) | Server certificate SAN does not match `REDIS_HOST`, certificate is expired, or a private CA is missing. Set `REDIS_TLS_CA` to the PEM CA file (and `REDIS_TLS_CLIENT_CERT` + `eigenmatrix secrets set REDIS_TLS_CLIENT_KEY` for mTLS). Unencrypted `REDIS_TLS=false` is refused for public IPs |
| `redis check` fails `AUTH`, `SELECT`, or `Pub/Sub` probe | Verify `REDIS_USERNAME` and `./eigenmatrix secrets set REDIS_PASSWORD`. The Redis 6+ ACL user must permit `AUTH`, `PING`, `SELECT` (if `REDIS_DB` > 0), and `SUBSCRIBE`/`UNSUBSCRIBE`/`PUBLISH` on `<MATRIX_SERVER_NAME>` and `<MATRIX_SERVER_NAME>/*`. Restricting `INFO` is non-fatal |
| `redis check` fails with `cluster_enabled:1` | Synapse does not support Redis Cluster or Sentinel. Point `REDIS_HOST` at a standalone Redis 6.0+ or Valkey 7.2+ instance |
| `doctor` fails or warns on `db-connections` | Projected PostgreSQL connections (`cp_max * (1 + workers)` plus MAS, Maubot, bridges, and reserve) approach or exceed `max_connections`. Lower `SYNAPSE_DB_CP_MAX`, reduce worker count, or raise `max_connections` on your external PostgreSQL server ([workers.md](workers.md#postgresql-connection-budgeting-and-scaling-ceiling)) |

## Ecosystem bots (Fetchery and Matrix Music Bot)

Check `./eigenmatrix status`, `./eigenmatrix doctor`, and
`./eigenmatrix logs fetchery-bot` or `./eigenmatrix logs music-bot`
([ecosystem.md](ecosystem.md)).

| Symptom or message | Cause, and what to do |
|---|---|
| `music-bot` fails `music-bot-calls-dep` or refuses to start | Matrix Music Bot requires `ENABLE_CALLS=true` with `livekit` and `lk-jwt` running and healthy ([calls.md](calls.md)) |
| `fetchery-bot` or `music-bot` fails authentication under `AUTH=mas` | Auto-provisioning runs under `AUTH=synapse` only. Under `AUTH=mas`, create the bot account in MAS and store its token with `./eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN` or `./eigenmatrix secrets set MUSIC_BOT_ACCESS_TOKEN`, then run `./eigenmatrix up` |
| `fetchery-bot` ignores commands or room invites | By default `FETCHERY_BOT_ALLOWED_SENDERS` allows only local users (`:<MATRIX_SERVER_NAME>`) and `FETCHERY_BOT_AUTO_JOIN` is `false`. Adjust those settings in `integrations.env` and run `./eigenmatrix up` |
| Fetchery cannot deliver webhooks to `fetchery-bot` | When `PROXY_NETWORK` and `FETCHERY_NETWORK` are unset, `fetchery-bot` publishes `127.0.0.1:${FETCHERY_BOT_WEBHOOK_PORT}` (default `8098`) only. Set `FETCHERY_NETWORK` to share a Docker network with a local Fetchery container, or proxy webhooks through your reverse proxy |
| `music-bot` cannot reach a local media server (Navidrome, Jellyfin) | By design `music-bot` runs on an isolated `${COMPOSE_PROJECT}_musicbot` network off `<COMPOSE_PROJECT>_default`. Attach your media server's Docker network via `MUSIC_BOT_MEDIA_NETWORK` in `integrations.env` |

## Read-only file system or Operation not permitted

Every service runs with a read-only file system, without Linux capabilities
(but the few the bridges and the relay keep) and without new privileges
([security.md](security.md#what-each-container-may-do)). A line in a
service's log (`./eigenmatrix logs <service>`) such as

    mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
    chown: /data/config.yaml: Operation not permitted

means its image writes somewhere, or needs a privilege, that the image
`eigenmatrix` was tested with did not: an image you set yourself
(`*_IMAGE`), or a newer release of it (`update`). The service usually
stops, or keeps restarting. Go back to the image that worked
(`./eigenmatrix rollback`, or the setting you changed), and report it as a
bug of `eigenmatrix`, with the service, its image (`./eigenmatrix versions`)
and the lines of its log around the error. Do not loosen `compose.yaml` by
hand: `eigenmatrix` writes it again on every `up`.

## After a reboot, and disk encryption

| Symptom | Usual cause |
|---|---|
| An Unraid notification "Matrix server waiting for its key", or `systemctl status eigenmatrix-secrets` says `failed` with `status=75` | The secrets are kept encrypted and their key needs you (a passphrase, a key file that is not there, a key command that failed): run the command the message names at a terminal ([security.md](security.md#starting-at-boot-or-saying-that-it-waits)) |
| No such message, and the server is down after a reboot | The boot script is not installed (`contrib/unraid`, `contrib/systemd`); on systemd, without `SECRETS_LOCKED_COMMAND`, only the journal says it: `journalctl -u eigenmatrix-secrets` |
| The notification came again in the same boot | The reason changed, or the command for a locked server failed the time before |
| `doctor`: `hint ... is not on encrypted storage` | Normal without disk encryption: a disk taken away shows the database and the media there ([security.md](security.md#two-layers-the-secrets-store-and-disk-encryption)) |
| `doctor`: `note cannot tell ... did not answer within 5 seconds` | A network mount that does not answer, at or above that folder |
| `doctor`: `note cannot tell ... stored on another machine` | NFS or SMB: whether that machine encrypts its disks cannot be seen from here |

## The server's data is not where it was

Once `up` has started a server, and on every `restore`, a small file is
written next to `config.env`: `.config.env.server`, the stamp
([files.md](files.md#in-the-checkout)). It names the server, its
`DATA_DIR`, and its signing key's id and public half (no secret). While it
is there, every command but `restore` checks, before it writes or starts
anything, that the server is still there:

| Message | Usual cause, and what to do |
|---|---|
| `this server's data is not there: is the disk, pool or share it is on mounted (on Unraid: is the array started)?`, then `DATA_DIR (...) is not there` (or `is empty`) | The disk, pool or share `DATA_DIR` is on is not mounted (yet): on Unraid, the array or the pool is not started. Mount it and run the command again. Docker does not start the server's containers meanwhile either, and makes none of their folders or files where they are missing |
| `this server's secrets are not there: is the disk, pool or share they are on mounted ...?`, then `SECRETS_DIR (...) is not there` (or `is empty`) | A `SECRETS_DIR` outside `DATA_DIR`, on a disk that is not mounted (yet). Mount it and run the command again; nothing is made in its place meanwhile |
| `the data in ... is not this server's: its signing key is ..., and the server set up with these settings (...) had ...` | `DATA_DIR` or `SECRETS_DIR` names another server's data: a setting changed by mistake, or another disk mounted in its place. Set it right. If this data is to be the server these settings run, delete the stamp and run the command again |
| `.../signing.key is missing, but the server was set up with these settings before (...)`, or `... but this server has data (...)`, or `... but the database ... holds a homeserver's data` | The signing key is gone while the server has data (also without a stamp: a database, media or a compose file) |
| `.../mas_encryption_secret is missing, but the sign-in service has stored data`, or the same for `mas_signing_key.pem` | A key of the sign-in service is gone while its database holds what it protects |
| `.../hookshot_passkey.pem is missing, but the webhook service has stored data (its bot ... has an account on the homeserver)` | The webhook service's key is gone after the service has run. Meanwhile `ENABLE_WEBHOOKS=false` in `integrations.env` starts everything else |
| `this server's media is not there: is the disk, pool or share it is on mounted ...?`, then `MEDIA_DIR (...) is empty` (or `has no mark`) | A `MEDIA_DIR` outside `DATA_DIR` on a disk or share that is not mounted (yet). Mount it and run the command again; nothing is made in its place ([storage.md](storage.md#media-on-another-disk)) |
| `MEDIA_DIR (...) is not there: ...` | The folder does not exist: `eigenmatrix` never makes it. Make it, or mount its disk |
| `the media in ... is not this server's: its mark (...) names the server ...` | `MEDIA_DIR` names another server's media folder: set it right, or empty the folder |
| `the media is in ..., but MEDIA_DIR names ..., which has none` | `MEDIA_DIR` was changed: `eigenmatrix media move` moves the media there, or set it back ([storage.md](storage.md#moving-the-media)) |
| `a move of the media was cut short (... to ...)` | `eigenmatrix media move` was stopped half way: run it again to finish it |
| `... is an old copy of the media, which a move left there on ...; the media is in ...` | `MEDIA_DIR` (or, unset, `DATA_DIR`'s own folder) names a place the media was moved away from: set it to where the media is, or delete the old copy (`eigenmatrix media delete-old`) and move the media back ([storage.md](storage.md#old-copies)) |
| `the media is in ..., and MEDIA_DIR names ..., which holds media too` | Two copies: `eigenmatrix` does not choose. Set `MEDIA_DIR` back, or, to use a copy you made yourself, `eigenmatrix media adopt` ([storage.md](storage.md#a-copy-made-by-hand)) |
| `... belongs to user ..., not to RUN_UID (...), whose media folder it is` | A media folder of its own must be `RUN_UID`'s: run the `chown` the message names |
| `... is a symbolic link; eigenmatrix does not follow links in the homeserver's folder` | `DATA_DIR/synapse/media_store` was replaced by a link. If you did not do that, the homeserver did: look at what it points to, and treat the server as compromised |
| `not enough free space for the backup` (the restore, the move of the media) | Make room on the file system it names, or use `--force-space` knowing what it risks ([storage.md](storage.md#free-space)). Nothing was stopped or changed |

For lost keys (`signing.key`, `mas_encryption_secret` / `mas_signing_key.pem`,
or `hookshot_passkey.pem`), mount any unmounted `SECRETS_DIR`, restore from
backup, or—only if no backup exists—run
`./eigenmatrix up --replace-lost signing-key|sign-in-keys|webhooks-key`; see
[recovery.md](recovery.md#5-lost-signing-key-backup-key-or-secrets-key) for
exact consequences and recovery steps. To intentionally build a fresh server
in place, restore a backup (`eigenmatrix restore <archive>`), or delete
`.config.env.server`, empty `DATA_DIR`, and run `eigenmatrix up`.

## When eigenmatrix refuses

`eigenmatrix` stops with the reason when it will not do something. Where each
kind is explained:

- a setting name or value: [concepts.md](concepts.md#nothing-is-silently-ignored);
- **concurrent command lock / settings changed while waiting (`flock`):**
  `waiting for another eigenmatrix to finish...` pauses until the running
  command finishes (Ctrl-C cancels safely). If `config.env`,
  `integrations.env`, `custom/`, or encrypted-secrets state changed while
  waiting or starting, `eigenmatrix` automatically re-execs itself under the
  same lock (up to 3 times; if an external editor or sync tool keeps modifying
  files, or if the first-time server setup happened concurrently, it stops
  without changing anything so you can rerun cleanly; see
  [security.md](security.md#one-eigenmatrix-at-a-time));
- a file of another user where eigenmatrix writes as root:
  [security.md](security.md#loosened-permissions-the-first-command-tightens-them); a
  link or folder where a service's file should be:
  [security.md](security.md#what-a-service-puts-in-its-own-folder);
- checkout changing while root checks permissions: let any running `git pull`
  or `git fetch` finish and retry
  ([security.md](security.md#the-checkout-and-the-settings-files));
- secrets locked after a reboot:
  [security.md](security.md#after-a-reboot);
- a secret setting (`DB_ADMIN_PASSWORD`, `TURN_SHARED_SECRET`,
  `OIDC_CLIENT_SECRET`, `SMTP_PASSWORD`, `REDIS_PASSWORD`, `AI_BOT_API_KEY`,
  `FETCHERY_BOT_ACCESS_TOKEN`, `MUSIC_BOT_ACCESS_TOKEN`,
  `BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD`, `MAUBOT_DB_PASSWORD`, or any other
  setting in [security.md](security.md#secret-settings)) set in two places,
  rejected by PostgreSQL, or unset while still needed;
- an update whose homeserver does not come back:
  [updating.md](updating.md#updating); a rollback blocked by database schema
  compatibility: [updating.md](updating.md#rolling-back);
- registry rate limits ("too many requests"):
  [updating.md](updating.md#checking-for-updates);
- missing data, foreign data, or missing keys:
  [The server's data is not where it was](#the-servers-data-is-not-where-it-was);
- a restore with a wrong key or non-empty target folder:
  [backups.md](backups.md#restoring);
- an account command on the last admin, internal account, bot, or remote user:
  [users.md](users.md#safety-rules);
- `AUTH` switches, MAS migration, or `mas revert`:
  [authentication.md](authentication.md);
- `COMPOSE_PROJECT` collision with another checkout or host port conflicts:
  [setup.md](setup.md#more-than-one-server-on-one-machine).
