package cli

import (
	"regexp"
	"strconv"
	"strings"
	"unicode"
)

var (
	// ANSI CSI sequences: ESC [ params intermediates final
	ansiCSIRe = regexp.MustCompile(`\x1b\[[0-?]*[ -/]*[@-~]`)
	// ANSI OSC sequences: ESC ] ... (BEL or ST)
	ansiOSCRe = regexp.MustCompile(`\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)?`)
	// ANSI DCS / SOS / PM / APC string sequences: ESC (P|X|^|_) ... ST
	ansiDCSRe = regexp.MustCompile(`\x1b[PX^_][^\x1b]*(?:\x1b\\)?`)
	// Other 2-byte ESC sequences
	ansiEscRe = regexp.MustCompile(`\x1b[@-Z\\-_]`)
	// 8-bit C1 CSI sequences: 0x9B params intermediates final
	c1CSIRe = regexp.MustCompile(`\x{009b}[0-?]*[ -/]*[@-~]`)

	// Strict argument validators to prevent flag injection or control chars.
	validRoomIDRe      = regexp.MustCompile(`^![A-Za-z0-9._=/+-]+:[A-Za-z0-9.\[\]:-]+$`)
	validReportIDRe    = regexp.MustCompile(`^[0-9]{1,20}$`)
	validMediaIDRe     = regexp.MustCompile(`^[A-Za-z0-9._-]+$`)
	validMediaRefRe    = regexp.MustCompile(`^[A-Za-z0-9.\[\]:-]+/[A-Za-z0-9._-]+$`)
	validDestRe        = regexp.MustCompile(`^[A-Za-z0-9.\[\]:-]+$`)
	validDeviceIDRe    = regexp.MustCompile(`^[A-Za-z0-9._/+-]{1,128}$`)
	validClientNameRe  = regexp.MustCompile(`^[a-z0-9-]+$`)
	validSubdomainRe   = regexp.MustCompile(`^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$`)
	validLocalpartRe   = regexp.MustCompile(`^[a-z0-9._=/+-]+$`)
	validMatrixIDRe    = regexp.MustCompile(`^@[a-z0-9._=/+-]+:[A-Za-z0-9.\[\]:-]+$`)
	validRollbackGenRe  = regexp.MustCompile(`^last-good(\.[0-9]+)?$`)
	validServiceNameRe  = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]*$`)
	validSecretNameRe   = regexp.MustCompile(`^[A-Z][A-Z0-9_]*$`)
	validTopologyNameRe = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,31}$`)
	validRedisHostRe    = regexp.MustCompile(`^[A-Za-z0-9_]([A-Za-z0-9_.-]*[A-Za-z0-9_])?$`)
	validRedisIPv6Re    = regexp.MustCompile(`^[0-9A-Fa-f:]+:[0-9A-Fa-f:]*$`)
	validNetworkNameRe  = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$`)
	validIntRe          = regexp.MustCompile(`^[0-9]+$`)
	validMemLimitRe     = regexp.MustCompile(`^([1-9][0-9]{0,6})([mMgG])$`)
	validCPULimitRe     = regexp.MustCompile(`^(0|[1-9][0-9]?)(?:\.([0-9]{1,3}))?$`)
)

// SanitizeTerminal strips ANSI/OSC/CSI/DCS escape sequences and C0/C1 control
// characters from untrusted remote or container strings while preserving
// readable printable text and newlines.
func SanitizeTerminal(s string) string {
	if s == "" {
		return ""
	}
	s = ansiOSCRe.ReplaceAllString(s, "")
	s = ansiDCSRe.ReplaceAllString(s, "")
	s = ansiCSIRe.ReplaceAllString(s, "")
	s = c1CSIRe.ReplaceAllString(s, "")
	s = ansiEscRe.ReplaceAllString(s, "")

	var sb strings.Builder
	sb.Grow(len(s))
	for _, r := range s {
		switch {
		case r == '\n':
			sb.WriteRune('\n')
		case r == '\t':
			sb.WriteRune(' ')
		case r < 0x20 || r == 0x7f || (r >= 0x80 && r <= 0x9f):
			continue
		case r == unicode.ReplacementChar:
			sb.WriteRune(r)
		case unicode.IsControl(r):
			continue
		default:
			sb.WriteRune(r)
		}
	}
	return sb.String()
}

// SanitizeLine strips escape sequences and collapses newlines/tabs into spaces
// for single-line table cells and status fields.
func SanitizeLine(s string) string {
	cleaned := SanitizeTerminal(s)
	cleaned = strings.ReplaceAll(cleaned, "\n", " ")
	return strings.TrimSpace(cleaned)
}

// ValidateRoomID checks a Matrix room ID (!opaque:server) and rejects flags.
func ValidateRoomID(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && validRoomIDRe.MatchString(v)
}

// ValidateReportID checks a numeric Synapse event report ID.
func ValidateReportID(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && validReportIDRe.MatchString(v)
}

// ValidateMediaID checks a bare media ID (no slashes or leading '-').
func ValidateMediaID(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && validMediaIDRe.MatchString(v)
}

// ValidateMediaRef checks a server/media_id reference.
func ValidateMediaRef(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && validMediaRefRe.MatchString(v)
}

// ValidateDestination checks a remote federation server hostname[:port].
func ValidateDestination(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && validDestRe.MatchString(v)
}

// ValidateDeviceID checks a Synapse device ID without leading '-'.
func ValidateDeviceID(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && validDeviceIDRe.MatchString(v)
}

// ValidateClientName checks a web client slug.
func ValidateClientName(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && validClientNameRe.MatchString(v)
}

// ValidateSubdomain checks a DNS hostname without spaces, slashes, or leading '-'.
func ValidateSubdomain(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && strings.Contains(v, ".") && validSubdomainRe.MatchString(v)
}

// ValidateUserArg checks a localpart or full @user:domain Matrix ID.
func ValidateUserArg(v string) bool {
	if v == "" || strings.HasPrefix(v, "-") {
		return false
	}
	if strings.HasPrefix(v, "@") {
		return validMatrixIDRe.MatchString(v)
	}
	return validLocalpartRe.MatchString(v)
}

// HasControlChars reports whether s contains any ASCII C0 control byte (< 0x20) or DEL (0x7f).
func HasControlChars(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] < 0x20 || s[i] == 0x7f {
			return true
		}
	}
	return false
}

// ValidateSafePath checks that a path argument is non-empty, does not start with '-',
// and contains no ASCII control characters.
func ValidateSafePath(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && !HasControlChars(v)
}

// ValidateRollbackGen checks a last-good snapshot generation name.
func ValidateRollbackGen(v string) bool {
	return validRollbackGenRe.MatchString(v)
}

// ValidateServiceName checks a Docker Compose service name without leading '-'.
func ValidateServiceName(v string) bool {
	return validServiceNameRe.MatchString(v)
}

// ValidateSecretName checks an uppercase setting/secret identifier (^[A-Z][A-Z0-9_]*$) without leading '-'.
func ValidateSecretName(v string) bool {
	return v != "" && !strings.HasPrefix(v, "-") && validSecretNameRe.MatchString(v)
}

// ValidateTopologyName checks a saved custom topology name matching ^[a-z0-9][a-z0-9_-]{0,31}$.
func ValidateTopologyName(v string) bool {
	return validTopologyNameRe.MatchString(v)
}

// ValidateTopologyTarget checks a valid SYNAPSE_TOPOLOGY target (built-in preset, custom, or custom:<name>).
func ValidateTopologyTarget(v string) bool {
	switch v {
	case "standard", "lightweight", "client", "federation", "media", "bridge", "balanced", "high-throughput", "custom":
		return true
	}
	if strings.HasPrefix(v, "custom:") {
		return ValidateTopologyName(strings.TrimPrefix(v, "custom:"))
	}
	return false
}

// ValidateRedisHost checks a Redis hostname or IP address matching eigenmatrix's dbhost kind
// (allows underscores in Docker service names and bare IPv6 literals; rejects bracketed [::1] and leading '-').
func ValidateRedisHost(v string) bool {
	if v == "" || strings.HasPrefix(v, "-") || len(v) > 253 {
		return false
	}
	return validRedisHostRe.MatchString(v) || validRedisIPv6Re.MatchString(v)
}

// ValidateMemLimit checks a Docker memory limit (e.g. 256m, 2g) within [minBytes, maxBytes],
// optionally allowing literal "-" for unlimited.
func ValidateMemLimit(v string, allowDash bool, minBytes, maxBytes int64) bool {
	if v == "-" {
		return allowDash
	}
	m := validMemLimitRe.FindStringSubmatch(v)
	if m == nil {
		return false
	}
	n, err := strconv.ParseInt(m[1], 10, 64)
	if err != nil {
		return false
	}
	var shift uint = 20
	if m[2] == "g" || m[2] == "G" {
		shift = 30
	}
	if n > (1<<62)>>shift {
		return false
	}
	bytes := n << shift
	return bytes >= minBytes && bytes <= maxBytes
}

// ValidateSynapseMemLimit validates a Synapse container memory limit ("-" or 256m to maxGiB g).
func ValidateSynapseMemLimit(v string, maxGiB int) bool {
	return ValidateMemLimit(v, true, 256<<20, int64(maxGiB)<<30)
}

// ValidateCPULimit validates a Docker CPU limit ("-" or 0.25 to 32 with up to 3 decimal places).
func ValidateCPULimit(v string) bool {
	if v == "-" {
		return true
	}
	m := validCPULimitRe.FindStringSubmatch(v)
	if m == nil {
		return false
	}
	whole, err := strconv.Atoi(m[1])
	if err != nil {
		return false
	}
	frac := m[2]
	switch len(frac) {
	case 0:
		frac = "000"
	case 1:
		frac += "00"
	case 2:
		frac += "0"
	}
	fracVal, err := strconv.Atoi(frac)
	if err != nil {
		return false
	}
	millis := whole*1000 + fracVal
	return millis >= 250 && millis <= 32000
}

// ValidateRedisPort checks a TCP port number in 1..65535.
func ValidateRedisPort(v string) bool {
	return ValidatePositiveIntRange(v, 1, 65535)
}

// ValidateNetworkName checks a Docker network name without leading '-' or control characters.
func ValidateNetworkName(v string) bool {
	return validNetworkNameRe.MatchString(v)
}

// ValidatePositiveIntRange checks that v is a base-10 integer in [minVal, maxVal].
func ValidatePositiveIntRange(v string, minVal, maxVal int) bool {
	if !validIntRe.MatchString(v) {
		return false
	}
	n, err := strconv.Atoi(v)
	if err != nil {
		return false
	}
	return n >= minVal && n <= maxVal
}

func sanitizeStrPtr(p *string) *string {
	if p == nil {
		return nil
	}
	s := SanitizeLine(*p)
	return &s
}

func sanitizeStrSlice(in []string) []string {
	if len(in) == 0 {
		return in
	}
	out := make([]string, len(in))
	for i, s := range in {
		out[i] = SanitizeLine(s)
	}
	return out
}

// SanitizeTopologyList strips ANSI/OSC escapes and control characters from all untrusted strings.
func SanitizeTopologyList(r *TopologyListResult) {
	if r == nil {
		return
	}
	r.ToolVersion = SanitizeLine(r.ToolVersion)
	r.ToolCommit = sanitizeStrPtr(r.ToolCommit)
	r.Error = SanitizeLine(r.Error)
	r.RegistryRevision = SanitizeLine(r.RegistryRevision)
	r.MinSynapseVersion = SanitizeLine(r.MinSynapseVersion)
	if r.WorkerRoles != nil {
		cleanRoles := make(map[string]WorkerRoleInfo, len(r.WorkerRoles))
		for k, v := range r.WorkerRoles {
			v.SynapseApp = SanitizeLine(v.SynapseApp)
			v.RoutingAffinity = SanitizeLine(v.RoutingAffinity)
			v.Description = SanitizeLine(v.Description)
			cleanRoles[SanitizeLine(k)] = v
		}
		r.WorkerRoles = cleanRoles
	}
	for i := range r.Presets {
		p := &r.Presets[i]
		p.ID = SanitizeLine(p.ID)
		p.Name = SanitizeLine(p.Name)
		p.Summary = SanitizeLine(p.Summary)
		p.IntendedWorkload = SanitizeLine(p.IntendedWorkload)
		if p.StreamWriters != nil {
			cleanSW := make(map[string][]string, len(p.StreamWriters))
			for k, vs := range p.StreamWriters {
				cleanSW[SanitizeLine(k)] = sanitizeStrSlice(vs)
			}
			p.StreamWriters = cleanSW
		}
		p.Benefits = sanitizeStrSlice(p.Benefits)
		p.Bottlenecks = sanitizeStrSlice(p.Bottlenecks)
		p.Tradeoffs = sanitizeStrSlice(p.Tradeoffs)
		p.UnsuitableWhen = sanitizeStrSlice(p.UnsuitableWhen)
		p.ScalingPaths = sanitizeStrSlice(p.ScalingPaths)
		p.MigrationNotes = SanitizeLine(p.MigrationNotes)
	}
	for i := range r.SavedCustom {
		c := &r.SavedCustom[i]
		c.ID = SanitizeLine(c.ID)
		c.Name = SanitizeLine(c.Name)
		c.SourceTopology = SanitizeLine(c.SourceTopology)
		c.SavedAt = sanitizeStrPtr(c.SavedAt)
		c.StreamWritersMode = SanitizeLine(c.StreamWritersMode)
		c.DBCPMax = SanitizeLine(c.DBCPMax)
	}
}

// SanitizeTopologyStatus strips ANSI/OSC escapes and control characters from all untrusted strings.
func SanitizeTopologyStatus(r *TopologyStatusResult) {
	if r == nil {
		return
	}
	r.ToolVersion = SanitizeLine(r.ToolVersion)
	r.ToolCommit = sanitizeStrPtr(r.ToolCommit)
	r.Error = SanitizeLine(r.Error)
	r.ConfiguredTopology = SanitizeLine(r.ConfiguredTopology)
	r.Origin = SanitizeLine(r.Origin)
	r.OriginPreset = sanitizeStrPtr(r.OriginPreset)
	r.RunningTopology = SanitizeLine(r.RunningTopology)
	r.DriftReasons = sanitizeStrSlice(r.DriftReasons)
	r.PresetRevisionConfigured = SanitizeLine(r.PresetRevisionConfigured)
	r.PresetRevisionRegistry = SanitizeLine(r.PresetRevisionRegistry)
	for i := range r.Workers {
		w := &r.Workers[i]
		w.Name = SanitizeLine(w.Name)
		w.Role = SanitizeLine(w.Role)
		w.App = SanitizeLine(w.App)
		w.State = SanitizeLine(w.State)
		w.Health = sanitizeStrPtr(w.Health)
		w.MemUsage = sanitizeStrPtr(w.MemUsage)
		w.MemLimit = sanitizeStrPtr(w.MemLimit)
	}
	r.Replication.FailedServices = sanitizeStrSlice(r.Replication.FailedServices)
	r.PGConnections.Source = SanitizeLine(r.PGConnections.Source)
	r.Redis.Mode = SanitizeLine(r.Redis.Mode)
	r.Redis.RequiredBy = sanitizeStrSlice(r.Redis.RequiredBy)
	for i := range r.AdvisoryAlerts {
		a := &r.AdvisoryAlerts[i]
		a.ID = SanitizeLine(a.ID)
		a.Severity = SanitizeLine(a.Severity)
		a.Message = SanitizeLine(a.Message)
		a.Remediation = SanitizeLine(a.Remediation)
	}
}

// SanitizeTopologyRecommend strips ANSI/OSC escapes and control characters from all untrusted strings.
func SanitizeTopologyRecommend(r *TopologyRecommendResult) {
	if r == nil {
		return
	}
	r.ToolVersion = SanitizeLine(r.ToolVersion)
	r.ToolCommit = sanitizeStrPtr(r.ToolCommit)
	r.Error = SanitizeLine(r.Error)
	r.Hardware.CPUSource = SanitizeLine(r.Hardware.CPUSource)
	r.Hardware.RAMSource = SanitizeLine(r.Hardware.RAMSource)
	r.Hardware.CurrentStackRAMSource = SanitizeLine(r.Hardware.CurrentStackRAMSource)
	r.Hardware.PGSource = SanitizeLine(r.Hardware.PGSource)
	r.Hardware.Storage.DataDir.Path = sanitizeStrPtr(r.Hardware.Storage.DataDir.Path)
	r.Hardware.Storage.DataDir.Source = SanitizeLine(r.Hardware.Storage.DataDir.Source)
	r.Hardware.Storage.MediaDir.Path = sanitizeStrPtr(r.Hardware.Storage.MediaDir.Path)
	r.Hardware.Storage.MediaDir.Source = SanitizeLine(r.Hardware.Storage.MediaDir.Source)
	r.Workload.Federation = SanitizeLine(r.Workload.Federation)
	r.Workload.Bridges = SanitizeLine(r.Workload.Bridges)
	r.Workload.Media = SanitizeLine(r.Workload.Media)
	r.Workload.Preference = SanitizeLine(r.Workload.Preference)
	r.Recommendation.PresetID = SanitizeLine(r.Recommendation.PresetID)
	r.Recommendation.PresetName = SanitizeLine(r.Recommendation.PresetName)
	r.Recommendation.Confidence = SanitizeLine(r.Recommendation.Confidence)
	r.Recommendation.Reasons = sanitizeStrSlice(r.Recommendation.Reasons)
	r.Recommendation.Warnings = sanitizeStrSlice(r.Recommendation.Warnings)
	r.Recommendation.Bottlenecks = sanitizeStrSlice(r.Recommendation.Bottlenecks)
	r.Recommendation.EstimatesSource = SanitizeLine(r.Recommendation.EstimatesSource)
}

// SanitizeTopologyDetails strips ANSI/OSC escapes and control characters from all untrusted strings.
func SanitizeTopologyDetails(r *TopologyDetailsResult) {
	if r == nil {
		return
	}
	r.ToolVersion = SanitizeLine(r.ToolVersion)
	r.ToolCommit = sanitizeStrPtr(r.ToolCommit)
	r.Error = SanitizeLine(r.Error)
	r.Topology.ID = SanitizeLine(r.Topology.ID)
	r.Topology.Origin = SanitizeLine(r.Topology.Origin)
	r.Topology.Revision = SanitizeLine(r.Topology.Revision)
	r.Topology.StreamWritersMode = SanitizeLine(r.Topology.StreamWritersMode)
	r.Redis.RequiredBy = sanitizeStrSlice(r.Redis.RequiredBy)
	r.Redis.Mode = SanitizeLine(r.Redis.Mode)
	r.Redis.ConfiguredMode = SanitizeLine(r.Redis.ConfiguredMode)
	r.Redis.Host = sanitizeStrPtr(r.Redis.Host)
	r.Redis.Persistence = sanitizeStrPtr(r.Redis.Persistence)
	r.Redis.Network = sanitizeStrPtr(r.Redis.Network)
	r.Database.Mode = SanitizeLine(r.Database.Mode)
	r.Limits.MainMemLimit = sanitizeStrPtr(r.Limits.MainMemLimit)
	r.Limits.WorkerMemLimit = sanitizeStrPtr(r.Limits.WorkerMemLimit)
	r.Limits.WorkerCPUs = sanitizeStrPtr(r.Limits.WorkerCPUs)
	for i := range r.Services {
		s := &r.Services[i]
		s.Name = SanitizeLine(s.Name)
		s.Role = SanitizeLine(s.Role)
		s.WorkerName = SanitizeLine(s.WorkerName)
		s.App = SanitizeLine(s.App)
		s.ConfigFile = SanitizeLine(s.ConfigFile)
	}
	if r.InstanceMap != nil {
		cleanIM := make(map[string]TopologyInstanceEndpoint, len(r.InstanceMap))
		for k, ep := range r.InstanceMap {
			ep.Host = SanitizeLine(ep.Host)
			cleanIM[SanitizeLine(k)] = ep
		}
		r.InstanceMap = cleanIM
	}
	if r.StreamWriters != nil {
		cleanSW := make(map[string][]string, len(r.StreamWriters))
		for k, vs := range r.StreamWriters {
			cleanSW[SanitizeLine(k)] = sanitizeStrSlice(vs)
		}
		r.StreamWriters = cleanSW
	}
	r.Duties.FederationSenderInstances = sanitizeStrSlice(r.Duties.FederationSenderInstances)
	r.Duties.OutboundFederationRestrictedTo = sanitizeStrSlice(r.Duties.OutboundFederationRestrictedTo)
	r.Duties.RunBackgroundTasksOn = sanitizeStrPtr(r.Duties.RunBackgroundTasksOn)
	r.Duties.UpdateUserDirectoryFromWorker = sanitizeStrPtr(r.Duties.UpdateUserDirectoryFromWorker)
	r.Duties.NotifyAppservicesFromWorker = sanitizeStrPtr(r.Duties.NotifyAppservicesFromWorker)
	r.Duties.PusherInstances = sanitizeStrSlice(r.Duties.PusherInstances)
	r.Duties.MediaInstanceRunningBackgroundJobs = sanitizeStrPtr(r.Duties.MediaInstanceRunningBackgroundJobs)
}

// SanitizeRedisStatus strips ANSI/OSC escapes and control characters from all untrusted strings.
func SanitizeRedisStatus(r *RedisStatusResult) {
	if r == nil {
		return
	}
	r.ToolVersion = SanitizeLine(r.ToolVersion)
	r.ToolCommit = sanitizeStrPtr(r.ToolCommit)
	r.Error = SanitizeLine(r.Error)
	r.Mode = SanitizeLine(r.Mode)
	r.ConfiguredMode = SanitizeLine(r.ConfiguredMode)
	r.RequiredBy = sanitizeStrSlice(r.RequiredBy)
	r.Host = sanitizeStrPtr(r.Host)
	r.Persistence = sanitizeStrPtr(r.Persistence)
	r.MaxmemorySetting = sanitizeStrPtr(r.MaxmemorySetting)
	r.Network = sanitizeStrPtr(r.Network)
	r.Version = sanitizeStrPtr(r.Version)
	r.ServerKind = sanitizeStrPtr(r.ServerKind)
	r.MaxmemoryPolicy = sanitizeStrPtr(r.MaxmemoryPolicy)
	r.Notes = sanitizeStrSlice(r.Notes)
}

// SanitizeRedisCheck strips ANSI/OSC escapes and control characters from all untrusted strings.
func SanitizeRedisCheck(r *RedisCheckResult) {
	if r == nil {
		return
	}
	r.ToolVersion = SanitizeLine(r.ToolVersion)
	r.ToolCommit = sanitizeStrPtr(r.ToolCommit)
	r.Mode = SanitizeLine(r.Mode)
	r.ConfiguredMode = SanitizeLine(r.ConfiguredMode)
	r.Host = sanitizeStrPtr(r.Host)
	r.Network = sanitizeStrPtr(r.Network)
	r.ServerKind = sanitizeStrPtr(r.ServerKind)
	r.Version = sanitizeStrPtr(r.Version)
	r.MaxmemoryPolicy = sanitizeStrPtr(r.MaxmemoryPolicy)
	for i := range r.Steps {
		r.Steps[i].Step = SanitizeLine(r.Steps[i].Step)
		r.Steps[i].Status = SanitizeLine(r.Steps[i].Status)
		r.Steps[i].Detail = SanitizeLine(r.Steps[i].Detail)
	}
	r.Notes = sanitizeStrSlice(r.Notes)
	r.Error = sanitizeStrPtr(r.Error)
	r.Remediation = sanitizeStrPtr(r.Remediation)
}

// SanitizeSettingsSchema strips ANSI/OSC escapes and control characters from all schema strings.
func SanitizeSettingsSchema(s *SettingsSchema) {
	if s == nil {
		return
	}
	s.Version = SanitizeLine(s.Version)
	for i := range s.Bridges {
		b := &s.Bridges[i]
		b.Name = SanitizeLine(b.Name)
		b.Label = SanitizeLine(b.Label)
		b.EnabledSetting = SanitizeLine(b.EnabledSetting)
		b.ComposeService = SanitizeLine(b.ComposeService)
		b.Encryption = SanitizeLine(b.Encryption)
		b.ExtraSettings = sanitizeStrSlice(b.ExtraSettings)
		b.RequiredSettings = sanitizeStrSlice(b.RequiredSettings)
		b.UserSecrets = sanitizeStrSlice(b.UserSecrets)
		b.UnsupportedAuth = sanitizeStrSlice(b.UnsupportedAuth)
		b.Notes = SanitizeLine(b.Notes)
	}
	for i := range s.Clients {
		c := &s.Clients[i]
		c.Name = SanitizeLine(c.Name)
		c.Label = SanitizeLine(c.Label)
		c.EnabledSetting = SanitizeLine(c.EnabledSetting)
		c.HostSetting = SanitizeLine(c.HostSetting)
		c.PortSetting = SanitizeLine(c.PortSetting)
		c.Delivery = SanitizeLine(c.Delivery)
		c.Description = SanitizeLine(c.Description)
	}
	for i := range s.Services {
		svc := &s.Services[i]
		svc.Name = SanitizeLine(svc.Name)
		svc.Label = SanitizeLine(svc.Label)
		svc.Category = SanitizeLine(svc.Category)
		svc.File = SanitizeLine(svc.File)
		svc.EnabledSetting = SanitizeLine(svc.EnabledSetting)
		svc.ComposeService = SanitizeLine(svc.ComposeService)
		svc.HostSetting = SanitizeLine(svc.HostSetting)
		svc.PortSetting = SanitizeLine(svc.PortSetting)
		svc.DefaultHostPrefix = SanitizeLine(svc.DefaultHostPrefix)
		svc.RequiredSettings = sanitizeStrSlice(svc.RequiredSettings)
		for j := range svc.ConditionalRequired {
			svc.ConditionalRequired[j].WhenKey = SanitizeLine(svc.ConditionalRequired[j].WhenKey)
			svc.ConditionalRequired[j].WhenValues = sanitizeStrSlice(svc.ConditionalRequired[j].WhenValues)
			svc.ConditionalRequired[j].Setting = SanitizeLine(svc.ConditionalRequired[j].Setting)
		}
		svc.RequiresSettings = sanitizeStrSlice(svc.RequiresSettings)
		svc.UnsupportedAuth = sanitizeStrSlice(svc.UnsupportedAuth)
		svc.ExtraSettings = sanitizeStrSlice(svc.ExtraSettings)
		svc.SecretSettings = sanitizeStrSlice(svc.SecretSettings)
		svc.UserSecrets = sanitizeStrSlice(svc.UserSecrets)
		svc.MasRequiredSecrets = sanitizeStrSlice(svc.MasRequiredSecrets)
		svc.GuideKey = SanitizeLine(svc.GuideKey)
		svc.Description = SanitizeLine(svc.Description)
	}
	for i := range s.Settings {
		st := &s.Settings[i]
		st.Name = SanitizeLine(st.Name)
		st.File = SanitizeLine(st.File)
		st.Kind = SanitizeLine(st.Kind)
		st.Default = SanitizeLine(st.Default)
		st.Use = SanitizeLine(st.Use)
		st.Description = SanitizeLine(st.Description)
	}
}
