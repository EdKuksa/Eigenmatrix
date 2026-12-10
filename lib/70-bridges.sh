# shellcheck shell=bash
# ------------------------------------------------- who may use a bridge ----
#
# Who may use each bridge and what it may do (docs/bridges/README.md,
# "Who may use a bridge"): BRIDGE_<NAME>_USERS and _ADMINS (rendered into
# bridge.permissions), _RELAY and _HISTORY, and double puppeting
# (BRIDGE_DOUBLE_PUPPET, for the accounts BRIDGE_DOUBLE_PUPPET_USERS names,
# through a registration of eigenmatrix's own: render_double_puppet).

# A bridge's own setting (BRIDGE_<NAME>_<SUFFIX>), as applied.
bridge_setting() { # <name> <USERS|ADMINS|RELAY|HISTORY|ENCRYPTION>
  local v
  case "$2" in
    USERS) v="$(bridge_var "$1" USERS)" ;;
    ADMINS) v="$(bridge_var "$1" ADMINS)" ;;
    RELAY) v="$(bridge_var "$1" RELAY)" ;;
    HISTORY) v="$(bridge_var "$1" HISTORY)" ;;
    ENCRYPTION) v="$(bridge_var "$1" ENCRYPTION)" ;;
    *) die "internal error: bridge_setting $2" ;;
  esac
  printf '%s\n' "${!v}"
}

# Whether a bridge supports managed end-to-bridge encryption with MSC4190:
# iMessage has no msc4190 (cannot do encryption under AUTH=mas) and Twitter
# has no upstream encryption implementation.
bridge_encryption_can() { # <name>
  case "$1" in imessage|twitter|irc|email) return 1 ;; *) return 0 ;; esac
}

# Effective encryption mode for a bridge: BRIDGE_<NAME>_ENCRYPTION if set,
# else BRIDGE_ENCRYPTION (off|on|required).
bridge_encryption() { # <name>
  local v; v="$(bridge_setting "$1" ENCRYPTION)"
  [ -n "$v" ] || v="$BRIDGE_ENCRYPTION"
  printf '%s\n' "$v"
}

# True if any switched-on bridge has encryption set to on or required.
any_bridge_encryption_on() {
  local b
  for b in $BRIDGES; do
    [ "$(bridge_encryption "$b")" = off ] || return 0
  done
  return 1
}

# The yq expression for bridge encryption, branching on config schema shape
# (bridgev2 top-level .encryption vs legacy v1 .bridge.encryption, and only
# setting self_sign where the schema has it). Leaves pickle_key, delete_keys,
# verification_levels and rotation untouched.
bridge_encryption_expr() { # <name>
  local mode allow=false def=false req=false ss=false msc_expr
  mode="$(bridge_encryption "$1")"
  case "$mode" in
    off) msc_expr='with(select(has("msc4190")); .msc4190 = false)' ;;
    on) allow=true; def=true; req=false; ss=true; msc_expr='.msc4190 = true' ;;
    required) allow=true; def=true; req=true; ss=true; msc_expr='.msc4190 = true' ;;
  esac
  printf '%s' "with(select(has(\"encryption\")); .encryption |= (.allow = $allow | .default = $def | .require = $req | $msc_expr | .appservice = false | with(select(has(\"self_sign\")); .self_sign = $ss))) | with(select((has(\"encryption\") | not) and (.bridge | has(\"encryption\"))); .bridge.encryption |= (.allow = $allow | .default = $def | .require = $req | $msc_expr | .appservice = false | with(select(has(\"self_sign\")); .self_sign = $ss)))"
}

# Read encryption.allow, encryption.msc4190 and encryption.require from bridge
# <name>'s current config.yaml via a single svc_read call (never read as root).
# Sets BRIDGE_CFG_ENC_ALLOW, BRIDGE_CFG_ENC_MSC4190 and BRIDGE_CFG_ENC_REQUIRE
# (strictly literal true or false). Returns 1 if config.yaml does not exist,
# 2 if it could not be read, was refused by svc_io, or failed strict YAML
# structure validation.
BRIDGE_CFG_ENC_ALLOW=false; BRIDGE_CFG_ENC_MSC4190=false; BRIDGE_CFG_ENC_REQUIRE=false
bridge_config_encryption_state() { # <name>
  local name="$1" cfg text out k v img rc=0 seen=0 yq_expr
  BRIDGE_CFG_ENC_ALLOW=false; BRIDGE_CFG_ENC_MSC4190=false; BRIDGE_CFG_ENC_REQUIRE=false
  cfg="$(bridge_dir "$name")/config.yaml"
  svc_read "$cfg" text 2>/dev/null || rc=$?
  case "$rc" in
    0) ;;
    1) return 1 ;;
    *) return 2 ;;
  esac
  img="$(bridge_image "$name")"
  if bridge_is_mautrix "$name" && docker image inspect "$img" >/dev/null 2>&1; then
    yq_expr='(select(tag == "!!map") // error("root not map")) |
      (select((.encryption == null) or (.encryption | tag == "!!map")) // error("encryption not map")) |
      (select((.bridge == null) or (.bridge | tag == "!!map")) // error("bridge not map")) |
      (select((.bridge == null) or (.bridge.encryption == null) or (.bridge.encryption | tag == "!!map")) // error("bridge.encryption not map")) |
      ((select(.encryption | tag == "!!map") | .encryption) // (select(.bridge.encryption | tag == "!!map") | .bridge.encryption) // {}) |
      {"allow": ((.allow | tag == "!!bool") and .allow == true), "msc4190": ((.msc4190 | tag == "!!bool") and .msc4190 == true), "require": ((.require | tag == "!!bool") and .require == true)}'
    out="$(printf '%s\n' "$text" | oneoff "$img" -i --network none --entrypoint yq -- -o=props e "$yq_expr" - 2>/dev/null)" || return 2
  elif [ -n "${SYNAPSE_IMAGE:-}" ] && docker image inspect "$SYNAPSE_IMAGE" >/dev/null 2>&1; then
    out="$(printf '%s\n' "$text" | oneoff "$SYNAPSE_IMAGE" -i --network none --entrypoint python3 -- -c '
import sys, yaml
d = yaml.safe_load(sys.stdin)
if not isinstance(d, dict):
    sys.exit(2)
enc = d.get("encryption")
if enc is not None and not isinstance(enc, dict):
    sys.exit(2)
br = d.get("bridge")
if br is not None and not isinstance(br, dict):
    sys.exit(2)
benc = br.get("encryption") if isinstance(br, dict) else None
if benc is not None and not isinstance(benc, dict):
    sys.exit(2)
target = enc if isinstance(enc, dict) else (benc if isinstance(benc, dict) else {})
for k in ("allow", "msc4190", "require"):
    print(f"{k} = " + ("true" if target.get(k) is True else "false"))
' 2>/dev/null)" || return 2
  else
    return 2
  fi
  while IFS= read -r k; do
    v="${k#* = }"; k="${k%% = *}"
    case "$k" in
      allow)   case "$v" in true) BRIDGE_CFG_ENC_ALLOW=true ;; *) BRIDGE_CFG_ENC_ALLOW=false ;; esac; seen=$((seen + 1)) ;;
      msc4190) case "$v" in true) BRIDGE_CFG_ENC_MSC4190=true ;; *) BRIDGE_CFG_ENC_MSC4190=false ;; esac; seen=$((seen + 1)) ;;
      require) case "$v" in true) BRIDGE_CFG_ENC_REQUIRE=true ;; *) BRIDGE_CFG_ENC_REQUIRE=false ;; esac; seen=$((seen + 1)) ;;
    esac
  done <<<"$out"
  [ "$seen" -eq 3 ] || return 2
  return 0
}

# The entries of a list setting (spaces or commas between them), one per line.
list_items() { # <value>
  local -a items; local i
  IFS=', ' read -ra items <<<"$1"
  for i in ${items[@]+"${items[@]}"}; do [ -z "$i" ] || printf '%s\n' "$i"; done
}

# Who may administer a bridge: BRIDGE_<NAME>_ADMINS, else BRIDGE_ADMIN, else
# none.
bridge_admins() { # <name>
  local v; v="$(bridge_setting "$1" ADMINS)"
  [ -n "$v" ] || v="${BRIDGE_ADMIN:-none}"
  printf '%s\n' "$v"
}

# The history a new room gets: BRIDGE_<NAME>_HISTORY, else the framework's
# own default (none, but recent for iMessage, whose default imports the last
# messages of each chat).
bridge_history() { # <name>
  local v; v="$(bridge_setting "$1" HISTORY)"
  [ -n "$v" ] || { [ "$(bridge_framework "$1")" = imessage ] && v=recent || v=none; }
  printf '%s\n' "$v"
}

# The yq expression for it, per framework (load_bridge_access_config has
# refused what a framework cannot do). recent: the framework's own amount
# (the image's example config says it), a number: that many messages.
bridge_history_expr() { # <name>
  local h; h="$(bridge_history "$1")"
  case "$(bridge_framework "$1"),$h" in
    newer,none) echo '.backfill.enabled = false' ;;
    newer,recent) echo '.backfill.enabled = true' ;;
    newer,*) echo ".backfill.enabled = true | .backfill.max_initial_messages = $h" ;;
    discord,none) echo '.bridge.backfill.forward_limits.initial.dm = 0 | .bridge.backfill.forward_limits.initial.channel = 0 | .bridge.backfill.forward_limits.initial.thread = 0' ;;
    discord,*) echo ".bridge.backfill.forward_limits.initial.dm = $h | .bridge.backfill.forward_limits.initial.channel = $h | .bridge.backfill.forward_limits.initial.thread = $h" ;;
    imessage,none) echo '.bridge.backfill.enable = false' ;;
    imessage,recent) echo '.bridge.backfill.enable = true' ;;
    imessage,*) echo ".bridge.backfill.enable = true | .bridge.backfill.initial_limit = $h" ;;
  esac
}

# The bridge's permissions (newer and Discord's framework), as a JSON
# mapping: a key is a Matrix ID, or a server (every account there), and
# the bridge looks for the ID first, then its server, then "*". The users
# (BRIDGE_<NAME>_USERS: all is this server) get the level user, the admins
# admin; an admin is always a user, also where a server is an admin and
# one of its accounts is named as a user. Nobody else gets anything: no
# "*" key, so an account of another server not named gets no level at all
# (not even relay's).
bridge_permissions_json() { # <name>
  local -A lvl=(); local -a order=(); local users admins item k d out="" sep=""
  _perm_put() { [ -n "${lvl[$1]+x}" ] || order+=("$1"); [ "${lvl[$1]-}" = admin ] || lvl[$1]="$2"; }
  users="$(bridge_setting "$1" USERS)"
  if [ "$users" = all ]; then _perm_put "$MATRIX_SERVER_NAME" user
  else
    while IFS= read -r item; do
      case "$item" in '*:'*) _perm_put "${item#\*:}" user ;; *) _perm_put "$item" user ;; esac
    done < <(list_items "$users")
  fi
  admins="$(bridge_admins "$1")"
  if [ "$admins" != none ]; then
    while IFS= read -r item; do
      case "$item" in '*:'*) _perm_put "${item#\*:}" admin ;; *) _perm_put "$item" admin ;; esac
    done < <(list_items "$admins")
  fi
  for k in ${order[@]+"${order[@]}"}; do
    case "$k" in @*) d="${k#*:}"; [ "${lvl[$d]-}" != admin ] || lvl[$k]=admin ;; esac
    out+="$sep\"$k\": \"${lvl[$k]}\""; sep=", "
  done
  unset -f _perm_put
  printf '{%s}\n' "$out"
}

# Double puppeting (render_double_puppet): the accounts it is for, one per
# line (none while BRIDGE_DOUBLE_PUPPET is not true).
double_puppet_users() { [ "$BRIDGE_DOUBLE_PUPPET" != true ] || list_items "$BRIDGE_DOUBLE_PUPPET_USERS"; }
# Can a bridge use it? Every bridge but iMessage, whose framework has only
# a login with its own registration's token (bridge.login_shared_secret:
# appservice), for its one user.
double_puppet_can() {
  case "$(bridge_framework "$1")" in imessage|irc|email) return 1 ;; *) return 0 ;; esac
} # <name>
# Does a bridge get the token? It can, it is switched on, and some account
# is listed.
double_puppet_for() { # <name>
  double_puppet_can "$1" && [ -n "$(double_puppet_users)" ]
}
# Is the account (a full ID) one double puppeting is for?
double_puppet_listed() { double_puppet_users | grep -qxF -- "$1"; } # <user ID>

# The accounts double puppeting must not act for although
# BRIDGE_DOUBLE_PUPPET_USERS names them: those 'user lock' or 'user
# deactivate' took out of it. One line each, "<ID> <why> <UTC time>", in
# DATA_DIR (root's, 600; backed up and restored with the server). An entry
# goes with 'eigenmatrix bridge double-puppet allow <ID>', or when the
# account is no longer in BRIDGE_DOUBLE_PUPPET_USERS (render_double_puppet).
DOUBLE_PUPPET_EXCLUDED_NAME=double-puppet.excluded
double_puppet_excluded_file() { echo "$DATA_DIR/$DOUBLE_PUPPET_EXCLUDED_NAME"; }
double_puppet_excluded() { local f; f="$(double_puppet_excluded_file)"; [ ! -f "$f" ] || awk 'NF { print $1 }' "$f"; }
double_puppet_is_excluded() { double_puppet_excluded | grep -qxF -- "$1"; } # <user ID>
double_puppet_exclude() { # <user ID> <why>
  local f; f="$(double_puppet_excluded_file)"
  ! double_puppet_is_excluded "$1" || return 0
  { [ ! -f "$f" ] || cat "$f"; printf '%s %s %s\n' "$1" "$2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; } | write_file "$f"
}
double_puppet_unexclude() { # <user ID>...: those entries removed (the file too, once empty)
  local f rest; f="$(double_puppet_excluded_file)"
  [ -f "$f" ] || return 0
  rest="$(awk -v drop=" $* " 'NF && index(drop, " " $1 " ") == 0' "$f")"
  [ "$rest" != "$(cat "$f")" ] || return 0
  if [ -n "$rest" ]; then printf '%s\n' "$rest" | write_file "$f"; else rm -f -- "$f"; fi
}
# Accounts left out of the registration in this run (double_puppet_precheck):
# HELD, not checked yet (the homeserver not running); MISSING, no such
# account yet (loaded by the 'up' after it is made); REFUSED, one it must
# not name (why in DOUBLE_PUPPET_WHY), which 'up' reports at its end and
# exits non-zero for.
DOUBLE_PUPPET_HELD=""; DOUBLE_PUPPET_MISSING=""; DOUBLE_PUPPET_REFUSED=""
declare -A DOUBLE_PUPPET_WHY=()
# The accounts the registration names: the list, less those on the record
# and those left out in this run.
double_puppet_loaded() {
  local u
  while IFS= read -r u; do
    double_puppet_is_excluded "$u" && continue
    case " $DOUBLE_PUPPET_HELD $DOUBLE_PUPPET_MISSING $DOUBLE_PUPPET_REFUSED " in *" $u "*) continue ;; esac
    printf '%s\n' "$u"
  done < <(double_puppet_users)
}

# The registration's entry for one account: a regular expression for
# exactly that ID (its dots, plus signs and the like escaped; \Z, not $,
# which would also match before a line break at its end).
double_puppet_regex() { printf '^%s\\Z' "$(printf '%s' "$1" | sed 's#[].[+*?^$(){}|/\\-]#\\&#g')"; } # <user ID>
double_puppet_reg_line() { printf "      regex: '%s'" "$(double_puppet_regex "$1")"; } # <user ID>
# Does the registration on disk name the account?
double_puppet_reg_names() { # <user ID>
  local reg="$SECRETS_DIR/appservices/$DOUBLE_PUPPET_REGISTRATION"
  [ -f "$reg" ] && grep -qxF -- "$(double_puppet_reg_line "$1")" "$reg"
}
# Write the registration naming exactly these accounts (none: an empty list
# of users, which matches nobody; the file stays, so the homeserver's
# configuration and its mounts stay as they are).
double_puppet_reg_write() { # <user ID>...
  local reg="$SECRETS_DIR/appservices/$DOUBLE_PUPPET_REGISTRATION" u users=""
  [ -n "$DOUBLE_PUPPET_AS_TOKEN" ] && [ -n "$DOUBLE_PUPPET_HS_TOKEN" ] || die "internal error: no tokens for double puppeting's registration"
  for u in "$@"; do
    users+="    - exclusive: false
$(double_puppet_reg_line "$u")
"
  done
  [ -n "$users" ] || users="    []
"
  write_file "$reg" <<REG
# Generated by eigenmatrix (BRIDGE_DOUBLE_PUPPET=true). Do not edit.
# Double puppeting: every bridge that can use it holds this token, and acts
# with it as exactly these accounts (BRIDGE_DOUBLE_PUPPET_USERS, less those
# taken out or not checked yet).
id: doublepuppet
as_token: "$DOUBLE_PUPPET_AS_TOKEN"
hs_token: "$DOUBLE_PUPPET_HS_TOKEN"
sender_localpart: $DOUBLE_PUPPET_SENDER
url: null
rate_limited: false
namespaces:
  users:
${users}  aliases: []
  rooms: []
REG
}

# The as_token currently written in double puppeting's registration file
# (empty if the file does not exist).
double_puppet_reg_token() {
  local reg="${SECRETS_DIR:-}/appservices/$DOUBLE_PUPPET_REGISTRATION"
  [ -n "${SECRETS_DIR:-}" ] && [ -f "$reg" ] || return 0
  reg_field "$(<"$reg")" as_token
}

# What the homeserver answers for one token acting as <ID> (whoami with
# user_id): 200 when it lets the token act as that account, 401/403 when it
# refuses it. Retries a few times on transient errors or timeouts (anything
# else) before giving up.
double_puppet_probe_token() { # <token> <user ID>
  local code i
  for i in 1 2 3 4; do
    code="$(as_request "as_token: $1" GET "/_matrix/client/v3/account/whoami?user_id=$(urlenc "$2")")"
    case "$code" in 200|401|403) echo "$code"; return 0 ;; esac
    [ "$i" = 4 ] || sleep 1
  done
  echo "$code"
}

# What the homeserver answers for double puppeting's token acting as <ID>:
# probes the current token, the registration's as_token (if different), and
# any earlier token passed after <ID> (e.g. from the registration before it
# was rewritten). Counts as refused (401/403) only when every token returns
# 401 or 403; returns 200 if any token is accepted; otherwise returns the
# unclear HTTP code (or 'none' when there is no token anywhere).
double_puppet_probe() { # <user ID> [extra token...]
  local u="$1" tok reg_tok t dup toks=() code res=""
  shift
  reg_tok="$(double_puppet_reg_token)"
  for tok in "$reg_tok" "${DOUBLE_PUPPET_AS_TOKEN:-}" "$@"; do
    [ -n "$tok" ] || continue
    dup=0
    for t in ${toks[@]+"${toks[@]}"}; do [ "$t" != "$tok" ] || { dup=1; break; }; done
    [ "$dup" = 0 ] || continue
    toks+=("$tok")
  done
  [ ${#toks[@]} -gt 0 ] || { echo none; return 0; }
  for tok in "${toks[@]}"; do
    code="$(double_puppet_probe_token "$tok" "$u")"
    case "$code" in
      200) echo 200; return 0 ;;
      401|403) [ -n "$res" ] || res="$code" ;;
      *) res="$code" ;;
    esac
  done
  echo "$res"
}

# Take accounts out of double puppeting now: the one path every reduction
# goes through ('user lock', 'user deactivate', 'bridge double-puppet
# remove', and 'up' for an account it finds it must not name). It writes
# only the registration (without them, keeping every other account it
# names and adding none), gives the homeserver's container the new digest
# of its files and makes it again alone (the homeserver reads registrations
# only when it starts; the file is replaced, so a restart of the old
# container would not see it), waits for it, then asks the homeserver,
# with the token (and the registration's earlier token, if different), to
# act as each: anything other than 401 or 403 is a failure.
# Nothing else is read, built or checked on the way (no custom file, no
# bridge, no other service). What can still stop it: the secrets folder
# not writable, Docker failing to make the container again, the homeserver
# not answering within two minutes, and (kept encrypted) the store not
# written. On any failure each account is said to be STILL PUPPETABLE, with
# what to do, and it returns non-zero.
double_puppet_drop() { # <user ID>...
  local reg="$SECRETS_DIR/appservices/$DOUBLE_PUPPET_REGISTRATION" u keep=() changed=0 old="" new why="" code bad=0 sealed=1 prev_tok="" hs_known=1 hs_ctr=""
  prev_tok="$(double_puppet_reg_token)"
  # (Also when the file names none of them but the homeserver does not
  # clearly refuse the token (401/403): an earlier attempt may have written
  # the file and failed to start the homeserver again.)
  local restart=0
  [ -z "$prev_tok" ] || [ -z "${DOUBLE_PUPPET_AS_TOKEN:-}" ] || [ "$prev_tok" = "$DOUBLE_PUPPET_AS_TOKEN" ] || { changed=1; restart=1; }
  for u in "$@"; do
    if double_puppet_reg_names "$u"; then changed=1; restart=1
    else
      code="$(double_puppet_probe "$u" "$prev_tok")"
      case "$code" in
        403|none) ;;
        401) [ ! -f "$reg" ] || restart=1 ;;
        *) restart=1 ;;
      esac
    fi
  done
  if [ "$restart" = 1 ]; then
    while IFS= read -r u; do
      case " $* " in *" $u "*) continue ;; esac
      ! double_puppet_reg_names "$u" || keep+=("$u")
    done < <(double_puppet_users)
    old="$(synapse_digest 2>/dev/null)" || old=""
    if [ "$changed" = 1 ] && ! ( double_puppet_reg_write ${keep[@]+"${keep[@]}"} ); then
      why="its registration could not be written"
    else
      [ "$changed" = 0 ] || ( store_seal ) || sealed=0
      new="$(synapse_digest 2>/dev/null)" || new=""
      # (The container's label follows its files, as 'up' writes it, so
      # the next 'up' does not make it again for this.)
      if [ -n "$old" ] && [ -n "$new" ] && [ -f "$COMPOSE_FILE" ] && [ "$(grep -cF "eigenmatrix.config: \"$old\"" "$COMPOSE_FILE")" = 1 ]; then
        sed "s/eigenmatrix.config: \"$old\"/eigenmatrix.config: \"$new\"/" "$COMPOSE_FILE" | write_file "$COMPOSE_FILE" || true
      fi
      hs_ctr="$(compose ps -aq synapse 2>/dev/null)" || { hs_ctr=""; hs_known=0; }
      if [ "$hs_known" = 0 ]; then
        why="Docker could not list the homeserver's container"
      elif [ -n "$hs_ctr" ]; then
        info "taking $* out of double puppeting: the homeserver starts again with its registration without $([ $# = 1 ] && echo it || echo them) (nothing else restarts)"
        if ! compose up -d --no-deps --force-recreate synapse >&2; then why="Docker could not make the homeserver's container again"
        elif ! homeserver_ready 120; then why="the homeserver did not answer within two minutes after it started again ($HS_FAILURE)"; fi
      fi
    fi
  else
    hs_ctr="$(compose ps -aq synapse 2>/dev/null)" || { hs_ctr=""; hs_known=0; }
  fi
  for u in "$@"; do
    code="$(double_puppet_probe "$u" "$prev_tok")"
    case "$code" in
      403)
        if [ -n "$why" ]; then
          echo "error: $u: $why; the homeserver refuses the token for it now (HTTP $code), but check with 'eigenmatrix user show'" >&2
          bad=1
        fi ;;
      401)
        if [ -f "$reg" ]; then
          echo "error: $u: not known whether the homeserver still accepts an earlier token (it does not know the current registration's token, HTTP 401): treat it as STILL PUPPETABLE${why:+ ($why)}. Stop the homeserver now ('eigenmatrix down'), then put that right and run this again" >&2
          bad=1
        elif [ -n "$why" ]; then
          echo "error: $u: $why; the homeserver refuses the token for it now (HTTP $code), but check with 'eigenmatrix user show'" >&2
          bad=1
        fi ;;
      none)
        if [ -n "$why" ]; then
          echo "error: $u: $why; there is no double puppeting token, but check with 'eigenmatrix user show'" >&2
          bad=1
        fi ;;
      200)
        echo "error: $u is STILL PUPPETABLE: the homeserver still lets double puppeting's token act as it${why:+ ($why)}. Stop the homeserver now ('eigenmatrix down'), then put that right and run this again" >&2
        bad=1 ;;
      000)
        if [ "$hs_known" = 1 ] && [ -z "$hs_ctr" ] && [ -z "$why" ] && ! double_puppet_reg_names "$u"; then
          :
        elif double_puppet_reg_names "$u"; then
          echo "error: $u is STILL PUPPETABLE once the homeserver answers: its registration still names it${why:+ ($why)}. Stop the homeserver now ('eigenmatrix down'), then put that right and run this again" >&2
          bad=1
        else
          echo "error: $u: not known whether the homeserver still accepts the token for it (HTTP $code): treat it as STILL PUPPETABLE${why:+ ($why)}. Stop the homeserver now ('eigenmatrix down'), then put that right and run this again" >&2
          bad=1
        fi ;;
      *)
        echo "error: $u: not known whether the homeserver still accepts the token for it (HTTP $code): treat it as STILL PUPPETABLE${why:+ ($why)}. Stop the homeserver now ('eigenmatrix down'), then put that right and run this again" >&2
        bad=1 ;;
    esac
  done
  if [ "$sealed" = 0 ]; then
    echo "error: $*: out of double puppeting now, but the encrypted store still holds the registration that names $([ $# = 1 ] && echo it || echo them): STILL PUPPETABLE after a reboot until 'eigenmatrix secrets save' succeeds" >&2
    bad=1
  fi
  return "$bad"
}

# The values bridge_managed_expr reads (strenv), as NAME=value lines in
# BRIDGE_ENV: they reach the container on its standard input (bridge_yq).
bridge_managed_env() { # <name>
  local name="$1"
  if [ "$(bridge_framework "$name")" = imessage ]; then
    BRIDGE_ENV=("MX_DOMAIN=$MATRIX_SERVER_NAME"
                "MX_USER=$BRIDGE_IMESSAGE_USER"
                "MX_BB_URL=$BRIDGE_IMESSAGE_BLUEBUBBLES_URL"
                "MX_BB_PASSWORD=$BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD")
    return 0
  fi
  BRIDGE_ENV=("MX_DOMAIN=$MATRIX_SERVER_NAME"
              "MX_DB=postgres://$(urlenc "$(role_of bridge "$name")"):$(urlenc "$(db_password_of bridge "$name")")@$(uri_hostport "$DB_HOST" "$DB_PORT")/$(urlenc "$(db_of bridge "$name")")?$(bridge_db_tls)")
  BRIDGE_ENV+=("MX_PERMS=$(bridge_permissions_json "$name")")
  # (Double puppeting's token: written only where it is on, and only while
  # the token exists, which ensure_secrets makes.)
  ! double_puppet_for "$name" || [ -z "$DOUBLE_PUPPET_AS_TOKEN" ] || BRIDGE_ENV+=("MX_DP=as_token:$DOUBLE_PUPPET_AS_TOKEN")
  [ "$name" != telegram ] || BRIDGE_ENV+=("MX_API_ID=$BRIDGE_TELEGRAM_API_ID" "MX_API_HASH=$BRIDGE_TELEGRAM_API_HASH")
}

# The yq expression that writes the keys eigenmatrix manages into the
# image's example config (bridge_build), their values from the container's
# environment (bridge_managed_env; MX_ADDR from the example's port). <reg>:
# the bridge's registration as seen from that container, whose tokens it
# takes (none for a bridge not set up yet: its image writes both); <cfg>:
# its config.yaml as it is, whose bridge_state_keys it keeps (none: the
# example's 'generate' stays, for the bridge to replace).
bridge_managed_expr() { # <name> <reg or ""> <cfg or "">
  local name="$1" fw e k
  fw="$(bridge_framework "$name")"
  if [ "$fw" = imessage ]; then
    e='.homeserver.address = "'"$(internal_hs_url)"'" | .homeserver.domain = strenv(MX_DOMAIN) | .homeserver.websocket_proxy = null |
      .appservice.hostname = "0.0.0.0" | .appservice.port = '"$IMESSAGE_PORT"' | .appservice.database.uri = "'"$IMESSAGE_DB_URI"'" |
      .imessage.platform = "bluebubbles" | .imessage.bluebubbles_url = strenv(MX_BB_URL) |
      .imessage.bluebubbles_password = strenv(MX_BB_PASSWORD) | .bridge.user = strenv(MX_USER) |
      .bridge.relay.enabled = false | .bridge.relay.whitelist = [] | .bridge.double_puppet_server_url = null'
    e="$e | $(bridge_history_expr "$name")"
  else
    e='.homeserver.address = "'"$(internal_hs_url)"'" | .homeserver.domain = strenv(MX_DOMAIN) |
      .appservice.address = strenv(MX_ADDR) | .appservice.hostname = "0.0.0.0" |
      .bridge.permissions = (strenv(MX_PERMS) | from_yaml) | .bridge.permissions style=""'
    e="$e | $(bridge_history_expr "$name")"
    ! bridge_encryption_can "$name" || e="$e | $(bridge_encryption_expr "$name")"
    # (Relay mode: the older framework has no switch; Discord relays through
    # webhooks, which load_bridge_access_config says.)
    [ "$fw" = discord ] || e="$e | .bridge.relay.enabled = $(bridge_setting "$name" RELAY) | .bridge.relay.admin_only = true | .bridge.relay.default_relays = []"
    local dp=.double_puppet.secrets; [ "$fw" != discord ] || dp=.bridge.login_shared_secret_map
    e="$e | $dp = {}"
    # (Double puppeting for this server only: no other server's address
    # from the image's example, and none looked up.)
    if [ "$fw" = discord ]; then e="$e | .bridge.double_puppet_server_map = {} | .bridge.double_puppet_allow_discovery = false"
    else e="$e | .double_puppet.servers = {} | .double_puppet.allow_discovery = false"; fi
    ! double_puppet_for "$name" || [ -z "$DOUBLE_PUPPET_AS_TOKEN" ] || e="$e | $dp[strenv(MX_DOMAIN)] = strenv(MX_DP)"
    # (Bridges on the older framework keep the database under appservice.)
    if [ "$fw" = discord ]; then e="$e"' | .appservice.database.type = "postgres" | .appservice.database.uri = strenv(MX_DB)'
    else e="$e"' | .database.type = "postgres" | .database.uri = strenv(MX_DB)'; fi
    [ "$name" != telegram ] || e="$e"' | .network.api_id = env(MX_API_ID) | .network.api_hash = strenv(MX_API_HASH)'
  fi
  e="$e | $BRIDGE_LOG_FILES"
  [ -z "$2" ] || e="$e | .appservice.as_token = ((load(\"$2\") | .as_token) // .appservice.as_token) | .appservice.hs_token = ((load(\"$2\") | .hs_token) // .appservice.hs_token)"
  if [ -n "$3" ]; then
    for k in $(bridge_state_keys "$name"); do
      e="$e | $k = ((load(\"$3\") | $k | select(tag == \"!!str\" and . != \"\" and . != \"generate\")) // $k)"
    done
  fi
  printf '%s' "$e"
}

# A bridge's log files go into its own folder (BRIDGE_DATA_MOUNT), never into
# its folder in the secrets folder, its working directory; what is logged,
# and whether to a file at all, stays what the image does. Every current
# image's default config has two writers in logging.writers, the console and
# a JSON file under ./logs, both at min_level debug; the image's start
# script deletes the file writer, as root, when its name is the one the
# image used before ('./logs/mautrix-<name>.log', see BRIDGE_LOG_DROPPED;
# the iMessage image's default config still has it). That writer is
# deleted here, as the script would (that bridge logs to the console only),
# so that the script finds nothing to rewrite: its yq would write a
# temporary copy of the whole config, tokens and all, into the bridge's
# /tmp, its scratch folder on disk (scratch_dir). Every other file writer
# whose path is relative is put under BRIDGE_DATA_MOUNT (./logs/bridge.log
# becomes /bridge/logs/bridge.log). Discord's start script switches off the
# file log of the older 'logging.directory: ./logs' form, again with yq,
# at every start: that form is moved to BRIDGE_DATA_MOUNT/logs with no file
# log (file_name_format empty), what the script would make of it, so it
# does not match. Its current config has 'logging.writers' with
# ./logs/mautrix-discord.log, a name its script does not delete, so that
# file log is moved like the others. (Only a second writer that is there is
# deleted: yq would add an empty one where asked for an index that is not.)
BRIDGE_LOG_FILES='del(select(.logging.writers | tag == "!!seq") | .logging.writers[] | select((path | .[-1]) == 1 and strenv(MX_LOG_DROPPED) != "" and .filename == strenv(MX_LOG_DROPPED))) | (select(.logging.directory == "./logs") | .logging) |= (.directory = "'"$BRIDGE_DATA_MOUNT"'/logs" | .file_name_format = "") | (select(.logging.writers | tag == "!!seq") | .logging.writers[] | select(.type == "file" and has("filename") and (.filename | test("^/") | not)) | .filename) |= "'"$BRIDGE_DATA_MOUNT"'/" + sub("^[.]/"; "")'

# The first container of bridge_build, in the bridge's image without a
# network: the values of BRIDGE_ENV on its standard input (a line
# 'NAME=value' each), the image's example config written by its own start
# script into /data (a folder in memory), the keys eigenmatrix manages
# written into it (MX_EXPR, bridge_managed_expr), and the result printed as
# JSON on one line. Exits 5 if the image wrote no config, 8 if the bridge's
# config.yaml (MX_CFG) or 9 if its registration (MX_REGF) does not read as
# YAML, 4 if the keys could not be written.
BRIDGE_BASE_SH='while IFS= read -r l; do export "$l"; done; '"$BRIDGE_LOG_DROPPED"'
  cd /data && /docker-run.sh > /tmp/example.log 2>&1
  [ -f /data/config.yaml ] || { cat /tmp/example.log >&2; exit 5; }
  [ -z "$MX_CFG" ] || yq e . "$MX_CFG" >/dev/null 2>&1 || exit 8
  [ -z "$MX_REGF" ] || yq e . "$MX_REGF" >/dev/null 2>&1 || exit 9
  MX_ADDR="http://bridge-$MX_NAME:$(yq e .appservice.port /data/config.yaml 2>/dev/null)"; export MX_ADDR
  yq -I4 e -i "$MX_EXPR" /data/config.yaml 2>/dev/null || exit 4
  yq -o=json -I0 e . /data/config.yaml || exit 4'

# The last container of bridge_build, in the bridge's image without a
# network. On its standard input: the config with eigenmatrix's keys (JSON,
# one line), the result of the merge (the same), then the keys the custom
# file sets, one per line (custom_merge_py's 'key' lines). It writes the
# result as YAML into /data (a folder in memory), checks that eigenmatrix's
# keys (MX_MANAGED, a yq expression that lists them) are still what the
# first container wrote, and lets the image's start script generate a
# registration from it: the bridge loads and rewrites the config there as
# it does when it starts, and refuses one it cannot use (exit 3, printing
# what it said). A key of the custom file the rewritten config lacks is
# printed as 'dropped <key>' (the bridge does not know it), one it holds
# with another value as 'changed <key>' (the bridge did not take the value
# and put its default there); either way nothing is written. Otherwise the
# rewritten config, with eigenmatrix's keys put back as the first container
# wrote them (MX_RESET: generating a registration made new tokens), is the
# result: with MX_STAGE it is written there (the bridge's folder mounted at
# /mx-bridge), owned by MX_OWNER, 600, and 'staged' printed, unless it means
# the same as /mx-bridge/config.yaml ('same', nothing written); with
# MX_PRINT it is printed instead, after a line 'config' (config show
# --generated-only). Exits 4 if
# a step of yq fails, 6 if the copy cannot be written, 7 if the merge
# changed a key of eigenmatrix's.
BRIDGE_CHECK_SH='umask 077
  IFS= read -r l; printf "%s\n" "$l" > /tmp/base.json; IFS= read -r l; printf "%s\n" "$l" > /tmp/res.json; l=""
  cat > /tmp/keys
  yq -p=json -o=yaml -I4 e . /tmp/base.json > /tmp/base.yaml && yq -p=json -o=yaml -I4 e . /tmp/res.json > /data/config.yaml || exit 4
  [ "$(yq -o=json -I0 e "$MX_MANAGED" /tmp/base.yaml)" = "$(yq -o=json -I0 e "$MX_MANAGED" /data/config.yaml)" ] || exit 7
  cp /data/config.yaml /tmp/built.yaml
  cd /data && /docker-run.sh > /tmp/check.log 2>&1
  [ -f /data/registration.yaml ] || { cat /tmp/check.log; exit 3; }
  tab="$(printf "\t")"; bad=0
  at() { yq -o=json -I0 e "[.. | select((path | to_json(0)) == strenv(K))] | $1" "$2"; }
  while IFS="$tab" read -r K shown; do
    [ -n "$K" ] || continue; export K
    if [ "$(at length /data/config.yaml)" = 0 ]; then echo "dropped $shown"; bad=1
    elif [ "$(at ".[0]" /tmp/built.yaml)" != "$(at ".[0]" /data/config.yaml)" ]; then echo "changed $shown"; bad=1; fi
  done < /tmp/keys
  [ "$bad" = 0 ] || exit 0
  yq -I4 e -i "$MX_RESET" /data/config.yaml || exit 4
  if [ -n "$MX_PRINT" ]; then echo config; cat /data/config.yaml; exit 0; fi
  if [ -n "$MX_PLAN" ]; then
    if [ ! -f /mx-bridge/config.yaml ] || [ "$(yq -o=json -I0 e "sort_keys(..)" /mx-bridge/config.yaml)" != "$(yq -o=json -I0 e "sort_keys(..)" /data/config.yaml)" ]; then
      echo staged
    else
      echo same
    fi
    if [ -n "$MX_REG" ] && [ -f "/mx-bridge/$MX_REG" ]; then
      n=/data/registration.yaml
      [ -z "$MX_FIXURL" ] || yq -I4 e -i ".url = strenv(MX_FIXURL)" "$n"
      yq -I4 e -i ". * (load(\"/mx-bridge/\" + strenv(MX_REG)) | pick([\"as_token\", \"hs_token\", \"sender_localpart\"]))" "$n"
      if [ "$(yq -o=json -I0 e "sort_keys(..)" "/mx-bridge/$MX_REG")" != "$(yq -o=json -I0 e "sort_keys(..)" "$n")" ]; then
        echo reg_staged
        for k in $(yq e "[(keys | .[]), (load(\"/mx-bridge/\" + strenv(MX_REG)) | keys | .[])] | unique | .[]" "$n"); do
          a="$(K="$k" yq -o=json -I0 e ".[strenv(K)] | sort_keys(..)" "/mx-bridge/$MX_REG")"
          b="$(K="$k" yq -o=json -I0 e ".[strenv(K)] | sort_keys(..)" "$n")"
          [ "$a" != "$b" ] || continue
          echo "reg_key $k"
          case "$k" in id|namespaces) echo "reg_was $k: $a"; echo "reg_now $k: $b" ;; esac
        done
      fi
    fi
    exit 0
  fi
  [ -n "$MX_STAGE" ] || exit 0
  if [ -f /mx-bridge/config.yaml ] && [ "$(yq -o=json -I0 e "sort_keys(..)" /mx-bridge/config.yaml)" = "$(yq -o=json -I0 e "sort_keys(..)" /data/config.yaml)" ]; then
    rm -f "$MX_STAGE"; echo same; exit 0
  fi
  rm -f "$MX_STAGE" && cat /data/config.yaml > "$MX_STAGE" && chown "$MX_OWNER" "$MX_STAGE" && chmod 600 "$MX_STAGE" || exit 6
  echo staged'

# Bridges whose staged copies (BRIDGE_STAGED) a refusal removes first, so
# that none is left behind (bridges_prepare names those it has staged so far).
BUILD_DISCARD=""
bridge_build_discard() { local n; for n in $BUILD_DISCARD; do bridge_discard "$n" || true; done; }
bridge_build_die() { # <message>
  bridge_build_discard
  die "$1"
}

# Build bridge <name>'s config afresh (see BRIDGE_STAGED): the image's
# example config with the keys eigenmatrix manages and the keys the bridge
# made itself (BRIDGE_BASE_SH), custom/bridges/<name>.yaml merged into it
# (custom_merge, in the Synapse image: the merge of the homeserver's custom
# file), and the bridge's own reading of the result (BRIDGE_CHECK_SH).
# Nothing of config.yaml is kept but bridge_state_keys. <how>: stage writes
# the result next to config.yaml (BRIDGE_STAGED) when it means something
# else (STAGED=1; STAGED=0 and nothing written when not); check writes
# nothing (a bridge not set up yet, before 'up' changes anything; config
# check). A refusal stops eigenmatrix, naming what refused it; nothing is
# written then. The warnings of the merge and the bridge's are said, and
# kept in BRIDGE_MARKS[<name>] for the record (bridge_record_put).
STAGED=0
declare -A BRIDGE_MARKS=()
# The first step of bridge_build (BRIDGE_BASE_SH): the image's example
# config with the keys eigenmatrix manages and those the bridge made
# itself, as JSON on one line, in BRIDGE_BASE. Also for config explain.
BRIDGE_BASE=""
bridge_base() { # <name> [<then>]
  local name="$1" then="${2:-}" dir image reg="" cfg="" mnt=() caps=() rc=0 e base
  dir="$(bridge_dir "$name")"; image="$(bridge_image "$name")"
  ! bridge_reg_file "$name" || reg="/mx-bridge/$BRIDGE_REG"
  # (Pulled here if it is not: a pull that fails is said as such.)
  docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image" >/dev/null 2>&1 \
    || bridge_build_die "could not pull the image of bridge '$name' ($image); nothing was changed${then:+; $then}"
  ! svc_test "$dir/config.yaml" || cfg=/mx-bridge/config.yaml
  # (The bridge's folder is RUN_UID's: read as root, read-only.)
  [ -z "$reg$cfg" ] || { mnt=(-v "$dir:/mx-bridge:ro"); caps=(--caps read-as-root); }
  bridge_managed_env "$name"
  for e in "${BRIDGE_ENV[@]}"; do
    case "$e" in *$'\n'*) die "the value of ${e%%=*} for bridge '$name' is more than one line; eigenmatrix cannot write it into the bridge's config" ;; esac
  done
  base="$(printf '%s\n' "${BRIDGE_ENV[@]}" | oneoff "$image" -i --network none ${caps[@]+"${caps[@]}"} --entrypoint sh ${mnt[@]+"${mnt[@]}"} \
    --label "eigenmatrix.task=bridge-build" \
    --mount "type=tmpfs,dst=/data,tmpfs-size=16777216,tmpfs-mode=0700" \
    --mount "type=tmpfs,dst=$BRIDGE_DATA_MOUNT,tmpfs-size=16777216,tmpfs-mode=0700" \
    -e "MX_NAME=$name" -e "MX_CFG=$cfg" -e "MX_REGF=$reg" -e "MX_EXPR=$(bridge_managed_expr "$name" "$reg" "$cfg")" -- -c "$BRIDGE_BASE_SH")" || rc=$?
  BRIDGE_ENV=(); BRIDGE_BASE="$base"
  case "$rc" in
    0) ;;
    5) bridge_build_die "the image of bridge '$name' ($image) did not write its example config (see the message above); nothing was changed${then:+; $then}" ;;
    8) bridge_build_die "$dir/config.yaml does not read as YAML (was it edited by hand?): the keys bridge '$name' made itself (the key of its encryption store among them) are taken from it. Put it right, or take it from a backup; nothing was changed${then:+; $then}" ;;
    9) bridge_build_die "$dir/${reg#/mx-bridge/} does not read as YAML (was it edited by hand?): bridge '$name''s tokens are taken from it. Put it right, or take it from a backup; nothing was changed${then:+; $then}" ;;
    4) bridge_build_die "could not write the keys eigenmatrix manages into the example config of bridge '$name' ($image); nothing was changed${then:+; $then}" ;;
    *) bridge_build_die "the helper container that builds the config of bridge '$name' failed (exit $rc); nothing was changed${then:+; $then}" ;;
  esac
  [ -n "$base" ] || bridge_build_die "the image of bridge '$name' gave no config; nothing was changed${then:+; $then}"
}

# Build bridge <name>'s config (see above). BRIDGE_BUILD_PLAIN=1: without
# its custom file; BRIDGE_BUILD_PRINT=1: the result printed (config show).
BRIDGE_BUILD_PLAIN=0; BRIDGE_BUILD_PRINT=0; BRIDGE_PRINTED=""
bridge_build() { # <name> <stage|check> [<then>]
  local name="$1" how="$2" then="${3:-}" dir image base res out rc=0 line keys="" marks="" bad="" unknown="" rel
  local managed="" reset="" k stage="" wmnt=() wcaps=() plan_flag="" plan_reg="" plan_fixurl=""
  dir="$(bridge_dir "$name")"; image="$(bridge_image "$name")"; rel="$CUSTOM_DIR/bridges/$name.yaml"
  [ -z "$CUSTOM_SHOWN" ] || rel="$CUSTOM_SHOWN/bridges/$name.yaml"
  bridge_base "$name" "$then"; base="$BRIDGE_BASE"
  # The custom file merged in (warnings said, a refusal stops here).
  res="$base"; BRIDGE_MARKS[$name]=""
  if [ "$BRIDGE_BUILD_PLAIN" != 1 ] && custom_read "bridges/$name.yaml"; then
    DIE_HOOK=bridge_build_discard
    custom_merge "bridge:$name" "$base" "$SYNAPSE_IMAGE" check "$then"
    DIE_HOOK=""
    res="${CUSTOM_RESULT[bridge:$name]}"; keys="${CUSTOM_KEYS[bridge:$name]-}"; marks="${CUSTOM_MARKS[bridge:$name]}"
  fi
  while IFS=$'\t' read -r k _; do
    managed="${managed:+$managed, }$k"
    reset="${reset:+$reset | }$k = (load(\"/tmp/base.yaml\") | $k)"
  done < <(bridge_managed_keys "$name")
  if [ "$how" = stage ]; then
    stage="/mx-bridge/$BRIDGE_STAGED"; wmnt=(-v "$dir:/mx-bridge"); wcaps=(--caps bridge-files)
  elif [ "$how" = plan ]; then
    plan_flag=1
    ! bridge_reg_file "$name" || plan_reg="$BRIDGE_REG"
    [ "$name" != imessage ] || plan_fixurl="http://bridge-imessage:$IMESSAGE_PORT"
    if [ -n "$plan_reg" ] || svc_test "$dir/config.yaml"; then
      wmnt=(-v "$dir:/mx-bridge:ro"); wcaps=(--caps read-as-root)
    fi
  fi
  rc=0; local with=""
  [ "$res" = "$base" ] || with=" with $rel"
  out="$({ printf '%s\n' "$base"; printf '%s' "$res"; [ "${res: -1}" = $'\n' ] || echo; printf '%s' "$keys"; } \
    | oneoff "$image" -i --network none ${wcaps[@]+"${wcaps[@]}"} --entrypoint sh ${wmnt[@]+"${wmnt[@]}"} \
        --label "eigenmatrix.task=bridge-build" \
        --mount "type=tmpfs,dst=/data,tmpfs-size=16777216,tmpfs-mode=0700" \
        --mount "type=tmpfs,dst=$BRIDGE_DATA_MOUNT,tmpfs-size=16777216,tmpfs-mode=0700" \
        -e "MX_OWNER=$RUN_UID:$RUN_GID" -e "MX_MANAGED=[$managed] | sort_keys(..)" -e "MX_RESET=$reset" -e "MX_STAGE=$stage" -e "MX_PRINT=$([ "$BRIDGE_BUILD_PRINT" != 1 ] || echo 1)" \
        -e "MX_PLAN=$plan_flag" -e "MX_REG=$plan_reg" -e "MX_FIXURL=$plan_fixurl" \
        -- -c "$BRIDGE_CHECK_SH")" || rc=$?
  # The config printed (BRIDGE_BUILD_PRINT), after the lines about it.
  BRIDGE_PRINTED=""
  case "$out" in
    config$'\n'*) BRIDGE_PRINTED="${out#config$'\n'}"; out="" ;;
    *$'\n'config$'\n'*) BRIDGE_PRINTED="${out#*$'\n'config$'\n'}"; out="${out%%$'\n'config$'\n'*}" ;;
  esac
  # (What the bridge said may quote a value of its config: no secret is shown.)
  out="$(printf '%s' "$out" | secret_mask; echo .)"; out="${out%.}"
  case "$rc" in
    0) ;;
    3) bridge_build_die "bridge '$name' does not accept the config built for it$with, saying:
$(printf '%s\n' "$out" | grep -v -e '^Didn.t find' -e '^Generated one' -e '^See https' | tail -n 8 | sed 's/^/  /')
Nothing was changed${then:+; $then}." ;;
    7) bridge_build_die "internal error: merging $rel changed a key of bridge '$name' that eigenmatrix manages; nothing was changed (please report this)" ;;
    6) bridge_build_die "could not write the new config of bridge '$name' in $dir; nothing was changed${then:+; $then}" ;;
    *) bridge_build_die "the helper container that checks the config of bridge '$name' failed (exit $rc); nothing was changed${then:+; $then}" ;;
  esac
  STAGED=0; REG_STAGED=0; REG_KEYS=""; REG_ORPHANING=""
  while IFS= read -r line; do
    case "$line" in
      "dropped "*) unknown+=$'\n'"  ${line#dropped }" ;;
      "changed "*) bad+=$'\n'"  ${line#changed }" ;;
      staged) STAGED=1 ;;
      reg_staged) REG_STAGED=1 ;;
      "reg_key "*) REG_KEYS="$REG_KEYS ${line#reg_key }" ;;
      "reg_was "*|"reg_now "*) REG_ORPHANING="$REG_ORPHANING
    ${line#reg_}" ;;
    esac
  done <<<"$out"
  [ -z "$unknown$bad" ] || bridge_build_die "$rel cannot be used with the image of bridge '$name' ($image):$([ -z "$unknown" ] || printf '\n%s%s' "its bridge does not know these settings (it would leave them out; take them out of the file):" "$unknown")$([ -z "$bad" ] || printf '\n%s%s' "its bridge does not take these values as written, and would use its own default instead (check the kind of value each takes: true or false, a number, text, a list):" "$bad")
Nothing was changed${then:+; $then}."
  BRIDGE_MARKS[$name]="$marks"
}

# The record of what a bridge's config was built with, for doctor (no
# container): the digest of its custom file and the warnings of the build,
# keys and lines, never a value. Written when a built config is in effect
# (in place, or the same as the one there); none without a custom file.
bridge_record_file() { echo "$DATA_DIR/bridges/$1.custom.checked"; } # <name>
bridge_record_put() { # <name>
  local f="$CUSTOM_DIR/bridges/$1.yaml"
  if [ -f "$f" ]; then
    { echo "file $(sha256sum < "$f" | cut -c1-64)"; printf '%s' "${BRIDGE_MARKS[$1]-}" | sed '/^$/d; s/^/warning /'; } \
      | write_file "$(bridge_record_file "$1")"
  else
    rm -f -- "$(bridge_record_file "$1")"
  fi
}

# The iMessage bridge (mautrix-imessage, an older codebase than the other
# bridges) has a config of its own shape: one user instead of permissions, a
# SQLite database (the only kind it supports), and no listening port by
# default. The database is a file in its own folder, bridge_data_dir, never in
# its folder in the secrets folder, where the image's default (a path
# relative to /data) would put it: eigenmatrix sets the path. It runs here with its BlueBubbles connector,
# which talks to BlueBubbles Server on the Mac; the homeserver reaches it over
# plain HTTP inside the stack, so no websocket proxy is needed.
IMESSAGE_PORT=29332
IMESSAGE_DB_URI="file:$BRIDGE_DATA_MOUNT/mautrix-imessage.db?_txlock=immediate"

# This bridge has no appservice.address setting (its config drops the key), so
# the registration it generates has an empty url. Upstream's instructions are
# to fill it in by hand; this does that (in a copy, renamed into place).
imessage_fix_registration() {
  bridge_sh imessage "cp -p registration.yaml .registration.yaml.eigenmatrix
    yq -I4 e -i '.url = \"http://bridge-imessage:$IMESSAGE_PORT\"' .registration.yaml.eigenmatrix
    mv -f .registration.yaml.eigenmatrix registration.yaml"
}

# The bridge's config built afresh into BRIDGE_STAGED (bridge_build): STAGED=1
# if it means something different from config.yaml (formatting and comments
# aside: the bridge reformats the file when it starts), STAGED=0 if not, and
# then nothing is written.
bridge_stage_settings() { bridge_build "$1" stage; } # <name>

# The registration is made from the config (the bridge's id, the address the
# homeserver uses to reach it, its bot's user name and the template of its
# users' names, which make up the users it may act as, and a few flags such
# as ephemeral events), but only once: a bridge generates it when none exists
# and never looks at it again. So a config change that affects it must be
# carried into it, or the homeserver refuses the bridge. Which settings do
# depends on the bridge and its version, so this does not guess: it lets the
# bridge's own image generate the registration from the config, in the
# container's own /data (a tmpfs, gone with the container), and
# compares that with the installed one by meaning. Generating always makes
# new tokens (and a new random sender_localpart, the application service's
# own user); the bridge's config holds the tokens it uses, so the installed
# ones are kept: the result is the generated registration with the installed
# as_token, hs_token and sender_localpart. If it means something different
# from the installed one, it is written to BRIDGE_REG_STAGED next to it (same
# owner and mode) for bridges_prepare to rename into place.
#
# Two kinds of change cannot be made without leaving things behind, so they
# are reported separately (REG_ORPHANING) for bridges_prepare to refuse unless
# confirmed: the id (bridges on the newer framework keep their logins and
# rooms in their database under it) and the user namespace (the bot's user
# name and the template of the bridged users' names: users made under the old
# names stay behind in every room, no longer the bridge's).
#
# Sets REG_STAGED (1 if a staged copy was written, 0 if not), REG_KEYS (the
# top-level keys that change) and REG_ORPHANING (what changes in id and
# namespaces, old and new values: no secrets), and BRIDGE_BOT[<name>] (the
# bot's user name in that config).
BRIDGE_REG_STAGED=.registration.yaml.eigenmatrix
REG_STAGED=0; REG_KEYS=""; REG_ORPHANING=""
declare -A BRIDGE_BOT=()
bridge_stage_registration() { # <name> <config file in its folder> <registration file in its folder>
  local name="$1" out fixurl="" line
  [ "$name" != imessage ] || fixurl="http://bridge-imessage:$IMESSAGE_PORT"
  # (Its folder at /mx-bridge, not at BRIDGE_DATA_MOUNT, where the config
  # tells the bridge to write its log file. /data, where the image's start
  # script generates the registration from a copy of the config, holding
  # both tokens and the database password, is a tmpfs: in memory, gone with
  # the container, never an anonymous volume on disk; see oneoff.)
  out="$(oneoff "$(bridge_image "$name")" --network none --caps bridge-files --entrypoint sh -w /mx-bridge -v "$(bridge_dir "$name"):/mx-bridge" \
    --mount "type=tmpfs,dst=/data,tmpfs-size=16777216,tmpfs-mode=0700" \
    --mount "type=tmpfs,dst=$BRIDGE_DATA_MOUNT,tmpfs-size=16777216,tmpfs-mode=0700" \
    -e CFG="/mx-bridge/$2" -e CUR="/mx-bridge/$3" -e STAGE="/mx-bridge/$BRIDGE_REG_STAGED" -e FIXURL="$fixurl" \
    -e "MX_OWNER=$RUN_UID:$RUN_GID" -- -ec "trap '$BRIDGE_OWN /mx-bridge' EXIT"'
    rm -f "$STAGE" /data/registration.yaml
    cp "$CFG" /data/config.yaml
    if ! /docker-run.sh > /tmp/generate.log 2>&1 || [ ! -f /data/registration.yaml ]; then
      cat /tmp/generate.log >&2; exit 3
    fi
    n=/data/registration.yaml
    [ -z "$FIXURL" ] || yq -I4 e -i ".url = strenv(FIXURL)" "$n"
    yq -I4 e -i ". * (load(strenv(CUR)) | pick([\"as_token\", \"hs_token\", \"sender_localpart\"]))" "$n"
    echo "bot $(yq e ".appservice.bot.username" /data/config.yaml)"
    [ "$(yq -o=json -I0 e "sort_keys(..)" "$CUR")" != "$(yq -o=json -I0 e "sort_keys(..)" "$n")" ] || exit 0
    for k in $(yq e "[(keys | .[]), (load(strenv(CUR)) | keys | .[])] | unique | .[]" "$n"); do
      a="$(K="$k" yq -o=json -I0 e ".[strenv(K)] | sort_keys(..)" "$CUR")"
      b="$(K="$k" yq -o=json -I0 e ".[strenv(K)] | sort_keys(..)" "$n")"
      [ "$a" != "$b" ] || continue
      echo "key $k"
      case "$k" in id|namespaces) echo "was $k: $a"; echo "now $k: $b" ;; esac
    done
    cp -p "$CUR" "$STAGE"; cat "$n" > "$STAGE"
    echo staged')" || die "bridge '$name' could not generate a registration from $(bridge_dir "$name")/$2 (see the message above); fix the setting that caused it and run 'eigenmatrix up' again"
  REG_STAGED=0; REG_KEYS=""; REG_ORPHANING=""
  while IFS= read -r line; do
    case "$line" in
      "bot "*) BRIDGE_BOT[$name]="${line#bot }" ;;
      "key "*) REG_KEYS="$REG_KEYS ${line#key }" ;;
      "was "*|"now "*) REG_ORPHANING="$REG_ORPHANING
    $line" ;;
      staged) REG_STAGED=1 ;;
    esac
  done <<<"$out"
}

# The registration file a bridge in BRIDGES has: registration.yaml once it is
# set up, registration.yaml.disabled if it was switched off and is switched on
# again; nothing (and non-zero) for a new one. In BRIDGE_REG.
BRIDGE_REG=""
bridge_reg_file() { # <name>
  local d; d="$(bridge_dir "$1")"
  BRIDGE_REG=""
  if svc_test "$d/registration.yaml"; then BRIDGE_REG=registration.yaml
  elif svc_test "$d/registration.yaml.disabled" && { ! bridge_is_mautrix "$1" || svc_test "$d/config.yaml"; }; then BRIDGE_REG=registration.yaml.disabled
  else return 1; fi
}

# Stage both: the config with the settings eigenmatrix manages (STAGED), and
# the registration that config gives (REG_STAGED, REG_KEYS, REG_ORPHANING).
bridge_stage() { # <name> <registration file in its folder>
  local cfg=config.yaml
  bridge_stage_settings "$1"
  [ "$STAGED" = 0 ] || cfg="$BRIDGE_STAGED"
  bridge_stage_registration "$1" "$cfg" "$2"
}

bridge_discard() { bridge_sh "$1" "rm -f $BRIDGE_STAGED $BRIDGE_REG_STAGED"; } # <name>

# Labels of the compose service of a bridge, for docker's own filters: they
# also find a container the current compose file no longer lists.
bridge_filter() { echo "--filter label=com.docker.compose.project=$COMPOSE_PROJECT --filter label=com.docker.compose.service=bridge-$1"; }

# When the bridge's container was started (with its id); empty without one.
bridge_started() { # <name>
  local ids
  # shellcheck disable=SC2046
  ids="$(docker ps -aq $(bridge_filter "$1"))"
  # shellcheck disable=SC2086
  [ -z "$ids" ] || docker inspect --format '{{.Id}} {{.State.StartedAt}}' $ids
}

# Has a bridge read config.yaml since eigenmatrix last had a hand in it? A
# bridge replaces the file (renames a new one over it) right after reading
# it, at every start, even when nothing in it changed; the new file has the
# time it was written. eigenmatrix gives config.yaml a time no bridge writes,
# BRIDGE_UNREAD_TIME, right before the 'compose up' that may start the
# bridge (bridge_note), after everything it wrote in this run. So "still has
# that time" is "no bridge has read it since": no clock is compared (a file
# system may keep whole seconds, or two), nothing is noted before, and no
# inode number is used (one may be handed out again).
# 2000-01-01 00:00:00 UTC: an even second (FAT keeps two), after FAT's 1980.
BRIDGE_UNREAD_TIME=946684800
bridge_has_read_config() { # <name>
  svc_io mtime "$(bridge_dir "$1")/config.yaml" || return 1
  local t="${SVC_OUT//[!0-9]/}"
  [ -n "$t" ] && [ "$t" != "$BRIDGE_UNREAD_TIME" ]
}
# Give config.yaml that time (through its opened descriptor, as its owner).
# Fails if the file system does not keep it.
bridge_mark_unread() { # <name>
  svc_io mark "$(bridge_dir "$1")/config.yaml" || return 1
  [ "${SVC_OUT//[!0-9]/}" = "$BRIDGE_UNREAD_TIME" ]
}

# Make config.yaml the config built for the bridge (bridge_build). A bridge
# whose file needs a change is stopped first, then the file is replaced; the
# 'compose up' that follows starts it, so it starts with the new settings. A
# bridge whose file means that already is left alone: nothing is written and
# it keeps running.
# (For a bridge being set up; bridges already set up go through bridge_stage
# and bridge_apply, which also carry a change into the registration.)
WRITTEN_BRIDGES=""
bridge_write_settings() { # <name>
  local name="$1" ids
  bridge_stage_settings "$name"
  [ "$STAGED" = 1 ] || { bridge_record_put "$name"; return 0; }
  # shellcheck disable=SC2046
  ids="$(docker ps -q $(bridge_filter "$name"))"
  if [ -n "$ids" ]; then
    info "bridge '$name': its settings changed; stopping it while they are written"
    # shellcheck disable=SC2086
    docker stop $ids >/dev/null
    # It may have been starting, and rewriting the file, until now.
    bridge_stage_settings "$name"
  fi
  [ "$STAGED" = 0 ] || bridge_sh "$name" "mv -f $BRIDGE_STAGED config.yaml"
  bridge_record_put "$name"
  WRITTEN_BRIDGES="$WRITTEN_BRIDGES bridge-$name"
}

# How each bridge was running before this run started containers;
# bridges_verify compares, to tell which were started in this run. And its
# config.yaml marked as not read since (bridge_has_read_config); a file
# system that does not keep that time is said once, and that bridge's
# settings are then checked without waiting (BRIDGE_UNMARKED).
declare -A BRIDGE_WAS_STARTED=() BRIDGE_UNMARKED=()
bridge_note() { # <name>
  BRIDGE_WAS_STARTED[$1]="$(bridge_started "$1")"
  if ! bridge_mark_unread "$1"; then
    BRIDGE_UNMARKED[$1]=1
    warn "bridge '$1': the file system of $(bridge_dir "$1") does not keep the time eigenmatrix gives config.yaml, so it cannot tell when the bridge has read it; its settings are checked without waiting for that"
  fi
}

# What a registration change that leaves things behind means (REG_ORPHANING
# of the bridge, as set by bridge_stage_registration), for a message.
bridge_orphaning_note() { # <REG_ORPHANING>
  echo "$1"
  case "$1" in *"was namespaces:"*) cat <<'EOF'
  The users the bridge may act as change: its bot's user name, the template of the
  bridged users' names, or the server name. Users made under the old names stay
  where they are, in every room, but no longer belong to the bridge: the old bot
  keeps its place in the management and chat rooms, and with a new template each
  bridged person appears as a new user next to the old one.
EOF
  esac
  case "$1" in *"was id:"*) cat <<'EOF'
  The id names the bridge to the homeserver, and bridges on the newer framework
  (all but discord and imessage) keep their logins, rooms and users in their
  database under it: with a new id the bridge starts as if new, without logins,
  and what it had is not used again (it stays in the database).
EOF
  esac
}

# Bridges named with 'up --reregister <name>': their registration may change
# even where that leaves things behind.
REREGISTER=""
reregister_ok() { case " $REREGISTER " in *" $1 "*) return 0 ;; esac; return 1; }

# Bridges named with 'up --confirm-encryption-off <name|all>': encryption
# (allow: true) may be turned off even though already-encrypted rooms will
# stop working.
CONFIRM_ENCRYPTION_OFF=""
confirm_encryption_off_ok() { case " $CONFIRM_ENCRYPTION_OFF " in *" $1 "*|*" all "*) return 0 ;; esac; return 1; }

# Replace the staged files of a bridge (BRIDGE_PENDING[<name>]: config, then
# registration, 1 or 0 each). A running bridge is stopped first and its files
# staged again (it may have been starting, and rewriting its config, until
# then); the 'compose up' that follows starts it with the new files.
declare -A BRIDGE_PENDING=() BRIDGE_ORPHANING=() BRIDGE_REG_KEYS=() BRIDGE_ENC_OFF_CONFIRMED=()
REG_MADE=""
bridge_apply() { # <name>
  local name="$1" reg ids what="settings"
  bridge_reg_file "$name"; reg="$BRIDGE_REG"
  STAGED="${BRIDGE_PENDING[$name]:0:1}"; REG_STAGED="${BRIDGE_PENDING[$name]:1:1}"
  REG_ORPHANING="${BRIDGE_ORPHANING[$name]-}"; REG_KEYS="${BRIDGE_REG_KEYS[$name]-}"
  [ "$REG_STAGED" = 0 ] || what="registration"
  [ "$STAGED$REG_STAGED" != 11 ] || what="settings and its registration"
  # shellcheck disable=SC2046
  ids="$(docker ps -q $(bridge_filter "$name"))"
  if [ -n "$ids" ]; then
    info "bridge '$name': its $what changed; stopping it while they are written"
    # shellcheck disable=SC2086
    docker stop $ids >/dev/null
    bridge_stage "$name" "$reg"
    if [ -n "$REG_ORPHANING" ] && ! reregister_ok "$name"; then
      bridge_discard "$name"; BRIDGE_PENDING[$name]=skip
      warn "bridge '$name': after it stopped, its config gives a registration that leaves things behind:$(bridge_orphaning_note "$REG_ORPHANING")
  Nothing was written; it starts again as it was."
      return 0
    fi
  fi
  [ "$STAGED" = 0 ] || {
    if [ "${BRIDGE_ENC_OFF_CONFIRMED[$name]-}" = 1 ]; then
      warn "bridge '$name': turning encryption off as confirmed with --confirm-encryption-off (already-encrypted rooms will stop working)"
    fi
    bridge_sh "$name" "mv -f $BRIDGE_STAGED config.yaml"
  }
  if [ "$REG_STAGED" = 1 ]; then
    if [ -n "$REG_ORPHANING" ]; then
      warn "bridge '$name': changing its registration as confirmed with --reregister:$(bridge_orphaning_note "$REG_ORPHANING")"
    fi
    info "bridge '$name': its registration changes (${REG_KEYS# }); its tokens stay the same"
    bridge_sh "$name" "mv -f $BRIDGE_REG_STAGED $reg"
    REG_MADE="$REG_MADE $name"
  fi
  bridge_record_put "$name"
  WRITTEN_BRIDGES="$WRITTEN_BRIDGES bridge-$name"
}

# Everything that decides how the homeserver and the bridges start, done
# before the one 'compose up' that starts or recreates containers, so that the
# homeserver starts once, with every registration it is to load in place:
#  1. For every bridge in BRIDGES that has a config and a registration (also
#     one switched off earlier and on again), stage its config, built afresh
#     (bridge_build), and the registration that config gives
#     (bridge_stage; nothing is replaced yet, and a running bridge keeps
#     running). A registration change that leaves things behind is refused
#     here, before anything is stopped or written, unless confirmed with
#     'up --reregister <name>' (<on_refusal> die), or left out with a warning
#     (warn: update and rollback, whose new versions are in place by then).
#  2. Replace what changed, each bridge while it is stopped (bridge_apply).
#  3. Switch off the bridges no longer in BRIDGES.
#  4. Set up the new ones: their image runs to write the config and the
#     registration, which needs the database server but not the homeserver.
#  5. If a registration or the set of bridges changed, render again, so the
#     homeserver's copies, homeserver.yaml, its label and the compose file
#     follow; then note how each bridge runs, for bridges_verify.
ADDED_BRIDGES=""
bridges_prepare() { # <on_refusal: die|warn>
  local name reg refused="" changed=0 need_db=0 staged="" non_mautrix_update=""
  WRITTEN_BRIDGES=""; REG_MADE=""; ADDED_BRIDGES=""
  BRIDGE_ENC_OFF_CONFIRMED=()
  # A new bridge's config is built when it is set up (step 4), after the
  # others have changed: built now too, writing nothing, so that one that
  # cannot be used stops 'up' before anything changes.
  for name in $BRIDGES; do
    ! bridge_is_mautrix "$name" && continue
    bridge_reg_file "$name" || bridge_build "$name" check
  done
  for name in $BRIDGES; do
    if ! bridge_is_mautrix "$name"; then
      bridge_reg_file "$name" || continue
      if [ "$name" = steam ] && [ "$(bridge_encryption steam)" = off ]; then
        local _serc=0
        SVC_SOFT=1 bridge_config_encryption_state steam || _serc=$?
        if [ "$_serc" = 0 ] && [ "$BRIDGE_CFG_ENC_ALLOW" = true ]; then
          if ! confirm_encryption_off_ok steam; then
            refused="$refused
bridge 'steam': encryption is currently enabled in its config (allow: true), and the settings turn it off (BRIDGE_ENCRYPTION / BRIDGE_STEAM_ENCRYPTION=off).
  Turning encryption off sets allow: false, so the bridge will stop working in rooms that are already encrypted (existing encrypted rooms stay encrypted).
  To keep encryption on, set BRIDGE_STEAM_ENCRYPTION=on (or BRIDGE_ENCRYPTION=on).
  To turn it off anyway: eigenmatrix up --confirm-encryption-off steam"
            BRIDGE_PENDING[$name]=skip
            continue
          else
            BRIDGE_ENC_OFF_CONFIRMED[$name]=1
          fi
        elif [ "$_serc" = 2 ]; then
          refused="$refused
bridge 'steam': could not read or parse $(bridge_dir steam)/config.yaml to verify whether encryption is currently enabled; refusing to write a config with encryption off."
          BRIDGE_PENDING[$name]=skip
          continue
        fi
      fi
      non_mautrix_update="$non_mautrix_update $name:$BRIDGE_REG"
      continue
    fi
    bridge_reg_file "$name" || continue; reg="$BRIDGE_REG"
    BUILD_DISCARD="$staged"
    bridge_stage "$name" "$reg"
    BRIDGE_PENDING[$name]="$STAGED$REG_STAGED"; BRIDGE_ORPHANING[$name]="$REG_ORPHANING"; BRIDGE_REG_KEYS[$name]="$REG_KEYS"
    # (Unchanged: the config built is the one in effect.)
    if [ "$STAGED$REG_STAGED" = 00 ]; then bridge_record_put "$name"; else staged="$staged $name"; fi
    if [ "$STAGED" = 1 ] && [ "$(bridge_encryption "$name")" = off ] && bridge_encryption_can "$name"; then
      local _erc=0
      SVC_SOFT=1 bridge_config_encryption_state "$name" || _erc=$?
      if [ "$_erc" = 0 ] && [ "$BRIDGE_CFG_ENC_ALLOW" = true ]; then
        if ! confirm_encryption_off_ok "$name"; then
          local _n="${name^^}"
          refused="$refused
bridge '$name': encryption is currently enabled in its config (allow: true), and the settings turn it off (BRIDGE_ENCRYPTION / BRIDGE_${_n}_ENCRYPTION=off).
  Turning encryption off sets allow: false, so the bridge will stop working in rooms that are already encrypted (existing encrypted rooms stay encrypted).
  To keep encryption on, set BRIDGE_${_n}_ENCRYPTION=on (or BRIDGE_ENCRYPTION=on).
  To turn it off anyway: eigenmatrix up --confirm-encryption-off $name"
          bridge_discard "$name"; BRIDGE_PENDING[$name]=skip
        else
          BRIDGE_ENC_OFF_CONFIRMED[$name]=1
        fi
      elif [ "$_erc" = 2 ]; then
        refused="$refused
bridge '$name': could not read or parse $(bridge_dir "$name")/config.yaml to verify whether encryption is currently enabled; refusing to write a config with encryption off."
        bridge_discard "$name"; BRIDGE_PENDING[$name]=skip
      fi
    fi
    if [ "${BRIDGE_PENDING[$name]}" != skip ] && [ -n "$REG_ORPHANING" ] && ! reregister_ok "$name"; then
      refused="$refused
bridge '$name': its config now gives it a different registration, and this change leaves things behind:$(bridge_orphaning_note "$REG_ORPHANING")
  To keep things as they are, undo the change in custom/bridges/$name.yaml (or the setting that
  made it). To make it anyway: eigenmatrix up --reregister $name"
      bridge_discard "$name"; BRIDGE_PENDING[$name]=skip
    fi
  done
  BUILD_DISCARD=""
  if [ -n "$refused" ]; then
    if [ "$1" = die ]; then
      for name in $staged; do bridge_discard "$name"; done
      die "${refused#?}
Nothing was changed."
    fi
    warn "${refused#?}
  Left as it is in this run: that bridge keeps its current config and registration."
  fi
  for name in $staged; do
    case "${BRIDGE_PENDING[$name]}" in 01|10|11) bridge_apply "$name" ;; esac
  done
  local _nm
  for _nm in $non_mautrix_update; do
    name="${_nm%%:*}"; reg="${_nm#*:}"
    [ "${BRIDGE_ENC_OFF_CONFIRMED[$name]-}" != 1 ] || warn "bridge '$name': turning encryption off as confirmed with --confirm-encryption-off (already-encrypted rooms will stop working)"
    bridge_update_non_mautrix "$name" "$reg"
  done
  [ -z "$WRITTEN_BRIDGES" ] || info "restarting bridges whose settings changed:$WRITTEN_BRIDGES"
  [ -z "$REG_MADE" ] || changed=1

  enabled_bridges
  for name in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do
    case " $BRIDGES " in *" $name "*) ;; *)
      info "bridge '$name' is switched off: stopping it (its data is kept)"
      bridge_teardown "$name"; changed=1 ;;
    esac
  done

  for name in $BRIDGES; do
    ! svc_test "$(bridge_dir "$name")/registration.yaml" || continue
    ! bridge_uses_db "$name" || need_db=1
    ADDED_BRIDGES="$ADDED_BRIDGES $name"
  done
  [ "$need_db" = 0 ] || db_server_up
  for name in $ADDED_BRIDGES; do
    bridge_setup "$name"
    REG_MADE="$REG_MADE $name"; changed=1
  done

  if [ "$changed" = 1 ]; then
    # The registrations in the secrets folder change, and with them the
    # homeserver's label (synapse_files): the 'compose up' that follows
    # recreates it, once, and starts a new or changed bridge after it is
    # healthy (depends_on). A removed bridge's container goes (an orphan).
    render_all
    info "bridge registrations changed: the homeserver (re)starts once, to load them"
  fi
  enabled_bridges
  for name in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do ! bridge_is_mautrix "$name" || bridge_note "$name"; done
}

# The database server answers, for creating a bridge's database before the
# stack is started: the bundled one is started on its own if it is not
# running (nothing else needs to be for that).
db_server_up() { # [why: "to ..."]
  [ -z "$PLAN_SHADOW" ] || die "internal error: db_server_up called during config plan"
  local i
  [ "$DATABASE" = bundled ] || return 0
  db_ready && return 0
  info "starting the database server first, ${1:-to set up the roles and databases of the parts that use it}"
  # (Started alone on a network made for another range, Compose would hang:
  # made anew first.)
  stack_net_renew
  compose up -d postgres || die "could not start the database"
  for i in $(seq 1 60); do db_ready && return 0; sleep 2; done
  die "the database did not start; check './eigenmatrix logs postgres'"
}

# The keys whose staged value config.yaml does not have (names only: values
# can be passwords), one per line; removes the staged copy.
bridge_settings_lost() { # <name>
  bridge_sh "$1" "yq -o=props e . config.yaml | sort > /tmp/now
    yq -o=props e . $BRIDGE_STAGED | sort > /tmp/staged
    rm -f $BRIDGE_STAGED
    comm -13 /tmp/now /tmp/staged | sed 's/ = .*//' | sort -u | sed 's/^/    /'"
}

# After the stack is up: every bridge that was started in this run has read
# its config and still has the settings eigenmatrix wrote. A bridge replaces
# config.yaml with what it read (plus its defaults) when it starts, so once it
# has, the file shows what the running bridge uses. <on_error>: die or warn
# (for those settings; a bridge that does not answer the homeserver is warned
# about either way).
BRIDGE_START_TIMEOUT=120   # seconds; bridges read their config within a few
bridges_verify() { # <die|warn>
  local name deadline problems="" notes=""
  for name in $BRIDGES; do
    bridge_is_mautrix "$name" || continue
    svc_test "$(bridge_dir "$name")/registration.yaml" || continue
    # (Not running: named as not ready, stack_ready.)
    ! ready_failed "bridge-$name" || continue
    [ "$(bridge_started "$name")" != "${BRIDGE_WAS_STARTED[$name]-}" ] || continue
    # Its settings were left out on purpose (see bridges_prepare).
    [ "${BRIDGE_PENDING[$name]-}" != skip ] || continue
    deadline=$((SECONDS + BRIDGE_START_TIMEOUT))
    until [ -n "${BRIDGE_UNMARKED[$name]-}" ] || bridge_has_read_config "$name"; do
      if [ "$SECONDS" -ge "$deadline" ]; then
        problems="$problems
bridge '$name' was started but has not read its config within $BRIDGE_START_TIMEOUT seconds
  (it rewrites config.yaml when it starts); see 'eigenmatrix logs bridge-$name'"
        continue 2
      fi
      sleep 1
    done
    bridge_stage_settings "$name"
    if [ "$STAGED" = 1 ]; then
      problems="$problems
bridge '$name' started, but dropped or changed settings eigenmatrix wrote, so it does not use them:
$(bridge_settings_lost "$name")
  See 'eigenmatrix logs bridge-$name'."
    fi
  done
  # Kept encrypted: what the bridges wrote when they started (their config,
  # reformatted, with any key a newer version generates) is in the store now,
  # not only in memory. (One that writes later, when Docker starts it again,
  # is written back by the next eigenmatrix command: ensure_secrets.)
  store_seal
  # Running is not working: every bridge must answer the homeserver, which
  # reaches it with the tokens of its registration (a bridge started in this
  # run gets the time it needs to start; one already running, a moment).
  # A bridge whose registration was made or changed in this run must also
  # have its bot accepted (the homeserver knows the bot, as one of the users
  # of that registration: the bridge registered it when it started, and the
  # homeserver runs with the new registration); that, or no answer, is a
  # problem (<on_error>). For the other bridges no answer is only warned
  # about: the cause may be outside this stack (iMessage needs the Mac).
  local reg wait code bot
  for name in $BRIDGES; do
    svc_read "$(bridge_dir "$name")/registration.yaml" reg || continue
    ! ready_failed "bridge-$name" || continue
    if [ "$(bridge_framework "$name")" = email ]; then
      # Postmoogle is a Matrix sync bot (url: null); verify Synapse accepts its registration.
      code="$(as_request "$reg" GET /_matrix/client/v3/account/whoami)"
      if [ "$code" != 200 ]; then
        problems="$problems
bridge 'email': homeserver refused its registration (HTTP $code); see 'eigenmatrix logs bridge-email' and 'eigenmatrix logs synapse'."
      fi
      continue
    fi
    wait=20; [ "$(bridge_started "$name")" = "${BRIDGE_WAS_STARTED[$name]-}" ] || wait="$BRIDGE_START_TIMEOUT"
    deadline=$((SECONDS + wait))
    bot="@${BRIDGE_BOT[$name]-}:$MATRIX_SERVER_NAME"
    [ "$bot" != "@:$MATRIX_SERVER_NAME" ] || bot="@$(reg_field "$reg" sender_localpart):$MATRIX_SERVER_NAME"
    while :; do
      code="ping:$(as_ping "$reg")"
      if [ "$code" = ping:200 ]; then
        case " $REG_MADE " in *" $name "*) ;; *) break ;; esac
        if [ "$(bridge_framework "$name")" = irc ]; then
          code="bot:$(as_request "$reg" GET /_matrix/client/v3/account/whoami)"
        else
          code="bot:$(as_request "$reg" GET "/_matrix/client/v3/account/whoami?user_id=$(urlenc "$bot")")"
        fi
        [ "$code" != bot:200 ] || break
      fi
      if [ "$SECONDS" -ge "$deadline" ]; then
        case " $REG_MADE ",$code in
          *" $name "*,bot:*) problems="$problems
bridge '$name' answers the homeserver, but the homeserver does not accept its bot $bot
  (HTTP ${code#bot:}): the bridge could not register it with the registration made in this run;
  see 'eigenmatrix logs bridge-$name' and 'eigenmatrix logs synapse'." ;;
          *" $name "*) problems="$problems
bridge '$name' does not answer the homeserver (appservice ping: HTTP ${code#ping:})
  with the registration made in this run; see 'eigenmatrix logs bridge-$name'." ;;
          *) notes="$notes
bridge '$name' does not answer the homeserver (appservice ping: HTTP ${code#ping:}); see
  'eigenmatrix logs bridge-$name'." ;;
        esac
        break
      fi
      sleep 2
    done
  done
  [ -z "$notes" ] || warn "${notes#?}"
  [ -n "$problems" ] || return 0
  if [ "$1" = die ]; then die "${problems#?}"; fi
  warn "${problems#?}"
}

# A registration's top-level value (as_token, id, ...), unquoted. The
# registration is its content (svc_read), not a file name.
reg_field() { sed -n "s/^$2: *//p" <<<"$1" | head -1 | tr -d "\"'"; }

# The HTTP status of a request to the homeserver made as an application
# service, with the as_token of <registration> (its content). The token is
# handed to curl on its standard input, never on its command line or in the
# output.
as_request() { # <registration> <method> <path>
  local c body=()
  [ "$2" = GET ] || body=(-H 'Content-Type: application/json' -d '{}')
  c="$(printf 'Authorization: Bearer %s\n' "$(reg_field "$1" as_token)" \
    | web_curl --stdin homeserver "$3" -s -m 8 -o /dev/null -w '%{http_code}' -X "$2" -H @- ${body[@]+"${body[@]}"} 2>/dev/null)" || true
  echo "${c:-000}"
}
# The homeserver pings the service (both tokens, both directions): 200 if it answers.
as_ping() { as_request "$1" POST "/_matrix/client/v1/appservice/$(reg_field "$1" id)/ping"; }

# After the stack is up: the homeserver runs with every registration as it is
# on disk now. Synapse reads them only when it starts, and its label follows
# them (synapse_digest), so this holds after every 'up'; if it does not (the
# file was changed by hand since, or the homeserver did not start again), say
# so instead of leaving a service whose requests are refused. A request made
# with a registration's as_token shows it: a homeserver that loaded that
# registration knows the token. <on_error>: die or warn.
registrations_verify() { # <die|warn>
  local f code problems="" reg
  # (The registrations are in the secrets folder, eigenmatrix's own: read as root.)
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    reg="$(<"$f")"
    code="$(as_request "$reg" GET /_matrix/client/v3/account/whoami)"
    case "$code" in
      200) ;;
      401) problems="$problems
the homeserver does not run with $f as it is now: it refuses that registration's token,
  so the service it belongs to cannot work. 'eigenmatrix restart synapse' loads it." ;;
      *) warn "could not check that the homeserver runs with $f (HTTP $code); see 'eigenmatrix logs synapse'" ;;
    esac
  done < <(synapse_registrations)
  [ -n "$problems" ] || return 0
  if [ "$1" = die ]; then die "${problems#?}"; fi
  warn "${problems#?}"
}

# Accounts double puppeting is for, as the homeserver has them, one line
# each: "<ID>\t<what>\t<text>", <what> one of ok, missing (no such account
# yet) or bad (one it must not be for: <text> says why). With <token>,
# eigenmatrix's admin credential (the admin API). With AUTH=mas an account
# counts as locked or deactivated when either the sign-in service or the
# homeserver says so (the token's path asks neither). Prints
# "error\t<text>" and nothing else when the admin API cannot tell.
double_puppet_states() { # <admin token> <ID>...
  local tok="$1" u out admin why strict; shift
  for u in "$@"; do
    out="$(api_input "$tok" | users_api info "$u" 2>/dev/null)" || { printf 'error\t%s\n' "$(printf '%s' "${out:-no answer from the admin API}" | tr '\t\n' '  ')"; return 0; }
    if [ "$out" = missing ]; then printf '%s\tmissing\t%s\n' "$u" "there is no such account yet"; continue; fi
    IFS=$'\t' read -r _ _ admin _ why _ _ _ strict <<<"$out"
    if [ "$why" != - ]; then printf '%s\tbad\t%s\n' "$u" "$why: it is not a person's account"; continue; fi
    case "$strict" in
      deactivated|locked) printf '%s\tbad\t%s\n' "$u" "it is $strict, and the homeserver would let double puppeting's token act for it all the same"; continue ;;
    esac
    if [ "$admin" = yes ] && [ "$BRIDGE_DOUBLE_PUPPET_ADMINS" != true ]; then
      printf '%s\tbad\t%s\n' "$u" "it is a server admin, and BRIDGE_DOUBLE_PUPPET_ADMINS is not true: the bridges would act as it$([ "$AUTH" = mas ] || echo ", with its admin rights")"; continue
    fi
    printf '%s\tok\t%s\n' "$u" "the bridges may act as it$([ "$admin" != yes ] || echo " (a server admin: BRIDGE_DOUBLE_PUPPET_ADMINS=true)")"
  done
}

# Before the registration is written (prepare): every account it would
# name is checked first, against the homeserver's admin API
# (double_puppet_states). With the homeserver running: one it must not name
# is left out (DOUBLE_PUPPET_REFUSED, why in DOUBLE_PUPPET_WHY) and, if the
# registration names it now, taken out at once (double_puppet_drop, which
# stops 'up' if that fails); one that does not exist yet is left out
# (DOUBLE_PUPPET_MISSING); 'up' goes on, and says so at its end
# (double_puppet_report). Without the homeserver (a first start, or after
# 'down'), or when its admin API cannot tell, the accounts are held back
# (DOUBLE_PUPPET_HELD): the registration names none of them, and
# double_puppet_load_held checks and loads them once the homeserver
# answers. Leaving an account out is never less safe, so nothing here stops
# 'up' but a reduction that could not be made.
double_puppet_precheck() {
  hs_is_synapse || return 0
  local cand=() out rc u what text drop=()
  DOUBLE_PUPPET_HELD=""; DOUBLE_PUPPET_MISSING=""; DOUBLE_PUPPET_REFUSED=""; DOUBLE_PUPPET_WHY=()
  mapfile -t cand < <(double_puppet_loaded)
  [ ${#cand[@]} -gt 0 ] || return 0
  if ! initialised || ! stack_running || ! homeserver_ready 5; then
    DOUBLE_PUPPET_HELD="${cand[*]}"
    return 0
  fi
  set +e
  out="$(set -e; admin_token >&2; double_puppet_states "$ADMIN_TOKEN" "${cand[@]}")"; rc=$?
  set -e
  if [ "$rc" != 0 ] || [ "${out%%$'\t'*}" = error ]; then
    DOUBLE_PUPPET_HELD="${cand[*]}"
    warn "could not check the accounts double puppeting is for${out:+ (${out#error$'\t'})}: they are left out of its registration until they can be"
    for u in "${cand[@]}"; do ! double_puppet_reg_names "$u" || drop+=("$u"); done
  else
    while IFS=$'\t' read -r u what text; do
      case "$what" in
        bad) DOUBLE_PUPPET_REFUSED+=" $u"; DOUBLE_PUPPET_WHY[$u]="$text"
             ! double_puppet_reg_names "$u" || drop+=("$u") ;;
        missing) DOUBLE_PUPPET_MISSING+=" $u" ;;
      esac
    done <<<"$out"
  fi
  [ ${#drop[@]} = 0 ] || double_puppet_drop "${drop[@]}" \
    || die "double puppeting: ${drop[*]} could not be taken out (see above); nothing else was changed"
}

# At the end of an 'up' (and of what else writes the registration): the
# accounts left out, and why. One it must not name makes it exit 1 (it did
# its work, but this needs the operator: take the account out of
# BRIDGE_DOUBLE_PUPPET_USERS, or set it right).
double_puppet_report() {
  local u lines=""
  for u in $DOUBLE_PUPPET_MISSING; do
    info "double puppeting is for $u, which does not exist yet: the first 'eigenmatrix up' after it is made checks and loads it"
  done
  for u in $DOUBLE_PUPPET_REFUSED; do lines+=$'\n'"  $u: ${DOUBLE_PUPPET_WHY[$u]-}"; done
  [ -z "$lines" ] || die "done, but double puppeting leaves out these accounts, which it may not act for (BRIDGE_DOUBLE_PUPPET_USERS):$lines
Take them out of BRIDGE_DOUBLE_PUPPET_USERS in $(setting_source BRIDGE_DOUBLE_PUPPET_USERS), or set them right; the homeserver refuses the token for them now."
}

# After the homeserver started, in a run that held accounts back
# (double_puppet_precheck): they are checked now, and only those it may
# name are loaded, with the registration written again and the homeserver
# started once more. If they cannot be checked yet, they stay out until
# the next 'up'.
double_puppet_load_held() {
  hs_is_synapse || return 0
  [ -n "$DOUBLE_PUPPET_HELD" ] || return 0
  if ready_failed synapse; then
    warn "double puppeting: the homeserver is not ready, so the accounts it is for ($DOUBLE_PUPPET_HELD) are not checked, and left out until the next 'eigenmatrix up'"
    return 0
  fi
  double_puppet_precheck
  if [ -n "$DOUBLE_PUPPET_HELD" ]; then
    warn "double puppeting: the accounts it is for ($DOUBLE_PUPPET_HELD) are left out until the next 'eigenmatrix up' checks them"
    return 0
  fi
  local ids=(); mapfile -t ids < <(double_puppet_loaded)
  [ ${#ids[@]} -gt 0 ] || return 0
  info "double puppeting: the accounts it is for are checked; loading them (the homeserver starts once more)"
  render_all
  compose up -d --remove-orphans   # (what changed: the homeserver)
  stack_ready 120 synapse || true
}

# After the stack is up: the homeserver lets double puppeting act for
# each account its registration names (they were checked before it was
# written). <on_error>: die or warn.
double_puppet_verify() { # <die|warn>
  local u problems="" code
  while IFS= read -r u; do
    double_puppet_reg_names "$u" || continue
    code="$(double_puppet_probe "$u")"
    case "$code" in
      200) ;;
      401|403) problems="$problems
the homeserver does not let double puppeting act as $u (HTTP $code), though its registration names it: 'eigenmatrix restart synapse' loads it." ;;
      *) problems="$problems
$u: could not check whether the homeserver lets double puppeting act as it (HTTP $code); see 'eigenmatrix logs synapse'." ;;
    esac
  done < <(double_puppet_loaded)
  [ -n "$problems" ] || return 0
  if [ "$1" = die ]; then die "${problems#?}"; fi
  warn "${problems#?}"
}

# Stop and remove any container of bridge <name> belonging to this stack
# (also one the current compose file no longer lists), and verify none is
# left. Prevents a restarting container from running its root start script
# while registration.yaml is absent or being replaced.
bridge_stop_rm() { # <name>
  local name="$1" ids
  # shellcheck disable=SC2046
  ids="$(docker ps -aq $(bridge_filter "$name"))"
  if [ -n "$ids" ]; then
    # shellcheck disable=SC2086
    docker stop $ids >/dev/null || die "bridge '$name': could not stop its container before changing its files"
    # shellcheck disable=SC2086
    docker rm -f $ids >/dev/null || die "bridge '$name': could not remove its container before changing its files"
  fi
  # shellcheck disable=SC2046
  ids="$(docker ps -aq $(bridge_filter "$name"))"
  [ -z "$ids" ] || die "bridge '$name': its container ($ids) is still present; refusing to change its registration while it can restart"
}

STEAM_PORT=29340

# Render Heisenbridge (irc) appservice registration into SECRETS_DIR/bridges/irc/<reg>.
render_bridge_irc() { # <target reg filename> [as_token] [hs_token]
  local reg_name="${1:-registration.yaml}" as_tok="${2:-}" hs_tok="${3:-}" dir cur=""
  dir="$(bridge_dir irc)"
  ensure_dir "$SECRETS_DIR/bridges" "$dir" "$DATA_DIR/bridges" "$(bridge_data_dir irc)"
  if [ -z "$as_tok" ] && svc_read "$dir/$reg_name" cur 2>/dev/null; then
    as_tok="$(reg_field "$cur" as_token)"
    hs_tok="$(reg_field "$cur" hs_token)"
  fi
  [ -n "$as_tok" ] || as_tok="$(rand)"
  [ -n "$hs_tok" ] || hs_tok="$(rand)"
  write_file "$dir/$reg_name" <<EOF
# Generated by eigenmatrix (BRIDGE_IRC=true). Do not edit.
id: heisenbridge
url: "http://bridge-irc:$BRIDGE_IRC_PORT"
as_token: "$as_tok"
hs_token: "$hs_tok"
rate_limited: false
sender_localpart: heisenbridge
namespaces:
  users:
    - regex: '@irc_.*'
      exclusive: true
  aliases: []
  rooms: []
EOF
  settle_perm "$dir/$reg_name"
}

# Safely quote a value for Postmoogle's dotenv parser (double-quoted with
# \, ", and $ escaped; rejects control characters).
dotenv_str() { # <label> <value>
  local label="$1" v="$2"
  [[ $v != *[[:cntrl:]]* ]] || die "$label contains a newline, tab, or control character and cannot be written to Postmoogle .env"
  v="${v//\\/\\\\}"
  v="${v//\"/\\\"}"
  v="${v//\$/\\\$}"
  printf '"%s"' "$v"
}

# Render Steam bridge (mautrix bridgev2 Go + SteamKit) config.yaml.
render_bridge_steam_config() { # <as_token> <hs_token>
  local as_tok="$1" hs_tok="$2" dir keys_file prov_sec="" media_key="" pickle_key="" k v
  dir="$(bridge_dir steam)"
  keys_file="$SECRETS_DIR/bridges/steam.keys"
  ensure_dir "$SECRETS_DIR/bridges"
  if [ -f "$keys_file" ]; then
    while IFS='=' read -r k v; do
      case "$k" in
        prov) prov_sec="$v" ;;
        media) media_key="$v" ;;
        pickle) pickle_key="$v" ;;
      esac
    done < "$keys_file"
  fi
  if [ -z "$prov_sec" ] || [ -z "$media_key" ] || [ -z "$pickle_key" ]; then
    [ -n "$prov_sec" ] || prov_sec="$(rand)"
    [ -n "$media_key" ] || media_key="$(rand)"
    [ -n "$pickle_key" ] || pickle_key="$(rand)"
    printf 'prov=%s\nmedia=%s\npickle=%s\n' "$prov_sec" "$media_key" "$pickle_key" | write_file "$keys_file"
  fi
  local db_uri rel_en hist hist_en=false hist_lim=50 enc_mode enc_allow=false enc_def=false enc_req=false enc_msc=false
  db_uri="postgres://$(urlenc "$(role_of bridge steam)"):$(urlenc "$(db_password_of bridge steam)")@$(uri_hostport "$DB_HOST" "$DB_PORT")/$(urlenc "$(db_of bridge steam)")?$(bridge_db_tls)"
  rel_en="$(yaml_bool "$(bridge_setting steam RELAY)")"
  hist="$(bridge_history steam)"
  case "$hist" in
    none) hist_en=false; hist_lim=50 ;;
    recent) hist_en=true; hist_lim=50 ;;
    *) hist_en=true; hist_lim="$hist" ;;
  esac
  enc_mode="$(bridge_encryption steam)"
  case "$enc_mode" in
    on) enc_allow=true; enc_def=true; enc_req=false; enc_msc=true ;;
    required) enc_allow=true; enc_def=true; enc_req=true; enc_msc=true ;;
  esac
  local perm_yaml="" u_list a_list item
  perm_yaml="        \"*\": relay"$'\n'
  u_list="$(bridge_setting steam USERS)"
  if [ "$u_list" = all ]; then
    perm_yaml+="        \"$MATRIX_SERVER_NAME\": user"$'\n'
  else
    while IFS= read -r item; do
      [ -n "$item" ] || continue
      if [[ $item == '*:'* ]]; then
        perm_yaml+="        \"${item#\*:}\": user"$'\n'
      else
        perm_yaml+="        \"$item\": user"$'\n'
      fi
    done < <(list_items "$u_list")
  fi
  a_list="$(bridge_admins steam)"
  if [ "$a_list" != none ]; then
    while IFS= read -r item; do
      [ -n "$item" ] || continue
      if [[ $item == '*:'* ]]; then
        perm_yaml+="        \"${item#\*:}\": admin"$'\n'
      else
        perm_yaml+="        \"$item\": admin"$'\n'
      fi
    done < <(list_items "$a_list")
  fi
  local dp_yaml="        {}"
  if double_puppet_for steam && [ -n "${DOUBLE_PUPPET_AS_TOKEN:-}" ]; then
    dp_yaml=$'\n'"        \"$MATRIX_SERVER_NAME\": \"as_token:$DOUBLE_PUPPET_AS_TOKEN\""
  fi
  write_file "$dir/config.yaml" <<EOF
# Generated by eigenmatrix (BRIDGE_STEAM=true). Do not edit.
network:
    steam_bridge_path: /app
    steam_bridge_address: localhost:50051
    steam_bridge_auto_start: true
    steam_bridge_startup_timeout: 30
    auto_reconnect: true
    reconnect_delay: 5s
    max_reconnect_tries: 6
    displayname_template: '{{.PersonaName}}'
    sync_friends_on_startup: true
    presence:
        enabled: true
        inactivity_timeout: 15
        inactivity_status: snooze
        typing_resets_presence: true
        read_receipts_reset_presence: false
    presence_topic:
        enabled: false
        rich_presence_enabled: true
        show_raw_tokens: false

bridge:
    command_prefix: '!steam'
    personal_filtering_spaces: true
    private_chat_portal_meta: true
    relay:
        enabled: $rel_en
        admin_only: true
        default_relays: []
    permissions:
${perm_yaml%$'\n'}

database:
    type: postgres
    uri: "$db_uri"
    max_open_conns: 5
    max_idle_conns: 1

homeserver:
    address: $(internal_hs_url)
    domain: "$MATRIX_SERVER_NAME"
    software: standard
    websocket: false

appservice:
    address: "http://bridge-steam:$STEAM_PORT"
    hostname: 0.0.0.0
    port: $STEAM_PORT
    id: steam
    bot:
        username: steambot
        displayname: Steam bridge bot
    ephemeral_events: true
    async_transactions: false
    as_token: "$as_tok"
    hs_token: "$hs_tok"
    username_template: 'steam_{{.}}'

matrix:
    message_error_notices: true
    sync_direct_chat_list: true
    federate_rooms: true

provisioning:
    shared_secret: "$prov_sec"
    allow_matrix_auth: true
    debug_endpoints: false

public_media:
    enabled: false
    signing_key: "$media_key"

direct_media:
    enabled: false

backfill:
    enabled: $hist_en
    max_initial_messages: $hist_lim
    max_catchup_messages: 500

double_puppet:
    servers: {}
    allow_discovery: false
    secrets:$dp_yaml

encryption:
    allow: $enc_allow
    default: $enc_def
    require: $enc_req
    appservice: false
    msc4190: $enc_msc
    self_sign: $enc_msc
    allow_key_sharing: true
    pickle_key: "$pickle_key"

logging:
    min_level: info
    writers:
        - type: stdout
          format: pretty-colored
EOF
  settle_perm "$dir/config.yaml"
}

render_bridge_steam_registration() { # <target reg filename> [as_token] [hs_token] [sender_lp]
  local reg_name="${1:-registration.yaml}" as_tok="${2:-}" hs_tok="${3:-}" sender_lp="${4:-}" dir cur="" rx_dom msc_lines=""
  dir="$(bridge_dir steam)"
  if [ -z "$as_tok" ] && svc_read "$dir/$reg_name" cur 2>/dev/null; then
    as_tok="$(reg_field "$cur" as_token)"
    hs_tok="$(reg_field "$cur" hs_token)"
    sender_lp="$(reg_field "$cur" sender_localpart)"
  fi
  [ -n "$as_tok" ] || as_tok="$(rand)"
  [ -n "$hs_tok" ] || hs_tok="$(rand)"
  [ -n "$sender_lp" ] || sender_lp="$(openssl rand -hex 16)"
  rx_dom="${MATRIX_SERVER_NAME//./\\.}"
  if [ "$(bridge_encryption steam)" != off ]; then
    msc_lines=$'\n'"org.matrix.msc3202: true"$'\n'"io.element.msc4190: true"
  fi
  write_file "$dir/$reg_name" <<EOF
# Generated by eigenmatrix (BRIDGE_STEAM=true). Do not edit.
id: steam
url: "http://bridge-steam:$STEAM_PORT"
as_token: "$as_tok"
hs_token: "$hs_tok"
sender_localpart: "$sender_lp"
rate_limited: false
namespaces:
  users:
    - regex: '^@steambot:${rx_dom}\$'
      exclusive: true
    - regex: '^@steam_.*:${rx_dom}\$'
      exclusive: true
  aliases: []
  rooms: []
de.sorunome.msc2409.push_ephemeral: true
receive_ephemeral: true${msc_lines}
EOF
  settle_perm "$dir/$reg_name"
  render_bridge_steam_config "$as_tok" "$hs_tok"
}

# Render Postmoogle (email) .env (strictly in SECRETS_DIR, mounted ro at /data/.env)
# and appservice registration (email.yaml, url: null).
render_bridge_email() { # <target reg filename> [as_token] [hs_token]
  local reg_name="${1:-registration.yaml}" as_tok="${2:-}" hs_tok="${3:-}" dir cur="" pw data_sec db_uri dom admins="" item rx_bot
  local pw_file="$SECRETS_DIR/bridges/email.bot_password" ds_file="$SECRETS_DIR/bridges/email.data_secret"
  dir="$(bridge_dir email)"
  ensure_dir "$SECRETS_DIR/bridges" "$dir" "$DATA_DIR/bridges" "$(bridge_data_dir email)"
  if [ -z "$as_tok" ] && svc_read "$dir/$reg_name" cur 2>/dev/null; then
    as_tok="$(reg_field "$cur" as_token)"
    hs_tok="$(reg_field "$cur" hs_token)"
  fi
  [ -n "$as_tok" ] || as_tok="$(rand)"
  [ -n "$hs_tok" ] || hs_tok="$(rand)"
  if [ -f "$pw_file" ]; then
    pw="$(<"$pw_file")"
  else
    pw="$(rand)"
    printf '%s\n' "$pw" | write_file "$pw_file"
  fi
  if [ -f "$ds_file" ]; then
    data_sec="$(<"$ds_file")"
  else
    # Postmoogle AES encryption key must be 16, 24, or 32 bytes.
    data_sec="$(openssl rand -hex 16)"
    printf '%s\n' "$data_sec" | write_file "$ds_file"
  fi
  dom="$(bridge_email_domain)"
  db_uri="postgres://$(urlenc "$(role_of bridge email)"):$(urlenc "$(db_password_of bridge email)")@$(uri_hostport "$DB_HOST" "$DB_PORT")/$(urlenc "$(db_of bridge email)")?$(bridge_db_tls)"
  local a_list; a_list="$(bridge_admins email)"
  if [ "$a_list" != none ]; then
    while IFS= read -r item; do
      [ -n "$item" ] || continue
      admins+="${admins:+ }$item"
    done < <(list_items "$a_list")
  fi
  {
    printf '# Generated by eigenmatrix (BRIDGE_EMAIL=true). Do not edit.\n'
    printf 'POSTMOOGLE_HOMESERVER=http://edge:18008\n'
    printf 'POSTMOOGLE_LOGIN=%s\n' "$(dotenv_str POSTMOOGLE_LOGIN "@postmoogle:$MATRIX_SERVER_NAME")"
    printf 'POSTMOOGLE_PASSWORD=%s\n' "$(dotenv_str POSTMOOGLE_PASSWORD "$pw")"
    printf 'POSTMOOGLE_DATA_SECRET=%s\n' "$(dotenv_str POSTMOOGLE_DATA_SECRET "$data_sec")"
    printf 'POSTMOOGLE_DOMAINS=%s\n' "$(dotenv_str BRIDGE_EMAIL_DOMAIN "$dom")"
    printf 'POSTMOOGLE_PORT=%s\n' "$BRIDGE_EMAIL_SMTP_PORT"
    printf 'POSTMOOGLE_MAXSIZE=%s\n' "$BRIDGE_EMAIL_MAX_SIZE"
    printf 'POSTMOOGLE_DB_DIALECT=postgres\n'
    printf 'POSTMOOGLE_DB_DSN=%s\n' "$(dotenv_str POSTMOOGLE_DB_DSN "$db_uri")"
    printf 'POSTMOOGLE_LOGLEVEL=INFO\n'
    [ -z "$admins" ] || printf 'POSTMOOGLE_ADMINS=%s\n' "$(dotenv_str BRIDGE_EMAIL_ADMINS "$admins")"
    if [ -n "$BRIDGE_EMAIL_RELAY_HOST" ]; then
      printf 'POSTMOOGLE_RELAY_HOST=%s\n' "$(dotenv_str BRIDGE_EMAIL_RELAY_HOST "$BRIDGE_EMAIL_RELAY_HOST")"
      printf 'POSTMOOGLE_RELAY_PORT=%s\n' "$BRIDGE_EMAIL_RELAY_PORT"
      [ -z "$BRIDGE_EMAIL_RELAY_USERNAME" ] || printf 'POSTMOOGLE_RELAY_USERNAME=%s\n' "$(dotenv_str BRIDGE_EMAIL_RELAY_USERNAME "$BRIDGE_EMAIL_RELAY_USERNAME")"
      [ -z "${BRIDGE_EMAIL_RELAY_PASSWORD:-}" ] || printf 'POSTMOOGLE_RELAY_PASSWORD=%s\n' "$(dotenv_str BRIDGE_EMAIL_RELAY_PASSWORD "$BRIDGE_EMAIL_RELAY_PASSWORD")"
    fi
  } | write_file "$dir/.env"
  rx_bot="$(printf '@postmoogle:%s' "$MATRIX_SERVER_NAME" | sed 's#[].[+*?^$(){}|/\\-]#\\&#g')"
  write_file "$dir/$reg_name" <<EOF
# Generated by eigenmatrix (BRIDGE_EMAIL=true). Do not edit.
id: email
as_token: "$as_tok"
hs_token: "$hs_tok"
sender_localpart: _postmoogle_as
url: null
rate_limited: false
namespaces:
  users:
    - exclusive: false
      regex: '^${rx_bot}\$'
  aliases: []
  rooms: []
EOF
  settle_perm "$dir/$reg_name"
}

bridge_update_non_mautrix() { # <name> <reg filename>
  local name="$1" reg="$2" dir old_reg="" new_reg=""
  dir="$(bridge_dir "$name")"
  svc_read "$dir/$reg" old_reg 2>/dev/null || true
  case "$name" in
    irc) render_bridge_irc "$reg" ;;
    steam) render_bridge_steam_registration "$reg" ;;
    email) render_bridge_email "$reg" ;;
  esac
  svc_read "$dir/$reg" new_reg 2>/dev/null || true
  if [ "$old_reg" != "$new_reg" ]; then
    REG_MADE="$REG_MADE $name"
    changed=1
  fi
}

# First-time setup of a bridge, or re-enabling one that was switched off.
bridge_setup() {
  local name="$1" dir image
  local appsvc="$SECRETS_DIR/appservices/$1.yaml"
  dir="$(bridge_dir "$name")"
  image="$(bridge_image "$name")"
  ensure_dir "$DATA_DIR/bridges" "$(bridge_data_dir "$name")" "$SECRETS_DIR/bridges" "$dir"

  # iMessage (SQLite) and IRC (Heisenbridge, stateless) have no PostgreSQL DB.
  ! bridge_uses_db "$name" || db_app_ensure bridge "$name"

  # Make sure no container of this bridge exists before moving or generating
  # its registration.
  bridge_stop_rm "$name"

  if ! bridge_is_mautrix "$name"; then
    if svc_test "$dir/registration.yaml.disabled"; then
      svc_io mv "$dir/registration.yaml.disabled" registration.yaml
    fi
    case "$name" in
      irc)
        render_bridge_irc registration.yaml
        BRIDGE_BOT[$name]="heisenbridge" ;;
      steam)
        render_bridge_steam_registration registration.yaml
        BRIDGE_BOT[$name]="steambot" ;;
      email)
        render_bridge_email registration.yaml
        BRIDGE_BOT[$name]="postmoogle" ;;
    esac
    install_file "$dir/registration.yaml" "$appsvc"
    return 0
  fi

  if svc_test "$dir/registration.yaml.disabled" && svc_test "$dir/config.yaml"; then
    # Switched off earlier: bridges_prepare has brought its config and that
    # registration up to date (it keeps its tokens), as for a running bridge.
    svc_io mv "$dir/registration.yaml.disabled" registration.yaml
  else
    # Normally no container of this bridge exists: the compose file lists only
    # bridges with a registration. Its config is built (bridge_build), and its
    # image generates the registration from it.
    bridge_write_settings "$name"
    info "bridge '$name': generating its registration"
    # (Its config names /bridge for its log file: a folder in memory here.)
    oneoff "$image" --network none --caps bridge-files -e UID="$RUN_UID" -e GID="$RUN_GID" -v "$dir:/data" \
      --mount "type=tmpfs,dst=$BRIDGE_DATA_MOUNT,tmpfs-size=16777216" -- >/dev/null \
      || die "bridge '$name' rejected the config built for it (see the message above); change what caused it (custom/bridges/$name.yaml, or a setting) and run 'eigenmatrix up' again"
    bridge_sh "$name" :
    svc_test "$dir/registration.yaml" || die "the image for bridge '$name' did not write a registration file"
    [ "$name" != imessage ] || imessage_fix_registration
  fi
  # Read now, while no container of it runs.
  BRIDGE_BOT[$name]="$(bridge_yq "$name" e '.appservice.bot.username' /data/config.yaml)"
  # The image rewrote the config and wrote the registration with its own
  # umask; hold both files to PERMISSIONS before the bridge starts and takes
  # them over.
  settle_perm "$dir/config.yaml" "$dir/registration.yaml"

  install_file "$dir/registration.yaml" "$appsvc"
}

# Switch a bridge off. Stop and remove its container before renaming
# registration.yaml away, so a restarting container cannot run its start
# script without a registration and generate a root-owned one. Its folder
# and database stay, so it can come back.
bridge_teardown() {
  local name="$1" dir; dir="$(bridge_dir "$1")"
  bridge_stop_rm "$name"
  svc_io mv "$dir/registration.yaml" registration.yaml.disabled
  rm -f "$SECRETS_DIR/appservices/$name.yaml" "$(bridge_record_file "$name")"
}

# After the stack is up: how to reach the bridges set up in this run (BRIDGES
# is worked out by load_config from integrations.env and config.env; the
# bridges themselves were set up and switched off by bridges_prepare).
bridges_added_notes() {
  local name bot
  for name in $ADDED_BRIDGES; do
    bot="${BRIDGE_BOT[$name]-}"
    echo
    if [ "$name" = imessage ]; then
      echo "Bridge 'imessage' is running for $BRIDGE_IMESSAGE_USER and connects to BlueBubbles"
      echo "Server at $BRIDGE_IMESSAGE_BLUEBUBBLES_URL. There is no login step; the bridge"
      echo "invites that account to a room per chat. Bot: @$bot:$MATRIX_SERVER_NAME."
      echo "If nothing appears, check 'eigenmatrix logs bridge-imessage' and that the Mac is"
      echo "awake, signed in to iMessage and running BlueBubbles Server."
      continue
    fi
    echo "Bridge '$name' is running. To use it, from your Matrix account start a"
    echo "chat with @$bot:$MATRIX_SERVER_NAME and send:  help"
    echo "How to log in and use it: docs/bridges/$name.md."
  done
}

BRIDGE_USAGE="usage: eigenmatrix bridge list | bridge show <name> | bridge health [--json] | bridge double-puppet allow|remove <ID> | bridge double-puppet rotate [--sign-out]   (to add or remove a bridge, set BRIDGE_<NAME> to true or false in integrations.env and run 'eigenmatrix up')"

bridge_family_label() { # <name>
  case "$1" in
    hookshot) echo hookshot ;;
    irc)      echo heisenbridge ;;
    steam)    echo steam-bridge ;;
    email)    echo postmoogle ;;
    *)        echo mautrix ;;
  esac
}

# Measure appservice ping via Synapse (/appservice/<id>/ping), setting
# BH_PING_OK (0/1), BH_PING_MS (int or ""), and BH_PING_ERR (text or "").
bridge_health_ping() { # <name> <reg text>
  local name="$1" reg="$2" id t0 t1 out code body ms err smtp_host
  BH_PING_OK=0; BH_PING_MS=""; BH_PING_ERR=""
  if [ "$name" = email ]; then
    t0="$(date +%s%3N 2>/dev/null || echo 0)"
    code="$(as_request "$reg" GET /_matrix/client/v3/account/whoami)"
    if [ "$code" != 200 ]; then
      BH_PING_ERR="registration check failed (HTTP $code)"
      return 0
    fi
    smtp_host="$BIND_ADDRESS"; [ "$smtp_host" != "0.0.0.0" ] || smtp_host="127.0.0.1"
    if timeout 3 bash -c 'exec 3<>"/dev/tcp/$1/$2"' _ "$smtp_host" "$BRIDGE_EMAIL_SMTP_PORT" 2>/dev/null; then
      t1="$(date +%s%3N 2>/dev/null || echo "$t0")"
      BH_PING_OK=1
      if [[ $t0 =~ ^[0-9]+$ ]] && [[ $t1 =~ ^[0-9]+$ ]] && [ "$t1" -ge "$t0" ]; then
        BH_PING_MS=$((t1 - t0))
      else
        BH_PING_MS=0
      fi
    else
      BH_PING_ERR="SMTP port $BRIDGE_EMAIL_SMTP_PORT unreachable"
    fi
    return 0
  fi
  if [ "$name" = hookshot ]; then
    # matrix-bot-sdk only accepts /_matrix/app/v1/ping when self-initiated, so
    # verify Synapse registration (whoami) and Hookshot's live /live endpoint.
    t0="$(date +%s%3N 2>/dev/null || echo 0)"
    code="$(as_request "$reg" GET /_matrix/client/v3/account/whoami)"
    if [ "$code" != 200 ]; then
      BH_PING_ERR="registration check failed (HTTP $code)"
      return 0
    fi
    code="$(web_curl webhooks /live -s -m 8 -o /dev/null -w '%{http_code}' 2>/dev/null || echo 000)"
    if [ "$code" = 200 ]; then
      t1="$(date +%s%3N 2>/dev/null || echo "$t0")"
      BH_PING_OK=1
      if [[ $t0 =~ ^[0-9]+$ ]] && [[ $t1 =~ ^[0-9]+$ ]] && [ "$t1" -ge "$t0" ]; then
        BH_PING_MS=$((t1 - t0))
      else
        BH_PING_MS=0
      fi
    else
      BH_PING_ERR="hookshot /live returned HTTP $code"
    fi
    return 0
  fi
  id="$(reg_field "$reg" id)"
  [ -n "$id" ] || { BH_PING_ERR="registration missing id"; return 0; }
  t0="$(date +%s%3N 2>/dev/null || echo 0)"
  out="$(printf 'Authorization: Bearer %s\n' "$(reg_field "$reg" as_token)" \
    | web_curl --stdin homeserver "/_matrix/client/v1/appservice/$(urlenc "$id")/ping" -s -m 8 -w $'\n%{http_code}' -X POST -H @- -H 'Content-Type: application/json' -d "{\"transaction_id\":\"em-ping-$$\"}" 2>/dev/null)" || true
  t1="$(date +%s%3N 2>/dev/null || echo "$t0")"
  code="${out##*$'\n'}"
  body="${out%"$code"}"
  code="${code:-000}"
  if [ "$code" = 200 ]; then
    BH_PING_OK=1
    ms="$(sed -nE 's/.*"duration_ms"[[:space:]]*:[[:space:]]*([0-9]+).*/\1/p' <<<"$body" | head -1)"
    if [[ $ms =~ ^[0-9]{1,9}$ ]]; then
      BH_PING_MS="$((10#$ms))"
    elif [[ $t0 =~ ^[0-9]+$ ]] && [[ $t1 =~ ^[0-9]+$ ]] && [ "$t1" -ge "$t0" ]; then
      BH_PING_MS=$((t1 - t0))
    else
      BH_PING_MS=0
    fi
  else
    err="$(sed -nE 's/.*"error"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' <<<"$body" | head -1 | tr -d '\000-\037\177')"
    BH_PING_ERR="HTTP $code${err:+: $err}"
  fi
}

bridge_health() { # <want_json: 0/1>
  local want_json="$1" targets=() name
  enabled_bridges
  for name in $KNOWN_BRIDGES; do
    case " $BRIDGES ${ENABLED_BRIDGES[*]-} " in
      *" $name "*) targets+=("$name") ;;
    esac
  done
  if [ "$ENABLE_WEBHOOKS" = true ] || { ! store_locked && [ -f "$SECRETS_DIR/appservices/$WEBHOOKS_REGISTRATION" ]; }; then
    targets+=(hookshot)
  fi

  local syn_ctr="" syn_running=0
  syn_ctr="$(docker ps -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" --filter "label=com.docker.compose.service=synapse" --filter status=running 2>/dev/null | head -1 || true)"
  [ -z "$syn_ctr" ] || syn_running=1

  local items="" rows=()
  local fam svc en run health restarts ctr info_line reg_path reg_ok reg enc
  local ping_ok ping_ms ping_err ms_j err_j ping_disp _r
  for name in ${targets[@]+"${targets[@]}"}; do
    fam="$(bridge_family_label "$name")"
    if [ "$name" = hookshot ]; then
      svc="hookshot"
      en=0; [ "$ENABLE_WEBHOOKS" != true ] || en=1
      reg_path="$SECRETS_DIR/appservices/$WEBHOOKS_REGISTRATION"
      enc="unsupported"
    else
      svc="bridge-$name"
      en=0; case " $BRIDGES " in *" $name "*) en=1 ;; esac
      reg_path="$SECRETS_DIR/appservices/$name.yaml"
      if [ "$name" = email ]; then enc="native"
      elif ! bridge_encryption_can "$name"; then enc="unsupported"
      else enc="$(bridge_encryption "$name")"; fi
    fi

    ctr="$(docker ps -aq --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" --filter "label=com.docker.compose.service=$svc" 2>/dev/null | head -1 || true)"
    run=0; health="stopped"; restarts=0
    if [ -n "$ctr" ]; then
      info_line="$(docker inspect --format '{{.State.Running}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}|{{.RestartCount}}' "$ctr" 2>/dev/null || true)"
      if [ -n "$info_line" ]; then
        IFS='|' read -r _r health restarts <<<"$info_line"
        if [ "$_r" = true ]; then run=1; else health="stopped"; fi
      fi
    fi

    reg_ok=0; reg=""
    if ! store_locked && [ -f "$reg_path" ] && [ ! -L "$reg_path" ]; then
      reg="$(<"$reg_path")"
      if [ -n "$(reg_field "$reg" id)" ] && [ -n "$(reg_field "$reg" as_token)" ] && [ -n "$(reg_field "$reg" hs_token)" ]; then
        reg_ok=1
      fi
    fi

    ping_ok=0; ping_ms=""; ping_err=""
    if store_locked; then
      ping_err="secrets locked"
    elif [ "$reg_ok" != 1 ]; then
      ping_err="registration missing or invalid"
    elif [ "$syn_running" != 1 ]; then
      ping_err="synapse not running"
    elif [ "$run" != 1 ]; then
      ping_err="container not running"
    else
      bridge_health_ping "$name" "$reg"
      ping_ok="$BH_PING_OK"; ping_ms="$BH_PING_MS"; ping_err="$BH_PING_ERR"
    fi

    if [ -n "$ping_ms" ]; then ms_j="$ping_ms"; else ms_j="null"; fi
    if [ -n "$ping_err" ]; then err_j="$(json_str "$ping_err")"; else err_j="null"; fi
    items+="${items:+,}"$'\n'"    {\"name\": $(json_str "$name"), \"family\": $(json_str "$fam"), \"service\": $(json_str "$svc"), \"enabled\": $(json_bool "$en"), \"running\": $(json_bool "$run"), \"health\": $(json_str "$health"), \"ping_ok\": $(json_bool "$ping_ok"), \"ping_ms\": $ms_j, \"ping_error\": $err_j, \"encryption\": $(json_str "$enc"), \"registration_ok\": $(json_bool "$reg_ok")}"

    if [ "$ping_ok" = 1 ]; then ping_disp="ok (${ping_ms}ms)"; else ping_disp="fail (${ping_err})"; fi
    rows+=("$(printf '%-12s %-13s %-8s %-10s %-4s %-12s %-8s %s' \
      "$name" "$fam" "$([ "$run" = 1 ] && echo running || echo stopped)" "$health" \
      "$([ "$reg_ok" = 1 ] && echo ok || echo bad)" "$enc" "$restarts" "$ping_disp")")
  done

  if [ "$want_json" = 1 ]; then
    json_write "$(printf '{\n  "schema": 1,\n  "bridges": [%s\n  ]\n}' "$items")"
    return 0
  fi
  if [ "${#rows[@]}" -eq 0 ]; then
    echo "No bridges or webhooks enabled."
    return 0
  fi
  printf '%-12s %-13s %-8s %-10s %-4s %-12s %-8s %s\n' "NAME" "FAMILY" "STATE" "HEALTH" "REG" "ENCRYPTION" "RESTARTS" "PING"
  local r
  for r in "${rows[@]}"; do
    printf '%s\n' "$r"
  done
}

cmd_bridge() {
  local want_json=0
  case "${1:-}" in
    list) [ $# -eq 1 ] || die "$BRIDGE_USAGE" ;;
    show) [ $# -eq 2 ] || die "$BRIDGE_USAGE"
          case " $KNOWN_BRIDGES " in *" $2 "*) ;; *) die "$BRIDGE_USAGE (a bridge is one of: $KNOWN_BRIDGES)" ;; esac ;;
    health)
          shift
          while [ $# -gt 0 ]; do
            case "$1" in
              --json) want_json=1 ;;
              *) die "$BRIDGE_USAGE" ;;
            esac
            shift
          done
          check_tools; require_init may-be-locked
          bridge_health "$want_json"
          return ;;
    double-puppet)
          case "${2:-} $#" in
            "allow 3") check_tools; require_init; bridge_double_puppet_allow "$3" ;;
            "remove 3") check_tools; require_init; parse_user "$3"
                        double_puppet_listed "$USER_ID" || double_puppet_is_excluded "$USER_ID" || double_puppet_reg_names "$USER_ID" \
                          || { info "$USER_ID is not one double puppeting is for (BRIDGE_DOUBLE_PUPPET_USERS); nothing to take out"; return 0; }
                        double_puppet_exclude "$USER_ID" removed
                        double_puppet_drop "$USER_ID" || die "$USER_ID could not be taken out of double puppeting (above)"
                        info "$USER_ID is out of double puppeting: the homeserver refuses the bridges' token for it. It stays out until 'eigenmatrix bridge double-puppet allow $USER_ID', or until it is taken out of BRIDGE_DOUBLE_PUPPET_USERS" ;;
            "rotate 2") check_tools; require_init; bridge_double_puppet_rotate 0 ;;
            "rotate 3") [ "$3" = --sign-out ] || die "$BRIDGE_USAGE"; check_tools; require_init; bridge_double_puppet_rotate 1 ;;
            *) die "$BRIDGE_USAGE" ;;
          esac
          return ;;
    *) die "$BRIDGE_USAGE" ;;
  esac
  check_tools; require_init may-be-locked
  if [ "$1" = show ]; then bridge_show "$2"; return; fi
  local name running=""
  enabled_bridges
  for name in ${ENABLED_BRIDGES[@]+"${ENABLED_BRIDGES[@]}"}; do running+="$name "; done
  # (Their folders are in the secrets folder, which is not open.)
  ! store_locked || running="(not known: the secrets are locked, and no bridge can start)"
  echo "Running:   $running"
  echo "Switched on: $BRIDGES"
  echo "Available: $KNOWN_BRIDGES"
  [ -n "$BRIDGES" ] || return 0
  echo
  echo "Who may use them (from the settings; 'eigenmatrix bridge show <name>' for more):"
  for name in $BRIDGES; do
    printf '  %-10s users: %s; admins: %s; double puppeting: %s; encryption: %s\n' "$name" "$(bridge_users_words "$name")" "$(bridge_admins_words "$name")" "$(bridge_double_puppet_words "$name")" "$(bridge_encryption_words "$name")"
  done
}

# 'bridge double-puppet allow <ID>': the account off the exclusion record
# (double_puppet_drop put it there when it was locked or deactivated). With
# the homeserver running it is checked first, as 'up' checks the accounts
# double puppeting is for; one it may not be for stays on the record. If
# BRIDGE_DOUBLE_PUPPET_USERS names it, 'up' loads it at once (the homeserver
# restarts).
bridge_double_puppet_allow() { # <ID>
  local out
  parse_user "$1"
  double_puppet_is_excluded "$USER_ID" || { info "$USER_ID is not on double puppeting's exclusion record ($(double_puppet_excluded_file)); nothing was changed"; return 0; }
  if double_puppet_listed "$USER_ID" && stack_running && homeserver_ready 5; then
    admin_token
    out="$(double_puppet_states "$ADMIN_TOKEN" "$USER_ID")"
    case "$out" in
      error$'\t'*) die "could not check $USER_ID with the homeserver (${out#error$'\t'}); nothing was changed" ;;
      *$'\t'bad$'\t'*) die "$USER_ID stays out of double puppeting: ${out##*$'\t'}. Nothing was changed" ;;
    esac
  fi
  double_puppet_unexclude "$USER_ID"
  info "$USER_ID is off double puppeting's exclusion record"
  if ! double_puppet_listed "$USER_ID"; then
    info "BRIDGE_DOUBLE_PUPPET_USERS does not name it (or BRIDGE_DOUBLE_PUPPET is not true): nothing else changes"
  elif stack_running; then
    info "loading it into double puppeting's registration with 'eigenmatrix up' (the homeserver restarts)"
    cmd_up
  else
    info "the next 'eigenmatrix up' loads it into double puppeting's registration"
  fi
}

# 'bridge double-puppet rotate [--sign-out]': a new token for double
# puppeting. Its two files go, and 'up' makes new ones, writes the
# registration and the bridges' configs with them and starts again the
# homeserver and the bridges that hold it. The old token is refused from
# then on; sessions an account got with it (with Synapse's own sign-in, a
# login as an application service makes an ordinary session) are not:
# --sign-out ends every session of each listed account afterwards ('user
# sign-out'); without it, it says to.
bridge_double_puppet_rotate() { # <sign out: 0/1>
  local u out tok up_rc=0 sign_rc=0 rc
  [ "$BRIDGE_DOUBLE_PUPPET" = true ] || die "double puppeting is not on (BRIDGE_DOUBLE_PUPPET is not true): its token is used by nothing. Nothing was changed"
  rm -f -- "$(secret_file DOUBLE_PUPPET_AS_TOKEN)" "$(secret_file DOUBLE_PUPPET_HS_TOKEN)" || die "could not remove double puppeting's token from $SECRETS_DIR"
  DOUBLE_PUPPET_AS_TOKEN=""; DOUBLE_PUPPET_HS_TOKEN=""
  info "double puppeting's token removed; 'eigenmatrix up' makes a new one, and starts again the homeserver and the bridges that hold it"
  set +e
  ( set -e; cmd_up; ready_exit ); up_rc=$?
  set -e
  if [ "$1" = 1 ]; then
    # Run the sign-out loop even when 'up' exited non-zero (e.g. a listed
    # account refused by double_puppet_report), and keep going past any
    # account that fails to sign out so the rest still have their sessions
    # ended.
    load_secrets
    set +e
    tok="$(set -e; admin_token >&2; printf '%s' "$ADMIN_TOKEN")"; rc=$?
    set -e
    if [ "$rc" != 0 ] || [ -z "$tok" ]; then
      echo "error: could not sign out the listed accounts (no admin credential)" >&2
      sign_rc=1
    else
      while IFS= read -r u; do
        rc=0
        out="$(api_input "$tok" | users_api info "$u")" || rc=$?
        if [ "$rc" != 0 ]; then
          echo "error: could not check $u to sign it out: $(api_err_text "$out")" >&2
          sign_rc=1; continue
        fi
        [ "$out" != missing ] || continue
        rc=0
        out="$(api_input "$tok" | users_api sign-out "$u")" || rc=$?
        case "$rc:$out" in
          0:ok$'\t'*) info "$u: ${out#*$'\t'} session(s) ended" ;;
          *) echo "error: could not sign out $u: $(api_err_text "$out")" >&2; sign_rc=1 ;;
        esac
      done < <(double_puppet_users)
    fi
  else
    info "sessions the old token may have made for a listed account are not ended by this: run it with --sign-out, or 'eigenmatrix user sign-out <name>' for each of BRIDGE_DOUBLE_PUPPET_USERS"
  fi
  if [ "$sign_rc" != 0 ]; then exit 1
  elif [ "$up_rc" != 0 ]; then exit "$up_rc"; fi
}

# Who may use a bridge, admins and double puppeting, in words (bridge
# list, bridge show), from the settings.
bridge_users_words() { # <name>
  local u
  case "$(bridge_framework "$1")" in
    imessage) echo "${BRIDGE_IMESSAGE_USER:-(none set)} only (BRIDGE_IMESSAGE_USER)"; return 0 ;;
    irc) echo "managed in @heisenbridge:$MATRIX_SERVER_NAME"; return 0 ;;
    email) echo "managed in Matrix (!pm users on @postmoogle:$MATRIX_SERVER_NAME)"; return 0 ;;
  esac
  u="$(bridge_setting "$1" USERS)"
  if [ "$u" = all ]; then echo "every account on $MATRIX_SERVER_NAME"; else list_items "$u" | paste -sd ' ' -; fi
}
bridge_admins_words() { # <name>
  local a
  case "$(bridge_framework "$1")" in
    imessage) echo "none (the bridge serves one account)"; return 0 ;;
    irc) a="$(bridge_irc_owner)"; echo "${a:-first local user to DM @heisenbridge:$MATRIX_SERVER_NAME}"; return 0 ;;
  esac
  a="$(bridge_admins "$1")"
  if [ "$a" = none ]; then echo none; return 0; fi
  printf '%s%s\n' "$(list_items "$a" | paste -sd ' ' -)" "$([ -n "$(bridge_setting "$1" ADMINS)" ] || echo " (BRIDGE_ADMIN)")"
}
bridge_double_puppet_words() { # <name>
  if ! double_puppet_can "$1"; then echo "not possible with this bridge"
  elif [ "$BRIDGE_DOUBLE_PUPPET" != true ]; then echo off
  elif [ -z "$(double_puppet_users)" ]; then echo "on, for nobody (BRIDGE_DOUBLE_PUPPET_USERS is empty)"
  else echo "on, for $(double_puppet_users | paste -sd ' ' -)"; fi
}
bridge_encryption_words() { # <name>
  if [ "$(bridge_framework "$1")" = email ]; then echo "native (built-in bot E2EE)"; return 0; fi
  if ! bridge_encryption_can "$1"; then echo "not supported by this bridge"; return 0; fi
  local m src=""
  m="$(bridge_encryption "$1")"
  [ -n "$(bridge_setting "$1" ENCRYPTION)" ] || [ "$m" = off ] || src=" (BRIDGE_ENCRYPTION)"
  case "$m" in
    off) echo off ;;
    on) echo "on (new rooms encrypted, msc4190)$src" ;;
    required) echo "required (new rooms encrypted, unencrypted dropped, msc4190)$src" ;;
  esac
}

# 'bridge show <name>': its settings, and what its config.yaml holds now
# (read, never changed: in a container of its image without a network,
# from standard input; no token is shown, only whether there is one).
bridge_show() { # <name>
  local name="$1" fw h text out k v perms="" rel="custom/bridges/$1.yaml"
  fw="$(bridge_framework "$name")"
  echo "Bridge $name ($(case " $BRIDGES " in *" $name "*) echo switched on ;; *) echo "switched off: BRIDGE_${name^^} is not true" ;; esac))"
  echo "  From the settings:"
  echo "    users:            $(bridge_users_words "$name")"
  echo "    admins:           $(bridge_admins_words "$name")"
  if [ "$fw" = discord ]; then
    echo "    relay mode:       through Discord webhooks, which a user of the bridge allowed to manage them on Discord sets up (no switch)"
  else
    echo "    relay mode:       $([ "$(bridge_setting "$name" RELAY)" = true ] && echo "may be switched on in a room by a bridge admin" || echo off)"
  fi
  h="$(bridge_history "$name")"
  echo "    history:          $(case "$h" in none) echo "none: a new room starts empty" ;; recent) echo "recent: the bridge's own amount for a new room" ;; *) echo "up to $h messages for a new room" ;; esac)"
  echo "    double puppeting: $(bridge_double_puppet_words "$name")"
  echo "    encryption:       $(bridge_encryption_words "$name")"
  if [ "$fw" = irc ]; then
    echo "    port / identd:    $BRIDGE_IRC_PORT (identd: $BRIDGE_IRC_IDENTD)"
    return 0
  fi
  if [ "$fw" = email ]; then
    echo "    mail domain:      $(bridge_email_domain)"
    echo "    smtp port:        $BRIDGE_EMAIL_SMTP_PORT (max size: ${BRIDGE_EMAIL_MAX_SIZE} MB)"
    echo "    outbound relay:   ${BRIDGE_EMAIL_RELAY_HOST:+${BRIDGE_EMAIL_RELAY_HOST}:$BRIDGE_EMAIL_RELAY_PORT}${BRIDGE_EMAIL_RELAY_HOST:-direct MX delivery}"
    return 0
  fi
  echo "  In its config.yaml now:"
  if store_locked; then
    echo "    (not known: the secrets are locked; $(store_locked_message))"
  elif ! SVC_SOFT=1 svc_read "$(bridge_dir "$name")/config.yaml" text 2>/dev/null; then
    echo "    (none yet: 'eigenmatrix up' builds it once the bridge is switched on)"
  elif [ "$fw" = steam ]; then
    echo "    rendered by eigenmatrix (mautrix bridgev2 + SteamKit on port $STEAM_PORT)"
  else
    case "$fw" in
      newer) out='{"perm": [(.bridge.permissions // {}) | to_entries | .[] | .key + " " + .value], "relay": .bridge.relay.enabled, "history": .backfill.enabled, "messages": .backfill.max_initial_messages, "dp": ((.double_puppet.secrets // {}) | length), "encryption": .encryption.allow, "encrypted": .encryption.default, "require": .encryption.require, "msc4190": .encryption.msc4190}' ;;
      discord) out='{"perm": [(.bridge.permissions // {}) | to_entries | .[] | .key + " " + .value], "history": (.bridge.backfill.forward_limits.initial.dm > 0), "messages": .bridge.backfill.forward_limits.initial.dm, "dp": ((.bridge.login_shared_secret_map // {}) | length), "encryption": .bridge.encryption.allow, "encrypted": .bridge.encryption.default, "require": .bridge.encryption.require, "msc4190": .bridge.encryption.msc4190}' ;;
      imessage) out='{"perm": [.bridge.user + " user"], "relay": .bridge.relay.enabled, "history": .bridge.backfill.enable, "messages": .bridge.backfill.initial_limit, "dp": 0, "encryption": .bridge.encryption.allow, "encrypted": .bridge.encryption.default, "require": .bridge.encryption.require, "msc4190": false}' ;;
    esac
    out="$(printf '%s\n' "$text" | oneoff "$(bridge_image "$name")" -i --network none --entrypoint yq -- -o=props e "$out" - 2>/dev/null)" \
      || die "could not read $(bridge_dir "$name")/config.yaml with the image of bridge '$name'"
    declare -A got=()
    while IFS= read -r k; do
      v="${k#* = }"; k="${k%% = *}"
      case "$k" in perm.*) perms+="${perms:+, }$v" ;; *) got[$k]="$v" ;; esac
    done <<<"$out"
    echo "    permissions:      ${perms:-none}"
    [ "$fw" = discord ] || echo "    relay mode:       $([ "${got[relay]-}" = true ] && echo allowed || echo off)"
    echo "    history:          $([ "${got[history]-}" = true ] && echo "on, up to ${got[messages]-?} messages for a new room" || echo off)"
    echo "    double puppeting: $([ "${got[dp]-0}" != 0 ] && echo "a token for $MATRIX_SERVER_NAME" || echo none)"
    echo "    encryption:       $([ "${got[encryption]-}" = true ] && echo "allowed$([ "${got[encrypted]-}" != true ] || echo ", new rooms encrypted")$([ "${got[require]-}" != true ] || echo ", required")$([ "${got[msc4190]-}" != true ] || echo ", msc4190")" || echo off)"
  fi
  custom_tree >/dev/null 2>&1 || true
  custom_state "bridge:$name"
  case "$CS_STATE" in
    none) echo "  Custom file: none ($rel)" ;;
    applied) echo "  Custom file: $rel, in effect" ;;
    changed) echo "  Custom file: $rel, changed since its config was built: 'eigenmatrix up' applies it" ;;
    removed) echo "  Custom file: $rel is gone since its config was built: 'eigenmatrix up' takes it out" ;;
  esac
}

