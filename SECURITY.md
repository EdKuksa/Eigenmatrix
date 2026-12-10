# Security policy

## Supported versions

Security fixes apply to the current release only.

| Version | Supported |
|---|---|
| `1.0` | Yes |
| Older versions | No |

## Reporting a vulnerability

**Do not open a public issue for a security vulnerability.**

Report vulnerabilities privately through the repository host's private
security advisory or private issue feature, or through the private maintainer
contact listed on the repository page.

We will acknowledge your report, confirm whether it is reproducible, and
coordinate a fix before public disclosure.

## Scope

### In scope

- The `eigenmatrix` script and its command-line handling.
- The Go interactive TUI (`tui/`), prebuilt static binaries (`bin/`), and
  checksum verification (`bin/SHA256SUMS`).
- Machine-readable manifests and registries (`components.lock`, `release.json`,
  `topologies.json`).
- Generated service configurations (`compose.yaml`, `homeserver.yaml`, worker
  YAMLs, `edge.conf`, and web client, bridge, MAS, calls, TURN, hookshot, and
  ecosystem service configs).
- File permissions, ownership, symlink safety, and container hardening.
- Secret storage, `secrets enable`, `secrets renew`, backup encryption,
  restore drills, and diagnostic redaction (`eigenmatrix diagnose`).
- Helper scripts in `contrib/`.

### Out of scope

Vulnerabilities in upstream software deployed by Eigenmatrix belong with those
projects directly:

- Matrix Synapse, Matrix Authentication Service (MAS), matrix-hookshot
- PostgreSQL, Valkey and external Redis, nginx, coturn, LiveKit,
  `lk-jwt-service`
- All 8 web clients: Element Web, Hydrogen, Cinny, Sable, SchildiChat Web,
  FluffyChat Web, Commet Web, WizardChat
- All 15 bridges: mautrix bridges (`whatsapp`, `signal`, `telegram`, `discord`,
  `slack`, `gmessages`, `gvoice`, `meta`, `twitter`, `bluesky`, `linkedin`,
  `imessage`), Heisenbridge (`irc`), Steam (`steam`), and Postmoogle (`email`)
- All 7 ecosystem services: Draupnir, Sygnal, ntfy, Maubot (and its Forgejo
  plugin), Baibot, Fetchery Matrix Bot, and Matrix Music Bot
- `age`

If an upstream security fix is released and `components.lock` needs a manifest
update, mention it in a regular issue or pull request.

## What to include

Include enough detail to reproduce the issue safely:

- `./eigenmatrix version` output, host OS, Docker Engine version and Docker
  Compose version.
- Steps to reproduce and the observed security impact.
- If diagnostics help, attach a redacted bundle from
  `./eigenmatrix diagnose --anonymize` **only after** unpacking it
  (`tar -xzf <file>`) and reviewing `MANIFEST.txt`, `settings.txt` and `logs/`
  yourself ([docs/troubleshooting.md](docs/troubleshooting.md#a-diagnostic-bundle)).

**Never include** `config.env`, `integrations.env`, any file from
`SECRETS_DIR`, private keys (`AGE-SECRET-KEY-1...`, `signing.key`), passwords,
tokens or backup archives.
