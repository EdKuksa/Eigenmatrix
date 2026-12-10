package guides

import (
	"fmt"
	"strings"

	"eigenmatrix/tui/internal/cli"
)

// Entry holds structured operator guidance shown in the Details & Implications pane.
type Entry struct {
	Key          string
	Title        string
	Summary      string
	Options      []string
	Implications []string
	DocRef       string
	Settings     []string
}

var entries = map[string]Entry{
	// ---- Setup Mode Chooser & Standard (Quick) Setup ----
	"mode:choose": {
		Key:     "mode:choose",
		Title:   "Choose Setup Experience",
		Summary: "Pick Standard Setup for a fast hardware-aware auto-configuration, or Advanced Setup for full step-by-step control over every setting.",
		Options: []string{
			"Standard Setup (Quick — Recommended): answer 3 quick screens (Domain, Proxy, Scale). Eigenmatrix probes your CPU, RAM, disk, and OS and auto-configures the best homeserver engine and topology — even if you explicitly pick Synapse, Tuwunel, or Continuwuity.",
			"Advanced Setup (Full — 9 Steps): manually configure every detail (engine, storage/UID, proxy, OIDC/MAS, web clients, calls, bridges, bots, and Synapse workers).",
		},
		Implications: []string{
			"You can switch from Standard Setup to Advanced Setup at any time without losing your answers.",
			"Both modes produce the exact same clean config.env and hardened Docker Compose stack.",
		},
		DocRef:   "docs/tui.md",
		Settings: []string{"HOMESERVER", "PROXY_MODE", "MATRIX_SERVER_NAME"},
	},
	"std:domain": {
		Key:     "std:domain",
		Title:   "Standard Setup 1/4 — Domain & Basics",
		Summary: "Enter the domain name that appears in your Matrix user IDs (@alice:example.com). Eigenmatrix automatically derives clean subdomains and safe storage paths.",
		Options: []string{
			"MATRIX_SERVER_NAME: your base domain (e.g. example.com). Eigenmatrix auto-fills matrix.example.com and element.example.com.",
			"DATA_DIR & Runtime UID: automatically detects Unraid (99:100 nobody:users) or standard Linux unprivileged UID/GID.",
		},
		Implications: []string{
			"PERMANENT: MATRIX_SERVER_NAME cannot be changed after the first start without wiping the server.",
			"Create DNS A/AAAA records pointing matrix.<domain>, element.<domain>, and (if calls enabled) rtc.<domain> to your server.",
		},
		DocRef:   "docs/setup.md",
		Settings: []string{"MATRIX_SERVER_NAME", "MATRIX_HOMESERVER_HOST", "ELEMENT_HOST", "DATA_DIR", "RUN_UID", "RUN_GID"},
	},
	"std:proxy": {
		Key:     "std:proxy",
		Title:   "Standard Setup 2/4 — Reverse Proxy & HTTPS",
		Summary: "Tell Eigenmatrix whether you want built-in automatic HTTPS (Traefik v3 + Let's Encrypt) or already run an external proxy like NPM, Caddy, nginx, or Traefik.",
		Options: []string{
			"Bundled Traefik v3 (No existing proxy): handles automatic Let's Encrypt HTTPS via HTTP-01, TLS-ALPN-01, or 100+ Lego DNS-01 providers (Cloudflare, DuckDNS, Route53, Porkbun, etc.) — non-root, read-only, zero docker.sock.",
			"Existing External Proxy (NPM / Caddy / nginx / Traefik): connect via shared Docker network (e.g. NPM), localhost ports, or LAN TLS — press [r] anytime for an exact copy-paste Proxy Recipe!",
		},
		Implications: []string{
			"On Unraid, set PROXY_HTTP_PORT=18080 and PROXY_HTTPS_PORT=18443 (and router-forward 80->18080, 443->18443) so bundled Traefik never collides with Unraid's WebGUI, or use DNS-01 with zero port-80 forwarding.",
			"External proxy users can press [r] to inspect or export exact NPM, Caddy, nginx, or Traefik configs populated with their domains.",
		},
		DocRef:   "docs/reverse-proxy.md",
		Settings: []string{"PROXY_MODE", "PROXY_ACME_EMAIL", "PROXY_ACME_CHALLENGE", "PROXY_ACME_DNS_PROVIDER", "PROXY_HTTP_PORT", "PROXY_HTTPS_PORT", "PROXY_NETWORK", "PROXY_CONTAINER", "PROXY_TLS"},
	},
	"std:workload": {
		Key:     "std:workload",
		Title:   "Standard Setup 3/4 — Engine Preference & Workload",
		Summary: "Choose Auto (Recommended) to let Eigenmatrix pick the best engine from your hardware and user count, OR pick Synapse, Tuwunel, or Continuwuity explicitly and still get full hardware-tuned auto-configuration.",
		Options: []string{
			"Auto (Recommended): probes CPU, RAM, and workload — recommends Tuwunel for lightweight/personal servers (<4 GiB RAM or <=25 users without MAS/bridges) and Synapse + optimal worker topology for larger, MAS, or bridged servers.",
			"Synapse (Python / PostgreSQL): full reference homeserver; required for MAS OIDC, managed bridges, Hookshot, Draupnir/Baibot, multi-worker scaling, and REST admin APIs (~300-800+ MB RAM).",
			"Tuwunel (Rust / RocksDB): ultra-fast conduwuit successor (~80-150 MB RAM); native Element X & Element Call; zero PostgreSQL unless Maubot is enabled.",
			"Continuwuity (Rust / RocksDB): active conduwuit continuation (~80-150 MB RAM); shares Tuwunel's lightweight single-process Rust/RocksDB architecture.",
		},
		Implications: []string{
			"PERMANENT: Homeserver engines cannot be swapped in place after first start (PostgreSQL vs RocksDB and federation signing keys are incompatible).",
			"Rust limitations (Tuwunel/Continuwuity): built-in auth only (no MAS/OIDC/SMTP/passwordless), no managed bridges/double-puppeting/Hookshot/Draupnir/Baibot, and admin via #admins room (!admin) instead of REST Admin CLI.",
			"Supported on Rust: Element X, Element Call, all web clients, Maubot, Sygnal, ntfy, plus Fetchery Bot & Music Bot (using manual tokens via 'eigenmatrix secrets set').",
			"Explicitly picking Synapse, Tuwunel, or Continuwuity still runs full hardware-tuned auto-config (e.g. picking the right Synapse worker topology for your CPU/RAM).",
		},
		DocRef:   "docs/homeserver.md",
		Settings: []string{"HOMESERVER", "SYNAPSE_TOPOLOGY", "AUTH", "ENABLE_CALLS"},
	},
	"std:review": {
		Key:     "std:review",
		Title:   "Standard Setup 4/4 — Auto-Configured Stack Review",
		Summary: "Review the measured hardware, recommended engine/topology, and plain-English reasons before launching. Press [e] to switch engine and re-run auto-config, or [a] to fine-tune every detail in Advanced Setup.",
		Options: []string{
			"[Enter] Save & Launch: writes config.env and starts your stack with 'eigenmatrix up'.",
			"[e] Switch Engine: cycle Auto / Synapse / Tuwunel / Continuwuity and immediately recompute the hardware-tuned auto-config.",
			"[a] Customize in Advanced Setup: opens the full 9-step wizard with all your answers pre-filled.",
		},
		Implications: []string{
			"Once 'eigenmatrix up' completes, MATRIX_SERVER_NAME and HOMESERVER are permanently locked for this data directory.",
			"You can add bridges, bots, extra web clients, or adjust proxy settings anytime later in Control Center.",
		},
		DocRef:   "docs/setup.md",
		Settings: []string{"HOMESERVER", "SYNAPSE_TOPOLOGY", "PROXY_MODE", "MATRIX_SERVER_NAME", "DATA_DIR"},
	},
	"homeserver:engine": {
		Key:     "homeserver:engine",
		Title:   "Homeserver Engine (Synapse vs Tuwunel vs Continuwuity)",
		Summary: "Selects which Matrix homeserver software powers your server. Choose carefully before your first start — engines cannot be swapped in place later.",
		Options: []string{
			"synapse (Default — Python + PostgreSQL): Reference Matrix server. Required for MAS OIDC, managed bridges, Hookshot webhooks, Draupnir/Baibot, multi-worker scaling, and REST admin CLI (~300-800+ MB RAM).",
			"tuwunel (Rust + RocksDB): Active conduwuit successor (~80-150 MB RAM). Native Element X Simplified Sliding Sync & Element Call; skips PostgreSQL unless Maubot is enabled. Administered via #admins room.",
			"continuwuity (Rust + RocksDB): Active conduwuit continuation (~80-150 MB RAM). Same lightweight single-process Rust/RocksDB footprint and #admins workflow as Tuwunel.",
		},
		Implications: []string{
			"PERMANENT: Locked by DATA_DIR/.eigenmatrix-homeserver after first 'up'. Switching later requires a clean rebuild.",
			"Synapse-only features: AUTH=mas, OIDC_ISSUER, PASSWORDS=false, SMTP/email, managed bridges (BRIDGES), double-puppeting, Hookshot webhooks, Draupnir, Baibot, worker topologies, and REST Admin CLI.",
			"Works on Rust (Tuwunel/Continuwuity): Element X, Element Call, web clients, Maubot, Sygnal, ntfy, plus Fetchery Bot & Music Bot with manual 'eigenmatrix secrets set' tokens.",
			"Dendrite is intentionally omitted because it is maintenance-only and lacks Element X and Element Call support.",
		},
		DocRef:   "docs/homeserver.md",
		Settings: []string{"HOMESERVER", "TUWUNEL_IMAGE", "CONTINUWUITY_IMAGE"},
	},
	// ---- Setup Steps ----
	"step:identity": {
		Key:     "step:identity",
		Title:   "Engine, Identity & Public URLs",
		Summary: "Picks your Matrix homeserver engine (Synapse, Tuwunel, or Continuwuity), the domain in user IDs (@alice:example.com), and public hostnames.",
		Options: []string{
			"Homeserver Engine: synapse (Python/PostgreSQL + MAS + workers), tuwunel (Rust/RocksDB), or continuwuity (Rust/RocksDB).",
			"Delegated domain: user IDs on example.com while the homeserver answers at matrix.example.com (keep ENABLE_WELLKNOWN=true).",
			"Element Web: keep ENABLE_ELEMENT=true for a built-in browser client at ELEMENT_HOST.",
		},
		Implications: []string{
			"PERMANENT: Both HOMESERVER and MATRIX_SERVER_NAME are locked after the first start without wiping the server.",
			"DNS records for MATRIX_HOMESERVER_HOST (and ELEMENT_HOST if enabled) must point to your reverse proxy.",
			"Delegated servers need https://MATRIX_SERVER_NAME/.well-known/matrix/server and /client served with CORS headers.",
		},
		DocRef:   "docs/homeserver.md",
		Settings: []string{"HOMESERVER", "MATRIX_SERVER_NAME", "MATRIX_HOMESERVER_HOST", "ENABLE_ELEMENT", "ELEMENT_HOST", "ENABLE_WELLKNOWN"},
	},
	"step:storage": {
		Key:     "step:storage",
		Title:   "Storage, Backups & Runtime User",
		Summary: "Chooses durable disk locations and the unprivileged UID/GID that all containers run as from PID 1 (including mautrix bridges).",
		Options: []string{
			"DATA_DIR: holds database (PostgreSQL or RocksDB), generated configs, and default media/secrets (must survive reboot).",
			"RUN_UID / RUN_GID: unprivileged user ID containers run as (must not be 0; Unraid uses 99:100 nobody:users; Linux defaults to 991:991 or your user).",
			"MEDIA_DIR & BACKUP_DIR: optional separate media disk and target directory for eigenmatrix backup archives.",
		},
		Implications: []string{
			"All containers run non-root from PID 1 with read_only: true, cap_drop: ALL, and pids_limit bounds.",
			"Never place DATA_DIR on tmpfs or RAM-backed paths; doctor and preflight fail on volatile storage.",
			"Store your age private key offline in a password manager; encrypted backups cannot be restored without it.",
		},
		DocRef:   "docs/storage.md",
		Settings: []string{"DATA_DIR", "MEDIA_DIR", "BACKUP_DIR", "BACKUP_ENCRYPT_TO", "BACKUP_KEEP", "RUN_UID", "RUN_GID"},
	},
	"step:proxy": {
		Key:     "step:proxy",
		Title:   "Reverse Proxy Layout (Built-In Traefik v3 or External)",
		Summary: "Choose built-in Traefik v3 with automatic Let's Encrypt HTTPS, or connect an existing reverse proxy (NPM, Caddy, nginx, external Traefik) with copy-paste Proxy Recipes ([r]).",
		Options: []string{
			"Bundled Traefik v3 (PROXY_MODE=bundled): built-in non-root Traefik v3 with zero docker.sock and automatic Let's Encrypt via HTTP-01, TLS-ALPN-01, or 100+ Lego DNS-01 providers (Cloudflare, DuckDNS, Route53, etc.).",
			"Shared Docker network (PROXY_NETWORK): external containerized proxy (e.g. Nginx Proxy Manager) reaches edge by name; press [r] for exact NPM/Caddy/nginx/Traefik recipes.",
			"Localhost ports (127.0.0.1): simplest when an external proxy runs directly on the same host.",
			"Remote proxy over internal HTTPS (PROXY_TLS=true): binds BIND_ADDRESS on LAN with a stack-managed TLS certificate.",
		},
		Implications: []string{
			"With PROXY_MODE=bundled on Unraid, use custom ports (e.g. 18080/18443 + router port-forward) or DNS-01 so Traefik never collides with Unraid's WebGUI.",
			"For DNS-01, store provider credentials in secrets via 'eigenmatrix secrets set PROXY_ACME_DNS_ENV' (never plaintext in config.env).",
			"With an external proxy, press [r] right here to view or export your populated NPM, Caddy, nginx, or Traefik recipe.",
		},
		DocRef:   "docs/reverse-proxy.md",
		Settings: []string{"PROXY_MODE", "PROXY_ACME_EMAIL", "PROXY_ACME_CHALLENGE", "PROXY_ACME_DNS_PROVIDER", "PROXY_HTTP_PORT", "PROXY_HTTPS_PORT", "BIND_ADDRESS", "SYNAPSE_PORT", "ELEMENT_PORT", "WELLKNOWN_PORT", "PROXY_NETWORK", "PROXY_CONTAINER", "PROXY_TLS", "PROXY_TLS_NAMES"},
	},
	"step:auth": {
		Key:     "step:auth",
		Title:   "Authentication & Federation",
		Summary: "Configures how users sign in, whether invite codes are enabled, and whether rooms federate with other Matrix servers.",
		Options: []string{
			"Synapse local passwords (AUTH=synapse): simplest setup with local accounts managed via 'eigenmatrix user add'.",
			"Synapse + OIDC (AUTH=synapse + OIDC_ISSUER): delegate sign-in to an external SSO provider (Authentik, Keycloak, Authelia).",
			"Matrix Authentication Service (AUTH=mas): next-generation OAuth2/OIDC auth service required for newer Matrix spec flows.",
		},
		Implications: []string{
			"Switching between AUTH=synapse and AUTH=mas later requires running 'eigenmatrix mas migrate' (or 'mas revert').",
			"Keep OIDC_CLIENT_SECRET in the secrets folder via 'eigenmatrix secrets set OIDC_CLIENT_SECRET', never in config.env.",
			"REGISTRATION=closed prevents public sign-ups; use 'invite' only if you hand out invite codes.",
		},
		DocRef:   "docs/authentication.md",
		Settings: []string{"AUTH", "MAS_HOST", "OIDC_ISSUER", "OIDC_CLIENT_ID", "OIDC_CLIENT_SECRET", "PASSWORDS", "REGISTRATION", "ENABLE_FEDERATION"},
	},
	"step:calls": {
		Key:     "step:calls",
		Title:   "Calls, TURN Relay & Webhooks",
		Summary: "Optional real-time voice/video calling (LiveKit MatrixRTC and coturn) and incoming HTTP webhooks (matrix-hookshot).",
		Options: []string{
			"ENABLE_CALLS: runs LiveKit + lk-jwt-service for Element X and modern MatrixRTC group calls.",
			"ENABLE_COTURN: runs a bundled TURN relay for classic 1:1 WebRTC calls behind strict NATs.",
			"ENABLE_WEBHOOKS: runs matrix-hookshot to post incoming HTTP webhooks into Matrix rooms.",
		},
		Implications: []string{
			"ENABLE_CALLS requires forwarding CALLS_TCP_PORT (7881/tcp) and CALLS_UDP_PORT (7882/udp) on your router.",
			"COTURN_HOST DNS must point directly at your server IP (DNS-only, never behind a CDN proxy) and open COTURN_PORT + COTURN_RELAY_PORTS.",
			"matrix-hookshot webhooks only post into unencrypted rooms.",
		},
		DocRef:   "docs/calls.md",
		Settings: []string{"ENABLE_CALLS", "CALLS_HOST", "CALLS_TCP_PORT", "CALLS_UDP_PORT", "ENABLE_COTURN", "COTURN_HOST", "COTURN_PORT", "COTURN_RELAY_PORTS", "ENABLE_WEBHOOKS", "WEBHOOKS_HOST"},
	},
	"step:bridges": {
		Key:     "step:bridges",
		Title:   "Bridges Studio",
		Summary: "Enable mautrix chat bridges in integrations.env and configure per-bridge access, admins, history backfill, relay, encryption, and global defaults.",
		Options: []string{
			"Press Space on a bridge to toggle it on or off.",
			"Press Enter on a bridge to open its per-bridge configurator (users, admins, history, relay, encryption, extra settings).",
			"Press 'g' to edit global bridge defaults (BRIDGE_ADMIN, BRIDGE_ENCRYPTION, BRIDGE_DOUBLE_PUPPET).",
		},
		Implications: []string{
			"Each enabled bridge gets an isolated PostgreSQL database/role (except iMessage, which uses its own local database) and its own secrets directory.",
			"Enabling or changing a bridge registration restarts Synapse once; config-only edits restart only that bridge.",
			"After 'up', log in to each bridge by starting a DM with its bot (e.g. @whatsappbot:example.com).",
		},
		DocRef:   "docs/bridges/README.md",
		Settings: []string{"BRIDGE_ADMIN", "BRIDGE_ENCRYPTION", "BRIDGE_DOUBLE_PUPPET", "BRIDGE_DOUBLE_PUPPET_USERS", "BRIDGE_DOUBLE_PUPPET_ADMINS"},
	},
	"step:review": {
		Key:     "step:review",
		Title:   "Review, Preflight & Apply",
		Summary: "Inspect the redacted diff of config.env and integrations.env, run read-only preflight or config plan, then save or apply.",
		Options: []string{
			"Save Config Only: writes config.env (and integrations.env when needed) with mode 0600 without starting containers.",
			"Save & Run 'up': saves the configuration files and runs 'eigenmatrix up' to provision and start services.",
			"Run Preflight / Plan: runs read-only host checks or previews container create/restart/remove impact.",
		},
		Implications: []string{
			"Existing comments, LOCAL_* variables, and redacted secrets in config.env/integrations.env are preserved untouched.",
			"Secrets are never printed in the diff or stored in TUI memory.",
		},
		DocRef:   "docs/setup.md",
		Settings: []string{"MATRIX_SERVER_NAME", "DATA_DIR", "BACKUP_DIR"},
	},

	// ---- Proxy & Auth Decision Cards ----
	"proxy:localhost": {
		Key:     "proxy:localhost",
		Title:   "Reverse Proxy: Host Localhost Ports",
		Summary: "Publishes web ports on 127.0.0.1 so a reverse proxy running on the same Linux host forwards traffic over loopback.",
		Options: []string{
			"Synapse -> http://127.0.0.1:8008 (SYNAPSE_PORT)",
			"Element -> http://127.0.0.1:8080 (ELEMENT_PORT)",
			"Well-Known -> http://127.0.0.1:8081 (WELLKNOWN_PORT)",
		},
		Implications: []string{
			"Ports stay unreachable from the LAN or internet because BIND_ADDRESS=127.0.0.1.",
			"Works cleanly with host Nginx, Caddy, HAProxy, or Apache.",
		},
		DocRef:   "docs/reverse-proxy.md",
		Settings: []string{"BIND_ADDRESS", "SYNAPSE_PORT", "ELEMENT_PORT", "WELLKNOWN_PORT"},
	},
	"proxy:network": {
		Key:     "proxy:network",
		Title:   "Reverse Proxy: Shared Docker Network",
		Summary: "Connects Eigenmatrix edge containers to an existing Docker network shared with a containerized reverse proxy.",
		Options: []string{
			"Set PROXY_NETWORK to the Docker network name (e.g. proxy).",
			"Optionally set PROXY_CONTAINER to automatically attach your proxy container on 'up'.",
		},
		Implications: []string{
			"Skips publishing web ports on the host completely, reducing host port collisions.",
			"Your proxy forwards by container name on PROXY_NETWORK (e.g. http://matrix-homeserver:8008).",
		},
		DocRef:   "docs/reverse-proxy.md",
		Settings: []string{"PROXY_NETWORK", "PROXY_CONTAINER"},
	},
	"proxy:tls": {
		Key:     "proxy:tls",
		Title:   "Reverse Proxy: Remote Proxy over Internal HTTPS",
		Summary: "Publishes services on a LAN interface with stack-managed internal HTTPS certificates for a proxy on another machine.",
		Options: []string{
			"Set PROXY_TLS=true and BIND_ADDRESS to this server's LAN IPv4 address.",
			"Add extra SANs in PROXY_TLS_NAMES if the remote proxy reaches this host by hostname.",
		},
		Implications: []string{
			"Traffic between the remote reverse proxy and Eigenmatrix stays encrypted over your LAN.",
			"Trust the generated internal CA certificate on your remote reverse proxy and restrict firewall access to the proxy IP.",
		},
		DocRef:   "docs/reverse-proxy.md",
		Settings: []string{"PROXY_TLS", "BIND_ADDRESS", "PROXY_TLS_NAMES", "PROXY_TRUSTED"},
	},

	// ---- Individual Bridges (All 11) ----
	"bridge:whatsapp": {
		Key:     "bridge:whatsapp",
		Title:   "WhatsApp Bridge (mautrix-whatsapp)",
		Summary: "Bridges WhatsApp direct chats, group chats, media, reactions, and replies into Matrix rooms.",
		Options: []string{
			"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and message history backfill (none, recent, or count).",
			"Login after 'up': start a DM with @whatsappbot and send 'login qr' or 'login phone'.",
		},
		Implications: []string{
			"WhatsApp links the bridge as a Companion Device; keep your phone online periodically so WhatsApp keeps the link active.",
			"Enabling history backfill grows Synapse database and media storage during initial sync.",
		},
		DocRef:   "docs/bridges/whatsapp.md",
		Settings: []string{"BRIDGE_WHATSAPP", "BRIDGE_WHATSAPP_USERS", "BRIDGE_WHATSAPP_ADMINS", "BRIDGE_WHATSAPP_HISTORY", "BRIDGE_WHATSAPP_RELAY", "BRIDGE_WHATSAPP_ENCRYPTION"},
	},
	"bridge:signal": {
		Key:     "bridge:signal",
		Title:   "Signal Bridge (mautrix-signal)",
		Summary: "Bridges Signal 1:1 chats, groups, disappearing messages, and attachments into Matrix rooms.",
		Options: []string{
			"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
			"Login after 'up': start a DM with @signalbot and send 'login', then scan the QR code under Linked Devices.",
		},
		Implications: []string{
			"Signal treats the bridge as a Linked Device alongside your primary phone.",
			"Double puppeting makes messages sent from the Signal phone app appear as your own Matrix user.",
		},
		DocRef:   "docs/bridges/signal.md",
		Settings: []string{"BRIDGE_SIGNAL", "BRIDGE_SIGNAL_USERS", "BRIDGE_SIGNAL_ADMINS", "BRIDGE_SIGNAL_HISTORY", "BRIDGE_SIGNAL_RELAY", "BRIDGE_SIGNAL_ENCRYPTION"},
	},
	"bridge:telegram": {
		Key:     "bridge:telegram",
		Title:   "Telegram Bridge (mautrix-telegram)",
		Summary: "Bridges Telegram chats, groups, and channels into Matrix rooms using your own Telegram API app credentials.",
		Options: []string{
			"Requires BRIDGE_TELEGRAM_API_ID in integrations.env AND BRIDGE_TELEGRAM_API_HASH in SECRETS_DIR.",
			"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
		},
		Implications: []string{
			"Create an app at https://my.telegram.org/apps to obtain api_id and api_hash.",
			"Use 'eigenmatrix secrets set BRIDGE_TELEGRAM_API_HASH' (button in per-bridge editor) so the hash never touches integrations.env.",
		},
		DocRef:   "docs/bridges/telegram.md",
		Settings: []string{"BRIDGE_TELEGRAM", "BRIDGE_TELEGRAM_API_ID", "BRIDGE_TELEGRAM_API_HASH", "BRIDGE_TELEGRAM_USERS", "BRIDGE_TELEGRAM_ADMINS", "BRIDGE_TELEGRAM_HISTORY", "BRIDGE_TELEGRAM_RELAY", "BRIDGE_TELEGRAM_ENCRYPTION"},
	},
	"bridge:discord": {
		Key:     "bridge:discord",
		Title:   "Discord Bridge (mautrix-discord)",
		Summary: "Bridges Discord DMs, guilds, channels, and threads into Matrix rooms.",
		Options: []string{
			"Supports E2BE (discord framework MSC4190) and double puppeting.",
			"History accepts 'none' or a numeric count (1-10000); 'recent' is refused by Eigenmatrix.",
			"Relay mode switch is not used: Discord relays via channel webhooks configured in Discord.",
		},
		Implications: []string{
			"BRIDGE_DISCORD_RELAY=true and BRIDGE_DISCORD_HISTORY=recent are refused by 'eigenmatrix up'.",
			"Using a personal Discord user token is against Discord's Terms of Service; a bot token is the official alternative for servers you manage.",
		},
		DocRef:   "docs/bridges/discord.md",
		Settings: []string{"BRIDGE_DISCORD", "BRIDGE_DISCORD_USERS", "BRIDGE_DISCORD_ADMINS", "BRIDGE_DISCORD_HISTORY", "BRIDGE_DISCORD_ENCRYPTION"},
	},
	"bridge:slack": {
		Key:     "bridge:slack",
		Title:   "Slack Bridge (mautrix-slack)",
		Summary: "Bridges Slack workspaces, channels, threads, and direct messages into Matrix rooms.",
		Options: []string{
			"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
			"Login after 'up': send 'login token <token> <cookie>' or 'login app' to @slackbot.",
		},
		Implications: []string{
			"Workspace policies may restrict third-party apps or session cookies.",
		},
		DocRef:   "docs/bridges/slack.md",
		Settings: []string{"BRIDGE_SLACK", "BRIDGE_SLACK_USERS", "BRIDGE_SLACK_ADMINS", "BRIDGE_SLACK_HISTORY", "BRIDGE_SLACK_RELAY", "BRIDGE_SLACK_ENCRYPTION"},
	},
	"bridge:gmessages": {
		Key:     "bridge:gmessages",
		Title:   "Google Messages Bridge (mautrix-gmessages)",
		Summary: "Bridges SMS and RCS conversations via Google Messages pairing on an Android phone.",
		Options: []string{
			"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
			"Login after 'up': send 'login google' to @gmessagesbot and pair via browser request + phone tap.",
		},
		Implications: []string{
			"Requires the Android phone to remain online with Google Messages active for SMS/RCS delivery.",
		},
		DocRef:   "docs/bridges/gmessages.md",
		Settings: []string{"BRIDGE_GMESSAGES", "BRIDGE_GMESSAGES_USERS", "BRIDGE_GMESSAGES_ADMINS", "BRIDGE_GMESSAGES_HISTORY", "BRIDGE_GMESSAGES_RELAY", "BRIDGE_GMESSAGES_ENCRYPTION"},
	},
	"bridge:meta": {
		Key:     "bridge:meta",
		Title:   "Facebook Messenger Bridge (mautrix-meta)",
		Summary: "Bridges Facebook Messenger chats and groups into Matrix rooms (Instagram uses a separate bridge).",
		Options: []string{
			"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
			"Login after 'up': send 'login facebook' or 'login messenger' to @metabot.",
		},
		Implications: []string{
			"Uses browser session cookies; account checkpoints or automated security prompts may require re-login.",
		},
		DocRef:   "docs/bridges/meta.md",
		Settings: []string{"BRIDGE_META", "BRIDGE_META_USERS", "BRIDGE_META_ADMINS", "BRIDGE_META_HISTORY", "BRIDGE_META_RELAY", "BRIDGE_META_ENCRYPTION"},
	},
	"bridge:twitter": {
		Key:     "bridge:twitter",
		Title:   "Twitter / X Bridge (mautrix-twitter)",
		Summary: "Bridges Twitter / X direct messages into Matrix rooms using browser cookies.",
		Options: []string{
			"Supports double puppeting, relay mode, and history backfill.",
			"End-to-bridge encryption is NOT implemented upstream; encryption stays 'off'.",
		},
		Implications: []string{
			"Setting BRIDGE_TWITTER_ENCRYPTION=on or required is refused by Eigenmatrix.",
			"If global BRIDGE_ENCRYPTION is 'on' or 'required', set BRIDGE_TWITTER_ENCRYPTION=off explicitly.",
		},
		DocRef:   "docs/bridges/twitter.md",
		Settings: []string{"BRIDGE_TWITTER", "BRIDGE_TWITTER_USERS", "BRIDGE_TWITTER_ADMINS", "BRIDGE_TWITTER_HISTORY", "BRIDGE_TWITTER_RELAY", "BRIDGE_TWITTER_ENCRYPTION"},
	},
	"bridge:bluesky": {
		Key:     "bridge:bluesky",
		Title:   "Bluesky Bridge (mautrix-bluesky)",
		Summary: "Bridges Bluesky direct messages into Matrix rooms.",
		Options: []string{
			"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
			"Login after 'up': send 'login' to @blueskybot with your server, handle, and app password.",
		},
		Implications: []string{
			"Create a dedicated Bluesky App Password with Direct Messages access rather than using your main account password.",
		},
		DocRef:   "docs/bridges/bluesky.md",
		Settings: []string{"BRIDGE_BLUESKY", "BRIDGE_BLUESKY_USERS", "BRIDGE_BLUESKY_ADMINS", "BRIDGE_BLUESKY_HISTORY", "BRIDGE_BLUESKY_RELAY", "BRIDGE_BLUESKY_ENCRYPTION"},
	},
	"bridge:linkedin": {
		Key:     "bridge:linkedin",
		Title:   "LinkedIn Bridge (mautrix-linkedin)",
		Summary: "Bridges LinkedIn messages into Matrix rooms using browser session cookies.",
		Options: []string{
			"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
			"Login after 'up': send 'login cookies' to @linkedinbot.",
		},
		Implications: []string{
			"Session cookies expire periodically and must be refreshed via the bot.",
		},
		DocRef:   "docs/bridges/linkedin.md",
		Settings: []string{"BRIDGE_LINKEDIN", "BRIDGE_LINKEDIN_USERS", "BRIDGE_LINKEDIN_ADMINS", "BRIDGE_LINKEDIN_HISTORY", "BRIDGE_LINKEDIN_RELAY", "BRIDGE_LINKEDIN_ENCRYPTION"},
	},
	"bridge:imessage": {
		Key:     "bridge:imessage",
		Title:   "iMessage Bridge (BlueBubbles on Mac)",
		Summary: "Single-user iMessage bridge connecting this server to BlueBubbles Server running on a Mac.",
		Options: []string{
			"Required settings: BRIDGE_IMESSAGE_USER, BRIDGE_IMESSAGE_BLUEBUBBLES_URL, and BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD (best kept in SECRETS_DIR).",
			"History backfill defaults to 'recent' (100 messages); can be set to 'none' or a number.",
		},
		Implications: []string{
			"No MSC4190 encryption (incompatible with AUTH=mas), no relay mode, no double puppeting, and no users/admins list.",
			"BRIDGE_IMESSAGE_BLUEBUBBLES_URL must be reachable from inside Docker (use the Mac's LAN IP/hostname, never localhost).",
			"Keep BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD in the secrets folder via 'eigenmatrix secrets set BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD'.",
		},
		DocRef:   "docs/bridges/imessage.md",
		Settings: []string{"BRIDGE_IMESSAGE", "BRIDGE_IMESSAGE_USER", "BRIDGE_IMESSAGE_BLUEBUBBLES_URL", "BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD", "BRIDGE_IMESSAGE_HISTORY", "BRIDGE_IMESSAGE_ENCRYPTION"},
	},

	// ---- Bridge Knobs ----
	"bridge_knob:users": {
		Key:     "bridge_knob:users",
		Title:   "Bridge Access Control (USERS)",
		Summary: "Controls which Matrix accounts may talk to this bridge bot and log in to the remote network.",
		Options: []string{
			"all (default): every local account on MATRIX_SERVER_NAME.",
			"Explicit list: space- or comma-separated Matrix IDs (@alice:example.com) and server patterns (*:example.com).",
		},
		Implications: []string{
			"Bare '*' and bare domains without '*:' are refused for safety.",
			"Removing a user does not log them out remotely; run 'eigenmatrix user offboard <user>' first.",
		},
		DocRef:   "docs/bridges/README.md#who-may-use-a-bridge",
		Settings: []string{"BRIDGE_WHATSAPP_USERS", "BRIDGE_SIGNAL_USERS"},
	},
	"bridge_knob:admins": {
		Key:     "bridge_knob:admins",
		Title:   "Bridge Administrators (ADMINS)",
		Summary: "Grants bridge admin commands (such as toggling relay mode in a room) to specific Matrix accounts.",
		Options: []string{
			"Empty (default): inherits global BRIDGE_ADMIN.",
			"Matrix IDs (@alice:example.com), server patterns (*:example.com), or 'none' to override BRIDGE_ADMIN.",
		},
		Implications: []string{
			"Bridge admins can run administrative bot commands on that bridge only (not Synapse server admin APIs).",
		},
		DocRef:   "docs/bridges/README.md#who-may-use-a-bridge",
		Settings: []string{"BRIDGE_ADMIN", "BRIDGE_WHATSAPP_ADMINS"},
	},
	"bridge_knob:history": {
		Key:     "bridge_knob:history",
		Title:   "Message History Backfill (HISTORY)",
		Summary: "Imports past messages into newly created bridged Matrix rooms when a chat is bridged for the first time.",
		Options: []string{
			"none: do not import old messages (smallest database and fastest initial sync).",
			"recent: use the bridge image's built-in initial limit (typically 50-100 messages; not supported on Discord).",
			"Number (1-10000): import up to that many messages per newly bridged chat.",
		},
		Implications: []string{
			"Set this BEFORE logging in to the bridge: backfill only populates newly created empty rooms.",
			"Imported messages and attachments increase Synapse database size and MEDIA_DIR usage.",
		},
		DocRef:   "docs/bridges/README.md#message-history",
		Settings: []string{"BRIDGE_WHATSAPP_HISTORY", "BRIDGE_DISCORD_HISTORY", "BRIDGE_IMESSAGE_HISTORY"},
	},
	"bridge_knob:relay": {
		Key:     "bridge_knob:relay",
		Title:   "Bridge Relay Mode (RELAY)",
		Summary: "Allows a bridge admin to share a bridged room with Matrix users who do not have a login on the remote network.",
		Options: []string{
			"false (default): relay mode is disabled and cannot be enabled by anyone.",
			"true: a bridge admin may run 'set-relay' in a room so unauthenticated Matrix users' messages are relayed prefixed with their name.",
		},
		Implications: []string{
			"The remote network sees all relayed messages as coming from the relaying person's account.",
			"Not offered on Discord (uses Discord webhooks) or iMessage (refused by Eigenmatrix).",
		},
		DocRef:   "docs/bridges/README.md#relay-mode",
		Settings: []string{"BRIDGE_WHATSAPP_RELAY", "BRIDGE_SIGNAL_RELAY"},
	},
	"bridge_knob:encryption": {
		Key:     "bridge_knob:encryption",
		Title:   "End-to-Bridge Encryption (MSC4190)",
		Summary: "Encrypts bridged Matrix rooms between your Matrix client and the bridge container using MSC4190.",
		Options: []string{
			"off: bridged rooms remain unencrypted on the Matrix side.",
			"on: bridge supports encrypted rooms and enables encryption by default on new portals.",
			"required: bridge refuses unencrypted rooms and requires E2EE on every bridged room.",
		},
		Implications: []string{
			"Requires Synapse 1.141+ and works cleanly with both AUTH=synapse and AUTH=mas.",
			"Not supported on iMessage (no MSC4190) or Twitter (not implemented upstream); set those to 'off'.",
			"Turning encryption off later requires 'eigenmatrix up --confirm-encryption-off <bridge>' because existing encrypted rooms stop bridging.",
		},
		DocRef:   "docs/bridges/README.md#encryption",
		Settings: []string{"BRIDGE_ENCRYPTION", "BRIDGE_WHATSAPP_ENCRYPTION", "BRIDGE_DISCORD_ENCRYPTION"},
	},
	"bridge_knob:double_puppet": {
		Key:     "bridge_knob:double_puppet",
		Title:   "Double Puppeting",
		Summary: "Lets bridges act as your real Matrix account so messages you send from native phone/desktop apps appear as you instead of a ghost user.",
		Options: []string{
			"BRIDGE_DOUBLE_PUPPET=true enables the shared double-puppeting appservice registration.",
			"BRIDGE_DOUBLE_PUPPET_USERS lists exact local Matrix user IDs allowed (e.g. @alice:example.com).",
			"BRIDGE_DOUBLE_PUPPET_ADMINS=true is required if any listed account is a Synapse server admin.",
		},
		Implications: []string{
			"SECURITY TRADE-OFF: every bridge that supports double puppeting receives a token that can act as any listed user across all rooms.",
			"List only local accounts that explicitly want it; never include eigenmatrix's internal admin account.",
			"iMessage does not participate in shared double puppeting.",
		},
		DocRef:   "docs/bridges/README.md#double-puppeting",
		Settings: []string{"BRIDGE_DOUBLE_PUPPET", "BRIDGE_DOUBLE_PUPPET_USERS", "BRIDGE_DOUBLE_PUPPET_ADMINS"},
	},
	"bridge_knob:globals": {
		Key:     "bridge_knob:globals",
		Title:   "Global Bridge Defaults",
		Summary: "Shared defaults inherited by bridges that do not set their own per-bridge override.",
		Options: []string{
			"BRIDGE_ADMIN: default bridge admins inherited when BRIDGE_<NAME>_ADMINS is unset.",
			"BRIDGE_ENCRYPTION: default encryption mode (off, on, or required) inherited when per-bridge encryption is unset.",
			"BRIDGE_DOUBLE_PUPPET / BRIDGE_DOUBLE_PUPPET_USERS / BRIDGE_DOUBLE_PUPPET_ADMINS: shared double-puppeting policy.",
		},
		Implications: []string{
			"If BRIDGE_ENCRYPTION is 'on' or 'required' while iMessage or Twitter is enabled, explicitly set BRIDGE_IMESSAGE_ENCRYPTION=off / BRIDGE_TWITTER_ENCRYPTION=off.",
		},
		DocRef:   "docs/bridges/README.md#settings",
		Settings: []string{"BRIDGE_ADMIN", "BRIDGE_ENCRYPTION", "BRIDGE_DOUBLE_PUPPET", "BRIDGE_DOUBLE_PUPPET_USERS", "BRIDGE_DOUBLE_PUPPET_ADMINS"},
	},

	// ---- Key Individual Settings ----
	"MATRIX_SERVER_NAME": {
		Key:     "MATRIX_SERVER_NAME",
		Title:   "MATRIX_SERVER_NAME",
		Summary: "The public domain name that appears after the colon in every user ID (@user:example.com) and room alias.",
		Implications: []string{
			"PERMANENT: Synapse embeds this name into every user ID, room ID, and signing key. Changing it requires starting over.",
			"Must be a real domain you control (example.com is rejected unless ALLOW_EXAMPLE_DOMAIN=true for testing).",
		},
		DocRef:   "docs/setup.md",
		Settings: []string{"MATRIX_SERVER_NAME"},
	},
	"MATRIX_HOMESERVER_HOST": {
		Key:     "MATRIX_HOMESERVER_HOST",
		Title:   "MATRIX_HOMESERVER_HOST",
		Summary: "The public HTTPS hostname where clients and federated servers reach Synapse (for example matrix.example.com).",
		Implications: []string{
			"Can equal MATRIX_SERVER_NAME or be a subdomain when /.well-known/matrix/server delegates to it.",
			"Requires an A/AAAA DNS record and HTTPS reverse proxy route.",
		},
		DocRef:   "docs/reverse-proxy.md",
		Settings: []string{"MATRIX_HOMESERVER_HOST"},
	},
	"BACKUP_ENCRYPT_TO": {
		Key:     "BACKUP_ENCRYPT_TO",
		Title:   "BACKUP_ENCRYPT_TO",
		Summary: "Space-separated age public key(s) (age1...) or path to a recipients file for encrypting backup archives.",
		Options: []string{
			"Empty: backups are stored as unencrypted .tar.gz archives (protect BACKUP_DIR carefully).",
			"age1... key: backups are encrypted as .tar.gz.age so off-site copies stay private.",
		},
		Implications: []string{
			"Create a key interactively with 'eigenmatrix backup-key create' (TTY handoff available in the Backups tab).",
			"Store the private key offline; losing it makes encrypted archives unrecoverable.",
		},
		DocRef:   "docs/backups.md",
		Settings: []string{"BACKUP_ENCRYPT_TO", "BACKUP_IDENTITY"},
	},
	"AUTH": {
		Key:     "AUTH",
		Title:   "AUTH (Sign-in Backend)",
		Summary: "Selects whether Synapse handles logins directly (synapse) or delegates OAuth2/OIDC authentication to Matrix Authentication Service (mas).",
		Options: []string{
			"synapse: built-in password login, plus optional direct OIDC via OIDC_ISSUER.",
			"mas: runs Matrix Authentication Service at MAS_HOST for modern Matrix OAuth2/OIDC sign-in and Element X compatibility.",
		},
		Implications: []string{
			"AUTH=mas requires setting MAS_HOST and routing it through your reverse proxy.",
			"Changing AUTH on an already-initialized server requires 'eigenmatrix mas migrate' or 'eigenmatrix mas revert'.",
		},
		DocRef:   "docs/authentication.md",
		Settings: []string{"AUTH", "MAS_HOST", "OIDC_ISSUER"},
	},
	"UPDATE_CHANNEL": {
		Key:     "UPDATE_CHANNEL",
		Title:   "UPDATE_CHANNEL",
		Summary: "Chooses where 'eigenmatrix update' and 'update --check' obtain target component versions.",
		Options: []string{
			"release (default): updates to tested versions pinned in components.lock (offline check, predictable upgrades).",
			"latest: queries upstream container registries for the newest tags.",
		},
		Implications: []string{
			"Per-component *_VERSION or *_IMAGE pins always override UPDATE_CHANNEL.",
		},
		DocRef:   "docs/updating.md",
		Settings: []string{"UPDATE_CHANNEL"},
	},
}

// Lookup returns a guide Entry by topic key or setting name.
func Lookup(key string) (Entry, bool) {
	e, ok := entries[key]
	return e, ok
}

// All returns every registered guide entry (used by static verification tests).
func All() []Entry {
	out := make([]Entry, 0, len(entries))
	for _, e := range entries {
		out = append(out, e)
	}
	return out
}

// ForSetting returns a rich guide entry for any setting from SETTINGS_TABLE,
// enriching with curated notes when available and falling back cleanly to schema metadata.
func ForSetting(meta cli.SettingMeta) Entry {
	if e, ok := entries[meta.Name]; ok {
		return e
	}
	// Check bridge-specific knobs by suffix
	if strings.HasPrefix(meta.Name, "BRIDGE_") {
		switch {
		case strings.HasSuffix(meta.Name, "_USERS"):
			e := entries["bridge_knob:users"]
			e.Title = meta.Name
			e.Summary = meta.Description
			e.Settings = []string{meta.Name}
			return e
		case strings.HasSuffix(meta.Name, "_ADMINS"):
			e := entries["bridge_knob:admins"]
			e.Title = meta.Name
			e.Summary = meta.Description
			e.Settings = []string{meta.Name}
			return e
		case strings.HasSuffix(meta.Name, "_HISTORY"):
			e := entries["bridge_knob:history"]
			e.Title = meta.Name
			e.Summary = meta.Description
			e.Settings = []string{meta.Name}
			return e
		case strings.HasSuffix(meta.Name, "_RELAY"):
			e := entries["bridge_knob:relay"]
			e.Title = meta.Name
			e.Summary = meta.Description
			e.Settings = []string{meta.Name}
			return e
		case strings.HasSuffix(meta.Name, "_ENCRYPTION"):
			e := entries["bridge_knob:encryption"]
			e.Title = meta.Name
			e.Summary = meta.Description
			e.Settings = []string{meta.Name}
			return e
		}
	}

	def := meta.Default
	if def == "" {
		def = "(none)"
	}
	fileDesc := meta.File
	switch meta.File {
	case "server":
		fileDesc = "config.env"
	case "integrations":
		fileDesc = "integrations.env"
	case "either":
		fileDesc = "config.env or integrations.env"
	case "-":
		fileDesc = "SECRETS_DIR (refused in .env files)"
	}
	implications := []string{
		fmt.Sprintf("File: %s", fileDesc),
		fmt.Sprintf("Value kind: %s   Default: %s   Tier: %s", nonEmpty(meta.Kind, "-"), def, meta.Use),
	}
	if meta.Kind == "secret" || meta.Use == "secret" {
		implications = append(implications, "Keep secret values in SECRETS_DIR via 'eigenmatrix secrets set "+meta.Name+"' rather than inline in .env files.")
	}
	return Entry{
		Key:          meta.Name,
		Title:        meta.Name,
		Summary:      meta.Description,
		Implications: implications,
		DocRef:       "docs/reference.md",
		Settings:     []string{meta.Name},
	}
}

func nonEmpty(s, fallback string) string {
	if s == "" {
		return fallback
	}
	return s
}
