package control

import (
	"fmt"
	"sort"
	"strconv"
	"strings"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/guides"
	"eigenmatrix/tui/internal/ui"
)

// customTopoDraft holds working edits in the Custom Topology Editor modal.
type customTopoDraft struct {
	Roles             cli.TopologyRoles
	StreamWritersMode string // auto | main | offload
	DBCPMax           string // auto | 1..50
	WorkerMemLimit    string // - | 256m..32g
	MainMemLimit      string // - | 256m..64g
	WorkerCPUs        string // - | 0.25..32
}

// redisModeDraft holds working edits in the Redis Mode / Migration modal.
type redisModeDraft struct {
	Mode             string // auto | managed | external | disabled
	ValkeyPersist    string // none | rdb | aof
	ValkeyMaxMemory  string // e.g. 256m
	Host             string
	Port             string
	Username         string
	TLS              string // auto | true | false
	TLSCA            string
	TLSClientCert    string
	DB               string
	Network          string
}

type topoTableRow struct {
	Kind       string // main | worker | redis
	Name       string // container/service name or "redis"
	Role       string
	State      string
	Health     string
	CPU        string
	Memory     string
	Restarts   int
	Scalable   bool
	RoleKey    string // generic | client | federation_reader | federation_sender | event_persister | media | appservice | background
	Managed    bool   // for redis row: lifecycle_managed
	Detail     string
}

// presetChoice represents one selectable entry in the Switch Preset modal.
type presetChoice struct {
	ID            string
	Name          string
	Workers       int
	RequiresRedis bool
	EstRAMMin     int
	EstRAMMax     int
	EstCPUs       float64
	PGConns       int
	Summary       string
	IsSavedCustom bool
}

// ---- Dashboard Compact Topology Strip ----

func (m Model) renderDashboardTopologyStrip(compact bool) string {
	topoID := "standard"
	workers := 0
	drift := false
	redisTxt := "disabled"
	pgTxt := ""

	if m.TopologyStatus != nil {
		ts := m.TopologyStatus
		topoID = cli.SanitizeLine(ts.ConfiguredTopology)
		workers = ts.WorkerCount
		drift = ts.DriftDetected

		switch ts.Redis.Mode {
		case "managed":
			redisTxt = "[MANAGED]"
		case "external":
			redisTxt = "[EXTERNAL]"
		default:
			redisTxt = "[disabled]"
		}
		if ts.Redis.Mode != "disabled" {
			if ts.Redis.Reachable != nil && *ts.Redis.Reachable {
				if ts.Redis.LatencyMS != nil {
					redisTxt += fmt.Sprintf(" ok(%.1fms)", *ts.Redis.LatencyMS)
				} else {
					redisTxt += " ok"
				}
			} else if ts.Redis.Reachable != nil {
				redisTxt += " DOWN"
			}
		}

		if ts.PGConnections.Active != nil && ts.PGConnections.MaxConnections != nil {
			pgTxt = fmt.Sprintf("%d/%d (proj %d)", *ts.PGConnections.Active, *ts.PGConnections.MaxConnections, ts.PGConnections.ProjectedMax)
		} else if ts.PGConnections.MaxConnections != nil {
			pgTxt = fmt.Sprintf("proj %d/%d", ts.PGConnections.ProjectedMax, *ts.PGConnections.MaxConnections)
		} else if ts.PGConnections.ProjectedMax > 0 {
			pgTxt = fmt.Sprintf("proj %d", ts.PGConnections.ProjectedMax)
		}
	} else if m.state != nil {
		if v := m.state.ConfigValues["SYNAPSE_TOPOLOGY"]; v != "" {
			topoID = cli.SanitizeLine(v)
		}
	}

	if m.state != nil && (m.state.Homeserver == "tuwunel" || m.state.Homeserver == "continuwuity") {
		engBadge := m.theme.BadgeInfo.Render(strings.ToUpper(m.state.Homeserver[:1]) + m.state.Homeserver[1:] + " (Rust / RocksDB)")
		if compact {
			return fmt.Sprintf("Engine: %s • Single-process", engBadge)
		}
		return fmt.Sprintf("Engine: %s  •  Storage: embedded RocksDB (no worker pool or Redis required)", engBadge)
	}
	topoBadge := m.theme.BadgeInfo.Render(fmt.Sprintf("%s (%dw)", topoID, workers))
	if drift {
		topoBadge += " " + m.theme.BadgeWarn.Render("DRIFT")
	}
	if compact {
		line := fmt.Sprintf("Topology: %s • Redis: %s", topoBadge, redisTxt)
		if pgTxt != "" {
			line += " • PG: " + pgTxt
		}
		return line
	}
	line := fmt.Sprintf("Topology: %s  •  Redis: %s", topoBadge, redisTxt)
	if pgTxt != "" {
		line += "  •  PG conns: " + pgTxt
	}
	return line + "  " + m.theme.Muted.Render("[s: scaling]")
}

// ---- Scaling & Topology Table Data ----

func (m Model) topologyRows() []topoTableRow {
	var rows []topoTableRow
	if m.TopologyStatus != nil && len(m.TopologyStatus.Workers) > 0 {
		for _, w := range m.TopologyStatus.Workers {
			kind := "worker"
			scalable := true
			if w.Role == "main" || w.Name == "synapse" {
				kind = "main"
				scalable = false
			}
			cpuStr := "-"
			if w.CPUPercent != nil {
				cpuStr = fmt.Sprintf("%.1f%%", *w.CPUPercent)
			}
			memStr := "-"
			if w.MemUsage != nil && *w.MemUsage != "" {
				memStr = cli.SanitizeLine(*w.MemUsage)
				if w.MemLimit != nil && *w.MemLimit != "" {
					memStr += "/" + cli.SanitizeLine(*w.MemLimit)
				}
			}
			health := strVal(w.Health, "-")
			if health == "-" && w.Ready {
				health = "ok"
			}
			rows = append(rows, topoTableRow{
				Kind:     kind,
				Name:     cli.SanitizeLine(w.Name),
				Role:     cli.SanitizeLine(w.Role),
				State:    cli.SanitizeLine(w.State),
				Health:   health,
				CPU:      cpuStr,
				Memory:   memStr,
				Restarts: w.RestartCount,
				Scalable: scalable,
				RoleKey:  cli.SanitizeLine(w.Role),
			})
		}
	} else {
		rows = append(rows, topoTableRow{
			Kind:   "main",
			Name:   "synapse",
			Role:   "main",
			State:  "running",
			Health: "-",
			CPU:    "-",
			Memory: "-",
		})
	}

	// Append Redis / Valkey row at the bottom.
	rows = append(rows, m.buildRedisRow())
	return rows
}

func (m Model) buildRedisRow() topoTableRow {
	r := topoTableRow{
		Kind:    "redis",
		Name:    "valkey / redis",
		Role:    "redis-bus",
		State:   "disabled",
		Health:  "-",
		CPU:     "-",
		Memory:  "-",
		Managed: false,
	}
	if m.RedisStatus != nil {
		rs := m.RedisStatus
		r.Managed = rs.LifecycleManaged
		switch rs.Mode {
		case "managed":
			r.Name = "valkey"
			r.Role = "[MANAGED]"
		case "external":
			host := strVal(rs.Host, "external")
			if rs.Port != nil && *rs.Port > 0 {
				host = fmt.Sprintf("%s:%d", host, *rs.Port)
			}
			r.Name = host
			r.Role = "[EXTERNAL]"
		default:
			r.Name = "redis"
			r.Role = "[DISABLED]"
		}
		if rs.Mode == "disabled" {
			r.State = "disabled"
			r.Health = "-"
		} else if rs.Reachable != nil && *rs.Reachable {
			r.State = "reachable"
			r.Health = "ok"
		} else {
			r.State = "unreachable"
			r.Health = "fail"
		}
		if rs.UsedMemoryBytes != nil && rs.MaxmemoryBytes != nil && *rs.MaxmemoryBytes > 0 {
			pct := int((*rs.UsedMemoryBytes * 100) / *rs.MaxmemoryBytes)
			r.Memory = fmt.Sprintf("%s/%s (%d%%)", ui.FormatBytes(*rs.UsedMemoryBytes), ui.FormatBytes(*rs.MaxmemoryBytes), pct)
		} else if rs.UsedMemoryBytes != nil {
			r.Memory = ui.FormatBytes(*rs.UsedMemoryBytes)
		}
		var det []string
		if rs.ServerKind != nil && rs.Version != nil {
			det = append(det, cli.SanitizeLine(*rs.ServerKind)+" "+cli.SanitizeLine(*rs.Version))
		} else if rs.Version != nil {
			det = append(det, cli.SanitizeLine(*rs.Version))
		}
		if rs.TLSEnabled {
			det = append(det, "TLS")
		}
		if rs.LatencyMS != nil {
			det = append(det, fmt.Sprintf("%.1fms", *rs.LatencyMS))
		}
		if len(rs.RequiredBy) > 0 {
			det = append(det, "req:"+strings.Join(rs.RequiredBy, ","))
		}
		if rs.DataDirRetained && !rs.LifecycleManaged {
			det = append(det, "retained-data")
		}
		r.Detail = strings.Join(det, " ")
		return r
	}
	if m.TopologyStatus != nil {
		tr := m.TopologyStatus.Redis
		r.Managed = tr.LifecycleManaged
		switch tr.Mode {
		case "managed":
			r.Name = "valkey"
			r.Role = "[MANAGED]"
		case "external":
			r.Name = "external-redis"
			r.Role = "[EXTERNAL]"
		default:
			r.Name = "redis"
			r.Role = "[DISABLED]"
		}
		if tr.Mode != "disabled" {
			if tr.Reachable != nil && *tr.Reachable {
				r.State = "reachable"
				r.Health = "ok"
			} else {
				r.State = "down"
				r.Health = "fail"
			}
		}
		var det []string
		if tr.TLSEnabled {
			det = append(det, "TLS")
		}
		if tr.LatencyMS != nil {
			det = append(det, fmt.Sprintf("%.1fms", *tr.LatencyMS))
		}
		if len(tr.RequiredBy) > 0 {
			det = append(det, "req:"+strings.Join(tr.RequiredBy, ","))
		}
		r.Detail = strings.Join(det, " ")
	}
	return r
}

func (m Model) currentEffectiveRoles() cli.TopologyRoles {
	if m.TopologyDetails != nil {
		return m.TopologyDetails.Roles
	}
	// Derive from TopologyStatus workers if details not yet loaded.
	var r cli.TopologyRoles
	if m.TopologyStatus != nil {
		for _, w := range m.TopologyStatus.Workers {
			switch w.Role {
			case "generic":
				r.Generic++
			case "client":
				r.Client++
			case "federation_reader":
				r.FederationReader++
			case "federation_sender":
				r.FederationSender++
			case "event_persister":
				r.EventPersister++
			case "media":
				r.Media = 1
			case "appservice":
				r.Appservice = 1
			case "background":
				r.Background = 1
			}
		}
	}
	return r
}

// ---- Update Handler for Scaling & Topology Sub-View ----

func (m Model) updateTopologySub(k string) (Model, tea.Cmd) {
	rows := m.topologyRows()
	if m.TopoCursor >= len(rows) && len(rows) > 0 {
		m.TopoCursor = len(rows) - 1
	}

	switch k {
	case "up", "k":
		if m.TopoCursor > 0 {
			m.TopoCursor--
		}
	case "down", "j":
		if m.TopoCursor < len(rows)-1 {
			m.TopoCursor++
		}
	case "+", "=":
		return m.quickScaleSelectedRole(1)
	case "-", "_":
		return m.quickScaleSelectedRole(-1)
	case "P":
		m.TopoModal = topoModalPresets
		m.PresetCursor = 0
		m.clearStatus()
		if m.TopologyList == nil && m.client != nil {
			return m, m.LoadTopologyListCmd()
		}
	case "c":
		m.CustomDraft = m.initCustomDraft()
		m.CustomCursor = 0
		m.TopoModal = topoModalCustom
		m.clearStatus()
	case "M":
		m.RedisDraft = m.initRedisDraft()
		m.RedisCursor = 0
		m.TopoModal = topoModalRedis
		m.clearStatus()
	case "d":
		m.DiagramScroll = 0
		m.TopoModal = topoModalDiagram
		m.clearStatus()
		if m.TopologyDetails == nil && m.client != nil {
			return m, m.LoadTopologyDetailsCmd()
		}
	case "l":
		return m.followSelectedTopologyLogs()
	case "x":
		return m.restartSelectedTopologyService()
	case "X":
		return m.purgeRetainedValkeyData()
	case "D":
		m.ActiveTab = TabTroubleshoot
		m.DebugSub = 1
		m.DoctorFilter = "all"
		if m.Doctor == nil && m.client != nil {
			m.LoadingNote = "Running doctor --json..."
			return m, m.LoadDoctorCmd()
		}
	case "u":
		return m, func() tea.Msg { return RequestTTYMsg{Title: "eigenmatrix up", Args: []string{"up"}} }
	case "R":
		m.LoadingNote = "Refreshing topology & Redis status..."
		return m, m.LoadTopologyBundleCmd()
	}
	return m, nil
}

func (m Model) quickScaleSelectedRole(delta int) (Model, tea.Cmd) {
	rows := m.topologyRows()
	if m.TopoCursor < 0 || m.TopoCursor >= len(rows) {
		return m, nil
	}
	row := rows[m.TopoCursor]
	if !row.Scalable {
		m.setStatusWarn(fmt.Sprintf("Cannot quick-scale '%s' (select a worker row or press [P]/[c])", row.Name))
		return m, nil
	}
	r := m.currentEffectiveRoles()
	switch row.RoleKey {
	case "generic":
		next := r.Generic + delta
		if next < 0 || next > 8 {
			m.setStatusWarn("generic workers must stay in 0..8")
			return m, nil
		}
		if next > 0 && r.Client > 0 {
			r.Client = 0
		}
		r.Generic = next
	case "client":
		next := r.Client + delta
		if next < 0 || next > 8 {
			m.setStatusWarn("client workers must stay in 0..8")
			return m, nil
		}
		if next > 0 && r.Generic > 0 {
			r.Generic = 0
		}
		r.Client = next
	case "federation_reader":
		next := r.FederationReader + delta
		if next < 0 || next > 4 {
			m.setStatusWarn("federation_reader must stay in 0..4")
			return m, nil
		}
		r.FederationReader = next
	case "federation_sender":
		next := r.FederationSender + delta
		if next < 0 || next > 4 {
			m.setStatusWarn("federation_sender must stay in 0..4")
			return m, nil
		}
		r.FederationSender = next
	case "event_persister":
		next := r.EventPersister + delta
		if next < 0 || next > 4 {
			m.setStatusWarn("event_persister must stay in 0..4")
			return m, nil
		}
		r.EventPersister = next
	case "media":
		if delta > 0 {
			r.Media = 1
		} else {
			r.Media = 0
		}
	case "appservice":
		if delta > 0 {
			r.Appservice = 1
		} else {
			r.Appservice = 0
		}
	case "background":
		if delta > 0 {
			r.Background = 1
		} else {
			r.Background = 0
		}
	default:
		m.setStatusWarn("Use [c] Custom Editor to adjust role " + row.RoleKey)
		return m, nil
	}
	if r.Total() > 16 {
		m.setStatusWarn("Total Synapse workers cannot exceed 16")
		return m, nil
	}
	args, err := cli.TopologySetArgs("custom", customRoleFlags(r)...)
	if err != nil {
		m.setStatusErr(err.Error())
		return m, nil
	}
	return m, func() tea.Msg {
		return RequestRunCmdMsg{Title: fmt.Sprintf("Scale %s (%+d)", row.RoleKey, delta), Args: args}
	}
}

func customRoleFlags(r cli.TopologyRoles) []string {
	var flags []string
	if r.Client > 0 {
		flags = append(flags, "--client", strconv.Itoa(r.Client))
	} else {
		flags = append(flags, "--generic", strconv.Itoa(r.Generic))
	}
	flags = append(flags,
		"--fed-reader", strconv.Itoa(r.FederationReader),
		"--fed-sender", strconv.Itoa(r.FederationSender),
		"--event-persister", strconv.Itoa(r.EventPersister),
		"--media", boolText(r.Media > 0),
		"--appservice", boolText(r.Appservice > 0),
		"--background", boolText(r.Background > 0),
	)
	return flags
}

func (m Model) followSelectedTopologyLogs() (Model, tea.Cmd) {
	rows := m.topologyRows()
	if m.TopoCursor < 0 || m.TopoCursor >= len(rows) {
		return m, nil
	}
	row := rows[m.TopoCursor]
	if row.Kind == "redis" {
		if !row.Managed {
			m.setStatusWarn("Logs unavailable: external/disabled Redis lifecycle is not managed by Eigenmatrix")
			return m, nil
		}
		return m, func() tea.Msg { return RequestTTYMsg{Title: "Logs: valkey", Args: []string{"logs", "valkey"}} }
	}
	if !cli.ValidateServiceName(row.Name) {
		m.setStatusErr("Invalid service name for logs")
		return m, nil
	}
	svc := row.Name
	return m, func() tea.Msg { return RequestTTYMsg{Title: "Logs: " + svc, Args: []string{"logs", svc}} }
}

func (m Model) restartSelectedTopologyService() (Model, tea.Cmd) {
	rows := m.topologyRows()
	if m.TopoCursor < 0 || m.TopoCursor >= len(rows) {
		return m, nil
	}
	row := rows[m.TopoCursor]
	if row.Kind == "redis" {
		if !row.Managed {
			m.setStatusWarn("Restart unavailable: external/disabled Redis lifecycle is not managed by Eigenmatrix")
			return m, nil
		}
		return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Restart valkey", Args: []string{"restart", "valkey"}} }
	}
	if !cli.ValidateServiceName(row.Name) {
		m.setStatusErr("Invalid service name for restart")
		return m, nil
	}
	svc := row.Name
	return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Restart " + svc, Args: []string{"restart", svc}} }
}

func (m Model) purgeRetainedValkeyData() (Model, tea.Cmd) {
	if m.RedisStatus == nil || !m.RedisStatus.DataDirRetained || m.RedisStatus.LifecycleManaged {
		m.setStatusWarn("No inactive retained Valkey data directory to purge")
		return m, nil
	}
	m.ConfirmAction = "Delete local retained $DATA_DIR/valkey directory only (external Redis is untouched)? ('eigenmatrix redis purge-data --yes')"
	m.ConfirmArgs = cli.RedisPurgeDataArgs(true)
	m.ConfirmTTY = false
	return m, nil
}

// ---- Main Scaling & Topology Renderer ----

func (m Model) renderTopologySub(width int) string {
	narrow := width < 70
	var parts []string

	if m.TopologyErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("Topology status: "+m.TopologyErr))
	}
	if m.RedisErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("Redis status: "+m.RedisErr))
	}

	// 1. Header Card (Configured vs Running, Drift, Redis, Hardware & PG bar)
	parts = append(parts, m.renderTopologyHeaderCard(width, narrow))

	// 2. Advisory Alerts (if any)
	if m.TopologyStatus != nil && len(m.TopologyStatus.AdvisoryAlerts) > 0 {
		var alines []string
		maxAlerts := 3
		if narrow {
			maxAlerts = 2
		}
		for i, a := range m.TopologyStatus.AdvisoryAlerts {
			if i >= maxAlerts {
				alines = append(alines, m.theme.Muted.Render(fmt.Sprintf("  ... and %d more alert(s)", len(m.TopologyStatus.AdvisoryAlerts)-maxAlerts)))
				break
			}
			sevBadge := m.theme.BadgeInfo.Render("[INFO]")
			switch a.Severity {
			case "critical":
				sevBadge = m.theme.BadgeErr.Render("[CRIT]")
			case "warning":
				sevBadge = m.theme.BadgeWarn.Render("[WARN]")
			}
			line := fmt.Sprintf("%s %s", sevBadge, ui.Truncate(cli.SanitizeLine(a.Message), maxInt(28, width-16)))
			if !narrow && a.Remediation != "" {
				line += "\n       " + m.theme.Muted.Render("-> "+ui.Truncate(cli.SanitizeLine(a.Remediation), maxInt(24, width-18)))
			}
			alines = append(alines, line)
		}
		parts = append(parts, m.theme.RenderCard(m.theme.Subtitle.Render("Advisory Alerts")+"\n"+strings.Join(alines, "\n"), width))
	}

	// 3. Interactive Role & Redis Table
	rows := m.topologyRows()
	maxRows := 9
	if narrow {
		maxRows = 6
	}
	start, end := windowSlice(m.TopoCursor, len(rows), maxRows)
	var tlines []string
	if narrow {
		tlines = append(tlines, m.theme.Subtitle.Render(fmt.Sprintf("  %-17s %-10s %-9s %s", "SERVICE", "ROLE", "STATE", "MEM")))
	} else if width < 92 {
		tlines = append(tlines, m.theme.Subtitle.Render(fmt.Sprintf("  %-20s %-11s %-9s %-5s %-12s %s", "SERVICE", "ROLE", "STATE", "CPU%", "MEMORY", "INFO")))
	} else {
		tlines = append(tlines, m.theme.Subtitle.Render(fmt.Sprintf("  %-24s %-15s %-9s %-6s %-16s %s", "SERVICE", "ROLE / MODE", "STATE", "CPU%", "MEMORY", "INFO")))
	}
	for i := start; i < end; i++ {
		r := rows[i]
		stStr := fmt.Sprintf("%-9s", ui.Truncate(r.State, 9))
		switch r.State {
		case "running", "reachable":
			stStr = m.theme.BadgeOK.Render(stStr)
		case "disabled":
			stStr = m.theme.BadgeMuted.Render(stStr)
		default:
			stStr = m.theme.BadgeErr.Render(stStr)
		}
		info := r.Detail
		if r.Kind != "redis" {
			info = fmt.Sprintf("ok r:%d", r.Restarts)
			if r.Health != "healthy" && r.Health != "ok" && r.Health != "-" {
				info = fmt.Sprintf("%s r:%d", r.Health, r.Restarts)
			}
		}
		var line string
		if narrow {
			line = fmt.Sprintf("%-17s %-10s %s %s", ui.Truncate(r.Name, 17), ui.Truncate(r.Role, 10), stStr, ui.Truncate(r.Memory, 12))
		} else if width < 92 {
			memShort := strings.ReplaceAll(r.Memory, " MiB", "M")
			memShort = strings.ReplaceAll(memShort, " GiB", "G")
			infoW := maxInt(8, width-65)
			line = fmt.Sprintf("%-20s %-11s %s %-5s %-12s %s",
				ui.Truncate(r.Name, 20), ui.Truncate(r.Role, 11), stStr, ui.Truncate(r.CPU, 5), ui.Truncate(memShort, 12), ui.Truncate(info, infoW))
		} else {
			line = fmt.Sprintf("%-24s %-15s %s %-6s %-16s %s",
				ui.Truncate(r.Name, 24), ui.Truncate(r.Role, 15), stStr, ui.Truncate(r.CPU, 6), ui.Truncate(r.Memory, 16), ui.Truncate(info, maxInt(12, width-78)))
		}
		tlines = append(tlines, m.renderSelectable(i == m.TopoCursor, line))
	}
	parts = append(parts, strings.Join(tlines, "\n"))

	// 4. Direct Actions Bar
	purgeHint := ""
	if m.RedisStatus != nil && m.RedisStatus.DataDirRetained && !m.RedisStatus.LifecycleManaged {
		purgeHint = "  [X] Purge Valkey"
	}
	if width < 96 {
		parts = append(parts, m.theme.Muted.Render("[P] Preset [c] Custom [M] Redis [d] Diag [+/-] Scale [l] Logs [D] Doc [p] Plan [u] Up"+purgeHint))
	} else {
		parts = append(parts, m.theme.Muted.Render(
			"[P] Preset  [c] Custom  [M] Redis  [d] Diagram/Details  [+/-] Scale  [l] Logs  [x] Restart  [D] Doctor  [p] Plan  [u] Up  [R] Refresh"+purgeHint,
		))
	}
	return strings.Join(parts, "\n\n")
}

func (m Model) renderTopologyHeaderCard(width int, compact bool) string {
	cfgTopo := nonEmpty(m.rawSettingValue("SYNAPSE_TOPOLOGY"), "standard")
	runTopo := cfgTopo
	origin := "preset"
	driftBadge := m.theme.BadgeOK.Render("IN SYNC")
	revNote := ""
	workerCount := 0
	redisLine := "Redis: [DISABLED]"
	pgLine := ""

	if m.TopologyStatus != nil {
		ts := m.TopologyStatus
		cfgTopo = cli.SanitizeLine(ts.ConfiguredTopology)
		runTopo = cli.SanitizeLine(ts.RunningTopology)
		origin = cli.SanitizeLine(ts.Origin)
		workerCount = ts.WorkerCount
		if ts.DriftDetected {
			driftBadge = m.theme.BadgeWarn.Render("DRIFT")
		}
		if ts.PresetRevisionAvailable {
			revNote = " " + m.theme.BadgeInfo.Render(fmt.Sprintf("rev %s->%s", cli.SanitizeLine(ts.PresetRevisionConfigured), cli.SanitizeLine(ts.PresetRevisionRegistry)))
		}

		// Redis line
		rBadge := m.theme.BadgeMuted.Render("[DISABLED]")
		switch ts.Redis.Mode {
		case "managed":
			rBadge = m.theme.BadgeOK.Render("[MANAGED]")
		case "external":
			rBadge = m.theme.BadgeInfo.Render("[EXTERNAL]")
		}
		rExtra := ""
		if ts.Redis.Mode != "disabled" {
			if ts.Redis.Reachable != nil && *ts.Redis.Reachable {
				rExtra = " ok"
			} else if ts.Redis.Reachable != nil {
				rExtra = " DOWN"
			}
			if ts.Redis.TLSEnabled {
				rExtra += " TLS"
			}
			if ts.Redis.LatencyMS != nil {
				rExtra += fmt.Sprintf(" %.1fms", *ts.Redis.LatencyMS)
			}
		}
		if m.RedisStatus != nil && m.RedisStatus.UsedMemoryBytes != nil {
			rExtra += " (" + ui.FormatBytes(*m.RedisStatus.UsedMemoryBytes) + ")"
		}
		redisLine = "Redis: " + rBadge + rExtra

		// PG connection bar
		pg := ts.PGConnections
		barW := 10
		if compact {
			barW = 8
		}
		if pg.MaxConnections != nil && *pg.MaxConnections > 0 {
			num := pg.ProjectedMax
			lbl := "proj"
			if pg.Active != nil {
				num = *pg.Active
				lbl = "active"
			}
			pct := num * 100 / *pg.MaxConnections
			bar := renderBar(pct, barW)
			if pct >= 85 || pg.ProjectedMax >= *pg.MaxConnections {
				bar = m.theme.BadgeErr.Render(bar)
			} else if pct >= 70 {
				bar = m.theme.BadgeWarn.Render(bar)
			} else {
				bar = m.theme.BadgeOK.Render(bar)
			}
			pgLine = fmt.Sprintf("PG Conns: %s %s %d/%d (proj %d)", bar, lbl, num, *pg.MaxConnections, pg.ProjectedMax)
		} else if pg.ProjectedMax > 0 {
			pgLine = fmt.Sprintf("PG Conns: proj %d (live %s)", pg.ProjectedMax, cli.SanitizeLine(pg.Source))
		}
	}

	var lines []string
	lines = append(lines, fmt.Sprintf("Topology: %s (%dw, %s)  •  Run: %s  %s%s",
		m.theme.SectionTitle.Render(cfgTopo), workerCount, origin, runTopo, driftBadge, revNote))

	hwStr := ""
	if m.TopologyRecommend != nil {
		hw := m.TopologyRecommend.Hardware
		if hw.DetectedCPUs != nil && hw.AvailableRAMBytes != nil {
			hwStr = fmt.Sprintf("  •  Host: %.0f CPU, %s", *hw.DetectedCPUs, ui.FormatBytes(*hw.AvailableRAMBytes))
		}
	}
	lines = append(lines, redisLine+hwStr)
	if pgLine != "" {
		lines = append(lines, pgLine)
	}
	cardW := width - 2
	if cardW < 36 {
		cardW = 36
	}
	return m.theme.Card.Width(cardW).Render(strings.Join(lines, "\n"))
}

// ---- Modals: Preset Picker, Custom Editor, Redis Mode/Migration, ASCII Diagram ----

func (m Model) updateTopologyModal(k string) (Model, tea.Cmd) {
	switch m.TopoModal {
	case topoModalPresets:
		return m.updatePresetModal(k)
	case topoModalCustom:
		return m.updateCustomModal(k)
	case topoModalRedis:
		return m.updateRedisModal(k)
	case topoModalDiagram:
		return m.updateDiagramModal(k)
	}
	return m, nil
}

func (m Model) renderTopologyModal(width int) string {
	switch m.TopoModal {
	case topoModalPresets:
		return m.renderPresetModal(width)
	case topoModalCustom:
		return m.renderCustomModal(width)
	case topoModalRedis:
		return m.renderRedisModal(width)
	case topoModalDiagram:
		return m.renderDiagramModal(width)
	}
	return ""
}

// 1. Switch Preset Modal ([P])

func (m Model) presetChoices() []presetChoice {
	var out []presetChoice
	if m.TopologyList != nil && len(m.TopologyList.Presets) > 0 {
		for _, p := range m.TopologyList.Presets {
			w := p.Roles.Total()
			out = append(out, presetChoice{
				ID:            p.ID,
				Name:          p.Name,
				Workers:       w,
				RequiresRedis: p.RequiresRedis,
				EstRAMMin:     p.EstRAMMiBMin,
				EstRAMMax:     p.EstRAMMiBMax,
				EstCPUs:       p.EstCPUCores,
				PGConns:       (1+w)*p.DBCPMax + 25,
				Summary:       p.Summary,
			})
		}
		for _, c := range m.TopologyList.SavedCustom {
			out = append(out, presetChoice{
				ID:            c.ID,
				Name:          "Saved: " + c.Name,
				Workers:       c.WorkerCount,
				RequiresRedis: c.RequiresRedis,
				EstRAMMin:     512 + c.WorkerCount*280,
				EstRAMMax:     1024 + c.WorkerCount*450,
				EstCPUs:       1.0 + float64(c.WorkerCount)*0.5,
				PGConns:       (1+c.WorkerCount)*8 + 25,
				Summary:       "Saved custom topology (from " + c.SourceTopology + ")",
				IsSavedCustom: true,
			})
		}
		return out
	}
	// Fallback static list if TopologyList has not loaded yet.
	defaults := []presetChoice{
		{ID: "standard", Name: "Standard (Monolith)", Workers: 0, RequiresRedis: false, EstRAMMin: 512, EstRAMMax: 1536, EstCPUs: 1, PGConns: 35, Summary: "Single process, no workers, no Redis"},
		{ID: "lightweight", Name: "Lightweight", Workers: 1, RequiresRedis: true, EstRAMMin: 1024, EstRAMMax: 2048, EstCPUs: 2, PGConns: 45, Summary: "1 combined generic worker + Redis"},
		{ID: "client", Name: "Client-Focused", Workers: 3, RequiresRedis: true, EstRAMMin: 1843, EstRAMMax: 3584, EstCPUs: 4, PGConns: 65, Summary: "2 client + 1 background + Redis"},
		{ID: "federation", Name: "Federation-Focused", Workers: 5, RequiresRedis: true, EstRAMMin: 2560, EstRAMMax: 5120, EstCPUs: 4, PGConns: 73, Summary: "2 fed-reader + 2 fed-sender + 1 event-persister"},
		{ID: "media", Name: "Media-Focused", Workers: 3, RequiresRedis: true, EstRAMMin: 1843, EstRAMMax: 4096, EstCPUs: 4, PGConns: 65, Summary: "1 media + 1 client + 1 background"},
		{ID: "bridge", Name: "Bridge-Focused", Workers: 4, RequiresRedis: true, EstRAMMin: 2253, EstRAMMax: 4608, EstCPUs: 4, PGConns: 75, Summary: "1 appservice + 1 event-persister + 1 media + 1 client"},
		{ID: "balanced", Name: "Balanced Community", Workers: 6, RequiresRedis: true, EstRAMMin: 3072, EstRAMMax: 6144, EstCPUs: 6, PGConns: 81, Summary: "2 generic + fed-sender + ep + media + bg"},
		{ID: "high-throughput", Name: "High Throughput", Workers: 12, RequiresRedis: true, EstRAMMin: 6144, EstRAMMax: 12288, EstCPUs: 8, PGConns: 116, Summary: "3 client + 2 fed-r + 2 fed-s + 2 ep + media + as + bg"},
		{ID: "custom", Name: "Custom", Workers: 0, RequiresRedis: false, EstRAMMin: 512, EstRAMMax: 12288, EstCPUs: 2, PGConns: 35, Summary: "Operator-defined per-role worker counts (0-16)"},
	}
	return defaults
}

func (m Model) updatePresetModal(k string) (Model, tea.Cmd) {
	choices := m.presetChoices()
	switch k {
	case "esc", "P":
		m.TopoModal = topoModalNone
		return m, nil
	case "up", "k":
		if m.PresetCursor > 0 {
			m.PresetCursor--
		}
	case "down", "j":
		if m.PresetCursor < len(choices)-1 {
			m.PresetCursor++
		}
	case "enter", " ":
		if m.PresetCursor >= 0 && m.PresetCursor < len(choices) {
			ch := choices[m.PresetCursor]
			if ch.ID == "custom" {
				m.CustomDraft = m.initCustomDraft()
				m.CustomCursor = 0
				m.TopoModal = topoModalCustom
				return m, nil
			}
			args, err := cli.TopologySetArgs(ch.ID)
			if err != nil {
				m.setStatusErr(err.Error())
				return m, nil
			}
			m.TopoModal = topoModalNone
			return m, func() tea.Msg {
				return RequestRunCmdMsg{Title: "Set topology: " + ch.ID, Args: args}
			}
		}
	case "X":
		// Delete selected saved custom topology directly from picker.
		if m.PresetCursor >= 0 && m.PresetCursor < len(choices) && choices[m.PresetCursor].IsSavedCustom {
			name := strings.TrimPrefix(choices[m.PresetCursor].ID, "custom:")
			args, err := cli.TopologyDeleteCustomArgs(name)
			if err != nil {
				m.setStatusErr(err.Error())
				return m, nil
			}
			m.TopoModal = topoModalNone
			m.ConfirmAction = fmt.Sprintf("Delete saved custom topology 'custom:%s'?", name)
			m.ConfirmArgs = args
			m.ConfirmTTY = false
			return m, nil
		}
	}
	return m, nil
}

func (m Model) renderPresetModal(width int) string {
	choices := m.presetChoices()
	cardW := width - 2
	if cardW < 36 {
		cardW = 36
	}
	innerW := cardW - 4
	compact := innerW < 68
	var hostAvailMiB int64
	var hostCPUs float64
	if m.TopologyRecommend != nil {
		if m.TopologyRecommend.Hardware.AvailableRAMBytes != nil {
			hostAvailMiB = *m.TopologyRecommend.Hardware.AvailableRAMBytes / (1024 * 1024)
		}
		if m.TopologyRecommend.Hardware.DetectedCPUs != nil {
			hostCPUs = *m.TopologyRecommend.Hardware.DetectedCPUs
		}
	}

	var rows []string
	if compact {
		rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-15s %-3s %-11s %s", "PRESET", "WRK", "EST RAM", "FIT")))
	} else {
		rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-16s %-3s %-5s %-11s %-4s %-3s %s", "PRESET", "WRK", "REDIS", "EST RAM", "CPU", "PG", "FIT")))
	}
	start, end := windowSlice(m.PresetCursor, len(choices), 11)
	for i := start; i < end; i++ {
		c := choices[i]
		red := "no"
		if c.RequiresRedis {
			red = "yes"
		}
		fit := m.theme.BadgeMuted.Render("-")
		if hostAvailMiB > 0 {
			if int64(c.EstRAMMax) <= hostAvailMiB && (hostCPUs == 0 || c.EstCPUs <= hostCPUs) {
				fit = m.theme.BadgeOK.Render("fits")
			} else if int64(c.EstRAMMin) <= hostAvailMiB {
				fit = m.theme.BadgeWarn.Render("tight")
			} else {
				fit = m.theme.BadgeErr.Render("tight-RAM")
			}
		}
		ram := fmt.Sprintf("%d-%dM", c.EstRAMMin, c.EstRAMMax)
		var line string
		if compact {
			line = fmt.Sprintf("%-15s %-3d %-11s %s", ui.Truncate(cli.SanitizeLine(c.ID), 15), c.Workers, ram, fit)
		} else {
			line = fmt.Sprintf("%-16s %-3d %-5s %-11s %-4.1f %-3d %s",
				ui.Truncate(cli.SanitizeLine(c.ID), 16), c.Workers, red, ram, c.EstCPUs, c.PGConns, fit)
		}
		rows = append(rows, m.renderSelectable(i == m.PresetCursor, line))
	}

	var summary string
	if m.PresetCursor >= 0 && m.PresetCursor < len(choices) {
		summary = m.theme.Muted.Render(ui.Truncate(cli.SanitizeLine(choices[m.PresetCursor].Summary), innerW))
	}
	hint := m.theme.Muted.Render(ui.Truncate("Enter: apply preset • X: delete selected custom • Esc: close", innerW))
	return m.theme.CardActive.Width(cardW).Render(
		m.theme.SectionTitle.Render(ui.Truncate("Switch Synapse Topology Preset", innerW)) + "\n\n" +
			strings.Join(rows, "\n") + "\n\n" + summary + "\n" + hint,
	)
}

// 2. Custom Topology Editor Modal ([c])

type customFieldRow struct {
	Key   string
	Label string
	Value string
	Kind  string // count | bool | enum | text
}

func (m Model) initCustomDraft() customTopoDraft {
	d := customTopoDraft{
		Roles:             m.currentEffectiveRoles(),
		StreamWritersMode: nonEmpty(m.rawSettingValue("SYNAPSE_STREAM_WRITERS_MODE"), "auto"),
		DBCPMax:           nonEmpty(m.rawSettingValue("SYNAPSE_DB_CP_MAX"), "auto"),
		WorkerMemLimit:    nonEmpty(m.rawSettingValue("SYNAPSE_WORKER_MEM_LIMIT"), "-"),
		MainMemLimit:      nonEmpty(m.rawSettingValue("SYNAPSE_MAIN_MEM_LIMIT"), "-"),
		WorkerCPUs:        nonEmpty(m.rawSettingValue("SYNAPSE_WORKER_CPUS"), "-"),
	}
	if m.TopologyDetails != nil {
		if m.TopologyDetails.Topology.StreamWritersMode != "" {
			d.StreamWritersMode = m.TopologyDetails.Topology.StreamWritersMode
		}
		if m.TopologyDetails.Limits.WorkerMemLimit != nil {
			d.WorkerMemLimit = *m.TopologyDetails.Limits.WorkerMemLimit
		}
		if m.TopologyDetails.Limits.MainMemLimit != nil {
			d.MainMemLimit = *m.TopologyDetails.Limits.MainMemLimit
		}
		if m.TopologyDetails.Limits.WorkerCPUs != nil {
			d.WorkerCPUs = *m.TopologyDetails.Limits.WorkerCPUs
		}
	}
	return d
}

func (m Model) customFieldRows() []customFieldRow {
	d := m.CustomDraft
	return []customFieldRow{
		{Key: "generic", Label: "generic workers (0-8)", Value: strconv.Itoa(d.Roles.Generic), Kind: "count"},
		{Key: "client", Label: "client workers (0-8)", Value: strconv.Itoa(d.Roles.Client), Kind: "count"},
		{Key: "federation_reader", Label: "federation_reader (0-4)", Value: strconv.Itoa(d.Roles.FederationReader), Kind: "count"},
		{Key: "federation_sender", Label: "federation_sender (0-4)", Value: strconv.Itoa(d.Roles.FederationSender), Kind: "count"},
		{Key: "event_persister", Label: "event_persister (0-4)", Value: strconv.Itoa(d.Roles.EventPersister), Kind: "count"},
		{Key: "media", Label: "media_repository worker", Value: boolText(d.Roles.Media > 0), Kind: "bool"},
		{Key: "appservice", Label: "appservice worker", Value: boolText(d.Roles.Appservice > 0), Kind: "bool"},
		{Key: "background", Label: "background worker", Value: boolText(d.Roles.Background > 0), Kind: "bool"},
		{Key: "stream_writers_mode", Label: "stream_writers_mode", Value: d.StreamWritersMode, Kind: "enum"},
		{Key: "db_cp_max", Label: "SYNAPSE_DB_CP_MAX", Value: d.DBCPMax, Kind: "text"},
		{Key: "worker_mem_limit", Label: "SYNAPSE_WORKER_MEM_LIMIT", Value: d.WorkerMemLimit, Kind: "text"},
		{Key: "main_mem_limit", Label: "SYNAPSE_MAIN_MEM_LIMIT", Value: d.MainMemLimit, Kind: "text"},
		{Key: "worker_cpus", Label: "SYNAPSE_WORKER_CPUS", Value: d.WorkerCPUs, Kind: "text"},
	}
}

func (m Model) updateCustomModal(k string) (Model, tea.Cmd) {
	rows := m.customFieldRows()
	switch k {
	case "esc", "c":
		m.TopoModal = topoModalNone
		return m, nil
	case "up", "k":
		if m.CustomCursor > 0 {
			m.CustomCursor--
		}
	case "down", "j":
		if m.CustomCursor < len(rows)-1 {
			m.CustomCursor++
		}
	case "left", "h", "-":
		m.adjustCustomField(-1)
	case "right", "l", "+", "=":
		m.adjustCustomField(1)
	case " ", "enter":
		if m.CustomCursor >= 0 && m.CustomCursor < len(rows) {
			r := rows[m.CustomCursor]
			if r.Kind == "text" {
				m.PromptMode = promptCustomField
				m.PromptContext = r.Key
				m.PromptErr = ""
				m.PromptInput.Placeholder = r.Value
				m.PromptInput.SetValue(r.Value)
				m.PromptInput.CursorEnd()
				m.PromptInput.Focus()
				return m, textinput.Blink
			}
			m.adjustCustomField(1)
		}
	case "a":
		return m.applyCustomTopologyDraft()
	case "S":
		m.PromptMode = promptSaveCustomTopo
		m.PromptContext = "save-custom"
		m.PromptErr = ""
		m.PromptInput.Placeholder = "homelab"
		m.PromptInput.SetValue("")
		m.PromptInput.Focus()
		return m, textinput.Blink
	case "X":
		if m.TopologyList != nil && len(m.TopologyList.SavedCustom) > 0 {
			m.TopoModal = topoModalPresets
			m.PresetCursor = len(m.TopologyList.Presets)
			m.setStatusWarn("Highlight a saved custom:<name> topology and press [X] to delete it")
			return m, nil
		}
		m.setStatusWarn("No saved custom topologies to delete (open [P] Preset Picker to manage)")
	}
	return m, nil
}

func (m *Model) adjustCustomField(dir int) {
	rows := m.customFieldRows()
	if m.CustomCursor < 0 || m.CustomCursor >= len(rows) {
		return
	}
	r := &m.CustomDraft.Roles
	prev := *r
	switch rows[m.CustomCursor].Key {
	case "generic":
		r.Generic = clampRange(r.Generic+dir, 0, 8)
		if r.Generic > 0 {
			r.Client = 0
		}
	case "client":
		r.Client = clampRange(r.Client+dir, 0, 8)
		if r.Client > 0 {
			r.Generic = 0
		}
	case "federation_reader":
		r.FederationReader = clampRange(r.FederationReader+dir, 0, 4)
	case "federation_sender":
		r.FederationSender = clampRange(r.FederationSender+dir, 0, 4)
	case "event_persister":
		r.EventPersister = clampRange(r.EventPersister+dir, 0, 4)
	case "media":
		if r.Media > 0 {
			r.Media = 0
		} else {
			r.Media = 1
		}
	case "appservice":
		if r.Appservice > 0 {
			r.Appservice = 0
		} else {
			r.Appservice = 1
		}
	case "background":
		if r.Background > 0 {
			r.Background = 0
		} else {
			r.Background = 1
		}
	case "stream_writers_mode":
		opts := []string{"auto", "main", "offload"}
		idx := 0
		for i, o := range opts {
			if o == m.CustomDraft.StreamWritersMode {
				idx = i
				break
			}
		}
		m.CustomDraft.StreamWritersMode = opts[(idx+dir+len(opts))%len(opts)]
		return
	default:
		return
	}
	if r.Total() > 16 {
		*r = prev
		m.setStatusWarn("Total workers cannot exceed 16")
	} else {
		m.clearStatus()
	}
}

func (m *Model) applyCustomDraftEdit(key, val string) error {
	val = strings.TrimSpace(val)
	if cli.HasControlChars(val) {
		return fmt.Errorf("value contains disallowed control characters")
	}
	switch key {
	case "db_cp_max":
		if val == "" || val == "auto" {
			m.CustomDraft.DBCPMax = "auto"
			return nil
		}
		if !cli.ValidatePositiveIntRange(val, 1, 50) {
			return fmt.Errorf("SYNAPSE_DB_CP_MAX must be 'auto' or 1..50")
		}
		m.CustomDraft.DBCPMax = val
	case "worker_mem_limit":
		if val == "" {
			val = "-"
		}
		if !cli.ValidateSynapseMemLimit(val, 32) {
			return fmt.Errorf("SYNAPSE_WORKER_MEM_LIMIT must be '-' or 256m..32g")
		}
		m.CustomDraft.WorkerMemLimit = val
	case "main_mem_limit":
		if val == "" {
			val = "-"
		}
		if !cli.ValidateSynapseMemLimit(val, 64) {
			return fmt.Errorf("SYNAPSE_MAIN_MEM_LIMIT must be '-' or 256m..64g")
		}
		m.CustomDraft.MainMemLimit = val
	case "worker_cpus":
		if val == "" {
			val = "-"
		}
		if !cli.ValidateCPULimit(val) {
			return fmt.Errorf("SYNAPSE_WORKER_CPUS must be '-' or 0.25..32")
		}
		m.CustomDraft.WorkerCPUs = val
	}
	return nil
}

func (m Model) applyCustomTopologyDraft() (Model, tea.Cmd) {
	d := m.CustomDraft
	if d.Roles.Total() > 16 {
		m.setStatusWarn("Total Synapse workers cannot exceed 16")
		return m, nil
	}
	flags := customRoleFlags(d.Roles)
	flags = append(flags,
		"--stream-writers", nonEmpty(d.StreamWritersMode, "auto"),
		"--cp-max", nonEmpty(d.DBCPMax, "auto"),
		"--mem-limit", nonEmpty(d.WorkerMemLimit, "-"),
		"--main-mem-limit", nonEmpty(d.MainMemLimit, "-"),
		"--cpus", nonEmpty(d.WorkerCPUs, "-"),
	)
	args, err := cli.TopologySetArgs("custom", flags...)
	if err != nil {
		m.setStatusErr(err.Error())
		return m, nil
	}
	m.TopoModal = topoModalNone
	return m, func() tea.Msg {
		return RequestRunCmdMsg{Title: "Apply custom topology", Args: args}
	}
}

func (m Model) renderCustomModal(width int) string {
	cardW := width - 2
	if cardW < 36 {
		cardW = 36
	}
	innerW := cardW - 4
	rows := m.customFieldRows()
	start, end := windowSlice(m.CustomCursor, len(rows), 11)
	labelW := 26
	if innerW < 54 {
		labelW = 20
	}
	var lines []string
	for i := start; i < end; i++ {
		r := rows[i]
		val := m.theme.BadgeInfo.Render("◀ " + ui.Truncate(cli.SanitizeLine(r.Value), maxInt(8, innerW-labelW-8)) + " ▶")
		if r.Kind == "text" {
			val = ui.Truncate(cli.SanitizeLine(r.Value), maxInt(8, innerW-labelW-12)) + " " + m.theme.Muted.Render("[Enter]")
		}
		line := fmt.Sprintf("%-*s %s", labelW, ui.Truncate(r.Label, labelW), val)
		lines = append(lines, m.renderSelectable(i == m.CustomCursor, line))
	}
	tot := m.CustomDraft.Roles.Total()
	req := "Redis not required"
	if tot > 0 {
		req = "Redis required (auto Valkey or external)"
	}
	summary := ui.Truncate(fmt.Sprintf("Total workers: %d / 16 • %s", tot, req), innerW)
	hint := m.theme.Muted.Render(ui.Truncate("←/→: adjust • Enter: edit • [a] apply • [S] save • [X] delete • Esc: close", innerW))
	return m.theme.CardActive.Width(cardW).Render(
		m.theme.SectionTitle.Render(ui.Truncate("Custom Synapse Topology Editor", innerW)) + "\n\n" +
			strings.Join(lines, "\n") + "\n\n" + summary + "\n" + hint,
	)
}

// 3. Redis Mode & Migration Modal ([M])

type redisFieldRow struct {
	Key   string
	Label string
	Value string
	Kind  string // enum | text | action
}

func (m Model) initRedisDraft() redisModeDraft {
	d := redisModeDraft{
		Mode:            nonEmpty(m.rawSettingValue("REDIS_MODE"), "auto"),
		ValkeyPersist:   nonEmpty(m.rawSettingValue("VALKEY_PERSISTENCE"), "none"),
		ValkeyMaxMemory: nonEmpty(m.rawSettingValue("VALKEY_MAXMEMORY"), "256m"),
		Host:            m.rawSettingValue("REDIS_HOST"),
		Port:            nonEmpty(m.rawSettingValue("REDIS_PORT"), "6379"),
		Username:        m.rawSettingValue("REDIS_USERNAME"),
		TLS:             nonEmpty(m.rawSettingValue("REDIS_TLS"), "auto"),
		TLSCA:           m.rawSettingValue("REDIS_TLS_CA"),
		TLSClientCert:   m.rawSettingValue("REDIS_TLS_CLIENT_CERT"),
		DB:              nonEmpty(m.rawSettingValue("REDIS_DB"), "0"),
		Network:         m.rawSettingValue("REDIS_NETWORK"),
	}
	if m.RedisStatus != nil && d.Mode == "auto" && m.RedisStatus.ConfiguredMode != "" {
		d.Mode = m.RedisStatus.ConfiguredMode
	}
	return d
}

func (m Model) redisFieldRows() []redisFieldRow {
	d := m.RedisDraft
	rows := []redisFieldRow{
		{Key: "REDIS_MODE", Label: "REDIS_MODE", Value: d.Mode, Kind: "enum"},
	}
	switch d.Mode {
	case "external":
		rows = append(rows,
			redisFieldRow{Key: "REDIS_HOST", Label: "REDIS_HOST", Value: nonEmpty(d.Host, "(unset)"), Kind: "text"},
			redisFieldRow{Key: "REDIS_PORT", Label: "REDIS_PORT", Value: nonEmpty(d.Port, "6379"), Kind: "text"},
			redisFieldRow{Key: "REDIS_USERNAME", Label: "REDIS_USERNAME", Value: nonEmpty(d.Username, "(none)"), Kind: "text"},
			redisFieldRow{Key: "REDIS_TLS", Label: "REDIS_TLS", Value: nonEmpty(d.TLS, "auto"), Kind: "enum"},
			redisFieldRow{Key: "REDIS_TLS_CA", Label: "REDIS_TLS_CA", Value: nonEmpty(d.TLSCA, "(system)"), Kind: "text"},
			redisFieldRow{Key: "REDIS_TLS_CLIENT_CERT", Label: "REDIS_TLS_CLIENT_CERT", Value: nonEmpty(d.TLSClientCert, "(none)"), Kind: "text"},
			redisFieldRow{Key: "REDIS_DB", Label: "REDIS_DB (0-15)", Value: nonEmpty(d.DB, "0"), Kind: "text"},
			redisFieldRow{Key: "REDIS_NETWORK", Label: "REDIS_NETWORK", Value: nonEmpty(d.Network, "(none)"), Kind: "text"},
			redisFieldRow{Key: "_SET_REDIS_PASSWORD", Label: "Set REDIS_PASSWORD", Value: "[Enter -> TTY]", Kind: "action"},
			redisFieldRow{Key: "_SET_REDIS_KEY", Label: "Set REDIS_TLS_CLIENT_KEY", Value: "[Enter -> TTY]", Kind: "action"},
		)
	case "managed", "auto":
		rows = append(rows,
			redisFieldRow{Key: "VALKEY_PERSISTENCE", Label: "VALKEY_PERSISTENCE", Value: nonEmpty(d.ValkeyPersist, "none"), Kind: "enum"},
			redisFieldRow{Key: "VALKEY_MAXMEMORY", Label: "VALKEY_MAXMEMORY", Value: nonEmpty(d.ValkeyMaxMemory, "256m"), Kind: "text"},
		)
	}
	return rows
}

func (m Model) updateRedisModal(k string) (Model, tea.Cmd) {
	rows := m.redisFieldRows()
	if m.RedisCursor >= len(rows) && len(rows) > 0 {
		m.RedisCursor = len(rows) - 1
	}
	switch k {
	case "esc", "M":
		m.TopoModal = topoModalNone
		return m, nil
	case "up", "k":
		if m.RedisCursor > 0 {
			m.RedisCursor--
		}
	case "down", "j":
		if m.RedisCursor < len(rows)-1 {
			m.RedisCursor++
		}
	case "left", "h":
		m.cycleRedisField(-1)
	case "right", "l":
		m.cycleRedisField(1)
	case " ", "enter":
		if m.RedisCursor >= 0 && m.RedisCursor < len(rows) {
			r := rows[m.RedisCursor]
			switch r.Kind {
			case "enum":
				m.cycleRedisField(1)
			case "action":
				secretName := "REDIS_PASSWORD"
				if r.Key == "_SET_REDIS_KEY" {
					secretName = "REDIS_TLS_CLIENT_KEY"
				}
				return m, func() tea.Msg {
					return RequestTTYMsg{Title: "Set " + secretName, Args: []string{"secrets", "set", secretName}}
				}
			case "text":
				m.PromptMode = promptRedisField
				m.PromptContext = r.Key
				m.PromptErr = ""
				cur := m.redisDraftValue(r.Key)
				m.PromptInput.Placeholder = r.Value
				m.PromptInput.SetValue(cur)
				m.PromptInput.CursorEnd()
				m.PromptInput.Focus()
				return m, textinput.Blink
			}
		}
	case "t":
		m.LoadingNote = "Running 'eigenmatrix redis check --json'..."
		return m, m.RunRedisCheckCmd()
	case "s":
		return m.saveRedisDraft()
	}
	return m, nil
}

func (m *Model) cycleRedisField(dir int) {
	rows := m.redisFieldRows()
	if m.RedisCursor < 0 || m.RedisCursor >= len(rows) {
		return
	}
	cycle := func(cur string, opts []string) string {
		idx := 0
		for i, o := range opts {
			if o == cur {
				idx = i
				break
			}
		}
		return opts[(idx+dir+len(opts))%len(opts)]
	}
	switch rows[m.RedisCursor].Key {
	case "REDIS_MODE":
		m.RedisDraft.Mode = cycle(m.RedisDraft.Mode, []string{"auto", "managed", "external", "disabled"})
	case "VALKEY_PERSISTENCE":
		m.RedisDraft.ValkeyPersist = cycle(m.RedisDraft.ValkeyPersist, []string{"none", "rdb", "aof"})
	case "REDIS_TLS":
		m.RedisDraft.TLS = cycle(m.RedisDraft.TLS, []string{"auto", "true", "false"})
	}
}

func (m Model) redisDraftValue(key string) string {
	switch key {
	case "VALKEY_MAXMEMORY":
		return m.RedisDraft.ValkeyMaxMemory
	case "REDIS_HOST":
		return m.RedisDraft.Host
	case "REDIS_PORT":
		return m.RedisDraft.Port
	case "REDIS_USERNAME":
		return m.RedisDraft.Username
	case "REDIS_TLS_CA":
		return m.RedisDraft.TLSCA
	case "REDIS_TLS_CLIENT_CERT":
		return m.RedisDraft.TLSClientCert
	case "REDIS_DB":
		return m.RedisDraft.DB
	case "REDIS_NETWORK":
		return m.RedisDraft.Network
	}
	return ""
}

func (m *Model) applyRedisDraftEdit(key, val string) error {
	val = strings.TrimSpace(val)
	if cli.HasControlChars(val) {
		return fmt.Errorf("value contains disallowed control characters")
	}
	switch key {
	case "REDIS_HOST":
		if val != "" && !cli.ValidateRedisHost(val) {
			return fmt.Errorf("invalid Redis host %q", cli.SanitizeLine(val))
		}
		m.RedisDraft.Host = val
	case "REDIS_PORT":
		if val == "" {
			val = "6379"
		}
		if !cli.ValidateRedisPort(val) {
			return fmt.Errorf("REDIS_PORT must be 1..65535")
		}
		m.RedisDraft.Port = val
	case "REDIS_DB":
		if val == "" {
			val = "0"
		}
		if !cli.ValidatePositiveIntRange(val, 0, 15) {
			return fmt.Errorf("REDIS_DB must be 0..15")
		}
		m.RedisDraft.DB = val
	case "REDIS_NETWORK":
		if val != "" && !cli.ValidateNetworkName(val) {
			return fmt.Errorf("invalid Docker network name %q", cli.SanitizeLine(val))
		}
		m.RedisDraft.Network = val
	case "REDIS_USERNAME":
		m.RedisDraft.Username = val
	case "REDIS_TLS_CA":
		if val != "" && !cli.ValidateSafePath(val) {
			return fmt.Errorf("invalid CA path")
		}
		m.RedisDraft.TLSCA = val
	case "REDIS_TLS_CLIENT_CERT":
		if val != "" && !cli.ValidateSafePath(val) {
			return fmt.Errorf("invalid client certificate path")
		}
		m.RedisDraft.TLSClientCert = val
	case "VALKEY_MAXMEMORY":
		if val == "" {
			val = "256m"
		}
		m.RedisDraft.ValkeyMaxMemory = val
	}
	return nil
}

func (m Model) saveRedisDraft() (Model, tea.Cmd) {
	d := m.RedisDraft
	updates := map[string]string{
		"REDIS_MODE": d.Mode,
	}
	switch d.Mode {
	case "external":
		if !cli.ValidateRedisHost(d.Host) {
			m.setStatusErr("Set a valid REDIS_HOST before saving external Redis mode")
			return m, nil
		}
		updates["REDIS_HOST"] = d.Host
		updates["REDIS_PORT"] = nonEmpty(d.Port, "6379")
		updates["REDIS_USERNAME"] = d.Username
		updates["REDIS_TLS"] = nonEmpty(d.TLS, "auto")
		updates["REDIS_TLS_CA"] = d.TLSCA
		updates["REDIS_TLS_CLIENT_CERT"] = d.TLSClientCert
		updates["REDIS_DB"] = nonEmpty(d.DB, "0")
		updates["REDIS_NETWORK"] = d.Network
	case "managed", "auto":
		updates["VALKEY_PERSISTENCE"] = nonEmpty(d.ValkeyPersist, "none")
		updates["VALKEY_MAXMEMORY"] = nonEmpty(d.ValkeyMaxMemory, "256m")
	}
	m.TopoModal = topoModalNone
	m.LoadingNote = "Saving Redis configuration..."
	return m, m.SaveConfigUpdatesCmd("REDIS_MODE", updates)
}

func (m Model) renderRedisModal(width int) string {
	cardW := width - 2
	if cardW < 36 {
		cardW = 36
	}
	innerW := cardW - 4
	rows := m.redisFieldRows()
	start, end := windowSlice(m.RedisCursor, len(rows), 8)
	labelW := 22
	if innerW < 52 {
		labelW = 18
	}
	var flines []string
	for i := start; i < end; i++ {
		r := rows[i]
		val := ui.Truncate(cli.SanitizeLine(r.Value), maxInt(10, innerW-labelW-8))
		if r.Kind == "enum" {
			val = m.theme.BadgeInfo.Render("◀ " + val + " ▶")
		} else if r.Kind == "action" {
			val = m.theme.BadgeInfo.Render(val)
		}
		line := fmt.Sprintf("%-*s %s", labelW, ui.Truncate(r.Label, labelW), val)
		flines = append(flines, m.renderSelectable(i == m.RedisCursor, line))
	}

	var errBlock string
	if m.RedisErr != "" {
		errBlock = "\n\n" + m.theme.BadgeErr.Render(ui.Truncate("Redis error: "+cli.SanitizeLine(m.RedisErr), innerW))
	}

	var checkBlock string
	if m.RedisCheck != nil {
		rc := m.RedisCheck
		badge := m.theme.BadgeOK.Render("CHECK OK")
		if rc.Skipped {
			badge = m.theme.BadgeMuted.Render("SKIPPED")
		} else if !rc.OK {
			badge = m.theme.BadgeErr.Render("CHECK FAILED")
		}
		hdr := fmt.Sprintf("Check: %s mode=%s", badge, cli.SanitizeLine(rc.Mode))
		if rc.ServerKind != nil && rc.Version != nil {
			hdr += fmt.Sprintf(" (%s %s)", cli.SanitizeLine(*rc.ServerKind), cli.SanitizeLine(*rc.Version))
		}
		if rc.LatencyMS != nil {
			hdr += fmt.Sprintf(" %.1fms", *rc.LatencyMS)
		}
		slines := []string{ui.Truncate(hdr, maxInt(28, innerW-4))}
		for _, st := range rc.Steps {
			sb := m.theme.BadgeOK.Render("OK  ")
			if !st.OK {
				sb = m.theme.BadgeErr.Render("FAIL")
			} else if st.Status == "warn" {
				sb = m.theme.BadgeWarn.Render("WARN")
			}
			slines = append(slines, fmt.Sprintf("  %s %-8s %s", sb, ui.Truncate(cli.SanitizeLine(st.Step), 8), ui.Truncate(cli.SanitizeLine(st.Detail), maxInt(16, innerW-20))))
		}
		if rc.Error != nil && *rc.Error != "" {
			slines = append(slines, m.theme.BadgeErr.Render(ui.Truncate("  Error: "+cli.SanitizeLine(*rc.Error), maxInt(24, innerW-4))))
		}
		if rc.Remediation != nil && *rc.Remediation != "" {
			slines = append(slines, m.theme.Muted.Render(ui.Truncate("  Hint: "+cli.SanitizeLine(*rc.Remediation), maxInt(24, innerW-4))))
		}
		innerCardW := maxInt(32, innerW)
		checkBlock = "\n\n" + m.theme.Card.Width(innerCardW).Render(strings.Join(slines, "\n"))
	} else {
		checkBlock = "\n\n" + m.theme.Muted.Render(ui.Truncate("Press [t] to run live 'eigenmatrix redis check --json' pre-flight.", innerW))
	}

	hint := m.theme.Muted.Render(ui.Truncate("←/→: cycle • Enter: edit • [t] check • [s] save • Esc: close", innerW))
	return m.theme.CardActive.Width(cardW).Render(
		m.theme.SectionTitle.Render(ui.Truncate("Redis Bus Mode & Migration", innerW)) + "\n\n" +
			strings.Join(flines, "\n") + errBlock + checkBlock + "\n\n" + hint,
	)
}

// 4. ASCII Topology Diagram & Read-Only Technical Details Modal ([d])

func (m Model) updateDiagramModal(k string) (Model, tea.Cmd) {
	switch k {
	case "esc", "d":
		m.TopoModal = topoModalNone
	case "up", "k":
		if m.DiagramScroll > 0 {
			m.DiagramScroll--
		}
	case "down", "j":
		lines := m.buildTopologyDiagramAndDetails()
		maxScroll := len(lines) - 12
		if maxScroll < 0 {
			maxScroll = 0
		}
		if m.DiagramScroll < maxScroll {
			m.DiagramScroll++
		}
	}
	return m, nil
}

func (m Model) renderDiagramModal(width int) string {
	cardW := width - 2
	if cardW < 36 {
		cardW = 36
	}
	innerW := cardW - 4
	lines := m.buildTopologyDiagramAndDetails()
	maxVis := 16
	if width < 76 {
		maxVis = 12
	}
	maxScroll := len(lines) - maxVis
	if maxScroll < 0 {
		maxScroll = 0
	}
	scroll := m.DiagramScroll
	if scroll > maxScroll {
		scroll = maxScroll
	}
	end := scroll + maxVis
	if end > len(lines) {
		end = len(lines)
	}
	visible := make([]string, 0, end-scroll)
	for _, l := range lines[scroll:end] {
		visible = append(visible, ui.Truncate(l, innerW))
	}
	scrollHint := ui.Truncate(fmt.Sprintf("Lines %d-%d of %d • ↑/↓ scroll • Esc/d: close", scroll+1, end, len(lines)), innerW)
	return m.theme.CardActive.Width(cardW).Render(
		m.theme.SectionTitle.Render(ui.Truncate("Topology Diagram & Derived Details (Read-Only)", innerW)) + "\n\n" +
			strings.Join(visible, "\n") + "\n\n" +
			m.theme.Muted.Render(scrollHint),
	)
}

func (m Model) buildTopologyDiagramAndDetails() []string {
	roles := m.currentEffectiveRoles()
	workers := roles.Total()
	topoID := nonEmpty(m.rawSettingValue("SYNAPSE_TOPOLOGY"), "standard")
	redisMode := "disabled"
	redisTag := "[AUTO]"
	redisLabel := "no-redis"
	if m.TopologyDetails != nil {
		topoID = m.TopologyDetails.Topology.ID
		redisMode = m.TopologyDetails.Redis.Mode
		if m.TopologyDetails.Redis.ConfiguredMode != "auto" {
			redisTag = "[USER]"
		}
		if redisMode == "external" {
			redisTag = "[EXTERNAL]"
			redisLabel = fmt.Sprintf("external %s:%d", strVal(m.TopologyDetails.Redis.Host, "?"), intPtrVal(m.TopologyDetails.Redis.Port, 6379))
		} else if redisMode == "managed" {
			redisLabel = "valkey:6379 [MANAGED]"
		}
	} else if m.TopologyStatus != nil {
		topoID = m.TopologyStatus.ConfiguredTopology
		redisMode = m.TopologyStatus.Redis.Mode
		if redisMode == "managed" {
			redisLabel = "valkey:6379 [MANAGED]"
		} else if redisMode == "external" {
			redisTag = "[EXTERNAL]"
			redisLabel = "external-redis [EXTERNAL]"
		}
	}

	var out []string
	out = append(out, m.theme.Subtitle.Render("ASCII Traffic & Replication Architecture ("+cli.SanitizeLine(topoID)+")"))
	if workers == 0 {
		out = append(out,
			"  [reverse-proxy / edge :8008]",
			"               │",
			"               ▼",
			"       [synapse main :8008]  (monolith — all endpoints & media)",
			"               │",
			"               ▼",
			"          [postgres]",
		)
	} else {
		out = append(out, "  [edge :8008 / internal :18008]")
		if roles.Generic > 0 {
			out = append(out, fmt.Sprintf("    ├─ /sync, /client, /fed ──▶ [synapse-worker-1..%d :8083]", roles.Generic))
		}
		if roles.Client > 0 {
			out = append(out, fmt.Sprintf("    ├─ /sync, /client       ──▶ [synapse-client-1..%d :8083]", roles.Client))
		}
		if roles.FederationReader > 0 {
			out = append(out, fmt.Sprintf("    ├─ /federation          ──▶ [synapse-federation-reader-1..%d :8084]", roles.FederationReader))
		}
		if roles.EventPersister > 0 {
			out = append(out, fmt.Sprintf("    ├─ /send (room-ID hash) ──▶ [synapse-event-persister-1..%d :8086]", roles.EventPersister))
		}
		if roles.Media > 0 {
			out = append(out, "    ├─ /media               ──▶ [synapse-media-worker :8085] (MEDIA_DIR rw)")
		}
		out = append(out,
			"    └─ fallback / admin     ──▶ [synapse main :8008 / repl :9093]",
			"                                       │                │",
			fmt.Sprintf("          [%s] ◀─── pub/sub ───┴──▶ [postgres]   %s", redisLabel, redisTag),
		)
		var bgParts []string
		if roles.FederationSender > 0 {
			bgParts = append(bgParts, fmt.Sprintf("fed-sender(%d)", roles.FederationSender))
		}
		if roles.Appservice > 0 {
			bgParts = append(bgParts, "appservice")
		}
		if roles.Background > 0 {
			bgParts = append(bgParts, "background")
		}
		if len(bgParts) > 0 {
			out = append(out, "          background/outbound ──▶ ["+strings.Join(bgParts, ", ")+"]")
		}
	}

	out = append(out, "", m.theme.Subtitle.Render("Derived Settings & Provenance (Secrets Redacted)"))
	if m.TopologyDetails != nil {
		td := m.TopologyDetails
		topoTag := "[USER]"
		if td.Topology.Origin == "preset" {
			topoTag = "[AUTO]"
		}
		out = append(out, fmt.Sprintf("  topology=%s origin=%s rev=%s %s",
			cli.SanitizeLine(td.Topology.ID), cli.SanitizeLine(td.Topology.Origin), cli.SanitizeLine(td.Topology.Revision), topoTag))

		swTag := "[AUTO]"
		if m.rawSettingValue("SYNAPSE_STREAM_WRITERS_MODE") != "" && m.rawSettingValue("SYNAPSE_STREAM_WRITERS_MODE") != "auto" {
			swTag = "[OVERRIDE]"
		}
		out = append(out, fmt.Sprintf("  stream_writers_mode=%s %s", cli.SanitizeLine(td.Topology.StreamWritersMode), swTag))

		dbTag := "[AUTO]"
		if m.rawSettingValue("SYNAPSE_DB_CP_MAX") != "" && m.rawSettingValue("SYNAPSE_DB_CP_MAX") != "auto" {
			dbTag = "[OVERRIDE]"
		}
		out = append(out, fmt.Sprintf("  database=%s cp_min=%d cp_max=%d total_budget=%d (synapse=%d, mas=%d, bridges=%d, reserve=%d) %s",
			cli.SanitizeLine(td.Database.Mode), td.Database.CPMin, td.Database.CPMax, td.Database.Budget.Total,
			td.Database.ProjectedSynapseConns, td.Database.Budget.MAS, td.Database.Budget.Bridges, td.Database.Budget.Reserve, dbTag))

		out = append(out, fmt.Sprintf("  redis mode=%s configured=%s host=%s:%d db=%d tls=%v %s",
			cli.SanitizeLine(td.Redis.Mode), cli.SanitizeLine(td.Redis.ConfiguredMode), strVal(td.Redis.Host, "-"), intPtrVal(td.Redis.Port, 0), td.Redis.DB, td.Redis.TLSEnabled, redisTag))

		limTag := "[AUTO]"
		if td.Limits.WorkerMemLimit != nil || td.Limits.MainMemLimit != nil || td.Limits.WorkerCPUs != nil {
			limTag = "[OVERRIDE]"
		}
		out = append(out, fmt.Sprintf("  limits main_mem=%s worker_mem=%s worker_cpus=%s %s",
			strVal(td.Limits.MainMemLimit, "unlimited"), strVal(td.Limits.WorkerMemLimit, "unlimited"), strVal(td.Limits.WorkerCPUs, "unlimited"), limTag))

		if len(td.Services) > 0 {
			out = append(out, "", m.theme.Subtitle.Render("Derived Services & Ports [AUTO]"))
			for _, s := range td.Services {
				repl := "-"
				if s.ReplicationPort != nil {
					repl = strconv.Itoa(*s.ReplicationPort)
				}
				out = append(out, fmt.Sprintf("  %-22s role=%-14s port=%-4d repl=%-4s cfg=%s",
					cli.SanitizeLine(s.Name), cli.SanitizeLine(s.Role), s.HealthPort, repl, cli.SanitizeLine(s.ConfigFile)))
			}
		}
		if len(td.StreamWriters) > 0 {
			out = append(out, "", m.theme.Subtitle.Render("Derived stream_writers [AUTO]"))
			keys := make([]string, 0, len(td.StreamWriters))
			for k := range td.StreamWriters {
				keys = append(keys, k)
			}
			sort.Strings(keys)
			for _, k := range keys {
				cleanVals := make([]string, len(td.StreamWriters[k]))
				for i, v := range td.StreamWriters[k] {
					cleanVals[i] = cli.SanitizeLine(v)
				}
				out = append(out, fmt.Sprintf("  %-22s -> %s", cli.SanitizeLine(k), strings.Join(cleanVals, ", ")))
			}
		}
	} else {
		out = append(out, "  (Press [R] in Scaling & Topology to load live 'eigenmatrix topology details --json')")
	}
	return out
}

// ---- Contextual Guide for Scaling & Topology ----

func (m Model) topologyGuide() guides.Entry {
	switch m.TopoModal {
	case topoModalPresets:
		choices := m.presetChoices()
		if m.PresetCursor >= 0 && m.PresetCursor < len(choices) {
			return guides.TopologyPresetGuide(choices[m.PresetCursor].ID)
		}
	case topoModalRedis:
		if e, ok := guides.Lookup("redis:overview"); ok {
			return e
		}
	}
	rows := m.topologyRows()
	if m.TopoCursor >= 0 && m.TopoCursor < len(rows) && rows[m.TopoCursor].Kind == "redis" {
		if e, ok := guides.Lookup("redis:overview"); ok {
			return e
		}
	}
	topoID := nonEmpty(m.rawSettingValue("SYNAPSE_TOPOLOGY"), "standard")
	if m.TopologyStatus != nil && m.TopologyStatus.ConfiguredTopology != "" {
		topoID = m.TopologyStatus.ConfiguredTopology
	}
	return guides.TopologyPresetGuide(topoID)
}

func boolText(b bool) string {
	if b {
		return "true"
	}
	return "false"
}

func clampRange(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func nonEmpty(s, fallback string) string {
	if s == "" {
		return fallback
	}
	return s
}

func intPtrVal(p *int, fallback int) int {
	if p == nil {
		return fallback
	}
	return *p
}
