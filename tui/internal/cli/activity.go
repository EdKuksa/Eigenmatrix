package cli

import (
	"strings"
	"sync"
	"time"
)

const (
	defaultActivityCap   = 100
	maxActivitySummary   = 180
	maxActivityDetailLen = 4096
	maxActivityDetailRow = 40
)

// ActivityProvider is an optional interface implemented by CLI clients that
// record live command invocations for the TUI's CLI Activity panel and inspector.
type ActivityProvider interface {
	Activity() *ActivityLog
}

// ActivityEntry describes one CLI command execution initiated by the TUI.
type ActivityEntry struct {
	ID         uint64
	Kind       string // "bg" | "cmd" | "tty"
	Command    string // sanitized display string, e.g. "eigenmatrix status --json"
	Args       []string
	StartedAt  time.Time
	FinishedAt time.Time
	Duration   time.Duration
	State      string // "running" | "ok" | "err"
	ExitCode   int
	Summary    string // single-line sanitized status or error summary
	Detail     string // bounded sanitized multi-line error/stderr excerpt
}

// ActivityLog is a thread-safe bounded history of TUI CLI invocations.
// TTY stdout/stderr is never buffered here, and sensitive subcommands
// (secrets, invite, backup-key) never persist stdout payloads.
type ActivityLog struct {
	mu       sync.Mutex
	maxItems int
	nextID   uint64
	entries  []ActivityEntry
	onChange func()
}

// NewActivityLog allocates a bounded ActivityLog (default capacity 100).
func NewActivityLog(maxItems int) *ActivityLog {
	if maxItems <= 0 {
		maxItems = defaultActivityCap
	}
	return &ActivityLog{
		maxItems: maxItems,
		entries:  make([]ActivityEntry, 0, maxItems),
	}
}

// SetOnChange registers a callback invoked (outside the internal lock) whenever
// an entry starts, finishes, or the log is cleared.
func (l *ActivityLog) SetOnChange(fn func()) {
	if l == nil {
		return
	}
	l.mu.Lock()
	l.onChange = fn
	l.mu.Unlock()
}

func (l *ActivityLog) notify() {
	if l == nil {
		return
	}
	l.mu.Lock()
	fn := l.onChange
	l.mu.Unlock()
	if fn != nil {
		fn()
	}
}

// FormatCommand produces a sanitized single-line display command for args.
func FormatCommand(args []string) string {
	if len(args) == 0 {
		return "eigenmatrix"
	}
	parts := make([]string, 0, len(args)+1)
	parts = append(parts, "eigenmatrix")
	for _, a := range args {
		parts = append(parts, SanitizeLine(a))
	}
	return strings.Join(parts, " ")
}

// IsSensitiveCommand reports whether stdout from args may contain sensitive
// tokens or secrets and must not be persisted in the activity log.
func IsSensitiveCommand(args []string) bool {
	if len(args) == 0 {
		return false
	}
	switch args[0] {
	case "secrets", "invite", "backup-key":
		return true
	default:
		return false
	}
}

// Start records a newly launched CLI invocation and returns its unique ID.
func (l *ActivityLog) Start(kind string, args []string) uint64 {
	if l == nil {
		return 0
	}
	cleanArgs := make([]string, len(args))
	for i, a := range args {
		cleanArgs[i] = SanitizeLine(a)
	}
	l.mu.Lock()
	l.nextID++
	id := l.nextID
	entry := ActivityEntry{
		ID:        id,
		Kind:      kind,
		Command:   FormatCommand(cleanArgs),
		Args:      cleanArgs,
		StartedAt: time.Now(),
		State:     "running",
	}
	l.entries = append(l.entries, entry)
	l.trimLocked()
	l.mu.Unlock()
	l.notify()
	return id
}

// trimLocked evicts the oldest completed entries while above maxItems.
// Active in-flight ("running") entries are never evicted.
func (l *ActivityLog) trimLocked() {
	for len(l.entries) > l.maxItems {
		evicted := false
		for i := range l.entries {
			if l.entries[i].State != "running" {
				l.entries = append(l.entries[:i], l.entries[i+1:]...)
				evicted = true
				break
			}
		}
		if !evicted {
			return
		}
	}
}

// Finish marks an in-flight entry complete with sanitized exit metadata.
func (l *ActivityLog) Finish(id uint64, exitCode int, err error, summary, detail string) {
	if l == nil || id == 0 {
		return
	}
	now := time.Now()
	cleanSummary := clipRunes(SanitizeLine(strings.TrimSpace(summary)), maxActivitySummary)
	cleanDetail := boundDetail(SanitizeTerminal(strings.TrimSpace(detail)))

	l.mu.Lock()
	for i := len(l.entries) - 1; i >= 0; i-- {
		if l.entries[i].ID == id {
			e := &l.entries[i]
			e.FinishedAt = now
			e.Duration = now.Sub(e.StartedAt)
			if e.Duration < 0 {
				e.Duration = 0
			}
			e.ExitCode = exitCode
			if err != nil {
				e.State = "err"
				if cleanSummary == "" {
					cleanSummary = clipRunes(SanitizeLine(err.Error()), maxActivitySummary)
				}
			} else {
				e.State = "ok"
			}
			e.Summary = cleanSummary
			e.Detail = cleanDetail
			break
		}
	}
	l.trimLocked()
	l.mu.Unlock()
	l.notify()
}

// Snapshot returns entries ordered newest-first (running entries first, then most recent finished).
func (l *ActivityLog) Snapshot() []ActivityEntry {
	if l == nil {
		return nil
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	if len(l.entries) == 0 {
		return nil
	}
	out := make([]ActivityEntry, 0, len(l.entries))
	// Running entries newest-first so active work is always at the top.
	for i := len(l.entries) - 1; i >= 0; i-- {
		if l.entries[i].State == "running" {
			out = append(out, cloneActivityEntry(l.entries[i]))
		}
	}
	for i := len(l.entries) - 1; i >= 0; i-- {
		if l.entries[i].State != "running" {
			out = append(out, cloneActivityEntry(l.entries[i]))
		}
	}
	return out
}

// Active returns currently running entries ordered newest-first.
func (l *ActivityLog) Active() []ActivityEntry {
	if l == nil {
		return nil
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	var out []ActivityEntry
	for i := len(l.entries) - 1; i >= 0; i-- {
		if l.entries[i].State == "running" {
			out = append(out, cloneActivityEntry(l.entries[i]))
		}
	}
	return out
}

// ActiveCount returns the number of commands currently executing.
func (l *ActivityLog) ActiveCount() int {
	if l == nil {
		return 0
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	n := 0
	for i := range l.entries {
		if l.entries[i].State == "running" {
			n++
		}
	}
	return n
}

// Clear removes all completed entries while preserving any still-running commands.
func (l *ActivityLog) Clear() {
	if l == nil {
		return
	}
	l.mu.Lock()
	kept := l.entries[:0]
	for _, e := range l.entries {
		if e.State == "running" {
			kept = append(kept, e)
		}
	}
	l.entries = kept
	l.mu.Unlock()
	l.notify()
}

func cloneActivityEntry(e ActivityEntry) ActivityEntry {
	if len(e.Args) > 0 {
		cp := make([]string, len(e.Args))
		copy(cp, e.Args)
		e.Args = cp
	}
	return e
}

func firstNonEmptyLine(s string) string {
	for _, line := range strings.Split(s, "\n") {
		line = strings.TrimSpace(line)
		if line != "" {
			return line
		}
	}
	return ""
}

func clipRunes(s string, max int) string {
	if max <= 0 {
		return ""
	}
	r := []rune(s)
	if len(r) <= max {
		return s
	}
	if max <= 1 {
		return string(r[:max])
	}
	return string(r[:max-1]) + "…"
}

func boundDetail(s string) string {
	if s == "" {
		return ""
	}
	lines := strings.Split(s, "\n")
	if len(lines) > maxActivityDetailRow {
		omitted := len(lines) - maxActivityDetailRow
		lines = append(lines[:maxActivityDetailRow], "... ("+itoa(omitted)+" more lines omitted)")
		s = strings.Join(lines, "\n")
	}
	if len(s) > maxActivityDetailLen {
		s = s[:maxActivityDetailLen] + "\n... (truncated)"
	}
	return s
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var buf [20]byte
	i := len(buf)
	neg := n < 0
	if neg {
		n = -n
	}
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		buf[i] = '-'
	}
	return string(buf[i:])
}
