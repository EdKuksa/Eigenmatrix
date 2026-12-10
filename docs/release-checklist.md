# Release checklist

Maintainer checklist to complete before tagging a public release. Automated
gates run first; the manual end-to-end checks cover everything that needs
real clients, public DNS, real networks, or real reboots.

## Automated gate

Run all of these on the exact commit to be tagged:

1. **Static checks (all seven must exit `0`):**

       bash -n eigenmatrix
       test/check-settings.sh
       test/check-links.sh
       test/check-recipes.sh
       test/check-bounds.sh
       test/check-doctor-ids.sh
       test/check-tui.sh

2. **Manifests, registries, and static TUI binaries:**
   - Confirm `components.lock` (`# release=`) and `release.json` (`version`,
     `backup_format`, supported PostgreSQL majors, pinned static artifacts)
     match `./eigenmatrix version`, and every component entry is pinned by
     digest (`@sha256:...`) to current upstream security releases. Regenerate
     `components.lock` with `test/make-manifest.sh` if any tag changed.
   - Confirm `topologies.json` passes `test/check-settings.sh` schema and
     preset validation.
   - Rebuild the static Linux `amd64`/`arm64` TUI binaries and `bin/SHA256SUMS`
     with `umask 022 && ./tui/build.sh`, then run
     `cd tui && go vet ./... && go test -race -count=1 ./...` and re-run
     `test/check-tui.sh`.
3. **Full integration suite with no skips:**

       test/run.sh --no-skips

   On Unraid, run the full suite with `MXT_SCRATCH` on `/mnt/user` plus
   `unraid-backup` on a filesystem that supports `chattr`
   ([test/README.md](../test/README.md#which-tests-to-run-for-a-change)).
4. **Multi-distribution suite:**

       test/distro.sh

   Confirm every row passes: Debian 12/13, Ubuntu 22.04/24.04/26.04,
   AlmaLinux 9, Fedora, Alpine with GNU programs, Alpine with GNU programs
   under bash 4.4, Alpine busybox refusal, bash 4.3 refusal, and
   `systemd-analyze verify` on `contrib/systemd/`.

## Manual end-to-end checks

Automated tests do not cover public DNS, real mobile clients, federation with
external homeservers, real bridge logins, interactive SSH/web-terminal TUI
rendering, or physical reboots
([test/README.md](../test/README.md#not-covered)). Run and record all checks on
a real domain behind a real HTTPS reverse proxy:

| # | Check | What to verify |
|---|---|---|
| 1 | **External client access & web clients** | Sign in from outside your LAN with Element Web, any enabled additional web clients ([clients.md](clients.md)), and Element X (iOS and/or Android) through the real reverse proxy and public HTTPS DNS; confirm `./eigenmatrix doctor` reports `ok` across all public checks. |
| 2 | **Federation** | Join a public room on `matrix.org` (or another independent homeserver), exchange messages both ways, and pass the public Matrix federation tester. |
| 3 | **All three auth modes** | Verify sign-in on local passwords (`AUTH=synapse`, `PASSWORDS=true`), direct Synapse OIDC (`AUTH=synapse` with a real OIDC provider such as Authentik or Keycloak), and `AUTH=mas` with a real OIDC provider, plus `auth emergency on` and `auth emergency off`. |
| 4 | **Mobile push notifications** | Background Element X on a mobile device, send a message from another account, and confirm the push notification arrives (including Sygnal / ntfy if enabled). |
| 5 | **E2EE messages and attachments** | Exchange end-to-end encrypted text messages and file attachments between two distinct devices and verify both decrypt and display cleanly. |
| 6 | **Cross-network calls** | Place calls between two different networks (mobile data against home Wi-Fi): a classic 1:1 call through `coturn` and a group / Element X call through LiveKit; confirm audio and video both ways. |
| 7 | **Real bridge login, ecosystem bots, and workers** | Log in to real remote networks for supported bridges (sending messages both ways, including double puppeting and E2BE where supported), smoke-test enabled ecosystem bots (Draupnir, Maubot/Forgejo, Baibot, Fetchery Matrix Bot, Matrix Music Bot), and verify a multi-worker Synapse topology with managed Valkey or external Redis under live client traffic. |
| 8 | **Interactive TUI over SSH and web terminal** | Launch `./eigenmatrix` over SSH (`80x24` and wide terminal) and Unraid Web Terminal; verify Guided Setup, Control Center tabs (Dashboard, Clients, Scaling & Topology, Bridges & Bots, Moderation, Updates, Disaster Recovery, Troubleshooting), and TTY handoffs (`up`, `logs`, `backup verify`). |
| 9 | **Real host reboots** | Reboot a real Unraid host and a real systemd Linux host with plain secrets, unattended encrypted secrets, and manual-unlock encrypted secrets (`contrib/unraid/`, `contrib/systemd/`). Confirm unattended startups come back healthy and manual-unlock boots report locked (`exit 75`) and recover cleanly with `secrets unlock` + `up`. |
| 10 | **Clean-host restore** | On an empty VM with no prior files, restore using only the release checkout, an encrypted backup archive, and the separately held recovery key(s) ([recovery.md](recovery.md#1-lost-or-replaced-host)). Confirm accounts sign in, room history and media are intact, the signing key matches, and `eigenmatrix doctor` passes. |

## Recording results

Record the completed release verification (release version and tag,
`components.lock` versions, `bin/SHA256SUMS`, test host OS, Docker and Compose
versions, date, and pass/fail notes for every automated and manual item above)
alongside the release notes or release record before publishing the tag.
