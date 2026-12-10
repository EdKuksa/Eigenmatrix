# shellcheck shell=bash
# ------------------------------------------------------------------- tui ----

tui_usage() {
  cat <<'EOF'
Usage: eigenmatrix tui [--build] [--no-mouse] [--verbose] [-h|--help]

Interactive full-screen terminal interface for Eigenmatrix (guided setup,
bridge configuration, and live server control). Running 'eigenmatrix' with
no arguments on an interactive terminal launches the TUI automatically;
set EIGENMATRIX_NO_TUI=1 to print CLI usage instead.

Options:
  --build      Compile the TUI from tui/ using Go 1.23+ into
               .tools/eigenmatrix-tui-local and launch it
  --no-mouse   Disable mouse capture (useful for terminal copy/paste)
  --verbose    Start with the live CLI Activity panel enabled (also press V)
  -h, --help   Show this help message and exit

Keybindings:
  Up/Down, j/k     Move selection
  Left/Right, h/l  Switch fields or cycle options
  Tab / Shift+Tab  Next / previous section or pane
  1-9, 0           Jump directly to Control Center tab
  Enter / Space    Confirm, open editor, or toggle option
  V / L            Toggle live CLI Activity strip / open full CLI inspector
  /                Filter or search
  ?                Toggle Details & Implications panel
  Esc / q          Back or quit
EOF
}

# Fail-closed ownership and permission check for TUI paths (parent dirs,
# binaries, and SHA256SUMS). Rejects symlinks, wrong file type, group/world
# write bits, and untrusted owners (root-only when running as root; root or
# current user when running non-root).
tui_check_path_safe() { # <path> <expect_dir: 0|1> <label>
  local p="$1" expect_dir="$2" label="$3" meta uid mode my_uid
  [ -e "$p" ] || die "refusing $label $p: does not exist"
  [ ! -L "$p" ] || die "refusing $label $p: it is a symbolic link"
  if [ "$expect_dir" = 1 ]; then
    [ -d "$p" ] || die "refusing $label $p: not a directory"
  else
    [ -f "$p" ] || die "refusing $label $p: not a regular file"
  fi
  meta="$(stat -c '%u %a' -- "$p" 2>/dev/null || true)"
  read -r uid mode <<<"$meta"
  [[ ${uid:-} =~ ^[0-9]+$ ]] && [[ ${mode:-} =~ ^[0-7]{3,4}$ ]] \
    || die "refusing $label $p: could not verify ownership and permissions via stat"
  if (( (8#$mode & 022) != 0 )); then
    die "refusing $label $p: mode $mode is group- or world-writable (fix with: chmod go-w $p)"
  fi
  my_uid="$(id -u)"
  if [ "$my_uid" = 0 ]; then
    [ "$uid" = 0 ] || die "refusing $label $p: owned by UID $uid, expected root (0)"
  else
    [ "$uid" = 0 ] || [ "$uid" = "$my_uid" ] || die "refusing $label $p: owned by UID $uid, expected root (0) or current user ($my_uid)"
  fi
}

# Verify a TUI binary before exec: parent directory and binary must not be
# symlinks, must not be group/world-writable, must have trusted ownership,
# and must match bin/SHA256SUMS when need_checksum=1.
tui_verify_binary() { # <path> <need_checksum: 0|1>
  local bin="$1" need_sum="$2" parent
  [ -e "$bin" ] || [ -L "$bin" ] || return 1
  parent="$(dirname -- "$bin")"
  tui_check_path_safe "$parent" 1 "TUI directory"
  tui_check_path_safe "$bin" 0 "TUI binary"
  [ -x "$bin" ] || die "refusing TUI binary $bin: not executable"
  if [ "$need_sum" = 1 ]; then
    local sums="$SELF_DIR/bin/SHA256SUMS" rel="bin/${bin##*/}" expected actual
    tui_check_path_safe "$sums" 0 "checksum file"
    expected="$(awk -v f="$rel" 'NF == 2 && $2 == f { print $1 }' "$sums")"
    [ -n "$expected" ] || die "refusing TUI binary $bin: no entry for $rel in $sums"
    case "$expected" in *$'\n'*) die "refusing TUI binary $bin: duplicate entries for $rel in $sums" ;; esac
    [[ $expected =~ ^[0-9a-fA-F]{64}$ ]] || die "refusing TUI binary $bin: invalid SHA-256 entry for $rel in $sums"
    command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required to verify $bin"
    actual="$(sha256sum "$bin" | awk '{print $1}')"
    [ "${actual,,}" = "${expected,,}" ] || die "refusing TUI binary $bin: SHA-256 mismatch (expected $expected, got $actual). Rebuild with './eigenmatrix tui --build' or restore from git"
  fi
  return 0
}

tui_build_local() {
  command -v go >/dev/null 2>&1 || die "go 1.23 or newer is required for 'eigenmatrix tui --build' (install Go or use the prebuilt binary)"
  local gv maj=0 min=0
  gv="$(GOTOOLCHAIN=local go version 2>/dev/null || true)"
  if [[ $gv =~ go([0-9]+)\.([0-9]+) ]]; then
    maj="${BASH_REMATCH[1]}"; min="${BASH_REMATCH[2]}"
  else
    die "could not determine Go version from: ${gv:-empty}"
  fi
  if [ "$maj" -lt 1 ] || { [ "$maj" -eq 1 ] && [ "$min" -lt 23 ]; }; then
    die "eigenmatrix tui --build requires Go 1.23 or newer (found $gv)"
  fi
  [ -d "$SELF_DIR/tui" ] && [ -f "$SELF_DIR/tui/go.mod" ] || die "TUI source directory not found at $SELF_DIR/tui"

  local tools_dir="$SELF_DIR/.tools"
  local dest="$tools_dir/eigenmatrix-tui-local"
  if [ -L "$tools_dir" ] || { [ -e "$tools_dir" ] && [ ! -d "$tools_dir" ]; }; then
    die "refusing $tools_dir: must be a directory, not a symbolic link or file"
  fi
  if [ ! -e "$tools_dir" ]; then
    (umask 022; mkdir -p "$tools_dir" && chmod 755 "$tools_dir")
  fi
  tui_check_path_safe "$tools_dir" 1 "TUI build directory"

  info "building Eigenmatrix TUI from $SELF_DIR/tui into $dest"
  (
    umask 022
    tmp="$(mktemp "$tools_dir/.eigenmatrix-tui-local.XXXXXX")"
    trap 'rm -f -- "$tmp"' EXIT
    cd "$SELF_DIR/tui"
    CGO_ENABLED=0 GOTOOLCHAIN=local go build -trimpath -buildvcs=false -ldflags="-s -w -X main.version=$EIGENMATRIX_VERSION" -o "$tmp" .
    chmod 755 "$tmp"
    mv -f -- "$tmp" "$dest"
    trap - EXIT
  ) || die "building TUI failed"
}

cmd_tui() {
  local want_build=0 tui_args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --build) want_build=1 ;;
      --no-mouse) tui_args+=(--no-mouse) ;;
      --verbose) tui_args+=(--verbose) ;;
      -h|--help|help) tui_usage; return 0 ;;
      *) die "usage: eigenmatrix tui [--build] [--no-mouse] [--verbose] [-h|--help]" ;;
    esac
    shift
  done

  local local_bin="$SELF_DIR/.tools/eigenmatrix-tui-local"
  local bin="" arch=""
  case "$(uname -m)" in
    x86_64|amd64)  arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
  esac

  if [ "$want_build" = 1 ]; then
    tui_build_local
    tui_verify_binary "$local_bin" 0 || die "built TUI binary missing at $local_bin"
    bin="$local_bin"
  elif [ -e "$local_bin" ] || [ -L "$local_bin" ]; then
    tui_verify_binary "$local_bin" 0
    bin="$local_bin"
  elif [ -n "$arch" ] && { [ -e "$SELF_DIR/bin/eigenmatrix-tui-linux-$arch" ] || [ -L "$SELF_DIR/bin/eigenmatrix-tui-linux-$arch" ]; }; then
    tui_verify_binary "$SELF_DIR/bin/eigenmatrix-tui-linux-$arch" 1
    bin="$SELF_DIR/bin/eigenmatrix-tui-linux-$arch"
  else
    die "no prebuilt TUI binary for $(uname -m) at $SELF_DIR/bin/eigenmatrix-tui-linux-${arch:-$(uname -m)}. Build from source with './eigenmatrix tui --build' (requires Go 1.23+), or use CLI commands directly ('./eigenmatrix setup', './eigenmatrix status', './eigenmatrix --help')."
  fi

  export EIGENMATRIX_BIN="$SELF_DIR/eigenmatrix"
  export EIGENMATRIX_CONFIG="$CONFIG_FILE"
  export EIGENMATRIX_INTEGRATIONS="$INTEGRATIONS_FILE"
  export EIGENMATRIX_NO_TUI=1
  exec "$bin" ${tui_args[@]+"${tui_args[@]}"}
}

# ------------------------------------------------------ client lifecycle ----
#
# Dedicated lifecycle CLI for all 8 web clients in KNOWN_CLIENTS:
#   client list [--json]
#   client enable <name> [--host <subdomain>] [--port <port>]
#   client install <name> [--host <subdomain>] [--port <port>]
#   client disable <name>
#   client uninstall <name> [--purge] [--yes]
#   client configure <name> [--host <subdomain>] [--port <port>]
#   client update [<name>]
#   client rollback [<name>]

CLIENT_USAGE="usage: eigenmatrix client <command>
  client list [--json]
  client enable <name> [--host <subdomain>] [--port <port>]
  client install <name> [--host <subdomain>] [--port <port>]
  client disable <name>
  client uninstall <name> [--purge] [--yes]
  client configure <name> [--host <subdomain>] [--port <port>]
  client update [<name>]
  client rollback [<name>]"

# Atomically apply set:KEY=VALUE and unset:KEY edits to CONFIG_FILE without
# following symbolic links, preserving permissions and unrelated lines.
config_env_apply() { # <set:KEY=VALUE|unset:KEY>...
  [ ! -L "$CONFIG_FILE" ] || die "refusing $CONFIG_FILE: it is a symbolic link"
  [ -f "$CONFIG_FILE" ] && [ -r "$CONFIG_FILE" ] && [ -w "$CONFIG_FILE" ] \
    || die "$CONFIG_FILE is not a readable, writable regular file"
  local op key val qval mode own tmp dir
  local -A ops_set=() ops_unset=() seen=()
  local -a set_order=()
  for op in "$@"; do
    case "$op" in
      set:*=*)
        key="${op#set:}"; key="${key%%=*}"
        val="${op#set:"$key"=}"
        [[ $key =~ ^[A-Z][A-Z0-9_]*$ ]] || die "internal: invalid config key '$key'"
        [[ $val != *[[:cntrl:]]* ]] || die "invalid value for $key: control characters are not allowed"
        ops_set[$key]="$(env_quote "$val")"
        unset 'ops_unset[$key]' 2>/dev/null || true
        set_order+=("$key") ;;
      unset:*)
        key="${op#unset:}"
        [[ $key =~ ^[A-Z][A-Z0-9_]*$ ]] || die "internal: invalid config key '$key'"
        ops_unset[$key]=1
        unset 'ops_set[$key]' 2>/dev/null || true ;;
      *) die "internal: invalid config_env_apply op '$op'" ;;
    esac
  done
  mode="$(stat -c '%a' "$CONFIG_FILE")"
  own="$(stat -c '%u:%g' "$CONFIG_FILE")"
  dir="$(dirname "$CONFIG_FILE")"
  (
    tmp=""
    trap 'rm -f -- "$tmp"' EXIT
    trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
    tmp="$(mktemp "$dir/.config.env.XXXXXX")" || die "cannot write temporary file next to $CONFIG_FILE"
    local line k
    while IFS= read -r line || [ -n "$line" ]; do
      if [[ $line =~ ^([A-Z][A-Z0-9_]*)= ]]; then
        k="${BASH_REMATCH[1]}"
        if [ -n "${ops_unset[$k]+x}" ]; then
          continue
        elif [ -n "${ops_set[$k]+x}" ]; then
          if [ -z "${seen[$k]+x}" ]; then
            printf '%s=%s\n' "$k" "${ops_set[$k]}" >> "$tmp"
            seen[$k]=1
          fi
          continue
        fi
      elif [[ $line =~ ^#[[:space:]]*([A-Z][A-Z0-9_]*)= ]]; then
        k="${BASH_REMATCH[1]}"
        if [ -n "${ops_set[$k]+x}" ] && [ -z "${seen[$k]+x}" ]; then
          printf '%s=%s\n' "$k" "${ops_set[$k]}" >> "$tmp"
          seen[$k]=1
          continue
        fi
      fi
      printf '%s\n' "$line" >> "$tmp"
    done < "$CONFIG_FILE"
    for k in "${set_order[@]}"; do
      [ -n "${seen[$k]+x}" ] && continue
      printf '%s=%s\n' "$k" "${ops_set[$k]}" >> "$tmp"
      seen[$k]=1
    done
    chmod "00$mode" "$tmp" 2>/dev/null || die "cannot set permissions on temporary config file"
    if [ "$(id -u)" = 0 ]; then
      chown "$own" "$tmp" 2>/dev/null || true
    fi
    mv -f -- "$tmp" "$CONFIG_FILE" || die "cannot replace $CONFIG_FILE"
    tmp=""
  ) || exit 1
}

# Reject unknown client names or flag-like tokens.
client_require_name() { # <name>
  local c="${1:-}"
  case "$c" in ""|-*) die "missing or invalid web client name (expected one of: $KNOWN_CLIENTS)" ;; esac
  client_known "$c" || die "unknown web client '$c' (supported: $KNOWN_CLIENTS)"
}

# Validate candidate host and port for <client> BEFORE editing config.env.
client_validate_target() { # <client> <host> <port> <will_enable: 0|1>
  local c="$1" host="$2" port="$3" will_en="$4" u="${1^^}"
  if [ -n "$host" ]; then
    [[ $host != *[[:cntrl:]]* ]] || die "${u}_HOST must not contain control characters"
    setting_value_ok host "$host" || die "${u}_HOST must be $_WANT (got '$host')"
    case "$host" in
      *.*) ;;
      *) die "${u}_HOST must be a full DNS name, like $c.${MATRIX_SERVER_NAME%%:*} (got '$host')" ;;
    esac
    case "${host,,}" in
      *example.com*) [ "$ALLOW_EXAMPLE_DOMAIN" = true ] || die "${u}_HOST still uses example.com; set your own domain" ;;
    esac
  elif [ "$will_en" = 1 ]; then
    die "ENABLE_${u}=true needs ${u}_HOST (pass --host <subdomain>)"
  fi
  if [ -n "$port" ]; then
    [[ $port != *[[:cntrl:]]* ]] || die "${u}_PORT must not contain control characters"
    setting_value_ok port "$port" || die "${u}_PORT must be $_WANT (got '$port')"
    port="$((10#$port))"
  fi
  # Hostname uniqueness against core services and all other enabled clients.
  if [ "$will_en" = 1 ] && [ -n "$host" ]; then
    local hl="${host,,}" other oh
    local -A used_h=()
    used_h[${MATRIX_HOMESERVER_HOST,,}]="MATRIX_HOMESERVER_HOST"
    [ "$AUTH" != mas ] || [ -z "$MAS_HOST" ] || used_h[${MAS_HOST,,}]="MAS_HOST"
    [ "$ENABLE_CALLS" != true ] || [ -z "$CALLS_HOST" ] || used_h[${CALLS_HOST,,}]="CALLS_HOST"
    [ "$ENABLE_COTURN" != true ] || [ -z "$COTURN_HOST" ] || used_h[${COTURN_HOST,,}]="COTURN_HOST"
    [ "$ENABLE_WEBHOOKS" != true ] || [ -z "$WEBHOOKS_HOST" ] || used_h[${WEBHOOKS_HOST,,}]="WEBHOOKS_HOST"
    [ "$ENABLE_SYGNAL" != true ] || [ -z "$SYGNAL_HOST" ] || used_h[${SYGNAL_HOST,,}]="SYGNAL_HOST"
    [ "$ENABLE_NTFY" != true ] || [ -z "$NTFY_HOST" ] || used_h[${NTFY_HOST,,}]="NTFY_HOST"
    [ "$ENABLE_MAUBOT" != true ] || [ -z "$MAUBOT_HOST" ] || used_h[${MAUBOT_HOST,,}]="MAUBOT_HOST"
    for other in $KNOWN_CLIENTS; do
      [ "$other" != "$c" ] || continue
      client_enabled "$other" || continue
      oh="$(client_host "$other")"
      [ -z "$oh" ] || used_h[${oh,,}]="${other^^}_HOST"
    done
    if [ -n "${used_h[$hl]:-}" ]; then
      die "${u}_HOST=$host is already used by ${used_h[$hl]}: every enabled web client and core service needs its own unique subdomain"
    fi
  fi
  # Port uniqueness against all other enabled web roles (numeric comparison) and
  # direct host-published ports when PROXY_NETWORK is not used.
  if [ "$will_en" = 1 ] && [ -n "$port" ]; then
    local role rport rset
    for role in $(edge_roles); do
      [ "$role" != "$c" ] || continue
      rport="$(edge_port "$role")"
      if (( 10#$rport == 10#$port )); then
        rset="$(edge_port_setting "$role")"
        die "${u}_PORT=$port is already used by $rset ($role); pick another port with --port <port>"
      fi
    done
    if [ -z "$PROXY_NETWORK" ]; then
      if [ "$ENABLE_CALLS" = true ] && (( 10#$CALLS_TCP_PORT == 10#$port )); then
        die "${u}_PORT=$port collides with CALLS_TCP_PORT=$CALLS_TCP_PORT; pick another port with --port <port>"
      fi
      if [ "$ENABLE_COTURN" = true ] && (( 10#$COTURN_PORT == 10#$port )); then
        die "${u}_PORT=$port collides with COTURN_PORT=$COTURN_PORT; pick another port with --port <port>"
      fi
      case " $BRIDGES " in *" email "*)
        if (( 10#$BRIDGE_EMAIL_SMTP_PORT == 10#$port )); then
          die "${u}_PORT=$port collides with BRIDGE_EMAIL_SMTP_PORT=$BRIDGE_EMAIL_SMTP_PORT; pick another port with --port <port>"
        fi ;;
      esac
    fi
  fi
}

# Parse [--host <subdomain>] [--port <port>] into CLI_HOST / CLI_PORT.
CLI_HOST=""; CLI_PORT=""; CLI_HAS_HOST=0; CLI_HAS_PORT=0
client_parse_host_port() { # <usage> [args...]
  local usage_msg="$1"; shift
  CLI_HOST=""; CLI_PORT=""; CLI_HAS_HOST=0; CLI_HAS_PORT=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --host)
        [ $# -ge 2 ] || die "$usage_msg"
        case "$2" in ""|-*) die "--host requires a hostname value" ;; esac
        CLI_HOST="$2"; CLI_HAS_HOST=1; shift 2 ;;
      --host=*)
        CLI_HOST="${1#--host=}"; CLI_HAS_HOST=1
        case "$CLI_HOST" in ""|-*) die "--host requires a hostname value" ;; esac
        shift ;;
      --port)
        [ $# -ge 2 ] || die "$usage_msg"
        case "$2" in ""|-*) die "--port requires a port number" ;; esac
        CLI_PORT="$2"; CLI_HAS_PORT=1; shift 2 ;;
      --port=*)
        CLI_PORT="${1#--port=}"; CLI_HAS_PORT=1
        case "$CLI_PORT" in ""|-*) die "--port requires a port number" ;; esac
        shift ;;
      *) die "$usage_msg" ;;
    esac
  done
}

# Inspect container status of all web clients (best-effort, works without Docker
# or running stack). Populates CLI_CT_STATE, CLI_CT_HEALTH, CLI_CT_IMG.
declare -A CLI_CT_STATE=() CLI_CT_HEALTH=() CLI_CT_IMG=()
client_inspect_containers() {
  CLI_CT_STATE=(); CLI_CT_HEALTH=(); CLI_CT_IMG=()
  command -v docker >/dev/null 2>&1 || return 0
  local ids svc st health img
  ids="$(docker ps -aq --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" 2>/dev/null || true)"
  [ -n "$ids" ] || return 0
  # shellcheck disable=SC2086
  while IFS='|' read -r svc st health img; do
    [ -n "$svc" ] || continue
    case " $KNOWN_CLIENTS " in
      *" $svc "*)
        CLI_CT_STATE[$svc]="$st"
        CLI_CT_HEALTH[$svc]="$health"
        CLI_CT_IMG[$svc]="$img" ;;
    esac
  done < <(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}|{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.Config.Image}}' $ids 2>/dev/null || true)
}

# Read-only resolved image and version for a client (never pulls or writes).
client_display_version_image() { # <client> -> sets CLI_VER, CLI_IMG
  local c="$1" key="" img="" ver="" tag="" set_img set_ver
  CLI_VER=""; CLI_IMG=""
  set_img="$(client_set_image "$c")"
  set_ver="$(client_set_version "$c")"
  if [ "$c" = commet ]; then
    CLI_IMG="${CLI_CT_IMG[commet]:-}"
    [ -n "$CLI_IMG" ] || CLI_IMG="$set_img"
    [ -n "$CLI_IMG" ] || CLI_IMG="$(lock_get nginx 2>/dev/null || true)"
    [ -n "$CLI_IMG" ] || CLI_IMG="$(manifest_get nginx 2>/dev/null || true)"
    CLI_VER="$(commet_current_version 2>/dev/null || true)"
    [ -n "$CLI_VER" ] || CLI_VER="$set_ver"
    if [ -z "$CLI_VER" ] && [ -f "$RELEASE_FILE" ]; then
      release_meta_load 2>/dev/null || true
      CLI_VER="$RELEASE_COMMET_VERSION"
    fi
    return 0
  fi
  key="$(client_lock_key "$c")"
  img="${CLI_CT_IMG[$c]:-}"
  if [ -z "$img" ]; then
    if [ -n "$set_img" ]; then img="$set_img"
    elif [ -n "$set_ver" ]; then img="$(client_repo "$c"):$set_ver"
    else
      img="$(lock_get "$key" 2>/dev/null || true)"
      [ -n "$img" ] || img="$(manifest_get "$key" 2>/dev/null || true)"
    fi
  fi
  CLI_IMG="$img"
  if [ -n "$img" ]; then
    if command -v docker >/dev/null 2>&1; then
      ver="$(local_version "$img" 2>/dev/null || true)"
    fi
    if [ -z "$ver" ]; then
      tag="$(ref_tag "$img")"
      case "$tag" in ""|latest) ;; *) ver="$tag" ;; esac
    fi
  fi
  [ -n "$ver" ] || ver="$set_ver"
  CLI_VER="$ver"
}

client_list() {
  local want_json=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) want_json=1; shift ;;
      -h|--help|help) echo "usage: eigenmatrix client list [--json]"; return 0 ;;
      *) die "usage: eigenmatrix client list [--json]" ;;
    esac
  done
  client_inspect_containers
  local c en inst run hlth h p target items=""
  if [ "$want_json" = 0 ]; then
    printf "%-13s %-8s %-10s %-8s %-8s %-28s %-6s %s\n" CLIENT ENABLED INSTALLED RUNNING HEALTHY HOST PORT VERSION
  else
    mask_load
  fi
  for c in $KNOWN_CLIENTS; do
    en=0; ! client_enabled "$c" || en=1
    inst=0
    if [ -n "${CLI_CT_STATE[$c]:-}" ]; then
      inst=1
    elif [ "$c" = commet ]; then
      [ -n "$(commet_current_version 2>/dev/null || true)" ] && inst=1
    elif [ -f "$(client_data_dir "$c")/config.json" ]; then
      inst=1
    fi
    run=0; hlth=0
    if [ "${CLI_CT_STATE[$c]:-}" = running ]; then
      run=1
      case "${CLI_CT_HEALTH[$c]:-}" in ""|healthy) hlth=1 ;; esac
    fi
    h="$(client_host "$c")"
    p="$(client_port "$c")"
    target="$(proxy_target "$c")"
    client_display_version_image "$c"
    if [ "$want_json" = 1 ]; then
      items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$c"), \"label\": $(json_str "$(client_label "$c")"), \"delivery\": $(json_str "$(client_delivery "$c")"), \"enabled\": $(json_bool "$en"), \"installed\": $(json_bool "$inst"), \"running\": $(json_bool "$run"), \"healthy\": $(json_bool "$hlth"), \"host\": $([ -n "$h" ] && json_str "$h" || echo null), \"port\": $((10#$p)), \"proxy_target\": $(json_str "$target"), \"version\": $([ -n "$CLI_VER" ] && json_mstr "$CLI_VER" || echo null), \"image\": $([ -n "$CLI_IMG" ] && json_mstr "$CLI_IMG" || echo null)}"
    else
      printf "%-13s %-8s %-10s %-8s %-8s %-28s %-6s %s\n" \
        "$c" \
        "$([ "$en" = 1 ] && echo yes || echo no)" \
        "$([ "$inst" = 1 ] && echo yes || echo no)" \
        "$([ "$run" = 1 ] && echo yes || echo no)" \
        "$([ "$hlth" = 1 ] && echo yes || echo no)" \
        "${h:--}" "$p" "$([ -n "$CLI_VER" ] && echo "$CLI_VER" || echo -)"
    fi
  done
  if [ "$want_json" = 1 ]; then
    json_write "{
  \"schema\": $JSON_SCHEMA,
  $(json_tool),
  \"clients\": [$items
  ]
}"
  fi
}

client_enable() {
  [ $# -ge 1 ] || die "usage: eigenmatrix client enable <name> [--host <subdomain>] [--port <port>]"
  local c="$1"; shift
  client_require_name "$c"
  client_parse_host_port "usage: eigenmatrix client enable <name> [--host <subdomain>] [--port <port>]" "$@"
  local u="${c^^}" host port
  host="$CLI_HOST"; [ "$CLI_HAS_HOST" = 1 ] || host="$(client_host "$c")"
  [ -n "$host" ] || host="$c.${MATRIX_SERVER_NAME%%:*}"
  port="$CLI_PORT"; [ "$CLI_HAS_PORT" = 1 ] || port="$(client_port "$c")"
  client_validate_target "$c" "$host" "$port" 1
  local ops=("set:ENABLE_${u}=true" "set:${u}_HOST=$host")
  [ "$CLI_HAS_PORT" != 1 ] || ops+=("set:${u}_PORT=$((10#$port))")
  config_env_apply "${ops[@]}"
  reload_config
  info "enabled web client '$c' ($(client_label "$c")) in $CONFIG_FILE"
  echo "  Host:          $host"
  echo "  Port:          $(client_port "$c")"
  echo "  Reverse proxy: https://$host  ->  $(proxy_target "$c")"
  echo "  Next step:     run 'eigenmatrix up' to start it (or 'eigenmatrix client install $c')"
}

client_install() {
  [ $# -ge 1 ] || die "usage: eigenmatrix client install <name> [--host <subdomain>] [--port <port>]"
  local c="$1"; shift
  client_require_name "$c"
  client_parse_host_port "usage: eigenmatrix client install <name> [--host <subdomain>] [--port <port>]" "$@"
  local u="${c^^}" host port
  host="$CLI_HOST"; [ "$CLI_HAS_HOST" = 1 ] || host="$(client_host "$c")"
  [ -n "$host" ] || host="$c.${MATRIX_SERVER_NAME%%:*}"
  port="$CLI_PORT"; [ "$CLI_HAS_PORT" = 1 ] || port="$(client_port "$c")"
  client_validate_target "$c" "$host" "$port" 1
  local ops=("set:ENABLE_${u}=true" "set:${u}_HOST=$host")
  [ "$CLI_HAS_PORT" != 1 ] || ops+=("set:${u}_PORT=$((10#$port))")
  config_env_apply "${ops[@]}"
  reload_config
  cmd_up
  cat <<EOF

Web client '$c' ($(client_label "$c")) is installed:
  DNS:           $host
  Reverse proxy: https://$host  ->  $(proxy_target "$c")
EOF
}

client_disable() {
  [ $# -eq 1 ] || die "usage: eigenmatrix client disable <name>"
  local c="$1" u="${1^^}"
  client_require_name "$c"
  config_env_apply "set:ENABLE_${u}=false"
  reload_config
  if initialised; then
    cmd_up
  fi
  info "disabled web client '$c' ($(client_label "$c")); host setting and files kept"
}

client_uninstall() {
  [ $# -ge 1 ] || die "usage: eigenmatrix client uninstall <name> [--purge] [--yes]"
  local c="$1"; shift
  client_require_name "$c"
  local purge=0 yes=0 u="${c^^}"
  while [ $# -gt 0 ]; do
    case "$1" in
      --purge) purge=1; shift ;;
      --yes) yes=1; shift ;;
      *) die "usage: eigenmatrix client uninstall <name> [--purge] [--yes]" ;;
    esac
  done
  if [ "$purge" = 1 ] && [ "$yes" = 0 ]; then
    if [ ! -t 0 ]; then
      die "client uninstall --purge needs --yes when not run at a terminal; nothing was changed"
    fi
    local ans=""
    printf "Remove %s and unset %s settings in %s? [y/N]: " "$(client_data_dir "$c")" "$c" "$CONFIG_FILE"
    IFS= read -r ans || die "aborted"
    case "${ans,,}" in y|yes) ;; *) die "aborted; nothing was changed" ;; esac
  fi
  local cdir rd rc
  cdir="$(client_data_dir "$c")"
  if [ "$purge" = 1 ]; then
    if [ "$c" != element ] && [ -L "$DATA_DIR/clients" ]; then
      die "refusing to purge '$c': $DATA_DIR/clients is a symbolic link"
    fi
    if [ -L "$cdir" ]; then
      die "refusing to remove $cdir: it is a symbolic link"
    fi
    if [ -e "$cdir" ]; then
      rd="$(realpath -e -- "$DATA_DIR" 2>/dev/null)" || die "cannot resolve DATA_DIR ($DATA_DIR)"
      rc="$(realpath -e -- "$cdir" 2>/dev/null)" || die "cannot resolve $cdir"
      case "$rc" in
        "$rd"/*) ;;
        *) die "refusing to remove $cdir: canonical path '$rc' is outside DATA_DIR ('$rd')" ;;
      esac
    fi
  fi
  config_env_apply "set:ENABLE_${u}=false"
  reload_config
  if initialised; then
    cmd_up
  fi
  if [ "$purge" = 1 ]; then
    if [ "$c" != element ] && [ -L "$DATA_DIR/clients" ]; then
      die "refusing to purge '$c': $DATA_DIR/clients is a symbolic link"
    fi
    if [ -L "$cdir" ]; then
      die "refusing to remove $cdir: it is a symbolic link"
    fi
    if [ -e "$cdir" ]; then
      rd="$(realpath -e -- "$DATA_DIR" 2>/dev/null)" || die "cannot resolve DATA_DIR ($DATA_DIR)"
      rc="$(realpath -e -- "$cdir" 2>/dev/null)" || die "cannot resolve $cdir"
      case "$rc" in
        "$rd"/*) rm -rf -- "$cdir" || die "could not remove $cdir" ;;
        *) die "refusing to remove $cdir: canonical path '$rc' is outside DATA_DIR ('$rd')" ;;
      esac
    fi
    if [ "$c" = element ]; then
      # ENABLE_ELEMENT defaults to true, so keep it explicitly false when purged.
      config_env_apply "set:ENABLE_ELEMENT=false" "unset:ELEMENT_HOST" "unset:ELEMENT_PORT"
    else
      config_env_apply "unset:ENABLE_${u}" "unset:${u}_HOST" "unset:${u}_PORT"
    fi
    reload_config
    info "uninstalled and purged web client '$c' ($(client_label "$c"))"
  else
    info "uninstalled web client '$c' ($(client_label "$c")); run with --purge to remove data and config entries"
  fi
}

client_configure() {
  [ $# -ge 1 ] || die "usage: eigenmatrix client configure <name> [--host <subdomain>] [--port <port>]"
  local c="$1"; shift
  client_require_name "$c"
  client_parse_host_port "usage: eigenmatrix client configure <name> [--host <subdomain>] [--port <port>]" "$@"
  local u="${c^^}" host port
  if [ "$CLI_HAS_HOST" = 0 ] && [ "$CLI_HAS_PORT" = 0 ]; then
    client_inspect_containers
    client_display_version_image "$c"
    echo "Client:        $c ($(client_label "$c"))"
    echo "Delivery:      $(client_delivery "$c")"
    echo "Enabled:       $(client_enabled "$c" && echo true || echo false)"
    echo "Host:          $(client_host "$c" | sed 's/^$/(not set)/')"
    echo "Port:          $(client_port "$c")"
    echo "Proxy target:  $(proxy_target "$c")"
    echo "Version:       $([ -n "$CLI_VER" ] && echo "$CLI_VER" || echo -)"
    echo "Image:         $([ -n "$CLI_IMG" ] && echo "$CLI_IMG" || echo -)"
    echo "Data dir:      $(client_data_dir "$c")"
    echo "Custom JSON:   $CUSTOM_DIR/$c.json"
    return 0
  fi
  host="$CLI_HOST"; [ "$CLI_HAS_HOST" = 1 ] || host="$(client_host "$c")"
  port="$CLI_PORT"; [ "$CLI_HAS_PORT" = 1 ] || port="$(client_port "$c")"
  client_validate_target "$c" "$host" "$port" "$(client_enabled "$c" && echo 1 || echo 0)"
  local ops=()
  [ "$CLI_HAS_HOST" != 1 ] || ops+=("set:${u}_HOST=$host")
  [ "$CLI_HAS_PORT" != 1 ] || ops+=("set:${u}_PORT=$((10#$port))")
  config_env_apply "${ops[@]}"
  reload_config
  info "updated web client '$c' configuration in $CONFIG_FILE"
  if client_enabled "$c" && initialised && [ -n "$(compose ps -q 2>/dev/null || true)" ]; then
    cmd_up
  fi
  echo "  Host:          $(client_host "$c")"
  echo "  Port:          $(client_port "$c")"
  echo "  Reverse proxy: https://$(client_host "$c")  ->  $(proxy_target "$c")"
}

client_update() {
  local target_c="" c key cur man cmp_rc out any=0 pinned=""
  local -a targets=() lock_keys=()
  if [ $# -gt 1 ]; then die "usage: eigenmatrix client update [<name>]"; fi
  if [ $# -eq 1 ]; then
    target_c="$1"
    client_require_name "$target_c"
    client_enabled "$target_c" || die "web client '$target_c' is not enabled (enable or install it first)"
    targets=("$target_c")
  else
    for c in $KNOWN_CLIENTS; do
      ! client_enabled "$c" || targets+=("$c")
    done
    [ "${#targets[@]}" -gt 0 ] || die "no web clients are enabled"
  fi
  check_tools
  initialised || die "not set up yet; run 'eigenmatrix up' first"
  check_network_subnet
  ensure_secrets
  [ "$UPDATE_CHANNEL" != release ] || [ -f "$MANIFEST_FILE" ] || die "component manifest $MANIFEST_FILE does not exist"

  for c in "${targets[@]}"; do
    [ "$c" != commet ] || continue
    key="$(client_lock_key "$c")"
    if key_pinned "$key"; then
      pinned="$pinned $c"
    else
      lock_keys+=("$key")
    fi
  done
  [ -z "$pinned" ] || info "pinned in $CONFIG_FILE, left alone:${pinned}"

  if [ "${#lock_keys[@]}" -gt 0 ]; then
    touch "$LOCK_FILE"
    UPDATE_SAVED="$LOCK_FILE.before-update"
    cp "$LOCK_FILE" "$UPDATE_SAVED"
    trap update_abort EXIT
    trap 'exit 130' INT; trap 'exit 143' TERM
    if [ "$UPDATE_CHANNEL" = release ]; then
      for key in "${lock_keys[@]}"; do
        cur="$(lock_get_in "$UPDATE_SAVED" "$key")"
        man="$(manifest_get "$key")"
        if [ -z "$man" ] || [ -z "$cur" ]; then
          lock_forget "$key"
          continue
        fi
        cmp_rc=0; ref_compare "$cur" "$man" || cmp_rc=$?
        if [ "$cmp_rc" = 3 ] && ! docker image inspect "$man" >/dev/null 2>&1; then
          local cur_v=""
          cur_v="$(local_version "$cur")"; [ -n "$cur_v" ] || cur_v="$(ref_tag "$cur")"
          if ref_floating_tag "$man" || [ -z "$cur_v" ]; then
            out="$(docker pull -q "$man" 2>&1 >/dev/null)" || die "could not pull $man: ${out:-docker gave no reason}"
            cmp_rc=0; ref_compare "$cur" "$man" || cmp_rc=$?
          fi
        fi
        case "$cmp_rc" in
          0) ;;
          1) lock_forget "$key" ;;
          *) info "$key: ahead of this release; kept until a release catches up" ;;
        esac
      done
    else
      for key in "${lock_keys[@]}"; do lock_forget "$key"; done
    fi
    SYNAPSE_IMAGE=""; ELEMENT_IMAGE=""; CLIENT_IMAGE=()
    resolve_versions
    trap - EXIT INT TERM
    if ! same_lock "$UPDATE_SAVED" "$LOCK_FILE"; then
      info "client image changes:"
      print_lock_changes "$UPDATE_SAVED" "$LOCK_FILE" "${lock_keys[@]}"
      cp "$UPDATE_SAVED" "$PREVIOUS_LOCK"
      any=1
    fi
    rm -f "$UPDATE_SAVED"; UPDATE_SAVED=""
  fi

  for c in "${targets[@]}"; do
    [ "$c" = commet ] || continue
    if [ -n "$SET_COMMET_VERSION" ]; then
      info "commet: pinned via COMMET_VERSION=$SET_COMMET_VERSION; left alone"
      continue
    fi
    release_meta_load
    local ccur=""
    ccur="$(commet_current_version 2>/dev/null || true)"
    if [ "$ccur" != "$RELEASE_COMMET_VERSION" ]; then
      info "updating Commet Web static bundle: ${ccur:-(none)} -> $RELEASE_COMMET_VERSION"
      commet_bundle_ensure update
      any=1
    fi
  done

  if [ "$any" = 0 ]; then
    info "requested web client(s) are already up to date; nothing to apply"
    return 0
  fi
  reload_config
  cmd_up
}

client_rollback() {
  local target_c="" c key any=0
  local -a targets=() lock_keys=()
  if [ $# -gt 1 ]; then die "usage: eigenmatrix client rollback [<name>]"; fi
  if [ $# -eq 1 ]; then
    target_c="$1"
    client_require_name "$target_c"
    client_enabled "$target_c" || die "web client '$target_c' is not enabled"
    targets=("$target_c")
  else
    for c in $KNOWN_CLIENTS; do
      ! client_enabled "$c" || targets+=("$c")
    done
    [ "${#targets[@]}" -gt 0 ] || die "no web clients are enabled"
  fi
  check_tools
  initialised || die "not set up yet; run 'eigenmatrix up' first"
  check_network_subnet
  ensure_secrets

  for c in "${targets[@]}"; do
    if [ "$c" = commet ]; then
      continue
    fi
    key="$(client_lock_key "$c")"
    if key_pinned "$key"; then
      info "$c: pinned in $CONFIG_FILE; left alone"
      continue
    fi
    lock_keys+=("$key")
  done

  if [ "${#lock_keys[@]}" -gt 0 ] && [ -f "$PREVIOUS_LOCK" ]; then
    local cur_v prev_v new_cur new_prev swap_any=0
    new_cur="$LOCK_FILE.client-rb"
    new_prev="$PREVIOUS_LOCK.client-rb"
    cp "$LOCK_FILE" "$new_cur" 2>/dev/null || : > "$new_cur"
    cp "$PREVIOUS_LOCK" "$new_prev"
    for key in "${lock_keys[@]}"; do
      cur_v="$(lock_get_in "$new_cur" "$key")"
      prev_v="$(lock_get_in "$new_prev" "$key")"
      [ -n "$prev_v" ] && [ "$prev_v" != "$cur_v" ] || continue
      { grep -v "^$key=" "$new_cur" 2>/dev/null || true; echo "$key=$prev_v"; } > "$new_cur.tmp" && mv -f "$new_cur.tmp" "$new_cur"
      if [ -n "$cur_v" ]; then
        { grep -v "^$key=" "$new_prev" 2>/dev/null || true; echo "$key=$cur_v"; } > "$new_prev.tmp" && mv -f "$new_prev.tmp" "$new_prev"
      fi
      swap_any=1
    done
    if [ "$swap_any" = 1 ]; then
      info "rolling back client image(s):"
      print_lock_changes "$LOCK_FILE" "$new_cur" "${lock_keys[@]}"
      mv -f "$new_cur" "$LOCK_FILE"
      mv -f "$new_prev" "$PREVIOUS_LOCK"
      any=1
    else
      rm -f "$new_cur" "$new_prev"
    fi
  fi

  for c in "${targets[@]}"; do
    [ "$c" = commet ] || continue
    if [ -n "$(commet_previous_version 2>/dev/null || true)" ]; then
      commet_bundle_rollback
      any=1
    elif [ "$target_c" = commet ]; then
      die "no previous Commet Web bundle version is available to roll back to"
    fi
  done

  if [ "$any" = 0 ]; then
    die "nothing to roll back for the requested web client(s) (no previous version recorded)"
  fi
  reload_config
  cmd_up
}

cmd_client() {
  local sub="${1:-}"
  if [ -z "$sub" ] || [ "$sub" = -h ] || [ "$sub" = --help ] || [ "$sub" = help ]; then
    echo "$CLIENT_USAGE"
    return 0
  fi
  shift
  case "$sub" in
    list)      client_list "$@" ;;
    enable)    client_enable "$@" ;;
    install)   client_install "$@" ;;
    disable)   client_disable "$@" ;;
    uninstall) client_uninstall "$@" ;;
    configure) client_configure "$@" ;;
    update)    client_update "$@" ;;
    rollback)  client_rollback "$@" ;;
    *)         die "$CLIENT_USAGE" ;;
  esac
}

# --------------------------------------------------------------- topology ----

TOPOLOGY_USAGE="usage: eigenmatrix topology <list [--json] | status [--json] | recommend [options] [--json] | set <preset|custom|custom:<name>> [options] [--dry-run] | details [--json] | save-custom <name> | delete-custom <name>>"

# Collect saved custom topology names from DATA_DIR/topologies/*.json (sorted).
topology_saved_custom_names() {
  local dir="${DATA_DIR:-}/topologies" f base
  [ -n "${DATA_DIR:-}" ] && [ -d "$dir" ] && [ ! -L "$dir" ] || return 0
  for f in "$dir"/*.json; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    base="${f##*/}"
    base="${base%.json}"
    topology_custom_name_ok "$base" || continue
    echo "$base"
  done | LC_ALL=C sort
}

topology_list() {
  local as_json=0 arg
  for arg in "$@"; do
    case "$arg" in
      --json) as_json=1 ;;
      -h|--help|help) echo "usage: eigenmatrix topology list [--json]"; return 0 ;;
      *) die "usage: eigenmatrix topology list [--json]" ;;
    esac
  done
  topology_registry_load
  local saved_names=() sn
  while IFS= read -r sn; do
    [ -n "$sn" ] && saved_names+=("$sn")
  done < <(topology_saved_custom_names)

  if [ "$as_json" = 1 ]; then
    local roles_json presets_json saved_json="" first=1 r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg wtot
    roles_json="$(topology_registry_json_member worker_roles)"
    presets_json="$(topology_registry_json_member presets)"
    local c_src c_swm c_cpmin c_cpmax
    for sn in ${saved_names[@]+"${saved_names[@]}"}; do
      topology_custom_load "$sn" 1 || continue
      IFS=: read -r r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg <<<"$CUSTOM_TOPO_ROLES"
      wtot=$(( r_gen + r_cli + r_fr + r_fs + r_ep + r_med + r_as + r_bg ))
      c_src="$CUSTOM_TOPO_SOURCE"; [ -n "$c_src" ] || c_src="custom"
      c_swm="$CUSTOM_TOPO_SWMODE"; [ -n "$c_swm" ] || c_swm="auto"
      c_cpmin="$CUSTOM_TOPO_CP_MIN"; [ -n "$c_cpmin" ] || c_cpmin="5"
      c_cpmax="$CUSTOM_TOPO_CP_MAX"; [ -n "$c_cpmax" ] || c_cpmax="auto"
      [ "$first" = 1 ] || saved_json+=", "
      first=0
      saved_json+="{"
      saved_json+="\"id\": $(json_str "custom:$sn")"
      saved_json+=", \"name\": $(json_str "$sn")"
      saved_json+=", \"source_topology\": $(json_str "$c_src")"
      saved_json+=", \"saved_at\": $([ -n "$CUSTOM_TOPO_SAVED_AT" ] && json_str "$CUSTOM_TOPO_SAVED_AT" || echo null)"
      saved_json+=", \"requires_redis\": $(json_bool "$([ "$wtot" -gt 0 ] && echo 1 || echo 0)")"
      saved_json+=", \"worker_count\": $wtot"
      saved_json+=", \"roles\": {\"generic\": $r_gen, \"client\": $r_cli, \"federation_reader\": $r_fr, \"federation_sender\": $r_fs, \"event_persister\": $r_ep, \"media\": $r_med, \"appservice\": $r_as, \"background\": $r_bg}"
      saved_json+=", \"stream_writers_mode\": $(json_str "$c_swm")"
      saved_json+=", \"db_cp_min\": $(json_num "$c_cpmin")"
      saved_json+=", \"db_cp_max\": $(json_str "$c_cpmax")"
      saved_json+="}"
    done
    local doc
    doc="$(cat <<EOF
{"schema": $JSON_SCHEMA, $(json_tool), "ok": true, "registry_revision": $(json_str "$TOPOLOGY_REGISTRY_REVISION"), "min_synapse_version": $(json_str "$TOPOLOGY_MIN_SYNAPSE"), "worker_roles": $roles_json, "presets": $presets_json, "saved_custom": [$saved_json]}
EOF
)"
    json_write_masked "$doc"
    return 0
  fi

  echo "Synapse worker topology presets (registry revision $TOPOLOGY_REGISTRY_REVISION, min Synapse $TOPOLOGY_MIN_SYNAPSE):"
  echo
  printf '  %-16s %-8s %-6s %-13s %s\n' "PRESET" "WORKERS" "REDIS" "EST. RAM" "SUMMARY"
  printf '  %-16s %-8s %-6s %-13s %s\n' "------" "-------" "-----" "--------" "-------"
  local pid r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg wtot ram_str req_str
  for pid in "${TOPOLOGY_PRESET_ORDER[@]}"; do
    IFS=: read -r r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg <<<"${TOPO_PRESET_ROLES[$pid]}"
    wtot=$(( r_gen + r_cli + r_fr + r_fs + r_ep + r_med + r_as + r_bg ))
    if [ "$pid" = custom ]; then
      wtot="0-16"
      req_str="auto"
    elif [ "${TOPO_PRESET_REDIS[$pid]}" = true ]; then
      req_str="yes"
    else
      req_str="no"
    fi
    ram_str="${TOPO_PRESET_RAM_MIN[$pid]}-${TOPO_PRESET_RAM_MAX[$pid]}M"
    printf '  %-16s %-8s %-6s %-13s %s\n' "$pid" "$wtot" "$req_str" "$ram_str" "${TOPO_PRESET_SUMMARY[$pid]}"
  done
  if [ "${#saved_names[@]}" -gt 0 ]; then
    echo
    echo "Saved custom topologies ($DATA_DIR/topologies/):"
    local c_src
    for sn in "${saved_names[@]}"; do
      if topology_custom_load "$sn" 1; then
        IFS=: read -r r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg <<<"$CUSTOM_TOPO_ROLES"
        wtot=$(( r_gen + r_cli + r_fr + r_fs + r_ep + r_med + r_as + r_bg ))
        c_src="$CUSTOM_TOPO_SOURCE"; [ -n "$c_src" ] || c_src="custom"
        printf '  %-24s %s workers (source: %s)\n' "custom:$sn" "$wtot" "$c_src"
      fi
    done
  fi
}

topology_details() {
  local as_json=0 arg
  for arg in "$@"; do
    case "$arg" in
      --json) as_json=1 ;;
      -h|--help|help) echo "usage: eigenmatrix topology details [--json]"; return 0 ;;
      *) die "usage: eigenmatrix topology details [--json]" ;;
    esac
  done
  local wcount we=0 rreq=0 rmode="$EFF_REDIS_MODE" rhost="null" rport="null" rlm=0
  wcount="$(synapse_worker_count)"
  if synapse_workers_enabled; then we=1; fi
  if [ -n "$EFF_REDIS_REQUIRED_BY" ]; then rreq=1; fi
  if redis_managed; then rlm=1; fi
  mask_load
  if [ -n "$EFF_REDIS_HOST" ]; then rhost="$(json_mstr "$EFF_REDIS_HOST")"; fi
  if [ -n "$EFF_REDIS_PORT" ]; then rport="$EFF_REDIS_PORT"; fi
  local req_by=() ritem
  while IFS= read -r ritem; do
    [ -n "$ritem" ] && req_by+=("$ritem")
  done < <(redis_required_by)

  local proc_count=$(( 1 + wcount ))
  local proj_conns=$(( proc_count * EFF_DB_CP_MAX ))
  pg_connection_budget

  if [ "$as_json" = 1 ]; then
    local svcs_json="" imap_json="" sw_json="" first=1 svc wname wapp wport wrole wmedia
    # Main Synapse service
    svcs_json="{\"name\": \"synapse\", \"role\": \"main\", \"worker_name\": \"main\", \"app\": \"synapse.app.homeserver\", \"health_port\": 8008, \"replication_port\": $([ "$we" = 1 ] && echo 9093 || echo null), \"mounts_media\": true, \"config_file\": \"synapse/homeserver.yaml\"}"
    if [ "$we" = 1 ]; then
      imap_json="\"main\": {\"host\": \"synapse\", \"port\": 9093}"
    fi
    for svc in $(synapse_worker_services); do
      wname="$(synapse_worker_name "$svc")"
      wapp="$(synapse_worker_app "$svc")"
      wport="$(synapse_worker_health_port "$svc")"
      wrole="$(synapse_worker_role "$svc")"
      wmedia=false
      [ "$svc" != synapse-media-worker ] || wmedia=true
      svcs_json+=", {\"name\": $(json_str "$svc"), \"role\": $(json_str "$wrole"), \"worker_name\": $(json_str "$wname"), \"app\": $(json_str "$wapp"), \"health_port\": $wport, \"replication_port\": 9093, \"mounts_media\": $wmedia, \"config_file\": $(json_str "workers/$wname.yaml")}"
      imap_json+=", $(json_str "$wname"): {\"host\": $(json_str "$svc"), \"port\": 9093}"
    done

    local sw_stream sw_rest sw_item sw_arr
    first=1
    while IFS=' ' read -r sw_stream sw_rest; do
      [ -n "$sw_stream" ] || continue
      sw_arr=()
      for sw_item in $sw_rest; do sw_arr+=("$sw_item"); done
      [ "$first" = 1 ] || sw_json+=", "
      first=0
      sw_json+="$(json_str "$sw_stream"): $(json_str_array "${sw_arr[@]}")"
    done < <(synapse_stream_writers)

    local fs_arr=() fsn
    while IFS= read -r fsn; do
      [ -n "$fsn" ] && fs_arr+=("$fsn")
    done < <(synapse_federation_sender_names)

    local d_bg="null" d_ud="null" d_as="null" d_push=() d_med="null" dk dv
    [ "$EFF_MEDIA_WORKER" != true ] || d_med='"media_repository"'
    while IFS=' ' read -r dk dv; do
      [ -n "$dk" ] || continue
      case "$dk" in
        run_background_tasks_on) d_bg="$(json_str "$dv")" ;;
        update_user_directory_from_worker) d_ud="$(json_str "$dv")" ;;
        notify_appservices_from_worker) d_as="$(json_str "$dv")" ;;
        pusher_instances) d_push+=("$dv") ;;
      esac
    done < <(synapse_worker_duties)

    local doc
    doc="$(cat <<EOF
{"schema": $JSON_SCHEMA, $(json_tool), "ok": true, "topology": {"id": $(json_str "$EFF_TOPOLOGY_ID"), "origin": $(json_str "$EFF_TOPOLOGY_ORIGIN"), "revision": $(json_str "$EFF_TOPOLOGY_REVISION"), "stream_writers_mode": $(json_str "$EFF_STREAM_WRITERS_MODE"), "workers_enabled": $(json_bool "$we"), "worker_count": $wcount}, "roles": {"generic": $EFF_GENERIC_WORKERS, "client": $EFF_CLIENT_WORKERS, "federation_reader": $EFF_FED_READERS, "federation_sender": $EFF_FED_SENDERS, "event_persister": $EFF_EVENT_PERSISTERS, "media": $([ "$EFF_MEDIA_WORKER" = true ] && echo 1 || echo 0), "appservice": $([ "$EFF_APPSERVICE_WORKER" = true ] && echo 1 || echo 0), "background": $([ "$EFF_BACKGROUND_WORKER" = true ] && echo 1 || echo 0)}, "redis": {"required": $(json_bool "$rreq"), "required_by": $(json_str_array ${req_by[@]+"${req_by[@]}"}), "mode": $(json_str "$rmode"), "configured_mode": $(json_str "$REDIS_MODE"), "explicit": $(json_bool "$REDIS_EXPLICIT"), "lifecycle_managed": $(json_bool "$rlm"), "host": $rhost, "port": $rport, "db": $(redis_external && echo "$REDIS_DB" || echo 0), "tls_enabled": $(json_bool "$EFF_REDIS_TLS"), "persistence": $(redis_managed && json_str "$VALKEY_PERSISTENCE" || echo null), "network": $(redis_external && [ -n "$REDIS_NETWORK" ] && json_str "$REDIS_NETWORK" || echo null)}, "database": {"mode": $(json_str "$DATABASE"), "cp_min": $EFF_DB_CP_MIN, "cp_max": $EFF_DB_CP_MAX, "synapse_process_count": $proc_count, "projected_synapse_conns": $proj_conns, "projected_total_conns": $PG_BUDGET_TOTAL, "budget": {"synapse_main": $PG_BUDGET_SYNAPSE_MAIN, "workers": $PG_BUDGET_WORKERS, "mas": $PG_BUDGET_MAS, "maubot": $PG_BUDGET_MAUBOT, "bridges": $PG_BUDGET_BRIDGES, "reserve": $PG_BUDGET_RESERVE, "total": $PG_BUDGET_TOTAL}}, "limits": {"main_mem_limit": $([ -n "$EFF_MAIN_MEM_LIMIT" ] && json_str "$EFF_MAIN_MEM_LIMIT" || echo null), "worker_mem_limit": $([ -n "$EFF_WORKER_MEM_LIMIT" ] && json_str "$EFF_WORKER_MEM_LIMIT" || echo null), "worker_cpus": $([ -n "$EFF_WORKER_CPUS" ] && json_str "$EFF_WORKER_CPUS" || echo null)}, "services": [$svcs_json], "instance_map": {$imap_json}, "stream_writers": {$sw_json}, "duties": {"federation_sender_instances": $(json_str_array ${fs_arr[@]+"${fs_arr[@]}"}), "outbound_federation_restricted_to": $(json_str_array ${fs_arr[@]+"${fs_arr[@]}"}), "run_background_tasks_on": $d_bg, "update_user_directory_from_worker": $d_ud, "notify_appservices_from_worker": $d_as, "pusher_instances": $(json_str_array ${d_push[@]+"${d_push[@]}"}), "media_instance_running_background_jobs": $d_med}}
EOF
)"
    json_write_masked "$doc"
    return 0
  fi

  {
    echo "Synapse Worker Topology Details (read-only, secrets redacted):"
    echo "  topology:           $EFF_TOPOLOGY_ID (origin: $EFF_TOPOLOGY_ORIGIN, revision: $EFF_TOPOLOGY_REVISION)"
    echo "  workers:            $wcount total (generic=$EFF_GENERIC_WORKERS, client=$EFF_CLIENT_WORKERS, fed_reader=$EFF_FED_READERS, fed_sender=$EFF_FED_SENDERS, event_persister=$EFF_EVENT_PERSISTERS, media=$EFF_MEDIA_WORKER, appservice=$EFF_APPSERVICE_WORKER, background=$EFF_BACKGROUND_WORKER)"
    echo "  stream_writers_mode: $EFF_STREAM_WRITERS_MODE"
    echo "  redis:              mode=$rmode (configured=$REDIS_MODE, explicit=$REDIS_EXPLICIT, required=$([ "$rreq" = 1 ] && echo yes || echo no)$([ "${#req_by[@]}" -gt 0 ] && printf ', required_by=%s' "${req_by[*]}")$([ -n "$EFF_REDIS_HOST" ] && printf ', endpoint=%s:%s' "$EFF_REDIS_HOST" "$EFF_REDIS_PORT")$(redis_external && printf ', tls=%s, db=%s' "$EFF_REDIS_TLS" "$REDIS_DB")$(redis_managed && printf ', persistence=%s, maxmemory=%s' "$VALKEY_PERSISTENCE" "$EFF_VALKEY_MAXMEMORY"))"
    echo "  database pool:      cp_min=$EFF_DB_CP_MIN, cp_max=$EFF_DB_CP_MAX ($proc_count Synapse process(es), Synapse max $proj_conns, stack total budget $PG_BUDGET_TOTAL)"
    local mm="$EFF_MAIN_MEM_LIMIT" wm="$EFF_WORKER_MEM_LIMIT" wc="$EFF_WORKER_CPUS"
    [ -n "$mm" ] || mm="unlimited"
    [ -n "$wm" ] || wm="unlimited"
    [ -n "$wc" ] || wc="unlimited"
    echo "  resource limits:    main_mem=$mm, worker_mem=$wm, worker_cpus=$wc"
    echo
    echo "Derived services:"
    printf '  %-28s %-18s %-18s %-6s %s\n' "SERVICE" "ROLE" "WORKER_NAME" "PORT" "APP"
    printf '  %-28s %-18s %-18s %-6s %s\n' "synapse" "main" "main" "8008" "synapse.app.homeserver"
    local svc
    for svc in $(synapse_worker_services); do
      printf '  %-28s %-18s %-18s %-6s %s\n' "$svc" "$(synapse_worker_role "$svc")" "$(synapse_worker_name "$svc")" "$(synapse_worker_health_port "$svc")" "$(synapse_worker_app "$svc")"
    done
    if [ "$we" = 1 ]; then
      echo
      echo "Derived instance_map:"
      echo "  main -> synapse:9093"
      for svc in $(synapse_worker_services); do
        echo "  $(synapse_worker_name "$svc") -> $svc:9093"
      done
      local sw_out
      sw_out="$(synapse_stream_writers)"
      if [ -n "$sw_out" ]; then
        echo
        echo "Derived stream_writers:"
        local sw_s sw_r
        while IFS=' ' read -r sw_s sw_r; do
          [ -n "$sw_s" ] || continue
          echo "  $sw_s: $sw_r"
        done <<<"$sw_out"
      fi
    fi
  } | secret_mask
}

topology_save_custom() {
  local name="${1:-}"
  if [ "$#" -ne 1 ] || [ "$name" = -h ] || [ "$name" = --help ]; then
    die "usage: eigenmatrix topology save-custom <name>"
  fi
  topology_custom_name_ok "$name" \
    || die "invalid custom topology name '$name' (use lower-case letters, digits, '-' and '_', up to 32 characters)"
  case "$name" in
    standard|lightweight|client|federation|media|bridge|balanced|high-throughput|custom)
      die "cannot name a saved custom topology '$name': that name is reserved for a built-in preset" ;;
  esac
  local dir="$DATA_DIR/topologies" f now
  [ ! -L "$dir" ] || die "refusing $dir: it is a symbolic link"
  ensure_dir "$DATA_DIR" "$dir"
  f="$dir/$name.json"
  [ ! -L "$f" ] || die "refusing $f: it is a symbolic link"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local wm="$EFF_WORKER_MEM_LIMIT" mm="$EFF_MAIN_MEM_LIMIT" wc="$EFF_WORKER_CPUS"
  [ -n "$wm" ] || wm="-"
  [ -n "$mm" ] || mm="-"
  [ -n "$wc" ] || wc="-"
  local save_swmode="$EFF_STREAM_WRITERS_MODE" save_origin_preset=""
  if [ "$save_swmode" = auto ] && [ "$EFF_BACKGROUND_WORKER" = true ]; then
    case "$EFF_TOPOLOGY_ID" in
      client|balanced|high-throughput) save_swmode="offload" ;;
    esac
  fi
  if [ "$EFF_TOPOLOGY_ID" = lightweight ] || [ "$EFF_PRESET_ORIGIN" = lightweight ]; then
    save_origin_preset="lightweight"
  fi
  write_file "$f" <<EOF
{
  "schema": 1,
  "name": $(json_str "$name"),
  "source_topology": $(json_str "$EFF_TOPOLOGY_ID"),
  "origin_preset": $(json_str "$save_origin_preset"),
  "registry_revision": $(json_str "$EFF_TOPOLOGY_REVISION"),
  "saved_at": $(json_str "$now"),
  "roles": {
    "generic": $EFF_GENERIC_WORKERS,
    "client": $EFF_CLIENT_WORKERS,
    "federation_reader": $EFF_FED_READERS,
    "federation_sender": $EFF_FED_SENDERS,
    "event_persister": $EFF_EVENT_PERSISTERS,
    "media": $([ "$EFF_MEDIA_WORKER" = true ] && echo 1 || echo 0),
    "appservice": $([ "$EFF_APPSERVICE_WORKER" = true ] && echo 1 || echo 0),
    "background": $([ "$EFF_BACKGROUND_WORKER" = true ] && echo 1 || echo 0)
  },
  "stream_writers_mode": $(json_str "$save_swmode"),
  "db_cp_min": $EFF_DB_CP_MIN,
  "db_cp_max": $(json_str "$EFF_DB_CP_MAX_SETTING"),
  "worker_mem_limit": $(json_str "$wm"),
  "main_mem_limit": $(json_str "$mm"),
  "worker_cpus": $(json_str "$wc")
}
EOF
  info "saved custom topology 'custom:$name' to $f"
}

topology_delete_custom() {
  local name="${1:-}"
  if [ "$#" -ne 1 ] || [ "$name" = -h ] || [ "$name" = --help ]; then
    die "usage: eigenmatrix topology delete-custom <name>"
  fi
  topology_custom_name_ok "$name" \
    || die "invalid custom topology name '$name' (use lower-case letters, digits, '-' and '_', up to 32 characters)"
  if [ "$SYNAPSE_TOPOLOGY" = "custom:$name" ]; then
    die "cannot delete 'custom:$name': it is currently configured in $CONFIG_FILE; change SYNAPSE_TOPOLOGY first"
  fi
  local dir="$DATA_DIR/topologies" f
  [ ! -L "$dir" ] || die "refusing $dir: it is a symbolic link"
  f="$dir/$name.json"
  [ ! -L "$f" ] || die "refusing $f: it is a symbolic link"
  [ -f "$f" ] || die "saved custom topology 'custom:$name' not found at $f"
  rm -f -- "$f" || die "could not remove $f"
  info "deleted custom topology 'custom:$name'"
}

# Parse a Docker stats memory size (e.g. 128.5MiB, 1.2GiB, 42MB, 512kB) into integer bytes.
docker_size_bytes() { # <size>
  LC_ALL=C awk -v s="$1" 'BEGIN {
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
    if (match(s, /^[0-9]+(\.[0-9]+)?[[:space:]]*[kKMGTPE]?i?B$/)) {
      num = s; sub(/[^0-9.].*$/, "", num)
      unit = s; sub(/^[0-9.]+[[:space:]]*/, "", unit)
      mult = 1
      if (unit == "KiB") mult = 1024
      else if (unit == "MiB") mult = 1048576
      else if (unit == "GiB") mult = 1073741824
      else if (unit == "TiB") mult = 1099511627776
      else if (unit == "kB" || unit == "KB") mult = 1000
      else if (unit == "MB") mult = 1000000
      else if (unit == "GB") mult = 1000000000
      else if (unit == "TB") mult = 1000000000000
      printf "%.0f\n", (num + 0) * mult
    }
  }'
}

# Compare two decimal numbers: returns 0 if <a> <op> <b> (op: lt|le|gt|ge).
num_cmp() { # <a> <lt|le|gt|ge> <b>
  LC_ALL=C awk -v a="$1" -v op="$2" -v b="$3" 'BEGIN {
    av = a + 0; bv = b + 0
    if (op == "lt") exit !(av < bv)
    if (op == "le") exit !(av <= bv)
    if (op == "gt") exit !(av > bv)
    if (op == "ge") exit !(av >= bv)
    exit 1
  }'
}

# Cgroup-aware host hardware detection (works with or without config.env).
HW_LOGICAL_CPUS=""
HW_PHYSICAL_CORES=""
HW_CGROUP_CPU_LIMIT=""
HW_DETECTED_CPUS=""
HW_CPU_SOURCE="unavailable"
HW_TOTAL_RAM_BYTES=""
HW_AVAIL_RAM_BYTES=""
HW_CGROUP_RAM_LIMIT_BYTES=""
HW_RAM_SOURCE="unavailable"
HW_STACK_RAM_BYTES=""
HW_STACK_RAM_SOURCE="unavailable"
HW_DATA_AVAIL_BYTES=""
HW_DATA_TOTAL_BYTES=""
HW_DATA_SOURCE="unavailable"
HW_MEDIA_AVAIL_BYTES=""
HW_MEDIA_TOTAL_BYTES=""
HW_MEDIA_SOURCE="unavailable"

hw_detect_host() {
  HW_LOGICAL_CPUS=""; HW_PHYSICAL_CORES=""; HW_CGROUP_CPU_LIMIT=""; HW_DETECTED_CPUS=""; HW_CPU_SOURCE="unavailable"
  HW_TOTAL_RAM_BYTES=""; HW_AVAIL_RAM_BYTES=""; HW_CGROUP_RAM_LIMIT_BYTES=""; HW_RAM_SOURCE="unavailable"
  HW_STACK_RAM_BYTES=""; HW_STACK_RAM_SOURCE="unavailable"
  HW_DATA_AVAIL_BYTES=""; HW_DATA_TOTAL_BYTES=""; HW_DATA_SOURCE="unavailable"
  HW_MEDIA_AVAIL_BYTES=""; HW_MEDIA_TOTAL_BYTES=""; HW_MEDIA_SOURCE="unavailable"

  local hw_root="${EIGENMATRIX_HW_ROOT:-}"
  hw_root="${hw_root%/}"
  local cpuinfo="${hw_root}/proc/cpuinfo"
  local meminfo="${hw_root}/proc/meminfo"
  local self_cg="${hw_root}/proc/self/cgroup"
  local cg_root="${hw_root}/sys/fs/cgroup"

  _cg_path_safe() { # <cgroup path from /proc/self/cgroup>
    local p="$1"
    [ -n "$p" ] || return 1
    case "$p" in /*) ;; *) return 1 ;; esac
    case "/${p}/" in */../*|*$'\n'*|*$'\r'*) return 1 ;; esac
    return 0
  }

  # 1. Logical CPUs and physical cores
  local lcpus="" pcores=""
  if [ -z "$hw_root" ] && command -v nproc >/dev/null 2>&1; then
    lcpus="$(nproc 2>/dev/null || true)"
  fi
  if [ -z "$lcpus" ] && [ -r "$cpuinfo" ]; then
    lcpus="$(grep -c '^processor[[:space:]]*:' "$cpuinfo" 2>/dev/null || true)"
  fi
  if [[ $lcpus =~ ^[1-9][0-9]{0,5}$ ]]; then
    HW_LOGICAL_CPUS="$lcpus"
    HW_CPU_SOURCE="measured"
  fi
  if [ -r "$cpuinfo" ]; then
    pcores="$(LC_ALL=C awk '
      /^physical id[[:space:]]*:/ { pid = $NF }
      /^core id[[:space:]]*:/ { cid = $NF; seen[pid ":" cid] = 1 }
      END { n = 0; for (k in seen) n++; if (n > 0) print n }
    ' "$cpuinfo" 2>/dev/null || true)"
  fi
  if [[ $pcores =~ ^[1-9][0-9]{0,5}$ ]]; then
    HW_PHYSICAL_CORES="$pcores"
  elif [ -n "$HW_LOGICAL_CPUS" ]; then
    HW_PHYSICAL_CORES="$HW_LOGICAL_CPUS"
  fi

  # 2. Cgroup CPU limit (v2 cpu.max walking up to cg_root, then v1 cfs_quota_us/cfs_period_us)
  local cg_v2_path="" d quota period lim min_cpu=""
  if [ -r "$self_cg" ]; then
    cg_v2_path="$(LC_ALL=C awk -F: '$1 == "0" && $2 == "" { print $3; exit }' "$self_cg" 2>/dev/null || true)"
    _cg_path_safe "$cg_v2_path" || cg_v2_path=""
  fi
  local -a cg_dirs=()
  if [ -n "$cg_v2_path" ] && [ "$cg_v2_path" != "/" ]; then
    d="${cg_root}${cg_v2_path}"
    while :; do
      cg_dirs+=("$d")
      [ "$d" != "$cg_root" ] || break
      d="$(dirname -- "$d")"
      case "$d" in "$cg_root"*) ;; *) break ;; esac
    done
  else
    cg_dirs+=("$cg_root")
  fi
  for d in "${cg_dirs[@]}"; do
    [ -r "$d/cpu.max" ] || continue
    read -r quota period _ < "$d/cpu.max" 2>/dev/null || continue
    if [[ $quota =~ ^[1-9][0-9]{0,17}$ ]] && [[ $period =~ ^[1-9][0-9]{0,17}$ ]]; then
      lim="$(LC_ALL=C awk -v q="$quota" -v p="$period" 'BEGIN { printf "%.2f", q / p }')"
      if [ -z "$min_cpu" ] || num_cmp "$lim" lt "$min_cpu"; then
        min_cpu="$lim"
      fi
    fi
  done
  if [ -z "$min_cpu" ]; then
    local v1_cpu_sub="" v1_dir
    if [ -r "$self_cg" ]; then
      v1_cpu_sub="$(LC_ALL=C awk -F: '$2 ~ /(^|,)cpu(,|$)/ { print $3; exit }' "$self_cg" 2>/dev/null || true)"
      _cg_path_safe "$v1_cpu_sub" || v1_cpu_sub=""
    fi
    for v1_dir in "${cg_root}/cpu${v1_cpu_sub}" "${cg_root}/cpu,cpuacct${v1_cpu_sub}" "${cg_root}/cpu" "${cg_root}/cpu,cpuacct"; do
      [ -r "$v1_dir/cpu.cfs_quota_us" ] && [ -r "$v1_dir/cpu.cfs_period_us" ] || continue
      read -r quota < "$v1_dir/cpu.cfs_quota_us" 2>/dev/null || continue
      read -r period < "$v1_dir/cpu.cfs_period_us" 2>/dev/null || continue
      if [[ $quota =~ ^[1-9][0-9]{0,17}$ ]] && [[ $period =~ ^[1-9][0-9]{0,17}$ ]]; then
        lim="$(LC_ALL=C awk -v q="$quota" -v p="$period" 'BEGIN { printf "%.2f", q / p }')"
        if [ -z "$min_cpu" ] || num_cmp "$lim" lt "$min_cpu"; then
          min_cpu="$lim"
        fi
        break
      fi
    done
  fi
  if [ -n "$min_cpu" ]; then
    HW_CGROUP_CPU_LIMIT="$min_cpu"
    HW_CPU_SOURCE="measured"
  fi
  if [ -n "$HW_LOGICAL_CPUS" ] && [ -n "$HW_CGROUP_CPU_LIMIT" ]; then
    if num_cmp "$HW_CGROUP_CPU_LIMIT" lt "$HW_LOGICAL_CPUS"; then
      HW_DETECTED_CPUS="$HW_CGROUP_CPU_LIMIT"
    else
      HW_DETECTED_CPUS="$HW_LOGICAL_CPUS"
    fi
  elif [ -n "$HW_LOGICAL_CPUS" ]; then
    HW_DETECTED_CPUS="$HW_LOGICAL_CPUS"
  elif [ -n "$HW_CGROUP_CPU_LIMIT" ]; then
    HW_DETECTED_CPUS="$HW_CGROUP_CPU_LIMIT"
  fi

  # 3. Host RAM (/proc/meminfo) clamped by cgroup v2 memory.max or cgroup v1 memory.limit_in_bytes
  local host_tot="" host_avail=""
  if [ -r "$meminfo" ]; then
    read -r host_tot host_avail < <(LC_ALL=C awk '
      /^MemTotal:/     { tot = $2 * 1024 }
      /^MemAvailable:/ { avail = $2 * 1024; has_avail = 1 }
      /^MemFree:/      { mfree = $2 * 1024 }
      /^Buffers:/      { mbuf = $2 * 1024 }
      /^Cached:/       { mcache = $2 * 1024 }
      END {
        if (!has_avail && tot > 0) avail = mfree + mbuf + mcache
        if (tot > 0) printf "%.0f %.0f\n", tot, avail
      }
    ' "$meminfo" 2>/dev/null || true) || true
  fi
  if [[ $host_tot =~ ^[1-9][0-9]{0,17}$ ]]; then
    HW_TOTAL_RAM_BYTES="$host_tot"
    if [[ $host_avail =~ ^(0|[1-9][0-9]{0,17})$ ]]; then
      HW_AVAIL_RAM_BYTES="$host_avail"
    else
      HW_AVAIL_RAM_BYTES="$host_tot"
    fi
    HW_RAM_SOURCE="measured"
  else
    host_tot=""
    host_avail=""
  fi

  local cg_mem_max="" cg_mem_cur="" mval cval
  for d in "${cg_dirs[@]}"; do
    [ -r "$d/memory.max" ] || continue
    read -r mval < "$d/memory.max" 2>/dev/null || continue
    if [[ $mval =~ ^[1-9][0-9]{0,17}$ ]]; then
      if [ -n "$host_tot" ] && (( mval >= host_tot )); then continue; fi
      if [ -z "$cg_mem_max" ] || (( mval < cg_mem_max )); then
        cg_mem_max="$mval"
        if [ -r "$d/memory.current" ]; then
          read -r cval < "$d/memory.current" 2>/dev/null || cval=""
          [[ $cval =~ ^(0|[1-9][0-9]{0,17})$ ]] && cg_mem_cur="$cval" || cg_mem_cur=""
        fi
      fi
    fi
  done
  if [ -z "$cg_mem_max" ]; then
    local v1_mem_sub="" v1_mdir
    if [ -r "$self_cg" ]; then
      v1_mem_sub="$(LC_ALL=C awk -F: '$2 ~ /(^|,)memory(,|$)/ { print $3; exit }' "$self_cg" 2>/dev/null || true)"
      _cg_path_safe "$v1_mem_sub" || v1_mem_sub=""
    fi
    for v1_mdir in "${cg_root}/memory${v1_mem_sub}" "${cg_root}/memory"; do
      [ -r "$v1_mdir/memory.limit_in_bytes" ] || continue
      read -r mval < "$v1_mdir/memory.limit_in_bytes" 2>/dev/null || continue
      if [[ $mval =~ ^[1-9][0-9]{0,17}$ ]] && (( mval < 1000000000000000 )); then
        if [ -n "$host_tot" ] && (( mval >= host_tot )); then continue; fi
        cg_mem_max="$mval"
        if [ -r "$v1_mdir/memory.usage_in_bytes" ]; then
          read -r cval < "$v1_mdir/memory.usage_in_bytes" 2>/dev/null || cval=""
          [[ $cval =~ ^(0|[1-9][0-9]{0,17})$ ]] && cg_mem_cur="$cval" || cg_mem_cur=""
        fi
        break
      fi
    done
  fi
  if [ -n "$cg_mem_max" ]; then
    HW_CGROUP_RAM_LIMIT_BYTES="$cg_mem_max"
    HW_TOTAL_RAM_BYTES="$cg_mem_max"
    HW_RAM_SOURCE="measured"
    if [[ $cg_mem_cur =~ ^(0|[1-9][0-9]{0,17})$ ]]; then
      local cg_avail=0
      (( cg_mem_max > cg_mem_cur )) && cg_avail=$(( cg_mem_max - cg_mem_cur ))
      if [ -n "$HW_AVAIL_RAM_BYTES" ] && (( HW_AVAIL_RAM_BYTES < cg_avail )); then
        :
      else
        HW_AVAIL_RAM_BYTES="$cg_avail"
      fi
    elif [ -z "$HW_AVAIL_RAM_BYTES" ] || (( HW_AVAIL_RAM_BYTES > cg_mem_max )); then
      HW_AVAIL_RAM_BYTES="$cg_mem_max"
    fi
  fi

  # 4. Current running stack RAM consumption & storage & PG capacity (when config loaded)
  if [ "$CONFIG_LOADED" = 1 ]; then
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
      status_collect_stats
      local svc mem_b sum_b=0 got_mem=0
      for svc in "${!STAT_MEM_USAGE[@]}"; do
        [ -n "${STAT_MEM_USAGE[$svc]}" ] || continue
        mem_b="$(docker_size_bytes "${STAT_MEM_USAGE[$svc]}")"
        if [[ $mem_b =~ ^[0-9]+$ ]]; then
          sum_b=$(( sum_b + mem_b ))
          got_mem=1
        fi
      done
      if [ "$got_mem" = 1 ]; then
        HW_STACK_RAM_BYTES="$sum_b"
        HW_STACK_RAM_SOURCE="measured"
      fi
    fi
    local _du _da _dt _dfp
    if read -r _du _da _dt _dfp < <(status_df_stats "$DATA_DIR" || true) && [[ $_dt =~ ^[0-9]+$ ]]; then
      HW_DATA_AVAIL_BYTES="$_da"; HW_DATA_TOTAL_BYTES="$_dt"; HW_DATA_SOURCE="measured"
    fi
    if read -r _du _da _dt _dfp < <(status_df_stats "$MEDIA_DIR" || true) && [[ $_dt =~ ^[0-9]+$ ]]; then
      HW_MEDIA_AVAIL_BYTES="$_da"; HW_MEDIA_TOTAL_BYTES="$_dt"; HW_MEDIA_SOURCE="measured"
    fi
    pg_live_connections || true
  else
    PG_LIVE_MAX=""; PG_LIVE_ACTIVE=""; PG_LIVE_SOURCE="unavailable"; PG_LIVE_ERROR=""
  fi
}

topology_recommend() {
  local as_json=0
  local w_users=10 w_active="" w_devices=2 w_fed="" w_large="false"
  local w_bridges="" w_bridges_auto=0 w_backfill="false" w_media="low" w_pref="balanced"
  local usage_str="usage: eigenmatrix topology recommend [--users N] [--active-users N] [--devices-per-user N] [--federation none|light|moderate|heavy] [--large-rooms true|false] [--bridges none|few|many] [--bridge-backfill true|false] [--media low|moderate|heavy] [--preference efficiency|balanced|performance] [--json]"

  while [ $# -gt 0 ]; do
    case "$1" in
      --json) as_json=1; shift ;;
      -h|--help|help) echo "$usage_str"; return 0 ;;
      --users)
        [ $# -ge 2 ] || die "$usage_str"
        [[ $2 =~ ^(0|[1-9][0-9]{0,6})$ ]] || die "--users must be a non-negative integer (got '$2')"
        w_users="$2"; shift 2 ;;
      --active-users)
        [ $# -ge 2 ] || die "$usage_str"
        [[ $2 =~ ^(0|[1-9][0-9]{0,6})$ ]] || die "--active-users must be a non-negative integer (got '$2')"
        w_active="$2"; shift 2 ;;
      --devices-per-user)
        [ $# -ge 2 ] || die "$usage_str"
        [[ $2 =~ ^[1-9][0-9]?$ ]] && (( 10#$2 <= 50 )) || die "--devices-per-user must be an integer from 1 to 50 (got '$2')"
        w_devices="$2"; shift 2 ;;
      --federation)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in none|light|moderate|heavy) w_fed="$2" ;; *) die "--federation must be none, light, moderate, or heavy (got '$2')" ;; esac
        shift 2 ;;
      --large-rooms)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in true|false) w_large="$2" ;; *) die "--large-rooms must be true or false (got '$2')" ;; esac
        shift 2 ;;
      --bridges)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in none|few|many) w_bridges="$2" ;; *) die "--bridges must be none, few, or many (got '$2')" ;; esac
        shift 2 ;;
      --bridge-backfill)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in true|false) w_backfill="$2" ;; *) die "--bridge-backfill must be true or false (got '$2')" ;; esac
        shift 2 ;;
      --media)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in low|moderate|heavy) w_media="$2" ;; *) die "--media must be low, moderate, or heavy (got '$2')" ;; esac
        shift 2 ;;
      --preference)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in efficiency|balanced|performance) w_pref="$2" ;; *) die "--preference must be efficiency, balanced, or performance (got '$2')" ;; esac
        shift 2 ;;
      *) die "$usage_str" ;;
    esac
  done

  if [ -z "$w_active" ]; then
    if (( w_users < 5 )); then w_active="$w_users"; else w_active=5; fi
  fi
  if [ -z "$w_fed" ]; then
    if [ "$CONFIG_LOADED" = 1 ] && [ "$ENABLE_FEDERATION" = false ]; then
      w_fed="none"
    else
      w_fed="light"
    fi
  fi
  if [ -z "$w_bridges" ]; then
    if [ "$CONFIG_LOADED" = 1 ]; then
      local bcnt=0 _b
      for _b in $BRIDGES; do bcnt=$(( bcnt + 1 )); done
      w_bridges_auto=1
      if [ "$bcnt" -eq 0 ]; then w_bridges="none"
      elif [ "$bcnt" -le 2 ]; then w_bridges="few"
      else w_bridges="many"
      fi
    else
      w_bridges="none"
    fi
  fi

  topology_registry_load
  hw_detect_host

  local ram_mib=0 avail_mib=0 cpus="$HW_DETECTED_CPUS"
  [ -n "$cpus" ] || cpus=0
  if [[ $HW_TOTAL_RAM_BYTES =~ ^[1-9][0-9]{0,17}$ ]]; then ram_mib=$(( HW_TOTAL_RAM_BYTES / 1048576 )); fi
  if [[ $HW_AVAIL_RAM_BYTES =~ ^(0|[1-9][0-9]{0,17})$ ]]; then avail_mib=$(( HW_AVAIL_RAM_BYTES / 1048576 )); fi

  local fed_heavy=0 fed_mod=0 bridge_heavy=0 bridge_some=0 media_heavy=0 media_mod=0 client_heavy=0 client_mod=0
  if [ "$w_fed" = heavy ] || [ "$w_large" = true ]; then fed_heavy=1; fi
  if [ "$w_fed" = moderate ]; then fed_mod=1; fi
  if [ "$w_bridges" = many ] || [ "$w_backfill" = true ]; then bridge_heavy=1; fi
  if [ "$w_bridges" = few ]; then bridge_some=1; fi
  if [ "$w_media" = heavy ]; then media_heavy=1; fi
  if [ "$w_media" = moderate ]; then media_mod=1; fi
  local conc_dev=$(( w_active * w_devices ))
  if [ "$w_active" -ge 50 ] || [ "$conc_dev" -ge 120 ] || [ "$w_users" -ge 150 ]; then client_heavy=1; fi
  if [ "$w_active" -ge 20 ] || [ "$conc_dev" -ge 50 ]; then client_mod=1; fi
  local heavy_dims=$(( fed_heavy + bridge_heavy + media_heavy + client_heavy ))

  local rec="standard" confidence="high"
  local reasons=() warnings=() bottlenecks=()

  if [ "$HW_RAM_SOURCE" != measured ] || [ "$HW_CPU_SOURCE" != measured ]; then
    confidence="low"
    warnings+=("host CPU or RAM could not be fully measured; verify hardware capacity before applying a multi-worker topology")
  fi

  if [ "$ram_mib" -lt 2048 ] || num_cmp "$cpus" lt 2; then
    rec="standard"
    reasons+=("detected capacity (${ram_mib} MiB RAM, ${cpus} CPU) is below the 2 GiB / 2 CPU floor where multi-worker Synapse outperforms monolithic Synapse; keeping a single process preserves Linux page cache for PostgreSQL")
    if [ "$heavy_dims" -gt 0 ]; then
      warnings+=("workload indicates high demand, but host hardware is too tight for worker separation; consider upgrading RAM/CPU before adding workers")
      [ "$confidence" != high ] || confidence="medium"
    fi
  elif [ "$w_pref" != efficiency ] && [ "$ram_mib" -ge 10240 ] && num_cmp "$cpus" ge 8 \
       && { [ "$heavy_dims" -ge 2 ] || [ "$w_active" -ge 200 ] || { [ "$fed_heavy" = 1 ] && [ $(( bridge_heavy + media_heavy + client_heavy )) -ge 1 ]; }; }; then
    rec="high-throughput"
    reasons+=("high multi-dimensional workload with ample hardware (${ram_mib} MiB RAM, ${cpus} CPU) justifies full sharding across client, federation, and dual event_persister workers")
  elif [ "$fed_heavy" = 1 ]; then
    if [ "$ram_mib" -ge 3072 ] && num_cmp "$cpus" ge 4; then
      if [ "$w_pref" != efficiency ] && [ "$ram_mib" -ge 4096 ] && [ $(( client_heavy + bridge_heavy + media_heavy )) -ge 1 ]; then
        rec="balanced"
        reasons+=("heavy federation/large rooms combined with additional client, media, or bridge load fits the balanced all-around worker layout")
      else
        rec="federation"
        reasons+=("heavy federation or large public rooms benefit from dedicated federation readers, sharded federation senders, and an event persister regardless of local user count")
      fi
    else
      rec="lightweight"
      [ "$confidence" != high ] || confidence="medium"
      reasons+=("heavy federation workload detected, constrained to lightweight by available hardware (${ram_mib} MiB RAM, ${cpus} CPU)")
      warnings+=("federation preset recommends at least 3-4 GiB RAM and 4 CPUs; lightweight provides partial /sync isolation within current headroom")
    fi
  elif [ "$bridge_heavy" = 1 ]; then
    if [ "$w_pref" != efficiency ] && [ "$ram_mib" -ge 4096 ] && num_cmp "$cpus" ge 4 && [ $(( fed_mod + client_heavy )) -ge 1 ]; then
      rec="balanced"
      reasons+=("heavy bridge workload combined with federation or client concurrency fits the balanced topology")
    elif [ "$ram_mib" -ge 3072 ] && num_cmp "$cpus" ge 4; then
      rec="bridge"
      reasons+=("multi-bridge traffic or historical backfill benefits from a dedicated appservice worker, event persister, media worker, and client worker")
    else
      rec="lightweight"
      [ "$confidence" != high ] || confidence="medium"
      reasons+=("heavy bridge workload detected, constrained to lightweight by available hardware (${ram_mib} MiB RAM, ${cpus} CPU)")
      warnings+=("bridge preset recommends at least 3-4 GiB RAM and 4 CPUs")
    fi
  elif [ "$media_heavy" = 1 ]; then
    if [ "$ram_mib" -ge 4096 ] && num_cmp "$cpus" ge 4 && [ $(( fed_mod + client_heavy + bridge_some )) -ge 1 ]; then
      rec="balanced"
      reasons+=("heavy media volume combined with mixed server load fits the balanced topology")
    elif [ "$ram_mib" -ge 2560 ] && num_cmp "$cpus" ge 3; then
      rec="media"
      reasons+=("heavy media uploads, thumbnails, and URL previews benefit from isolating synapse-media-worker with exclusive MEDIA_DIR access")
    else
      rec="lightweight"
      [ "$confidence" != high ] || confidence="medium"
      reasons+=("heavy media workload detected, constrained to lightweight by available hardware (${ram_mib} MiB RAM, ${cpus} CPU)")
      warnings+=("media preset recommends at least 2.5-3 GiB RAM and 3-4 CPUs")
    fi
  elif [ "$client_heavy" = 1 ]; then
    if [ "$ram_mib" -ge 4096 ] && num_cmp "$cpus" ge 4 && [ $(( fed_mod + media_mod + bridge_some )) -ge 1 ]; then
      rec="balanced"
      reasons+=("high active client concurrency combined with mixed workload fits the balanced topology")
    elif [ "$ram_mib" -ge 2560 ] && num_cmp "$cpus" ge 3; then
      rec="client"
      reasons+=("high concurrent active users/devices (${w_active} active, ${conc_dev} concurrent devices) benefit from two dedicated client/sync workers plus a background stream worker")
    else
      rec="lightweight"
      [ "$confidence" != high ] || confidence="medium"
      reasons+=("high client concurrency detected, constrained to lightweight by available hardware (${ram_mib} MiB RAM, ${cpus} CPU)")
      warnings+=("client preset recommends at least 2.5-3 GiB RAM and 3-4 CPUs")
    fi
  elif [ "$fed_mod" = 1 ] || [ "$media_mod" = 1 ] || [ "$bridge_some" = 1 ] || [ "$client_mod" = 1 ]; then
    if [ "$w_pref" = efficiency ]; then
      if [ "$fed_mod" = 1 ] || [ "$bridge_some" = 1 ]; then
        rec="lightweight"
        reasons+=("moderate workload with efficiency preference fits lightweight (one combined worker + Valkey) without high memory overhead")
      else
        rec="standard"
        reasons+=("efficiency preference with moderate local/media activity stays on monolithic standard to minimize RAM and operational overhead")
      fi
    elif [ "$ram_mib" -ge 4096 ] && num_cmp "$cpus" ge 4 && { [ "$w_pref" = performance ] || { [ "$fed_mod" = 1 ] && [ $(( media_mod + bridge_some + client_mod )) -ge 1 ]; }; }; then
      rec="balanced"
      reasons+=("moderate mixed workload with ample headroom (${ram_mib} MiB RAM, ${cpus} CPU) fits the balanced community preset")
    else
      rec="lightweight"
      reasons+=("moderate workload benefits from offloading /sync, reads, and background tasks onto one lightweight generic worker")
    fi
  else
    if [ "$w_pref" = performance ] && [ "$ram_mib" -ge 4096 ] && num_cmp "$cpus" ge 4 && [ "$w_fed" != none ]; then
      rec="lightweight"
      reasons+=("performance preference on ample hardware uses lightweight to keep client /sync isolated from background jobs")
    else
      rec="standard"
      reasons+=("light workload on a private server runs fastest and simplest on monolithic standard without Redis or worker IPC overhead")
    fi
  fi

  # Reconcile if federation is explicitly disabled in config.env
  if [ "$CONFIG_LOADED" = 1 ] && [ "$ENABLE_FEDERATION" = false ] && [ "$rec" = federation ]; then
    warnings+=("ENABLE_FEDERATION=false in $CONFIG_FILE, so federation workers would sit idle; adjusted recommendation away from federation")
    if [ "$client_heavy" = 1 ] || [ "$client_mod" = 1 ]; then
      rec="client"
    else
      rec="standard"
    fi
    [ "$confidence" != high ] || confidence="medium"
  fi

  # Compute estimates & bottlenecks for chosen preset
  local r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg wcount rec_cp_max rec_ram_min rec_ram_max rec_cpus rec_redis
  IFS=: read -r r_gen r_cli r_fr r_fs r_ep r_med r_as r_bg <<<"${TOPO_PRESET_ROLES[$rec]}"
  wcount=$(( r_gen + r_cli + r_fr + r_fs + r_ep + r_med + r_as + r_bg ))
  rec_cp_max="${TOPO_PRESET_CP_MAX[$rec]}"
  rec_ram_min="${TOPO_PRESET_RAM_MIN[$rec]}"
  rec_ram_max="${TOPO_PRESET_RAM_MAX[$rec]}"
  rec_cpus="${TOPO_PRESET_CPUS[$rec]}"
  rec_redis="${TOPO_PRESET_REDIS[$rec]}"

  local est_redis_mib=0
  if [ "$rec_redis" = true ]; then
    est_redis_mib=256
    if [ "$CONFIG_LOADED" = 1 ] && [ -n "$EFF_VALKEY_MAXMEMORY" ]; then
      local vmb; vmb="$(memlimit_bytes "$EFF_VALKEY_MAXMEMORY")"
      [ -z "$vmb" ] || est_redis_mib=$(( vmb / 1048576 ))
    fi
  fi

  pg_connection_budget "$rec_cp_max" "$wcount"
  local proj_pg="$PG_BUDGET_TOTAL"

  local rem_ram_mib=""
  if [ "$HW_RAM_SOURCE" = measured ]; then
    rem_ram_mib=$(( avail_mib - rec_ram_max ))
    if [ "$rem_ram_mib" -lt 512 ]; then
      warnings+=("available RAM (${avail_mib} MiB) leaves tight headroom after upper estimate (${rec_ram_max} MiB); leave room for PostgreSQL page cache")
      [ "$confidence" != high ] || confidence="medium"
    fi
  fi

  if [ "$PG_LIVE_SOURCE" = measured ] || [ "$PG_LIVE_SOURCE" = permission-restricted ]; then
    if [[ $PG_LIVE_MAX =~ ^[1-9][0-9]{0,7}$ ]] && [ "$proj_pg" -ge "$PG_LIVE_MAX" ]; then
      if [ "$CONFIG_LOADED" = 1 ] && [ "$DATABASE" = external ]; then
        warnings+=("projected PostgreSQL connections ($proj_pg) meet or exceed external PostgreSQL max_connections ($PG_LIVE_MAX); raise max_connections on the database server or lower SYNAPSE_DB_CP_MAX")
      else
        warnings+=("projected PostgreSQL connections ($proj_pg) exceed current max_connections ($PG_LIVE_MAX); bundled PostgreSQL will automatically scale max_connections on 'eigenmatrix up'")
      fi
    fi
  fi

  case "$rec" in
    standard)        bottlenecks+=("Single Python process shares CPU across /sync, federation, media thumbnailing, and background tasks.") ;;
    lightweight)     bottlenecks+=("Event persistence, outbound federation, and media handling remain on Synapse main.") ;;
    client)          bottlenecks+=("Federation bursts, event persistence, and media uploads remain on Synapse main.") ;;
    federation)      bottlenecks+=("Media uploads/thumbnailing and local client /sync remain on Synapse main.") ;;
    media)           bottlenecks+=("Storage IOPS and network bandwidth limit large media transfers regardless of worker count.") ;;
    bridge)          bottlenecks+=("Bridge event loops, bridge databases, and upstream platform rate limits are outside Synapse workers.") ;;
    balanced)        bottlenecks+=("Single event persister and single outbound federation sender can saturate under extreme spikes.") ;;
    high-throughput) bottlenecks+=("PostgreSQL CPU, storage IOPS, and max_connections become the primary single-host ceiling.") ;;
  esac

  if [ "$as_json" = 1 ]; then
    local data_path="null" media_path="null"
    if [ "$CONFIG_LOADED" = 1 ]; then
      data_path="$(json_str "$DATA_DIR")"
      media_path="$(json_str "$MEDIA_DIR")"
    fi
    local doc
    doc="$(cat <<EOF
{"schema": $JSON_SCHEMA, $(json_tool), "ok": true, "hardware": {"logical_cpus": $(json_num "$HW_LOGICAL_CPUS"), "physical_cores": $(json_num "$HW_PHYSICAL_CORES"), "detected_cpus": $(json_float "$HW_DETECTED_CPUS"), "cgroup_cpu_limit": $(json_float "$HW_CGROUP_CPU_LIMIT"), "cpu_source": $(json_str "$HW_CPU_SOURCE"), "total_ram_bytes": $(json_num "$HW_TOTAL_RAM_BYTES"), "available_ram_bytes": $(json_num "$HW_AVAIL_RAM_BYTES"), "cgroup_ram_limit_bytes": $(json_num "$HW_CGROUP_RAM_LIMIT_BYTES"), "ram_source": $(json_str "$HW_RAM_SOURCE"), "current_stack_ram_bytes": $(json_num "$HW_STACK_RAM_BYTES"), "current_stack_ram_source": $(json_str "$HW_STACK_RAM_SOURCE"), "pg_max_connections": $(json_num "$PG_LIVE_MAX"), "pg_active_connections": $(json_num "$PG_LIVE_ACTIVE"), "pg_source": $(json_str "$PG_LIVE_SOURCE"), "storage": {"data_dir": {"path": $data_path, "avail_bytes": $(json_num "$HW_DATA_AVAIL_BYTES"), "total_bytes": $(json_num "$HW_DATA_TOTAL_BYTES"), "source": $(json_str "$HW_DATA_SOURCE")}, "media_dir": {"path": $media_path, "avail_bytes": $(json_num "$HW_MEDIA_AVAIL_BYTES"), "total_bytes": $(json_num "$HW_MEDIA_TOTAL_BYTES"), "source": $(json_str "$HW_MEDIA_SOURCE")}}}, "workload": {"users": $w_users, "active_users": $w_active, "devices_per_user": $w_devices, "federation": $(json_str "$w_fed"), "large_rooms": $(json_bool "$w_large"), "bridges": $(json_str "$w_bridges"), "bridges_auto_seeded": $(json_bool "$w_bridges_auto"), "bridge_backfill": $(json_bool "$w_backfill"), "media": $(json_str "$w_media"), "preference": $(json_str "$w_pref")}, "recommendation": {"preset_id": $(json_str "$rec"), "preset_name": $(json_str "${TOPO_PRESET_NAME[$rec]}"), "confidence": $(json_str "$confidence"), "reasons": $(json_str_array ${reasons[@]+"${reasons[@]}"}), "warnings": $(json_str_array ${warnings[@]+"${warnings[@]}"}), "bottlenecks": $(json_str_array ${bottlenecks[@]+"${bottlenecks[@]}"}), "worker_count": $wcount, "requires_redis": $(json_bool "$rec_redis"), "est_cpu_cores": $(json_float "$rec_cpus"), "est_ram_mib_min": $rec_ram_min, "est_ram_mib_max": $rec_ram_max, "est_redis_ram_mib": $est_redis_mib, "projected_pg_conns": $proj_pg, "remaining_ram_mib": $(json_num "$rem_ram_mib"), "estimates_source": "estimated"}}
EOF
)"
    json_write_masked "$doc"
    return 0
  fi

  {
    local _d_cpu="$HW_DETECTED_CPUS" _l_cpu="$HW_LOGICAL_CPUS" _p_cpu="$HW_PHYSICAL_CORES"
    local _cg_cpu="$HW_CGROUP_CPU_LIMIT" _cg_ram="$HW_CGROUP_RAM_LIMIT_BYTES"
    [ -n "$_d_cpu" ] || _d_cpu="unknown"
    [ -n "$_l_cpu" ] || _l_cpu="?"
    [ -n "$_p_cpu" ] || _p_cpu="?"
    echo "Hardware detected (cgroup-aware):"
    echo "  CPUs:               $_d_cpu effective (logical: $_l_cpu, physical cores: $_p_cpu${_cg_cpu:+, cgroup limit: $_cg_cpu}) [$HW_CPU_SOURCE]"
    echo "  RAM:                ${ram_mib} MiB total, ${avail_mib} MiB available${_cg_ram:+ (cgroup limit: $(( _cg_ram / 1048576 )) MiB)} [$HW_RAM_SOURCE]"
    if [ "$HW_STACK_RAM_SOURCE" = measured ]; then
      echo "  Current stack RAM:  $(( HW_STACK_RAM_BYTES / 1048576 )) MiB [measured]"
    fi
    if [ "$PG_LIVE_SOURCE" = measured ]; then
      echo "  PostgreSQL conns:   ${PG_LIVE_ACTIVE} / ${PG_LIVE_MAX} active [measured]"
    elif [ "$PG_LIVE_SOURCE" = permission-restricted ]; then
      echo "  PostgreSQL conns:   max ${PG_LIVE_MAX} (active count permission-restricted)"
    fi
    echo
    echo "Workload profile:"
    echo "  users=$w_users, active_users=$w_active, devices_per_user=$w_devices, federation=$w_fed, large_rooms=$w_large"
    echo "  bridges=$w_bridges$([ "$w_bridges_auto" = 1 ] && echo " (auto-seeded)"), bridge_backfill=$w_backfill, media=$w_media, preference=$w_pref"
    echo
    echo "Recommended topology: $rec (${TOPO_PRESET_NAME[$rec]}, confidence: $confidence)"
    echo "  workers:            $wcount (Redis required: $rec_redis)"
    echo "  estimated footprint: ${rec_ram_min}-${rec_ram_max} MiB RAM, ~${rec_cpus} CPU cores, ${est_redis_mib} MiB Redis [estimated]"
    echo "  projected PG conns: $proj_pg (including MAS/Maubot/bridges/reserve)"
    [ -z "$rem_ram_mib" ] || echo "  remaining avail RAM: ${rem_ram_mib} MiB after upper estimate"
    local item
    for item in ${reasons[@]+"${reasons[@]}"}; do
      echo "  reason:             $item"
    done
    for item in ${bottlenecks[@]+"${bottlenecks[@]}"}; do
      echo "  bottleneck:         $item"
    done
    for item in ${warnings[@]+"${warnings[@]}"}; do
      echo "  warning:            $item"
    done
    echo
    echo "Apply with: eigenmatrix topology set $rec && eigenmatrix config plan --diff && eigenmatrix up"
  } | secret_mask
}

topology_status() {
  local as_json=0 arg
  for arg in "$@"; do
    case "$arg" in
      --json) as_json=1 ;;
      -h|--help|help) echo "usage: eigenmatrix topology status [--json]"; return 0 ;;
      *) die "usage: eigenmatrix topology status [--json]" ;;
    esac
  done

  topology_registry_load
  topology_drift_check
  pg_connection_budget

  local rev_avail=0 rev_cfg="$EFF_TOPOLOGY_REVISION" rev_reg="$TOPOLOGY_REGISTRY_REVISION"
  if [ "$EFF_TOPOLOGY_ORIGIN" = preset ]; then
    if [ "$rev_cfg" != "$rev_reg" ]; then
      rev_avail=1
    elif [ "$TOPO_STAMP_PRESENT" = 1 ] && [ -n "$TOPO_STAMP_REV" ] && [ "$TOPO_STAMP_REV" != "$rev_reg" ]; then
      rev_avail=1
    fi
  fi

  local docker_ok=0
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    docker_ok=1
    status_collect_stats
  fi

  # Gather worker + main runtime entries
  local -a svc_list=(synapse)
  local w
  for w in $(synapse_worker_services); do svc_list+=("$w"); done
  if [ "$docker_ok" = 1 ]; then
    local extra_w
    for extra_w in $(running_synapse_worker_services); do
      case " ${svc_list[*]} " in *" $extra_w "*) ;; *) svc_list+=("$extra_w") ;; esac
    done
  fi

  local workers_json="" first=1
  local -a alert_ids=() alert_sevs=() alert_msgs=() alert_rems=()
  _add_alert() { # <id> <severity> <message> <remediation>
    alert_ids+=("$1"); alert_sevs+=("$2"); alert_msgs+=("$3"); alert_rems+=("$4")
  }

  local -a w_rows=()
  local svc role app cid st health rcnt ready up cpu mu ml mp
  for svc in "${svc_list[@]}"; do
    if [ "$svc" = synapse ]; then
      role="main"; app="synapse.app.homeserver"
    else
      role="$(synapse_worker_role "$svc")"
      app="$(synapse_worker_app "$svc")"
    fi
    st="missing"; health=""; rcnt=0; ready=0
    if [ "$docker_ok" = 1 ]; then
      cid="$(compose ps -q "$svc" 2>/dev/null | head -n 1 || true)"
      if [ -z "$cid" ]; then
        cid="$(docker ps -a -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
          --filter "label=com.docker.compose.service=$svc" 2>/dev/null | head -n 1 || true)"
      fi
      if [ -n "$cid" ]; then
        IFS='|' read -r st health rcnt <<<"$(docker inspect -f '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.RestartCount}}' "$cid" 2>/dev/null || echo "missing||0")"
        [[ $rcnt =~ ^[0-9]+$ ]] || rcnt=0
        if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; }; then ready=1; fi
      fi
    fi
    up="${STAT_UPTIME[$svc]:-}"
    cpu="${STAT_CPU[$svc]:-}"
    mu="${STAT_MEM_USAGE[$svc]:-}"
    ml="${STAT_MEM_LIMIT[$svc]:-}"
    mp="${STAT_MEM_PERC[$svc]:-}"

    if [ "$rcnt" -ge 3 ]; then
      _add_alert "worker-restarts" "warning" \
        "Container $svc has restarted $rcnt times" \
        "Inspect logs with 'eigenmatrix logs $svc'"
    fi
    if [ -n "$cpu" ] && num_cmp "$cpu" gt 85; then
      _add_alert "high-cpu" "warning" \
        "Container $svc CPU usage is ${cpu}% (> 85%)" \
        "Consider scaling worker count or inspecting 'eigenmatrix logs $svc'"
    fi
    if [ -n "$mp" ] && num_cmp "$mp" gt 85; then
      _add_alert "high-memory" "warning" \
        "Container $svc memory usage is ${mp}% (> 85%)" \
        "Raise SYNAPSE_WORKER_MEM_LIMIT or reduce worker count"
    fi

    [ "$first" = 1 ] || workers_json+=", "
    first=0
    workers_json+="{"
    workers_json+="\"name\": $(json_str "$svc")"
    workers_json+=", \"role\": $(json_str "$role")"
    workers_json+=", \"app\": $(json_str "$app")"
    workers_json+=", \"state\": $(json_str "$st")"
    workers_json+=", \"ready\": $(json_bool "$ready")"
    workers_json+=", \"health\": $([ -n "$health" ] && json_str "$health" || echo null)"
    workers_json+=", \"restart_count\": $rcnt"
    workers_json+=", \"uptime_seconds\": $(json_num "$up")"
    workers_json+=", \"cpu_percent\": $(json_float "$cpu")"
    workers_json+=", \"mem_usage\": $([ -n "$mu" ] && json_str "$mu" || echo null)"
    workers_json+=", \"mem_limit\": $([ -n "$ml" ] && json_str "$ml" || echo null)"
    workers_json+=", \"mem_percent\": $(json_float "$mp")"
    workers_json+="}"
    w_rows+=("$svc|$role|$st|${health:--}|$rcnt|${cpu:--}|${mu:--}|${mp:--}|$(status_uptime_human "$up")")
  done

  # Replication check
  local repl_checked=0
  REPL_CHECK_OK=0; REPL_MAIN_OK=0; REPL_WORKERS_TOTAL=0; REPL_WORKERS_OK=0; REPL_FAILED_SVCS=()
  if synapse_workers_enabled && [ "$docker_ok" = 1 ]; then
    repl_checked=1
    worker_replication_check || true
  fi

  # PostgreSQL connections
  pg_live_connections || true
  if [ "$PG_LIVE_SOURCE" = measured ] && [[ $PG_LIVE_MAX =~ ^[1-9][0-9]{0,7}$ ]] && [[ $PG_LIVE_ACTIVE =~ ^(0|[1-9][0-9]{0,7})$ ]]; then
    if [ $(( PG_LIVE_ACTIVE * 100 )) -gt $(( PG_LIVE_MAX * 80 )) ] || [ "$PG_BUDGET_TOTAL" -ge "$PG_LIVE_MAX" ]; then
      _add_alert "pg-connections-high" "warning" \
        "PostgreSQL connections are high (active: $PG_LIVE_ACTIVE / $PG_LIVE_MAX, projected max: $PG_BUDGET_TOTAL)" \
        "Raise PostgreSQL max_connections or lower SYNAPSE_DB_CP_MAX"
    fi
  elif [ "$PG_LIVE_SOURCE" = permission-restricted ] && [[ $PG_LIVE_MAX =~ ^[1-9][0-9]{0,7}$ ]]; then
    if [ "$PG_BUDGET_TOTAL" -ge "$PG_LIVE_MAX" ]; then
      _add_alert "pg-connections-high" "warning" \
        "Projected PostgreSQL connections ($PG_BUDGET_TOTAL) meet or exceed max_connections ($PG_LIVE_MAX); active count restricted by pg_stat_activity permissions" \
        "Raise PostgreSQL max_connections or lower SYNAPSE_DB_CP_MAX"
    elif [ $(( PG_BUDGET_TOTAL * 100 )) -gt $(( PG_LIVE_MAX * 85 )) ]; then
      _add_alert "pg-connections-high" "warning" \
        "Projected PostgreSQL connections ($PG_BUDGET_TOTAL) exceed 85% of max_connections ($PG_LIVE_MAX); active count restricted by pg_stat_activity permissions" \
        "Raise PostgreSQL max_connections or lower SYNAPSE_DB_CP_MAX"
    fi
  fi

  # Redis summary
  local req_by=() ritem
  while IFS= read -r ritem; do
    [ -n "$ritem" ] && req_by+=("$ritem")
  done < <(redis_required_by)
  local rlm=0 redis_probed=0
  ! redis_managed || rlm=1
  redis_probe_reset
  if redis_enabled && [ "$docker_ok" = 1 ]; then
    local SECRET_SETTINGS_CHECK=0
    read_only_secrets
    if ! store_locked; then
      if redis_managed; then
        local vk_cid=""
        vk_cid="$(compose ps -q --status running valkey 2>/dev/null | head -n 1 || true)"
        if [ -n "$vk_cid" ]; then
          resolve_versions
          redis_probe_run || true
          redis_probed=1
        fi
      elif redis_external; then
        resolve_versions
        redis_probe_run || true
        redis_probed=1
      fi
    fi
  fi

  # Additional advisory alerts
  if [ "$TOPO_DRIFT_DETECTED" = 1 ]; then
    local _dr="" _r
    for _r in ${TOPO_DRIFT_REASONS[@]+"${TOPO_DRIFT_REASONS[@]}"}; do _dr="${_dr:+$_dr; }$_r"; done
    _add_alert "topology-drift" "warning" \
      "Topology drift detected: $_dr" \
      "Run 'eigenmatrix config plan --diff' then 'eigenmatrix up' to reconcile"
  fi
  if redis_enabled && [ "$redis_probed" = 1 ]; then
    if [ "$REDIS_PROBE_REACHABLE" != 1 ]; then
      local _rerr="$REDIS_PROBE_ERROR"
      [ -n "$_rerr" ] || _rerr="check failed"
      _add_alert "redis-unreachable" "critical" \
        "Redis bus ($EFF_REDIS_MODE) is unreachable: $_rerr" \
        "Run 'eigenmatrix redis check' to diagnose connectivity"
    elif [ -n "$REDIS_PROBE_LATENCY_MS" ] && num_cmp "$REDIS_PROBE_LATENCY_MS" gt 25; then
      _add_alert "redis-latency-high" "warning" \
        "Redis PING latency is ${REDIS_PROBE_LATENCY_MS} ms (> 25 ms)" \
        "Check host load or network latency to Redis ($EFF_REDIS_HOST:$EFF_REDIS_PORT)"
    fi
  elif redis_managed && [ "$docker_ok" = 1 ]; then
    local vk_cid2=""
    vk_cid2="$(compose ps -q --status running valkey 2>/dev/null | head -n 1 || true)"
    if [ -z "$vk_cid2" ]; then
      _add_alert "redis-unreachable" "critical" \
        "Managed Valkey container is not running" \
        "Run 'eigenmatrix up' to start Valkey"
    fi
  fi
  if [ "$ENABLE_FEDERATION" = false ] && { [ "$EFF_TOPOLOGY_ID" = federation ] || [ "$EFF_FED_READERS" -gt 0 ] || [ "$EFF_FED_SENDERS" -gt 0 ]; }; then
    _add_alert "federation-preset-disabled" "info" \
      "Federation workers are configured while ENABLE_FEDERATION=false" \
      "Consider switching to 'standard' or 'client' via 'eigenmatrix topology set'"
  fi
  if [ "$rev_avail" = 1 ]; then
    _add_alert "preset-revision-available" "info" \
      "Preset revision update available ($rev_cfg -> $rev_reg)" \
      "Review 'eigenmatrix config plan --diff' and update SYNAPSE_TOPOLOGY_REVISION when ready"
  fi

  local alerts_json="" i
  mask_load
  for ((i = 0; i < ${#alert_ids[@]}; i++)); do
    [ "$i" -eq 0 ] || alerts_json+=", "
    alerts_json+="{\"id\": $(json_str "${alert_ids[$i]}"), \"severity\": $(json_str "${alert_sevs[$i]}"), \"message\": $(json_mstr "$(printf '%s' "${alert_msgs[$i]}" | term_sanitize)"), \"remediation\": $(json_mstr "$(printf '%s' "${alert_rems[$i]}" | term_sanitize)")}"
  done

  if [ "$as_json" = 1 ]; then
    local doc
    doc="$(cat <<EOF
{"schema": $JSON_SCHEMA, $(json_tool), "ok": true, "configured_topology": $(json_str "$EFF_TOPOLOGY_ID"), "origin": $(json_str "$EFF_TOPOLOGY_ORIGIN"), "origin_preset": $([ -n "$EFF_PRESET_ORIGIN" ] && json_str "$EFF_PRESET_ORIGIN" || echo null), "running_topology": $(json_str "$TOPO_RUNNING_ID"), "drift_detected": $(json_bool "$TOPO_DRIFT_DETECTED"), "drift_reasons": $(json_str_array ${TOPO_DRIFT_REASONS[@]+"${TOPO_DRIFT_REASONS[@]}"}), "preset_revision_configured": $(json_str "$rev_cfg"), "preset_revision_registry": $(json_str "$rev_reg"), "preset_revision_available": $(json_bool "$rev_avail"), "worker_count": $(synapse_worker_count), "workers": [$workers_json], "replication": {"checked": $(json_bool "$repl_checked"), "ok": $([ "$repl_checked" = 1 ] && json_bool "$REPL_CHECK_OK" || echo null), "main_9093_ok": $([ "$repl_checked" = 1 ] && json_bool "$REPL_MAIN_OK" || echo null), "workers_ok": $REPL_WORKERS_OK, "workers_total": $REPL_WORKERS_TOTAL, "failed_services": $(json_str_array ${REPL_FAILED_SVCS[@]+"${REPL_FAILED_SVCS[@]}"})}, "pg_connections": {"max_connections": $(json_num "$PG_LIVE_MAX"), "active": $(json_num "$PG_LIVE_ACTIVE"), "projected_max": $PG_BUDGET_TOTAL, "source": $(json_str "$PG_LIVE_SOURCE")}, "redis": {"mode": $(json_str "$EFF_REDIS_MODE"), "lifecycle_managed": $(json_bool "$rlm"), "required_by": $(json_str_array ${req_by[@]+"${req_by[@]}"}), "reachable": $([ "$EFF_REDIS_MODE" = disabled ] && echo null || { [ "$redis_probed" = 1 ] && json_bool "$REDIS_PROBE_REACHABLE" || echo false; }), "tls_enabled": $(json_bool "$EFF_REDIS_TLS"), "latency_ms": $(json_float "$REDIS_PROBE_LATENCY_MS")}, "advisory_alerts": [$alerts_json]}
EOF
)"
    json_write_masked "$doc"
    return 0
  fi

  {
    local _po="$EFF_PRESET_ORIGIN" _rlat="$REDIS_PROBE_LATENCY_MS"
    echo "Synapse Worker Topology Status:"
    echo "  configured:         $EFF_TOPOLOGY_ID (origin: $EFF_TOPOLOGY_ORIGIN${_po:+, preset: $_po})"
    echo "  running:            $TOPO_RUNNING_ID (drift: $([ "$TOPO_DRIFT_DETECTED" = 1 ] && echo YES || echo no))"
    echo "  preset revision:    $rev_cfg (registry: $rev_reg$([ "$rev_avail" = 1 ] && echo ", update available"))"
    echo "  redis:              mode=$EFF_REDIS_MODE (managed=$([ "$rlm" = 1 ] && echo yes || echo no), tls=$EFF_REDIS_TLS$([ "$redis_probed" = 1 ] && printf ', reachable=%s%s' "$([ "$REDIS_PROBE_REACHABLE" = 1 ] && echo yes || echo no)" "${_rlat:+, latency=${_rlat}ms}"))"
    if [ "$PG_LIVE_SOURCE" = measured ]; then
      echo "  pg connections:     ${PG_LIVE_ACTIVE} active / ${PG_LIVE_MAX} max (projected max: $PG_BUDGET_TOTAL) [measured]"
    elif [ "$PG_LIVE_SOURCE" = permission-restricted ]; then
      echo "  pg connections:     max ${PG_LIVE_MAX}, active restricted (projected max: $PG_BUDGET_TOTAL) [permission-restricted]"
    else
      echo "  pg connections:     projected max $PG_BUDGET_TOTAL (live count unavailable)"
    fi
    if [ "$repl_checked" = 1 ]; then
      echo "  replication (9093): $([ "$REPL_CHECK_OK" = 1 ] && echo "OK (main + $REPL_WORKERS_OK/$REPL_WORKERS_TOTAL workers)" || echo "DEGRADED (failed: ${REPL_FAILED_SVCS[*]})")"
    fi
    echo
    printf '  %-28s %-18s %-10s %-10s %-8s %-8s %-12s %s\n' "SERVICE" "ROLE" "STATE" "HEALTH" "RESTARTS" "CPU%" "MEM" "UPTIME"
    local row s1 s2 s3 s4 s5 s6 s7 s8 s9
    for row in "${w_rows[@]}"; do
      IFS='|' read -r s1 s2 s3 s4 s5 s6 s7 s8 s9 <<<"$row"
      printf '  %-28s %-18s %-10s %-10s %-8s %-8s %-12s %s\n' "$s1" "$s2" "$s3" "$s4" "$s5" "$s6" "$s7" "$s9"
    done
    if [ "${#alert_ids[@]}" -gt 0 ]; then
      echo
      echo "Advisory alerts:"
      for ((i = 0; i < ${#alert_ids[@]}; i++)); do
        echo "  [${alert_sevs[$i]}] (${alert_ids[$i]}) $(printf '%s' "${alert_msgs[$i]}" | term_sanitize)"
        echo "          remediation: $(printf '%s' "${alert_rems[$i]}" | term_sanitize)"
      done
    fi
  } | secret_mask
}

topology_set() {
  local usage_str="usage: eigenmatrix topology set <preset|custom|custom:<name>> [--client N] [--generic N] [--fed-reader N] [--fed-sender N] [--event-persister N] [--media true|false] [--appservice true|false] [--background true|false] [--redis auto|disabled|managed|external] [--mem-limit SIZE] [--main-mem-limit SIZE] [--cpus N] [--cp-max N|auto] [--stream-writers auto|main|offload] [--dry-run]"
  if [ $# -eq 0 ] || [ "$1" = -h ] || [ "$1" = --help ] || [ "$1" = help ]; then
    echo "$usage_str"
    return 0
  fi

  local target="$1"; shift
  setting_value_ok topology "$target" \
    || die "invalid topology '$target' (expected standard, lightweight, client, federation, media, bridge, balanced, high-throughput, custom, or custom:<name>)"

  local dry_run=0 has_role_flag=0
  local set_generic="" set_client="" set_fr="" set_fs="" set_ep=""
  local set_media="" set_as="" set_bg=""
  local set_redis="" set_wmem="" set_mmem="" set_wcpus="" set_cpmax="" set_swmode=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) dry_run=1; shift ;;
      --generic)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok workers "$2" || die "--generic must be an integer 0..8 (got '$2')"
        set_generic="$2"; has_role_flag=1; shift 2 ;;
      --client)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok workers "$2" || die "--client must be an integer 0..8 (got '$2')"
        set_client="$2"; has_role_flag=1; shift 2 ;;
      --fed-reader)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok workers4 "$2" || die "--fed-reader must be an integer 0..4 (got '$2')"
        set_fr="$2"; has_role_flag=1; shift 2 ;;
      --fed-sender)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok workers4 "$2" || die "--fed-sender must be an integer 0..4 (got '$2')"
        set_fs="$2"; has_role_flag=1; shift 2 ;;
      --event-persister)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok workers4 "$2" || die "--event-persister must be an integer 0..4 (got '$2')"
        set_ep="$2"; has_role_flag=1; shift 2 ;;
      --media)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok bool "$2" || die "--media must be true or false (got '$2')"
        set_media="$2"; has_role_flag=1; shift 2 ;;
      --appservice)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok bool "$2" || die "--appservice must be true or false (got '$2')"
        set_as="$2"; has_role_flag=1; shift 2 ;;
      --background)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok bool "$2" || die "--background must be true or false (got '$2')"
        set_bg="$2"; has_role_flag=1; shift 2 ;;
      --redis)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok redismode "$2" || die "--redis must be auto, disabled, managed, or external (got '$2')"
        set_redis="$2"; shift 2 ;;
      --mem-limit)
        [ $# -ge 2 ] || die "$usage_str"
        if [ "$2" != - ]; then
          setting_value_ok memlimit "$2" || die "--mem-limit must be - or a size like 512m, 1g (got '$2')"
        fi
        set_wmem="$2"; shift 2 ;;
      --main-mem-limit)
        [ $# -ge 2 ] || die "$usage_str"
        if [ "$2" != - ]; then
          setting_value_ok memlimit "$2" || die "--main-mem-limit must be - or a size like 1g, 2g (got '$2')"
        fi
        set_mmem="$2"; shift 2 ;;
      --cpus)
        [ $# -ge 2 ] || die "$usage_str"
        if [ "$2" != - ]; then
          setting_value_ok cpulimit "$2" || die "--cpus must be - or a decimal from 0.25 to 32 (got '$2')"
        fi
        set_wcpus="$2"; shift 2 ;;
      --cp-max)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok dbpool_auto "$2" || die "--cp-max must be auto or an integer 1..50 (got '$2')"
        set_cpmax="$2"; shift 2 ;;
      --stream-writers)
        [ $# -ge 2 ] || die "$usage_str"
        setting_value_ok swmode "$2" || die "--stream-writers must be auto, main, or offload (got '$2')"
        set_swmode="$2"; shift 2 ;;
      -h|--help|help) echo "$usage_str"; return 0 ;;
      *) die "$usage_str" ;;
    esac
  done

  if [ "$has_role_flag" = 1 ] && [ "$target" != custom ]; then
    die "per-role worker flags (--client, --generic, --fed-reader, --fed-sender, --event-persister, --media, --appservice, --background) can only be used with 'custom' topology (got '$target')"
  fi

  topology_registry_load
  local -a ops=()
  ops+=("set:SYNAPSE_TOPOLOGY=$target")

  case "$target" in
    standard|lightweight|client|federation|media|bridge|balanced|high-throughput)
      ops+=("set:SYNAPSE_TOPOLOGY_REVISION=$TOPOLOGY_REGISTRY_REVISION")
      ops+=("unset:SYNAPSE_WORKERS" "unset:SYNAPSE_CLIENT_WORKERS" "unset:SYNAPSE_FEDERATION_READERS"
            "unset:SYNAPSE_FEDERATION_SENDERS" "unset:SYNAPSE_FEDERATION_SENDER"
            "unset:SYNAPSE_EVENT_PERSISTERS" "unset:SYNAPSE_MEDIA_WORKER"
            "unset:SYNAPSE_APPSERVICE_WORKER" "unset:SYNAPSE_BACKGROUND_WORKER") ;;
    custom:*)
      ops+=("unset:SYNAPSE_TOPOLOGY_REVISION")
      ops+=("unset:SYNAPSE_WORKERS" "unset:SYNAPSE_CLIENT_WORKERS" "unset:SYNAPSE_FEDERATION_READERS"
            "unset:SYNAPSE_FEDERATION_SENDERS" "unset:SYNAPSE_FEDERATION_SENDER"
            "unset:SYNAPSE_EVENT_PERSISTERS" "unset:SYNAPSE_MEDIA_WORKER"
            "unset:SYNAPSE_APPSERVICE_WORKER" "unset:SYNAPSE_BACKGROUND_WORKER") ;;
    custom)
      ops+=("unset:SYNAPSE_TOPOLOGY_REVISION")
      if [ -n "$set_generic" ]; then
        ops+=("set:SYNAPSE_WORKERS=$set_generic")
        if [ "$set_generic" -gt 0 ] && [ -z "$set_client" ]; then
          ops+=("unset:SYNAPSE_CLIENT_WORKERS")
        fi
      fi
      if [ -n "$set_client" ]; then
        ops+=("set:SYNAPSE_CLIENT_WORKERS=$set_client")
        if [ "$set_client" -gt 0 ] && [ -z "$set_generic" ]; then
          ops+=("unset:SYNAPSE_WORKERS")
        fi
      fi
      [ -z "$set_fr" ] || ops+=("set:SYNAPSE_FEDERATION_READERS=$set_fr")
      if [ -n "$set_fs" ]; then
        ops+=("set:SYNAPSE_FEDERATION_SENDERS=$set_fs" "unset:SYNAPSE_FEDERATION_SENDER")
      fi
      [ -z "$set_ep" ] || ops+=("set:SYNAPSE_EVENT_PERSISTERS=$set_ep")
      [ -z "$set_media" ] || ops+=("set:SYNAPSE_MEDIA_WORKER=$set_media")
      [ -z "$set_as" ] || ops+=("set:SYNAPSE_APPSERVICE_WORKER=$set_as")
      [ -z "$set_bg" ] || ops+=("set:SYNAPSE_BACKGROUND_WORKER=$set_bg") ;;
  esac

  [ -z "$set_redis" ] || ops+=("set:REDIS_MODE=$set_redis")
  if [ -n "$set_wmem" ]; then
    if [ "$set_wmem" = - ]; then ops+=("unset:SYNAPSE_WORKER_MEM_LIMIT")
    else ops+=("set:SYNAPSE_WORKER_MEM_LIMIT=$set_wmem"); fi
  fi
  if [ -n "$set_mmem" ]; then
    if [ "$set_mmem" = - ]; then ops+=("unset:SYNAPSE_MAIN_MEM_LIMIT")
    else ops+=("set:SYNAPSE_MAIN_MEM_LIMIT=$set_mmem"); fi
  fi
  if [ -n "$set_wcpus" ]; then
    if [ "$set_wcpus" = - ]; then ops+=("unset:SYNAPSE_WORKER_CPUS")
    else ops+=("set:SYNAPSE_WORKER_CPUS=$set_wcpus"); fi
  fi
  [ -z "$set_cpmax" ] || ops+=("set:SYNAPSE_DB_CP_MAX=$set_cpmax")
  [ -z "$set_swmode" ] || ops+=("set:SYNAPSE_STREAM_WRITERS_MODE=$set_swmode")

  # Validate resulting configuration in an isolated subshell BEFORE touching config.env
  local val_err="" val_summary=""
  val_summary="$(
    _sim_default() { # <KEY>
      case "$1" in
        SYNAPSE_TOPOLOGY) echo "standard" ;;
        SYNAPSE_TOPOLOGY_REVISION|SYNAPSE_WORKER_MEM_LIMIT|SYNAPSE_MAIN_MEM_LIMIT|SYNAPSE_WORKER_CPUS) echo "-" ;;
        SYNAPSE_WORKERS|SYNAPSE_CLIENT_WORKERS|SYNAPSE_FEDERATION_READERS|SYNAPSE_FEDERATION_SENDERS|SYNAPSE_EVENT_PERSISTERS) echo "0" ;;
        SYNAPSE_FEDERATION_SENDER|SYNAPSE_MEDIA_WORKER|SYNAPSE_APPSERVICE_WORKER|SYNAPSE_BACKGROUND_WORKER) echo "false" ;;
        SYNAPSE_STREAM_WRITERS_MODE|SYNAPSE_DB_CP_MAX|REDIS_MODE) echo "auto" ;;
        *) echo "" ;;
      esac
    }
    local op k v
    for op in "${ops[@]}"; do
      case "$op" in
        set:*=*)
          k="${op#set:}"; k="${k%%=*}"; v="${op#set:"$k"=}"
          printf -v "$k" '%s' "$v"
          case " $CONFIG_NAMES " in *" $k "*) ;; *) CONFIG_NAMES="${CONFIG_NAMES} $k " ;; esac ;;
        unset:*)
          k="${op#unset:}"
          printf -v "$k" '%s' "$(_sim_default "$k")"
          CONFIG_NAMES=" ${CONFIG_NAMES} "
          CONFIG_NAMES="${CONFIG_NAMES//" $k "/ }" ;;
      esac
    done
    resolve_topology
    resolve_redis
    pg_connection_budget
    printf '%s|%s|%s|%s|%s\n' "$EFF_TOPOLOGY_ID" "$(synapse_worker_count)" "$EFF_REDIS_MODE" "$EFF_DB_CP_MAX" "$PG_BUDGET_TOTAL"
  )" || exit 1

  local sim_id sim_wc sim_rm sim_cp sim_pg
  IFS='|' read -r sim_id sim_wc sim_rm sim_cp sim_pg <<<"$val_summary"

  echo "Topology changes for $CONFIG_FILE:"
  local op k v cur_line cur_val
  for op in "${ops[@]}"; do
    case "$op" in
      set:*=*)
        k="${op#set:}"; k="${k%%=*}"; v="${op#set:"$k"=}"
        cur_line="$(grep -m1 -E "^${k}=" "$CONFIG_FILE" 2>/dev/null || true)"
        if [ -n "$cur_line" ]; then
          cur_val="${cur_line#*=}"
          if [ "$cur_val" = "$v" ] || [ "$cur_val" = "$(env_quote "$v")" ]; then
            echo "  = $k=$v (unchanged)"
          else
            echo "  ~ $k: $cur_val -> $v"
          fi
        else
          echo "  + $k=$v"
        fi ;;
      unset:*)
        k="${op#unset:}"
        cur_line="$(grep -m1 -E "^${k}=" "$CONFIG_FILE" 2>/dev/null || true)"
        if [ -n "$cur_line" ]; then
          echo "  - $k (was ${cur_line#*=})"
        fi ;;
    esac
  done
  echo
  echo "Resolved preview: topology=$sim_id, workers=$sim_wc, redis=$sim_rm, db_cp_max=$sim_cp, projected_pg_conns=$sim_pg"

  if [ "$dry_run" = 1 ]; then
    echo "(dry run: $CONFIG_FILE was not modified)"
    return 0
  fi

  config_env_apply "${ops[@]}"
  info "updated topology settings in $CONFIG_FILE"
  echo "Next steps: run 'eigenmatrix config plan --diff' to review changes, then 'eigenmatrix up' to apply."
}

cmd_topology() {
  local sub="${1:-}"
  if [ -z "$sub" ] || [ "$sub" = -h ] || [ "$sub" = --help ] || [ "$sub" = help ]; then
    echo "$TOPOLOGY_USAGE"
    return 0
  fi
  shift
  case "$sub" in
    list)          topology_list "$@" ;;
    status)        topology_status "$@" ;;
    recommend)     topology_recommend "$@" ;;
    set)           topology_set "$@" ;;
    details)       topology_details "$@" ;;
    save-custom)   topology_save_custom "$@" ;;
    delete-custom) topology_delete_custom "$@" ;;
    *)             die "$TOPOLOGY_USAGE" ;;
  esac
}

# ---------------------------------------------------- Redis / Valkey CLI ----

REDIS_USAGE="usage: eigenmatrix redis <status [--json] | check [--json] | purge-data [--yes]>"

# Probe result globals populated by redis_probe_run.
REDIS_PROBE_OK=0
REDIS_PROBE_REACHABLE=0
REDIS_PROBE_DNS_OK=0
REDIS_PROBE_TCP_OK=0
REDIS_PROBE_TLS_OK=""
REDIS_PROBE_AUTH_OK=0
REDIS_PROBE_VERSION_OK=""
REDIS_PROBE_CLUSTER_MODE=""
REDIS_PROBE_DB_OK=0
REDIS_PROBE_PUBSUB_OK=0
REDIS_PROBE_INFO_RESTRICTED=0
REDIS_PROBE_SERVER_KIND=""
REDIS_PROBE_VERSION=""
REDIS_PROBE_LATENCY_MS=""
REDIS_PROBE_USED_MEM=""
REDIS_PROBE_MAX_MEM=""
REDIS_PROBE_MAX_POLICY=""
REDIS_PROBE_CLIENTS=""
REDIS_PROBE_TLS_VER=""
REDIS_PROBE_NETWORK=""
REDIS_PROBE_ERROR=""
REDIS_PROBE_REMEDIATION=""
REDIS_PROBE_NOTES=()
REDIS_PROBE_STEPS=()

redis_probe_reset() {
  REDIS_PROBE_OK=0
  REDIS_PROBE_REACHABLE=0
  REDIS_PROBE_DNS_OK=0
  REDIS_PROBE_TCP_OK=0
  REDIS_PROBE_TLS_OK=""
  REDIS_PROBE_AUTH_OK=0
  REDIS_PROBE_VERSION_OK=""
  REDIS_PROBE_CLUSTER_MODE=""
  REDIS_PROBE_DB_OK=0
  REDIS_PROBE_PUBSUB_OK=0
  REDIS_PROBE_INFO_RESTRICTED=0
  REDIS_PROBE_SERVER_KIND=""
  REDIS_PROBE_VERSION=""
  REDIS_PROBE_LATENCY_MS=""
  REDIS_PROBE_USED_MEM=""
  REDIS_PROBE_MAX_MEM=""
  REDIS_PROBE_MAX_POLICY=""
  REDIS_PROBE_CLIENTS=""
  REDIS_PROBE_TLS_VER=""
  REDIS_PROBE_NETWORK=""
  REDIS_PROBE_ERROR=""
  REDIS_PROBE_REMEDIATION=""
  REDIS_PROBE_NOTES=()
  REDIS_PROBE_STEPS=()
}

# Pure Python 3 stdlib RESP2 read-only Redis/Valkey validator.
# Runs inside an ephemeral hardened container on the container network.
# NEVER executes FLUSHALL, FLUSHDB, CONFIG, ACL, SHUTDOWN, SET, or DEL.
redis_probe_py() {
  cat <<'PYEOF'
import ipaddress, os, re, secrets, socket, ssl, sys, time

MAX_LINE = 65536
MAX_BULK = 1048576
MAX_ARRAY = 256
MAX_DEPTH = 4
MAX_PUBSUB_ITERS = 64
DEADLINE = time.monotonic() + 12.0

host = os.environ.get("EM_REDIS_HOST", "")
port = int(os.environ.get("EM_REDIS_PORT", "6379"))
db = int(os.environ.get("EM_REDIS_DB", "0"))
use_tls = os.environ.get("EM_REDIS_TLS", "0") == "1"
username = os.environ.get("EM_REDIS_USER", "")
server_name = os.environ.get("EM_REDIS_SERVER_NAME", "eigenmatrix")
pass_file = os.environ.get("EM_REDIS_PASS_FILE", "")
ca_file = os.environ.get("EM_REDIS_CA_FILE", "")
cert_file = os.environ.get("EM_REDIS_CERT_FILE", "")
key_file = os.environ.get("EM_REDIS_KEY_FILE", "")

password = ""
if pass_file and os.path.isfile(pass_file):
    with open(pass_file, "r", encoding="utf-8", errors="replace") as fh:
        password = fh.read().rstrip("\r\n")

kv = {
    "ok": "0",
    "reachable": "0",
    "dns_ok": "0",
    "tcp_ok": "0",
    "tls_ok": "" if not use_tls else "0",
    "auth_ok": "0",
    "version_ok": "",
    "cluster_mode": "",
    "db_ok": "0",
    "pubsub_ok": "0",
    "info_restricted": "0",
    "server_kind": "",
    "version": "",
    "latency_ms": "",
    "used_memory_bytes": "",
    "maxmemory_bytes": "",
    "maxmemory_policy": "",
    "connected_clients": "",
    "tls_version": "",
    "error": "",
    "remediation": "",
}
notes = []
steps = []

_ANSI_RE = re.compile(
    r"\x1b\[[0-9:;<=>?]*[ -/]*[@-~]"
    r"|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"
    r"|\x1b[PX^_][^\x1b]*(?:\x1b\\)"
    r"|\x1b[@-Z\\-_]"
    r"|\x9b[0-9:;<=>?]*[ -/]*[@-~]"
    r"|\x9d[^\x07\x1b\x9c]*(?:\x07|\x1b\\|\x9c)"
    r"|[\x90\x98\x9e\x9f][^\x9c]*\x9c"
)
_CTRL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f]")

def clean(s):
    t = str(s)
    if password:
        t = t.replace(password, "<redacted>")
    t = _ANSI_RE.sub("", t)
    t = t.replace("\t", " ").replace("\r", " ").replace("\n", " ")
    t = _CTRL_RE.sub("", t)
    return t.strip()

def check_deadline(sock=None, cap=5.0):
    rem = DEADLINE - time.monotonic()
    if rem <= 0:
        raise TimeoutError("overall Redis probe deadline (12s) exceeded")
    if sock is not None:
        sock.settimeout(min(cap, max(0.05, rem)))
    return rem

def add_step(name, ok, status, detail):
    steps.append((name, "1" if ok else "0", status, clean(detail)))

def fail_out(err, rem=""):
    kv["ok"] = "0"
    kv["error"] = clean(err)
    kv["remediation"] = clean(rem)
    emit()
    sys.exit(1)

def emit():
    for k, v in kv.items():
        print(f"KV\t{k}\t{clean(v)}")
    for n in notes:
        print(f"NOTE\t{clean(n)}")
    for name, ok, st, det in steps:
        print(f"STEP\t{name}\t{ok}\t{st}\t{det}")

def encode_cmd(*args):
    parts = [f"*{len(args)}\r\n".encode("ascii")]
    for a in args:
        b = a.encode("utf-8") if isinstance(a, str) else bytes(a)
        parts.append(f"${len(b)}\r\n".encode("ascii"))
        parts.append(b)
        parts.append(b"\r\n")
    return b"".join(parts)

def read_line(rf, sock=None):
    check_deadline(sock)
    line = rf.readline(MAX_LINE + 1)
    if not line:
        raise EOFError("connection closed by Redis server")
    if len(line) > MAX_LINE:
        raise ValueError(f"RESP line exceeds {MAX_LINE}-byte cap")
    if not line.endswith(b"\n"):
        raise EOFError("truncated RESP line")
    return line.rstrip(b"\r\n")

def read_reply(rf, depth=0, sock=None):
    if depth > MAX_DEPTH:
        raise ValueError(f"RESP nesting depth exceeds cap ({MAX_DEPTH})")
    line = read_line(rf, sock=sock)
    if not line:
        raise ValueError("empty RESP reply")
    prefix = line[:1]
    body = line[1:]
    if prefix == b"+":
        return ("simple", body.decode("utf-8", errors="replace"))
    if prefix == b"-":
        return ("error", body.decode("utf-8", errors="replace"))
    if prefix == b":":
        return ("int", int(body))
    if prefix == b"$":
        n = int(body)
        if n < 0:
            return ("bulk", None)
        if n > MAX_BULK:
            raise ValueError(f"RESP bulk reply ({n} bytes) exceeds {MAX_BULK}-byte cap")
        check_deadline(sock)
        data = rf.read(n)
        if len(data) != n:
            raise EOFError("truncated RESP bulk reply")
        crlf = rf.read(2)
        if len(crlf) != 2:
            raise EOFError("truncated RESP bulk terminator")
        return ("bulk", data)
    if prefix == b"*":
        n = int(body)
        if n < 0:
            return ("array", None)
        if n > MAX_ARRAY:
            raise ValueError(f"RESP array length ({n}) exceeds cap ({MAX_ARRAY})")
        arr = [read_reply(rf, depth=depth + 1, sock=sock) for _ in range(n)]
        return ("array", arr)
    raise ValueError(f"unexpected RESP prefix: {prefix!r}")

def send_cmd(sock, rf, *args):
    check_deadline(sock)
    sock.sendall(encode_cmd(*args))
    return read_reply(rf, sock=sock)

def make_tls_context():
    if cert_file and not key_file:
        raise ValueError("REDIS_TLS_CLIENT_CERT is set but client private key file is missing")
    ctx = ssl.create_default_context(
        ssl.Purpose.SERVER_AUTH,
        cafile=(ca_file if ca_file else None),
    )
    ctx.check_hostname = True
    ctx.verify_mode = ssl.CERT_REQUIRED
    if hasattr(ssl, "TLSVersion"):
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    if cert_file and key_file:
        ctx.load_cert_chain(certfile=cert_file, keyfile=key_file)
    return ctx

_PRIVATE_NETS = (
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.168.0.0/16"),
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("169.254.0.0/16"),
    ipaddress.ip_network("::1/128"),
    ipaddress.ip_network("fc00::/7"),
    ipaddress.ip_network("fe80::/10"),
)

def is_private_resolved_ip(addr_str):
    ip = ipaddress.ip_address(addr_str.split("%", 1)[0])
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    return any(ip in net for net in _PRIVATE_NETS)

def open_conn(timeout=5.0, tls_ctx=None):
    rem = check_deadline()
    t = min(timeout, max(0.05, rem))
    raw = socket.create_connection((host, port), timeout=t)
    if tls_ctx is not None:
        raw = tls_ctx.wrap_socket(raw, server_hostname=host)
    check_deadline(raw, cap=timeout)
    return raw, raw.makefile("rb")

def parse_info(text):
    out = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or ":" not in line:
            continue
        k, v = line.split(":", 1)
        out[k.strip()] = v.strip()
    return out

def parse_ver(s):
    m = re.match(r"^(\d+)\.(\d+)", s or "")
    if not m:
        return None
    return (int(m.group(1)), int(m.group(2)))

# 1. DNS resolution (+ defense-in-depth private IP verification when TLS is off)
try:
    infos = socket.getaddrinfo(host, port, 0, socket.SOCK_STREAM)
    addrs = sorted({i[4][0] for i in infos})
    kv["dns_ok"] = "1"
    add_step("dns", True, "ok", f"resolved {host} to {', '.join(addrs[:4])}")
except OSError as exc:
    add_step("dns", False, "fail", f"DNS lookup failed for {host}: {exc}")
    fail_out(
        f"cannot resolve REDIS_HOST '{host}' from container network: {exc}",
        "Verify REDIS_HOST spelling, container DNS, and REDIS_NETWORK in config.env",
    )

if not use_tls:
    for a in addrs:
        try:
            priv_ok = is_private_resolved_ip(a)
        except ValueError:
            priv_ok = False
        if not priv_ok:
            add_step("tls", False, "fail", f"REDIS_HOST '{host}' resolved to public address {a} while TLS is disabled")
            fail_out(
                f"refusing unencrypted Redis connection to public resolved address {a} (for '{host}')",
                "Set REDIS_TLS=true in config.env",
            )

# 2. TCP connect
tls_ctx = None
if use_tls:
    try:
        tls_ctx = make_tls_context()
    except Exception as exc:
        add_step("tls", False, "fail", f"failed to initialize TLS context: {exc}")
        fail_out(
            f"cannot initialize TLS context: {exc}",
            "Check REDIS_TLS_CA, REDIS_TLS_CLIENT_CERT, and REDIS_TLS_CLIENT_KEY",
        )

try:
    raw_sock = socket.create_connection((host, port), timeout=min(5.0, max(0.05, DEADLINE - time.monotonic())))
    kv["tcp_ok"] = "1"
    add_step("tcp", True, "ok", f"TCP connected to {host}:{port}")
except OSError as exc:
    add_step("tcp", False, "fail", f"TCP connect to {host}:{port} failed: {exc}")
    fail_out(
        f"cannot connect to {host}:{port} over TCP: {exc}",
        "Ensure Redis is listening on that host/port, firewall allows container traffic, and REDIS_NETWORK is set if Redis runs in another local Docker stack",
    )

# 3. TLS handshake (strict verification; never weakened)
sock = raw_sock
if use_tls:
    try:
        sock = tls_ctx.wrap_socket(raw_sock, server_hostname=host)
        check_deadline(sock, cap=5.0)
        kv["tls_ok"] = "1"
        kv["tls_version"] = sock.version() or ""
        add_step("tls", True, "ok", f"TLS verified ({kv['tls_version'] or 'TLS'})")
    except Exception as exc:
        try:
            raw_sock.close()
        except Exception:
            pass
        add_step("tls", False, "fail", f"TLS handshake/verification failed: {exc}")
        fail_out(
            f"TLS verification failed for {host}:{port}: {exc}",
            "Verify the server certificate SAN matches REDIS_HOST and configure REDIS_TLS_CA if signed by a private CA",
        )
else:
    add_step("tls", True, "skip", "TLS disabled on private network")

rf = sock.makefile("rb")
kv["reachable"] = "1"

# 4. Authentication & PING latency
try:
    if username and password:
        kind, val = send_cmd(sock, rf, "AUTH", username, password)
        if kind == "error":
            add_step("auth", False, "fail", f"AUTH rejected: {val}")
            fail_out(
                f"Redis authentication failed for user '{username}': {val}",
                "Check REDIS_USERNAME and run 'eigenmatrix secrets set REDIS_PASSWORD'",
            )
    elif password:
        kind, val = send_cmd(sock, rf, "AUTH", password)
        if kind == "error":
            add_step("auth", False, "fail", f"AUTH rejected: {val}")
            fail_out(
                f"Redis authentication failed: {val}",
                "Run 'eigenmatrix secrets set REDIS_PASSWORD' with the server password",
            )
    t0 = time.monotonic()
    kind, val = send_cmd(sock, rf, "PING")
    dt_ms = round((time.monotonic() - t0) * 1000.0, 2)
    if kind == "error":
        add_step("auth", False, "fail", f"PING rejected: {val}")
        fail_out(
            f"Redis PING rejected: {val}",
            "Server likely requires authentication; run 'eigenmatrix secrets set REDIS_PASSWORD'",
        )
    pong = val.decode("utf-8", errors="replace") if isinstance(val, bytes) else str(val)
    if pong != "PONG":
        add_step("auth", False, "fail", f"unexpected PING reply: {pong}")
        fail_out(f"unexpected PING reply from {host}:{port}: {pong}", "Verify the endpoint is a Redis or Valkey server")
    kv["auth_ok"] = "1"
    kv["latency_ms"] = f"{dt_ms:.2f}"
    add_step("auth", True, "ok", f"authenticated PING -> PONG ({dt_ms:.2f}ms)")
except SystemExit:
    raise
except Exception as exc:
    add_step("auth", False, "fail", f"communication error during AUTH/PING: {exc}")
    fail_out(f"Redis AUTH/PING failed: {exc}", "Verify Redis protocol compatibility and TLS settings")

# 5. Version & Cluster check (INFO server / INFO cluster; ACL-tolerant)
try:
    kind, val = send_cmd(sock, rf, "INFO", "server")
    if kind == "error":
        kv["info_restricted"] = "1"
        notes.append(f"INFO server restricted by Redis ACL ({val}); version check skipped")
        add_step("version", True, "note", "INFO server restricted by ACL (permission_restricted)")
    else:
        text = val.decode("utf-8", errors="replace") if isinstance(val, bytes) else str(val or "")
        info = parse_info(text)
        v_valkey = info.get("valkey_version", "")
        v_redis = info.get("redis_version", "")
        if v_valkey:
            kv["server_kind"] = "valkey"
            kv["version"] = v_valkey
            pv = parse_ver(v_valkey)
            if pv and (pv[0] > 7 or (pv[0] == 7 and pv[1] >= 2)):
                kv["version_ok"] = "1"
                add_step("version", True, "ok", f"Valkey {v_valkey} (>= 7.2)")
            else:
                kv["version_ok"] = "0"
                add_step("version", False, "fail", f"Valkey {v_valkey} is below minimum 7.2")
                fail_out(f"Valkey {v_valkey} is unsupported (minimum Valkey 7.2)", "Upgrade external Valkey to 7.2 or newer")
        elif v_redis:
            kv["server_kind"] = "redis"
            kv["version"] = v_redis
            pv = parse_ver(v_redis)
            if pv and pv[0] >= 6:
                kv["version_ok"] = "1"
                add_step("version", True, "ok", f"Redis {v_redis} (>= 6.0)")
            else:
                kv["version_ok"] = "0"
                add_step("version", False, "fail", f"Redis {v_redis} is below minimum 6.0")
                fail_out(f"Redis {v_redis} is unsupported (minimum Redis 6.0)", "Upgrade external Redis to 6.0 or newer")
        else:
            notes.append("server did not report redis_version or valkey_version in INFO server")
            add_step("version", True, "note", "version field absent from INFO server")

        # Cluster mode check (Synapse does not support Redis Cluster)
        ckind, cval = send_cmd(sock, rf, "INFO", "cluster")
        if ckind != "error" and cval:
            ctext = cval.decode("utf-8", errors="replace") if isinstance(cval, bytes) else str(cval)
            cinfo = parse_info(ctext)
            if cinfo.get("cluster_enabled") == "1":
                kv["cluster_mode"] = "1"
                add_step("cluster", False, "fail", "cluster_enabled:1 detected (Synapse does not support Redis Cluster)")
                fail_out(
                    "external Redis has cluster_enabled:1; Synapse does not support Redis Cluster",
                    "Point REDIS_HOST to a standalone Redis or Valkey instance",
                )
            else:
                kv["cluster_mode"] = "0"
                add_step("cluster", True, "ok", "standalone mode (cluster_enabled:0)")
except SystemExit:
    raise
except Exception as exc:
    notes.append(f"INFO server check skipped: {exc}")
    add_step("version", True, "note", f"INFO server unavailable: {exc}")

# 6. SELECT db (if > 0)
if db > 0:
    try:
        kind, val = send_cmd(sock, rf, "SELECT", str(db))
        if kind == "error":
            add_step("db", False, "fail", f"SELECT {db} failed: {val}")
            fail_out(
                f"Redis SELECT {db} failed: {val}",
                "Verify REDIS_DB (0..15) is valid and permitted by Redis ACL",
            )
        kv["db_ok"] = "1"
        add_step("db", True, "ok", f"SELECT {db} succeeded")
    except SystemExit:
        raise
    except Exception as exc:
        add_step("db", False, "fail", f"SELECT {db} error: {exc}")
        fail_out(f"Redis SELECT {db} failed: {exc}", "Verify REDIS_DB and Redis server connectivity")
else:
    kv["db_ok"] = "1"
    add_step("db", True, "ok", "using default DB 0")

# 7. Read-only INFO memory & clients (best-effort; ACL-tolerant)
if kv["info_restricted"] != "1":
    try:
        mkind, mval = send_cmd(sock, rf, "INFO", "memory")
        if mkind == "error":
            kv["info_restricted"] = "1"
            notes.append(f"INFO memory restricted by Redis ACL ({mval})")
        elif mval:
            mtext = mval.decode("utf-8", errors="replace") if isinstance(mval, bytes) else str(mval)
            minfo = parse_info(mtext)
            if minfo.get("used_memory", "").isdigit():
                kv["used_memory_bytes"] = minfo["used_memory"]
            if minfo.get("maxmemory", "").isdigit():
                kv["maxmemory_bytes"] = minfo["maxmemory"]
            if minfo.get("maxmemory_policy"):
                kv["maxmemory_policy"] = minfo["maxmemory_policy"]
        clkind, clval = send_cmd(sock, rf, "INFO", "clients")
        if clkind != "error" and clval:
            cltext = clval.decode("utf-8", errors="replace") if isinstance(clval, bytes) else str(clval)
            clinfo = parse_info(cltext)
            if clinfo.get("connected_clients", "").isdigit():
                kv["connected_clients"] = clinfo["connected_clients"]
    except Exception:
        pass

# 8. End-to-end Pub/Sub probe (two connections, zero keys written)
sub_sock = None
try:
    sub_sock, sub_rf = open_conn(timeout=3.0, tls_ctx=tls_ctx)
    if username and password:
        k, v = send_cmd(sub_sock, sub_rf, "AUTH", username, password)
        if k == "error":
            raise RuntimeError(f"subscriber AUTH failed: {v}")
    elif password:
        k, v = send_cmd(sub_sock, sub_rf, "AUTH", password)
        if k == "error":
            raise RuntimeError(f"subscriber AUTH failed: {v}")
    if db > 0:
        k, v = send_cmd(sub_sock, sub_rf, "SELECT", str(db))
        if k == "error":
            raise RuntimeError(f"subscriber SELECT {db} failed: {v}")

    channel = f"{server_name}/__eigenmatrix_probe_{secrets.token_hex(8)}"
    nonce = f"probe_{secrets.token_hex(12)}"
    k, v = send_cmd(sub_sock, sub_rf, "SUBSCRIBE", channel)
    if k == "error":
        raise RuntimeError(f"SUBSCRIBE denied on '{server_name}/*': {v}")

    pk, pv = send_cmd(sock, rf, "PUBLISH", channel, nonce)
    if pk == "error":
        raise RuntimeError(f"PUBLISH denied on '{server_name}/*': {pv}")

    got = False
    sub_deadline = min(time.monotonic() + 3.0, DEADLINE)
    iters = 0
    while time.monotonic() < sub_deadline and iters < MAX_PUBSUB_ITERS:
        iters += 1
        rem = max(0.05, sub_deadline - time.monotonic())
        sub_sock.settimeout(rem)
        rk, rv = read_reply(sub_rf, sock=sub_sock)
        if rk == "array" and rv and len(rv) >= 3:
            mtype = rv[0][1]
            mchan = rv[1][1]
            mbody = rv[2][1]
            if isinstance(mtype, bytes):
                mtype = mtype.decode("utf-8", errors="replace")
            if isinstance(mchan, bytes):
                mchan = mchan.decode("utf-8", errors="replace")
            if isinstance(mbody, bytes):
                mbody = mbody.decode("utf-8", errors="replace")
            if mtype == "message" and mchan == channel and mbody == nonce:
                got = True
                break
    try:
        sub_sock.sendall(encode_cmd("UNSUBSCRIBE", channel))
    except Exception:
        pass
    if not got:
        if iters >= MAX_PUBSUB_ITERS:
            add_step("pubsub", False, "fail", f"Pub/Sub probe exceeded {MAX_PUBSUB_ITERS}-message read cap")
            fail_out(
                f"Redis Pub/Sub probe exceeded {MAX_PUBSUB_ITERS}-message read cap without receiving nonce",
                "Verify Redis Pub/Sub traffic and server responsiveness",
            )
        add_step("pubsub", False, "fail", "Pub/Sub probe message was not received within 3s")
        fail_out(
            "Redis Pub/Sub probe did not receive published nonce within 3s",
            f"Verify Redis ACL permits SUBSCRIBE, UNSUBSCRIBE, and PUBLISH on channels '{server_name}' and '{server_name}/*'",
        )
    kv["pubsub_ok"] = "1"
    add_step("pubsub", True, "ok", f"Pub/Sub round-trip succeeded on {server_name}/* (zero keys written)")
except SystemExit:
    raise
except Exception as exc:
    add_step("pubsub", False, "fail", f"Pub/Sub probe failed: {exc}")
    fail_out(
        f"Redis Pub/Sub probe failed: {exc}",
        f"Verify Redis ACL permits SUBSCRIBE, UNSUBSCRIBE, and PUBLISH on '{server_name}' and '{server_name}/*'",
    )
finally:
    for s in (sub_sock, sock):
        if s is not None:
            try:
                s.close()
            except Exception:
                pass

kv["ok"] = "1"
emit()
sys.exit(0)
PYEOF
}

# Run redis_probe_py inside an ephemeral hardened SYNAPSE_IMAGE container
# attached to the appropriate container network. Zero secrets on argv or env.
# Populates REDIS_PROBE_* globals; returns 0 on pass, 1 on failure.
redis_probe_run() {
  redis_probe_reset
  if ! redis_enabled; then
    REDIS_PROBE_OK=1
    return 0
  fi
  local net="" pass_mount=() tls_mounts=() env_args=() extra_mounts=()
  local host="$EFF_REDIS_HOST" port="$EFF_REDIS_PORT" db=0 tls_flag=0 user=""
  local pass_target="" ca_target="" cert_target="" key_target="" probe_tmp=""

  _redis_probe_cleanup() {
    [ -z "$probe_tmp" ] || rm -rf -- "$probe_tmp" 2>/dev/null || true
  }

  if redis_managed; then
    net="${COMPOSE_PROJECT}_default"
    if ! docker network inspect "$net" >/dev/null 2>&1; then
      REDIS_PROBE_ERROR="stack network $net does not exist yet"
      REDIS_PROBE_REMEDIATION="Run 'eigenmatrix up' to start the managed Valkey container"
      return 1
    fi
    local vpf; vpf="$(secret_file VALKEY_PASSWORD)"
    if [ -s "$vpf" ]; then
      pass_mount=(--mount "type=bind,src=$vpf,dst=/run/secrets/valkey_password,readonly")
      pass_target="/run/secrets/valkey_password"
    fi
  else
    db="$REDIS_DB"
    user="$REDIS_USERNAME"
    [ "$EFF_REDIS_TLS" != true ] || tls_flag=1
    if [ -n "$REDIS_NETWORK" ]; then
      if ! docker network inspect "$REDIS_NETWORK" >/dev/null 2>&1; then
        REDIS_PROBE_ERROR="external Docker network '$REDIS_NETWORK' does not exist"
        REDIS_PROBE_REMEDIATION="Create network '$REDIS_NETWORK' or fix REDIS_NETWORK in $CONFIG_FILE"
        return 1
      fi
      net="$REDIS_NETWORK"
    elif docker network inspect "${COMPOSE_PROJECT}_default" >/dev/null 2>&1; then
      net="${COMPOSE_PROJECT}_default"
    else
      net="bridge"
    fi
    local rpf; rpf="$(secret_file REDIS_PASSWORD)"
    if [ -s "$rpf" ]; then
      pass_mount=(--mount "type=bind,src=$rpf,dst=/run/secrets/redis_password,readonly")
      pass_target="/run/secrets/redis_password"
    fi
    if [ "$tls_flag" = 1 ]; then
      # Always stage fresh 0644 copies from the configured REDIS_TLS_CA and
      # REDIS_TLS_CLIENT_CERT paths (never preferring stale DATA_DIR/ca/*.pem)
      # so rotated certs and 0600 root-owned cert files work cleanly for RUN_UID.
      if [ -n "$REDIS_TLS_CA" ] || [ -n "$REDIS_TLS_CLIENT_CERT" ]; then
        probe_tmp="$(mktemp -d -t .eigenmatrix-redis-probe.XXXXXX)" || {
          REDIS_PROBE_ERROR="cannot create temporary directory for TLS certificate staging"
          return 1
        }
        chmod 755 "$probe_tmp"
      fi
      if [ -n "$REDIS_TLS_CA" ]; then
        pem_certs < "$REDIS_TLS_CA" > "$probe_tmp/redis_ca.crt" || {
          _redis_probe_cleanup
          REDIS_PROBE_ERROR="cannot read REDIS_TLS_CA ($REDIS_TLS_CA)"
          return 1
        }
        chmod 644 "$probe_tmp/redis_ca.crt"
        tls_mounts+=(--mount "type=bind,src=$probe_tmp/redis_ca.crt,dst=/run/secrets/redis_ca.crt,readonly")
        ca_target="/run/secrets/redis_ca.crt"
      elif [ -n "$EXTRA_CA_FILE" ] && [ -f "$(extra_ca_bundle synapse)" ]; then
        extra_mounts+=(--mount "type=bind,src=$(extra_ca_bundle synapse),dst=$EXTRA_CA_TARGET,readonly")
        env_args+=(-e "SSL_CERT_FILE=$EXTRA_CA_TARGET")
      fi
      if [ -n "$REDIS_TLS_CLIENT_CERT" ]; then
        pem_certs < "$REDIS_TLS_CLIENT_CERT" > "$probe_tmp/redis_client.crt" || {
          _redis_probe_cleanup
          REDIS_PROBE_ERROR="cannot read REDIS_TLS_CLIENT_CERT ($REDIS_TLS_CLIENT_CERT)"
          return 1
        }
        chmod 644 "$probe_tmp/redis_client.crt"
        tls_mounts+=(--mount "type=bind,src=$probe_tmp/redis_client.crt,dst=/run/secrets/redis_client.crt,readonly")
        cert_target="/run/secrets/redis_client.crt"
        local ck_src; ck_src="$(secret_file REDIS_TLS_CLIENT_KEY)"
        if [ -s "$ck_src" ]; then
          tls_mounts+=(--mount "type=bind,src=$ck_src,dst=/run/secrets/redis_client.key,readonly")
          key_target="/run/secrets/redis_client.key"
        fi
      fi
    fi
  fi
  REDIS_PROBE_NETWORK="$net"

  env_args+=(
    -e "EM_REDIS_HOST=$host"
    -e "EM_REDIS_PORT=$port"
    -e "EM_REDIS_DB=$db"
    -e "EM_REDIS_TLS=$tls_flag"
    -e "EM_REDIS_USER=$user"
    -e "EM_REDIS_SERVER_NAME=$MATRIX_SERVER_NAME"
    -e "EM_REDIS_PASS_FILE=$pass_target"
    -e "EM_REDIS_CA_FILE=$ca_target"
    -e "EM_REDIS_CERT_FILE=$cert_target"
    -e "EM_REDIS_KEY_FILE=$key_target"
    -e "EM_REDIS_MODE=$EFF_REDIS_MODE"
  )

  local out="" rc=0
  out="$(ONEOFF_TIMEOUT=20 oneoff "$SYNAPSE_IMAGE" -i --memory 128m --network "$net" --user "$RUN_UID:$RUN_GID" \
    --label "eigenmatrix.task=redis-check" \
    ${pass_mount[@]+"${pass_mount[@]}"} ${tls_mounts[@]+"${tls_mounts[@]}"} ${extra_mounts[@]+"${extra_mounts[@]}"} \
    ${env_args[@]+"${env_args[@]}"} --entrypoint python3 -- - < <(redis_probe_py) 2>&1)" || rc=$?
  _redis_probe_cleanup

  # Sanitize and mask untrusted server strings from the probe output.
  _rp_clean() { printf '%s\n' "$1" | secret_mask | term_sanitize; }

  local parsed=0 line tag k v s_st s_det
  while IFS=$'\t' read -r tag k v s_st s_det; do
    case "$tag" in
      KV)
        parsed=1
        case "$k" in
          ok) REDIS_PROBE_OK="$v" ;;
          reachable) REDIS_PROBE_REACHABLE="$v" ;;
          dns_ok) REDIS_PROBE_DNS_OK="$v" ;;
          tcp_ok) REDIS_PROBE_TCP_OK="$v" ;;
          tls_ok) REDIS_PROBE_TLS_OK="$v" ;;
          auth_ok) REDIS_PROBE_AUTH_OK="$v" ;;
          version_ok) REDIS_PROBE_VERSION_OK="$v" ;;
          cluster_mode) REDIS_PROBE_CLUSTER_MODE="$v" ;;
          db_ok) REDIS_PROBE_DB_OK="$v" ;;
          pubsub_ok) REDIS_PROBE_PUBSUB_OK="$v" ;;
          info_restricted) REDIS_PROBE_INFO_RESTRICTED="$v" ;;
          server_kind) REDIS_PROBE_SERVER_KIND="$(_rp_clean "$v")" ;;
          version) REDIS_PROBE_VERSION="$(_rp_clean "$v")" ;;
          latency_ms) REDIS_PROBE_LATENCY_MS="$v" ;;
          used_memory_bytes) REDIS_PROBE_USED_MEM="$v" ;;
          maxmemory_bytes) REDIS_PROBE_MAX_MEM="$v" ;;
          maxmemory_policy) REDIS_PROBE_MAX_POLICY="$(_rp_clean "$v")" ;;
          connected_clients) REDIS_PROBE_CLIENTS="$v" ;;
          tls_version) REDIS_PROBE_TLS_VER="$(_rp_clean "$v")" ;;
          error) REDIS_PROBE_ERROR="$(_rp_clean "$v")" ;;
          remediation) REDIS_PROBE_REMEDIATION="$(_rp_clean "$v")" ;;
        esac ;;
      NOTE)
        parsed=1
        REDIS_PROBE_NOTES+=("$(_rp_clean "$k")") ;;
      STEP)
        parsed=1
        REDIS_PROBE_STEPS+=("$k"$'\t'"$v"$'\t'"$s_st"$'\t'"$(_rp_clean "$s_det")") ;;
    esac
  done <<<"$out"

  if [ "$parsed" = 0 ]; then
    REDIS_PROBE_OK=0
    REDIS_PROBE_ERROR="in-container Redis probe failed (exit $rc): $(printf '%s' "$out" | tail -n 3 | tr '\n' ' ' | secret_mask | term_sanitize)"
    REDIS_PROBE_REMEDIATION="Verify Docker is running and $SYNAPSE_IMAGE is available"
    return 1
  fi
  [ "$REDIS_PROBE_OK" = 1 ] && [ "$rc" = 0 ]
}

# Fail-closed pre-flight validation of external Redis before 'eigenmatrix up'
# mutates live config files or running containers.
redis_preflight_check() {
  redis_external && synapse_workers_enabled || return 0
  info "validating external Redis $EFF_REDIS_HOST:$EFF_REDIS_PORT from container network before applying"
  if ! redis_probe_run; then
    local _pe="$REDIS_PROBE_ERROR" _pr="$REDIS_PROBE_REMEDIATION"
    [ -n "$_pe" ] || _pe="unreachable"
    die "external Redis pre-flight check failed for $EFF_REDIS_HOST:$EFF_REDIS_PORT: $_pe${_pr:+
  Hint: $_pr}
Nothing was changed; fix external Redis connectivity or credentials and run 'eigenmatrix redis check'"
  fi
  local _pk="$REDIS_PROBE_SERVER_KIND" _pv="$REDIS_PROBE_VERSION" _pl="$REDIS_PROBE_LATENCY_MS"
  [ -n "$_pk" ] || _pk="redis"
  [ -n "$_pv" ] || _pv="version-restricted"
  [ -n "$_pl" ] || _pl="0"
  info "external Redis pre-flight passed ($_pk $_pv, ${_pl}ms, Pub/Sub OK)"
}

# Stop all running Synapse workers and main Synapse atomically before 'compose up'
# whenever the effective Redis mode or endpoint changed versus the running stack.
# Prevents split-brain replication where some processes use the old bus and
# others use the new bus.
redis_atomic_cutover_stop() {
  local stamp="$DATA_DIR/.eigenmatrix-topology"
  local need_stop=0 prev_mode="" prev_hash="" cur_hash=""
  cur_hash="$(redis_endpoint_hash)"
  if [ -f "$stamp" ] && [ ! -L "$stamp" ] && topology_stamp_read "$stamp"; then
    prev_mode="$TOPO_STAMP_REDIS_MODE"
    prev_hash="$TOPO_STAMP_REDIS_ENDPOINT_HASH"
    if [ -n "$prev_mode" ] && [ "$prev_mode" != "$EFF_REDIS_MODE" ]; then
      need_stop=1
    elif [ -n "$prev_hash" ] && [ "$prev_hash" != "$cur_hash" ]; then
      need_stop=1
    fi
  fi
  # Also catch a running valkey container when switching away from managed.
  local vk_running=""
  vk_running="$(docker ps -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
    --filter "label=com.docker.compose.service=valkey" --filter status=running --filter status=restarting 2>/dev/null | head -n 1 || true)"
  if [ -n "$vk_running" ] && ! redis_managed; then
    need_stop=1
  fi
  [ "$need_stop" = 1 ] || return 0
  local cids=() cid
  while IFS= read -r cid; do
    [ -n "$cid" ] && cids+=("$cid")
  done < <(running_synapse_containers)
  [ "${#cids[@]}" -gt 0 ] || return 0
  info "Redis mode or endpoint changed (${prev_mode:-running} -> $EFF_REDIS_MODE): stopping Synapse and all workers for an atomic Redis bus cutover"
  docker stop "${cids[@]}" >/dev/null 2>&1 || die "could not stop running Synapse containers for atomic Redis cutover"
}

redis_check() {
  local as_json=0 arg
  for arg in "$@"; do
    case "$arg" in
      --json) as_json=1 ;;
      -h|--help|help) echo "usage: eigenmatrix redis check [--json]"; return 0 ;;
      *) die "usage: eigenmatrix redis check [--json]" ;;
    esac
  done
  local rlm=0
  ! redis_managed || rlm=1
  if ! redis_enabled; then
    if [ "$as_json" = 1 ]; then
      local doc
      doc="{\"schema\": $JSON_SCHEMA, $(json_tool), \"ok\": true, \"skipped\": true, \"mode\": \"disabled\", \"configured_mode\": $(json_str "$REDIS_MODE"), \"lifecycle_managed\": false, \"host\": null, \"port\": null, \"db\": 0, \"tls_enabled\": false, \"reachable\": false, \"steps\": [], \"notes\": [\"Redis is disabled; no check required\"]}"
      json_write_masked "$doc"
    else
      echo "Redis is disabled (REDIS_MODE=$REDIS_MODE; no enabled component requires Redis)."
    fi
    return 0
  fi

  check_tools
  read_only_secrets
  if store_locked; then
    if [ "$as_json" = 1 ]; then
      local doc
      mask_load
      doc="{\"schema\": $JSON_SCHEMA, $(json_tool), \"ok\": false, \"skipped\": false, \"mode\": $(json_str "$EFF_REDIS_MODE"), \"configured_mode\": $(json_str "$REDIS_MODE"), \"lifecycle_managed\": $(json_bool "$rlm"), \"host\": $(json_mstr "$EFF_REDIS_HOST"), \"port\": $(json_num "$EFF_REDIS_PORT"), \"db\": $(redis_external && echo "$REDIS_DB" || echo 0), \"tls_enabled\": $(json_bool "$EFF_REDIS_TLS"), \"reachable\": false, \"steps\": [], \"notes\": [], \"error\": \"the secrets store is locked\", \"remediation\": \"Run 'eigenmatrix secrets unlock' before 'eigenmatrix redis check'\"}"
      json_write_masked "$doc"
      return 1
    fi
    die "the secrets store is locked; run 'eigenmatrix secrets unlock' before 'eigenmatrix redis check'"
  fi
  redis_secret_check
  check_redis_network
  resolve_versions

  local ok=0
  if redis_probe_run; then ok=1; fi

  if [ "$as_json" = 1 ]; then
    local steps_json="" first=1 s_line s_name s_ok s_st s_det
    mask_load
    for s_line in ${REDIS_PROBE_STEPS[@]+"${REDIS_PROBE_STEPS[@]}"}; do
      IFS=$'\t' read -r s_name s_ok s_st s_det <<<"$s_line"
      [ "$first" = 1 ] || steps_json+=", "
      first=0
      steps_json+="{\"step\": $(json_str "$s_name"), \"ok\": $(json_bool "$s_ok"), \"status\": $(json_str "$s_st"), \"detail\": $(json_mstr "$s_det")}"
    done
    local doc
    doc="$(cat <<EOF
{"schema": $JSON_SCHEMA, $(json_tool), "ok": $(json_bool "$ok"), "skipped": false, "mode": $(json_str "$EFF_REDIS_MODE"), "configured_mode": $(json_str "$REDIS_MODE"), "lifecycle_managed": $(json_bool "$rlm"), "host": $(json_mstr "$EFF_REDIS_HOST"), "port": $(json_num "$EFF_REDIS_PORT"), "db": $(redis_external && echo "$REDIS_DB" || echo 0), "tls_enabled": $(json_bool "$EFF_REDIS_TLS"), "network": $([ -n "$REDIS_PROBE_NETWORK" ] && json_str "$REDIS_PROBE_NETWORK" || echo null), "server_kind": $([ -n "$REDIS_PROBE_SERVER_KIND" ] && json_str "$REDIS_PROBE_SERVER_KIND" || echo null), "version": $([ -n "$REDIS_PROBE_VERSION" ] && json_str "$REDIS_PROBE_VERSION" || echo null), "reachable": $(json_bool "$REDIS_PROBE_REACHABLE"), "dns_ok": $(json_bool "$REDIS_PROBE_DNS_OK"), "tcp_ok": $(json_bool "$REDIS_PROBE_TCP_OK"), "tls_ok": $([ -n "$REDIS_PROBE_TLS_OK" ] && json_bool "$REDIS_PROBE_TLS_OK" || echo null), "auth_ok": $(json_bool "$REDIS_PROBE_AUTH_OK"), "version_ok": $([ -n "$REDIS_PROBE_VERSION_OK" ] && json_bool "$REDIS_PROBE_VERSION_OK" || echo null), "cluster_mode": $([ -n "$REDIS_PROBE_CLUSTER_MODE" ] && json_bool "$REDIS_PROBE_CLUSTER_MODE" || echo null), "db_ok": $(json_bool "$REDIS_PROBE_DB_OK"), "pubsub_ok": $(json_bool "$REDIS_PROBE_PUBSUB_OK"), "info_restricted": $(json_bool "$REDIS_PROBE_INFO_RESTRICTED"), "latency_ms": $(json_float "$REDIS_PROBE_LATENCY_MS"), "used_memory_bytes": $(json_num "$REDIS_PROBE_USED_MEM"), "maxmemory_bytes": $(json_num "$REDIS_PROBE_MAX_MEM"), "maxmemory_policy": $([ -n "$REDIS_PROBE_MAX_POLICY" ] && json_str "$REDIS_PROBE_MAX_POLICY" || echo null), "connected_clients": $(json_num "$REDIS_PROBE_CLIENTS"), "steps": [$steps_json], "notes": $(json_str_array ${REDIS_PROBE_NOTES[@]+"${REDIS_PROBE_NOTES[@]}"}), "error": $([ -n "$REDIS_PROBE_ERROR" ] && json_mstr "$REDIS_PROBE_ERROR" || echo null), "remediation": $([ -n "$REDIS_PROBE_REMEDIATION" ] && json_mstr "$REDIS_PROBE_REMEDIATION" || echo null)}
EOF
)"
    json_write_masked "$doc"
    [ "$ok" = 1 ]
    return
  fi

  {
    local badge="[MANAGED]" _pn="$REDIS_PROBE_NETWORK" _pk="$REDIS_PROBE_SERVER_KIND" _pv="$REDIS_PROBE_VERSION" _pl="$REDIS_PROBE_LATENCY_MS" _pe="$REDIS_PROBE_ERROR"
    ! redis_external || badge="[EXTERNAL]"
    [ -n "$_pn" ] || _pn="none"
    [ -n "$_pk" ] || _pk="redis"
    [ -n "$_pv" ] || _pv="version-restricted"
    [ -n "$_pl" ] || _pl="0"
    [ -n "$_pe" ] || _pe="check failed"
    echo "Redis container-network check $badge ($EFF_REDIS_HOST:$EFF_REDIS_PORT, network: $_pn):"
    local s_line s_name s_ok s_st s_det
    for s_line in ${REDIS_PROBE_STEPS[@]+"${REDIS_PROBE_STEPS[@]}"}; do
      IFS=$'\t' read -r s_name s_ok s_st s_det <<<"$s_line"
      printf '  %-5s %-9s %s\n' "${s_st^^}" "$s_name" "$s_det"
    done
    local n
    for n in ${REDIS_PROBE_NOTES[@]+"${REDIS_PROBE_NOTES[@]}"}; do
      echo "  note: $n"
    done
    if [ "$ok" = 1 ]; then
      echo "Result: OK ($_pk $_pv, latency ${_pl}ms)"
    else
      echo "Result: FAIL — $_pe"
      [ -z "$REDIS_PROBE_REMEDIATION" ] || echo "Hint: $REDIS_PROBE_REMEDIATION"
    fi
  } | secret_mask
  [ "$ok" = 1 ]
}

redis_status() {
  local as_json=0 arg
  for arg in "$@"; do
    case "$arg" in
      --json) as_json=1 ;;
      -h|--help|help) echo "usage: eigenmatrix redis status [--json]"; return 0 ;;
      *) die "usage: eigenmatrix redis status [--json]" ;;
    esac
  done

  local req_by=() ritem
  while IFS= read -r ritem; do
    [ -n "$ritem" ] && req_by+=("$ritem")
  done < <(redis_required_by)

  local rlm=0 retained=0 notes=()
  ! redis_managed || rlm=1
  if ! redis_managed && [ -d "$DATA_DIR/valkey" ] && [ ! -L "$DATA_DIR/valkey" ]; then
    retained=1
    notes+=("retained managed Valkey data directory exists at $DATA_DIR/valkey (run 'eigenmatrix redis purge-data' to remove)")
  fi

  redis_probe_reset
  local probed=0 ok=1
  if redis_enabled; then
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
      read_only_secrets
      if store_locked; then
        notes+=("secrets are locked; live Redis probe skipped")
        ok=0
      elif redis_managed; then
        local vk_cid
        vk_cid="$(compose ps -q --status running valkey 2>/dev/null | head -n 1 || true)"
        if [ -n "$vk_cid" ]; then
          resolve_versions
          if redis_probe_run; then probed=1; ok=1; else probed=1; ok=0; fi
        else
          notes+=("managed Valkey container is not running")
          ok=0
        fi
      elif redis_external; then
        resolve_versions
        if redis_probe_run; then probed=1; ok=1; else probed=1; ok=0; fi
      fi
    else
      notes+=("Docker daemon unavailable; live Redis probe skipped")
      ok=0
    fi
  fi
  local pn
  for pn in ${REDIS_PROBE_NOTES[@]+"${REDIS_PROBE_NOTES[@]}"}; do
    notes+=("$pn")
  done

  if [ "$as_json" = 1 ]; then
    local rhost="null" rport="null" rpersist="null"
    mask_load
    [ -z "$EFF_REDIS_HOST" ] || rhost="$(json_mstr "$EFF_REDIS_HOST")"
    [ -z "$EFF_REDIS_PORT" ] || rport="$(json_num "$EFF_REDIS_PORT")"
    ! redis_managed || rpersist="$(json_str "$VALKEY_PERSISTENCE")"
    local doc
    doc="$(cat <<EOF
{"schema": $JSON_SCHEMA, $(json_tool), "ok": $(json_bool "$ok"), "mode": $(json_str "$EFF_REDIS_MODE"), "configured_mode": $(json_str "$REDIS_MODE"), "required_by": $(json_str_array ${req_by[@]+"${req_by[@]}"}), "explicit": $(json_bool "$REDIS_EXPLICIT"), "lifecycle_managed": $(json_bool "$rlm"), "host": $rhost, "port": $rport, "db": $(redis_external && echo "$REDIS_DB" || echo 0), "tls_enabled": $(json_bool "$EFF_REDIS_TLS"), "persistence": $rpersist, "maxmemory_setting": $(redis_managed && json_str "$EFF_VALKEY_MAXMEMORY" || echo null), "network": $(redis_external && [ -n "$REDIS_NETWORK" ] && json_str "$REDIS_NETWORK" || echo null), "version": $([ -n "$REDIS_PROBE_VERSION" ] && json_str "$REDIS_PROBE_VERSION" || echo null), "server_kind": $([ -n "$REDIS_PROBE_SERVER_KIND" ] && json_str "$REDIS_PROBE_SERVER_KIND" || echo null), "reachable": $([ "$EFF_REDIS_MODE" = disabled ] && echo null || json_bool "$REDIS_PROBE_REACHABLE"), "auth_ok": $([ "$EFF_REDIS_MODE" = disabled ] && echo null || json_bool "$REDIS_PROBE_AUTH_OK"), "pubsub_ok": $([ "$EFF_REDIS_MODE" = disabled ] && echo null || json_bool "$REDIS_PROBE_PUBSUB_OK"), "info_restricted": $(json_bool "$REDIS_PROBE_INFO_RESTRICTED"), "latency_ms": $(json_float "$REDIS_PROBE_LATENCY_MS"), "used_memory_bytes": $(json_num "$REDIS_PROBE_USED_MEM"), "maxmemory_bytes": $(json_num "$REDIS_PROBE_MAX_MEM"), "maxmemory_policy": $([ -n "$REDIS_PROBE_MAX_POLICY" ] && json_str "$REDIS_PROBE_MAX_POLICY" || echo null), "connected_clients": $(json_num "$REDIS_PROBE_CLIENTS"), "data_dir_retained": $(json_bool "$retained"), "notes": $(json_str_array ${notes[@]+"${notes[@]}"})}
EOF
)"
    json_write_masked "$doc"
    return 0
  fi

  {
    local badge="[DISABLED]"
    if redis_managed; then badge="[MANAGED]"; elif redis_external; then badge="[EXTERNAL]"; fi
    echo "Redis status $badge:"
    echo "  effective mode:     $EFF_REDIS_MODE (configured: $REDIS_MODE, explicit: $REDIS_EXPLICIT)"
    echo "  lifecycle managed:  $([ "$rlm" = 1 ] && echo "yes (bundled Valkey container)" || echo "no")"
    echo "  required by:        $([ "${#req_by[@]}" -gt 0 ] && echo "${req_by[*]}" || echo "none")"
    if redis_enabled; then
      echo "  endpoint:           $EFF_REDIS_HOST:$EFF_REDIS_PORT$(redis_external && printf ' (db=%s, tls=%s%s)' "$REDIS_DB" "$EFF_REDIS_TLS" "${REDIS_NETWORK:+, network=$REDIS_NETWORK}")"
      ! redis_managed || echo "  persistence:        $VALKEY_PERSISTENCE (maxmemory: $EFF_VALKEY_MAXMEMORY)"
      if [ "$probed" = 1 ]; then
        echo "  reachable:          $([ "$REDIS_PROBE_REACHABLE" = 1 ] && echo yes || echo no)"
        echo "  auth / pubsub:      auth=$([ "$REDIS_PROBE_AUTH_OK" = 1 ] && echo ok || echo fail), pubsub=$([ "$REDIS_PROBE_PUBSUB_OK" = 1 ] && echo ok || echo fail)"
        local _sk="$REDIS_PROBE_SERVER_KIND" _mm="$REDIS_PROBE_MAX_MEM" _mp="$REDIS_PROBE_MAX_POLICY"
        [ -n "$_sk" ] || _sk="redis"
        [ -n "$_mm" ] || _mm="0"
        [ -n "$_mp" ] || _mp="unknown"
        [ -z "$REDIS_PROBE_VERSION" ] || echo "  server version:     $_sk $REDIS_PROBE_VERSION"
        [ -z "$REDIS_PROBE_LATENCY_MS" ] || echo "  ping latency:       ${REDIS_PROBE_LATENCY_MS} ms"
        [ -z "$REDIS_PROBE_USED_MEM" ] || echo "  memory:             used=${REDIS_PROBE_USED_MEM} bytes, maxmemory=${_mm} bytes ($_mp)"
        [ -z "$REDIS_PROBE_CLIENTS" ] || echo "  connected clients:  $REDIS_PROBE_CLIENTS"
      fi
    fi
    if [ "$retained" = 1 ]; then
      echo "  retained data:      $DATA_DIR/valkey (preserved; run 'eigenmatrix redis purge-data' to delete)"
    fi
    local n
    for n in ${notes[@]+"${notes[@]}"}; do
      echo "  note: $n"
    done
  } | secret_mask
}

redis_purge_data() {
  local yes=0 arg
  for arg in "$@"; do
    case "$arg" in
      --yes) yes=1 ;;
      -h|--help|help) echo "usage: eigenmatrix redis purge-data [--yes]"; return 0 ;;
      *) die "usage: eigenmatrix redis purge-data [--yes]" ;;
    esac
  done
  if redis_managed; then
    die "cannot purge $DATA_DIR/valkey while managed Valkey is active (effective REDIS_MODE=managed); switch REDIS_MODE to disabled or external and run 'eigenmatrix up' first"
  fi
  local vk_running=""
  if command -v docker >/dev/null 2>&1; then
    vk_running="$(docker ps -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
      --filter "label=com.docker.compose.service=valkey" --filter status=running --filter status=restarting --filter status=paused 2>/dev/null | head -n 1 || true)"
  fi
  [ -z "$vk_running" ] || die "cannot purge $DATA_DIR/valkey while a valkey container is still running or paused; run 'eigenmatrix up' or 'eigenmatrix down' first"

  local vdir="$DATA_DIR/valkey"
  [ ! -L "$vdir" ] || die "refusing $vdir: it is a symbolic link"
  if [ ! -e "$vdir" ]; then
    info "no retained Valkey data directory at $vdir; nothing to remove"
    return 0
  fi
  [ -d "$vdir" ] || die "refusing $vdir: not a directory"
  if mountpoint -q -- "$vdir" 2>/dev/null || [ "$(stat -c %d -- "$vdir")" != "$(stat -L -c %d -- "$DATA_DIR")" ]; then
    die "refusing to delete $vdir: it is a separate mount point; unmount or empty it yourself"
  fi
  if [ "$yes" != 1 ]; then
    if [ ! -t 0 ]; then
      die "refusing to delete retained Valkey data at $vdir without a terminal; pass --yes to confirm"
    fi
    local ans=""
    IFS= read -r -p "Permanently delete retained Valkey data at $vdir? Type 'purge' to confirm: " ans || true
    [ "$ans" = purge ] || die "aborted; $vdir was not deleted"
  fi
  secure_data_dir
  # Service-writable directory: rename within root-owned DATA_DIR, then clear as
  # RUN_UID via scratch_clear (never walk or delete inside it as root).
  local old="$DATA_DIR/.valkey-purge-$$"
  mv -T -- "$vdir" "$old" || die "could not move $vdir aside for removal"
  scratch_clear "$old" && rmdir -- "$old" || die "could not remove $old (moved from $vdir)"
  info "removed retained Valkey data directory $vdir"
}

cmd_redis() {
  local sub="${1:-}"
  if [ -z "$sub" ] || [ "$sub" = -h ] || [ "$sub" = --help ] || [ "$sub" = help ]; then
    echo "$REDIS_USAGE"
    return 0
  fi
  shift
  case "$sub" in
    status)     redis_status "$@" ;;
    check)      redis_check "$@" ;;
    purge-data) redis_purge_data "$@" ;;
    *)          die "$REDIS_USAGE" ;;
  esac
}

# --- Hardware-aware full stack recommender (eigenmatrix recommend) ---------
# Supports --homeserver auto (heuristics pick optimal engine + topology) as
# well as explicit synapse, tuwunel, or continuwuity (honors the chosen server
# while computing a full hardware-tuned auto-config for that engine).
cmd_recommend() {
  local as_json=0 req_hs="auto" w_users=10 w_active="" w_fed="light"
  local w_bridges="none" w_calls="true" w_mas="false" w_media="low" w_pref="balanced"
  local usage_str="usage: eigenmatrix recommend [--homeserver auto|synapse|tuwunel|continuwuity] [--users N] [--active-users N] [--federation none|light|moderate|heavy] [--bridges none|few|many] [--calls true|false] [--mas true|false] [--media low|moderate|heavy] [--preference efficiency|balanced|performance] [--json]"

  while [ $# -gt 0 ]; do
    case "$1" in
      --json) as_json=1; shift ;;
      -h|--help|help) echo "$usage_str"; return 0 ;;
      --homeserver)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in auto|synapse|tuwunel|continuwuity) req_hs="$2" ;; *) die "--homeserver must be auto, synapse, tuwunel, or continuwuity (got '$2')" ;; esac
        shift 2 ;;
      --users)
        [ $# -ge 2 ] || die "$usage_str"
        [[ $2 =~ ^(0|[1-9][0-9]{0,6})$ ]] || die "--users must be a non-negative integer (got '$2')"
        w_users="$2"; shift 2 ;;
      --active-users)
        [ $# -ge 2 ] || die "$usage_str"
        [[ $2 =~ ^(0|[1-9][0-9]{0,6})$ ]] || die "--active-users must be a non-negative integer (got '$2')"
        w_active="$2"; shift 2 ;;
      --federation)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in none|light|moderate|heavy) w_fed="$2" ;; *) die "--federation must be none, light, moderate, or heavy (got '$2')" ;; esac
        shift 2 ;;
      --bridges)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in none|few|many) w_bridges="$2" ;; *) die "--bridges must be none, few, or many (got '$2')" ;; esac
        shift 2 ;;
      --calls)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in true|false) w_calls="$2" ;; *) die "--calls must be true or false (got '$2')" ;; esac
        shift 2 ;;
      --mas)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in true|false) w_mas="$2" ;; *) die "--mas must be true or false (got '$2')" ;; esac
        shift 2 ;;
      --media)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in low|moderate|heavy) w_media="$2" ;; *) die "--media must be low, moderate, or heavy (got '$2')" ;; esac
        shift 2 ;;
      --preference)
        [ $# -ge 2 ] || die "$usage_str"
        case "$2" in efficiency|balanced|performance) w_pref="$2" ;; *) die "--preference must be efficiency, balanced, or performance (got '$2')" ;; esac
        shift 2 ;;
      *) die "$usage_str" ;;
    esac
  done

  if [ -z "$w_active" ]; then
    if (( w_users <= 10 )); then w_active="$w_users"
    elif (( w_users <= 50 )); then w_active=$(( w_users / 2 ))
    else w_active=$(( w_users / 3 )); fi
  fi

  topology_registry_load
  hw_detect_host

  local ram_mib=0 avail_mib=0 cpus="$HW_DETECTED_CPUS"
  [ -n "$cpus" ] || cpus=0
  if [[ $HW_TOTAL_RAM_BYTES =~ ^[1-9][0-9]{0,17}$ ]]; then ram_mib=$(( HW_TOTAL_RAM_BYTES / 1048576 )); fi
  if [[ $HW_AVAIL_RAM_BYTES =~ ^(0|[1-9][0-9]{0,17})$ ]]; then avail_mib=$(( HW_AVAIL_RAM_BYTES / 1048576 )); fi

  local is_unraid=0 sug_uid=991 sug_gid=991 sug_data="./data" sug_http=80 sug_https=443
  if [ -f /etc/unraid-version ]; then
    is_unraid=1; sug_uid=99; sug_gid=100; sug_data="/mnt/user/appdata/matrix"; sug_http=18080; sug_https=18443
  elif [ "$(id -u)" != 0 ]; then
    sug_uid="$(id -u)"; sug_gid="$(id -g)"
  elif [ -n "${SUDO_UID:-}" ] && [ "$SUDO_UID" != 0 ]; then
    sug_uid="$SUDO_UID"; sug_gid="${SUDO_GID:-$SUDO_UID}"
  fi

  local rec_hs="$req_hs" hs_label="" topo_id="standard" topo_name="Monolithic Standard"
  local wcount=0 req_redis=0 pg_req=1 est_ram_min=512 est_ram_max=1024 est_cpus=2 confidence="high"
  local reasons=() warnings=()

  if [ "$HW_RAM_SOURCE" != measured ] || [ "$HW_CPU_SOURCE" != measured ]; then
    confidence="medium"
    warnings+=("Host CPU or RAM could not be fully measured; verify hardware headroom before scaling up.")
  fi

  if [ "$req_hs" = auto ]; then
    if [ "$w_mas" = true ]; then
      rec_hs="synapse"
      reasons+=("Selected Synapse because Matrix Authentication Service (MAS) OIDC is only supported on Synapse.")
    elif [ "$w_users" -gt 50 ] || [ "$w_bridges" = many ] || { [ "$w_fed" = heavy ] && [ "$ram_mib" -ge 4096 ]; }; then
      rec_hs="synapse"
      reasons+=("Selected Synapse for larger community / multi-bridge workload (${w_users} users, bridges=${w_bridges}, federation=${w_fed}) with worker scaling and REST admin APIs.")
    elif [ "$ram_mib" -lt 4096 ]; then
      rec_hs="tuwunel"
      reasons+=("Selected Tuwunel (Rust/RocksDB) because detected RAM (${ram_mib} MiB) fits a lightweight ~100 MB single-process server with native Element X and Element Call support.")
    elif [ "$w_users" -le 25 ] && [ "$w_pref" != performance ]; then
      rec_hs="tuwunel"
      reasons+=("Selected Tuwunel (Rust/RocksDB) for a personal/family server (${w_users} users): minimal RAM, embedded RocksDB (no PostgreSQL needed unless bridges are enabled), and fast Element X sync.")
    else
      rec_hs="synapse"
      reasons+=("Selected Synapse on ample hardware (${ram_mib} MiB RAM, ${cpus} CPU) for full ecosystem compatibility, optional worker scaling, and REST admin tooling.")
    fi
  else
    reasons+=("Honoring your selected homeserver engine ($req_hs) with hardware-tuned auto-configuration (${ram_mib} MiB RAM, ${cpus} CPU).")
  fi

  if [ "$rec_hs" = synapse ]; then
    hs_label="Synapse (Python / PostgreSQL)"
    pg_req=1
    local t_json=""
    t_json="$( ( exec 6>&1; topology_recommend --users "$w_users" --active-users "$w_active" --federation "$w_fed" --bridges "$w_bridges" --media "$w_media" --preference "$w_pref" --json ) 2>/dev/null || true )"
    if [ -n "$t_json" ]; then
      topo_id="$(sed -n 's/.*"preset_id": *"\([^"]*\)".*/\1/p' <<<"$t_json" | head -n 1)"
      topo_name="$(sed -n 's/.*"preset_name": *"\([^"]*\)".*/\1/p' <<<"$t_json" | head -n 1)"
      wcount="$(sed -n 's/.*"worker_count": *\([0-9]*\).*/\1/p' <<<"$t_json" | head -n 1)"
      est_ram_min="$(sed -n 's/.*"est_ram_mib_min": *\([0-9]*\).*/\1/p' <<<"$t_json" | head -n 1)"
      est_ram_max="$(sed -n 's/.*"est_ram_mib_max": *\([0-9]*\).*/\1/p' <<<"$t_json" | head -n 1)"
      est_cpus="$(sed -n 's/.*"est_cpu_cores": *\([0-9.]*\).*/\1/p' <<<"$t_json" | head -n 1)"
      if grep -q '"requires_redis": *true' <<<"$t_json"; then req_redis=1; else req_redis=0; fi
    fi
    [ -n "$topo_id" ] || topo_id="standard"
    [ -n "$topo_name" ] || topo_name="Monolithic Standard"
    [ -n "$wcount" ] || wcount=0
    [ -n "$est_ram_min" ] || est_ram_min=512
    [ -n "$est_ram_max" ] || est_ram_max=1024
    [ -n "$est_cpus" ] || est_cpus=2
    reasons+=("Auto-selected Synapse topology '$topo_id' ($topo_name, $wcount workers) for ${w_users} users on ${ram_mib} MiB RAM / ${cpus} CPUs.")
    if [ "$ram_mib" -gt 0 ] && [ "$ram_mib" -lt 2048 ]; then
      warnings+=("Host RAM (${ram_mib} MiB) is tight for Synapse + PostgreSQL; consider Tuwunel or Continuwuity if memory is constrained.")
      confidence="medium"
    fi
  else
    if [ "$rec_hs" = tuwunel ]; then
      hs_label="Tuwunel (Rust / RocksDB)"
    else
      hs_label="Continuwuity (Rust / RocksDB)"
    fi
    topo_id="single-rust"
    topo_name="Single-Process Rust (Embedded RocksDB)"
    wcount=0; req_redis=0
    if [ "$w_bridges" = none ]; then pg_req=0; else pg_req=1; fi
    if [ "$w_users" -le 25 ]; then
      est_ram_min=128; est_ram_max=384; est_cpus=1
    elif [ "$w_users" -le 100 ]; then
      est_ram_min=256; est_ram_max=768; est_cpus=2
    else
      est_ram_min=512; est_ram_max=1536; est_cpus=4
    fi
    if [ "$pg_req" = 0 ]; then
      reasons+=("Bundled PostgreSQL is automatically skipped (embedded RocksDB handles all homeserver data).")
    else
      reasons+=("Embedded RocksDB stores homeserver data while bundled PostgreSQL runs for your enabled bridges.")
    fi
    if [ "$w_mas" = true ]; then
      warnings+=("MAS (Matrix Authentication Service) is only supported on Synapse; built-in authentication will be used with $rec_hs.")
      confidence="medium"
    fi
    if [ "$w_users" -ge 250 ] && [ "$ram_mib" -gt 0 ] && [ "$ram_mib" -lt 2048 ]; then
      warnings+=("High user count (${w_users}) on ${ram_mib} MiB RAM may constrain RocksDB cache headroom.")
      confidence="medium"
    fi
  fi

  local rec_auth="synapse"
  if [ "$rec_hs" = synapse ] && [ "$w_mas" = true ]; then rec_auth="mas"; fi
  local rec_topo_setting="standard"
  [ "$rec_hs" != synapse ] || rec_topo_setting="$topo_id"
  local caps_json; caps_json="$(hs_capabilities_json "$rec_hs")"

  if [ "$as_json" = 1 ]; then
    json_write "{
  \"schema\": $JSON_SCHEMA,
  $(json_tool),
  \"ok\": true,
  \"exit_code\": 0,
  \"requested_homeserver\": $(json_str "$req_hs"),
  \"recommended_homeserver\": $(json_str "$rec_hs"),
  \"homeserver_label\": $(json_str "$hs_label"),
  \"topology_id\": $(json_str "$topo_id"),
  \"topology_name\": $(json_str "$topo_name"),
  \"worker_count\": $wcount,
  \"requires_redis\": $(json_bool "$req_redis"),
  \"postgres_required\": $(json_bool "$pg_req"),
  \"est_ram_mib_min\": $est_ram_min,
  \"est_ram_mib_max\": $est_ram_max,
  \"est_cpu_cores\": $est_cpus,
  \"confidence\": $(json_str "$confidence"),
  \"capabilities\": $caps_json,
  \"hardware\": {
    \"cpus\": $cpus,
    \"total_ram_mib\": $ram_mib,
    \"avail_ram_mib\": $avail_mib,
    \"cpu_source\": $(json_str "$HW_CPU_SOURCE"),
    \"ram_source\": $(json_str "$HW_RAM_SOURCE"),
    \"is_unraid\": $(json_bool "$is_unraid"),
    \"suggested_uid\": $sug_uid,
    \"suggested_gid\": $sug_gid,
    \"suggested_data_dir\": $(json_str "$sug_data"),
    \"suggested_http_port\": $sug_http,
    \"suggested_https_port\": $sug_https
  },
  \"recommended_settings\": {
    \"HOMESERVER\": $(json_str "$rec_hs"),
    \"SYNAPSE_TOPOLOGY\": $(json_str "$rec_topo_setting"),
    \"AUTH\": $(json_str "$rec_auth"),
    \"ENABLE_CALLS\": $(json_str "$w_calls"),
    \"ENABLE_ELEMENT\": \"true\",
    \"ENABLE_WELLKNOWN\": \"true\",
    \"RUN_UID\": $(json_str "$sug_uid"),
    \"RUN_GID\": $(json_str "$sug_gid"),
    \"DATA_DIR\": $(json_str "$sug_data")
  },
  \"reasons\": $(json_str_array ${reasons[@]+"${reasons[@]}"}),
  \"warnings\": $(json_str_array ${warnings[@]+"${warnings[@]}"})
}"
    return 0
  fi

  echo "Detected hardware: ${cpus} CPU(s), ${ram_mib} MiB total RAM (${avail_mib} MiB available)$( [ "$is_unraid" = 1 ] && echo " [Unraid -> UID $sug_uid:$sug_gid]" )"
  echo "Recommended engine:   $hs_label (HOMESERVER=$rec_hs)"
  echo "Recommended topology: $topo_name ($topo_id, $wcount workers, Redis=$([ "$req_redis" = 1 ] && echo yes || echo no), Postgres=$([ "$pg_req" = 1 ] && echo yes || echo no))"
  echo "Estimated footprint:  ${est_ram_min}-${est_ram_max} MiB RAM, ~${est_cpus} CPU(s) (confidence: $confidence)"
  local r
  for r in ${reasons[@]+"${reasons[@]}"}; do echo "  + $r"; done
  for r in ${warnings[@]+"${warnings[@]}"}; do echo "  ! $r"; done
}

# ------------------------------------------------------------------ main ----

main() {
  MAIN_ARGS=("$@")
  local cmd="${1:-}"; [ $# -gt 0 ] && shift
  case "$cmd" in
    "")
      if [ -t 0 ] && [ -t 1 ] && [ "${EIGENMATRIX_NO_TUI:-0}" != 1 ]; then
        cmd="tui"
      else
        usage; exit 0
      fi ;;
    -h|--help|help) usage; exit 0 ;;
    settings) cmd_settings "$@"; exit 0 ;;
    version|--version) cmd_version "$@"; exit $? ;;
    tui)
      case "${1:-}" in -h|--help|help) tui_usage; exit 0 ;; esac ;;
  esac
  # --json: one JSON document on standard output, and nothing else there
  # (json_begin), from here on (skip when help was requested).
  case " $* " in
    *" -h "*|*" --help "*) ;;
    *)
      if [ "${1:-}" != help ]; then
        case "$cmd" in
          status|doctor|upgrade-check|stats|troubleshoot) case " $* " in *" --json "*) json_begin ;; esac ;;
          update) case " $* " in *" --json "*) case " $* " in *" --check "*|*" --plan "*) json_begin ;; esac ;; esac ;;
          config) [ "${1:-}" != plan ] && [ "${1:-}" != state ] || case " $* " in *" --json "*) json_begin ;; esac ;;
          up) case " $* " in *" --plan "*) case " $* " in *" --json "*) json_begin ;; esac ;; esac ;;
          client) [ "${1:-}" != list ] || case " $* " in *" --json "*) json_begin ;; esac ;;
          bridge) [ "${1:-}" != health ] || case " $* " in *" --json "*) json_begin ;; esac ;;
          user) [ "${1:-}" != devices ] || case " $* " in *" --json "*) json_begin ;; esac ;;
          room) case "${1:-}" in list|show) case " $* " in *" --json "*) json_begin ;; esac ;; esac ;;
          report) case "${1:-}" in list|show) case " $* " in *" --json "*) json_begin ;; esac ;; esac ;;
          media) [ "${1:-}" != list ] || case " $* " in *" --json "*) json_begin ;; esac ;;
          federation) case "${1:-}" in list|show) case " $* " in *" --json "*) json_begin ;; esac ;; esac ;;
          topology) case "${1:-}" in list|details|recommend|status) case " $* " in *" --json "*) json_begin ;; esac ;; esac ;;
          recommend) case " $* " in *" --json "*) json_begin ;; esac ;;
          redis) case "${1:-}" in status|check) case " $* " in *" --json "*) json_begin ;; esac ;; esac ;;
        esac
      fi ;;
  esac
  # What a boot script runs ends in 0, EXIT_LOCKED or 1, from here on.
  case "$cmd $*" in
    # (Only these two: 'proxy-attach', say, exits 2 on purpose.)
    "boot "*|"secrets unlock "*--no-prompt*) trap exit_normalise EXIT ;;
  esac
  # The basic programs every command from here on uses (docs/hosts.md).
  host_tools_check
  stamp_file_init
  # The commands that only read: they change nothing (no secret made, no
  # mode tightened, nothing looked up: read_only_secrets); a bridge's folder
  # they cannot use is named and left out (bridges_trouble), and they never
  # wait for the lock.
  case "$cmd" in status|versions|logs|doctor|config|diagnose|preflight|upgrade-check|stats|troubleshoot|recommend) CMD_READS_ONLY=1 ;; esac
  if [ "$cmd" = tui ]; then
    case " $* " in *" --build "*) ;; *) CMD_READS_ONLY=1 ;; esac
  fi
  if [ "$cmd" = bridge ]; then case "${1:-}" in double-puppet) ;; *) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = client ]; then
    case "${1:-}" in
      ""|list|-h|--help|help) CMD_READS_ONLY=1 ;;
      configure) [ $# -gt 2 ] || CMD_READS_ONLY=1 ;;
    esac
  fi
  [ "$cmd" != up ] || case " $* " in *" --plan "*) CMD_READS_ONLY=1 ;; esac
  [ "$cmd" != update ] || case " $* " in *" --plan "*) CMD_READS_ONLY=1 ;; esac
  [ "$cmd" != db ] || [ "${1:-}" = adopt ] || CMD_READS_ONLY=1
  # ('email test' is not among them: it mounts files of this host into a
  # container, which needs the Docker of this host.)
  if [ "$cmd" = email ]; then case "${1:-}" in ""|show|status|-h|--help|help) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = secrets ]; then
    case "${1:-}" in ""|show|status|-h|--help|help) CMD_READS_ONLY=1 ;; esac
    if [ "${1:-}" = renew ] && [ $# -eq 2 ]; then
      case "${2:-}" in --list|-h|--help|help) CMD_READS_ONLY=1 ;; esac
    fi
  fi
  if [ "$cmd" = auth ]; then case "${1:-}" in ""|show|status|-h|--help|help) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = media ]; then case "${1:-}" in ""|show|list|-h|--help|help) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = room ]; then case "${1:-}" in ""|list|show|-h|--help|help) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = report ]; then case "${1:-}" in ""|list|show|-h|--help|help) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = federation ]; then case "${1:-}" in ""|list|show|-h|--help|help) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = topology ]; then
    case "${1:-}" in
      ""|list|details|recommend|status|-h|--help|help) CMD_READS_ONLY=1 ;;
      set) case " $* " in *" --dry-run "*) CMD_READS_ONLY=1 ;; esac ;;
    esac
  fi
  if [ "$cmd" = redis ]; then case "${1:-}" in ""|status|check|-h|--help|help) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = proxy ]; then case "${1:-}" in ""|recipe|-h|--help|help) CMD_READS_ONLY=1 ;; esac; fi
  if [ "$cmd" = user ] && [ "${1:-}" = devices ]; then CMD_READS_ONLY=1; fi
  OFFBOARD_SOFT_BRIDGES=0
  if [ "$cmd" = user ] && [ "${1:-}" = offboard ]; then
    OFFBOARD_SOFT_BRIDGES=1
    case " $* " in *" --dry-run "*) CMD_READS_ONLY=1 ;; esac
  fi
  # Before bash reads the settings files, which it runs as part of this script.
  check_code_exposure "$cmd"
  if [ "$cmd" = self-update ]; then cmd_self_update "$@"; exit $?; fi
  if [ "$cmd" = tui ]; then cmd_tui "$@"; exit $?; fi
  if [ "$cmd" = config ] && [ "${1:-}" = state ]; then shift; cmd_config_state "$@"; exit 0; fi
  if [ "$cmd" = recommend ]; then cmd_recommend "$@"; exit $?; fi
  if [ "$cmd" = setup ]; then cmd_setup "$@"; exit $?; fi
  if [ "$cmd" = topology ]; then
    case "${1:-}" in
      ""|-h|--help|help) cmd_topology "$@"; exit 0 ;;
      list|recommend) [ -f "$CONFIG_FILE" ] || { cmd_topology "$@"; exit 0; } ;;
    esac
  fi
  if [ "$cmd" = redis ]; then
    case "${1:-}" in
      ""|-h|--help|help) cmd_redis "$@"; exit 0 ;;
    esac
  fi
  if [ "$cmd" = restore ] && [ ! -f "$CONFIG_FILE" ]; then restore_seed_config "$@"; exit 0; fi
  # The commands that put the secret settings right, or show where they are,
  # work while they are not (set in two places, or missing).
  if [ "$cmd" = secrets ]; then
    case "${1:-}" in ""|show|status|set|unset|move) SECRET_SETTINGS_CHECK=0 ;; esac
  fi
  # Restore checks them against the archive's secrets folder (restore_run),
  # and defers custom:<name> topology loading until topologies/ is unpacked.
  if [ "$cmd" = restore ]; then
    SECRET_SETTINGS_CHECK=0
    RESTORE_DEFER_TOPOLOGY=1
  fi
  [ "$cmd ${1:-}" != "email password" ] || SECRET_SETTINGS_CHECK=0
  # The commands that may start services (the Compose version note).
  # (backup: a coordinated one, backup_run; a live one starts nothing.)
  case "$cmd" in up|restart|update|rollback|restore|boot|mas|auth|secrets|proxy-tls|proxy-attach|email|media|client) CMD_STARTS=1 ;; esac
  [ "$CMD_READS_ONLY" = 0 ] || CMD_STARTS=0
  LOCK_WHAT="$cmd${1:+ $1}"
  if [ "$CMD_READS_ONLY" = 1 ]; then LOCK_WANT=shared; else LOCK_WANT=exclusive; fi
  load_config
  # A server set up before whose data is not where it was: stop before
  # anything is written (restore puts a server in place, and writes the stamp).
  [ "$cmd" = restore ] || stamp_guard
  if [ "$cmd" = backup ] && [ "${1:-}" != encrypt ] && [ "${1:-}" != verify ]; then backup_watch; fi
  run_lock start
  # (Looked at again holding the lock, where another eigenmatrix may have
  # been replacing what is in DATA_DIR: stamp_guard.)
  [ "$STAMP_RECHECK" = 0 ] || stamp_guard locked
  # (And the media: media_guard, for what may start the homeserver or
  # read its media.)
  case "$cmd ${1:-}" in
    restore\ *|media\ *|down\ *|logs\ *|user\ *|invite\ *|room\ *|report\ *|federation\ *|topology\ *|redis\ *|backup-key\ *|"backup encrypt"|"backup verify"|"secrets unlock") ;;
    *) [ "$CMD_READS_ONLY" = 1 ] || media_guard ;;
  esac
  # (From here on, a run started again says everything: see said_before.)
  SAY_KEEP=0
  # Kept encrypted and locked: the commands that start or change the server
  # open the store themselves (with the configured key; a passphrase is asked
  # for at a terminal). The others say it is locked.
  [ "$CMD_READS_ONLY" = 1 ] || case "$cmd" in up|init|render|update|rollback|restore|restart|mas|auth|proxy-tls|media|client) SECRETS_MAY_UNLOCK=1 ;; esac
  # Whose the running server is, before the command writes anything.
  stack_owner_guard "$cmd" "$@"
  case "$cmd" in
    init)    cmd_init "$@" ;;
    preflight) cmd_preflight "$@" ;;
    render)  cmd_render "$@" ;;
    up)      cmd_up "$@" ;;
    down)    cmd_down "$@" ;;
    restart) cmd_restart "$@" ;;
    status)  cmd_status "$@" ;;
    logs)    cmd_logs "$@" ;;
    user)    cmd_user "$@" ;;
    room)    cmd_room "$@" ;;
    report)  cmd_report "$@" ;;
    federation) cmd_federation "$@" ;;
    stats)   cmd_stats "$@" ;;
    invite)  cmd_invite "$@" ;;
    bridge)  cmd_bridge "$@" ;;
    client)  cmd_client "$@" ;;
    topology) cmd_topology "$@" ;;
    redis)   cmd_redis "$@" ;;
    mas)     cmd_mas "$@" ;;
    auth)    cmd_auth "$@" ;;
    email)   cmd_email "$@" ;;
    db)      cmd_db "$@" ;;
    versions) cmd_versions "$@" ;;
    upgrade-check) cmd_upgrade_check "$@" ;;
    update)  cmd_update "$@" ;;
    rollback) cmd_rollback "$@" ;;
    backup)  cmd_backup "$@" ;;
    backup-key) cmd_backup_key "$@" ;;
    secrets) cmd_secrets "$@" ;;
    boot)    cmd_boot "$@" ;;
    restore) cmd_restore "$@" ;;
    media)   cmd_media "$@" ;;
    doctor)  cmd_doctor "$@" ;;
    diagnose) cmd_diagnose "$@" ;;
    troubleshoot) cmd_troubleshoot "$@" ;;
    config)  cmd_config "$@" ;;
    proxy)   cmd_proxy "$@" ;;
    proxy-tls) cmd_proxy_tls "$@" ;;
    proxy-attach) cmd_proxy_attach "$@" ;;
    *)       usage; die "unknown command: $cmd" ;;
  esac
  # Done, but a service is not ready: EXIT_UNREADY, for every command that
  # starts the stack (up, and the ones that end with it: proxy-tls renew,
  # secrets enable, off, set, move and unset, email password), update,
  # rollback, restart, status, and the move to the sign-in service and back
  # (mas migrate, mas revert: once their own checks after 'up' passed).
  # Restore and boot exit with it themselves.
  ready_exit
}

