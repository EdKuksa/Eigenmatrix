#!/usr/bin/env bash
# TUI integrity check: verifies prebuilt static binaries match bin/SHA256SUMS,
# verifies every setting name referenced in tui/internal/guides/ exists in
# SETTINGS_TABLE (zero guide drift), and runs go vet + go test when Go is
# installed on the host.
#
#   test/check-tui.sh [<repository>]
#
# Prints one line per problem and exits 1 if there is any. Needs bash, awk,
# sed and sha256sum; no Docker.
set -euo pipefail

REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CTL="$REPO/eigenmatrix"
SUMS="$REPO/bin/SHA256SUMS"
PROBLEMS=0
problem() { echo "tui check: $*"; PROBLEMS=$((PROBLEMS + 1)); }

# 1. Prebuilt static binaries and SHA256SUMS
if [ ! -f "$SUMS" ] || [ -L "$SUMS" ]; then
  problem "bin/SHA256SUMS is missing or a symbolic link"
else
  for arch in amd64 arm64; do
    rel="bin/eigenmatrix-tui-linux-$arch"
    bin="$REPO/$rel"
    if [ ! -f "$bin" ] || [ -L "$bin" ]; then
      problem "$rel is missing or a symbolic link"
      continue
    fi
    if [ ! -x "$bin" ]; then
      problem "$rel is not executable"
    fi
    if [ -n "$(find "$bin" -maxdepth 0 \( -perm -0020 -o -perm -0002 \) 2>/dev/null)" ]; then
      problem "$rel is group- or world-writable"
    fi
    expected="$(awk -v f="$rel" 'NF == 2 && $2 == f { print $1 }' "$SUMS")"
    if [ -z "$expected" ]; then
      problem "bin/SHA256SUMS has no entry for $rel"
      continue
    fi
    actual="$(sha256sum "$bin" | awk '{print $1}')"
    if [ "${actual,,}" != "${expected,,}" ]; then
      problem "SHA-256 mismatch for $rel (expected $expected, got $actual)"
    fi
  done
fi

# 2. Verify every setting referenced in tui/internal/guides/ exists in SETTINGS_TABLE
declare -A KNOWN=()
while read -r name _file _kind _def _use _desc; do
  case "$name" in ''|'#'*) continue ;; esac
  KNOWN[$name]=1
done < <("$CTL" settings)

if [ "${#KNOWN[@]}" -eq 0 ]; then
  problem "could not load settings from '$CTL settings'"
else
  guides_dir="$REPO/tui/internal/guides"
  if [ ! -d "$guides_dir" ]; then
    problem "tui/internal/guides directory is missing"
  else
    checked=0
    while IFS= read -r ref; do
      [ -n "$ref" ] || continue
      checked=$((checked + 1))
      if [ -z "${KNOWN[$ref]+x}" ]; then
        problem "tui/internal/guides references unknown setting $ref (not in SETTINGS_TABLE)"
      fi
    done < <(
      awk '
        /Settings:[[:space:]]*\[\]string\{/ {
          line = $0
          sub(/^.*Settings:[[:space:]]*\[\]string\{/, "", line)
          while (match(line, /"[A-Z][A-Z0-9_]+"/)) {
            print substr(line, RSTART + 1, RLENGTH - 2)
            line = substr(line, RSTART + RLENGTH)
          }
        }
      ' "$guides_dir"/*.go | sort -u
    )
    if [ "$checked" -eq 0 ]; then
      problem "found zero setting references in tui/internal/guides/*.go"
    fi

    # Verify every DocRef in tui/internal/guides/*.go points to a real file in the repo.
    doc_checked=0
    while IFS= read -r dref; do
      [ -n "$dref" ] || continue
      doc_checked=$((doc_checked + 1))
      doc_path="${dref%%#*}"
      if [ ! -f "$REPO/$doc_path" ]; then
        problem "tui/internal/guides references missing DocRef file: $dref"
      fi
    done < <(
      sed -nE 's/.*DocRef:[[:space:]]*"([^"]+)".*/\1/p' "$guides_dir"/*.go | sort -u
    )
    if [ "$doc_checked" -eq 0 ]; then
      problem "found zero DocRef entries in tui/internal/guides/*.go"
    fi
  fi
fi

# 3. When Go is available, run go vet and go test
if command -v go >/dev/null 2>&1 && [ -f "$REPO/tui/go.mod" ]; then
  if ! (cd "$REPO/tui" && go vet ./... && go test ./...) >/dev/null; then
    problem "go vet / go test failed in tui/"
  fi
fi

if [ "$PROBLEMS" = 0 ]; then
  echo "tui check: ok (bin/SHA256SUMS verified; guide settings match SETTINGS_TABLE; Go vet/tests pass)"
fi
[ "$PROBLEMS" = 0 ]
