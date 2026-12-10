package control

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/screens/setup"
	"eigenmatrix/tui/internal/ui"
)

type mockClient struct {
	lastRunArgs      []string
	failConfigCheck  bool
	failListBackups  bool
	failUpgradeCheck bool
	failSecretsRenew bool
}

func strP(s string) *string  { return &s }
func intP(v int) *int        { return &v }
func i64P(v int64) *int64    { return &v }
func f64P(v float64) *float64 { return &v }
func boolP(v bool) *bool     { return &v }

func (c *mockClient) Version(context.Context) (*cli.VersionInfo, error) {
	return &cli.VersionInfo{Schema: 1, Version: "1.0.0", ConfigSchema: 1, StateSchema: 1, BackupFormat: 1}, nil
}
func (c *mockClient) SettingsSchema(context.Context) (*cli.SettingsSchema, error) {
	return &cli.SettingsSchema{Schema: 1}, nil
}
func (c *mockClient) ConfigState(context.Context) (*cli.ConfigState, error) {
	return &cli.ConfigState{Schema: 1, ConfigExists: true}, nil
}
func (c *mockClient) Status(context.Context) (*cli.StatusReport, error) {
	return c.StatusWithStats(context.Background())
}
func (c *mockClient) StatusWithStats(context.Context) (*cli.StatusReport, error) {
	return &cli.StatusReport{
		Schema: 1, ToolVersion: "1.0.0", ServerName: "mx-test.internal", Ready: true,
		Services: []cli.ServiceStatus{
			{Name: "synapse", State: "running", Ready: true, Health: strP("healthy"), Version: strP("v1.148.0"), CPUPercent: f64P(2.4), MemUsage: strP("312MiB"), MemLimit: strP("2GiB"), UptimeSeconds: i64P(90000)},
		},
		Storage: &cli.StorageBreakdown{
			DataDir:    cli.StorageEntry{Path: strP("/srv/data"), UsedBytes: i64P(20 * 1024 * 1024 * 1024), TotalBytes: i64P(100 * 1024 * 1024 * 1024), FreePercent: intP(80)},
			MediaDir:   cli.StorageEntry{Path: strP("/srv/media"), UsedBytes: i64P(10 * 1024 * 1024 * 1024), TotalBytes: i64P(100 * 1024 * 1024 * 1024), FreePercent: intP(90)},
			BackupDir:  cli.StorageEntry{Path: strP("/srv/backups"), UsedBytes: i64P(5 * 1024 * 1024 * 1024), TotalBytes: i64P(100 * 1024 * 1024 * 1024), FreePercent: intP(95)},
			DockerRoot: cli.StorageEntry{Path: strP("/var/lib/docker"), UsedBytes: i64P(30 * 1024 * 1024 * 1024), TotalBytes: i64P(100 * 1024 * 1024 * 1024), FreePercent: intP(70)},
		},
	}, nil
}
func (c *mockClient) Doctor(context.Context) (*cli.DoctorReport, error) {
	return &cli.DoctorReport{
		Schema: 1,
		Counts: cli.DoctorCounts{OK: 2, Fail: 1, Hint: 1},
		Checks: []cli.DoctorCheck{
			{Section: "storage", ID: "data-dir", State: "fail", Message: "volatile mount"},
			{Section: "backup", ID: "backup-age", State: "hint", Message: "no backup yet"},
			{Section: "docker", ID: "docker-ok", State: "ok", Message: "docker reachable"},
		},
	}, nil
}
func (c *mockClient) Troubleshoot(context.Context) (*cli.TroubleshootReport, error) {
	return &cli.TroubleshootReport{
		Schema: 1,
		DNS:    []cli.TroubleshootDNS{{Host: "matrix.mx-test.internal", Role: "homeserver", Resolved: true, Addresses: []string{"192.0.2.10"}}},
		Federation: cli.TroubleshootFederation{Enabled: true, WellKnownOK: true, VersionOK: true, KeysOK: true, Detail: "all ok"},
		Certificates: []cli.TroubleshootCert{
			{Host: "matrix.mx-test.internal", OK: true, Issuer: strP("CN=R11"), NotAfter: strP("Aug 15 00:00:00 2026 GMT"), DaysRemaining: intP(75)},
		},
		RecentErrors: []cli.TroubleshootErrorGroup{{Service: "synapse", Lines: []string{"ERROR \x1b[31mInjected\x1b[0m"}}},
	}, nil
}
func (c *mockClient) ConfigPlan(context.Context, bool) (*cli.PlanReport, error) {
	return &cli.PlanReport{Schema: 1, OK: true, Changes: true, Services: []cli.PlanService{{Name: "synapse", Action: "restarts", Reasons: []string{"config changed"}}}}, nil
}
func (c *mockClient) UpgradeCheck(context.Context) (*cli.UpgradeCheckReport, error) {
	if c.failUpgradeCheck {
		return nil, fmt.Errorf("release.json unreadable")
	}
	return &cli.UpgradeCheckReport{Schema: 1, Compatible: true, Status: "up-to-date"}, nil
}
func (c *mockClient) UpdateCheck(context.Context) (*cli.UpdateCheckReport, error) {
	return &cli.UpdateCheckReport{Schema: 1, Updates: 1, Complete: true}, nil
}
func (c *mockClient) UpdatePlan(context.Context) (*cli.UpdatePlanReport, error) {
	return &cli.UpdatePlanReport{
		Schema: 1, UpgradeCompatible: true, WillUpdate: true, UpdatesCount: 1, Complete: true,
		AffectedServices:       []string{"synapse"},
		CoordinatedBackupStops: []string{"synapse"},
		Downtime:               cli.UpdatePlanDowntime{Expected: true, Reason: "Coordinated backup stops synapse", BackupStopsServices: true, ServicesStopped: []string{"synapse"}},
		Components:             []cli.UpdatePlanComponent{{Name: "synapse", Current: strP("v1.148.0"), Target: strP("v1.149.0"), UpdateAvailable: true, RollbackSafety: "warn-forward-db", Note: "update available"}},
	}, nil
}
func (c *mockClient) ClientList(context.Context) (*cli.ClientListReport, error) {
	return &cli.ClientListReport{Schema: 1, Clients: []cli.ClientInfo{
		{Name: "element", Label: "Element Web", Delivery: "container", Enabled: true, Installed: true, Running: true, Healthy: true, Host: strP("element.mx-test.internal"), Port: 8080, Version: strP("v1.12.2")},
		{Name: "cinny", Label: "Cinny", Delivery: "container", Enabled: true, Installed: true, Running: true, Healthy: true, Host: strP("cinny.mx-test.internal"), Port: 8092, Version: strP("v4.3.0")},
	}}, nil
}
func (c *mockClient) BridgeHealth(context.Context) (*cli.BridgeHealthReport, error) {
	return &cli.BridgeHealthReport{Schema: 1, Bridges: []cli.BridgeHealthEntry{
		{Name: "whatsapp", Family: "mautrix-go", Service: "bridge-whatsapp", Enabled: true, Running: true, Health: "healthy", PingOK: true, PingMS: intP(12), Encryption: "on", RegistrationOK: true},
	}}, nil
}
func (c *mockClient) UserDevices(_ context.Context, user string) (*cli.UserDevicesReport, error) {
	return &cli.UserDevicesReport{Schema: 1, UserID: user, Devices: []cli.UserDevice{
		{DeviceID: "DEV01", DisplayName: strP("Element \x1b]0;PWN\x07Web"), LastSeenIP: strP("192.0.2.5"), LastSeenTS: i64P(1717200000000)},
	}}, nil
}
func (c *mockClient) RoomList(context.Context, string, int) (*cli.RoomListReport, error) {
	return &cli.RoomListReport{Schema: 1, TotalRooms: 1, Rooms: []cli.RoomSummary{
		{RoomID: "!abc:mx-test.internal", Name: strP("General \x1b[31mRoom\x1b[0m"), JoinedMembers: 5, JoinedLocalMembers: 3},
	}}, nil
}
func (c *mockClient) RoomShow(_ context.Context, rid string) (*cli.RoomDetailReport, error) {
	return &cli.RoomDetailReport{Schema: 1, RoomID: rid, Name: strP("General"), JoinedMembers: 2, JoinedLocalMembers: 2, Members: []string{"@alice:mx-test.internal"}}, nil
}
func (c *mockClient) ReportList(context.Context, int) (*cli.ReportListReport, error) {
	return &cli.ReportListReport{Schema: 1, Total: 1, Reports: []cli.ReportSummary{
		{ID: 7, RoomID: strP("!abc:mx-test.internal"), Sender: strP("@spam:remote.invalid"), Reason: strP("abuse")},
	}}, nil
}
func (c *mockClient) ReportShow(context.Context, string) (*cli.ReportDetailReport, error) {
	return &cli.ReportDetailReport{Schema: 1, ID: 7, RoomID: strP("!abc:mx-test.internal"), Reason: strP("abuse")}, nil
}
func (c *mockClient) MediaList(_ context.Context, scope, target string, _ int) (*cli.MediaListReport, error) {
	return &cli.MediaListReport{Schema: 1, Scope: scope, Target: target, Media: []cli.MediaItem{
		{MediaID: "m12345", MediaType: strP("image/png"), MediaLength: i64P(2048), UploadName: strP("photo.png"), SafeFromQuarantine: boolP(true)},
	}}, nil
}
func (c *mockClient) FederationList(context.Context, int) (*cli.FederationListReport, error) {
	return &cli.FederationListReport{Schema: 1, Total: 1, Destinations: []cli.FederationDest{
		{Destination: "remote.invalid", RetryInterval: 60000, FailureTS: i64P(1717200000000)},
	}}, nil
}
func (c *mockClient) FederationShow(_ context.Context, dest string) (*cli.FederationDetailReport, error) {
	return &cli.FederationDetailReport{Schema: 1, Destination: dest, RetryInterval: 60000}, nil
}
func (c *mockClient) ServerStats(context.Context) (*cli.ServerStatsReport, error) {
	return &cli.ServerStatsReport{
		Schema: 1, Users: cli.StatsUsers{Total: 14, MediaUsers: 6}, Rooms: cli.StatsRooms{Total: 25},
		Media: cli.StatsMedia{TotalCount: 80, TotalBytes: 12 * 1024 * 1024}, Federation: cli.StatsFederation{Destinations: 10, Failing: 1},
	}, nil
}
func (c *mockClient) TopologyList(context.Context) (*cli.TopologyListResult, error) {
	return &cli.TopologyListResult{
		Schema: 1, OK: true, RegistryRevision: "1.0.0-1", MinSynapseVersion: "1.120.0",
		Presets: []cli.TopologyPresetInfo{
			{ID: "standard", Name: "Standard (Monolith)", Summary: "Single process", RequiresRedis: false, DBCPMin: 5, DBCPMax: 10, EstRAMMiBMin: 512, EstRAMMiBMax: 1536, EstCPUCores: 1},
			{ID: "balanced", Name: "Balanced Community", Summary: "6 workers", RequiresRedis: true, Roles: cli.TopologyRoles{Generic: 2, FederationSender: 1, EventPersister: 1, Media: 1, Background: 1}, DBCPMin: 5, DBCPMax: 8, EstRAMMiBMin: 3072, EstRAMMiBMax: 6144, EstCPUCores: 6},
		},
		SavedCustom: []cli.CustomTopologySummary{
			{ID: "custom:homelab", Name: "homelab", SourceTopology: "balanced", RequiresRedis: true, WorkerCount: 3, Roles: cli.TopologyRoles{Client: 1, FederationSender: 1, Media: 1}},
		},
	}, nil
}
func (c *mockClient) TopologyStatus(context.Context) (*cli.TopologyStatusResult, error) {
	return &cli.TopologyStatusResult{
		Schema: 1, OK: true, ConfiguredTopology: "balanced", Origin: "preset", OriginPreset: strP("balanced"),
		RunningTopology: "balanced", DriftDetected: false, PresetRevisionConfigured: "1.0.0-1", PresetRevisionRegistry: "1.0.0-1",
		WorkerCount: 6,
		Workers: []cli.TopologyWorkerRuntime{
			{Name: "synapse", Role: "main", State: "running", Ready: true, Health: strP("healthy"), CPUPercent: f64P(3.1), MemUsage: strP("380MiB"), MemLimit: strP("2GiB")},
			{Name: "synapse-worker-1", Role: "generic", State: "running", Ready: true, Health: strP("healthy"), CPUPercent: f64P(1.4), MemUsage: strP("210MiB"), MemLimit: strP("1GiB")},
			{Name: "synapse-media-worker", Role: "media", State: "running", Ready: true, Health: strP("healthy"), CPUPercent: f64P(0.9), MemUsage: strP("190MiB"), MemLimit: strP("1GiB")},
		},
		PGConnections: cli.TopologyPgStatus{MaxConnections: intP(120), Active: intP(42), ProjectedMax: 81, Source: "measured"},
		Redis:         cli.TopologyRedisSummary{Mode: "managed", LifecycleManaged: true, RequiredBy: []string{"synapse-workers"}, Reachable: boolP(true), LatencyMS: f64P(0.4)},
		AdvisoryAlerts: []cli.TopologyAdvisoryAlert{
			{ID: "info-check", Severity: "info", Message: "Note \x1b]0;TOPOPWN\x07ok", Remediation: "None"},
		},
	}, nil
}
func (c *mockClient) TopologyRecommend(context.Context, ...string) (*cli.TopologyRecommendResult, error) {
	return &cli.TopologyRecommendResult{
		Schema: 1, OK: true,
		Hardware: cli.HardwareInfo{
			DetectedCPUs:      f64P(8),
			TotalRAMBytes:     i64P(16 * 1024 * 1024 * 1024),
			AvailableRAMBytes: i64P(10 * 1024 * 1024 * 1024),
		},
		Recommendation: cli.TopologyRecommendation{
			PresetID: "balanced", PresetName: "Balanced Community", Confidence: "high", WorkerCount: 6, RequiresRedis: true,
		},
	}, nil
}
func (c *mockClient) TopologyDetails(context.Context) (*cli.TopologyDetailsResult, error) {
	return &cli.TopologyDetailsResult{
		Schema: 1, OK: true,
		Topology: cli.TopologyDetailsMeta{ID: "balanced", Origin: "preset", Revision: "1.0.0-1", StreamWritersMode: "auto", WorkersEnabled: true, WorkerCount: 6},
		Roles:    cli.TopologyRoles{Generic: 2, FederationSender: 1, EventPersister: 1, Media: 1, Background: 1},
		Redis:    cli.TopologyDetailsRedis{Required: true, RequiredBy: []string{"synapse-workers"}, Mode: "managed", ConfiguredMode: "auto", LifecycleManaged: true, Host: strP("valkey"), Port: intP(6379)},
		Database: cli.TopologyDetailsDatabase{Mode: "bundled", CPMin: 5, CPMax: 8, SynapseProcessCount: 7, ProjectedSynapseConns: 56, ProjectedTotalConns: 81, Budget: cli.TopologyPgBudget{SynapseMain: 8, Workers: 48, MAS: 10, Bridges: 5, Reserve: 10, Total: 81}},
		Services: []cli.TopologyDetailsService{
			{Name: "synapse", Role: "main", WorkerName: "main", App: "synapse.app.homeserver", HealthPort: 8008, ReplicationPort: intP(9093), MountsMedia: true, ConfigFile: "synapse/homeserver.yaml"},
			{Name: "synapse-worker-1", Role: "generic", WorkerName: "generic_worker_1", App: "synapse.app.generic_worker", HealthPort: 8083, ReplicationPort: intP(9093), ConfigFile: "workers/generic_worker_1.yaml"},
		},
		StreamWriters: map[string][]string{"events": {"event_persister_1"}},
	}, nil
}
func (c *mockClient) RecommendStack(context.Context, ...string) (*cli.StackRecommendation, error) {
	return &cli.StackRecommendation{
		OK:                    true,
		RequestedHomeserver:   "auto",
		RecommendedHomeserver: "tuwunel",
		HomeserverLabel:       "Tuwunel (Rust / RocksDB)",
		TopologyID:            "single-rust",
		TopologyName:          "Single-Process Rust (Embedded RocksDB)",
		EstRAMMiBMin:          128,
		EstRAMMiBMax:          384,
		EstCPUCores:           1,
		Confidence:            "high",
		Hardware:              cli.StackHardware{CPUs: 4, TotalRAMMiB: 8192, AvailRAMMiB: 6144, SuggestedUID: 1000, SuggestedGID: 1000, SuggestedDataDir: "./data", SuggestedHTTPPort: 80, SuggestedHTTPSPort: 443},
		RecommendedSettings:   map[string]string{"HOMESERVER": "tuwunel", "SYNAPSE_TOPOLOGY": "standard", "AUTH": "synapse", "ENABLE_CALLS": "true"},
		Reasons:               []string{"Lightweight Rust homeserver recommended for personal/family usage."},
	}, nil
}
func (c *mockClient) ProxyRecipe(_ context.Context, tool string) (string, error) {
	return "# Mock " + tool + " recipe\n", nil
}
func (c *mockClient) RedisStatus(context.Context) (*cli.RedisStatusResult, error) {
	return &cli.RedisStatusResult{
		Schema: 1, OK: true, Mode: "managed", ConfiguredMode: "auto", LifecycleManaged: true,
		RequiredBy: []string{"synapse-workers"}, Host: strP("valkey"), Port: intP(6379),
		ServerKind: strP("valkey"), Version: strP("8.0.2"), Reachable: boolP(true), AuthOK: boolP(true), PubSubOK: boolP(true),
		LatencyMS: f64P(0.4), UsedMemoryBytes: i64P(42 * 1024 * 1024), MaxmemoryBytes: i64P(256 * 1024 * 1024),
	}, nil
}
func (c *mockClient) RedisCheck(context.Context) (*cli.RedisCheckResult, error) {
	return &cli.RedisCheckResult{
		Schema: 1, OK: true, Mode: "external", ConfiguredMode: "external", LifecycleManaged: false,
		Host: strP("redis.mx-test.internal"), Port: intP(6379), TLSEnabled: true, ServerKind: strP("valkey"), Version: strP("8.0.2"),
		Reachable: true, DNSOK: true, TCPOK: true, AuthOK: true, DBOK: true, PubSubOK: true, LatencyMS: f64P(1.1),
		Steps: []cli.RedisCheckStep{
			{Step: "dns", OK: true, Status: "ok", Detail: "resolved 192.0.2.50"},
			{Step: "pubsub", OK: true, Status: "ok", Detail: "round-trip ok \x1b]0;REDISPWN\x07"},
		},
	}, nil
}
func (c *mockClient) RunText(_ context.Context, args ...string) (cli.CmdOutput, error) {
	c.lastRunArgs = append([]string(nil), args...)
	if c.failConfigCheck && len(args) >= 2 && args[0] == "config" && args[1] == "check" {
		return cli.CmdOutput{Stderr: "invalid setting", ExitCode: 1}, fmt.Errorf("exit 1")
	}
	if c.failSecretsRenew && len(args) >= 2 && args[0] == "secrets" && args[1] == "renew" {
		return cli.CmdOutput{Stderr: "secrets store locked", ExitCode: 1}, fmt.Errorf("exit 1")
	}
	if len(args) >= 4 && args[0] == "user" && args[1] == "offboard" && args[3] == "--dry-run" {
		return cli.CmdOutput{Stdout: "DRY RUN: would deactivate @alice:mx-test.internal"}, nil
	}
	if len(args) >= 2 && args[0] == "backup" && args[1] == "verify" {
		return cli.CmdOutput{Stdout: "backup verify: ok (archive integrity verified)"}, nil
	}
	return cli.CmdOutput{Stdout: "ok"}, nil
}
func (c *mockClient) InteractiveCmd(args ...string) *exec.Cmd { return exec.Command("true", args...) }
func (c *mockClient) ListBackups(string) ([]cli.BackupArchive, error) {
	if c.failListBackups {
		return nil, fmt.Errorf("permission denied on /srv/backups")
	}
	return []cli.BackupArchive{
		{Name: "matrix-2026-06-01.tar.gz.age", Path: "/srv/backups/matrix-2026-06-01.tar.gz.age", SizeBytes: 400 * 1024 * 1024, ModTime: time.Date(2026, 6, 1, 3, 0, 0, 0, time.UTC), Encrypted: true},
	}, nil
}

func TestAllTenControlTabsAndFlows(t *testing.T) {
	mc := &mockClient{}
	schema := &cli.SettingsSchema{
		Schema: 1,
		Settings: []cli.SettingMeta{
			{Name: "MATRIX_SERVER_NAME", File: "server", Kind: "servername", Use: "shown", Description: "Server name"},
			{Name: "SYNAPSE_WORKERS", File: "server", Kind: "workers", Default: "0", Use: "advanced", Description: "Generic workers"},
		},
	}
	state := &cli.ConfigState{
		Schema:       1,
		ConfigExists: true,
		DataDir:      "/srv/data",
		BackupDir:    "/srv/backups",
		ConfigValues: map[string]string{"MATRIX_SERVER_NAME": "mx-test.internal"},
		RollbackGens: []cli.RollbackGen{{Name: "last-good", When: "2026-06-01T12:00:00Z"}},
	}
	m := New(mc, schema, state, ui.NewTheme())
	if TabCount != 10 {
		t.Fatalf("expected 10 tabs, got %d", TabCount)
	}

	// Preload snapshots across all 10 tabs and render cleanly at 80 and 120 widths.
	st, _ := mc.StatusWithStats(context.Background())
	m, _ = m.Update(StatusLoadedMsg{Report: st})
	cl, _ := mc.ClientList(context.Background())
	m, _ = m.Update(ClientsLoadedMsg{Report: cl})
	bh, _ := mc.BridgeHealth(context.Background())
	m, _ = m.Update(BridgeHealthLoadedMsg{Report: bh})
	m, _ = m.Update(UsersLoadedMsg{Output: "@alice:mx-test.internal  active\n"})
	rl, _ := mc.RoomList(context.Background(), "", 100)
	m, _ = m.Update(RoomsLoadedMsg{Report: rl})
	rpl, _ := mc.ReportList(context.Background(), 100)
	m, _ = m.Update(ReportsLoadedMsg{Report: rpl})
	ml, _ := mc.MediaList(context.Background(), "user", "@alice:mx-test.internal", 100)
	m.MediaTarget = "@alice:mx-test.internal"
	m, _ = m.Update(MediaLoadedMsg{Report: ml})
	ss, _ := mc.ServerStats(context.Background())
	m, _ = m.Update(StatsLoadedMsg{Report: ss})
	fl, _ := mc.FederationList(context.Background(), 100)
	m, _ = m.Update(FederationLoadedMsg{Report: fl})
	ver, _ := mc.Version(context.Background())
	uc, _ := mc.UpgradeCheck(context.Background())
	chk, _ := mc.UpdateCheck(context.Background())
	up, _ := mc.UpdatePlan(context.Background())
	m, _ = m.Update(UpdatesBundleLoadedMsg{Version: ver, UpgradeCheck: uc, UpdateCheck: chk, UpdatePlan: up})
	tr, _ := mc.Troubleshoot(context.Background())
	m, _ = m.Update(TroubleshootLoadedMsg{Report: tr})
	doc, _ := mc.Doctor(context.Background())
	m, _ = m.Update(DoctorLoadedMsg{Report: doc})

	// Render every single tab at both compact (76) and wide (116) widths, verifying no ANSI escape leak from untrusted data.
	tabKeys := []rune{'1', '2', '3', '4', '5', '6', '7', '8', '9', '0'}
	for idx, rk := range tabKeys {
		m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{rk}})
		if int(m.ActiveTab) != idx {
			t.Fatalf("key %q did not switch to tab %d (got %d)", string(rk), idx, m.ActiveTab)
		}
		for _, w := range []int{76, 116} {
			bar := m.RenderTabBar(w)
			view := m.ViewMain(w)
			if bar == "" || view == "" {
				t.Fatalf("empty render on tab %d width %d", idx, w)
			}
			if strings.Contains(view, "PWN") {
				t.Fatalf("OSC payload leaked on tab %d!", idx)
			}
		}
	}

	// Tab 2: Settings tier filter ('a'/'t') & Setup launcher ('w')
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'2'}})
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'a'}}) // shown
	if len(m.filteredSettings()) != 1 || m.filteredSettings()[0].Name != "MATRIX_SERVER_NAME" {
		t.Fatalf("expected only shown setting after tier toggle, got %+v", m.filteredSettings())
	}
	_, openWiz := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'w'}})
	if msg, ok := openWiz().(OpenSetupMsg); !ok || msg.StartStep != setup.StepIdentity {
		t.Fatalf("expected OpenSetupMsg(StepIdentity), got %#v", msg)
	}

	// Tab 3: Bridges Studio launcher ('b')
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'3'}})
	_, openBr := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'b'}})
	if msg, ok := openBr().(OpenSetupMsg); !ok || msg.StartStep != setup.StepBridges {
		t.Fatalf("expected OpenSetupMsg(StepBridges), got %#v", msg)
	}

	// Tab 4: Users -> inspect devices -> revoke device -> confirm -> RunCmdMsg
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'4'}})
	m, devCmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	m, _ = m.Update(devCmd())
	if !m.ViewingDevices || m.UserDevices == nil {
		t.Fatalf("expected ViewingDevices=true")
	}
	devView := m.ViewMain(100)
	if strings.Contains(devView, "PWN") {
		t.Fatalf("OSC sequence leaked in device display name:\n%s", devView)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'x'}})
	m, revokeCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'y'}})
	revReq, ok := revokeCmd().(RequestRunCmdMsg)
	if !ok || strings.Join(revReq.Args, " ") != "user logout-device @alice:mx-test.internal DEV01" {
		t.Fatalf("unexpected revoke device cmd: %#v", revReq)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})

	// Tab 4: Offboard dry-run -> confirm -> TTY handoff
	m, offCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'o'}})
	m, _ = m.Update(offCmd())
	if m.OffboardPending != "@alice:mx-test.internal" {
		t.Fatalf("expected OffboardPending set")
	}
	m, offTTY := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'y'}})
	if req, ok := offTTY().(RequestTTYMsg); !ok || strings.Join(req.Args, " ") != "user offboard @alice:mx-test.internal" {
		t.Fatalf("unexpected offboard TTY msg: %#v", req)
	}

	// Tab 8: Updates Impact Preview & Rollback TTY handoff
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'8'}})
	updView := m.ViewMain(110)
	if !strings.Contains(updView, "Pre-Update Impact") || !strings.Contains(updView, "warn-forward-db") {
		t.Fatalf("expected Pre-Update Impact preview in Tab 8:\n%s", updView)
	}
	m.UpdatesCursor = 2 // last-good
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	m, rbCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'y'}})
	if req, ok := rbCmd().(RequestTTYMsg); !ok || strings.Join(req.Args, " ") != "rollback --to last-good" {
		t.Fatalf("expected TTY rollback --to last-good, got %#v", req)
	}

	// Tab 9: Guided Restoration Wizard (all 4 steps -> TTY handoff to 'restore <archive>')
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'9'}})
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'w'}})
	if !m.RestoreWizard || m.RestoreStep != 0 {
		t.Fatalf("expected Guided Restoration Wizard at step 0")
	}
	m, verCmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter}) // step 0 -> 1 + verify
	m, _ = m.Update(verCmd())
	if m.RestoreStep != 1 || !strings.Contains(m.RestoreVerifyOut, "verified") {
		t.Fatalf("expected step 1 with verify output, got step=%d out=%q", m.RestoreStep, m.RestoreVerifyOut)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter}) // step 1 -> 2 (paths & key)
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter}) // step 2 -> 3 (final confirm)
	m, resCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'y'}})
	resReq, ok := resCmd().(RequestTTYMsg)
	if !ok || strings.Join(resReq.Args, " ") != "restore /srv/backups/matrix-2026-06-01.tar.gz.age" {
		t.Fatalf("expected TTY restore handoff, got %#v", resReq)
	}

	// Tab 0: Troubleshooting -> TLS Certs + Doctor filter + Logs/Secrets TTY
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'0'}})
	tView := m.ViewMain(110)
	if !strings.Contains(tView, "TLS HOST") || !strings.Contains(tView, "75d") {
		t.Fatalf("expected TLS certificate table in Tab 0:\n%s", tView)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'v'}}) // Doctor sub-view
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'f'}})
	if len(m.filteredDoctorChecks()) != 1 || m.filteredDoctorChecks()[0].State != "fail" {
		t.Fatalf("expected 1 fail check after filter 'f'")
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'v'}}) // Logs & Secrets sub-view
	m.LogsCursor = 1                                                    // synapse
	_, logCmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if req, ok := logCmd().(RequestTTYMsg); !ok || strings.Join(req.Args, " ") != "logs synapse" {
		t.Fatalf("expected TTY 'logs synapse', got %#v", req)
	}
}

func TestParseRenewListOnlyIndentedTargets(t *testing.T) {
	sample := strings.Join([]string{
		"Renewable secrets:",
		"  Homeserver",
		"    form_secret           Synapse web form signing secret",
		"    macaroon_secret_key   Synapse macaroon key",
		"  Not renewable:",
		"    (none)",
		"Run 'eigenmatrix secrets renew <name>' to rotate one.",
	}, "\n")
	got := parseRenewList(sample)
	if len(got) != 2 || !strings.HasPrefix(got[0], "form_secret") || !strings.HasPrefix(got[1], "macaroon_secret_key") {
		t.Fatalf("unexpected parseRenewList result: %#v", got)
	}
}

func TestSecurityReviewFixes(t *testing.T) {
	mc := &mockClient{}
	dir := t.TempDir()
	state := &cli.ConfigState{
		Schema:           1,
		ConfigExists:     true,
		DataDir:          "/srv/data",
		DataExists:       true,
		Initialised:      true,
		ConfigFile:       filepath.Join(dir, "config.env"),
		IntegrationsFile: filepath.Join(dir, "integrations.env"),
		ConfigValues:     map[string]string{"MATRIX_SERVER_NAME": "mx-test.internal"},
	}
	schema := &cli.SettingsSchema{
		Schema: 1,
		Settings: []cli.SettingMeta{
			{Name: "BRIDGE_WHATSAPP", File: "integrations", Kind: "bool", Default: "false", Use: "shown"},
		},
	}
	m := New(mc, schema, state, ui.NewTheme())
	m.Status = &cli.StatusReport{ServerName: "mx-test.internal"}

	// Fix #1: Tab 6 Media single-item quarantine uses 'x' (not 'q').
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'6'}})
	m.MediaTarget = "@alice:mx-test.internal"
	m.Media = &cli.MediaListReport{
		Scope: "user", Target: "@alice:mx-test.internal",
		Media: []cli.MediaItem{{MediaID: "m12345"}},
	}
	_, qCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'x'}})
	req, ok := qCmd().(RequestRunCmdMsg)
	if !ok || strings.Join(req.Args, " ") != "media quarantine mx-test.internal/m12345" {
		t.Fatalf("expected 'x' to emit media quarantine, got %#v", req)
	}

	// Fix #2 & #3: Guided Restoration Wizard survives m.Backups shrinking to empty mid-wizard,
	// toggles --force in Step 3, displays exact command in Step 4, and passes --force to restore.
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'9'}})
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'w'}})
	m, verCmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter}) // Step 0 -> 1 (snapshots RestoreTarget)
	m, _ = m.Update(verCmd())
	// Shrink m.Backups to empty as if async refresh happened mid-wizard -> must NOT panic!
	m.Backups = nil
	_ = m.ViewMain(110)
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter}) // Step 1 -> 2
	step3 := m.ViewMain(110)
	if !strings.Contains(step3, "existing server present") || !strings.Contains(step3, "--force") {
		t.Fatalf("Step 3 must show existing server status and --force toggle:\n%s", step3)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'f'}}) // enable --force
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter})                      // Step 2 -> 3
	step4 := m.ViewMain(110)
	if !strings.Contains(step4, "eigenmatrix restore --force /srv/backups/matrix-2026-06-01.tar.gz.age") {
		t.Fatalf("Step 4 must show exact --force command:\n%s", step4)
	}
	m, resCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'y'}})
	resReq, ok := resCmd().(RequestTTYMsg)
	if !ok || strings.Join(resReq.Args, " ") != "restore --force /srv/backups/matrix-2026-06-01.tar.gz.age" {
		t.Fatalf("expected restore --force TTY handoff, got %#v", resReq)
	}

	// Fix #2: Unsafe archive path starting with '-' is refused before launching restore.
	m.RestoreWizard = true
	m.RestoreStep = 3
	m.RestoreTarget = cli.BackupArchive{Name: "-bad.tar.gz", Path: "-bad.tar.gz"}
	m, badCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'y'}})
	if badCmd != nil {
		t.Fatalf("expected unsafe archive path '-bad.tar.gz' to be refused")
	}

	// Fix #4: Defense-in-depth validation rejects untrusted flag-like IDs in Rooms, Reports, Clients, Rollbacks, Logs, Prompts.
	m.ActiveTab = TabRooms
	m.RoomsSub = 0
	m.ViewingRoom = true
	m.RoomDetail = &cli.RoomDetailReport{RoomID: "-evil-room"}
	m, c1 := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'b'}})
	if m.ConfirmAction != "" || c1 != nil {
		t.Fatalf("expected flag-like room ID to be rejected")
	}
	// Fix #7: Valid room ID in Room Detail 'b' must gate behind confirmation modal (matching Room List).
	m.RoomDetail = &cli.RoomDetailReport{RoomID: "!valid:mx-test.internal"}
	m, c2 := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'b'}})
	if m.ConfirmAction == "" || c2 != nil {
		t.Fatalf("expected Room Detail 'b' to require confirmation modal")
	}
	m.ConfirmAction = ""

	// Reject invalid rollback gen and service name.
	m.ActiveTab = TabUpdates
	m.Rollbacks = []cli.RollbackGen{{Name: "../evil"}}
	m.UpdatesCursor = 2
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if m.ConfirmAction != "" {
		t.Fatalf("expected invalid rollback gen '../evil' to be rejected")
	}
	m.ActiveTab = TabTroubleshoot
	m.DebugSub = 2
	m.SecretsPane = 0
	m.Status = &cli.StatusReport{Services: []cli.ServiceStatus{{Name: "-f"}}}
	m.LogsCursor = 1
	_, logBad := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if logBad != nil {
		t.Fatalf("expected invalid service name '-f' to be rejected")
	}

	// Reject flag-like path in secrets enable --save prompt and verify ValidateSafePath rejects control chars.
	m.PromptMode = promptSecretsEnable
	m.PromptInput.SetValue("-bad-flag-path")
	m, secBad := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if secBad != nil || m.PromptErr == "" {
		t.Fatalf("expected leading '-' in secrets --save path to be rejected")
	}
	if cli.ValidateSafePath("/root/key\x1bfile") || cli.ValidateSafePath("/root/key\nfile") {
		t.Fatalf("expected ValidateSafePath to reject control chars")
	}
	m.closePrompt()

	// Fix #5: LoadingNote sanitized in ViewMain.
	m.ActiveTab = TabDashboard
	m.LoadingNote = "Inspecting \x1b]0;LOADPWN\x07remote"
	if v := m.ViewMain(100); strings.Contains(v, "LOADPWN") {
		t.Fatalf("unsanitized LoadingNote leaked OSC payload:\n%s", v)
	}
	m.LoadingNote = ""

	// Fix #6: SaveSingleSettingCmd deletes newly created file when config check fails (!hadPrev).
	mc.failConfigCheck = true
	saveCmd := m.SaveSingleSettingCmd("BRIDGE_WHATSAPP", "true")
	savedMsg := saveCmd().(SettingSavedMsg)
	if savedMsg.Err == nil {
		t.Fatalf("expected SaveSingleSettingCmd to fail on config check error")
	}
	if _, err := os.Stat(state.IntegrationsFile); !os.IsNotExist(err) {
		t.Fatalf("expected newly created integrations.env to be removed on rollback, stat err=%v", err)
	}

	// Fix #7: Doctor Details guide uses '[w] hint' and Backup Key action has no '[k]' prefix.
	m.ActiveTab = TabTroubleshoot
	m.DebugSub = 1
	m.Doctor = &cli.DoctorReport{Checks: []cli.DoctorCheck{{Section: "storage", ID: "x", State: "hint", Message: "m"}}}
	guide := m.CurrentGuide()
	if !strings.Contains(strings.Join(guide.Options, " "), "[w] hint") {
		t.Fatalf("expected Doctor Details guide to document '[w] hint', got %+v", guide.Options)
	}
	m.ActiveTab = TabRecovery
	m.RestoreWizard = false
	recView := m.ViewMain(110)
	if strings.Contains(recView, "[k] Create age Backup Key") {
		t.Fatalf("Backup Key action must not display misleading '[k]' prefix:\n%s", recView)
	}
}

func TestTopologyScalingRedisGatingAndBots(t *testing.T) {
	mc := &mockClient{}
	dir := t.TempDir()
	state := &cli.ConfigState{
		Schema:           1,
		ConfigExists:     true,
		DataDir:          "/srv/data",
		BackupDir:        "/srv/backups",
		ConfigFile:       filepath.Join(dir, "config.env"),
		IntegrationsFile: filepath.Join(dir, "integrations.env"),
		ConfigValues:     map[string]string{"MATRIX_SERVER_NAME": "mx-test.internal", "SYNAPSE_TOPOLOGY": "balanced"},
		IntegrationsValues: map[string]string{
			"ENABLE_FETCHERY_BOT": "true",
		},
	}
	schema := &cli.SettingsSchema{
		Schema: 1,
		Services: []cli.ServiceMeta{
			{Name: "fetchery_bot", Label: "Fetchery Matrix Bot", Category: "bots", File: "integrations", EnabledSetting: "ENABLE_FETCHERY_BOT", ComposeService: "fetchery-bot", RequiredSettings: []string{"FETCHERY_URL"}, ExtraSettings: []string{"FETCHERY_URL"}, UserSecrets: []string{"FETCHERY_GUEST_TOKEN"}, MasRequiredSecrets: []string{"FETCHERY_BOT_ACCESS_TOKEN"}, GuideKey: "eco:fetchery"},
			{Name: "music_bot", Label: "Matrix Music Bot", Category: "bots", File: "integrations", EnabledSetting: "ENABLE_MUSIC_BOT", ComposeService: "music-bot", RequiresSettings: []string{"ENABLE_CALLS"}, MasRequiredSecrets: []string{"MUSIC_BOT_ACCESS_TOKEN"}, GuideKey: "eco:music"},
		},
		Settings: []cli.SettingMeta{
			{Name: "REDIS_MODE", File: "server", Kind: "redismode", Default: "auto", Use: "advanced"},
			{Name: "REDIS_HOST", File: "server", Kind: "dbhost", Default: "-", Use: "advanced"},
			{Name: "ENABLE_CALLS", File: "server", Kind: "bool", Default: "false", Use: "shown"},
			{Name: "ENABLE_FETCHERY_BOT", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "FETCHERY_URL", File: "integrations", Kind: "url", Default: "-", Use: "advanced"},
			{Name: "ENABLE_MUSIC_BOT", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
		},
	}
	m := New(mc, schema, state, ui.NewTheme())

	// Preload Status, Topology, and Redis snapshots.
	st, _ := mc.StatusWithStats(context.Background())
	m, _ = m.Update(StatusLoadedMsg{Report: st})
	tl, _ := mc.TopologyList(context.Background())
	m, _ = m.Update(TopologyListLoadedMsg{Result: tl})
	ts, _ := mc.TopologyStatus(context.Background())
	m, _ = m.Update(TopologyStatusLoadedMsg{Result: ts})
	td, _ := mc.TopologyDetails(context.Background())
	m, _ = m.Update(TopologyDetailsLoadedMsg{Result: td})
	tr, _ := mc.TopologyRecommend(context.Background())
	m, _ = m.Update(TopologyRecommendLoadedMsg{Result: tr})
	rs, _ := mc.RedisStatus(context.Background())
	m, _ = m.Update(RedisStatusLoadedMsg{Result: rs})

	// 1. Dashboard compact Topology & Redis strip + [s] shortcut to Tab 2 -> Scaling & Topology.
	dashWide := m.ViewMain(116)
	if !strings.Contains(dashWide, "balanced (6w)") || !strings.Contains(dashWide, "[MANAGED]") || !strings.Contains(dashWide, "42/120") {
		t.Fatalf("expected Topology/Redis/PG strip on Dashboard:\n%s", dashWide)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'s'}})
	if m.ActiveTab != TabConfig || m.ConfigSub != 2 {
		t.Fatalf("expected 's' on Dashboard to jump to TabConfig ConfigSub=2, got tab=%v sub=%d", m.ActiveTab, m.ConfigSub)
	}

	// 2. Render Scaling & Topology cleanly at 80x24 (76w) and 120x38 (116w) + ANSI sanitization.
	for _, w := range []int{76, 116} {
		out := m.ViewMain(w)
		if !strings.Contains(out, "balanced") || !strings.Contains(out, "PG Conns:") {
			t.Fatalf("Scaling & Topology view missing expected content at width %d:\n%s", w, out)
		}
		if strings.Contains(out, "TOPOPWN") {
			t.Fatalf("OSC payload leaked in Topology view at width %d:\n%s", w, out)
		}
	}

	// 3. Quick scale [+] on generic worker row (index 1) emits 'topology set custom ...'.
	m.TopoCursor = 1
	_, scaleCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'+'}})
	if scaleCmd == nil {
		t.Fatalf("expected [+] on worker row to emit topology set command")
	}
	scaleReq, ok := scaleCmd().(RequestRunCmdMsg)
	if !ok || !strings.HasPrefix(strings.Join(scaleReq.Args, " "), "topology set custom") {
		t.Fatalf("unexpected quick-scale args: %#v", scaleReq)
	}

	// 4. Managed Valkey row (last row): [l] opens logs valkey, [x] restarts valkey.
	m.TopoCursor = len(m.topologyRows()) - 1
	_, logCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'l'}})
	if req, ok := logCmd().(RequestTTYMsg); !ok || strings.Join(req.Args, " ") != "logs valkey" {
		t.Fatalf("expected managed valkey [l] -> logs valkey, got %#v", req)
	}
	_, rstCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'x'}})
	if req, ok := rstCmd().(RequestRunCmdMsg); !ok || strings.Join(req.Args, " ") != "restart valkey" {
		t.Fatalf("expected managed valkey [x] -> restart valkey, got %#v", req)
	}

	// 5. External Redis lifecycle gating: [l] and [x] MUST be disabled/refused; [X] purge allowed when DataDirRetained.
	m.RedisStatus = &cli.RedisStatusResult{
		Schema: 1, OK: true, Mode: "external", ConfiguredMode: "external", LifecycleManaged: false,
		Host: strP("redis.mx-test.internal"), Port: intP(6379), TLSEnabled: true, Reachable: boolP(true),
		DataDirRetained: true,
	}
	m, extLog := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'l'}})
	if extLog != nil || !strings.Contains(m.StatusNote, "not managed") {
		t.Fatalf("external Redis [l] must be refused, cmd=%v note=%q", extLog, m.StatusNote)
	}
	m, extRst := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'x'}})
	if extRst != nil || !strings.Contains(m.StatusNote, "not managed") {
		t.Fatalf("external Redis [x] must be refused, cmd=%v note=%q", extRst, m.StatusNote)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'X'}})
	if !strings.Contains(m.ConfirmAction, "purge-data") {
		t.Fatalf("expected [X] with DataDirRetained to prompt confirmation, got %q", m.ConfirmAction)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'n'}})

	// 6. Switch Preset picker modal ([P]) -> Enter applies preset.
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'P'}})
	if m.TopoModal != topoModalPresets || !m.IsCapturingInput() {
		t.Fatalf("expected Preset picker modal open and capturing input")
	}
	if v := m.ViewMain(110); !strings.Contains(v, "Switch Synapse Topology Preset") || !strings.Contains(v, "custom:homelab") {
		t.Fatalf("unexpected Preset picker render:\n%s", v)
	}
	m, presetCmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if req, ok := presetCmd().(RequestRunCmdMsg); !ok || strings.Join(req.Args, " ") != "topology set standard" {
		t.Fatalf("expected 'topology set standard', got %#v", req)
	}

	// 7. Custom Topology Editor modal ([c]) -> [S] save-custom prompt + [a] apply.
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'c'}})
	if m.TopoModal != topoModalCustom || !m.IsCapturingInput() {
		t.Fatalf("expected Custom editor modal open")
	}
	if v := m.ViewMain(110); !strings.Contains(v, "Custom Synapse Topology Editor") {
		t.Fatalf("unexpected Custom editor render:\n%s", v)
	}
	m, customCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'a'}})
	if req, ok := customCmd().(RequestRunCmdMsg); !ok || !strings.HasPrefix(strings.Join(req.Args, " "), "topology set custom") {
		t.Fatalf("expected apply custom topology cmd, got %#v", req)
	}

	// 8. Redis Mode / Migration modal ([M]) -> [t] runs live RedisCheck + ANSI sanitization.
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'M'}})
	if m.TopoModal != topoModalRedis {
		t.Fatalf("expected Redis modal open")
	}
	m, rcCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'t'}})
	m, _ = m.Update(rcCmd())
	rcView := m.ViewMain(110)
	if !strings.Contains(rcView, "CHECK OK") || !strings.Contains(rcView, "pubsub") {
		t.Fatalf("expected Redis check steps in Redis modal:\n%s", rcView)
	}
	if strings.Contains(rcView, "REDISPWN") {
		t.Fatalf("OSC payload leaked in Redis check modal:\n%s", rcView)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})

	// 9. ASCII Topology Diagram & Read-Only Details modal ([d]).
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'d'}})
	if m.TopoModal != topoModalDiagram {
		t.Fatalf("expected Diagram modal open")
	}
	diagView := m.ViewMain(116)
	if !strings.Contains(diagView, "edge :8008") || !strings.Contains(diagView, "[AUTO]") {
		t.Fatalf("expected ASCII architecture diagram and provenance tags:\n%s", diagView)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})

	// 10. Tab 3 Bridges & Bots includes fetchery-bot & music-bot + Music Bot Calls prerequisite guard.
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'3'}})
	rows := m.bridgeBotRows()
	ftIdx, muIdx := -1, -1
	for i, r := range rows {
		if r.Service == "fetchery-bot" {
			ftIdx = i
		}
		if r.Service == "music-bot" {
			muIdx = i
		}
	}
	if ftIdx < 0 || muIdx < 0 {
		t.Fatalf("Tab 3 missing fetchery-bot (%d) or music-bot (%d)", ftIdx, muIdx)
	}
	if !strings.Contains(rows[muIdx].Detail, "ENABLE_CALLS=true") {
		t.Fatalf("expected music-bot Calls prerequisite note, got %q", rows[muIdx].Detail)
	}
	m.BridgeCursor = muIdx
	m, toggleCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'t'}})
	if toggleCmd != nil || !strings.Contains(m.StatusNote, "ENABLE_CALLS=true") || m.StatusLevel != statusWarn {
		t.Fatalf("expected music-bot toggle refused with statusWarn when ENABLE_CALLS!=true, cmd=%v note=%q level=%v", toggleCmd, m.StatusNote, m.StatusLevel)
	}
}

func TestTopologyReviewHardeningFindings(t *testing.T) {
	mc := &mockClient{}
	dir := t.TempDir()
	state := &cli.ConfigState{
		Schema:           1,
		ConfigExists:     true,
		ConfigFile:       filepath.Join(dir, "config.env"),
		IntegrationsFile: filepath.Join(dir, "integrations.env"),
		ConfigValues:     map[string]string{"MATRIX_SERVER_NAME": "mx-test.internal", "SYNAPSE_TOPOLOGY": "balanced"},
	}
	schema := &cli.SettingsSchema{
		Schema: 1,
		Settings: []cli.SettingMeta{
			{Name: "REDIS_MODE", File: "server", Kind: "redismode", Default: "auto", Use: "advanced"},
			{Name: "REDIS_PASSWORD", File: "-", Kind: "secret", Use: "secret"},
		},
	}
	m := New(mc, schema, state, ui.NewTheme())
	m.ActiveTab = TabConfig
	m.ConfigSub = 2

	// Preload caches
	tl, _ := mc.TopologyList(context.Background())
	td, _ := mc.TopologyDetails(context.Background())
	ts, _ := mc.TopologyStatus(context.Background())
	rs, _ := mc.RedisStatus(context.Background())
	tr, _ := mc.TopologyRecommend(context.Background())
	rc, _ := mc.RedisCheck(context.Background())
	m.TopologyList = tl
	m.TopologyDetails = td
	m.TopologyStatus = ts
	m.RedisStatus = rs
	m.TopologyRecommend = tr
	m.RedisCheck = rc

	// Finding #1: UpdateState invalidates stale TopologyDetails & TopologyList and RefreshAllCmd reloads them.
	m.UpdateState(state)
	if m.TopologyDetails != nil || m.TopologyList != nil || !m.topoCacheDirty {
		t.Fatalf("UpdateState must invalidate stale TopologyDetails/TopologyList and mark dirty")
	}
	batchCmd := m.RefreshAllCmd()
	if batchCmd == nil {
		t.Fatalf("expected non-nil RefreshAllCmd")
	}
	batchMsg, ok := batchCmd().(tea.BatchMsg)
	if !ok {
		t.Fatalf("expected tea.BatchMsg from RefreshAllCmd, got %T", batchCmd())
	}
	gotDetails, gotList := false, false
	for _, subCmd := range batchMsg {
		if subCmd == nil {
			continue
		}
		switch msg := subCmd().(type) {
		case TopologyDetailsLoadedMsg:
			gotDetails = true
			m, _ = m.Update(msg)
		case TopologyListLoadedMsg:
			gotList = true
			m, _ = m.Update(msg)
		}
	}
	if !gotDetails || !gotList || m.TopologyDetails == nil || m.TopologyList == nil {
		t.Fatalf("RefreshAllCmd must reload TopologyDetails (%v) and TopologyList (%v)", gotDetails, gotList)
	}

	// Finding #4: applyCustomDraftEdit validates memlimit & cpulimit strictly.
	if err := m.applyCustomDraftEdit("worker_mem_limit", "64m"); err == nil {
		t.Fatalf("expected worker_mem_limit=64m to fail")
	}
	if err := m.applyCustomDraftEdit("worker_mem_limit", "--dry-run"); err == nil {
		t.Fatalf("expected flag-like worker_mem_limit to fail")
	}
	if err := m.applyCustomDraftEdit("main_mem_limit", "128g"); err == nil {
		t.Fatalf("expected main_mem_limit=128g to fail")
	}
	if err := m.applyCustomDraftEdit("worker_cpus", "0.1"); err == nil {
		t.Fatalf("expected worker_cpus=0.1 to fail")
	}
	if err := m.applyCustomDraftEdit("worker_mem_limit", "512m"); err != nil {
		t.Fatalf("expected worker_mem_limit=512m to pass: %v", err)
	}
	if err := m.applyCustomDraftEdit("worker_cpus", "1.5"); err != nil {
		t.Fatalf("expected worker_cpus=1.5 to pass: %v", err)
	}

	// Finding #5: ViewMain renders StatusNote, LoadingNote, and RedisErr inside topology modals.
	m.TopoModal = topoModalRedis
	m.RedisErr = "probe timeout"
	m.StatusNote = "Check failed note"
	modalView := m.ViewMain(76)
	if !strings.Contains(modalView, "probe timeout") || !strings.Contains(modalView, "Check failed note") {
		t.Fatalf("expected RedisErr and StatusNote visible in Redis modal:\n%s", modalView)
	}
	m.RedisErr = ""
	m.StatusNote = ""

	// Finding #6: All 4 topology modals fit strictly within width at both compact (76) and wide-left (73) and wide (116).
	for _, modal := range []topoModalKind{topoModalPresets, topoModalCustom, topoModalRedis, topoModalDiagram} {
		m.TopoModal = modal
		for _, w := range []int{73, 76, 116} {
			out := m.ViewMain(w)
			for lineIdx, line := range strings.Split(out, "\n") {
				if lw := lipgloss.Width(line); lw > w {
					t.Errorf("modal %d width %d line %d overflowed (%d > %d): %q", modal, w, lineIdx, lw, w, line)
				}
			}
		}
	}

	// Finding #8: [X] in Custom Editor directs user to [P] Preset Picker; [X] in Preset Picker deletes highlighted custom:<name>.
	m.TopoModal = topoModalCustom
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'X'}})
	if m.TopoModal != topoModalPresets || !strings.Contains(m.StatusNote, "custom:<name>") {
		t.Fatalf("expected [X] in Custom Editor to open Preset Picker with guidance, got modal=%v note=%q", m.TopoModal, m.StatusNote)
	}
	// PresetCursor is positioned at first saved custom (custom:homelab); pressing X asks to delete custom:homelab.
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'X'}})
	if !strings.Contains(m.ConfirmAction, "custom:homelab") {
		t.Fatalf("expected [X] in Preset Picker to target custom:homelab, got %q", m.ConfirmAction)
	}
	m.ConfirmAction = ""

	// Finding #10a: DiagramScroll is capped on repeated 'down' presses.
	m.TopoModal = topoModalDiagram
	m.DiagramScroll = 0
	for i := 0; i < 200; i++ {
		m, _ = m.Update(tea.KeyMsg{Type: tea.KeyDown})
	}
	maxExpected := len(m.buildTopologyDiagramAndDetails()) - 12
	if maxExpected < 0 {
		maxExpected = 0
	}
	if m.DiagramScroll > maxExpected {
		t.Fatalf("DiagramScroll overshot max (%d > %d)", m.DiagramScroll, maxExpected)
	}
	m.TopoModal = topoModalNone

	// Finding #10b: [X] Purge Valkey only shown when DataDirRetained && !LifecycleManaged, with clear external-untouched note.
	if v := m.ViewMain(116); strings.Contains(v, "Purge Valkey") {
		t.Fatalf("managed Valkey must not show Purge Valkey action")
	}
	m.RedisStatus = &cli.RedisStatusResult{Mode: "external", LifecycleManaged: false, DataDirRetained: true}
	if v := m.ViewMain(116); !strings.Contains(v, "[X] Purge Valkey") {
		t.Fatalf("retained inactive Valkey dir must show [X] Purge Valkey:\n%s", v)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'X'}})
	if !strings.Contains(m.ConfirmAction, "external Redis is untouched") {
		t.Fatalf("purge confirmation must clarify external Redis is untouched, got %q", m.ConfirmAction)
	}
	m.ConfirmAction = ""

	// Finding #10c: SaveConfigUpdatesCmd fails closed when schema == nil.
	mNoSchema := New(mc, nil, state, ui.NewTheme())
	res := mNoSchema.SaveConfigUpdatesCmd("REDIS_MODE", map[string]string{"REDIS_MODE": "external"})().(SettingSavedMsg)
	if res.Err == nil || !strings.Contains(res.Err.Error(), "schema") {
		t.Fatalf("expected SaveConfigUpdatesCmd to fail closed when schema==nil, got %+v", res)
	}
}

func testServiceWorkflowSchema() *cli.SettingsSchema {
	return &cli.SettingsSchema{
		Schema:  1,
		Version: "1.0.0",
		Bridges: []cli.BridgeMeta{
			{Name: "whatsapp", Label: "WhatsApp", EnabledSetting: "BRIDGE_WHATSAPP", ComposeService: "bridge-whatsapp", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
			{Name: "telegram", Label: "Telegram", EnabledSetting: "BRIDGE_TELEGRAM", ComposeService: "bridge-telegram", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true, ExtraSettings: []string{"BRIDGE_TELEGRAM_API_ID", "BRIDGE_TELEGRAM_API_HASH"}, RequiredSettings: []string{"BRIDGE_TELEGRAM_API_ID"}, UserSecrets: []string{"BRIDGE_TELEGRAM_API_HASH"}},
			{Name: "email", Label: "Email (Postmoogle)", EnabledSetting: "BRIDGE_EMAIL", ComposeService: "bridge-email", Encryption: "native", ExtraSettings: []string{"BRIDGE_EMAIL_DOMAIN", "BRIDGE_EMAIL_RELAY_PASSWORD"}, UserSecrets: []string{"BRIDGE_EMAIL_RELAY_PASSWORD"}, UnsupportedAuth: []string{"mas"}},
		},
		Services: []cli.ServiceMeta{
			{Name: "hookshot", Label: "Hookshot (Webhooks/Forges)", Category: "webhooks", File: "integrations", EnabledSetting: "ENABLE_WEBHOOKS", ComposeService: "hookshot", HostSetting: "WEBHOOKS_HOST", PortSetting: "WEBHOOKS_PORT", DefaultPort: intP(8084), DefaultHostPrefix: "hooks", RequiredSettings: []string{"WEBHOOKS_HOST"}, ExtraSettings: []string{"WEBHOOKS_HOST", "WEBHOOKS_PORT", "WEBHOOKS_GITHUB"}, UserSecrets: []string{"WEBHOOKS_GITHUB_WEBHOOK_SECRET"}, GuideKey: "forge:github"},
			{Name: "draupnir", Label: "Draupnir Moderation Bot", Category: "moderation", File: "integrations", EnabledSetting: "ENABLE_DRAUPNIR", ComposeService: "draupnir", UnsupportedAuth: []string{"mas"}, ExtraSettings: []string{"DRAUPNIR_USERNAME", "DRAUPNIR_MANAGEMENT_ROOM"}, GuideKey: "eco:draupnir"},
			{Name: "sygnal", Label: "Sygnal Push Gateway", Category: "push", File: "server", EnabledSetting: "ENABLE_SYGNAL", ComposeService: "sygnal", HostSetting: "SYGNAL_HOST", PortSetting: "SYGNAL_PORT", DefaultPort: intP(8088), DefaultHostPrefix: "push", RequiredSettings: []string{"SYGNAL_HOST"}, ExtraSettings: []string{"SYGNAL_HOST", "SYGNAL_PORT"}, GuideKey: "eco:sygnal"},
			{Name: "ai_bot", Label: "Baibot AI Chatbot", Category: "ai", File: "integrations", EnabledSetting: "ENABLE_AI_BOT", ComposeService: "baibot", RequiredSettings: []string{"AI_BOT_MODEL"}, ConditionalRequired: []cli.ConditionalReq{{WhenKey: "AI_BOT_PROVIDER", WhenValues: []string{"ollama", "openai-compatible"}, Setting: "AI_BOT_BASE_URL"}}, UnsupportedAuth: []string{"mas"}, RequiresPasswords: true, ExtraSettings: []string{"AI_BOT_USERNAME", "AI_BOT_PROVIDER", "AI_BOT_BASE_URL", "AI_BOT_MODEL", "AI_BOT_ALLOWED_USERS"}, UserSecrets: []string{"AI_BOT_API_KEY"}, GuideKey: "eco:baibot"},
			{Name: "fetchery_bot", Label: "Fetchery Matrix Bot", Category: "bots", File: "integrations", EnabledSetting: "ENABLE_FETCHERY_BOT", ComposeService: "fetchery-bot", PortSetting: "FETCHERY_BOT_WEBHOOK_PORT", DefaultPort: intP(8098), RequiredSettings: []string{"FETCHERY_URL"}, ExtraSettings: []string{"FETCHERY_BOT_USERNAME", "FETCHERY_URL", "FETCHERY_PUBLIC_URL", "FETCHERY_BOT_AUTO_JOIN", "FETCHERY_BOT_WEBHOOK_PORT"}, UserSecrets: []string{"FETCHERY_GUEST_TOKEN"}, MasRequiredSecrets: []string{"FETCHERY_BOT_ACCESS_TOKEN"}, GuideKey: "eco:fetchery"},
			{Name: "music_bot", Label: "Matrix Music Bot", Category: "bots", File: "integrations", EnabledSetting: "ENABLE_MUSIC_BOT", ComposeService: "music-bot", RequiresSettings: []string{"ENABLE_CALLS"}, ExtraSettings: []string{"MUSIC_BOT_USERNAME", "MUSIC_BOT_AUTO_ACCEPT_INVITES"}, MasRequiredSecrets: []string{"MUSIC_BOT_ACCESS_TOKEN"}, GuideKey: "eco:music"},
		},
		Settings: []cli.SettingMeta{
			{Name: "MATRIX_SERVER_NAME", File: "server", Kind: "host", Default: "-", Use: "shown"},
			{Name: "MATRIX_HOMESERVER_HOST", File: "server", Kind: "host", Default: "-", Use: "shown"},
			{Name: "AUTH", File: "server", Kind: "synapse|mas", Default: "synapse", Use: "shown"},
			{Name: "PASSWORDS", File: "server", Kind: "bool", Default: "true", Use: "shown"},
			{Name: "ENABLE_CALLS", File: "server", Kind: "bool", Default: "false", Use: "shown"},
			{Name: "ENABLE_SYGNAL", File: "server", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "SYGNAL_HOST", File: "server", Kind: "host", Default: "-", Use: "advanced", Description: "Public hostname for Sygnal push gateway."},
			{Name: "SYGNAL_PORT", File: "server", Kind: "port", Default: "8088", Use: "advanced"},
			{Name: "BRIDGE_WHATSAPP", File: "integrations", Kind: "bool", Default: "false", Use: "shown"},
			{Name: "BRIDGE_WHATSAPP_USERS", File: "integrations", Kind: "bridgeusers", Default: "all", Use: "shown"},
			{Name: "BRIDGE_WHATSAPP_ADMINS", File: "integrations", Kind: "bridgeadmins", Default: "-", Use: "shown"},
			{Name: "BRIDGE_WHATSAPP_HISTORY", File: "integrations", Kind: "history", Default: "-", Use: "shown"},
			{Name: "BRIDGE_WHATSAPP_ENCRYPTION", File: "integrations", Kind: "off|on|required", Default: "-", Use: "advanced"},
			{Name: "BRIDGE_WHATSAPP_RELAY", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "BRIDGE_TELEGRAM", File: "integrations", Kind: "bool", Default: "false", Use: "shown"},
			{Name: "BRIDGE_TELEGRAM_API_ID", File: "integrations", Kind: "apiid", Default: "-", Use: "shown"},
			{Name: "BRIDGE_TELEGRAM_API_HASH", File: "-", Kind: "secret", Default: "-", Use: "secret"},
			{Name: "BRIDGE_EMAIL", File: "integrations", Kind: "bool", Default: "false", Use: "shown"},
			{Name: "BRIDGE_EMAIL_DOMAIN", File: "integrations", Kind: "host", Default: "-", Use: "advanced"},
			{Name: "BRIDGE_EMAIL_RELAY_PASSWORD", File: "-", Kind: "secret", Default: "-", Use: "secret"},
			{Name: "ENABLE_WEBHOOKS", File: "integrations", Kind: "bool", Default: "false", Use: "shown"},
			{Name: "WEBHOOKS_HOST", File: "integrations", Kind: "host", Default: "-", Use: "shown", Description: "Public hostname used in generated webhook URLs."},
			{Name: "WEBHOOKS_PORT", File: "integrations", Kind: "port", Default: "8084", Use: "shown"},
			{Name: "WEBHOOKS_GITHUB", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "WEBHOOKS_GITHUB_WEBHOOK_SECRET", File: "-", Kind: "secret", Default: "-", Use: "secret"},
			{Name: "ENABLE_DRAUPNIR", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "DRAUPNIR_USERNAME", File: "integrations", Kind: "text", Default: "draupnir", Use: "advanced"},
			{Name: "DRAUPNIR_MANAGEMENT_ROOM", File: "integrations", Kind: "text", Default: "-", Use: "advanced"},
			{Name: "ENABLE_AI_BOT", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "AI_BOT_USERNAME", File: "integrations", Kind: "text", Default: "ai", Use: "advanced"},
			{Name: "AI_BOT_PROVIDER", File: "integrations", Kind: "openai|anthropic|ollama|openai-compatible", Default: "openai", Use: "advanced"},
			{Name: "AI_BOT_BASE_URL", File: "integrations", Kind: "url", Default: "-", Use: "advanced", Description: "Base API URL for Baibot (required for ollama and openai-compatible)."},
			{Name: "AI_BOT_MODEL", File: "integrations", Kind: "text", Default: "gpt-4o-mini", Use: "advanced"},
			{Name: "AI_BOT_ALLOWED_USERS", File: "integrations", Kind: "text", Default: "-", Use: "advanced"},
			{Name: "AI_BOT_API_KEY", File: "-", Kind: "secret", Default: "-", Use: "secret"},
			{Name: "ENABLE_FETCHERY_BOT", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "FETCHERY_BOT_USERNAME", File: "integrations", Kind: "text", Default: "fetchery", Use: "advanced"},
			{Name: "FETCHERY_URL", File: "integrations", Kind: "url", Default: "-", Use: "advanced", Description: "Base URL of the Fetchery API reachable from fetchery-bot."},
			{Name: "FETCHERY_PUBLIC_URL", File: "integrations", Kind: "url", Default: "-", Use: "advanced"},
			{Name: "FETCHERY_BOT_AUTO_JOIN", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "FETCHERY_BOT_WEBHOOK_PORT", File: "integrations", Kind: "port", Default: "8098", Use: "advanced"},
			{Name: "FETCHERY_GUEST_TOKEN", File: "-", Kind: "secret", Default: "-", Use: "secret"},
			{Name: "FETCHERY_BOT_ACCESS_TOKEN", File: "-", Kind: "secret", Default: "-", Use: "secret"},
			{Name: "ENABLE_MUSIC_BOT", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "MUSIC_BOT_USERNAME", File: "integrations", Kind: "text", Default: "musicbot", Use: "advanced"},
			{Name: "MUSIC_BOT_AUTO_ACCEPT_INVITES", File: "integrations", Kind: "bool", Default: "false", Use: "advanced"},
			{Name: "MUSIC_BOT_ACCESS_TOKEN", File: "-", Kind: "secret", Default: "-", Use: "secret"},
		},
	}
}

func TestSchemaDrivenServiceConfigWorkflow(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "config.env")
	intPath := filepath.Join(dir, "integrations.env")
	origCfg := "MATRIX_SERVER_NAME=mx-test.internal\nMATRIX_HOMESERVER_HOST=matrix.mx-test.internal\nAUTH=synapse\nPASSWORDS=true\n"
	if err := os.WriteFile(cfgPath, []byte(origCfg), 0o600); err != nil {
		t.Fatalf("write config.env: %v", err)
	}

	mc := &mockClient{}
	state := &cli.ConfigState{
		Schema:           1,
		ConfigExists:     true,
		Initialised:      true,
		ConfigFile:       cfgPath,
		IntegrationsFile: intPath,
		ConfigValues: map[string]string{
			"MATRIX_SERVER_NAME":     "mx-test.internal",
			"MATRIX_HOMESERVER_HOST": "matrix.mx-test.internal",
			"AUTH":                   "synapse",
			"PASSWORDS":              "true",
		},
		IntegrationsValues: map[string]string{},
	}
	schema := testServiceWorkflowSchema()
	m := New(mc, schema, state, ui.NewTheme())
	m.ActiveTab = TabBridges

	findRow := func(enableKey string) int {
		for i, r := range m.bridgeBotRows() {
			if r.EnableKey == enableKey {
				return i
			}
		}
		t.Fatalf("row for %s not found in Tab 3", enableKey)
		return -1
	}

	// 1. Tab 3 [t] on Fetchery (missing FETCHERY_URL) auto-opens SvcModal with Enable=true & cursor on FETCHERY_URL, zero disk write!
	m.BridgeCursor = findRow("ENABLE_FETCHERY_BOT")
	m, cmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'t'}})
	if cmd != nil || m.SvcModal == nil || !m.IsCapturingInput() {
		t.Fatalf("expected [t] on Fetchery to open SvcModal without doomed save, cmd=%v modal=%v", cmd, m.SvcModal)
	}
	if m.SvcModal.Draft["ENABLE_FETCHERY_BOT"] != "true" {
		t.Fatalf("expected modal Draft ENABLE_FETCHERY_BOT=true, got %q", m.SvcModal.Draft["ENABLE_FETCHERY_BOT"])
	}
	if cur := m.SvcModal.Fields[m.SvcModal.Cursor]; cur.Key != "FETCHERY_URL" {
		t.Fatalf("expected cursor on FETCHERY_URL, got %q", cur.Key)
	}
	// Pressing [s] while FETCHERY_URL is still empty fails locally with red error inside modal (no disk touch).
	m, saveCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'s'}})
	if saveCmd != nil || !strings.Contains(m.SvcModal.Err, "FETCHERY_URL") {
		t.Fatalf("expected local missing-field error for FETCHERY_URL, cmd=%v err=%q", saveCmd, m.SvcModal.Err)
	}
	if _, err := os.Stat(intPath); !os.IsNotExist(err) {
		t.Fatalf("integrations.env must not be touched when required field is missing")
	}

	// Inline-edit FETCHERY_URL inside modal, then press [u] Save & Apply!
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if !m.SvcModal.Editing {
		t.Fatalf("expected inline editing active on FETCHERY_URL")
	}
	for _, r := range "http://fetchery:8000" {
		m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{r}})
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if m.SvcModal.Editing || m.SvcModal.Draft["FETCHERY_URL"] != "http://fetchery:8000" {
		t.Fatalf("expected FETCHERY_URL committed in draft, editing=%v draft=%q", m.SvcModal.Editing, m.SvcModal.Draft["FETCHERY_URL"])
	}

	// Secret TTY handoff inside SvcModal preserves the open modal & unsaved draft!
	secIdx := -1
	for i, f := range m.SvcModal.Fields {
		if f.Key == "FETCHERY_GUEST_TOKEN" {
			secIdx = i
			break
		}
	}
	if secIdx < 0 {
		t.Fatalf("expected FETCHERY_GUEST_TOKEN secret action inside Fetchery modal")
	}
	m.SvcModal.Cursor = secIdx
	m, secCmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if secCmd == nil {
		t.Fatalf("expected TTY command on secret row")
	}
	if req, ok := secCmd().(RequestTTYMsg); !ok || strings.Join(req.Args, " ") != "secrets set FETCHERY_GUEST_TOKEN" {
		t.Fatalf("unexpected secret TTY request: %#v", req)
	}
	if m.SvcModal == nil || m.SvcModal.Draft["FETCHERY_URL"] != "http://fetchery:8000" {
		t.Fatalf("SvcModal and unsaved draft must stay intact across secret TTY handoff")
	}

	// Press [u] Save & Apply -> writes integrations.env and emits RequestTTYMsg for 'up' after SettingSavedMsg!
	m, upSaveCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'u'}})
	if upSaveCmd == nil {
		t.Fatalf("expected SaveSettingsBatchCmd from [u]")
	}
	savedMsg := upSaveCmd().(SettingSavedMsg)
	if savedMsg.Err != nil || !savedMsg.RunUpAfter {
		t.Fatalf("expected successful Save & Apply msg, got %+v", savedMsg)
	}
	rawInt, err := os.ReadFile(intPath)
	if err != nil || !strings.Contains(string(rawInt), "ENABLE_FETCHERY_BOT=true") || !strings.Contains(string(rawInt), "FETCHERY_URL=http://fetchery:8000") {
		t.Fatalf("unexpected integrations.env content (%v):\n%s", err, string(rawInt))
	}
	m, afterCmd := m.Update(savedMsg)
	if m.SvcModal != nil || m.StatusLevel != statusOK {
		t.Fatalf("expected modal closed & statusOK after save, modal=%v level=%v", m.SvcModal, m.StatusLevel)
	}
	batchMsg, ok := afterCmd().(tea.BatchMsg)
	if !ok {
		t.Fatalf("expected tea.BatchMsg (refresh + up TTY) after Save & Apply, got %T", afterCmd())
	}
	sawRefresh, sawUp := false, false
	for _, sc := range batchMsg {
		switch msg := sc().(type) {
		case RequestRefreshStateMsg:
			sawRefresh = true
		case RequestTTYMsg:
			if strings.Join(msg.Args, " ") == "up" {
				sawUp = true
			}
		}
	}
	if !sawRefresh || !sawUp {
		t.Fatalf("expected both RequestRefreshStateMsg (%v) and 'up' RequestTTYMsg (%v)", sawRefresh, sawUp)
	}

	// 2. Conditional required validation on Baibot: AI_BOT_PROVIDER=ollama requires AI_BOT_BASE_URL dynamically!
	state.IntegrationsValues["AI_BOT_PROVIDER"] = "ollama"
	m.BridgeCursor = findRow("ENABLE_AI_BOT")
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'t'}})
	if cmd != nil || m.SvcModal == nil {
		t.Fatalf("expected [t] on Baibot with provider=ollama to open SvcModal")
	}
	if cur := m.SvcModal.Fields[m.SvcModal.Cursor]; cur.Key != "AI_BOT_BASE_URL" {
		t.Fatalf("expected cursor jumped to conditional required AI_BOT_BASE_URL, got %q", cur.Key)
	}
	m, saveCmd = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'s'}})
	if saveCmd != nil || !strings.Contains(m.SvcModal.Err, "AI_BOT_BASE_URL") {
		t.Fatalf("expected conditional required error for AI_BOT_BASE_URL, cmd=%v err=%q", saveCmd, m.SvcModal.Err)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})
	delete(state.IntegrationsValues, "AI_BOT_PROVIDER")

	// 3. Hookshot host auto-prefill (<default_host_prefix>.<MATRIX_SERVER_NAME>) when enabling via [c] -> toggle ON.
	m.BridgeCursor = findRow("ENABLE_WEBHOOKS")
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'c'}})
	if m.SvcModal == nil {
		t.Fatalf("expected [c] to open Hookshot modal")
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter}) // toggle ENABLE_WEBHOOKS -> true
	if m.SvcModal.Draft["WEBHOOKS_HOST"] != "hooks.mx-test.internal" {
		t.Fatalf("expected default_host_prefix auto-prefill hooks.mx-test.internal, got %q", m.SvcModal.Draft["WEBHOOKS_HOST"])
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})

	// 4. Tab 2 (Settings) setting ENABLE_FETCHERY_BOT=true opens the exact same SvcModal!
	delete(state.IntegrationsValues, "FETCHERY_URL")
	m.ActiveTab = TabConfig
	m.ConfigSub = 0
	m.PromptMode = promptEditSetting
	m.PromptContext = "ENABLE_FETCHERY_BOT"
	m.PromptInput.SetValue("true")
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if cmd != nil || m.PromptMode != promptNone || m.SvcModal == nil || m.SvcModal.Desc.Name != "fetchery_bot" {
		t.Fatalf("expected Tab 2 ENABLE_FETCHERY_BOT=true to open Fetchery SvcModal, prompt=%v modal=%v", m.PromptMode, m.SvcModal)
	}
	if m.SvcModal.Fields[m.SvcModal.Cursor].Key != "FETCHERY_URL" {
		t.Fatalf("expected cursor on FETCHERY_URL from Tab 2 intercept, got %q", m.SvcModal.Fields[m.SvcModal.Cursor].Key)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})

	// 5. Precondition refusals (AUTH=mas on Draupnir & Email, PASSWORDS=false on Baibot, ENABLE_CALLS=false on Music Bot)
	//    must NEVER produce statusOK and must include MAS-required secrets when AUTH=mas.
	state.ConfigValues["AUTH"] = "mas"
	m.ActiveTab = TabBridges
	m.BridgeCursor = findRow("ENABLE_DRAUPNIR")
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'t'}})
	if cmd != nil || m.StatusLevel == statusOK || !strings.Contains(m.StatusNote, "AUTH=mas") {
		t.Fatalf("expected Draupnir refused under AUTH=mas with non-OK level, cmd=%v level=%v note=%q", cmd, m.StatusLevel, m.StatusNote)
	}
	// Tab 2 Settings also blocks ENABLE_DRAUPNIR=true under AUTH=mas inside prompt.
	m.ActiveTab = TabConfig
	m.ConfigSub = 0
	m.PromptMode = promptEditSetting
	m.PromptContext = "ENABLE_DRAUPNIR"
	m.PromptInput.SetValue("true")
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if cmd != nil || m.PromptMode != promptEditSetting || !strings.Contains(m.PromptErr, "AUTH=mas") {
		t.Fatalf("expected Tab 2 ENABLE_DRAUPNIR=true blocked by AUTH=mas, mode=%v err=%q", m.PromptMode, m.PromptErr)
	}
	m.closePrompt()

	// Under AUTH=mas, Fetchery modal exposes FETCHERY_BOT_ACCESS_TOKEN marked MasSecret.
	m.ActiveTab = TabBridges
	m.BridgeCursor = findRow("ENABLE_FETCHERY_BOT")
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'c'}})
	sawMasTok := false
	for _, f := range m.SvcModal.Fields {
		if f.Key == "FETCHERY_BOT_ACCESS_TOKEN" && f.Kind == svcFieldSecret && f.MasSecret {
			sawMasTok = true
		}
	}
	if !sawMasTok {
		t.Fatalf("expected FETCHERY_BOT_ACCESS_TOKEN MAS secret action under AUTH=mas")
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})

	// PASSWORDS=false blocks Baibot.
	state.ConfigValues["AUTH"] = "synapse"
	state.ConfigValues["PASSWORDS"] = "false"
	m.BridgeCursor = findRow("ENABLE_AI_BOT")
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'t'}})
	if cmd != nil || m.StatusLevel == statusOK || !strings.Contains(m.StatusNote, "PASSWORDS=true") {
		t.Fatalf("expected Baibot refused when PASSWORDS=false, cmd=%v level=%v note=%q", cmd, m.StatusLevel, m.StatusNote)
	}
	state.ConfigValues["PASSWORDS"] = "true"

	// 6. [Enter] on off/pending service opens Configure modal; [l]/[r] on off/pending warns (statusWarn);
	//    stale BridgeHealth never overrides authoritative m.state; [Enter] on running service opens logs.
	m.BridgeCursor = findRow("BRIDGE_WHATSAPP")
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'l'}})
	if cmd != nil || m.StatusLevel != statusWarn || !strings.Contains(m.StatusNote, "is off") {
		t.Fatalf("expected [l] on off service to set statusWarn, cmd=%v level=%v note=%q", cmd, m.StatusLevel, m.StatusNote)
	}
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if cmd != nil || m.SvcModal == nil || m.SvcModal.Desc.Name != "whatsapp" {
		t.Fatalf("expected [Enter] on off service to open Configure modal, cmd=%v modal=%v", cmd, m.SvcModal)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})

	// Newly enabled in m.state while stale BridgeHealth still says Enabled=false -> state is "pending", not "off"!
	state.IntegrationsValues["BRIDGE_WHATSAPP"] = "true"
	m.BridgeHealth = &cli.BridgeHealthReport{
		Schema:  1,
		Bridges: []cli.BridgeHealthEntry{{Name: "whatsapp", Enabled: false, Running: false, Health: "-"}},
	}
	waRow := m.bridgeBotRows()[findRow("BRIDGE_WHATSAPP")]
	if !waRow.Enabled || waRow.State != "pending" || !strings.Contains(waRow.Detail, "[u]") {
		t.Fatalf("expected authoritative pending row for newly enabled bridge, got %+v", waRow)
	}
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'l'}})
	if cmd != nil || m.StatusLevel != statusWarn || !strings.Contains(m.StatusNote, "pending") {
		t.Fatalf("expected [l] on pending service to set statusWarn, cmd=%v level=%v note=%q", cmd, m.StatusLevel, m.StatusNote)
	}
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if cmd != nil || m.SvcModal == nil || m.SvcModal.Desc.Name != "whatsapp" {
		t.Fatalf("expected [Enter] on pending service to open Configure modal, cmd=%v modal=%v", cmd, m.SvcModal)
	}
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})

	// Once running in BridgeHealth / Status, [Enter] opens logs.
	m.BridgeHealth = &cli.BridgeHealthReport{
		Schema:  1,
		Bridges: []cli.BridgeHealthEntry{{Name: "whatsapp", Enabled: true, Running: true, Health: "healthy"}},
	}
	m, cmd = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if cmd == nil {
		t.Fatalf("expected [Enter] on running service to open logs")
	}
	if req, ok := cmd().(RequestTTYMsg); !ok || strings.Join(req.Args, " ") != "logs bridge-whatsapp" {
		t.Fatalf("unexpected logs TTY request: %#v", req)
	}

	// RefreshAllCmd includes LoadBridgeHealthCmd when on TabBridges (or when BridgeHealth is cached).
	if refCmd := m.RefreshAllCmd(); refCmd != nil {
		sawBH := false
		if bm, ok := refCmd().(tea.BatchMsg); ok {
			for _, sc := range bm {
				if sc == nil {
					continue
				}
				if _, ok := sc().(BridgeHealthLoadedMsg); ok {
					sawBH = true
				}
			}
		}
		if !sawBH {
			t.Fatalf("expected RefreshAllCmd to reload BridgeHealth when on TabBridges")
		}
	}

	// 7. Atomic dual-file write + dual-file rollback on config check failure (keeps SvcModal open with draft & red error, no duplicate StatusNote!).
	_ = os.Remove(intPath)
	beforeCfgBytes, _ := os.ReadFile(cfgPath)
	mc.failConfigCheck = true
	m.BridgeCursor = findRow("ENABLE_SYGNAL")
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'c'}})
	m.SvcModal.Draft["ENABLE_SYGNAL"] = "true"
	m.SvcModal.Draft["SYGNAL_HOST"] = "push.mx-test.internal"

	dualMsg := m.SaveSettingsBatchCmd("dual-test", map[string]string{
		"ENABLE_SYGNAL":   "true",
		"SYGNAL_HOST":     "push.mx-test.internal",
		"BRIDGE_WHATSAPP": "true",
	}, false)().(SettingSavedMsg)
	if dualMsg.Err == nil || !strings.Contains(dualMsg.Err.Error(), "rolled back") {
		t.Fatalf("expected dual-file config check failure + rollback, got %+v", dualMsg)
	}
	afterCfgBytes, _ := os.ReadFile(cfgPath)
	if string(afterCfgBytes) != string(beforeCfgBytes) {
		t.Fatalf("config.env was not rolled back!\nwant:\n%s\ngot:\n%s", string(beforeCfgBytes), string(afterCfgBytes))
	}
	if _, err := os.Stat(intPath); !os.IsNotExist(err) {
		t.Fatalf("newly created integrations.env was not removed on rollback")
	}
	// Passing error SettingSavedMsg to model keeps SvcModal open, preserves draft, sets modal.Err & does NOT duplicate StatusNote!
	m, _ = m.Update(dualMsg)
	if m.SvcModal == nil || m.SvcModal.Draft["SYGNAL_HOST"] != "push.mx-test.internal" || !strings.Contains(m.SvcModal.Err, "rolled back") {
		t.Fatalf("expected SvcModal open with preserved draft & error, modal=%+v", m.SvcModal)
	}
	if m.StatusNote != "" {
		t.Fatalf("expected StatusNote suppressed while SvcModal is open to avoid duplicate error banner, got %q", m.StatusNote)
	}
	// When no modal is open, SettingSavedMsg{Err != nil} sets statusErr (never green statusOK).
	savedModal := m.SvcModal
	m.SvcModal = nil
	m, _ = m.Update(dualMsg)
	if m.StatusLevel != statusErr || !strings.Contains(m.StatusNote, "rolled back") {
		t.Fatalf("expected statusErr on SettingSavedMsg error with no modal open, level=%v note=%q", m.StatusLevel, m.StatusNote)
	}
	m.SvcModal = savedModal
	mc.failConfigCheck = false

	// Successful dual-file write writes server keys to config.env and integrations keys to integrations.env.
	okDual := m.SaveSettingsBatchCmd("dual-ok", map[string]string{
		"ENABLE_SYGNAL":   "true",
		"SYGNAL_HOST":     "push.mx-test.internal",
		"BRIDGE_WHATSAPP": "true",
	}, false)().(SettingSavedMsg)
	if okDual.Err != nil {
		t.Fatalf("expected dual-file write success, got %v", okDual.Err)
	}
	cfgAfter, _ := os.ReadFile(cfgPath)
	intAfter, _ := os.ReadFile(intPath)
	if !strings.Contains(string(cfgAfter), "SYGNAL_HOST=push.mx-test.internal") || !strings.Contains(string(intAfter), "BRIDGE_WHATSAPP=true") {
		t.Fatalf("dual-file partitioning failed:\ncfg:\n%s\nint:\n%s", string(cfgAfter), string(intAfter))
	}

	// Reject secret and unknown keys before touching disk (both Batch and unified SaveSingleSettingCmd).
	secReject := m.SaveSettingsBatchCmd("sec", map[string]string{"AI_BOT_API_KEY": "nope"}, false)().(SettingSavedMsg)
	if secReject.Err == nil || !strings.Contains(secReject.Err.Error(), "secrets set") {
		t.Fatalf("expected secret rejection, got %+v", secReject)
	}
	unkReject := m.SaveSingleSettingCmd("NOT_A_REAL_KEY", "x")().(SettingSavedMsg)
	if unkReject.Err == nil || !strings.Contains(unkReject.Err.Error(), "unknown") {
		t.Fatalf("expected SaveSingleSettingCmd unknown-key rejection, got %+v", unkReject)
	}
	noSchemaM := New(mc, nil, state, ui.NewTheme())
	if nsRes := noSchemaM.SaveSingleSettingCmd("BRIDGE_WHATSAPP", "true")().(SettingSavedMsg); nsRes.Err == nil {
		t.Fatalf("expected unified SaveSingleSettingCmd to fail closed when schema==nil")
	}

	// Secret validation (Major #1): refuse flag-like or non-Kind=="secret" names in SvcModal AND Tab 2 Settings.
	m.SvcModal.Fields = append(m.SvcModal.Fields, svcModalField{Key: "--flag-secret", Label: "bad", Kind: svcFieldSecret})
	m.SvcModal.Cursor = len(m.SvcModal.Fields) - 1
	m, badSecCmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if badSecCmd != nil || !strings.Contains(m.SvcModal.Err, "refused") {
		t.Fatalf("expected flag-like secret name refused in SvcModal, cmd=%v err=%q", badSecCmd, m.SvcModal.Err)
	}
	m.SvcModal.Fields = m.SvcModal.Fields[:len(m.SvcModal.Fields)-1]
	m.SvcModal.Cursor = 1 // SYGNAL_HOST (text field)

	// Tab 2 Settings: generated secret (Kind="-") is refused for 'secrets set' with statusErr.
	tab2M := New(mc, &cli.SettingsSchema{
		Schema: 1,
		Settings: []cli.SettingMeta{
			{Name: "WEBHOOKS_AS_TOKEN", File: "-", Kind: "-", Use: "secret"},
			{Name: "AI_BOT_API_KEY", File: "-", Kind: "secret", Use: "secret"},
		},
	}, state, ui.NewTheme())
	tab2M.ActiveTab = TabConfig
	tab2M.ConfigSub = 0
	tab2M.SearchInput.SetValue("WEBHOOKS_AS_TOKEN")
	tab2M.SettingCursor = 0
	tab2M, genSecCmd := tab2M.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if genSecCmd != nil || tab2M.StatusLevel != statusErr {
		t.Fatalf("expected generated secret refused for secrets set in Tab 2, cmd=%v level=%v note=%q", genSecCmd, tab2M.StatusLevel, tab2M.StatusNote)
	}
	tab2M.SearchInput.SetValue("AI_BOT_API_KEY")
	tab2M.SettingCursor = 0
	tab2M, okSecCmd := tab2M.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if okSecCmd == nil {
		t.Fatalf("expected valid Kind=secret setting to launch TTY secrets set in Tab 2")
	}
	if req, ok := okSecCmd().(RequestTTYMsg); !ok || strings.Join(req.Args, " ") != "secrets set AI_BOT_API_KEY" {
		t.Fatalf("unexpected Tab 2 secret TTY args: %#v", req)
	}

	// Minor #1: clearing AI_BOT_PROVIDER in draft falls back to default "openai" rather than stale saved "ollama".
	state.IntegrationsValues["AI_BOT_PROVIDER"] = "ollama"
	aiDesc, _ := m.findServiceDescriptorByEnableKey("ENABLE_AI_BOT")
	if !m.isFieldRequiredInDraft(aiDesc, map[string]string{"AI_BOT_PROVIDER": "ollama"}, "AI_BOT_BASE_URL") {
		t.Fatalf("expected AI_BOT_BASE_URL required when draft provider=ollama")
	}
	if m.isFieldRequiredInDraft(aiDesc, map[string]string{"AI_BOT_PROVIDER": ""}, "AI_BOT_BASE_URL") {
		t.Fatalf("expected AI_BOT_BASE_URL NOT required when draft explicitly cleared provider (defaults to openai)")
	}
	delete(state.IntegrationsValues, "AI_BOT_PROVIDER")

	// Minor #2: strip :port from MATRIX_SERVER_NAME before host prefill.
	state.ConfigValues["MATRIX_SERVER_NAME"] = "mx-test.internal:8448"
	hsDesc, _ := m.findServiceDescriptorByEnableKey("ENABLE_WEBHOOKS")
	mPort, _ := m.openServiceModal(hsDesc, true, "")
	if got := mPort.SvcModal.Draft["WEBHOOKS_HOST"]; got != "hooks.mx-test.internal" {
		t.Fatalf("expected :8448 stripped before host prefill, got %q", got)
	}
	state.ConfigValues["MATRIX_SERVER_NAME"] = "mx-test.internal"

	// 8. Major #5: First-frame horizontal overflow check when inline-editing a 60-char pre-populated value
	//    plus long unbroken 80-char error and description strings at widths 73, 76, and 116!
	longVal := "https://very-long-hostname-for-testing-overflow.mx-test.internal/api/v1"
	longUnbroken := "https://unbroken-error-url-segment-1234567890-abcdefghijklmnopqrstuvwxyz-0123456789.invalid/path"
	m.SvcModal.Draft["SYGNAL_HOST"] = longVal
	m.SvcModal.EditInput.SetValue(longVal)
	m.SvcModal.EditInput.CursorEnd()
	m.SvcModal.Fields[m.SvcModal.Cursor].Description = longUnbroken
	m.SvcModal.Err = longUnbroken
	for _, editing := range []bool{false, true} {
		m.SvcModal.Editing = editing
		for _, w := range []int{73, 76, 116} {
			out := m.ViewMain(w)
			for idx, line := range strings.Split(out, "\n") {
				if lw := lipgloss.Width(line); lw > w {
					t.Errorf("SvcModal (editing=%v) width %d line %d overflowed (%d > %d): %q", editing, w, idx, lw, w, line)
				}
			}
		}
	}
	m.SvcModal = nil
	for _, w := range []int{73, 76, 116} {
		out := m.ViewMain(w)
		for idx, line := range strings.Split(out, "\n") {
			if lw := lipgloss.Width(line); lw > w {
				t.Errorf("Tab 3 width %d line %d overflowed (%d > %d): %q", w, idx, lw, w, line)
			}
		}
	}
}

func TestSwallowedControlErrorsNowSurface(t *testing.T) {
	mc := &mockClient{
		failListBackups:  true,
		failUpgradeCheck: true,
		failSecretsRenew: true,
	}
	state := &cli.ConfigState{Schema: 1, ConfigExists: true, Initialised: true}
	m := New(mc, &cli.SettingsSchema{Schema: 1}, state, ui.NewTheme())

	// 1. ListBackups failure renders error banner on Tab 9 & Restore Wizard Step 1.
	m.ActiveTab = TabRecovery
	if v := m.ViewMain(90); !strings.Contains(v, "permission denied on /srv/backups") {
		t.Fatalf("expected BackupsErr rendered on Tab 9:\n%s", v)
	}
	m.RestoreWizard = true
	m.RestoreStep = 0
	if v := m.ViewMain(90); !strings.Contains(v, "permission denied on /srv/backups") {
		t.Fatalf("expected BackupsErr rendered in Restore Wizard Step 1:\n%s", v)
	}
	m.RestoreWizard = false

	// 2. UsersLoadedMsg.Err renders on Tab 4.
	m.ActiveTab = TabUsers
	m, _ = m.Update(UsersLoadedMsg{Output: "error: synapse container not running", Err: fmt.Errorf("exit 1")})
	if v := m.ViewMain(90); !strings.Contains(v, "synapse container not running") {
		t.Fatalf("expected UsersErr rendered on Tab 4:\n%s", v)
	}

	// 3. FederationDetailLoadedMsg.Err surfaces on Tab 7.
	m.ActiveTab = TabFederation
	m, _ = m.Update(FederationDetailLoadedMsg{Err: fmt.Errorf("destination unreachable")})
	if v := m.ViewMain(90); !strings.Contains(v, "destination unreachable") {
		t.Fatalf("expected FederationDetail error rendered on Tab 7:\n%s", v)
	}

	// 4. TopologyRecommendLoadedMsg.Err clears LoadingNote and sets TopologyErr.
	m.LoadingNote = "Loading recommendation..."
	m, _ = m.Update(TopologyRecommendLoadedMsg{Err: fmt.Errorf("recommend failed")})
	if m.LoadingNote != "" || !strings.Contains(m.TopologyErr, "recommend failed") {
		t.Fatalf("expected TopologyRecommend error surfaced and LoadingNote cleared: note=%q err=%q", m.LoadingNote, m.TopologyErr)
	}

	// 5. LoadUpdatesBundleCmd surfaces single-sided UpgradeCheck failure.
	updMsg := m.LoadUpdatesBundleCmd()().(UpdatesBundleLoadedMsg)
	if updMsg.Err == nil || !strings.Contains(updMsg.Err.Error(), "upgrade-check") {
		t.Fatalf("expected partial upgrade-check error preserved, got %+v", updMsg)
	}

	// 6. LoadSecretsCmd surfaces renew --list failure on Tab 0 Logs & Secrets.
	secMsg := m.LoadSecretsCmd()().(SecretsLoadedMsg)
	m.ActiveTab = TabTroubleshoot
	m.DebugSub = 2
	m, _ = m.Update(secMsg)
	if v := m.ViewMain(90); !strings.Contains(v, "secrets store locked") {
		t.Fatalf("expected SecretsErr rendered on Tab 0 Logs & Secrets:\n%s", v)
	}
}

func TestBridgeTemplateMetaFallbackInServiceModal(t *testing.T) {
	schema := &cli.SettingsSchema{
		Schema: 1,
		Bridges: []cli.BridgeMeta{
			{Name: "signal", Label: "Signal", EnabledSetting: "BRIDGE_SIGNAL", ComposeService: "bridge-signal", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		},
		Settings: []cli.SettingMeta{
			{Name: "BRIDGE_<NAME>", File: "integrations", Kind: "bool", Default: "false", Use: "shown", Description: "Enable this bridge."},
			{Name: "BRIDGE_<NAME>_HISTORY", File: "integrations", Kind: "history", Default: "-", Use: "shown", Description: "Backfill history for newly bridged rooms: none, recent, or a message count."},
			{Name: "BRIDGE_<NAME>_RELAY", File: "integrations", Kind: "bool", Default: "false", Use: "advanced", Description: "Allow bridge relay mode."},
			{Name: "BRIDGE_<NAME>_ENCRYPTION", File: "integrations", Kind: "off|on|required", Default: "-", Use: "advanced", Description: "Per-bridge encryption override."},
		},
	}
	state := &cli.ConfigState{Schema: 1, ConfigExists: true, Initialised: true}
	m := New(&mockClient{}, schema, state, ui.NewTheme())
	desc, ok := m.findServiceDescriptorByEnableKey("BRIDGE_SIGNAL")
	if !ok {
		t.Fatalf("expected Signal bridge descriptor")
	}
	m, _ = m.openServiceModal(desc, false, "")
	if m.SvcModal == nil {
		t.Fatalf("expected SvcModal open")
	}
	byKey := map[string]svcModalField{}
	for _, f := range m.SvcModal.Fields {
		byKey[f.Key] = f
	}
	if hf, ok := byKey["BRIDGE_SIGNAL_HISTORY"]; !ok || !strings.Contains(hf.Description, "Backfill history") {
		t.Fatalf("expected BRIDGE_SIGNAL_HISTORY description from template, got %+v", hf)
	}
	if rf, ok := byKey["BRIDGE_SIGNAL_RELAY"]; !ok || rf.Kind != svcFieldBool {
		t.Fatalf("expected BRIDGE_SIGNAL_RELAY to use bool widget from template, got %+v", rf)
	}
	if ef, ok := byKey["BRIDGE_SIGNAL_ENCRYPTION"]; !ok || ef.Kind != svcFieldEnum || len(ef.Options) != 4 {
		t.Fatalf("expected BRIDGE_SIGNAL_ENCRYPTION to use enum widget from template, got %+v", ef)
	}
}
