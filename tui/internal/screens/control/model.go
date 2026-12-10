package control

import (
	"fmt"
	"regexp"
	"strings"
	"time"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/guides"
	"eigenmatrix/tui/internal/screens/setup"
	"eigenmatrix/tui/internal/ui"
)

var renewTargetRe = regexp.MustCompile(`^[a-z0-9_-]+$`)

// Tab identifies the 10 tabs of the Server Control Center (keys 1-9, 0).
type Tab int

const (
	TabDashboard Tab = iota
	TabConfig
	TabBridges
	TabUsers
	TabRooms
	TabMedia
	TabFederation
	TabUpdates
	TabRecovery
	TabTroubleshoot
	TabCount
)

var tabLabels = []string{
	"1 Dash",
	"2 Config",
	"3 Bridges",
	"4 Users",
	"5 Rooms",
	"6 Media",
	"7 Fed",
	"8 Updates",
	"9 DR",
	"0 Debug",
}

var tabLabelsCompact = []string{
	"1:Dsh",
	"2:Cfg",
	"3:Brg",
	"4:Usr",
	"5:Rm",
	"6:Med",
	"7:Fed",
	"8:Upd",
	"9:DR",
	"0:Dbg",
}

// Messages emitted to the root app model.
type OpenSetupMsg struct {
	StartStep setup.Step
}

type RequestTTYMsg struct {
	Title string
	Args  []string
}

type RequestRunCmdMsg struct {
	Title string
	Args  []string
}

type RequestRefreshStateMsg struct{}

// OpenRollbackMsg asks the root app model to open the Config Rollback snapshot
// browser so the operator can inspect diffs and restore a prior config.env /
// integrations.env snapshot.
type OpenRollbackMsg struct{}

// Async data load messages.
type StatusLoadedMsg struct {
	Report *cli.StatusReport
	Err    error
}

type VersionLoadedMsg struct {
	Info *cli.VersionInfo
	Err  error
}

type ClientsLoadedMsg struct {
	Report *cli.ClientListReport
	Err    error
}

type BridgeHealthLoadedMsg struct {
	Report *cli.BridgeHealthReport
	Err    error
}

type PlanLoadedMsg struct {
	Report *cli.PlanReport
	Err    error
}

type SettingSavedMsg struct {
	Key        string
	Val        string
	RunUpAfter bool
	Err        error
}

type UsersLoadedMsg struct {
	Output string
	Err    error
}

type UserDevicesLoadedMsg struct {
	Report *cli.UserDevicesReport
	Err    error
}

type RoomsLoadedMsg struct {
	Report *cli.RoomListReport
	Err    error
}

type RoomDetailLoadedMsg struct {
	Report *cli.RoomDetailReport
	Err    error
}

type ReportsLoadedMsg struct {
	Report *cli.ReportListReport
	Err    error
}

type ReportDetailLoadedMsg struct {
	Report *cli.ReportDetailReport
	Err    error
}

type MediaLoadedMsg struct {
	Report *cli.MediaListReport
	Err    error
}

type FederationLoadedMsg struct {
	Report *cli.FederationListReport
	Err    error
}

type FederationDetailLoadedMsg struct {
	Report *cli.FederationDetailReport
	Err    error
}

type StatsLoadedMsg struct {
	Report *cli.ServerStatsReport
	Err    error
}

type UpdatesBundleLoadedMsg struct {
	Version      *cli.VersionInfo
	UpgradeCheck *cli.UpgradeCheckReport
	UpdateCheck  *cli.UpdateCheckReport
	UpdatePlan   *cli.UpdatePlanReport
	Err          error
}

type TroubleshootLoadedMsg struct {
	Report *cli.TroubleshootReport
	Err    error
}

type DoctorLoadedMsg struct {
	Report *cli.DoctorReport
	Err    error
}

type SecretsLoadedMsg struct {
	StatusOutput string
	RenewList    []string
	Err          error
}

type OffboardDryRunMsg struct {
	User   string
	Output string
	Err    error
}

type RestoreVerifyMsg struct {
	Archive string
	Output  string
	Err     error
}

type TopologyListLoadedMsg struct {
	Result *cli.TopologyListResult
	Err    error
}

type TopologyStatusLoadedMsg struct {
	Result *cli.TopologyStatusResult
	Err    error
}

type TopologyDetailsLoadedMsg struct {
	Result *cli.TopologyDetailsResult
	Err    error
}

type TopologyRecommendLoadedMsg struct {
	Result *cli.TopologyRecommendResult
	Err    error
}

type RedisStatusLoadedMsg struct {
	Result *cli.RedisStatusResult
	Err    error
}

type RedisCheckLoadedMsg struct {
	Result *cli.RedisCheckResult
	Err    error
}

type topoModalKind int

const (
	topoModalNone topoModalKind = iota
	topoModalPresets
	topoModalCustom
	topoModalRedis
	topoModalDiagram
)

type statusLevel int

const (
	statusOK statusLevel = iota
	statusWarn
	statusErr
)

type promptKind int

const (
	promptNone promptKind = iota
	promptAddUser
	promptSecretsEnable
	promptEditSetting
	promptClientSubdomain
	promptRoomJoin
	promptRoomMakeAdmin
	promptMediaTarget
	promptRoomSearch
	promptSaveCustomTopo
	promptRedisField
	promptCustomField
)

// Model implements the 10-tab Server Control Center.
type Model struct {
	client cli.Client
	schema *cli.SettingsSchema
	state  *cli.ConfigState
	theme  ui.Theme

	ActiveTab Tab

	// Tab 1: Dashboard
	Version   *cli.VersionInfo
	Status    *cli.StatusReport
	StatusErr string

	// Tab 2: Config & Clients (sub-views: 0=Settings, 1=Web Clients, 2=Scaling & Topology, 3=Change Preview)
	ConfigSub     int
	SettingsTier  string // all | shown | advanced
	SearchInput   textinput.Model
	Searching     bool
	SettingCursor int
	Clients       *cli.ClientListReport
	ClientsErr    string
	ClientCursor  int
	Plan          *cli.PlanReport
	PlanErr       string

	// Tab 2 Sub-view 2: Scaling, Topology & Redis
	TopologyList      *cli.TopologyListResult
	TopologyStatus    *cli.TopologyStatusResult
	TopologyDetails   *cli.TopologyDetailsResult
	TopologyRecommend *cli.TopologyRecommendResult
	RedisStatus       *cli.RedisStatusResult
	RedisCheck        *cli.RedisCheckResult
	TopologyErr       string
	RedisErr          string
	TopoCursor        int
	TopoModal         topoModalKind
	PresetCursor      int
	CustomCursor      int
	CustomDraft       customTopoDraft
	RedisCursor       int
	RedisDraft        redisModeDraft
	DiagramScroll     int
	topoCacheDirty    bool

	// Tab 3: Bridges & Bots
	BridgeHealth    *cli.BridgeHealthReport
	BridgeHealthErr string
	BridgeCursor    int
	SvcModal        *serviceConfigModal

	// Tab 4: Users & Sessions
	UsersOut        string
	UsersErr        string
	UserNames       []string
	UsersCursor     int
	UserDevices     *cli.UserDevicesReport
	DevicesErr      string
	DeviceCursor    int
	ViewingDevices  bool
	OffboardPending string
	OffboardPreview string

	// Tab 5: Rooms & Reports (sub-views: 0=Rooms, 1=Reports)
	RoomsSub     int
	RoomSearch   string
	Rooms        *cli.RoomListReport
	RoomsErr     string
	RoomCursor   int
	RoomDetail   *cli.RoomDetailReport
	ViewingRoom  bool
	Reports      *cli.ReportListReport
	ReportsErr   string
	ReportCursor int
	ReportDetail *cli.ReportDetailReport
	ViewingRep   bool

	// Tab 6: Media & Quarantine
	MediaScope  string // user | room
	MediaTarget string
	Media       *cli.MediaListReport
	MediaErr    string
	MediaCursor int

	// Tab 7: Federation & Stats
	Stats         *cli.ServerStatsReport
	StatsErr      string
	Federation    *cli.FederationListReport
	FederationErr string
	FedCursor     int
	FedDetail     *cli.FederationDetailReport

	// Tab 8: Updates & Rollback
	UpgradeCheck  *cli.UpgradeCheckReport
	UpdateCheck   *cli.UpdateCheckReport
	UpdatePlan    *cli.UpdatePlanReport
	UpdatesErr    string
	Rollbacks     []cli.RollbackGen
	UpdatesCursor int

	// Tab 9: Disaster Recovery + Guided Restoration Wizard
	Backups          []cli.BackupArchive
	BackupsErr       string
	BackupsCursor    int
	RestoreWizard    bool
	RestoreStep      int // 0=select archive, 1=inspect/verify, 2=target paths/key, 3=confirm
	RestoreArchive   int
	RestoreTarget    cli.BackupArchive // snapshot of archive selected when entering Step 1
	RestoreForce     bool              // --force flag for restoring over an existing server
	RestoreVerifyOut string
	RestoreVerifyErr string

	// Tab 0: Troubleshooting (sub-views: 0=Network & TLS, 1=Doctor, 2=Logs & Secrets)
	DebugSub     int
	Troubleshoot *cli.TroubleshootReport
	TroubErr     string
	Doctor       *cli.DoctorReport
	DoctorErr    string
	DoctorFilter string // all | fail | hint | ok | skip
	DoctorCursor int
	SecretsOut   string
	SecretsErr   string
	RenewItems   []string
	SecretsPane  int // 0=logs picker, 1=renew targets
	LogsCursor   int
	RenewCursor  int

	// Shared interactive prompts & confirmations
	PromptMode      promptKind
	PromptInput     textinput.Model
	PromptToggle    bool
	PromptContext   string // e.g. setting name, client name, room ID
	PromptErr       string
	ConfirmAction   string
	ConfirmArgs     []string
	ConfirmTTY      bool
	ConfirmRefresh  bool

	LoadingNote string
	StatusNote  string
	StatusLevel statusLevel
}

func (m *Model) setStatusOK(s string) {
	m.StatusNote = s
	m.StatusLevel = statusOK
}

// SetStatusOK sets an informational/success status banner from the root app model.
func (m *Model) SetStatusOK(s string) {
	m.setStatusOK(s)
}

func (m *Model) setStatusWarn(s string) {
	m.StatusNote = s
	m.StatusLevel = statusWarn
}

// SetStatusWarn sets a warning status banner from the root app model.
func (m *Model) SetStatusWarn(s string) {
	m.setStatusWarn(s)
}

func (m *Model) setStatusErr(s string) {
	m.StatusNote = s
	m.StatusLevel = statusErr
}

// SetStatusErr sets an error status banner from the root app model.
func (m *Model) SetStatusErr(s string) {
	m.setStatusErr(s)
}

func (m *Model) clearStatus() {
	m.StatusNote = ""
	m.StatusLevel = statusOK
}

// New constructs the 10-tab Server Control Center model.
func New(client cli.Client, schema *cli.SettingsSchema, state *cli.ConfigState, theme ui.Theme) Model {
	si := textinput.New()
	si.Placeholder = "filter settings by name or description..."
	si.CharLimit = 80
	si.Width = 34

	pi := textinput.New()
	pi.CharLimit = 256
	pi.Width = 44

	m := Model{
		client:       client,
		schema:       schema,
		state:        state,
		theme:        theme,
		DoctorFilter: "all",
		SettingsTier: "all",
		MediaScope:   "user",
		SearchInput:  si,
		PromptInput:  pi,
	}
	m.refreshLocalLists()
	return m
}

// UpdateState refreshes ConfigState in place without resetting the active tab.
func (m *Model) UpdateState(state *cli.ConfigState) {
	if state == nil {
		return
	}
	m.state = state
	// Invalidate cached topology details/list so subsequent mutations (quick-scale,
	// preset switch, custom save/delete) never read stale role counts or presets.
	if m.TopologyDetails != nil || m.TopologyList != nil {
		m.topoCacheDirty = true
	}
	m.TopologyDetails = nil
	m.TopologyList = nil
	m.refreshLocalLists()
}

func (m *Model) refreshLocalLists() {
	if m.state != nil {
		m.Rollbacks = append([]cli.RollbackGen(nil), m.state.RollbackGens...)
	} else {
		m.Rollbacks = nil
	}
	if m.client == nil {
		return
	}
	backupDir := "./backups"
	if m.state != nil {
		if m.state.BackupDir != "" {
			backupDir = m.state.BackupDir
		} else if bd := m.state.ConfigValues["BACKUP_DIR"]; bd != "" {
			backupDir = bd
		}
	}
	if bks, err := m.client.ListBackups(backupDir); err == nil {
		m.Backups = bks
		m.BackupsErr = ""
		if m.RestoreArchive >= len(m.Backups) {
			m.RestoreArchive = 0
		}
	} else {
		m.BackupsErr = cli.SanitizeLine(err.Error())
	}
}

// IsCapturingInput returns true when search, modal prompt, service modal, topology modal, or confirmation is capturing keys.
func (m Model) IsCapturingInput() bool {
	return m.Searching || m.PromptMode != promptNone || m.OffboardPending != "" || m.ConfirmAction != "" || m.SvcModal != nil || m.TopoModal != topoModalNone
}

// Update handles async data messages and keyboard navigation across all 10 tabs.
func (m Model) Update(msg tea.Msg) (Model, tea.Cmd) {
	switch msg := msg.(type) {
	case StatusLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.StatusErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Status = msg.Report
			m.StatusErr = ""
		}
		m.refreshLocalLists()
		return m, nil

	case VersionLoadedMsg:
		if msg.Err == nil && msg.Info != nil {
			m.Version = msg.Info
		}
		return m, nil

	case ClientsLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.ClientsErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Clients = msg.Report
			m.ClientsErr = ""
		}
		return m, nil

	case BridgeHealthLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.BridgeHealthErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.BridgeHealth = msg.Report
			m.BridgeHealthErr = ""
		}
		return m, nil

	case PlanLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.PlanErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Plan = msg.Report
			m.PlanErr = ""
		}
		return m, nil

	case SettingSavedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			errTxt := cli.SanitizeLine(msg.Err.Error())
			if m.SvcModal != nil {
				m.SvcModal.Err = errTxt
				m.clearStatus()
			} else {
				m.setStatusErr("Save error: " + errTxt)
			}
			return m, nil
		}
		if m.SvcModal != nil {
			m.SvcModal = nil
		}
		if msg.RunUpAfter {
			m.setStatusOK("Saved " + msg.Key + " — running 'eigenmatrix up'")
			return m, tea.Batch(
				func() tea.Msg { return RequestRefreshStateMsg{} },
				func() tea.Msg { return RequestTTYMsg{Title: "Apply Changes (eigenmatrix up)", Args: []string{"up"}} },
			)
		}
		m.setStatusOK("Saved " + msg.Key + " — press [u] to apply with 'eigenmatrix up'")
		return m, func() tea.Msg { return RequestRefreshStateMsg{} }

	case UsersLoadedMsg:
		m.LoadingNote = ""
		m.UsersOut = cli.SanitizeTerminal(msg.Output)
		if msg.Err != nil {
			errTxt := cli.SanitizeLine(msg.Err.Error())
			if first := strings.TrimSpace(m.UsersOut); first != "" {
				if idx := strings.IndexByte(first, '\n'); idx >= 0 {
					first = strings.TrimSpace(first[:idx])
				}
				if first != "" {
					errTxt = first
				}
			}
			m.UsersErr = errTxt
		} else {
			m.UsersErr = ""
			m.UserNames = parseUserList(m.UsersOut)
		}
		return m, nil

	case UserDevicesLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.DevicesErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.UserDevices = msg.Report
			m.DevicesErr = ""
			m.DeviceCursor = 0
			m.ViewingDevices = true
		}
		return m, nil

	case RoomsLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.RoomsErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Rooms = msg.Report
			m.RoomsErr = ""
			m.RoomCursor = 0
		}
		return m, nil

	case RoomDetailLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.RoomsErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.RoomDetail = msg.Report
			m.ViewingRoom = true
		}
		return m, nil

	case ReportsLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.ReportsErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Reports = msg.Report
			m.ReportsErr = ""
			m.ReportCursor = 0
		}
		return m, nil

	case ReportDetailLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.ReportsErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.ReportDetail = msg.Report
			m.ViewingRep = true
		}
		return m, nil

	case MediaLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.MediaErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Media = msg.Report
			m.MediaErr = ""
			m.MediaCursor = 0
		}
		return m, nil

	case FederationLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.FederationErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Federation = msg.Report
			m.FederationErr = ""
			m.FedCursor = 0
		}
		return m, nil

	case FederationDetailLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.FederationErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.FedDetail = msg.Report
			m.FederationErr = ""
		}
		return m, nil

	case StatsLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.StatsErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Stats = msg.Report
			m.StatsErr = ""
		}
		return m, nil

	case UpdatesBundleLoadedMsg:
		m.LoadingNote = ""
		if msg.Version != nil {
			m.Version = msg.Version
		}
		if msg.UpgradeCheck != nil {
			m.UpgradeCheck = msg.UpgradeCheck
		}
		if msg.UpdateCheck != nil {
			m.UpdateCheck = msg.UpdateCheck
		}
		if msg.UpdatePlan != nil {
			m.UpdatePlan = msg.UpdatePlan
		}
		if msg.Err != nil {
			m.UpdatesErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.UpdatesErr = ""
		}
		m.refreshLocalLists()
		return m, nil

	case TroubleshootLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.TroubErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Troubleshoot = msg.Report
			m.TroubErr = ""
		}
		return m, nil

	case DoctorLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.DoctorErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.Doctor = msg.Report
			m.DoctorErr = ""
			m.DoctorCursor = 0
		}
		return m, nil

	case SecretsLoadedMsg:
		m.LoadingNote = ""
		m.SecretsOut = cli.SanitizeTerminal(msg.StatusOutput)
		m.RenewItems = msg.RenewList
		if msg.Err != nil {
			m.SecretsErr = cli.SanitizeLine(msg.Err.Error())
		} else {
			m.SecretsErr = ""
		}
		return m, nil

	case OffboardDryRunMsg:
		m.LoadingNote = ""
		m.OffboardPending = msg.User
		if msg.Output != "" {
			m.OffboardPreview = cli.SanitizeTerminal(msg.Output)
		} else if msg.Err != nil {
			m.OffboardPreview = cli.SanitizeLine(msg.Err.Error())
		}
		return m, nil

	case RestoreVerifyMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.RestoreVerifyErr = cli.SanitizeLine(msg.Err.Error())
			m.RestoreVerifyOut = cli.SanitizeTerminal(msg.Output)
		} else {
			m.RestoreVerifyErr = ""
			m.RestoreVerifyOut = cli.SanitizeTerminal(msg.Output)
		}
		return m, nil

	case TopologyListLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.TopologyErr = cli.SanitizeLine(msg.Err.Error())
		} else if msg.Result != nil {
			m.TopologyList = msg.Result
			m.TopologyErr = ""
			if m.TopologyDetails != nil {
				m.topoCacheDirty = false
			}
		}
		return m, nil

	case TopologyStatusLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.TopologyErr = cli.SanitizeLine(msg.Err.Error())
		} else if msg.Result != nil {
			m.TopologyStatus = msg.Result
			m.TopologyErr = ""
		}
		return m, nil

	case TopologyDetailsLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.TopologyErr = cli.SanitizeLine(msg.Err.Error())
		} else if msg.Result != nil {
			m.TopologyDetails = msg.Result
			if m.TopologyList != nil {
				m.topoCacheDirty = false
			}
		}
		return m, nil

	case TopologyRecommendLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.TopologyErr = cli.SanitizeLine(msg.Err.Error())
		} else if msg.Result != nil {
			m.TopologyRecommend = msg.Result
			m.TopologyErr = ""
		}
		return m, nil

	case RedisStatusLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.RedisErr = cli.SanitizeLine(msg.Err.Error())
		} else if msg.Result != nil {
			m.RedisStatus = msg.Result
			m.RedisErr = ""
		}
		return m, nil

	case RedisCheckLoadedMsg:
		m.LoadingNote = ""
		if msg.Err != nil {
			m.RedisErr = cli.SanitizeLine(msg.Err.Error())
			m.setStatusErr("Redis check error: " + cli.SanitizeLine(msg.Err.Error()))
		} else if msg.Result != nil {
			m.RedisCheck = msg.Result
			m.RedisErr = ""
			if msg.Result.OK {
				m.setStatusOK("Redis check passed")
			} else {
				m.setStatusWarn("Redis check reported failures (see steps)")
			}
		}
		return m, nil

	case tea.KeyMsg:
		if m.OffboardPending != "" {
			return m.updateOffboardConfirm(msg)
		}
		if m.PromptMode != promptNone {
			return m.updateModalPrompt(msg)
		}
		if m.ConfirmAction != "" {
			return m.updateGenericConfirm(msg)
		}
		if m.SvcModal != nil {
			return m.updateServiceModal(msg)
		}
		if m.TopoModal != topoModalNone {
			return m.updateTopologyModal(msg.String())
		}
		if m.Searching {
			return m.updateSearchInput(msg)
		}
		return m.updateKey(msg)
	}
	return m, nil
}

func (m Model) updateOffboardConfirm(msg tea.KeyMsg) (Model, tea.Cmd) {
	switch msg.String() {
	case "y", "Y":
		user := m.OffboardPending
		m.OffboardPending = ""
		m.OffboardPreview = ""
		return m, func() tea.Msg {
			return RequestTTYMsg{Title: "Offboard " + user, Args: []string{"user", "offboard", user}}
		}
	case "n", "N", "esc":
		m.OffboardPending = ""
		m.OffboardPreview = ""
		m.setStatusWarn("Offboard cancelled")
		return m, nil
	}
	return m, nil
}

func (m Model) updateModalPrompt(msg tea.KeyMsg) (Model, tea.Cmd) {
	switch msg.String() {
	case "esc":
		wasFirstAdmin := m.PromptMode == promptAddUser && m.PromptContext == "first-admin"
		m.PromptMode = promptNone
		m.PromptErr = ""
		m.PromptContext = ""
		m.PromptInput.Blur()
		if wasFirstAdmin {
			m.setStatusWarn("Skipped admin account creation — press 'a' in Users anytime to create one.")
		}
		return m, nil
	case "tab":
		m.PromptToggle = !m.PromptToggle
		return m, nil
	case "enter":
		val := strings.TrimSpace(m.PromptInput.Value())
		switch m.PromptMode {
		case promptAddUser:
			if !cli.ValidateUserArg(val) {
				m.PromptErr = "Enter a valid username (lowercase a-z, 0-9, ._=/+-, not starting with '-') or @user:domain"
				return m, nil
			}
			internalAdmin := "eigenmatrix-admin"
			if m.state != nil && m.state.ConfigValues["EIGENMATRIX_ADMIN_USER"] != "" {
				internalAdmin = m.state.ConfigValues["EIGENMATRIX_ADMIN_USER"]
			}
			lp := val
			if strings.HasPrefix(lp, "@") {
				lp = strings.TrimPrefix(lp, "@")
				if idx := strings.IndexByte(lp, ':'); idx >= 0 {
					lp = lp[:idx]
				}
			}
			if lp == internalAdmin {
				m.PromptErr = fmt.Sprintf("%q is reserved for Eigenmatrix's internal service account; pick a personal username", internalAdmin)
				return m, nil
			}
			args := []string{"user", "add", val}
			if m.PromptToggle {
				args = append(args, "--admin")
			}
			title := "Add Matrix User: " + val
			if m.PromptContext == "first-admin" {
				title = "Create Admin Account: " + val
			}
			m.closePrompt()
			return m, func() tea.Msg { return RequestTTYMsg{Title: title, Args: args} }

		case promptSecretsEnable:
			hasConfiguredKey := m.state != nil &&
				(m.state.ConfigValues["SECRETS_IDENTITY"] != "" || m.state.ConfigValues["SECRETS_IDENTITY_COMMAND"] != "")
			var args []string
			if val == "" {
				if !hasConfiguredKey {
					m.PromptErr = "Enter a key output file path outside DATA_DIR/BACKUP_DIR"
					return m, nil
				}
				args = []string{"secrets", "enable"}
			} else {
				if !cli.ValidateSafePath(val) {
					m.PromptErr = "Key file path must not start with '-' or contain control characters"
					return m, nil
				}
				args = []string{"secrets", "enable", "--save", val}
				if m.PromptToggle {
					args = append(args, "--passphrase")
				}
			}
			m.closePrompt()
			return m, func() tea.Msg { return RequestTTYMsg{Title: "Enable Secrets Encryption", Args: args} }

		case promptEditSetting:
			key := m.PromptContext
			if strings.Contains(val, cli.RedactedSentinel) {
				m.PromptErr = "Value cannot contain literal " + cli.RedactedSentinel
				return m, nil
			}
			if val == "true" {
				if desc, ok := m.findServiceDescriptorByEnableKey(key); ok {
					if reason := m.checkServicePreconditions(desc); reason != "" {
						m.PromptErr = reason
						return m, nil
					}
					if missing := m.missingRequiredFields(desc, nil); len(missing) > 0 {
						m.closePrompt()
						return m.openServiceModal(desc, true, "Complete required fields below, then press [s] Save or [u] Save & Apply")
					}
				}
			}
			m.closePrompt()
			m.LoadingNote = "Saving " + key + "..."
			return m, m.SaveSingleSettingCmd(key, val)

		case promptClientSubdomain:
			cname := m.PromptContext
			if !cli.ValidateClientName(cname) || !cli.ValidateSubdomain(val) {
				m.PromptErr = "Enter a valid DNS subdomain (e.g. cinny.example.com)"
				return m, nil
			}
			m.closePrompt()
			return m, func() tea.Msg {
				return RequestRunCmdMsg{Title: "Configure " + cname, Args: []string{"client", "configure", cname, "--host", val}}
			}

		case promptRoomJoin:
			rid := m.PromptContext
			if !cli.ValidateRoomID(rid) || !cli.ValidateUserArg(val) {
				m.PromptErr = "Enter a valid localpart or @user:domain"
				return m, nil
			}
			m.closePrompt()
			return m, func() tea.Msg {
				return RequestRunCmdMsg{Title: "Join user to room", Args: []string{"room", "join", rid, val}}
			}

		case promptRoomMakeAdmin:
			rid := m.PromptContext
			if !cli.ValidateRoomID(rid) || !cli.ValidateUserArg(val) {
				m.PromptErr = "Enter a valid localpart or @user:domain"
				return m, nil
			}
			m.closePrompt()
			return m, func() tea.Msg {
				return RequestRunCmdMsg{Title: "Make room admin", Args: []string{"room", "make-admin", rid, val}}
			}

		case promptRoomSearch:
			if strings.HasPrefix(val, "-") || cli.HasControlChars(val) {
				m.PromptErr = "Search term must not start with '-' or contain control characters"
				return m, nil
			}
			m.RoomSearch = val
			m.closePrompt()
			m.LoadingNote = "Searching rooms..."
			return m, m.LoadRoomsCmd(val)

		case promptMediaTarget:
			if m.MediaScope == "user" && !cli.ValidateUserArg(val) {
				m.PromptErr = "Enter a valid username or @user:domain"
				return m, nil
			}
			if m.MediaScope == "room" && !cli.ValidateRoomID(val) {
				m.PromptErr = "Enter a valid room ID (!opaque:domain)"
				return m, nil
			}
			m.MediaTarget = val
			m.closePrompt()
			m.LoadingNote = "Listing media for " + val + "..."
			return m, m.LoadMediaCmd(m.MediaScope, val)

		case promptSaveCustomTopo:
			args, err := cli.TopologySaveCustomArgs(val)
			if err != nil {
				m.PromptErr = err.Error()
				return m, nil
			}
			m.closePrompt()
			return m, func() tea.Msg {
				return RequestRunCmdMsg{Title: "Save custom topology: custom:" + val, Args: args}
			}

		case promptRedisField:
			key := m.PromptContext
			if err := m.applyRedisDraftEdit(key, val); err != nil {
				m.PromptErr = err.Error()
				return m, nil
			}
			m.closePrompt()
			return m, nil

		case promptCustomField:
			key := m.PromptContext
			if err := m.applyCustomDraftEdit(key, val); err != nil {
				m.PromptErr = err.Error()
				return m, nil
			}
			m.closePrompt()
			return m, nil
		}
	}
	var cmd tea.Cmd
	m.PromptInput, cmd = m.PromptInput.Update(msg)
	m.PromptErr = ""
	return m, cmd
}

func (m *Model) closePrompt() {
	m.PromptMode = promptNone
	m.PromptErr = ""
	m.PromptContext = ""
	m.PromptInput.Blur()
}

func (m Model) updateGenericConfirm(msg tea.KeyMsg) (Model, tea.Cmd) {
	switch msg.String() {
	case "y", "Y":
		title := m.ConfirmAction
		args := append([]string(nil), m.ConfirmArgs...)
		useTTY := m.ConfirmTTY
		m.ConfirmAction = ""
		m.ConfirmArgs = nil
		m.ConfirmTTY = false
		m.ConfirmRefresh = false
		if useTTY {
			return m, func() tea.Msg { return RequestTTYMsg{Title: title, Args: args} }
		}
		return m, func() tea.Msg { return RequestRunCmdMsg{Title: title, Args: args} }
	case "n", "N", "esc":
		m.ConfirmAction = ""
		m.ConfirmArgs = nil
		m.ConfirmTTY = false
		m.ConfirmRefresh = false
		m.setStatusWarn("Action cancelled")
		return m, nil
	}
	return m, nil
}

func (m Model) updateSearchInput(msg tea.KeyMsg) (Model, tea.Cmd) {
	switch msg.String() {
	case "enter", "esc":
		m.Searching = false
		m.SearchInput.Blur()
		m.SettingCursor = 0
		return m, nil
	}
	var cmd tea.Cmd
	m.SearchInput, cmd = m.SearchInput.Update(msg)
	m.SettingCursor = 0
	return m, cmd
}

func (m Model) updateKey(msg tea.KeyMsg) (Model, tea.Cmd) {
	k := msg.String()

	// Global Control Center tab switching (1-9, 0, Tab/Shift+Tab, [/]).
	switch k {
	case "1":
		return m.switchTab(TabDashboard)
	case "2":
		return m.switchTab(TabConfig)
	case "3":
		return m.switchTab(TabBridges)
	case "4":
		return m.switchTab(TabUsers)
	case "5":
		return m.switchTab(TabRooms)
	case "6":
		return m.switchTab(TabMedia)
	case "7":
		return m.switchTab(TabFederation)
	case "8":
		return m.switchTab(TabUpdates)
	case "9":
		return m.switchTab(TabRecovery)
	case "0":
		return m.switchTab(TabTroubleshoot)
	case "tab", "]":
		return m.switchTab((m.ActiveTab + 1) % TabCount)
	case "shift+tab", "[":
		return m.switchTab((m.ActiveTab + TabCount - 1) % TabCount)
	}

	switch m.ActiveTab {
	case TabDashboard:
		return m.updateDashboard(k)
	case TabConfig:
		return m.updateConfigTab(k)
	case TabBridges:
		return m.updateBridgesTab(k)
	case TabUsers:
		return m.updateUsersTab(k)
	case TabRooms:
		return m.updateRoomsTab(k)
	case TabMedia:
		return m.updateMediaTab(k)
	case TabFederation:
		return m.updateFederationTab(k)
	case TabUpdates:
		return m.updateUpdatesTab(k)
	case TabRecovery:
		return m.updateRecoveryTab(k)
	case TabTroubleshoot:
		return m.updateTroubleshootTab(k)
	}
	return m, nil
}

func (m Model) switchTab(t Tab) (Model, tea.Cmd) {
	m.ActiveTab = t
	m.clearStatus()
	if m.client == nil {
		return m, nil
	}
	switch t {
	case TabDashboard:
		if m.Status == nil {
			m.LoadingNote = "Loading status & stats..."
			return m, m.RefreshAllCmd()
		}
	case TabConfig:
		if m.ConfigSub == 1 && m.Clients == nil {
			m.LoadingNote = "Loading web clients..."
			return m, m.LoadClientsCmd()
		}
		if m.ConfigSub == 2 && m.TopologyStatus == nil {
			m.LoadingNote = "Loading topology & Redis status..."
			return m, m.LoadTopologyBundleCmd()
		}
		if m.ConfigSub == 3 && m.Plan == nil {
			m.LoadingNote = "Computing config plan..."
			return m, m.LoadPlanCmd()
		}
	case TabBridges:
		if m.BridgeHealth == nil {
			m.LoadingNote = "Checking bridge health..."
			return m, tea.Batch(m.LoadBridgeHealthCmd(), m.LoadStatusCmd())
		}
	case TabUsers:
		if m.UsersOut == "" {
			m.LoadingNote = "Listing users..."
			return m, m.LoadUsersCmd()
		}
	case TabRooms:
		if m.RoomsSub == 0 && m.Rooms == nil {
			m.LoadingNote = "Listing rooms..."
			return m, m.LoadRoomsCmd(m.RoomSearch)
		}
		if m.RoomsSub == 1 && m.Reports == nil {
			m.LoadingNote = "Listing reports..."
			return m, m.LoadReportsCmd()
		}
	case TabFederation:
		if m.Stats == nil || m.Federation == nil {
			m.LoadingNote = "Loading stats & federation..."
			return m, tea.Batch(m.LoadStatsCmd(), m.LoadFederationCmd())
		}
	case TabUpdates:
		if m.UpdateCheck == nil || m.UpdatePlan == nil {
			m.LoadingNote = "Checking updates & upgrade compatibility..."
			return m, m.LoadUpdatesBundleCmd()
		}
	case TabRecovery:
		m.refreshLocalLists()
	case TabTroubleshoot:
		if m.DebugSub == 0 && m.Troubleshoot == nil {
			m.LoadingNote = "Running troubleshoot checks..."
			return m, m.LoadTroubleshootCmd()
		}
		if m.DebugSub == 1 && m.Doctor == nil {
			m.LoadingNote = "Running doctor --json..."
			return m, m.LoadDoctorCmd()
		}
		if m.DebugSub == 2 && m.SecretsOut == "" {
			m.LoadingNote = "Loading secrets status..."
			return m, m.LoadSecretsCmd()
		}
	}
	return m, nil
}

// RenderTabBar renders the top 10-tab navigation strip (1-9, 0).
func (m Model) RenderTabBar(width int) string {
	renderSet := func(labels []string) string {
		var tabs []string
		for i, lbl := range labels {
			if Tab(i) == m.ActiveTab {
				tabs = append(tabs, m.theme.TabActive.Render(lbl))
			} else {
				tabs = append(tabs, m.theme.TabInactive.Render(lbl))
			}
		}
		return strings.Join(tabs, "")
	}
	bar := renderSet(tabLabels)
	if lipgloss.Width(bar) > width {
		bar = renderSet(tabLabelsCompact)
	}
	return bar
}

// ViewMain renders the active Control Center tab inside the main pane.
func (m Model) ViewMain(width int) string {
	if m.OffboardPending != "" {
		return m.renderOffboardModal(width)
	}
	if m.PromptMode != promptNone {
		return m.renderPromptModal(width)
	}
	if m.ConfirmAction != "" {
		return m.theme.RenderPermanentBox(fmt.Sprintf(
			"Confirm Action\n\n%s\n\nPress [y] to proceed or [n / Esc] to cancel.",
			cli.SanitizeTerminal(m.ConfirmAction),
		), width)
	}

	var body string
	if m.SvcModal != nil {
		body = m.renderServiceModal(width)
	} else if m.TopoModal != topoModalNone {
		body = m.renderTopologyModal(width)
	} else {
		switch m.ActiveTab {
		case TabDashboard:
			body = m.renderDashboard(width)
		case TabConfig:
			body = m.renderConfigTab(width)
		case TabBridges:
			body = m.renderBridgesTab(width)
		case TabUsers:
			body = m.renderUsersTab(width)
		case TabRooms:
			body = m.renderRoomsTab(width)
		case TabMedia:
			body = m.renderMediaTab(width)
		case TabFederation:
			body = m.renderFederationTab(width)
		case TabUpdates:
			body = m.renderUpdatesTab(width)
		case TabRecovery:
			body = m.renderRecoveryTab(width)
		case TabTroubleshoot:
			body = m.renderTroubleshootTab(width)
		}
	}

	noteW := maxInt(20, width-2)
	if m.LoadingNote != "" {
		body += "\n\n" + m.theme.BadgeInfo.Render(hardWrap("⏳ "+cli.SanitizeLine(m.LoadingNote), noteW))
	} else if m.StatusNote != "" && m.SvcModal == nil {
		var badge lipgloss.Style
		switch m.StatusLevel {
		case statusErr:
			badge = m.theme.BadgeErr
		case statusWarn:
			badge = m.theme.BadgeWarn
		default:
			badge = m.theme.BadgeOK
		}
		body += "\n\n" + badge.Render(hardWrap(cli.SanitizeLine(m.StatusNote), noteW))
	}
	return body
}

func (m Model) renderPromptModal(width int) string {
	var title, subtitle, toggleLabel, help string
	switch m.PromptMode {
	case promptAddUser:
		if m.PromptContext == "first-admin" {
			title = "First-Time Setup: Create Your Matrix Admin Account"
			if m.state != nil && m.state.ConfigValues["PASSWORDS"] == "false" {
				subtitle = "Your server is up! Enter your Matrix username to create a passwordless admin account for OIDC sign-in (or Esc to skip)."
				help = "Enter: create admin account on TTY  •  Tab: toggle --admin  •  Esc: skip"
			} else {
				subtitle = "Your server is up! Enter your personal admin username; pressing Enter runs 'eigenmatrix user add' on the terminal to set your password securely (or Esc to skip)."
				help = "Enter: create account & set password on TTY  •  Tab: toggle --admin  •  Esc: skip"
			}
		} else {
			title = "Add Matrix User (TTY handoff to 'eigenmatrix user add')"
			help = "Enter: launch 'eigenmatrix user add' on TTY  •  Tab: toggle --admin  •  Esc: cancel"
		}
		toggleLabel = fmt.Sprintf("Server admin (--admin): %s  (Tab to toggle)", onOff(m.PromptToggle))
	case promptSecretsEnable:
		title = "Enable Secrets Encryption (TTY handoff to 'eigenmatrix secrets enable')"
		toggleLabel = fmt.Sprintf("Protect key with passphrase (--passphrase): %s  (Tab to toggle)", onOff(m.PromptToggle))
		help = "Enter: launch 'eigenmatrix secrets enable' on TTY  •  Tab: toggle --passphrase  •  Esc: cancel"
	case promptEditSetting:
		title = "Edit Setting: " + m.PromptContext
		help = "Enter: validate & save atomically  •  (empty resets to default)  •  Esc: cancel"
	case promptClientSubdomain:
		title = "Configure Subdomain for Web Client: " + m.PromptContext
		help = "Enter: run 'eigenmatrix client configure <name> --host <subdomain>'  •  Esc: cancel"
	case promptRoomJoin:
		title = "Join User to Room " + cli.SanitizeLine(m.PromptContext)
		help = "Enter: run 'eigenmatrix room join'  •  Esc: cancel"
	case promptRoomMakeAdmin:
		title = "Make User Room Admin in " + cli.SanitizeLine(m.PromptContext)
		help = "Enter: run 'eigenmatrix room make-admin'  •  Esc: cancel"
	case promptRoomSearch:
		title = "Search Matrix Rooms (room list --search)"
		help = "Enter: search (blank clears filter)  •  Esc: cancel"
	case promptMediaTarget:
		title = fmt.Sprintf("List Media by %s", strings.ToUpper(m.MediaScope))
		help = "Enter: run 'eigenmatrix media list --json'  •  Esc: cancel"
	case promptSaveCustomTopo:
		title = "Save Named Custom Topology ('eigenmatrix topology save-custom <name>')"
		help = "Enter lowercase name (a-z, 0-9, '-', '_', max 32 chars)  •  Esc: cancel"
	case promptRedisField:
		title = "Edit Redis Setting: " + cli.SanitizeLine(m.PromptContext)
		help = "Enter: update draft value  •  Esc: cancel"
	case promptCustomField:
		title = "Edit Custom Topology Setting: " + cli.SanitizeLine(m.PromptContext)
		help = "Enter: update draft value ('-' for unlimited)  •  Esc: cancel"
	}
	lines := []string{
		m.theme.SectionTitle.Render(title),
	}
	if subtitle != "" {
		lines = append(lines, m.theme.Muted.Render(subtitle))
	}
	lines = append(lines, m.PromptInput.View())
	if toggleLabel != "" {
		lines = append(lines, m.theme.BadgeInfo.Render(toggleLabel))
	}
	if m.PromptErr != "" {
		lines = append(lines, m.theme.BadgeErr.Render("Error: "+m.PromptErr))
	}
	lines = append(lines, m.theme.Muted.Render(help))
	cardW := width - 2
	if cardW < 36 {
		cardW = 36
	}
	return m.theme.CardActive.Width(cardW).Render(strings.Join(lines, "\n\n"))
}

// CurrentGuide returns contextual Details & Implications for the active Control Center tab/selection.
func (m Model) CurrentGuide() guides.Entry {
	if m.SvcModal != nil {
		return m.serviceModalGuide()
	}
	switch m.ActiveTab {
	case TabDashboard:
		return guides.Entry{
			Title:   "Server Dashboard",
			Summary: "Live operational overview backed by 'eigenmatrix status --json --stats', 'topology status --json', and 'update --check --json'.",
			Options: []string{
				"Live per-container CPU %, memory usage/limit, uptime, topology/Redis strip, and storage bars.",
				"[u] up (TTY)  •  [r] restart  •  [d] down  •  [s] scaling & topology  •  [p] change preview  •  [R] refresh",
			},
			Implications: []string{
				"Every mutation delegates directly to './eigenmatrix' so locking, permission checks, and secret redaction stay enforced.",
			},
			DocRef: "docs/monitoring.md",
		}
	case TabConfig:
		switch m.ConfigSub {
		case 0:
			settings := m.filteredSettings()
			if m.SettingCursor >= 0 && m.SettingCursor < len(settings) {
				return guides.ForSetting(settings[m.SettingCursor])
			}
		case 1:
			clients := m.knownClientRows()
			if m.ClientCursor >= 0 && m.ClientCursor < len(clients) {
				if e, ok := guides.Lookup("client:" + clients[m.ClientCursor].Name); ok {
					return e
				}
			}
			if e, ok := guides.Lookup("step:clients"); ok {
				return e
			}
		case 2:
			return m.topologyGuide()
		case 3:
			return guides.Entry{
				Title:   "Live Change Preview (config plan)",
				Summary: "Read-only preview from 'eigenmatrix config plan --diff --json' showing modified files, restarting containers, and redacted unified diffs.",
				Options: []string{
					"[p] / [R] Refresh live plan  •  [w] Launch 9-Step Setup Wizard",
				},
				Implications: []string{
					"Nothing is modified until you run 'eigenmatrix up'.",
				},
				DocRef: "docs/reference.md",
			}
		}
		return guides.Entry{
			Title:   "Config, Clients & Scaling",
			Summary: "Search and inline-edit all settings, manage all 8 web clients, configure Synapse worker topologies & Redis, or preview pending container restarts.",
			DocRef:  "docs/reference.md",
		}
	case TabBridges:
		rows := m.bridgeBotRows()
		if m.BridgeCursor >= 0 && m.BridgeCursor < len(rows) {
			if e, ok := guides.Lookup(rows[m.BridgeCursor].GuideKey); ok {
				return e
			}
		}
		if e, ok := guides.Lookup("step:bridges"); ok {
			return e
		}
	case TabUsers:
		return guides.Entry{
			Title:   "Users, Sessions & Offboarding",
			Summary: "Manage Matrix accounts, invites, suspension, active devices/sessions, and safe guided offboarding.",
			Options: []string{
				"[a] Add user (TTY)  •  [s] Suspend  •  [u] Unsuspend  •  [i] Invite",
				"[d] / [Enter] Inspect user devices & revoke individual or all sessions",
				"[o] Offboard user (runs --dry-run preview first, then TTY confirmation)",
			},
			Implications: []string{
				"Passwords and access tokens never enter TUI memory; interactive account creation runs directly on the TTY.",
			},
			DocRef: "docs/users.md",
		}
	case TabRooms:
		return guides.Entry{
			Title:   "Rooms & Abuse Reports",
			Summary: "Search rooms, inspect membership, join/promote admins, block or delete rooms, and resolve abuse reports.",
			Options: []string{
				"[←/→] Switch between Rooms and Reported Content.",
				"Rooms: [/] search  •  [Enter] inspect  •  [j] join  •  [m] make-admin  •  [b/u] block/unblock  •  [D] delete  •  [M] room media",
				"Reports: [Enter] inspect  •  [D] delete report  •  [B] block room  •  [Q] quarantine room media",
			},
			Implications: []string{
				"Untrusted room names, topics, and event bodies are stripped of ANSI/OSC escape sequences before display.",
			},
			DocRef: "docs/admin.md",
		}
	case TabMedia:
		return guides.Entry{
			Title:   "Media & Quarantine",
			Summary: "Browse uploaded media by user or room, quarantine abusive files, protect safe media, or permanently delete items.",
			Options: []string{
				"[s] Toggle user/room scope  •  [/] Set user or room target",
				"[x] Quarantine  •  [u] Unquarantine  •  [p/P] Protect/Unprotect  •  [D] Delete  •  [Q] Quarantine all",
			},
			Implications: []string{
				"Quarantined media stops serving immediately without destroying evidence; Delete permanently removes files from MEDIA_DIR.",
			},
			DocRef: "docs/admin.md",
		}
	case TabFederation:
		return guides.Entry{
			Title:   "Federation & Server Statistics",
			Summary: "Review aggregate Synapse user/room/media counts alongside remote federation destinations and retry backoff state.",
			Options: []string{
				"[Enter] Inspect destination details ('federation show --json')",
				"[x] Reset retry backoff ('federation reset <dest>') to resume delivery immediately",
			},
			Implications: []string{
				"Resetting backoff clears Synapse's exponential retry timer for a remote server that has come back online.",
			},
			DocRef: "docs/admin.md",
		}
	case TabUpdates:
		return guides.Entry{
			Title:   "Updates, Impact Preview & Rollback",
			Summary: "Checks Eigenmatrix release compatibility ('upgrade-check'), component versions ('update --check'), and pre-update impact ('update --plan').",
			Options: []string{
				"[R] Refresh version, upgrade-check, update check, and impact plan",
				"[U] Run 'eigenmatrix update' (coordinated backup + rolling update via TTY)",
				"[Enter] on any last-good snapshot runs 'eigenmatrix rollback --to <gen>' via TTY",
			},
			Implications: []string{
				"Components marked 'warn-forward-db' (Synapse, MAS, bridges) may apply forward-only schema migrations; always keep the pre-update backup.",
			},
			DocRef: "docs/updating.md",
		}
	case TabRecovery:
		return guides.Entry{
			Title:   "Disaster Recovery & Guided Restore",
			Summary: "Create live or coordinated backups, run verification or full restore drills, or step through the Guided Restoration Wizard.",
			Options: []string{
				"[b] Live backup  •  [c] Coordinated backup  •  [v] Verify  •  [d] Restore drill  •  [k] Create age key",
				"[w] / [Enter] on an archive starts the 4-step Guided Restoration Wizard",
			},
			Implications: []string{
				"Restoration always hands off the raw TTY to 'eigenmatrix restore <archive>' so passphrase prompts and safety checks execute natively.",
			},
			DocRef: "docs/recovery.md",
		}
	case TabTroubleshoot:
		if m.DebugSub == 1 {
			checks := m.filteredDoctorChecks()
			if m.DoctorCursor >= 0 && m.DoctorCursor < len(checks) {
				c := checks[m.DoctorCursor]
				subj := ""
				if c.Subject != "" {
					subj = " (" + cli.SanitizeLine(c.Subject) + ")"
				}
				return guides.Entry{
					Title:        fmt.Sprintf("[%s] %s/%s%s", strings.ToUpper(c.State), c.Section, c.ID, subj),
					Summary:      cli.SanitizeLine(c.Message),
					Options:      []string{"Filter: [a] all • [f] FAIL • [w] hint • [o] ok • [s] skip • [R] re-run"},
					Implications: []string{"Each check ID corresponds to remediation guidance in docs/monitoring.md."},
					DocRef:       "docs/monitoring.md",
				}
			}
		}
		return guides.Entry{
			Title:   "Troubleshooting, TLS, Doctor & Logs",
			Summary: "Live DNS, federation, TLS certificate validation (issuer, expiry, days remaining), doctor checks, service logs, and secrets status.",
			Options: []string{
				"[←/→] Switch between Network & TLS, Doctor Checks, and Logs & Secrets.",
				"In Logs & Secrets: [Enter] follows live logs (TTY) or renews a secret; [e] enables secrets encryption.",
			},
			Implications: []string{
				"Recent container error excerpts are sanitized against ANSI/OSC control codes and redacted for secrets.",
			},
			DocRef: "docs/troubleshooting.md",
		}
	}
	return guides.Entry{Title: "Control Center"}
}

func (m Model) renderOffboardModal(width int) string {
	return m.theme.RenderPermanentBox(fmt.Sprintf(
		"Guided User Offboard — Dry-Run Preview for '%s'\n\n%s\n\nPress [y] to hand off to 'eigenmatrix user offboard %s' on TTY or [n / Esc] to cancel.",
		cli.SanitizeLine(m.OffboardPending), cli.SanitizeTerminal(m.OffboardPreview), cli.SanitizeLine(m.OffboardPending),
	), width)
}

func (m Model) renderSelectable(selected bool, text string) string {
	if selected {
		return m.theme.SelectedRow.Render("▸ " + text)
	}
	return m.theme.NormalRow.Render("  " + text)
}

func onOff(b bool) string {
	if b {
		return "YES"
	}
	return "no"
}

func formatEpochMS(ts *int64) string {
	if ts == nil || *ts <= 0 {
		return "-"
	}
	return time.UnixMilli(*ts).UTC().Format("2006-01-02 15:04")
}

func formatUptime(sec *int64) string {
	if sec == nil || *sec < 0 {
		return "-"
	}
	s := *sec
	days := s / 86400
	hrs := (s % 86400) / 3600
	mins := (s % 3600) / 60
	switch {
	case days > 0:
		return fmt.Sprintf("%dd %dh", days, hrs)
	case hrs > 0:
		return fmt.Sprintf("%dh %dm", hrs, mins)
	default:
		return fmt.Sprintf("%dm", mins)
	}
}

func renderBar(usedPct int, width int) string {
	if usedPct < 0 {
		usedPct = 0
	}
	if usedPct > 100 {
		usedPct = 100
	}
	filled := usedPct * width / 100
	if filled > width {
		filled = width
	}
	return "[" + strings.Repeat("█", filled) + strings.Repeat("░", width-filled) + "]"
}

func parseUserList(out string) []string {
	var users []string
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "==>") || strings.HasPrefix(line, "USER") || strings.HasPrefix(line, "-") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) > 0 && strings.HasPrefix(fields[0], "@") && cli.ValidateUserArg(fields[0]) {
			users = append(users, fields[0])
		}
	}
	return users
}

func parseRenewList(out string) []string {
	var items []string
	for _, l := range strings.Split(out, "\n") {
		if !strings.HasPrefix(l, "    ") {
			continue
		}
		trimmed := strings.TrimSpace(l)
		f := strings.Fields(trimmed)
		if len(f) > 0 && renewTargetRe.MatchString(f[0]) {
			items = append(items, trimmed)
		}
	}
	return items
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

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func strVal(p *string, fallback string) string {
	if p == nil || *p == "" {
		return fallback
	}
	return cli.SanitizeLine(*p)
}
