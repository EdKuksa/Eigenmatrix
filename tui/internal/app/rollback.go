package app

import (
	"fmt"
	"strings"

	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/ui"
)

func (m Model) configFilePaths() (string, string) {
	cfgPath := "config.env"
	intPath := "integrations.env"
	if m.State != nil {
		if m.State.ConfigFile != "" {
			cfgPath = m.State.ConfigFile
		}
		if m.State.IntegrationsFile != "" {
			intPath = m.State.IntegrationsFile
		}
	}
	return cfgPath, intPath
}

func (m Model) secretKeysMap() map[string]bool {
	out := map[string]bool{}
	if m.Schema != nil {
		for _, s := range m.Schema.Settings {
			if s.Kind == "secret" || s.Use == "secret" || s.File == "-" {
				out[s.Name] = true
			}
		}
	}
	return out
}

func (m *Model) openRollbackModal(failBanner string, onlyIfChanged bool) bool {
	cfgPath, intPath := m.configFilePaths()
	snaps, err := cli.ListConfigSnapshots(cfgPath)
	if err != nil {
		if !onlyIfChanged {
			m.Control.SetStatusErr("Could not read .config-backups: " + cli.SanitizeLine(err.Error()))
		}
		return false
	}
	if len(snaps) == 0 {
		if !onlyIfChanged {
			m.Control.SetStatusWarn("No config snapshots yet — saved automatically before each TUI config change")
		}
		return false
	}

	diff, hasChanges, derr := cli.DiffConfigSnapshot(cfgPath, intPath, snaps[0], m.secretKeysMap())
	if derr != nil {
		if !onlyIfChanged {
			m.Control.SetStatusErr("Could not diff config snapshot: " + cli.SanitizeLine(derr.Error()))
		}
		return false
	}
	if onlyIfChanged && !hasChanges {
		return false
	}

	m.ShowRollback = true
	m.RollbackTitle = failBanner
	m.RollbackSnaps = snaps
	m.RollbackCursor = 0
	m.RollbackDiff = diff
	m.RollbackDiffHasChanges = hasChanges
	m.RollbackScroll = 0
	m.RollbackErr = ""
	return true
}

func (m *Model) refreshRollbackDiff() {
	if m.RollbackCursor < 0 || m.RollbackCursor >= len(m.RollbackSnaps) {
		m.RollbackDiff = ""
		m.RollbackDiffHasChanges = false
		return
	}
	cfgPath, intPath := m.configFilePaths()
	diff, hasChanges, err := cli.DiffConfigSnapshot(cfgPath, intPath, m.RollbackSnaps[m.RollbackCursor], m.secretKeysMap())
	if err != nil {
		m.RollbackErr = cli.SanitizeLine(err.Error())
		m.RollbackDiff = ""
		m.RollbackDiffHasChanges = false
		return
	}
	m.RollbackErr = ""
	m.RollbackDiff = diff
	m.RollbackDiffHasChanges = hasChanges
	m.RollbackScroll = 0
}

func (m Model) updateRollbackModal(k string) (Model, tea.Cmd) {
	switch k {
	case "esc", "q":
		failTitle := m.RollbackTitle
		m.ShowRollback = false
		m.RollbackTitle = ""
		m.RollbackErr = ""
		if failTitle != "" {
			errBanner := failTitle + " — press [L] for CLI activity or Tab 2 [z] to roll back"
			if m.Mode == ModeSetup {
				m.Setup.ErrorMsg = errBanner
			} else {
				m.Control.SetStatusErr(errBanner)
			}
		}
		return m, nil

	case "up":
		if m.RollbackCursor > 0 {
			m.RollbackCursor--
			m.refreshRollbackDiff()
		}
		return m, nil

	case "down":
		if m.RollbackCursor < len(m.RollbackSnaps)-1 {
			m.RollbackCursor++
			m.refreshRollbackDiff()
		}
		return m, nil

	case "k", "pgup":
		step := 1
		if k == "pgup" {
			step = 8
		}
		m.RollbackScroll -= step
		if m.RollbackScroll < 0 {
			m.RollbackScroll = 0
		}
		return m, nil

	case "j", "pgdown":
		step := 1
		if k == "pgdown" {
			step = 8
		}
		m.RollbackScroll += step
		return m, nil

	case "z", "enter", "u":
		if m.RollbackCursor < 0 || m.RollbackCursor >= len(m.RollbackSnaps) {
			return m, nil
		}
		snap := m.RollbackSnaps[m.RollbackCursor]
		cfgPath, intPath := m.configFilePaths()
		if err := cli.RestoreConfigSnapshot(cfgPath, intPath, snap); err != nil {
			m.RollbackErr = "Rollback failed: " + cli.SanitizeLine(err.Error())
			return m, nil
		}
		m.ShowRollback = false
		m.RollbackTitle = ""
		m.RollbackErr = ""

		note := fmt.Sprintf("Rolled back config to %s (%s)", snap.Timestamp.Local().Format("2006-01-02 15:04:05"), snap.Reason)
		if m.Mode == ModeSetup {
			m.Setup.StatusMsg = note
			m.Setup.ErrorMsg = ""
		} else {
			m.Control.SetStatusOK(note)
		}

		if k == "u" && m.client != nil {
			firstUp := m.State == nil || !m.State.Initialised
			return m, m.execTTYCmd("Apply Restored Config (eigenmatrix up)", []string{"up"}, firstUp)
		}
		return m, m.refreshStateCmd()
	}
	return m, nil
}

func (m Model) renderRollbackModal(w, h int) string {
	innerW := w - 4
	if innerW < 30 {
		innerW = 30
	}

	var parts []string
	title := m.theme.SectionTitle.Render("Config Rollback (.config-backups)")
	if m.RollbackTitle != "" {
		parts = append(parts, title+"  "+m.theme.BadgeErr.Render(ui.Truncate(m.RollbackTitle, maxInt(16, innerW-36))))
	} else {
		parts = append(parts, title+"  "+m.theme.BadgeInfo.Render(fmt.Sprintf("%d snapshot(s)", len(m.RollbackSnaps))))
	}

	if m.RollbackErr != "" {
		parts = append(parts, m.theme.BadgeErr.Render(ui.Truncate(m.RollbackErr, innerW)))
	}

	// Snapshot list (up to 4 visible rows)
	maxList := 4
	if len(m.RollbackSnaps) < maxList {
		maxList = len(m.RollbackSnaps)
	}
	start := 0
	if len(m.RollbackSnaps) > maxList {
		start = m.RollbackCursor - maxList/2
		if start < 0 {
			start = 0
		}
		if start+maxList > len(m.RollbackSnaps) {
			start = len(m.RollbackSnaps) - maxList
		}
	}
	end := start + maxList
	if end > len(m.RollbackSnaps) {
		end = len(m.RollbackSnaps)
	}

	var snapRows []string
	snapRows = append(snapRows, m.theme.Subtitle.Render("Select pre-change snapshot to restore:"))
	for i := start; i < end; i++ {
		s := m.RollbackSnaps[i]
		files := ""
		if s.HasConfig && s.HasIntegrations {
			files = "config+integrations"
		} else if s.HasConfig {
			files = "config.env"
		} else if s.HasIntegrations {
			files = "integrations.env"
		}
		row := fmt.Sprintf("%-19s  %-22s  [%s]",
			s.Timestamp.Local().Format("2006-01-02 15:04:05"),
			ui.Truncate(s.Reason, 22),
			files,
		)
		row = ui.Truncate(row, innerW-2)
		if i == m.RollbackCursor {
			snapRows = append(snapRows, m.theme.SelectedRow.Render("▸ "+row))
		} else {
			snapRows = append(snapRows, "  "+row)
		}
	}
	parts = append(parts, strings.Join(snapRows, "\n"))

	// Redacted diff preview card
	diffLines := strings.Split(strings.TrimRight(m.RollbackDiff, "\n"), "\n")
	maxDiffH := h - len(snapRows) - 13
	if maxDiffH < 4 {
		maxDiffH = 4
	}
	scroll := m.RollbackScroll
	if maxOff := len(diffLines) - maxDiffH; maxOff < 0 {
		scroll = 0
	} else if scroll > maxOff {
		scroll = maxOff
	}
	dEnd := scroll + maxDiffH
	if dEnd > len(diffLines) {
		dEnd = len(diffLines)
	}
	var styledDiff []string
	for _, dl := range diffLines[scroll:dEnd] {
		switch {
		case strings.HasPrefix(dl, "+ "):
			styledDiff = append(styledDiff, m.theme.BadgeOK.Render(dl))
		case strings.HasPrefix(dl, "- "):
			styledDiff = append(styledDiff, m.theme.BadgeErr.Render(dl))
		case strings.HasPrefix(dl, "--- "), strings.HasPrefix(dl, "+++ "):
			styledDiff = append(styledDiff, m.theme.Subtitle.Render(dl))
		default:
			styledDiff = append(styledDiff, m.theme.Muted.Render(dl))
		}
	}
	diffTitle := m.theme.Subtitle.Render("Rollback diff (redacted — what will be restored):")
	if len(diffLines) > maxDiffH {
		diffTitle += "  " + m.theme.Muted.Render(fmt.Sprintf("[%d-%d / %d]", scroll+1, dEnd, len(diffLines)))
	}
	parts = append(parts, diffTitle+"\n"+m.theme.RenderCard(strings.Join(styledDiff, "\n"), innerW-2))

	actions := m.theme.KeyHint.Render("[z]") + " Rollback config   " +
		m.theme.KeyHint.Render("[u]") + " Rollback & Apply (up)   " +
		m.theme.Muted.Render("[↑/↓] snapshot  [j/k] scroll  [Esc] keep current")
	parts = append(parts, ui.Truncate(actions, innerW))

	return m.theme.MainPane.Width(w - 2).Height(h - 2).Render(strings.Join(parts, "\n\n"))
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}
