# shellcheck shell=bash
# ---------------------------------------------------------------- render ----

yaml_bool() { [ "$1" = true ] && echo true || echo false; }

# A setting's value as a double-quoted string, quotes included, for the YAML
# and JSON files eigenmatrix writes: whatever the value holds, the file reads
# back as that value. In YAML a line break becomes a space (no setting is
# more than one line); in JSON it stays a line break.
yaml_str() {
  local LC_ALL=C s="${1//\\/\\\\}" out="" c i
  s="${s//\"/\\\"}"; s="${s//$'\n'/ }"
  if [[ $s == *[[:cntrl:]]* ]]; then
    for ((i = 0; i < ${#s}; i++)); do
      c="${s:i:1}"
      case "$c" in [[:cntrl:]]) printf -v c '\\x%02x' "'$c" ;; esac
      out+="$c"
    done
    s="$out"
  fi
  printf '"%s"' "$s"
}
# A setting's value as a TOML basic string, quotes included: backslash and
# double quote escaped, control characters stripped.
toml_str() {
  local LC_ALL=C s="${1//\\/\\\\}" out="" c i
  s="${s//\"/\\\"}"
  if [[ $s == *[[:cntrl:]]* ]]; then
    for ((i = 0; i < ${#s}; i++)); do
      c="${s:i:1}"
      case "$c" in [[:cntrl:]]) continue ;; esac
      out+="$c"
    done
    s="$out"
  fi
  printf '"%s"' "$s"
}
# The JSON string of <text>, quotes included: a backslash and a quote
# escaped, every control character as \n, \t, \r or \u00XX, and every byte
# that is not part of valid UTF-8 (a broken sequence, an overlong form, a
# surrogate, past U+10FFFF) as \ufffd, so that whatever the text holds, the
# result is valid JSON. (Used for the configuration files eigenmatrix
# writes and for the --json documents; the bytes are looked at one by one,
# in awk, only when the text holds a control character or a byte above 127.)
json_str() {
  local LC_ALL=C s="${1//\\/\\\\}"
  s="${s//\"/\\\"}"
  if [[ $s == *[[:cntrl:]$'\x80'-$'\xff']* ]]; then
    s="$(printf '%s.' "$s" | LC_ALL=C awk "$JSON_STR_AWK")"; s="${s%.}"
  fi
  printf '"%s"' "$s"
}
# json_str's byte work, one pass (LC_ALL=C: a character is a byte): each
# line as it is but for the control characters and the bytes that are not
# valid UTF-8; the line breaks between them as \n.
JSON_STR_AWK='
BEGIN { for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i }
function esc(s,   n, i, b, c, need, lo, hi, b1, b2, b3) {
  n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1); b = ord[c]
    if (b < 128) {
      if (c == "\t") printf "\\t"; else if (c == "\r") printf "\\r"
      else if (b < 32 || b == 127) printf "\\u%04x", b
      else printf "%s", c
      continue
    }
    need = 0; lo = 128; hi = 191
    if (b >= 194 && b <= 223) need = 1
    else if (b >= 224 && b <= 239) { need = 2; if (b == 224) lo = 160; if (b == 237) hi = 159 }
    else if (b >= 240 && b <= 244) { need = 3; if (b == 240) lo = 144; if (b == 244) hi = 143 }
    if (need > 0 && i + need <= n) {
      b1 = ord[substr(s, i + 1, 1)]; b2 = (need >= 2) ? ord[substr(s, i + 2, 1)] : 128; b3 = (need >= 3) ? ord[substr(s, i + 3, 1)] : 128
      if (b1 >= lo && b1 <= hi && b2 >= 128 && b2 <= 191 && b3 >= 128 && b3 <= 191) { printf "%s", substr(s, i, need + 1); i += need; continue }
    }
    printf "\\ufffd"
  }
}
NR > 1 { printf "\\n" }
{ esc($0) }'
# The same for compose.yaml, where Docker Compose reads $NAME and ${NAME} as
# its variables and $$ as one '$'.
compose_str() { local d='$'; yaml_str "${1//$d/$d$d}"; }
# A folder or file of this host mounted into a service, as an entry of its
# 'volumes:' list. The long form: Compose reads the short one, <path>:<target>,
# for variables before it splits it, so a path holding '${' would lose its
# target. Never made by Docker (create_host_path: false): a missing source (a
# disk not mounted, a file not written) stops the container instead of
# handing it an empty folder, which Docker would make in its place, on the
# disk under the mount point, also when it starts the container again after
# a reboot.
compose_bind() { # <path> <target> [ro]
  printf '      - type: bind\n        source: %s\n        target: %s\n' "$(compose_str "$1")" "$2"
  [ -z "${3:-}" ] || printf '        read_only: true\n'
  printf '        bind:\n          create_host_path: false\n'
  compose_bind_label
}
# The SELinux label of a bind (BIND_SELINUX_LABEL=shared): a line of its
# 'bind:' section, or nothing.
compose_bind_label() { [ "$BIND_SELINUX_LABEL" != shared ] || printf '          selinux: z\n'; }
# The same, as the end of the line before it (in a here-document).
compose_bind_label_line() { [ "$BIND_SELINUX_LABEL" != shared ] || printf '\n          selinux: z'; }

# Generated files are replaced, never rewritten in place: the new content goes
# to a temporary file, which is renamed over the old one. A service that reads
# the file at any moment (at its start, or the lookup files on every request)
# sees the old or the new content, never a part, and a file that comes out
# the same, with the same mode and owner, is not touched at all. The mode and
# owner come from PERMISSIONS. The temporary file is made in DATA_DIR itself
# (or in SECRETS_DIR, for a file there: the same file system), where only
# eigenmatrix's user can reach it, never in a folder a service can write to (a
# link put there in its place would be followed). The secrets folder is such
# a folder of eigenmatrix's own: the services only get read-only mounts of
# single files in it.
#
# Inside a service's folder the service's user does the same there (svc_io
# write): the new file is made next to the old one, as a new file, so a link
# put in its place is never written through, and the old one is replaced by
# rename. One that is a link, a folder or another user's is refused.
# Shadow-directory state for 'config plan' and 'up --plan'. When PLAN_SHADOW
# is set, every rendered write, mkdir and removal goes into PLAN_SHADOW/data
# and PLAN_SHADOW/secrets instead of live DATA_DIR and SECRETS_DIR, and reads
# consult PLAN_SHADOW (and PLAN_REMOVED) before live files.
PLAN_SHADOW=""
PLAN_SHADOW_PID=""
PLAN_BRIDGES_SET=0
declare -A PLAN_REMOVED=()
declare -A PLAN_NEW_SECRETS=()    # <service>: space-separated secret names
declare -A PLAN_IMAGE_LOOKUPS=()  # <lock key>: <repo>:<tag>
PLAN_SHADOW_SECRETS=()            # ephemeral placeholder secret values

plan_target() { # <live path> -> shadow path
  if [ -z "$PLAN_SHADOW" ]; then echo "$1"; return 0; fi
  case "$1" in
    "$SECRETS_DIR")   echo "$PLAN_SHADOW/secrets" ;;
    "$SECRETS_DIR"/*) echo "$PLAN_SHADOW/secrets/${1#"$SECRETS_DIR"/}" ;;
    "$DATA_DIR")      echo "$PLAN_SHADOW/data" ;;
    "$DATA_DIR"/*)    echo "$PLAN_SHADOW/data/${1#"$DATA_DIR"/}" ;;
    *)                echo "$1" ;;
  esac
}

plan_src() { # <live path> -> path to read from (1 if removed or missing)
  if [ -z "$PLAN_SHADOW" ]; then [ -e "$1" ] && { echo "$1"; return 0; } || return 1; fi
  [ -z "${PLAN_REMOVED[$1]:-}" ] || return 1
  local t; t="$(plan_target "$1")"
  if [ -e "$t" ]; then echo "$t"; return 0; fi
  if [ -e "$1" ]; then echo "$1"; return 0; fi
  return 1
}

plan_assert_shadow() { # <resolved path> <orig path>
  case "$1" in
    "$PLAN_SHADOW"/*) return 0 ;;
    *) die "internal error: shadow path $2 resolved outside PLAN_SHADOW ($1)" ;;
  esac
}

plan_shadow_create() {
  local d=""
  if [ -d /dev/shm ] && [ -w /dev/shm ]; then
    d="$(mktemp -d /dev/shm/eigenmatrix-plan.XXXXXX)" || die "could not create temporary shadow directory in /dev/shm"
  elif [ -d /run ] && [ -w /run ]; then
    d="$(mktemp -d /run/eigenmatrix-plan.XXXXXX)" || die "could not create temporary shadow directory in /run"
  elif store_on; then
    die "secrets are kept encrypted, and neither /dev/shm nor /run is writable for an in-memory shadow directory; refusing to write secrets to persistent disk"
  else
    d="$(mktemp -d -t eigenmatrix-plan.XXXXXX)" || die "could not create temporary shadow directory"
  fi
  chmod 700 "$d"
  PLAN_SHADOW="$d"
}

plan_rm() { # <path>...
  if [ -z "$PLAN_SHADOW" ]; then rm -f -- "$@"; return 0; fi
  local p st
  for p in "$@"; do
    st="$(plan_target "$p")"
    plan_assert_shadow "$st" "$p"
    PLAN_REMOVED[$p]=1
    rm -f -- "$st"
  done
}

plan_cleanup() {
  local rc=$?
  RESOLVE_DRY=0
  if [ -n "$PLAN_SHADOW" ] && [ "$PLAN_SHADOW_PID" = "$BASHPID" ]; then
    rm -rf -- "$PLAN_SHADOW" 2>/dev/null || true
    PLAN_SHADOW=""
  fi
  if [ "$JSON_OUT" = 1 ]; then
    json_exit "$rc"
  fi
}

write_file() { # <file>; the content on standard input
  perm_row "$1" f || die "internal error: $1 has no row in PERMISSIONS"
  if [ -n "$PLAN_SHADOW" ]; then
    local st; st="$(plan_target "$1")"
    plan_assert_shadow "$st" "$1"
    mkdir -p "$(dirname "$st")" || die "could not create shadow folder for $1"
    cat > "$st" || die "could not write shadow file for $1"
    chmod 600 "$st"
    unset 'PLAN_REMOVED[$1]' 2>/dev/null || true
    return 0
  fi
  if svc_split "$1"; then svc_io write "$1" "$PERM_MODE" || die "cannot write $1: its folder is missing"; return 0; fi
  local tmp have base="$DATA_DIR" content
  case "$1" in "$SECRETS_DIR"/*) base="$SECRETS_DIR" ;; esac
  [ "$MEDIA_SEPARATE" = 0 ] || case "$1" in "$MEDIA_DIR"/*) base="$MEDIA_DIR" ;; esac
  # Compared before anything is written: a file that stays the same costs
  # no space (the folder in memory may be full: see write_failed).
  content="$(cat; echo .)"; content="${content%.}"
  if [ -f "$1" ] && [ ! -L "$1" ] && printf '%s' "$content" | cmp -s - "$1"; then
    have="$(stat -c '%a %u:%g' "$1")"
    if [ "$have" = "$PERM_MODE $PERM_OWNER" ] || { ! perm_can_chown && [ "${have%% *}" = "$PERM_MODE" ]; }; then
      return 0
    fi
  fi
  tmp="$(mktemp "$base/.eigenmatrix-new.XXXXXX")" || write_failed "$1" ""
  printf '%s' "$content" > "$tmp" || write_failed "$1" "$tmp"
  chmod "$PERM_MODE" "$tmp"
  ! perm_can_chown || chown "$PERM_OWNER" "$tmp"
  mv -f "$tmp" "$1" || write_failed "$1" "$tmp"
}
# A file that could not be written: its temporary file removed, and, in the
# folder in memory (16 MB, which the bridges share with every other secret),
# which bridge's folder takes the most of it.
write_failed() { # <file> <temporary file>
  [ -z "$2" ] || rm -f -- "$2"
  local why="" top
  case "$1" in "$SECRETS_RUNTIME"/*)
    if [ "$(df --output=avail "$SECRETS_RUNTIME" 2>/dev/null | tail -n 1 | tr -d ' ')" -lt 64 ] 2>/dev/null; then
      top="$(du -s "$SECRETS_RUNTIME"/bridges/*/ 2>/dev/null | sort -rn | head -n 1)"
      why=": the folder in memory $SECRETS_RUNTIME is full${top:+; the most of it is in ${top#*[[:space:]]} (${top%%[[:space:]]*} KB), which that bridge wrote: remove what does not belong there}"
    fi ;;
  esac
  die "could not write $1$why; nothing else was changed"
}
# <from> <to>: a copy, the same way. A <from> in a service's folder is read as
# svc_read does: a link or another user's file there is refused.
install_file() {
  local content SVC_ROOT SVC_SUB SVC_NAME
  if ! svc_split "$1"; then write_file "$2" < "$1"; return; fi
  svc_read "$1" content || die "$1 is missing"
  printf '%s' "$content" | write_file "$2"
}

# A service reads its files when it starts, so it must be started again when
# one of them changes, and only then. Each service's compose entry carries a
# label 'eigenmatrix.config' with files_digest over exactly the files it reads
# at start; 'compose up' recreates a container whose label changed and leaves
# every other one running. (A single-file bind mount needs this too: write_file
# replaces a file by rename, and a running container keeps seeing the old file
# until it starts again.) The digest covers each file's name and content, in
# the order given; a missing file counts too. A file in a service's folder is
# read as svc_io does, and one it refuses ends eigenmatrix: call this as
# 'x="$(files_digest ...)" || exit', never inside a here-document. A file in
# SECRETS_DIR is hashed together with DIGEST_KEY, a generated secret, so that
# the label, which 'docker inspect' shows, tells nothing about the secret
# (even a weak password of your own, DB_ADMIN_PASSWORD say, could otherwise be
# guessed from its hash).
files_digest() { # <file>...
  local f lines="" moved="" sf
  for f in "$@"; do
    if [ -n "$PLAN_SHADOW" ]; then
      if svc_split "$f"; then
        if [ -n "${PLAN_REMOVED[$f]:-}" ]; then
          lines+="${f#"$DATA_DIR"/} missing"$'\n'
        elif sf="$(plan_target "$f")" && [ -f "$sf" ]; then
          lines+="${f#"$DATA_DIR"/} $(sha256sum < "$sf" | cut -c1-64)"$'\n'
        else
          svc_io sum "$f" || SVC_OUT=missing
          lines+="${f#"$DATA_DIR"/} ${SVC_OUT%$'\n'}"$'\n'
        fi
      elif [ "${f#"$SECRETS_DIR"/}" != "$f" ]; then
        moved="secrets-folder $SECRETS_DIR"$'\n'
        if [ -n "${PLAN_REMOVED[$f]:-}" ]; then
          lines+="@secrets/${f#"$SECRETS_DIR"/} missing"$'\n'
        elif sf="$(plan_target "$f")" && [ -f "$sf" ]; then
          [ -n "$DIGEST_KEY" ] || die "internal error: no DIGEST_KEY for the digest of $f"
          lines+="@secrets/${f#"$SECRETS_DIR"/} $({ printf '%s\n' "$DIGEST_KEY"; cat "$sf"; } | sha256sum | cut -c1-64)"$'\n'
        elif [ -f "$f" ]; then
          [ -n "$DIGEST_KEY" ] || die "internal error: no DIGEST_KEY for the digest of $f"
          lines+="@secrets/${f#"$SECRETS_DIR"/} $({ printf '%s\n' "$DIGEST_KEY"; cat "$f"; } | sha256sum | cut -c1-64)"$'\n'
        else
          lines+="@secrets/${f#"$SECRETS_DIR"/} missing"$'\n'
        fi
      else
        if [ -n "${PLAN_REMOVED[$f]:-}" ]; then
          lines+="${f#"$DATA_DIR"/} missing"$'\n'
        elif sf="$(plan_target "$f")" && [ -f "$sf" ]; then
          lines+="${f#"$DATA_DIR"/} $(sha256sum < "$sf" | cut -c1-64)"$'\n'
        elif [ -f "$f" ]; then
          lines+="${f#"$DATA_DIR"/} $(sha256sum < "$f" | cut -c1-64)"$'\n'
        else
          lines+="${f#"$DATA_DIR"/} missing"$'\n'
        fi
      fi
      continue
    fi
    if svc_split "$f"; then
      svc_io sum "$f" || SVC_OUT=missing
      lines+="${f#"$DATA_DIR"/} ${SVC_OUT%$'\n'}"$'\n'
    elif [ "${f#"$SECRETS_DIR"/}" != "$f" ]; then
      # Where the secrets folder is: a service whose secrets are mounted from
      # another place now (SECRETS_DIR changed, or the secrets kept encrypted,
      # in memory, or back) must be made again, and compose does not do that
      # for a secret's new path by itself, whether the stack runs, is stopped
      # or was taken down.
      moved="secrets-folder $SECRETS_DIR"$'\n'
      if [ -f "$f" ]; then
        [ -n "$DIGEST_KEY" ] || die "internal error: no DIGEST_KEY for the digest of $f"
        lines+="@secrets/${f#"$SECRETS_DIR"/} $({ printf '%s\n' "$DIGEST_KEY"; cat "$f"; } | sha256sum | cut -c1-64)"$'\n'
      else
        lines+="@secrets/${f#"$SECRETS_DIR"/} missing"$'\n'
      fi
    elif [ -f "$f" ]; then
      lines+="${f#"$DATA_DIR"/} $(sha256sum < "$f" | cut -c1-64)"$'\n'
    else
      lines+="${f#"$DATA_DIR"/} missing"$'\n'
    fi
  done
  printf '%s' "$lines$moved" | sha256sum | cut -c1-16
}

# The registrations Synapse loads: every file in SECRETS_DIR/appservices, in
# a fixed order. homeserver.yaml lists exactly these (render_synapse), and the
# homeserver's label covers exactly these (synapse_files). The folder is
# eigenmatrix's own, read as root.
synapse_registrations() {
  local f b
  if [ -n "$PLAN_SHADOW" ]; then
    {
      for f in "$SECRETS_DIR"/appservices/*.yaml; do
        [ ! -e "$f" ] || [ -n "${PLAN_REMOVED[$f]:-}" ] || echo "$f"
      done
      for f in "$PLAN_SHADOW/secrets"/appservices/*.yaml; do
        [ ! -e "$f" ] || { b="${f##*/}"; [ -n "${PLAN_REMOVED[$SECRETS_DIR/appservices/$b]:-}" ] || echo "$SECRETS_DIR/appservices/$b"; }
      done
    } | LC_ALL=C sort -u
    return 0
  fi
  for f in "$SECRETS_DIR"/appservices/*.yaml; do [ ! -e "$f" ] || echo "$f"; done | LC_ALL=C sort
}

# The name a secret file has in /run/secrets inside the containers that mount
# it; a registration's is appservice-<its file name without .yaml>.
reg_secret_name() { local b="${1##*/}"; echo "appservice-${b%.yaml}"; } # <registration file>

# The secrets Synapse reads, one "<name in /run/secrets> <file>" line each:
# its signing key, its own secrets, the database password, the TURN secret if
# calls go through a relay, and every registration.
synapse_secrets() {
  local f
  echo "signing_key $SECRETS_DIR/signing.key"
  echo "registration_shared_secret $(secret_file REGISTRATION_SHARED_SECRET)"
  echo "macaroon_secret_key $(secret_file MACAROON_SECRET_KEY)"
  echo "form_secret $(secret_file FORM_SECRET)"
  echo "synapse_pgpass $SECRETS_DIR/synapse.pgpass"
  [ -z "$TURN_URIS" ] || echo "turn_shared_secret $SECRETS_DIR/turn_shared_secret"
  [ "$AUTH" != mas ] || echo "mas_shared_secret $(secret_file MAS_SHARED_SECRET)"
  [ "$AUTH" = mas ] || ! oidc_secret_needed || echo "oidc_client_secret $(secret_file OIDC_CLIENT_SECRET)"
  ! synapse_sends_email || echo "synapse_email $SECRETS_DIR/synapse_email.yaml"
  if synapse_workers_enabled; then
    echo "worker_replication_secret $(secret_file SYNAPSE_WORKER_SECRET)"
    if redis_managed; then
      echo "valkey_password $(secret_file VALKEY_PASSWORD)"
    elif redis_external; then
      ! redis_password_present || echo "redis_password $(secret_file REDIS_PASSWORD)"
      [ -z "$REDIS_TLS_CLIENT_CERT" ] || echo "redis_client.key $(secret_file REDIS_TLS_CLIENT_KEY)"
    fi
  fi
  while IFS= read -r f; do echo "$(reg_secret_name "$f") $f"; done < <(synapse_registrations)
}

# Every file Synapse reads when it starts: homeserver.yaml, the files it names
# (the log config and the secrets above), the authorities of EXTRA_CA_FILE,
# and nothing else (the media store is data, read while it runs).
SYNAPSE_LOG_CONFIG=log.config
synapse_files() {
  local name f
  echo "$DATA_DIR/synapse/homeserver.yaml"
  echo "$DATA_DIR/synapse/$SYNAPSE_LOG_CONFIG"
  while read -r name f; do echo "$f"; done < <(synapse_secrets)
  [ -z "$EXTRA_CA_FILE" ] || extra_ca_bundle synapse
  ! db_ssl_ca_staged || extra_ca_bundle database
  ! redis_tls_ca_staged || extra_ca_bundle redis_ca
  ! redis_tls_client_cert_staged || extra_ca_bundle redis_client
  ! synapse_log_filter_on || synapse_log_filter_file
}
# (homeserver.yaml and log.config are in Synapse's folder: files_digest reads
# them as svc_io does, and a refusal ends eigenmatrix.)
synapse_digest() {
  local files; mapfile -t files < <(synapse_files)
  files_digest "${files[@]}"
}

# A service's 'secrets:' entry in compose.yaml: the files it gets in
# /run/secrets, as "<name> <file>" lines on standard input. Each is also
# noted for the top-level 'secrets:' section (compose_secrets_section).
declare -A COMPOSE_SECRETS=()
service_secrets() {
  local name f first=1
  while read -r name f; do
    [ -n "$name" ] || continue
    if [ "$first" = 1 ]; then echo "    secrets:"; first=0; fi
    echo "      - $name"
    COMPOSE_SECRETS[$name]="$f"
  done
}
compose_secrets_section() {
  [ ${#COMPOSE_SECRETS[@]} -gt 0 ] || return 0
  local name
  echo
  echo "# The secret files each service gets, read-only, in /run/secrets (bind"
  echo "# mounts of files in the secrets folder; see docs/security.md)."
  echo "secrets:"
  while IFS= read -r name; do
    echo "  $name:"
    echo "    file: $(compose_str "${COMPOSE_SECRETS[$name]}")"
  done < <(printf '%s\n' "${!COMPOSE_SECRETS[@]}" | LC_ALL=C sort)
}

# ---------------------------------------------------------- custom files ----
#
# custom/ next to the config file holds your own additions to what
# eigenmatrix generates (docs/customizing.md): custom/synapse.yaml for the
# homeserver, custom/element.json for the web client,
# custom/bridges/<name>.yaml for a bridge (bridge_build). Such a file is
# merged into the generated configuration: a
# mapping into a mapping key by key, anything else (a list, a value, null)
# in place of what is there; its top-level 'eigenmatrix_remove:' lists keys
# of the generated file to leave out. A key eigenmatrix sets itself is
# refused, naming the setting that sets it where there is one; so is a key
# that would hold a secret. The result is checked by Synapse's own parser in
# a container of its image without a network, with the secrets it names
# mounted, before anything is written; refused, nothing changes.
#
# The work is done by custom_merge_py there, with the YAML reader Synapse
# uses. Its input is on standard input, each part as calls_namespace_py's
# (calls_namespace_item): 'base' (the generated file), 'custom' (the custom
# file) and 'table' (custom_synapse_table). It prints a line 'error <text>'
# or 'warn <text>' for each finding, then, if there is no error, a line
# 'result' and the merged file. No finding holds a value from either file
# (Synapse's own message about the result may quote one of the custom
# file's; secret_values are taken out of it all the same).
custom_merge_py() {
  cat <<'PY'
import sys, re, copy, json, fnmatch, difflib, glob, ast, os, subprocess, math, ipaddress
import yaml

mode, shown, validate = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
data = sys.stdin.buffer.read()
items, pos = {}, 0
while pos < len(data):
    nl = data.index(b"\n", pos)
    a, b = (int(n) for n in data[pos:nl].split())
    pos = nl + 1
    items[data[pos:pos + a].decode()] = data[pos + a:pos + a + b]
    pos += a + b

errors, warns = [], []
# Anything this script did not foresee is said in one line, never as Python's
# traceback.
def unforeseen(kind, value, tb):
    print("error %s: eigenmatrix could not read or merge it (%s); please report this" % (shown, kind.__name__))
    sys.stdout.flush()
    os._exit(0)
sys.excepthook = unforeseen
def say(lst, line, text):
    lst.append(" ".join(("%s line %d: %s" % (shown, line, text) if line else "%s: %s" % (shown, text)).split()))
# A warning, and its record (printed as 'mark <text>', which the caller keeps
# with the result for doctor): the same words, or <record> where the
# warning quotes a value; a record names keys and lines, never a value.
marks = []
def warn(line, text, record=None):
    say(warns, line, text)
    marks.append(" ".join(((("line %d: " % line) if line else "") + (record or text)).split()))

def show(path):
    s = ""
    for p in path:
        if isinstance(p, int):
            s += "[%d]" % p
        else:
            s += ("." if s else "") + (p if re.fullmatch(r"[A-Za-z0-9_*-]+", p) else json.dumps(p))
    return s

def parse_path(s):
    segs, i = [], 0
    while True:
        if s[i:i + 1] == '"':
            m = re.compile(r'"(?:[^"\\]|\\.)*"').match(s, i)
            if not m:
                return None
            segs.append(json.loads(m.group(0)))
            i = m.end()
        else:
            j = s.find(".", i)
            j = len(s) if j < 0 else j
            if j == i:
                return None
            segs.append(s[i:j])
            i = j
        if i == len(s):
            return tuple(segs)
        if s[i] != ".":
            return None
        i += 1

class Refused(Exception):
    pass

class Strict(yaml.SafeLoader):
    # Anchors, aliases and tags are refused where they are read.
    def compose_node(self, parent, index):
        ev = self.peek_event()
        line = ev.start_mark.line + 1
        if isinstance(ev, yaml.AliasEvent):
            raise Refused(line, "an alias (*): write the value out instead")
        if getattr(ev, "anchor", None):
            raise Refused(line, "an anchor (&): write each value out instead")
        if getattr(ev, "tag", None) is not None:
            raise Refused(line, "a tag (!): leave it out; a value that is to be text goes in quotes")
        return super().compose_node(parent, index)

lines = {}
DEPTH = 64
def build(loader, node, path):
    if len(path) > DEPTH:
        raise Refused(node.start_mark.line + 1, "%s is nested more than %d levels deep" % (show(path[:3]) + "...", DEPTH))
    if isinstance(node, yaml.MappingNode):
        out = {}
        for k, v in node.value:
            line = k.start_mark.line + 1
            if k.tag == "tag:yaml.org,2002:merge":
                raise Refused(line, "a merge key (<<): write the keys out instead")
            if not isinstance(k, yaml.ScalarNode) or k.tag != "tag:yaml.org,2002:str":
                raise Refused(line, "a key that is not text (yes, no, on, off, a number or null read as such): put it in quotes")
            p = path + (k.value,)
            if k.value in out:
                raise Refused(line, "%s is there twice (also on line %d)" % (show(p), lines[p]))
            lines[p] = line
            out[k.value] = build(loader, v, p)
        return out
    if isinstance(node, yaml.SequenceNode):
        out = []
        for i, v in enumerate(node.value):
            lines[path + (i,)] = v.start_mark.line + 1
            out.append(build(loader, v, path + (i,)))
        return out
    v = loader.construct_object(node, deep=True)
    if v is not None and not isinstance(v, (str, int, float, bool)):
        raise Refused(node.start_mark.line + 1, "%s is a date or another kind of value than text, a number, true, false or null: "
                      "put it in quotes" % show(path))
    if mode == "bridge" and node.style is None and core_kind(node.value) != pyyaml_kind(v):
        raise Refused(node.start_mark.line + 1, "%s is written %s, which reads as %s here and as %s in the bridge: "
                      "put it in quotes for text, or write the value plainly (true, false, 10)" %
                      (show(path), json.dumps(node.value), pyyaml_kind(v), core_kind(node.value)))
    return v

# A bridge reads its config as YAML 1.2 (Go's YAML reader), this script as
# YAML 1.1: a value without quotes that the two read differently (yes, on,
# 0o17, 1e5, 1_000, 1:30) is refused rather than guessed.
CORE = [("null", r"~|null|Null|NULL|"), ("true or false", r"true|True|TRUE|false|False|FALSE"),
        ("a number", r"[-+]?[0-9]+|0o[0-7]+|0x[0-9a-fA-F]+"),
        ("a number", r"[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?|[-+]?\.(inf|Inf|INF)|\.(nan|NaN|NAN)")]
def core_kind(s):
    for kind, rx in CORE:
        if re.fullmatch(rx, s):
            return kind
    return "text"
def pyyaml_kind(v):
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true or false"
    if isinstance(v, (int, float)):
        return "a number"
    return "text"

def load_custom(raw):
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        say(errors, 0, "is not UTF-8 text")
        return None
    loader = Strict(text)
    try:
        node = loader.get_single_node()
        if node is None:
            return {}
        if not isinstance(node, yaml.MappingNode):
            say(errors, node.start_mark.line + 1, "is not a mapping of settings (key: value lines)")
            return None
        return build(loader, node, ())
    except Refused as r:
        say(errors, r.args[0], r.args[1])
    except yaml.MarkedYAMLError as e:
        m = e.problem_mark or e.context_mark
        # (Only the reason and the place: yaml's own message quotes the line.)
        say(errors, m.line + 1 if m else 0, "is not valid YAML: %s%s" % (e.problem or e.context or "",
            " (more than one document: leave out the ---)" if "single document" in (e.context or "") else ""))
    except yaml.YAMLError:
        say(errors, 0, "is not valid YAML")
    except RecursionError:
        say(errors, 0, "is nested too deeply to read")
    finally:
        loader.dispose()
    return None

# JSON (custom/element.json): an object at the top, no key twice, no NaN or
# Infinity, no comments.
def load_json(raw):
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        say(errors, 0, "is not UTF-8 text")
        return None
    def pairs(ps):
        out = {}
        for k, v in ps:
            if k in out:
                raise Refused(0, "the key %s is there twice in one object" % json.dumps(k))
            out[k] = v
        return out
    def constant(c):
        raise Refused(0, "%s is not JSON: write a number or null" % c)
    def number(s):
        f = float(s)
        if not math.isfinite(f):
            raise Refused(0, "%s is too large a number for JSON: write a smaller one" % s[:20])
        return f
    try:
        v = json.loads(text.lstrip("\ufeff"), object_pairs_hook=pairs, parse_constant=constant, parse_float=number)
    except Refused as r:
        say(errors, r.args[0], r.args[1])
        return None
    except json.JSONDecodeError as e:
        rest = e.doc[e.pos:].lstrip()
        say(errors, e.lineno, "is not valid JSON: %s%s" % (e.msg, " (JSON has no comments: take them out)" if rest[:2] in ("//", "/*") or rest[:1] == "#" else ""))
        return None
    except RecursionError:
        say(errors, 0, "is nested too deeply to read")
        return None
    if not isinstance(v, dict):
        say(errors, 0, "is not a JSON object ({ ... }) at the top")
        return None
    def depth(x, n):
        if n > DEPTH:
            raise Refused(0, "is nested more than %d levels deep" % DEPTH)
        for y in (x.values() if isinstance(x, dict) else x if isinstance(x, list) else ()):
            depth(y, n + 1)
    try:
        depth(v, 0)
    except Refused as r:
        say(errors, 0, r.args[1])
        return None
    return v

# 'explain' (a key, written as in eigenmatrix_remove): instead of the
# result, where that key's value in it comes from (printed last, as
# 'explain <text>'; a key that cannot be read as 'explain-error <text>').
explaining = "explain" in items
if mode == "element":
    base = json.loads(items["base"].decode("utf-8"))
    custom = load_json(items["custom"])
    # (For an explanation, the lines of the keys, read as YAML, which JSON
    # nearly is: where that fails, it names no line.)
    if explaining and custom is not None:
        def json_lines(node, path):
            if isinstance(node, yaml.MappingNode):
                for k, v in node.value:
                    if isinstance(k, yaml.ScalarNode):
                        lines[path + (k.value,)] = k.start_mark.line + 1
                        json_lines(v, path + (k.value,))
        try:
            json_lines(yaml.compose(items["custom"].decode("utf-8").lstrip("\ufeff"), Loader=yaml.SafeLoader), ())
        except (yaml.YAMLError, RecursionError, UnicodeError):
            lines.clear()
elif mode == "bridge":
    # (The bridge's config, as JSON from the yq in its image; empty when
    # only the file's form is checked: a bridge that is not switched on.)
    base = json.loads(items["base"].decode("utf-8") or "{}")
    custom = load_custom(items["custom"])
else:
    base = yaml.safe_load(items["base"].decode("utf-8")) or {}
    custom = load_custom(items["custom"])

# Text that cannot be written as UTF-8 (a lone surrogate, from an escape
# such as \ud800): refused, naming the key.
SURROGATE = re.compile("[\ud800-\udfff]")
def unwritable(v, path):
    if isinstance(v, dict):
        for k, x in v.items():
            if SURROGATE.search(k):
                say(errors, lines.get(path + (k,)), "a key under %s holds text that cannot be written as UTF-8 (a lone surrogate such as \\ud800)" % (show(path) or "the top"))
            else:
                unwritable(x, path + (k,))
    elif isinstance(v, list):
        for i, x in enumerate(v):
            unwritable(x, path + (i,))
    elif isinstance(v, str) and SURROGATE.search(v):
        say(errors, lines.get(path), "%s holds text that cannot be written as UTF-8 (a lone surrogate such as \\ud800)" % show(path))
if custom is not None:
    unwritable(custom, ())
    if errors:
        custom = None

table = []
for row in items["table"].decode().splitlines():
    level, path, info = row.split("\t")
    table.append((level, parse_path(path), info))

def matches(pattern, path):
    return len(pattern) == len(path) and all(isinstance(s, str) and fnmatch.fnmatchcase(s, p) for p, s in zip(pattern, path))

def entry(path):
    # The most specific entry at or above <path>.
    best = None
    for e in table:
        if e[0] in ("type", "nooverlap"):
            continue
        if len(e[1]) <= len(path) and matches(e[1], path[:len(e[1])]) and (best is None or len(e[1]) > len(best[1])):
            best = e
    return best

def below(path):
    return [e for e in table if len(e[1]) > len(path) and matches(e[1][:len(path)], path) and e[0] in ("owned", "setting", "refused")]

refused = set()
def protect(path, line, remove=False):
    e = entry(path)
    if e and e[0] in ("owned", "setting", "refused"):
        what = show(path)
    else:
        under = below(path)
        if not under:
            return
        e = under[0]
        what = "%s would %s %s, which" % (show(path), "take away" if remove else "replace", show(e[1]))
    refused.add(path)
    pre = "eigenmatrix_remove: " if remove else ""
    if e[0] == "owned":
        say(errors, line, "%s%s is eigenmatrix's own (%s): %s" % (pre, what, e[2], "it cannot be left out" if remove else "leave it out"))
    elif e[0] == "refused":
        say(errors, line, "%s%s is refused here: %s" % (pre, what, e[2]))
    else:
        many = " and " in e[2]
        say(errors, line, "%s%s comes from the setting%s %s: set %s instead (docs/reference.md)" % (pre, what, "s" if many else "", e[2], "those" if many else "that"))

def leaves(o, b, path):
    for k, v in o.items():
        p = path + (k,)
        bk = b.get(k) if isinstance(b, dict) else None
        if isinstance(v, dict) and v:
            yield from leaves(v, bk, p)
        elif isinstance(v, dict) and (isinstance(bk, dict) or not (isinstance(b, dict) and k in b)
                                      and not (entry(p) and entry(p)[0] in ("owned", "setting", "refused"))):
            # (An empty mapping into a mapping changes nothing; nor does one
            # where there is none, unless the key itself is eigenmatrix's.)
            continue
        else:
            yield p

# The names Synapse's own config code gives secrets (and those of the
# modules it loads), by their last part: what it reads with
# --no-secrets-in-config refused and more (password_config.pepper,
# sentry.dsn, client_secret_jwt_key.key, email.smtp_pass, a module's
# bot_token).
SECRET_NAMES = {"password", "passwd", "pass", "secret", "token", "key", "pepper", "dsn", "smtp_pass", "client_secret",
                "bind_password", "access_token", "api_key", "private_key", "secret_key", "admin_token", "as_token",
                "hs_token", "turn_password", "authorization", "credentials", "credential", "cookie", "passphrase"}
SECRET_ENDS = ("_secret", "_password", "_passwd", "_pass", "_token", "_key", "_credentials", "_passphrase")
# Element's own keys that look like secrets but are public by design: the
# browser sends them to the service they name (Element's IConfigOptions);
# a bridge's that only looks like one (a true or false).
PUBLIC_KEYS = {("posthog", "project_api_key"), ("sentry", "dsn")} if mode == "element" else {("bridge", "no_bridge_info_state_key")} if mode == "bridge" else set()
# A key's name as one lower-case snake_case word (accessToken, APIKey and
# api-key all as api_key, access_token).
def snake(k):
    k = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", k)
    k = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", k)
    return re.sub(r"[^a-z0-9]+", "_", k.lower()).strip("_")
def secret_key(p):
    if not p or not isinstance(p[-1], str):
        return False
    n = snake(p[-1])
    return (n in SECRET_NAMES or n.endswith(SECRET_ENDS)) and p not in PUBLIC_KEYS
def secrets(v, path):
    if isinstance(v, dict):
        for k, x in v.items():
            p = path + (k,)
            n = snake(k)
            if (n in SECRET_NAMES or n.endswith(SECRET_ENDS)) and p not in refused and p not in PUBLIC_KEYS:
                say(errors, lines.get(p), "%s would hold a secret, and custom files hold none%s: leave it out "
                    "(docs/customizing.md)" % (show(p), " (config.json is served to every visitor)" if mode == "element" else ""))
            secrets(x, p)
    elif isinstance(v, list):
        for i, x in enumerate(v):
            secrets(x, path + (i,))

def has(d, path):
    for p in path:
        if not isinstance(d, dict) or p not in d:
            return False
        d = d[p]
    return True

def get(d, path):
    for p in path:
        d = d[p]
    return d

def merge(b, o):
    for k, v in o.items():
        if isinstance(v, dict) and isinstance(b.get(k), dict):
            merge(b[k], v)
        else:
            b[k] = copy.deepcopy(v)

result = None
if custom is not None:
    has_removes = "eigenmatrix_remove" in custom
    removes = custom.pop("eigenmatrix_remove", None)
    paths = []
    if has_removes and mode == "bridge":
        # (A bridge puts back its own default for a key its config lacks.)
        say(errors, lines.get(("eigenmatrix_remove",)), "eigenmatrix_remove: a bridge puts back its own default for a key "
            "that is left out of its config; set the value you want instead (null gives the bridge's default)")
        has_removes = False
    if has_removes:
        line = lines.get(("eigenmatrix_remove",))
        if not isinstance(removes, list) or not removes:
            say(errors, line, "eigenmatrix_remove is not a list of keys%s" % (" (one per line, each after a -)" if mode == "synapse" else ""))
            removes = []
        for i, r in enumerate(removes):
            rl = lines.get(("eigenmatrix_remove", i), line)
            p = parse_path(r) if isinstance(r, str) and r else (tuple(r) if isinstance(r, list) and r and all(isinstance(s, str) and s for s in r) else None)
            if p is None:
                say(errors, rl, "eigenmatrix_remove: entry %d is not a key (a.b.c, or a list of the parts)" % (i + 1))
                continue
            same = [q for q, _ in paths if q[:len(p)] == p or p[:len(q)] == q]
            if same:
                say(errors, rl, "eigenmatrix_remove names %s twice" % show(p) if same[0] == p else
                    "eigenmatrix_remove names %s and %s, one inside the other: name one of them" % (show(same[0]), show(p)))
                continue
            paths.append((p, rl))
    for p in leaves(custom, base, ()):
        # (A secret under a section a setting owns, email.smtp_pass say, is
        # refused as the secret it is: secrets below.)
        e = entry(p)
        if e and len(e[1]) < len(p) and secret_key(p):
            continue
        protect(p, lines.get(p))
    secrets(custom, ())
    set_paths = list(leaves(custom, base, ()))
    for p, rl in paths:
        if entry(p) and entry(p)[0] in ("owned", "setting", "refused") or below(p):
            protect(p, rl, True)
        elif not has(base, p):
            say(errors, rl, "eigenmatrix_remove names %s, which the generated configuration does not have (nothing to remove)" % show(p))
        elif any(s[:len(p)] == p or p[:len(s)] == s for s in set_paths):
            say(errors, rl, "eigenmatrix_remove names %s, which this file also sets" % show(p))
    if mode == "synapse" and not explaining:
        # A top-level key Synapse does not know (a typo?): it would ignore it.
        # Synapse's known keys: the names in its config code.
        known = set()
        for f in glob.glob(os.path.join(os.path.dirname(__import__("synapse").__file__), "config", "*.py")):
            try:
                tree = ast.parse(open(f, encoding="utf-8").read())
            except (OSError, SyntaxError, ValueError):
                continue
            for n in ast.walk(tree):
                if isinstance(n, ast.Constant) and isinstance(n.value, str) and re.fullmatch(r"[a-z][a-z0-9_]*", n.value):
                    known.add(n.value)
        if known:
            for k in custom:
                if k not in known and k not in base:
                    near = difflib.get_close_matches(k, sorted(known), 1, 0.8)
                    warn(lines.get((k,)), "Synapse does not know the setting %s%s, and ignores it" %
                        (show((k,)), " (did you mean %s?)" % near[0] if near else ""))
    # Keys that may be set but often break something: a warning each (once
    # for each entry of the table).
    warned = set()
    for p in set_paths:
        e = entry(p)
        if e and e[0] == "warn" and e[1] not in warned and p not in refused:
            warned.add(e[1])
            warn(lines.get(p), "%s: %s" % (show(p), e[2]))
    if not errors:
        result = copy.deepcopy(base)
        merge(result, custom)
        for p, rl in paths:
            del get(result, p[:-1])[p[-1]]
        # A floor: a number below it, or none at all (left out, or its section
        # replaced: Synapse's own default applies), is warned about; what is
        # not a number is refused.
        for level, p, info in table:
            if level != "floor":
                continue
            floor, why = info.split(" ", 1)
            line = lines.get(p) or lines.get(p[:1])
            if not has(result, p):
                warn(line, "%s is not set, so Synapse's own default applies instead of the %s eigenmatrix sets: %s" % (show(p), floor, why))
                continue
            v = get(result, p)
            if not isinstance(v, (int, float)) or isinstance(v, bool):
                say(errors, line, "%s is not a number" % show(p))
            elif v < float(floor):
                warn(line, "%s is lower than the %s eigenmatrix sets: %s" % (show(p), floor, why))
        # The kinds of value the keys eigenmatrix knows take (null aside).
        for level, p, kind in table:
            if level == "type" and has(result, p):
                v = get(result, p)
                ok = {"object": isinstance(v, dict), "list": isinstance(v, list), "text": isinstance(v, str),
                      "bool": isinstance(v, bool), "text or list": isinstance(v, (str, list))}[kind]
                if v is not None and not ok:
                    say(errors, lines.get(p), "%s must be %s" % (show(p), {"object": "an object ({ ... })", "list": "a list ([ ... ])",
                        "text": "text", "bool": "true or false", "text or list": "text or a list of texts"}[kind]))
        # A list of addresses none of whose entries may overlap <ranges>
        # (url_preview_ip_range_whitelist with URL_PREVIEWS=true: an entry
        # Synapse lets through whatever its list of addresses never fetched
        # from says). Synapse blocks the IPv6 forms of each IPv4 range too
        # (IPv4-compatible, IPv4-mapped, 6to4), and 0.0.0.0 and ::.
        for level, p, ranges in table:
            if level != "nooverlap" or not has(result, p) or not isinstance(get(result, p), list):
                continue
            blocked = [("0.0.0.0", ipaddress.ip_network("0.0.0.0/32")), ("::", ipaddress.ip_network("::/128"))]
            for r in ranges.split():
                n = ipaddress.ip_network(r, strict=False)
                blocked.append((r, n))
                if n.version == 4:
                    a = int(n.network_address)
                    blocked += [(r, ipaddress.IPv6Network((a, 96 + n.prefixlen))),
                                (r, ipaddress.IPv6Network(((0xffff << 32) | a, 96 + n.prefixlen))),
                                (r, ipaddress.IPv6Network(((0x2002 << 112) | (a << 80), 16 + n.prefixlen)))]
            for i, x in enumerate(get(result, p)):
                try:
                    e = ipaddress.ip_network(str(x), strict=False)
                except ValueError:
                    continue   # (Synapse's own check says so)
                hit = [r for r, n in blocked if n.version == e.version and n.overlaps(e)]
                if hit:
                    say(errors, lines.get(p + (i,)) or lines.get(p),
                        "%s: %s shares addresses with %s, which the link previews may not be fetched from with URL_PREVIEWS=true: leave it out (docs/homeserver.md#link-previews)" % (show(p), x, hit[0]))
        if errors:
            result = None

# Every key of the generated file has its entry: one without is a mistake in
# eigenmatrix's table.
def base_leaves(d, path):
    for k, v in d.items():
        if isinstance(v, dict) and v:
            yield from base_leaves(v, path + (k,))
        else:
            yield path + (k,)
for p in base_leaves(base, ()):
    if entry(p) is None:
        warns.append("internal: eigenmatrix does not know whether a custom file may change %s (please report this)" % show(p))
# A bridge's: every key eigenmatrix sets in its config (on standard input
# as 'managed', one per line, .a.b) is refused in the table.
for m in items.get("managed", b"").decode().splitlines():
    p = tuple(m.lstrip(".").split("."))
    if not entry(p) or entry(p)[0] not in ("owned", "setting", "refused"):
        errors.append("internal: eigenmatrix sets %s, but its table does not refuse it in a custom file (please report this)" % show(p))

# This install's secrets (the values eigenmatrix knows, on standard input as
# 'secrets', one per line): none may be anywhere in the result, under any
# key. Named by the key, never by the value.
known_secrets = [s for s in items.get("secrets", b"").decode("utf-8", "replace").split("\n") if len(s) >= 8]
def holds_secret(v, path):
    if isinstance(v, dict):
        for k, x in v.items():
            if any(s in k for s in known_secrets):
                say(errors, 0, "a key under %s is one of this server's secrets: take it out" % (show(path) or "the top"))
            else:
                holds_secret(x, path + (k,))
    elif isinstance(v, list):
        for i, x in enumerate(v):
            holds_secret(x, path + (i,))
    elif isinstance(v, str) and any(s in v for s in known_secrets):
        say(errors, lines.get(path), "%s holds one of this server's secrets: take it out" % show(path))
# (A bridge's config holds secrets of its own, its tokens and its database
# password: the custom file is looked at.)
if result is not None and known_secrets:
    holds_secret(custom if mode == "bridge" else result, ())
    if errors:
        result = None

# The web client: an address custom/<name> in config.json that is not a file
# of custom/element-assets (on standard input as 'assets', one per line)
# would not be found; said, not refused.
if result is not None and mode == "element":
    assets = set(items.get("assets", b"").decode("utf-8", "replace").split("\n"))
    def asset_refs(v, path):
        if isinstance(v, dict):
            for k, x in v.items():
                asset_refs(x, path + (k,))
        elif isinstance(v, list):
            for i, x in enumerate(v):
                asset_refs(x, path + (i,))
        elif isinstance(v, str):
            m = re.match(r"^(?:\.?/)?custom/([^?#]*)", v)
            if m and m.group(1) not in assets:
                warn(lines.get(path), "%s names custom/%s, which is not in custom/element-assets: the web client finds nothing there" % (show(path), m.group(1)),
                     "%s names a file of custom/ that is not in custom/element-assets: the web client finds nothing there" % show(path))
    asset_refs(result, ())

if result is not None and validate and mode == "synapse":
    out = yaml.safe_dump(result, sort_keys=False, default_flow_style=False, allow_unicode=True, width=4096)
    os.makedirs("/tmp/eigenmatrix-check", exist_ok=True)
    f = "/tmp/eigenmatrix-check/homeserver.yaml"
    with open(f, "w", encoding="utf-8") as fh:
        fh.write(out)
    try:
        r = subprocess.run([sys.executable, "-m", "synapse.config", "-c", f, "--no-secrets-in-config"], cwd="/tmp",
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
        rc, text = r.returncode, r.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        rc, text = 1, "it did not finish within five minutes"
    if rc != 0:
        ls = [l.strip() for l in text.splitlines() if l.strip()]
        if any(l.startswith("Traceback") for l in ls):
            ls = ls[-1:]
        why = " ".join(" ".join(ls).split())[:600] or "exit code %d" % rc
        say(errors, 0, "Synapse's own check of the configuration with it fails: %s" % why)
        result = None

# The result is made in full, as UTF-8, before anything is printed: what
# cannot be written (a number JSON has no form for, text UTF-8 cannot carry)
# is an error, never half a result. It is printed last, as 'result <bytes>',
# the bytes and a line 'end', so that the caller can tell a whole result
# from anything else.
payload = None
if result is not None and not errors:
    try:
        if mode == "synapse":
            text = yaml.safe_dump(result, sort_keys=False, default_flow_style=False, allow_unicode=True, width=4096)
        elif mode == "bridge":
            # (One line: the bridge's image makes YAML of it.)
            text = json.dumps(result, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n"
        else:
            text = json.dumps(result, indent=2, ensure_ascii=False, allow_nan=False) + "\n"
        payload = text.encode("utf-8")
    except (ValueError, UnicodeError, yaml.YAMLError) as e:
        say(errors, 0, "the result cannot be written out (%s)" % type(e).__name__)

# Where the value of a key comes from: the custom file (its line), its
# eigenmatrix_remove, eigenmatrix (the table's entry for the key: a setting,
# or why), or nowhere (the program's own default). The same walk as merge.
def origin(p):
    fname = "custom/" + {"synapse": "synapse.yaml", "element": "element.json"}.get(mode, "bridges/%s.yaml" % items.get("name", b"").decode())
    prog = {"synapse": "Synapse's", "element": "Element's"}.get(mode, "the bridge's")
    def at(line):
        return " line %d" % line if line else ""
    for q, rl in paths:
        if p[:len(q)] == q:
            return "removed by %s%s (eigenmatrix_remove)" % (fname, at(rl))
    c, b = custom, base
    for i, k in enumerate(p):
        pre = p[:i + 1]
        if not isinstance(c, dict) or k not in c:
            break
        cv, bv = c[k], (b.get(k) if isinstance(b, dict) else None)
        if isinstance(cv, dict) and isinstance(bv, dict):
            if i == len(p) - 1:
                return "from %s%s, merged key by key into what eigenmatrix sets" % (fname, at(lines.get(pre)))
            c, b = cv, bv
            continue
        if has(cv, p[i + 1:]):
            if mode == "bridge" and get(cv, p[i + 1:]) is None:
                return "the bridge's default (%s%s sets it to null)" % (fname, at(lines.get(p) or lines.get(pre)))
            return "from %s%s" % (fname, at(lines.get(p) or lines.get(pre)))
        return "not set: %s default (%s%s %s %s without it)" % (prog, fname, at(lines.get(pre)), "replaces" if isinstance(b, dict) and k in b else "sets", show(pre))
    if has(base, p):
        e = entry(p)
        if e is None:
            return "set by eigenmatrix"
        if e[0] == "owned":
            return "set by eigenmatrix (%s)" % e[2]
        if e[0] == "setting":
            return "set by eigenmatrix from %s" % e[2]
        if e[0] == "floor":
            floor, why = e[2].split(" ", 1)
            return "set by eigenmatrix (%s), which %s may change: %s" % (floor, fname, why)
        if mode == "bridge":
            return "the bridge's default (its image's example config)"
        return "set by eigenmatrix, a value of its own that %s may change" % fname
    e = entry(p)
    if e and e[0] == "setting":
        return "not set: %s default; the setting %s governs it" % (prog, e[2])
    return "not set: %s default" % prog

explained = None
if explaining:
    raw = items["explain"].decode("utf-8", "replace")
    key = None
    if raw.startswith("["):
        try:
            v = json.loads(raw)
            if isinstance(v, list) and v and all(isinstance(s, str) and s for s in v):
                key = tuple(v)
        except ValueError:
            pass
    elif raw:
        key = parse_path(raw)
    if key is None:
        print("explain-error %s is not a key: write its parts joined by dots (a.b.c), or a JSON list of them ([\"a\", \"b.c\"])" % json.dumps(raw))
        sys.stdout.flush()
        os._exit(0)
    if result is not None and not errors:
        explained = "%s: %s" % (show(key), origin(key))
for e in errors:
    print("error " + e)
for w in warns:
    print("warn " + w)
for m in marks:
    print("mark " + m)
# A bridge's: the keys the custom file sets to a value (not null), for the
# check that the bridge takes each as written: 'key <the key as JSON>', a
# tab, and the key as shown.
if payload is not None and mode == "bridge" and not errors:
    for p in set_paths:
        if get(custom, p) is not None:
            print("key %s\t%s" % (json.dumps(list(p), ensure_ascii=False, separators=(",", ":")), show(p)))
if explained is not None:
    print("explain " + explained)
sys.stdout.flush()
if payload is not None and not errors and not explaining:
    sys.stdout.buffer.write(b"result %d\n" % len(payload) + payload + b"end\n")
    sys.stdout.buffer.flush()
PY
}

# What custom/synapse.yaml may not change, one line each: <level> <key>
# <what>, tab-separated, for the settings in effect. owned: eigenmatrix's
# own, <what> says why; setting: set by a setting, <what> names it; refused:
# not eigenmatrix's, but not to be set with the settings in effect, <what>
# says why; floor: allowed, with a warning below <what>'s number; default:
# allowed (a value of eigenmatrix's that others may change). A key may end
# in a pattern (*).
# Every key the generated file has is under one of them (the custom-files
# test checks that).
custom_synapse_table() {
  t() { printf '%s\t%s\t%s\n' "$@"; }
  t owned server_name "the server's name, MATRIX_SERVER_NAME, which cannot change"
  t setting public_baseurl MATRIX_HOMESERVER_HOST
  t owned pid_file "the process file, which backups leave out"
  # (Synapse makes listeners from the older keys too, and from the TLS
  # files; the manhole and metrics keys open listeners of their own.)
  local k
  for k in listeners bind_port unsecure_port bind_host no_tls gzip_responses manhole manhole_settings \
           metrics_port metrics_bind_host tls_certificate_path tls_private_key_path daemonize print_pidfile; do
    t owned "$k" "the homeserver's listeners: one port in the stack, which its health check, the reverse proxy, the bridges and the sign-in service use, and no other"
  done
  t owned database "the database backup and restore use, from DATABASE and the DB_ settings"
  t owned databases "the database backup and restore use, from DATABASE and the DB_ settings"
  t owned database_path "the database backup and restore use, from DATABASE and the DB_ settings"
  t default database.args.cp_min "-"
  t default database.args.cp_max "-"
  t owned log_config "the log configuration eigenmatrix writes beside it"
  t owned log_file "the log configuration eigenmatrix writes beside it"
  t owned media_store_path "where backups and the storage checks find the media"
  t owned media_storage_providers "where backups and the storage checks find the media"
  t owned backup_media_store_path "where backups and the storage checks find the media"
  t owned enable_local_media_storage "where backups and the storage checks find the media"
  # Email: the keys of the mail server and the sender are the settings'; the
  # rest of the section (subjects, app_name, templates) is yours. Its
  # password is never in a custom file (a secret, refused as every one is).
  if synapse_sends_email; then
    t default email "-"
    t setting email.smtp_host SMTP_HOST
    t owned email.tlsname "the certificate is checked for SMTP_HOST"
    t setting email.smtp_port SMTP_PORT
    t setting email.smtp_user SMTP_USER
    for k in enable_tls require_transport_security force_tls; do t setting "email.$k" SMTP_TLS; done
    t setting email.notif_from SMTP_FROM
    ! element_brand_set || t setting email.app_name ELEMENT_BRAND
    t setting email.enable_notifs EMAIL_NOTIFICATIONS
    t setting email.notif_for_new_users EMAIL_NOTIFICATIONS
    if [ "$ENABLE_ELEMENT" = true ]; then
      t setting email.client_base_url ELEMENT_HOST
      t setting email.riot_base_url ELEMENT_HOST
    fi
  elif [ -n "$SMTP_HOST" ]; then
    t setting email "EMAIL_NOTIFICATIONS (with AUTH=mas the homeserver sends only the mail about missed messages; the sign-in service sends the rest)"
  else
    t setting email "SMTP_HOST (docs/email.md)"
  fi
  t owned signing_key_path "the server's signing key, in the secrets folder"
  t owned signing_key "the server's signing key, in the secrets folder"
  t owned old_signing_keys "the server's signing key, in the secrets folder"
  t owned key_server_signing_keys_path "the server's signing key, in the secrets folder"
  t owned 'registration_shared_secret*' "a secret in the secrets folder, which 'eigenmatrix user' uses"
  t owned 'macaroon_secret_key*' "a secret in the secrets folder"
  t owned 'form_secret*' "a secret in the secrets folder"
  t owned app_service_config_files "the registrations in the secrets folder: the bridges', the calls' and the webhooks'"
  t setting matrix_authentication_service AUTH
  t setting experimental_features.msc3861 AUTH
  t setting oidc_providers "OIDC_ISSUER and the other OIDC_ settings (the sign-in provider)"
  t setting oidc_config "OIDC_ISSUER and the other OIDC_ settings (the sign-in provider)"
  t setting password_config.enabled PASSWORDS
  t setting password_config.localdb_enabled PASSWORDS
  t setting sso.client_whitelist "OIDC_ISSUER and ELEMENT_HOST (the web client signs in through the provider with no page in between)"
  for k in cas_config saml2_config jwt_config; do
    t refused "$k" "a way to sign in eigenmatrix does not know of: its account commands, user link and the way back in work with one OpenID Connect provider (OIDC_ISSUER) only (docs/authentication.md)"
  done
  for k in instance_map stream_writers redis 'worker_*' '*_instances' run_background_tasks_on outbound_federation_restricted_to \
           send_federation start_pushers enable_media_repo notify_appservices_from_worker update_user_directory_from_worker \
           media_instance_running_background_jobs; do
    t owned "$k" "managed by eigenmatrix (configure workers via SYNAPSE_TOPOLOGY, SYNAPSE_WORKERS, and per-role SYNAPSE_* settings; see docs/workers.md)"
  done
  t setting max_upload_size MAX_UPLOAD_SIZE
  # (use_presence and restrict_public_rooms_to_local_users: the older keys
  # Synapse still reads for the same.)
  t setting presence.enabled PRESENCE
  t setting use_presence PRESENCE
  t setting allow_public_rooms_without_auth ROOM_DIRECTORY_PUBLIC
  t setting allow_public_rooms_over_federation ROOM_DIRECTORY_PUBLIC
  t setting restrict_public_rooms_to_local_users ROOM_DIRECTORY_PUBLIC
  t setting require_auth_for_profile_requests PROFILES_PUBLIC
  t setting limit_profile_requests_to_users_who_share_rooms PROFILES_PUBLIC
  t setting allow_profile_lookup_over_federation PROFILES_PUBLIC
  t setting url_preview_enabled URL_PREVIEWS
  t setting url_preview_ip_range_blacklist URL_PREVIEWS
  t setting media_retention.remote_media_lifetime REMOTE_MEDIA_KEEP_DAYS
  if [ "$URL_PREVIEWS" = true ]; then
    # (Synapse reads these two from its configuration before the environment;
    # with either, the previews go through that proxy and Synapse ignores
    # url_preview_ip_range_blacklist.)
    for k in http_proxy https_proxy; do
      t refused "$k" "with URL_PREVIEWS=true the link previews would go through that proxy, and Synapse then ignores the addresses they may not be fetched from (docs/homeserver.md#link-previews)"
    done
    # (An entry of the allow list overlapping the block list: refused.)
    t nooverlap url_preview_ip_range_whitelist "$(url_preview_ranges | words)"
  fi
  t setting enable_registration REGISTRATION
  t setting registration_requires_token REGISTRATION
  t setting disable_registration REGISTRATION
  if [ "$ENABLE_FEDERATION" = true ]; then
    t setting trusted_key_servers TRUSTED_KEY_SERVER
    t setting suppress_key_server_warning TRUSTED_KEY_SERVER
    t setting perspectives TRUSTED_KEY_SERVER
  else
    t setting trusted_key_servers ENABLE_FEDERATION
    t setting perspectives ENABLE_FEDERATION
    t setting federation_domain_whitelist ENABLE_FEDERATION
  fi
  t setting turn_uris TURN_URIS
  t setting 'turn_shared_secret*' TURN_URIS
  t setting turn_username TURN_URIS
  t setting turn_password TURN_URIS
  t default turn_user_lifetime "-"
  t default turn_allow_guests "-"
  t default report_stats "-"
  if [ "$ENABLE_CALLS" = true ]; then
    for k in msc3266_enabled msc4143_enabled msc4222_enabled msc4502_enabled msc4512_enabled; do
      t owned "experimental_features.$k" "calls (ENABLE_CALLS) need it"
    done
    t owned max_event_delay_duration "calls (ENABLE_CALLS) need it"
    t owned matrix_rtc "calls (ENABLE_CALLS) need it"
    t floor rc_message.per_second "0.5 calls need at least that (docs/calls.md)"
    t floor rc_message.burst_count "30 calls need at least that (docs/calls.md)"
    t floor rc_delayed_event_mgmt.per_second "1 calls need at least that (docs/calls.md)"
    t floor rc_delayed_event_mgmt.burst_count "20 calls need at least that (docs/calls.md)"
  fi
}

# What custom/element.json may not change, for the settings in effect, as
# custom_synapse_table (type:
# the kind of value a key the web client reads must have). Taken from
# element_json: every key it writes is under one of these (the custom-files
# test checks that). The file is served to every visitor, so a key that
# would hold a secret is refused in it as everywhere.
custom_element_table() {
  t() { printf '%s\t%s\t%s\n' "$@"; }
  local k
  t owned default_server_config "the homeserver this web client signs in to, MATRIX_SERVER_NAME and MATRIX_HOMESERVER_HOST, as the lookup files name it"
  t owned disable_guests "the homeserver takes no guests"
  t owned disable_3pid_login "the web client offers no sign-in with an email address or phone number"
  t setting 'setting_defaults."UIFeature.thirdPartyId"' "SMTP_HOST and AUTH (the homeserver confirms an email address only with SMTP_HOST, and never a phone number)"
  t owned 'setting_defaults."UIFeature.identityServer"' "the homeserver has no identity server"
  for k in element_call features.feature_video_rooms features.feature_element_call_video_rooms; do
    t owned "$k" "calls, which ENABLE_CALLS switches on and off"
  done
  t setting brand ELEMENT_BRAND
  t setting default_theme ELEMENT_THEME
  t setting disable_custom_urls ELEMENT_SERVER_CHOICE
  t setting room_directory.servers ELEMENT_ROOM_DIRECTORY_SERVERS
  t setting permalink_prefix ELEMENT_PERMALINK_PREFIX
  for k in integrations_ui_url integrations_rest_url integrations_widgets_urls; do t setting "$k" ELEMENT_INTEGRATIONS; done
  t setting jitsi.preferred_domain ELEMENT_JITSI_DOMAIN
  t setting branding.auth_header_logo_url ELEMENT_LOGO
  t setting branding.welcome_background_url ELEMENT_BACKGROUND
  t setting 'setting_defaults."UIFeature.registration"' "REGISTRATION (and AUTH, PASSWORDS)"
  t setting 'setting_defaults."UIFeature.passwordReset"' "SMTP_HOST (and AUTH, PASSWORDS: no reset without email)"
  # (Only where eigenmatrix writes them, as element_json does; elsewhere they
  # are yours. Widgets stay on with calls: Element Call is one.)
  if [ "$ENABLE_CALLS" = true ]; then
    t setting 'setting_defaults."UIFeature.widgets"' "ENABLE_CALLS (Element Call is a widget)"
  elif [ -z "$ELEMENT_JITSI_DOMAIN" ] && [ "$ELEMENT_INTEGRATIONS" = off ]; then
    t setting 'setting_defaults."UIFeature.widgets"' "ELEMENT_INTEGRATIONS, ELEMENT_JITSI_DOMAIN and ENABLE_CALLS"
  fi
  [ "$ENABLE_WELLKNOWN" != true ] || t setting 'setting_defaults."UIFeature.locationSharing"' "ENABLE_WELLKNOWN"
  t default show_labs_settings "-"
  t type show_labs_settings bool
  for k in setting_defaults features branding room_directory jitsi embedded_pages sso_redirect_options; do t type "$k" object; done
  t type branding.auth_footer_links list
  t type branding.welcome_background_url "text or list"
  t type embedded_pages.welcome_url text
  t type embedded_pages.home_url text
}

# The framework a bridge is built on, which decides the shape of its config:
# newer (mautrix's bridgev2: every bridge but these two), discord (the
# older mautrix-go framework) and imessage (mautrix-imessage, older still).
bridge_framework() { # <name>
  case "$1" in discord|imessage|irc|steam|email) echo "$1" ;; *) echo newer ;; esac
}

# What custom/bridges/<name>.yaml may not change, as custom_synapse_table,
# for the bridge's framework (bridge_framework), with one level more: warn,
# allowed with a warning (<what> says what it often breaks). Every key
# eigenmatrix sets (bridge_managed_keys) is refused (the merge says so when
# one is not: the custom-files test checks that); every other key is the
# operator's (the last line).
custom_bridge_table() { # <name>
  t() { printf '%s\t%s\t%s\n' "$@"; }
  local fw b="" made="the bridge made it at its first start, and eigenmatrix keeps it from then on:" n="BRIDGE_${1^^}"
  fw="$(bridge_framework "$1")"
  [ "$fw" = newer ] || b=bridge.
  t owned homeserver.address "the homeserver of this stack"
  t owned homeserver.domain "the server's name, MATRIX_SERVER_NAME, which cannot change"
  t owned appservice.hostname "the bridge listens on the stack's network, where the homeserver reaches it"
  t owned appservice.port "the port the homeserver reaches the bridge on"
  t owned appservice.as_token "a token of the bridge's registration, which eigenmatrix writes from it"
  t owned appservice.hs_token "a token of the bridge's registration, which eigenmatrix writes from it"
  t owned logging.writers "the bridge logs to its container's output, which 'eigenmatrix logs' shows, and to a file in its own folder"
  if [ "$fw" = imessage ]; then
    t owned homeserver.websocket_proxy "the homeserver reaches the bridge directly, without a websocket"
    t owned appservice.tls_cert "the homeserver reaches the bridge over plain HTTP inside the stack"
    t owned appservice.tls_key "the homeserver reaches the bridge over plain HTTP inside the stack"
    t owned appservice.database "its database, a file in the bridge's folder that backups take"
    t owned imessage.platform "eigenmatrix runs the bridge with BlueBubbles"
    t setting imessage.bluebubbles_url BRIDGE_IMESSAGE_BLUEBUBBLES_URL
    t setting imessage.bluebubbles_password BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD
    t setting bridge.user BRIDGE_IMESSAGE_USER
    t setting bridge.relay "${n}_RELAY"
    t setting bridge.backfill.enable "${n}_HISTORY"
    t setting bridge.backfill.initial_limit "${n}_HISTORY"
    t refused bridge.login_shared_secret "double puppeting with a shared secret, which eigenmatrix does not set up for this bridge: custom files hold no secrets"
    t owned bridge.double_puppet_server_url "double puppeting is not set up for this bridge"
  else
    t owned homeserver.websocket "the homeserver reaches the bridge directly, without a websocket"
    t owned appservice.address "where the homeserver reaches the bridge, from its port"
    if [ "$fw" = discord ]; then
      t owned appservice.database.type "its own database and role, from DATABASE and the DB_ settings"
      t owned appservice.database.uri "its own database and role, from DATABASE and the DB_ settings"
      t setting bridge.login_shared_secret_map "BRIDGE_DOUBLE_PUPPET and BRIDGE_DOUBLE_PUPPET_USERS (its token is in the secrets folder)"
      t owned bridge.double_puppet_server_map "double puppeting is for this server's accounts only"
      t owned bridge.double_puppet_allow_discovery "double puppeting is for this server's accounts only"
      t setting bridge.backfill.forward_limits.initial "${n}_HISTORY"
      t setting bridge.encryption.allow "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
      t setting bridge.encryption.default "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
      t setting bridge.encryption.require "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
      t setting bridge.encryption.msc4190 "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
      t setting bridge.encryption.appservice "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
      t owned bridge.avatar_proxy_key "$made with another the addresses of the avatars it serves break"
      t owned logging.directory "the bridge logs to its container's output, which 'eigenmatrix logs' shows, and to a file in its own folder"
      t owned logging.file_name_format "the bridge logs to its container's output, which 'eigenmatrix logs' shows, and to a file in its own folder"
    else
      t owned database.type "its own database and role, from DATABASE and the DB_ settings"
      t owned database.uri "its own database and role, from DATABASE and the DB_ settings"
      t owned env_config_prefix "the bridge would take settings from its environment, past this table"
      t setting double_puppet.secrets "BRIDGE_DOUBLE_PUPPET and BRIDGE_DOUBLE_PUPPET_USERS (its token is in the secrets folder)"
      t owned double_puppet.servers "double puppeting is for this server's accounts only"
      t owned double_puppet.allow_discovery "double puppeting is for this server's accounts only"
      t setting bridge.relay "${n}_RELAY"
      t setting backfill.enabled "${n}_HISTORY"
      t setting backfill.max_initial_messages "${n}_HISTORY"
      if [ "$1" != twitter ]; then
        t setting encryption.allow "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
        t setting encryption.default "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
        t setting encryption.require "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
        t setting encryption.msc4190 "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
        t setting encryption.self_sign "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
        t setting encryption.appservice "BRIDGE_ENCRYPTION and ${n}_ENCRYPTION"
      fi
      t owned encryption.pickle_key "$made with another the bridge cannot read the encryption keys it keeps"
      t owned public_media.signing_key "$made with another the addresses of the files it served break"
    fi
    t setting bridge.permissions "${n}_USERS, ${n}_ADMINS and BRIDGE_ADMIN"
    t owned "${b}provisioning.shared_secret" "$made a secret, and custom files hold none"
    t owned "${b}direct_media.server_key" "$made with another the addresses of the files it served break"
  fi
  if [ "$1" = telegram ]; then
    t setting network.api_id BRIDGE_TELEGRAM_API_ID
    t setting network.api_hash BRIDGE_TELEGRAM_API_HASH
  fi
  t warn "${b}backfill" "history is imported into the homeserver's database, which grows with it, and only for chats bridged from then on (docs/bridges/README.md#message-history)"
  t warn "${b}encryption" "changing encryption options beyond BRIDGE_ENCRYPTION (such as key deletion or verification levels) can break decryption in bridged rooms (docs/bridges/README.md#encryption)"
  [ "$fw" != newer ] || t warn public_media "the bridge serves files at addresses of its own, which the reverse proxy does not pass to it"
  [ "$fw" = imessage ] || t warn "${b}direct_media" "the bridge serves files at addresses of its own, which the reverse proxy does not pass to it"
  [ "$fw" = imessage ] || t warn "${b}provisioning" "the provisioning API lets an app sign in to the bridge on a user's behalf, at an address the reverse proxy does not pass to it"
  [ "$fw" != newer ] || t warn appservice.public_address "the bridge gives out addresses of its own (for the provisioning API and files), which the reverse proxy does not pass to it"
  [ "$1" != slack ] || t warn network.backfill "history is imported into the homeserver's database, which grows with it, and only for chats bridged from then on (docs/bridges/README.md#message-history)"
  t default '*' "-"
}

# What custom/ may hold, wherever it is: custom/ itself (every command that
# reads it, doctor, backup before anything stops and its copy afterwards)
# and an archive's, before restore puts it in place. One check, so that no
# backup holds what a restore refuses: a folder (not a link, wherever it
# points) of folders and regular files (a link could point anywhere; no
# device, pipe or socket), each file with one name (a hard link is a second
# name of a file elsewhere), at most CUSTOM_MAX_ENTRIES entries and
# CUSTOM_MAX bytes in all (the web client's files may take 20 MB; a copy of
# a repository or of old files does not belong there). Refused, naming up
# to three (with control characters made visible, and this install's
# secrets as [a secret]); <what> names the folder, <then> ends the message.
CUSTOM_MAX=$((24 * 1024 * 1024)); CUSTOM_MAX_ENTRIES=1000
custom_tree_check() { # <folder> <what> <the path its entries are named with> [<then>]
  local d="$1" what="$2" pre="$3" then="${4:-}" bad n size
  [ ! -L "$d" ] && [ -d "$d" ] || die "$(case "$pre" in /*) echo "${pre%/}" ;; *) echo "$what" ;; esac) is not a folder (a link or a file?); custom/ must be a folder of its own (docs/customizing.md)${then:+. $then}"
  bad="$(find "$d" -mindepth 1 \( -type l -o \( ! -type f ! -type d \) -o \( -type f -links +1 \) \) -printf '%P\n' 2>/dev/null | head -3 \
    | while IFS= read -r n; do printf '    %s%s\n' "$pre" "$n"; done | LC_ALL=C cat -v | secret_mask)"
  [ -z "$bad" ] || die "$what may hold only folders and regular files, not links or other kinds of file, and no file with a second name (a hard link):
$bad${then:+
$then}"
  n="$(find "$d" -mindepth 1 -printf . 2>/dev/null | wc -c)"
  [ "$n" -le "$CUSTOM_MAX_ENTRIES" ] || die "$what holds $n files and folders, more than the $CUSTOM_MAX_ENTRIES it may (a copy of a repository, or old files?): take out what the custom files do not use${then:+. $then}"
  size="$(find "$d" -type f -printf '%s\n' 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')"
  [ "$size" -le "$CUSTOM_MAX" ] || die "$what holds $((size / 1024 / 1024)) MB, more than the $((CUSTOM_MAX / 1024 / 1024)) MB it may: take out what the custom files do not use${then:+. $then}"
  return 0
}
# custom/ (custom_tree_check); 1 when there is none. Who may change it is
# looked at with the checkout (code_exposure).
custom_tree() {
  [ -e "$CUSTOM_DIR" ] || [ -L "$CUSTOM_DIR" ] || return 1
  custom_tree_check "$CUSTOM_DIR" custom/ "$CUSTOM_DIR/"
}

# <text> on standard input, to standard output, with each of this install's
# secrets (secret_values) as [a secret]: what is said about a custom file
# may quote what is in it.
secret_mask() {
  local t v
  t="$(cat; echo .)"; t="${t%.}"
  while IFS= read -r v; do [ -z "$v" ] || t="${t//"$v"/[a secret]}"; done < <(secret_values 2>/dev/null || true)
  printf '%s' "$t"
}

# Strip ANSI/OSC escape sequences (7-bit ESC and 8-bit UTF-8 C1) and C0/C1
# control characters (including CR) from untrusted strings (Synapse room names,
# topics, report reasons, container log excerpts) before writing to a terminal
# or diagnostic summary.
term_sanitize() {
  LC_ALL=C awk '{
    gsub(/\033\[[0-9:;<=>?]*[ -\/]*[@-~]/, "")
    gsub(/\033\][^\007\033]*(\007|\033\\)/, "")
    gsub(/\033[@-Z\\-_]/, "")
    gsub(/\302\233[0-9:;<=>?]*[ -\/]*[@-~]/, "")
    gsub(/\302\235[^\007\033\302]*(\007|\033\\|\302\234)/, "")
    gsub(/\302[\200-\237]/, "")
    gsub(/[\000-\010\013-\037\177]/, "")
    print
  }'
}

# custom/ (custom_tree), then whether custom/<name> is there: 0 with its
# content in CUSTOM_TEXT, 1 when it is not.
CUSTOM_TEXT=""
custom_read() { # <name>
  local f="$CUSTOM_DIR/$1"
  CUSTOM_TEXT=""
  custom_tree || return 1
  [ -e "$f" ] || return 1
  CUSTOM_TEXT="$(cat -- "$f" && echo .)" || die "cannot read $f"
  CUSTOM_TEXT="${CUSTOM_TEXT%.}"
}

# Merge a custom file (in CUSTOM_TEXT) into <base>, the generated file:
# synapse (custom/synapse.yaml into homeserver.yaml, the result checked by
# that Synapse <image>), element (custom/element.json into config.json;
# <image> is the Synapse image, whose Python does the work) or bridge:<name>
# (custom/bridges/<name>.yaml into the bridge's config as JSON, bridge_build;
# <image> as for element; no record here: bridge_record_put; form: the file
# checked against an empty config, for what it may hold, warnings unsaid). write:
# render_synapse and render_element write the result, as RUN_UID; check:
# before anything changes (prepare, update, rollback, restore, config
# check), writing nothing, as root (a restore's secrets are still root's);
# explain: where the value of the key <then> comes from (config explain),
# printed, nothing checked by Synapse, nothing written. <then> is said after
# a refusal. What a result was made of (with DIGEST_KEY, and for Synapse the
# image's ID: a new build under the same name is checked again) is recorded
# with the result's own digest, the custom file's digest and the warnings of
# the merge (custom_record): in homeserver.yaml's header, in
# element/custom.checked (JSON has no comments). While the first two hold,
# nothing is merged or checked again, so an 'up' with nothing changed starts
# no container (unless CUSTOM_FORCE=1: config check). (Without DIGEST_KEY,
# before a restore has put the secrets in place, it is always checked.) The
# record holds digests, keys and lines, nothing that a merge of the same
# files would not give again.
CUSTOM_ELEMENT_STATE=""   # (set with DATA_DIR: custom_state_paths)
CUSTOM_SHOWN=""          # how a file of custom/ is named in what is said, if not by its path (restore: the archive's)
CUSTOM_FORCE=0
declare -A CUSTOM_CHECKED=() CUSTOM_RESULT=() CUSTOM_MARKS=() CUSTOM_KEYS=()
custom_merge() { # <synapse|element|bridge:<name>> <base> <image> <write|check|form|explain> [<then> | <key>]
  local kind="$1" base="$2" image="$3" how="$4" then="${5:-}" file out_file table sum="" id out res="" line errs="" marks="" key=""
  local name f mounts=() v user="$RUN_UID:$RUN_GID" validate=0 secrets assets="" explained="" filesum caps=() pymode="$1" managed="" keys=""
  CUSTOM_ELEMENT_STATE="$DATA_DIR/element/custom.checked"
  if [ "$how" = explain ]; then key="$then"; then=""; fi
  case "$kind" in
    synapse) file="$CUSTOM_DIR/synapse.yaml"; out_file="$DATA_DIR/synapse/homeserver.yaml"; table="$(custom_synapse_table)"; validate=1 ;;
    element) file="$CUSTOM_DIR/element.json"; out_file="$DATA_DIR/element/config.json"; table="$(custom_element_table)" ;;
    client:*)
      local _cn="${kind#client:}"
      file="$CUSTOM_DIR/$_cn.json"
      out_file="$DATA_DIR/clients/$_cn/config.json"
      CUSTOM_ELEMENT_STATE="$DATA_DIR/clients/$_cn/custom.checked"
      table="$(printf 'default\t*\t-\n')"
      pymode=element ;;
    bridge:*) file="$CUSTOM_DIR/bridges/${kind#bridge:}.yaml"; table="$(custom_bridge_table "${kind#bridge:}")"; pymode=bridge
      managed="$(bridge_managed_keys "${kind#bridge:}" | cut -f1)" ;;
  esac
  [ -z "$CUSTOM_SHOWN" ] || file="$CUSTOM_SHOWN/${file#"$CUSTOM_DIR"/}"
  [ "$how" != explain ] || validate=0
  if [ -n "$PLAN_SHADOW" ]; then
    id="$(docker image inspect -f '{{.Id}}' "$image" 2>/dev/null || true)"
    if [ -z "$id" ]; then
      local run_img=""
      run_img="$(docker ps -a --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" --filter "label=com.docker.compose.service=synapse" --format '{{.Image}}' 2>/dev/null | head -n 1 || true)"
      if [ -n "$run_img" ] && id="$(docker image inspect -f '{{.Id}}' "$run_img" 2>/dev/null)"; then
        warn "$image is not pulled locally yet; checking $file with the running Synapse image ($run_img)"
        image="$run_img"
      else
        die "$image is not pulled locally and cannot check $file without pulling; pull it or run 'eigenmatrix up'"
      fi
    fi
  else
    id="$(docker image inspect -f '{{.Id}}' "$image" 2>/dev/null)" \
      || { docker pull -q "$image" >/dev/null 2>&1 && id="$(docker image inspect -f '{{.Id}}' "$image" 2>/dev/null)"; } \
      || die "could not pull $image to check $file with; nothing was changed${then:+; $then}"
  fi
  # (What JSON a merge gives does not depend on the image.)
  [ "$kind" = synapse ] || id=-
  filesum="$(printf '%s' "$CUSTOM_TEXT" | sha256sum | cut -c1-64)"
  if [ -n "$DIGEST_KEY" ]; then
    sum="$({ printf '%s\n' "$DIGEST_KEY" "$kind" "$id"; custom_merge_py; printf '%s\n' "$table"; calls_namespace_item base "$base"; calls_namespace_item custom "$CUSTOM_TEXT"; } | sha256sum | cut -c1-64)"
  elif [ "$how" = write ]; then
    die "internal error: no DIGEST_KEY for $file"
  fi
  if [ -n "$sum" ] && [ "$pymode" != bridge ] && [ "$how" != explain ] && [ "$CUSTOM_FORCE" != 1 ] && custom_record "$kind" \
     && [ "$CR_SUMS" = "$sum $CR_BODY_SUM" ] && [ "$CR_FILE" = "$filesum" ]; then
    return 0
  fi
  # Checked already in this run (prepare, then the renderer): its result.
  if [ -n "$sum" ] && [ "$how" != explain ] && [ "$sum" = "${CUSTOM_CHECKED[$kind]:-}" ]; then
    res="${CUSTOM_RESULT[$kind]}"; marks="${CUSTOM_MARKS[$kind]}"; keys="${CUSTOM_KEYS[$kind]-}"
  else
    if [ "$how" = check ] || [ "$how" = form ]; then
      user=0:0
      # (Root reads the secrets it mounts, RUN_UID's: read-as-root.)
      [ "$validate" != 1 ] || caps=(--caps read-as-root)
      case "$kind" in
        synapse) info "checking $file with Synapse $(show_version "$image")" ;;
        element|client:*) info "checking $file" ;;
      esac
    fi
    # Synapse's check: the secrets the configuration names, as Synapse gets
    # them; /data is a folder in memory (it makes the media folder there).
    if [ "$validate" = 1 ]; then
      local sf
      while read -r name f; do
        sf="$(plan_src "$f" 2>/dev/null || true)"
        [ -z "$sf" ] || [ ! -f "$sf" ] || mounts+=(--mount "type=bind,src=$sf,dst=/run/secrets/$name,readonly")
      done < <(synapse_secrets)
      if synapse_workers_enabled && redis_external && [ "$EFF_REDIS_TLS" = true ]; then
        [ -z "$REDIS_TLS_CA" ] || [ ! -f "$REDIS_TLS_CA" ] || mounts+=(--mount "type=bind,src=$REDIS_TLS_CA,dst=/run/secrets/redis_ca.crt,readonly")
        [ -z "$REDIS_TLS_CLIENT_CERT" ] || [ ! -f "$REDIS_TLS_CLIENT_CERT" ] || mounts+=(--mount "type=bind,src=$REDIS_TLS_CLIENT_CERT,dst=/run/secrets/redis_client.crt,readonly")
      fi
      if [ -n "$PLAN_SHADOW" ]; then
        user=0:0; caps=(--caps read-as-root)
      fi
    fi
    # This install's secrets, which may not be anywhere in the result, and
    # for the web client the files of custom/element-assets.
    secrets="$(secret_values 2>/dev/null || true)"
    [ "$kind" != element ] || assets="$(element_asset_names)"
    out="$({ calls_namespace_item base "$base"; calls_namespace_item custom "$CUSTOM_TEXT"; calls_namespace_item table "$table"
              calls_namespace_item secrets "$secrets"; calls_namespace_item assets "$assets"
              calls_namespace_item managed "$managed"; calls_namespace_item name "${kind#bridge:}"
              [ "$how" != explain ] || calls_namespace_item explain "$key"; } \
      | oneoff "$image" -i --network none --user "$user" ${caps[@]+"${caps[@]}"} --label "eigenmatrix.task=custom-$kind" \
          --mount "type=tmpfs,dst=/data,tmpfs-size=16777216,tmpfs-mode=01777" \
          ${mounts[@]+"${mounts[@]}"} --entrypoint python -- -c "$(custom_merge_py)" "$pymode" "$file" "$validate" && echo .)" \
      || die "could not merge $file with $image; nothing was changed${then:+; $then}"
    out="${out%.}"
    # Its findings, a line each, then, only when the whole result was made,
    # 'result <bytes>', the bytes and a line 'end': anything else is no
    # result (lengths in bytes: LC_ALL=C).
    local LC_ALL=C rest n body
    case "$out" in
      "result "*) rest="$out"; out="" ;;
      *$'\n'"result "*) rest="result ${out#*$'\n'result }"; out="${out%%$'\n'result *}" ;;
      *) rest="" ;;
    esac
    if [ -n "$rest" ]; then
      n="${rest%%$'\n'*}"; n="${n#result }"; body="${rest#*$'\n'}"
      if [[ $n =~ ^[0-9]{1,9}$ ]] && [ "${body:n}" = $'end\n' ]; then
        res="${body:0:n}"
      else
        die "could not merge $file with $image: its result was cut short; nothing was changed${then:+; $then}"
      fi
    fi
    # Its findings, warnings and records as much as errors, may quote the
    # custom file (a key Synapse does not know, which may be anything): none
    # shows a value of this install's secrets.
    out="$(printf '%s' "$out" | secret_mask; echo .)"; out="${out%.}"
    while IFS= read -r line; do
      case "$line" in
        "warn "*) [ "$how" = explain ] || [ "$how" = form ] || warn_once "${line#warn }" ;;
        "key "*) keys+="${line#key }"$'\n' ;;
        "error "*) errs+=$'\n'"  ${line#error }" ;;
        "mark "*) marks+="${line#mark }"$'\n' ;;
        "explain "*) explained="${line#explain }" ;;
        "explain-error "*) errs="${line#explain-error }" ;;
      esac
    done <<<"$out"
    # (The values of the secrets, should Synapse's message quote one.)
    if [ -n "$errs" ]; then
      while IFS= read -r v; do [ -z "$v" ] || errs="${errs//"$v"/[a secret]}"; done < <(secret_values 2>/dev/null || true)
    fi
    case "$out" in "explain-error "*|*$'\n'"explain-error "*) die "$errs" ;; esac
    [ -z "$errs" ] || die "$file cannot be used:$errs
Nothing was changed${then:+; $then}."
    if [ "$how" = explain ]; then
      [ -n "$explained" ] || die "could not explain $key with $image (it printed no answer)"
      # (The key is the caller's; a value of the secrets in it is not shown.)
      while IFS= read -r v; do [ -z "$v" ] || explained="${explained//"$v"/[a secret]}"; done < <(secret_values 2>/dev/null || true)
      printf '%s\n' "$explained"
      return 0
    fi
    [ -n "$res" ] || die "could not merge $file with $image (it printed no result); nothing was changed${then:+; $then}"
    CUSTOM_CHECKED[$kind]="$sum"; CUSTOM_RESULT[$kind]="$res"; CUSTOM_MARKS[$kind]="$marks"; CUSTOM_KEYS[$kind]="$keys"
  fi
  [ "$how" = write ] || return 0
  if [ "$kind" = synapse ]; then
    {
      cat <<EOF2
# Generated by eigenmatrix from config.env and custom/synapse.yaml (see
# docs/customizing.md). Edit those and run 'eigenmatrix up' instead of
# editing this file.
# custom: $sum $(printf '%s' "$res" | sha256sum | cut -c1-64)
# custom file: $filesum
EOF2
      [ -z "$marks" ] || printf '%s' "$marks" | sed 's/^/# custom warning: /'
      printf '%s' "$res"
    } | write_file "$out_file"
  else
    printf '%s' "$res" | write_file "$out_file"
    { echo "$sum $(printf '%s' "$res" | sha256sum | cut -c1-64)"; echo "file $filesum"; [ -z "$marks" ] || printf '%s' "$marks" | sed 's/^/warning /'; } \
      | write_file "$CUSTOM_ELEMENT_STATE"
  fi
}

# The record of the last merge of custom/<kind's file> (custom_merge), read
# without a container: CR_SUMS ("<what it was made of> <the result's
# digest>"), CR_FILE (the custom file's digest), CR_WARNS (the warnings of
# that merge, keys and lines, a line each), CR_BODY_SUM (the digest of the
# result as it is now: homeserver.yaml without its header, config.json),
# CR_TIME (when the file holding the record was written, seconds). 1 when
# there is none (no custom file was merged into what is there).
CR_SUMS=""; CR_FILE=""; CR_WARNS=""; CR_BODY_SUM=""; CR_TIME=""
custom_record() { # <synapse|element|bridge:<name>>
  local cur n rec
  CR_SUMS=""; CR_FILE=""; CR_WARNS=""; CR_BODY_SUM=""; CR_TIME=""
  if [ "${1%%:*}" = bridge ]; then
    # (A bridge's: the custom file's digest and the warnings, bridge_record_put.)
    rec="$(bridge_record_file "${1#bridge:}")"
    [ -f "$rec" ] && [ ! -L "$rec" ] || return 1
    cur="$(cat -- "$rec")" || return 1
    CR_SUMS=-
    CR_FILE="$(sed -n 's/^file //p' <<<"$cur" | head -1)"
    CR_WARNS="$(sed -n 's/^warning //p' <<<"$cur")"
  elif [ "$1" = synapse ]; then
    rec="$DATA_DIR/synapse/homeserver.yaml"
    svc_test "$rec" && svc_read "$rec" cur || return 1
    # (The header: its first lines, comments; the YAML Synapse reads after it.)
    n="$(printf '%s' "$cur" | awk '!/^#/ { exit } { n++ } END { print n + 0 }')"
    CR_SUMS="$(printf '%s' "$cur" | head -n "$n" | sed -n 's/^# custom: //p' | head -1)"
    [ -n "$CR_SUMS" ] || return 1
    CR_FILE="$(printf '%s' "$cur" | head -n "$n" | sed -n 's/^# custom file: //p' | head -1)"
    CR_WARNS="$(printf '%s' "$cur" | head -n "$n" | sed -n 's/^# custom warning: //p')"
    CR_BODY_SUM="$(printf '%s' "$cur" | tail -n +"$((n + 1))" | sha256sum | cut -c1-64)"
  elif [ "${1%%:*}" = client ]; then
    local _cn="${1#client:}"
    rec="$DATA_DIR/clients/$_cn/custom.checked"
    [ -f "$rec" ] && [ ! -L "$rec" ] && [ -f "$DATA_DIR/clients/$_cn/config.json" ] || return 1
    cur="$(cat -- "$rec")" || return 1
    CR_SUMS="$(sed -n '1p' <<<"$cur")"
    CR_FILE="$(sed -n 's/^file //p' <<<"$cur" | head -1)"
    CR_WARNS="$(sed -n 's/^warning //p' <<<"$cur")"
    CR_BODY_SUM="$(sha256sum < "$DATA_DIR/clients/$_cn/config.json" | cut -c1-64)"
  else
    rec="$DATA_DIR/element/custom.checked"
    [ -f "$rec" ] && [ ! -L "$rec" ] && [ -f "$DATA_DIR/element/config.json" ] || return 1
    cur="$(cat -- "$rec")" || return 1
    CR_SUMS="$(sed -n '1p' <<<"$cur")"
    CR_FILE="$(sed -n 's/^file //p' <<<"$cur" | head -1)"
    CR_WARNS="$(sed -n 's/^warning //p' <<<"$cur")"
    CR_BODY_SUM="$(sha256sum < "$DATA_DIR/element/config.json" | cut -c1-64)"
  fi
  CR_TIME="$(stat -c %Y -- "$rec" 2>/dev/null)" || CR_TIME=""
  return 0
}

# The custom files checked, writing nothing: by 'up' and the commands that
# render (prepare) before anything is written, by update and rollback with
# the Synapse they would change to (<image>) before the versions change, by
# restore with the archive's before anything is replaced: custom/synapse.yaml
# with <image>, custom/element.json, and the web client's pictures
# (custom/element-assets, ELEMENT_LOGO, ELEMENT_BACKGROUND). Nothing to do
# for a file that is not there.
custom_check_image() { # <image> <then>
  local base
  # (On a first install, which has no signing key yet, render_synapse alone
  # checks custom/synapse.yaml.)
  if [ -f "$SECRETS_DIR/signing.key" ] && custom_read synapse.yaml; then
    base="$(synapse_yaml && echo .)" || exit
    custom_merge synapse "${base%.}" "$1" check "$2"
  fi
  element_assets_check "$2"
  if [ "$ENABLE_ELEMENT" = true ] && custom_read element.json; then
    base="$(element_json && echo .)" || exit
    custom_merge element "${base%.}" "$1" check "$2"
  elif custom_read element.json; then
    # (The web client is not run: the file is checked for what it may hold,
    # as a bridge's that is switched off is, and is not used.)
    custom_merge element "{}" "$1" form "$2"
  fi
  local _c
  for _c in $EXTRA_CLIENTS; do
    if client_enabled "$_c" && custom_read "$_c.json"; then
      base="$(client_json "$_c" && echo .)" || exit
      custom_merge "client:$_c" "${base%.}" "$1" check "$2"
    elif custom_read "$_c.json"; then
      custom_merge "client:$_c" "{}" "$1" form "$2"
    fi
  done
  # The bridges' files, for their form (custom_merge form: without the
  # bridge's config, which is built at 'up', bridge_build, and checked
  # there whole): every one, a bridge's that is switched off too; one in
  # effect as it is (its record) is checked by the build alone.
  local names b
  names="$(custom_bridge_files)" || exit
  for b in $names; do
    case " $BRIDGES " in *" $b "*)
      [ "$CUSTOM_FORCE" = 1 ] || ! custom_record "bridge:$b" || [ "$CR_FILE" != "$(sha256sum < "$CUSTOM_DIR/bridges/$b.yaml" | cut -c1-64)" ] || continue ;;
    esac
    custom_read "bridges/$b.yaml" || continue
    custom_merge "bridge:$b" "" "$1" form "$2"
  done
}

# The bridges custom/bridges holds a file for, one per line (custom_tree
# first): each file there is named after a bridge of KNOWN_BRIDGES,
# <name>.yaml; anything else is refused, naming it (a file under another
# name would be no bridge's, and silently not used).
custom_bridge_files() {
  local d="$CUSTOM_DIR/bridges" f n bad=""
  custom_tree || return 0
  [ -e "$d" ] || return 0
  [ -d "$d" ] || die "$d is not a folder: custom/bridges holds a file for each bridge, <name>.yaml (docs/customizing.md)"
  for f in "$d"/* "$d"/.[!.]* "$d"/..?*; do
    [ -e "$f" ] || continue
    n="${f##*/}"
    if [ -f "$f" ] && [ "${n%.yaml}.yaml" = "$n" ]; then
      case " $KNOWN_BRIDGES " in *" ${n%.yaml} "*) echo "${n%.yaml}"; continue ;; esac
    fi
    bad+="$(printf '\n    custom/bridges/%s' "$n" | LC_ALL=C cat -v)"
  done
  [ -z "$bad" ] || die "custom/bridges holds a file for each bridge, named <name>.yaml after one of these: $KNOWN_BRIDGES. These are not:$bad"
}

# Whether the file on disk (homeserver.yaml, config.json) was made with
# custom/<kind's file> as it is now, from the record of the last merge
# (custom_record), without a container. CS_STATE: none (no custom file, and
# none merged), applied, changed (changed since, or there and never merged
# into what is on disk: refused, say), removed (merged, and not there any
# more).
CS_STATE=""
custom_state() { # <synapse|element|client:<name>|bridge:<name>>
  local f
  case "$1" in
    synapse) f="$CUSTOM_DIR/synapse.yaml" ;;
    element) f="$CUSTOM_DIR/element.json" ;;
    client:*) f="$CUSTOM_DIR/${1#client:}.json" ;;
    *) f="$CUSTOM_DIR/bridges/${1#bridge:}.yaml" ;;
  esac
  if custom_record "$1"; then
    if [ ! -f "$f" ]; then CS_STATE=removed
    elif [ "$(sha256sum < "$f" | cut -c1-64)" = "$CR_FILE" ]; then CS_STATE=applied
    else CS_STATE=changed; fi
  elif [ -f "$f" ]; then CS_STATE=changed
  else CS_STATE=none; fi
}

# Whether custom/element-assets is what the web client serves (the copies in
# DATA_DIR/element/custom, render_element_assets): 0 when it is.
custom_assets_same() {
  local f d="$DATA_DIR/element/custom"
  for f in "$CUSTOM_ASSETS"/*; do
    [ ! -f "$f" ] || cmp -s -- "$f" "$d/${f##*/}" || return 1
  done
  for f in "$d"/*; do
    [ ! -e "$f" ] || [ -f "$CUSTOM_ASSETS/${f##*/}" ] || return 1
  done
}

custom_time_words() { # <seconds>: "2026-12-04 10:20 UTC (3 hours ago)"
  local t; t="$(date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || return 0
  echo "$(backup_time_words "$t") ($(backup_age_words "$t") ago)"
}

# doctor's part on the custom files: which are in effect, from the records
# of their last merges (custom_record; no container), with the warnings of
# those merges. A custom file changed since the last 'up', or refused by
# it (then it is not in effect either), fails, and so do files of
# custom/element-assets the web client does not serve as they are. Adds to
# cmd_doctor's ok/bad counters.
doctor_custom() {
  local why kind f rel w n=0 total=0 said=0 lines=() wn=0 wk seen kinds="element" b
  ! hs_is_synapse || kinds="synapse $kinds"
  CK_SECTION=custom
  echo
  echo "Custom files ($CUSTOM_DIR, docs/customizing.md):"
  # (What custom/ may not hold stops every command that reads it.)
  why="$( (custom_tree && custom_bridge_files >/dev/null) 2>&1 )" || true
  if [ -n "$why" ]; then
    mapfile -t lines < <(printf '%s\n' "${why#error: }" | sed -e '2,$s/^ *//')
    ck FAIL custom-folder "${lines[@]}"
    return 0
  fi
  # (Additional web clients: their custom JSON file or merge record.)
  local _c
  for _c in $EXTRA_CLIENTS; do
    [ ! -e "$CUSTOM_DIR/$_c.json" ] && [ ! -e "$DATA_DIR/clients/$_c/custom.checked" ] || kinds="$kinds client:$_c"
  done
  # (A bridge's: its file, or the record of one in effect.)
  for b in $KNOWN_BRIDGES; do
    [ ! -e "$CUSTOM_DIR/bridges/$b.yaml" ] && [ ! -e "$(bridge_record_file "$b")" ] || kinds="$kinds bridge:$b"
  done
  for kind in $kinds; do
    case "$kind" in
      synapse) rel=custom/synapse.yaml ;;
      element) rel=custom/element.json ;;
      client:*) rel="custom/${kind#client:}.json" ;;
      *) rel="custom/bridges/${kind#bridge:}.yaml" ;;
    esac
    f="$CUSTOM_DIR/${rel#custom/}"
    if [ "${kind%%:*}" = client ]; then
      _c="${kind#client:}"
      if ! client_enabled "$_c"; then
        [ ! -e "$f" ] || { CK_SUBJECT="$rel" ck note custom-file "$rel is not used: ENABLE_${_c^^}=false"; said=1; }
        continue
      fi
    fi
    if [ "${kind%%:*}" = bridge ]; then
      case " $BRIDGES " in *" ${kind#bridge:} "*) ;; *)
        b="${kind#bridge:}"
        [ ! -e "$f" ] || { CK_SUBJECT="$rel" ck note custom-file "$rel is not used: BRIDGE_${b^^} is not true"; said=1; }
        continue ;;
      esac
    fi
    if [ "$kind" = element ] && [ "$ENABLE_ELEMENT" != true ]; then
      [ ! -e "$f" ] || { CK_SUBJECT="$rel" ck note custom-file "$rel is not used: ENABLE_ELEMENT=false"; said=1; }
      continue
    fi
    SVC_SOFT=1 custom_state "$kind"
    [ "$CS_STATE" = none ] || said=1
    case "$CS_STATE" in
      applied)
        CK_SUBJECT="$rel" ck ok custom-file "$rel ($(backup_size_words "$(stat -c %s -- "$f")")) is in effect$([ -z "$CR_TIME" ] || echo ", merged $(custom_time_words "$CR_TIME")")"
        seen=" "
        while IFS= read -r w; do
          [ -n "$w" ] || continue
          # (Its subject: the file and the key the warning is about, the
          # first word after the line number, or the setting Synapse does
          # not know; a second warning about one key gets " 2".)
          wk="${w#line *: }"; wk="${wk#Synapse does not know the setting }"; wk="${wk%% *}"
          wn=1; while [[ $seen == *" $wk#$wn "* ]]; do wn=$((wn + 1)); done; seen+="$wk#$wn "
          [ "$wn" = 1 ] || wk="$wk $wn"
          case "$w" in
            "line "*) CK_SUBJECT="$rel $wk" ck hint custom-file-warning "$rel $w" ;;
            *) CK_SUBJECT="$rel $wk" ck hint custom-file-warning "$rel: $w" ;;
          esac
        done <<<"$CR_WARNS" ;;
      changed)
        if [ -n "$CR_SUMS" ]; then w="$rel changed since the last 'eigenmatrix up' and is not in effect:"
        else w="$rel is not in effect:"; fi
        CK_SUBJECT="$rel" ck FAIL custom-file "$w" "check it with 'eigenmatrix config check', then apply it with 'eigenmatrix up'" ;;
      removed)
        CK_SUBJECT="$rel" ck FAIL custom-file "$rel is gone but still in effect: 'eigenmatrix up' takes it out" ;;
    esac
  done
  if [ -e "$CUSTOM_ASSETS" ] && [ "$ENABLE_ELEMENT" != true ]; then
    ck note custom-assets "custom/element-assets is not used: ENABLE_ELEMENT=false"; said=1
  elif [ -d "$CUSTOM_ASSETS" ] || [ -n "$(ls -A "$DATA_DIR/element/custom" 2>/dev/null)" ]; then
    said=1
    for f in "$CUSTOM_ASSETS"/*; do
      [ -f "$f" ] || continue
      n=$((n + 1)); total=$((total + $(stat -c %s -- "$f")))
    done
    if ! custom_assets_same; then
      ck FAIL custom-assets "custom/element-assets changed since the last 'eigenmatrix up': the web client serves its" \
        "files as they were then. Check them with 'eigenmatrix config check', then run 'eigenmatrix up'"
    else
      ck ok custom-assets "custom/element-assets: $n file(s), $(backup_size_words "$total") in all, served as they are"
    fi
  fi
  [ "$said" = 1 ] || ck ok custom-none "none: the homeserver, the web client and the bridges run with what eigenmatrix generates"
  return 0
}

