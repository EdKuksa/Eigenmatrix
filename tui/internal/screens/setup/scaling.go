package setup

import (
	"context"
	"fmt"
	"strconv"
	"strings"

	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/ui"
)

// Async messages for Step 8 Scaling, Topology & Redis.
type topologyRecommendMsg struct {
	Result *cli.TopologyRecommendResult
	Err    error
}

type redisCheckMsg struct {
	Result *cli.RedisCheckResult
	Err    error
}

// workloadDraft stores the interactive Workload Profile inputs for live recommendations.
type workloadDraft struct {
	Federation  string // none | light | moderate | heavy
	LargeRooms  bool
	ActiveUsers string // 5 | 15 | 35 | 75 | 150 | 250
	Bridges     string // none | few | many
	Media       string // low | moderate | heavy
	Preference  string // efficiency | balanced | performance
}

func defaultWorkloadDraft() workloadDraft {
	return workloadDraft{
		Federation:  "light",
		LargeRooms:  false,
		ActiveUsers: "15",
		Bridges:     "none",
		Media:       "low",
		Preference:  "balanced",
	}
}

func (w workloadDraft) recommendArgs() []string {
	active := w.ActiveUsers
	if active == "" {
		active = "15"
	}
	lr := "false"
	if w.LargeRooms {
		lr = "true"
	}
	return []string{
		"--active-users", active,
		"--federation", nonEmpty(w.Federation, "light"),
		"--large-rooms", lr,
		"--bridges", nonEmpty(w.Bridges, "none"),
		"--media", nonEmpty(w.Media, "low"),
		"--preference", nonEmpty(w.Preference, "balanced"),
	}
}

// topologyPresetSpec mirrors the 9 built-in presets from topologies.json for
// instant offline rendering and validation even before CLI JSON loads.
type topologyPresetSpec struct {
	ID            string
	Name          string
	Summary       string
	RequiresRedis bool
	Roles         cli.TopologyRoles
	CPMax         int
	RAMMinMiB     int
	RAMMaxMiB     int
	CPUCores      float64
}

var builtInTopologyPresets = []topologyPresetSpec{
	{ID: "standard", Name: "Standard (Monolith)", Summary: "Single process, no workers, no Redis", RequiresRedis: false, Roles: cli.TopologyRoles{}, CPMax: 10, RAMMinMiB: 512, RAMMaxMiB: 1536, CPUCores: 1},
	{ID: "lightweight", Name: "Lightweight", Summary: "1 generic worker + Redis", RequiresRedis: true, Roles: cli.TopologyRoles{Generic: 1}, CPMax: 10, RAMMinMiB: 1024, RAMMaxMiB: 2048, CPUCores: 2},
	{ID: "client", Name: "Client-Focused", Summary: "2 client + 1 background + Redis", RequiresRedis: true, Roles: cli.TopologyRoles{Client: 2, Background: 1}, CPMax: 10, RAMMinMiB: 1843, RAMMaxMiB: 3584, CPUCores: 4},
	{ID: "federation", Name: "Federation-Focused", Summary: "2 fed-reader + 2 fed-sender + 1 event-persister", RequiresRedis: true, Roles: cli.TopologyRoles{FederationReader: 2, FederationSender: 2, EventPersister: 1}, CPMax: 8, RAMMinMiB: 2560, RAMMaxMiB: 5120, CPUCores: 4},
	{ID: "media", Name: "Media-Focused", Summary: "1 media + 1 client + 1 background", RequiresRedis: true, Roles: cli.TopologyRoles{Client: 1, Media: 1, Background: 1}, CPMax: 10, RAMMinMiB: 1843, RAMMaxMiB: 4096, CPUCores: 4},
	{ID: "bridge", Name: "Bridge-Focused", Summary: "1 appservice + 1 event-persister + 1 media + 1 client", RequiresRedis: true, Roles: cli.TopologyRoles{Client: 1, EventPersister: 1, Media: 1, Appservice: 1}, CPMax: 10, RAMMinMiB: 2253, RAMMaxMiB: 4608, CPUCores: 4},
	{ID: "balanced", Name: "Balanced Community", Summary: "2 generic + fed-sender + event-persister + media + bg", RequiresRedis: true, Roles: cli.TopologyRoles{Generic: 2, FederationSender: 1, EventPersister: 1, Media: 1, Background: 1}, CPMax: 8, RAMMinMiB: 3072, RAMMaxMiB: 6144, CPUCores: 6},
	{ID: "high-throughput", Name: "High Throughput", Summary: "3 client + 2 fed-r + 2 fed-s + 2 ep + media + as + bg", RequiresRedis: true, Roles: cli.TopologyRoles{Client: 3, FederationReader: 2, FederationSender: 2, EventPersister: 2, Media: 1, Appservice: 1, Background: 1}, CPMax: 7, RAMMinMiB: 6144, RAMMaxMiB: 12288, CPUCores: 8},
	{ID: "custom", Name: "Custom", Summary: "Operator-defined per-role worker counts (0-16)", RequiresRedis: false, Roles: cli.TopologyRoles{}, CPMax: 10, RAMMinMiB: 512, RAMMaxMiB: 12288, CPUCores: 2},
}

var topologyPresetOrder = []string{
	"standard", "lightweight", "client", "federation", "media", "bridge", "balanced", "high-throughput", "custom",
}

func lookupPresetSpec(id string) topologyPresetSpec {
	for _, p := range builtInTopologyPresets {
		if p.ID == id {
			return p
		}
	}
	return builtInTopologyPresets[0]
}

// effectiveTopologyID returns the normalized topology selection for Step 8.
func (m Model) effectiveTopologyID() string {
	id := strings.TrimSpace(m.Values["SYNAPSE_TOPOLOGY"])
	if id == "" {
		// If any manual role override was preloaded without SYNAPSE_TOPOLOGY, treat as custom.
		if m.customRolesFromValues().Total() > 0 {
			return "custom"
		}
		return "standard"
	}
	return id
}

func (m Model) customRolesFromValues() cli.TopologyRoles {
	atoi := func(k string) int {
		n, _ := strconv.Atoi(strings.TrimSpace(m.Values[k]))
		if n < 0 {
			return 0
		}
		return n
	}
	fs := atoi("SYNAPSE_FEDERATION_SENDERS")
	if fs == 0 && m.Values["SYNAPSE_FEDERATION_SENDER"] == "true" {
		fs = 1
	}
	boolInt := func(k string) int {
		if m.Values[k] == "true" {
			return 1
		}
		return 0
	}
	return cli.TopologyRoles{
		Generic:          atoi("SYNAPSE_WORKERS"),
		Client:           atoi("SYNAPSE_CLIENT_WORKERS"),
		FederationReader: atoi("SYNAPSE_FEDERATION_READERS"),
		FederationSender: fs,
		EventPersister:   atoi("SYNAPSE_EVENT_PERSISTERS"),
		Media:            boolInt("SYNAPSE_MEDIA_WORKER"),
		Appservice:       boolInt("SYNAPSE_APPSERVICE_WORKER"),
		Background:       boolInt("SYNAPSE_BACKGROUND_WORKER"),
	}
}

func (m Model) resolvedTopologySummary() (presetID string, roles cli.TopologyRoles, workers int, needsRedis bool, ramMin int, ramMax int, cpus float64, pgConns int) {
	presetID = m.effectiveTopologyID()
	if presetID == "custom" || strings.HasPrefix(presetID, "custom:") {
		roles = m.customRolesFromValues()
		workers = roles.Total()
		needsRedis = workers > 0
		cpMax := 10
		switch {
		case workers >= 9:
			cpMax = 7
		case workers >= 5:
			cpMax = 8
		}
		if v := strings.TrimSpace(m.Values["SYNAPSE_DB_CP_MAX"]); v != "" && v != "auto" {
			if n, err := strconv.Atoi(v); err == nil && n > 0 {
				cpMax = n
			}
		}
		pgConns = (1+workers)*cpMax + 25
		if workers == 0 {
			ramMin, ramMax, cpus = 512, 1536, 1.0
		} else {
			ramMin = 512 + workers*280 + 128
			ramMax = 1024 + workers*450 + 256
			cpus = 1.0 + float64(workers)*0.5
		}
		return
	}
	spec := lookupPresetSpec(presetID)
	roles = spec.Roles
	workers = roles.Total()
	needsRedis = spec.RequiresRedis || workers > 0
	ramMin = spec.RAMMinMiB
	ramMax = spec.RAMMaxMiB
	cpus = spec.CPUCores
	pgConns = (1+workers)*spec.CPMax + 25
	return
}

// applyPresetSelection switches SYNAPSE_TOPOLOGY cleanly.
// Switching to a built-in preset clears explicit per-role overrides so config.env stays minimal.
// Switching to "custom" seeds role counts from the previous preset so the operator can tweak from it.
func (m *Model) applyPresetSelection(nextID string) {
	prevID := m.effectiveTopologyID()
	m.Values["SYNAPSE_TOPOLOGY"] = nextID
	if nextID == "custom" {
		m.EcoAdvanced = true
		if prevID != "custom" && !strings.HasPrefix(prevID, "custom:") && m.customRolesFromValues().Total() == 0 {
			prevSpec := lookupPresetSpec(prevID)
			m.seedRolesToValues(prevSpec.Roles)
		}
		return
	}
	// Built-in preset: clear per-role overrides so preset rules cleanly.
	m.clearPerRoleValues()
}

func (m *Model) seedRolesToValues(r cli.TopologyRoles) {
	m.Values["SYNAPSE_WORKERS"] = strconv.Itoa(r.Generic)
	m.Values["SYNAPSE_CLIENT_WORKERS"] = strconv.Itoa(r.Client)
	m.Values["SYNAPSE_FEDERATION_READERS"] = strconv.Itoa(r.FederationReader)
	m.Values["SYNAPSE_FEDERATION_SENDERS"] = strconv.Itoa(r.FederationSender)
	m.Values["SYNAPSE_FEDERATION_SENDER"] = "false"
	m.Values["SYNAPSE_EVENT_PERSISTERS"] = strconv.Itoa(r.EventPersister)
	m.Values["SYNAPSE_MEDIA_WORKER"] = boolStr(r.Media > 0)
	m.Values["SYNAPSE_APPSERVICE_WORKER"] = boolStr(r.Appservice > 0)
	m.Values["SYNAPSE_BACKGROUND_WORKER"] = boolStr(r.Background > 0)
}

func (m *Model) clearPerRoleValues() {
	m.Values["SYNAPSE_WORKERS"] = "0"
	m.Values["SYNAPSE_CLIENT_WORKERS"] = "0"
	m.Values["SYNAPSE_FEDERATION_READERS"] = "0"
	m.Values["SYNAPSE_FEDERATION_SENDERS"] = "0"
	m.Values["SYNAPSE_FEDERATION_SENDER"] = "false"
	m.Values["SYNAPSE_EVENT_PERSISTERS"] = "0"
	m.Values["SYNAPSE_MEDIA_WORKER"] = "false"
	m.Values["SYNAPSE_APPSERVICE_WORKER"] = "false"
	m.Values["SYNAPSE_BACKGROUND_WORKER"] = "false"
}

func isPerRoleWorkerKey(k string) bool {
	switch k {
	case "SYNAPSE_WORKERS", "SYNAPSE_CLIENT_WORKERS", "SYNAPSE_FEDERATION_READERS",
		"SYNAPSE_FEDERATION_SENDERS", "SYNAPSE_FEDERATION_SENDER", "SYNAPSE_EVENT_PERSISTERS",
		"SYNAPSE_MEDIA_WORKER", "SYNAPSE_APPSERVICE_WORKER", "SYNAPSE_BACKGROUND_WORKER":
		return true
	}
	return false
}

// ensureCustomForRoleEdit transitions a built-in preset to "custom" before
// applying a manual per-role worker change so no preset role is lost silently.
func (m *Model) ensureCustomForRoleEdit() {
	cur := m.effectiveTopologyID()
	if cur != "custom" {
		spec := lookupPresetSpec(cur)
		m.Values["SYNAPSE_TOPOLOGY"] = "custom"
		m.seedRolesToValues(spec.Roles)
		m.EcoAdvanced = true
	}
}

func boolStr(b bool) string {
	if b {
		return "true"
	}
	return "false"
}

func (m Model) loadTopologyRecommendCmd() tea.Cmd {
	c := m.client
	args := m.Workload.recommendArgs()
	return func() tea.Msg {
		if c == nil {
			return topologyRecommendMsg{}
		}
		res, err := c.TopologyRecommend(context.Background(), args...)
		return topologyRecommendMsg{Result: res, Err: err}
	}
}

func (m Model) runRedisCheckCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return redisCheckMsg{Err: fmt.Errorf("no CLI runner configured")}
		}
		res, err := c.RedisCheck(context.Background())
		return redisCheckMsg{Result: res, Err: err}
	}
}

func (m Model) scalingFields() []fieldSpec {
	topoID, _, workers, needsRedis, _, _, _, _ := m.resolvedTopologySummary()
	redisMode := nonEmpty(m.Values["REDIS_MODE"], "auto")
	showRedis := needsRedis || redisMode == "external" || redisMode == "managed"
	isExternal := redisMode == "external"

	fields := []fieldSpec{
		{
			Key:      "SYNAPSE_TOPOLOGY",
			Label:    "Topology Preset",
			Kind:     kindEnum,
			Options:  topologyPresetOrder,
			GuideKey: "topology:" + topoID,
		},
	}

	if showRedis {
		fields = append(fields, fieldSpec{
			Key:      "REDIS_MODE",
			Label:    "Redis Bus Mode",
			Kind:     kindEnum,
			Options:  []string{"auto", "managed", "external"},
			GuideKey: "REDIS_MODE",
		})
		if isExternal {
			fields = append(fields,
				fieldSpec{Key: "REDIS_HOST", Label: "  External REDIS_HOST", Kind: kindText, GuideKey: "REDIS_HOST", Placeholder: "redis.example.com"},
				fieldSpec{Key: "REDIS_PORT", Label: "  External REDIS_PORT", Kind: kindText, GuideKey: "REDIS_HOST", Placeholder: "6379"},
				fieldSpec{Key: "REDIS_USERNAME", Label: "  External REDIS_USERNAME", Kind: kindText, GuideKey: "REDIS_TLS", Placeholder: "(optional ACL user)"},
				fieldSpec{Key: "REDIS_TLS", Label: "  External REDIS_TLS", Kind: kindEnum, Options: []string{"auto", "true", "false"}, GuideKey: "REDIS_TLS"},
				fieldSpec{Key: "REDIS_TLS_CA", Label: "  External REDIS_TLS_CA", Kind: kindText, GuideKey: "REDIS_TLS", Placeholder: "/path/to/ca.pem"},
				fieldSpec{Key: "REDIS_TLS_CLIENT_CERT", Label: "  External REDIS_TLS_CLIENT_CERT", Kind: kindText, GuideKey: "REDIS_TLS", Placeholder: "/path/to/client.pem"},
				fieldSpec{Key: "REDIS_DB", Label: "  External REDIS_DB (0-15)", Kind: kindText, GuideKey: "REDIS_HOST", Placeholder: "0"},
				fieldSpec{Key: "REDIS_NETWORK", Label: "  External REDIS_NETWORK", Kind: kindText, GuideKey: "REDIS_HOST", Placeholder: "(optional Docker net)"},
				fieldSpec{Key: "_ACTION_REDIS_PASS", Label: "  Set REDIS_PASSWORD (TTY)", Kind: kindAction, GuideKey: "REDIS_TLS", ActionCmd: []string{"secrets", "set", "REDIS_PASSWORD"}, Disabled: !m.hasSavedConfig(), DisableWhy: "Save config.env in Step 9 first"},
				fieldSpec{Key: "_ACTION_REDIS_KEY", Label: "  Set REDIS_TLS_CLIENT_KEY (TTY)", Kind: kindAction, GuideKey: "REDIS_TLS", ActionCmd: []string{"secrets", "set", "REDIS_TLS_CLIENT_KEY"}, Disabled: !m.hasSavedConfig(), DisableWhy: "Save config.env in Step 9 first"},
			)
		}
	}

	// Advanced mode (toggled via [a] or automatically shown for custom topology).
	if m.EcoAdvanced || topoID == "custom" {
		genCount, _ := strconv.Atoi(m.Values["SYNAPSE_WORKERS"])
		cliCount, _ := strconv.Atoi(m.Values["SYNAPSE_CLIENT_WORKERS"])
		fields = append(fields,
			fieldSpec{Key: "SYNAPSE_WORKERS", Label: "Role: generic workers (0-8)", Kind: kindEnum, Options: []string{"0", "1", "2", "3", "4", "5", "6", "7", "8"}, GuideKey: "SYNAPSE_WORKERS", Disabled: cliCount > 0, DisableWhy: "Set SYNAPSE_CLIENT_WORKERS=0 first"},
			fieldSpec{Key: "SYNAPSE_CLIENT_WORKERS", Label: "Role: client workers (0-8)", Kind: kindEnum, Options: []string{"0", "1", "2", "3", "4", "5", "6", "7", "8"}, GuideKey: "SYNAPSE_CLIENT_WORKERS", Disabled: genCount > 0, DisableWhy: "Set SYNAPSE_WORKERS=0 first"},
			fieldSpec{Key: "SYNAPSE_FEDERATION_READERS", Label: "Role: federation readers (0-4)", Kind: kindEnum, Options: []string{"0", "1", "2", "3", "4"}, GuideKey: "SYNAPSE_FEDERATION_READERS"},
			fieldSpec{Key: "SYNAPSE_FEDERATION_SENDERS", Label: "Role: federation senders (0-4)", Kind: kindEnum, Options: []string{"0", "1", "2", "3", "4"}, GuideKey: "SYNAPSE_FEDERATION_SENDERS"},
			fieldSpec{Key: "SYNAPSE_EVENT_PERSISTERS", Label: "Role: event persisters (0-4)", Kind: kindEnum, Options: []string{"0", "1", "2", "3", "4"}, GuideKey: "SYNAPSE_EVENT_PERSISTERS"},
			fieldSpec{Key: "SYNAPSE_MEDIA_WORKER", Label: "Role: media worker", Kind: kindBool, GuideKey: "SYNAPSE_MEDIA_WORKER"},
			fieldSpec{Key: "SYNAPSE_APPSERVICE_WORKER", Label: "Role: appservice worker", Kind: kindBool, GuideKey: "SYNAPSE_APPSERVICE_WORKER"},
			fieldSpec{Key: "SYNAPSE_BACKGROUND_WORKER", Label: "Role: background worker", Kind: kindBool, GuideKey: "SYNAPSE_BACKGROUND_WORKER"},
			fieldSpec{Key: "SYNAPSE_STREAM_WRITERS_MODE", Label: "Stream Writers Mode", Kind: kindEnum, Options: []string{"auto", "main", "offload"}, GuideKey: "SYNAPSE_STREAM_WRITERS_MODE"},
			fieldSpec{Key: "SYNAPSE_DB_CP_MIN", Label: "DB Pool cp_min (1-50)", Kind: kindText, GuideKey: "SYNAPSE_DB_CP_MIN", Placeholder: "5"},
			fieldSpec{Key: "SYNAPSE_DB_CP_MAX", Label: "DB Pool cp_max (auto|1-50)", Kind: kindText, GuideKey: "SYNAPSE_DB_CP_MAX", Placeholder: "auto"},
			fieldSpec{Key: "SYNAPSE_WORKER_MEM_LIMIT", Label: "Worker Memory Limit", Kind: kindText, GuideKey: "SYNAPSE_WORKER_MEM_LIMIT", Placeholder: "- (unlimited, e.g. 512m)"},
			fieldSpec{Key: "SYNAPSE_MAIN_MEM_LIMIT", Label: "Main Memory Limit", Kind: kindText, GuideKey: "SYNAPSE_MAIN_MEM_LIMIT", Placeholder: "- (unlimited, e.g. 2g)"},
			fieldSpec{Key: "SYNAPSE_WORKER_CPUS", Label: "Worker CPU Limit", Kind: kindText, GuideKey: "SYNAPSE_WORKER_CPUS", Placeholder: "- (unlimited, e.g. 1.0)"},
		)
		if showRedis && !isExternal {
			fields = append(fields,
				fieldSpec{Key: "VALKEY_PERSISTENCE", Label: "Managed Valkey Persistence", Kind: kindEnum, Options: []string{"none", "rdb", "aof"}, GuideKey: "VALKEY_PERSISTENCE"},
				fieldSpec{Key: "VALKEY_MAXMEMORY", Label: "Managed Valkey Max Memory", Kind: kindText, GuideKey: "VALKEY_MAXMEMORY", Placeholder: "256m"},
				fieldSpec{Key: "VALKEY_IMAGE", Label: "VALKEY_IMAGE (override)", Kind: kindText, GuideKey: "VALKEY_IMAGE", Placeholder: "(components.lock default)"},
			)
		}
	}
	_ = workers
	return fields
}

func (m Model) workloadFields() []fieldSpec {
	recName := "standard"
	if m.Recommend != nil && m.Recommend.Recommendation.PresetID != "" {
		recName = m.Recommend.Recommendation.PresetID
	}
	return []fieldSpec{
		{Key: "_WL_FEDERATION", Label: "Federation Traffic", Kind: kindEnum, Options: []string{"none", "light", "moderate", "heavy"}, GuideKey: "SYNAPSE_TOPOLOGY"},
		{Key: "_WL_LARGE_ROOMS", Label: "Large Public Rooms (>500)", Kind: kindBool, GuideKey: "SYNAPSE_TOPOLOGY"},
		{Key: "_WL_ACTIVE_USERS", Label: "Concurrent Active Users", Kind: kindEnum, Options: []string{"5", "15", "35", "75", "150", "250"}, GuideKey: "SYNAPSE_TOPOLOGY"},
		{Key: "_WL_BRIDGES", Label: "Active Bridges", Kind: kindEnum, Options: []string{"none", "few", "many"}, GuideKey: "SYNAPSE_TOPOLOGY"},
		{Key: "_WL_MEDIA", Label: "Media Volume", Kind: kindEnum, Options: []string{"low", "moderate", "heavy"}, GuideKey: "SYNAPSE_TOPOLOGY"},
		{Key: "_WL_PREFERENCE", Label: "Tuning Preference", Kind: kindEnum, Options: []string{"efficiency", "balanced", "performance"}, GuideKey: "SYNAPSE_TOPOLOGY"},
		{Key: "_WL_ACCEPT", Label: "Accept Recommendation (" + recName + ")", Kind: kindAction, GuideKey: "topology:" + recName},
	}
}

func (m Model) updateWorkloadProfile(k string) (Model, tea.Cmd) {
	fields := m.workloadFields()
	switch k {
	case "esc", "w":
		m.EcoWorkloadOpen = false
		return m, nil
	case "up", "k":
		if m.WorkloadCursor > 0 {
			m.WorkloadCursor--
		}
		return m, nil
	case "down", "j":
		if m.WorkloadCursor < len(fields)-1 {
			m.WorkloadCursor++
		}
		return m, nil
	case "left", "h":
		m.cycleWorkloadField(-1)
		return m, m.triggerRecommendIfAvailable()
	case "right", "l":
		m.cycleWorkloadField(1)
		return m, m.triggerRecommendIfAvailable()
	case " ", "enter":
		if m.WorkloadCursor == len(fields)-1 {
			// Accept recommendation
			recID := "standard"
			if m.Recommend != nil && m.Recommend.Recommendation.PresetID != "" {
				recID = m.Recommend.Recommendation.PresetID
			}
			m.applyPresetSelection(recID)
			m.EcoWorkloadOpen = false
			m.StatusMsg = "Applied recommended topology: " + recID
			return m, nil
		}
		m.cycleWorkloadField(1)
		return m, m.triggerRecommendIfAvailable()
	}
	return m, nil
}

func (m *Model) cycleWorkloadField(dir int) {
	fields := m.workloadFields()
	if m.WorkloadCursor < 0 || m.WorkloadCursor >= len(fields) {
		return
	}
	f := fields[m.WorkloadCursor]
	cycleOpt := func(cur string, opts []string) string {
		idx := 0
		for i, o := range opts {
			if o == cur {
				idx = i
				break
			}
		}
		return opts[(idx+dir+len(opts))%len(opts)]
	}
	switch f.Key {
	case "_WL_FEDERATION":
		m.Workload.Federation = cycleOpt(m.Workload.Federation, f.Options)
	case "_WL_LARGE_ROOMS":
		m.Workload.LargeRooms = !m.Workload.LargeRooms
	case "_WL_ACTIVE_USERS":
		m.Workload.ActiveUsers = cycleOpt(m.Workload.ActiveUsers, f.Options)
	case "_WL_BRIDGES":
		m.Workload.Bridges = cycleOpt(m.Workload.Bridges, f.Options)
	case "_WL_MEDIA":
		m.Workload.Media = cycleOpt(m.Workload.Media, f.Options)
	case "_WL_PREFERENCE":
		m.Workload.Preference = cycleOpt(m.Workload.Preference, f.Options)
	}
}

func (m *Model) triggerRecommendIfAvailable() tea.Cmd {
	if m.client == nil {
		return nil
	}
	m.LoadingRecommend = true
	return m.loadTopologyRecommendCmd()
}

func (m Model) renderHardwareCard(width int) string {
	compact := width < 76
	if m.LoadingRecommend {
		return m.theme.RenderCard(m.theme.BadgeInfo.Render("Detecting host hardware & computing topology recommendation..."), width)
	}
	if m.Recommend == nil {
		msg := "Hardware & Recommendation: press [w] for Workload Profile"
		if m.RecommendErr != "" {
			msg += "  (" + cli.SanitizeLine(m.RecommendErr) + ")"
		}
		return m.theme.RenderCard(m.theme.Muted.Render(msg), width)
	}
	hw := m.Recommend.Hardware
	rec := m.Recommend.Recommendation
	cpuTxt := "?"
	if hw.DetectedCPUs != nil {
		cpuTxt = fmt.Sprintf("%.1f CPU", *hw.DetectedCPUs)
		if hw.CgroupCPULimit != nil {
			cpuTxt += " (cgroup)"
		}
	}
	ramTxt := "?"
	if hw.AvailableRAMBytes != nil && hw.TotalRAMBytes != nil {
		ramTxt = fmt.Sprintf("%s avail / %s", ui.FormatBytes(*hw.AvailableRAMBytes), ui.FormatBytes(*hw.TotalRAMBytes))
	} else if hw.TotalRAMBytes != nil {
		ramTxt = ui.FormatBytes(*hw.TotalRAMBytes)
	}
	confBadge := m.theme.BadgeOK.Render("[" + rec.Confidence + "]")
	if rec.Confidence == "medium" {
		confBadge = m.theme.BadgeWarn.Render("[medium]")
	} else if rec.Confidence == "low" {
		confBadge = m.theme.BadgeErr.Render("[low]")
	}
	line1 := fmt.Sprintf("Host: %s • %s   Recommended: %s %s",
		cpuTxt, ramTxt, m.theme.BadgeInfo.Render(rec.PresetID), confBadge)
	if compact {
		line1 = fmt.Sprintf("%s • %s | Rec: %s %s", cpuTxt, ramTxt, m.theme.BadgeInfo.Render(rec.PresetID), confBadge)
	}
	lines := []string{line1}
	if len(rec.Reasons) > 0 && !compact {
		lines = append(lines, m.theme.Muted.Render("  "+ui.Truncate(cli.SanitizeLine(rec.Reasons[0]), maxIntSetup(40, width-10))))
	}
	lines = append(lines, m.theme.Muted.Render("  [A] apply "+rec.PresetID+"  •  [w] workload profile  •  [a] advanced roles"))
	return m.theme.RenderCard(strings.Join(lines, "\n"), width)
}

func (m Model) renderWorkloadPanel(width int) string {
	fields := m.workloadFields()
	var rows []string
	for i, f := range fields {
		prefix := "  "
		if i == m.WorkloadCursor {
			prefix = "▸ "
		}
		var val string
		switch f.Key {
		case "_WL_FEDERATION":
			val = m.theme.BadgeInfo.Render("◀ " + m.Workload.Federation + " ▶")
		case "_WL_LARGE_ROOMS":
			if m.Workload.LargeRooms {
				val = m.theme.BadgeOK.Render("[YES]")
			} else {
				val = m.theme.BadgeMuted.Render("[no]")
			}
		case "_WL_ACTIVE_USERS":
			val = m.theme.BadgeInfo.Render("◀ " + m.Workload.ActiveUsers + " ▶")
		case "_WL_BRIDGES":
			val = m.theme.BadgeInfo.Render("◀ " + m.Workload.Bridges + " ▶")
		case "_WL_MEDIA":
			val = m.theme.BadgeInfo.Render("◀ " + m.Workload.Media + " ▶")
		case "_WL_PREFERENCE":
			val = m.theme.BadgeInfo.Render("◀ " + m.Workload.Preference + " ▶")
		case "_WL_ACCEPT":
			val = m.theme.BadgeOK.Render("[Enter]")
		}
		line := fmt.Sprintf("%-30s %s", ui.Truncate(f.Label, 30), val)
		if i == m.WorkloadCursor {
			rows = append(rows, m.theme.SelectedRow.Render(prefix+line))
		} else {
			rows = append(rows, m.theme.NormalRow.Render(prefix+line))
		}
	}
	title := m.theme.SectionTitle.Render("Workload Profile — Live Topology Recommender")
	hint := m.theme.Muted.Render("←/→ or Space: adjust  •  Enter on Accept: apply  •  Esc/w: close")
	return m.theme.RenderCardActive(title+"\n\n"+strings.Join(rows, "\n")+"\n\n"+hint, width)
}

func (m Model) renderScalingSummaryCard(width int) string {
	topoID, roles, workers, needsRedis, ramMin, ramMax, cpus, pgConns := m.resolvedTopologySummary()
	redisMode := nonEmpty(m.Values["REDIS_MODE"], "auto")

	var redisBadge string
	if !needsRedis && redisMode != "external" && redisMode != "managed" {
		redisBadge = m.theme.BadgeMuted.Render("[Redis: not needed]")
	} else if redisMode == "external" {
		host := nonEmpty(cli.SanitizeLine(m.Values["REDIS_HOST"]), "unset")
		redisBadge = m.theme.BadgeInfo.Render("[Redis: EXTERNAL " + host + "]")
	} else {
		redisBadge = m.theme.BadgeOK.Render("[Redis: MANAGED Valkey (auto)]")
	}

	var lines []string
	safeTopoID := cli.SanitizeLine(topoID)
	if workers == 0 {
		lines = append(lines, fmt.Sprintf("Topology: %s (0 workers — monolith)  %s", safeTopoID, redisBadge))
	} else {
		lines = append(lines, fmt.Sprintf("Topology: %s (%d worker(s))  %s", safeTopoID, workers, redisBadge))
		lines = append(lines, fmt.Sprintf("Roles: %s", formatRoleSummary(roles)))
	}
	lines = append(lines, fmt.Sprintf("Estimate: ~%d-%d MiB RAM  •  ~%.1f CPU  •  ~%d PG conns", ramMin, ramMax, cpus, pgConns))

	if redisMode == "external" {
		if m.RedisCheckOut != "" {
			lines = append(lines, m.theme.BadgeInfo.Render("Redis check: ")+cli.SanitizeLine(m.RedisCheckOut))
		} else {
			lines = append(lines, m.theme.Muted.Render("External Redis: set REDIS_PASSWORD via secrets set  •  press [t] to test"))
		}
	} else {
		advState := "basic"
		if m.EcoAdvanced || topoID == "custom" {
			advState = "advanced"
		}
		lines = append(lines, m.theme.Muted.Render(fmt.Sprintf("Mode: %s  •  [a] toggle advanced roles  •  [w] workload profile", advState)))
	}
	_ = width
	return m.theme.RenderCard(strings.Join(lines, "\n"), width)
}

func formatRoleSummary(r cli.TopologyRoles) string {
	var parts []string
	if r.Generic > 0 {
		parts = append(parts, fmt.Sprintf("%dx generic", r.Generic))
	}
	if r.Client > 0 {
		parts = append(parts, fmt.Sprintf("%dx client", r.Client))
	}
	if r.FederationReader > 0 {
		parts = append(parts, fmt.Sprintf("%dx fed-reader", r.FederationReader))
	}
	if r.FederationSender > 0 {
		parts = append(parts, fmt.Sprintf("%dx fed-sender", r.FederationSender))
	}
	if r.EventPersister > 0 {
		parts = append(parts, fmt.Sprintf("%dx event-persister", r.EventPersister))
	}
	if r.Media > 0 {
		parts = append(parts, "media")
	}
	if r.Appservice > 0 {
		parts = append(parts, "appservice")
	}
	if r.Background > 0 {
		parts = append(parts, "background")
	}
	if len(parts) == 0 {
		return "synapse main only"
	}
	return strings.Join(parts, ", ")
}

func maxIntSetup(a, b int) int {
	if a > b {
		return a
	}
	return b
}
