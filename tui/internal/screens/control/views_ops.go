package control

import (
	"fmt"
	"strings"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/screens/setup"
	"eigenmatrix/tui/internal/ui"
)

// ---- Tab 1: Dashboard ----

func (m Model) updateDashboard(k string) (Model, tea.Cmd) {
	switch k {
	case "u":
		return m, func() tea.Msg { return RequestTTYMsg{Title: "eigenmatrix up", Args: []string{"up"}} }
	case "r":
		return m, func() tea.Msg { return RequestRunCmdMsg{Title: "eigenmatrix restart", Args: []string{"restart"}} }
	case "d":
		m.ConfirmAction = "Stop the stack (eigenmatrix down)"
		m.ConfirmArgs = []string{"down"}
		m.ConfirmTTY = false
		return m, nil
	case "s":
		m.ActiveTab = TabConfig
		m.ConfigSub = 2
		m.clearStatus()
		if m.client != nil && m.TopologyStatus == nil {
			m.LoadingNote = "Loading topology & Redis status..."
			return m, m.LoadTopologyBundleCmd()
		}
		return m, nil
	case "p":
		m.ActiveTab = TabConfig
		m.ConfigSub = 3
		m.LoadingNote = "Computing config plan..."
		return m, m.LoadPlanCmd()
	case "R":
		m.LoadingNote = "Refreshing status & stats..."
		return m, m.RefreshAllCmd()
	}
	return m, nil
}

func (m Model) renderDashboard(width int) string {
	var parts []string
	if m.StatusErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("Status unavailable: "+m.StatusErr))
	}

	if m.Status != nil {
		s := m.Status
		badge := m.theme.BadgeOK.Render("● READY")
		if s.Secrets.Locked {
			badge = m.theme.BadgeWarn.Render("🔒 SECRETS LOCKED")
		} else if !s.Ready {
			badge = m.theme.BadgeErr.Render("▲ DEGRADED")
		}
		updBadge := m.theme.BadgeOK.Render("up to date")
		if m.UpdateCheck != nil && m.UpdateCheck.Updates > 0 {
			updBadge = m.theme.BadgeWarn.Render(fmt.Sprintf("%d waiting", m.UpdateCheck.Updates))
		}
		secTxt := "plaintext"
		if s.Secrets.Encrypted {
			if s.Secrets.Locked {
				secTxt = "encrypted (LOCKED)"
			} else {
				secTxt = "encrypted (open)"
			}
		}
		verTxt := s.ToolVersion
		if m.Version != nil && m.Version.Version != "" {
			verTxt = m.Version.Version
		}
		if verTxt == "" {
			verTxt = "1.0.0"
		}
		bakTxt := "none"
		if s.Backup != nil && s.Backup.LastAt != nil {
			age := ""
			if s.Backup.AgeDays != nil {
				age = fmt.Sprintf("%dd ago", *s.Backup.AgeDays)
			}
			enc := "plain"
			if s.Backup.Encrypted != nil && *s.Backup.Encrypted {
				enc = "age"
			}
			bakTxt = fmt.Sprintf("%s (%s)", age, enc)
		}
		summary := fmt.Sprintf(
			"Server: %s  %s  v%s  •  Backup: %s\nAuth: %s  •  Secrets: %s  •  Updates: %s",
			m.theme.SectionTitle.Render(cli.SanitizeLine(s.ServerName)), badge, verTxt, bakTxt,
			cli.SanitizeLine(s.SignIn.Auth), secTxt, updBadge,
		)
		if strip := m.renderDashboardTopologyStrip(width < 76); strip != "" {
			summary += "\n" + strip
		}
		parts = append(parts, m.theme.RenderCard(summary, width))

		// Live per-container health + CPU/RAM/Uptime table
		compact := width < 72
		var rows []string
		if compact {
			rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("%-16s %-9s %-6s %s", "SERVICE", "STATE", "CPU%", "MEM")))
		} else {
			rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("%-19s %-9s %-6s %-16s %-8s %s", "SERVICE", "STATE", "CPU%", "MEMORY", "UPTIME", "VERSION")))
		}
		maxSvc := 12
		if compact {
			maxSvc = 8
		}
		for idx, svc := range s.Services {
			if idx >= maxSvc {
				rows = append(rows, m.theme.Muted.Render(fmt.Sprintf("  ... and %d more service(s)", len(s.Services)-maxSvc)))
				break
			}
			st := fmt.Sprintf("%-9s", svc.State)
			if svc.Ready {
				st = m.theme.BadgeOK.Render(st)
			} else {
				st = m.theme.BadgeErr.Render(st)
			}
			cpuStr := "-"
			if svc.CPUPercent != nil {
				cpuStr = fmt.Sprintf("%.1f%%", *svc.CPUPercent)
			}
			memStr := "-"
			if svc.MemUsage != nil && *svc.MemUsage != "" {
				memStr = cli.SanitizeLine(*svc.MemUsage)
				if !compact && svc.MemLimit != nil && *svc.MemLimit != "" {
					memStr += "/" + cli.SanitizeLine(*svc.MemLimit)
				}
			}
			upStr := formatUptime(svc.UptimeSeconds)
			ver := strVal(svc.Version, "-")

			var line string
			if compact {
				line = fmt.Sprintf("%-16s %s %-6s %s", ui.Truncate(svc.Name, 16), st, cpuStr, ui.Truncate(memStr, 14))
			} else {
				line = fmt.Sprintf("%-19s %s %-6s %-16s %-8s %s", ui.Truncate(svc.Name, 19), st, cpuStr, ui.Truncate(memStr, 16), upStr, ui.Truncate(ver, 12))
			}
			rows = append(rows, line)
		}
		parts = append(parts, strings.Join(rows, "\n"))

		// Storage utilization bars (from --stats storage breakdown or file_systems fallback)
		if barBlock := m.renderStorageBars(s, compact, width); barBlock != "" {
			parts = append(parts, barBlock)
		}
	} else {
		parts = append(parts, m.theme.Muted.Render("No status snapshot loaded yet. Press [R] to refresh or [u] to run 'up'."))
	}

	actions := m.theme.KeyHint.Render("[u]") + " up  " +
		m.theme.KeyHint.Render("[r]") + " restart  " +
		m.theme.KeyHint.Render("[d]") + " down  " +
		m.theme.KeyHint.Render("[s]") + " scaling  " +
		m.theme.KeyHint.Render("[p]") + " preview  " +
		m.theme.KeyHint.Render("[R]") + " refresh"
	parts = append(parts, actions)
	return strings.Join(parts, "\n\n")
}

func (m Model) renderStorageBars(s *cli.StatusReport, compact bool, width int) string {
	var lines []string
	barW := 14
	if compact {
		barW = 8
	}
	addEntry := func(label string, e cli.StorageEntry) {
		if e.TotalBytes == nil || *e.TotalBytes <= 0 || e.UsedBytes == nil {
			return
		}
		usedPct := int((*e.UsedBytes * 100) / *e.TotalBytes)
		bar := renderBar(usedPct, barW)
		if usedPct >= 85 {
			bar = m.theme.BadgeErr.Render(bar)
		} else if usedPct >= 70 {
			bar = m.theme.BadgeWarn.Render(bar)
		} else {
			bar = m.theme.BadgeOK.Render(bar)
		}
		lines = append(lines, fmt.Sprintf("  %-11s %s %3d%%  %s / %s",
			label, bar, usedPct, ui.FormatBytes(*e.UsedBytes), ui.FormatBytes(*e.TotalBytes)))
	}

	if s.Storage != nil {
		addEntry("DATA_DIR", s.Storage.DataDir)
		addEntry("MEDIA_DIR", s.Storage.MediaDir)
		addEntry("BACKUP_DIR", s.Storage.BackupDir)
		addEntry("docker_root", s.Storage.DockerRoot)
	} else {
		for _, fs := range s.FileSystems {
			if fs.FreePercent != nil {
				usedPct := 100 - *fs.FreePercent
				bar := renderBar(usedPct, barW)
				if usedPct >= 85 {
					bar = m.theme.BadgeWarn.Render(bar)
				} else {
					bar = m.theme.BadgeOK.Render(bar)
				}
				lines = append(lines, fmt.Sprintf("  %-14s %s %3d%% used (%d%% free)", strings.Join(fs.Roles, "/"), bar, usedPct, *fs.FreePercent))
			}
		}
	}
	if len(lines) == 0 {
		return ""
	}
	return m.theme.RenderCard(m.theme.Subtitle.Render("Storage Utilization")+"\n"+strings.Join(lines, "\n"), width)
}

// ---- Tab 2: Config & Clients (Settings | Clients | Scaling & Topology | Change Preview) ----

func (m Model) updateConfigTab(k string) (Model, tea.Cmd) {
	switch k {
	case "left", "h":
		m.ConfigSub = (m.ConfigSub + 3) % 4
		return m.onConfigSubEntered()
	case "right", "l", "v":
		// Keep 'l' free for logs inside Scaling & Topology (ConfigSub == 2).
		if k == "l" && m.ConfigSub == 2 {
			break
		}
		m.ConfigSub = (m.ConfigSub + 1) % 4
		return m.onConfigSubEntered()
	case "w":
		if m.ConfigSub != 2 {
			return m, func() tea.Msg { return OpenSetupMsg{StartStep: setup.StepIdentity} }
		}
	case "p":
		m.ConfigSub = 3
		m.LoadingNote = "Computing config plan --diff..."
		return m, m.LoadPlanCmd()
	}

	switch m.ConfigSub {
	case 0: // Settings Editor
		filtered := m.filteredSettings()
		switch k {
		case "/":
			m.Searching = true
			m.SearchInput.Focus()
			return m, textinput.Blink
		case "t", "a":
			switch m.SettingsTier {
			case "all":
				m.SettingsTier = "shown"
			case "shown":
				m.SettingsTier = "advanced"
			default:
				m.SettingsTier = "all"
			}
			m.SettingCursor = 0
		case "up", "k":
			if m.SettingCursor > 0 {
				m.SettingCursor--
			}
		case "down", "j":
			if m.SettingCursor < len(filtered)-1 {
				m.SettingCursor++
			}
		case "z":
			return m, func() tea.Msg { return OpenRollbackMsg{} }
		case "enter":
			if m.SettingCursor >= 0 && m.SettingCursor < len(filtered) {
				s := filtered[m.SettingCursor]
				if s.Use == "secret" || s.Kind == "secret" || s.File == "-" {
					if !cli.ValidateSecretName(s.Name) || s.Kind != "secret" {
						m.setStatusErr(fmt.Sprintf("%s cannot be set via 'secrets set' (generated or invalid secret name)", cli.SanitizeLine(s.Name)))
						return m, nil
					}
					return m, func() tea.Msg {
						return RequestTTYMsg{Title: "Set Secret " + s.Name, Args: []string{"secrets", "set", s.Name}}
					}
				}
				m.PromptMode = promptEditSetting
				m.PromptContext = s.Name
				m.PromptErr = ""
				cur := m.rawSettingValue(s.Name)
				if cur == cli.RedactedSentinel {
					cur = ""
				}
				m.PromptInput.Placeholder = s.Default
				m.PromptInput.SetValue(cur)
				m.PromptInput.CursorEnd()
				m.PromptInput.Focus()
				return m, textinput.Blink
			}
		}
		return m, nil

	case 1: // Multi-Client Manager
		clients := m.knownClientRows()
		switch k {
		case "up", "k":
			if m.ClientCursor > 0 {
				m.ClientCursor--
			}
		case "down", "j":
			if m.ClientCursor < len(clients)-1 {
				m.ClientCursor++
			}
		case "R":
			m.LoadingNote = "Loading web clients..."
			return m, m.LoadClientsCmd()
		case "e":
			if m.ClientCursor < len(clients) {
				c := clients[m.ClientCursor]
				if cli.ValidateClientName(c.Name) {
					return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Enable " + c.Label, Args: []string{"client", "enable", c.Name}} }
				}
			}
		case "x":
			if m.ClientCursor < len(clients) {
				c := clients[m.ClientCursor]
				if cli.ValidateClientName(c.Name) {
					return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Disable " + c.Label, Args: []string{"client", "disable", c.Name}} }
				}
			}
		case "i":
			if m.ClientCursor < len(clients) {
				c := clients[m.ClientCursor]
				if cli.ValidateClientName(c.Name) {
					return m, func() tea.Msg { return RequestTTYMsg{Title: "Install " + c.Label, Args: []string{"client", "install", c.Name}} }
				}
			}
		case "X":
			if m.ClientCursor < len(clients) {
				c := clients[m.ClientCursor]
				if cli.ValidateClientName(c.Name) {
					m.ConfirmAction = fmt.Sprintf("Uninstall web client '%s' ('eigenmatrix client uninstall %s')", c.Name, c.Name)
					m.ConfirmArgs = []string{"client", "uninstall", c.Name}
					m.ConfirmTTY = true
					return m, nil
				}
			}
		case "c", "enter":
			if m.ClientCursor < len(clients) {
				c := clients[m.ClientCursor]
				if !cli.ValidateClientName(c.Name) {
					return m, nil
				}
				m.PromptMode = promptClientSubdomain
				m.PromptContext = c.Name
				m.PromptErr = ""
				cur := strVal(c.Host, "")
				m.PromptInput.Placeholder = c.Name + ".example.com"
				m.PromptInput.SetValue(cur)
				m.PromptInput.CursorEnd()
				m.PromptInput.Focus()
				return m, textinput.Blink
			}
		case "u":
			if m.ClientCursor < len(clients) {
				c := clients[m.ClientCursor]
				if cli.ValidateClientName(c.Name) {
					return m, func() tea.Msg { return RequestTTYMsg{Title: "Update " + c.Label, Args: []string{"client", "update", c.Name}} }
				}
			}
		case "b":
			if m.ClientCursor < len(clients) {
				c := clients[m.ClientCursor]
				if cli.ValidateClientName(c.Name) {
					return m, func() tea.Msg { return RequestTTYMsg{Title: "Rollback " + c.Label, Args: []string{"client", "rollback", c.Name}} }
				}
			}
		}
		return m, nil

	case 2: // Scaling & Topology
		return m.updateTopologySub(k)

	case 3: // Change Preview
		if k == "R" {
			m.LoadingNote = "Computing config plan --diff..."
			return m, m.LoadPlanCmd()
		}
		return m, nil
	}
	return m, nil
}

func (m Model) onConfigSubEntered() (Model, tea.Cmd) {
	if m.client == nil {
		return m, nil
	}
	if m.ConfigSub == 1 && m.Clients == nil {
		m.LoadingNote = "Loading web clients..."
		return m, m.LoadClientsCmd()
	}
	if m.ConfigSub == 2 && m.TopologyStatus == nil {
		m.LoadingNote = "Loading topology & Redis status..."
		return m, m.LoadTopologyBundleCmd()
	}
	if m.ConfigSub == 3 && m.Plan == nil {
		m.LoadingNote = "Computing config plan --diff..."
		return m, m.LoadPlanCmd()
	}
	return m, nil
}

func (m Model) renderConfigTab(width int) string {
	renderSubBar := func(title string, names []string) string {
		var subTabs []string
		for i, name := range names {
			if i == m.ConfigSub {
				subTabs = append(subTabs, m.theme.TabActive.Render(name))
			} else {
				subTabs = append(subTabs, m.theme.TabInactive.Render(name))
			}
		}
		return m.theme.SectionTitle.Render(title) + " " + strings.Join(subTabs, "") + " " + m.theme.Muted.Render("[←/→]")
	}
	header := renderSubBar("Config & Clients", []string{"Settings", "Clients", "Scaling & Topology", "Change Preview"})
	if len(cli.SanitizeLine(header)) > width {
		header = renderSubBar("Config", []string{"Settings", "Clients", "Scaling & Topology", "Plan"})
	}
	if len(cli.SanitizeLine(header)) > width {
		header = renderSubBar("Config", []string{"Cfg", "Cli", "Scale", "Plan"})
	}

	switch m.ConfigSub {
	case 0:
		searchLine := fmt.Sprintf("Tier [%s]  Search [/]: %s", m.theme.BadgeInfo.Render(m.SettingsTier), m.SearchInput.View())
		settings := m.filteredSettings()
		var rows []string
		start, end := windowSlice(m.SettingCursor, len(settings), 12)
		for i := start; i < end; i++ {
			s := settings[i]
			val := m.currentSettingValue(s)
			row := fmt.Sprintf("%-32s %-9s %s", ui.Truncate(s.Name, 32), s.Use, ui.Truncate(val, maxInt(14, width-48)))
			rows = append(rows, m.renderSelectable(i == m.SettingCursor, row))
		}
		if len(rows) == 0 {
			rows = append(rows, m.theme.Muted.Render("  (no settings match filter)"))
		}
		hint := m.theme.Muted.Render(ui.Truncate("[/] search  [a/t] tier  [Enter] edit/save  [w] wizard  [p] preview  [z] rollback", maxInt(24, width)))
		return strings.Join([]string{header, searchLine, strings.Join(rows, "\n"), hint}, "\n\n")

	case 1:
		var parts []string
		parts = append(parts, header)
		if m.ClientsErr != "" {
			parts = append(parts, m.theme.BadgeWarn.Render("client list: "+m.ClientsErr))
		}
		clients := m.knownClientRows()
		var rows []string
		rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-14s %-9s %-26s %-6s %s", "CLIENT", "STATE", "SUBDOMAIN", "PORT", "VERSION")))
		for i, c := range clients {
			st := m.theme.BadgeMuted.Render("disabled ")
			if c.Running && c.Healthy {
				st = m.theme.BadgeOK.Render("running  ")
			} else if c.Enabled {
				st = m.theme.BadgeWarn.Render("enabled  ")
			}
			host := strVal(c.Host, "-")
			ver := strVal(c.Version, "-")
			row := fmt.Sprintf("%-14s %s %-26s %-6d %s", ui.Truncate(c.Label, 14), st, ui.Truncate(host, 26), c.Port, ui.Truncate(ver, 12))
			rows = append(rows, m.renderSelectable(i == m.ClientCursor, row))
		}
		parts = append(parts, strings.Join(rows, "\n"))
		parts = append(parts, m.theme.Muted.Render("[e] enable  [x] disable  [i] install  [X] uninstall  [c] subdomain  [u] update  [b] rollback  [R] refresh"))
		return strings.Join(parts, "\n\n")

	case 2:
		return header + "\n\n" + m.renderTopologySub(width)

	default:
		var parts []string
		parts = append(parts, header)
		if m.PlanErr != "" {
			parts = append(parts, m.theme.BadgeErr.Render("Plan error: "+m.PlanErr))
		} else if m.Plan != nil {
			var pl []string
			if !m.Plan.Changes {
				pl = append(pl, m.theme.BadgeOK.Render("No pending changes — running containers match config."))
			} else {
				pl = append(pl, m.theme.BadgeWarn.Render("Pending changes on 'eigenmatrix up':"))
				for _, f := range m.Plan.Files {
					if f.Status != "unchanged" {
						pl = append(pl, fmt.Sprintf("  file %-30s [%s]", cli.SanitizeLine(f.Path), f.Status))
					}
				}
				for _, svc := range m.Plan.Services {
					if svc.Action != "unchanged" {
						pl = append(pl, fmt.Sprintf("  svc  %-20s -> %s (%s)", svc.Name, svc.Action, strings.Join(svc.Reasons, ", ")))
					}
				}
			}
			parts = append(parts, m.theme.RenderCard(strings.Join(pl, "\n"), width))
			if len(m.Plan.Diffs) > 0 {
				var dlines []string
				for _, d := range m.Plan.Diffs {
					dlines = append(dlines, m.theme.Subtitle.Render("--- "+cli.SanitizeLine(d.Path)))
					for _, l := range strings.Split(cli.SanitizeTerminal(d.Diff), "\n") {
						if len(dlines) >= 12 {
							dlines = append(dlines, "... (diff truncated)")
							break
						}
						dlines = append(dlines, l)
					}
				}
				parts = append(parts, m.theme.RenderCard(strings.Join(dlines, "\n"), width))
			}
		} else {
			parts = append(parts, m.theme.Muted.Render("Press [p] or [R] to run 'eigenmatrix config plan --diff --json'."))
		}
		parts = append(parts, m.theme.Muted.Render("[p/R] refresh plan  [w] open 9-step wizard"))
		return strings.Join(parts, "\n\n")
	}
}

func (m Model) knownClientRows() []cli.ClientInfo {
	if m.Clients != nil && len(m.Clients.Clients) > 0 {
		return m.Clients.Clients
	}
	var out []cli.ClientInfo
	for _, meta := range cli.KnownWebClients() {
		en := m.rawSettingValue(meta.EnableKey) == "true"
		var hPtr *string
		if h := m.rawSettingValue(meta.HostKey); h != "" {
			hPtr = &h
		}
		port := 8080
		fmt.Sscanf(meta.DefaultPort, "%d", &port)
		out = append(out, cli.ClientInfo{
			Name:     meta.Name,
			Label:    meta.Label,
			Delivery: meta.Delivery,
			Enabled:  en,
			Host:     hPtr,
			Port:     port,
		})
	}
	return out
}

func (m Model) filteredSettings() []cli.SettingMeta {
	if m.schema == nil {
		return nil
	}
	q := strings.ToLower(strings.TrimSpace(m.SearchInput.Value()))
	var out []cli.SettingMeta
	for _, s := range m.schema.Settings {
		if (s.Use == "secret" || s.Use == "passthrough" || s.Use == "hidden") && q == "" {
			continue
		}
		if m.SettingsTier == "shown" && s.Use != "shown" {
			continue
		}
		if m.SettingsTier == "advanced" && s.Use != "advanced" {
			continue
		}
		if q != "" && !strings.Contains(strings.ToLower(s.Name), q) && !strings.Contains(strings.ToLower(s.Description), q) {
			continue
		}
		out = append(out, s)
	}
	return out
}

func (m Model) rawSettingValue(name string) string {
	if m.state != nil {
		if v, ok := m.state.ConfigValues[name]; ok && v != "" {
			return v
		}
		if v, ok := m.state.IntegrationsValues[name]; ok && v != "" {
			return v
		}
	}
	return ""
}

func (m Model) currentSettingValue(s cli.SettingMeta) string {
	if v := m.rawSettingValue(s.Name); v != "" {
		return cli.SanitizeLine(v)
	}
	if s.Default != "" && s.Default != "-" {
		return "(default: " + s.Default + ")"
	}
	return "(unset)"
}

// ---- Tab 3: Bridges & Bots (Schema-Driven Bridges + Ecosystem Services) ----

type bridgeBotRow struct {
	Name      string
	Kind      string // bridge | service
	Service   string
	EnableKey string
	Enabled   bool
	State     string
	Health    string
	Detail    string
	GuideKey  string
	Desc      serviceDescriptor
}

func (m Model) bridgeBotRows() []bridgeBotRow {
	if m.schema == nil {
		return nil
	}
	healthByName := map[string]cli.BridgeHealthEntry{}
	if m.BridgeHealth != nil {
		for _, bh := range m.BridgeHealth.Bridges {
			healthByName[bh.Name] = bh
		}
	}
	svcByName := map[string]cli.ServiceStatus{}
	if m.Status != nil {
		for _, s := range m.Status.Services {
			svcByName[s.Name] = s
		}
	}

	var rows []bridgeBotRow
	for _, b := range m.schema.Bridges {
		desc := serviceDescriptorFromBridge(b)
		en := m.rawSettingValue(desc.EnabledSetting) == "true"
		r := bridgeBotRow{
			Name:      desc.Label,
			Kind:      desc.Kind,
			Service:   desc.ComposeService,
			EnableKey: desc.EnabledSetting,
			Enabled:   en,
			State:     "off",
			Health:    "-",
			Detail:    "-",
			GuideKey:  desc.GuideKey,
			Desc:      desc,
		}
		if bh, ok := healthByName[b.Name]; ok {
			if m.state == nil {
				r.Enabled = bh.Enabled
			}
			if bh.Running {
				r.State = "running"
			} else if r.Enabled && bh.Enabled {
				r.State = "stopped"
			}
			r.Health = bh.Health
			if bh.PingOK && bh.PingMS != nil {
				r.Detail = fmt.Sprintf("ping ok (%dms) enc:%s", *bh.PingMS, bh.Encryption)
			} else if bh.PingError != nil {
				r.Detail = "ping: " + cli.SanitizeLine(*bh.PingError)
			}
		} else if sv, ok := svcByName[desc.ComposeService]; ok {
			r.State = sv.State
			r.Health = strVal(sv.Health, "-")
		}
		if r.Enabled && r.State == "off" && r.Service != "" {
			r.State = "pending"
			if r.Detail == "-" {
				r.Detail = "press [u] to apply"
			}
		}
		if !r.Enabled && r.Detail == "-" {
			if hint := m.shortPreconditionHint(desc); hint != "" {
				r.Detail = hint
			} else if missing := m.missingRequiredFields(desc, nil); len(missing) > 0 {
				r.Detail = "needs " + strings.Join(missing, ", ")
			}
		}
		rows = append(rows, r)
	}

	for _, s := range m.schema.Services {
		desc := serviceDescriptorFromService(s)
		en := m.rawSettingValue(desc.EnabledSetting) == "true"
		stateStr := "off"
		if en && desc.ComposeService == "" {
			stateStr = "enabled"
		}
		r := bridgeBotRow{
			Name:      desc.Label,
			Kind:      desc.Kind,
			Service:   desc.ComposeService,
			EnableKey: desc.EnabledSetting,
			Enabled:   en,
			State:     stateStr,
			Health:    "-",
			Detail:    "-",
			GuideKey:  desc.GuideKey,
			Desc:      desc,
		}
		if desc.ComposeService != "" {
			if bh, ok := healthByName[desc.ComposeService]; ok {
				if m.state == nil {
					r.Enabled = bh.Enabled
				}
				if bh.Running {
					r.State = "running"
				} else if r.Enabled && bh.Enabled {
					r.State = "stopped"
				}
				r.Health = bh.Health
				if bh.PingOK && bh.PingMS != nil {
					r.Detail = fmt.Sprintf("ping ok (%dms)", *bh.PingMS)
				} else if bh.PingError != nil {
					r.Detail = "ping: " + cli.SanitizeLine(*bh.PingError)
				}
			}
			if sv, ok := svcByName[desc.ComposeService]; ok {
				r.State = sv.State
				r.Health = strVal(sv.Health, "-")
				if r.Detail == "-" {
					r.Detail = strVal(sv.Version, "ready")
				}
			}
		}
		if r.Enabled && r.State == "off" && r.Service != "" {
			r.State = "pending"
			if r.Detail == "-" {
				r.Detail = "press [u] to apply"
			}
		}
		if !r.Enabled && r.Detail == "-" {
			if hint := m.shortPreconditionHint(desc); hint != "" {
				r.Detail = hint
			} else if missing := m.missingRequiredFields(desc, nil); len(missing) > 0 {
				r.Detail = "needs " + strings.Join(missing, ", ")
			}
		}
		rows = append(rows, r)
	}
	return rows
}

func (m Model) updateBridgesTab(k string) (Model, tea.Cmd) {
	rows := m.bridgeBotRows()
	if m.BridgeCursor >= len(rows) && len(rows) > 0 {
		m.BridgeCursor = len(rows) - 1
	}
	switch k {
	case "up", "k":
		if m.BridgeCursor > 0 {
			m.BridgeCursor--
		}
	case "down", "j":
		if m.BridgeCursor < len(rows)-1 {
			m.BridgeCursor++
		}
	case "b":
		return m, func() tea.Msg { return OpenSetupMsg{StartStep: setup.StepBridges} }
	case "e":
		return m, func() tea.Msg { return OpenSetupMsg{StartStep: setup.StepEcosystem} }
	case "c":
		if m.BridgeCursor >= 0 && m.BridgeCursor < len(rows) {
			return m.openServiceModal(rows[m.BridgeCursor].Desc, false, "")
		}
	case "u":
		return m, func() tea.Msg {
			return RequestTTYMsg{Title: "Apply Changes (eigenmatrix up)", Args: []string{"up"}}
		}
	case "t":
		if m.BridgeCursor >= 0 && m.BridgeCursor < len(rows) {
			r := rows[m.BridgeCursor]
			if r.EnableKey == "" {
				return m, nil
			}
			if r.Enabled {
				m.LoadingNote = fmt.Sprintf("Disabling %s...", r.Name)
				return m, m.SaveSettingsBatchCmd(r.Name, map[string]string{r.EnableKey: "false"}, false)
			}
			if reason := m.checkServicePreconditions(r.Desc); reason != "" {
				m.setStatusWarn(reason)
				return m, nil
			}
			if missing := m.missingRequiredFields(r.Desc, nil); len(missing) > 0 {
				return m.openServiceModal(r.Desc, true, "Complete required fields below, then press [s] Save or [u] Save & Apply")
			}
			m.LoadingNote = fmt.Sprintf("Enabling %s...", r.Name)
			return m, m.SaveSettingsBatchCmd(r.Name, map[string]string{r.EnableKey: "true"}, false)
		}
	case "r":
		if m.BridgeCursor >= 0 && m.BridgeCursor < len(rows) {
			r := rows[m.BridgeCursor]
			if r.State == "pending" {
				m.setStatusWarn(r.Name + " is pending — press [u] to apply with 'eigenmatrix up'")
				return m, nil
			}
			if !r.Enabled && r.State == "off" {
				m.setStatusWarn(r.Name + " is off — press [c] to configure and [u] to start")
				return m, nil
			}
			if r.Service == "" {
				m.setStatusWarn(r.Name + " has no standalone container — press [c] to configure")
				return m, nil
			}
			if cli.ValidateServiceName(r.Service) {
				return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Restart " + r.Service, Args: []string{"restart", r.Service}} }
			}
		}
	case "l":
		if m.BridgeCursor >= 0 && m.BridgeCursor < len(rows) {
			r := rows[m.BridgeCursor]
			if r.State == "pending" {
				m.setStatusWarn(r.Name + " is pending — press [u] to apply with 'eigenmatrix up'")
				return m, nil
			}
			if !r.Enabled && r.State == "off" {
				m.setStatusWarn(r.Name + " is off — press [c] to configure and [u] to start")
				return m, nil
			}
			if r.Service == "" {
				m.setStatusWarn(r.Name + " has no standalone container — press [c] to configure")
				return m, nil
			}
			if cli.ValidateServiceName(r.Service) {
				return m, func() tea.Msg { return RequestTTYMsg{Title: "Logs: " + r.Service, Args: []string{"logs", r.Service}} }
			}
		}
	case "enter":
		if m.BridgeCursor >= 0 && m.BridgeCursor < len(rows) {
			r := rows[m.BridgeCursor]
			if !r.Enabled || r.State == "off" || r.State == "pending" || r.Service == "" {
				return m.openServiceModal(r.Desc, false, "")
			}
			if cli.ValidateServiceName(r.Service) {
				return m, func() tea.Msg { return RequestTTYMsg{Title: "Logs: " + r.Service, Args: []string{"logs", r.Service}} }
			}
		}
	case "R":
		m.LoadingNote = "Refreshing bridge health..."
		return m, tea.Batch(m.LoadBridgeHealthCmd(), m.LoadStatusCmd())
	}
	return m, nil
}

func (m Model) renderBridgesTab(width int) string {
	nBridges, nServices := 0, 0
	if m.schema != nil {
		nBridges = len(m.schema.Bridges)
		nServices = len(m.schema.Services)
	}
	title := fmt.Sprintf("Bridges & Ecosystem Services (%d Bridges + %d Services)", nBridges, nServices)
	header := m.theme.SectionTitle.Render(ui.Truncate(title, maxInt(24, width-2)))
	var parts []string
	parts = append(parts, header)
	if m.BridgeHealthErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render(ui.Truncate("bridge health: "+m.BridgeHealthErr, maxInt(24, width-2))))
	}

	rows := m.bridgeBotRows()
	start, end := windowSlice(m.BridgeCursor, len(rows), 14)
	var lines []string
	detailW := maxInt(14, width-50)
	lines = append(lines, m.theme.Subtitle.Render(ui.Truncate(fmt.Sprintf("  %-24s %-9s %-9s %s", "SERVICE", "STATE", "HEALTH", "PING / DETAIL"), maxInt(24, width))))
	for i := start; i < end; i++ {
		r := rows[i]
		st := m.theme.BadgeMuted.Render(fmt.Sprintf("%-9s", r.State))
		switch {
		case r.State == "running" || r.State == "enabled":
			st = m.theme.BadgeOK.Render(fmt.Sprintf("%-9s", r.State))
		case r.State == "pending":
			st = m.theme.BadgeWarn.Render(fmt.Sprintf("%-9s", r.State))
		case r.Enabled:
			st = m.theme.BadgeErr.Render(fmt.Sprintf("%-9s", r.State))
		}
		line := fmt.Sprintf("%-24s %s %-9s %s", ui.Truncate(r.Name, 24), st, ui.Truncate(r.Health, 9), ui.Truncate(r.Detail, detailW))
		lines = append(lines, m.renderSelectable(i == m.BridgeCursor, line))
	}
	if len(rows) == 0 {
		lines = append(lines, m.theme.Muted.Render("  (no bridges or services loaded from schema)"))
	}
	parts = append(parts, strings.Join(lines, "\n"))
	footer := "[c] configure  [t] toggle  [u] up  [r] restart  [l] logs  [b] bridges  [e] bots  [R] refresh"
	parts = append(parts, m.theme.Muted.Render(ui.Truncate(footer, maxInt(24, width))))
	return strings.Join(parts, "\n\n")
}
