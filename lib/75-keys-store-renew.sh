# shellcheck shell=bash
# ------------------------------------------------------------------ keys ----
#
# Encryption, with age (https://age-encryption.org, the format specified at
# age-encryption.org/v1): public-key encryption of a stream in 64 KiB chunks,
# each authenticated (ChaCha20-Poly1305), with the end of the stream marked,
# so a changed, reordered or cut-off archive fails to decrypt instead of
# giving wrong data. A key pair is an "identity" (the private key,
# AGE-SECRET-KEY-1..., one line) and its "recipient" (the public key,
# age1...). Writing an encrypted file needs only recipients, so the server can
# encrypt unattended without holding anything that opens what it wrote.
#
# The rule, for backups and for anything later encrypted the same way: off
# until the operator creates a key ('eigenmatrix backup-key create'), which can
# be done at any time; nothing is generated silently, and the private key is
# shown (or saved where the operator says) at that moment only.
#
# The age program is the official static release build, pinned by version and
# SHA-256 below and fetched once from its GitHub release into .tools/ next to
# eigenmatrix (there is no official container image). Without network access, an
# 'age' already on PATH is used instead. Anything eigenmatrix encrypts can also
# be opened by hand with any age implementation (docs/backups.md).

AGE_VERSION=v1.3.2
AGE_SHA256_amd64=cbe24006683f8eb669266162894b9a522a1af52f2665fbc63a4bb032ed26ac10
AGE_SHA256_arm64=6b8dc4333c53a5a57c9e5834e3a48f92605d7154014cd07269ff3327db5d37f4
AGE_SHA256_arm=0ceba62c92701b30b3336abf064714c1a6ea5fa0c75ee367ce36d4f9c0f8e6ce
AGE_TOOLS_DIR="$SELF_DIR/.tools"
AGE_MAGIC="age-encryption.org/v1"
AGE=""; AGE_KEYGEN=""      # the programs, once age_tool found them
AGE_ID_FILE=""; AGE_ID_KEY=""   # the identity in use: a file, or a key held in memory only

age_arch() {
  case "$(uname -m)" in
    x86_64|amd64) echo amd64 ;;
    aarch64|arm64) echo arm64 ;;
    armv6l|armv7l) echo arm ;;
    *) return 1 ;;
  esac
}

# Find age and age-keygen: the pinned release build (fetched and checked on
# first use), else ones on PATH. Sets AGE and AGE_KEYGEN.
age_tool() {
  [ -z "$AGE" ] || return 0
  local arch want dir url tmp
  if arch="$(age_arch)"; then
    want="AGE_SHA256_$arch"; want="${!want}"
    dir="$AGE_TOOLS_DIR/age-$AGE_VERSION-linux-$arch"
    if [ ! -x "$dir/age" ] || [ ! -x "$dir/age-keygen" ]; then
      url="https://github.com/FiloSottile/age/releases/download/$AGE_VERSION/age-$AGE_VERSION-linux-$arch.tar.gz"
      info "fetching age $AGE_VERSION (the encryption tool) from $url"
      # Its folders and programs: readable and runnable by all (a eigenmatrix run
      # by another user may use them), changeable by their owner only, as the
      # rest of the checkout must be.
      if mkdir -p "$AGE_TOOLS_DIR" && chmod 755 "$AGE_TOOLS_DIR" && tmp="$(mktemp -d "$AGE_TOOLS_DIR/.fetch.XXXXXX")"; then
        if curl -fsSL --retry 2 -m 300 -o "$tmp/age.tar.gz" "$url" \
           && [ "$(sha256sum < "$tmp/age.tar.gz" | cut -c1-64)" = "$want" ] \
           && tar -xzf "$tmp/age.tar.gz" -C "$tmp" --no-same-owner age/age age/age-keygen \
           && chmod 755 "$tmp/age" "$tmp/age/age" "$tmp/age/age-keygen"; then
          rm -rf "$dir"; mv "$tmp/age" "$dir" || true
        else
          warn "could not fetch age $AGE_VERSION, or its SHA-256 was not $want"
        fi
        rm -rf "$tmp"
      fi
    fi
    if [ -x "$dir/age" ] && [ -x "$dir/age-keygen" ]; then
      AGE="$dir/age"; AGE_KEYGEN="$dir/age-keygen"; return 0
    fi
  fi
  if command -v age >/dev/null 2>&1 && command -v age-keygen >/dev/null 2>&1; then
    AGE="$(command -v age)"; AGE_KEYGEN="$(command -v age-keygen)"
    warn "using $AGE ($("$AGE" --version 2>/dev/null || echo 'unknown version')) from PATH instead of the pinned age $AGE_VERSION"
    return 0
  fi
  die "the encryption tool age is not available. eigenmatrix fetches age $AGE_VERSION from github.com on first use; without network access, install age (1.1 or later) so that 'age' and 'age-keygen' are on PATH, or copy $AGE_TOOLS_DIR from another machine. See docs/backups.md"
}

# Is the file an age file (binary, or ASCII-armoured)?
is_age_file() { # <file>
  local head; head="$(head -c 34 "$1" 2>/dev/null | tr -d '\0')" || return 1
  case "$head" in "$AGE_MAGIC"*|"-----BEGIN AGE ENCRYPTED FILE-----") return 0 ;; esac
  return 1
}

# What is in <folder> copied into <into> (which exists), modes, owners and
# times kept, by tar, which walks the folders itself and never follows a
# link, in any folder on the way: a service that can write in <folder> (a
# bridge's folder in the secrets folder) may put a link in place of a
# folder while it is copied, which cp -a would follow on the way to the
# files below it. tar's exit 1 (a file changed while it was read) is not a
# failure.
tar_copy() { # <folder> <into>
  ( set -o pipefail; { tar -C "$1" -cf - . || [ "$?" = 1 ]; } | tar -C "$2" -xpf - )
}

# Is <path> inside <dir> (or <dir> itself)? Neither needs to exist.
path_inside() { # <path> <dir>
  local p d; p="$(realpath -m -- "$1")"; d="$(realpath -m -- "$2")"
  case "$p/" in "$d"/*) return 0 ;; esac
  return 1
}

# The recipients backups are encrypted to, one per line (BACKUP_ENCRYPT_TO:
# public keys, or a recipients file with one per line and # comments).
backup_recipients() {
  local r
  case "$BACKUP_ENCRYPT_TO" in
    "") return 0 ;;
    /*) [ -r "$BACKUP_ENCRYPT_TO" ] || die "BACKUP_ENCRYPT_TO names $BACKUP_ENCRYPT_TO, which cannot be read"
        sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$BACKUP_ENCRYPT_TO" | grep -v -e '^#' -e '^$' || true ;;
    *) for r in $BACKUP_ENCRYPT_TO; do echo "$r"; done ;;
  esac
}
backup_recipients_file() { case "$BACKUP_ENCRYPT_TO" in /*) return 0 ;; esac; return 1; }

# age's arguments for them, left in AGE_TO.
AGE_TO=()
backup_recipient_args() {
  local r
  AGE_TO=()
  if backup_recipients_file; then AGE_TO=(-R "$BACKUP_ENCRYPT_TO"); return 0; fi
  for r in $BACKUP_ENCRYPT_TO; do AGE_TO+=(-r "$r"); done
}

# Which key opens an archive: --identity FILE (or - for standard input),
# else BACKUP_IDENTITY, else typed or pasted at the terminal (kept in memory,
# never written). Sets AGE_ID_FILE or AGE_ID_KEY; fails if there is none.
key_identity() { # <--identity value, may be empty>
  local key=""
  AGE_ID_FILE=""; AGE_ID_KEY=""
  if [ "$1" = - ]; then
    # A key file's content (comments and all) or the bare key line.
    key="$(grep -E '^[[:space:]]*AGE-SECRET-KEY-' | tr -d ' \t\r')" || die "no age private key (AGE-SECRET-KEY-...) on standard input"
    AGE_ID_KEY="$key"; return 0
  elif [ -n "$1" ]; then
    [ -r "$1" ] || die "cannot read the key file $1"
    AGE_ID_FILE="$1"; return 0
  elif [ -n "${BACKUP_IDENTITY:-}" ]; then
    [ -r "$BACKUP_IDENTITY" ] || die "BACKUP_IDENTITY names $BACKUP_IDENTITY, which cannot be read (give the key with --identity FILE instead)"
    AGE_ID_FILE="$BACKUP_IDENTITY"; return 0
  elif [ -t 0 ]; then
    echo "This archive is encrypted. Paste the backup key (AGE-SECRET-KEY-...) and press Enter;" >&2
    echo "it is not shown, and not written anywhere." >&2
    IFS= read -rs key || true
    echo >&2
  else
    return 1
  fi
  key="${key//[[:space:]]/}"
  case "$key" in AGE-SECRET-KEY-*) ;; *) die "that is not an age private key (it starts with AGE-SECRET-KEY-)" ;; esac
  AGE_ID_KEY="$key"
}

key_needed_message() {
  echo "$1 is encrypted, and no key to open it was given. Use --identity FILE (or --identity - to read it from standard input), set BACKUP_IDENTITY in config.env to a file that holds it, or run this at a terminal to paste it"
}

# Decrypt with the identity key_identity chose; age's arguments follow.
age_decrypt() {
  if [ -n "$AGE_ID_KEY" ]; then
    "$AGE" -d -i <(printf '%s\n' "$AGE_ID_KEY") "$@"
  else
    "$AGE" -d -i "$AGE_ID_FILE" "$@"
  fi
}

# The public keys of the identity in use, one per line; nothing if they
# cannot be worked out (a passphrase-protected key file, an SSH key).
identity_recipients() {
  if [ -n "$AGE_ID_KEY" ]; then
    "$AGE_KEYGEN" -y <(printf '%s\n' "$AGE_ID_KEY") 2>/dev/null || true
  else
    "$AGE_KEYGEN" -y "$AGE_ID_FILE" 2>/dev/null || true
  fi
}

# What a failed decryption means, from age's error message.
age_failure() { # <archive> <age's error output>
  case "$2" in
    *"no identity matched"*)
      echo "the key does not open $1: it was encrypted to other keys (a different key, or one replaced since), or its header is damaged. Nothing was changed" ;;
    *"failed to read header"*|*"unexpected intro"*)
      echo "$1 is not a readable age file (its header is damaged). Nothing was changed" ;;
    *"malformed secret key"*|*"failed to read"*"identity"*|*"reading \""*)
      echo "the key could not be read: $(echo "$2" | grep -m1 'error:' | sed 's/^age: error: //')" ;;
    *)
      echo "$1 is damaged, cut short or was changed after it was written: decryption stopped at a part that does not authenticate ($(echo "$2" | grep -m1 'error:' | sed 's/^age: error: //')). Nothing was changed" ;;
  esac
}

# State about backup keys, in DATA_DIR (not secret, never archived):
#   encrypted <time>                    a backup was encrypted (encryption is on)
#   checked <time> <recipient> <file>   a key opened that archive completely
#                                       (recipient "unknown" if it could not be
#                                       worked out from the key)
#   hint <where>                        the one-time recommendation was shown
#   declined <time>                     backup encryption was declined during
#                                       'eigenmatrix setup' (silences reminders)
bk_state_has() { [ -f "$BACKUP_KEYS_STATE" ] && grep -q "^$1" "$BACKUP_KEYS_STATE"; }
# Pending declined marker written beside config.env by 'setup' before DATA_DIR
# exists (moved into DATA_DIR/backup-keys.state on the first 'up' or 'init').
backup_enc_declined_file() {
  local f; f="$(realpath -m -- "$CONFIG_FILE")"
  echo "$(dirname -- "$f")/.$(basename -- "$f").backup-enc-declined"
}
bk_declined_marker_ok() { # <path>
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  if [ "$(id -u)" = 0 ]; then
    [ "$(stat -c %u -- "$1" 2>/dev/null || true)" = 0 ] || return 1
  fi
  return 0
}
bk_encryption_declined() {
  bk_state_has declined || bk_declined_marker_ok "$(backup_enc_declined_file)"
}
bk_promote_declined() {
  [ "$CMD_READS_ONLY" = 0 ] && [ -z "$PLAN_SHADOW" ] && [ -d "$DATA_DIR" ] || return 0
  local f ts=""
  f="$(backup_enc_declined_file)"
  if [ -n "$BACKUP_ENCRYPT_TO" ]; then
    bk_state_drop declined
    ! bk_declined_marker_ok "$f" || rm -f -- "$f"
    return 0
  fi
  bk_declined_marker_ok "$f" || return 0
  ts="$(head -c 256 -- "$f" 2>/dev/null | awk '$1 == "declined" && $2 != "" { print $2; exit }' || true)"
  [[ $ts =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  bk_state_has declined || bk_state_add "declined $ts"
  rm -f -- "$f"
}
bk_state_add() {
  [ -d "$DATA_DIR" ] || return 0
  { [ ! -f "$BACKUP_KEYS_STATE" ] || cat "$BACKUP_KEYS_STATE"; echo "$*"; } | write_file "$BACKUP_KEYS_STATE"
}
bk_state_drop() { # <prefix>
  [ -f "$BACKUP_KEYS_STATE" ] || return 0
  local keep rc=0; keep="$(grep -v "^$1" "$BACKUP_KEYS_STATE")" || rc=$?
  [ "$rc" -le 1 ] || die "cannot read $BACKUP_KEYS_STATE"
  if [ -n "$keep" ]; then printf '%s\n' "$keep" | write_file "$BACKUP_KEYS_STATE"; else rm -f "$BACKUP_KEYS_STATE"; fi
}
# A key (<recipient>, or "unknown") opened <archive> completely: its line
# replaces the one it had, so the file keeps one per key.
bk_state_checked() { # <recipient> <archive>
  local keep=""
  [ ! -f "$BACKUP_KEYS_STATE" ] || keep="$(awk -v r="$1" '!($1 == "checked" && $3 == r)' "$BACKUP_KEYS_STATE")" || die "cannot read $BACKUP_KEYS_STATE"
  [ -d "$DATA_DIR" ] || return 0
  { [ -z "$keep" ] || printf '%s\n' "$keep"; echo "checked $(date -u +%Y-%m-%dT%H:%M:%SZ) $1 $(basename "$2")"; } | write_file "$BACKUP_KEYS_STATE"
}

# The newest check recorded for one of the current recipients: "<time> <file>".
bk_last_check() {
  [ -f "$BACKUP_KEYS_STATE" ] || return 0
  local recips; recips=" $(backup_recipients | words) "
  awk -v r="$recips" '$1 == "checked" && (index(r, " " $3 " ") || $3 == "unknown") { t = $2; f = $4 } END { if (t) print t, f }' "$BACKUP_KEYS_STATE"
}

# Set one setting in config.env, keeping the rest of the file, its mode and
# owner: the line that sets it is replaced, or the line is added.
config_put() { # <name> <value>
  local name="$1" value="$2" tmp line src re ok=1
  src="$(setting_source "$name")"
  case "$src" in "$CONFIG_FILE"|"eigenmatrix's default") ;; *) die "$name is set in $src, so eigenmatrix does not change it; set $name=\"$value\" there yourself" ;; esac
  line="$name=\"$value\""
  re="^[[:space:]]*(export[[:space:]]+)?$name="
  local cf; cf="$(settings_file_real "$CONFIG_FILE")"
  tmp="$(mktemp "$cf.XXXXXX")" || die "cannot write next to $cf"
  if grep -Eq "$re" "$cf"; then
    awk -v re="$re" -v line="$line" '$0 ~ re { if (!done) print line; done = 1; next } { print }' "$cf" > "$tmp" || ok=0
  elif grep -Eq "^#[[:space:]]*$name=" "$cf"; then
    awk -v re="^#[[:space:]]*$name=" -v line="$line" '{ print } $0 ~ re && !done { print line; done = 1 }' "$cf" > "$tmp" || ok=0
  else
    { cat "$cf" && printf '\n%s\n' "$line"; } > "$tmp" || ok=0
  fi
  [ "$ok" = 1 ] || { rm -f "$tmp"; die "could not write the new $cf (is the disk full?); $cf is unchanged"; }
  chmod --reference="$cf" "$tmp" 2>/dev/null || chmod 600 "$tmp"
  chown --reference="$cf" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$cf" || { rm -f "$tmp"; die "cannot update $cf"; }
  printf -v "$name" '%s' "$value"
  info "set $name in $CONFIG_FILE"
}

# Remove the line that sets a setting from the settings file that sets it,
# keeping the rest of the file (comments too), its mode and owner. A value
# eigenmatrix cannot see the end of on its line (a quote left open) is left
# to the operator, as is one with more after it (a ';' and another
# setting): checked before anything is written (settings_file_removable).
settings_file_remove() { # <name> <file>
  local name="$1" file tmp re
  file="$(settings_file_real "$2")"
  settings_file_removable "$name" "$2"
  re="^[[:space:]]*(export[[:space:]]+)?$name="
  tmp="$(mktemp "$file.XXXXXX")" || die "cannot write next to $file"
  grep_into "$tmp" -Ev "$re" "$file" \
    || { rm -f "$tmp"; die "could not write the new $file (is the disk full?); $file is unchanged and still sets $name"; }
  chmod --reference="$file" "$tmp" 2>/dev/null || chmod 600 "$tmp"
  chown --reference="$file" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$file" || { rm -f "$tmp"; die "cannot update $file"; }
  SECRET_FILE_VALUE[$name]=""
  CONFIG_NAMES="${CONFIG_NAMES/ $name / }"; INTEGRATION_NAMES="${INTEGRATION_NAMES/ $name / }"
  info "removed $name from $2$([ "$file" = "$2" ] || echo " (a link to $file, where it was)")"
  secret_setting_leftovers "$name" "$2"
}
settings_file_removable() { # <name> <file>
  local name="$1" file re line v n=0
  file="$(settings_file_real "$2")"
  local dq='^"([^"\\]|\\.)*"[[:space:]]*(#.*)?$' sq="^'[^']*'[[:space:]]*(#.*)?\$" plain='^[^"'"'"'\\[:space:];&|<>()`]*[[:space:]]*(#.*)?$'
  re="^[[:space:]]*(export[[:space:]]+)?$name="
  while IFS= read -r line; do
    [[ $line =~ $re ]] || continue
    n=$((n + 1))
    v="${line#*=}"
    case "$v" in
      \"*) [[ $v =~ $dq ]] ;;
      \'*) [[ $v =~ $sq ]] ;;
      *) [[ $v =~ $plain ]] ;;
    esac || die "the line that sets $name in $file does not end where eigenmatrix can tell; remove it from $file yourself"
  done < "$file"
  [ "$n" -gt 0 ] || die "internal error: $name is not set in $file"
}

# A settings file is changed where it really is: a link to it (config.env
# kept elsewhere, say) stays a link, and the file it names is rewritten,
# keeping its mode and owner. (bash reads it through the link anyway.)
settings_file_real() { # <file>
  local real
  [ -L "$1" ] || { echo "$1"; return 0; }
  real="$(readlink -f -- "$1")" && [ -f "$real" ] || die "$1 is a link to $(readlink -- "$1"), which is not a file eigenmatrix can change; change it yourself"
  echo "$real"
}

# Old values of a secret setting that stay readable in a settings file after
# its line went: lines that set it but are commented out (an example's empty
# value or 'change-me' aside), and the copies restore keeps of the archive's
# settings files (<file>.from-backup). Named, never shown. Prints
# '<file>: <NAME>' per file; with <file>, only for that settings file, and
# says so (secrets set and move).
secret_setting_leftovers() { # <NAME> [<file>]
  local name="$1" f found=""
  local files=("$CONFIG_FILE" "$INTEGRATIONS_FILE")
  [ -z "${2:-}" ] || files=("$2")
  for f in "${files[@]}" "${files[@]/%/.from-backup}"; do
    [ -f "$f" ] || continue
    case "$f" in
      *.from-backup) grep -Eq "^[[:space:]]*#?[[:space:]]*(export[[:space:]]+)?$name=[\"']?[^\"'[:space:]#]" "$f" || continue ;;
      *) grep -E "^[[:space:]]*#[[:space:]]*(export[[:space:]]+)?$name=[\"']?[^\"'[:space:]#]" "$f" | grep -vEq "$name=[\"']?change-me[\"']?[[:space:]]*$" || continue ;;
    esac
    found="$found$f: $name"$'\n'
  done
  [ -n "$found" ] || return 0
  if [ -n "${2:-}" ]; then
    while IFS= read -r f; do
      [ -z "$f" ] || warn "${f%%: *} still has a value of ${f##*: } that is not in use but readable: $(case "$f" in *.from-backup:*) echo "the copy restore kept of the archive's settings file" ;; *) echo "a line that sets it, commented out" ;; esac). Remove it yourself if it is a secret"
    done <<<"$found"
  else
    printf '%s' "$found"
  fi
}

# Would age accept this list of recipients together? (It refuses to mix
# post-quantum and classic keys, and malformed ones.) Prints age's reason.
recipients_ok() { # <recipient>...
  local args=() r
  for r in "$@"; do args+=(-r "$r"); done
  printf '' | "$AGE" -e "${args[@]}" 2>&1 >/dev/null | grep -m1 'error:' | sed 's/^age: error: //'
  [ "${PIPESTATUS[1]}" = 0 ]
}

# Check that the private key may live at <file>: not inside DATA_DIR or
# BACKUP_DIR, whose contents are copied to the same places the backups go.
identity_place_problem() { # <file>
  if path_inside "$1" "$DATA_DIR"; then echo "inside DATA_DIR ($DATA_DIR)"
  elif path_inside "$1" "$BACKUP_DIR"; then echo "inside BACKUP_DIR ($BACKUP_DIR)"
  fi
}

BACKUP_KEY_USAGE="usage: eigenmatrix backup-key <command>
  backup-key                       show the keys backups are encrypted to, and when one was last checked
  backup-key create [--save FILE] [--add|--replace] [--pq]
                                   make a key pair: new backups are encrypted to its public key; the
                                   private key is shown once (or written to FILE, outside DATA_DIR and
                                   BACKUP_DIR). --add: in addition to the keys there are; --replace:
                                   instead of them (rotation); --pq: a post-quantum hybrid key
  backup-key add <public key>      also encrypt to a public key made elsewhere (age1...)
  backup-key check [--identity FILE] [ARCHIVE]
                                   prove a key opens the newest (or the given) encrypted archive,
                                   reading all of it, without restoring anything
  backup-key off                   stop encrypting backups (asks no question; says what it means)
See docs/backups.md."

cmd_backup_key() {
  local sub="${1:-show}"; [ $# -gt 0 ] && shift
  case "$sub" in
    show|status) backup_key_show "$@" ;;
    create) backup_key_create "$@" ;;
    add)    backup_key_add "$@" ;;
    check)  backup_key_check "$@" ;;
    off)    backup_key_off "$@" ;;
    -h|--help|help) echo "$BACKUP_KEY_USAGE" ;;
    *) echo "$BACKUP_KEY_USAGE" >&2; die "unknown backup-key command: $sub" ;;
  esac
}

backup_key_show() {
  [ $# = 0 ] || die "$BACKUP_KEY_USAGE"
  local r n=0 last
  if [ -z "$BACKUP_ENCRYPT_TO" ] && store_on; then
    echo "Backups have no key of their own (BACKUP_ENCRYPT_TO is empty). As the secrets are kept encrypted,"
    echo "they are encrypted to the key of the secrets store ('eigenmatrix secrets'). To give them one, kept elsewhere:"
    echo "  eigenmatrix backup-key create"
    return 0
  fi
  if [ -z "$BACKUP_ENCRYPT_TO" ]; then
    if bk_encryption_declined; then
      echo "Backups are not encrypted (BACKUP_ENCRYPT_TO is empty; declined during setup)."
      echo "To encrypt from the next backup on, run at any time:"
    else
      echo "Backups are not encrypted (BACKUP_ENCRYPT_TO is empty)."
      echo "Each archive holds every secret of the server in readable form. To encrypt from the next backup on:"
    fi
    echo "  eigenmatrix backup-key create"
    return 0
  fi
  echo "Backups are encrypted to:"
  while IFS= read -r r; do n=$((n + 1)); echo "  ${r:0:24}...${r: -8}"; done < <(backup_recipients)
  ! backup_recipients_file || echo "  (from $BACKUP_ENCRYPT_TO)"
  [ "$n" -gt 0 ] || echo "  (no key: BACKUP_ENCRYPT_TO names a file with none, so backups fail)"
  if [ -n "$BACKUP_IDENTITY" ]; then
    echo "Private key kept on this server: $BACKUP_IDENTITY"
    local where; where="$(identity_place_problem "$BACKUP_IDENTITY")"
    [ -z "$where" ] || echo "  warning: it is $where, so it is copied along with what it protects; move it"
    [ -r "$BACKUP_IDENTITY" ] || echo "  warning: it cannot be read"
  else
    echo "Private key: not on this server (BACKUP_IDENTITY is empty); restore and check ask for it"
  fi
  last="$(bk_last_check)"
  if [ -n "$last" ]; then echo "Last check: a key opened ${last#* } on ${last%% *}"
  else echo "Last check: none yet. Run 'eigenmatrix backup-key check' with the key you keep, after a backup"; fi
}

backup_key_create() {
  local save="" mode=new pq=0 cur=() new=() key pub secret ans tries=0 where
  while [ $# -gt 0 ]; do
    case "$1" in
      --save) [ $# -ge 2 ] || die "--save needs a file name"; save="$2"; shift ;;
      --save=*) save="${1#--save=}" ;;
      --add) mode=add ;;
      --replace) mode=replace ;;
      --pq) pq=1 ;;
      *) die "$BACKUP_KEY_USAGE" ;;
    esac
    shift
  done
  if backup_recipients_file; then
    die "BACKUP_ENCRYPT_TO names a recipients file ($BACKUP_ENCRYPT_TO); eigenmatrix does not edit it. Make a key with age-keygen and add its public key to that file"
  fi
  mapfile -t cur < <(backup_recipients)
  if [ ${#cur[@]} -gt 0 ] && [ "$mode" = new ]; then
    die "backups are already encrypted to ${#cur[@]} key(s) (BACKUP_ENCRYPT_TO). Use --add to make another key (for a second copy kept elsewhere), or --replace to change to a new key (rotation)"
  fi
  if [ -n "$save" ]; then
    case "$save" in /*) ;; *) save="$PWD/$save" ;; esac
    [ ! -e "$save" ] || die "$save already exists; eigenmatrix does not overwrite a key file"
    where="$(identity_place_problem "$save")"
    [ -z "$where" ] || die "$save is $where. Backups and DATA_DIR are what gets copied to other disks and services, and the key must not travel with them. Choose a place outside both"
    [ -d "$(dirname "$save")" ] || die "the folder $(dirname "$save") does not exist"
  elif ! { [ -t 0 ] && [ -t 1 ]; }; then
    die "the private key is shown once, at a terminal, so you can store it; run this at a terminal, or use --save FILE to write it to a file instead"
  fi
  age_tool
  if [ "$pq" = 1 ]; then key="$("$AGE_KEYGEN" -pq 2>/dev/null)" || die "age-keygen could not make a post-quantum key (it needs age 1.3 or later)"
  else key="$("$AGE_KEYGEN" 2>/dev/null)" || die "age-keygen failed"; fi
  secret="$(printf '%s\n' "$key" | grep '^AGE-SECRET-KEY-' | head -1)"
  pub="$("$AGE_KEYGEN" -y <(printf '%s\n' "$secret"))" || die "age-keygen could not read the key it made"
  [ -n "$secret" ] && [ -n "$pub" ] || die "age-keygen made no key"
  if [ "$mode" = add ]; then new=("${cur[@]}" "$pub"); else new=("$pub"); fi
  recipients_ok "${new[@]}" >/dev/null || die "age refuses this set of keys: $(recipients_ok "${new[@]}"). (Post-quantum and classic keys cannot be mixed; use --replace, or make the new key the same kind.)"

  if [ -t 0 ] && [ -t 1 ]; then
    cat <<EOT

============================================================================
 Your backup key. It is shown this once and is the only way to open the
 encrypted backups. Store it now, somewhere that does not depend on this
 server: a password manager, a printout, a USB stick kept elsewhere.

   $secret

 Its public key, which this server keeps to encrypt new backups:
   $pub
============================================================================

EOT
    while :; do
      read -r -p "To show it is stored, type its last 6 characters: " ans || ans=""
      [ "$ans" = "${secret: -6}" ] && break
      tries=$((tries + 1))
      [ "$tries" -lt 3 ] || die "not confirmed; nothing was changed (no key was saved and backups are as before)"
      echo "That does not match. Look again at the end of the key."
    done
    unset ans
  fi
  if [ -n "$save" ]; then
    ( umask 077; printf '%s\n' "$key" > "$save" ) || die "cannot write $save"
    chmod 600 "$save"
    info "private key written to $save (mode 600)"
  fi
  config_put BACKUP_ENCRYPT_TO "${new[*]}"
  bk_state_drop declined
  local dec_f; dec_f="$(backup_enc_declined_file)"
  ! bk_declined_marker_ok "$dec_f" || rm -f -- "$dec_f"
  if [ -n "$save" ]; then
    # An additional key does not take the place of one already kept here.
    if [ "$mode" = add ] && [ -n "$BACKUP_IDENTITY" ]; then
      info "BACKUP_IDENTITY keeps naming $BACKUP_IDENTITY; the new key is only in $save"
    else
      config_put BACKUP_IDENTITY "$save"
    fi
  elif [ "$mode" = replace ] && [ -n "$BACKUP_IDENTITY" ]; then
    info "BACKUP_IDENTITY named the replaced key ($BACKUP_IDENTITY); the file is kept, for older archives, but no longer used"
    config_put BACKUP_IDENTITY ""
  fi
  echo
  info "from the next 'eigenmatrix backup' on (and the one 'update' takes), archives are encrypted to ${#new[@]} key(s)"
  [ "$mode" != replace ] || echo "Archives made before keep the key they were made with: keep the old private key until they are gone."
  [ -z "$save" ] || [ -t 1 ] || echo "The private key is only in $save on this server. Copy it somewhere off this machine now: if the server's disks are lost, so is the key, and every encrypted backup with it."
  echo "Archives made before this are not changed. Plain ones still hold every secret: delete them, or"
  echo "encrypt them with 'eigenmatrix backup encrypt <archive>' (after the check below)."
  echo "Next: 'eigenmatrix backup', then 'eigenmatrix backup-key check' with the key you stored, to prove it opens the archive."
}

backup_key_add() {
  [ $# = 1 ] || die "usage: eigenmatrix backup-key add <public key (age1...)>"
  local r="$1" cur=() why
  [[ $r =~ ^age1[0-9a-z]+$ ]] || die "'$r' is not an age public key (age1...). For SSH keys, put them in a recipients file and set BACKUP_ENCRYPT_TO to its path"
  backup_recipients_file && die "BACKUP_ENCRYPT_TO names a recipients file ($BACKUP_ENCRYPT_TO); add the key to that file yourself"
  mapfile -t cur < <(backup_recipients)
  case " ${cur[*]} " in *" $r "*) info "backups are already encrypted to that key"; return 0 ;; esac
  age_tool
  why="$(recipients_ok "${cur[@]}" "$r")" || die "age refuses this key with the ones there are: $why"
  config_put BACKUP_ENCRYPT_TO "$(echo "${cur[@]}" "$r" | words)"
  bk_state_drop declined
  local dec_f; dec_f="$(backup_enc_declined_file)"
  ! bk_declined_marker_ok "$dec_f" || rm -f -- "$dec_f"
  info "from the next backup on, archives are encrypted to $(( ${#cur[@]} + 1 )) key(s); any one of them opens them"
}

backup_key_off() {
  [ $# = 0 ] || die "usage: eigenmatrix backup-key off"
  backup_recipients_file && die "BACKUP_ENCRYPT_TO names a recipients file; empty the setting in $CONFIG_FILE yourself to stop encrypting"
  if [ -z "$BACKUP_ENCRYPT_TO" ] && ! bk_state_has encrypted; then info "backups are not encrypted; nothing to do"; return 0; fi
  config_put BACKUP_ENCRYPT_TO ""
  bk_state_drop encrypted
  if store_on; then
    info "backups have no key of their own from the next one on: as the secrets are kept encrypted, they are encrypted to the key of the secrets store instead"
    echo "Archives already encrypted stay encrypted: keep the private key as long as you keep them."
    return 0
  fi
  info "backups are no longer encrypted, from the next one on. They hold every secret of the server in readable form again."
  echo "Archives already encrypted stay encrypted: keep the private key as long as you keep them."
}

# Prove a key opens an archive: decrypt and read all of it (every chunk is
# authenticated, and the gzip stream's checksum is read too), writing nothing.
backup_key_check() {
  local identity="" archive="" f st=() mine theirs r n
  while [ $# -gt 0 ]; do
    case "$1" in
      --identity) [ $# -ge 2 ] || die "--identity needs a file (or - for standard input)"; identity="$2"; shift ;;
      --identity=*) identity="${1#--identity=}" ;;
      -*) die "$BACKUP_KEY_USAGE" ;;
      *) [ -z "$archive" ] || die "$BACKUP_KEY_USAGE"; archive="$1" ;;
    esac
    shift
  done
  if [ -z "$archive" ]; then
    for f in "$BACKUP_DIR"/matrix-backup-*.tar.gz.age; do [ -f "$f" ] && archive="$f"; done
    [ -n "$archive" ] || die "no encrypted archive in $BACKUP_DIR yet; run 'eigenmatrix backup' first, or name one"
  fi
  [ -f "$archive" ] || die "no such archive: $archive"
  is_age_file "$archive" || die "$archive is not encrypted; there is no key to check"
  age_tool
  key_identity "$identity" || die "$(key_needed_message "$archive")"
  info "reading all of $archive with the key"
  # Nothing is written to disk: the listing, age's messages (prefixed) and
  # the exit codes all come back in one capture.
  local out
  out="$( { age_decrypt "$archive" 2> >(sed 's/^/age-said /' >&3) | tar -tzf - 2>/dev/null
            echo "exit-codes ${PIPESTATUS[0]} ${PIPESTATUS[1]}"; } 3>&1 )" || true
  # (No here-strings: bash may keep a long one in a temporary file.)
  read -r -a st < <(printf '%s\n' "$out" | grep '^exit-codes ' | tail -1 | cut -d' ' -f2-)
  [ "${st[0]:-1}" = 0 ] || die "$(age_failure "$archive" "$(printf '%s\n' "$out" | sed -n 's/^age-said //p')")"
  [ "${st[1]:-1}" = 0 ] || die "$archive decrypts, but what is inside is not a readable archive"
  grep -qx manifest.txt < <(printf '%s\n' "$out") && grep -qx db/synapse.dump < <(printf '%s\n' "$out") || die "$archive decrypts, but is not a complete eigenmatrix backup"
  n="$(printf '%s\n' "$out" | grep -vc -e '^age-said ' -e '^exit-codes ')"
  mine="$(identity_recipients)"; theirs=" $(backup_recipients | words) "
  if [ -z "$mine" ]; then
    bk_state_checked unknown "$archive"
  else
    for r in $mine; do
      bk_state_checked "$r" "$archive"
      case "$theirs" in *" $r "*) ;; *) warn "this key opens $(basename "$archive") but is not one of the keys new backups are encrypted to (BACKUP_ENCRYPT_TO): it will not open the next ones" ;; esac
    done
  fi
  info "ok: the key opens $archive completely ($n entries, every part authenticated)"
}

# ----------------------------------------------------- the secrets store ----
#
# The secrets folder (see "secrets") may be kept encrypted on disk instead of
# as readable files: off until the operator turns it on ('eigenmatrix secrets
# enable'), off again only when told ('eigenmatrix secrets off'). Then:
#
#   - On disk there is only the store, SECRETS_STORE: the folder's path with
#     .age added (DATA_DIR/secrets.age unless SECRETS_DIR says otherwise).
#     It is the folder as one tar stream, encrypted with age (see "keys") to
#     the public keys the folder lists in .recipients. Writing it needs only
#     those public keys, so eigenmatrix adds and changes secrets unattended;
#     opening it needs a private key. That the store exists is what says the
#     secrets are kept encrypted: eigenmatrix never makes new ones beside it.
#   - While the server runs, the folder is open in memory: a tmpfs that
#     eigenmatrix mounts at SECRETS_RUNTIME (/run/eigenmatrix/<COMPOSE_PROJECT>-<id>, see store_id_path;
#     700, root's, not swapped where the kernel can promise that), with the
#     same files, owners and modes as on disk. SECRETS_DIR names it, and the
#     services mount their files from it as they would from disk. It stays
#     while containers restart, and is gone after a reboot ('secrets lock'
#     stops the stack and unmounts it).
#   - Opening it ('secrets unlock', or a command that starts or changes the
#     server, SECRETS_MAY_UNLOCK) decrypts the store into the tmpfs with the
#     private key from --identity, SECRETS_IDENTITY_COMMAND (a command that
#     prints it), SECRETS_IDENTITY (a key file, which may be protected by a
#     passphrase typed at a terminal) or a key pasted at a terminal. The key
#     is held in memory only; it never touches a disk.
#   - Every change in the folder is written back by store_seal: a new store
#     is written next to the old one, synced to disk, then renamed over it,
#     so a crash leaves the old store or the new one, never a part. It is
#     called where secrets are made or changed (ensure_secrets, render_all,
#     set_secret), before anything uses them: a new signing key, token or
#     password is in the store before a service or the homeserver sees it,
#     so a crash can lose only a secret nothing has used yet, and never
#     leaves the server with an identity the store does not have.
#   - Changing the keys the store is written to (enable, rotate, add-key,
#     restore) is first checked: the new store is opened with the key and
#     compared with the folder before it replaces anything.
#
# After a reboot the tmpfs is gone. Docker then refuses to start a container
# whose secret file is missing (compose mounts each secret as a mount of
# type 'bind', for which Docker never makes a missing source, unlike '-v'),
# so no service runs without its secrets until the folder is opened again
# (contrib/systemd, contrib/unraid). Should anything leave empty folders in
# its place, unlock removes them; anything else there stops it.

STORE_RUNTIME_BASE=/run/eigenmatrix
STORE_MOUNT_SOURCE=eigenmatrix-secrets   # the tmpfs's name in the mount table
STORE_SIZE=16m
STORE_STATE=.store-state               # in the folder in memory, never in the store
STORE_RECIPIENTS=.recipients           # the public keys the store is written to (in the store)
SECRETS_MAY_UNLOCK=0                   # this command opens the store if it is locked (see main)
STORE_KEY_FROM=""                      # where the key in use came from, for messages
STORE_NEW=""                           # a new store, written but not in place yet
RUNTIME_NOSWAP=""

store_on() { [ -f "$SECRETS_STORE" ]; }
# The tmpfs at SECRETS_RUNTIME is eigenmatrix's (the one on top, if several).
runtime_mounted() {
  [ "$(findmnt -rn -o FSTYPE,SOURCE --mountpoint "$SECRETS_RUNTIME" 2>/dev/null | tail -1)" = "tmpfs $STORE_MOUNT_SOURCE" ]
}
store_unlocked() { runtime_mounted && [ -f "$SECRETS_RUNTIME/$STORE_STATE" ]; }
store_locked() { store_on && ! store_unlocked; }

# --- the folder in memory of this server, by its id
#
# The folder in memory is /run/eigenmatrix/<COMPOSE_PROJECT>-<id>: <id> is
# made once, at random, and kept in DATA_DIR/store-id (no secret). It is
# this DATA_DIR's: it moves with the folder, and no other server has it, so
# two servers can never meet in one folder in memory, even with one
# COMPOSE_PROJECT (which the containers' check, stack_owner_check, refuses
# on its own). A restore keeps the id of the place it restores into, and
# makes one where there is none: a restored copy never takes the id of the
# server it was copied from (backups do not carry it). A DATA_DIR copied by
# hand carries it: the state of the folder notes the DATA_DIR it was opened
# for, and a folder opened for another one is refused (store_open), with
# the advice to delete the copy's store-id.
#
# Made only where a folder in memory is about to be made (runtime_mount:
# unlock, secrets enable, restore), under the lock: written beside it and
# renamed into place. Until then there is none, and no folder of this
# server's can be open (SECRETS_RUNTIME names one that never is). Read in
# load_config, and again once the lock is held (store_id_refresh), as
# another run may have made it meanwhile. A server whose secrets are
# readable files has none, and nothing of this changes for it.
STORE_ID_FILE=store-id
store_id_path() {
  local id=""
  [ ! -f "$DATA_DIR/$STORE_ID_FILE" ] || id="$(head -c 64 "$DATA_DIR/$STORE_ID_FILE" 2>/dev/null | tr -cd 'a-z0-9')"
  if [ "${#id}" = 12 ]; then SECRETS_RUNTIME="$STORE_RUNTIME_BASE/$COMPOSE_PROJECT-$id"
  else SECRETS_RUNTIME="$STORE_RUNTIME_BASE/$COMPOSE_PROJECT-"; fi
}
store_id_have() { [ "$SECRETS_RUNTIME" != "$STORE_RUNTIME_BASE/$COMPOSE_PROJECT-" ]; }
# Before a folder in memory is made for this server: its id. A store kept
# outside DATA_DIR while DATA_DIR holds nothing of a server is refused: its
# disk is not mounted yet, most likely, and an id made in the folder under
# the mount point would not be the server's.
store_id_make() {
  local before="$SECRETS_RUNTIME" f="$DATA_DIR/$STORE_ID_FILE" tmp new
  store_id_path
  if ! store_id_have; then
    if store_on && [ -z "$RESTORE_STAGE" ] && [ ! -e "$DATA_DIR/compose.yaml" ] && [ ! -e "$DATA_DIR/synapse" ]; then
      die "$DATA_DIR holds nothing of this server, but its secrets are kept encrypted in $SECRETS_STORE: is the disk DATA_DIR is on mounted? Nothing was changed"
    fi
    [ -d "$DATA_DIR" ] || ensure_dir "$DATA_DIR"
    tmp="$(mktemp "$DATA_DIR/.eigenmatrix-new.XXXXXX")" || die "cannot write in $DATA_DIR"
    new="$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    printf '%s\n' "${new:0:12}" >"$tmp" && chmod 600 "$tmp" && mv -f -- "$tmp" "$f" \
      || { rm -f "$tmp"; die "cannot write $f"; }
    store_id_path
    store_id_have || die "cannot read $f back"
  fi
  [ "$SECRETS_DIR" != "$before" ] || SECRETS_DIR="$SECRETS_RUNTIME"
}
# Once the lock is held (stack_owner_guard, first thing): the id again.
store_id_refresh() {
  local before="$SECRETS_RUNTIME"
  store_on || return 0
  store_id_path
  [ "$SECRETS_DIR" != "$before" ] || SECRETS_DIR="$SECRETS_RUNTIME"
}

# State of the open folder (not secret, never in the store): digest <of the
# folder as last written to the store>, noswap <yes|no>, opened <time> <how>.
state_get() { [ ! -f "$SECRETS_RUNTIME/$STORE_STATE" ] || sed -n "s/^$1 //p" "$SECRETS_RUNTIME/$STORE_STATE" | tail -1; }
state_put() { # <key> <value>
  local f="$SECRETS_RUNTIME/$STORE_STATE" rest=""
  [ ! -f "$f" ] || rest="$(grep -v "^$1 " "$f" || true)"
  { [ -z "$rest" ] || printf '%s\n' "$rest"; printf '%s %s\n' "$1" "$2"; } | write_file "$f"
}

# The state of a folder just opened (unlock, enable, restore): what it was written to the store as, how
# and when it was opened, the DATA_DIR it is for, and the store's checksum.
runtime_state_new() { # <how>
  local dir_before="$SECRETS_DIR"
  SECRETS_DIR="$SECRETS_RUNTIME"
  state_put digest "$(store_digest "$SECRETS_RUNTIME")"
  state_put noswap "$RUNTIME_NOSWAP"
  state_put opened "$(date -u +%Y-%m-%dT%H:%M:%SZ) $1"
  case "$DATA_DIR" in *$'\n'*) ;; *) state_put data "$DATA_DIR" ;; esac
  runtime_note_sum
  [ ! -f "$SECRETS_STORE" ] || state_sum_put store-next "$(sha256sum < "$SECRETS_STORE" | cut -c1-64)"
  SECRETS_DIR="$dir_before"
}
# The checksum of the store as the open folder was last written to it (or
# opened from it). Another eigenmatrix may write the store
# meanwhile: the open folder is then not what the store
# holds, and is never written over it (runtime_current).
# Both lines are written once, when the folder is opened, and from then on
# overwritten in place (state_sum_put): the same length, so no space is
# taken, and a full folder in memory (a bridge filled it) cannot keep them
# from being noted.
runtime_note_sum() {
  [ -f "$SECRETS_STORE" ] && [ -f "$SECRETS_RUNTIME/$STORE_STATE" ] || return 0
  state_sum_put store-sum "$(sha256sum < "$SECRETS_STORE" | cut -c1-64)"
}
state_sum_put() { # store-sum|store-next <sha256>
  local f="$SECRETS_RUNTIME/$STORE_STATE" c n dir_before
  [ -f "$f" ] && [ ! -L "$f" ] || return 0
  c="$(cat "$f"; echo .)"; c="${c%.}"
  if ! grep -qE "^$1 [0-9a-f]{64}\$" "$f"; then
    dir_before="$SECRETS_DIR"; SECRETS_DIR="$SECRETS_RUNTIME"
    state_put "$1" "$2"
    SECRETS_DIR="$dir_before"
    return 0
  fi
  n="$(printf '%s' "$c" | sed -E "s/^$1 [0-9a-f]{64}\$/$1 $2/"; echo .)"; n="${n%.}"
  [ "${#n}" = "${#c}" ] && [ "$n" != "$c" ] || return 0
  printf '%s' "$n" 1<>"$f"
}
runtime_stale() {
  local s n c
  s="$(state_get store-sum)"; n="$(state_get store-next)"
  [ -n "$s" ] && [ -f "$SECRETS_STORE" ] || return 1
  c="$(sha256sum < "$SECRETS_STORE" | cut -c1-64)"
  [ "$c" != "$s" ] && [ "$c" != "$n" ]
}
# Opened for another DATA_DIR (a copy of this one, made by hand, with its
# store-id)?
runtime_other_data() {
  local d; d="$(state_get data)"
  [ -n "$d" ] && [ "$d" != "$DATA_DIR" ] && ! same_folder "$d"
}
# The open folder may be used as this server's: neither stale nor another
# DATA_DIR's.
runtime_current() {
  if runtime_other_data; then
    die "the secrets open in memory at $SECRETS_RUNTIME were opened for another DATA_DIR, $(state_get data), which has the same id (DATA_DIR/$STORE_ID_FILE): this one is a copy of it, most likely. Delete $DATA_DIR/$STORE_ID_FILE here (a copy then gets an id of its own), or give it a COMPOSE_PROJECT of its own. Nothing was changed"
  fi
  if runtime_stale; then
    die "the secrets open in memory at $SECRETS_RUNTIME are not what $SECRETS_STORE holds now: another eigenmatrix wrote the store since they were opened. They are not written over it. Run 'eigenmatrix secrets lock' (it closes them without writing them back), then 'eigenmatrix up' (it opens the store again). Nothing was changed"
  fi
  return 0
}

# The public keys the store is written to, one per line.
store_recipients() {
  [ -f "$SECRETS_RUNTIME/$STORE_RECIPIENTS" ] || return 0
  grep -E '^age1[0-9a-z]+$' "$SECRETS_RUNTIME/$STORE_RECIPIENTS" || true
}

# A folder's content, owners and modes as one SHA-256, its state and
# temporary files left out (with 'plain', the list of keys too): what tells
# whether the store must be written again, and what each check compares.
# Computed from a deterministic tar stream so GNU tar walks the tree itself
# and never follows a link (a bridge could replace a subfolder with a link
# to /dev between a find and a by-name read).
store_digest() { # <folder> [plain]
  local extra=()
  [ "${2:-}" != plain ] || extra=(--exclude="$STORE_RECIPIENTS")
  tar_check
  ( set -o pipefail
    { store_tar "$1" --format=gnu --mtime=@0 ${extra[@]+"${extra[@]}"} 2>/dev/null || [ "$?" = 1 ]; } \
      | sha256sum | cut -c1-64 )
}

# The store's content: the folder as a tar stream, owners as numbers.
# Extra tar options (e.g. --format=gnu --mtime=@0 for store_digest) may
# follow <folder>.
store_tar() { # <folder> [tar options...]
  local dir="$1"; shift
  tar_check
  tar -c --numeric-owner --sort=name "$@" -C "$dir" --exclude="$STORE_STATE" --exclude='.eigenmatrix-new.*' \
    --exclude='.unlock.*' --exclude='.verify.*' --exclude='.restore.*' .
}

# The folder, encrypted to the keys, as STORE_NEW next to the store (not in
# place yet), on the disk. Returns 1, the reason in STORE_ERR, if it fails.
STORE_ERR=""
store_write_new() { # <folder> <public key>...
  local dir="$1" r args=() st=() errexit=0
  shift
  for r in "$@"; do args+=(-r "$r"); done
  [ ${#args[@]} -gt 0 ] || die "internal error: no key to encrypt the secrets to"
  age_tool
  mkdir -p "$(dirname "$SECRETS_STORE")" || die "cannot create $(dirname "$SECRETS_STORE")"
  STORE_NEW="$(mktemp "$(dirname "$SECRETS_STORE")/.eigenmatrix-new.XXXXXX")" || die "cannot write next to $SECRETS_STORE"
  [[ $- == *e* ]] && errexit=1
  set +e
  store_tar "$dir" | "$AGE" -e "${args[@]}" -o "$STORE_NEW"
  st=("${PIPESTATUS[@]}")
  [ "$errexit" = 0 ] || set -e
  if [ "${st[0]}" = 0 ] && [ "${st[1]}" = 0 ] && chmod 600 "$STORE_NEW" && sync "$STORE_NEW"; then return 0; fi
  rm -f "$STORE_NEW"; STORE_NEW=""
  STORE_ERR="could not write the encrypted secrets next to $SECRETS_STORE (tar exit ${st[0]}, age exit ${st[1]:-?})"
  return 1
}

# STORE_NEW opens with the key in use (AGE_ID_FILE or AGE_ID_KEY) to exactly
# <folder>. Decrypted into the tmpfs, never onto a disk. Returns 1 if not.
store_verify_new() { # <folder>
  local v st=() errexit=0 ok=1
  v="$(mktemp -d "$SECRETS_RUNTIME/.verify.XXXXXX")" || die "cannot write in $SECRETS_RUNTIME"
  [[ $- == *e* ]] && errexit=1
  set +e
  age_decrypt "$STORE_NEW" 2>/dev/null | tar -x -C "$v" --numeric-owner -p 2>/dev/null
  st=("${PIPESTATUS[@]}")
  [ "$errexit" = 0 ] || set -e
  { [ "${st[0]}${st[1]}" = 00 ] && [ "$(store_digest "$v")" = "$(store_digest "$1")" ]; } || ok=0
  rm -rf -- "$v"
  [ "$ok" = 1 ] && return 0
  rm -f "$STORE_NEW"; STORE_NEW=""
  STORE_ERR="the new encrypted secrets did not open with $STORE_KEY_FROM to exactly the folder they were made from"
  return 1
}

# Put STORE_NEW in place of the store (a rename: the old store or the new
# one, whatever happens), then make the rename itself durable.
store_commit() {
  # (The new store's checksum noted first, as one the open folder was
  # written to: a run stopped between the rename and runtime_note_sum
  # leaves a store the folder is still current with, runtime_stale.)
  state_sum_put store-next "$(sha256sum < "$STORE_NEW" | cut -c1-64)"
  mv -f "$STORE_NEW" "$SECRETS_STORE" || { rm -f "$STORE_NEW"; STORE_NEW=""; die "could not put the new encrypted secrets in place; $SECRETS_STORE is unchanged"; }
  STORE_NEW=""
  sync "$(dirname "$SECRETS_STORE")" 2>/dev/null || true
  runtime_note_sum
}

# The digest in the state file overwritten with zeros where it is (the same
# length, so no new space is taken).
state_digest_void() {
  local f="$SECRETS_RUNTIME/$STORE_STATE" c n
  [ -f "$f" ] && [ ! -L "$f" ] || return 0
  c="$(cat "$f"; echo .)"; c="${c%.}"
  n="$(printf '%s' "$c" | sed -E 's/^digest [0-9a-f]{64}$/digest 0000000000000000000000000000000000000000000000000000000000000000/'; echo .)"; n="${n%.}"
  [ "${#n}" = "${#c}" ] && [ "$n" != "$c" ] || return 0
  printf '%s' "$n" 1<>"$f"
}

# Write the open folder back to the store when it changed since it was last
# written (or opened). Cheap when nothing changed: one digest.
store_seal() {
  store_on && store_unlocked || return 0
  runtime_current
  local d keys=()
  d="$(store_digest "$SECRETS_RUNTIME")"
  [ "$d" != "$(state_get digest)" ] || return 0
  mapfile -t keys < <(store_recipients)
  [ ${#keys[@]} -gt 0 ] || die "$SECRETS_RUNTIME/$STORE_RECIPIENTS lists no key, so the secrets cannot be written back to $SECRETS_STORE; nothing was written. See docs/security.md"
  store_write_new "$SECRETS_RUNTIME" "${keys[@]}" || die "$STORE_ERR; it is unchanged, and the secrets stay open in $SECRETS_RUNTIME (the next command tries again)"
  # The digest noted voided first (in place: that needs no space), so that
  # if noting the new one fails (the folder in memory full), the next
  # command writes the store again instead of taking it for current.
  state_digest_void
  store_commit
  state_put digest "$d"
}


# Is the folder open in memory ahead of the store: has something changed
# in it since it was last written there (a bridge rewriting its config when
# Docker starts it again, say)? A reboot would lose that. Read only: one
# digest, as store_seal makes it. STORE_AHEAD_FILES: the files changed
# since (newer than the state file, which writing the store touches), one
# per line, relative to the folder.
STORE_AHEAD_FILES=""
store_ahead() {
  STORE_AHEAD_FILES=""
  store_on && store_unlocked || return 1
  [ "$(store_digest "$SECRETS_RUNTIME")" != "$(state_get digest)" ] || return 1
  STORE_AHEAD_FILES="$(cd "$SECRETS_RUNTIME" && find . -mindepth 1 \( -name "$STORE_STATE" -o -name '.eigenmatrix-new.*' -o -name '.unlock.*' -o -name '.verify.*' -o -name '.restore.*' \) -prune \
    -o -newer "$STORE_STATE" -type f -printf '%P\n' 2>/dev/null | LC_ALL=C sort | head -20 | LC_ALL=C cat -v)"
  return 0
}
# The same said in words, for status and doctor.
store_ahead_words() {
  local what="a file removed, or its mode changed"
  [ -z "$STORE_AHEAD_FILES" ] || what="files written since it was: $(printf '%s' "$STORE_AHEAD_FILES" | paste -sd ',' - | sed 's/,/, /g')"
  printf 'the folder in memory has changes the encrypted store does not (%s): a reboot before they are written would lose them. %s writes them' "$what" "'eigenmatrix secrets save'"
}

# 'secrets save': the folder in memory written to the store now (when it
# changed since it was last written).
secrets_save() {
  [ $# = 0 ] || die "usage: eigenmatrix secrets save"
  store_on || die "the secrets are not kept encrypted (there is no $SECRETS_STORE): they are files on disk, and there is nothing to save. 'eigenmatrix secrets' says more"
  check_tools
  store_unlocked || die "the secrets are locked (not open in memory): there is nothing to save. $(store_locked_message)"
  SECRETS_DIR="$SECRETS_RUNTIME"
  if ! store_ahead; then info "the store holds what the folder in memory holds; nothing to write"; return 0; fi
  store_seal
  local changed=""
  [ -z "$STORE_AHEAD_FILES" ] || changed=" (files written since it was last written: $(printf '%s' "$STORE_AHEAD_FILES" | paste -sd ' ' -))"
  info "written to $SECRETS_STORE$changed"
}
# Change the keys the store is written to, checked: the folder's list of
# keys becomes <keys>, the new store is opened with the key in use and
# compared with the folder. Leaves it in STORE_NEW for the caller to commit
# (store_rekey_commit) once anything that must come first is done. On
# failure the list is put back, and nothing else has changed.
store_rekey() { # <public key>...
  local f="$SECRETS_RUNTIME/$STORE_RECIPIENTS" old=""
  [ ! -f "$f" ] || old="$(cat "$f")"
  printf '%s\n' "$@" | write_file "$f"
  if store_write_new "$SECRETS_RUNTIME" "$@" && store_verify_new "$SECRETS_RUNTIME"; then return 0; fi
  if [ -n "$old" ]; then printf '%s\n' "$old" | write_file "$f"; else rm -f "$f"; fi
  die "$STORE_ERR; nothing was changed"
}
store_rekey_commit() {
  store_commit
  state_put digest "$(store_digest "$SECRETS_RUNTIME")"
}

# The folder in memory: a tmpfs of eigenmatrix's at SECRETS_RUNTIME, made if
# it is not there. Only root can mount one.
runtime_mount() {
  store_id_make
  [ "$(id -u)" = 0 ] || die "the secrets are kept encrypted, and opened into a folder in memory (a tmpfs at $SECRETS_RUNTIME) that only root can mount: run eigenmatrix as root"
  command -v findmnt >/dev/null 2>&1 && command -v mountpoint >/dev/null 2>&1 || die "'findmnt' and 'mountpoint' (util-linux) are required to keep the secrets in memory"
  runtime_mounted && return 0
  local parent="${SECRETS_RUNTIME%/*}" junk opts
  if [ ! -d "$parent" ]; then mkdir -p -m 700 "$parent" || die "cannot create $parent"; fi
  { [ ! -L "$parent" ] && [ "$(stat -c %u "$parent")" = 0 ]; } || die "$parent is not a folder of root's own; eigenmatrix does not open the secrets there"
  chmod 700 "$parent"
  if [ -L "$SECRETS_RUNTIME" ] || { [ -e "$SECRETS_RUNTIME" ] && [ ! -d "$SECRETS_RUNTIME" ]; }; then
    die "$SECRETS_RUNTIME is not a folder; eigenmatrix does not open the secrets there. Look at it and remove it"
  fi
  if mountpoint -q "$SECRETS_RUNTIME" 2>/dev/null; then
    die "something else is mounted at $SECRETS_RUNTIME ($(findmnt -rn -o FSTYPE,SOURCE --mountpoint "$SECRETS_RUNTIME" | tail -1)); eigenmatrix does not open the secrets over it"
  fi
  if [ -d "$SECRETS_RUNTIME" ]; then
    # What can be there while the tmpfs is not: folders made in place of the
    # secret files (Docker makes a missing source of a '-v' mount as a
    # folder), which are removed; a file is not eigenmatrix's, and stops it.
    junk="$(find "$SECRETS_RUNTIME" -mindepth 1 ! -type d -print -quit)"
    [ -z "$junk" ] || die "$SECRETS_RUNTIME holds files ($junk) but is not the folder in memory eigenmatrix makes; it does not open the secrets over them. Look at them, remove them and try again"
    [ -z "$(find "$SECRETS_RUNTIME" -mindepth 1 -print -quit)" ] \
      || warn "removing empty folders in $SECRETS_RUNTIME, made in place of the secret files while they were locked"
    find "$SECRETS_RUNTIME" -depth -type d -empty -delete || die "cannot remove the folders in $SECRETS_RUNTIME"
  fi
  mkdir -m 700 "$SECRETS_RUNTIME" || die "cannot create $SECRETS_RUNTIME"
  # noswap (Linux 6.4 and later): the pages are never written to a swap disk.
  opts="size=$STORE_SIZE,mode=700,uid=0,gid=0,nosuid,nodev,noexec"
  # (BIND_SELINUX_LABEL=shared on a host with SELinux: every file in it has
  # the label containers share, as Compose mounts them without relabelling.)
  ! selinux_label_wanted || opts="$opts,context=system_u:object_r:container_file_t:s0"
  if mount -t tmpfs -o "$opts,noswap" "$STORE_MOUNT_SOURCE" "$SECRETS_RUNTIME" 2>/dev/null; then RUNTIME_NOSWAP=yes
  elif mount -t tmpfs -o "$opts" "$STORE_MOUNT_SOURCE" "$SECRETS_RUNTIME"; then RUNTIME_NOSWAP=no
  else rmdir "$SECRETS_RUNTIME" 2>/dev/null || true; die "could not mount a tmpfs at $SECRETS_RUNTIME"; fi
}

# Unmount it: the secrets are gone from memory.
runtime_unmount() {
  if runtime_mounted; then
    umount "$SECRETS_RUNTIME" || die "could not unmount $SECRETS_RUNTIME (a process still has a file open there?); the secrets stay open"
  fi
  rmdir "$SECRETS_RUNTIME" 2>/dev/null || true
}

# A tmpfs of eigenmatrix's that holds an unlock that did not finish: emptied.
runtime_wipe() { find "$SECRETS_RUNTIME" -mindepth 1 -delete 2>/dev/null || die "cannot empty $SECRETS_RUNTIME"; }

# Without a person (STORE_NO_PROMPT=1: 'secrets unlock --no-prompt' and
# 'boot'), nothing is asked for, not even at a terminal, and the command that
# prints the key reads nothing. When the key cannot be had that way, the
# functions below stop with EXIT_LOCKED (locked_stop, which says so)
# instead of 1, with the reason in KEY_WHY (a word, for scripts: passphrase,
# no-key, key-missing, command-failed, command-timeout, command-no-key or
# refused; docs/security.md lists them) and KEY_ERR (a sentence; never
# anything the key command printed). They stop there rather than return a
# failure, so that store_unlock, boot and 'secrets unlock --no-prompt'
# run as plain commands, with set -e in force. (store_identity itself is
# still called as 'store_identity ... || die', so it and what it calls run
# with set -e off: every step there that can fail is checked by hand.)
STORE_NO_PROMPT=0
KEY_WHY=""; KEY_ERR=""
# The key cannot be had: stop with the message (1), or (without a person)
# with EXIT_LOCKED.
key_fail() { # <reason> <message>
  KEY_WHY="$1"; KEY_ERR="$2"
  [ "$STORE_NO_PROMPT" = 1 ] || die "$2"
  locked_stop
}
# Whether eigenmatrix may ask at a terminal: standard input is one, and
# eigenmatrix runs in its foreground (not as a background job, not in a
# session of its own).
on_terminal() {
  [ -t 0 ] && { : </dev/tty; } 2>/dev/null || return 1
  local st pgrp tpgid
  st="$(cat "/proc/$BASHPID/stat" 2>/dev/null)" || return 0
  st="${st##*) }"
  read -r _ _ pgrp _ _ tpgid _ <<<"$st"
  [ "$pgrp" = "$tpgid" ]
}

# A command that must end in time, together with everything it starts (the
# key command, the commands for a locked server). <how>:
#   tty       in a process group of its own that has the terminal (bash's job
#             control, set -m), so it can ask there; for on_terminal only.
#   detached  in a session of its own without a controlling terminal
#             (setsid): it cannot open /dev/tty, and one that tries fails at
#             once. Standard input stays eigenmatrix's unless it is a terminal
#             (then /dev/null). Without setsid (util-linux): a process group
#             of its own.
# Its standard output goes to <out> (a file; "-": eigenmatrix's; "capture":
# into BOUNDED_OUT, through a pipe that is read while it runs, so output of
# any size is taken, and is never on disk), its error output to <err> ("-":
# eigenmatrix's; "out": with the output). It gets no other file descriptor
# of eigenmatrix's (bounded_close_fds), so nothing it starts can keep
# eigenmatrix's output open.
# It is done when its first process ends: what it printed until then, and
# up to 2 seconds after (until the end of its output), is its output; what
# it left running is then ended. A watchdog ends all of it after <seconds>.
# Ending is TERM (and CONT, for one that is stopped), then KILL 5 seconds
# later, to the whole process group (tty) or session (detached): so a
# child it left running (a 'sleep', a pinentry) cannot hold eigenmatrix up,
# and neither can one that ignores TERM. A process that leaves that group
# or session itself (setsid, a daemon that forks twice, such as a
# password manager's agent) is out of reach and is left alone; it holds
# nothing of eigenmatrix's. (timeout(1) cannot do this: with --foreground,
# which reading the terminal needs, it signals only its own child.)
# An interrupt (INT, TERM, HUP; at a terminal Ctrl-C and Ctrl-\ reach the
# command, and its end by them counts as one) ends it at once, puts the
# terminal back as it was and stops eigenmatrix (130, 143, 129, 131). Ctrl-Z
# does not stop it (it is ignored there). Should eigenmatrix end without
# cleaning up (killed, or the terminal gone), the watchdog ends the
# command and removes the temporary folder.
# BOUNDED_RC: the command's exit code, or 124 if it did not finish in time.
BOUNDED_RC=0; BOUNDED_OUT=""
BOUNDED_DIR=""; BOUNDED_HOW=""; BOUNDED_WD=""; BOUNDED_STTY=""; BOUNDED_ERR=2; BOUNDED_RES=""; BOUNDED_RELAY=""
bounded_run() { # <seconds> <tty|detached> <out|-|capture> <err: -|out> <command> [arg]...
  local secs="$1" how="$2" out="$3" err="$4" traps rc=0 e pid w="" part="" i ep="" relay=""
  shift 4
  BOUNDED_RC=0; BOUNDED_OUT=""; BOUNDED_HOW="$how"; BOUNDED_STTY=""; BOUNDED_WD=""; BOUNDED_RES=""
  BOUNDED_DIR="$(mktemp -d)" || die "cannot make a temporary folder"
  # eigenmatrix's error output, for bounded_abort (which may run where it is
  # sent to /dev/null for a moment).
  exec {BOUNDED_ERR}>&2
  traps="$(trap -p INT TERM HUP)"
  trap 'bounded_abort 130' INT; trap 'bounded_abort 143' TERM; trap 'bounded_abort 129' HUP
  # The watchdog: ends the command after <seconds> (its first process wrote
  # the number of its process group, which with setsid is its session's
  # too, to "pid"; one that has not yet is waited for, up to 5 seconds).
  # It also looks every tenth of a second whether eigenmatrix is still there:
  # once it is not, it ends the command and removes the temporary folder.
  ( trap 'exit 0' TERM; trap '' INT HUP QUIT TSTP
    bounded_close_fds
    i=0
    while [ "$i" -lt $((secs * 10)) ] && kill -0 "$$" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
    if kill -0 "$$" 2>/dev/null; then
      : >"$BOUNDED_DIR/late"
      i=0; while [ ! -s "$BOUNDED_DIR/pid" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
      bounded_end 5
    else
      bounded_end 2; rm -rf "$BOUNDED_DIR"
    fi ) </dev/null >/dev/null 2>&1 &
  BOUNDED_WD=$!
  # Its error output eigenmatrix's ("-"), which is not a terminal (a pipe a
  # boot script reads, say): through a relay (cat) that is ended with the
  # command, so that a process that left its session cannot hold it open.
  # (Here and below: FIFOs in the private folder and background jobs, not
  # process substitutions, whose descriptors bash keeps track of itself.)
  if [ "$err" = - ] && [ ! -t 2 ]; then
    mkfifo -m 600 "$BOUNDED_DIR/err" || die "cannot make a pipe in $BOUNDED_DIR"
    ( bounded_close_fds; exec cat ) <"$BOUNDED_DIR/err" &
    relay=$!; BOUNDED_RELAY=$relay
    exec {ep}>"$BOUNDED_DIR/err"
    err="&$ep"
  fi
  # "capture": a FIFO in the private folder, read while the command runs
  # by bounded_reader (into memory), whose result comes back on BOUNDED_RES.
  # The command writes to w (opened read-write, so that opening it does not
  # wait for the reader); once every copy of w is closed, the reader sees
  # the end. The reader opens the FIFO itself and says so ("reading")
  # before the command starts: data in a FIFO that nobody holds open is
  # lost.
  if [ "$out" = capture ]; then
    { mkfifo -m 600 "$BOUNDED_DIR/out" && mkfifo -m 600 "$BOUNDED_DIR/res"; } || die "cannot make a pipe in $BOUNDED_DIR"
    exec {w}<>"$BOUNDED_DIR/out"
    bounded_reader "$BOUNDED_DIR" <"$BOUNDED_DIR/out" >"$BOUNDED_DIR/res" &
    exec {BOUNDED_RES}<"$BOUNDED_DIR/res"
    i=0; while [ ! -e "$BOUNDED_DIR/reading" ] && [ "$i" -lt 500 ]; do sleep 0.01; i=$((i + 1)); done
    [ -e "$BOUNDED_DIR/reading" ] || die "could not read from a pipe in $BOUNDED_DIR"
    out="&$w"
  fi
  # The command's first process: a bash that writes the number of its
  # process group and then becomes the command (exec), or, at a terminal,
  # runs it and ends as it ends, but with exit code 130 (131) where it ends
  # by Ctrl-C (Ctrl-\). A job that bash ('fg') sees killed by SIGINT makes
  # bash leave what it was running for its next top-level command: it
  # must not see one. Ctrl-Z is ignored there (by the command too): a
  # stopped command would end a non-interactive bash's wait as if it had
  # ended (148).
  local run='exec "$@"'
  [ "$how" != tty ] || run='trap "exit 130" INT; trap "exit 131" QUIT; trap "" TSTP; "$@"'
  # shellcheck disable=SC2016
  set -- bash -c 'g=$$; { read -r st </proc/$$/stat && st="${st##*) }" && read -r _ _ g _ <<<"$st"; } 2>/dev/null
    printf "%s\n" "$g" >"$0" || exit 1
    '"$run" "$BOUNDED_DIR/pid" "$@"
  if [ "$how" = tty ]; then
    BOUNDED_STTY="$(stty -g 2>/dev/null)" || BOUNDED_STTY=""
    # A job of its own (set -m: its own process group), brought to the
    # foreground with 'fg', which hands it the terminal and takes it back
    # when it ends; a command merely run with set -m would not get it. One
    # that ended before 'fg' (or that 'fg' cannot find) is waited for.
    # bash hands the terminal over through its error output, which must be
    # the terminal then (/dev/tty): what it says about the job (only its
    # source text here, such as "Terminated  bounded_cmd ...", never the
    # command) appears there too. The command's error output is
    # eigenmatrix's, fd e.
    local job fg=0 ws=0
    exec {e}>&2
    { set -m; bounded_cmd "$out" "$err" "$@" 2>&"$e" & pid=$!; set +m; } 2>/dev/tty
    exec {e}>&-
    # Brought back as long as it is there: one that read the terminal before
    # it had it was stopped (SIGTTIN), and 'fg' returned at once; again, it
    # continues it. (At most 50 times; then it is waited for in the
    # background, until its time is up.) 'jobs' in the C locale: its words
    # (Running, Stopped) are translated in others.
    while [ "$fg" -lt 50 ]; do
      job="$(LC_ALL=C; jobs -l | LC_ALL=C sed -n "s/^\[\([0-9]*\)\][+ -]* *$pid \(Running\|Stopped\).*/\1/p")"
      [ -n "$job" ] || break
      { set -m; if fg "%$job" >/dev/null; then rc=0; else rc=$?; fi; set +m; } 2>/dev/tty
      fg=$((fg + 1))
    done
    # After 'fg' took its exit code, 'wait' finds no such child (127).
    { wait "$pid" || ws=$?; } 2>/dev/null
    [ "$fg" -gt 0 ] && [ "$ws" = 127 ] || rc="$ws"
    # Ctrl-C (or Ctrl-\) at the terminal reached the command, not eigenmatrix.
    case "$rc" in 130|131) [ -e "$BOUNDED_DIR/late" ] || bounded_abort "$rc" ;; esac
  else
    if command -v setsid >/dev/null 2>&1; then set -- setsid "$@"; else set -m; fi
    # In the background, and waited for: 'wait' lets an interrupt through.
    if [ -t 0 ]; then bounded_cmd "$out" "$err" "$@" </dev/null &
    else bounded_cmd "$out" "$err" "$@" <&0 & fi
    pid=$!
    set +m
    { wait "$pid" || rc=$?; } 2>/dev/null
  fi
  kill "$BOUNDED_WD" 2>/dev/null || true
  wait "$BOUNDED_WD" 2>/dev/null || true
  BOUNDED_WD=""
  if [ -n "$w" ]; then
    # eigenmatrix's copy of the pipe's writing end goes: the reader sees the
    # end once the command's copies are closed too, which it waits for up
    # to 2 seconds (a child may still print); then it is told to stop.
    exec {w}>&-
    if [ ! -e "$BOUNDED_DIR/late" ]; then
      e=0; IFS= read -r -d '' -t 2 -u "$BOUNDED_RES" BOUNDED_OUT || e=$?
      if [ "$e" -gt 128 ]; then
        : >"$BOUNDED_DIR/stop"
        IFS= read -r -d '' -t 5 -u "$BOUNDED_RES" part || true
        BOUNDED_OUT+="$part"; part=""
      fi
    fi
    : >"$BOUNDED_DIR/stop"
    exec {BOUNDED_RES}<&-; BOUNDED_RES=""
  fi
  bounded_end 5
  if [ -n "$ep" ]; then
    # The relay ends with the end of what the command (and what stayed in
    # its group or session) wrote, or is ended.
    exec {ep}>&-
    i=0; while kill -0 "$relay" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 0.1; i=$((i + 1)); done
    kill "$relay" 2>/dev/null || true
    BOUNDED_RELAY=""
  fi
  [ ! -e "$BOUNDED_DIR/late" ] || { rc=124; BOUNDED_OUT=""; }
  bounded_tty_back
  rm -rf "$BOUNDED_DIR"; BOUNDED_DIR=""
  trap - INT TERM HUP; eval "$traps"
  exec {BOUNDED_ERR}>&-; BOUNDED_ERR=2
  BOUNDED_RC="$rc"
}
# Every file descriptor above 2 of this (sub)shell closed: what is started
# from it then holds nothing of eigenmatrix's (its error output, a pipe).
bounded_close_fds() {
  local f n
  for f in "/proc/$BASHPID/fd/"*; do
    n="${f##*/}"
    [ "$n" -gt 2 ] 2>/dev/null || continue
    { exec {n}>&-; } 2>/dev/null || true
  done
}
# In the background subshell bounded_run starts: the command, with its
# output where bounded_run says and nothing else of eigenmatrix's open, in
# place of that subshell.
bounded_cmd() { # <out|-|&fd> <err: -|out|&fd> <command> [arg]...
  local o="$1" e="$2" n
  shift 2
  case "$o" in
    -) ;;
    '&'*) n="${o#&}"; exec >&"$n" ;;
    *) exec >"$o" ;;
  esac
  case "$e" in
    out) exec 2>&1 ;;
    '&'*) n="${e#&}"; exec 2>&"$n" ;;
  esac
  bounded_close_fds
  exec "$@"
}
# What the command prints, read while it runs (from standard input, a
# FIFO): into memory until its end, or until <dir>/stop appears; then all
# of it on standard output. (A NUL byte is dropped, as $(...) did.)
bounded_reader() { # <dir>
  local data="" chunk rc
  bounded_close_fds
  : >"$1/reading"
  while :; do
    rc=0; IFS= read -r -N 65536 -t 0.2 chunk || rc=$?
    data+="$chunk"
    [ "$rc" != 0 ] || continue
    [ "$rc" -gt 128 ] && [ ! -e "$1/stop" ] && continue
    break
  done
  printf '%s' "$data"
}
# Ends what is left of the command (see bounded_run): TERM and CONT, and
# KILL after <grace> seconds to whatever is still there.
bounded_end() { # <grace>
  local pid i=0
  pid="$(cat "$BOUNDED_DIR/pid" 2>/dev/null)" || return 0
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 0
  bounded_left "$pid" || return 0
  bounded_signal "$pid" TERM; bounded_signal "$pid" CONT
  while bounded_left "$pid" && [ "$i" -lt $(($1 * 10)) ]; do sleep 0.1; i=$((i + 1)); done
  bounded_signal "$pid" KILL
}
bounded_signal() { # <pid> <signal>
  kill -s "$2" -- "-$1" 2>/dev/null || true
  [ "$BOUNDED_HOW" = tty ] || ! command -v pkill >/dev/null 2>&1 || pkill -"$2" -s "$1" 2>/dev/null || true
}
bounded_left() { # <pid>: anything left in its group (or session)
  kill -0 -- "-$1" 2>/dev/null && return 0
  [ "$BOUNDED_HOW" != tty ] && command -v pgrep >/dev/null 2>&1 && pgrep -s "$1" >/dev/null 2>&1
}
bounded_tty_back() {
  [ -z "$BOUNDED_STTY" ] || stty "$BOUNDED_STTY" 2>/dev/null || true
  BOUNDED_STTY=""
}
# Interrupted while the command ran: end it, and stop.
bounded_abort() { # <exit code>
  trap - INT TERM HUP
  [ -z "$BOUNDED_WD" ] || kill "$BOUNDED_WD" 2>/dev/null || true
  if [ -n "$BOUNDED_DIR" ]; then bounded_end 2; rm -rf "$BOUNDED_DIR"; fi
  [ -z "$BOUNDED_RELAY" ] || kill "$BOUNDED_RELAY" 2>/dev/null || true
  bounded_tty_back
  { { echo; echo "error: interrupted; the command that was running was stopped"; } >&"$BOUNDED_ERR"; } 2>/dev/null || true
  exit "$1"
}

# The private key that opens the store, held as key_identity does (AGE_ID_FILE
# or AGE_ID_KEY; see "keys"): --identity FILE (or - for standard input), else
# the command SECRETS_IDENTITY_COMMAND, else the key file SECRETS_IDENTITY,
# else one pasted at a terminal. STORE_KEY_FROM says which. Fails (1) when
# there is none (and, without a person, when the key cannot be had: KEY_WHY).
store_identity() { # [--identity value]
  local key=""
  AGE_ID_FILE=""; AGE_ID_KEY=""; KEY_WHY=""; KEY_ERR=""
  age_tool
  if [ "${1:-}" = - ]; then
    key_identity -; STORE_KEY_FROM="the key on standard input"
  elif [ -n "${1:-}" ]; then
    store_identity_file "$1"; STORE_KEY_FROM="$1"
  elif [ -n "$SECRETS_IDENTITY_COMMAND" ]; then
    store_identity_command "$SECRETS_IDENTITY_COMMAND"; STORE_KEY_FROM="the key SECRETS_IDENTITY_COMMAND printed"
  elif [ -n "$SECRETS_IDENTITY" ]; then
    store_identity_file "$SECRETS_IDENTITY"; STORE_KEY_FROM="SECRETS_IDENTITY ($SECRETS_IDENTITY)"
  elif [ "$STORE_NO_PROMPT" = 1 ]; then
    key_fail no-key "no key is configured (SECRETS_IDENTITY or SECRETS_IDENTITY_COMMAND), so the key is pasted at a terminal"
  elif [ -t 0 ]; then
    echo "This server's secrets are kept encrypted. Paste the key that opens them (AGE-SECRET-KEY-...)" >&2
    echo "and press Enter; it is not shown, and not written anywhere." >&2
    IFS= read -rs key || true
    echo >&2
    key="${key//[[:space:]]/}"
    case "$key" in AGE-SECRET-KEY-*) ;; *) die "that is not an age private key (it starts with AGE-SECRET-KEY-)" ;; esac
    AGE_ID_KEY="$key"; STORE_KEY_FROM="the key pasted at the terminal"
  else
    return 1
  fi
}

# A key file: a plain age identity file (used where it is), or one protected
# by a passphrase (an age file itself), which age asks for at the terminal;
# then the key it holds is kept in memory.
store_identity_file() { # <file>
  local out
  [ -r "$1" ] && [ -f "$1" ] \
    || key_fail key-missing "cannot read the key file $1"
  if is_age_file "$1"; then
    { [ "$STORE_NO_PROMPT" = 0 ] && [ -t 0 ] && [ -t 2 ]; } \
      || key_fail passphrase "$1 is protected by a passphrase, which is typed at a terminal: run 'eigenmatrix secrets unlock' at one (to start unattended, see docs/security.md)"
    echo "The key that opens this server's secrets, $1, is protected by a passphrase." >&2
    out="$("$AGE" -d "$1")" || die "the passphrase did not open $1; nothing was changed"
    AGE_ID_KEY="$(printf '%s\n' "$out" | grep -m1 '^AGE-SECRET-KEY-' || true)"
    out=""
    [ -n "$AGE_ID_KEY" ] || die "$1 holds no age private key (AGE-SECRET-KEY-...)"
  else
    grep -q '^AGE-SECRET-KEY-' "$1" || key_fail refused "$1 holds no age private key (AGE-SECRET-KEY-...)"
    AGE_ID_FILE="$1"
  fi
}

# The key a command prints (a password manager's command line, say): run
# with bounded_run, SECRETS_IDENTITY_TIMEOUT seconds to finish, its error
# output eigenmatrix's. At a terminal (on_terminal) it may ask there; without
# one, or without a person (STORE_NO_PROMPT), it has no terminal (and
# without a person nothing to read either). Its standard output is
# captured (bounded_run: through a pipe, read while it runs, into memory;
# nothing of it is on disk) and is never shown or logged.
store_identity_command() { # <command>
  local out rc=0 how=detached
  if [ "$STORE_NO_PROMPT" = 0 ] && on_terminal; then how=tty; fi
  if [ "$STORE_NO_PROMPT" = 1 ]; then bounded_run "$SECRETS_IDENTITY_TIMEOUT" detached capture - bash -c "$1" </dev/null
  else bounded_run "$SECRETS_IDENTITY_TIMEOUT" "$how" capture - bash -c "$1"; fi
  out="$BOUNDED_OUT"; rc="$BOUNDED_RC"; BOUNDED_OUT=""
  case "$rc" in
    0) ;;
    124) out=""; key_fail command-timeout "the command that prints the key (SECRETS_IDENTITY_COMMAND) did not finish within $SECRETS_IDENTITY_TIMEOUT seconds (SECRETS_IDENTITY_TIMEOUT); nothing was changed" ;;
    *) out=""; key_fail command-failed "the command that prints the key (SECRETS_IDENTITY_COMMAND) failed (exit $rc; what it printed is not shown); nothing was changed" ;;
  esac
  AGE_ID_KEY="$(printf '%s\n' "$out" | tr -d ' \t\r' | grep -m1 '^AGE-SECRET-KEY-' || true)"
  out=""; AGE_ID_FILE=""
  [ -n "$AGE_ID_KEY" ] || key_fail command-no-key "the command that prints the key (SECRETS_IDENTITY_COMMAND) printed no age private key (a line AGE-SECRET-KEY-...); what it printed is not shown. Nothing was changed"
}

store_key_needed() {
  echo "the secrets are kept encrypted, and no key to open them was found: set SECRETS_IDENTITY (a key file) or SECRETS_IDENTITY_COMMAND (a command that prints the key) in $CONFIG_FILE, give --identity FILE (or --identity - to read it from standard input), or run this at a terminal to paste it. See docs/security.md"
}

store_locked_message() {
  echo "the secrets of this server are kept encrypted ($SECRETS_STORE) and are not open, as after a reboot or 'eigenmatrix secrets lock'. Open them with 'eigenmatrix secrets unlock', then start the server with 'eigenmatrix up' (which also opens them by itself). See docs/security.md"
}

# Open: used as it is, unless it is not what the store holds now or another
# DATA_DIR's (runtime_current). Locked, and the command may open the store:
# open it; may not: stop.
store_open() {
  if store_unlocked; then runtime_current; return 0; fi
  [ "$SECRETS_MAY_UNLOCK" = 1 ] || die "$(store_locked_message)"
  store_unlock ""
}

# Open the store into the tmpfs. Decrypted and unpacked into a folder in it
# first, and moved into place only once all of it was read and authenticated:
# a wrong key, or a store that was changed, damaged or cut short, leaves
# nothing open and nothing changed.
# (Without a person, stops with EXIT_LOCKED instead when the key cannot be
# had or does not open the store: key_fail.)
store_unlock() { # [--identity value]
  store_unlocked && return 0
  store_identity "${1:-}" || die "$(store_key_needed)"
  if runtime_mounted; then runtime_wipe; fi
  runtime_mount
  local stage err st=() msg errexit=0
  stage="$(mktemp -d "$SECRETS_RUNTIME/.unlock.XXXXXX")" || die "cannot write in $SECRETS_RUNTIME"
  err="$SECRETS_RUNTIME/.unlock.errors"
  [[ $- == *e* ]] && errexit=1
  set +e
  age_decrypt "$SECRETS_STORE" 2>"$err" | tar -x -C "$stage" --numeric-owner -p 2>/dev/null
  st=("${PIPESTATUS[@]}")
  [ "$errexit" = 0 ] || set -e
  msg=""
  if [ "${st[0]}" != 0 ]; then msg="$(age_failure "$SECRETS_STORE" "$(cat "$err")")"
  elif [ "${st[1]}" != 0 ]; then msg="$SECRETS_STORE opens, but what is inside is not a readable secrets folder. Nothing was changed"
  elif [ ! -s "$stage/$STORE_RECIPIENTS" ]; then msg="$SECRETS_STORE opens, but is not a store eigenmatrix wrote (it lists no keys). Nothing was changed"
  fi
  if [ -n "$msg" ]; then runtime_unmount; key_fail refused "$msg"; fi
  rm -f "$err"
  ( shopt -s dotglob nullglob; mv -- "$stage"/* "$SECRETS_RUNTIME"/ ) || { runtime_unmount; die "cannot move the secrets into place in $SECRETS_RUNTIME"; }
  rmdir "$stage"
  runtime_state_new "$STORE_KEY_FROM"
  # 'boot' told someone the server waits for its key: it does no longer.
  locked_marker_clear
  info "unlocked: the secrets are open in memory at $SECRETS_RUNTIME, with $STORE_KEY_FROM$([ "$RUNTIME_NOSWAP" = yes ] || echo ' (this kernel cannot keep that memory out of swap; see docs/security.md)')"
}

# Encrypted, a folder of readable secrets at SECRETS_HOME is a leftover of
# 'secrets enable' (removed once the services read the folder in memory).
# What it has that the open folder lacks is taken in; a secret that differs stops eigenmatrix, which
# does not choose between them. PLAIN_LEFT says it is to be removed.
PLAIN_LEFT=""
plain_leftover() {
  PLAIN_LEFT=""
  store_on && [ -d "$SECRETS_HOME" ] || return 0
  local f rel differ=""
  while IFS= read -r -d '' f; do
    rel="${f#"$SECRETS_HOME"/}"
    # (The derived files are written from the others on every run. The
    # bridges' folders are the bridges' own, and a running bridge may have
    # rewritten its config in the old one: what was copied into memory is
    # the one in use, with the same tokens, as only eigenmatrix changes those.)
    case "$rel" in .eigenmatrix-new.*|synapse.pgpass|turn_shared_secret|livekit_keys.yaml|hookshot_config.yml|draupnir_config.yaml|sygnal_config.yaml|maubot_config.yaml|maubot_admin_hash|maubot_forgejo.yaml|baibot_config.yaml|musicbot_config.toml|valkey.conf|appservices/*|last-good/*|last-good.[12]/*) continue ;; esac
    case "$rel" in bridges/*/*)
      local b="${rel#bridges/}"; b="${b%%/*}"
      [ -d "$SECRETS_DIR/bridges/$b" ] || differ="$differ $rel"
      continue ;;
    esac
    if [ -f "$SECRETS_DIR/$rel" ]; then
      cmp -s "$f" "$SECRETS_DIR/$rel" || differ="$differ $rel"
    elif perm_row "$SECRETS_DIR/$rel" f; then
      install_file "$f" "$SECRETS_DIR/$rel"
    else
      differ="$differ $rel"
    fi
  done < <(find "$SECRETS_HOME" -type f -print0)
  [ -z "$differ" ] || die "the secrets are kept encrypted ($SECRETS_STORE), but there is also a folder of readable secrets, $SECRETS_HOME, and the two differ in:$differ. eigenmatrix does not choose between them: keep the right one (the one the running server uses), move the other away, and run eigenmatrix again (see docs/security.md)"
  PLAIN_LEFT=1
}

# After 'compose up' started every service from the folder in memory: the
# readable leftover goes.
retire_plain_secrets() {
  [ -n "$PLAIN_LEFT" ] && [ -d "$SECRETS_HOME" ] || return 0
  rm -rf -- "$SECRETS_HOME" || die "could not remove $SECRETS_HOME"
  PLAIN_LEFT=""
  info "removed the readable secrets folder $SECRETS_HOME: the secrets are kept encrypted in $SECRETS_STORE"
  deleted_blocks_note
}

deleted_blocks_note() {
  cat <<EOT
Deleting a file does not wipe it from every disk: on SSDs, copy-on-write file
systems (btrfs, ZFS), in snapshots, and in copies and backups made before,
the readable secrets can remain for someone who gets the disk. What can be
changed without harm, and how, is in docs/security.md (Rotating secrets);
for the rest, and for the database, the answer is full-disk encryption.
EOT
}

# The key options of 'secrets enable' and 'secrets rotate': --save FILE
# [--passphrase] (a new key), --identity FILE (a key file there is) or
# --command CMD (a command that prints a key there is). At most one; in
# KEY_SAVE, KEY_PASS, KEY_FILE, KEY_CMD; KEY_N how many were given.
KEY_SAVE=""; KEY_PASS=0; KEY_FILE=""; KEY_CMD=""; KEY_N=0
store_key_args() { # <usage> <args>...
  local usage="$1"; shift
  KEY_SAVE=""; KEY_PASS=0; KEY_FILE=""; KEY_CMD=""; KEY_N=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --save) [ $# -ge 2 ] || die "--save needs a file name"; KEY_SAVE="$2"; shift ;;
      --save=*) KEY_SAVE="${1#--save=}" ;;
      --passphrase) KEY_PASS=1 ;;
      --identity) [ $# -ge 2 ] || die "--identity needs a key file"; KEY_FILE="$2"; shift ;;
      --identity=*) KEY_FILE="${1#--identity=}" ;;
      --command) [ $# -ge 2 ] || die "--command needs the command, as one argument (in quotes)"; KEY_CMD="$2"; shift ;;
      --command=*) KEY_CMD="${1#--command=}" ;;
      *) die "$usage" ;;
    esac
    shift
  done
  [ -z "$KEY_SAVE" ] || { KEY_N=$((KEY_N + 1)); case "$KEY_SAVE" in /*) ;; *) KEY_SAVE="$PWD/$KEY_SAVE" ;; esac; }
  [ -z "$KEY_FILE" ] || { KEY_N=$((KEY_N + 1)); case "$KEY_FILE" in /*) ;; *) KEY_FILE="$PWD/$KEY_FILE" ;; esac; }
  [ -z "$KEY_CMD" ] || KEY_N=$((KEY_N + 1))
  [ "$KEY_N" -le 1 ] || die "give one of --save, --identity and --command"
  [ "$KEY_PASS" = 0 ] || [ -n "$KEY_SAVE" ] || die "--passphrase goes with --save: it protects the key file that makes"
}

# A key file must not be where it travels with what it opens.
store_key_place() { # <file>
  local where; where="$(identity_place_problem "$1")"
  [ -z "$where" ] || die "$1 is $where. Those are copied to other disks and into backups, and the key must not travel with what it opens. Choose a place outside both (another disk or a USB stick; see docs/security.md)"
  ! path_inside "$1" "$SECRETS_HOME" || die "$1 is inside the secrets folder $SECRETS_HOME; choose a place outside DATA_DIR and BACKUP_DIR"
}

# The key the options name (store_key_args), held as store_identity holds
# one: made now (--save; at a terminal shown once to be stored away, unless
# --passphrase protects the file), a key file (--identity) or the key a
# command prints (--command). NEW_KEY_SETTING and NEW_KEY_VALUE: what
# config.env is to say from now on. Fails (1) when no option was given.
NEW_KEY_SETTING=""; NEW_KEY_VALUE=""
store_new_key() {
  local key secret tmp ans tries=0
  NEW_KEY_SETTING=""; NEW_KEY_VALUE=""; AGE_ID_FILE=""; AGE_ID_KEY=""
  age_tool
  if [ -n "$KEY_SAVE" ]; then
    [ ! -e "$KEY_SAVE" ] || die "$KEY_SAVE already exists; eigenmatrix does not overwrite a key file"
    store_key_place "$KEY_SAVE"
    [ -d "$(dirname "$KEY_SAVE")" ] || die "the folder $(dirname "$KEY_SAVE") does not exist"
    [ "$KEY_PASS" = 0 ] || { [ -t 0 ] && [ -t 2 ]; } || die "--passphrase: the passphrase is typed at a terminal; run this at one"
    key="$("$AGE_KEYGEN" 2>/dev/null)" || die "age-keygen failed"
    secret="$(printf '%s\n' "$key" | grep -m1 '^AGE-SECRET-KEY-' || true)"
    [ -n "$secret" ] || die "age-keygen made no key"
    if [ "$KEY_PASS" = 1 ]; then
      tmp="$(mktemp "$KEY_SAVE.XXXXXX")" || die "cannot write next to $KEY_SAVE"
      echo "Choose the passphrase that protects the new key file $KEY_SAVE; it is asked for at every unlock." >&2
      printf '%s\n' "$key" | "$AGE" -p -o "$tmp" || { rm -f "$tmp"; die "the key file was not written; nothing was changed"; }
      mv -f "$tmp" "$KEY_SAVE" || { rm -f "$tmp"; die "cannot write $KEY_SAVE"; }
    else
      if [ -t 0 ] && [ -t 1 ]; then
        cat <<EOT

============================================================================
 The key that opens this server's secrets. It is shown this once. It is
 written to $KEY_SAVE for unlocking unattended; keep a copy of it
 away from this server too (a password manager, a printout): if the server's
 disks are lost, so is the key file, and with it the encrypted secrets in
 every backup.

   $secret

============================================================================

EOT
        while :; do
          read -r -p "To show it is stored, type its last 6 characters: " ans || ans=""
          [ "$ans" = "${secret: -6}" ] && break
          tries=$((tries + 1))
          [ "$tries" -lt 3 ] || die "not confirmed; nothing was changed (no key was saved)"
          echo "That does not match. Look again at the end of the key."
        done
        unset ans
      fi
      ( umask 077; printf '%s\n' "$key" > "$KEY_SAVE" ) || die "cannot write $KEY_SAVE"
    fi
    key=""
    chmod 600 "$KEY_SAVE" 2>/dev/null || true
    info "the new key is in $KEY_SAVE$([ "$KEY_PASS" = 0 ] || echo ', protected by the passphrase')"
    AGE_ID_KEY="$secret"; secret=""
    NEW_KEY_SETTING=SECRETS_IDENTITY; NEW_KEY_VALUE="$KEY_SAVE"; STORE_KEY_FROM="the new key ($KEY_SAVE)"
  elif [ -n "$KEY_FILE" ]; then
    store_key_place "$KEY_FILE"
    store_identity_file "$KEY_FILE"
    NEW_KEY_SETTING=SECRETS_IDENTITY; NEW_KEY_VALUE="$KEY_FILE"; STORE_KEY_FROM="$KEY_FILE"
  elif [ -n "$KEY_CMD" ]; then
    case "$KEY_CMD" in *[\"\$\`\\]*)
      die "eigenmatrix cannot write a command with \", \$, \` or \\ in it into $CONFIG_FILE: set SECRETS_IDENTITY_COMMAND there yourself, in single quotes, and run this again without --command" ;;
    esac
    store_identity_command "$KEY_CMD"
    NEW_KEY_SETTING=SECRETS_IDENTITY_COMMAND; NEW_KEY_VALUE="$KEY_CMD"; STORE_KEY_FROM="the key the command printed"
  else
    return 1
  fi
}

# config.env names the new key (store_new_key), and no other.
store_key_setting() {
  [ -n "$NEW_KEY_SETTING" ] || return 0
  local other=SECRETS_IDENTITY_COMMAND
  [ "$NEW_KEY_SETTING" != SECRETS_IDENTITY_COMMAND ] || other=SECRETS_IDENTITY
  [ -z "${!other}" ] || config_put "$other" ""
  config_put "$NEW_KEY_SETTING" "$NEW_KEY_VALUE"
}

# Its containers run: something of the stack is up.
stack_running() { [ -f "$COMPOSE_FILE" ] && [ -n "$(compose ps -q 2>/dev/null)" ]; }

SECRETS_USAGE="usage: eigenmatrix secrets <command>
  secrets                     whether the secrets are kept encrypted on disk, whether they are
                              open, and which key opens them
  secrets enable --save FILE [--passphrase] | --identity FILE | --command CMD
                              keep them encrypted on disk from now on, opened into memory while the
                              server runs. The key: a new one written to FILE (outside DATA_DIR and
                              BACKUP_DIR; --passphrase protects it with one typed at every unlock),
                              a key file there is, or the key a command prints (a password manager)
  secrets unlock [--identity FILE|-] [--no-prompt]
                              open them into memory (after a reboot), then 'eigenmatrix up'.
                              --no-prompt: ask for nothing; exit 75 (saying why) when the key needs
                              a person (a passphrase, no key, a key file or command that fails)
  secrets lock                stop the server and close them (only the encrypted store is left)
  secrets save                write what changed in the folder in memory to the encrypted store now
  secrets rotate --save FILE [--passphrase] | --identity FILE | --command CMD
                              encrypt them to a new key instead of the one there is
  secrets add-key <public key>
                              also encrypt them to a key kept elsewhere (age1...), for recovery
  secrets off                 back to readable files on disk (asks no question; says what it means)
  secrets set <NAME>          keep a secret setting (DB_ADMIN_PASSWORD, TURN_SHARED_SECRET,
                              BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD, OIDC_CLIENT_SECRET,
                              SMTP_PASSWORD, BRIDGE_TELEGRAM_API_HASH,
                              BRIDGE_EMAIL_RELAY_PASSWORD, WEBHOOKS_GITHUB_WEBHOOK_SECRET,
                              WEBHOOKS_GITHUB_OAUTH_SECRET, WEBHOOKS_GITLAB_WEBHOOK_SECRET,
                              WEBHOOKS_JIRA_WEBHOOK_SECRET, WEBHOOKS_JIRA_OAUTH_SECRET,
                              FORGEJO_OAUTH_CLIENT_SECRET, AI_BOT_API_KEY,
                              FETCHERY_BOT_ACCESS_TOKEN, FETCHERY_GUEST_TOKEN,
                              MUSIC_BOT_ACCESS_TOKEN, MAUBOT_DB_PASSWORD) in the
                              secrets folder, its value asked for (not shown) or read from
                              standard input; removed from the settings file; applied with
                              'up' if it changed
  secrets move [<NAME>...]    move the secret settings config.env and integrations.env hold into the
                              secrets folder, unchanged (all of them, or those named)
  secrets unset <NAME>        remove one from the secrets folder (a settings file's is used then)
  secrets renew --list        list the generated secrets active on this server that can be renewed,
                              and the identity/encryption keys that are never renewed
  secrets renew <NAME>...     regenerate one or more generated secrets, apply them with 'up', and
                              prove each old credential is refused by its running service
See docs/security.md."

cmd_secrets() {
  local sub="${1:-status}"; [ $# -gt 0 ] && shift
  case "$sub" in
    show|status) secrets_status "$@" ;;
    enable)  secrets_enable "$@" ;;
    unlock)  secrets_unlock "$@" ;;
    lock)    secrets_lock "$@" ;;
    save)    secrets_save "$@" ;;
    rotate)  secrets_rotate "$@" ;;
    add-key) secrets_add_key "$@" ;;
    off)     secrets_off "$@" ;;
    set)     secrets_set "$@" ;;
    move)    secrets_move "$@" ;;
    unset)   secrets_unset "$@" ;;
    renew)   secrets_renew "$@" ;;
    -h|--help|help) echo "$SECRETS_USAGE" ;;
    *) echo "$SECRETS_USAGE" >&2; die "unknown secrets command: $sub" ;;
  esac
}

# How the key is found, for status and doctor.
store_key_source() {
  if [ -n "$SECRETS_IDENTITY_COMMAND" ]; then echo "the command SECRETS_IDENTITY_COMMAND (unattended if the command needs nobody)"
  elif [ -n "$SECRETS_IDENTITY" ] && is_age_file "$SECRETS_IDENTITY"; then echo "the key file SECRETS_IDENTITY ($SECRETS_IDENTITY), protected by a passphrase typed at each unlock"
  elif [ -n "$SECRETS_IDENTITY" ]; then echo "the key file SECRETS_IDENTITY ($SECRETS_IDENTITY), unattended"
  else echo "none configured: the key is pasted at a terminal, or given with --identity"; fi
}

secrets_status() {
  [ $# = 0 ] || die "$SECRETS_USAGE"
  local r where
  if ! store_on; then
    echo "The secrets are readable files in $SECRETS_HOME (root's, 700; not encrypted on disk)."
    if [ -n "$SECRETS_IDENTITY$SECRETS_IDENTITY_COMMAND" ]; then
      echo "A key is set ($(store_key_source)), but they are not encrypted yet: 'eigenmatrix secrets enable' does that."
    else
      echo "To keep them encrypted on disk, opened into memory only while the server runs:"
      echo "  eigenmatrix secrets enable --save FILE      (FILE outside DATA_DIR and BACKUP_DIR; see docs/security.md)"
    fi
    secret_settings_status
    return 0
  fi
  echo "The secrets are kept encrypted in $SECRETS_STORE (written $(date -u -r "$SECRETS_STORE" +%Y-%m-%dT%H:%M:%SZ))."
  if store_unlocked; then
    echo "Open in memory at $SECRETS_RUNTIME (a tmpfs$([ "$(state_get noswap)" = yes ] && echo ', never swapped' || echo ' that may be swapped'))"
    echo "  since $(state_get opened)"
    echo "Encrypted to:"
    while IFS= read -r r; do echo "  ${r:0:24}...${r: -8}"; done < <(store_recipients)
  else
    echo "LOCKED: not open, so the services that read them cannot start."
    echo "  'eigenmatrix secrets unlock', then 'eigenmatrix up' (which also opens them by itself)"
  fi
  echo "Opened with: $(store_key_source)"
  if [ -n "$SECRETS_IDENTITY" ]; then
    where="$(identity_place_problem "$SECRETS_IDENTITY")"
    [ -z "$where" ] || echo "  warning: it is $where, so it is copied along with what it opens; move it"
    [ "$SECRETS_IDENTITY" != "$BACKUP_IDENTITY" ] || echo "  note: it is also the backup key (BACKUP_IDENTITY); see docs/security.md"
  fi
  secret_settings_status
  return 0
}

secrets_unlock() {
  local identity="" noprompt=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --identity) [ $# -ge 2 ] || die "--identity needs a key file (or - for standard input)"; identity="$2"; shift ;;
      --identity=*) identity="${1#--identity=}" ;;
      --no-prompt) noprompt=1 ;;
      *) die "usage: eigenmatrix secrets unlock [--identity FILE|-] [--no-prompt]" ;;
    esac
    shift
  done
  store_on || die "the secrets are not kept encrypted (there is no $SECRETS_STORE): nothing to unlock. 'eigenmatrix secrets' says more"
  check_tools
  if store_unlocked; then info "the secrets are open already, in $SECRETS_RUNTIME"; locked_marker_clear; return 0; fi
  if [ "$noprompt" = 1 ]; then
    # EXIT_LOCKED only for a key that needs a person (locked_stop; see "a
    # locked server at boot"): any other stop on the way is 1 (main's
    # exit_normalise).
    secure_data_dir
    STORE_NO_PROMPT=1
    store_unlock "$identity"
    STORE_NO_PROMPT=0
  else
    secure_data_dir
    store_unlock "$identity"
  fi
  stack_running || echo "Start the server with: eigenmatrix up"
}

# --------------------------------------------- a locked server at boot ----
#
# With the secrets kept encrypted, a reboot leaves the server down until the
# store is opened (see "the secrets store"). 'eigenmatrix boot' is what a boot
# script runs (contrib/systemd, contrib/unraid), on every kind of key:
#   - not kept encrypted: nothing to do (Docker starts the containers by
#     itself); exit 0.
#   - kept encrypted: open the store without a person (STORE_NO_PROMPT), then
#     'up'; exit 0, or 1 if that fails.
#   - when the store cannot be opened without a person (a key behind a
#     passphrase, no key configured, a key file that is not there, a key
#     command that fails, takes too long or prints no key, a key that does
#     not open the store): say so, with the command that starts the server
#     at a terminal, run SECRETS_LOCKED_COMMAND (and any --locked-command)
#     once per boot and reason, and exit EXIT_LOCKED (75). Nothing is started.
# "Once per boot": a marker under /run (a tmpfs, empty after a reboot),
# locked_marker, holds the reason the commands were run for; a later run in
# the same boot runs them again only for another reason, or when one of
# them failed the last time (it is then not written). Opening the store,
# by any command (store_unlock), removes it.
# The key command (store_identity_command) and these commands run without a
# controlling terminal (bounded_run detached), so neither can ask anyone
# anything, and neither outlives its time or an interrupt.
#
# The commands run with 'bash -c', at most SECRETS_LOCKED_TIMEOUT seconds
# each, with nothing to read, their output in eigenmatrix's (the log of the
# boot script), and a clean environment: PATH, HOME, LANG and these, which
# hold no secret (config.env's values are not passed on):
#   EIGENMATRIX_LOCKED_REASON   the reason, KEY_WHY
#   EIGENMATRIX_LOCKED_MESSAGE  the same in a sentence
#   EIGENMATRIX_START_COMMAND   what to run at a terminal to start the server
#   EIGENMATRIX_SERVER_NAME     MATRIX_SERVER_NAME
#   EIGENMATRIX_PROJECT         COMPOSE_PROJECT
# A command that fails or takes too long is reported (by its setting's
# name, not its text); the exit code stays EXIT_LOCKED.

# 75 (EX_TEMPFAIL in sysexits.h): only locked_stop exits with it, and
# 'boot' and 'secrets unlock --no-prompt' turn every other failure into 1
# (exit_normalise), a 75 from anywhere else included.
EXIT_LOCKED=75
# 76: 'boot' started the server (its containers run), but the homeserver
# did not answer within the time 'up' and 'boot' wait (a large database, a
# migration): not "started", not "failed" either. Only 'boot' exits with it
# (boot_unready; BOOT_NOT_READY tells exit_normalise that it is meant).
EXIT_NOT_READY=76; BOOT_NOT_READY=0
# How long 'boot' waits for the services of a server whose secrets are not
# kept encrypted (Docker starts them): as long as 'up' and 'boot' wait together.
BOOT_READY_WAIT=150
# (Beside this server's folder in memory, by its id: two servers never
# share it. A server with no id yet, whose secrets have never been opened in
# memory, has one by its COMPOSE_PROJECT alone, so 'boot' can still say it
# waits.)
locked_marker() { if store_id_have; then echo "$SECRETS_RUNTIME.locked"; else echo "$STORE_RUNTIME_BASE/$COMPOSE_PROJECT.locked"; fi; }
locked_marker_clear() { rm -f "$(locked_marker)" 2>/dev/null || true; }

# What to type at a terminal to open the secrets and start the server.
locked_start_command() {
  local cmd
  cmd="$(printf '%q' "$SELF_DIR/eigenmatrix") up"
  [ "$CONFIG_FILE" = "$SELF_DIR/config.env" ] || cmd="EIGENMATRIX_CONFIG=$(printf '%q' "$CONFIG_FILE") $cmd"
  echo "$cmd"
}

# The store cannot be opened without a person: say why, on standard error.
locked_report() {
  echo "locked ($KEY_WHY): the secrets cannot be opened without a person: $KEY_ERR" >&2
  echo "To start the server, run at a terminal: $(locked_start_command)" >&2
}

# One command for a locked server, named by <label> in the log (never by its
# text, which may hold a webhook's address or a token). Its output goes to
# a file first and then to eigenmatrix's, so a child it leaves running in the
# background cannot hold up whoever reads eigenmatrix's output. Fails (1) if
# it fails or takes too long.
locked_command_run() { # <label> <command>
  local rc=0 home lang out
  home="$(printenv HOME || echo /)"; lang="$(printenv LANG || echo C)"
  out="$(mktemp)" || { warn "cannot make a temporary file; $1 was not run"; return 1; }
  info "running $1 (the command for a locked server)"
  bounded_run "$SECRETS_LOCKED_TIMEOUT" detached "$out" out env -i PATH="$PATH" HOME="$home" LANG="$lang" \
    EIGENMATRIX_LOCKED_REASON="$KEY_WHY" EIGENMATRIX_LOCKED_MESSAGE="$KEY_ERR" \
    EIGENMATRIX_START_COMMAND="$(locked_start_command)" \
    EIGENMATRIX_SERVER_NAME="$MATRIX_SERVER_NAME" EIGENMATRIX_PROJECT="$COMPOSE_PROJECT" \
    bash -c "$2" </dev/null
  rc="$BOUNDED_RC"
  cat "$out"; rm -f "$out"
  case "$rc" in
    0) return 0 ;;
    124) warn "$1 (the command for a locked server) did not finish within $SECRETS_LOCKED_TIMEOUT seconds (SECRETS_LOCKED_TIMEOUT)" ;;
    *) warn "$1 (the command for a locked server) failed (exit $rc)" ;;
  esac
  return 1
}

# Locked, and no person to open it: tell, once per boot and reason.
boot_locked() { # <extra command>...
  local marker cmd ok=1 n=0
  marker="$(locked_marker)"
  locked_report
  if [ -f "$marker" ] && [ "$(cat "$marker" 2>/dev/null)" = "$KEY_WHY" ]; then
    info "the commands for a locked server ran already in this boot, for the same reason ($marker); not again"
    return 0
  fi
  if [ -n "$SECRETS_LOCKED_COMMAND" ]; then
    n=1; locked_command_run SECRETS_LOCKED_COMMAND "$SECRETS_LOCKED_COMMAND" || ok=0
  fi
  local i=0
  for cmd in "$@"; do
    i=$((i + 1)); n=$((n + 1))
    locked_command_run "--locked-command #$i" "$cmd" || ok=0
  done
  [ "$n" -gt 0 ] || info "SECRETS_LOCKED_COMMAND is not set: nothing else is told (see docs/security.md)"
  if [ "$ok" = 1 ]; then
    { mkdir -p -m 700 "$STORE_RUNTIME_BASE" && printf '%s\n' "$KEY_WHY" > "$marker"; } 2>/dev/null \
      || warn "could not write $marker: a later run in this boot tells again"
  else
    rm -f "$marker" 2>/dev/null || true
    warn "not marked as told: the next run in this boot runs the commands for a locked server again"
  fi
}

# The store cannot be opened without a person (key_fail with
# STORE_NO_PROMPT): say so ('boot': and tell, boot_locked, with its
# --locked-command), and stop with EXIT_LOCKED. The only place that exits
# with it; LOCKED_EXIT tells exit_normalise that it is meant.
LOCKED_BOOT=0; LOCKED_EXTRA=(); LOCKED_EXIT=0
locked_stop() {
  STORE_NO_PROMPT=0
  if [ "$LOCKED_BOOT" = 1 ]; then boot_locked ${LOCKED_EXTRA[@]+"${LOCKED_EXTRA[@]}"}
  else locked_report; fi
  LOCKED_EXIT=1
  exit "$EXIT_LOCKED"
}

# The EXIT trap of 'boot' and 'secrets unlock --no-prompt' (main): they end
# in 0, EXIT_LOCKED (from locked_stop only), EXIT_NOT_READY and EXIT_UNREADY
# (boot only, from cmd_boot and boot_unready) or 1, whatever stopped them (a die, a command failing under set -e with its
# own code, bash's 2 for a syntax error in config.env).
exit_normalise() {
  local rc=$?
  [ "$rc" = 0 ] && return 0
  [ "$rc" = "$EXIT_LOCKED" ] && [ "$LOCKED_EXIT" = 1 ] && return 0
  [ "$rc" = "$EXIT_NOT_READY" ] && [ "$BOOT_NOT_READY" = 1 ] && return 0
  [ "$rc" = "$EXIT_UNREADY" ] && [ "$READY_EXIT" = 1 ] && return 0
  exit 1
}

BOOT_USAGE="usage: eigenmatrix boot [--locked-command CMD]"
cmd_boot() {
  local extra=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --locked-command) [ $# -ge 2 ] || die "--locked-command needs the command, as one argument (in quotes)"; extra+=("$2"); shift ;;
      --locked-command=*) extra+=("${1#--locked-command=}") ;;
      *) die "$BOOT_USAGE" ;;
    esac
    shift
  done
  # config.env names DATA_DIR, so this is a server; without its folder
  # nothing tells whether it keeps its secrets encrypted. At boot that is
  # most likely a disk, pool or share not mounted (yet): a failure, not
  # "nothing to do". (A server never set up has no DATA_DIR either; it has
  # no business being started at boot before 'up' made it.)
  [ -d "$DATA_DIR" ] || die "DATA_DIR ($DATA_DIR, set in $CONFIG_FILE) is not there: the disk, pool or share it is on is not mounted (yet), or the path is wrong. Nothing was started. (A server that was never set up has no DATA_DIR either: run 'eigenmatrix up' once first.)"
  if ! store_on; then
    info "the secrets are not kept encrypted: Docker starts this server's containers by itself after a reboot; nothing to do"
    # (A DATA_DIR with no server in it yet, or a server taken down with
    # 'eigenmatrix down' before the reboot, has no containers: nothing to
    # wait for either.)
    [ -f "$COMPOSE_FILE" ] || return 0
    check_tools
    # (Containers of COMPOSE_PROJECT made from another folder are another
    # server's: said, and not judged by this folder's ports.)
    stack_owner_note
    if [ "$STACK_OWNER_OTHER" = 1 ]; then
      info "the server that runs under '$COMPOSE_PROJECT' is another folder's (see above): nothing to wait for here"
      return 0
    fi
    if [ -z "$(compose ps -aq 2>/dev/null || true)" ]; then
      info "the server has no containers (taken down with 'eigenmatrix down'): nothing is started, nothing to wait for"
      return 0
    fi
    # (A coordinated backup cut short before the reboot: Docker leaves what
    # it stopped stopped.)
    backup_marker_recover boot
    info "waiting for its services to become ready (up to $BOOT_READY_WAIT seconds)"
    READY_GRACE="$READY_BOOT_GRACE"
    stack_ready "$BOOT_READY_WAIT" || boot_unready "the secrets are not kept encrypted, so Docker starts the server"
    info "ready: every service of the server runs"
    return 0
  fi
  check_tools
  # Whose the name is (stack_owner_guard lets 'boot' through, as it does
  # nothing above): another folder's server, or its secrets open in memory,
  # are not taken over without a person ('up' asks at a terminal).
  stack_owner_check ask "eigenmatrix up --take-over"
  # Only a store that cannot be opened without a person ends in
  # EXIT_LOCKED (locked_stop). Everything else runs with set -e in force:
  # the steps here as plain commands, 'up' with strict_run; whatever stops
  # them ends in 1 (main's exit_normalise, and STRICT_RC below).
  if ! store_unlocked; then
    secure_data_dir
    STORE_NO_PROMPT=1; LOCKED_BOOT=1; LOCKED_EXTRA=(${extra[@]+"${extra[@]}"})
    store_unlock ""
    STORE_NO_PROMPT=0; LOCKED_BOOT=0
  else
    info "the secrets are open already, in $SECRETS_RUNTIME"
    locked_marker_clear
  fi
  # ('up' names what is not ready; here it is said once, below.)
  READY_QUIET=1; UP_INTERNAL_LATER=1
  strict_run cmd_up
  READY_QUIET=0; UP_INTERNAL_LATER=0
  [ "$STRICT_RC" = 0 ] || die "starting the server failed (eigenmatrix up stopped with exit code $STRICT_RC; its messages are above)"
  # 'up' does not stop for a service that is slow to become ready; at boot
  # nobody reads its lines, so this says what holds: not started (1),
  # started but the homeserver not answering yet (EXIT_NOT_READY), started
  # but another service not ready (EXIT_UNREADY), or started.
  stack_running || die "eigenmatrix up finished, but none of the server's containers runs"
  READY_GRACE="$READY_BOOT_GRACE"
  stack_ready 30 || boot_unready "the server was started and its containers run"
  # (eigenmatrix's internal account: after 'up', here, where its outcome is
  # kept; with the secrets 'up' loaded in its own process.)
  load_secrets
  up_internal_account
  if [ "$INTERNAL_ACCOUNT_BAD" = 1 ]; then
    echo "not all ready: the server was started and every service is ready, but eigenmatrix's internal account cannot be used (above)" >&2
    READY_EXIT=1
    exit "$EXIT_UNREADY"
  fi
  info "started: the secrets are open and every service is ready"
}

# 'boot': the homeserver or another service is not ready. Says which, and
# exits EXIT_NOT_READY (the homeserver) or EXIT_UNREADY (another service;
# READY_EXIT tells exit_normalise that it is meant).
READY_EXIT=0
boot_unready() { # <what holds>
  local hs_svc; hs_svc="$(hs_service_name)"
  # (A homeserver that keeps crashing is a failure to report, not one that
  # may still be starting: EXIT_UNREADY.)
  if ready_failed "$hs_svc" && [ -z "${READY_CRASH[$hs_svc]-}" ]; then
    echo "not ready (homeserver): $1, but the homeserver does not answer yet: $(ready_reason "$hs_svc"). It may still be starting (a large database, a migration after an update); 'eigenmatrix status' shows when it answers, 'eigenmatrix logs $hs_svc' what it does" >&2
    BOOT_NOT_READY=1
    exit "$EXIT_NOT_READY"
  fi
  ready_report
  echo "not all ready: $1, but not every service is ready: $(ready_names); 'eigenmatrix status' shows them" >&2
  READY_EXIT=1
  exit "$EXIT_UNREADY"
}

secrets_lock() {
  [ $# = 0 ] || die "usage: eigenmatrix secrets lock"
  store_on || die "the secrets are not kept encrypted (there is no $SECRETS_STORE): nothing to lock. 'eigenmatrix secrets' says more"
  check_tools
  if ! runtime_mounted; then info "the secrets are locked already (not open in memory)"; return 0; fi
  # (Written back first, unless the store holds something newer, or they
  # are another DATA_DIR's: runtime_current. Then they are only closed.)
  if store_unlocked && ! runtime_stale && ! runtime_other_data; then SECRETS_DIR="$SECRETS_RUNTIME"; store_seal; fi
  if [ -f "$COMPOSE_FILE" ] && [ -n "$(compose ps -aq 2>/dev/null)" ]; then
    info "stopping the server: its services read their secrets from memory"
    compose down || die "could not stop the stack; the secrets stay open"
  fi
  runtime_unmount
  info "locked: the secrets are only in $SECRETS_STORE, encrypted. 'eigenmatrix secrets unlock' (or 'eigenmatrix up') opens them again"
}

secrets_enable() {
  store_key_args "$SECRETS_USAGE" "$@"
  [ "$(id -u)" = 0 ] || die "keeping the secrets encrypted needs root: they are opened into a folder in memory (a tmpfs) that eigenmatrix mounts. See docs/security.md"
  [ ! -e "$SECRETS_STORE" ] || die "the secrets are kept encrypted already, in $SECRETS_STORE. 'eigenmatrix secrets' shows how they are opened; 'eigenmatrix secrets rotate' changes the key"
  # What can be refused at once is, before anything is read or changed.
  [ "$KEY_N" = 1 ] || [ -n "$SECRETS_IDENTITY$SECRETS_IDENTITY_COMMAND" ] \
    || die "say which key opens the secrets from now on: --save FILE (a new key; --passphrase to protect it), --identity FILE or --command CMD. $SECRETS_USAGE"
  [ -z "$KEY_SAVE" ] || store_key_place "$KEY_SAVE"
  [ -z "$KEY_FILE" ] || store_key_place "$KEY_FILE"
  check_tools
  secure_data_dir
  local running=0 server=0 pubs
  # A server's secrets folder as every command leaves it.
  if initialised; then server=1; ensure_secrets; fi
  ! stack_running || running=1
  if ! store_new_key; then store_identity "" || die "$(store_key_needed)"; fi
  pubs="$(identity_recipients | words)"
  [ -n "$pubs" ] || die "cannot work out the public key of $STORE_KEY_FROM (is it an age key, AGE-SECRET-KEY-...?); nothing was changed"
  # Until the new store is in place an interruption leaves the readable
  # folder as it was, and the folder in memory is closed again.
  trap 'runtime_unmount >/dev/null 2>&1 || true' EXIT
  runtime_mount
  runtime_wipe
  if [ -d "$SECRETS_HOME" ]; then
    # (By tar: the bridges may run, and their folders in it are theirs.)
    tar_copy "$SECRETS_HOME" "$SECRETS_RUNTIME" || die "could not copy $SECRETS_HOME into memory; nothing was changed"
  fi
  SECRETS_DIR="$SECRETS_RUNTIME"
  info "encrypting the secrets to $(wc -w <<<"$pubs") key(s) ($STORE_KEY_FROM), and checking that it opens them"
  # shellcheck disable=SC2086
  store_rekey $pubs
  store_key_setting
  store_rekey_commit
  runtime_state_new "$STORE_KEY_FROM"
  trap - EXIT
  info "the secrets are kept encrypted in $SECRETS_STORE from now on, and open in memory at $SECRETS_RUNTIME"
  if [ "$running" = 1 ]; then
    info "starting the services that read secrets again, from memory (each once)"
    cmd_up
  elif [ "$server" = 1 ]; then
    prepare
    retire_plain_secrets
  fi
  cat <<EOT

After a reboot the folder in memory is gone and the services that read
secrets do not start until it is opened again: 'eigenmatrix secrets unlock'
and 'eigenmatrix up'. With the key in a file or behind a command that needs
nobody, that can run at boot: see docs/security.md (contrib/systemd,
contrib/unraid). Backups now hold the encrypted store; without a backup key
of their own they are encrypted to this key (docs/backups.md).
EOT
}

secrets_rotate() {
  store_key_args "$SECRETS_USAGE" "$@"
  [ "$KEY_N" = 1 ] || die "say which key is to open the secrets from now on: --save FILE [--passphrase], --identity FILE or --command CMD"
  store_on || die "the secrets are not kept encrypted; 'eigenmatrix secrets enable' does that"
  check_tools
  SECRETS_MAY_UNLOCK=1
  ensure_secrets
  local old new both
  old="$(store_recipients | words)"
  store_new_key
  new="$(identity_recipients | words)"
  [ -n "$new" ] || die "cannot work out the public key of $STORE_KEY_FROM; nothing was changed"
  [ "$new" != "$old" ] || die "the secrets are encrypted to that key already; nothing was changed"
  # First to both keys, so that either opens the store until config.env
  # names the new one; then to the new one only.
  both="$(printf '%s\n' $old $new | awk '!seen[$0]++' | words)"
  # shellcheck disable=SC2086
  if recipients_ok $both >/dev/null; then store_rekey $both; store_rekey_commit; fi
  store_key_setting
  # shellcheck disable=SC2086
  store_rekey $new
  store_rekey_commit
  info "the secrets are encrypted to the new key now; the old one no longer opens $SECRETS_STORE"
  echo "Backups made before keep the store they had: keep the old key as long as you keep them."
}

secrets_add_key() {
  [ $# = 1 ] || die "usage: eigenmatrix secrets add-key <public key (age1...)>"
  local r="$1" cur why
  [[ $r =~ ^age1[0-9a-z]+$ ]] || die "'$r' is not an age public key (age1...)"
  store_on || die "the secrets are not kept encrypted; 'eigenmatrix secrets enable' does that"
  check_tools
  SECRETS_MAY_UNLOCK=1
  ensure_secrets
  cur="$(store_recipients | words)"
  case " $cur " in *" $r "*) info "the secrets are encrypted to that key already"; return 0 ;; esac
  age_tool
  # shellcheck disable=SC2086
  why="$(recipients_ok $cur "$r")" || die "age refuses this key together with the ones there are: $why"
  # Checked with the key that opens the store now, which stays one of them.
  store_identity "" || die "$(store_key_needed)"
  # shellcheck disable=SC2086
  store_rekey $cur "$r"
  store_rekey_commit
  info "the secrets are encrypted to $(( $(wc -w <<<"$cur") + 1 )) keys now; any one of them opens them"
}

# --- the secret settings (see "secret settings")

secret_setting_known() { # <NAME>
  [ "${SETTING_KIND[$1]:-}" = secret ] \
    || die "'$1' is not a secret setting eigenmatrix keeps; these are: $(secret_setting_names | grep -v '^BRIDGE_.*_DB_PASSWORD$' | words) BRIDGE_<NAME>_DB_PASSWORD. See docs/security.md#secret-settings"
}

# What a setting itself needs before a value is taken (the provider's client
# secret: a provider that has one).
secret_setting_precheck() { # <NAME>
  local part
  if part="$(secret_setting_part "$1")"; then
    [ "$DATABASE" = external ] || die "$1 is the password of a role on an external database server (DATABASE=external); the bundled server's roles and passwords are eigenmatrix's own"
    case "$part" in
      "bridge imessage") die "the iMessage bridge keeps its data in a file of its own, not in PostgreSQL: it has no database password" ;;
      "bridge irc") die "Heisenbridge (irc) keeps its state on Matrix and does not use PostgreSQL: it has no database password" ;;
    esac
    return 0
  fi
  [ "$1" = OIDC_CLIENT_SECRET ] || return 0
  [ -n "$OIDC_ISSUER" ] || die "OIDC_ISSUER is not set in $CONFIG_FILE: there is no provider to set a client secret for"
  oidc_secret_needed || die "OIDC_AUTH_METHOD=none: the provider's application has no client secret"
}

# What each setting is for, in the prompt.
secret_setting_what() { # <NAME>
  case "$1" in
    DB_ADMIN_PASSWORD) echo "The password of $DB_ADMIN_USER on the database server $DB_HOST" ;;
    TURN_SHARED_SECRET) echo "The shared secret of your TURN relay${TURN_URIS:+ ($TURN_URIS)}" ;;
    BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD) echo "The password of BlueBubbles Server at $BRIDGE_IMESSAGE_BLUEBUBBLES_URL" ;;
    OIDC_CLIENT_SECRET) echo "The client secret of the application for this server at $OIDC_ISSUER" ;;
    SMTP_PASSWORD) echo "The password of ${SMTP_USER:-the account} at the mail server${SMTP_HOST:+ $SMTP_HOST}" ;;
    BRIDGE_TELEGRAM_API_HASH) echo "The api_hash of your application at $TELEGRAM_APPS" ;;
    BRIDGE_EMAIL_RELAY_PASSWORD) echo "The outbound SMTP relay password for Postmoogle${BRIDGE_EMAIL_RELAY_HOST:+ ($BRIDGE_EMAIL_RELAY_HOST)}" ;;
    WEBHOOKS_GITHUB_WEBHOOK_SECRET) echo "The GitHub App webhook secret for matrix-hookshot" ;;
    WEBHOOKS_GITHUB_OAUTH_SECRET) echo "The GitHub App OAuth client secret for matrix-hookshot" ;;
    WEBHOOKS_GITLAB_WEBHOOK_SECRET) echo "The GitLab webhook secret for matrix-hookshot" ;;
    WEBHOOKS_JIRA_WEBHOOK_SECRET) echo "The Jira webhook secret for matrix-hookshot" ;;
    WEBHOOKS_JIRA_OAUTH_SECRET) echo "The Jira OAuth client secret for matrix-hookshot" ;;
    FORGEJO_OAUTH_CLIENT_SECRET) echo "The Forgejo OAuth2 client secret for Maubot" ;;
    AI_BOT_API_KEY) echo "The AI provider API key for Baibot ($AI_BOT_PROVIDER)" ;;
    FETCHERY_BOT_ACCESS_TOKEN) echo "The Matrix access token for Fetchery bot (@$FETCHERY_BOT_USERNAME:$MATRIX_SERVER_NAME)" ;;
    FETCHERY_GUEST_TOKEN) echo "The optional guest API token for Fetchery${FETCHERY_URL:+ ($FETCHERY_URL)}" ;;
    MUSIC_BOT_ACCESS_TOKEN) echo "The Matrix access token for Matrix Music Bot (@$MUSIC_BOT_USERNAME:$MATRIX_SERVER_NAME)" ;;
    REDIS_PASSWORD) echo "The authentication password for external Redis${REDIS_HOST:+ ($REDIS_HOST:$REDIS_PORT)}" ;;
    REDIS_TLS_CLIENT_KEY) echo "The PEM client private key for external Redis mutual TLS${REDIS_HOST:+ ($REDIS_HOST:$REDIS_PORT)}" ;;
    PROXY_ACME_DNS_ENV) echo "Lego DNS-01 environment variables (KEY=VALUE lines) for bundled Traefik v3${PROXY_ACME_DNS_PROVIDER:+ ($PROXY_ACME_DNS_PROVIDER)}" ;;
    SYNAPSE_DB_PASSWORD|MAS_DB_PASSWORD|MAUBOT_DB_PASSWORD|BRIDGE_*_DB_PASSWORD)
      local part; part="$(secret_setting_part "$1")"
      echo "The password of the role $(role_of $part) on the database server $DB_HOST" ;;
    *) echo "$1" ;;
  esac
}

# Is it used by the settings as they are (so a new value must be applied)?
secret_setting_used() { # <NAME>
  case "$1" in
    DB_ADMIN_PASSWORD) [ "$DATABASE" = external ] && [ -n "$DB_ADMIN_USER" ] ;;
    TURN_SHARED_SECRET) [ "$ENABLE_COTURN" != true ] && [ -n "$TURN_URIS" ] ;;
    BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD) case " $BRIDGES " in *" imessage "*) return 0 ;; esac; return 1 ;;
    BRIDGE_TELEGRAM_API_HASH) case " $BRIDGES " in *" telegram "*) return 0 ;; esac; return 1 ;;
    BRIDGE_EMAIL_RELAY_PASSWORD) case " $BRIDGES " in *" email "*) [ -n "$BRIDGE_EMAIL_RELAY_HOST" ] && [ -n "$BRIDGE_EMAIL_RELAY_USERNAME" ] && return 0 ;; esac; return 1 ;;
    WEBHOOKS_GITHUB_WEBHOOK_SECRET) [ "$ENABLE_WEBHOOKS" = true ] && [ "$WEBHOOKS_GITHUB" = true ] ;;
    WEBHOOKS_GITHUB_OAUTH_SECRET) [ "$ENABLE_WEBHOOKS" = true ] && [ "$WEBHOOKS_GITHUB" = true ] && [ -n "$WEBHOOKS_GITHUB_OAUTH_CLIENT_ID" ] ;;
    WEBHOOKS_GITLAB_WEBHOOK_SECRET) [ "$ENABLE_WEBHOOKS" = true ] && [ "$WEBHOOKS_GITLAB" = true ] ;;
    WEBHOOKS_JIRA_WEBHOOK_SECRET) [ "$ENABLE_WEBHOOKS" = true ] && [ "$WEBHOOKS_JIRA" = true ] ;;
    WEBHOOKS_JIRA_OAUTH_SECRET) [ "$ENABLE_WEBHOOKS" = true ] && [ "$WEBHOOKS_JIRA" = true ] && [ -n "$WEBHOOKS_JIRA_OAUTH_CLIENT_ID" ] ;;
    FORGEJO_OAUTH_CLIENT_SECRET) [ "$ENABLE_MAUBOT" = true ] && [ "$ENABLE_FORGEJO_BOT" = true ] ;;
    AI_BOT_API_KEY) [ "$ENABLE_AI_BOT" = true ] ;;
    FETCHERY_BOT_ACCESS_TOKEN) [ "$ENABLE_FETCHERY_BOT" = true ] ;;
    FETCHERY_GUEST_TOKEN) [ "$ENABLE_FETCHERY_BOT" = true ] ;;
    MUSIC_BOT_ACCESS_TOKEN) [ "$ENABLE_MUSIC_BOT" = true ] ;;
    OIDC_CLIENT_SECRET) oidc_secret_needed && { [ "$AUTH" != mas ] || [ "$(auth_state_get mode)" = mas ]; } ;;
    SMTP_PASSWORD) [ -n "$SMTP_HOST" ] && [ -n "$SMTP_USER" ] ;;
    REDIS_PASSWORD) redis_external && synapse_workers_enabled ;;
    REDIS_TLS_CLIENT_KEY) redis_external && [ -n "$REDIS_TLS_CLIENT_CERT" ] && synapse_workers_enabled ;;
    PROXY_ACME_DNS_ENV) [ "$PROXY_MODE" = bundled ] && [ "$PROXY_ACME_CHALLENGE" = dns ] ;;
    SYNAPSE_DB_PASSWORD|MAS_DB_PASSWORD|MAUBOT_DB_PASSWORD|BRIDGE_*_DB_PASSWORD)
      [ "$DATABASE" = external ] && db_parts | grep -qx "$(secret_setting_part "$1")" ;;
    *) return 1 ;;
  esac
}

# The value, from the terminal (not shown) or standard input (one line),
# never from a command line; into SECRET_VALUE.
SECRET_VALUE=""
secret_setting_read() { # <NAME>
  local s=""
  if [ "$1" = PROXY_ACME_DNS_ENV ]; then
    if [ -t 0 ]; then
      local line=""
      echo "Enter Lego DNS-01 provider environment variables as KEY=VALUE (one per line; blank line to finish):" >&2
      while IFS= read -r line; do
        line="${line//$'\r'/}"
        [ -n "$line" ] || break
        s+="$line"$'\n'
      done
    else
      s="$(head -c 65537 | tr -d '\r')"
      [ "${#s}" -le 65536 ] || die "$1 exceeds 64 KiB; nothing was changed"
    fi
    while [[ $s == *$'\n' ]]; do s="${s%$'\n'}"; done
    [ -n "$s" ] || die "no value given for $1; nothing was changed"
    local _dl
    while IFS= read -r _dl; do
      [ -n "$_dl" ] || continue
      [[ $_dl =~ ^[A-Za-z_][A-Za-z0-9_]*=.+$ ]] \
        || die "$1 lines must be KEY=VALUE pairs (invalid line); nothing was changed"
    done <<<"$s"
    SECRET_VALUE="$s"
    return 0
  fi
  if [ "$1" = REDIS_TLS_CLIENT_KEY ]; then
    if [ -t 0 ]; then
      local first_line="" line=""
      IFS= read -r -p "Path to PEM private key file for external Redis mutual TLS (or pipe PEM on stdin): " first_line || true
      first_line="${first_line//$'\r'/}"
      [ -n "$first_line" ] || die "no key given for $1; nothing was changed"
      if [[ $first_line == "-----BEGIN "* ]]; then
        s="$first_line"$'\n'
        while IFS= read -r line; do
          line="${line//$'\r'/}"
          s+="$line"$'\n'
          [[ $line != "-----END "* ]] || break
        done
      else
        case "$first_line" in /*) ;; *) first_line="$SELF_DIR/${first_line#./}" ;; esac
        [ ! -L "$first_line" ] || die "$first_line: symbolic links are not allowed; nothing was changed"
        [ -f "$first_line" ] && [ -r "$first_line" ] || die "$first_line: not a readable regular file; nothing was changed"
        s="$(cat -- "$first_line" | tr -d '\r')"
      fi
    else
      s="$(head -c 65537 | tr -d '\r')"
      [ "${#s}" -le 65536 ] || die "$1 exceeds 64 KiB; nothing was changed"
    fi
    while [[ $s == *$'\n' ]]; do s="${s%$'\n'}"; done
    [ -n "$s" ] || die "no value given for $1; nothing was changed"
    grep -q -- '^-----BEGIN [A-Z ]*PRIVATE KEY-----' <<<"$s" && grep -q -- '^-----END [A-Z ]*PRIVATE KEY-----' <<<"$s" \
      || die "$1 must be a PEM-encoded private key (-----BEGIN ... PRIVATE KEY-----); nothing was changed"
    if command -v openssl >/dev/null 2>&1; then
      openssl pkey -noout -passin pass: <<<"$s" >/dev/null 2>&1 \
        || die "$1 is not a valid unencrypted PEM private key (passphrase-protected keys are not supported by Synapse); nothing was changed"
    fi
    SECRET_VALUE="$s"
    return 0
  fi
  if [ -t 0 ]; then
    # (IFS= as for standard input: the value exactly as typed, spaces too.)
    IFS= read -r -s -p "$(secret_setting_what "$1") ($1): " s || true; echo >&2
  else
    IFS= read -r s || [ -n "$s" ] || true
  fi
  s="${s//$'\r'/}"
  [ -n "$s" ] || die "no value given for $1; nothing was changed"
  [[ $s != *[[:cntrl:]]* ]] || die "the value given for $1 holds a tab or another control character; every setting is one line of plain text. Nothing was changed"
  [ "$1" != BRIDGE_TELEGRAM_API_HASH ] || [[ $s =~ ^[0-9a-fA-F]{32}$ ]] \
    || die "the value given for $1 is not an api_hash: Telegram gives one of 32 hexadecimal characters ($TELEGRAM_APPS). Nothing was changed"
  # A database password is set as its verifier, worked out from its bytes as
  # they are (no SASLprep), and the sign-in service trims what it reads.
  case "$1" in SYNAPSE_DB_PASSWORD|MAS_DB_PASSWORD|MAUBOT_DB_PASSWORD|BRIDGE_*_DB_PASSWORD)
    ascii_printable "$s" trimmed \
      || die "the value given for $1 holds a character other than printable ASCII, or starts or ends with a space; a database password here is printable ASCII without spaces around it. Nothing was changed" ;;
  esac
  case "$1" in OIDC_CLIENT_SECRET|SMTP_PASSWORD)
    # Each is read from a file that is trimmed (the sign-in service; the
    # mail server's password whatever AUTH is, as AUTH=mas may come later).
    [ "$s" = "$(printf '%s' "$s" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')" ] \
      || die "the value of $1 starts or ends with a space, which the sign-in service would drop; nothing was changed" ;;
  esac
  SECRET_VALUE="$s"
}

# The value the database server must accept before it replaces the one in
# use (DB_ADMIN_PASSWORD with an external database, on a server that is set up):
# a new password the server does not know would leave eigenmatrix unable to
# make or mend the parts' roles. eigenmatrix never changes it on the server.
secret_db_password_works() { # <password>
  DB_ADMIN_PASSWORD="$1" db_admin -tAc 'SELECT 1' >/dev/null 2>&1
}

# Keep <value> as the setting, in the secrets folder; remove it from the
# settings file if one sets it; apply it. The value is in the folder (and the
# store, kept encrypted) before the line goes, so an interruption leaves it
# in both places, which the next command names (nothing is lost).
secret_setting_put() { # <NAME> <value>
  local name="$1" v="$2" f kept="" src now changed=1
  f="$(secret_setting_file "$name")"
  [ ! -f "$f" ] || kept="$(<"$f")"
  src="$(secret_setting_source "$name")"
  # (A line eigenmatrix could not remove is refused before anything is written.)
  [ -z "$src" ] || settings_file_removable "$name" "$src"
  now="${SECRET_FILE_VALUE[$name]:-}"; [ ! -f "$f" ] || now="$kept"
  [ "$v" != "$now" ] || changed=0
  # The settings as they would be: what cannot work is refused now.
  printf -v "$name" '%s' "$v"
  check_secret_settings
  if [ "$changed" = 1 ] && [ "$name" = DB_ADMIN_PASSWORD ] && [ "$DATABASE" = external ] && initialised; then
    resolve_versions
    secret_db_password_works "$v" \
      || die "the database server $DB_HOST:$DB_PORT does not accept that password for $DB_ADMIN_USER (or cannot be reached); nothing was changed. eigenmatrix never changes the password on the database server: change it there first, then here"
  fi
  # A role of yours, without an administrator: the server must accept it
  # first (with one, the next 'up' gives the role this password).
  local part role
  if [ "$changed" = 1 ] && part="$(secret_setting_part "$name")" && [ -z "$DB_ADMIN_USER" ]; then
    resolve_versions
    role="$(role_of $part)"
    db_external_run "$(pgpass_line "$role" "$v")" psql -U "$role" -d "$(pg_dbname "$role")" -w -tAc 'SELECT 1' >/dev/null 2>&1 \
      || die "the database server $DB_HOST:$DB_PORT does not accept that password for the role $role (or cannot be reached); nothing was changed. Give it to the role there first (ALTER ROLE ... PASSWORD), then here"
  fi
  local wrote=0
  if [ ! -f "$f" ] || [ "$kept" != "$v" ]; then
    [ "${SETTING_USE[$name]}" = secret ] || ensure_dir "$SECRETS_DIR/settings"
    [[ $name != BRIDGE_*_DB_PASSWORD ]] || ensure_dir "$SECRETS_DIR/bridges"
    printf '%s\n' "$v" | write_file "$f"
    store_seal
    wrote=1
  fi
  if [ -n "$src" ]; then
    settings_file_remove "$name" "$src"
  else
    local sf
    for sf in "$CONFIG_FILE" "$INTEGRATIONS_FILE"; do [ ! -f "$sf" ] || secret_setting_leftovers "$name" "$sf"; done
  fi
  if [ "$changed" = 0 ]; then
    if [ "$wrote" = 1 ]; then
      info "$name is kept in $f now, with the same value as in $src; nothing restarts"
    elif [ -n "$src" ]; then
      info "$name was kept in $f already, with the same value; only its line in $src went. Nothing restarts"
    else
      info "$name is already this one, kept in $f; nothing changed"
    fi
    return 0
  fi
  info "$name is kept in $f$([ "$(secret_file_place)" = disk ] || echo ' (in memory; encrypted in the store on disk)')"
  [ "$name" != DB_ADMIN_PASSWORD ] || [ "$DATABASE" != external ] \
    || info "the password on the database server $DB_HOST is not changed by eigenmatrix"
  secret_setting_apply "$name"
}

# Where the secrets folder is: disk, or memory (kept encrypted).
secret_file_place() { if [ "$SECRETS_DIR" = "$SECRETS_HOME" ]; then echo disk; else echo memory; fi; }

# A changed value starts again exactly the services that use it: 'up' does
# that (each service's label follows the files it reads; a bridge's config
# holds the database password). Only for a server that runs, and a setting
# its settings use; otherwise it waits for the next 'up'.
secret_setting_apply() { # <NAME>
  # (No service has it: eigenmatrix's own calls to the database server do.)
  if [ "$1" = DB_ADMIN_PASSWORD ] && secret_setting_used "$1"; then
    info "no service uses it, so nothing starts again: eigenmatrix's own calls to the database server use it from now on"
    return 0
  fi
  if ! secret_setting_used "$1"; then
    case "$1" in
      OIDC_CLIENT_SECRET)
        info "it takes effect with the next 'eigenmatrix up'" ;;
      *) info "the settings do not use $1 now; nothing else was changed" ;;
    esac
    return 0
  fi
  if initialised && stack_running; then
    info "applying it with 'eigenmatrix up': the services that use it start again, and only they"
    SECRET_SETTINGS_CHECK=1
    cmd_up
  else
    info "it takes effect with the next 'eigenmatrix up'"
  fi
}

SECRETS_SET_USAGE="usage: eigenmatrix secrets set <NAME>     (the value is asked for at a terminal, not shown, or read from standard input)"
secrets_set() {
  [ $# = 1 ] && [ "${1#-}" = "$1" ] || die "$SECRETS_SET_USAGE"
  local name="$1"
  secret_setting_known "$name"
  secret_setting_precheck "$name"
  [ "$(secret_setting_source "$name")" != "the environment" ] \
    || die "$name is set in the environment eigenmatrix runs in; unset it there first (eigenmatrix does not choose between two values)"
  check_tools
  secret_setting_read "$name"
  ensure_secrets
  secret_setting_put "$name" "$SECRET_VALUE"
  SECRET_VALUE=""
}

# Move what the settings files hold into the secrets folder, unchanged: the
# named settings, or every secret setting they set. Nothing restarts (the
# value is the same).
secrets_move() {
  local name names=() moved=0 f
  check_tools
  ensure_secrets
  if [ $# = 0 ]; then
    for name in $(secret_setting_names); do [ -z "$(secret_setting_source "$name")" ] || names+=("$name"); done
    [ ${#names[@]} -gt 0 ] || { info "no secret setting is set in $(settings_files); nothing to move"; return 0; }
  else
    names=("$@")
  fi
  for name in "${names[@]}"; do
    secret_setting_known "$name"
    [ -n "$(secret_setting_source "$name")" ] || die "$name is not set in $(settings_files); nothing to move"
    [ "$(secret_setting_source "$name")" != "the environment" ] || die "$name is set in the environment eigenmatrix runs in, not in a settings file; unset it there and use 'eigenmatrix secrets set $name'"
    settings_file_removable "$name" "$(secret_setting_source "$name")"
    f="$(secret_setting_file "$name")"
    if [ -f "$f" ] && [ "$(<"$f")" != "${SECRET_FILE_VALUE[$name]}" ]; then
      die "$name is set in $(secret_setting_source "$name") and, with another value, in $f; eigenmatrix does not choose between them. 'eigenmatrix secrets set $name' sets the right one in the folder (and removes the line); 'eigenmatrix secrets unset $name' removes the folder's"
    fi
  done
  for name in "${names[@]}"; do
    secret_setting_put "$name" "${SECRET_FILE_VALUE[$name]}"
    moved=$((moved + 1))
  done
}

# Remove one from the secrets folder: the settings file's value is used from
# then on, if it sets one. Refused where the settings need it and no file
# sets it.
secrets_unset() {
  [ $# = 1 ] && [ "${1#-}" = "$1" ] || die "usage: eigenmatrix secrets unset <NAME>"
  local name="$1" f old src part
  secret_setting_known "$name"
  # A part's database password: refused where 'set' is; and, being the
  # password its role has on the server, it is changed, never removed (a
  # switched-off bridge's too, for when it is switched on again).
  if part="$(secret_setting_part "$name")"; then
    secret_setting_precheck "$name"
    secret_setting_used "$name" \
      || die "$name is the password of the database role $(role_of $part) on $DB_HOST, kept for when $(part_what $part) is used again: it is changed, never removed ('eigenmatrix secrets set $name')"
  fi
  check_tools
  ensure_secrets
  f="$(secret_setting_file "$name")"
  [ -f "$f" ] || { info "$name is not kept in the secrets folder; nothing to do"; return 0; }
  old="$(<"$f")"
  src="$(secret_setting_source "$name")"
  printf -v "$name" '%s' "${SECRET_FILE_VALUE[$name]:-}"
  if [ "$name" = REDIS_PASSWORD ] && redis_external && [ -n "$REDIS_USERNAME" ]; then
    die "REDIS_PASSWORD is required while REDIS_USERNAME=$REDIS_USERNAME is set with REDIS_MODE=external; to change it: 'eigenmatrix secrets set REDIS_PASSWORD'"
  fi
  if [ "$name" = REDIS_TLS_CLIENT_KEY ] && redis_external && [ -n "$REDIS_TLS_CLIENT_CERT" ]; then
    die "REDIS_TLS_CLIENT_KEY is required while REDIS_TLS_CLIENT_CERT is set with REDIS_MODE=external; to change it: 'eigenmatrix secrets set REDIS_TLS_CLIENT_KEY'"
  fi
  if [ "$name" != REDIS_PASSWORD ] && [ "$name" != FETCHERY_GUEST_TOKEN ] && secret_setting_used "$name" && [ -z "${!name}" ]; then
    die "the settings use $name, and no settings file sets it: removed, nothing would have it. To change it: 'eigenmatrix secrets set $name'; to keep it in $(settings_files) instead, put it there first"
  fi
  if [ "$name" = OIDC_CLIENT_SECRET ] && oidc_secret_needed; then
    die "the provider's client secret is needed while OIDC_ISSUER is set; to change it: 'eigenmatrix secrets set $name'"
  fi
  check_secret_settings
  rm -f "$f" || die "could not remove $f"
  store_seal
  info "removed $name from the secrets folder$([ -z "$src" ] || echo "; the value in $src is used from now on")"
  if [ "${!name}" = "$old" ]; then info "the value is the same; nothing else changed"; return 0; fi
  if [ -n "${!name}" ] || { [ "$name" = REDIS_PASSWORD ] && secret_setting_used REDIS_PASSWORD; } || { [ "$name" = FETCHERY_GUEST_TOKEN ] && secret_setting_used FETCHERY_GUEST_TOKEN; }; then
    secret_setting_apply "$name"
  fi
}

# Where each secret setting is, for 'eigenmatrix secrets' (never its value).
secret_settings_status() {
  local name f src where
  echo "Secret settings (their values are never shown; 'eigenmatrix secrets set <NAME>' keeps one here):"
  for name in $(secret_setting_names); do
    # (A part's database password only for a part there is.)
    ! secret_setting_part "$name" >/dev/null || secret_setting_used "$name" || continue
    f="$(secret_setting_file "$name")"; src="$(secret_setting_source "$name")"
    if store_locked; then where="${src:-not in a settings file}; the secrets folder is locked"
    elif [ -f "$f" ] && [ -n "$src" ]; then where="in BOTH $src and the secrets folder: refused until one goes"
    elif [ -f "$f" ]; then where="in the secrets folder"
    elif [ -n "$src" ]; then where="in $src$(! store_on || echo ', readable on disk: eigenmatrix secrets move')"
    else where="not set"; fi
    printf '  %-38s %s\n' "$name" "$where"
  done
}

# --------------------------------------------------------- secrets renew ----
#
# Regenerates one or more generated secrets in SECRETS_DIR, seals the store if
# secrets are kept encrypted, applies the changes with 'up', and proves that
# each old credential stopped working (fail-closed: a timeout, 5xx or 200 exits
# non-zero). Old and new secret values stay in memory only (never written to
# logs, stdout, stderr, process argv or container env).

SECRETS_RENEW_USAGE="usage: eigenmatrix secrets renew --list | <NAME>..."

# Normalize a user-supplied secret name to its canonical renewal name.
# Returns 1 if unknown.
secret_renew_normalize() { # <name>
  local LC_ALL=C s="${1,,}" b
  case "$s" in
    registration_shared_secret|form_secret|digest_key|macaroon_secret_key|\
    eigenmatrix_admin_token|eigenmatrix_as_token|eigenmatrix_hs_token|\
    coturn_shared_secret|livekit_api_key|livekit_api_secret|\
    calls_as_token|calls_hs_token|webhooks_as_token|webhooks_hs_token|\
    mas_shared_secret|mas_admin_client_secret|\
    synapse_db_password|mas_db_password|maubot_db_password|\
    valkey_password|synapse_worker_secret|\
    fetchery_bot_webhook_secret|fetchery_bot_secret_key|\
    signing.key|mas_encryption_secret|mas_signing_key.pem|hookshot_passkey.pem|postgres_password|\
    db_admin_password|turn_shared_secret|oidc_client_secret|smtp_password|\
    bridge_telegram_api_hash|bridge_imessage_bluebubbles_password|bridge_email_relay_password|\
    webhooks_github_webhook_secret|webhooks_github_oauth_secret|webhooks_gitlab_webhook_secret|\
    webhooks_jira_webhook_secret|webhooks_jira_oauth_secret|\
    forgejo_oauth_client_secret|ai_bot_api_key|\
    fetchery_guest_token|fetchery_bot_access_token|music_bot_access_token|\
    redis_password|redis_tls_client_key|\
    proxy_tls.key|proxy_tls_ca.key)
      echo "$s"; return 0 ;;
    coturn_secret) echo coturn_shared_secret; return 0 ;;
    signing_key|signing-key) echo signing.key; return 0 ;;
    mas_signing_key) echo mas_signing_key.pem; return 0 ;;
    hookshot_passkey) echo hookshot_passkey.pem; return 0 ;;
    bridges/*.db_password)
      b="${s#bridges/}"; b="${b%.db_password}"
      case " $KNOWN_BRIDGES " in *" $b "*) echo "bridge-$b-db-password"; return 0 ;; esac
      return 1 ;;
    bridge_*_db_password)
      b="${s#bridge_}"; b="${b%_db_password}"
      case " $KNOWN_BRIDGES " in *" $b "*) echo "bridge-$b-db-password"; return 0 ;; esac
      return 1 ;;
    bridge-*-db-password)
      b="${s#bridge-}"; b="${b%-db-password}"
      case " $KNOWN_BRIDGES " in *" $b "*) echo "bridge-$b-db-password"; return 0 ;; esac
      return 1 ;;
    bridge-*-tokens)
      b="${s#bridge-}"; b="${b%-tokens}"
      case " $KNOWN_BRIDGES " in *" $b "*) echo "bridge-$b-tokens"; return 0 ;; esac
      return 1 ;;
  esac
  return 1
}

# Validate that <canon> can be renewed on this install, or die with a clear
# reason before anything is modified.
secret_renew_check() { # <canon> <raw>
  local LC_ALL=C c="$1" raw="$2" b setting
  case "$c" in
    signing.key)
      die "cannot renew $raw: signing.key is this server's Matrix federation identity; rotating it requires old_signing_keys coordination for other servers and is never done by 'secrets renew' (see docs/security.md)" ;;
    mas_encryption_secret)
      die "cannot renew $raw: mas_encryption_secret encrypts stored credentials and sessions in the sign-in service's database; replacing it makes stored data unreadable" ;;
    mas_signing_key.pem)
      die "cannot renew $raw: mas_signing_key.pem is the sign-in service's JWT signing identity; replacing it invalidates every issued session and token" ;;
    hookshot_passkey.pem)
      die "cannot renew $raw: hookshot_passkey.pem encrypts stored webhook tokens; replacing it makes existing webhooks unreadable" ;;
    fetchery_bot_secret_key)
      die "cannot renew $raw: fetchery_bot_secret_key encrypts stored credentials in Fetchery bot's SQLite database; replacing it makes stored user credentials unreadable" ;;
    fetchery_bot_access_token|music_bot_access_token)
      die "cannot renew $raw: issue a new Matrix access token for the bot account and store it with 'eigenmatrix secrets set ${c^^}'" ;;
    postgres_password)
      if [ "$DATABASE" = bundled ]; then
        die "cannot renew $raw: on the bundled PostgreSQL server, postgres_password is only used once at initial cluster creation; the postgres superuser role has no password (PASSWORD NULL) and is reached over the container's local socket only. Renew the per-service database role passwords instead (synapse_db_password, mas_db_password, maubot_db_password, bridge-<name>-db-password)"
      else
        die "cannot renew $raw: postgres_password is not used with DATABASE=external; renew the per-service database role passwords instead (synapse_db_password, mas_db_password, maubot_db_password, bridge-<name>-db-password)"
      fi ;;
    smtp_password)
      die "cannot renew $raw: SMTP_PASSWORD belongs to your mail server, not eigenmatrix; change it there and run 'eigenmatrix email password'" ;;
    db_admin_password|turn_shared_secret|oidc_client_secret|bridge_telegram_api_hash|bridge_imessage_bluebubbles_password|bridge_email_relay_password|webhooks_github_webhook_secret|webhooks_github_oauth_secret|webhooks_gitlab_webhook_secret|webhooks_jira_webhook_secret|webhooks_jira_oauth_secret|forgejo_oauth_client_secret|ai_bot_api_key|fetchery_guest_token|redis_password|redis_tls_client_key)
      die "cannot renew $raw: ${c^^} belongs to an external system, not generated by eigenmatrix; rotate it there and update it with 'eigenmatrix secrets set ${c^^}'" ;;
    proxy_tls.key|proxy_tls_ca.key)
      die "cannot renew $raw: use 'eigenmatrix proxy-tls renew' to renew the reverse-proxy TLS certificate and key" ;;
    eigenmatrix_as_token|eigenmatrix_hs_token)
      [ "$AUTH" != mas ] || die "cannot renew $c: with AUTH=mas, eigenmatrix uses its sign-in service client (mas_admin_client_secret) instead of an internal Synapse registration" ;;
    coturn_shared_secret)
      [ "$ENABLE_COTURN" = true ] || die "cannot renew $c: the bundled TURN relay is not enabled (ENABLE_COTURN is not true)" ;;
    livekit_api_key|livekit_api_secret|calls_as_token|calls_hs_token)
      [ "$ENABLE_CALLS" = true ] || die "cannot renew $c: calls are not enabled (ENABLE_CALLS is not true)" ;;
    webhooks_as_token|webhooks_hs_token)
      [ "$ENABLE_WEBHOOKS" = true ] || die "cannot renew $c: webhooks are not enabled (ENABLE_WEBHOOKS is not true)" ;;
    mas_shared_secret|mas_admin_client_secret)
      [ "$AUTH" = mas ] || die "cannot renew $c: the sign-in service is not enabled (AUTH is not mas)" ;;
    valkey_password)
      redis_managed || die "cannot renew $c: managed Valkey is not active (effective REDIS_MODE=$EFF_REDIS_MODE)" ;;
    synapse_worker_secret)
      synapse_workers_enabled || die "cannot renew $c: Synapse workers are not enabled (set SYNAPSE_TOPOLOGY or worker settings in config.env)" ;;
    fetchery_bot_webhook_secret)
      [ "$ENABLE_FETCHERY_BOT" = true ] || die "cannot renew $c: Fetchery bot is not enabled (ENABLE_FETCHERY_BOT is not true)" ;;
    synapse_db_password)
      if [ "$DATABASE" = external ] && [ -z "$DB_ADMIN_USER" ]; then
        die "cannot renew $c: DATABASE=external has no DB_ADMIN_USER, so eigenmatrix cannot run ALTER ROLE on $DB_HOST:$DB_PORT. Change the role's password on the database server first, then run 'eigenmatrix secrets set SYNAPSE_DB_PASSWORD'"
      fi ;;
    mas_db_password)
      [ "$AUTH" = mas ] || die "cannot renew $c: the sign-in service is not enabled (AUTH is not mas)"
      if [ "$DATABASE" = external ] && [ -z "$DB_ADMIN_USER" ]; then
        die "cannot renew $c: DATABASE=external has no DB_ADMIN_USER, so eigenmatrix cannot run ALTER ROLE on $DB_HOST:$DB_PORT. Change the role's password on the database server first, then run 'eigenmatrix secrets set MAS_DB_PASSWORD'"
      fi ;;
    maubot_db_password)
      [ "$ENABLE_MAUBOT" = true ] || die "cannot renew $c: Maubot is not enabled (ENABLE_MAUBOT is not true)"
      if [ "$DATABASE" = external ] && [ -z "$DB_ADMIN_USER" ]; then
        die "cannot renew $c: DATABASE=external has no DB_ADMIN_USER, so eigenmatrix cannot run ALTER ROLE on $DB_HOST:$DB_PORT. Change the role's password on the database server first, then run 'eigenmatrix secrets set MAUBOT_DB_PASSWORD'"
      fi ;;
    bridge-*-db-password)
      b="${c#bridge-}"; b="${b%-db-password}"
      bridge_uses_db "$b" || die "cannot renew $c: bridge '$b' does not use PostgreSQL; it has no database role password"
      case " $BRIDGES " in *" $b "*) ;; *) die "cannot renew $c: bridge '$b' is not enabled in integrations.env" ;; esac
      if [ "$DATABASE" = external ] && [ -z "$DB_ADMIN_USER" ]; then
        setting="BRIDGE_${b^^}_DB_PASSWORD"
        die "cannot renew $c: DATABASE=external has no DB_ADMIN_USER, so eigenmatrix cannot run ALTER ROLE on $DB_HOST:$DB_PORT. Change the role's password on the database server first, then run 'eigenmatrix secrets set $setting'"
      fi ;;
    bridge-*-tokens)
      b="${c#bridge-}"; b="${b%-tokens}"
      case " $BRIDGES " in *" $b "*) ;; *) die "cannot renew $c: bridge '$b' is not enabled in integrations.env" ;; esac
      [ -f "$SECRETS_DIR/appservices/$b.yaml" ] && [ ! -L "$SECRETS_DIR/appservices/$b.yaml" ] \
        || die "cannot renew $c: bridge '$b' has no registration at $SECRETS_DIR/appservices/$b.yaml yet; run 'eigenmatrix up' first"
      if bridge_is_mautrix "$b"; then
        svc_test "$(bridge_dir "$b")/config.yaml" && svc_test "$(bridge_dir "$b")/registration.yaml" \
          || die "cannot renew $c: bridge '$b' is not set up yet; run 'eigenmatrix up' first"
      else
        svc_test "$(bridge_dir "$b")/registration.yaml" \
          || die "cannot renew $c: bridge '$b' is not set up yet; run 'eigenmatrix up' first"
      fi ;;
  esac
}

secrets_renew_list() {
  local can_db=1 b any_bridge=0
  [ "$DATABASE" != external ] || [ -n "$DB_ADMIN_USER" ] || can_db=0
  echo "Renewable secrets active on this server ('eigenmatrix secrets renew <NAME>...'):"
  echo
  echo "  Homeserver (synapse):"
  echo "    registration_shared_secret   shared-secret registration key"
  echo "    form_secret                  form HMAC key"
  echo "    digest_key                   config digest salt"
  echo "    macaroon_secret_key          login-token/cookie key (invalidates pending login tokens and some session cookies; normal access tokens stay valid)"
  echo "    eigenmatrix_admin_token      eigenmatrix's internal admin token"
  if [ "$AUTH" != mas ]; then
    echo "    eigenmatrix_as_token         eigenmatrix's internal appservice AS token"
    echo "    eigenmatrix_hs_token         eigenmatrix's internal appservice HS token"
  fi
  if [ "$can_db" = 1 ]; then
    echo "    synapse_db_password          PostgreSQL role password for synapse"
  fi
  if [ "$ENABLE_COTURN" = true ]; then
    echo
    echo "  TURN relay (coturn):"
    echo "    coturn_shared_secret         shared secret for TURN REST credentials (alias: coturn_secret)"
  fi
  if [ "$ENABLE_CALLS" = true ]; then
    echo
    echo "  Calls (livekit / lk-jwt):"
    echo "    livekit_api_key              LiveKit API key name"
    echo "    livekit_api_secret           LiveKit API key secret"
    echo "    calls_as_token               call authorisation appservice AS token"
    echo "    calls_hs_token               call authorisation appservice HS token"
  fi
  if [ "$ENABLE_WEBHOOKS" = true ]; then
    echo
    echo "  Webhooks (hookshot):"
    echo "    webhooks_as_token            webhook appservice AS token"
    echo "    webhooks_hs_token            webhook appservice HS token"
  fi
  if [ "$AUTH" = mas ]; then
    echo
    echo "  Sign-in service (mas):"
    echo "    mas_shared_secret            shared secret between Synapse and MAS"
    echo "    mas_admin_client_secret      eigenmatrix's MAS admin client secret"
    if [ "$can_db" = 1 ]; then
      echo "    mas_db_password              PostgreSQL role password for mas"
    fi
  fi
  if [ "$ENABLE_MAUBOT" = true ] && [ "$can_db" = 1 ]; then
    echo
    echo "  Maubot (maubot):"
    echo "    maubot_db_password           PostgreSQL role password for maubot"
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ]; then
    echo
    echo "  Fetchery bot (fetchery-bot):"
    echo "    fetchery_bot_webhook_secret  HMAC secret protecting Fetchery webhook deliveries (update Fetchery after renewing)"
  fi
  if redis_managed || synapse_workers_enabled; then
    echo
    echo "  Synapse workers / Valkey:"
    ! redis_managed || echo "    valkey_password              Valkey replication bus password"
    ! synapse_workers_enabled || echo "    synapse_worker_secret        HTTP replication secret between Synapse main and workers"
  fi
  for b in $BRIDGES; do
    if [ "$any_bridge" = 0 ]; then
      echo
      echo "  Bridges:"
      any_bridge=1
    fi
    printf '    %-28s %s\n' "bridge-$b-tokens" "appservice as_token and hs_token for bridge '$b'"
    if bridge_uses_db "$b" && [ "$can_db" = 1 ]; then
      printf '    %-28s %s\n' "bridge-$b-db-password" "PostgreSQL role password for bridge '$b'"
    fi
  done
  if [ "$can_db" = 0 ]; then
    echo
    echo "  Database role passwords:"
    echo "    (DATABASE=external without DB_ADMIN_USER: change role passwords on $DB_HOST:$DB_PORT first, then run 'eigenmatrix secrets set SYNAPSE_DB_PASSWORD' / MAS_DB_PASSWORD / MAUBOT_DB_PASSWORD / BRIDGE_<NAME>_DB_PASSWORD)"
  fi
  echo
  echo "Never renewed (identity and encryption keys; always refused):"
  echo "  signing.key                    Matrix server federation identity"
  echo "  mas_encryption_secret          encrypts stored MAS credentials and sessions"
  echo "  mas_signing_key.pem            MAS JWT signing identity"
  echo "  hookshot_passkey.pem           encrypts stored hookshot webhook tokens"
  echo "  fetchery_bot_secret_key        encrypts stored credentials in Fetchery bot's SQLite database"
  echo "  postgres_password              bundled superuser has PASSWORD NULL after setup; renew per-service role passwords instead"
}

# Atomically rotate as_token and hs_token in a bridge's registration.yaml and
# config.yaml while the bridge container is stopped. Reads the authoritative
# registration from SECRETS_DIR/appservices/<name>.yaml (never the
# bridge-writable copy) and config.yaml via svc_read, transforms both inside an
# unprivileged mountless container with tokens on stdin only, and writes all
# copies atomically via write_file (svc_io write for the bridge folder).
renew_bridge_tokens() { # <bridge> <new_as> <new_hs>
  local name="$1" new_as="$2" new_hs="$3" ids reg cfg reg_b64 cfg_b64 out out_reg_b64 out_cfg_b64 new_reg new_cfg
  # shellcheck disable=SC2046
  ids="$(docker ps -q $(bridge_filter "$name"))"
  if [ -n "$ids" ]; then
    info "bridge '$name': stopping it while its tokens are renewed"
    # shellcheck disable=SC2086
    docker stop $ids >/dev/null || die "could not stop bridge-$name"
  fi
  [ -f "$SECRETS_DIR/appservices/$name.yaml" ] && [ ! -L "$SECRETS_DIR/appservices/$name.yaml" ] \
    || die "missing authoritative registration $SECRETS_DIR/appservices/$name.yaml"
  if ! bridge_is_mautrix "$name"; then
    case "$name" in
      irc)   render_bridge_irc registration.yaml "$new_as" "$new_hs" ;;
      steam) render_bridge_steam_registration registration.yaml "$new_as" "$new_hs" "$(reg_field "$(<"$SECRETS_DIR/appservices/$name.yaml")" sender_localpart)" ;;
      email) render_bridge_email registration.yaml "$new_as" "$new_hs" ;;
    esac
    install_file "$(bridge_dir "$name")/registration.yaml" "$SECRETS_DIR/appservices/$name.yaml"
    return 0
  fi
  reg="$(<"$SECRETS_DIR/appservices/$name.yaml")"
  svc_read "$(bridge_dir "$name")/config.yaml" cfg || die "could not read $(bridge_dir "$name")/config.yaml"
  reg_b64="$(printf '%s' "$reg" | base64 | tr -d '\n')"
  cfg_b64="$(printf '%s' "$cfg" | base64 | tr -d '\n')"
  out="$(printf '%s\n%s\n%s\n%s\n' "$new_as" "$new_hs" "$reg_b64" "$cfg_b64" \
    | oneoff "$(bridge_image "$name")" -i --network none --user "$RUN_UID:$RUN_GID" --entrypoint sh -- -ec '
        umask 077
        IFS= read -r AS_TOKEN
        IFS= read -r HS_TOKEN
        IFS= read -r REG_B64
        IFS= read -r CFG_B64
        export AS_TOKEN HS_TOKEN
        printf "%s" "$REG_B64" | base64 -d > /tmp/reg.yaml
        printf "%s" "$CFG_B64" | base64 -d > /tmp/cfg.yaml
        yq -I4 e -i ".as_token = strenv(AS_TOKEN) | .hs_token = strenv(HS_TOKEN)" /tmp/reg.yaml
        yq -I4 e -i ".appservice.as_token = strenv(AS_TOKEN) | .appservice.hs_token = strenv(HS_TOKEN)" /tmp/cfg.yaml
        base64 /tmp/reg.yaml | tr -d "\n"; echo
        base64 /tmp/cfg.yaml | tr -d "\n"; echo
      ')" || die "could not update tokens for bridge '$name'"
  { IFS= read -r out_reg_b64; IFS= read -r out_cfg_b64; } <<<"$out"
  [ -n "$out_reg_b64" ] && [ -n "$out_cfg_b64" ] || die "could not decode updated YAML for bridge '$name'"
  new_reg="$(printf '%s' "$out_reg_b64" | base64 -d; echo .)"; new_reg="${new_reg%.}"
  new_cfg="$(printf '%s' "$out_cfg_b64" | base64 -d; echo .)"; new_cfg="${new_cfg%.}"
  [ -n "$new_reg" ] && [ -n "$new_cfg" ] || die "updated YAML for bridge '$name' is empty"
  printf '%s' "$new_reg" | write_file "$(bridge_dir "$name")/registration.yaml"
  printf '%s' "$new_cfg" | write_file "$(bridge_dir "$name")/config.yaml"
  printf '%s' "$new_reg" | write_file "$SECRETS_DIR/appservices/$name.yaml"
}

# Probe Synapse /_matrix/client/v3/account/whoami with an old token on stdin
# (and optionally a new token on line 2). Prints "ok" only on explicit 401
# M_UNKNOWN_TOKEN for the old token (and 200 for the new token if given).
renew_probe_synapse_token() { # <old_tok> [new_tok]
  local old_tok="$1" new_tok="${2:-}" out rc=0
  out="$(printf '%s\n%s\n' "$old_tok" "$new_tok" | compose exec -T synapse python -c '
import sys, json, urllib.request, urllib.error

lines = sys.stdin.read().splitlines()
old_tok = lines[0] if lines else ""
new_tok = lines[1] if len(lines) > 1 else ""

def whoami(tok):
    req = urllib.request.Request("http://localhost:8008/_matrix/client/v3/account/whoami",
                                 headers={"Authorization": "Bearer " + tok}, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            j = json.loads(raw) if raw else {}
        except ValueError:
            j = {"error": raw.decode(errors="replace")[:120]}
        return e.code, j
    except Exception as e:
        return 0, {"errcode": "M_UNREACHABLE", "error": str(e)}

s, j = whoami(old_tok)
if s == 401 and j.get("errcode") == "M_UNKNOWN_TOKEN":
    if new_tok:
        s2, j2 = whoami(new_tok)
        if s2 != 200:
            print("fail:new token was not accepted (HTTP %s %s)" % (s2, j2.get("errcode", "-")))
            sys.exit(1)
    print("ok")
    sys.exit(0)
if s == 200:
    print("fail:old token was still accepted (HTTP 200)")
else:
    print("fail:expected HTTP 401 M_UNKNOWN_TOKEN, got HTTP %s (%s)" % (s, j.get("errcode", "-")))
sys.exit(1)
' 2>&1)" || rc=$?
  [ "$rc" = 0 ] && [ "$out" = ok ] && { echo ok; return 0; }
  echo "${out#fail:}"
  return 1
}

# Probe Synapse /_synapse/admin/v1/register with an HMAC-SHA1 computed using
# the old registration_shared_secret (on stdin). Passes only on explicit
# HTTP 400/403 refusal for an invalid MAC.
renew_probe_reg_secret() { # <old_secret>
  local old_sec="$1" out rc=0
  out="$(printf '%s\n' "$old_sec" | compose exec -T synapse python -c '
import sys, os, json, hmac, hashlib, urllib.request, urllib.error

old_sec = sys.stdin.read().splitlines()[0]
def req_json(method, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    headers = {"Content-Type": "application/json"} if data is not None else {}
    r = urllib.request.Request("http://localhost:8008" + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(r, timeout=15) as resp:
            return resp.status, json.loads(resp.read() or b"{}")
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            j = json.loads(raw) if raw else {}
        except ValueError:
            j = {"error": raw.decode(errors="replace")[:120]}
        return e.code, j
    except Exception as e:
        return 0, {"error": str(e)}

s, j = req_json("GET", "/_synapse/admin/v1/register")
if s != 200 or not isinstance(j, dict) or not j.get("nonce"):
    print("fail:could not fetch registration nonce (HTTP %s %s)" % (s, j.get("errcode", "-")))
    sys.exit(1)
nonce = j["nonce"]
user = "eigenmatrix-renew-probe-" + os.urandom(6).hex()
pw = os.urandom(16).hex()
mac = hmac.new(old_sec.encode(), digestmod=hashlib.sha1)
mac.update(nonce.encode() + b"\x00" + user.encode() + b"\x00" + pw.encode() + b"\x00" + b"notadmin")
s2, j2 = req_json("POST", "/_synapse/admin/v1/register", {
    "nonce": nonce, "username": user, "password": pw, "admin": False, "mac": mac.hexdigest()
})
err = str(j2.get("error", ""))
code = str(j2.get("errcode", ""))
if s2 in (400, 403) and "hmac" in err.lower():
    print("ok")
    sys.exit(0)
if s2 == 200:
    print("fail:old registration_shared_secret was still accepted (HTTP 200)")
else:
    print("fail:expected HTTP 400/403 invalid MAC, got HTTP %s (%s: %s)" % (s2, code or "-", err or "-"))
sys.exit(1)
' 2>&1)" || rc=$?
  [ "$rc" = 0 ] && [ "$out" = ok ] && { echo ok; return 0; }
  echo "${out#fail:}"
  return 1
}

# Probe PostgreSQL with a role's OLD password (must fail with password
# authentication failed) and NEW password (must succeed with SELECT 1).
# Passwords go via 0600 PGPASSFILE only (never argv or env); stdout and stderr
# are separated so server notices never corrupt the SELECT 1 stdout check.
renew_probe_db_password() { # <role> <old_pw> <new_pw>
  local role="$1" old_pw="$2" new_pw="$3" db out rc=0
  local probe_sh='
    umask 077
    if [ -f /run/secrets/pgpass ]; then
      sed -n "1p" /run/secrets/pgpass > /tmp/old.pgpass
      sed -n "2p" /run/secrets/pgpass > /tmp/new.pgpass
      chmod 600 /tmp/old.pgpass /tmp/new.pgpass
      old_pgp=/tmp/old.pgpass; new_pgp=/tmp/new.pgpass
    else
      old_pgp=/run/secrets/pgpass_old; new_pgp=/run/secrets/pgpass_new
    fi
    if o="$(PGPASSFILE="$old_pgp" psql -U "$1" -d "$2" -w -tAc "SELECT 1" 2>/tmp/old.err)"; then
      echo "old|ok|$o"
    else
      echo "old|fail|$(tr "\n" " " < /tmp/old.err)"
    fi
    if o="$(PGPASSFILE="$new_pgp" psql -U "$1" -d "$2" -w -tAc "SELECT 1" 2>/tmp/new.err)"; then
      echo "new|ok|$o"
    else
      echo "new|fail|$(tr "\n" " " < /tmp/new.err)"
    fi'
  db="$(pg_dbname "$role")"
  if [ "$DATABASE" = bundled ]; then
    out="$(
      f_old=""; f_new=""
      trap 'rm -f -- "${f_old:-}" "${f_new:-}"' EXIT INT TERM
      f_old="$(mktemp "$SECRETS_DIR/.eigenmatrix-new.XXXXXX")" || { echo "cannot create temp pgpass"; exit 1; }
      f_new="$(mktemp "$SECRETS_DIR/.eigenmatrix-new.XXXXXX")" || { echo "cannot create temp pgpass"; exit 1; }
      chmod 600 "$f_old" "$f_new"
      pgpass_line "$role" "$old_pw" > "$f_old"
      pgpass_line "$role" "$new_pw" > "$f_new"
      if [ "$(id -u)" = 0 ]; then chown "$RUN_UID:$RUN_GID" "$f_old" "$f_new"; fi
      oneoff "$POSTGRES_IMAGE" --network "${COMPOSE_PROJECT}_default" --user "$RUN_UID:$RUN_GID" \
        -e PGCONNECT_TIMEOUT=10 -e PGHOST=postgres -e PGSSLMODE=disable \
        -v "$f_old:/run/secrets/pgpass_old:ro" -v "$f_new:/run/secrets/pgpass_new:ro" \
        --entrypoint sh -- -c "$probe_sh" sh "$role" "$db" 2>&1
    )" || rc=$?
  else
    local lines
    lines="$(pgpass_line "$role" "$old_pw")"$'\n'"$(pgpass_line "$role" "$new_pw")"
    out="$(db_external_run "$lines" --sh "$probe_sh" "$role" "$db" 2>&1)" || rc=$?
  fi
  out="${out//$'\r'/}"
  if grep -q '^old|ok|' <<<"$out"; then
    echo "old password was still accepted by PostgreSQL"; return 1
  fi
  if ! grep -q '^old|fail|.*password authentication failed' <<<"$out"; then
    echo "expected authentication failure for old password, got: $(grep '^old|' <<<"$out" | head -n 1 || echo "$out")"
    return 1
  fi
  if ! grep -q '^new|ok|1$' <<<"$out"; then
    echo "new password did not authenticate: $(grep '^new|' <<<"$out" | head -n 1 || echo "$out")"
    return 1
  fi
  echo ok; return 0
}

# Probe MAS /oauth2/token with old (must return 401 invalid_client) and new
# (must return 200 access_token) MAS_ADMIN_CLIENT_SECRET on stdin.
renew_probe_mas_client() { # <old_sec> <new_sec>
  local old_sec="$1" new_sec="$2" out rc=0
  out="$(printf '%s\n%s\n' "$old_sec" "$new_sec" | compose exec -T synapse python -c '
import sys, json, time, base64, urllib.request, urllib.error, urllib.parse

cid = sys.argv[1]
lines = sys.stdin.read().splitlines()
old_s, new_s = lines[0], lines[1]

def post_token(sec):
    basic = base64.b64encode(("%s:%s" % (urllib.parse.quote(cid, safe=""), urllib.parse.quote(sec, safe=""))).encode()).decode()
    data = urllib.parse.urlencode({"grant_type": "client_credentials", "scope": "urn:mas:admin"}).encode()
    req = urllib.request.Request("http://mas:8080/oauth2/token", data=data, method="POST",
                                 headers={"Content-Type": "application/x-www-form-urlencoded", "Authorization": "Basic " + basic})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=15) as r:
                return r.status, json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            raw = e.read()
            try:
                j = json.loads(raw) if raw else {}
            except ValueError:
                j = {"error": raw.decode(errors="replace")[:120]}
            return e.code, j
        except Exception as e:
            if attempt < 4:
                time.sleep(1)
                continue
            return 0, {"error": str(e)}

s1, j1 = post_token(old_s)
if s1 == 200:
    print("fail:old client secret was still accepted (HTTP 200)")
    sys.exit(1)
if s1 != 401 or j1.get("error") != "invalid_client":
    print("fail:expected HTTP 401 invalid_client for old secret, got HTTP %s (%s)" % (s1, j1.get("error", "-")))
    sys.exit(1)
s2, j2 = post_token(new_s)
if s2 != 200 or not j2.get("access_token"):
    print("fail:new client secret was not accepted (HTTP %s %s)" % (s2, j2.get("error", "-")))
    sys.exit(1)
print("ok")
' "$MAS_ADMIN_CLIENT_ID" 2>&1)" || rc=$?
  [ "$rc" = 0 ] && [ "$out" = ok ] && { echo ok; return 0; }
  echo "${out#fail:}"
  return 1
}

# Probe MAS /oauth2/introspect with Bearer auth using the old vs new
# mas_shared_secret (on stdin). Old must return 401 and new must return 200.
renew_probe_mas_shared() { # <old_sec> <new_sec>
  local old_sec="$1" new_sec="$2" out rc=0
  out="$(printf '%s\n%s\n' "$old_sec" "$new_sec" | compose exec -T synapse python -c '
import sys, json, time, urllib.request, urllib.error, urllib.parse

lines = sys.stdin.read().splitlines()
old_s, new_s = lines[0], lines[1]

def introspect(sec):
    data = urllib.parse.urlencode({"token": "eigenmatrix-renew-probe", "token_type_hint": "access_token"}).encode()
    req = urllib.request.Request("http://mas:8080/oauth2/introspect", data=data, method="POST",
                                 headers={"Content-Type": "application/x-www-form-urlencoded",
                                          "Accept": "application/json",
                                          "Authorization": "Bearer " + sec})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=15) as r:
                return r.status, json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            raw = e.read()
            try:
                j = json.loads(raw) if raw else {}
            except ValueError:
                j = {"error": raw.decode(errors="replace")[:120]}
            return e.code, j
        except Exception as e:
            if attempt < 4:
                time.sleep(1)
                continue
            return 0, {"error": str(e)}

s1, j1 = introspect(old_s)
if s1 == 200:
    print("fail:old mas_shared_secret was still accepted (HTTP 200)")
    sys.exit(1)
if s1 != 401:
    print("fail:expected HTTP 401 for old mas_shared_secret, got HTTP %s (%s)" % (s1, j1.get("error", "-")))
    sys.exit(1)
s2, j2 = introspect(new_s)
if s2 != 200:
    print("fail:new mas_shared_secret was not accepted (HTTP %s %s)" % (s2, j2.get("error", "-")))
    sys.exit(1)
print("ok")
' 2>&1)" || rc=$?
  [ "$rc" = 0 ] && [ "$out" = ok ] && { echo ok; return 0; }
  echo "${out#fail:}"
  return 1
}

# Probe LiveKit RoomService/ListRooms with HS256 JWTs signed by old vs new
# (key, secret) pairs passed on stdin. Old must return 401; new must return 200.
renew_probe_livekit() { # <old_key> <old_sec> <new_key> <new_sec>
  local out rc=0
  out="$(printf '%s\n%s\n%s\n%s\n' "$1" "$2" "$3" "$4" | compose exec -T synapse python -c '
import sys, json, time, hmac, hashlib, base64, urllib.request, urllib.error

lines = sys.stdin.read().splitlines()
ok_key, ok_sec, nk_key, nk_sec = lines[0], lines[1], lines[2], lines[3]

def b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()

def make_jwt(key, sec):
    now = int(time.time())
    hdr = b64u(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
    pay = b64u(json.dumps({"iss": key, "nbf": now - 10, "exp": now + 60, "video": {"roomList": True}}, separators=(",", ":")).encode())
    sig = b64u(hmac.new(sec.encode(), (hdr + "." + pay).encode(), hashlib.sha256).digest())
    return hdr + "." + pay + "." + sig

def list_rooms(key, sec):
    tok = make_jwt(key, sec)
    req = urllib.request.Request("http://livekit:7880/twirp/livekit.RoomService/ListRooms",
                                 data=b"{}", method="POST",
                                 headers={"Content-Type": "application/json", "Authorization": "Bearer " + tok})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=15) as r:
                return r.status, r.read().decode(errors="replace")[:120]
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode(errors="replace")[:120]
        except Exception as e:
            if attempt < 4:
                time.sleep(1)
                continue
            return 0, str(e)

s1, m1 = list_rooms(ok_key, ok_sec)
if s1 == 200:
    print("fail:old LiveKit credential was still accepted (HTTP 200)")
    sys.exit(1)
if s1 != 401:
    print("fail:expected HTTP 401 for old LiveKit credential, got HTTP %s (%s)" % (s1, m1))
    sys.exit(1)
s2, m2 = list_rooms(nk_key, nk_sec)
if s2 != 200:
    print("fail:new LiveKit credential was not accepted (HTTP %s %s)" % (s2, m2))
    sys.exit(1)
print("ok")
' 2>&1)" || rc=$?
  [ "$rc" = 0 ] && [ "$out" = ok ] && { echo ok; return 0; }
  echo "${out#fail:}"
  return 1
}

# Pure-Python RFC 5766 TURN Allocate probe over TCP with old vs new shared
# secrets on stdin (never argv). Verifies unauthenticated Allocate gets 401
# with realm+nonce, old secret HMAC credential gets 401, and new secret HMAC
# credential succeeds (0x0103).
renew_probe_coturn() { # <old_sec> <new_sec>
  local host=coturn out rc=0 py
  py='
import sys, os, socket, struct, time, hmac, hashlib, base64, zlib

host, port = sys.argv[1], int(sys.argv[2])
lines = sys.stdin.read().splitlines()
old_sec, new_sec = lines[0], lines[1]

MAGIC = 0x2112A442

def attr(t, v):
    pad = (-len(v)) % 4
    return struct.pack("!HH", t, len(v)) + v + (b"\x00" * pad)

def recv_exact(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError("short read from TURN server")
        buf += chunk
    return buf

def parse_attrs(body):
    out, i = {}, 0
    while i + 4 <= len(body):
        t, l = struct.unpack("!HH", body[i:i+4])
        v = body[i+4:i+4+l]
        out[t] = v
        i += 4 + l + ((-l) % 4)
    return out

def err_code(attrs):
    v = attrs.get(0x0009, b"")
    if len(v) < 4:
        return None
    return (v[2] & 0x07) * 100 + v[3]

def build_allocate(username=None, realm=None, nonce=None, password=None):
    tx = os.urandom(12)
    body = attr(0x0019, b"\x11\x00\x00\x00")
    if username is not None:
        body += attr(0x0006, username.encode()) + attr(0x0014, realm) + attr(0x0015, nonce)
        hdr = struct.pack("!HHI12s", 0x0003, len(body) + 24, MAGIC, tx)
        key = hashlib.md5(("%s:%s:%s" % (username, realm.decode(), password)).encode()).digest()
        mi = hmac.new(key, hdr + body, hashlib.sha1).digest()
        body += attr(0x0008, mi)
    hdr = struct.pack("!HHI12s", 0x0003, len(body) + 8, MAGIC, tx)
    fp = struct.pack("!I", (zlib.crc32(hdr + body) & 0xFFFFFFFF) ^ 0x5354554E)
    return hdr + body + attr(0x8028, fp)

def roundtrip(sock, pkt):
    sock.sendall(pkt)
    hdr = recv_exact(sock, 20)
    rtype, rlen, rmagic, _ = struct.unpack("!HHI12s", hdr)
    if rmagic != MAGIC:
        raise ValueError("invalid STUN magic cookie")
    return rtype, parse_attrs(recv_exact(sock, rlen))

def try_secret(sec):
    s = None
    for attempt in range(8):
        try:
            s = socket.create_connection((host, port), timeout=5)
            s.settimeout(5)
            break
        except OSError as e:
            if attempt < 7:
                time.sleep(1)
                continue
            return "connect-error", str(e)
    try:
        rt, attrs = roundtrip(s, build_allocate())
        if rt != 0x0113 or err_code(attrs) != 401 or 0x0014 not in attrs or 0x0015 not in attrs:
            return "bad-challenge", "type=0x%04x err=%s" % (rt, err_code(attrs))
        realm, nonce = attrs[0x0014], attrs[0x0015]
        user = "%d:eigenmatrix-probe" % (int(time.time()) + 600)
        pw = base64.b64encode(hmac.new(sec.encode(), user.encode(), hashlib.sha1).digest()).decode()
        rt2, attrs2 = roundtrip(s, build_allocate(user, realm, nonce, pw))
        if rt2 == 0x0103:
            return "accepted", "0x0103"
        if rt2 == 0x0113:
            return "error", str(err_code(attrs2))
        return "unexpected", "type=0x%04x" % rt2
    finally:
        s.close()

st1, d1 = try_secret(old_sec)
if st1 == "accepted":
    print("fail:old TURN secret was still accepted (Allocate succeeded)")
    sys.exit(1)
if st1 != "error" or d1 != "401":
    print("fail:expected TURN 401 Unauthorized for old secret, got %s (%s)" % (st1, d1))
    sys.exit(1)
st2, d2 = try_secret(new_sec)
if st2 != "accepted":
    print("fail:new TURN secret was not accepted (%s: %s)" % (st2, d2))
    sys.exit(1)
print("ok")
'
  if [ "$COTURN_NETWORK" = host ]; then
    host=127.0.0.1
    out="$(printf '%s\n%s\n' "$1" "$2" | oneoff "$SYNAPSE_IMAGE" -i --network host --user "$RUN_UID:$RUN_GID" --entrypoint python -- -c "$py" "$host" "$COTURN_PORT" 2>&1)" || rc=$?
  else
    out="$(printf '%s\n%s\n' "$1" "$2" | compose exec -T synapse python -c "$py" "$host" "$COTURN_PORT" 2>&1)" || rc=$?
  fi
  [ "$rc" = 0 ] && [ "$out" = ok ] && { echo ok; return 0; }
  echo "${out#fail:}"
  return 1
}

# Verify a service container is running, healthy, and (if it was running before
# renewal) was recreated with a new eigenmatrix.config label.
renew_check_recreated() { # <svc> <old_ctr> <old_label>
  local svc="$1" old_ctr="$2" old_label="$3" new_ctr new_label
  if ready_failed "$svc"; then
    echo "$svc is not ready ($(ready_reason "$svc"))"; return 1
  fi
  new_ctr="$(service_container "$svc")"
  [ -n "$new_ctr" ] || { echo "$svc is not running"; return 1; }
  new_label="$(docker inspect --format '{{index .Config.Labels "eigenmatrix.config"}}' "$new_ctr" 2>/dev/null || true)"
  if [ -n "$old_ctr" ]; then
    [ "$new_ctr" != "$old_ctr" ] || { echo "$svc container was not recreated"; return 1; }
    [ "$new_label" != "$old_label" ] || { echo "$svc config digest label did not change"; return 1; }
  fi
  echo ok; return 0
}

# Verify none of the given files contains <old_val> (pure bash match; never
# puts the old secret on argv). Uses svc_read for paths inside a bridge folder.
renew_old_absent() { # <old_val> <file>...
  local old="$1" f content; shift
  [ -n "$old" ] || return 0
  for f in "$@"; do
    case "$f" in
      "$SECRETS_DIR/bridges/"*/*)
        svc_read "$f" content || return 1 ;;
      *)
        [ -f "$f" ] || return 1
        content="$(<"$f")" ;;
    esac
    case "$content" in *"$old"*) return 1 ;; esac
  done
  return 0
}

secrets_renew() {
  local LC_ALL=C
  if [ $# -eq 0 ]; then die "$SECRETS_RENEW_USAGE"; fi
  case "${1:-}" in
    -h|--help|help) echo "$SECRETS_RENEW_USAGE"; return 0 ;;
    --list)
      [ $# -eq 1 ] || die "$SECRETS_RENEW_USAGE"
      secrets_renew_list
      return 0 ;;
  esac

  local raw c names=() raws=() seen=" "
  for raw in "$@"; do
    case "$raw" in
      --list|-*) die "$SECRETS_RENEW_USAGE" ;;
    esac
    c="$(secret_renew_normalize "$raw")" \
      || die "unknown secret '$raw'. Run 'eigenmatrix secrets renew --list' to see the renewable secrets for this server"
    case "$seen" in
      *" $c "*) continue ;;
      *) seen+="$c "; names+=("$c"); raws+=("$raw") ;;
    esac
  done

  ! store_locked || die "the secrets are kept encrypted and are not open: 'eigenmatrix secrets unlock' first"
  initialised || die "this server has not been set up yet; run 'eigenmatrix up' first"
  check_tools
  read_only_secrets

  # Validate every requested secret BEFORE modifying anything.
  local i
  for (( i = 0; i < ${#names[@]}; i++ )); do
    secret_renew_check "${names[$i]}" "${raws[$i]}"
  done

  resolve_versions

  # Capture old secret values and running container state in memory ONLY
  # (never written to disk, logs, stdout, stderr, argv or container env).
  local -A OLD_VAL=() OLD_AS=() OLD_HS=() OLD_REG_ID=() OLD_REG_SENDER=() OLD_CTR=() OLD_LABEL=()
  local OLD_LK_KEY="${LIVEKIT_API_KEY:-}" OLD_LK_SECRET="${LIVEKIT_API_SECRET:-}"
  local svc id f b reg
  local svcs=(synapse)
  [ "$ENABLE_COTURN" != true ] || svcs+=(coturn)
  [ "$ENABLE_CALLS" != true ] || svcs+=(livekit lk-jwt)
  [ "$ENABLE_WEBHOOKS" != true ] || svcs+=(hookshot)
  [ "$AUTH" != mas ] || svcs+=(mas)
  [ "$ENABLE_MAUBOT" != true ] || svcs+=(maubot)
  [ "$ENABLE_FETCHERY_BOT" != true ] || svcs+=(fetchery-bot)
  ! redis_managed || svcs+=(valkey)
  if synapse_workers_enabled; then
    local _wsvc
    for _wsvc in $(synapse_worker_services); do svcs+=("$_wsvc"); done
  fi
  for b in $BRIDGES; do svcs+=("bridge-$b"); done
  for svc in "${svcs[@]}"; do
    id="$(docker ps -aq --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
      --filter "label=com.docker.compose.service=$svc" 2>/dev/null | head -1 || true)"
    if [ -n "$id" ]; then
      OLD_CTR[$svc]="$id"
      OLD_LABEL[$svc]="$(docker inspect --format '{{index .Config.Labels "eigenmatrix.config"}}' "$id" 2>/dev/null || true)"
    fi
  done

  for c in "${names[@]}"; do
    case "$c" in
      bridge-*-tokens)
        b="${c#bridge-}"; b="${b%-tokens}"
        reg="$(<"$SECRETS_DIR/appservices/$b.yaml")"
        OLD_AS[$b]="$(reg_field "$reg" as_token)"
        OLD_HS[$b]="$(reg_field "$reg" hs_token)"
        OLD_REG_ID[$b]="$(reg_field "$reg" id)"
        OLD_REG_SENDER[$b]="$(reg_field "$reg" sender_localpart)"
        [ -n "${OLD_AS[$b]}" ] && [ -n "${OLD_HS[$b]}" ] \
          || die "cannot renew $c: $SECRETS_DIR/appservices/$b.yaml is missing as_token or hs_token" ;;
      bridge-*-db-password)
        b="${c#bridge-}"; b="${b%-db-password}"
        f="$(bridge_db_password_file "$b")"
        [ ! -f "$f" ] || OLD_VAL[$c]="$(<"$f")" ;;
      *)
        f="$(secret_file "${c^^}")"
        [ ! -f "$f" ] || OLD_VAL[$c]="$(<"$f")" ;;
    esac
  done

  # Pre-renewal notes and logout for eigenmatrix_admin_token on AUTH=synapse.
  local renew_admin=0
  for c in "${names[@]}"; do
    if [ "$c" = macaroon_secret_key ]; then
      info "macaroon_secret_key: renewing it invalidates pending login tokens and some session cookies; normal access tokens stay valid"
    elif [ "$c" = eigenmatrix_admin_token ]; then
      renew_admin=1
      if [ "$AUTH" != mas ] && [ -n "${OLD_VAL[eigenmatrix_admin_token]:-}" ] && [ -n "$(service_container synapse)" ]; then
        if ! api_input "${OLD_VAL[eigenmatrix_admin_token]}" | users_api logout >/dev/null 2>&1; then
          warn "could not log out the previous eigenmatrix_admin_token before replacing it; 'up' will still end earlier eigenmatrix devices and the probe will check rejection"
        fi
      fi
    fi
  done

  # Regenerate the requested secrets in SECRETS_DIR.
  local nv new_as new_hs
  for c in "${names[@]}"; do
    case "$c" in
      livekit_api_key)
        nv="lk$(openssl rand -hex 8)"
        printf '%s\n' "$nv" | write_file "$(secret_file LIVEKIT_API_KEY)"
        LIVEKIT_API_KEY="$nv" ;;
      fetchery_bot_webhook_secret)
        nv="$(openssl rand -hex 32)"
        printf '%s\n' "$nv" | write_file "$(secret_file FETCHERY_BOT_WEBHOOK_SECRET)"
        FETCHERY_BOT_WEBHOOK_SECRET="$nv" ;;
      eigenmatrix_admin_token)
        rm -f "$(secret_file EIGENMATRIX_ADMIN_TOKEN)" || die "could not remove $(secret_file EIGENMATRIX_ADMIN_TOKEN)"
        EIGENMATRIX_ADMIN_TOKEN=""; ADMIN_TOKEN="" ;;
      bridge-*-db-password)
        b="${c#bridge-}"; b="${b%-db-password}"
        nv="$(rand)"
        ensure_dir "$SECRETS_DIR/bridges"
        printf '%s\n' "$nv" | write_file "$(bridge_db_password_file "$b")" ;;
      bridge-*-tokens)
        b="${c#bridge-}"; b="${b%-tokens}"
        new_as="$(rand)"; new_hs="$(rand)"
        renew_bridge_tokens "$b" "$new_as" "$new_hs" ;;
      *)
        nv="$(rand)"
        printf '%s\n' "$nv" | write_file "$(secret_file "${c^^}")"
        printf -v "${c^^}" '%s' "$nv"
        [ "$c" != valkey_password ] || render_valkey_conf ;;
    esac
  done

  # Seal encrypted store BEFORE 'up' runs.
  store_seal
  DB_HAVE=""; DB_ROLES_CHECKED=""; ADMIN_TOKEN=""

  info "applying renewed secret(s) with 'eigenmatrix up': ${names[*]}"
  cmd_up

  # On AUTH=mas, up_internal_account does not mint EIGENMATRIX_ADMIN_TOKEN, so
  # trigger admin_token now (which revokes earlier personal sessions and mints
  # a fresh token, sealing the store).
  if [ "$renew_admin" = 1 ] && [ "$AUTH" = mas ]; then
    ADMIN_TOKEN=""
    strict_run admin_token
    [ "$STRICT_RC" = 0 ] || INTERNAL_ACCOUNT_BAD=1
  fi
  load_secrets

  # Fail-closed verification probes for EVERY renewed secret.
  local renew_failed=0 res new_val role new_reg peer_svc
  for c in "${names[@]}"; do
    case "$c" in
      eigenmatrix_as_token|calls_as_token|webhooks_as_token)
        peer_svc=""
        [ "$c" != calls_as_token ] || peer_svc=lk-jwt
        [ "$c" != webhooks_as_token ] || peer_svc=hookshot
        if [ -z "${OLD_VAL[$c]:-}" ]; then
          echo "$c: created new token (none existed before to verify as refused)"
        elif [ -n "$peer_svc" ] && ! res="$(renew_check_recreated "$peer_svc" "${OLD_CTR[$peer_svc]:-}" "${OLD_LABEL[$peer_svc]:-}")"; then
          echo "error: $c: failed to verify $peer_svc restarted ($res); the old credential may still be loaded" >&2
          renew_failed=1
        elif res="$(renew_probe_synapse_token "${OLD_VAL[$c]}")"; then
          echo "$c: renewed and verified: the old value is refused by synapse"
        else
          echo "error: $c: failed to prove the old value is refused by synapse ($res); the old credential may still work" >&2
          renew_failed=1
        fi ;;
      eigenmatrix_admin_token)
        new_val="${EIGENMATRIX_ADMIN_TOKEN:-}"
        if [ -z "$new_val" ] || [ "$new_val" = "${OLD_VAL[$c]:-}" ]; then
          echo "error: $c: no new admin token was minted after renewal" >&2
          renew_failed=1
        elif [ -z "${OLD_VAL[$c]:-}" ]; then
          echo "$c: created new admin token (none existed before to verify as refused)"
        elif res="$(renew_probe_synapse_token "${OLD_VAL[$c]}" "$new_val")"; then
          echo "$c: renewed and verified: the old value is refused by synapse"
        else
          echo "error: $c: failed to prove the old value is refused by synapse ($res); the old credential may still work" >&2
          renew_failed=1
        fi ;;
      registration_shared_secret)
        if [ "$AUTH" = mas ]; then
          if ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
            echo "error: $c: failed to verify renewal ($res); the old value may still be loaded" >&2
            renew_failed=1
          elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file REGISTRATION_SHARED_SECRET)"; then
            echo "error: $c: failed to verify renewal (old value still present); the old value may still be loaded" >&2
            renew_failed=1
          else
            echo "$c: renewed and applied: synapse restarted with the new value (shared-secret registration is off with AUTH=mas; no direct reject probe)"
          fi
        else
          if [ -z "${OLD_VAL[$c]:-}" ]; then
            echo "$c: created new secret (none existed before to verify as refused)"
          elif res="$(renew_probe_reg_secret "${OLD_VAL[$c]}")"; then
            echo "$c: renewed and verified: the old value is refused by synapse"
          else
            echo "error: $c: failed to prove the old value is refused by synapse ($res); the old credential may still work" >&2
            renew_failed=1
          fi
        fi ;;
      synapse_db_password|mas_db_password|maubot_db_password|bridge-*-db-password)
        case "$c" in
          synapse_db_password) role="$(role_of synapse)"; new_val="$(db_password_of synapse)" ;;
          mas_db_password)     role="$(role_of mas)"; new_val="$(db_password_of mas)" ;;
          maubot_db_password)  role="$(role_of maubot)"; new_val="$(db_password_of maubot)" ;;
          bridge-*-db-password)
            b="${c#bridge-}"; b="${b%-db-password}"
            role="$(role_of bridge "$b")"; new_val="$(db_password_of bridge "$b")" ;;
        esac
        if [ -z "${OLD_VAL[$c]:-}" ]; then
          echo "$c: created new password (none existed before to verify as refused)"
        elif [ "$new_val" = "${OLD_VAL[$c]}" ]; then
          echo "error: $c: password did not change" >&2; renew_failed=1
        elif res="$(renew_probe_db_password "$role" "${OLD_VAL[$c]}" "$new_val")"; then
          echo "$c: renewed and verified: the old value is refused by postgres (role $role)"
        else
          echo "error: $c: failed to prove the old value is refused by postgres ($res); the old password may still work" >&2
          renew_failed=1
        fi ;;
      mas_admin_client_secret)
        if [ -z "${OLD_VAL[$c]:-}" ]; then
          echo "$c: created new secret (none existed before to verify as refused)"
        elif res="$(renew_probe_mas_client "${OLD_VAL[$c]}" "${MAS_ADMIN_CLIENT_SECRET:-}")"; then
          echo "$c: renewed and verified: the old value is refused by mas"
        else
          echo "error: $c: failed to prove the old value is refused by mas ($res); the old credential may still work" >&2
          renew_failed=1
        fi ;;
      mas_shared_secret)
        if [ -z "${OLD_VAL[$c]:-}" ]; then
          echo "$c: created new secret (none existed before to verify as refused)"
        elif ! res="$(renew_check_recreated mas "${OLD_CTR[mas]:-}" "${OLD_LABEL[mas]:-}")"; then
          echo "error: $c: failed to verify mas restarted ($res); the old credential may still work" >&2
          renew_failed=1
        elif ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
          echo "error: $c: failed to verify synapse restarted ($res); the old credential may still work" >&2
          renew_failed=1
        elif res="$(renew_probe_mas_shared "${OLD_VAL[$c]}" "${MAS_SHARED_SECRET:-}")"; then
          echo "$c: renewed and verified: the old value is refused by mas (synapse and mas restarted)"
        else
          echo "error: $c: failed to prove the old value is refused by mas ($res); the old credential may still work" >&2
          renew_failed=1
        fi ;;
      livekit_api_key|livekit_api_secret)
        if [ -z "$OLD_LK_KEY" ] || [ -z "$OLD_LK_SECRET" ]; then
          echo "$c: created new LiveKit credential (none existed before to verify as refused)"
        elif ! res="$(renew_check_recreated lk-jwt "${OLD_CTR[lk-jwt]:-}" "${OLD_LABEL[lk-jwt]:-}")"; then
          echo "error: $c: failed to verify lk-jwt restarted ($res); the old credential may still be loaded" >&2
          renew_failed=1
        elif res="$(renew_probe_livekit "$OLD_LK_KEY" "$OLD_LK_SECRET" "${LIVEKIT_API_KEY:-}" "${LIVEKIT_API_SECRET:-}")"; then
          echo "$c: renewed and verified: the old value is refused by livekit"
        else
          echo "error: $c: failed to prove the old value is refused by livekit ($res); the old credential may still work" >&2
          renew_failed=1
        fi ;;
      coturn_shared_secret)
        if [ -z "${OLD_VAL[$c]:-}" ]; then
          echo "$c: created new TURN secret (none existed before to verify as refused)"
        elif ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
          echo "error: $c: failed to verify synapse restarted ($res); the old credential may still be loaded" >&2
          renew_failed=1
        elif res="$(renew_probe_coturn "${OLD_VAL[$c]}" "${COTURN_SHARED_SECRET:-}")"; then
          echo "$c: renewed and verified: the old value is refused by coturn"
        else
          echo "error: $c: failed to prove the old value is refused by coturn ($res); the old credential may still work" >&2
          renew_failed=1
        fi ;;
      bridge-*-tokens)
        b="${c#bridge-}"; b="${b%-tokens}"
        if [ ! -f "$SECRETS_DIR/appservices/$b.yaml" ] || [ -L "$SECRETS_DIR/appservices/$b.yaml" ]; then
          echo "error: $c: could not read updated $SECRETS_DIR/appservices/$b.yaml" >&2; renew_failed=1
        else
          new_reg="$(<"$SECRETS_DIR/appservices/$b.yaml")"
          local _chk_files=("$(bridge_dir "$b")/registration.yaml" "$SECRETS_DIR/appservices/$b.yaml")
          if bridge_is_mautrix "$b" || [ "$b" = steam ]; then
            _chk_files+=("$(bridge_dir "$b")/config.yaml")
          elif [ "$b" = email ]; then
            _chk_files+=("$(bridge_dir "$b")/.env")
          fi
          if [ "$(reg_field "$new_reg" id)" != "${OLD_REG_ID[$b]}" ] || [ "$(reg_field "$new_reg" sender_localpart)" != "${OLD_REG_SENDER[$b]}" ]; then
            echo "error: $c: registration id or sender_localpart changed unexpectedly" >&2; renew_failed=1
          elif ! renew_old_absent "${OLD_AS[$b]}" "${_chk_files[@]}" \
            || ! renew_old_absent "${OLD_HS[$b]}" "${_chk_files[@]}"; then
            echo "error: $c: an old token is still present in bridge '$b' files" >&2; renew_failed=1
          elif ! res="$(renew_probe_synapse_token "${OLD_AS[$b]}")"; then
            echo "error: $c: failed to prove the old as_token is refused by synapse ($res); the old token may still work" >&2
            renew_failed=1
          elif [ "$b" = email ]; then
            if [ "$(as_request "$new_reg" GET /_matrix/client/v3/account/whoami)" != 200 ]; then
              echo "error: $c: synapse did not accept the new registration token for bridge 'email'" >&2
              renew_failed=1
            else
              echo "$c: renewed and verified: the old as_token is refused by synapse and the new registration is accepted"
            fi
          elif [ "$(as_ping "$new_reg")" != 200 ]; then
            echo "error: $c: bridge '$b' did not answer appservice ping with the new tokens" >&2
            renew_failed=1
          else
            echo "$c: renewed and verified: the old as_token is refused by synapse and bridge '$b' answers with the new tokens"
          fi
        fi ;;
      form_secret|macaroon_secret_key)
        if ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
          echo "error: $c: failed to verify renewal ($res); the old value may still be loaded" >&2
          renew_failed=1
        elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file "${c^^}")"; then
          echo "error: $c: failed to verify renewal (old value still present); the old value may still be loaded" >&2
          renew_failed=1
        else
          echo "$c: renewed and applied: synapse restarted with the new value (no direct reject probe)"
        fi ;;
      fetchery_bot_webhook_secret)
        if ! res="$(renew_check_recreated fetchery-bot "${OLD_CTR[fetchery-bot]:-}" "${OLD_LABEL[fetchery-bot]:-}")"; then
          echo "error: $c: failed to verify fetchery-bot restarted ($res); the old webhook secret may still be loaded" >&2
          renew_failed=1
        elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file FETCHERY_BOT_WEBHOOK_SECRET)"; then
          echo "error: $c: failed to verify renewal (old webhook secret still present)" >&2
          renew_failed=1
        else
          echo "$c: renewed and applied: fetchery-bot restarted with the new webhook secret (update the webhook secret configured in Fetchery)"
        fi ;;
      valkey_password)
        local _vk_bad=0 _vk_w _vk_cid _vk_old_out _vk_new_out
        if ! res="$(renew_check_recreated valkey "${OLD_CTR[valkey]:-}" "${OLD_LABEL[valkey]:-}")"; then
          echo "error: $c: failed to verify valkey restarted ($res); the old password may still be loaded" >&2
          _vk_bad=1
        elif synapse_workers_enabled; then
          if ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
            echo "error: $c: failed to verify synapse restarted ($res); the old password may still be loaded" >&2
            _vk_bad=1
          else
            for _vk_w in $(synapse_worker_services); do
              if ! res="$(renew_check_recreated "$_vk_w" "${OLD_CTR[$_vk_w]:-}" "${OLD_LABEL[$_vk_w]:-}")"; then
                echo "error: $c: failed to verify $_vk_w restarted ($res); the old password may still be loaded" >&2
                _vk_bad=1
                break
              fi
            done
          fi
        fi
        if [ "$_vk_bad" = 1 ]; then
          renew_failed=1
        elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file VALKEY_PASSWORD)" "$SECRETS_DIR/valkey.conf"; then
          echo "error: $c: failed to verify renewal (old password still present)" >&2
          renew_failed=1
        elif [ -n "${OLD_VAL[$c]:-}" ]; then
          _vk_cid="$(compose ps -q valkey 2>/dev/null | head -n 1 || true)"
          _vk_old_out="$(printf '%s\n' "${OLD_VAL[$c]}" | docker exec -i "$_vk_cid" sh -c 'IFS= read -r p; REDISCLI_AUTH="$p" valkey-cli -h 127.0.0.1 -p 6379 ping' 2>&1 || true)"
          _vk_new_out="$(docker exec "$_vk_cid" sh -c 'REDISCLI_AUTH="$(cat /run/secrets/valkey_password)" valkey-cli -h 127.0.0.1 -p 6379 ping' 2>&1 || true)"
          if [ "$_vk_new_out" = PONG ] && [ "$_vk_old_out" != PONG ]; then
            if synapse_workers_enabled; then
              echo "$c: renewed and verified: the old password is refused by valkey and synapse/workers restarted"
            else
              echo "$c: renewed and verified: the old password is refused by valkey"
            fi
          else
            echo "error: $c: failed to prove old valkey password is refused (new='$_vk_new_out')" >&2
            renew_failed=1
          fi
        else
          if synapse_workers_enabled; then
            echo "$c: renewed and applied: valkey, synapse, and workers restarted with the new password"
          else
            echo "$c: renewed and applied: valkey restarted with the new password"
          fi
        fi ;;
      synapse_worker_secret)
        local _ws_bad=0 _ws_w
        if ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
          echo "error: $c: failed to verify synapse restarted ($res); the old secret may still be loaded" >&2
          _ws_bad=1
        else
          for _ws_w in $(synapse_worker_services); do
            if ! res="$(renew_check_recreated "$_ws_w" "${OLD_CTR[$_ws_w]:-}" "${OLD_LABEL[$_ws_w]:-}")"; then
              echo "error: $c: failed to verify $_ws_w restarted ($res); the old secret may still be loaded" >&2
              _ws_bad=1
              break
            fi
          done
        fi
        if [ "$_ws_bad" = 1 ]; then
          renew_failed=1
        elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file SYNAPSE_WORKER_SECRET)"; then
          echo "error: $c: failed to verify renewal (old secret still present)" >&2
          renew_failed=1
        else
          echo "$c: renewed and applied: synapse and all active workers restarted with the new replication secret"
        fi ;;
      digest_key)
        if ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
          echo "error: $c: failed to verify renewal ($res); the old value may still be in use" >&2
          renew_failed=1
        elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file DIGEST_KEY)"; then
          echo "error: $c: failed to verify renewal (old value still present); the old value may still be in use" >&2
          renew_failed=1
        else
          echo "$c: renewed and applied: config digests recalculated and services restarted with the new value (no direct reject probe)"
        fi ;;
      eigenmatrix_hs_token)
        if ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
          echo "error: $c: failed to verify renewal ($res); the old value may still be loaded" >&2
          renew_failed=1
        elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file EIGENMATRIX_HS_TOKEN)" "$SECRETS_DIR/appservices/$INTERNAL_REGISTRATION"; then
          echo "error: $c: failed to verify renewal (old value still present); the old value may still be loaded" >&2
          renew_failed=1
        else
          echo "$c: renewed and applied: synapse restarted with the new value (no direct reject probe)"
        fi ;;
      calls_hs_token)
        if ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
          echo "error: $c: failed to verify renewal ($res); the old value may still be loaded" >&2
          renew_failed=1
        elif ! res="$(renew_check_recreated lk-jwt "${OLD_CTR[lk-jwt]:-}" "${OLD_LABEL[lk-jwt]:-}")"; then
          echo "error: $c: failed to verify renewal ($res); the old value may still be loaded" >&2
          renew_failed=1
        elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file CALLS_HS_TOKEN)" "$SECRETS_DIR/appservices/$CALLS_REGISTRATION"; then
          echo "error: $c: failed to verify renewal (old value still present); the old value may still be loaded" >&2
          renew_failed=1
        else
          echo "$c: renewed and applied: synapse and lk-jwt restarted with the new value (no direct reject probe)"
        fi ;;
      webhooks_hs_token)
        if ! res="$(renew_check_recreated synapse "${OLD_CTR[synapse]:-}" "${OLD_LABEL[synapse]:-}")"; then
          echo "error: $c: failed to verify renewal ($res); the old value may still be loaded" >&2
          renew_failed=1
        elif ! res="$(renew_check_recreated hookshot "${OLD_CTR[hookshot]:-}" "${OLD_LABEL[hookshot]:-}")"; then
          echo "error: $c: failed to verify renewal ($res); the old value may still be loaded" >&2
          renew_failed=1
        elif ! renew_old_absent "${OLD_VAL[$c]:-}" "$(secret_file WEBHOOKS_HS_TOKEN)" "$SECRETS_DIR/appservices/$WEBHOOKS_REGISTRATION"; then
          echo "error: $c: failed to verify renewal (old value still present); the old value may still be loaded" >&2
          renew_failed=1
        else
          echo "$c: renewed and applied: synapse and hookshot restarted with the new value (no direct reject probe)"
        fi ;;
    esac
  done

  OLD_VAL=(); OLD_AS=(); OLD_HS=(); OLD_LK_KEY=""; OLD_LK_SECRET=""
  [ "$renew_failed" = 0 ] || die "one or more renewal proofs failed (see above); an old credential may still be accepted"
}

secrets_off() {
  [ $# = 0 ] || die "usage: eigenmatrix secrets off"
  store_on || { info "the secrets are not kept encrypted; nothing to do"; return 0; }
  check_tools
  SECRETS_MAY_UNLOCK=1
  ensure_secrets
  local running=0 tmp name
  ! stack_running || running=1
  # A leftover readable folder is the same as the open one (plain_leftover).
  [ -z "$PLAIN_LEFT" ] || { rm -rf -- "$SECRETS_HOME"; PLAIN_LEFT=""; }
  [ ! -e "$SECRETS_HOME" ] || die "$SECRETS_HOME is in the way; move it away and run this again"
  mkdir -p "$(dirname "$SECRETS_HOME")" || die "cannot create $(dirname "$SECRETS_HOME")"
  tmp="$(mktemp -d "$(dirname "$SECRETS_HOME")/.$(basename "$SECRETS_HOME").plain.XXXXXX")" || die "cannot write next to $SECRETS_HOME"
  tar_copy "$SECRETS_RUNTIME" "$tmp" && rm -f "$tmp/$STORE_STATE" "$tmp/$STORE_RECIPIENTS" && chmod 700 "$tmp" \
    || { rm -rf -- "$tmp"; die "could not copy the secrets to $SECRETS_HOME; nothing was changed"; }
  if [ "$(store_digest "$tmp" plain)" != "$(store_digest "$SECRETS_RUNTIME" plain)" ] || ! sync -f "$tmp"; then
    rm -rf -- "$tmp"; die "the readable copy of the secrets did not come out the same; nothing was changed"
  fi
  mv -T "$tmp" "$SECRETS_HOME" || { rm -rf -- "$tmp"; die "cannot move the secrets to $SECRETS_HOME; nothing was changed"; }
  rm -f "$SECRETS_STORE" || die "could not remove $SECRETS_STORE"
  sync "$(dirname "$SECRETS_STORE")" 2>/dev/null || true
  for name in SECRETS_IDENTITY SECRETS_IDENTITY_COMMAND; do
    [ -n "${!name}" ] || continue
    case "$(setting_source "$name")" in "$CONFIG_FILE") config_put "$name" "" ;; *) warn "$name is set in $(setting_source "$name"); unset it there" ;; esac
  done
  SECRETS_DIR="$SECRETS_HOME"
  info "the secrets are readable files in $SECRETS_HOME again, not encrypted on disk"
  if [ "$running" = 1 ]; then
    info "starting the services that read secrets again, from that folder (each once)"
    cmd_up
  elif initialised; then
    prepare
  fi
  runtime_unmount
  echo "Backups made while they were encrypted hold the encrypted store: keep its key as long as you keep them."
}

# One line for status.
status_secrets() {
  if store_on; then
    echo "secrets                 encrypted on disk; open in memory at $SECRETS_RUNTIME$([ "$(state_get noswap)" = yes ] || echo ' (may be swapped)')"
    ! store_ahead || echo "                        not saved: $(store_ahead_words)"
  else
    echo "secrets                 readable files on disk ('eigenmatrix secrets enable' keeps them encrypted, open in memory only)"
  fi
}

