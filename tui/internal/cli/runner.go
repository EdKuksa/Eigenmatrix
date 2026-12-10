package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Client abstracts all calls from the TUI to the eigenmatrix bash CLI.
// All mutations, secrets access, and security checks remain in eigenmatrix itself.
type Client interface {
	Version(ctx context.Context) (*VersionInfo, error)
	SettingsSchema(ctx context.Context) (*SettingsSchema, error)
	ConfigState(ctx context.Context) (*ConfigState, error)
	Status(ctx context.Context) (*StatusReport, error)
	StatusWithStats(ctx context.Context) (*StatusReport, error)
	Doctor(ctx context.Context) (*DoctorReport, error)
	Troubleshoot(ctx context.Context) (*TroubleshootReport, error)
	ConfigPlan(ctx context.Context, diff bool) (*PlanReport, error)
	UpgradeCheck(ctx context.Context) (*UpgradeCheckReport, error)
	UpdateCheck(ctx context.Context) (*UpdateCheckReport, error)
	UpdatePlan(ctx context.Context) (*UpdatePlanReport, error)
	ClientList(ctx context.Context) (*ClientListReport, error)
	BridgeHealth(ctx context.Context) (*BridgeHealthReport, error)
	UserDevices(ctx context.Context, user string) (*UserDevicesReport, error)
	RoomList(ctx context.Context, search string, limit int) (*RoomListReport, error)
	RoomShow(ctx context.Context, roomID string) (*RoomDetailReport, error)
	ReportList(ctx context.Context, limit int) (*ReportListReport, error)
	ReportShow(ctx context.Context, reportID string) (*ReportDetailReport, error)
	MediaList(ctx context.Context, scope, target string, limit int) (*MediaListReport, error)
	FederationList(ctx context.Context, limit int) (*FederationListReport, error)
	FederationShow(ctx context.Context, dest string) (*FederationDetailReport, error)
	ServerStats(ctx context.Context) (*ServerStatsReport, error)
	TopologyList(ctx context.Context) (*TopologyListResult, error)
	TopologyStatus(ctx context.Context) (*TopologyStatusResult, error)
	TopologyRecommend(ctx context.Context, args ...string) (*TopologyRecommendResult, error)
	TopologyDetails(ctx context.Context) (*TopologyDetailsResult, error)
	RecommendStack(ctx context.Context, args ...string) (*StackRecommendation, error)
	ProxyRecipe(ctx context.Context, tool string) (string, error)
	RedisStatus(ctx context.Context) (*RedisStatusResult, error)
	RedisCheck(ctx context.Context) (*RedisCheckResult, error)
	RunText(ctx context.Context, args ...string) (CmdOutput, error)
	InteractiveCmd(args ...string) *exec.Cmd
	ListBackups(backupDir string) ([]BackupArchive, error)
}

// ExecRunner invokes the eigenmatrix CLI binary with EIGENMATRIX_NO_TUI=1.
type ExecRunner struct {
	Bin              string
	ConfigFile       string
	IntegrationsFile string
	Timeout          time.Duration
	activity         *ActivityLog
}

// NewExecRunner creates a runner from environment variables (set by cmd_tui).
func NewExecRunner() *ExecRunner {
	bin := os.Getenv("EIGENMATRIX_BIN")
	if bin == "" {
		bin = "./eigenmatrix"
	}
	return &ExecRunner{
		Bin:              bin,
		ConfigFile:       os.Getenv("EIGENMATRIX_CONFIG"),
		IntegrationsFile: os.Getenv("EIGENMATRIX_INTEGRATIONS"),
		Timeout:          10 * time.Minute,
		activity:         NewActivityLog(defaultActivityCap),
	}
}

// Activity returns the thread-safe CLI invocation log attached to this runner.
func (r *ExecRunner) Activity() *ActivityLog {
	if r == nil {
		return nil
	}
	return r.activity
}

func (r *ExecRunner) baseEnv() []string {
	env := os.Environ()
	filtered := make([]string, 0, len(env)+4)
	for _, kv := range env {
		if strings.HasPrefix(kv, "EIGENMATRIX_NO_TUI=") {
			continue
		}
		if r.ConfigFile != "" && strings.HasPrefix(kv, "EIGENMATRIX_CONFIG=") {
			continue
		}
		if r.IntegrationsFile != "" && strings.HasPrefix(kv, "EIGENMATRIX_INTEGRATIONS=") {
			continue
		}
		filtered = append(filtered, kv)
	}
	filtered = append(filtered, "EIGENMATRIX_NO_TUI=1")
	if r.ConfigFile != "" {
		filtered = append(filtered, "EIGENMATRIX_CONFIG="+r.ConfigFile)
	}
	if r.IntegrationsFile != "" {
		filtered = append(filtered, "EIGENMATRIX_INTEGRATIONS="+r.IntegrationsFile)
	}
	return filtered
}

// InteractiveCmd prepares an exec.Cmd suitable for tea.ExecProcess so the
// real TTY is handed directly to eigenmatrix (for secrets set, up, backup, logs, etc.).
func (r *ExecRunner) InteractiveCmd(args ...string) *exec.Cmd {
	cmd := exec.Command(r.Bin, args...)
	cmd.Env = r.baseEnv()
	return cmd
}

// RunText runs an eigenmatrix subcommand and captures stdout, stderr, and exit code.
func (r *ExecRunner) RunText(ctx context.Context, args ...string) (CmdOutput, error) {
	if r.Timeout > 0 {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, r.Timeout)
		defer cancel()
	}
	actID := r.activity.Start("bg", args)
	cmd := exec.CommandContext(ctx, r.Bin, args...)
	cmd.Env = r.baseEnv()
	var outBuf, errBuf bytes.Buffer
	cmd.Stdout = &outBuf
	cmd.Stderr = &errBuf
	err := cmd.Run()
	res := CmdOutput{
		Stdout: strings.TrimRight(outBuf.String(), "\n"),
		Stderr: strings.TrimRight(errBuf.String(), "\n"),
	}
	if err != nil {
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) {
			res.ExitCode = exitErr.ExitCode()
		} else {
			res.ExitCode = 1
		}
		summary := firstNonEmptyLine(res.Stderr)
		detail := res.Stderr
		if summary == "" && !IsSensitiveCommand(args) && !isJSONCommand(args) {
			summary = firstNonEmptyLine(res.Stdout)
			detail = res.Combined()
		}
		if summary == "" {
			summary = err.Error()
		}
		if detail == "" {
			detail = err.Error()
		}
		// Some JSON subcommands (status --json exit 3 when degraded, doctor --json
		// exit 1 on FAIL) return valid structured JSON on stdout while signaling
		// non-ready state via exit code; note that cleanly in the activity log.
		if isJSONCommand(args) && json.Valid([]byte(strings.TrimSpace(res.Stdout))) && strings.TrimSpace(res.Stderr) == "" {
			r.activity.Finish(actID, res.ExitCode, nil, fmt.Sprintf("json (exit %d)", res.ExitCode), "")
		} else {
			r.activity.Finish(actID, res.ExitCode, err, summary, detail)
		}
		return res, err
	}
	r.activity.Finish(actID, 0, nil, "", "")
	return res, nil
}

func isJSONCommand(args []string) bool {
	for _, a := range args {
		if a == "--json" {
			return true
		}
	}
	return false
}

// runJSON runs a --json subcommand and decodes stdout even when the command
// exits non-zero (e.g., status --json exits 3 when unready; doctor --json exits 1 on FAIL).
func (r *ExecRunner) runJSON(ctx context.Context, dst any, args ...string) error {
	out, err := r.RunText(ctx, args...)
	raw := strings.TrimSpace(out.Stdout)
	if raw == "" {
		if err != nil {
			msg := strings.TrimSpace(out.Stderr)
			if msg == "" {
				msg = err.Error()
			}
			return fmt.Errorf("eigenmatrix %s: %s", strings.Join(args, " "), SanitizeLine(msg))
		}
		return fmt.Errorf("eigenmatrix %s: empty JSON output", strings.Join(args, " "))
	}
	if decErr := json.Unmarshal([]byte(raw), dst); decErr != nil {
		if err != nil {
			return fmt.Errorf("eigenmatrix %s failed (%v): %s", strings.Join(args, " "), err, SanitizeLine(strings.TrimSpace(out.Stderr)))
		}
		return fmt.Errorf("eigenmatrix %s invalid JSON: %w", strings.Join(args, " "), decErr)
	}
	return nil
}

func (r *ExecRunner) Version(ctx context.Context) (*VersionInfo, error) {
	var v VersionInfo
	if err := r.runJSON(ctx, &v, "version", "--json"); err != nil {
		return nil, err
	}
	return &v, nil
}

func (r *ExecRunner) SettingsSchema(ctx context.Context) (*SettingsSchema, error) {
	var s SettingsSchema
	if err := r.runJSON(ctx, &s, "settings", "--json"); err != nil {
		return nil, err
	}
	if s.Schema != 1 {
		return nil, fmt.Errorf("unsupported settings schema version %d", s.Schema)
	}
	SanitizeSettingsSchema(&s)
	return &s, nil
}

func (r *ExecRunner) ConfigState(ctx context.Context) (*ConfigState, error) {
	var s ConfigState
	if err := r.runJSON(ctx, &s, "config", "state", "--json"); err != nil {
		return nil, err
	}
	if s.ConfigValues == nil {
		s.ConfigValues = map[string]string{}
	}
	if s.IntegrationsValues == nil {
		s.IntegrationsValues = map[string]string{}
	}
	return &s, nil
}

func (r *ExecRunner) Status(ctx context.Context) (*StatusReport, error) {
	var s StatusReport
	if err := r.runJSON(ctx, &s, "status", "--json"); err != nil {
		return nil, err
	}
	return &s, nil
}

func (r *ExecRunner) StatusWithStats(ctx context.Context) (*StatusReport, error) {
	var s StatusReport
	if err := r.runJSON(ctx, &s, "status", "--json", "--stats"); err != nil {
		return nil, err
	}
	return &s, nil
}

func (r *ExecRunner) Doctor(ctx context.Context) (*DoctorReport, error) {
	var d DoctorReport
	if err := r.runJSON(ctx, &d, "doctor", "--json"); err != nil {
		return nil, err
	}
	return &d, nil
}

func (r *ExecRunner) Troubleshoot(ctx context.Context) (*TroubleshootReport, error) {
	var tr TroubleshootReport
	if err := r.runJSON(ctx, &tr, "troubleshoot", "--json"); err != nil {
		return nil, err
	}
	return &tr, nil
}

func (r *ExecRunner) ConfigPlan(ctx context.Context, diff bool) (*PlanReport, error) {
	args := []string{"config", "plan", "--json"}
	if diff {
		args = []string{"config", "plan", "--diff", "--json"}
	}
	var p PlanReport
	if err := r.runJSON(ctx, &p, args...); err != nil {
		return nil, err
	}
	return &p, nil
}

func (r *ExecRunner) UpgradeCheck(ctx context.Context) (*UpgradeCheckReport, error) {
	var u UpgradeCheckReport
	if err := r.runJSON(ctx, &u, "upgrade-check", "--json"); err != nil {
		return nil, err
	}
	return &u, nil
}

func (r *ExecRunner) UpdateCheck(ctx context.Context) (*UpdateCheckReport, error) {
	var u UpdateCheckReport
	if err := r.runJSON(ctx, &u, "update", "--check", "--json"); err != nil {
		return nil, err
	}
	return &u, nil
}

func (r *ExecRunner) UpdatePlan(ctx context.Context) (*UpdatePlanReport, error) {
	var u UpdatePlanReport
	if err := r.runJSON(ctx, &u, "update", "--plan", "--json"); err != nil {
		return nil, err
	}
	return &u, nil
}

func (r *ExecRunner) ClientList(ctx context.Context) (*ClientListReport, error) {
	var c ClientListReport
	if err := r.runJSON(ctx, &c, "client", "list", "--json"); err != nil {
		return nil, err
	}
	return &c, nil
}

func (r *ExecRunner) BridgeHealth(ctx context.Context) (*BridgeHealthReport, error) {
	var b BridgeHealthReport
	if err := r.runJSON(ctx, &b, "bridge", "health", "--json"); err != nil {
		return nil, err
	}
	return &b, nil
}

func (r *ExecRunner) UserDevices(ctx context.Context, user string) (*UserDevicesReport, error) {
	if !ValidateUserArg(user) {
		return nil, fmt.Errorf("invalid user argument %q", SanitizeLine(user))
	}
	var u UserDevicesReport
	if err := r.runJSON(ctx, &u, "user", "devices", user, "--json"); err != nil {
		return nil, err
	}
	return &u, nil
}

func (r *ExecRunner) RoomList(ctx context.Context, search string, limit int) (*RoomListReport, error) {
	if limit <= 0 || limit > 1000 {
		limit = 100
	}
	args := []string{"room", "list", "--limit", strconv.Itoa(limit), "--json"}
	search = strings.TrimSpace(search)
	if search != "" {
		if strings.HasPrefix(search, "-") || HasControlChars(search) {
			return nil, fmt.Errorf("search query must not start with '-' or contain control characters")
		}
		args = append(args, "--search", search)
	}
	var rm RoomListReport
	if err := r.runJSON(ctx, &rm, args...); err != nil {
		return nil, err
	}
	return &rm, nil
}

func (r *ExecRunner) RoomShow(ctx context.Context, roomID string) (*RoomDetailReport, error) {
	if !ValidateRoomID(roomID) {
		return nil, fmt.Errorf("invalid room ID %q", SanitizeLine(roomID))
	}
	var rm RoomDetailReport
	if err := r.runJSON(ctx, &rm, "room", "show", roomID, "--json"); err != nil {
		return nil, err
	}
	return &rm, nil
}

func (r *ExecRunner) ReportList(ctx context.Context, limit int) (*ReportListReport, error) {
	if limit <= 0 || limit > 1000 {
		limit = 100
	}
	var rep ReportListReport
	if err := r.runJSON(ctx, &rep, "report", "list", "--limit", strconv.Itoa(limit), "--json"); err != nil {
		return nil, err
	}
	return &rep, nil
}

func (r *ExecRunner) ReportShow(ctx context.Context, reportID string) (*ReportDetailReport, error) {
	if !ValidateReportID(reportID) {
		return nil, fmt.Errorf("invalid report ID %q", SanitizeLine(reportID))
	}
	var rep ReportDetailReport
	if err := r.runJSON(ctx, &rep, "report", "show", reportID, "--json"); err != nil {
		return nil, err
	}
	return &rep, nil
}

func (r *ExecRunner) MediaList(ctx context.Context, scope, target string, limit int) (*MediaListReport, error) {
	if limit <= 0 || limit > 1000 {
		limit = 100
	}
	var flagArg string
	switch scope {
	case "user":
		if !ValidateUserArg(target) {
			return nil, fmt.Errorf("invalid user %q", SanitizeLine(target))
		}
		flagArg = "--user"
	case "room":
		if !ValidateRoomID(target) {
			return nil, fmt.Errorf("invalid room ID %q", SanitizeLine(target))
		}
		flagArg = "--room"
	default:
		return nil, fmt.Errorf("invalid media scope %q (use user or room)", scope)
	}
	var ml MediaListReport
	if err := r.runJSON(ctx, &ml, "media", "list", flagArg, target, "--limit", strconv.Itoa(limit), "--json"); err != nil {
		return nil, err
	}
	return &ml, nil
}

func (r *ExecRunner) FederationList(ctx context.Context, limit int) (*FederationListReport, error) {
	if limit <= 0 || limit > 1000 {
		limit = 100
	}
	var fl FederationListReport
	if err := r.runJSON(ctx, &fl, "federation", "list", "--limit", strconv.Itoa(limit), "--json"); err != nil {
		return nil, err
	}
	return &fl, nil
}

func (r *ExecRunner) FederationShow(ctx context.Context, dest string) (*FederationDetailReport, error) {
	if !ValidateDestination(dest) {
		return nil, fmt.Errorf("invalid destination %q", SanitizeLine(dest))
	}
	var fd FederationDetailReport
	if err := r.runJSON(ctx, &fd, "federation", "show", dest, "--json"); err != nil {
		return nil, err
	}
	return &fd, nil
}

func (r *ExecRunner) ServerStats(ctx context.Context) (*ServerStatsReport, error) {
	var st ServerStatsReport
	if err := r.runJSON(ctx, &st, "stats", "--json"); err != nil {
		return nil, err
	}
	return &st, nil
}

func (r *ExecRunner) TopologyList(ctx context.Context) (*TopologyListResult, error) {
	var res TopologyListResult
	if err := r.runJSON(ctx, &res, "topology", "list", "--json"); err != nil {
		return nil, err
	}
	SanitizeTopologyList(&res)
	if !res.OK && res.Error != "" {
		return nil, fmt.Errorf("topology list: %s", res.Error)
	}
	return &res, nil
}

func (r *ExecRunner) TopologyStatus(ctx context.Context) (*TopologyStatusResult, error) {
	var res TopologyStatusResult
	if err := r.runJSON(ctx, &res, "topology", "status", "--json"); err != nil {
		return nil, err
	}
	SanitizeTopologyStatus(&res)
	if !res.OK && res.Error != "" {
		return nil, fmt.Errorf("topology status: %s", res.Error)
	}
	return &res, nil
}

func (r *ExecRunner) TopologyRecommend(ctx context.Context, args ...string) (*TopologyRecommendResult, error) {
	if err := ValidateTopologyRecommendArgs(args); err != nil {
		return nil, err
	}
	cmdArgs := make([]string, 0, 3+len(args))
	cmdArgs = append(cmdArgs, "topology", "recommend", "--json")
	cmdArgs = append(cmdArgs, args...)
	var res TopologyRecommendResult
	if err := r.runJSON(ctx, &res, cmdArgs...); err != nil {
		return nil, err
	}
	SanitizeTopologyRecommend(&res)
	if !res.OK && res.Error != "" {
		return nil, fmt.Errorf("topology recommend: %s", res.Error)
	}
	return &res, nil
}

func (r *ExecRunner) TopologyDetails(ctx context.Context) (*TopologyDetailsResult, error) {
	var res TopologyDetailsResult
	if err := r.runJSON(ctx, &res, "topology", "details", "--json"); err != nil {
		return nil, err
	}
	SanitizeTopologyDetails(&res)
	if !res.OK && res.Error != "" {
		return nil, fmt.Errorf("topology details: %s", res.Error)
	}
	return &res, nil
}

func (r *ExecRunner) RecommendStack(ctx context.Context, args ...string) (*StackRecommendation, error) {
	cmdArgs := make([]string, 0, len(args)+2)
	cmdArgs = append(cmdArgs, "recommend", "--json")
	cmdArgs = append(cmdArgs, args...)
	var res StackRecommendation
	if err := r.runJSON(ctx, &res, cmdArgs...); err != nil {
		return nil, err
	}
	if !res.OK && res.Error != "" {
		return nil, fmt.Errorf("recommend: %s", SanitizeLine(res.Error))
	}
	return &res, nil
}

func (r *ExecRunner) ProxyRecipe(ctx context.Context, tool string) (string, error) {
	switch tool {
	case "npm", "caddy", "nginx", "traefik":
	default:
		return "", fmt.Errorf("unsupported proxy recipe %q", SanitizeLine(tool))
	}
	out, err := r.RunText(ctx, "proxy", "recipe", tool)
	if err != nil {
		return "", err
	}
	if out.ExitCode != 0 {
		msg := strings.TrimSpace(out.Stderr)
		if msg == "" {
			msg = strings.TrimSpace(out.Stdout)
		}
		return "", fmt.Errorf("proxy recipe %s failed: %s", tool, SanitizeLine(msg))
	}
	return out.Stdout, nil
}

func (r *ExecRunner) RedisStatus(ctx context.Context) (*RedisStatusResult, error) {
	var res RedisStatusResult
	if err := r.runJSON(ctx, &res, "redis", "status", "--json"); err != nil {
		return nil, err
	}
	SanitizeRedisStatus(&res)
	if !res.OK && res.Error != "" {
		return nil, fmt.Errorf("redis status: %s", res.Error)
	}
	return &res, nil
}

func (r *ExecRunner) RedisCheck(ctx context.Context) (*RedisCheckResult, error) {
	var res RedisCheckResult
	if err := r.runJSON(ctx, &res, "redis", "check", "--json"); err != nil {
		return nil, err
	}
	SanitizeRedisCheck(&res)
	return &res, nil
}

// ValidateTopologyRecommendArgs strictly allowlists flags and validates values for 'topology recommend'.
func ValidateTopologyRecommendArgs(args []string) error {
	for i := 0; i < len(args); {
		flag := args[i]
		if HasControlChars(flag) {
			return fmt.Errorf("invalid topology recommend flag %q", SanitizeLine(flag))
		}
		if i+1 >= len(args) {
			return fmt.Errorf("topology recommend flag %q requires a value", SanitizeLine(flag))
		}
		val := args[i+1]
		if HasControlChars(val) || strings.HasPrefix(val, "-") {
			return fmt.Errorf("invalid value %q for %s", SanitizeLine(val), SanitizeLine(flag))
		}
		switch flag {
		case "--users", "--active-users":
			if !ValidatePositiveIntRange(val, 0, 9999999) {
				return fmt.Errorf("%s must be a non-negative integer (got %q)", flag, SanitizeLine(val))
			}
		case "--devices-per-user":
			if !ValidatePositiveIntRange(val, 1, 50) {
				return fmt.Errorf("%s must be 1..50 (got %q)", flag, SanitizeLine(val))
			}
		case "--federation":
			switch val {
			case "none", "light", "moderate", "heavy":
			default:
				return fmt.Errorf("%s must be none|light|moderate|heavy (got %q)", flag, SanitizeLine(val))
			}
		case "--large-rooms", "--bridge-backfill":
			if val != "true" && val != "false" {
				return fmt.Errorf("%s must be true|false (got %q)", flag, SanitizeLine(val))
			}
		case "--bridges":
			switch val {
			case "none", "few", "many":
			default:
				return fmt.Errorf("%s must be none|few|many (got %q)", flag, SanitizeLine(val))
			}
		case "--media":
			switch val {
			case "low", "moderate", "heavy":
			default:
				return fmt.Errorf("%s must be low|moderate|heavy (got %q)", flag, SanitizeLine(val))
			}
		case "--preference":
			switch val {
			case "efficiency", "balanced", "performance":
			default:
				return fmt.Errorf("%s must be efficiency|balanced|performance (got %q)", flag, SanitizeLine(val))
			}
		default:
			return fmt.Errorf("unsupported topology recommend flag %q", SanitizeLine(flag))
		}
		i += 2
	}
	return nil
}

// ValidateTopologySetFlags strictly allowlists flags and validates values for 'topology set'.
func ValidateTopologySetFlags(extra []string) error {
	for i := 0; i < len(extra); {
		flag := extra[i]
		if HasControlChars(flag) {
			return fmt.Errorf("invalid topology set flag %q", SanitizeLine(flag))
		}
		if flag == "--dry-run" {
			i++
			continue
		}
		if i+1 >= len(extra) {
			return fmt.Errorf("topology set flag %q requires a value", SanitizeLine(flag))
		}
		val := extra[i+1]
		if HasControlChars(val) {
			return fmt.Errorf("invalid value %q for %s", SanitizeLine(val), SanitizeLine(flag))
		}
		allowLiteralDash := flag == "--mem-limit" || flag == "--main-mem-limit" || flag == "--cpus"
		if strings.HasPrefix(val, "-") && !(allowLiteralDash && val == "-") {
			return fmt.Errorf("invalid flag-like value %q for %s", SanitizeLine(val), SanitizeLine(flag))
		}
		switch flag {
		case "--generic", "--client":
			if !ValidatePositiveIntRange(val, 0, 8) {
				return fmt.Errorf("%s must be 0..8 (got %q)", flag, SanitizeLine(val))
			}
		case "--fed-reader", "--fed-sender", "--event-persister":
			if !ValidatePositiveIntRange(val, 0, 4) {
				return fmt.Errorf("%s must be 0..4 (got %q)", flag, SanitizeLine(val))
			}
		case "--media", "--appservice", "--background":
			if val != "true" && val != "false" {
				return fmt.Errorf("%s must be true|false (got %q)", flag, SanitizeLine(val))
			}
		case "--redis":
			switch val {
			case "auto", "disabled", "managed", "external":
			default:
				return fmt.Errorf("%s must be auto|disabled|managed|external (got %q)", flag, SanitizeLine(val))
			}
		case "--mem-limit":
			if !ValidateSynapseMemLimit(val, 32) {
				return fmt.Errorf("%s must be '-' or 256m..32g (got %q)", flag, SanitizeLine(val))
			}
		case "--main-mem-limit":
			if !ValidateSynapseMemLimit(val, 64) {
				return fmt.Errorf("%s must be '-' or 256m..64g (got %q)", flag, SanitizeLine(val))
			}
		case "--cpus":
			if !ValidateCPULimit(val) {
				return fmt.Errorf("%s must be '-' or 0.25..32 (got %q)", flag, SanitizeLine(val))
			}
		case "--cp-max":
			if val != "auto" && !ValidatePositiveIntRange(val, 1, 50) {
				return fmt.Errorf("%s must be auto or 1..50 (got %q)", flag, SanitizeLine(val))
			}
		case "--stream-writers":
			switch val {
			case "auto", "main", "offload":
			default:
				return fmt.Errorf("%s must be auto|main|offload (got %q)", flag, SanitizeLine(val))
			}
		default:
			return fmt.Errorf("unsupported topology set flag %q", SanitizeLine(flag))
		}
		i += 2
	}
	return nil
}

// TopologySetArgs validates target and flags and returns CLI arguments for 'eigenmatrix topology set <target> ...'.
func TopologySetArgs(target string, extra ...string) ([]string, error) {
	if !ValidateTopologyTarget(target) {
		return nil, fmt.Errorf("invalid topology target %q", SanitizeLine(target))
	}
	if err := ValidateTopologySetFlags(extra); err != nil {
		return nil, err
	}
	args := make([]string, 0, 3+len(extra))
	args = append(args, "topology", "set", target)
	args = append(args, extra...)
	return args, nil
}

// TopologySaveCustomArgs validates name and returns CLI arguments for 'eigenmatrix topology save-custom <name>'.
func TopologySaveCustomArgs(name string) ([]string, error) {
	if !ValidateTopologyName(name) {
		return nil, fmt.Errorf("invalid custom topology name %q (use a-z, 0-9, '-', '_', max 32 chars)", SanitizeLine(name))
	}
	switch name {
	case "standard", "lightweight", "client", "federation", "media", "bridge", "balanced", "high-throughput", "custom":
		return nil, fmt.Errorf("cannot use reserved preset name %q", name)
	}
	return []string{"topology", "save-custom", name}, nil
}

// TopologyDeleteCustomArgs validates name and returns CLI arguments for 'eigenmatrix topology delete-custom <name>'.
func TopologyDeleteCustomArgs(name string) ([]string, error) {
	if !ValidateTopologyName(name) {
		return nil, fmt.Errorf("invalid custom topology name %q", SanitizeLine(name))
	}
	return []string{"topology", "delete-custom", name}, nil
}

// RedisPurgeDataArgs returns CLI arguments for 'eigenmatrix redis purge-data [--yes]'.
func RedisPurgeDataArgs(yes bool) []string {
	if yes {
		return []string{"redis", "purge-data", "--yes"}
	}
	return []string{"redis", "purge-data"}
}

// ListBackups lists archive files in backupDir without reading their contents.
func (r *ExecRunner) ListBackups(backupDir string) ([]BackupArchive, error) {
	return ListBackupsInDir(backupDir)
}

// ListBackupsInDir lists regular .tar.gz and .tar.gz.age files in backupDir sorted newest-first.
// Refuses a symlinked backupDir, resolves an absolute path, skips non-regular files (symlinks,
// directories, FIFOs, sockets, devices), and rejects filenames starting with '-' or containing control chars.
func ListBackupsInDir(backupDir string) ([]BackupArchive, error) {
	if backupDir == "" {
		return nil, nil
	}
	dirInfo, err := os.Lstat(backupDir)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	if dirInfo.Mode()&os.ModeSymlink != 0 {
		return nil, fmt.Errorf("refusing to list backup directory %s: symbolic link", SanitizeLine(backupDir))
	}
	if !dirInfo.IsDir() {
		return nil, fmt.Errorf("backup directory %s is not a directory", SanitizeLine(backupDir))
	}
	absDir, err := filepath.Abs(backupDir)
	if err != nil {
		return nil, err
	}
	entries, err := os.ReadDir(absDir)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	var out []BackupArchive
	for _, e := range entries {
		if e.IsDir() || e.Type()&os.ModeSymlink != 0 {
			continue
		}
		name := e.Name()
		if strings.HasPrefix(name, "-") || HasControlChars(name) {
			continue
		}
		isEnc := strings.HasSuffix(name, ".tar.gz.age")
		isPlain := strings.HasSuffix(name, ".tar.gz")
		if !isEnc && !isPlain {
			continue
		}
		info, err := e.Info()
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		out = append(out, BackupArchive{
			Name:      name,
			Path:      filepath.Join(absDir, name),
			SizeBytes: info.Size(),
			ModTime:   info.ModTime(),
			Encrypted: isEnc,
		})
	}
	sort.Slice(out, func(i, j int) bool {
		return out[i].ModTime.After(out[j].ModTime)
	})
	return out, nil
}
