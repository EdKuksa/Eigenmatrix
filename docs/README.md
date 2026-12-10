# Documentation

One topic per page. Each page is the one place its topic is explained; the
others link to it.

## Start here

- [tui.md](tui.md): interactive terminal interface with a **Standard (Quick)
  Setup** (hardware-probed engine & topology recommendations) vs **9-Step
  Advanced Setup Wizard**, inline **Details & Implications** guides, Proxy
  Recipe modal, Web Clients & Bridges Studios, and a 10-tab live Server Control
  Center over SSH or local terminals.
- [setup.md](setup.md): from nothing to a federating homeserver, step by
  step. DNS records and which names to proxy through a CDN.
- [concepts.md](concepts.md): the ideas the other pages rely on. Server
  name and homeserver host, proxied and DNS-only names, the TURN relay and
  group calls, how people sign in, the two settings files, what is
  precious and what is generated.
- [hosts.md](hosts.md): the machines it runs on: what it needs (bash, the
  GNU basic programs, Docker and Compose versions), the systems it is
  tested on, what is expected to work and what is not supported.
- [support.md](support.md): stack minimums, feature support matrix, scope and
  technical boundaries, untested environments, bridge and ecosystem limits,
  backup format compatibility, and rollback limits.
- [unraid.md](unraid.md): what differs on Unraid, start to finish.
- [troubleshooting.md](troubleshooting.md): when something does not work.
  Start with `status`, `troubleshoot`, `logs` and `doctor`; then the usual
  causes of each symptom, and a bundle to send with a report (`diagnose`).

## Setting it up

- [reverse-proxy.md](reverse-proxy.md): built-in **Traefik v3 + Let's Encrypt**
  (`PROXY_MODE=bundled`, HTTP-01 / TLS-ALPN-01 / 100+ Lego DNS-01 providers),
  live `./eigenmatrix proxy recipe <npm|caddy|nginx|traefik>` generator,
  trusted proxy settings, external proxy layouts, verified recipes, and
  Tailscale Serve/Funnel notes.
- [ports.md](ports.md): every port the stack uses: which to forward on your
  router, which only your reverse proxy reaches, which never leave the
  server.
- [networking.md](networking.md): the stack's own Docker network, and choosing
  its range (`NETWORK_SUBNET`) when Docker's clashes with a network of yours
  or many stacks share one machine.
- [database.md](database.md): the bundled PostgreSQL, or one you already
  run.
- [clients.md](clients.md): managing all 8 multi-subdomain Matrix web clients
  (Element Web, Hydrogen, Cinny, Sable, SchildiChat Web, FluffyChat Web,
  Commet Web with SHA-256 tarball verification, and WizardChat), Element Web
  branding, theme, custom assets and sign-in buttons, collision protection,
  reverse-proxy targets, updates, and rollbacks.
- [homeserver.md](homeserver.md): choosing between **Synapse**, **Tuwunel**,
  and **Continuwuity** (`HOMESERVER`, permanent once initialized), plus common
  homeserver settings (presence, public room list, profiles, link previews,
  remote media retention, and logging).
- [workers.md](workers.md): single-host Synapse multi-role worker topologies
  (8 roles, 9 presets, named custom topologies), internal `edge` routing with
  room-ID hash affinity, managed Valkey vs external Redis, PostgreSQL
  connection budgeting, and workload recipes.
- [customizing.md](customizing.md): your own additions to the homeserver's
  configuration, for what no setting covers: how they are merged and
  checked, and what they may not change.
- [email.md](email.md): sending email through your mail server: password
  resets, address confirmations, notifications; who sends which, the
  password, testing it, your own certificate authority.

## Calls

- [turn.md](turn.md): the TURN relay for classic one-to-one calls, bundled
  or one you already run.
- [calls.md](calls.md): group calls and Element X calls, with a LiveKit
  media server.

## Running it

- [users.md](users.md): accounts and invite codes.
- [admin.md](admin.md): day-two Synapse administration, live resource stats,
  device sessions, rooms, abuse reports, media quarantine, federation queues,
  server statistics, and troubleshooting probes.
- [authentication.md](authentication.md): sign-in: passwords, a provider
  such as Authentik through the homeserver or through the Matrix
  Authentication Service (`AUTH=mas`), the way back in when the provider is
  down, linking accounts, moving an existing server to the sign-in service
  and back.
- [backups.md](backups.md): backups, encrypted backups, restoring, moving
  to a new host.
- [recovery.md](recovery.md): unified recovery runbook for lost hosts, locked
  boots, failed updates, IdP outages, lost keys, corrupt databases, full disks
  and off-machine backup copies.
- [storage.md](storage.md): the media on a disk or share of its own
  (`MEDIA_DIR`), moving it there, network shares, the free-space checks and
  how much media there is.
- [updating.md](updating.md): the three update layers (host OS, Eigenmatrix
  release, container images), pre-update impact plans (`update --plan`), what
  goes down and what restarts when, per-client updates, rolling back, and
  moving PostgreSQL to a new major version.
- [monitoring.md](monitoring.md): all `schema: 1` `--json` outputs across
  monitoring, admin, planning, topology, and diagnostics commands, the ID of
  every `doctor` check, exit codes, and cron/systemd/push monitoring hooks.
- [security.md](security.md): who can read and change the server's files,
  the secrets folder, and keeping the secrets encrypted on disk.

## Reference

- [reference.md](reference.md): every command and every setting, with its
  file, kind of value and default. Made from `eigenmatrix` itself.
- [files.md](files.md): every file and folder the tool reads or makes, and
  what it is.

## Integrations

- [bridges/README.md](bridges/README.md): all 15 messaging bridges (WhatsApp,
  Signal, Telegram, Discord, Slack, Google Messages, Google Voice, Meta,
  Twitter/X, Bluesky, LinkedIn, iMessage, IRC/Heisenbridge, Steam,
  Email/Postmoogle), with a page per bridge.
- [webhooks.md](webhooks.md): `matrix-hookshot` generic HTTP webhooks plus
  native GitHub, GitLab and Jira integrations into rooms.
- [ecosystem.md](ecosystem.md): optional ecosystem services: Draupnir
  moderation bot, Sygnal push gateway, ntfy UnifiedPush server, Maubot (with
  non-webhook Forgejo OAuth integration), Baibot AI chatbot, Fetchery Matrix
  Bot, and Matrix Music Bot.

## The tests and project

- [../test/README.md](../test/README.md): the test suite, what each
  scenario covers and what it does not.
- [release-checklist.md](release-checklist.md): maintainer end-to-end release
  checklist (automated gates and manual checks).
- [../SECURITY.md](../SECURITY.md): private vulnerability reporting and
  security scope.
- [../CONTRIBUTING.md](../CONTRIBUTING.md): running checks and tests, code
  and documentation conventions, and licence expectations.
