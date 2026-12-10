# shellcheck shell=bash
# --------------------------------------------------------------- sign-in ----
#
# AUTH=mas: accounts, sign-in and sessions move from Synapse to the Matrix
# Authentication Service (MAS), which Synapse asks about every access token
# (its matrix_authentication_service section). The sign-in service, mas, is
# reached by the reverse proxy through edge on MAS_PORT, which serves it as
# https://MAS_HOST. Its state is in a database of its own (MAS_DB) on the
# same server as the homeserver's; local passwords (PASSWORDS) and one
# upstream provider (OpenID Connect: Authentik, Keycloak and the like;
# OIDC_*) are its ways to sign in. On the homeserver's port, edge
# sends the older clients' routes /_matrix/client/*/login, logout and
# refresh to it, everything else to Synapse (render_edge), so the reverse
# proxy's entry for the homeserver stays as it is.
# Its configuration names files in /run/secrets for every secret (the
# encryption key of its database fields, its signing key, the secret it
# shares with Synapse, the database password and the provider's client
# secret). With AUTH=synapse, the default, none of this runs or is written.
#
# A server that has accounts in Synapse cannot simply switch: they have to be
# moved first (mas_require_migrated), and a server once on MAS does not
# switch back (auth_check). DATA_DIR/auth.state records the switch.

MAS_SIGNING_KEY=mas_signing_key.pem
AUTH_STATE_FILE_NAME=auth.state
# eigenmatrix's client in the sign-in service, for its admin API (a ULID, as
# client IDs there are), and the unpublished port that API listens on.
MAS_ADMIN_CLIENT_ID=00000000000000000MATR1XCT0
MAS_ADMIN_API_PORT=8081

# The ID of the upstream provider in the sign-in service: a ULID made from its
# issuer, so it stays the same for the same provider and changes with it (a
# new provider is a new entry; the old one, and the accounts linked to it, are
# switched off rather than handed to another provider's users).
mas_provider_id() {
  local alphabet=0123456789ABCDEFGHJKMNPQRSTVWXYZ h id=01 i
  h="$(printf '%s' "$OIDC_ISSUER" | sha256sum | cut -c1-48)"
  for ((i = 0; i < 48; i += 2)); do id+="${alphabet:$(( 16#${h:i:2} % 32 )):1}"; done
  echo "$id"
}

# Whether the provider needs a client secret (OIDC_CLIENT_SECRET,
# set with 'eigenmatrix secrets set OIDC_CLIENT_SECRET').
oidc_secret_needed() { [ -n "$OIDC_ISSUER" ] && [ "$OIDC_AUTH_METHOD" != none ]; }

# Before anything is rendered: a provider that needs a client secret has one.
oidc_secret_check() {
  oidc_secret_needed || return 0
  [ ! -s "$(secret_file OIDC_CLIENT_SECRET)" ] || return 0
  die "OIDC_ISSUER is set, but the provider's client secret is not: give it to eigenmatrix with
  eigenmatrix secrets set OIDC_CLIENT_SECRET
(it asks for it, or reads it from standard input; it is kept in the secrets folder, never in $CONFIG_FILE).
For a provider whose application has no secret (a public client), set OIDC_AUTH_METHOD=none instead"
}

# The provider id in both layouts: Synapse's idp_id (which it keeps as
# it is for this one name, with no "oidc-" in front), so an account's link
# to the provider is stored as "oidc" (user_external_ids), and the sign-in
# service's synapse_idp_id, so a move (mas migrate) carries the links over.
OIDC_IDP_ID=oidc

mas_callback_url() { echo "https://$MAS_HOST/upstream/callback/$(mas_provider_id)"; }
mas_backchannel_url() { echo "https://$MAS_HOST/upstream/backchannel-logout/$(mas_provider_id)"; }

# The secrets the sign-in service reads, one "<name in /run/secrets> <file>"
# line each.
mas_secrets() {
  echo "mas_encryption_secret $(secret_file MAS_ENCRYPTION_SECRET)"
  echo "mas_signing_key $SECRETS_DIR/$MAS_SIGNING_KEY"
  echo "mas_shared_secret $(secret_file MAS_SHARED_SECRET)"
  echo "mas_db_password $SECRETS_DIR/mas_db_password"
  echo "mas_admin_client_secret $(secret_file MAS_ADMIN_CLIENT_SECRET)"
  ! oidc_secret_needed || echo "oidc_client_secret $(secret_file OIDC_CLIENT_SECRET)"
  [ -z "$SMTP_HOST" ] || [ -z "$SMTP_USER" ] || echo "smtp_password $(secret_file SMTP_PASSWORD)"
}

# Every file it reads at start: its config and those secrets.
mas_files() {
  local name f
  echo "$DATA_DIR/mas/config.yaml"
  while read -r name f; do echo "$f"; done < <(mas_secrets)
  [ -z "$EXTRA_CA_FILE" ] || extra_ca_bundle mas
  ! db_ssl_ca_staged || extra_ca_bundle database
}

# How the sign-in service takes one attribute from the provider: <claim>
# (none: not at all) and what to do with it (MAS's 'action').
mas_claim_import() { # <attribute> <claim> <action>
  echo "        $1:"
  if [ "$2" = none ]; then echo "          action: ignore"; return 0; fi
  echo "          action: $3"
  echo "          template: \"{{ user.$2 }}\""
}

render_mas() {
  local d="$DATA_DIR/mas" key="$SECRETS_DIR/$MAS_SIGNING_KEY"
  # Switched off, nothing is written or removed (a server on MAS does not
  # switch back, see auth_check; on one that never was there is nothing).
  [ "$AUTH" = mas ] || return 0
  ensure_dir "$d"

  # Its secrets (render_all puts them in the store, when the secrets are kept
  # encrypted, before anything starts). The key for what it encrypts in its
  # database: 32 bytes in hex, read as the file is (no newline), never
  # changed (a new one would make what it encrypted unreadable). The secret
  # it and the homeserver call each other with. The database password, in
  # the file it reads (trimmed; load_mas_config refuses a password that
  # would lose a space). And eigenmatrix's own client's, for its admin API (the
  # account commands): it can do anything there, so it goes to the service
  # and, on standard input, to eigenmatrix's calls (users_py), nowhere else.
  # The key and the signing key below are made only for a service that has
  # no stored data yet (mas_state_evidence).
  NEW_SECRETS=""
  if [ ! -f "$(secret_file MAS_ENCRYPTION_SECRET)" ] || [ ! -s "$key" ]; then
    if [ -z "$PLAN_SHADOW" ] || { [ "$DATABASE" = bundled ] && db_ready; }; then
      local ev; ev="$(mas_state_evidence)"
      # (up --replace-lost sign-in-keys: only the one that is missing is made.)
      [ -z "$ev" ] || lost_key sign-in-keys "$(signin_lost | xargs)" "the sign-in service has stored data ($ev)"
    fi
  fi
  if [ -n "$PLAN_SHADOW" ]; then
    local ms
    for ms in MAS_ENCRYPTION_SECRET MAS_SHARED_SECRET MAS_ADMIN_CLIENT_SECRET MAS_DB_PASSWORD; do
      if [ ! -f "$(secret_file "$ms")" ]; then
        local ph; ph="plan-placeholder-${ms,,}-$(rand)"
        PLAN_SHADOW_SECRETS+=("$ph")
        PLAN_NEW_SECRETS[mas]="${PLAN_NEW_SECRETS[mas]:+${PLAN_NEW_SECRETS[mas]} }${ms,,}"
        if [ "$ms" = MAS_ENCRYPTION_SECRET ]; then printf '%s' "$ph" | write_file "$(secret_file "$ms")"
        else printf '%s\n' "$ph" | write_file "$(secret_file "$ms")"; fi
        printf -v "$ms" '%s' "$ph"
      fi
    done
    if [ ! -s "$key" ]; then
      PLAN_NEW_SECRETS[mas]="${PLAN_NEW_SECRETS[mas]:+${PLAN_NEW_SECRETS[mas]} }$MAS_SIGNING_KEY"
      printf 'placeholder-mas-signing-key\n' | write_file "$key"
    fi
  else
    add_secret MAS_ENCRYPTION_SECRET "$(rand)" bare
    add_secret MAS_SHARED_SECRET "$(rand)"
    add_secret MAS_ADMIN_CLIENT_SECRET "$(rand)"
    # (The database password: its own role's, see db_app_ensure.)
    add_secret MAS_DB_PASSWORD "$(rand)"
    [ -z "$NEW_SECRETS" ] || info "generated in $SECRETS_DIR:$NEW_SECRETS"
    [ ! -f "$(secret_file MAS_DB_PASSWORD)" ] || MAS_DB_PASSWORD="$(<"$(secret_file MAS_DB_PASSWORD)")"

    # The key it signs its tokens with (an RSA key is required). Made once; it
    # is part of the backup.
    if [ ! -s "$key" ]; then
      info "generating the sign-in service's signing key in $key"
      local k
      k="$(openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 2>/dev/null)" && [ -n "$k" ] \
        || die "could not generate $key"
      printf '%s\n' "$k" | write_file "$key"
    fi
  fi

  {
    cat <<EOF
# Generated by eigenmatrix from config.env (AUTH=mas). Do not edit; change the
# settings and run 'eigenmatrix up'. Every secret is a file in /run/secrets
# (the secrets folder, mounted read-only), never in this file.
http:
  public_base: "https://$MAS_HOST/"
  listeners:
    - name: web
      resources:
        - name: discovery
        - name: human
        - name: oauth
        - name: compat
        - name: graphql
        - name: assets
      binds:
        - address: "0.0.0.0:8080"
    # Its admin API, for eigenmatrix's account commands only, and its health
    # check, for eigenmatrix: on the stack's network, not published (eigenmatrix
    # reaches them from the homeserver's container).
    - name: internal
      resources:
        - name: adminapi
        - name: health
      binds:
        - address: "0.0.0.0:$MAS_ADMIN_API_PORT"

database:
  host: $(yaml_str "$DB_HOST")
  port: $DB_PORT
  username: $(yaml_str "$(role_of mas)")
  password_file: /run/secrets/mas_db_password
  database: $(yaml_str "$MAS_DB")$(mas_db_tls)

matrix:
  kind: synapse
  homeserver: "$MATRIX_SERVER_NAME"
  endpoint: "http://synapse:8008"
  secret_file: /run/secrets/mas_shared_secret

secrets:
  encryption_file: /run/secrets/mas_encryption_secret
  keys:
    - key_file: /run/secrets/mas_signing_key

# eigenmatrix's own client: the account commands ('eigenmatrix user', 'invite')
# use the admin API with it (client credentials; the secret is a file).
clients:
  - client_id: "$MAS_ADMIN_CLIENT_ID"
    client_auth_method: client_secret_basic
    client_secret_file: /run/secrets/mas_admin_client_secret
policy:
  data:
    admin_clients:
      - "$MAS_ADMIN_CLIENT_ID"

# Local passwords, kept by this service (PASSWORDS).
passwords:
  enabled: $(yaml_bool "$PASSWORD_LOGIN")
EOF
    # Accounts moved from Synapse ('mas migrate') keep their passwords:
    # Synapse's hashes (bcrypt, of the NFKC-normalised password) are scheme 1,
    # and a password set or changed here, or one used to sign in, is hashed
    # anew with scheme 2. Only for such a server: on one that started on the
    # service, scheme 1 is the service's default (argon2id) and its hashes
    # would no longer match.
    if mas_synapse_passwords; then
      cat <<EOF
  schemes:
    - version: 1
      algorithm: bcrypt
      unicode_normalization: true
    - version: 2
      algorithm: argon2id
EOF
    fi
    if [ "$REGISTRATION" = invite ] && [ "$PASSWORDS" = true ]; then
      cat <<'EOF'
# REGISTRATION=invite: anyone with an invite code ('eigenmatrix invite create')
# may sign up with a name and password; nobody else.
account:
  password_registration_enabled: true
  password_registration_email_required: false
  password_registration_token_required: true
EOF
    else
      cat <<'EOF'
# Nobody signs up with a password on their own: accounts come from the
# provider below (if any) or are made by an admin.
account:
  password_registration_enabled: false
EOF
    fi
    # Email (SMTP_HOST, docs/email.md): it confirms the addresses people add
    # and, with passwords, sends the mail that resets a forgotten one. Its
    # password is a file. Without SMTP_HOST it sends none (its default).
    if email_password_reset; then echo "  password_recovery_enabled: true"; fi
    # Without email nobody could confirm a new address: not offered.
    [ -n "$SMTP_HOST" ] || echo "  email_change_allowed: false"
    if [ -n "$SMTP_HOST" ]; then
      cat <<EOF

email:
  from: $(yaml_str "$(email_from)")
  reply_to: $(yaml_str "$(email_from)")
  transport: smtp
  mode: $(case "$SMTP_TLS" in none) echo plain ;; *) echo "$SMTP_TLS" ;; esac)
  hostname: $(yaml_str "$SMTP_HOST")
  port: $((10#$SMTP_PORT))
EOF
      if [ -n "$SMTP_USER" ]; then
        echo "  username: $(yaml_str "$SMTP_USER")"
        echo "  password_file: /run/secrets/smtp_password"
      fi
    fi
    if [ -z "$OIDC_ISSUER" ]; then
      printf '\nupstream_oauth2:\n  providers: []\n'
    else
      cat <<EOF

# The sign-in provider (OIDC_*). Its redirect URI is
# $(mas_callback_url)
upstream_oauth2:
  providers:
    - id: "$(mas_provider_id)"
      synapse_idp_id: "$OIDC_IDP_ID"
      issuer: $(yaml_str "$OIDC_ISSUER")
EOF
      [ -z "$OIDC_NAME" ] || echo "      human_name: $(yaml_str "$OIDC_NAME")"
      echo "      client_id: $(yaml_str "$OIDC_CLIENT_ID")"
      ! oidc_secret_needed || echo "      client_secret_file: /run/secrets/oidc_client_secret"
      cat <<EOF
      token_endpoint_auth_method: $OIDC_AUTH_METHOD
      scope: $(yaml_str "$OIDC_SCOPES")
      discovery_mode: $OIDC_DISCOVERY
      fetch_userinfo: true
      on_backchannel_logout: $OIDC_BACKCHANNEL_LOGOUT
EOF
      # A first sign-in through the provider makes an account only with an
      # invite code (REGISTRATION=invite), or for anyone it admits
      # (OIDC_SIGNUP=anyone). With OIDC_SIGNUP=existing and no codes, only an
      # account that exists already (linked, or by its name with
      # OIDC_ON_CONFLICT=add) is signed in.
      [ "$OIDC_SIGNUP" != existing ] || echo "      registration_token_required: true"
      echo "      claims_imports:"
      mas_claim_import localpart "$OIDC_LOCALPART_CLAIM" require
      [ "$OIDC_LOCALPART_CLAIM" = none ] || echo "          on_conflict: $OIDC_ON_CONFLICT"
      mas_claim_import displayname "$OIDC_DISPLAYNAME_CLAIM" suggest
      mas_claim_import email "$OIDC_EMAIL_CLAIM" suggest
    fi
  } | write_file "$d/config.yaml"
}

synapse_mas_config() {
  # (The public address is named here because Synapse reads it from the
  # service once, when it starts: a new MAS_HOST changes this file, and so
  # the homeserver starts again too.)
  cat <<EOF

# AUTH=mas: accounts, sign-in and sessions belong to the Matrix Authentication
# Service, which this server asks about every access token. Synapse's own
# passwords and registration are off with this on. The service is public as
# https://$MAS_HOST/ (it says so itself; Synapse asks it when it starts).
matrix_authentication_service:
  enabled: true
  endpoint: "http://mas:8080/"
  secret_path: /run/secrets/mas_shared_secret
EOF
}

compose_mas() {
  cat <<EOF

  mas:
    image: $MAS_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      # Every file it reads at start: its config and its secrets (mas_files).
      eigenmatrix.config: "$LABEL_MAS"
    command: ["server"]
    environment:
      MAS_CONFIG: /etc/mas/config.yaml$(compose_ca_env mas)
EOF
  service_secrets < <(mas_secrets)
  if [ "$DATABASE" = bundled ]; then
    cat <<EOF
    depends_on:
      postgres:
        condition: service_healthy
EOF
  fi
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/mas/config.yaml" /etc/mas/config.yaml ro)$(compose_ca_bind mas)$(compose_db_ca_bind)
EOF
  compose_bounds mas
}

# ------------------------------------------------------------ the way in ----
#
# How the reverse proxy reaches the web services (docs/reverse-proxy.md,
# "Between the proxy and the stack"). In every layout 'edge', a small nginx,
# is the one way in: it serves every web port, each on its usual number, and
# passes each request on to its service, which publishes nothing itself.
# Three layouts:
#   default          edge publishes the ports in plain HTTP on BIND_ADDRESS
#                    (127.0.0.1 unless set).
#   PROXY_NETWORK    edge publishes nothing; it joins that Docker network
#                    (the operator's; the reverse proxy's container is on it)
#                    under names of this stack's own, <COMPOSE_PROJECT>-<role>
#                    (edge_name), each on its usual port. Only edge is on that
#                    network, so the other containers there reach these ports
#                    and nothing else of the stack (not the services' internal
#                    ports, such as the sign-in service's admin API). Two
#                    stacks on one network have different project names, so
#                    their names differ.
#   PROXY_TLS=true   edge serves the same ports over HTTPS only: published on
#                    BIND_ADDRESS, or under the names on PROXY_NETWORK when
#                    that is set too. The certificate is signed by an
#                    authority of the stack's own (proxy_tls_ensure), which
#                    the reverse proxy verifies it with.
# The TURN relay's and the call media server's ports are not web ports: they
# are published as before in every layout.
#
# What edge does besides passing requests on:
#   - The homeserver's internal APIs (/_synapse/ but /_synapse/client/: the
#     admin API, the sign-in service's API) answer 404. eigenmatrix and the
#     other services reach Synapse inside the stack, never through edge.
#   - With AUTH=mas, the older clients' sign-in routes on the homeserver's
#     port (/_matrix/client/*/login, logout and refresh) go to the sign-in
#     service, so the reverse proxy's entry for the homeserver stays as it is.
#   - The client's address: X-Forwarded-For is believed only from the hops
#     edge trusts (edge_trusted: the stack network's gateway, that is a proxy
#     on this machine, while the ports are published; PROXY_NETWORK's own
#     addresses but its gateway; PROXY_TRUSTED), taking the last address
#     that is not one of them; every service gets exactly that one address.
#     Synapse believes the first address of the header from anyone, so a
#     client could otherwise choose the address it is counted under.
#
# edge reaches each service by its container's name (<project>-<service>-1,
# as docker compose names them), which Docker keeps unique on the machine. A
# service's own name ("synapse") could also belong to a container of another
# stack on the shared network, and edge, which is on both networks, could
# then reach that one.

# The reverse proxy reaches the stack in another way than the default
# (published plain-HTTP ports on BIND_ADDRESS).
proxy_way_set() { [ "$PROXY_MODE" = bundled ] || [ -n "$PROXY_NETWORK" ] || [ "$PROXY_TLS" = true ]; }

# The web roles, every one there is, and those switched on.
EDGE_ALL_ROLES="homeserver element hydrogen cinny sable schildichat fluffychat commet wizardchat wellknown calls webhooks mas sygnal ntfy maubot"
edge_roles() {
  local _c
  echo homeserver
  [ "$ENABLE_ELEMENT" != true ] || echo element
  for _c in $EXTRA_CLIENTS; do
    ! client_enabled "$_c" || echo "$_c"
  done
  [ "$ENABLE_WELLKNOWN" != true ] || echo wellknown
  [ "$ENABLE_CALLS" != true ] || echo calls
  [ "$ENABLE_WEBHOOKS" != true ] || echo webhooks
  [ "$AUTH" != mas ] || echo mas
  [ "$ENABLE_SYGNAL" != true ] || echo sygnal
  [ "$ENABLE_NTFY" != true ] || echo ntfy
  [ "$ENABLE_MAUBOT" != true ] || echo maubot
}
edge_port_setting() { # <role>
  case "$1" in
    homeserver) echo SYNAPSE_PORT ;; element) echo ELEMENT_PORT ;;
    hydrogen|cinny|sable|schildichat|fluffychat|commet|wizardchat) client_port_setting "$1" ;;
    wellknown) echo WELLKNOWN_PORT ;;
    calls) echo CALLS_PORT ;; webhooks) echo WEBHOOKS_PORT ;; mas) echo MAS_PORT ;;
    sygnal) echo SYGNAL_PORT ;; ntfy) echo NTFY_PORT ;; maubot) echo MAUBOT_PORT ;;
  esac
}
edge_port() { # <role>
  case "$1" in
    homeserver) echo "$SYNAPSE_PORT" ;; element) echo "$ELEMENT_PORT" ;;
    hydrogen|cinny|sable|schildichat|fluffychat|commet|wizardchat) client_port "$1" ;;
    wellknown) echo "$WELLKNOWN_PORT" ;;
    calls) echo "$CALLS_PORT" ;; webhooks) echo "$WEBHOOKS_PORT" ;; mas) echo "$MAS_PORT" ;;
    sygnal) echo "$SYGNAL_PORT" ;; ntfy) echo "$NTFY_PORT" ;; maubot) echo "$MAUBOT_PORT" ;;
  esac
}
# The service behind a role, and its port inside the stack.
edge_upstream() { # <role>
  case "$1" in
    homeserver) echo "$(hs_service_name) 8008" ;;
    element) echo "element 80" ;;
    hydrogen|cinny|sable|schildichat|fluffychat|commet|wizardchat) echo "$1 8080" ;;
    wellknown) echo "wellknown 8080" ;; calls) echo "rtc-proxy 8080" ;;
    webhooks) echo "hookshot 9000" ;; mas) echo "mas 8080" ;;
    sygnal) echo "sygnal 5000" ;; ntfy) echo "ntfy 8080" ;; maubot) echo "maubot 29316" ;;
  esac
}
# A role's name on PROXY_NETWORK.
edge_name() { echo "$COMPOSE_PROJECT-$1"; } # <role>

# Public DNS hostname for a web role.
edge_host() { # <role>
  case "$1" in
    homeserver) echo "$MATRIX_HOMESERVER_HOST" ;;
    element) echo "$ELEMENT_HOST" ;;
    hydrogen|cinny|sable|schildichat|fluffychat|commet|wizardchat) client_host "$1" ;;
    wellknown) echo "$MATRIX_SERVER_NAME" ;;
    calls) echo "$CALLS_HOST" ;;
    webhooks) echo "$WEBHOOKS_HOST" ;;
    mas) echo "$MAS_HOST" ;;
    sygnal) echo "$SYGNAL_HOST" ;;
    ntfy) echo "$NTFY_HOST" ;;
    maubot) echo "$MAUBOT_HOST" ;;
  esac
}

# Where the reverse proxy forwards a role's public name to, for messages.
proxy_target() { # <role>
  if [ "$PROXY_MODE" = bundled ]; then
    echo "https://$(edge_host "$1") (via bundled Traefik v3 -> edge:$(edge_port "$1"))"
    return 0
  fi
  local scheme=http; [ "$PROXY_TLS" != true ] || scheme=https
  if [ -n "$PROXY_NETWORK" ]; then echo "$scheme://$(edge_name "$1"):$(edge_port "$1")"
  else echo "$scheme://<this host>:$(edge_port "$1")"; fi
}

# How eigenmatrix itself reaches a web service: the way the reverse proxy
# does. Published ports from this machine (with PROXY_TLS over HTTPS,
# verified with the stack's authority); with PROXY_NETWORK or PROXY_MODE=bundled,
# where nothing is published on edge, from inside edge.
web_base() { # <role>
  local scheme=http host
  [ "$PROXY_TLS" != true ] || scheme=https
  if [ "$PROXY_MODE" = bundled ]; then host="127.0.0.1"; scheme=http
  elif [ -n "$PROXY_NETWORK" ]; then host="$(edge_name "$1")"
  else host="$BIND_ADDRESS"; [ "$host" != 0.0.0.0 ] || host=127.0.0.1; fi
  echo "$scheme://$host:$(edge_port "$1")"
}
# curl to <path> of a role's service, with the curl options given. Standard
# input is not read (a password piped to eigenmatrix is read after this),
# except with --stdin.
web_curl() { # [--stdin] <role> <path> [curl options...]
  local input=/dev/null url tls=()
  if [ "$1" = --stdin ]; then input=/dev/stdin; shift; fi
  url="$(web_base "$1")$2"; shift 2
  if [ "$PROXY_MODE" = bundled ] || [ -n "$PROXY_NETWORK" ]; then
    [ "$PROXY_TLS" != true ] || tls=(--cacert /run/secrets/proxy_tls_ca)
    compose exec -T edge curl ${tls[@]+"${tls[@]}"} "$@" "$url" < "$input"
  else
    [ "$PROXY_TLS" != true ] || tls=(--cacert "$SECRETS_DIR/proxy_tls_ca.crt")
    curl ${tls[@]+"${tls[@]}"} "$@" "$url" < "$input"
  fi
}
web_code() { # <role> <path>: the HTTP status, 000 for none
  local c; c="$(web_curl "$1" "$2" -s -m 8 -o /dev/null -w '%{http_code}' 2>/dev/null)" || true; echo "${c:-000}"
}

# A generated nginx config (edge's, the call proxy's, the lookup files'),
# written only once the nginx image (NGINX_IMAGE) accepts it: 'nginx -t' in a
# throwaway container with no network, given the files the config names as
# the service gets them (<docker run options>). A config nginx refuses stops
# eigenmatrix before the file is replaced, naming it and quoting nginx, so
# the service keeps the one it runs with and nothing is started. Each check
# is remembered in edge/nginx-checked (the file's name and a digest of the
# image, the content and the files given), so an 'up' that changes none of
# them starts no container for it.
NGINX_TEST='mkdir /tmp/conf.d && cat > /tmp/conf.d/default.conf && : > /tmp/edge-gateway.conf &&
  sed -e "s#/etc/nginx/conf.d/#/tmp/conf.d/#" -e "s#^pid .*#pid /tmp/nginx.pid;#" /etc/nginx/nginx.conf > /tmp/nginx.conf &&
  nginx -t -q -c /tmp/nginx.conf'
nginx_write() { # <file> [docker run options...]; the content on standard input
  local f="$1" content name sum m out cache="$DATA_DIR/edge/nginx-checked" img="$NGINX_IMAGE"
  shift
  content="$(cat)"
  name="${f#"$DATA_DIR"/}"
  sum="$( { printf '%s\n' "$NGINX_IMAGE" "$content"; for m in "$@"; do case "$m" in /*:*) sha256sum < "${m%%:*}" ;; esac; done; } | sha256sum | cut -c1-32)"
  ensure_dir "$DATA_DIR/edge"
  if ! grep -qxF "$name $sum" "$cache" 2>/dev/null; then
    if [ -n "$PLAN_SHADOW" ] && ! docker image inspect "$img" >/dev/null 2>&1; then
      local run_img=""
      run_img="$(docker ps -a --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" --filter "label=com.docker.compose.service=edge" --format '{{.Image}}' 2>/dev/null | head -n 1 || true)"
      if [ -n "$run_img" ] && docker image inspect "$run_img" >/dev/null 2>&1; then img="$run_img"; else img=""; fi
    fi
    if [ -n "$img" ]; then
      out="$(printf '%s\n' "$content" | oneoff "$img" -i --network none --user "$RUN_UID:$RUN_GID" \
          --tmpfs "/var/cache/nginx:rw,nosuid,nodev,$ONEOFF_TMPFS,mode=0700,uid=$RUN_UID,gid=$RUN_GID" "$@" --entrypoint sh -- -c "$NGINX_TEST" 2>&1)" \
        || die "nginx refuses the config eigenmatrix made for $f (NGINX_IMAGE $img): it was not written, and nothing was started or restarted. nginx said:
$(grep -v 'test failed$' <<<"$out" | sed 's/^/  /')"
    fi
    if [ -z "$PLAN_SHADOW" ]; then
      { grep -v "^$name " "$cache" 2>/dev/null || true; echo "$name $sum"; } | write_file "$cache"
    fi
  fi
  printf '%s\n' "$content" | write_file "$f"
}

# Offline nginx -t validation of an existing config file (--network none).
# Returns 0 on success; prints sanitized error on stderr and returns 1 on failure.
nginx_test_file() { # <file> [docker run options...]
  local f="$1" img="$NGINX_IMAGE" out=""
  shift
  [ -f "$f" ] && [ ! -L "$f" ] || { echo "missing or non-regular nginx config: $f" >&2; return 1; }
  if [ -z "$img" ] || ! docker image inspect "$img" >/dev/null 2>&1; then
    local run_img=""
    run_img="$(docker ps -a --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
      --filter "label=com.docker.compose.service=edge" --format '{{.Image}}' 2>/dev/null | head -n 1 || true)"
    if [ -n "$run_img" ] && docker image inspect "$run_img" >/dev/null 2>&1; then
      img="$run_img"
    else
      echo "nginx image unavailable locally" >&2
      return 2
    fi
  fi
  out="$(oneoff "$img" -i --network none --user "$RUN_UID:$RUN_GID" \
    --tmpfs "/var/cache/nginx:rw,nosuid,nodev,$ONEOFF_TMPFS,mode=0700,uid=$RUN_UID,gid=$RUN_GID" \
    "$@" --entrypoint sh -- -c "$NGINX_TEST" < "$f" 2>&1)" && return 0
  printf '%s\n' "$(grep -v 'test failed$' <<<"$out" | head -n 4 | tr '\n' ' ' | term_sanitize)" >&2
  return 1
}

# IPv4 addresses as numbers and back, for edge_trusted.
ip4_num() { local IFS=.; set -- $1; echo $(( ($1 << 24) | ($2 << 16) | ($3 << 8) | $4 )); } # <a.b.c.d>
ip4_text() { echo "$(( ($1 >> 24) & 255 )).$(( ($1 >> 16) & 255 )).$(( ($1 >> 8) & 255 )).$(( $1 & 255 ))"; } # <number>
# The ranges that make up an IPv4 range less one address in it (its
# gateway), one per line: one range per bit of the host part. The whole
# range when the address is not in it.
ip4_range_less() { # <a.b.c.d/n> <a.b.c.d>
  local n="${1#*/}" net gw mask b
  net="$(ip4_num "${1%/*}")"; gw="$(ip4_num "$2")"
  mask=$(( n == 0 ? 0 : (0xFFFFFFFF << (32 - n)) & 0xFFFFFFFF ))
  net=$(( net & mask ))
  if [ $(( gw & mask )) != "$net" ]; then echo "$(ip4_text "$net")/$n"; return 0; fi
  for ((b = n + 1; b <= 32; b++)); do
    mask=$(( (0xFFFFFFFF << (32 - b)) & 0xFFFFFFFF ))
    echo "$(ip4_text $(( (gw ^ (1 << (32 - b))) & mask )))/$b"
  done
}
# The bits of an IPv4 or IPv6 address as a string of 0s and 1s (32 or 128
# of them); nothing for what is neither. IPv6 may end in a dotted IPv4
# address (::ffff:10.0.0.1).
ip_bitstring() { # <address>
  local a="$1" h out="" i n head tail
  local -a hs=() ts=()
  if [[ $a != *:* ]]; then
    [[ $a =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 0
    for i in 1 2 3 4; do
      n=$((10#${BASH_REMATCH[i]})); (( n < 256 )) || return 0
      for ((h = 7; h >= 0; h--)); do out+=$(( (n >> h) & 1 )); done
    done
    echo "$out"; return 0
  fi
  if [[ $a =~ ^(.*:)([0-9]{1,3}(\.[0-9]{1,3}){3})$ ]]; then
    n="$(ip_bitstring "${BASH_REMATCH[2]}")"; [ -n "$n" ] || return 0
    a="${BASH_REMATCH[1]}$(printf '%x:%x' "$((2#${n:0:16}))" "$((2#${n:16:16}))")"
  fi
  case "$a" in *::*::*) return 0 ;; esac
  if [[ $a == *::* ]]; then
    head="${a%%::*}"; tail="${a#*::}"
    [ -z "$head" ] || IFS=: read -r -a hs <<<"$head"
    [ -z "$tail" ] || IFS=: read -r -a ts <<<"$tail"
    (( ${#hs[@]} + ${#ts[@]} <= 7 )) || return 0
    for ((i = ${#hs[@]} + ${#ts[@]}; i < 8; i++)); do hs+=(0); done
    hs+=(${ts[@]+"${ts[@]}"})
  else
    IFS=: read -r -a hs <<<"$a"
  fi
  (( ${#hs[@]} == 8 )) || return 0
  for h in "${hs[@]}"; do
    [[ $h =~ ^[0-9a-fA-F]{1,4}$ ]] || return 0
    n=$((16#$h))
    for ((i = 15; i >= 0; i--)); do out+=$(( (n >> i) & 1 )); done
  done
  echo "$out"
}
# Whether the range <address[/n]> (an address alone: just it) lies inside
# one of <ranges> of its own family.
cidr_covered() { # <range> <ranges...>
  local s sb sn r rb rn
  s="${1%/*}"; sb="$(ip_bitstring "$s")"; [ -n "$sb" ] || return 1
  sn="${#sb}"; [[ $1 != */* ]] || sn="${1#*/}"
  [[ $sn =~ ^[0-9]{1,3}$ ]] && (( 10#$sn <= ${#sb} )) || return 1
  shift
  for r in "$@"; do
    rb="$(ip_bitstring "${r%/*}")"
    [ "${#rb}" = "${#sb}" ] || continue
    rn="${#rb}"; [[ $r != */* ]] || rn="${r#*/}"
    [[ $rn =~ ^[0-9]{1,3}$ ]] && (( 10#$rn <= ${#rb} && 10#$sn >= 10#$rn )) || continue
    [ "${sb:0:10#$rn}" = "${rb:0:10#$rn}" ] && return 0
  done
  return 1
}
# Whether two ranges share an address: one holds the other.
cidr_overlap() { cidr_covered "$1" "$2" || cidr_covered "$2" "$1"; } # <range> <range>

# A size setting (50M: a number, optionally followed by K, M, G or T, each
# 1024 times the one before, as the homeserver reads it) in bytes; nothing
# for anything else: 0, a leading zero, or more than fits in 62 bits.
size_bytes() { # <size>
  [[ $1 =~ ^([1-9][0-9]{0,14})([KMGT]?)$ ]] || return 0
  local n="${BASH_REMATCH[1]}" s=0
  case "${BASH_REMATCH[2]}" in K) s=10 ;; M) s=20 ;; G) s=30 ;; T) s=40 ;; esac
  (( 10#$n < (1 << (62 - s)) )) || return 0
  echo $(( 10#$n << s ))
}

# The hops edge believes X-Forwarded-For from, as written into its config:
# "<address or range> <the setting it comes from>" lines. With PROXY_NETWORK
# every address of that network but its gateway (through which whatever reaches the proxy from this machine, or
# over IPv6 through Docker's own forwarding, arrives: a client there must not
# choose its address), then PROXY_TRUSTED. A PROXY_NETWORK that does not
# exist (yet) adds nothing: the next 'up' writes it. Its IPv6 ranges are not
# trusted by themselves (PROXY_TRUSTED can name them). The stack network's
# gateway, a proxy on this machine at a published port, is added when edge
# starts (its start.sh), as that network may not exist yet either.
edge_trusted() {
  local subnet gw
  if [ "$PROXY_MODE" = bundled ]; then
    # Bundled Traefik v3 reaches edge exclusively over the isolated traefik_edge
    # network (learned at container boot in edge's start.sh -> /tmp/edge-gateway.conf).
    :
  elif [ -n "$PROXY_NETWORK" ] && [ -n "$(proxy_network_id)" ]; then
    while read -r subnet gw; do
      [[ $subnet =~ ^[0-9.]+/[0-9]+$ ]] || continue
      # (Docker gives a network the range's first address as its gateway
      # when none was asked for.)
      [ -n "$gw" ] || gw="$(ip4_text $(( $(ip4_num "${subnet%/*}") + 1 )))"
      ip4_range_less "$subnet" "$gw" | sed 's/$/ PROXY_NETWORK/'
    done < <(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{"\n"}}{{end}}' "$PROXY_NETWORK" 2>/dev/null || true)
  fi
  [ -z "$PROXY_TRUSTED" ] || printf '%s PROXY_TRUSTED\n' $PROXY_TRUSTED
}

render_edge() {
  local d="$DATA_DIR/edge" role svc port ssl="" t tls=()
  ensure_dir "$d"
  if [ "$PROXY_TLS" = true ]; then
    proxy_tls_ensure; ssl=" ssl"
    # (For nginx -t, which loads them: as edge gets them.)
    local tcrt tkey
    tcrt="$(plan_src "$SECRETS_DIR/proxy_tls.crt")" || tcrt="$SECRETS_DIR/proxy_tls.crt"
    tkey="$(plan_src "$SECRETS_DIR/proxy_tls.key")" || tkey="$SECRETS_DIR/proxy_tls.key"
    if [ -n "$PLAN_SHADOW" ]; then
      local f
      for f in "$tcrt" "$tkey"; do
        case "$f" in
          "$PLAN_SHADOW"/*)
            if [ "$(id -u)" = 0 ]; then chown "$RUN_UID:$RUN_GID" "$f" 2>/dev/null || true
            else chmod 644 "$f" 2>/dev/null || true; fi ;;
        esac
      done
    fi
    tls=(-v "$tcrt:/run/secrets/proxy_tls_cert:ro" -v "$tkey:/run/secrets/proxy_tls_key:ro")
  fi
  {
    cat <<'EOF'
# Generated by eigenmatrix. Do not edit.
# The reverse proxy's way into the stack: one server per web service, on its
# usual port, passing each request on to the service.
map $http_upgrade $connection_upgrade { default upgrade; '' close; }
# Docker's resolver, so this starts even before the services it fronts.
resolver 127.0.0.11 valid=10s ipv6=off;

# The client's address. X-Forwarded-For is believed only from the hops
# trusted below: the last address there that is not one of theirs is the
# client's. From any other hop, the client is the hop itself. Each service
# gets that one address, and none a client wrote.
real_ip_header X-Forwarded-For;
real_ip_recursive on;
EOF
    if [ -z "$PROXY_NETWORK" ]; then
      cat <<'EOF'
# The trusted proxy hop learned at edge startup (the stack network's gateway
# for published ports, or the isolated traefik_edge peer subnet for PROXY_MODE=bundled).
include /tmp/edge-gateway.conf;
EOF
    fi
    edge_trusted | while read -r t why; do echo "set_real_ip_from $t;  # $why"; done
    cat <<'EOF'
# Each request with the client's address and the hop's, which 'eigenmatrix
# doctor' reads: its path without the query, where some clients put their
# access token. edge's own health check is not logged.
log_format edge '$remote_addr via $realip_remote_addr [$time_local] "$request_method $uri $server_protocol" $status $body_bytes_sent "$http_user_agent"';
map "$realip_remote_addr $uri" $edge_log { "127.0.0.1 /health" 0; default 1; }

# Bodies of any size (but uploads to the homeserver, below), long requests
# (sync) and WebSockets (calls) pass unbuffered. The services set limits of
# their own.
client_max_body_size 0;
proxy_http_version 1.1;
proxy_request_buffering off;
proxy_buffering off;
proxy_read_timeout 600s;
proxy_send_timeout 600s;
proxy_set_header Host $host;
proxy_set_header X-Forwarded-For $remote_addr;
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header Forwarded "";
# Nothing else a client says about the hops before it: no service gets these
# (Synapse and the sign-in service take their public address from their
# config).
proxy_set_header X-Forwarded-Host "";
proxy_set_header X-Forwarded-Port "";
proxy_set_header X-Forwarded-Server "";
proxy_set_header X-Forwarded-Prefix "";
proxy_set_header X-Forwarded-Scheme "";
proxy_set_header X-Forwarded-Ssl "";
proxy_set_header X-Forwarded-Uri "";
proxy_set_header X-Forwarded-Method "";
proxy_set_header X-Forwarded-Client-Cert "";
proxy_set_header X-Original-URL "";
proxy_set_header X-Original-Forwarded-For "";
# The public addresses are HTTPS, whatever the hop before edge was.
proxy_set_header X-Forwarded-Proto https;
proxy_set_header Upgrade $http_upgrade;
proxy_set_header Connection $connection_upgrade;
EOF
    if [ "$PROXY_TLS" = true ]; then
      cat <<'EOF'

# PROXY_TLS=true: HTTPS only (a plain-HTTP request is answered with 400 and
# not passed on), with the stack's own certificate; TLS 1.2 and 1.3.
ssl_certificate     /run/secrets/proxy_tls_cert;
ssl_certificate_key /run/secrets/proxy_tls_key;
ssl_protocols TLSv1.2 TLSv1.3;
ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305;
ssl_prefer_server_ciphers off;
ssl_session_cache shared:edge:1m;
ssl_session_timeout 1h;
ssl_session_tickets off;
EOF
    fi
    local _client_pool_n=0 _client_pool_pfx=""
    if [ "$EFF_GENERIC_WORKERS" -gt 0 ]; then
      _client_pool_n="$EFF_GENERIC_WORKERS"; _client_pool_pfx="synapse-worker"
    elif [ "$EFF_CLIENT_WORKERS" -gt 0 ]; then
      _client_pool_n="$EFF_CLIENT_WORKERS"; _client_pool_pfx="synapse-client"
    fi
    if [ "$_client_pool_n" -gt 1 ]; then
      local _wi _wpct
      case "$_client_pool_n" in
        2) _wpct="50%" ;;
        3) _wpct="33.33%" ;;
        4) _wpct="25%" ;;
        5) _wpct="20%" ;;
        6) _wpct="16.66%" ;;
        7) _wpct="14.28%" ;;
        8) _wpct="12.5%" ;;
      esac
      echo
      echo "# Load-balance client sync and client requests across $_client_pool_pfx workers."
      echo 'split_clients "$request_id" $synapse_client_worker {'
      for ((_wi = 1; _wi < _client_pool_n; _wi++)); do
        echo "  $_wpct http://$COMPOSE_PROJECT-$_client_pool_pfx-$_wi-1:8083;"
      done
      echo "  * http://$COMPOSE_PROJECT-$_client_pool_pfx-$_client_pool_n-1:8083;"
      echo "}"
    fi
    if [ "$ENABLE_FEDERATION" = true ] && [ "$EFF_FED_READERS" -gt 1 ]; then
      local _fi _fpct
      case "$EFF_FED_READERS" in
        2) _fpct="50%" ;;
        3) _fpct="33.33%" ;;
        4) _fpct="25%" ;;
      esac
      echo
      echo "# Load-balance incoming federation across dedicated federation reader workers."
      echo 'split_clients "$request_id" $synapse_fed_reader {'
      for ((_fi = 1; _fi < EFF_FED_READERS; _fi++)); do
        echo "  $_fpct http://$COMPOSE_PROJECT-synapse-federation-reader-$_fi-1:8084;"
      done
      echo "  * http://$COMPOSE_PROJECT-synapse-federation-reader-$EFF_FED_READERS-1:8084;"
      echo "}"
    fi
    if [ "$EFF_EVENT_PERSISTERS" -gt 1 ]; then
      local _ei _epct
      case "$EFF_EVENT_PERSISTERS" in
        2) _epct="50%" ;;
        3) _epct="33.33%" ;;
        4) _epct="25%" ;;
      esac
      echo
      echo "# Extract room ID for deterministic room-ID hash affinity across event persisters."
      cat <<'EOF'
map $uri $synapse_room_key {
  ~^/_matrix/client/(?:r0|v3|unstable/io\.element\.msc4306)/rooms/([^/]+) $1;
  default $request_id;
}
EOF
      echo
      echo "# Deterministic MurmurHash2 bucketing by room ID (same room -> same event persister)."
      echo 'split_clients "$synapse_room_key" $synapse_event_persister {'
      for ((_ei = 1; _ei < EFF_EVENT_PERSISTERS; _ei++)); do
        echo "  $_epct http://$COMPOSE_PROJECT-synapse-event-persister-$_ei-1:8086;"
      done
      echo "  * http://$COMPOSE_PROJECT-synapse-event-persister-$EFF_EVENT_PERSISTERS-1:8086;"
      echo "}"
    fi
    local _ep_pass=""
    if [ "$EFF_EVENT_PERSISTERS" -eq 1 ]; then
      _ep_pass="    set \$upstream http://$COMPOSE_PROJECT-synapse-event-persister-1-1:8086;
    proxy_pass \$upstream;"
    elif [ "$EFF_EVENT_PERSISTERS" -gt 1 ]; then
      _ep_pass='    proxy_pass $synapse_event_persister;'
    fi
    for role in $(edge_roles); do
      read -r svc port <<<"$(edge_upstream "$role")"
      cat <<EOF

# $role
server {
  listen $(edge_port "$role")$ssl;
  server_name _;
  access_log /var/log/nginx/access.log edge if=\$edge_log;
EOF
      if [ "$role" = homeserver ]; then
        if hs_is_synapse; then
          cat <<EOF
  # Synapse's internal APIs (its admin API; with AUTH=mas the sign-in
  # service's) are not public: eigenmatrix and the other services reach
  # Synapse inside the stack. Its pages for people (/_synapse/client/:
  # single sign-on, password reset) are.
  location ^~ /_synapse/ { return 404; }
  location ^~ /_synapse/client/ {
    set \$upstream http://$COMPOSE_PROJECT-$svc-1:$port;
    proxy_pass \$upstream;
  }
EOF
        fi
        cat <<EOF
  # Uploads: up to MAX_UPLOAD_SIZE ($MAX_UPLOAD_SIZE), and above it 413 from here,
  # before any of the body is passed on. (The homeserver refuses them too,
  # but as the body is on its way, which reaches the client as error 502.)
  location ~ ^/_matrix/media/[^/]+/upload(/|\$) {
    client_max_body_size $(size_bytes "$MAX_UPLOAD_SIZE");
    error_page 413 = @upload_too_large;
    set \$upstream http://$COMPOSE_PROJECT-$([ "$EFF_MEDIA_WORKER" = true ] && echo "synapse-media-worker-1:8085" || echo "$svc-1:$port");
    proxy_pass \$upstream;
  }
  # (The answer the homeserver gives, so that apps show their usual message:
  # Matrix's error in JSON, readable by the web client from another name.)
  location @upload_too_large {
    default_type application/json;
    add_header Access-Control-Allow-Origin * always;
    return 413 '{"errcode":"M_TOO_LARGE","error":"The upload is larger than this server accepts"}';
  }
EOF
        [ "$AUTH" != mas ] || cat <<EOF
  # AUTH=mas: the older clients' sign-in routes to the sign-in service.
  location ~ ^/_matrix/client/[^/]+/(login|logout|refresh)(/|\$) {
    set \$upstream http://$COMPOSE_PROJECT-mas-1:8080;
    proxy_pass \$upstream;
  }
EOF
        if [ "$EFF_MEDIA_WORKER" = true ]; then
          cat <<EOF
  # media worker enabled: media downloads, thumbnails, and URL previews.
  location ~ ^/_matrix/(media|client/v1/media|federation/v1/media)/ {
    set \$upstream http://$COMPOSE_PROJECT-synapse-media-worker-1:8085;
    proxy_pass \$upstream;
  }
EOF
        fi
        if [ -n "$_ep_pass" ]; then
          cat <<EOF
  # event_persister ($EFF_EVENT_PERSISTERS): room write endpoints with room-ID affinity.
  location ~ ^/_matrix/client/(r0|v3)/rooms/([^/]+)/(send|state|redact|join|invite|leave|kick|ban|unban|forget)(/|\$) {
$_ep_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/createRoom\$ {
$_ep_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/join/ {
$_ep_pass
  }
EOF
          if [ "$EFF_STREAM_WRITERS_MODE" != main ]; then
            cat <<EOF
  # event_persister ($EFF_EVENT_PERSISTERS): direct-write receipts & thread subscriptions.
  location ~ ^/_matrix/client/(r0|v3)/rooms/([^/]+)/(receipt|read_markers)(/|\$) {
$_ep_pass
  }
  location ~ ^/_matrix/client/(r0|v3|unstable/io\.element\.msc4306)/rooms/([^/]+)/thread/[^/]+/subscription\$ {
$_ep_pass
  }
EOF
          fi
        fi
        if [ "$_client_pool_n" -gt 0 ]; then
          local _gw_pass
          if [ "$_client_pool_n" -eq 1 ]; then
            _gw_pass="    set \$upstream http://$COMPOSE_PROJECT-$_client_pool_pfx-1-1:8083;
    proxy_pass \$upstream;"
          else
            _gw_pass='    proxy_pass $synapse_client_worker;'
          fi
          cat <<EOF
  # $_client_pool_pfx ($_client_pool_n): client sync and client requests.
  location ~ ^/_matrix/client/(r0|v3)/sync\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/unstable/org\.matrix\.simplified_msc3575/sync\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(api/v1|r0|v3)/events\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(api/v1|r0|v3)/initialSync\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(api/v1|r0|v3)/rooms/[^/]+/initialSync\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(api/v1|r0|v3)/rooms/[^/]+/messages\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(api/v1|r0|v3)/rooms/[^/]+/members\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(api/v1|r0|v3)/rooms/[^/]+/state {
$_gw_pass
  }
  location ~ ^/_matrix/client/(api/v1|r0|v3)/rooms/[^/]+/context/ {
$_gw_pass
  }
  location ~ ^/_matrix/client/versions\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/joined_rooms\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/publicRooms\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/user/[^/]+/filter {
$_gw_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/keys/query\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/keys/changes\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/keys/claim\$ {
$_gw_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/keys/upload {
$_gw_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/devices {
$_gw_pass
  }
EOF
        fi
        if [ "$ENABLE_FEDERATION" = true ]; then
          local _fed_pass="" _fed_send_pass=""
          if [ "$EFF_FED_READERS" -eq 1 ]; then
            _fed_pass="    set \$upstream http://$COMPOSE_PROJECT-synapse-federation-reader-1-1:8084;
    proxy_pass \$upstream;"
          elif [ "$EFF_FED_READERS" -gt 1 ]; then
            _fed_pass='    proxy_pass $synapse_fed_reader;'
          elif [ "$EFF_GENERIC_WORKERS" -eq 1 ]; then
            _fed_pass="    set \$upstream http://$COMPOSE_PROJECT-synapse-worker-1-1:8083;
    proxy_pass \$upstream;"
          elif [ "$EFF_GENERIC_WORKERS" -gt 1 ]; then
            _fed_pass='    proxy_pass $synapse_client_worker;'
          fi
          if [ "$EFF_FED_READERS" -gt 0 ]; then
            _fed_send_pass="$_fed_pass"
          elif [ -n "$_ep_pass" ]; then
            _fed_send_pass="$_ep_pass"
          else
            _fed_send_pass="$_fed_pass"
          fi
          if [ -n "$_fed_pass" ]; then
            cat <<EOF
  location ~ ^/_matrix/federation/v1/(event|state|state_ids|backfill|get_missing_events|publicRooms|query|make_join|make_leave|send_join|send_leave|invite|event_auth|timestamp_to_event|exchange_third_party_invite|user/devices)/ {
$_fed_pass
  }
  location ~ ^/_matrix/federation/v2/(send_join|send_leave|invite)/ {
$_fed_pass
  }
  location ~ ^/_matrix/federation/v1/version\$ {
$_fed_pass
  }
  location ~ ^/_matrix/key/v2/query {
$_fed_pass
  }
EOF
          fi
          if [ -n "$_fed_send_pass" ]; then
            cat <<EOF
  location ~ ^/_matrix/federation/v1/send/ {
$_fed_send_pass
  }
EOF
          fi
        fi
      fi
      if [ "$role" = element ]; then
        cat <<EOF
  # The files of custom/element-assets (docs/clients.md): a picture or a
  # style sheet the web client loads, or a page it fetches, works as
  # always; one opened by itself (a link to an svg or html file) runs in a
  # sandbox, without scripts and without the web client's origin, so it
  # cannot reach anyone's session. Asked for anew each time: a changed
  # file shows at once.
  location ^~ /custom/ {
    add_header Content-Security-Policy "sandbox; default-src 'none'; img-src 'self' data:; style-src 'self' 'unsafe-inline'" always;
    add_header X-Content-Type-Options nosniff always;
    add_header Cache-Control no-cache always;
    set \$upstream http://$COMPOSE_PROJECT-$svc-1:$port;
    proxy_pass \$upstream;
  }
EOF
      fi
      if [ "$role" = webhooks ]; then
        if webhooks_has_oauth; then
          cat <<EOF
  # OAuth callbacks for enabled native GitHub / Jira integrations on port 9000
  # (internal appservice port 9993 is never exposed publicly).
  location ^~ /bridge_oauth/ {
    rewrite ^/bridge_oauth/(.*)\$ /\$1 break;
    set \$upstream http://$COMPOSE_PROJECT-$svc-1:$port;
    proxy_pass \$upstream;
  }
EOF
        else
          cat <<EOF
  location ^~ /bridge_oauth/ {
    return 404;
  }
EOF
        fi
      fi
      if [ "$role" = sygnal ]; then
        cat <<EOF
  # Sygnal Push Gateway: expose ONLY /_matrix/push/v1/notify publicly.
  location = /_matrix/push/v1/notify {
    set \$upstream http://$COMPOSE_PROJECT-$svc-1:$port;
    proxy_pass \$upstream;
  }
  location / { return 404; }
}
EOF
        continue
      fi
      cat <<EOF
  location / {
    set \$upstream http://$COMPOSE_PROJECT-$svc-1:$port;
    proxy_pass \$upstream;
  }
}
EOF
    done
    if [ "$ENABLE_AI_BOT" = true ] || [ "$ENABLE_MUSIC_BOT" = true ] || [[ " $BRIDGES " == *" email "* ]] || [ "$EFF_MEDIA_WORKER" = true ]; then
      cat <<EOF
# Internal-only homeserver proxy for bots, bridges, and services (keeps internal
# client and media traffic on the stack network, routes media to
# synapse-media-worker when enabled, and blocks /_synapse/*).
server {
  listen 18008;
  server_name _;
  access_log /var/log/nginx/access.log edge if=\$edge_log;
EOF
      if [ -n "$PROXY_NETWORK" ] && [ -n "$(proxy_network_id)" ]; then
        local _psub _pgw
        while read -r _psub _pgw; do
          [[ $_psub =~ ^[0-9.]+/[0-9]+$ ]] || continue
          echo "  deny $_psub;"
        done < <(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{"\n"}}{{end}}' "$PROXY_NETWORK" 2>/dev/null || true)
      fi
      local _hs_svc; _hs_svc="$(hs_service_name)"
      cat <<EOF
  location ^~ /_synapse/ { return 404; }
  location = /_matrix/client/v3/login {
    proxy_set_header Accept-Encoding "";
    sub_filter_types application/json;
    sub_filter '"well_known":' '"_well_known_ignored":';
    set \$upstream http://$COMPOSE_PROJECT-$_hs_svc-1:8008;
    proxy_pass \$upstream;
  }
  location ~ ^/_matrix/media/[^/]+/upload(/|\$) {
    client_max_body_size $(size_bytes "$MAX_UPLOAD_SIZE");
    error_page 413 = @upload_too_large;
    set \$upstream http://$COMPOSE_PROJECT-$([ "$EFF_MEDIA_WORKER" = true ] && echo "synapse-media-worker-1:8085" || echo "$_hs_svc-1:8008");
    proxy_pass \$upstream;
  }
  location @upload_too_large {
    default_type application/json;
    add_header Access-Control-Allow-Origin * always;
    return 413 '{"errcode":"M_TOO_LARGE","error":"The upload is larger than this server accepts"}';
  }
  location ^~ /_matrix/client/v1/media/ {
    set \$upstream http://$COMPOSE_PROJECT-$([ "$EFF_MEDIA_WORKER" = true ] && echo "synapse-media-worker-1:8085" || echo "$_hs_svc-1:8008");
    proxy_pass \$upstream;
  }
EOF
      if [ -n "$_ep_pass" ]; then
        cat <<EOF
  # event_persister ($EFF_EVENT_PERSISTERS): room write endpoints with room-ID affinity.
  location ~ ^/_matrix/client/(r0|v3)/rooms/([^/]+)/(send|state|redact|join|invite|leave|kick|ban|unban|forget)(/|\$) {
$_ep_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/createRoom\$ {
$_ep_pass
  }
  location ~ ^/_matrix/client/(r0|v3)/join/ {
$_ep_pass
  }
EOF
        if [ "$EFF_STREAM_WRITERS_MODE" != main ]; then
          cat <<EOF
  # event_persister ($EFF_EVENT_PERSISTERS): direct-write receipts & thread subscriptions.
  location ~ ^/_matrix/client/(r0|v3)/rooms/([^/]+)/(receipt|read_markers)(/|\$) {
$_ep_pass
  }
  location ~ ^/_matrix/client/(r0|v3|unstable/io\.element\.msc4306)/rooms/([^/]+)/thread/[^/]+/subscription\$ {
$_ep_pass
  }
EOF
        fi
      fi
      cat <<EOF
  location /_matrix/client/ {
    set \$upstream http://$COMPOSE_PROJECT-$_hs_svc-1:8008;
    proxy_pass \$upstream;
  }
  location /_matrix/media/ {
    set \$upstream http://$COMPOSE_PROJECT-$([ "$EFF_MEDIA_WORKER" = true ] && echo "synapse-media-worker-1:8085" || echo "$_hs_svc-1:8008");
    proxy_pass \$upstream;
  }
  location / { return 404; }
}
EOF
    fi
  } | nginx_write "$d/edge.conf" ${tls[@]+"${tls[@]}"}

  # Published ports or bundled Traefik v3: edge learns its trusted hop at start
  # (/proc/net/route), then starts nginx as the image does.
  if [ -n "$PROXY_NETWORK" ]; then plan_rm "$d/start.sh"; return 0; fi
  if [ "$PROXY_MODE" = bundled ]; then
    write_file "$d/start.sh" <<'EOF'
# Generated by eigenmatrix. Do not edit.
# edge's start (PROXY_MODE=bundled): trust only the isolated traefik_edge
# subnet (matched via edge's own edge-proxy alias, never default or musicbot).
EP_IP="$(getent ahostsv4 edge-proxy 2>/dev/null | awk '{print $1; exit}')"
awk -v myip="$EP_IP" '
  function h(s,  d) { d = "0123456789ABCDEF"; return (index(d, substr(s, 1, 1)) - 1) * 16 + index(d, substr(s, 2, 1)) - 1 }
  function ip_of(s) { s = toupper(s); return h(substr(s, 7, 2)) "." h(substr(s, 5, 2)) "." h(substr(s, 3, 2)) "." h(substr(s, 1, 2)) }
  function bits(m,  b, i, ch, v) {
    m = toupper(m); b = 0
    for (i = 1; i <= 8; i++) {
      ch = substr(m, i, 1); v = index("0123456789ABCDEF", ch) - 1
      while (v > 0) { b += (v % 2); v = int(v / 2) }
    }
    return b
  }
  function to_int(ip,  a) { split(ip, a, "."); return ((a[1]*256 + a[2])*256 + a[3])*256 + a[4] }
  function in_net(ip, net, pfx,  step, iv, nv) {
    step = 2 ^ (32 - pfx); iv = to_int(ip); nv = to_int(net)
    return int(iv / step) == int(nv / step)
  }
  NR > 1 && $2 != "00000000" && $3 == "00000000" {
    net = ip_of($2); pfx = bits($8)
    if (myip != "" && in_net(myip, net, pfx)) {
      print "set_real_ip_from " net "/" pfx ";"
      f = 1; exit
    }
  }
  END { if (!f) print "# no isolated traefik_edge subnet matched" }' /proc/net/route > /tmp/edge-gateway.conf
[ ! -x /docker-entrypoint.sh ] || exec /docker-entrypoint.sh nginx -g 'daemon off;'
exec nginx -g 'daemon off;'
EOF
  else
    write_file "$d/start.sh" <<'EOF'
# Generated by eigenmatrix. Do not edit.
# edge's start: X-Forwarded-For is believed from the stack network's gateway,
# which a reverse proxy on this machine arrives from at the published ports.
awk 'function h(s,  d) { d = "0123456789ABCDEF"; return (index(d, substr(s, 1, 1)) - 1) * 16 + index(d, substr(s, 2, 1)) - 1 }
     NR > 1 && $2 == "00000000" && $3 != "00000000" {
       g = toupper($3); print "set_real_ip_from " h(substr(g, 7, 2)) "." h(substr(g, 5, 2)) "." h(substr(g, 3, 2)) "." h(substr(g, 1, 2)) ";"; f = 1; exit
     }
     END { if (!f) print "# no default route: no gateway trusted" }' /proc/net/route > /tmp/edge-gateway.conf
# The image's own start script where it has one (the official images'), as
# the image starts nginx; nginx itself otherwise.
[ ! -x /docker-entrypoint.sh ] || exec /docker-entrypoint.sh nginx -g 'daemon off;'
exec nginx -g 'daemon off;'
EOF
  fi
}

proxy_tls_secrets() {
  echo "proxy_tls_cert $SECRETS_DIR/proxy_tls.crt"
  echo "proxy_tls_key $SECRETS_DIR/proxy_tls.key"
  echo "proxy_tls_ca $SECRETS_DIR/proxy_tls_ca.crt"
}

compose_edge() {
  local role check_path="/health" check ca=""
  ! hs_is_rust || check_path="/_matrix/client/versions"
  check="http://127.0.0.1:$SYNAPSE_PORT$check_path"
  if [ "$PROXY_TLS" = true ]; then check="https://127.0.0.1:$SYNAPSE_PORT$check_path"; ca='"--cacert", "/run/secrets/proxy_tls_ca", '; fi
  cat <<EOF

  edge:
    image: $NGINX_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      # Its config, its start script and, with PROXY_TLS, its certificate, key
      # and authority.
      eigenmatrix.config: "$LABEL_EDGE"
EOF
  [ -n "$PROXY_NETWORK" ] || echo '    entrypoint: ["/bin/sh", "/etc/nginx/edge-start.sh"]'
  [ "$PROXY_TLS" != true ] || service_secrets < <(proxy_tls_secrets)
  cat <<EOF
    volumes:
$(compose_bind "$DATA_DIR/edge/edge.conf" /etc/nginx/conf.d/default.conf ro)
EOF
  [ -n "$PROXY_NETWORK" ] || compose_bind "$DATA_DIR/edge/start.sh" /etc/nginx/edge-start.sh ro
  if [ "$PROXY_MODE" = bundled ]; then
    cat <<'EOF'
    networks:
      default: {}
      traefik_edge:
        aliases:
          - edge-proxy
EOF
    [ "$ENABLE_MUSIC_BOT" != true ] || echo "      musicbot: {}"
  elif [ -n "$PROXY_NETWORK" ]; then
    cat <<EOF
    networks:
      default: {}
      proxy:
        # The names the reverse proxy forwards to, each on its usual port.
        aliases:
EOF
    for role in $(edge_roles); do echo "          - $(edge_name "$role")"; done
    [ "$ENABLE_MUSIC_BOT" != true ] || echo "      musicbot: {}"
  else
    echo "    ports:"
    for role in $(edge_roles); do echo "      - \"$BIND_ADDRESS:$(edge_port "$role"):$(edge_port "$role")\""; done
    if [ "$ENABLE_MUSIC_BOT" = true ]; then
      cat <<'EOF'
    networks:
      default: {}
      musicbot: {}
EOF
    fi
  fi
  cat <<EOF
    healthcheck:
      # Through to the homeserver: healthy when requests reach it.
      test: ["CMD", "curl", "-fsS", "-o", "/dev/null", $ca"$check"]
      interval: 15s
      timeout: 5s
      retries: 10
      start_period: 30s
EOF
  compose_bounds edge
}

# --- Bundled reverse proxy: Traefik v3 (PROXY_MODE=bundled) ----------------
#
# Optional built-in Traefik v3 for hosts without an existing NPM/Caddy/nginx/
# Traefik instance. Runs non-root (RUN_UID:RUN_GID), read_only: true,
# cap_drop: ALL, zero /var/run/docker.sock mount (static file provider),
# supporting ACME HTTP-01, TLS-ALPN-01, and 100+ Lego DNS-01 providers.
render_traefik() {
  [ "$PROXY_MODE" = bundled ] || return 0
  local td="$DATA_DIR/proxy/traefik" ad="$DATA_DIR/proxy/traefik/acme" role host port
  ensure_dir "$DATA_DIR/proxy" "$td" "$ad"
  if [ -z "$PLAN_SHADOW" ]; then
    # Create acme.json safely via svc_io / write_file (never direct root I/O
    # inside a service-writable folder; lives under DATA_DIR so ACME renewals
    # survive reboot even under encrypted tmpfs secrets.age).
    svc_test "$ad/acme.json" || printf '{}' | write_file "$ad/acme.json"
  fi
  if [ "$PROXY_ACME_CHALLENGE" = dns ] && [ -z "$PLAN_SHADOW" ] && [ -z "$PROXY_ACME_DNS_ENV" ]; then
    die "PROXY_MODE=bundled with PROXY_ACME_CHALLENGE=dns requires PROXY_ACME_DNS_ENV in the secrets folder: eigenmatrix secrets set PROXY_ACME_DNS_ENV"
  fi
  {
    cat <<EOF
# Generated by eigenmatrix. Do not edit.
global:
  checkNewVersion: false
  sendAnonymousUsage: false

api:
  dashboard: false

ping:
  entryPoint: ping

entryPoints:
  ping:
    address: "127.0.0.1:8082"
  web:
    address: ":8080"
    http:
      redirections:
        entryPoint:
          to: websecure
          scheme: https
          permanent: true
EOF
    if [ -n "$PROXY_TRUSTED_PROXIES" ]; then
      echo "    forwardedHeaders:"
      echo "      trustedIPs:"
      local _tp
      for _tp in $PROXY_TRUSTED_PROXIES; do echo "        - \"$_tp\""; done
    fi
    cat <<'EOF'
  websecure:
    address: ":8443"
    transport:
      respondingTimeouts:
        readTimeout: "600s"
        writeTimeout: "600s"
        idleTimeout: "180s"
EOF
    if [ -n "$PROXY_TRUSTED_PROXIES" ]; then
      echo "    forwardedHeaders:"
      echo "      trustedIPs:"
      local _tp
      for _tp in $PROXY_TRUSTED_PROXIES; do echo "        - \"$_tp\""; done
    fi
    cat <<EOF

serversTransport:
  forwardingTimeouts:
    responseHeaderTimeout: "600s"

providers:
  file:
    filename: /etc/traefik/dynamic.yml
    watch: false

certificatesResolvers:
  letsencrypt:
    acme:
      email: $(yaml_str "$PROXY_ACME_EMAIL")
      storage: /run/traefik-acme/acme.json
EOF
    case "$PROXY_ACME_CHALLENGE" in
      http)
        cat <<'EOF'
      httpChallenge:
        entryPoint: web
EOF
        ;;
      tls)
        cat <<'EOF'
      tlsChallenge: {}
EOF
        ;;
      dns)
        cat <<EOF
      dnsChallenge:
        provider: $(yaml_str "$PROXY_ACME_DNS_PROVIDER")
EOF
        ;;
    esac
  } | write_file "$td/traefik.yml"

  {
    cat <<'EOF'
# Generated by eigenmatrix. Do not edit.
tls:
  options:
    default:
      minVersion: VersionTLS12
      sniStrict: true
      cipherSuites:
        - TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256
        - TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256
        - TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384
        - TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384
        - TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256
        - TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256

http:
  middlewares:
    eigenmatrix-hsts:
      headers:
        stsSeconds: 31536000
        forceSTSHeader: true
  routers:
EOF
    for role in $(edge_roles); do
      host="$(edge_host "$role")"
      [ -n "$host" ] || continue
      if [ "$role" = wellknown ]; then
        cat <<EOF
    eigenmatrix-wellknown:
      rule: "Host(\`$host\`) && PathPrefix(\`/.well-known/matrix/\`)"
      entryPoints:
        - websecure
      middlewares:
        - eigenmatrix-hsts
      service: eigenmatrix-wellknown
      tls:
        certResolver: letsencrypt
EOF
      else
        cat <<EOF
    eigenmatrix-$role:
      rule: "Host(\`$host\`)"
      entryPoints:
        - websecure
      middlewares:
        - eigenmatrix-hsts
      service: eigenmatrix-$role
      tls:
        certResolver: letsencrypt
EOF
      fi
    done
    cat <<'EOF'
  services:
EOF
    for role in $(edge_roles); do
      host="$(edge_host "$role")"
      [ -n "$host" ] || continue
      port="$(edge_port "$role")"
      cat <<EOF
    eigenmatrix-$role:
      loadBalancer:
        passHostHeader: true
        servers:
          - url: "http://edge-proxy:$port"
EOF
    done
  } | write_file "$td/dynamic.yml"
}

compose_traefik() {
  [ "$PROXY_MODE" = bundled ] || return 0
  cat <<EOF

  traefik:
    image: $TRAEFIK_IMAGE
    restart: unless-stopped
    user: "$RUN_UID:$RUN_GID"
    labels:
      eigenmatrix.config: "$LABEL_TRAEFIK"
    depends_on:
      edge:
        condition: service_healthy
    networks:
      traefik_public: {}
      traefik_edge: {}
EOF
  if [ "$PROXY_ACME_CHALLENGE" = dns ]; then
    service_secrets < <(echo "proxy_acme_dns_env $(secret_file PROXY_ACME_DNS_ENV)")
    cat <<'EOF'
    entrypoint: ["/bin/sh", "-c"]
    command:
      - 'if [ -r /run/secrets/proxy_acme_dns_env ]; then while IFS= read -r l || [ -n "$$l" ]; do case "$$l" in ""|\#*) continue ;; *=*) ;; *) continue ;; esac; k="$${l%%=*}"; v="$${l#*=}"; export "$$k=$$v"; done < /run/secrets/proxy_acme_dns_env; fi; exec traefik --configFile=/etc/traefik/traefik.yml'
EOF
  else
    cat <<'EOF'
    command:
      - "--configFile=/etc/traefik/traefik.yml"
EOF
  fi
  cat <<EOF
    ports:
      - "$PROXY_HTTP_PORT:8080"
      - "$PROXY_HTTPS_PORT:8443"
    volumes:
$(compose_bind "$DATA_DIR/proxy/traefik/traefik.yml" /etc/traefik/traefik.yml ro)
$(compose_bind "$DATA_DIR/proxy/traefik/dynamic.yml" /etc/traefik/dynamic.yml ro)
$(compose_bind "$DATA_DIR/proxy/traefik/acme" /run/traefik-acme)
    healthcheck:
      test: ["CMD", "traefik", "healthcheck", "--ping"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 15s
EOF
  compose_bounds traefik
}

# --- External reverse proxy recipe generator (eigenmatrix proxy recipe) ----
proxy_recipe_emit() { # <npm|caddy|nginx|traefik>
  local tool="$1" role host port scheme="http" target_host
  [ "$PROXY_TLS" != true ] || scheme="https"
  case "$tool" in
    npm)
      cat <<EOF
# Eigenmatrix -> Nginx Proxy Manager (NPM) Checklist
# Generated from your live config.env / integrations.env
# Server: $MATRIX_SERVER_NAME | Upload limit: $MAX_UPLOAD_SIZE | Internal hop: $scheme
EOF
      if [ -n "$PROXY_NETWORK" ]; then
        echo "# Layout: Shared Docker network ($PROXY_NETWORK) — connect NPM to '$PROXY_NETWORK'"
      else
        echo "# Layout: Host ports on $BIND_ADDRESS (replace <HOST_IP> if NPM is on another machine)"
      fi
      echo
      for role in $(edge_roles); do
        host="$(edge_host "$role")"
        port="$(edge_port "$role")"
        [ -n "$host" ] || continue
        if [ -n "$PROXY_NETWORK" ]; then target_host="$(edge_name "$role")"; else target_host="$BIND_ADDRESS"; [ "$target_host" != 0.0.0.0 ] || target_host="<HOST_IP>"; fi
        echo "------------------------------------------------------------"
        if [ "$role" = wellknown ]; then
          cat <<EOF
Role:             wellknown (Delegated /.well-known/matrix/*)
Domain Names:     $host
Details tab:      If you already host a website on $host, add a Custom Location
                  on that Proxy Host instead of creating a second host:
  Location:       /.well-known/matrix/
  Scheme:         $scheme
  Forward Host:   $target_host
  Forward Port:   $port
SSL tab:          Force SSL = ON, HTTP/2 Support = ON
Advanced tab:
  set_real_ip_from unix:;
EOF
        else
          cat <<EOF
Role:             $role
Domain Names:     $host
Scheme:           $scheme
Forward Hostname: $target_host
Forward Port:     $port
Websockets:       ON
Block Exploits:   OFF (Matrix sync/calls can trigger false positives)
SSL tab:          Force SSL = ON, HTTP/2 Support = ON
Advanced tab:
  set_real_ip_from unix:;
  client_max_body_size $MAX_UPLOAD_SIZE;
  proxy_read_timeout 600s;
  proxy_send_timeout 600s;
  proxy_request_buffering off;
  proxy_buffering off;
EOF
        fi
        if [ "$PROXY_TLS" = true ]; then
          echo "  # Internal PROXY_TLS=true: mount CA from 'eigenmatrix proxy-tls ca' and verify upstream TLS"
        fi
      done
      ;;
    caddy)
      cat <<EOF
# Eigenmatrix -> Caddyfile
# Generated from your live config.env / integrations.env
# Server: $MATRIX_SERVER_NAME | Upload limit: $MAX_UPLOAD_SIZE | Internal hop: $scheme
EOF
      for role in $(edge_roles); do
        host="$(edge_host "$role")"
        port="$(edge_port "$role")"
        [ -n "$host" ] || continue
        if [ -n "$PROXY_NETWORK" ]; then target_host="$(edge_name "$role")"; else target_host="$BIND_ADDRESS"; [ "$target_host" != 0.0.0.0 ] || target_host="127.0.0.1"; fi
        echo
        if [ "$role" = wellknown ]; then
          echo "$host {"
          echo "    handle /.well-known/matrix/* {"
          if [ "$PROXY_TLS" = true ]; then
            cat <<EOF
        reverse_proxy https://$target_host:$port {
            transport http {
                tls_trusted_ca_certs /etc/caddy/eigenmatrix-ca.crt
            }
        }
EOF
          else
            echo "        reverse_proxy http://$target_host:$port"
          fi
          echo "    }"
          echo "}"
        else
          echo "$host {"
          if [ "$PROXY_TLS" = true ]; then
            cat <<EOF
    reverse_proxy https://$target_host:$port {
        flush_interval -1
        transport http {
            tls_trusted_ca_certs /etc/caddy/eigenmatrix-ca.crt
        }
    }
EOF
          else
            cat <<EOF
    reverse_proxy http://$target_host:$port {
        flush_interval -1
    }
EOF
          fi
          echo "}"
        fi
      done
      ;;
    nginx)
      cat <<EOF
# Eigenmatrix -> nginx virtual hosts
# Generated from your live config.env / integrations.env
# Server: $MATRIX_SERVER_NAME | Upload limit: $MAX_UPLOAD_SIZE | Internal hop: $scheme
EOF
      for role in $(edge_roles); do
        host="$(edge_host "$role")"
        port="$(edge_port "$role")"
        [ -n "$host" ] || continue
        if [ -n "$PROXY_NETWORK" ]; then target_host="$(edge_name "$role")"; else target_host="$BIND_ADDRESS"; [ "$target_host" != 0.0.0.0 ] || target_host="127.0.0.1"; fi
        cat <<EOF

# Role: $role
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    http2 on;
    server_name $host;

    # Point to your TLS certificate & key (e.g. certbot / acme.sh):
    ssl_certificate     /etc/letsencrypt/live/$host/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$host/privkey.pem;

    client_max_body_size $MAX_UPLOAD_SIZE;
EOF
        if [ "$role" = wellknown ]; then
          echo "    location ^~ /.well-known/matrix/ {"
        else
          echo "    location / {"
        fi
        cat <<EOF
        proxy_pass $scheme://$target_host:$port;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$remote_addr;
        proxy_set_header X-Forwarded-Proto https;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_read_timeout 600s;
        proxy_send_timeout 600s;
EOF
        if [ "$role" = calls ] || [ "$role" = ntfy ]; then
          cat <<'EOF'
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
EOF
        fi
        if [ "$PROXY_TLS" = true ]; then
          cat <<'EOF'
        proxy_ssl_trusted_certificate /etc/nginx/eigenmatrix-ca.crt;
        proxy_ssl_verify on;
EOF
        fi
        echo "    }"
        echo "}"
      done
      ;;
    traefik)
      cat <<EOF
# Eigenmatrix -> External Traefik v3 dynamic.yml (file provider)
# Generated from your live config.env / integrations.env
# Server: $MATRIX_SERVER_NAME | Internal hop: $scheme
http:
  routers:
EOF
      for role in $(edge_roles); do
        host="$(edge_host "$role")"
        [ -n "$host" ] || continue
        if [ "$role" = wellknown ]; then
          cat <<EOF
    eigenmatrix-wellknown:
      rule: "Host(\`$host\`) && PathPrefix(\`/.well-known/matrix/\`)"
      entryPoints:
        - websecure
      service: eigenmatrix-wellknown
      tls:
        certResolver: letsencrypt
EOF
        else
          cat <<EOF
    eigenmatrix-$role:
      rule: "Host(\`$host\`)"
      entryPoints:
        - websecure
      service: eigenmatrix-$role
      tls:
        certResolver: letsencrypt
EOF
        fi
      done
      echo "  services:"
      for role in $(edge_roles); do
        host="$(edge_host "$role")"
        port="$(edge_port "$role")"
        [ -n "$host" ] || continue
        if [ -n "$PROXY_NETWORK" ]; then target_host="$(edge_name "$role")"; else target_host="$BIND_ADDRESS"; [ "$target_host" != 0.0.0.0 ] || target_host="127.0.0.1"; fi
        cat <<EOF
    eigenmatrix-$role:
      loadBalancer:
        passHostHeader: true
        servers:
          - url: "$scheme://$target_host:$port"
EOF
      done
      ;;
    *)
      die "unknown proxy recipe '$tool' (expected: npm, caddy, nginx, or traefik)"
      ;;
  esac
}

cmd_proxy() {
  local sub="${1:-}"
  case "$sub" in
    ""|-h|--help|help)
      echo "usage: eigenmatrix proxy recipe <npm|caddy|nginx|traefik> [--output FILE]"
      return 0 ;;
    recipe)
      shift
      local tool="${1:-}" out=""
      case "$tool" in
        npm|caddy|nginx|traefik) shift ;;
        *) die "usage: eigenmatrix proxy recipe <npm|caddy|nginx|traefik> [--output FILE]" ;;
      esac
      while [ $# -gt 0 ]; do
        case "$1" in
          --output|-o) [ $# -ge 2 ] || die "--output requires a file path"; out="$2"; shift 2 ;;
          *) die "usage: eigenmatrix proxy recipe <npm|caddy|nginx|traefik> [--output FILE]" ;;
        esac
      done
      if [ -n "$out" ]; then
        proxy_recipe_emit "$tool" > "$out" || die "could not write proxy recipe to $out"
        info "wrote $tool reverse proxy recipe to $out"
      else
        proxy_recipe_emit "$tool"
      fi ;;
    *)
      die "usage: eigenmatrix proxy recipe <npm|caddy|nginx|traefik> [--output FILE]" ;;
  esac
}

# --- The stack's own network (NETWORK_SUBNET) ------------------------------
#
# Every service is on one network Docker Compose makes, <COMPOSE_PROJECT>_default
# (the relay with COTURN_NETWORK=host is not on it). Docker chooses its range,
# unless NETWORK_SUBNET names one: then the compose file gives the network
# that range, and a label naming it (STACK_NET_LABEL), which tells 'up' that
# the setting changed. Docker cannot change the range of a network: it is
# made anew (stack_net_renew), with every container on it.
STACK_NET_LABEL=eigenmatrix.subnet
stack_net() { echo "${COMPOSE_PROJECT}_default"; }

# How many of the stack's containers are on its network, with the services
# switched on.
stack_net_members() {
  local n=2 _c   # homeserver, edge
  if [ "$DATABASE" = bundled ] && postgres_needed; then n=$((n + 1)); fi
  [ "$ENABLE_ELEMENT" != true ] || n=$((n + 1))
  for _c in $EXTRA_CLIENTS; do ! client_enabled "$_c" || n=$((n + 1)); done
  [ "$ENABLE_WELLKNOWN" != true ] || n=$((n + 1))
  if [ "$ENABLE_COTURN" = true ] && [ "$COTURN_NETWORK" = bridge ]; then n=$((n + 1)); fi
  [ "$ENABLE_CALLS" != true ] || n=$((n + 3))   # livekit, lk-jwt, rtc-proxy
  [ "$ENABLE_WEBHOOKS" != true ] || n=$((n + 1))
  [ "$AUTH" != mas ] || n=$((n + 1))
  [ "$ENABLE_DRAUPNIR" != true ] || n=$((n + 1))
  [ "$ENABLE_SYGNAL" != true ] || n=$((n + 1))
  [ "$ENABLE_NTFY" != true ] || n=$((n + 1))
  [ "$ENABLE_MAUBOT" != true ] || n=$((n + 1))
  [ "$ENABLE_AI_BOT" != true ] || n=$((n + 1))
  [ "$ENABLE_FETCHERY_BOT" != true ] || n=$((n + 1))
  # (music-bot stays on its own isolated musicbot network, never on default.)
  ! redis_managed || n=$((n + 1))
  ! synapse_workers_enabled || n=$((n + $(synapse_worker_count)))
  echo $(( n + $(wc -w <<<"$BRIDGES") ))
}

# This machine's IPv4 routes, as "<range> <interface>" lines, from the
# kernel's main table (/proc/net/route, which any user may read): without the
# default route and the routes to Docker's own bridges (docker0, br-<id>),
# whose networks Docker lists itself.
host_routes() {
  local ifc dst gw flags ref use metric mask rest n bits
  [ -r /proc/net/route ] || return 0
  while read -r ifc dst gw flags ref use metric mask rest; do
    # (The header line is not a route.)
    [[ $dst =~ ^[0-9A-Fa-f]{8}$ && $mask =~ ^[0-9A-Fa-f]{8}$ ]] || continue
    [ "$mask" != 00000000 ] || continue
    [[ ! $ifc =~ ^(docker0|br-[0-9a-f]{12})$ ]] || continue
    n=$((16#$mask)); bits=0
    while [ "$n" -gt 0 ]; do bits=$((bits + (n & 1))); n=$((n >> 1)); done
    echo "$((16#${dst:6:2})).$((16#${dst:4:2})).$((16#${dst:2:2})).$((16#${dst:0:2}))/$bits $ifc"
  done < /proc/net/route
}

# NETWORK_SUBNET, before anything is written: large enough for the services
# switched on, and in use by nothing else on this machine. Docker gives no
# container the range's first and last address and its gateway (the second);
# eigenmatrix's own short-lived containers (email test, doctor's look at the
# database passwords, the move to the sign-in service) need one more. A
# range that overlaps another Docker network (Docker refuses it), or a route
# of this machine (a local network, a VPN: the containers could no longer
# reach it), stops here, naming it.
check_network_subnet() {
  [ -n "$NETWORK_SUBNET" ] || return 0
  local size members need want name subs r dev own
  size=$((1 << (32 - ${NETWORK_SUBNET#*/})))
  members="$(stack_net_members)"; need=$((members + 4))
  if [ "$need" -gt "$size" ]; then
    want=32; while [ $((1 << (32 - want))) -lt "$need" ]; do want=$((want - 1)); done
    die "NETWORK_SUBNET=$NETWORK_SUBNET is too small for the services switched on: it has $size addresses, and the stack needs $need (its $members containers, one for eigenmatrix's own short-lived containers, the network's gateway, and the range's first and last address, which Docker gives to no container). Choose a range of /$want or larger (docs/networking.md); nothing was changed"
  fi
  own="$(stack_net)"
  while read -r name subs; do
    [ -n "$name" ] && [ "$name" != "$own" ] || continue
    for r in $subs; do
      [[ $r =~ ^[0-9.]+/[0-9]+$ ]] && cidr_overlap "$r" "$NETWORK_SUBNET" || continue
      if [ "$name" = "$PROXY_NETWORK" ]; then
        die "NETWORK_SUBNET=$NETWORK_SUBNET overlaps the range of PROXY_NETWORK=$name ($r): edge is on both networks, and Docker gives two networks no address in common. Choose a range no Docker network and no route of this machine uses (docs/networking.md); nothing was changed"
      fi
      die "NETWORK_SUBNET=$NETWORK_SUBNET overlaps the Docker network $name ($r), and Docker gives two networks no address in common. Choose a range no Docker network and no route of this machine uses (docs/networking.md); nothing was changed"
    done
  done < <(docker network ls -q 2>/dev/null | xargs -r docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' 2>/dev/null || true)
  while read -r r dev; do
    cidr_overlap "$r" "$NETWORK_SUBNET" || continue
    die "NETWORK_SUBNET=$NETWORK_SUBNET overlaps $r, which this machine routes to $dev (a local network or a VPN): the stack's containers could no longer reach it. Choose a range no Docker network and no route of this machine uses (docs/networking.md); nothing was changed"
  done < <(host_routes)
}

# The range the compose file gives the stack's network (its label), empty
# when Docker chooses it; and whether the network exists with another one,
# that is, made for an earlier compose file. 'docker compose up' would then
# make it anew itself, but leaves the stack stopped when anything else is on
# the network, and hangs when it starts only some of the services.
stack_net_wanted() {
  [ -f "$COMPOSE_FILE" ] || return 0
  local esc="${STACK_NET_LABEL//./\\.}"
  sed -n "/^      $esc: \"\(.*\)\"\$/{ s//\1/p; q; }" "$COMPOSE_FILE" 2>/dev/null || true
}
stack_net_stale() {
  local have
  have="$(docker network inspect -f "{{index .Labels \"$STACK_NET_LABEL\"}}" "$(stack_net)" 2>/dev/null)" || return 1
  [ "$have" != "$(stack_net_wanted)" ]
}

# Before anything starts with the compose file just written: a network made
# for another range is taken down with every container of the stack
# ('compose down': the data stays where it is), so that the 'compose up'
# that follows makes both anew on the range wanted. A container of
# something else on it would keep Docker from removing the network: named,
# and nothing is changed. With "check", only that.
stack_net_renew() { # [check]
  stack_net_stale || return 0
  local net id name proj others="" from to
  net="$(stack_net)"
  while read -r id name; do
    [ -n "$id" ] || continue
    proj="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$id" 2>/dev/null || true)"
    [ "$proj" = "$COMPOSE_PROJECT" ] || others="$others $name"
  done < <(docker network inspect -f '{{range $id, $c := .Containers}}{{$id}} {{$c.Name}}{{"\n"}}{{end}}' "$net" 2>/dev/null || true)
  from="$({ docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' "$net" 2>/dev/null || true; } | words)"
  to="$(stack_net_wanted)"; to="${to:-a range Docker chooses}"
  if [ -n "$others" ]; then
    die "the stack's network $net is on ${from:-another range} and is to be made anew on $to (NETWORK_SUBNET), but containers that are not this stack's are on it:$others. Docker removes a network only when nothing is on it: take them off it (docker network disconnect $net <container>) and run this again; nothing was started or stopped"
  fi
  [ "${1:-}" != check ] || return 0
  info "the stack's network $net moves from ${from:-its range} to $to (NETWORK_SUBNET): Docker cannot change a network's range, so every container of the stack is removed with the network and made anew on the new one (the data stays where it is)"
  compose down --remove-orphans || die "could not take the stack down to make its network anew (see the message above)"
}

# doctor: the stack's network and its range, which must be NETWORK_SUBNET when
# that is set (else 'up' makes it anew), and a hint for each route of this
# machine it overlaps (a local network or a VPN added after Docker chose the
# range, or one Docker did not know of): the containers cannot reach what is
# behind it. Adds to cmd_doctor's ok and bad counters.
doctor_stack_network() {
  local net info subs label r rr dev hit=0 seen=" "
  CK_SECTION=network
  net="$(stack_net)"
  echo
  echo "The stack's network ($net; docs/networking.md):"
  info="$(docker network inspect -f "{{range .IPAM.Config}}{{.Subnet}} {{end}}|{{index .Labels \"$STACK_NET_LABEL\"}}" "$net" 2>/dev/null)" \
    || { ck skip stack-network "it does not exist: the stack is down ('eigenmatrix up' makes it)"; return 0; }
  label="${info#*|}"; subs=""
  for r in ${info%|*}; do [[ ! $r =~ ^[0-9.]+/[0-9]+$ ]] || subs="$subs $r"; done
  subs="${subs# }"
  if [ "$label" != "$NETWORK_SUBNET" ]; then
    ck FAIL stack-network "it is on ${subs:-no IPv4 range}, made for ${label:-a range Docker chose}; NETWORK_SUBNET wants ${NETWORK_SUBNET:-a range Docker chooses}:" \
      "'eigenmatrix up' makes it anew, with every container of the stack on it"
  elif [ -n "$NETWORK_SUBNET" ]; then
    ck ok stack-network "it is on $subs (NETWORK_SUBNET)"
  else
    ck ok stack-network "it is on ${subs:-no IPv4 range} (chosen by Docker; NETWORK_SUBNET can choose it)"
  fi
  for r in $subs; do
    while read -r rr dev; do
      cidr_overlap "$rr" "$r" || continue
      case "$seen" in *" $rr "*) continue ;; esac
      seen="$seen$rr "
      hit=1
      CK_SUBJECT="$rr" ck hint stack-network-route "$r overlaps $rr, which this machine routes to $dev (a local network or a VPN):" \
        "the stack's containers cannot reach what is there. Set NETWORK_SUBNET to a range nothing on this" \
        "machine uses, then 'eigenmatrix up' (docs/networking.md)"
    done < <(host_routes)
  done
  [ "$hit" = 1 ] || ck ok stack-network-route "no route of this machine overlaps it"
}

# NETWORK_SUBNET in the compose file: the stack's network on that range,
# with its label.
compose_stack_network() {
  [ -n "$NETWORK_SUBNET" ] || return 0
  cat <<EOF

# The stack's own network, on the range NETWORK_SUBNET; its label names the
# range, so that 'eigenmatrix up' sees when the setting changed.
networks:
  default:
    labels:
      $STACK_NET_LABEL: "$NETWORK_SUBNET"
    ipam:
      config:
        - subnet: $NETWORK_SUBNET
EOF
}

compose_proxy_network() {
  [ -n "$PROXY_NETWORK" ] || return 0
  if [ -n "$PROXY_CONTAINER" ]; then
    cat <<EOF

# The reverse proxy's network (PROXY_NETWORK), which edge joins: made by
# eigenmatrix before the stack starts if it does not exist, with the proxy's
# container (PROXY_CONTAINER) connected to it; never removed by eigenmatrix.
EOF
  else
    cat <<EOF

# The reverse proxy's network (PROXY_NETWORK), which edge joins: made and
# kept by its owner, never created or removed by eigenmatrix.
EOF
  fi
  # (After the stack's own, compose_stack_network, in the same list.)
  [ -n "$NETWORK_SUBNET" ] || echo "networks:"
  cat <<EOF
  proxy:
    name: $PROXY_NETWORK
    external: true
EOF
}

compose_redis_network() {
  synapse_workers_enabled && redis_external && [ -n "$REDIS_NETWORK" ] || return 0
  cat <<EOF

# External Redis network (REDIS_NETWORK), which synapse and its workers join:
# managed by its owner, never created or removed by eigenmatrix.
EOF
  [ -n "$NETWORK_SUBNET" ] || [ -n "$PROXY_NETWORK" ] || echo "networks:"
  cat <<EOF
  redis:
    name: $REDIS_NETWORK
    external: true
EOF
}

compose_bot_networks() {
  local need_hdr=1
  if [ -n "$NETWORK_SUBNET" ] || [ -n "$PROXY_NETWORK" ] || { synapse_workers_enabled && redis_external && [ -n "$REDIS_NETWORK" ]; }; then
    need_hdr=0
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ] && [ -n "$FETCHERY_NETWORK" ]; then
    cat <<EOF

# External Fetchery network (FETCHERY_NETWORK), which fetchery-bot joins:
# managed by its owner, never created or removed by eigenmatrix.
EOF
    [ "$need_hdr" = 0 ] || { echo "networks:"; need_hdr=0; }
    cat <<EOF
  fetchery:
    name: $FETCHERY_NETWORK
    external: true
EOF
  fi
  if [ "$ENABLE_MUSIC_BOT" = true ]; then
    cat <<EOF

# Isolated network for music-bot (shared only with edge:18008, never default).
EOF
    [ "$need_hdr" = 0 ] || { echo "networks:"; need_hdr=0; }
    cat <<EOF
  musicbot:
    driver: bridge
EOF
    if [ -n "$MUSIC_BOT_ADMIN_USERS" ]; then
      local -a _mb_admins=()
      local _mb_a _mb_acount=0
      IFS=',' read -ra _mb_admins <<< "$MUSIC_BOT_ADMIN_USERS"
      for _mb_a in "${_mb_admins[@]}"; do
        _mb_a="${_mb_a#"${_mb_a%%[![:space:]]*}"}"
        _mb_a="${_mb_a%"${_mb_a##*[![:space:]]*}"}"
        [ -n "$_mb_a" ] || continue
        _mb_acount=$((_mb_acount + 1))
        [[ $_mb_a != *[[:space:][:cntrl:]]* ]] && [[ $_mb_a =~ ^@[A-Za-z0-9._=/+-]+:[^[:space:][:cntrl:]]+$ ]] \
          || die "MUSIC_BOT_ADMIN_USERS entry '$_mb_a' must be a Matrix user ID (@user:server)"
      done
      [ "$_mb_acount" -gt 0 ] || die "MUSIC_BOT_ADMIN_USERS is set but contains no Matrix user IDs"
    fi
    if [ -n "$MUSIC_BOT_MEDIA_NETWORK" ]; then
      cat <<EOF

# External media network (MUSIC_BOT_MEDIA_NETWORK), attached only to music-bot:
# managed by its owner, never created or removed by eigenmatrix.
EOF
      cat <<EOF
  musicbot_media:
    name: $MUSIC_BOT_MEDIA_NETWORK
    external: true
EOF
    fi
  fi
  if [ "$PROXY_MODE" = bundled ]; then
    cat <<'EOF'

# Isolated Traefik <-> edge network (shared exclusively between traefik and edge)
# plus Traefik's public egress network (for ACME / Let's Encrypt & published ports).
EOF
    [ "$need_hdr" = 0 ] || { echo "networks:"; need_hdr=0; }
    cat <<'EOF'
  traefik_edge:
    driver: bridge
    internal: true
  traefik_public:
    driver: bridge
EOF
  fi
}

# Before anything is written: the network exists and can carry names.
check_proxy_network() {
  [ -n "$PROXY_NETWORK" ] || return 0
  local found driver
  found="$(docker network inspect -f '{{.Name}} {{.Driver}}' "$PROXY_NETWORK" 2>/dev/null || true)"
  if [ "${found%% *}" != "$PROXY_NETWORK" ]; then
    # With PROXY_CONTAINER, the start of the stack makes it (proxy_attach).
    [ -z "$PROXY_CONTAINER" ] || return 0
    die "PROXY_NETWORK=$PROXY_NETWORK: Docker has no network of that name. Without PROXY_CONTAINER, eigenmatrix joins the reverse proxy's network but never creates it. Make it and put the proxy's container on it:
  docker network create $PROXY_NETWORK
  docker network connect $PROXY_NETWORK <the proxy's container>
or set PROXY_CONTAINER=<the proxy's container> and 'eigenmatrix up' does both, or set PROXY_NETWORK to a network the proxy's container is on already (docker inspect -f '{{json .NetworkSettings.Networks}}' <the proxy's container> lists them). See docs/reverse-proxy.md#between-the-proxy-and-the-stack"
  fi
  driver="${found#* }"
  case "$driver" in
    bridge|overlay) ;;
    *) die "PROXY_NETWORK=$PROXY_NETWORK is a $driver network: a container on it gets an address of its own on your local network, where every device could reach the stack's web ports. Use a network made with 'docker network create <name>' (a bridge network) and put the reverse proxy's container on it (see docs/reverse-proxy.md#between-the-proxy-and-the-stack)" ;;
  esac
}

# --- PROXY_CONTAINER: the reverse proxy's container on PROXY_NETWORK
#
# With PROXY_CONTAINER set, every start of the stack ('up', and so restore
# and the rest that end in it; update and rollback, apply_versions) runs
# proxy_attach before 'compose up', and so does 'eigenmatrix proxy-attach',
# which is cheap enough to schedule:
#   - PROXY_NETWORK is made if Docker has no network of that name: a plain
#     bridge network, labelled PROXY_MADE_LABEL=<COMPOSE_PROJECT>. The
#     refusals of check_proxy_network hold for a network that exists.
#   - The named container is connected to it ('docker network connect')
#     when it is not on it. That is the only thing done to a container
#     eigenmatrix did not make: it is never started, stopped, restarted or
#     made again. A container is on several networks at once; joining this
#     one takes none of its others away. Docker connects a stopped
#     container too (it is on the network when it starts).
#   - A container that is not there, or cannot join a network (it uses the
#     host's network, none, or another container's), is a warning: the
#     server itself is fine, and 'up' goes on.
# Nothing is done or printed when the container is on the network already.
#
# eigenmatrix never removes the network, not even one it made ('down' leaves
# it, like any external network of a compose file): the proxy's container
# and other stacks use it, and a stopped container whose network was
# removed does not start again until it is connected anew (Docker keeps the
# removed network's ID in its settings; see proxy_container_state). status
# says when eigenmatrix made it; 'docker network rm' removes it.
PROXY_MADE_LABEL=eigenmatrix.made-for

# The ID of PROXY_NETWORK, empty when Docker has no network of that name
# (inspect also matches the start of an ID: the name is compared).
proxy_network_id() {
  local found
  found="$(docker network inspect -f '{{.Name}} {{.Id}}' "$PROXY_NETWORK" 2>/dev/null || true)"
  [ "${found%% *}" != "$PROXY_NETWORK" ] || echo "${found#* }"
}

# Where the proxy's container stands, in PROXY_STATE:
#   attached      on PROXY_NETWORK (when stopped: on it when it starts)
#   missing       not on it
#   stale         on an earlier network of that name, since removed: Docker
#                 would not start it; connecting it again mends that
#   absent        Docker has no container of that name
#   unattachable  it cannot join a network; PROXY_WHY says why
#   refused       a container of a eigenmatrix stack (this one's, or another
#                 one's: eigenmatrix_project): connecting it would open that
#                 service to the network past edge; PROXY_WHY says which
# PROXY_STATUS is Docker's word for it (running, restarting, paused,
# exited, created, dead), with one exception: a container Docker has
# restarted (RestartCount above 0) that has been up for less than
# PROXY_SETTLE seconds is "restarting" too (a start time ahead of the clock,
# which stepped back since, counts as up long enough). One that keeps crashing is
# "running" for a moment on every restart, and a single look must not take
# that for a proxy that serves; one restarted long ago and up since is
# running. PROXY_RUNNING is true only for running (Docker also calls a
# restarting or paused container running, and neither serves).
# PROXY_ERROR, for a container that is not running, what Docker said when it
# last failed to start it (empty if none: Docker clears it at the next start
# that works). PROXY_RESTARTS and PROXY_EXIT: its restart count and last
# exit code.
PROXY_STATE=""; PROXY_RUNNING=""; PROXY_WHY=""; PROXY_ERROR=""; PROXY_STATUS=""; PROXY_RESTARTS=""; PROXY_EXIT=""
PROXY_SETTLE=10
proxy_container_state() {
  local line name mode project on nid net_id started up
  PROXY_STATE=absent; PROXY_RUNNING=false; PROXY_WHY=""; PROXY_ERROR=""; PROXY_STATUS=""; PROXY_RESTARTS=""; PROXY_EXIT=""
  line="$(docker inspect --type container -f "{{.Name}}|{{.HostConfig.NetworkMode}}|{{.State.Status}}|{{.RestartCount}}|{{.State.ExitCode}}|{{index .Config.Labels \"com.docker.compose.project\"}}|{{with index .NetworkSettings.Networks \"$PROXY_NETWORK\"}}on {{.NetworkID}}{{end}}|{{.State.StartedAt}}|{{.State.Error}}" "$PROXY_CONTAINER" 2>/dev/null || true)"
  IFS='|' read -r name mode PROXY_STATUS PROXY_RESTARTS PROXY_EXIT project on started PROXY_ERROR <<<"$line"
  # (inspect also finds a container by the start of its ID, or by a name of
  # another kind of object: only the very name counts)
  [ "$name" = "/$PROXY_CONTAINER" ] || { PROXY_STATUS=""; PROXY_ERROR=""; return 0; }
  if [ "$PROXY_STATUS" = running ] && [ "$PROXY_RESTARTS" -gt 0 ] 2>/dev/null; then
    up="$(date -d "$started" +%s 2>/dev/null)" && up=$(( $(date +%s) - up )) && [ "$up" -ge 0 ] && [ "$up" -lt "$PROXY_SETTLE" ] && PROXY_STATUS=restarting
  fi
  [ "$PROXY_STATUS" != running ] || { PROXY_RUNNING=true; PROXY_ERROR=""; }
  if [ "$project" = "$COMPOSE_PROJECT" ]; then
    PROXY_STATE=refused; PROXY_WHY="it is a container of this server (compose project $COMPOSE_PROJECT): on that network it would be reached past edge. Name the reverse proxy's container"; return 0
  fi
  if [ -n "$project" ] && [ "$project" != "<no value>" ] && eigenmatrix_project "$project"; then
    PROXY_STATE=refused; PROXY_WHY="it is a container of another eigenmatrix server (compose project $project): on that network it would be reached past that server's edge. Name the reverse proxy's container"; return 0
  fi
  case "$mode" in
    host) PROXY_STATE=unattachable
      PROXY_WHY="it uses the host's network (--network host), where a container has no networks of its own. Such a proxy reaches the stack on 127.0.0.1: remove PROXY_NETWORK and PROXY_CONTAINER (the default layout)"; return 0 ;;
    none) PROXY_STATE=unattachable; PROXY_WHY="its networking is switched off (--network none)"; return 0 ;;
    container:*) PROXY_STATE=unattachable
      PROXY_WHY="it uses another container's network (--network container:...); connect that container instead"; return 0 ;;
  esac
  if [ -z "$on" ]; then PROXY_STATE=missing; return 0; fi
  nid="${on#on}"; nid="${nid# }"
  net_id="$(proxy_network_id)"
  # A stopped container connected while stopped has no network ID yet.
  if [ -z "$nid" ] || [ "$nid" = "$net_id" ]; then PROXY_STATE=attached; else PROXY_STATE=stale; fi
}

# Is compose project <project> a eigenmatrix server's? eigenmatrix labels the
# homeserver's container (and most others) eigenmatrix.config, but not every
# one (the database, the bridges), so the project is looked at, not the
# container: one of its containers, running or not, with that label; or,
# should none be left, the folder Docker recorded for its compose file
# holding eigenmatrix's versions.lock next to it. Adds no label to anything.
eigenmatrix_project() { # <project>
  local dir
  [ -z "$(docker ps -aq --filter "label=com.docker.compose.project=$1" --filter label=eigenmatrix.config 2>/dev/null)" ] || return 0
  for dir in $(docker ps -a --filter "label=com.docker.compose.project=$1" --format '{{.Label "com.docker.compose.project.working_dir"}}' 2>/dev/null | sort -u); do
    [ ! -f "$dir/versions.lock" ] || [ ! -f "$dir/compose.yaml" ] || return 0
  done
  return 1
}

# Before anything is written ('up', 'render', 'proxy-attach'): a
# PROXY_CONTAINER that names a container of a eigenmatrix server is refused.
check_proxy_container() {
  [ -n "$PROXY_CONTAINER" ] && [ -n "$PROXY_NETWORK" ] || return 0
  proxy_container_state
  [ "$PROXY_STATE" != refused ] || die "PROXY_CONTAINER=$PROXY_CONTAINER is refused: $PROXY_WHY (see docs/reverse-proxy.md#the-shared-network-proxy_network)"
}

# Make PROXY_NETWORK if it is missing (PROXY_CONTAINER set). Stops on
# failure: edge cannot start without it.
proxy_network_make() {
  local out
  [ -z "$(proxy_network_id)" ] || return 0
  if out="$(docker network create --driver bridge --label "$PROXY_MADE_LABEL=$COMPOSE_PROJECT" "$PROXY_NETWORK" 2>&1)"; then
    info "made the Docker network $PROXY_NETWORK (PROXY_NETWORK) for the reverse proxy; eigenmatrix does not remove it"
    return 0
  fi
  # (made at the same moment by another server's 'up': fine)
  [ -z "$(proxy_network_id)" ] || return 0
  case "$out" in
    *"address pool"*|*"fully subnetted"*)
      die "could not make the Docker network $PROXY_NETWORK (PROXY_NETWORK): Docker has no address range left for another network. Docker said: $out
Every network takes a range from Docker's address pools. Remove networks no longer in use ('docker network ls' lists them), or make this one yourself with a range that is free on this machine and run 'eigenmatrix up' again:
  docker network create --subnet <a free private range, such as 10.123.0.0/24> $PROXY_NETWORK" ;;
  esac
  die "could not make the Docker network $PROXY_NETWORK (PROXY_NETWORK). Docker said: $out"
}

# The network, and the proxy's container on it. Returns 1 when the container
# is not on it afterwards (warned about); sets PROXY_ACTED=1 when it
# connected it.
PROXY_ACTED=0
proxy_attach() {
  local out how=""
  PROXY_ACTED=0
  [ -n "$PROXY_CONTAINER" ] || return 0
  proxy_network_make
  proxy_container_state
  case "$PROXY_STATE" in
    attached) proxy_unwell_note warn; return 0 ;;
    absent)
      warn "PROXY_CONTAINER=$PROXY_CONTAINER: Docker has no container of that name, so none was connected to the Docker network $PROXY_NETWORK. Once the reverse proxy's container exists, 'eigenmatrix proxy-attach' (or the next 'eigenmatrix up') connects it"
      return 1 ;;
    unattachable)
      warn "PROXY_CONTAINER=$PROXY_CONTAINER cannot be connected to the Docker network $PROXY_NETWORK: $PROXY_WHY"
      return 1 ;;
    refused) die "PROXY_CONTAINER=$PROXY_CONTAINER is refused: $PROXY_WHY (see docs/reverse-proxy.md#the-shared-network-proxy_network)" ;;
    stale) how=" (it was on an earlier network of that name, since removed, which kept it from starting)" ;;
  esac
  case "$PROXY_STATUS" in exited|created|dead) how="$how (it is stopped: it is on the network when it starts)" ;; esac
  if ! out="$(docker network connect "$PROXY_NETWORK" "$PROXY_CONTAINER" 2>&1)"; then
    proxy_container_state
    if [ "$PROXY_STATE" = attached ]; then
      # Another run (a second server's, a scheduled proxy-attach) connected
      # it at the same moment: it is in place, and this run did nothing.
      case "$out" in *"already exists"*) proxy_unwell_note warn; return 0 ;; esac
      # Docker reported an error but recorded the network all the same (it
      # does so for a container that is restarting): connected, by this run.
      how="$how (Docker said: $out)"
    else
      warn "could not connect the reverse proxy's container $PROXY_CONTAINER to the Docker network $PROXY_NETWORK. Docker said: $out"
      proxy_unwell_note warn
      return 1
    fi
  fi
  PROXY_ACTED=1
  info "connected the reverse proxy's container $PROXY_CONTAINER to the Docker network $PROXY_NETWORK (PROXY_CONTAINER)$how"
  proxy_unwell_note warn
}

# A proxy that is on the network but does not serve: Docker could not start
# it (for example at boot, on a network that was removed and made again),
# it keeps restarting, or it is paused. eigenmatrix does not act on it, and
# says what to do; every run says it again while it holds. <how> is warn
# (up, proxy-attach) or the indent for status. Silent otherwise, also for a
# container stopped by its owner (status and doctor show that).
proxy_unwell_note() { # <warn | indent>
  local msg
  case "$PROXY_STATUS" in
    restarting) msg="the reverse proxy's container $PROXY_CONTAINER keeps restarting (restarted $PROXY_RESTARTS times; it last exited with code $PROXY_EXIT): it does not serve. Its log says why: docker logs $PROXY_CONTAINER" ;;
    paused) msg="the reverse proxy's container $PROXY_CONTAINER is paused: it does not serve until 'docker unpause $PROXY_CONTAINER'" ;;
    *) [ "$PROXY_RUNNING" != true ] && [ -n "$PROXY_ERROR" ] || return 0
       msg="the reverse proxy's container $PROXY_CONTAINER is not running: Docker could not start it ($PROXY_ERROR). eigenmatrix does not start containers it did not make; once it is on $PROXY_NETWORK, start it: docker start $PROXY_CONTAINER" ;;
  esac
  if [ "$1" = warn ]; then warn "$msg"; else echo "$1$msg"; fi
}

# 'eigenmatrix proxy-attach': proxy_attach on its own, for a schedule or a
# hook after the proxy's container is updated. Prints nothing and exits 0
# when the container is on the network; exits 2 when it connected it now,
# 1 when it could not. Of two runs at the same moment, the one whose
# connection Docker made exits 2, the other finds it in place: 0.
cmd_proxy_attach() {
  [ $# -eq 0 ] || die "usage: eigenmatrix proxy-attach"
  check_tools
  [ -n "$PROXY_CONTAINER" ] || die "PROXY_CONTAINER is not set: name the reverse proxy's container in config.env, with PROXY_NETWORK (see docs/reverse-proxy.md#the-shared-network-proxy_network)"
  check_proxy_network
  check_proxy_container
  proxy_attach || exit 1
  [ "$PROXY_ACTED" = 0 ] || exit 2
}

# --- PROXY_TLS: the stack's certificate authority and certificate
#
# Made by eigenmatrix with openssl (which it needs anyway) into the secrets
# folder, so they are in the backups and, when the secrets are kept
# encrypted, in the store:
#   proxy_tls_ca.key, proxy_tls_ca.crt   the authority: an EC (P-256) key and
#       a self-signed certificate valid PROXY_TLS_CA_DAYS. The reverse proxy
#       verifies with the certificate ('eigenmatrix proxy-tls ca'); only
#       eigenmatrix reads the key. Never replaced by itself: a new one must be
#       given to the proxy ('eigenmatrix proxy-tls renew --new-ca').
#   proxy_tls.key, proxy_tls.crt   edge's key and certificate, signed by the
#       authority, valid PROXY_TLS_CERT_DAYS, for the names proxy_tls_wanted
#       lists. Made anew (with a new key) on any run that renders when less
#       than PROXY_TLS_RENEW_DAYS are left, when the names changed, or when
#       it does not match the authority or its key; edge then starts again,
#       nothing else.
PROXY_TLS_CA_DAYS=3650
PROXY_TLS_CERT_DAYS=365
PROXY_TLS_RENEW_DAYS=30
PROXY_TLS_CA_WARN_DAYS=365
PROXY_TLS_FORCE=""   # 'proxy-tls renew': cert, or ca (both)

# The names the certificate is for, one per line, sorted: "DNS:<name>" or
# "IP:<address>". This machine (localhost, 127.0.0.1, and BIND_ADDRESS when
# the ports are published on one address), the names on PROXY_NETWORK (all
# of them, so switching a service on needs no new certificate), and
# PROXY_TLS_NAMES: how the reverse proxy addresses this machine.
proxy_tls_wanted() {
  local r n
  {
    echo DNS:localhost; echo IP:127.0.0.1
    if [ -z "$PROXY_NETWORK" ] && [ "$BIND_ADDRESS" != 0.0.0.0 ]; then echo "IP:$BIND_ADDRESS"; fi
    if [ -n "$PROXY_NETWORK" ]; then for r in $EDGE_ALL_ROLES; do echo "DNS:$(edge_name "$r")"; done; fi
    for n in $PROXY_TLS_NAMES; do if is_ipv4 "$n"; then echo "IP:$n"; else echo "DNS:${n,,}"; fi; done
  } | LC_ALL=C sort -u
}
# The names a certificate is for, the same way.
proxy_tls_names_of() { # <certificate file>
  # (From -text, which OpenSSL 1.1.1 has; -ext came with 3.0.)
  openssl x509 -noout -text -in "$1" 2>/dev/null | awk '/X509v3 Subject Alternative Name:/ { getline; print; exit }' | tr ',' '\n' \
    | sed -e 's/^[[:space:]]*//' -e 's/^IP Address:/IP:/' | grep . | LC_ALL=C sort -u || true
}
# A certificate's last day, as YYYY-MM-DD (UTC).
cert_end() { # <certificate file>
  local e; e="$(openssl x509 -noout -enddate -in "$1" 2>/dev/null | cut -d= -f2)"
  date -u -d "$e" +%Y-%m-%d 2>/dev/null || echo "$e"
}
# Whether a certificate is still valid in <days> days.
cert_valid_in() { openssl x509 -noout -checkend $(($2 * 86400)) -in "$1" >/dev/null 2>&1; } # <file> <days>
# Its SHA-256 fingerprint, as openssl prints it.
cert_fingerprint() { openssl x509 -noout -fingerprint -sha256 -in "$1" 2>/dev/null | cut -d= -f2; }

proxy_tls_ensure() {
  local cak="$SECRETS_DIR/proxy_tls_ca.key" cac="$SECRETS_DIR/proxy_tls_ca.crt"
  local key="$SECRETS_DIR/proxy_tls.key" crt="$SECRETS_DIR/proxy_tls.crt" why="" k c san
  local cak_r="$cak" cac_r="$cac"
  if [ "$PROXY_TLS_FORCE" = ca ] || [ ! -s "$cak" ] || [ ! -s "$cac" ]; then
    if [ "$PROXY_TLS_FORCE" != ca ] && { [ -s "$cak" ] || [ -s "$cac" ]; }; then
      warn "only one of $cak and $cac is there; making a new authority, which the reverse proxy must be given ('eigenmatrix proxy-tls ca')"
    fi
    k="$(openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 2>/dev/null)" && [ -n "$k" ] \
      || die "could not make a key for the certificate authority"
    printf '%s\n' "$k" | write_file "$cak"
    cak_r="$(plan_src "$cak")"
    c="$(openssl req -x509 -new -key "$cak_r" -days "$PROXY_TLS_CA_DAYS" -sha256 -config <(cat <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = eigenmatrix reverse proxy authority ($COMPOSE_PROJECT)
[ext]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
EOF
) 2>/dev/null)" && [ -n "$c" ] || die "could not make the certificate authority"
    printf '%s\n' "$c" | write_file "$cac"
    cac_r="$(plan_src "$cac")"
    if [ -n "$PLAN_SHADOW" ]; then
      PLAN_NEW_SECRETS[edge]="${PLAN_NEW_SECRETS[edge]:+${PLAN_NEW_SECRETS[edge]} }proxy_tls_ca.key proxy_tls_ca.crt"
    else
      info "made the stack's certificate authority, $cac: the reverse proxy verifies the stack with it ('eigenmatrix proxy-tls ca' prints it)"
    fi
    why="a new authority"
  fi
  if [ -z "$why" ]; then
    if [ "$PROXY_TLS_FORCE" = cert ]; then why="asked for"
    elif [ ! -s "$crt" ] || [ ! -s "$key" ]; then why="the first"
    elif ! openssl verify -CAfile "$cac_r" "$crt" >/dev/null 2>&1; then why="the one there is not valid with the authority"
    elif ! cert_valid_in "$crt" "$PROXY_TLS_RENEW_DAYS"; then why="the one there ends on $(cert_end "$crt")"
    elif [ "$(proxy_tls_names_of "$crt")" != "$(proxy_tls_wanted)" ]; then why="the names changed"
    elif [ "$(openssl pkey -in "$key" -pubout 2>/dev/null)" != "$(openssl x509 -noout -pubkey -in "$crt" 2>/dev/null)" ]; then why="the key does not match it"
    fi
  fi
  if ! cert_valid_in "$cac_r" "$PROXY_TLS_CA_WARN_DAYS"; then
    warn "the stack's certificate authority ends on $(cert_end "$cac_r"). Make a new one with 'eigenmatrix proxy-tls renew --new-ca' and give it to the reverse proxy (docs/reverse-proxy.md#the-certificate)"
  fi
  [ -n "$why" ] || return 0
  san="$(proxy_tls_wanted | paste -sd, -)"
  k="$(openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 2>/dev/null)" && [ -n "$k" ] \
    || die "could not make a key for the stack's certificate"
  c="$(printf '%s\n' "$k" | openssl req -new -key /dev/stdin -config <(cat <<EOF
[req]
distinguished_name = dn
prompt = no
[dn]
CN = eigenmatrix edge ($COMPOSE_PROJECT)
EOF
) 2>/dev/null | openssl x509 -req -CA "$cac_r" -CAkey "$cak_r" -set_serial "0x1$(openssl rand -hex 15)" \
      -days "$PROXY_TLS_CERT_DAYS" -sha256 -extensions ext -extfile <(cat <<EOF
[ext]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = $san
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
EOF
) 2>/dev/null)" && [ -n "$c" ] || die "could not make the stack's certificate"
  printf '%s\n' "$k" | write_file "$key"
  printf '%s\n' "$c" | write_file "$crt"
  if [ -n "$PLAN_SHADOW" ]; then
    PLAN_NEW_SECRETS[edge]="${PLAN_NEW_SECRETS[edge]:+${PLAN_NEW_SECRETS[edge]} }proxy_tls.key proxy_tls.crt"
  else
    info "made the stack's certificate for the reverse proxy ($why), valid until $(cert_end "$crt"), for ${san//,/, }"
  fi
}

# Whom edge believes a client's address (X-Forwarded-For) from, in words, for
# status and doctor: what it runs with. The ranges its config names, by the
# setting each comes from (render_edge), and with published ports the stack
# network's gateway, which edge read when it started (from edge itself).
edge_trusted_note() {
  local parts=() gw out conf="$DATA_DIR/edge/edge.conf" net own
  if [ "$PROXY_MODE" = bundled ]; then
    if out="$(compose exec -T edge cat /tmp/edge-gateway.conf 2>/dev/null)"; then
      gw="$(sed -n 's/^set_real_ip_from \(.*\);$/\1/p' <<<"$out" | head -n 1)"
      [ -z "$gw" ] || parts+=("bundled Traefik v3 (isolated traefik_edge subnet $gw)")
    else
      parts+=("bundled Traefik v3 (isolated traefik_edge subnet, once edge runs)")
    fi
  elif [ -z "$PROXY_NETWORK" ]; then
    if out="$(compose exec -T edge cat /tmp/edge-gateway.conf 2>/dev/null)"; then
      gw="$(sed -n 's/^set_real_ip_from \(.*\);$/\1/p' <<<"$out" | head -n 1)"
      [ -z "$gw" ] || parts+=("a proxy on this machine (the stack network's gateway, $gw)")
    else
      parts+=("a proxy on this machine (the stack network's gateway, once edge runs)")
    fi
  fi
  net="$(sed -n 's/^set_real_ip_from \(.*\);  # PROXY_NETWORK$/\1/p' "$conf" 2>/dev/null)"
  own="$(sed -n 's/^set_real_ip_from \(.*\);  # PROXY_TRUSTED$/\1/p' "$conf" 2>/dev/null | words)"
  if [ -n "$PROXY_NETWORK" ]; then
    if [ -n "$net" ]; then parts+=("the Docker network $PROXY_NETWORK, but its gateway")
    else parts+=("nothing of the Docker network $PROXY_NETWORK, which did not exist when edge's config was written ('eigenmatrix up' writes it again)"); fi
  fi
  [ -z "$own" ] || parts+=("PROXY_TRUSTED ($own)")
  [ ${#parts[@]} -gt 0 ] || parts=("nobody")
  local IFS=';'; echo "${parts[*]}" | sed 's/;/; /g'
}

# 'status': how the reverse proxy reaches the stack, when it is worth a line.
status_proxy_hop() {
  local crt="$SECRETS_DIR/proxy_tls.crt"
  if [ "$PROXY_MODE" = bundled ]; then
    echo "reverse proxy           bundled Traefik v3 (ports $PROXY_HTTP_PORT/tcp -> $PROXY_HTTPS_PORT/tcp, ACME challenge: $PROXY_ACME_CHALLENGE${PROXY_ACME_DNS_PROVIDER:+ ($PROXY_ACME_DNS_PROVIDER)})"
    echo "                        reaches edge over the isolated traefik_edge network; no edge port is published on this host"
  elif [ -n "$PROXY_NETWORK" ]; then
    echo "reverse proxy           on the Docker network $PROXY_NETWORK, by the names above; no web port is published on this host"
    [ -z "$PROXY_CONTAINER" ] || status_proxy_container
  elif [ "$PROXY_TLS" != true ] && ! is_loopback "$BIND_ADDRESS"; then
    echo "reverse proxy           WARNING: plain HTTP on $BIND_ADDRESS, open to the network: sign-in passwords and access tokens"
    echo "                        cross it unencrypted. Close it with PROXY_NETWORK (proxy in a container on this host) or"
    echo "                        PROXY_TLS=true (proxy elsewhere): docs/reverse-proxy.md#between-the-proxy-and-the-stack"
  fi
  if [ "$PROXY_TLS" = true ] && [ -f "$crt" ]; then
    echo "                        HTTPS with the stack's certificate, valid until $(cert_end "$crt") ('up' renews it $PROXY_TLS_RENEW_DAYS days before);"
    echo "                        the proxy verifies it with the authority 'eigenmatrix proxy-tls ca' prints"
  fi
  echo "client addresses        taken from X-Forwarded-For only when it comes from: $(edge_trusted_note)"
  echo "                        (from any other hop, the hop is the client: docs/reverse-proxy.md#the-clients-address)"
}
is_loopback() { case "$1" in 127.*) return 0 ;; esac; return 1; } # <IPv4 address>
# PROXY_CONTAINER: whether the proxy's container is on the network, and
# whether eigenmatrix made the network.
status_proxy_container() {
  local made
  local i="                        "
  if [ -z "$(proxy_network_id)" ]; then
    echo "${i}the network does not exist: 'eigenmatrix proxy-attach' (or 'eigenmatrix up') makes it and connects $PROXY_CONTAINER to it"
    return 0
  fi
  proxy_container_state
  case "$PROXY_STATE" in
    attached)
      case "$PROXY_STATUS" in
        running) echo "${i}the proxy's container $PROXY_CONTAINER is on it (PROXY_CONTAINER)" ;;
        restarting|paused) echo "${i}the proxy's container $PROXY_CONTAINER is on it (PROXY_CONTAINER), but $PROXY_STATUS" ;;
        *) echo "${i}the proxy's container $PROXY_CONTAINER is on it (PROXY_CONTAINER), and stopped" ;;
      esac
      proxy_unwell_note "$i" ;;
    missing) echo "${i}the proxy's container $PROXY_CONTAINER is NOT on it (made anew, or disconnected?): 'eigenmatrix proxy-attach' connects it" ;;
    stale) echo "${i}the proxy's container $PROXY_CONTAINER is NOT on it: it is set up for an earlier network of that name, since removed,"
      echo "${i}and Docker cannot start it so: 'eigenmatrix proxy-attach' connects it, then 'docker start $PROXY_CONTAINER'" ;;
    absent) echo "${i}PROXY_CONTAINER=$PROXY_CONTAINER: Docker has no container of that name" ;;
    unattachable|refused) echo "${i}PROXY_CONTAINER=$PROXY_CONTAINER cannot join it: $PROXY_WHY" ;;
  esac
  made="$(docker network inspect -f "{{index .Labels \"$PROXY_MADE_LABEL\"}}" "$PROXY_NETWORK" 2>/dev/null || true)"
  if [ -n "$made" ] && [ "$made" != "<no value>" ]; then
    echo "                        eigenmatrix made the network (for $made) and does not remove it; 'docker network rm $PROXY_NETWORK' does, once nothing is on it"
  fi
}

# 'doctor': the hop between the reverse proxy and the stack. Adds to
# cmd_doctor's ok/bad counters; a plain-HTTP port open to the network is a
# hint, not a failure (on a network of your own it may be what you chose).
doctor_proxy_hop() {
  CK_SECTION=proxy-hop
  echo
  echo "Between the reverse proxy and the stack (docs/reverse-proxy.md#between-the-proxy-and-the-stack):"
  if ! proxy_way_set; then
    if is_loopback "$BIND_ADDRESS"; then
      ck ok proxy-hop-published "the web ports are published on $BIND_ADDRESS: only this machine reaches them"
    else
      ck hint proxy-hop-published "the web ports are published in plain HTTP on $BIND_ADDRESS: other machines on the network reach" \
        "them, and between the reverse proxy and the stack sign-in passwords, access tokens and" \
        "unencrypted rooms cross the network unencrypted. Close it with one of:" \
        "  PROXY_NETWORK=<the proxy's Docker network>  for a proxy in a container on this machine: it" \
        "                                              reaches the stack by name; nothing is published" \
        "  PROXY_TLS=true                              for a proxy elsewhere: HTTPS on these ports"
    fi
    return 0
  fi
  if store_locked; then
    # (The proxy's container needs no secret: checked all the same.)
    if [ -n "$PROXY_CONTAINER" ] && [ -n "$(proxy_network_id)" ]; then doctor_proxy_container; fi
    ck skip proxy-locked "the secrets are locked; nothing else checked here"; return 0
  fi
  [ "$PROXY_TLS" != true ] || doctor_proxy_tls
  if [ "$PROXY_MODE" = bundled ]; then doctor_proxy_bundled
  elif [ -n "$PROXY_NETWORK" ]; then doctor_proxy_network
  else doctor_proxy_ports; fi
}

doctor_proxy_bundled() {
  local tid role code base want acme="$DATA_DIR/proxy/traefik/acme/acme.json"
  tid="$(compose ps -q --status running traefik 2>/dev/null | head -n 1 || true)"
  if [ -n "$tid" ] && compose exec -T traefik traefik healthcheck --ping >/dev/null 2>&1; then
    ck ok traefik-running "bundled Traefik v3 is running and healthy (ports $PROXY_HTTP_PORT/$PROXY_HTTPS_PORT, challenge=$PROXY_ACME_CHALLENGE)"
  else
    ck FAIL traefik-running "bundled Traefik v3 is not running or failed its ping healthcheck (run 'eigenmatrix up' and check 'eigenmatrix logs traefik')"
  fi
  if svc_test "$acme"; then
    local acme_txt="" acme_sz=0
    svc_read "$acme" acme_txt || true
    acme_sz="${#acme_txt}"
    if [ "$acme_sz" -gt 16 ]; then
      ck ok traefik-acme "ACME certificate store $acme exists and holds issued certificate state (${acme_sz} bytes)"
    else
      ck note traefik-acme "ACME certificate store $acme exists but has no issued certificates yet (DNS/HTTP-01 challenge may still be pending)"
    fi
  else
    ck FAIL traefik-acme "ACME certificate store $acme is missing; run 'eigenmatrix up'"
  fi
  for role in $(edge_roles); do
    base="$(web_base "$role")"
    want=200; [ "$role" != sygnal ] || want=405
    code="$(web_code "$role" "$(doctor_path "$role")")"
    if [ "$code" = "$want" ]; then
      CK_SUBJECT="$role" ck ok proxy-bundled-edge "internal edge listener $base answers ($role, fronted by bundled Traefik v3)"
    else
      CK_SUBJECT="$role" ck FAIL proxy-bundled-edge "internal edge listener $base: $code (expected $want; $role)"
    fi
  done
}

doctor_proxy_tls() {
  local cac="$SECRETS_DIR/proxy_tls_ca.crt" crt="$SECRETS_DIR/proxy_tls.crt" have want missing n
  if [ ! -f "$cac" ] || [ ! -f "$crt" ]; then
    ck FAIL proxy-tls-made "PROXY_TLS=true, but there is no certificate yet: 'eigenmatrix up' makes it"; return 0
  fi
  if cert_valid_in "$cac" "$PROXY_TLS_CA_WARN_DAYS"; then
    ck ok proxy-tls-ca "the stack's certificate authority is valid until $(cert_end "$cac") (SHA-256 $(cert_fingerprint "$cac"))"
  elif cert_valid_in "$cac" 0; then
    ck hint proxy-tls-ca "the stack's certificate authority ends on $(cert_end "$cac"): 'eigenmatrix proxy-tls renew --new-ca'," \
      "then give the reverse proxy the new one ('eigenmatrix proxy-tls ca')"
  else
    ck FAIL proxy-tls-ca "the stack's certificate authority ended on $(cert_end "$cac"): 'eigenmatrix proxy-tls renew --new-ca'," \
      "then give the reverse proxy the new one ('eigenmatrix proxy-tls ca')"
  fi
  if ! cert_valid_in "$crt" 0; then
    ck FAIL proxy-tls-cert "the stack's certificate ended on $(cert_end "$crt"): 'eigenmatrix up' makes a new one"
  elif ! cert_valid_in "$crt" "$PROXY_TLS_RENEW_DAYS"; then
    ck hint proxy-tls-cert "the stack's certificate ends on $(cert_end "$crt"): the next 'eigenmatrix up' makes a new one"
  else
    ck ok proxy-tls-cert "the stack's certificate is valid until $(cert_end "$crt"); 'eigenmatrix up' renews it $PROXY_TLS_RENEW_DAYS days before"
  fi
  have="$(proxy_tls_names_of "$crt")"; want="$(proxy_tls_wanted)"; missing=""
  for n in $want; do grep -qxF "$n" <<<"$have" || missing="$missing $n"; done
  if [ -n "$missing" ]; then
    ck FAIL proxy-tls-names "the stack's certificate lacks:$missing; 'eigenmatrix up' makes a new one"
  else
    ck ok proxy-tls-names "it is for $(echo "$have" | paste -sd' ' -)"
  fi
  if [ -z "$PROXY_NETWORK" ] && [ "$BIND_ADDRESS" = 0.0.0.0 ] && [ -z "$PROXY_TLS_NAMES" ]; then
    ck hint proxy-tls-names-setting "PROXY_TLS_NAMES is empty: a reverse proxy on another machine that verifies the certificate needs the" \
      "name or address it connects to in it (PROXY_TLS_NAMES=<this machine's LAN address or name>)"
  fi
}

# The published ports, as the proxy reaches them: HTTPS that verifies with
# the authority, and the answer of each service.
doctor_proxy_ports() {
  local role code base want
  for role in $(edge_roles); do
    base="$(web_base "$role")"
    want=200; [ "$role" != sygnal ] || want=405
    code="$(web_code "$role" "$(doctor_path "$role")")"
    if [ "$code" = "$want" ]; then
      CK_SUBJECT="$role" ck ok proxy-port "$base answers over HTTPS, verified with the stack's authority ($role)"
    else
      CK_SUBJECT="$role" ck FAIL proxy-port "$base: $code (expected $want over HTTPS verified with the stack's authority; $role)"
    fi
  done
}
# 'doctor': what edge keeps from the public. The homeserver's admin API
# answers 404 at its port and through its public name, and a client cannot
# choose the address the homeserver counts it under: a request through the
# public name, as any client's, with a made-up address of its own in each
# header a proxy may take a client's address from (a different one in each),
# and the address edge took for it from its log. Adds to cmd_doctor's ok/bad
# counters.
DOCTOR_SPOOF=192.0.2.1       # in X-Forwarded-For
DOCTOR_SPOOF_REAL=192.0.2.2  # in X-Real-IP
DOCTOR_SPOOF_FWD=192.0.2.3   # in Forwarded
doctor_front() {
  local code url="https://$MATRIX_HOMESERVER_HOST" tag line client hop i
  CK_SECTION=front
  echo
  echo "What the stack's front, edge, keeps from the public (docs/reverse-proxy.md#what-edge-does):"
  if hs_is_synapse; then
    if store_locked && [ "$PROXY_TLS" = true ]; then
      ck skip front-admin-port "the secrets are locked: the homeserver's port is not checked"
    else
      code="$(web_code homeserver /_synapse/admin/v1/server_version)"
      if [ "$code" = 404 ]; then
        ck ok front-admin-port "the homeserver's admin API is not reachable at $(web_base homeserver)"
      else
        ck FAIL front-admin-port "$(web_base homeserver)/_synapse/admin/ answers $code (expected 404): 'eigenmatrix up' writes edge's config again"
      fi
    fi
    code="$(http_code "$url/_synapse/admin/v1/server_version")"
    case "$code" in
      000) ck skip front-admin-public "$url did not answer from this machine: the admin API is not checked through it" ;;
      200|401) ck FAIL front-admin-public "the homeserver's admin API answers at $url/_synapse/admin/ ($code): the reverse proxy reaches the" \
        "homeserver past edge, or edge's config is not the one eigenmatrix writes" ;;
      *) ck ok front-admin-public "the homeserver's admin API is not reachable at $url ($code)" ;;
    esac
  fi
  tag="eigenmatrix-doctor-$$-$RANDOM"
  code="$(curl -s -m 10 -o /dev/null -w '%{http_code}' -A "$tag" -H "X-Forwarded-For: $DOCTOR_SPOOF" \
    -H "X-Real-IP: $DOCTOR_SPOOF_REAL" -H "Forwarded: for=$DOCTOR_SPOOF_FWD" "$url/_matrix/client/versions" 2>/dev/null || true)"
  line=""
  for i in 1 2 3 4 5; do
    line="$(compose logs --no-log-prefix --since 5m edge 2>/dev/null | grep -F "\"$tag\"" | tail -n 1 || true)"
    [ -z "$line" ] || break
    sleep 1
  done
  client="${line%% *}"; hop="$(echo "$line" | awk '{ print $3 }')"
  if [ -z "$line" ]; then
    if [ "${code:-000}" = 000 ]; then ck skip front-client-address "$url did not answer from this machine: whom the homeserver counts a client as is not checked"
    else ck skip front-client-address "the request through $url did not reach edge ($code), or edge did not log it: whom the homeserver counts a client as is not checked"; fi
  elif [ "$client" = "$DOCTOR_SPOOF" ]; then
    ck FAIL front-client-address "a client can choose the address the homeserver counts it under: edge believed the X-Forwarded-For:" \
      "$DOCTOR_SPOOF this check sent through $url (it came from $hop). A hop that passes a client's" \
      "header on unchanged is trusted: whom edge trusts is $(edge_trusted_note)"
  elif [ "$client" = "$DOCTOR_SPOOF_REAL" ] || [ "$client" = "$DOCTOR_SPOOF_FWD" ]; then
    if [ "$client" = "$DOCTOR_SPOOF_REAL" ]; then i=X-Real-IP; else i=Forwarded; fi
    ck FAIL front-client-address "a client can choose the address the homeserver counts it under: edge took $client, the address this" \
      "check wrote in $i, through $url (it came from $hop). Your reverse proxy takes a client's $i" \
      "for the client's address and passes it on; edge cannot tell it from one the proxy saw. Nginx Proxy" \
      "Manager needs a line in each host's Advanced tab (docs/reverse-proxy.md#nginx-proxy-manager)"
  elif [ "$client" = "$hop" ]; then
    ck hint front-client-address "edge does not trust the hop this check came from through $url ($hop), so the homeserver counts every" \
      "client that comes that way as $hop, and its sign-in limits apply to all of them together. If $hop" \
      "is your reverse proxy, set PROXY_TRUSTED=$hop (docs/reverse-proxy.md#the-clients-address)"
  else
    ck ok front-client-address "the homeserver counts this check's request through $url as from $client (via $hop), not from the" \
      "made-up addresses it sent in X-Forwarded-For, X-Real-IP and Forwarded"
  fi
}

# A path each role's service answers on (200, or 405 for sygnal GET notify).
doctor_path() { # <role>
  case "$1" in
    homeserver) echo /_matrix/client/versions ;;
    element|hydrogen|cinny|sable|schildichat|fluffychat|commet|wizardchat) echo /config.json ;;
    wellknown) echo /.well-known/matrix/server ;; calls) echo /livekit/jwt/healthz ;;
    webhooks) echo /live ;; mas) echo /.well-known/openid-configuration ;;
    sygnal) echo /_matrix/push/v1/notify ;;
    ntfy) echo /v1/health ;;
    maubot) echo /_matrix/maubot/v1/features ;;
  esac
}

# PROXY_NETWORK: edge is on it, its names belong to edge alone, and a
# throwaway container on that network (from edge's own image: nothing is
# assumed of the proxy's) reaches every service by name, verifying the
# certificate with PROXY_TLS.
doctor_proxy_network() {
  local edge img others c names role out line name code rc mine bad_names="" tls=() ca="$SECRETS_DIR/proxy_tls_ca.crt"
  if ! docker network inspect "$PROXY_NETWORK" >/dev/null 2>&1; then
    if [ -n "$PROXY_CONTAINER" ]; then
      ck FAIL proxy-network-exists "the Docker network $PROXY_NETWORK (PROXY_NETWORK) does not exist: 'eigenmatrix up' (or 'eigenmatrix" \
        "proxy-attach') makes it and connects $PROXY_CONTAINER (PROXY_CONTAINER) to it"; return 0
    fi
    ck FAIL proxy-network-exists "the Docker network $PROXY_NETWORK (PROXY_NETWORK) does not exist: docker network create $PROXY_NETWORK," \
      "then connect the reverse proxy's container to it and run 'eigenmatrix up'"; return 0
  fi
  # Read-only, like the rest of doctor: it names the command that mends it.
  [ -z "$PROXY_CONTAINER" ] || doctor_proxy_container
  edge="$(service_container edge)"
  if [ -z "$edge" ]; then
    ck FAIL proxy-network-edge "the stack's edge container is not running ('eigenmatrix up')"; return 0
  fi
  if [ -z "$(docker inspect -f "{{with index .NetworkSettings.Networks \"$PROXY_NETWORK\"}}on{{end}}" "$edge" 2>/dev/null)" ]; then
    ck FAIL proxy-network-edge "the stack's edge container is not on $PROXY_NETWORK ('eigenmatrix up')"; return 0
  fi
  ck ok proxy-network-edge "the stack's edge is on the Docker network $PROXY_NETWORK; no web port is published on this host"
  # Whose names are these on that network: edge's only.
  others=""
  for c in $(docker network inspect -f '{{range $id, $c := .Containers}}{{$id}} {{end}}' "$PROXY_NETWORK" 2>/dev/null); do
    [ "${c:0:12}" != "${edge:0:12}" ] || continue
    names="$(docker inspect -f "{{.Name}} {{with index .NetworkSettings.Networks \"$PROXY_NETWORK\"}}{{range .Aliases}}{{.}} {{end}}{{range .DNSNames}}{{.}} {{end}}{{end}}" "$c" 2>/dev/null || true)"
    others="$others ${names%% *}"; others="${others//\//}"
    for role in $EDGE_ALL_ROLES; do
      case " ${names#* } " in *" $(edge_name "$role") "*) bad_names="$bad_names $(edge_name "$role") (also ${names%% *})" ;; esac
    done
  done
  if [ -n "$bad_names" ]; then
    ck FAIL proxy-network-names "names of this stack's are taken by other containers on $PROXY_NETWORK:${bad_names//\//}"
  fi
  if [ -z "$others" ]; then
    # (with PROXY_CONTAINER, doctor_proxy_container has said what is missing)
    if [ -z "$PROXY_CONTAINER" ]; then
      ck hint proxy-network-others "no other container is on $PROXY_NETWORK: connect the reverse proxy's container to it" \
        "(docker network connect $PROXY_NETWORK <the proxy's container>)"
    fi
  else
    ck ok proxy-network-others "also on it:$others"
  fi
  img="$(docker inspect -f '{{.Config.Image}}' "$edge" 2>/dev/null)"
  [ "$PROXY_TLS" != true ] || tls=(-v "$ca:/run/proxy_tls_ca.crt:ro")
  out="$(for role in $(edge_roles); do echo "$role $(edge_name "$role") $(web_base "$role")$(doctor_path "$role")"; done \
    | oneoff "$img" -i --network "$PROXY_NETWORK" ${tls[@]+"${tls[@]}"} --entrypoint sh -- -c '
        while read -r role name url; do
          code="$(curl -s -m 8 -o /dev/null -w "%{http_code}" $([ -f /run/proxy_tls_ca.crt ] && echo --cacert /run/proxy_tls_ca.crt) "$url")"; rc=$?
          echo "$role $name $url ${code:-000} $rc"
        done' 2>/dev/null || true)"
  [ -n "$out" ] || { ck FAIL proxy-network-probe "could not run a container on $PROXY_NETWORK from $img to check the names"; return 0; }
  local want
  while read -r role name line code rc; do
    mine="$(echo "$line" | cut -d/ -f1-3)"
    want=200; [ "$role" != sygnal ] || want=405
    if [ "$code" = "$want" ]; then
      CK_SUBJECT="$name" ck ok proxy-network-reach "$mine answers from another container on $PROXY_NETWORK$([ "$PROXY_TLS" != true ] || echo ', over HTTPS verified with the stack'"'"'s authority')"
    else
      CK_SUBJECT="$name" ck FAIL proxy-network-reach "$mine from another container on $PROXY_NETWORK: $code (curl exit $rc; expected $want)"
    fi
  done <<<"$out"
}

# PROXY_CONTAINER: the proxy's container is on the network. Changes nothing.
doctor_proxy_container() {
  proxy_container_state
  case "$PROXY_STATE" in
    attached)
      if [ "$PROXY_RUNNING" = true ]; then
        ck ok proxy-container "the reverse proxy's container $PROXY_CONTAINER (PROXY_CONTAINER) is on $PROXY_NETWORK"
      elif [ "$PROXY_STATUS" = restarting ]; then
        ck FAIL proxy-container "the reverse proxy's container $PROXY_CONTAINER (PROXY_CONTAINER) is on $PROXY_NETWORK, but keeps restarting" \
          "(restarted $PROXY_RESTARTS times, last exit code $PROXY_EXIT): docker logs $PROXY_CONTAINER says why"
      elif [ "$PROXY_STATUS" = paused ]; then
        ck hint proxy-container "the reverse proxy's container $PROXY_CONTAINER (PROXY_CONTAINER) is on $PROXY_NETWORK, but paused" \
          "(docker unpause $PROXY_CONTAINER)"
      elif [ -n "$PROXY_ERROR" ]; then
        ck FAIL proxy-container "the reverse proxy's container $PROXY_CONTAINER (PROXY_CONTAINER) is on $PROXY_NETWORK, but not running:" \
          "Docker could not start it ($PROXY_ERROR). eigenmatrix does not start it: docker start $PROXY_CONTAINER"
      else
        ck hint proxy-container "the reverse proxy's container $PROXY_CONTAINER (PROXY_CONTAINER) is on $PROXY_NETWORK, but stopped"
      fi ;;
    missing)
      ck FAIL proxy-container "the reverse proxy's container $PROXY_CONTAINER (PROXY_CONTAINER) is not on $PROXY_NETWORK (made anew," \
        "or disconnected): 'eigenmatrix proxy-attach' connects it again" ;;
    stale)
      ck FAIL proxy-container "the reverse proxy's container $PROXY_CONTAINER (PROXY_CONTAINER) is set up for an earlier network named" \
        "$PROXY_NETWORK, since removed, and Docker cannot start it so: 'eigenmatrix proxy-attach' connects it," \
        "then 'docker start $PROXY_CONTAINER'" ;;
    absent)
      ck FAIL proxy-container "Docker has no container $PROXY_CONTAINER (PROXY_CONTAINER): set the reverse proxy's container's" \
        "name ('docker ps' shows it under NAMES); 'eigenmatrix proxy-attach' then connects it" ;;
    unattachable|refused)
      ck FAIL proxy-container "the reverse proxy's container $PROXY_CONTAINER (PROXY_CONTAINER) cannot join $PROXY_NETWORK:" \
        "$PROXY_WHY" ;;
  esac
}

# 'eigenmatrix proxy-tls': the stack's certificate for the reverse proxy.
cmd_proxy_tls() {
  local sub="${1:-}" force="" cac crt
  [ $# -eq 0 ] || shift
  case "$sub" in
    ""|ca) ;;
    renew)
      force=cert
      while [ $# -gt 0 ]; do
        case "$1" in --new-ca) force=ca ;; *) die "usage: eigenmatrix proxy-tls renew [--new-ca]" ;; esac
        shift
      done ;;
    *) die "usage: eigenmatrix proxy-tls [ca | renew [--new-ca]]" ;;
  esac
  [ "$PROXY_TLS" = true ] || die "PROXY_TLS is not true: the stack serves its web ports without a certificate of its own (see docs/reverse-proxy.md#between-the-proxy-and-the-stack)"
  if [ "$sub" = renew ]; then
    initialised || die "not set up yet; run 'eigenmatrix up' first"
    PROXY_TLS_FORCE="$force"
    [ "$force" != ca ] || warn "a new certificate authority: the reverse proxy must be given it ('eigenmatrix proxy-tls ca') before it can verify the stack again"
    cmd_up
    return 0
  fi
  check_tools; require_init
  cac="$SECRETS_DIR/proxy_tls_ca.crt"; crt="$SECRETS_DIR/proxy_tls.crt"
  [ -f "$cac" ] || die "there is no certificate authority yet: 'eigenmatrix up' makes it"
  if [ "$sub" = ca ]; then cat "$cac"; return 0; fi
  echo "authority     $cac"
  echo "              valid until $(cert_end "$cac"), SHA-256 $(cert_fingerprint "$cac")"
  if [ -f "$crt" ]; then
    echo "certificate   $crt"
    echo "              valid until $(cert_end "$crt") ('up' renews it $PROXY_TLS_RENEW_DAYS days before), for:"
    proxy_tls_names_of "$crt" | sed 's/^/                /'
  fi
  echo
  echo "Give the reverse proxy the authority ('eigenmatrix proxy-tls ca > matrix-ca.crt'); see"
  echo "docs/reverse-proxy.md#the-certificate."
}

# --- the switch, and the state that records it

auth_state_file() { echo "$DATA_DIR/$AUTH_STATE_FILE_NAME"; }
auth_state_get() { local f; f="$(auth_state_file)"; [ ! -f "$f" ] || sed -n "s/^$1 //p" "$f" | tail -1; } # <key>
auth_state_put() { # <key> <value>
  local f; f="$(auth_state_file)"
  { [ ! -f "$f" ] || grep -v "^$1 " "$f" || true; echo "$1 $2"; } | write_file "$f"
}

# Accounts in Synapse's database that are people's or an admin's: every
# account but the application services' (bridges, their bots) and
# eigenmatrix's own internal one. Fails if the database cannot be read.
synapse_account_count() {
  local n
  # Two queries: PostgreSQL resolves every table a query names before it
  # runs it, so one naming 'users' fails where there is no such table yet
  # (a database Synapse has not set up), CASE or not.
  # (On an external server the database is made by the first 'up': none
  # yet, no accounts.)
  if [ "$DATABASE" = external ] && [ -n "$DB_ADMIN_USER" ]; then
    n="$(db_admin -tAc "SELECT count(*) FROM pg_database WHERE datname = $(sql_str "$DB_NAME")")" || return 1
    [ "${n//[!0-9]/}" = 1 ] || { echo 0; return 0; }
  fi
  n="$(db_psql -tAc "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename = 'users'")" || return 1
  [ "${n//[!0-9]/}" = 1 ] || { echo 0; return 0; }
  n="$(db_psql -tAc "SELECT count(*) FROM users WHERE appservice_id IS NULL AND name <> $(sql_str "@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME")")" || return 1
  n="${n//[!0-9]/}"; [ -n "$n" ] || return 1
  echo "$n"
}

# The hook for moving a server's accounts from Synapse to the sign-in service.
# Called once AUTH=mas is set on a server that has run on Synapse's own
# sign-in (auth.state does not say 'mode mas'): with accounts in Synapse's
# database it stops, unless they have been moved. 'eigenmatrix mas migrate'
# moves them with MAS's syn2mas and records 'migrated <time>' (see "moving
# an existing server" below); the first 'up' with AUTH=mas then records
# 'mode mas', and this is not called again. Without accounts there is
# nothing to move: the switch is recorded and goes ahead.
mas_require_migrated() {
  local n
  [ -z "$(auth_state_get migrated)" ] || return 0
  db_server_up
  n="$(synapse_account_count)" || die "cannot read the accounts in the homeserver's database $DB_NAME (to see whether AUTH=mas can be switched on); is the database reachable?"
  [ "$n" = 0 ] && return 0
  die "AUTH=mas is set, but this server has $n account(s) in Synapse's own database, which the sign-in service does not know yet.
  Switching now would leave them unable to sign in. They have to be moved to the sign-in service first,
  with their passwords, sessions and devices, by eigenmatrix, which then switches AUTH itself:
      eigenmatrix mas check        what the move would do, changing nothing
      eigenmatrix mas migrate      the move (a backup first; see docs/authentication.md)
  Nothing was changed: the server runs on as it is, on Synapse's own sign-in. To keep it that way
  for now, set AUTH=synapse in $CONFIG_FILE again."
}

# Before anything is rendered for a switch: a server on MAS stays on MAS, and
# one on Synapse's own sign-in moves only as mas_require_migrated allows.
# Records the switch in auth.state (written only on the way to MAS: an install
# that never switched has no such file).
auth_check() {
  local mode; mode="$(auth_state_get mode)"
  if [ "$AUTH" != mas ]; then
    [ "$mode" != mas ] || die "AUTH=$AUTH is set, but this server signs in through the Matrix Authentication Service (AUTH=mas, since $(auth_state_get since)).
  Its accounts, passwords, sessions and links to the sign-in provider are there, not in Synapse: switching back
  would lock everyone out, and eigenmatrix has no way to move them back. Set AUTH=mas in $CONFIG_FILE again.
  To return to the server as it was before the switch, restore a backup taken before it (docs/backups.md);
  nothing was changed."
    # A move to the sign-in service that copied the accounts but did not
    # switch (or a revert that switched back): Synapse runs on its own again
    # from now on, so that copy goes out of date. It is set aside (see
    # "moving an existing server"): a later 'mas migrate' makes it anew.
    if [ -n "$(auth_state_get migrated)" ]; then
      [ "$(mas_phase)" = reverting ] || info "the unfinished move to the sign-in service is set aside; the server stays on Synapse's own sign-in ('eigenmatrix mas migrate' starts the move again)"
      auth_state_del migrated
      mas_phase_put started
    fi
    oidc_issuer_check
    return 0
  fi
  [ "$mode" != mas ] || return 0
  local how=fresh
  if initialised; then
    mas_require_migrated
    how=switched; [ -z "$(auth_state_get migrated)" ] || how=migrated
  fi
  ensure_dir "$DATA_DIR"
  auth_state_put mode mas
  auth_state_put since "$(date -u +%Y-%m-%dT%H:%M:%SZ) ($how)"
}


# The issuer the homeserver's links to the provider belong to (AUTH=synapse):
# it keeps them as ("oidc", subject) whatever the issuer, so links made with
# one provider would be matched against another's subjects. DATA_DIR/
# oidc.issuer records the issuer they were made with; 'up' refuses another
# while links exist ('auth issuer-moved', 'user unlink --all').
OIDC_ISSUER_RECORD=oidc.issuer
oidc_issuer_file() { echo "$DATA_DIR/$OIDC_ISSUER_RECORD"; }
oidc_issuer_recorded() { local f; f="$(oidc_issuer_file)"; [ ! -f "$f" ] || head -n 1 "$f"; }
oidc_issuer_record() { printf '%s\n' "$OIDC_ISSUER" | write_file "$(oidc_issuer_file)"; }
# How many accounts the homeserver has linked to the provider.
synapse_link_count() {
  local n
  n="$(db_psql -tAc "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename = 'user_external_ids'")" || return 1
  [ "${n//[!0-9]/}" = 1 ] || { echo 0; return 0; }
  n="$(db_psql -tAc "SELECT count(*) FROM user_external_ids WHERE auth_provider = $(sql_str "$OIDC_IDP_ID")")" || return 1
  n="${n//[!0-9]/}"; [ -n "$n" ] || return 1
  echo "$n"
}
# Whether OIDC_ISSUER may be used with the links there are: OIDC_ISSUER_WHY
# says why not. Writes nothing.
OIDC_ISSUER_WHY=""
oidc_issuer_ok() {
  OIDC_ISSUER_WHY=""
  [ -n "$OIDC_ISSUER" ] || return 0
  local rec n; rec="$(oidc_issuer_recorded)"
  { [ -n "$rec" ] && [ "$rec" != "$OIDC_ISSUER" ]; } || return 0
  initialised || return 0
  db_server_up
  n="$(synapse_link_count)" || { OIDC_ISSUER_WHY="cannot read the accounts' links to the provider in the homeserver's database $DB_NAME (to see whether OIDC_ISSUER may change); is the database reachable?"; return 1; }
  [ "$n" != 0 ] || return 0
  OIDC_ISSUER_WHY="OIDC_ISSUER is $OIDC_ISSUER, but the $n account(s) linked to the sign-in provider were linked at $rec. The homeserver keeps a link as the person's subject only, so another provider's people would be matched against those subjects. Either:
  - it is the same provider at a new address, whose people keep their subjects: eigenmatrix auth issuer-moved
  - it is another provider: eigenmatrix user unlink --all (every link goes; link people again with 'eigenmatrix user link')
Nothing was changed."
  return 1
}
# At 'up' with AUTH=synapse: refused as above, the issuer recorded otherwise.
oidc_issuer_check() {
  [ "$AUTH" != mas ] && [ -n "$OIDC_ISSUER" ] || return 0
  oidc_issuer_ok || die "$OIDC_ISSUER_WHY"
  [ "$(oidc_issuer_recorded)" = "$OIDC_ISSUER" ] || { ensure_dir "$DATA_DIR"; oidc_issuer_record; }
}
# --- the account commands

# 'user' and 'invite' work on the accounts of the sign-in service with
# AUTH=mas (its admin API, see admin_token_mas) and on Synapse's own
# otherwise: the server has to be on the one AUTH names.
account_mode_check() {
  local mode; mode="$(auth_state_get mode)"
  if [ "$AUTH" = mas ]; then
    [ "$mode" = mas ] || die "AUTH=mas is set, but not applied yet: run 'eigenmatrix up' first (the accounts are the sign-in service's from then on)"
  else
    [ "$mode" != mas ] || die "AUTH=$AUTH is set, but this server signs in through the sign-in service (AUTH=mas, since $(auth_state_get since)): its accounts are there. Set AUTH=mas in $CONFIG_FILE again"
  fi
}

# --- once it runs

# The sign-in service answers (its health check reads its database). The
# check is on its internal listener, which is not published: asked from the
# homeserver's container (its image has no shell or curl of its own), as
# the account commands reach its admin API.
mas_health() {
  # (Its standard input is not the caller's: a password piped in for the
  # account commands is read after this.)
  compose exec -T synapse curl -fsS -m 5 -o /dev/null "http://mas:$MAS_ADMIN_API_PORT/health" >/dev/null 2>&1 </dev/null
}
mas_ready() { # <seconds>
  local i
  for ((i = 0; i < $1; i += 2)); do
    ! mas_health || return 0
    sleep 2
  done
  mas_health
}

# What the operator still has to do outside this stack for AUTH=mas.
mas_instructions() {
  cat <<EOF

Sign-in through the Matrix Authentication Service is on. To finish (details:
docs/authentication.md; the proxy entry: docs/reverse-proxy.md):

  1. DNS: $MAS_HOST must resolve to your public address, like your other
     names.

  2. Reverse proxy: one more host:
       https://$MAS_HOST  ->  $(proxy_target mas)
     The homeserver's entry stays as it is (https://$MATRIX_HOMESERVER_HOST ->
     $(proxy_target homeserver)): the stack itself hands the sign-in
     routes (/_matrix/client/*/login, /logout, /refresh) to the service.
EOF
  if [ -n "$OIDC_ISSUER" ]; then
    cat <<EOF

  3. At the sign-in provider ($OIDC_ISSUER), in the
     application for this server (client ID $OIDC_CLIENT_ID):
       redirect URI            $(mas_callback_url)
EOF
    [ "$OIDC_BACKCHANNEL_LOGOUT" = do_nothing ] || echo "       back-channel logout URI $(mas_backchannel_url)"
  fi
  cat <<EOF

Then check with: ./eigenmatrix doctor
EOF
}

status_mas() {
  if [ "$(auth_state_get mode)" != mas ]; then
    echo "sign-in service         AUTH=mas is set, but not applied yet: 'eigenmatrix up' (it says what stops it)"
    return 0
  fi
  echo "sign-in service         $(web_base mas)/.well-known/openid-configuration  ->  $(web_code mas /.well-known/openid-configuration); health check $(mas_health && echo ok || echo 'not ok')   (public: https://$MAS_HOST/)"
  echo "                        login route on the homeserver port  ->  $(mas_route_status)"
  [ -z "$OIDC_ISSUER" ] || echo "                        sign-in provider $OIDC_ISSUER$([ "$PASSWORDS" = true ] && echo ', and local passwords' || echo ' only')"
  if [ -n "$OIDC_ISSUER" ]; then
    echo "                        provider's redirect URI $(mas_callback_url)"
  fi
}

# Who answers the compatibility login route on the homeserver's port, as the
# reverse proxy reaches it (web_base): "the sign-in service" (MAS's login
# flows), "the homeserver" (Synapse's, which has none with MAS on), or the
# HTTP status.
mas_route_status() {
  local body code
  code="$(web_code homeserver /_matrix/client/v3/login)"
  body="$(web_curl homeserver /_matrix/client/v3/login -s -m 10 2>/dev/null || true)"
  case "$body" in
    *delegated_oidc_compatibility*) echo "the sign-in service" ;;
    *M_UNRECOGNIZED*) echo "the homeserver (not the sign-in service)" ;;
    *) echo "$code" ;;
  esac
}

# The "issuer" of an OpenID / OAuth metadata document on standard input
# (however it is laid out; '\/' as '/').
json_issuer() { tr -d '\n' | sed -n 's/.*"issuer"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's|\\/|/|g'; }

# check <label> <url> <expected issuer>, for metadata documents.
doctor_issuer() { # <id> <label> <url> <issuer expected>
  local id="$1" got; shift; got="$(curl -s -m 10 "$2" 2>/dev/null | json_issuer || true)"
  if [ "$got" = "$3" ]; then ck ok "$id" "$1"
  else ck FAIL "$id" "$1  ($2: issuer ${got:-not found}, expected $3)"; fi
}

doctor_mas() { # adds to cmd_doctor's ok/bad counters; uses its check()
  local hs="https://$MATRIX_HOMESERVER_HOST" mas="https://$MAS_HOST" body code
  CK_SECTION=sign-in
  echo
  echo "Checking sign-in through $mas from this machine:"
  if [ -z "$(compose ps -q --status running mas 2>/dev/null)" ]; then
    ck FAIL mas-running "the sign-in service is not running ('eigenmatrix up', then 'eigenmatrix logs mas')"
  elif ! mas_ready 2; then
    ck FAIL mas-running "the sign-in service runs but does not report healthy ('eigenmatrix logs mas')"
  else
    ck ok mas-running "the sign-in service runs and is healthy"
  fi
  doctor_issuer mas-metadata "sign-in service publishes its metadata" "$mas/.well-known/openid-configuration" "$mas/"
  doctor_issuer mas-auth-metadata "homeserver names it (auth metadata)"    "$hs/_matrix/client/v1/auth_metadata" "$mas/"
  body="$(curl -s -m 10 "$hs/_matrix/client/v3/login" 2>/dev/null || true)"
  if [[ $body == *delegated_oidc_compatibility* ]]; then
    ck ok mas-login-route "the login route on the homeserver's host reaches the sign-in service"
  else
    ck FAIL mas-login-route "the login route on the homeserver's host reaches the sign-in service  ($hs/_matrix/client/v3/login answered: $(printf '%s' "${body:-nothing}" | head -c 120))"
  fi
  # Without a token: the sign-in service says the token is missing; Synapse,
  # which has no such routes with it on, that it does not know the request.
  body="$(curl -s -m 10 -X POST -H 'Content-Type: application/json' -d '{}' "$hs/_matrix/client/v3/logout" 2>/dev/null || true)"
  code="$(curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{"refresh_token":"eigenmatrix-doctor-check"}' "$hs/_matrix/client/v3/refresh" 2>/dev/null || true)"
  if [[ $body == *M_MISSING_TOKEN* ]] && [ "$code" != 404 ] && [ -n "$code" ] && [ "$code" != 000 ]; then
    ck ok mas-session-routes "the logout and refresh routes reach it too"
  else
    ck FAIL mas-session-routes "the logout and refresh routes reach it too  (logout answered $(printf '%s' "${body:-nothing}" | head -c 80), refresh HTTP ${code:-000})"
  fi
  if [ -n "$OIDC_ISSUER" ]; then
    body="$(curl -s -m 10 "${OIDC_ISSUER%/}/.well-known/openid-configuration" 2>/dev/null || true)"
    code="$(printf '%s' "$body" | json_issuer)"
    if [ -z "$body" ]; then
      ck FAIL mas-provider "the sign-in provider answers  (${OIDC_ISSUER%/}/.well-known/openid-configuration: no answer)"
    elif [ "$code" = "$OIDC_ISSUER" ]; then
      ck ok mas-provider "the sign-in provider answers, and names itself $OIDC_ISSUER"
    else
      ck FAIL mas-provider "the sign-in provider answers, but its issuer is not exactly OIDC_ISSUER=$OIDC_ISSUER" \
        "(it says ${code:-nothing}; the sign-in service needs them the same, trailing slash included)"
    fi
    if oidc_secret_needed && [ ! -s "$(secret_file OIDC_CLIENT_SECRET)" ]; then
      ck FAIL mas-provider-secret "the provider's client secret is not set: eigenmatrix secrets set OIDC_CLIENT_SECRET"
    fi
    ck note mas-redirect-uri "the provider's application needs the redirect URI $(mas_callback_url)"
  fi
  [ "$(auth_state_get mode)" = mas ] || { ck FAIL mas-applied "AUTH=mas is set but not applied yet: 'eigenmatrix up'"; }
}

# ------------------------------------------------------------- sign-in ----
#
# 'eigenmatrix auth': who signs people in, through which provider, what to
# register at the provider, and whether passwords sign in. 'auth emergency
# on|off' opens and closes the way back in when the provider cannot be
# reached (auth_emergency_on, load_auth_config).

# The addresses to register at the provider, by layout.
oidc_callback_url() { if [ "$AUTH" = mas ]; then mas_callback_url; else synapse_oidc_callback_url; fi; }
oidc_backchannel_url() { if [ "$AUTH" = mas ]; then mas_backchannel_url; else synapse_oidc_backchannel_url; fi; }
# Whether the provider's back-channel logout is taken (OIDC_BACKCHANNEL_LOGOUT).
oidc_backchannel_on() { [ "$OIDC_BACKCHANNEL_LOGOUT" != do_nothing ]; }

AUTH_USAGE="usage: eigenmatrix auth [<command>]
  auth                    who signs people in, the provider and the addresses to register
                          there, and whether passwords sign in
  auth emergency on       let passwords sign in although PASSWORDS=false (the provider cannot
                          be reached); then: eigenmatrix user password <admin>
  auth emergency off      back to PASSWORDS=false; lists the sessions opened meanwhile
  auth issuer-moved [--yes]
                          OIDC_ISSUER is the same provider at a new address: keep the
                          accounts' links to it (AUTH=synapse)
See docs/authentication.md."

cmd_auth() {
  local sub="${1:-show}"; [ $# -eq 0 ] || shift
  case "$sub" in
    show|status) [ $# -eq 0 ] || die "$AUTH_USAGE"; check_tools; require_init may-be-locked; auth_show ;;
    emergency) [ $# -eq 1 ] || die "$AUTH_USAGE"
      case "$1" in on|off) auth_emergency "$1" ;; *) die "$AUTH_USAGE" ;; esac ;;
    issuer-moved) auth_issuer_moved "$@" ;;
    *) die "$AUTH_USAGE" ;;
  esac
}

# One line each, for 'auth', 'up' and 'doctor': what to know about the sign-in
# as it is set up.
element_x_note() { echo "Element X cannot sign in on this server: it does not use the homeserver's own single sign-on, and passwords are off (AUTH=synapse, PASSWORDS=false). It signs in through a provider only with AUTH=mas (docs/authentication.md)"; }
element_x_shut_out() { [ "$AUTH" != mas ] && [ "$PASSWORD_LOGIN" = false ]; }
oidc_insecure_note() { echo "OIDC_DISCOVERY=insecure: the provider's metadata is not checked (an http issuer, endpoints of any address); keep it for a provider on a private network you trust (docs/authentication.md#the-provider)"; }
oidc_subject_note() { echo "a link is the person's subject at the provider: the provider must never give a subject to a second person (no username or email subjects where names are reused; docs/authentication.md#linking-an-account)"; }

auth_show() {
  ! auth_emergency_on || { auth_emergency_note; echo; }
  if [ "$AUTH" = mas ]; then
    echo "sign-in             the sign-in service, https://$MAS_HOST/ (AUTH=mas)"
  else
    echo "sign-in             the homeserver itself, https://$MATRIX_HOMESERVER_HOST/ (AUTH=synapse)"
  fi
  if [ "$PASSWORD_LOGIN" = true ]; then
    echo "passwords           sign in$(! auth_emergency_on || echo ' (for now: emergency sign-in; PASSWORDS=false)')"
  else
    echo "passwords           do not sign in (PASSWORDS=false); the provider only"
  fi
  if [ -z "$OIDC_ISSUER" ]; then
    echo "sign-in provider    none (OIDC_ISSUER is not set)"
  else
    echo "sign-in provider    ${OIDC_NAME:+$OIDC_NAME, }$OIDC_ISSUER (client ID $OIDC_CLIENT_ID)"
    [ "$OIDC_DISCOVERY" != insecure ] || echo "  note              $(oidc_insecure_note)"
    echo "  redirect URI      $(oidc_callback_url)"
    if oidc_backchannel_on; then echo "  back-channel logout URI $(oidc_backchannel_url)"
    else echo "  back-channel logout off (OIDC_BACKCHANNEL_LOGOUT=do_nothing)"; fi
    echo "  register $(oidc_backchannel_on && echo both || echo it) at the provider, in the application for this server"
    if [ "$OIDC_SIGNUP" = anyone ]; then
      echo "  new accounts      anyone the provider admits gets one at their first sign-in (OIDC_SIGNUP=anyone)"
      [ "$AUTH" = mas ] || echo "                    a name taken here already gets a number: alice1, alice2, ... (a new account, not alice's)"
    elif [ "$REGISTRATION" = invite ] && [ "$AUTH" = mas ]; then
      echo "  new accounts      only with an invite code (OIDC_SIGNUP=existing, REGISTRATION=invite)"
    else
      echo "  new accounts      none: the provider signs in to accounts that exist (OIDC_SIGNUP=existing)$([ "$AUTH" != mas ] || echo '; an invite code still open makes one')"
    fi
    if [ "$OIDC_ON_CONFLICT" = fail ]; then
      echo "  existing accounts only those linked to it ('eigenmatrix user link'; OIDC_ON_CONFLICT=fail)"
    else
      echo "  existing accounts linked ones, and one of the same name at a first sign-in (OIDC_ON_CONFLICT=$OIDC_ON_CONFLICT)"
    fi
    echo "  subjects          $(oidc_subject_note)"
  fi
  echo "password sign-up    $([ "$REGISTRATION" = invite ] && [ "$PASSWORDS" = true ] && echo 'with an invite code (REGISTRATION=invite)' || echo 'none')"
  if [ "$PASSWORDS" = false ]; then
    if auth_emergency_on; then echo "emergency sign-in   on since $(date -u -d "@$(auth_emergency_since || echo 0)" '+%Y-%m-%d %H:%M') UTC; end it with 'eigenmatrix auth emergency off'"
    else echo "emergency sign-in   off ('eigenmatrix auth emergency on' if the provider cannot be reached)"; fi
  fi
  ! element_x_shut_out || echo "note                $(element_x_note)"
  return 0
}

# The sessions there are, as 'api sessions' lists them, or nothing when the
# homeserver cannot be asked.
auth_sessions() { # <since, ms>
  homeserver_ready 10 && { [ "$AUTH" != mas ] || mas_ready 10; } || return 0
  admin_token
  api sessions "$1" 2>/dev/null || true
}

auth_emergency() { # on|off
  check_tools; require_init
  local f; f="$(auth_emergency_file)"
  local who="the homeserver"; [ "$AUTH" != mas ] || who="the sign-in service"
  case "$1" in
    on)
      [ "$PASSWORDS" = false ] || die "PASSWORDS=true: passwords sign in already; there is nothing to open"
      local snap=""
      if [ -f "$f" ]; then
        info "emergency sign-in is on already; applying it again"
      else
        # The time, and (with AUTH=synapse, whose devices say not when they
        # were made) the sessions there are now, for 'off' to tell the new.
        # The marker is written once 'up' has applied it.
        snap="$(date +%s; [ "$AUTH" = mas ] || auth_sessions 0 | cut -f1,2)"
        info "emergency sign-in: $who lets passwords sign in again, as with PASSWORDS=true, until 'eigenmatrix auth emergency off'"
      fi
      PASSWORD_LOGIN=true
      cmd_up
      [ -z "$snap" ] || printf '%s\n' "$snap" | write_file "$f"
      echo
      echo "Emergency sign-in is on. While it is:"
      echo "  - every account that has a password signs in with it, people switched off at"
      echo "    the provider too: deactivate their accounts here (eigenmatrix user deactivate <name>)"
      if [ "$AUTH" != mas ] && [ -n "$SMTP_HOST" ]; then
        echo "  - a password can be reset by email again (the homeserver's API; the web client"
        echo "    shows no button for it)"
      fi
      echo "  - sessions opened with a password stay after 'auth emergency off'; 'off' lists them"
      echo "Next, give an admin a password and sign in with it:"
      echo "    eigenmatrix user password <name>"
      echo "When the provider works again: eigenmatrix auth emergency off"
      ;;
    off)
      if [ ! -f "$f" ]; then info "emergency sign-in is not on; nothing to do"; return 0; fi
      local since before now new
      since="$(auth_emergency_since || echo 0)"
      before="$(tail -n +2 "$f")"
      rm -f "$f"
      PASSWORD_LOGIN="$PASSWORDS"
      info "emergency sign-in ends: $who signs in through the provider only again (PASSWORDS=$PASSWORDS)"
      cmd_up
      [ "$PASSWORDS" = true ] || info "passwords set meanwhile are still stored but no longer sign in; nothing was removed"
      now="$(auth_sessions "$((since * 1000))")"
      if [ "$AUTH" = mas ]; then new="$now"
      else new="$(awk -F'\t' 'NR == FNR { seen[$1 "\t" $2] = 1; next } !(($1 "\t" $2) in seen)' <(printf '%s\n' "$before") <(printf '%s\n' "$now"))"; fi
      if [ -n "$new" ]; then
        echo
        echo "Sessions opened while emergency sign-in was on (they go on; nothing was ended):"
        printf '%s\n' "$new" | awk -F'\t' '{ printf "  %-40s %-34s %s\n", $1, $2, $3 }'
        echo "End every session of an account with: eigenmatrix user sign-out <name>"
      else
        info "no session was opened while emergency sign-in was on"
      fi
      ;;
  esac
}

# 'auth issuer-moved': the provider of the links is the same at a new
# OIDC_ISSUER; the record follows it (oidc_issuer_ok).
auth_issuer_moved() {
  local yes=0 a
  for a in "$@"; do case "$a" in --yes) yes=1 ;; *) die "$AUTH_USAGE" ;; esac; done
  check_tools; require_init
  [ "$AUTH" != mas ] || die "with AUTH=mas the sign-in service knows the provider by its issuer: a new OIDC_ISSUER is a new provider there, whose links are made anew (docs/authentication.md#the-provider)"
  [ -n "$OIDC_ISSUER" ] || die "OIDC_ISSUER is not set in $CONFIG_FILE"
  local rec; rec="$(oidc_issuer_recorded)"
  [ -n "$rec" ] && [ "$rec" != "$OIDC_ISSUER" ] || { info "the accounts' links belong to $OIDC_ISSUER already; nothing to do"; return 0; }
  echo "The accounts linked at $rec keep their links, now to $OIDC_ISSUER."
  echo "Only if it is the same provider, whose people keep their subjects: someone with another"
  echo "person's old subject there would sign in to that person's account."
  confirm "Type 'moved' to go on:" moved "$yes"
  oidc_issuer_record
  info "the links belong to $OIDC_ISSUER now; run 'eigenmatrix up' to apply it"
}

# How long emergency sign-in may stay on before 'doctor' fails.
AUTH_EMERGENCY_MAX=$((24 * 3600))

# With AUTH=mas and OIDC_SIGNUP=existing, the provider makes no account
# except with an invite code; codes made while REGISTRATION=invite stay
# open after it is closed. How many can still be used, or nothing when that
# does not apply or cannot be asked.
open_invite_codes() {
  [ "$AUTH" = mas ] && [ -n "$OIDC_ISSUER" ] && [ "$OIDC_SIGNUP" = existing ] && [ "$REGISTRATION" != invite ] || return 0
  [ "$(auth_state_get mode)" = mas ] || return 0
  homeserver_ready 5 && mas_ready 5 || return 0
  # (The sign-in service's admin API only, with eigenmatrix's client: read
  # from its file, as doctor opens no secret.)
  local out MAS_ADMIN_CLIENT_SECRET
  MAS_ADMIN_CLIENT_SECRET="$(cat "$(secret_file MAS_ADMIN_CLIENT_SECRET)" 2>/dev/null)" || return 0
  out="$(api_input | users_api invite-open 2>/dev/null)" || return 0
  printf '%s\n' "$out" | grep -c . || true
}
open_invite_note() { echo "$1 invite code(s) can still be used, and each makes an account at a first sign-in through the provider although REGISTRATION=$REGISTRATION: list them with 'eigenmatrix invite list', withdraw them with 'eigenmatrix invite revoke --all-unused'"; }
doctor_auth_invites() {
  local n; n="$(open_invite_codes)"
  [ -z "$n" ] || [ "$n" = 0 ] || ck hint auth-invite-codes-open "$(open_invite_note "$n")"
}

# Accounts of people with neither a password nor a link to the provider
# (AUTH=synapse): nobody signs in to them, and their owners, if signed in,
# cannot confirm what asks for it (removing a device, resetting
# cross-signing).
synapse_unreachable_accounts() {
  db_psql -tAc "SELECT name FROM users u WHERE password_hash IS NULL AND appservice_id IS NULL AND deactivated = 0
    AND (user_type IS NULL OR user_type NOT IN ('support', 'bot')) AND name <> $(sql_str "@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME")
    AND NOT EXISTS (SELECT 1 FROM user_external_ids e WHERE e.user_id = u.name AND e.auth_provider = $(sql_str "$OIDC_IDP_ID"))
    ORDER BY name" 2>/dev/null
}
doctor_auth_unreachable() {
  local names
  names="$(synapse_unreachable_accounts | paste -sd ' ' -)" || return 0
  [ -z "$names" ] || ck hint auth-accounts-unreachable "accounts with neither a password nor a link to the provider (nobody signs in to them, nor can confirm removing a device or resetting cross-signing): $names; link them with 'eigenmatrix user link'"
}

doctor_auth() { # adds to cmd_doctor's ok/bad counters
  CK_SECTION=sign-in
  if auth_emergency_on; then
    local since age when
    since="$(auth_emergency_since || echo 0)"; age=$(( $(date +%s) - since ))
    when="$(date -u -d "@$since" '+%Y-%m-%d %H:%M') UTC"
    if [ "$age" -gt "$AUTH_EMERGENCY_MAX" ]; then
      ck FAIL auth-emergency "emergency sign-in has been on for more than 24 hours (since $when): passwords sign in although PASSWORDS=false; end it with 'eigenmatrix auth emergency off'"
    else
      ck hint auth-emergency "emergency sign-in is on (since $when): passwords sign in although PASSWORDS=false; end it with 'eigenmatrix auth emergency off'"
    fi
  fi
  ! element_x_shut_out || ck hint auth-element-x "$(element_x_note)"
  [ -z "$OIDC_ISSUER" ] || [ "$OIDC_DISCOVERY" != insecure ] || ck note auth-discovery-insecure "$(oidc_insecure_note)"
  doctor_auth_invites
  hs_is_synapse || return 0
  [ "$AUTH" != mas ] && [ -n "$OIDC_ISSUER" ] || return 0
  initialised || return 0
  doctor_auth_unreachable
  # As the homeserver reaches the provider: from its container, with its
  # authorities (EXTRA_CA_FILE).
  local disc="${OIDC_ISSUER%/}/.well-known/openid-configuration" got
  echo
  echo "Checking the sign-in provider $OIDC_ISSUER from the homeserver's container:"
  if [ -z "$(compose ps -q --status running synapse 2>/dev/null)" ]; then
    ck FAIL auth-provider "the homeserver is not running, so this cannot be checked ('eigenmatrix up')"; return 0
  fi
  got="$(compose exec -T synapse python -c 'import sys, json, urllib.request
try:
    print("issuer\t" + str(json.load(urllib.request.urlopen(sys.argv[1], timeout=10)).get("issuer", "")))
except Exception as e:
    print("error\t" + str(e).replace("\n", " "))' "$disc" 2>/dev/null || true)"
  case "$got" in
    issuer$'\t'"$OIDC_ISSUER")
      ck ok auth-provider "the provider answers, and names itself $OIDC_ISSUER" ;;
    issuer$'\t'*)
      ck FAIL auth-provider "the provider answers, but its issuer is not exactly OIDC_ISSUER=$OIDC_ISSUER" \
        "(it says ${got#*$'\t'}; the homeserver needs them the same, trailing slash included)" ;;
    *)
      ck FAIL auth-provider "the provider answers  ($disc: ${got#*$'\t'}$([ -n "$EXTRA_CA_FILE" ] || echo '; a provider with a certificate of your own authority needs EXTRA_CA_FILE'))" ;;
  esac
  if oidc_secret_needed && [ ! -s "$(secret_file OIDC_CLIENT_SECRET)" ]; then
    ck FAIL auth-provider-secret "the provider's client secret is not set: eigenmatrix secrets set OIDC_CLIENT_SECRET"
  fi
  if oidc_backchannel_on; then
    ck note auth-redirect-uri "the provider's application needs the redirect URI $(synapse_oidc_callback_url)" \
      "and the back-channel logout URI $(synapse_oidc_backchannel_url)"
  else
    ck note auth-redirect-uri "the provider's application needs the redirect URI $(synapse_oidc_callback_url)"
  fi
}

# 'eigenmatrix mas ...': the sign-in service's own commands.
MAS_USAGE="usage: eigenmatrix mas [<command>]
  mas                     how this server signs people in, and where a move stands
  mas check               whether a server on Synapse's own sign-in can move to the
                          sign-in service; changes nothing
  mas migrate [--dry-run] [--no-backup]
                          move it there and set AUTH=mas (a backup first)
  mas revert              back to Synapse's own sign-in, while the service is unused
See docs/authentication.md."
cmd_mas() {
  local sub="${1:-show}"; [ $# -eq 0 ] || shift
  case "$sub" in
    show|status) [ $# -eq 0 ] || die "$MAS_USAGE"; mas_show ;;
    check)   [ $# -eq 0 ] || die "$MAS_USAGE"; mas_check ;;
    migrate) mas_migrate "$@" ;;
    revert)  [ $# -eq 0 ] || die "$MAS_USAGE"; mas_revert ;;
    -h|--help|help) echo "$MAS_USAGE" ;;
    *) die "$MAS_USAGE" ;;
  esac
}

# --- moving an existing server to the sign-in service, and back
#
# 'eigenmatrix mas migrate' moves a server that has run on Synapse's own
# sign-in (its accounts in Synapse's database) to the sign-in service, with
# the service's own tool for it, syn2mas: the accounts with their password
# hashes, admin and lock states, e-mail addresses, devices and every access
# token, so people stay signed in and their passwords keep working. It sets
# AUTH=mas in config.env itself (config_put), once the accounts are in the
# service, so that config.env and the data cannot disagree. 'mas check'
# does everything up to the move, changing nothing (syn2mas's own check, into
# a scratch database); 'mas migrate --dry-run' runs the whole copy into a
# scratch database and throws it away. 'mas revert' goes back, as long as
# the service has not been used since. Not carried over: Synapse's invite
# codes (the service has its own), and nothing of the bridges' accounts
# (they stay Synapse's, as they must). A server that starts on AUTH=mas has
# nothing to move and is never asked to.
#
# The order (the service's own migration guide), each step safe to
# repeat:
#   1. checks ('mas check'); anything wrong stops here, before any change.
#   2. a backup, as 'update' takes one (unless --no-backup): the way back
#      once the service has been used.
#   3. auth.state 'migration started': from here whatever is in the
#      service's database is eigenmatrix's, from this attempt, and is thrown
#      away by the next one. The service's secrets, its config
#      (DATA_DIR/mas) and its database are made (one left by an earlier
#      attempt is emptied); eigenmatrix's own admin token is made sure of (one
#      that is an admin's keeps its admin rights through the move, a new
#      sign-in afterwards would not).
#   4. Synapse stops (the rest keeps running): nobody can sign in, sign out
#      or change a password while the accounts are copied.
#   5. syn2mas migrate, with the service itself not running. If it fails,
#      Synapse starts again as it was: the old server, nothing lost.
#   6. the copy is checked (as many accounts as Synapse has), its
#      fingerprint is kept (DATA_DIR/mas/migration.fingerprint), and
#      auth.state says 'migrated' (the marker mas_require_migrated lets
#      AUTH=mas through with) and 'migration moved'.
#   7. AUTH=mas into config.env, then 'up': Synapse with the service, the
#      service, and edge's sign-in routes on the homeserver's port
#      (auth_check records 'mode mas' there).
#   8. the result is checked; 'migration done'.
# What each state means, and what puts it right:
#   no 'migration'           nothing began: the server is on Synapse's own
#                            sign-in.
#   started, no 'migrated'   Synapse is the truth; the service's database is
#                            a copy in the making. 'up' (AUTH=synapse) runs
#                            the old server; 'mas migrate' starts again.
#   'migrated', no 'mode mas', AUTH=synapse
#                            after step 6: the copy is complete and Synapse
#                            has not run since. 'mas migrate' goes on with
#                            step 7, 'mas revert' drops the copy; 'up' runs
#                            the old server, and auth_check then sets the
#                            copy aside (back to 'started'), as it is out
#                            of date from that moment.
#   'migrated', AUTH=mas     from step 7: 'up' or 'mas migrate' finishes it.
#   'mode mas'               on the service.
# So at any moment either the old server runs (or 'up' starts it as it
# was), or the state names the command that finishes; never both modes
# half set up.
#
# Going back ('mas revert') is safe exactly while what the service holds is
# what syn2mas put there: Synapse's database, which syn2mas never writes, has
# everything then. The service and Synapse are stopped, and the service's
# database is compared with the fingerprint, table by table, row by row
# (mas_fingerprint): an account, password, sign-in, session, token, invite
# code, e-mail address or provider link made, changed or ended since shows,
# and the revert is refused, pointing to the backup of step 2. Left out of
# the comparison, as they change with use alone and nothing is lost with
# them: when and from where a session was last active and when a token was
# first used, the service's job queue, its copy of the provider settings
# (from config.env), and eigenmatrix's own internal account and its sessions.

MAS_SCRATCH_NAME=.mas-scratch                  # in SECRETS_DIR (in memory, when the secrets are kept encrypted)
MAS_FINGERPRINT_NAME=mas/migration.fingerprint # under DATA_DIR
MAS_MIGRATING=""                               # set while the service is prepared for a move (render_mas)
MAS_CHECK_DB_MADE=0
MAS_TRIAL_IN_SERVICE=0

utc_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

auth_state_del() { # <key>...
  local f k content; f="$(auth_state_file)"
  [ -f "$f" ] || return 0
  content="$(cat "$f")"
  for k in "$@"; do content="$(grep -v "^$k " <<<"$content" || true)"; done
  printf '%s\n' "$content" | sed '/^$/d' | write_file "$f"
}

# The step a move is at (see above): started, moved, done or reverting.
mas_phase() { local v; v="$(auth_state_get migration)"; echo "${v%% *}"; }
mas_phase_put() { auth_state_put migration "$1 $(utc_now)"; }

# Whether the service takes Synapse's password hashes (render_mas).
mas_synapse_passwords() { [ -n "$MAS_MIGRATING" ] || [ -n "$(auth_state_get migrated)" ]; }

# The settings as AUTH=mas reads them, in this process only (config.env may
# say synapse still).
mas_assume() {
  AUTH=mas; MAS_IMAGE="$SET_MAS_IMAGE"; MAS_VERSION="$SET_MAS_VERSION"
  load_mas_config
  load_auth_config
}

version_at_least() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]; } # <version> <minimum>

# Lines of the checks' report.
MAS_PF_BAD=0; MAS_PF_WARN=0
pf_ok()   { echo "  ok    $1"; [ $# -lt 2 ] || printf '        %s\n' "${@:2}"; }
pf_warn() { echo "  warn  $1"; [ $# -lt 2 ] || printf '        %s\n' "${@:2}"; MAS_PF_WARN=$((MAS_PF_WARN + 1)); }
pf_fail() { echo "  FAIL  $1"; [ $# -lt 2 ] || printf '        %s\n' "${@:2}"; MAS_PF_BAD=$((MAS_PF_BAD + 1)); }
pf_note() { echo "  note  $1"; [ $# -lt 2 ] || printf '        %s\n' "${@:2}"; }

# psql on one of the server's databases: one row per line, fields separated
# by a space.
mas_db_sql() { db_run psql -d "$1" -v ON_ERROR_STOP=1 -tA -F ' ' -c "$2"; } # <database> <sql>

# The accounts in the service's database <database>; -1 before it has tables.
mas_db_users() {
  local n
  # (Two queries: a missing table fails a query that names it, CASE or not.)
  n="$(mas_db_sql "$1" "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename = 'users'" 2>/dev/null)" || return 1
  [ "${n//[!0-9]/}" = 1 ] || { echo -1; return 0; }
  n="$(mas_db_sql "$1" "SELECT count(*) FROM public.users" 2>/dev/null)" || return 1
  n="${n//[!0-9]/}"; [ -n "$n" ] || return 1
  echo "$n"
}

mas_may_create_db() {
  [ "$DATABASE" = bundled ] && return 0
  [ -n "$DB_ADMIN_USER" ] || return 1
  # (What db_have reads, kept for the rest of the run; a server it cannot
  # read makes nothing.)
  [ -n "$DB_HAVE" ] || DB_HAVE="$(db_have >/dev/null 2>&1 && printf '%s' "$DB_HAVE")" || DB_HAVE=""
  db_has super || db_has maker
}

MC_USERS=""; MC_TOKENS=""; MC_INVITES=""; MM_USERS=""; MM_TOKENS=""
# From Synapse's database: MC_USERS, the accounts that move (all but the
# application services'); MC_TOKENS, their access tokens that move (those of
# active accounts, as syn2mas takes them); MC_INVITES, the invite codes that
# can still be used.
mas_synapse_counts() {
  local row
  row="$(db_psql -v ON_ERROR_STOP=1 -tA -F ' ' -c "SELECT
      (SELECT count(*) FROM users WHERE appservice_id IS NULL),
      (SELECT count(*) FROM access_tokens a JOIN users u ON u.name = a.user_id
        WHERE u.appservice_id IS NULL AND u.deactivated = 0 AND u.is_guest = 0 AND a.puppets_user_id IS NULL
          AND (a.device_id IS NULL OR EXISTS (SELECT 1 FROM devices d WHERE d.user_id = a.user_id AND d.device_id = a.device_id))),
      (SELECT count(*) FROM registration_tokens
        WHERE (uses_allowed IS NULL OR pending + completed < uses_allowed)
          AND (expiry_time IS NULL OR expiry_time > (extract(epoch FROM now()) * 1000)::bigint))" 2>/dev/null)" || return 1
  read -r MC_USERS MC_TOKENS MC_INVITES <<<"$row"
  [[ "$MC_USERS $MC_TOKENS $MC_INVITES" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]]
}

# From the service's database <database>: MM_USERS and MM_TOKENS (the
# access tokens of the older clients' sessions, syn2mas's copies among them).
mas_counts() {
  local row
  row="$(mas_db_sql "$1" "SELECT (SELECT count(*) FROM public.users), (SELECT count(*) FROM public.compat_access_tokens)" 2>/dev/null)" || return 1
  read -r MM_USERS MM_TOKENS <<<"$row"
  [[ "$MM_USERS $MM_TOKENS" =~ ^[0-9]+\ [0-9]+$ ]]
}

# The fingerprint of the service's database <database>: "<table> <rows>
# <digest of every row>", one line per table of its schema, whatever tables
# its version has. Left out (see above): the columns last_active_at,
# last_active_ip and first_used_at; the tables of its migrations and job
# queue, and of the provider settings it copies from its config at every
# start; the clients from its config; and the rows of eigenmatrix's internal
# account: the account, its sessions and their tokens.
MAS_FP_VOLATILE="'last_active_at', 'last_active_ip', 'first_used_at'"
MAS_FP_SKIP="'_sqlx_migrations', 'queue_jobs', 'queue_workers', 'queue_leader', 'queue_schedules', 'upstream_oauth_providers'"
mas_fingerprint() {
  local lp="$EIGENMATRIX_ADMIN_USER" adm statics
  [[ $lp =~ ^[a-z0-9._=/+-]+$ ]] || die "EIGENMATRIX_ADMIN_USER=$lp is not a plain user name"
  # Inside the generated queries' text, so with doubled quotes.
  adm="(SELECT x.user_id FROM public.users x WHERE x.username = ''$lp'')"
  statics="(SELECT c.oauth2_client_id FROM public.oauth2_clients c WHERE c.is_static)"
  db_run psql -d "$1" -v ON_ERROR_STOP=1 -tA -F ' ' <<SQL
WITH tabs AS (
  SELECT c.table_name,
         string_agg(format('t.%I', c.column_name), ', ' ORDER BY c.ordinal_position)
           FILTER (WHERE c.column_name NOT IN ($MAS_FP_VOLATILE)) AS cols,
         bool_or(c.column_name = 'user_id') AS has_user,
         bool_or(c.column_name = 'actor_user_id') AS has_actor,
         bool_or(c.column_name = 'compat_session_id') AS has_compat,
         bool_or(c.column_name = 'oauth2_session_id') AS has_oauth2,
         bool_or(c.column_name = 'personal_session_id') AS has_personal
    FROM information_schema.columns c
    JOIN information_schema.tables b
      ON b.table_schema = c.table_schema AND b.table_name = c.table_name AND b.table_type = 'BASE TABLE'
   WHERE c.table_schema = 'public' AND c.table_name NOT IN ($MAS_FP_SKIP) AND c.table_name NOT LIKE 'syn2mas%'
   GROUP BY c.table_name
)
SELECT format('SELECT %L, count(*), md5(coalesce(string_agg(h, %L ORDER BY h), %L)) FROM (SELECT md5(ROW(%s)::text) AS h FROM public.%I t WHERE %s) s',
              table_name, '', '', cols, table_name,
              concat_ws(' AND ', 'true',
                CASE WHEN has_user THEN 't.user_id IS DISTINCT FROM $adm' END,
                CASE WHEN has_actor THEN 't.actor_user_id IS DISTINCT FROM $adm' END,
                CASE WHEN table_name = 'oauth2_sessions' THEN 'NOT (t.user_id IS NULL AND t.oauth2_client_id IN $statics)' END,
                CASE WHEN table_name = 'oauth2_clients' THEN 'NOT t.is_static' END,
                CASE WHEN has_compat AND table_name <> 'compat_sessions' THEN 'NOT EXISTS (SELECT 1 FROM public.compat_sessions x WHERE x.compat_session_id = t.compat_session_id AND x.user_id = $adm)' END,
                CASE WHEN has_oauth2 AND table_name <> 'oauth2_sessions' THEN 'NOT EXISTS (SELECT 1 FROM public.oauth2_sessions x WHERE x.oauth2_session_id = t.oauth2_session_id AND (x.user_id = $adm OR (x.user_id IS NULL AND x.oauth2_client_id IN $statics)))' END,
                CASE WHEN has_personal AND table_name <> 'personal_sessions' THEN 'NOT EXISTS (SELECT 1 FROM public.personal_sessions x WHERE x.personal_session_id = t.personal_session_id AND x.actor_user_id = $adm)' END))
  FROM tabs ORDER BY table_name
\gexec
SQL
}

# The tables of the service's database that differ from the copy syn2mas
# made (its fingerprint), one per line; fails if either cannot be read.
mas_used_tables() {
  local f="$DATA_DIR/$MAS_FINGERPRINT_NAME" now
  [ -s "$f" ] || return 1
  now="$(mas_fingerprint "$MAS_DB")" && [ -n "$now" ] || return 1
  { diff <(cat "$f") <(printf '%s\n' "$now") || true; } | sed -n 's/^[<>] \([^ ]*\) .*/\1/p' | sort -u
}

# What a table of the service's holds, in words.
mas_table_meaning() {
  case "$1" in
    users) echo "accounts (made, locked, deactivated, admin rights)" ;;
    user_passwords) echo "passwords (set, changed, or rehashed at a sign-in)" ;;
    compat_*) echo "sign-ins and sign-outs of apps using the older login" ;;
    oauth2_*) echo "sign-ins of apps using the sign-in service directly" ;;
    user_session*) echo "sign-ins on the sign-in service's own pages" ;;
    user_registration*) echo "invite codes and sign-ups" ;;
    upstream_oauth_*) echo "links to accounts at the sign-in provider" ;;
    user_email*) echo "e-mail addresses" ;;
    personal_*) echo "personal access tokens" ;;
    user_recovery*) echo "account recovery" ;;
    *) echo "$1" ;;
  esac
}

mas_scratch() { echo "$SECRETS_DIR/$MAS_SCRATCH_NAME"; }
mas_scratch_remove() { [ -z "$SECRETS_DIR" ] || rm -rf -- "${SECRETS_DIR:?}/$MAS_SCRATCH_NAME"; }

# The scratch folder of a move or a check (in the secrets folder, which is in
# memory when the secrets are kept encrypted): a copy of the homeserver's
# configuration as it runs now, for syn2mas, which reads the database from it.
MAS_HS_COPY=""; MAS_PGPASS=""; MAS_CA=""; MAS_DBCA=""
mas_scratch_prepare() {
  local root hs; root="$(mas_scratch)"
  mas_scratch_remove
  ensure_dir "$root"
  svc_read "$DATA_DIR/synapse/homeserver.yaml" hs || die "the homeserver's configuration ($DATA_DIR/synapse/homeserver.yaml) is missing; run 'eigenmatrix up' first"
  printf '%s\n' "$hs" | write_file "$root/homeserver.yaml"
  MAS_HS_COPY="$root/homeserver.yaml"; MAS_PGPASS="$SECRETS_DIR/synapse.pgpass"
  # (The homeserver's list of authorities, with EXTRA_CA_FILE: syn2mas reaches
  # its database as it does, and the service its own, with TLS.)
  MAS_CA=""; [ -z "$EXTRA_CA_FILE" ] || MAS_CA="$(extra_ca_bundle synapse)"
  MAS_DBCA=""; ! db_ssl_ca_staged || MAS_DBCA="$(extra_ca_bundle database)"
}

# What a check or a move leaves behind on its way out: the scratch folder,
# and the scratch database if it made one.
mas_cleanup() {
  mas_scratch_remove
  if [ "$MAS_CHECK_DB_MADE" = 1 ]; then
    mas_check_db_drop 2>/dev/null || warn "could not drop the scratch database $(db_of check)$([ "$DATABASE" != bundled ] || echo ' and its role'); drop it yourself"
    MAS_CHECK_DB_MADE=0
  fi
  # A trial in the service's own database: what it made there goes again
  # (its role owns it all), so that the database is empty, as it was.
  if [ "$MAS_TRIAL_IN_SERVICE" = 1 ]; then
    # (Only a role and database that carry this server's marker, in the
    # same transaction.)
    db_run --as "$(role_of mas)" psql -d "$MAS_DB" -v ON_ERROR_STOP=1 -q -1 -c "SET client_min_messages = warning" \
      -c "DO \$m\$ BEGIN IF shobj_description((SELECT oid FROM pg_roles WHERE rolname = current_user), 'pg_authid') IS DISTINCT FROM $(sql_str "$(db_mark)")
            OR shobj_description((SELECT oid FROM pg_database WHERE datname = current_database()), 'pg_database') IS DISTINCT FROM $(sql_str "$(db_mark)")
          THEN RAISE EXCEPTION 'not marked as this server''s'; END IF; END \$m\$" \
      -c "DROP OWNED BY CURRENT_USER" >/dev/null 2>&1 \
      || warn "could not empty the sign-in service's database $MAS_DB after the trial; empty it yourself (DROP OWNED BY CURRENT_USER, there, as its role $(role_of mas))"
    MAS_TRIAL_IN_SERVICE=0
  fi
}

# The scratch database of 'mas check' and '--dry-run', with its role, of the
# same name, dropped if it is there.
mas_check_db_drop() {
  local db; db="$(db_of check)"
  db_admin -c "SET client_min_messages = warning" -c "DROP DATABASE IF EXISTS $(sql_ident "$db")" >/dev/null || return 1
  db_admin -c "SET client_min_messages = warning" -c "DROP ROLE IF EXISTS $(sql_ident "$db")" >/dev/null || return 1
  [ "$DATABASE" = bundled ] || { db_known_put del r "$db"; db_known_put del d "$db"; db_known_del_holders "$db"; }
  DB_HAVE=""
}

# mas-cli in a container of its own, on the stack's network, as RUN_UID,
# with the service's config <config> and its secrets (mas_secrets, as
# SECRETS_DIR names them now), the homeserver's configuration and its
# database password file: syn2mas takes the database from homeserver.yaml
# but not its passfile, so libpq's PGPASSFILE names it. The service itself is
# not running (it is not in the compose file before the switch).
mas_oneoff() { # <config file> <mas-cli arguments>...
  local cfg="$1" name f mounts=() net="${COMPOSE_PROJECT}_default"; shift
  docker network inspect "$net" >/dev/null 2>&1 || die "the stack's network $net is missing; start the server with 'eigenmatrix up' first"
  while read -r name f; do mounts+=(-v "$f:/run/secrets/$name:ro"); done < <(mas_secrets)
  [ -z "$MAS_CA" ] || [ ! -f "$MAS_CA" ] || mounts+=(-v "$MAS_CA:$EXTRA_CA_TARGET:ro" -e "SSL_CERT_FILE=$EXTRA_CA_TARGET")
  [ -z "$MAS_DBCA" ] || mounts+=(-v "$MAS_DBCA:$DB_CA_TARGET:ro")
  # syn2mas reaches the homeserver's database with the settings of its
  # homeserver.yaml but for TLS, which it takes from the environment only
  # (sqlx's PGSSLMODE and PGSSLROOTCERT; its default would be prefer): the
  # same as every other client. (Its own database: its config's ssl_mode.)
  mounts+=(-e "PGSSLMODE=$DB_SSLMODE")
  ! db_tls_verifies || mounts+=(-e "PGSSLROOTCERT=$(db_ca_path synapse)")
  oneoff "$MAS_IMAGE" --name "$COMPOSE_PROJECT-syn2mas-$$" --network "$net" --user "$RUN_UID:$RUN_GID" \
    -e MAS_CONFIG=/etc/mas/config.yaml -e PGPASSFILE=/run/secrets/synapse_pgpass \
    -v "$cfg:/etc/mas/config.yaml:ro" -v "$MAS_HS_COPY:/synapse/homeserver.yaml:ro" \
    -v "$MAS_PGPASS:/run/secrets/synapse_pgpass:ro" "${mounts[@]}" \
    -- "$@" --synapse-config /synapse/homeserver.yaml
}

# syn2mas's report: its errors and warnings (or, if it stopped otherwise,
# the end of its output), indented.
mas_syn2mas_report() { # <output>
  local r
  r="$(sed -n '/^===== /,$p' <<<"$1" | sed '/^[[:space:]]*$/d')"
  [ -n "$r" ] || r="$(tail -n 12 <<<"$1")"
  sed 's/^/        | /' <<<"$r"
}

# syn2mas check, or a trial of the whole copy (migrate --dry-run, which
# deletes what it copied at the end), into a scratch database with a
# throwaway config of the service (the real settings; keys of its own): the
# real service, its database and its secrets are not touched. Needs the
# settings for AUTH=mas (mas_assume) and the scratch folder. Sets
# MAS_RUN_RC (syn2mas's exit code: 0, 11 for warnings only, 10 for errors)
# and MAS_RUN_OUT.
mas_trial() { # <check|dry-run>
  local db root upstream="" pw n
  db="$(db_of check)"
  root="$(mas_scratch)"
  if mas_may_create_db; then
    # (A scratch role or database of that name that is not this server's
    # stays as it is: db_marks_check.)
    db_marks_check "$db"
    mas_check_db_drop || die "could not drop the scratch database $db on $DB_HOST, left by an earlier trial"
    # With a role of its own, as the service's database has: the trial
    # runs as the service will.
    pw="$(rand)"
    DB_EXTRA_ROLE="$db"; DB_EXTRA_PASSWORD="$pw"
    db_owned_make "$db" "$db" "$pw" "the trial of the move"
    MAS_CHECK_DB_MADE=1
  else
    # Not allowed to make one: in the service's own database, if it is there
    # and empty (syn2mas leaves it so; only its tables are made).
    pw="$(db_password_of mas)"
    # (Only in one that is this server's, as db_roles_read / db_role_trouble
    # find it: the trial empties it afterwards, DROP OWNED, mas_cleanup.)
    db_roles_read mas
    local t
    ! t="$(db_role_unreachable 0)" || die "cannot connect to the database server $DB_HOST:$DB_PORT (DB_SSLMODE=$DB_SSLMODE): $t"
    t="$(db_role_trouble 0 "$MAS_DB")"
    if [ -n "$t" ]; then
      case "$t" in
        *"not taken it"*|*"may act as it"*|*"is a member of"*)
          die "$(db_nobody_creates) on $DB_HOST, and the sign-in service's database $MAS_DB is not ready for the trial:
  $MAS_DB, the role of the sign-in service: $t" ;;
        *)
          die "$(db_nobody_creates) on $DB_HOST, and the sign-in service's database $MAS_DB is not ready for the trial:
  $MAS_DB, the role of the sign-in service: $t
Make them there (the trial then runs in it and leaves it empty), then run 'eigenmatrix db adopt':
$(db_part_sql verifiers mas)" ;;
      esac
    fi
    n="$(mas_db_users "$MAS_DB")" || die "$(db_nobody_creates) on $DB_HOST, and the sign-in service's database $MAS_DB cannot be read with its role's password ($(part_password_file mas)). Make them there (the trial then runs in it and leaves it empty):
$(db_part_sql verifiers mas)"
    [ "$n" -le 0 ] || die "$(db_nobody_creates) on $DB_HOST, and the sign-in service's database $MAS_DB is not empty, so there is nowhere to try the move"
    db="$MAS_DB"; MAS_TRIAL_IN_SERVICE=1
  fi
  ! oidc_secret_needed || upstream="$(secret_file OIDC_CLIENT_SECRET)"
  # In a subshell of its own, so that the scratch places replace the real
  # ones there only; its output in the scratch folder.
  set +e
  (
    set -e
    MAS_MIGRATING=1; MAS_DB="$db"
    DATA_DIR="$root/data"; SECRETS_DIR="$root/secrets"
    ensure_dir "$DATA_DIR" "$SECRETS_DIR"
    add_secret MAS_ENCRYPTION_SECRET "$(rand)" bare
    add_secret MAS_SHARED_SECRET "$(rand)"
    printf '%s\n' "$pw" | write_file "$SECRETS_DIR/mas_db_password"
    if [ -n "$upstream" ]; then
      if [ -s "$upstream" ]; then write_file "$(secret_file OIDC_CLIENT_SECRET)" < "$upstream"
      else echo "not set yet" | write_file "$(secret_file OIDC_CLIENT_SECRET)"; fi
    fi
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null | write_file "$SECRETS_DIR/$MAS_SIGNING_KEY"
    render_mas >/dev/null
    if [ "$1" = check ]; then mas_oneoff "$DATA_DIR/mas/config.yaml" syn2mas check
    else mas_oneoff "$DATA_DIR/mas/config.yaml" syn2mas migrate --dry-run; fi
  ) > "$root/trial.log" 2>&1
  MAS_RUN_RC=$?
  set -e
  MAS_RUN_OUT="$(cat "$root/trial.log" 2>/dev/null)"
  mas_cleanup
}

# Whether the image of a bridge (or the webhook service) registers its users
# with inhibit_login, which the homeserver requires under the sign-in
# service (its users must not get access tokens; otherwise it answers
# M_APPSERVICE_LOGIN_UNSUPPORTED). The mautrix bridges do from mautrix-go
# v0.10.2 and mautrix-python v0.11.3 on (both of November 2021); the
# webhook service's bot SDK does where its code says so. Prints what was
# found, or nothing.
mas_framework() { # <image>: "go <version>", "python <version>" or nothing
  oneoff "$1" --network none --entrypoint sh -- -c '
    for f in /usr/bin/mautrix-* /usr/local/bin/mautrix-*; do
      [ -f "$f" ] || continue
      v="$(grep -ao "maunium.net/go/mautrix[[:space:]]v[0-9][^[:space:]]*" "$f" | head -n 1)"
      [ -z "$v" ] || { echo "$v" | sed "s/.*[[:space:]]v/go /"; exit 0; }
    done
    v="$(python3 -c "import mautrix; print(mautrix.__version__)" 2>/dev/null)" && [ -n "$v" ] && echo "python $v"
    exit 0' 2>/dev/null | head -n 1 || true
}
mas_hookshot_ok() { # <image>: every copy of its bot SDK registers with inhibit_login
  [ "$(oneoff "$1" --network none --entrypoint sh -- -c '
    n=0; for f in $(find / -path /proc -prune -o -name Intent.js -path "*bot-sdk*/appservice/*" -print 2>/dev/null); do
      grep -q inhibit_login "$f" || { echo no; exit 0; }; n=$((n + 1))
    done; [ "$n" -gt 0 ] && echo yes || echo no' 2>/dev/null)" = yes ]
}

mas_check_integrations() {
  local name img fw unknown=() erc
  for name in $BRIDGES; do
    if [ "$name" = email ]; then
      pf_fail "Postmoogle (BRIDGE_EMAIL=true) uses password login and is not supported with AUTH=mas" \
        "Disable BRIDGE_EMAIL in $INTEGRATIONS_FILE and run 'eigenmatrix up' before moving to AUTH=mas."
      continue
    fi
    if [ "$name" = irc ]; then
      pf_ok "bridge irc (Heisenbridge) is stateless on Matrix with no MSC4190 encryption config"
      continue
    fi
    img="$(bridge_image "$name")"
    fw=""; ! docker image inspect "$img" >/dev/null 2>&1 || fw="$(mas_framework "$img")"
    case "$fw" in
      go\ *) if version_at_least "${fw#go }" 0.10.2; then pf_ok "bridge $name registers its users as the sign-in service requires (mautrix-go ${fw#go })"
             else unknown+=("$name ($fw)"); fi ;;
      python\ *) if version_at_least "${fw#python }" 0.11.3; then pf_ok "bridge $name registers its users as the sign-in service requires (mautrix-python ${fw#python })"
                 else unknown+=("$name ($fw)"); fi ;;
      *) unknown+=("$name${fw:+ ($fw)}") ;;
    esac
    erc=0
    SVC_SOFT=1 bridge_config_encryption_state "$name" || erc=$?
    case "$erc" in
      0)
        if [ "$BRIDGE_CFG_ENC_ALLOW" = true ] && [ "$BRIDGE_CFG_ENC_MSC4190" != true ]; then
          if bridge_encryption_can "$name"; then
            pf_fail "bridge $name has encryption enabled (allow: true) without msc4190: true" \
              "Under the sign-in service (AUTH=mas) encrypted bridges need MSC4190 to manage their bot device." \
              "Set BRIDGE_${name^^}_ENCRYPTION=on (or BRIDGE_ENCRYPTION=on) in $INTEGRATIONS_FILE and run 'eigenmatrix up' before moving (docs/bridges/README.md#encryption)."
          else
            pf_fail "bridge $name has encryption enabled (allow: true) without msc4190: true" \
              "Bridge $name does not support MSC4190 and cannot use encryption under the sign-in service (AUTH=mas)." \
              "Turn off encryption on $name before moving to AUTH=mas (docs/bridges/README.md#encryption)."
          fi
        elif [ "$BRIDGE_CFG_ENC_ALLOW" = true ] && [ "$BRIDGE_CFG_ENC_MSC4190" = true ]; then
          pf_ok "bridge $name has encryption enabled with msc4190: true (ready for the sign-in service)"
        fi ;;
      1) ;;
      *) pf_fail "cannot read bridge $name's config to check its encryption settings" ;;
    esac
  done
  if [ "$ENABLE_WEBHOOKS" = true ]; then
    if mas_hookshot_ok "$(hookshot_image)"; then pf_ok "the webhook service registers its users as the sign-in service requires"
    else unknown+=("the webhook service"); fi
  fi
  if [ "$ENABLE_DRAUPNIR" = true ]; then
    pf_fail "Draupnir (ENABLE_DRAUPNIR=true) provisions its bot via Synapse Admin API login and is not supported with AUTH=mas" \
      "Disable ENABLE_DRAUPNIR in $INTEGRATIONS_FILE and run 'eigenmatrix up' before moving to AUTH=mas."
  fi
  if [ "$ENABLE_AI_BOT" = true ]; then
    pf_fail "Baibot (ENABLE_AI_BOT=true) uses password login and is not supported with AUTH=mas" \
      "Disable ENABLE_AI_BOT in $INTEGRATIONS_FILE and run 'eigenmatrix up' before moving to AUTH=mas."
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ]; then
    pf_warn "Fetchery bot (ENABLE_FETCHERY_BOT=true): after moving to AUTH=mas, issue a bot token in MAS and store it with 'eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN'"
  fi
  if [ "$ENABLE_MUSIC_BOT" = true ]; then
    pf_warn "Matrix Music Bot (ENABLE_MUSIC_BOT=true): after moving to AUTH=mas, issue a bot token in MAS and store it with 'eigenmatrix secrets set MUSIC_BOT_ACCESS_TOKEN'"
  fi
  [ "$ENABLE_CALLS" != true ] || pf_ok "calls: unaffected (the call service checks people's tokens with the homeserver, which goes on doing that)"
  [ ${#unknown[@]} -eq 0 ] || pf_warn "eigenmatrix cannot vouch for: ${unknown[*]}" \
    "Under the sign-in service the homeserver refuses an application service that registers its users" \
    "without inhibit_login (M_APPSERVICE_LOGIN_UNSUPPORTED): such a bridge cannot add new contacts. Its" \
    "accounts and rooms are not affected by the move (docs/authentication.md)."
}

# eigenmatrix's own admin token, asked of the homeserver: ok (an admin's),
# notadmin, invalid or none.
mas_admin_state() {
  [ -n "${EIGENMATRIX_ADMIN_TOKEN:-}" ] || { echo none; return 0; }
  local out; out="$(api_input "$EIGENMATRIX_ADMIN_TOKEN" | users_api whoami 2>/dev/null)" || { echo invalid; return 0; }
  case "$out" in ok$'\t'*) echo ok ;; notadmin$'\t'*) echo notadmin ;; *) echo invalid ;; esac
}

# The state of the service's database before a move: OK when it is missing
# (and can be made), empty, or left by an earlier attempt of eigenmatrix's
# (auth.state says so: it is emptied). Sets MAS_DB_OURS when it is to be
# emptied.
MAS_DB_OURS=0
mas_check_database() {
  local n
  MAS_DB_OURS=0
  if db_exists "$MAS_DB"; then
    if ! n="$(mas_db_users "$MAS_DB")"; then pf_fail "cannot read the sign-in service's database $MAS_DB on $DB_HOST"
    elif [ "$n" -le 0 ]; then pf_ok "the sign-in service's database $MAS_DB is there, and empty"
    elif [ -n "$(mas_phase)" ]; then
      pf_ok "the sign-in service's database $MAS_DB holds a copy from an earlier attempt, which the move replaces"; MAS_DB_OURS=1
    else
      pf_fail "the sign-in service's database $MAS_DB on $DB_HOST already holds $n account(s), which eigenmatrix did not put there" \
        "The move needs it empty. If it is left from something else and not needed, empty it yourself:" \
        "  DROP DATABASE $(sql_ident "$MAS_DB");  $(create_db_sql "$MAS_DB" "$(role_of mas)")  REVOKE ALL ON DATABASE $(sql_ident "$MAS_DB") FROM PUBLIC;"
    fi
  elif mas_may_create_db; then pf_ok "the sign-in service's database $MAS_DB is made on $DB_HOST with the move"
  else
    pf_fail "the sign-in service needs a database of its own, $MAS_DB, and $(db_nobody_creates) on $DB_HOST" \
      "Make it there ('eigenmatrix db sql --with-verifiers' prints it once AUTH=mas is set):" "$(db_part_sql "" mas)"
  fi
}

# The accounts linked to a provider through the homeserver (user_external_ids):
# they move with their links to the sign-in service's provider, whose
# synapse_idp_id is the homeserver's provider id (OIDC_IDP_ID). A link to
# any other provider cannot move.
mas_preflight_links() {
  local rows n other="" p c
  oidc_issuer_ok || pf_fail "$OIDC_ISSUER_WHY"
  rows="$(db_psql -v ON_ERROR_STOP=1 -tA -F ' ' -c "SELECT auth_provider, count(*) FROM user_external_ids GROUP BY auth_provider ORDER BY 1" 2>/dev/null)" || {
    pf_fail "cannot read the accounts' links to sign-in providers in the homeserver's database $DB_NAME"; return 0; }
  n=0
  while read -r p c; do
    [ -n "$p" ] || continue
    if [ "$p" = "$OIDC_IDP_ID" ]; then n="$c"; else other="$other $p ($c)"; fi
  done <<<"$rows"
  [ -z "$other" ] || pf_fail "accounts are linked to a provider this server no longer has:$other; the sign-in service can take links to its one provider only (OIDC_ISSUER)"
  [ "$n" != 0 ] || return 0
  if [ -z "$OIDC_ISSUER" ]; then
    pf_fail "$n account(s) are linked to a sign-in provider, but OIDC_ISSUER is not set: set the provider again, so that the links move with them"
    return 0
  fi
  pf_ok "$n account(s) linked to the sign-in provider keep their links: they sign in through it as before"
  pf_note "the provider's redirect URI changes with the move: add $(mas_callback_url)" \
    "at the provider before moving$(! oidc_backchannel_on || echo " (and the back-channel logout URI $(mas_backchannel_url))"), and keep the homeserver's until" \
    "'eigenmatrix mas revert' is no longer wanted"
}

# Everything that decides whether the move can go ahead, as a report
# ('mas check', and before 'mas migrate'). Changes nothing on the server:
# the service's image is looked up into a copy of versions.lock (the move
# records it later), and syn2mas runs into a scratch database. Leaves MAS_PF_BAD, MAS_PF_WARN, the AUTH=mas settings in this
# process (when they are complete) and MC_USERS.
mas_preflight() { # <check|dry-run|migrate>
  local what="$1" msg v img
  MAS_PF_BAD=0; MAS_PF_WARN=0
  echo "Checking whether this server can move to the sign-in service (AUTH=mas):"
  if homeserver_ready 30; then pf_ok "the homeserver runs and answers"
  else pf_fail "the homeserver is not running or not healthy ($HS_FAILURE): start it with 'eigenmatrix up' first"; fi
  mas_scratch_prepare
  case "$(setting_source AUTH)" in
    "$CONFIG_FILE"|"eigenmatrix's default") ;;
    *) pf_fail "AUTH is set in $(setting_source AUTH): the move sets AUTH=mas in $CONFIG_FILE itself; take it out of there" ;;
  esac
  if msg="$( (mas_assume) 2>&1)"; then
    mas_assume
    pf_ok "the settings for AUTH=mas are complete (the service at https://$MAS_HOST/, port $MAS_PORT, database $MAS_DB)"
  else
    pf_fail "the settings for AUTH=mas are not complete yet:" "$(sed 's/^error: //' <<<"$msg")"
  fi
  v="$(local_version "$SYNAPSE_IMAGE")"
  if [[ $v =~ ^v?([0-9]+)\.([0-9]+) ]]; then
    if (( BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && BASH_REMATCH[2] >= 136) )); then pf_ok "Synapse $v (the sign-in service needs 1.136 or newer)"
    else pf_fail "Synapse $v is too old: the sign-in service needs 1.136 or newer. Update first ('eigenmatrix update', docs/updating.md)"; fi
  else
    pf_warn "the version of $SYNAPSE_IMAGE is not known; the sign-in service needs Synapse 1.136 or newer"
  fi
  if [ "$AUTH" = mas ]; then
    # Looked up (when not pinned) into a copy of versions.lock; the move
    # records it once the checks have passed.
    local lock; lock="$(mas_scratch)/versions.lock"
    [ ! -f "$LOCK_FILE" ] || write_file "$lock" < "$LOCK_FILE"
    img="$(LOCK_FILE="$lock"; mas_image)" || img=""
    if [ -n "$img" ] && { docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img" >/dev/null 2>&1; }; then
      MAS_IMAGE="$img"
      pf_ok "the sign-in service's image is here: $(show_version "$img")"
    else
      pf_fail "the sign-in service's image ${img:-(none)} is not here and could not be pulled"
    fi
    # What 'up' itself checks before it writes anything (prepare_checks),
    # with AUTH=mas: the move's own 'up' comes after the homeserver has been
    # stopped, and must not be the first to refuse.
    if msg="$( (prepare_checks) 2>&1)"; then
      pf_ok "what 'up' checks before switching passes (the versions, the sign-in provider's client secret)"
    else
      pf_fail "'up' would refuse to switch:" "$(sed 's/^error: //' <<<"$msg")"
    fi
  fi
  if mas_synapse_counts; then
    pf_ok "$MC_USERS account(s) to move, with their passwords, admin and lock states, devices, and $MC_TOKENS session(s)" \
      "that stay signed in (the bridges' accounts stay with the homeserver, as they must)"
    [ "$MC_INVITES" = 0 ] || pf_warn "$MC_INVITES invite code(s) that can still be used will not carry over: the sign-in service does not" \
      "take the homeserver's codes. Anyone holding one cannot sign up with it after the move."
  else
    pf_fail "cannot read the accounts in the homeserver's database $DB_NAME"
  fi
  if [ "$REGISTRATION" = invite ]; then
    pf_note "REGISTRATION=invite goes on with the sign-in service, with invite codes of its own: it asks for one at a" \
      "sign-up with a password$([ -z "$OIDC_ISSUER" ] || echo ", and at a first sign-in through the sign-in provider"). The homeserver's codes do not" \
      "carry over; make new ones after the move with 'eigenmatrix invite create'."
  fi
  [ "$PASSWORDS" = true ] || pf_warn "PASSWORDS=false: the accounts' passwords move, but cannot be used; people sign in through" \
    "${OIDC_ISSUER:-the sign-in provider} only (an existing account by its name, if OIDC_ON_CONFLICT allows, or linked to it)"
  mas_preflight_links
  case "$(mas_admin_state)" in
    ok) pf_ok "eigenmatrix's admin token works; moved, it keeps its admin rights" ;;
    *)  pf_note "eigenmatrix has no working admin token yet; the move makes one first (after the move a new sign-in" \
          "no longer gives admin rights)" ;;
  esac
  mas_check_integrations
  [ "$AUTH" != mas ] || mas_check_database
  if [ "$MAS_PF_BAD" != 0 ]; then
    pf_note "the trial of the move (syn2mas) is left until the problems above are solved"
    return 0
  fi
  local t=$SECONDS
  if [ "$what" = dry-run ]; then mas_trial dry-run; else mas_trial check; fi
  case "$MAS_RUN_RC" in
    0)  if [ "$what" = dry-run ]; then
          pf_ok "a trial copy into a scratch database worked, in $((SECONDS - t)) s, and was deleted:" \
            "$(grep -oE '[0-9]+ (users|third-party IDs|upstream links \(external IDs\)|non-refreshable access tokens|refreshable token pairs|devices) migrated \([0-9]+ skipped\)' <<<"$MAS_RUN_OUT" | paste -sd ';' - | sed 's/;/; /g')"
        else pf_ok "the sign-in service's own check (syn2mas check) found nothing in the way"; fi ;;
    11) pf_warn "the sign-in service's own check (syn2mas check) has warnings, which do not stop the move:"
        mas_syn2mas_report "$MAS_RUN_OUT"
        ! grep -q 'registration enabled' <<<"$MAS_RUN_OUT" \
          || pf_note "the move switches the homeserver's own registration off itself (sign-ups are the sign-in service's then)" ;;
    10) pf_fail "the sign-in service's own check (syn2mas) found what stops the move:"
        mas_syn2mas_report "$MAS_RUN_OUT" ;;
    *)  pf_fail "the trial of the move (syn2mas) did not run through (exit $MAS_RUN_RC):"
        mas_syn2mas_report "$MAS_RUN_OUT" ;;
  esac
}

# Where the server stands, for the commands below: dies with what to do when
# it is not on Synapse's own sign-in, or a move is half done.
mas_state_line() {
  local mode migrated phase
  mode="$(auth_state_get mode)"; migrated="$(auth_state_get migrated)"; phase="$(mas_phase)"
  if [ "$mode" = mas ] && [ -z "$migrated" ]; then echo "the sign-in service, from the start ($(auth_state_get since)); there is nothing to move"
  elif [ "$mode" = mas ]; then echo "the sign-in service, since the move of $migrated$([ "$phase" = done ] || echo ' (its last checks have not run: eigenmatrix mas migrate)')"
  elif [ -n "$migrated" ]; then echo "Synapse's own; a move is half done: the accounts are copied ($migrated) but AUTH=mas is not applied. 'eigenmatrix mas migrate' finishes it, 'eigenmatrix mas revert' drops the copy"
  elif [ -n "$phase" ]; then echo "Synapse's own (an earlier move did not finish; its partial copy is thrown away by the next one)"
  else echo "Synapse's own (AUTH=synapse)"; fi
}

# 'eigenmatrix mas': how the server signs people in, and where a move stands.
mas_show() {
  check_tools
  require_init may-be-locked
  local b used
  echo "sign-in           $(mas_state_line)"
  b="$(auth_state_get migration-backup)"
  [ -z "$b" ] || echo "backup before it   $b$([ "$b" = none ] || [ -f "${b%% *}" ] || echo '  (no longer there)')"
  [ -z "$(auth_state_get reverted)" ] || echo "reverted          $(auth_state_get reverted)"
  if [ "$(auth_state_get mode)" = mas ] && [ -n "$(auth_state_get migrated)" ] && [ -s "$DATA_DIR/$MAS_FINGERPRINT_NAME" ] && ! store_locked; then
    if used="$(mas_used_tables 2>/dev/null)"; then
      if [ -z "$used" ]; then echo "revert            possible so far: the sign-in service has not been used since the move ('eigenmatrix mas revert')"
      else echo "revert            no longer: the sign-in service has been used since the move ($(for t in $used; do mas_table_meaning "$t"; done | sort -u | paste -sd ',' - | sed 's/,/, /g'))"; fi
    fi
  fi
  [ "$AUTH" = mas ] || [ "$(auth_state_get mode)" = mas ] || echo "move              'eigenmatrix mas check' tells whether it can, 'eigenmatrix mas migrate' does it (docs/authentication.md)"
}

# 'eigenmatrix mas check'.
mas_check() {
  check_tools
  initialised || die "not set up yet: there is no server to move (with AUTH=mas from the start, 'eigenmatrix up' needs no move)"
  ensure_secrets
  resolve_versions
  [ "$(auth_state_get mode)" != mas ] || { info "this server signs in through $(mas_state_line)"; return 0; }
  [ -z "$(auth_state_get migrated)" ] || { info "sign-in: $(mas_state_line)"; return 0; }
  trap mas_cleanup EXIT
  mas_preflight check
  echo
  if [ "$MAS_PF_BAD" != 0 ]; then
    echo "$MAS_PF_BAD problem(s) stand in the way of the move; nothing was changed."
    return 1
  fi
  echo "The move can go ahead$([ "$MAS_PF_WARN" = 0 ] || echo " ($MAS_PF_WARN warning(s) above)"); nothing was changed. It is:"
  echo "    eigenmatrix mas migrate     (a backup, then the homeserver stops for the copy; see docs/authentication.md)"
}

# A step of the move failed while Synapse was stopped: start it again as it
# was (its configuration has not changed: the compose file is still the one
# without the service), and stop.
MIG_ARCHIVE=""
mig_back() { # <what went wrong>
  info "starting the homeserver again as it was, on its own sign-in"
  HS_FAILURE="docker compose could not start it"
  if compose start synapse >/dev/null 2>&1 && homeserver_ready 180; then :
  else warn "the homeserver did not come back by itself ($HS_FAILURE); 'eigenmatrix up' starts it"; fi
  die "the move did not happen: $1.
  The server is as it was before, on Synapse's own sign-in; no account or session changed. Fix the problem
  and run 'eigenmatrix mas migrate' again (what it copied so far is thrown away then)."
}

# 'eigenmatrix mas migrate [--dry-run] [--no-backup]'.
mas_migrate() {
  local dry=0 backup=1 arg before t_stop t_copy n out rc=0 fp
  for arg in "$@"; do
    case "$arg" in
      --dry-run) dry=1 ;;
      --no-backup) backup=0 ;;
      *) die "usage: eigenmatrix mas migrate [--dry-run] [--no-backup]" ;;
    esac
  done
  check_tools
  initialised || die "not set up yet: there is no server to move (with AUTH=mas from the start, 'eigenmatrix up' needs no move)"
  ensure_secrets
  resolve_versions
  trap mas_cleanup EXIT

  # Already on the service, or half way there: say so, or finish.
  if [ "$(auth_state_get mode)" = mas ]; then
    if [ -z "$(auth_state_get migrated)" ] || [ "$(mas_phase)" = done ]; then
      die "there is nothing to move: this server signs in through $(mas_state_line); nothing was changed"
    fi
    [ "$dry" = 0 ] || die "the accounts are moved already; there is nothing to try"
    info "the accounts were moved ($(auth_state_get migrated)); finishing the move"
    mig_switch
    return
  fi
  if [ -n "$(auth_state_get migrated)" ]; then
    [ "$dry" = 0 ] || die "a move is half done: $(mas_state_line)"
    if [ -n "$(compose ps -q --status running synapse 2>/dev/null)" ]; then
      # Synapse ran on its own again since the copy: it is out of date.
      info "the homeserver has run on its own sign-in since the accounts were copied; copying them again"
      auth_state_del migrated; mas_phase_put started
    else
      mas_assume; MAS_MIGRATING=1
      ensure_secrets; MAS_IMAGE="$(mas_image)"
      info "the accounts were copied ($(auth_state_get migrated)) and the homeserver has not run since; finishing the move"
      mig_switch
      return
    fi
  fi
  # An earlier attempt that stopped with the homeserver stopped: start it
  # first, as it was.
  if [ -n "$(mas_phase)" ] && [ -z "$(compose ps -q --status running synapse 2>/dev/null)" ]; then
    info "an earlier move stopped with the homeserver stopped; starting it again as it was"
    compose start synapse >/dev/null 2>&1 || true
  fi

  # 1. The checks.
  if [ "$dry" = 1 ]; then mas_preflight dry-run; else mas_preflight migrate; fi
  echo
  [ "$MAS_PF_BAD" = 0 ] || die "$MAS_PF_BAD problem(s) stand in the way of the move (above); nothing was changed"
  if [ "$dry" = 1 ]; then
    echo "The trial copy worked$([ "$MAS_PF_WARN" = 0 ] || echo " ($MAS_PF_WARN warning(s) above)"); nothing was changed. The move itself is:"
    echo "    eigenmatrix mas migrate     (a backup, then the homeserver stops for the copy; see docs/authentication.md)"
    return 0
  fi

  # 1b. The server as config.env describes it, on Synapse's own sign-in
  #     ('up' with AUTH=synapse): a bridge change waiting to be applied, or
  #     anything else 'up' would refuse or do, happens or stops here, and
  #     not in the move's own 'up' once the homeserver is stopped.
  info "bringing the server up to date with $(settings_files) first, on Synapse's own sign-in (as 'up')"
  local urc=0
  set +e; ( set -e; AUTH=synapse; READY_QUIET=1; cmd_up >/dev/null ); urc=$?; set -e
  [ "$urc" = 0 ] || die "'up' on Synapse's own sign-in failed (above), so nothing was moved. Fix that first"

  # 2. A backup, before anything changes (as 'update' takes one), of the
  #    server as it is: with Synapse's own sign-in.
  MIG_ARCHIVE=""
  if [ "$backup" = 0 ]; then
    warn "not taking a backup (--no-backup): once the sign-in service has been used, there is no way back"
  else
    info "taking a coordinated backup before the move"
    local brc=0
    before="$(backup_archives "$BACKUP_DIR" || true)"
    set +e; ( set -e; AUTH=synapse; BACKUP_CALLER=update; cmd_backup --coordinated ); brc=$?; set -e
    [ "$brc" != "$EXIT_UNREADY" ] || die "the backup is written, but a service it stopped is not ready again (named above), so nothing was moved. See 'eigenmatrix status'"
    [ "$brc" = 0 ] || die "the backup failed, so nothing was moved. Fix the problem above, or run 'eigenmatrix mas migrate --no-backup' to move without one"
    MIG_ARCHIVE="$(comm -13 <(printf '%s\n' "$before" | sort) <(backup_archives "$BACKUP_DIR" | sort) | tail -n 1)"
    [ -n "$MIG_ARCHIVE" ] || die "the backup reported success, but no new archive is in $BACKUP_DIR; nothing was moved"
  fi

  # 3. From here the service's database is this attempt's.
  [ -n "$MIG_ARCHIVE" ] || MIG_ARCHIVE=none
  auth_state_put migration-backup "$MIG_ARCHIVE ($(utc_now))"
  mas_phase_put started
  MAS_MIGRATING=1
  MAS_IMAGE="$(mas_image)"
  ensure_secrets
  render_mas
  # Kept encrypted: the service's new secrets are in the store before it
  # holds anything they protect.
  store_seal
  db_app_ensure mas
  if [ "$MAS_DB_OURS" = 1 ]; then
    info "emptying the sign-in service's database, left by an earlier attempt"
    db_admin -c "DROP DATABASE $(sql_ident "$MAS_DB")" >/dev/null \
      || die "could not empty the sign-in service's database $MAS_DB; empty it yourself (DROP DATABASE $(sql_ident "$MAS_DB"); $(create_db_sql "$MAS_DB" "$(role_of mas)")) and run 'eigenmatrix mas migrate' again"
    [ "$DATABASE" = bundled ] || db_known_put del d "$MAS_DB"
    DB_HAVE=""
    db_app_ensure mas
  fi
  n="$(mas_db_users "$MAS_DB")" || die "cannot read the sign-in service's database $MAS_DB"
  [ "$n" -le 0 ] || die "the sign-in service's database $MAS_DB is not empty ($n accounts); nothing was moved"
  info "making sure of eigenmatrix's own admin token (one from before the move keeps its admin rights)"
  # Synapse's own (the AUTH=mas settings are this process's already).
  local arc=0
  set +e; ( set -e; AUTH=synapse; admin_token ); arc=$?; set -e
  [ "$arc" = 0 ] || die "eigenmatrix's admin token could not be made sure of (above); nothing was moved"
  load_secrets
  mas_scratch_prepare

  # 4. Synapse stops.
  info "stopping the homeserver for the copy; until it is back, nobody can use the server"
  t_stop=$SECONDS
  MIG_STOPPED_AT="$(date '+%H:%M:%S')"
  compose stop synapse >/dev/null 2>&1 || mig_back "the homeserver could not be stopped"
  mas_synapse_counts || mig_back "the homeserver's database could not be read"

  # 5. The copy.
  info "copying $MC_USERS account(s) and $MC_TOKENS session(s) to the sign-in service (syn2mas)"
  local t=$SECONDS
  out="$(mas_oneoff "$DATA_DIR/mas/config.yaml" syn2mas migrate 2>&1)" || rc=$?
  t_copy=$((SECONDS - t))
  if [ "$rc" != 0 ]; then
    echo "syn2mas stopped (exit $rc):" >&2; mas_syn2mas_report "$out" >&2
    mig_back "the copy (syn2mas) failed"
  fi

  # 6. The copy is checked, and recorded.
  mas_counts "$MAS_DB" || mig_back "the sign-in service's database could not be read after the copy"
  [ "$MM_USERS" = "$MC_USERS" ] || mig_back "the sign-in service has $MM_USERS account(s) after the copy, the homeserver $MC_USERS"
  fp="$(mas_fingerprint "$MAS_DB")" && [ -n "$fp" ] || mig_back "the copy's fingerprint could not be taken"
  printf '%s\n' "$fp" | write_file "$DATA_DIR/$MAS_FINGERPRINT_NAME"
  info "copied in $t_copy s: $MM_USERS account(s), $MM_TOKENS session token(s)"
  auth_state_put migrated "$(utc_now)"
  mas_phase_put moved

  # 7. and 8.
  mig_switch "$t_stop"
}

# Steps 7 and 8 of the move: AUTH=mas into config.env and 'up', then the
# checks of the result. <since> is when Synapse was stopped (SECONDS), if
# in this run.
mig_switch() { # [<since>]
  local since="${1:-}" invites
  # (Counted again when the move is finished by another run.)
  [ -n "$MC_INVITES" ] || mas_synapse_counts || true
  invites="$MC_INVITES"
  info "switching to the sign-in service: AUTH=mas"
  config_put AUTH mas
  # (The AUTH=mas settings are this process's already; MAS_IMAGE resolved.)
  cmd_up
  if [ -n "$since" ]; then
    MIG_DOWNTIME=$((SECONDS - since))
    info "the homeserver was stopped at $MIG_STOPPED_AT and was back $MIG_DOWNTIME s later, on the sign-in service"
  fi
  # The internal account came with Synapse's admin flag, which in the
  # service would let whoever signs in as it be an admin: nobody is to.
  # (A failure inside the substitution ends it with a code of its own,
  # which the 'if' sees: the warning then says what to do.)
  local unadmin
  if unadmin="$(need_homeserver && api internal-unadmin)"; then
    [ "$unadmin" != removed ] || info "eigenmatrix's internal account is no admin in the sign-in service (nobody signs in as it; eigenmatrix has a credential of its own)"
  else
    warn "could not take the admin flag of eigenmatrix's internal account away in the sign-in service (above); take it away yourself: 'mas-cli manage demote-admin $EIGENMATRIX_ADMIN_USER', run in the 'mas' service"
  fi
  if mas_verify; then
    mas_phase_put done
    mas_next_steps "$invites"
  else
    echo >&2
    warn "the move is done, but the checks above found problems. Look at 'eigenmatrix logs mas' and 'eigenmatrix logs synapse';
  'eigenmatrix mas migrate' checks again. While nobody has used the sign-in service yet, 'eigenmatrix mas revert'
  goes back to Synapse's own sign-in."
    return 1
  fi
}

# The checks after the move (step 8).
mas_verify() {
  local issuer route
  MAS_PF_BAD=0; MAS_PF_WARN=0
  echo
  echo "Checking the server after the move:"
  if homeserver_ready 120; then pf_ok "the homeserver answers on port $SYNAPSE_PORT"
  else pf_fail "the homeserver does not answer ($HS_FAILURE)"; fi
  if mas_ready 90; then pf_ok "the sign-in service runs and is healthy"
  else pf_fail "the sign-in service does not report healthy ('eigenmatrix logs mas')"; fi
  issuer="$(web_curl homeserver /_matrix/client/v1/auth_metadata -s -m 10 2>/dev/null | json_issuer || true)"
  if [ "$issuer" = "https://$MAS_HOST/" ]; then pf_ok "the homeserver names the sign-in service to apps (auth metadata: https://$MAS_HOST/)"
  else pf_fail "the homeserver's auth metadata names ${issuer:-nothing}, not https://$MAS_HOST/"; fi
  route="$(mas_route_status)"
  if [ "$route" = "the sign-in service" ]; then pf_ok "the login route on the homeserver's port reaches the sign-in service"
  else pf_fail "the login route on the homeserver's port reaches $route, not the sign-in service"; fi
  case "$(mas_admin_state)" in
    ok) pf_ok "eigenmatrix's admin token from before the move still works, with its admin rights (so do the other moved sessions)" ;;
    notadmin) pf_fail "eigenmatrix's admin token works, but no longer with admin rights" ;;
    *) pf_fail "eigenmatrix's admin token from before the move no longer works" ;;
  esac
  if mas_counts "$MAS_DB" && mas_synapse_counts; then
    if [ "$MM_USERS" = "$MC_USERS" ]; then pf_ok "the sign-in service has every account: $MM_USERS, as the homeserver"
    else pf_fail "the sign-in service has $MM_USERS account(s), the homeserver $MC_USERS"; fi
    if [ "$MM_TOKENS" -ge "$MC_TOKENS" ]; then pf_ok "the sessions are there: $MM_TOKENS token(s) in the sign-in service, of $MC_TOKENS the homeserver had"
    else pf_warn "the sign-in service has $MM_TOKENS session token(s), fewer than the homeserver's $MC_TOKENS"; fi
  else
    pf_fail "cannot read the accounts in the databases"
  fi
  [ "$MAS_PF_BAD" = 0 ]
}

# What the owner does after the move.
mas_next_steps() { # [<invite codes that did not carry over>]
  cat <<EOF

The accounts are on the sign-in service now. What is left to do (docs/authentication.md):

  1. The sign-in service needs its own public address: DNS for $MAS_HOST and
     the reverse proxy's entry https://$MAS_HOST -> $(proxy_target mas)
     (docs/reverse-proxy.md); the homeserver's entry stays as it is. Until
     this works, people who are signed in stay signed in, but nobody can sign
     in anew.

  2. Tell people that nothing changes for them: they stay signed in on every
     device, and their passwords work as before. Newer apps (Element X)
     sign in through https://$MAS_HOST/ from now on.
EOF
  if [ -n "${1:-}" ] && [ "$1" != 0 ]; then
    cat <<EOF

  3. $1 invite code(s) of the homeserver did not carry over; whoever was given
     one cannot use it any more.$([ "$REGISTRATION" != invite ] || printf '%s' " Give them a new one: the sign-in service has
     codes of its own ('eigenmatrix invite create')."
)
EOF
  fi
  if [ -n "$OIDC_ISSUER" ]; then
    cat <<EOF

  -  The sign-in provider ($OIDC_ISSUER): its application for
     this server needs the redirect URI $(mas_callback_url).
     Accounts linked to it before the move stay linked. Another existing
     account is joined to someone's account there at their first sign-in
     through it only if OIDC_ON_CONFLICT=add (by the name,
     $OIDC_LOCALPART_CLAIM); with $OIDC_ON_CONFLICT such a sign-in is refused
     (link it instead: eigenmatrix user link <name> <subject>).
EOF
  fi
  cat <<EOF

  -  Going back: 'eigenmatrix mas revert' works as long as nobody has used the
     sign-in service (no sign-in, password change or new account there).
     After that the only way back is the backup taken before the move,
       $([ -n "$MIG_ARCHIVE" ] && [ "$MIG_ARCHIVE" != none ] && echo "$MIG_ARCHIVE" || echo "(none was taken)")
     which also undoes everything else since (messages included).
EOF
}

# Before 'mas revert' changes anything: the settings as Synapse's own sign-in
# reads them (load_auth_config with AUTH=synapse, in a subshell). One it
# refuses (OIDC_ON_CONFLICT=add, say) would stop the revert's own 'up' half
# way; it is named now instead.
mas_revert_settings_check() {
  local msg
  msg="$( (AUTH=synapse; load_auth_config) 2>&1 >/dev/null )" && return 0
  msg="${msg#error: }"
  die "going back to Synapse's own sign-in would stop at a setting it does not take; change it first; nothing was changed:
  $msg"
}

# 'eigenmatrix mas revert': back to Synapse's own sign-in, only while it loses
# nothing (see above).
mas_revert() {
  check_tools
  initialised || die "not set up yet; there is nothing to revert"
  mas_revert_settings_check
  ensure_secrets
  resolve_versions
  local mode migrated used b t
  mode="$(auth_state_get mode)"; migrated="$(auth_state_get migrated)"
  if [ "$mode" != mas ]; then
    if [ -z "$migrated" ] && [ -z "$(mas_phase)" ]; then info "this server signs in with Synapse's own sign-in; there is nothing to revert"; return 0; fi
    # Copied but not switched, or an attempt that stopped: Synapse is the
    # truth. Its copy is dropped, and the homeserver runs as it was.
    info "the move did not finish; dropping its copy and running the server on Synapse's own sign-in"
    mas_phase_put reverting
    [ "$AUTH" = synapse ] || config_put AUTH synapse
    cmd_up
    mas_revert_finish
    mas_revert_admin
    return 0
  fi
  [ -n "$migrated" ] || die "this server has signed in through the sign-in service from the start ($(auth_state_get since)); there is no Synapse sign-in to go back to"
  b="$(auth_state_get migration-backup)"; b="${b%% (*}"
  [ -s "$DATA_DIR/$MAS_FINGERPRINT_NAME" ] || die "there is no record of what the move copied ($DATA_DIR/$MAS_FINGERPRINT_NAME), so eigenmatrix cannot tell whether the sign-in service has been used since. $(mas_restore_hint "$b")"

  # Nothing may change while the service is compared with the copy: both
  # stop (from here nobody can use the server).
  info "stopping the sign-in service and the homeserver, to compare the service's data with the copy the move made"
  t=$SECONDS
  compose stop mas synapse >/dev/null 2>&1 || die "could not stop the sign-in service and the homeserver"
  if ! used="$(mas_used_tables)"; then
    compose start synapse mas >/dev/null 2>&1 || true
    die "cannot read the sign-in service's database $MAS_DB to compare it; nothing was changed (the services are started again)"
  fi
  if [ -n "$used" ]; then
    compose start synapse mas >/dev/null 2>&1 || true
    homeserver_ready 120 || warn "the homeserver is not back yet ($HS_FAILURE); 'eigenmatrix up' starts everything"
    die "the sign-in service has been used since the move ($migrated): its $(for t in $used; do mas_table_meaning "$t"; done | sort -u | paste -sd ';' - | sed 's/;/; its /g') changed.
  That exists only there: going back to Synapse's own sign-in now would lose it (sign-ins made there end,
  passwords changed there go back to the old ones, accounts made there are gone). So eigenmatrix does not.
  The server runs on, on the sign-in service; nothing was changed.
  $(mas_restore_hint "$b")"
  fi

  # Safe: what the service has is the copy. In this order (see above): a
  # crash after the first step leaves a server that 'up' puts back on the
  # service as it was; after the second, one that 'up' runs on Synapse.
  info "the sign-in service has not been used since the move; going back to Synapse's own sign-in"
  mas_phase_put reverting
  auth_state_del mode since
  config_put AUTH synapse
  cmd_up
  info "the homeserver was stopped for $((SECONDS - t)) s"
  mas_revert_finish
  mas_revert_admin
}

# After a revert: eigenmatrix's own credentials for Synapse's admin API. On
# the sign-in service the account commands may have replaced its token with
# one of the service's (a personal session, dead now); the revert's 'up'
# wrote eigenmatrix's own registration again and got a new one through it
# (up_internal_account). Checked here.
mas_revert_admin() {
  local id="@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME"
  # ('up' made it in a process of its own.)
  load_secrets
  if [ "$(mas_admin_state)" != ok ]; then
    warn "eigenmatrix has no working admin token for the homeserver ($id): the account commands cannot work. See docs/users.md (the internal account)"
    return 0
  fi
  info "checked: eigenmatrix's admin token works with Synapse's own sign-in, with admin rights (so do the other sessions)"
}

# The end of a revert, with the server on Synapse's own sign-in: the copy's
# database goes (an unused copy of what Synapse has), and with it the record
# of the move.
mas_revert_finish() {
  if db_exists "$MAS_DB"; then
    # (Only one that is this server's: carries its marker and is in db_names.)
    if [ "$DATABASE" = external ] && [ -n "$DB_ADMIN_USER" ] && ! { DB_HAVE=""; db_have; db_ours d "$MAS_DB"; }; then
      warn "the sign-in service's database $MAS_DB on $DB_HOST is not recorded as this server's (marker '$(db_mark)' and db_names), so it is left as it is; drop it yourself if it is this server's"
    elif db_admin -c "DROP DATABASE $(sql_ident "$MAS_DB")" >/dev/null 2>&1; then
      info "dropped the sign-in service's database $MAS_DB (it held the unused copy)"
      [ "$DATABASE" = bundled ] || db_known_put del d "$MAS_DB"
    else
      warn "could not drop the sign-in service's database $MAS_DB; the next 'eigenmatrix mas migrate' empties it"
      mas_phase_put started
      return 0
    fi
  fi
  rm -f "$DATA_DIR/$MAS_FINGERPRINT_NAME" "$DATA_DIR/mas/.instructions-shown"
  auth_state_del migrated migration migration-backup mode since
  auth_state_put reverted "$(utc_now)"
  info "the server signs in with Synapse's own sign-in again (AUTH=synapse); 'eigenmatrix mas migrate' moves it again later"
}

# How to go back once the service has been used: the backup from before the
# move. <archive> as auth.state records it (or empty).
mas_restore_hint() { # <archive>
  if [ -z "$1" ] || [ "$1" = none ]; then
    echo "No backup was taken before the move (--no-backup), so there is no way back to Synapse's own sign-in without losing what was done on the sign-in service."
  elif [ ! -f "$1" ]; then
    echo "The backup taken before the move, $1, is no longer there (BACKUP_KEEP?); without it there is no way back."
  else
    echo "To go back all the same, restore the backup taken just before the move:
      $1
  (eigenmatrix down; set AUTH=synapse in $CONFIG_FILE; eigenmatrix restore <that archive> --force; docs/backups.md).
  That puts the whole server back to that moment: everything since is lost, messages included."
  fi
}

