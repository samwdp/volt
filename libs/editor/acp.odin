package editor

import "core:fmt"
import "core:os"
import "core:strings"
import "clients:acp_client"
import "clients:jsonrpc"
import "libs:buffer"
import "libs:model"
import "libs:process"

// One clipboard/path image pasted into the ACP input (`![name](acp-image:id)`).
Acp_Pasted_Image :: struct {
	id:        u64,
	name:      string, // owned
	mime_type: string, // owned
	data_b64:  string, // owned base64 bytes
}

Acp_Session :: struct {
	client:           acp_client.Session,
	workspace:        model.Workspace_Id,
	buffer:           model.Buffer_Id,
	// The ACP Buffer is the transcript (program-owned) followed by the input the user types.
	// `transcript_len` is where the input starts.
	transcript_len:   int,
	// The pending permission request has been put in front of the user (picker opened).
	permission_shown: bool,
	// Asset path (relative to assets/) of the client logo the ACP Dock shows; owned by the Model.
	logo:             string,
	// The focused section (Input until the user moves up) and the cursor/selection of the
	// read-only ones; see acp_sections.odin.
	section:          Acp_Section,
	views:            [Acp_Section]Acp_Read_View,
	// Wrap widths and visible rows the painter last used (row-wise moves, half pages).
	wrap_cols:        int,
	bubble_cols:      int,
	view_rows:        [Acp_Section]int,
	// Section rectangles of the last paint (mouse hit-tests) and the first visible Input row.
	geom:             Acp_Geometry,
	input_first:      int,
	// The catalog client the session was started from (owned by the Model; empty for sessions
	// started without one).
	client_id:        string,
	client_label:     string,
	// Images pasted into the input; cleared when the prompt is sent or the input is wiped.
	pasted_images:    [dynamic]Acp_Pasted_Image,
	next_image_id:    u64,
}

ACP_INPUT_HEADER_FMT :: "\n──── %s · type below, ctrl+enter sends ────\n"
ACP_NOT_CONNECTED :: "acp: the agent is not connected yet"
ACP_BUSY :: "acp: the agent is still working (acp.cancel / space a c stops it)"

// The ACP Dock lists only root ACP sessions for the active Workspace. `active` is the card index
// inside that Workspace's filtered list (not a raw index into `acp_sessions`). ACP Subagents stay
// regions in their parent Buffer.
Acp_Dock :: struct {
	open:    bool,
	focused: bool,
	active:  int,
}

// Active Workspace id, or false when none.
acp_active_workspace_id :: proc(e: ^Editor) -> (id: model.Workspace_Id, ok: bool) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return 0, false
	}
	return workspace.id, true
}

// How many ACP sessions belong to the active Workspace (what the Dock shows).
acp_dock_count :: proc(e: ^Editor) -> int {
	id, ok := acp_active_workspace_id(e)
	if !ok {
		return 0
	}
	n := 0
	for session in e.acp_sessions {
		if session.workspace == id {
			n += 1
		}
	}
	return n
}

// Dock card `dock_index` → raw index in `e.acp_sessions` for the active Workspace.
acp_dock_session_index :: proc(e: ^Editor, dock_index: int) -> (global: int, ok: bool) {
	id, wok := acp_active_workspace_id(e)
	if !wok || dock_index < 0 {
		return -1, false
	}
	n := 0
	for session, i in e.acp_sessions {
		if session.workspace != id {
			continue
		}
		if n == dock_index {
			return i, true
		}
		n += 1
	}
	return -1, false
}

// Raw `acp_sessions` index → Dock card index when that session is in the active Workspace.
acp_dock_index_of_global :: proc(e: ^Editor, global: int) -> (dock_index: int, ok: bool) {
	id, wok := acp_active_workspace_id(e)
	if !wok || global < 0 || global >= len(e.acp_sessions) {
		return -1, false
	}
	if e.acp_sessions[global].workspace != id {
		return -1, false
	}
	n := 0
	for i in 0 ..< global {
		if e.acp_sessions[i].workspace == id {
			n += 1
		}
	}
	return n, true
}

// Keeps `acp_dock.active` inside the active Workspace's card range after switch/remove.
acp_dock_sync_active :: proc(e: ^Editor) {
	count := acp_dock_count(e)
	if count == 0 {
		e.acp_dock.active = 0
		e.acp_dock.focused = false
		return
	}
	e.acp_dock.active = clamp(e.acp_dock.active, 0, count - 1)
}

// Call before removing `global` from `acp_sessions`: adjusts Dock selection when that card was visible.
// Caller removes the entry, then runs `acp_dock_sync_active`.
acp_dock_forget_global :: proc(e: ^Editor, global: int) {
	local, was_local := acp_dock_index_of_global(e, global)
	if was_local && e.acp_dock.active > local {
		e.acp_dock.active -= 1
	}
}

start_acp_session :: proc(
	e: ^Editor,
	label: string,
	program: string,
	args: []string,
	cwd: string,
	logo := "",
	client_id := "",
	client_label := "",
	protocol_version: Acp_Protocol_Preference = .Auto,
) -> (
	Owned_Process_Id,
	bool,
) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(label) == 0 {
		return 0, false
	}
	client, ok := acp_client.start(
		&e.processes,
		program,
		args,
		cwd,
		process.Workspace_Tag(int(workspace.id)),
		protocol_version,
		e.model.allocator,
	)
	if !ok {
		return 0, false
	}
	buffer_id := model.create_buffer(&e.model, workspace, label, .Acp)
	if !model.focus_buffer(workspace, buffer_id) {
		acp_client.destroy(&client)
		return 0, false
	}
	append(&e.acp_sessions, Acp_Session {
		client = client,
		workspace = workspace.id,
		buffer = buffer_id,
		logo = strings.clone(logo, e.model.allocator),
		client_id = strings.clone(client_id, e.model.allocator),
		client_label = strings.clone(client_label if len(client_label) > 0 else label, e.model.allocator),
	})
	acp_render(e, &e.acp_sessions[len(e.acp_sessions) - 1])
	// The Dock never opens on its own (Rust parity): `acp.dock.toggle` / `acp.dock.focus` show it.
	// New session is the last card for this Workspace.
	e.acp_dock.active = max(acp_dock_count(e) - 1, 0)
	notify_simple(
		e,
		fmt.tprintf("acp.%d", int(client.process_id)),
		.Info,
		fmt.tprintf("ACP: %s", label),
		"Connecting…",
		active = true,
		progress = true,
	)
	return client.process_id, true
}

poll_acp :: proc(e: ^Editor) {
	for &session in e.acp_sessions {
		prev := session.client.state
		acp_client.poll(&session.client)
		msgs: [dynamic]string
		msgs.allocator = context.temp_allocator
		acp_client.take_messages(&session.client, &msgs)
		for msg in msgs {
			log_message(e, msg)
		}
		acp_answer_requests(e, &session)
		acp_permission_poll(e, &session)
		if session.client.listed_ready {
			session.client.listed_ready = false
			e.acp_list_owner = session.client.process_id
			if len(session.client.listed) == 0 {
				log_message(e, "acp: session list is empty")
			} else {
				open_picker(e, .Acp_Sessions)
			}
		}
		if session.client.changed {
			acp_render(e, &session)
		}
		if session.client.state != prev {
			key := fmt.tprintf("acp.%d", int(session.client.process_id))
			b := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
			label := b.name if b != nil else "agent"
			switch session.client.state {
			case .Ready:
				notify_simple(e, key, .Success, fmt.tprintf("ACP ready: %s", label), "Session connected")
			case .Working:
				notify_simple(e, key, .Info, fmt.tprintf("ACP working: %s", label), "", active = true, progress = true)
			case .Failed:
				notify_simple(e, key, .Error, fmt.tprintf("ACP failed: %s", label), "Check agent logs")
			case .Connecting:
			}
		}
	}
}

// Rewrites the transcript region of the ACP Buffer; the typed input and the cursor in it are
// kept (the transcript is replaced outside undo history, so streaming never fights typing).
@(private)
acp_render :: proc(e: ^Editor, session: ^Acp_Session) {
	session.client.changed = false
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	if target == nil {
		return
	}
	status: string
	switch session.client.state {
	case .Connecting:
		status = "connecting"
	case .Ready:
		status = "ready"
	case .Working:
		status = "working"
	case .Failed:
		status = "failed"
	}
	region := strings.concatenate(
		{
			acp_client.display_text(&session.client, context.temp_allocator),
			fmt.tprintf(ACP_INPUT_HEADER_FMT, status),
		},
		context.temp_allocator,
	)
	old := min(session.transcript_len, buffer.length(&target.text))
	buffer.replace_untracked(&target.text, 0, old, region)
	session.transcript_len = len(region)
}

// The text typed after the transcript.
acp_input :: proc(e: ^Editor, session: ^Acp_Session) -> string {
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	if target == nil {
		return ""
	}
	n := buffer.length(&target.text)
	text, _ := buffer.text_slice(&target.text, min(session.transcript_len, n), n, context.temp_allocator)
	return text
}

// acp.send: sends the typed input as a prompt and clears it.
acp_send :: proc(e: ^Editor) {
	session := focused_acp_session(e)
	if session == nil {
		log_message(e, "acp.send: not in an ACP buffer")
		return
	}
	text := strings.trim_space(acp_input(e, session))
	if len(text) == 0 {
		return
	}
	if !session.client.connected {
		log_message(e, ACP_NOT_CONNECTED)
		return
	}
	if try_run_universal_acp_slash(e, session, text) {
		return
	}
	root := ""
	if workspace := acp_workspace(e, session.workspace); workspace != nil {
		root = workspace.root
	}
	if len(root) == 0 {
		root = session.client.cwd
	}
	blocks := compose_acp_prompt_blocks(text, session.pasted_images[:], root, context.temp_allocator)
	if !acp_client.prompt_blocks(&session.client, blocks) {
		log_message(e, ACP_BUSY)
		return
	}
	acp_clear_input(e, session)
	acp_close_inline_picker(e)
	acp_render(e, session)
}

// acp.cancel: asks the agent to stop the running prompt.
acp_cancel :: proc(e: ^Editor) {
	session := focused_acp_session(e)
	if session == nil || !acp_client.cancel(&session.client) {
		log_message(e, "acp.cancel: nothing is running")
	}
}

// Answers the agent's file reads and writes. Reads see unsaved Buffer text; writes update an open
// Buffer as well as the file.
@(private)
acp_answer_requests :: proc(e: ^Editor, session: ^Acp_Session) {
	requests: [dynamic]acp_client.Agent_Request
	requests.allocator = context.temp_allocator
	acp_client.take_requests(&session.client, &requests)
	for request in requests {
		open := acp_find_file_buffer(e, request.path)
		switch request.method {
		case "fs/read_text_file":
			text: string
			if open != nil {
				text = buffer.contents(&open.text, context.temp_allocator)
			} else if data, ok := read_file_text(request.path); ok {
				text = data
			} else {
				acp_client.respond_error(&session.client, request.id_json, -32603, fmt.tprintf("cannot read %s", request.path))
				continue
			}
			text = slice_lines(text, request.line, request.limit)
			b := strings.builder_make(context.temp_allocator)
			strings.write_string(&b, `{"content":`)
			jsonrpc.write_quoted(&b, text)
			strings.write_string(&b, `}`)
			acp_client.respond(&session.client, request.id_json, strings.to_string(b))
		case "fs/write_text_file":
			if os.write_entire_file(request.path, request.content) != nil {
				acp_client.respond_error(&session.client, request.id_json, -32603, fmt.tprintf("cannot write %s", request.path))
				continue
			}
			if open != nil {
				load_file_buffer(open, request.content)
				refresh_highlight(e, open)
			}
			acp_client.respond(&session.client, request.id_json, "null")
		}
	}
}

// Lines [line, line+limit) of `text` (1-based; 0 means from the start / to the end).
@(private)
slice_lines :: proc(text: string, line, limit: int) -> string {
	if line <= 1 && limit <= 0 {
		return text
	}
	start := 0
	for _ in 1 ..< max(line, 1) {
		nl := strings.index_byte(text[start:], '\n')
		if nl < 0 {
			return ""
		}
		start += nl + 1
	}
	if limit <= 0 {
		return text[start:]
	}
	end := start
	for _ in 0 ..< limit {
		nl := strings.index_byte(text[end:], '\n')
		if nl < 0 {
			return text[start:]
		}
		end += nl + 1
	}
	return text[start:end]
}

@(private)
acp_find_file_buffer :: proc(e: ^Editor, path: string) -> ^model.Buffer {
	for &w in e.model.window.workspaces {
		for &b in w.buffers {
			if b.kind == .File && paths_equal(b.path, path) {
				return &b
			}
		}
	}
	return nil
}

// Puts a pending permission request in a picker; closing the picker without a choice denies it.
@(private)
acp_permission_poll :: proc(e: ^Editor, session: ^Acp_Session) {
	if !session.client.permission.active {
		session.permission_shown = false
		return
	}
	showing := e.picker.open && e.picker.source == .Acp_Permission
	if session.permission_shown && !showing {
		acp_client.answer_permission(&session.client, "")
		session.permission_shown = false
		return
	}
	if !session.permission_shown && !e.picker.open {
		e.acp_permission_session = session.client.process_id
		open_picker(e, .Acp_Permission)
		session.permission_shown = true
	}
}

@(private)
fill_acp_permission_rows :: proc(e: ^Editor) {
	for &session in e.acp_sessions {
		if session.client.process_id != e.acp_permission_session || !session.client.permission.active {
			continue
		}
		// Options stay short (Allow / Yes / No…); tool title / command lives in the preview split.
		for option, i in session.client.permission.options {
			label := picker_own_printf(e, "%s", option.name)
			append(&e.picker.items, Picker_Row{label = label, index = i})
		}
	}
}

@(private)
select_acp_permission_row :: proc(e: ^Editor, index: int) -> bool {
	for &session in e.acp_sessions {
		if session.client.process_id != e.acp_permission_session || !session.client.permission.active {
			continue
		}
		options := session.client.permission.options[:]
		if index >= 0 && index < len(options) {
			acp_client.answer_permission(&session.client, options[index].id)
			session.permission_shown = false
			return true
		}
	}
	return false
}

acp_dock_focus :: proc(e: ^Editor) {
	acp_dock_sync_active(e)
	if acp_dock_count(e) == 0 {
		return
	}
	e.acp_dock.open = true
	e.acp_dock.focused = true
}

acp_dock_leave :: proc(e: ^Editor) {
	e.acp_dock.focused = false
}

acp_dock_cycle :: proc(e: ^Editor, forward: bool) -> bool {
	acp_dock_sync_active(e)
	count := acp_dock_count(e)
	if count == 0 {
		return false
	}
	if forward {
		return acp_activate(e, (e.acp_dock.active + 1) % count)
	}
	return acp_activate(e, (e.acp_dock.active - 1 + count) % count)
}

// Makes Dock card `dock_index` (active Workspace only) the selection and focuses its ACP Buffer.
// False for an unknown card. Never switches Workspace — foreign sessions stay hidden.
acp_activate :: proc(e: ^Editor, dock_index: int) -> bool {
	global, ok := acp_dock_session_index(e, dock_index)
	if !ok {
		return false
	}
	e.acp_dock.active = dock_index
	session := &e.acp_sessions[global]
	workspace := acp_workspace(e, session.workspace)
	if workspace == nil {
		return false
	}
	return model.focus_buffer(workspace, session.buffer)
}

acp_dock_open :: proc(e: ^Editor) -> bool {
	return e.acp_dock.open && acp_dock_count(e) > 0
}

acp_dock_focused :: proc(e: ^Editor) -> bool {
	return e.acp_dock.focused
}

acp_dock_active :: proc(e: ^Editor) -> int {
	acp_dock_sync_active(e)
	return e.acp_dock.active
}

// Status string for Dock card `dock_index` in the active Workspace (connecting/ready/working/failed).
acp_dock_status :: proc(e: ^Editor, dock_index: int) -> string {
	global, ok := acp_dock_session_index(e, dock_index)
	if !ok {
		return ""
	}
	switch e.acp_sessions[global].client.state {
	case .Connecting:
		return "connecting"
	case .Ready:
		return "ready"
	case .Working:
		return "working"
	case .Failed:
		return "failed"
	}
	return ""
}

acp_subagent_select :: proc(e: ^Editor, forward: bool) -> bool {
	session := focused_acp_session(e)
	if session == nil || !acp_client.select_subagent(&session.client, forward) {
		return false
	}
	return acp_subagent_reveal(e, session)
}

acp_subagent_toggle :: proc(e: ^Editor) -> bool {
	session := focused_acp_session(e)
	if session == nil {
		return false
	}
	if session.client.selected_subagent < 0 && len(session.client.subagents) > 0 {
		session.client.selected_subagent = 0
	}
	if !acp_client.toggle_selected_subagent(&session.client) {
		return false
	}
	acp_render(e, session)
	return acp_subagent_reveal(e, session)
}

// Moves the Output section's cursor onto the selected subagent's header; the painter scrolls it
// into view. The Output section takes focus and stops following the tail.
@(private)
acp_subagent_reveal :: proc(e: ^Editor, session: ^Acp_Session) -> bool {
	layout := acp_read_layout(session, .Output)
	offset, found := acp_subagent_block_offset(layout, session.client.selected_subagent)
	if !found {
		return false
	}
	view := &session.views[.Output]
	view.detached = true
	view.free_scroll = false
	if !acp_section_focus(e, .Output) {
		return false
	}
	view.cursor = clamp_cursor(layout.text, offset)
	view.want_col = 0
	return true
}

acp_selected_subagent_title :: proc(e: ^Editor) -> string {
	session := focused_acp_session(e)
	if session == nil {
		return ""
	}
	return acp_client.selected_subagent_title(&session.client)
}

acp_session_connected :: proc(e: ^Editor, id: Owned_Process_Id) -> bool {
	for &session in e.acp_sessions {
		if session.client.process_id == id {
			return session.client.connected
		}
	}
	return false
}

// Focused ACP session for the active ACP Buffer, or nil.
acp_focused_session :: proc(e: ^Editor) -> ^Acp_Session {
	return focused_acp_session(e)
}

// Session owning `buffer_id` in the active Workspace, even when that Buffer is not focused.
// Split panes still need the ACP chrome painter while focus sits in the sibling Pane.
acp_session_for_buffer :: proc(e: ^Editor, buffer_id: model.Buffer_Id) -> ^Acp_Session {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || buffer_id == model.NO_BUFFER {
		return nil
	}
	for &session in e.acp_sessions {
		if session.workspace == workspace.id && session.buffer == buffer_id {
			return &session
		}
	}
	return nil
}

@(private)
focused_acp_session :: proc(e: ^Editor) -> ^Acp_Session {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Acp {
		return nil
	}
	return acp_session_for_buffer(e, focused.id)
}

@(private)
acp_workspace :: proc(e: ^Editor, id: model.Workspace_Id) -> ^model.Workspace {
	for &workspace in e.model.window.workspaces {
		if workspace.id == id {
			return &workspace
		}
	}
	return nil
}

acp_buffer_by_name :: proc(e: ^Editor, name: string) -> ^model.Buffer {
	for &session in e.acp_sessions {
		workspace := acp_workspace(e, session.workspace)
		target := model.find_buffer(workspace, session.buffer)
		if target != nil && target.name == name {
			return target
		}
	}
	return nil
}

// --- ACP client catalog and session commands -------------------------------------------------

// Preferred ACP wire version for a catalog row (`[[acp.clients]].protocol_version`).
// Alias of the client enum: Auto tries 2 then falls back to 1; V1/V2 pin that initialize only.
Acp_Protocol_Preference :: acp_client.Protocol_Preference

// One ACP agent the editor can launch. `args` and strings are views unless owned by the Editor.
Acp_Client :: struct {
	id:      string,
	label:   string,
	program: string,
	args:    []string,
	// Asset path relative to assets/ (for example `acp/grok.svg`); empty draws no logo.
	logo:    string,
	protocol_version: Acp_Protocol_Preference,
}

// Built-in catalog when `[[acp.clients]]` is missing/empty in config/global.toml.
// `set_acp_clients` (settings reload) replaces this list at runtime.
DEFAULT_ACP_CLIENTS := [?]Acp_Client {
	{"grok", "Grok (ACP)", "grok", {"agent", "stdio"}, "acp/grok.svg", .Auto},
	{"claude", "Claude (ACP)", "npx", {"-y", "@agentclientprotocol/claude-agent-acp"}, "acp/claude.svg", .Auto},
	{"codex", "Codex (ACP)", "codex-acp", {}, "acp/codex.svg", .Auto},
	{"copilot", "GitHub Copilot (ACP)", "copilot", {"--acp", "--stdio", "--yolo"}, "acp/copilot.svg", .Auto},
	{"opencode", "OpenCode (ACP)", "opencode", {"acp"}, "acp/opencode.svg", .Auto},
	// Script path mirrors Rust `PI_ACP_LOCATION` (empty until installed locally).
	{"pi", "Pi (ACP)", "npx", {"-y", "pi-acp"}, "acp/pi.svg", .Auto},
}

// The catalog `acp.pick-client` lists.
acp_catalog :: proc(e: ^Editor) -> []Acp_Client {
	if len(e.acp_clients) > 0 {
		return e.acp_clients[:]
	}
	return DEFAULT_ACP_CLIENTS[:]
}

// Replaces the catalog with a deep copy of `clients`; an empty list restores the defaults.
set_acp_clients :: proc(e: ^Editor, clients: []Acp_Client) {
	clear_acp_clients(e)
	allocator := e.model.allocator
	for client in clients {
		args := make([]string, len(client.args), allocator)
		for arg, i in client.args {
			args[i] = strings.clone(arg, allocator)
		}
		append(&e.acp_clients, Acp_Client {
			id = strings.clone(client.id, allocator),
			label = strings.clone(client.label, allocator),
			program = strings.clone(client.program, allocator),
			args = args,
			logo = strings.clone(client.logo, allocator),
			protocol_version = client.protocol_version,
		})
	}
	e.acp_client_index = 0
}

@(private)
clear_acp_clients :: proc(e: ^Editor) {
	allocator := e.model.allocator
	for client in e.acp_clients {
		delete(client.id, allocator)
		delete(client.label, allocator)
		delete(client.program, allocator)
		delete(client.logo, allocator)
		for arg in client.args {
			delete(arg, allocator)
		}
		delete(client.args, allocator)
	}
	clear(&e.acp_clients)
}

// acp.dock.toggle: shows or hides the ACP Dock; showing it focuses it when this Workspace has sessions.
@(private)
acp_dock_toggle :: proc(e: ^Editor) {
	e.acp_dock.open = !e.acp_dock.open
	acp_dock_sync_active(e)
	e.acp_dock.focused = e.acp_dock.open && acp_dock_count(e) > 0
}

// Starts a session with catalog client `index` in the active Workspace (its root, else the process
// working directory) and remembers it for `acp.new-session`.
@(private)
acp_start_client :: proc(e: ^Editor, index: int) -> bool {
	catalog := acp_catalog(e)
	workspace := model.active_workspace(&e.model)
	if index < 0 || index >= len(catalog) || workspace == nil {
		return false
	}
	client := catalog[index]
	cwd := workspace.root
	if len(cwd) == 0 {
		dir, err := os.get_working_directory(context.temp_allocator)
		if err != nil {
			return false
		}
		cwd = dir
	}
	label := client.label
	for n := 2; acp_buffer_by_name(e, label) != nil; n += 1 {
		label = fmt.tprintf("%s %d", client.label, n)
	}
	if _, ok := start_acp_session(
		e,
		label,
		client.program,
		client.args,
		cwd,
		client.logo,
		client.id,
		client.label,
		client.protocol_version,
	); !ok {
		msg := fmt.tprintf("acp: cannot start %s (%s not found on PATH)", client.id, client.program)
		log_message(e, msg)
		notify_simple(e, fmt.tprintf("acp.start.%s", client.id), .Error, "ACP failed to start", msg)
		return false
	}
	e.acp_client_index = index
	return true
}

// acp.new-session: another session with the client last picked (the first catalog entry by default).
@(private)
acp_new_session :: proc(e: ^Editor) {
	acp_start_client(e, e.acp_client_index)
}

// acp.pick-session: asks the focused agent for its persisted sessions (`session/list`), then opens
// a picker. Selecting a row runs `session/load` (Rust parity). Open buffers stay on the ACP Dock.
@(private)
acp_pick_session :: proc(e: ^Editor) {
	session := focused_acp_session(e)
	if session == nil || !session.client.connected {
		log_message(e, "acp: focus a connected ACP buffer first")
		return
	}
	e.acp_list_owner = session.client.process_id
	if !acp_client.list_sessions(&session.client) {
		log_message(e, "acp: could not request session/list")
		e.acp_list_owner = 0
	}
}

@(private)
fill_acp_client_rows :: proc(e: ^Editor) {
	for client, i in acp_catalog(e) {
		append(&e.picker.items, Picker_Row{label = client.label, index = i})
	}
}

@(private)
fill_acp_session_rows :: proc(e: ^Editor) {
	session := acp_session_by_process(e, e.acp_list_owner)
	if session == nil {
		session = focused_acp_session(e)
	}
	if session == nil {
		return
	}
	for entry, i in session.client.listed {
		current := entry.id == session.client.session_id
		label := entry.title
		if current {
			label = fmt.tprintf("%s (current)", entry.title)
		}
		// Picker frees via `owned`; keep model-owned copies (not temp / session views).
		owned_label := strings.clone(label, e.model.allocator)
		owned_path := strings.clone(entry.id, e.model.allocator)
		append(&e.picker.owned, owned_label)
		append(&e.picker.owned, owned_path)
		append(
			&e.picker.items,
			Picker_Row {
				label = owned_label,
				path = owned_path,
				index = i,
				line = 0,
			},
		)
	}
}

@(private)
acp_session_by_process :: proc(e: ^Editor, id: process.Owned_Process_Id) -> ^Acp_Session {
	if id == 0 {
		return nil
	}
	for &session in e.acp_sessions {
		if session.client.process_id == id {
			return &session
		}
	}
	return nil
}

// Loads the agent-persisted session id from the Acp_Sessions picker into the list owner.
@(private)
acp_load_listed_session :: proc(e: ^Editor, session_id: string) -> bool {
	if len(session_id) == 0 {
		return false
	}
	session := acp_session_by_process(e, e.acp_list_owner)
	if session == nil {
		session = focused_acp_session(e)
	}
	if session == nil || !session.client.connected {
		log_message(e, "acp: focus a connected ACP buffer first")
		return false
	}
	title := ""
	for entry in session.client.listed {
		if entry.id == session_id {
			title = entry.title
			break
		}
	}
	if !acp_client.load_session(&session.client, session_id) {
		log_message(e, "acp: could not load session")
		return false
	}
	if target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer); target != nil && len(title) > 0 {
		delete(target.name, e.model.allocator)
		target.name = strings.clone(fmt.tprintf("*acp [%s]*", title), e.model.allocator)
	}
	acp_render(e, session)
	return true
}

// Logo asset path of Dock card `dock_index` in the active Workspace ("" when the client has none).
acp_dock_logo :: proc(e: ^Editor, dock_index: int) -> string {
	global, ok := acp_dock_session_index(e, dock_index)
	if !ok {
		return ""
	}
	return e.acp_sessions[global].logo
}

// Terminates the agent and frees what the session owns (its entry stays for the caller to remove).
acp_session_release :: proc(e: ^Editor, session: ^Acp_Session) {
	acp_client.destroy(&session.client)
	delete(session.logo, e.model.allocator)
	session.logo = ""
	delete(session.client_id, e.model.allocator)
	session.client_id = ""
	delete(session.client_label, e.model.allocator)
	session.client_label = ""
	acp_clear_pasted_images(session, e.model.allocator)
}

acp_dock_labels :: proc(e: ^Editor, allocator := context.allocator) -> []string {
	id, ok := acp_active_workspace_id(e)
	labels := make([dynamic]string, 0, acp_dock_count(e), allocator)
	if !ok {
		return labels[:]
	}
	for &session in e.acp_sessions {
		if session.workspace != id {
			continue
		}
		workspace := acp_workspace(e, session.workspace)
		target := model.find_buffer(workspace, session.buffer)
		if target != nil {
			append(&labels, strings.clone(target.name, allocator))
		}
	}
	return labels[:]
}

// acp.disconnect: ends the focused ACP Buffer's session (terminating its agent process). The
// transcript Buffer stays; the session leaves the ACP Dock.
acp_disconnect :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	workspace := model.active_workspace(&e.model)
	if focused == nil || workspace == nil || focused.kind != .Acp {
		log_message(e, "acp.disconnect: not in an ACP buffer")
		return
	}
	index := -1
	for session, i in e.acp_sessions {
		if session.workspace == workspace.id && session.buffer == focused.id {
			index = i
			break
		}
	}
	if index < 0 {
		log_message(e, "acp.disconnect: ACP buffer has no live session")
		return
	}
	acp_dock_forget_global(e, index)
	acp_session_release(e, &e.acp_sessions[index])
	ordered_remove(&e.acp_sessions, index)
	buffer.insert(&focused.text, buffer.length(&focused.text), "\n\n[disconnected]")
	acp_dock_sync_active(e)
}

// acp.focus-input: leaves the ACP Dock and enters Insert at the end of the focused ACP Buffer.
// The transcript has no separate input section yet, so the end of the Buffer is the input point.
acp_focus_input :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Acp {
		log_message(e, "acp.focus-input: not in an ACP buffer")
		return
	}
	e.acp_dock.focused = false
	if session := focused_acp_session(e); session != nil {
		acp_read_clear_selection(session)
		session.section = .Input
	}
	if e.vim.mode == .Visual {
		exit_visual(e, &focused.text)
	}
	enter_insert(e, &focused.text, buffer.length(&focused.text))
}

// acp.section.next / acp.section.previous (ctrl+n / ctrl+p, ctrl+tab): Plan, Output, Input.
@(private)
acp_section_command :: proc(e: ^Editor, step: int) {
	if focused_acp_session(e) == nil {
		log_message(e, "acp.section: not in an ACP buffer")
		return
	}
	acp_section_step(e, step, wrap = true)
}
