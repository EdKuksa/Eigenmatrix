package control

import (
	"fmt"
	"strings"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/ui"
)

// ---- Tab 8: Updates & Rollback ----

func (m Model) updateUpdatesTab(k string) (Model, tea.Cmd) {
	total := 2 + len(m.Rollbacks)
	switch k {
	case "up", "k":
		if m.UpdatesCursor > 0 {
			m.UpdatesCursor--
		}
	case "down", "j":
		if m.UpdatesCursor < total-1 {
			m.UpdatesCursor++
		}
	case "R":
		m.LoadingNote = "Checking updates & pre-update plan..."
		return m, m.LoadUpdatesBundleCmd()
	case "U":
		m.ConfirmAction = "Run 'eigenmatrix update' (takes coordinated backup and updates components)"
		m.ConfirmArgs = []string{"update"}
		m.ConfirmTTY = true
		return m, nil
	case "enter":
		switch m.UpdatesCursor {
		case 0:
			m.LoadingNote = "Checking updates & pre-update plan..."
			return m, m.LoadUpdatesBundleCmd()
		case 1:
			m.ConfirmAction = "Run 'eigenmatrix update' (takes coordinated backup and updates components)"
			m.ConfirmArgs = []string{"update"}
			m.ConfirmTTY = true
			return m, nil
		default:
			idx := m.UpdatesCursor - 2
			if idx >= 0 && idx < len(m.Rollbacks) {
				gen := m.Rollbacks[idx].Name
				if cli.ValidateRollbackGen(gen) {
					m.ConfirmAction = fmt.Sprintf("Rollback stack to %s ('eigenmatrix rollback --to %s')", gen, gen)
					m.ConfirmArgs = []string{"rollback", "--to", gen}
					m.ConfirmTTY = true
					return m, nil
				}
			}
		}
	}
	return m, nil
}

func (m Model) renderUpdatesTab(width int) string {
	verStr := "1.0.0"
	if m.Version != nil && m.Version.Version != "" {
		verStr = m.Version.Version
	}
	compatBadge := m.theme.BadgeMuted.Render("upgrade-check: not loaded")
	if m.UpgradeCheck != nil {
		if m.UpgradeCheck.Compatible {
			compatBadge = m.theme.BadgeOK.Render("✓ compatible (" + m.UpgradeCheck.Status + ")")
		} else {
			compatBadge = m.theme.BadgeErr.Render("✗ INCOMPATIBLE (" + m.UpgradeCheck.Status + ")")
		}
	}
	parts := []string{
		m.theme.SectionTitle.Render("Updates, Pre-Update Impact & Rollback") + fmt.Sprintf("   v%s  %s", verStr, compatBadge),
	}

	if m.UpdatesErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("Update check: "+m.UpdatesErr))
	}

	// Pre-Update Impact Preview (update --plan --json)
	if m.UpdatePlan != nil {
		up := m.UpdatePlan
		cardInner := maxInt(36, width-6)
		var impact []string
		if !up.WillUpdate {
			impact = append(impact, m.theme.BadgeOK.Render("Pre-Update Impact: 0 updates waiting — no downtime."))
		} else {
			impact = append(impact, m.theme.BadgeWarn.Render(fmt.Sprintf("Pre-Update Impact: %d component update(s) waiting", up.UpdatesCount)))
			if len(up.AffectedServices) > 0 {
				impact = append(impact, "  Recreated: "+ui.Truncate(strings.Join(up.AffectedServices, ", "), cardInner-14))
			}
			if len(up.CoordinatedBackupStops) > 0 {
				impact = append(impact, "  Backup stops: "+ui.Truncate(strings.Join(up.CoordinatedBackupStops, ", "), cardInner-17))
			}
			if up.Downtime.Expected {
				impact = append(impact, "  Downtime: "+m.theme.BadgeWarn.Render("EXPECTED")+" — "+ui.Truncate(cli.SanitizeLine(up.Downtime.Reason), maxInt(20, cardInner-24)))
			}
		}
		parts = append(parts, m.theme.RenderCard(strings.Join(impact, "\n"), width))

		// Component comparison table from UpdatePlan
		var rows []string
		rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("%-13s %-10s %-10s %-15s %s", "COMPONENT", "CURRENT", "TARGET", "ROLLBACK", "STATUS")))
		for i, c := range up.Components {
			if i >= 8 {
				rows = append(rows, m.theme.Muted.Render(fmt.Sprintf("  ... and %d more component(s)", len(up.Components)-8)))
				break
			}
			rb := m.theme.BadgeOK.Render(fmt.Sprintf("%-15s", c.RollbackSafety))
			if c.RollbackSafety != "safe" {
				rb = m.theme.BadgeWarn.Render(fmt.Sprintf("%-15s", c.RollbackSafety))
			}
			st := cli.SanitizeLine(c.Note)
			if c.UpdateAvailable {
				st = m.theme.BadgeWarn.Render(ui.Truncate(st, 18))
			} else {
				st = ui.Truncate(st, 18)
			}
			rows = append(rows, fmt.Sprintf("%-13s %-10s %-10s %s %s",
				ui.Truncate(c.Name, 13),
				ui.Truncate(strVal(c.Current, "-"), 10),
				ui.Truncate(strVal(c.Target, "-"), 10),
				rb, st,
			))
		}
		parts = append(parts, strings.Join(rows, "\n"))
	} else if m.UpdateCheck != nil {
		var rows []string
		rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("%-18s %-14s %-14s %s", "COMPONENT", "CURRENT", "AVAILABLE", "STATUS")))
		for _, c := range m.UpdateCheck.Components {
			st := cli.SanitizeLine(c.Status)
			if c.Update {
				st = m.theme.BadgeWarn.Render(st)
			}
			rows = append(rows, fmt.Sprintf("%-18s %-14s %-14s %s", c.Name, strVal(c.Current, "-"), strVal(c.Available, "-"), st))
		}
		parts = append(parts, strings.Join(rows, "\n"))
	} else {
		parts = append(parts, m.theme.Muted.Render("Press [R] to check updates, upgrade compatibility, and pre-update impact."))
	}

	var acts []string
	base := []string{"Check updates & pre-update plan [R]", "Run Update [U] (TTY: eigenmatrix update)"}
	for i, lbl := range base {
		acts = append(acts, m.renderSelectable(i == m.UpdatesCursor, "[ "+lbl+" ]"))
	}
	for i, rb := range m.Rollbacks {
		when := rb.When
		if when == "" {
			when = "saved"
		}
		lbl := fmt.Sprintf("Rollback to %s (%s)", rb.Name, when)
		acts = append(acts, m.renderSelectable(i+2 == m.UpdatesCursor, "[ "+lbl+" ]"))
	}
	parts = append(parts, strings.Join(acts, "\n"))
	return strings.Join(parts, "\n\n")
}

// ---- Tab 9: Disaster Recovery + Guided Restoration Wizard ----

var backupActions = []struct {
	Key   string
	Label string
	Args  []string
}{
	{Key: "b", Label: "Live Backup (TTY: eigenmatrix backup)", Args: []string{"backup"}},
	{Key: "c", Label: "Coordinated Backup (TTY: backup --coordinated)", Args: []string{"backup", "--coordinated"}},
	{Key: "v", Label: "Verify Latest Backup (TTY: backup verify)", Args: []string{"backup", "verify"}},
	{Key: "d", Label: "Full Restore Drill (TTY: backup verify --drill)", Args: []string{"backup", "verify", "--drill"}},
	{Key: "", Label: "Create age Backup Key (Enter -> TTY: backup-key create)", Args: []string{"backup-key", "create"}},
}

func (m Model) updateRecoveryTab(k string) (Model, tea.Cmd) {
	if m.RestoreWizard {
		return m.updateRestoreWizard(k)
	}

	total := len(backupActions) + len(m.Backups)
	switch k {
	case "up", "k":
		if m.BackupsCursor > 0 {
			m.BackupsCursor--
		}
	case "down", "j":
		if m.BackupsCursor < total-1 {
			m.BackupsCursor++
		}
	case "b":
		return m, func() tea.Msg { return RequestTTYMsg{Title: "Live Backup", Args: []string{"backup"}} }
	case "c":
		return m, func() tea.Msg { return RequestTTYMsg{Title: "Coordinated Backup", Args: []string{"backup", "--coordinated"}} }
	case "v":
		return m, func() tea.Msg { return RequestTTYMsg{Title: "Verify Backup", Args: []string{"backup", "verify"}} }
	case "d":
		return m, func() tea.Msg { return RequestTTYMsg{Title: "Restore Drill", Args: []string{"backup", "verify", "--drill"}} }
	case "w":
		m.RestoreWizard = true
		m.RestoreStep = 0
		m.RestoreArchive = 0
		m.RestoreTarget = cli.BackupArchive{}
		m.RestoreForce = false
		m.RestoreVerifyOut = ""
		m.RestoreVerifyErr = ""
		m.refreshLocalLists()
		return m, nil
	case "R":
		m.refreshLocalLists()
		m.setStatusOK("Backup archive list refreshed")
	case "enter":
		if m.BackupsCursor >= 0 && m.BackupsCursor < len(backupActions) {
			act := backupActions[m.BackupsCursor]
			return m, func() tea.Msg { return RequestTTYMsg{Title: act.Label, Args: act.Args} }
		}
		archIdx := m.BackupsCursor - len(backupActions)
		if archIdx >= 0 && archIdx < len(m.Backups) {
			arch := m.Backups[archIdx]
			if !cli.ValidateSafePath(arch.Path) {
				m.setStatusErr("Refused unsafe archive path")
				return m, nil
			}
			m.RestoreWizard = true
			m.RestoreStep = 1
			m.RestoreArchive = archIdx
			m.RestoreTarget = arch
			m.RestoreForce = false
			m.RestoreVerifyOut = ""
			m.RestoreVerifyErr = ""
			m.LoadingNote = "Inspecting archive via 'backup verify'..."
			return m, m.RunRestoreVerifyCmd(arch.Path)
		}
	}
	return m, nil
}

func (m Model) updateRestoreWizard(k string) (Model, tea.Cmd) {
	switch k {
	case "esc":
		m.RestoreWizard = false
		m.RestoreStep = 0
		m.RestoreForce = false
		return m, nil
	}

	switch m.RestoreStep {
	case 0: // Step 1: Select Archive
		switch k {
		case "up", "k":
			if m.RestoreArchive > 0 {
				m.RestoreArchive--
			}
		case "down", "j":
			if m.RestoreArchive < len(m.Backups)-1 {
				m.RestoreArchive++
			}
		case "enter", "right", "l":
			if m.RestoreArchive < 0 || m.RestoreArchive >= len(m.Backups) {
				m.setStatusWarn("No backup archives found in BACKUP_DIR")
				return m, nil
			}
			arch := m.Backups[m.RestoreArchive]
			if !cli.ValidateSafePath(arch.Path) {
				m.setStatusErr("Refused unsafe archive path")
				return m, nil
			}
			m.RestoreTarget = arch
			m.RestoreStep = 1
			m.RestoreForce = false
			m.RestoreVerifyOut = ""
			m.RestoreVerifyErr = ""
			m.LoadingNote = "Inspecting archive via 'backup verify'..."
			return m, m.RunRestoreVerifyCmd(arch.Path)
		}
	case 1: // Step 2: Inspect Archive & Verification
		switch k {
		case "left", "h":
			m.RestoreStep = 0
		case "R":
			if cli.ValidateSafePath(m.RestoreTarget.Path) {
				m.LoadingNote = "Verifying archive..."
				return m, m.RunRestoreVerifyCmd(m.RestoreTarget.Path)
			}
		case "enter", "right", "l":
			if m.RestoreTarget.Path == "" {
				m.RestoreStep = 0
				return m, nil
			}
			m.RestoreStep = 2
		}
	case 2: // Step 3: Verify Target Paths, Existing Server & Encryption Key Readiness
		switch k {
		case "left", "h":
			m.RestoreStep = 1
		case "f", "F":
			m.RestoreForce = !m.RestoreForce
			return m, nil
		case "enter", "right", "l":
			m.RestoreStep = 3
		}
	case 3: // Step 4: Confirm & TTY Handoff
		switch k {
		case "left", "h":
			m.RestoreStep = 2
		case "y", "Y", "enter":
			arch := m.RestoreTarget
			if !cli.ValidateSafePath(arch.Path) {
				m.setStatusErr("Refused unsafe archive path")
				m.RestoreWizard = false
				m.RestoreStep = 0
				return m, nil
			}
			args := []string{"restore"}
			if m.RestoreForce {
				args = append(args, "--force")
			}
			args = append(args, arch.Path)
			m.RestoreWizard = false
			m.RestoreStep = 0
			m.RestoreForce = false
			return m, func() tea.Msg {
				return RequestTTYMsg{
					Title: "Restore " + cli.SanitizeLine(arch.Name),
					Args:  args,
				}
			}
		}
	}
	return m, nil
}

func (m Model) renderRecoveryTab(width int) string {
	if m.RestoreWizard {
		return m.renderRestoreWizard(width)
	}

	parts := []string{m.theme.SectionTitle.Render("Disaster Recovery & Guided Restoration")}

	var acts []string
	for i, a := range backupActions {
		lbl := a.Label
		if a.Key != "" {
			lbl = fmt.Sprintf("[%s] %s", a.Key, a.Label)
		}
		acts = append(acts, m.renderSelectable(i == m.BackupsCursor, lbl))
	}
	parts = append(parts, strings.Join(acts, "\n"))

	var archRows []string
	archRows = append(archRows, m.theme.Subtitle.Render("Archives in BACKUP_DIR (Enter on archive -> Guided Restoration Wizard)"))
	if m.BackupsErr != "" {
		archRows = append(archRows, m.theme.BadgeErr.Render("  error reading BACKUP_DIR: "+m.BackupsErr))
	} else if len(m.Backups) == 0 {
		archRows = append(archRows, m.theme.Muted.Render("  (no backup archives found)"))
	} else {
		for i, b := range m.Backups {
			if i >= 7 {
				archRows = append(archRows, m.theme.Muted.Render(fmt.Sprintf("  ... and %d more", len(m.Backups)-7)))
				break
			}
			enc := m.theme.BadgeMuted.Render("[plain]")
			if b.Encrypted {
				enc = m.theme.BadgeOK.Render("[age]  ")
			}
			line := fmt.Sprintf("%s %-30s %8s  %s", enc, ui.Truncate(cli.SanitizeLine(b.Name), 30), ui.FormatBytes(b.SizeBytes), b.ModTime.Format("2006-01-02 15:04"))
			archRows = append(archRows, m.renderSelectable(len(backupActions)+i == m.BackupsCursor, line))
		}
	}
	parts = append(parts, m.theme.RenderCard(strings.Join(archRows, "\n"), width))
	parts = append(parts, m.theme.Muted.Render("[w] launch Guided Restoration Wizard  [b] live  [c] coordinated  [v] verify  [d] drill  [R] refresh"))
	return strings.Join(parts, "\n\n")
}

func (m Model) renderRestoreWizard(width int) string {
	stepTitles := []string{"1. Select Archive", "2. Verify Manifest", "3. Target Paths & Key", "4. Launch Restore"}
	var bar []string
	for i, t := range stepTitles {
		if i == m.RestoreStep {
			bar = append(bar, m.theme.TabActive.Render(t))
		} else {
			bar = append(bar, m.theme.TabInactive.Render(t))
		}
	}
	header := m.theme.SectionTitle.Render("Guided Restoration Wizard") + "\n" + strings.Join(bar, " ")

	var body string
	switch m.RestoreStep {
	case 0:
		var rows []string
		if m.BackupsErr != "" {
			rows = append(rows, m.theme.BadgeErr.Render("Error reading BACKUP_DIR: "+m.BackupsErr))
		} else if len(m.Backups) == 0 {
			rows = append(rows, m.theme.BadgeWarn.Render("No .tar.gz or .tar.gz.age archives found in BACKUP_DIR."))
		} else {
			for i, b := range m.Backups {
				enc := "[plain]"
				if b.Encrypted {
					enc = "[age]  "
				}
				rows = append(rows, m.renderSelectable(i == m.RestoreArchive,
					fmt.Sprintf("%s %-32s %8s  %s", enc, ui.Truncate(cli.SanitizeLine(b.Name), 32), ui.FormatBytes(b.SizeBytes), b.ModTime.Format("2006-01-02 15:04"))))
			}
		}
		body = strings.Join(rows, "\n") + "\n\n" + m.theme.Muted.Render("[Enter/→] inspect selected archive  [Esc] exit wizard")

	case 1:
		arch := m.RestoreTarget
		if arch.Path == "" {
			body = m.theme.BadgeWarn.Render("No archive selected. Press [←] to select an archive.")
			break
		}
		encLbl := "unencrypted (.tar.gz)"
		if arch.Encrypted {
			encLbl = "age-encrypted (.tar.gz.age)"
		}
		info := fmt.Sprintf("Archive: %s\nSize:    %s   Modified: %s\nFormat:  %s",
			cli.SanitizeLine(arch.Name), ui.FormatBytes(arch.SizeBytes), arch.ModTime.Format("2006-01-02 15:04 UTC"), encLbl)
		var verBlock string
		if m.RestoreVerifyErr != "" {
			verBlock = m.theme.BadgeErr.Render("Verification issue: "+m.RestoreVerifyErr) + "\n" + m.RestoreVerifyOut
		} else if m.RestoreVerifyOut != "" {
			lines := strings.Split(strings.TrimRight(m.RestoreVerifyOut, "\n"), "\n")
			if len(lines) > 8 {
				lines = lines[:8]
			}
			verBlock = m.theme.BadgeOK.Render("Archive verified:") + "\n" + strings.Join(lines, "\n")
		} else {
			verBlock = m.theme.Muted.Render("Press [R] to run 'eigenmatrix backup verify' on this archive.")
		}
		body = m.theme.RenderCard(info, width) + "\n\n" + m.theme.RenderCard(verBlock, width) + "\n\n" +
			m.theme.Muted.Render("[Enter/→] check target paths & key  [←] back  [R] re-verify  [Esc] cancel")

	case 2:
		arch := m.RestoreTarget
		if arch.Path == "" {
			body = m.theme.BadgeWarn.Render("No archive selected. Press [←] to go back.")
			break
		}
		dataDir := "./data"
		mediaDir := "(inside DATA_DIR)"
		bakId := "(none configured — interactive prompt on TTY)"
		existingServer := false
		if m.state != nil {
			if m.state.DataDir != "" {
				dataDir = m.state.DataDir
			}
			if md := m.state.ConfigValues["MEDIA_DIR"]; md != "" {
				mediaDir = md
			}
			if bi := m.state.ConfigValues["BACKUP_IDENTITY"]; bi != "" {
				bakId = bi
			}
			existingServer = m.state.DataExists || m.state.Initialised
		}
		keyStatus := m.theme.BadgeOK.Render("not required (plaintext archive)")
		if arch.Encrypted {
			if strings.HasPrefix(bakId, "(none") {
				keyStatus = m.theme.BadgeWarn.Render("encrypted — ensure BACKUP_IDENTITY or age key is ready")
			} else {
				keyStatus = m.theme.BadgeOK.Render("BACKUP_IDENTITY=" + cli.SanitizeLine(bakId))
			}
		}
		existStatus := m.theme.BadgeOK.Render("empty / fresh target")
		safetyNote := "Target DATA_DIR has no initialised server yet."
		if existingServer {
			existStatus = m.theme.BadgeWarn.Render("existing server present in DATA_DIR")
			safetyNote = "'eigenmatrix restore' refuses to overwrite an existing server unless --force is enabled (moves old DATA_DIR aside before restoring)."
		}
		forceToggle := m.theme.BadgeMuted.Render("[off]")
		if m.RestoreForce {
			forceToggle = m.theme.BadgeWarn.Render("[ON] (--force)")
		}
		card := fmt.Sprintf(
			"Target DATA_DIR:   %s (%s)\nTarget MEDIA_DIR:  %s\nDecryption Key:    %s\nOverwrite (--force): %s   [press f to toggle]\nSafety Note:       %s",
			cli.SanitizeLine(dataDir), existStatus, cli.SanitizeLine(mediaDir), keyStatus, forceToggle, safetyNote,
		)
		body = m.theme.RenderCard(card, width) + "\n\n" + m.theme.Muted.Render("[f] toggle --force  [Enter/→] proceed to final confirmation  [←] back  [Esc] cancel")

	case 3:
		arch := m.RestoreTarget
		if arch.Path == "" {
			body = m.theme.BadgeWarn.Render("No archive selected. Press [←] to go back.")
			break
		}
		cmdStr := "eigenmatrix restore " + cli.SanitizeLine(arch.Path)
		if m.RestoreForce {
			cmdStr = "eigenmatrix restore --force " + cli.SanitizeLine(arch.Path)
		}
		body = m.theme.RenderPermanentBox(fmt.Sprintf(
			"Ready to Launch Interactive Restore\n\nCommand: %s\n\nThis stops the stack and restores database, configs, secrets, and media via direct TTY handoff.\n\nPress [y / Enter] to launch on TTY, [←] to go back, or [Esc] to cancel.",
			cmdStr,
		), width)
	}

	return header + "\n\n" + body
}

// ---- Tab 0: Troubleshooting (Network & TLS | Doctor Checks | Logs & Secrets) ----

func (m Model) openSecretsEnablePrompt() (Model, tea.Cmd) {
	m.PromptMode = promptSecretsEnable
	m.PromptToggle = false
	m.PromptErr = ""
	hasConfiguredKey := m.state != nil &&
		(m.state.ConfigValues["SECRETS_IDENTITY"] != "" || m.state.ConfigValues["SECRETS_IDENTITY_COMMAND"] != "")
	if hasConfiguredKey {
		m.PromptInput.Placeholder = "(leave empty to use SECRETS_IDENTITY, or enter --save path)"
		m.PromptInput.SetValue("")
	} else {
		m.PromptInput.Placeholder = "/root/eigenmatrix-secrets-key.txt"
		m.PromptInput.SetValue("/root/eigenmatrix-secrets-key.txt")
		m.PromptInput.CursorEnd()
	}
	m.PromptInput.Focus()
	return m, textinput.Blink
}

func (m Model) updateTroubleshootTab(k string) (Model, tea.Cmd) {
	// Sub-view switching: left/right on sub 0 and 1, or 'v' everywhere.
	switch k {
	case "v":
		m.DebugSub = (m.DebugSub + 1) % 3
		return m.onDebugSubEntered()
	case "left", "h":
		if m.DebugSub == 2 && m.SecretsPane == 1 {
			m.SecretsPane = 0
			return m, nil
		}
		m.DebugSub = (m.DebugSub + 2) % 3
		return m.onDebugSubEntered()
	case "right", "l":
		if m.DebugSub == 2 && m.SecretsPane == 0 {
			m.SecretsPane = 1
			return m, nil
		}
		m.DebugSub = (m.DebugSub + 1) % 3
		return m.onDebugSubEntered()
	}

	switch m.DebugSub {
	case 0: // Network, Federation & TLS Certificates
		if k == "R" {
			m.LoadingNote = "Running troubleshoot --json..."
			return m, m.LoadTroubleshootCmd()
		}
		return m, nil

	case 1: // Doctor Checks
		checks := m.filteredDoctorChecks()
		switch k {
		case "up", "k":
			if m.DoctorCursor > 0 {
				m.DoctorCursor--
			}
		case "down", "j":
			if m.DoctorCursor < len(checks)-1 {
				m.DoctorCursor++
			}
		case "a":
			m.DoctorFilter = "all"
			m.DoctorCursor = 0
		case "f", "F":
			m.DoctorFilter = "fail"
			m.DoctorCursor = 0
		case "w":
			m.DoctorFilter = "hint"
			m.DoctorCursor = 0
		case "o":
			m.DoctorFilter = "ok"
			m.DoctorCursor = 0
		case "s":
			m.DoctorFilter = "skip"
			m.DoctorCursor = 0
		case "R":
			m.LoadingNote = "Re-running doctor..."
			return m, m.LoadDoctorCmd()
		}
		return m, nil

	case 2: // Logs & Secrets
		svcs := m.logServices()
		switch k {
		case "e":
			return m.openSecretsEnablePrompt()
		case "R":
			m.LoadingNote = "Refreshing secrets status..."
			return m, m.LoadSecretsCmd()
		case "up", "k":
			if m.SecretsPane == 0 && m.LogsCursor > 0 {
				m.LogsCursor--
			} else if m.SecretsPane == 1 && m.RenewCursor > 0 {
				m.RenewCursor--
			}
		case "down", "j":
			if m.SecretsPane == 0 && m.LogsCursor < len(svcs)-1 {
				m.LogsCursor++
			} else if m.SecretsPane == 1 && m.RenewCursor < len(m.RenewItems)-1 {
				m.RenewCursor++
			}
		case "enter":
			if m.SecretsPane == 0 {
				if m.LogsCursor >= 0 && m.LogsCursor < len(svcs) {
					svc := svcs[m.LogsCursor]
					if svc != "all" && !cli.ValidateServiceName(svc) {
						return m, nil
					}
					args := []string{"logs"}
					if svc != "all" {
						args = append(args, svc)
					}
					return m, func() tea.Msg { return RequestTTYMsg{Title: "Logs: " + svc, Args: args} }
				}
			} else if m.RenewCursor >= 0 && m.RenewCursor < len(m.RenewItems) {
				target := strings.Fields(m.RenewItems[m.RenewCursor])[0]
				if renewTargetRe.MatchString(target) {
					m.ConfirmAction = fmt.Sprintf("Renew secret '%s' ('eigenmatrix secrets renew %s')", target, target)
					m.ConfirmArgs = []string{"secrets", "renew", target}
					m.ConfirmTTY = false
					return m, nil
				}
			}
		}
		return m, nil
	}
	return m, nil
}

func (m Model) onDebugSubEntered() (Model, tea.Cmd) {
	if m.client == nil {
		return m, nil
	}
	switch m.DebugSub {
	case 0:
		if m.Troubleshoot == nil {
			m.LoadingNote = "Running troubleshoot --json..."
			return m, m.LoadTroubleshootCmd()
		}
	case 1:
		if m.Doctor == nil {
			m.LoadingNote = "Running doctor --json..."
			return m, m.LoadDoctorCmd()
		}
	case 2:
		if m.SecretsOut == "" {
			m.LoadingNote = "Loading secrets status..."
			return m, m.LoadSecretsCmd()
		}
	}
	return m, nil
}

func (m Model) renderTroubleshootTab(width int) string {
	subNames := []string{"Network & TLS", "Doctor Checks", "Logs & Secrets"}
	var subTabs []string
	for i, name := range subNames {
		if i == m.DebugSub {
			subTabs = append(subTabs, m.theme.TabActive.Render(name))
		} else {
			subTabs = append(subTabs, m.theme.TabInactive.Render(name))
		}
	}
	header := m.theme.SectionTitle.Render("Debug") + "  " + strings.Join(subTabs, " ") + "  " + m.theme.Muted.Render("[←/→]")

	switch m.DebugSub {
	case 0:
		return header + "\n\n" + m.renderTroubleshootNetTLS(width)
	case 1:
		return header + "\n\n" + m.renderDoctor(width)
	default:
		return header + "\n\n" + m.renderSecretsLogs(width)
	}
}

func (m Model) renderTroubleshootNetTLS(width int) string {
	if m.TroubErr != "" {
		return m.theme.BadgeErr.Render("troubleshoot error: "+m.TroubErr) + "\n\n" + m.theme.Muted.Render("[R] retry")
	}
	if m.Troubleshoot == nil {
		return m.theme.Muted.Render("Press [R] to run 'eigenmatrix troubleshoot --json' (DNS, Federation, TLS certificates, container errors).")
	}
	tr := m.Troubleshoot
	var parts []string

	// DNS + Federation summary
	var dnsLines []string
	dnsLines = append(dnsLines, m.theme.Subtitle.Render("DNS & Federation Probes"))
	fed := tr.Federation
	if !fed.Enabled {
		dnsLines = append(dnsLines, "  Federation: "+m.theme.BadgeMuted.Render("disabled"))
	} else {
		okBadge := func(ok bool, lbl string) string {
			if ok {
				return m.theme.BadgeOK.Render("✓ " + lbl)
			}
			return m.theme.BadgeErr.Render("✗ " + lbl)
		}
		dnsLines = append(dnsLines, fmt.Sprintf("  Federation: %s  %s  %s",
			okBadge(fed.WellKnownOK, ".well-known"), okBadge(fed.VersionOK, "version"), okBadge(fed.KeysOK, "keys")))
	}
	for i, d := range tr.DNS {
		if i >= 5 {
			dnsLines = append(dnsLines, m.theme.Muted.Render(fmt.Sprintf("  ... +%d more DNS host(s)", len(tr.DNS)-5)))
			break
		}
		st := m.theme.BadgeOK.Render("OK  ")
		addrs := strings.Join(d.Addresses, ", ")
		if !d.Resolved {
			st = m.theme.BadgeErr.Render("FAIL")
			addrs = "unresolved"
		}
		dnsLines = append(dnsLines, fmt.Sprintf("  %s %-12s %-26s %s", st, ui.Truncate(d.Role, 12), ui.Truncate(cli.SanitizeLine(d.Host), 26), ui.Truncate(cli.SanitizeLine(addrs), 24)))
	}
	parts = append(parts, m.theme.RenderCard(strings.Join(dnsLines, "\n"), width))

	// TLS Certificate Validation table
	var certLines []string
	certLines = append(certLines, m.theme.Subtitle.Render(fmt.Sprintf("%-21s %-5s %-15s %-5s %s", "TLS HOST", "VALID", "ISSUER", "DAYS", "EXPIRES / ERROR")))
	if len(tr.Certificates) == 0 {
		certLines = append(certLines, m.theme.Muted.Render("  (no TLS certificates probed)"))
	} else {
		detailMax := maxInt(16, width-52)
		for i, c := range tr.Certificates {
			if i >= 6 {
				certLines = append(certLines, m.theme.Muted.Render(fmt.Sprintf("  ... +%d more cert(s)", len(tr.Certificates)-6)))
				break
			}
			st := m.theme.BadgeOK.Render("OK   ")
			if !c.OK {
				st = m.theme.BadgeErr.Render("FAIL ")
			}
			daysRaw := "-"
			if c.DaysRemaining != nil {
				daysRaw = fmt.Sprintf("%dd", *c.DaysRemaining)
			}
			daysCol := fmt.Sprintf("%-5s", daysRaw)
			if c.DaysRemaining != nil {
				if *c.DaysRemaining <= 14 {
					daysCol = m.theme.BadgeErr.Render(daysCol)
				} else if *c.DaysRemaining <= 30 {
					daysCol = m.theme.BadgeWarn.Render(daysCol)
				}
			}
			detail := ui.Truncate(strVal(c.NotAfter, "-"), detailMax)
			if c.Error != nil && *c.Error != "" {
				detail = m.theme.BadgeErr.Render(ui.Truncate(cli.SanitizeLine(*c.Error), detailMax))
			}
			certLines = append(certLines, fmt.Sprintf("%-21s %s %-15s %s %s",
				ui.Truncate(cli.SanitizeLine(c.Host), 21), st,
				ui.Truncate(strVal(c.Issuer, "-"), 15), daysCol, detail))
		}
	}
	parts = append(parts, strings.Join(certLines, "\n"))

	// Recent sanitized container errors
	var errLines []string
	for _, g := range tr.RecentErrors {
		for _, l := range g.Lines {
			if len(errLines) >= 4 {
				break
			}
			errLines = append(errLines, fmt.Sprintf("  [%s] %s", cli.SanitizeLine(g.Service), ui.Truncate(cli.SanitizeLine(l), maxInt(28, width-24))))
		}
	}
	if len(errLines) > 0 {
		parts = append(parts, m.theme.RenderCard(m.theme.BadgeWarn.Render("Recent Container Errors")+"\n"+strings.Join(errLines, "\n"), width))
	}

	parts = append(parts, m.theme.Muted.Render("[R] re-run troubleshoot  [←/→ / v] switch to Doctor or Logs & Secrets"))
	return strings.Join(parts, "\n\n")
}

func (m Model) filteredDoctorChecks() []cli.DoctorCheck {
	if m.Doctor == nil {
		return nil
	}
	if m.DoctorFilter == "" || m.DoctorFilter == "all" {
		return m.Doctor.Checks
	}
	var out []cli.DoctorCheck
	for _, c := range m.Doctor.Checks {
		if c.State == m.DoctorFilter {
			out = append(out, c)
		}
	}
	return out
}

func (m Model) renderDoctor(width int) string {
	if m.DoctorErr != "" {
		return m.theme.BadgeErr.Render(m.DoctorErr)
	}
	if m.Doctor == nil {
		return m.theme.Muted.Render("Press [R] to run 'eigenmatrix doctor --json'.")
	}
	c := m.Doctor.Counts
	bar := fmt.Sprintf("Filter [%s]:  %s  %s  %s  %s  %s",
		m.DoctorFilter,
		m.theme.BadgeErr.Render(fmt.Sprintf("FAIL:%d", c.Fail)),
		m.theme.BadgeWarn.Render(fmt.Sprintf("hint:%d", c.Hint)),
		m.theme.BadgeOK.Render(fmt.Sprintf("ok:%d", c.OK)),
		m.theme.BadgeInfo.Render(fmt.Sprintf("note:%d", c.Note)),
		m.theme.BadgeMuted.Render(fmt.Sprintf("skip:%d", c.Skip)),
	)
	checks := m.filteredDoctorChecks()
	var rows []string
	start, end := windowSlice(m.DoctorCursor, len(checks), 12)
	for i := start; i < end; i++ {
		ck := checks[i]
		var tag string
		switch ck.State {
		case "fail":
			tag = m.theme.BadgeErr.Render("FAIL")
		case "hint":
			tag = m.theme.BadgeWarn.Render("hint")
		case "ok":
			tag = m.theme.BadgeOK.Render(" ok ")
		case "skip":
			tag = m.theme.BadgeMuted.Render("skip")
		default:
			tag = m.theme.BadgeInfo.Render("note")
		}
		line := fmt.Sprintf("%s %-13s %s", tag, ui.Truncate(ck.Section, 13), ui.Truncate(cli.SanitizeLine(ck.Message), maxInt(20, width-28)))
		rows = append(rows, m.renderSelectable(i == m.DoctorCursor, line))
	}
	if len(rows) == 0 {
		rows = append(rows, m.theme.Muted.Render("  (no checks match filter '"+m.DoctorFilter+"')"))
	}
	hint := m.theme.Muted.Render("[a] all  [f] FAIL  [w] hint/warn  [o] ok  [s] skip  [R] re-run  [v] switch view")
	return strings.Join([]string{bar, strings.Join(rows, "\n"), hint}, "\n\n")
}

func (m Model) logServices() []string {
	svcs := []string{"all"}
	if m.Status != nil && len(m.Status.Services) > 0 {
		for _, s := range m.Status.Services {
			svcs = append(svcs, s.Name)
		}
		return svcs
	}
	return append(svcs, "synapse", "postgres", "element", "edge", "wellknown")
}

func (m Model) renderSecretsLogs(width int) string {
	var parts []string
	if m.SecretsErr != "" {
		parts = append(parts, m.theme.BadgeErr.Render("secrets: "+m.SecretsErr))
	}
	if m.SecretsOut != "" {
		lines := strings.Split(strings.TrimRight(m.SecretsOut, "\n"), "\n")
		maxLines := 6
		if m.SecretsErr != "" {
			maxLines = 8
		}
		if len(lines) > maxLines {
			lines = append(lines[:maxLines], fmt.Sprintf("... (%d more lines)", len(lines)-maxLines))
		}
		parts = append(parts, m.theme.RenderCard(strings.Join(lines, "\n"), width))
	}

	svcs := m.logServices()
	var logRows []string
	lTitle := "Service Log Picker (Enter: eigenmatrix logs <svc>)"
	if m.SecretsPane == 0 {
		lTitle = m.theme.SectionTitle.Render("▸ " + lTitle)
	} else {
		lTitle = m.theme.Muted.Render("  " + lTitle)
	}
	logRows = append(logRows, lTitle)
	start, end := windowSlice(m.LogsCursor, len(svcs), 6)
	for i := start; i < end; i++ {
		s := svcs[i]
		lbl := "logs " + s
		if s == "all" {
			lbl = "logs (all services)"
		}
		logRows = append(logRows, m.renderSelectable(m.SecretsPane == 0 && i == m.LogsCursor, lbl))
	}

	var rnRows []string
	rTitle := "Secrets Renew Targets (secrets renew --list)"
	if m.SecretsPane == 1 {
		rTitle = m.theme.SectionTitle.Render("▸ " + rTitle)
	} else {
		rTitle = m.theme.Muted.Render("  " + rTitle)
	}
	rnRows = append(rnRows, rTitle)
	if len(m.RenewItems) == 0 {
		rnRows = append(rnRows, m.theme.Muted.Render("  (no targets loaded; press [R])"))
	} else {
		for i, item := range m.RenewItems {
			rnRows = append(rnRows, m.renderSelectable(m.SecretsPane == 1 && i == m.RenewCursor, ui.Truncate(cli.SanitizeLine(item), 44)))
		}
	}

	parts = append(parts, strings.Join(logRows, "\n"), strings.Join(rnRows, "\n"))
	parts = append(parts, m.theme.Muted.Render("[←/→] pane/view  [Enter] follow logs / renew  [e] secrets enable (TTY)  [R] refresh"))
	return strings.Join(parts, "\n\n")
}
