package cli

import "time"

// SettingsSchema matches 'eigenmatrix settings --json' (schema 1).
type SettingsSchema struct {
	Schema   int           `json:"schema"`
	Version  string        `json:"version"`
	Bridges  []BridgeMeta  `json:"bridges"`
	Clients  []ClientMeta  `json:"clients"`
	Services []ServiceMeta `json:"services"`
	Settings []SettingMeta `json:"settings"`
}

// BridgeMeta describes a bridge supported by Eigenmatrix.
type BridgeMeta struct {
	Name             string   `json:"name"`
	Label            string   `json:"label"`
	EnabledSetting   string   `json:"enabled_setting"`
	ComposeService   string   `json:"compose_service"`
	Encryption       string   `json:"encryption"` // bridgev2 | discord | native | unsupported
	DoublePuppet     bool     `json:"double_puppet"`
	Relay            bool     `json:"relay"`
	History          bool     `json:"history"`
	HistoryRecent    bool     `json:"history_recent"`
	UsersAdmins      bool     `json:"users_admins"`
	ExtraSettings    []string `json:"extra_settings"`
	RequiredSettings []string `json:"required_settings"`
	UserSecrets      []string `json:"user_secrets"`
	UnsupportedAuth  []string `json:"unsupported_auth"`
	Notes            string   `json:"notes"`
}

// ClientMeta describes a web client supported by Eigenmatrix.
type ClientMeta struct {
	Name           string `json:"name"`
	Label          string `json:"label"`
	EnabledSetting string `json:"enabled_setting"`
	HostSetting    string `json:"host_setting"`
	PortSetting    string `json:"port_setting"`
	DefaultPort    int    `json:"default_port"`
	Delivery       string `json:"delivery"` // container | static-bundle
	Description    string `json:"description"`
}

// ConditionalReq declares a setting required whenever WhenKey matches any value in WhenValues.
type ConditionalReq struct {
	WhenKey    string   `json:"when_key"`
	WhenValues []string `json:"when_values"`
	Setting    string   `json:"setting"`
}

// ServiceMeta describes an ecosystem service or webhook bridge from 'eigenmatrix settings --json'.
type ServiceMeta struct {
	Name                string           `json:"name"`
	Label               string           `json:"label"`
	Category            string           `json:"category"`
	File                string           `json:"file"`
	EnabledSetting      string           `json:"enabled_setting"`
	ComposeService      string           `json:"compose_service"`
	HostSetting         string           `json:"host_setting"`
	PortSetting         string           `json:"port_setting"`
	DefaultPort         *int             `json:"default_port"`
	DefaultHostPrefix   string           `json:"default_host_prefix"`
	RequiredSettings    []string         `json:"required_settings"`
	ConditionalRequired []ConditionalReq `json:"conditional_required"`
	RequiresSettings    []string         `json:"requires_settings"`
	UnsupportedAuth     []string         `json:"unsupported_auth"`
	RequiresPasswords   bool             `json:"requires_passwords"`
	ExtraSettings       []string         `json:"extra_settings"`
	SecretSettings      []string         `json:"secret_settings"`
	UserSecrets         []string         `json:"user_secrets"`
	MasRequiredSecrets  []string         `json:"mas_required_secrets"`
	GuideKey            string           `json:"guide_key"`
	Description         string           `json:"description"`
}

// SettingMeta describes one entry in SETTINGS_TABLE (or a passthrough var).
type SettingMeta struct {
	Name        string `json:"name"`
	File        string `json:"file"` // server | integrations | either | -
	Kind        string `json:"kind"`
	Default     string `json:"default"`
	Use         string `json:"use"` // shown | advanced | hidden | secret | passthrough
	Description string `json:"description"`
}

// VersionInfo matches 'eigenmatrix version --json' (schema 1).
type VersionInfo struct {
	Schema                  int     `json:"schema"`
	Version                 string  `json:"version"`
	Commit                  *string `json:"commit"`
	ConfigSchema            int     `json:"config_schema"`
	StateSchema             int     `json:"state_schema"`
	BackupFormat            int     `json:"backup_format"`
	MinUpgradeFrom          string  `json:"min_upgrade_from"`
	SupportedPostgresMajors []int   `json:"supported_postgres_majors"`
	InstalledVersion        *string `json:"installed_version"`
}

// UpgradeCheckReport matches 'eigenmatrix upgrade-check --json' (schema 1).
type UpgradeCheckReport struct {
	Schema         int                   `json:"schema"`
	ToolVersion    string                `json:"tool_version"`
	ToolCommit     *string               `json:"tool_commit"`
	Compatible     bool                  `json:"compatible"`
	Status         string                `json:"status"`
	ExitCode       int                   `json:"exit_code"`
	CurrentRelease UpgradeReleaseInfo    `json:"current_release"`
	Installed      *UpgradeInstalledInfo `json:"installed"`
	MinUpgradeFrom string                `json:"min_upgrade_from"`
	Checks         []UpgradeCheckItem    `json:"checks"`
	Remediation    *string               `json:"remediation"`
}

type UpgradeReleaseInfo struct {
	Version                 string `json:"version"`
	ConfigSchema            int    `json:"config_schema"`
	StateSchema             int    `json:"state_schema"`
	BackupFormat            int    `json:"backup_format"`
	MinUpgradeFrom          string `json:"min_upgrade_from"`
	SupportedPostgresMajors []int  `json:"supported_postgres_majors"`
}

type UpgradeInstalledInfo struct {
	Version        string  `json:"version"`
	ConfigSchema   *int    `json:"config_schema"`
	StateSchema    *int    `json:"state_schema"`
	BackupFormat   *int    `json:"backup_format"`
	PostgresMajor  *string `json:"postgres_major"`
	SynapseVersion *string `json:"synapse_version"`
	UpdatedAt      *string `json:"updated_at"`
}

type UpgradeCheckItem struct {
	ID      string `json:"id"`
	State   string `json:"state"` // ok | fail | warn | skip
	Message string `json:"message"`
}

// UpdatePlanReport matches 'eigenmatrix update --plan --json' (schema 1).
type UpdatePlanReport struct {
	Schema                 int                   `json:"schema"`
	ToolVersion            string                `json:"tool_version"`
	ToolCommit             *string               `json:"tool_commit"`
	ExitCode               int                   `json:"exit_code"`
	UpgradeCompatible      bool                  `json:"upgrade_compatible"`
	WillUpdate             bool                  `json:"will_update"`
	UpdatesCount           int                   `json:"updates_count"`
	Complete               bool                  `json:"complete"`
	Components             []UpdatePlanComponent `json:"components"`
	AffectedServices       []string              `json:"affected_services"`
	CoordinatedBackupStops []string              `json:"coordinated_backup_stops"`
	Downtime               UpdatePlanDowntime    `json:"downtime"`
}

type UpdatePlanComponent struct {
	Name             string   `json:"name"`
	Current          *string  `json:"current"`
	Target           *string  `json:"target"`
	UpdateAvailable  bool     `json:"update_available"`
	Source           string   `json:"source"`
	AffectedServices []string `json:"affected_services"`
	RollbackSafety   string   `json:"rollback_safety"` // safe | warn-forward-db
	Note             string   `json:"note"`
}

type UpdatePlanDowntime struct {
	Expected            bool     `json:"expected"`
	Reason              string   `json:"reason"`
	BackupStopsServices bool     `json:"backup_stops_services"`
	ServicesStopped     []string `json:"services_stopped"`
}

// RollbackGen describes an available last-good* rollback snapshot reported by
// 'eigenmatrix config state --json'.
type RollbackGen struct {
	Name string `json:"name"` // last-good | last-good.1 | last-good.2
	When string `json:"when"` // UTC ISO timestamp from snapshot/when
}

// HomeserverCapabilities describes engine-specific capabilities exposed by eigenmatrix.
type HomeserverCapabilities struct {
	Workers          bool   `json:"workers"`
	MAS              bool   `json:"mas"`
	PostgresRequired bool   `json:"postgres_required"`
	AdminAPI         string `json:"admin_api"`
	AppserviceMode   string `json:"appservice_mode"`
}

// ConfigState matches 'eigenmatrix config state --json' (schema 1).
type ConfigState struct {
	Schema             int                     `json:"schema"`
	ToolVersion        string                  `json:"tool_version"`
	ToolCommit         *string                 `json:"tool_commit"`
	OK                 bool                    `json:"ok"`
	ExitCode           int                     `json:"exit_code"`
	Error              string                  `json:"error,omitempty"`
	ConfigFile         string                  `json:"config_file"`
	IntegrationsFile   string                  `json:"integrations_file"`
	ConfigExists       bool                    `json:"config_exists"`
	IntegrationsExists bool                    `json:"integrations_exists"`
	DataDir            string                  `json:"data_dir"`
	DataExists         bool                    `json:"data_exists"`
	BackupDir          string                  `json:"backup_dir"`
	Initialised        bool                    `json:"initialised"`
	Homeserver         string                  `json:"homeserver"`
	HomeserverLocked   bool                    `json:"homeserver_locked"`
	HomeserverStamped  string                  `json:"homeserver_stamped"`
	IsUnraid           bool                    `json:"is_unraid"`
	DetectedRunUID     int                     `json:"detected_run_uid"`
	DetectedRunGID     int                     `json:"detected_run_gid"`
	Capabilities       *HomeserverCapabilities `json:"capabilities,omitempty"`
	SecretsEncrypted   bool                    `json:"secrets_encrypted"`
	SecretsLocked      bool                    `json:"secrets_locked"`
	RollbackGens       []RollbackGen           `json:"rollback_gens"`
	RedactedKeys       []string                `json:"redacted_keys"`
	ConfigValues       map[string]string       `json:"config_values"`
	IntegrationsValues map[string]string       `json:"integrations_values"`
}

// StackHardware holds detected host metrics from 'eigenmatrix recommend --json'.
type StackHardware struct {
	CPUs               float64 `json:"cpus"`
	TotalRAMMiB        int64   `json:"total_ram_mib"`
	AvailRAMMiB        int64   `json:"avail_ram_mib"`
	CPUSource          string  `json:"cpu_source"`
	RAMSource          string  `json:"ram_source"`
	IsUnraid           bool    `json:"is_unraid"`
	SuggestedUID       int     `json:"suggested_uid"`
	SuggestedGID       int     `json:"suggested_gid"`
	SuggestedDataDir   string  `json:"suggested_data_dir"`
	SuggestedHTTPPort  int     `json:"suggested_http_port"`
	SuggestedHTTPSPort int     `json:"suggested_https_port"`
}

// StackRecommendation matches 'eigenmatrix recommend --json' (schema 1).
type StackRecommendation struct {
	Schema                int                     `json:"schema"`
	ToolVersion           string                  `json:"tool_version"`
	ToolCommit            *string                 `json:"tool_commit"`
	OK                    bool                    `json:"ok"`
	ExitCode              int                     `json:"exit_code"`
	Error                 string                  `json:"error,omitempty"`
	RequestedHomeserver   string                  `json:"requested_homeserver"`
	RecommendedHomeserver string                  `json:"recommended_homeserver"`
	HomeserverLabel       string                  `json:"homeserver_label"`
	TopologyID            string                  `json:"topology_id"`
	TopologyName          string                  `json:"topology_name"`
	WorkerCount           int                     `json:"worker_count"`
	RequiresRedis         bool                    `json:"requires_redis"`
	PostgresRequired      bool                    `json:"postgres_required"`
	EstRAMMiBMin          int64                   `json:"est_ram_mib_min"`
	EstRAMMiBMax          int64                   `json:"est_ram_mib_max"`
	EstCPUCores           float64                 `json:"est_cpu_cores"`
	Confidence            string                  `json:"confidence"`
	Capabilities          *HomeserverCapabilities `json:"capabilities,omitempty"`
	Hardware              StackHardware           `json:"hardware"`
	RecommendedSettings   map[string]string       `json:"recommended_settings"`
	Reasons               []string                `json:"reasons"`
	Warnings              []string                `json:"warnings"`
}

// StatusReport matches 'eigenmatrix status --json [--stats]' (schema 1).
type StatusReport struct {
	Schema      int               `json:"schema"`
	ToolVersion string            `json:"tool_version"`
	ToolCommit  *string           `json:"tool_commit"`
	ServerName  string            `json:"server_name"`
	Ready       bool              `json:"ready"`
	ExitCode    int               `json:"exit_code"`
	Busy        bool              `json:"busy"`
	Error       string            `json:"error,omitempty"`
	Services    []ServiceStatus   `json:"services"`
	Bridges     []BridgeStatus    `json:"bridges"`
	Endpoints   []EndpointStatus  `json:"endpoints"`
	SignIn      SignInStatus      `json:"sign_in"`
	Secrets     SecretsStatus     `json:"secrets"`
	Backup      *BackupStatus     `json:"backup"`
	Media       MediaStatus       `json:"media"`
	FileSystems []FileSystemEntry `json:"file_systems"`
	Storage     *StorageBreakdown `json:"storage,omitempty"`
}

type ServiceStatus struct {
	Name          string   `json:"name"`
	State         string   `json:"state"`
	Ready         bool     `json:"ready"`
	Health        *string  `json:"health"`
	Image         *string  `json:"image"`
	Version       *string  `json:"version"`
	Since         *string  `json:"since"`
	Reason        *string  `json:"reason"`
	CPUPercent    *float64 `json:"cpu_percent,omitempty"`
	MemUsage      *string  `json:"mem_usage,omitempty"`
	MemLimit      *string  `json:"mem_limit,omitempty"`
	MemPercent    *float64 `json:"mem_percent,omitempty"`
	UptimeSeconds *int64   `json:"uptime_seconds,omitempty"`
}

type StorageBreakdown struct {
	DataDir    StorageEntry `json:"data_dir"`
	MediaDir   StorageEntry `json:"media_dir"`
	BackupDir  StorageEntry `json:"backup_dir"`
	DockerRoot StorageEntry `json:"docker_root"`
}

type StorageEntry struct {
	Path        *string `json:"path"`
	UsedBytes   *int64  `json:"used_bytes"`
	AvailBytes  *int64  `json:"avail_bytes"`
	TotalBytes  *int64  `json:"total_bytes"`
	FreePercent *int    `json:"free_percent"`
}

type BridgeStatus struct {
	Name    string  `json:"name"`
	Enabled bool    `json:"enabled"`
	State   string  `json:"state"`
	Ready   bool    `json:"ready"`
	Problem *string `json:"problem"`
}

type EndpointStatus struct {
	Name string `json:"name"`
	URL  string `json:"url"`
	Code string `json:"code"`
}

type SignInStatus struct {
	Auth      string `json:"auth"`
	Provider  bool   `json:"provider"`
	Passwords bool   `json:"passwords"`
	Emergency bool   `json:"emergency"`
}

type SecretsStatus struct {
	Encrypted bool  `json:"encrypted"`
	Locked    bool  `json:"locked"`
	Saved     *bool `json:"saved"`
}

type BackupStatus struct {
	LastAt     *string            `json:"last_at"`
	LastKind   *string            `json:"last_kind"`
	AgeDays    *int               `json:"age_days"`
	Stale      bool               `json:"stale"`
	Encrypted  *bool              `json:"encrypted"`
	LastFailed bool               `json:"last_failed"`
	FailedAt   *string            `json:"failed_at"`
	Verify     *BackupVerifyState `json:"verify"`
	Drill      *BackupDrillState  `json:"drill"`
}

type BackupVerifyState struct {
	LastAt       *string `json:"last_at"`
	Mode         *string `json:"mode"`
	Archive      *string `json:"archive"`
	AgeDays      *int    `json:"age_days"`
	LastFailed   bool    `json:"last_failed"`
	FailedAt     *string `json:"failed_at"`
	FailedReason *string `json:"failed_reason"`
}

type BackupDrillState struct {
	LastAt     *string `json:"last_at"`
	Archive    *string `json:"archive"`
	AgeDays    *int    `json:"age_days"`
	Status     *string `json:"status"`
	LastFailed bool    `json:"last_failed"`
	FailedAt   *string `json:"failed_at"`
	FailedStep *string `json:"failed_step"`
}

type MediaStatus struct {
	Path     string `json:"path"`
	Separate bool   `json:"separate"`
	Present  bool   `json:"present"`
}

type FileSystemEntry struct {
	Roles       []string `json:"roles"`
	Path        string   `json:"path"`
	Mount       *string  `json:"mount"`
	SizeBytes   *int64   `json:"size_bytes"`
	FreeBytes   *int64   `json:"free_bytes"`
	FreePercent *int     `json:"free_percent"`
}

// ClientListReport matches 'eigenmatrix client list --json' (schema 1).
type ClientListReport struct {
	Schema      int          `json:"schema"`
	ToolVersion string       `json:"tool_version"`
	ToolCommit  *string      `json:"tool_commit"`
	Clients     []ClientInfo `json:"clients"`
}

type ClientInfo struct {
	Name        string  `json:"name"`
	Label       string  `json:"label"`
	Delivery    string  `json:"delivery"` // container | static-bundle
	Enabled     bool    `json:"enabled"`
	Installed   bool    `json:"installed"`
	Running     bool    `json:"running"`
	Healthy     bool    `json:"healthy"`
	Host        *string `json:"host"`
	Port        int     `json:"port"`
	ProxyTarget string  `json:"proxy_target"`
	Version     *string `json:"version"`
	Image       *string `json:"image"`
}

// BridgeHealthReport matches 'eigenmatrix bridge health --json' (schema 1).
type BridgeHealthReport struct {
	Schema  int                 `json:"schema"`
	Bridges []BridgeHealthEntry `json:"bridges"`
}

type BridgeHealthEntry struct {
	Name           string  `json:"name"`
	Family         string  `json:"family"`
	Service        string  `json:"service"`
	Enabled        bool    `json:"enabled"`
	Running        bool    `json:"running"`
	Health         string  `json:"health"`
	PingOK         bool    `json:"ping_ok"`
	PingMS         *int    `json:"ping_ms"`
	PingError      *string `json:"ping_error"`
	Encryption     string  `json:"encryption"`
	RegistrationOK bool    `json:"registration_ok"`
}

// UserDevicesReport matches 'eigenmatrix user devices <user> --json' (schema 1).
type UserDevicesReport struct {
	Schema          int          `json:"schema"`
	UserID          string       `json:"user_id"`
	Devices         []UserDevice `json:"devices"`
	MASSessionsNote string       `json:"mas_sessions_note,omitempty"`
}

type UserDevice struct {
	DeviceID          string  `json:"device_id"`
	DisplayName       *string `json:"display_name"`
	LastSeenIP        *string `json:"last_seen_ip"`
	LastSeenTS        *int64  `json:"last_seen_ts"`
	LastSeenUserAgent *string `json:"last_seen_user_agent"`
}

// RoomListReport matches 'eigenmatrix room list --json' (schema 1).
type RoomListReport struct {
	Schema     int           `json:"schema"`
	TotalRooms int           `json:"total_rooms"`
	Rooms      []RoomSummary `json:"rooms"`
}

type RoomSummary struct {
	RoomID             string  `json:"room_id"`
	Name               *string `json:"name"`
	CanonicalAlias     *string `json:"canonical_alias"`
	JoinedMembers      int     `json:"joined_members"`
	JoinedLocalMembers int     `json:"joined_local_members"`
	Version            *string `json:"version"`
	Creator            *string `json:"creator"`
	Encryption         *string `json:"encryption"`
	Federatable        bool    `json:"federatable"`
	Public             bool    `json:"public"`
}

// RoomDetailReport matches 'eigenmatrix room show <id> --json' (schema 1).
type RoomDetailReport struct {
	Schema             int      `json:"schema"`
	RoomID             string   `json:"room_id"`
	Name               *string  `json:"name"`
	Topic              *string  `json:"topic"`
	CanonicalAlias     *string  `json:"canonical_alias"`
	Creator            *string  `json:"creator"`
	Version            *string  `json:"version"`
	Encryption         *string  `json:"encryption"`
	Federatable        bool     `json:"federatable"`
	Public             bool     `json:"public"`
	JoinRules          *string  `json:"join_rules"`
	GuestAccess        *string  `json:"guest_access"`
	HistoryVisibility  *string  `json:"history_visibility"`
	JoinedMembers      int      `json:"joined_members"`
	JoinedLocalMembers int      `json:"joined_local_members"`
	StateEvents        *int     `json:"state_events"`
	Blocked            bool     `json:"blocked"`
	Members            []string `json:"members"`
}

// ReportListReport matches 'eigenmatrix report list --json' (schema 1).
type ReportListReport struct {
	Schema  int             `json:"schema"`
	Total   int             `json:"total"`
	Reports []ReportSummary `json:"reports"`
}

type ReportSummary struct {
	ID         int64   `json:"id"`
	ReceivedTS *int64  `json:"received_ts"`
	RoomID     *string `json:"room_id"`
	EventID    *string `json:"event_id"`
	UserID     *string `json:"user_id"`
	Sender     *string `json:"sender"`
	Reason     *string `json:"reason"`
	Score      *int    `json:"score"`
	Name       *string `json:"name"`
}

// ReportDetailReport matches 'eigenmatrix report show <id> --json' (schema 1).
type ReportDetailReport struct {
	Schema         int            `json:"schema"`
	ID             int64          `json:"id"`
	ReceivedTS     *int64         `json:"received_ts"`
	RoomID         *string        `json:"room_id"`
	EventID        *string        `json:"event_id"`
	UserID         *string        `json:"user_id"`
	Sender         *string        `json:"sender"`
	Reason         *string        `json:"reason"`
	Score          *int           `json:"score"`
	Name           *string        `json:"name"`
	CanonicalAlias *string        `json:"canonical_alias"`
	EventJSON      map[string]any `json:"event_json"`
}

// MediaListReport matches 'eigenmatrix media list --json' (schema 1).
type MediaListReport struct {
	Schema int         `json:"schema"`
	Scope  string      `json:"scope"`  // user | room
	Target string      `json:"target"`
	Media  []MediaItem `json:"media"`
}

type MediaItem struct {
	MediaID            string  `json:"media_id"`
	ServerName         *string `json:"server_name,omitempty"`
	Origin             *string `json:"origin,omitempty"` // local | remote
	MediaType          *string `json:"media_type"`
	MediaLength        *int64  `json:"media_length"`
	UploadName         *string `json:"upload_name"`
	CreatedTS          *int64  `json:"created_ts"`
	QuarantinedBy      *string `json:"quarantined_by"`
	SafeFromQuarantine *bool   `json:"safe_from_quarantine"`
}

// FederationListReport matches 'eigenmatrix federation list --json' (schema 1).
type FederationListReport struct {
	Schema       int              `json:"schema"`
	Total        int              `json:"total"`
	Destinations []FederationDest `json:"destinations"`
}

type FederationDest struct {
	Destination                  string `json:"destination"`
	RetryLastTS                  int64  `json:"retry_last_ts"`
	RetryInterval                int64  `json:"retry_interval"`
	FailureTS                    *int64 `json:"failure_ts"`
	LastSuccessfulStreamOrdering *int64 `json:"last_successful_stream_ordering"`
}

// FederationDetailReport matches 'eigenmatrix federation show <dest> --json' (schema 1).
type FederationDetailReport struct {
	Schema                       int    `json:"schema"`
	Destination                  string `json:"destination"`
	RetryLastTS                  int64  `json:"retry_last_ts"`
	RetryInterval                int64  `json:"retry_interval"`
	FailureTS                    *int64 `json:"failure_ts"`
	LastSuccessfulStreamOrdering *int64 `json:"last_successful_stream_ordering"`
}

// ServerStatsReport matches 'eigenmatrix stats --json' (schema 1).
type ServerStatsReport struct {
	Schema     int             `json:"schema"`
	Users      StatsUsers      `json:"users"`
	Rooms      StatsRooms      `json:"rooms"`
	Media      StatsMedia      `json:"media"`
	Federation StatsFederation `json:"federation"`
}

type StatsUsers struct {
	Total      int `json:"total"`
	MediaUsers int `json:"media_users"`
}

type StatsRooms struct {
	Total int `json:"total"`
}

type StatsMedia struct {
	TotalCount int   `json:"total_count"`
	TotalBytes int64 `json:"total_bytes"`
}

type StatsFederation struct {
	Destinations int `json:"destinations"`
	Failing      int `json:"failing"`
}

// TroubleshootReport matches 'eigenmatrix troubleshoot --json' (schema 1).
type TroubleshootReport struct {
	Schema       int                      `json:"schema"`
	DNS          []TroubleshootDNS        `json:"dns"`
	Federation   TroubleshootFederation   `json:"federation"`
	Certificates []TroubleshootCert       `json:"certificates"`
	RecentErrors []TroubleshootErrorGroup `json:"recent_errors"`
}

type TroubleshootDNS struct {
	Host      string   `json:"host"`
	Role      string   `json:"role"`
	Resolved  bool     `json:"resolved"`
	Addresses []string `json:"addresses"`
}

type TroubleshootFederation struct {
	Enabled     bool   `json:"enabled"`
	WellKnownOK bool   `json:"wellknown_ok"`
	VersionOK   bool   `json:"version_ok"`
	KeysOK      bool   `json:"keys_ok"`
	Detail      string `json:"detail"`
}

type TroubleshootCert struct {
	Host          string  `json:"host"`
	OK            bool    `json:"ok"`
	Subject       *string `json:"subject"`
	Issuer        *string `json:"issuer"`
	NotAfter      *string `json:"not_after"`
	DaysRemaining *int    `json:"days_remaining"`
	Error         *string `json:"error"`
}

type TroubleshootErrorGroup struct {
	Service string   `json:"service"`
	Lines   []string `json:"lines"`
}

// DoctorReport matches 'eigenmatrix doctor --json' (schema 1).
type DoctorReport struct {
	Schema      int           `json:"schema"`
	ToolVersion string        `json:"tool_version"`
	OK          bool          `json:"ok"`
	ExitCode    int           `json:"exit_code"`
	Error       string        `json:"error,omitempty"`
	Counts      DoctorCounts  `json:"counts"`
	Checks      []DoctorCheck `json:"checks"`
}

type DoctorCounts struct {
	OK   int `json:"ok"`
	Fail int `json:"fail"`
	Hint int `json:"hint"`
	Note int `json:"note"`
	Skip int `json:"skip"`
}

type DoctorCheck struct {
	Section string `json:"section"`
	ID      string `json:"id"`
	Subject string `json:"subject,omitempty"`
	State   string `json:"state"` // ok | fail | hint | note | skip
	Message string `json:"message"`
}

// PlanReport matches 'eigenmatrix config plan --diff --json' (schema 1).
type PlanReport struct {
	Schema            int               `json:"schema"`
	ToolVersion       string            `json:"tool_version"`
	OK                bool              `json:"ok"`
	ExitCode          int               `json:"exit_code"`
	Error             string            `json:"error,omitempty"`
	Changes           bool              `json:"changes"`
	NetworkChange     bool              `json:"network_change"`
	Services          []PlanService     `json:"services"`
	Files             []PlanFile        `json:"files"`
	SecretsToGenerate []string          `json:"secrets_to_generate"`
	ImageLookups      []PlanImageLookup `json:"image_lookups"`
	Diffs             []PlanDiff        `json:"diffs,omitempty"`
}

type PlanService struct {
	Name     string   `json:"name"`
	Action   string   `json:"action"` // unchanged | restarts | updates | creates | removes
	Reasons  []string `json:"reasons"`
	OldImage *string  `json:"old_image"`
	NewImage *string  `json:"new_image"`
}

type PlanFile struct {
	Path       string `json:"path"`
	Status     string `json:"status"`
	LiveServed bool   `json:"live_served"`
}

type PlanImageLookup struct {
	Component string `json:"component"`
	Reference string `json:"reference"`
}

type PlanDiff struct {
	Path   string `json:"path"`
	Status string `json:"status"`
	Diff   string `json:"diff"`
}

// UpdateCheckReport matches 'eigenmatrix update --check --json' (schema 1).
type UpdateCheckReport struct {
	Schema      int               `json:"schema"`
	ToolVersion string            `json:"tool_version"`
	Updates     int               `json:"updates"`
	Complete    bool              `json:"complete"`
	ExitCode    int               `json:"exit_code"`
	Error       string            `json:"error,omitempty"`
	Components  []ComponentUpdate `json:"components"`
}

type ComponentUpdate struct {
	Name      string  `json:"name"`
	Current   *string `json:"current"`
	Available *string `json:"available"`
	Update    bool    `json:"update"`
	Checked   bool    `json:"checked"`
	Status    string  `json:"status"`
}

// CmdOutput holds captured stdout/stderr and exit code from a CLI command.
type CmdOutput struct {
	Stdout   string
	Stderr   string
	ExitCode int
}

// Combined returns stdout and stderr joined cleanly.
func (c CmdOutput) Combined() string {
	switch {
	case c.Stdout != "" && c.Stderr != "":
		return c.Stdout + "\n" + c.Stderr
	case c.Stdout != "":
		return c.Stdout
	default:
		return c.Stderr
	}
}

// BackupArchive describes one archive file in BACKUP_DIR.
type BackupArchive struct {
	Name      string
	Path      string
	SizeBytes int64
	ModTime   time.Time
	Encrypted bool
}

// ---- Topology & Redis JSON contracts (schema 1) ----

// TopologyRoles holds per-role Synapse worker counts.
type TopologyRoles struct {
	Generic          int `json:"generic"`
	Client           int `json:"client"`
	FederationReader int `json:"federation_reader"`
	FederationSender int `json:"federation_sender"`
	EventPersister   int `json:"event_persister"`
	Media            int `json:"media"`
	Appservice       int `json:"appservice"`
	Background       int `json:"background"`
}

// Total returns the total number of configured Synapse workers across all roles.
func (r TopologyRoles) Total() int {
	return r.Generic + r.Client + r.FederationReader + r.FederationSender +
		r.EventPersister + r.Media + r.Appservice + r.Background
}

// WorkerRoleInfo describes one worker role from topologies.json / 'topology list --json'.
type WorkerRoleInfo struct {
	SynapseApp       string  `json:"synapse_app"`
	HealthPort       int     `json:"health_port"`
	MinCount         int     `json:"min_count"`
	MaxCount         int     `json:"max_count"`
	MountsMedia      bool    `json:"mounts_media"`
	RAMEstimateMiB   int     `json:"ram_estimate_mib"`
	CPUEstimateCores float64 `json:"cpu_estimate_cores"`
	PGConnsDefault   int     `json:"pg_conns_default"`
	RoutingAffinity  string  `json:"routing_affinity"`
	Description      string  `json:"description"`
}

// TopologyPresetInfo describes a built-in topology preset from 'topology list --json'.
type TopologyPresetInfo struct {
	ID               string              `json:"id"`
	Name             string              `json:"name"`
	Summary          string              `json:"summary"`
	IntendedWorkload string              `json:"intended_workload"`
	RequiresRedis    bool                `json:"requires_redis"`
	Roles            TopologyRoles       `json:"roles"`
	StreamWriters    map[string][]string `json:"stream_writers"`
	DBCPMin          int                 `json:"db_cp_min"`
	DBCPMax          int                 `json:"db_cp_max"`
	EstRAMMiBMin     int                 `json:"est_ram_mib_min"`
	EstRAMMiBMax     int                 `json:"est_ram_mib_max"`
	EstCPUCores      float64             `json:"est_cpu_cores"`
	MinHostRAMMiB    int                 `json:"min_host_ram_mib"`
	MinHostCPUs      int                 `json:"min_host_cpus"`
	Benefits         []string            `json:"benefits"`
	Bottlenecks      []string            `json:"bottlenecks"`
	Tradeoffs        []string            `json:"tradeoffs"`
	UnsuitableWhen   []string            `json:"unsuitable_when"`
	ScalingPaths     []string            `json:"scaling_paths"`
	MigrationNotes   string              `json:"migration_notes"`
}

// CustomTopologySummary describes a saved named custom topology (custom:<name>).
type CustomTopologySummary struct {
	ID                string        `json:"id"`
	Name              string        `json:"name"`
	SourceTopology    string        `json:"source_topology"`
	SavedAt           *string       `json:"saved_at"`
	RequiresRedis     bool          `json:"requires_redis"`
	WorkerCount       int           `json:"worker_count"`
	Roles             TopologyRoles `json:"roles"`
	StreamWritersMode string        `json:"stream_writers_mode"`
	DBCPMin           *int          `json:"db_cp_min"`
	DBCPMax           string        `json:"db_cp_max"`
}

// TopologyListResult matches 'eigenmatrix topology list --json' (schema 1).
type TopologyListResult struct {
	Schema            int                       `json:"schema"`
	ToolVersion       string                    `json:"tool_version"`
	ToolCommit        *string                   `json:"tool_commit"`
	OK                bool                      `json:"ok"`
	Error             string                    `json:"error,omitempty"`
	RegistryRevision  string                    `json:"registry_revision"`
	MinSynapseVersion string                    `json:"min_synapse_version"`
	WorkerRoles       map[string]WorkerRoleInfo `json:"worker_roles"`
	Presets           []TopologyPresetInfo      `json:"presets"`
	SavedCustom       []CustomTopologySummary   `json:"saved_custom"`
}

// TopologyWorkerRuntime describes live runtime metrics for Synapse main or a worker container.
type TopologyWorkerRuntime struct {
	Name          string   `json:"name"`
	Role          string   `json:"role"`
	App           string   `json:"app"`
	State         string   `json:"state"`
	Ready         bool     `json:"ready"`
	Health        *string  `json:"health"`
	RestartCount  int      `json:"restart_count"`
	UptimeSeconds *int64   `json:"uptime_seconds"`
	CPUPercent    *float64 `json:"cpu_percent"`
	MemUsage      *string  `json:"mem_usage"`
	MemLimit      *string  `json:"mem_limit"`
	MemPercent    *float64 `json:"mem_percent"`
}

// TopologyReplicationStatus captures Synapse HTTP replication (port 9093) probe results.
type TopologyReplicationStatus struct {
	Checked        bool     `json:"checked"`
	OK             *bool    `json:"ok"`
	Main9093OK     *bool    `json:"main_9093_ok"`
	WorkersOK      int      `json:"workers_ok"`
	WorkersTotal   int      `json:"workers_total"`
	FailedServices []string `json:"failed_services"`
}

// TopologyPgStatus describes live and projected PostgreSQL connection counts.
type TopologyPgStatus struct {
	MaxConnections *int   `json:"max_connections"`
	Active         *int   `json:"active"`
	ProjectedMax   int    `json:"projected_max"`
	Source         string `json:"source"` // measured | permission-restricted | unavailable
}

// TopologyRedisSummary describes the Redis summary embedded in 'topology status --json'.
type TopologyRedisSummary struct {
	Mode             string   `json:"mode"` // disabled | managed | external
	LifecycleManaged bool     `json:"lifecycle_managed"`
	RequiredBy       []string `json:"required_by"`
	Reachable        *bool    `json:"reachable"`
	TLSEnabled       bool     `json:"tls_enabled"`
	LatencyMS        *float64 `json:"latency_ms"`
}

// TopologyAdvisoryAlert describes one advisory alert from 'topology status --json'.
type TopologyAdvisoryAlert struct {
	ID          string `json:"id"`
	Severity    string `json:"severity"` // info | warning | critical
	Message     string `json:"message"`
	Remediation string `json:"remediation"`
}

// TopologyDriftInfo summarizes configuration vs running topology drift.
type TopologyDriftInfo struct {
	Detected bool
	Reasons  []string
}

// TopologyStatusResult matches 'eigenmatrix topology status --json' (schema 1).
type TopologyStatusResult struct {
	Schema                   int                       `json:"schema"`
	ToolVersion              string                    `json:"tool_version"`
	ToolCommit               *string                   `json:"tool_commit"`
	OK                       bool                      `json:"ok"`
	Error                    string                    `json:"error,omitempty"`
	ConfiguredTopology       string                    `json:"configured_topology"`
	Origin                   string                    `json:"origin"`
	OriginPreset             *string                   `json:"origin_preset"`
	RunningTopology          string                    `json:"running_topology"`
	DriftDetected            bool                      `json:"drift_detected"`
	DriftReasons             []string                  `json:"drift_reasons"`
	PresetRevisionConfigured string                    `json:"preset_revision_configured"`
	PresetRevisionRegistry   string                    `json:"preset_revision_registry"`
	PresetRevisionAvailable  bool                      `json:"preset_revision_available"`
	WorkerCount              int                       `json:"worker_count"`
	Workers                  []TopologyWorkerRuntime   `json:"workers"`
	Replication              TopologyReplicationStatus `json:"replication"`
	PGConnections            TopologyPgStatus          `json:"pg_connections"`
	Redis                    TopologyRedisSummary      `json:"redis"`
	AdvisoryAlerts           []TopologyAdvisoryAlert   `json:"advisory_alerts"`
}

// Drift returns a convenience TopologyDriftInfo view of drift fields.
func (s *TopologyStatusResult) Drift() TopologyDriftInfo {
	if s == nil {
		return TopologyDriftInfo{}
	}
	return TopologyDriftInfo{Detected: s.DriftDetected, Reasons: s.DriftReasons}
}

// HardwareStorageDir reports free/total space for a host storage directory.
type HardwareStorageDir struct {
	Path       *string `json:"path"`
	AvailBytes *int64  `json:"avail_bytes"`
	TotalBytes *int64  `json:"total_bytes"`
	Source     string  `json:"source"`
}

// HardwareStorage groups DATA_DIR and MEDIA_DIR storage capacity.
type HardwareStorage struct {
	DataDir  HardwareStorageDir `json:"data_dir"`
	MediaDir HardwareStorageDir `json:"media_dir"`
}

// HardwareInfo matches the cgroup-aware hardware block from 'topology recommend --json'.
type HardwareInfo struct {
	LogicalCPUs           *int            `json:"logical_cpus"`
	PhysicalCores         *int            `json:"physical_cores"`
	DetectedCPUs          *float64        `json:"detected_cpus"`
	CgroupCPULimit        *float64        `json:"cgroup_cpu_limit"`
	CPUSource             string          `json:"cpu_source"`
	TotalRAMBytes         *int64          `json:"total_ram_bytes"`
	AvailableRAMBytes     *int64          `json:"available_ram_bytes"`
	CgroupRAMLimitBytes   *int64          `json:"cgroup_ram_limit_bytes"`
	RAMSource             string          `json:"ram_source"`
	CurrentStackRAMBytes  *int64          `json:"current_stack_ram_bytes"`
	CurrentStackRAMSource string          `json:"current_stack_ram_source"`
	PGMaxConnections      *int            `json:"pg_max_connections"`
	PGActiveConnections   *int            `json:"pg_active_connections"`
	PGSource              string          `json:"pg_source"`
	Storage               HardwareStorage `json:"storage"`
}

// WorkloadProfile matches the workload block from 'topology recommend --json'.
type WorkloadProfile struct {
	Users             int    `json:"users"`
	ActiveUsers       int    `json:"active_users"`
	DevicesPerUser    int    `json:"devices_per_user"`
	Federation        string `json:"federation"` // none | light | moderate | heavy
	LargeRooms        bool   `json:"large_rooms"`
	Bridges           string `json:"bridges"` // none | few | many
	BridgesAutoSeeded bool   `json:"bridges_auto_seeded"`
	BridgeBackfill    bool   `json:"bridge_backfill"`
	Media             string `json:"media"`      // low | moderate | heavy
	Preference        string `json:"preference"` // efficiency | balanced | performance
}

// TopologyRecommendation matches the recommendation block from 'topology recommend --json'.
type TopologyRecommendation struct {
	PresetID         string   `json:"preset_id"`
	PresetName       string   `json:"preset_name"`
	Confidence       string   `json:"confidence"` // high | medium | low
	Reasons          []string `json:"reasons"`
	Warnings         []string `json:"warnings"`
	Bottlenecks      []string `json:"bottlenecks"`
	WorkerCount      int      `json:"worker_count"`
	RequiresRedis    bool     `json:"requires_redis"`
	EstCPUCores      float64  `json:"est_cpu_cores"`
	EstRAMMiBMin     int      `json:"est_ram_mib_min"`
	EstRAMMiBMax     int      `json:"est_ram_mib_max"`
	EstRedisRAMMiB   int      `json:"est_redis_ram_mib"`
	ProjectedPGConns int      `json:"projected_pg_conns"`
	RemainingRAMMiB  *int     `json:"remaining_ram_mib"`
	EstimatesSource  string   `json:"estimates_source"`
}

// TopologyRecommendResult matches 'eigenmatrix topology recommend --json' (schema 1).
type TopologyRecommendResult struct {
	Schema         int                    `json:"schema"`
	ToolVersion    string                 `json:"tool_version"`
	ToolCommit     *string                `json:"tool_commit"`
	OK             bool                   `json:"ok"`
	Error          string                 `json:"error,omitempty"`
	Hardware       HardwareInfo           `json:"hardware"`
	Workload       WorkloadProfile        `json:"workload"`
	Recommendation TopologyRecommendation `json:"recommendation"`
}

// TopologyDetailsMeta describes the resolved topology metadata in 'topology details --json'.
type TopologyDetailsMeta struct {
	ID                string `json:"id"`
	Origin            string `json:"origin"`
	Revision          string `json:"revision"`
	StreamWritersMode string `json:"stream_writers_mode"`
	WorkersEnabled    bool   `json:"workers_enabled"`
	WorkerCount       int    `json:"worker_count"`
}

// TopologyDetailsRedis describes Redis wiring in 'topology details --json'.
type TopologyDetailsRedis struct {
	Required         bool     `json:"required"`
	RequiredBy       []string `json:"required_by"`
	Mode             string   `json:"mode"`
	ConfiguredMode   string   `json:"configured_mode"`
	Explicit         bool     `json:"explicit"`
	LifecycleManaged bool     `json:"lifecycle_managed"`
	Host             *string  `json:"host"`
	Port             *int     `json:"port"`
	DB               int      `json:"db"`
	TLSEnabled       bool     `json:"tls_enabled"`
	Persistence      *string  `json:"persistence"`
	Network          *string  `json:"network"`
}

// TopologyPgBudget breaks down projected PostgreSQL connections across stack components.
type TopologyPgBudget struct {
	SynapseMain int `json:"synapse_main"`
	Workers     int `json:"workers"`
	MAS         int `json:"mas"`
	Maubot      int `json:"maubot"`
	Bridges     int `json:"bridges"`
	Reserve     int `json:"reserve"`
	Total       int `json:"total"`
}

// TopologyDetailsDatabase describes database connection pool sizing in 'topology details --json'.
type TopologyDetailsDatabase struct {
	Mode                  string           `json:"mode"`
	CPMin                 int              `json:"cp_min"`
	CPMax                 int              `json:"cp_max"`
	SynapseProcessCount   int              `json:"synapse_process_count"`
	ProjectedSynapseConns int              `json:"projected_synapse_conns"`
	ProjectedTotalConns   int              `json:"projected_total_conns"`
	Budget                TopologyPgBudget `json:"budget"`
}

// TopologyDetailsLimits describes resolved container resource limits.
type TopologyDetailsLimits struct {
	MainMemLimit   *string `json:"main_mem_limit"`
	WorkerMemLimit *string `json:"worker_mem_limit"`
	WorkerCPUs     *string `json:"worker_cpus"`
}

// TopologyDetailsService describes one derived Synapse service entry.
type TopologyDetailsService struct {
	Name            string `json:"name"`
	Role            string `json:"role"`
	WorkerName      string `json:"worker_name"`
	App             string `json:"app"`
	HealthPort      int    `json:"health_port"`
	ReplicationPort *int   `json:"replication_port"`
	MountsMedia     bool   `json:"mounts_media"`
	ConfigFile      string `json:"config_file"`
}

// TopologyInstanceEndpoint describes one entry in Synapse's instance_map.
type TopologyInstanceEndpoint struct {
	Host string `json:"host"`
	Port int    `json:"port"`
}

// TopologyDetailsDuties describes derived worker duty assignments.
type TopologyDetailsDuties struct {
	FederationSenderInstances          []string `json:"federation_sender_instances"`
	OutboundFederationRestrictedTo     []string `json:"outbound_federation_restricted_to"`
	RunBackgroundTasksOn               *string  `json:"run_background_tasks_on"`
	UpdateUserDirectoryFromWorker      *string  `json:"update_user_directory_from_worker"`
	NotifyAppservicesFromWorker        *string  `json:"notify_appservices_from_worker"`
	PusherInstances                    []string `json:"pusher_instances"`
	MediaInstanceRunningBackgroundJobs *string  `json:"media_instance_running_background_jobs"`
}

// TopologyDetailsResult matches 'eigenmatrix topology details --json' (schema 1).
type TopologyDetailsResult struct {
	Schema        int                                 `json:"schema"`
	ToolVersion   string                              `json:"tool_version"`
	ToolCommit    *string                             `json:"tool_commit"`
	OK            bool                                `json:"ok"`
	Error         string                              `json:"error,omitempty"`
	Topology      TopologyDetailsMeta                 `json:"topology"`
	Roles         TopologyRoles                       `json:"roles"`
	Redis         TopologyDetailsRedis                `json:"redis"`
	Database      TopologyDetailsDatabase             `json:"database"`
	Limits        TopologyDetailsLimits               `json:"limits"`
	Services      []TopologyDetailsService            `json:"services"`
	InstanceMap   map[string]TopologyInstanceEndpoint `json:"instance_map"`
	StreamWriters map[string][]string                 `json:"stream_writers"`
	Duties        TopologyDetailsDuties               `json:"duties"`
}

// RedisStatusResult matches 'eigenmatrix redis status --json' (schema 1).
type RedisStatusResult struct {
	Schema           int      `json:"schema"`
	ToolVersion      string   `json:"tool_version"`
	ToolCommit       *string  `json:"tool_commit"`
	OK               bool     `json:"ok"`
	Error            string   `json:"error,omitempty"`
	Mode             string   `json:"mode"`
	ConfiguredMode   string   `json:"configured_mode"`
	RequiredBy       []string `json:"required_by"`
	Explicit         bool     `json:"explicit"`
	LifecycleManaged bool     `json:"lifecycle_managed"`
	Host             *string  `json:"host"`
	Port             *int     `json:"port"`
	DB               int      `json:"db"`
	TLSEnabled       bool     `json:"tls_enabled"`
	Persistence      *string  `json:"persistence"`
	MaxmemorySetting *string  `json:"maxmemory_setting"`
	Network          *string  `json:"network"`
	Version          *string  `json:"version"`
	ServerKind       *string  `json:"server_kind"`
	Reachable        *bool    `json:"reachable"`
	AuthOK           *bool    `json:"auth_ok"`
	PubSubOK         *bool    `json:"pubsub_ok"`
	InfoRestricted   bool     `json:"info_restricted"`
	LatencyMS        *float64 `json:"latency_ms"`
	UsedMemoryBytes  *int64   `json:"used_memory_bytes"`
	MaxmemoryBytes   *int64   `json:"maxmemory_bytes"`
	MaxmemoryPolicy  *string  `json:"maxmemory_policy"`
	ConnectedClients *int     `json:"connected_clients"`
	DataDirRetained  bool     `json:"data_dir_retained"`
	Notes            []string `json:"notes"`
}

// RedisCheckStep describes one verification step from 'eigenmatrix redis check --json'.
type RedisCheckStep struct {
	Step   string `json:"step"`
	OK     bool   `json:"ok"`
	Status string `json:"status"` // ok | fail | warn | skip
	Detail string `json:"detail"`
}

// RedisCheckResult matches 'eigenmatrix redis check --json' (schema 1).
type RedisCheckResult struct {
	Schema           int              `json:"schema"`
	ToolVersion      string           `json:"tool_version"`
	ToolCommit       *string          `json:"tool_commit"`
	OK               bool             `json:"ok"`
	Skipped          bool             `json:"skipped"`
	Mode             string           `json:"mode"`
	ConfiguredMode   string           `json:"configured_mode"`
	LifecycleManaged bool             `json:"lifecycle_managed"`
	Host             *string          `json:"host"`
	Port             *int             `json:"port"`
	DB               int              `json:"db"`
	TLSEnabled       bool             `json:"tls_enabled"`
	Network          *string          `json:"network"`
	ServerKind       *string          `json:"server_kind"`
	Version          *string          `json:"version"`
	Reachable        bool             `json:"reachable"`
	DNSOK            bool             `json:"dns_ok"`
	TCPOK            bool             `json:"tcp_ok"`
	TLSOK            *bool            `json:"tls_ok"`
	AuthOK           bool             `json:"auth_ok"`
	VersionOK        *bool            `json:"version_ok"`
	ClusterMode      *bool            `json:"cluster_mode"`
	DBOK             bool             `json:"db_ok"`
	PubSubOK         bool             `json:"pubsub_ok"`
	InfoRestricted   bool             `json:"info_restricted"`
	LatencyMS        *float64         `json:"latency_ms"`
	UsedMemoryBytes  *int64           `json:"used_memory_bytes"`
	MaxmemoryBytes   *int64           `json:"maxmemory_bytes"`
	MaxmemoryPolicy  *string          `json:"maxmemory_policy"`
	ConnectedClients *int             `json:"connected_clients"`
	Steps            []RedisCheckStep `json:"steps"`
	Notes            []string         `json:"notes"`
	Error            *string          `json:"error"`
	Remediation      *string          `json:"remediation"`
}
