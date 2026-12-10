# shellcheck shell=bash
# -------------------------------------------------------------- settings ----

# Every setting config.env and integrations.env may hold, declared once, here.
# Nothing else in eigenmatrix reads a setting with a default of its own:
# apply_settings gives each one its default and checks its value before any
# loader looks at it, and check_settings_files refuses a name in either file
# that is not declared (apart from SETTINGS_PASSTHROUGH and names starting with
# SETTINGS_LOCAL_PREFIX). test/check-settings.sh keeps the table complete: it
# fails when eigenmatrix reads a setting that is not declared, declares one it
# never reads, or when the example files and this table disagree.
# 'eigenmatrix settings' prints it.
#
#   name     BRIDGE_<NAME>... stands for one setting per bridge in
#            KNOWN_BRIDGES, the name in capitals (BRIDGE_WHATSAPP_VERSION)
#   file     server        config.env only
#            integrations  integrations.env
#            -             neither: not a setting (see use)
#   kind     what the value must be, checked whenever it is set, whatever else
#            is switched on (see setting_value_ok); a|b is an enumeration;
#            secret: any text, a secret of another system, which may be kept
#            in the secrets folder instead ('eigenmatrix secrets set'; see
#            "secret settings")
#   default  the value when the setting is unset or empty; - for none
#   use      shown    offered in config.example.env or integrations.example.env
#            advanced accepted and documented in docs/reference.md, left out of
#                     the short quickstart examples
#            hidden   accepted, deliberately not offered in the examples
#            secret   generated into the secrets folder (SECRETS_DIR, one file
#                     each), or put there by an eigenmatrix command; refused in
#                     the files
#   desc     concise plain-English description (rest of the line after use; no
#            single quotes because the table is single-quoted)
SETTINGS_TABLE='
# Identity
HOMESERVER                           server       synapse|tuwunel|continuwuity synapse shown    Matrix homeserver engine: synapse (Python/PostgreSQL with workers and MAS), tuwunel (Rust/RocksDB), or continuwuity (Rust/RocksDB). Permanent after first start.
TUWUNEL_IMAGE                        server       image            -               advanced Override the full Tuwunel container image reference when HOMESERVER=tuwunel.
CONTINUWUITY_IMAGE                   server       image            -               advanced Override the full Continuwuity container image reference when HOMESERVER=continuwuity.
MATRIX_SERVER_NAME                   server       servername       -               shown    Matrix server name used in user IDs (cannot be changed after first start).
MATRIX_HOMESERVER_HOST               server       host             -               shown    Public hostname where the Synapse homeserver answers.
ELEMENT_HOST                         server       host             -               shown    Public hostname for the Element Web client.
ALLOW_EXAMPLE_DOMAIN                 server       bool             false           hidden   Allow example.com domain names (used by tests; skips the placeholder guard).
# What to run
ENABLE_ELEMENT                       server       bool             true            shown    Run the bundled Element Web client.
ENABLE_WELLKNOWN                     server       bool             true            shown    Serve /.well-known/matrix/server and /client lookup files.
ENABLE_FEDERATION                    server       bool             true            shown    Allow federation with other Matrix servers.
TRUSTED_KEY_SERVER                   server       servername       matrix.org      advanced Trusted key server Synapse asks for remote signing keys.
REGISTRATION                         server       closed|invite    closed          shown    Account sign-up policy: closed (admin adds users) or invite (invite codes).
EIGENMATRIX_ADMIN_USER               server       localpart        eigenmatrix-admin advanced Localpart of the internal admin account eigenmatrix uses for Synapse admin API calls.
# Sign-in: Synapse itself, or the Matrix Authentication Service (MAS)
AUTH                                 server       synapse|mas      synapse         shown    Sign-in backend: synapse (built-in) or mas (Matrix Authentication Service).
MAS_HOST                             server       host             -               shown    Public hostname for the Matrix Authentication Service when AUTH=mas.
MAS_PORT                             server       port             8085            advanced Local port published for MAS behind your reverse proxy.
PASSWORDS                            server       bool             true            advanced Allow password sign-in (false requires an OIDC provider).
OIDC_ISSUER                          server       url              -               shown    OpenID Connect issuer URL for external single sign-on.
OIDC_NAME                            server       text             -               advanced Display label shown on the sign-in button for the OIDC provider.
OIDC_CLIENT_ID                       server       text             -               shown    Client ID registered for this server at the OIDC provider.
OIDC_AUTH_METHOD                     server       client_secret_basic|client_secret_post|none client_secret_basic advanced How the OIDC client secret is sent to the provider (client_secret_basic, client_secret_post, or none).
OIDC_SCOPES                          server       scopes           openid,profile,email advanced Comma-separated OIDC scopes requested at sign-in.
OIDC_DISCOVERY                       server       oidc|insecure    oidc            advanced OIDC metadata validation mode: oidc (strict HTTPS) or insecure (private network).
OIDC_LOCALPART_CLAIM                 server       claim            preferred_username advanced OIDC claim mapped to the Matrix username (none to omit).
OIDC_DISPLAYNAME_CLAIM               server       claim            name            advanced OIDC claim mapped to the account display name (none to omit).
OIDC_EMAIL_CLAIM                     server       claim            email           advanced OIDC claim mapped to the account email address (none to omit).
OIDC_SIGNUP                          server       existing|anyone  existing        advanced Whether first OIDC sign-in creates an account: existing only or anyone.
OIDC_ON_CONFLICT                     server       fail|add|replace|set fail        advanced How MAS handles an OIDC username matching an existing account (fail, add, replace, or set).
OIDC_BACKCHANNEL_LOGOUT              server       do_nothing|logout_browser_only|logout_all do_nothing advanced Back-channel logout behavior when the OIDC provider signs a user out.
# Where things live
DATA_DIR                             server       path             ./data          shown    Directory holding all server state: database, media, and generated configuration.
MEDIA_DIR                            server       path             -               advanced Separate directory outside DATA_DIR for the Synapse media store (must exist beforehand).
SECRETS_DIR                          server       path             -               advanced Directory holding generated secrets and keys (defaults to DATA_DIR/secrets).
SECRETS_IDENTITY                     server       path             -               advanced Path to the age private key file that unlocks encrypted secrets at boot.
SECRETS_IDENTITY_COMMAND             server       text             -               advanced Command that prints the age private key to unlock encrypted secrets at boot.
SECRETS_IDENTITY_TIMEOUT             server       count            60              advanced Timeout in seconds for SECRETS_IDENTITY_COMMAND.
SECRETS_LOCKED_COMMAND               server       text             -               advanced Notification command run once per boot when encrypted secrets cannot unlock automatically.
SECRETS_LOCKED_TIMEOUT               server       count            60              advanced Timeout in seconds for SECRETS_LOCKED_COMMAND.
BACKUP_DIR                           server       path             ./backups       shown    Directory where eigenmatrix backup writes archives.
BACKUP_KEEP                          server       count            -               shown    Number of newest backup archives to keep (empty keeps all).
BACKUP_MAX_AGE_DAYS                  server       days             8               advanced Days before doctor warns that the last backup is stale (0 disables the check).
BACKUP_COORDINATED                   server       bool             false           advanced Stop services during backup for a point-in-time archive instead of live backup.
DISK_WARN_PERCENT                    server       percent          15              advanced Free disk space or inode percentage below which doctor warns (0 disables).
DISK_FAIL_PERCENT                    server       percent          5               advanced Free disk space or inode percentage below which doctor fails (0 disables).
BACKUP_ENCRYPT_TO                    server       recipients       -               advanced Space-separated age public keys or recipients file path for encrypted backups.
BACKUP_IDENTITY                      server       path             -               advanced Path to an age private key file on this host for verifying and restoring encrypted backups.
RUN_UID                              server       id               -               shown    Unprivileged user ID that containers run as (must not be 0).
RUN_GID                              server       id               -               shown    Unprivileged group ID that containers run as.
BIND_SELINUX_LABEL                   server       off|shared       off             advanced Apply shared SELinux container labels (:z and chcon) to bind mounts and secrets.
# Database
DATABASE                             server       bundled|external bundled         advanced PostgreSQL mode: bundled container or external server.
DB_HOST                              server       dbhost           -               advanced Hostname or IP of the external PostgreSQL server reachable from containers.
DB_PORT                              server       port             5432            advanced TCP port of the external PostgreSQL server.
DB_ADMIN_USER                        server       text             -               advanced External PostgreSQL role used to create per-service roles and databases.
DB_ADMIN_PASSWORD                    server       secret           -               advanced Password for DB_ADMIN_USER (or keep in the secrets folder via secrets set).
DB_ADMIN_DATABASE                    server       text             postgres        advanced Database name DB_ADMIN_USER connects to when running admin queries.
DB_SSLMODE                           server       disable|require|verify-ca|verify-full - advanced TLS verification mode for external PostgreSQL (defaults to disable on private networks, verify-full otherwise).
DB_SSL_CA                            server       path             -               advanced Path to a PEM CA certificate for verifying the external PostgreSQL server.
DB_NAME                              server       text             synapse         advanced Base database name on external PostgreSQL (prefixes MAS and bridge databases).
# Network & Reverse Proxy
PROXY_MODE                           server       external|bundled external        shown    Reverse proxy mode: external (bring your own NPM, Caddy, nginx, or Traefik) or bundled (built-in Traefik v3 with automatic ACME HTTPS).
PROXY_ACME_EMAIL                     server       text             -               shown    Contact email for ACME / Lets Encrypt certificates when PROXY_MODE=bundled.
PROXY_ACME_CHALLENGE                 server       http|tls|dns     http            shown    ACME challenge when PROXY_MODE=bundled: http (port 80), tls (TLS-ALPN-01 on port 443), or dns (Lego DNS-01 provider).
PROXY_ACME_DNS_PROVIDER              server       text             -               shown    Lego DNS-01 provider code when PROXY_ACME_CHALLENGE=dns (such as cloudflare, route53, duckdns, porkbun, or hetzner).
PROXY_HTTP_PORT                      server       port             80              shown    Public host HTTP port published by bundled Traefik v3 (use a custom port such as 18080 on Unraid if port 80 is in use).
PROXY_HTTPS_PORT                     server       port             443             shown    Public host HTTPS port published by bundled Traefik v3 (use a custom port such as 18443 on Unraid if port 443 is in use).
PROXY_TRUSTED_PROXIES                server       cidrlist         -               advanced Comma-separated upstream CDN or load-balancer CIDRs trusted by bundled Traefik v3 for forwarded headers.
TRAEFIK_IMAGE                        server       image            -               advanced Override the full bundled Traefik v3 container image reference.
BIND_ADDRESS                         server       ipv4             127.0.0.1       shown    Host IPv4 address where web ports bind (127.0.0.1 for a local reverse proxy).
SYNAPSE_PORT                         server       port             8008            shown    Local port forwarding to the Synapse homeserver.
ELEMENT_PORT                         server       port             8080            shown    Local port forwarding to the Element Web client.
WELLKNOWN_PORT                       server       port             8081            shown    Local port forwarding to the /.well-known/matrix/* server.
PROXY_NETWORK                        server       dockernet        -               shown    Existing Docker network shared with a containerized reverse proxy (skips publishing web ports).
PROXY_CONTAINER                      server       container        -               shown    Name of the reverse proxy container to attach automatically to PROXY_NETWORK.
PROXY_TLS                            server       bool             false           shown    Serve HTTPS with a stack-managed certificate between the reverse proxy and the edge container.
PROXY_TLS_NAMES                      server       tlsnames         -               advanced Comma-separated hostnames or IPs added to the PROXY_TLS certificate.
PROXY_TRUSTED                        server       cidrlist         -               advanced Comma-separated proxy IP addresses or CIDRs trusted for X-Forwarded-For.
NETWORK_SUBNET                       server       subnet           -               advanced Private IPv4 CIDR (/16 to /28) for the internal Docker network.
EXTRA_CA_FILE                        server       path             -               advanced Path to a PEM file of extra certificate authorities trusted by Synapse and MAS.
MAX_UPLOAD_SIZE                      server       size             50M             shown    Maximum file upload size accepted by Synapse and the edge proxy.
# What the homeserver does for the people on it
PRESENCE                             server       bool             true            advanced Show users as online, idle, or offline.
ROOM_DIRECTORY_PUBLIC                server       bool             false           advanced Allow reading the public room directory without signing in or over federation.
PROFILES_PUBLIC                      server       bool             true            advanced Allow anyone to look up user display names and avatars (false limits lookups to local users sharing a room).
URL_PREVIEWS                         server       bool             false           advanced Fetch posted URLs on the server to generate link previews (blocks private addresses).
REMOTE_MEDIA_KEEP_DAYS               server       count            -               advanced Days to keep unopened remote media copies (empty keeps them indefinitely).
# Synapse workers (optional single-host scaling; docs/workers.md)
SYNAPSE_TOPOLOGY                     server       topology         standard        advanced Synapse worker topology preset (standard, lightweight, client, federation, media, bridge, balanced, high-throughput, custom, or custom:<name>).
SYNAPSE_TOPOLOGY_REVISION            server       text             -               advanced Pinned topologies.json registry revision last applied for a preset.
SYNAPSE_WORKERS                      server       workers          0               advanced Number of Synapse generic_worker containers (0 to 8) load-balanced by edge for client sync, client requests, and incoming federation.
SYNAPSE_CLIENT_WORKERS               server       workers          0               advanced Number of dedicated client/sync worker containers (0 to 8, synapse-client-1..N; mutually exclusive with SYNAPSE_WORKERS).
SYNAPSE_FEDERATION_READERS           server       workers4         0               advanced Number of dedicated inbound federation reader worker containers (0 to 4, synapse-federation-reader-1..N).
SYNAPSE_FEDERATION_SENDERS           server       workers4         0               advanced Number of sharded outbound federation sender worker containers (0 to 4).
SYNAPSE_FEDERATION_SENDER            server       bool             false           advanced Run a dedicated outbound federation sender worker (synapse-federation-sender).
SYNAPSE_EVENT_PERSISTERS             server       workers4         0               advanced Number of dedicated event persistence worker containers (0 to 4, synapse-event-persister-1..N).
SYNAPSE_MEDIA_WORKER                 server       bool             false           advanced Run a dedicated Synapse media_repository worker (synapse-media-worker) handling uploads, downloads, thumbnails, and URL previews.
SYNAPSE_APPSERVICE_WORKER            server       bool             false           advanced Run a dedicated Synapse appservice notification worker (synapse-appservice-worker) for bridges and bots.
SYNAPSE_BACKGROUND_WORKER            server       bool             false           advanced Run a dedicated Synapse background worker (synapse-background-worker) for background tasks, pushers, user directory, and appservice notifications.
SYNAPSE_STREAM_WRITERS_MODE          server       swmode           auto            advanced How Synapse stream writers are assigned: auto (derived from topology), main (keep non-media writers on main), or offload (offload eligible writers to workers).
SYNAPSE_WORKER_MEM_LIMIT             server       memlimit         -               advanced Optional Docker memory limit for each Synapse worker container (- for unlimited, or 256m to 32g).
SYNAPSE_MAIN_MEM_LIMIT               server       memlimit         -               advanced Optional Docker memory limit for the Synapse main container (- for unlimited, or 256m to 64g).
SYNAPSE_WORKER_CPUS                  server       cpulimit         -               advanced Optional Docker CPU limit for each Synapse worker container (- for unlimited, or 0.25 to 32).
SYNAPSE_DB_CP_MIN                    server       dbpool           5               advanced Minimum PostgreSQL connection pool size (cp_min, 1 to 50) per Synapse process.
SYNAPSE_DB_CP_MAX                    server       dbpool_auto      auto            advanced Maximum PostgreSQL connection pool size (cp_max) per Synapse process: auto (10 for <=4 workers, 8 for 5-8, 7 for 9+) or 1 to 50.
# Redis / Valkey replication bus (docs/workers.md)
REDIS_MODE                           server       redismode        auto            advanced Redis bus mode: auto (managed when required, disabled otherwise), disabled, managed (bundled Valkey), or external.
REDIS_EXPLICIT                       server       bool             false           advanced Retain managed or external Redis even when no enabled component requires it.
VALKEY_IMAGE                         server       image            -               advanced Override the full Valkey replication bus container image reference.
VALKEY_PERSISTENCE                   server       valkeypersist    none            advanced Managed Valkey persistence mode: none (in-memory only), rdb (snapshots), or aof (append-only file).
VALKEY_MAXMEMORY                     server       valkeymem        256m            advanced Memory limit for the managed Valkey container (64m to 8g).
REDIS_HOST                           server       dbhost           -               advanced Hostname or IP address of the external Redis or Valkey server reachable from containers.
REDIS_PORT                           server       port             6379            advanced TCP port of the external Redis or Valkey server.
REDIS_USERNAME                       server       redisuser        -               advanced Optional Redis 6+ ACL username for authenticating to the external Redis server (requires REDIS_PASSWORD).
REDIS_DB                             server       redisdb          0               advanced Logical Redis database index (0 to 15) for the external Redis server.
REDIS_TLS                            server       redistls         auto            advanced TLS mode for external Redis: auto (false on private networks, true on public hosts), true, or false (private network only).
REDIS_TLS_CA                         server       path             -               advanced Path to a PEM CA certificate file for verifying the external Redis server TLS certificate.
REDIS_TLS_CLIENT_CERT                server       path             -               advanced Path to a PEM client certificate file for mutual TLS with the external Redis server (requires REDIS_TLS_CLIENT_KEY).
REDIS_NETWORK                        server       dockernet        -               advanced Existing external Docker network attached to Synapse and workers to reach a local external Redis container.
# Email: the account the server sends it through (docs/email.md)
SMTP_HOST                            server       mailhost         -               advanced Mail server hostname for password resets, address verification, and notifications.
SMTP_PORT                            server       port             -               advanced Mail server TCP port (defaults from SMTP_TLS: 587, 465, or 25).
SMTP_TLS                             server       starttls|tls|none starttls       advanced Mail transport security: starttls, tls, or none (private network only).
SMTP_USER                            server       text             -               advanced Username for authenticating to the SMTP server.
SMTP_FROM                            server       mailfrom         -               advanced Sender address shown on outgoing emails (such as `Matrix <matrix@example.com>`).
EMAIL_NOTIFICATIONS                  server       bool             false           advanced Send email notifications for missed messages.
# Voice and video calls: the bundled relay, or one you run
ENABLE_COTURN                        server       bool             false           shown    Run the bundled coturn TURN relay for classic one-to-one voice and video calls.
COTURN_HOST                          server       host             -               shown    Public DNS hostname of the bundled TURN relay (must resolve directly, not proxied).
COTURN_PORT                          server       port             3478            advanced Listening port (TCP and UDP) for the bundled TURN relay.
COTURN_RELAY_PORTS                   server       portrange        49160-49459     advanced UDP port range forwarded for coturn media relay traffic.
COTURN_EXTERNAL_IP                   server       externalip       detect          advanced Public address announced by coturn: detect, a fixed IPv4/IPv6 or public/private pair, or a DNS name to follow.
COTURN_ADDRESS_CHECK                 server       count            60              advanced Seconds between external address checks when COTURN_EXTERNAL_IP is detect or a DNS name.
COTURN_NETWORK                       server       host|bridge      host            advanced Docker network mode for coturn: host or bridge.
COTURN_ALLOWED_PEER_IP               server       iplist           -               advanced Comma-separated private IP addresses or ranges coturn is allowed to relay to.
TURN_URIS                            server       text             -               advanced Comma-separated URIs of an external TURN relay you already run.
TURN_SHARED_SECRET                   server       secret           -               advanced Shared auth secret for the external TURN relay (or keep via secrets set).
# Group calls and Element X calls
ENABLE_CALLS                         server       bool             false           shown    Run LiveKit and lk-jwt-service for group calls and Element X calls (MatrixRTC).
CALLS_HOST                           server       host             -               shown    Public hostname for MatrixRTC call services behind your reverse proxy.
CALLS_PORT                           server       port             8082            advanced Local port forwarding HTTPS/WebSocket call traffic to the calls proxy.
CALLS_TCP_PORT                       server       port             7881            advanced Direct TCP media port forwarded on your router to LiveKit.
CALLS_UDP_PORT                       server       port             7882            advanced Direct UDP media port forwarded on your router to LiveKit.
CALLS_PUBLIC_IP                      server       ipv4             -               advanced Fixed public IPv4 for LiveKit ICE candidates (empty discovers automatically).
CALLS_PROXY_ADDRESS                  server       proxyaddr        -               advanced Override IP address (or host-gateway) for call containers to reach your public hostnames without NAT loopback.
# The web client (Element Web)
ELEMENT_BRAND                        server       text             Element         advanced Brand name displayed throughout the Element Web interface.
ELEMENT_THEME                        server       light|dark       dark            advanced Default Element Web theme (light or dark) when the browser states no preference.
ELEMENT_SERVER_CHOICE                server       bool             false           advanced Allow users to sign in to a different homeserver from this Element Web instance.
ELEMENT_PERMALINK_PREFIX             server       weburl           -               advanced Base HTTPS URL for share links in Element Web (empty uses matrix.to).
ELEMENT_ROOM_DIRECTORY_SERVERS       server       serverlist       -               advanced Comma-separated server names offered in Element Web room directory.
ELEMENT_INTEGRATIONS                 server       off|element      off             advanced Element Web integration manager: off or element (hosted integration manager).
ELEMENT_JITSI_DOMAIN                 server       host             -               advanced Jitsi Meet hostname for Element Web group calls when ENABLE_CALLS=false.
ELEMENT_LOGO                         server       assetname        -               advanced Filename in custom/element-assets/ used as the Element Web sign-in logo.
ELEMENT_BACKGROUND                   server       assetname        -               advanced Filename in custom/element-assets/ used as the Element Web sign-in background.
# Additional web clients
ENABLE_HYDROGEN                      server       bool             false           advanced Run the Hydrogen lightweight Matrix web client on its own subdomain.
HYDROGEN_HOST                        server       host             -               advanced Public hostname for the Hydrogen web client (must be unique across services).
HYDROGEN_PORT                        server       port             8091            advanced Local port forwarding to the Hydrogen web client.
HYDROGEN_VERSION                     server       tag              -               advanced Pin the Hydrogen web client container version tag.
HYDROGEN_IMAGE                       server       image            -               advanced Override the full Hydrogen web client container image reference.
ENABLE_CINNY                         server       bool             false           advanced Run the Cinny Matrix web client on its own subdomain.
CINNY_HOST                           server       host             -               advanced Public hostname for the Cinny web client (must be unique across services).
CINNY_PORT                           server       port             8092            advanced Local port forwarding to the Cinny web client.
CINNY_VERSION                        server       tag              -               advanced Pin the Cinny web client container version tag.
CINNY_IMAGE                          server       image            -               advanced Override the full Cinny web client container image reference.
ENABLE_SABLE                         server       bool             false           advanced Run the Sable Matrix web client on its own subdomain.
SABLE_HOST                           server       host             -               advanced Public hostname for the Sable web client (must be unique across services).
SABLE_PORT                           server       port             8093            advanced Local port forwarding to the Sable web client.
SABLE_VERSION                        server       tag              -               advanced Pin the Sable web client container version tag.
SABLE_IMAGE                          server       image            -               advanced Override the full Sable web client container image reference.
ENABLE_SCHILDICHAT                   server       bool             false           advanced Run the SchildiChat Web client on its own subdomain.
SCHILDICHAT_HOST                     server       host             -               advanced Public hostname for the SchildiChat Web client (must be unique across services).
SCHILDICHAT_PORT                     server       port             8094            advanced Local port forwarding to the SchildiChat Web client.
SCHILDICHAT_VERSION                  server       tag              -               advanced Pin the SchildiChat Web client container version tag.
SCHILDICHAT_IMAGE                    server       image            -               advanced Override the full SchildiChat Web client container image reference.
ENABLE_FLUFFYCHAT                    server       bool             false           advanced Run the FluffyChat Web client on its own subdomain.
FLUFFYCHAT_HOST                      server       host             -               advanced Public hostname for the FluffyChat Web client (must be unique across services).
FLUFFYCHAT_PORT                      server       port             8095            advanced Local port forwarding to the FluffyChat Web client.
FLUFFYCHAT_VERSION                   server       tag              -               advanced Pin the FluffyChat Web client container version tag.
FLUFFYCHAT_IMAGE                     server       image            -               advanced Override the full FluffyChat Web client container image reference.
ENABLE_COMMET                        server       bool             false           advanced Run the Commet Web client static bundle on its own subdomain.
COMMET_HOST                          server       host             -               advanced Public hostname for the Commet Web client (must be unique across services).
COMMET_PORT                          server       port             8096            advanced Local port forwarding to the Commet Web client.
COMMET_VERSION                       server       tag              -               advanced Select the Commet Web static bundle release version.
COMMET_IMAGE                         server       image            -               advanced Override the nginx container image reference serving the Commet Web static bundle.
ENABLE_WIZARDCHAT                    server       bool             false           advanced Run the WizardChat Matrix web client on its own subdomain.
WIZARDCHAT_HOST                      server       host             -               advanced Public hostname for the WizardChat web client (must be unique across services).
WIZARDCHAT_PORT                      server       port             8097            advanced Local port forwarding to the WizardChat web client.
WIZARDCHAT_VERSION                   server       tag              -               advanced Pin the WizardChat web client container version tag.
WIZARDCHAT_IMAGE                     server       image            -               advanced Override the full WizardChat web client container image reference.
# Push notifications and UnifiedPush
ENABLE_SYGNAL                        server       bool             false           advanced Run the Sygnal Matrix push notification gateway behind edge.
SYGNAL_IMAGE                         server       image            -               advanced Override the full Sygnal push gateway container image reference.
SYGNAL_HOST                          server       host             -               advanced Public hostname for the Sygnal push notification gateway (required when ENABLE_SYGNAL=true).
SYGNAL_PORT                          server       port             8088            advanced Local port forwarding push notifications to Sygnal.
ENABLE_NTFY                          server       bool             false           advanced Run the ntfy UnifiedPush and push notification server behind edge.
NTFY_IMAGE                           server       image            -               advanced Override the full ntfy container image reference.
NTFY_HOST                            server       host             -               advanced Public hostname for the ntfy UnifiedPush server (required when ENABLE_NTFY=true).
NTFY_PORT                            server       port             8089            advanced Local port forwarding HTTP and WebSocket traffic to ntfy.
NTFY_AUTH_DEFAULT_ACCESS             server       deny-all|write-only|read-write deny-all advanced Default ntfy topic access policy for unauthenticated users (deny-all, write-only, or read-write).
NTFY_UPSTREAM_BASE_URL               server       url              https://ntfy.sh advanced Optional upstream ntfy server URL for iOS UnifiedPush polling (empty disables upstream forwarding).
# Versions
UPDATE_CHANNEL                       server       release|latest   release         shown    Component update source: release (tested components.lock) or latest (upstream registries).
SYNAPSE_VERSION                      server       tag              -               advanced Pin the Synapse version tag (overrides versions.lock and update).
SYNAPSE_IMAGE                        server       image            -               advanced Override the full Synapse container image reference.
ELEMENT_VERSION                      server       tag              -               advanced Pin the Element Web version tag.
ELEMENT_IMAGE                        server       image            -               advanced Override the full Element Web container image reference.
POSTGRES_MAJOR                       server       count            17              advanced Major PostgreSQL version for the bundled database container.
POSTGRES_IMAGE                       server       image            -               advanced Override the full PostgreSQL container image reference.
NGINX_IMAGE                          server       image            -               advanced Override the full nginx container image reference used for edge, lookup, and calls proxy.
COTURN_VERSION                       server       tag              -               advanced Pin the coturn version tag.
COTURN_IMAGE                         server       image            -               advanced Override the full coturn container image reference.
LIVEKIT_VERSION                      server       tag              -               advanced Pin the LiveKit server version tag.
LIVEKIT_IMAGE                        server       image            -               advanced Override the full LiveKit server container image reference.
LK_JWT_VERSION                       server       tag              -               advanced Pin the lk-jwt-service version tag.
LK_JWT_IMAGE                         server       image            -               advanced Override the full lk-jwt-service container image reference.
MAS_VERSION                          server       tag              -               advanced Pin the Matrix Authentication Service version tag.
MAS_IMAGE                            server       image            -               advanced Override the full Matrix Authentication Service container image reference.
HEALTH_TIMEOUT                       server       count            600             advanced Seconds update, rollback, restore, and coordinated backup wait for services to become healthy.
COMPOSE_PROJECT                      server       project          matrix          advanced Docker Compose project name and container prefix (change to run multiple stacks).
# Logs of the services
LOG_MAX_SIZE                         server       size             10M             advanced Maximum size per Docker json-file log before rotation.
LOG_MAX_FILES                        server       count            5               advanced Maximum number of rotated Docker json-file logs kept per service.
SYNAPSE_LOG_LEVEL                    server       info|warning|debug info          advanced Synapse log verbosity: info, warning, or debug (troubleshooting only).
# Bridges
BRIDGE_<NAME>                        integrations bool             false           shown    Enable this bridge (true or false).
BRIDGE_<NAME>_VERSION                integrations tag              -               advanced Pin the version tag for this bridge.
BRIDGE_<NAME>_IMAGE                  integrations image            -               advanced Override the full container image reference for this bridge.
BRIDGE_<NAME>_USERS                  integrations bridgeusers      all             shown    Who may log in to this bridge: all local users, or Matrix IDs and *:domain patterns.
BRIDGE_<NAME>_ADMINS                 integrations bridgeadmins     -               shown    Admins for this bridge (Matrix IDs, *:domain, or none; defaults to BRIDGE_ADMIN).
BRIDGE_<NAME>_RELAY                  integrations bool             false           advanced Allow bridge relay mode so one login relays messages from other room members.
BRIDGE_<NAME>_HISTORY                integrations history          -               shown    Backfill history for newly bridged rooms: none, recent, or a message count.
BRIDGE_<NAME>_ENCRYPTION             integrations off|on|required  -               advanced Per-bridge end-to-bridge encryption override (off, on, or required).
BRIDGE_ADMIN                         integrations bridgeadmins     -               shown    Default bridge admins (Matrix IDs, *:domain, or none) for bridges without their own admins setting.
BRIDGE_ENCRYPTION                    integrations off|on|required  off             shown    Default end-to-bridge encryption mode for bridges: off, on, or required.
BRIDGE_DOUBLE_PUPPET                 integrations bool             false           shown    Enable double puppeting so messages sent from native apps appear as your Matrix account.
BRIDGE_DOUBLE_PUPPET_USERS           integrations localusers       -               shown    Space- or comma-separated local Matrix user IDs allowed to use double puppeting.
BRIDGE_DOUBLE_PUPPET_ADMINS          integrations bool             false           advanced Allow server admins to be listed in BRIDGE_DOUBLE_PUPPET_USERS.
BRIDGE_IMESSAGE_USER                 integrations userid           -               shown    The single Matrix user ID served by the iMessage bridge.
BRIDGE_IMESSAGE_BLUEBUBBLES_URL      integrations text             -               shown    Reachable BlueBubbles Server URL (http:// or https:// host:port) on your Mac for iMessage.
BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD integrations secret           -               shown    BlueBubbles Server password for iMessage (or keep via secrets set).
BRIDGE_TELEGRAM_API_ID               integrations apiid            -               shown    Telegram API api_id number required when BRIDGE_TELEGRAM=true.
BRIDGE_IRC_OWNER                     integrations userid           -               advanced Matrix user ID of the Heisenbridge IRC owner (defaults to first Matrix ID in BRIDGE_ADMIN, or first local user to DM the bot).
BRIDGE_IRC_PORT                      integrations port             9898            advanced Internal appservice TCP port used by Heisenbridge inside the stack network.
BRIDGE_IRC_IDENTD                    integrations bool             false           advanced Enable Heisenbridge built-in identd service on port 113.
BRIDGE_EMAIL_DOMAIN                  integrations host             -               advanced Email domain for bridged Postmoogle mailboxes (defaults to MATRIX_SERVER_NAME).
BRIDGE_EMAIL_SMTP_PORT               integrations port             2525            advanced Local SMTP TCP port published for incoming Postmoogle email.
BRIDGE_EMAIL_MAX_SIZE                integrations count            10              advanced Maximum email size in megabytes accepted by Postmoogle.
BRIDGE_EMAIL_RELAY_HOST              integrations mailhost         -               advanced Optional outbound SMTP relay hostname for Postmoogle.
BRIDGE_EMAIL_RELAY_PORT              integrations port             587             advanced Outbound SMTP relay TCP port for Postmoogle when BRIDGE_EMAIL_RELAY_HOST is set.
BRIDGE_EMAIL_RELAY_USERNAME          integrations text             -               advanced Optional outbound SMTP relay username for Postmoogle.
# Webhooks into rooms
ENABLE_WEBHOOKS                      integrations bool             false           shown    Run matrix-hookshot to post incoming HTTP webhooks into Matrix rooms.
WEBHOOKS_HOST                        integrations host             -               shown    Public hostname used in generated webhook URLs.
WEBHOOKS_PORT                        integrations port             8084            shown    Local port forwarding webhook requests to matrix-hookshot.
WEBHOOKS_ALLOW_JS                    integrations bool             false           advanced Allow sandboxed JavaScript transformations on incoming webhook payloads.
WEBHOOKS_GITHUB                      integrations bool             false           advanced Enable native GitHub App integration in matrix-hookshot.
WEBHOOKS_GITHUB_APP_ID               integrations text             -               advanced GitHub App ID required when WEBHOOKS_GITHUB=true.
WEBHOOKS_GITHUB_KEY_FILE             integrations path             -               advanced Path to the GitHub App private key PEM file (staged into SECRETS_DIR/hookshot_github.pem).
WEBHOOKS_GITHUB_OAUTH_CLIENT_ID      integrations text             -               advanced Optional GitHub App OAuth client ID for user sign-in via /bridge_oauth/.
WEBHOOKS_GITLAB                      integrations bool             false           advanced Enable native GitLab integration in matrix-hookshot.
WEBHOOKS_GITLAB_URL                  integrations url              https://gitlab.com advanced Base URL of the GitLab instance (defaults to https://gitlab.com; supports self-hosted GitLab).
WEBHOOKS_JIRA                        integrations bool             false           advanced Enable native Jira integration in matrix-hookshot.
WEBHOOKS_JIRA_OAUTH_CLIENT_ID        integrations text             -               advanced Optional Jira Cloud OAuth client ID for user sign-in via /bridge_oauth/.
WEBHOOKS_VERSION                     integrations tag              -               advanced Pin the matrix-hookshot version tag.
WEBHOOKS_IMAGE                       integrations image            -               advanced Override the full matrix-hookshot container image reference.
# Bots and moderation
ENABLE_DRAUPNIR                      integrations bool             false           advanced Run the Draupnir Matrix moderation bot.
DRAUPNIR_IMAGE                       integrations image            -               advanced Override the full Draupnir container image reference.
DRAUPNIR_USERNAME                    integrations text             draupnir        advanced Localpart of the dedicated Synapse admin bot user used by Draupnir.
DRAUPNIR_MANAGEMENT_ROOM             integrations text             -               advanced Management room ID or alias for Draupnir (empty auto-creates a private management room and records its room ID in DATA_DIR/draupnir/management_room).
DRAUPNIR_PROTECT_ALL_JOINED          integrations bool             true            advanced Protect every room Draupnir joins automatically.
DRAUPNIR_AUTOJOIN                    integrations bool             true            advanced Automatically join rooms when invited by a member of the Draupnir management room.
ENABLE_MAUBOT                        integrations bool             false           advanced Run the Maubot modular Matrix bot host behind edge.
MAUBOT_IMAGE                         integrations image            -               advanced Override the full Maubot container image reference.
MAUBOT_HOST                          integrations host             -               advanced Public hostname for Maubot management UI and plugin endpoints (required when ENABLE_MAUBOT=true).
MAUBOT_PORT                          integrations port             8090            advanced Local port forwarding HTTP requests to Maubot.
MAUBOT_ADMIN_USER                    integrations text             admin           advanced Username for the Maubot management UI administrator account.
ENABLE_FORGEJO_BOT                   integrations bool             false           advanced Enable non-webhook Forgejo OAuth integration template for Maubot (requires ENABLE_MAUBOT=true).
FORGEJO_URL                          integrations url              -               advanced Base URL of the Forgejo instance used by the Maubot Forgejo bot (required when ENABLE_FORGEJO_BOT=true).
FORGEJO_OAUTH_CLIENT_ID              integrations text             -               advanced OAuth2 client ID registered on Forgejo for the Maubot Forgejo bot (required when ENABLE_FORGEJO_BOT=true).
ENABLE_AI_BOT                        integrations bool             false           advanced Run the Baibot AI chatbot on this Matrix server.
AI_BOT_IMAGE                         integrations image            -               advanced Override the full Baibot container image reference.
AI_BOT_USERNAME                      integrations text             ai              advanced Localpart of the dedicated Synapse bot user used by Baibot.
AI_BOT_PROVIDER                      integrations openai|anthropic|ollama|openai-compatible openai advanced AI provider backend for Baibot: openai, anthropic, ollama, or openai-compatible.
AI_BOT_BASE_URL                      integrations url              -               advanced Base API URL for the Baibot AI provider (required for ollama and openai-compatible).
AI_BOT_MODEL                         integrations text             gpt-4o-mini     advanced Model identifier used by Baibot for text generation.
AI_BOT_ALLOWED_USERS                 integrations text             -               advanced Space- or comma-separated Matrix user patterns allowed to use Baibot (empty defaults to local server users).
ENABLE_FETCHERY_BOT                  integrations bool             false           advanced Run the Fetchery Matrix bot for media requests, approvals, and download webhooks.
FETCHERY_BOT_IMAGE                   integrations image            -               advanced Override the full Fetchery Matrix bot container image reference.
FETCHERY_BOT_VERSION                 integrations tag              -               advanced Pin the Fetchery Matrix bot version tag.
FETCHERY_BOT_USERNAME                integrations text             fetchery        advanced Localpart of the Matrix bot account used by the Fetchery bot.
FETCHERY_URL                         integrations url              -               advanced Base URL of the Fetchery API reachable from fetchery-bot (required when ENABLE_FETCHERY_BOT=true).
FETCHERY_PUBLIC_URL                  integrations url              -               advanced Optional public Fetchery URL used for user-facing links in Matrix messages.
FETCHERY_NETWORK                     integrations dockernet        -               advanced Optional existing Docker network shared with a local Fetchery container (skips publishing the loopback webhook port).
FETCHERY_BOT_NOTIFY_ROOM             integrations text             -               advanced Optional Matrix room ID or alias for Fetchery download and status notifications.
FETCHERY_BOT_APPROVERS_ROOM          integrations text             -               advanced Optional Matrix room ID or alias for Fetchery request approval prompts.
FETCHERY_BOT_ALLOWED_ROOMS           integrations text             -               advanced Optional comma-separated Matrix room IDs where Fetchery bot commands are allowed.
FETCHERY_BOT_ALLOWED_SENDERS         integrations text             -               advanced Optional comma-separated @user:server or :domain allowlist for Fetchery bot commands (empty defaults to :MATRIX_SERVER_NAME).
FETCHERY_BOT_AUTO_JOIN               integrations bool             false           advanced Automatically join rooms when invited by an allowed sender.
FETCHERY_BOT_WEBHOOK_PORT            integrations port             8098            advanced Loopback host port (127.0.0.1) forwarding Fetchery webhooks to fetchery-bot when PROXY_NETWORK and FETCHERY_NETWORK are unset.
ENABLE_MUSIC_BOT                     integrations bool             false           advanced Run the network-isolated Matrix Music Bot for Element Call rooms (requires ENABLE_CALLS=true).
MUSIC_BOT_IMAGE                      integrations image            -               advanced Override the full Matrix Music Bot container image reference.
MUSIC_BOT_VERSION                    integrations tag              -               advanced Pin the Matrix Music Bot version tag.
MUSIC_BOT_USERNAME                   integrations text             musicbot        advanced Localpart of the Matrix bot account used by Matrix Music Bot.
MUSIC_BOT_AUTO_ACCEPT_INVITES        integrations bool             false           advanced Automatically accept room invitations in Matrix Music Bot.
MUSIC_BOT_CACHE_MAX_MB               integrations count            1024            advanced Maximum on-disk audio cache size in MiB for Matrix Music Bot (200 to 10240).
MUSIC_BOT_MEDIA_NETWORK              integrations dockernet        -               advanced Optional existing Docker network attached only to music-bot for reaching local media servers (never attached to Synapse).
MUSIC_BOT_ADMIN_USERS                integrations text             -               advanced Optional comma-separated Matrix user IDs always granted bot admin privileges (empty inherits BRIDGE_ADMIN when set).
MUSIC_BOT_REQUEST_POLICY             integrations everyone|allowlist|mods everyone advanced Default room policy for who can request and play songs (overridable per room via !perms).
MUSIC_BOT_CONTROL_POLICY             integrations everyone|allowlist|mods mods     advanced Default room policy for who can stop, skip, clear, or adjust volume (overridable per room via !perms).
# Generated into the secrets folder (SECRETS_DIR), never set in the files
# (OIDC_CLIENT_SECRET, SMTP_PASSWORD and BRIDGE_TELEGRAM_API_HASH are
# not generated, and the database passwords of the parts, SYNAPSE_DB_PASSWORD,
# MAS_DB_PASSWORD and BRIDGE_<NAME>_DB_PASSWORD, may be given instead: the
# commands "eigenmatrix secrets set <NAME>" and, for
# SMTP_PASSWORD, "eigenmatrix email password" put them there)
POSTGRES_PASSWORD                    -            -                -               secret   Generated superuser password for the bundled PostgreSQL container.
REGISTRATION_SHARED_SECRET           -            -                -               secret   Generated shared secret Synapse uses for admin-driven account creation.
HOMESERVER_REGISTRATION_TOKEN        -            -                -               secret   Generated invite registration token for Tuwunel or Continuwuity when REGISTRATION=invite.
MACAROON_SECRET_KEY                  -            -                -               secret   Generated signing key for Synapse access macaroons.
FORM_SECRET                          -            -                -               secret   Generated secret protecting Synapse web form submissions.
COTURN_SHARED_SECRET                 -            -                -               secret   Generated shared authentication secret between Synapse and bundled coturn.
LIVEKIT_API_KEY                      -            -                -               secret   Generated API key ID for LiveKit and lk-jwt-service.
LIVEKIT_API_SECRET                   -            -                -               secret   Generated API signing secret for LiveKit and lk-jwt-service.
CALLS_AS_TOKEN                       -            -                -               secret   Generated appservice token used by lk-jwt-service to call Synapse.
CALLS_HS_TOKEN                       -            -                -               secret   Generated homeserver token used by Synapse to call lk-jwt-service.
WEBHOOKS_AS_TOKEN                    -            -                -               secret   Generated appservice token used by matrix-hookshot to call Synapse.
WEBHOOKS_HS_TOKEN                    -            -                -               secret   Generated homeserver token used by Synapse to call matrix-hookshot.
EIGENMATRIX_AS_TOKEN                 -            -                -               secret   Generated appservice token for the internal eigenmatrix admin integration.
EIGENMATRIX_HS_TOKEN                 -            -                -               secret   Generated homeserver token for the internal eigenmatrix admin integration.
EIGENMATRIX_ADMIN_TOKEN              -            -                -               secret   Generated access token for the internal eigenmatrix admin account.
DOUBLE_PUPPET_AS_TOKEN               -            -                -               secret   Generated shared appservice token for bridge double puppeting.
DOUBLE_PUPPET_HS_TOKEN               -            -                -               secret   Generated shared homeserver token for bridge double puppeting.
DIGEST_KEY                           -            -                -               secret   Generated secret mixed into local config, password, and email-check digests so stored hashes do not reveal secrets.
MAS_ENCRYPTION_SECRET                -            -                -               secret   Generated encryption key for MAS database secrets and cookies.
MAS_SHARED_SECRET                    -            -                -               secret   Generated shared secret between Synapse and MAS.
MAS_ADMIN_CLIENT_SECRET              -            -                -               secret   Generated OAuth2 client secret used by eigenmatrix for MAS admin API calls.
OIDC_CLIENT_SECRET                   -            secret           -               secret   OIDC provider client secret stored via eigenmatrix secrets set OIDC_CLIENT_SECRET.
SMTP_PASSWORD                        -            secret           -               secret   SMTP server password stored via eigenmatrix email password.
BRIDGE_TELEGRAM_API_HASH             -            secret           -               secret   Telegram API hash stored via eigenmatrix secrets set BRIDGE_TELEGRAM_API_HASH.
BRIDGE_EMAIL_RELAY_PASSWORD          -            secret           -               secret   Postmoogle outbound SMTP relay password stored via eigenmatrix secrets set BRIDGE_EMAIL_RELAY_PASSWORD.
WEBHOOKS_GITHUB_WEBHOOK_SECRET       -            secret           -               secret   GitHub App webhook secret stored via eigenmatrix secrets set WEBHOOKS_GITHUB_WEBHOOK_SECRET.
WEBHOOKS_GITHUB_OAUTH_SECRET         -            secret           -               secret   GitHub App OAuth client secret stored via eigenmatrix secrets set WEBHOOKS_GITHUB_OAUTH_SECRET.
WEBHOOKS_GITLAB_WEBHOOK_SECRET       -            secret           -               secret   GitLab webhook secret stored via eigenmatrix secrets set WEBHOOKS_GITLAB_WEBHOOK_SECRET.
WEBHOOKS_JIRA_WEBHOOK_SECRET         -            secret           -               secret   Jira webhook secret stored via eigenmatrix secrets set WEBHOOKS_JIRA_WEBHOOK_SECRET.
WEBHOOKS_JIRA_OAUTH_SECRET           -            secret           -               secret   Jira Cloud OAuth client secret stored via eigenmatrix secrets set WEBHOOKS_JIRA_OAUTH_SECRET.
FORGEJO_OAUTH_CLIENT_SECRET          -            secret           -               secret   Forgejo OAuth2 client secret for Maubot stored via eigenmatrix secrets set FORGEJO_OAUTH_CLIENT_SECRET.
AI_BOT_API_KEY                       -            secret           -               secret   AI provider API key for Baibot stored via eigenmatrix secrets set AI_BOT_API_KEY.
DRAUPNIR_ACCESS_TOKEN                -            -                -               secret   Provisioned Synapse access token for the Draupnir moderation bot account.
MAUBOT_ADMIN_PASSWORD                -            -                -               secret   Generated administrator password for the Maubot management UI.
MAUBOT_SHARED_SECRET                 -            -                -               secret   Generated Maubot crypto database pickle key.
MAUBOT_UNSHARED_SECRET               -            -                -               secret   Generated Maubot server secret used to sign management API tokens.
BAIBOT_BOT_PASSWORD                  -            -                -               secret   Generated Synapse account password for the Baibot AI chatbot.
BAIBOT_SESSION_KEY                   -            -                -               secret   Generated 32-byte hex encryption key for Baibot session persistence.
BAIBOT_CONFIG_KEY                    -            -                -               secret   Generated 32-byte hex encryption key for Baibot account data config.
BAIBOT_RECOVERY_PASSPHRASE           -            -                -               secret   Generated E2EE key backup recovery passphrase for Baibot.
FETCHERY_BOT_ACCESS_TOKEN            -            secret           -               secret   Matrix access token for Fetchery bot (auto-provisioned under AUTH=synapse, or set via eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN under AUTH=mas).
FETCHERY_BOT_SECRET_KEY              -            -                -               secret   Generated 32-byte hex encryption key for Fetchery bot credential storage.
FETCHERY_BOT_WEBHOOK_SECRET          -            -                -               secret   Generated 32-byte hex HMAC secret protecting Fetchery bot webhook endpoints.
FETCHERY_GUEST_TOKEN                 -            secret           -               secret   Optional Fetchery guest API token stored via eigenmatrix secrets set FETCHERY_GUEST_TOKEN.
MUSIC_BOT_ACCESS_TOKEN               -            secret           -               secret   Matrix access token for Matrix Music Bot (auto-provisioned under AUTH=synapse, or set via eigenmatrix secrets set MUSIC_BOT_ACCESS_TOKEN under AUTH=mas).
VALKEY_PASSWORD                      -            -                -               secret   Generated authentication password for the internal Valkey replication bus.
SYNAPSE_WORKER_SECRET                -            -                -               secret   Generated shared secret for HTTP replication between Synapse main and worker containers.
REDIS_PASSWORD                       -            secret           -               secret   External Redis authentication password stored via eigenmatrix secrets set REDIS_PASSWORD.
REDIS_TLS_CLIENT_KEY                 -            secret           -               secret   External Redis mutual-TLS client private key (PEM) stored via eigenmatrix secrets set REDIS_TLS_CLIENT_KEY.
PROXY_ACME_DNS_ENV                   -            secret           -               secret   Lego DNS-01 provider credential lines (KEY=VALUE) for bundled Traefik v3 stored via eigenmatrix secrets set PROXY_ACME_DNS_ENV.
SYNAPSE_DB_PASSWORD                  -            secret           -               secret   Synapse PostgreSQL role password (generated, or set via eigenmatrix secrets set).
MAS_DB_PASSWORD                      -            secret           -               secret   MAS PostgreSQL role password (generated, or set via eigenmatrix secrets set).
MAUBOT_DB_PASSWORD                   -            secret           -               secret   Maubot PostgreSQL role password (generated, or set via eigenmatrix secrets set).
BRIDGE_<NAME>_DB_PASSWORD            -            secret           -               secret   Bridge PostgreSQL role password (generated, or set via eigenmatrix secrets set).
'

# Variables that are not eigenmatrix settings but may be set in config.env
# (or integrations.env) for the programs eigenmatrix runs: they are exported to
# docker, curl and openssl (the settings themselves are not, nor the
# operator's own: load_config). Anything else there is a setting from the
# table above, or the operator's own variable (for use in other values)
# named with SETTINGS_LOCAL_PREFIX.
SETTINGS_PASSTHROUGH="HTTP_PROXY HTTPS_PROXY NO_PROXY ALL_PROXY http_proxy https_proxy no_proxy all_proxy
  CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR
  DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG DOCKER_CERT_PATH DOCKER_TLS_VERIFY"
SETTINGS_LOCAL_PREFIX=LOCAL_

# The table, read once: SETTING_ALL holds every declared name and
# SETTING_NAMES the settings among them (use shown, advanced or hidden, bridge
# rows expanded) in table order; SETTING_FILE, SETTING_KIND, SETTING_DEFAULT,
# SETTING_USE and SETTING_DESC hold the columns for every declared name,
# including secrets. BRIDGE_SETTING_SUFFIXES and BRIDGE_OTHER_SETTINGS describe
# the bridge settings for messages.
declare -A SETTING_FILE=() SETTING_KIND=() SETTING_DEFAULT=() SETTING_USE=() SETTING_DESC=()
SETTING_NAMES=(); SETTING_ALL=()
BRIDGE_SETTING_SUFFIXES=""; BRIDGE_OTHER_SETTINGS=""
_declare_setting() { # <name> <file> <kind> <default> <use> <desc>
  SETTING_FILE[$1]="$2"; SETTING_KIND[$1]="$3"; SETTING_USE[$1]="$5"; SETTING_DESC[$1]="$6"
  if [ "$4" = - ]; then SETTING_DEFAULT[$1]=""; else SETTING_DEFAULT[$1]="$4"; fi
  SETTING_ALL+=("$1")
  case "$5" in shown|advanced|hidden) SETTING_NAMES+=("$1") ;; esac
}
parse_settings_table() {
  local name file kind def use desc b u
  while read -r name file kind def use desc; do
    case "$name" in ''|'#'*) continue ;; esac
    case "$name" in
      *'<NAME>'*)
        case "$name" in BRIDGE_\<NAME\>_*) [ "$use" = secret ] || BRIDGE_SETTING_SUFFIXES="$BRIDGE_SETTING_SUFFIXES ${name#BRIDGE_<NAME>_}" ;; esac
        for b in $KNOWN_BRIDGES; do
          u="${b^^}"; u="${u//-/_}"
          _declare_setting "${name/<NAME>/$u}" "$file" "$kind" "${def/<NAME>/$u}" "$use" "$desc"
        done ;;
      BRIDGE_*)
        _declare_setting "$name" "$file" "$kind" "$def" "$use" "$desc"
        BRIDGE_OTHER_SETTINGS="$BRIDGE_OTHER_SETTINGS $name" ;;
      *) _declare_setting "$name" "$file" "$kind" "$def" "$use" "$desc" ;;
    esac
  done <<<"$SETTINGS_TABLE"
  BRIDGE_SETTING_SUFFIXES="${BRIDGE_SETTING_SUFFIXES# }"; BRIDGE_OTHER_SETTINGS="${BRIDGE_OTHER_SETTINGS# }"
}
parse_settings_table

# Bridge metadata for 'eigenmatrix settings --json' (matches KNOWN_BRIDGES
# and docs/bridges/README.md).
settings_json_bridges() {
  local b u label enc dp relay hist hist_recent users_admins extra notes req usecs unauth items="" e ex_j req_j usec_j unauth_j
  for b in $KNOWN_BRIDGES; do
    u="${b^^}"; u="${u//-/_}"
    enc=bridgev2; dp=1; relay=1; hist=1; hist_recent=1; users_admins=1; extra=""; notes=""
    req=""; usecs=""; unauth=""
    case "$b" in
      whatsapp)  label="WhatsApp"; notes="WhatsApp chats and groups via QR code or pairing code." ;;
      signal)    label="Signal"; notes="Signal chats and groups via linked-device QR code." ;;
      telegram)  label="Telegram"; extra="BRIDGE_TELEGRAM_API_ID BRIDGE_TELEGRAM_API_HASH"; req="BRIDGE_TELEGRAM_API_ID"; usecs="BRIDGE_TELEGRAM_API_HASH"; notes="Telegram chats, groups, and channels; requires Telegram API credentials." ;;
      discord)   label="Discord"; enc=discord; relay=0; hist_recent=0; notes="Discord DMs, servers, and channels; relays via Discord webhooks; history accepts none or a number (not recent)." ;;
      slack)     label="Slack"; notes="Slack workspaces, channels, and DMs via token or Slack app." ;;
      gmessages) label="Google Messages"; notes="SMS and RCS via Google Messages on an Android phone." ;;
      meta)      label="Facebook Messenger"; notes="Facebook Messenger chats and groups (Instagram is a separate bridge)." ;;
      twitter)   label="Twitter / X"; enc=unsupported; notes="Twitter / X direct messages via browser cookies; upstream does not implement end-to-bridge encryption." ;;
      bluesky)   label="Bluesky"; notes="Bluesky direct messages via handle and app password." ;;
      linkedin)  label="LinkedIn"; notes="LinkedIn messages via browser cookies." ;;
      imessage)  label="iMessage"; enc=unsupported; dp=0; relay=0; users_admins=0; extra="$IMESSAGE_SETTINGS"; req="BRIDGE_IMESSAGE_USER BRIDGE_IMESSAGE_BLUEBUBBLES_URL"; usecs="BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD"; notes="Single-user iMessage via BlueBubbles Server on a Mac; no MSC4190 encryption, no relay mode, no double puppeting." ;;
      gvoice)    label="Google Voice"; notes="Google Voice SMS, MMS, and calls via browser cookies." ;;
      irc)       label="IRC (Heisenbridge)"; enc=unsupported; dp=0; relay=0; hist=0; hist_recent=0; users_admins=0; extra="BRIDGE_IRC_OWNER BRIDGE_IRC_PORT BRIDGE_IRC_IDENTD"; notes="Bouncer-style Matrix IRC bridge (Heisenbridge); stateless on Matrix with no database, managed via DM with @heisenbridge." ;;
      steam)     label="Steam"; notes="Steam friends and direct messages via matrix-steam-bridge (mautrix bridgev2 with embedded SteamKit connector)." ;;
      email)     label="Email (Postmoogle)"; enc=native; dp=0; relay=0; hist=0; hist_recent=0; users_admins=0; extra="BRIDGE_EMAIL_ADMINS BRIDGE_EMAIL_DOMAIN BRIDGE_EMAIL_SMTP_PORT BRIDGE_EMAIL_MAX_SIZE BRIDGE_EMAIL_RELAY_HOST BRIDGE_EMAIL_RELAY_PORT BRIDGE_EMAIL_RELAY_USERNAME BRIDGE_EMAIL_RELAY_PASSWORD"; usecs="BRIDGE_EMAIL_RELAY_PASSWORD"; unauth="mas"; notes="Email-to-Matrix bridge and SMTP server (Postmoogle); dedicated PostgreSQL database with built-in bot E2EE." ;;
      *)         label="$b" ;;
    esac
    ex_j=""; for e in $extra; do ex_j+="${ex_j:+, }$(json_str "$e")"; done
    req_j=""; for e in $req; do req_j+="${req_j:+, }$(json_str "$e")"; done
    usec_j=""; for e in $usecs; do usec_j+="${usec_j:+, }$(json_str "$e")"; done
    unauth_j=""; for e in $unauth; do unauth_j+="${unauth_j:+, }$(json_str "$e")"; done
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$b"), \"label\": $(json_str "$label"), \"enabled_setting\": $(json_str "BRIDGE_$u"), \"compose_service\": $(json_str "bridge-$b"), \"encryption\": $(json_str "$enc"), \"double_puppet\": $(json_bool "$dp"), \"relay\": $(json_bool "$relay"), \"history\": $(json_bool "$hist"), \"history_recent\": $(json_bool "$hist_recent"), \"users_admins\": $(json_bool "$users_admins"), \"extra_settings\": [$ex_j], \"required_settings\": [$req_j], \"user_secrets\": [$usec_j], \"unsupported_auth\": [$unauth_j], \"notes\": $(json_str "$notes")}"
  done
  printf '%s' "$items"
}

# Web client metadata for 'eigenmatrix settings --json' (matches KNOWN_CLIENTS).
settings_json_clients() {
  local c u label def_port delivery desc items=""
  for c in $KNOWN_CLIENTS; do
    u="${c^^}"
    case "$c" in
      element)     label="Element Web";     def_port=8080; delivery="container";     desc="Full-featured flagship Matrix web client with Element Call and branding options." ;;
      hydrogen)    label="Hydrogen";        def_port=8091; delivery="container";     desc="Ultra-lightweight progressive web Matrix client for low-bandwidth and mobile browsers." ;;
      cinny)       label="Cinny";           def_port=8092; delivery="container";     desc="Modern, minimalist Matrix web client with clean spaces and channels layout." ;;
      sable)       label="Sable";           def_port=8093; delivery="container";     desc="Fast Cinny-derived Matrix web client with enhanced themes and customization." ;;
      schildichat) label="SchildiChat Web"; def_port=8094; delivery="container";     desc="Element Web fork with message bubbles, combined room list, and extra display controls." ;;
      fluffychat)  label="FluffyChat Web";  def_port=8095; delivery="container";     desc="Friendly Flutter-based Matrix web client with simple onboarding." ;;
      commet)      label="Commet Web";      def_port=8096; delivery="static-bundle"; desc="Verified static Flutter web bundle served by a hardened nginx container." ;;
      wizardchat)  label="WizardChat";      def_port=8097; delivery="container";     desc="Community-focused Matrix web client with spaces and rich media support." ;;
    esac
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$c"), \"label\": $(json_str "$label"), \"enabled_setting\": $(json_str "ENABLE_$u"), \"host_setting\": $(json_str "${u}_HOST"), \"port_setting\": $(json_str "${u}_PORT"), \"default_port\": $def_port, \"delivery\": $(json_str "$delivery"), \"description\": $(json_str "$desc")}"
  done
  printf '%s' "$items"
}

# Ecosystem services metadata for 'eigenmatrix settings --json'.
settings_json_services() {
  local s label cat file en compose_svc host port def_port host_prefix req cond_req req_set unauth req_pw extra secrets usecs mas_secs guide desc items="" e ex_j sec_j req_j req_set_j unauth_j usec_j mas_j
  for s in hookshot draupnir sygnal ntfy maubot forgejo_bot ai_bot fetchery_bot music_bot; do
    compose_svc=""; host=""; port=""; def_port=null; host_prefix=""; req=""; cond_req=""; req_set=""; unauth=""; req_pw=0; extra=""; secrets=""; usecs=""; mas_secs=""; guide=""
    case "$s" in
      hookshot)
        label="Hookshot (Webhooks/Forges)"; cat="webhooks"; file="integrations"; en="ENABLE_WEBHOOKS"
        compose_svc="hookshot"; host="WEBHOOKS_HOST"; port="WEBHOOKS_PORT"; def_port=8084; host_prefix="hooks"
        req="WEBHOOKS_HOST"
        cond_req='{"when_key": "WEBHOOKS_GITHUB", "when_values": ["true"], "setting": "WEBHOOKS_GITHUB_APP_ID"}, {"when_key": "WEBHOOKS_GITLAB", "when_values": ["true"], "setting": "WEBHOOKS_GITLAB_URL"}'
        extra="WEBHOOKS_HOST WEBHOOKS_PORT WEBHOOKS_ALLOW_JS WEBHOOKS_IMAGE WEBHOOKS_VERSION WEBHOOKS_GITHUB WEBHOOKS_GITLAB WEBHOOKS_JIRA WEBHOOKS_GITHUB_APP_ID WEBHOOKS_GITHUB_KEY_FILE WEBHOOKS_GITHUB_OAUTH_CLIENT_ID WEBHOOKS_GITLAB_URL WEBHOOKS_JIRA_OAUTH_CLIENT_ID"
        secrets="WEBHOOKS_AS_TOKEN WEBHOOKS_HS_TOKEN WEBHOOKS_GITHUB_WEBHOOK_SECRET WEBHOOKS_GITHUB_OAUTH_SECRET WEBHOOKS_GITLAB_WEBHOOK_SECRET WEBHOOKS_JIRA_WEBHOOK_SECRET WEBHOOKS_JIRA_OAUTH_SECRET"
        usecs="WEBHOOKS_GITHUB_WEBHOOK_SECRET WEBHOOKS_GITHUB_OAUTH_SECRET WEBHOOKS_GITLAB_WEBHOOK_SECRET WEBHOOKS_JIRA_WEBHOOK_SECRET WEBHOOKS_JIRA_OAUTH_SECRET"
        guide="forge:github"
        desc="Matrix webhook and GitHub/GitLab/Jira bridge (matrix-hookshot)." ;;
      draupnir)
        label="Draupnir Moderation Bot"; cat="moderation"; file="integrations"; en="ENABLE_DRAUPNIR"
        compose_svc="draupnir"; unauth="mas"; guide="eco:draupnir"
        extra="DRAUPNIR_IMAGE DRAUPNIR_USERNAME DRAUPNIR_MANAGEMENT_ROOM DRAUPNIR_PROTECT_ALL_JOINED DRAUPNIR_AUTOJOIN"
        secrets="DRAUPNIR_ACCESS_TOKEN"
        desc="Matrix moderation bot with auto-provisioned admin account, policy lists, and management room." ;;
      sygnal)
        label="Sygnal Push Gateway"; cat="push"; file="server"; en="ENABLE_SYGNAL"
        compose_svc="sygnal"; host="SYGNAL_HOST"; port="SYGNAL_PORT"; def_port=8088; host_prefix="push"
        req="SYGNAL_HOST"; guide="eco:sygnal"
        extra="SYGNAL_IMAGE SYGNAL_HOST SYGNAL_PORT"
        desc="Matrix push notification gateway behind edge exposing only /_matrix/push/v1/notify." ;;
      ntfy)
        label="ntfy UnifiedPush Server"; cat="push"; file="server"; en="ENABLE_NTFY"
        compose_svc="ntfy"; host="NTFY_HOST"; port="NTFY_PORT"; def_port=8089; host_prefix="ntfy"
        req="NTFY_HOST"; guide="eco:ntfy"
        extra="NTFY_IMAGE NTFY_HOST NTFY_PORT NTFY_AUTH_DEFAULT_ACCESS NTFY_UPSTREAM_BASE_URL"
        desc="Self-hosted UnifiedPush and notification server with SQLite persistence and WebSocket support." ;;
      maubot)
        label="Maubot Bot Host"; cat="bots"; file="integrations"; en="ENABLE_MAUBOT"
        compose_svc="maubot"; host="MAUBOT_HOST"; port="MAUBOT_PORT"; def_port=8090; host_prefix="maubot"
        req="MAUBOT_HOST"; guide="eco:maubot"
        extra="MAUBOT_IMAGE MAUBOT_HOST MAUBOT_PORT MAUBOT_ADMIN_USER"
        secrets="MAUBOT_DB_PASSWORD MAUBOT_ADMIN_PASSWORD MAUBOT_SHARED_SECRET MAUBOT_UNSHARED_SECRET"
        desc="Modular Matrix bot host with dedicated PostgreSQL database, management UI, and plugin runtime." ;;
      forgejo_bot)
        label="Forgejo Bot (Maubot)"; cat="bots"; file="integrations"; en="ENABLE_FORGEJO_BOT"
        req="FORGEJO_URL FORGEJO_OAUTH_CLIENT_ID"; req_set="ENABLE_MAUBOT"; guide="eco:maubot"
        extra="FORGEJO_URL FORGEJO_OAUTH_CLIENT_ID"
        secrets="FORGEJO_OAUTH_CLIENT_SECRET"
        usecs="FORGEJO_OAUTH_CLIENT_SECRET"
        desc="Non-webhook Forgejo OAuth integration template for Maubot (requires ENABLE_MAUBOT=true)." ;;
      ai_bot)
        label="Baibot AI Chatbot"; cat="ai"; file="integrations"; en="ENABLE_AI_BOT"
        compose_svc="baibot"; req="AI_BOT_MODEL"; unauth="mas"; req_pw=1; guide="eco:baibot"
        cond_req='{"when_key": "AI_BOT_PROVIDER", "when_values": ["ollama", "openai-compatible"], "setting": "AI_BOT_BASE_URL"}'
        extra="AI_BOT_IMAGE AI_BOT_USERNAME AI_BOT_PROVIDER AI_BOT_BASE_URL AI_BOT_MODEL AI_BOT_ALLOWED_USERS"
        secrets="AI_BOT_API_KEY"
        usecs="AI_BOT_API_KEY"
        desc="End-to-end encrypted Matrix AI chatbot supporting OpenAI, Anthropic, Ollama, and OpenAI-compatible APIs." ;;
      fetchery_bot)
        label="Fetchery Matrix Bot"; cat="bots"; file="integrations"; en="ENABLE_FETCHERY_BOT"
        compose_svc="fetchery-bot"; port="FETCHERY_BOT_WEBHOOK_PORT"; def_port=8098
        req="FETCHERY_URL"; guide="eco:fetchery"
        extra="FETCHERY_BOT_IMAGE FETCHERY_BOT_VERSION FETCHERY_BOT_USERNAME FETCHERY_URL FETCHERY_PUBLIC_URL FETCHERY_NETWORK FETCHERY_BOT_NOTIFY_ROOM FETCHERY_BOT_APPROVERS_ROOM FETCHERY_BOT_ALLOWED_ROOMS FETCHERY_BOT_ALLOWED_SENDERS FETCHERY_BOT_AUTO_JOIN FETCHERY_BOT_WEBHOOK_PORT"
        secrets="FETCHERY_BOT_ACCESS_TOKEN FETCHERY_BOT_SECRET_KEY FETCHERY_BOT_WEBHOOK_SECRET FETCHERY_GUEST_TOKEN"
        usecs="FETCHERY_GUEST_TOKEN"
        mas_secs="FETCHERY_BOT_ACCESS_TOKEN"
        desc="Matrix bot for Fetchery media requests, approvals, and download webhooks." ;;
      music_bot)
        label="Matrix Music Bot"; cat="bots"; file="integrations"; en="ENABLE_MUSIC_BOT"
        compose_svc="music-bot"; req_set="ENABLE_CALLS"; guide="eco:music"
        extra="MUSIC_BOT_IMAGE MUSIC_BOT_VERSION MUSIC_BOT_USERNAME MUSIC_BOT_AUTO_ACCEPT_INVITES MUSIC_BOT_CACHE_MAX_MB MUSIC_BOT_MEDIA_NETWORK MUSIC_BOT_ADMIN_USERS MUSIC_BOT_REQUEST_POLICY MUSIC_BOT_CONTROL_POLICY"
        secrets="MUSIC_BOT_ACCESS_TOKEN"
        mas_secs="MUSIC_BOT_ACCESS_TOKEN"
        desc="Network-isolated MatrixRTC music streaming bot for Element Call rooms (requires ENABLE_CALLS=true)." ;;
    esac
    ex_j=""; for e in $extra; do ex_j+="${ex_j:+, }$(json_str "$e")"; done
    sec_j=""; for e in $secrets; do sec_j+="${sec_j:+, }$(json_str "$e")"; done
    req_j=""; for e in $req; do req_j+="${req_j:+, }$(json_str "$e")"; done
    req_set_j=""; for e in $req_set; do req_set_j+="${req_set_j:+, }$(json_str "$e")"; done
    unauth_j=""; for e in $unauth; do unauth_j+="${unauth_j:+, }$(json_str "$e")"; done
    usec_j=""; for e in $usecs; do usec_j+="${usec_j:+, }$(json_str "$e")"; done
    mas_j=""; for e in $mas_secs; do mas_j+="${mas_j:+, }$(json_str "$e")"; done
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$s"), \"label\": $(json_str "$label"), \"category\": $(json_str "$cat"), \"file\": $(json_str "$file"), \"enabled_setting\": $(json_str "$en"), \"compose_service\": $(json_str "$compose_svc"), \"host_setting\": $(json_str "$host"), \"port_setting\": $(json_str "$port"), \"default_port\": $def_port, \"default_host_prefix\": $(json_str "$host_prefix"), \"required_settings\": [$req_j], \"conditional_required\": [$cond_req], \"requires_settings\": [$req_set_j], \"unsupported_auth\": [$unauth_j], \"requires_passwords\": $(json_bool "$req_pw"), \"extra_settings\": [$ex_j], \"secret_settings\": [$sec_j], \"user_secrets\": [$usec_j], \"mas_required_secrets\": [$mas_j], \"guide_key\": $(json_str "$guide"), \"description\": $(json_str "$desc")}"
  done
  printf '%s' "$items"
}

cmd_settings_json() {
  local name items=""
  for name in "${SETTING_ALL[@]}"; do
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$name"), \"file\": $(json_str "${SETTING_FILE[$name]}"), \"kind\": $(json_str "${SETTING_KIND[$name]}"), \"default\": $(json_str "${SETTING_DEFAULT[$name]}"), \"use\": $(json_str "${SETTING_USE[$name]}"), \"description\": $(json_str "${SETTING_DESC[$name]}")}"
  done
  for name in $SETTINGS_PASSTHROUGH; do
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$name"), \"file\": \"either\", \"kind\": \"\", \"default\": \"\", \"use\": \"passthrough\", \"description\": \"Exported to external tools (docker, curl, openssl).\"}"
  done
  printf '{\n  "schema": 1,\n  "version": %s,\n  "bridges": [%s\n  ],\n  "clients": [%s\n  ],\n  "services": [%s\n  ],\n  "settings": [%s\n  ]\n}\n' \
    "$(json_str "$EIGENMATRIX_VERSION")" "$(settings_json_bridges)" "$(settings_json_clients)" "$(settings_json_services)" "$items"
}

# 'eigenmatrix settings [--json]': the table, one name per line, bridge rows
# expanded, followed by the passthrough variables (or schema-1 JSON).
cmd_settings() {
  local want_json=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) want_json=1 ;;
      -h|--help|help) echo "usage: eigenmatrix settings [--json]"; return 0 ;;
      *) die "usage: eigenmatrix settings [--json]" ;;
    esac
    shift
  done
  if [ "$want_json" = 1 ]; then
    cmd_settings_json
    return 0
  fi
  local name fmt='%-38s %-13s %-17s %-23s %-11s %s\n'
  # shellcheck disable=SC2059
  printf "$fmt" "# NAME" FILE KIND DEFAULT USE DESCRIPTION
  for name in "${SETTING_ALL[@]}"; do
    # shellcheck disable=SC2059
    printf "$fmt" "$name" "${SETTING_FILE[$name]}" "${SETTING_KIND[$name]}" "${SETTING_DEFAULT[$name]:--}" "${SETTING_USE[$name]}" "${SETTING_DESC[$name]}"
  done
  for name in $SETTINGS_PASSTHROUGH; do
    # shellcheck disable=SC2059
    printf "$fmt" "$name" either - - passthrough "Exported to external tools (docker, curl, openssl)."
  done
  cat <<EOT
# FILE server: config.env only; integrations: integrations.env only.
# USE shown: offered in config.example.env or integrations.example.env;
#   advanced: accepted and documented in docs/reference.md, not in the quickstart examples;
#   hidden: accepted, not offered in the examples;
#   secret: generated into the secrets folder (SECRETS_DIR), or put there by an
#   eigenmatrix command, refused in the files;
#   passthrough: not a setting, but exported to the programs eigenmatrix runs.
# KIND secret: any text, a password of another system; it may be kept in the
#   secrets folder instead of a settings file ('eigenmatrix secrets set').
# Variables of your own, to use in other values, may be set in either file
# if their names start with $SETTINGS_LOCAL_PREFIX. Any other name is refused.
EOT
}

# Edit distance between $1 and $2, left in _LEV (no subshell: it runs once per
# candidate name when a typo is found). With a limit $3, it stops as soon as
# the distance must be larger than the limit and leaves limit+1.
_LEV=0
edit_distance() {
  local a="$1" b="$2" lim="${3:-}" i j d x cost rowmin
  local -a prev cur
  if [ -n "$lim" ]; then
    d=$(( ${#a} - ${#b} )); d=${d#-}
    if (( d > lim )); then _LEV=$((lim + 1)); return 0; fi
  fi
  for ((j = 0; j <= ${#b}; j++)); do prev[j]=$j; done
  for ((i = 1; i <= ${#a}; i++)); do
    cur=("$i"); rowmin=$i
    for ((j = 1; j <= ${#b}; j++)); do
      if [ "${a:i-1:1}" = "${b:j-1:1}" ]; then cost=0; else cost=1; fi
      d=$((prev[j] + 1))
      x=$((cur[j-1] + 1)); if ((x < d)); then d=$x; fi
      x=$((prev[j-1] + cost)); if ((x < d)); then d=$x; fi
      cur[j]=$d; if ((d < rowmin)); then rowmin=$d; fi
    done
    if [ -n "$lim" ] && ((rowmin > lim)); then _LEV=$((lim + 1)); return 0; fi
    prev=("${cur[@]}")
  done
  _LEV=${prev[${#b}]}
}

# The names a settings file assigns, left in _NAMES as " A B ... ": lines of
# the form NAME=... or export NAME=..., comments excluded, in file order.
_NAMES=" "
assigned_names() { # <file>
  local line re='^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)='
  _NAMES=" "
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ $re ]] && _NAMES="$_NAMES${BASH_REMATCH[2]} "
  done < "$1"
  return 0
}

# The closest setting to an unknown name, for "did you mean": the same name
# in capitals if that is one, else the one name within edit distance 2 (none
# when two are equally close). Left in _SUGGEST.
_SUGGEST=""
suggest_setting() { # <name>
  local upper="${1^^}" cand best="" best_d=3 tie=0
  _SUGGEST=""
  if [ -n "${SETTING_KIND[$upper]+x}" ]; then
    case "${SETTING_USE[$upper]}" in
      secret)  ;;
      *)       _SUGGEST="$upper" ;;
    esac
    return 0
  fi
  case " $SETTINGS_PASSTHROUGH " in *" $upper "*) _SUGGEST="$upper"; return 0 ;; esac
  for cand in "${SETTING_NAMES[@]}" $SETTINGS_PASSTHROUGH; do
    case "$cand" in *[[:lower:]]*) continue ;; esac   # the lower-case proxy names: their capitals are listed too
    edit_distance "$upper" "$cand" "$best_d"
    if [ "$_LEV" -lt "$best_d" ]; then best="$cand"; best_d=$_LEV; tie=0
    elif [ "$_LEV" -eq "$best_d" ]; then tie=1; fi
  done
  [ "$tie" = 1 ] || _SUGGEST="$best"
}

# Check one settings file's names (in _NAMES): every one must be a setting, a
# passthrough variable or the operator's own (SETTINGS_LOCAL_PREFIX). Prints
# one error per name and counts them in _BAD; _BAD_BRIDGE counts those that
# look like bridge settings.
_BAD=0; _BAD_BRIDGE=0
check_setting_names() { # <file>
  local file="$1" name what
  for name in $_NAMES; do
    if [ -n "${SETTING_KIND[$name]+x}" ]; then
      case "${SETTING_USE[$name]}" in
        secret)
          if [ "$name" = OIDC_CLIENT_SECRET ]; then
            echo "error: $name in $file: the provider's client secret is kept in the secrets folder (SECRETS_DIR), not in the settings files; remove it from $file and give it to 'eigenmatrix secrets set OIDC_CLIENT_SECRET' instead" >&2
          elif [ "$name" = SMTP_PASSWORD ]; then
            echo "error: $name in $file: the mail server's password is kept in the secrets folder (SECRETS_DIR), not in the settings files; remove it from $file and give it to 'eigenmatrix email password' instead" >&2
          elif [ "$name" = BRIDGE_TELEGRAM_API_HASH ]; then
            echo "error: $name in $file: Telegram's api_hash is kept in the secrets folder (SECRETS_DIR), not in the settings files; remove it from $file and give it to 'eigenmatrix secrets set BRIDGE_TELEGRAM_API_HASH' instead" >&2
          else
            echo "error: $name in $file is a secret eigenmatrix generates and keeps in its secrets folder (SECRETS_DIR), not a setting; remove it from $file" >&2
          fi
          _BAD=$((_BAD + 1)) ;;
      esac
      continue
    fi
    case " $SETTINGS_PASSTHROUGH " in *" $name "*) continue ;; esac
    case "$name" in "$SETTINGS_LOCAL_PREFIX"*) continue ;; esac
    what="setting"
    case "${name^^}" in BRIDGE_*) what="bridge setting"; _BAD_BRIDGE=$((_BAD_BRIDGE + 1)) ;; esac
    suggest_setting "$name"
    if [ -n "$_SUGGEST" ]; then
      if [ "$file" = "$INTEGRATIONS_FILE" ] && [ "${SETTING_FILE[$_SUGGEST]:-}" = server ]; then
        _SUGGEST="$_SUGGEST, which belongs in $CONFIG_FILE"
      fi
      echo "error: $name in $file is not a known $what (did you mean $_SUGGEST?)" >&2
    else
      echo "error: $name in $file is not a known $what" >&2
    fi
    _BAD=$((_BAD + 1))
  done
  return 0
}

# Check both settings files before either is read: every name in them must be
# known (a misspelt setting would otherwise be silently ignored), and each
# setting must be in its own file (SETTING_FILE): server settings in
# config.env, the integrations' in integrations.env. So no setting can be
# defined in both. Also notes which settings come only from the environment.
CONFIG_NAMES=" "; INTEGRATION_NAMES=" "; ENV_SETTINGS=""
check_settings_files() {
  local name other="" suffixes=""
  assigned_names "$CONFIG_FILE"; CONFIG_NAMES="$_NAMES"
  INTEGRATION_NAMES=" "
  if [ -f "$INTEGRATIONS_FILE" ]; then
    assigned_names "$INTEGRATIONS_FILE"; INTEGRATION_NAMES="$_NAMES"
  else
    [ -z "${EIGENMATRIX_INTEGRATIONS:-}" ] || die "EIGENMATRIX_INTEGRATIONS names $INTEGRATIONS_FILE, which does not exist (unset it to use integrations.env next to the config file, or leave that out to run without integrations)"
  fi
  _BAD=0; _BAD_BRIDGE=0
  _NAMES="$CONFIG_NAMES"; check_setting_names "$CONFIG_FILE"
  _NAMES="$INTEGRATION_NAMES"; check_setting_names "$INTEGRATIONS_FILE"
  if [ "$_BAD" != 0 ]; then
    if [ "$_BAD_BRIDGE" != 0 ]; then
      for name in $BRIDGE_SETTING_SUFFIXES; do suffixes="${suffixes}BRIDGE_<NAME>_$name, "; done
      echo "error: valid bridge settings are BRIDGE_<NAME>, ${suffixes}plus $BRIDGE_OTHER_SETTINGS, where <NAME> is one of these bridges in capitals: $KNOWN_BRIDGES (the same list 'eigenmatrix bridge list' shows; see docs/bridges/README.md)" >&2
    fi
    die "eigenmatrix stops at a name it does not know rather than ignore it. The settings are documented in docs/reference.md and listed by 'eigenmatrix settings'. Variables of your own (to use in other values) are fine if their names start with $SETTINGS_LOCAL_PREFIX."
  fi
  for name in $INTEGRATION_NAMES; do
    [ "${SETTING_FILE[$name]:-}" != server ] || other="$other $name"
  done
  [ -z "$other" ] || die "$INTEGRATIONS_FILE is for the optional integrations (bridges, webhooks) only; these are server settings and belong in $CONFIG_FILE:$other"
  for name in $CONFIG_NAMES; do
    [ "${SETTING_FILE[$name]:-}" != integrations ] || other="$other $name"
  done
  [ -z "$other" ] || die "$CONFIG_FILE is for the server's settings only; these are settings of the optional integrations (bridges, webhooks) and belong in $INTEGRATIONS_FILE (copy integrations.example.env to that name if it does not exist):$other"
  # Settings that reach eigenmatrix only through its environment (an exported
  # SYNAPSE_VERSION, say) take effect like the files do, so they are named
  # once in 'status', 'doctor' and 'versions' (see note_env_settings).
  ENV_SETTINGS=""
  while IFS= read -r name; do
    case "${SETTING_USE[$name]:-}" in shown|advanced|hidden) ;; *) continue ;; esac
    case "$CONFIG_NAMES$INTEGRATION_NAMES" in *" $name "*) continue ;; esac
    ENV_SETTINGS="$ENV_SETTINGS $name"
  done < <(compgen -e)
}

# Give every setting its default and check every value against its kind,
# reporting all that are wrong at once. Runs after the files are read and
# before anything uses a setting.
apply_settings() {
  local name v bad=0 hint
  for name in "${SETTING_NAMES[@]}"; do
    v="${!name:-}"
    if [ -z "$v" ]; then
      v="${SETTING_DEFAULT[$name]}"; printf -v "$name" '%s' "$v"
      [ -n "$v" ] || continue
    fi
    # Every value is one line of text: a line break or another control
    # character would change what a generated file says. (The value is not
    # shown: it may be a password.)
    if [[ $v == *[[:cntrl:]]* ]]; then
      echo "error: $name holds a line break, a tab or another control character (in $(setting_source "$name")); every setting is one line of plain text." >&2
      bad=1; continue
    fi
    setting_value_ok "${SETTING_KIND[$name]}" "$v" && continue
    case "$name" in
      DATABASE) hint=" Synapse supports PostgreSQL only; MySQL and MariaDB are not supported." ;;
      REGISTRATION) hint=" See docs/users.md." ;;
      *) hint="" ;;
    esac
    echo "error: $name must be $_WANT (found '$v' in $(setting_source "$name")).$hint" >&2
    bad=1
  done
  [ "$bad" = 0 ] || exit 1
}

# An IPv6 address as written in full or shortened: one to eight groups of one
# to four hex digits, with at most one "::" standing for the groups left out
# (no IPv4 part at the end).
ipv6_ok() { # <address>
  local a="$1" g n=0 IFS=:
  [[ $a =~ ^[0-9A-Fa-f:]+$ ]] && [[ $a == *:* ]] || return 1
  case "$a" in *::*::*|*:::*) return 1 ;; esac
  if [[ $a == *::* ]]; then
    [ "$a" = :: ] && return 0
    a="${a/::/:}"; a="${a#:}"; a="${a%:}"
    for g in $a; do [[ $g =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1; n=$((n + 1)); done
    [ "$n" -le 7 ]
  else
    case "$a" in :*|*:) return 1 ;; esac
    for g in $a; do [[ $g =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1; n=$((n + 1)); done
    [ "$n" -eq 8 ]
  fi
}

# A list of who may use a bridge, its entries separated by spaces or
# commas: each @<account>:<server> or *:<server>, the server a DNS name,
# optionally with :port. With local: full IDs of this server only.
bridge_list_ok() { # <value> [local]
  local label='[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?' item n=0 LC_ALL=C
  local -a items
  IFS=', ' read -ra items <<<"$1"
  for item in ${items[@]+"${items[@]}"}; do
    if [ "${2:-}" = local ]; then
      [[ $item =~ ^@[a-z0-9._=/+-]+:(.+)$ ]] && [ "${BASH_REMATCH[1]}" = "$MATRIX_SERVER_NAME" ] || return 1
    else
      [[ $item =~ ^(@[a-z0-9._=/+-]+|\*):($label(\.$label)*)(:[0-9]{1,5})?$ ]] || return 1
    fi
    n=$((n + 1))
  done
  [ "$n" -gt 0 ]
}

# Convert a container memory limit such as 512m or 2g to bytes (empty if invalid).
memlimit_bytes() { # <limit>
  [[ $1 =~ ^([1-9][0-9]{0,6})([mMgG])$ ]] || return 0
  local n="${BASH_REMATCH[1]}" u="${BASH_REMATCH[2],,}" s=20
  [ "$u" != g ] || s=30
  echo $(( 10#$n << s ))
}
cpulimit_ok() { # <limit>: 0.25 to 32 (up to 3 decimal places, no leading zeros)
  local v="$1" whole frac t
  [[ $v =~ ^(0|[1-9][0-9]?)(\.([0-9]{1,3}))?$ ]] || return 1
  whole="${BASH_REMATCH[1]}"
  frac="${BASH_REMATCH[3]:-}"
  case "${#frac}" in
    0) frac="000" ;;
    1) frac="${frac}00" ;;
    2) frac="${frac}0" ;;
  esac
  t=$(( 10#$whole * 1000 + 10#$frac ))
  (( t >= 250 && t <= 32000 ))
}

# Is $2 a valid value of kind $1 (the kind column of SETTINGS_TABLE)? If not,
# what it should be is left in _WANT.
_WANT=""
setting_value_ok() { # <kind> <value>
  local v="$2" label='[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?' octet='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
  local dns="^$label(\\.$label)*\$" ipv4="^$octet(\\.$octet){3}\$"
  case "$1" in
    text|path|bridgelist|secret) return 0 ;;
    bool) _WANT="true or false"; [ "$v" = true ] || [ "$v" = false ] ;;
    port) _WANT="a port number from 1 to 65535"
      [[ $v =~ ^[0-9]{1,5}$ ]] && ((10#$v >= 1 && 10#$v <= 65535)) ;;
    portrange) _WANT="a range of ports such as 49160-49459, the lower port first"
      [[ $v =~ ^([0-9]{1,5})-([0-9]{1,5})$ ]] && ((10#${BASH_REMATCH[1]} >= 1 && 10#${BASH_REMATCH[1]} < 10#${BASH_REMATCH[2]} && 10#${BASH_REMATCH[2]} <= 65535)) ;;
    count) _WANT="a whole number of at least 1"; [[ $v =~ ^[0-9]{1,9}$ ]] && ((10#$v >= 1)) ;;
    workers) _WANT="a whole number from 0 to 8 without leading zeros"; [[ $v =~ ^[0-8]$ ]] ;;
    workers4) _WANT="a whole number from 0 to 4 without leading zeros"; [[ $v =~ ^[0-4]$ ]] ;;
    topology) _WANT="one of standard, lightweight, client, federation, media, bridge, balanced, high-throughput, custom, or custom:<name> (lower-case letters, digits, '-' and '_', up to 32 characters)"
      case "$v" in
        standard|lightweight|client|federation|media|bridge|balanced|high-throughput|custom) return 0 ;;
        custom:*) [[ ${v#custom:} =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]] ;;
        *) return 1 ;;
      esac ;;
    swmode) _WANT="auto, main, or offload"; case "$v" in auto|main|offload) return 0 ;; *) return 1 ;; esac ;;
    memlimit) _WANT="- or a memory limit from 256m to 64g (such as 512m or 2g)"
      if [ "$v" = - ]; then return 0; fi
      local _mb; _mb="$(memlimit_bytes "$v")"
      [ -n "$_mb" ] && (( _mb >= 268435456 && _mb <= 68719476736 )) ;;
    cpulimit) _WANT="- or a CPU limit from 0.25 to 32 (such as 0.5, 1.5, or 4)"
      [ "$v" = - ] || cpulimit_ok "$v" ;;
    dbpool) _WANT="a whole number from 1 to 50 without leading zeros"
      [[ $v =~ ^[1-9][0-9]?$ ]] && (( 10#$v >= 1 && 10#$v <= 50 )) ;;
    dbpool_auto) _WANT="auto, or a whole number from 1 to 50 without leading zeros"
      [ "$v" = auto ] || { [[ $v =~ ^[1-9][0-9]?$ ]] && (( 10#$v >= 1 && 10#$v <= 50 )); } ;;
    redismode) _WANT="auto, disabled, managed, or external"
      case "$v" in auto|disabled|managed|external) return 0 ;; *) return 1 ;; esac ;;
    valkeypersist) _WANT="none, rdb, or aof"
      case "$v" in none|rdb|aof) return 0 ;; *) return 1 ;; esac ;;
    valkeymem) _WANT="a memory size from 64m to 8g (such as 256m or 1g)"
      local _mb; _mb="$(memlimit_bytes "$v")"
      [ -n "$_mb" ] && (( _mb >= 67108864 && _mb <= 8589934592 )) ;;
    redisuser) _WANT="printable ASCII characters without spaces, quotes, backslash, or control characters"
      local LC_ALL=C; [[ $v =~ ^[!-~]+$ ]] && [[ $v != *[\"\'\\]* ]] ;;
    redisdb) _WANT="a whole number from 0 to 15 without leading zeros"
      [[ $v =~ ^(0|[1-9]|1[0-5])$ ]] ;;
    redistls) _WANT="auto, true, or false"
      case "$v" in auto|true|false) return 0 ;; *) return 1 ;; esac ;;
    apiid) _WANT="the api_id Telegram gives the application, a number such as 1234567"; [[ $v =~ ^[1-9][0-9]{0,9}$ ]] && ((10#$v <= 2147483647)) ;;
    days) _WANT="a whole number of days, 0 for none"; [[ $v =~ ^[0-9]{1,5}$ ]] ;;
    percent) _WANT="a whole number from 0 to 50"; [[ $v =~ ^[0-9]{1,2}$ ]] && ((10#$v <= 50)) ;;
    id) _WANT="a numeric user or group ID"; [[ $v =~ ^[0-9]{1,9}$ ]] ;;
    host) _WANT="a plain DNS name (no https://, port or path)"; [[ $v =~ $dns ]] ;;
    servername) _WANT="a DNS name, optionally with :port (no https:// or path)"
      [[ $v =~ ^(.*):([0-9]{1,5})$ ]] && v="${BASH_REMATCH[1]}"
      [[ $v =~ $dns ]] ;;
    dbhost) _WANT="a host name or IP address reachable from containers (no port: that is DB_PORT)"
      [[ $v =~ ^[A-Za-z0-9_]([A-Za-z0-9_.-]*[A-Za-z0-9_])?$ ]] || [[ $v =~ ^[0-9A-Fa-f:]+:[0-9A-Fa-f:]*$ ]] ;;
    ipv4) _WANT="an IPv4 address such as 203.0.113.10"; [[ $v =~ $ipv4 ]] ;;
    # (Docker gives the range's first address to no container: written with
    # it, as Docker shows the range.)
    subnet) _WANT="a private IPv4 range such as 10.123.0.0/24, written with its first address: inside 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16, from /16 (65536 addresses) to /28 (16)"
      local net p
      [[ $v =~ ^([0-9.]+)/([0-9]{2})$ ]] && [[ ${BASH_REMATCH[1]} =~ $ipv4 ]] || return 1
      p="${v#*/}"; ((10#$p >= 16 && 10#$p <= 28)) || return 1
      net="$(ip4_num "${v%/*}")"
      (( (net & ((1 << (32 - 10#$p)) - 1)) == 0 )) || return 1
      cidr_covered "$v" 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 ;;
    mailhost) _WANT="the host name or IP address of a mail server (no port: that is SMTP_PORT)"
      [[ $v =~ $dns ]] || [[ $v =~ $ipv4 ]] || ipv6_ok "$v" ;;
    # (No '%': Synapse reads the address as a pattern of its own.)
    mailfrom) _WANT="an email address such as matrix@example.com, or a name and an address such as Matrix <matrix@example.com> (no quotes, '%' or '\\')"
      local addr="^[A-Za-z0-9!#\$&'*+/=?^_\`{|}~.-]+@$label(\\.$label)+\$"
      if [[ $v =~ ^(.*[^\ ])\ +\<([^\<\>]*)\>$ ]]; then
        [[ ${BASH_REMATCH[1]} != *[\<\>\"\\%[:cntrl:]]* ]] && [[ ${BASH_REMATCH[2]} =~ $addr ]]
      else
        [[ $v =~ $addr ]]
      fi ;;
    dockernet) _WANT="the name of a Docker network: letters, digits, '_', '.' and '-'"
      [[ $v =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] ;;
    # A name stays with a container that is made anew from its settings (an
    # image update, an edited template); its ID does not, so an ID is refused.
    container) _WANT="the name of a Docker container, as 'docker ps' shows it under NAMES (letters, digits, '_', '.' and '-'), not its ID, which changes whenever the container is made anew"
      [[ $v =~ ^[A-Za-z0-9][A-Za-z0-9_.-]+$ ]] && ! [[ $v =~ ^[0-9a-f]{12}$ || $v =~ ^[0-9a-f]{64}$ ]] ;;
    tlsnames) _WANT="DNS names and IPv4 addresses separated by commas, such as proxy.example.internal,192.0.2.10"
      local item
      [[ $v =~ ^[A-Za-z0-9.,\ -]+$ ]] || return 1
      for item in ${v//,/ }; do [[ $item =~ $dns ]] || [[ $item =~ $ipv4 ]] || return 1; done ;;
    cidrlist) _WANT="IP addresses or address ranges (CIDR, such as 192.0.2.10 or 192.0.2.0/24 or fd00::/64) separated by commas, none of them /0 (every address)"
      local item a p max
      [[ $v =~ ^[0-9A-Fa-f.:/,\ ]+$ ]] || return 1
      for item in ${v//,/ }; do
        a="${item%%/*}"
        if [[ $a =~ $ipv4 ]]; then max=32; elif ipv6_ok "$a"; then max=128; else return 1; fi
        [ "$a" != "$item" ] || continue
        p="${item#*/}"
        [[ $p =~ ^[1-9][0-9]{0,2}$ ]] && ((p <= max)) || return 1
      done ;;
    proxyaddr) _WANT="an IP address, or host-gateway"
      [ "$v" = host-gateway ] || [[ $v =~ $ipv4 ]] || [[ $v =~ ^[0-9A-Fa-f:]+:[0-9A-Fa-f:]*$ ]] ;;
    iplist) _WANT="IP addresses separated by commas"
      [[ $v =~ ^[0-9A-Fa-f.:,\ -]+$ ]] ;;
    externalip) _WANT="'detect', an IP address or a DNS name"
      case "$v" in
        detect) ;;
        *:*) [[ $v =~ ^[0-9A-Fa-f.:/]+$ ]] ;;       # IPv6, or coturn's public/private pair
        *[!0-9./]*) [[ $v =~ $dns ]] && [[ $v == *.* ]] ;;
        *) [[ $v =~ ^[0-9]+(\.[0-9]+){3}(/[0-9.]+)?$ ]] ;;
      esac ;;
    size) _WANT="a size such as 50M: a number from 1, without leading zeros, optionally followed by K, M, G or T"; [ -n "$(size_bytes "$v")" ] ;;
    tag) _WANT="a version tag such as v1.2.3 (letters, digits, '.', '_' and '-')"; [[ $v =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] ;;
    image) _WANT="an image reference such as registry.example.com/name:tag"; [[ $v =~ ^[A-Za-z0-9][A-Za-z0-9._/:@-]*$ ]] ;;
    project) _WANT="a Docker Compose project name: lower-case letters, digits, '-' and '_', starting with a letter or digit"
      [[ $v =~ ^[a-z0-9][a-z0-9_-]*$ ]] ;;
    recipients) _WANT="age public keys (age1...) separated by spaces, or the path of an age recipients file (starting with / or ./)"
      [[ $v =~ ^\.?/ ]] || [[ $v =~ ^[[:space:]]*age1[0-9a-z]+([[:space:]]+age1[0-9a-z]+)*[[:space:]]*$ ]] ;;
    localpart) _WANT="a plain lower-case account name such as eigenmatrix-admin"; [[ $v =~ ^[a-z0-9._=/+-]+$ ]] ;;
    # (MATRIX_SERVER_NAME comes earlier in the table: it is checked by now.)
    userid) _WANT="the full ID of an account on this server, such as @alice:example.com (@, a plain lower-case account name, a colon and MATRIX_SERVER_NAME)"
      [ -z "$MATRIX_SERVER_NAME" ] || _WANT="${_WANT/example.com/$MATRIX_SERVER_NAME}"
      local LC_ALL=C
      [[ $v =~ ^@[a-z0-9._=/+-]+:(.+)$ ]] && [ "${BASH_REMATCH[1]}" = "$MATRIX_SERVER_NAME" ] ;;
    # Who may use or administer a bridge (bridge_permissions): full Matrix
    # IDs and whole servers written *:<server>, of this server or of
    # another one named in full; never * or a bare server name, which read
    # as "everyone" or are easily mistaken for an account.
    bridgeusers) _WANT="all (every account on this server), or full Matrix IDs such as @alice:example.com and whole servers written *:example.com, separated by spaces or commas (not * or a bare server name)"
      [ -z "$MATRIX_SERVER_NAME" ] || _WANT="${_WANT//example.com/$MATRIX_SERVER_NAME}"
      [ "$v" = all ] || bridge_list_ok "$v" ;;
    bridgeadmins) _WANT="none, or full Matrix IDs such as @alice:example.com and whole servers written *:example.com, separated by spaces or commas (not * or a bare server name)"
      [ -z "$MATRIX_SERVER_NAME" ] || _WANT="${_WANT//example.com/$MATRIX_SERVER_NAME}"
      [ "$v" = none ] || bridge_list_ok "$v" ;;
    # Accounts of this server only, by their full IDs (double puppeting).
    localusers) _WANT="full IDs of accounts on this server, such as @alice:example.com, separated by spaces or commas (no patterns, no other server's accounts)"
      [ -z "$MATRIX_SERVER_NAME" ] || _WANT="${_WANT//example.com/$MATRIX_SERVER_NAME}"
      bridge_list_ok "$v" local ;;
    history) _WANT="none, recent or a number of messages from 1 to 10000"
      case "$v" in none|recent) ;; *) [[ $v =~ ^[1-9][0-9]{0,4}$ ]] && ((10#$v <= 10000)) ;; esac ;;
    url) _WANT="an address starting with https:// (or http://), such as https://sso.example.com/application/o/matrix/, without spaces or quotes"
      [[ $v =~ ^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[^[:space:]]*)?$ ]] && [[ $v != *[\"\'\\]* ]] ;;
    weburl) _WANT="an address starting with https://, such as https://chat.example.com: a host name, optionally a port and a path (no query, '#', spaces or quotes)"
      [[ $v =~ ^https://([^/:]+)(:([0-9]{1,5}))?(/[A-Za-z0-9._~%/-]*)?$ ]] || return 1
      [ -z "${BASH_REMATCH[3]}" ] || ((10#${BASH_REMATCH[3]} >= 1 && 10#${BASH_REMATCH[3]} <= 65535)) || return 1
      [[ ${BASH_REMATCH[1]} =~ $dns ]] ;;
    assetname) _WANT="the name of a file in custom/element-assets, such as logo.svg: letters, digits, '.', '_' and '-', not starting with a dot"
      local LC_ALL=C; [[ $v =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]] ;;
    serverlist) _WANT="server names separated by commas, such as example.org,matrix.example.net (each a DNS name, optionally with :port)"
      local srv more
      [[ $v =~ ^[A-Za-z0-9.:,\ -]+$ ]] || return 1
      while [[ $v =~ ^\ *([^ ,]+)\ *(,(.*))?$ ]]; do
        srv="${BASH_REMATCH[1]}"; more="${BASH_REMATCH[2]}"; v="${BASH_REMATCH[3]}"
        if [[ $srv =~ ^(.*):([0-9]{1,5})$ ]]; then
          srv="${BASH_REMATCH[1]}"
          ((10#${BASH_REMATCH[2]} >= 1 && 10#${BASH_REMATCH[2]} <= 65535)) || return 1
        fi
        [[ $srv =~ $dns ]] || return 1
        [ -n "$more" ] || return 0
      done
      return 1 ;;
    scopes) _WANT="OAuth scopes separated by commas or spaces, such as openid,profile,email (openid among them)"
      [[ $v =~ ^[A-Za-z0-9_:./,\ -]+$ ]] && [[ " ${v//,/ } " == *" openid "* ]] ;;
    claim) _WANT="the name of a claim of the provider's ID token, such as preferred_username (letters, digits, '_', '.' for a nested one), or none"
      [[ $v =~ ^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$ ]] ;;
    *'|'*) _WANT="one of ${1//|/, }"; [[ "|$1|" == *"|$v|"* ]] ;;
    *) die "internal error: unknown setting kind '$1'" ;;
  esac
}

# Where a setting's value came from, for messages: the file it is assigned
# in, else the environment, else eigenmatrix's own default.
setting_source() { # <name>
  case "$INTEGRATION_NAMES" in *" $1 "*) echo "$INTEGRATIONS_FILE"; return 0 ;; esac
  case "$CONFIG_NAMES" in *" $1 "*) echo "$CONFIG_FILE"; return 0 ;; esac
  case " $ENV_SETTINGS " in *" $1 "*) echo "the environment"; return 0 ;; esac
  echo "eigenmatrix's default"
}

# Say once which settings came from the environment rather than the files.
note_env_settings() {
  [ -z "$ENV_SETTINGS" ] || echo "note: set in the environment eigenmatrix runs in, not in $(settings_files), and used:$ENV_SETTINGS (put them in the file, or unset them, so the files stay the whole description)"
}

# ---------------------------------------------------------------- config ----

# Which settings file a setting comes from, for messages and 'versions'
# ("environment" for one set only there, see check_settings_files).
setting_file() { # <name>
  case "$INTEGRATION_NAMES" in *" $1 "*) basename "$INTEGRATIONS_FILE"; return 0 ;; esac
  case " $ENV_SETTINGS " in *" $1 "*) echo environment; return 0 ;; esac
  basename "$CONFIG_FILE"
}

# The same for a component's pin: the image setting if it is set, else the
# version setting.
pin_file() { # <image setting> <version setting> <image set>
  if [ -n "$3" ]; then setting_file "$1"; else setting_file "$2"; fi
}

# The settings files in use, for messages: "config.env" or
# "config.env or integrations.env".
settings_files() {
  printf '%s' "$(basename "$CONFIG_FILE")"
  [ ! -f "$INTEGRATIONS_FILE" ] || printf ' or %s' "$(basename "$INTEGRATIONS_FILE")"
  echo
}

# The user and group the containers run as (RUN_UID/RUN_GID). Unset, that is
# whoever runs eigenmatrix, except root: the PostgreSQL and Synapse images switch
# to their own users when started as root, and those cannot read data that
# root owns. So for root pick an unprivileged owner: the one the data already
# has, else the user who ran sudo, else Unraid's nobody:users (99:100), else
# 991:991 (the Synapse image's own default). The owner it looked at is kept
# in RUN_IDS_SEEN (settings_current).
RUN_IDS_SEEN=-   # (-: not looked at)
data_owner() { [ ! -d "$DATA_DIR/synapse" ] || stat -c '%u:%g' "$DATA_DIR/synapse"; }
resolve_run_ids() {
  RUN_IDS_AUTO=""
  if [ -n "${RUN_UID:-}" ] || [ "$(id -u)" != 0 ]; then
    RUN_UID="${RUN_UID:-$(id -u)}"
    RUN_GID="${RUN_GID:-$(id -g)}"
    return 0
  fi
  local owner
  owner="$(data_owner)"; RUN_IDS_SEEN="$owner"
  if [ -n "$owner" ] && [ "${owner%%:*}" != 0 ]; then
    RUN_UID="${owner%%:*}"; RUN_GID="${RUN_GID:-${owner#*:}}"
    RUN_IDS_AUTO="the owner of $DATA_DIR/synapse"
  elif [ -n "${SUDO_UID:-}" ] && [ "$SUDO_UID" != 0 ]; then
    RUN_UID="$SUDO_UID"; RUN_GID="${RUN_GID:-${SUDO_GID:-$SUDO_UID}}"
    RUN_IDS_AUTO="the user who ran sudo"
  elif [ -f /etc/unraid-version ]; then
    RUN_UID=99; RUN_GID="${RUN_GID:-100}"
    RUN_IDS_AUTO="Unraid's nobody:users"
  else
    RUN_UID=991; RUN_GID="${RUN_GID:-991}"
    RUN_IDS_AUTO="an unprivileged default"
  fi
}

# Containers started as root do not work (see above), so refuse RUN_UID=0
# before anything is generated or chowned.
check_run_ids() {
  [ "$RUN_UID" != 0 ] || die "RUN_UID=0 does not work: PostgreSQL and Synapse switch to their own users when started as root and then cannot read their data. Set RUN_UID and RUN_GID in $CONFIG_FILE to an unprivileged user, or leave them unset"
}

CONFIG_LOADED=0
load_config() {
  [ -f "$CONFIG_FILE" ] || die "no config file at $CONFIG_FILE (run 'eigenmatrix setup', or copy config.example.env to config.env and edit it)"
  # (Before they are read: see settings_current.)
  SETTINGS_STAMP="$(settings_stamp)"
  check_settings_files
  set -a
  # shellcheck disable=SC1090
  . "$CONFIG_FILE"
  # shellcheck disable=SC1090
  [ ! -f "$INTEGRATIONS_FILE" ] || . "$INTEGRATIONS_FILE"
  set +a
  # set -a exports what the files set; only SETTINGS_PASSTHROUGH is meant for
  # the programs eigenmatrix runs. No setting and no LOCAL_ variable reaches
  # their environment (a password may be among them): a program that needs
  # one is given it explicitly.
  export -n "${SETTING_ALL[@]}"
  local _l
  for _l in $(compgen -e); do
    case "$_l" in "$SETTINGS_LOCAL_PREFIX"*) export -n "$_l" ;; esac
  done

  apply_settings

  : "${MATRIX_SERVER_NAME:?set MATRIX_SERVER_NAME in config.env}"
  : "${MATRIX_HOMESERVER_HOST:?set MATRIX_HOMESERVER_HOST in config.env}"
  case "$MATRIX_SERVER_NAME$MATRIX_HOMESERVER_HOST" in
    *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "config.env still uses example.com; set your own domain" ;;
  esac

  # Every setting has its default and a value of the right kind by now (see
  # SETTINGS_TABLE); what follows derives from them and checks what depends
  # on more than one setting.
  case "$DATA_DIR" in /*) ;; *) DATA_DIR="$SELF_DIR/${DATA_DIR#./}" ;; esac
  # Without trailing slashes, so that paths under it compare (PERMISSIONS).
  DATA_DIR="${DATA_DIR%"${DATA_DIR##*[!/]}"}"
  # (And as Docker records a mount's source: no '//', '/./' or '/../' in it,
  # so that one compares with it.)
  case "$DATA_DIR" in *//*|*/./*|*/../*|*/.|*/..) DATA_DIR="$(realpath -ms -- "$DATA_DIR")"; [ "$DATA_DIR" != / ] || DATA_DIR="" ;; esac
  [ -n "$DATA_DIR" ] || die "DATA_DIR must be a folder of its own, not /"
  # The secrets folder: every secret and key, one file each (see the secrets
  # section below). Unset, it is DATA_DIR/secrets; it may be anywhere outside
  # DATA_DIR instead, but not elsewhere inside it, where a service's folder
  # could hold it.
  [ -n "$SECRETS_DIR" ] || SECRETS_DIR="$DATA_DIR/secrets"
  case "$SECRETS_DIR" in /*) ;; *) SECRETS_DIR="$SELF_DIR/${SECRETS_DIR#./}" ;; esac
  SECRETS_DIR="${SECRETS_DIR%"${SECRETS_DIR##*[!/]}"}"
  case "$SECRETS_DIR" in *//*|*/./*|*/../*|*/.|*/..) SECRETS_DIR="$(realpath -ms -- "$SECRETS_DIR")"; [ "$SECRETS_DIR" != / ] || SECRETS_DIR="" ;; esac
  case "$SECRETS_DIR/" in
    /) die "SECRETS_DIR must be a folder of its own, not /" ;;
    "$DATA_DIR/secrets/") ;;
    "$DATA_DIR"/*) die "SECRETS_DIR ($SECRETS_DIR) is inside DATA_DIR; leave it unset for $DATA_DIR/secrets, or put it outside DATA_DIR" ;;
  esac
  case "$DATA_DIR/" in "$SECRETS_DIR"/*) die "DATA_DIR ($DATA_DIR) must not be inside SECRETS_DIR ($SECRETS_DIR)" ;; esac
  # Both are mounted into containers, and Docker takes a mount as
  # <path>:<target> or as key=value pairs separated by commas.
  local _p
  for _p in DATA_DIR SECRETS_DIR; do
    case "${!_p}" in *[:,]*)
      die "$_p is ${!_p}, which holds ':' or ','; Docker cannot mount a folder whose path holds either. Choose a folder without them (a relative path is taken from the folder eigenmatrix is in)" ;;
    esac
  done
  # Kept encrypted (see "the secrets store"): the store next to that folder,
  # which is then not on disk at all, and the folder in memory the services
  # read instead (this server's own, by its id: store_id_path; made where a
  # folder in memory is first made, store_id_make), which SECRETS_DIR names
  # from here on.
  SECRETS_HOME="$SECRETS_DIR"
  SECRETS_STORE="$SECRETS_HOME.age"
  store_id_path
  if [ -f "$SECRETS_STORE" ]; then SECRETS_DIR="$SECRETS_RUNTIME"; STORE_SEEN=1; else STORE_SEEN=0; fi
  case "$SECRETS_IDENTITY" in ""|/*) ;; *) SECRETS_IDENTITY="$SELF_DIR/${SECRETS_IDENTITY#./}" ;; esac
  if [ -n "$SECRETS_IDENTITY" ] && [ -n "$SECRETS_IDENTITY_COMMAND" ]; then
    die "SECRETS_IDENTITY and SECRETS_IDENTITY_COMMAND are both set in $(settings_files); the key that opens the secrets comes from one of them. Remove the other"
  fi
  resolve_run_ids
  # Who may create an account themselves: nobody (closed: 'eigenmatrix user
  # add' only) or holders of an invite code ('eigenmatrix invite create').
  # Versions. What the operator set explicitly is kept apart from what gets
  # resolved, so 'versions' can say where each one came from.
  SET_SYNAPSE_IMAGE="$SYNAPSE_IMAGE";   SET_SYNAPSE_VERSION="$SYNAPSE_VERSION"
  SET_ELEMENT_IMAGE="$ELEMENT_IMAGE";   SET_ELEMENT_VERSION="$ELEMENT_VERSION"
  SET_POSTGRES_IMAGE="$POSTGRES_IMAGE"
  SET_NGINX_IMAGE="$NGINX_IMAGE"
  SET_LIVEKIT_IMAGE="$LIVEKIT_IMAGE";   SET_LIVEKIT_VERSION="$LIVEKIT_VERSION"
  SET_LK_JWT_IMAGE="$LK_JWT_IMAGE";     SET_LK_JWT_VERSION="$LK_JWT_VERSION"
  SET_VALKEY_IMAGE="$VALKEY_IMAGE"
  SET_TRAEFIK_IMAGE="$TRAEFIK_IMAGE"
  SET_TUWUNEL_IMAGE="$TUWUNEL_IMAGE"
  SET_CONTINUWUITY_IMAGE="$CONTINUWUITY_IMAGE"
  SYNAPSE_IMAGE=""; ELEMENT_IMAGE=""; POSTGRES_IMAGE=""; NGINX_IMAGE=""
  LIVEKIT_IMAGE=""; LK_JWT_IMAGE=""; VALKEY_IMAGE=""; TRAEFIK_IMAGE=""
  TUWUNEL_IMAGE=""; CONTINUWUITY_IMAGE=""

  # Bridges to run: one on/off setting per bridge, BRIDGE_<NAME>=true.
  BRIDGES=""
  local _b _v
  for _b in $KNOWN_BRIDGES; do
    _v="${_b^^}"; _v="BRIDGE_${_v//-/_}"
    if [ "${!_v}" = true ]; then
      BRIDGES="$BRIDGES $_b"
    fi
  done
  BRIDGES="$(echo "$BRIDGES" | words)"
  local name

  # Database: 'bundled' runs PostgreSQL as part of the stack (nothing to set
  # up). 'external' uses a PostgreSQL server you already run.
  case "$DATABASE" in
    bundled)
      [ -z "$DB_SSLMODE" ] || die "DB_SSLMODE is for DATABASE=external: the bundled database server is reached on the stack's own network only. Remove it from $CONFIG_FILE"
      DB_HOST=postgres; DB_PORT=5432; DB_ADMIN_USER=postgres; DB_ADMIN_DATABASE=postgres; DB_NAME=synapse; DB_SSLMODE=disable ;;
    external)
      : "${DB_HOST:?DATABASE=external needs DB_HOST}"
      # DB_ADMIN_USER is the role eigenmatrix makes the parts' roles and
      # databases with; without one, they are made by you ('eigenmatrix db
      # sql' prints how) and eigenmatrix only checks them. (A password kept
      # in the secrets folder is checked once that is open:
      # check_secret_settings.)
      if [ -n "$DB_ADMIN_USER" ]; then
        [ -n "$DB_ADMIN_PASSWORD" ] || secret_setting_maybe_kept DB_ADMIN_PASSWORD \
          || die "DB_ADMIN_USER=$DB_ADMIN_USER also needs DB_ADMIN_PASSWORD (in $CONFIG_FILE, or kept in the secrets folder: 'eigenmatrix secrets set DB_ADMIN_PASSWORD'). Without DB_ADMIN_USER the roles and databases are yours to make (docs/database.md)"
      fi
      # TLS: verified against the name by default; no TLS only towards a
      # private network, as for the mail server (SMTP_TLS=none), and there by
      # default ('doctor' says the connection is not encrypted).
      if [ -z "$DB_SSLMODE" ]; then
        if email_host_private "$DB_HOST"; then DB_SSLMODE=disable; else DB_SSLMODE=verify-full; fi
      elif [ "$DB_SSLMODE" = disable ] && ! email_host_private "$DB_HOST"; then
        die "DB_SSLMODE=disable sends every password and all of the server's data unencrypted, so it is only for a database server on a private network: DB_HOST must be an address of a private network (10.x, 172.16-31.x, 192.168.x, fc00::/7) or a name without dots (a container or a machine of the local network); $DB_HOST is neither. Use DB_SSLMODE=verify-full (see docs/database.md#tls)"
      fi ;;
  esac
  # Every part of the server that keeps data in PostgreSQL has a database of
  # its own there, named after DB_NAME (db_of). The longest of those names
  # must fit in PostgreSQL's 63 bytes.
  MAS_DB="$(db_of mas)"
  local longest="" b
  for b in $KNOWN_BRIDGES; do
    ! bridge_uses_db "$b" || [ "${#b}" -le "${#longest}" ] || longest="$b"
  done
  [ "$(db_bytes "$(db_of bridge "$longest")")" -le 63 ] && [ "$(db_bytes "$(db_of check)")" -le 63 ] \
    || die "DB_NAME is too long: the databases eigenmatrix names after it, such as $(db_of bridge "$longest"), must fit in 63 bytes, so DB_NAME may have at most $((63 - $(db_bytes "$(db_of bridge "$longest")") + $(db_bytes "$DB_NAME"))) bytes"
  # (Each of them is also the name of the role of that part, which the
  # administrator is not.)
  if [ "$DATABASE" = external ] && { [ "$DB_ADMIN_USER" = "$DB_NAME" ] || [[ $DB_ADMIN_USER == "$DB_NAME"_* ]]; }; then
    die "DB_ADMIN_USER=$DB_ADMIN_USER is a name eigenmatrix gives a role of its own: each part of the server logs in as a role named after DB_NAME ($DB_NAME, ${DB_NAME}_mas, ${DB_NAME}_bridge_<name>). Give the administrator another name, or DB_NAME another value (docs/database.md)"
  fi

  # Backups: where 'backup' writes, and how many archives to keep there
  # (BACKUP_KEEP; empty keeps every one).
  case "$BACKUP_DIR" in /*) ;; *) BACKUP_DIR="$SELF_DIR/${BACKUP_DIR#./}" ;; esac
  load_media_config
  # Free space (doctor, space_need): the warning's threshold at or above the failure's.
  [ "$((10#$DISK_FAIL_PERCENT))" -le "$((10#$DISK_WARN_PERCENT))" ] \
    || die "DISK_FAIL_PERCENT ($DISK_FAIL_PERCENT) must not be above DISK_WARN_PERCENT ($DISK_WARN_PERCENT): doctor warns first, then fails"
  # Encryption (see "keys"): the public keys backups are encrypted to, as
  # keys or a recipients file, and where a private key is kept on this
  # server, if anywhere. Relative paths are next to the script, as above.
  BACKUP_ENCRYPT_TO="$(echo "$BACKUP_ENCRYPT_TO" | words)"
  case "$BACKUP_ENCRYPT_TO" in ./*) BACKUP_ENCRYPT_TO="$SELF_DIR/${BACKUP_ENCRYPT_TO#./}" ;; esac
  case "$BACKUP_IDENTITY" in ""|/*) ;; *) BACKUP_IDENTITY="$SELF_DIR/${BACKUP_IDENTITY#./}" ;; esac
  BACKUP_KEYS_STATE="$DATA_DIR/backup-keys.state"
  # The last backup made and the last that failed (backup_record_put).
  BACKUP_RECORD="$DATA_DIR/backup.last"
  # Verification and restore-drill records (backup_state_*).
  BACKUP_STATE="$DATA_DIR/backup.state"

  [ "$ENABLE_ELEMENT" != true ] || [ -n "$ELEMENT_HOST" ] || die "ENABLE_ELEMENT=true needs ELEMENT_HOST"
  if [ -n "$TURN_URIS" ] && [ -z "$TURN_SHARED_SECRET" ] && ! secret_setting_maybe_kept TURN_SHARED_SECRET; then
    die "TURN_URIS is set but TURN_SHARED_SECRET is empty"
  fi
  # The secret settings as the files give them; the values in use, which may
  # come from the secrets folder, are set by load_secret_settings. Never
  # exported to the programs eigenmatrix runs.
  local _n
  for _n in $(secret_setting_names); do SECRET_FILE_VALUE[$_n]="${!_n:-}"; export -n "${_n?}"; done
  load_coturn_config
  check_calls_config
  load_imessage_config
  load_telegram_config
  load_irc_config
  load_email_bridge_config
  load_bridge_access_config
  load_webhooks_config
  load_ecosystem_config
  load_homeserver_config
  load_mas_config
  load_clients_config
  load_auth_config
  resolve_topology
  resolve_redis
  load_proxy_config
  load_email_config
  load_extra_ca_config

  COMPOSE_FILE="$DATA_DIR/compose.yaml"
  LOCK_FILE="$DATA_DIR/versions.lock"
  PREVIOUS_LOCK="$DATA_DIR/versions.lock.previous"
  CONFIG_LOADED=1
}

