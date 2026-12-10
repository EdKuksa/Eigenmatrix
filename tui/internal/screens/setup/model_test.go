package setup

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/ui"
)

func keyRune(r rune) tea.KeyMsg {
	return tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{r}}
}

func keyType(kt tea.KeyType) tea.KeyMsg {
	return tea.KeyMsg{Type: kt}
}

func TestSetupFlowAndProxyTargets(t *testing.T) {
	state := &cli.ConfigState{
		ConfigFile:         filepath.Join(t.TempDir(), "config.env"),
		IntegrationsFile:   filepath.Join(t.TempDir(), "integrations.env"),
		ConfigValues:       map[string]string{},
		IntegrationsValues: map[string]string{},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1, Bridges: defaultBridges()}, state, ui.NewTheme())

	// Step 1: edit MATRIX_SERVER_NAME -> auto-fills homeserver and element hosts.
	m, _ = m.Update(keyType(tea.KeyEnter))
	if !m.IsEditingText() {
		t.Fatalf("expected editing mode on MATRIX_SERVER_NAME")
	}
	for _, r := range "mx-test.internal" {
		m, _ = m.Update(keyRune(r))
	}
	m, _ = m.Update(keyType(tea.KeyEnter))
	if m.Values["MATRIX_SERVER_NAME"] != "mx-test.internal" {
		t.Fatalf("got server name %q", m.Values["MATRIX_SERVER_NAME"])
	}
	if m.Values["MATRIX_HOMESERVER_HOST"] != "matrix.mx-test.internal" {
		t.Fatalf("expected auto-filled homeserver host, got %q", m.Values["MATRIX_HOMESERVER_HOST"])
	}
	v1 := m.ViewMain(90)
	if !strings.Contains(v1, "PERMANENT CHOICE") {
		t.Fatalf("expected permanent warning on Step 1")
	}

	// Step 3: Proxy layout cycling updates live forward targets matching eigenmatrix's edge_name.
	m.JumpToStep(StepProxy)
	vLocal := m.ViewMain(90)
	if !strings.Contains(vLocal, "http://127.0.0.1:8008") {
		t.Fatalf("expected localhost target in:\n%s", vLocal)
	}
	m, _ = m.Update(keyType(tea.KeyRight)) // -> docker-network
	vNet := m.ViewMain(90)
	if !strings.Contains(vNet, "Docker network: proxy") || !strings.Contains(vNet, "http://matrix-homeserver:8008") {
		t.Fatalf("expected docker-network target matrix-homeserver:8008 in:\n%s", vNet)
	}
	m, _ = m.Update(keyType(tea.KeyRight)) // -> remote-tls
	vTLS := m.ViewMain(90)
	if !strings.Contains(vTLS, "internal CA") {
		t.Fatalf("expected remote-tls target in:\n%s", vTLS)
	}
}

func TestBridgesStudioCapabilitiesGuardsAndSave(t *testing.T) {
	dir := t.TempDir()
	state := &cli.ConfigState{
		ConfigFile:         filepath.Join(dir, "config.env"),
		IntegrationsFile:   filepath.Join(dir, "integrations.env"),
		ConfigExists:       false,
		ConfigValues:       map[string]string{"MATRIX_SERVER_NAME": "mx-test.internal", "MATRIX_HOMESERVER_HOST": "matrix.mx-test.internal"},
		IntegrationsValues: map[string]string{},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1, Bridges: defaultBridges()}, state, ui.NewTheme())
	m.JumpToStep(StepBridges)

	// Verify all 15 bridges appear in the list view.
	listView := m.ViewMain(100)
	for _, label := range []string{
		"WhatsApp", "Signal", "Telegram", "Discord", "Slack", "Google Messages", "Google Voice",
		"Facebook Messenger", "Twitter / X", "Bluesky", "LinkedIn", "iMessage",
		"IRC (Heisenbridge)", "Steam", "Email (Postmoogle)",
	} {
		if !strings.Contains(listView, label) {
			t.Fatalf("missing bridge %q in Bridges Studio view", label)
		}
	}

	// Toggle WhatsApp on via Space.
	m, _ = m.Update(keyRune(' '))
	if m.Values["BRIDGE_WHATSAPP"] != "true" {
		t.Fatalf("expected BRIDGE_WHATSAPP=true")
	}

	twIdx, imIdx, dcIdx := -1, -1, -1
	for i, b := range m.Bridges {
		switch b.Name {
		case "twitter":
			twIdx = i
		case "imessage":
			imIdx = i
		case "discord":
			dcIdx = i
		}
	}

	// Enable Twitter too so we can verify global BRIDGE_ENCRYPTION=on auto-sets BRIDGE_TWITTER_ENCRYPTION=off.
	m.BridgeCursor = twIdx
	m, _ = m.Update(keyRune(' '))

	// Twitter encryption guard
	m, _ = m.Update(keyType(tea.KeyEnter))
	for _, f := range m.bridgeEditFields(m.Bridges[twIdx]) {
		if f.Key == "BRIDGE_TWITTER_ENCRYPTION" && !f.Disabled {
			t.Fatalf("expected BRIDGE_TWITTER_ENCRYPTION to be disabled")
		}
	}
	m, _ = m.Update(keyType(tea.KeyEsc))

	// Discord: no 'recent' in history, RELAY disabled
	for _, f := range m.bridgeEditFields(m.Bridges[dcIdx]) {
		if f.Key == "BRIDGE_DISCORD_RELAY" && !f.Disabled {
			t.Fatalf("expected BRIDGE_DISCORD_RELAY to be disabled")
		}
		if f.Key == "BRIDGE_DISCORD_HISTORY" {
			for _, o := range f.Options {
				if o == "recent" {
					t.Fatalf("Discord history must not offer 'recent'")
				}
			}
		}
	}

	// On fresh setup (!ConfigExists), BlueBubbles TTY handoff button is guarded/disabled.
	m.BridgeCursor = imIdx
	m, _ = m.Update(keyType(tea.KeyEnter))
	for _, f := range m.bridgeEditFields(m.Bridges[imIdx]) {
		if f.Key == "_ACTION_BB_PASS" && !f.Disabled {
			t.Fatalf("expected _ACTION_BB_PASS disabled before config.env is saved")
		}
	}

	// Once ConfigExists=true, BlueBubbles TTY handoff button emits RequestTTYMsg.
	state.ConfigExists = true
	m.RefreshState(state)
	for i, f := range m.bridgeEditFields(m.Bridges[imIdx]) {
		if f.Key == "_ACTION_BB_PASS" {
			if f.Disabled {
				t.Fatalf("expected _ACTION_BB_PASS enabled when config.env exists")
			}
			m.SubCursor = i
			_, cmd := m.Update(keyType(tea.KeyEnter))
			ttyMsg, ok := cmd().(RequestTTYMsg)
			if !ok || strings.Join(ttyMsg.Args, " ") != "secrets set BRIDGE_IMESSAGE_BLUEBUBBLES_PASSWORD" {
				t.Fatalf("unexpected TTY msg: %#v", ttyMsg)
			}
		}
	}
	m, _ = m.Update(keyType(tea.KeyEsc))

	// Verify Bridges Studio displays uppercase 'G: global defaults' (never clipped 'g' looking like 'q').
	if !strings.Contains(listView, "G: global defaults") {
		t.Fatalf("expected 'G: global defaults' hint in Bridges Studio view:\n%s", listView)
	}

	// Global defaults: uppercase 'G' opens globals view, and cycling BRIDGE_ENCRYPTION -> on auto-sets BRIDGE_TWITTER_ENCRYPTION=off.
	m, _ = m.Update(keyRune('G'))
	if m.BridgeSub != bridgeGlobalsView {
		t.Fatalf("expected uppercase 'G' to open bridgeGlobalsView, got %v", m.BridgeSub)
	}
	m.SubCursor = 1 // BRIDGE_ENCRYPTION
	m, _ = m.Update(keyType(tea.KeyRight))
	if m.Values["BRIDGE_ENCRYPTION"] != "on" {
		t.Fatalf("expected BRIDGE_ENCRYPTION=on, got %q", m.Values["BRIDGE_ENCRYPTION"])
	}
	if m.Values["BRIDGE_TWITTER_ENCRYPTION"] != "off" {
		t.Fatalf("expected BRIDGE_TWITTER_ENCRYPTION=off auto-guarded, got %q", m.Values["BRIDGE_TWITTER_ENCRYPTION"])
	}
	m, _ = m.Update(keyType(tea.KeyEsc))

	// Lowercase 'g' remains accepted as a fallback alias.
	m, _ = m.Update(keyRune('g'))
	if m.BridgeSub != bridgeGlobalsView {
		t.Fatalf("expected lowercase 'g' fallback to open bridgeGlobalsView, got %v", m.BridgeSub)
	}
	m, _ = m.Update(keyType(tea.KeyEsc))

	// Reset ConfigExists to false for initial save test.
	state.ConfigExists = false
	m.JumpToStep(StepReview)
	if m.CachedDiff == "" {
		t.Fatalf("expected CachedDiff populated upon entering StepReview")
	}
	m.ReviewCursor = 1 // Save Config Only
	_, saveCmd := m.Update(keyType(tea.KeyEnter))
	savedMsg := saveCmd().(ConfigSavedMsg)
	if savedMsg.Err != nil {
		t.Fatalf("save failed: %v", savedMsg.Err)
	}
	info, err := os.Stat(state.ConfigFile)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("config.env missing or wrong perms: err=%v mode=%v", err, info.Mode().Perm())
	}
	intBytes, err := os.ReadFile(state.IntegrationsFile)
	if err != nil || !strings.Contains(string(intBytes), "BRIDGE_WHATSAPP=true") {
		t.Fatalf("integrations.env missing BRIDGE_WHATSAPP=true: %v %s", err, string(intBytes))
	}

	// Disabling all bridges when integrations.env already exists must overwrite with comment-only file.
	state.ConfigExists = true
	state.IntegrationsExists = true
	m.Values["BRIDGE_WHATSAPP"] = "false"
	m.Values["BRIDGE_TWITTER"] = "false"
	m.Values["BRIDGE_ENCRYPTION"] = "off"
	m.Values["BRIDGE_TWITTER_ENCRYPTION"] = ""
	_, saveCmd2 := m.Update(keyType(tea.KeyEnter))
	savedMsg2 := saveCmd2().(ConfigSavedMsg)
	if savedMsg2.Err != nil {
		t.Fatalf("second save failed: %v", savedMsg2.Err)
	}
	intBytes2, _ := os.ReadFile(state.IntegrationsFile)
	if strings.Contains(string(intBytes2), "BRIDGE_WHATSAPP=true") {
		t.Fatalf("expected BRIDGE_WHATSAPP=true removed after disabling all bridges, got:\n%s", string(intBytes2))
	}
}

func TestRedactedKeyPreservedOnEmptyEdit(t *testing.T) {
	state := &cli.ConfigState{
		ConfigExists: true,
		RedactedKeys: []string{"OIDC_ISSUER"},
		ConfigValues: map[string]string{"OIDC_ISSUER": cli.RedactedSentinel},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1}, state, ui.NewTheme())
	m.applyEditedValue("OIDC_ISSUER", "")
	if m.Values["OIDC_ISSUER"] != cli.RedactedSentinel || !m.Redacted["OIDC_ISSUER"] {
		t.Fatalf("empty edit must keep redacted sentinel, got val=%q redacted=%v", m.Values["OIDC_ISSUER"], m.Redacted["OIDC_ISSUER"])
	}
}

func TestNineStepWizardClientsCollisionAndWorkers(t *testing.T) {
	dir := t.TempDir()
	state := &cli.ConfigState{
		ConfigFile:         filepath.Join(dir, "config.env"),
		IntegrationsFile:   filepath.Join(dir, "integrations.env"),
		ConfigExists:       false,
		ConfigValues:       map[string]string{"MATRIX_SERVER_NAME": "mx-test.internal", "MATRIX_HOMESERVER_HOST": "matrix.mx-test.internal"},
		IntegrationsValues: map[string]string{},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1, Bridges: defaultBridges()}, state, ui.NewTheme())
	if StepCount != 9 {
		t.Fatalf("expected 9 wizard steps, got %d", StepCount)
	}

	// Step through all 9 steps via Tab without panic.
	for i := 0; i < int(StepCount); i++ {
		if m.Step != Step(i) {
			t.Fatalf("expected step %d, got %d", i, m.Step)
		}
		v := m.ViewMain(84)
		if v == "" {
			t.Fatalf("empty ViewMain on step %d", i)
		}
		if i < int(StepCount)-1 {
			m, _ = m.Update(keyType(tea.KeyTab))
		}
	}

	// Step 5: Web Clients Studio — enable Cinny & Hydrogen and verify collision detection.
	m.JumpToStep(StepClients)
	m.ClientCursor = 2 // Cinny
	m, _ = m.Update(keyRune(' '))
	if m.Values["ENABLE_CINNY"] != "true" || m.Values["CINNY_HOST"] != "cinny.mx-test.internal" {
		t.Fatalf("expected Cinny auto-enabled with cinny.mx-test.internal, got en=%q host=%q", m.Values["ENABLE_CINNY"], m.Values["CINNY_HOST"])
	}
	m.Values["ELEMENT_HOST"] = "cinny.mx-test.internal"
	colView := m.ViewMain(100)
	if !strings.Contains(colView, "SUBDOMAIN COLLISION") {
		t.Fatalf("expected collision warning in Web Clients Studio view:\n%s", colView)
	}

	// Save must refuse when subdomain collision exists.
	m.JumpToStep(StepReview)
	m.ReviewCursor = 1
	_, cmd := m.Update(keyType(tea.KeyEnter))
	saved := cmd().(ConfigSavedMsg)
	if saved.Err == nil || !strings.Contains(saved.Err.Error(), "collision") {
		t.Fatalf("expected save to fail on subdomain collision, got: %+v", saved)
	}

	// Resolve collision, configure Draupnir + Baibot + Synapse Topology/Workers, and save cleanly.
	m.Values["ELEMENT_HOST"] = "element.mx-test.internal"
	m.JumpToStep(StepEcosystem)
	m.Values["ENABLE_DRAUPNIR"] = "true"
	m.Values["ENABLE_AI_BOT"] = "true"
	m, _ = m.Update(keyRune('s'))          // switch to Scaling, Topology & Redis sub-section
	m, _ = m.Update(keyType(tea.KeyRight)) // SYNAPSE_TOPOLOGY -> lightweight
	m, _ = m.Update(keyType(tea.KeyRight)) // SYNAPSE_TOPOLOGY -> client (3 workers)
	wrkView := m.ViewMain(100)
	if !strings.Contains(wrkView, "Valkey") || !strings.Contains(wrkView, "3 worker(s)") {
		t.Fatalf("expected worker topology summary in Step 8:\n%s", wrkView)
	}

	m.JumpToStep(StepReview)
	m.ReviewCursor = 1
	_, cmd2 := m.Update(keyType(tea.KeyEnter))
	saved2 := cmd2().(ConfigSavedMsg)
	if saved2.Err != nil {
		t.Fatalf("expected clean save after resolving collision, got %v", saved2.Err)
	}
	cfgBytes, _ := os.ReadFile(state.ConfigFile)
	intBytes, _ := os.ReadFile(state.IntegrationsFile)
	if !strings.Contains(string(cfgBytes), "ENABLE_CINNY=true") || !strings.Contains(string(cfgBytes), "SYNAPSE_TOPOLOGY=client") {
		t.Fatalf("config.env missing client/topology settings:\n%s", string(cfgBytes))
	}
	if !strings.Contains(string(intBytes), "ENABLE_DRAUPNIR=true") || !strings.Contains(string(intBytes), "ENABLE_AI_BOT=true") {
		t.Fatalf("integrations.env missing ecosystem bot settings:\n%s", string(intBytes))
	}

	// Sanitize config-derived hostnames, ErrorMsg, and CachedDiff against OSC/ANSI escape payloads.
	m.Values["ELEMENT_HOST"] = "element.\x1b]0;PWNED\x07mx-test.internal"
	m.ErrorMsg = "bad \x1b]0;ERRPWN\x07err"
	m.CachedDiff = "+ HOST=\x1b]0;DIFFPWN\x07ok\n"
	m.JumpToStep(StepClients)
	if v := m.ViewMain(100); strings.Contains(v, "PWNED") || strings.Contains(v, "ERRPWN") {
		t.Fatalf("unsanitized escape leaked in StepClients:\n%s", v)
	}
	m.JumpToStep(StepReview)
	m.CachedDiff = "+ HOST=\x1b]0;DIFFPWN\x07ok\n"
	if v := m.ViewMain(100); strings.Contains(v, "DIFFPWN") {
		t.Fatalf("unsanitized escape leaked in CachedDiff:\n%s", v)
	}
}

func TestStep8ScalingProgressiveDisclosureRedisAndBots(t *testing.T) {
	dir := t.TempDir()
	state := &cli.ConfigState{
		ConfigFile:         filepath.Join(dir, "config.env"),
		IntegrationsFile:   filepath.Join(dir, "integrations.env"),
		ConfigExists:       false,
		ConfigValues:       map[string]string{"MATRIX_SERVER_NAME": "mx-test.internal", "MATRIX_HOMESERVER_HOST": "matrix.mx-test.internal"},
		IntegrationsValues: map[string]string{},
	}
	schema := &cli.SettingsSchema{
		Schema:  1,
		Bridges: defaultBridges(),
		Settings: []cli.SettingMeta{
			{Name: "REDIS_PASSWORD", File: "-", Kind: "secret", Use: "secret"},
			{Name: "FETCHERY_GUEST_TOKEN", File: "-", Kind: "secret", Use: "secret"},
		},
	}
	m := New(nil, schema, state, ui.NewTheme())
	m.JumpToStep(StepEcosystem)

	// 1. EcoSection 0: Music Bot requires ENABLE_CALLS=true; Fetchery Bot fields present.
	ecoFields := m.currentFields()
	foundFetchery, foundMusic := false, false
	for _, f := range ecoFields {
		if f.Key == "ENABLE_FETCHERY_BOT" {
			foundFetchery = true
		}
		if f.Key == "ENABLE_MUSIC_BOT" {
			foundMusic = true
			if !f.Disabled || !strings.Contains(f.DisableWhy, "requires Calls") {
				t.Fatalf("expected ENABLE_MUSIC_BOT disabled with Calls prerequisite, got disabled=%v why=%q", f.Disabled, f.DisableWhy)
			}
		}
	}
	if !foundFetchery || !foundMusic {
		t.Fatalf("missing Fetchery (%v) or Music (%v) bot in Step 8 EcoSection 0", foundFetchery, foundMusic)
	}
	ecoViewCompact := m.ViewMain(76)
	if !strings.Contains(ecoViewCompact, "requires Calls — Step 6") {
		t.Fatalf("expected Calls prerequisite banner in Step 8:\n%s", ecoViewCompact)
	}

	// Pressing '6' jumps directly to Step 6 Calls; enabling Calls unlocks Music Bot.
	m, _ = m.Update(keyRune('6'))
	if m.Step != StepCalls {
		t.Fatalf("expected '6' in Step 8 to jump to StepCalls, got %v", m.Step)
	}
	m.Values["ENABLE_CALLS"] = "true"
	m.JumpToStep(StepEcosystem)
	for _, f := range m.currentFields() {
		if f.Key == "ENABLE_MUSIC_BOT" && f.Disabled {
			t.Fatalf("expected ENABLE_MUSIC_BOT enabled once ENABLE_CALLS=true")
		}
	}
	m.Values["ENABLE_FETCHERY_BOT"] = "true"
	m.Values["FETCHERY_URL"] = "http://fetchery:8080"
	m.Values["ENABLE_MUSIC_BOT"] = "true"
	m.Values["MUSIC_BOT_CACHE_MAX_MB"] = "2048"

	// 2. EcoSection 1: Progressive disclosure — standard hides Redis Mode.
	m, _ = m.Update(keyRune('s'))
	if m.EcoSection != 1 {
		t.Fatalf("expected EcoSection=1")
	}
	stdFields := m.currentFields()
	for _, f := range stdFields {
		if f.Key == "REDIS_MODE" || f.Key == "REDIS_HOST" {
			t.Fatalf("standard monolith must hide Redis fields, found %q", f.Key)
		}
	}

	// Switching to 'balanced' reveals REDIS_MODE (auto) with ZERO external fields in Basic mode.
	m.applyPresetSelection("balanced")
	balFields := m.currentFields()
	hasRedisMode := false
	for _, f := range balFields {
		if f.Key == "REDIS_MODE" {
			hasRedisMode = true
		}
		if f.Key == "REDIS_HOST" || f.Key == "SYNAPSE_WORKERS" {
			t.Fatalf("balanced in basic managed mode must hide %q", f.Key)
		}
	}
	if !hasRedisMode {
		t.Fatalf("expected REDIS_MODE revealed for balanced preset")
	}
	if g := m.CurrentGuide(); !strings.Contains(g.Title, "Balanced") {
		t.Fatalf("expected contextual Balanced preset guide, got %+v", g)
	}

	// Switching REDIS_MODE to 'external' reveals external connection fields and [t] pre-apply hint.
	m.Values["REDIS_MODE"] = "external"
	m.Values["REDIS_HOST"] = "redis.mx-test.internal"
	extFields := m.currentFields()
	hasHost := false
	for _, f := range extFields {
		if f.Key == "REDIS_HOST" {
			hasHost = true
		}
	}
	if !hasHost {
		t.Fatalf("expected REDIS_HOST revealed when REDIS_MODE=external")
	}
	m, _ = m.Update(keyRune('t'))
	if !strings.Contains(m.RedisCheckOut, "eigenmatrix redis check") {
		t.Fatalf("expected pre-apply redis check hint before config saved, got %q", m.RedisCheckOut)
	}

	// 3. Hardware Card & Workload Profile ([w]) + Apply Recommendation ([A]).
	cpus := 8.0
	totRAM := int64(16 * 1024 * 1024 * 1024)
	avRAM := int64(10 * 1024 * 1024 * 1024)
	m, _ = m.Update(topologyRecommendMsg{
		Result: &cli.TopologyRecommendResult{
			OK: true,
			Hardware: cli.HardwareInfo{
				DetectedCPUs:      &cpus,
				TotalRAMBytes:     &totRAM,
				AvailableRAMBytes: &avRAM,
			},
			Recommendation: cli.TopologyRecommendation{
				PresetID:   "federation",
				PresetName: "Federation-Focused",
				Confidence: "high",
				Reasons:    []string{"Heavy federation workload"},
			},
		},
	})
	m, _ = m.Update(keyRune('w'))
	if !m.EcoWorkloadOpen || !m.IsEditingText() {
		t.Fatalf("expected Workload Profile open and capturing input")
	}
	wlView := m.ViewMain(110)
	if !strings.Contains(wlView, "Workload Profile") || !strings.Contains(wlView, "federation") {
		t.Fatalf("expected Workload Profile view:\n%s", wlView)
	}
	m, _ = m.Update(keyType(tea.KeyEsc))
	if m.EcoWorkloadOpen {
		t.Fatalf("expected Esc to close Workload Profile")
	}
	m, _ = m.Update(keyRune('A'))
	if m.Values["SYNAPSE_TOPOLOGY"] != "federation" {
		t.Fatalf("expected 'A' to apply recommended federation preset, got %q", m.Values["SYNAPSE_TOPOLOGY"])
	}

	// 4. Advanced mode ([a]) reveals per-role counts & tuning; editing a role switches to custom.
	m, _ = m.Update(keyRune('a'))
	if !m.EcoAdvanced {
		t.Fatalf("expected EcoAdvanced=true after 'a'")
	}
	m.Values["REDIS_MODE"] = "auto"
	advFields := m.currentFields()
	hasValkeyPersist, hasStreamMode := false, false
	for _, f := range advFields {
		if f.Key == "VALKEY_PERSISTENCE" {
			hasValkeyPersist = true
		}
		if f.Key == "SYNAPSE_STREAM_WRITERS_MODE" {
			hasStreamMode = true
		}
	}
	if !hasValkeyPersist || !hasStreamMode {
		t.Fatalf("expected advanced fields VALKEY_PERSISTENCE (%v) and SYNAPSE_STREAM_WRITERS_MODE (%v)", hasValkeyPersist, hasStreamMode)
	}

	// Render both compact (80x24 -> 76w) and wide (120x38 -> 116w) cleanly.
	for _, w := range []int{76, 116} {
		if out := m.ViewMain(w); out == "" || !strings.Contains(out, "federation") {
			t.Fatalf("unexpected render at width %d:\n%s", w, out)
		}
	}

	// 5. Save writes topology/Redis/bot settings and NEVER writes secret keys to env files.
	m.Values["REDIS_PASSWORD"] = "super-secret-must-not-be-written"
	m.Values["FETCHERY_GUEST_TOKEN"] = "guest-secret-must-not-be-written"
	m.JumpToStep(StepReview)
	m.ReviewCursor = 1
	_, saveCmd := m.Update(keyType(tea.KeyEnter))
	saved := saveCmd().(ConfigSavedMsg)
	if saved.Err != nil {
		t.Fatalf("save failed: %v", saved.Err)
	}
	cfgBytes, _ := os.ReadFile(state.ConfigFile)
	intBytes, _ := os.ReadFile(state.IntegrationsFile)
	if !strings.Contains(string(cfgBytes), "SYNAPSE_TOPOLOGY=federation") {
		t.Fatalf("config.env missing SYNAPSE_TOPOLOGY=federation:\n%s", string(cfgBytes))
	}
	if strings.Contains(string(cfgBytes), "super-secret") || strings.Contains(string(intBytes), "guest-secret") {
		t.Fatalf("secret leaked into .env files!")
	}
	if !strings.Contains(string(intBytes), "ENABLE_FETCHERY_BOT=true") || !strings.Contains(string(intBytes), "ENABLE_MUSIC_BOT=true") {
		t.Fatalf("integrations.env missing Fetchery/Music bot settings:\n%s", string(intBytes))
	}

	// Finding #7: Toggling ENABLE_CALLS off while ENABLE_MUSIC_BOT=true auto-disables ENABLE_MUSIC_BOT.
	m.JumpToStep(StepCalls)
	m.Cursor = 0 // ENABLE_CALLS
	m, _ = m.Update(keyRune(' '))
	if m.Values["ENABLE_CALLS"] != "false" || m.Values["ENABLE_MUSIC_BOT"] != "false" {
		t.Fatalf("expected disabling ENABLE_CALLS to auto-disable ENABLE_MUSIC_BOT, got calls=%q music=%q", m.Values["ENABLE_CALLS"], m.Values["ENABLE_MUSIC_BOT"])
	}
	if !strings.Contains(m.StatusMsg, "Disabled Matrix Music Bot") {
		t.Fatalf("expected clear StatusMsg when auto-disabling Music Bot, got %q", m.StatusMsg)
	}

	// Finding #3: Malicious ANSI/OSC payload in SYNAPSE_TOPOLOGY is sanitized in enum & summary rendering.
	m.JumpToStep(StepEcosystem)
	m.EcoSection = 1
	m.Values["SYNAPSE_TOPOLOGY"] = "custom:\x1b]0;TOPOPWN\x07evil"
	if v := m.ViewMain(100); strings.Contains(v, "TOPOPWN") {
		t.Fatalf("unsanitized OSC leaked in Step 8 Scaling view:\n%s", v)
	}
}

func TestStep8MASParityAndFetcheryPlaceholder(t *testing.T) {
	state := &cli.ConfigState{
		Schema:       1,
		ConfigExists: true,
		ConfigValues: map[string]string{
			"MATRIX_SERVER_NAME": "mx-test.internal",
			"AUTH":               "mas",
			"PASSWORDS":          "true",
			"ENABLE_CALLS":       "true",
		},
		IntegrationsValues: map[string]string{
			"ENABLE_FETCHERY_BOT": "true",
			"ENABLE_MUSIC_BOT":    "true",
		},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1}, state, ui.NewTheme())
	m.JumpToStep(StepEcosystem)
	m.EcoSection = 0

	fields := m.currentFields()
	byKey := map[string]fieldSpec{}
	for _, f := range fields {
		byKey[f.Key] = f
	}
	if byKey["FETCHERY_URL"].Placeholder != "http://fetchery:8000" {
		t.Fatalf("expected FETCHERY_URL placeholder http://fetchery:8000, got %q", byKey["FETCHERY_URL"].Placeholder)
	}
	if !byKey["ENABLE_DRAUPNIR"].Disabled || !strings.Contains(byKey["ENABLE_DRAUPNIR"].DisableWhy, "AUTH=mas") {
		t.Fatalf("expected ENABLE_DRAUPNIR disabled under AUTH=mas: %+v", byKey["ENABLE_DRAUPNIR"])
	}
	if !byKey["ENABLE_AI_BOT"].Disabled || !strings.Contains(byKey["ENABLE_AI_BOT"].DisableWhy, "AUTH=mas") {
		t.Fatalf("expected ENABLE_AI_BOT disabled under AUTH=mas: %+v", byKey["ENABLE_AI_BOT"])
	}
	if _, ok := byKey["_ACTION_FETCHERY_TOKEN"]; !ok {
		t.Fatalf("expected FETCHERY_BOT_ACCESS_TOKEN TTY action under AUTH=mas")
	}
	if _, ok := byKey["_ACTION_MUSIC_TOKEN"]; !ok {
		t.Fatalf("expected MUSIC_BOT_ACCESS_TOKEN TTY action under AUTH=mas")
	}

	// Under AUTH=synapse + PASSWORDS=false, Baibot is disabled with PASSWORDS=true reason and MAS token actions are hidden.
	m.Values["AUTH"] = "synapse"
	m.Values["PASSWORDS"] = "false"
	fields2 := m.currentFields()
	byKey2 := map[string]fieldSpec{}
	for _, f := range fields2 {
		byKey2[f.Key] = f
	}
	if byKey2["ENABLE_DRAUPNIR"].Disabled {
		t.Fatalf("expected ENABLE_DRAUPNIR enabled under AUTH=synapse")
	}
	if !byKey2["ENABLE_AI_BOT"].Disabled || !strings.Contains(byKey2["ENABLE_AI_BOT"].DisableWhy, "PASSWORDS=true") {
		t.Fatalf("expected ENABLE_AI_BOT disabled when PASSWORDS=false: %+v", byKey2["ENABLE_AI_BOT"])
	}
	if _, ok := byKey2["_ACTION_FETCHERY_TOKEN"]; ok {
		t.Fatalf("MAS token action must not appear when AUTH=synapse")
	}

	// Regression: switching _AUTH_MODE to mas auto-disables Draupnir, Baibot, and Postmoogle Email.
	m.Values["AUTH"] = "synapse"
	m.Values["PASSWORDS"] = "true"
	m.Values["ENABLE_DRAUPNIR"] = "true"
	m.Values["ENABLE_AI_BOT"] = "true"
	m.Values["BRIDGE_EMAIL"] = "true"
	m.setEnumValue("_AUTH_MODE", "mas")
	if m.Values["ENABLE_DRAUPNIR"] != "false" || m.Values["ENABLE_AI_BOT"] != "false" || m.Values["BRIDGE_EMAIL"] != "false" {
		t.Fatalf("expected switching to AUTH=mas to auto-disable Draupnir/Baibot/Email, got draupnir=%q ai=%q email=%q",
			m.Values["ENABLE_DRAUPNIR"], m.Values["ENABLE_AI_BOT"], m.Values["BRIDGE_EMAIL"])
	}
	if !strings.Contains(m.StatusMsg, "AUTH=mas") {
		t.Fatalf("expected clear StatusMsg on AUTH=mas auto-disable, got %q", m.StatusMsg)
	}

	// Regression: toggling PASSWORDS=false auto-disables Baibot.
	m.Values["AUTH"] = "synapse"
	m.Values["ENABLE_AI_BOT"] = "true"
	m.Values["PASSWORDS"] = "false"
	m.onBoolToggled("PASSWORDS")
	if m.Values["ENABLE_AI_BOT"] != "false" || !strings.Contains(m.StatusMsg, "PASSWORDS") {
		t.Fatalf("expected PASSWORDS=false to auto-disable Baibot, got ai=%q note=%q", m.Values["ENABLE_AI_BOT"], m.StatusMsg)
	}

	// Regression: toggling ENABLE_MAUBOT=false auto-disables Forgejo Bot.
	m.Values["ENABLE_MAUBOT"] = "false"
	m.Values["ENABLE_FORGEJO_BOT"] = "true"
	m.onBoolToggled("ENABLE_MAUBOT")
	if m.Values["ENABLE_FORGEJO_BOT"] != "false" || !strings.Contains(m.StatusMsg, "ENABLE_MAUBOT") {
		t.Fatalf("expected ENABLE_MAUBOT=false to auto-disable Forgejo Bot, got forgejo=%q note=%q", m.Values["ENABLE_FORGEJO_BOT"], m.StatusMsg)
	}
}

func TestStepCallsAndFieldListFitWithinWidth(t *testing.T) {
	state := &cli.ConfigState{
		ConfigFile:       filepath.Join(t.TempDir(), "config.env"),
		IntegrationsFile: filepath.Join(t.TempDir(), "integrations.env"),
		ConfigValues: map[string]string{
			"MATRIX_SERVER_NAME":     "example.com",
			"MATRIX_HOMESERVER_HOST": "matrix.example.com",
			"PROXY_NETWORK":          "matrix-proxy",
			"PROXY_CONTAINER":        "Nginx-Proxy-Manager-Official",
			"PROXY_TLS":              "true",
			"ENABLE_WELLKNOWN":       "true",
			"ENABLE_CALLS":           "true",
			"ENABLE_COTURN":          "true",
			"COTURN_HOST":            "turn.example.com",
			"ENABLE_ELEMENT":         "true",
			"ELEMENT_HOST":           "element.example.com",
		},
		IntegrationsValues: map[string]string{
			"ENABLE_WEBHOOKS": "true",
			"WEBHOOKS_HOST":   "hooks.example.com",
			"BRIDGE_WHATSAPP": "true",
			"BRIDGE_SIGNAL":   "true",
			"BRIDGE_DISCORD":  "true",
		},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1, Bridges: defaultBridges()}, state, ui.NewTheme())
	m.ProxyMode = ProxyDockerNetwork

	for s := Step(0); s < StepCount; s++ {
		m.JumpToStep(s)
		if s == StepCalls {
			m.Cursor = 7 // Hookshot: Native GitLab (shows disabled GitHub/GitLab/Jira fields)
		}
		for _, w := range []int{70, 76, 80, 100} {
			out := m.ViewMain(w)
			for idx, line := range strings.Split(out, "\n") {
				if lw := lipgloss.Width(line); lw > w {
					t.Errorf("step %d width %d line %d overflowed (%d > %d): %q", s, w, idx, lw, w, line)
				}
			}
		}
	}
}

func TestProxyModeCyclePreservesDockerNetworkSettings(t *testing.T) {
	state := &cli.ConfigState{
		ConfigFile:       filepath.Join(t.TempDir(), "config.env"),
		IntegrationsFile: filepath.Join(t.TempDir(), "integrations.env"),
		ConfigExists:     true,
		ConfigValues: map[string]string{
			"MATRIX_SERVER_NAME":     "example.com",
			"MATRIX_HOMESERVER_HOST": "matrix.example.com",
			"PROXY_NETWORK":          "matrix-proxy",
			"PROXY_CONTAINER":        "Nginx-Proxy-Manager-Official",
			"PROXY_TLS":              "true",
		},
		IntegrationsValues: map[string]string{},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1, Bridges: defaultBridges()}, state, ui.NewTheme())
	if m.ProxyMode != ProxyDockerNetwork {
		t.Fatalf("expected initial ProxyDockerNetwork, got %v", m.ProxyMode)
	}
	m.JumpToStep(StepProxy)

	// Verify PROXY_TLS is exposed in docker-network mode.
	foundTLS := false
	for _, f := range m.currentFields() {
		if f.Key == "PROXY_TLS" {
			foundTLS = true
		}
	}
	if !foundTLS {
		t.Fatalf("expected PROXY_TLS field visible in ProxyDockerNetwork mode")
	}

	// Cycle: docker-network -> remote-tls -> bundled -> localhost -> docker-network
	m, _ = m.Update(keyType(tea.KeyRight)) // -> remote-tls
	if m.ProxyMode != ProxyRemoteTLS {
		t.Fatalf("expected ProxyRemoteTLS, got %v", m.ProxyMode)
	}
	m, _ = m.Update(keyType(tea.KeyRight)) // -> bundled
	if m.ProxyMode != ProxyBundled || m.Values["PROXY_MODE"] != "bundled" {
		t.Fatalf("expected ProxyBundled with PROXY_MODE=bundled, got %v / %q", m.ProxyMode, m.Values["PROXY_MODE"])
	}
	m, _ = m.Update(keyType(tea.KeyRight)) // -> localhost
	if m.ProxyMode != ProxyLocalhost {
		t.Fatalf("expected ProxyLocalhost, got %v", m.ProxyMode)
	}
	m, _ = m.Update(keyType(tea.KeyRight)) // -> docker-network
	if m.ProxyMode != ProxyDockerNetwork {
		t.Fatalf("expected ProxyDockerNetwork, got %v", m.ProxyMode)
	}
	if m.Values["PROXY_NETWORK"] != "matrix-proxy" {
		t.Fatalf("expected PROXY_NETWORK restored to matrix-proxy, got %q", m.Values["PROXY_NETWORK"])
	}
	if m.Values["PROXY_CONTAINER"] != "Nginx-Proxy-Manager-Official" {
		t.Fatalf("expected PROXY_CONTAINER restored to Nginx-Proxy-Manager-Official, got %q", m.Values["PROXY_CONTAINER"])
	}
	if m.Values["PROXY_TLS"] != "true" {
		t.Fatalf("expected PROXY_TLS restored to true, got %q", m.Values["PROXY_TLS"])
	}
}

func TestStandardSetupFlowPerEngineAutoConfigAndRecipeModal(t *testing.T) {
	state := &cli.ConfigState{
		ConfigFile:         filepath.Join(t.TempDir(), "config.env"),
		IntegrationsFile:   filepath.Join(t.TempDir(), "integrations.env"),
		ConfigExists:       false,
		IsUnraid:           true,
		DetectedRunUID:     99,
		DetectedRunGID:     100,
		ConfigValues:       map[string]string{},
		IntegrationsValues: map[string]string{},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1, Bridges: defaultBridges()}, state, ui.NewTheme())
	m.StartFreshChooser()
	if m.Experience != SetupChoose {
		t.Fatalf("expected SetupChoose on fresh install")
	}
	vChoose := m.ViewMain(90)
	if !strings.Contains(vChoose, "Standard Setup") || !strings.Contains(vChoose, "Advanced Setup") {
		t.Fatalf("expected mode chooser text in:\n%s", vChoose)
	}

	// Choose Standard Setup ([1]).
	var cmd tea.Cmd
	m, cmd = m.Update(keyRune('1'))
	if m.Experience != SetupStandard || m.StdStep != StdDomain {
		t.Fatalf("expected SetupStandard/StdDomain, got %v/%v", m.Experience, m.StdStep)
	}
	if cmd != nil {
		m, _ = m.Update(cmd())
	}
	// Step 1: set domain -> auto-fills hosts.
	m, _ = m.Update(keyType(tea.KeyEnter))
	for _, r := range "homelab.example" {
		m, _ = m.Update(keyRune(r))
	}
	m, _ = m.Update(keyType(tea.KeyEnter))
	if m.Values["MATRIX_HOMESERVER_HOST"] != "matrix.homelab.example" {
		t.Fatalf("expected auto-filled homeserver host, got %q", m.Values["MATRIX_HOMESERVER_HOST"])
	}

	// Step 2: Proxy -> open [r] Proxy Recipe modal and cycle tools.
	m, _ = m.Update(keyType(tea.KeyTab))
	if m.StdStep != StdProxy {
		t.Fatalf("expected StdProxy")
	}
	m, _ = m.Update(keyRune('r'))
	if !m.ShowRecipeModal || !strings.Contains(m.ViewMain(90), "matrix.homelab.example") {
		t.Fatalf("expected populated Proxy Recipe modal")
	}
	m, _ = m.Update(keyRune('2')) // Caddy
	if m.RecipeTool != "caddy" || !strings.Contains(m.RecipeContent, "reverse_proxy") {
		t.Fatalf("expected caddy recipe, got %s", m.RecipeTool)
	}
	m, _ = m.Update(keyType(tea.KeyEsc))
	if m.ShowRecipeModal {
		t.Fatalf("expected recipe modal closed")
	}

	// Step 3 -> Step 4 Review: cycle [e] through Auto -> Synapse -> Tuwunel -> Continuwuity.
	m, _ = m.Update(keyType(tea.KeyTab)) // StdWorkload
	m, cmd = m.Update(keyType(tea.KeyTab)) // StdReview
	if cmd != nil {
		m, _ = m.Update(cmd())
	}
	if m.Values["HOMESERVER"] != "tuwunel" {
		t.Fatalf("expected auto personal recommendation tuwunel, got %q", m.Values["HOMESERVER"])
	}
	m, cmd = m.Update(keyRune('e')) // -> synapse (with full auto-config!)
	if cmd != nil {
		m, _ = m.Update(cmd())
	}
	if m.Values["HOMESERVER"] != "synapse" || m.StackRec == nil || m.StackRec.RecommendedHomeserver != "synapse" {
		t.Fatalf("expected explicit synapse auto-config, got %q", m.Values["HOMESERVER"])
	}
	// [a] hands off seamlessly to Advanced Setup preserving all Standard values!
	m, _ = m.Update(keyRune('a'))
	if m.Experience != SetupAdvanced || m.Values["MATRIX_SERVER_NAME"] != "homelab.example" {
		t.Fatalf("expected Advanced handoff preserving domain, got exp=%v domain=%q", m.Experience, m.Values["MATRIX_SERVER_NAME"])
	}
}

func TestRustHomeserverGatingAndEngineLock(t *testing.T) {
	state := &cli.ConfigState{
		ConfigFile:        filepath.Join(t.TempDir(), "config.env"),
		IntegrationsFile:  filepath.Join(t.TempDir(), "integrations.env"),
		ConfigExists:      true,
		Homeserver:        "tuwunel",
		HomeserverLocked:  true,
		HomeserverStamped: "tuwunel",
		ConfigValues:      map[string]string{"HOMESERVER": "tuwunel", "MATRIX_SERVER_NAME": "mx.example"},
	}
	m := New(nil, &cli.SettingsSchema{Schema: 1, Bridges: defaultBridges()}, state, ui.NewTheme())
	// Step 1: HOMESERVER field must be locked/disabled.
	foundLocked := false
	for _, f := range m.currentFields() {
		if f.Key == "HOMESERVER" && f.Disabled {
			foundLocked = true
		}
	}
	if !foundLocked {
		t.Fatalf("expected HOMESERVER field disabled when HomeserverLocked=true")
	}
	// Step 4: _AUTH_MODE must be disabled for Rust engines (MAS requires Synapse).
	m.JumpToStep(StepAuth)
	authFields := m.currentFields()
	if len(authFields) == 0 || !authFields[0].Disabled || !strings.Contains(authFields[0].DisableWhy, "HOMESERVER=synapse") {
		t.Fatalf("expected MAS/auth mode disabled on tuwunel, got %+v", authFields[0])
	}
	// Step 8: pressing 's' stays on section 0 with single-process Rust note.
	m.JumpToStep(StepEcosystem)
	m, _ = m.Update(keyRune('s'))
	if m.EcoSection != 0 {
		t.Fatalf("expected Rust engine to keep EcoSection=0")
	}
	if !strings.Contains(m.ViewMain(90), "Single-process Rust engine") {
		t.Fatalf("expected Rust engine scaling note in Step 8")
	}
}
