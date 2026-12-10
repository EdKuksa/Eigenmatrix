package app

import (
	"errors"
	"path/filepath"
	"strings"
	"testing"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/screens/control"
)

func TestUpFailureAutoOpensRollbackModalAndRestoresOnZ(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "config.env")
	intPath := filepath.Join(dir, "integrations.env")

	goodCfg := "MATRIX_SERVER_NAME=example.com\nPROXY_NETWORK=matrix-proxy\nPROXY_TLS=true\n"
	goodInt := "BRIDGE_DISCORD=true\n"
	if err := cli.WriteEnvFileAtomic(cfgPath, goodCfg, true); err != nil {
		t.Fatalf("write good config: %v", err)
	}
	if err := cli.WriteEnvFileAtomic(intPath, goodInt, true); err != nil {
		t.Fatalf("write good integrations: %v", err)
	}

	if _, created, err := cli.SaveConfigSnapshot(cfgPath, intPath, "setup wizard"); err != nil || !created {
		t.Fatalf("SaveConfigSnapshot failed: created=%v err=%v", created, err)
	}

	// Simulate broken config saved before 'eigenmatrix up' fails.
	badCfg := "MATRIX_SERVER_NAME=example.com\nPROXY_NETWORK=proxy\n"
	if err := cli.WriteEnvFileAtomic(cfgPath, badCfg, false); err != nil {
		t.Fatalf("write bad config: %v", err)
	}

	state := &cli.ConfigState{
		Schema:           1,
		ConfigExists:     true,
		Initialised:      true,
		ConfigFile:       cfgPath,
		IntegrationsFile: intPath,
	}
	m := NewWithState(nil, "1.0.0", &cli.SettingsSchema{Schema: 1}, state)
	m.Width = 80
	m.Height = 32

	// Simulate 'eigenmatrix up' failing with exit 1.
	updated, _ := m.Update(ttyDoneMsg{
		Title:       "eigenmatrix up",
		Args:        []string{"up"},
		ExitCode:    1,
		PausedOnTTY: true,
		Err:         errors.New("exit status 1"),
	})
	m = updated.(Model)

	if !m.ShowRollback {
		t.Fatalf("expected ShowRollback=true when 'up' fails with differing pre-change snapshot")
	}
	if !strings.Contains(m.RollbackDiff, "+ PROXY_NETWORK=matrix-proxy") || !strings.Contains(m.RollbackDiff, "- PROXY_NETWORK=proxy") {
		t.Fatalf("expected rollback diff to show proxy restoration:\n%s", m.RollbackDiff)
	}

	// Verify rendered modal fits cleanly within 80, 90, and 120 cols.
	for _, w := range []int{80, 90, 120} {
		m.Width = w
		view := m.View()
		for idx, line := range strings.Split(view, "\n") {
			if lw := lipgloss.Width(line); lw > w {
				t.Errorf("rollback modal width %d line %d overflowed (%d > %d): %q", w, idx, lw, w, line)
			}
		}
	}

	// Press [z] to roll back config.
	updated, _ = m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'z'}})
	m = updated.(Model)
	if m.ShowRollback {
		t.Fatalf("expected rollback modal closed after [z]")
	}
	gotCfg, _, err := cli.ReadFileIfExists(cfgPath)
	if err != nil || gotCfg != goodCfg {
		t.Fatalf("config.env not restored after [z]:\nwant:\n%s\ngot:\n%s", goodCfg, gotCfg)
	}
	if !strings.Contains(m.Control.StatusNote, "Rolled back config") {
		t.Fatalf("expected confirmation banner after rollback, got %q", m.Control.StatusNote)
	}

	// Subsequent 'up' failure with no differing config does NOT pop up rollback modal.
	updated, _ = m.Update(ttyDoneMsg{
		Title:       "eigenmatrix up",
		Args:        []string{"up"},
		ExitCode:    1,
		PausedOnTTY: true,
		Err:         errors.New("exit status 1"),
	})
	m = updated.(Model)
	if m.ShowRollback {
		t.Fatalf("expected ShowRollback=false when current config already matches latest snapshot")
	}
}

func TestManualRollbackModalBrowsesMultipleSnapshots(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "config.env")
	intPath := filepath.Join(dir, "integrations.env")

	_ = cli.WriteEnvFileAtomic(cfgPath, "MATRIX_SERVER_NAME=example.com\nSYNAPSE_TOPOLOGY=single\n", true)
	_, _, _ = cli.SaveConfigSnapshot(cfgPath, intPath, "first")
	time.Sleep(3 * time.Millisecond)
	_ = cli.WriteEnvFileAtomic(cfgPath, "MATRIX_SERVER_NAME=example.com\nSYNAPSE_TOPOLOGY=balanced\n", false)
	_, _, _ = cli.SaveConfigSnapshot(cfgPath, intPath, "second")
	_ = cli.WriteEnvFileAtomic(cfgPath, "MATRIX_SERVER_NAME=example.com\nSYNAPSE_TOPOLOGY=large\n", false)

	state := &cli.ConfigState{
		Schema:           1,
		ConfigExists:     true,
		Initialised:      true,
		ConfigFile:       cfgPath,
		IntegrationsFile: intPath,
	}
	m := NewWithState(nil, "1.0.0", &cli.SettingsSchema{Schema: 1}, state)
	updated, _ := m.Update(control.OpenRollbackMsg{})
	m = updated.(Model)

	if !m.ShowRollback || len(m.RollbackSnaps) != 2 {
		t.Fatalf("expected rollback modal open with 2 snapshots, open=%v n=%d", m.ShowRollback, len(m.RollbackSnaps))
	}
	if !strings.Contains(m.RollbackDiff, "+ SYNAPSE_TOPOLOGY=balanced") {
		t.Fatalf("expected newest snapshot diff first:\n%s", m.RollbackDiff)
	}

	// Move down to older snapshot ("first") and verify diff updates to "single".
	updated, _ = m.Update(tea.KeyMsg{Type: tea.KeyDown})
	m = updated.(Model)
	if m.RollbackCursor != 1 || !strings.Contains(m.RollbackDiff, "+ SYNAPSE_TOPOLOGY=single") {
		t.Fatalf("expected older snapshot diff after KeyDown, cursor=%d diff:\n%s", m.RollbackCursor, m.RollbackDiff)
	}
}
