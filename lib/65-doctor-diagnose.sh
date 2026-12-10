# shellcheck shell=bash
# ------------------------------------------------ Unraid Appdata Backup ----
#
# Unraid's "Appdata Backup" plugin (appdata.backup) backs up every container
# it finds, this stack's included, unless told otherwise: by default it stops
# each one, archives the folders it mounts and starts it again, one after the
# other. For this stack that means the database stopped under a running
# homeserver, archives of different moments, and not all of the secrets
# folder and no versions.lock (no container mounts them, or only some of the
# secrets), so 'eigenmatrix restore' cannot use them. The arrangement that works is in docs/unraid.md#backups: the hook
# contrib/unraid/appdata-backup-hook.sh as the plugin's pre-backup script
# (it runs 'eigenmatrix backup' into the plugin's backup set) and as its
# pre-container-backup script (it has the plugin leave this stack's containers
# alone). This only reads the plugin's own config file, and never changes it.

AB_HOOK_NAME=appdata-backup-hook.sh

# The plugin's settings as key=value lines, nested keys joined with dots;
# nothing when its config file is missing or cannot be read.
ab_settings() {
  local f="${EIGENMATRIX_APPDATA_BACKUP_CONFIG:-/boot/config/plugins/appdata.backup/config.json}"
  [ -r "$f" ] || return 0
  if command -v jq >/dev/null 2>&1; then
    jq -r 'paths(scalars) as $p | "\($p | map(tostring) | join("."))=\(getpath($p) | tostring | gsub("[\r\n]"; " "))"' "$f" 2>/dev/null || true
  elif command -v php >/dev/null 2>&1; then   # always there on Unraid
    php -r '
      function f($v, $k) { if (is_array($v)) { foreach ($v as $a => $b) f($b, $k === "" ? "$a" : "$k.$a"); }
        elseif ($v !== null) echo $k, "=", preg_replace("/[\r\n]/", " ", is_bool($v) ? ($v ? "true" : "false") : (string)$v), "\n"; }
      $c = json_decode((string)@file_get_contents($argv[1]), true); if (is_array($c)) f($c, "");' "$f" 2>/dev/null || true
  fi
}

# What the plugin will do with this stack's containers. Sets AB_FOUND (1 if
# its config file was read), AB_METHOD (its Backup type), AB_SCHEDULE,
# AB_PRE_BACKUP (its pre-backup script), AB_HOOKED (1 if its
# pre-container-backup script is this tool's hook) and, as space-separated
# container names: AB_NAMES (all of this stack's), AB_TOUCHED (those it stops
# and archives), AB_UPDATE (those set to update after backup). AB_GROUPS
# lists the groups of those in AB_TOUCHED; AB_UNGROUPED those in none.
ab_scan() {
  AB_FOUND=0; AB_NAMES=""; AB_TOUCHED=""; AB_UPDATE=""; AB_GROUPS=""; AB_UNGROUPED=""; AB_HOOKED=0
  local s name group
  s="$(ab_settings)"
  [ -n "$s" ] || return 0
  AB_FOUND=1
  ab_get() { local l; while IFS= read -r l; do [[ $l == "$1="* ]] && { echo "${l#*=}"; return 0; }; done <<<"$s"; return 0; }
  # As the plugin works it out: the container's own value; if that is empty,
  # the default from its Settings tab; failing that, its built-in default.
  ab_value() { # <container> <setting> <built-in default>
    local v; v="$(ab_get "containerSettings.$1.$2")"
    [ -n "$v" ] || v="$(ab_get "defaults.$2")"
    echo "${v:-$3}"
  }
  AB_METHOD="$(ab_get backupMethod)"; [ -n "$AB_METHOD" ] || AB_METHOD=oneAfterTheOther
  AB_SCHEDULE="$(ab_get backupFrequency)"; [ -n "$AB_SCHEDULE" ] || AB_SCHEDULE=disabled
  AB_PRE_BACKUP="$(ab_get preBackupScript)"
  ! ab_hook_is "$(ab_get preContainerBackupScript)" || AB_HOOKED=1
  command -v docker >/dev/null 2>&1 || return 0
  AB_NAMES="$(docker ps -a --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" --format '{{.Names}}' 2>/dev/null | sort | words)"
  for name in $AB_NAMES; do
    [ "$(ab_value "$name" updateContainer no)" != yes ] || AB_UPDATE="$AB_UPDATE $name"
    [ "$(ab_value "$name" skip no)" != yes ] && [ "$AB_HOOKED" = 0 ] || continue
    AB_TOUCHED="$AB_TOUCHED $name"
    group="$(ab_get "containerSettings.$name.group")"; group="${group//[^A-Za-z0-9_]/}"
    if [ -z "$group" ]; then AB_UNGROUPED="$AB_UNGROUPED $name"
    else case " $AB_GROUPS " in *" $group "*) ;; *) AB_GROUPS="$AB_GROUPS $group" ;; esac; fi
  done
  AB_UPDATE="${AB_UPDATE# }"; AB_TOUCHED="${AB_TOUCHED# }"; AB_UNGROUPED="${AB_UNGROUPED# }"; AB_GROUPS="${AB_GROUPS# }"
  return 0
}

ab_hook_is() { [ "$(basename "${1}_")" = "${AB_HOOK_NAME}_" ]; }

# One line for status, only when the plugin backs up this stack's containers
# itself.
status_appdata_backup() {
  ab_scan
  [ -n "$AB_TOUCHED" ] && [ "$AB_METHOD" != flashOnly ] || return 0
  echo "backups                 Unraid's Appdata Backup plugin stops and archives this stack's containers itself; see 'eigenmatrix doctor'"
}

# What ab_scan found, for doctor: hints, never a failure.
doctor_appdata_backup() {
  ab_scan
  [ "$AB_FOUND" = 1 ] && [ -n "$AB_NAMES" ] || return 0
  local n how
  echo
  CK_SECTION=appdata-backup
  echo "Unraid's Appdata Backup plugin (its settings, read only):"
  if [ "$AB_METHOD" = flashOnly ]; then
    ck ok appdata-method "its Backup type is Flash only, so it does not touch this stack"
    ! ab_hook_is "$AB_PRE_BACKUP" || ck hint appdata-flash-hook "with Flash only its pre-backup script does not run, so it makes no 'eigenmatrix backup' either"
    return 0
  fi
  if [ -n "$AB_TOUCHED" ]; then
    n="$(wc -w <<<"$AB_TOUCHED" | tr -d ' ')"
    if [ "$AB_METHOD" = stopAll ]; then
      how="with every other container: the whole server is down while it archives"
    elif [ -z "$AB_UNGROUPED" ] && [ "$(wc -w <<<"$AB_GROUPS" | tr -d ' ')" = 1 ]; then
      how="together (group $AB_GROUPS): the whole server is down while it archives"
    else
      how="one at a time while the rest keeps running: the database stops under a running homeserver"
    fi
    ck hint appdata-containers "it stops and archives $n of this stack's containers itself, $how." \
      "Its archives lack versions.lock and part of the secrets, so 'eigenmatrix restore' cannot use them." \
      "Fix: make this its Pre-backup script and its Pre-container-backup script:" \
      "  $SELF_DIR/contrib/unraid/$AB_HOOK_NAME" \
      "See docs/unraid.md#backups"
  elif [ "$AB_HOOKED" = 1 ]; then
    ck ok appdata-containers "it leaves this stack's containers alone (its pre-container-backup script is Eigenmatrix's hook)"
  else
    ck ok appdata-containers "it leaves this stack's containers alone (each is set to Skip)"
  fi
  if ab_hook_is "$AB_PRE_BACKUP"; then
    if [ "$AB_SCHEDULE" = disabled ]; then
      ck hint appdata-pre-backup "its pre-backup script runs 'eigenmatrix backup', but its Scheduled Backup Frequency is Disabled"
    else
      ck ok appdata-pre-backup "its pre-backup script runs 'eigenmatrix backup' into each of its backup sets ($AB_SCHEDULE)"
    fi
  elif [ -z "$AB_TOUCHED" ]; then
    ck note appdata-pre-backup "it does not back up this server: make $AB_HOOK_NAME its Pre-backup script too, or run" \
      "'eigenmatrix backup' on a schedule of its own. See docs/unraid.md#backups"
  fi
  if [ -n "$AB_UPDATE" ] && [ -n "$AB_TOUCHED" ]; then
    ck note appdata-update "'Update container after backup?' is Yes for them. Unraid updates only containers made from" \
      "its templates, so it never updates these (versions.lock stays in charge)."
  fi
  return 0
}

# Backups and their encryption: one line for status, for as long as backups
# are not encrypted or no key has been shown to open one.
status_backups() {
  local last
  status_backup_record
  status_backup_state
  backup_marker_status
  if [ -z "$BACKUP_ENCRYPT_TO" ] && store_on; then
    echo "backups                 encrypted to the secrets' key (no backup key of their own: 'eigenmatrix backup-key create')"
    return 0
  fi
  if [ -z "$BACKUP_ENCRYPT_TO" ]; then
    bk_encryption_declined && return 0
    echo "backups                 not encrypted: each archive holds every secret readable ('eigenmatrix backup-key create' turns it on)"
    return 0
  fi
  last="$(bk_last_check)"
  if [ -n "$last" ]; then
    echo "backups                 encrypted to $(backup_recipients | wc -l | tr -d ' ') key(s); a key last opened one on ${last%% *}"
  else
    echo "backups                 encrypted, but no key has been shown to open one yet: run 'eigenmatrix backup-key check'"
  fi
}

# The same for doctor, with what is worth fixing: hints, and a failure only
# when the last backup failed (doctor_backup_record).
doctor_backups() {
  local where plain last
  echo
  CK_SECTION=backups
  echo "Backups (BACKUP_DIR $BACKUP_DIR):"
  doctor_backup_record
  doctor_backup_state
  backup_marker_doctor
  if [ -z "$BACKUP_ENCRYPT_TO" ] && store_on; then
    ck ok backup-encrypted "backups are encrypted to the key of the secrets store, as the secrets are kept encrypted"
    ck hint backup-own-key "they have no key of their own: whoever has the secrets' key (on this server, if it starts" \
      "unattended) opens every backup. 'eigenmatrix backup-key create' gives them one, kept elsewhere"
    plain="$(plain_archives "$BACKUP_DIR")"
    [ "$plain" = 0 ] || ck hint backup-plain-archives "$plain archive(s) in BACKUP_DIR are not encrypted and hold every secret: delete them, or 'eigenmatrix backup encrypt <archive>' once backups have a key"
    return 0
  fi
  if [ -z "$BACKUP_ENCRYPT_TO" ]; then
    bk_encryption_declined && return 0
    ck hint backup-encrypted "backups are not encrypted: each archive holds the signing key, every password and the" \
      "bridges' logins in readable form. 'eigenmatrix backup-key create' encrypts them from the" \
      "next one on (docs/backups.md)"
    return 0
  fi
  ck ok backup-encrypted "backups are encrypted to $(backup_recipients | wc -l | tr -d ' ') key(s)"
  last="$(bk_last_check)"
  if [ -n "$last" ]; then
    ck ok backup-key-checked "a key opened ${last#* } completely (${last%% *})"
  else
    ck hint backup-key-checked "no key has been shown to open a backup encrypted to the current keys. After a backup, run" \
      "'eigenmatrix backup-key check' with the private key you keep, so a lost key shows now, not at restore"
  fi
  if [ -n "$BACKUP_IDENTITY" ]; then
    where="$(identity_place_problem "$BACKUP_IDENTITY")"
    [ -z "$where" ] || ck hint backup-identity-place "the private key BACKUP_IDENTITY ($BACKUP_IDENTITY) is $where: it is copied along with what it protects; move it"
    [ -r "$BACKUP_IDENTITY" ] || ck hint backup-identity-readable "the private key BACKUP_IDENTITY ($BACKUP_IDENTITY) cannot be read"
  fi
  plain="$(plain_archives "$BACKUP_DIR")"
  [ "$plain" = 0 ] || ck hint backup-plain-archives "$plain archive(s) in BACKUP_DIR are not encrypted and hold every secret: delete them, or 'eigenmatrix backup encrypt <archive>'"
  return 0
}

# ------------------------------------------------- the code eigenmatrix runs ----
#
# Whoever runs eigenmatrix also runs the rest of its checkout (the Unraid backup
# hook; git runs what is in .git/hooks) and the settings files, which bash
# reads as part of this script. A user who can change any of them can run
# commands as whoever runs eigenmatrix: root, on most installs. A checkout that
# every user can change usually comes from git run under umask 0000 (Unraid's
# root shell has it, so every clone and pull does it again). As root,
# eigenmatrix takes that write access away itself when every such path is
# root's own (code_tighten) and says so once; it refuses when one belongs to
# another user or cannot be tightened. It warns when only a group can change
# them (or when it runs as another user), and says how to fix it.

# One line per such path: "others <path>" (every user can change it) or
# "group <path>" (the members of its group can; the root group is left out),
# and, run as root, "foreign <path>" for what in .tools (programs eigenmatrix
# fetched as root and runs) belongs to another user, and "owner <path>" for
# a settings file (or the copy restore keeps beside one, which becomes the
# file when renamed), anything in custom/ (it decides what the homeserver
# runs) or a file of the checkout that git tracks (every file when it is not a git
# checkout) that belongs to another user: its owner can change it whatever
# its mode says.
# The data and backup folders are left out: eigenmatrix looks after those.
code_exposure() {
  local f d
  if [ "$(id -u)" = 0 ]; then
    [ ! -d "$AGE_TOOLS_DIR" ] || find "$AGE_TOOLS_DIR" ! -user 0 -printf 'foreign %p\0' 2>/dev/null | owner_confirm || true
    code_owners
  fi
  find "$SELF_DIR" \( -path "$SELF_DIR/data" -o -path "$SELF_DIR/backups" -o -path "${DATA_DIR:-$SELF_DIR/data}" \
       -o -path "${BACKUP_DIR:-$SELF_DIR/backups}" -o -name media_store -o -name pgdata \) -prune \
    -o ! -type l \( -perm -0002 -printf 'others %p\n' -o -perm -0020 ! -group 0 -printf 'group %p\n' \) 2>/dev/null || true
  for f in "$CONFIG_FILE" "$INTEGRATIONS_FILE" "$CONFIG_FILE.from-backup" "$INTEGRATIONS_FILE.from-backup"; do
    case "$f" in "$SELF_DIR"/*) continue ;; esac
    for d in "$f" "$(dirname "$f")"; do
      [ -e "$d" ] || continue
      # A sticky folder (such as /tmp) lets nobody replace another's file.
      find "$d" -maxdepth 0 ! -type l ! -perm -1000 \( -perm -0002 -printf 'others %p\n' -o -perm -0020 ! -group 0 -printf 'group %p\n' \) 2>/dev/null || true
    done
  done
  # custom/, when it is not in the checkout (whose every file is looked at
  # above): itself and everything in it, and the same for the copy restore
  # keeps beside it (custom.from-backup/), which becomes custom/ when renamed.
  case "$CUSTOM_DIR" in "$SELF_DIR"/*) ;; *)
    for d in "$CUSTOM_DIR" "$CUSTOM_DIR.from-backup"; do
      [ ! -e "$d" ] || find "$d" ! -type l \( -perm -0002 -printf 'others %p\n' -o -perm -0020 ! -group 0 -printf 'group %p\n' \) 2>/dev/null || true
    done ;;
  esac
}

# The "owner <path>" lines of code_exposure (run as root): whatever another
# user owns among the settings files (and the .from-backup copies restore
# keeps of them) and the folders that hold them, custom/ and everything in it (and in custom.from-backup/), the script, the
# checkout's folders (the data and backup folders left out), contrib/, the
# files git tracks, and git's own folders with everything in them (a
# worktree's and the repository's it shares), whose index says which files
# are tracked. Outside a git checkout: the script, the folders and contrib/.
code_owners() {
  local f d
  {
    for f in "$CONFIG_FILE" "$INTEGRATIONS_FILE" "$CONFIG_FILE.from-backup" "$INTEGRATIONS_FILE.from-backup" \
             "$(dirname "$CONFIG_FILE")" "$(dirname "$INTEGRATIONS_FILE")" \
             "$EIGENMATRIX_SCRIPT"; do
      [ ! -e "$f" ] && [ ! -L "$f" ] || find "$f" -maxdepth 0 ! -user 0 -printf 'owner %p\0' 2>/dev/null || true
    done
    for d in "$CUSTOM_DIR" "$CUSTOM_DIR.from-backup" "$SELF_DIR/contrib" "$SELF_DIR/lib"; do
      [ ! -e "$d" ] && [ ! -L "$d" ] || find "$d" ! -user 0 -printf 'owner %p\0' 2>/dev/null || true
    done
    find "$SELF_DIR" \( -path "$SELF_DIR/data" -o -path "$SELF_DIR/backups" -o -path "${DATA_DIR:-$SELF_DIR/data}" \
         -o -path "${BACKUP_DIR:-$SELF_DIR/backups}" -o -path "$AGE_TOOLS_DIR" -o -path "$SELF_DIR/.git" \
         -o -name media_store -o -name pgdata \) -prune -o -type d ! -user 0 -printf 'owner %p\0' 2>/dev/null || true
    if command -v git >/dev/null 2>&1 && [ -e "$SELF_DIR/.git" ]; then
      [ ! -e "$SELF_DIR/.git" ] || find "$SELF_DIR/.git" ! -user 0 -printf 'owner %p\0' 2>/dev/null || true
      while IFS= read -r d; do
        [ -n "$d" ] || continue
        case "$d" in /*) ;; *) d="$SELF_DIR/$d" ;; esac
        [ ! -d "$d" ] || find "$d" ! -user 0 -printf 'owner %p\0' 2>/dev/null || true
      done < <("${CODE_GIT[@]}" rev-parse --absolute-git-dir --git-common-dir </dev/null 2>/dev/null || true)
      while IFS= read -r -d '' d; do
        [ "${d%% *}" = 0 ] || printf 'owner %s/%s\0' "$SELF_DIR" "${d#* }"
      done < <("${CODE_GIT[@]}" ls-files -z </dev/null 2>/dev/null | (cd -P -- "$SELF_DIR" && xargs -0 -r stat --printf '%u %n\0' -- 2>/dev/null) || true)
    fi
  } | owner_confirm
  return 0
}

# Of the "<tag> <path>" records on standard input, each ended by NUL (find
# ! -user 0 -printf '<tag> %p\0': a name may hold a newline), those whose
# path another user owns when looked at again, as lines; each path once.
# find takes a file it has listed but cannot look at (gone meanwhile, as
# git's lock and temporary files often are) for one that is not root's:
# such a path is dropped here, and so is one that is root's by now (a name
# made again).
owner_confirm() {
  local line tag p paths=() u n
  declare -A tag_of=()
  while IFS= read -r -d '' line; do
    tag="${line%% *}"; p="${line#* }"
    [ -n "$p" ] && [ -z "${tag_of[$p]+x}" ] || continue
    tag_of["$p"]="$tag"; paths+=("$p")
  done
  [ ${#paths[@]} -gt 0 ] || return 0
  # (lstat, as find did; one stat for them all, its answers ended by NUL.)
  while IFS= read -r -d '' line; do
    u="${line%% *}"; n="${line#* }"
    [ "$u" != 0 ] && [ -n "${tag_of[$n]+x}" ] || continue
    printf '%s %s\n' "${tag_of[$n]}" "$n"
  done < <(printf '%s\0' "${paths[@]}" | xargs -0 -r stat --printf '%u %n\0' -- 2>/dev/null)
  return 0
}

# The command that takes write access away from group and others: <paths>,
# one per line.
exposure_fix() {
  local p out="" whole=0
  while IFS= read -r p; do
    case "$p" in
      "$SELF_DIR"|"$SELF_DIR"/*) whole=1 ;;
      ?*) out="$out && chmod go-w $(printf '%q' "$p")" ;;
    esac
  done <<<"$1"
  [ "$whole" = 0 ] || out="chmod -R go-w $(printf '%q' "$SELF_DIR")$out"
  echo "${out# && }"
}

# Take write access away from group and others on <paths> (one per line),
# all of them or none: each must be this user's own and not a link. The
# settings files get 600, as they may hold passwords. The work is done by
# svc_helper, as this user, from the folder it is in: each path is opened by
# name and checked through its descriptor (and its owner again) before its
# mode is changed through it, so a link swapped in meanwhile is never
# followed. A path that is gone by the time it is reached (a lock file git
# renamed away) is skipped. Sets CODE_TIGHTENED (how many changed), or, when
# it returns 1, CODE_REFUSED (why not: never empty).
CODE_TIGHTENED=0; CODE_REFUSED=""
code_tighten() { # <paths>
  local p t m h me rel inner="" outer=() out rc=0 u
  me="$(id -u)"; CODE_TIGHTENED=0; CODE_REFUSED=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -L "$p" ]; then CODE_REFUSED+=$'\n'"    $p is a symbolic link"
    elif ! u="$(stat -c %u -- "$p" 2>/dev/null)"; then
      [ ! -e "$p" ] || CODE_REFUSED+=$'\n'"    $p cannot be looked at (stat fails)"
    elif [ "$u" != "$me" ]; then
      CODE_REFUSED+=$'\n'"    $p belongs to user $u, not to $me"
    fi
  done <<<"$1"
  [ -z "$CODE_REFUSED" ] || return 1
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -d "$p" ]; then t=d; else t=f; fi
    m=7755; h=cap
    [ "$p" != "$CONFIG_FILE" ] && [ "$p" != "$INTEGRATIONS_FILE" ] || { m=600; h=set; }
    case "$p" in
      "$SELF_DIR"/*) rel="${p#"$SELF_DIR"/}"; inner+="$t $m $h $rel"$'\n' ;;
      *) outer+=("$p" "$t $m $h $(basename "$p")") ;;
    esac
  done <<<"$1"
  # The checkout in one go, from its folder; anything else (the checkout
  # itself, settings files kept outside it, their folders) from its own.
  [ -z "$inner" ] || outer=("$SELF_DIR/." "$inner" ${outer[@]+"${outer[@]}"})
  while [ ${#outer[@]} -gt 0 ]; do
    p="${outer[0]}"
    out="$(printf '%s\n' "${outer[1]}" | ( cd -P -- "$(dirname "$p")" 2>/dev/null || { echo "cannot open $(dirname "$p")"; exit 4; }
            exec timeout 600 env -i PATH="$PATH" LC_ALL=C bash --noprofile --norc \
              -c "$(declare -f svc_helper)"'; svc_helper "$@"' svc_helper perms "$(dirname "$p")" "$me" . ))" || rc=$?
    if [ "$rc" != 0 ]; then
      # The helper's last line is its reason; it has none when it was stopped.
      out="$(tail -n1 <<<"$out")"
      if [ -z "${out//[[:space:]]/}" ]; then
        if [ "$rc" = 124 ]; then out="changing the modes under $(dirname "$p") took more than 10 minutes and was stopped"
        else out="changing the modes under $(dirname "$p") stopped (exit code $rc) without saying why"; fi
      fi
      CODE_REFUSED=$'\n'"    $out"; return 1
    fi
    [ -z "$out" ] || CODE_TIGHTENED=$((CODE_TIGHTENED + $(wc -l <<<"$out")))
    outer=("${outer[@]:2}")
  done
}

# git on the checkout eigenmatrix runs from. Only its plumbing is used, with
# filters, hooks and the file system monitor off, so nothing the repository's
# own configuration names is run (as root, maybe); it never asks and gives up
# after a minute.
CODE_GIT=(env -i PATH="$PATH" HOME=/nonexistent GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
          GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0 GIT_PAGER=cat timeout 60 git -C "$SELF_DIR"
          -c core.fsmonitor=false -c core.hooksPath=/dev/null -c core.fileMode=false
          -c "safe.directory=$SELF_DIR" --no-pager)

# The checkout's files that differ from its commit (HEAD: its tree, not the
# index, which is a file in the open checkout too) or are missing, one per
# line; then, unless 'tracked' is given, its untracked files that can be run.
# Returns 1 when it is not a git checkout (or git is missing), 2 when git
# could not read it.
code_changed() { # [tracked]
  local mode type hash path tree others p now files=() hashes=() got=() i
  command -v git >/dev/null 2>&1 && [ -e "$SELF_DIR/.git" ] || return 1
  tree="$("${CODE_GIT[@]}" ls-tree -r -z --full-tree HEAD </dev/null 2>/dev/null | tr '\0' '\n')" || return 2
  if [ "${1:-}" != tracked ]; then
    others="$("${CODE_GIT[@]}" ls-files -z --others --exclude-standard </dev/null 2>/dev/null | tr '\0' '\n')" || return 2
  fi
  while IFS=$'\t' read -r mode path; do
    [ -n "$path" ] || continue
    read -r mode type hash <<<"$mode"
    p="$SELF_DIR/$path"
    case "$mode" in
      160000) continue ;;
      120000) if [ -L "$p" ]; then now="$(printf '%s' "$(readlink "$p")" | "${CODE_GIT[@]}" hash-object --stdin 2>/dev/null)" || now=""
              else now=""; fi
              [ "$now" = "$hash" ] || echo "$path" ;;
      # (Files are hashed together, below: one git for all of them. git reads
      # that list a line at a time, drops a carriage return at the end and
      # unquotes a leading '"': a name with a control character or that quote
      # is hashed on its own.)
      *) if [ ! -f "$p" ] || [ -L "$p" ]; then echo "$path"
         elif [[ $path == *[[:cntrl:]]* || $path == '"'* ]]; then
           now="$("${CODE_GIT[@]}" hash-object --no-filters -- "$p" </dev/null 2>/dev/null)" || now=""
           [ "$now" = "$hash" ] || echo "$path"
         else files+=("$path"); hashes+=("$hash"); fi ;;
    esac
  done <<<"$tree"
  if [ ${#files[@]} -gt 0 ]; then
    mapfile -t got < <(for p in "${files[@]}"; do printf '%s/%s\n' "$SELF_DIR" "$p"; done | "${CODE_GIT[@]}" hash-object --no-filters --stdin-paths 2>/dev/null)
    for i in "${!files[@]}"; do [ "${got[i]:-}" = "${hashes[i]}" ] || echo "${files[i]}"; done
  fi
  [ "${1:-}" != tracked ] || return 0
  while IFS= read -r path; do
    [ -n "$path" ] && [ -f "$SELF_DIR/$path" ] && [ -x "$SELF_DIR/$path" ] && echo "$path (untracked, can be run)"
  done <<<"$others"
  return 0
}

# When the checkout was found open: what may have been changed meanwhile,
# for the one line that says so (code_changed).
code_git_changes() {
  local out rc=0 changed=()
  out="$(code_changed)" || rc=$?
  case "$rc" in
    1) echo "It is not a git checkout (or git is missing), so eigenmatrix could not compare it with a commit."; return 0 ;;
    2) echo "git could not read the checkout, so eigenmatrix could not compare it with its commit."; return 0 ;;
  esac
  [ -z "$out" ] || mapfile -t changed <<<"$out"
  if [ ${#changed[@]} = 0 ]; then
    echo "No tracked file differs from the commit."
  else
    echo "These differ from the commit; check them with git diff HEAD: $(printf '%s, ' "${changed[@]:0:10}" | sed 's/, $//')$([ ${#changed[@]} -le 10 ] || echo ", ... (${#changed[@]} in all)")."
  fi
}

# The commit of the git checkout eigenmatrix runs from, with +changes when a
# tracked file differs from it; nothing outside a checkout or without git.
tool_commit() {
  local commit out
  command -v git >/dev/null 2>&1 && [ -e "$SELF_DIR/.git" ] || return 0
  commit="$("${CODE_GIT[@]}" rev-parse --short HEAD </dev/null 2>/dev/null)" && [ -n "$commit" ] || return 0
  # (git could not read the checkout: whether it changed is not known.)
  if out="$(code_changed tracked)"; then [ -z "$out" ] || commit="$commit+changes"
  else commit="$commit+unknown"; fi
  echo "$commit"
}

# 'eigenmatrix <version>', and the commit (tool_commit): what 'eigenmatrix
# version' prints, and status and doctor first.
tool_version() {
  local commit; commit="$(tool_commit)"
  echo "eigenmatrix $EIGENMATRIX_VERSION${commit:+ ($commit)}"
}

# Stops when code_exposure found programs in .tools of another user.
code_foreign_die() { # <code_exposure lines>
  local foreign n
  foreign="$(sed -n 's/^foreign //p' <<<"$1")"
  if [ -n "$foreign" ]; then
    die "eigenmatrix runs as root, but these programs it fetched into $AGE_TOOLS_DIR (and runs as root) belong to another user, who can change them:
$(head -3 <<<"$foreign" | sed 's/^/    /')
  Look at them before going on; if you did not put them there, remove $AGE_TOOLS_DIR (eigenmatrix fetches age again when it needs it). See docs/security.md."
  fi
  # A settings file, something in custom/ or a file or folder of the
  # checkout or of git that belongs to another user (code_owners).
  foreign="$(sed -n 's/^owner //p' <<<"$1")"
  [ -n "$foreign" ] || return 0
  n="$(wc -l <<<"$foreign")"
  local what="eigenmatrix runs as root, but $n of the files and folders it runs as code or reads its settings from (this script, its checkout and git's folders, the settings files and their folders, custom/) belong to another user, who can change them whatever their mode, for example:
$(head -3 <<<"$foreign" | while IFS= read -r f; do echo "    $f (user $(stat -c %u -- "$f" 2>/dev/null || echo '?'))"; done)
  Whoever changes one of them runs commands as root through eigenmatrix."
  local shared; shared="$(owner_shared "$foreign")"
  if [ -n "$shared" ]; then
    die "$what
  They are on a network share ($shared) that gives root's files to another user (root squashing), so root cannot take them back from here. Move the checkout, the settings files and custom/ to a disk of this machine, or have the share keep root's files root's. See docs/security.md."
  fi
  die "$what Look at them before going on; if they are as they should be, give them to root:
    $(owner_fix "$foreign")
  See docs/security.md."
}

# The network file systems among <paths> (one per line), "<type> at <path>",
# comma-separated: there root may not be able to own a file (NFS and SMB
# shares map root to another user unless told not to).
owner_shared() {
  local p t out=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    t="$(stat -f -c %T -- "$p" 2>/dev/null)" || continue
    case "$t" in nfs*|cifs|smb*|9p|fuse.sshfs|ceph|afs) out="${out:+$out, }$t at $p"; break ;; esac
  done <<<"$1"
  echo "$out"
}

# The command that gives <paths> (one per line) to root, so that it really
# closes the gap: the checkout as a whole (its data and backup folders left
# out: their folders belong to the services' user), git's shared folder as a
# whole when it is elsewhere, custom/ as a whole (custom.from-backup/ too),
# anything else by name.
owner_fix() {
  local p out="" names="" inside=0 custom=0 kept=0 gits="" d g
  while IFS= read -r p; do
    case "$p" in
      "$CUSTOM_DIR"|"$CUSTOM_DIR"/*) custom=1 ;;
      "$CUSTOM_DIR.from-backup"|"$CUSTOM_DIR.from-backup"/*) kept=1 ;;
      "$SELF_DIR"|"$SELF_DIR"/*) inside=1 ;;
      ?*) d=""
          while IFS= read -r g; do
            case "$g" in /*) ;; *) g="$SELF_DIR/$g" ;; esac
            case "$p" in "$g"|"$g"/*) d="$g" ;; esac
          done < <("${CODE_GIT[@]}" rev-parse --git-common-dir </dev/null 2>/dev/null || true)
          if [ -n "$d" ]; then case " $gits " in *" $d "*) ;; *) gits="$gits $d" ;; esac
          else names="$names $(printf '%q' "$p")"; fi ;;
    esac
  done <<<"$1"
  if [ "$inside" = 1 ]; then
    out="find $(printf '%q' "$SELF_DIR") \\( -path $(printf '%q' "${DATA_DIR:-$SELF_DIR/data}") -o -path $(printf '%q' "${BACKUP_DIR:-$SELF_DIR/backups}") \\) -prune -o -exec chown -h root: {} +"
  fi
  for d in $gits; do out="$out && chown -Rh root: $(printf '%q' "$d")"; done
  [ "$custom" = 0 ] || out="$out && chown -Rh root: $(printf '%q' "$CUSTOM_DIR")"
  [ "$kept" = 0 ] || out="$out && chown -Rh root: $(printf '%q' "$CUSTOM_DIR.from-backup")"
  [ -z "$names" ] || out="$out && chown -h root:$names"
  echo "${out# && }"
}

# Before anything is read from the settings files. A command that only
# reads (CMD_READS_ONLY) reports, and changes nothing. As root, what every user can change is
# tightened, and the checkout looked at again: something else may write to
# it meanwhile (a git fetch, under umask 0000), and what that made is
# tightened too, up to 3 rounds in all. eigenmatrix goes on only when the last
# look finds nothing; after the third round it takes the checkout for one
# that something else keeps changing, and refuses.
check_code_exposure() {
  local lines others group n msg round=0 rounds=3 tightened=""
  lines="$(code_exposure)"
  code_foreign_die "$lines"
  others="$(sed -n 's/^others //p' <<<"$lines")"
  CODE_REFUSED=""
  if [ -n "$others" ] && [ "$(id -u)" = 0 ] && [ "$CMD_READS_ONLY" = 0 ]; then
    while [ -n "$others" ]; do
      if [ "$round" -ge "$rounds" ]; then
        CODE_REFUSED=$'\n'"    the checkout keeps being changed while eigenmatrix looks at it: after $round rounds of taking write
    access away, every user can again change $(head -1 <<<"$others")
    Something else is writing to it (a git pull or fetch?): let that finish, then run eigenmatrix again."
        break
      fi
      round=$((round + 1))
      code_tighten "$others" || break
      tightened+="$others"$'\n'
      lines="$(code_exposure)"; others="$(sed -n 's/^others //p' <<<"$lines")"
      code_foreign_die "$lines"
    done
    if [ -n "$tightened" ]; then
      n="$(sort -u <<<"$tightened" | grep -c .)"
      info "every user could change $n of the files and folders eigenmatrix runs as code (git run under umask 0000?): took that write access away (settings files: 600)$([ "$round" -le 1 ] || echo "; some of them appeared or changed while it did so, so something else is writing to the checkout")." \
        "$(code_git_changes) See docs/security.md"
    fi
  fi
  group="$(sed -n 's/^group //p' <<<"$lines")"
  if [ -n "$others" ]; then
    n="$(wc -l <<<"$others")"
    msg="every user on this machine can change $n of the files and folders eigenmatrix runs as code (this script, its checkout and its settings files), for example:
$(head -3 <<<"$others" | sed 's/^/    /')
  Whoever changes one of them runs commands as $(id -un) through eigenmatrix. This usually comes from
  cloning with umask 0000 (some systems give root's shell that umask)."
    if [ "$(id -u)" = 0 ] && [ "$CMD_READS_ONLY" = 1 ]; then
      die "eigenmatrix runs as root, but $msg
  A command that changes something ('eigenmatrix up', for one) takes that access away itself when all
  of them are root's own; 'eigenmatrix $1' only reads and changes nothing. See docs/security.md."
    fi
    msg="$msg Fix it with:
    $(exposure_fix "$others")
  See docs/security.md."
    if [ "$(id -u)" = 0 ]; then
      # (Every way here sets a reason; never a refusal without one.)
      [ -n "${CODE_REFUSED//[[:space:]]/}" ] || CODE_REFUSED=$'\n'"    eigenmatrix could not tell why (a bug in eigenmatrix: please report it)"
      die "eigenmatrix runs as root, but $msg
  eigenmatrix did not do this itself, because:$CODE_REFUSED"
    fi
    warn "$msg"
  fi
  if [ -n "$group" ] && [ "$(id -u)" = 0 ]; then
    n="$(wc -l <<<"$group")"
    warn "the members of a group can change $n of the files and folders eigenmatrix runs as root (for example $(head -1 <<<"$group")); to stop that: $(exposure_fix "$group")"
  fi
  return 0
}

# Hints about who can read or change what, for doctor (read only: nothing is
# changed, not even what 'up' would tighten). Adds to cmd_doctor's ok/bad
# counters: a FAIL only where another user can take over the server.
doctor_permissions() {
  local lines p m n f anc="" share
  CK_SECTION=permissions
  echo
  echo "Permissions (who else can read or change this server's files):"
  # What eigenmatrix keeps under DATA_DIR.
  if [ ! -d "$DATA_DIR" ]; then
    ck note perm-data-dir "$DATA_DIR does not exist yet"
  else
    SVC_SOFT=1
    perm_survey check
    # Read by eigenmatrix too, though not in PERMISSIONS: the database's version.
    if [ "$DATABASE" = bundled ] && postgres_needed; then
      svc_test "$DATA_DIR/postgres/pgdata/PG_VERSION" || { [ "$?" != 3 ] || PERM_BAD+=("$SVC_REFUSAL"); }
    fi
    SVC_SOFT=0
    if [ ${#PERM_BAD[@]} -gt 0 ]; then
      local items=()
      for p in "${PERM_BAD[@]}"; do items+=("  $p"); done
      ck FAIL perm-service-files "in the services' folders, eigenmatrix refuses (and every command but doctor stops at) what is not" \
        "the regular file or folder of the services' user it expects; a service, or someone, put these there:" "${items[@]}"
    fi
    local danger=()
    for p in DATA_DIR compose.yaml versions.lock versions.lock.previous; do
      f="$DATA_DIR/$p"; [ "$p" != DATA_DIR ] || f="$DATA_DIR"
      [ -e "$f" ] || continue
      m="$(stat -c %a "$f")"
      if [ -n "$(find "$f" -maxdepth 0 -perm -0002)" ]; then danger+=("$p ($m, writable by every user)"); fi
    done
    if [ ${#danger[@]} -gt 0 ]; then
      ck FAIL perm-data-writable "under $DATA_DIR: $(printf '%s; ' "${danger[@]}" | sed 's/; $//')." \
        "Whoever can change DATA_DIR, compose.yaml or versions.lock decides what runs as root on the" \
        "next start. 'eigenmatrix up' tightens them; see docs/security.md"
    fi
    if [ ${#PERM_LOOSE[@]} -gt 0 ]; then
      ck hint perm-data-dir "${#PERM_LOOSE[@]} path(s) under $DATA_DIR are not as eigenmatrix sets them; the next 'eigenmatrix up' (or any" \
        "other command but doctor) tightens them: $(printf '%s, ' "${PERM_LOOSE[@]:0:6}" | sed 's/, $//')$([ ${#PERM_LOOSE[@]} -le 6 ] || echo ", ...")"
    elif [ ${#PERM_BAD[@]} = 0 ]; then
      ck ok perm-data-dir "$DATA_DIR and what eigenmatrix keeps in it are as it sets them (docs/security.md)"
    fi
  fi
  # The code eigenmatrix runs: the checkout and the settings files.
  lines="$(code_exposure)"
  if grep -q '^others ' <<<"$lines"; then
    ck FAIL perm-code "every user can change code eigenmatrix runs: $(sed -n 's/^others //p' <<<"$lines" | head -3 | words)$([ "$(grep -c '^others ' <<<"$lines")" -le 3 ] || echo " ...")" \
      "Fix: $(exposure_fix "$(sed -n 's/^others //p' <<<"$lines")")"
  elif grep -q '^group ' <<<"$lines"; then
    n="$(grep -c '^group ' <<<"$lines")"
    ck hint perm-code "the members of a group can change $n of the files eigenmatrix runs as code (for example $(sed -n '1s/^group //p' <<<"$lines"))" \
      "To stop that: $(exposure_fix "$(sed -n 's/^group //p' <<<"$lines")")"
  else
    ck ok perm-code "only their owner can change eigenmatrix, its checkout and the settings files"
  fi
  for f in "$CONFIG_FILE" "$INTEGRATIONS_FILE"; do
    [ -f "$f" ] || continue
    if [ -n "$(find "$f" -maxdepth 0 -perm /044)" ]; then
      CK_SUBJECT="$f" ck hint perm-settings-readable "other users can read $f (mode $(stat -c %a "$f")), which may hold passwords: chmod 600 $(printf '%q' "$f")"
    fi
  done
  # The backups.
  if [ -d "$BACKUP_DIR" ] && [ -n "$(find "$BACKUP_DIR" -maxdepth 0 -perm /022)" ]; then
    ck hint perm-backup-dir "other users can change $BACKUP_DIR (mode $(stat -c %a "$BACKUP_DIR")): they could delete the archives or put" \
      "others in their place. If it is for these backups only: chmod 700 $(printf '%q' "$BACKUP_DIR")"
  fi
  # The folders above: in one that every user can change, a user can rename
  # DATA_DIR, the secrets folder or the checkout and put a folder of their
  # own in its place.
  for p in "$DATA_DIR" "$SECRETS_DIR" "$SELF_DIR"; do
    p="$(dirname "$p")"
    while :; do
      if [ -n "$(find "$p" -maxdepth 0 -perm -0002 ! -perm -1000 2>/dev/null)" ]; then
        case " $anc " in *" $p "*) ;; *) anc="$anc $p" ;; esac
      fi
      [ "$p" != / ] || break
      p="$(dirname "$p")"
    done
  done
  if [ -n "$anc" ]; then
    local more=()
    if [ -f /etc/unraid-version ] || [ -n "${EIGENMATRIX_UNRAID_SHARES:-}" ]; then
      more=("On Unraid, shares such as appdata are 777 nobody:users by design, so every user, and every"
        "container that runs as nobody:users with the share mounted, can do this. Keep such containers"
        "away from /mnt/user/appdata, and do not run Tools, New Permissions on appdata (it opens"
        "everything again and gives it to nobody, which eigenmatrix then refuses in its checkout).")
    fi
    ck hint perm-folders-above "every user can change these folders above DATA_DIR, SECRETS_DIR or the checkout:$anc" \
      "In such a folder anyone can rename one of those and put their own in its place." \
      "eigenmatrix cannot change that for you (other programs may rely on it). If nothing needs it," \
      "take write access away (chmod o-w <folder>), or move them somewhere that is not." ${more[@]+"${more[@]}"}
  fi
  # Unraid: whether the share is exported over the network.
  if [ -f /etc/unraid-version ] || [ -n "${EIGENMATRIX_UNRAID_SHARES:-}" ]; then
    for share in $(for p in "$DATA_DIR" "$SELF_DIR"; do
                     case "$p" in /mnt/*/*/*) echo "$p" | cut -d/ -f4 ;; esac
                   done | sort -u); do
      doctor_unraid_share "$share"
    done
  fi
}

# What Unraid's settings for one share say about its export (SMB and NFS),
# read from its file under /boot/config/shares; only the export settings
# are shown.
doctor_unraid_share() { # <share>
  local cfg="${EIGENMATRIX_UNRAID_SHARES:-/boot/config/shares}/$1.cfg" smb nfs sec
  if [ ! -r "$cfg" ]; then
    CK_SUBJECT="$1" ck note unraid-share-settings "could not read the settings of share '$1' ($cfg; run doctor as root). Check in the web" \
      "interface: Shares, $1, SMB and NFS Security Settings, Export"
    return 0
  fi
  smb="$(sed -n 's/^shareExport="\(.*\)"$/\1/p' "$cfg" | head -1)"
  sec="$(sed -n 's/^shareSecurity="\(.*\)"$/\1/p' "$cfg" | head -1)"
  nfs="$(sed -n 's/^shareExportNFS="\(.*\)"$/\1/p' "$cfg" | head -1)"
  case "$smb" in
    e*)
      CK_SUBJECT="$1" ck hint unraid-share-smb "share '$1' is exported over SMB (security: ${sec:-unknown}). Over the network a user gets what" \
        "the modes allow that user: DATA_DIR (700) stays closed, but the share itself and any folder in it" \
        "that is 777 (a checkout cloned with umask 0000, for one) are open to every SMB user with write" \
        "access, and with security 'public' to guests. Unless you use $1 over the network, set" \
        "Shares, $1, SMB Security Settings, Export to No (eigenmatrix cannot change it)." ;;
    *) CK_SUBJECT="$1" ck ok unraid-share-smb "share '$1' is not exported over SMB" ;;
  esac
  case "$nfs" in
    e*)
      CK_SUBJECT="$1" ck hint unraid-share-nfs "share '$1' is exported over NFS. Its clients act as the user its rule maps them to (Unraid's" \
        "default: nobody:users) or as the user they claim to be: DATA_DIR (700) stays closed to them, but" \
        "the share itself and any 777 folder in it are not. Unless you need it, set Shares, $1, NFS" \
        "Security Settings, Export to No (eigenmatrix cannot change it)." ;;
    *) CK_SUBJECT="$1" ck ok unraid-share-nfs "share '$1' is not exported over NFS" ;;
  esac
}

# The values to look for where no secret should be: every generated secret
# (the media server's key name aside: it is not a secret, every access token
# a client gets names it), the secret part of each key, and the secrets of
# your own from config.env. One per line; short ones (under 8 characters)
# are left out, they would be found by chance. Read only: needs the secrets
# folder, makes nothing.
secret_values() {
  local name v f l
  for name in "${SETTING_ALL[@]}"; do
    [ "${SETTING_USE[$name]}" = secret ] && [ "$name" != LIVEKIT_API_KEY ] || continue
    f="$(secret_file "$name")"
    [ -f "$f" ] || continue
    if [ "$name" = REDIS_TLS_CLIENT_KEY ]; then
      awk '!/^-----/ && length($0) >= 8 { print }' "$f"
    elif [ "$name" = PROXY_ACME_DNS_ENV ]; then
      while IFS= read -r l || [ -n "$l" ]; do
        case "$l" in ""|\#*) continue ;; *=*) ;; *) continue ;; esac
        v="${l#*=}"; [ ${#v} -lt 8 ] || printf '%s\n' "$v"
      done < "$f"
    else
      v="$(<"$f")"; [ ${#v} -lt 8 ] || printf '%s\n' "$v"
    fi
  done
  # Every secret setting (DB_ADMIN_PASSWORD, TURN_SHARED_SECRET and the
  # like: secret_setting_names), wherever it is set: in the secrets folder,
  # a settings file or the environment.
  for name in $(secret_setting_names); do
    [ "$name" != REDIS_TLS_CLIENT_KEY ] || continue
    if [ "$name" = PROXY_ACME_DNS_ENV ]; then
      for f in "${!name:-}" "$(v="$(secret_setting_file "$name")"; [ ! -f "$v" ] || cat -- "$v" 2>/dev/null)"; do
        [ -n "$f" ] || continue
        while IFS= read -r l || [ -n "$l" ]; do
          case "$l" in ""|\#*) continue ;; *=*) ;; *) continue ;; esac
          v="${l#*=}"; [ ${#v} -lt 8 ] || printf '%s\n' "$v"
        done <<<"$f"
      done
      continue
    fi
    v="${!name:-}"; [ ${#v} -lt 8 ] || printf '%s\n' "$v"
    f="$(secret_setting_file "$name")"
    [ ! -f "$f" ] || { v="$(<"$f")"; [ ${#v} -lt 8 ] || printf '%s\n' "$v"; }
  done
  # Each bridge's database password (the bundled server's roles).
  for f in "$SECRETS_DIR"/bridges/*.db_password; do
    [ ! -f "$f" ] || { v="$(<"$f")"; [ ${#v} -lt 8 ] || printf '%s\n' "$v"; }
  done
  # The signing key's seed (its third field), the body of the webhook
  # service's, the sign-in service's and the PROXY_TLS private keys (a line
  # of each is enough), and the tokens of every registration (the bridges' among them).
  [ ! -f "$SECRETS_DIR/signing.key" ] || awk 'length($3) >= 8 { print $3 }' "$SECRETS_DIR/signing.key"
  [ ! -f "$SECRETS_DIR/hookshot_passkey.pem" ] || sed -n '2p' "$SECRETS_DIR/hookshot_passkey.pem"
  [ ! -f "$SECRETS_DIR/hookshot_github.pem" ] || sed -n '2p' "$SECRETS_DIR/hookshot_github.pem"
  [ ! -f "$SECRETS_DIR/sygnal_vapid.pem" ] || sed -n '2p' "$SECRETS_DIR/sygnal_vapid.pem"
  for f in "$SECRETS_DIR/bridges/email.bot_password" "$SECRETS_DIR/bridges/email.data_secret"; do
    [ ! -f "$f" ] || { v="$(<"$f")"; [ ${#v} -lt 8 ] || printf '%s\n' "$v"; }
  done
  if [ -f "$SECRETS_DIR/bridges/steam.keys" ]; then
    while IFS='=' read -r _ v; do [ ${#v} -lt 8 ] || printf '%s\n' "$v"; done < "$SECRETS_DIR/bridges/steam.keys"
  fi
  [ ! -f "$SECRETS_DIR/$MAS_SIGNING_KEY" ] || sed -n '2p' "$SECRETS_DIR/$MAS_SIGNING_KEY"
  for f in proxy_tls_ca.key proxy_tls.key; do [ ! -f "$SECRETS_DIR/$f" ] || sed -n '2p' "$SECRETS_DIR/$f"; done
  for f in "$SECRETS_DIR"/appservices/*.yaml; do
    [ ! -f "$f" ] || for name in as_token hs_token; do
      v="$(sed -n "s/^$name: *//p" "$f" | head -1 | tr -d "\"'")"; [ ${#v} -lt 8 ] || printf '%s\n' "$v"
    done
  done
  # The keys each bridge makes for itself, in its config (read as svc_io
  # does; one it refuses is left out): the provisioning secret, the media
  # signing keys, the pickle key of its encryption store, discord's avatar
  # proxy key.
  local d cfg
  for d in "$SECRETS_DIR"/bridges/*/; do
    [ -d "$d" ] || continue
    SVC_SOFT=1 svc_read "${d}config.yaml" cfg || continue
    awk '$1 ~ /^(shared_secret|signing_key|server_key|pickle_key|avatar_proxy_key):$/ {
           v = $NF; gsub(/["\047]/, "", v)
           if (length(v) >= 16 && v != "generate") print v }' <<<"$cfg"
  done
}

# The files under DATA_DIR that hold one of secret_values, one per line (the
# database, the media store, the services' scratch folders and the secrets
# folder itself left out).
secret_holders() { # <file of values>
  [ -s "$1" ] || return 0
  find "$DATA_DIR" \( -path "$SECRETS_DIR" -o -path "$DATA_DIR/postgres" -o -path "$DATA_DIR/synapse/media_store" -o -path "$DATA_DIR/homeserver/db" -o -path "$DATA_DIR/scratch" \) -prune \
    -o -type f -print0 2>/dev/null | xargs -0 -r grep -lF -f "$1" 2>/dev/null || true
}

# Whether the secrets are kept encrypted, for doctor (read only; adds to its
# counters). Fails (1) when they are locked: then nothing else is looked at.
doctor_store() {
  local where
  if ! store_on; then
    ck hint store-plain "the secrets are readable files on disk ($SECRETS_HOME): a copy of the disk, of the share or of" \
      "DATA_DIR has them. 'eigenmatrix secrets enable' keeps them encrypted, open in memory only while the" \
      "server runs"
    [ -z "$SECRETS_IDENTITY$SECRETS_IDENTITY_COMMAND" ] \
      || ck hint store-plain-key "a key for them is set ($(store_key_source)), but they are not encrypted: 'eigenmatrix secrets enable'"
    return 0
  fi
  if [ -n "$(find "$SECRETS_STORE" -maxdepth 0 -perm /077 2>/dev/null)" ] || [ "$(stat -c %u "$SECRETS_STORE")" != "$(id -u)" ]; then
    ck FAIL store-file-mode "the encrypted store $SECRETS_STORE is $(stat -c '%a, %U' "$SECRETS_STORE"); 'eigenmatrix up' gives it 600 again"
  else
    ck ok store-file-mode "the secrets are kept encrypted in $SECRETS_STORE"
  fi
  if [ -e "$SECRETS_HOME" ]; then
    ck FAIL store-readable-folder "there is also a folder of readable secrets, $SECRETS_HOME; the next 'eigenmatrix up' removes it if it" \
      "holds the same secrets, and refuses if not"
  fi
  if [ -n "$SECRETS_IDENTITY" ]; then
    where="$(identity_place_problem "$SECRETS_IDENTITY")"
    [ -z "$where" ] || ck hint store-identity-place "their key SECRETS_IDENTITY ($SECRETS_IDENTITY) is $where: it is copied along with what it opens; move it"
    [ -r "$SECRETS_IDENTITY" ] || ck hint store-identity-readable "their key SECRETS_IDENTITY ($SECRETS_IDENTITY) cannot be read: after a reboot they cannot be opened with it"
    [ "$SECRETS_IDENTITY" != "$BACKUP_IDENTITY" ] \
      || ck hint store-identity-backup "their key is also the backup key (BACKUP_IDENTITY): whoever takes this server's key file opens every backup too"
  fi
  # Secrets of your own still in a settings file, readable on disk.
  local name src
  for name in $(secret_setting_names); do
    src="$(secret_setting_source "$name")"
    case "$src" in ""|"the environment") continue ;; esac
    CK_SUBJECT="$name" ck hint store-setting-readable "$name is set in $src, which is readable on disk, while the other secrets are kept" \
      "encrypted: 'eigenmatrix secrets move $name' keeps it in the secrets folder with them"
  done
  # Old values of them that stay readable: commented out, or in the copy of
  # an archive's settings file that restore kept (names only, never values).
  local lf
  for name in $(secret_setting_names); do
    while IFS= read -r lf; do
      [ -n "$lf" ] || continue
      case "$lf" in
        *.from-backup:*) CK_SUBJECT="${lf%%: *} $name" ck hint store-setting-leftover "${lf%%: *} (the archive's settings file, kept by restore) sets $name, readable on disk: delete the file once you no longer need it" ;;
        *) CK_SUBJECT="${lf%%: *} $name" ck hint store-setting-leftover "${lf%%: *} has a line setting $name that is commented out, readable on disk: remove it if it holds a secret" ;;
      esac
    done < <(secret_setting_leftovers "$name")
  done
  if ! store_unlocked; then
    ck FAIL store-open "they are locked: not open since the last reboot (or 'secrets lock'), so the services that read them" \
      "cannot run. 'eigenmatrix secrets unlock', then 'eigenmatrix up'"
    return 1
  fi
  if [ "$(state_get noswap)" = yes ]; then
    ck ok store-open "they are open in memory at $SECRETS_RUNTIME, which is never swapped to disk"
  else
    ck hint store-open "they are open in memory at $SECRETS_RUNTIME, but this kernel cannot keep that memory out of swap" \
      "(Linux 6.4 or later can); with swap on a disk, use encrypted swap or none"
  fi
  # (Read only: what changed since the store was last written is said,
  # never written; 'secrets save' and the commands that change something
  # write it.)
  if store_ahead; then
    ck FAIL store-saved "$(store_ahead_words)"
  else
    ck ok store-saved "the encrypted store holds what the folder in memory holds"
  fi
  return 0
}

# Whether eigenmatrix can get admin access for the account commands (see
# admin_token), for doctor: read only, so no token is made, and none is
# printed. Adds to cmd_doctor's ok/bad counters.
doctor_admin_access() {
  hs_has rest_admin || return 0
  local id="@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME" out
  echo
  CK_SECTION=admin-access
  echo "eigenmatrix's admin access, for the account commands (docs/users.md):"
  # (doctor does not open the secrets folder: the three it needs are read
  # here, if they can be.)
  if [ ! -r "$(secret_file DIGEST_KEY)" ]; then
    ck note admin-access "cannot be checked: the secrets folder is not open, or not readable by this user"; return 0
  fi
  local EIGENMATRIX_ADMIN_TOKEN EIGENMATRIX_AS_TOKEN MAS_ADMIN_CLIENT_SECRET
  EIGENMATRIX_ADMIN_TOKEN="$(cat "$(secret_file EIGENMATRIX_ADMIN_TOKEN)" 2>/dev/null)" || true
  EIGENMATRIX_AS_TOKEN="$(cat "$(secret_file EIGENMATRIX_AS_TOKEN)" 2>/dev/null)" || true
  MAS_ADMIN_CLIENT_SECRET="$(cat "$(secret_file MAS_ADMIN_CLIENT_SECRET)" 2>/dev/null)" || true
  load_disabled_registrations
  if ! homeserver_ready 20; then
    ck FAIL admin-access "cannot be checked: the homeserver is not running or not healthy ($HS_FAILURE)"; return 0
  fi
  if [ -n "${EIGENMATRIX_ADMIN_TOKEN:-}" ]; then
    out="$(api_input "$EIGENMATRIX_ADMIN_TOKEN" | users_api whoami 2>/dev/null)" || out=""
    if [ "$out" = "ok"$'\t'"$id" ]; then
      ck ok admin-access "its token in the secrets folder works, as $id, a server admin"; return 0
    fi
  fi
  if [ "$AUTH" = mas ]; then
    out="$(api_input | users_api site 2>/dev/null)" || out=""
    case "$out" in
      site$'\t'*) ck ok admin-access "its client in the sign-in service works: the next account command makes a token for $id" ;;
      *) ck FAIL admin-access "it has no working token, and its client in the sign-in service does not work: run 'eigenmatrix up', see 'eigenmatrix logs mas'" ;;
    esac
    return 0
  fi
  if [ -z "${EIGENMATRIX_AS_TOKEN:-}" ] || [ ! -f "$SECRETS_DIR/appservices/$INTERNAL_REGISTRATION" ]; then
    ck FAIL admin-access "it has no registration of its own with the homeserver yet: run 'eigenmatrix up'"; return 0
  fi
  out="$(api_input "$EIGENMATRIX_AS_TOKEN" | users_api internal-access check 2>/dev/null)" || out=""
  case "$out" in
    ok) ck ok admin-access "its own registration gives it access to $id, a server admin: the next account command makes a token" ;;
    missing) ck ok admin-access "its own registration works; the internal account $id does not exist yet (the next 'eigenmatrix up' makes it)" ;;
    unregistered*) ck FAIL admin-access "the homeserver does not know its own registration ($SECRETS_DIR/appservices/$INTERNAL_REGISTRATION): run 'eigenmatrix up'" ;;
    notadmin) ck FAIL admin-access "the account $id is not a server admin (not one eigenmatrix created, or its admin rights were taken away); the account commands cannot work" ;;
    deactivated|locked) ck FAIL admin-access "its internal account $id is $out; the account commands cannot work" ;;
    notours) ck FAIL admin-access "the name $id is taken by an account eigenmatrix did not create; set EIGENMATRIX_ADMIN_USER to a name nobody uses" ;;
    *) ck FAIL admin-access "cannot be checked: ${out:-no answer from the admin API}" ;;
  esac
}

# Double puppeting, for doctor (read only). Every account it is for, and
# every account on its exclusion record, as the homeserver has it
# (double_puppet_states) and as the homeserver answers for the token
# acting as it (double_puppet_probe), not as the files say: one the token
# acts as that it must not (on the record, a bot's or bridged account, a
# locked or deactivated one, a server admin without
# BRIDGE_DOUBLE_PUPPET_ADMINS=true) fails, STILL PUPPETABLE; one that does
# not exist yet, and one on the record the setting still names, get a hint.
doctor_double_puppet() {
  hs_has rest_admin || return 0
  local tok out u what text code ids=() ex=() still="" dpreg="$SECRETS_DIR/appservices/$DOUBLE_PUPPET_REGISTRATION"
  mapfile -t ex < <(double_puppet_excluded)
  [ "$BRIDGE_DOUBLE_PUPPET" = true ] || [ ${#ex[@]} -gt 0 ] || return 0
  echo
  CK_SECTION=double-puppet
  echo "Double puppeting (docs/bridges/README.md#double-puppeting):"
  load_disabled_registrations
  if { [ -z "${DOUBLE_PUPPET_AS_TOKEN:-}" ] && [ -z "$(double_puppet_reg_token)" ]; } || ! homeserver_ready 20; then
    ck note double-puppet-check "cannot be checked: there is no token for it yet, the secrets folder is not open, or the homeserver is not running"; return 0
  fi
  for u in ${ex[@]+"${ex[@]}"}; do
    code="$(double_puppet_probe "$u")"
    case "$code" in
      200)
        CK_SUBJECT="$u" ck FAIL double-puppet-still-accepted "$u is STILL PUPPETABLE: it is on the exclusion record, but the homeserver lets the bridges' token act as it: 'eigenmatrix bridge double-puppet remove $u'"
        still+=" $u" ;;
      403)
        if double_puppet_listed "$u"; then
          CK_SUBJECT="$u" ck hint double-puppet-excluded "$u is out of double puppeting since it was $(awk -v u="$u" '$1 == u { print $2 " (" $3 ")"; exit }' "$(double_puppet_excluded_file)") (the homeserver refuses the token for it), but BRIDGE_DOUBLE_PUPPET_USERS still names it: take it out of $(setting_source BRIDGE_DOUBLE_PUPPET_USERS), or 'eigenmatrix bridge double-puppet allow $u' to let the bridges act as it again"
        fi ;;
      401)
        if [ -f "$dpreg" ]; then
          CK_SUBJECT="$u" ck FAIL double-puppet-still-accepted "$u: not known whether the homeserver still accepts an earlier token (it does not know the current registration's token, HTTP 401): treat it as STILL PUPPETABLE"
          still+=" $u"
        elif double_puppet_listed "$u"; then
          CK_SUBJECT="$u" ck hint double-puppet-excluded "$u is out of double puppeting since it was $(awk -v u="$u" '$1 == u { print $2 " (" $3 ")"; exit }' "$(double_puppet_excluded_file)") (the homeserver refuses the token for it), but BRIDGE_DOUBLE_PUPPET_USERS still names it: take it out of $(setting_source BRIDGE_DOUBLE_PUPPET_USERS), or 'eigenmatrix bridge double-puppet allow $u' to let the bridges act as it again"
        fi ;;
      *)
        CK_SUBJECT="$u" ck FAIL double-puppet-still-accepted "$u: not known whether the homeserver still accepts the token for it (HTTP $code): treat it as STILL PUPPETABLE"
        still+=" $u" ;;
    esac
  done
  CK_SUBJECT=""
  [ "$BRIDGE_DOUBLE_PUPPET" = true ] || return 0
  while IFS= read -r u; do double_puppet_is_excluded "$u" || ids+=("$u"); done < <(double_puppet_users)
  if [ ${#ids[@]} = 0 ]; then
    [ ${#ex[@]} -gt 0 ] || ck note double-puppet-check "it is on, for nobody: BRIDGE_DOUBLE_PUPPET_USERS lists no account"
    return 0
  fi
  tok="$(cat "$(secret_file EIGENMATRIX_ADMIN_TOKEN)" 2>/dev/null)" || tok=""
  local MAS_ADMIN_CLIENT_SECRET; MAS_ADMIN_CLIENT_SECRET="$(cat "$(secret_file MAS_ADMIN_CLIENT_SECRET)" 2>/dev/null)" || true
  [ -n "$tok" ] && out="$(double_puppet_states "$tok" "${ids[@]}")" || out="error"$'\t'"eigenmatrix has no admin token yet"
  if [ "${out%%$'\t'*}" = error ]; then
    ck note double-puppet-check "cannot be checked: ${out#error$'\t'}"
    # (What the homeserver answers is said all the same.)
    for u in "${ids[@]}"; do CK_SUBJECT="$u" ck note double-puppet-account "$u: the homeserver answers HTTP $(double_puppet_probe "$u") for the token acting as it"; done
    CK_SUBJECT=""
    return 0
  fi
  while IFS=$'\t' read -r u what text; do
    code="$(double_puppet_probe "$u")"
    case "$what,$code" in
      ok,200) CK_SUBJECT="$u" ck ok double-puppet-account "$u: $text" ;;
      ok,401|ok,403) CK_SUBJECT="$u" ck note double-puppet-account "$u: the homeserver does not let the token act as it (HTTP $code): the next 'eigenmatrix up' loads it" ;;
      ok,*) CK_SUBJECT="$u" ck FAIL double-puppet-account "$u: could not check whether the homeserver lets double puppeting act as it (HTTP $code)" ;;
      missing,403) CK_SUBJECT="$u" ck hint double-puppet-missing "$u: $text: the first 'eigenmatrix up' after it is made checks and loads it" ;;
      missing,401)
        if [ -f "$dpreg" ]; then
          CK_SUBJECT="$u" ck FAIL double-puppet-account "$u: not known whether the homeserver still accepts an earlier token (it does not know the current registration's token, HTTP 401): treat it as STILL PUPPETABLE"
        else
          CK_SUBJECT="$u" ck hint double-puppet-missing "$u: $text: the first 'eigenmatrix up' after it is made checks and loads it"
        fi ;;
      missing,200) CK_SUBJECT="$u" ck FAIL double-puppet-account "$u is STILL PUPPETABLE: $text, but the homeserver lets the bridges' token act as it" ;;
      missing,*) CK_SUBJECT="$u" ck FAIL double-puppet-account "$u: not known whether the homeserver still accepts the token for it (HTTP $code): treat it as STILL PUPPETABLE" ;;
      bad,200) CK_SUBJECT="$u" ck FAIL double-puppet-account "$u is STILL PUPPETABLE: $text. Take it out at once: 'eigenmatrix bridge double-puppet remove $u'" ;;
      bad,403) CK_SUBJECT="$u" ck FAIL double-puppet-account "$u: $text; the homeserver refuses the token for it now (HTTP $code), but BRIDGE_DOUBLE_PUPPET_USERS names it: take it out, or set it right" ;;
      bad,401)
        if [ -f "$dpreg" ]; then
          CK_SUBJECT="$u" ck FAIL double-puppet-account "$u: not known whether the homeserver still accepts an earlier token (it does not know the current registration's token, HTTP 401): treat it as STILL PUPPETABLE ($text)"
        else
          CK_SUBJECT="$u" ck FAIL double-puppet-account "$u: $text; the homeserver refuses the token for it now (HTTP $code), but BRIDGE_DOUBLE_PUPPET_USERS names it: take it out, or set it right"
        fi ;;
      bad,*) CK_SUBJECT="$u" ck FAIL double-puppet-account "$u: not known whether the homeserver still accepts the token for it (HTTP $code): treat it as STILL PUPPETABLE ($text)" ;;
    esac
  done <<<"$out"
  CK_SUBJECT=""
}

# Bridge encryption, for doctor (read only). Checks every switched-on bridge
# whose encryption setting is on or required: config.yaml (via svc_read) has
# allow, msc4190 (and require when mode=required) enabled, and the homeserver's
# authoritative appservice registration carries io.element.msc4190.
doctor_bridge_encryption() {
  any_bridge_encryption_on || return 0
  local b mode erc regf
  echo
  CK_SECTION=bridge-encryption
  echo "Bridge encryption (docs/bridges/README.md#encryption):"
  if store_locked; then
    ck note bridge-encryption-check "cannot be checked: the secrets are locked ($(store_locked_message))"
    return 0
  fi
  for b in $BRIDGES; do
    mode="$(bridge_encryption "$b")"
    [ "$mode" != off ] || continue
    erc=0
    SVC_SOFT=1 bridge_config_encryption_state "$b" || erc=$?
    if [ "$erc" = 1 ]; then
      CK_SUBJECT="$b" ck FAIL bridge-encryption "$b: encryption is $mode in settings, but config.yaml is missing: run 'eigenmatrix up'"
      continue
    elif [ "$erc" != 0 ]; then
      CK_SUBJECT="$b" ck FAIL bridge-encryption "$b: could not read or parse config.yaml to check encryption"
      continue
    fi
    if [ "$BRIDGE_CFG_ENC_ALLOW" != true ] || [ "$BRIDGE_CFG_ENC_MSC4190" != true ]; then
      CK_SUBJECT="$b" ck FAIL bridge-encryption "$b: encryption is $mode in settings, but config.yaml has allow=$BRIDGE_CFG_ENC_ALLOW, msc4190=$BRIDGE_CFG_ENC_MSC4190: run 'eigenmatrix up'"
      continue
    fi
    if [ "$mode" = required ] && [ "$BRIDGE_CFG_ENC_REQUIRE" != true ]; then
      CK_SUBJECT="$b" ck FAIL bridge-encryption "$b: encryption is required in settings, but config.yaml has require=$BRIDGE_CFG_ENC_REQUIRE: run 'eigenmatrix up'"
      continue
    fi
    regf="$SECRETS_DIR/appservices/$b.yaml"
    if [ ! -f "$regf" ] || [ -L "$regf" ]; then
      CK_SUBJECT="$b" ck FAIL bridge-encryption "$b: homeserver registration ($regf) is missing or not a regular file: run 'eigenmatrix up'"
      continue
    fi
    if grep -qE '^io\.element\.msc4190:[[:space:]]*true([[:space:]]|$)' "$regf"; then
      CK_SUBJECT="$b" ck ok bridge-encryption "$b: encryption $mode (allow and msc4190 enabled; registration carries io.element.msc4190)"
    else
      CK_SUBJECT="$b" ck FAIL bridge-encryption "$b: config has msc4190: true, but homeserver registration ($regf) lacks io.element.msc4190: true: run 'eigenmatrix up'"
    fi
  done
  CK_SUBJECT=""
}

# The secrets, for doctor (read only). Adds to cmd_doctor's ok/bad counters.
doctor_secrets() {
  local open f holders="" known="" unknown="" vals leaky="" c
  echo
  CK_SECTION=secrets
  echo "Secrets (docs/security.md):"
  doctor_diagnose_leftovers
  doctor_store || return 0
  if [ ! -d "$SECRETS_DIR" ]; then
    ck note secrets-folder "the secrets folder $SECRETS_DIR does not exist yet ('eigenmatrix up' makes it)"
    return 0
  fi
  # (Files and folders: what can hold a secret, and what the other commands
  # give their modes. A link, named pipe or socket a bridge made in its
  # folder holds nothing and is never followed or opened; 'up' and 'backup'
  # leave it as it is, so doctor only names it.)
  # The stack's own two certificates are public and 644 by the PERMISSIONS table
  # (the folder is 700); every other path there is the owner's alone.
  open="$(find "$SECRETS_DIR" \( -type f -o -type d \) -perm /077 ! -path "$SECRETS_DIR/proxy_tls_ca.crt" ! -path "$SECRETS_DIR/proxy_tls.crt" -printf '%m %p\n' 2>/dev/null | head -5)"
  if [ -n "$open" ]; then
    ck FAIL secrets-folder-mode "others than their owner can open these in the secrets folder: $(echo "$open" | words)" \
      "'eigenmatrix up' (or any other command but doctor) gives them 700 and 600 again"
  else
    ck ok secrets-folder-mode "the secrets folder $SECRETS_DIR and every file in it are open to their owner only"
  fi
  local other
  other="$(find "$SECRETS_DIR" ! -type f ! -type d -printf '%p\n' 2>/dev/null | head -5)"
  [ -z "$other" ] || ck hint secrets-folder-other "not files or folders (links, named pipes), made by a bridge in its folder, which eigenmatrix never follows or opens and archives as they are: $(echo "$other" | words)"
  # The values go to a file in the secrets folder (grep reads them from it),
  # removed again below.
  if ! vals="$(mktemp "$SECRETS_DIR/.eigenmatrix-new.XXXXXX" 2>/dev/null)"; then
    ck note secrets-scan "could not look for secrets outside the secrets folder (run doctor as the user who runs eigenmatrix)"
    return 0
  fi
  load_secrets
  SECRET_SETTINGS_CHECK=0 load_secret_settings
  derive_turn
  secret_values > "$vals"
  doctor_short_secrets
  while IFS= read -r f; do unknown="$unknown ${f#"$DATA_DIR"/}"; done < <(secret_holders "$vals")
  # What 'docker inspect' shows of each container: environment, command and labels.
  for c in $(docker ps -aq --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" 2>/dev/null); do
    if docker inspect --format '{{json .Config.Env}} {{json .Config.Cmd}} {{json .Config.Entrypoint}} {{json .Path}} {{json .Args}} {{json .Config.Labels}}' "$c" 2>/dev/null \
        | grep -qF -f "$vals"; then
      leaky="$leaky $(docker inspect --format '{{index .Config.Labels "com.docker.compose.service"}}' "$c")"
    fi
  done
  rm -f "$vals"
  # A folder an image declares as a VOLUME that compose.yaml does not mount
  # becomes an anonymous Docker volume, on disk outside DATA_DIR, with
  # whatever the service writes there (none with the images eigenmatrix
  # pins; possible with an image set by hand).
  local vols=""
  for c in $(docker ps -aq --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" 2>/dev/null); do
    vols="$vols$(docker inspect --format '{{$s := index .Config.Labels "com.docker.compose.service"}}{{range .Mounts}}{{if eq .Type "volume"}} {{$s}}:{{.Destination}}{{end}}{{end}}' "$c" 2>/dev/null || true)"
  done
  if [ -n "$vols" ]; then
    ck FAIL secrets-volumes "Docker keeps a volume of its own, on disk under its data folder, for these (an image's VOLUME that" \
      "compose.yaml does not mount; what the service writes there is outside DATA_DIR and the secrets" \
      "folder):$vols. Check the image settings"
  else
    ck ok secrets-volumes "no container has a Docker volume of its own: everything they keep is in DATA_DIR or in memory"
  fi
  if [ -n "$unknown" ]; then
    ck FAIL secrets-in-files "these files under $DATA_DIR hold a secret, and should not:$unknown" \
      "('eigenmatrix up' writes the configuration from the secrets folder; a file you made there yourself" \
      "is yours to move)"
  else
    ck ok secrets-in-files "no file eigenmatrix writes under $DATA_DIR holds a secret; they name files in the secrets folder"
  fi
  if [ -n "$leaky" ]; then
    ck FAIL secrets-in-inspect "'docker inspect' shows a secret (environment, command or labels) of:$leaky; 'eigenmatrix up' recreates them"
  else
    ck ok secrets-in-inspect "'docker inspect' shows no secret in any container's environment, command or labels"
  fi
  ck note secrets-docker-access "root, and anyone who may use Docker, can still read every secret of the running server" \
    "(the files, or 'docker exec' into a container); see docs/security.md"
}

# The secrets of your own choosing (secret_setting_names) that are short: a
# hint each (never its value). Under 12 characters a password is weak, and
# under 8 nothing can tell it from ordinary text, so diagnose neither
# replaces it nor looks for it, and the checks of where a secret is do not
# find it.
doctor_short_secrets() {
  local name v f l tv minlen
  for name in $(secret_setting_names); do
    v="${!name:-}"
    if [ -z "$v" ]; then f="$(secret_setting_file "$name")"; [ ! -f "$f" ] || v="$(<"$f")"; fi
    [ -n "$v" ] || continue
    if [ "$name" = PROXY_ACME_DNS_ENV ]; then
      minlen=999999
      while IFS= read -r l || [ -n "$l" ]; do
        case "$l" in ""|\#*) continue ;; *=*) ;; *) continue ;; esac
        tv="${l#*=}"
        [ "${#tv}" -ge "$minlen" ] || minlen="${#tv}"
      done <<<"$v"
      [ "$minlen" -lt 12 ] || continue
      CK_SUBJECT="$name" ck hint secret-short "$name contains a value shorter than 12 characters: give it a longer one (a password manager's)." \
        "$([ "$minlen" -lt 8 ] && echo "Under 8, nothing can tell it from ordinary text: 'eigenmatrix diagnose' neither replaces it nor looks for it" || echo "A short secret is easier to guess, and to find by chance in other text")"
      continue
    fi
    [ ${#v} -lt 12 ] || continue
    CK_SUBJECT="$name" ck hint secret-short "$name is shorter than 12 characters: give it a longer one (a password manager's)." \
      "$([ ${#v} -lt 8 ] && echo "Under 8, nothing can tell it from ordinary text: 'eigenmatrix diagnose' neither replaces it nor looks for it" || echo "A short secret is easier to guess, and to find by chance in other text")"
  done
}

# The staging folders of a 'diagnose' that was stopped before it could remove
# them (killed, or the machine went down): what they hold is not cleaned
# of secrets. A hint each; the next 'diagnose' removes them.
doctor_diagnose_leftovers() {
  local d
  while IFS= read -r d; do
    [ -z "$d" ] || CK_SUBJECT="$d" ck hint diagnose-leftover "$d was left by a 'diagnose' that was stopped: it may hold secrets; remove it (rm -r), or run 'eigenmatrix diagnose', which removes it"
  done < <(diag_leftovers)
}

# ------------------------------------------------------ disk encryption ----
#
# eigenmatrix encrypts the secrets (the secrets store, below), not the
# database, the media or the bridges' sign-ins: for those the answer is an
# encrypted disk or folder underneath. doctor reports, for each folder that
# holds the server's data (and for swap), whether it is on encrypted
# storage. Read only, as any user; nothing is mounted, opened or written.
#
# For a folder: the file system that holds it (findmnt -T, of the nearest
# part of the path that exists), then by its kind:
#   - a block device: its stack in sysfs, down to the disks (partitions, and
#     the slaves of device-mapper and RAID devices: LVM, multipath, mdraid).
#     Encrypted when every way down passes a dm-crypt device (dm/uuid
#     CRYPT-..., LUKS among them); btrfs: every device of the file system
#     (/sys/fs/btrfs/<id>/devices). Unraid's encrypted array disks and pools
#     are such devices (/dev/mapper/mdNp1, /dev/mapper/<device>).
#   - ZFS: the dataset's own encryption; else whether every device of its
#     pool is on dm-crypt (Unraid encrypts its ZFS pools that way).
#   - Unraid's user shares (shfs, a FUSE file system over the array disks
#     and pools, which are mounted beside it): every disk or pool that has
#     the path, as above; encrypted only if every one of them is.
#   - folder encryption: eCryptfs and the FUSE ones (gocryptfs, CryFS, EncFS,
#     securefs) by the mount's type; fscrypt (ext4, f2fs) by the folder's
#     encrypted attribute (lsattr).
#   - memory (tmpfs, ramfs): on no disk.
#   - a network file system, an overlay, another FUSE file system, a loop
#     device: cannot tell.
# The same look says whether the folder survives a reboot (not in memory,
# nor on an overlay whose changes are kept in memory: ST_VOLATILE), and which
# disks, pools or network shares hold it (ST_DISKS), so that DATA_DIR and
# BACKUP_DIR on the same disk can be pointed out.
# Every command and every look at the path gets STORAGE_TIMEOUT seconds, so
# a network mount that does not answer gives "cannot tell", never a hang.
# EIGENMATRIX_SYSFS and EIGENMATRIX_PROC_SWAPS, from the environment, say where
# sysfs and the list of swap areas are (the tests point them at a fake tree).

STORAGE_TIMEOUT=5
st_cmd() { timeout -k 1 "$STORAGE_TIMEOUT" "$@" 2>/dev/null; } # <command> [args...]: exit 124 or 137 if it did not finish
st_late() { [ "$1" = 124 ] || [ "$1" = 137 ]; } # <exit code>: it did not finish in time
st_decode() { printf '%b' "$1"; } # a field of findmnt -r (spaces and the like as \x20)

# The verdict for one place, set by st_location and the functions below:
#   ST_STATE  crypt (encrypted), plain (not), memory (tmpfs) or unknown
#   ST_KIND   which encryption (crypt)
#   ST_DESC   what holds it, for the message
#   ST_WHY    why it cannot be told (unknown)
# and, by st_location only:
#   ST_VOLATILE  what keeps it in memory, so that it is gone after a reboot;
#                empty when it is not
#   ST_DISKS     the disks (sysfs names), ZFS pools (pool:<name>) and network
#                shares (net:<source>) under it and what is mounted inside
#                it, separated by spaces; empty when not known
#   ST_LOST_INSIDE  the file systems in memory mounted inside it, a line
#                "<mount point> (<type>)" each
ST_STATE=""; ST_KIND=""; ST_DESC=""; ST_WHY=""; ST_VOLATILE=""; ST_DISKS=""; ST_LOST_INSIDE=""
st_unknown() { ST_STATE=unknown; ST_WHY="$1"; }
st_crypt() { ST_STATE=crypt; ST_KIND="$1"; ST_DESC="$2"; }
st_plain() { ST_STATE=plain; ST_DESC="$1"; }
st_what() { if [ -n "$ST_WHY" ]; then echo "$ST_WHY"; else echo "$ST_DESC"; fi; } # why not known, else what it is

# A block device's folder in sysfs: from its path, or a mapper name.
st_sysdir() { # <device>
  local sys="${EIGENMATRIX_SYSFS:-/sys}" d="${1%%\[*}" n f
  case "$d" in
    /dev/mapper/*)
      n="${d#/dev/mapper/}"
      for f in "$sys"/class/block/*/dm/name; do
        [ "$(cat "$f" 2>/dev/null)" != "$n" ] || { readlink -f "${f%/dm/name}"; return 0; }
      done
      return 1 ;;
  esac
  n="$(readlink -f -- "$d" 2>/dev/null || echo "$d")"; n="${n##*/}"
  [ -n "$n" ] && [ -e "$sys/class/block/$n" ] || return 1
  readlink -f "$sys/class/block/$n"
}

# Whether every way down from a block device (its sysfs folder) to the disks
# passes a dm-crypt device: prints the kind, "none", or "?<why not known>".
st_stack() { # <sysfs folder> [depth]
  local d="$1" depth="${2:-0}" uuid s k subs=() kind="" why="" cipher
  [ "$depth" -lt 12 ] || { echo "?its device stack is deeper than eigenmatrix follows"; return 0; }
  uuid="$(cat "$d/dm/uuid" 2>/dev/null || true)"
  case "$uuid" in
    CRYPT-*)
      # dm-crypt with the null cipher encrypts nothing. Its table (the cipher
      # only is read; dmsetup shows no key without --showkeys) needs root.
      if [ "$(id -u)" = 0 ] && command -v dmsetup >/dev/null 2>&1; then
        cipher="$(st_cmd dmsetup table "$(cat "$d/dm/name" 2>/dev/null)" | awk '$3 == "crypt" { print $4; exit }')" || cipher=""
        case "$cipher" in cipher_null*) echo none; return 0 ;; esac
      fi ;;
  esac
  case "$uuid" in
    CRYPT-LUKS*)   echo LUKS; return 0 ;;
    CRYPT-BITLK*)  echo "BitLocker (dm-crypt)"; return 0 ;;
    CRYPT-TCRYPT*) echo "VeraCrypt (dm-crypt)"; return 0 ;;
    CRYPT-*)       echo dm-crypt; return 0 ;;
  esac
  if [ -f "$d/loop/backing_file" ]; then
    echo "?it is on a loop device, over the file $(cat "$d/loop/backing_file" 2>/dev/null), whose disk is not looked into"; return 0
  fi
  # Block devices whose storage is elsewhere: a ZFS volume (its pool), a
  # network block device.
  case "${d##*/}" in
    zd[0-9]*) echo "?it is on a ZFS volume (${d##*/}), whose pool is not looked into"; return 0 ;;
    nbd[0-9]*|rbd[0-9]*|drbd[0-9]*) echo "?it is on a network block device (${d##*/}), whose storage cannot be seen from here"; return 0 ;;
  esac
  for s in "$d"/slaves/*; do [ -e "$s" ] && subs+=("$(readlink -f "$s")"); done
  if [ ${#subs[@]} = 0 ] && [ -f "$d/partition" ]; then subs=("${d%/*}"); fi
  [ ${#subs[@]} -gt 0 ] || { echo none; return 0; }
  for s in "${subs[@]}"; do
    k="$(st_stack "$s" $((depth + 1)))"
    case "$k" in
      none) echo none; return 0 ;;
      \?*) why="$k" ;;
      *) [ -n "$kind" ] || kind="$k" ;;
    esac
  done
  if [ -n "$why" ]; then echo "$why"; else echo "$kind"; fi
}

# The disks at the bottom of a block device (its sysfs folder): the disk of a
# partition, the slaves of device-mapper and RAID devices, down to the end.
# Prints their names, one a line.
st_leaves() { # <sysfs folder> [depth]
  local d="$1" depth="${2:-0}" s any=0
  if [ "$depth" -lt 12 ]; then
    for s in "$d"/slaves/*; do
      [ -e "$s" ] || continue
      any=1; st_leaves "$(readlink -f "$s")" $((depth + 1))
    done
  fi
  [ "$any" = 0 ] || return 0
  if [ -f "$d/partition" ]; then s="${d%/*}"; echo "${s##*/}"; else echo "${d##*/}"; fi
}

# A file system on block devices: one (its source), or every device of a
# btrfs file system.
st_block() { # <source> <type>
  local src="$1" fs="$2" dir sys="${EIGENMATRIX_SYSFS:-/sys}" b devs=() d k kind="" plain="" why="" n
  dir="$(st_sysdir "$src")" || { ST_DISKS="$ST_DISKS $src"; st_unknown "its device $src is not in sysfs"; return 0; }
  devs=("$dir")
  if [ "$fs" = btrfs ]; then
    for b in "$sys"/fs/btrfs/*/devices; do
      [ -e "$b/${dir##*/}" ] || continue
      devs=(); for d in "$b"/*; do [ -e "$d" ] && devs+=("$(readlink -f "$d")"); done
      break
    done
  fi
  for d in "${devs[@]}"; do
    ST_DISKS="$ST_DISKS $(st_leaves "$d" | words)"
    k="$(st_stack "$d")"
    case "$k" in
      none) plain="$plain, ${d##*/}" ;;
      \?*) why="${k#\?}" ;;
      *) [ -n "$kind" ] || kind="$k" ;;
    esac
  done
  n=${#devs[@]}
  if [ -n "$plain" ]; then
    if [ "$n" -gt 1 ]; then st_plain "$fs over $n devices, not encrypted: ${plain#, }"; else st_plain "$fs on $src"; fi
  elif [ -n "$why" ]; then st_unknown "$why"
  elif [ "$n" -gt 1 ]; then st_crypt "$kind" "$fs over $n devices, every one encrypted"
  else st_crypt "$kind" "$fs on $src"; fi
}

# ZFS: the dataset's own encryption, else the devices of its pool.
st_zfs() { # <dataset>
  local ds="$1" pool="${1%%/*}" out rc=0 enc dev d k kind="" plain="" why="" n=0
  ST_DISKS="$ST_DISKS pool:$pool"
  command -v zfs >/dev/null 2>&1 || { st_unknown "it is on ZFS ($ds), and the zfs command is not installed"; return 0; }
  out="$(st_cmd zfs get -H -o value encryption "$ds")" || rc=$?
  if [ "$rc" != 0 ]; then
    if st_late "$rc"; then st_unknown "'zfs get' did not answer within $STORAGE_TIMEOUT seconds"; else st_unknown "'zfs get encryption $ds' failed"; fi
    return 0
  fi
  enc="$(head -1 <<<"$out")"
  case "$enc" in
    ""|-) st_unknown "'zfs get encryption $ds' gave no answer"; return 0 ;;
    off) ;;
    *) st_crypt "ZFS encryption ($enc)" "ZFS dataset $ds"; return 0 ;;
  esac
  out="$(st_cmd zpool status -P "$pool")" || rc=$?
  if [ "$rc" != 0 ]; then
    if st_late "$rc"; then st_unknown "'zpool status' did not answer within $STORAGE_TIMEOUT seconds"
    else st_unknown "'zpool status $pool' failed$([ "$(id -u)" = 0 ] || echo ' (as root doctor may see more)')"; fi
    return 0
  fi
  while read -r dev; do
    n=$((n + 1))
    k="?"; if d="$(st_sysdir "$dev")"; then k="$(st_stack "$d")"; ST_DISKS="$ST_DISKS $(st_leaves "$d" | words)"; fi
    case "$k" in
      none) plain="$plain, $dev" ;;
      \?) why="the device $dev of ZFS pool $pool is not in sysfs" ;;
      \?*) why="${k#\?}" ;;
      *) [ -n "$kind" ] || kind="$k" ;;
    esac
  done < <(awk '$1 ~ /^\/dev\// {print $1}' <<<"$out")
  if [ "$n" = 0 ]; then st_unknown "'zpool status $pool' listed no device"
  elif [ -n "$plain" ]; then st_plain "ZFS dataset $ds without ZFS encryption, on pool $pool; not encrypted: ${plain#, }"
  elif [ -n "$why" ]; then st_unknown "$why"
  else st_crypt "$kind" "ZFS dataset $ds on pool $pool, every device of it encrypted"; fi
}

# Unraid's user shares: shfs over the array disks and the pools, which are
# mounted beside it (/mnt/user over /mnt/disk1, /mnt/cache, ...). Each of them
# that has the path holds a part of what is in it; each is looked at as above.
st_shfs() { # <path> <mount point of the share file system>
  local rel="${1#"$2"}" parent="${2%/*}" list rc=0 t s f members=() found m holders="" blind="" state="" kind="" plain="" why=""
  rel="${rel#/}"
  list="$(st_cmd findmnt -rn -v -o TARGET,SOURCE,FSTYPE)" || rc=$?
  [ "$rc" = 0 ] || { st_unknown "the array disks and pools under the Unraid user share could not be listed (findmnt)"; return 0; }
  while read -r t s f; do
    t="$(st_decode "$t")"
    [ "${t%/*}" = "$parent" ] && [ "$t" != "$2" ] || continue
    case "$f" in fuse|fuse.*|tmpfs|ramfs|rootfs|overlay|nfs|nfs4|cifs|smb3) continue ;; esac
    members+=("$t")
  done <<<"$list"
  [ ${#members[@]} -gt 0 ] || { st_unknown "no array disk or pool is mounted beside the Unraid user share $2"; return 0; }
  # For each member: H (it has the path), or B (blind: the nearest folder of
  # the path it has cannot be searched by this user, so whether it has the
  # rest is not known); nothing when it certainly does not have it.
  found="$(st_cmd bash -c 'r="$1"; shift
    for m; do
      if [ -e "$m/$r" ]; then echo "H $m"; continue; fi
      d="$m/$r"; while [ "$d" != "$m" ] && [ ! -e "$d" ]; do d="${d%/*}"; done
      [ ! -d "$d" ] || [ -x "$d" ] || echo "B $m"
    done' _ "$rel" "${members[@]}")" || rc=$?
  if [ "$rc" != 0 ]; then st_unknown "looking for the folder on the array disks and pools did not finish within $STORAGE_TIMEOUT seconds"; return 0; fi
  while read -r t m; do
    case "$t" in H) holders="$holders$m"$'\n' ;; B) blind="$blind, ${m##*/}" ;; esac
  done <<<"$found"
  if [ -n "$blind" ]; then
    st_unknown "this user cannot look into the folder on ${blind#, }, which may hold a part of it (doctor run as root can)"
    return 0
  fi
  if [ -z "$holders" ]; then st_unknown "no array disk or pool shows the folder"; return 0; fi
  local outer="$ST_DISKS" disks=""
  while read -r m; do
    [ -n "$m" ] || continue
    # Where it actually is on that disk or pool (a dataset of its own, say).
    st_location "$m/$rel"
    disks="$disks $ST_DISKS"; ST_DISKS="$outer$disks"
    case "$ST_STATE" in
      crypt) [ -n "$kind" ] || kind="$ST_KIND"; state="$state, ${m##*/}: encrypted" ;;
      plain) plain=1; state="$state, ${m##*/}: not encrypted" ;;
      *) why="${m##*/}: $(st_what)" ;;
    esac
  done <<<"$holders"
  if [ -n "$plain" ]; then st_plain "Unraid user share, on ${state#, }"
  elif [ -n "$why" ]; then st_unknown "$why"
  else st_crypt "$kind" "Unraid user share, on ${state#, }"; fi
}

# The verdict for a path on a mounted file system, by its type.
st_fs() { # <path> <mount point> <source> <type>
  local p="$1" target="$2" src="$3" fs="$4" attr
  ST_STATE=""; ST_KIND=""; ST_DESC=""; ST_WHY=""
  case "$fs" in
    # (rootfs: the root file system unpacked into memory at boot, as on Unraid.)
    tmpfs|ramfs|rootfs) ST_STATE=memory; ST_DESC="memory ($fs at $target)" ;;
    zfs) st_zfs "$src" ;;
    fuse.shfs) st_shfs "$p" "$target" ;;
    ecryptfs) st_crypt "eCryptfs folder encryption" "$fs at $target" ;;
    fuse.gocryptfs|fuse.cryfs|fuse.encfs|fuse.securefs) st_crypt "${fs#fuse.} folder encryption" "$fs at $target" ;;
    nfs|nfs4|cifs|smb3|smbfs|9p|ceph|glusterfs|fuse.glusterfs|fuse.sshfs|fuse.rclone|fuse.s3fs|afs|lustre|virtiofs)
      ST_DISKS="$ST_DISKS net:$src"
      st_unknown "it is stored on another machine ($fs, $src): what that machine does with it cannot be seen from here" ;;
    overlay|aufs) st_unknown "it is on an overlay file system ($fs at $target; in a container?), whose layers are not looked into" ;;
    fuse|fuse.*) st_unknown "it is on a FUSE file system ($fs at $target), which may keep it anywhere" ;;
    *)
      case "$src" in
        /dev/*) st_block "$src" "$fs" ;;
        *) st_unknown "its file system ($fs, $src) is not on a block device" ;;
      esac ;;
  esac
  # fscrypt: a folder encrypted on its own on ext4 or f2fs (lsattr's E).
  if [ "$ST_STATE" = plain ] && { [ "$fs" = ext4 ] || [ "$fs" = f2fs ]; } && command -v lsattr >/dev/null 2>&1; then
    attr="$(st_cmd lsattr -d -- "$p" | awk '{print $1}')" || attr=""
    case "$attr" in *E*) st_crypt "fscrypt folder encryption" "$fs at $target" ;; esac
  fi
  return 0
}

# The verdict for a path: the file system that holds it (as st_fs), and
# every file system mounted inside it, each as well: encrypted only if all
# of them are.
st_location() { # <path>
  local q p rc=0 line t s f vol=""
  ST_STATE=""; ST_KIND=""; ST_DESC=""; ST_WHY=""; ST_VOLATILE=""; ST_DISKS=""; ST_LOST_INSIDE=""
  command -v findmnt >/dev/null 2>&1 || { st_unknown "findmnt (util-linux) is not installed"; return 0; }
  # The path with its links resolved (q), and the nearest part of it that
  # exists (p).
  line="$(st_cmd bash -c 'q="$(readlink -m -- "$1")" || exit 1; p="$q"
    while [ ! -e "$p" ] && [ "$p" != / ]; do p="${p%/*}"; p="${p:-/}"; done
    printf "%s\n%s\n" "$q" "$p"' _ "$1")" || rc=$?
  q="$(sed -n 1p <<<"$line")"; p="$(sed -n 2p <<<"$line")"
  if [ "$rc" != 0 ] || [ -z "$p" ]; then
    if st_late "$rc"; then st_unknown "looking at it did not finish within $STORAGE_TIMEOUT seconds (a network mount that does not answer?)"
    else st_unknown "it cannot be looked at"; fi
    return 0
  fi
  # (The last of several file systems mounted at one place is the one seen
  # there: on Unraid an overlay over /usr's squashfs.)
  line="$(st_cmd findmnt -rn -v -T "$p" -o TARGET,SOURCE,FSTYPE | tail -1)" || rc=$?
  if st_late "$rc"; then st_unknown "findmnt did not answer within $STORAGE_TIMEOUT seconds (a network mount that does not answer?)"; return 0; fi
  t=""; s=""; f=""
  read -r t s f <<<"$line" || true
  [ -n "$f" ] || { st_unknown "findmnt finds no file system for $p"; return 0; }
  t="$(st_decode "$t")"
  case "$f" in
    tmpfs|ramfs|rootfs) vol="memory ($f at $t)" ;;
    overlay) vol="$(st_overlay_memory "$t")" ;;
  esac
  st_fs "$p" "$t" "$(st_decode "$s")" "$f"
  [ "$q" = / ] || st_inside "$q"
  ST_VOLATILE="$vol"
}

# An overlay whose upper layer, where what is written goes, is in memory (as
# /usr on Unraid): prints what holds it; nothing when it is not, or cannot be
# told.
st_overlay_memory() { # <mount point>
  local upper line t f
  upper="$(st_cmd findmnt -rn -v -M "$1" -o FSTYPE,OPTIONS | awk '$1 == "overlay" { o = $2 } END { print o }' | tr ',' '\n' | sed -n 's/^upperdir=//p')" || upper=""
  [ -n "$upper" ] || return 0
  upper="$(st_decode "$upper")"
  line="$(st_cmd findmnt -rn -v -T "$upper" -o TARGET,SOURCE,FSTYPE | tail -1)" || return 0
  t=""; f=""
  read -r t _ f <<<"$line" || true
  case "$f" in
    tmpfs|ramfs|rootfs) echo "an overlay file system at $1 that keeps what is written to it in memory ($f at $(st_decode "$t"))" ;;
  esac
  return 0
}

# The file systems mounted inside <path> (media on a disk of its own, say),
# each judged by st_fs, folded into the verdict st_fs gave for the path.
st_inside() { # <path, links resolved>
  local q="$1" list rc=0 t s f n=0 state="$ST_STATE" kind="$ST_KIND" desc="$ST_DESC" why="$ST_WHY" plain="" unknown="" mem="" inner ncrypt=0 nmem=0 lost=""
  list="$(st_cmd findmnt -rn -v -o TARGET,SOURCE,FSTYPE)" || rc=$?
  if [ "$rc" != 0 ]; then
    st_unknown "the file systems mounted inside it could not be listed (findmnt$(st_late "$rc" && echo " did not answer within $STORAGE_TIMEOUT seconds"))"
    return 0
  fi
  while read -r t s f; do
    t="$(st_decode "$t")"
    case "$t" in "$q"/*) ;; *) continue ;; esac
    # DATA_DIR's scratch folders hold nothing to keep or protect
    # (scratch_dir): what is mounted there, in memory or not, is no concern.
    case "$t" in "$q/scratch"|"$q/scratch"/*) [ "$q" != "$(realpath -m -- "$DATA_DIR")" ] || continue ;; esac
    n=$((n + 1))
    st_fs "$t" "$t" "$(st_decode "$s")" "$f"
    case "$ST_STATE" in
      plain) plain="$plain, ${t#"$q"/} ($ST_DESC)" ;;
      unknown) unknown="${t#"$q"/}: $ST_WHY" ;;
      crypt) [ -n "$kind" ] || kind="$ST_KIND"; ncrypt=$((ncrypt + 1)) ;;
      memory) mem=1; nmem=$((nmem + 1)); lost="$lost$t ($f)"$'\n' ;;
    esac
  done <<<"$list"
  ST_STATE="$state"; ST_KIND="$kind"; ST_DESC="$desc"; ST_WHY="$why"; ST_LOST_INSIDE="$lost"
  [ "$n" -gt 0 ] || return 0
  # What the ones inside are, when none is plain or unknown: "1 encrypted,
  # 2 in memory".
  inner=""
  [ "$ncrypt" = 0 ] || inner="$ncrypt encrypted"
  [ "$nmem" = 0 ] || inner="${inner:+$inner, }$nmem in memory"
  if [ -n "$plain" ]; then
    case "$state" in
      plain) st_plain "$desc; inside it, not encrypted either: ${plain#, }" ;;
      # The folder itself could not be judged (ST_WHY, which st_what would
      # show instead): what is known is that a part of it is plain.
      unknown) ST_WHY=""; st_plain "inside it not encrypted: ${plain#, }; the folder itself cannot be judged: $why" ;;
      *) st_plain "$desc, but inside it not encrypted: ${plain#, }" ;;
    esac
  elif [ "$state" = unknown ]; then :
  elif [ -n "$unknown" ]; then st_unknown "inside it, $unknown"
  elif [ "$state" = memory ] && [ -n "$kind" ] && [ -z "$mem" ]; then
    st_crypt "$kind" "$desc, and mounted inside it file system(s) that are all encrypted ($inner)"
  else
    ST_DESC="$desc; mounted inside it: $inner"
  fi
}

# ------------------------------------------------- machine-readable output ----
#
# 'status --json', 'doctor --json' and 'update --check --json' write one
# JSON document on standard output and nothing else there
# (docs/monitoring.md). main calls json_begin before anything is said: the
# document goes to the standard output it was given (kept as fd 6), and
# what the command would print there goes to /dev/null; warnings and
# errors go to standard error as always. The document's exit_code is the
# code the command exits with. One that stops before it wrote its document
# (not set up, a refusal) writes a short one instead (json_exit). Every
# string in a document passes the secret mask (json_mstr).
JSON_SCHEMA=1
JSON_OUT=0; JSON_DONE=0; JSON_WHY=""; JSON_PID=""
json_begin() {
  JSON_OUT=1; JSON_PID=$BASHPID
  exec 6>&1 >/dev/null
  trap json_exit EXIT
  # Stopped by a signal: the short document says so, with the exit code the
  # process ends with (128 and the signal's number).
  trap 'JSON_WHY="stopped by a signal (INT)"; exit 130' INT
  trap 'JSON_WHY="stopped by a signal (TERM)"; exit 143' TERM
  trap 'JSON_WHY="stopped by a signal (HUP)"; exit 129' HUP
}
# The document is written (and nothing else will be). From here on a signal
# is ignored: the process ends with the exit code the document names.
json_write() { # <document>
  JSON_DONE=1
  [ "$BASHPID" != "$JSON_PID" ] || trap '' INT TERM HUP
  printf '%s\n' "$1" >&6
}
json_exit() {
  local rc="${1:-$?}"
  [ "$JSON_DONE" = 0 ] && [ "$BASHPID" = "$JSON_PID" ] || return 0
  [ "$rc" != 0 ] || rc=1
  local why="$JSON_WHY"
  [ -n "$why" ] || why="the command stopped before it could look (see its standard error)"
  mask_load
  json_write "{\"schema\": $JSON_SCHEMA, \"tool_version\": $(json_str "$EIGENMATRIX_VERSION"), \"ok\": false, \"ready\": false, \"exit_code\": $rc, \"error\": $(json_mstr "$why")}"
}
# This install's secrets (secret_values), read once, for json_mstr.
# Callers that invoke $(json_mstr ...) in subshells call mask_load once in the
# parent shell first so subshells inherit MASK_VALUES via copy-on-write instead
# of re-reading SECRETS_DIR on every field.
MASK_VALUES=(); MASK_LOADED=0; MASK_LOADED_DIR=""
mask_load() {
  if [ "$MASK_LOADED" = 1 ] && [ "$MASK_LOADED_DIR" = "${SECRETS_DIR-}" ]; then
    return 0
  fi
  MASK_LOADED=1
  MASK_LOADED_DIR="${SECRETS_DIR-}"
  mapfile -t MASK_VALUES < <(secret_values 2>/dev/null || true)
}
# <text> as a JSON string, each of this install's secrets in it as
# [a secret], as secret_mask says them.
json_mstr() { # <text>
  local t="$1" v
  mask_load
  for v in ${MASK_VALUES[@]+"${MASK_VALUES[@]}"}; do [ -z "$v" ] || t="${t//"$v"/[a secret]}"; done
  json_str "$t"
}
json_bool() { if [ "$1" = 1 ] || [ "$1" = true ]; then echo true; else echo false; fi; }
json_num() { if [[ $1 =~ ^-?(0|[1-9][0-9]*)$ ]]; then echo "$1"; else echo null; fi; }
json_float() { if [[ $1 =~ ^-?(0|[1-9][0-9]*)(\.[0-9]+)?$ ]]; then echo "$1"; else echo null; fi; }
json_write_masked() { # <json document>
  local doc="$1" v e
  mask_load
  for v in ${MASK_VALUES[@]+"${MASK_VALUES[@]}"}; do
    [ -z "$v" ] || {
      e="$(json_str "$v")"; e="${e#\"}"; e="${e%\"}"
      [ "$e" = "$v" ] || doc="${doc//"$e"/[a secret]}"
      doc="${doc//"$v"/[a secret]}"
    }
  done
  json_write "$doc"
}
json_tool() { # the "tool_version" and "tool_commit" members
  local commit; commit="$(tool_commit)"
  printf '"tool_version": %s, "tool_commit": %s' "$(json_str "$EIGENMATRIX_VERSION")" \
    "$([ -n "$commit" ] && json_str "$commit" || echo null)"
}

# doctor's lines. One call records a check: its section (CK_SECTION, set
# where the section starts), its id (stable, in docs/monitoring.md, unique
# within the section's checks), its state and its text; in the text form it
# prints it as a line '  <state> <text>' and the lines after it indented,
# and counts it in cmd_doctor's ok and bad. The JSON form (doctor_json)
# reads the records. A check made once per thing (a swap device, a folder)
# names it in CK_SUBJECT (CK_SUBJECT=<thing> ck ...).
CK_SECTION=""; CK_SUBJECT=""
CK_SEC=(); CK_ID=(); CK_ST=(); CK_MSG=(); CK_SUB=()
ck() { # <ok|FAIL|hint|note|skip> <id> <text> [<more lines>...]
  local st="$1" id="$2" msg; shift 2
  msg="$*"
  CK_SEC+=("$CK_SECTION"); CK_ID+=("$id"); CK_ST+=("$st"); CK_MSG+=("$msg"); CK_SUB+=("$CK_SUBJECT")
  printf '  %-5s %s\n' "$st" "$1"
  [ $# -lt 2 ] || printf '        %s\n' "${@:2}"
  case "$st" in ok) ok=$((ok + 1)) ;; FAIL) bad=$((bad + 1)) ;; esac
  return 0
}
# The document of 'doctor --json' (docs/monitoring.md) from the records.
doctor_json() { # <exit code>
  local i st items="" n_ok=0 n_fail=0 n_hint=0 n_note=0 n_skip=0 sub
  mask_load
  for ((i = 0; i < ${#CK_ID[@]}; i++)); do
    st="${CK_ST[i]}"
    case "$st" in
      ok) n_ok=$((n_ok + 1)) ;; FAIL) st=fail; n_fail=$((n_fail + 1)) ;;
      hint) n_hint=$((n_hint + 1)) ;; note) n_note=$((n_note + 1)) ;; skip) n_skip=$((n_skip + 1)) ;;
    esac
    sub=""; [ -z "${CK_SUB[i]}" ] || sub=", \"subject\": $(json_mstr "${CK_SUB[i]}")"
    items+="${items:+,}"$'\n'"    {\"section\": $(json_str "${CK_SEC[i]}"), \"id\": $(json_str "${CK_ID[i]}")$sub, \"state\": \"$st\", \"message\": $(json_mstr "${CK_MSG[i]}")}"
  done
  json_write "{
  \"schema\": $JSON_SCHEMA,
  $(json_tool),
  \"ok\": $(json_bool "$([ "$1" = 0 ] && echo 1)"),
  \"exit_code\": $1,
  \"counts\": {\"ok\": $n_ok, \"fail\": $n_fail, \"hint\": $n_hint, \"note\": $n_note, \"skip\": $n_skip},
  \"checks\": [$items
  ]
}"
}

# -------------------------------------------------------------- diagnose ----
#
# 'eigenmatrix diagnose': one archive to attach to a report of a problem
# (docs/troubleshooting.md#a-diagnostic-bundle). It only reads (the shared
# lock: CMD_READS_ONLY), starts nothing and changes nothing; it writes the
# archive (600) and nothing else, and refuses to write one that still holds
# a secret (diag_gate). Everything goes through a folder of its own in
# DATA_DIR (700, as backup stages its archive), removed on every way out.
# What is in it is listed in its MANIFEST.txt and in the docs:
#   MANIFEST.txt        what is in it and what was replaced, by which rule
#   version.txt         this tool's version
#   host.txt            the system, Docker and Compose, the host checks, the
#                       file systems of DATA_DIR and BACKUP_DIR
#   status.json         'status --json'
#   doctor.json         'doctor --json'
#   stamp.txt           the server stamp (public: its name, where its
#                       data is, the signing key's public half)
#   settings.txt        the settings the files and the environment set, as
#                       NAME=value: a secret setting's value hidden,
#                       every secret replaced
#   containers.txt      each container: state, health, image and digest
#   config/             homeserver.yaml, the web client's config.json, the
#                       sign-in service's config.yaml and compose.yaml,
#                       masked as 'config show' masks them
#   custom/             custom/synapse.yaml and custom/element.json masked
#                       the same way, and the names of custom/element-assets
#   logs/<service>.log  the last DIAG_LOG_LINES lines of each service's log
# Every file then passes diag_redact: the secrets eigenmatrix knows, tokens,
# passwords and keys by their patterns, and (unless --keep-ids) the people:
# e-mail addresses, IP addresses and the user part of Matrix IDs, each
# distinct value as a placeholder of its own (the same in every file); with
# --anonymize also the server name and every host name of the settings.
DIAGNOSE_USAGE="usage: eigenmatrix diagnose [--output FILE] [--anonymize] [--keep-ids]"
DIAG_LOG_LINES=300
DIAG_LINE_MAX=16384   # longer lines are cut (diag_redact)
DIAG_STAGE=""; DIAG_TMP=""; DIAG_VALS=""; DIAG_FORMS=""; DIAG_CHILD=""
diag_cleanup() {
  [ -z "$DIAG_CHILD" ] || diag_kill "$DIAG_CHILD"
  [ -z "$DIAG_STAGE" ] || rm -rf -- "$DIAG_STAGE"
  [ -z "$DIAG_TMP" ] || rm -f -- "$DIAG_TMP"
  [ -z "$DIAG_VALS" ] || rm -f -- "$DIAG_VALS"
  [ -z "$DIAG_FORMS" ] || rm -f -- "$DIAG_FORMS"
  DIAG_STAGE=""; DIAG_TMP=""; DIAG_VALS=""; DIAG_FORMS=""; DIAG_CHILD=""
}
# Stop <pid> and every process it started (the collection, on a signal).
diag_kill() { # <pid>
  local pid="$1" p s f kids=()
  for p in /proc/[0-9]*/stat; do
    s="$(cat -- "$p" 2>/dev/null)" || continue
    s="${s##*) }"; read -r -a f <<<"$s"
    [ "${f[1]:-}" != "$pid" ] || { p="${p#/proc/}"; kids+=("${p%/stat}"); }
  done
  kill "$pid" 2>/dev/null || true
  for p in ${kids[@]+"${kids[@]}"}; do diag_kill "$p"; done
}

cmd_diagnose() {
  local out="" anon=0 keep_ids=0 name dir top locked=0 f short
  while [ $# -gt 0 ]; do
    case "$1" in
      --output) [ $# -ge 2 ] && [ -n "$2" ] || die "$DIAGNOSE_USAGE"; out="$2"; shift 2 ;;
      --anonymize) anon=1; shift ;;
      --keep-ids) keep_ids=1; shift ;;
      -h|--help|help) echo "$DIAGNOSE_USAGE"; return 0 ;;
      *) die "$DIAGNOSE_USAGE" ;;
    esac
  done
  check_tools; tar_check
  require_init may-be-locked
  ! store_locked || locked=1
  name="eigenmatrix-diagnose-$(date -u +%Y%m%d-%H%M%S)"
  [ "$anon" = 1 ] || name="$name-$(printf '%s' "$MATRIX_SERVER_NAME" | sha256sum | cut -c1-8)"
  [ -n "$out" ] || out="$PWD/$name.tar.gz"
  case "$out" in /*) ;; *) out="$PWD/$out" ;; esac
  dir="$(dirname -- "$out")"
  [ -d "$dir" ] || die "there is no folder $dir to write $out into"
  [ ! -e "$out" ] && [ ! -L "$out" ] || die "$out is there already; eigenmatrix does not replace it (--output names another file)"

  diag_leftovers_clear
  trap diag_cleanup EXIT
  trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
  DIAG_STAGE="$(umask 077; mktemp -d "$DATA_DIR/$DIAG_PREFIX.XXXXXX")" || die "cannot write in $DATA_DIR"
  echo "$$" > "$DIAG_STAGE/pid"
  top="$DIAG_STAGE/$name"
  (umask 077; mkdir -p "$DIAG_STAGE/raw/config" "$DIAG_STAGE/raw/custom" "$DIAG_STAGE/raw/logs" "$top")
  : > "$DIAG_STAGE/timeouts"

  # The values to look for: in the secrets folder, kept as doctor keeps
  # its list (in the secrets folder, which is in memory when the secrets
  # are kept encrypted); none while they are locked.
  if [ "$locked" = 0 ]; then
    DIAG_VALS="$(mktemp "$SECRETS_DIR/.eigenmatrix-new.XXXXXX" 2>/dev/null)" \
      || die "cannot write in $SECRETS_DIR, where the list of the secrets to look for is kept (run diagnose as the user who runs eigenmatrix)"
    diag_values > "$DIAG_VALS"
    DIAG_FORMS="$(mktemp "$SECRETS_DIR/.eigenmatrix-new.XXXXXX" 2>/dev/null)" \
      || die "cannot write in $SECRETS_DIR, where the list of the secrets to look for is kept (run diagnose as the user who runs eigenmatrix)"
    diag_forms "$DIAG_VALS" > "$DIAG_FORMS"
  fi
  # A secret too short to tell from ordinary text is neither replaced nor
  # looked for: named (never its value).
  short="$(diag_short_secrets | paste -sd' ' -)"
  [ "$locked" = 1 ] || [ -z "$short" ] \
    || warn "too short to be told from ordinary text, so not replaced and not looked for in the bundle: $short (8 characters at least; 'eigenmatrix doctor' says more)"
  [ "$locked" = 0 ] \
    || warn "the secrets are locked: their values cannot be read, so they are neither replaced nor looked for in the bundle (only the rules by pattern and by name apply). Read the bundle before you share it"

  info "collecting (doctor checks from this machine; this takes a minute)"
  diag_collect "$DIAG_STAGE/raw" &
  DIAG_CHILD=$!
  wait "$DIAG_CHILD" || true
  DIAG_CHILD=""
  info "replacing secrets$([ "$keep_ids" = 1 ] || echo ", addresses and user names")$([ "$anon" = 0 ] || echo ", and the server's names")"
  diag_hosts "$anon" > "$DIAG_STAGE/hosts"
  (cd "$DIAG_STAGE/raw" && find . -type f -printf '%P\n' | LC_ALL=C sort) > "$DIAG_STAGE/files"
  : > "$DIAG_STAGE/map"; : > "$DIAG_STAGE/counts"
  while IFS= read -r f; do
    (umask 077; mkdir -p "$(dirname "$top/$f")")
    diag_redact "$keep_ids" "$anon" < "$DIAG_STAGE/raw/$f" > "$top/$f"
  done < "$DIAG_STAGE/files"
  diag_manifest "$anon" "$keep_ids" "$locked" "$short" > "$top/MANIFEST.txt"
  rm -rf -- "$DIAG_STAGE/raw" "$DIAG_STAGE/map"

  # Nothing is written that still holds a secret.
  diag_gate "$top" || exit 1
  [ -z "$DIAG_VALS" ] || { rm -f -- "$DIAG_VALS"; DIAG_VALS=""; }
  [ -z "$DIAG_FORMS" ] || { rm -f -- "$DIAG_FORMS"; DIAG_FORMS=""; }

  DIAG_TMP="$(umask 077; mktemp "$dir/.eigenmatrix-diagnose.XXXXXX")" || die "cannot write in $dir"
  (umask 077; tar -czf "$DIAG_TMP" -C "$DIAG_STAGE" --sort=name --owner=0 --group=0 --numeric-owner "$name") \
    || die "could not write the archive into $dir; nothing was written"
  chmod 600 "$DIAG_TMP"
  mv -nT -- "$DIAG_TMP" "$out" 2>/dev/null && [ ! -e "$DIAG_TMP" ] \
    || die "$out could not be written (is it there already?); nothing was written"
  DIAG_TMP=""
  diag_cleanup
  trap - EXIT INT TERM HUP
  info "wrote $out"
  echo "Read it before you share it: MANIFEST.txt in it says what was replaced and what was"
  echo "not (docs/troubleshooting.md#a-diagnostic-bundle)."
  if [ "$locked" = 1 ]; then
    echo "The secrets were locked, so their values were not looked for: it may hold one."
  elif [ -n "$short" ]; then
    echo "It may hold these secrets, too short to look for: $short."
  else
    echo "It holds no secret eigenmatrix knows of."
  fi
}

# The secrets diagnose looks for, one per line: secret_values.
diag_values() { secret_values 2>/dev/null | awk 'length($0) >= 8 && !seen[$0]++' || true; }

# The secrets that are set but shorter than secret_values takes (8
# characters), by name, one per line: they cannot be told from ordinary
# text, so they are neither replaced nor looked for.
diag_short_secrets() {
  local name v f l tv
  for name in "${SETTING_ALL[@]}"; do
    { [ "${SETTING_USE[$name]}" = secret ] && [ "$name" != LIVEKIT_API_KEY ]; } || [ "${SETTING_KIND[$name]}" = secret ] || continue
    for v in "${!name:-}" "$(f="$(secret_setting_file "$name")"; [ ! -f "$f" ] || cat -- "$f" 2>/dev/null)"; do
      [ -n "$v" ] || continue
      if [ "$name" = PROXY_ACME_DNS_ENV ]; then
        while IFS= read -r l || [ -n "$l" ]; do
          case "$l" in ""|\#*) continue ;; *=*) ;; *) continue ;; esac
          tv="${l#*=}"
          [ ${#tv} -ge 8 ] || { echo "$name"; break 2; }
        done <<<"$v"
      elif [ ${#v} -lt 8 ]; then
        echo "$name"; break
      fi
    done
  done | awk '!seen[$0]++'
}

# The staging folders of earlier runs that were killed (SIGKILL, a power
# cut) before they could remove them: their process is gone. Removed; one
# whose run is still going is left alone.
DIAG_PREFIX=.diagnose
diag_leftovers() {
  local d p
  for d in "$DATA_DIR/$DIAG_PREFIX".*; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    p="$(cat -- "$d/pid" 2>/dev/null)" || p=""
    if [[ $p =~ ^[0-9]+$ ]] && [ -d "/proc/$p" ] && [ "$(readlink "/proc/$p/exe" 2>/dev/null)" = "$(readlink /proc/$$/exe)" ]; then continue; fi
    # (Without a pid file, one just made by a run now starting: left a minute.)
    [ -n "$p" ] || [ -n "$(find "$d" -maxdepth 0 -mmin +1 2>/dev/null)" ] || continue
    echo "$d"
  done
}
diag_leftovers_clear() {
  local d
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    rm -rf -- "$d" && info "removed $d, left by an earlier diagnose that was stopped"
  done < <(diag_leftovers)
}

# <command> in the background, given <seconds> at most: then it is stopped,
# with what it started, and the MANIFEST says so (DIAG_STAGE/timeouts).
diag_bounded() { # <seconds> <what> <command>...
  local t=$(( $1 * 5 )) what="$2" pid i=0
  shift 2
  "$@" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$t" ]; then
      diag_kill "$pid"; wait "$pid" 2>/dev/null || true
      echo "$what: timed out after $(( t / 5 )) seconds" >> "$DIAG_STAGE/timeouts"
      return 0
    fi
    sleep 0.2; i=$((i + 1))
  done
  wait "$pid" 2>/dev/null || true
}

# Each secret of <file of values> in every form diagnose replaces, as
# "<rule>\t<text>", longest first: as it is (secret), percent-encoded in
# upper and lower case (secret-url), in base64 (diag_encoded: three
# alignments, standard and URL-safe; secret-base64), in hex, lower and
# upper case (secret-hex).
diag_forms() { # <file of values>
  local v e
  {
    while IFS= read -r v; do
      [ -n "$v" ] || continue
      printf 'secret\t%s\n' "$v"
      e="$(urlenc "$v")"
      [ "$e" = "$v" ] || printf 'secret-url\t%s\n' "$e" "$(sed 's/%[0-9A-F][0-9A-F]/\L&/g' <<<"$e")"
    done < "$1"
    diag_encoded base64 "$1" | sed 's/^/secret-base64\t/'
    diag_encoded hex "$1" | while IFS= read -r e; do printf 'secret-hex\t%s\n' "$e" "${e^^}"; done
  } | awk -F '\t' 'length($2) >= 8 && !seen[$2]++ { print length($2) "\t" $0 }' | LC_ALL=C sort -rn -s -k1,1 | cut -f2-
}

# Every file of the bundle, unredacted, into <folder> (private: in the
# staging folder). Reads only.
diag_collect() { # <folder>
  local d="$1" svc rel
  tool_version > "$d/version.txt"
  diag_bounded 60 host.txt diag_to "$d/host.txt" diag_host
  # status and doctor as --json gives them, each in a process of its own.
  diag_bounded 120 status.json diag_json_of status "$d/status.json"
  diag_bounded 300 doctor.json diag_json_of doctor "$d/doctor.json"
  diag_settings > "$d/settings.txt" || true
  [ ! -r "$STAMP_FILE" ] || cat -- "$STAMP_FILE" > "$d/stamp.txt" || true
  diag_bounded 60 containers.txt diag_to "$d/containers.txt" diag_containers
  if hs_is_synapse; then
    ( config_show synapse 0 ) > "$d/config/homeserver.yaml" 2>/dev/null || echo "# not readable or not there yet" > "$d/config/homeserver.yaml"
  else
    ( config_show homeserver 0 ) > "$d/config/homeserver.toml" 2>/dev/null || echo "# not readable or not there yet" > "$d/config/homeserver.toml"
  fi
  if [ "$ENABLE_ELEMENT" = true ]; then
    ( config_show element 0 ) > "$d/config/element-config.json" 2>/dev/null || echo "not readable or not there yet" > "$d/config/element-config.json"
  fi
  if [ "$AUTH" = mas ] && [ -f "$DATA_DIR/mas/config.yaml" ]; then
    diag_masked yaml < "$DATA_DIR/mas/config.yaml" > "$d/config/mas-config.yaml" || true
  fi
  [ ! -f "$COMPOSE_FILE" ] || diag_masked yaml < "$COMPOSE_FILE" > "$d/config/compose.yaml" || true
  # Each bridge's config, as 'config show <bridge>' shows it (in the secrets
  # folder: not while the secrets are locked).
  if ! store_locked; then
    for rel in $BRIDGES; do
      ( config_show "$rel" 0 ) > "$d/config/bridge-$rel.yaml" 2>/dev/null || echo "# not readable or not there yet" > "$d/config/bridge-$rel.yaml"
    done
  fi
  if custom_tree >/dev/null 2>&1; then
    for rel in synapse.yaml homeserver.toml element.json; do
      [ -f "$CUSTOM_DIR/$rel" ] || continue
      case "$rel" in
        *.yaml) diag_masked yaml < "$CUSTOM_DIR/$rel" > "$d/custom/$rel" || true ;;
        *.json) diag_masked json < "$CUSTOM_DIR/$rel" > "$d/custom/$rel" || true ;;
        *) secret_mask < "$CUSTOM_DIR/$rel" > "$d/custom/$rel" || true ;;
      esac
    done
    for rel in "$CUSTOM_DIR"/bridges/*.yaml; do
      [ -f "$rel" ] || continue
      mkdir -p "$d/custom/bridges"
      diag_masked yaml < "$rel" > "$d/custom/bridges/${rel##*/}" || true
    done
    if [ -d "$CUSTOM_ASSETS" ]; then
      find "$CUSTOM_ASSETS" -type f -printf '%P\t%s bytes\n' | LC_ALL=C sort > "$d/custom/element-assets.txt" || true
    fi
  fi
  while IFS= read -r svc; do
    [ -n "$svc" ] || continue
    diag_bounded 60 "logs/$svc.log" diag_to "$d/logs/$svc.log" compose logs --no-color --timestamps --tail "$DIAG_LOG_LINES" "$svc"
  done < <(ready_services)
}
# <command>'s output (standard output and error) into <file>.
diag_to() { local f="$1"; shift; "$@" > "$f" 2>&1 || true; }
# 'status --json' or 'doctor --json' into <file>, in a process of its own.
diag_json_of() { # <status|doctor> <file>
  ( JSON_OUT=1; JSON_DONE=0; JSON_PID=$BASHPID; trap json_exit EXIT; exec 6>"$2" >/dev/null 2>&1
    if [ "$1" = status ]; then cmd_status --json; else cmd_doctor --json; fi ) || true
}

# A configuration file (standard input) as 'config show' shows it: each
# secret as [hidden], and the value of a key whose name reads as a
# secret's hidden (config_mask).
diag_masked() { # <yaml|json>
  local text v
  text="$(cat; echo .)"; text="${text%.}"
  [ -z "$DIAG_VALS" ] || while IFS= read -r v; do [ -z "$v" ] || text="${text//"$v"/[hidden]}"; done < "$DIAG_VALS"
  printf '%s' "$text" | config_mask "$1"
}

# What the host is: the system, Docker and Compose, the host checks, and
# the file systems of DATA_DIR and BACKUP_DIR (no other mount, and not the
# machine's name).
diag_host() {
  local f p v
  echo "eigenmatrix: $(tool_version)"
  echo "kernel: $(uname -srv) ($(uname -m))"
  v=""; [ ! -r /etc/os-release ] || v="$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | tr -d '"' | head -1)"
  echo "distribution: ${v:-unknown}"
  [ ! -f /etc/unraid-version ] || echo "unraid: $(sed -n 's/^version="\(.*\)"$/\1/p' /etc/unraid-version)"
  echo "processors: $(nproc 2>/dev/null || echo '?')"
  echo "memory: $(awk '/^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 } END { printf "%d MB, %d MB available", t / 1024, a / 1024 }' /proc/meminfo 2>/dev/null)"
  echo "bash: $BASH_VERSION"
  echo "docker: $(docker version --format 'client {{.Client.Version}}, engine {{.Server.Version}} (API {{.Server.APIVersion}}, {{.Server.Os}}/{{.Server.Arch}})' 2>/dev/null || echo 'not answering')"
  echo "compose: $(docker compose version --short 2>/dev/null || echo 'not found') (tested with $COMPOSE_TESTED and newer)"
  echo "docker info: $(docker info --format 'storage {{.Driver}}, cgroup {{.CgroupDriver}} v{{.CgroupVersion}}, security:{{range .SecurityOptions}} {{.}}{{end}}' 2>/dev/null || echo '?')"
  if [ -r /sys/fs/selinux/enforce ]; then
    echo "selinux: $([ "$(cat /sys/fs/selinux/enforce)" = 1 ] && echo enforcing || echo permissive)"
  else
    echo "selinux: not in use"
  fi
  echo "apparmor: $([ "$(cat /sys/module/apparmor/parameters/enabled 2>/dev/null)" = Y ] && echo enabled || echo 'not in use')"
  echo "host checks: the basic programs passed (every command checks them first); GNU tar $(tar --version 2>/dev/null | head -1 | awk '{ print $NF }'), passed"
  echo "setpriv: $(command -v setpriv >/dev/null 2>&1 && echo found || echo 'not found')"
  echo "run as: uid $(id -u); RUN_UID:RUN_GID $RUN_UID:$RUN_GID"
  for p in DATA_DIR MEDIA_DIR BACKUP_DIR; do
    [ "$p" != MEDIA_DIR ] || [ "$MEDIA_SEPARATE" = 1 ] || continue
    f="${!p}"
    if st_cmd test -d "$f"; then
      echo "$p: $(st_cmd df -P -T -- "$f" | awk 'NR == 2 { printf "%s, %d MB free of %d MB", $2, $5 / 1024, $3 / 1024 }')"
    else
      echo "$p: not there"
    fi
  done
  # The media, cheaply: where, and its size as the last backup measured it.
  v="$(backup_record_get ok_size_media)"
  echo "media: $([ "$MEDIA_SEPARATE" = 1 ] && echo "in MEDIA_DIR, a folder of its own" || echo "in DATA_DIR")$([[ $v =~ ^[0-9]+$ ]] && [ "$v" != 0 ] && echo ", $(space_human "$v") at the last backup" || true)$([ -z "$(media_retired_places)" ] || echo "; an old copy a move left is there")"
}

# The settings the settings files and the environment set, NAME=value, in
# table order (comments and the files' layout left out). A secret setting
# is [hidden], and every secret in a value is [hidden] too.
diag_settings() {
  local name v where
  for where in "$(basename "$CONFIG_FILE")" "$(basename "$INTEGRATIONS_FILE")" environment; do
    echo "# $where"
    for name in "${SETTING_ALL[@]}"; do
      case "$where" in
        environment) case " $ENV_SETTINGS " in *" $name "*) ;; *) continue ;; esac ;;
        "$(basename "$CONFIG_FILE")") case "$CONFIG_NAMES" in *" $name "*) ;; *) continue ;; esac ;;
        *) case "$INTEGRATION_NAMES" in *" $name "*) ;; *) continue ;; esac ;;
      esac
      v="${!name:-}"
      if { [ "${SETTING_USE[$name]}" = secret ] || [ "${SETTING_KIND[$name]}" = secret ]; } && [ -n "$v" ]; then v="[hidden]"; fi
      printf '%s=%s\n' "$name" "$v"
    done
  done | diag_masked_values
}
diag_masked_values() {
  local text v
  text="$(cat; echo .)"; text="${text%.}"
  [ -z "$DIAG_VALS" ] || while IFS= read -r v; do [ -z "$v" ] || text="${text//"$v"/[hidden]}"; done < "$DIAG_VALS"
  printf '%s' "$text"
}

# The stack's containers, as 'docker compose ps' and the images they run:
# service, state, health, started, image, image ID, digest.
diag_containers() {
  local ids line img
  ids="$(compose ps -aq 2>/dev/null || true)"
  [ -n "$ids" ] || { echo "no container"; return 0; }
  printf 'SERVICE\tSTATE\tHEALTH\tRESTARTS\tSTARTED\tIMAGE\tIMAGE ID\tDIGEST\n'
  # shellcheck disable=SC2086
  docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}	{{.State.Status}}	{{if .State.Health}}{{.State.Health.Status}}{{else}}-{{end}}	{{.RestartCount}}	{{.State.StartedAt}}	{{.Config.Image}}	{{.Image}}' $ids 2>/dev/null \
    | LC_ALL=C sort | while IFS= read -r line; do
        img="${line##*$'\t'}"
        printf '%s\t%s\n' "$line" "$(docker image inspect -f '{{join .RepoDigests " "}}' "$img" 2>/dev/null || echo -)"
      done
}

# The host names --anonymize replaces, longest first: "<name>\t<placeholder>"
# per line (the server name, every *_HOST setting that is a name, the
# names PROXY_TLS_NAMES adds, the sign-in provider's).
diag_hosts() { # <anonymize: 1/0>
  [ "$1" = 1 ] || return 0
  local name v h t n k svc p
  {
    printf '%s\t<server-name>\n' "$MATRIX_SERVER_NAME"
    # Every setting whose kind holds a host name, an address or a URL (the
    # settings table's kinds), and the ones that name a place in their text.
    for name in "${SETTING_NAMES[@]}" TURN_URIS; do
      k="${SETTING_KIND[$name]:-}"
      case "$name:$k" in
        TURN_URIS:*|*:host|*:servername|*:url|*:weburl|*:dbhost|*:tlsnames|*:mailhost|*:serverlist|*:proxyaddr) ;;
        *) continue ;;
      esac
      v="${!name:-}"; [ -n "$v" ] || continue
      h="${name,,}"; h="${h//_/-}"; n=0
      for t in ${v//[,;]/ }; do
        t="${t#*://}"; t="${t#turn:}"; t="${t#turns:}"; t="${t#stun:}"; t="${t##*@}"
        t="${t%%[/?#]*}"; t="${t%:*}"
        case "$t" in *[A-Za-z]*.*|*.*[A-Za-z]*) ;; *) continue ;; esac
        case "$t" in *[!A-Za-z0-9.-]*) continue ;; esac
        n=$((n + 1))
        printf '%s\t<%s%s>\n' "$t" "$h" "$([ "$n" = 1 ] || echo "-$n")"
      done
    done
    # Names and ids that point at this server or its provider.
    for name in ELEMENT_BRAND OIDC_ISSUER OIDC_CLIENT_ID OIDC_NAME; do
      v="${!name:-}"; [ ${#v} -lt 3 ] || { h="${name,,}"; printf '%s\t<%s>\n' "$v" "${h//_/-}"; }
    done
    # The signing key's public half, in the stamp (it names the server).
    for k in SIGNING_KEY NEXT_SIGNING_KEY; do
      v="$(stamp_get "$k")"; v="${v##* }"
      [ ${#v} -lt 16 ] || printf '%s\t<signing-key>\n' "$v"
    done
    # The folders, and the compose project in the names Docker gives.
    for p in "DATA_DIR:data" "MEDIA_DIR:media" "BACKUP_DIR:backups" "SECRETS_HOME:secrets" "SELF_DIR:checkout"; do
      v="${p%%:*}"; v="${!v:-}"; [ ${#v} -lt 2 ] || printf '%s\t<%s>\n' "$v" "${p#*:}"
    done
    printf '%s\t<settings-folder>\n' "$(dirname "$CONFIG_FILE")"
    while IFS= read -r svc; do
      [ -z "$svc" ] || printf '%s\t<project>-%s-\n' "$COMPOSE_PROJECT-$svc-" "$svc"
    done < <(ready_services)
    printf '%s\t<project>_default\n' "${COMPOSE_PROJECT}_default"
    printf '%s\t/run/eigenmatrix/<project>-\n' "/run/eigenmatrix/$COMPOSE_PROJECT-"
  } | awk -F '\t' 'length($1) > 1 && !seen[$1]++ { print length($1) "\t" $0 }' | sort -rn -s -k1,1 | cut -f2-
}

# The redaction (standard input to standard output), as awk (POSIX: no
# interval expressions, no gawk extensions), every rule in this order:
#   private-key  a private key block (PEM, -----BEGIN ... PRIVATE KEY-----,
#                also written on one line) is replaced by <private key removed>
#   secret, secret-url, secret-base64, secret-hex
#                each secret eigenmatrix knows (DIAG_FORMS): as it is,
#                percent-encoded, base64 (diag_encoded) and hex: <secret>
#   age-key      an age private key (AGE-SECRET-KEY-1...)
#   auth-header  the value of an Authorization header
#   bearer       a token after "Bearer"
#   query-token  the value of access_token=, refresh_token=, id_token=,
#                login_token=, client_secret=, password=, passwd=, token=
#   json-secret  the value of "password", "access_token", "refresh_token",
#                "token", "client_secret", "secret" in JSON
#   uri-password the password of a URI (scheme://user:password@host)
#   matrix-token a Synapse or MAS token (syt_, syr_, mat_, mar_, mct_,
#                mcr_, mas_: 20 characters or more, with a digit)
#   matrix-id    the user part of a Matrix ID (@alice:example.com becomes
#                @<user-1>:example.com); eigenmatrix's own account kept;
#                not with --keep-ids
#   email        an e-mail address: <email-1>
#   ipv4, ipv6   a public IP address: <ip4-1>, <ip6-1>; the ones that
#                identify nobody are kept: private (RFC 1918, fc00::/7),
#                shared (100.64/10), link-local, loopback, unspecified and
#                the documentation ranges
#   host         with --anonymize: each name of diag_hosts
# The placeholders of a run are kept in DIAG_STAGE/map, so one value gets
# the same one in every file; DIAG_STAGE/counts gets "<rule> <count>" per
# file. With DIAG_CHECK=1 nothing is written but "<rule>" for each rule that
# would still change something: the gate (diag_gate).
DIAG_AWK='
function count(r) { n_rule[r]++ }
function repl_all(s, from, to, r,   out, i) {
  out = ""
  while ((i = index(s, from)) > 0) { out = out substr(s, 1, i - 1) to; s = substr(s, i + length(from)); count(r) }
  return out s
}
function ph(kind, value, prefix,   k) {
  k = kind SUBSEP value
  if (!(k in map)) { cnt[prefix]++; map[k] = "<" prefix "-" cnt[prefix] ">"; newmap[k] = 1 }
  return map[k]
}
function octets_ok(m,   p, n, i) {
  n = split(m, p, ".")
  if (n != 4) return 0
  for (i = 1; i <= 4; i++) if (p[i] + 0 > 255 || length(p[i]) > 3) return 0
  return 1
}
function ip4_kind(m,   p) {
  split(m, p, ".")
  if (p[1] == 127 || m == "0.0.0.0" || m == "255.255.255.255") return ""
  if ((p[1] == 192 && p[2] == 0 && p[3] == 2) || (p[1] == 198 && p[2] == 51 && p[3] == 100) || (p[1] == 203 && p[2] == 0 && p[3] == 113)) return ""
  if (p[1] == 10 || (p[1] == 172 && p[2] >= 16 && p[2] <= 31) || (p[1] == 192 && p[2] == 168) || (p[1] == 100 && p[2] >= 64 && p[2] <= 127) || (p[1] == 169 && p[2] == 254)) return ""
  return "ip4"
}
function ip6_ok(m,   g, n, i, colons, t) {
  if (m !~ /[0-9A-Fa-f]/) return 0
  if (index(m, ":::")) return 0
  t = m; colons = gsub(/:/, ":", t)
  if (!index(m, "::") && colons != 7) return 0
  if (colons > 7) return 0
  n = split(m, g, ":")
  for (i = 1; i <= n; i++) if (length(g[i]) > 4) return 0
  return 1
}
function rep(kind, m, prev, next_,   k, i, l, r) {
  if (kind == "age-key") { if (m ~ /<redacted>$/) return m; count(kind); return "AGE-SECRET-KEY-<redacted>" }
  if (kind == "auth-header") {
    i = index(m, ":"); r = substr(m, i + 1); sub(/^[ ]*/, "", r)
    if (r ~ /^</ || r == "") return m
    count(kind); return substr(m, 1, i) (r ~ /^"/ ? " \"" : " ") "<redacted>"
  }
  if (kind == "bearer") { count(kind); r = m; sub(/[ ]+.*$/, "", r); return r " <redacted>" }
  if (kind == "query-token") { i = index(m, "="); if (substr(m, i + 1, 1) == "[") return m; count(kind); return substr(m, 1, i) "<redacted>" }
  if (kind == "json-secret") {
    if (m ~ /:[ ]*"<redacted>"$/ || m ~ /:[ ]*"(\[hidden\]|\[a secret\]|<secret>)?"$/) return m
    i = index(substr(m, 2), "\""); count(kind); return substr(m, 1, i + 1) ": \"<redacted>\""
  }
  if (kind == "uri-password") {
    i = index(m, "://"); r = substr(m, i + 3); l = index(r, ":")
    if (substr(r, l + 1) == "<password>@" || substr(r, l + 1) ~ /^(\[hidden\]|<secret>)@$/) return m
    count(kind); return substr(m, 1, i + 2) substr(r, 1, l) "<password>@"
  }
  if (kind == "matrix-token") {
    if (prev ~ /[A-Za-z0-9]/ || length(m) < 20 || m !~ /_.*[0-9]/) return m
    count(kind); return substr(m, 1, 4) "<token>"
  }
  if (kind == "matrix-id") {
    l = substr(m, 2, index(m, ":") - 2)
    if (prev ~ /[A-Za-z0-9._%+-]/ || l == keep_user || l ~ /^</) return m
    count(kind); return "@" ph("id", m, "user") substr(m, index(m, ":"))
  }
  if (kind == "webhook" || kind == "recovery-link") {
    i = index(substr(m, 2), "/") + 1; i += index(substr(m, i + 1), "/") * (kind == "recovery-link"); r = substr(m, i + 1)
    if (r ~ /^</) return m
    count(kind); return substr(m, 1, i) ph(kind, r, kind == "webhook" ? "webhook" : "link")
  }
  if (kind == "server") {
    i = match(m, /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$/); r = substr(m, RSTART)
    if (r in ownhost || r ~ /^[0-9.]+$/) return m
    count(kind); return substr(m, 1, RSTART - 1) ph("server", tolower(r), "server")
  }
  if (kind == "email") { count(kind); return ph("email", m, "email") }
  if (kind == "ipv4") {
    if (prev ~ /[0-9.]/ || next_ ~ /[0-9]/ || !octets_ok(m)) return m
    k = ip4_kind(m); if (k == "") return m
    count(kind); return ph("ip", m, k)
  }
  if (kind == "ipv6") {
    if (prev ~ /[A-Za-z0-9_.:]/ || next_ ~ /[A-Za-z0-9_:]/ || !ip6_ok(m)) return m
    k = tolower(m)
    if (k == "::" || k == "::1" || k ~ /^2001:db8:/ || k ~ /^f[cd]/ || k ~ /^fe[89ab]/) return m
    count(kind); return ph("ip", k, "ip6")
  }
  return m
}
function apply(s, re, kind,   out, m, r, prev, st, ln) {
  out = ""
  while (match(s, re)) {
    st = RSTART; ln = RLENGTH
    m = substr(s, st, ln)
    prev = (st > 1) ? substr(s, st - 1, 1) : substr(out, length(out), 1)
    r = rep(kind, m, prev, substr(s, st + ln, 1))
    out = out substr(s, 1, st - 1) r
    s = substr(s, st + ln)
  }
  return out s
}
BEGIN {
  nv = 0
  if (vals != "") { while ((getline l < vals) > 0) if (split(l, f, "\t") == 2) { nv++; vrule[nv] = f[1]; val[nv] = f[2] } close(vals) }
  vmax = 0; for (i = 1; i <= nv; i++) if (length(val[i]) > vmax) vmax = length(val[i])
  margin = vmax + 64; if (margin < 256) margin = 256
  nh = 0
  if (hosts != "") { while ((getline l < hosts) > 0) { split(l, f, "\t"); nh++; host[nh] = f[1]; hph[nh] = f[2] } close(hosts) }
  for (i = 1; i <= nh; i++) ownhost[host[i]] = 1
  if (mapf != "") {
    while ((getline l < mapf) > 0) {
      split(l, f, "\t"); map[f[1] SUBSEP f[2]] = f[3]
      p = f[3]; sub(/^</, "", p); sub(/-[0-9]+>$/, "", p); cnt[p]++
    }
    close(mapf)
  }
  inpem = 0
}
{
  line = $0
  # A line longer than LMAX is cut, and so is what comes just before the cut
  # (margin: longer than any form of a secret), so that no part of a secret is
  # left at the end.
  if (length(line) > LMAX) { line = substr(line, 1, LMAX - margin) " <line cut: " length($0) " bytes>"; count("line-cut") }
  if (inpem) {
    if (match(line, /-----END [A-Z0-9 ]*PRIVATE KEY[A-Z ]*-----/)) { inpem = 0; line = substr(line, RSTART + RLENGTH); if (line == "") next }
    else next
  }
  while (match(line, /-----BEGIN [A-Z0-9 ]*PRIVATE KEY[A-Z ]*-----/)) {
    count("private-key")
    pre = substr(line, 1, RSTART - 1); rest = substr(line, RSTART + RLENGTH)
    if (match(rest, /-----END [A-Z0-9 ]*PRIVATE KEY[A-Z ]*-----/)) line = pre "<private key removed>" substr(rest, RSTART + RLENGTH)
    else { line = pre "<private key removed>"; inpem = 1; break }
  }
  for (i = 1; i <= nv; i++) {
    if (index(line, val[i])) line = repl_all(line, val[i], "<secret>", vrule[i])
  }
  line = apply(line, "AGE-SECRET-KEY-1[A-Z0-9]+", "age-key")
  line = apply(line, "[Aa]uthorization\"?:[ ]*\"?[A-Za-z]*[ ]*[^ \"\047,;<]+", "auth-header")
  line = apply(line, "[Bb]earer[ ]+[A-Za-z0-9._~+/=-]+", "bearer")
  line = apply(line, "(access_token|refresh_token|id_token|login_token|loginToken|client_secret|password|passwd|ticket|token)=[^&\" \047<>,;]+", "query-token")
  line = apply(line, "\"(password|new_password|access_token|refresh_token|token|client_secret|secret)\"[ ]*:[ ]*\"[^\"]*\"", "json-secret")
  line = apply(line, "[A-Za-z][A-Za-z0-9+.-]*://[^/@ :\"\047<>]+:[^/@ \"\047]+@", "uri-password")
  line = apply(line, "(syt|syr|mat|mar|mct|mcr|mas)_[A-Za-z0-9_]+", "matrix-token")
  line = apply(line, "/webhook/[^/?#\" \047<>]+", "webhook")
  line = apply(line, "/recover/progress/[^/?#\" \047<>]+", "recovery-link")
  if (!keep_ids) {
    line = apply(line, "@[A-Za-z0-9._=/+-]+:[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+", "matrix-id")
    line = apply(line, "[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.[A-Za-z][A-Za-z]+", "email")
    line = apply(line, "[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+", "ipv4")
    line = apply(line, "[0-9A-Fa-f:]*:[0-9A-Fa-f:]*:[0-9A-Fa-f:]*", "ipv6")
  }
  if (anon) {
    line = apply(line, "[@!#+$][^ :\"\047]*:[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+", "server")
    line = apply(line, "(matrix|matrix-federation|https?)://[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+", "server")
    line = apply(line, "(destination|origin|server_name)[\"\047]?[=:][ ]*[\"\047]?[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+", "server")
  }
  for (i = 1; i <= nh; i++) if (index(line, host[i])) line = repl_all(line, host[i], hph[i], "host")
  if (!check) print line
}
END {
  if (check) { for (r in n_rule) if (r !~ /^secret/ && r != "host" && r != "matrix-id" && r != "email" && r != "ipv4" && r != "ipv6" && r != "server" && r != "line-cut") print r; exit }
  for (k in newmap) { split(k, f, SUBSEP); print f[1] "\t" f[2] "\t" map[k] >> mapf }
  for (r in n_rule) print r "\t" n_rule[r] >> counts
}'
diag_redact() { # <keep ids: 1/0>
  local keep_user="${EIGENMATRIX_ADMIN_USER:-}"
  awk -v vals="${DIAG_FORMS}" -v hosts="$DIAG_STAGE/hosts" -v mapf="$DIAG_STAGE/map" \
    -v counts="$DIAG_STAGE/counts" -v keep_ids="$1" -v keep_user="$keep_user" -v anon="${2:-0}" -v LMAX="$DIAG_LINE_MAX" -v check=0 "$DIAG_AWK"
}

# Each secret of <file of values> as it may be written in a file: base64
# (and its URL form) at each of the three alignments, without the
# characters its neighbours change; hex, lower case. One per line, only the
# ones 8 characters or longer: what the gate looks for besides the values.
diag_encoded() { # <base64|hex> <file of values>
  local v k e n
  while IFS= read -r v; do
    [ -n "$v" ] || continue
    if [ "$1" = hex ]; then printf '%s' "$v" | od -An -v -tx1 | tr -d ' \n'; echo; continue; fi
    for k in 0 1 2; do
      e="$(printf '%s%s' "${DIAG_PAD:0:k}" "$v" | base64 -w0)"
      case "$k" in 1) e="${e:2}" ;; 2) e="${e:3}" ;; esac
      n=$(( (k + $(printf '%s' "$v" | wc -c)) % 3 ))
      e="${e%%=*}"; [ "$n" = 0 ] || e="${e%?}"
      [ ${#e} -lt 8 ] || { echo "$e"; tr '+/' '-_' <<<"$e"; }
    done
  done < "$2" | awk 'length($0) >= 8 && !seen[$0]++'
}
DIAG_PAD="xx"

# Before the archive is written: every file staged for it must hold none of
# the secrets eigenmatrix knows (as they are, percent-encoded once or twice,
# escaped as in JSON, base64 or hex; also with terminal colour codes taken
# out and with the line breaks taken out), no private key, and nothing the token rules of diag_redact would
# still change. A file that does stops it: each is named with the rule, never
# with what it holds, and nothing is written.
diag_gate() { # <folder>
  local top="$1" g="$DIAG_STAGE/gate" f rel rule found=() r what pat
  # Each file also as it reads without terminal colour codes, and without
  # its line breaks (a secret cut in two by one).
  (umask 077; mkdir -p "$g")
  while IFS= read -r f; do
    rel="${f#"$top"/}"; (umask 077; mkdir -p "$(dirname "$g/$rel")")
    sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' "$f" > "$g/$rel.ansi"
    tr -d '\n\r' < "$g/$rel.ansi" > "$g/$rel.joined"
  done < <(find "$top" -type f | LC_ALL=C sort)
  if [ -n "$DIAG_FORMS" ] && [ -s "$DIAG_FORMS" ]; then
    for r in secret secret-url secret-url2 secret-json secret-base64 secret-hex; do
      case "$r" in
        secret) what="one of the secrets" ;; secret-url) what="one of the secrets, percent-encoded" ;;
        secret-url2) what="one of the secrets, percent-encoded twice" ;;
        secret-json) what="one of the secrets, escaped as in JSON" ;;
        secret-base64) what="one of the secrets, base64-encoded" ;; secret-hex) what="one of the secrets, hex-encoded" ;;
      esac
      while IFS= read -r f; do
        rel="${f#"$top"/}"; rel="${rel#"$g"/}"; rel="${rel%.ansi}"; rel="${rel%.joined}"
        found+=("$rel: $what ($r)")
      done < <(grep -rlF $([ "$r" != secret-hex ] || echo -i) -f <(diag_gate_forms "$r") -- "$top" "$g" 2>/dev/null || true)
    done
  fi
  rm -rf -- "$g"
  while IFS= read -r f; do
    while IFS= read -r rule; do
      [ -z "$rule" ] || found+=("${f#"$top"/}: what the rule $rule replaces")
    done < <(awk -v check=1 -v keep_ids=1 -v LMAX="$DIAG_LINE_MAX" "$DIAG_AWK" < "$f" | LC_ALL=C sort)
  done < <(find "$top" -type f | LC_ALL=C sort)
  [ ${#found[@]} -gt 0 ] || return 0
  echo "error: the bundle would still hold what it must not, so nothing was written:" >&2
  printf '  %s\n' "${found[@]}" | LC_ALL=C sort -u >&2
  echo "  (Its rules did not catch it; please report this, without the bundle: docs/troubleshooting.md#a-diagnostic-bundle.)" >&2
  return 1
}
# The forms of the secrets the gate looks for under <rule>, one per line:
# the ones diag_redact replaces (DIAG_FORMS), and two it does not, which no
# service should write but may: percent-encoded twice (secret-url2) and
# escaped as in JSON (secret-json). Never written to a file.
diag_gate_forms() { # <rule>
  local v e
  case "$1" in
    secret-url2) while IFS= read -r v; do e="$(urlenc "$(urlenc "$v")")"; [ "$e" = "$(urlenc "$v")" ] || echo "$e"; done < "$DIAG_VALS" ;;
    secret-json) while IFS= read -r v; do e="$(json_str "$v")"; e="${e:1:${#e}-2}"; e="${e//\//\\/}"; [ "$e" = "$v" ] || echo "$e"; done < "$DIAG_VALS" ;;
    *) awk -F '\t' -v r="$1" '$1 == r { print $2 }' "$DIAG_FORMS" ;;
  esac | awk 'length($0) >= 8'
}

# MANIFEST.txt: what the bundle holds and what was replaced, by which rule.
diag_manifest() { # <anonymize> <keep ids> <locked> <secrets too short, by name>
  local f
  # What a reader must know before anything else.
  if [ "$3" = 1 ]; then
    cat <<EOT
WARNING: THE SECRETS WERE LOCKED, SO THEIR VALUES WERE NOT LOOKED FOR.
This bundle may hold a secret of this server (in a log of a service, say):
only the rules by pattern and by key name below applied. Read all of it
before you share it.

EOT
  fi
  if [ "$3" = 0 ] && [ -n "$4" ]; then
    cat <<EOT
WARNING: THESE SECRETS ARE SHORTER THAN 8 CHARACTERS, SO THEY WERE NEITHER
REPLACED NOR LOOKED FOR: $4
Read the bundle before you share it ('eigenmatrix doctor' says more).

EOT
  fi
  cat <<EOT
eigenmatrix diagnostic bundle
written $(date -u +%Y-%m-%dT%H:%M:%SZ) by $(tool_version)
options: $([ "$1" = 1 ] && echo "--anonymize " || true)$([ "$2" = 1 ] && echo "--keep-ids" || true)

Read it before you share it. See docs/troubleshooting.md#a-diagnostic-bundle.

What is in it
  MANIFEST.txt        this file
  version.txt         eigenmatrix's version
  host.txt            the system, Docker and Compose, the host checks, the
                      file systems of DATA_DIR and BACKUP_DIR (not the
                      machine's name, no other mount)
  status.json         'eigenmatrix status --json'
  doctor.json         'eigenmatrix doctor --json'
  settings.txt        the settings set in the settings files and the
                      environment, NAME=value: secret settings [hidden];
                      comments left out
  stamp.txt           the server stamp next to the settings file (its name,
                      where its data is, the signing key's public half)
  containers.txt      each container: state, health, image and digest
  config/             homeserver.yaml, the web client's config.json, the
                      sign-in service's config.yaml, compose.yaml, masked as
                      'eigenmatrix config show' masks them: each secret and
                      the value of each key whose name reads as a secret's
                      [hidden]; and each bridge's config.yaml (bridge-<name>.yaml),
                      as 'config show <bridge>' masks it: its tokens, its
                      database address and the keys it made [hidden] (not
                      while the secrets are locked: they are in the secrets
                      folder)
  custom/             custom/synapse.yaml, custom/element.json and
                      custom/bridges/<name>.yaml masked the same way, and the
                      names and sizes of custom/element-assets
  logs/<service>.log  the last $DIAG_LOG_LINES lines of each service's log

Files
$(sed 's/^/  /' "$DIAG_STAGE/files")
  MANIFEST.txt
$([ ! -s "$DIAG_STAGE/timeouts" ] || { echo; echo "Not complete: a step that took too long was stopped"; sed 's/^/  /' "$DIAG_STAGE/timeouts"; })

What was replaced in every file, by rule (how many times)
$(awk -F '\t' '{ n[$1] += $2 } END { for (r in n) printf "  %s: %d\n", r, n[r] }' "$DIAG_STAGE/counts" | LC_ALL=C sort)
  (A rule that is not listed found nothing.)

The rules
  line-cut:      a line longer than $DIAG_LINE_MAX characters is cut, with what came just
                before the cut: <line cut: N bytes>
  private-key:   a private key block (-----BEGIN ... PRIVATE KEY-----): <private key removed>
  secret:        each secret eigenmatrix knows, as it is: <secret>
  secret-url:    the same, percent-encoded: <secret>
  secret-base64: the same in base64 (standard or URL-safe, at any offset): <secret>
  secret-hex:    the same in hex: <secret>
  age-key:       an age private key: AGE-SECRET-KEY-<redacted>
  auth-header:   the value of an Authorization header: <redacted>
  bearer:        the token after "Bearer": <redacted>
  query-token:   the value of a URL's access_token, refresh_token, id_token, login_token,
                loginToken, client_secret, password, passwd, ticket or token parameter: <redacted>
  json-secret:   the value of "password", "access_token", "refresh_token", "token",
                "client_secret", "secret": <redacted>
  uri-password:  the password in a URI: scheme://user:<password>@host
  matrix-token:  an access or refresh token of the homeserver or the sign-in service
                (syt_, syr_, mat_, mar_, mct_, mcr_, mas_): <token>
  webhook:       the id of a webhook in its URL (whoever has it can post into its room):
                /webhook/<webhook-1>
  recovery-link: the id in a link of the sign-in service's account recovery:
                /recover/progress/<link-1>
$(if [ "$2" = 1 ]; then echo "  (--keep-ids: Matrix IDs, e-mail and IP addresses are as they were)"; else cat <<EOT2
  matrix-id:     the user part of a Matrix ID: @<user-1>:server (eigenmatrix's own
                account kept)
  email:         an e-mail address: <email-1>
  ipv4, ipv6:   a public IP address: <ip4-1>, <ip6-1>. Addresses that identify
                nobody are kept: private (10/8, 172.16/12, 192.168/16, fc00::/7),
                shared (100.64/10), link-local (169.254/16, fe80::/10), loopback,
                0.0.0.0 and the documentation ranges
EOT2
fi)
$(if [ "$1" = 1 ]; then cat <<EOT2
  host:          the server name and every name, address and URL of the settings
                (by their kind), TURN_URIS, ELEMENT_BRAND, the provider's client id,
                the signing key's public half, DATA_DIR, BACKUP_DIR, the secrets
                folder, the checkout and the settings' folder, the compose project
                in container names: <server-name>, <matrix-homeserver-host>, <data>, ...
  server:        another server's name, in a Matrix ID, a room ID or alias, a URL or
                a federation destination: <server-1>
  --anonymize cannot replace: a server's name in free text (a log line that
  names it without one of those forms), room names and topics, display names,
  image names, and what the settings do not name (a host the proxy forwards to).
EOT2
else echo "  The server name, host names and paths are as they are (--anonymize replaces them)."; fi)
  Each distinct value has a placeholder of its own, the same in every file of
  this bundle, so what belongs together can still be followed.
  Webhook ids are known by their place in a URL only: eigenmatrix cannot read
  them (the webhook service keeps them in the homeserver's database), so the
  search below does not look for them by value.

$(if [ "$3" = 1 ]; then cat <<EOT2
Before it was written, every file was searched for private keys and for what
the token rules replace; none was found. The secrets themselves could not be
looked for (they were locked).
EOT2
elif [ -n "$4" ]; then cat <<EOT2
Before it was written, every file was searched for each secret eigenmatrix
knows of 8 characters or more (as it is, percent-encoded, percent-encoded
twice, JSON-escaped, base64 and hex, also across line breaks and around
terminal colour codes), for private keys and for what the token rules
replace; none was found. Not looked for: $4.
EOT2
else cat <<EOT2
Before it was written, every file was searched for each secret eigenmatrix
knows (as it is, percent-encoded, percent-encoded twice, JSON-escaped,
base64 and hex, also across line breaks and around terminal colour codes),
for private keys and for what the token rules replace; none was found.
EOT2
fi)

Not replaced: container and image names, room and event IDs, phone numbers
and names outside Matrix IDs, and whatever else a service writes to its log.
Read the logs before you share the bundle.
EOT
}

# One folder: <label> <path> <what someone who takes the disk reads there, in lines>...
st_report() {
  st_location "$2"
  case "$ST_STATE" in
    crypt)  CK_SUBJECT="$1" ck ok disk-encrypted "$1 ($2) is on encrypted storage: $ST_KIND ($ST_DESC)" ;;
    # (DATA_DIR and BACKUP_DIR in memory fail instead: st_lost.)
    memory) st_lost_here "$1" || CK_SUBJECT="$1" ck ok disk-encrypted "$1 ($2) is in $ST_DESC, on no disk" ;;
    plain)  CK_SUBJECT="$1" ck hint disk-encrypted "$1 ($2) is not on encrypted storage ($ST_DESC):" "${@:3}" ;;
    *)      CK_SUBJECT="$1" ck note disk-encrypted "cannot tell whether $1 ($2) is on encrypted storage:" "$ST_WHY" ;;
  esac
}

# Swap: none, in memory (zram), or on a disk (a partition or a file).
doctor_swap() {
  local f="${EIGENMATRIX_PROC_SWAPS:-/proc/swaps}" name type n=0 d k risk1 risk2
  risk1="the memory of any process can be written there, the secrets the services hold among it, and it stays"
  risk2="on the disk after power-off. Use encrypted swap, zram or none"
  if [ ! -r "$f" ]; then ck note swap "cannot tell whether swap is encrypted: $f cannot be read"; return 0; fi
  while read -r name type _; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    name="$(printf '%b' "${name//\\0/\\00}")"   # (a space is \040 there)
    case "${name##*/}" in
      zram*) CK_SUBJECT="$name" ck ok swap "swap on $name is compressed memory (zram), on no disk"; continue ;;
    esac
    if [ "$type" = file ]; then
      st_location "$name"
      case "$ST_STATE" in
        crypt) CK_SUBJECT="$name" ck ok swap "the swap file $name is on encrypted storage: $ST_KIND ($ST_DESC)" ;;
        plain) CK_SUBJECT="$name" ck hint swap "the swap file $name is not on encrypted storage ($ST_DESC):" "$risk1" "$risk2" ;;
        *) CK_SUBJECT="$name" ck note swap "cannot tell whether the swap file $name is on encrypted storage:" "$(st_what)" ;;
      esac
      continue
    fi
    k="?"; if d="$(st_sysdir "$name")"; then k="$(st_stack "$d")"; fi
    case "$k" in
      none) CK_SUBJECT="$name" ck hint swap "swap on $name is not encrypted:" "$risk1" "$risk2" ;;
      \?) CK_SUBJECT="$name" ck note swap "cannot tell whether swap on $name is encrypted: the device is not in sysfs" ;;
      \?*) CK_SUBJECT="$name" ck note swap "cannot tell whether swap on $name is encrypted:" "${k#\?}" ;;
      *) CK_SUBJECT="$name" ck ok swap "swap on $name is encrypted: $k" ;;
    esac
  done < <(tail -n +2 "$f")
  [ "$n" -gt 0 ] || ck ok swap "no swap: memory is never written to a disk"
}

# Is <label> a folder whose content must outlive a reboot, and is it (as
# st_location left it) in memory? (SECRETS_DIR is asked about only while the
# secrets are readable files: kept encrypted, they are opened into memory by
# design.)
st_lost_here() { # <label>
  [ -n "$ST_VOLATILE" ] || return 1
  case "$1" in DATA_DIR|MEDIA_DIR|BACKUP_DIR|SECRETS_DIR) return 0 ;; esac
  return 1
}

# DATA_DIR or BACKUP_DIR (as st_location left it) in memory: a failure.
# A file system in memory mounted inside DATA_DIR, BACKUP_DIR or the readable
# secrets folder (ST_LOST_INSIDE, as st_location left it): a failure each,
# naming it. The secrets kept encrypted are the exception: the folder they
# are opened into is in memory by design.
st_lost_inside() { # <label> <path>
  local t f
  case "$1" in DATA_DIR|MEDIA_DIR|BACKUP_DIR|SECRETS_DIR) ;; *) return 0 ;; esac
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    f="${t##* }"; t="${t% *}"
    if store_on; then
      case "$t/" in "$SECRETS_RUNTIME"/*|"$SECRETS_HOME"/*) continue ;; esac
    fi
    CK_SUBJECT="$t" ck FAIL survives-reboot-inside "$t, inside $1 ($2), does not survive a reboot: it is in memory $f." \
      "What is written there is lost at the next reboot. Mount a disk there, or nothing"
  done <<<"$ST_LOST_INSIDE"
}

st_lost() { # <label> <path>
  st_lost_inside "$1" "$2"
  st_lost_here "$1" || return 0
  case "$1" in
    DATA_DIR) CK_SUBJECT="$1" ck FAIL survives-reboot "DATA_DIR ($2) does not survive a reboot: it is in $ST_VOLATILE." \
      "The database, the media and the bridges' sign-ins are lost at the next reboot. Move it to a disk" ;;
    MEDIA_DIR) CK_SUBJECT="$1" ck FAIL survives-reboot "MEDIA_DIR ($2) does not survive a reboot: it is in $ST_VOLATILE." \
      "Every upload is lost at the next reboot. Set MEDIA_DIR to a folder on a disk ('eigenmatrix media move')" ;;
    BACKUP_DIR) CK_SUBJECT="$1" ck FAIL survives-reboot "BACKUP_DIR ($2) does not survive a reboot: it is in $ST_VOLATILE." \
      "Every backup in it is lost at the next reboot. Set BACKUP_DIR to a folder on a disk" ;;
    SECRETS_DIR) CK_SUBJECT="$1" ck FAIL survives-reboot "SECRETS_DIR ($2) does not survive a reboot: it is in $ST_VOLATILE." \
      "Every secret in it (the signing key among them) is lost at the next reboot. Move it to a disk," \
      "or keep the secrets encrypted ('eigenmatrix secrets enable'), which opens them in memory by design" ;;
  esac
}

# DATA_DIR and BACKUP_DIR on one disk, pool or network share (their
# ST_DISKS): a hint, as a disk that fails takes both.
st_same_disk() { # <DATA_DIR's ST_DISKS> <BACKUP_DIR's ST_DISKS>
  local a b shared=""
  for a in $1; do
    for b in $2; do
      [ "$a" = "$b" ] || continue
      case " $shared " in *" $a "*) ;; *) shared="$shared $a" ;; esac
    done
  done
  [ -n "$shared" ] || return 0
  shared="$(for a in $shared; do
      case "$a" in pool:*) echo "ZFS pool ${a#pool:}" ;; net:*) echo "${a#net:}" ;; *) echo "$a" ;; esac
    done | paste -sd, - | sed 's/,/, /g')"
  ck hint disk-same "BACKUP_DIR and DATA_DIR are on the same disk, pool or share ($shared): a disk that fails" \
    "takes the server and its backups together. Copy the backups to another machine" \
    "(docs/backups.md#a-copy-on-another-machine)"
}

# The section of doctor on free space: each file system DATA_DIR, MEDIA_DIR,
# BACKUP_DIR and the scratch folders are on, once, with the share of its
# space and of its inodes that is free: a hint under DISK_WARN_PERCENT, a
# failure under DISK_FAIL_PERCENT. A file system that reports no inodes has
# no limit on them that can be checked. Also: MEDIA_DIR that is not there,
# and a media move cut short.
doctor_space() {
  local label path dev total free mnt itotal ifree pct ipct seen=" " names
  declare -A who=() where=()
  CK_SECTION=space
  echo
  echo "Free space (DISK_WARN_PERCENT=$((10#$DISK_WARN_PERCENT)), DISK_FAIL_PERCENT=$((10#$DISK_FAIL_PERCENT)); docs/storage.md#free-space):"
  if [ -f "$DATA_DIR/$MEDIA_MOVING_NAME" ]; then
    ck FAIL media-move-cut-short "a move of the media was cut short: the homeserver does not start until 'eigenmatrix media move' has finished it"
  fi
  if [ "$MEDIA_SEPARATE" = 1 ] && ! st_cmd test -d "$MEDIA_DIR"; then
    ck FAIL media-dir-missing "MEDIA_DIR ($MEDIA_DIR) is not there: is its disk mounted? The homeserver cannot start without it"
  fi
  # Old copies a move left, and what restores set aside: hints.
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    CK_SUBJECT="$path" ck hint media-old-copy "an old copy of the media, which a move left, is in $path (moved to $(media_retired_get "$path" MOVED_TO))" \
      "'eigenmatrix media' shows its size; 'eigenmatrix media delete-old' deletes it"
  done < <(media_retired_places)
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    CK_SUBJECT="$MEDIA_DIR/$path" ck hint media-set-aside "a restore set media aside in $MEDIA_DIR/$(printf '%s' "$path" | cat -v)" "'eigenmatrix media' shows its size; 'eigenmatrix media delete-old --set-aside' deletes it"
  done < <(media_set_aside "$MEDIA_DIR")
  # Each file system once, named by every folder on it (Docker's root
  # folder too: images and containers, which an update fills).
  docker_info
  for label in DATA_DIR MEDIA_DIR BACKUP_DIR scratch docker; do
    case "$label" in
      MEDIA_DIR) [ "$MEDIA_SEPARATE" = 1 ] || continue; path="$MEDIA_DIR" ;;
      scratch) path="$DATA_DIR/scratch"; label="the scratch folders" ;;
      docker) path="${DOCKER_INFO##*|}"; [ -n "$path" ] && [ "$path" != "$DOCKER_INFO" ] || continue; label="Docker's root folder" ;;
      *) path="${!label}" ;;
    esac
    dev="$(space_dev "$path")" || continue
    case "$seen" in *" $dev "*) ;; *) seen="$seen$dev "; where[$dev]="$path" ;; esac
    who[$dev]="${who[$dev]:+${who[$dev]}, }$label"
  done
  for dev in $seen; do
    names="${who[$dev]}"; path="${where[$dev]}"
    read -r total free mnt < <(space_df k "$path" || true) || true
    CK_SUBJECT="$names"
    if [ -z "${free:-}" ] || [ "${total:-0}" = 0 ]; then ck note space-free "cannot tell how much space is free for $names"; CK_SUBJECT=""; continue; fi
    pct=$(( free * 100 / total ))
    doctor_space_line "$pct" "$names: $pct% of $(space_human $((total * 1024))) free ($(space_human $((free * 1024))), the file system at $mnt)" space
    total=""; free=""
    read -r itotal ifree mnt < <(space_df i "$path" || true) || true
    if [ -z "${ifree:-}" ] || [ "${itotal:-0}" = 0 ]; then continue; fi
    ipct=$(( ifree * 100 / itotal ))
    [ "$ipct" -lt "$((10#$DISK_WARN_PERCENT))" ] || continue
    doctor_space_line "$ipct" "$names: room for $ifree more files and folders, $ipct% of the file system's inodes (at $mnt)" inodes
  done
  CK_SUBJECT=""
}
doctor_space_line() { # <percent free> <text> <space|inodes>
  local what="Make room, or move what fills it (docs/storage.md#free-space)"
  [ "$3" = space ] || what="Each file and folder takes one; when none is left, nothing can be written however much space is free"
  local st=ok more=()
  if [ "$1" -lt "$((10#$DISK_FAIL_PERCENT))" ]; then st=FAIL; more=("Under DISK_FAIL_PERCENT: a backup, the database or the uploads may fail any moment. $what")
  elif [ "$1" -lt "$((10#$DISK_WARN_PERCENT))" ]; then st=hint; more=("Under DISK_WARN_PERCENT. $what")
  fi
  case "$st:$3" in
    ok:space) ck ok space-free "$2" ;;
    hint:space) ck hint space-free "$2" "${more[@]}" ;;
    FAIL:space) ck FAIL space-free "$2" "${more[@]}" ;;
    hint:inodes) ck hint space-inodes "$2" "${more[@]}" ;;
    FAIL:inodes) ck FAIL space-inodes "$2" "${more[@]}" ;;
  esac
}

# For status: one line per file system, its size and what is free.
status_space() {
  local label path dev seen=" " total free mnt first=1
  declare -A who=() where=()
  for label in DATA_DIR MEDIA_DIR BACKUP_DIR; do
    case "$label" in MEDIA_DIR) [ "$MEDIA_SEPARATE" = 1 ] || continue ;; esac
    path="${!label}"
    dev="$(space_dev "$path")" || continue
    case "$seen" in *" $dev "*) ;; *) seen="$seen$dev "; where[$dev]="$path" ;; esac
    who[$dev]="${who[$dev]:+${who[$dev]}, }$label"
  done
  for dev in $seen; do
    path="${where[$dev]}"
    read -r total free mnt < <(space_df k "$path" || true) || true
    [ -n "${free:-}" ] && [ "${total:-0}" != 0 ] || continue
    printf '%-24s%s\n' "$([ "$first" = 1 ] && echo disk space)" "${who[$dev]}: $(space_human $((free * 1024))) free of $(space_human $((total * 1024))) ($((free * 100 / total))%, at $mnt)"
    first=0; total=""; free=""
  done
}

# The section of doctor: whether the folders are on encrypted storage, in
# ok, hints and notes, never a failure (an unencrypted home server is a
# choice, not a fault); and whether DATA_DIR, BACKUP_DIR and readable secrets
# survive a reboot (a failure when not) and are on separate disks (a hint when not). Adds to
# its ok and bad counters.
doctor_storage() {
  local in_data=0 secrets="" data_disks=""
  CK_SECTION=disk
  echo
  echo "Disk encryption (docs/security.md#two-layers-the-secrets-store-and-disk-encryption):"
  case "$SECRETS_HOME/" in "$DATA_DIR"/*) in_data=1 ;; esac
  store_on || [ "$in_data" = 0 ] || secrets=", and every secret (they are readable files)"
  st_report DATA_DIR "$DATA_DIR" \
    "whoever takes the disk reads the database (accounts, sessions, messages of rooms without end-to-end" \
    "encryption), the media and the bridges' sign-ins$secrets"
  st_lost DATA_DIR "$DATA_DIR"; data_disks="$ST_DISKS"
  if [ "$MEDIA_SEPARATE" = 1 ] && st_cmd test -d "$MEDIA_DIR"; then
    st_report MEDIA_DIR "$MEDIA_DIR" \
      "whoever takes the disk reads every file uploaded here and the copies of other servers' media"
    st_lost MEDIA_DIR "$MEDIA_DIR"
  fi
  if store_on; then
    ck ok disk-secrets-store "the secrets are encrypted by eigenmatrix ($SECRETS_STORE), whatever the disk under them"
    st_location "$SECRETS_RUNTIME"
    case "$ST_STATE" in
      memory) ck ok disk-secrets-runtime "while open, they are in $ST_DESC, on no disk$([ "$(state_get noswap)" != no ] || echo ' (but may be swapped)')" ;;
      *) ck note disk-secrets-runtime "the folder they are opened into ($SECRETS_RUNTIME) is not in memory:" "$(st_what)" ;;
    esac
  elif [ "$in_data" = 0 ]; then
    st_report SECRETS_DIR "$SECRETS_HOME" \
      "whoever takes the disk reads every secret: the signing key, the passwords and the tokens" \
      "('eigenmatrix secrets enable' keeps them encrypted)"
    st_lost SECRETS_DIR "$SECRETS_HOME"
  fi
  if [ -n "$BACKUP_ENCRYPT_TO" ] || store_on; then
    st_location "$BACKUP_DIR"
    case "$ST_STATE" in
      crypt)  CK_SUBJECT=BACKUP_DIR ck ok disk-encrypted "BACKUP_DIR ($BACKUP_DIR) is on encrypted storage: $ST_KIND ($ST_DESC)" ;;
      memory) st_lost_here BACKUP_DIR || CK_SUBJECT=BACKUP_DIR ck ok disk-encrypted "BACKUP_DIR ($BACKUP_DIR) is in $ST_DESC, on no disk" ;;
      plain)  CK_SUBJECT=BACKUP_DIR ck ok disk-encrypted "BACKUP_DIR ($BACKUP_DIR) is not on encrypted storage ($ST_DESC), which the backups" \
                "do not need: they are encrypted themselves (an older archive that is not: see Backups above)" ;;
      *)      CK_SUBJECT=BACKUP_DIR ck note disk-encrypted "cannot tell whether BACKUP_DIR ($BACKUP_DIR) is on encrypted storage (the backups are" "encrypted themselves): $ST_WHY" ;;
    esac
  elif bk_encryption_declined; then
    st_report BACKUP_DIR "$BACKUP_DIR" \
      "whoever takes the disk reads every backup: the database, the media and every secret"
  else
    st_report BACKUP_DIR "$BACKUP_DIR" \
      "whoever takes the disk reads every backup: the database, the media and every secret" \
      "('eigenmatrix backup-key create' encrypts them; docs/backups.md)"
  fi
  st_lost BACKUP_DIR "$BACKUP_DIR"
  [ -n "$ST_VOLATILE" ] || st_same_disk "$data_disks" "$ST_DISKS"
  doctor_swap
}

# doctor on a server that is not set up yet (no 'eigenmatrix up' has run):
# what needs the running server (the relay, calls, webhooks, the sign-in
# service, the way in, the stack's network, link previews, the database,
# the admin access) is not checked, one line saying so for each; the public
# names, the custom files, backups, permissions, secrets and storage are.
doctor_not_set_up() {
  local s what=()
  CK_SECTION=setup
  echo
  echo "Not set up yet:"
  [ "$ENABLE_COTURN" != true ] || what+=("relay")
  [ "$ENABLE_CALLS" != true ] || what+=("calls")
  [ "$ENABLE_WEBHOOKS" != true ] || what+=("webhooks")
  [ "$ENABLE_DRAUPNIR" != true ] && [ "$ENABLE_SYGNAL" != true ] && [ "$ENABLE_NTFY" != true ] && [ "$ENABLE_MAUBOT" != true ] && [ "$ENABLE_AI_BOT" != true ] && [ "$ENABLE_FETCHERY_BOT" != true ] && [ "$ENABLE_MUSIC_BOT" != true ] || what+=("ecosystem")
  ! synapse_workers_enabled && ! redis_managed || what+=("workers")
  ! redis_enabled || what+=("redis")
  [ "$AUTH" != mas ] || what+=("sign-in")
  what+=("proxy-hop" "front" "network")
  [ "$URL_PREVIEWS" != true ] || what+=("url-previews")
  [ -z "$EXTRA_CA_FILE" ] || what+=("extra-ca")
  [ "$DATABASE" != bundled ] || ! postgres_needed || what+=("database")
  ! hs_has rest_admin || what+=("admin-access")
  for s in "${what[@]}"; do
    CK_SUBJECT="$s" ck skip not-set-up "$s: not checked, this server is not set up yet ('eigenmatrix up' sets it up)"
  done
}
doctor_clients() {
  local extra="" c h url body cur target
  for c in $EXTRA_CLIENTS; do
    ! client_enabled "$c" || extra="$extra $c"
  done
  [ -n "$extra" ] || return 0
  CK_SECTION=clients
  echo
  echo "Additional web clients:"
  for c in $extra; do
    h="$(client_host "$c")"
    url="https://$h/config.json"
    body="$(curl -s -m 10 "$url" 2>/dev/null || true)"
    if grep -qF "$MATRIX_SERVER_NAME" <<<"$body"; then
      CK_SUBJECT="$c" ck ok client-config "$(client_label "$c") loads ($url)"
    else
      CK_SUBJECT="$c" ck FAIL client-config "$(client_label "$c") loads  ($url)"
    fi
    if [ "$c" = commet ]; then
      cur="$(commet_current_version 2>/dev/null || true)"
      target="$(commet_target_version 2>/dev/null || true)"
      if [ -z "$cur" ]; then
        ck FAIL client-commet-bundle "Commet static bundle is not installed under $DATA_DIR/clients/commet/current ('eigenmatrix up' installs it)"
      elif [ -n "$target" ] && [ "$cur" != "$target" ]; then
        ck hint client-commet-bundle "Commet static bundle is $cur (configured/release version is $target; run 'eigenmatrix client update commet')"
      else
        ck ok client-commet-bundle "Commet static bundle $cur is installed in $DATA_DIR/clients/commet/$cur"
      fi
    fi
  done
}
doctor_ecosystem() {
  [ "$ENABLE_DRAUPNIR" = true ] || [ "$ENABLE_SYGNAL" = true ] || [ "$ENABLE_NTFY" = true ] || [ "$ENABLE_MAUBOT" = true ] || [ "$ENABLE_AI_BOT" = true ] || [ "$ENABLE_FETCHERY_BOT" = true ] || [ "$ENABLE_MUSIC_BOT" = true ] || return 0
  local addr code body st health
  echo
  CK_SECTION=ecosystem
  echo "Checking ecosystem services:"
  _eco_cstate() { # <service>: prints "<status>|<health>"
    local cid
    cid="$(compose ps -q "$1" 2>/dev/null | head -n 1 || true)"
    [ -n "$cid" ] || { echo "missing|"; return 0; }
    docker inspect -f '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$cid" 2>/dev/null || echo "missing|"
  }
  if [ "$ENABLE_DRAUPNIR" = true ]; then
    IFS='|' read -r st health <<<"$(_eco_cstate draupnir)"
    if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; }; then
      ck ok draupnir-service "Draupnir moderation bot is running and healthy (@$DRAUPNIR_USERNAME:$MATRIX_SERVER_NAME)"
    else
      ck FAIL draupnir-service "Draupnir moderation bot is not healthy (state: $st${health:+, health: $health}; see 'eigenmatrix logs draupnir')"
    fi
  fi
  if [ "$ENABLE_SYGNAL" = true ]; then
    addr="$(getent ahosts "$SYGNAL_HOST" 2>/dev/null | head -1 | cut -d' ' -f1 || true)"
    if [ -n "$addr" ]; then
      ck ok sygnal-dns "$SYGNAL_HOST resolves to $addr"
    else
      ck FAIL sygnal-dns "$SYGNAL_HOST does not resolve (add the DNS record)"
    fi
    IFS='|' read -r st health <<<"$(_eco_cstate sygnal)"
    code="$(web_code sygnal /_matrix/push/v1/notify)"
    local root_code; root_code="$(web_code sygnal /)"
    if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; } && [ "$code" = 405 ] && [ "$root_code" = 404 ]; then
      ck ok sygnal-service "Sygnal push gateway is healthy and exposes only /_matrix/push/v1/notify through edge"
    else
      ck FAIL sygnal-service "Sygnal push gateway check failed (state: $st${health:+, health: $health}, notify HTTP $code, root HTTP $root_code)"
    fi
  fi
  if [ "$ENABLE_NTFY" = true ]; then
    addr="$(getent ahosts "$NTFY_HOST" 2>/dev/null | head -1 | cut -d' ' -f1 || true)"
    if [ -n "$addr" ]; then
      ck ok ntfy-dns "$NTFY_HOST resolves to $addr"
    else
      ck FAIL ntfy-dns "$NTFY_HOST does not resolve (add the DNS record)"
    fi
    IFS='|' read -r st health <<<"$(_eco_cstate ntfy)"
    body="$(web_curl ntfy /v1/health -s -m 8 2>/dev/null || true)"
    if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; } && grep -q '"healthy":true' <<<"$body"; then
      ck ok ntfy-service "ntfy UnifiedPush server is healthy (/v1/health answers through edge)"
    else
      ck FAIL ntfy-service "ntfy UnifiedPush server check failed (state: $st${health:+, health: $health}; see 'eigenmatrix logs ntfy')"
    fi
  fi
  if [ "$ENABLE_MAUBOT" = true ]; then
    addr="$(getent ahosts "$MAUBOT_HOST" 2>/dev/null | head -1 | cut -d' ' -f1 || true)"
    if [ -n "$addr" ]; then
      ck ok maubot-dns "$MAUBOT_HOST resolves to $addr"
    else
      ck FAIL maubot-dns "$MAUBOT_HOST does not resolve (add the DNS record)"
    fi
    IFS='|' read -r st health <<<"$(_eco_cstate maubot)"
    body="$(web_curl maubot /_matrix/maubot/v1/features -s -m 8 2>/dev/null || true)"
    if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; } && grep -q '"login"' <<<"$body"; then
      ck ok maubot-service "Maubot bot host is healthy (/_matrix/maubot/v1/features answers through edge)"
    else
      ck FAIL maubot-service "Maubot bot host check failed (state: $st${health:+, health: $health}; see 'eigenmatrix logs maubot')"
    fi
    if [ "$ENABLE_FORGEJO_BOT" = true ]; then
      code="$(curl -s -m 8 -o /dev/null -w '%{http_code}' "${FORGEJO_URL%/}/api/v1/version" 2>/dev/null || true)"
      if [[ $code =~ ^[234][0-9][0-9]$ ]]; then
        ck ok forgejo-reachable "Forgejo instance at $FORGEJO_URL is reachable (HTTP $code)"
      else
        ck FAIL forgejo-reachable "Forgejo instance at $FORGEJO_URL did not answer (HTTP ${code:-000})"
      fi
    fi
  fi
  if [ "$ENABLE_AI_BOT" = true ]; then
    IFS='|' read -r st health <<<"$(_eco_cstate baibot)"
    if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; }; then
      ck ok baibot-service "Baibot AI chatbot is running and healthy (@$AI_BOT_USERNAME:$MATRIX_SERVER_NAME, provider $AI_BOT_PROVIDER)"
    else
      ck FAIL baibot-service "Baibot AI chatbot is not healthy (state: $st${health:+, health: $health}; see 'eigenmatrix logs baibot')"
    fi
  fi
  if [ "$ENABLE_FETCHERY_BOT" = true ]; then
    IFS='|' read -r st health <<<"$(_eco_cstate fetchery-bot)"
    if [ "$st" = running ]; then
      ck ok fetchery-bot-running "Fetchery Matrix bot is running (@$FETCHERY_BOT_USERNAME:$MATRIX_SERVER_NAME)"
    else
      ck FAIL fetchery-bot-running "Fetchery Matrix bot is not running (state: $st; see 'eigenmatrix logs fetchery-bot')"
    fi
    local _fb_hcode=""
    if [ "$st" = running ] && [ -z "$FETCHERY_NETWORK" ] && [ -z "$PROXY_NETWORK" ]; then
      _fb_hcode="$(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:${FETCHERY_BOT_WEBHOOK_PORT}/healthz" 2>/dev/null || true)"
    fi
    if [ "$st" = running ] && { [ "$health" = healthy ] || { [ -z "$health" ] && [ "$_fb_hcode" = 200 ]; }; }; then
      ck ok fetchery-bot-health "Fetchery Matrix bot health check is healthy (/healthz)"
    else
      ck FAIL fetchery-bot-health "Fetchery Matrix bot health check failed (state: $st${health:+, health: $health}${_fb_hcode:+, HTTP $_fb_hcode}; see 'eigenmatrix logs fetchery-bot')"
    fi
  fi
  if [ "$ENABLE_MUSIC_BOT" = true ]; then
    IFS='|' read -r st health <<<"$(_eco_cstate music-bot)"
    if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; }; then
      ck ok music-bot-running "Matrix Music Bot is running and healthy (@$MUSIC_BOT_USERNAME:$MATRIX_SERVER_NAME)"
    else
      ck FAIL music-bot-running "Matrix Music Bot is not healthy (state: $st${health:+, health: $health}; see 'eigenmatrix logs music-bot')"
    fi
    local lk_st lk_h jwt_st jwt_h
    IFS='|' read -r lk_st lk_h <<<"$(_eco_cstate livekit)"
    IFS='|' read -r jwt_st jwt_h <<<"$(_eco_cstate lk-jwt)"
    if [ "$ENABLE_CALLS" = true ] && [ "$lk_st" = running ] && { [ -z "$lk_h" ] || [ "$lk_h" = healthy ]; } && [ "$jwt_st" = running ] && { [ -z "$jwt_h" ] || [ "$jwt_h" = healthy ]; }; then
      ck ok music-bot-calls-dep "Matrix Music Bot call backend (livekit and lk-jwt) is running"
    else
      ck FAIL music-bot-calls-dep "Matrix Music Bot requires ENABLE_CALLS=true with livekit and lk-jwt running (ENABLE_CALLS=$ENABLE_CALLS, livekit: $lk_st${lk_h:+/$lk_h}, lk-jwt: $jwt_st${jwt_h:+/$jwt_h})"
    fi
  fi
}

# Shared drift detector used by both 'topology status' and 'doctor_workers'.
TOPO_DRIFT_DETECTED=0
TOPO_DRIFT_REASONS=()
TOPO_RUNNING_ID="unknown"
TOPO_STAMP_PRESENT=0

topology_drift_check() {
  TOPO_DRIFT_DETECTED=0
  TOPO_DRIFT_REASONS=()
  TOPO_RUNNING_ID="unknown"
  TOPO_STAMP_PRESENT=0

  local stamp="$DATA_DIR/.eigenmatrix-topology"
  if [ -f "$stamp" ] && [ ! -L "$stamp" ] && topology_stamp_read "$stamp"; then
    TOPO_STAMP_PRESENT=1
    TOPO_RUNNING_ID="$TOPO_STAMP_ID"
    if [ "$TOPO_STAMP_ID" != "$EFF_TOPOLOGY_ID" ]; then
      TOPO_DRIFT_DETECTED=1
      TOPO_DRIFT_REASONS+=("deployed topology is '$TOPO_STAMP_ID' but configured topology is '$EFF_TOPOLOGY_ID'")
    fi
    local _cur_roles="${EFF_GENERIC_WORKERS}:${EFF_CLIENT_WORKERS}:${EFF_FED_READERS}:${EFF_FED_SENDERS}:${EFF_EVENT_PERSISTERS}:${EFF_MEDIA_WORKER}:${EFF_APPSERVICE_WORKER}:${EFF_BACKGROUND_WORKER}"
    local _st_roles="${TOPO_STAMP_GENERIC}:${TOPO_STAMP_CLIENT}:${TOPO_STAMP_FED_READERS}:${TOPO_STAMP_FED_SENDERS}:${TOPO_STAMP_EVENT_PERSISTERS}:${TOPO_STAMP_MEDIA}:${TOPO_STAMP_APPSERVICE}:${TOPO_STAMP_BACKGROUND}"
    if [ "$_st_roles" != "$_cur_roles" ]; then
      TOPO_DRIFT_DETECTED=1
      TOPO_DRIFT_REASONS+=("deployed worker role counts differ from configured topology")
    fi
    if [ -n "$TOPO_STAMP_SWMODE" ] && [ "$TOPO_STAMP_SWMODE" != "$EFF_STREAM_WRITERS_MODE" ]; then
      TOPO_DRIFT_DETECTED=1
      TOPO_DRIFT_REASONS+=("stream_writers_mode changed ($TOPO_STAMP_SWMODE -> $EFF_STREAM_WRITERS_MODE)")
    fi
    if [ -n "$TOPO_STAMP_REDIS_MODE" ] && [ "$TOPO_STAMP_REDIS_MODE" != "$EFF_REDIS_MODE" ]; then
      TOPO_DRIFT_DETECTED=1
      TOPO_DRIFT_REASONS+=("Redis mode changed ($TOPO_STAMP_REDIS_MODE -> $EFF_REDIS_MODE)")
    elif [ -n "$TOPO_STAMP_REDIS_ENDPOINT_HASH" ] && [ "$TOPO_STAMP_REDIS_ENDPOINT_HASH" != "$(redis_endpoint_hash)" ]; then
      TOPO_DRIFT_DETECTED=1
      TOPO_DRIFT_REASONS+=("Redis endpoint changed since last apply")
    fi
  fi

  local running_svcs="" exp_svcs="" s missing=() extra=()
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    running_svcs="$(running_synapse_worker_services)"
    exp_svcs="$(synapse_worker_services | LC_ALL=C sort -u)"
    for s in $exp_svcs; do
      case $'\n'"$running_svcs"$'\n' in
        *$'\n'"$s"$'\n'*) ;;
        *) missing+=("$s") ;;
      esac
    done
    for s in $running_svcs; do
      case $'\n'"$exp_svcs"$'\n' in
        *$'\n'"$s"$'\n'*) ;;
        *) extra+=("$s") ;;
      esac
    done
    if [ "${#missing[@]}" -gt 0 ]; then
      TOPO_DRIFT_DETECTED=1
      TOPO_DRIFT_REASONS+=("configured worker(s) not running: ${missing[*]}")
    fi
    if [ "${#extra[@]}" -gt 0 ]; then
      TOPO_DRIFT_DETECTED=1
      TOPO_DRIFT_REASONS+=("unexpected running worker(s): ${extra[*]}")
    fi
    if [ "$TOPO_STAMP_PRESENT" = 0 ]; then
      local syn_cid=""
      syn_cid="$(compose ps -q --status running synapse 2>/dev/null | head -n 1 || true)"
      if [ -n "$syn_cid" ] && [ -z "$running_svcs" ]; then
        TOPO_RUNNING_ID="standard"
      elif [ -n "$running_svcs" ]; then
        TOPO_RUNNING_ID="custom"
      fi
    fi
  fi
}

# Check HTTP replication listener port 9093 on Synapse main and active workers.
REPL_CHECK_OK=0
REPL_MAIN_OK=0
REPL_WORKERS_TOTAL=0
REPL_WORKERS_OK=0
REPL_FAILED_SVCS=()

worker_replication_check() {
  REPL_CHECK_OK=0; REPL_MAIN_OK=0; REPL_WORKERS_TOTAL=0; REPL_WORKERS_OK=0; REPL_FAILED_SVCS=()
  synapse_workers_enabled || return 0
  command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || return 1
  local cid code w
  _repl_probe() { # <service>
    local c="" sc=""
    c="$(compose ps -q --status running "$1" 2>/dev/null | head -n 1 || true)"
    [ -n "$c" ] || return 1
    sc="$(docker exec "$c" curl -s -m 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:9093/ 2>/dev/null || true)"
    [[ $sc =~ ^[2345][0-9][0-9]$ ]]
  }
  if _repl_probe synapse; then
    REPL_MAIN_OK=1
  else
    REPL_FAILED_SVCS+=(synapse)
  fi
  for w in $(synapse_worker_services); do
    REPL_WORKERS_TOTAL=$(( REPL_WORKERS_TOTAL + 1 ))
    if _repl_probe "$w"; then
      REPL_WORKERS_OK=$(( REPL_WORKERS_OK + 1 ))
    else
      REPL_FAILED_SVCS+=("$w")
    fi
  done
  if [ "$REPL_MAIN_OK" = 1 ] && [ "$REPL_WORKERS_OK" = "$REPL_WORKERS_TOTAL" ]; then
    REPL_CHECK_OK=1
    return 0
  fi
  return 1
}

doctor_workers() {
  local extra_running=""
  extra_running="$(running_synapse_worker_services)"
  synapse_workers_enabled || redis_managed || [ -n "$extra_running" ] || return 0
  local st health rcnt cid pong w
  echo
  CK_SECTION=workers
  echo "Checking Synapse workers and replication bus:"
  _wrk_cstate() { # <service>: prints "<status>|<health>|<restarts>"
    local id
    id="$(compose ps -q "$1" 2>/dev/null | head -n 1 || true)"
    [ -n "$id" ] || { echo "missing||0"; return 0; }
    docker inspect -f '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.RestartCount}}' "$id" 2>/dev/null || echo "missing||0"
  }
  if redis_managed; then
    IFS='|' read -r st health rcnt <<<"$(_wrk_cstate valkey)"
    if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; }; then
      ck ok valkey-running "Valkey replication bus container is running and healthy"
    else
      ck FAIL valkey-running "Valkey replication bus container is not healthy (state: $st${health:+, health: $health}; see 'eigenmatrix logs valkey')"
    fi
    if [ "$st" = running ]; then
      cid="$(compose ps -q valkey 2>/dev/null | head -n 1 || true)"
      pong="$(docker exec "$cid" sh -c 'REDISCLI_AUTH="$(cat /run/secrets/valkey_password)" valkey-cli -h 127.0.0.1 -p 6379 ping' 2>/dev/null || true)"
      if [ "$pong" = PONG ]; then
        ck ok valkey-ping "Valkey answered authenticated PING with PONG"
      else
        ck FAIL valkey-ping "Valkey authenticated PING failed (got '${pong:-no response}'; see 'eigenmatrix logs valkey')"
      fi
    else
      ck FAIL valkey-ping "Valkey is not running; cannot verify authenticated PING"
    fi
  fi
  topology_drift_check
  if [ "$TOPO_DRIFT_DETECTED" = 0 ]; then
    ck ok topology-drift "running worker topology matches configured topology ($EFF_TOPOLOGY_ID, $(synapse_worker_count) worker(s))"
  else
    local _dr="" _r
    for _r in ${TOPO_DRIFT_REASONS[@]+"${TOPO_DRIFT_REASONS[@]}"}; do _dr="${_dr:+$_dr; }$_r"; done
    ck FAIL topology-drift "topology drift detected: $_dr (run 'eigenmatrix up' to reconcile)"
  fi
  if synapse_workers_enabled; then
    for w in $(synapse_worker_services); do
      IFS='|' read -r st health rcnt <<<"$(_wrk_cstate "$w")"
      [[ $rcnt =~ ^[0-9]+$ ]] || rcnt=0
      if [ "$st" = running ] && { [ -z "$health" ] || [ "$health" = healthy ]; }; then
        CK_SUBJECT="$w" ck ok worker-running "Synapse worker $w is running and healthy"
      else
        CK_SUBJECT="$w" ck FAIL worker-running "Synapse worker $w is not healthy (state: $st${health:+, health: $health}; see 'eigenmatrix logs $w')"
      fi
      if [ "$st" = missing ]; then
        CK_SUBJECT="$w" ck skip worker-restarts "Synapse worker $w container is missing; restart count unavailable"
      elif [ "$rcnt" -ge 3 ]; then
        CK_SUBJECT="$w" ck hint worker-restarts "Synapse worker $w has restarted $rcnt times (inspect 'eigenmatrix logs $w')"
      else
        CK_SUBJECT="$w" ck ok worker-restarts "Synapse worker $w restart count is $rcnt"
      fi
    done

    local syn_run=""
    syn_run="$(compose ps -q --status running synapse 2>/dev/null | head -n 1 || true)"
    if [ -z "$syn_run" ]; then
      ck skip worker-replication "Synapse main is not running; HTTP replication port 9093 not checked"
    elif worker_replication_check; then
      ck ok worker-replication "Synapse main and all $REPL_WORKERS_TOTAL worker(s) answer on HTTP replication port 9093"
    else
      ck FAIL worker-replication "HTTP replication port 9093 did not answer on: ${REPL_FAILED_SVCS[*]} (see 'eigenmatrix logs <service>')"
    fi

    local edge_f="$DATA_DIR/edge/edge.conf"
    if [ ! -f "$edge_f" ] || [ -L "$edge_f" ]; then
      ck FAIL edge-worker-routes "edge config $edge_f is missing or not a regular file (run 'eigenmatrix up')"
    else
      local edge_bad="" edge_ref="" active_svcs=" "
      for w in $(synapse_worker_services); do active_svcs+="$w "; done
      while IFS= read -r edge_ref; do
        [ -n "$edge_ref" ] || continue
        [ "$edge_ref" != synapse ] || continue
        is_synapse_worker_service "$edge_ref" || continue
        case "$active_svcs" in
          *" $edge_ref "*) ;;
          *) edge_bad="${edge_bad:+$edge_bad, }$edge_ref" ;;
        esac
      done < <(grep -oE "http://${COMPOSE_PROJECT}-synapse-[a-z0-9-]+-1:[0-9]+" "$edge_f" 2>/dev/null \
        | sed -E "s#^http://${COMPOSE_PROJECT}-##; s#-1:[0-9]+\$##" \
        | LC_ALL=C sort -u || true)
      local tls_opts=() skip_nt=0 nt_err="" nt_rc=0
      if [ "$PROXY_TLS" = true ]; then
        if store_locked || [ ! -f "$SECRETS_DIR/proxy_tls.crt" ] || [ ! -f "$SECRETS_DIR/proxy_tls.key" ]; then
          skip_nt=1
        else
          tls_opts=(-v "$SECRETS_DIR/proxy_tls.crt:/run/secrets/proxy_tls_cert:ro" -v "$SECRETS_DIR/proxy_tls.key:/run/secrets/proxy_tls_key:ro")
        fi
      fi
      if [ -n "$edge_bad" ]; then
        ck FAIL edge-worker-routes "edge.conf references inactive worker container(s): $edge_bad (run 'eigenmatrix up' to regenerate)"
      elif [ "$skip_nt" = 1 ]; then
        ck note edge-worker-routes "edge.conf references only active workers (offline nginx -t skipped while PROXY_TLS secrets are locked)"
      else
        resolve_versions
        nt_err="$(nginx_test_file "$edge_f" ${tls_opts[@]+"${tls_opts[@]}"} 2>&1)" || nt_rc=$?
        if [ "$nt_rc" = 0 ]; then
          ck ok edge-worker-routes "edge.conf passes offline nginx -t and references only active workers"
        elif [ "$nt_rc" = 2 ]; then
          ck note edge-worker-routes "edge.conf references only active workers (offline nginx -t skipped: nginx image unavailable locally)"
        else
          ck FAIL edge-worker-routes "edge.conf failed offline nginx -t: ${nt_err:-unknown error}"
        fi
      fi
    fi
  fi
}

doctor_redis() {
  redis_enabled || [ -n "$EFF_REDIS_REQUIRED_BY" ] || return 0
  echo
  CK_SECTION=redis
  echo "Checking Redis bus ($EFF_REDIS_MODE):"
  if [ -n "$EFF_REDIS_REQUIRED_BY" ] && [ "$EFF_REDIS_MODE" = disabled ]; then
    ck FAIL redis-dependency "Redis is required by $EFF_REDIS_REQUIRED_BY but effective mode is disabled"
  elif [ -n "$EFF_REDIS_REQUIRED_BY" ]; then
    ck ok redis-dependency "Redis mode $EFF_REDIS_MODE satisfies dependents ($EFF_REDIS_REQUIRED_BY)"
  elif [ "$REDIS_EXPLICIT" = true ]; then
    ck ok redis-dependency "Redis mode $EFF_REDIS_MODE is retained explicitly (REDIS_EXPLICIT=true, no current dependents)"
  else
    ck ok redis-dependency "Redis mode $EFF_REDIS_MODE is configured (no components require Redis)"
  fi

  local probe_ok=0
  if redis_external; then
    local now line t cert_bad=0 cert_warn=0
    now="$(date -u +%s)"
    if [ "$EFF_REDIS_TLS" = true ]; then
      if [ -n "$REDIS_TLS_CA" ]; then
        while IFS= read -r line; do
          [ -n "$line" ] || continue
          t="${line%% *}"; line="${line#* }"
          if [ "$t" -le "$now" ]; then
            ck FAIL redis-tls "REDIS_TLS_CA certificate expired on ${line%% | *} (${line#* | })"
            cert_bad=1
          elif [ "$t" -le $((now + 30 * 86400)) ]; then
            ck hint redis-tls "REDIS_TLS_CA certificate expires on ${line%% | *} (${line#* | })"
            cert_warn=1
          fi
        done < <(extra_ca_list "$REDIS_TLS_CA" 2>/dev/null || true)
      fi
      if [ -n "$REDIS_TLS_CLIENT_CERT" ]; then
        while IFS= read -r line; do
          [ -n "$line" ] || continue
          t="${line%% *}"; line="${line#* }"
          if [ "$t" -le "$now" ]; then
            ck FAIL redis-tls "REDIS_TLS_CLIENT_CERT expired on ${line%% | *} (${line#* | })"
            cert_bad=1
          elif [ "$t" -le $((now + 30 * 86400)) ]; then
            ck hint redis-tls "REDIS_TLS_CLIENT_CERT expires on ${line%% | *} (${line#* | })"
            cert_warn=1
          fi
        done < <(pem_cert_list "$REDIS_TLS_CLIENT_CERT" 2>/dev/null || true)
      fi
      if [ "$cert_bad" = 0 ] && [ "$cert_warn" = 0 ]; then
        ck ok redis-tls "external Redis TLS is enabled with strict certificate verification ($EFF_REDIS_HOST:$EFF_REDIS_PORT)"
      fi
    else
      ck hint redis-tls "external Redis connection to private host $EFF_REDIS_HOST:$EFF_REDIS_PORT does not use TLS (set REDIS_TLS=true to encrypt)"
    fi

    if store_locked; then
      ck skip redis-external-reach "secrets are locked; cannot probe external Redis $EFF_REDIS_HOST:$EFF_REDIS_PORT"
    else
      resolve_versions
      if redis_probe_run; then
        probe_ok=1
        local _pv="$REDIS_PROBE_VERSION" _pl="$REDIS_PROBE_LATENCY_MS"
        [ -n "$_pv" ] || _pv="restricted"
        [ -n "$_pl" ] || _pl="0"
        ck ok redis-external-reach "external Redis $EFF_REDIS_HOST:$EFF_REDIS_PORT passed DNS, TCP, TLS=$EFF_REDIS_TLS, auth, version ($_pv), and Pub/Sub checks (${_pl}ms)"
      else
        local _pe="$REDIS_PROBE_ERROR" _pr="$REDIS_PROBE_REMEDIATION"
        [ -n "$_pe" ] || _pe="unreachable"
        ck FAIL redis-external-reach "external Redis $EFF_REDIS_HOST:$EFF_REDIS_PORT failed container-network check: $_pe${_pr:+ ($_pr)}"
      fi
    fi
  elif redis_managed; then
    if ! store_locked && [ -n "$(compose ps -q --status running valkey 2>/dev/null | head -n 1 || true)" ]; then
      resolve_versions
      if redis_probe_run; then
        probe_ok=1
      fi
    fi
  fi

  if [ "$probe_ok" = 1 ]; then
    if [ "$REDIS_PROBE_INFO_RESTRICTED" = 1 ]; then
      ck note redis-memory "Redis INFO memory is restricted by ACL; memory headroom not checked"
    elif [[ $REDIS_PROBE_USED_MEM =~ ^[0-9]+$ ]] && [[ $REDIS_PROBE_MAX_MEM =~ ^[0-9]+$ ]]; then
      if [ "$REDIS_PROBE_MAX_MEM" -gt 0 ]; then
        local pct=$(( REDIS_PROBE_USED_MEM * 100 / REDIS_PROBE_MAX_MEM ))
        if [ "$pct" -ge 85 ]; then
          ck hint redis-memory "Redis memory usage is ${pct}% (${REDIS_PROBE_USED_MEM} / ${REDIS_PROBE_MAX_MEM} bytes; consider raising VALKEY_MAXMEMORY or external Redis memory limit)"
        else
          ck ok redis-memory "Redis memory usage is ${pct}% (${REDIS_PROBE_USED_MEM} / ${REDIS_PROBE_MAX_MEM} bytes)"
        fi
      else
        ck ok redis-memory "Redis memory usage is ${REDIS_PROBE_USED_MEM} bytes (maxmemory unlimited)"
      fi
    else
      ck skip redis-memory "Redis memory metrics unavailable"
    fi
  else
    ck skip redis-memory "Redis probe did not run; memory headroom not checked"
  fi
}

cmd_doctor() {
  case "$*" in ""|--json) ;; *) die "usage: eigenmatrix doctor [--json]" ;; esac
  tool_version
  need curl
  note_env_settings
  local ok=0 bad=0 rc=0
  check() { # id, label, url, expected substring
    local body; body="$(curl -s -m 10 "$3" 2>/dev/null || true)"
    if echo "$body" | grep -q "$4"; then ck ok "$1" "$2"; else ck FAIL "$1" "$2  ($3)"; fi
  }
  # (main said whose it is, stack_owner_note: the checks below of what runs
  # and answers are about that server.)
  if [ "$STACK_OWNER_OTHER" = 1 ]; then
    CK_SECTION=project
    echo "The compose project '$COMPOSE_PROJECT' (COMPOSE_PROJECT):"
    ck FAIL project-other-server "it is in use by another server, not this one in $DATA_DIR (see the warning above):" \
      "what runs and answers below is that server, not this one"
    echo
  fi
  CK_SECTION=public
  echo "Checking https://$MATRIX_HOMESERVER_HOST and https://$MATRIX_SERVER_NAME from this machine:"
  check client-api "client API answers"            "https://$MATRIX_HOMESERVER_HOST/_matrix/client/versions" '"versions"'
  if [ "$ENABLE_FEDERATION" = true ]; then
    check federation-api "federation API answers"      "https://$MATRIX_HOMESERVER_HOST/_matrix/federation/v1/version" '"server"'
    check server-lookup "server lookup file"          "https://$MATRIX_SERVER_NAME/.well-known/matrix/server" "$MATRIX_HOMESERVER_HOST"
    check signing-keys "signing keys are published"  "https://$MATRIX_HOMESERVER_HOST/_matrix/key/v2/server" "\"server_name\":\"$MATRIX_SERVER_NAME\""
  fi
  check client-lookup "client lookup file"            "https://$MATRIX_SERVER_NAME/.well-known/matrix/client" "$MATRIX_HOMESERVER_HOST"
  [ "$ENABLE_ELEMENT" != true ] || check web-client "web client loads"         "https://$ELEMENT_HOST/config.json" "$MATRIX_HOMESERVER_HOST"
  doctor_clients
  if initialised; then
    [ "$ENABLE_COTURN" != true ] || doctor_coturn
    [ "$ENABLE_CALLS" != true ] || doctor_calls
    [ "$ENABLE_WEBHOOKS" != true ] || doctor_webhooks
    doctor_ecosystem
    if synapse_workers_enabled || redis_managed || [ -n "$(running_synapse_worker_services)" ]; then doctor_workers; fi
    ! redis_enabled && [ -z "$EFF_REDIS_REQUIRED_BY" ] || doctor_redis
    if [ "$AUTH" = mas ]; then doctor_mas
    elif [ "$(auth_state_get mode)" = mas ]; then
      CK_SECTION=sign-in
      echo
      ck FAIL sign-in-auth-setting "AUTH=$AUTH is set, but this server signs in through the sign-in service (AUTH=mas since" \
        "$(auth_state_get since)); 'eigenmatrix up' refuses to switch back. Set AUTH=mas again"
    fi
    doctor_proxy_hop
    doctor_front
    doctor_stack_network
    [ "$URL_PREVIEWS" != true ] || doctor_url_previews
    [ -z "$EXTRA_CA_FILE" ] || doctor_extra_ca
  else
    doctor_not_set_up
  fi
  [ -z "$SMTP_HOST" ] || doctor_email
  doctor_auth
  doctor_custom
  if initialised; then
    doctor_database
    doctor_admin_access
    doctor_double_puppet
    doctor_bridge_encryption
  fi
  doctor_backups
  doctor_permissions
  if [ "$BIND_SELINUX_LABEL" = off ] && selinux_enforcing; then
    CK_SECTION=selinux; echo; ck hint selinux-label "$SELINUX_HINT"
  fi
  doctor_secrets
  doctor_storage
  doctor_space
  doctor_appdata_backup
  echo
  echo "$ok passed, $bad failed"
  [ "$bad" = 0 ] || rc=1
  [ "$JSON_OUT" = 0 ] || doctor_json "$rc"
  return "$rc"
}

# A bridge's image runs as root in its container, so what it writes in the
# bridge's folder (its first config, its registration, the copies below)
# would belong to root. Every such run ends by giving the folder's contents
# to RUN_UID:RUN_GID, as the bridge does itself when it starts, so eigenmatrix
# finds them as svc_io expects. (Only that folder, the bridge's folder in the
# secrets folder, is in the container, and chown -Rh changes a link itself.)
BRIDGE_OWN='chown -Rh "$MX_OWNER"'
# The file log the image's start script switches off (it deletes the second
# writer of logging.writers when its file name is the one the image used
# before, './logs/mautrix-<name>.log'; the iMessage image's default config
# still has that name), read from the script in the image: BRIDGE_LOG_FILES
# leaves that writer alone, so the image goes on deleting it.
BRIDGE_LOG_DROPPED='MX_LOG_DROPPED="$(sed -n "s/.*writers\[1\]\.filename.*== \"\([^\"]*\)\".*/\1/p" /docker-run.sh 2>/dev/null | head -n 1)"; export MX_LOG_DROPPED'
bridge_yq() { # bridge name, yq args...  (uses the yq shipped in the bridge image)
  local name="$1" e; shift
  # The values of BRIDGE_ENV (the database password among them) reach the
  # container on its standard input, a line 'NAME=value' each: not on a
  # command line, where every user of the host could read them, nor in its
  # environment, which Docker keeps on disk with its configuration.
  for e in ${BRIDGE_ENV[@]+"${BRIDGE_ENV[@]}"}; do
    case "$e" in *$'\n'*) die "the value of ${e%%=*} for bridge '$name' is more than one line; eigenmatrix cannot write it into the bridge's config" ;; esac
  done
  { [ ${#BRIDGE_ENV[@]} = 0 ] || printf '%s\n' "${BRIDGE_ENV[@]}"; } \
    | oneoff "$(bridge_image "$name")" -i --network none --caps bridge-files --entrypoint sh -v "$(bridge_dir "$name"):/data" \
        -e "MX_OWNER=$RUN_UID:$RUN_GID" \
        -- -c 'while IFS= read -r l; do export "$l"; done; '"$BRIDGE_LOG_DROPPED"'
          yq "$@"; rc=$?; '"$BRIDGE_OWN"' /data; exit $rc' sh "$@"
}

BRIDGE_ENV=()   # NAME=value pairs for bridge_yq

# A shell command in a bridge's folder in the secrets folder (mounted at
# /data, also the working directory), as root, with the tools in the bridge
# image.
bridge_sh() { # bridge name, command
  oneoff "$(bridge_image "$1")" --network none --caps bridge-files --entrypoint sh -w /data -v "$(bridge_dir "$1"):/data" \
    -e "MX_OWNER=$RUN_UID:$RUN_GID" -- -ec "trap '$BRIDGE_OWN /data' EXIT
$2"
}

# A bridge reads config.yaml once, when it starts, and rewrites it then by
# renaming a new file over it: a key it knows that the file lacks gets its
# default, a key it does not know is dropped, a value it cannot use is put
# back to its default, and a key whose example value is 'generate' gets a
# random value (bridge_state_keys). eigenmatrix builds the file afresh at
# every 'up' (bridge_build) into a copy next to it (BRIDGE_STAGED, the
# bridge's user's, 600) and renames that over config.yaml, only while no
# container of the bridge runs (see bridge_write_settings and bridge_apply).
# A reader sees the old file or the new one, never a mix, and the bridge's
# next start reads the new one.
BRIDGE_STAGED=.config.yaml.eigenmatrix

# The keys of a bridge's config that eigenmatrix manages (bridge_managed_expr
# writes them), one per line: the key as a yq path, a tab, and where its
# value comes from (the two tokens are written from the registration: one
# changed in the config alone breaks the bridge). custom_bridge_table refuses
# each in a custom file. The bridge's id, bot and user names are not among
# them: they may be changed, with 'up --reregister' (bridges_prepare).
# docs/bridges/README.md lists them.
bridge_managed_keys() { # <name>
  local fw; fw="$(bridge_framework "$1")"
  if [ "$fw" = imessage ]; then
    printf '%s\t%s\n' \
      .homeserver.address "set by eigenmatrix (the homeserver of this stack)" \
      .homeserver.domain "from MATRIX_SERVER_NAME" \
      .homeserver.websocket_proxy "set by eigenmatrix (none: the homeserver reaches the bridge directly)" \
      .appservice.hostname "set by eigenmatrix" \
      .appservice.port "set by eigenmatrix ($IMESSAGE_PORT)" \
      .appservice.database.uri "set by eigenmatrix (a file in the bridge's folder)" \
      .imessage.platform "set by eigenmatrix (BlueBubbles)" \
      .imessage.bluebubbles_url "from BRIDGE_IMESSAGE_BLUEBUBBLES_URL" \
      .imessage.bluebubbles_password "from BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD" \
      .bridge.user "from BRIDGE_IMESSAGE_USER" \
      .bridge.relay.enabled "from BRIDGE_IMESSAGE_RELAY" \
      .bridge.relay.whitelist "from BRIDGE_IMESSAGE_RELAY" \
      .bridge.double_puppet_server_url "set by eigenmatrix (none: no double puppeting for this bridge)" \
      .bridge.backfill.enable "from BRIDGE_IMESSAGE_HISTORY" \
      .bridge.backfill.initial_limit "from BRIDGE_IMESSAGE_HISTORY" \
      .appservice.as_token "from the bridge's registration (eigenmatrix writes both from it)" \
      .appservice.hs_token "from the bridge's registration (eigenmatrix writes both from it)"
    return 0
  fi
  local db=.database n="${1^^}"; [ "$fw" != discord ] || db=.appservice.database
  printf '%s\t%s\n' \
    .homeserver.address "set by eigenmatrix (the homeserver of this stack)" \
    .homeserver.domain "from MATRIX_SERVER_NAME" \
    .appservice.address "set by eigenmatrix (from .appservice.port, the bridge's own)" \
    .appservice.hostname "set by eigenmatrix" \
    .bridge.permissions "from BRIDGE_${n}_USERS, BRIDGE_${n}_ADMINS and BRIDGE_ADMIN" \
    "$db.type" "set by eigenmatrix (PostgreSQL)" \
    "$db.uri" "set by eigenmatrix (its own database and role; on an external server at DB_HOST and DB_PORT, with DB_SSLMODE)" \
    .appservice.as_token "from the bridge's registration (eigenmatrix writes both from it)" \
    .appservice.hs_token "from the bridge's registration (eigenmatrix writes both from it)"
  if [ "$fw" = discord ]; then
    printf '%s\t%s\n' \
      .bridge.backfill.forward_limits.initial.dm "from BRIDGE_${n}_HISTORY" \
      .bridge.backfill.forward_limits.initial.channel "from BRIDGE_${n}_HISTORY" \
      .bridge.backfill.forward_limits.initial.thread "from BRIDGE_${n}_HISTORY" \
      .bridge.encryption.allow "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
      .bridge.encryption.default "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
      .bridge.encryption.require "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
      .bridge.encryption.msc4190 "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
      .bridge.encryption.appservice "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
      .bridge.login_shared_secret_map "from BRIDGE_DOUBLE_PUPPET and BRIDGE_DOUBLE_PUPPET_USERS (its token, in the secrets folder)" \
      .bridge.double_puppet_server_map "set by eigenmatrix (none: double puppeting for this server only)" \
      .bridge.double_puppet_allow_discovery "set by eigenmatrix (false: double puppeting for this server only)"
  else
    printf '%s\t%s\n' \
      .bridge.relay.enabled "from BRIDGE_${n}_RELAY" \
      .bridge.relay.admin_only "from BRIDGE_${n}_RELAY" \
      .bridge.relay.default_relays "from BRIDGE_${n}_RELAY" \
      .backfill.enabled "from BRIDGE_${n}_HISTORY" \
      .backfill.max_initial_messages "from BRIDGE_${n}_HISTORY" \
      .double_puppet.secrets "from BRIDGE_DOUBLE_PUPPET and BRIDGE_DOUBLE_PUPPET_USERS (its token, in the secrets folder)" \
      .double_puppet.servers "set by eigenmatrix (none: double puppeting for this server only)" \
      .double_puppet.allow_discovery "set by eigenmatrix (false: double puppeting for this server only)"
    if [ "$1" != twitter ]; then
      printf '%s\t%s\n' \
        .encryption.allow "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
        .encryption.default "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
        .encryption.require "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
        .encryption.msc4190 "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
        .encryption.self_sign "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION" \
        .encryption.appservice "from BRIDGE_ENCRYPTION and BRIDGE_${n}_ENCRYPTION"
    fi
  fi
  if [ "$1" = telegram ]; then
    printf '%s\t%s\n' .network.api_id "from BRIDGE_TELEGRAM_API_ID" .network.api_hash "from BRIDGE_TELEGRAM_API_HASH"
  fi
}

# The keys a bridge makes itself, at its first start: a random secret where
# its example config says 'generate' (the key of its encryption store, the
# keys that sign the addresses of files it serves, its provisioning
# secret). Taken from its config.yaml as it is at every build (where it
# holds one), since another value breaks what the bridge made with it. One
# per line, as yq paths. Nothing else in config.yaml is the bridge's own:
# what it rewrites there at start comes from the config it read (found by
# starting each image's bridge on its example config and on a built one;
# iMessage makes no such key).
bridge_state_keys() { # <name>
  case "$(bridge_framework "$1")" in
    newer) printf '%s\n' .encryption.pickle_key .provisioning.shared_secret .public_media.signing_key .direct_media.server_key ;;
    discord) printf '%s\n' .bridge.avatar_proxy_key .bridge.provisioning.shared_secret .bridge.direct_media.server_key ;;
  esac
}

