#!/usr/bin/env bash
# Build reproducible static Linux binaries (amd64 and arm64) for the
# Eigenmatrix TUI into bin/ and regenerate bin/SHA256SUMS.
set -euo pipefail
umask 022

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_DIR/bin"
VERSION="$(sed -n 's/^EIGENMATRIX_VERSION=\(.*\)$/\1/p' "$REPO_DIR/eigenmatrix" | head -n 1)"
VERSION="${VERSION:-1.0.0}"

mkdir -p "$OUT_DIR"
chmod 755 "$OUT_DIR"

cd "$SCRIPT_DIR"
for arch in amd64 arm64; do
  target="$OUT_DIR/eigenmatrix-tui-linux-$arch"
  echo "==> building bin/eigenmatrix-tui-linux-$arch (version $VERSION)"
  CGO_ENABLED=0 GOOS=linux GOARCH="$arch" \
    go build -trimpath -buildvcs=false \
    -ldflags="-s -w -X main.version=$VERSION" \
    -o "$target" .
  chmod 755 "$target"
done

(
  cd "$REPO_DIR"
  sha256sum bin/eigenmatrix-tui-linux-amd64 bin/eigenmatrix-tui-linux-arm64 > bin/SHA256SUMS
  chmod 644 bin/SHA256SUMS
)
echo "==> wrote bin/SHA256SUMS"
cat "$OUT_DIR/SHA256SUMS"
