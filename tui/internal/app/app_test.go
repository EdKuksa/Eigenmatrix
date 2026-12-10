package app

import (
	"errors"
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/screens/control"
)

func TestAutoStartRouting(t *testing.T) {
	schema := demoSchema()

	// Missing config.env -> auto-starts into Guided Setup
	mFresh := NewWithState(nil, "1.0.0", schema, &cli.ConfigState{ConfigExists: false})
	if mFresh.Mode != ModeSetup {
		t.Fatalf("expected ModeSetup when config.env missing, got %v", mFresh.Mode)
	}

	// Existing config.env -> auto-starts into Control Center Dashboard
	mLive := NewWithState(nil, "1.0.0", schema, &cli.ConfigState{ConfigExists: true})
	if mLive.Mode != ModeControl {
		t.Fatalf("expected ModeControl when config.env exists, got %v", mLive.Mode)
	}
}

func TestResponsiveWideAndCompactLayouts(t *testing.T) {
	schema := demoSchema()
	state := &cli.ConfigState{ConfigExists: false, ConfigValues: map[string]string{}}
	m := NewWithState(nil, "1.0.0", schema, state)

	// Wide 140x40 renders side-by-side Details & Implications pane.
	tm, _ := m.Update(tea.WindowSizeMsg{Width: 140, Height: 40})
	m = tm.(Model)
	wide := m.View()
	if !strings.Contains(wide, "Details & Implications") {
		t.Fatalf("wide 140x40 layout must render Details & Implications pane")
	}

	// Compact 80x24 hides side pane by default, '?' opens Details drawer, Esc closes it.
	tm, _ = m.Update(tea.WindowSizeMsg{Width: 80, Height: 24})
	m = tm.(Model)
	compact := m.View()
	if strings.Contains(compact, "Details Drawer") {
		t.Fatalf("compact 80x24 should not show Details Drawer until '?' pressed")
	}

	tm, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'?'}})
	m = tm.(Model)
	drawer := m.View()
	if !strings.Contains(drawer, "Details Drawer") || !strings.Contains(drawer, "Details & Implications") {
		t.Fatalf("pressing '?' in 80x24 must open Details Drawer")
	}

	tm, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})
	m = tm.(Model)
	if m.ShowDrawer {
		t.Fatalf("Esc must close Details Drawer")
	}
}

func TestDemoRenderFrames(t *testing.T) {
	views := []string{"setup", "bridges", "dashboard", "admin", "updates", "troubleshoot", "clients", "topology"}
	for _, view := range views {
		// Wide 120x38 frame
		frame, err := RenderDemo(view, "1.0.0", 120, 38)
		if err != nil {
			t.Fatalf("RenderDemo(%q, 120x38) failed: %v", view, err)
		}
		if !strings.Contains(frame, "EIGENMATRIX") || !strings.Contains(frame, "example.com") {
			t.Fatalf("RenderDemo(%q, 120x38) missing expected header/domain", view)
		}
		if !strings.Contains(frame, "Details & Implications") {
			t.Fatalf("RenderDemo(%q, 120x38) missing Details & Implications pane", view)
		}

		// Compact 80x24 frame must also render cleanly without panic
		compact, err := RenderDemo(view, "1.0.0", 80, 24)
		if err != nil {
			t.Fatalf("RenderDemo(%q, 80x24) failed: %v", view, err)
		}
		if !strings.Contains(compact, "EIGENMATRIX") {
			t.Fatalf("RenderDemo(%q, 80x24) missing header", view)
		}
	}
	if _, err := RenderDemo("unknown", "1.0.0", 120, 38); err == nil {
		t.Fatalf("expected error on unknown demo view")
	}
}

func TestStateRefreshPreservesWizardEditsAndControlTab(t *testing.T) {
	schema := demoSchema()
	state := &cli.ConfigState{ConfigExists: true, ConfigValues: map[string]string{"MATRIX_SERVER_NAME": "mx-test.internal"}}
	m := NewWithState(nil, "1.0.0", schema, state)

	// Switch Control Center to Tab 0 (Troubleshooting, index 9) and simulate state refresh after TTY handoff.
	tm, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'0'}})
	m = tm.(Model)
	tm, _ = m.Update(stateRefreshedMsg{State: state})
	m = tm.(Model)
	if m.Control.ActiveTab != 9 {
		t.Fatalf("stateRefreshedMsg must not reset active Control tab, got %v", m.Control.ActiveTab)
	}

	// Open Setup Wizard, enter an unsaved edit, simulate stateRefreshedMsg, verify edit preserved.
	m.Mode = ModeSetup
	m.Setup.Values["MATRIX_SERVER_NAME"] = "unsaved.mx-test.internal"
	tm, _ = m.Update(stateRefreshedMsg{State: state})
	m = tm.(Model)
	if m.Mode != ModeSetup || m.Setup.Values["MATRIX_SERVER_NAME"] != "unsaved.mx-test.internal" {
		t.Fatalf("stateRefreshedMsg must preserve Setup mode and unsaved edits, got mode=%v val=%q", m.Mode, m.Setup.Values["MATRIX_SERVER_NAME"])
	}
}

func TestGlobalQuitVsMediaQuarantineAndHeaderSanitization(t *testing.T) {
	schema := demoSchema()
	state := &cli.ConfigState{
		ConfigExists: true,
		ConfigValues: map[string]string{"MATRIX_SERVER_NAME": "mx-test.\x1b]0;PWN\x07internal"},
	}
	m := NewWithState(nil, "1.0.0", schema, state)
	m.LoadErr = "startup \x1b]0;LOADPWN\x07failure"
	if v := m.View(); strings.Contains(v, "PWN") || strings.Contains(v, "LOADPWN") {
		t.Fatalf("OSC payload leaked into header or LoadErr:\n%s", v)
	}
	m.LoadErr = ""

	// Switch to Tab 6 (Media) with loaded item; 'x' reaches Tab 6 quarantine while 'q' quits.
	tm, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'6'}})
	m = tm.(Model)
	m.Control.Status = &cli.StatusReport{ServerName: "mx-test.internal"}
	m.Control.Media = &cli.MediaListReport{
		Scope: "user", Target: "@alice:mx-test.internal",
		Media: []cli.MediaItem{{MediaID: "m999"}},
	}
	tm, cmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'x'}})
	m = tm.(Model)
	if cmd == nil {
		t.Fatalf("expected 'x' in Tab 6 Media to trigger quarantine command")
	}
	req := cmd()
	if _, ok := req.(tea.QuitMsg); ok {
		t.Fatalf("'x' must trigger media quarantine, not quit")
	}

	// 'q' still quits globally.
	_, quitCmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'q'}})
	if quitCmd == nil {
		t.Fatalf("expected 'q' to emit tea.Quit")
	}
	if _, ok := quitCmd().(tea.QuitMsg); !ok {
		t.Fatalf("expected tea.QuitMsg from 'q'")
	}
}

func TestFirstUpPromptsForAdminAccountCreation(t *testing.T) {
	schema := demoSchema()
	freshState := &cli.ConfigState{
		ConfigExists: true,
		Initialised:  false,
		ConfigValues: map[string]string{"MATRIX_SERVER_NAME": "example.com"},
	}

	// 1. Failed first 'up' must NOT open the admin creation prompt.
	mFail := NewWithState(nil, "1.0.0", schema, freshState)
	tm, _ := mFail.Update(ttyDoneMsg{Title: "eigenmatrix up", FirstUp: true, Err: errors.New("exit status 1")})
	mFail = tm.(Model)
	if mFail.Control.IsCapturingInput() {
		t.Fatalf("failed first up must not open admin creation prompt")
	}
	if mFail.RunErr == "" {
		t.Fatalf("failed first up must populate RunErr")
	}

	// 2. Subsequent (non-first) 'up' must NOT open the admin creation prompt.
	mLater := NewWithState(nil, "1.0.0", schema, &cli.ConfigState{ConfigExists: true, Initialised: true})
	tm, _ = mLater.Update(ttyDoneMsg{Title: "eigenmatrix up", FirstUp: false, Err: nil})
	mLater = tm.(Model)
	if mLater.Control.IsCapturingInput() {
		t.Fatalf("non-first up must not open admin creation prompt")
	}

	// 3. Successful first 'up' opens TabUsers with First-Time Setup admin prompt (--admin ON).
	m := NewWithState(nil, "1.0.0", schema, freshState)
	tm, _ = m.Update(ttyDoneMsg{Title: "eigenmatrix up", FirstUp: true, Err: nil})
	m = tm.(Model)
	if m.Mode != ModeControl || m.Control.ActiveTab != control.TabUsers {
		t.Fatalf("expected ModeControl TabUsers after first up, got mode=%v tab=%v", m.Mode, m.Control.ActiveTab)
	}
	if !m.Control.IsCapturingInput() {
		t.Fatalf("expected admin creation prompt to capture input after first up")
	}
	for _, dims := range [][2]int{{120, 38}, {80, 24}} {
		tm, _ = m.Update(tea.WindowSizeMsg{Width: dims[0], Height: dims[1]})
		m = tm.(Model)
		v := m.View()
		if !strings.Contains(v, "Create Your Matrix Admin Account") || !strings.Contains(v, "Server admin (--admin): YES") {
			t.Fatalf("first-admin prompt missing expected text at %dx%d:\n%s", dims[0], dims[1], v)
		}
	}

	// 4. Internal service account name 'eigenmatrix-admin' must be rejected inline.
	m.Control.PromptInput.SetValue("eigenmatrix-admin")
	tm, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	m = tm.(Model)
	if !m.Control.IsCapturingInput() || !strings.Contains(m.Control.PromptErr, "internal service account") {
		t.Fatalf("expected internal service account rejection, got capturing=%v err=%q", m.Control.IsCapturingInput(), m.Control.PromptErr)
	}

	// 5. Valid username emits TTY handoff for 'eigenmatrix user add alice --admin'.
	m.Control.PromptInput.SetValue("alice")
	cm, cmd := m.Control.Update(tea.KeyMsg{Type: tea.KeyEnter})
	m.Control = cm
	if m.Control.IsCapturingInput() {
		t.Fatalf("prompt should close after submitting valid username")
	}
	if cmd == nil {
		t.Fatalf("expected RequestTTYMsg command for valid username")
	}
	req, ok := cmd().(control.RequestTTYMsg)
	if !ok {
		t.Fatalf("expected control.RequestTTYMsg, got %T", cmd())
	}
	wantArgs := "user add alice --admin"
	if got := strings.Join(req.Args, " "); got != wantArgs {
		t.Fatalf("expected args %q, got %q", wantArgs, got)
	}

	// 6. Esc skips cleanly with helpful status note.
	mSkip := NewWithState(nil, "1.0.0", schema, freshState)
	tm, _ = mSkip.Update(ttyDoneMsg{Title: "eigenmatrix up", FirstUp: true, Err: nil})
	mSkip = tm.(Model)
	tm, _ = mSkip.Update(tea.KeyMsg{Type: tea.KeyEsc})
	mSkip = tm.(Model)
	if mSkip.Control.IsCapturingInput() {
		t.Fatalf("Esc must dismiss first-admin prompt")
	}
	if !strings.Contains(mSkip.Control.StatusNote, "press 'a' in Users") {
		t.Fatalf("expected skip hint in StatusNote, got %q", mSkip.Control.StatusNote)
	}
}

func TestTTYDoneNoBlankOverlayAndActivityVisibility(t *testing.T) {
	schema := demoSchema()
	state := &cli.ConfigState{
		ConfigExists: true,
		Initialised:  true,
		ConfigValues: map[string]string{"MATRIX_SERVER_NAME": "example.com"},
	}

	// 1. Paused TTY failure must NOT open blank Command Output overlay, must clear
	//    stale RunOutput, and must surface red status banner in Control Center.
	m := NewWithState(nil, "1.0.0", schema, state)
	m.RunOutput = "STALE_PREVIOUS_OUTPUT"
	tm, _ := m.Update(ttyDoneMsg{
		Title:       "Apply Changes (eigenmatrix up)",
		Args:        []string{"up"},
		ExitCode:    1,
		PausedOnTTY: true,
		Err:         errors.New("exit status 1"),
	})
	m = tm.(Model)
	if m.RunningTitle != "" || m.RunOutput != "" || m.RunErr != "" {
		t.Fatalf("paused TTY failure must not open overlay or keep stale output: title=%q out=%q err=%q", m.RunningTitle, m.RunOutput, m.RunErr)
	}
	if !strings.Contains(m.Control.StatusNote, "failed (exit 1)") {
		t.Fatalf("expected Control status note for paused TTY failure, got %q", m.Control.StatusNote)
	}

	// 2. Non-paused TTY failure clears stale RunOutput and falls back cleanly to overlay.
	m2 := NewWithState(nil, "1.0.0", schema, state)
	m2.RunOutput = "STALE_PREVIOUS_OUTPUT"
	tm, _ = m2.Update(ttyDoneMsg{
		Title:       "Apply Changes (eigenmatrix up)",
		Args:        []string{"up"},
		ExitCode:    1,
		PausedOnTTY: false,
		Err:         errors.New("exec failed"),
	})
	m2 = tm.(Model)
	if m2.RunOutput != "" || m2.RunErr == "" || m2.RunningTitle == "" {
		t.Fatalf("non-paused TTY failure must clear stale output and show overlay: title=%q out=%q err=%q", m2.RunningTitle, m2.RunOutput, m2.RunErr)
	}

	// 3. stateRefreshedMsg.Err must surface rather than silently failing.
	m3 := NewWithState(nil, "1.0.0", schema, state)
	tm, _ = m3.Update(stateRefreshedMsg{Err: errors.New("permission denied")})
	m3 = tm.(Model)
	if !strings.Contains(m3.Control.StatusNote, "State refresh failed") {
		t.Fatalf("expected state refresh error surfaced, got %q", m3.Control.StatusNote)
	}

	// 4. [V] toggles docked CLI Activity panel at both 120x38 and 80x24, and [L]
	//    opens/navigates/clears/closes the full CLI Activity Inspector.
	m4 := NewWithState(nil, "1.0.0", schema, state)
	actID := m4.Activity().Start("bg", []string{"status", "--json"})
	m4.Activity().Finish(actID, 1, errors.New("daemon down"), "daemon down", "full stderr line 1\nfull stderr line 2")
	activeID := m4.Activity().Start("bg", []string{"bridge", "health", "--json"})

	tm, _ = m4.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'V'}})
	m4 = tm.(Model)
	if !m4.Verbose {
		t.Fatalf("expected V to enable Verbose CLI Activity mode")
	}
	for _, dims := range [][2]int{{120, 38}, {80, 24}} {
		tm, _ = m4.Update(tea.WindowSizeMsg{Width: dims[0], Height: dims[1]})
		m4 = tm.(Model)
		v := m4.View()
		if !strings.Contains(v, "CLI Activity (Verbose ON)") || !strings.Contains(v, "bridge health --json") {
			t.Fatalf("expected docked CLI Activity panel at %dx%d:\n%s", dims[0], dims[1], v)
		}
	}

	// [L] opens Full CLI Activity Inspector showing detail card.
	tm, _ = m4.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'L'}})
	m4 = tm.(Model)
	if !m4.ShowActivityInspector {
		t.Fatalf("expected L to open CLI Activity Inspector")
	}
	// Move cursor to the failed entry and verify detail renders.
	tm, _ = m4.Update(tea.KeyMsg{Type: tea.KeyDown})
	m4 = tm.(Model)
	inspView := m4.View()
	if !strings.Contains(inspView, "CLI Activity Inspector") || !strings.Contains(inspView, "full stderr line 1") {
		t.Fatalf("expected CLI Activity Inspector detail view:\n%s", inspView)
	}
	// 'c' clears completed entries while preserving the still-running command.
	tm, _ = m4.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'c'}})
	m4 = tm.(Model)
	if got := len(m4.Activity().Snapshot()); got != 1 || m4.Activity().Snapshot()[0].ID != activeID {
		t.Fatalf("expected Clear to keep only active running entry, got %+v", m4.Activity().Snapshot())
	}
	// Esc closes inspector.
	tm, _ = m4.Update(tea.KeyMsg{Type: tea.KeyEsc})
	m4 = tm.(Model)
	if m4.ShowActivityInspector {
		t.Fatalf("expected Esc to close CLI Activity Inspector")
	}

	// 5. Scrollable RequestRunCmdMsg overlay displays command line and supports scrolling.
	var many []string
	for i := 1; i <= 40; i++ {
		many = append(many, "output-line-"+string(rune('0'+(i%10))))
	}
	m5 := NewWithState(nil, "1.0.0", schema, state)
	tm, _ = m5.Update(tea.WindowSizeMsg{Width: 100, Height: 24})
	m5 = tm.(Model)
	tm, _ = m5.Update(cmdDoneMsg{
		Title:  "Restart synapse",
		Args:   []string{"restart", "synapse"},
		Output: cli.CmdOutput{Stdout: strings.Join(many, "\n"), ExitCode: 0},
	})
	m5 = tm.(Model)
	ov := m5.View()
	if !strings.Contains(ov, "$ eigenmatrix restart synapse") {
		t.Fatalf("expected command line in overlay:\n%s", ov)
	}
	tm, _ = m5.Update(tea.KeyMsg{Type: tea.KeyUp})
	m5 = tm.(Model)
	if m5.RunScroll != 1 {
		t.Fatalf("expected RunScroll=1 after KeyUp, got %d", m5.RunScroll)
	}
}

func TestCommandOverlayWidthSafeAndUniversalApplyNow(t *testing.T) {
	schema := demoSchema()
	state := &cli.ConfigState{
		ConfigExists: true,
		Initialised:  true,
		ConfigValues: map[string]string{"MATRIX_SERVER_NAME": "example.com"},
	}

	topoOut := strings.Join([]string{
		"Topology changes for /srv/eigenmatrix/config.env:",
		"",
		"  ~ SYNAPSE_TOPOLOGY: custom -> balanced",
		"  Resolved preview: topology=balanced, workers=6, redis=managed, db_cp_max=8, projected_pg_conns=96",
		"Next steps: run 'eigenmatrix config plan --diff' to review changes, then 'eigenmatrix up' to apply.",
	}, "\n")

	// 1. Width-safe card rendering: no line may exceed terminal width even at 80 or 90 cols.
	runner := cli.NewExecRunner()
	m := NewWithState(runner, "1.0.0", schema, state)
	tm, _ := m.Update(cmdDoneMsg{
		Title:  "Set topology: balanced",
		Args:   []string{"topology", "set", "balanced"},
		Output: cli.CmdOutput{Stdout: topoOut, ExitCode: 0},
	})
	m = tm.(Model)

	for _, w := range []int{80, 90, 120} {
		tm, _ = m.Update(tea.WindowSizeMsg{Width: w, Height: 30})
		m = tm.(Model)
		v := m.View()
		if !strings.Contains(v, "[u] Apply now (eigenmatrix up)") {
			t.Fatalf("expected [u] Apply now hint on topology set overlay at width %d:\n%s", w, v)
		}
		for idx, line := range strings.Split(v, "\n") {
			if lw := lipgloss.Width(line); lw > w {
				t.Errorf("overlay width %d line %d overflowed (%d > %d): %q", w, idx, lw, w, line)
			}
		}
	}

	// 2. Pressing 'u' clears the overlay and launches 'eigenmatrix up' via tea.Exec.
	tm, cmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'u'}})
	m = tm.(Model)
	if m.RunningTitle != "" {
		t.Fatalf("expected overlay dismissed after pressing 'u', got RunningTitle=%q", m.RunningTitle)
	}
	if cmd == nil {
		t.Fatalf("expected tea.Exec command returned after pressing 'u'")
	}

	// 3. cmdNeedsApply matrix: true for config mutations, false for read-only / lifecycle / dry-run.
	cases := []struct {
		args []string
		out  string
		want bool
	}{
		{[]string{"topology", "set", "balanced"}, "", true},
		{[]string{"topology", "set", "balanced", "--dry-run"}, "eigenmatrix up", false},
		{[]string{"client", "enable", "cinny"}, "", true},
		{[]string{"client", "disable", "cinny"}, "", true},
		{[]string{"client", "configure", "cinny", "--host", "cinny.example.com"}, "", true},
		{[]string{"config", "plan", "--diff"}, "Plan: changes to apply on 'eigenmatrix up':", false},
		{[]string{"restart", "synapse"}, "restarted", false},
		{[]string{"custom-mutator"}, "Run 'eigenmatrix up' to apply.", true},
	}
	for _, tc := range cases {
		if got := cmdNeedsApply(tc.args, tc.out); got != tc.want {
			t.Errorf("cmdNeedsApply(%v, %q) = %v, want %v", tc.args, tc.out, got, tc.want)
		}
	}

	// 4. Failed command must NOT show [u] Apply now or trigger up on 'u'.
	mFail := NewWithState(runner, "1.0.0", schema, state)
	tm, _ = mFail.Update(cmdDoneMsg{
		Title:  "Set topology: balanced",
		Args:   []string{"topology", "set", "balanced"},
		Output: cli.CmdOutput{Stderr: "invalid topology", ExitCode: 1},
		Err:    errors.New("exit status 1"),
	})
	mFail = tm.(Model)
	if strings.Contains(mFail.View(), "[u] Apply now") {
		t.Fatalf("failed command must not offer [u] Apply now")
	}
	tm, failCmd := mFail.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'u'}})
	mFail = tm.(Model)
	if failCmd != nil || mFail.RunningTitle == "" {
		t.Fatalf("pressing 'u' on failed overlay must be ignored")
	}
}
