---
name: "Bug report"
about: "Report a bug in Eigenmatrix"
labels:
  - bug
---

> **Do not paste secrets.** Never attach or paste `config.env`,
> `integrations.env`, anything from `SECRETS_DIR`, private keys
> (`AGE-SECRET-KEY-1...`, `signing.key`), passwords, tokens, or backup
> archives. If you attach a `diagnose` bundle, unpack it first (`tar -xzf`)
> and review `MANIFEST.txt`, `settings.txt` and `logs/` before uploading.

## Environment

- `eigenmatrix version`:
- Host OS and kernel (`uname -sr`):
- Docker Engine version (`docker version --format '{{.Server.Version}}'`):
- Docker Compose version (`docker compose version --short`):
- Layout (bundled/external DB, `AUTH` mode, Synapse topology & Redis mode, reverse-proxy layout, TUI or CLI, Unraid or systemd):

## What happened

Describe the problem and include the exact command and error message.

## Expected behaviour

Describe what you expected to happen.

## Steps to reproduce

1.
2.
3.

## Diagnostics

Paste the output of `./eigenmatrix status --json` (or `./eigenmatrix status`;
redact your server name if you prefer), or attach a redacted bundle generated
with:

    ./eigenmatrix diagnose --anonymize

(Inspect the unpacked archive before sharing it.)
