package setup

import (
	"context"
	"fmt"
	"os"
	"strings"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/guides"
	"eigenmatrix/tui/internal/ui"
)

// Step identifies the 9 steps of the Guided Setup Wizard.
type Step int

const (
	StepIdentity Step = iota
	StepStorage
	StepProxy
	StepAuth
	StepClients
	StepCalls
	StepBridges
	StepEcosystem
	StepReview
	StepCount
)

var stepNames = []string{
	"1. Identity",
	"2. Storage",
	"3. Proxy",
	"4. Auth",
	"5. Clients",
	"6. Calls",
	"7. Bridges",
	"8. Bots & Scaling",
	"9. Review",
}

// ProxyMode represents the 4 reverse-proxy integration architectures.
type ProxyMode int

const (
	ProxyLocalhost ProxyMode = iota
	ProxyDockerNetwork
	ProxyRemoteTLS
	ProxyBundled
)

// AuthMode represents the 3 sign-in architectures.
type AuthMode int

const (
	AuthSynapse AuthMode = iota
	AuthSynapseOIDC
	AuthMAS
)

// Messages emitted to the root app model.
type RequestTTYMsg struct {
	Title string
	Args  []string
}

type RequestRunCmdMsg struct {
	Title string
	Args  []string
}

type ConfigSavedMsg struct {
	ConfigPath       string
	IntegrationsPath string
	RunUpAfter       bool
	Err              error
}

type ExitSetupMsg struct{}

type preflightResultMsg struct {
	Output string
	Plan   *cli.PlanReport
	Err    error
}

// fieldKind defines interactive field types in wizard steps.
type fieldKind int

const (
	kindText fieldKind = iota
	kindBool
	kindEnum
	kindAction
)

type fieldSpec struct {
	Key         string
	Label       string
	Kind        fieldKind
	Options     []string
	GuideKey    string
	Disabled    bool
	DisableWhy  string
	ActionCmd   []string
	Placeholder string
}

// bridgeSubMode tracks sub-views within StepBridges.
type bridgeSubMode int

const (
	bridgeListView bridgeSubMode = iota
	bridgeEditView
	bridgeGlobalsView
)

// clientSubMode tracks sub-views within StepClients.
type clientSubMode int

const (
	clientListView clientSubMode = iota
	clientEditView
)

// Model implements the 9-step Guided Setup Wizard.
type Model struct {
	client cli.Client
	schema *cli.SettingsSchema
	state  *cli.ConfigState
	theme  ui.Theme

	Step   Step
	Cursor int

	// Experience mode: Mode Chooser, 4-screen Standard Setup, or 9-step Advanced Setup.
	Experience      SetupExperience
	ChooseCursor    int
	StdStep         StandardStep
	StdDraft        standardDraft
	StackRec        *cli.StackRecommendation
	StackRecErr     string
	LoadingStackRec bool

	// External Proxy Recipe modal ([r] in Step 3 / Standard Proxy)
	ShowRecipeModal bool
	RecipeTool      string
	RecipeContent   string
	RecipeScroll    int

	// Working setting values (both config.env and integrations.env keys).
	Values   map[string]string
	Redacted map[string]bool
	Defaults map[string]string
	FileOf   map[string]string

	ProxyMode ProxyMode
	AuthMode  AuthMode
	BackupEnc bool

	// Stashed proxy settings so cycling _PROXY_MODE in Step 3 never wipes
	// user-configured PROXY_NETWORK / PROXY_CONTAINER / PROXY_TLS / BIND_ADDRESS.
	savedProxyNetwork   string
	savedProxyContainer string
	savedProxyDockerTLS string
	savedBindAddress    string

	// Step 5: Web Clients Studio state
	Clients      []cli.WebClientMeta
	ClientSub    clientSubMode
	ClientCursor int
	ActiveClient int
	ClientField  int

	// Step 7: Bridges Studio state
	Bridges      []cli.BridgeMeta
	BridgeSub    bridgeSubMode
	BridgeCursor int
	ActiveBridge int
	SubCursor    int

	// Step 8: Ecosystem & Scaling section toggle (0=Bots/Push/AI, 1=Scaling, Topology & Redis)
	EcoSection       int
	EcoAdvanced      bool
	EcoWorkloadOpen  bool
	WorkloadCursor   int
	Workload         workloadDraft
	Recommend        *cli.TopologyRecommendResult
	RecommendErr     string
	LoadingRecommend bool
	RedisCheckOut    string

	// Text editing state
	Editing   bool
	EditKey   string
	TextInput textinput.Model
	StatusMsg string
	ErrorMsg  string

	// Step 9: Review & Apply state
	ReviewCursor int
	PreflightOut string
	PlanPreview  *cli.PlanReport
	LoadingCheck bool
	CachedDiff   string
}

// New creates a Guided Setup model pre-populated from schema defaults and any existing ConfigState.
func New(client cli.Client, schema *cli.SettingsSchema, state *cli.ConfigState, theme ui.Theme) Model {
	ti := textinput.New()
	ti.CharLimit = 256
	ti.Width = 42

	m := Model{
		client:     client,
		schema:     schema,
		state:      state,
		theme:      theme,
		Experience: SetupAdvanced,
		StdDraft:   defaultStandardDraft(),
		RecipeTool: "npm",
		Values:     make(map[string]string),
		Redacted:   make(map[string]bool),
		Defaults:   make(map[string]string),
		FileOf:     make(map[string]string),
		Clients:    cli.KnownWebClients(),
		Workload:   defaultWorkloadDraft(),
		TextInput:  ti,
	}

	if schema != nil {
		m.Bridges = append([]cli.BridgeMeta(nil), schema.Bridges...)
		for _, s := range schema.Settings {
			m.Defaults[s.Name] = s.Default
			m.FileOf[s.Name] = s.File
			if s.Default != "" && s.Default != "-" {
				m.Values[s.Name] = s.Default
			}
		}
	}
	if len(m.Bridges) == 0 {
		m.Bridges = defaultBridges()
	}

	// Overlay existing config values (already redacted by config state --json).
	if state != nil {
		for _, rk := range state.RedactedKeys {
			m.Redacted[rk] = true
		}
		for k, v := range state.ConfigValues {
			m.Values[k] = v
		}
		for k, v := range state.IntegrationsValues {
			m.Values[k] = v
		}
	}

	// Ensure sensible initial defaults if blank.
	setIfEmpty := func(k, v string) {
		if m.Values[k] == "" {
			m.Values[k] = v
		}
	}
	setIfEmpty("HOMESERVER", "synapse")
	setIfEmpty("PROXY_MODE", "external")
	setIfEmpty("PROXY_ACME_CHALLENGE", "http")
	setIfEmpty("PROXY_HTTP_PORT", "80")
	setIfEmpty("PROXY_HTTPS_PORT", "443")
	setIfEmpty("DATA_DIR", "./data")
	setIfEmpty("BACKUP_DIR", "./backups")
	setIfEmpty("BACKUP_KEEP", "14")
	setIfEmpty("ENABLE_ELEMENT", "true")
	setIfEmpty("ENABLE_WELLKNOWN", "true")
	setIfEmpty("ENABLE_FEDERATION", "true")
	setIfEmpty("REGISTRATION", "closed")
	setIfEmpty("AUTH", "synapse")
	setIfEmpty("BIND_ADDRESS", "127.0.0.1")
	setIfEmpty("SYNAPSE_PORT", "8008")
	setIfEmpty("ELEMENT_PORT", "8080")
	setIfEmpty("WELLKNOWN_PORT", "8081")
	setIfEmpty("BRIDGE_ENCRYPTION", "off")
	setIfEmpty("WEBHOOKS_GITLAB_URL", "https://gitlab.com")
	setIfEmpty("DRAUPNIR_USERNAME", "draupnir")
	setIfEmpty("DRAUPNIR_PROTECT_ALL_JOINED", "true")
	setIfEmpty("DRAUPNIR_AUTOJOIN", "true")
	setIfEmpty("NTFY_AUTH_DEFAULT_ACCESS", "deny-all")
	setIfEmpty("AI_BOT_USERNAME", "ai")
	setIfEmpty("AI_BOT_PROVIDER", "openai")
	setIfEmpty("AI_BOT_MODEL", "gpt-4o-mini")
	setIfEmpty("FETCHERY_BOT_USERNAME", "fetchery")
	setIfEmpty("FETCHERY_BOT_AUTO_JOIN", "false")
	setIfEmpty("FETCHERY_BOT_WEBHOOK_PORT", "8098")
	setIfEmpty("MUSIC_BOT_USERNAME", "musicbot")
	setIfEmpty("MUSIC_BOT_AUTO_ACCEPT_INVITES", "false")
	setIfEmpty("MUSIC_BOT_CACHE_MAX_MB", "1024")
	setIfEmpty("MUSIC_BOT_REQUEST_POLICY", "everyone")
	setIfEmpty("MUSIC_BOT_CONTROL_POLICY", "mods")
	setIfEmpty("SYNAPSE_TOPOLOGY", m.effectiveTopologyID())
	setIfEmpty("SYNAPSE_WORKERS", "0")
	setIfEmpty("SYNAPSE_CLIENT_WORKERS", "0")
	setIfEmpty("SYNAPSE_FEDERATION_READERS", "0")
	setIfEmpty("SYNAPSE_FEDERATION_SENDERS", "0")
	setIfEmpty("SYNAPSE_FEDERATION_SENDER", "false")
	setIfEmpty("SYNAPSE_EVENT_PERSISTERS", "0")
	setIfEmpty("SYNAPSE_MEDIA_WORKER", "false")
	setIfEmpty("SYNAPSE_APPSERVICE_WORKER", "false")
	setIfEmpty("SYNAPSE_BACKGROUND_WORKER", "false")
	setIfEmpty("SYNAPSE_STREAM_WRITERS_MODE", "auto")
	setIfEmpty("SYNAPSE_DB_CP_MIN", "5")
	setIfEmpty("SYNAPSE_DB_CP_MAX", "auto")
	setIfEmpty("REDIS_MODE", "auto")
	setIfEmpty("REDIS_PORT", "6379")
	setIfEmpty("REDIS_DB", "0")
	setIfEmpty("REDIS_TLS", "auto")
	setIfEmpty("VALKEY_PERSISTENCE", "none")
	setIfEmpty("VALKEY_MAXMEMORY", "256m")
	if m.Values["SYNAPSE_TOPOLOGY"] == "custom" {
		m.EcoAdvanced = true
	}

	// Derive initial ProxyMode, AuthMode, BackupEnc from loaded values.
	switch {
	case m.Values["PROXY_MODE"] == "bundled":
		m.ProxyMode = ProxyBundled
	case m.Values["PROXY_NETWORK"] != "":
		m.ProxyMode = ProxyDockerNetwork
	case m.Values["PROXY_TLS"] == "true":
		m.ProxyMode = ProxyRemoteTLS
	default:
		m.ProxyMode = ProxyLocalhost
	}

	switch {
	case m.Values["AUTH"] == "mas":
		m.AuthMode = AuthMAS
	case m.Values["OIDC_ISSUER"] != "":
		m.AuthMode = AuthSynapseOIDC
	default:
		m.AuthMode = AuthSynapse
	}
	m.BackupEnc = m.Values["BACKUP_ENCRYPT_TO"] != ""

	return m
}

// StartFreshChooser opens the Standard vs Advanced entry chooser on fresh installs.
func (m *Model) StartFreshChooser() {
	m.Experience = SetupChoose
	m.ChooseCursor = 0
	m.Cursor = 0
	m.ErrorMsg = ""
	if m.state != nil && m.state.IsUnraid {
		if m.Values["PROXY_HTTP_PORT"] == "80" {
			m.Values["PROXY_HTTP_PORT"] = "18080"
		}
		if m.Values["PROXY_HTTPS_PORT"] == "443" {
			m.Values["PROXY_HTTPS_PORT"] = "18443"
		}
	}
}

func (m Model) isHomeserverLocked() bool {
	return m.state != nil && m.state.HomeserverLocked
}

func (m Model) isRustEngine() bool {
	hs := m.Values["HOMESERVER"]
	return hs == "tuwunel" || hs == "continuwuity"
}

// JumpToStep jumps directly to a wizard step.
func (m *Model) JumpToStep(s Step) {
	if s < 0 || s >= StepCount {
		return
	}
	m.Experience = SetupAdvanced
	m.ShowRecipeModal = false
	m.Step = s
	m.Cursor = 0
	m.Editing = false
	m.ClientSub = clientListView
	m.ClientField = 0
	m.BridgeSub = bridgeListView
	m.SubCursor = 0
	m.EcoWorkloadOpen = false
	m.ErrorMsg = ""
	if s == StepReview {
		m.refreshReviewCache()
	}
}

// RefreshState updates the underlying ConfigState in place without discarding unsaved wizard edits.
func (m *Model) RefreshState(state *cli.ConfigState) {
	if state == nil {
		return
	}
	m.state = state
	if m.Step == StepReview {
		m.refreshReviewCache()
	}
}

func (m *Model) refreshReviewCache() {
	_, _, diffText, err := m.RenderPlannedFiles()
	if err != nil {
		m.CachedDiff = "Diff error: " + err.Error()
		return
	}
	m.CachedDiff = diffText
}

func (m Model) hasSavedConfig() bool {
	return m.state != nil && m.state.ConfigExists
}

// IsEditingText reports whether a text input or sub-modal is currently capturing keystrokes.
func (m Model) IsEditingText() bool {
	return m.Editing || m.EcoWorkloadOpen || m.ShowRecipeModal
}

// SubdomainCollisions returns any duplicate hostnames across all enabled services.
func (m Model) SubdomainCollisions() []cli.SubdomainCollision {
	return cli.DetectSubdomainCollisions(m.Values)
}

// Update handles keyboard input and async messages for the wizard.
func (m Model) Update(msg tea.Msg) (Model, tea.Cmd) {
	switch msg := msg.(type) {
	case preflightResultMsg:
		m.LoadingCheck = false
		m.PlanPreview = msg.Plan
		if msg.Err != nil {
			m.PreflightOut = cli.SanitizeTerminal(msg.Output)
			if m.PreflightOut == "" {
				m.PreflightOut = cli.SanitizeLine(msg.Err.Error())
			}
			m.ErrorMsg = "Check reported issues (see output below)"
		} else {
			m.PreflightOut = cli.SanitizeTerminal(msg.Output)
			m.StatusMsg = "Read-only check completed"
			m.ErrorMsg = ""
		}
		return m, nil

	case topologyRecommendMsg:
		m.LoadingRecommend = false
		if msg.Err != nil {
			m.RecommendErr = cli.SanitizeLine(msg.Err.Error())
		} else if msg.Result != nil {
			m.Recommend = msg.Result
			m.RecommendErr = ""
		}
		return m, nil

	case redisCheckMsg:
		if msg.Err != nil {
			m.RedisCheckOut = "error: " + cli.SanitizeLine(msg.Err.Error())
			m.ErrorMsg = "Redis check failed: " + cli.SanitizeLine(msg.Err.Error())
		} else if msg.Result != nil {
			if msg.Result.OK {
				ver := ""
				if msg.Result.Version != nil {
					ver = *msg.Result.Version + " "
				}
				lat := ""
				if msg.Result.LatencyMS != nil {
					lat = fmt.Sprintf("(%.1fms)", *msg.Result.LatencyMS)
				}
				m.RedisCheckOut = fmt.Sprintf("OK %s%s", ver, lat)
				m.StatusMsg = "External Redis check passed"
				m.ErrorMsg = ""
			} else {
				errTxt := "check failed"
				if msg.Result.Error != nil && *msg.Result.Error != "" {
					errTxt = *msg.Result.Error
				}
				m.RedisCheckOut = "FAIL: " + errTxt
				m.ErrorMsg = "Redis check failed: " + errTxt
			}
		}
		return m, nil

	case stackRecommendMsg:
		m.LoadingStackRec = false
		if msg.Err != nil {
			m.StackRecErr = cli.SanitizeLine(msg.Err.Error())
			m.applyStackRecommendation(m.localFallbackRecommend())
		} else if msg.Result != nil {
			m.applyStackRecommendation(msg.Result)
		}
		return m, nil

	case proxyRecipeMsg:
		if msg.Err == nil && msg.Tool == m.RecipeTool && strings.TrimSpace(msg.Content) != "" {
			m.RecipeContent = msg.Content
		}
		return m, nil

	case tea.KeyMsg:
		if m.Editing {
			return m.updateTextEdit(msg)
		}
		if m.ShowRecipeModal {
			return m.updateRecipeModal(msg.String())
		}
		if m.Experience == SetupChoose {
			return m.updateModeChooser(msg.String())
		}
		if m.Experience == SetupStandard {
			return m.updateStandard(msg.String())
		}
		if m.Step == StepEcosystem && m.EcoSection == 1 && m.EcoWorkloadOpen {
			return m.updateWorkloadProfile(msg.String())
		}
		return m.updateNavigation(msg)
	}
	return m, nil
}

func (m Model) updateTextEdit(msg tea.KeyMsg) (Model, tea.Cmd) {
	switch msg.String() {
	case "enter":
		val := strings.TrimSpace(m.TextInput.Value())
		m.applyEditedValue(m.EditKey, val)
		m.Editing = false
		m.EditKey = ""
		m.TextInput.Blur()
		return m, nil
	case "esc":
		m.Editing = false
		m.EditKey = ""
		m.TextInput.Blur()
		return m, nil
	}
	var cmd tea.Cmd
	m.TextInput, cmd = m.TextInput.Update(msg)
	return m, cmd
}

func (m *Model) applyEditedValue(key, val string) {
	// Never clear a redacted secret via accidental empty Enter or literal <redacted>.
	if m.Redacted[key] {
		if val == "" || strings.Contains(val, cli.RedactedSentinel) {
			m.Values[key] = cli.RedactedSentinel
			m.StatusMsg = "Kept existing redacted value for " + key
			m.ErrorMsg = ""
			return
		}
		delete(m.Redacted, key)
	}
	if strings.Contains(val, cli.RedactedSentinel) {
		m.ErrorMsg = "Value cannot contain literal " + cli.RedactedSentinel
		return
	}

	m.Values[key] = val
	// Smart defaults when MATRIX_SERVER_NAME is entered on fresh setup.
	if key == "MATRIX_SERVER_NAME" && val != "" {
		if m.Values["MATRIX_HOMESERVER_HOST"] == "" {
			m.Values["MATRIX_HOMESERVER_HOST"] = "matrix." + val
		}
		if m.Values["ELEMENT_HOST"] == "" {
			m.Values["ELEMENT_HOST"] = "element." + val
		}
		if m.AuthMode == AuthMAS && m.Values["MAS_HOST"] == "" {
			m.Values["MAS_HOST"] = "auth." + val
		}
	}
	if key == "BACKUP_ENCRYPT_TO" {
		m.BackupEnc = val != ""
	}
	m.ErrorMsg = ""
}

func (m Model) updateNavigation(msg tea.KeyMsg) (Model, tea.Cmd) {
	k := msg.String()

	// Step 5 Web Clients Studio has its own list/edit sub-views.
	if m.Step == StepClients {
		return m.updateClients(k)
	}

	// Step 7 Bridges Studio has its own list/edit/globals sub-views.
	if m.Step == StepBridges {
		return m.updateBridges(k)
	}

	// Step 9 Review has action buttons.
	if m.Step == StepReview {
		return m.updateReview(k)
	}

	fields := m.currentFields()
	switch k {
	case "up", "k":
		if m.Cursor > 0 {
			m.Cursor--
		}
	case "down", "j":
		if m.Cursor < len(fields)-1 {
			m.Cursor++
		}
	case "r":
		if m.Step == StepProxy && m.ProxyMode != ProxyBundled {
			return m.openRecipeModal()
		}
	case "s":
		if m.Step == StepEcosystem {
			if m.isRustEngine() {
				m.StatusMsg = "Single-process Rust engine (" + m.Values["HOMESERVER"] + ") does not use Synapse worker pools"
				return m, nil
			}
			m.EcoSection = (m.EcoSection + 1) % 2
			m.Cursor = 0
			m.EcoWorkloadOpen = false
			m.ErrorMsg = ""
			if m.EcoSection == 1 && m.Recommend == nil {
				return m, m.triggerRecommendIfAvailable()
			}
		}
	case "a":
		if m.Step == StepEcosystem && m.EcoSection == 1 {
			m.EcoAdvanced = !m.EcoAdvanced
			if nextFields := m.currentFields(); m.Cursor >= len(nextFields) && len(nextFields) > 0 {
				m.Cursor = len(nextFields) - 1
			}
			m.ErrorMsg = ""
		}
	case "w":
		if m.Step == StepEcosystem && m.EcoSection == 1 {
			m.EcoWorkloadOpen = !m.EcoWorkloadOpen
			m.WorkloadCursor = 0
			m.ErrorMsg = ""
			if m.EcoWorkloadOpen && m.Recommend == nil {
				return m, m.triggerRecommendIfAvailable()
			}
		}
	case "A":
		if m.Step == StepEcosystem && m.EcoSection == 1 && m.Recommend != nil && m.Recommend.Recommendation.PresetID != "" {
			recID := m.Recommend.Recommendation.PresetID
			m.applyPresetSelection(recID)
			m.StatusMsg = "Applied recommended topology: " + recID
			m.ErrorMsg = ""
		}
	case "t":
		if m.Step == StepEcosystem && m.EcoSection == 1 && m.Values["REDIS_MODE"] == "external" {
			if m.hasSavedConfig() && m.client != nil {
				m.RedisCheckOut = "running 'eigenmatrix redis check --json'..."
				m.StatusMsg = "Testing external Redis connectivity..."
				return m, m.runRedisCheckCmd()
			}
			m.RedisCheckOut = "Save config in Step 9, then run 'eigenmatrix redis check'"
			m.StatusMsg = "Pre-apply hint: save config.env in Step 9 and run 'eigenmatrix redis check'"
			m.ErrorMsg = ""
		}
	case "6":
		if m.Step == StepEcosystem && m.EcoSection == 0 && m.Values["ENABLE_CALLS"] != "true" {
			m.JumpToStep(StepCalls)
			m.StatusMsg = "Enable ENABLE_CALLS (LiveKit) here, then return to Step 8 for Music Bot"
			return m, nil
		}
	case "tab", "n":
		if m.Step < StepCount-1 {
			m.Step++
			m.Cursor = 0
			m.ErrorMsg = ""
			if m.Step == StepReview {
				m.refreshReviewCache()
			}
		}
	case "shift+tab", "p":
		if m.Step > 0 {
			m.Step--
			m.Cursor = 0
			m.ErrorMsg = ""
		}
	case "left", "h":
		m.cycleCurrentField(-1)
	case "right", "l":
		m.cycleCurrentField(1)
	case " ", "enter":
		return m.activateCurrentField()
	case "esc":
		if m.state != nil && m.state.ConfigExists {
			return m, func() tea.Msg { return ExitSetupMsg{} }
		}
	}
	return m, nil
}

func (m *Model) cycleCurrentField(dir int) {
	fields := m.currentFields()
	if m.Cursor < 0 || m.Cursor >= len(fields) {
		return
	}
	f := fields[m.Cursor]
	if f.Disabled {
		m.ErrorMsg = f.DisableWhy
		return
	}
	switch f.Kind {
	case kindBool:
		if f.Key == "_BACKUP_ENC" {
			m.BackupEnc = !m.BackupEnc
			if !m.BackupEnc {
				m.Values["BACKUP_ENCRYPT_TO"] = ""
			}
			return
		}
		if isPerRoleWorkerKey(f.Key) {
			m.ensureCustomForRoleEdit()
		}
		if m.Values[f.Key] == "true" {
			m.Values[f.Key] = "false"
		} else {
			if isPerRoleWorkerKey(f.Key) && m.customRolesFromValues().Total() >= 16 {
				m.ErrorMsg = "Total Synapse workers cannot exceed 16"
				return
			}
			m.Values[f.Key] = "true"
		}
		m.onBoolToggled(f.Key)
	case kindEnum:
		if len(f.Options) == 0 {
			return
		}
		cur := m.getEnumValue(f.Key)
		idx := 0
		for i, o := range f.Options {
			if o == cur {
				idx = i
				break
			}
		}
		idx = (idx + dir + len(f.Options)) % len(f.Options)
		m.setEnumValue(f.Key, f.Options[idx])
		if nextFields := m.currentFields(); m.Cursor >= len(nextFields) && len(nextFields) > 0 {
			m.Cursor = len(nextFields) - 1
		}
	}
}

func (m *Model) onBoolToggled(key string) {
	sn := m.Values["MATRIX_SERVER_NAME"]
	switch key {
	case "ENABLE_CALLS":
		if m.Values[key] == "true" && m.Values["CALLS_HOST"] == "" && sn != "" {
			m.Values["CALLS_HOST"] = "rtc." + sn
		}
		if m.Values[key] != "true" && m.Values["ENABLE_MUSIC_BOT"] == "true" {
			m.Values["ENABLE_MUSIC_BOT"] = "false"
			m.StatusMsg = "Disabled Matrix Music Bot because ENABLE_CALLS was turned off"
		}
	case "ENABLE_COTURN":
		if m.Values[key] == "true" && m.Values["COTURN_HOST"] == "" && sn != "" {
			m.Values["COTURN_HOST"] = "turn." + sn
		}
	case "ENABLE_WEBHOOKS":
		if m.Values[key] == "true" && m.Values["WEBHOOKS_HOST"] == "" && sn != "" {
			m.Values["WEBHOOKS_HOST"] = "hooks." + sn
		}
	case "ENABLE_SYGNAL":
		if m.Values[key] == "true" && m.Values["SYGNAL_HOST"] == "" && sn != "" {
			m.Values["SYGNAL_HOST"] = "push." + sn
		}
	case "ENABLE_NTFY":
		if m.Values[key] == "true" && m.Values["NTFY_HOST"] == "" && sn != "" {
			m.Values["NTFY_HOST"] = "ntfy." + sn
		}
	case "PASSWORDS":
		if m.Values[key] != "true" && m.Values["ENABLE_AI_BOT"] == "true" {
			m.Values["ENABLE_AI_BOT"] = "false"
			m.StatusMsg = "Disabled Baibot because PASSWORDS was turned off"
		}
	case "ENABLE_MAUBOT":
		if m.Values[key] == "true" && m.Values["MAUBOT_HOST"] == "" && sn != "" {
			m.Values["MAUBOT_HOST"] = "maubot." + sn
		}
		if m.Values[key] != "true" && m.Values["ENABLE_FORGEJO_BOT"] == "true" {
			m.Values["ENABLE_FORGEJO_BOT"] = "false"
			m.StatusMsg = "Disabled Forgejo Bot because ENABLE_MAUBOT was turned off"
		}
	case "ENABLE_FORGEJO_BOT":
		if m.Values[key] == "true" {
			m.Values["ENABLE_MAUBOT"] = "true"
			if m.Values["MAUBOT_HOST"] == "" && sn != "" {
				m.Values["MAUBOT_HOST"] = "maubot." + sn
			}
		}
	case "WEBHOOKS_GITHUB", "WEBHOOKS_GITLAB", "WEBHOOKS_JIRA":
		if m.Values[key] == "true" {
			m.Values["ENABLE_WEBHOOKS"] = "true"
			if m.Values["WEBHOOKS_HOST"] == "" && sn != "" {
				m.Values["WEBHOOKS_HOST"] = "hooks." + sn
			}
		}
	}
}

func (m Model) getEnumValue(key string) string {
	switch key {
	case "_PROXY_MODE":
		switch m.ProxyMode {
		case ProxyBundled:
			return "bundled"
		case ProxyDockerNetwork:
			return "docker-network"
		case ProxyRemoteTLS:
			return "remote-tls"
		default:
			return "localhost"
		}
	case "_AUTH_MODE":
		switch m.AuthMode {
		case AuthSynapseOIDC:
			return "synapse+oidc"
		case AuthMAS:
			return "mas"
		default:
			return "synapse"
		}
	case "SYNAPSE_TOPOLOGY":
		return m.effectiveTopologyID()
	default:
		return m.Values[key]
	}
}

func (m *Model) setEnumValue(key, val string) {
	switch key {
	case "_PROXY_MODE":
		// Stash current mode-specific fields before switching so cycling layouts
		// never permanently wipes user-configured proxy values.
		if m.ProxyMode == ProxyDockerNetwork {
			if v := strings.TrimSpace(m.Values["PROXY_NETWORK"]); v != "" {
				m.savedProxyNetwork = v
			}
			if v := strings.TrimSpace(m.Values["PROXY_CONTAINER"]); v != "" {
				m.savedProxyContainer = v
			}
			m.savedProxyDockerTLS = m.Values["PROXY_TLS"]
		} else if m.ProxyMode == ProxyRemoteTLS {
			if v := strings.TrimSpace(m.Values["BIND_ADDRESS"]); v != "" && v != "127.0.0.1" {
				m.savedBindAddress = v
			}
		}

		switch val {
		case "bundled":
			m.ProxyMode = ProxyBundled
			m.Values["PROXY_MODE"] = "bundled"
			m.Values["PROXY_NETWORK"] = ""
			m.Values["PROXY_CONTAINER"] = ""
			m.Values["PROXY_TLS"] = "false"
			if m.Values["PROXY_ACME_CHALLENGE"] == "" {
				m.Values["PROXY_ACME_CHALLENGE"] = "http"
			}
			if m.Values["PROXY_HTTP_PORT"] == "" {
				if m.state != nil && m.state.IsUnraid {
					m.Values["PROXY_HTTP_PORT"] = "18080"
				} else {
					m.Values["PROXY_HTTP_PORT"] = "80"
				}
			}
			if m.Values["PROXY_HTTPS_PORT"] == "" {
				if m.state != nil && m.state.IsUnraid {
					m.Values["PROXY_HTTPS_PORT"] = "18443"
				} else {
					m.Values["PROXY_HTTPS_PORT"] = "443"
				}
			}
		case "docker-network":
			m.ProxyMode = ProxyDockerNetwork
			m.Values["PROXY_MODE"] = "external"
			if m.savedProxyDockerTLS != "" {
				m.Values["PROXY_TLS"] = m.savedProxyDockerTLS
			} else {
				m.Values["PROXY_TLS"] = "false"
			}
			if m.Values["PROXY_NETWORK"] == "" {
				if m.savedProxyNetwork != "" {
					m.Values["PROXY_NETWORK"] = m.savedProxyNetwork
				} else {
					m.Values["PROXY_NETWORK"] = "proxy"
				}
			}
			if m.Values["PROXY_CONTAINER"] == "" && m.savedProxyContainer != "" {
				m.Values["PROXY_CONTAINER"] = m.savedProxyContainer
			}
		case "remote-tls":
			m.ProxyMode = ProxyRemoteTLS
			m.Values["PROXY_MODE"] = "external"
			m.Values["PROXY_NETWORK"] = ""
			m.Values["PROXY_CONTAINER"] = ""
			m.Values["PROXY_TLS"] = "true"
			if (m.Values["BIND_ADDRESS"] == "" || m.Values["BIND_ADDRESS"] == "127.0.0.1") && m.savedBindAddress != "" {
				m.Values["BIND_ADDRESS"] = m.savedBindAddress
			}
		default:
			m.ProxyMode = ProxyLocalhost
			m.Values["PROXY_MODE"] = "external"
			m.Values["PROXY_NETWORK"] = ""
			m.Values["PROXY_CONTAINER"] = ""
			m.Values["PROXY_TLS"] = "false"
			m.Values["BIND_ADDRESS"] = "127.0.0.1"
		}
	case "HOMESERVER":
		m.Values["HOMESERVER"] = val
		if val == "tuwunel" || val == "continuwuity" {
			if m.AuthMode == AuthMAS || m.Values["AUTH"] == "mas" {
				m.AuthMode = AuthSynapse
				m.Values["AUTH"] = "synapse"
				m.StatusMsg = "Switched AUTH to built-in (MAS requires HOMESERVER=synapse)"
			}
			m.applyPresetSelection("standard")
			m.EcoSection = 0
		}
	case "_AUTH_MODE":
		switch val {
		case "synapse+oidc":
			m.AuthMode = AuthSynapseOIDC
			m.Values["AUTH"] = "synapse"
		case "mas":
			m.AuthMode = AuthMAS
			m.Values["AUTH"] = "mas"
			if m.Values["MAS_HOST"] == "" && m.Values["MATRIX_SERVER_NAME"] != "" {
				m.Values["MAS_HOST"] = "auth." + strings.SplitN(m.Values["MATRIX_SERVER_NAME"], ":", 2)[0]
			}
			var disabled []string
			if m.Values["ENABLE_DRAUPNIR"] == "true" {
				m.Values["ENABLE_DRAUPNIR"] = "false"
				disabled = append(disabled, "Draupnir")
			}
			if m.Values["ENABLE_AI_BOT"] == "true" {
				m.Values["ENABLE_AI_BOT"] = "false"
				disabled = append(disabled, "Baibot")
			}
			if m.Values["BRIDGE_EMAIL"] == "true" {
				m.Values["BRIDGE_EMAIL"] = "false"
				disabled = append(disabled, "Email (Postmoogle)")
			}
			if len(disabled) > 0 {
				m.StatusMsg = "Disabled " + strings.Join(disabled, ", ") + " (not supported with AUTH=mas)"
			}
		default:
			m.AuthMode = AuthSynapse
			m.Values["AUTH"] = "synapse"
		}
	case "SYNAPSE_TOPOLOGY":
		m.applyPresetSelection(val)
		m.ErrorMsg = ""
	default:
		if isPerRoleWorkerKey(key) {
			m.ensureCustomForRoleEdit()
			prev := m.Values[key]
			m.Values[key] = val
			if m.customRolesFromValues().Total() > 16 {
				m.Values[key] = prev
				m.ErrorMsg = "Total Synapse workers cannot exceed 16"
				return
			}
			m.ErrorMsg = ""
			return
		}
		m.Values[key] = val
	}
}

func (m Model) activateCurrentField() (Model, tea.Cmd) {
	fields := m.currentFields()
	if m.Cursor < 0 || m.Cursor >= len(fields) {
		return m, nil
	}
	f := fields[m.Cursor]
	if f.Disabled {
		m.ErrorMsg = f.DisableWhy
		return m, nil
	}
	switch f.Kind {
	case kindBool, kindEnum:
		m.cycleCurrentField(1)
		return m, nil
	case kindText:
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
	case kindAction:
		args := append([]string(nil), f.ActionCmd...)
		title := f.Label
		return m, func() tea.Msg {
			return RequestTTYMsg{Title: title, Args: args}
		}
	}
	return m, nil
}

// ---- Step 5: Web Clients Studio navigation ----

func (m Model) updateClients(k string) (Model, tea.Cmd) {
	switch m.ClientSub {
	case clientListView:
		switch k {
		case "up", "k":
			if m.ClientCursor > 0 {
				m.ClientCursor--
			}
		case "down", "j":
			if m.ClientCursor < len(m.Clients)-1 {
				m.ClientCursor++
			}
		case " ":
			if m.ClientCursor >= 0 && m.ClientCursor < len(m.Clients) {
				c := m.Clients[m.ClientCursor]
				if m.Values[c.EnableKey] == "true" {
					m.Values[c.EnableKey] = "false"
				} else {
					m.Values[c.EnableKey] = "true"
					if m.Values[c.HostKey] == "" && m.Values["MATRIX_SERVER_NAME"] != "" {
						m.Values[c.HostKey] = c.DefaultSub + "." + m.Values["MATRIX_SERVER_NAME"]
					}
					if m.Values[c.PortKey] == "" {
						m.Values[c.PortKey] = c.DefaultPort
					}
				}
				m.ErrorMsg = ""
			}
		case "enter":
			if m.ClientCursor >= 0 && m.ClientCursor < len(m.Clients) {
				m.ActiveClient = m.ClientCursor
				m.ClientSub = clientEditView
				m.ClientField = 0
				m.ErrorMsg = ""
			}
		case "tab", "n":
			m.Step = StepCalls
			m.Cursor = 0
			m.ErrorMsg = ""
		case "shift+tab", "p":
			m.Step = StepAuth
			m.Cursor = 0
			m.ErrorMsg = ""
		case "esc":
			if m.state != nil && m.state.ConfigExists {
				return m, func() tea.Msg { return ExitSetupMsg{} }
			}
		}
		return m, nil

	case clientEditView:
		fields := m.clientEditFields(m.Clients[m.ActiveClient])
		switch k {
		case "up", "k":
			if m.ClientField > 0 {
				m.ClientField--
			}
		case "down", "j":
			if m.ClientField < len(fields)-1 {
				m.ClientField++
			}
		case " ", "enter":
			return m.activateClientField(fields)
		case "esc", "b":
			m.ClientSub = clientListView
			m.ErrorMsg = ""
		}
		return m, nil
	}
	return m, nil
}

func (m Model) clientEditFields(c cli.WebClientMeta) []fieldSpec {
	sn := nonEmpty(m.Values["MATRIX_SERVER_NAME"], "example.com")
	fields := []fieldSpec{
		{Key: c.EnableKey, Label: fmt.Sprintf("Enable %s", c.Label), Kind: kindBool, GuideKey: "client:" + c.Name},
		{Key: c.HostKey, Label: fmt.Sprintf("Public Subdomain (%s)", c.HostKey), Kind: kindText, GuideKey: "client:" + c.Name, Placeholder: c.DefaultSub + "." + sn},
		{Key: c.PortKey, Label: fmt.Sprintf("Local Port (%s)", c.PortKey), Kind: kindText, GuideKey: "client:" + c.Name, Placeholder: c.DefaultPort},
	}
	if c.Name == "commet" {
		fields = append(fields, fieldSpec{Key: "COMMET_VERSION", Label: "Bundle Version (COMMET_VERSION)", Kind: kindText, GuideKey: "client:commet", Placeholder: "(release.json default)"})
	}
	return fields
}

func (m Model) activateClientField(fields []fieldSpec) (Model, tea.Cmd) {
	if m.ClientField < 0 || m.ClientField >= len(fields) {
		return m, nil
	}
	f := fields[m.ClientField]
	switch f.Kind {
	case kindBool:
		c := m.Clients[m.ActiveClient]
		if m.Values[f.Key] == "true" {
			m.Values[f.Key] = "false"
		} else {
			m.Values[f.Key] = "true"
			if m.Values[c.HostKey] == "" && m.Values["MATRIX_SERVER_NAME"] != "" {
				m.Values[c.HostKey] = c.DefaultSub + "." + m.Values["MATRIX_SERVER_NAME"]
			}
		}
		return m, nil
	case kindText:
		m.Editing = true
		m.EditKey = f.Key
		m.TextInput.Placeholder = f.Placeholder
		m.TextInput.SetValue(m.Values[f.Key])
		m.TextInput.CursorEnd()
		m.TextInput.Focus()
		return m, textinput.Blink
	}
	return m, nil
}

// ---- Step 7: Bridges Studio navigation ----

func (m Model) updateBridges(k string) (Model, tea.Cmd) {
	switch m.BridgeSub {
	case bridgeListView:
		switch k {
		case "up", "k":
			if m.BridgeCursor > 0 {
				m.BridgeCursor--
			}
		case "down", "j":
			if m.BridgeCursor < len(m.Bridges)-1 {
				m.BridgeCursor++
			}
		case " ":
			if m.BridgeCursor >= 0 && m.BridgeCursor < len(m.Bridges) {
				b := m.Bridges[m.BridgeCursor]
				ek := bridgeEnvKey(b.Name, "")
				if m.Values[ek] == "true" {
					m.Values[ek] = "false"
				} else {
					m.Values[ek] = "true"
					// Guard unsupported bridges against global BRIDGE_ENCRYPTION != off.
					if b.Encryption == "unsupported" && m.Values["BRIDGE_ENCRYPTION"] != "" && m.Values["BRIDGE_ENCRYPTION"] != "off" {
						m.Values[bridgeEnvKey(b.Name, "ENCRYPTION")] = "off"
					}
				}
				m.ErrorMsg = ""
			}
		case "enter":
			if m.BridgeCursor >= 0 && m.BridgeCursor < len(m.Bridges) {
				m.ActiveBridge = m.BridgeCursor
				m.BridgeSub = bridgeEditView
				m.SubCursor = 0
				m.ErrorMsg = ""
			}
		case "G", "g":
			m.BridgeSub = bridgeGlobalsView
			m.SubCursor = 0
			m.ErrorMsg = ""
		case "tab", "n":
			m.Step = StepEcosystem
			m.Cursor = 0
			m.ErrorMsg = ""
		case "shift+tab", "p":
			m.Step = StepCalls
			m.Cursor = 0
			m.ErrorMsg = ""
		case "esc":
			if m.state != nil && m.state.ConfigExists {
				return m, func() tea.Msg { return ExitSetupMsg{} }
			}
		}
		return m, nil

	case bridgeEditView:
		fields := m.bridgeEditFields(m.Bridges[m.ActiveBridge])
		switch k {
		case "up", "k":
			if m.SubCursor > 0 {
				m.SubCursor--
			}
		case "down", "j":
			if m.SubCursor < len(fields)-1 {
				m.SubCursor++
			}
		case "left", "h":
			m.cycleSubField(fields, -1)
		case "right", "l":
			m.cycleSubField(fields, 1)
		case " ", "enter":
			return m.activateSubField(fields)
		case "esc", "b":
			m.BridgeSub = bridgeListView
			m.ErrorMsg = ""
		}
		return m, nil

	case bridgeGlobalsView:
		fields := m.bridgeGlobalFields()
		switch k {
		case "up", "k":
			if m.SubCursor > 0 {
				m.SubCursor--
			}
		case "down", "j":
			if m.SubCursor < len(fields)-1 {
				m.SubCursor++
			}
		case "left", "h":
			m.cycleSubField(fields, -1)
		case "right", "l":
			m.cycleSubField(fields, 1)
		case " ", "enter":
			return m.activateSubField(fields)
		case "esc", "b":
			m.BridgeSub = bridgeListView
			m.ErrorMsg = ""
		}
		return m, nil
	}
	return m, nil
}

func (m *Model) cycleSubField(fields []fieldSpec, dir int) {
	if m.SubCursor < 0 || m.SubCursor >= len(fields) {
		return
	}
	f := fields[m.SubCursor]
	if f.Disabled {
		m.ErrorMsg = f.DisableWhy
		return
	}
	switch f.Kind {
	case kindBool:
		if m.Values[f.Key] == "true" {
			m.Values[f.Key] = "false"
		} else {
			m.Values[f.Key] = "true"
		}
		m.ErrorMsg = ""
	case kindEnum:
		if len(f.Options) == 0 {
			return
		}
		cur := m.Values[f.Key]
		idx := 0
		for i, o := range f.Options {
			if o == cur {
				idx = i
				break
			}
		}
		idx = (idx + dir + len(f.Options)) % len(f.Options)
		m.Values[f.Key] = f.Options[idx]
		if f.Key == "BRIDGE_ENCRYPTION" && (f.Options[idx] == "on" || f.Options[idx] == "required") {
			var guarded []string
			for _, b := range m.Bridges {
				if b.Encryption == "unsupported" && m.Values[bridgeEnvKey(b.Name, "")] == "true" {
					m.Values[bridgeEnvKey(b.Name, "ENCRYPTION")] = "off"
					guarded = append(guarded, b.Label)
				}
			}
			if len(guarded) > 0 {
				m.StatusMsg = "Kept encryption=off for " + strings.Join(guarded, ", ") + " (unsupported upstream)"
			}
		}
		m.ErrorMsg = ""
	}
}

func (m Model) activateSubField(fields []fieldSpec) (Model, tea.Cmd) {
	if m.SubCursor < 0 || m.SubCursor >= len(fields) {
		return m, nil
	}
	f := fields[m.SubCursor]
	if f.Disabled {
		m.ErrorMsg = f.DisableWhy
		return m, nil
	}
	switch f.Kind {
	case kindBool, kindEnum:
		m.cycleSubField(fields, 1)
		return m, nil
	case kindText:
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
	case kindAction:
		args := append([]string(nil), f.ActionCmd...)
		title := f.Label
		return m, func() tea.Msg {
			return RequestTTYMsg{Title: title, Args: args}
		}
	}
	return m, nil
}

// ---- Step 9: Review & Apply ----

var reviewActions = []string{
	"Run Read-Only Preflight / Change Plan",
	"Save Config Only",
	"Save & Run 'eigenmatrix up'",
	"Back to Edit",
}

func (m Model) updateReview(k string) (Model, tea.Cmd) {
	switch k {
	case "up", "k":
		if m.ReviewCursor > 0 {
			m.ReviewCursor--
		}
	case "down", "j":
		if m.ReviewCursor < len(reviewActions)-1 {
			m.ReviewCursor++
		}
	case "shift+tab", "p":
		m.Step = StepEcosystem
		m.Cursor = 0
	case "enter", " ":
		switch m.ReviewCursor {
		case 0:
			m.LoadingCheck = true
			m.ErrorMsg = ""
			return m, m.runReadOnlyCheckCmd()
		case 1:
			return m, m.saveFilesCmd(false)
		case 2:
			return m, m.saveFilesCmd(true)
		case 3:
			m.Step = StepIdentity
			m.Cursor = 0
		}
	case "esc":
		m.Step = StepEcosystem
		m.Cursor = 0
	}
	return m, nil
}

func (m Model) runReadOnlyCheckCmd() tea.Cmd {
	client := m.client
	initialised := m.state != nil && m.state.Initialised
	return func() tea.Msg {
		if client == nil {
			return preflightResultMsg{Output: "(no CLI runner configured)"}
		}
		ctx := context.Background()
		if initialised {
			plan, err := client.ConfigPlan(ctx, true)
			if err != nil {
				return preflightResultMsg{Err: err}
			}
			return preflightResultMsg{Output: formatPlanSummary(plan), Plan: plan}
		}
		out, err := client.RunText(ctx, "preflight")
		return preflightResultMsg{Output: out.Combined(), Err: err}
	}
}

func formatPlanSummary(p *cli.PlanReport) string {
	if p == nil {
		return "(no plan output)"
	}
	if !p.OK && p.Error != "" {
		return "error: " + p.Error
	}
	var sb strings.Builder
	if !p.Changes {
		sb.WriteString("Plan: no changes (running stack matches configuration)\n")
	} else {
		sb.WriteString("Plan: changes to apply on 'eigenmatrix up':\n")
	}
	for _, f := range p.Files {
		if f.Status != "unchanged" {
			sb.WriteString(fmt.Sprintf("  file %-30s %s\n", f.Path, f.Status))
		}
	}
	for _, s := range p.Services {
		if s.Action == "unchanged" {
			continue
		}
		line := fmt.Sprintf("  svc  %-20s %-10s", s.Name, s.Action)
		if len(s.Reasons) > 0 {
			line += " (" + strings.Join(s.Reasons, ", ") + ")"
		}
		sb.WriteString(line + "\n")
	}
	if p.NetworkChange {
		sb.WriteString("  network: stack network would be recreated\n")
	}
	return strings.TrimRight(sb.String(), "\n")
}

// RenderPlannedFiles builds the planned config.env and integrations.env contents
// and redacted diffs without touching disk.
func (m Model) RenderPlannedFiles() (cfgContent, intContent, diffText string, err error) {
	cfgPath := "config.env"
	intPath := "integrations.env"
	if m.state != nil {
		if m.state.ConfigFile != "" {
			cfgPath = m.state.ConfigFile
		}
		if m.state.IntegrationsFile != "" {
			intPath = m.state.IntegrationsFile
		}
	}
	oldCfg, _, err := cli.ReadFileIfExists(cfgPath)
	if err != nil {
		return "", "", "", err
	}
	oldInt, _, err := cli.ReadFileIfExists(intPath)
	if err != nil {
		return "", "", "", err
	}

	cfgUpdates := make(map[string]string)
	intUpdates := make(map[string]string)
	secretKeys := make(map[string]bool)
	for k := range m.Redacted {
		secretKeys[k] = true
	}
	var cfgOrder, intOrder []string
	if m.schema != nil {
		for _, s := range m.schema.Settings {
			if s.Kind == "secret" || s.Use == "secret" {
				secretKeys[s.Name] = true
			}
			switch s.File {
			case "server":
				cfgOrder = append(cfgOrder, s.Name)
			case "integrations":
				intOrder = append(intOrder, s.Name)
			}
		}
	}

	for k, v := range m.Values {
		if strings.HasPrefix(k, "_") {
			continue
		}
		// Never write secret-tier keys into config.env or integrations.env.
		if secretKeys[k] && !m.Redacted[k] {
			continue
		}
		if m.FileOf[k] == "-" {
			continue
		}
		switch m.fileForKey(k) {
		case "integrations":
			intUpdates[k] = v
		case "server":
			cfgUpdates[k] = v
		}
	}

	keepCfg := map[string]bool{
		"MATRIX_SERVER_NAME":     true,
		"MATRIX_HOMESERVER_HOST": true,
		"DATA_DIR":               true,
		"BACKUP_DIR":             true,
	}

	cfgContent, err = cli.UpdateEnvContent(oldCfg, cfgUpdates, cli.UpdateOptions{
		Header:   "# Eigenmatrix server configuration",
		Order:    cfgOrder,
		Defaults: m.Defaults,
		Redacted: m.Redacted,
		KeepKeys: keepCfg,
	})
	if err != nil {
		return "", "", "", err
	}
	intContent, err = cli.UpdateEnvContent(oldInt, intUpdates, cli.UpdateOptions{
		Header:   "# Eigenmatrix integrations (bridges, webhooks, bots)",
		Order:    intOrder,
		Defaults: m.Defaults,
		Redacted: m.Redacted,
	})
	if err != nil {
		return "", "", "", err
	}

	var diffs []string
	diffs = append(diffs, cli.RedactedDiff("config.env", oldCfg, cfgContent, secretKeys))
	if oldInt != "" || intContent != "" {
		diffs = append(diffs, cli.RedactedDiff("integrations.env", oldInt, intContent, secretKeys))
	}
	return cfgContent, intContent, strings.Join(diffs, "\n"), nil
}

func (m Model) fileForKey(k string) string {
	if f, ok := m.FileOf[k]; ok {
		return f
	}
	switch {
	case strings.HasPrefix(k, "BRIDGE_"),
		strings.HasPrefix(k, "WEBHOOKS_"),
		k == "ENABLE_WEBHOOKS",
		strings.HasPrefix(k, "DRAUPNIR_"),
		k == "ENABLE_DRAUPNIR",
		strings.HasPrefix(k, "MAUBOT_"),
		k == "ENABLE_MAUBOT",
		strings.HasPrefix(k, "FORGEJO_"),
		k == "ENABLE_FORGEJO_BOT",
		strings.HasPrefix(k, "AI_BOT_"),
		k == "ENABLE_AI_BOT",
		strings.HasPrefix(k, "FETCHERY_"),
		k == "ENABLE_FETCHERY_BOT",
		strings.HasPrefix(k, "MUSIC_BOT_"),
		k == "ENABLE_MUSIC_BOT":
		return "integrations"
	}
	return "server"
}

func (m Model) saveFilesCmd(runUp bool) tea.Cmd {
	return func() tea.Msg {
		cfgPath := "config.env"
		intPath := "integrations.env"
		cfgExists := false
		intExists := false
		if m.state != nil {
			if m.state.ConfigFile != "" {
				cfgPath = m.state.ConfigFile
			}
			if m.state.IntegrationsFile != "" {
				intPath = m.state.IntegrationsFile
			}
			cfgExists = m.state.ConfigExists
			intExists = m.state.IntegrationsExists
		}
		if strings.TrimSpace(m.Values["MATRIX_SERVER_NAME"]) == "" || strings.TrimSpace(m.Values["MATRIX_HOMESERVER_HOST"]) == "" {
			return ConfigSavedMsg{Err: fmt.Errorf("MATRIX_SERVER_NAME and MATRIX_HOMESERVER_HOST are required")}
		}
		if cols := m.SubdomainCollisions(); len(cols) > 0 {
			c := cols[0]
			return ConfigSavedMsg{Err: fmt.Errorf("subdomain collision on %s (%s); assign unique hostnames first", c.Host, strings.Join(c.Services, ", "))}
		}

		cfgContent, intContent, _, err := m.RenderPlannedFiles()
		if err != nil {
			return ConfigSavedMsg{Err: err}
		}

		// Snapshot previous files in memory for immediate config-check rollback,
		// and persist a 0700/0600 pre-change snapshot in .config-backups/ so the
		// user can roll back later if 'eigenmatrix up' fails.
		prevCfg, hadCfg, _ := cli.ReadFileIfExists(cfgPath)
		prevInt, hadInt, _ := cli.ReadFileIfExists(intPath)
		snap, snapCreated, _ := cli.SaveConfigSnapshot(cfgPath, intPath, "setup wizard")

		rollbackFiles := func(wroteInt bool) {
			if hadCfg {
				_ = cli.WriteEnvFileAtomic(cfgPath, prevCfg, false)
			} else {
				_ = removeIfRegular(cfgPath)
			}
			if wroteInt {
				if hadInt {
					_ = cli.WriteEnvFileAtomic(intPath, prevInt, false)
				} else {
					_ = removeIfRegular(intPath)
				}
			}
			if snapCreated {
				cli.DeleteConfigSnapshot(snap)
			}
		}

		if err := cli.WriteEnvFileAtomic(cfgPath, cfgContent, !cfgExists && !hadCfg); err != nil {
			if snapCreated {
				cli.DeleteConfigSnapshot(snap)
			}
			return ConfigSavedMsg{Err: err}
		}
		wroteInt := false
		if intContent != "" {
			if err := cli.WriteEnvFileAtomic(intPath, intContent, !intExists && !hadInt); err != nil {
				rollbackFiles(false)
				return ConfigSavedMsg{Err: err}
			}
			wroteInt = true
		} else if hadInt {
			// Disabling all integrations writes a comment-only file so changes take effect.
			emptyInt := "# Eigenmatrix integrations (all disabled)\n"
			if err := cli.WriteEnvFileAtomic(intPath, emptyInt, false); err != nil {
				rollbackFiles(false)
				return ConfigSavedMsg{Err: err}
			}
			wroteInt = true
		}

		// If an initialized server exists, validate via 'eigenmatrix config check'.
		if m.client != nil && m.state != nil && m.state.Initialised && !m.state.SecretsLocked {
			if out, err := m.client.RunText(context.Background(), "config", "check"); err != nil {
				rollbackFiles(wroteInt)
				return ConfigSavedMsg{Err: fmt.Errorf("config check failed (changes rolled back): %s", cli.SanitizeTerminal(out.Combined()))}
			}
		}

		return ConfigSavedMsg{
			ConfigPath:       cfgPath,
			IntegrationsPath: intPath,
			RunUpAfter:       runUp,
		}
	}
}

// ---- Field definitions for Steps 1-4, 6, 8 & Bridges Sub-Editors ----

func (m Model) currentFields() []fieldSpec {
	switch m.Step {
	case StepIdentity:
		hsDisableWhy := ""
		if m.isHomeserverLocked() {
			hsDisableWhy = "locked after first start"
		}
		return []fieldSpec{
			{Key: "MATRIX_SERVER_NAME", Label: "Server Name (permanent)", Kind: kindText, GuideKey: "MATRIX_SERVER_NAME", Placeholder: "example.com"},
			{Key: "HOMESERVER", Label: "Homeserver Engine (permanent)", Kind: kindEnum, Options: []string{"synapse", "tuwunel", "continuwuity"}, GuideKey: "homeserver:engine", Disabled: m.isHomeserverLocked(), DisableWhy: hsDisableWhy},
			{Key: "MATRIX_HOMESERVER_HOST", Label: "Homeserver Hostname", Kind: kindText, GuideKey: "MATRIX_HOMESERVER_HOST", Placeholder: "matrix.example.com"},
			{Key: "ENABLE_WELLKNOWN", Label: "Serve /.well-known/matrix/*", Kind: kindBool, GuideKey: "step:identity"},
			{Key: "ENABLE_ELEMENT", Label: "Run Element Web (more in Step 5)", Kind: kindBool, GuideKey: "client:element"},
			{Key: "ELEMENT_HOST", Label: "Element Web Hostname", Kind: kindText, GuideKey: "client:element", Placeholder: "element.example.com", Disabled: m.Values["ENABLE_ELEMENT"] != "true", DisableWhy: "Enable Element Web first"},
		}
	case StepStorage:
		uidPH, gidPH := "991 (auto-detected)", "991"
		if m.state != nil && m.state.IsUnraid {
			uidPH, gidPH = "99 (Unraid nobody)", "100 (Unraid users)"
		} else if m.state != nil && m.state.DetectedRunUID > 0 {
			uidPH = fmt.Sprintf("%d (auto-detected)", m.state.DetectedRunUID)
			gidPH = fmt.Sprintf("%d (auto-detected)", m.state.DetectedRunGID)
		}
		return []fieldSpec{
			{Key: "DATA_DIR", Label: "DATA_DIR (durable)", Kind: kindText, GuideKey: "step:storage", Placeholder: "./data"},
			{Key: "MEDIA_DIR", Label: "MEDIA_DIR (optional separate)", Kind: kindText, GuideKey: "step:storage", Placeholder: "(inside DATA_DIR)"},
			{Key: "BACKUP_DIR", Label: "BACKUP_DIR", Kind: kindText, GuideKey: "step:storage", Placeholder: "./backups"},
			{Key: "BACKUP_KEEP", Label: "BACKUP_KEEP (archive count)", Kind: kindText, GuideKey: "step:storage", Placeholder: "14"},
			{Key: "RUN_UID", Label: "RUN_UID (non-root container UID)", Kind: kindText, GuideKey: "step:storage", Placeholder: uidPH},
			{Key: "RUN_GID", Label: "RUN_GID (non-root container GID)", Kind: kindText, GuideKey: "step:storage", Placeholder: gidPH},
			{Key: "_BACKUP_ENC", Label: "Encrypt Backups with age", Kind: kindBool, GuideKey: "BACKUP_ENCRYPT_TO"},
			{Key: "BACKUP_ENCRYPT_TO", Label: "BACKUP_ENCRYPT_TO (age key/file)", Kind: kindText, GuideKey: "BACKUP_ENCRYPT_TO", Placeholder: "age1...", Disabled: !m.BackupEnc, DisableWhy: "Enable backup encryption above first"},
			{Key: "_ACTION_BACKUP_KEY", Label: "Create age backup key (TTY handoff)", Kind: kindAction, GuideKey: "BACKUP_ENCRYPT_TO", ActionCmd: []string{"backup-key", "create"}, Disabled: !m.hasSavedConfig(), DisableWhy: "Save config.env in Step 9 first"},
		}
	case StepProxy:
		fields := []fieldSpec{
			{Key: "_PROXY_MODE", Label: "Reverse Proxy Layout", Kind: kindEnum, Options: []string{"localhost", "docker-network", "remote-tls", "bundled"}, GuideKey: m.proxyGuideKey()},
		}
		switch m.ProxyMode {
		case ProxyBundled:
			fields = append(fields,
				fieldSpec{Key: "PROXY_ACME_EMAIL", Label: "PROXY_ACME_EMAIL (Let's Encrypt)", Kind: kindText, GuideKey: "step:proxy", Placeholder: "admin@example.com"},
				fieldSpec{Key: "PROXY_ACME_CHALLENGE", Label: "PROXY_ACME_CHALLENGE", Kind: kindEnum, Options: []string{"http", "tls", "dns"}, GuideKey: "step:proxy"},
			)
			if m.Values["PROXY_ACME_CHALLENGE"] == "dns" {
				fields = append(fields,
					fieldSpec{Key: "PROXY_ACME_DNS_PROVIDER", Label: "PROXY_ACME_DNS_PROVIDER (Lego)", Kind: kindText, GuideKey: "step:proxy", Placeholder: "cloudflare"},
					fieldSpec{Key: "_ACTION_DNS_ENV", Label: "Set PROXY_ACME_DNS_ENV (TTY)", Kind: kindAction, GuideKey: "step:proxy", ActionCmd: []string{"secrets", "set", "PROXY_ACME_DNS_ENV"}, Disabled: !m.hasSavedConfig(), DisableWhy: "Save config.env in Step 9 first"},
				)
			}
			fields = append(fields,
				fieldSpec{Key: "PROXY_HTTP_PORT", Label: "PROXY_HTTP_PORT (host)", Kind: kindText, GuideKey: "step:proxy", Placeholder: "80 (or 18080 on Unraid)"},
				fieldSpec{Key: "PROXY_HTTPS_PORT", Label: "PROXY_HTTPS_PORT (host)", Kind: kindText, GuideKey: "step:proxy", Placeholder: "443 (or 18443 on Unraid)"},
			)
		case ProxyLocalhost:
			fields = append(fields,
				fieldSpec{Key: "SYNAPSE_PORT", Label: "SYNAPSE_PORT (127.0.0.1)", Kind: kindText, GuideKey: "proxy:localhost", Placeholder: "8008"},
				fieldSpec{Key: "ELEMENT_PORT", Label: "ELEMENT_PORT (127.0.0.1)", Kind: kindText, GuideKey: "proxy:localhost", Placeholder: "8080"},
				fieldSpec{Key: "WELLKNOWN_PORT", Label: "WELLKNOWN_PORT (127.0.0.1)", Kind: kindText, GuideKey: "proxy:localhost", Placeholder: "8081"},
			)
		case ProxyDockerNetwork:
			fields = append(fields,
				fieldSpec{Key: "PROXY_NETWORK", Label: "PROXY_NETWORK (Docker net)", Kind: kindText, GuideKey: "proxy:network", Placeholder: "proxy"},
				fieldSpec{Key: "PROXY_CONTAINER", Label: "PROXY_CONTAINER (optional auto-attach)", Kind: kindText, GuideKey: "proxy:network", Placeholder: "caddy"},
				fieldSpec{Key: "PROXY_TLS", Label: "PROXY_TLS (internal HTTPS)", Kind: kindBool, GuideKey: "proxy:tls"},
			)
		case ProxyRemoteTLS:
			fields = append(fields,
				fieldSpec{Key: "BIND_ADDRESS", Label: "BIND_ADDRESS (host LAN IPv4)", Kind: kindText, GuideKey: "proxy:tls", Placeholder: "192.0.2.10"},
				fieldSpec{Key: "PROXY_TLS", Label: "PROXY_TLS (internal HTTPS)", Kind: kindBool, GuideKey: "proxy:tls"},
				fieldSpec{Key: "PROXY_TLS_NAMES", Label: "PROXY_TLS_NAMES (SANs)", Kind: kindText, GuideKey: "proxy:tls", Placeholder: "matrix-host.lan,192.0.2.10"},
			)
		}
		return fields
	case StepAuth:
		authOpts := []string{"synapse", "synapse+oidc", "mas"}
		authDisabled := false
		authDisableWhy := ""
		if m.isRustEngine() {
			authOpts = []string{"synapse"}
			authDisabled = true
			authDisableWhy = "MAS requires HOMESERVER=synapse"
		}
		fields := []fieldSpec{
			{Key: "_AUTH_MODE", Label: "Sign-in Architecture", Kind: kindEnum, Options: authOpts, GuideKey: "AUTH", Disabled: authDisabled, DisableWhy: authDisableWhy},
		}
		if m.AuthMode == AuthMAS {
			fields = append(fields,
				fieldSpec{Key: "MAS_HOST", Label: "MAS_HOST (public auth hostname)", Kind: kindText, GuideKey: "AUTH", Placeholder: "auth.example.com"},
			)
		}
		if m.AuthMode == AuthSynapseOIDC || m.AuthMode == AuthMAS {
			fields = append(fields,
				fieldSpec{Key: "OIDC_ISSUER", Label: "OIDC_ISSUER URL", Kind: kindText, GuideKey: "step:auth", Placeholder: "https://idp.example.com/application/o/matrix/"},
				fieldSpec{Key: "OIDC_CLIENT_ID", Label: "OIDC_CLIENT_ID", Kind: kindText, GuideKey: "step:auth", Placeholder: "matrix-client"},
				fieldSpec{Key: "_ACTION_OIDC_SECRET", Label: "Set OIDC_CLIENT_SECRET (TTY)", Kind: kindAction, GuideKey: "step:auth", ActionCmd: []string{"secrets", "set", "OIDC_CLIENT_SECRET"}, Disabled: !m.hasSavedConfig(), DisableWhy: "Save config.env in Step 9 first"},
			)
		}
		fields = append(fields,
			fieldSpec{Key: "REGISTRATION", Label: "REGISTRATION policy", Kind: kindEnum, Options: []string{"closed", "invite"}, GuideKey: "step:auth"},
			fieldSpec{Key: "ENABLE_FEDERATION", Label: "ENABLE_FEDERATION", Kind: kindBool, GuideKey: "step:auth"},
		)
		return fields
	case StepCalls:
		whOn := m.Values["ENABLE_WEBHOOKS"] == "true"
		ghOn := whOn && m.Values["WEBHOOKS_GITHUB"] == "true"
		glOn := whOn && m.Values["WEBHOOKS_GITLAB"] == "true"
		jrOn := whOn && m.Values["WEBHOOKS_JIRA"] == "true"
		return []fieldSpec{
			{Key: "ENABLE_CALLS", Label: "ENABLE_CALLS (LiveKit MatrixRTC)", Kind: kindBool, GuideKey: "step:calls"},
			{Key: "CALLS_HOST", Label: "CALLS_HOST", Kind: kindText, GuideKey: "step:calls", Placeholder: "rtc.example.com", Disabled: m.Values["ENABLE_CALLS"] != "true", DisableWhy: "Enable ENABLE_CALLS first"},
			{Key: "ENABLE_COTURN", Label: "ENABLE_COTURN (TURN relay)", Kind: kindBool, GuideKey: "step:calls"},
			{Key: "COTURN_HOST", Label: "COTURN_HOST (DNS-only, no CDN)", Kind: kindText, GuideKey: "step:calls", Placeholder: "turn.example.com", Disabled: m.Values["ENABLE_COTURN"] != "true", DisableWhy: "Enable ENABLE_COTURN first"},
			{Key: "ENABLE_WEBHOOKS", Label: "ENABLE_WEBHOOKS (matrix-hookshot)", Kind: kindBool, GuideKey: "step:calls"},
			{Key: "WEBHOOKS_HOST", Label: "WEBHOOKS_HOST", Kind: kindText, GuideKey: "step:calls", Placeholder: "hooks.example.com", Disabled: !whOn, DisableWhy: "Enable ENABLE_WEBHOOKS first"},
			{Key: "WEBHOOKS_GITHUB", Label: "Hookshot: Native GitHub App", Kind: kindBool, GuideKey: "forge:github"},
			{Key: "WEBHOOKS_GITHUB_APP_ID", Label: "  GitHub App ID", Kind: kindText, GuideKey: "forge:github", Placeholder: "123456", Disabled: !ghOn, DisableWhy: "Enable WEBHOOKS_GITHUB first"},
			{Key: "WEBHOOKS_GITHUB_KEY_FILE", Label: "  GitHub Private Key PEM path", Kind: kindText, GuideKey: "forge:github", Placeholder: "/path/to/github-app.pem", Disabled: !ghOn, DisableWhy: "Enable WEBHOOKS_GITHUB first"},
			{Key: "WEBHOOKS_GITLAB", Label: "Hookshot: Native GitLab", Kind: kindBool, GuideKey: "forge:gitlab"},
			{Key: "WEBHOOKS_GITLAB_URL", Label: "  GitLab Base URL", Kind: kindText, GuideKey: "forge:gitlab", Placeholder: "https://gitlab.com", Disabled: !glOn, DisableWhy: "Enable WEBHOOKS_GITLAB first"},
			{Key: "WEBHOOKS_JIRA", Label: "Hookshot: Native Jira", Kind: kindBool, GuideKey: "forge:jira"},
			{Key: "WEBHOOKS_JIRA_OAUTH_CLIENT_ID", Label: "  Jira OAuth Client ID", Kind: kindText, GuideKey: "forge:jira", Placeholder: "jira-client-id", Disabled: !jrOn, DisableWhy: "Enable WEBHOOKS_JIRA first"},
		}
	case StepEcosystem:
		if m.EcoSection == 1 {
			return m.scalingFields()
		}
		isMAS := m.Values["AUTH"] == "mas"
		pwOff := m.Values["PASSWORDS"] == "false"
		drOn := !isMAS && m.Values["ENABLE_DRAUPNIR"] == "true"
		mbOn := m.Values["ENABLE_MAUBOT"] == "true"
		fgOn := mbOn && m.Values["ENABLE_FORGEJO_BOT"] == "true"
		aiDisabled := isMAS || pwOff
		aiDisableWhy := ""
		if isMAS {
			aiDisableWhy = "not supported with AUTH=mas"
		} else if pwOff {
			aiDisableWhy = "requires PASSWORDS=true"
		}
		aiOn := !aiDisabled && m.Values["ENABLE_AI_BOT"] == "true"
		ftOn := m.Values["ENABLE_FETCHERY_BOT"] == "true"
		callsOn := m.Values["ENABLE_CALLS"] == "true"
		muOn := callsOn && m.Values["ENABLE_MUSIC_BOT"] == "true"
		fields := []fieldSpec{
			{Key: "ENABLE_DRAUPNIR", Label: "Draupnir Moderation Bot", Kind: kindBool, GuideKey: "eco:draupnir", Disabled: isMAS, DisableWhy: "not supported with AUTH=mas"},
			{Key: "DRAUPNIR_MANAGEMENT_ROOM", Label: "  Draupnir Management Room", Kind: kindText, GuideKey: "eco:draupnir", Placeholder: "(auto-created on first up)", Disabled: !drOn, DisableWhy: "Enable Draupnir first"},
			{Key: "ENABLE_SYGNAL", Label: "Sygnal Push Gateway", Kind: kindBool, GuideKey: "eco:sygnal"},
			{Key: "SYGNAL_HOST", Label: "  SYGNAL_HOST", Kind: kindText, GuideKey: "eco:sygnal", Placeholder: "push.example.com", Disabled: m.Values["ENABLE_SYGNAL"] != "true", DisableWhy: "Enable Sygnal first"},
			{Key: "ENABLE_NTFY", Label: "ntfy UnifiedPush Server", Kind: kindBool, GuideKey: "eco:ntfy"},
			{Key: "NTFY_HOST", Label: "  NTFY_HOST", Kind: kindText, GuideKey: "eco:ntfy", Placeholder: "ntfy.example.com", Disabled: m.Values["ENABLE_NTFY"] != "true", DisableWhy: "Enable ntfy first"},
			{Key: "NTFY_AUTH_DEFAULT_ACCESS", Label: "  ntfy Default Access", Kind: kindEnum, Options: []string{"deny-all", "write-only", "read-write"}, GuideKey: "eco:ntfy", Disabled: m.Values["ENABLE_NTFY"] != "true", DisableWhy: "Enable ntfy first"},
			{Key: "ENABLE_MAUBOT", Label: "Maubot Modular Bot Host", Kind: kindBool, GuideKey: "eco:maubot"},
			{Key: "MAUBOT_HOST", Label: "  MAUBOT_HOST", Kind: kindText, GuideKey: "eco:maubot", Placeholder: "maubot.example.com", Disabled: !mbOn, DisableWhy: "Enable Maubot first"},
			{Key: "ENABLE_FORGEJO_BOT", Label: "  Forgejo OAuth2 Bot Plugin", Kind: kindBool, GuideKey: "eco:maubot", Disabled: !mbOn, DisableWhy: "Enable Maubot first"},
			{Key: "FORGEJO_URL", Label: "  FORGEJO_URL", Kind: kindText, GuideKey: "eco:maubot", Placeholder: "https://git.example.com", Disabled: !fgOn, DisableWhy: "Enable Forgejo bot first"},
			{Key: "FORGEJO_OAUTH_CLIENT_ID", Label: "  FORGEJO_OAUTH_CLIENT_ID", Kind: kindText, GuideKey: "eco:maubot", Placeholder: "client-id", Disabled: !fgOn, DisableWhy: "Enable Forgejo bot first"},
			{Key: "ENABLE_AI_BOT", Label: "Baibot AI Chatbot", Kind: kindBool, GuideKey: "eco:baibot", Disabled: aiDisabled, DisableWhy: aiDisableWhy},
			{Key: "AI_BOT_PROVIDER", Label: "  AI Provider", Kind: kindEnum, Options: []string{"openai", "anthropic", "ollama", "openai-compatible"}, GuideKey: "eco:baibot", Disabled: !aiOn, DisableWhy: "Enable Baibot first"},
			{Key: "AI_BOT_MODEL", Label: "  AI Model", Kind: kindText, GuideKey: "eco:baibot", Placeholder: "gpt-4o-mini", Disabled: !aiOn, DisableWhy: "Enable Baibot first"},
			{Key: "AI_BOT_BASE_URL", Label: "  AI Base URL (ollama/compat)", Kind: kindText, GuideKey: "eco:baibot", Placeholder: "http://host:11434/v1", Disabled: !aiOn, DisableWhy: "Enable Baibot first"},
			{Key: "AI_BOT_ALLOWED_USERS", Label: "  AI Allowed Users", Kind: kindText, GuideKey: "eco:baibot", Placeholder: "(local users)", Disabled: !aiOn, DisableWhy: "Enable Baibot first"},
			{Key: "_ACTION_AI_KEY", Label: "  Set AI_BOT_API_KEY (TTY)", Kind: kindAction, GuideKey: "eco:baibot", ActionCmd: []string{"secrets", "set", "AI_BOT_API_KEY"}, Disabled: !aiOn || !m.hasSavedConfig(), DisableWhy: "Enable Baibot and save config first"},
			{Key: "ENABLE_FETCHERY_BOT", Label: "Fetchery Media Bot", Kind: kindBool, GuideKey: "eco:fetchery"},
			{Key: "FETCHERY_URL", Label: "  FETCHERY_URL (API base)", Kind: kindText, GuideKey: "eco:fetchery", Placeholder: "http://fetchery:8000", Disabled: !ftOn, DisableWhy: "Enable Fetchery Bot first"},
			{Key: "FETCHERY_PUBLIC_URL", Label: "  FETCHERY_PUBLIC_URL", Kind: kindText, GuideKey: "eco:fetchery", Placeholder: "https://fetchery.example.com", Disabled: !ftOn, DisableWhy: "Enable Fetchery Bot first"},
			{Key: "FETCHERY_NETWORK", Label: "  FETCHERY_NETWORK (Docker net)", Kind: kindText, GuideKey: "eco:fetchery", Placeholder: "(optional shared network)", Disabled: !ftOn, DisableWhy: "Enable Fetchery Bot first"},
			{Key: "FETCHERY_BOT_USERNAME", Label: "  Fetchery Bot Username", Kind: kindText, GuideKey: "eco:fetchery", Placeholder: "fetchery", Disabled: !ftOn, DisableWhy: "Enable Fetchery Bot first"},
			{Key: "FETCHERY_BOT_AUTO_JOIN", Label: "  Fetchery Auto-Join Invites", Kind: kindBool, GuideKey: "eco:fetchery", Disabled: !ftOn, DisableWhy: "Enable Fetchery Bot first"},
			{Key: "FETCHERY_BOT_ALLOWED_SENDERS", Label: "  Fetchery Allowed Senders", Kind: kindText, GuideKey: "eco:fetchery", Placeholder: "(:MATRIX_SERVER_NAME)", Disabled: !ftOn, DisableWhy: "Enable Fetchery Bot first"},
			{Key: "FETCHERY_BOT_WEBHOOK_PORT", Label: "  Fetchery Webhook Port", Kind: kindText, GuideKey: "eco:fetchery", Placeholder: "8098", Disabled: !ftOn, DisableWhy: "Enable Fetchery Bot first"},
			{Key: "_ACTION_FETCHERY_GUEST", Label: "  Set FETCHERY_GUEST_TOKEN (TTY)", Kind: kindAction, GuideKey: "eco:fetchery", ActionCmd: []string{"secrets", "set", "FETCHERY_GUEST_TOKEN"}, Disabled: !ftOn || !m.hasSavedConfig(), DisableWhy: "Enable Fetchery Bot and save config first"},
		}
		if isMAS {
			fields = append(fields, fieldSpec{
				Key: "_ACTION_FETCHERY_TOKEN", Label: "  Set FETCHERY_BOT_ACCESS_TOKEN (TTY)", Kind: kindAction, GuideKey: "eco:fetchery",
				ActionCmd: []string{"secrets", "set", "FETCHERY_BOT_ACCESS_TOKEN"}, Disabled: !ftOn || !m.hasSavedConfig(), DisableWhy: "Enable Fetchery Bot and save config first",
			})
		}
		fields = append(fields,
			fieldSpec{Key: "ENABLE_MUSIC_BOT", Label: "Matrix Music Bot (Element Call)", Kind: kindBool, GuideKey: "eco:music", Disabled: !callsOn, DisableWhy: "requires Calls — Step 6 [press 6]"},
			fieldSpec{Key: "MUSIC_BOT_USERNAME", Label: "  Music Bot Username", Kind: kindText, GuideKey: "eco:music", Placeholder: "musicbot", Disabled: !muOn, DisableWhy: "Enable Matrix Music Bot first"},
			fieldSpec{Key: "MUSIC_BOT_AUTO_ACCEPT_INVITES", Label: "  Music Bot Auto-Accept Invites", Kind: kindBool, GuideKey: "eco:music", Disabled: !muOn, DisableWhy: "Enable Matrix Music Bot first"},
			fieldSpec{Key: "MUSIC_BOT_CACHE_MAX_MB", Label: "  Music Bot Cache Max (MiB)", Kind: kindText, GuideKey: "eco:music", Placeholder: "1024", Disabled: !muOn, DisableWhy: "Enable Matrix Music Bot first"},
			fieldSpec{Key: "MUSIC_BOT_MEDIA_NETWORK", Label: "  MUSIC_BOT_MEDIA_NETWORK", Kind: kindText, GuideKey: "eco:music", Placeholder: "(optional isolated media net)", Disabled: !muOn, DisableWhy: "Enable Matrix Music Bot first"},
			fieldSpec{Key: "MUSIC_BOT_ADMIN_USERS", Label: "  Music Bot Admin Users", Kind: kindText, GuideKey: "eco:music", Placeholder: "(empty inherits BRIDGE_ADMIN)", Disabled: !muOn, DisableWhy: "Enable Matrix Music Bot first"},
			fieldSpec{Key: "MUSIC_BOT_REQUEST_POLICY", Label: "  Default Request Policy", Kind: kindEnum, Options: []string{"everyone", "allowlist", "mods"}, GuideKey: "eco:music", Disabled: !muOn, DisableWhy: "Enable Matrix Music Bot first"},
			fieldSpec{Key: "MUSIC_BOT_CONTROL_POLICY", Label: "  Default Control Policy", Kind: kindEnum, Options: []string{"mods", "allowlist", "everyone"}, GuideKey: "eco:music", Disabled: !muOn, DisableWhy: "Enable Matrix Music Bot first"},
		)
		if isMAS {
			fields = append(fields, fieldSpec{
				Key: "_ACTION_MUSIC_TOKEN", Label: "  Set MUSIC_BOT_ACCESS_TOKEN (TTY)", Kind: kindAction, GuideKey: "eco:music",
				ActionCmd: []string{"secrets", "set", "MUSIC_BOT_ACCESS_TOKEN"}, Disabled: !muOn || !m.hasSavedConfig(), DisableWhy: "Enable Matrix Music Bot and save config first",
			})
		}
		return fields
	}
	return nil
}

func (m Model) bridgeEditFields(b cli.BridgeMeta) []fieldSpec {
	encOpts := []string{"", "off", "on", "required"}
	encDisabled := false
	encWhy := ""
	switch b.Encryption {
	case "unsupported":
		encOpts = []string{"off"}
		encDisabled = true
		if b.Name == "imessage" {
			encWhy = "iMessage has no MSC4190 support; encryption stays off"
		} else if b.Name == "irc" {
			encWhy = "Heisenbridge IRC has no MSC4190 support; encryption stays off"
		} else {
			encWhy = fmt.Sprintf("Upstream does not implement end-to-bridge encryption for %s; encryption stays off", b.Label)
		}
	case "native":
		encOpts = []string{"native"}
		encDisabled = true
		encWhy = "Postmoogle uses built-in native Matrix E2EE automatically"
	}

	histOpts := []string{"", "none", "recent", "50", "100", "250"}
	if !b.HistoryRecent {
		histOpts = []string{"", "none", "50", "100", "250"}
	}
	histDisabled := !b.History
	histWhy := ""
	if histDisabled {
		histWhy = fmt.Sprintf("History backfill is not used on %s", b.Label)
	}

	relayWhy := ""
	if !b.Relay {
		if b.Name == "discord" {
			relayWhy = "Discord has no relay switch (uses Discord channel webhooks)"
		} else {
			relayWhy = fmt.Sprintf("Relay mode is not offered for %s", b.Label)
		}
	}

	fields := []fieldSpec{
		{Key: bridgeEnvKey(b.Name, ""), Label: fmt.Sprintf("Enable %s bridge", b.Label), Kind: kindBool, GuideKey: "bridge:" + b.Name},
	}

	if b.UsersAdmins {
		fields = append(fields,
			fieldSpec{Key: bridgeEnvKey(b.Name, "USERS"), Label: "Access control (USERS)", Kind: kindText, GuideKey: "bridge_knob:users", Placeholder: "all"},
			fieldSpec{Key: bridgeEnvKey(b.Name, "ADMINS"), Label: "Bridge admins (ADMINS)", Kind: kindText, GuideKey: "bridge_knob:admins", Placeholder: "(inherits BRIDGE_ADMIN)"},
		)
	} else {
		why := "Managed inside the bridge bot"
		if b.Name == "imessage" {
			why = "iMessage serves a single user via BRIDGE_IMESSAGE_USER"
		}
		fields = append(fields,
			fieldSpec{Key: bridgeEnvKey(b.Name, "USERS"), Label: "Access control (USERS)", Kind: kindText, GuideKey: "bridge:" + b.Name, Disabled: true, DisableWhy: why},
		)
	}

	fields = append(fields,
		fieldSpec{Key: bridgeEnvKey(b.Name, "HISTORY"), Label: "History backfill (HISTORY)", Kind: kindEnum, Options: histOpts, GuideKey: "bridge_knob:history", Disabled: histDisabled, DisableWhy: histWhy},
		fieldSpec{Key: bridgeEnvKey(b.Name, "RELAY"), Label: "Relay mode (RELAY)", Kind: kindBool, GuideKey: "bridge_knob:relay", Disabled: !b.Relay, DisableWhy: relayWhy},
		fieldSpec{Key: bridgeEnvKey(b.Name, "ENCRYPTION"), Label: "Encryption (MSC4190)", Kind: kindEnum, Options: encOpts, GuideKey: "bridge_knob:encryption", Disabled: encDisabled, DisableWhy: encWhy},
	)

	switch b.Name {
	case "imessage":
		fields = append(fields,
			fieldSpec{Key: "BRIDGE_IMESSAGE_USER", Label: "BRIDGE_IMESSAGE_USER", Kind: kindText, GuideKey: "bridge:imessage", Placeholder: "@alice:example.com"},
			fieldSpec{Key: "BRIDGE_IMESSAGE_BLUEBUBBLES_URL", Label: "BlueBubbles URL on Mac", Kind: kindText, GuideKey: "bridge:imessage", Placeholder: "http://192.0.2.20:1234"},
			fieldSpec{Key: "_ACTION_BB_PASS", Label: "Set BlueBubbles password (TTY handoff)", Kind: kindAction, GuideKey: "bridge:imessage", ActionCmd: []string{"secrets", "set", "BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD"}, Disabled: !m.hasSavedConfig(), DisableWhy: "Save config.env in Step 9 first"},
		)
	case "telegram":
		fields = append(fields,
			fieldSpec{Key: "BRIDGE_TELEGRAM_API_ID", Label: "Telegram API ID", Kind: kindText, GuideKey: "bridge:telegram", Placeholder: "12345678"},
			fieldSpec{Key: "_ACTION_TG_HASH", Label: "Set Telegram API hash (TTY handoff)", Kind: kindAction, GuideKey: "bridge:telegram", ActionCmd: []string{"secrets", "set", "BRIDGE_TELEGRAM_API_HASH"}, Disabled: !m.hasSavedConfig(), DisableWhy: "Save config.env in Step 9 first"},
		)
	case "irc":
		fields = append(fields,
			fieldSpec{Key: "BRIDGE_IRC_OWNER", Label: "Heisenbridge Owner (BRIDGE_IRC_OWNER)", Kind: kindText, GuideKey: "bridge:irc", Placeholder: "@alice:example.com"},
			fieldSpec{Key: "BRIDGE_IRC_IDENTD", Label: "Enable built-in identd (port 113)", Kind: kindBool, GuideKey: "bridge:irc"},
		)
	case "email":
		fields = append(fields,
			fieldSpec{Key: "BRIDGE_EMAIL_DOMAIN", Label: "Email Domain (BRIDGE_EMAIL_DOMAIN)", Kind: kindText, GuideKey: "bridge:email", Placeholder: "(MATRIX_SERVER_NAME)"},
			fieldSpec{Key: "BRIDGE_EMAIL_SMTP_PORT", Label: "Inbound SMTP Port", Kind: kindText, GuideKey: "bridge:email", Placeholder: "2525"},
			fieldSpec{Key: "BRIDGE_EMAIL_RELAY_HOST", Label: "Outbound SMTP Relay Host", Kind: kindText, GuideKey: "bridge:email", Placeholder: "smtp.example.com"},
			fieldSpec{Key: "BRIDGE_EMAIL_RELAY_USERNAME", Label: "Outbound Relay Username", Kind: kindText, GuideKey: "bridge:email", Placeholder: "mailer@example.com"},
			fieldSpec{Key: "_ACTION_EMAIL_PASS", Label: "Set SMTP Relay Password (TTY)", Kind: kindAction, GuideKey: "bridge:email", ActionCmd: []string{"secrets", "set", "BRIDGE_EMAIL_RELAY_PASSWORD"}, Disabled: !m.hasSavedConfig(), DisableWhy: "Save config.env in Step 9 first"},
		)
	}

	return fields
}

func (m Model) bridgeGlobalFields() []fieldSpec {
	return []fieldSpec{
		{Key: "BRIDGE_ADMIN", Label: "Default Bridge Admins (BRIDGE_ADMIN)", Kind: kindText, GuideKey: "bridge_knob:globals", Placeholder: "@alice:example.com"},
		{Key: "BRIDGE_ENCRYPTION", Label: "Default Encryption (BRIDGE_ENCRYPTION)", Kind: kindEnum, Options: []string{"off", "on", "required"}, GuideKey: "bridge_knob:encryption"},
		{Key: "BRIDGE_DOUBLE_PUPPET", Label: "Enable Double Puppeting", Kind: kindBool, GuideKey: "bridge_knob:double_puppet"},
		{Key: "BRIDGE_DOUBLE_PUPPET_USERS", Label: "Double Puppet Users (full IDs)", Kind: kindText, GuideKey: "bridge_knob:double_puppet", Placeholder: "@alice:example.com", Disabled: m.Values["BRIDGE_DOUBLE_PUPPET"] != "true", DisableWhy: "Enable BRIDGE_DOUBLE_PUPPET first"},
		{Key: "BRIDGE_DOUBLE_PUPPET_ADMINS", Label: "Allow Server Admins in Double Puppet", Kind: kindBool, GuideKey: "bridge_knob:double_puppet", Disabled: m.Values["BRIDGE_DOUBLE_PUPPET"] != "true", DisableWhy: "Enable BRIDGE_DOUBLE_PUPPET first"},
	}
}

func (m Model) proxyGuideKey() string {
	switch m.ProxyMode {
	case ProxyDockerNetwork:
		return "proxy:network"
	case ProxyRemoteTLS:
		return "proxy:tls"
	default:
		return "proxy:localhost"
	}
}

// CurrentGuide returns the Details & Implications entry for the currently focused item.
func (m Model) CurrentGuide() guides.Entry {
	if m.Experience == SetupChoose || m.Experience == SetupStandard {
		return m.standardGuideEntry()
	}
	switch m.Step {
	case StepClients:
		idx := m.ClientCursor
		if m.ClientSub == clientEditView {
			idx = m.ActiveClient
		}
		if idx >= 0 && idx < len(m.Clients) {
			if e, ok := guides.Lookup("client:" + m.Clients[idx].Name); ok {
				return e
			}
		}
		e, _ := guides.Lookup("step:clients")
		return e

	case StepBridges:
		switch m.BridgeSub {
		case bridgeListView:
			if m.BridgeCursor >= 0 && m.BridgeCursor < len(m.Bridges) {
				if e, ok := guides.Lookup("bridge:" + m.Bridges[m.BridgeCursor].Name); ok {
					return e
				}
			}
			e, _ := guides.Lookup("step:bridges")
			return e
		case bridgeEditView:
			fields := m.bridgeEditFields(m.Bridges[m.ActiveBridge])
			if m.SubCursor >= 0 && m.SubCursor < len(fields) {
				if e, ok := guides.Lookup(fields[m.SubCursor].GuideKey); ok {
					return e
				}
			}
			e, _ := guides.Lookup("bridge:" + m.Bridges[m.ActiveBridge].Name)
			return e
		case bridgeGlobalsView:
			fields := m.bridgeGlobalFields()
			if m.SubCursor >= 0 && m.SubCursor < len(fields) {
				if e, ok := guides.Lookup(fields[m.SubCursor].GuideKey); ok {
					return e
				}
			}
			e, _ := guides.Lookup("bridge_knob:globals")
			return e
		}

	case StepReview:
		e, _ := guides.Lookup("step:review")
		return e

	default:
		if m.Step == StepEcosystem && m.EcoSection == 1 && m.EcoWorkloadOpen {
			recID := m.effectiveTopologyID()
			if m.Recommend != nil && m.Recommend.Recommendation.PresetID != "" {
				recID = m.Recommend.Recommendation.PresetID
			}
			return guides.TopologyPresetGuide(recID)
		}
		fields := m.currentFields()
		if m.Cursor >= 0 && m.Cursor < len(fields) {
			gk := fields[m.Cursor].GuideKey
			if strings.HasPrefix(gk, "topology:") {
				return guides.TopologyPresetGuide(strings.TrimPrefix(gk, "topology:"))
			}
			if e, ok := guides.Lookup(gk); ok {
				return e
			}
		}
		stepKeys := []string{"step:identity", "step:storage", "step:proxy", "step:auth", "step:clients", "step:calls", "step:bridges", "step:ecosystem", "step:review"}
		if int(m.Step) < len(stepKeys) {
			if e, ok := guides.Lookup(stepKeys[m.Step]); ok {
				return e
			}
		}
	}
	return guides.Entry{Title: "Guided Setup"}
}

func (m Model) workerCountSummary() (totalWorkers int, estRAMMiB int) {
	_, _, workers, _, _, ramMax, _, _ := m.resolvedTopologySummary()
	if workers == 0 {
		return 0, 0
	}
	return workers, ramMax
}

func bridgeEnvKey(name, suffix string) string {
	u := strings.ToUpper(strings.ReplaceAll(name, "-", "_"))
	if suffix == "" {
		return "BRIDGE_" + u
	}
	return "BRIDGE_" + u + "_" + suffix
}

func defaultBridgeHistory(b cli.BridgeMeta) string {
	if !b.History {
		return "-"
	}
	if b.Name == "imessage" {
		return "recent"
	}
	return "none"
}

func nonEmpty(s, fallback string) string {
	if s == "" {
		return fallback
	}
	return s
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func removeIfRegular(path string) error {
	info, err := os.Lstat(path)
	if err != nil {
		return err
	}
	if info.Mode()&os.ModeSymlink != 0 || !info.Mode().IsRegular() {
		return nil
	}
	return os.Remove(path)
}

func windowSlice(cursor, total, maxRows int) (int, int) {
	if total <= maxRows {
		return 0, total
	}
	start := cursor - maxRows/2
	if start < 0 {
		start = 0
	}
	end := start + maxRows
	if end > total {
		end = total
		start = end - maxRows
	}
	return start, end
}

func defaultBridges() []cli.BridgeMeta {
	return []cli.BridgeMeta{
		{Name: "whatsapp", Label: "WhatsApp", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "signal", Label: "Signal", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "telegram", Label: "Telegram", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true, ExtraSettings: []string{"BRIDGE_TELEGRAM_API_ID", "BRIDGE_TELEGRAM_API_HASH"}},
		{Name: "discord", Label: "Discord", Encryption: "discord", DoublePuppet: true, Relay: false, History: true, HistoryRecent: false, UsersAdmins: true},
		{Name: "slack", Label: "Slack", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "gmessages", Label: "Google Messages", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "gvoice", Label: "Google Voice", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "meta", Label: "Facebook Messenger", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "twitter", Label: "Twitter / X", Encryption: "unsupported", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "bluesky", Label: "Bluesky", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "linkedin", Label: "LinkedIn", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "imessage", Label: "iMessage", Encryption: "unsupported", DoublePuppet: false, Relay: false, History: true, HistoryRecent: true, UsersAdmins: false, ExtraSettings: []string{"BRIDGE_IMESSAGE_USER", "BRIDGE_IMESSAGE_BLUEBUBBLES_URL", "BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD"}},
		{Name: "irc", Label: "IRC (Heisenbridge)", Encryption: "unsupported", DoublePuppet: false, Relay: false, History: false, HistoryRecent: false, UsersAdmins: false, ExtraSettings: []string{"BRIDGE_IRC_OWNER", "BRIDGE_IRC_PORT", "BRIDGE_IRC_IDENTD"}},
		{Name: "steam", Label: "Steam", Encryption: "bridgev2", DoublePuppet: true, Relay: true, History: true, HistoryRecent: true, UsersAdmins: true},
		{Name: "email", Label: "Email (Postmoogle)", Encryption: "native", DoublePuppet: false, Relay: false, History: false, HistoryRecent: false, UsersAdmins: true, ExtraSettings: []string{"BRIDGE_EMAIL_DOMAIN", "BRIDGE_EMAIL_SMTP_PORT", "BRIDGE_EMAIL_MAX_SIZE", "BRIDGE_EMAIL_RELAY_HOST", "BRIDGE_EMAIL_RELAY_PORT", "BRIDGE_EMAIL_RELAY_USERNAME", "BRIDGE_EMAIL_RELAY_PASSWORD"}},
	}
}
