package cli

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestActivityLogRingBufferAndConcurrency(t *testing.T) {
	log := NewActivityLog(5)
	var mu sync.Mutex
	changes := 0
	log.SetOnChange(func() {
		mu.Lock()
		changes++
		mu.Unlock()
	})

	// Keep one running entry active while adding more than capacity.
	runningID := log.Start("bg", []string{"status", "--json"})
	var wg sync.WaitGroup
	for i := 0; i < 12; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			id := log.Start("bg", []string{"doctor", "--json"})
			_ = log.Snapshot()
			_ = log.ActiveCount()
			log.Finish(id, 0, nil, "ok", "")
		}(i)
	}
	wg.Wait()

	if got := log.ActiveCount(); got != 1 {
		t.Fatalf("expected active running entry preserved, got ActiveCount=%d", got)
	}
	snap := log.Snapshot()
	if len(snap) > 5 {
		t.Fatalf("expected bounded snapshot <= 5, got %d", len(snap))
	}
	if snap[0].ID != runningID || snap[0].State != "running" {
		t.Fatalf("expected running entry at top of snapshot, got %+v", snap[0])
	}

	// Clear drops finished entries but retains still-running ones.
	log.Clear()
	snap = log.Snapshot()
	if len(snap) != 1 || snap[0].ID != runningID {
		t.Fatalf("expected Clear to retain active running entry only, got %+v", snap)
	}
	log.Finish(runningID, 1, errors.New("boom \x1b]0;PWN\x07"), "err \x1b[31mred\x1b[0m", "line1\n\x1b]52;c;BAD\x07line2")
	snap = log.Snapshot()
	if strings.Contains(snap[0].Summary, "\x1b") || strings.Contains(snap[0].Detail, "\x1b") {
		t.Fatalf("expected ANSI/OSC stripped from activity entry: %+v", snap[0])
	}
	mu.Lock()
	c := changes
	mu.Unlock()
	if c == 0 {
		t.Fatalf("expected onChange callback to be invoked")
	}
}

func TestExecRunnerActivityRedactsSensitiveStdout(t *testing.T) {
	dir := t.TempDir()
	fakeBin := filepath.Join(dir, "fake-em")
	script := `#!/bin/sh
case "$1" in
  invite)
    echo "SUPER_SECRET_INVITE_TOKEN_12345"
    echo "invite failed on stderr" >&2
    exit 1
    ;;
  status)
    echo '{"schema":1,"ready":false}'
    exit 3
    ;;
  *)
    echo "plain failure line" >&2
    exit 2
    ;;
esac
`
	if err := os.WriteFile(fakeBin, []byte(script), 0o755); err != nil {
		t.Fatalf("write fake bin: %v", err)
	}

	r := NewExecRunner()
	r.Bin = fakeBin

	_, err := r.RunText(context.Background(), "invite", "create")
	if err == nil {
		t.Fatalf("expected invite create failure")
	}
	snap := r.Activity().Snapshot()
	if len(snap) != 1 {
		t.Fatalf("expected 1 activity entry, got %d", len(snap))
	}
	if strings.Contains(snap[0].Summary, "SUPER_SECRET_INVITE_TOKEN") || strings.Contains(snap[0].Detail, "SUPER_SECRET_INVITE_TOKEN") {
		t.Fatalf("sensitive invite stdout leaked into activity log: %+v", snap[0])
	}
	if !strings.Contains(snap[0].Summary, "invite failed on stderr") {
		t.Fatalf("expected stderr summary recorded, got %q", snap[0].Summary)
	}

	// Valid JSON with non-zero status code (e.g. status --json exit 3 when degraded)
	// should record cleanly without false error state.
	_, _ = r.RunText(context.Background(), "status", "--json")
	snap = r.Activity().Snapshot()
	if snap[0].State != "ok" || snap[0].ExitCode != 3 {
		t.Fatalf("expected valid JSON exit 3 recorded as ok/json, got %+v", snap[0])
	}
}
