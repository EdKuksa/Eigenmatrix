package control

import (
	"context"
	"fmt"
	"os"
	"strings"

	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
)

// RefreshAllCmd triggers initial async data fetches for Dashboard, Topology/Redis, & Version/Update badges.
func (m Model) RefreshAllCmd() tea.Cmd {
	if m.client == nil {
		return nil
	}
	cmds := []tea.Cmd{
		m.LoadStatusCmd(),
		m.LoadVersionCmd(),
		m.LoadUpdatesBundleCmd(),
		m.LoadTopologyStatusCmd(),
		m.LoadRedisStatusCmd(),
	}
	if m.topoCacheDirty || m.TopologyDetails != nil || m.TopologyList != nil || (m.ActiveTab == TabConfig && m.ConfigSub == 2) {
		cmds = append(cmds, m.LoadTopologyDetailsCmd(), m.LoadTopologyListCmd())
	}
	if m.ActiveTab == TabBridges || m.BridgeHealth != nil {
		cmds = append(cmds, m.LoadBridgeHealthCmd())
	}
	return tea.Batch(cmds...)
}

// LoadTopologyBundleCmd fetches topology list, status, details, recommendation, and Redis status.
func (m Model) LoadTopologyBundleCmd() tea.Cmd {
	if m.client == nil {
		return nil
	}
	return tea.Batch(
		m.LoadTopologyListCmd(),
		m.LoadTopologyStatusCmd(),
		m.LoadTopologyDetailsCmd(),
		m.LoadTopologyRecommendCmd(),
		m.LoadRedisStatusCmd(),
	)
}

func (m Model) LoadTopologyListCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return TopologyListLoadedMsg{}
		}
		res, err := c.TopologyList(context.Background())
		return TopologyListLoadedMsg{Result: res, Err: err}
	}
}

func (m Model) LoadTopologyStatusCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return TopologyStatusLoadedMsg{}
		}
		res, err := c.TopologyStatus(context.Background())
		return TopologyStatusLoadedMsg{Result: res, Err: err}
	}
}

func (m Model) LoadTopologyDetailsCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return TopologyDetailsLoadedMsg{}
		}
		res, err := c.TopologyDetails(context.Background())
		return TopologyDetailsLoadedMsg{Result: res, Err: err}
	}
}

func (m Model) LoadTopologyRecommendCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return TopologyRecommendLoadedMsg{}
		}
		res, err := c.TopologyRecommend(context.Background())
		return TopologyRecommendLoadedMsg{Result: res, Err: err}
	}
}

func (m Model) LoadRedisStatusCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return RedisStatusLoadedMsg{}
		}
		res, err := c.RedisStatus(context.Background())
		return RedisStatusLoadedMsg{Result: res, Err: err}
	}
}

func (m Model) RunRedisCheckCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return RedisCheckLoadedMsg{Err: fmt.Errorf("no CLI runner configured")}
		}
		res, err := c.RedisCheck(context.Background())
		return RedisCheckLoadedMsg{Result: res, Err: err}
	}
}

func (m Model) LoadStatusCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return StatusLoadedMsg{}
		}
		ctx := context.Background()
		rep, err := c.StatusWithStats(ctx)
		if err != nil {
			// Fallback to basic status --json if --stats fails on an older host/state
			if basic, err2 := c.Status(ctx); err2 == nil {
				return StatusLoadedMsg{Report: basic}
			}
		}
		return StatusLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadVersionCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return VersionLoadedMsg{}
		}
		v, err := c.Version(context.Background())
		return VersionLoadedMsg{Info: v, Err: err}
	}
}

func (m Model) LoadClientsCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return ClientsLoadedMsg{}
		}
		rep, err := c.ClientList(context.Background())
		return ClientsLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadBridgeHealthCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return BridgeHealthLoadedMsg{}
		}
		rep, err := c.BridgeHealth(context.Background())
		return BridgeHealthLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadPlanCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return PlanLoadedMsg{}
		}
		p, err := c.ConfigPlan(context.Background(), true)
		return PlanLoadedMsg{Report: p, Err: err}
	}
}

func (m Model) LoadUsersCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return UsersLoadedMsg{}
		}
		out, err := c.RunText(context.Background(), "user", "list")
		return UsersLoadedMsg{Output: out.Combined(), Err: err}
	}
}

func (m Model) LoadUserDevicesCmd(user string) tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return UserDevicesLoadedMsg{}
		}
		rep, err := c.UserDevices(context.Background(), user)
		return UserDevicesLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadRoomsCmd(search string) tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return RoomsLoadedMsg{}
		}
		rep, err := c.RoomList(context.Background(), search, 100)
		return RoomsLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadRoomDetailCmd(roomID string) tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return RoomDetailLoadedMsg{}
		}
		rep, err := c.RoomShow(context.Background(), roomID)
		return RoomDetailLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadReportsCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return ReportsLoadedMsg{}
		}
		rep, err := c.ReportList(context.Background(), 100)
		return ReportsLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadReportDetailCmd(reportID string) tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return ReportDetailLoadedMsg{}
		}
		rep, err := c.ReportShow(context.Background(), reportID)
		return ReportDetailLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadMediaCmd(scope, target string) tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return MediaLoadedMsg{}
		}
		rep, err := c.MediaList(context.Background(), scope, target, 100)
		return MediaLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadFederationCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return FederationLoadedMsg{}
		}
		rep, err := c.FederationList(context.Background(), 100)
		return FederationLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadFederationDetailCmd(dest string) tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return FederationDetailLoadedMsg{}
		}
		rep, err := c.FederationShow(context.Background(), dest)
		return FederationDetailLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadStatsCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return StatsLoadedMsg{}
		}
		rep, err := c.ServerStats(context.Background())
		return StatsLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadUpdatesBundleCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return UpdatesBundleLoadedMsg{}
		}
		ctx := context.Background()
		ver, _ := c.Version(ctx)
		uc, ucErr := c.UpgradeCheck(ctx)
		chk, chkErr := c.UpdateCheck(ctx)
		plan, planErr := c.UpdatePlan(ctx)
		var errs []string
		if ucErr != nil {
			errs = append(errs, "upgrade-check: "+cli.SanitizeLine(ucErr.Error()))
		}
		if chkErr != nil {
			errs = append(errs, "update --check: "+cli.SanitizeLine(chkErr.Error()))
		}
		if planErr != nil {
			errs = append(errs, "update --plan: "+cli.SanitizeLine(planErr.Error()))
		}
		var err error
		if len(errs) > 0 {
			err = fmt.Errorf("%s", strings.Join(errs, "; "))
		}
		return UpdatesBundleLoadedMsg{
			Version:      ver,
			UpgradeCheck: uc,
			UpdateCheck:  chk,
			UpdatePlan:   plan,
			Err:          err,
		}
	}
}

func (m Model) LoadTroubleshootCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return TroubleshootLoadedMsg{}
		}
		rep, err := c.Troubleshoot(context.Background())
		return TroubleshootLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadDoctorCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return DoctorLoadedMsg{}
		}
		rep, err := c.Doctor(context.Background())
		return DoctorLoadedMsg{Report: rep, Err: err}
	}
}

func (m Model) LoadSecretsCmd() tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return SecretsLoadedMsg{}
		}
		ctx := context.Background()
		stOut, stErr := c.RunText(ctx, "secrets", "status")
		rnOut, rnErr := c.RunText(ctx, "secrets", "renew", "--list")
		var errs []string
		if stErr != nil {
			msg := strings.TrimSpace(stOut.Stderr)
			if msg == "" {
				msg = stErr.Error()
			}
			errs = append(errs, "secrets status: "+cli.SanitizeLine(msg))
		}
		if rnErr != nil {
			msg := strings.TrimSpace(rnOut.Stderr)
			if msg == "" {
				msg = rnErr.Error()
			}
			errs = append(errs, "secrets renew --list: "+cli.SanitizeLine(msg))
		}
		var err error
		if len(errs) > 0 {
			err = fmt.Errorf("%s", strings.Join(errs, "; "))
		}
		return SecretsLoadedMsg{
			StatusOutput: stOut.Combined(),
			RenewList:    parseRenewList(rnOut.Stdout),
			Err:          err,
		}
	}
}

func (m Model) RunOffboardDryRunCmd(user string) tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return OffboardDryRunMsg{User: user, Output: "(dry-run preview unavailable without CLI)"}
		}
		out, err := c.RunText(context.Background(), "user", "offboard", user, "--dry-run")
		return OffboardDryRunMsg{User: user, Output: out.Combined(), Err: err}
	}
}

func (m Model) RunRestoreVerifyCmd(archivePath string) tea.Cmd {
	c := m.client
	return func() tea.Msg {
		if c == nil {
			return RestoreVerifyMsg{Archive: archivePath, Output: "(verification unavailable without CLI)"}
		}
		if strings.HasPrefix(archivePath, "-") {
			return RestoreVerifyMsg{Archive: archivePath, Err: fmt.Errorf("invalid archive path")}
		}
		out, err := c.RunText(context.Background(), "backup", "verify", archivePath)
		return RestoreVerifyMsg{Archive: archivePath, Output: out.Combined(), Err: err}
	}
}

// SaveSingleSettingCmd updates one non-secret setting atomically via SaveSettingsBatchCmd
// so all write paths enforce identical fail-closed schema, secret, passthrough, collision,
// and config-check rollback guards.
func (m Model) SaveSingleSettingCmd(key, val string) tea.Cmd {
	batch := m.SaveSettingsBatchCmd(key, map[string]string{key: val}, false)
	return func() tea.Msg {
		msg := batch().(SettingSavedMsg)
		if msg.Err == nil {
			msg.Val = val
		}
		return msg
	}
}

// SaveSettingsBatchCmd atomically updates multiple non-secret settings across
// config.env and/or integrations.env, checks subdomain collisions beforehand,
// validates via 'eigenmatrix config check' once, and rolls back BOTH modified
// files on any write or validation error.
func (m Model) SaveSettingsBatchCmd(label string, updates map[string]string, runUpAfter bool) tea.Cmd {
	state := m.state
	schema := m.schema
	client := m.client
	return func() tea.Msg {
		if schema == nil {
			return SettingSavedMsg{Key: label, Err: fmt.Errorf("settings schema unavailable; refusing to write config files without secret filtering")}
		}
		metaByName := make(map[string]cli.SettingMeta, len(schema.Settings))
		defaults := make(map[string]string, len(schema.Settings))
		for _, s := range schema.Settings {
			metaByName[s.Name] = s
			defaults[s.Name] = s.Default
		}

		lookupMeta := func(name string) (cli.SettingMeta, bool) {
			if meta, ok := metaByName[name]; ok {
				return meta, true
			}
			if strings.HasPrefix(name, "BRIDGE_") {
				for _, b := range schema.Bridges {
					upper := strings.ToUpper(b.Name)
					if upper == "" {
						continue
					}
					if name == "BRIDGE_"+upper {
						if meta, ok := metaByName["BRIDGE_<NAME>"]; ok {
							return meta, true
						}
						break
					}
					if strings.HasPrefix(name, "BRIDGE_"+upper+"_") {
						suf := strings.TrimPrefix(name, "BRIDGE_"+upper+"_")
						if meta, ok := metaByName["BRIDGE_<NAME>_"+suf]; ok {
							return meta, true
						}
						break
					}
				}
			}
			return cli.SettingMeta{}, false
		}

		serverUpdates := map[string]string{}
		integUpdates := map[string]string{}
		for k, v := range updates {
			meta, ok := lookupMeta(k)
			if !ok {
				return SettingSavedMsg{Key: label, Err: fmt.Errorf("unknown setting %q", k)}
			}
			if meta.Default != "" && meta.Default != "-" {
				if _, exists := defaults[k]; !exists {
					defaults[k] = meta.Default
				}
			}
			if meta.Use == "secret" || meta.Kind == "secret" || meta.File == "-" {
				return SettingSavedMsg{Key: label, Err: fmt.Errorf("%s is a secret; use 'eigenmatrix secrets set %s'", k, k)}
			}
			if meta.Use == "passthrough" || meta.File == "either" {
				return SettingSavedMsg{Key: label, Err: fmt.Errorf("%s is an environment passthrough variable and cannot be written to config files", k)}
			}
			if strings.Contains(v, cli.RedactedSentinel) {
				return SettingSavedMsg{Key: label, Err: fmt.Errorf("%s value cannot contain literal %s", k, cli.RedactedSentinel)}
			}
			switch meta.File {
			case "server":
				serverUpdates[k] = v
			case "integrations":
				integUpdates[k] = v
			default:
				return SettingSavedMsg{Key: label, Err: fmt.Errorf("%s has unsupported config target %q", k, meta.File)}
			}
		}

		if len(serverUpdates) == 0 && len(integUpdates) == 0 {
			return SettingSavedMsg{Key: label, Val: "saved", RunUpAfter: runUpAfter}
		}

		// Merge current config + integrations + planned updates and check subdomain collisions before touching disk.
		merged := map[string]string{}
		if state != nil {
			for k, v := range state.ConfigValues {
				merged[k] = v
			}
			for k, v := range state.IntegrationsValues {
				merged[k] = v
			}
		}
		for k, v := range updates {
			merged[k] = v
		}
		if cols := cli.DetectSubdomainCollisions(merged); len(cols) > 0 {
			c := cols[0]
			return SettingSavedMsg{Key: label, Err: fmt.Errorf("subdomain collision on %s (%s)", c.Host, strings.Join(c.Services, ", "))}
		}

		cfgPath := "config.env"
		intPath := "integrations.env"
		if state != nil {
			if state.ConfigFile != "" {
				cfgPath = state.ConfigFile
			}
			if state.IntegrationsFile != "" {
				intPath = state.IntegrationsFile
			}
		}

		var prevCfg, newCfg string
		var hadCfg bool
		if len(serverUpdates) > 0 {
			var err error
			prevCfg, hadCfg, err = cli.ReadFileIfExists(cfgPath)
			if err != nil {
				return SettingSavedMsg{Key: label, Err: err}
			}
			newCfg, err = cli.UpdateEnvContent(prevCfg, serverUpdates, cli.UpdateOptions{
				Header:   "# Eigenmatrix server configuration",
				Defaults: defaults,
			})
			if err != nil {
				return SettingSavedMsg{Key: label, Err: err}
			}
		}

		var prevInt, newInt string
		var hadInt bool
		if len(integUpdates) > 0 {
			var err error
			prevInt, hadInt, err = cli.ReadFileIfExists(intPath)
			if err != nil {
				return SettingSavedMsg{Key: label, Err: err}
			}
			newInt, err = cli.UpdateEnvContent(prevInt, integUpdates, cli.UpdateOptions{
				Header:   "# Eigenmatrix integrations",
				Defaults: defaults,
			})
			if err != nil {
				return SettingSavedMsg{Key: label, Err: err}
			}
		}

		// Persist a 0700/0600 pre-change snapshot in .config-backups/ so the
		// user can roll back later if 'eigenmatrix up' fails.
		snap, snapCreated, _ := cli.SaveConfigSnapshot(cfgPath, intPath, label)

		rollback := func(wroteCfg, wroteInt bool) {
			if wroteCfg {
				if hadCfg {
					_ = cli.WriteEnvFileAtomic(cfgPath, prevCfg, false)
				} else {
					_ = removeIfRegular(cfgPath)
				}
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

		wroteCfg, wroteInt := false, false
		if len(serverUpdates) > 0 {
			if err := cli.WriteEnvFileAtomic(cfgPath, newCfg, !hadCfg); err != nil {
				return SettingSavedMsg{Key: label, Err: err}
			}
			wroteCfg = true
		}
		if len(integUpdates) > 0 {
			if err := cli.WriteEnvFileAtomic(intPath, newInt, !hadInt); err != nil {
				rollback(wroteCfg, false)
				return SettingSavedMsg{Key: label, Err: err}
			}
			wroteInt = true
		}

		if client != nil && state != nil && state.Initialised && !state.SecretsLocked {
			if out, err := client.RunText(context.Background(), "config", "check"); err != nil {
				rollback(wroteCfg, wroteInt)
				return SettingSavedMsg{Key: label, Err: fmt.Errorf("config check failed (rolled back): %s", cli.SanitizeLine(out.Combined()))}
			}
		}
		return SettingSavedMsg{Key: label, Val: "saved", RunUpAfter: runUpAfter}
	}
}

// SaveConfigUpdatesCmd atomically updates multiple non-secret settings via SaveSettingsBatchCmd.
func (m Model) SaveConfigUpdatesCmd(label string, updates map[string]string) tea.Cmd {
	return m.SaveSettingsBatchCmd(label, updates, false)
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
