package app

import (
	"context"
	"fmt"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/guides"
	"eigenmatrix/tui/internal/screens/control"
	"eigenmatrix/tui/internal/screens/setup"
	"eigenmatrix/tui/internal/ui"
)

type Mode int

const (
	ModeLoading Mode = iota
	ModeSetup
	ModeControl
)

// ActivityPingMsg notifies the root Bubble Tea model that a CLI invocation
// started or completed so the header spinner and live CLI Activity panel
// refresh immediately.
type ActivityPingMsg struct{}

type activityTickMsg struct{}

type bootstrapLoadedMsg struct {
	Schema *cli.SettingsSchema
	State  *cli.ConfigState
	Err    error
}

// stateRefreshedMsg updates ConfigState in place without clobbering unsaved
// wizard edits or resetting the active Control Center tab.
type stateRefreshedMsg struct {
	State *cli.ConfigState
	Err   error
}

type ttyDoneMsg struct {
	Title       string
	Args        []string
	FirstUp     bool
	ExitCode    int
	PausedOnTTY bool
	Err         error
}

type cmdDoneMsg struct {
	Title  string
	Args   []string
	Output cli.CmdOutput
	Err    error
}

var (
	spinnerFramesColor = []string{"⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"}
	spinnerFramesASCII = []string{"-", "\\", "|", "/"}
)

// Model is the root Bubble Tea application coordinating Guided Setup,
// Server Control Center, Details & Implications drawer, CLI Activity mode,
// and CLI execution.
type Model struct {
	client   cli.Client
	activity *cli.ActivityLog
	version  string
	theme    ui.Theme

	Width  int
	Height int

	Mode       Mode
	Schema     *cli.SettingsSchema
	State      *cli.ConfigState
	LoadErr    string
	ShowDrawer bool

	// Verbose / CLI Activity visibility controls
	Verbose               bool
	ShowActivityInspector bool
	ActivityCursor        int
	spinnerFrame          int
	tickRunning           bool

	Setup   setup.Model
	Control control.Model

	// Command runner modal overlay (non-TTY commands + non-paused TTY fallback)
	RunningTitle string
	RunArgs      []string
	RunningNow   bool
	RunStartedAt time.Time
	RunOutput    string
	RunErr       string
	RunScroll    int

	// Config rollback snapshot browser / post-up-failure recovery modal
	ShowRollback           bool
	RollbackTitle          string
	RollbackSnaps          []cli.ConfigSnapshot
	RollbackCursor         int
	RollbackDiff           string
	RollbackDiffHasChanges bool
	RollbackScroll         int
	RollbackErr            string
}

// New creates the root TUI model.
func New(client cli.Client, version string) Model {
	if version == "" {
		version = "1.0.0"
	}
	var act *cli.ActivityLog
	if ap, ok := client.(cli.ActivityProvider); ok && ap != nil {
		act = ap.Activity()
	}
	if act == nil {
		act = cli.NewActivityLog(0)
	}
	return Model{
		client:   client,
		activity: act,
		version:  version,
		theme:    ui.NewTheme(),
		Width:    120,
		Height:   34,
		Mode:     ModeLoading,
	}
}

// NewWithState constructs a ready-to-render Model directly from preloaded schema/state (used by tests and --demo-render).
func NewWithState(client cli.Client, version string, schema *cli.SettingsSchema, state *cli.ConfigState) Model {
	m := New(client, version)
	m.applyBootstrap(schema, state)
	return m
}

// Activity returns the CLI activity log bound to this model.
func (m Model) Activity() *cli.ActivityLog {
	return m.activity
}

func (m *Model) applyBootstrap(schema *cli.SettingsSchema, state *cli.ConfigState) {
	m.Schema = schema
	m.State = state
	m.Setup = setup.New(m.client, schema, state, m.theme)
	m.Control = control.New(m.client, schema, state, m.theme)
	if state != nil && state.ConfigExists {
		m.Mode = ModeControl
	} else {
		m.Setup.StartFreshChooser()
		m.Mode = ModeSetup
	}
}

func (m Model) Init() tea.Cmd {
	if m.Mode != ModeLoading {
		if m.Mode == ModeControl && m.client != nil {
			return m.Control.RefreshAllCmd()
		}
		return nil
	}
	return m.bootstrapCmd()
}

func (m Model) hasActiveCLI() bool {
	return m.RunningNow || (m.activity != nil && m.activity.ActiveCount() > 0)
}

func (m *Model) ensureActivityTick() tea.Cmd {
	if m.tickRunning || !m.hasActiveCLI() {
		return nil
	}
	m.tickRunning = true
	return tea.Tick(150*time.Millisecond, func(time.Time) tea.Msg {
		return activityTickMsg{}
	})
}

func (m Model) bootstrapCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return bootstrapLoadedMsg{Err: fmt.Errorf("no CLI runner configured")}
		}
		ctx := context.Background()
		schema, err := c.SettingsSchema(ctx)
		if err != nil {
			return bootstrapLoadedMsg{Err: err}
		}
		state, err := c.ConfigState(ctx)
		if err != nil {
			return bootstrapLoadedMsg{Schema: schema, Err: err}
		}
		return bootstrapLoadedMsg{Schema: schema, State: state}
	}
}

func (m Model) refreshStateCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return stateRefreshedMsg{}
		}
		state, err := c.ConfigState(context.Background())
		return stateRefreshedMsg{State: state, Err: err}
	}
}

func (m Model) runCommandCmd(title string, args []string) tea.Cmd {
	c := m.client
	argsCopy := append([]string(nil), args...)
	cfgPath, intPath := m.configFilePaths()
	return func() tea.Msg {
		if c == nil {
			return cmdDoneMsg{Title: title, Args: argsCopy, Err: fmt.Errorf("no CLI runner configured")}
		}
		// Snapshot config.env / integrations.env before mutating CLI config commands
		// (e.g. 'topology set', 'client enable/disable') so rollback covers them too.
		var snap cli.ConfigSnapshot
		var snapCreated bool
		if cmdNeedsApply(argsCopy, "") {
			snap, snapCreated, _ = cli.SaveConfigSnapshot(cfgPath, intPath, title)
		}
		out, err := c.RunText(context.Background(), argsCopy...)
		if err != nil && snapCreated {
			cli.DeleteConfigSnapshot(snap)
		}
		return cmdDoneMsg{Title: title, Args: argsCopy, Output: out, Err: err}
	}
}

func (m Model) execTTYCmd(title string, args []string, firstUp bool) tea.Cmd {
	if m.client == nil {
		return nil
	}
	argsCopy := append([]string(nil), args...)
	cmd := m.client.InteractiveCmd(argsCopy...)
	wrapped := newTTYExecCommand(cmd, title, argsCopy, m.Verbose, m.activity)
	return tea.Exec(wrapped, func(err error) tea.Msg {
		return ttyDoneMsg{
			Title:       title,
			Args:        argsCopy,
			FirstUp:     firstUp,
			ExitCode:    wrapped.exitCode,
			PausedOnTTY: wrapped.pausePrompted,
			Err:         err,
		}
	})
}

func (m Model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.Width = msg.Width
		m.Height = msg.Height
		if m.Width >= ui.WideLayoutThreshold {
			m.ShowDrawer = false
		}
		return m, nil

	case ActivityPingMsg:
		return m, m.ensureActivityTick()

	case activityTickMsg:
		m.tickRunning = false
		if m.hasActiveCLI() {
			m.spinnerFrame++
			return m, m.ensureActivityTick()
		}
		return m, nil

	case bootstrapLoadedMsg:
		if msg.Err != nil {
			m.LoadErr = msg.Err.Error()
			return m, nil
		}
		m.LoadErr = ""
		m.applyBootstrap(msg.Schema, msg.State)
		if m.Mode == ModeControl {
			return m, m.Control.RefreshAllCmd()
		}
		return m, nil

	case stateRefreshedMsg:
		if msg.Err != nil {
			errTxt := "State refresh failed: " + cli.SanitizeLine(msg.Err.Error())
			if m.Mode == ModeSetup {
				m.Setup.ErrorMsg = errTxt
			} else {
				m.Control.SetStatusErr(errTxt)
			}
			return m, nil
		}
		if msg.State != nil {
			m.State = msg.State
			m.Setup.RefreshState(msg.State)
			m.Control.UpdateState(msg.State)
		}
		if m.Mode == ModeControl && m.client != nil {
			return m, m.Control.RefreshAllCmd()
		}
		return m, nil

	case ttyDoneMsg:
		// Always clear any previous command overlay state so stale RunOutput
		// from an earlier RequestRunCmdMsg never bleeds into a TTY error view.
		m.RunningTitle = ""
		m.RunArgs = nil
		m.RunningNow = false
		m.RunOutput = ""
		m.RunErr = ""
		m.RunScroll = 0

		if msg.Err != nil {
			code := msg.ExitCode
			if code <= 0 {
				code = 1
			}
			// If 'eigenmatrix up' failed and we have a pre-change config snapshot
			// that differs from current on-disk config, offer instant 1-key rollback!
			if len(msg.Args) > 0 && msg.Args[0] == "up" {
				failBanner := fmt.Sprintf("%s failed (exit %d)", msg.Title, code)
				if m.openRollbackModal(failBanner, true) {
					return m, m.refreshStateCmd()
				}
			}
			if msg.PausedOnTTY {
				// User already reviewed the real-terminal output and pressed Enter.
				errBanner := fmt.Sprintf("%s failed (exit %d) — press [L] for CLI activity", msg.Title, code)
				if m.Mode == ModeSetup {
					m.Setup.ErrorMsg = errBanner
				} else {
					m.Control.SetStatusErr(errBanner)
				}
				return m, m.refreshStateCmd()
			}
			// Non-TTY / spawn error fallback: open overlay with clean empty output.
			m.RunErr = fmt.Sprintf("%s exited with error: %v", msg.Title, msg.Err)
			m.RunningTitle = msg.Title
			m.RunArgs = append([]string(nil), msg.Args...)
			return m, m.refreshStateCmd()
		}
		if msg.FirstUp {
			m.Mode = ModeControl
			blink := m.Control.OpenFirstAdminPrompt()
			return m, tea.Batch(m.refreshStateCmd(), blink)
		}
		if m.Mode == ModeControl && (len(msg.Args) == 0 || msg.Args[0] != "logs") {
			m.Control.SetStatusOK("Completed: " + msg.Title)
		}
		// Refresh ConfigState in place without recreating Setup or resetting Control tab.
		return m, m.refreshStateCmd()

	case cmdDoneMsg:
		m.RunningNow = false
		m.RunningTitle = msg.Title
		m.RunArgs = append([]string(nil), msg.Args...)
		m.RunOutput = msg.Output.Combined()
		m.RunScroll = 0
		if msg.Err != nil {
			m.RunErr = fmt.Sprintf("exit %d: %v", msg.Output.ExitCode, msg.Err)
		} else {
			m.RunErr = ""
		}
		return m, nil

	case setup.RequestTTYMsg:
		return m, m.execTTYCmd(msg.Title, msg.Args, false)

	case control.RequestTTYMsg:
		firstUp := len(msg.Args) == 1 && msg.Args[0] == "up" && (m.State == nil || !m.State.Initialised)
		return m, m.execTTYCmd(msg.Title, msg.Args, firstUp)

	case setup.RequestRunCmdMsg:
		m.RunningTitle = msg.Title
		m.RunArgs = append([]string(nil), msg.Args...)
		m.RunningNow = true
		m.RunStartedAt = time.Now()
		m.RunOutput = ""
		m.RunErr = ""
		m.RunScroll = 0
		return m, tea.Batch(m.runCommandCmd(msg.Title, msg.Args), m.ensureActivityTick())

	case control.RequestRunCmdMsg:
		m.RunningTitle = msg.Title
		m.RunArgs = append([]string(nil), msg.Args...)
		m.RunningNow = true
		m.RunStartedAt = time.Now()
		m.RunOutput = ""
		m.RunErr = ""
		m.RunScroll = 0
		return m, tea.Batch(m.runCommandCmd(msg.Title, msg.Args), m.ensureActivityTick())

	case setup.ConfigSavedMsg:
		if msg.Err != nil {
			m.Setup.ErrorMsg = msg.Err.Error()
			return m, nil
		}
		m.Setup.StatusMsg = "Saved " + msg.ConfigPath
		m.Setup.ErrorMsg = ""
		if m.State != nil {
			m.State.ConfigExists = true
		}
		firstUp := m.State == nil || !m.State.Initialised
		m.Mode = ModeControl
		if msg.RunUpAfter && m.client != nil {
			// Run 'up' via direct TTY handoff so progress streams live and any
			// encrypted-secrets passphrase prompt works; ttyDoneMsg refreshes state
			// and prompts to create the first admin account on initial install.
			return m, m.execTTYCmd("eigenmatrix up", []string{"up"}, firstUp)
		}
		if m.client != nil {
			return m, m.refreshStateCmd()
		}
		return m, nil

	case setup.ExitSetupMsg:
		m.Mode = ModeControl
		return m, nil

	case control.OpenSetupMsg:
		m.Setup = setup.New(m.client, m.Schema, m.State, m.theme)
		m.Setup.JumpToStep(msg.StartStep)
		m.Mode = ModeSetup
		return m, nil

	case control.OpenRollbackMsg:
		m.openRollbackModal("", false)
		return m, nil

	case control.RequestRefreshStateMsg:
		if m.client != nil {
			return m, m.refreshStateCmd()
		}
		return m, nil

	case tea.KeyMsg:
		k := msg.String()
		if k == "ctrl+c" {
			return m, tea.Quit
		}

		// Config Rollback overlay intercepts keys while open.
		if m.ShowRollback {
			return m.updateRollbackModal(k)
		}

		// Full CLI Activity Inspector overlay intercepts navigation keys.
		if m.ShowActivityInspector {
			return m.updateActivityInspector(k)
		}

		// Command runner overlay: apply changes ([u]), scroll output, or dismiss once finished.
		if m.RunningTitle != "" {
			if !m.RunningNow {
				switch k {
				case "u":
					if m.RunErr == "" && cmdNeedsApply(m.RunArgs, m.RunOutput) {
						m.RunningTitle = ""
						m.RunArgs = nil
						m.RunOutput = ""
						m.RunErr = ""
						m.RunScroll = 0
						firstUp := m.State == nil || !m.State.Initialised
						return m, m.execTTYCmd("Apply Changes (eigenmatrix up)", []string{"up"}, firstUp)
					}
					return m, nil
				case "enter", "esc", "q":
					m.RunningTitle = ""
					m.RunArgs = nil
					m.RunOutput = ""
					m.RunErr = ""
					m.RunScroll = 0
					if m.Mode == ModeControl && m.client != nil {
						return m, m.refreshStateCmd()
					}
					return m, nil
				case "up", "k":
					m.RunScroll++
					return m, nil
				case "down", "j":
					if m.RunScroll > 0 {
						m.RunScroll--
					}
					return m, nil
				case "pgup", "b":
					m.RunScroll += 10
					return m, nil
				case "pgdown", "f":
					m.RunScroll -= 10
					if m.RunScroll < 0 {
						m.RunScroll = 0
					}
					return m, nil
				case "G", "end":
					m.RunScroll = 0
					return m, nil
				}
			}
			return m, nil
		}

		// Global non-capturing hotkeys: Details drawer (?), CLI Activity (V/L), Quit (q).
		capturing := (m.Mode == ModeSetup && m.Setup.IsEditingText()) ||
			(m.Mode == ModeControl && m.Control.IsCapturingInput())
		if !capturing {
			if k == "V" {
				m.Verbose = !m.Verbose
				return m, m.ensureActivityTick()
			}
			if k == "L" {
				m.ShowActivityInspector = true
				m.ActivityCursor = 0
				return m, m.ensureActivityTick()
			}
			if k == "?" || (m.Mode == ModeSetup && k == "i") {
				m.ShowDrawer = !m.ShowDrawer
				return m, nil
			}
			if m.ShowDrawer && k == "esc" {
				m.ShowDrawer = false
				return m, nil
			}
			if k == "q" {
				return m, tea.Quit
			}
		}
	}

	switch m.Mode {
	case ModeSetup:
		var cmd tea.Cmd
		m.Setup, cmd = m.Setup.Update(msg)
		return m, cmd
	case ModeControl:
		var cmd tea.Cmd
		m.Control, cmd = m.Control.Update(msg)
		return m, cmd
	}
	return m, nil
}

func (m Model) updateActivityInspector(k string) (Model, tea.Cmd) {
	entries := m.activity.Snapshot()
	switch k {
	case "esc", "L", "q":
		m.ShowActivityInspector = false
		return m, nil
	case "up", "k":
		if m.ActivityCursor > 0 {
			m.ActivityCursor--
		}
	case "down", "j":
		if m.ActivityCursor < len(entries)-1 {
			m.ActivityCursor++
		}
	case "pgup":
		m.ActivityCursor -= 8
		if m.ActivityCursor < 0 {
			m.ActivityCursor = 0
		}
	case "pgdown":
		m.ActivityCursor += 8
		if m.ActivityCursor >= len(entries) && len(entries) > 0 {
			m.ActivityCursor = len(entries) - 1
		}
	case "c", "C":
		m.activity.Clear()
		m.ActivityCursor = 0
	case "V":
		m.Verbose = !m.Verbose
	}
	return m, nil
}

func (m Model) View() string {
	w := m.Width
	if w < 60 {
		w = 80
	}
	h := m.Height
	if h < 18 {
		h = 24
	}

	header := m.renderHeader(w)
	footer := m.renderFooter(w)

	var body string
	bodyH := h - 4 // header + footer + spacing
	if m.Mode == ModeControl && !m.ShowActivityInspector && m.RunningTitle == "" {
		bodyH = h - 5 // plus tab bar
	}

	showDockedActivity := m.Verbose && !m.ShowActivityInspector && m.RunningTitle == "" && m.LoadErr == "" && m.Mode != ModeLoading && h >= 20
	activityH := 0
	if showDockedActivity {
		activityH = 7
		if h < 28 {
			activityH = 5
		}
		bodyH -= activityH
	}
	if bodyH < 8 {
		bodyH = 8
	}

	switch {
	case m.LoadErr != "":
		body = m.theme.MainPane.Width(w - 2).Height(bodyH - 2).Render(
			m.theme.BadgeErr.Render("Startup Error") + "\n\n" + cli.SanitizeTerminal(m.LoadErr) + "\n\nPress q to quit.",
		)
	case m.Mode == ModeLoading:
		body = m.theme.MainPane.Width(w - 2).Height(bodyH - 2).Render(
			m.theme.BadgeInfo.Render(m.spinnerChar() + " Loading Eigenmatrix configuration schema..."),
		)
	case m.ShowRollback:
		body = m.renderRollbackModal(w, bodyH)
	case m.ShowActivityInspector:
		body = m.renderActivityInspector(w, bodyH)
	case m.RunningTitle != "":
		body = m.renderCommandOverlay(w, bodyH)
	case m.Mode == ModeSetup:
		mainW := w
		detailsW := w
		if w >= ui.WideLayoutThreshold {
			detailsW = clampInt(w*36/100, 34, 52)
			mainW = w - detailsW
		}
		mainText := m.Setup.ViewMain(mainW - 4)
		detailsText := m.theme.RenderGuide(m.Setup.CurrentGuide(), detailsW-4)
		body = m.theme.RenderSplitLayout(mainText, detailsText, w, bodyH, m.ShowDrawer)
	case m.Mode == ModeControl:
		tabBar := m.Control.RenderTabBar(w)
		mainW := w
		detailsW := w
		if w >= ui.WideLayoutThreshold {
			detailsW = clampInt(w*36/100, 34, 52)
			mainW = w - detailsW
		}
		mainText := m.Control.ViewMain(mainW - 4)
		detailsText := m.theme.RenderGuide(m.Control.CurrentGuide(), detailsW-4)
		split := m.theme.RenderSplitLayout(mainText, detailsText, w, bodyH, m.ShowDrawer)
		body = lipgloss.JoinVertical(lipgloss.Left, tabBar, split)
	}

	if showDockedActivity {
		strip := m.renderDockedActivityPanel(w, activityH)
		return lipgloss.JoinVertical(lipgloss.Left, header, body, strip, footer)
	}
	return lipgloss.JoinVertical(lipgloss.Left, header, body, footer)
}

func (m Model) spinnerChar() string {
	frames := spinnerFramesColor
	if m.theme.NoColor {
		frames = spinnerFramesASCII
	}
	return frames[m.spinnerFrame%len(frames)]
}

func (m Model) renderHeader(w int) string {
	brand := m.theme.Brand.Render("EIGENMATRIX") + m.theme.Muted.Render(" v"+m.version)

	serverName := "new server"
	if m.Control.Status != nil && m.Control.Status.ServerName != "" {
		serverName = m.Control.Status.ServerName
	} else if m.State != nil && m.State.ConfigValues["MATRIX_SERVER_NAME"] != "" {
		serverName = m.State.ConfigValues["MATRIX_SERVER_NAME"]
	} else if m.Setup.Values["MATRIX_SERVER_NAME"] != "" {
		serverName = m.Setup.Values["MATRIX_SERVER_NAME"]
	}

	var statusBadge string
	switch {
	case m.Mode == ModeSetup:
		statusBadge = m.theme.BadgeInfo.Render("● GUIDED SETUP")
	case m.Control.Status != nil && m.Control.Status.Secrets.Locked:
		statusBadge = m.theme.BadgeWarn.Render("🔒 LOCKED")
	case m.Control.Status != nil && m.Control.Status.Ready:
		statusBadge = m.theme.BadgeOK.Render("● READY")
	case m.Control.Status != nil:
		statusBadge = m.theme.BadgeErr.Render("▲ DEGRADED")
	default:
		statusBadge = m.theme.BadgeMuted.Render("● CONTROL CENTER")
	}

	var rightParts []string
	active := m.activity.Active()
	if len(active) == 1 {
		cmdLabel := strings.TrimPrefix(active[0].Command, "eigenmatrix ")
		rightParts = append(rightParts, m.theme.BadgeInfo.Render(fmt.Sprintf("%s %s", m.spinnerChar(), ui.Truncate(cmdLabel, 24))))
	} else if len(active) > 1 {
		rightParts = append(rightParts, m.theme.BadgeInfo.Render(fmt.Sprintf("%s %d CLI running", m.spinnerChar(), len(active))))
	}
	if m.Verbose {
		rightParts = append(rightParts, m.theme.BadgeWarn.Render("CLI:ON"))
	}

	modeLabel := "Control Center"
	if m.Mode == ModeSetup {
		modeLabel = "Setup Wizard"
	}
	rightParts = append(rightParts, m.theme.Muted.Render(modeLabel))

	left := fmt.Sprintf("%s  │  %s  %s", brand, cli.SanitizeLine(serverName), statusBadge)
	right := strings.Join(rightParts, "  ")
	gap := w - lipgloss.Width(left) - lipgloss.Width(right) - 2
	if gap < 1 {
		gap = 1
	}
	return m.theme.HeaderBar.Width(w).Render(left + strings.Repeat(" ", gap) + right)
}

func (m Model) renderFooter(w int) string {
	var hints string
	if m.ShowRollback {
		hints = "↑/↓ snapshot  •  j/k PgUp/PgDn scroll diff  •  z rollback  •  u rollback & up  •  Esc keep"
	} else if m.ShowActivityInspector {
		hints = "↑/↓ j/k select  •  PgUp/PgDn page  •  c clear  •  V toggle strip  •  Esc/L close"
	} else if m.Mode == ModeSetup {
		hints = "↑/↓ move  •  ←/→ cycle  •  Enter/Space edit  •  Tab step  •  ?/i details  •  V cli  •  L log  •  q quit"
	} else {
		hints = "1-9,0 tabs  •  Tab/[ ] next/prev  •  ↑/↓ move  •  Enter select  •  / search  •  ? details  •  V cli  •  L log  •  q quit"
	}
	if w < ui.WideLayoutThreshold && !m.ShowActivityInspector && !m.ShowRollback {
		if m.Mode == ModeSetup {
			hints = "↑/↓ move • Enter/Space edit • Tab step • ? details • V cli • L log • q quit"
		} else {
			hints = "1-9,0 tabs • ↑/↓ move • Enter select • ? details • V cli • L log • q quit"
		}
	}
	return m.theme.FooterBar.Width(w).Render(hints)
}

func (m Model) renderDockedActivityPanel(w, h int) string {
	entries := m.activity.Snapshot()
	activeCount := m.activity.ActiveCount()
	innerW := w - 4
	if innerW < 30 {
		innerW = 30
	}

	stateTag := m.theme.BadgeMuted.Render("idle")
	if activeCount > 0 {
		stateTag = m.theme.BadgeInfo.Render(fmt.Sprintf("%s %d running", m.spinnerChar(), activeCount))
	}
	header := fmt.Sprintf("%s  %s  %s",
		m.theme.Subtitle.Render("CLI Activity (Verbose ON)"),
		stateTag,
		m.theme.Muted.Render("[L] expand  [V] hide  •  TTY pauses on finish"),
	)

	maxRows := h - 3
	if maxRows < 1 {
		maxRows = 1
	}
	lines := []string{header}
	if len(entries) == 0 {
		lines = append(lines, m.theme.Muted.Render("  (no CLI commands recorded yet)"))
	} else {
		now := time.Now()
		for i := 0; i < len(entries) && i < maxRows; i++ {
			lines = append(lines, m.formatActivityRow(entries[i], innerW, now, false))
		}
	}
	return m.theme.MainPane.Width(w - 2).Height(h - 2).Render(strings.Join(lines, "\n"))
}

func (m Model) renderActivityInspector(w, h int) string {
	entries := m.activity.Snapshot()
	if m.ActivityCursor >= len(entries) {
		m.ActivityCursor = len(entries) - 1
	}
	if m.ActivityCursor < 0 {
		m.ActivityCursor = 0
	}

	innerW := w - 4
	if innerW < 30 {
		innerW = 30
	}
	activeCount := m.activity.ActiveCount()
	stripState := "OFF"
	if m.Verbose {
		stripState = "ON"
	}
	title := fmt.Sprintf("%s  %s  %s",
		m.theme.SectionTitle.Render("CLI Activity Inspector"),
		m.theme.BadgeInfo.Render(fmt.Sprintf("%d recorded (%d running)", len(entries), activeCount)),
		m.theme.Muted.Render("Verbose strip: "+stripState+"  •  [c] clear  [V] toggle strip  [Esc/L] close"),
	)

	if len(entries) == 0 {
		body := title + "\n\n" + m.theme.Muted.Render("No CLI commands recorded in this session yet.")
		return m.theme.MainPane.Width(w - 2).Height(h - 2).Render(body)
	}

	listRows := clampInt((h-12)/2, 4, 12)
	start := 0
	if len(entries) > listRows {
		start = m.ActivityCursor - listRows/2
		if start < 0 {
			start = 0
		}
		if start+listRows > len(entries) {
			start = len(entries) - listRows
		}
	}
	end := start + listRows
	if end > len(entries) {
		end = len(entries)
	}

	now := time.Now()
	var rows []string
	rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-5s %-4s %-7s %-34s %s", "STATE", "KIND", "TIME", "COMMAND", "SUMMARY")))
	for i := start; i < end; i++ {
		row := m.formatActivityRow(entries[i], innerW-2, now, true)
		if i == m.ActivityCursor {
			rows = append(rows, m.theme.SelectedRow.Render("▸ "+row))
		} else {
			rows = append(rows, "  "+row)
		}
	}

	sel := entries[m.ActivityCursor]
	dur := sel.Duration
	if sel.State == "running" {
		dur = now.Sub(sel.StartedAt)
	}
	metaLine := fmt.Sprintf("Command: %s\nKind: %s   State: %s   Exit: %d   Duration: %s   Started: %s",
		cli.SanitizeLine(sel.Command), sel.Kind, sel.State, sel.ExitCode, formatActivityDuration(dur), sel.StartedAt.Format("15:04:05"))
	detailBody := metaLine
	if sel.Summary != "" {
		detailBody += "\nSummary: " + cli.SanitizeLine(sel.Summary)
	}
	if sel.Detail != "" {
		dLines := strings.Split(cli.SanitizeTerminal(sel.Detail), "\n")
		maxDetail := h - listRows - 12
		if maxDetail < 3 {
			maxDetail = 3
		}
		if len(dLines) > maxDetail {
			dLines = append(dLines[:maxDetail], fmt.Sprintf("... (%d more lines omitted)", len(dLines)-maxDetail))
		}
		detailBody += "\n\n" + strings.Join(dLines, "\n")
	}

	content := strings.Join([]string{
		title,
		strings.Join(rows, "\n"),
		m.theme.RenderCard(detailBody, innerW-2),
	}, "\n\n")
	return m.theme.MainPane.Width(w - 2).Height(h - 2).Render(content)
}

func (m Model) formatActivityRow(e cli.ActivityEntry, width int, now time.Time, plain bool) string {
	var st string
	switch e.State {
	case "running":
		if plain {
			st = m.spinnerChar() + " run"
		} else {
			st = m.theme.BadgeInfo.Render(m.spinnerChar() + " run")
		}
	case "err":
		lbl := fmt.Sprintf("✗ e%-2d", e.ExitCode)
		if plain {
			st = lbl
		} else {
			st = m.theme.BadgeErr.Render(lbl)
		}
	default:
		if plain {
			st = "✓ ok "
		} else {
			st = m.theme.BadgeOK.Render("✓ ok ")
		}
	}

	dur := e.Duration
	if e.State == "running" {
		dur = now.Sub(e.StartedAt)
	}
	durStr := formatActivityDuration(dur)
	cmdShort := strings.TrimPrefix(cli.SanitizeLine(e.Command), "eigenmatrix ")
	cmdW := 34
	if width < 82 {
		cmdW = 24
	}
	sumW := width - cmdW - 22
	if sumW < 10 {
		sumW = 10
	}
	sum := cli.SanitizeLine(e.Summary)
	if sum == "" && e.State == "running" {
		sum = "in progress..."
	}
	return fmt.Sprintf("%-5s %-4s %-7s %-*s %s",
		st,
		e.Kind,
		durStr,
		cmdW, ui.Truncate(cmdShort, cmdW),
		ui.Truncate(sum, sumW),
	)
}

func formatActivityDuration(d time.Duration) string {
	if d < 0 {
		d = 0
	}
	if d < time.Second {
		return fmt.Sprintf("%dms", d.Milliseconds())
	}
	if d < time.Minute {
		return fmt.Sprintf("%.1fs", d.Seconds())
	}
	return fmt.Sprintf("%dm%02ds", int(d.Minutes()), int(d.Seconds())%60)
}

func (m Model) renderCommandOverlay(w, h int) string {
	var parts []string
	parts = append(parts, m.theme.SectionTitle.Render("Command Output: "+cli.SanitizeLine(m.RunningTitle)))
	if len(m.RunArgs) > 0 {
		parts = append(parts, m.theme.Muted.Render("$ "+cli.FormatCommand(m.RunArgs)))
	}
	if m.RunningNow {
		elapsed := ""
		if !m.RunStartedAt.IsZero() {
			elapsed = " (" + formatActivityDuration(time.Since(m.RunStartedAt)) + ")"
		}
		parts = append(parts, m.theme.BadgeInfo.Render(fmt.Sprintf("%s Running%s ... please wait", m.spinnerChar(), elapsed)))
	} else {
		if m.RunErr != "" {
			parts = append(parts, m.theme.BadgeErr.Render("Failed: "+cli.SanitizeLine(m.RunErr)))
		} else {
			parts = append(parts, m.theme.BadgeOK.Render("Completed successfully"))
		}
		if m.RunOutput != "" {
			sanitized := cli.SanitizeTerminal(m.RunOutput)
			allLines := strings.Split(strings.TrimRight(sanitized, "\n"), "\n")
			maxLines := h - 12
			if maxLines < 6 {
				maxLines = 6
			}
			total := len(allLines)
			scroll := m.RunScroll
			maxScroll := total - maxLines
			if maxScroll < 0 {
				maxScroll = 0
			}
			if scroll > maxScroll {
				scroll = maxScroll
			}
			end := total - scroll
			start := end - maxLines
			if start < 0 {
				start = 0
			}
			viewLines := append([]string(nil), allLines[start:end]...)
			if start > 0 {
				viewLines = append([]string{fmt.Sprintf("... (%d earlier lines; ↑/↓/PgUp/PgDn to scroll)", start)}, viewLines...)
			}
			if scroll > 0 {
				viewLines = append(viewLines, fmt.Sprintf("... (%d later lines below)", scroll))
			}
			parts = append(parts, m.theme.RenderCard(strings.Join(viewLines, "\n"), w-6))
		}
		var hint string
		if m.RunErr == "" && cmdNeedsApply(m.RunArgs, m.RunOutput) {
			applyHint := m.theme.KeyHint.Render("[u] Apply now (eigenmatrix up)")
			if m.RunOutput != "" {
				hint = applyHint + m.theme.Muted.Render("  •  ↑/↓/PgUp/PgDn scroll output  •  Enter/Esc return")
			} else {
				hint = applyHint + m.theme.Muted.Render("  •  Enter/Esc return")
			}
		} else {
			base := "Press Enter or Esc to return"
			if m.RunOutput != "" {
				base = "↑/↓/PgUp/PgDn scroll output  •  Press Enter or Esc to return"
			}
			hint = m.theme.Muted.Render(base)
		}
		parts = append(parts, hint)
	}
	return m.theme.MainPane.Width(w - 2).Height(h - 2).Render(strings.Join(parts, "\n\n"))
}

// cmdNeedsApply reports whether a completed non-TTY CLI command updated config
// files and should offer the direct [u] Apply now ('eigenmatrix up') action.
func cmdNeedsApply(args []string, output string) bool {
	if len(args) > 0 {
		switch args[0] {
		case "up", "down", "restart", "update", "rollback", "restore", "logs",
			"status", "doctor", "troubleshoot", "upgrade-check", "preflight", "version", "settings",
			"config":
			return false
		case "topology":
			if len(args) >= 2 && args[1] == "set" {
				for _, a := range args[2:] {
					if a == "--dry-run" {
						return false
					}
				}
				return true
			}
			return false
		case "client":
			if len(args) >= 2 {
				switch args[1] {
				case "enable", "disable", "configure":
					return true
				}
			}
			return false
		}
	}
	return strings.Contains(output, "eigenmatrix up")
}

// CurrentGuide exposes the active guide entry (helpful for tests).
func (m Model) CurrentGuide() guides.Entry {
	if m.Mode == ModeSetup {
		return m.Setup.CurrentGuide()
	}
	return m.Control.CurrentGuide()
}

func clampInt(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}
