package control

import (
	"fmt"
	"strings"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/guides"
	"eigenmatrix/tui/internal/ui"
)

// serviceDescriptor is a uniform, 100% schema-driven contract built dynamically
// from cli.ServiceMeta or cli.BridgeMeta in 'eigenmatrix settings --json'.
type serviceDescriptor struct {
	Name                string
	Label               string
	Kind                string // bridge | service
	Category            string
	ComposeService      string
	EnabledSetting      string
	HostSetting         string
	DefaultHostPrefix   string
	RequiredSettings    []string
	ConditionalRequired []cli.ConditionalReq
	RequiresSettings    []string
	UnsupportedAuth     []string
	RequiresPasswords   bool
	ExtraSettings       []string
	UserSecrets         []string
	MasRequiredSecrets  []string
	GuideKey            string
	Description         string

	// Bridge capability flags derived directly from BridgeMeta.
	IsBridge          bool
	BridgeUpper       string
	BridgeEncryption  string
	BridgeUsersAdmins bool
	BridgeHistory     bool
	BridgeRelay       bool
}

type svcFieldKind int

const (
	svcFieldBool svcFieldKind = iota
	svcFieldEnum
	svcFieldText
	svcFieldSecret
)

type svcModalField struct {
	Key         string
	Label       string
	Kind        svcFieldKind
	Options     []string
	Placeholder string
	Default     string
	Description string
	IsEnable    bool
	StaticReq   bool
	MasSecret   bool
}

type serviceConfigModal struct {
	Desc      serviceDescriptor
	Fields    []svcModalField
	Draft     map[string]string
	Orig      map[string]string
	Cursor    int
	Editing   bool
	EditInput textinput.Model
	Info      string
	Err       string
}

func serviceDescriptorFromService(s cli.ServiceMeta) serviceDescriptor {
	return serviceDescriptor{
		Name:                s.Name,
		Label:               s.Label,
		Kind:                "service",
		Category:            s.Category,
		ComposeService:      s.ComposeService,
		EnabledSetting:      s.EnabledSetting,
		HostSetting:         s.HostSetting,
		DefaultHostPrefix:   s.DefaultHostPrefix,
		RequiredSettings:    append([]string(nil), s.RequiredSettings...),
		ConditionalRequired: append([]cli.ConditionalReq(nil), s.ConditionalRequired...),
		RequiresSettings:    append([]string(nil), s.RequiresSettings...),
		UnsupportedAuth:     append([]string(nil), s.UnsupportedAuth...),
		RequiresPasswords:   s.RequiresPasswords,
		ExtraSettings:       append([]string(nil), s.ExtraSettings...),
		UserSecrets:         append([]string(nil), s.UserSecrets...),
		MasRequiredSecrets:  append([]string(nil), s.MasRequiredSecrets...),
		GuideKey:            s.GuideKey,
		Description:         s.Description,
	}
}

func serviceDescriptorFromBridge(b cli.BridgeMeta) serviceDescriptor {
	upper := strings.ToUpper(strings.ReplaceAll(b.Name, "-", "_"))
	enKey := b.EnabledSetting
	if enKey == "" {
		enKey = "BRIDGE_" + upper
	}
	composeSvc := b.ComposeService
	if composeSvc == "" {
		composeSvc = "bridge-" + b.Name
	}
	return serviceDescriptor{
		Name:              b.Name,
		Label:             b.Label,
		Kind:              "bridge",
		Category:          "bridge",
		ComposeService:    composeSvc,
		EnabledSetting:    enKey,
		RequiredSettings:  append([]string(nil), b.RequiredSettings...),
		UnsupportedAuth:   append([]string(nil), b.UnsupportedAuth...),
		ExtraSettings:     append([]string(nil), b.ExtraSettings...),
		UserSecrets:       append([]string(nil), b.UserSecrets...),
		GuideKey:          "bridge:" + b.Name,
		Description:       b.Notes,
		IsBridge:          true,
		BridgeUpper:       upper,
		BridgeEncryption:  b.Encryption,
		BridgeUsersAdmins: b.UsersAdmins,
		BridgeHistory:     b.History,
		BridgeRelay:       b.Relay,
	}
}

func (m Model) findServiceDescriptorByEnableKey(key string) (serviceDescriptor, bool) {
	if m.schema == nil || key == "" {
		return serviceDescriptor{}, false
	}
	for _, s := range m.schema.Services {
		if s.EnabledSetting == key {
			return serviceDescriptorFromService(s), true
		}
	}
	for _, b := range m.schema.Bridges {
		d := serviceDescriptorFromBridge(b)
		if d.EnabledSetting == key {
			return d, true
		}
	}
	return serviceDescriptor{}, false
}

func (m Model) settingMetaByName(name string) (cli.SettingMeta, bool) {
	if m.schema == nil {
		return cli.SettingMeta{}, false
	}
	for _, s := range m.schema.Settings {
		if s.Name == name {
			return s, true
		}
	}
	// Resolve per-bridge settings (e.g. BRIDGE_SIGNAL_HISTORY) via the
	// BRIDGE_<NAME> / BRIDGE_<NAME>_<SUFFIX> schema templates.
	if strings.HasPrefix(name, "BRIDGE_") {
		for _, b := range m.schema.Bridges {
			upper := strings.ToUpper(b.Name)
			if upper == "" {
				continue
			}
			var tmpl string
			if name == "BRIDGE_"+upper {
				tmpl = "BRIDGE_<NAME>"
			} else if strings.HasPrefix(name, "BRIDGE_"+upper+"_") {
				tmpl = "BRIDGE_<NAME>_" + strings.TrimPrefix(name, "BRIDGE_"+upper+"_")
			}
			if tmpl != "" {
				for _, s := range m.schema.Settings {
					if s.Name == tmpl {
						return s, true
					}
				}
				break
			}
		}
	}
	return cli.SettingMeta{}, false
}

func (m Model) settingDefault(name string) string {
	if meta, ok := m.settingMetaByName(name); ok && meta.Default != "" && meta.Default != "-" {
		return meta.Default
	}
	return ""
}

func (m Model) effectiveSettingValue(name string) string {
	if v := strings.TrimSpace(m.rawSettingValue(name)); v != "" {
		return v
	}
	return m.settingDefault(name)
}

func isSecretMeta(meta cli.SettingMeta, found bool) bool {
	return found && (meta.Use == "secret" || meta.Kind == "secret" || meta.File == "-")
}

// checkServicePreconditions evaluates schema-declared preconditions
// (unsupported_auth, requires_passwords, requires_settings) against live state.
func (m Model) checkServicePreconditions(desc serviceDescriptor) string {
	auth := m.effectiveSettingValue("AUTH")
	if auth == "" {
		auth = "synapse"
	}
	for _, ua := range desc.UnsupportedAuth {
		if strings.EqualFold(auth, ua) {
			return fmt.Sprintf("%s is not supported with AUTH=%s", desc.Label, auth)
		}
	}
	if desc.RequiresPasswords {
		pw := m.effectiveSettingValue("PASSWORDS")
		if strings.EqualFold(pw, "false") {
			return fmt.Sprintf("%s requires PASSWORDS=true (currently false)", desc.Label)
		}
	}
	for _, reqKey := range desc.RequiresSettings {
		if m.rawSettingValue(reqKey) != "true" {
			return fmt.Sprintf("%s requires %s=true", desc.Label, reqKey)
		}
	}
	return ""
}

// shortPreconditionHint returns a compact hint suitable for the Tab 3 table detail column.
func (m Model) shortPreconditionHint(desc serviceDescriptor) string {
	auth := m.effectiveSettingValue("AUTH")
	if auth == "" {
		auth = "synapse"
	}
	for _, ua := range desc.UnsupportedAuth {
		if strings.EqualFold(auth, ua) {
			return "not supported with AUTH=" + auth
		}
	}
	if desc.RequiresPasswords && strings.EqualFold(m.effectiveSettingValue("PASSWORDS"), "false") {
		return "requires PASSWORDS=true"
	}
	for _, reqKey := range desc.RequiresSettings {
		if m.rawSettingValue(reqKey) != "true" {
			return "requires " + reqKey + "=true"
		}
	}
	return ""
}

func (m Model) serverNameHost() string {
	sn := strings.TrimSpace(m.rawSettingValue("MATRIX_SERVER_NAME"))
	if sn == "" {
		return ""
	}
	return strings.SplitN(sn, ":", 2)[0]
}

// draftEffectiveValue returns the effective value of key given an optional draft map,
// respecting explicitly cleared draft entries (falling back to schema default rather
// than leaking the previous saved value).
func (m Model) draftEffectiveValue(key string, draft map[string]string) string {
	var v string
	if draft != nil {
		if dv, ok := draft[key]; ok {
			v = strings.TrimSpace(dv)
		} else {
			v = strings.TrimSpace(m.rawSettingValue(key))
		}
	} else {
		v = strings.TrimSpace(m.rawSettingValue(key))
	}
	if v != "" {
		return v
	}
	return m.settingDefault(key)
}

// missingRequiredFields evaluates schema-declared required_settings and active
// conditional_required rules against draft (falling back to current state and schema defaults).
func (m Model) missingRequiredFields(desc serviceDescriptor, draft map[string]string) []string {
	seen := map[string]bool{}
	var missing []string
	addMissing := func(k string) {
		if k == "" || seen[k] {
			return
		}
		if m.draftEffectiveValue(k, draft) == "" {
			seen[k] = true
			missing = append(missing, k)
		}
	}

	for _, k := range desc.RequiredSettings {
		addMissing(k)
	}
	for _, cr := range desc.ConditionalRequired {
		cur := m.draftEffectiveValue(cr.WhenKey, draft)
		for _, wv := range cr.WhenValues {
			if cur == wv {
				addMissing(cr.Setting)
				break
			}
		}
	}
	return missing
}

func (m Model) isFieldRequiredInDraft(desc serviceDescriptor, draft map[string]string, key string) bool {
	for _, k := range desc.RequiredSettings {
		if k == key {
			return true
		}
	}
	for _, cr := range desc.ConditionalRequired {
		if cr.Setting != key {
			continue
		}
		cur := m.draftEffectiveValue(cr.WhenKey, draft)
		for _, wv := range cr.WhenValues {
			if cur == wv {
				return true
			}
		}
	}
	return false
}

func inferFieldWidget(meta cli.SettingMeta) (svcFieldKind, []string) {
	if meta.Kind == "bool" {
		return svcFieldBool, []string{"false", "true"}
	}
	if strings.Contains(meta.Kind, "|") {
		raw := strings.Split(meta.Kind, "|")
		var opts []string
		if meta.Default == "" || meta.Default == "-" {
			opts = append(opts, "")
		}
		for _, p := range raw {
			p = strings.TrimSpace(p)
			if p != "" {
				opts = append(opts, p)
			}
		}
		if len(opts) > 0 {
			return svcFieldEnum, opts
		}
	}
	return svcFieldText, nil
}

func (m Model) openServiceModal(desc serviceDescriptor, forceEnable bool, info string) (Model, tea.Cmd) {
	seen := map[string]bool{}
	var fields []svcModalField
	draft := map[string]string{}
	orig := map[string]string{}
	sn := m.serverNameHost()

	addSettingField := func(key string, isEnable, staticReq bool) {
		if key == "" || seen[key] {
			return
		}
		meta, found := m.settingMetaByName(key)
		if !isEnable && isSecretMeta(meta, found) {
			return
		}
		seen[key] = true

		kind, opts := inferFieldWidget(meta)
		if isEnable {
			kind = svcFieldBool
			opts = []string{"false", "true"}
		}
		placeholder := ""
		if desc.HostSetting != "" && key == desc.HostSetting && desc.DefaultHostPrefix != "" {
			if sn != "" {
				placeholder = desc.DefaultHostPrefix + "." + sn
			} else {
				placeholder = desc.DefaultHostPrefix + ".example.com"
			}
		} else if meta.Default != "" && meta.Default != "-" {
			placeholder = meta.Default
		}

		cur := m.rawSettingValue(key)
		if cur == cli.RedactedSentinel {
			cur = ""
		}
		if kind == svcFieldBool && cur == "" {
			if meta.Default == "true" {
				cur = "true"
			} else {
				cur = "false"
			}
		}
		orig[key] = cur
		draft[key] = cur

		fields = append(fields, svcModalField{
			Key:         key,
			Label:       key,
			Kind:        kind,
			Options:     opts,
			Placeholder: placeholder,
			Default:     meta.Default,
			Description: meta.Description,
			IsEnable:    isEnable,
			StaticReq:   staticReq,
		})
	}

	// 1. Enable toggle
	addSettingField(desc.EnabledSetting, true, false)

	// 2. Static required settings
	for _, k := range desc.RequiredSettings {
		addSettingField(k, false, true)
	}

	// 3. Conditional required triggers & target settings
	for _, cr := range desc.ConditionalRequired {
		addSettingField(cr.WhenKey, false, false)
		addSettingField(cr.Setting, false, false)
	}

	// 4. Remaining non-secret extra settings (plus standard bridge capability knobs)
	for _, k := range desc.ExtraSettings {
		addSettingField(k, false, false)
	}
	if desc.IsBridge && desc.BridgeUpper != "" {
		prefix := "BRIDGE_" + desc.BridgeUpper + "_"
		if desc.BridgeUsersAdmins {
			addSettingField(prefix+"USERS", false, false)
			addSettingField(prefix+"ADMINS", false, false)
		}
		if desc.BridgeHistory {
			addSettingField(prefix+"HISTORY", false, false)
		}
		if desc.BridgeEncryption != "" && desc.BridgeEncryption != "unsupported" && desc.BridgeEncryption != "native" {
			addSettingField(prefix+"ENCRYPTION", false, false)
		}
		if desc.BridgeRelay {
			addSettingField(prefix+"RELAY", false, false)
		}
	}

	// 5. Operator-supplied secret TTY actions + MAS-required secrets when AUTH=mas
	addSecretField := func(key string, masReq bool) {
		if key == "" || seen[key] {
			return
		}
		seen[key] = true
		meta, _ := m.settingMetaByName(key)
		fields = append(fields, svcModalField{
			Key:         key,
			Label:       key,
			Kind:        svcFieldSecret,
			Description: meta.Description,
			MasSecret:   masReq,
		})
	}
	for _, sec := range desc.UserSecrets {
		addSecretField(sec, false)
	}
	if strings.EqualFold(m.effectiveSettingValue("AUTH"), "mas") {
		for _, sec := range desc.MasRequiredSecrets {
			addSecretField(sec, true)
		}
	}

	if forceEnable {
		draft[desc.EnabledSetting] = "true"
	}
	// Pre-fill default host (<prefix>.<MATRIX_SERVER_NAME>) when enabling and host is unset.
	if draft[desc.EnabledSetting] == "true" && desc.HostSetting != "" && desc.DefaultHostPrefix != "" && sn != "" {
		if strings.TrimSpace(draft[desc.HostSetting]) == "" {
			draft[desc.HostSetting] = desc.DefaultHostPrefix + "." + sn
		}
	}

	cursor := 0
	if forceEnable {
		missing := m.missingRequiredFields(desc, draft)
		if len(missing) == 0 {
			missing = m.missingRequiredFields(desc, nil)
		}
		if len(missing) > 0 {
			for i, f := range fields {
				if f.Key == missing[0] {
					cursor = i
					break
				}
			}
		}
	}

	ei := textinput.New()
	ei.CharLimit = 256
	ei.Width = 42

	m.SvcModal = &serviceConfigModal{
		Desc:      desc,
		Fields:    fields,
		Draft:     draft,
		Orig:      orig,
		Cursor:    cursor,
		EditInput: ei,
		Info:      info,
	}
	return m, nil
}

func (m Model) updateServiceModal(msg tea.KeyMsg) (Model, tea.Cmd) {
	modal := m.SvcModal
	if modal == nil {
		return m, nil
	}
	k := msg.String()

	if modal.Editing {
		switch k {
		case "esc":
			modal.Editing = false
			modal.EditInput.Blur()
			return m, nil
		case "enter":
			if modal.Cursor >= 0 && modal.Cursor < len(modal.Fields) {
				f := modal.Fields[modal.Cursor]
				val := strings.TrimSpace(modal.EditInput.Value())
				if strings.Contains(val, cli.RedactedSentinel) {
					modal.Err = "Value cannot contain literal " + cli.RedactedSentinel
					return m, nil
				}
				modal.Draft[f.Key] = val
				modal.Err = ""
			}
			modal.Editing = false
			modal.EditInput.Blur()
			return m, nil
		}
		var cmd tea.Cmd
		modal.EditInput, cmd = modal.EditInput.Update(msg)
		modal.Err = ""
		return m, cmd
	}

	switch k {
	case "esc":
		m.SvcModal = nil
		return m, nil
	case "up", "k":
		if modal.Cursor > 0 {
			modal.Cursor--
		}
		return m, nil
	case "down", "j":
		if modal.Cursor < len(modal.Fields)-1 {
			modal.Cursor++
		}
		return m, nil
	case "left", "h":
		if modal.Cursor >= 0 && modal.Cursor < len(modal.Fields) {
			m.cycleServiceModalField(modal, modal.Fields[modal.Cursor], -1)
		}
		return m, nil
	case "right", "l":
		if modal.Cursor >= 0 && modal.Cursor < len(modal.Fields) {
			m.cycleServiceModalField(modal, modal.Fields[modal.Cursor], +1)
		}
		return m, nil
	case "enter", " ":
		if modal.Cursor < 0 || modal.Cursor >= len(modal.Fields) {
			return m, nil
		}
		f := modal.Fields[modal.Cursor]
		switch f.Kind {
		case svcFieldBool, svcFieldEnum:
			m.cycleServiceModalField(modal, f, +1)
			return m, nil
		case svcFieldText:
			modal.Editing = true
			modal.Err = ""
			modal.EditInput.Placeholder = f.Placeholder
			modal.EditInput.SetValue(modal.Draft[f.Key])
			modal.EditInput.CursorEnd()
			modal.EditInput.Focus()
			return m, textinput.Blink
		case svcFieldSecret:
			// Validate secret name & kind before TTY handoff, keeping m.SvcModal and its unsaved draft open!
			secretName := f.Key
			meta, ok := m.settingMetaByName(secretName)
			if !cli.ValidateSecretName(secretName) || !ok || meta.Kind != "secret" {
				modal.Err = fmt.Sprintf("refused invalid or non-settable secret name %q", cli.SanitizeLine(secretName))
				return m, nil
			}
			modal.Err = ""
			modal.Info = fmt.Sprintf("Set %s via TTY — press [s] Save or [u] Save & Apply when ready", secretName)
			return m, func() tea.Msg {
				return RequestTTYMsg{
					Title: "Set " + secretName,
					Args:  []string{"secrets", "set", secretName},
				}
			}
		}
	case "s":
		return m.saveServiceModal(false)
	case "u":
		return m.saveServiceModal(true)
	}
	return m, nil
}

func (m Model) cycleServiceModalField(modal *serviceConfigModal, f svcModalField, delta int) {
	modal.Err = ""
	switch f.Kind {
	case svcFieldBool:
		next := "true"
		if modal.Draft[f.Key] == "true" {
			next = "false"
		}
		modal.Draft[f.Key] = next
		// Auto-prefill default host when toggling enable ON and host is empty.
		if f.IsEnable && next == "true" && modal.Desc.HostSetting != "" && modal.Desc.DefaultHostPrefix != "" {
			if strings.TrimSpace(modal.Draft[modal.Desc.HostSetting]) == "" {
				if sn := m.serverNameHost(); sn != "" {
					modal.Draft[modal.Desc.HostSetting] = modal.Desc.DefaultHostPrefix + "." + sn
				}
			}
		}
	case svcFieldEnum:
		if len(f.Options) == 0 {
			return
		}
		cur := modal.Draft[f.Key]
		if cur == "" && f.Default != "" && f.Default != "-" {
			cur = f.Default
		}
		idx := 0
		for i, opt := range f.Options {
			if opt == cur {
				idx = i
				break
			}
		}
		idx = (idx + delta + len(f.Options)) % len(f.Options)
		modal.Draft[f.Key] = f.Options[idx]
	}
}

func (m Model) saveServiceModal(runUpAfter bool) (Model, tea.Cmd) {
	modal := m.SvcModal
	if modal == nil {
		return m, nil
	}
	desc := modal.Desc
	if modal.Draft[desc.EnabledSetting] == "true" {
		if reason := m.checkServicePreconditions(desc); reason != "" {
			modal.Err = reason
			return m, nil
		}
		if missing := m.missingRequiredFields(desc, modal.Draft); len(missing) > 0 {
			for i, f := range modal.Fields {
				if f.Key == missing[0] {
					modal.Cursor = i
					break
				}
			}
			modal.Err = "Required before enabling: " + strings.Join(missing, ", ")
			return m, nil
		}
	}

	updates := map[string]string{}
	for _, f := range modal.Fields {
		if f.Kind == svcFieldSecret {
			continue
		}
		if modal.Draft[f.Key] != modal.Orig[f.Key] {
			updates[f.Key] = modal.Draft[f.Key]
		}
	}
	if len(updates) == 0 {
		m.SvcModal = nil
		if runUpAfter {
			m.setStatusOK("Applying configuration with 'eigenmatrix up'")
			return m, func() tea.Msg {
				return RequestTTYMsg{Title: "Apply Changes (eigenmatrix up)", Args: []string{"up"}}
			}
		}
		m.setStatusOK("No changes to save for " + desc.Label)
		return m, nil
	}

	modal.Err = ""
	m.LoadingNote = "Saving " + desc.Label + "..."
	return m, m.SaveSettingsBatchCmd(desc.Label, updates, runUpAfter)
}

func (m Model) renderServiceModal(width int) string {
	modal := m.SvcModal
	if modal == nil {
		return ""
	}
	cardW := width - 2
	if cardW < 36 {
		cardW = 36
	}
	innerW := cardW - 4
	if innerW < 28 {
		innerW = 28
	}
	var lines []string
	lines = append(lines, m.theme.SectionTitle.Render(ui.Truncate("Configure "+modal.Desc.Label, innerW)))

	if reason := m.checkServicePreconditions(modal.Desc); reason != "" {
		lines = append(lines, m.theme.BadgeWarn.Render(hardWrap("Prerequisite: "+cli.SanitizeLine(reason), innerW)))
	}
	if modal.Info != "" {
		lines = append(lines, m.theme.BadgeInfo.Render(hardWrap(cli.SanitizeLine(modal.Info), innerW)))
	}

	maxRows := 9
	start, end := windowSlice(modal.Cursor, len(modal.Fields), maxRows)
	keyCol := 26
	if innerW < 64 {
		keyCol = 20
	}
	valCol := innerW - keyCol - 5
	if valCol < 10 {
		valCol = 10
	}

	var fieldRows []string
	if start > 0 {
		fieldRows = append(fieldRows, m.theme.Muted.Render(fmt.Sprintf("  ▲ %d more above", start)))
	}
	for i := start; i < end; i++ {
		f := modal.Fields[i]
		selected := i == modal.Cursor
		var valDisp string
		switch f.Kind {
		case svcFieldBool:
			if modal.Draft[f.Key] == "true" {
				valDisp = "true"
			} else {
				valDisp = "false"
			}
		case svcFieldEnum:
			v := modal.Draft[f.Key]
			if v == "" {
				if f.Default != "" && f.Default != "-" {
					valDisp = f.Default + " (default)"
				} else {
					valDisp = "(inherit)"
				}
			} else {
				valDisp = v
			}
		case svcFieldText:
			v := modal.Draft[f.Key]
			if selected && modal.Editing {
				ti := modal.EditInput
				ti.Width = maxInt(8, valCol-4)
				ti.SetCursor(ti.Position())
				valDisp = ti.View()
			} else if v != "" {
				valDisp = cli.SanitizeLine(v)
			} else if f.Placeholder != "" {
				valDisp = "(" + f.Placeholder + ")"
			} else {
				valDisp = "(unset)"
			}
		case svcFieldSecret:
			if f.MasSecret {
				valDisp = "[Enter: secrets set — req under AUTH=mas]"
			} else {
				valDisp = "[Enter: secrets set (TTY)]"
			}
		}

		reqTag := ""
		if f.Kind != svcFieldSecret && m.isFieldRequiredInDraft(modal.Desc, modal.Draft, f.Key) {
			reqTag = " [req]"
		}
		if f.Kind == svcFieldSecret && f.MasSecret {
			reqTag = " [mas]"
		}

		label := ui.Truncate(f.Label+reqTag, keyCol)
		if !(selected && modal.Editing) {
			valDisp = ui.Truncate(valDisp, valCol)
		}
		rowText := fmt.Sprintf("%-*s  %s", keyCol, label, valDisp)
		if !(selected && modal.Editing) {
			rowText = ui.Truncate(rowText, innerW-2)
		}
		fieldRows = append(fieldRows, m.renderSelectable(selected, rowText))
	}
	if end < len(modal.Fields) {
		fieldRows = append(fieldRows, m.theme.Muted.Render(fmt.Sprintf("  ▼ %d more below", len(modal.Fields)-end)))
	}
	lines = append(lines, strings.Join(fieldRows, "\n"))

	if modal.Cursor >= 0 && modal.Cursor < len(modal.Fields) {
		cur := modal.Fields[modal.Cursor]
		if cur.Description != "" {
			lines = append(lines, m.theme.Muted.Render(hardWrap(cli.SanitizeLine(cur.Description), innerW)))
		}
	}

	if modal.Err != "" {
		lines = append(lines, m.theme.BadgeErr.Render(hardWrap("Error: "+cli.SanitizeLine(modal.Err), innerW)))
	}

	help := "[↑/↓] move  [Enter] edit/toggle/secret  [s] save  [u] save & up  [Esc] cancel"
	if modal.Editing {
		help = "[Enter] commit field  [Esc] cancel edit"
	}
	lines = append(lines, m.theme.Muted.Render(ui.Truncate(help, innerW)))
	return m.theme.CardActive.Width(cardW).Render(strings.Join(lines, "\n\n"))
}

// hardWrap wraps s to lines of at most maxW runes, breaking long unbroken tokens
// cleanly so CardActive borders never overflow even on long URLs or paths.
func hardWrap(s string, maxW int) string {
	if maxW <= 0 || s == "" {
		return s
	}
	var out []string
	for _, para := range strings.Split(s, "\n") {
		words := strings.Fields(para)
		if len(words) == 0 {
			out = append(out, "")
			continue
		}
		cur := ""
		curLen := 0
		flush := func() {
			if cur != "" {
				out = append(out, cur)
				cur = ""
				curLen = 0
			}
		}
		for _, w := range words {
			wr := []rune(w)
			for len(wr) > maxW {
				if curLen > 0 {
					flush()
				}
				out = append(out, string(wr[:maxW]))
				wr = wr[maxW:]
			}
			if len(wr) == 0 {
				continue
			}
			if curLen == 0 {
				cur = string(wr)
				curLen = len(wr)
			} else if curLen+1+len(wr) <= maxW {
				cur += " " + string(wr)
				curLen += 1 + len(wr)
			} else {
				flush()
				cur = string(wr)
				curLen = len(wr)
			}
		}
		flush()
	}
	return strings.Join(out, "\n")
}

func (m Model) serviceModalGuide() guides.Entry {
	modal := m.SvcModal
	if modal == nil {
		return guides.Entry{Title: "Configure Service"}
	}
	if modal.Cursor >= 0 && modal.Cursor < len(modal.Fields) {
		f := modal.Fields[modal.Cursor]
		if meta, ok := m.settingMetaByName(f.Key); ok {
			e := guides.ForSetting(meta)
			e.Options = append(e.Options, "[s] Save changes  •  [u] Save & run 'eigenmatrix up'  •  [Esc] cancel")
			return e
		}
	}
	if modal.Desc.GuideKey != "" {
		if e, ok := guides.Lookup(modal.Desc.GuideKey); ok {
			return e
		}
	}
	return guides.Entry{
		Title:   modal.Desc.Label,
		Summary: modal.Desc.Description,
		Options: []string{
			"[Enter/Space] Edit or toggle field, or launch TTY 'secrets set'",
			"[s] Save atomically  •  [u] Save & run 'eigenmatrix up'  •  [Esc] cancel",
		},
		DocRef: "docs/ecosystem.md",
	}
}
