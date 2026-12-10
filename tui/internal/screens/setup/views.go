package setup

import (
	"fmt"
	"strings"

	"github.com/charmbracelet/lipgloss"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/ui"
)

// ViewMain renders the main left/center pane of the wizard (Mode Chooser, Standard Setup, or 9-step Advanced Setup).
func (m Model) ViewMain(width int) string {
	var parts []string
	if m.ShowRecipeModal {
		parts = append(parts, m.renderRecipeModal(width))
	} else if m.Experience == SetupChoose {
		parts = append(parts, m.renderModeChooser(width))
	} else if m.Experience == SetupStandard {
		parts = append(parts, m.renderStandard(width))
	} else {
		parts = append(parts, m.renderStepBar(width))

		switch m.Step {
		case StepIdentity:
			parts = append(parts, m.theme.RenderPermanentBox(
				"PERMANENT CHOICE: Both HOMESERVER (synapse / tuwunel / continuwuity) and MATRIX_SERVER_NAME (@user:domain) are locked after the first start.", minInt(width, 70)))
			parts = append(parts, m.renderFieldList(m.currentFields(), m.Cursor, 12, width))
			if hs := m.Values["HOMESERVER"]; hs == "tuwunel" || hs == "continuwuity" {
				parts = append(parts, m.theme.RenderCard(
					m.theme.BadgeWarn.Render("Rust Engine Limitations ("+hs+")")+"\n"+
						"  • Works: Element X (Sliding Sync), Element Call, web clients, Maubot, Sygnal, ntfy, Fetchery/Music bots (manual tokens).\n"+
						"  • Synapse-only: managed bridges, double-puppeting, Hookshot, MAS/OIDC, SMTP, Draupnir, Baibot, REST Admin CLI (#admins room instead).", width))
			}
		case StepStorage:
			parts = append(parts, m.renderFieldList(m.currentFields(), m.Cursor, 12, width))
		case StepProxy:
			parts = append(parts, m.renderFieldList(m.currentFields(), m.Cursor, 8, width))
			if m.ProxyMode == ProxyBundled {
				parts = append(parts, m.theme.RenderCard(
					m.theme.Subtitle.Render("Built-In Traefik v3 (Automatic Let's Encrypt HTTPS)")+"\n"+
						fmt.Sprintf("  Ports: %s (HTTP->HTTPS) & %s (HTTPS)  •  Challenge: %s\n",
							nonEmpty(m.Values["PROXY_HTTP_PORT"], "80"),
							nonEmpty(m.Values["PROXY_HTTPS_PORT"], "443"),
							nonEmpty(m.Values["PROXY_ACME_CHALLENGE"], "http"))+
						"  Non-root RUN_UID, read_only: true, cap_drop: ALL, zero docker.sock mount.", width))
			} else {
				parts = append(parts, m.renderForwardTargets(width))
				parts = append(parts, m.theme.Muted.Render(ui.Truncate("Press [r] for NPM/Caddy/nginx/Traefik Proxy Recipe.", maxInt(20, width))))
			}
		case StepAuth:
			parts = append(parts, m.renderFieldList(m.currentFields(), m.Cursor, 12, width))
		case StepClients:
			parts = append(parts, m.renderClients(width))
		case StepCalls:
			parts = append(parts, m.renderFieldList(m.currentFields(), m.Cursor, 11, width))
			parts = append(parts, m.renderCallsNotes(width))
		case StepBridges:
			parts = append(parts, m.renderBridges(width))
		case StepEcosystem:
			parts = append(parts, m.renderEcosystem(width))
		case StepReview:
			parts = append(parts, m.renderReview(width))
		}
	}

	if m.Editing {
		parts = append(parts, m.theme.RenderCardActive(
			fmt.Sprintf("Editing %s: %s\n%s", m.EditKey, m.TextInput.View(), m.theme.Muted.Render("Enter: save  •  Esc: cancel")), width,
		))
	}
	if m.ErrorMsg != "" {
		parts = append(parts, m.theme.BadgeErr.Render("Error: "+cli.SanitizeLine(m.ErrorMsg)))
	} else if m.StatusMsg != "" {
		parts = append(parts, m.theme.BadgeOK.Render(cli.SanitizeLine(m.StatusMsg)))
	}

	return strings.Join(parts, "\n\n")
}

func (m Model) renderStepBar(width int) string {
	var items []string
	for i, name := range stepNames {
		if Step(i) == m.Step {
			items = append(items, m.theme.TabActive.Render(name))
		} else {
			items = append(items, m.theme.TabInactive.Render(name))
		}
	}
	bar := strings.Join(items, " ")
	if lipgloss.Width(bar) > width-2 {
		// Compact breadcrumb on standard/narrow terminals
		return m.theme.SectionTitle.Render(fmt.Sprintf("Setup Step %d/%d — %s", int(m.Step)+1, int(StepCount), stepNames[m.Step])) +
			"  " + m.theme.Muted.Render("[Tab: next • Shift+Tab: prev]")
	}
	return bar
}

func (m Model) renderFieldList(fields []fieldSpec, cursor int, maxVisible int, width int) string {
	if maxVisible <= 0 {
		maxVisible = len(fields)
	}
	labelW := 34
	if width > 0 && width < 76 {
		labelW = width/2 - 4
		if labelW < 20 {
			labelW = 20
		}
		if labelW > 34 {
			labelW = 34
		}
	}
	start, end := windowSlice(cursor, len(fields), maxVisible)
	var rows []string
	if start > 0 {
		rows = append(rows, m.theme.Muted.Render(fmt.Sprintf("  ▲ %d more above", start)))
	}
	for i := start; i < end; i++ {
		f := fields[i]
		prefix := "  "
		if i == cursor {
			prefix = "▸ "
		}
		valBudget := 0
		if width > 0 {
			valBudget = width - 2 - labelW - 1
			if valBudget < 8 {
				valBudget = 8
			}
		}
		if f.Disabled && width > 0 && f.DisableWhy != "" {
			// Reserve room for the [DisableWhy] tag when possible so the row stays on one line.
			maxValForWhy := valBudget - 16
			if maxValForWhy < 12 {
				maxValForWhy = valBudget
			}
			valDisplay := m.displayFieldValue(f, maxValForWhy)
			valW := lipgloss.Width(valDisplay)
			whyBudget := valBudget - valW - 4 // "  [" + "]"
			line := fmt.Sprintf("%s%-*s %s", prefix, labelW, ui.Truncate(f.Label, labelW), valDisplay)
			if whyBudget >= 8 {
				line += "  [" + ui.Truncate(f.DisableWhy, minInt(30, whyBudget)) + "]"
			}
			rows = append(rows, m.theme.Muted.Render(line))
			continue
		}
		valDisplay := m.displayFieldValue(f, valBudget)
		label := fmt.Sprintf("%-*s %s", labelW, ui.Truncate(f.Label, labelW), valDisplay)
		if f.Disabled {
			if f.DisableWhy != "" {
				label = m.theme.Muted.Render(prefix + label + "  [" + ui.Truncate(f.DisableWhy, 30) + "]")
			} else {
				label = m.theme.Muted.Render(prefix + label)
			}
		} else if i == cursor {
			label = m.theme.SelectedRow.Render(prefix + label)
		} else {
			label = m.theme.NormalRow.Render(prefix + label)
		}
		rows = append(rows, label)
	}
	if end < len(fields) {
		rows = append(rows, m.theme.Muted.Render(fmt.Sprintf("  ▼ %d more below", len(fields)-end)))
	}
	return strings.Join(rows, "\n")
}

func (m Model) displayFieldValue(f fieldSpec, maxW int) string {
	trunc := func(s string) string {
		if maxW > 0 {
			return ui.Truncate(s, maxW)
		}
		return s
	}
	switch f.Kind {
	case kindAction:
		return m.theme.BadgeInfo.Render("[Enter -> TTY]")
	case kindBool:
		on := false
		if f.Key == "_BACKUP_ENC" {
			on = m.BackupEnc
		} else {
			on = m.Values[f.Key] == "true"
		}
		if on {
			return m.theme.BadgeOK.Render("[ON]")
		}
		return m.theme.BadgeMuted.Render("[off]")
	case kindEnum:
		v := cli.SanitizeLine(m.getEnumValue(f.Key))
		if v == "" {
			v = "(inherit)"
		}
		if maxW > 4 {
			v = ui.Truncate(v, maxW-4)
		}
		return m.theme.BadgeInfo.Render("◀ " + v + " ▶")
	default:
		v := m.Values[f.Key]
		if v == "" {
			if f.Placeholder != "" {
				return m.theme.Muted.Render(trunc(f.Placeholder))
			}
			return m.theme.Muted.Render(trunc("(unset)"))
		}
		if v == cli.RedactedSentinel {
			return m.theme.BadgeWarn.Render(trunc("<redacted — preserved>"))
		}
		return trunc(cli.SanitizeLine(v))
	}
}

func (m Model) renderCollisionBanner(width int) string {
	cols := m.SubdomainCollisions()
	if len(cols) == 0 {
		return ""
	}
	var lines []string
	lines = append(lines, m.theme.BadgeErr.Render("SUBDOMAIN COLLISION DETECTED:"))
	for _, c := range cols {
		lines = append(lines, fmt.Sprintf("  • %s claimed by: %s", cli.SanitizeLine(c.Host), cli.SanitizeLine(strings.Join(c.Services, ", "))))
	}
	return m.theme.RenderPermanentBox(strings.Join(lines, "\n"), width)
}

func (m Model) proxyTargetFor(role, port string) string {
	proj := cli.SanitizeLine(nonEmpty(m.Values["COMPOSE_PROJECT"], "matrix"))
	port = cli.SanitizeLine(port)
	scheme := "http"
	if m.Values["PROXY_TLS"] == "true" {
		scheme = "https"
	}
	switch m.ProxyMode {
	case ProxyDockerNetwork:
		return fmt.Sprintf("%s://%s-%s:%s", scheme, proj, role, port)
	case ProxyRemoteTLS:
		bind := cli.SanitizeLine(nonEmpty(m.Values["BIND_ADDRESS"], "192.0.2.10"))
		return fmt.Sprintf("https://%s:%s (internal CA)", bind, port)
	default:
		return fmt.Sprintf("%s://127.0.0.1:%s", scheme, port)
	}
}

func (m Model) renderForwardTargets(width int) string {
	sn := cli.SanitizeLine(nonEmpty(m.Values["MATRIX_SERVER_NAME"], "example.com"))
	hs := cli.SanitizeLine(nonEmpty(m.Values["MATRIX_HOMESERVER_HOST"], "matrix."+sn))
	synPort := cli.SanitizeLine(nonEmpty(m.Values["SYNAPSE_PORT"], "8008"))
	wkPort := cli.SanitizeLine(nonEmpty(m.Values["WELLKNOWN_PORT"], "8081"))
	masPort := cli.SanitizeLine(nonEmpty(m.Values["MAS_PORT"], "8085"))
	callsPort := cli.SanitizeLine(nonEmpty(m.Values["CALLS_PORT"], "8082"))
	hooksPort := cli.SanitizeLine(nonEmpty(m.Values["WEBHOOKS_PORT"], "8084"))

	var lines []string
	lines = append(lines, m.theme.Subtitle.Render("Live Reverse-Proxy Forward Targets"))
	if m.ProxyMode == ProxyDockerNetwork {
		netName := cli.SanitizeLine(nonEmpty(m.Values["PROXY_NETWORK"], "proxy"))
		lines = append(lines, fmt.Sprintf("  Docker network: %s (no host web ports published)", netName))
	}
	lines = append(lines, fmt.Sprintf("  https://%-26s -> %s", hs, m.proxyTargetFor("homeserver", synPort)))
	for _, c := range m.Clients {
		if m.Values[c.EnableKey] == "true" {
			h := cli.SanitizeLine(nonEmpty(m.Values[c.HostKey], c.DefaultSub+"."+sn))
			p := cli.SanitizeLine(nonEmpty(m.Values[c.PortKey], c.DefaultPort))
			lines = append(lines, fmt.Sprintf("  https://%-26s -> %s", h, m.proxyTargetFor(c.Name, p)))
		}
	}
	if m.Values["ENABLE_WELLKNOWN"] == "true" {
		lines = append(lines, fmt.Sprintf("  https://%-26s -> %s (/.well-known/matrix/*)", sn, m.proxyTargetFor("wellknown", wkPort)))
	}
	if m.Values["AUTH"] == "mas" {
		masHost := cli.SanitizeLine(nonEmpty(m.Values["MAS_HOST"], "auth."+sn))
		lines = append(lines, fmt.Sprintf("  https://%-26s -> %s", masHost, m.proxyTargetFor("mas", masPort)))
	}
	if m.Values["ENABLE_CALLS"] == "true" {
		callsHost := cli.SanitizeLine(nonEmpty(m.Values["CALLS_HOST"], "rtc."+sn))
		lines = append(lines, fmt.Sprintf("  https://%-26s -> %s", callsHost, m.proxyTargetFor("calls", callsPort)))
	}
	if m.Values["ENABLE_WEBHOOKS"] == "true" {
		hooksHost := cli.SanitizeLine(nonEmpty(m.Values["WEBHOOKS_HOST"], "hooks."+sn))
		lines = append(lines, fmt.Sprintf("  https://%-26s -> %s", hooksHost, m.proxyTargetFor("webhooks", hooksPort)))
	}
	if m.Values["ENABLE_SYGNAL"] == "true" {
		h := cli.SanitizeLine(nonEmpty(m.Values["SYGNAL_HOST"], "push."+sn))
		lines = append(lines, fmt.Sprintf("  https://%-26s -> %s", h, m.proxyTargetFor("sygnal", nonEmpty(m.Values["SYGNAL_PORT"], "8088"))))
	}
	if m.Values["ENABLE_NTFY"] == "true" {
		h := cli.SanitizeLine(nonEmpty(m.Values["NTFY_HOST"], "ntfy."+sn))
		lines = append(lines, fmt.Sprintf("  https://%-26s -> %s", h, m.proxyTargetFor("ntfy", nonEmpty(m.Values["NTFY_PORT"], "8089"))))
	}
	if m.Values["ENABLE_MAUBOT"] == "true" {
		h := cli.SanitizeLine(nonEmpty(m.Values["MAUBOT_HOST"], "maubot."+sn))
		lines = append(lines, fmt.Sprintf("  https://%-26s -> %s", h, m.proxyTargetFor("maubot", nonEmpty(m.Values["MAUBOT_PORT"], "8090"))))
	}
	return m.theme.RenderCard(strings.Join(lines, "\n"), width)
}

func (m Model) renderClients(width int) string {
	sn := cli.SanitizeLine(nonEmpty(m.Values["MATRIX_SERVER_NAME"], "example.com"))
	if m.ClientSub == clientEditView {
		c := m.Clients[m.ActiveClient]
		header := m.theme.SectionTitle.Render(fmt.Sprintf("Web Clients Studio › %s (%s)", c.Label, c.Delivery))
		body := m.renderFieldList(m.clientEditFields(c), m.ClientField, 8, width)
		var parts []string
		parts = append(parts, header, body)
		if col := m.renderCollisionBanner(width); col != "" {
			parts = append(parts, col)
		}
		parts = append(parts, m.theme.Muted.Render("Enter/Space: edit or toggle  •  Esc: back to client list"))
		return strings.Join(parts, "\n\n")
	}

	header := m.theme.SectionTitle.Render("Web Clients Studio — Multi-Select 8 Matrix Web Clients")
	sub := m.theme.Muted.Render("Space: toggle  •  Enter: edit subdomain/port  •  Tab: Calls & Forges")

	var rows []string
	enabledCount := 0
	var proxyLines []string
	compact := width < 66
	for i, c := range m.Clients {
		on := m.Values[c.EnableKey] == "true"
		check := "[ ]"
		if on {
			check = m.theme.BadgeOK.Render("[x]")
			enabledCount++
		}
		prefix := "  "
		if i == m.ClientCursor {
			prefix = "▸ "
		}
		host := cli.SanitizeLine(nonEmpty(m.Values[c.HostKey], c.DefaultSub+"."+sn))
		port := cli.SanitizeLine(nonEmpty(m.Values[c.PortKey], c.DefaultPort))
		badge := m.theme.BadgeInfo.Render("[container]")
		if c.Delivery == "static-bundle" {
			badge = m.theme.BadgeWarn.Render("[bundle]")
		}
		line := fmt.Sprintf("%s %-15s %-23s :%-4s %s", check, c.Label, ui.Truncate(host, 23), port, badge)
		if compact {
			line = fmt.Sprintf("%s %-15s %s", check, c.Label, ui.Truncate(host, 24))
		}
		if i == m.ClientCursor {
			rows = append(rows, m.theme.SelectedRow.Render(prefix+line))
		} else {
			rows = append(rows, m.theme.NormalRow.Render(prefix+line))
		}
		if on {
			proxyLines = append(proxyLines, fmt.Sprintf("  https://%-23s -> %s", ui.Truncate(host, 23), m.proxyTargetFor(c.Name, port)))
		}
	}

	parts := []string{header, sub, strings.Join(rows, "\n")}
	if col := m.renderCollisionBanner(width); col != "" {
		parts = append(parts, col)
	} else if enabledCount > 0 && !compact {
		preview := m.theme.Subtitle.Render(fmt.Sprintf("Live Proxy Targets (%d enabled — zero collisions)", enabledCount)) + "\n" + strings.Join(proxyLines, "\n")
		parts = append(parts, m.theme.RenderCard(preview, width))
	}
	return strings.Join(parts, "\n\n")
}

func (m Model) renderCallsNotes(width int) string {
	var notes []string
	if m.Values["ENABLE_CALLS"] == "true" {
		notes = append(notes, "• LiveKit MatrixRTC: forward 7881/tcp and 7882/udp on your router.")
	}
	if m.Values["ENABLE_COTURN"] == "true" {
		notes = append(notes, "• coturn TURN: COTURN_HOST DNS must be DNS-only (no CDN proxy); open 3478/tcp+udp and 49160-49459/udp.")
	}
	if m.Values["ENABLE_WEBHOOKS"] == "true" {
		var forges []string
		if m.Values["WEBHOOKS_GITHUB"] == "true" {
			forges = append(forges, "GitHub")
		}
		if m.Values["WEBHOOKS_GITLAB"] == "true" {
			forges = append(forges, "GitLab")
		}
		if m.Values["WEBHOOKS_JIRA"] == "true" {
			forges = append(forges, "Jira")
		}
		extra := ""
		if len(forges) > 0 {
			extra = " (native forges: " + strings.Join(forges, ", ") + ")"
		}
		notes = append(notes, "• matrix-hookshot"+extra+": posts into unencrypted rooms; keep webhook/OAuth secrets in SECRETS_DIR.")
	}
	if len(notes) == 0 {
		notes = append(notes, "All optional media/forge services are off. Press Tab to continue to Bridges Studio.")
	}
	return m.theme.RenderCard(strings.Join(notes, "\n"), width)
}

func (m Model) renderBridges(width int) string {
	switch m.BridgeSub {
	case bridgeEditView:
		b := m.Bridges[m.ActiveBridge]
		header := m.theme.SectionTitle.Render(fmt.Sprintf("Bridges Studio › %s (%s)", b.Label, b.Name))
		badges := m.bridgeBadges(b)
		dpLine := m.theme.Muted.Render("Double puppeting: ")
		if !b.DoublePuppet {
			dpLine += m.theme.BadgeWarn.Render("Not supported on " + b.Label)
		} else if m.Values["BRIDGE_DOUBLE_PUPPET"] == "true" {
			dpLine += m.theme.BadgeOK.Render("Enabled globally (" + cli.SanitizeLine(nonEmpty(m.Values["BRIDGE_DOUBLE_PUPPET_USERS"], "no users listed yet")) + ")")
		} else {
			dpLine += m.theme.BadgeMuted.Render("Off globally (press Esc then 'G' to configure)")
		}
		body := m.renderFieldList(m.bridgeEditFields(b), m.SubCursor, 10, width)
		hint := m.theme.Muted.Render("Esc: back to bridge list  •  Enter/Space: edit or toggle  •  ←/→: cycle options")
		return strings.Join([]string{header + "  " + badges, dpLine, body, hint}, "\n\n")

	case bridgeGlobalsView:
		header := m.theme.SectionTitle.Render("Bridges Studio › Global Bridge Defaults")
		body := m.renderFieldList(m.bridgeGlobalFields(), m.SubCursor, 8, width)
		var eff []string
		eff = append(eff, m.theme.Subtitle.Render("Effective Inheritance Preview (enabled bridges)"))
		enabledCount := 0
		for _, b := range m.Bridges {
			if m.Values[bridgeEnvKey(b.Name, "")] != "true" {
				continue
			}
			enabledCount++
			effEnc := cli.SanitizeLine(m.effectiveBridgeEncryption(b))
			effAdmin := cli.SanitizeLine(nonEmpty(m.Values[bridgeEnvKey(b.Name, "ADMINS")], nonEmpty(m.Values["BRIDGE_ADMIN"], "(none)")))
			if !b.UsersAdmins {
				effAdmin = "bot-managed"
			}
			eff = append(eff, fmt.Sprintf("  %-18s enc=%-8s admins=%s", b.Label, effEnc, effAdmin))
		}
		if enabledCount == 0 {
			eff = append(eff, m.theme.Muted.Render("  (no bridges enabled yet)"))
		}
		hint := m.theme.Muted.Render("Esc: back to bridge list")
		return strings.Join([]string{header, body, m.theme.RenderCard(strings.Join(eff, "\n"), width), hint}, "\n\n")

	default:
		compact := width <= 76
		header := m.theme.SectionTitle.Render(fmt.Sprintf("Bridges Studio — Select & Configure %d Bridges (integrations.env)", len(m.Bridges)))
		sub := m.theme.Muted.Render(ui.Truncate("Space: toggle  •  Enter: configure  •  G: global defaults  •  Tab: next", maxInt(24, width)))
		if hs := m.Values["HOMESERVER"]; hs == "tuwunel" || hs == "continuwuity" {
			sub = m.theme.BadgeWarn.Render("Synapse only: managed appservice bridges and double-puppeting are not supported on "+hs+" (switch to HOMESERVER=synapse for bridges).")
		}
		maxRows := len(m.Bridges)
		if compact {
			maxRows = 11
		}
		start, end := windowSlice(m.BridgeCursor, len(m.Bridges), maxRows)
		var rows []string
		for i := start; i < end; i++ {
			b := m.Bridges[i]
			enabled := m.Values[bridgeEnvKey(b.Name, "")] == "true"
			check := "[ ]"
			if enabled {
				check = m.theme.BadgeOK.Render("[x]")
			}
			prefix := "  "
			if i == m.BridgeCursor {
				prefix = "▸ "
			}
			line := fmt.Sprintf("%s %-19s %s", check, ui.Truncate(b.Label, 19), m.bridgeBadges(b))
			if enabled && !compact {
				hist := cli.SanitizeLine(nonEmpty(m.Values[bridgeEnvKey(b.Name, "HISTORY")], defaultBridgeHistory(b)))
				enc := cli.SanitizeLine(m.effectiveBridgeEncryption(b))
				line += "  " + m.theme.Muted.Render(fmt.Sprintf("hist:%s enc:%s", hist, enc))
			}
			if i == m.BridgeCursor {
				rows = append(rows, m.theme.SelectedRow.Render(prefix+line))
			} else {
				rows = append(rows, m.theme.NormalRow.Render(prefix+line))
			}
		}
		if compact {
			return strings.Join([]string{header, sub, strings.Join(rows, "\n")}, "\n")
		}
		globText := fmt.Sprintf(
			"Global defaults: BRIDGE_ENCRYPTION=%s  •  BRIDGE_ADMIN=%s  •  BRIDGE_DOUBLE_PUPPET=%s",
			cli.SanitizeLine(nonEmpty(m.Values["BRIDGE_ENCRYPTION"], "off")),
			cli.SanitizeLine(nonEmpty(m.Values["BRIDGE_ADMIN"], "(none)")),
			cli.SanitizeLine(nonEmpty(m.Values["BRIDGE_DOUBLE_PUPPET"], "false")),
		)
		globSummary := m.theme.Muted.Width(maxInt(24, width)).Render(globText)
		return strings.Join([]string{header, sub, strings.Join(rows, "\n"), globSummary}, "\n\n")
	}
}

func (m Model) bridgeBadges(b cli.BridgeMeta) string {
	var bs []string
	switch b.Encryption {
	case "bridgev2", "discord":
		bs = append(bs, m.theme.BadgeOK.Render("[E2BE]"))
	case "native":
		bs = append(bs, m.theme.BadgeOK.Render("[Native-E2EE]"))
	default:
		bs = append(bs, m.theme.BadgeWarn.Render("[No-E2BE]"))
	}
	if b.DoublePuppet {
		bs = append(bs, m.theme.BadgeInfo.Render("[Double-Puppet]"))
	}
	if b.Relay {
		bs = append(bs, m.theme.BadgeMuted.Render("[Relay]"))
	}
	switch b.Name {
	case "imessage":
		bs = append(bs, m.theme.BadgeWarn.Render("[BlueBubbles]"))
	case "telegram":
		bs = append(bs, m.theme.BadgeInfo.Render("[API-Key]"))
	case "irc":
		bs = append(bs, m.theme.BadgeInfo.Render("[Heisenbridge]"))
	case "email":
		bs = append(bs, m.theme.BadgeInfo.Render("[Postmoogle]"))
	}
	return strings.Join(bs, " ")
}

func (m Model) effectiveBridgeEncryption(b cli.BridgeMeta) string {
	switch b.Encryption {
	case "unsupported":
		return "off"
	case "native":
		return "native"
	}
	if v := m.Values[bridgeEnvKey(b.Name, "ENCRYPTION")]; v != "" {
		return v
	}
	return nonEmpty(m.Values["BRIDGE_ENCRYPTION"], "off")
}

func (m Model) renderEcosystem(width int) string {
	compact := width < 76
	ecoLbl := "Bots, Push & AI"
	wrkLbl := "Scaling, Topology & Redis"
	if compact {
		ecoLbl = "Bots & AI"
		wrkLbl = "Scaling & Redis"
	}
	ecoTab := m.theme.TabInactive.Render(ecoLbl)
	wrkTab := m.theme.TabInactive.Render(wrkLbl)
	if m.EcoSection == 0 {
		ecoTab = m.theme.TabActive.Render(ecoLbl)
	} else {
		wrkTab = m.theme.TabActive.Render(wrkLbl)
	}
	header := m.theme.SectionTitle.Render("Ecosystem & Scaling") + "  " + ecoTab + " " + wrkTab + "  " + m.theme.Muted.Render("[s]")

	var parts []string
	parts = append(parts, header)
	if m.EcoSection == 0 {
		if hs := m.Values["HOMESERVER"]; hs == "tuwunel" || hs == "continuwuity" {
			parts = append(parts, m.theme.BadgeWarn.Render("On "+hs+": Maubot, Sygnal & ntfy work natively; Fetchery/Music bots need manual 'secrets set' tokens; Draupnir & Baibot require Synapse."))
		}
	}

	if m.EcoSection == 1 {
		parts = append(parts, m.renderHardwareCard(width))
		if m.EcoWorkloadOpen {
			parts = append(parts, m.renderWorkloadPanel(width))
		} else {
			maxRows := 10
			if compact {
				maxRows = 7
			}
			parts = append(parts, m.renderFieldList(m.currentFields(), m.Cursor, maxRows, width))
			parts = append(parts, m.renderScalingSummaryCard(width))
		}
		if col := m.renderCollisionBanner(width); col != "" {
			parts = append(parts, col)
		}
		return strings.Join(parts, "\n\n")
	}

	maxRows := 12
	if compact {
		maxRows = 9
	}
	parts = append(parts, m.renderFieldList(m.currentFields(), m.Cursor, maxRows, width))

	var on []string
	if m.Values["ENABLE_DRAUPNIR"] == "true" {
		on = append(on, "Draupnir")
	}
	if m.Values["ENABLE_SYGNAL"] == "true" {
		on = append(on, "Sygnal")
	}
	if m.Values["ENABLE_NTFY"] == "true" {
		on = append(on, "ntfy")
	}
	if m.Values["ENABLE_MAUBOT"] == "true" {
		lbl := "Maubot"
		if m.Values["ENABLE_FORGEJO_BOT"] == "true" {
			lbl += "+Forgejo"
		}
		on = append(on, lbl)
	}
	if m.Values["ENABLE_AI_BOT"] == "true" {
		on = append(on, "Baibot("+cli.SanitizeLine(nonEmpty(m.Values["AI_BOT_PROVIDER"], "openai"))+")")
	}
	if m.Values["ENABLE_FETCHERY_BOT"] == "true" {
		on = append(on, "Fetchery")
	}
	if m.Values["ENABLE_MUSIC_BOT"] == "true" {
		on = append(on, "MusicBot")
	}
	summary := "none enabled"
	if len(on) > 0 {
		summary = strings.Join(on, ", ")
	}
	note := "Enabled ecosystem services: " + summary
	if m.Values["ENABLE_CALLS"] != "true" {
		note += "\nMatrix Music Bot: [requires Calls — Step 6] (press [6] to jump to Step 6)"
	}
	if m.isRustEngine() {
		note += "\nHomeserver Scaling: Single-process Rust engine (" + cli.SanitizeLine(m.Values["HOMESERVER"]) + ") — built-in multi-threading, no worker pool needed."
	} else {
		note += "\nPress [s] to configure Synapse Scaling, Topology & Redis."
	}
	if col := m.renderCollisionBanner(width); col != "" {
		parts = append(parts, col)
	}
	parts = append(parts, m.theme.RenderCard(note, width))
	return strings.Join(parts, "\n\n")
}

func (m Model) renderReview(width int) string {
	header := m.theme.SectionTitle.Render("Review, Change Preview & Apply")
	hs := cli.SanitizeLine(nonEmpty(m.Values["HOMESERVER"], "synapse"))
	proxyTxt := "external (" + m.getEnumValue("_PROXY_MODE") + ")"
	if m.ProxyMode == ProxyBundled {
		proxyTxt = fmt.Sprintf("bundled Traefik v3 (%s, %s/%s)",
			nonEmpty(m.Values["PROXY_ACME_CHALLENGE"], "http"),
			nonEmpty(m.Values["PROXY_HTTP_PORT"], "80"),
			nonEmpty(m.Values["PROXY_HTTPS_PORT"], "443"))
	}
	uidTxt := nonEmpty(m.Values["RUN_UID"], "auto") + ":" + nonEmpty(m.Values["RUN_GID"], "auto")
	archSummary := m.theme.RenderCard(fmt.Sprintf("Architecture: Engine=%s  •  Proxy=%s  •  Runtime UID=%s", hs, proxyTxt, uidTxt), width)
	diffText := cli.SanitizeTerminal(m.CachedDiff)
	if diffText == "" {
		diffText = "(no diff preview)"
	}
	diffLines := strings.Split(strings.TrimRight(diffText, "\n"), "\n")
	if len(diffLines) > 12 {
		diffLines = append(diffLines[:11], fmt.Sprintf("... (%d more lines)", len(diffLines)-11))
	}
	diffBox := m.theme.RenderCard(strings.Join(diffLines, "\n"), width)

	var acts []string
	for i, a := range reviewActions {
		prefix := "  "
		if i == m.ReviewCursor {
			prefix = "▸ "
			acts = append(acts, m.theme.SelectedRow.Render(prefix+"[ "+a+" ]"))
		} else {
			acts = append(acts, m.theme.NormalRow.Render(prefix+"[ "+a+" ]"))
		}
	}

	parts := []string{header, archSummary}
	if col := m.renderCollisionBanner(width); col != "" {
		parts = append(parts, col)
	}
	parts = append(parts, diffBox, strings.Join(acts, "\n"))
	if m.LoadingCheck {
		parts = append(parts, m.theme.BadgeInfo.Render("Running read-only check..."))
	} else if m.PreflightOut != "" {
		pl := strings.Split(strings.TrimRight(m.PreflightOut, "\n"), "\n")
		if len(pl) > 8 {
			pl = append(pl[:7], fmt.Sprintf("... (%d more lines)", len(pl)-7))
		}
		parts = append(parts, m.theme.RenderCard(strings.Join(pl, "\n"), width))
	}
	return strings.Join(parts, "\n\n")
}
