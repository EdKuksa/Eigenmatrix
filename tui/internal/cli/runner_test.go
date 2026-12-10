package cli

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestJSONContractDecoders(t *testing.T) {
	statusJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "server_name": "mx-test.internal",
	  "ready": false, "exit_code": 3, "busy": false,
	  "services": [{"name":"synapse","state":"running","ready":true,"health":"healthy","version":"v1.148.0"}],
	  "bridges": [{"name":"whatsapp","enabled":true,"state":"running","ready":true,"problem":null}],
	  "endpoints": [{"name":"homeserver","url":"http://127.0.0.1:8008/_matrix/client/versions","code":"200"}],
	  "sign_in": {"auth":"synapse","provider":false,"passwords":true,"emergency":false},
	  "secrets": {"encrypted":true,"locked":false,"saved":true},
	  "backup": {"last_at":"2026-06-01T00:00:00Z","last_kind":"live","age_days":2,"stale":false,"encrypted":true,"last_failed":false,"failed_at":null,"verify":{"last_at":"2026-06-01T01:00:00Z","mode":"full","archive":"a.tar.gz.age","age_days":2,"last_failed":false},"drill":{"last_at":null,"archive":null,"age_days":null,"status":null,"last_failed":false}},
	  "media": {"path":"/srv/data/synapse/media","separate":false,"present":true},
	  "file_systems": [{"roles":["DATA_DIR"],"path":"/srv/data","mount":"/","size_bytes":100000,"free_bytes":50000,"free_percent":50}]
	}`
	var st StatusReport
	if err := json.Unmarshal([]byte(statusJSON), &st); err != nil {
		t.Fatalf("decode StatusReport: %v", err)
	}
	if st.ServerName != "mx-test.internal" || st.ExitCode != 3 || len(st.Services) != 1 || st.Backup == nil || st.Backup.Verify == nil {
		t.Fatalf("unexpected decoded StatusReport: %+v", st)
	}

	doctorJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "ok": false, "exit_code": 1,
	  "counts": {"ok": 10, "fail": 1, "hint": 2, "note": 1, "skip": 0},
	  "checks": [{"section":"storage","id":"data-dir-durable","state":"fail","message":"DATA_DIR is on tmpfs"}]
	}`
	var doc DoctorReport
	if err := json.Unmarshal([]byte(doctorJSON), &doc); err != nil {
		t.Fatalf("decode DoctorReport: %v", err)
	}
	if doc.Counts.Fail != 1 || len(doc.Checks) != 1 || doc.Checks[0].ID != "data-dir-durable" {
		t.Fatalf("unexpected decoded DoctorReport: %+v", doc)
	}

	planJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "ok": true, "exit_code": 0,
	  "changes": true, "network_change": false,
	  "services": [{"name":"synapse","action":"restarts","reasons":["config changed"],"old_image":"img:1","new_image":"img:1"}],
	  "files": [{"path":"synapse/homeserver.yaml","status":"changed","live_served":false}],
	  "secrets_to_generate": [], "image_lookups": [],
	  "diffs": [{"path":"synapse/homeserver.yaml","status":"changed","diff":"--- a\n+++ b\n"}]
	}`
	var plan PlanReport
	if err := json.Unmarshal([]byte(planJSON), &plan); err != nil {
		t.Fatalf("decode PlanReport: %v", err)
	}
	if !plan.Changes || len(plan.Services) != 1 || len(plan.Diffs) != 1 {
		t.Fatalf("unexpected decoded PlanReport: %+v", plan)
	}

	updJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "updates": 1, "complete": true, "exit_code": 0,
	  "components": [{"name":"synapse","current":"v1.148.0","available":"v1.149.0","update":true,"checked":true,"status":"update available"}]
	}`
	var upd UpdateCheckReport
	if err := json.Unmarshal([]byte(updJSON), &upd); err != nil {
		t.Fatalf("decode UpdateCheckReport: %v", err)
	}
	if upd.Updates != 1 || len(upd.Components) != 1 || !upd.Components[0].Update {
		t.Fatalf("unexpected decoded UpdateCheckReport: %+v", upd)
	}
}

func TestMilestone1To6JSONDecoders(t *testing.T) {
	// version --json
	var ver VersionInfo
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "version": "1.0.0", "commit": "abc1234",
	  "config_schema": 1, "state_schema": 1, "backup_format": 1,
	  "min_upgrade_from": "1.0.0", "supported_postgres_majors": [17, 18], "installed_version": "1.0.0"
	}`), &ver); err != nil || ver.Version != "1.0.0" || len(ver.SupportedPostgresMajors) != 2 {
		t.Fatalf("VersionInfo decode failed: err=%v ver=%+v", err, ver)
	}

	// upgrade-check --json
	var uc UpgradeCheckReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "tool_version": "1.0.0", "compatible": true, "status": "up-to-date", "exit_code": 0,
	  "current_release": {"version":"1.0.0","config_schema":1,"state_schema":1,"backup_format":1,"min_upgrade_from":"1.0.0","supported_postgres_majors":[17,18]},
	  "installed": {"version":"1.0.0","config_schema":1,"state_schema":1,"backup_format":1,"postgres_major":"17","synapse_version":"v1.148.0","updated_at":"2026-06-01T00:00:00Z"},
	  "min_upgrade_from": "1.0.0",
	  "checks": [{"id":"config-schema","state":"ok","message":"matches"}],
	  "remediation": null
	}`), &uc); err != nil || !uc.Compatible || uc.Installed == nil || len(uc.Checks) != 1 {
		t.Fatalf("UpgradeCheckReport decode failed: err=%v uc=%+v", err, uc)
	}

	// update --plan --json
	var up UpdatePlanReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "tool_version": "1.0.0", "exit_code": 0, "upgrade_compatible": true,
	  "will_update": true, "updates_count": 1, "complete": true,
	  "components": [{"name":"synapse","current":"v1.148.0","target":"v1.149.0","update_available":true,"source":"components.lock","affected_services":["synapse","synapse-worker-1"],"rollback_safety":"warn-forward-db","note":"update available"}],
	  "affected_services": ["synapse","synapse-worker-1"],
	  "coordinated_backup_stops": ["synapse","mas"],
	  "downtime": {"expected":true,"reason":"Pre-update coordinated backup","backup_stops_services":true,"services_stopped":["synapse","mas"]}
	}`), &up); err != nil || !up.WillUpdate || !up.Downtime.Expected || len(up.Components) != 1 {
		t.Fatalf("UpdatePlanReport decode failed: err=%v up=%+v", err, up)
	}

	// status --json --stats
	var st StatusReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "tool_version": "1.0.0", "server_name": "mx-test.internal", "ready": true, "exit_code": 0, "busy": false,
	  "services": [{"name":"synapse","state":"running","ready":true,"health":"healthy","version":"v1.148.0","cpu_percent":2.5,"mem_usage":"320MiB","mem_limit":"2GiB","mem_percent":15.6,"uptime_seconds":86400}],
	  "storage": {
	    "data_dir": {"path":"/srv/data","used_bytes":1000,"avail_bytes":9000,"total_bytes":10000,"free_percent":90},
	    "media_dir": {"path":"/srv/media","used_bytes":2000,"avail_bytes":8000,"total_bytes":10000,"free_percent":80},
	    "backup_dir": {"path":"/srv/backups","used_bytes":3000,"avail_bytes":7000,"total_bytes":10000,"free_percent":70},
	    "docker_root": {"path":"/var/lib/docker","used_bytes":4000,"avail_bytes":6000,"total_bytes":10000,"free_percent":60}
	  }
	}`), &st); err != nil || st.Storage == nil || st.Services[0].CPUPercent == nil || *st.Services[0].CPUPercent != 2.5 {
		t.Fatalf("StatusReport --stats decode failed: err=%v st=%+v", err, st)
	}

	// client list --json
	var cl ClientListReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "tool_version": "1.0.0",
	  "clients": [{"name":"cinny","label":"Cinny","delivery":"container","enabled":true,"installed":true,"running":true,"healthy":true,"host":"cinny.mx-test.internal","port":8092,"proxy_target":"http://127.0.0.1:8092","version":"v4.3.0","image":"ghcr.io/cinnyapp/cinny:v4.3.0"}]
	}`), &cl); err != nil || len(cl.Clients) != 1 || cl.Clients[0].Port != 8092 {
		t.Fatalf("ClientListReport decode failed: err=%v cl=%+v", err, cl)
	}

	// bridge health --json
	var bh BridgeHealthReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1,
	  "bridges": [{"name":"whatsapp","family":"mautrix-go","service":"bridge-whatsapp","enabled":true,"running":true,"health":"healthy","ping_ok":true,"ping_ms":14,"ping_error":null,"encryption":"on","registration_ok":true}]
	}`), &bh); err != nil || len(bh.Bridges) != 1 || !bh.Bridges[0].PingOK || *bh.Bridges[0].PingMS != 14 {
		t.Fatalf("BridgeHealthReport decode failed: err=%v bh=%+v", err, bh)
	}

	// user devices --json
	var ud UserDevicesReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "user_id": "@alice:mx-test.internal",
	  "devices": [{"device_id":"DEV123","display_name":"Element Web","last_seen_ip":"192.0.2.5","last_seen_ts":1717200000000,"last_seen_user_agent":"Mozilla/5.0"}]
	}`), &ud); err != nil || len(ud.Devices) != 1 || ud.Devices[0].DeviceID != "DEV123" {
		t.Fatalf("UserDevicesReport decode failed: err=%v ud=%+v", err, ud)
	}

	// room list / show --json
	var rl RoomListReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "total_rooms": 1,
	  "rooms": [{"room_id":"!abc:mx-test.internal","name":"General","canonical_alias":"#general:mx-test.internal","joined_members":5,"joined_local_members":3,"version":"11","creator":"@alice:mx-test.internal","encryption":"m.megolm.v1.aes-sha2","federatable":true,"public":false}]
	}`), &rl); err != nil || rl.TotalRooms != 1 || len(rl.Rooms) != 1 {
		t.Fatalf("RoomListReport decode failed: err=%v rl=%+v", err, rl)
	}
	var rd RoomDetailReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "room_id": "!abc:mx-test.internal", "name": "General", "blocked": false, "joined_members": 2, "joined_local_members": 2, "members": ["@alice:mx-test.internal","@bob:mx-test.internal"]
	}`), &rd); err != nil || len(rd.Members) != 2 {
		t.Fatalf("RoomDetailReport decode failed: err=%v rd=%+v", err, rd)
	}

	// report list / show --json
	var rpl ReportListReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "total": 1,
	  "reports": [{"id":42,"received_ts":1717200000000,"room_id":"!abc:mx-test.internal","event_id":"$ev1","user_id":"@bob:mx-test.internal","sender":"@spam:remote.invalid","reason":"spam","score":-100,"name":"General"}]
	}`), &rpl); err != nil || len(rpl.Reports) != 1 || rpl.Reports[0].ID != 42 {
		t.Fatalf("ReportListReport decode failed: err=%v rpl=%+v", err, rpl)
	}
	var rpd ReportDetailReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "id": 42, "room_id": "!abc:mx-test.internal", "reason": "spam", "event_json": {"type":"m.room.message","content":{"body":"spam text"}}
	}`), &rpd); err != nil || rpd.ID != 42 || rpd.EventJSON["type"] != "m.room.message" {
		t.Fatalf("ReportDetailReport decode failed: err=%v rpd=%+v", err, rpd)
	}

	// media list --json
	var ml MediaListReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "scope": "user", "target": "@alice:mx-test.internal",
	  "media": [{"media_id":"abc123","media_type":"image/png","media_length":4096,"upload_name":"pic.png","created_ts":1717200000000,"quarantined_by":null,"safe_from_quarantine":true}]
	}`), &ml); err != nil || len(ml.Media) != 1 || ml.Media[0].SafeFromQuarantine == nil || !*ml.Media[0].SafeFromQuarantine {
		t.Fatalf("MediaListReport decode failed: err=%v ml=%+v", err, ml)
	}

	// federation list / show --json
	var fl FederationListReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "total": 1,
	  "destinations": [{"destination":"remote.invalid","retry_last_ts":1717200000000,"retry_interval":600000,"failure_ts":1717100000000,"last_successful_stream_ordering":123}]
	}`), &fl); err != nil || len(fl.Destinations) != 1 || fl.Destinations[0].FailureTS == nil {
		t.Fatalf("FederationListReport decode failed: err=%v fl=%+v", err, fl)
	}
	var fd FederationDetailReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1, "destination": "remote.invalid", "retry_last_ts": 0, "retry_interval": 0, "failure_ts": null, "last_successful_stream_ordering": 99
	}`), &fd); err != nil || fd.Destination != "remote.invalid" {
		t.Fatalf("FederationDetailReport decode failed: err=%v fd=%+v", err, fd)
	}

	// stats --json
	var ss ServerStatsReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1,
	  "users": {"total": 12, "media_users": 5},
	  "rooms": {"total": 34},
	  "media": {"total_count": 120, "total_bytes": 52428800},
	  "federation": {"destinations": 18, "failing": 2}
	}`), &ss); err != nil || ss.Users.Total != 12 || ss.Federation.Failing != 2 {
		t.Fatalf("ServerStatsReport decode failed: err=%v ss=%+v", err, ss)
	}

	// troubleshoot --json
	var tr TroubleshootReport
	if err := json.Unmarshal([]byte(`{
	  "schema": 1,
	  "dns": [{"host":"matrix.mx-test.internal","role":"homeserver","resolved":true,"addresses":["192.0.2.10"]}],
	  "federation": {"enabled":true,"wellknown_ok":true,"version_ok":true,"keys_ok":true,"detail":"all federation endpoints responded"},
	  "certificates": [{"host":"matrix.mx-test.internal","ok":true,"subject":"CN=matrix.mx-test.internal","issuer":"CN=R11","not_after":"Aug 15 00:00:00 2026 GMT","days_remaining":75,"error":null}],
	  "recent_errors": [{"service":"synapse","lines":["ERROR sample line"]}]
	}`), &tr); err != nil || len(tr.DNS) != 1 || len(tr.Certificates) != 1 || *tr.Certificates[0].DaysRemaining != 75 {
		t.Fatalf("TroubleshootReport decode failed: err=%v tr=%+v", err, tr)
	}
}

func TestSanitizeTerminalAndValidators(t *testing.T) {
	dirty := "Hello \x1b[31mRED\x1b[0m \x1b]0;PWNED TITLE\x07\x1b]52;c;YmFk\x1b\\\x9b2JWorld\x00\x07!\nLine2"
	clean := SanitizeTerminal(dirty)
	if strings.Contains(clean, "\x1b") || strings.Contains(clean, "PWNED") || strings.Contains(clean, "YmFk") || strings.Contains(clean, "\x00") || strings.Contains(clean, "\x07") {
		t.Fatalf("SanitizeTerminal leaked escape sequence: %q", clean)
	}
	if !strings.Contains(clean, "Hello RED") || !strings.Contains(clean, "World!") || !strings.Contains(clean, "\nLine2") {
		t.Fatalf("SanitizeTerminal damaged printable text: %q", clean)
	}
	line := SanitizeLine(dirty)
	if strings.Contains(line, "\n") {
		t.Fatalf("SanitizeLine must not contain newlines: %q", line)
	}

	// Flag injection guards
	if ValidateRoomID("-bad") || !ValidateRoomID("!abc123:mx-test.internal") {
		t.Fatalf("ValidateRoomID check failed")
	}
	if ValidateReportID("-1") || ValidateReportID("abc") || !ValidateReportID("42") {
		t.Fatalf("ValidateReportID check failed")
	}
	if ValidateMediaRef("-bad/id") || !ValidateMediaRef("mx-test.internal/abc_123") {
		t.Fatalf("ValidateMediaRef check failed")
	}
	if ValidateDestination("--flag") || !ValidateDestination("remote.example.com:8448") {
		t.Fatalf("ValidateDestination check failed")
	}
	if ValidateDeviceID("-bad") || !ValidateDeviceID("ABCDEFGHIJ") {
		t.Fatalf("ValidateDeviceID check failed")
	}
	if ValidateUserArg("-evil") || !ValidateUserArg("alice") || !ValidateUserArg("@alice:mx-test.internal") {
		t.Fatalf("ValidateUserArg check failed")
	}
	if !ValidateRollbackGen("last-good") || !ValidateRollbackGen("last-good.2") || ValidateRollbackGen("../evil") || ValidateRollbackGen("-bad") {
		t.Fatalf("ValidateRollbackGen check failed")
	}
	if !ValidateServiceName("synapse-worker-1") || ValidateServiceName("-f") || ValidateServiceName("../synapse") {
		t.Fatalf("ValidateServiceName check failed")
	}
	if !ValidateSecretName("AI_BOT_API_KEY") || !ValidateSecretName("FETCHERY_BOT_ACCESS_TOKEN") ||
		ValidateSecretName("") || ValidateSecretName("-flag") || ValidateSecretName("--all") ||
		ValidateSecretName("lower_case") || ValidateSecretName("BAD-DASH") || ValidateSecretName("A\x1bB") || ValidateSecretName("1ABC") {
		t.Fatalf("ValidateSecretName check failed")
	}
	if !ValidateSafePath("/srv/backups/a.tar.gz") || ValidateSafePath("-flag.tar.gz") || ValidateSafePath("/srv/a\x1b.tar.gz") || ValidateSafePath("/srv/a\n.tar.gz") {
		t.Fatalf("ValidateSafePath check failed")
	}
	r := &ExecRunner{Bin: "/bin/true"}
	if _, err := r.RoomList(context.Background(), "bad\x1bsearch", 10); err == nil {
		t.Fatalf("expected RoomList to reject search with control chars")
	}
}

func TestLiveCLIHooksRoundTrip(t *testing.T) {
	ctl := filepath.Join("..", "..", "..", "eigenmatrix")
	if _, err := os.Stat(ctl); err != nil {
		t.Skip("eigenmatrix script not present at expected relative path")
	}

	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "config.env")
	intPath := filepath.Join(dir, "integrations.env")
	dataDir := filepath.Join(dir, "data")
	bakDir := filepath.Join(dir, "backups")
	lgDir := filepath.Join(dataDir, "secrets", "last-good")
	_ = os.MkdirAll(lgDir, 0o700)
	_ = os.WriteFile(filepath.Join(lgDir, "when"), []byte("2026-06-01T12:00:00Z\n"), 0o600)

	runner := &ExecRunner{
		Bin:              ctl,
		ConfigFile:       cfgPath,
		IntegrationsFile: intPath,
		Timeout:          30 * time.Second,
	}

	ctx := context.Background()
	schema, err := runner.SettingsSchema(ctx)
	if err != nil {
		t.Fatalf("SettingsSchema failed: %v", err)
	}
	if len(schema.Bridges) != 15 {
		t.Fatalf("expected 15 bridges, got %d", len(schema.Bridges))
	}
	if len(schema.Clients) != 8 {
		t.Fatalf("expected 8 clients, got %d", len(schema.Clients))
	}
	if len(schema.Services) != 9 {
		t.Fatalf("expected 9 services (hookshot + 8 ecosystem services), got %d", len(schema.Services))
	}
	if len(schema.Settings) < 227 {
		t.Fatalf("expected >= 227 settings, got %d", len(schema.Settings))
	}
	bridgeByName := map[string]BridgeMeta{}
	for _, b := range schema.Bridges {
		bridgeByName[b.Name] = b
		if b.EnabledSetting == "" || b.ComposeService == "" {
			t.Fatalf("bridge %q missing enabled_setting or compose_service: %+v", b.Name, b)
		}
	}
	if len(bridgeByName["telegram"].RequiredSettings) != 1 || bridgeByName["telegram"].RequiredSettings[0] != "BRIDGE_TELEGRAM_API_ID" {
		t.Fatalf("unexpected telegram required_settings: %+v", bridgeByName["telegram"])
	}
	if len(bridgeByName["telegram"].UserSecrets) != 1 || bridgeByName["telegram"].UserSecrets[0] != "BRIDGE_TELEGRAM_API_HASH" {
		t.Fatalf("unexpected telegram user_secrets: %+v", bridgeByName["telegram"])
	}
	if len(bridgeByName["imessage"].RequiredSettings) != 2 || len(bridgeByName["imessage"].UserSecrets) != 1 {
		t.Fatalf("unexpected imessage metadata: %+v", bridgeByName["imessage"])
	}
	if em := bridgeByName["email"]; em.UsersAdmins || len(em.UnsupportedAuth) != 1 || em.UnsupportedAuth[0] != "mas" || len(em.UserSecrets) != 1 {
		t.Fatalf("unexpected email metadata: %+v", em)
	} else {
		hasAdmins := false
		for _, k := range em.ExtraSettings {
			if k == "BRIDGE_EMAIL_ADMINS" {
				hasAdmins = true
			}
		}
		if !hasAdmins {
			t.Fatalf("expected BRIDGE_EMAIL_ADMINS in email extra_settings: %+v", em.ExtraSettings)
		}
	}

	svcByName := map[string]ServiceMeta{}
	for _, s := range schema.Services {
		svcByName[s.Name] = s
	}
	if hs := svcByName["hookshot"]; hs.EnabledSetting != "ENABLE_WEBHOOKS" || hs.ComposeService != "hookshot" || hs.DefaultHostPrefix != "hooks" || len(hs.RequiredSettings) != 1 || len(hs.ConditionalRequired) != 2 || len(hs.UserSecrets) != 5 {
		t.Fatalf("unexpected hookshot metadata: %+v", hs)
	}
	if dr := svcByName["draupnir"]; len(dr.UnsupportedAuth) != 1 || dr.UnsupportedAuth[0] != "mas" {
		t.Fatalf("unexpected draupnir metadata: %+v", dr)
	}
	if ai := svcByName["ai_bot"]; len(ai.UnsupportedAuth) != 1 || !ai.RequiresPasswords || len(ai.ConditionalRequired) != 1 || ai.ConditionalRequired[0].Setting != "AI_BOT_BASE_URL" || len(ai.UserSecrets) != 1 {
		t.Fatalf("unexpected ai_bot metadata: %+v", ai)
	}
	if ft := svcByName["fetchery_bot"]; len(ft.RequiredSettings) != 1 || ft.RequiredSettings[0] != "FETCHERY_URL" || len(ft.UserSecrets) != 1 || len(ft.MasRequiredSecrets) != 1 {
		t.Fatalf("unexpected fetchery_bot metadata: %+v", ft)
	}
	if mu := svcByName["music_bot"]; len(mu.RequiresSettings) != 1 || mu.RequiresSettings[0] != "ENABLE_CALLS" || len(mu.MasRequiredSecrets) != 1 {
		t.Fatalf("unexpected music_bot metadata: %+v", mu)
	}
	if fg := svcByName["forgejo_bot"]; len(fg.RequiresSettings) != 1 || fg.RequiresSettings[0] != "ENABLE_MAUBOT" || len(fg.RequiredSettings) != 2 || len(fg.UserSecrets) != 1 {
		t.Fatalf("unexpected forgejo_bot metadata: %+v", fg)
	}

	// Verify SanitizeSettingsSchema strips ANSI/OSC payloads from services/bridges/clients/settings.
	dirtySchema := &SettingsSchema{
		Schema:  1,
		Version: "1.0.0\x1b]0;VERPWN\x07",
		Bridges: []BridgeMeta{{Name: "telegram\x1b[31m", Label: "Telegram\x1b]0;BPWN\x07", EnabledSetting: "BRIDGE_TELEGRAM", ComposeService: "bridge-telegram", RequiredSettings: []string{"BRIDGE_TELEGRAM_API_ID\x1b[0m"}}},
		Clients: []ClientMeta{{Name: "element", Label: "Element\x1b]0;CPWN\x07"}},
		Services: []ServiceMeta{{
			Name: "ai_bot", Label: "Baibot\x1b]0;SPWN\x07",
			ConditionalRequired: []ConditionalReq{{WhenKey: "AI_BOT_PROVIDER", WhenValues: []string{"ollama\x1b[31m"}, Setting: "AI_BOT_BASE_URL\x1b]0;CRPWN\x07"}},
		}},
		Settings: []SettingMeta{{Name: "FETCHERY_URL", Description: "Base URL\x1b]0;DPWN\x07"}},
	}
	SanitizeSettingsSchema(dirtySchema)
	if strings.Contains(dirtySchema.Version, "VERPWN") || strings.Contains(dirtySchema.Bridges[0].Label, "BPWN") ||
		strings.Contains(dirtySchema.Clients[0].Label, "CPWN") || strings.Contains(dirtySchema.Services[0].Label, "SPWN") ||
		strings.Contains(dirtySchema.Services[0].ConditionalRequired[0].Setting, "CRPWN") ||
		strings.Contains(dirtySchema.Settings[0].Description, "DPWN") {
		t.Fatalf("SanitizeSettingsSchema leaked ANSI/OSC payload: %+v", dirtySchema)
	}

	// Missing config.env still returns valid ConfigState.
	state, err := runner.ConfigState(ctx)
	if err != nil {
		t.Fatalf("ConfigState (missing) failed: %v", err)
	}
	if state.ConfigExists {
		t.Fatalf("expected ConfigExists=false")
	}

	// Write config with secret value, DATA_DIR, BACKUP_DIR and ensure ConfigState
	// redacts secrets and reports resolved backup_dir + rollback_gens from SECRETS_DIR.
	cfgText := "MATRIX_SERVER_NAME=mx-test.internal\n" +
		"DATA_DIR=" + dataDir + "\n" +
		"BACKUP_DIR=" + bakDir + "\n" +
		"DB_ADMIN_PASSWORD=LEAK_CHECK_SECRET_42\n"
	if err := WriteEnvFileAtomic(cfgPath, cfgText, true); err != nil {
		t.Fatalf("write config: %v", err)
	}
	state2, err := runner.ConfigState(ctx)
	if err != nil {
		t.Fatalf("ConfigState (existing) failed: %v", err)
	}
	if !state2.ConfigExists || state2.ConfigValues["MATRIX_SERVER_NAME"] != "mx-test.internal" {
		t.Fatalf("unexpected ConfigState: %+v", state2)
	}
	if state2.BackupDir != bakDir {
		t.Fatalf("got backup_dir=%q, want %q", state2.BackupDir, bakDir)
	}
	if len(state2.RollbackGens) != 1 || state2.RollbackGens[0].Name != "last-good" || state2.RollbackGens[0].When != "2026-06-01T12:00:00Z" {
		t.Fatalf("unexpected rollback_gens: %+v", state2.RollbackGens)
	}
	if state2.ConfigValues["DB_ADMIN_PASSWORD"] != RedactedSentinel {
		t.Fatalf("expected redacted DB_ADMIN_PASSWORD, got %q", state2.ConfigValues["DB_ADMIN_PASSWORD"])
	}
	raw, _ := json.Marshal(state2)
	if strings.Contains(string(raw), "LEAK_CHECK_SECRET_42") {
		t.Fatalf("secret leaked in ConfigState JSON!")
	}

	// Symlink config.env must be refused by config state --json.
	symPath := filepath.Join(dir, "sym-config.env")
	_ = os.Symlink(cfgPath, symPath)
	symRunner := &ExecRunner{Bin: ctl, ConfigFile: symPath, IntegrationsFile: intPath, Timeout: 30 * time.Second}
	symState, err := symRunner.ConfigState(ctx)
	if err == nil && symState.OK {
		t.Fatalf("expected config state to refuse symlink config.env, got ok=%v", symState.OK)
	}
}

func TestListBackupsInDir(t *testing.T) {
	dir := t.TempDir()
	bDir := filepath.Join(dir, "backups")
	_ = os.MkdirAll(bDir, 0o755)
	_ = os.WriteFile(filepath.Join(bDir, "one.tar.gz"), []byte("plain"), 0o600)
	_ = os.WriteFile(filepath.Join(bDir, "two.tar.gz.age"), []byte("encrypted"), 0o600)
	_ = os.WriteFile(filepath.Join(bDir, "ignore.txt"), []byte("nope"), 0o600)
	_ = os.WriteFile(filepath.Join(bDir, "-flag.tar.gz"), []byte("flag"), 0o600)
	_ = os.WriteFile(filepath.Join(bDir, "bad\x1bname.tar.gz"), []byte("ctrl"), 0o600)
	_ = os.Symlink(filepath.Join(bDir, "one.tar.gz"), filepath.Join(bDir, "link.tar.gz"))

	bks, err := ListBackupsInDir(bDir)
	if err != nil {
		t.Fatalf("ListBackupsInDir: %v", err)
	}
	if len(bks) != 2 {
		t.Fatalf("expected 2 valid regular backups (filtering -flag, ctrl, symlink), got %d: %+v", len(bks), bks)
	}
	encCount := 0
	for _, b := range bks {
		if !filepath.IsAbs(b.Path) {
			t.Fatalf("expected absolute backup path, got %q", b.Path)
		}
		if b.Encrypted {
			encCount++
		}
	}
	if encCount != 1 {
		t.Fatalf("expected 1 encrypted backup, got %d", encCount)
	}

	// Symlinked backupDir must be refused.
	symDir := filepath.Join(dir, "sym-backups")
	if err := os.Symlink(bDir, symDir); err != nil {
		t.Fatalf("symlink backupDir: %v", err)
	}
	if _, err := ListBackupsInDir(symDir); err == nil {
		t.Fatalf("expected ListBackupsInDir to refuse symlinked backupDir")
	}
}

func TestTopologyAndRedisJSONDecodersAndSanitization(t *testing.T) {
	// 1. topology list --json
	listJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "tool_commit": "abc1234", "ok": true,
	  "registry_revision": "1.0.0-1", "min_synapse_version": "1.120.0",
	  "worker_roles": {
	    "generic": {"synapse_app": "synapse.app.generic_worker", "health_port": 8083, "min_count": 0, "max_count": 8, "mounts_media": false, "ram_estimate_mib": 320, "cpu_estimate_cores": 0.5, "pg_conns_default": 10, "routing_affinity": "request", "description": "Combined worker"}
	  },
	  "presets": [
	    {"id": "balanced", "name": "Balanced Community", "summary": "All-around separation", "intended_workload": "Growing communities", "requires_redis": true, "roles": {"generic": 2, "client": 0, "federation_reader": 0, "federation_sender": 1, "event_persister": 1, "media": 1, "appservice": 0, "background": 1}, "stream_writers": {"events": ["event_persister_1"]}, "db_cp_min": 5, "db_cp_max": 8, "est_ram_mib_min": 3072, "est_ram_mib_max": 6144, "est_cpu_cores": 6, "min_host_ram_mib": 6144, "min_host_cpus": 4, "benefits": ["Separates traffic"], "bottlenecks": ["Single EP"], "tradeoffs": ["RAM"], "unsuitable_when": ["<4GiB"], "scaling_paths": ["high-throughput"], "migration_notes": "Coordinated restart"}
	  ],
	  "saved_custom": [
	    {"id": "custom:homelab", "name": "homelab", "source_topology": "balanced", "saved_at": "2026-06-01T00:00:00Z", "requires_redis": true, "worker_count": 3, "roles": {"generic": 0, "client": 1, "federation_reader": 0, "federation_sender": 1, "event_persister": 0, "media": 1, "appservice": 0, "background": 0}, "stream_writers_mode": "auto", "db_cp_min": 5, "db_cp_max": "auto"}
	  ]
	}`
	var tl TopologyListResult
	if err := json.Unmarshal([]byte(listJSON), &tl); err != nil {
		t.Fatalf("decode TopologyListResult: %v", err)
	}
	if !tl.OK || tl.RegistryRevision != "1.0.0-1" || len(tl.Presets) != 1 || tl.Presets[0].Roles.Total() != 6 || len(tl.SavedCustom) != 1 {
		t.Fatalf("unexpected TopologyListResult: %+v", tl)
	}

	// 2. topology status --json (with ANSI/OSC injection payload)
	statusJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "ok": true,
	  "configured_topology": "balanced", "origin": "preset", "origin_preset": "balanced",
	  "running_topology": "standard", "drift_detected": true,
	  "drift_reasons": ["configured worker count 6 != running 0 \u001b]0;DRIFTPWN\u0007"],
	  "preset_revision_configured": "1.0.0-1", "preset_revision_registry": "1.0.0-1", "preset_revision_available": false,
	  "worker_count": 6,
	  "workers": [
	    {"name": "synapse", "role": "main", "app": "synapse.app.homeserver", "state": "running", "ready": true, "health": "healthy", "restart_count": 0, "uptime_seconds": 86400, "cpu_percent": 3.2, "mem_usage": "380MiB", "mem_limit": "2GiB", "mem_percent": 18.5},
	    {"name": "synapse-worker-1\u001b[31m", "role": "generic", "app": "synapse.app.generic_worker", "state": "running", "ready": true, "health": "healthy", "restart_count": 1, "uptime_seconds": 3600, "cpu_percent": 1.1, "mem_usage": "210MiB", "mem_limit": "1GiB", "mem_percent": 20.5}
	  ],
	  "replication": {"checked": true, "ok": true, "main_9093_ok": true, "workers_ok": 1, "workers_total": 1, "failed_services": []},
	  "pg_connections": {"max_connections": 120, "active": 42, "projected_max": 81, "source": "measured"},
	  "redis": {"mode": "managed", "lifecycle_managed": true, "required_by": ["synapse-workers"], "reachable": true, "tls_enabled": false, "latency_ms": 0.4},
	  "advisory_alerts": [{"id": "topology-drift", "severity": "warning", "message": "Drift \u001b]0;ALERTPWN\u0007detected", "remediation": "Run up"}]
	}`
	var ts TopologyStatusResult
	if err := json.Unmarshal([]byte(statusJSON), &ts); err != nil {
		t.Fatalf("decode TopologyStatusResult: %v", err)
	}
	SanitizeTopologyStatus(&ts)
	if !ts.Drift().Detected || ts.PGConnections.ProjectedMax != 81 || ts.Redis.Mode != "managed" || !ts.Redis.LifecycleManaged {
		t.Fatalf("unexpected TopologyStatusResult: %+v", ts)
	}
	if strings.Contains(ts.DriftReasons[0], "DRIFTPWN") || strings.Contains(ts.Workers[1].Name, "\x1b") || strings.Contains(ts.AdvisoryAlerts[0].Message, "ALERTPWN") {
		t.Fatalf("ANSI/OSC leaked after SanitizeTopologyStatus: %+v", ts)
	}

	// 3. topology recommend --json
	recJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "ok": true,
	  "hardware": {"logical_cpus": 8, "physical_cores": 4, "detected_cpus": 8, "cgroup_cpu_limit": null, "cpu_source": "measured", "total_ram_bytes": 17179869184, "available_ram_bytes": 12884901888, "cgroup_ram_limit_bytes": null, "ram_source": "measured", "current_stack_ram_bytes": 1073741824, "current_stack_ram_source": "measured", "pg_max_connections": 120, "pg_active_connections": 24, "pg_source": "measured", "storage": {"data_dir": {"path": "/srv/data", "avail_bytes": 50000000000, "total_bytes": 100000000000, "source": "measured"}, "media_dir": {"path": "/srv/media", "avail_bytes": 50000000000, "total_bytes": 100000000000, "source": "measured"}}},
	  "workload": {"users": 80, "active_users": 35, "devices_per_user": 2, "federation": "moderate", "large_rooms": true, "bridges": "few", "bridges_auto_seeded": false, "bridge_backfill": false, "media": "moderate", "preference": "balanced"},
	  "recommendation": {"preset_id": "balanced", "preset_name": "Balanced Community", "confidence": "high", "reasons": ["Mixed workload"], "warnings": [], "bottlenecks": ["Single EP"], "worker_count": 6, "requires_redis": true, "est_cpu_cores": 6, "est_ram_mib_min": 3072, "est_ram_mib_max": 6144, "est_redis_ram_mib": 256, "projected_pg_conns": 81, "remaining_ram_mib": 6144, "estimates_source": "estimated"}
	}`
	var tr TopologyRecommendResult
	if err := json.Unmarshal([]byte(recJSON), &tr); err != nil {
		t.Fatalf("decode TopologyRecommendResult: %v", err)
	}
	SanitizeTopologyRecommend(&tr)
	if tr.Recommendation.PresetID != "balanced" || tr.Hardware.DetectedCPUs == nil || *tr.Hardware.DetectedCPUs != 8 || !tr.Workload.LargeRooms {
		t.Fatalf("unexpected TopologyRecommendResult: %+v", tr)
	}

	// 4. topology details --json
	detJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "ok": true,
	  "topology": {"id": "balanced", "origin": "preset", "revision": "1.0.0-1", "stream_writers_mode": "auto", "workers_enabled": true, "worker_count": 6},
	  "roles": {"generic": 2, "client": 0, "federation_reader": 0, "federation_sender": 1, "event_persister": 1, "media": 1, "appservice": 0, "background": 1},
	  "redis": {"required": true, "required_by": ["synapse-workers"], "mode": "managed", "configured_mode": "auto", "explicit": false, "lifecycle_managed": true, "host": "valkey", "port": 6379, "db": 0, "tls_enabled": false, "persistence": "none", "network": null},
	  "database": {"mode": "bundled", "cp_min": 5, "cp_max": 8, "synapse_process_count": 7, "projected_synapse_conns": 56, "projected_total_conns": 81, "budget": {"synapse_main": 8, "workers": 48, "mas": 10, "maubot": 0, "bridges": 5, "reserve": 10, "total": 81}},
	  "limits": {"main_mem_limit": null, "worker_mem_limit": "512m", "worker_cpus": "1.0"},
	  "services": [{"name": "synapse", "role": "main", "worker_name": "main", "app": "synapse.app.homeserver", "health_port": 8008, "replication_port": 9093, "mounts_media": true, "config_file": "synapse/homeserver.yaml"}],
	  "instance_map": {"main": {"host": "synapse", "port": 9093}},
	  "stream_writers": {"events": ["event_persister_1"]},
	  "duties": {"federation_sender_instances": ["federation_sender_1"], "outbound_federation_restricted_to": ["federation_sender_1"], "run_background_tasks_on": "background_worker", "update_user_directory_from_worker": "background_worker", "notify_appservices_from_worker": "background_worker", "pusher_instances": ["background_worker"], "media_instance_running_background_jobs": "media_repository"}
	}`
	var td TopologyDetailsResult
	if err := json.Unmarshal([]byte(detJSON), &td); err != nil {
		t.Fatalf("decode TopologyDetailsResult: %v", err)
	}
	SanitizeTopologyDetails(&td)
	if td.Topology.ID != "balanced" || td.Database.Budget.Total != 81 || len(td.Services) != 1 || td.InstanceMap["main"].Port != 9093 {
		t.Fatalf("unexpected TopologyDetailsResult: %+v", td)
	}

	// 5. redis status --json
	rsJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "ok": true,
	  "mode": "external", "configured_mode": "external", "required_by": ["synapse-workers"],
	  "explicit": false, "lifecycle_managed": false, "host": "redis.mx-test.internal", "port": 6379,
	  "db": 2, "tls_enabled": true, "persistence": null, "maxmemory_setting": null, "network": "shared-redis",
	  "version": "8.0.2", "server_kind": "valkey", "reachable": true, "auth_ok": true, "pubsub_ok": true,
	  "info_restricted": false, "latency_ms": 1.2, "used_memory_bytes": 16777216, "maxmemory_bytes": 268435456,
	  "maxmemory_policy": "noeviction", "connected_clients": 14, "data_dir_retained": true,
	  "notes": ["retained data dir"]
	}`
	var rs RedisStatusResult
	if err := json.Unmarshal([]byte(rsJSON), &rs); err != nil {
		t.Fatalf("decode RedisStatusResult: %v", err)
	}
	SanitizeRedisStatus(&rs)
	if rs.Mode != "external" || rs.LifecycleManaged || !rs.TLSEnabled || !rs.DataDirRetained || rs.DB != 2 {
		t.Fatalf("unexpected RedisStatusResult: %+v", rs)
	}

	// 6. redis check --json (including ANSI injection in step detail & error)
	rcJSON := `{
	  "schema": 1, "tool_version": "1.0.0", "ok": false, "skipped": false,
	  "mode": "external", "configured_mode": "external", "lifecycle_managed": false,
	  "host": "redis.mx-test.internal", "port": 6379, "db": 0, "tls_enabled": true,
	  "network": "shared-redis", "server_kind": "redis", "version": "7.2.5",
	  "reachable": false, "dns_ok": true, "tcp_ok": true, "tls_ok": false, "auth_ok": false,
	  "version_ok": null, "cluster_mode": false, "db_ok": false, "pubsub_ok": false,
	  "info_restricted": false, "latency_ms": null, "used_memory_bytes": null,
	  "maxmemory_bytes": null, "maxmemory_policy": null, "connected_clients": null,
	  "steps": [
	    {"step": "dns", "ok": true, "status": "ok", "detail": "resolved 192.0.2.50"},
	    {"step": "tls", "ok": false, "status": "fail", "detail": "cert verify failed \u001b]0;TLSPWN\u0007"}
	  ],
	  "notes": [],
	  "error": "TLS handshake failed\u001b[31m",
	  "remediation": "Set REDIS_TLS_CA"
	}`
	var rc RedisCheckResult
	if err := json.Unmarshal([]byte(rcJSON), &rc); err != nil {
		t.Fatalf("decode RedisCheckResult: %v", err)
	}
	SanitizeRedisCheck(&rc)
	if rc.OK || len(rc.Steps) != 2 || !rc.DNSOK || rc.TLSOK == nil || *rc.TLSOK {
		t.Fatalf("unexpected RedisCheckResult: %+v", rc)
	}
	if strings.Contains(rc.Steps[1].Detail, "TLSPWN") || (rc.Error != nil && strings.Contains(*rc.Error, "\x1b")) {
		t.Fatalf("ANSI/OSC leaked after SanitizeRedisCheck: %+v", rc)
	}
}

func TestTopologyAndRedisValidatorsAndArgBuilders(t *testing.T) {
	for _, good := range []string{"homelab", "prod-1", "a_b_0", "z"} {
		if !ValidateTopologyName(good) {
			t.Errorf("ValidateTopologyName(%q) = false, want true", good)
		}
	}
	for _, bad := range []string{"", "-flag", "Upper", "bad/slash", "bad space", strings.Repeat("a", 33)} {
		if ValidateTopologyName(bad) {
			t.Errorf("ValidateTopologyName(%q) = true, want false", bad)
		}
	}

	for _, good := range []string{"standard", "balanced", "high-throughput", "custom", "custom:homelab"} {
		if !ValidateTopologyTarget(good) {
			t.Errorf("ValidateTopologyTarget(%q) = false, want true", good)
		}
	}
	for _, bad := range []string{"", "unknown", "custom:", "custom:-evil", "custom:../x"} {
		if ValidateTopologyTarget(bad) {
			t.Errorf("ValidateTopologyTarget(%q) = true, want false", bad)
		}
	}

	if !ValidateRedisHost("redis.mx-test.internal") || !ValidateRedisHost("my_redis") || !ValidateRedisHost("192.0.2.50") || !ValidateRedisHost("::1") || !ValidateRedisHost("2001:db8::1") {
		t.Errorf("expected valid Redis hosts (including underscore & bare IPv6) to pass")
	}
	if ValidateRedisHost("") || ValidateRedisHost("-flag") || ValidateRedisHost("[::1]") || ValidateRedisHost("bad host") || ValidateRedisHost("bad\x1bhost") {
		t.Errorf("expected invalid Redis hosts (including bracketed [::1]) to fail")
	}

	// Mem/CPU limit validators
	if !ValidateSynapseMemLimit("-", 32) || !ValidateSynapseMemLimit("256m", 32) || !ValidateSynapseMemLimit("32g", 32) || !ValidateSynapseMemLimit("64g", 64) {
		t.Errorf("expected valid memory limits to pass")
	}
	if ValidateSynapseMemLimit("128m", 32) || ValidateSynapseMemLimit("33g", 32) || ValidateSynapseMemLimit("-flag", 32) || ValidateSynapseMemLimit("1t", 32) {
		t.Errorf("expected out-of-range or flag-like memory limits to fail")
	}
	if !ValidateCPULimit("-") || !ValidateCPULimit("0.25") || !ValidateCPULimit("1.5") || !ValidateCPULimit("32") {
		t.Errorf("expected valid CPU limits to pass")
	}
	if ValidateCPULimit("0.1") || ValidateCPULimit("33") || ValidateCPULimit("-flag") || ValidateCPULimit("01") {
		t.Errorf("expected invalid CPU limits to fail")
	}

	// Strict flag allowlisting on TopologySetArgs and ValidateTopologyRecommendArgs
	if args, err := TopologySetArgs("custom", "--client", "2", "--mem-limit", "-", "--main-mem-limit", "2g", "--cpus", "1.5", "--cp-max", "auto", "--stream-writers", "offload", "--dry-run"); err != nil || len(args) == 0 {
		t.Fatalf("expected valid custom flags to pass, got args=%v err=%v", args, err)
	}
	for _, bad := range [][]string{
		{"--unknown-flag", "1"},
		{"--client", "--injected"},
		{"--mem-limit", "--dry-run"},
		{"--mem-limit", "64m"},
		{"--cpus", "0.1"},
		{"--cp-max", "99"},
		{"--stream-writers", "invalid"},
		{"--client"},
	} {
		if _, err := TopologySetArgs("custom", bad...); err == nil {
			t.Errorf("expected TopologySetArgs(%v) to fail", bad)
		}
	}
	if err := ValidateTopologyRecommendArgs([]string{"--active-users", "50", "--federation", "heavy", "--large-rooms", "true", "--bridges", "few", "--media", "moderate", "--preference", "performance"}); err != nil {
		t.Errorf("expected valid recommend args to pass, got %v", err)
	}
	for _, bad := range [][]string{
		{"--evil", "1"},
		{"--federation", "--json"},
		{"--active-users", "-5"},
		{"--preference"},
	} {
		if err := ValidateTopologyRecommendArgs(bad); err == nil {
			t.Errorf("expected ValidateTopologyRecommendArgs(%v) to fail", bad)
		}
	}

	if !ValidateRedisPort("6379") || !ValidateRedisPort("1") || !ValidateRedisPort("65535") {
		t.Errorf("expected valid Redis ports to pass")
	}
	if ValidateRedisPort("0") || ValidateRedisPort("65536") || ValidateRedisPort("-1") || ValidateRedisPort("abc") {
		t.Errorf("expected invalid Redis ports to fail")
	}

	if !ValidateNetworkName("shared-redis_net.1") || ValidateNetworkName("-bad") || ValidateNetworkName("") || ValidateNetworkName("bad net") {
		t.Errorf("unexpected ValidateNetworkName result")
	}

	if !ValidatePositiveIntRange("0", 0, 16) || !ValidatePositiveIntRange("16", 0, 16) || ValidatePositiveIntRange("17", 0, 16) || ValidatePositiveIntRange("-1", 0, 16) {
		t.Errorf("unexpected ValidatePositiveIntRange result")
	}

	if args, err := TopologySetArgs("balanced"); err != nil || strings.Join(args, " ") != "topology set balanced" {
		t.Fatalf("TopologySetArgs(balanced) = %v, %v", args, err)
	}
	if _, err := TopologySetArgs("--evil"); err == nil {
		t.Fatalf("expected TopologySetArgs to reject --evil")
	}
	if args, err := TopologySaveCustomArgs("homelab"); err != nil || strings.Join(args, " ") != "topology save-custom homelab" {
		t.Fatalf("TopologySaveCustomArgs(homelab) = %v, %v", args, err)
	}
	if _, err := TopologySaveCustomArgs("balanced"); err == nil {
		t.Fatalf("expected TopologySaveCustomArgs to reject reserved preset name")
	}
	if args, err := TopologyDeleteCustomArgs("homelab"); err != nil || strings.Join(args, " ") != "topology delete-custom homelab" {
		t.Fatalf("TopologyDeleteCustomArgs(homelab) = %v, %v", args, err)
	}
	if strings.Join(RedisPurgeDataArgs(true), " ") != "redis purge-data --yes" || strings.Join(RedisPurgeDataArgs(false), " ") != "redis purge-data" {
		t.Fatalf("unexpected RedisPurgeDataArgs")
	}
}

func TestLiveTopologyListAndRecommend(t *testing.T) {
	ctl := filepath.Join("..", "..", "..", "eigenmatrix")
	if _, err := os.Stat(ctl); err != nil {
		t.Skip("eigenmatrix script not found")
	}
	runner := &ExecRunner{Bin: ctl, Timeout: 30 * time.Second}
	tl, err := runner.TopologyList(context.Background())
	if err != nil {
		t.Fatalf("TopologyList failed: %v", err)
	}
	if !tl.OK || len(tl.Presets) != 9 || len(tl.WorkerRoles) != 8 {
		t.Fatalf("unexpected live TopologyList: ok=%v presets=%d roles=%d", tl.OK, len(tl.Presets), len(tl.WorkerRoles))
	}
	rec, err := runner.TopologyRecommend(context.Background(), "--federation", "heavy", "--large-rooms", "true")
	if err != nil {
		t.Fatalf("TopologyRecommend failed: %v", err)
	}
	if !rec.OK || rec.Recommendation.PresetID == "" {
		t.Fatalf("unexpected live TopologyRecommend: %+v", rec)
	}
}

func TestCLIJSONErrorEnvelopesAndMapKeySanitization(t *testing.T) {
	// Finding #3: malicious ANSI/OSC payloads in map keys must be stripped.
	tl := &TopologyListResult{
		OK:    true,
		Error: "err\x1b]0;ERRPWN\x07",
		WorkerRoles: map[string]WorkerRoleInfo{
			"generic\x1b]0;ROLEKEYPWN\x07": {SynapseApp: "synapse.app.generic_worker"},
		},
		Presets: []TopologyPresetInfo{
			{
				ID: "balanced",
				StreamWriters: map[string][]string{
					"events\x1b]0;SWKEYPWN\x07": {"ep_1\x1b[31m"},
				},
			},
		},
	}
	SanitizeTopologyList(tl)
	if strings.Contains(tl.Error, "ERRPWN") {
		t.Fatalf("Error not sanitized: %q", tl.Error)
	}
	for k := range tl.WorkerRoles {
		if strings.Contains(k, "ROLEKEYPWN") || strings.Contains(k, "\x1b") {
			t.Fatalf("WorkerRoles map key not sanitized: %q", k)
		}
	}
	for k, vs := range tl.Presets[0].StreamWriters {
		if strings.Contains(k, "SWKEYPWN") || strings.Contains(vs[0], "\x1b") {
			t.Fatalf("Preset StreamWriters map not sanitized: k=%q vs=%v", k, vs)
		}
	}

	td := &TopologyDetailsResult{
		OK: true,
		InstanceMap: map[string]TopologyInstanceEndpoint{
			"main\x1b]0;IMKEYPWN\x07": {Host: "synapse\x1b[31m", Port: 9093},
		},
		StreamWriters: map[string][]string{
			"typing\x1b]0;DETSWPWN\x07": {"bg\x1b]0;VALPWN\x07"},
		},
	}
	SanitizeTopologyDetails(td)
	for k, ep := range td.InstanceMap {
		if strings.Contains(k, "IMKEYPWN") || strings.Contains(ep.Host, "\x1b") {
			t.Fatalf("InstanceMap not sanitized: k=%q ep=%+v", k, ep)
		}
	}
	for k, vs := range td.StreamWriters {
		if strings.Contains(k, "DETSWPWN") || strings.Contains(vs[0], "VALPWN") {
			t.Fatalf("Details StreamWriters not sanitized: k=%q vs=%v", k, vs)
		}
	}

	// Finding #2: CLI JSON error envelope (ok: false, error: "...") must return error across all 5 methods,
	// while non-fatal redis status probe failure (ok: false, no error) must still return the struct.
	fakeBin := filepath.Join(t.TempDir(), "fake-eigenmatrix")
	script := `#!/usr/bin/env bash
case "$1 $2" in
  "topology list")      echo '{"schema":1,"ok":false,"error":"registry missing \u001b]0;PWN\u0007"}'; exit 1 ;;
  "topology status")    echo '{"schema":1,"ok":false,"error":"config missing"}'; exit 1 ;;
  "topology recommend") echo '{"schema":1,"ok":false,"error":"bad workload"}'; exit 1 ;;
  "topology details")   echo '{"schema":1,"ok":false,"error":"config invalid"}'; exit 1 ;;
  "redis status")
    if [ "${FAKE_REDIS_ERR:-0}" = 1 ]; then
      echo '{"schema":1,"ok":false,"error":"bad redis config"}'; exit 1
    else
      echo '{"schema":1,"ok":false,"mode":"managed","configured_mode":"auto","lifecycle_managed":true,"reachable":false,"notes":["valkey stopped"]}'; exit 0
    fi ;;
esac
`
	if err := os.WriteFile(fakeBin, []byte(script), 0o755); err != nil {
		t.Fatalf("write fakeBin: %v", err)
	}
	runner := &ExecRunner{Bin: fakeBin, Timeout: 10 * time.Second}
	ctx := context.Background()

	if _, err := runner.TopologyList(ctx); err == nil || !strings.Contains(err.Error(), "registry missing") || strings.Contains(err.Error(), "PWN") {
		t.Fatalf("TopologyList error envelope handling failed: %v", err)
	}
	if _, err := runner.TopologyStatus(ctx); err == nil || !strings.Contains(err.Error(), "config missing") {
		t.Fatalf("TopologyStatus error envelope handling failed: %v", err)
	}
	if _, err := runner.TopologyRecommend(ctx); err == nil || !strings.Contains(err.Error(), "bad workload") {
		t.Fatalf("TopologyRecommend error envelope handling failed: %v", err)
	}
	if _, err := runner.TopologyDetails(ctx); err == nil || !strings.Contains(err.Error(), "config invalid") {
		t.Fatalf("TopologyDetails error envelope handling failed: %v", err)
	}

	// Non-fatal redis status (ok: false, no error field) succeeds and returns the struct.
	rs, err := runner.RedisStatus(ctx)
	if err != nil || rs == nil || rs.OK || rs.Mode != "managed" {
		t.Fatalf("non-fatal RedisStatus failed: rs=%+v err=%v", rs, err)
	}

	// Fatal redis status error envelope (ok: false, error != "") returns error.
	t.Setenv("FAKE_REDIS_ERR", "1")
	if _, err := runner.RedisStatus(ctx); err == nil || !strings.Contains(err.Error(), "bad redis config") {
		t.Fatalf("fatal RedisStatus error envelope handling failed: %v", err)
	}
}
