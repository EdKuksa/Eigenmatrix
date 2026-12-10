package control

import (
	"fmt"
	"strconv"
	"strings"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"

	"eigenmatrix/tui/internal/cli"
	"eigenmatrix/tui/internal/ui"
)

// ---- Tab 4: Users & Sessions ----

func (m Model) openAddUserPrompt() (Model, tea.Cmd) {
	m.PromptMode = promptAddUser
	m.PromptContext = ""
	m.PromptToggle = false
	m.PromptErr = ""
	m.PromptInput.Placeholder = "alice (or @alice:example.com)"
	m.PromptInput.SetValue("")
	m.PromptInput.Focus()
	return m, textinput.Blink
}

// OpenFirstAdminPrompt switches to the Users tab and opens the account creation
// prompt pre-configured with --admin enabled right after the first 'up' succeeds.
func (m *Model) OpenFirstAdminPrompt() tea.Cmd {
	m.ActiveTab = TabUsers
	m.ViewingDevices = false
	m.PromptMode = promptAddUser
	m.PromptContext = "first-admin"
	m.PromptToggle = true
	m.PromptErr = ""
	m.PromptInput.Placeholder = "alice (your Matrix admin username)"
	m.PromptInput.SetValue("")
	m.PromptInput.Focus()
	return textinput.Blink
}

func (m Model) updateUsersTab(k string) (Model, tea.Cmd) {
	if m.ViewingDevices && m.UserDevices != nil {
		devs := m.UserDevices.Devices
		switch k {
		case "esc", "b":
			m.ViewingDevices = false
			return m, nil
		case "up", "k":
			if m.DeviceCursor > 0 {
				m.DeviceCursor--
			}
		case "down", "j":
			if m.DeviceCursor < len(devs)-1 {
				m.DeviceCursor++
			}
		case "x", "enter":
			if m.DeviceCursor >= 0 && m.DeviceCursor < len(devs) {
				devID := devs[m.DeviceCursor].DeviceID
				uid := m.UserDevices.UserID
				if cli.ValidateUserArg(uid) && cli.ValidateDeviceID(devID) {
					m.ConfirmAction = fmt.Sprintf("Sign out device %s for %s ('user logout-device')", devID, uid)
					m.ConfirmArgs = []string{"user", "logout-device", uid, devID}
					m.ConfirmTTY = false
					return m, nil
				}
			}
		case "X":
			uid := m.UserDevices.UserID
			if cli.ValidateUserArg(uid) {
				m.ConfirmAction = fmt.Sprintf("Sign out ALL devices & sessions for %s ('user logout-all --yes')", uid)
				m.ConfirmArgs = []string{"user", "logout-all", uid, "--yes"}
				m.ConfirmTTY = false
				return m, nil
			}
		case "R":
			m.LoadingNote = "Refreshing devices..."
			return m, m.LoadUserDevicesCmd(m.UserDevices.UserID)
		}
		return m, nil
	}

	switch k {
	case "a":
		return m.openAddUserPrompt()
	case "i":
		return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Create Invite Code", Args: []string{"invite", "create"}} }
	case "I":
		return m, func() tea.Msg { return RequestRunCmdMsg{Title: "List Invite Codes", Args: []string{"invite", "list"}} }
	case "up", "k":
		if m.UsersCursor > 0 {
			m.UsersCursor--
		}
	case "down", "j":
		if m.UsersCursor < len(m.UserNames)-1 {
			m.UsersCursor++
		}
	case "R":
		m.LoadingNote = "Refreshing users..."
		return m, m.LoadUsersCmd()
	case "d", "enter":
		if m.UsersCursor >= 0 && m.UsersCursor < len(m.UserNames) {
			u := m.UserNames[m.UsersCursor]
			m.LoadingNote = "Loading devices for " + u + "..."
			return m, m.LoadUserDevicesCmd(u)
		}
	case "s":
		if m.UsersCursor >= 0 && m.UsersCursor < len(m.UserNames) {
			u := m.UserNames[m.UsersCursor]
			m.ConfirmAction = fmt.Sprintf("Suspend account %s (read-only: 'eigenmatrix user suspend %s')", u, u)
			m.ConfirmArgs = []string{"user", "suspend", u}
			m.ConfirmTTY = false
			return m, nil
		}
	case "u":
		if m.UsersCursor >= 0 && m.UsersCursor < len(m.UserNames) {
			u := m.UserNames[m.UsersCursor]
			return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Unsuspend " + u, Args: []string{"user", "unsuspend", u}} }
		}
	case "o":
		if m.UsersCursor >= 0 && m.UsersCursor < len(m.UserNames) {
			u := m.UserNames[m.UsersCursor]
			m.LoadingNote = fmt.Sprintf("Running offboard --dry-run for %s...", u)
			return m, m.RunOffboardDryRunCmd(u)
		}
	}
	return m, nil
}

func (m Model) renderUsersTab(width int) string {
	if m.ViewingDevices && m.UserDevices != nil {
		ud := m.UserDevices
		header := m.theme.SectionTitle.Render("Users › Devices & Sessions: " + cli.SanitizeLine(ud.UserID))
		var parts []string
		parts = append(parts, header)
		if ud.MASSessionsNote != "" {
			parts = append(parts, m.theme.BadgeWarn.Render(cli.SanitizeLine(ud.MASSessionsNote)))
		}
		var rows []string
		rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-12s %-20s %-16s %s", "DEVICE ID", "DISPLAY NAME", "LAST SEEN (UTC)", "LAST IP")))
		if len(ud.Devices) == 0 {
			rows = append(rows, m.theme.Muted.Render("  (no active devices found)"))
		} else {
			start, end := windowSlice(m.DeviceCursor, len(ud.Devices), 12)
			for i := start; i < end; i++ {
				d := ud.Devices[i]
				row := fmt.Sprintf("%-12s %-20s %-16s %s",
					ui.Truncate(cli.SanitizeLine(d.DeviceID), 12),
					ui.Truncate(strVal(d.DisplayName, "-"), 20),
					formatEpochMS(d.LastSeenTS),
					strVal(d.LastSeenIP, "-"),
				)
				rows = append(rows, m.renderSelectable(i == m.DeviceCursor, row))
			}
		}
		parts = append(parts, strings.Join(rows, "\n"))
		parts = append(parts, m.theme.Muted.Render("[x/Enter] revoke selected device  [X] revoke ALL sessions  [R] refresh  [Esc] back to users"))
		return strings.Join(parts, "\n\n")
	}

	header := m.theme.SectionTitle.Render("Users, Invites, Suspension & Sessions")
	var parts []string
	parts = append(parts, header)
	if m.UsersErr != "" {
		parts = append(parts, m.theme.BadgeErr.Render("users: "+m.UsersErr))
	}
	if m.DevicesErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("devices: "+m.DevicesErr))
	}

	var rows []string
	rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  Accounts (%d)", len(m.UserNames))))
	if len(m.UserNames) == 0 {
		rows = append(rows, m.theme.Muted.Render("  (no users loaded yet; press [R] to refresh or [a] to add a user)"))
	} else {
		start, end := windowSlice(m.UsersCursor, len(m.UserNames), 13)
		for i := start; i < end; i++ {
			u := cli.SanitizeLine(m.UserNames[i])
			rows = append(rows, m.renderSelectable(i == m.UsersCursor, fmt.Sprintf("%-36s [Enter: devices]", ui.Truncate(u, 36))))
		}
	}
	parts = append(parts, strings.Join(rows, "\n"))
	parts = append(parts, m.theme.Muted.Render("[a] add user  [d/Enter] devices  [s] suspend  [u] unsuspend  [o] offboard  [i/I] invites  [R] refresh"))
	return strings.Join(parts, "\n\n")
}

// ---- Tab 5: Rooms & Reports ----

func (m Model) updateRoomsTab(k string) (Model, tea.Cmd) {
	// Detail views capture Esc to return to list.
	if m.RoomsSub == 0 && m.ViewingRoom && m.RoomDetail != nil {
		rid := m.RoomDetail.RoomID
		switch k {
		case "esc":
			m.ViewingRoom = false
			return m, nil
		case "j":
			if cli.ValidateRoomID(rid) {
				return m.openRoomUserPrompt(promptRoomJoin, rid)
			}
		case "m":
			if cli.ValidateRoomID(rid) {
				return m.openRoomUserPrompt(promptRoomMakeAdmin, rid)
			}
		case "b":
			if cli.ValidateRoomID(rid) {
				m.ConfirmAction = fmt.Sprintf("Block room %s ('eigenmatrix room block %s')", cli.SanitizeLine(rid), cli.SanitizeLine(rid))
				m.ConfirmArgs = []string{"room", "block", rid}
				m.ConfirmTTY = false
				return m, nil
			}
		case "u":
			if cli.ValidateRoomID(rid) {
				return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Unblock Room", Args: []string{"room", "unblock", rid}} }
			}
		case "D":
			if cli.ValidateRoomID(rid) {
				m.ConfirmAction = fmt.Sprintf("Permanently DELETE room %s ('eigenmatrix room delete %s --yes')", cli.SanitizeLine(rid), cli.SanitizeLine(rid))
				m.ConfirmArgs = []string{"room", "delete", rid, "--yes"}
				m.ConfirmTTY = false
				return m, nil
			}
		case "M":
			if cli.ValidateRoomID(rid) {
				m.ActiveTab = TabMedia
				m.MediaScope = "room"
				m.MediaTarget = rid
				m.LoadingNote = "Listing room media..."
				return m, m.LoadMediaCmd("room", rid)
			}
		case "R":
			if cli.ValidateRoomID(rid) {
				m.LoadingNote = "Refreshing room..."
				return m, m.LoadRoomDetailCmd(rid)
			}
		}
		return m, nil
	}

	if m.RoomsSub == 1 && m.ViewingRep && m.ReportDetail != nil {
		rep := m.ReportDetail
		idStr := strconv.FormatInt(rep.ID, 10)
		switch k {
		case "esc":
			m.ViewingRep = false
			return m, nil
		case "D":
			if cli.ValidateReportID(idStr) {
				m.ConfirmAction = fmt.Sprintf("Delete/resolve event report #%s ('eigenmatrix report delete %s --yes')", idStr, idStr)
				m.ConfirmArgs = []string{"report", "delete", idStr, "--yes"}
				m.ConfirmTTY = false
				return m, nil
			}
		case "B":
			if rep.RoomID != nil && cli.ValidateRoomID(*rep.RoomID) {
				rid := *rep.RoomID
				m.ConfirmAction = fmt.Sprintf("Block reported room %s ('eigenmatrix room block %s')", cli.SanitizeLine(rid), cli.SanitizeLine(rid))
				m.ConfirmArgs = []string{"room", "block", rid}
				m.ConfirmTTY = false
				return m, nil
			}
		case "Q":
			if rep.RoomID != nil && cli.ValidateRoomID(*rep.RoomID) {
				rid := *rep.RoomID
				m.ConfirmAction = fmt.Sprintf("Quarantine all media in reported room %s ('media quarantine --room %s')", cli.SanitizeLine(rid), cli.SanitizeLine(rid))
				m.ConfirmArgs = []string{"media", "quarantine", "--room", rid}
				m.ConfirmTTY = false
				return m, nil
			}
		}
		return m, nil
	}

	switch k {
	case "left", "h", "right", "l", "v":
		m.RoomsSub = (m.RoomsSub + 1) % 2
		m.ViewingRoom = false
		m.ViewingRep = false
		if m.client != nil {
			if m.RoomsSub == 0 && m.Rooms == nil {
				m.LoadingNote = "Listing rooms..."
				return m, m.LoadRoomsCmd(m.RoomSearch)
			}
			if m.RoomsSub == 1 && m.Reports == nil {
				m.LoadingNote = "Listing abuse reports..."
				return m, m.LoadReportsCmd()
			}
		}
		return m, nil
	}

	if m.RoomsSub == 0 {
		var rooms []cli.RoomSummary
		if m.Rooms != nil {
			rooms = m.Rooms.Rooms
		}
		switch k {
		case "/":
			m.PromptMode = promptRoomSearch
			m.PromptErr = ""
			m.PromptInput.Placeholder = "room name or alias substring..."
			m.PromptInput.SetValue(m.RoomSearch)
			m.PromptInput.CursorEnd()
			m.PromptInput.Focus()
			return m, textinput.Blink
		case "up", "k":
			if m.RoomCursor > 0 {
				m.RoomCursor--
			}
		case "down", "j":
			if m.RoomCursor < len(rooms)-1 {
				m.RoomCursor++
			}
		case "enter":
			if m.RoomCursor >= 0 && m.RoomCursor < len(rooms) {
				rid := rooms[m.RoomCursor].RoomID
				if cli.ValidateRoomID(rid) {
					m.LoadingNote = "Loading room details..."
					return m, m.LoadRoomDetailCmd(rid)
				}
			}
		case "b":
			if m.RoomCursor >= 0 && m.RoomCursor < len(rooms) {
				rid := rooms[m.RoomCursor].RoomID
				if cli.ValidateRoomID(rid) {
					m.ConfirmAction = fmt.Sprintf("Block room %s ('eigenmatrix room block %s')", cli.SanitizeLine(rid), cli.SanitizeLine(rid))
					m.ConfirmArgs = []string{"room", "block", rid}
					m.ConfirmTTY = false
					return m, nil
				}
			}
		case "u":
			if m.RoomCursor >= 0 && m.RoomCursor < len(rooms) {
				rid := rooms[m.RoomCursor].RoomID
				if cli.ValidateRoomID(rid) {
					return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Unblock Room", Args: []string{"room", "unblock", rid}} }
				}
			}
		case "D":
			if m.RoomCursor >= 0 && m.RoomCursor < len(rooms) {
				rid := rooms[m.RoomCursor].RoomID
				if cli.ValidateRoomID(rid) {
					m.ConfirmAction = fmt.Sprintf("Permanently DELETE room %s ('eigenmatrix room delete %s --yes')", cli.SanitizeLine(rid), cli.SanitizeLine(rid))
					m.ConfirmArgs = []string{"room", "delete", rid, "--yes"}
					m.ConfirmTTY = false
					return m, nil
				}
			}
		case "R":
			m.LoadingNote = "Refreshing rooms..."
			return m, m.LoadRoomsCmd(m.RoomSearch)
		}
		return m, nil
	}

	// Reports sub-view
	var reps []cli.ReportSummary
	if m.Reports != nil {
		reps = m.Reports.Reports
	}
	switch k {
	case "up", "k":
		if m.ReportCursor > 0 {
			m.ReportCursor--
		}
	case "down", "j":
		if m.ReportCursor < len(reps)-1 {
			m.ReportCursor++
		}
	case "enter":
		if m.ReportCursor >= 0 && m.ReportCursor < len(reps) {
			idStr := strconv.FormatInt(reps[m.ReportCursor].ID, 10)
			if cli.ValidateReportID(idStr) {
				m.LoadingNote = "Loading report #" + idStr + "..."
				return m, m.LoadReportDetailCmd(idStr)
			}
		}
	case "D":
		if m.ReportCursor >= 0 && m.ReportCursor < len(reps) {
			idStr := strconv.FormatInt(reps[m.ReportCursor].ID, 10)
			if cli.ValidateReportID(idStr) {
				m.ConfirmAction = fmt.Sprintf("Delete/resolve event report #%s ('eigenmatrix report delete %s --yes')", idStr, idStr)
				m.ConfirmArgs = []string{"report", "delete", idStr, "--yes"}
				m.ConfirmTTY = false
				return m, nil
			}
		}
	case "R":
		m.LoadingNote = "Refreshing reports..."
		return m, m.LoadReportsCmd()
	}
	return m, nil
}

func (m Model) openRoomUserPrompt(kind promptKind, rid string) (Model, tea.Cmd) {
	m.PromptMode = kind
	m.PromptContext = rid
	m.PromptErr = ""
	m.PromptInput.Placeholder = "@alice:example.com"
	m.PromptInput.SetValue("")
	m.PromptInput.Focus()
	return m, textinput.Blink
}

func (m Model) renderRoomsTab(width int) string {
	rTab := m.theme.TabInactive.Render("Rooms")
	repTab := m.theme.TabInactive.Render("Reported Content")
	if m.RoomsSub == 0 {
		rTab = m.theme.TabActive.Render("Rooms")
	} else {
		repTab = m.theme.TabActive.Render("Reported Content")
	}
	header := m.theme.SectionTitle.Render("Rooms & Moderation") + "  " + rTab + " " + repTab + "  " + m.theme.Muted.Render("[←/→]")

	if m.RoomsSub == 0 {
		if m.ViewingRoom && m.RoomDetail != nil {
			rd := m.RoomDetail
			blk := m.theme.BadgeOK.Render("no")
			if rd.Blocked {
				blk = m.theme.BadgeErr.Render("BLOCKED")
			}
			card := fmt.Sprintf(
				"Room ID: %s\nName:    %s   Alias: %s\nTopic:   %s\nCreator: %s   Version: %s   Blocked: %s\nMembers: %d total (%d local)   Encryption: %s",
				cli.SanitizeLine(rd.RoomID),
				strVal(rd.Name, "-"), strVal(rd.CanonicalAlias, "-"),
				ui.Truncate(strVal(rd.Topic, "-"), 60),
				strVal(rd.Creator, "-"), strVal(rd.Version, "-"), blk,
				rd.JoinedMembers, rd.JoinedLocalMembers, strVal(rd.Encryption, "none"),
			)
			var mems []string
			mems = append(mems, m.theme.Subtitle.Render("Members"))
			for i, u := range rd.Members {
				if i >= 6 {
					mems = append(mems, m.theme.Muted.Render(fmt.Sprintf("  ... and %d more", len(rd.Members)-6)))
					break
				}
				mems = append(mems, "  • "+cli.SanitizeLine(u))
			}
			hint := m.theme.Muted.Render("[j] join user  [m] make-admin  [b/u] block/unblock  [D] delete  [M] room media  [Esc] back")
			return strings.Join([]string{header, m.theme.RenderCard(card, width), strings.Join(mems, "\n"), hint}, "\n\n")
		}

		var parts []string
		parts = append(parts, header)
		if m.RoomsErr != "" {
			parts = append(parts, m.theme.BadgeWarn.Render("room list: "+m.RoomsErr))
		}
		if m.RoomSearch != "" {
			parts = append(parts, m.theme.BadgeInfo.Render("Search filter: "+cli.SanitizeLine(m.RoomSearch)))
		}
		var rows []string
		rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-26s %5s %5s %-4s %s", "ROOM ID", "MEMB", "LOC", "ENC", "NAME / ALIAS")))
		if m.Rooms == nil || len(m.Rooms.Rooms) == 0 {
			rows = append(rows, m.theme.Muted.Render("  (no rooms loaded; press [R] to refresh or [/] to search)"))
		} else {
			start, end := windowSlice(m.RoomCursor, len(m.Rooms.Rooms), 12)
			for i := start; i < end; i++ {
				rm := m.Rooms.Rooms[i]
				enc := "no"
				if rm.Encryption != nil && *rm.Encryption != "" {
					enc = "yes"
				}
				lbl := strVal(rm.Name, strVal(rm.CanonicalAlias, "-"))
				row := fmt.Sprintf("%-26s %5d %5d %-4s %s",
					ui.Truncate(cli.SanitizeLine(rm.RoomID), 26),
					rm.JoinedMembers, rm.JoinedLocalMembers, enc,
					ui.Truncate(lbl, maxInt(14, width-48)),
				)
				rows = append(rows, m.renderSelectable(i == m.RoomCursor, row))
			}
		}
		parts = append(parts, strings.Join(rows, "\n"))
		parts = append(parts, m.theme.Muted.Render("[/] search  [Enter] inspect & members  [b/u] block/unblock  [D] delete  [R] refresh"))
		return strings.Join(parts, "\n\n")
	}

	// Reported Content sub-view
	if m.ViewingRep && m.ReportDetail != nil {
		rp := m.ReportDetail
		evBody := "-"
		if rp.EventJSON != nil {
			if c, ok := rp.EventJSON["content"].(map[string]any); ok {
				if b, ok := c["body"].(string); ok {
					evBody = cli.SanitizeLine(b)
				}
			}
		}
		card := fmt.Sprintf(
			"Report #%d   Received: %s UTC\nRoom:     %s (%s)\nReporter: %s   Sender: %s\nReason:   %s\nEvent:    %s\nBody:     %s",
			rp.ID, formatEpochMS(rp.ReceivedTS),
			strVal(rp.RoomID, "-"), strVal(rp.Name, "-"),
			strVal(rp.UserID, "-"), strVal(rp.Sender, "-"),
			strVal(rp.Reason, "-"), strVal(rp.EventID, "-"),
			ui.Truncate(evBody, 64),
		)
		hint := m.theme.Muted.Render("[D] resolve/delete report  [B] block room  [Q] quarantine room media  [Esc] back")
		return strings.Join([]string{header, m.theme.RenderCard(card, width), hint}, "\n\n")
	}

	var parts []string
	parts = append(parts, header)
	if m.ReportsErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("report list: "+m.ReportsErr))
	}
	var rows []string
	rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-5s %-16s %-20s %s", "ID", "RECEIVED (UTC)", "SENDER", "REASON")))
	if m.Reports == nil || len(m.Reports.Reports) == 0 {
		rows = append(rows, m.theme.Muted.Render("  (no event reports; press [R] to refresh)"))
	} else {
		start, end := windowSlice(m.ReportCursor, len(m.Reports.Reports), 12)
		for i := start; i < end; i++ {
			rp := m.Reports.Reports[i]
			row := fmt.Sprintf("%-5d %-16s %-20s %s",
				rp.ID, formatEpochMS(rp.ReceivedTS),
				ui.Truncate(strVal(rp.Sender, "-"), 20),
				ui.Truncate(strVal(rp.Reason, "-"), maxInt(14, width-48)),
			)
			rows = append(rows, m.renderSelectable(i == m.ReportCursor, row))
		}
	}
	parts = append(parts, strings.Join(rows, "\n"))
	parts = append(parts, m.theme.Muted.Render("[Enter] inspect report  [D] resolve/delete  [R] refresh"))
	return strings.Join(parts, "\n\n")
}

// ---- Tab 6: Media & Quarantine ----

func (m Model) updateMediaTab(k string) (Model, tea.Cmd) {
	var items []cli.MediaItem
	if m.Media != nil {
		items = m.Media.Media
	}
	switch k {
	case "s":
		if m.MediaScope == "user" {
			m.MediaScope = "room"
		} else {
			m.MediaScope = "user"
		}
		m.setStatusOK("Media lookup scope: " + m.MediaScope)
	case "/":
		m.PromptMode = promptMediaTarget
		m.PromptErr = ""
		if m.MediaScope == "user" {
			m.PromptInput.Placeholder = "@alice:example.com"
		} else {
			m.PromptInput.Placeholder = "!roomid:example.com"
		}
		m.PromptInput.SetValue(m.MediaTarget)
		m.PromptInput.CursorEnd()
		m.PromptInput.Focus()
		return m, textinput.Blink
	case "up", "k":
		if m.MediaCursor > 0 {
			m.MediaCursor--
		}
	case "down", "j":
		if m.MediaCursor < len(items)-1 {
			m.MediaCursor++
		}
	case "R":
		if m.validMediaTarget() {
			m.LoadingNote = "Refreshing media list..."
			return m, m.LoadMediaCmd(m.MediaScope, m.MediaTarget)
		}
	case "x":
		if ref, ok := m.selectedMediaRef(); ok {
			return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Quarantine Media", Args: []string{"media", "quarantine", ref}} }
		}
	case "u":
		if ref, ok := m.selectedMediaRef(); ok {
			return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Unquarantine Media", Args: []string{"media", "unquarantine", ref}} }
		}
	case "p":
		if id, ok := m.selectedMediaID(); ok {
			return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Protect Media", Args: []string{"media", "protect", id}} }
		}
	case "P":
		if id, ok := m.selectedMediaID(); ok {
			return m, func() tea.Msg { return RequestRunCmdMsg{Title: "Unprotect Media", Args: []string{"media", "unprotect", id}} }
		}
	case "D":
		if ref, ok := m.selectedMediaRef(); ok {
			m.ConfirmAction = fmt.Sprintf("Permanently DELETE media %s ('eigenmatrix media delete %s --yes')", ref, ref)
			m.ConfirmArgs = []string{"media", "delete", ref, "--yes"}
			m.ConfirmTTY = false
			return m, nil
		}
	case "Q":
		if m.validMediaTarget() {
			flag := "--user"
			if m.MediaScope == "room" {
				flag = "--room"
			}
			m.ConfirmAction = fmt.Sprintf("Quarantine ALL media for %s %s", m.MediaScope, cli.SanitizeLine(m.MediaTarget))
			m.ConfirmArgs = []string{"media", "quarantine", flag, m.MediaTarget}
			m.ConfirmTTY = false
			return m, nil
		}
	}
	return m, nil
}

func (m Model) validMediaTarget() bool {
	if m.MediaScope == "room" {
		return cli.ValidateRoomID(m.MediaTarget)
	}
	return cli.ValidateUserArg(m.MediaTarget)
}

func (m Model) selectedMediaID() (string, bool) {
	if m.Media == nil || m.MediaCursor < 0 || m.MediaCursor >= len(m.Media.Media) {
		return "", false
	}
	id := m.Media.Media[m.MediaCursor].MediaID
	if !cli.ValidateMediaID(id) {
		return "", false
	}
	return id, true
}

func (m Model) selectedMediaRef() (string, bool) {
	if m.Media == nil || m.MediaCursor < 0 || m.MediaCursor >= len(m.Media.Media) {
		return "", false
	}
	it := m.Media.Media[m.MediaCursor]
	srv := ""
	if it.ServerName != nil && *it.ServerName != "" {
		srv = *it.ServerName
	} else if m.Status != nil && m.Status.ServerName != "" {
		srv = m.Status.ServerName
	} else if m.state != nil {
		srv = m.state.ConfigValues["MATRIX_SERVER_NAME"]
	}
	ref := srv + "/" + it.MediaID
	if !cli.ValidateMediaRef(ref) {
		return "", false
	}
	return ref, true
}

func (m Model) renderMediaTab(width int) string {
	header := m.theme.SectionTitle.Render("Media & Quarantine")
	scopeBadge := m.theme.BadgeInfo.Render("scope: " + m.MediaScope)
	targetDisp := m.MediaTarget
	if targetDisp == "" {
		targetDisp = "(press / to enter user or room ID)"
	}
	bar := fmt.Sprintf("%s   Target: %s", scopeBadge, cli.SanitizeLine(targetDisp))

	var parts []string
	parts = append(parts, header, bar)
	if m.MediaErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("media list: "+m.MediaErr))
	}

	var rows []string
	rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-18s %-14s %9s %-14s %s", "MEDIA ID", "TYPE", "SIZE", "FLAGS", "FILENAME")))
	if m.Media == nil || len(m.Media.Media) == 0 {
		rows = append(rows, m.theme.Muted.Render("  (no media loaded; press [/] to browse by user or room)"))
	} else {
		start, end := windowSlice(m.MediaCursor, len(m.Media.Media), 12)
		for i := start; i < end; i++ {
			it := m.Media.Media[i]
			sz := "-"
			if it.MediaLength != nil {
				sz = ui.FormatBytes(*it.MediaLength)
			}
			var fl []string
			if it.QuarantinedBy != nil && *it.QuarantinedBy != "" {
				fl = append(fl, m.theme.BadgeErr.Render("[QUAR]"))
			}
			if it.SafeFromQuarantine != nil && *it.SafeFromQuarantine {
				fl = append(fl, m.theme.BadgeOK.Render("[PROT]"))
			}
			flagStr := strings.Join(fl, "")
			if flagStr == "" {
				flagStr = m.theme.BadgeMuted.Render("-")
			}
			row := fmt.Sprintf("%-18s %-14s %9s %-14s %s",
				ui.Truncate(cli.SanitizeLine(it.MediaID), 18),
				ui.Truncate(strVal(it.MediaType, "-"), 14),
				sz, flagStr,
				ui.Truncate(strVal(it.UploadName, "-"), maxInt(12, width-62)),
			)
			rows = append(rows, m.renderSelectable(i == m.MediaCursor, row))
		}
	}
	parts = append(parts, strings.Join(rows, "\n"))
	parts = append(parts, m.theme.Muted.Render("[s] user/room  [/] target  [x/u] quarantine/unquar  [p/P] protect/unprot  [D] delete  [Q] quar-all"))
	return strings.Join(parts, "\n\n")
}

// ---- Tab 7: Federation & Stats ----

func (m Model) updateFederationTab(k string) (Model, tea.Cmd) {
	var dests []cli.FederationDest
	if m.Federation != nil {
		dests = m.Federation.Destinations
	}
	switch k {
	case "up", "k":
		if m.FedCursor > 0 {
			m.FedCursor--
		}
	case "down", "j":
		if m.FedCursor < len(dests)-1 {
			m.FedCursor++
		}
	case "enter":
		if m.FedCursor >= 0 && m.FedCursor < len(dests) {
			dest := dests[m.FedCursor].Destination
			if cli.ValidateDestination(dest) {
				m.LoadingNote = "Inspecting " + cli.SanitizeLine(dest) + "..."
				return m, m.LoadFederationDetailCmd(dest)
			}
		}
	case "x", "r":
		if m.FedCursor >= 0 && m.FedCursor < len(dests) {
			dest := dests[m.FedCursor].Destination
			if cli.ValidateDestination(dest) {
				return m, func() tea.Msg {
					return RequestRunCmdMsg{Title: "Reset Federation Backoff: " + cli.SanitizeLine(dest), Args: []string{"federation", "reset", dest}}
				}
			}
		}
	case "R":
		m.LoadingNote = "Refreshing stats & federation..."
		return m, tea.Batch(m.LoadStatsCmd(), m.LoadFederationCmd())
	}
	return m, nil
}

func (m Model) renderFederationTab(width int) string {
	header := m.theme.SectionTitle.Render("Federation & Server Statistics")
	var parts []string
	parts = append(parts, header)

	if m.Stats != nil {
		st := m.Stats
		failBadge := m.theme.BadgeOK.Render("0 failing")
		if st.Federation.Failing > 0 {
			failBadge = m.theme.BadgeWarn.Render(fmt.Sprintf("%d failing", st.Federation.Failing))
		}
		card := fmt.Sprintf(
			"Users: %d active (%d with media)   •   Rooms: %d\nMedia: %d files (%s)   •   Federation: %d destinations (%s)",
			st.Users.Total, st.Users.MediaUsers, st.Rooms.Total,
			st.Media.TotalCount, ui.FormatBytes(st.Media.TotalBytes),
			st.Federation.Destinations, failBadge,
		)
		parts = append(parts, m.theme.RenderCard(card, width))
	} else if m.StatsErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("stats: "+m.StatsErr))
	}

	if m.FederationErr != "" {
		parts = append(parts, m.theme.BadgeWarn.Render("federation: "+m.FederationErr))
	}

	var rows []string
	rows = append(rows, m.theme.Subtitle.Render(fmt.Sprintf("  %-28s %-9s %-12s %s", "DESTINATION", "STATUS", "RETRY (MS)", "FAILURE SINCE")))
	if m.Federation == nil || len(m.Federation.Destinations) == 0 {
		rows = append(rows, m.theme.Muted.Render("  (no federation destinations loaded; press [R] to refresh)"))
	} else {
		start, end := windowSlice(m.FedCursor, len(m.Federation.Destinations), 10)
		for i := start; i < end; i++ {
			d := m.Federation.Destinations[i]
			st := m.theme.BadgeOK.Render("ok       ")
			if d.FailureTS != nil && *d.FailureTS > 0 {
				st = m.theme.BadgeErr.Render("failing  ")
			}
			row := fmt.Sprintf("%-28s %s %-12d %s",
				ui.Truncate(cli.SanitizeLine(d.Destination), 28),
				st, d.RetryInterval, formatEpochMS(d.FailureTS),
			)
			rows = append(rows, m.renderSelectable(i == m.FedCursor, row))
		}
	}
	parts = append(parts, strings.Join(rows, "\n"))

	if m.FedDetail != nil {
		fd := m.FedDetail
		ls := "-"
		if fd.LastSuccessfulStreamOrdering != nil {
			ls = strconv.FormatInt(*fd.LastSuccessfulStreamOrdering, 10)
		}
		parts = append(parts, m.theme.RenderCard(fmt.Sprintf(
			"Selected: %s  •  Retry last: %s  •  Backoff: %d ms  •  Last stream: %s",
			cli.SanitizeLine(fd.Destination), formatEpochMS(&fd.RetryLastTS), fd.RetryInterval, ls,
		), width))
	}

	parts = append(parts, m.theme.Muted.Render("[Enter] inspect destination  [x/r] reset retry backoff  [R] refresh"))
	return strings.Join(parts, "\n\n")
}
