package guides

import (
	"strings"

	"eigenmatrix/tui/internal/cli"
)

func init() {
	extra := map[string]Entry{
		// ---- New Wizard Steps ----
		"step:clients": {
			Key:     "step:clients",
			Title:   "Web Clients Studio (8 Clients)",
			Summary: "Run one or multiple Matrix web clients simultaneously on distinct subdomains behind your reverse proxy.",
			Options: []string{
				"Press Space to toggle any of the 8 web clients (Element, Hydrogen, Cinny, Sable, SchildiChat Web, FluffyChat Web, Commet, WizardChat).",
				"Press Enter on a client to customize its public subdomain (*_HOST) and local port (*_PORT).",
				"Live collision detection warns immediately if two enabled services claim the same hostname.",
			},
			Implications: []string{
				"Each enabled web client needs its own DNS record and HTTPS reverse-proxy route.",
				"Commet Web is served from a pinned static release bundle via Nginx; the other 7 run dedicated read-only containers.",
				"All enabled clients are automatically configured to default to MATRIX_HOMESERVER_HOST and MATRIX_SERVER_NAME.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_ELEMENT", "ELEMENT_HOST", "ENABLE_HYDROGEN", "HYDROGEN_HOST", "ENABLE_CINNY", "CINNY_HOST", "ENABLE_SABLE", "SABLE_HOST", "ENABLE_SCHILDICHAT", "SCHILDICHAT_HOST", "ENABLE_FLUFFYCHAT", "FLUFFYCHAT_HOST", "ENABLE_COMMET", "COMMET_HOST", "ENABLE_WIZARDCHAT", "WIZARDCHAT_HOST"},
		},
		"step:ecosystem": {
			Key:     "step:ecosystem",
			Title:   "Bots, Push, AI & Scaling Topologies",
			Summary: "Enable optional Matrix ecosystem services (Draupnir moderation, Sygnal/ntfy push, Maubot+Forgejo, Baibot AI, Fetchery Media Bot, Matrix Music Bot) and single-host Synapse worker scaling with managed Valkey or external Redis.",
			Options: []string{
				"Draupnir, Sygnal, ntfy, Maubot + Forgejo, and Baibot AI for moderation, push, plugins, and AI chat.",
				"Fetchery Media Bot: request and approve media via Fetchery with optional Docker network sharing.",
				"Matrix Music Bot: network-isolated voice bot for Element Call rooms (requires ENABLE_CALLS=true).",
				"Synapse Topologies: choose from 9 workload presets or custom per-role workers with automatic Valkey or external Redis.",
			},
			Implications: []string{
				"Multi-worker topologies automatically provision a Redis replication bus (managed Valkey by default, or external Redis/Valkey).",
				"Keep API keys, bot tokens, and Redis passwords in SECRETS_DIR via 'eigenmatrix secrets set', never in .env files.",
				"Matrix Music Bot requires Element Call / LiveKit (ENABLE_CALLS=true in Step 6).",
			},
			DocRef:   "docs/ecosystem.md",
			Settings: []string{"ENABLE_DRAUPNIR", "ENABLE_SYGNAL", "ENABLE_NTFY", "ENABLE_MAUBOT", "ENABLE_FORGEJO_BOT", "ENABLE_AI_BOT", "ENABLE_FETCHERY_BOT", "ENABLE_MUSIC_BOT", "SYNAPSE_TOPOLOGY", "REDIS_MODE"},
		},

		// ---- All 8 Web Clients ----
		"client:element": {
			Key:     "client:element",
			Title:   "Element Web",
			Summary: "Flagship, feature-complete Matrix web client with threads, Spaces, E2EE cross-signing, and MatrixRTC calls.",
			Options: []string{
				"Default host: element.<MATRIX_SERVER_NAME>   Default port: 8080 (ELEMENT_PORT).",
				"Manage live with 'eigenmatrix client enable|install|update|rollback element'.",
			},
			Implications: []string{
				"Recommended default client for full Matrix spec coverage and Element Call integration.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_ELEMENT", "ELEMENT_HOST", "ELEMENT_PORT"},
		},
		"client:hydrogen": {
			Key:     "client:hydrogen",
			Title:   "Hydrogen Web",
			Summary: "Ultra-lightweight, mobile-friendly progressive Matrix web client designed for low bandwidth and older devices.",
			Options: []string{
				"Default host: hydrogen.<MATRIX_SERVER_NAME>   Default port: 8091 (HYDROGEN_PORT).",
			},
			Implications: []string{
				"Must use a unique subdomain not shared by Element, Synapse, or other services.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_HYDROGEN", "HYDROGEN_HOST", "HYDROGEN_PORT"},
		},
		"client:cinny": {
			Key:     "client:cinny",
			Title:   "Cinny Web",
			Summary: "Fast, clean modern Matrix web client with a focused layout and keyboard-friendly room navigation.",
			Options: []string{
				"Default host: cinny.<MATRIX_SERVER_NAME>   Default port: 8092 (CINNY_PORT).",
			},
			Implications: []string{
				"Must use a unique subdomain and HTTPS reverse-proxy route.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_CINNY", "CINNY_HOST", "CINNY_PORT"},
		},
		"client:sable": {
			Key:     "client:sable",
			Title:   "Sable Web",
			Summary: "Discord-inspired Matrix web client focused on Spaces, channels, and community servers.",
			Options: []string{
				"Default host: sable.<MATRIX_SERVER_NAME>   Default port: 8093 (SABLE_PORT).",
			},
			Implications: []string{
				"Must use a unique subdomain and HTTPS reverse-proxy route.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_SABLE", "SABLE_HOST", "SABLE_PORT"},
		},
		"client:schildichat": {
			Key:     "client:schildichat",
			Title:   "SchildiChat Web",
			Summary: "Element Web fork featuring a unified chat list, message bubbles, and classic messenger ergonomics.",
			Options: []string{
				"Default host: schildichat.<MATRIX_SERVER_NAME>   Default port: 8094 (SCHILDICHAT_PORT).",
			},
			Implications: []string{
				"Must use a unique subdomain and HTTPS reverse-proxy route.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_SCHILDICHAT", "SCHILDICHAT_HOST", "SCHILDICHAT_PORT"},
		},
		"client:fluffychat": {
			Key:     "client:fluffychat",
			Title:   "FluffyChat Web",
			Summary: "Friendly Flutter-based Matrix web client with approachable onboarding and emoji reactions.",
			Options: []string{
				"Default host: fluffychat.<MATRIX_SERVER_NAME>   Default port: 8095 (FLUFFYCHAT_PORT).",
			},
			Implications: []string{
				"Must use a unique subdomain and HTTPS reverse-proxy route.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_FLUFFYCHAT", "FLUFFYCHAT_HOST", "FLUFFYCHAT_PORT"},
		},
		"client:commet": {
			Key:     "client:commet",
			Title:   "Commet Web",
			Summary: "Minimalist Matrix web client served from a verified static release bundle via Nginx.",
			Options: []string{
				"Default host: commet.<MATRIX_SERVER_NAME>   Default port: 8096 (COMMET_PORT).",
				"Pin or change bundle version with COMMET_VERSION.",
			},
			Implications: []string{
				"Bundle assets are verified by SHA-256 checksum on install/update and served read-only.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_COMMET", "COMMET_HOST", "COMMET_PORT", "COMMET_VERSION"},
		},
		"client:wizardchat": {
			Key:     "client:wizardchat",
			Title:   "WizardChat Web",
			Summary: "Alternative modern Matrix web client running on its own dedicated subdomain.",
			Options: []string{
				"Default host: wizardchat.<MATRIX_SERVER_NAME>   Default port: 8097 (WIZARDCHAT_PORT).",
			},
			Implications: []string{
				"Must use a unique subdomain and HTTPS reverse-proxy route.",
			},
			DocRef:   "docs/clients.md",
			Settings: []string{"ENABLE_WIZARDCHAT", "WIZARDCHAT_HOST", "WIZARDCHAT_PORT"},
		},

		// ---- 4 New Bridges ----
		"bridge:gvoice": {
			Key:     "bridge:gvoice",
			Title:   "Google Voice Bridge (mautrix-gvoice)",
			Summary: "Bridges Google Voice SMS/MMS threads into Matrix rooms using Google account session cookies.",
			Options: []string{
				"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
				"Login after 'up': start a DM with @gvoicebot and follow the cookie login instructions.",
			},
			Implications: []string{
				"Gets its own isolated PostgreSQL database and secrets directory.",
				"Session cookies may need periodic refresh if Google invalidates the session.",
			},
			DocRef:   "docs/bridges/gvoice.md",
			Settings: []string{"BRIDGE_GVOICE", "BRIDGE_GVOICE_USERS", "BRIDGE_GVOICE_ADMINS", "BRIDGE_GVOICE_HISTORY", "BRIDGE_GVOICE_RELAY", "BRIDGE_GVOICE_ENCRYPTION"},
		},
		"bridge:irc": {
			Key:     "bridge:irc",
			Title:   "IRC Bridge (Heisenbridge)",
			Summary: "Bouncer-style Matrix-to-IRC bridge supporting multiple IRC networks, NickServ auth, SASL, and optional identd.",
			Options: []string{
				"BRIDGE_IRC_OWNER: Matrix user ID that owns the Heisenbridge admin room (defaults to first BRIDGE_ADMIN).",
				"BRIDGE_IRC_IDENTD: enable built-in identd on port 113 if required by legacy IRC networks.",
				"Access control is managed directly inside Matrix via @heisenbridge.",
			},
			Implications: []string{
				"Heisenbridge does not use MSC4190 encryption or shared double puppeting.",
				"Each user manages their own IRC network connections by messaging the bridge bot.",
			},
			DocRef:   "docs/bridges/irc.md",
			Settings: []string{"BRIDGE_IRC", "BRIDGE_IRC_OWNER", "BRIDGE_IRC_PORT", "BRIDGE_IRC_IDENTD", "BRIDGE_IRC_ENCRYPTION"},
		},
		"bridge:steam": {
			Key:     "bridge:steam",
			Title:   "Steam Chat Bridge (mautrix-steam)",
			Summary: "Bridges Steam friends list direct messages and group chats into Matrix rooms.",
			Options: []string{
				"Supports E2BE (bridgev2 MSC4190), double puppeting, relay mode, and history backfill.",
				"Login after 'up': DM @steambot and authenticate via Steam Guard QR or credentials.",
			},
			Implications: []string{
				"Gets an isolated PostgreSQL database and bridge secrets directory.",
			},
			DocRef:   "docs/bridges/steam.md",
			Settings: []string{"BRIDGE_STEAM", "BRIDGE_STEAM_USERS", "BRIDGE_STEAM_ADMINS", "BRIDGE_STEAM_HISTORY", "BRIDGE_STEAM_RELAY", "BRIDGE_STEAM_ENCRYPTION"},
		},
		"bridge:email": {
			Key:     "bridge:email",
			Title:   "Email Bridge (Postmoogle)",
			Summary: "Turns Matrix rooms into email mailboxes via an embedded SMTP receiver and optional outbound SMTP relay.",
			Options: []string{
				"BRIDGE_EMAIL_DOMAIN: email domain for mailboxes (defaults to MATRIX_SERVER_NAME).",
				"BRIDGE_EMAIL_SMTP_PORT: local inbound SMTP port (default 2525).",
				"BRIDGE_EMAIL_RELAY_HOST / PORT / USERNAME: optional authenticated outbound SMTP relay.",
				"BRIDGE_EMAIL_RELAY_PASSWORD: set via 'eigenmatrix secrets set BRIDGE_EMAIL_RELAY_PASSWORD'.",
			},
			Implications: []string{
				"Postmoogle supports native Matrix E2EE rooms directly.",
				"Configure MX/SPF/DKIM DNS records if receiving or sending external internet email.",
			},
			DocRef:   "docs/bridges/email.md",
			Settings: []string{"BRIDGE_EMAIL", "BRIDGE_EMAIL_DOMAIN", "BRIDGE_EMAIL_SMTP_PORT", "BRIDGE_EMAIL_MAX_SIZE", "BRIDGE_EMAIL_RELAY_HOST", "BRIDGE_EMAIL_RELAY_PORT", "BRIDGE_EMAIL_RELAY_USERNAME", "BRIDGE_EMAIL_RELAY_PASSWORD"},
		},

		// ---- Native Hookshot Forges ----
		"forge:github": {
			Key:     "forge:github",
			Title:   "Hookshot Native GitHub Integration",
			Summary: "Connects Matrix rooms to GitHub repositories, issues, pull requests, and reviews via a GitHub App.",
			Options: []string{
				"Requires ENABLE_WEBHOOKS=true, WEBHOOKS_GITHUB=true, WEBHOOKS_GITHUB_APP_ID, and WEBHOOKS_GITHUB_KEY_FILE (PEM private key).",
				"Store webhook/OAuth secrets via 'eigenmatrix secrets set WEBHOOKS_GITHUB_WEBHOOK_SECRET' and 'WEBHOOKS_GITHUB_OAUTH_SECRET'.",
			},
			Implications: []string{
				"WEBHOOKS_GITHUB_KEY_FILE is staged into SECRETS_DIR/hookshot_github.pem automatically on 'up'.",
				"Hookshot rooms remain unencrypted so the bridge can read commands and post issue updates.",
			},
			DocRef:   "docs/webhooks.md",
			Settings: []string{"ENABLE_WEBHOOKS", "WEBHOOKS_HOST", "WEBHOOKS_GITHUB", "WEBHOOKS_GITHUB_APP_ID", "WEBHOOKS_GITHUB_KEY_FILE", "WEBHOOKS_GITHUB_OAUTH_CLIENT_ID", "WEBHOOKS_GITHUB_WEBHOOK_SECRET", "WEBHOOKS_GITHUB_OAUTH_SECRET"},
		},
		"forge:gitlab": {
			Key:     "forge:gitlab",
			Title:   "Hookshot Native GitLab Integration",
			Summary: "Bridges GitLab.com or self-hosted GitLab projects, merge requests, and issues into Matrix rooms.",
			Options: []string{
				"Requires ENABLE_WEBHOOKS=true and WEBHOOKS_GITLAB=true.",
				"WEBHOOKS_GITLAB_URL defaults to https://gitlab.com; point it at your self-hosted GitLab if desired.",
				"Set WEBHOOKS_GITLAB_WEBHOOK_SECRET in SECRETS_DIR.",
			},
			Implications: []string{
				"Hookshot verifies GitLab webhook signatures using WEBHOOKS_GITLAB_WEBHOOK_SECRET.",
			},
			DocRef:   "docs/webhooks.md",
			Settings: []string{"WEBHOOKS_GITLAB", "WEBHOOKS_GITLAB_URL", "WEBHOOKS_GITLAB_WEBHOOK_SECRET"},
		},
		"forge:jira": {
			Key:     "forge:jira",
			Title:   "Hookshot Native Jira Integration",
			Summary: "Connects Matrix rooms to Jira Cloud or Data Center projects for issue creation and status updates.",
			Options: []string{
				"Requires ENABLE_WEBHOOKS=true and WEBHOOKS_JIRA=true.",
				"Set WEBHOOKS_JIRA_WEBHOOK_SECRET (and optional WEBHOOKS_JIRA_OAUTH_CLIENT_ID + WEBHOOKS_JIRA_OAUTH_SECRET) in SECRETS_DIR.",
			},
			Implications: []string{
				"Keep OAuth and webhook secrets in SECRETS_DIR, never inline in integrations.env.",
			},
			DocRef:   "docs/webhooks.md",
			Settings: []string{"WEBHOOKS_JIRA", "WEBHOOKS_JIRA_OAUTH_CLIENT_ID", "WEBHOOKS_JIRA_WEBHOOK_SECRET", "WEBHOOKS_JIRA_OAUTH_SECRET"},
		},

		// ---- 5 Ecosystem Services ----
		"eco:draupnir": {
			Key:     "eco:draupnir",
			Title:   "Draupnir Moderation Bot",
			Summary: "Automated Matrix moderation bot enforcing policy lists, spam bans, and room protections from a private management room.",
			Options: []string{
				"DRAUPNIR_USERNAME: localpart of the dedicated bot account (default: draupnir).",
				"DRAUPNIR_MANAGEMENT_ROOM: leave blank to auto-create a private management room on first 'up'.",
				"DRAUPNIR_PROTECT_ALL_JOINED / DRAUPNIR_AUTOJOIN: control automatic room protection.",
			},
			Implications: []string{
				"Eigenmatrix provisions the Draupnir bot account and stores DRAUPNIR_ACCESS_TOKEN in SECRETS_DIR automatically.",
				"Restrict membership in the Draupnir management room to trusted server moderators only.",
			},
			DocRef:   "docs/ecosystem.md",
			Settings: []string{"ENABLE_DRAUPNIR", "DRAUPNIR_USERNAME", "DRAUPNIR_MANAGEMENT_ROOM", "DRAUPNIR_PROTECT_ALL_JOINED", "DRAUPNIR_AUTOJOIN"},
		},
		"eco:sygnal": {
			Key:     "eco:sygnal",
			Title:   "Sygnal Push Notification Gateway",
			Summary: "Self-hosted Matrix HTTP push gateway forwarding mobile push notifications (APNs / FCM) for custom Matrix apps.",
			Options: []string{
				"SYGNAL_HOST: unique public hostname routed to SYGNAL_PORT (default 8088).",
			},
			Implications: []string{
				"Requires a unique subdomain and reverse-proxy route to /_matrix/push/v1/notify.",
				"Standard App Store / Play Store clients (Element, FluffyChat) use their publisher's push gateway unless custom-built.",
			},
			DocRef:   "docs/ecosystem.md",
			Settings: []string{"ENABLE_SYGNAL", "SYGNAL_HOST", "SYGNAL_PORT"},
		},
		"eco:ntfy": {
			Key:     "eco:ntfy",
			Title:   "ntfy UnifiedPush Server",
			Summary: "Self-hosted UnifiedPush & notification server enabling Google-free instant push notifications on Android/Linux Matrix clients.",
			Options: []string{
				"NTFY_HOST: unique public hostname routed to NTFY_PORT (default 8089).",
				"NTFY_AUTH_DEFAULT_ACCESS: deny-all (recommended), write-only, or read-write.",
				"NTFY_UPSTREAM_BASE_URL: optional upstream ntfy server for iOS polling (default https://ntfy.sh; empty disables).",
			},
			Implications: []string{
				"Keep NTFY_AUTH_DEFAULT_ACCESS=deny-all to prevent anonymous abuse of your push server.",
				"Reverse proxy must forward WebSocket Upgrade headers for live UnifiedPush delivery.",
			},
			DocRef:   "docs/ecosystem.md",
			Settings: []string{"ENABLE_NTFY", "NTFY_HOST", "NTFY_PORT", "NTFY_AUTH_DEFAULT_ACCESS", "NTFY_UPSTREAM_BASE_URL"},
		},
		"eco:maubot": {
			Key:     "eco:maubot",
			Title:   "Maubot & Forgejo OAuth2 Bot",
			Summary: "Plugin-based Matrix bot host with a web management UI and optional non-webhook Forgejo OAuth2 bot integration.",
			Options: []string{
				"MAUBOT_HOST: unique public hostname routed to MAUBOT_PORT (default 8090).",
				"ENABLE_FORGEJO_BOT: wires FORGEJO_URL and FORGEJO_OAUTH_CLIENT_ID with FORGEJO_OAUTH_CLIENT_SECRET in SECRETS_DIR.",
			},
			Implications: []string{
				"Gets an isolated PostgreSQL database and generated admin/crypto secrets in SECRETS_DIR.",
				"Register the Maubot OAuth redirect URI shown in 'eigenmatrix status' on your Forgejo instance.",
			},
			DocRef:   "docs/ecosystem.md",
			Settings: []string{"ENABLE_MAUBOT", "MAUBOT_HOST", "MAUBOT_PORT", "MAUBOT_ADMIN_USER", "ENABLE_FORGEJO_BOT", "FORGEJO_URL", "FORGEJO_OAUTH_CLIENT_ID", "FORGEJO_OAUTH_CLIENT_SECRET"},
		},
		"eco:baibot": {
			Key:     "eco:baibot",
			Title:   "Baibot AI Chatbot",
			Summary: "E2EE-capable Matrix AI chatbot supporting OpenAI, Anthropic, local Ollama, and OpenAI-compatible endpoints.",
			Options: []string{
				"AI_BOT_PROVIDER: openai, anthropic, ollama, or openai-compatible.",
				"AI_BOT_MODEL: target model identifier (e.g. gpt-4o-mini, llama3.2, or your provider's model ID).",
				"AI_BOT_BASE_URL: required when using ollama or openai-compatible endpoints.",
				"AI_BOT_ALLOWED_USERS: restrict access by Matrix ID/pattern (empty defaults to local server users).",
				"AI_BOT_API_KEY: store in SECRETS_DIR via 'eigenmatrix secrets set AI_BOT_API_KEY'.",
			},
			Implications: []string{
				"Always store AI_BOT_API_KEY in SECRETS_DIR rather than integrations.env.",
				"Set AI_BOT_ALLOWED_USERS carefully when using metered cloud AI APIs.",
			},
			DocRef:   "docs/ecosystem.md",
			Settings: []string{"ENABLE_AI_BOT", "AI_BOT_USERNAME", "AI_BOT_PROVIDER", "AI_BOT_BASE_URL", "AI_BOT_MODEL", "AI_BOT_ALLOWED_USERS", "AI_BOT_API_KEY"},
		},

		// ---- Synapse Workers ----
		"workers:overview": {
			Key:     "workers:overview",
			Title:   "Synapse Worker Scaling & Valkey",
			Summary: "Opt-in single-host horizontal scaling that offloads sync, client API, federation, media, and background tasks from the Synapse main process.",
			Options: []string{
				"SYNAPSE_WORKERS (0-8): generic_worker processes load-balanced by edge for /sync, client requests, and inbound federation.",
				"SYNAPSE_FEDERATION_SENDER: dedicated outbound federation sender worker.",
				"SYNAPSE_MEDIA_WORKER: dedicated media_repository worker handling uploads, downloads, thumbnails, and URL previews.",
				"SYNAPSE_BACKGROUND_WORKER: dedicated background worker for pushers, user directory, and appservice notifications.",
				"VALKEY_IMAGE: optional image override for the internal Valkey replication bus.",
			},
			Implications: []string{
				"Keep SYNAPSE_WORKERS=0 and dedicated workers off for personal or small family servers (<25 active users).",
				"Enabling any worker starts an authenticated internal Valkey container and updates edge routing automatically.",
				"Each worker consumes ~250-450 MiB RAM under active traffic; ensure PostgreSQL max_connections and host RAM have headroom.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_WORKERS", "SYNAPSE_FEDERATION_SENDER", "SYNAPSE_MEDIA_WORKER", "SYNAPSE_BACKGROUND_WORKER", "VALKEY_IMAGE"},
		},
		"SYNAPSE_WORKERS": {
			Key:     "SYNAPSE_WORKERS",
			Title:   "SYNAPSE_WORKERS (Generic Workers: 0-8)",
			Summary: "Number of Synapse generic_worker containers load-balanced by edge for client /sync, client API, and inbound federation.",
			Options: []string{
				"0 (default): single-process Synapse (lowest RAM footprint).",
				"1-2: smooth responsiveness for medium servers (25-200 active users).",
				"3-8: high-concurrency deployments on multi-core hosts with ample RAM.",
			},
			Implications: []string{
				"Automatically enables the internal authenticated Valkey replication bus.",
				"Plan roughly 300 MiB RAM per generic worker plus PostgreSQL connection headroom.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_WORKERS"},
		},
		"SYNAPSE_FEDERATION_SENDER": {
			Key:     "SYNAPSE_FEDERATION_SENDER",
			Title:   "SYNAPSE_FEDERATION_SENDER",
			Summary: "Runs a dedicated synapse-federation-sender worker to isolate outbound federation retries and queues from client traffic.",
			Implications: []string{
				"Recommended when participating in many large federated rooms.",
				"Starts the internal Valkey replication bus if not already enabled.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_FEDERATION_SENDER"},
		},
		"SYNAPSE_MEDIA_WORKER": {
			Key:     "SYNAPSE_MEDIA_WORKER",
			Title:   "SYNAPSE_MEDIA_WORKER",
			Summary: "Runs a dedicated synapse-media-worker (media_repository) handling media uploads, downloads, thumbnails, and URL previews.",
			Implications: []string{
				"Offloads CPU-heavy thumbnail generation and large media transfers from Synapse main.",
				"Exclusive read-write mount of MEDIA_DIR while keeping Admin API quarantine writes on Synapse main.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_MEDIA_WORKER"},
		},
		"SYNAPSE_BACKGROUND_WORKER": {
			Key:     "SYNAPSE_BACKGROUND_WORKER",
			Title:   "SYNAPSE_BACKGROUND_WORKER",
			Summary: "Runs a dedicated synapse-background-worker for background jobs, pushers, user directory indexing, and appservice notifications.",
			Implications: []string{
				"Keeps periodic background work from introducing latency spikes on /sync requests.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_BACKGROUND_WORKER"},
		},
		"VALKEY_IMAGE": {
			Key:     "VALKEY_IMAGE",
			Title:   "VALKEY_IMAGE",
			Summary: "Optional container image override for the internal Valkey replication bus used when managed Redis is active.",
			Implications: []string{
				"Leave unset to use the tested digest pinned in components.lock.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"VALKEY_IMAGE"},
		},

		// ---- First-Party Bots (Fetchery & Music) ----
		"eco:fetchery": {
			Key:     "eco:fetchery",
			Title:   "Fetchery Media Bot",
			Summary: "Matrix bot connecting rooms to a Fetchery media request and approval server with signed webhook notifications.",
			Options: []string{
				"FETCHERY_URL (required): base URL of the Fetchery API reachable from the fetchery-bot container.",
				"FETCHERY_PUBLIC_URL: optional external URL used in user-facing Matrix message links.",
				"FETCHERY_NETWORK: optional shared Docker bridge/overlay network to reach a local Fetchery container directly.",
				"FETCHERY_BOT_ALLOWED_SENDERS: comma-separated @user:server or :domain allowlist (empty defaults to :MATRIX_SERVER_NAME).",
				"FETCHERY_BOT_NOTIFY_ROOM / APPROVERS_ROOM / ALLOWED_ROOMS: optional room routing and approval prompts.",
				"FETCHERY_BOT_WEBHOOK_PORT: loopback port (default 8098) used when PROXY_NETWORK and FETCHERY_NETWORK are unset.",
			},
			Implications: []string{
				"FETCHERY_BOT_SECRET_KEY and FETCHERY_BOT_WEBHOOK_SECRET are generated automatically in SECRETS_DIR.",
				"Under AUTH=synapse the bot account and FETCHERY_BOT_ACCESS_TOKEN are provisioned automatically; under AUTH=mas set the token via 'eigenmatrix secrets set FETCHERY_BOT_ACCESS_TOKEN'.",
				"Store an optional guest token with 'eigenmatrix secrets set FETCHERY_GUEST_TOKEN'.",
			},
			DocRef:   "docs/ecosystem.md",
			Settings: []string{"ENABLE_FETCHERY_BOT", "FETCHERY_BOT_IMAGE", "FETCHERY_BOT_VERSION", "FETCHERY_BOT_USERNAME", "FETCHERY_URL", "FETCHERY_PUBLIC_URL", "FETCHERY_NETWORK", "FETCHERY_BOT_NOTIFY_ROOM", "FETCHERY_BOT_APPROVERS_ROOM", "FETCHERY_BOT_ALLOWED_ROOMS", "FETCHERY_BOT_ALLOWED_SENDERS", "FETCHERY_BOT_AUTO_JOIN", "FETCHERY_BOT_WEBHOOK_PORT", "FETCHERY_BOT_ACCESS_TOKEN", "FETCHERY_BOT_SECRET_KEY", "FETCHERY_BOT_WEBHOOK_SECRET", "FETCHERY_GUEST_TOKEN"},
		},
		"eco:music": {
			Key:     "eco:music",
			Title:   "Matrix Music Bot (Element Call)",
			Summary: "Network-isolated Matrix voice bot that joins Element Call rooms via LiveKit MatrixRTC to play audio streams.",
			Options: []string{
				"MUSIC_BOT_USERNAME: localpart of the Matrix bot account (default: musicbot).",
				"MUSIC_BOT_AUTO_ACCEPT_INVITES: automatically join rooms when invited.",
				"MUSIC_BOT_CACHE_MAX_MB: on-disk audio cache limit in MiB (200 to 10240, default 1024).",
				"MUSIC_BOT_MEDIA_NETWORK: optional isolated Docker bridge/overlay network attached only to music-bot for local media servers.",
				"MUSIC_BOT_ADMIN_USERS: comma-separated @user:server MXIDs always granted bot admin privileges (empty inherits BRIDGE_ADMIN when set).",
				"MUSIC_BOT_REQUEST_POLICY / MUSIC_BOT_CONTROL_POLICY: default room policies (everyone | allowlist | mods), overridable live via !perms.",
			},
			Implications: []string{
				"Requires ENABLE_CALLS=true (LiveKit MatrixRTC in Step 6).",
				"MUSIC_BOT_MEDIA_NETWORK is never attached to Synapse, PROXY_NETWORK, or REDIS_NETWORK.",
				"Under AUTH=synapse the account and MUSIC_BOT_ACCESS_TOKEN are provisioned automatically; under AUTH=mas set MUSIC_BOT_ACCESS_TOKEN in SECRETS_DIR.",
			},
			DocRef:   "docs/ecosystem.md",
			Settings: []string{"ENABLE_MUSIC_BOT", "MUSIC_BOT_IMAGE", "MUSIC_BOT_VERSION", "MUSIC_BOT_USERNAME", "MUSIC_BOT_AUTO_ACCEPT_INVITES", "MUSIC_BOT_CACHE_MAX_MB", "MUSIC_BOT_MEDIA_NETWORK", "MUSIC_BOT_ADMIN_USERS", "MUSIC_BOT_REQUEST_POLICY", "MUSIC_BOT_CONTROL_POLICY", "MUSIC_BOT_ACCESS_TOKEN"},
		},

		// ---- Synapse Topology & Worker Role Settings ----
		"SYNAPSE_TOPOLOGY": {
			Key:     "SYNAPSE_TOPOLOGY",
			Title:   "SYNAPSE_TOPOLOGY (Workload Presets & Custom)",
			Summary: "Selects a curated Synapse worker layout (standard, lightweight, client, federation, media, bridge, balanced, high-throughput), custom, or a saved custom:<name> topology.",
			Options: []string{
				"standard: single monolithic Synapse process with no workers and no Redis.",
				"lightweight / client / federation / media / bridge / balanced / high-throughput: workload-tuned multi-worker presets.",
				"custom / custom:<name>: operator-defined per-role worker counts (up to 16 total workers).",
				"SYNAPSE_TOPOLOGY_REVISION pins the applied topologies.json revision for preset drift tracking.",
			},
			Implications: []string{
				"Any topology with workers > 0 automatically enables a Redis replication bus (managed Valkey by default).",
				"Switching topologies restarts Synapse main and workers atomically so instance_map and stream_writers stay consistent.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "SYNAPSE_TOPOLOGY_REVISION"},
		},
		"SYNAPSE_CLIENT_WORKERS": {
			Key:     "SYNAPSE_CLIENT_WORKERS",
			Title:   "SYNAPSE_CLIENT_WORKERS (0-8)",
			Summary: "Number of dedicated client/sync worker containers (synapse-client-1..N) handling /sync, client reads, devices, and key queries.",
			Options: []string{
				"0 (default) to 8 containers. Mutually exclusive with SYNAPSE_WORKERS (generic workers).",
			},
			Implications: []string{
				"Use SYNAPSE_CLIENT_WORKERS when separating client traffic from inbound federation (SYNAPSE_FEDERATION_READERS).",
				"Each worker consumes ~300 MiB RAM and adds up to SYNAPSE_DB_CP_MAX PostgreSQL connections.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_CLIENT_WORKERS"},
		},
		"SYNAPSE_FEDERATION_READERS": {
			Key:     "SYNAPSE_FEDERATION_READERS",
			Title:   "SYNAPSE_FEDERATION_READERS (0-4)",
			Summary: "Number of dedicated inbound federation reader containers (synapse-federation-reader-1..N) handling /_matrix/federation/* and remote key queries.",
			Options: []string{
				"0 (default) to 4 containers.",
			},
			Implications: []string{
				"Isolates inbound federation spikes and large public room traffic from local client /sync.",
				"Idle when ENABLE_FEDERATION=false.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_FEDERATION_READERS"},
		},
		"SYNAPSE_FEDERATION_SENDERS": {
			Key:     "SYNAPSE_FEDERATION_SENDERS",
			Title:   "SYNAPSE_FEDERATION_SENDERS (0-4)",
			Summary: "Number of sharded outbound federation sender workers delivering transactions and managing remote server retry queues.",
			Options: []string{
				"0 (default) to 4 sharded outbound federation senders.",
			},
			Implications: []string{
				"Shards outbound federation queues across dedicated processes so slow remote servers do not delay local messaging.",
				"Idle when ENABLE_FEDERATION=false.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_FEDERATION_SENDERS"},
		},
		"SYNAPSE_EVENT_PERSISTERS": {
			Key:     "SYNAPSE_EVENT_PERSISTERS",
			Title:   "SYNAPSE_EVENT_PERSISTERS (0-4)",
			Summary: "Number of dedicated event persistence workers (synapse-event-persister-1..N) owning stream_writers.events, receipts, device_lists, and thread_subscriptions.",
			Options: []string{
				"0 (default) to 4 containers with room-ID affinity routing at edge.",
			},
			Implications: []string{
				"Moves heavy DAG writes and bridge backfill persistence off Synapse main.",
				"Changing event persister count requires a coordinated Synapse restart so stream_writers remain consistent.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_EVENT_PERSISTERS"},
		},
		"SYNAPSE_APPSERVICE_WORKER": {
			Key:     "SYNAPSE_APPSERVICE_WORKER",
			Title:   "SYNAPSE_APPSERVICE_WORKER",
			Summary: "Runs a dedicated synapse-appservice-worker isolating bridge and bot application service transaction delivery.",
			Implications: []string{
				"Recommended when running multiple active bridges or Hookshot integrations.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_APPSERVICE_WORKER"},
		},
		"SYNAPSE_STREAM_WRITERS_MODE": {
			Key:     "SYNAPSE_STREAM_WRITERS_MODE",
			Title:   "SYNAPSE_STREAM_WRITERS_MODE",
			Summary: "Controls how Synapse assigns stream writers across main and worker processes.",
			Options: []string{
				"auto (default): derived automatically from the active topology and worker roles.",
				"main: keep all stream writers on Synapse main.",
				"offload: offload eligible replication-forwarded streams (account_data, presence) and event persister streams to workers.",
			},
			Implications: []string{
				"Changing stream writer assignment restarts Synapse main and all workers atomically.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_STREAM_WRITERS_MODE"},
		},
		"SYNAPSE_DB_CP_MIN": {
			Key:     "SYNAPSE_DB_CP_MIN",
			Title:   "SYNAPSE_DB_CP_MIN & SYNAPSE_DB_CP_MAX",
			Summary: "Per-process PostgreSQL connection pool bounds (cp_min and cp_max) shared across Synapse main and every worker.",
			Options: []string{
				"SYNAPSE_DB_CP_MIN: minimum idle connections per process (1-50, default 5).",
				"SYNAPSE_DB_CP_MAX: auto (10 for <=4 workers, 8 for 5-8, 7 for 9+) or explicit integer 1-50.",
			},
			Implications: []string{
				"Total Synapse connections scale as (1 + worker_count) * cp_max.",
				"Bundled PostgreSQL scales max_connections automatically; external PostgreSQL must be sized to match.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_DB_CP_MIN", "SYNAPSE_DB_CP_MAX"},
		},
		"SYNAPSE_DB_CP_MAX": {
			Key:     "SYNAPSE_DB_CP_MAX",
			Title:   "SYNAPSE_DB_CP_MAX (DB Pool Ceiling)",
			Summary: "Maximum PostgreSQL connection pool size per Synapse process (auto or 1-50).",
			Options: []string{
				"auto (default): 10 for <=4 workers, 8 for 5-8 workers, 7 for 9+ workers.",
				"Explicit integer 1-50 when tuning against a fixed external PostgreSQL max_connections ceiling.",
			},
			Implications: []string{
				"Lower SYNAPSE_DB_CP_MAX if projected stack connections approach external PostgreSQL max_connections.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_DB_CP_MIN", "SYNAPSE_DB_CP_MAX"},
		},
		"SYNAPSE_WORKER_MEM_LIMIT": {
			Key:     "SYNAPSE_WORKER_MEM_LIMIT",
			Title:   "Worker & Main Resource Limits",
			Summary: "Optional Docker memory and CPU limits for Synapse worker and main containers.",
			Options: []string{
				"SYNAPSE_WORKER_MEM_LIMIT: per-worker memory ceiling (- for unlimited, or 256m to 32g).",
				"SYNAPSE_MAIN_MEM_LIMIT: main Synapse memory ceiling (- for unlimited, or 256m to 64g).",
				"SYNAPSE_WORKER_CPUS: per-worker CPU limit (- for unlimited, or 0.25 to 32).",
			},
			Implications: []string{
				"Setting worker memory limits too low (<384m) can cause OOM restarts under federation or media bursts.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_WORKER_MEM_LIMIT", "SYNAPSE_MAIN_MEM_LIMIT", "SYNAPSE_WORKER_CPUS"},
		},
		"SYNAPSE_MAIN_MEM_LIMIT": {
			Key:     "SYNAPSE_MAIN_MEM_LIMIT",
			Title:   "SYNAPSE_MAIN_MEM_LIMIT",
			Summary: "Optional Docker memory limit for the Synapse main container (- for unlimited, or 256m to 64g).",
			Implications: []string{
				"Leave ample headroom above baseline Synapse cache size to prevent OOM kills.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_MAIN_MEM_LIMIT"},
		},
		"SYNAPSE_WORKER_CPUS": {
			Key:     "SYNAPSE_WORKER_CPUS",
			Title:   "SYNAPSE_WORKER_CPUS",
			Summary: "Optional Docker CPU quota per Synapse worker container (- for unlimited, or 0.25 to 32).",
			Implications: []string{
				"Useful to prevent a single federation or media worker from starving PostgreSQL or client workers.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_WORKER_CPUS"},
		},

		// ---- Managed & External Redis ----
		"redis:overview": {
			Key:     "redis:overview",
			Title:   "Managed Valkey & External Redis Bus",
			Summary: "Synapse worker topologies use Redis/Valkey pub/sub for inter-process replication. Eigenmatrix runs a zero-config authenticated Valkey container automatically or connects to an existing external Redis/Valkey server.",
			Options: []string{
				"REDIS_MODE=auto (default): starts managed Valkey whenever workers > 0, disabled otherwise.",
				"REDIS_MODE=managed: always run the bundled Valkey container (tune VALKEY_PERSISTENCE and VALKEY_MAXMEMORY).",
				"REDIS_MODE=external: connect to an operator-managed Redis/Valkey server (TLS, ACL username, DB index, Docker network).",
			},
			Implications: []string{
				"External Redis lifecycle (restarts, logs, persistence, upgrades) is managed outside Eigenmatrix.",
				"Switching Redis mode or endpoint stops Synapse and workers briefly for an atomic bus cutover.",
				"Run 'eigenmatrix redis check' to verify DNS, TCP, TLS, auth, DB selection, and pub/sub from container networking.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"REDIS_MODE", "REDIS_EXPLICIT", "VALKEY_PERSISTENCE", "VALKEY_MAXMEMORY", "VALKEY_IMAGE", "REDIS_HOST", "REDIS_PORT", "REDIS_USERNAME", "REDIS_PASSWORD", "REDIS_TLS", "REDIS_TLS_CA", "REDIS_TLS_CLIENT_CERT", "REDIS_TLS_CLIENT_KEY", "REDIS_DB", "REDIS_NETWORK"},
		},
		"REDIS_MODE": {
			Key:     "REDIS_MODE",
			Title:   "REDIS_MODE (auto | managed | external | disabled)",
			Summary: "Selects whether the Redis replication bus is automatically managed via bundled Valkey, explicitly managed, connected to an external server, or disabled.",
			Options: []string{
				"auto (default): managed Valkey when Synapse workers are active; disabled for monolithic standard.",
				"managed: run the bundled Valkey container with automatic password generation.",
				"external: connect to an existing Redis/Valkey instance using REDIS_HOST/REDIS_PORT/TLS/SECRETS_DIR.",
				"disabled: disable Redis (only valid when no component requires Redis).",
			},
			Implications: []string{
				"REDIS_EXPLICIT=true retains managed or external Redis even when workers are scaled back to 0.",
				"External Redis credentials (REDIS_PASSWORD, REDIS_TLS_CLIENT_KEY) must be stored via 'eigenmatrix secrets set'.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"REDIS_MODE", "REDIS_EXPLICIT"},
		},
		"VALKEY_PERSISTENCE": {
			Key:     "VALKEY_PERSISTENCE",
			Title:   "VALKEY_PERSISTENCE (none | rdb | aof)",
			Summary: "Controls disk persistence for the managed Valkey container.",
			Options: []string{
				"none (default): pure in-memory pub/sub bus (fastest; Synapse replication streams rebuild automatically on restart).",
				"rdb: periodic RDB snapshots saved under DATA_DIR/valkey.",
				"aof: append-only file persistence under DATA_DIR/valkey.",
			},
			Implications: []string{
				"In-memory (none) is recommended for Synapse worker pub/sub unless you specifically want snapshot persistence.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"VALKEY_PERSISTENCE", "VALKEY_MAXMEMORY"},
		},
		"VALKEY_MAXMEMORY": {
			Key:     "VALKEY_MAXMEMORY",
			Title:   "VALKEY_MAXMEMORY (64m to 8g)",
			Summary: "Memory ceiling for the managed Valkey replication bus container (default 256m).",
			Implications: []string{
				"256m is ample for typical worker topologies; raise to 512m-1g on high-throughput multi-worker hosts.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"VALKEY_MAXMEMORY"},
		},
		"REDIS_HOST": {
			Key:     "REDIS_HOST",
			Title:   "External Redis Endpoint (REDIS_HOST / REDIS_PORT / REDIS_DB)",
			Summary: "Hostname, port, database index, and optional Docker network for an external Redis or Valkey server (used when REDIS_MODE=external).",
			Options: []string{
				"REDIS_HOST: hostname or IP reachable from Synapse containers.",
				"REDIS_PORT: TCP port (default 6379).",
				"REDIS_DB: logical database index (0-15, default 0).",
				"REDIS_NETWORK: optional existing Docker network shared with a local external Redis container.",
			},
			Implications: []string{
				"Redis Cluster and Sentinel discovery are unsupported by Synapse replication; point REDIS_HOST to a single standalone endpoint.",
				"Validate reachability from container networking with 'eigenmatrix redis check'.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"REDIS_HOST", "REDIS_PORT", "REDIS_DB", "REDIS_NETWORK"},
		},
		"REDIS_TLS": {
			Key:     "REDIS_TLS",
			Title:   "External Redis Auth & TLS",
			Summary: "Authentication and transport encryption settings for external Redis/Valkey.",
			Options: []string{
				"REDIS_USERNAME: optional Redis ACL username.",
				"REDIS_PASSWORD: store in SECRETS_DIR via 'eigenmatrix secrets set REDIS_PASSWORD'.",
				"REDIS_TLS: auto (TLS required for non-private hosts), true, or false.",
				"REDIS_TLS_CA / REDIS_TLS_CLIENT_CERT: optional PEM paths for custom CA or mutual TLS.",
				"REDIS_TLS_CLIENT_KEY: mutual-TLS private key stored via 'eigenmatrix secrets set REDIS_TLS_CLIENT_KEY'.",
			},
			Implications: []string{
				"Never place REDIS_PASSWORD or private keys inside config.env.",
				"CA and client certificate PEMs are staged read-only with strict permission checks.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"REDIS_USERNAME", "REDIS_PASSWORD", "REDIS_TLS", "REDIS_TLS_CA", "REDIS_TLS_CLIENT_CERT", "REDIS_TLS_CLIENT_KEY"},
		},

		// ---- Per-Preset Contextual Topology Guides (9 Presets) ----
		"topology:standard": {
			Key:     "topology:standard",
			Title:   "Preset: Standard (Monolith) — 0 Workers",
			Summary: "Single monolithic Synapse process with no workers and no Redis replication bus. Fastest and simplest layout for personal, family, and small private servers.",
			Options: []string{
				"Footprint: ~512-1536 MiB RAM, ~1 CPU core, cp_max=10 (~35 projected PG conns).",
				"Redis: not required (disabled under REDIS_MODE=auto).",
			},
			Implications: []string{
				"Preserves maximum Linux page cache for PostgreSQL on hosts with <2 GiB RAM.",
				"Large federated rooms, heavy media thumbnailing, or bridge backfills can briefly contend with client /sync.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY"},
		},
		"topology:lightweight": {
			Key:     "topology:lightweight",
			Title:   "Preset: Lightweight — 1 Worker",
			Summary: "One combined generic worker offloading client /sync, reads, inbound federation, and background tasks from Synapse main.",
			Options: []string{
				"Roles: 1x generic_worker + managed Valkey (or external Redis).",
				"Footprint: ~1024-2048 MiB RAM, ~2 CPU cores, cp_max=10.",
			},
			Implications: []string{
				"Lowest-overhead way to eliminate /sync stutter on 2-4 GiB RAM hosts.",
				"Event persistence, outbound federation, and media handling remain on Synapse main.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "REDIS_MODE"},
		},
		"topology:client": {
			Key:     "topology:client",
			Title:   "Preset: Client-Focused — 3 Workers",
			Summary: "Two dedicated client/sync workers plus a background worker owning replication-forwarded ephemeral streams (account_data, presence) and background duties.",
			Options: []string{
				"Roles: 2x client, 1x background + Redis bus.",
				"Footprint: ~1.8-3.5 GiB RAM, ~4 CPU cores, cp_max=10.",
			},
			Implications: []string{
				"Ideal for active local user bases with many concurrent desktop and mobile devices.",
				"Federation bursts, event persistence, and media uploads still run on Synapse main.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "SYNAPSE_CLIENT_WORKERS", "SYNAPSE_BACKGROUND_WORKER"},
		},
		"topology:federation": {
			Key:     "topology:federation",
			Title:   "Preset: Federation-Focused — 5 Workers",
			Summary: "Dedicated inbound federation readers, sharded outbound federation senders, and an event persister for heavily federated homeservers and large public rooms.",
			Options: []string{
				"Roles: 2x federation_reader, 2x federation_sender, 1x event_persister + Redis bus.",
				"Footprint: ~2.5-5 GiB RAM, ~4 CPU cores, cp_max=8 (auto-tuned).",
			},
			Implications: []string{
				"Keeps local client /sync responsive even when joining massive federated Matrix rooms.",
				"Not useful when ENABLE_FEDERATION=false; media uploads remain on main.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "SYNAPSE_FEDERATION_READERS", "SYNAPSE_FEDERATION_SENDERS", "SYNAPSE_EVENT_PERSISTERS"},
		},
		"topology:media": {
			Key:     "topology:media",
			Title:   "Preset: Media-Focused — 3 Workers",
			Summary: "Dedicated media_repository worker with exclusive read-write access to MEDIA_DIR, paired with client and background workers.",
			Options: []string{
				"Roles: 1x client, 1x media_repository, 1x background + Redis bus.",
				"Footprint: ~1.8-4 GiB RAM, ~4 CPU cores, cp_max=10.",
			},
			Implications: []string{
				"Isolates CPU-heavy thumbnailing and large upload/download I/O from messaging.",
				"Internal bridges and bots automatically route media through edge:18008 when media worker toggles.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "SYNAPSE_MEDIA_WORKER", "SYNAPSE_CLIENT_WORKERS", "SYNAPSE_BACKGROUND_WORKER"},
		},
		"topology:bridge": {
			Key:     "topology:bridge",
			Title:   "Preset: Bridge-Focused — 4 Workers",
			Summary: "Dedicated appservice worker, event persister, media worker, and client worker tuned for multi-bridge servers with history backfill.",
			Options: []string{
				"Roles: 1x client, 1x event_persister, 1x media, 1x appservice + Redis bus.",
				"Footprint: ~2.2-4.5 GiB RAM, ~4 CPU cores, cp_max=10.",
			},
			Implications: []string{
				"Isolates bridge transaction pushing, history backfill writes, and bridged media transfers from human /sync.",
				"Upstream bridge rate limits and bridge-side DB locks remain outside Synapse workers.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "SYNAPSE_APPSERVICE_WORKER", "SYNAPSE_EVENT_PERSISTERS", "SYNAPSE_MEDIA_WORKER"},
		},
		"topology:balanced": {
			Key:     "topology:balanced",
			Title:   "Preset: Balanced Community — 6 Workers",
			Summary: "All-around separation across generic client/federation workers, event persistence, outbound federation, media, and background ephemeral streams.",
			Options: []string{
				"Roles: 2x generic, 1x federation_sender, 1x event_persister, 1x media, 1x background + Redis bus.",
				"Footprint: ~3-6 GiB RAM, ~6 CPU cores, cp_max=8 (~56 Synapse PG conns).",
			},
			Implications: []string{
				"Recommended default for growing multi-user communities with mixed federation, media, and bridges.",
				"Requires at least 4-6 GiB RAM and 4+ vCPUs; coordinated restart (~20-35s) when applying.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "SYNAPSE_DB_CP_MAX", "REDIS_MODE"},
		},
		"topology:high-throughput": {
			Key:     "topology:high-throughput",
			Title:   "Preset: High Throughput — 12 Workers",
			Summary: "Dual sharded event persisters, sharded federation readers and senders, three client workers, plus dedicated media, appservice, and background workers.",
			Options: []string{
				"Roles: 3x client, 2x fed_reader, 2x fed_sender, 2x event_persister, 1x media, 1x appservice, 1x background + Redis.",
				"Footprint: ~6-12 GiB RAM, ~8+ CPU cores, cp_max=7 (~91 Synapse PG conns).",
			},
			Implications: []string{
				"Requires 8+ GiB RAM and 8+ vCPUs; over-sharding on smaller hosts hurts latency.",
				"PostgreSQL CPU, storage IOPS, and max_connections (~150+ total) become the primary ceiling.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "SYNAPSE_DB_CP_MAX", "SYNAPSE_EVENT_PERSISTERS"},
		},
		"topology:custom": {
			Key:     "topology:custom",
			Title:   "Preset: Custom Topology (0-16 Workers)",
			Summary: "Operator-defined per-role worker counts (up to 16 total workers) with automatic networking, secrets, replication, and edge routing.",
			Options: []string{
				"Tune individual roles, SYNAPSE_STREAM_WRITERS_MODE, DB pool bounds, and container CPU/RAM limits.",
				"Save reusable layouts with 'eigenmatrix topology save-custom <name>' (custom:<name>).",
			},
			Implications: []string{
				"SYNAPSE_WORKERS (generic) and SYNAPSE_CLIENT_WORKERS (client) are mutually exclusive.",
				"Redis is automatically required whenever total configured workers > 0.",
			},
			DocRef:   "docs/workers.md",
			Settings: []string{"SYNAPSE_TOPOLOGY", "SYNAPSE_WORKERS", "SYNAPSE_CLIENT_WORKERS", "SYNAPSE_STREAM_WRITERS_MODE"},
		},
	}

	for k, v := range extra {
		entries[k] = v
	}
}

// TopologyPresetGuide returns contextual guidance for a topology preset ID
// (standard, lightweight, client, federation, media, bridge, balanced, high-throughput, custom, or custom:<name>).
func TopologyPresetGuide(id string) Entry {
	cleanID := cli.SanitizeLine(id)
	key := cleanID
	if strings.HasPrefix(cleanID, "custom:") {
		key = "custom"
	}
	if e, ok := Lookup("topology:" + key); ok {
		if strings.HasPrefix(cleanID, "custom:") {
			e.Title = "Saved Custom Topology: " + cleanID
		}
		return e
	}
	if e, ok := Lookup("SYNAPSE_TOPOLOGY"); ok {
		return e
	}
	return Entry{Title: "Synapse Topology", DocRef: "docs/workers.md"}
}
