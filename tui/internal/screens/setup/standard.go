package setup

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/guides"
	"eigenmatrix/tui/internal/ui"
)

// SetupExperience selects between the Mode Chooser, 4-screen Standard Setup,
// and the full 9-step Advanced Setup wizard.
type SetupExperience int

const (
	SetupChoose SetupExperience = iota
	SetupStandard
	SetupAdvanced
)

// StandardStep identifies the 4 screens of Standard (Quick) Setup.
type StandardStep int

const (
	StdDomain StandardStep = iota
	StdProxy
	StdWorkload
	StdReview
	StdStepCount
)

var stdStepNames = []string{
	"1. Domain",
	"2. Proxy",
	"3. Workload",
	"4. Launch",
}

// standardDraft holds the quick-setup workload answers used to query
// 'eigenmatrix recommend --json'.
type standardDraft struct {
	EnginePref string // auto | synapse | tuwunel | continuwuity
	UserTier   string // personal (1-10) | group (10-50) | community (50-250) | large (250+)
	NeedMAS    bool
	NeedCalls  bool
	Bridges    string // none | few | many
}

func defaultStandardDraft() standardDraft {
	return standardDraft{
		EnginePref: "auto",
		UserTier:   "personal",
		NeedMAS:    false,
		NeedCalls:  true,
		Bridges:    "none",
	}
}

func (d standardDraft) usersArg() string {
	switch d.UserTier {
	case "group":
		return "30"
	case "community":
		return "120"
	case "large":
		return "350"
	default:
		return "10"
	}
}

func (d standardDraft) federationArg() string {
	switch d.UserTier {
	case "community":
		return "moderate"
	case "large":
		return "heavy"
	default:
		return "light"
	}
}

func (d standardDraft) recommendArgs() []string {
	calls := "false"
	if d.NeedCalls {
		calls = "true"
	}
	mas := "false"
	if d.NeedMAS {
		mas = "true"
	}
	return []string{
		"--homeserver", nonEmpty(d.EnginePref, "auto"),
		"--users", d.usersArg(),
		"--federation", d.federationArg(),
		"--bridges", nonEmpty(d.Bridges, "none"),
		"--calls", calls,
		"--mas", mas,
	}
}

type stackRecommendMsg struct {
	Result *cli.StackRecommendation
	Err    error
}

type proxyRecipeMsg struct {
	Tool    string
	Content string
	Err     error
}

func (m Model) triggerStackRecommendCmd() tea.Cmd {
	c := m.client
	args := m.StdDraft.recommendArgs()
	if c == nil {
		// Deterministic offline fallback when running without a live CLI client (unit tests/demo).
		res := m.localFallbackRecommend()
		return func() tea.Msg { return stackRecommendMsg{Result: res} }
	}
	return func() tea.Msg {
		res, err := c.RecommendStack(context.Background(), args...)
		return stackRecommendMsg{Result: res, Err: err}
	}
}

func (m Model) localFallbackRecommend() *cli.StackRecommendation {
	req := nonEmpty(m.StdDraft.EnginePref, "auto")
	rec := req
	if rec == "auto" {
		if m.StdDraft.NeedMAS || m.StdDraft.UserTier == "community" || m.StdDraft.UserTier == "large" || m.StdDraft.Bridges == "many" {
			rec = "synapse"
		} else {
			rec = "tuwunel"
		}
	}
	isUnraid := m.state != nil && m.state.IsUnraid
	uid, gid := 991, 991
	dataDir := "./data"
	httpP, httpsP := 80, 443
	if isUnraid {
		uid, gid, dataDir, httpP, httpsP = 99, 100, "/mnt/user/appdata/matrix", 18080, 18443
	} else if m.state != nil && m.state.DetectedRunUID > 0 {
		uid, gid = m.state.DetectedRunUID, m.state.DetectedRunGID
	}
	r := &cli.StackRecommendation{
		OK:                    true,
		RequestedHomeserver:   req,
		RecommendedHomeserver: rec,
		Confidence:            "high",
		Hardware: cli.StackHardware{
			CPUs:               4,
			TotalRAMMiB:        8192,
			AvailRAMMiB:        6144,
			CPUSource:          "estimated",
			RAMSource:          "estimated",
			IsUnraid:           isUnraid,
			SuggestedUID:       uid,
			SuggestedGID:       gid,
			SuggestedDataDir:   dataDir,
			SuggestedHTTPPort:  httpP,
			SuggestedHTTPSPort: httpsP,
		},
		RecommendedSettings: map[string]string{
			"HOMESERVER":       rec,
			"SYNAPSE_TOPOLOGY": "standard",
			"AUTH":             "synapse",
			"ENABLE_CALLS":     boolStr(m.StdDraft.NeedCalls),
			"ENABLE_ELEMENT":   "true",
			"ENABLE_WELLKNOWN": "true",
			"RUN_UID":          fmt.Sprintf("%d", uid),
			"RUN_GID":          fmt.Sprintf("%d", gid),
			"DATA_DIR":         dataDir,
		},
	}
	if rec == "synapse" {
		r.HomeserverLabel = "Synapse (Python / PostgreSQL)"
		r.PostgresRequired = true
		switch m.StdDraft.UserTier {
		case "community":
			r.TopologyID, r.TopologyName, r.WorkerCount, r.RequiresRedis = "balanced", "Balanced Community", 6, true
			r.EstRAMMiBMin, r.EstRAMMiBMax, r.EstCPUCores = 3072, 6144, 6
		case "large":
			r.TopologyID, r.TopologyName, r.WorkerCount, r.RequiresRedis = "high-throughput", "High-Throughput", 10, true
			r.EstRAMMiBMin, r.EstRAMMiBMax, r.EstCPUCores = 6144, 12288, 8
		default:
			r.TopologyID, r.TopologyName, r.WorkerCount, r.RequiresRedis = "standard", "Monolithic Standard", 0, false
			r.EstRAMMiBMin, r.EstRAMMiBMax, r.EstCPUCores = 512, 1024, 2
		}
		r.RecommendedSettings["SYNAPSE_TOPOLOGY"] = r.TopologyID
		if m.StdDraft.NeedMAS {
			r.RecommendedSettings["AUTH"] = "mas"
		}
		r.Reasons = []string{fmt.Sprintf("Auto-configured Synapse with topology '%s' (%s) for your selected workload.", r.TopologyID, r.TopologyName)}
	} else {
		if rec == "continuwuity" {
			r.HomeserverLabel = "Continuwuity (Rust / RocksDB)"
		} else {
			r.HomeserverLabel = "Tuwunel (Rust / RocksDB)"
		}
		r.TopologyID = "single-rust"
		r.TopologyName = "Single-Process Rust (Embedded RocksDB)"
		r.PostgresRequired = m.StdDraft.Bridges != "none"
		r.EstRAMMiBMin, r.EstRAMMiBMax, r.EstCPUCores = 128, 384, 1
		r.Reasons = []string{"Lightweight Rust/RocksDB server with native Element X and Element Call support."}
		if m.StdDraft.NeedMAS {
			r.Warnings = []string{"MAS OIDC requires Synapse; built-in authentication will be used instead."}
			r.Confidence = "medium"
		}
	}
	return r
}

func (m *Model) applyStackRecommendation(rec *cli.StackRecommendation) {
	if rec == nil {
		return
	}
	m.StackRec = rec
	m.StackRecErr = ""
	if rec.RecommendedHomeserver != "" {
		m.Values["HOMESERVER"] = rec.RecommendedHomeserver
	}
	if rec.RecommendedHomeserver == "synapse" {
		if topo := rec.TopologyID; topo != "" {
			m.applyPresetSelection(topo)
		}
		if m.StdDraft.NeedMAS {
			m.setEnumValue("_AUTH_MODE", "mas")
		} else {
			m.setEnumValue("_AUTH_MODE", "synapse")
		}
	} else {
		m.applyPresetSelection("standard")
		m.setEnumValue("_AUTH_MODE", "synapse")
	}
	m.Values["ENABLE_CALLS"] = boolStr(m.StdDraft.NeedCalls)
	if m.StdDraft.NeedCalls && m.Values["CALLS_HOST"] == "" && m.Values["MATRIX_SERVER_NAME"] != "" {
		m.Values["CALLS_HOST"] = "rtc." + m.Values["MATRIX_SERVER_NAME"]
	}
	if m.Values["RUN_UID"] == "" && rec.Hardware.SuggestedUID > 0 {
		m.Values["RUN_UID"] = fmt.Sprintf("%d", rec.Hardware.SuggestedUID)
	}
	if m.Values["RUN_GID"] == "" && rec.Hardware.SuggestedGID > 0 {
		m.Values["RUN_GID"] = fmt.Sprintf("%d", rec.Hardware.SuggestedGID)
	}
	if rec.Hardware.IsUnraid && m.Values["DATA_DIR"] == "./data" {
		m.Values["DATA_DIR"] = rec.Hardware.SuggestedDataDir
	}
}

// ---- Mode Chooser navigation & view ----

func (m Model) updateModeChooser(k string) (Model, tea.Cmd) {
	switch k {
	case "up", "k", "down", "j", "left", "right", "h", "l":
		m.ChooseCursor = (m.ChooseCursor + 1) % 2
	case "1":
		m.ChooseCursor = 0
		return m.enterStandardSetup()
	case "2":
		m.ChooseCursor = 1
		m.Experience = SetupAdvanced
		m.Step = StepIdentity
		m.Cursor = 0
		return m, nil
	case "enter", " ":
		if m.ChooseCursor == 0 {
			return m.enterStandardSetup()
		}
		m.Experience = SetupAdvanced
		m.Step = StepIdentity
		m.Cursor = 0
		return m, nil
	}
	return m, nil
}

func (m Model) enterStandardSetup() (Model, tea.Cmd) {
	m.Experience = SetupStandard
	m.StdStep = StdDomain
	m.Cursor = 0
	m.ErrorMsg = ""
	m.LoadingStackRec = true
	return m, m.triggerStackRecommendCmd()
}

func (m Model) renderModeChooser(width int) string {
	header := m.theme.SectionTitle.Render("Welcome to Eigenmatrix — Choose Setup Mode")
	sub := m.theme.Muted.Render("Not sure which homeserver or topology to pick? Standard Setup probes your hardware and configures it for you.")

	opt0Title := "1. Standard Setup (Quick — Recommended)"
	opt0Desc := "   4 fast screens: Domain, Proxy (built-in Traefik v3 or existing NPM/Caddy/nginx), and Scale.\n" +
		"   Probes your CPU, RAM, disk, and OS to auto-configure the best homeserver (or auto-tune\n" +
		"   Synapse, Tuwunel, or Continuwuity if you already have a preference)."
	opt1Title := "2. Advanced Setup (Full — 9 Steps)"
	opt1Desc := "   Full manual control over homeserver engine, storage/UID, reverse proxy, OIDC/MAS,\n" +
		"   8 web clients, calls, 15 chat bridges, bots (Music, Fetchery, Baibot), and Synapse workers."

	var card0, card1 string
	if m.ChooseCursor == 0 {
		card0 = m.theme.RenderCardActive(m.theme.SelectedRow.Render("▸ "+opt0Title)+"\n"+opt0Desc, width)
		card1 = m.theme.RenderCard("  "+opt1Title+"\n"+m.theme.Muted.Render(opt1Desc), width)
	} else {
		card0 = m.theme.RenderCard("  "+opt0Title+"\n"+m.theme.Muted.Render(opt0Desc), width)
		card1 = m.theme.RenderCardActive(m.theme.SelectedRow.Render("▸ "+opt1Title)+"\n"+opt1Desc, width)
	}
	hint := m.theme.Muted.Render("↑/↓ select  •  Enter continue  •  [1] Standard  •  [2] Advanced")
	return strings.Join([]string{header, sub, card0, card1, hint}, "\n\n")
}

// ---- Standard Setup navigation & fields ----

func (m Model) standardFields() []fieldSpec {
	switch m.StdStep {
	case StdDomain:
		uidHint := "991 (Linux default)"
		gidHint := "991"
		if m.state != nil && m.state.IsUnraid {
			uidHint = "99 (Unraid nobody)"
			gidHint = "100 (Unraid users)"
		} else if m.state != nil && m.state.DetectedRunUID > 0 {
			uidHint = fmt.Sprintf("%d (detected)", m.state.DetectedRunUID)
			gidHint = fmt.Sprintf("%d (detected)", m.state.DetectedRunGID)
		}
		return []fieldSpec{
			{Key: "MATRIX_SERVER_NAME", Label: "Your Domain (permanent)", Kind: kindText, GuideKey: "std:domain", Placeholder: "example.com"},
			{Key: "MATRIX_HOMESERVER_HOST", Label: "Homeserver Subdomain", Kind: kindText, GuideKey: "std:domain", Placeholder: "matrix.example.com"},
			{Key: "ELEMENT_HOST", Label: "Element Web Subdomain", Kind: kindText, GuideKey: "std:domain", Placeholder: "element.example.com"},
			{Key: "DATA_DIR", Label: "Data Directory (durable)", Kind: kindText, GuideKey: "std:domain", Placeholder: "./data"},
			{Key: "RUN_UID", Label: "Container UID (non-root)", Kind: kindText, GuideKey: "step:storage", Placeholder: uidHint},
			{Key: "RUN_GID", Label: "Container GID", Kind: kindText, GuideKey: "step:storage", Placeholder: gidHint},
		}
	case StdProxy:
		fields := []fieldSpec{
			{Key: "_PROXY_MODE", Label: "Reverse Proxy Setup", Kind: kindEnum, Options: []string{"bundled", "docker-network", "localhost", "remote-tls"}, GuideKey: "std:proxy"},
		}
		switch m.ProxyMode {
		case ProxyBundled:
			fields = append(fields,
				fieldSpec{Key: "PROXY_ACME_EMAIL", Label: "Let's Encrypt Email", Kind: kindText, GuideKey: "std:proxy", Placeholder: "admin@example.com"},
				fieldSpec{Key: "PROXY_ACME_CHALLENGE", Label: "ACME Challenge", Kind: kindEnum, Options: []string{"http", "tls", "dns"}, GuideKey: "std:proxy"},
			)
			if m.Values["PROXY_ACME_CHALLENGE"] == "dns" {
				fields = append(fields,
					fieldSpec{Key: "PROXY_ACME_DNS_PROVIDER", Label: "Lego DNS Provider", Kind: kindText, GuideKey: "std:proxy", Placeholder: "cloudflare / duckdns / route53"},
				)
			}
			httpPH, httpsPH := "80", "443"
			if m.state != nil && m.state.IsUnraid {
				httpPH, httpsPH = "18080 (Unraid-safe)", "18443 (Unraid-safe)"
			}
			fields = append(fields,
				fieldSpec{Key: "PROXY_HTTP_PORT", Label: "Host HTTP Port", Kind: kindText, GuideKey: "std:proxy", Placeholder: httpPH},
				fieldSpec{Key: "PROXY_HTTPS_PORT", Label: "Host HTTPS Port", Kind: kindText, GuideKey: "std:proxy", Placeholder: httpsPH},
			)
		case ProxyDockerNetwork:
			fields = append(fields,
				fieldSpec{Key: "PROXY_NETWORK", Label: "Docker Proxy Network", Kind: kindText, GuideKey: "std:proxy", Placeholder: "proxy"},
				fieldSpec{Key: "PROXY_CONTAINER", Label: "Proxy Container (optional)", Kind: kindText, GuideKey: "std:proxy", Placeholder: "nginx-proxy-manager"},
				fieldSpec{Key: "PROXY_TLS", Label: "Internal HTTPS (PROXY_TLS)", Kind: kindBool, GuideKey: "std:proxy"},
			)
		case ProxyRemoteTLS:
			fields = append(fields,
				fieldSpec{Key: "BIND_ADDRESS", Label: "Host LAN IPv4", Kind: kindText, GuideKey: "std:proxy", Placeholder: "192.168.1.10"},
				fieldSpec{Key: "PROXY_TLS_NAMES", Label: "Internal Cert SANs", Kind: kindText, GuideKey: "std:proxy", Placeholder: "matrix-host.lan,192.168.1.10"},
			)
		default:
			fields = append(fields,
				fieldSpec{Key: "SYNAPSE_PORT", Label: "Homeserver Port (127.0.0.1)", Kind: kindText, GuideKey: "std:proxy", Placeholder: "8008"},
				fieldSpec{Key: "ELEMENT_PORT", Label: "Element Port (127.0.0.1)", Kind: kindText, GuideKey: "std:proxy", Placeholder: "8080"},
			)
		}
		return fields
	case StdWorkload:
		return []fieldSpec{
			{Key: "_STD_ENGINE", Label: "Homeserver Engine", Kind: kindEnum, Options: []string{"auto", "synapse", "tuwunel", "continuwuity"}, GuideKey: "std:workload"},
			{Key: "_STD_USERS", Label: "Expected Users", Kind: kindEnum, Options: []string{"personal", "group", "community", "large"}, GuideKey: "std:workload"},
			{Key: "_STD_MAS", Label: "Need OIDC / MAS / Workers?", Kind: kindBool, GuideKey: "std:workload"},
			{Key: "_STD_CALLS", Label: "Voice & Video Calls (Element Call)", Kind: kindBool, GuideKey: "std:workload"},
			{Key: "_STD_BRIDGES", Label: "Chat Bridges (WhatsApp/Signal/etc)", Kind: kindEnum, Options: []string{"none", "few", "many"}, GuideKey: "std:workload"},
		}
	}
	return nil
}

func (m Model) updateStandard(k string) (Model, tea.Cmd) {
	if m.ShowRecipeModal {
		return m.updateRecipeModal(k)
	}
	if m.StdStep == StdReview {
		switch k {
		case "enter":
			return m, m.saveFilesCmd(true)
		case "s":
			return m, m.saveFilesCmd(false)
		case "e":
			order := []string{"auto", "synapse", "tuwunel", "continuwuity"}
			idx := 0
			for i, o := range order {
				if o == m.StdDraft.EnginePref {
					idx = i
					break
				}
			}
			m.StdDraft.EnginePref = order[(idx+1)%len(order)]
			m.LoadingStackRec = true
			m.StatusMsg = "Re-computing auto-config for engine: " + m.StdDraft.EnginePref
			return m, m.triggerStackRecommendCmd()
		case "a":
			m.Experience = SetupAdvanced
			m.Step = StepIdentity
			m.Cursor = 0
			m.StatusMsg = "Opened in Advanced Setup — all Standard answers preserved"
			return m, nil
		case "r":
			return m.openRecipeModal()
		case "shift+tab", "p", "esc", "b":
			m.StdStep = StdWorkload
			m.Cursor = 0
			return m, nil
		}
		return m, nil
	}

	fields := m.standardFields()
	switch k {
	case "up", "k":
		if m.Cursor > 0 {
			m.Cursor--
		}
	case "down", "j":
		if m.Cursor < len(fields)-1 {
			m.Cursor++
		}
	case "left", "h":
		return m.cycleStandardField(fields, -1)
	case "right", "l":
		return m.cycleStandardField(fields, 1)
	case " ", "enter":
		return m.activateStandardField(fields)
	case "r":
		if m.StdStep == StdProxy && m.ProxyMode != ProxyBundled {
			return m.openRecipeModal()
		}
	case "a":
		m.Experience = SetupAdvanced
		m.Step = StepIdentity
		m.Cursor = 0
		m.StatusMsg = "Switched to Advanced Setup — all answers preserved"
		return m, nil
	case "tab", "n":
		if m.StdStep < StdStepCount-1 {
			m.StdStep++
			m.Cursor = 0
			m.ErrorMsg = ""
			if m.StdStep == StdReview {
				m.LoadingStackRec = true
				return m, m.triggerStackRecommendCmd()
			}
		}
	case "shift+tab", "p":
		if m.StdStep > 0 {
			m.StdStep--
			m.Cursor = 0
			m.ErrorMsg = ""
		} else {
			m.Experience = SetupChoose
			m.Cursor = 0
		}
	case "esc":
		if m.StdStep > 0 {
			m.StdStep--
			m.Cursor = 0
		} else {
			m.Experience = SetupChoose
		}
	}
	return m, nil
}

func (m Model) cycleStandardField(fields []fieldSpec, dir int) (Model, tea.Cmd) {
	if m.Cursor < 0 || m.Cursor >= len(fields) {
		return m, nil
	}
	f := fields[m.Cursor]
	switch f.Key {
	case "_STD_ENGINE", "_STD_USERS", "_STD_BRIDGES":
		cur := m.getStandardEnumValue(f.Key)
		idx := 0
		for i, o := range f.Options {
			if o == cur {
				idx = i
				break
			}
		}
		next := f.Options[(idx+dir+len(f.Options))%len(f.Options)]
		m.setStandardEnumValue(f.Key, next)
		m.LoadingStackRec = true
		return m, m.triggerStackRecommendCmd()
	case "_STD_MAS":
		m.StdDraft.NeedMAS = !m.StdDraft.NeedMAS
		m.LoadingStackRec = true
		return m, m.triggerStackRecommendCmd()
	case "_STD_CALLS":
		m.StdDraft.NeedCalls = !m.StdDraft.NeedCalls
		m.Values["ENABLE_CALLS"] = boolStr(m.StdDraft.NeedCalls)
		if m.StdDraft.NeedCalls && m.Values["CALLS_HOST"] == "" && m.Values["MATRIX_SERVER_NAME"] != "" {
			m.Values["CALLS_HOST"] = "rtc." + m.Values["MATRIX_SERVER_NAME"]
		}
		m.LoadingStackRec = true
		return m, m.triggerStackRecommendCmd()
	default:
		if f.Kind == kindEnum || f.Kind == kindBool {
			// Reuse standard field cycler on Values/ProxyMode.
			if f.Kind == kindBool {
				if m.Values[f.Key] == "true" {
					m.Values[f.Key] = "false"
				} else {
					m.Values[f.Key] = "true"
				}
			} else {
				cur := m.getEnumValue(f.Key)
				idx := 0
				for i, o := range f.Options {
					if o == cur {
						idx = i
						break
					}
				}
				m.setEnumValue(f.Key, f.Options[(idx+dir+len(f.Options))%len(f.Options)])
				if next := m.standardFields(); m.Cursor >= len(next) && len(next) > 0 {
					m.Cursor = len(next) - 1
				}
			}
		}
	}
	return m, nil
}

func (m Model) activateStandardField(fields []fieldSpec) (Model, tea.Cmd) {
	if m.Cursor < 0 || m.Cursor >= len(fields) {
		return m, nil
	}
	f := fields[m.Cursor]
	if f.Kind == kindBool || f.Kind == kindEnum {
		return m.cycleStandardField(fields, 1)
	}
	if f.Kind == kindText {
		m.Editing = true
		m.EditKey = f.Key
		m.TextInput.Placeholder = f.Placeholder
		v := m.Values[f.Key]
		if v == cli.RedactedSentinel {
			v = ""
		}
		m.TextInput.SetValue(v)
		m.TextInput.CursorEnd()
		m.TextInput.Focus()
		return m, textinput.Blink
	}
	return m, nil
}

func (m Model) getStandardEnumValue(key string) string {
	switch key {
	case "_STD_ENGINE":
		return nonEmpty(m.StdDraft.EnginePref, "auto")
	case "_STD_USERS":
		return nonEmpty(m.StdDraft.UserTier, "personal")
	case "_STD_BRIDGES":
		return nonEmpty(m.StdDraft.Bridges, "none")
	}
	return ""
}

func (m *Model) setStandardEnumValue(key, val string) {
	switch key {
	case "_STD_ENGINE":
		m.StdDraft.EnginePref = val
	case "_STD_USERS":
		m.StdDraft.UserTier = val
	case "_STD_BRIDGES":
		m.StdDraft.Bridges = val
	}
}

func (m Model) renderStandard(width int) string {
	var barItems []string
	for i, name := range stdStepNames {
		if StandardStep(i) == m.StdStep {
			barItems = append(barItems, m.theme.TabActive.Render(name))
		} else {
			barItems = append(barItems, m.theme.TabInactive.Render(name))
		}
	}
	header := m.theme.SectionTitle.Render("Standard Setup (Quick)") + "  " + strings.Join(barItems, " ")

	var parts []string
	parts = append(parts, header)

	if m.StdStep == StdReview {
		parts = append(parts, m.renderStandardReview(width))
	} else {
		fields := m.standardFields()
		// Render fields with special Standard display handling for _STD_* keys.
		parts = append(parts, m.renderStandardFieldList(fields, width))
		if m.StdStep == StdProxy {
			if m.ProxyMode == ProxyBundled {
				parts = append(parts, m.theme.RenderCard(
					m.theme.Subtitle.Render("Built-In Traefik v3 (Automatic Let's Encrypt HTTPS)")+"\n"+
						"  • Runs non-root (RUN_UID), read_only: true, zero docker.sock.\n"+
						"  • Automatically obtains HTTPS certificates for every enabled hostname.\n"+
						"  • On Unraid: use ports 18080/18443 + router port-forward, or DNS-01.", width))
			} else {
				parts = append(parts, m.renderForwardTargets(width))
				parts = append(parts, m.theme.Muted.Render(ui.Truncate("Press [r] for NPM/Caddy/nginx/Traefik Proxy Recipe.", maxInt(20, width))))
			}
		} else if m.StdStep == StdWorkload {
			parts = append(parts, m.renderStandardHardwarePreview(width))
		}
		parts = append(parts, m.theme.Muted.Render(ui.Truncate("Tab: next • Shift+Tab: back • ←/→/Enter: edit • [a] Advanced", maxInt(20, width))))
	}

	return strings.Join(parts, "\n\n")
}

func (m Model) renderStandardFieldList(fields []fieldSpec, width int) string {
	labelW := 34
	if width > 0 && width < 76 {
		labelW = maxInt(20, width/2-4)
	}
	var rows []string
	for i, f := range fields {
		prefix := "  "
		if i == m.Cursor {
			prefix = "▸ "
		}
		var valStr string
		switch f.Key {
		case "_STD_ENGINE":
			lbl := map[string]string{
				"auto":         "Auto (Recommended)",
				"synapse":      "Synapse (Auto-Config)",
				"tuwunel":      "Tuwunel (Auto-Config)",
				"continuwuity": "Continuwuity (Auto-Config)",
			}[m.StdDraft.EnginePref]
			if lbl == "" {
				lbl = "Auto (Recommended)"
			}
			valStr = m.theme.BadgeInfo.Render("◀ " + lbl + " ▶")
		case "_STD_USERS":
			lbl := map[string]string{
				"personal":  "1-10 (Personal / Family)",
				"group":     "10-50 (Small Group)",
				"community": "50-250 (Community)",
				"large":     "250+ (Large Server)",
			}[m.StdDraft.UserTier]
			if lbl == "" {
				lbl = "1-10 (Personal / Family)"
			}
			valStr = m.theme.BadgeInfo.Render("◀ " + lbl + " ▶")
		case "_STD_MAS":
			if m.StdDraft.NeedMAS {
				valStr = m.theme.BadgeOK.Render("[ON]")
			} else {
				valStr = m.theme.BadgeMuted.Render("[off]")
			}
		case "_STD_CALLS":
			if m.StdDraft.NeedCalls {
				valStr = m.theme.BadgeOK.Render("[ON]")
			} else {
				valStr = m.theme.BadgeMuted.Render("[off]")
			}
		case "_STD_BRIDGES":
			valStr = m.theme.BadgeInfo.Render("◀ " + nonEmpty(m.StdDraft.Bridges, "none") + " ▶")
		default:
			valStr = m.displayFieldValue(f, maxInt(16, width-labelW-6))
		}
		line := fmt.Sprintf("%s%-*s %s", prefix, labelW, ui.Truncate(f.Label, labelW), valStr)
		if i == m.Cursor {
			rows = append(rows, m.theme.SelectedRow.Render(line))
		} else {
			rows = append(rows, m.theme.NormalRow.Render(line))
		}
	}
	return strings.Join(rows, "\n")
}

func (m Model) renderStandardHardwarePreview(width int) string {
	if m.LoadingStackRec {
		return m.theme.RenderCard("Probing host CPU, RAM, disk, and OS...", width)
	}
	if m.StackRec == nil {
		return m.theme.RenderCard("Press Tab to compute hardware-tuned recommendation.", width)
	}
	rec := m.StackRec
	osTag := "Linux"
	if rec.Hardware.IsUnraid {
		osTag = fmt.Sprintf("Unraid (UID %d:%d)", rec.Hardware.SuggestedUID, rec.Hardware.SuggestedGID)
	}
	lines := []string{
		m.theme.Subtitle.Render("Live Hardware Probe & Auto-Config Preview"),
		fmt.Sprintf("  Host: %.0f CPU(s)  •  %d MiB RAM (%d MiB avail)  •  %s", rec.Hardware.CPUs, rec.Hardware.TotalRAMMiB, rec.Hardware.AvailRAMMiB, osTag),
		fmt.Sprintf("  Preview: %s  •  %s  •  Est. %d-%d MiB RAM", rec.HomeserverLabel, rec.TopologyName, rec.EstRAMMiBMin, rec.EstRAMMiBMax),
	}
	if rec.RecommendedHomeserver == "tuwunel" || rec.RecommendedHomeserver == "continuwuity" {
		lines = append(lines,
			m.theme.BadgeWarn.Render("  Rust engine tradeoffs:")+" Element X, Calls, Maubot, Sygnal, ntfy, Fetchery/Music bots (manual tokens) work;",
			"  managed bridges, Hookshot, MAS/OIDC/SMTP, Draupnir, Baibot & REST Admin CLI require Synapse.",
		)
	}
	return m.theme.RenderCard(strings.Join(lines, "\n"), width)
}

func (m Model) renderStandardReview(width int) string {
	if m.LoadingStackRec {
		return m.theme.RenderCard("Computing hardware-tuned recommendation...", width)
	}
	rec := m.StackRec
	if rec == nil {
		rec = m.localFallbackRecommend()
	}
	osTag := fmt.Sprintf("Linux (UID %s:%s)", nonEmpty(m.Values["RUN_UID"], fmt.Sprintf("%d", rec.Hardware.SuggestedUID)), nonEmpty(m.Values["RUN_GID"], fmt.Sprintf("%d", rec.Hardware.SuggestedGID)))
	if rec.Hardware.IsUnraid {
		osTag = fmt.Sprintf("Unraid (UID %s:%s)", nonEmpty(m.Values["RUN_UID"], "99"), nonEmpty(m.Values["RUN_GID"], "100"))
	}
	proxySummary := "External (" + m.getEnumValue("_PROXY_MODE") + ")"
	if m.ProxyMode == ProxyBundled {
		proxySummary = fmt.Sprintf("Bundled Traefik v3 (%s, ports %s/%s)",
			nonEmpty(m.Values["PROXY_ACME_CHALLENGE"], "http"),
			nonEmpty(m.Values["PROXY_HTTP_PORT"], "80"),
			nonEmpty(m.Values["PROXY_HTTPS_PORT"], "443"))
	}
	pgLabel := "skipped (embedded RocksDB)"
	if rec.PostgresRequired {
		pgLabel = "bundled PostgreSQL"
	}
	var lines []string
	lines = append(lines,
		m.theme.Subtitle.Render("Detected Hardware & Auto-Configured Stack"),
		fmt.Sprintf("  Hardware:   %.0f CPU(s) • %d MiB RAM (%d MiB avail) • %s", rec.Hardware.CPUs, rec.Hardware.TotalRAMMiB, rec.Hardware.AvailRAMMiB, osTag),
		fmt.Sprintf("  Domain:     %s (%s)", nonEmpty(m.Values["MATRIX_SERVER_NAME"], "(unset — go back to Step 1)"), nonEmpty(m.Values["MATRIX_HOMESERVER_HOST"], "matrix.example.com")),
		fmt.Sprintf("  Engine:     %s  [mode: %s]", rec.HomeserverLabel, nonEmpty(rec.RequestedHomeserver, "auto")),
		fmt.Sprintf("  Topology:   %s (%d workers, Redis=%v, DB=%s)", rec.TopologyName, rec.WorkerCount, rec.RequiresRedis, pgLabel),
		fmt.Sprintf("  Proxy:      %s", proxySummary),
		fmt.Sprintf("  Footprint:  ~%d-%d MiB RAM, ~%.0f CPU(s)  (confidence: %s)", rec.EstRAMMiBMin, rec.EstRAMMiBMax, rec.EstCPUCores, nonEmpty(rec.Confidence, "high")),
	)
	if len(rec.Reasons) > 0 {
		lines = append(lines, "", m.theme.Subtitle.Render("Why we picked this:"))
		for _, r := range rec.Reasons {
			lines = append(lines, "  + "+cli.SanitizeLine(r))
		}
	}
	if rec.RecommendedHomeserver == "tuwunel" || rec.RecommendedHomeserver == "continuwuity" {
		lines = append(lines, "",
			m.theme.BadgeWarn.Render("Rust Engine Limitations (Tuwunel / Continuwuity):"),
			"  • Admin via #admins room (!admin ...); Synapse REST Admin CLI (user/room/stats) unavailable.",
			"  • No managed appservice bridges, double-puppeting, Hookshot webhooks, MAS/OIDC, SMTP, Draupnir, or Baibot.",
			"  • Fetchery Bot & Music Bot work via manual tokens ('eigenmatrix secrets set'); Calls, Maubot, Sygnal & ntfy work natively.",
		)
	}
	if len(rec.Warnings) > 0 {
		lines = append(lines, "", m.theme.BadgeWarn.Render("Notes & Warnings:"))
		for _, w := range rec.Warnings {
			lines = append(lines, "  ! "+cli.SanitizeLine(w))
		}
	}
	card := m.theme.RenderCardActive(strings.Join(lines, "\n"), width)
	actions := m.theme.RenderCard(
		m.theme.SelectedRow.Render("▸ [Enter] Save config.env & Launch ('eigenmatrix up')")+"\n"+
			"  [s] Save config.env only   •   [e] Switch Engine & Re-run Auto-Config (Auto / Synapse / Tuwunel / Continuwuity)\n"+
			"  [a] Customize in Advanced Setup (9 steps, keeps all answers)   •   [r] View Proxy Recipe   •   [Shift+Tab] Back", width)
	return strings.Join([]string{card, actions}, "\n\n")
}

// ---- Proxy Recipe Modal ([r] in Step 3 / Standard Proxy) ----

var proxyRecipeTools = []string{"npm", "caddy", "nginx", "traefik"}

func (m Model) openRecipeModal() (Model, tea.Cmd) {
	m.ShowRecipeModal = true
	if m.RecipeTool == "" {
		m.RecipeTool = "npm"
	}
	m.RecipeScroll = 0
	m.RecipeContent = m.buildLocalProxyRecipe(m.RecipeTool)
	if m.client != nil && m.hasSavedConfig() {
		tool := m.RecipeTool
		c := m.client
		return m, func() tea.Msg {
			out, err := c.ProxyRecipe(context.Background(), tool)
			return proxyRecipeMsg{Tool: tool, Content: out, Err: err}
		}
	}
	return m, nil
}

func (m Model) updateRecipeModal(k string) (Model, tea.Cmd) {
	switch k {
	case "esc", "q", "r":
		m.ShowRecipeModal = false
		return m, nil
	case "up", "k":
		if m.RecipeScroll > 0 {
			m.RecipeScroll--
		}
	case "down", "j":
		m.RecipeScroll++
	case "left", "h", "right", "l", "tab":
		dir := 1
		if k == "left" || k == "h" {
			dir = -1
		}
		idx := 0
		for i, t := range proxyRecipeTools {
			if t == m.RecipeTool {
				idx = i
				break
			}
		}
		m.RecipeTool = proxyRecipeTools[(idx+dir+len(proxyRecipeTools))%len(proxyRecipeTools)]
		m.RecipeScroll = 0
		m.RecipeContent = m.buildLocalProxyRecipe(m.RecipeTool)
		if m.client != nil && m.hasSavedConfig() {
			tool := m.RecipeTool
			c := m.client
			return m, func() tea.Msg {
				out, err := c.ProxyRecipe(context.Background(), tool)
				return proxyRecipeMsg{Tool: tool, Content: out, Err: err}
			}
		}
	case "1", "2", "3", "4":
		idx := int(k[0] - '1')
		if idx >= 0 && idx < len(proxyRecipeTools) {
			m.RecipeTool = proxyRecipeTools[idx]
			m.RecipeScroll = 0
			m.RecipeContent = m.buildLocalProxyRecipe(m.RecipeTool)
		}
	case "w":
		dir := "."
		if m.state != nil && m.state.ConfigFile != "" {
			dir = filepath.Dir(m.state.ConfigFile)
		}
		ext := "txt"
		switch m.RecipeTool {
		case "caddy":
			ext = "Caddyfile"
		case "nginx":
			ext = "conf"
		case "traefik":
			ext = "yml"
		}
		outPath := filepath.Join(dir, fmt.Sprintf("proxy-recipe-%s.%s", m.RecipeTool, ext))
		if err := os.WriteFile(outPath, []byte(m.RecipeContent), 0o600); err != nil {
			m.ErrorMsg = "Could not save recipe: " + err.Error()
		} else {
			m.StatusMsg = "Saved proxy recipe to " + outPath
			m.ErrorMsg = ""
		}
	}
	return m, nil
}

func (m Model) renderRecipeModal(width int) string {
	var tabs []string
	for i, t := range proxyRecipeTools {
		lbl := fmt.Sprintf("[%d] %s", i+1, strings.ToUpper(t))
		if t == m.RecipeTool {
			tabs = append(tabs, m.theme.TabActive.Render(lbl))
		} else {
			tabs = append(tabs, m.theme.TabInactive.Render(lbl))
		}
	}
	header := m.theme.SectionTitle.Render("External Reverse Proxy Recipe") + "  " + strings.Join(tabs, " ")
	lines := strings.Split(strings.TrimRight(cli.SanitizeTerminal(m.RecipeContent), "\n"), "\n")
	maxRows := 18
	if m.RecipeScroll > len(lines)-maxRows {
		m.RecipeScroll = maxInt(0, len(lines)-maxRows)
	}
	end := minInt(len(lines), m.RecipeScroll+maxRows)
	view := strings.Join(lines[m.RecipeScroll:end], "\n")
	card := m.theme.RenderCardActive(view, width)
	footer := m.theme.Muted.Render("←/→ or 1-4: switch proxy  •  ↑/↓: scroll  •  [w] save to file  •  Esc/r: close")
	return strings.Join([]string{header, card, footer}, "\n\n")
}

// buildLocalProxyRecipe generates a live preview from unsaved wizard Values so
// users can inspect their exact NPM / Caddy / nginx / Traefik recipe before saving.
func (m Model) buildLocalProxyRecipe(tool string) string {
	sn := nonEmpty(m.Values["MATRIX_SERVER_NAME"], "example.com")
	hs := nonEmpty(m.Values["MATRIX_HOMESERVER_HOST"], "matrix."+sn)
	el := nonEmpty(m.Values["ELEMENT_HOST"], "element."+sn)
	proj := nonEmpty(m.Values["COMPOSE_PROJECT"], "matrix")
	upload := nonEmpty(m.Values["MAX_UPLOAD_SIZE"], "50M")
	scheme := "http"
	if m.Values["PROXY_TLS"] == "true" {
		scheme = "https"
	}
	type route struct {
		role, host, port string
		wellknown        bool
	}
	routes := []route{
		{role: "homeserver", host: hs, port: nonEmpty(m.Values["SYNAPSE_PORT"], "8008")},
	}
	if m.Values["ENABLE_ELEMENT"] == "true" {
		routes = append(routes, route{role: "element", host: el, port: nonEmpty(m.Values["ELEMENT_PORT"], "8080")})
	}
	if m.Values["ENABLE_WELLKNOWN"] == "true" {
		routes = append(routes, route{role: "wellknown", host: sn, port: nonEmpty(m.Values["WELLKNOWN_PORT"], "8081"), wellknown: true})
	}
	if m.Values["ENABLE_CALLS"] == "true" {
		routes = append(routes, route{role: "calls", host: nonEmpty(m.Values["CALLS_HOST"], "rtc."+sn), port: nonEmpty(m.Values["CALLS_PORT"], "8082")})
	}
	if m.Values["AUTH"] == "mas" && m.Values["HOMESERVER"] == "synapse" {
		routes = append(routes, route{role: "mas", host: nonEmpty(m.Values["MAS_HOST"], "auth."+sn), port: nonEmpty(m.Values["MAS_PORT"], "8085")})
	}
	if m.Values["ENABLE_WEBHOOKS"] == "true" {
		routes = append(routes, route{role: "webhooks", host: nonEmpty(m.Values["WEBHOOKS_HOST"], "hooks."+sn), port: nonEmpty(m.Values["WEBHOOKS_PORT"], "8084")})
	}
	if m.Values["ENABLE_SYGNAL"] == "true" {
		routes = append(routes, route{role: "sygnal", host: nonEmpty(m.Values["SYGNAL_HOST"], "push."+sn), port: nonEmpty(m.Values["SYGNAL_PORT"], "8088")})
	}
	if m.Values["ENABLE_NTFY"] == "true" {
		routes = append(routes, route{role: "ntfy", host: nonEmpty(m.Values["NTFY_HOST"], "ntfy."+sn), port: nonEmpty(m.Values["NTFY_PORT"], "8089")})
	}
	if m.Values["ENABLE_MAUBOT"] == "true" {
		routes = append(routes, route{role: "maubot", host: nonEmpty(m.Values["MAUBOT_HOST"], "maubot."+sn), port: nonEmpty(m.Values["MAUBOT_PORT"], "8090")})
	}
	targetOf := func(role string) string {
		if m.ProxyMode == ProxyDockerNetwork {
			return proj + "-" + role
		}
		bind := nonEmpty(m.Values["BIND_ADDRESS"], "127.0.0.1")
		if bind == "0.0.0.0" {
			return "<HOST_IP>"
		}
		return bind
	}

	var b strings.Builder
	switch tool {
	case "npm":
		fmt.Fprintf(&b, "# Eigenmatrix -> Nginx Proxy Manager (NPM) Checklist (%s)\n", sn)
		if m.ProxyMode == ProxyDockerNetwork {
			fmt.Fprintf(&b, "# Shared Docker Network: %s\n\n", nonEmpty(m.Values["PROXY_NETWORK"], "proxy"))
		} else {
			fmt.Fprintf(&b, "# Host Ports (%s)\n\n", scheme)
		}
		for _, rt := range routes {
			fmt.Fprintf(&b, "--- %s ---\n", rt.role)
			fmt.Fprintf(&b, "Domain: %s  |  Scheme: %s  |  Forward: %s:%s\n", rt.host, scheme, targetOf(rt.role), rt.port)
			if rt.wellknown {
				b.WriteString("Custom Location: /.well-known/matrix/  |  Force SSL: ON\nAdvanced: set_real_ip_from unix:;\n\n")
			} else {
				fmt.Fprintf(&b, "Websockets: ON  |  Block Exploits: OFF  |  Force SSL: ON\nAdvanced: set_real_ip_from unix:; client_max_body_size %s; proxy_read_timeout 600s;\n\n", upload)
			}
		}
	case "caddy":
		fmt.Fprintf(&b, "# Eigenmatrix -> Caddyfile (%s)\n\n", sn)
		for _, rt := range routes {
			if rt.wellknown {
				fmt.Fprintf(&b, "%s {\n    handle /.well-known/matrix/* {\n        reverse_proxy %s://%s:%s\n    }\n}\n\n", rt.host, scheme, targetOf(rt.role), rt.port)
			} else {
				fmt.Fprintf(&b, "%s {\n    reverse_proxy %s://%s:%s {\n        flush_interval -1\n    }\n}\n\n", rt.host, scheme, targetOf(rt.role), rt.port)
			}
		}
	case "nginx":
		fmt.Fprintf(&b, "# Eigenmatrix -> nginx (%s)\n\n", sn)
		for _, rt := range routes {
			loc := "/"
			if rt.wellknown {
				loc = "^~ /.well-known/matrix/"
			}
			wsExtra := ""
			if rt.role == "calls" || rt.role == "ntfy" {
				wsExtra = "        proxy_set_header Upgrade $http_upgrade;\n        proxy_set_header Connection \"upgrade\";\n"
			}
			tlsExtra := ""
			if scheme == "https" {
				tlsExtra = "        proxy_ssl_trusted_certificate /path/to/data/edge/ca.crt;\n        proxy_ssl_verify on;\n"
			}
			fmt.Fprintf(&b, "server {\n    listen 443 ssl;\n    http2 on;\n    server_name %s;\n    client_max_body_size %s;\n    location %s {\n        proxy_pass %s://%s:%s;\n        proxy_http_version 1.1;\n        proxy_set_header Host $host;\n        proxy_set_header X-Forwarded-For $remote_addr;\n        proxy_set_header X-Forwarded-Proto https;\n%s%s        proxy_request_buffering off;\n        proxy_buffering off;\n        proxy_read_timeout 600s;\n        proxy_send_timeout 600s;\n    }\n}\n\n", rt.host, upload, loc, scheme, targetOf(rt.role), rt.port, wsExtra, tlsExtra)
		}
	case "traefik":
		fmt.Fprintf(&b, "# Eigenmatrix -> External Traefik v3 dynamic.yml (%s)\nhttp:\n  routers:\n", sn)
		for _, rt := range routes {
			rule := fmt.Sprintf("Host(`%s`)", rt.host)
			if rt.wellknown {
				rule = fmt.Sprintf("Host(`%s`) && PathPrefix(`/.well-known/matrix/`)", rt.host)
			}
			fmt.Fprintf(&b, "    eigenmatrix-%s:\n      rule: \"%s\"\n      entryPoints: [websecure]\n      service: eigenmatrix-%s\n      tls: { certResolver: letsencrypt }\n", rt.role, rule, rt.role)
		}
		b.WriteString("  services:\n")
		for _, rt := range routes {
			fmt.Fprintf(&b, "    eigenmatrix-%s:\n      loadBalancer:\n        servers:\n          - url: \"%s://%s:%s\"\n", rt.role, scheme, targetOf(rt.role), rt.port)
		}
	}
	return b.String()
}

func (m Model) standardGuideEntry() guides.Entry {
	var e guides.Entry
	if m.Experience == SetupChoose {
		e, _ = guides.Lookup("mode:choose")
		return e
	}
	switch m.StdStep {
	case StdDomain:
		e, _ = guides.Lookup("std:domain")
	case StdProxy:
		e, _ = guides.Lookup("std:proxy")
	case StdWorkload:
		e, _ = guides.Lookup("std:workload")
	case StdReview:
		e, _ = guides.Lookup("std:review")
	default:
		e, _ = guides.Lookup("mode:choose")
	}
	return e
}
