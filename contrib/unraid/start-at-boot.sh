#!/usr/bin/env bash
# Eigenmatrix: open the Matrix server's encrypted secrets and start it after
# Unraid boots, once Docker is up; or, when that needs a person, say so.
#
# For secrets kept encrypted ('eigenmatrix secrets enable'), with any key:
#   - a key that needs nobody (SECRETS_IDENTITY naming a key file without a
#     passphrase, on the flash drive, /boot/config/...; or
#     SECRETS_IDENTITY_COMMAND naming a command that prints the key
#     unattended): the server is started.
#   - a key that needs a person (a key file behind a passphrase, no key
#     configured, a key file that is not there, a command that fails or takes
#     too long): nothing is started, and ONE Unraid notification per boot
#     (importance warning) says the server is waiting, why, and which command
#     starts it, typed at a terminal (the web terminal will do). The script
#     exits 0 and does not try again by itself.
# With the secrets not kept encrypted it starts nothing (Docker starts the
# containers by itself): it waits for them to be ready (not for a server
# taken down before the reboot), and reports as below.
#
# Run it at boot in one of two ways (docs/unraid.md#encrypted-secrets):
#   - the User Scripts plugin: a script with this file's full path as its
#     only line, scheduled "At Startup of Array";
#   - or these lines at the end of /boot/config/go, which wait for the array
#     in the background (the go file runs before it is up):
#       ( until [ -x /mnt/user/appdata/eigenmatrix/contrib/unraid/start-at-boot.sh ]; do sleep 10; done
#         /mnt/user/appdata/eigenmatrix/contrib/unraid/start-at-boot.sh ) >/dev/null 2>&1 &
#
# It waits up to ten minutes for Docker, then runs 'eigenmatrix boot' (see
# docs/security.md#after-a-reboot): that opens the secrets without a person
# and runs 'eigenmatrix up', or, when it cannot, runs this script again with
# --notify-locked to send the notification. "Once per boot" is eigenmatrix's:
# a marker under /run/eigenmatrix, which a reboot clears; run again in the same
# boot, it notifies again only if the reason changed. What they print (no
# secret) goes to the system log, tag eigenmatrix. Waiting for a person is
# 'eigenmatrix boot' exiting 75 with a line "locked (<reason>): ...". Started
# but not answering yet (a homeserver still starting) is exit 76 with a line
# "not ready (...)": a notification of importance warning. Started (or,
# with readable secrets, started by Docker), but a service not ready, is
# exit 3 with a line "not ready (<service>): ..." for each: a notification
# of importance alert naming them, and exit 1, as for a failure. Anything
# else that is not success (a refusal, a failed start, a DATA_DIR that is
# not there because its disk is not mounted) sends a notification of
# importance alert and exits 1. Success is exit 0 with the line that says
# the server started (its homeserver answered) or that there is nothing to
# do. Run again when the server runs already, it changes nothing.
#
# Which server: the eigenmatrix two folders up from this file, with its
# config.env, unless EIGENMATRIX or EIGENMATRIX_CONFIG say otherwise (set them in
# the two lines below on a copy of this file outside the repository).
# EIGENMATRIX_NOTIFY names another program to call instead of Unraid's notify
# (as for the backup hook).
EIGENMATRIX="${EIGENMATRIX:-}"
EIGENMATRIX_CONFIG="${EIGENMATRIX_CONFIG:-}"

set -u
umask 077
self="$(readlink -f "${BASH_SOURCE[0]}")"
here="$(cd "$(dirname "$self")" && pwd)"
[ -n "$EIGENMATRIX" ] || EIGENMATRIX="$here/../../eigenmatrix"
[ -n "$EIGENMATRIX_CONFIG" ] || EIGENMATRIX_CONFIG="$(dirname "$EIGENMATRIX")/config.env"
export EIGENMATRIX_CONFIG
NOTIFY="${EIGENMATRIX_NOTIFY:-/usr/local/emhttp/webGui/scripts/notify}"

say() {
  echo "eigenmatrix: $*"
  logger -t eigenmatrix -- "$*" 2>/dev/null || true
}

# An Unraid notification (or EIGENMATRIX_NOTIFY's). Fails if it was not sent.
notify() { # <warning|alert> <subject> <message>
  [ -x "$NOTIFY" ] || { say "cannot send a notification: $NOTIFY is not there"; return 1; }
  "$NOTIFY" -e "eigenmatrix" -i "$1" -s "$2" -d "$3" >/dev/null 2>&1
}

# Run by 'eigenmatrix boot' (as its --locked-command), once per boot and
# reason: the secrets cannot be opened without a person. What it knows is in
# the environment: EIGENMATRIX_LOCKED_REASON, EIGENMATRIX_LOCKED_MESSAGE and
# EIGENMATRIX_START_COMMAND.
if [ "${1:-}" = --notify-locked ]; then
  msg="${EIGENMATRIX_LOCKED_MESSAGE:-the key that opens them needs a person}"
  start="${EIGENMATRIX_START_COMMAND:-eigenmatrix up}"
  if notify warning "Matrix server waiting for its key" \
      "The Matrix server's secrets are encrypted and were not opened at boot: $msg. Nothing was started. To start it, run in a terminal: $start"; then
    # (Printed only: eigenmatrix passes it on to the log with its own output.)
    echo "eigenmatrix: notification sent: the Matrix server waits for its key (${EIGENMATRIX_LOCKED_REASON:-unknown reason})"
    exit 0
  fi
  echo "eigenmatrix: the notification that the Matrix server waits for its key could not be sent"
  exit 1
fi

i=0
until docker info >/dev/null 2>&1; do
  i=$((i + 1))
  if [ "$i" -gt 60 ]; then
    say "Docker did not start within ten minutes; the Matrix server was not started"
    notify alert "Matrix server not started" "Docker did not start within ten minutes after boot." || true
    exit 1
  fi
  sleep 10
done

# 'eigenmatrix boot', with nothing to read from (nothing waits for a person);
# its output to the log. Its command for a locked server is this script with
# --notify-locked (and EIGENMATRIX_NOTIFY, which that command's clean
# environment would not have).
locked="$(printf '%q --notify-locked' "$self")"
[ -z "${EIGENMATRIX_NOTIFY:-}" ] || locked="EIGENMATRIX_NOTIFY=$(printf '%q' "$EIGENMATRIX_NOTIFY") $locked"
rc=0
out="$("$EIGENMATRIX" boot --locked-command "$locked" </dev/null 2>&1)" || rc=$?
printf '%s\n' "$out" | logger -t eigenmatrix 2>/dev/null || printf '%s\n' "$out"
# Success is exit 0 together with the line that says which: started (the
# homeserver answered) or nothing to do. Exit 0 without either is not
# believed: it is reported as a failure below.
if [ "$rc" = 0 ]; then
  if grep -q '^==> started: ' <<<"$out"; then
    say "the secrets are open and the Matrix server is up"
    exit 0
  elif grep -q '^==> the secrets are not kept encrypted: .*nothing to do$' <<<"$out"; then
    say "the secrets are not kept encrypted: nothing to do at boot (Docker starts the Matrix server's containers)"
    exit 0
  fi
fi
# Waiting for its key: exit code 75 and the line that says why, both
# (anything else is a failure, and an alert).
locked_line="$(grep -m1 '^locked (' <<<"$out" || true)"
if [ "$rc" = 75 ] && [ -n "$locked_line" ]; then
  say "the Matrix server waits for its key, nothing was started: $locked_line"
  exit 0
fi
# Started, but the homeserver does not answer yet: exit code 76 and the
# line "not ready (", both. A warning, not "not started".
ready_line="$(grep -m1 '^not ready (' <<<"$out" || true)"
if [ "$rc" = 76 ] && [ -n "$ready_line" ]; then
  say "the Matrix server was started, but does not answer yet: $ready_line"
  notify warning "Matrix server started, not answering yet" \
    "The Matrix server was started at boot, but its homeserver did not answer within the time eigenmatrix waits. It may still be starting (a large database, a migration). Check it with: eigenmatrix status (see the system log, tag eigenmatrix)" || true
  exit 0
fi
# Running, but a service is not ready: exit code 3 and a line
# "not ready (<service>): ..." for each. An alert naming them, as for a
# failure.
unready="$(sed -n 's/^not ready (\([^)]*\)): .*/\1/p' <<<"$out" | sort -u | xargs | sed 's/ /, /g')"
if [ "$rc" = 3 ] && [ -n "$unready" ]; then
  say "the Matrix server runs, but not every service is ready: $unready"
  notify alert "Matrix server: a service is not ready" \
    "The Matrix server runs after boot, but not every service is ready: $unready. Check it with: eigenmatrix status (see the system log, tag eigenmatrix)" || true
  exit 1
fi
if [ "$rc" = 0 ]; then err="eigenmatrix boot ended without saying that the server started"
else err="$(grep -m1 '^error:' <<<"$out" || echo "eigenmatrix boot failed (exit $rc)")"; fi
say "FAILED to start the Matrix server: $err"
notify alert "Matrix server not started" "$err (see the system log, tag eigenmatrix)" || true
exit 1
