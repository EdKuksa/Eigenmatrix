package cli

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

var (
	bareEnvRe       = regexp.MustCompile(`^[A-Za-z0-9._/@:+,-]+$`)
	envAssignRe     = regexp.MustCompile(`^([[:space:]]*(?:export[[:space:]]+)?)([A-Za-z_][A-Za-z0-9_]*)=(.*)$`)
	redactAssignRe  = regexp.MustCompile(`^([[:space:]]*#*[[:space:]]*(?:export[[:space:]]+)?)([A-Za-z_][A-Za-z0-9_]*)(\+?=)(.*)$`)
	envKeyRe        = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*$`)
	secretNameRe    = regexp.MustCompile(`(PASSWORD|SECRET|TOKEN|KEY|HASH|PASS)`)
	urlCredRe       = regexp.MustCompile(`://[^/\s'"]+@`)
)

// RedactedSentinel matches the placeholder emitted by 'eigenmatrix config state --json'.
const RedactedSentinel = "<redacted>"

// EnvQuote quotes a value safely for a bash-sourced .env file, matching
// eigenmatrix's env_quote() helper and rejecting control characters/newlines.
func EnvQuote(v string) (string, error) {
	for i := 0; i < len(v); i++ {
		b := v[i]
		if b < 0x20 || b == 0x7f {
			return "", fmt.Errorf("value contains disallowed control character 0x%02x", b)
		}
	}
	if v == "" {
		return `""`, nil
	}
	if bareEnvRe.MatchString(v) {
		return v, nil
	}
	if !strings.ContainsRune(v, '\'') {
		return "'" + v + "'", nil
	}
	var sb strings.Builder
	sb.Grow(len(v) + 8)
	sb.WriteByte('"')
	for i := 0; i < len(v); i++ {
		switch v[i] {
		case '\\', '"', '$', '`':
			sb.WriteByte('\\')
			sb.WriteByte(v[i])
		default:
			sb.WriteByte(v[i])
		}
	}
	sb.WriteByte('"')
	return sb.String(), nil
}

// UpdateOptions configures surgical updating or fresh creation of a .env file.
type UpdateOptions struct {
	Header   string            // Comment header used only when creating a new file
	Order    []string          // Preferred key ordering for newly added settings
	Defaults map[string]string // Default value per key (from SETTINGS_TABLE)
	Redacted map[string]bool   // Keys whose existing values were redacted
	KeepKeys map[string]bool   // Keys to write even when equal to default (e.g. DATA_DIR on fresh setup)
}

// UpdateEnvContent either surgically updates an existing .env file (preserving
// comments, blank lines, LOCAL_* variables, and untouched/redacted entries) or
// renders a clean minimal file when existing is empty.
func UpdateEnvContent(existing string, updates map[string]string, opts UpdateOptions) (string, error) {
	for k := range updates {
		if !envKeyRe.MatchString(k) {
			return "", fmt.Errorf("invalid setting name %q", k)
		}
	}

	if strings.TrimSpace(existing) == "" {
		return renderFreshEnv(updates, opts)
	}

	lines := strings.Split(strings.TrimRight(existing, "\n"), "\n")
	handled := make(map[string]bool, len(updates))
	out := make([]string, 0, len(lines)+len(updates))

	for _, line := range lines {
		m := envAssignRe.FindStringSubmatch(line)
		if m == nil {
			out = append(out, line)
			continue
		}
		prefix, key := m[1], m[2]
		newVal, wantUpdate := updates[key]
		if !wantUpdate {
			out = append(out, line)
			continue
		}
		handled[key] = true

		// Unconditionally preserve the original line whenever the planned value
		// still carries the <redacted> sentinel so real secrets or URL credentials
		// are never overwritten with literal "<redacted>".
		if strings.Contains(newVal, RedactedSentinel) {
			out = append(out, line)
			continue
		}

		// Clearing a value or resetting to its table default removes the line.
		def := opts.Defaults[key]
		if newVal == "" || (newVal == def && !opts.KeepKeys[key]) {
			continue
		}

		q, err := EnvQuote(newVal)
		if err != nil {
			return "", fmt.Errorf("%s: %w", key, err)
		}
		out = append(out, prefix+key+"="+q)
	}

	// Append newly introduced keys in deterministic order.
	remaining := orderedKeys(updates, opts.Order)
	var appended []string
	for _, key := range remaining {
		if handled[key] {
			continue
		}
		val := updates[key]
		if val == "" || strings.Contains(val, RedactedSentinel) {
			continue
		}
		if val == opts.Defaults[key] && !opts.KeepKeys[key] {
			continue
		}
		q, err := EnvQuote(val)
		if err != nil {
			return "", fmt.Errorf("%s: %w", key, err)
		}
		appended = append(appended, key+"="+q)
	}

	if len(appended) > 0 {
		if len(out) > 0 && strings.TrimSpace(out[len(out)-1]) != "" {
			out = append(out, "")
		}
		out = append(out, appended...)
	}

	if len(out) == 0 {
		return "", nil
	}
	return strings.Join(out, "\n") + "\n", nil
}

func renderFreshEnv(values map[string]string, opts UpdateOptions) (string, error) {
	keys := orderedKeys(values, opts.Order)
	var lines []string
	if opts.Header != "" {
		for _, hl := range strings.Split(strings.TrimRight(opts.Header, "\n"), "\n") {
			lines = append(lines, hl)
		}
		lines = append(lines, "")
	}
	count := 0
	for _, key := range keys {
		val := values[key]
		if val == "" || strings.Contains(val, RedactedSentinel) {
			continue
		}
		if val == opts.Defaults[key] && !opts.KeepKeys[key] {
			continue
		}
		q, err := EnvQuote(val)
		if err != nil {
			return "", fmt.Errorf("%s: %w", key, err)
		}
		lines = append(lines, key+"="+q)
		count++
	}
	if count == 0 {
		return "", nil
	}
	return strings.Join(lines, "\n") + "\n", nil
}

func orderedKeys(m map[string]string, order []string) []string {
	seen := make(map[string]bool, len(m))
	out := make([]string, 0, len(m))
	for _, k := range order {
		if _, ok := m[k]; ok && !seen[k] {
			seen[k] = true
			out = append(out, k)
		}
	}
	var rest []string
	for k := range m {
		if !seen[k] {
			rest = append(rest, k)
		}
	}
	sort.Strings(rest)
	return append(out, rest...)
}

// scanRedactState mirrors eigenmatrix's redact_scan_state() quote and
// backslash-continuation state machine across single-quoted ('...'),
// double-quoted ("..."), ANSI-C ($'...'), and unquoted values.
func scanRedactState(q, s string) (nextQ string, cont bool) {
	esc := false
	n := len(s)
	for i := 0; i < n; i++ {
		c := s[i]
		switch q {
		case "'":
			if c == '\'' {
				q = ""
			}
		case "$'":
			if esc {
				esc = false
			} else if c == '\\' {
				esc = true
			} else if c == '\'' {
				q = ""
			}
		case `"`:
			if esc {
				esc = false
			} else if c == '\\' {
				esc = true
			} else if c == '"' {
				q = ""
			}
		default:
			if esc {
				esc = false
			} else if c == '\\' {
				esc = true
			} else if c == '$' && i+1 < n && s[i+1] == '\'' {
				q = "$'"
				i++
			} else if c == '\'' || c == '"' {
				q = string(c)
			} else if c == '#' && (i == 0 || s[i-1] == ' ' || s[i-1] == '\t') {
				return q, q != "" || esc
			}
		}
	}
	return q, q != "" || esc
}

// RedactEnvLines masks secret keys, LOCAL_* variables, += assignments,
// multiline quoted/backslash continuations of redacted values, and URL
// credentials before displaying any diff to the user.
func RedactEnvLines(content string, secretKeys map[string]bool) string {
	if content == "" {
		return ""
	}
	lines := strings.Split(strings.TrimRight(content, "\n"), "\n")
	out := make([]string, 0, len(lines))
	q := ""
	cont := false

	for _, line := range lines {
		if cont {
			q, cont = scanRedactState(q, line)
			continue
		}
		if m := redactAssignRe.FindStringSubmatch(line); m != nil {
			prefix, key, op, val := m[1], m[2], m[3], m[4]
			upper := strings.ToUpper(key)
			if secretKeys[key] ||
				key == "SECRETS_IDENTITY_COMMAND" ||
				key == "SECRETS_LOCKED_COMMAND" ||
				strings.HasPrefix(key, "LOCAL_") ||
				secretNameRe.MatchString(upper) {
				out = append(out, prefix+key+op+RedactedSentinel)
				if !strings.ContainsRune(prefix, '#') {
					q, cont = scanRedactState("", val)
				}
				continue
			}
		}
		out = append(out, urlCredRe.ReplaceAllString(line, "://"+RedactedSentinel+"@"))
	}
	if len(out) == 0 {
		return ""
	}
	return strings.Join(out, "\n") + "\n"
}

// RedactedDiff renders a concise line-by-line redacted diff between old and new env content.
func RedactedDiff(label, oldContent, newContent string, secretKeys map[string]bool) string {
	oldR := RedactEnvLines(oldContent, secretKeys)
	newR := RedactEnvLines(newContent, secretKeys)
	if oldR == newR {
		return fmt.Sprintf("--- %s (no changes)\n", label)
	}
	oldLines := splitNonEmpty(oldR)
	newLines := splitNonEmpty(newR)

	oldSet := make(map[string]int, len(oldLines))
	for _, l := range oldLines {
		oldSet[l]++
	}
	newSet := make(map[string]int, len(newLines))
	for _, l := range newLines {
		newSet[l]++
	}

	var sb strings.Builder
	sb.WriteString(fmt.Sprintf("--- current/%s\n+++ planned/%s\n", label, label))
	remCount := make(map[string]int, len(newSet))
	for k, v := range newSet {
		remCount[k] = v
	}
	for _, l := range oldLines {
		if remCount[l] > 0 {
			remCount[l]--
		} else {
			sb.WriteString("- " + l + "\n")
		}
	}
	addCount := make(map[string]int, len(oldSet))
	for k, v := range oldSet {
		addCount[k] = v
	}
	for _, l := range newLines {
		if addCount[l] > 0 {
			addCount[l]--
		} else {
			sb.WriteString("+ " + l + "\n")
		}
	}
	return sb.String()
}

func splitNonEmpty(s string) []string {
	if s == "" {
		return nil
	}
	return strings.Split(strings.TrimRight(s, "\n"), "\n")
}

// WriteEnvFileAtomic writes content to path with mode 0600, refusing symlinks.
// When mustNotExist is true, it uses os.Link to guarantee non-clobbering creation.
func WriteEnvFileAtomic(path, content string, mustNotExist bool) error {
	if path == "" {
		return errors.New("empty destination path")
	}
	if info, err := os.Lstat(path); err == nil {
		if info.Mode()&os.ModeSymlink != 0 {
			return fmt.Errorf("refusing to write %s: target is a symbolic link", path)
		}
		if !info.Mode().IsRegular() {
			return fmt.Errorf("refusing to write %s: target is not a regular file", path)
		}
		if mustNotExist {
			return fmt.Errorf("%s already exists", path)
		}
	} else if !os.IsNotExist(err) {
		return err
	}

	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".eigenmatrix-env-*.tmp")
	if err != nil {
		return err
	}
	tmpPath := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpPath)
		}
	}()

	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return err
	}
	if _, err := tmp.WriteString(content); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Chmod(tmpPath, 0o600); err != nil {
		return err
	}

	if mustNotExist {
		if err := os.Link(tmpPath, path); err != nil {
			return fmt.Errorf("could not create %s without clobbering: %w", path, err)
		}
		_ = os.Remove(tmpPath)
		cleanup = false
		return nil
	}

	if err := os.Rename(tmpPath, path); err != nil {
		return err
	}
	cleanup = false
	return nil
}

// ReadFileIfExists returns the contents of path, or "" if it does not exist.
// Refuses symlinks and non-regular files (FIFOs, devices, directories).
func ReadFileIfExists(path string) (string, bool, error) {
	if path == "" {
		return "", false, nil
	}
	info, err := os.Lstat(path)
	if err != nil {
		if os.IsNotExist(err) {
			return "", false, nil
		}
		return "", false, err
	}
	if info.Mode()&os.ModeSymlink != 0 {
		return "", false, fmt.Errorf("refusing to read %s: symbolic link", path)
	}
	if !info.Mode().IsRegular() {
		return "", false, fmt.Errorf("refusing to read %s: not a regular file", path)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return "", false, err
	}
	return string(data), true, nil
}

// WebClientMeta describes one of the 8 supported Matrix web clients.
type WebClientMeta struct {
	Name        string
	Label       string
	EnableKey   string
	HostKey     string
	PortKey     string
	DefaultPort string
	DefaultSub  string
	Delivery    string // container | static-bundle
	Tagline     string
}

// KnownWebClients returns the canonical 8 Matrix web clients in display order.
func KnownWebClients() []WebClientMeta {
	return []WebClientMeta{
		{Name: "element", Label: "Element Web", EnableKey: "ENABLE_ELEMENT", HostKey: "ELEMENT_HOST", PortKey: "ELEMENT_PORT", DefaultPort: "8080", DefaultSub: "element", Delivery: "container", Tagline: "Feature-complete flagship Matrix web client"},
		{Name: "hydrogen", Label: "Hydrogen", EnableKey: "ENABLE_HYDROGEN", HostKey: "HYDROGEN_HOST", PortKey: "HYDROGEN_PORT", DefaultPort: "8091", DefaultSub: "hydrogen", Delivery: "container", Tagline: "Ultra-lightweight progressive web client"},
		{Name: "cinny", Label: "Cinny", EnableKey: "ENABLE_CINNY", HostKey: "CINNY_HOST", PortKey: "CINNY_PORT", DefaultPort: "8092", DefaultSub: "cinny", Delivery: "container", Tagline: "Clean, fast modern Matrix web client"},
		{Name: "sable", Label: "Sable", EnableKey: "ENABLE_SABLE", HostKey: "SABLE_HOST", PortKey: "SABLE_PORT", DefaultPort: "8093", DefaultSub: "sable", Delivery: "container", Tagline: "Discord-inspired Matrix web client"},
		{Name: "schildichat", Label: "SchildiChat Web", EnableKey: "ENABLE_SCHILDICHAT", HostKey: "SCHILDICHAT_HOST", PortKey: "SCHILDICHAT_PORT", DefaultPort: "8094", DefaultSub: "schildichat", Delivery: "container", Tagline: "Element fork with classic unified chat list"},
		{Name: "fluffychat", Label: "FluffyChat Web", EnableKey: "ENABLE_FLUFFYCHAT", HostKey: "FLUFFYCHAT_HOST", PortKey: "FLUFFYCHAT_PORT", DefaultPort: "8095", DefaultSub: "fluffychat", Delivery: "container", Tagline: "Friendly Flutter-based Matrix web client"},
		{Name: "commet", Label: "Commet Web", EnableKey: "ENABLE_COMMET", HostKey: "COMMET_HOST", PortKey: "COMMET_PORT", DefaultPort: "8096", DefaultSub: "commet", Delivery: "static-bundle", Tagline: "Minimalist static-bundle Matrix web client"},
		{Name: "wizardchat", Label: "WizardChat", EnableKey: "ENABLE_WIZARDCHAT", HostKey: "WIZARDCHAT_HOST", PortKey: "WIZARDCHAT_PORT", DefaultPort: "8097", DefaultSub: "wizardchat", Delivery: "container", Tagline: "Alternative modern Matrix web client"},
	}
}

// SubdomainCollision records two or more enabled services claiming the same public hostname.
type SubdomainCollision struct {
	Host     string
	Services []string
}

// DetectSubdomainCollisions checks all enabled public-facing services in values
// (homeserver, MAS, all 8 web clients, LiveKit, coturn, Hookshot, Sygnal, ntfy, Maubot)
// and returns every hostname claimed by more than one service.
func DetectSubdomainCollisions(values map[string]string) []SubdomainCollision {
	if len(values) == 0 {
		return nil
	}
	sn := strings.TrimSpace(values["MATRIX_SERVER_NAME"])
	claims := make(map[string][]string)
	add := func(label, rawHost string) {
		h := strings.ToLower(strings.TrimRight(strings.TrimSpace(rawHost), "."))
		if h == "" {
			return
		}
		claims[h] = append(claims[h], label)
	}

	add("Homeserver (MATRIX_HOMESERVER_HOST)", values["MATRIX_HOMESERVER_HOST"])
	if values["AUTH"] == "mas" {
		h := values["MAS_HOST"]
		if h == "" && sn != "" {
			h = "auth." + sn
		}
		add("MAS Auth (MAS_HOST)", h)
	}
	for _, c := range KnownWebClients() {
		if values[c.EnableKey] == "true" {
			h := values[c.HostKey]
			if h == "" && sn != "" {
				h = c.DefaultSub + "." + sn
			}
			add(c.Label+" ("+c.HostKey+")", h)
		}
	}
	if values["ENABLE_CALLS"] == "true" {
		add("Calls/LiveKit (CALLS_HOST)", values["CALLS_HOST"])
	}
	if values["ENABLE_COTURN"] == "true" {
		add("coturn (COTURN_HOST)", values["COTURN_HOST"])
	}
	if values["ENABLE_WEBHOOKS"] == "true" {
		add("Hookshot (WEBHOOKS_HOST)", values["WEBHOOKS_HOST"])
	}
	if values["ENABLE_SYGNAL"] == "true" {
		add("Sygnal (SYGNAL_HOST)", values["SYGNAL_HOST"])
	}
	if values["ENABLE_NTFY"] == "true" {
		add("ntfy (NTFY_HOST)", values["NTFY_HOST"])
	}
	if values["ENABLE_MAUBOT"] == "true" {
		add("Maubot (MAUBOT_HOST)", values["MAUBOT_HOST"])
	}

	var out []SubdomainCollision
	for h, svcs := range claims {
		if len(svcs) > 1 {
			sort.Strings(svcs)
			out = append(out, SubdomainCollision{Host: h, Services: svcs})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Host < out[j].Host })
	return out
}

