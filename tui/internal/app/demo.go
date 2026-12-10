package app

import (
	"fmt"
	"time"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/screens/control"
	"eigenmatrix/tui/internal/screens/setup"
)

// RenderDemo renders a deterministic ANSI frame using example.com demo data
// for screenshot generation and visual verification.
// Supported views: "setup", "bridges", "dashboard", "admin", "updates", "troubleshoot", "clients", "topology".
func RenderDemo(view, version string, width, height int) (string, error) {
	if width <= 0 {
		width = 120
	}
	if height <= 0 {
		height = 38
	}
	schema := demoSchema()

	switch view {
	case "setup":
		state := &cli.ConfigState{
			Schema:       1,
			ConfigFile:   "./config.env",
			ConfigExists: false,
			ConfigValues: map[string]string{
				"MATRIX_SERVER_NAME":     "example.com",
				"MATRIX_HOMESERVER_HOST": "matrix.example.com",
				"ENABLE_ELEMENT":         "true",
				"ELEMENT_HOST":           "element.example.com",
				"ENABLE_HYDROGEN":        "true",
				"HYDROGEN_HOST":          "hydrogen.example.com",
				"ENABLE_CINNY":           "true",
				"CINNY_HOST":             "cinny.example.com",
				"ENABLE_COMMET":          "true",
				"COMMET_HOST":            "commet.example.com",
				"ENABLE_WELLKNOWN":       "true",
				"DATA_DIR":               "/srv/matrix/data",
				"BACKUP_DIR":             "/srv/matrix/backups",
				"PROXY_NETWORK":          "proxy",
			},
			IntegrationsValues: map[string]string{},
		}
		m := NewWithState(nil, version, schema, state)
		m.Width = width
		m.Height = height
		m.Mode = ModeSetup
		m.Setup.JumpToStep(setup.StepClients)
		m.Setup.ClientCursor = 2 // Cinny highlighted
		return m.View(), nil

	case "bridges":
		state := &cli.ConfigState{
			Schema:       1,
			ConfigFile:   "./config.env",
			ConfigExists: false,
			ConfigValues: map[string]string{
				"MATRIX_SERVER_NAME":     "example.com",
				"MATRIX_HOMESERVER_HOST": "matrix.example.com",
			},
			IntegrationsValues: map[string]string{
				"BRIDGE_WHATSAPP":            "true",
				"BRIDGE_WHATSAPP_HISTORY":    "recent",
				"BRIDGE_WHATSAPP_ENCRYPTION": "on",
				"BRIDGE_SIGNAL":              "true",
				"BRIDGE_SIGNAL_HISTORY":      "100",
				"BRIDGE_SIGNAL_ENCRYPTION":   "on",
				"BRIDGE_DISCORD":             "true",
				"BRIDGE_DISCORD_HISTORY":     "50",
				"BRIDGE_IRC":                 "true",
				"BRIDGE_EMAIL":               "true",
				"BRIDGE_ENCRYPTION":          "on",
				"BRIDGE_ADMIN":               "@alice:example.com",
				"BRIDGE_DOUBLE_PUPPET":       "true",
				"BRIDGE_DOUBLE_PUPPET_USERS": "@alice:example.com",
			},
		}
		m := NewWithState(nil, version, schema, state)
		m.Width = width
		m.Height = height
		m.Mode = ModeSetup
		m.Setup.JumpToStep(setup.StepBridges)
		return m.View(), nil

	case "dashboard":
		m := demoControlModel(version, schema, width, height)
		m.Control.ActiveTab = control.TabDashboard
		return m.View(), nil

	case "admin":
		m := demoControlModel(version, schema, width, height)
		m.Control.ActiveTab = control.TabRooms
		m.Control.RoomsSub = 0
		m.Control.Rooms = &cli.RoomListReport{
			Schema:     1,
			TotalRooms: 4,
			Rooms: []cli.RoomSummary{
				{RoomID: "!lobby:example.com", Name: strPtr("Community Lobby"), CanonicalAlias: strPtr("#lobby:example.com"), JoinedMembers: 42, JoinedLocalMembers: 18, Version: strPtr("11"), Encryption: strPtr("m.megolm.v1.aes-sha2"), Federatable: true},
				{RoomID: "!ops:example.com", Name: strPtr("Operations & Alerts"), CanonicalAlias: strPtr("#ops:example.com"), JoinedMembers: 6, JoinedLocalMembers: 6, Version: strPtr("11"), Encryption: strPtr("m.megolm.v1.aes-sha2")},
				{RoomID: "!draupnir:example.com", Name: strPtr("Draupnir Moderation"), JoinedMembers: 3, JoinedLocalMembers: 3, Version: strPtr("11")},
				{RoomID: "!dev:example.com", Name: strPtr("Engineering Forge"), CanonicalAlias: strPtr("#dev:example.com"), JoinedMembers: 15, JoinedLocalMembers: 9, Version: strPtr("11"), Federatable: true},
			},
		}
		m.Control.Reports = &cli.ReportListReport{
			Schema: 1,
			Total:  1,
			Reports: []cli.ReportSummary{
				{ID: 12, ReceivedTS: i64Ptr(1780282800000), RoomID: strPtr("!lobby:example.com"), Sender: strPtr("@spammer:remote.invalid"), Reason: strPtr("Unsolicited bulk links")},
			},
		}
		return m.View(), nil

	case "updates":
		m := demoControlModel(version, schema, width, height)
		m.Control.ActiveTab = control.TabUpdates
		return m.View(), nil

	case "troubleshoot":
		m := demoControlModel(version, schema, width, height)
		m.Control.ActiveTab = control.TabTroubleshoot
		m.Control.DebugSub = 0
		m.Control.Troubleshoot = &cli.TroubleshootReport{
			Schema: 1,
			DNS: []cli.TroubleshootDNS{
				{Host: "matrix.example.com", Role: "homeserver", Resolved: true, Addresses: []string{"192.0.2.10"}},
				{Host: "element.example.com", Role: "element", Resolved: true, Addresses: []string{"192.0.2.10"}},
				{Host: "cinny.example.com", Role: "cinny", Resolved: true, Addresses: []string{"192.0.2.10"}},
				{Host: "auth.example.com", Role: "mas", Resolved: true, Addresses: []string{"192.0.2.10"}},
			},
			Federation: cli.TroubleshootFederation{Enabled: true, WellKnownOK: true, VersionOK: true, KeysOK: true, Detail: "all federation endpoints responded"},
			Certificates: []cli.TroubleshootCert{
				{Host: "matrix.example.com", OK: true, Issuer: strPtr("Let's Encrypt R11"), NotAfter: strPtr("Aug 28 00:00:00 2026 GMT"), DaysRemaining: intPtr(88)},
				{Host: "element.example.com", OK: true, Issuer: strPtr("Let's Encrypt R11"), NotAfter: strPtr("Aug 28 00:00:00 2026 GMT"), DaysRemaining: intPtr(88)},
				{Host: "cinny.example.com", OK: true, Issuer: strPtr("Let's Encrypt R11"), NotAfter: strPtr("Aug 28 00:00:00 2026 GMT"), DaysRemaining: intPtr(88)},
				{Host: "auth.example.com", OK: true, Issuer: strPtr("Let's Encrypt R11"), NotAfter: strPtr("Jun 18 00:00:00 2026 GMT"), DaysRemaining: intPtr(17)},
			},
			RecentErrors: []cli.TroubleshootErrorGroup{},
		}
		return m.View(), nil

	case "clients":
		m := demoControlModel(version, schema, width, height)
		m.Control.ActiveTab = control.TabConfig
		m.Control.ConfigSub = 1
		m.Control.Clients = &cli.ClientListReport{
			Schema:      1,
			ToolVersion: "1.0.0",
			Clients: []cli.ClientInfo{
				{Name: "element", Label: "Element Web", Delivery: "container", Enabled: true, Installed: true, Running: true, Healthy: true, Host: strPtr("element.example.com"), Port: 8080, Version: strPtr("v1.12.2")},
				{Name: "hydrogen", Label: "Hydrogen", Delivery: "container", Enabled: true, Installed: true, Running: true, Healthy: true, Host: strPtr("hydrogen.example.com"), Port: 8091, Version: strPtr("0.4.3")},
				{Name: "cinny", Label: "Cinny", Delivery: "container", Enabled: true, Installed: true, Running: true, Healthy: true, Host: strPtr("cinny.example.com"), Port: 8092, Version: strPtr("v4.3.0")},
				{Name: "sable", Label: "Sable", Delivery: "container", Enabled: false, Port: 8093},
				{Name: "schildichat", Label: "SchildiChat Web", Delivery: "container", Enabled: false, Port: 8094},
				{Name: "fluffychat", Label: "FluffyChat Web", Delivery: "container", Enabled: false, Port: 8095},
				{Name: "commet", Label: "Commet Web", Delivery: "static-bundle", Enabled: true, Installed: true, Running: true, Healthy: true, Host: strPtr("commet.example.com"), Port: 8096, Version: strPtr("0.8.0")},
				{Name: "wizardchat", Label: "WizardChat", Delivery: "container", Enabled: false, Port: 8097},
			},
		}
		return m.View(), nil

	case "topology":
		m := demoControlModel(version, schema, width, height)
		m.Control.ActiveTab = control.TabConfig
		m.Control.ConfigSub = 2
		m.Control.TopoCursor = 1 // synapse-worker-1 highlighted
		return m.View(), nil

	default:
		return "", fmt.Errorf("unknown --demo-render view %q (use: setup, bridges, dashboard, admin, updates, troubleshoot, clients, topology)", view)
	}
}

func demoControlModel(version string, schema *cli.SettingsSchema, width, height int) Model {
	state := &cli.ConfigState{
		Schema:             1,
		ConfigFile:         "./config.env",
		IntegrationsFile:   "./integrations.env",
		ConfigExists:       true,
		IntegrationsExists: true,
		DataDir:            "/srv/matrix/data",
		DataExists:         true,
		BackupDir:          "/srv/matrix/backups",
		Initialised:        true,
		SecretsEncrypted:   true,
		SecretsLocked:      false,
		RollbackGens: []cli.RollbackGen{
			{Name: "last-good", When: "2026-06-01T03:00:00Z"},
			{Name: "last-good.1", When: "2026-05-15T03:00:00Z"},
		},
		ConfigValues: map[string]string{
			"MATRIX_SERVER_NAME":     "example.com",
			"MATRIX_HOMESERVER_HOST": "matrix.example.com",
			"AUTH":                   "mas",
			"ENABLE_CALLS":           "true",
			"ENABLE_ELEMENT":         "true",
			"ENABLE_CINNY":           "true",
			"SYNAPSE_TOPOLOGY":       "balanced",
			"REDIS_MODE":             "auto",
		},
		IntegrationsValues: map[string]string{
			"BRIDGE_WHATSAPP":     "true",
			"BRIDGE_SIGNAL":       "true",
			"ENABLE_DRAUPNIR":     "true",
			"ENABLE_AI_BOT":       "true",
			"ENABLE_FETCHERY_BOT": "true",
			"ENABLE_MUSIC_BOT":    "true",
		},
	}
	m := NewWithState(nil, version, schema, state)
	m.Width = width
	m.Height = height
	m.Mode = ModeControl
	m.Control.Version = &cli.VersionInfo{Schema: 1, Version: "1.0.0", ConfigSchema: 1, StateSchema: 1, BackupFormat: 1}
	m.Control.Status = demoStatus()
	m.Control.TopologyStatus = demoTopologyStatus()
	m.Control.RedisStatus = demoRedisStatus()
	m.Control.TopologyDetails = demoTopologyDetails()
	m.Control.TopologyRecommend = demoTopologyRecommend()
	m.Control.UpgradeCheck = &cli.UpgradeCheckReport{Schema: 1, ToolVersion: "1.0.0", Compatible: true, Status: "up-to-date"}
	m.Control.UpdateCheck = &cli.UpdateCheckReport{
		Schema:   1,
		Updates:  1,
		Complete: true,
		Components: []cli.ComponentUpdate{
			{Name: "synapse", Current: strPtr("v1.148.0"), Available: strPtr("v1.149.0"), Update: true, Checked: true, Status: "update available"},
			{Name: "element", Current: strPtr("v1.12.2"), Available: strPtr("v1.12.2"), Update: false, Checked: true, Status: "current"},
		},
	}
	m.Control.UpdatePlan = &cli.UpdatePlanReport{
		Schema:                 1,
		ToolVersion:            "1.0.0",
		UpgradeCompatible:      true,
		WillUpdate:             true,
		UpdatesCount:           1,
		Complete:               true,
		AffectedServices:       []string{"synapse", "synapse-worker-1", "synapse-worker-2", "synapse-media-worker"},
		CoordinatedBackupStops: []string{"synapse", "mas", "bridge-whatsapp", "bridge-signal"},
		Downtime: cli.UpdatePlanDowntime{
			Expected:            true,
			Reason:              "Pre-update coordinated backup stops writers before recreating Synapse and workers.",
			BackupStopsServices: true,
			ServicesStopped:     []string{"synapse", "mas", "bridge-whatsapp", "bridge-signal"},
		},
		Components: []cli.UpdatePlanComponent{
			{Name: "synapse", Current: strPtr("v1.148.0"), Target: strPtr("v1.149.0"), UpdateAvailable: true, RollbackSafety: "warn-forward-db", Note: "update available"},
			{Name: "element", Current: strPtr("v1.12.2"), Target: strPtr("v1.12.2"), UpdateAvailable: false, RollbackSafety: "safe", Note: "current"},
			{Name: "valkey", Current: strPtr("8-alpine"), Target: strPtr("8-alpine"), UpdateAvailable: false, RollbackSafety: "safe", Note: "current"},
		},
	}
	m.Control.Backups = []cli.BackupArchive{
		{Name: "matrix-2026-06-01.tar.gz.age", Path: "/srv/matrix/backups/matrix-2026-06-01.tar.gz.age", SizeBytes: 412 * 1024 * 1024, ModTime: time.Date(2026, 6, 1, 3, 0, 0, 0, time.UTC), Encrypted: true},
	}
	return m
}

func demoSchema() *cli.SettingsSchema {
	return &cli.SettingsSchema{
		Schema:  1,
		Version: "1.0.0",
		Bridges: []cli.BridgeMeta{
			{Name: "whatsapp", Label: "WhatsApp", EnabledSetting: "BRIDGE_WHATSAPP", ComposeService: "bridge-whatsapp", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "signal", Label: "Signal", EnabledSetting: "BRIDGE_SIGNAL", ComposeService: "bridge-signal", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "telegram", Label: "Telegram", EnabledSetting: "BRIDGE_TELEGRAM", ComposeService: "bridge-telegram", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true, ExtraSettings: []string{"BRIDGE_TELEGRAM_API_ID", "BRIDGE_TELEGRAM_API_HASH"}, RequiredSettings: []string{"BRIDGE_TELEGRAM_API_ID"}, UserSecrets: []string{"BRIDGE_TELEGRAM_API_HASH"}},
			{Name: "discord", Label: "Discord", EnabledSetting: "BRIDGE_DISCORD", ComposeService: "bridge-discord", Encryption: "discord", DoublePuppet: true, Relay: false, History: true, HistoryRecent: false, UsersAdmins: true},
			{Name: "slack", Label: "Slack", EnabledSetting: "BRIDGE_SLACK", ComposeService: "bridge-slack", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "gmessages", Label: "Google Messages", EnabledSetting: "BRIDGE_GMESSAGES", ComposeService: "bridge-gmessages", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "gvoice", Label: "Google Voice", EnabledSetting: "BRIDGE_GVOICE", ComposeService: "bridge-gvoice", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "meta", Label: "Facebook Messenger", EnabledSetting: "BRIDGE_META", ComposeService: "bridge-meta", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "twitter", Label: "Twitter / X", EnabledSetting: "BRIDGE_TWITTER", ComposeService: "bridge-twitter", Encryption: "unsupported", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "bluesky", Label: "Bluesky", EnabledSetting: "BRIDGE_BLUESKY", ComposeService: "bridge-bluesky", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "linkedin", Label: "LinkedIn", EnabledSetting: "BRIDGE_LINKEDIN", ComposeService: "bridge-linkedin", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "imessage", Label: "iMessage", EnabledSetting: "BRIDGE_IMESSAGE", ComposeService: "bridge-imessage", Encryption: "unsupported", DoublePuppet: false, Relay: false, History: true, HistoryRecent: true, UsersAdmins: false, ExtraSettings: []string{"BRIDGE_IMESSAGE_USER", "BRIDGE_IMESSAGE_BLUEBUBBLES_URL", "BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD"}, RequiredSettings: []string{"BRIDGE_IMESSAGE_USER", "BRIDGE_IMESSAGE_BLUEBUBBLES_URL"}, UserSecrets: []string{"BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD"}},
			{Name: "irc", Label: "IRC (Heisenbridge)", EnabledSetting: "BRIDGE_IRC", ComposeService: "bridge-irc", Encryption: "unsupported", DoublePuppet: false, Relay: false, History: false, HistoryRecent: false, UsersAdmins: false, ExtraSettings: []string{"BRIDGE_IRC_OWNER", "BRIDGE_IRC_PORT", "BRIDGE_IRC_IDENTD"}},
			{Name: "steam", Label: "Steam", EnabledSetting: "BRIDGE_STEAM", ComposeService: "bridge-steam", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "email", Label: "Email (Postmoogle)", EnabledSetting: "BRIDGE_EMAIL", ComposeService: "bridge-email", Encryption: "native", DoublePuppet: false, Relay: false, History: false, HistoryRecent: false, UsersAdmins: false, ExtraSettings: []string{"BRIDGE_EMAIL_ADMINS", "BRIDGE_EMAIL_DOMAIN", "BRIDGE_EMAIL_SMTP_PORT", "BRIDGE_EMAIL_MAX_SIZE", "BRIDGE_EMAIL_RELAY_HOST", "BRIDGE_EMAIL_RELAY_PORT", "BRIDGE_EMAIL_RELAY_USERNAME", "BRIDGE_EMAIL_RELAY_PASSWORD"}, UserSecrets: []string{"BRIDGE_EMAIL_RELAY_PASSWORD"}, UnsupportedAuth: []string{"mas"}},
		},
		Services: []cli.ServiceMeta{
			{Name: "hookshot", Label: "Hookshot (Webhooks/Forges)", Category: "webhooks", File: "integrations", EnabledSetting: "ENABLE_WEBHOOKS", ComposeService: "hookshot", HostSetting: "WEBHOOKS_HOST", PortSetting: "WEBHOOKS_PORT", DefaultPort: intPtr(8084), DefaultHostPrefix: "hooks", RequiredSettings: []string{"WEBHOOKS_HOST"}, ConditionalRequired: []cli.ConditionalReq{{WhenKey: "WEBHOOKS_GITHUB", WhenValues: []string{"true"}, Setting: "WEBHOOKS_GITHUB_APP_ID"}, {WhenKey: "WEBHOOKS_GITLAB", WhenValues: []string{"true"}, Setting: "WEBHOOKS_GITLAB_URL"}}, ExtraSettings: []string{"WEBHOOKS_HOST", "WEBHOOKS_PORT", "WEBHOOKS_GITHUB", "WEBHOOKS_GITHUB_APP_ID", "WEBHOOKS_GITLAB", "WEBHOOKS_GITLAB_URL"}, UserSecrets: []string{"WEBHOOKS_GITHUB_WEBHOOK_SECRET", "WEBHOOKS_GITHUB_OAUTH_SECRET", "WEBHOOKS_GITLAB_WEBHOOK_SECRET", "WEBHOOKS_JIRA_WEBHOOK_SECRET", "WEBHOOKS_JIRA_OAUTH_SECRET"}, GuideKey: "forge:github"},
			{Name: "draupnir", Label: "Draupnir Moderation Bot", Category: "moderation", File: "integrations", EnabledSetting: "ENABLE_DRAUPNIR", ComposeService: "draupnir", UnsupportedAuth: []string{"mas"}, ExtraSettings: []string{"DRAUPNIR_USERNAME", "DRAUPNIR_MANAGEMENT_ROOM", "DRAUPNIR_PROTECT_ALL_JOINED", "DRAUPNIR_AUTOJOIN"}, GuideKey: "eco:draupnir"},
			{Name: "sygnal", Label: "Sygnal Push Gateway", Category: "push", File: "server", EnabledSetting: "ENABLE_SYGNAL", ComposeService: "sygnal", HostSetting: "SYGNAL_HOST", PortSetting: "SYGNAL_PORT", DefaultPort: intPtr(8088), DefaultHostPrefix: "push", RequiredSettings: []string{"SYGNAL_HOST"}, ExtraSettings: []string{"SYGNAL_HOST", "SYGNAL_PORT"}, GuideKey: "eco:sygnal"},
			{Name: "ntfy", Label: "ntfy UnifiedPush Server", Category: "push", File: "server", EnabledSetting: "ENABLE_NTFY", ComposeService: "ntfy", HostSetting: "NTFY_HOST", PortSetting: "NTFY_PORT", DefaultPort: intPtr(8089), DefaultHostPrefix: "ntfy", RequiredSettings: []string{"NTFY_HOST"}, ExtraSettings: []string{"NTFY_HOST", "NTFY_PORT", "NTFY_AUTH_DEFAULT_ACCESS"}, GuideKey: "eco:ntfy"},
			{Name: "maubot", Label: "Maubot Bot Host", Category: "bots", File: "integrations", EnabledSetting: "ENABLE_MAUBOT", ComposeService: "maubot", HostSetting: "MAUBOT_HOST", PortSetting: "MAUBOT_PORT", DefaultPort: intPtr(8090), DefaultHostPrefix: "maubot", RequiredSettings: []string{"MAUBOT_HOST"}, ExtraSettings: []string{"MAUBOT_HOST", "MAUBOT_PORT", "MAUBOT_ADMIN_USER"}, GuideKey: "eco:maubot"},
			{Name: "forgejo_bot", Label: "Forgejo Bot (Maubot)", Category: "bots", File: "integrations", EnabledSetting: "ENABLE_FORGEJO_BOT", RequiredSettings: []string{"FORGEJO_URL", "FORGEJO_OAUTH_CLIENT_ID"}, RequiresSettings: []string{"ENABLE_MAUBOT"}, ExtraSettings: []string{"FORGEJO_URL", "FORGEJO_OAUTH_CLIENT_ID"}, UserSecrets: []string{"FORGEJO_OAUTH_CLIENT_SECRET"}, GuideKey: "eco:maubot"},
			{Name: "ai_bot", Label: "Baibot AI Chatbot", Category: "ai", File: "integrations", EnabledSetting: "ENABLE_AI_BOT", ComposeService: "baibot", RequiredSettings: []string{"AI_BOT_MODEL"}, ConditionalRequired: []cli.ConditionalReq{{WhenKey: "AI_BOT_PROVIDER", WhenValues: []string{"ollama", "openai-compatible"}, Setting: "AI_BOT_BASE_URL"}}, UnsupportedAuth: []string{"mas"}, RequiresPasswords: true, ExtraSettings: []string{"AI_BOT_USERNAME", "AI_BOT_PROVIDER", "AI_BOT_BASE_URL", "AI_BOT_MODEL", "AI_BOT_ALLOWED_USERS"}, UserSecrets: []string{"AI_BOT_API_KEY"}, GuideKey: "eco:baibot"},
			{Name: "fetchery_bot", Label: "Fetchery Matrix Bot", Category: "bots", File: "integrations", EnabledSetting: "ENABLE_FETCHERY_BOT", ComposeService: "fetchery-bot", PortSetting: "FETCHERY_BOT_WEBHOOK_PORT", DefaultPort: intPtr(8098), RequiredSettings: []string{"FETCHERY_URL"}, ExtraSettings: []string{"FETCHERY_BOT_USERNAME", "FETCHERY_URL", "FETCHERY_PUBLIC_URL", "FETCHERY_NETWORK", "FETCHERY_BOT_AUTO_JOIN", "FETCHERY_BOT_WEBHOOK_PORT"}, UserSecrets: []string{"FETCHERY_GUEST_TOKEN"}, MasRequiredSecrets: []string{"FETCHERY_BOT_ACCESS_TOKEN"}, GuideKey: "eco:fetchery"},
			{Name: "music_bot", Label: "Matrix Music Bot", Category: "bots", File: "integrations", EnabledSetting: "ENABLE_MUSIC_BOT", ComposeService: "music-bot", RequiresSettings: []string{"ENABLE_CALLS"}, ExtraSettings: []string{"MUSIC_BOT_USERNAME", "MUSIC_BOT_AUTO_ACCEPT_INVITES", "MUSIC_BOT_CACHE_MAX_MB", "MUSIC_BOT_MEDIA_NETWORK", "MUSIC_BOT_ADMIN_USERS", "MUSIC_BOT_REQUEST_POLICY", "MUSIC_BOT_CONTROL_POLICY"}, MasRequiredSecrets: []string{"MUSIC_BOT_ACCESS_TOKEN"}, GuideKey: "eco:music"},
		},
	}
}

func demoStatus() *cli.StatusReport {
	freePct := 68
	ageDays := 1
	enc := true
	saved := true
	const gib = int64(1024 * 1024 * 1024)
	return &cli.StatusReport{
		Schema:      1,
		ToolVersion: "1.0.0",
		ServerName:  "example.com",
		Ready:       true,
		Services: []cli.ServiceStatus{
			{Name: "synapse", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("v1.148.0"), CPUPercent: f64Ptr(3.2), MemUsage: strPtr("380MiB"), MemLimit: strPtr("2GiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "synapse-worker-1", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("v1.148.0"), CPUPercent: f64Ptr(1.8), MemUsage: strPtr("240MiB"), MemLimit: strPtr("1GiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "synapse-media-wkr", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("v1.148.0"), CPUPercent: f64Ptr(0.9), MemUsage: strPtr("195MiB"), MemLimit: strPtr("1GiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "valkey", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("8-alpine"), CPUPercent: f64Ptr(0.4), MemUsage: strPtr("42MiB"), MemLimit: strPtr("256MiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "postgres", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("17-alpine"), CPUPercent: f64Ptr(2.1), MemUsage: strPtr("310MiB"), MemLimit: strPtr("2GiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "mas", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("0.15.0"), CPUPercent: f64Ptr(0.5), MemUsage: strPtr("68MiB"), MemLimit: strPtr("512MiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "element", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("v1.12.2"), CPUPercent: f64Ptr(0.1), MemUsage: strPtr("18MiB"), MemLimit: strPtr("128MiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "cinny", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("v4.3.0"), CPUPercent: f64Ptr(0.1), MemUsage: strPtr("14MiB"), MemLimit: strPtr("128MiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "bridge-whatsapp", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("v0.2602.0"), CPUPercent: f64Ptr(0.6), MemUsage: strPtr("84MiB"), MemLimit: strPtr("512MiB"), UptimeSeconds: i64Ptr(432000)},
			{Name: "draupnir", State: "running", Ready: true, Health: strPtr("healthy"), Version: strPtr("v2.5.0"), CPUPercent: f64Ptr(0.3), MemUsage: strPtr("92MiB"), MemLimit: strPtr("512MiB"), UptimeSeconds: i64Ptr(432000)},
		},
		SignIn:  cli.SignInStatus{Auth: "mas", Provider: true, Passwords: true},
		Secrets: cli.SecretsStatus{Encrypted: true, Locked: false, Saved: &saved},
		Backup: &cli.BackupStatus{
			LastAt:    strPtr("2026-06-01T03:00:00Z"),
			LastKind:  strPtr("live"),
			AgeDays:   &ageDays,
			Encrypted: &enc,
		},
		FileSystems: []cli.FileSystemEntry{
			{Roles: []string{"DATA_DIR", "BACKUP_DIR"}, Path: "/srv/matrix/data", FreePercent: &freePct},
		},
		Storage: &cli.StorageBreakdown{
			DataDir:    cli.StorageEntry{Path: strPtr("/srv/matrix/data"), UsedBytes: i64Ptr(32 * gib), AvailBytes: i64Ptr(68 * gib), TotalBytes: i64Ptr(100 * gib), FreePercent: intPtr(68)},
			MediaDir:   cli.StorageEntry{Path: strPtr("/srv/matrix/media"), UsedBytes: i64Ptr(118 * gib), AvailBytes: i64Ptr(382 * gib), TotalBytes: i64Ptr(500 * gib), FreePercent: intPtr(76)},
			BackupDir:  cli.StorageEntry{Path: strPtr("/srv/matrix/backups"), UsedBytes: i64Ptr(44 * gib), AvailBytes: i64Ptr(156 * gib), TotalBytes: i64Ptr(200 * gib), FreePercent: intPtr(78)},
			DockerRoot: cli.StorageEntry{Path: strPtr("/var/lib/docker"), UsedBytes: i64Ptr(24 * gib), AvailBytes: i64Ptr(76 * gib), TotalBytes: i64Ptr(100 * gib), FreePercent: intPtr(76)},
		},
	}
}

func strPtr(s string) *string  { return &s }
func intPtr(v int) *int        { return &v }
func i64Ptr(v int64) *int64    { return &v }
func f64Ptr(v float64) *float64 { return &v }
func boolPtr(v bool) *bool     { return &v }

func demoTopologyStatus() *cli.TopologyStatusResult {
	return &cli.TopologyStatusResult{
		Schema:                   1,
		ToolVersion:              "1.0.0",
		OK:                       true,
		ConfiguredTopology:       "balanced",
		Origin:                   "preset",
		OriginPreset:             strPtr("balanced"),
		RunningTopology:          "balanced",
		DriftDetected:            false,
		PresetRevisionConfigured: "1.0.0-1",
		PresetRevisionRegistry:   "1.0.0-1",
		PresetRevisionAvailable:  false,
		WorkerCount:              6,
		Workers: []cli.TopologyWorkerRuntime{
			{Name: "synapse", Role: "main", App: "synapse.app.homeserver", State: "running", Ready: true, Health: strPtr("healthy"), RestartCount: 0, UptimeSeconds: i64Ptr(432000), CPUPercent: f64Ptr(3.2), MemUsage: strPtr("380MiB"), MemLimit: strPtr("2GiB"), MemPercent: f64Ptr(18.6)},
			{Name: "synapse-worker-1", Role: "generic", App: "synapse.app.generic_worker", State: "running", Ready: true, Health: strPtr("healthy"), RestartCount: 0, UptimeSeconds: i64Ptr(432000), CPUPercent: f64Ptr(1.8), MemUsage: strPtr("240MiB"), MemLimit: strPtr("1GiB"), MemPercent: f64Ptr(23.4)},
			{Name: "synapse-worker-2", Role: "generic", App: "synapse.app.generic_worker", State: "running", Ready: true, Health: strPtr("healthy"), RestartCount: 0, UptimeSeconds: i64Ptr(432000), CPUPercent: f64Ptr(1.6), MemUsage: strPtr("228MiB"), MemLimit: strPtr("1GiB"), MemPercent: f64Ptr(22.3)},
			{Name: "synapse-federation-sender-1", Role: "federation_sender", App: "synapse.app.generic_worker", State: "running", Ready: true, Health: strPtr("healthy"), RestartCount: 0, UptimeSeconds: i64Ptr(432000), CPUPercent: f64Ptr(1.1), MemUsage: strPtr("185MiB"), MemLimit: strPtr("1GiB"), MemPercent: f64Ptr(18.1)},
			{Name: "synapse-event-persister-1", Role: "event_persister", App: "synapse.app.generic_worker", State: "running", Ready: true, Health: strPtr("healthy"), RestartCount: 0, UptimeSeconds: i64Ptr(432000), CPUPercent: f64Ptr(2.4), MemUsage: strPtr("295MiB"), MemLimit: strPtr("1GiB"), MemPercent: f64Ptr(28.8)},
			{Name: "synapse-media-worker", Role: "media", App: "synapse.app.media_repository", State: "running", Ready: true, Health: strPtr("healthy"), RestartCount: 0, UptimeSeconds: i64Ptr(432000), CPUPercent: f64Ptr(0.9), MemUsage: strPtr("195MiB"), MemLimit: strPtr("1GiB"), MemPercent: f64Ptr(19.0)},
			{Name: "synapse-background-worker", Role: "background", App: "synapse.app.generic_worker", State: "running", Ready: true, Health: strPtr("healthy"), RestartCount: 0, UptimeSeconds: i64Ptr(432000), CPUPercent: f64Ptr(0.5), MemUsage: strPtr("164MiB"), MemLimit: strPtr("1GiB"), MemPercent: f64Ptr(16.0)},
		},
		Replication: cli.TopologyReplicationStatus{
			Checked:      true,
			OK:           boolPtr(true),
			Main9093OK:   boolPtr(true),
			WorkersOK:    6,
			WorkersTotal: 6,
		},
		PGConnections: cli.TopologyPgStatus{
			MaxConnections: intPtr(120),
			Active:         intPtr(48),
			ProjectedMax:   81,
			Source:         "measured",
		},
		Redis: cli.TopologyRedisSummary{
			Mode:             "managed",
			LifecycleManaged: true,
			RequiredBy:       []string{"synapse-workers"},
			Reachable:        boolPtr(true),
			TLSEnabled:       false,
			LatencyMS:        f64Ptr(0.4),
		},
	}
}

func demoRedisStatus() *cli.RedisStatusResult {
	return &cli.RedisStatusResult{
		Schema:           1,
		ToolVersion:      "1.0.0",
		OK:               true,
		Mode:             "managed",
		ConfiguredMode:   "auto",
		RequiredBy:       []string{"synapse-workers"},
		LifecycleManaged: true,
		Host:             strPtr("valkey"),
		Port:             intPtr(6379),
		Persistence:      strPtr("none"),
		MaxmemorySetting: strPtr("256m"),
		ServerKind:       strPtr("valkey"),
		Version:          strPtr("8.0.2"),
		Reachable:        boolPtr(true),
		AuthOK:           boolPtr(true),
		PubSubOK:         boolPtr(true),
		LatencyMS:        f64Ptr(0.4),
		UsedMemoryBytes:  i64Ptr(42 * 1024 * 1024),
		MaxmemoryBytes:   i64Ptr(256 * 1024 * 1024),
		MaxmemoryPolicy:  strPtr("noeviction"),
		ConnectedClients: intPtr(14),
	}
}

func demoTopologyDetails() *cli.TopologyDetailsResult {
	return &cli.TopologyDetailsResult{
		Schema:      1,
		ToolVersion: "1.0.0",
		OK:          true,
		Topology: cli.TopologyDetailsMeta{
			ID:                "balanced",
			Origin:            "preset",
			Revision:          "1.0.0-1",
			StreamWritersMode: "auto",
			WorkersEnabled:    true,
			WorkerCount:       6,
		},
		Roles: cli.TopologyRoles{
			Generic:          2,
			FederationSender: 1,
			EventPersister:   1,
			Media:            1,
			Background:       1,
		},
		Redis: cli.TopologyDetailsRedis{
			Required:         true,
			RequiredBy:       []string{"synapse-workers"},
			Mode:             "managed",
			ConfiguredMode:   "auto",
			LifecycleManaged: true,
			Host:             strPtr("valkey"),
			Port:             intPtr(6379),
			Persistence:      strPtr("none"),
		},
		Database: cli.TopologyDetailsDatabase{
			Mode:                  "bundled",
			CPMin:                 5,
			CPMax:                 8,
			SynapseProcessCount:   7,
			ProjectedSynapseConns: 56,
			ProjectedTotalConns:   81,
			Budget: cli.TopologyPgBudget{
				SynapseMain: 8,
				Workers:     48,
				MAS:         10,
				Bridges:     5,
				Reserve:     10,
				Total:       81,
			},
		},
		Services: []cli.TopologyDetailsService{
			{Name: "synapse", Role: "main", WorkerName: "main", App: "synapse.app.homeserver", HealthPort: 8008, ReplicationPort: intPtr(9093), MountsMedia: true, ConfigFile: "synapse/homeserver.yaml"},
			{Name: "synapse-worker-1", Role: "generic", WorkerName: "generic_worker_1", App: "synapse.app.generic_worker", HealthPort: 8083, ReplicationPort: intPtr(9093), ConfigFile: "workers/generic_worker_1.yaml"},
			{Name: "synapse-worker-2", Role: "generic", WorkerName: "generic_worker_2", App: "synapse.app.generic_worker", HealthPort: 8083, ReplicationPort: intPtr(9093), ConfigFile: "workers/generic_worker_2.yaml"},
			{Name: "synapse-event-persister-1", Role: "event_persister", WorkerName: "event_persister_1", App: "synapse.app.generic_worker", HealthPort: 8086, ReplicationPort: intPtr(9093), ConfigFile: "workers/event_persister_1.yaml"},
			{Name: "synapse-media-worker", Role: "media", WorkerName: "media_repository", App: "synapse.app.media_repository", HealthPort: 8085, ReplicationPort: intPtr(9093), MountsMedia: true, ConfigFile: "workers/media_repository.yaml"},
		},
		StreamWriters: map[string][]string{
			"events":       {"event_persister_1"},
			"receipts":     {"event_persister_1"},
			"account_data": {"background_worker"},
			"presence":     {"background_worker"},
		},
	}
}

func demoTopologyRecommend() *cli.TopologyRecommendResult {
	const gib = int64(1024 * 1024 * 1024)
	return &cli.TopologyRecommendResult{
		Schema:      1,
		ToolVersion: "1.0.0",
		OK:          true,
		Hardware: cli.HardwareInfo{
			LogicalCPUs:       intPtr(8),
			PhysicalCores:     intPtr(4),
			DetectedCPUs:      f64Ptr(8),
			CPUSource:         "measured",
			TotalRAMBytes:     i64Ptr(16 * gib),
			AvailableRAMBytes: i64Ptr(11 * gib),
			RAMSource:         "measured",
		},
		Recommendation: cli.TopologyRecommendation{
			PresetID:         "balanced",
			PresetName:       "Balanced Community",
			Confidence:       "high",
			Reasons:          []string{"Mixed community workload fits balanced separation"},
			WorkerCount:      6,
			RequiresRedis:    true,
			EstCPUCores:      6,
			EstRAMMiBMin:     3072,
			EstRAMMiBMax:     6144,
			EstRedisRAMMiB:   256,
			ProjectedPGConns: 81,
		},
	}
}
