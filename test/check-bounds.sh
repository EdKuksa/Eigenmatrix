#!/usr/bin/env bash
# What each container may do is written down three times: in eigenmatrix
# (SERVICE_BOUNDS, what compose.yaml gets), in the test suite (MXT_BOUNDS in
# test/lib.sh, what check_bounds compares every running container with) and
# in docs/security.md (the table under "What each container may do"). This
# check fails when they disagree on a service's capabilities or on the paths
# it has in memory (tmpfs) with their sizes, and, between eigenmatrix and the
# tests, on whose each tmpfs is.
#
#   test/check-bounds.sh [<repository>]
#
# Prints one line per difference and exits 1 if there is any. Needs bash,
# sed and awk; no Docker. The test suite runs it (scenario settings-check).
set -euo pipefail

REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# The Linux capabilities a row of the docs may name (capabilities(7)); other
# words in capitals there are settings.
CAPS=" AUDIT_CONTROL AUDIT_READ AUDIT_WRITE BLOCK_SUSPEND BPF CHECKPOINT_RESTORE CHOWN DAC_OVERRIDE DAC_READ_SEARCH FOWNER FSETID IPC_LOCK IPC_OWNER KILL LEASE LINUX_IMMUTABLE MAC_ADMIN MAC_OVERRIDE MKNOD NET_ADMIN NET_BIND_SERVICE NET_BROADCAST NET_RAW PERFMON SETFCAP SETGID SETPCAP SETUID SYS_ADMIN SYS_BOOT SYS_CHROOT SYS_MODULE SYS_NICE SYS_PACCT SYS_PTRACE SYS_RAWIO SYS_RESOURCE SYS_TIME SYS_TTY_CONFIG SYSLOG WAKE_ALARM "

# A comma-separated list, sorted, '-' for none.
sorted() { tr ',' '\n' | sed '/^$/d' | LC_ALL=C sort | paste -sd, - | sed 's/^$/-/'; }

# Each source as lines '<service> <caps> <tmpfs>' (tmpfs: path=size, or
# path=size:whose where the source says whose).
from_code() {
  local files=("$REPO/eigenmatrix") f
  if [ -d "$REPO/lib" ]; then
    for f in "$REPO"/lib/[0-9][0-9]-*.sh; do [ -f "$f" ] && files+=("$f"); done
  fi
  sed -n "/^SERVICE_BOUNDS='/,/^'/p" "${files[@]}" | sed '1d;$d' | while read -r s caps tmpfs owner; do
    [ -n "$s" ] || continue
    [ "$tmpfs" = - ] || tmpfs="$(tr ',' '\n' <<<"$tmpfs" | sed "s/\$/:$owner/" | paste -sd, -)"
    echo "$s $(sorted <<<"${caps/#-/}") $(sorted <<<"${tmpfs/#-/}")"
  done
}
from_tests() {
  sed -n "/^MXT_BOUNDS='/,/^'/p" "$REPO/test/lib.sh" | sed '1d;$d' | while read -r s _ caps tmpfs; do
    [ -n "$s" ] || continue
    echo "$s $(sorted <<<"${caps/#-/}") $(sorted <<<"${tmpfs/#-/}")"
  done
}
from_docs() {
  awk '/^## What each container may do/ { on = 1; next } on && /^## / { on = 0 } on && /^\| `/' "$REPO/docs/security.md" \
    | while IFS= read -r row; do
        local names caps tmpfs n
        IFS='|' read -r _ names _ caps tmpfs _ <<<"$row"
        caps="$(grep -o '`[A-Z_]*`' <<<"$caps" | tr -d '`' | while read -r c; do case "$CAPS" in *" $c "*) echo "$c" ;; esac; done | sort -u | paste -sd, -)"
        tmpfs="$(grep -o '`/[^`]*` ([0-9]*[KMG])' <<<"$tmpfs" | sed 's/^`\([^`]*\)` (\([0-9]*\)\([KMG]\))$/\1=\2\3/' | tr 'KMG' 'kmg' | paste -sd, -)"
        for n in $(grep -o '`[a-z<>-]*`' <<<"$names" | tr -d '`'); do
          [ "$n" != "bridge-<name>" ] || n=bridge
          echo "$n $(sorted <<<"$caps") $(sorted <<<"$tmpfs")"
        done
      done
}
# Without whose: what the docs say.
plain() { sed 's/:[a-z]*\(,\|$\)/\1/g'; }

code="$(from_code | LC_ALL=C sort)"
tests="$(from_tests | LC_ALL=C sort)"
docs="$(from_docs | LC_ALL=C sort)"
bad=0
report() { # <what> <expected> <found>
  local line
  while IFS= read -r line; do echo "$1: $line"; bad=1; done < <(diff <(echo "$2") <(echo "$3") | sed -n 's/^< /eigenmatrix (SERVICE_BOUNDS) says: /p; s/^> /but it says:                     /p')
  # (diff exits 1 for a difference, listed above; anything else is a
  # comparison that did not happen, not a pass.)
  wait "$!" || [ "$?" = 1 ] || { echo "$1: could not be compared"; bad=1; }
}
[ -n "$code" ] || { echo "no SERVICE_BOUNDS found in eigenmatrix"; exit 1; }
report "test/lib.sh (MXT_BOUNDS)" "$code" "$tests"
report "docs/security.md (What each container may do)" "$(plain <<<"$code")" "$docs"
if [ "$bad" = 0 ]; then echo "bounds check: ok ($(wc -l <<<"$code") services; eigenmatrix, the tests and the docs agree)"; fi
exit "$bad"
