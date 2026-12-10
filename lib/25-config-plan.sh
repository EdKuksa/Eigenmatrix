# shellcheck shell=bash
# ------------------------------------------------------- config commands ----
#
# 'eigenmatrix config check|show|explain': the custom files checked as 'up'
# would, the configuration as it was written, and where a key's value comes
# from. They only read (CMD_READS_ONLY: the shared lock), write nothing in
# DATA_DIR, and need the secrets open (the checks mount them, and every
# value shown is compared with them).
CONFIG_USAGE="usage: eigenmatrix config check | config plan [--diff] [--json] | config state [--json] | config show synapse|element|<bridge>|webhooks [--generated-only] | config explain synapse|element|<bridge> <key>"

# Parse a redacted settings file into _CS_KEYS, _CS_VALS and _CS_IS_REDACTED
# without executing any shell code from the file.
_CS_KEYS=()
declare -A _CS_VALS=() _CS_IS_REDACTED=()
config_state_parse_file() { # <file>
  local f="$1" line key raw val
  _CS_KEYS=(); _CS_VALS=(); _CS_IS_REDACTED=()
  [ -f "$f" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    if [[ $line =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[2]}"
      raw="${BASH_REMATCH[3]}"
      # Trim trailing CR if present
      raw="${raw%$'\r'}"
      if [ "${#raw}" -ge 2 ] && [ "${raw:0:1}" = "'" ] && [ "${raw: -1}" = "'" ]; then
        val="${raw:1:${#raw}-2}"
      elif [ "${#raw}" -ge 2 ] && [ "${raw:0:1}" = '"' ] && [ "${raw: -1}" = '"' ]; then
        val="${raw:1:${#raw}-2}"
        val="${val//\\\"/\"}"
        val="${val//\\\$/\$}"
        val="${val//\\\`/\`}"
        val="${val//\\\\/\\}"
      else
        val="$raw"
        # Strip unquoted inline comment (# preceded by whitespace)
        if [[ $val =~ ^([^#]*)[[:space:]]+# ]]; then
          val="${BASH_REMATCH[1]}"
        fi
        # Trim trailing whitespace
        val="${val%"${val##*[![:space:]]}"}"
      fi
      if [ -z "${_CS_VALS[$key]+x}" ]; then
        _CS_KEYS+=("$key")
      fi
      _CS_VALS[$key]="$val"
      if [[ $val == *"<redacted>"* ]]; then
        _CS_IS_REDACTED[$key]=1
      else
        unset '_CS_IS_REDACTED[$key]' 2>/dev/null || true
      fi
    fi
  done < <(redact_settings_file "$f")
}

config_state_json_map() {
  local out="" k
  for k in ${_CS_KEYS[@]+"${_CS_KEYS[@]}"}; do
    out+="${out:+, }$(json_str "$k"): $(json_str "${_CS_VALS[$k]}")"
  done
  printf '%s' "$out"
}

# 'eigenmatrix config state [--json]': read-only redacted configuration and
# initialisation snapshot. Works even when config.env does not exist yet.
cmd_config_state() {
  local want_json=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) want_json=1 ;;
      -h|--help|help) echo "usage: eigenmatrix config state [--json]"; return 0 ;;
      *) die "usage: eigenmatrix config state [--json]" ;;
    esac
    shift
  done

  local cfg_exists=0 int_exists=0 data_exists=0 init_ok=0 sec_enc=0 sec_locked=0
  if [ -L "$CONFIG_FILE" ] || { [ -e "$CONFIG_FILE" ] && [ ! -f "$CONFIG_FILE" ]; }; then
    die "refusing $CONFIG_FILE: must be a regular file, not a symbolic link or special file"
  fi
  if [ -L "$INTEGRATIONS_FILE" ] || { [ -e "$INTEGRATIONS_FILE" ] && [ ! -f "$INTEGRATIONS_FILE" ]; }; then
    die "refusing $INTEGRATIONS_FILE: must be a regular file, not a symbolic link or special file"
  fi
  [ ! -f "$CONFIG_FILE" ] || cfg_exists=1
  [ ! -f "$INTEGRATIONS_FILE" ] || int_exists=1

  local cfg_map="" int_map="" red_j="" k
  declare -A seen_red=()
  local red_list=()

  # Parse config.env (redacted)
  local dd_raw="" sd_raw="" bd_raw="" cp_raw=""
  if [ "$cfg_exists" = 1 ]; then
    config_state_parse_file "$CONFIG_FILE"
    cfg_map="$(config_state_json_map)"
    for k in ${_CS_KEYS[@]+"${_CS_KEYS[@]}"}; do
      if [ -n "${_CS_IS_REDACTED[$k]:-}" ] && [ -z "${seen_red[$k]:-}" ]; then
        seen_red[$k]=1; red_list+=("$k")
      fi
    done
    dd_raw="${_CS_VALS[DATA_DIR]:-}"
    sd_raw="${_CS_VALS[SECRETS_DIR]:-}"
    bd_raw="${_CS_VALS[BACKUP_DIR]:-}"
    cp_raw="${_CS_VALS[COMPOSE_PROJECT]:-}"
  fi

  # Parse integrations.env (redacted)
  if [ "$int_exists" = 1 ]; then
    config_state_parse_file "$INTEGRATIONS_FILE"
    int_map="$(config_state_json_map)"
    for k in ${_CS_KEYS[@]+"${_CS_KEYS[@]}"}; do
      if [ -n "${_CS_IS_REDACTED[$k]:-}" ] && [ -z "${seen_red[$k]:-}" ]; then
        seen_red[$k]=1; red_list+=("$k")
      fi
    done
  fi

  # Resolve DATA_DIR, SECRETS_DIR, BACKUP_DIR, COMPOSE_PROJECT for read-only state checks
  local dd="${dd_raw:-${SETTING_DEFAULT[DATA_DIR]}}"
  [[ $dd != *"<redacted>"* ]] || dd="${SETTING_DEFAULT[DATA_DIR]}"
  case "$dd" in /*) ;; *) dd="$SELF_DIR/${dd#./}" ;; esac
  dd="${dd%"${dd##*[!/]}"}"
  [ -n "$dd" ] || dd="$SELF_DIR/data"
  [ ! -d "$dd" ] || data_exists=1

  local sd="${sd_raw:-$dd/secrets}"
  [[ $sd != *"<redacted>"* ]] || sd="$dd/secrets"
  case "$sd" in /*) ;; *) sd="$SELF_DIR/${sd#./}" ;; esac
  sd="${sd%"${sd##*[!/]}"}"
  [ -n "$sd" ] || sd="$dd/secrets"

  local bd="${bd_raw:-${SETTING_DEFAULT[BACKUP_DIR]}}"
  [[ $bd != *"<redacted>"* ]] || bd="${SETTING_DEFAULT[BACKUP_DIR]}"
  case "$bd" in /*) ;; *) bd="$SELF_DIR/${bd#./}" ;; esac
  bd="${bd%"${bd##*[!/]}"}"
  [ -n "$bd" ] || bd="$SELF_DIR/backups"

  local cp="${cp_raw:-${SETTING_DEFAULT[COMPOSE_PROJECT]}}"
  [[ $cp != *"<redacted>"* ]] || cp="${SETTING_DEFAULT[COMPOSE_PROJECT]}"

  DATA_DIR="$dd"
  COMPOSE_PROJECT="$cp"
  SECRETS_HOME="$sd"
  SECRETS_STORE="$sd.age"
  COMPOSE_FILE="$dd/compose.yaml"
  SECRETS_DIR="$sd"
  store_id_path
  if store_on; then
    sec_enc=1
    if store_locked; then sec_locked=1; fi
  fi
  if [ -f "$sd/signing.key" ] \
     || { [ "$sec_enc" = 1 ] && [ -f "$COMPOSE_FILE" ]; } \
     || { [ "$sec_enc" = 1 ] && [ "$sec_locked" = 0 ] && [ -f "$SECRETS_RUNTIME/signing.key" ]; }; then
    init_ok=1
  fi

  # Read available last-good* rollback snapshots from the active secrets dir
  local rb_j="" active_sd="" gen gen_when
  if [ "$sec_enc" = 0 ]; then
    active_sd="$sd"
  elif [ "$sec_locked" = 0 ]; then
    active_sd="$SECRETS_RUNTIME"
  fi
  if [ -n "$active_sd" ] && [ -d "$active_sd" ] && [ ! -L "$active_sd" ]; then
    for gen in last-good last-good.1 last-good.2; do
      if [ -d "$active_sd/$gen" ] && [ ! -L "$active_sd/$gen" ]; then
        gen_when=""
        if [ -f "$active_sd/$gen/when" ] && [ ! -L "$active_sd/$gen/when" ]; then
          gen_when="$(head -n 1 "$active_sd/$gen/when" 2>/dev/null | tr -d '\r\n' || true)"
        fi
        rb_j+="${rb_j:+, }{\"name\": $(json_str "$gen"), \"when\": $(json_str "$gen_when")}"
      fi
    done
  fi

  local hs_raw="${_CS_VALS[HOMESERVER]:-}"
  local hs_eff="${hs_raw:-synapse}"
  case "$hs_eff" in synapse|tuwunel|continuwuity) ;; *) hs_eff="synapse" ;; esac
  local hs_stamped="" hs_locked=0
  if [ -f "$dd/.eigenmatrix-homeserver" ] && [ ! -L "$dd/.eigenmatrix-homeserver" ]; then
    hs_stamped="$(sed -n 's/^HOMESERVER=//p' "$dd/.eigenmatrix-homeserver" | head -n 1)"
  elif [ -f "$sd/signing.key" ] || [ -f "$dd/synapse/homeserver.yaml" ]; then
    hs_stamped="synapse"
  elif [ -d "$dd/homeserver/db" ] && [ -f "$dd/homeserver/config.toml" ]; then
    if grep -qi 'continuwuity' "$dd/homeserver/config.toml" 2>/dev/null; then hs_stamped="continuwuity"; else hs_stamped="tuwunel"; fi
  fi
  [ -z "$hs_stamped" ] || { hs_locked=1; init_ok=1; }
  local is_unraid=0 det_uid=991 det_gid=991
  if [ -f /etc/unraid-version ]; then
    is_unraid=1; det_uid=99; det_gid=100
  elif [ "$(id -u)" != 0 ]; then
    det_uid="$(id -u)"; det_gid="$(id -g)"
  elif [ -n "${SUDO_UID:-}" ] && [ "$SUDO_UID" != 0 ]; then
    det_uid="$SUDO_UID"; det_gid="${SUDO_GID:-$SUDO_UID}"
  fi
  local caps_json; caps_json="$(hs_capabilities_json "$hs_eff")"

  for k in ${red_list[@]+"${red_list[@]}"}; do
    red_j+="${red_j:+, }$(json_str "$k")"
  done

  if [ "$want_json" = 1 ]; then
    json_write "{
  \"schema\": $JSON_SCHEMA,
  $(json_tool),
  \"ok\": true,
  \"exit_code\": 0,
  \"config_file\": $(json_str "$CONFIG_FILE"),
  \"integrations_file\": $(json_str "$INTEGRATIONS_FILE"),
  \"config_exists\": $(json_bool "$cfg_exists"),
  \"integrations_exists\": $(json_bool "$int_exists"),
  \"data_dir\": $(json_str "$dd"),
  \"data_exists\": $(json_bool "$data_exists"),
  \"backup_dir\": $(json_str "$bd"),
  \"initialised\": $(json_bool "$init_ok"),
  \"homeserver\": $(json_str "$hs_eff"),
  \"homeserver_locked\": $(json_bool "$hs_locked"),
  \"homeserver_stamped\": $(json_str "$hs_stamped"),
  \"is_unraid\": $(json_bool "$is_unraid"),
  \"detected_run_uid\": $det_uid,
  \"detected_run_gid\": $det_gid,
  \"capabilities\": $caps_json,
  \"secrets_encrypted\": $(json_bool "$sec_enc"),
  \"secrets_locked\": $(json_bool "$sec_locked"),
  \"rollback_gens\": [$rb_j],
  \"redacted_keys\": [$red_j],
  \"config_values\": {$cfg_map},
  \"integrations_values\": {$int_map}
}"
  else
    printf 'config_file         %s (%s)\n' "$CONFIG_FILE" "$([ "$cfg_exists" = 1 ] && echo exists || echo missing)"
    printf 'integrations_file   %s (%s)\n' "$INTEGRATIONS_FILE" "$([ "$int_exists" = 1 ] && echo exists || echo missing)"
    printf 'data_dir            %s (%s)\n' "$dd" "$([ "$data_exists" = 1 ] && echo exists || echo missing)"
    printf 'initialised         %s\n' "$([ "$init_ok" = 1 ] && echo yes || echo no)"
    printf 'secrets_encrypted   %s\n' "$([ "$sec_enc" = 1 ] && echo yes || echo no)"
    printf 'secrets_locked      %s\n' "$([ "$sec_locked" = 1 ] && echo yes || echo no)"
  fi
}
cmd_config() {
  local sub="${1:-}" generated=0 plan_diff=0 plan_json=0 a args=()
  [ $# -eq 0 ] || shift
  if [ "$sub" = show ]; then
    for a in "$@"; do if [ "$a" = --generated-only ]; then generated=1; else args+=("$a"); fi; done
    set -- ${args[@]+"${args[@]}"}
  elif [ "$sub" = plan ]; then
    for a in "$@"; do
      case "$a" in
        --diff) plan_diff=1 ;;
        --json) plan_json=1 ;;
        *) die "$CONFIG_USAGE" ;;
      esac
    done
    config_plan_entry "$plan_diff" "$plan_json"
    return 0
  fi
  case "$sub" in
    -h|--help|help) echo "$CONFIG_USAGE"; return 0 ;;
    check) [ $# -eq 0 ] || die "$CONFIG_USAGE" ;;
    show) [ $# -eq 1 ] || die "$CONFIG_USAGE" ;;
    explain) [ $# -eq 2 ] || die "$CONFIG_USAGE" ;;
    *) die "$CONFIG_USAGE" ;;
  esac
  case "$sub" in
    show|explain)
      case "$1" in
        synapse) ! hs_is_rust || die "HOMESERVER=$HOMESERVER does not use Synapse; use 'eigenmatrix config show homeserver' (or 'config show $HOMESERVER')" ;;
        homeserver|tuwunel|continuwuity)
          [ "$sub" = show ] || die "config explain is only supported for HOMESERVER=synapse (on $HOMESERVER, inspect rendered TOML with 'eigenmatrix config show homeserver')"
          if [ "$1" != homeserver ] && [ "$1" != "$HOMESERVER" ]; then
            die "HOMESERVER is $HOMESERVER (not $1); use 'eigenmatrix config show homeserver'"
          fi ;;
        element) [ "$ENABLE_ELEMENT" = true ] || die "the web client is not run (ENABLE_ELEMENT=false): it has no configuration" ;;
        webhooks) [ "$sub" = show ] || die "config explain is not supported for webhooks"
                  [ "$ENABLE_WEBHOOKS" = true ] || die "webhooks are not run (ENABLE_WEBHOOKS=false): matrix-hookshot has no configuration" ;;
        *) case " $KNOWN_BRIDGES " in *" $1 "*) ;; *) die "$CONFIG_USAGE (a bridge is one of: $KNOWN_BRIDGES)" ;; esac
           case " $BRIDGES " in *" $1 "*) ;; *) die "bridge '$1' is not switched on (BRIDGE_${1^^} is not true): it has no configuration" ;; esac ;;
      esac ;;
  esac
  check_tools
  config_init
  # With the secrets locked: check needs them (Synapse's check reads the
  # files its configuration names, and every value is compared with them),
  # and so does explain (its answer is what 'up' gives, which refuses a
  # custom file holding one of them; the homeserver's configuration lists
  # the registrations in the secrets folder). show does not: it hides what
  # it can, and says what it could not compare.
  if store_locked; then
    case "$sub" in
      check) die "config check needs the secrets: Synapse's own check reads the files its configuration names, and the custom files are compared with every secret value. $(store_locked_message)" ;;
      explain) die "config explain needs the secrets: its answer is what 'up' would make, which compares the custom file with every secret value$([ "$1" != synapse ] || echo ", and the homeserver's configuration lists the registrations in the secrets folder"). $(store_locked_message)" ;;
    esac
  fi
  case "$sub" in
    check) config_check ;;
    show) config_show "$1" "$generated" ;;
    explain) config_explain "$1" "$2" ;;
  esac
}

# What the config commands start from, reading only: an install that is
# set up (by up), DATA_DIR looked at as every command does, the secrets as
# they are (kept encrypted: open, or locked), never one made (a part
# switched on since the last up lacks its secrets until up makes them), and
# the Synapse in use (recorded, or pinned), never looked up.
config_init() {
  [ -f "$COMPOSE_FILE" ] && initialised || die "not set up yet; run 'eigenmatrix up' first"
  secure_data_dir
  if ! store_locked; then
    ! store_on || runtime_current
    load_secrets
    load_secret_settings
    derive_turn
  fi
  if hs_is_synapse; then
    [ -n "$SET_SYNAPSE_IMAGE$SET_SYNAPSE_VERSION" ] || [ -n "$(lock_get synapse)" ] \
      || die "the Synapse to check with is not recorded yet (versions.lock); run 'eigenmatrix up' first"
    SYNAPSE_IMAGE="$(resolve_image synapse matrixdotorg/synapse latest "$SET_SYNAPSE_IMAGE" "$SET_SYNAPSE_VERSION")"
  fi
}

# --------------------------------------------------------------- config plan ----
#
# 'eigenmatrix config plan [--diff] [--json]' and 'eigenmatrix up --plan
# [--diff] [--json]': render into a private temporary shadow directory
# (PLAN_SHADOW), compare the planned compose file and rendered files against
# the running stack and live files without modifying DATA_DIR, SECRETS_DIR,
# versions.lock or any container/network, and report exact per-service actions
# (unchanged, restarts, updates, creates, removes), live-served file changes,
# network subnet changes, and (with --diff) redacted unified diffs.

# Floating repository:tag reference for an unpinned, unrecorded component key.
plan_floating_ref() { # <lock key>
  case "$1" in
    synapse)  echo "matrixdotorg/synapse:latest" ;;
    tuwunel)  echo "$TUWUNEL_REPO:latest" ;;
    continuwuity) echo "$CONTINUWUITY_REPO:latest" ;;
    traefik)  echo "$TRAEFIK_REPO:v3" ;;
    valkey)   echo "$VALKEY_REPO:8-alpine" ;;
    element)  echo "vectorim/element-web:latest" ;;
    client-*) echo "$(client_repo "${1#client-}"):latest" ;;
    postgres) echo "postgres:$POSTGRES_MAJOR-alpine" ;;
    nginx)    echo "nginx:1-alpine" ;;
    coturn)   echo "ghcr.io/coturn/coturn:latest" ;;
    livekit)  echo "livekit/livekit-server:latest" ;;
    lk-jwt)   echo "ghcr.io/element-hq/lk-jwt-service:latest" ;;
    hookshot) echo "$HOOKSHOT_REPO:latest" ;;
    mas)      echo "$MAS_REPO:latest" ;;
    bridge-*) echo "$(bridge_repo "${1#bridge-}"):latest" ;;
  esac
}

# Record components that 'up' would need to look up (unpinned, not in
# versions.lock, and not resolved from components.lock under release channel).
plan_record_image_lookups() {
  local key
  for key in $(enabled_keys); do
    key_pinned "$key" && continue
    if [ "$key" != postgres ] || [ "$PLAN_POSTGRES_MAJOR_SKIP" != 1 ]; then
      [ -z "$(lock_get "$key")" ] || continue
    fi
    if [ "$UPDATE_CHANNEL" = release ] && [ -n "$(manifest_get "$key")" ]; then
      continue
    fi
    PLAN_IMAGE_LOOKUPS[$key]="$(plan_floating_ref "$key")"
  done
}

# Read-only auth check matching auth_check() refusals without writing auth.state
# or oidc.issuer, and never calling db_server_up.
plan_auth_check() {
  local mode n=""
  mode="$(auth_state_get mode)"
  if [ "$AUTH" != mas ]; then
    [ "$mode" != mas ] || die "AUTH=$AUTH is set, but this server signs in through the Matrix Authentication Service (AUTH=mas, since $(auth_state_get since)).
  Its accounts, passwords, sessions and links to the sign-in provider are there, not in Synapse: switching back
  would lock everyone out, and eigenmatrix has no way to move them back. Set AUTH=mas in $CONFIG_FILE again.
  To return to the server as it was before the switch, restore a backup taken before it (docs/backups.md);
  nothing was changed."
    return 0
  fi
  [ "$mode" != mas ] || return 0
  if initialised; then
    [ -z "$(auth_state_get migrated)" ] || return 0
    if [ "$DATABASE" = bundled ]; then
      if db_ready; then
        n="$(synapse_account_count 2>/dev/null || true)"
      else
        warn "the bundled database is not running; account migration for AUTH=mas will be checked when 'eigenmatrix up' runs"
        return 0
      fi
    else
      local pgimg="${PG_TOOLS_IMAGE:-$POSTGRES_IMAGE}"
      if [ -n "$pgimg" ] && docker image inspect "$pgimg" >/dev/null 2>&1; then
        n="$(synapse_account_count 2>/dev/null || true)"
      else
        warn "the external database cannot be queried without a local PostgreSQL image; account migration for AUTH=mas will be checked when 'eigenmatrix up' runs"
        return 0
      fi
    fi
    if ! [[ $n =~ ^[0-9]+$ ]]; then
      warn "could not query the homeserver's database $DB_NAME during plan; account migration for AUTH=mas will be checked when 'eigenmatrix up' runs"
      return 0
    fi
    [ "$n" = 0 ] || die "AUTH=mas is set, but this server has $n account(s) in Synapse's own database, which the sign-in service does not know yet.
  Switching now would leave them unable to sign in. They have to be moved to the sign-in service first,
  with their passwords, sessions and devices, by eigenmatrix, which then switches AUTH itself:
      eigenmatrix mas check        what the move would do, changing nothing
      eigenmatrix mas migrate      the move (a backup first; see docs/authentication.md)
  Nothing was changed: the server runs on as it is, on Synapse's own sign-in. To keep it that way
  for now, set AUTH=synapse in $CONFIG_FILE again."
  fi
}

# Populate ephemeral placeholder secrets into PLAN_SHADOW/secrets ONLY for
# newly enabled optional services whose secrets do not exist yet, recording
# them in PLAN_NEW_SECRETS and PLAN_SHADOW_SECRETS so live SECRETS_DIR is never
# touched.
plan_shadow_secret() { # <service> <VAR_NAME> [value]
  local svc="$1" name="$2" f val
  f="$(secret_file "$name")"
  [ ! -f "$f" ] || return 0
  val="${3:-plan-placeholder-${name,,}-$(rand)}"
  PLAN_SHADOW_SECRETS+=("$val")
  PLAN_NEW_SECRETS[$svc]="${PLAN_NEW_SECRETS[$svc]:+${PLAN_NEW_SECRETS[$svc]} }${f##*/}"
  printf '%s\n' "$val" | write_file "$f"
  printf -v "$name" '%s' "$val"
}

plan_prepare_secrets() {
  local b bf val
  if [ "$ENABLE_COTURN" = true ]; then
    plan_shadow_secret coturn COTURN_SHARED_SECRET
    derive_turn
  fi
  if [ "$ENABLE_CALLS" = true ]; then
    plan_shadow_secret livekit LIVEKIT_API_KEY "lk$(openssl rand -hex 8)"
    plan_shadow_secret livekit LIVEKIT_API_SECRET
    plan_shadow_secret lk-jwt CALLS_AS_TOKEN
    plan_shadow_secret lk-jwt CALLS_HS_TOKEN
  fi
  if [ "$ENABLE_WEBHOOKS" = true ]; then
    plan_shadow_secret hookshot WEBHOOKS_AS_TOKEN
    plan_shadow_secret hookshot WEBHOOKS_HS_TOKEN
  fi
  if [ "$ENABLE_MAUBOT" = true ]; then
    plan_shadow_secret maubot MAUBOT_DB_PASSWORD
    plan_shadow_secret maubot MAUBOT_ADMIN_PASSWORD
    plan_shadow_secret maubot MAUBOT_SHARED_SECRET
    plan_shadow_secret maubot MAUBOT_UNSHARED_SECRET
  fi
  if [ "$ENABLE_AI_BOT" = true ]; then
    plan_shadow_secret baibot BAIBOT_BOT_PASSWORD
    plan_shadow_secret baibot BAIBOT_SESSION_KEY "$(openssl rand -hex 32)"
    plan_shadow_secret baibot BAIBOT_CONFIG_KEY "$(openssl rand -hex 32)"
    plan_shadow_secret baibot BAIBOT_RECOVERY_PASSPHRASE
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ]; then
    plan_shadow_secret fetchery-bot FETCHERY_BOT_SECRET_KEY "$(openssl rand -hex 32)"
    plan_shadow_secret fetchery-bot FETCHERY_BOT_WEBHOOK_SECRET "$(openssl rand -hex 32)"
  fi
  if redis_managed; then
    plan_shadow_secret valkey VALKEY_PASSWORD
  fi
  if synapse_workers_enabled; then
    plan_shadow_secret synapse SYNAPSE_WORKER_SECRET
  fi
  if hs_is_synapse && [ "$AUTH" != mas ]; then
    plan_shadow_secret synapse EIGENMATRIX_AS_TOKEN
    plan_shadow_secret synapse EIGENMATRIX_HS_TOKEN
  fi
  if [ "$BRIDGE_DOUBLE_PUPPET" = true ]; then
    local dp_any=0
    for b in $BRIDGES; do ! double_puppet_for "$b" || dp_any=1; done
    if [ "$dp_any" = 1 ]; then
      plan_shadow_secret synapse DOUBLE_PUPPET_AS_TOKEN
      plan_shadow_secret synapse DOUBLE_PUPPET_HS_TOKEN
    fi
  fi
  for b in $BRIDGES; do
    bridge_uses_db "$b" || continue
    bf="$SECRETS_DIR/bridges/$b.db_password"
    if [ ! -f "$bf" ]; then
      val="plan-placeholder-bridge-${b}-$(rand)"
      PLAN_SHADOW_SECRETS+=("$val")
      PLAN_NEW_SECRETS["bridge-$b"]="${PLAN_NEW_SECRETS["bridge-$b"]:+${PLAN_NEW_SECRETS["bridge-$b"]} }bridges/$b.db_password"
      printf '%s\n' "$val" | write_file "$bf"
    fi
  done
  render_secret_files
  render_valkey_conf
}

# Read-only bridge preparation in shadow: detect config/registration changes,
# newly enabled bridges, and disabled bridges, updating shadow appservices/
# and planned ENABLED_BRIDGES.
declare -A PLAN_BRIDGE_CFG=() PLAN_BRIDGE_REG=() PLAN_BRIDGE_NEW=() PLAN_BRIDGE_ORPHAN=()
plan_prepare_bridges() {
  local b bf brc names live_b img
  PLAN_BRIDGE_CFG=(); PLAN_BRIDGE_REG=(); PLAN_BRIDGE_NEW=(); PLAN_BRIDGE_ORPHAN=()
  names="$(custom_bridge_files)" || exit
  # Check form of custom files for disabled bridges (same as custom_check_image).
  for b in $names; do
    case " $BRIDGES " in
      *" $b "*) ;;
      *) custom_read "bridges/$b.yaml" && custom_merge "bridge:$b" "" "$SYNAPSE_IMAGE" form "" ;;
    esac
  done
  # Live enabled bridges that are now disabled: mark their appservice removed.
  enabled_bridges
  for live_b in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do
    case " $BRIDGES " in
      *" $live_b "*) ;;
      *) plan_rm "$SECRETS_DIR/appservices/$live_b.yaml" ;;
    esac
  done
  # Planned ENABLED_BRIDGES: every bridge in BRIDGES (minus refused folders),
  # sorted to match bridge_folders() / enabled_bridges() order in compose.yaml.
  ENABLED_BRIDGES=()
  for b in $([ -z "$BRIDGES" ] || printf '%s\n' $BRIDGES | sort -u); do
    for bf in config.yaml registration.yaml registration.yaml.disabled; do
      brc=0; SVC_SOFT=1 svc_io test "$(bridge_dir "$b")/$bf" || brc=$?
      [ "$brc" != 3 ] || { BRIDGE_TROUBLE[$b]="$SVC_REFUSAL"; break; }
    done
    if [ -n "${BRIDGE_TROUBLE[$b]-}" ]; then
      warn "bridge '$b' is left out: ${BRIDGE_TROUBLE[$b]}. 'eigenmatrix up' refuses to go on until it is put right"
      continue
    fi
    ENABLED_BRIDGES+=("$b")
    img="$(bridge_image "$b")"
    if bridge_reg_file "$b"; then
      if bridge_is_mautrix "$b"; then
        install_file "$(bridge_dir "$b")/$BRIDGE_REG" "$SECRETS_DIR/appservices/$b.yaml"
        if [ -n "$img" ] && docker image inspect "$img" >/dev/null 2>&1; then
          bridge_build "$b" plan
          [ "$STAGED" != 1 ] || PLAN_BRIDGE_CFG[$b]=1
          if [ "$REG_STAGED" = 1 ]; then
            PLAN_BRIDGE_REG[$b]=1
            printf '\n# eigenmatrix-plan: registration changed (%s)\n' "${REG_KEYS# }" >> "$(plan_target "$SECRETS_DIR/appservices/$b.yaml")"
            if [ -n "$REG_ORPHANING" ]; then
              PLAN_BRIDGE_ORPHAN[$b]="$REG_ORPHANING"
              warn "bridge '$b': its config gives a different registration that leaves things behind:$(bridge_orphaning_note "$REG_ORPHANING")
  'eigenmatrix up' will refuse unless run with --reregister $b"
            fi
          fi
        elif custom_read "bridges/$b.yaml"; then
          warn "image of bridge '$b' ($img) is not pulled locally yet; checking custom/bridges/$b.yaml form only"
          custom_merge "bridge:$b" "" "$SYNAPSE_IMAGE" form ""
        fi
      else
        local _old_reg="" _new_reg="" _old_cfg="" _new_cfg="" _cfg_name=""
        svc_read "$(bridge_dir "$b")/$BRIDGE_REG" _old_reg 2>/dev/null || true
        case "$b" in
          irc)
            render_bridge_irc "$BRIDGE_REG" "$(reg_field "$_old_reg" as_token)" "$(reg_field "$_old_reg" hs_token)" ;;
          steam)
            _cfg_name=config.yaml
            svc_read "$(bridge_dir steam)/config.yaml" _old_cfg 2>/dev/null || true
            render_bridge_steam_registration "$BRIDGE_REG" "$(reg_field "$_old_reg" as_token)" "$(reg_field "$_old_reg" hs_token)" "$(reg_field "$_old_reg" sender_localpart)" ;;
          email)
            _cfg_name=.env
            svc_read "$(bridge_dir email)/.env" _old_cfg 2>/dev/null || true
            render_bridge_email "$BRIDGE_REG" "$(reg_field "$_old_reg" as_token)" "$(reg_field "$_old_reg" hs_token)" ;;
        esac
        _new_reg="$(cat "$(plan_target "$(bridge_dir "$b")/$BRIDGE_REG")" 2>/dev/null && echo . || true)"; _new_reg="${_new_reg%.}"
        printf '%s' "$_new_reg" | write_file "$SECRETS_DIR/appservices/$b.yaml"
        [ "$_old_reg" = "$_new_reg" ] || PLAN_BRIDGE_REG[$b]=1
        if [ -n "$_cfg_name" ]; then
          _new_cfg="$(cat "$(plan_target "$(bridge_dir "$b")/$_cfg_name")" 2>/dev/null && echo . || true)"; _new_cfg="${_new_cfg%.}"
          [ "$_old_cfg" = "$_new_cfg" ] || PLAN_BRIDGE_CFG[$b]=1
        fi
      fi
    else
      PLAN_BRIDGE_NEW[$b]=1
      PLAN_NEW_SECRETS["bridge-$b"]="${PLAN_NEW_SECRETS["bridge-$b"]:+${PLAN_NEW_SECRETS["bridge-$b"]} }registration.yaml"
      if bridge_is_mautrix "$b"; then
        if [ -n "$img" ] && docker image inspect "$img" >/dev/null 2>&1; then
          bridge_build "$b" check
        elif custom_read "bridges/$b.yaml"; then
          warn "image of bridge '$b' ($img) is not pulled locally yet; checking custom/bridges/$b.yaml form only"
          custom_merge "bridge:$b" "" "$SYNAPSE_IMAGE" form ""
        fi
      fi
      # Placeholder registration in shadow so synapse_registrations() includes
      # it and predicts synapse restart.
      write_file "$SECRETS_DIR/appservices/$b.yaml" <<EOF
# eigenmatrix-plan: placeholder registration for newly enabled bridge '$b'
id: $b
as_token: "plan-placeholder-as-token"
hs_token: "plan-placeholder-hs-token"
sender_localpart: _${b}bot
url: "http://bridge-$b:29300"
namespaces:
  users:
    - exclusive: true
      regex: "^@${b}_.*:${MATRIX_SERVER_NAME//./\\.}\$"
  aliases: []
  rooms: []
EOF
    fi
  done
  PLAN_BRIDGES_SET=1
}

# Read live file content into stdout (using svc_read for service-writable
# folders). Returns 1 if the live file does not exist.
plan_read_live() { # <live path>
  local p="$1" content
  if svc_split "$p"; then
    SVC_SOFT=1 svc_read "$p" content || return 1
    printf '%s' "$content"
    return 0
  fi
  [ -f "$p" ] && [ ! -L "$p" ] || return 1
  cat -- "$p"
}

# Read planned (shadow or fallback live) file content into stdout.
# Returns 1 if removed or missing.
plan_read_planned() { # <live path>
  local p="$1" sf
  [ -z "${PLAN_REMOVED[$p]:-}" ] || return 1
  sf="$(plan_target "$p")"
  if [ -f "$sf" ]; then
    cat -- "$sf"
    return 0
  fi
  plan_read_live "$p"
}

# Check whether a file differs between live and planned: prints
# "added", "changed", "removed" or nothing (exit 1 when identical).
plan_file_status() { # <live path>
  local p="$1" has_live=0 has_plan=0 lf="$PLAN_SHADOW/.cmp-live" pf="$PLAN_SHADOW/.cmp-plan"
  if plan_read_live "$p" > "$lf"; then has_live=1; else rm -f "$lf"; fi
  if plan_read_planned "$p" > "$pf"; then has_plan=1; else rm -f "$pf"; fi
  if [ "$has_live" = 0 ] && [ "$has_plan" = 0 ]; then return 1
  elif [ "$has_live" = 0 ] && [ "$has_plan" = 1 ]; then echo added; return 0
  elif [ "$has_live" = 1 ] && [ "$has_plan" = 0 ]; then echo removed; return 0
  elif cmp -s "$lf" "$pf"; then return 1
  else echo changed; return 0; fi
}

# Compare per-service top-level Compose sections (logging, ports, environment,
# volumes, networks, command, extra_hosts, resource limits, secrets, user, etc.)
# between live compose.yaml and shadow compose.yaml.
plan_compose_section_diffs() { # <service> <live compose> <shadow compose>
  local svc="$1" live_f="$2" shad_f="$3"
  [ -f "$live_f" ] && [ -f "$shad_f" ] || return 0
  awk -v svc="$svc" '
    function rec(side, k, v) {
      if (k == "" || k == "image" || k == "labels") return
      if (k == "mem_limit" || k == "cpus" || k == "pids_limit" || k == "mem_reservation" || k == "ulimits") k = "resource limits"
      else if (k == "entrypoint") k = "command"
      else if (k == "network_mode") k = "networks"
      if (side == 1) a[k] = a[k] v "\n"
      else b[k] = b[k] v "\n"
      seen[k] = 1
    }
    FNR == 1 { side++; in_services = 0; in_svc = 0; cur = "" }
    /^services:/ { in_services = 1; next }
    /^[^ #]/ { in_services = 0; in_svc = 0; cur = ""; next }
    !in_services { next }
    /^  [a-zA-Z0-9_-]+:/ {
      s = $1; sub(/:$/, "", s)
      in_svc = (s == svc)
      cur = ""
      next
    }
    !in_svc { next }
    /^    [a-zA-Z0-9_-]+:/ {
      cur = $1; sub(/:$/, "", cur)
      rec(side, cur, $0)
      next
    }
    /^      / { rec(side, cur, $0); next }
    END {
      n = split("logging|ports|environment|volumes|networks|command|extra_hosts|resource limits|user|depends_on|healthcheck|restart|tmpfs|read_only|cap_add|cap_drop|security_opt|secrets", keys, "|")
      for (i = 1; i <= n; i++) {
        k = keys[i]
        if (seen[k] && a[k] != b[k]) print k
      }
    }
  ' "$live_f" "$shad_f"
}

# Collect human-readable reasons why service <svc> would restart or update.
plan_service_reasons() { # <service> <network_change: 0|1> <live compose> <shadow compose>
  local svc="$1" net_chg="$2" live_c="$3" shad_c="$4"
  local f rel st any_sec=0 r b
  local -a reasons=()
  local -A seen_r=()
  add_r() {
    [ -n "$1" ] && [ -z "${seen_r[$1]:-}" ] || return 0
    seen_r[$1]=1
    reasons+=("$1")
  }
  [ "$net_chg" != 1 ] || add_r "NETWORK_SUBNET"
  case "$svc" in
    synapse)
      for f in "$DATA_DIR/synapse/homeserver.yaml" "$DATA_DIR/synapse/$SYNAPSE_LOG_CONFIG" \
               "$(synapse_log_filter_file)" "$(extra_ca_bundle synapse)" "$(extra_ca_bundle database)" \
               "$(extra_ca_bundle redis_ca)" "$(extra_ca_bundle redis_client)"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done
      # Check synapse secrets & all registrations (live union planned).
      local sname sf all_regs
      for f in "$SECRETS_DIR/signing.key" "$(secret_file REGISTRATION_SHARED_SECRET)" \
               "$(secret_file MACAROON_SECRET_KEY)" "$(secret_file FORM_SECRET)" \
               "$SECRETS_DIR/synapse.pgpass" "$SECRETS_DIR/turn_shared_secret" \
               "$(secret_file MAS_SHARED_SECRET)" "$(secret_file OIDC_CLIENT_SECRET)" \
               "$SECRETS_DIR/synapse_email.yaml" \
               "$(secret_file VALKEY_PASSWORD)" "$(secret_file SYNAPSE_WORKER_SECRET)" \
               "$(secret_file REDIS_PASSWORD)" "$(secret_file REDIS_TLS_CLIENT_KEY)"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done
      all_regs="$({
        for f in "$SECRETS_DIR"/appservices/*.yaml; do [ ! -e "$f" ] || echo "$f"; done
        for f in "$PLAN_SHADOW/secrets"/appservices/*.yaml; do [ ! -e "$f" ] || echo "$SECRETS_DIR/appservices/${f##*/}"; done
      } | LC_ALL=C sort -u)"
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "appservices/${f##*/}"; any_sec=1; }
      done <<<"$all_regs" ;;
    tuwunel|continuwuity)
      for f in "$DATA_DIR/homeserver/config.toml" "$(extra_ca_bundle synapse)"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done
      for f in "$(secret_file HOMESERVER_REGISTRATION_TOKEN)" "$SECRETS_DIR/turn_shared_secret"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done ;;
    traefik)
      for f in "$DATA_DIR/proxy/traefik/traefik.yml" "$DATA_DIR/proxy/traefik/dynamic.yml"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done
      st="$(plan_file_status "$(secret_file PROXY_ACME_DNS_ENV)" || true)"
      [ -z "$st" ] || { add_r "proxy_acme_dns_env"; any_sec=1; } ;;
    element)
      st="$(plan_file_status "$DATA_DIR/element/config.json" || true)"
      [ -z "$st" ] || add_r "element/config.json" ;;
    hydrogen|cinny|sable|schildichat|fluffychat|commet|wizardchat)
      st="$(plan_file_status "$DATA_DIR/clients/$svc/config.json" || true)"
      [ -z "$st" ] || add_r "clients/$svc/config.json"
      if client_uses_nginx "$svc"; then
        st="$(plan_file_status "$DATA_DIR/clients/$svc/default.conf" || true)"
        [ -z "$st" ] || add_r "clients/$svc/default.conf"
      fi ;;
    wellknown)
      st="$(plan_file_status "$DATA_DIR/wellknown/default.conf" || true)"
      [ -z "$st" ] || add_r "wellknown/default.conf" ;;
    edge)
      for f in "$DATA_DIR/edge/edge.conf" "$DATA_DIR/edge/start.sh"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done
      for f in "$SECRETS_DIR/proxy_tls.crt" "$SECRETS_DIR/proxy_tls.key" "$SECRETS_DIR/proxy_tls_ca.crt"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done ;;
    mas)
      for f in "$DATA_DIR/mas/config.yaml" "$(extra_ca_bundle mas)" "$(extra_ca_bundle database)"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done
      while read -r _ f; do
        [ -n "$f" ] || continue
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done < <(mas_secrets) ;;
    coturn)
      for f in "$DATA_DIR/coturn/turnserver.conf" "$DATA_DIR/coturn/run.sh"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done
      st="$(plan_file_status "$SECRETS_DIR/turn_shared_secret" || true)"
      [ -z "$st" ] || { add_r "turn_shared_secret"; any_sec=1; } ;;
    livekit)
      st="$(plan_file_status "$DATA_DIR/calls/livekit.yaml" || true)"
      [ -z "$st" ] || add_r "calls/livekit.yaml"
      st="$(plan_file_status "$SECRETS_DIR/livekit_keys.yaml" || true)"
      [ -z "$st" ] || { add_r "livekit_keys.yaml"; any_sec=1; } ;;
    lk-jwt)
      for f in "$SECRETS_DIR/livekit_keys.yaml" "$SECRETS_DIR/appservices/$CALLS_REGISTRATION"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done ;;
    rtc-proxy)
      st="$(plan_file_status "$DATA_DIR/calls/rtc-proxy.conf" || true)"
      [ -z "$st" ] || add_r "calls/rtc-proxy.conf" ;;
    hookshot)
      st="$(plan_file_status "$(webhooks_config_file)" || true)"
      [ -z "$st" ] || add_r "$(webhooks_has_native && echo hookshot_config.yml || echo hookshot/config.yml)"
      for f in "$SECRETS_DIR/appservices/$WEBHOOKS_REGISTRATION" "$SECRETS_DIR/hookshot_passkey.pem" $([ "$WEBHOOKS_GITHUB" != true ] || echo "$SECRETS_DIR/hookshot_github.pem"); do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done ;;
    draupnir)
      for f in "$SECRETS_DIR/draupnir_config.yaml" "$SECRETS_DIR/draupnir_access_token"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done ;;
    sygnal)
      for f in "$SECRETS_DIR/sygnal_config.yaml" "$SECRETS_DIR/sygnal_vapid.pem"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done
      if [ -d "$SECRETS_DIR/sygnal" ] && [ ! -L "$SECRETS_DIR/sygnal" ]; then
        for f in "$SECRETS_DIR/sygnal"/*; do
          [ -f "$f" ] && [ ! -L "$f" ] || continue
          st="$(plan_file_status "$f" || true)"
          [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
        done
      fi ;;
    ntfy)
      st="$(plan_file_status "$DATA_DIR/ntfy/server.yml" || true)"
      [ -z "$st" ] || add_r "ntfy/server.yml" ;;
    maubot)
      for f in "$SECRETS_DIR/maubot_config.yaml"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done
      for f in "$(extra_ca_bundle database)" "$(extra_ca_bundle synapse)"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done ;;
    baibot)
      st="$(plan_file_status "$SECRETS_DIR/baibot_config.yaml" || true)"
      [ -z "$st" ] || { add_r "baibot_config.yaml"; any_sec=1; } ;;
    fetchery-bot)
      local _fb_files=("$SECRETS_DIR/fetchery_bot_access_token" "$SECRETS_DIR/fetchery_bot_secret_key" "$SECRETS_DIR/fetchery_bot_webhook_secret")
      ! fetchery_guest_token_present || _fb_files+=("$SECRETS_DIR/fetchery_guest_token")
      for f in "${_fb_files[@]}"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done ;;
    music-bot)
      st="$(plan_file_status "$SECRETS_DIR/musicbot_config.toml" || true)"
      [ -z "$st" ] || { add_r "musicbot_config.toml"; any_sec=1; } ;;
    valkey)
      for f in "$SECRETS_DIR/valkey.conf" "$(secret_file VALKEY_PASSWORD)"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done ;;
    synapse-worker-*|synapse-client-*|synapse-federation-reader-*|synapse-federation-sender|synapse-federation-sender-*|synapse-event-persister-*|synapse-media-worker|synapse-appservice-worker|synapse-background-worker)
      local wn; wn="$(synapse_worker_name "$svc")"
      for f in "$DATA_DIR/workers/$wn.yaml" "$DATA_DIR/synapse/homeserver.yaml" "$DATA_DIR/synapse/$SYNAPSE_LOG_CONFIG" \
               "$(extra_ca_bundle synapse)" "$(extra_ca_bundle database)" \
               "$(extra_ca_bundle redis_ca)" "$(extra_ca_bundle redis_client)" "$(synapse_log_filter_file)"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done
      while read -r _ f; do
        [ -n "$f" ] || continue
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || { add_r "${f#"$SECRETS_DIR"/}"; any_sec=1; }
      done < <(synapse_secrets) ;;
    bridge-*)
      b="${svc#bridge-}"
      [ -z "${PLAN_BRIDGE_CFG[$b]:-}" ] || add_r "bridge config"
      [ -z "${PLAN_BRIDGE_REG[$b]:-}" ] || add_r "bridge registration"
      for f in "$(extra_ca_bundle database)" "$(extra_ca_bundle synapse)"; do
        st="$(plan_file_status "$f" || true)"
        [ -z "$st" ] || add_r "${f#"$DATA_DIR"/}"
      done ;;
  esac
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    if [ "$r" = secrets ] && [ "$any_sec" = 1 ]; then continue; fi
    add_r "$r"
  done < <(plan_compose_section_diffs "$svc" "$live_c" "$shad_c")
  for r in ${reasons[@]+"${reasons[@]}"}; do printf '%s\n' "$r"; done
}

# Strict secret redaction on a rendered config file for 'config plan --diff'.
# Masks YAML/JSON secret keys, URL credentials, inline key=value secret lines,
# every value from secret_values(), and any ephemeral shadow secret values.
plan_redact_text() { # <rel path> (stdin -> stdout)
  local rel="$1" t v
  case "$rel" in
    synapse/homeserver.yaml|"synapse/$SYNAPSE_LOG_CONFIG"|workers/*.yaml|mas/config.yaml|calls/livekit.yaml|hookshot/config.yml|ntfy/server.yml)
      t="$(config_mask yaml | sed -E 's#://[^/@[:space:]]+@#://<redacted>@#g' | secret_mask; echo .)" ;;
    element/config.json|clients/*/config.json)
      t="$(config_mask json | sed -E 's#://[^/@[:space:]]+@#://<redacted>@#g' | secret_mask; echo .)" ;;
    *)
      t="$(sed -E \
        -e 's#://[^/@[:space:]]+@#://<redacted>@#g' \
        -e 's/^([[:space:]]*(static-auth-secret|password|secret|token|api[_-]?key|client[_-]?secret|smtp_pass)[[:space:]]*[:=][[:space:]]*).*/\1<redacted>/I' \
        -e 's/([Bb]earer|[Bb]asic)[[:space:]]+[A-Za-z0-9._~+/=-]{8,}/\1 <redacted>/g' \
        | secret_mask; echo .)" ;;
  esac
  t="${t%.}"
  for v in ${PLAN_SHADOW_SECRETS[@]+"${PLAN_SHADOW_SECRETS[@]}"}; do
    [ ${#v} -lt 8 ] || t="${t//"$v"/[a secret]}"
  done
  printf '%s' "$t"
}

# Unified redacted diff for a single rendered file under DATA_DIR.
# Prints nothing and returns 1 if identical. Fails closed on diff error.
plan_file_diff() { # <rel path> <status: added|changed|removed>
  local rel="$1" st="$2" p="$DATA_DIR/$1" d="" rc=0
  local rf_cur="$PLAN_SHADOW/.diff-cur" rf_new="$PLAN_SHADOW/.diff-new"
  case "$rel" in
    element/custom/*|ca/*.pem)
      printf -- '--- current/%s\n+++ planned/%s\n(%s: binary or certificate file, diff omitted)\n' "$rel" "$rel" "$st"
      return 0 ;;
  esac
  if [ "$st" = added ]; then
    : > "$rf_cur"
    plan_read_planned "$p" | plan_redact_text "$rel" > "$rf_new" || { printf -- '--- /dev/null\n+++ planned/%s\n(could not redact planned file)\n' "$rel"; return 0; }
    d="$(diff -u -L "/dev/null" -L "planned/$rel" "$rf_cur" "$rf_new" 2>/dev/null)" || rc=$?
  elif [ "$st" = removed ]; then
    plan_read_live "$p" | plan_redact_text "$rel" > "$rf_cur" || { printf -- '--- current/%s\n+++ /dev/null\n(could not redact current file)\n' "$rel"; return 0; }
    : > "$rf_new"
    d="$(diff -u -L "current/$rel" -L "/dev/null" "$rf_cur" "$rf_new" 2>/dev/null)" || rc=$?
  else
    plan_read_live "$p" | plan_redact_text "$rel" > "$rf_cur" || { printf -- '--- current/%s\n+++ planned/%s\n(could not redact current file)\n' "$rel" "$rel"; return 0; }
    plan_read_planned "$p" | plan_redact_text "$rel" > "$rf_new" || { printf -- '--- current/%s\n+++ planned/%s\n(could not redact planned file)\n' "$rel" "$rel"; return 0; }
    d="$(diff -u -L "current/$rel" -L "planned/$rel" "$rf_cur" "$rf_new" 2>/dev/null)" || rc=$?
  fi
  case "$rc" in
    0) printf -- '--- current/%s\n+++ planned/%s\n(differs only in redacted values)\n' "$rel" "$rel" ;;
    1) printf '%s\n' "$d" ;;
    *) printf -- '--- current/%s\n+++ planned/%s\n(could not compute redacted diff)\n' "$rel" "$rel" ;;
  esac
  return 0
}

# Main entry point for both 'eigenmatrix config plan' and 'eigenmatrix up --plan'.
config_plan_entry() { # <diff: 0|1> <json: 0|1>
  local want_diff="${1:-0}" want_json="${2:-0}"
  check_tools
  check_run_ids
  if [ ! -f "$COMPOSE_FILE" ] || ! initialised; then
    die "first run: not initialized yet; nothing to plan (run 'eigenmatrix init' or 'eigenmatrix up' first)"
  fi
  if store_locked; then
    die "config plan needs the secrets: it checks custom files against every secret value and computes the service digests as 'up' does. $(store_locked_message)"
  fi
  secure_data_dir
  ! store_on || runtime_current
  load_secrets
  load_secret_settings
  derive_turn

  # Core secrets must already exist on an initialized server; refuse cleanly
  # rather than inventing a server identity.
  local req_s
  if hs_is_synapse; then
    for req_s in REGISTRATION_SHARED_SECRET MACAROON_SECRET_KEY FORM_SECRET DIGEST_KEY SYNAPSE_DB_PASSWORD; do
      [ -f "$(secret_file "$req_s")" ] || die "first run: required secret ${req_s,,} has not been generated yet; run 'eigenmatrix init' or 'eigenmatrix up' first"
    done
    [ -f "$SECRETS_DIR/signing.key" ] || die "first run: server signing key has not been generated yet; run 'eigenmatrix init' or 'eigenmatrix up' first"
  elif [ "$REGISTRATION" = invite ]; then
    [ -f "$(secret_file HOMESERVER_REGISTRATION_TOKEN)" ] || die "first run: required secret homeserver_registration_token has not been generated yet; run 'eigenmatrix init' or 'eigenmatrix up' first"
  fi
  if [ "$DATABASE" = bundled ] && postgres_needed && [ ! -f "$(secret_file POSTGRES_PASSWORD)" ]; then
    die "first run: required secret postgres_password has not been generated yet; run 'eigenmatrix init' or 'eigenmatrix up' first"
  fi

  # Set up private 0700 in-memory shadow directory, cleaned unconditionally on EXIT/INT/TERM/HUP.
  plan_shadow_create
  PLAN_SHADOW_PID=$BASHPID
  RESOLVE_DRY=1
  trap plan_cleanup EXIT
  if [ "$JSON_OUT" = 1 ]; then
    trap 'JSON_WHY="stopped by a signal (INT)"; exit 130' INT
    trap 'JSON_WHY="stopped by a signal (TERM)"; exit 143' TERM
    trap 'JSON_WHY="stopped by a signal (HUP)"; exit 129' HUP
  else
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
  fi
  mkdir -p "$PLAN_SHADOW/data" "$PLAN_SHADOW/secrets" "$PLAN_SHADOW/secrets/appservices"
  PLAN_REMOVED=(); PLAN_NEW_SECRETS=(); PLAN_IMAGE_LOOKUPS=(); PLAN_SHADOW_SECRETS=()
  PLAN_BRIDGES_SET=0; BRIDGE_TROUBLE=()

  # Pre-flight validation (matching prepare / prepare_checks, non-mutating).
  check_proxy_network
  check_redis_network
  check_fetchery_network
  check_music_bot_media_network
  check_proxy_container
  check_network_subnet
  resolve_versions
  plan_record_image_lookups
  check_synapse_version
  check_mas_version
  oidc_secret_check
  webhooks_secret_check
  ecosystem_secret_check
  redis_secret_check
  email_password_check
  extra_ca_expiry_check
  plan_auth_check

  # Check stack network subnet renewal (read-only).
  local net_change=0 net_have="" net_name
  net_name="$(stack_net)"
  if net_have="$(docker network inspect -f "{{index .Labels \"$STACK_NET_LABEL\"}}" "$net_name" 2>/dev/null)"; then
    if [ "$net_have" != "$NETWORK_SUBNET" ]; then
      net_change=1
      # Check for foreign containers on the network (same refusal as stack_net_renew check).
      local cid cname cproj others="" from_sub to_sub
      while read -r cid cname; do
        [ -n "$cid" ] || continue
        cproj="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$cid" 2>/dev/null || true)"
        [ "$cproj" = "$COMPOSE_PROJECT" ] || others="$others $cname"
      done < <(docker network inspect -f '{{range $id, $c := .Containers}}{{$id}} {{$c.Name}}{{"\n"}}{{end}}' "$net_name" 2>/dev/null || true)
      if [ -n "$others" ]; then
        from_sub="$({ docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' "$net_name" 2>/dev/null || true; } | words)"
        to_sub="${NETWORK_SUBNET:-a range Docker chooses}"
        die "the stack's network $net_name is on ${from_sub:-another range} and is to be made anew on $to_sub (NETWORK_SUBNET), but containers that are not this stack's are on it:$others. Docker removes a network only when nothing is on it: take them off it (docker network disconnect $net_name <container>) and run this again; nothing was started or stopped"
      fi
    fi
  fi

  # Shadow render: secrets, bridges, all services, and compose.yaml.
  plan_prepare_secrets
  plan_prepare_bridges
  render_webhooks
  render_mas
  render_draupnir
  render_sygnal
  render_ntfy
  render_maubot
  render_baibot
  render_fetchery_bot
  render_music_bot
  render_internal_registration
  render_double_puppet
  render_calls
  render_synapse
  render_synapse_workers
  render_rust_homeserver
  render_element
  render_clients
  render_wellknown
  render_coturn
  render_edge
  render_traefik
  render_ca_bundles
  render_valkey_conf
  render_compose

  local shad_compose="$PLAN_SHADOW/data/compose.yaml"
  # Parse planned services (order, image, eigenmatrix.config label, eigenmatrix.secrets label).
  local -a PLAN_SVCS=()
  local -A PLAN_IMG=() PLAN_CFG_LABEL=() PLAN_SEC_LABEL=() PLAN_HASH=()
  local s k v
  while IFS=$'\t' read -r s k v; do
    [ -n "$s" ] || continue
    case "$k" in
      svc) PLAN_SVCS+=("$s") ;;
      img) PLAN_IMG[$s]="$v" ;;
      cfg) PLAN_CFG_LABEL[$s]="$v" ;;
      sec) PLAN_SEC_LABEL[$s]="$v" ;;
    esac
  done < <(awk '
    /^services:/ { in_s = 1; next }
    /^[^ #]/ { in_s = 0; next }
    !in_s { next }
    /^  [a-zA-Z0-9_-]+:/ {
      svc = $1; sub(/:$/, "", svc)
      printf "%s\tsvc\t1\n", svc
      next
    }
    /^    image: / {
      val = $0; sub(/^    image: */, "", val); gsub(/^["\047]|["\047]$/, "", val)
      printf "%s\timg\t%s\n", svc, val
      next
    }
    /^      eigenmatrix\.config: / {
      val = $0; sub(/^      eigenmatrix\.config: */, "", val); gsub(/^["\047]|["\047]$/, "", val)
      printf "%s\tcfg\t%s\n", svc, val
      next
    }
    /^      eigenmatrix\.secrets: / {
      val = $0; sub(/^      eigenmatrix\.secrets: */, "", val); gsub(/^["\047]|["\047]$/, "", val)
      printf "%s\tsec\t%s\n", svc, val
      next
    }
  ' "$shad_compose")

  # Compute exact Docker Compose config-hash for every planned service.
  local h
  while read -r s h; do
    [ -n "$s" ] || continue
    PLAN_HASH[$s]="$h"
  done < <(docker compose -p "$COMPOSE_PROJECT" --project-directory "$DATA_DIR" -f "$shad_compose" config --hash '*' 2>/dev/null)

  # Inspect all existing containers belonging to COMPOSE_PROJECT.
  local -A CUR_STATE=() CUR_IMG=() CUR_HASH=() CUR_CFG_LABEL=() CUR_SEC_LABEL=()
  local -a CUR_SVCS=()
  local cids line cs cst cimg chash ccfg csec
  cids="$(docker ps -aq --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" 2>/dev/null || true)"
  if [ -n "$cids" ]; then
    local tpl='{{index .Config.Labels "com.docker.compose.service"}}|{{.State.Status}}|{{.Config.Image}}|{{index .Config.Labels "com.docker.compose.config-hash"}}|{{index .Config.Labels "eigenmatrix.config"}}|{{index .Config.Labels "eigenmatrix.secrets"}}'
    # shellcheck disable=SC2086
    while IFS='|' read -r cs cst cimg chash ccfg csec; do
      [ -n "$cs" ] || continue
      CUR_SVCS+=("$cs")
      CUR_STATE[$cs]="$cst"
      CUR_IMG[$cs]="$cimg"
      CUR_HASH[$cs]="$chash"
      CUR_CFG_LABEL[$cs]="$ccfg"
      CUR_SEC_LABEL[$cs]="$csec"
    done < <(docker inspect -f "$tpl" $cids 2>/dev/null || true)
  fi

  # Classify every planned service and every removed orphan service.
  local -a ALL_SVCS=()
  local -A SVC_ACTION=() SVC_OLD_IMG=() SVC_NEW_IMG=() SVC_REASONS=() PLAN_SEEN=()
  local changes=0 img_chg hash_chg br_chg reasons_nl r b

  for s in ${PLAN_SVCS[@]+"${PLAN_SVCS[@]}"}; do
    ALL_SVCS+=("$s")
    PLAN_SEEN[$s]=1
    if [ -z "${CUR_STATE[$s]:-}" ]; then
      SVC_ACTION[$s]=creates
      SVC_OLD_IMG[$s]=""
      SVC_NEW_IMG[$s]="${PLAN_IMG[$s]:-}"
      SVC_REASONS[$s]=""
      changes=1
      continue
    fi
    SVC_OLD_IMG[$s]="${CUR_IMG[$s]:-}"
    SVC_NEW_IMG[$s]="${PLAN_IMG[$s]:-}"
    img_chg=0; [ "${CUR_IMG[$s]:-}" = "${PLAN_IMG[$s]:-}" ] || img_chg=1
    hash_chg=0
    if [ -n "${PLAN_HASH[$s]:-}" ] && [ -n "${CUR_HASH[$s]:-}" ]; then
      [ "${CUR_HASH[$s]}" = "${PLAN_HASH[$s]}" ] || hash_chg=1
    elif [ "${CUR_CFG_LABEL[$s]:-}" != "${PLAN_CFG_LABEL[$s]:-}" ] || [ "${CUR_SEC_LABEL[$s]:-}" != "${PLAN_SEC_LABEL[$s]:-}" ]; then
      hash_chg=1
    fi
    br_chg=0
    case "$s" in
      bridge-*)
        b="${s#bridge-}"
        [ -z "${PLAN_BRIDGE_CFG[$b]:-}" ] && [ -z "${PLAN_BRIDGE_REG[$b]:-}" ] || br_chg=1 ;;
    esac
    if [ "$img_chg" = 0 ] && [ "$hash_chg" = 0 ] && [ "$br_chg" = 0 ] && [ "$net_change" = 0 ] && [ "${CUR_STATE[$s]}" = running ]; then
      SVC_ACTION[$s]=unchanged
      SVC_REASONS[$s]=""
      continue
    fi
    changes=1
    reasons_nl=""
    if [ "$img_chg" = 1 ]; then
      SVC_ACTION[$s]=updates
      reasons_nl="image"
    else
      SVC_ACTION[$s]=restarts
    fi
    while IFS= read -r r; do
      [ -n "$r" ] || continue
      reasons_nl="${reasons_nl:+$reasons_nl$'\n'}$r"
    done < <(plan_service_reasons "$s" "$net_change" "$COMPOSE_FILE" "$shad_compose")
    if [ "${CUR_STATE[$s]}" != running ]; then
      reasons_nl="${reasons_nl:+$reasons_nl$'\n'}container is ${CUR_STATE[$s]}"
    fi
    if [ -z "$reasons_nl" ]; then
      if [ "${CUR_CFG_LABEL[$s]:-}" != "${PLAN_CFG_LABEL[$s]:-}" ]; then
        reasons_nl="configuration updated since container started"
      elif [ "${CUR_SEC_LABEL[$s]:-}" != "${PLAN_SEC_LABEL[$s]:-}" ]; then
        reasons_nl="SECRETS_DIR"
      else
        reasons_nl="compose.yaml"
      fi
    fi
    SVC_REASONS[$s]="$reasons_nl"
  done

  # Removed (orphan) services currently present in COMPOSE_PROJECT.
  local rem_list
  rem_list="$(for s in ${CUR_SVCS[@]+"${CUR_SVCS[@]}"}; do [ -n "${PLAN_SEEN[$s]:-}" ] || echo "$s"; done | LC_ALL=C sort -u)"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    ALL_SVCS+=("$s")
    SVC_ACTION[$s]=removes
    SVC_OLD_IMG[$s]="${CUR_IMG[$s]:-}"
    SVC_NEW_IMG[$s]=""
    SVC_REASONS[$s]="service disabled"
    changes=1
  done <<<"$rem_list"

  # Track all rendered files under DATA_DIR (including live-served files).
  local -a FILE_PATHS=() FILE_STATUSES=() FILE_LIVE=()
  local tracked=(
    "compose.yaml"
    "synapse/homeserver.yaml"
    "synapse/$SYNAPSE_LOG_CONFIG"
    "synapse-filter/eigenmatrix_logfilter.py"
    "homeserver/config.toml"
    "proxy/traefik/traefik.yml"
    "proxy/traefik/dynamic.yml"
    "element/config.json"
    "clients/hydrogen/config.json"
    "clients/cinny/config.json"
    "clients/cinny/default.conf"
    "clients/sable/config.json"
    "clients/schildichat/config.json"
    "clients/schildichat/default.conf"
    "clients/fluffychat/config.json"
    "clients/commet/config.json"
    "clients/commet/default.conf"
    "clients/wizardchat/config.json"
    "clients/wizardchat/default.conf"
    "wellknown/default.conf"
    "wellknown/html/.well-known/matrix/server"
    "wellknown/html/.well-known/matrix/client"
    "coturn/turnserver.conf"
    "coturn/run.sh"
    "calls/livekit.yaml"
    "calls/rtc-proxy.conf"
    "hookshot/config.yml"
    "mas/config.yaml"
    "edge/edge.conf"
    "edge/start.sh"
    "ca/database.pem"
    "ca/synapse.pem"
    "ca/mas.pem"
    "ca/redis_ca.pem"
    "ca/redis_client.pem"
  )
  local rel st live_flag
  for rel in "${tracked[@]}"; do
    st="$(plan_file_status "$DATA_DIR/$rel" || true)"
    [ -n "$st" ] || continue
    live_flag=0
    case "$rel" in wellknown/html/.well-known/matrix/*) live_flag=1 ;; esac
    FILE_PATHS+=("$rel"); FILE_STATUSES+=("$st"); FILE_LIVE+=("$live_flag")
    changes=1
  done
  local wf all_workers
  all_workers="$({
    for wf in "$DATA_DIR"/workers/*.yaml; do [ -e "$wf" ] || [ -L "$wf" ] || continue; echo "workers/${wf##*/}"; done
    for wf in "$PLAN_SHADOW/data"/workers/*.yaml; do [ -e "$wf" ] || [ -L "$wf" ] || continue; echo "workers/${wf##*/}"; done
  } | LC_ALL=C sort -u)"
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    st="$(plan_file_status "$DATA_DIR/$rel" || true)"
    [ -n "$st" ] || continue
    FILE_PATHS+=("$rel"); FILE_STATUSES+=("$st"); FILE_LIVE+=(0)
    changes=1
  done <<<"$all_workers"

  # Live-served Element custom assets (custom/element-assets -> DATA_DIR/element/custom).
  if [ "$ENABLE_ELEMENT" = true ]; then
    local af an ld="$DATA_DIR/element/custom"
    if [ -d "$CUSTOM_ASSETS" ]; then
      for af in "$CUSTOM_ASSETS"/*; do
        [ -f "$af" ] && [ ! -L "$af" ] || continue
        an="${af##*/}"
        if [ ! -f "$ld/$an" ]; then
          FILE_PATHS+=("element/custom/$an"); FILE_STATUSES+=("added"); FILE_LIVE+=(1); changes=1
        elif ! cmp -s -- "$af" "$ld/$an"; then
          FILE_PATHS+=("element/custom/$an"); FILE_STATUSES+=("changed"); FILE_LIVE+=(1); changes=1
        fi
      done
    fi
    if [ -d "$ld" ]; then
      for af in "$ld"/* "$ld"/.[!.]*; do
        [ -e "$af" ] || [ -L "$af" ] || continue
        an="${af##*/}"
        if [ ! -f "$CUSTOM_ASSETS/$an" ]; then
          FILE_PATHS+=("element/custom/$an"); FILE_STATUSES+=("removed"); FILE_LIVE+=(1); changes=1
        fi
      done
    fi
  fi

  # Emit JSON or human-readable output.
  if [ "$want_json" = 1 ]; then
    local svcs_j="" files_j="" sec_j="" look_j="" diffs_j="" i rs_j act old_j new_j dtext
    mask_load
    for s in ${ALL_SVCS[@]+"${ALL_SVCS[@]}"}; do
      act="${SVC_ACTION[$s]}"
      rs_j=""
      while IFS= read -r r; do
        [ -n "$r" ] || continue
        rs_j+="${rs_j:+, }$(json_mstr "$r")"
      done <<<"${SVC_REASONS[$s]}"
      old_j="$( [ -n "${SVC_OLD_IMG[$s]}" ] && json_mstr "${SVC_OLD_IMG[$s]}" || echo null )"
      new_j="$( [ -n "${SVC_NEW_IMG[$s]}" ] && json_mstr "${SVC_NEW_IMG[$s]}" || echo null )"
      svcs_j+="${svcs_j:+, }{\"name\": $(json_str "$s"), \"action\": $(json_str "$act"), \"reasons\": [$rs_j], \"old_image\": $old_j, \"new_image\": $new_j}"
    done
    if [ ${#FILE_PATHS[@]} -gt 0 ]; then
      for i in "${!FILE_PATHS[@]}"; do
        files_j+="${files_j:+, }{\"path\": $(json_mstr "${FILE_PATHS[i]}"), \"status\": $(json_str "${FILE_STATUSES[i]}"), \"live_served\": $(json_bool "${FILE_LIVE[i]}")}"
      done
    fi
    if [ ${#PLAN_NEW_SECRETS[@]} -gt 0 ]; then
      while IFS= read -r s; do
        [ -n "$s" ] || continue
        sec_j+="${sec_j:+, }$(json_str "$s")"
      done < <(printf '%s\n' "${!PLAN_NEW_SECRETS[@]}" | LC_ALL=C sort)
    fi
    if [ ${#PLAN_IMAGE_LOOKUPS[@]} -gt 0 ]; then
      while IFS= read -r k; do
        [ -n "$k" ] || continue
        look_j+="${look_j:+, }{\"component\": $(json_str "$k"), \"reference\": $(json_mstr "${PLAN_IMAGE_LOOKUPS[$k]}")}"
      done < <(printf '%s\n' "${!PLAN_IMAGE_LOOKUPS[@]}" | LC_ALL=C sort)
    fi
    local diff_member=""
    if [ "$want_diff" = 1 ]; then
      if [ ${#FILE_PATHS[@]} -gt 0 ]; then
        for i in "${!FILE_PATHS[@]}"; do
          dtext="$(plan_file_diff "${FILE_PATHS[i]}" "${FILE_STATUSES[i]}" || true)"
          diffs_j+="${diffs_j:+, }{\"path\": $(json_mstr "${FILE_PATHS[i]}"), \"status\": $(json_str "${FILE_STATUSES[i]}"), \"diff\": $(json_mstr "$dtext")}"
        done
      fi
      diff_member=", \"diffs\": [$diffs_j]"
    fi
    json_write "{\"schema\": $JSON_SCHEMA, $(json_tool), \"ok\": true, \"exit_code\": 0, \"changes\": $(json_bool "$changes"), \"network_change\": $(json_bool "$net_change"), \"services\": [$svcs_j], \"files\": [$files_j], \"secrets_to_generate\": [$sec_j], \"image_lookups\": [$look_j]$diff_member}"
  else
    if [ "$changes" = 0 ]; then
      info "plan for $MATRIX_SERVER_NAME (no changes: the running stack already matches your configuration)"
    else
      info "plan for $MATRIX_SERVER_NAME (changes would be applied by 'eigenmatrix up')"
    fi
    local act rcsv detail
    for s in ${ALL_SVCS[@]+"${ALL_SVCS[@]}"}; do
      act="${SVC_ACTION[$s]}"
      rcsv="$(printf '%s\n' "${SVC_REASONS[$s]}" | sed '/^$/d' | paste -sd ',' - | sed 's/,/, /g')"
      case "$act" in
        unchanged) detail="" ;;
        creates)   detail="(${SVC_NEW_IMG[$s]})" ;;
        removes)   detail="(${SVC_OLD_IMG[$s]})" ;;
        updates)
          local ov nv
          ov="$(show_version "${SVC_OLD_IMG[$s]}")"
          nv="$(show_version "${SVC_NEW_IMG[$s]}")"
          if [ "$ov" = "$nv" ]; then ov="${SVC_OLD_IMG[$s]}"; nv="${SVC_NEW_IMG[$s]}"; fi
          detail="($ov -> $nv${rcsv:+; $rcsv})" ;;
        restarts)  detail="${rcsv:+($rcsv)}" ;;
      esac
      printf '  %-18s %-10s %s\n' "$s" "$act" "$detail"
    done
    if [ "$net_change" = 1 ]; then
      printf '\n  network: stack network %s would be recreated for NETWORK_SUBNET=%s (every container on it restarts)\n' \
        "$net_name" "${NETWORK_SUBNET:-auto}"
    fi
    local has_live=0 i
    if [ ${#FILE_PATHS[@]} -gt 0 ]; then
      for i in "${!FILE_PATHS[@]}"; do [ "${FILE_LIVE[i]}" != 1 ] || has_live=1; done
    fi
    if [ "$has_live" = 1 ]; then
      echo
      echo "  live-served files (take effect without restarting containers):"
      for i in "${!FILE_PATHS[@]}"; do
        [ "${FILE_LIVE[i]}" != 1 ] || printf '    %-10s %s\n' "${FILE_STATUSES[i]}" "${FILE_PATHS[i]}"
      done
    fi
    if [ ${#PLAN_NEW_SECRETS[@]} -gt 0 ]; then
      echo
      echo "  secrets that 'eigenmatrix up' would generate:"
      while IFS= read -r s; do
        [ -n "$s" ] || continue
        printf '    %-18s %s\n' "$s" "${PLAN_NEW_SECRETS[$s]}"
      done < <(printf '%s\n' "${!PLAN_NEW_SECRETS[@]}" | LC_ALL=C sort)
    fi
    if [ ${#PLAN_IMAGE_LOOKUPS[@]} -gt 0 ]; then
      echo
      echo "  images that 'eigenmatrix up' would look up:"
      while IFS= read -r k; do
        [ -n "$k" ] || continue
        printf '    %-18s would look up %s\n' "$k" "${PLAN_IMAGE_LOOKUPS[$k]}"
      done < <(printf '%s\n' "${!PLAN_IMAGE_LOOKUPS[@]}" | LC_ALL=C sort)
    fi
    if [ "$want_diff" = 1 ]; then
      echo
      if [ ${#FILE_PATHS[@]} -eq 0 ]; then
        echo "  (no configuration file differences)"
      else
        for i in "${!FILE_PATHS[@]}"; do
          plan_file_diff "${FILE_PATHS[i]}" "${FILE_STATUSES[i]}"
          echo
        done
      fi
    fi
    if [ "$changes" = 1 ]; then
      echo
      info "no files or containers were changed; run 'eigenmatrix up' to apply"
    fi
  fi

  # Clean up shadow directory explicitly before returning (EXIT trap is also active).
  RESOLVE_DRY=0
  rm -rf -- "$PLAN_SHADOW" 2>/dev/null || true
  PLAN_SHADOW=""
  if [ "$JSON_OUT" = 0 ]; then
    trap - EXIT INT TERM HUP
  fi
  return 0
}

# The custom files merged and checked as 'up' would (custom_check_image,
# Synapse's own check included, never from a record of an earlier check),
# with the images in use, writing nothing. A refusal ends it (exit 1);
# warnings are said.
config_check() {
  local rel f any=0 n
  if hs_is_rust; then
    custom_tree || { info "there is no custom/ ($CUSTOM_DIR): nothing more to check"; return 0; }
    if [ -f "$CUSTOM_DIR/homeserver.toml" ]; then
      any=1
      [ ! -L "$CUSTOM_DIR/homeserver.toml" ] || die "refusing $CUSTOM_DIR/homeserver.toml: it is a symbolic link"
      [ -r "$CUSTOM_DIR/homeserver.toml" ] || die "cannot read $CUSTOM_DIR/homeserver.toml"
      local sv_tmp; sv_tmp="$(mktemp)"
      secret_values 2>/dev/null > "$sv_tmp" || true
      if [ -s "$sv_tmp" ] && grep -qF -f "$sv_tmp" "$CUSTOM_DIR/homeserver.toml" 2>/dev/null; then
        rm -f "$sv_tmp"
        die "custom/homeserver.toml appears to contain a secret value from SECRETS_DIR; keep secrets in SECRETS_DIR instead"
      fi
      rm -f "$sv_tmp"
      info "custom/homeserver.toml is readable and free of known secrets; 'eigenmatrix up' applies it to $HOMESERVER"
    fi
    [ "$any" = 1 ] || info "custom/ holds no $HOMESERVER custom file (custom/homeserver.toml): nothing to check"
    return 0
  fi
  # (Without custom/ too: ELEMENT_LOGO, say, names a file of it.)
  CUSTOM_FORCE=1 custom_check_image "$SYNAPSE_IMAGE" ""
  custom_tree || { info "there is no custom/ ($CUSTOM_DIR): nothing more to check"; return 0; }
  for rel in custom/synapse.yaml custom/element.json; do
    f="$CUSTOM_DIR/${rel#custom/}"
    [ -f "$f" ] || continue
    any=1
    if [ "$rel" = custom/element.json ] && [ "$ENABLE_ELEMENT" != true ]; then continue; fi
    custom_state "$([ "$rel" = custom/synapse.yaml ] && echo synapse || echo element)"
    info "$rel can be used$([ "$rel" != custom/synapse.yaml ] || echo ": Synapse $(show_version "$SYNAPSE_IMAGE") accepts the result")$([ "$CS_STATE" = applied ] && echo " (in effect)" || echo "; 'eigenmatrix up' applies it")"
  done
  local _c
  for _c in $EXTRA_CLIENTS; do
    rel="custom/$_c.json"
    f="$CUSTOM_DIR/$_c.json"
    [ -f "$f" ] || continue
    any=1
    if ! client_enabled "$_c"; then
      info "$rel is not used (ENABLE_${_c^^} is not true); its form was checked"
      continue
    fi
    custom_state "client:$_c"
    info "$rel can be used$([ "$CS_STATE" = applied ] && echo " (in effect)" || echo "; 'eigenmatrix up' applies it")"
  done
  if [ -d "$CUSTOM_ASSETS" ] && [ "$ENABLE_ELEMENT" = true ]; then
    any=1; n="$(element_asset_names | grep -c . || true)"
    info "custom/element-assets can be served ($n file(s))$(custom_assets_same && echo " (as they are)" || echo "; 'eigenmatrix up' applies it")"
  fi
  # A bridge's: built as 'up' builds it, its image's own reading included
  # (bridge_build), for a bridge that is switched on; for its form alone
  # (custom_check_image, above) for one that is not.
  local b names
  names="$(custom_bridge_files)" || exit
  for b in $names; do
    any=1; rel="custom/bridges/$b.yaml"
    case " $BRIDGES " in
      *" $b "*)
        # (A bridge whose folder holds what eigenmatrix refuses is left out,
        # named, as doctor does: 'up' refuses it.)
        local bf brc=0
        for bf in config.yaml registration.yaml registration.yaml.disabled; do
          brc=0; SVC_SOFT=1 svc_io test "$(bridge_dir "$b")/$bf" || brc=$?
          [ "$brc" != 3 ] || { BRIDGE_TROUBLE[$b]="$SVC_REFUSAL"; break; }
        done
        if [ -n "${BRIDGE_TROUBLE[$b]-}" ]; then
          warn "bridge '$b' is left out: ${BRIDGE_TROUBLE[$b]}; $rel is not checked. 'eigenmatrix up' refuses to go on until it is put right"
          continue
        fi
        bridge_build "$b" check
        custom_state "bridge:$b"
        info "$rel can be used: bridge '$b' accepts the result$([ "$CS_STATE" = applied ] && echo " (in effect)" || echo "; 'eigenmatrix up' applies it")" ;;
      *) info "$rel is not used (BRIDGE_${b^^} is not true); its form was checked" ;;
    esac
  done
  [ "$any" = 1 ] || info "custom/ holds no custom file: nothing to check"
  return 0
}

# The names of keys that hold secrets, as the merge reads them
# (custom_merge_py's SECRET_NAMES, SECRET_ENDS and PUBLIC_KEYS, taken from
# it, so there is one list): "<names> | <endings> | <parent>.<key> ...".
config_secret_rule() {
  local py; py="$(custom_merge_py)"
  printf '%s | %s | %s\n' \
    "$(awk '/^SECRET_NAMES = \{/, /\}$/' <<<"$py" | grep -o '"[^"]*"' | tr -d '"' | words)" \
    "$(grep '^SECRET_ENDS = ' <<<"$py" | grep -o '"[^"]*"' | tr -d '"' | words)" \
    "$(grep '^PUBLIC_KEYS = ' <<<"$py" | grep -o '("[^"]*", "[^"]*")' | sed -E 's/\("([^"]*)", "([^"]*)"\)/\1.\2/' | words)"
}

# The configuration as shown (standard input to standard output; <yaml|json>,
# as eigenmatrix writes them: block YAML, JSON indented by two): the value
# of a key whose name reads as a secret's (config_secret_rule, in any style:
# accessToken, api-key) is replaced by [hidden], and what is nested under it,
# or continues its value on more lines, left out; <public> (json) names the keys that read so but are public.
config_mask() { # <yaml|json>
  local rule names ends public
  rule="$(config_secret_rule)"
  names="${rule%% | *}"; rule="${rule#* | }"; ends="${rule%% | *}"; public="${rule#* | }"
  awk -v fmt="$1" -v names=" $names " -v ends="$ends" -v public=" $public " '
    function snake(k,   o, i, c, p, n, out) {
      o = ""
      for (i = 1; i <= length(k); i++) {
        c = substr(k, i, 1); p = substr(k, i - 1, 1)
        if (i > 1 && p ~ /[a-z0-9]/ && c ~ /[A-Z]/) o = o "_"
        o = o c
      }
      out = ""
      for (i = 1; i <= length(o); i++) {
        c = substr(o, i, 1); p = substr(o, i - 1, 1); n = substr(o, i + 1, 1)
        if (i > 1 && p ~ /[A-Z]/ && c ~ /[A-Z]/ && n ~ /[a-z]/) out = out "_"
        out = out c
      }
      out = tolower(out); gsub(/[^a-z0-9]+/, "_", out); gsub(/^_+|_+$/, "", out)
      return out
    }
    function secret(k,   s, i, e, m) {
      s = snake(k)
      if (index(names, " " s " ")) return 1
      m = split(ends, e, " ")
      for (i = 1; i <= m; i++) if (length(s) > length(e[i]) - 1 && substr(s, length(s) - length(e[i]) + 1) == e[i]) return 1
      return 0
    }
    function indent(l) { match(l, /^ */); return RLENGTH }
    BEGIN { skip = -1 }
    {
      line = $0; ind = indent(line)
      if (skip >= 0) {
        if (fmt == "yaml" && (ind > skip || (skiplist && ind == skip && substr(line, ind + 1, 2) == "- "))) next
        if (fmt == "json" && ind > skip) next
        if (fmt == "json" && ind == skip && line ~ /^ *[]}],?$/) { print closing (line ~ /,$/ ? "," : ""); skip = -1; next }
        skip = -1
      }
      rest = substr(line, ind + 1); pre = substr(line, 1, ind); kind = ind
      if (fmt == "yaml" && substr(rest, 1, 2) == "- ") { pre = pre "- "; rest = substr(rest, 3); kind = ind + 2 }
      key = ""; val = ""; ktok = ""
      if (fmt == "json") {
        if (match(rest, /^"([^"\\]|\\.)*": /)) { key = substr(rest, 2, RLENGTH - 4); val = substr(rest, RLENGTH + 1) }
      } else if (match(rest, /^"([^"\\]|\\.)*":( |$)/) || match(rest, /^\047([^\047]|\047\047)*\047:( |$)/)) {
        key = substr(rest, 2, RLENGTH - (substr(rest, RLENGTH, 1) == " " ? 4 : 3)); val = substr(rest, RLENGTH + 1); ktok = substr(rest, 1, RLENGTH); sub(/ $/, "", ktok)
      } else if (match(rest, /^[^ #\047"][^:]*:( |$)/)) {
        key = substr(rest, 1, RLENGTH - (substr(rest, RLENGTH, 1) == " " ? 2 : 1)); val = substr(rest, RLENGTH + 1); ktok = substr(rest, 1, RLENGTH); sub(/ $/, "", ktok)
      }
      if (key == "") { print line; next }
      parent[kind] = key
      if (!secret(key) || (fmt == "json" && index(public, " " parent[kind - 2] "." snake(key) " "))) { print line; next }
      if (fmt == "json") {
        if (val ~ /^[[{] *$/) { skip = ind; closing = pre "\"" key "\": \"[hidden]\""; next }
        print pre "\"" key "\": \"[hidden]\"" (val ~ /,$/ ? "," : ""); next
      }
      print pre ktok " \047[hidden]\047"
      # (What is more indented is its value too: what is nested under it, a
      # list under it, the lines of a value written over several.)
      skip = kind; skiplist = (val == "")
    }'
}

# The homeserver's or the web client's configuration as eigenmatrix wrote
# it, after a line saying whether a custom file changed since; a value that
# is one of this install's secrets (secret_values), or under a key that
# reads as a secret's (config_mask), is not shown. (Neither file holds one:
# secrets are files in /run/secrets, and custom files are refused with one.)
config_show() { # <synapse|homeserver|tuwunel|continuwuity|element|<bridge>> <generated only: 1/0>
  local text v rel f kind="$1" wrote="as eigenmatrix wrote it"
  if [ "$1" = homeserver ] || [ "$1" = tuwunel ] || [ "$1" = continuwuity ]; then
    if hs_is_synapse; then
      set -- synapse "$2"
      kind=synapse
    else
      [ "$2" != 1 ] || die "config show --generated-only is not supported for $HOMESERVER (use 'eigenmatrix config show homeserver')"
      f="$DATA_DIR/homeserver/config.toml"
      [ -f "$f" ] && [ ! -L "$f" ] || die "there is no $f yet; run 'eigenmatrix up' first"
      text="$(cat -- "$f"; echo .)"; text="${text%.}"
      echo "# $f, as eigenmatrix wrote it for $HOMESERVER (secrets hidden)" >&2
      ! store_locked || echo "# the secrets are locked, so the values were not compared with them" >&2
      while IFS= read -r v; do [ -z "$v" ] || text="${text//"$v"/[hidden]}"; done < <(secret_values 2>/dev/null || true)
      printf '%s' "$text"
      return 0
    fi
  fi
  case "$1" in
    synapse) rel=custom/synapse.yaml; f="$DATA_DIR/synapse/homeserver.yaml" ;;
    element) rel=custom/element.json; f="$DATA_DIR/element/config.json" ;;
    webhooks)
      rel=""
      f="$(webhooks_config_file)"
      if webhooks_has_native; then
        ! store_locked || die "with the secrets locked, the webhook service's configuration cannot be read: it is in the secrets folder. $(store_locked_message)"
      fi ;;
    irc)
      [ "$2" != 1 ] || die "config show --generated is not supported for bridge 'irc' (Heisenbridge uses CLI flags and its registration file, not mautrix YAML merge)"
      ! store_locked || die "with the secrets locked, the config of bridge 'irc' cannot be read: it is in the secrets folder. $(store_locked_message)"
      f="$(bridge_dir irc)/registration.yaml"
      svc_read "$f" text || die "there is no $f yet; run 'eigenmatrix up' first"
      echo "# $f (Heisenbridge uses CLI flags and its registration file, not config.yaml)" >&2
      while IFS= read -r v; do [ -z "$v" ] || text="${text//"$v"/[hidden]}"; done < <(secret_values 2>/dev/null || true)
      printf '%s' "$text" | config_mask yaml
      return 0 ;;
    email)
      [ "$2" != 1 ] || die "config show --generated is not supported for bridge 'email' (Postmoogle uses its .env file rendered from integrations.env, not mautrix YAML merge)"
      ! store_locked || die "with the secrets locked, the config of bridge 'email' cannot be read: it is in the secrets folder. $(store_locked_message)"
      f="$(bridge_dir email)/.env"
      svc_read "$f" text || die "there is no $f yet; run 'eigenmatrix up' first"
      echo "# $f (Postmoogle environment file; secrets hidden)" >&2
      while IFS= read -r v; do [ -z "$v" ] || text="${text//"$v"/[hidden]}"; done < <(secret_values 2>/dev/null || true)
      printf '%s\n' "$text" | sed -E \
        -e 's#://[^/@[:space:]]+@#://[hidden]@#g' \
        -e 's/^(POSTMOOGLE_(PASSWORD|DATA_SECRET|SHAREDSECRET|RELAY_PASSWORD|DKIM_PRIVKEY))=.*$/\1=[hidden]/'
      return 0 ;;
    steam)
      [ "$2" != 1 ] || die "config show --generated is not supported for bridge 'steam' (Steam bridge config is rendered directly from integrations.env; run 'eigenmatrix config show steam' to view the rendered file)"
      rel="custom/bridges/steam.yaml"; f="$(bridge_dir steam)/config.yaml"; kind="bridge:steam"
      wrote="as eigenmatrix rendered it"
      ! store_locked || die "with the secrets locked, the config of bridge 'steam' cannot be read: it is in the secrets folder. $(store_locked_message)" ;;
    *) rel="custom/bridges/$1.yaml"; f="$(bridge_dir "$1")/config.yaml"; kind="bridge:$1"
       wrote="as eigenmatrix built it and the bridge rewrote it when it started"
       ! store_locked || die "with the secrets locked, the config of bridge '$1' cannot be read: it is in the secrets folder. $(store_locked_message)" ;;
  esac
  if [ "$1" = webhooks ]; then
    if svc_split "$f"; then
      svc_read "$f" text || die "there is no $f yet; run 'eigenmatrix up' first"
    else
      [ -f "$f" ] && [ ! -L "$f" ] || die "there is no $f yet; run 'eigenmatrix up' first"
      text="$(cat -- "$f"; echo .)"; text="${text%.}"
    fi
    echo "# $f, as eigenmatrix wrote it (secrets hidden)" >&2
    ! store_locked || echo "# the secrets are locked, so the values were not compared with them; keys whose names read as a secret's are hidden" >&2
    while IFS= read -r v; do [ -z "$v" ] || text="${text//"$v"/[hidden]}"; done < <(secret_values 2>/dev/null || true)
    printf '%s' "$text" | config_mask yaml
    return 0
  fi
  if [ "$2" = 1 ]; then
    # What the generator writes from the settings alone.
    if [ "$kind" != "$1" ]; then
      # (A bridge's: built without its custom file, nothing written.)
      BRIDGE_BUILD_PLAIN=1 BRIDGE_BUILD_PRINT=1 bridge_build "$1" check
      text="$BRIDGE_PRINTED."
    elif [ "$1" = synapse ]; then
      ! store_locked || die "with the secrets locked, the homeserver's configuration cannot be generated: it lists the registrations in the secrets folder. $(store_locked_message)"
      text="$(synapse_yaml && echo .)" || exit
    else
      text="$(element_json && echo .)" || exit
    fi
    text="${text%.}"
    echo "# what eigenmatrix generates for $f from the settings$([ "$kind" = "$1" ] || echo " and the image's example config"), without $rel$([ -e "$CUSTOM_DIR/${rel#custom/}" ] && echo " (which is merged into what the service runs with)")" >&2
  else
    if [ "$1" != element ]; then
      svc_read "$f" text || die "there is no $f yet; run 'eigenmatrix up' first"
    else
      [ -f "$f" ] && [ ! -L "$f" ] || die "there is no $f yet; run 'eigenmatrix up' first"
      text="$(cat -- "$f"; echo .)"; text="${text%.}"
    fi
    custom_tree >/dev/null || true
    custom_state "$kind"
    case "$CS_STATE" in
      none) echo "# $f, $wrote (there is no $rel)" ;;
      applied) echo "# $f, $wrote, with $rel as it is now" ;;
      changed) echo "# $f, $wrote; $rel changed since and is not in it: 'eigenmatrix up' applies it" ;;
      removed) echo "# $f, $wrote, with $rel, which is gone since: 'eigenmatrix up' takes it out" ;;
    esac >&2
  fi
  ! store_locked || echo "# the secrets are locked, so the values were not compared with them; keys whose names read as a secret's are hidden" >&2
  while IFS= read -r v; do [ -z "$v" ] || text="${text//"$v"/[hidden]}"; done < <(secret_values 2>/dev/null || true)
  case "$1" in
    synapse) printf '%s' "$text" | config_mask yaml ;;
    element) printf '%s' "$text" | config_mask json ;;
    # (A bridge's database address holds its password: hidden by its name too.)
    *) printf '%s' "$text" | config_mask yaml | sed -E "s/^( *)uri: .*/\\1uri: '[hidden]'/" ;;
  esac
}

# Where the value of <key> in the homeserver's or the web client's
# configuration comes from (custom_merge explain, one container): from the
# files as they are now, which is what the next 'up' writes; said so when a
# custom file changed since the configuration in use was written.
config_explain() { # <synapse|element|<bridge>> <key>
  local base kind="$1" rel
  if [ "$1" != synapse ] && [ "$1" != element ]; then
    bridge_is_mautrix "$1" || die "config explain is not supported for bridge '$1' (its configuration is rendered directly from integrations.env rather than merged with custom/bridges/$1.yaml)"
    kind="bridge:$1"; rel="custom/bridges/$1.yaml"
    bridge_base "$1"; base="$BRIDGE_BASE."
    custom_read "bridges/$1.yaml" || CUSTOM_TEXT=""
  elif [ "$1" = synapse ]; then
    base="$(synapse_yaml && echo .)" || exit
    custom_read synapse.yaml || CUSTOM_TEXT=""
  else
    base="$(element_json && echo .)" || exit
    custom_read element.json || CUSTOM_TEXT="{}"
  fi
  custom_state "$kind"
  case "$CS_STATE" in
    changed|removed) warn "${rel:-custom/$([ "$1" = synapse ] && echo synapse.yaml || echo element.json)} changed since the configuration in use was written: this is what the next 'eigenmatrix up' gives" ;;
  esac
  custom_merge "$kind" "${base%.}" "$SYNAPSE_IMAGE" explain "$2"
}


render_synapse() {
  hs_is_synapse || return 0
  local d="$DATA_DIR/synapse" base
  ensure_dir "$d"
  [ -n "$PLAN_SHADOW" ] || media_prepare
  base="$(synapse_yaml && echo .)" || exit
  base="${base%.}"
  # With custom/synapse.yaml: the two merged (custom_merge); without, the
  # generated file as it is.
  if custom_read synapse.yaml; then
    custom_merge synapse "$base" "$SYNAPSE_IMAGE" write
  else
    printf '%s' "$base" | write_file "$d/homeserver.yaml"
  fi
  render_synapse_email
  render_synapse_log_filter

  # SYNAPSE_LOG_LEVEL is the level of everything but the database queries,
  # which stay at WARNING (at DEBUG they would be every query, with its values).
  write_file "$d/$SYNAPSE_LOG_CONFIG" <<EOF
version: 1
formatters:
  precise:
    format: '%(asctime)s - %(name)s - %(lineno)d - %(levelname)s - %(request)s - %(message)s'
filters:
  context:
    (): synapse.logging.context.LoggingContextFilter
    request: ""$(synapse_log_filter_yaml)
handlers:
  console:
    class: logging.StreamHandler
    formatter: precise
    filters: [context$(! synapse_log_filter_on || printf ', secrets')]
root:
  level: ${SYNAPSE_LOG_LEVEL^^}
  handlers: [console]
loggers:
  synapse.storage.SQL:
    level: WARNING
disable_existing_loggers: false
EOF
}

# The homeserver's log and the mail server's password. Synapse's mail client
# (Twisted) keeps a transcript of what it sent and puts it into the error of
# a refused sign-in, which Synapse logs: the password, base64-encoded (AUTH
# LOGIN), or with the account (AUTH PLAIN). So while the homeserver has a
# password to sign in with, its log configuration gets a filter of
# eigenmatrix's own (synapse_log_filter_py, written to
# DATA_DIR/synapse-filter and mounted read-only, found through PYTHONPATH)
# on its one handler: every record's message, arguments, exception text and
# stack are searched for the password, as it is and in base64, and for
# base64 of the account and of AUTH PLAIN's "\0account\0password", which
# are replaced with [smtp password]. It reads them from the second
# configuration file (/run/secrets/synapse_email) when it starts. Without a
# password none of this is written.
SYNAPSE_FILTER_DIR=/etc/eigenmatrix-python
synapse_log_filter_on() { synapse_sends_email && [ -n "$SMTP_USER" ]; }
synapse_log_filter_file() { echo "$DATA_DIR/synapse-filter/eigenmatrix_logfilter.py"; }
synapse_log_filter_py() {
  cat <<'PY'
# Written by eigenmatrix (see 'synapse_log_filter_py' in eigenmatrix): takes
# the mail server's password, and its base64 forms, out of every log record.
import base64, logging

import yaml

MARK = "[smtp password]"


class SecretFilter(logging.Filter):
    def __init__(self, path):
        super().__init__()
        self.hide = []
        try:
            with open(path, encoding="utf-8") as f:
                e = (yaml.safe_load(f) or {}).get("email") or {}
            pw, user = str(e.get("smtp_pass") or ""), str(e.get("smtp_user") or "")
        except Exception:
            pw = user = ""
        if pw:
            pb, ub = pw.encode("utf-8"), user.encode("utf-8")

            def b64(b):
                return base64.b64encode(b).decode()

            forms = {pw, b64(pb), b64(b"\0" + ub + b"\0" + pb), b64(ub + b"\0" + ub + b"\0" + pb)}
            if ub:
                forms.add(b64(ub))
            self.hide = sorted((f for f in forms if len(f) >= 4), key=len, reverse=True)

    def mask(self, s):
        for h in self.hide:
            s = s.replace(h, MARK)
        return s

    def filter(self, record):
        if not self.hide:
            return True
        try:
            msg = record.getMessage()
        except Exception:
            msg = str(record.msg)
        record.msg, record.args = self.mask(msg), None
        if record.exc_info and not record.exc_text:
            record.exc_text = logging.Formatter().formatException(record.exc_info)
        if record.exc_text:
            record.exc_text = self.mask(record.exc_text)
        if record.stack_info:
            record.stack_info = self.mask(record.stack_info)
        return True
PY
}
render_synapse_log_filter() {
  local d="$DATA_DIR/synapse-filter"
  if ! synapse_log_filter_on; then
    if [ -n "$PLAN_SHADOW" ]; then
      plan_rm "$(synapse_log_filter_file)"
    else
      [ ! -e "$d" ] || rm -rf -- "$d" || die "could not remove $d"
    fi
    return 0
  fi
  ensure_dir "$d"
  synapse_log_filter_py | write_file "$(synapse_log_filter_file)"
}
# Its parts of log.config and compose.yaml (each on the end of the line
# before it, a line break first: nothing at all without it).
synapse_log_filter_yaml() {
  synapse_log_filter_on || return 0
  printf '\n  secrets:\n    (): eigenmatrix_logfilter.SecretFilter\n    path: /run/secrets/synapse_email'
}
synapse_log_filter_env() { ! synapse_log_filter_on || printf '\n      PYTHONPATH: %s' "$SYNAPSE_FILTER_DIR"; }
synapse_log_filter_bind() {
  synapse_log_filter_on || return 0
  printf '\n%s' "$(compose_bind "$(synapse_log_filter_file)" "$SYNAPSE_FILTER_DIR/eigenmatrix_logfilter.py" ro)"
}

# The addresses the homeserver never fetches a link preview from: the list
# Synapse's documentation gives for url_preview_ip_range_blacklist (loopback,
# private, carrier-grade NAT, link-local, the documentation and benchmark
# ranges, multicast; for IPv6 also unique-local and site-local), then three
# it leaves out: NAT64 (64:ff9b::/96, through which an IPv6-only host
# reaches IPv4 addresses, private ones too), 0.0.0.0/8 (Synapse adds only
# 0.0.0.0) and 240.0.0.0/4 (reserved). (Synapse adds 0.0.0.0 and :: itself,
# and the IPv6 forms of each IPv4 range.)
URL_PREVIEW_BLOCKED="127.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 192.0.0.0/24
169.254.0.0/16 192.88.99.0/24 198.18.0.0/15 192.0.2.0/24 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4
::1/128 fe80::/10 fc00::/7 2001:db8::/32 ff00::/8 fec0::/10
64:ff9b::/96 0.0.0.0/8 240.0.0.0/4"

# The networks whose ranges must be in that list too: PROXY_NETWORK and the
# stack's own, which Docker Compose makes when the stack first starts.
url_preview_networks() {
  [ -z "$PROXY_NETWORK" ] || echo "$PROXY_NETWORK"
  ! redis_external || [ -z "$REDIS_NETWORK" ] || echo "$REDIS_NETWORK"
  [ "$ENABLE_FETCHERY_BOT" != true ] || [ -z "$FETCHERY_NETWORK" ] || echo "$FETCHERY_NETWORK"
  echo "${COMPOSE_PROJECT}_default"
}

# The addresses written into url_preview_ip_range_blacklist, one per line:
# URL_PREVIEW_BLOCKED, and the ranges of the networks above it does not
# cover (Docker's daemon set up with address pools outside the private
# ranges). A network that does not exist yet adds nothing: the stack's own
# is made after the first 'up' has written the file, so that 'up' leaves its
# ranges out, the next one writes them, and doctor fails in between
# (doctor_url_previews).
# NETWORK_SUBNET, the stack network's range when it is set, is known before
# the network exists (and lies in the private ranges the list holds).
url_preview_ranges() {
  local n r
  {
    printf '%s\n' $URL_PREVIEW_BLOCKED
    [ -z "$NETWORK_SUBNET" ] || cidr_covered "$NETWORK_SUBNET" $URL_PREVIEW_BLOCKED || echo "$NETWORK_SUBNET"
    for n in $(url_preview_networks); do
      while read -r r; do
        [[ $r =~ ^[0-9a-fA-F:.]+/[0-9]{1,3}$ ]] || continue
        cidr_covered "$r" $URL_PREVIEW_BLOCKED || echo "$r"
      done < <(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{"\n"}}{{end}}' "$n" 2>/dev/null || true)
    done
  } | awk '!seen[$0]++'
}

# The entries of a top-level list in homeserver.yaml as written (by
# synapse_yaml, or by the merge with custom/synapse.yaml: a block list,
# one entry a line, quoted or not), one per line.
hs_list() { # <file> <key>
  awk -v k="$2:" '
    $0 == k { on = 1; next }
    on && /^ *- / { v = $0; sub(/^ *- */, "", v); gsub(/^['\''"]|['\''"]$/, "", v); print v; next }
    { on = 0 }' "$1" 2>/dev/null || true
}

# With URL_PREVIEWS=true, two ways the homeserver could still be made to
# fetch the stack's own services (or this machine's), each a failure:
#  - a proxy in its container's environment (http_proxy, https_proxy, in
#    either case): Synapse sends the previews through it and ignores the
#    list. Named, never shown with its value.
#  - a range of the networks it is on, or of PROXY_NETWORK, that the list
#    in the homeserver.yaml in effect does not hold, or that an entry of
#    its url_preview_ip_range_whitelist lets through. A network that cannot
#    be looked up fails too.
# Adds to cmd_doctor's ok and bad counters.
doctor_url_previews() {
  hs_is_synapse || return 0
  local hs="$DATA_DIR/synapse/homeserver.yaml" id vars n r e info nets="" block=() allow=() out=() lost=() own=0 lines=()
  local check_svcs=(synapse) svc proxy_bad=0 snets="" any_running=0 svc_label=""
  [ "$EFF_MEDIA_WORKER" != true ] || check_svcs+=(synapse-media-worker)
  CK_SECTION=url-previews
  echo
  echo "Link previews (URL_PREVIEWS=true, docs/homeserver.md#link-previews):"
  for svc in "${check_svcs[@]}"; do
    id="$(compose ps -q --status running "$svc" 2>/dev/null | head -n 1)" || id=""
    [ -n "$id" ] || continue
    any_running=1
    vars="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$id" 2>/dev/null \
      | sed -n 's/^\([Hh][Tt][Tt][Pp][Ss]\{0,1\}_[Pp][Rr][Oo][Xx][Yy]\)=.*/\1/p' | words)" || vars=""
    if [ -n "$vars" ]; then
      proxy_bad=1
      svc_label="$svc's container"
      [ "$svc" != synapse ] || svc_label="the homeserver's container"
      ck FAIL previews-proxy "$svc_label has $vars in its environment: Synapse sends previews through" \
        "that proxy and ignores the addresses they may not be fetched from. Docker puts it there from" \
        "the proxies of its client's config.json (DOCKER_CONFIG, or ~/.docker/config.json); take them" \
        "out, then 'eigenmatrix up'"
    fi
    snets="$(docker inspect -f '{{range $n, $c := .NetworkSettings.Networks}}{{$n}} {{end}}' "$id" 2>/dev/null)" \
      || { ck FAIL previews-networks "could not look up $svc's networks"; return 0; }
    nets="$nets $snets"
  done
  if [ "$any_running" = 1 ] && [ "$proxy_bad" = 0 ]; then
    ck ok previews-proxy "no proxy in the homeserver's environment"
  fi
  [ -z "$PROXY_NETWORK" ] || nets="$nets $PROXY_NETWORK"
  ! redis_external || [ -z "$REDIS_NETWORK" ] || nets="$nets $REDIS_NETWORK"
  [ "$ENABLE_FETCHERY_BOT" != true ] || [ -z "$FETCHERY_NETWORK" ] || nets="$nets $FETCHERY_NETWORK"
  nets="$(printf '%s\n' $nets | awk '!seen[$0]++' | words)"
  if [ -z "$nets" ]; then ck skip previews-networks "the homeserver is not running, so its networks are not known"; return 0; fi
  mapfile -t block < <(hs_list "$hs" url_preview_ip_range_blacklist)
  mapfile -t allow < <(hs_list "$hs" url_preview_ip_range_whitelist)
  if [ ${#block[@]} = 0 ]; then
    ck FAIL previews-networks "$hs has no url_preview_ip_range_blacklist: 'eigenmatrix up' writes it"; return 0
  fi
  for n in $nets; do
    info="$(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{"\n"}}{{end}}' "$n" 2>/dev/null)" || { lost+=("$n"); continue; }
    while read -r r; do
      [[ $r =~ ^[0-9a-fA-F:.]+/[0-9]{1,3}$ ]] || continue
      if ! cidr_covered "$r" "${block[@]}"; then
        out+=("$r ($n) is not in the list"); [ "$n" = "$PROXY_NETWORK" ] || [ "$n" = "$REDIS_NETWORK" ] || [ "$n" = "$FETCHERY_NETWORK" ] || own=1
      else
        for e in ${allow[@]+"${allow[@]}"}; do
          if cidr_overlap "$e" "$r"; then out+=("$r ($n) is let through by url_preview_ip_range_whitelist: $e"); break; fi
        done
      fi
    done <<<"$info"
  done
  for n in ${lost[@]+"${lost[@]}"}; do
    CK_SUBJECT="$n" ck FAIL previews-network-lookup "could not look up the network $n, so whether the previews can reach it is not known"
  done
  if [ ${#out[@]} = 0 ]; then
    [ ${#lost[@]} != 0 ] || ck ok previews-networks "the ranges of the homeserver's networks ($nets) are in the addresses it never previews from"
    return 0
  fi
  lines=("a link to an address of these networks gets a preview: the homeserver could be made to fetch"
    "the stack's own services:")
  for r in "${out[@]}"; do lines+=("  $r"); done
  lines+=("'eigenmatrix up' adds the ranges of PROXY_NETWORK and of the stack's network, once it exists, to"
    "the list; an entry of url_preview_ip_range_whitelist that lets one through is yours to take out of"
    "custom/synapse.yaml.")
  [ "$own" = 0 ] || lines+=("Docker's daemon gave the stack's network a range outside the private ones (its default-address-pools,"
    "in daemon.json); keep URL_PREVIEWS=false until the list holds it." "Or give the network a private range with NETWORK_SUBNET (docs/networking.md).")
  ck FAIL previews-networks "${lines[@]}"
}

# The part of homeserver.yaml from PRESENCE, ROOM_DIRECTORY_PUBLIC,
# PROFILES_PUBLIC, URL_PREVIEWS and REMOTE_MEDIA_KEEP_DAYS: only what differs
# from Synapse's own defaults, so with every one at its default there is
# nothing.
synapse_choices_config() {
  if [ "$PRESENCE" = false ]; then
    cat <<'EOF'

# PRESENCE=false: nobody is shown as online, idle or offline.
presence:
  enabled: false
EOF
  fi
  if [ "$ROOM_DIRECTORY_PUBLIC" = true ]; then
    cat <<'EOF'

# ROOM_DIRECTORY_PUBLIC=true: the list of public rooms can be read without
# signing in, and by other servers.
allow_public_rooms_without_auth: true
allow_public_rooms_over_federation: true
EOF
  fi
  if [ "$PROFILES_PUBLIC" = false ]; then
    cat <<'EOF'

# PROFILES_PUBLIC=false: a profile (name and picture) can be looked up only by
# people signed in here who share a room with its owner, and not by other
# servers.
require_auth_for_profile_requests: true
limit_profile_requests_to_users_who_share_rooms: true
allow_profile_lookup_over_federation: false
EOF
  fi
  if [ "$URL_PREVIEWS" = true ]; then
    cat <<'EOF'

# URL_PREVIEWS=true: the homeserver fetches the links people post, for a
# preview, from anywhere but these addresses.
url_preview_enabled: true
url_preview_ip_range_blacklist:
EOF
    local r
    while read -r r; do echo "  - '$r'"; done < <(url_preview_ranges)
  fi
  if [ -n "$REMOTE_MEDIA_KEEP_DAYS" ]; then
    cat <<EOF

# REMOTE_MEDIA_KEEP_DAYS: the copies of other servers' files that nobody here
# has opened for that long are deleted (and fetched again when asked for).
media_retention:
  remote_media_lifetime: $((10#$REMOTE_MEDIA_KEEP_DAYS))d
EOF
  fi
}

