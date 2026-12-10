package app

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"syscall"

	"github.com/mattn/go-isatty"

	"eigenmatrix/tui/internal/cli"
)

// ttyExecCommand implements tea.ExecCommand while keeping the real terminal
// stdin/stdout/stderr file descriptors intact (preserving isatty, colors,
// Docker Compose progress bars, and read -rs passphrase prompts).
//
// When a command exits non-zero (or completes cleanly while Verbose mode is ON),
// it pauses on the real terminal before Bubble Tea re-enters alt-screen so the
// user can read and scroll the full output before returning to the TUI.
type ttyExecCommand struct {
	cmd        *exec.Cmd
	title      string
	args       []string
	pauseOnOK  bool
	pauseOnErr bool
	isLogs     bool
	activity   *cli.ActivityLog

	// pausePrompted is set true if the user was shown the real-terminal pause
	// prompt after execution (used by ttyDoneMsg to avoid showing a redundant
	// empty error overlay back inside alt-screen).
	pausePrompted bool
	exitCode      int

	stdin  io.Reader
	stdout io.Writer
	stderr io.Writer

	// isInteractiveFn overrides TTY detection in tests (defaults to isatty).
	isInteractiveFn func(io.Reader) bool
}

func newTTYExecCommand(cmd *exec.Cmd, title string, args []string, verbose bool, activity *cli.ActivityLog) *ttyExecCommand {
	isLogs := len(args) > 0 && args[0] == "logs"
	return &ttyExecCommand{
		cmd:        cmd,
		title:      title,
		args:       append([]string(nil), args...),
		pauseOnOK:  verbose && !isLogs,
		pauseOnErr: !isLogs,
		isLogs:     isLogs,
		activity:   activity,
	}
}

func (c *ttyExecCommand) SetStdin(r io.Reader)  { c.stdin = r }
func (c *ttyExecCommand) SetStdout(w io.Writer) { c.stdout = w }
func (c *ttyExecCommand) SetStderr(w io.Writer) { c.stderr = w }

func (c *ttyExecCommand) isInteractive() bool {
	if c.isInteractiveFn != nil {
		return c.isInteractiveFn(c.stdin)
	}
	f, ok := c.stdin.(*os.File)
	if !ok || f == nil {
		return false
	}
	fd := f.Fd()
	return isatty.IsTerminal(fd) || isatty.IsCygwinTerminal(fd)
}

func (c *ttyExecCommand) Run() error {
	if c.cmd == nil {
		return fmt.Errorf("no command configured")
	}
	c.cmd.Stdin = c.stdin
	c.cmd.Stdout = c.stdout
	c.cmd.Stderr = c.stderr

	out := c.stderr
	if out == nil {
		out = c.stdout
	}
	if out != nil {
		fmt.Fprintf(out, "\n==> Running: %s\n", cli.FormatCommand(c.args))
	}

	actID := c.activity.Start("tty", c.args)
	err := c.cmd.Run()
	exitCode := extractExitCode(err)

	// Exiting 'eigenmatrix logs' with Ctrl+C (SIGINT / exit 130) or SIGTERM (143)
	// is the normal way to stop following logs and must not be flagged as failure.
	if c.isLogs && isInterruptExit(err, exitCode) {
		err = nil
		exitCode = 0
	}
	c.exitCode = exitCode

	if err != nil {
		c.activity.Finish(actID, exitCode, err, fmt.Sprintf("TTY exited %d (output shown on terminal)", exitCode), "")
	} else {
		c.activity.Finish(actID, 0, nil, "TTY completed", "")
	}

	shouldPause := (err != nil && c.pauseOnErr) || (err == nil && c.pauseOnOK)
	if shouldPause && c.isInteractive() && c.stdin != nil {
		c.pausePrompted = true
		if out != nil {
			if err != nil {
				fmt.Fprintf(out, "\n[eigenmatrix] Command failed (exit %d). Review the output above, then press Enter to return to the TUI... ", exitCode)
			} else {
				fmt.Fprintf(out, "\n[eigenmatrix] Command completed (exit 0). Press Enter to return to the TUI... ")
			}
		}
		_, _ = bufio.NewReader(c.stdin).ReadBytes('\n')
	}
	return err
}

func extractExitCode(err error) int {
	if err == nil {
		return 0
	}
	var exitErr *exec.ExitError
	if errors.As(err, &exitErr) {
		code := exitErr.ExitCode()
		if code >= 0 {
			return code
		}
		if ws, ok := exitErr.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
			return 128 + int(ws.Signal())
		}
	}
	return 1
}

func isInterruptExit(err error, exitCode int) bool {
	if err == nil {
		return false
	}
	if exitCode == 130 || exitCode == 143 {
		return true
	}
	var exitErr *exec.ExitError
	if errors.As(err, &exitErr) {
		if ws, ok := exitErr.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
			sig := ws.Signal()
			return sig == syscall.SIGINT || sig == syscall.SIGTERM
		}
	}
	return false
}
