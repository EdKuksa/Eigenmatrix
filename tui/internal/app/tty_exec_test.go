package app

import (
	"bytes"
	"io"
	"os/exec"
	"strings"
	"testing"

	"eigenmatrix/tui/internal/cli"
)

func TestTTYExecCommandPauseAndLogsHandling(t *testing.T) {
	act := cli.NewActivityLog(10)

	// 1. Failing command on interactive TTY must pause and print recovery prompt.
	var outBuf, errBuf bytes.Buffer
	failCmd := newTTYExecCommand(exec.Command("sh", "-c", "echo 'registry unauthorized' >&2; exit 1"), "Apply Changes", []string{"up"}, false, act)
	failCmd.SetStdin(strings.NewReader("\n"))
	failCmd.SetStdout(&outBuf)
	failCmd.SetStderr(&errBuf)
	failCmd.isInteractiveFn = func(io.Reader) bool { return true }

	err := failCmd.Run()
	if err == nil {
		t.Fatalf("expected error from failing TTY command")
	}
	if !failCmd.pausePrompted {
		t.Fatalf("expected pausePrompted=true on interactive failing command")
	}
	if failCmd.exitCode != 1 {
		t.Fatalf("expected exitCode=1, got %d", failCmd.exitCode)
	}
	if !strings.Contains(errBuf.String(), "registry unauthorized") || !strings.Contains(errBuf.String(), "press Enter to return") {
		t.Fatalf("expected error output and pause prompt on terminal, got:\n%s", errBuf.String())
	}

	// 2. Successful command skips pause when verbose=false, pauses when verbose=true.
	errBuf.Reset()
	okQuiet := newTTYExecCommand(exec.Command("sh", "-c", "exit 0"), "Apply Changes", []string{"up"}, false, act)
	okQuiet.SetStdin(strings.NewReader(""))
	okQuiet.SetStdout(&outBuf)
	okQuiet.SetStderr(&errBuf)
	okQuiet.isInteractiveFn = func(io.Reader) bool { return true }
	if err := okQuiet.Run(); err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if okQuiet.pausePrompted {
		t.Fatalf("did not expect pause on exit 0 when verbose=false")
	}

	errBuf.Reset()
	okVerbose := newTTYExecCommand(exec.Command("sh", "-c", "exit 0"), "Apply Changes", []string{"up"}, true, act)
	okVerbose.SetStdin(strings.NewReader("\n"))
	okVerbose.SetStdout(&outBuf)
	okVerbose.SetStderr(&errBuf)
	okVerbose.isInteractiveFn = func(io.Reader) bool { return true }
	if err := okVerbose.Run(); err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if !okVerbose.pausePrompted || !strings.Contains(errBuf.String(), "Command completed (exit 0)") {
		t.Fatalf("expected pause on exit 0 when verbose=true, got paused=%v stderr=%q", okVerbose.pausePrompted, errBuf.String())
	}

	// 3. 'logs' exited via Ctrl+C (exit 130) is treated as clean exit without pause.
	errBuf.Reset()
	logsCmd := newTTYExecCommand(exec.Command("sh", "-c", "exit 130"), "Logs: synapse", []string{"logs", "synapse"}, true, act)
	logsCmd.SetStdin(strings.NewReader(""))
	logsCmd.SetStdout(&outBuf)
	logsCmd.SetStderr(&errBuf)
	logsCmd.isInteractiveFn = func(io.Reader) bool { return true }
	if err := logsCmd.Run(); err != nil {
		t.Fatalf("expected logs SIGINT exit 130 to be treated as clean nil error, got %v", err)
	}
	if logsCmd.pausePrompted {
		t.Fatalf("logs must not pause after Ctrl+C")
	}

	// 4. Non-interactive stdin must never block even on error.
	nonTTY := newTTYExecCommand(exec.Command("sh", "-c", "exit 2"), "Apply Changes", []string{"up"}, false, act)
	nonTTY.SetStdin(strings.NewReader(""))
	nonTTY.SetStdout(&outBuf)
	nonTTY.SetStderr(&errBuf)
	nonTTY.isInteractiveFn = func(io.Reader) bool { return false }
	if err := nonTTY.Run(); err == nil {
		t.Fatalf("expected exit 2 error")
	}
	if nonTTY.pausePrompted {
		t.Fatalf("non-interactive stdin must not pause")
	}
}
