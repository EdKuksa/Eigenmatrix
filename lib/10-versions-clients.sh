# shellcheck shell=bash
# ----------------------------------------------------------- web clients ----
#
# Unified registry for all web clients in KNOWN_CLIENTS (Element Web plus the
# seven additional clients). Each enabled client runs on its own distinct
# subdomain behind edge and never shares a port with any other web role.

declare -A CLIENT_IMAGE=()
SET_HYDROGEN_IMAGE="";    SET_HYDROGEN_VERSION=""
SET_CINNY_IMAGE="";       SET_CINNY_VERSION=""
SET_SABLE_IMAGE="";       SET_SABLE_VERSION=""
SET_SCHILDICHAT_IMAGE=""; SET_SCHILDICHAT_VERSION=""
SET_FLUFFYCHAT_IMAGE="";  SET_FLUFFYCHAT_VERSION=""
SET_COMMET_IMAGE="";      SET_COMMET_VERSION=""
SET_WIZARDCHAT_IMAGE="";  SET_WIZARDCHAT_VERSION=""

client_known() { # <name>
  case " $KNOWN_CLIENTS " in *" $1 "*) return 0 ;; esac
  return 1
}

client_label() { # <name>
  case "$1" in
    element)     echo "Element Web" ;;
    hydrogen)    echo "Hydrogen" ;;
    cinny)       echo "Cinny" ;;
    sable)       echo "Sable" ;;
    schildichat) echo "SchildiChat Web" ;;
    fluffychat)  echo "FluffyChat Web" ;;
    commet)      echo "Commet Web" ;;
    wizardchat)  echo "WizardChat" ;;
    *)           echo "$1" ;;
  esac
}

client_delivery() { # <name>
  case "$1" in
    commet) echo "static-bundle" ;;
    *)      echo "container" ;;
  esac
}

client_repo() { # <name>
  case "$1" in
    element)     echo "vectorim/element-web" ;;
    hydrogen)    echo "ghcr.io/element-hq/hydrogen-web" ;;
    cinny)       echo "ghcr.io/cinnyapp/cinny" ;;
    sable)       echo "ghcr.io/sableclient/sable" ;;
    schildichat) echo "ghcr.io/schildichat/schildichat-web" ;;
    fluffychat)  echo "ghcr.io/etkecc/fluffychat-web" ;;
    wizardchat)  echo "registry.gitlab.com/wizardchat/wizardchat" ;;
  esac
}

client_lock_key() { # <name>
  case "$1" in
    element) echo "element" ;;
    commet)  echo "" ;;
    *)       echo "client-$1" ;;
  esac
}

client_enabled() { # <name>
  case "$1" in
    element)     [ "$ENABLE_ELEMENT" = true ] ;;
    hydrogen)    [ "$ENABLE_HYDROGEN" = true ] ;;
    cinny)       [ "$ENABLE_CINNY" = true ] ;;
    sable)       [ "$ENABLE_SABLE" = true ] ;;
    schildichat) [ "$ENABLE_SCHILDICHAT" = true ] ;;
    fluffychat)  [ "$ENABLE_FLUFFYCHAT" = true ] ;;
    commet)      [ "$ENABLE_COMMET" = true ] ;;
    wizardchat)  [ "$ENABLE_WIZARDCHAT" = true ] ;;
    *)           return 1 ;;
  esac
}

client_host() { # <name>
  case "$1" in
    element)     echo "$ELEMENT_HOST" ;;
    hydrogen)    echo "$HYDROGEN_HOST" ;;
    cinny)       echo "$CINNY_HOST" ;;
    sable)       echo "$SABLE_HOST" ;;
    schildichat) echo "$SCHILDICHAT_HOST" ;;
    fluffychat)  echo "$FLUFFYCHAT_HOST" ;;
    commet)      echo "$COMMET_HOST" ;;
    wizardchat)  echo "$WIZARDCHAT_HOST" ;;
  esac
}

client_port() { # <name>
  case "$1" in
    element)     echo "$ELEMENT_PORT" ;;
    hydrogen)    echo "$HYDROGEN_PORT" ;;
    cinny)       echo "$CINNY_PORT" ;;
    sable)       echo "$SABLE_PORT" ;;
    schildichat) echo "$SCHILDICHAT_PORT" ;;
    fluffychat)  echo "$FLUFFYCHAT_PORT" ;;
    commet)      echo "$COMMET_PORT" ;;
    wizardchat)  echo "$WIZARDCHAT_PORT" ;;
  esac
}

client_port_setting() { # <name>
  local u="${1^^}"
  echo "${u}_PORT"
}

client_set_image() { # <name>
  case "$1" in
    element)     echo "$SET_ELEMENT_IMAGE" ;;
    hydrogen)    echo "$SET_HYDROGEN_IMAGE" ;;
    cinny)       echo "$SET_CINNY_IMAGE" ;;
    sable)       echo "$SET_SABLE_IMAGE" ;;
    schildichat) echo "$SET_SCHILDICHAT_IMAGE" ;;
    fluffychat)  echo "$SET_FLUFFYCHAT_IMAGE" ;;
    commet)      echo "$SET_COMMET_IMAGE" ;;
    wizardchat)  echo "$SET_WIZARDCHAT_IMAGE" ;;
  esac
}

client_set_version() { # <name>
  case "$1" in
    element)     echo "$SET_ELEMENT_VERSION" ;;
    hydrogen)    echo "$SET_HYDROGEN_VERSION" ;;
    cinny)       echo "$SET_CINNY_VERSION" ;;
    sable)       echo "$SET_SABLE_VERSION" ;;
    schildichat) echo "$SET_SCHILDICHAT_VERSION" ;;
    fluffychat)  echo "$SET_FLUFFYCHAT_VERSION" ;;
    commet)      echo "$SET_COMMET_VERSION" ;;
    wizardchat)  echo "$SET_WIZARDCHAT_VERSION" ;;
  esac
}

client_image() { # <name>
  case "$1" in
    element) echo "$ELEMENT_IMAGE" ;;
    *)       echo "${CLIENT_IMAGE[$1]:-}" ;;
  esac
}

client_data_dir() { # <name>
  case "$1" in
    element) echo "$DATA_DIR/element" ;;
    *)       echo "$DATA_DIR/clients/$1" ;;
  esac
}

client_uses_nginx() { # <name>
  case "$1" in
    cinny|schildichat|commet|wizardchat) return 0 ;;
    *) return 1 ;;
  esac
}

enabled_clients() {
  local c
  for c in $KNOWN_CLIENTS; do
    ! client_enabled "$c" || echo "$c"
  done
}

enabled_extra_clients() {
  local c
  for c in $EXTRA_CLIENTS; do
    ! client_enabled "$c" || echo "$c"
  done
}

# Reset setting variables and reload config.env + integrations.env cleanly
# after an in-process mutation (used by 'eigenmatrix client' subcommands).
# Preserves environment-only overrides recorded in ENV_SETTINGS.
reload_config() {
  local _s
  local -A _env_snap=()
  for _s in $ENV_SETTINGS; do
    [ -z "${!_s+x}" ] || _env_snap[$_s]="${!_s}"
  done
  for _s in "${SETTING_NAMES[@]}"; do unset "$_s" 2>/dev/null || true; done
  for _s in "${!_env_snap[@]}"; do export "$_s=${_env_snap[$_s]}"; done
  CLIENT_IMAGE=()
  load_config
}

# Validate all enabled web clients: required full hostnames, placeholder guard,
# and strict hostname uniqueness across all enabled clients and core services.
load_clients_config() {
  SET_HYDROGEN_IMAGE="$HYDROGEN_IMAGE";       SET_HYDROGEN_VERSION="$HYDROGEN_VERSION"
  SET_CINNY_IMAGE="$CINNY_IMAGE";             SET_CINNY_VERSION="$CINNY_VERSION"
  SET_SABLE_IMAGE="$SABLE_IMAGE";             SET_SABLE_VERSION="$SABLE_VERSION"
  SET_SCHILDICHAT_IMAGE="$SCHILDICHAT_IMAGE"; SET_SCHILDICHAT_VERSION="$SCHILDICHAT_VERSION"
  SET_FLUFFYCHAT_IMAGE="$FLUFFYCHAT_IMAGE";   SET_FLUFFYCHAT_VERSION="$FLUFFYCHAT_VERSION"
  SET_COMMET_IMAGE="$COMMET_IMAGE";           SET_COMMET_VERSION="$COMMET_VERSION"
  SET_WIZARDCHAT_IMAGE="$WIZARDCHAT_IMAGE";   SET_WIZARDCHAT_VERSION="$WIZARDCHAT_VERSION"
  HYDROGEN_IMAGE=""; CINNY_IMAGE=""; SABLE_IMAGE=""; SCHILDICHAT_IMAGE=""
  FLUFFYCHAT_IMAGE=""; COMMET_IMAGE=""; WIZARDCHAT_IMAGE=""
  CLIENT_IMAGE=()

  local c u h hl
  local -A seen_host=()
  seen_host[${MATRIX_HOMESERVER_HOST,,}]="MATRIX_HOMESERVER_HOST"
  [ "$AUTH" != mas ] || [ -z "$MAS_HOST" ] || seen_host[${MAS_HOST,,}]="MAS_HOST"
  [ "$ENABLE_CALLS" != true ] || [ -z "$CALLS_HOST" ] || seen_host[${CALLS_HOST,,}]="CALLS_HOST"
  [ "$ENABLE_COTURN" != true ] || [ -z "$COTURN_HOST" ] || seen_host[${COTURN_HOST,,}]="COTURN_HOST"
  [ "$ENABLE_WEBHOOKS" != true ] || [ -z "$WEBHOOKS_HOST" ] || seen_host[${WEBHOOKS_HOST,,}]="WEBHOOKS_HOST"
  [ "$ENABLE_SYGNAL" != true ] || [ -z "$SYGNAL_HOST" ] || seen_host[${SYGNAL_HOST,,}]="SYGNAL_HOST"
  [ "$ENABLE_NTFY" != true ] || [ -z "$NTFY_HOST" ] || seen_host[${NTFY_HOST,,}]="NTFY_HOST"
  [ "$ENABLE_MAUBOT" != true ] || [ -z "$MAUBOT_HOST" ] || seen_host[${MAUBOT_HOST,,}]="MAUBOT_HOST"

  for c in $KNOWN_CLIENTS; do
    client_enabled "$c" || continue
    u="${c^^}"
    h="$(client_host "$c")"
    [ -n "$h" ] || die "ENABLE_${u}=true needs ${u}_HOST (a public host name for $(client_label "$c"), for example $c.${MATRIX_SERVER_NAME%%:*})"
    hl="${h,,}"
    if [ "$c" != element ]; then
      case "$h" in
        *.*) ;;
        *) die "${u}_HOST must be a full DNS name, like $c.${MATRIX_SERVER_NAME%%:*} (got '$h')" ;;
      esac
      case "$hl" in
        *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "${u}_HOST still uses example.com; set your own name" ;;
      esac
    fi
    if [ -n "${seen_host[$hl]:-}" ]; then
      die "${u}_HOST=$h is already used by ${seen_host[$hl]}: every enabled web client and core service needs its own unique subdomain"
    fi
    seen_host[$hl]="${u}_HOST"
  done
  return 0
}

check_calls_config() {
  [ "$ENABLE_CALLS" = true ] || return 0
  [ -n "$CALLS_HOST" ] || die "ENABLE_CALLS=true needs CALLS_HOST (a public host name for the call services, for example rtc.$MATRIX_SERVER_NAME)"
  # With calls on, the web client places every call through Element Call
  # (render_element) and never starts a Jitsi conference.
  [ -z "$ELEMENT_JITSI_DOMAIN" ] || die "ELEMENT_JITSI_DOMAIN is set, but with ENABLE_CALLS=true the web client places every call through Element Call and never uses a Jitsi server: remove ELEMENT_JITSI_DOMAIN, or set ENABLE_CALLS=false (see docs/clients.md#calls)"
  local v p
  for v in CALLS_TCP_PORT CALLS_UDP_PORT; do
    p="${!v}"
    # The media server runs unprivileged, so it cannot open ports below 1024.
    [ "$p" -ge 1024 ] || die "$v must be 1024 or higher (the media server runs as RUN_UID, not root)"
    if [ "$p" -ge 49152 ]; then
      warn "$v=$p is inside 49152-65535, the range TURN relays usually use; pick a port below 49152 if you also run a relay"
    fi
  done
  # The bundled relay's ports, if it runs on this host too.
  if [ "$ENABLE_COTURN" = true ]; then
    for v in CALLS_TCP_PORT CALLS_UDP_PORT; do
      p="${!v}"
      if [ "$p" = "$COTURN_PORT" ] || { [ "$p" -ge "$COTURN_MIN_PORT" ] && [ "$p" -le "$COTURN_MAX_PORT" ]; }; then
        die "$v=$p collides with the bundled TURN relay (COTURN_PORT=$COTURN_PORT, COTURN_RELAY_PORTS=$COTURN_RELAY_PORTS)"
      fi
    done
  fi
}

# The bundled TURN relay (coturn). With it on, the homeserver's TURN settings
# are derived from these values and a generated secret (see derive_turn).
load_coturn_config() {
  COTURN_ALLOWED_PEER_IP="$(echo "$COTURN_ALLOWED_PEER_IP" | tr ',' ' ' | words)"
  SET_COTURN_IMAGE="$COTURN_IMAGE"; SET_COTURN_VERSION="$COTURN_VERSION"
  COTURN_IMAGE=""
  [ "$ENABLE_COTURN" = true ] || return 0

  if [ -n "$TURN_URIS" ] || [ -n "$TURN_SHARED_SECRET" ]; then
    die "ENABLE_COTURN=true runs a relay and sets the homeserver's TURN settings itself.
  TURN_URIS and TURN_SHARED_SECRET are for a relay you run elsewhere. Remove them
  from config.env, or set ENABLE_COTURN=false to keep using that relay."
  fi
  [ -n "$COTURN_HOST" ] || die "ENABLE_COTURN=true needs COTURN_HOST (the relay's public DNS name, e.g. turn.example.com)"
  case "$COTURN_HOST" in
    *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "COTURN_HOST still uses example.com; set your own name" ;;
  esac

  # The relay runs unprivileged: no ports below 1024.
  [ "$COTURN_PORT" -ge 1024 ] || die "COTURN_PORT must be a port number from 1024 to 65535, got '$COTURN_PORT'"
  [[ "$COTURN_RELAY_PORTS" =~ ^([0-9]+)-([0-9]+)$ ]]
  COTURN_MIN_PORT="${BASH_REMATCH[1]}"; COTURN_MAX_PORT="${BASH_REMATCH[2]}"
  [ "$COTURN_MIN_PORT" -ge 1024 ] \
    || die "COTURN_RELAY_PORTS must lie within 1024-65535 with the lower port first, got '$COTURN_RELAY_PORTS'"
  if [ "$COTURN_PORT" -ge "$COTURN_MIN_PORT" ] && [ "$COTURN_PORT" -le "$COTURN_MAX_PORT" ]; then
    die "COTURN_PORT ($COTURN_PORT) must not lie inside COTURN_RELAY_PORTS ($COTURN_RELAY_PORTS)"
  fi

  local count=$((COTURN_MAX_PORT - COTURN_MIN_PORT + 1))
  if [ "$COTURN_NETWORK" = bridge ] && [ "$count" -gt 1000 ]; then
    warn "COTURN_NETWORK=bridge publishes each relay port through Docker; $count ports is a lot. Consider a smaller COTURN_RELAY_PORTS or COTURN_NETWORK=host."
  fi

  # 'detect' asks a public DNS service for this network's address each time
  # the relay starts. A DNS name is resolved when the relay starts and then
  # followed: the relay restarts itself when the name's address changes. An
  # address is used as given: one address, or coturn's 'public/private' pair.
  # (The value itself is checked by its kind, externalip.)
  case "$COTURN_EXTERNAL_IP" in
    detect) COTURN_EXTERNAL_MODE=detect ;;
    *:*) COTURN_EXTERNAL_MODE=address ;;
    *[!0-9./]*) COTURN_EXTERNAL_MODE=name ;;
    *) COTURN_EXTERNAL_MODE=address ;;
  esac
}

# The iMessage bridge's own settings (IMESSAGE_SETTINGS). Checked here, before
# anything starts, so a missing value stops 'up' with a clear message.
load_imessage_config() {
  local v missing="" rest host
  case " $BRIDGES " in *" imessage "*) ;; *) return 0 ;; esac

  # (The password may be kept in the secrets folder: check_secret_settings.)
  for v in $IMESSAGE_SETTINGS; do
    [ -n "${!v}" ] || { [ "$v" = BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD ] && secret_setting_maybe_kept "$v"; } || missing="$missing $v"
  done
  [ -z "$missing" ] || die "BRIDGE_IMESSAGE=true also needs:$missing
  The bridge runs on this server and reaches iMessage through BlueBubbles Server
  on a Mac. See integrations.example.env and docs/bridges/imessage.md."

  # The bridge only uses the scheme, host and port of this address.
  case "$BRIDGE_IMESSAGE_BLUEBUBBLES_URL" in
    http://?*|https://?*) ;;
    *) die "BRIDGE_IMESSAGE_BLUEBUBBLES_URL must start with http:// or https:// (got '$BRIDGE_IMESSAGE_BLUEBUBBLES_URL')" ;;
  esac
  rest="${BRIDGE_IMESSAGE_BLUEBUBBLES_URL#*://}"; host="${rest%%/*}"
  case "${rest#"$host"}" in ''|/) ;; *)
    die "BRIDGE_IMESSAGE_BLUEBUBBLES_URL must be just scheme, host and port, like http://192.0.2.10:1234 (the bridge ignores any path; got '$BRIDGE_IMESSAGE_BLUEBUBBLES_URL')" ;;
  esac
  case "$host" in ''|*[[:space:]?#@]*) die "BRIDGE_IMESSAGE_BLUEBUBBLES_URL has no usable host (got '$BRIDGE_IMESSAGE_BLUEBUBBLES_URL')" ;; esac
  case "$host" in localhost|localhost:*|127.*|0.0.0.0|0.0.0.0:*|'[::1]'|'[::1]:'*)
    die "BRIDGE_IMESSAGE_BLUEBUBBLES_URL points at '$host', which inside the bridge's container is the container itself. Use the Mac's address as this server sees it, for example its LAN address." ;;
  esac
  return 0
}

# Who may use the bridges (docs/bridges/README.md, "Who may use a bridge"):
# what a bridge's framework cannot do is refused here, before anything
# changes, whether the bridge is switched on or not.
load_bridge_access_config() {
  local b n u
  for b in $KNOWN_BRIDGES; do
    n="$(bridge_var "$b" "")"; n="${n%_}"
    case "$(bridge_framework "$b")" in
      imessage)
        for u in USERS ADMINS; do
          [ "$(setting_source "${n}_$u")" = "eigenmatrix's default" ] \
            || die "${n}_$u: the iMessage bridge serves one account, BRIDGE_IMESSAGE_USER, and has no list of users or admins; take ${n}_$u out of $(setting_source "${n}_$u")"
        done
        [ "$(bridge_setting "$b" RELAY)" != true ] \
          || die "${n}_RELAY=true: the iMessage bridge's relay mode is not offered by eigenmatrix (it would send other people's messages through the one Apple ID on the Mac); take it out of $(setting_source "${n}_RELAY")" ;;
      discord)
        [ "$(bridge_setting "$b" RELAY)" != true ] \
          || die "${n}_RELAY=true: the Discord bridge has no relay switch; it relays through Discord webhooks, which any user of the bridge allowed to manage webhooks on Discord can set up (docs/bridges/discord.md). Take it out of $(setting_source "${n}_RELAY")"
        [ "$(bridge_history "$b")" != recent ] \
          || die "${n}_HISTORY=recent: the Discord bridge has no amount of its own to import; set none or a number of messages (each new room, thread or direct chat gets up to that many)" ;;
      irc)
        for u in USERS ADMINS HISTORY; do
          [ "$(setting_source "${n}_$u")" = "eigenmatrix's default" ] \
            || die "${n}_$u: Heisenbridge (irc) is managed in its Matrix admin room (@heisenbridge:$MATRIX_SERVER_NAME) and uses BRIDGE_IRC_OWNER instead of mautrix $u; take ${n}_$u out of $(setting_source "${n}_$u")"
        done
        [ "$(bridge_setting "$b" RELAY)" != true ] \
          || die "${n}_RELAY=true: Heisenbridge (irc) configures relaybot rooms inside Matrix; take ${n}_RELAY out of $(setting_source "${n}_RELAY")" ;;
      email)
        [ "$(setting_source "${n}_USERS")" = "eigenmatrix's default" ] \
          || die "${n}_USERS: Postmoogle (email) manages allowed users in Matrix (!pm users) and uses BRIDGE_EMAIL_ADMINS / BRIDGE_ADMIN for admins; take ${n}_USERS out of $(setting_source "${n}_USERS")"
        [ "$(bridge_setting "$b" RELAY)" != true ] \
          || die "${n}_RELAY=true: Postmoogle (email) uses BRIDGE_EMAIL_RELAY_HOST for outbound SMTP relays rather than mautrix relay mode; take ${n}_RELAY out of $(setting_source "${n}_RELAY")"
        [ "$(setting_source "${n}_HISTORY")" = "eigenmatrix's default" ] \
          || die "${n}_HISTORY: Postmoogle (email) bridges new SMTP mail and has no mautrix history backfill setting; take ${n}_HISTORY out of $(setting_source "${n}_HISTORY")" ;;
    esac
    if ! bridge_encryption_can "$b"; then
      local ev; ev="$(bridge_setting "$b" ENCRYPTION)"
      if [ "$ev" = on ] || [ "$ev" = required ]; then
        if [ "$b" = imessage ]; then
          die "${n}_ENCRYPTION=$ev: the iMessage bridge does not support MSC4190 and cannot use managed encryption (especially under AUTH=mas); take it out of $(setting_source "${n}_ENCRYPTION")"
        elif [ "$b" = email ]; then
          die "${n}_ENCRYPTION=$ev: Postmoogle (email) manages room encryption natively with its own crypto store rather than mautrix MSC4190; take ${n}_ENCRYPTION out of $(setting_source "${n}_ENCRYPTION")"
        else
          die "${n}_ENCRYPTION=$ev: upstream does not implement end-to-end encryption for the $b bridge; take it out of $(setting_source "${n}_ENCRYPTION")"
        fi
      fi
      case " $BRIDGES " in
        *" $b "*)
          if [ "$(bridge_encryption "$b")" != off ]; then
            local _why="not implemented upstream"
            [ "$b" != imessage ] || _why="no MSC4190; incompatible with AUTH=mas"
            [ "$b" != email ] || _why="uses native bot E2EE instead of mautrix MSC4190"
            die "BRIDGE_ENCRYPTION=$BRIDGE_ENCRYPTION applies to bridge '$b', which does not support managed encryption ($_why). Set ${n}_ENCRYPTION=off in $INTEGRATIONS_FILE to leave '$b' without mautrix MSC4190 while keeping BRIDGE_ENCRYPTION=$BRIDGE_ENCRYPTION for other bridges"
          fi ;;
      esac
    fi
  done
  # eigenmatrix's own account is never one another service may act as.
  while IFS= read -r u; do
    [ "$u" != "@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME" ] \
      || die "BRIDGE_DOUBLE_PUPPET_USERS names $u, eigenmatrix's own account for the admin API; no bridge may act as it. Take it out of $(setting_source BRIDGE_DOUBLE_PUPPET_USERS)"
  done < <(list_items "$BRIDGE_DOUBLE_PUPPET_USERS")
  return 0
}

# The Telegram bridge logs in to Telegram as an application of the
# operator's own: BRIDGE_TELEGRAM_API_ID here, its api_hash kept in the
# secrets folder (checked once that is open: check_secret_settings).
TELEGRAM_APPS="https://my.telegram.org/apps"
load_telegram_config() {
  case " $BRIDGES " in *" telegram "*) ;; *) return 0 ;; esac
  [ -n "$BRIDGE_TELEGRAM_API_ID" ] || die "BRIDGE_TELEGRAM=true also needs BRIDGE_TELEGRAM_API_ID in $INTEGRATIONS_FILE, and BRIDGE_TELEGRAM_API_HASH kept in the secrets folder ('eigenmatrix secrets set BRIDGE_TELEGRAM_API_HASH'): the api_id and api_hash of an application of your own, made at $TELEGRAM_APPS. See docs/bridges/telegram.md"
}

# Heisenbridge (irc) configuration.
bridge_irc_owner() {
  if [ -n "$BRIDGE_IRC_OWNER" ]; then echo "$BRIDGE_IRC_OWNER"; return 0; fi
  local item
  while IFS= read -r item; do
    case "$item" in @*:*) echo "$item"; return 0 ;; esac
  done < <(list_items "$BRIDGE_ADMIN")
}

load_irc_config() {
  case " $BRIDGES " in *" irc "*) ;; *) return 0 ;; esac
  [ "$BRIDGE_IRC_PORT" -ge 1024 ] || die "BRIDGE_IRC_PORT=$BRIDGE_IRC_PORT must be 1024 or higher (Heisenbridge runs as RUN_UID, not root)"
  return 0
}

# Postmoogle (email) configuration.
bridge_email_domain() {
  if [ -n "$BRIDGE_EMAIL_DOMAIN" ]; then echo "$BRIDGE_EMAIL_DOMAIN"; else echo "${MATRIX_SERVER_NAME%%:*}"; fi
}

load_email_bridge_config() {
  case " $BRIDGES " in *" email "*) ;; *) return 0 ;; esac
  [ "$AUTH" != mas ] || die "BRIDGE_EMAIL=true (Postmoogle) logs in with a Matrix bot password and is not supported with AUTH=mas; use AUTH=synapse or disable BRIDGE_EMAIL"
  [ "$BRIDGE_EMAIL_SMTP_PORT" -ge 1024 ] || die "BRIDGE_EMAIL_SMTP_PORT=$BRIDGE_EMAIL_SMTP_PORT must be 1024 or higher (Postmoogle runs as RUN_UID, not root)"
  [ "$BRIDGE_EMAIL_MAX_SIZE" -ge 1 ] || die "BRIDGE_EMAIL_MAX_SIZE=$BRIDGE_EMAIL_MAX_SIZE must be at least 1 (MB)"
  if [ -n "$BRIDGE_EMAIL_DOMAIN" ]; then
    case "$BRIDGE_EMAIL_DOMAIN" in
      *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "BRIDGE_EMAIL_DOMAIN still uses example.com; set your own domain" ;;
    esac
  fi
  if [ -n "$BRIDGE_EMAIL_RELAY_USERNAME" ] && [ -z "$BRIDGE_EMAIL_RELAY_HOST" ]; then
    die "BRIDGE_EMAIL_RELAY_USERNAME is set, but BRIDGE_EMAIL_RELAY_HOST is empty"
  fi
  if [ "$ENABLE_CALLS" = true ] && (( 10#$BRIDGE_EMAIL_SMTP_PORT == 10#$CALLS_TCP_PORT )); then
    die "BRIDGE_EMAIL_SMTP_PORT=$BRIDGE_EMAIL_SMTP_PORT collides with CALLS_TCP_PORT=$CALLS_TCP_PORT; pick another port"
  fi
  if [ "$ENABLE_COTURN" = true ] && (( 10#$BRIDGE_EMAIL_SMTP_PORT == 10#$COTURN_PORT )); then
    die "BRIDGE_EMAIL_SMTP_PORT=$BRIDGE_EMAIL_SMTP_PORT collides with COTURN_PORT=$COTURN_PORT; pick another port"
  fi
  return 0
}

# Webhooks into rooms (matrix-hookshot, generic webhooks). Checked here, so a
# setting that cannot work stops 'up' before anything changes.
load_webhooks_config() {
  SET_WEBHOOKS_IMAGE="$WEBHOOKS_IMAGE"; SET_WEBHOOKS_VERSION="$WEBHOOKS_VERSION"
  WEBHOOKS_IMAGE=""
  if [ "$ENABLE_WEBHOOKS" != true ]; then
    if [ "$WEBHOOKS_GITHUB" = true ] || [ "$WEBHOOKS_GITLAB" = true ] || [ "$WEBHOOKS_JIRA" = true ]; then
      die "WEBHOOKS_GITHUB, WEBHOOKS_GITLAB, and WEBHOOKS_JIRA require ENABLE_WEBHOOKS=true in $INTEGRATIONS_FILE"
    fi
    return 0
  fi

  [ -n "$WEBHOOKS_HOST" ] || die "ENABLE_WEBHOOKS=true needs WEBHOOKS_HOST (the public host name the webhook URLs use, for example hooks.$MATRIX_SERVER_NAME)"
  case "$WEBHOOKS_HOST" in
    *.*) ;;
    *) die "WEBHOOKS_HOST must be a full DNS name, like hooks.$MATRIX_SERVER_NAME (got '$WEBHOOKS_HOST')" ;;
  esac
  case "$WEBHOOKS_HOST" in
    *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "WEBHOOKS_HOST still uses example.com; set your own name" ;;
  esac
  if [ "$WEBHOOKS_GITHUB" = true ]; then
    [ -n "$WEBHOOKS_GITHUB_APP_ID" ] || die "WEBHOOKS_GITHUB=true needs WEBHOOKS_GITHUB_APP_ID in $INTEGRATIONS_FILE"
    if [ -n "$WEBHOOKS_GITHUB_KEY_FILE" ]; then
      case "$WEBHOOKS_GITHUB_KEY_FILE" in /*) ;; *) WEBHOOKS_GITHUB_KEY_FILE="$SELF_DIR/${WEBHOOKS_GITHUB_KEY_FILE#./}" ;; esac
      [ -f "$WEBHOOKS_GITHUB_KEY_FILE" ] && [ ! -L "$WEBHOOKS_GITHUB_KEY_FILE" ] && [ -s "$WEBHOOKS_GITHUB_KEY_FILE" ] \
        || die "WEBHOOKS_GITHUB_KEY_FILE=$WEBHOOKS_GITHUB_KEY_FILE must be an existing, non-empty regular PEM file"
    fi
  fi
  if [ "$WEBHOOKS_GITLAB" = true ]; then
    [ -n "$WEBHOOKS_GITLAB_URL" ] || die "WEBHOOKS_GITLAB=true needs WEBHOOKS_GITLAB_URL in $INTEGRATIONS_FILE"
  fi
  # The other ports this stack publishes on the same address.
  local v
  for v in SYNAPSE_PORT $([ "$ENABLE_ELEMENT" != true ] || echo ELEMENT_PORT) \
           $([ "$ENABLE_WELLKNOWN" != true ] || echo WELLKNOWN_PORT) $([ "$ENABLE_CALLS" != true ] || echo CALLS_PORT); do
    [ "${!v}" != "$WEBHOOKS_PORT" ] || die "WEBHOOKS_PORT=$WEBHOOKS_PORT is already used by $v; pick another port"
  done
  return 0
}

# Ecosystem services: Draupnir, Sygnal, ntfy, Maubot (+ Forgejo Bot), Baibot.
# Checked here so invalid combinations, duplicate hosts, or bad values stop
# before anything changes.
SET_DRAUPNIR_IMAGE=""; SET_SYGNAL_IMAGE=""; SET_NTFY_IMAGE=""; SET_MAUBOT_IMAGE=""; SET_AI_BOT_IMAGE=""
SET_FETCHERY_BOT_IMAGE=""; SET_FETCHERY_BOT_VERSION=""
SET_MUSIC_BOT_IMAGE=""; SET_MUSIC_BOT_VERSION=""
load_ecosystem_config() {
  SET_DRAUPNIR_IMAGE="$DRAUPNIR_IMAGE"; DRAUPNIR_IMAGE=""
  SET_SYGNAL_IMAGE="$SYGNAL_IMAGE";     SYGNAL_IMAGE=""
  SET_NTFY_IMAGE="$NTFY_IMAGE";         NTFY_IMAGE=""
  SET_MAUBOT_IMAGE="$MAUBOT_IMAGE";     MAUBOT_IMAGE=""
  SET_AI_BOT_IMAGE="$AI_BOT_IMAGE";     AI_BOT_IMAGE=""
  SET_FETCHERY_BOT_IMAGE="$FETCHERY_BOT_IMAGE"; FETCHERY_BOT_IMAGE=""
  SET_FETCHERY_BOT_VERSION="$FETCHERY_BOT_VERSION"
  SET_MUSIC_BOT_IMAGE="$MUSIC_BOT_IMAGE"; MUSIC_BOT_IMAGE=""
  SET_MUSIC_BOT_VERSION="$MUSIC_BOT_VERSION"

  local -A seen_host=()
  seen_host[${MATRIX_HOMESERVER_HOST,,}]="MATRIX_HOMESERVER_HOST"
  [ "$ENABLE_ELEMENT" != true ] || [ -z "$ELEMENT_HOST" ] || seen_host[${ELEMENT_HOST,,}]="ELEMENT_HOST"
  [ "$AUTH" != mas ] || [ -z "$MAS_HOST" ] || seen_host[${MAS_HOST,,}]="MAS_HOST"
  [ "$ENABLE_CALLS" != true ] || [ -z "$CALLS_HOST" ] || seen_host[${CALLS_HOST,,}]="CALLS_HOST"
  [ "$ENABLE_COTURN" != true ] || [ -z "$COTURN_HOST" ] || seen_host[${COTURN_HOST,,}]="COTURN_HOST"
  [ "$ENABLE_WEBHOOKS" != true ] || [ -z "$WEBHOOKS_HOST" ] || seen_host[${WEBHOOKS_HOST,,}]="WEBHOOKS_HOST"

  local _check_host
  _check_host() {
    local var="$1" val="$2" example="$3" hl
    [ -n "$val" ] || die "${var%_HOST} is enabled and needs $var (for example $example.${MATRIX_SERVER_NAME%%:*})"
    case "$val" in
      *.*) ;;
      *) die "$var must be a full DNS name, like $example.${MATRIX_SERVER_NAME%%:*} (got '$val')" ;;
    esac
    hl="${val,,}"
    case "$hl" in
      *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "$var still uses example.com; set your own name" ;;
    esac
    if [ -n "${seen_host[$hl]:-}" ]; then
      die "$var=$val is already used by ${seen_host[$hl]}: every enabled service needs a unique hostname"
    fi
    seen_host[$hl]="$var"
  }

  if [ "$ENABLE_DRAUPNIR" = true ]; then
    [ "$AUTH" != mas ] || die "ENABLE_DRAUPNIR=true provisions its Synapse admin bot via Synapse Admin API login and is not supported with AUTH=mas; use AUTH=synapse or disable ENABLE_DRAUPNIR"
    [[ $DRAUPNIR_USERNAME =~ ^[a-z0-9._=-]+$ ]] \
      || die "DRAUPNIR_USERNAME must be a valid Matrix localpart (lowercase letters, digits, . _ = -; got '$DRAUPNIR_USERNAME')"
    [ "$DRAUPNIR_USERNAME" != "$EIGENMATRIX_ADMIN_USER" ] \
      || die "DRAUPNIR_USERNAME=$DRAUPNIR_USERNAME must differ from EIGENMATRIX_ADMIN_USER ($EIGENMATRIX_ADMIN_USER)"
    if [ -n "$DRAUPNIR_MANAGEMENT_ROOM" ]; then
      [[ $DRAUPNIR_MANAGEMENT_ROOM != *[[:space:][:cntrl:]]* ]] && { [[ $DRAUPNIR_MANAGEMENT_ROOM =~ ^![A-Za-z0-9._=/-]+(:[A-Za-z0-9.:-]+)?$ ]] || [[ $DRAUPNIR_MANAGEMENT_ROOM =~ ^#[^:[:space:][:cntrl:]]+:[^[:space:][:cntrl:]]+$ ]]; } \
        || die "DRAUPNIR_MANAGEMENT_ROOM must be a Matrix room ID (!id or !id:server) or alias (#alias:server), got '$DRAUPNIR_MANAGEMENT_ROOM'"
    fi
  fi

  if [ "$ENABLE_SYGNAL" = true ]; then
    _check_host SYGNAL_HOST "$SYGNAL_HOST" push
  fi

  if [ "$ENABLE_NTFY" = true ]; then
    _check_host NTFY_HOST "$NTFY_HOST" ntfy
    if [ -n "$NTFY_UPSTREAM_BASE_URL" ]; then
      [[ $NTFY_UPSTREAM_BASE_URL != *[[:cntrl:]]* ]] || die "NTFY_UPSTREAM_BASE_URL must not contain control characters"
    fi
  fi

  if [ "$ENABLE_FORGEJO_BOT" = true ]; then
    [ "$ENABLE_MAUBOT" = true ] \
      || die "ENABLE_FORGEJO_BOT=true requires ENABLE_MAUBOT=true in $INTEGRATIONS_FILE"
    [ -n "$FORGEJO_URL" ] || die "ENABLE_FORGEJO_BOT=true needs FORGEJO_URL in $INTEGRATIONS_FILE (for example https://git.${MATRIX_SERVER_NAME%%:*})"
    [[ $FORGEJO_URL != *[[:cntrl:]]* ]] || die "FORGEJO_URL must not contain control characters"
    [ -n "$FORGEJO_OAUTH_CLIENT_ID" ] || die "ENABLE_FORGEJO_BOT=true needs FORGEJO_OAUTH_CLIENT_ID in $INTEGRATIONS_FILE"
    [[ $FORGEJO_OAUTH_CLIENT_ID != *[[:cntrl:]]* ]] || die "FORGEJO_OAUTH_CLIENT_ID must not contain control characters"
  fi

  if [ "$ENABLE_MAUBOT" = true ]; then
    _check_host MAUBOT_HOST "$MAUBOT_HOST" maubot
    [[ $MAUBOT_ADMIN_USER =~ ^[A-Za-z0-9._-]+$ ]] \
      || die "MAUBOT_ADMIN_USER must contain only letters, digits, . _ - (got '$MAUBOT_ADMIN_USER')"
    [ "$MAUBOT_ADMIN_USER" != root ] \
      || die "MAUBOT_ADMIN_USER must not be 'root' (Maubot reserves root without password login); use another username such as admin"
  fi

  if [ "$ENABLE_AI_BOT" = true ]; then
    [ "$AUTH" != mas ] || die "ENABLE_AI_BOT=true (Baibot) logs in with a Matrix bot password and is not supported with AUTH=mas; use AUTH=synapse or disable ENABLE_AI_BOT"
    [ "$PASSWORDS" = true ] || die "ENABLE_AI_BOT=true (Baibot) logs in with a Matrix bot password and requires PASSWORDS=true with AUTH=synapse; set PASSWORDS=true or disable ENABLE_AI_BOT"
    [[ $AI_BOT_USERNAME =~ ^[a-z0-9._=-]+$ ]] \
      || die "AI_BOT_USERNAME must be a valid Matrix localpart (lowercase letters, digits, . _ = -; got '$AI_BOT_USERNAME')"
    [ "$AI_BOT_USERNAME" != "$EIGENMATRIX_ADMIN_USER" ] \
      || die "AI_BOT_USERNAME=$AI_BOT_USERNAME must differ from EIGENMATRIX_ADMIN_USER ($EIGENMATRIX_ADMIN_USER)"
    if [ "$ENABLE_DRAUPNIR" = true ] && [ "$AI_BOT_USERNAME" = "$DRAUPNIR_USERNAME" ]; then
      die "AI_BOT_USERNAME=$AI_BOT_USERNAME collides with DRAUPNIR_USERNAME=$DRAUPNIR_USERNAME; pick distinct localparts"
    fi
    [ -n "$AI_BOT_MODEL" ] || die "ENABLE_AI_BOT=true needs AI_BOT_MODEL in $INTEGRATIONS_FILE"
    [[ $AI_BOT_MODEL != *[[:cntrl:]]* ]] || die "AI_BOT_MODEL must not contain control characters"
    case "$AI_BOT_PROVIDER" in
      ollama|openai-compatible)
        [ -n "$AI_BOT_BASE_URL" ] || die "ENABLE_AI_BOT=true with AI_BOT_PROVIDER=$AI_BOT_PROVIDER requires AI_BOT_BASE_URL in $INTEGRATIONS_FILE" ;;
      anthropic)
        if [ -n "$AI_BOT_BASE_URL" ] && [[ ${AI_BOT_BASE_URL%/} != */v1 ]]; then
          die "AI_BOT_BASE_URL for AI_BOT_PROVIDER=anthropic must end with /v1 (got '$AI_BOT_BASE_URL')"
        fi ;;
    esac
    if [ -n "$AI_BOT_BASE_URL" ]; then
      [[ $AI_BOT_BASE_URL != *[[:cntrl:]]* ]] || die "AI_BOT_BASE_URL must not contain control characters"
    fi
    if [ -n "$AI_BOT_ALLOWED_USERS" ]; then
      local _pat _pat_count=0
      while IFS= read -r _pat; do
        [ -n "$_pat" ] || continue
        _pat_count=$((_pat_count + 1))
        case "$_pat" in
          @*:?*) ;;
          *) die "AI_BOT_ALLOWED_USERS pattern '$_pat' must be a fully-qualified Matrix user pattern starting with @ (for example @*:$MATRIX_SERVER_NAME or @alice:$MATRIX_SERVER_NAME)" ;;
        esac
      done < <(list_items "$AI_BOT_ALLOWED_USERS")
      [ "$_pat_count" -gt 0 ] || die "AI_BOT_ALLOWED_USERS is set but contains no Matrix user patterns; unset it to allow local server users (@*:$MATRIX_SERVER_NAME) or provide one or more @user:server patterns"
    fi
  fi

  if [ "$ENABLE_FETCHERY_BOT" = true ]; then
    [[ $FETCHERY_BOT_USERNAME =~ ^[a-z0-9._=-]+$ ]] \
      || die "FETCHERY_BOT_USERNAME must be a valid Matrix localpart (lowercase letters, digits, . _ = -; got '$FETCHERY_BOT_USERNAME')"
    [ "$FETCHERY_BOT_USERNAME" != "$EIGENMATRIX_ADMIN_USER" ] \
      || die "FETCHERY_BOT_USERNAME=$FETCHERY_BOT_USERNAME must differ from EIGENMATRIX_ADMIN_USER ($EIGENMATRIX_ADMIN_USER)"
    if [ "$ENABLE_DRAUPNIR" = true ] && [ "$FETCHERY_BOT_USERNAME" = "$DRAUPNIR_USERNAME" ]; then
      die "FETCHERY_BOT_USERNAME=$FETCHERY_BOT_USERNAME collides with DRAUPNIR_USERNAME=$DRAUPNIR_USERNAME; pick distinct localparts"
    fi
    if [ "$ENABLE_AI_BOT" = true ] && [ "$FETCHERY_BOT_USERNAME" = "$AI_BOT_USERNAME" ]; then
      die "FETCHERY_BOT_USERNAME=$FETCHERY_BOT_USERNAME collides with AI_BOT_USERNAME=$AI_BOT_USERNAME; pick distinct localparts"
    fi
    [ -n "$FETCHERY_URL" ] || die "ENABLE_FETCHERY_BOT=true requires FETCHERY_URL in $INTEGRATIONS_FILE (for example http://fetchery:8000 or https://fetchery.${MATRIX_SERVER_NAME%%:*})"
    [[ $FETCHERY_URL != *[[:space:][:cntrl:]]* ]] && [[ $FETCHERY_URL =~ ^https?:// ]] \
      || die "FETCHERY_URL must start with http:// or https:// without whitespace or control characters (got '$FETCHERY_URL')"
    if [ -n "$FETCHERY_PUBLIC_URL" ]; then
      [[ $FETCHERY_PUBLIC_URL != *[[:space:][:cntrl:]]* ]] && [[ $FETCHERY_PUBLIC_URL =~ ^https?:// ]] \
        || die "FETCHERY_PUBLIC_URL must start with http:// or https:// without whitespace or control characters (got '$FETCHERY_PUBLIC_URL')"
    fi
    if [ -n "$FETCHERY_NETWORK" ]; then
      [[ $FETCHERY_NETWORK != *[[:space:][:cntrl:]]* ]] || die "FETCHERY_NETWORK must not contain whitespace or control characters"
      case "$FETCHERY_NETWORK" in
        bridge|host|none)
          die "FETCHERY_NETWORK=$FETCHERY_NETWORK is one of Docker's built-in networks, where containers have no custom DNS names. Use a dedicated user-defined Docker network shared with Fetchery" ;;
        "${COMPOSE_PROJECT}_default"|"${COMPOSE_PROJECT}_musicbot")
          die "FETCHERY_NETWORK=$FETCHERY_NETWORK is this stack's own network; name the external Fetchery network instead, or leave FETCHERY_NETWORK unset" ;;
      esac
      if [ -n "$PROXY_NETWORK" ] && [ "$FETCHERY_NETWORK" = "$PROXY_NETWORK" ]; then
        die "FETCHERY_NETWORK=$FETCHERY_NETWORK cannot be the same as PROXY_NETWORK: use a dedicated Docker network shared with Fetchery"
      fi
      if [ -n "$REDIS_NETWORK" ] && [ "$FETCHERY_NETWORK" = "$REDIS_NETWORK" ]; then
        die "FETCHERY_NETWORK=$FETCHERY_NETWORK cannot be the same as REDIS_NETWORK: use a dedicated Docker network shared with Fetchery"
      fi
    fi
    if [ -n "$FETCHERY_BOT_NOTIFY_ROOM" ]; then
      [[ $FETCHERY_BOT_NOTIFY_ROOM != *[[:space:][:cntrl:]]* ]] && { [[ $FETCHERY_BOT_NOTIFY_ROOM =~ ^![A-Za-z0-9._=/-]+(:[A-Za-z0-9.:-]+)?$ ]] || [[ $FETCHERY_BOT_NOTIFY_ROOM =~ ^#[^:[:space:][:cntrl:]]+:[^[:space:][:cntrl:]]+$ ]]; } \
        || die "FETCHERY_BOT_NOTIFY_ROOM must be a Matrix room ID (!id or !id:server) or alias (#alias:server), got '$FETCHERY_BOT_NOTIFY_ROOM'"
    fi
    if [ -n "$FETCHERY_BOT_APPROVERS_ROOM" ]; then
      [[ $FETCHERY_BOT_APPROVERS_ROOM != *[[:space:][:cntrl:]]* ]] && { [[ $FETCHERY_BOT_APPROVERS_ROOM =~ ^![A-Za-z0-9._=/-]+(:[A-Za-z0-9.:-]+)?$ ]] || [[ $FETCHERY_BOT_APPROVERS_ROOM =~ ^#[^:[:space:][:cntrl:]]+:[^[:space:][:cntrl:]]+$ ]]; } \
        || die "FETCHERY_BOT_APPROVERS_ROOM must be a Matrix room ID (!id or !id:server) or alias (#alias:server), got '$FETCHERY_BOT_APPROVERS_ROOM'"
    fi
    if [ -n "$FETCHERY_BOT_ALLOWED_ROOMS" ]; then
      local _fb_rooms=() _fb_r _fb_rcount=0
      IFS=',' read -r -a _fb_rooms <<<"$FETCHERY_BOT_ALLOWED_ROOMS"
      for _fb_r in "${_fb_rooms[@]}"; do
        _fb_r="${_fb_r#"${_fb_r%%[![:space:]]*}"}"
        _fb_r="${_fb_r%"${_fb_r##*[![:space:]]}"}"
        [ -n "$_fb_r" ] || continue
        _fb_rcount=$((_fb_rcount + 1))
        [[ $_fb_r != *[[:space:][:cntrl:]]* ]] && [[ $_fb_r =~ ^![A-Za-z0-9._=/-]+(:[A-Za-z0-9.:-]+)?$ ]] \
          || die "FETCHERY_BOT_ALLOWED_ROOMS entry '$_fb_r' must be a Matrix room ID (!id or !id:server)"
      done
      [ "$_fb_rcount" -gt 0 ] || die "FETCHERY_BOT_ALLOWED_ROOMS is set but contains no Matrix room IDs"
    fi
    if [ -n "$FETCHERY_BOT_ALLOWED_SENDERS" ]; then
      local _fb_senders=() _fb_s _fb_scount=0
      IFS=',' read -r -a _fb_senders <<<"$FETCHERY_BOT_ALLOWED_SENDERS"
      for _fb_s in "${_fb_senders[@]}"; do
        _fb_s="${_fb_s#"${_fb_s%%[![:space:]]*}"}"
        _fb_s="${_fb_s%"${_fb_s##*[![:space:]]}"}"
        [ -n "$_fb_s" ] || continue
        _fb_scount=$((_fb_scount + 1))
        [[ $_fb_s != *[[:space:][:cntrl:]]* ]] && { [[ $_fb_s =~ ^@[A-Za-z0-9._=/+-]+:[^[:space:][:cntrl:]]+$ ]] || [[ $_fb_s =~ ^:[^[:space:][:cntrl:]]+$ ]]; } \
          || die "FETCHERY_BOT_ALLOWED_SENDERS entry '$_fb_s' must be @user:server or :domain (for example :$MATRIX_SERVER_NAME)"
      done
      [ "$_fb_scount" -gt 0 ] || die "FETCHERY_BOT_ALLOWED_SENDERS is set but contains no allowed sender entries"
    fi
  fi

  if [ "$ENABLE_MUSIC_BOT" = true ]; then
    [ "$ENABLE_CALLS" = true ] \
      || die "ENABLE_MUSIC_BOT=true requires ENABLE_CALLS=true in $CONFIG_FILE (Matrix Music Bot streams into Element Call / LiveKit rooms); enable ENABLE_CALLS=true or disable ENABLE_MUSIC_BOT"
    [[ $MUSIC_BOT_USERNAME =~ ^[a-z0-9._=-]+$ ]] \
      || die "MUSIC_BOT_USERNAME must be a valid Matrix localpart (lowercase letters, digits, . _ = -; got '$MUSIC_BOT_USERNAME')"
    [ "$MUSIC_BOT_USERNAME" != "$EIGENMATRIX_ADMIN_USER" ] \
      || die "MUSIC_BOT_USERNAME=$MUSIC_BOT_USERNAME must differ from EIGENMATRIX_ADMIN_USER ($EIGENMATRIX_ADMIN_USER)"
    if [ "$ENABLE_DRAUPNIR" = true ] && [ "$MUSIC_BOT_USERNAME" = "$DRAUPNIR_USERNAME" ]; then
      die "MUSIC_BOT_USERNAME=$MUSIC_BOT_USERNAME collides with DRAUPNIR_USERNAME=$DRAUPNIR_USERNAME; pick distinct localparts"
    fi
    if [ "$ENABLE_AI_BOT" = true ] && [ "$MUSIC_BOT_USERNAME" = "$AI_BOT_USERNAME" ]; then
      die "MUSIC_BOT_USERNAME=$MUSIC_BOT_USERNAME collides with AI_BOT_USERNAME=$AI_BOT_USERNAME; pick distinct localparts"
    fi
    if [ "$ENABLE_FETCHERY_BOT" = true ] && [ "$MUSIC_BOT_USERNAME" = "$FETCHERY_BOT_USERNAME" ]; then
      die "MUSIC_BOT_USERNAME=$MUSIC_BOT_USERNAME collides with FETCHERY_BOT_USERNAME=$FETCHERY_BOT_USERNAME; pick distinct localparts"
    fi
    (( 10#$MUSIC_BOT_CACHE_MAX_MB >= 200 && 10#$MUSIC_BOT_CACHE_MAX_MB <= 10240 )) \
      || die "MUSIC_BOT_CACHE_MAX_MB must be between 200 and 10240 MiB (got '$MUSIC_BOT_CACHE_MAX_MB')"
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
      [[ $MUSIC_BOT_MEDIA_NETWORK != *[[:space:][:cntrl:]]* ]] || die "MUSIC_BOT_MEDIA_NETWORK must not contain whitespace or control characters"
      case "$MUSIC_BOT_MEDIA_NETWORK" in
        bridge|host|none)
          die "MUSIC_BOT_MEDIA_NETWORK=$MUSIC_BOT_MEDIA_NETWORK is one of Docker's built-in networks, where containers have no custom DNS names. Use a dedicated user-defined Docker network shared with your media server" ;;
        "${COMPOSE_PROJECT}_default"|"${COMPOSE_PROJECT}_musicbot")
          die "MUSIC_BOT_MEDIA_NETWORK=$MUSIC_BOT_MEDIA_NETWORK is this stack's own network; name the external media network instead, or leave MUSIC_BOT_MEDIA_NETWORK unset" ;;
      esac
      if [ -n "$PROXY_NETWORK" ] && [ "$MUSIC_BOT_MEDIA_NETWORK" = "$PROXY_NETWORK" ]; then
        die "MUSIC_BOT_MEDIA_NETWORK=$MUSIC_BOT_MEDIA_NETWORK cannot be the same as PROXY_NETWORK: music-bot stays isolated from PROXY_NETWORK"
      fi
      if [ -n "$REDIS_NETWORK" ] && [ "$MUSIC_BOT_MEDIA_NETWORK" = "$REDIS_NETWORK" ]; then
        die "MUSIC_BOT_MEDIA_NETWORK=$MUSIC_BOT_MEDIA_NETWORK cannot be the same as REDIS_NETWORK: music-bot stays isolated from Synapse's Redis network"
      fi
    fi
  fi
  return 0
}

# Sign-in through the Matrix Authentication Service (AUTH=mas; see the "sign-in"
# section below). Settings that cannot work together stop 'up' here, before
# anything changes. With AUTH=synapse (the default) nothing of this is read.
load_mas_config() {
  SET_MAS_IMAGE="$MAS_IMAGE"; SET_MAS_VERSION="$MAS_VERSION"
  MAS_IMAGE=""
  [ "$AUTH" = mas ] || return 0

  [ -n "$MAS_HOST" ] || die "AUTH=mas needs MAS_HOST (the public host name of the sign-in service, for example auth.$MATRIX_SERVER_NAME)"
  case "$MAS_HOST" in
    *.*) ;;
    *) die "MAS_HOST must be a full DNS name, like auth.$MATRIX_SERVER_NAME (got '$MAS_HOST')" ;;
  esac
  case "$MAS_HOST" in
    *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "MAS_HOST still uses example.com; set your own name" ;;
  esac
  local v
  for v in MATRIX_HOMESERVER_HOST ELEMENT_HOST CALLS_HOST WEBHOOKS_HOST COTURN_HOST; do
    [ "${!v}" != "$MAS_HOST" ] || die "MAS_HOST=$MAS_HOST is also $v: the sign-in service needs a host name of its own (for example auth.$MATRIX_SERVER_NAME)"
  done
  # The other ports this stack publishes on the same address.
  for v in SYNAPSE_PORT $([ "$ENABLE_ELEMENT" != true ] || echo ELEMENT_PORT) \
           $([ "$ENABLE_WELLKNOWN" != true ] || echo WELLKNOWN_PORT) $([ "$ENABLE_CALLS" != true ] || echo CALLS_PORT) \
           $([ "$ENABLE_WEBHOOKS" != true ] || echo WEBHOOKS_PORT); do
    [ "${!v}" != "$MAS_PORT" ] || die "MAS_PORT=$MAS_PORT is already used by $v; pick another port"
  done
  # (A database password it would trim is refused by check_secret_settings.)

  # Accounts are created by the sign-in service from now on; Synapse's own
  # registration stays off (Synapse refuses to start with it on). Invite
  # codes (REGISTRATION=invite) are the sign-in service's registration
  # tokens then: asked for at a sign-up with a password and at a first
  # sign-in with the provider (render_mas).

  return 0
}


# The sign-in provider (OIDC_*) and local passwords (PASSWORDS), read by
# both layouts: with AUTH=synapse the homeserver talks to the provider
# itself (synapse_oidc_config), with AUTH=mas the sign-in service does
# (render_mas). Settings that cannot work together stop 'up' here.
# PASSWORD_LOGIN is whether a password signs in: PASSWORDS, or true while
# the way back in is open ('eigenmatrix auth emergency on').
PASSWORD_LOGIN=true
load_auth_config() {
  OIDC_SCOPES="$(echo "${OIDC_SCOPES//,/ }" | words)"
  PASSWORD_LOGIN="$PASSWORDS"
  ! auth_emergency_on || PASSWORD_LOGIN=true
  local who="the homeserver"; [ "$AUTH" != mas ] || who="the sign-in service"
  if [ -z "$OIDC_ISSUER" ]; then
    [ "$PASSWORDS" = true ] || die "PASSWORDS=false with no OIDC_ISSUER leaves no way to sign in: set OIDC_ISSUER (and OIDC_CLIENT_ID) for a sign-in provider, or PASSWORDS=true"
    [ -z "$OIDC_CLIENT_ID" ] || die "OIDC_CLIENT_ID is set but OIDC_ISSUER is not: set the provider's issuer too (its address, as in its /.well-known/openid-configuration), or remove OIDC_CLIENT_ID"
    return 0
  fi
  [ -n "$OIDC_CLIENT_ID" ] || die "OIDC_ISSUER is set, so OIDC_CLIENT_ID is needed too: the client ID of the application made for this server at the provider"
  case "$OIDC_ISSUER" in
    https://*) ;;
    *) [ "$OIDC_DISCOVERY" = insecure ] || die "OIDC_ISSUER=$OIDC_ISSUER is not https: $who only accepts a provider served over https (or, for one on a private network you trust, OIDC_DISCOVERY=insecure)" ;;
  esac
  if [ "$OIDC_SIGNUP" = anyone ] && [ "$REGISTRATION" = invite ]; then
    die "OIDC_SIGNUP=anyone and REGISTRATION=invite do not go together: the provider would let people in without an invitation (anyone it admits gets an account here). Set OIDC_SIGNUP=existing to keep sign-up to invitations, or REGISTRATION=closed to let the provider decide who gets an account"
  fi
  [ "$AUTH" != mas ] || return 0
  # The homeserver's matching of a name (allow_existing_users) reaches every
  # account: bots, bridged accounts, the internal one, any case, and a
  # second person of that name later. An existing account is reached by
  # 'eigenmatrix user link' only.
  [ "$OIDC_ON_CONFLICT" = fail ] || die "OIDC_ON_CONFLICT=$OIDC_ON_CONFLICT works with the sign-in service (AUTH=mas) only: with AUTH=synapse the homeserver would match the provider's name against every account here (bots, bridged accounts and eigenmatrix's own too, in any case, and anyone given that name at the provider later). Link existing accounts instead: eigenmatrix user link <name> <subject> (or --from-file <file> for many). Set OIDC_ON_CONFLICT=fail"
  [ "$OIDC_BACKCHANNEL_LOGOUT" != logout_browser_only ] || die "OIDC_BACKCHANNEL_LOGOUT=logout_browser_only works with the sign-in service (AUTH=mas) only: the homeserver signs out every device of that sign-in (logout_all) or nothing (do_nothing)"
  if [ "$PASSWORDS" = false ] && [ "$REGISTRATION" = invite ]; then
    die "PASSWORDS=false and REGISTRATION=invite do not go together with AUTH=synapse: an invite code makes an account with a password, which cannot sign in without passwords, and the homeserver asks for no code at a sign-up through the provider. Set REGISTRATION=closed (and OIDC_SIGNUP=anyone to let the provider make accounts, or 'eigenmatrix user add' and 'user link' to make them yourself)"
  fi
  return 0
}

# The way back in ('eigenmatrix auth emergency on'): a marker in DATA_DIR,
# with the time it was set, under which every service signs people in with
# a password as if PASSWORDS=true, until 'auth emergency off'.
auth_emergency_file() { echo "$DATA_DIR/auth-emergency"; }
auth_emergency_on() { [ "$PASSWORDS" = false ] && [ -f "$(auth_emergency_file)" ]; }
# Since when (seconds since 1970), or nothing.
auth_emergency_since() { local t; t="$(head -n 1 "$(auth_emergency_file)" 2>/dev/null)"; [[ $t =~ ^[0-9]+$ ]] && echo "$t"; }
auth_emergency_note() {
  local since; since="$(auth_emergency_since || true)"
  echo "EMERGENCY SIGN-IN IS ON$([ -z "$since" ] || echo " (since $(date -u -d "@$since" '+%Y-%m-%d %H:%M') UTC)"): passwords sign in although PASSWORDS=false. End it with 'eigenmatrix auth emergency off'."
}
# Email (docs/email.md): the account the server sends it through. Without
# SMTP_HOST nothing sends email and nothing of it is written. With it, the
# sender (SMTP_FROM) is needed, the port follows SMTP_TLS unless SMTP_PORT is
# set, and a connection without TLS (SMTP_TLS=none) is only for a mail server
# on a private network: its password and every message would cross the
# network readable. The password (SMTP_PASSWORD) is never in a settings file:
# 'eigenmatrix email password' keeps it in the secrets folder; a missing one
# stops 'up' (email_password_check), not the other commands.
load_email_config() {
  if [ -z "$SMTP_HOST" ]; then
    [ "$EMAIL_NOTIFICATIONS" != true ] || die "EMAIL_NOTIFICATIONS=true needs SMTP_HOST: the mail server the homeserver sends them through (see docs/email.md)"
    return 0
  fi
  case "$SMTP_HOST" in
    *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "SMTP_HOST still uses example.com; set your mail server" ;;
  esac
  [ -n "$SMTP_FROM" ] || die "SMTP_HOST is set, so SMTP_FROM is needed too: the address the server's email comes from, such as matrix@$MATRIX_SERVER_NAME or Matrix <matrix@$MATRIX_SERVER_NAME> (see docs/email.md)"
  if [ -z "$SMTP_PORT" ]; then
    case "$SMTP_TLS" in starttls) SMTP_PORT=587 ;; tls) SMTP_PORT=465 ;; none) SMTP_PORT=25 ;; esac
  fi
  if [ "$SMTP_TLS" = none ] && ! email_host_private "$SMTP_HOST"; then
    die "SMTP_TLS=none sends the password and every message unencrypted, so it is only for a mail server on a private network: SMTP_HOST must be an address of a private network (10.x, 172.16-31.x, 192.168.x, fc00::/7) or a name without dots (a container or a machine of the local network); $SMTP_HOST is neither. Use SMTP_TLS=starttls or tls (see docs/email.md)"
  fi
  return 0
}

# Before anything is rendered: an account (SMTP_USER) has its password.
email_password_check() {
  [ -n "$SMTP_HOST" ] && [ -n "$SMTP_USER" ] || return 0
  [ ! -s "$(secret_file SMTP_PASSWORD)" ] || return 0
  die "SMTP_USER is set, but the mail server's password is not: give it to eigenmatrix with
  eigenmatrix email password
(it asks for it, or reads it from standard input; it is kept in the secrets folder, never in $CONFIG_FILE).
For a mail server that takes mail without signing in, leave SMTP_USER empty instead"
}

# The sign-in at the mail server, tried (email_run login: connect, TLS as
# SMTP_TLS says, AUTH, QUIT; no message) before a new password, account or
# mail server is given to the services: a refused sign-in makes Synapse
# write the password into its log (docs/email.md), and nothing would be
# sent. What was tried last with success is kept as a digest (with
# DIGEST_KEY: it tells nothing about the password) in DATA_DIR/email.checked,
# so 'up' tries again only when one of them changed.
email_signin_sig() {
  { printf '%s\n' "$DIGEST_KEY" "$SMTP_HOST" "$SMTP_PORT" "$SMTP_TLS" "$SMTP_USER"; printf '%s\n' "$SMTP_PASSWORD"; } | sha256sum | cut -c1-64
}
# Try it with SMTP_PASSWORD as it is now; <then> is said after a refusal.
# Stops on a refusal; a server not reached as configured is a warning.
email_signin_check() { # <then>
  [ -n "$SMTP_HOST" ] && [ -n "$SMTP_USER" ] && [ -n "$SMTP_PASSWORD" ] || return 0
  local f="$DATA_DIR/email.checked" sig rc=0
  [ -n "$DIGEST_KEY" ] || return 0
  sig="$(email_signin_sig)"
  [ "$(cat "$f" 2>/dev/null)" != "$sig" ] || return 0
  # (Only for this check: resolve_versions sets the images of a run.)
  local SYNAPSE_IMAGE="${SYNAPSE_IMAGE:-}"
  if [ -z "$SYNAPSE_IMAGE" ]; then
    { [ -n "$SET_SYNAPSE_IMAGE$SET_SYNAPSE_VERSION" ] || [ -n "$(lock_get synapse 2>/dev/null)" ]; } || return 0
    SYNAPSE_IMAGE="$(resolve_image synapse matrixdotorg/synapse latest "$SET_SYNAPSE_IMAGE" "$SET_SYNAPSE_VERSION")"
  fi
  info "signing in at the mail server $SMTP_HOST:$SMTP_PORT as $SMTP_USER, to check the password (no message is sent)"
  email_run login || rc=$?
  case "$rc" in
    0) [ ! -d "$DATA_DIR" ] || printf '%s\n' "$sig" | write_file "$f" ;;
    2) die "${EMAIL_OUT#fail }. The password is not used: a refused sign-in would put it into the homeserver's log (docs/email.md); $1" ;;
    *) warn "the sign-in at the mail server could not be tried: ${EMAIL_OUT#fail }. Going on; email will not be sent until that works ('eigenmatrix email test <address>')" ;;
  esac
  return 0
}

# Whether <host> is on a private network: an address of the private ranges
# (10/8, 172.16/12, 192.168/16, fc00::/7) or a name without a dot (a
# container or a machine of the local network). A heuristic: Docker passes
# a name it does not know to the host's resolver, with its search domains.
# (No loopback: in a container that is the container itself.)
email_host_private() { # <host>
  local h="${1,,}" a b
  case "$h" in *.*|*:*) ;; *) return 0 ;; esac
  if [[ $h =~ ^([0-9]+)\.([0-9]+)\.[0-9]+\.[0-9]+$ ]]; then
    a="${BASH_REMATCH[1]}"; b="${BASH_REMATCH[2]}"
    [ "$a" = 10 ] || { [ "$a" = 172 ] && [ "$b" -ge 16 ] && [ "$b" -le 31 ]; } || { [ "$a" = 192 ] && [ "$b" = 168 ]; }
    return
  fi
  [[ $h =~ ^f[cd][0-9a-f]{2}: ]]
}

# How the reverse proxy reaches the stack (see "the way in" below): settings
# that cannot work together stop 'up' here. With neither PROXY_NETWORK nor
# PROXY_TLS set nothing of this is read.
load_proxy_config() {
  PROXY_TLS_NAMES="$(echo "${PROXY_TLS_NAMES//,/ }" | words)"
  PROXY_TRUSTED_PROXIES="$(echo "${PROXY_TRUSTED_PROXIES//,/ }" | words)"
  if [ "$PROXY_MODE" = bundled ]; then
    if [ -n "$PROXY_NETWORK" ] || [ -n "$PROXY_CONTAINER" ] || [ "$PROXY_TLS" = true ]; then
      die "PROXY_MODE=bundled runs the built-in Traefik v3 reverse proxy and cannot be combined with PROXY_NETWORK, PROXY_CONTAINER, or PROXY_TLS=true (remove those external-proxy settings or set PROXY_MODE=external; see docs/reverse-proxy.md)"
    fi
    if [ -n "$PROXY_TLS_NAMES" ]; then
      die "PROXY_TLS_NAMES is for external PROXY_TLS=true; remove PROXY_TLS_NAMES when using PROXY_MODE=bundled"
    fi
    [ -n "$PROXY_ACME_EMAIL" ] || die "PROXY_MODE=bundled requires PROXY_ACME_EMAIL (your email address for Let's Encrypt certificate notices)"
    case "$PROXY_ACME_EMAIL" in
      *@*.*) ;;
      *) die "PROXY_ACME_EMAIL=$PROXY_ACME_EMAIL does not look like an email address" ;;
    esac
    case "$PROXY_ACME_EMAIL" in *[[:space:][:cntrl:]]*) die "PROXY_ACME_EMAIL must not contain spaces or control characters" ;; esac
    if [ "$PROXY_ACME_CHALLENGE" = dns ]; then
      [ -n "$PROXY_ACME_DNS_PROVIDER" ] || die "PROXY_ACME_CHALLENGE=dns requires PROXY_ACME_DNS_PROVIDER (for example cloudflare, route53, duckdns, porkbun, or hetzner)"
      [[ $PROXY_ACME_DNS_PROVIDER =~ ^[a-z0-9][a-z0-9_-]{0,48}$ ]] \
        || die "PROXY_ACME_DNS_PROVIDER=$PROXY_ACME_DNS_PROVIDER must be a lowercase Lego provider name (letters, digits, hyphens, or underscores)"
    fi
    local _hp="$((10#$PROXY_HTTP_PORT))" _sp="$((10#$PROXY_HTTPS_PORT))"
    if (( _hp == _sp )); then
      die "PROXY_HTTP_PORT ($PROXY_HTTP_PORT) and PROXY_HTTPS_PORT ($PROXY_HTTPS_PORT) must be different ports"
    fi
    if [ "$ENABLE_CALLS" = true ] && { (( _hp == 10#$CALLS_TCP_PORT )) || (( _sp == 10#$CALLS_TCP_PORT )); }; then
      die "PROXY_HTTP_PORT/PROXY_HTTPS_PORT collides with CALLS_TCP_PORT=$CALLS_TCP_PORT; pick another port"
    fi
    if [ "$ENABLE_COTURN" = true ] && { (( _hp == 10#$COTURN_PORT )) || (( _sp == 10#$COTURN_PORT )); }; then
      die "PROXY_HTTP_PORT/PROXY_HTTPS_PORT collides with COTURN_PORT=$COTURN_PORT; pick another port"
    fi
    case " $BRIDGES " in *" email "*)
      if (( _hp == 10#$BRIDGE_EMAIL_SMTP_PORT )) || (( _sp == 10#$BRIDGE_EMAIL_SMTP_PORT )); then
        die "PROXY_HTTP_PORT/PROXY_HTTPS_PORT collides with BRIDGE_EMAIL_SMTP_PORT=$BRIDGE_EMAIL_SMTP_PORT; pick another port"
      fi ;;
    esac
  else
    if [ -n "$PROXY_TLS_NAMES" ] && [ "$PROXY_TLS" != true ]; then
      die "PROXY_TLS_NAMES is set, but PROXY_TLS is not true: the names are for the stack's certificate, which only PROXY_TLS=true makes. Set PROXY_TLS=true, or remove PROXY_TLS_NAMES"
    fi
    if [ -n "$PROXY_CONTAINER" ] && [ -z "$PROXY_NETWORK" ]; then
      die "PROXY_CONTAINER=$PROXY_CONTAINER is set, but PROXY_NETWORK is not: the container is connected to that network, the reverse proxy's way to the stack. Set PROXY_NETWORK too, or remove PROXY_CONTAINER (see docs/reverse-proxy.md#the-shared-network-proxy_network)"
    fi
  fi
  # The name docker compose gives a container of one of this server's
  # services (it need not exist yet; proxy_container_state asks Docker whose
  # an existing one is). Only these names: a container of another compose
  # project whose name starts the same way is not this server's.
  if [[ $PROXY_CONTAINER =~ ^${COMPOSE_PROJECT}-(synapse|tuwunel|continuwuity|synapse-worker-[0-9]+|synapse-client-[0-9]+|synapse-federation-reader-[0-9]+|synapse-federation-sender(-[0-9]+)?|synapse-event-persister-[0-9]+|synapse-media-worker|synapse-appservice-worker|synapse-background-worker|valkey|postgres|element|hydrogen|cinny|sable|schildichat|fluffychat|commet|wizardchat|wellknown|coturn|livekit|lk-jwt|rtc-proxy|hookshot|mas|draupnir|sygnal|ntfy|maubot|baibot|fetchery-bot|music-bot|edge|traefik|bridge-[a-z0-9]+)-[0-9]+$ ]]; then
    die "PROXY_CONTAINER=$PROXY_CONTAINER is the name of a container of this server (compose project $COMPOSE_PROJECT): connected to PROXY_NETWORK it would be reached past edge. Name the reverse proxy's container (see docs/reverse-proxy.md#the-shared-network-proxy_network)"
  fi
  PROXY_TRUSTED="$(echo "${PROXY_TRUSTED//,/ }" | words)"
  if [ -n "$PROXY_NETWORK" ]; then
    # Nothing is published on the host then, so an address to publish on
    # would only mislead (127.0.0.1, the example's value, is no promise).
    [ "$BIND_ADDRESS" = 127.0.0.1 ] || die "BIND_ADDRESS=$BIND_ADDRESS is set together with PROXY_NETWORK=$PROXY_NETWORK. On that network the reverse proxy reaches the stack by name, and no web port is published on the host, on any address. Remove BIND_ADDRESS (or set it back to 127.0.0.1); to publish the ports for a proxy on another machine instead, remove PROXY_NETWORK and set PROXY_TLS=true (see docs/reverse-proxy.md#between-the-proxy-and-the-stack)"
    case "$PROXY_NETWORK" in
      bridge|host|none) die "PROXY_NETWORK=$PROXY_NETWORK is one of Docker's own networks, where containers have no names of their own. Use a network made with 'docker network create', which the reverse proxy's container is on (see docs/reverse-proxy.md#between-the-proxy-and-the-stack)" ;;
      "${COMPOSE_PROJECT}_default"|"${COMPOSE_PROJECT}_musicbot") die "PROXY_NETWORK=$PROXY_NETWORK is this stack's own network; name the reverse proxy's network instead" ;;
    esac
  fi
  # One container, edge, serves every web port: each needs a number of its own.
  local v w p seen=" "
  for v in $(edge_roles); do
    w="$(edge_port_setting "$v")"
    p="$((10#${!w}))"
    case "$seen" in *" $p "*) die "$w=${!w} is also the port of another web service; every web port needs a number of its own, as one container (edge) serves them all" ;; esac
    if [ -z "$PROXY_NETWORK" ]; then
      if [ "$ENABLE_CALLS" = true ] && (( p == 10#$CALLS_TCP_PORT )); then
        die "$w=${!w} collides with CALLS_TCP_PORT=$CALLS_TCP_PORT; pick another port"
      fi
      if [ "$ENABLE_COTURN" = true ] && (( p == 10#$COTURN_PORT )); then
        die "$w=${!w} collides with COTURN_PORT=$COTURN_PORT; pick another port"
      fi
      case " $BRIDGES " in *" email "*)
        if (( p == 10#$BRIDGE_EMAIL_SMTP_PORT )); then
          die "$w=${!w} collides with BRIDGE_EMAIL_SMTP_PORT=$BRIDGE_EMAIL_SMTP_PORT; pick another port"
        fi ;;
      esac
    fi
    if [ "$ENABLE_AI_BOT" = true ] || [ "$ENABLE_MUSIC_BOT" = true ] || [[ " $BRIDGES " == *" email "* ]] || [ "$EFF_MEDIA_WORKER" = true ]; then
      if (( p == 18008 )); then
        die "$w=${!w} collides with edge's internal homeserver proxy port 18008; pick another port"
      fi
    fi
    seen="$seen$p "
  done
  if [ "$ENABLE_FETCHERY_BOT" = true ] && [ -z "$FETCHERY_NETWORK" ] && [ -z "$PROXY_NETWORK" ]; then
    local fp="$((10#$FETCHERY_BOT_WEBHOOK_PORT))"
    case "$seen" in *" $fp "*) die "FETCHERY_BOT_WEBHOOK_PORT=$FETCHERY_BOT_WEBHOOK_PORT collides with another web service port; pick another port" ;; esac
    if [ "$ENABLE_CALLS" = true ] && (( fp == 10#$CALLS_TCP_PORT )); then
      die "FETCHERY_BOT_WEBHOOK_PORT=$FETCHERY_BOT_WEBHOOK_PORT collides with CALLS_TCP_PORT=$CALLS_TCP_PORT; pick another port"
    fi
    if [ "$ENABLE_COTURN" = true ] && (( fp == 10#$COTURN_PORT )); then
      die "FETCHERY_BOT_WEBHOOK_PORT=$FETCHERY_BOT_WEBHOOK_PORT collides with COTURN_PORT=$COTURN_PORT; pick another port"
    fi
    case " $BRIDGES " in *" email "*)
      if (( fp == 10#$BRIDGE_EMAIL_SMTP_PORT )); then
        die "FETCHERY_BOT_WEBHOOK_PORT=$FETCHERY_BOT_WEBHOOK_PORT collides with BRIDGE_EMAIL_SMTP_PORT=$BRIDGE_EMAIL_SMTP_PORT; pick another port"
      fi ;;
    esac
  fi
  return 0
}

# -------------------------------------------------------------- versions ----
#
# Each component's image is chosen in this order:
#   1. an image set in config.env            (SYNAPSE_IMAGE=...)
#   2. a version set in config.env           (SYNAPSE_VERSION=v1.2.3)
#   3. the entry recorded in versions.lock
#   4. under UPDATE_CHANNEL=release (the default): the entry in components.lock
#      (the set this release was tested with); under UPDATE_CHANNEL=latest (or
#      when a component is missing from components.lock): the newest release
#      from the floating tag, looked up now and recorded in versions.lock.
# Step 4 pins by digest, so a restart or 'up' never changes versions by itself.
# 'eigenmatrix update' moves unpinned components to components.lock (without
# downgrading any component ahead of the release) or looks them up again under
# UPDATE_CHANNEL=latest, after saving versions.lock as versions.lock.previous.

lock_get_in() {
  [ -f "$1" ] || return 0
  local line prefix="$2="
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "$prefix"*) printf '%s\n' "${line#"$prefix"}"; return 0 ;; esac
  done < "$1"
  return 0
}
lock_get() { lock_get_in "$LOCK_FILE" "$1"; }

manifest_release() {
  local r=""
  [ ! -f "$MANIFEST_FILE" ] || r="$(sed -n 's/^# *release=//p' "$MANIFEST_FILE" | head -1 | tr -d '[:space:]')"
  echo "${r:-$EIGENMATRIX_VERSION}"
}

manifest_key() { # <lock key>
  if [ "$1" = postgres ]; then echo "postgres.$POSTGRES_MAJOR"; else echo "$1"; fi
}

manifest_get() { # <lock key>
  local mk val
  mk="$(manifest_key "$1")"
  val="$(lock_get_in "$MANIFEST_FILE" "$mk")"
  [ -n "$val" ] || return 0
  if ! [[ $val =~ ^[^[:space:]-][^[:space:]@]*:[^[:space:]@]+@sha256:[0-9a-f]{64}$ ]]; then
    die "invalid entry for $mk in $MANIFEST_FILE: expected <repo>:<tag>@sha256:<64 hex chars>"
  fi
  echo "$val"
}

# Digest part (sha256:...) of an image reference, or empty.
ref_digest() { case "$1" in *@sha256:*) echo "${1##*@}" ;; esac; }

# Tag part of an image reference (before @sha256:...), or empty.
ref_tag() {
  local no_d="${1%@*}" last
  last="${no_d##*/}"
  case "$last" in *:*) echo "${last#*:}" ;; esac
}

# Whether <ref> carries a floating release-line tag rather than a concrete
# version tag (e.g. 17-alpine, 1-alpine, latest).
ref_floating_tag() {
  case "$(ref_tag "$1")" in latest|[0-9]*-alpine) return 0 ;; esac
  return 1
}

# Compare two version strings (leading v/V and trailing arch/distro suffixes
# stripped; optional Alpine -r<n> revision supported).
# Returns: 0 equal, 1 first < second, 2 first > second, 3 not comparable.
version_cmp() { # <a> <b>
  local a="${1#[vV]}" b="${2#[vV]}"
  local am="" bm="" ar="" br=""
  a="${a%-amd64}"; a="${a%-arm64}"; a="${a%-arm}"; a="${a%-386}"
  a="${a%-alpine}"; a="${a%-debian}"; a="${a%-bookworm}"
  b="${b%-amd64}"; b="${b%-arm64}"; b="${b%-arm}"; b="${b%-386}"
  b="${b%-alpine}"; b="${b%-debian}"; b="${b%-bookworm}"
  if [[ $a =~ ^([0-9]+(\.[0-9]+)+)(-r([0-9]+))?$ ]]; then
    am="${BASH_REMATCH[1]}"; ar="${BASH_REMATCH[4]:-}"
  else
    return 3
  fi
  if [[ $b =~ ^([0-9]+(\.[0-9]+)+)(-r([0-9]+))?$ ]]; then
    bm="${BASH_REMATCH[1]}"; br="${BASH_REMATCH[4]:-}"
  else
    return 3
  fi
  local IFS=. va vb i max na nb
  read -ra va <<<"$am"; read -ra vb <<<"$bm"
  max="${#va[@]}"; [ "${#vb[@]}" -le "$max" ] || max="${#vb[@]}"
  for ((i = 0; i < max; i++)); do
    na=$((10#${va[i]:-0})); nb=$((10#${vb[i]:-0}))
    if [ "$na" -lt "$nb" ]; then return 1; fi
    if [ "$na" -gt "$nb" ]; then return 2; fi
  done
  na=$((10#${ar:-0})); nb=$((10#${br:-0}))
  if [ "$na" -lt "$nb" ]; then return 1; fi
  if [ "$na" -gt "$nb" ]; then return 2; fi
  return 0
}

# Build timestamp (UTC epoch seconds) of a local image, or empty.
image_created_epoch() { # <image>
  local c
  c="$(docker image inspect --format '{{.Created}}' "$1" 2>/dev/null || true)"
  [ -n "$c" ] || return 0
  date -u -d "$c" +%s 2>/dev/null || true
}

# Compare currently locked image <cur> against manifest entry <man>.
# Returns:
#   0  same build (identical digest)
#   1  <cur> is older than <man> (safe to update)
#   2  <cur> is ahead of <man> (must not downgrade)
#   3  unknown (digests differ and <cur> cannot be proven older)
ref_compare() { # <cur_ref> <man_ref>
  local cur="$1" man="$2" cur_d man_d cur_v man_v cur_ts man_ts rc=0
  [ -n "$cur" ] || return 1
  cur_d="$(ref_digest "$cur")"; man_d="$(ref_digest "$man")"
  if [ -n "$cur_d" ] && [ "$cur_d" = "$man_d" ]; then return 0; fi
  cur_v="$(local_version "$cur")"; [ -n "$cur_v" ] || cur_v="$(ref_tag "$cur")"
  man_v="$(local_version "$man")"; [ -n "$man_v" ] || man_v="$(ref_tag "$man")"
  version_cmp "$cur_v" "$man_v" || rc=$?
  case "$rc" in
    1) return 1 ;;
    2) return 2 ;;
    0|3)
      cur_ts="$(image_created_epoch "$cur")"; man_ts="$(image_created_epoch "$man")"
      if [ -n "$cur_ts" ] && [ -n "$man_ts" ]; then
        if [ "$cur_ts" -lt "$man_ts" ]; then return 1; fi
        if [ "$cur_ts" -gt "$man_ts" ]; then return 2; fi
      fi
      return 3 ;;
  esac
}

lock_set() {
  [ -d "$DATA_DIR" ] || ensure_dir "$DATA_DIR"
  touch "$LOCK_FILE"
  { grep_into "$LOCK_FILE.tmp" -v "^$1=" "$LOCK_FILE" && echo "$1=$2" >> "$LOCK_FILE.tmp"; } \
    || { rm -f "$LOCK_FILE.tmp"; die "could not write $LOCK_FILE.tmp (is the disk full?); $LOCK_FILE is unchanged"; }
  mv "$LOCK_FILE.tmp" "$LOCK_FILE"
}

lock_forget() {
  [ -f "$LOCK_FILE" ] || return 0
  grep_into "$LOCK_FILE.tmp" -v "^$1=" "$LOCK_FILE" \
    || { rm -f "$LOCK_FILE.tmp"; die "could not write $LOCK_FILE.tmp (is the disk full?); $LOCK_FILE is unchanged"; }
  mv "$LOCK_FILE.tmp" "$LOCK_FILE"
}

# grep <args> into <file>, for a copy that then replaces the file it was
# taken from: no line selected (1) is fine, but not a write that failed part
# way (a full disk) or a grep that was killed, whose cut-off copy must never
# be moved over the original.
grep_into() { # <file> <grep args>...
  local out="$1" rc=0; shift
  { grep "$@" || rc=$?; } > "$out" || return 2
  [ "$rc" -le 1 ]
}

# resolve_image <key> <repository> <floating tag> <image from config> <version from config>
RESOLVE_DRY=0
resolve_image() {
  local key="$1" repo="$2" tag="$3" image="$4" version="$5" locked digest entry out
  if [ -n "$image" ];   then echo "$image"; return 0; fi
  if [ -n "$version" ]; then echo "$repo:$version"; return 0; fi
  locked="$(lock_get "$key")"
  if [ -n "$locked" ];  then echo "$locked"; return 0; fi
  if [ "$RESOLVE_DRY" = 1 ] || [ -n "$PLAN_SHADOW" ]; then
    if [ "$UPDATE_CHANNEL" = release ]; then
      entry="$(manifest_get "$key")"
      if [ -n "$entry" ]; then echo "$entry"; return 0; fi
    fi
    echo "$repo:$tag"
    return 0
  fi
  # (A command that only reads looks nothing up and records nothing: the
  # image is not known yet, an empty answer.)
  [ "$CMD_READS_ONLY" = 0 ] || return 0

  if [ "$UPDATE_CHANNEL" = release ]; then
    entry="$(manifest_get "$key")"
    if [ -n "$entry" ]; then
      echo "==> using $key from release $(manifest_release) ($(show_version "$entry"))" >&2
      if ! docker image inspect "$entry" >/dev/null 2>&1; then
        out="$(docker pull -q "$entry" 2>&1 >/dev/null)" || die "could not pull $entry: ${out:-docker gave no reason}"
      fi
      lock_set "$key" "$entry"
      echo "$entry"
      return 0
    fi
    warn "$key ($(manifest_key "$key")) is not in $(basename "$MANIFEST_FILE"); falling back to looking up $repo:$tag"
  fi

  echo "==> looking up the newest $key release ($repo:$tag)" >&2
  # Ask the registry first: if that exact image is already here, no download
  # is needed (and nothing counts against a registry's pull limit).
  # (The HEAD request is anonymous; if it is refused, docker pull below may
  # still work with docker's own login, and otherwise says why it failed.)
  digest="$(registry_digest "$repo:$tag" || true)"
  if [ -n "$digest" ] && docker image inspect "$repo@$digest" >/dev/null 2>&1; then
    lock_set "$key" "$repo@$digest"
    echo "$repo@$digest"
    return 0
  fi
  out="$(docker pull -q "$repo:$tag" 2>&1 >/dev/null)" || die "could not pull $repo:$tag: ${out:-docker gave no reason}"
  digest="$(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$repo:$tag" | grep -F "$repo@" | head -1)"
  [ -n "$digest" ] || die "could not read the digest of $repo:$tag"
  lock_set "$key" "$digest"
  echo "$digest"
}

# A readable version for an image: its version label, or for images without
# one (postgres, nginx) the version their Dockerfile records in the
# environment. Empty if neither exists (mautrix bridges, for example).
VERSION_FMT='{{index .Config.Labels "org.opencontainers.image.version"}}{{println}}{{range .Config.Env}}{{println .}}{{end}}'

pick_version() { # reads VERSION_FMT output on stdin
  local label line
  IFS= read -r label || true
  case "$label" in ""|"<no value>") ;; *) echo "$label"; return 0 ;; esac
  while IFS= read -r line; do
    case "$line" in PG_VERSION=*|NGINX_VERSION=*) echo "${line#*=}"; return 0 ;; esac
  done
  return 0
}

# Version of an image that is present locally (empty if it is not).
local_version() {
  docker image inspect --format "$VERSION_FMT" "$1" 2>/dev/null | pick_version || true
}

# '@' and the start of the digest, for images with no readable version.
short_digest() { case "$1" in *@sha256:*) local d="${1##*@sha256:}"; echo "@${d:0:12}" ;; *) echo "$1" ;; esac; }

# A version to show for an image: readable if possible, else its tag (when not
# 'latest'), else a short digest.
show_version() { # <image> [version already known]
  local v="${2:-}" tag
  [ -n "$v" ] || v="$(local_version "$1")"
  if [ -n "$v" ]; then echo "$v"; return 0; fi
  tag="$(ref_tag "$1")"
  case "$tag" in ""|latest) short_digest "$1" ;; *) echo "$tag" ;; esac
}

# The bundled database must run the PostgreSQL major its files were made by.
PLAN_POSTGRES_MAJOR_SKIP=0
pg_image_major() { # <image>; empty if unknown
  if [ "$CMD_READS_ONLY" = 0 ] && [ "$RESOLVE_DRY" = 0 ] && [ -z "$PLAN_SHADOW" ]; then
    docker image inspect "$1" >/dev/null 2>&1 || docker pull -q "$1" >/dev/null 2>&1 || true
  fi
  local v; v="$(local_version "$1")"
  if [ -z "$v" ] && [[ $1 =~ :([0-9]+)([^0-9]|$) ]]; then v="${BASH_REMATCH[1]}"; fi
  echo "${v%%.*}"
}

resolve_postgres() {
  local locked major data_major="" pgv="$DATA_DIR/postgres/pgdata/PG_VERSION" skip_locked=0
  PLAN_POSTGRES_MAJOR_SKIP=0
  if [ "$DATABASE" = bundled ] && svc_read "$pgv" data_major; then data_major="${data_major//[[:space:]]/}"; fi
  # A recorded image from another major line than POSTGRES_MAJOR is looked up
  # again, so changing POSTGRES_MAJOR takes effect (see docs/updating.md).
  locked="$(lock_get postgres)"
  if [ -z "$SET_POSTGRES_IMAGE" ] && [ -n "$locked" ]; then
    major="$(pg_image_major "$locked")"
    if [ -n "$major" ] && [ "$major" != "$POSTGRES_MAJOR" ]; then
      if [ -n "$data_major" ] && [ "$data_major" != "$POSTGRES_MAJOR" ]; then
        die "POSTGRES_MAJOR is $POSTGRES_MAJOR, but the database in $DATA_DIR/postgres was made by PostgreSQL $data_major.
A new major version needs a dump and restore first: see docs/updating.md.
To stay where you are, set POSTGRES_MAJOR=$data_major in config.env."
      fi
      if [ "$CMD_READS_ONLY" = 0 ]; then
        info "POSTGRES_MAJOR is $POSTGRES_MAJOR; the recorded PostgreSQL image is $major, so looking it up again" >&2
        lock_forget postgres
      elif [ "$RESOLVE_DRY" = 1 ] || [ -n "$PLAN_SHADOW" ]; then
        skip_locked=1
        PLAN_POSTGRES_MAJOR_SKIP=1
      fi
    fi
  fi
  if [ "$skip_locked" = 1 ]; then
    local entry=""
    if [ "$UPDATE_CHANNEL" = release ]; then entry="$(manifest_get postgres)"; fi
    POSTGRES_IMAGE="${entry:-postgres:$POSTGRES_MAJOR-alpine}"
  else
    POSTGRES_IMAGE="$(resolve_image postgres postgres "$POSTGRES_MAJOR-alpine" "$SET_POSTGRES_IMAGE" "")"
  fi
  if [ -n "$data_major" ]; then
    major="$(pg_image_major "$POSTGRES_IMAGE")"
    if [ -n "$major" ] && [ "$major" != "$data_major" ]; then
      die "the database in $DATA_DIR/postgres was made by PostgreSQL $data_major, but $POSTGRES_IMAGE is PostgreSQL $major.
PostgreSQL cannot open files from another major version; nothing was started.
Set POSTGRES_MAJOR=$data_major (and remove POSTGRES_IMAGE if you set it), or migrate the data as described in docs/updating.md."
    fi
  fi
}

# Where an image choice came from, for 'eigenmatrix versions'.
image_source() { # <lock key> <image from config> <version from config> [<settings file>]
  local key="$1" image="$2" version="$3" where="${4:-config.env}" locked man man_d
  if [ -n "$image" ]; then echo "$where (image)"; return 0; fi
  if [ -n "$version" ]; then echo "$where (version)"; return 0; fi
  if [ "$UPDATE_CHANNEL" = release ]; then
    man="$(manifest_get "$key")"
    if [ -n "$man" ]; then
      locked="$(lock_get "$key")"
      man_d="$(ref_digest "$man")"
      if [ -z "$locked" ] || [ "$locked" = "$man" ] || { [ -n "$man_d" ] && [ "$(ref_digest "$locked")" = "$man_d" ]; }; then
        echo "components.lock (release $(manifest_release))"
      else
        echo "versions.lock (recorded)"
      fi
      return 0
    fi
  fi
  echo "latest (looked up)"
}

resolve_versions() {
  [ -z "$SYNAPSE_IMAGE" ] || return 0   # already done in this run
  SYNAPSE_IMAGE="$(resolve_image synapse matrixdotorg/synapse latest "$SET_SYNAPSE_IMAGE" "$SET_SYNAPSE_VERSION")"
  NGINX_IMAGE="$(resolve_image nginx nginx 1-alpine "$SET_NGINX_IMAGE" "")"
  if [ "$ENABLE_ELEMENT" = true ]; then
    ELEMENT_IMAGE="$(resolve_image element vectorim/element-web latest "$SET_ELEMENT_IMAGE" "$SET_ELEMENT_VERSION")"
  fi
  local _c
  for _c in $EXTRA_CLIENTS; do
    client_enabled "$_c" || continue
    if [ "$_c" = commet ]; then
      if [ -n "$SET_COMMET_IMAGE" ]; then
        CLIENT_IMAGE[commet]="$SET_COMMET_IMAGE"
      else
        CLIENT_IMAGE[commet]="$NGINX_IMAGE"
      fi
    else
      CLIENT_IMAGE[$_c]="$(resolve_image "client-$_c" "$(client_repo "$_c")" latest "$(client_set_image "$_c")" "$(client_set_version "$_c")")"
    fi
  done
  # The database stays on one major line: a new major needs a data migration.
  resolve_postgres
  if [ "$ENABLE_COTURN" = true ]; then COTURN_IMAGE="$(coturn_image)"; fi
  if [ "$ENABLE_CALLS" = true ]; then
    LIVEKIT_IMAGE="$(resolve_image livekit livekit/livekit-server latest "$SET_LIVEKIT_IMAGE" "$SET_LIVEKIT_VERSION")"
    LK_JWT_IMAGE="$(resolve_image lk-jwt ghcr.io/element-hq/lk-jwt-service latest "$SET_LK_JWT_IMAGE" "$SET_LK_JWT_VERSION")"
  fi
  if [ "$ENABLE_WEBHOOKS" = true ]; then WEBHOOKS_IMAGE="$(hookshot_image)"; fi
  if [ "$AUTH" = mas ]; then MAS_IMAGE="$(mas_image)"; fi
  if [ "$ENABLE_DRAUPNIR" = true ]; then DRAUPNIR_IMAGE="$(draupnir_image)"; fi
  if [ "$ENABLE_SYGNAL" = true ]; then SYGNAL_IMAGE="$(sygnal_image)"; fi
  if [ "$ENABLE_NTFY" = true ]; then NTFY_IMAGE="$(ntfy_image)"; fi
  if [ "$ENABLE_MAUBOT" = true ]; then MAUBOT_IMAGE="$(maubot_image)"; fi
  if [ "$ENABLE_AI_BOT" = true ]; then AI_BOT_IMAGE="$(baibot_image)"; fi
  if [ "$ENABLE_FETCHERY_BOT" = true ]; then FETCHERY_BOT_IMAGE="$(fetchery_bot_image)"; fi
  if [ "$ENABLE_MUSIC_BOT" = true ]; then MUSIC_BOT_IMAGE="$(music_bot_image)"; fi
  if redis_managed; then VALKEY_IMAGE="$(valkey_image)"; fi
  if [ "$PROXY_MODE" = bundled ]; then TRAEFIK_IMAGE="$(traefik_image)"; fi
  if [ "$HOMESERVER" = tuwunel ]; then TUWUNEL_IMAGE="$(tuwunel_image)"; fi
  if [ "$HOMESERVER" = continuwuity ]; then CONTINUWUITY_IMAGE="$(continuwuity_image)"; fi
}

# The Matrix Authentication Service, published on GitHub's registry.
MAS_REPO=ghcr.io/element-hq/matrix-authentication-service
mas_image() { resolve_image mas "$MAS_REPO" latest "$SET_MAS_IMAGE" "$SET_MAS_VERSION"; }

# matrix-hookshot (webhooks), published on GitHub's registry; its Docker Hub
# image is no longer updated.
HOOKSHOT_REPO=ghcr.io/matrix-org/matrix-hookshot
hookshot_image() { resolve_image hookshot "$HOOKSHOT_REPO" latest "$SET_WEBHOOKS_IMAGE" "$SET_WEBHOOKS_VERSION"; }

DRAUPNIR_REPO=gnuxie/draupnir
SYGNAL_REPO=matrixdotorg/sygnal
NTFY_REPO=binwiederhier/ntfy
MAUBOT_REPO=dock.mau.dev/maubot/maubot
BAIBOT_REPO=ghcr.io/etkecc/baibot
VALKEY_REPO=valkey/valkey
TRAEFIK_REPO=traefik
TUWUNEL_REPO=ghcr.io/matrix-construct/tuwunel
CONTINUWUITY_REPO=ghcr.io/continuwuity/continuwuity
FETCHERY_BOT_REPO=git.mert.in/hickoryandcherry/fetchery-matrix
MUSIC_BOT_REPO=git.mert.in/hickoryandcherry/matrix-music-bot
draupnir_image() { resolve_image draupnir "$DRAUPNIR_REPO" latest "$SET_DRAUPNIR_IMAGE" ""; }
sygnal_image()   { resolve_image sygnal "$SYGNAL_REPO" latest "$SET_SYGNAL_IMAGE" ""; }
ntfy_image()     { resolve_image ntfy "$NTFY_REPO" latest "$SET_NTFY_IMAGE" ""; }
maubot_image()   { resolve_image maubot "$MAUBOT_REPO" latest "$SET_MAUBOT_IMAGE" ""; }
baibot_image()   { resolve_image baibot "$BAIBOT_REPO" latest "$SET_AI_BOT_IMAGE" ""; }
valkey_image()   { resolve_image valkey "$VALKEY_REPO" 8-alpine "$SET_VALKEY_IMAGE" ""; }
traefik_image()  { resolve_image traefik "$TRAEFIK_REPO" v3 "$SET_TRAEFIK_IMAGE" ""; }
tuwunel_image()  { resolve_image tuwunel "$TUWUNEL_REPO" latest "$SET_TUWUNEL_IMAGE" ""; }
continuwuity_image() { resolve_image continuwuity "$CONTINUWUITY_REPO" latest "$SET_CONTINUWUITY_IMAGE" ""; }
fetchery_bot_image() { resolve_image fetchery-bot "$FETCHERY_BOT_REPO" main "$SET_FETCHERY_BOT_IMAGE" "$SET_FETCHERY_BOT_VERSION"; }
music_bot_image()    { resolve_image music-bot "$MUSIC_BOT_REPO" main "$SET_MUSIC_BOT_IMAGE" "$SET_MUSIC_BOT_VERSION"; }

# Opt-in single-host Synapse worker scaling & topology registry (docs/workers.md).
SET_VALKEY_IMAGE=""
SET_TRAEFIK_IMAGE=""
SET_TUWUNEL_IMAGE=""
SET_CONTINUWUITY_IMAGE=""

# --- Homeserver engine abstraction (Synapse | Tuwunel | Continuwuity) ------
HOMESERVER="synapse"
hs_is_synapse() { [ "$HOMESERVER" = synapse ]; }
hs_is_rust() { [ "$HOMESERVER" = tuwunel ] || [ "$HOMESERVER" = continuwuity ]; }
hs_service_name() { echo "$HOMESERVER"; }
hs_has() { # <capability>
  case "$1" in
    workers)           hs_is_synapse ;;
    mas)               hs_is_synapse ;;
    postgres_required) hs_is_synapse ;;
    rest_admin)        hs_is_synapse ;;
    admin_room)        hs_is_rust ;;
    appservice_file)   hs_is_synapse ;;
    appservice_register) hs_is_rust ;;
    *) return 1 ;;
  esac
}
hs_require_rest_admin() { # <command>
  hs_has rest_admin || die "'eigenmatrix $1' uses Synapse's REST Admin API and is only available on HOMESERVER=synapse; on $HOMESERVER, administer users, rooms, media, and federation via your #admins room (!admin ...)"
}
load_homeserver_config() {
  if hs_is_rust; then
    if [ "$AUTH" = mas ]; then
      die "AUTH=mas requires HOMESERVER=synapse: $HOMESERVER uses built-in authentication (set AUTH=synapse in $CONFIG_FILE or choose HOMESERVER=synapse)"
    fi
    if [ "$SYNAPSE_TOPOLOGY" != standard ] || [ "$SYNAPSE_WORKERS" != 0 ] || [ "$SYNAPSE_CLIENT_WORKERS" != 0 ] \
       || [ "$SYNAPSE_FEDERATION_READERS" != 0 ] || [ "$SYNAPSE_FEDERATION_SENDERS" != 0 ] \
       || [ "$SYNAPSE_FEDERATION_SENDER" = true ] || [ "$SYNAPSE_EVENT_PERSISTERS" != 0 ] \
       || [ "$SYNAPSE_MEDIA_WORKER" = true ] || [ "$SYNAPSE_APPSERVICE_WORKER" = true ] \
       || [ "$SYNAPSE_BACKGROUND_WORKER" = true ]; then
      die "Synapse worker scaling (SYNAPSE_TOPOLOGY / SYNAPSE_*_WORKER*) requires HOMESERVER=synapse: $HOMESERVER is a single-process multi-threaded Rust homeserver"
    fi
    if [ -n "$OIDC_ISSUER" ]; then
      die "OIDC_ISSUER requires HOMESERVER=synapse: $HOMESERVER uses built-in authentication (clear OIDC_ISSUER in $CONFIG_FILE or choose HOMESERVER=synapse)"
    fi
    if [ "$PASSWORDS" = false ]; then
      die "PASSWORDS=false requires HOMESERVER=synapse with OIDC/MAS: $HOMESERVER uses built-in password authentication (set PASSWORDS=true in $CONFIG_FILE or choose HOMESERVER=synapse)"
    fi
    if [ -n "$SMTP_HOST" ] || [ "$EMAIL_NOTIFICATIONS" = true ]; then
      die "SMTP_HOST / EMAIL_NOTIFICATIONS require HOMESERVER=synapse: $HOMESERVER does not configure SMTP email via eigenmatrix (clear SMTP_HOST / set EMAIL_NOTIFICATIONS=false in $CONFIG_FILE or choose HOMESERVER=synapse)"
    fi
    if [ "$BRIDGE_DOUBLE_PUPPET" = true ]; then
      die "BRIDGE_DOUBLE_PUPPET=true requires HOMESERVER=synapse (Synapse appservice files and REST Admin API)"
    fi
    if [ -n "$BRIDGES" ]; then
      die "Managed bridges ($BRIDGES) require HOMESERVER=synapse: $HOMESERVER registers appservices interactively via its #admins room rather than app_service_config_files (disable bridges in $INTEGRATIONS_FILE or choose HOMESERVER=synapse)"
    fi
    if [ "$ENABLE_WEBHOOKS" = true ]; then
      die "ENABLE_WEBHOOKS=true (Hookshot) requires HOMESERVER=synapse: $HOMESERVER registers appservices interactively via its #admins room rather than app_service_config_files"
    fi
    if [ "$ENABLE_DRAUPNIR" = true ]; then
      die "ENABLE_DRAUPNIR=true requires HOMESERVER=synapse (Synapse REST Admin provisioning and moderation API)"
    fi
    if [ "$ENABLE_AI_BOT" = true ]; then
      die "ENABLE_AI_BOT=true (Baibot) requires HOMESERVER=synapse (auto-provisioned bot password account via Synapse REST Admin API)"
    fi
  fi
  hs_stamp_check
}
postgres_needed() {
  if hs_is_synapse; then return 0; fi
  if [ "$ENABLE_MAUBOT" = true ]; then return 0; fi
  local _b
  for _b in $BRIDGES; do
    ! bridge_uses_db "$_b" || return 0
  done
  return 1
}
hs_stamp_file() { echo "$DATA_DIR/.eigenmatrix-homeserver"; }
hs_stamp_get() {
  local f; f="$(hs_stamp_file)"
  if [ -f "$f" ] && [ ! -L "$f" ]; then
    sed -n 's/^HOMESERVER=//p' "$f" | head -n 1
    return 0
  fi
  if [ -f "$DATA_DIR/synapse/homeserver.yaml" ] || [ -f "$SECRETS_DIR/signing.key" ]; then
    echo "synapse"
    return 0
  fi
  if [ -d "$DATA_DIR/homeserver/db" ] && [ -f "$DATA_DIR/homeserver/config.toml" ]; then
    if grep -qi 'continuwuity' "$DATA_DIR/homeserver/config.toml" 2>/dev/null; then
      echo "continuwuity"
    else
      echo "tuwunel"
    fi
    return 0
  fi
  echo ""
}
hs_stamp_check() {
  local stamped; stamped="$(hs_stamp_get)"
  if [ -n "$stamped" ] && [ "$stamped" != "$HOMESERVER" ]; then
    die "HOMESERVER=$HOMESERVER conflicts with the initialized homeserver engine '$stamped' in $DATA_DIR: homeserver engines cannot be swapped in place because databases (PostgreSQL vs RocksDB) and federation signing keys are incompatible. Keep HOMESERVER=$stamped, or follow docs/homeserver.md#changing-homeserver-engines for a clean rebuild"
  fi
}
hs_stamp_write() {
  [ -z "$PLAN_SHADOW" ] || return 0
  ensure_dir "$DATA_DIR"
  printf 'HOMESERVER=%s\n' "$HOMESERVER" | write_file "$(hs_stamp_file)"
}
hs_capabilities_json() { # [<engine>]
  local eng="${1:-$HOMESERVER}"
  if [ "$eng" = synapse ]; then
    echo '{"workers": true, "mas": true, "postgres_required": true, "admin_api": "rest", "appservice_mode": "file"}'
  else
    echo '{"workers": false, "mas": false, "postgres_required": false, "admin_api": "admin_room", "appservice_mode": "admin_register"}'
  fi
}

# Effective resolved topology state (populated by resolve_topology).
EFF_TOPOLOGY_ID="standard"
EFF_TOPOLOGY_ORIGIN="preset"
EFF_TOPOLOGY_REVISION=""
EFF_TOPOLOGY_CUSTOM_NAME=""
EFF_PRESET_ORIGIN=""
EFF_GENERIC_WORKERS=0
EFF_CLIENT_WORKERS=0
EFF_FED_READERS=0
EFF_FED_SENDERS=0
EFF_EVENT_PERSISTERS=0
EFF_MEDIA_WORKER=false
EFF_APPSERVICE_WORKER=false
EFF_BACKGROUND_WORKER=false
EFF_STREAM_WRITERS_MODE="auto"
EFF_DB_CP_MIN=5
EFF_DB_CP_MAX=10
EFF_DB_CP_MAX_SETTING="auto"
EFF_WORKER_MEM_LIMIT=""
EFF_MAIN_MEM_LIMIT=""
EFF_WORKER_CPUS=""
RESTORE_DEFER_TOPOLOGY=0

TOPOLOGY_REGISTRY_LOADED=0
TOPOLOGY_REGISTRY_SCHEMA=""
TOPOLOGY_REGISTRY_REVISION=""
TOPOLOGY_MIN_SYNAPSE=""
TOPOLOGY_PRESET_ORDER=()
declare -A TOPO_PRESET_NAME=()
declare -A TOPO_PRESET_SUMMARY=()
declare -A TOPO_PRESET_REDIS=()
declare -A TOPO_PRESET_ROLES=()
declare -A TOPO_PRESET_RAM_MIN=()
declare -A TOPO_PRESET_RAM_MAX=()
declare -A TOPO_PRESET_CPUS=()
declare -A TOPO_PRESET_CP_MIN=()
declare -A TOPO_PRESET_CP_MAX=()

# Whether a setting was set explicitly in config.env or the environment.
setting_is_explicit() { # <name>
  case "$CONFIG_NAMES $ENV_SETTINGS " in *" $1 "*) return 0 ;; esac
  return 1
}

# Strictly parse topologies.json (schema 1) without external JSON tools.
topology_registry_load() {
  [ "$TOPOLOGY_REGISTRY_LOADED" = 0 ] || return 0
  [ ! -L "$TOPOLOGIES_FILE" ] || die "refusing $TOPOLOGIES_FILE: it is a symbolic link"
  [ -e "$TOPOLOGIES_FILE" ] || die "topology registry $TOPOLOGIES_FILE is missing"
  [ -f "$TOPOLOGIES_FILE" ] && [ -r "$TOPOLOGIES_FILE" ] || die "topology registry $TOPOLOGIES_FILE is not a readable regular file"

  local parsed=""
  parsed="$(awk '
    function fail(msg) { print "topologies.json parse error: " msg > "/dev/stderr"; had_err = 1; exit 1 }
    function skip_ws() {
      while (pos <= len) {
        c = substr(s, pos, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") pos++
        else break
      }
    }
    function peek() { skip_ws(); if (pos > len) return ""; return substr(s, pos, 1) }
    function expect(ch) { if (peek() != ch) fail("expected " ch " at byte " pos); pos++ }
    function parse_string(   out, ch, esc, hex) {
      expect("\""); out = ""
      while (pos <= len) {
        ch = substr(s, pos, 1); pos++
        if (ch == "\"") { tok_str = out; return }
        if (ch == "\\") {
          if (pos > len) fail("unterminated escape")
          esc = substr(s, pos, 1); pos++
          if (esc == "\"" || esc == "\\" || esc == "/") out = out esc
          else if (esc == "b" || esc == "f" || esc == "n" || esc == "r" || esc == "t") fail("control character escape not allowed in string")
          else if (esc == "u") {
            hex = substr(s, pos, 4)
            if (hex !~ /^[0-9A-Fa-f]{4}$/) fail("invalid unicode escape")
            if (hex ~ /^00([01][0-9A-Fa-f]|7[Ff])$/) fail("control character unicode escape not allowed in string")
            pos += 4; out = out "\\u" hex
          } else fail("invalid escape \\" esc)
        } else {
          if (ch ~ /[\000-\037\177]/) fail("control character not allowed in string")
          out = out ch
        }
      }
      fail("unterminated string")
    }
    function parse_number(   rest) {
      skip_ws(); rest = substr(s, pos)
      if (!match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) fail("invalid number at byte " pos)
      tok_num = substr(rest, 1, RLENGTH); pos += RLENGTH
    }
    function parse_int() {
      parse_number()
      if (tok_num !~ /^(0|[1-9][0-9]*)$/) fail("expected non-negative integer, got " tok_num)
    }
    function parse_bool(   rest) {
      skip_ws(); rest = substr(s, pos)
      if (substr(rest, 1, 4) == "true") { tok_bool = "true"; pos += 4 }
      else if (substr(rest, 1, 5) == "false") { tok_bool = "false"; pos += 5 }
      else fail("expected boolean at byte " pos)
    }
    function skip_value(   ch, rest) {
      ch = peek()
      if (ch == "\"") { parse_string(); return }
      if (ch == "{") {
        pos++
        if (peek() == "}") { pos++; return }
        while (1) {
          parse_string(); expect(":"); skip_value()
          ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; return }
          fail("expected , or } in object at byte " pos)
        }
      }
      if (ch == "[") {
        pos++
        if (peek() == "]") { pos++; return }
        while (1) {
          skip_value(); ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "]") { pos++; return }
          fail("expected , or ] in array at byte " pos)
        }
      }
      rest = substr(s, pos)
      if (substr(rest, 1, 4) == "true") { pos += 4; return }
      if (substr(rest, 1, 5) == "false") { pos += 5; return }
      if (substr(rest, 1, 4) == "null") { pos += 4; return }
      parse_number()
    }
    function parse_roles(   rk, ch) {
      expect("{")
      r_gen = 0; r_cli = 0; r_fr = 0; r_fs = 0; r_ep = 0; r_med = 0; r_as = 0; r_bg = 0
      if (peek() == "}") { pos++; return }
      while (1) {
        parse_string(); rk = tok_str; expect(":"); parse_int()
        if (rk == "generic") r_gen = tok_num + 0
        else if (rk == "client") r_cli = tok_num + 0
        else if (rk == "federation_reader") r_fr = tok_num + 0
        else if (rk == "federation_sender") r_fs = tok_num + 0
        else if (rk == "event_persister") r_ep = tok_num + 0
        else if (rk == "media") r_med = tok_num + 0
        else if (rk == "appservice") r_as = tok_num + 0
        else if (rk == "background") r_bg = tok_num + 0
        else fail("unknown role " rk)
        ch = peek()
        if (ch == ",") { pos++; continue }
        if (ch == "}") { pos++; return }
        fail("expected , or } in roles at byte " pos)
      }
    }
    function parse_preset(   pk, ch, pid, pname, psum, preq, pmin, pmax, prmin, prmax, pcpu) {
      expect("{")
      pid = ""; pname = ""; psum = ""; preq = "false"; pmin = 5; pmax = 10; prmin = 0; prmax = 0; pcpu = 1
      r_gen = 0; r_cli = 0; r_fr = 0; r_fs = 0; r_ep = 0; r_med = 0; r_as = 0; r_bg = 0
      if (peek() != "}") {
        while (1) {
          parse_string(); pk = tok_str; expect(":")
          if (pk == "id") { parse_string(); pid = tok_str }
          else if (pk == "name") { parse_string(); pname = tok_str }
          else if (pk == "summary") { parse_string(); psum = tok_str }
          else if (pk == "requires_redis") { parse_bool(); preq = tok_bool }
          else if (pk == "roles") { parse_roles() }
          else if (pk == "db_cp_min") { parse_int(); pmin = tok_num }
          else if (pk == "db_cp_max") { parse_int(); pmax = tok_num }
          else if (pk == "est_ram_mib_min") { parse_int(); prmin = tok_num }
          else if (pk == "est_ram_mib_max") { parse_int(); prmax = tok_num }
          else if (pk == "est_cpu_cores") { parse_number(); pcpu = tok_num }
          else { skip_value() }
          ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; break }
          fail("expected , or } in preset at byte " pos)
        }
      } else { pos++ }
      if (pid == "") fail("preset missing id")
      if (r_gen > 8 || r_cli > 8 || r_fr > 4 || r_fs > 4 || r_ep > 4 || r_med > 1 || r_as > 1 || r_bg > 1) fail("preset " pid " role count out of range")
      if (r_gen > 0 && r_cli > 0) fail("preset " pid " cannot enable both generic and client roles")
      if (r_gen + r_cli + r_fr + r_fs + r_ep + r_med + r_as + r_bg > 16) fail("preset " pid " total worker count exceeds 16")
      printf "PRESET\037%s\037%s\037%s\037%s\037%d:%d:%d:%d:%d:%d:%d:%d\037%s\037%s\037%s\037%s\037%s\037_\n", \
        pid, pname, preq, pcpu, r_gen, r_cli, r_fr, r_fs, r_ep, r_med, r_as, r_bg, \
        pmin, pmax, prmin, prmax, psum
    }
    { s = s $0 "\n" }
    END {
      if (had_err) exit 1
      len = length(s); pos = 1
      expect("{")
      if (peek() != "}") {
        while (1) {
          parse_string(); k = tok_str; expect(":")
          if (k == "schema") { parse_int(); printf "META\037schema\037%s\037_\n", tok_num }
          else if (k == "registry_revision") { parse_string(); printf "META\037registry_revision\037%s\037_\n", tok_str }
          else if (k == "min_synapse_version") { parse_string(); printf "META\037min_synapse_version\037%s\037_\n", tok_str }
          else if (k == "presets") {
            expect("[")
            if (peek() != "]") {
              while (1) {
                parse_preset()
                ch = peek()
                if (ch == ",") { pos++; continue }
                if (ch == "]") { pos++; break }
                fail("expected , or ] in presets at byte " pos)
              }
            } else { pos++ }
          } else { skip_value() }
          ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; break }
          fail("expected , or } at top level at byte " pos)
        }
      } else { pos++ }
      skip_ws()
      if (pos <= len) fail("trailing characters at byte " pos)
    }
  ' "$TOPOLOGIES_FILE")" || die "failed to parse $TOPOLOGIES_FILE"

  TOPOLOGY_PRESET_ORDER=()
  TOPO_PRESET_NAME=(); TOPO_PRESET_SUMMARY=(); TOPO_PRESET_REDIS=()
  TOPO_PRESET_ROLES=(); TOPO_PRESET_RAM_MIN=(); TOPO_PRESET_RAM_MAX=()
  TOPO_PRESET_CPUS=(); TOPO_PRESET_CP_MIN=(); TOPO_PRESET_CP_MAX=()

  local kind f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 _end
  while IFS=$'\x1f' read -r kind f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 _end; do
    case "$kind" in
      META)
        case "$f1" in
          schema) TOPOLOGY_REGISTRY_SCHEMA="$f2" ;;
          registry_revision) TOPOLOGY_REGISTRY_REVISION="$f2" ;;
          min_synapse_version) TOPOLOGY_MIN_SYNAPSE="$f2" ;;
        esac ;;
      PRESET)
        TOPOLOGY_PRESET_ORDER+=("$f1")
        TOPO_PRESET_NAME[$f1]="$f2"
        TOPO_PRESET_REDIS[$f1]="$f3"
        TOPO_PRESET_CPUS[$f1]="$f4"
        TOPO_PRESET_ROLES[$f1]="$f5"
        TOPO_PRESET_CP_MIN[$f1]="$f6"
        TOPO_PRESET_CP_MAX[$f1]="$f7"
        TOPO_PRESET_RAM_MIN[$f1]="$f8"
        TOPO_PRESET_RAM_MAX[$f1]="$f9"
        TOPO_PRESET_SUMMARY[$f1]="$f10" ;;
    esac
  done <<<"$parsed"

  [ "$TOPOLOGY_REGISTRY_SCHEMA" = 1 ] || die "unsupported schema '$TOPOLOGY_REGISTRY_SCHEMA' in $TOPOLOGIES_FILE (expected 1)"
  [ -n "$TOPOLOGY_REGISTRY_REVISION" ] || die "$TOPOLOGIES_FILE is missing registry_revision"
  local req_p
  for req_p in standard lightweight client federation media bridge balanced high-throughput custom; do
    [ -n "${TOPO_PRESET_ROLES[$req_p]+x}" ] || die "$TOPOLOGIES_FILE is missing required preset '$req_p'"
  done
  TOPOLOGY_REGISTRY_LOADED=1
}

# Extract a top-level raw JSON member (such as worker_roles or presets) from topologies.json.
topology_registry_json_member() { # <key>
  awk -v want="$1" '
    function fail(msg) { print "topologies.json error: " msg > "/dev/stderr"; had_err = 1; exit 1 }
    function skip_ws() {
      while (pos <= len) {
        c = substr(s, pos, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") pos++
        else break
      }
    }
    function peek() { skip_ws(); if (pos > len) return ""; return substr(s, pos, 1) }
    function expect(ch) { if (peek() != ch) fail("expected " ch); pos++ }
    function parse_string(   out, ch, esc) {
      expect("\""); out = ""
      while (pos <= len) {
        ch = substr(s, pos, 1); pos++
        if (ch == "\"") { tok_str = out; return }
        if (ch == "\\") { esc = substr(s, pos, 1); pos++; if (esc == "u") pos += 4; out = out esc }
        else out = out ch
      }
      fail("unterminated string")
    }
    function skip_value(   ch, rest) {
      ch = peek()
      if (ch == "\"") { parse_string(); return }
      if (ch == "{") {
        pos++
        if (peek() == "}") { pos++; return }
        while (1) {
          parse_string(); expect(":"); skip_value(); ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; return }
          fail("bad object")
        }
      }
      if (ch == "[") {
        pos++
        if (peek() == "]") { pos++; return }
        while (1) {
          skip_value(); ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "]") { pos++; return }
          fail("bad array")
        }
      }
      rest = substr(s, pos)
      if (substr(rest, 1, 4) == "true" || substr(rest, 1, 4) == "null") { pos += 4; return }
      if (substr(rest, 1, 5) == "false") { pos += 5; return }
      if (match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) { pos += RLENGTH; return }
      fail("bad token")
    }
    { s = s $0 "\n" }
    END {
      if (had_err) exit 1
      len = length(s); pos = 1
      expect("{")
      if (peek() != "}") {
        while (1) {
          parse_string(); k = tok_str; expect(":")
          skip_ws(); vs = pos; skip_value(); ve = pos
          if (k == want) { printf "%s\n", substr(s, vs, ve - vs); exit 0 }
          ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; break }
          fail("bad top object")
        }
      }
      exit 1
    }
  ' "$TOPOLOGIES_FILE"
}

# Validate and load a saved custom topology file from DATA_DIR/topologies/<name>.json.
# Populates CUSTOM_TOPO_* variables. Refuses symlinks and path traversal fail-closed.
CUSTOM_TOPO_NAME=""
CUSTOM_TOPO_ROLES=""
CUSTOM_TOPO_SWMODE=""
CUSTOM_TOPO_CP_MIN=""
CUSTOM_TOPO_CP_MAX=""
CUSTOM_TOPO_WMEM=""
CUSTOM_TOPO_MMEM=""
CUSTOM_TOPO_WCPUS=""
CUSTOM_TOPO_SAVED_AT=""
CUSTOM_TOPO_SOURCE=""
CUSTOM_TOPO_ORIGIN_PRESET=""

topology_custom_name_ok() { # <name>
  [[ $1 =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]]
}

topology_custom_load() { # <name> [quiet]
  local name="$1" quiet="${2:-0}" dir="$DATA_DIR/topologies" f
  topology_custom_name_ok "$name" || { [ "$quiet" = 1 ] && return 1 || die "invalid custom topology name '$name' (use lower-case letters, digits, '-' and '_', up to 32 characters)"; }
  [ ! -L "$dir" ] || { [ "$quiet" = 1 ] && return 1 || die "refusing $dir: it is a symbolic link"; }
  f="$dir/$name.json"
  [ ! -L "$f" ] || { [ "$quiet" = 1 ] && return 1 || die "refusing $f: it is a symbolic link"; }
  if [ ! -e "$f" ]; then
    [ "$quiet" = 1 ] && return 1 || die "saved custom topology 'custom:$name' not found at $f (save one with 'eigenmatrix topology save-custom $name')"
  fi
  [ -f "$f" ] && [ -r "$f" ] || { [ "$quiet" = 1 ] && return 1 || die "refusing $f: must be a readable regular file"; }

  local parsed=""
  parsed="$(awk -v want_name="$name" '
    function fail(msg) { print "custom topology parse error: " msg > "/dev/stderr"; had_err = 1; exit 1 }
    function skip_ws() {
      while (pos <= len) {
        c = substr(s, pos, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") pos++
        else break
      }
    }
    function peek() { skip_ws(); if (pos > len) return ""; return substr(s, pos, 1) }
    function expect(ch) { if (peek() != ch) fail("expected " ch " at byte " pos); pos++ }
    function parse_string(   out, ch, esc, hex) {
      expect("\""); out = ""
      while (pos <= len) {
        ch = substr(s, pos, 1); pos++
        if (ch == "\"") { tok_str = out; return }
        if (ch == "\\") {
          if (pos > len) fail("unterminated escape")
          esc = substr(s, pos, 1); pos++
          if (esc == "\"" || esc == "\\" || esc == "/") out = out esc
          else if (esc == "b" || esc == "f" || esc == "n" || esc == "r" || esc == "t") fail("control character escape not allowed in string")
          else if (esc == "u") {
            hex = substr(s, pos, 4)
            if (hex !~ /^[0-9A-Fa-f]{4}$/) fail("invalid unicode escape")
            if (hex ~ /^00([01][0-9A-Fa-f]|7[Ff])$/) fail("control character unicode escape not allowed in string")
            pos += 4; out = out "\\u" hex
          } else fail("invalid escape \\" esc)
        } else {
          if (ch ~ /[\000-\037\177]/) fail("control character not allowed in string")
          out = out ch
        }
      }
      fail("unterminated string")
    }
    function parse_number(   rest) {
      skip_ws(); rest = substr(s, pos)
      if (!match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) fail("invalid number at byte " pos)
      tok_num = substr(rest, 1, RLENGTH); pos += RLENGTH
    }
    function parse_int() {
      parse_number()
      if (tok_num !~ /^(0|[1-9][0-9]*)$/) fail("expected non-negative integer, got " tok_num)
    }
    function skip_value(   ch, rest) {
      ch = peek()
      if (ch == "\"") { parse_string(); return }
      if (ch == "{") {
        pos++
        if (peek() == "}") { pos++; return }
        while (1) {
          parse_string(); expect(":"); skip_value(); ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; return }
          fail("bad object")
        }
      }
      if (ch == "[") {
        pos++
        if (peek() == "]") { pos++; return }
        while (1) {
          skip_value(); ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "]") { pos++; return }
          fail("bad array")
        }
      }
      rest = substr(s, pos)
      if (substr(rest, 1, 4) == "true" || substr(rest, 1, 4) == "null") { pos += 4; return }
      if (substr(rest, 1, 5) == "false") { pos += 5; return }
      parse_number()
    }
    function parse_roles(   rk, ch) {
      expect("{")
      seen_roles = 1
      r_gen = 0; r_cli = 0; r_fr = 0; r_fs = 0; r_ep = 0; r_med = 0; r_as = 0; r_bg = 0
      if (peek() == "}") { pos++; return }
      while (1) {
        parse_string(); rk = tok_str; expect(":"); parse_int()
        if (rk == "generic") r_gen = tok_num + 0
        else if (rk == "client") r_cli = tok_num + 0
        else if (rk == "federation_reader") r_fr = tok_num + 0
        else if (rk == "federation_sender") r_fs = tok_num + 0
        else if (rk == "event_persister") r_ep = tok_num + 0
        else if (rk == "media") r_med = tok_num + 0
        else if (rk == "appservice") r_as = tok_num + 0
        else if (rk == "background") r_bg = tok_num + 0
        else fail("unknown role " rk)
        ch = peek()
        if (ch == ",") { pos++; continue }
        if (ch == "}") { pos++; return }
        fail("expected , or } in roles")
      }
    }
    { s = s $0 "\n" }
    END {
      if (had_err) exit 1
      len = length(s); pos = 1
      schema = -1; cname = ""; swm = ""; cpmin = ""; cpmax = ""; wmem = ""; mmem = ""; wcpu = ""; sat = ""; src = ""; orig = ""
      seen_roles = 0
      expect("{")
      if (peek() != "}") {
        while (1) {
          parse_string(); k = tok_str; expect(":")
          if (k == "schema") { parse_int(); schema = tok_num + 0 }
          else if (k == "name") { parse_string(); cname = tok_str }
          else if (k == "roles") { parse_roles() }
          else if (k == "stream_writers_mode") { parse_string(); swm = tok_str }
          else if (k == "db_cp_min") { parse_int(); cpmin = tok_num }
          else if (k == "db_cp_max") {
            if (peek() == "\"") { parse_string(); cpmax = tok_str }
            else { parse_int(); cpmax = tok_num }
          }
          else if (k == "worker_mem_limit") { parse_string(); wmem = tok_str }
          else if (k == "main_mem_limit") { parse_string(); mmem = tok_str }
          else if (k == "worker_cpus") { parse_string(); wcpu = tok_str }
          else if (k == "saved_at") { parse_string(); sat = tok_str }
          else if (k == "source_topology") { parse_string(); src = tok_str }
          else if (k == "origin_preset") { parse_string(); orig = tok_str }
          else { skip_value() }
          ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; break }
          fail("expected , or } at top level")
        }
      } else { pos++ }
      skip_ws()
      if (pos <= len) fail("trailing characters")
      if (schema != 1) fail("unsupported schema " schema)
      if (cname != want_name) fail("name mismatch: expected " want_name ", got " cname)
      if (!seen_roles) fail("missing roles object")
      if (r_gen > 8 || r_cli > 8 || r_fr > 4 || r_fs > 4 || r_ep > 4 || r_med > 1 || r_as > 1 || r_bg > 1) fail("role count out of range")
      if (r_gen > 0 && r_cli > 0) fail("generic and client roles cannot both be non-zero")
      if (r_gen + r_cli + r_fr + r_fs + r_ep + r_med + r_as + r_bg > 16) fail("total worker count exceeds 16")
      printf "%s\037%d:%d:%d:%d:%d:%d:%d:%d\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037_\n", \
        cname, r_gen, r_cli, r_fr, r_fs, r_ep, r_med, r_as, r_bg, \
        swm, cpmin, cpmax, wmem, mmem, wcpu, sat, src, orig
    }
  ' "$f" 2>&1)" || {
    if [ "$quiet" = 1 ]; then return 1; fi
    die "invalid saved custom topology $f: $parsed"
  }

  local _end
  IFS=$'\x1f' read -r CUSTOM_TOPO_NAME CUSTOM_TOPO_ROLES CUSTOM_TOPO_SWMODE CUSTOM_TOPO_CP_MIN CUSTOM_TOPO_CP_MAX CUSTOM_TOPO_WMEM CUSTOM_TOPO_MMEM CUSTOM_TOPO_WCPUS CUSTOM_TOPO_SAVED_AT CUSTOM_TOPO_SOURCE CUSTOM_TOPO_ORIGIN_PRESET _end <<<"$parsed"
  if [ -n "$CUSTOM_TOPO_SWMODE" ] && ! setting_value_ok swmode "$CUSTOM_TOPO_SWMODE"; then
    [ "$quiet" = 1 ] && return 1 || die "invalid stream_writers_mode '$CUSTOM_TOPO_SWMODE' in $f"
  fi
  if [ -n "$CUSTOM_TOPO_CP_MIN" ] && ! setting_value_ok dbpool "$CUSTOM_TOPO_CP_MIN"; then
    [ "$quiet" = 1 ] && return 1 || die "invalid db_cp_min '$CUSTOM_TOPO_CP_MIN' in $f"
  fi
  if [ -n "$CUSTOM_TOPO_CP_MAX" ] && ! setting_value_ok dbpool_auto "$CUSTOM_TOPO_CP_MAX"; then
    [ "$quiet" = 1 ] && return 1 || die "invalid db_cp_max '$CUSTOM_TOPO_CP_MAX' in $f"
  fi
  if [ -n "$CUSTOM_TOPO_WMEM" ] && [ "$CUSTOM_TOPO_WMEM" != - ]; then
    local _cwmb
    _cwmb="$(memlimit_bytes "$CUSTOM_TOPO_WMEM")"
    if [ -z "$_cwmb" ] || (( _cwmb < 268435456 || _cwmb > 34359738368 )); then
      [ "$quiet" = 1 ] && return 1 || die "invalid worker_mem_limit '$CUSTOM_TOPO_WMEM' in $f (must be - or 256m to 32g)"
    fi
  fi
  if [ -n "$CUSTOM_TOPO_MMEM" ] && [ "$CUSTOM_TOPO_MMEM" != - ] && ! setting_value_ok memlimit "$CUSTOM_TOPO_MMEM"; then
    [ "$quiet" = 1 ] && return 1 || die "invalid main_mem_limit '$CUSTOM_TOPO_MMEM' in $f"
  fi
  if [ -n "$CUSTOM_TOPO_WCPUS" ] && [ "$CUSTOM_TOPO_WCPUS" != - ] && ! setting_value_ok cpulimit "$CUSTOM_TOPO_WCPUS"; then
    [ "$quiet" = 1 ] && return 1 || die "invalid worker_cpus '$CUSTOM_TOPO_WCPUS' in $f"
  fi
  if [ -n "$CUSTOM_TOPO_ORIGIN_PRESET" ]; then
    case "$CUSTOM_TOPO_ORIGIN_PRESET" in
      standard|lightweight|client|federation|media|bridge|balanced|high-throughput|custom) ;;
      *) [ "$quiet" = 1 ] && return 1 || die "invalid origin_preset '$CUSTOM_TOPO_ORIGIN_PRESET' in $f" ;;
    esac
  fi
  return 0
}

# Unpack a colon-separated role tuple "gen:cli:fr:fs:ep:med:as:bg" into EFF_* variables.
topology_apply_roles_tuple() { # <tuple>
  local r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg
  IFS=: read -r r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg <<<"$1"
  EFF_GENERIC_WORKERS="$r_gen"
  EFF_CLIENT_WORKERS="$r_cli"
  EFF_FED_READERS="$r_fr"
  EFF_FED_SENDERS="$r_fs"
  EFF_EVENT_PERSISTERS="$r_ep"
  if [ "$r_med" -gt 0 ]; then EFF_MEDIA_WORKER=true; else EFF_MEDIA_WORKER=false; fi
  if [ "$r_as" -gt 0 ]; then EFF_APPSERVICE_WORKER=true; else EFF_APPSERVICE_WORKER=false; fi
  if [ "$r_bg" -gt 0 ]; then EFF_BACKGROUND_WORKER=true; else EFF_BACKGROUND_WORKER=false; fi
}

# Resolve effective Synapse worker topology, DB pool bounds, and container resource limits.
resolve_topology() {
  topology_registry_load
  EFF_TOPOLOGY_ID="standard"
  EFF_TOPOLOGY_ORIGIN="preset"
  EFF_TOPOLOGY_CUSTOM_NAME=""
  EFF_PRESET_ORIGIN=""
  EFF_GENERIC_WORKERS=0
  EFF_CLIENT_WORKERS=0
  EFF_FED_READERS=0
  EFF_FED_SENDERS=0
  EFF_EVENT_PERSISTERS=0
  EFF_MEDIA_WORKER=false
  EFF_APPSERVICE_WORKER=false
  EFF_BACKGROUND_WORKER=false
  EFF_STREAM_WRITERS_MODE="$SYNAPSE_STREAM_WRITERS_MODE"
  EFF_DB_CP_MIN="$SYNAPSE_DB_CP_MIN"
  EFF_DB_CP_MAX=10
  EFF_DB_CP_MAX_SETTING="$SYNAPSE_DB_CP_MAX"
  EFF_WORKER_MEM_LIMIT=""
  EFF_MAIN_MEM_LIMIT=""
  EFF_WORKER_CPUS=""

  if [ -n "$SYNAPSE_TOPOLOGY_REVISION" ] && [ "$SYNAPSE_TOPOLOGY_REVISION" != - ]; then
    EFF_TOPOLOGY_REVISION="$SYNAPSE_TOPOLOGY_REVISION"
  else
    EFF_TOPOLOGY_REVISION="$TOPOLOGY_REGISTRY_REVISION"
  fi

  local raw_fed_senders="$SYNAPSE_FEDERATION_SENDERS"
  if [ "$raw_fed_senders" -eq 0 ] && [ "$SYNAPSE_FEDERATION_SENDER" = true ]; then
    raw_fed_senders=1
  fi
  if [ "$SYNAPSE_WORKERS" -gt 0 ] && [ "$SYNAPSE_CLIENT_WORKERS" -gt 0 ]; then
    die "SYNAPSE_WORKERS ($SYNAPSE_WORKERS) and SYNAPSE_CLIENT_WORKERS ($SYNAPSE_CLIENT_WORKERS) cannot both be non-zero: use SYNAPSE_WORKERS for combined generic client+federation workers, or SYNAPSE_CLIENT_WORKERS for dedicated client-only workers"
  fi

  local any_explicit_role=0
  if [ "$SYNAPSE_WORKERS" -gt 0 ] || [ "$SYNAPSE_CLIENT_WORKERS" -gt 0 ] \
     || [ "$SYNAPSE_FEDERATION_READERS" -gt 0 ] || [ "$raw_fed_senders" -gt 0 ] \
     || [ "$SYNAPSE_EVENT_PERSISTERS" -gt 0 ] || [ "$SYNAPSE_MEDIA_WORKER" = true ] \
     || [ "$SYNAPSE_APPSERVICE_WORKER" = true ] || [ "$SYNAPSE_BACKGROUND_WORKER" = true ]; then
    any_explicit_role=1
  fi

  local want_cp_max="$SYNAPSE_DB_CP_MAX"
  local want_wmem="$SYNAPSE_WORKER_MEM_LIMIT"
  local want_mmem="$SYNAPSE_MAIN_MEM_LIMIT"
  local want_wcpu="$SYNAPSE_WORKER_CPUS"

  case "$SYNAPSE_TOPOLOGY" in
    standard)
      if [ "$any_explicit_role" = 1 ]; then
        if setting_is_explicit SYNAPSE_TOPOLOGY; then
          die "SYNAPSE_TOPOLOGY=standard selects monolithic Synapse (no workers), but individual worker role settings are also set in $(settings_files); remove the individual role settings or set SYNAPSE_TOPOLOGY=custom"
        fi
        EFF_TOPOLOGY_ID="custom"
        EFF_TOPOLOGY_ORIGIN="legacy-compat"
        EFF_GENERIC_WORKERS="$SYNAPSE_WORKERS"
        EFF_CLIENT_WORKERS="$SYNAPSE_CLIENT_WORKERS"
        EFF_FED_READERS="$SYNAPSE_FEDERATION_READERS"
        EFF_FED_SENDERS="$raw_fed_senders"
        EFF_EVENT_PERSISTERS="$SYNAPSE_EVENT_PERSISTERS"
        EFF_MEDIA_WORKER="$SYNAPSE_MEDIA_WORKER"
        EFF_APPSERVICE_WORKER="$SYNAPSE_APPSERVICE_WORKER"
        EFF_BACKGROUND_WORKER="$SYNAPSE_BACKGROUND_WORKER"
      else
        EFF_TOPOLOGY_ID="standard"
        EFF_TOPOLOGY_ORIGIN="preset"
        topology_apply_roles_tuple "${TOPO_PRESET_ROLES[standard]}"
      fi ;;
    lightweight|client|federation|media|bridge|balanced|high-throughput)
      if [ "$any_explicit_role" = 1 ]; then
        die "SYNAPSE_TOPOLOGY=$SYNAPSE_TOPOLOGY defines a fixed worker role layout, but individual worker role settings are also set in $(settings_files); remove the individual role settings or set SYNAPSE_TOPOLOGY=custom"
      fi
      EFF_TOPOLOGY_ID="$SYNAPSE_TOPOLOGY"
      EFF_TOPOLOGY_ORIGIN="preset"
      EFF_PRESET_ORIGIN="$SYNAPSE_TOPOLOGY"
      topology_apply_roles_tuple "${TOPO_PRESET_ROLES[$SYNAPSE_TOPOLOGY]}" ;;
    custom)
      EFF_TOPOLOGY_ID="custom"
      EFF_TOPOLOGY_ORIGIN="custom"
      EFF_GENERIC_WORKERS="$SYNAPSE_WORKERS"
      EFF_CLIENT_WORKERS="$SYNAPSE_CLIENT_WORKERS"
      EFF_FED_READERS="$SYNAPSE_FEDERATION_READERS"
      EFF_FED_SENDERS="$raw_fed_senders"
      EFF_EVENT_PERSISTERS="$SYNAPSE_EVENT_PERSISTERS"
      EFF_MEDIA_WORKER="$SYNAPSE_MEDIA_WORKER"
      EFF_APPSERVICE_WORKER="$SYNAPSE_APPSERVICE_WORKER"
      EFF_BACKGROUND_WORKER="$SYNAPSE_BACKGROUND_WORKER" ;;
    custom:*)
      local cname="${SYNAPSE_TOPOLOGY#custom:}"
      if [ "$any_explicit_role" = 1 ]; then
        die "SYNAPSE_TOPOLOGY=$SYNAPSE_TOPOLOGY loads roles from $DATA_DIR/topologies/$cname.json, but individual worker role settings are also set in $(settings_files); remove the individual role settings or set SYNAPSE_TOPOLOGY=custom"
      fi
      if [ "$RESTORE_DEFER_TOPOLOGY" = 1 ]; then
        [ ! -L "$DATA_DIR/topologies" ] || die "refusing $DATA_DIR/topologies: it is a symbolic link"
        [ ! -L "$DATA_DIR/topologies/$cname.json" ] || die "refusing $DATA_DIR/topologies/$cname.json: it is a symbolic link"
        EFF_TOPOLOGY_ID="custom:$cname"
        EFF_TOPOLOGY_ORIGIN="saved-custom"
        EFF_TOPOLOGY_CUSTOM_NAME="$cname"
      else
        topology_custom_load "$cname"
        EFF_TOPOLOGY_ID="custom:$cname"
        EFF_TOPOLOGY_ORIGIN="saved-custom"
        EFF_TOPOLOGY_CUSTOM_NAME="$cname"
        EFF_PRESET_ORIGIN="$CUSTOM_TOPO_ORIGIN_PRESET"
        topology_apply_roles_tuple "$CUSTOM_TOPO_ROLES"
        if ! setting_is_explicit SYNAPSE_STREAM_WRITERS_MODE && [ -n "$CUSTOM_TOPO_SWMODE" ]; then
          EFF_STREAM_WRITERS_MODE="$CUSTOM_TOPO_SWMODE"
        fi
        if ! setting_is_explicit SYNAPSE_DB_CP_MIN && [ -n "$CUSTOM_TOPO_CP_MIN" ]; then
          EFF_DB_CP_MIN="$CUSTOM_TOPO_CP_MIN"
        fi
        if ! setting_is_explicit SYNAPSE_DB_CP_MAX && [ -n "$CUSTOM_TOPO_CP_MAX" ]; then
          want_cp_max="$CUSTOM_TOPO_CP_MAX"
        fi
        if ! setting_is_explicit SYNAPSE_WORKER_MEM_LIMIT && [ -n "$CUSTOM_TOPO_WMEM" ]; then
          want_wmem="$CUSTOM_TOPO_WMEM"
        fi
        if ! setting_is_explicit SYNAPSE_MAIN_MEM_LIMIT && [ -n "$CUSTOM_TOPO_MMEM" ]; then
          want_mmem="$CUSTOM_TOPO_MMEM"
        fi
        if ! setting_is_explicit SYNAPSE_WORKER_CPUS && [ -n "$CUSTOM_TOPO_WCPUS" ]; then
          want_wcpu="$CUSTOM_TOPO_WCPUS"
        fi
      fi ;;
    *)
      die "unknown SYNAPSE_TOPOLOGY '$SYNAPSE_TOPOLOGY'" ;;
  esac

  if [ "$EFF_GENERIC_WORKERS" -gt 0 ] && [ "$EFF_CLIENT_WORKERS" -gt 0 ]; then
    die "resolved topology cannot enable both generic ($EFF_GENERIC_WORKERS) and client ($EFF_CLIENT_WORKERS) workers simultaneously"
  fi

  local total_w
  total_w="$(synapse_worker_count)"
  if [ "$total_w" -gt 16 ]; then
    die "total Synapse worker count is $total_w, which exceeds the single-host limit of 16 workers; reduce worker counts or choose a smaller topology"
  fi

  if [ -n "$want_wmem" ] && [ "$want_wmem" != - ]; then
    local wmb
    wmb="$(memlimit_bytes "$want_wmem")"
    if [ -z "$wmb" ] || (( wmb < 268435456 || wmb > 34359738368 )); then
      die "SYNAPSE_WORKER_MEM_LIMIT must be - or between 256m and 32g (found '$want_wmem')"
    fi
    EFF_WORKER_MEM_LIMIT="${want_wmem,,}"
  fi
  if [ -n "$want_mmem" ] && [ "$want_mmem" != - ]; then
    local mmb
    mmb="$(memlimit_bytes "$want_mmem")"
    if [ -z "$mmb" ] || (( mmb < 268435456 || mmb > 68719476736 )); then
      die "SYNAPSE_MAIN_MEM_LIMIT must be - or between 256m and 64g (found '$want_mmem')"
    fi
    EFF_MAIN_MEM_LIMIT="${want_mmem,,}"
  fi
  if [ -n "$want_wcpu" ] && [ "$want_wcpu" != - ]; then
    EFF_WORKER_CPUS="$want_wcpu"
  fi

  EFF_DB_CP_MAX_SETTING="$want_cp_max"
  if [ "$want_cp_max" = auto ]; then
    if [ "$total_w" -le 4 ]; then EFF_DB_CP_MAX=10
    elif [ "$total_w" -le 8 ]; then EFF_DB_CP_MAX=8
    else EFF_DB_CP_MAX=7
    fi
  else
    EFF_DB_CP_MAX="$want_cp_max"
  fi
  if (( 10#$EFF_DB_CP_MIN > 10#$EFF_DB_CP_MAX )); then
    die "SYNAPSE_DB_CP_MIN ($EFF_DB_CP_MIN) must not exceed effective SYNAPSE_DB_CP_MAX ($EFF_DB_CP_MAX)"
  fi
}

# Dependency engine: list every enabled component that requires a Redis/Valkey bus.
redis_required_by() {
  ! synapse_workers_enabled || echo "synapse-workers"
}

# Effective resolved Redis state (populated by resolve_redis).
EFF_REDIS_MODE="disabled"
EFF_REDIS_REQUIRED_BY=""
EFF_REDIS_TLS="false"
EFF_REDIS_HOST=""
EFF_REDIS_PORT=""
EFF_VALKEY_MAXMEMORY="256m"

redis_enabled()  { [ "$EFF_REDIS_MODE" != disabled ]; }
redis_managed()  { [ "$EFF_REDIS_MODE" = managed ]; }
redis_external() { [ "$EFF_REDIS_MODE" = external ]; }

# Whether <host> is private, loopback, or a local/Docker bare hostname.
# Rejects integer, hex, octal, and non-canonical dotted IPv4 forms (which
# glibc/getaddrinfo could resolve to public IPv4 addresses).
redis_host_private() { # <host>
  local h="${1,,}" a b c d
  # Reject pure integer (e.g. 134744072 -> 8.8.8.8) and hex integer (e.g. 0x08080808)
  if [[ $h =~ ^[0-9]+$ ]] || [[ $h =~ ^0x[0-9a-f]+$ ]]; then return 1; fi
  # Bare hostname without dot or colon (Docker container or local hostname)
  case "$h" in *.*|*:*) ;; *) return 0 ;; esac
  # Any dotted numeric/hex/octal-looking form must be canonical 4-octet decimal IPv4
  if [[ $h =~ ^[0-9a-fx]+(\.[0-9a-fx]+)+$ ]]; then
    [[ $h =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] || return 1
    a="${BASH_REMATCH[1]}"; b="${BASH_REMATCH[2]}"; c="${BASH_REMATCH[3]}"; d="${BASH_REMATCH[4]}"
    (( a <= 255 && b <= 255 && c <= 255 && d <= 255 )) || return 1
    [ "$a" = 10 ] || [ "$a" = 127 ] \
      || { [ "$a" = 172 ] && (( b >= 16 && b <= 31 )); } \
      || { [ "$a" = 192 ] && [ "$b" = 168 ]; }
    return
  fi
  # IPv6 unique-local (fc00::/7) or loopback (::1)
  case "$h" in ::1|0:0:0:0:0:0:0:1) return 0 ;; esac
  [[ $h =~ ^f[cd][0-9a-f]{2}: ]]
}

# Stable secret-free identifier of the effective Redis endpoint for atomic
# cutover detection in DATA_DIR/.eigenmatrix-topology.
redis_endpoint_hash() {
  case "$EFF_REDIS_MODE" in
    disabled) echo "none" ;;
    managed)  echo "managed:valkey:6379" ;;
    external)
      printf 'external|%s|%s|%s|%s|%s\n' \
        "$EFF_REDIS_HOST" "$EFF_REDIS_PORT" "$REDIS_DB" "$EFF_REDIS_TLS" "$REDIS_NETWORK" \
        | sha256sum | cut -c1-16 ;;
  esac
}

redis_tls_ca_staged() {
  redis_external && [ "$EFF_REDIS_TLS" = true ] && [ -n "$REDIS_TLS_CA" ]
}
redis_tls_client_cert_staged() {
  redis_external && [ "$EFF_REDIS_TLS" = true ] && [ -n "$REDIS_TLS_CLIENT_CERT" ]
}
redis_password_present() {
  local pf
  pf="$(plan_src "$(secret_file REDIS_PASSWORD)" 2>/dev/null || true)"
  [ -n "$pf" ] && [ -s "$pf" ]
}

# Validate a PEM certificate file (non-symlink regular readable file, safe
# permissions, no embedded private key). Mode 'ca' requires CA:TRUE on every
# certificate; mode 'cert' accepts any valid X.509 certificate(s).
redis_pem_file_check() { # <NAME> <ca|cert> <what>
  local name="$1" mode="$2" what="$3" f real
  [ -n "${!name}" ] || return 0
  f="${!name}"
  case "$f" in /*) ;; *) f="$SELF_DIR/${f#./}"; printf -v "$name" '%s' "$f" ;; esac
  case "$f" in *[:,]*) die "$name=$f holds ':' or ',', which Docker bind mounts cannot use; move the file to a path without them" ;; esac
  [ ! -L "$f" ] || die "$name=$f: symbolic links are not allowed"
  [ -e "$f" ] || die "$name=$f: there is no such file"
  [ -f "$f" ] && [ -r "$f" ] || die "$name=$f must be a readable regular file"
  real="$(readlink -f -- "$f")"
  if [ -n "$(find "$real" "$(dirname "$real")" -maxdepth 0 \( -perm -0002 -o \( -perm -0020 ! -group 0 \) \) 2>/dev/null)" ] \
     || { [ "$(id -u)" = 0 ] && [ -n "$(find "$real" "$(dirname "$real")" -maxdepth 0 ! -user 0 2>/dev/null)" ]; }; then
    die "$name=$f is used for $what, but another user can change it (or the folder it is in): the file and its folder must be root's, writable by no group but root's and by nobody else (chown root $real; chmod 644 $real)"
  fi
  if [ "$mode" = ca ]; then
    extra_ca_list "$f" >/dev/null || die "$name=$f $EXTRA_CA_WHY"
  else
    pem_cert_list "$f" >/dev/null || die "$name=$f $EXTRA_CA_WHY"
  fi
}

# Resolve effective Redis mode, TLS requirement, and endpoint constraints.
# Called after resolve_topology in load_config (and after deferred topology
# resolution in restore_run).
resolve_redis() {
  EFF_REDIS_REQUIRED_BY="$(redis_required_by | words)"
  EFF_REDIS_MODE="disabled"
  EFF_REDIS_TLS="false"
  EFF_REDIS_HOST=""
  EFF_REDIS_PORT=""
  EFF_VALKEY_MAXMEMORY="${VALKEY_MAXMEMORY,,}"

  case "$REDIS_MODE" in
    auto)
      if [ -n "$EFF_REDIS_REQUIRED_BY" ] || [ "$REDIS_EXPLICIT" = true ]; then
        EFF_REDIS_MODE="managed"
      else
        EFF_REDIS_MODE="disabled"
      fi ;;
    disabled)
      if [ -n "$EFF_REDIS_REQUIRED_BY" ]; then
        die "REDIS_MODE=disabled cannot be used while Redis is required by: $EFF_REDIS_REQUIRED_BY. Set REDIS_MODE=managed (or auto) to run bundled Valkey, or REDIS_MODE=external with REDIS_HOST to connect to an external Redis server"
      fi
      if [ "$REDIS_EXPLICIT" = true ]; then
        die "REDIS_MODE=disabled conflicts with REDIS_EXPLICIT=true: set REDIS_MODE=managed or REDIS_MODE=external, or set REDIS_EXPLICIT=false"
      fi
      EFF_REDIS_MODE="disabled" ;;
    managed)
      EFF_REDIS_MODE="managed" ;;
    external)
      EFF_REDIS_MODE="external" ;;
    *)
      die "unknown REDIS_MODE '$REDIS_MODE'" ;;
  esac

  case "$EFF_REDIS_MODE" in
    managed)
      EFF_REDIS_HOST="valkey"
      EFF_REDIS_PORT="6379"
      EFF_REDIS_TLS="false" ;;
    external)
      [ -n "$REDIS_HOST" ] || die "REDIS_MODE=external requires REDIS_HOST in $CONFIG_FILE"
      EFF_REDIS_HOST="$REDIS_HOST"
      EFF_REDIS_PORT="$REDIS_PORT"
      case "$REDIS_TLS" in
        auto)
          if redis_host_private "$REDIS_HOST"; then EFF_REDIS_TLS="false"; else EFF_REDIS_TLS="true"; fi ;;
        true)
          EFF_REDIS_TLS="true" ;;
        false)
          if ! redis_host_private "$REDIS_HOST"; then
            die "REDIS_TLS=false sends Redis credentials and replication traffic unencrypted, so it is only allowed on a private network: REDIS_HOST must be a private or loopback address (10.x, 172.16-31.x, 192.168.x, 127.x, fc00::/7, ::1) or a name without dots (a container or local network hostname); '$REDIS_HOST' is neither. Set REDIS_TLS=true (or auto)"
          fi
          EFF_REDIS_TLS="false" ;;
      esac
      if [ -n "$REDIS_NETWORK" ]; then
        case "$REDIS_NETWORK" in
          bridge|host|none)
            die "REDIS_NETWORK=$REDIS_NETWORK is one of Docker's built-in networks, where containers have no custom DNS names. Use a dedicated user-defined Docker network shared with your external Redis container" ;;
          "${COMPOSE_PROJECT}_default"|"${COMPOSE_PROJECT}_musicbot")
            die "REDIS_NETWORK=$REDIS_NETWORK is this stack's own network; name the external Redis network instead, or leave REDIS_NETWORK unset" ;;
        esac
        if [ -n "$PROXY_NETWORK" ] && [ "$REDIS_NETWORK" = "$PROXY_NETWORK" ]; then
          die "REDIS_NETWORK=$REDIS_NETWORK cannot be the same as PROXY_NETWORK: attaching Synapse and workers to PROXY_NETWORK would expose them past edge. Use a dedicated Docker network for external Redis"
        fi
      fi
      if [ -n "$REDIS_TLS_CA" ]; then
        [ "$EFF_REDIS_TLS" = true ] || die "REDIS_TLS_CA is set, but TLS is disabled for external Redis (REDIS_TLS=$REDIS_TLS resolved to false). Set REDIS_TLS=true, or remove REDIS_TLS_CA"
        redis_pem_file_check REDIS_TLS_CA ca "external Redis TLS verification"
      fi
      if [ -n "$REDIS_TLS_CLIENT_CERT" ]; then
        [ "$EFF_REDIS_TLS" = true ] || die "REDIS_TLS_CLIENT_CERT requires TLS (REDIS_TLS=true or a public REDIS_HOST)"
        redis_pem_file_check REDIS_TLS_CLIENT_CERT cert "external Redis mutual TLS"
      fi ;;
  esac
}

# Verify that REDIS_NETWORK (when set for external Redis) exists in Docker
# and uses a bridge or overlay driver (refusing macvlan/ipvlan, like PROXY_NETWORK).
check_redis_network() {
  redis_external && [ -n "$REDIS_NETWORK" ] || return 0
  local found driver
  found="$(docker network inspect -f '{{.Name}} {{.Driver}}' "$REDIS_NETWORK" 2>/dev/null || true)"
  if [ "${found%% *}" != "$REDIS_NETWORK" ]; then
    die "REDIS_NETWORK=$REDIS_NETWORK: Docker has no network of that name. Eigenmatrix joins an existing external Redis network and never creates or removes it; create it or fix REDIS_NETWORK in $CONFIG_FILE"
  fi
  driver="${found#* }"
  case "$driver" in
    bridge|overlay) ;;
    *) die "REDIS_NETWORK=$REDIS_NETWORK is a $driver network: attaching Synapse and workers to a $driver network would expose them directly on the LAN. Use a bridge or overlay Docker network for external Redis" ;;
  esac
}

# Verify required external Redis secrets exist in SECRETS_DIR.
redis_secret_check() {
  redis_external || return 0
  if [ -n "$REDIS_USERNAME" ] && ! redis_password_present; then
    die "REDIS_USERNAME=$REDIS_USERNAME is set, but REDIS_PASSWORD is not kept in the secrets folder: set it with
  eigenmatrix secrets set REDIS_PASSWORD
(it asks for it, or reads it from standard input; it is kept in the secrets folder, never in $CONFIG_FILE)"
  fi
  if [ -n "$REDIS_TLS_CLIENT_CERT" ]; then
    local kf
    kf="$(plan_src "$(secret_file REDIS_TLS_CLIENT_KEY)" 2>/dev/null || true)"
    if [ -z "$kf" ] || [ ! -s "$kf" ]; then
      die "REDIS_TLS_CLIENT_CERT is set, but REDIS_TLS_CLIENT_KEY is not kept in the secrets folder: set it with
  eigenmatrix secrets set REDIS_TLS_CLIENT_KEY < /path/to/client.key
(it is kept in the secrets folder, never in $CONFIG_FILE)"
    fi
  fi
}

is_synapse_worker_service() { # <service>
  case "$1" in
    synapse-worker-*|synapse-client-*|synapse-federation-reader-*|synapse-federation-sender|synapse-federation-sender-*|synapse-event-persister-*|synapse-media-worker|synapse-appservice-worker|synapse-background-worker)
      return 0 ;;
  esac
  return 1
}

synapse_workers_enabled() {
  [ "$EFF_GENERIC_WORKERS" -gt 0 ] \
    || [ "$EFF_CLIENT_WORKERS" -gt 0 ] \
    || [ "$EFF_FED_READERS" -gt 0 ] \
    || [ "$EFF_FED_SENDERS" -gt 0 ] \
    || [ "$EFF_EVENT_PERSISTERS" -gt 0 ] \
    || [ "$EFF_MEDIA_WORKER" = true ] \
    || [ "$EFF_APPSERVICE_WORKER" = true ] \
    || [ "$EFF_BACKGROUND_WORKER" = true ]
}
internal_hs_url() {
  if [ "$EFF_MEDIA_WORKER" = true ]; then echo "http://edge:18008"
  else echo "http://$(hs_service_name):8008"; fi
}
compose_hs_depends_on() { # [with_edge]
  local svc want_edge=0
  svc="$(hs_service_name)"
  [ "${1:-}" = with_edge ] && want_edge=1
  if [ "$HOMESERVER" = continuwuity ]; then
    # Continuwuity's distroless image has no shell or --health-check binary;
    # wait on edge (which probes continuwuity:8008/_matrix/client/versions).
    printf '      %s:\n        condition: service_started\n      edge:\n        condition: service_healthy' "$svc"
  else
    printf '      %s:\n        condition: service_healthy' "$svc"
    if [ "$want_edge" = 1 ] || [ "$EFF_MEDIA_WORKER" = true ]; then
      printf '\n      edge:\n        condition: service_healthy'
    fi
  fi
}
compose_internal_hs_deps() {
  [ "$EFF_MEDIA_WORKER" != true ] || printf '\n      edge:\n        condition: service_healthy'
}
# Live container IDs of this project that mount Synapse data or media
# (inspected from Docker, not config.env, so stale workers from an earlier
# configuration are still stopped before moving or unpacking media).
running_synapse_containers() {
  local cid svc
  while read -r cid svc; do
    [ -n "$cid" ] || continue
    if [ "$svc" = synapse ] || is_synapse_worker_service "$svc"; then
      echo "$cid"
    fi
  done < <(docker ps -a --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
    --filter status=running --filter status=restarting \
    --format '{{.ID}} {{.Label "com.docker.compose.service"}}' 2>/dev/null || true)
}
# Live compose service names of currently running/restarting Synapse worker
# containers in this project (sorted).
running_synapse_worker_services() {
  local svc
  while read -r svc; do
    [ -n "$svc" ] || continue
    ! is_synapse_worker_service "$svc" || echo "$svc"
  done < <(docker ps -a --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
    --filter status=running --filter status=restarting \
    --format '{{.Label "com.docker.compose.service"}}' 2>/dev/null || true) | LC_ALL=C sort -u
}
synapse_worker_count() {
  local n=$(( EFF_GENERIC_WORKERS + EFF_CLIENT_WORKERS + EFF_FED_READERS + EFF_FED_SENDERS + EFF_EVENT_PERSISTERS ))
  [ "$EFF_MEDIA_WORKER" != true ] || n=$((n + 1))
  [ "$EFF_APPSERVICE_WORKER" != true ] || n=$((n + 1))
  [ "$EFF_BACKGROUND_WORKER" != true ] || n=$((n + 1))
  echo "$n"
}
synapse_worker_services() {
  local i
  for ((i = 1; i <= EFF_GENERIC_WORKERS; i++)); do
    echo "synapse-worker-$i"
  done
  for ((i = 1; i <= EFF_CLIENT_WORKERS; i++)); do
    echo "synapse-client-$i"
  done
  for ((i = 1; i <= EFF_FED_READERS; i++)); do
    echo "synapse-federation-reader-$i"
  done
  if [ "$EFF_FED_SENDERS" -eq 1 ]; then
    echo "synapse-federation-sender"
  elif [ "$EFF_FED_SENDERS" -ge 2 ]; then
    for ((i = 1; i <= EFF_FED_SENDERS; i++)); do
      echo "synapse-federation-sender-$i"
    done
  fi
  for ((i = 1; i <= EFF_EVENT_PERSISTERS; i++)); do
    echo "synapse-event-persister-$i"
  done
  [ "$EFF_MEDIA_WORKER" != true ] || echo "synapse-media-worker"
  [ "$EFF_APPSERVICE_WORKER" != true ] || echo "synapse-appservice-worker"
  [ "$EFF_BACKGROUND_WORKER" != true ] || echo "synapse-background-worker"
}
synapse_worker_role() { # <compose service> -> role id in topologies.json
  case "$1" in
    synapse-worker-*) echo "generic" ;;
    synapse-client-*) echo "client" ;;
    synapse-federation-reader-*) echo "federation_reader" ;;
    synapse-federation-sender|synapse-federation-sender-*) echo "federation_sender" ;;
    synapse-event-persister-*) echo "event_persister" ;;
    synapse-media-worker) echo "media" ;;
    synapse-appservice-worker) echo "appservice" ;;
    synapse-background-worker) echo "background" ;;
    *) die "internal: unknown worker service '$1'" ;;
  esac
}
synapse_worker_name() { # <compose service> -> Synapse worker_name / instance_map key
  case "$1" in
    synapse-worker-*) echo "worker_${1#synapse-worker-}" ;;
    synapse-client-*) echo "client_${1#synapse-client-}" ;;
    synapse-federation-reader-*) echo "federation_reader_${1#synapse-federation-reader-}" ;;
    synapse-federation-sender) echo "federation_sender" ;;
    synapse-federation-sender-*) echo "federation_sender_${1#synapse-federation-sender-}" ;;
    synapse-event-persister-*) echo "event_persister_${1#synapse-event-persister-}" ;;
    synapse-media-worker) echo "media_repository" ;;
    synapse-appservice-worker) echo "appservice_worker" ;;
    synapse-background-worker) echo "background_worker" ;;
    *) die "internal: unknown worker service '$1'" ;;
  esac
}
synapse_worker_app() { # <compose service> -> Python module
  case "$1" in
    synapse-media-worker) echo "synapse.app.media_repository" ;;
    synapse-worker-*|synapse-client-*|synapse-federation-reader-*|synapse-federation-sender|synapse-federation-sender-*|synapse-event-persister-*|synapse-appservice-worker|synapse-background-worker)
      echo "synapse.app.generic_worker" ;;
    *) die "internal: unknown worker service '$1'" ;;
  esac
}
synapse_worker_health_port() { # <compose service>
  case "$1" in
    synapse-worker-*|synapse-client-*) echo 8083 ;;
    synapse-federation-reader-*) echo 8084 ;;
    synapse-media-worker) echo 8085 ;;
    synapse-event-persister-*) echo 8086 ;;
    synapse-federation-sender|synapse-federation-sender-*|synapse-appservice-worker|synapse-background-worker) echo 9093 ;;
    *) die "internal: unknown worker service '$1'" ;;
  esac
}

# Print derived stream_writers entries as "<stream> <worker_name> [<worker_name>...]" lines.
# Offloads only streams whose client HTTP write endpoints are either routed to
# the writer by edge.conf (events, receipts, device_lists, thread_subscriptions
# on event_persister) or forwarded natively by Synapse over HTTP replication
# (account_data, presence on background_worker). Streams that require direct
# client/admin HTTP handling on the writer (to_device, typing, push_rules,
# quarantined_media_changes, and receipts without event_persisters) stay on main.
synapse_stream_writers() {
  synapse_workers_enabled || return 0
  local i ep_list="" offload_single=0
  if [ "$EFF_STREAM_WRITERS_MODE" != main ]; then
    if [ "$EFF_EVENT_PERSISTERS" -gt 0 ]; then
      for ((i = 1; i <= EFF_EVENT_PERSISTERS; i++)); do
        ep_list="${ep_list:+$ep_list }event_persister_$i"
      done
      echo "events $ep_list"
      echo "receipts $ep_list"
      echo "device_lists $ep_list"
      echo "thread_subscriptions $ep_list"
    fi
    if [ "$EFF_BACKGROUND_WORKER" = true ]; then
      if [ "$EFF_STREAM_WRITERS_MODE" = offload ]; then
        offload_single=1
      else
        case "$EFF_TOPOLOGY_ID" in
          client|balanced|high-throughput) offload_single=1 ;;
        esac
      fi
      if [ "$offload_single" = 1 ]; then
        echo "account_data background_worker"
        echo "presence background_worker"
      fi
    fi
  fi
}

# Print federation sender worker names (one per line).
synapse_federation_sender_names() {
  local i
  if [ "$EFF_FED_SENDERS" -eq 1 ]; then
    echo "federation_sender"
  elif [ "$EFF_FED_SENDERS" -ge 2 ]; then
    for ((i = 1; i <= EFF_FED_SENDERS; i++)); do
      echo "federation_sender_$i"
    done
  fi
}

# Print single-instance worker duty assignments as "<key> <worker_name>" lines.
synapse_worker_duties() {
  synapse_workers_enabled || return 0
  if [ "$EFF_BACKGROUND_WORKER" = true ]; then
    echo "run_background_tasks_on background_worker"
    echo "update_user_directory_from_worker background_worker"
    echo "pusher_instances background_worker"
  elif { [ "$EFF_TOPOLOGY_ID" = lightweight ] || [ "$EFF_PRESET_ORIGIN" = lightweight ]; } && [ "$EFF_GENERIC_WORKERS" -ge 1 ]; then
    echo "run_background_tasks_on worker_1"
    echo "update_user_directory_from_worker worker_1"
    echo "pusher_instances worker_1"
  elif [ "$EFF_APPSERVICE_WORKER" = true ]; then
    echo "run_background_tasks_on appservice_worker"
  fi
  if [ "$EFF_APPSERVICE_WORKER" = true ]; then
    echo "notify_appservices_from_worker appservice_worker"
  elif [ "$EFF_BACKGROUND_WORKER" = true ]; then
    echo "notify_appservices_from_worker background_worker"
  elif { [ "$EFF_TOPOLOGY_ID" = lightweight ] || [ "$EFF_PRESET_ORIGIN" = lightweight ]; } && [ "$EFF_GENERIC_WORKERS" -ge 1 ]; then
    echo "notify_appservices_from_worker worker_1"
  fi
}

# Aggregate PostgreSQL connection budget across Synapse main, workers, MAS,
# Maubot, SQL-backed bridges, and administrative reserve.
PG_BUDGET_SYNAPSE_MAIN=0
PG_BUDGET_WORKERS=0
PG_BUDGET_MAS=0
PG_BUDGET_MAUBOT=0
PG_BUDGET_BRIDGES=0
PG_BUDGET_BRIDGES_COUNT=0
PG_BUDGET_RESERVE=25
PG_BUDGET_TOTAL=0

pg_connection_budget() { # [cp_max] [worker_count]
  local cp_max="${1:-$EFF_DB_CP_MAX}"
  local wcount="${2:-$(synapse_worker_count)}"
  local b db_bridges=0
  if hs_is_synapse; then
    PG_BUDGET_SYNAPSE_MAIN=$(( 10#$cp_max ))
    PG_BUDGET_WORKERS=$(( 10#$cp_max * 10#$wcount ))
  else
    PG_BUDGET_SYNAPSE_MAIN=0
    PG_BUDGET_WORKERS=0
  fi
  PG_BUDGET_MAS=0
  PG_BUDGET_MAUBOT=0
  if [ "$CONFIG_LOADED" = 1 ]; then
    [ "$AUTH" != mas ] || PG_BUDGET_MAS=10
    [ "$ENABLE_MAUBOT" != true ] || PG_BUDGET_MAUBOT=10
    for b in $BRIDGES; do
      ! bridge_uses_db "$b" || db_bridges=$(( db_bridges + 1 ))
    done
  fi
  PG_BUDGET_BRIDGES_COUNT="$db_bridges"
  PG_BUDGET_BRIDGES=$(( db_bridges * 5 ))
  PG_BUDGET_RESERVE=25
  PG_BUDGET_TOTAL=$(( PG_BUDGET_SYNAPSE_MAIN + PG_BUDGET_WORKERS + PG_BUDGET_MAS + PG_BUDGET_MAUBOT + PG_BUDGET_BRIDGES + PG_BUDGET_RESERVE ))
}

# Deterministic max_connections for bundled PostgreSQL. Prints empty string
# when standard default (100) is sufficient for a monolith without heavy extras.
pg_bundled_max_connections() {
  pg_connection_budget
  local w_mc=0 b_mc=0 mc=""
  if synapse_workers_enabled; then
    w_mc=$(( 200 + 30 * $(synapse_worker_count) ))
    b_mc=$(( PG_BUDGET_TOTAL + 40 ))
    mc=$(( w_mc > b_mc ? w_mc : b_mc ))
    [ "$mc" -ge 200 ] || mc=200
  elif [ "$PG_BUDGET_TOTAL" -gt 100 ]; then
    mc=$(( PG_BUDGET_TOTAL + 40 ))
    [ "$mc" -ge 200 ] || mc=200
  fi
  printf '%s' "$mc"
}

# Lock keys of the components that are switched on.
enabled_keys() {
  local name c
  case "$HOMESERVER" in
    synapse) echo synapse ;;
    tuwunel) echo tuwunel ;;
    continuwuity) echo continuwuity ;;
  esac
  [ "$ENABLE_ELEMENT" != true ] || echo element
  for c in $EXTRA_CLIENTS; do
    [ "$c" != commet ] || continue
    ! client_enabled "$c" || echo "client-$c"
  done
  ! postgres_needed || echo postgres
  echo nginx
  [ "$ENABLE_COTURN" != true ] || echo coturn
  [ "$ENABLE_CALLS" != true ] || printf '%s\n' livekit lk-jwt
  [ "$ENABLE_WEBHOOKS" != true ] || echo hookshot
  [ "$AUTH" != mas ] || echo mas
  [ "$ENABLE_DRAUPNIR" != true ] || echo draupnir
  [ "$ENABLE_SYGNAL" != true ] || echo sygnal
  [ "$ENABLE_NTFY" != true ] || echo ntfy
  [ "$ENABLE_MAUBOT" != true ] || echo maubot
  [ "$ENABLE_AI_BOT" != true ] || echo baibot
  [ "$ENABLE_FETCHERY_BOT" != true ] || echo fetchery-bot
  [ "$ENABLE_MUSIC_BOT" != true ] || echo music-bot
  ! redis_managed || echo valkey
  [ "$PROXY_MODE" != bundled ] || echo traefik
  for name in $BRIDGES; do echo "bridge-$name"; done
}

# Is the component with this lock key pinned (an image or a version set in
# config.env or integrations.env)?
key_pinned() { # <lock key>
  local iv vv c
  case "$1" in
    synapse)  [ -n "$SET_SYNAPSE_IMAGE$SET_SYNAPSE_VERSION" ] ;;
    tuwunel)  [ -n "$SET_TUWUNEL_IMAGE" ] ;;
    continuwuity) [ -n "$SET_CONTINUWUITY_IMAGE" ] ;;
    element)  [ -n "$SET_ELEMENT_IMAGE$SET_ELEMENT_VERSION" ] ;;
    client-*) c="${1#client-}"
              [ -n "$(client_set_image "$c")$(client_set_version "$c")" ] ;;
    postgres) [ -n "$SET_POSTGRES_IMAGE" ] ;;
    nginx)    [ -n "$SET_NGINX_IMAGE" ] ;;
    coturn)   [ -n "$SET_COTURN_IMAGE$SET_COTURN_VERSION" ] ;;
    livekit)  [ -n "$SET_LIVEKIT_IMAGE$SET_LIVEKIT_VERSION" ] ;;
    lk-jwt)   [ -n "$SET_LK_JWT_IMAGE$SET_LK_JWT_VERSION" ] ;;
    hookshot) [ -n "$SET_WEBHOOKS_IMAGE$SET_WEBHOOKS_VERSION" ] ;;
    mas)      [ -n "$SET_MAS_IMAGE$SET_MAS_VERSION" ] ;;
    draupnir) [ -n "$SET_DRAUPNIR_IMAGE" ] ;;
    sygnal)   [ -n "$SET_SYGNAL_IMAGE" ] ;;
    ntfy)     [ -n "$SET_NTFY_IMAGE" ] ;;
    maubot)   [ -n "$SET_MAUBOT_IMAGE" ] ;;
    baibot)   [ -n "$SET_AI_BOT_IMAGE" ] ;;
    fetchery-bot) [ -n "$SET_FETCHERY_BOT_IMAGE$SET_FETCHERY_BOT_VERSION" ] ;;
    music-bot)    [ -n "$SET_MUSIC_BOT_IMAGE$SET_MUSIC_BOT_VERSION" ] ;;
    valkey)   [ -n "$SET_VALKEY_IMAGE" ] ;;
    traefik)  [ -n "$SET_TRAEFIK_IMAGE" ] ;;
    bridge-*) iv="$(bridge_var "${1#bridge-}" IMAGE)"; vv="$(bridge_var "${1#bridge-}" VERSION)"
              [ -n "${!iv:-}${!vv:-}" ] ;;
    *) return 1 ;;
  esac
}

# Lock keys that 'update' looks up again: enabled and not pinned.
unpinned_keys() {
  local key
  for key in $(enabled_keys); do key_pinned "$key" || echo "$key"; done
  return 0
}

# Lock keys of enabled components that are pinned.
pinned_keys() {
  local key
  for key in $(enabled_keys); do ! key_pinned "$key" || echo "$key"; done
  return 0
}

# Print what differs between two lock files, as "key: old -> new"; only for
# the given keys, if any are given.
print_lock_changes() { # <from file> <to file> [<key>...]
  local key a b any=0 keys
  if [ $# -gt 2 ]; then keys="${*:3}"
  else keys="$({ cut -d= -f1 "$1" 2>/dev/null; cut -d= -f1 "$2" 2>/dev/null; } | sort -u)"; fi
  for key in $keys; do
    a="$(lock_get_in "$1" "$key")"; b="$(lock_get_in "$2" "$key")"
    [ "$a" != "$b" ] || continue
    printf "    %-17s %s -> %s\n" "$key" "${a:+$(show_version "$a")}" "${b:+$(show_version "$b")}"
    [ -n "$a" ] || printf "    %-17s (not recorded before)\n" ""
    any=1
  done
  [ "$any" = 1 ] || echo "    (no differences)"
}

same_lock() { [ "$(sort "$1" 2>/dev/null)" = "$(sort "$2" 2>/dev/null)" ]; }

# ------------------------------------------------------ checking for news ----
#
# 'update --check' asks the registry which digest a floating tag points at now
# and compares it with the digest in versions.lock, in this order:
#   1. a plain HEAD request for the manifest (curl, anonymous token): reads
#      only the digest, downloads nothing, and Docker Hub does not count it
#      against its pull limit;
#   2. 'docker buildx imagetools inspect', which uses docker's own registry
#      logins and reads the manifest only;
#   3. 'docker pull' of the tag, which downloads the image but still changes
#      neither versions.lock nor the stack.

have_imagetools() { docker buildx imagetools inspect --help >/dev/null 2>&1; }

# The digest a tag points at, from a HEAD request. Prints sha256:...
# Returns 2 when the registry refuses because of its rate limit.
registry_digest() { # <repository:tag>
  local ref="$1" repo tag reg path url hdrs auth realm service scope token
  repo="${ref%:*}"; tag="${ref##*:}"
  case "${repo%%/*}" in
    *.*|*:*|localhost) reg="${repo%%/*}"; path="${repo#*/}" ;;
    *) reg=registry-1.docker.io; path="$repo"; case "$path" in */*) ;; *) path="library/$path" ;; esac ;;
  esac
  url="https://$reg/v2/$path/manifests/$tag"
  local accept=(-H "Accept: application/vnd.oci.image.index.v1+json"
                -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json"
                -H "Accept: application/vnd.oci.image.manifest.v1+json"
                -H "Accept: application/vnd.docker.distribution.manifest.v2+json")
  # Through an HTTPS proxy, curl would also print the proxy's own response
  # first ("200 Connection established"); only the registry's counts.
  hdrs="$(curl -sI --suppress-connect-headers -m 15 "${accept[@]}" "$url" 2>/dev/null | tr -d '\r')" || return 1
  if echo "$hdrs" | head -1 | grep -q ' 401'; then
    auth="$(echo "$hdrs" | sed -n 's/^[Ww][Ww][Ww]-[Aa]uthenticate: *[Bb]earer *//p' | head -1)"
    realm="$(echo "$auth" | sed -n 's/.*realm="\([^"]*\)".*/\1/p')"
    service="$(echo "$auth" | sed -n 's/.*service="\([^"]*\)".*/\1/p')"
    scope="$(echo "$auth" | sed -n 's/.*scope="\([^"]*\)".*/\1/p')"
    [ -n "$realm" ] || return 1
    [ -n "$scope" ] || scope="repository:$path:pull"
    token="$(curl -s -m 15 -G "$realm" --data-urlencode "service=$service" --data-urlencode "scope=$scope" 2>/dev/null)" || return 1
    token="$(echo "$token" | sed -n 's/.*"token" *: *"\([^"]*\)".*/\1/p')"
    [ -n "$token" ] || return 1
    hdrs="$(curl -sI --suppress-connect-headers -m 15 "${accept[@]}" -H "Authorization: Bearer $token" "$url" 2>/dev/null | tr -d '\r')" || return 1
  fi
  if echo "$hdrs" | head -1 | grep -q ' 429'; then
    echo "note: $reg refused to answer for $ref: too many requests from this address (registry rate limit); try again later" >&2
    return 2
  fi
  echo "$hdrs" | head -1 | grep -q ' 200' || return 1
  echo "$hdrs" | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest: *\(sha256:[0-9a-f]\{64\}\).*/\1/p' | head -1 | grep .
}

# The digests a tag points at now: the index first, then (if known) each
# platform's. When UPDATE_NO_PULL=1 (update --plan), never pulls an image.
UPDATE_NO_PULL=0
remote_digests() { # <repository:tag>
  local rc=0
  registry_digest "$1" || rc=$?
  [ "$rc" != 0 ] || return 0
  # buildx uses docker's own registry login, so it may work where the
  # anonymous request was refused.
  if have_imagetools; then
    docker buildx imagetools inspect --format '{{.Manifest.Digest}}{{range .Manifest.Manifests}} {{.Digest}}{{end}}' "$1" 2>/dev/null && return 0
  fi
  # Rate limited: pulling would fail too, and only adds to the count.
  [ "$rc" != 2 ] || return 2
  [ "$UPDATE_NO_PULL" = 0 ] || return 1
  echo "note: pulling $1 to read its digest (versions.lock and the stack stay as they are)" >&2
  docker pull -q "$1" >/dev/null 2>&1 || return 1
  docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$1" | grep -F "${1%:*}@" | head -1 | sed 's|.*@||'
}

# Readable version of an image in the registry (empty if none). Reads the
# image config, which counts as a pull on Docker Hub, so it is only used for
# images that are not here already.
remote_version() { # <image reference>
  local v; v="$(local_version "$1")"; if [ -n "$v" ]; then echo "$v"; return 0; fi
  have_imagetools || return 0
  local p k keys out=""; p="$(docker version --format '{{.Server.Os}}/{{.Server.Arch}}' 2>/dev/null || echo linux/amd64)"
  # (This platform's key in an image index is os/arch, and the variant where
  # the image names one: Docker says arm64 where most images publish
  # linux/arm64/v8, arm where they publish arm/v7 or arm/v6.)
  keys=("$p"); case "$p" in */arm64) keys+=("$p/v8") ;; */arm) keys+=("$p/v7" "$p/v6") ;; esac
  for k in "${keys[@]}"; do
    # (Not an index, but one image: index fails, and the image is read below.)
    out="$(docker buildx imagetools inspect --format "{{with index .Image \"$k\"}}$VERSION_FMT{{end}}" "$1" 2>/dev/null)" || { out=""; break; }
    [ -z "$out" ] || break
  done
  [ -n "$out" ] || out="$(docker buildx imagetools inspect --format "{{with .Image}}$VERSION_FMT{{end}}" "$1" 2>/dev/null)" || out=""
  pick_version <<<"$out" || true
}

CHECK_UPDATES=0; CHECK_FAILED=0
# update --check --exit-code: exits EXIT_UPDATES when an update is waiting,
# 1 when a component could not be looked up (and none is waiting), 0 when
# everything is on the newest release.
CHECK_EXIT_CODE=0; EXIT_UPDATES=10

check_row() { printf "%-17s %-16s %-16s %s\n" "$@"; }

# One component's line of 'update --check', recorded for --json
# (update_check_json) and 'update --plan': <name> <recorded> <newest>
# <what it means> <1: update applies it, 0: not>. "?" is a version that could
# not be looked up.
CHECK_ROWS=()
CHECK_QUIET=0
check_result() {
  [ "$CHECK_QUIET" = 1 ] || check_row "$1" "$2" "$3" "$4"
  CHECK_ROWS+=("$1"$'\t'"$2"$'\t'"$3"$'\t'"$4"$'\t'"$5")
}

# check_component <name> <lock key> <repository> <floating tag> <image from config> <version from config> [<settings file>]
check_component() {
  local name="$1" key="$2" repo="$3" tag="$4" image="$5" version="$6" where="${7:-config.env}"
  local digests newest newest_v recorded rec_d rec_v pin_d man man_v cmp_rc
  if [ -n "$image" ]; then check_result "$name" "(image)" "-" "pinned in $where as $image; not checked" 0; return 0; fi
  if [ "$UPDATE_CHANNEL" = release ]; then
    if [ ! -f "$MANIFEST_FILE" ]; then
      check_result "$name" "?" "?" "manifest $MANIFEST_FILE not found" 0; CHECK_FAILED=1; return 0
    fi
    man="$(manifest_get "$key")"
    if [ -n "$man" ]; then
      man_v="$(show_version "$man")"
      if [ -n "$version" ]; then
        cmp_rc=0; version_cmp "$version" "$man_v" || cmp_rc=$?
        if [ "$cmp_rc" = 0 ] || [ "$version" = "$(ref_tag "$man")" ]; then
          check_result "$name" "$version" "$man_v" "pinned in $where; matches release $(manifest_release)" 0
        else
          check_result "$name" "$version" "$man_v" "pinned in $where; update leaves it alone" 0
        fi
        return 0
      fi
      recorded="$(lock_get "$key")"
      if [ -z "$recorded" ]; then
        check_result "$name" "-" "$man_v" "not recorded yet; the next 'up' records release $(manifest_release)" 0; return 0
      fi
      rec_v="$(show_version "$recorded")"
      cmp_rc=0; ref_compare "$recorded" "$man" || cmp_rc=$?
      case "$cmp_rc" in
        0) check_result "$name" "$rec_v" "$rec_v" "up to date" 0 ;;
        1) check_result "$name" "$rec_v" "$man_v" "update available" 1; CHECK_UPDATES=$((CHECK_UPDATES + 1)) ;;
        2) check_result "$name" "$rec_v" "$man_v" "ahead of this release; kept until a release catches up" 0 ;;
        *)
          # Offline with a floating release-line tag (e.g. 17-alpine, 1-alpine,
          # latest) or a tagless recorded entry whose manifest image is not
          # pulled yet: report update available; 'update' pulls and applies
          # the no-downgrade guard before changing it.
          local cur_v=""
          cur_v="$(local_version "$recorded")"; [ -n "$cur_v" ] || cur_v="$(ref_tag "$recorded")"
          if { ref_floating_tag "$man" || [ -z "$cur_v" ]; } && ! docker image inspect "$man" >/dev/null 2>&1; then
            check_result "$name" "$rec_v" "$man_v" "update available" 1; CHECK_UPDATES=$((CHECK_UPDATES + 1))
          else
            check_result "$name" "$rec_v" "$man_v" "ahead of this release; kept until a release catches up" 0
          fi ;;
      esac
      return 0
    fi
    warn "$key ($(manifest_key "$key")) is not in $(basename "$MANIFEST_FILE"); falling back to looking up $repo:$tag"
  fi
  local rc=0
  digests="$(remote_digests "$repo:$tag")" || rc=$?
  if [ "$rc" = 2 ]; then
    if [ -n "$version" ]; then
      check_result "$name" "$version" "?" "pinned in $where; newest not checked (registry rate limit)" 0
    else
      check_result "$name" "$(show_version "$(lock_get "$key")")" "?" "not checked: registry rate limit, try later" 0
    fi
    CHECK_FAILED=1; return 0
  fi
  if [ "$rc" != 0 ] || [ -z "$digests" ]; then
    check_result "$name" "?" "?" "could not look up $repo:$tag" 0; CHECK_FAILED=1; return 0
  fi
  newest="${digests%% *}"
  if [ -n "$version" ]; then
    pin_d="$(registry_digest "$repo:$version" || true)"
    if [ -n "$pin_d" ] && [ "$pin_d" = "$newest" ]; then
      check_result "$name" "$version" "$version" "pinned in $where; it is the newest" 0
    else
      newest_v="$(show_version "$repo@$newest" "$(remote_version "$repo@$newest")")"
      check_result "$name" "$version" "$newest_v" "pinned in $where; update leaves it alone" 0
    fi
    return 0
  fi
  recorded="$(lock_get "$key")"
  if [ -z "$recorded" ]; then
    newest_v="$(show_version "$repo@$newest" "$(remote_version "$repo@$newest")")"
    check_result "$name" "-" "$newest_v" "not recorded yet; the next 'up' records the newest" 0; return 0
  fi
  rec_d="${recorded##*@}"
  rec_v="$(show_version "$recorded" "$(remote_version "$recorded")")"
  case " $digests " in
    *" $rec_d "*) check_result "$name" "$rec_v" "$rec_v" "up to date" 0 ;;
    *) newest_v="$(show_version "$repo@$newest" "$(remote_version "$repo@$newest")")"
       check_result "$name" "$rec_v" "$newest_v" "update available" 1; CHECK_UPDATES=$((CHECK_UPDATES + 1)) ;;
  esac
}

check_all_components() {
  local name iv vv c u ci cv
  check_component synapse synapse matrixdotorg/synapse latest "$SET_SYNAPSE_IMAGE" "$SET_SYNAPSE_VERSION" "$(pin_file SYNAPSE_IMAGE SYNAPSE_VERSION "$SET_SYNAPSE_IMAGE")"
  [ "$ENABLE_ELEMENT" != true ] || check_component element element vectorim/element-web latest "$SET_ELEMENT_IMAGE" "$SET_ELEMENT_VERSION" "$(pin_file ELEMENT_IMAGE ELEMENT_VERSION "$SET_ELEMENT_IMAGE")"
  for c in $EXTRA_CLIENTS; do
    client_enabled "$c" || continue
    u="${c^^}"
    if [ "$c" = commet ]; then
      release_meta_load
      local cur_v=""
      cur_v="$(commet_current_version 2>/dev/null || true)"
      if [ -n "$SET_COMMET_VERSION" ]; then
        if [ "$SET_COMMET_VERSION" = "$RELEASE_COMMET_VERSION" ]; then
          check_result "client-commet" "$SET_COMMET_VERSION" "$RELEASE_COMMET_VERSION" "pinned in $(setting_file COMMET_VERSION); matches release $RELEASE_VERSION" 0
        else
          check_result "client-commet" "$SET_COMMET_VERSION" "$RELEASE_COMMET_VERSION" "pinned in $(setting_file COMMET_VERSION); update leaves it alone" 0
        fi
      elif [ -z "$cur_v" ]; then
        check_result "client-commet" "-" "$RELEASE_COMMET_VERSION" "not installed yet; the next 'up' installs bundle $RELEASE_COMMET_VERSION" 0
      elif [ "$cur_v" = "$RELEASE_COMMET_VERSION" ]; then
        check_result "client-commet" "$cur_v" "$cur_v" "up to date" 0
      else
        check_result "client-commet" "$cur_v" "$RELEASE_COMMET_VERSION" "update available" 1
        CHECK_UPDATES=$((CHECK_UPDATES + 1))
      fi
    else
      ci="$(client_set_image "$c")"; cv="$(client_set_version "$c")"
      check_component "client-$c" "client-$c" "$(client_repo "$c")" latest "$ci" "$cv" "$(pin_file "${u}_IMAGE" "${u}_VERSION" "$ci")"
    fi
  done
  [ "$DATABASE" != bundled ] || check_component postgres postgres postgres "$POSTGRES_MAJOR-alpine" "$SET_POSTGRES_IMAGE" "" "$(setting_file POSTGRES_IMAGE)"
  check_component nginx nginx nginx 1-alpine "$SET_NGINX_IMAGE" "" "$(setting_file NGINX_IMAGE)"
  [ "$ENABLE_COTURN" != true ] || check_component coturn coturn ghcr.io/coturn/coturn latest "$SET_COTURN_IMAGE" "$SET_COTURN_VERSION" "$(pin_file COTURN_IMAGE COTURN_VERSION "$SET_COTURN_IMAGE")"
  if [ "$ENABLE_CALLS" = true ]; then
    check_component livekit livekit livekit/livekit-server latest "$SET_LIVEKIT_IMAGE" "$SET_LIVEKIT_VERSION" "$(pin_file LIVEKIT_IMAGE LIVEKIT_VERSION "$SET_LIVEKIT_IMAGE")"
    check_component lk-jwt lk-jwt ghcr.io/element-hq/lk-jwt-service latest "$SET_LK_JWT_IMAGE" "$SET_LK_JWT_VERSION" "$(pin_file LK_JWT_IMAGE LK_JWT_VERSION "$SET_LK_JWT_IMAGE")"
  fi
  if [ "$ENABLE_WEBHOOKS" = true ]; then
    check_component hookshot hookshot "$HOOKSHOT_REPO" latest "$SET_WEBHOOKS_IMAGE" "$SET_WEBHOOKS_VERSION" \
      "$(pin_file WEBHOOKS_IMAGE WEBHOOKS_VERSION "$SET_WEBHOOKS_IMAGE")"
  fi
  [ "$AUTH" != mas ] || check_component mas mas "$MAS_REPO" latest "$SET_MAS_IMAGE" "$SET_MAS_VERSION" \
    "$(pin_file MAS_IMAGE MAS_VERSION "$SET_MAS_IMAGE")"
  [ "$ENABLE_DRAUPNIR" != true ] || check_component draupnir draupnir "$DRAUPNIR_REPO" latest "$SET_DRAUPNIR_IMAGE" "" "$(setting_file DRAUPNIR_IMAGE)"
  [ "$ENABLE_SYGNAL" != true ] || check_component sygnal sygnal "$SYGNAL_REPO" latest "$SET_SYGNAL_IMAGE" "" "$(setting_file SYGNAL_IMAGE)"
  [ "$ENABLE_NTFY" != true ] || check_component ntfy ntfy "$NTFY_REPO" latest "$SET_NTFY_IMAGE" "" "$(setting_file NTFY_IMAGE)"
  [ "$ENABLE_MAUBOT" != true ] || check_component maubot maubot "$MAUBOT_REPO" latest "$SET_MAUBOT_IMAGE" "" "$(setting_file MAUBOT_IMAGE)"
  [ "$ENABLE_AI_BOT" != true ] || check_component baibot baibot "$BAIBOT_REPO" latest "$SET_AI_BOT_IMAGE" "" "$(setting_file AI_BOT_IMAGE)"
  [ "$ENABLE_FETCHERY_BOT" != true ] || check_component fetchery-bot fetchery-bot "$FETCHERY_BOT_REPO" main "$SET_FETCHERY_BOT_IMAGE" "$SET_FETCHERY_BOT_VERSION" "$(pin_file FETCHERY_BOT_IMAGE FETCHERY_BOT_VERSION "$SET_FETCHERY_BOT_IMAGE")"
  [ "$ENABLE_MUSIC_BOT" != true ] || check_component music-bot music-bot "$MUSIC_BOT_REPO" main "$SET_MUSIC_BOT_IMAGE" "$SET_MUSIC_BOT_VERSION" "$(pin_file MUSIC_BOT_IMAGE MUSIC_BOT_VERSION "$SET_MUSIC_BOT_IMAGE")"
  ! redis_managed || check_component valkey valkey "$VALKEY_REPO" 8-alpine "$SET_VALKEY_IMAGE" "" "$(setting_file VALKEY_IMAGE)"
  [ "$PROXY_MODE" != bundled ] || check_component traefik traefik "$TRAEFIK_REPO" v3 "$SET_TRAEFIK_IMAGE" "" "$(setting_file TRAEFIK_IMAGE)"
  [ "$HOMESERVER" != tuwunel ] || check_component tuwunel tuwunel "$TUWUNEL_REPO" latest "$SET_TUWUNEL_IMAGE" "" "$(setting_file TUWUNEL_IMAGE)"
  [ "$HOMESERVER" != continuwuity ] || check_component continuwuity continuwuity "$CONTINUWUITY_REPO" latest "$SET_CONTINUWUITY_IMAGE" "" "$(setting_file CONTINUWUITY_IMAGE)"
  for name in $BRIDGES; do
    iv="$(bridge_var "$name" IMAGE)"; vv="$(bridge_var "$name" VERSION)"
    check_component "bridge-$name" "bridge-$name" "$(bridge_repo "$name")" latest "${!iv:-}" "${!vv:-}" \
      "$(pin_file "$iv" "$vv" "${!iv}")"
  done
}

update_check() {
  local col="NEWEST"
  [ "$UPDATE_CHANNEL" != release ] || col="RELEASE $(manifest_release)"
  check_row COMPONENT RECORDED "$col" STATUS
  check_all_components
  echo
  if [ "$CHECK_UPDATES" -gt 0 ]; then
    echo "$CHECK_UPDATES update(s) available. Nothing was changed; run 'eigenmatrix update' to apply."
  elif [ "$CHECK_FAILED" = 1 ]; then
    echo "No update found among the components that could be checked. Nothing was changed."
  elif [ "$UPDATE_CHANNEL" = release ]; then
    echo "Everything recorded is up to date with release $(manifest_release). Nothing was changed."
  else
    echo "Everything recorded is on the newest release. Nothing was changed."
  fi
  # Not being able to ask is not an error of this server: report it, exit 0.
  [ "$CHECK_FAILED" = 0 ] || warn "some components could not be checked (see above); run 'eigenmatrix update --check' again later"
  local rc=0
  if [ "$CHECK_EXIT_CODE" = 1 ]; then
    if [ "$CHECK_UPDATES" -gt 0 ]; then rc=$EXIT_UPDATES; elif [ "$CHECK_FAILED" = 1 ]; then rc=1; fi
  fi
  [ "$JSON_OUT" = 0 ] || update_check_json "$rc"
  return "$rc"
}

# The document of 'update --check --json' (docs/monitoring.md), from the
# lines update_check said (CHECK_ROWS).
update_check_json() { # <exit code>
  local r name cur new what upd items=""
  mask_load
  for r in ${CHECK_ROWS[@]+"${CHECK_ROWS[@]}"}; do
    IFS=$'\t' read -r name cur new what upd <<<"$r"
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$name"), \"current\": $(update_check_version "$cur"), \"available\": $(update_check_version "$new"), \"update\": $(json_bool "$upd"), \"checked\": $(json_bool "$([ "$new" != "?" ] && [ "$cur" != "(image)" ] && echo 1)"), \"status\": $(json_mstr "$what")}"
  done
  json_write "{
  \"schema\": $JSON_SCHEMA,
  $(json_tool),
  \"updates\": $CHECK_UPDATES,
  \"complete\": $(json_bool "$([ "$CHECK_FAILED" = 0 ] && echo 1)"),
  \"exit_code\": $1,
  \"components\": [$items
  ],
  \"tool\": {\"version\": $(json_str "$EIGENMATRIX_VERSION"), \"update\": null}
}"
}
# A version as update --check shows it: "?" (not known) and "-" (none) as null.
update_check_version() { case "$1" in "?"|-|""|"(image)") echo null ;; *) json_mstr "$1" ;; esac; }

# --------------------------------------------- release metadata & compat ----

# Strict SemVer 2.0.0 validation (X.Y.Z with optional -prerelease and +build;
# rejects leading zeros in numeric parts, missing patch, leading 'v', etc.).
semver_valid() { # <version>
  local v="${1:-}" pre="" part
  [[ $v =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-([0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*))?(\+([0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*))?$ ]] || return 1
  pre="${BASH_REMATCH[5]}"
  if [ -n "$pre" ]; then
    local IFS=.
    for part in $pre; do
      [ -n "$part" ] || return 1
      if [[ $part =~ ^0[0-9]+$ ]]; then return 1; fi
    done
  fi
  return 0
}

# Arbitrary-precision comparison of canonical non-negative decimal integers
# (0 or [1-9][0-9]*): prints -1, 0, or 1. Eliminates 64-bit signed overflow
# and octal parsing traps.
uint_cmp() { # <a> <b>
  local a="$1" b="$2" LC_ALL=C
  if [ "${#a}" -lt "${#b}" ]; then echo -1
  elif [ "${#a}" -gt "${#b}" ]; then echo 1
  elif [ "$a" = "$b" ]; then echo 0
  elif [[ "$a" < "$b" ]]; then echo -1
  else echo 1; fi
}

# Strict SemVer 2.0.0 comparator: prints -1, 0, or 1 and returns 0.
# Refuses malformed versions fail-closed (prints nothing, returns 2).
semver_cmp() { # <a> <b>
  local a="${1:-}" b="${2:-}" LC_ALL=C c
  semver_valid "$a" && semver_valid "$b" || return 2
  # Strip +build metadata (ignored for precedence).
  a="${a%%+*}"; b="${b%%+*}"
  local a_core="${a%%-*}" b_core="${b%%-*}" a_pre="" b_pre=""
  [ "$a_core" = "$a" ] || a_pre="${a#*-}"
  [ "$b_core" = "$b" ] || b_pre="${b#*-}"
  local a1 a2 a3 b1 b2 b3
  IFS=. read -r a1 a2 a3 <<<"$a_core"
  IFS=. read -r b1 b2 b3 <<<"$b_core"
  c="$(uint_cmp "$a1" "$b1")"; [ "$c" = 0 ] || { echo "$c"; return 0; }
  c="$(uint_cmp "$a2" "$b2")"; [ "$c" = 0 ] || { echo "$c"; return 0; }
  c="$(uint_cmp "$a3" "$b3")"; [ "$c" = 0 ] || { echo "$c"; return 0; }
  # Core versions equal: compare prerelease precedence.
  if [ -z "$a_pre" ] && [ -z "$b_pre" ]; then echo 0; return 0; fi
  if [ -n "$a_pre" ] && [ -z "$b_pre" ]; then echo -1; return 0; fi
  if [ -z "$a_pre" ] && [ -n "$b_pre" ]; then echo 1; return 0; fi
  local -a ap bp
  IFS=. read -r -a ap <<<"$a_pre"
  IFS=. read -r -a bp <<<"$b_pre"
  local i=0 na="${#ap[@]}" nb="${#bp[@]}" ia ib num_a num_b
  while [ "$i" -lt "$na" ] && [ "$i" -lt "$nb" ]; do
    ia="${ap[$i]}"; ib="${bp[$i]}"
    if [ "$ia" != "$ib" ]; then
      num_a=0; num_b=0
      [[ $ia =~ ^[0-9]+$ ]] && num_a=1
      [[ $ib =~ ^[0-9]+$ ]] && num_b=1
      if [ "$num_a" = 1 ] && [ "$num_b" = 1 ]; then
        uint_cmp "$ia" "$ib"
        return 0
      elif [ "$num_a" = 1 ]; then
        echo -1; return 0
      elif [ "$num_b" = 1 ]; then
        echo 1; return 0
      else
        if [[ "$ia" < "$ib" ]]; then echo -1; else echo 1; fi
        return 0
      fi
    fi
    i=$((i + 1))
  done
  if [ "$na" -lt "$nb" ]; then echo -1
  elif [ "$na" -gt "$nb" ]; then echo 1
  else echo 0; fi
}

RELEASE_LOADED=0
RELEASE_SCHEMA=""
RELEASE_VERSION=""
RELEASE_CONFIG_SCHEMA=""
RELEASE_STATE_SCHEMA=""
RELEASE_BACKUP_FORMAT=""
RELEASE_MIN_UPGRADE_FROM=""
RELEASE_SUPPORTED_PG_MAJORS=""
RELEASE_BREAKING_CHANGES=()
RELEASE_COMMET_VERSION=""
RELEASE_COMMET_URL=""
RELEASE_COMMET_SHA256=""

# Strictly parse release.json (depth-1 fields only; validates full JSON syntax
# so nested keys like artifacts.commet_web.version never collide and corrupt
# JSON fails closed).
release_meta_load() {
  [ "$RELEASE_LOADED" = 0 ] || return 0
  [ ! -L "$RELEASE_FILE" ] || die "refusing $RELEASE_FILE: it is a symbolic link"
  [ -e "$RELEASE_FILE" ] || die "release metadata $RELEASE_FILE is missing"
  [ -f "$RELEASE_FILE" ] && [ -r "$RELEASE_FILE" ] || die "release metadata $RELEASE_FILE is not a readable regular file"

  local parsed=""
  parsed="$(awk '
    function fail(msg) {
      print "release.json parse error: " msg > "/dev/stderr"
      had_err = 1
      exit 1
    }
    function skip_ws() {
      while (pos <= len) {
        c = substr(s, pos, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") pos++
        else break
      }
    }
    function peek() {
      skip_ws()
      if (pos > len) return ""
      return substr(s, pos, 1)
    }
    function expect(ch) {
      if (peek() != ch) fail("expected " ch " at byte " pos)
      pos++
    }
    function parse_string(   out, ch, esc, hex) {
      expect("\"")
      out = ""
      while (pos <= len) {
        ch = substr(s, pos, 1)
        pos++
        if (ch == "\"") { tok_str = out; return }
        if (ch == "\\") {
          if (pos > len) fail("unterminated escape")
          esc = substr(s, pos, 1); pos++
          if (esc == "\"" || esc == "\\" || esc == "/") out = out esc
          else if (esc == "b") out = out "\b"
          else if (esc == "f") out = out "\f"
          else if (esc == "n") out = out "\n"
          else if (esc == "r") out = out "\r"
          else if (esc == "t") out = out "\t"
          else if (esc == "u") {
            hex = substr(s, pos, 4)
            if (hex !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) fail("invalid unicode escape")
            pos += 4
            out = out "\\u" hex
          } else fail("invalid escape \\" esc)
        } else {
          if (ch == "\n" || ch == "\r" || ch == "\t") fail("unescaped control character in string")
          out = out ch
        }
      }
      fail("unterminated string")
    }
    function parse_number(   rest) {
      skip_ws()
      rest = substr(s, pos)
      if (!match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) fail("invalid number at byte " pos)
      tok_num = substr(rest, 1, RLENGTH)
      pos += RLENGTH
    }
    function parse_int() {
      parse_number()
      if (tok_num !~ /^(0|[1-9][0-9]*)$/) fail("expected non-negative integer, got " tok_num)
    }
    function skip_value(   ch, rest) {
      ch = peek()
      if (ch == "\"") { parse_string(); return }
      if (ch == "{") {
        pos++
        if (peek() == "}") { pos++; return }
        while (1) {
          parse_string()
          expect(":")
          skip_value()
          ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; return }
          fail("expected , or } in object at byte " pos)
        }
      }
      if (ch == "[") {
        pos++
        if (peek() == "]") { pos++; return }
        while (1) {
          skip_value()
          ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "]") { pos++; return }
          fail("expected , or ] in array at byte " pos)
        }
      }
      if (ch == "-" || (ch >= "0" && ch <= "9")) { parse_number(); return }
      rest = substr(s, pos)
      if (substr(rest, 1, 4) == "true") { pos += 4; return }
      if (substr(rest, 1, 5) == "false") { pos += 5; return }
      if (substr(rest, 1, 4) == "null") { pos += 4; return }
      fail("unexpected token at byte " pos)
    }
    { s = (NR == 1 ? $0 : s "\n" $0) }
    END {
      if (had_err) exit 1
      len = length(s); pos = 1
      expect("{")
      if (peek() != "}") {
        while (1) {
          parse_string()
          k = tok_str
          expect(":")
          if (k == "schema" || k == "config_schema" || k == "state_schema" || k == "backup_format") {
            parse_int()
            vals[k] = tok_num
          } else if (k == "version" || k == "min_upgrade_from") {
            parse_string()
            if (tok_str ~ /[\r\n]/) fail("newline not allowed in " k)
            vals[k] = tok_str
          } else if (k == "supported_postgres_majors") {
            expect("[")
            pg = ""
            if (peek() != "]") {
              while (1) {
                parse_int()
                pg = (pg == "" ? tok_num : pg " " tok_num)
                ch = peek()
                if (ch == ",") { pos++; continue }
                if (ch == "]") { pos++; break }
                fail("expected , or ] in supported_postgres_majors")
              }
            } else pos++
            vals[k] = pg
          } else if (k == "breaking_changes") {
            expect("[")
            bc_seen = 1; bc_n = 0
            if (peek() != "]") {
              while (1) {
                parse_string()
                gsub(/[\r\n]+/, " ", tok_str)
                bc[++bc_n] = tok_str
                ch = peek()
                if (ch == ",") { pos++; continue }
                if (ch == "]") { pos++; break }
                fail("expected , or ] in breaking_changes")
              }
            } else pos++
          } else if (k == "artifacts") {
            expect("{")
            if (peek() != "}") {
              while (1) {
                parse_string(); ak = tok_str
                expect(":")
                if (ak == "commet_web") {
                  expect("{")
                  if (peek() != "}") {
                    while (1) {
                      parse_string(); ck = tok_str
                      expect(":")
                      if (ck == "version" || ck == "url" || ck == "sha256") {
                        parse_string()
                        if (tok_str ~ /[\r\n]/) fail("newline not allowed in artifacts.commet_web." ck)
                        commet[ck] = tok_str
                      } else {
                        skip_value()
                      }
                      ch = peek()
                      if (ch == ",") { pos++; continue }
                      if (ch == "}") { pos++; break }
                      fail("expected , or } in artifacts.commet_web at byte " pos)
                    }
                  } else pos++
                } else {
                  skip_value()
                }
                ch = peek()
                if (ch == ",") { pos++; continue }
                if (ch == "}") { pos++; break }
                fail("expected , or } in artifacts at byte " pos)
              }
            } else pos++
          } else {
            skip_value()
          }
          ch = peek()
          if (ch == ",") { pos++; continue }
          if (ch == "}") { pos++; break }
          fail("expected , or } in root object at byte " pos)
        }
      } else pos++
      skip_ws()
      if (pos <= len) fail("trailing content after root JSON object")
      req[1] = "schema"; req[2] = "version"; req[3] = "config_schema"
      req[4] = "state_schema"; req[5] = "backup_format"
      req[6] = "min_upgrade_from"; req[7] = "supported_postgres_majors"
      for (i = 1; i <= 7; i++) {
        if (!(req[i] in vals)) fail("missing required key: " req[i])
      }
      if (!bc_seen) fail("missing required key: breaking_changes")
      printf "schema=%s\n", vals["schema"]
      printf "version=%s\n", vals["version"]
      printf "config_schema=%s\n", vals["config_schema"]
      printf "state_schema=%s\n", vals["state_schema"]
      printf "backup_format=%s\n", vals["backup_format"]
      printf "min_upgrade_from=%s\n", vals["min_upgrade_from"]
      printf "supported_postgres_majors=%s\n", vals["supported_postgres_majors"]
      if ("version" in commet) printf "commet_version=%s\n", commet["version"]
      if ("url" in commet)     printf "commet_url=%s\n", commet["url"]
      if ("sha256" in commet)  printf "commet_sha256=%s\n", commet["sha256"]
      for (i = 1; i <= bc_n; i++) printf "breaking_change=%s\n", bc[i]
    }
  ' "$RELEASE_FILE")" || die "release metadata $RELEASE_FILE is invalid or corrupt"

  RELEASE_BREAKING_CHANGES=()
  RELEASE_COMMET_VERSION=""; RELEASE_COMMET_URL=""; RELEASE_COMMET_SHA256=""
  local line k v
  while IFS= read -r line; do
    k="${line%%=*}"; v="${line#*=}"
    case "$k" in
      schema) RELEASE_SCHEMA="$v" ;;
      version) RELEASE_VERSION="$v" ;;
      config_schema) RELEASE_CONFIG_SCHEMA="$v" ;;
      state_schema) RELEASE_STATE_SCHEMA="$v" ;;
      backup_format) RELEASE_BACKUP_FORMAT="$v" ;;
      min_upgrade_from) RELEASE_MIN_UPGRADE_FROM="$v" ;;
      supported_postgres_majors) RELEASE_SUPPORTED_PG_MAJORS="$v" ;;
      commet_version) RELEASE_COMMET_VERSION="$v" ;;
      commet_url) RELEASE_COMMET_URL="$v" ;;
      commet_sha256) RELEASE_COMMET_SHA256="$v" ;;
      breaking_change) RELEASE_BREAKING_CHANGES+=("$v") ;;
    esac
  done <<<"$parsed"

  [ "$RELEASE_SCHEMA" = 1 ] || die "release metadata $RELEASE_FILE has unsupported schema '$RELEASE_SCHEMA' (expected 1)"
  semver_valid "$RELEASE_VERSION" || die "release metadata $RELEASE_FILE has invalid version '$RELEASE_VERSION'"
  semver_valid "$RELEASE_MIN_UPGRADE_FROM" || die "release metadata $RELEASE_FILE has invalid min_upgrade_from '$RELEASE_MIN_UPGRADE_FROM'"
  [[ $RELEASE_CONFIG_SCHEMA =~ ^[1-9][0-9]*$ ]] || die "release metadata $RELEASE_FILE has invalid config_schema '$RELEASE_CONFIG_SCHEMA'"
  [[ $RELEASE_STATE_SCHEMA =~ ^[1-9][0-9]*$ ]] || die "release metadata $RELEASE_FILE has invalid state_schema '$RELEASE_STATE_SCHEMA'"
  [[ $RELEASE_BACKUP_FORMAT =~ ^[1-9][0-9]*$ ]] || die "release metadata $RELEASE_FILE has invalid backup_format '$RELEASE_BACKUP_FORMAT'"
  [ -n "$RELEASE_SUPPORTED_PG_MAJORS" ] || die "release metadata $RELEASE_FILE has empty supported_postgres_majors"
  local pg
  for pg in $RELEASE_SUPPORTED_PG_MAJORS; do
    [[ $pg =~ ^[1-9][0-9]*$ ]] || die "release metadata $RELEASE_FILE has invalid PostgreSQL major '$pg'"
  done
  RELEASE_LOADED=1
}

# Format RELEASE_SUPPORTED_PG_MAJORS as a JSON array of integers (e.g. [17, 18]).
release_pg_majors_json() {
  local out="" pg
  for pg in $RELEASE_SUPPORTED_PG_MAJORS; do
    out+="${out:+, }$pg"
  done
  printf '[%s]' "$out"
}

# Atomically stamp DATA_DIR/.eigenmatrix-version (mode 0600 via write_file)
# after a successful 'up', 'update' or 'restore'. Never writes during
# read-only commands.
version_stamp_write() {
  [ "$CMD_READS_ONLY" = 0 ] || return 0
  [ -d "$DATA_DIR" ] || return 0
  [ "${#READY_BAD[@]}" = 0 ] && [ "$INTERNAL_ACCOUNT_BAD" = 0 ] && [ -z "$DOUBLE_PUPPET_REFUSED" ] || return 0
  local stamp="$DATA_DIR/.eigenmatrix-version"
  [ ! -L "$stamp" ] || die "refusing $stamp: it is a symbolic link"
  [ ! -e "$stamp" ] || [ -f "$stamp" ] || die "refusing $stamp: must be a regular file"
  release_meta_load
  local pg_major="external"
  [ "$DATABASE" != bundled ] || pg_major="$POSTGRES_MAJOR"
  local syn_ref="$SYNAPSE_IMAGE" syn_ver="" syn_tag=""
  [ -n "$syn_ref" ] || syn_ref="$(lock_get synapse 2>/dev/null || true)"
  if [ -n "$syn_ref" ]; then
    syn_ver="$(local_version "$syn_ref" 2>/dev/null || true)"
    if [ -z "$syn_ver" ]; then
      syn_tag="$(ref_tag "$syn_ref")"
      case "$syn_tag" in ""|latest) ;; *) syn_ver="$syn_tag" ;; esac
    fi
  fi
  [ -n "$syn_ver" ] || syn_ver="unknown"
  local now=""
  if [ -f "$stamp" ] && [ ! -L "$stamp" ] && version_stamp_read "$stamp" \
     && [ "$STAMP_VER" = "$EIGENMATRIX_VERSION" ] \
     && [ "$STAMP_CONFIG_SCHEMA" = "$RELEASE_CONFIG_SCHEMA" ] \
     && [ "$STAMP_STATE_SCHEMA" = "$RELEASE_STATE_SCHEMA" ] \
     && [ "$STAMP_BACKUP_FORMAT" = "$RELEASE_BACKUP_FORMAT" ] \
     && [ "$STAMP_PG_MAJOR" = "$pg_major" ] \
     && [ "$STAMP_SYNAPSE_VER" = "$syn_ver" ] \
     && [ -n "$STAMP_UPDATED_AT" ]; then
    now="$STAMP_UPDATED_AT"
  else
    now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  fi
  write_file "$stamp" <<EOF
version=$EIGENMATRIX_VERSION
config_schema=$RELEASE_CONFIG_SCHEMA
state_schema=$RELEASE_STATE_SCHEMA
backup_format=$RELEASE_BACKUP_FORMAT
postgres_major=$pg_major
synapse_version=$syn_ver
updated_at=$now
EOF
}

STAMP_VER=""
STAMP_CONFIG_SCHEMA=""
STAMP_STATE_SCHEMA=""
STAMP_BACKUP_FORMAT=""
STAMP_PG_MAJOR=""
STAMP_SYNAPSE_VER=""
STAMP_UPDATED_AT=""
STAMP_ERR=""

# Read DATA_DIR/.eigenmatrix-version without sourcing it. Refuses symlinks and
# malformed lines fail-closed.
version_stamp_read() { # <path>
  local f="$1" line k v
  STAMP_VER=""; STAMP_CONFIG_SCHEMA=""; STAMP_STATE_SCHEMA=""
  STAMP_BACKUP_FORMAT=""; STAMP_PG_MAJOR=""; STAMP_SYNAPSE_VER=""
  STAMP_UPDATED_AT=""; STAMP_ERR=""
  if [ -L "$f" ]; then STAMP_ERR="it is a symbolic link"; return 2; fi
  if [ ! -f "$f" ] || [ ! -r "$f" ]; then STAMP_ERR="not a readable regular file"; return 1; fi
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ""|\#*) continue ;; esac
    case "$line" in *=*) ;; *) STAMP_ERR="malformed line in version stamp"; return 1 ;; esac
    k="${line%%=*}"; v="${line#*=}"
    case "$k" in
      version) STAMP_VER="$v" ;;
      config_schema) STAMP_CONFIG_SCHEMA="$v" ;;
      state_schema) STAMP_STATE_SCHEMA="$v" ;;
      backup_format) STAMP_BACKUP_FORMAT="$v" ;;
      postgres_major) STAMP_PG_MAJOR="$v" ;;
      synapse_version) STAMP_SYNAPSE_VER="$v" ;;
      updated_at) STAMP_UPDATED_AT="$v" ;;
      *) STAMP_ERR="unknown key '$k' in version stamp"; return 1 ;;
    esac
  done < "$f"
  [ -n "$STAMP_VER" ] || { STAMP_ERR="missing version in version stamp"; return 1; }
  return 0
}

# Atomically stamp DATA_DIR/.eigenmatrix-topology (mode 0600 via write_file)
# after a successful 'up', 'update', or 'restore'. Never writes during
# read-only commands.
TOPO_STAMP_ID=""
TOPO_STAMP_ORIGIN=""
TOPO_STAMP_REV=""
TOPO_STAMP_GENERIC=""
TOPO_STAMP_CLIENT=""
TOPO_STAMP_FED_READERS=""
TOPO_STAMP_FED_SENDERS=""
TOPO_STAMP_EVENT_PERSISTERS=""
TOPO_STAMP_MEDIA=""
TOPO_STAMP_APPSERVICE=""
TOPO_STAMP_BACKGROUND=""
TOPO_STAMP_SWMODE=""
TOPO_STAMP_CP_MIN=""
TOPO_STAMP_CP_MAX=""
TOPO_STAMP_REDIS_MODE=""
TOPO_STAMP_REDIS_ENDPOINT_HASH=""
TOPO_STAMP_APPLIED_AT=""
TOPO_STAMP_ERR=""

topology_stamp_read() { # <path>
  local f="$1" line k v
  TOPO_STAMP_ID=""; TOPO_STAMP_ORIGIN=""; TOPO_STAMP_REV=""
  TOPO_STAMP_GENERIC=""; TOPO_STAMP_CLIENT=""; TOPO_STAMP_FED_READERS=""
  TOPO_STAMP_FED_SENDERS=""; TOPO_STAMP_EVENT_PERSISTERS=""
  TOPO_STAMP_MEDIA=""; TOPO_STAMP_APPSERVICE=""; TOPO_STAMP_BACKGROUND=""
  TOPO_STAMP_SWMODE=""; TOPO_STAMP_CP_MIN=""; TOPO_STAMP_CP_MAX=""
  TOPO_STAMP_REDIS_MODE=""; TOPO_STAMP_REDIS_ENDPOINT_HASH=""
  TOPO_STAMP_APPLIED_AT=""; TOPO_STAMP_ERR=""
  if [ -L "$f" ]; then TOPO_STAMP_ERR="it is a symbolic link"; return 2; fi
  if [ ! -f "$f" ] || [ ! -r "$f" ]; then TOPO_STAMP_ERR="not a readable regular file"; return 1; fi
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ""|\#*) continue ;; esac
    case "$line" in *=*) ;; *) TOPO_STAMP_ERR="malformed line in topology stamp"; return 1 ;; esac
    k="${line%%=*}"; v="${line#*=}"
    case "$k" in
      topology) TOPO_STAMP_ID="$v" ;;
      origin) TOPO_STAMP_ORIGIN="$v" ;;
      revision) TOPO_STAMP_REV="$v" ;;
      generic) TOPO_STAMP_GENERIC="$v" ;;
      client) TOPO_STAMP_CLIENT="$v" ;;
      federation_reader) TOPO_STAMP_FED_READERS="$v" ;;
      federation_sender) TOPO_STAMP_FED_SENDERS="$v" ;;
      event_persister) TOPO_STAMP_EVENT_PERSISTERS="$v" ;;
      media) TOPO_STAMP_MEDIA="$v" ;;
      appservice) TOPO_STAMP_APPSERVICE="$v" ;;
      background) TOPO_STAMP_BACKGROUND="$v" ;;
      stream_writers_mode) TOPO_STAMP_SWMODE="$v" ;;
      db_cp_min) TOPO_STAMP_CP_MIN="$v" ;;
      db_cp_max) TOPO_STAMP_CP_MAX="$v" ;;
      redis_mode) TOPO_STAMP_REDIS_MODE="$v" ;;
      redis_endpoint_hash) TOPO_STAMP_REDIS_ENDPOINT_HASH="$v" ;;
      applied_at) TOPO_STAMP_APPLIED_AT="$v" ;;
      *) TOPO_STAMP_ERR="unknown key '$k' in topology stamp"; return 1 ;;
    esac
  done < "$f"
  [ -n "$TOPO_STAMP_ID" ] || { TOPO_STAMP_ERR="missing topology in topology stamp"; return 1; }
  return 0
}

topology_stamp_write() {
  [ "$CMD_READS_ONLY" = 0 ] || return 0
  [ -d "$DATA_DIR" ] || return 0
  [ "${#READY_BAD[@]}" = 0 ] && [ "$INTERNAL_ACCOUNT_BAD" = 0 ] && [ -z "$DOUBLE_PUPPET_REFUSED" ] || return 0
  local stamp="$DATA_DIR/.eigenmatrix-topology"
  [ ! -L "$stamp" ] || die "refusing $stamp: it is a symbolic link"
  [ ! -e "$stamp" ] || [ -f "$stamp" ] || die "refusing $stamp: must be a regular file"
  local rmode="$EFF_REDIS_MODE" rhash now=""
  rhash="$(redis_endpoint_hash)"
  if [ -f "$stamp" ] && [ ! -L "$stamp" ] && topology_stamp_read "$stamp" \
     && [ "$TOPO_STAMP_ID" = "$EFF_TOPOLOGY_ID" ] \
     && [ "$TOPO_STAMP_ORIGIN" = "$EFF_TOPOLOGY_ORIGIN" ] \
     && [ "$TOPO_STAMP_REV" = "$EFF_TOPOLOGY_REVISION" ] \
     && [ "$TOPO_STAMP_GENERIC" = "$EFF_GENERIC_WORKERS" ] \
     && [ "$TOPO_STAMP_CLIENT" = "$EFF_CLIENT_WORKERS" ] \
     && [ "$TOPO_STAMP_FED_READERS" = "$EFF_FED_READERS" ] \
     && [ "$TOPO_STAMP_FED_SENDERS" = "$EFF_FED_SENDERS" ] \
     && [ "$TOPO_STAMP_EVENT_PERSISTERS" = "$EFF_EVENT_PERSISTERS" ] \
     && [ "$TOPO_STAMP_MEDIA" = "$EFF_MEDIA_WORKER" ] \
     && [ "$TOPO_STAMP_APPSERVICE" = "$EFF_APPSERVICE_WORKER" ] \
     && [ "$TOPO_STAMP_BACKGROUND" = "$EFF_BACKGROUND_WORKER" ] \
     && [ "$TOPO_STAMP_SWMODE" = "$EFF_STREAM_WRITERS_MODE" ] \
     && [ "$TOPO_STAMP_CP_MIN" = "$EFF_DB_CP_MIN" ] \
     && [ "$TOPO_STAMP_CP_MAX" = "$EFF_DB_CP_MAX" ] \
     && [ "$TOPO_STAMP_REDIS_MODE" = "$rmode" ] \
     && [ "$TOPO_STAMP_REDIS_ENDPOINT_HASH" = "$rhash" ] \
     && [ -n "$TOPO_STAMP_APPLIED_AT" ]; then
    now="$TOPO_STAMP_APPLIED_AT"
  else
    now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  fi
  write_file "$stamp" <<EOF
topology=$EFF_TOPOLOGY_ID
origin=$EFF_TOPOLOGY_ORIGIN
revision=$EFF_TOPOLOGY_REVISION
generic=$EFF_GENERIC_WORKERS
client=$EFF_CLIENT_WORKERS
federation_reader=$EFF_FED_READERS
federation_sender=$EFF_FED_SENDERS
event_persister=$EFF_EVENT_PERSISTERS
media=$EFF_MEDIA_WORKER
appservice=$EFF_APPSERVICE_WORKER
background=$EFF_BACKGROUND_WORKER
stream_writers_mode=$EFF_STREAM_WRITERS_MODE
db_cp_min=$EFF_DB_CP_MIN
db_cp_max=$EFF_DB_CP_MAX
redis_mode=$rmode
redis_endpoint_hash=$rhash
applied_at=$now
EOF
}

# Safely read installed_version from DATA_DIR/.eigenmatrix-version for
# 'version --json' without sourcing config.env (works even without config.env).
version_installed_peek() {
  local data_dir="$SELF_DIR/data" line raw val=""
  if [ -f "$CONFIG_FILE" ] && [ -r "$CONFIG_FILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      if [[ $line =~ ^[[:space:]]*(export[[:space:]]+)?DATA_DIR=(.*)$ ]]; then
        raw="${BASH_REMATCH[2]}"
        # Strip trailing comment and surrounding whitespace/quotes cleanly.
        raw="${raw%%#*}"
        raw="$(printf '%s' "$raw" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        case "$raw" in
          \"*\") raw="${raw#\"}"; raw="${raw%\"}" ;;
          \'*\') raw="${raw#\'}"; raw="${raw%\'}" ;;
        esac
        [ -z "$raw" ] || data_dir="$raw"
      fi
    done < "$CONFIG_FILE"
  fi
  case "$data_dir" in /*) ;; *) data_dir="$SELF_DIR/${data_dir#./}" ;; esac
  data_dir="${data_dir%"${data_dir##*[!/]}"}"
  local stamp="$data_dir/.eigenmatrix-version"
  if [ ! -L "$stamp" ] && [ -f "$stamp" ] && [ -r "$stamp" ]; then
    if version_stamp_read "$stamp"; then
      val="$STAMP_VER"
    fi
  fi
  printf '%s' "$val"
}

cmd_version() {
  local json=0 arg
  for arg in "$@"; do
    [ "$arg" != --json ] || json=1
  done
  [ "$json" = 0 ] || json_begin
  for arg in "$@"; do
    case "$arg" in
      --json) ;;
      *) die "usage: eigenmatrix version [--json]" ;;
    esac
  done
  if [ "$json" = 0 ]; then
    tool_version
    return 0
  fi
  release_meta_load
  local commit installed
  commit="$(tool_commit)"
  installed="$(version_installed_peek)"
  json_write "{
  \"schema\": $JSON_SCHEMA,
  \"version\": $(json_str "$RELEASE_VERSION"),
  \"commit\": $([ -n "$commit" ] && json_str "$commit" || echo null),
  \"config_schema\": $RELEASE_CONFIG_SCHEMA,
  \"state_schema\": $RELEASE_STATE_SCHEMA,
  \"backup_format\": $RELEASE_BACKUP_FORMAT,
  \"min_upgrade_from\": $(json_str "$RELEASE_MIN_UPGRADE_FROM"),
  \"supported_postgres_majors\": $(release_pg_majors_json),
  \"installed_version\": $([ -n "$installed" ] && json_str "$installed" || echo null)
}"
}

UC_COMPATIBLE=1
UC_STATUS=""
UC_REMEDIATION=""
UC_INSTALLED_PRESENT=0
UC_CHECK_IDS=()
UC_CHECK_STATES=()
UC_CHECK_MSGS=()

uc_add() { # <id> <ok|fail|hint|note> <message>
  UC_CHECK_IDS+=("$1")
  UC_CHECK_STATES+=("$2")
  UC_CHECK_MSGS+=("$3")
}

# Read-only release compatibility evaluation (shared by upgrade-check and
# update --plan). Fails closed on missing/corrupt release.json or symlinked
# DATA_DIR/.eigenmatrix-version.
upgrade_check_eval() {
  UC_COMPATIBLE=1
  UC_STATUS=""
  UC_REMEDIATION=""
  UC_INSTALLED_PRESENT=0
  UC_CHECK_IDS=()
  UC_CHECK_STATES=()
  UC_CHECK_MSGS=()
  STAMP_VER=""; STAMP_CONFIG_SCHEMA=""; STAMP_STATE_SCHEMA=""
  STAMP_BACKUP_FORMAT=""; STAMP_PG_MAJOR=""; STAMP_SYNAPSE_VER=""
  STAMP_UPDATED_AT=""; STAMP_ERR=""

  release_meta_load
  uc_add "release-metadata" ok "release $RELEASE_VERSION (config_schema=$RELEASE_CONFIG_SCHEMA, state_schema=$RELEASE_STATE_SCHEMA, backup_format=$RELEASE_BACKUP_FORMAT, min_upgrade_from=$RELEASE_MIN_UPGRADE_FROM)"

  # Check 4: bundled PostgreSQL major version support.
  if [ "$DATABASE" = bundled ]; then
    local pg_ok=0 pg
    for pg in $RELEASE_SUPPORTED_PG_MAJORS; do
      [ "$pg" != "$POSTGRES_MAJOR" ] || { pg_ok=1; break; }
    done
    if [ "$pg_ok" = 1 ]; then
      uc_add "postgres-major" ok "bundled PostgreSQL major $POSTGRES_MAJOR is supported (supported: ${RELEASE_SUPPORTED_PG_MAJORS// /, })"
    else
      uc_add "postgres-major" fail "bundled PostgreSQL major $POSTGRES_MAJOR is not supported by release $RELEASE_VERSION (supported: ${RELEASE_SUPPORTED_PG_MAJORS// /, })"
      UC_COMPATIBLE=0
      UC_STATUS="incompatible"
      UC_REMEDIATION="Migrate PostgreSQL to a supported major version (${RELEASE_SUPPORTED_PG_MAJORS// /, }) before upgrading."
    fi
  else
    uc_add "postgres-major" note "external database configured; ensure the server runs a supported PostgreSQL major (${RELEASE_SUPPORTED_PG_MAJORS// /, })"
  fi

  # Check 5: refuse symlinked or non-regular DATA_DIR/.eigenmatrix-version fail-closed.
  local stamp="$DATA_DIR/.eigenmatrix-version"
  if [ -L "$stamp" ]; then
    die "refusing $stamp: it is a symbolic link"
  fi
  if [ -e "$stamp" ] && [ ! -f "$stamp" ]; then
    die "refusing $stamp: must be a regular file"
  fi

  if [ ! -f "$stamp" ]; then
    if initialised; then
      uc_add "version-stamp" hint "$stamp is absent on an initialised stack; run 'eigenmatrix up' to stamp $RELEASE_VERSION"
      if [ "$UC_COMPATIBLE" = 1 ]; then
        UC_STATUS="unstamped"
        UC_REMEDIATION="Run 'eigenmatrix up' to write $stamp ($RELEASE_VERSION)."
      fi
    else
      uc_add "version-stamp" note "no initialised server in $DATA_DIR yet (fresh install)"
      if [ "$UC_COMPATIBLE" = 1 ]; then
        UC_STATUS="fresh"
        UC_REMEDIATION="Run 'eigenmatrix up' to initialise and start the server."
      fi
    fi
    return 0
  fi

  # Existing version stamp: parse strictly without sourcing.
  if ! version_stamp_read "$stamp"; then
    uc_add "version-stamp" fail "$stamp could not be read: $STAMP_ERR"
    UC_COMPATIBLE=0
    UC_STATUS="invalid"
    UC_REMEDIATION="Inspect $stamp; refusing to continue with a corrupt version stamp."
    return 0
  fi
  UC_INSTALLED_PRESENT=1

  # Check 1: installed_version <= target_version (strict SemVer).
  local cmp="" min_cmp=""
  if ! cmp="$(semver_cmp "$STAMP_VER" "$RELEASE_VERSION")"; then
    uc_add "version-order" fail "installed version '$STAMP_VER' in $stamp is not valid SemVer (expected X.Y.Z)"
    UC_COMPATIBLE=0
    UC_STATUS="invalid"
    UC_REMEDIATION="Inspect $stamp; refusing malformed version '$STAMP_VER'."
  elif [ "$cmp" = 1 ]; then
    uc_add "version-order" fail "installed version $STAMP_VER is newer than release $RELEASE_VERSION (downgrade is not supported)"
    UC_COMPATIBLE=0
    UC_STATUS="downgrade"
    UC_REMEDIATION="Use eigenmatrix >= $STAMP_VER, or restore a backup taken on $RELEASE_VERSION."
  elif [ "$cmp" = 0 ]; then
    uc_add "version-order" ok "installed version $STAMP_VER matches release $RELEASE_VERSION"
  else
    uc_add "version-order" ok "installed version $STAMP_VER can upgrade to release $RELEASE_VERSION"
  fi

  # Check 2: installed_version >= min_upgrade_from.
  if [ -n "$cmp" ]; then
    if ! min_cmp="$(semver_cmp "$STAMP_VER" "$RELEASE_MIN_UPGRADE_FROM")"; then
      uc_add "min-upgrade-from" fail "could not compare installed version '$STAMP_VER' against min_upgrade_from '$RELEASE_MIN_UPGRADE_FROM'"
      UC_COMPATIBLE=0
      [ "$UC_STATUS" = downgrade ] || UC_STATUS="invalid"
    elif [ "$min_cmp" = -1 ]; then
      uc_add "min-upgrade-from" fail "installed version $STAMP_VER is older than min_upgrade_from $RELEASE_MIN_UPGRADE_FROM"
      UC_COMPATIBLE=0
      if [ "$UC_STATUS" != downgrade ] && [ "$UC_STATUS" != invalid ]; then
        UC_STATUS="incompatible"
      fi
      [ -n "$UC_REMEDIATION" ] || UC_REMEDIATION="Upgrade to at least $RELEASE_MIN_UPGRADE_FROM first, or migrate via backup/restore."
    else
      uc_add "min-upgrade-from" ok "installed version $STAMP_VER meets min_upgrade_from ($RELEASE_MIN_UPGRADE_FROM)"
    fi
  fi

  # Check 3: installed config_schema, state_schema and backup_format must be
  # canonical positive integers <= release targets (arbitrary-precision).
  if ! [[ $STAMP_CONFIG_SCHEMA =~ ^[1-9][0-9]*$ ]]; then
    uc_add "config-schema" fail "installed config_schema '$STAMP_CONFIG_SCHEMA' is not a canonical positive integer"
    UC_COMPATIBLE=0
    [ "$UC_STATUS" = downgrade ] || UC_STATUS="invalid"
    [ -n "$UC_REMEDIATION" ] || UC_REMEDIATION="Inspect $stamp; config_schema must be a canonical positive integer."
  elif [ "$(uint_cmp "$STAMP_CONFIG_SCHEMA" "$RELEASE_CONFIG_SCHEMA")" = 1 ]; then
    uc_add "config-schema" fail "installed config_schema ($STAMP_CONFIG_SCHEMA) is newer than release config_schema ($RELEASE_CONFIG_SCHEMA)"
    UC_COMPATIBLE=0
    [ "$UC_STATUS" = downgrade ] || UC_STATUS="incompatible"
    [ -n "$UC_REMEDIATION" ] || UC_REMEDIATION="Use a release supporting config_schema >= $STAMP_CONFIG_SCHEMA."
  else
    uc_add "config-schema" ok "installed config_schema ($STAMP_CONFIG_SCHEMA) <= release ($RELEASE_CONFIG_SCHEMA)"
  fi

  if ! [[ $STAMP_STATE_SCHEMA =~ ^[1-9][0-9]*$ ]]; then
    uc_add "state-schema" fail "installed state_schema '$STAMP_STATE_SCHEMA' is not a canonical positive integer"
    UC_COMPATIBLE=0
    [ "$UC_STATUS" = downgrade ] || UC_STATUS="invalid"
    [ -n "$UC_REMEDIATION" ] || UC_REMEDIATION="Inspect $stamp; state_schema must be a canonical positive integer."
  elif [ "$(uint_cmp "$STAMP_STATE_SCHEMA" "$RELEASE_STATE_SCHEMA")" = 1 ]; then
    uc_add "state-schema" fail "installed state_schema ($STAMP_STATE_SCHEMA) is newer than release state_schema ($RELEASE_STATE_SCHEMA)"
    UC_COMPATIBLE=0
    [ "$UC_STATUS" = downgrade ] || UC_STATUS="incompatible"
    [ -n "$UC_REMEDIATION" ] || UC_REMEDIATION="Use a release supporting state_schema >= $STAMP_STATE_SCHEMA."
  else
    uc_add "state-schema" ok "installed state_schema ($STAMP_STATE_SCHEMA) <= release ($RELEASE_STATE_SCHEMA)"
  fi

  if ! [[ $STAMP_BACKUP_FORMAT =~ ^[1-9][0-9]*$ ]]; then
    uc_add "backup-format" fail "installed backup_format '$STAMP_BACKUP_FORMAT' is not a canonical positive integer"
    UC_COMPATIBLE=0
    [ "$UC_STATUS" = downgrade ] || UC_STATUS="invalid"
    [ -n "$UC_REMEDIATION" ] || UC_REMEDIATION="Inspect $stamp; backup_format must be a canonical positive integer."
  elif [ "$(uint_cmp "$STAMP_BACKUP_FORMAT" "$RELEASE_BACKUP_FORMAT")" = 1 ]; then
    uc_add "backup-format" fail "installed backup_format ($STAMP_BACKUP_FORMAT) is newer than release backup_format ($RELEASE_BACKUP_FORMAT)"
    UC_COMPATIBLE=0
    [ "$UC_STATUS" = downgrade ] || UC_STATUS="incompatible"
    [ -n "$UC_REMEDIATION" ] || UC_REMEDIATION="Use a release supporting backup_format >= $STAMP_BACKUP_FORMAT."
  else
    uc_add "backup-format" ok "installed backup_format ($STAMP_BACKUP_FORMAT) <= release ($RELEASE_BACKUP_FORMAT)"
  fi

  if [ "$UC_COMPATIBLE" = 1 ]; then
    if [ "$cmp" = 0 ]; then UC_STATUS="current"
    else UC_STATUS="upgrade"; fi
  fi
}

cmd_upgrade_check() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --json) ;;
      *) die "usage: eigenmatrix upgrade-check [--json]" ;;
    esac
  done
  upgrade_check_eval
  local rc=0 i st
  [ "$UC_COMPATIBLE" = 1 ] || rc=1

  echo "Release: $RELEASE_VERSION (config_schema=$RELEASE_CONFIG_SCHEMA, state_schema=$RELEASE_STATE_SCHEMA, backup_format=$RELEASE_BACKUP_FORMAT, min_upgrade_from=$RELEASE_MIN_UPGRADE_FROM)"
  if [ "$UC_INSTALLED_PRESENT" = 1 ]; then
    local sc="${STAMP_CONFIG_SCHEMA}" ss="${STAMP_STATE_SCHEMA}" bf="${STAMP_BACKUP_FORMAT}" pm="${STAMP_PG_MAJOR}" sv="${STAMP_SYNAPSE_VER}"
    echo "Installed: $STAMP_VER (config_schema=${sc:-?}, state_schema=${ss:-?}, backup_format=${bf:-?}, postgres_major=${pm:-?}, synapse=${sv:-?})"
  else
    echo "Installed: none ($UC_STATUS)"
  fi
  echo
  for ((i = 0; i < ${#UC_CHECK_IDS[@]}; i++)); do
    st="${UC_CHECK_STATES[$i]}"
    [ "$st" != fail ] || st="FAIL"
    printf '  %-5s [%s] %s\n' "$st" "${UC_CHECK_IDS[$i]}" "${UC_CHECK_MSGS[$i]}"
  done
  echo
  if [ "$UC_COMPATIBLE" = 1 ]; then
    echo "Result: compatible (status: $UC_STATUS)"
  else
    echo "Result: incompatible (status: $UC_STATUS)"
  fi
  [ -z "$UC_REMEDIATION" ] || echo "Next step: $UC_REMEDIATION"

  if [ "$JSON_OUT" = 1 ]; then
    local checks_json="" installed_json="null"
    mask_load
    for ((i = 0; i < ${#UC_CHECK_IDS[@]}; i++)); do
      checks_json+="${checks_json:+,}"$'\n'"    {\"id\": $(json_str "${UC_CHECK_IDS[$i]}"), \"state\": $(json_str "${UC_CHECK_STATES[$i]}"), \"message\": $(json_mstr "${UC_CHECK_MSGS[$i]}")}"
    done
    if [ "$UC_INSTALLED_PRESENT" = 1 ]; then
      installed_json="{\"version\": $(json_mstr "$STAMP_VER"), \"config_schema\": $(json_num "$STAMP_CONFIG_SCHEMA"), \"state_schema\": $(json_num "$STAMP_STATE_SCHEMA"), \"backup_format\": $(json_num "$STAMP_BACKUP_FORMAT"), \"postgres_major\": $([ -n "$STAMP_PG_MAJOR" ] && json_mstr "$STAMP_PG_MAJOR" || echo null), \"synapse_version\": $([ -n "$STAMP_SYNAPSE_VER" ] && json_mstr "$STAMP_SYNAPSE_VER" || echo null), \"updated_at\": $([ -n "$STAMP_UPDATED_AT" ] && json_mstr "$STAMP_UPDATED_AT" || echo null)}"
    fi
    json_write "{
  \"schema\": $JSON_SCHEMA,
  $(json_tool),
  \"compatible\": $(json_bool "$UC_COMPATIBLE"),
  \"status\": $(json_str "$UC_STATUS"),
  \"exit_code\": $rc,
  \"current_release\": {
    \"version\": $(json_str "$RELEASE_VERSION"),
    \"config_schema\": $RELEASE_CONFIG_SCHEMA,
    \"state_schema\": $RELEASE_STATE_SCHEMA,
    \"backup_format\": $RELEASE_BACKUP_FORMAT,
    \"min_upgrade_from\": $(json_str "$RELEASE_MIN_UPGRADE_FROM"),
    \"supported_postgres_majors\": $(release_pg_majors_json)
  },
  \"installed\": $installed_json,
  \"min_upgrade_from\": $(json_str "$RELEASE_MIN_UPGRADE_FROM"),
  \"checks\": [$checks_json
  ],
  \"remediation\": $([ -n "$UC_REMEDIATION" ] && json_mstr "$UC_REMEDIATION" || echo null)
}"
  fi
  return "$rc"
}

cmd_self_update() {
  local do_reset=0 arg
  for arg in "$@"; do
    case "$arg" in
      --reset) do_reset=1 ;;
      -h|--help|help)
        cat <<'EOF'
usage: eigenmatrix self-update [--reset]

Updates this Eigenmatrix git checkout safely under umask 022 and removes
group/other write bits so root shells with umask 0000 (such as Unraid) never
leave world-writable files behind. Untracked operator files (config.env,
integrations.env, custom/, .config-backups/) are preserved.

Options:
  --reset    Reset tracked files to match the upstream branch when remote
             history was rebased or squashed (still preserves untracked files).
EOF
        return 0 ;;
      *) die "usage: eigenmatrix self-update [--reset]" ;;
    esac
  done

  command -v git >/dev/null 2>&1 || die "self-update requires git"
  [ -d "$SELF_DIR/.git" ] || die "$SELF_DIR is not a git checkout; update Eigenmatrix from your release tarball or clone"

  local branch upstream old_sha new_sha dirty
  branch="$(git -C "$SELF_DIR" symbolic-ref --quiet --short HEAD || true)"
  [ -n "$branch" ] || die "cannot self-update from a detached HEAD; check out a branch (e.g. 'git checkout main') first"

  if [ "$do_reset" = 0 ]; then
    dirty="$(git -C "$SELF_DIR" status --porcelain --untracked-files=no)"
    [ -z "$dirty" ] || die "tracked files in $SELF_DIR have local changes; commit/stash them or run 'eigenmatrix self-update --reset' to discard tracked edits"
  fi

  old_sha="$(git -C "$SELF_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  upstream="$(git -C "$SELF_DIR" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || printf 'origin/%s' "$branch")"

  info "fetching updates for $branch from origin (umask 022)..."
  (
    umask 022
    git -C "$SELF_DIR" fetch --tags --force origin
  ) || die "git fetch failed; check network access and remote settings"

  if [ "$do_reset" = 1 ]; then
    (
      umask 022
      git -C "$SELF_DIR" reset --hard "$upstream"
    ) || die "git reset --hard $upstream failed"
  else
    if ! (
      umask 022
      git -C "$SELF_DIR" merge --ff-only "$upstream"
    ); then
      die "cannot fast-forward $branch to $upstream (upstream history may have been rewritten); run 'eigenmatrix self-update --reset' to match $upstream"
    fi
  fi

  chmod -R go-w "$SELF_DIR" 2>/dev/null || true

  if [ -f "$SELF_DIR/bin/SHA256SUMS" ] && command -v sha256sum >/dev/null 2>&1; then
    (cd "$SELF_DIR" && sha256sum -c --quiet bin/SHA256SUMS) \
      || warn "bin/SHA256SUMS verification reported a mismatch; run 'test/check-tui.sh' to inspect"
  fi

  new_sha="$(git -C "$SELF_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  if [ "$old_sha" = "$new_sha" ]; then
    info "Eigenmatrix is already up to date ($new_sha)"
  else
    info "updated Eigenmatrix: $old_sha -> $new_sha"
    info "next steps: './eigenmatrix upgrade-check' to verify compatibility, then './eigenmatrix up' to apply any config changes"
  fi
}

# Which compose services run a component's image.
component_affected_services() { # <component name>
  case "$1" in
    synapse)
      local svcs="synapse" _w
      for _w in $(synapse_worker_services); do svcs="$svcs $_w"; done
      echo "$svcs" ;;
    nginx)
      local svcs="edge"
      [ "$ENABLE_WELLKNOWN" != true ] || svcs="$svcs wellknown"
      [ "$ENABLE_CALLS" != true ] || svcs="$svcs rtc-proxy"
      [ "$ENABLE_COMMET" != true ] || [ -n "$SET_COMMET_IMAGE" ] || svcs="$svcs commet"
      echo "$svcs" ;;
    client-*) echo "${1#client-}" ;;
    *) echo "$1" ;;
  esac
}

# Rollback safety classification for 'update --plan'.
component_rollback_safety() { # <component name>
  case "$1" in
    synapse|mas|bridge-*) echo "warn-forward-db" ;;
    *) echo "safe" ;;
  esac
}

# Human-readable source description for a component in 'update --plan'.
component_plan_source() { # <component name>
  local comp="$1" img="" ver="" where="" b iv vv c u
  case "$comp" in
    synapse)  img="$SET_SYNAPSE_IMAGE"; ver="$SET_SYNAPSE_VERSION"; where="$(pin_file SYNAPSE_IMAGE SYNAPSE_VERSION "$SET_SYNAPSE_IMAGE")" ;;
    element)  img="$SET_ELEMENT_IMAGE"; ver="$SET_ELEMENT_VERSION"; where="$(pin_file ELEMENT_IMAGE ELEMENT_VERSION "$SET_ELEMENT_IMAGE")" ;;
    client-commet)
      ver="$SET_COMMET_VERSION"; where="$(setting_file COMMET_VERSION)"
      if [ -n "$ver" ]; then echo "pinned in ${where:-config.env}"; return 0; fi
      echo "release.json (release $RELEASE_VERSION)"; return 0 ;;
    client-*)
      c="${comp#client-}"; u="${c^^}"
      img="$(client_set_image "$c")"; ver="$(client_set_version "$c")"
      where="$(pin_file "${u}_IMAGE" "${u}_VERSION" "$img")" ;;
    postgres) img="$SET_POSTGRES_IMAGE"; where="$(setting_file POSTGRES_IMAGE)" ;;
    nginx)    img="$SET_NGINX_IMAGE"; where="$(setting_file NGINX_IMAGE)" ;;
    coturn)   img="$SET_COTURN_IMAGE"; ver="$SET_COTURN_VERSION"; where="$(pin_file COTURN_IMAGE COTURN_VERSION "$SET_COTURN_IMAGE")" ;;
    livekit)  img="$SET_LIVEKIT_IMAGE"; ver="$SET_LIVEKIT_VERSION"; where="$(pin_file LIVEKIT_IMAGE LIVEKIT_VERSION "$SET_LIVEKIT_IMAGE")" ;;
    lk-jwt)   img="$SET_LK_JWT_IMAGE"; ver="$SET_LK_JWT_VERSION"; where="$(pin_file LK_JWT_IMAGE LK_JWT_VERSION "$SET_LK_JWT_IMAGE")" ;;
    hookshot) img="$SET_WEBHOOKS_IMAGE"; ver="$SET_WEBHOOKS_VERSION"; where="$(pin_file WEBHOOKS_IMAGE WEBHOOKS_VERSION "$SET_WEBHOOKS_IMAGE")" ;;
    mas)      img="$SET_MAS_IMAGE"; ver="$SET_MAS_VERSION"; where="$(pin_file MAS_IMAGE MAS_VERSION "$SET_MAS_IMAGE")" ;;
    draupnir) img="$SET_DRAUPNIR_IMAGE"; where="$(setting_file DRAUPNIR_IMAGE)" ;;
    sygnal)   img="$SET_SYGNAL_IMAGE"; where="$(setting_file SYGNAL_IMAGE)" ;;
    ntfy)     img="$SET_NTFY_IMAGE"; where="$(setting_file NTFY_IMAGE)" ;;
    maubot)   img="$SET_MAUBOT_IMAGE"; where="$(setting_file MAUBOT_IMAGE)" ;;
    baibot)   img="$SET_AI_BOT_IMAGE"; where="$(setting_file AI_BOT_IMAGE)" ;;
    fetchery-bot) img="$SET_FETCHERY_BOT_IMAGE"; ver="$SET_FETCHERY_BOT_VERSION"; where="$(pin_file FETCHERY_BOT_IMAGE FETCHERY_BOT_VERSION "$SET_FETCHERY_BOT_IMAGE")" ;;
    music-bot)    img="$SET_MUSIC_BOT_IMAGE"; ver="$SET_MUSIC_BOT_VERSION"; where="$(pin_file MUSIC_BOT_IMAGE MUSIC_BOT_VERSION "$SET_MUSIC_BOT_IMAGE")" ;;
    valkey)   img="$SET_VALKEY_IMAGE"; where="$(setting_file VALKEY_IMAGE)" ;;
    traefik)  img="$SET_TRAEFIK_IMAGE"; where="$(setting_file TRAEFIK_IMAGE)" ;;
    tuwunel)  img="$SET_TUWUNEL_IMAGE"; where="$(setting_file TUWUNEL_IMAGE)" ;;
    continuwuity) img="$SET_CONTINUWUITY_IMAGE"; where="$(setting_file CONTINUWUITY_IMAGE)" ;;
    bridge-*)
      b="${comp#bridge-}"
      iv="$(bridge_var "$b" IMAGE)"; vv="$(bridge_var "$b" VERSION)"
      img="${!iv:-}"; ver="${!vv:-}"
      where="$(pin_file "$iv" "$vv" "$img")" ;;
  esac
  if [ -n "$img" ] || [ -n "$ver" ]; then
    echo "pinned in ${where:-config.env}"
  elif [ "$UPDATE_CHANNEL" = release ]; then
    echo "components.lock (release $(manifest_release))"
  else
    echo "UPDATE_CHANNEL=latest"
  fi
}

# Exact services stopped during a pre-update coordinated backup (mirrors
# backup_stop_writers, derived deterministically from enabled stack services).
coordinated_backup_services() {
  local out=() b w
  for w in $(synapse_worker_services); do out+=("$w"); done
  out+=("synapse")
  [ "$AUTH" != mas ] || out+=("mas")
  [ "$ENABLE_WEBHOOKS" != true ] || out+=("hookshot")
  [ "$ENABLE_DRAUPNIR" != true ] || out+=("draupnir")
  [ "$ENABLE_NTFY" != true ] || out+=("ntfy")
  [ "$ENABLE_MAUBOT" != true ] || out+=("maubot")
  [ "$ENABLE_AI_BOT" != true ] || out+=("baibot")
  [ "$ENABLE_FETCHERY_BOT" != true ] || out+=("fetchery-bot")
  [ "$ENABLE_MUSIC_BOT" != true ] || out+=("music-bot")
  for b in $BRIDGES; do out+=("bridge-$b"); done
  printf '%s\n' "${out[@]}"
}

# Format a list of strings as a JSON string array.
json_str_array() { # [item...]
  local out="" item
  for item in "$@"; do
    out+="${out:+, }$(json_str "$item")"
  done
  printf '[%s]' "$out"
}

# Read-only pre-update impact report ('eigenmatrix update --plan [--json]').
# Never modifies versions.lock, never takes a backup, never pulls images or
# restarts containers.
update_plan() {
  [ "$UPDATE_CHANNEL" != release ] || [ -f "$MANIFEST_FILE" ] || die "component manifest $MANIFEST_FILE does not exist"
  upgrade_check_eval
  CHECK_UPDATES=0; CHECK_FAILED=0; CHECK_ROWS=()
  CHECK_QUIET=1; UPDATE_NO_PULL=1
  check_all_components
  CHECK_QUIET=0; UPDATE_NO_PULL=0

  local r name cur new what upd src safety svcs s
  local affected=() coord_stops=() stopped=()
  local -A seen_aff=() seen_stop=()
  local has_forward_db=0

  mapfile -t coord_stops < <(coordinated_backup_services)

  for r in ${CHECK_ROWS[@]+"${CHECK_ROWS[@]}"}; do
    IFS=$'\t' read -r name cur new what upd <<<"$r"
    if [ "$upd" = 1 ]; then
      safety="$(component_rollback_safety "$name")"
      [ "$safety" != warn-forward-db ] || has_forward_db=1
      svcs="$(component_affected_services "$name")"
      for s in $svcs; do
        if [ -z "${seen_aff[$s]+x}" ]; then
          seen_aff[$s]=1
          affected+=("$s")
        fi
      done
    fi
  done

  local will_update=0 dt_expected=0 dt_backup_stops=0 dt_reason=""
  if [ "$CHECK_UPDATES" -gt 0 ]; then
    will_update=1
    dt_expected=1
    dt_backup_stops=1
    for s in ${coord_stops[@]+"${coord_stops[@]}"} ${affected[@]+"${affected[@]}"}; do
      if [ -z "${seen_stop[$s]+x}" ]; then
        seen_stop[$s]=1
        stopped+=("$s")
      fi
    done
    local coord_list="${coord_stops[*]-}" aff_list="${affected[*]-}"
    dt_reason="Pre-update coordinated backup stops ${coord_list// /, } before recreating ${aff_list// /, }. Pass --no-backup to skip the backup (not recommended for database-backed services)."
    if [ "$has_forward_db" = 1 ]; then
      dt_reason="$dt_reason At least one updating component has forward-only database migrations; rolling back across a migration requires restoring the pre-update backup."
    fi
  else
    dt_reason="No component updates are waiting; 'eigenmatrix update' takes no backup and restarts no services."
  fi

  # Human-readable report.
  echo "Update plan (read-only; no files, backups, images or containers are modified)"
  echo "Release compatibility: $([ "$UC_COMPATIBLE" = 1 ] && echo "compatible" || echo "INCOMPATIBLE") (status: $UC_STATUS)"
  echo
  printf "%-17s %-14s %-14s %-8s %-16s %s\n" COMPONENT CURRENT TARGET UPDATE ROLLBACK STATUS
  for r in ${CHECK_ROWS[@]+"${CHECK_ROWS[@]}"}; do
    IFS=$'\t' read -r name cur new what upd <<<"$r"
    safety="$(component_rollback_safety "$name")"
    printf "%-17s %-14s %-14s %-8s %-16s %s\n" \
      "$name" "$(printf '%s' "$cur" | cut -c1-14)" "$(printf '%s' "$new" | cut -c1-14)" \
      "$([ "$upd" = 1 ] && echo yes || echo no)" "$safety" "$what"
  done
  echo
  if [ "$will_update" = 1 ]; then
    echo "Summary: $CHECK_UPDATES component update(s) planned."
    echo "Affected services (recreated): ${affected[*]}"
    echo "Coordinated backup stops: ${coord_stops[*]}"
    echo "Downtime expected: yes (services stopped: ${stopped[*]})"
    echo "Impact: $dt_reason"
  else
    echo "Summary: 0 component updates planned (nothing would change)."
    echo "Coordinated backup stops (when updating): ${coord_stops[*]}"
    echo "Downtime expected: no"
  fi
  if [ "$UC_COMPATIBLE" = 0 ]; then
    local rem="$UC_REMEDIATION"
    warn "upgrade-check reported incompatible state ($UC_STATUS): ${rem:-run 'eigenmatrix upgrade-check' for details}"
  fi
  [ "$CHECK_FAILED" = 0 ] || warn "some components could not be checked without pulling or reaching a registry"

  if [ "$JSON_OUT" = 1 ]; then
    local items="" comp_svcs=()
    mask_load
    for r in ${CHECK_ROWS[@]+"${CHECK_ROWS[@]}"}; do
      IFS=$'\t' read -r name cur new what upd <<<"$r"
      src="$(component_plan_source "$name")"
      safety="$(component_rollback_safety "$name")"
      read -r -a comp_svcs <<<"$(component_affected_services "$name")"
      items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$name"), \"current\": $(update_check_version "$cur"), \"target\": $(update_check_version "$new"), \"update_available\": $(json_bool "$upd"), \"source\": $(json_mstr "$src"), \"affected_services\": $(json_str_array ${comp_svcs[@]+"${comp_svcs[@]}"}), \"rollback_safety\": $(json_str "$safety"), \"note\": $(json_mstr "$what")}"
    done
    json_write "{
  \"schema\": $JSON_SCHEMA,
  $(json_tool),
  \"exit_code\": 0,
  \"upgrade_compatible\": $(json_bool "$UC_COMPATIBLE"),
  \"will_update\": $(json_bool "$will_update"),
  \"updates_count\": $CHECK_UPDATES,
  \"complete\": $(json_bool "$([ "$CHECK_FAILED" = 0 ] && echo 1)"),
  \"components\": [$items
  ],
  \"affected_services\": $(json_str_array ${affected[@]+"${affected[@]}"}),
  \"coordinated_backup_stops\": $(json_str_array ${coord_stops[@]+"${coord_stops[@]}"}),
  \"downtime\": {
    \"expected\": $(json_bool "$dt_expected"),
    \"reason\": $(json_mstr "$dt_reason"),
    \"backup_stops_services\": $(json_bool "$dt_backup_stops"),
    \"services_stopped\": $(json_str_array ${stopped[@]+"${stopped[@]}"})
  }
}"
  fi
  return 0
}

# --------------------------------------------------- rollback and schema ----
#
# Synapse records in the database the oldest schema it can still be read by
# (schema_compat_version). An older Synapse refuses to start when that is
# newer than its own SCHEMA_VERSION; only a backup from before the update
# helps then. We can read both numbers, so we can tell before trying.

synapse_code_schema() { # <image>
  oneoff "$1" --network none --entrypoint python -- \
    -c 'from synapse.storage.schema import SCHEMA_VERSION; print(SCHEMA_VERSION)' 2>/dev/null | tr -d '[:space:]'
}

