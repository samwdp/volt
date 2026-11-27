// Package editor is the editor engine: it owns the EditorModel and the Process Registry.
package editor

import "core:os"
import "core:path/filepath"
import "core:strings"
import "clients:acp_client"
import "clients:lsp_client"
import "libs:buffer"
import "libs:command_stream"
import "libs:host"
import "libs:input"
import "libs:model"
import "libs:process"
import "libs:pty"
import "libs:syntax"
import "user:sdk"

SCRATCH_NAME :: "*scratch*"

Owned_Process_Id :: process.Owned_Process_Id

Editor :: struct {
	model:         model.EditorModel,
	vim:           Vim,
	// Resolved from the activated Plugin Packages by install_plugins; empty without them.
	keymap:        [dynamic]Binding,
	commands:      [dynamic]host.Registered_Command,
	hook_bindings: [dynamic]host.Registered_Hook_Binding,
	hook_depth:    int,
	messages:      [dynamic]string,
	processes:     process.Process_Registry,
	stream:        command_stream.Stream,
	syntax:        syntax.Service,
	lsp:           lsp_client.Session,
	picker:        Picker,
	terminal:      pty.Terminal,
	dock:          Dock,
	acp_sessions:  [dynamic]Acp_Session,
	acp_dock:      Acp_Dock,
	snippets:      []sdk.Snippet,
	snippet:       Snippet_State,
	multicursor:   Multicursor_State,
	// The last build command run per Workspace (compile plugin).
	compile_last:  map[Workspace_Id]Compile_Entry,
	// rainbow_parens and show_paren default to enabled; these record the toggles.
	rainbow_parens_off: bool,
	show_paren_off:     bool,
}

// Boots with the Default Workspace and a focused Scratch Buffer in its Pane, in Normal mode.
init :: proc(e: ^Editor, allocator := context.allocator) {
	e^ = {}
	model.init(&e.model, allocator)
	process.init(&e.processes, allocator)
	workspace := model.active_workspace(&e.model)
	id := model.create_buffer(&e.model, workspace, SCRATCH_NAME, .Scratch)
	model.focus_buffer(workspace, id)
}

destroy :: proc(e: ^Editor) {
	quit(e)
	delete(e.keymap)
	delete(e.commands)
	delete(e.hook_bindings)
	for message in e.messages {
		delete(message)
	}
	delete(e.messages)
	delete(e.picker.rows)
	clear_picker_rows(e)
	delete(e.picker.owned)
	syntax.destroy(&e.syntax)
	lsp_client.destroy(&e.lsp)
	for &session in e.acp_sessions {
		acp_client.destroy(&session.client)
	}
	delete(e.acp_sessions)
	delete(e.snippet.points)
	multicursor_clear(e)
	delete(e.multicursor.ranges)
	destroy_compile(e)
	process.destroy(&e.processes)
	model.destroy(&e.model)
}

handle_input :: proc(e: ^Editor, event: input.Event) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	if focused.kind == .Terminal && focused.id == e.terminal.buffer && terminal_input(e, event) {
		return
	}
	minor := active_minor_mode(e, focused)
	before_len, before_cursor := buffer.length(&focused.text), focused.text.cursor
	switch ev in event {
	case input.Text:
		if minor == .None || minor == .Snippet || minor == .Multicursor {
			handle_text(e, &focused.text, ev.text)
		}
	case input.Chord:
		handle_chord(e, ev, minor)
	}
	// A command may have created Buffers or changed focus: re-resolve the focused Buffer.
	if focused = model.focused_buffer(&e.model); focused != nil {
		if e.snippet.active && focused.id == e.snippet.buffer {
			snippet_track_edit(e, &focused.text, before_len, before_cursor)
		}
		refresh_highlight(e, focused)
		refresh_git_fringe(e, focused)
	}
}

// The Minor Mode claiming chords: Popup while it holds focus (or a Command Stream is focused),
// else a focused Dock, else none.
active_minor_mode :: proc(e: ^Editor, focused: ^model.Buffer) -> Minor_Mode {
	if focused.kind == .Command_Stream ||
	   focused.kind == .Terminal ||
	   model.popup_focused(model.active_workspace(&e.model)) {
		return .Popup
	}
	if e.dock.focused {
		return .Workspace_Dock
	}
	if e.acp_dock.focused {
		return .Acp_Dock
	}
	if snippet_mode_valid(e, focused) {
		return .Snippet
	}
	if multicursor_valid(e, focused) {
		return .Multicursor
	}
	return .None
}

focused_buffer :: proc(e: ^Editor) -> ^model.Buffer {
	return model.focused_buffer(&e.model)
}

mode :: proc(e: ^Editor) -> Mode {
	return e.vim.mode
}

// Zero-based line and byte column of the cursor in the focused Buffer.
cursor :: proc(e: ^Editor) -> (line, col: int, ok: bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return 0, 0, false
	}
	line, col = buffer.line_col(&focused.text, focused.text.cursor)
	return line, col, true
}

// Byte range [start, end) of the Visual selection in the focused Buffer; ok is false outside Visual.
visual_selection :: proc(e: ^Editor) -> (start, end: int, ok: bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return 0, 0, false
	}
	return selection(e, &focused.text)
}

// True when the focused Buffer lives in the Default Workspace.
focus_in_default_workspace :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	return workspace != nil && workspace.is_default && model.focused_buffer(&e.model) != nil
}

// Opens `path` into a File Buffer in the active Workspace and focuses it.
// An already-open path is refocused without reloading. False if the file cannot be read.
open_file :: proc(e: ^Editor, path: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if existing := model.find_file_buffer(workspace, path); existing != nil {
		return model.focus_buffer(workspace, existing.id)
	}
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return false
	}
	id := model.create_buffer(&e.model, workspace, filepath.base(path), .File)
	b := model.find_buffer(workspace, id)
	b.path = strings.clone(path, e.model.allocator)
	buffer.load(&b.text, string(data))
	if language, found := syntax.language_for_path(&e.syntax, path); found {
		b.language = language
		refresh_highlight(e, b)
	}
	refresh_git_fringe(e, b)
	return model.focus_buffer(workspace, id)
}

// Process Launch of an External Command. Focuses a Command Stream Popup on the output.
launch_external_command :: proc(
	e: ^Editor,
	program: string,
	args: []string,
	cwd := "",
) -> (
	id: Owned_Process_Id,
	ok: bool,
) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return 0, false
	}
	id = process.launch(&e.processes, {
		program = program,
		args = args,
		workspace = process.Workspace_Tag(int(workspace.id)),
		cwd = cwd,
	}) or_return

	label := command_label(program, args)
	defer delete(label)
	name := strings.concatenate({"*", label, "*"})
	defer delete(name)
	buffer_id := model.create_buffer(&e.model, workspace, name, .Command_Stream)
	if !model.open_popup(&e.model, workspace, label, buffer_id) {
		return 0, false
	}
	e.stream = {
		open = true,
		process = id,
		buffer = buffer_id,
	}
	return id, true
}

popup_focused :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	return model.popup_focused(workspace)
}

owned_process_running :: proc(e: ^Editor, id: Owned_Process_Id) -> bool {
	running, exited, _, ok := process.query(&e.processes, id)
	return ok && running && !exited
}

owned_process_exited :: proc(e: ^Editor, id: Owned_Process_Id) -> bool {
	_, exited, _, ok := process.query(&e.processes, id)
	return ok && exited
}

owned_process_completed :: proc(e: ^Editor, id: Owned_Process_Id, exit_code: int) -> bool {
	_, exited, code, ok := process.query(&e.processes, id)
	return ok && exited && code == exit_code
}

// Pulls live Command Stream and terminal output into their Buffers.
poll_streams :: proc(e: ^Editor) {
	lsp_client.poll(&e.lsp)
	poll_acp(e)
	poll_terminal(e)
	if !e.stream.open {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	stream_buffer := model.find_buffer(workspace, e.stream.buffer)
	if stream_buffer == nil {
		return
	}
	command_stream.poll(&e.processes, e.stream, &stream_buffer.text)
}

// Starts a Language Server Session as an Owned Process in the Process Registry.
start_language_server :: proc(
	e: ^Editor,
	program: string,
	args: []string,
	source_path: string,
) -> (
	Owned_Process_Id,
	bool,
) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return 0, false
	}
	lsp_client.destroy(&e.lsp)
	session, ok := lsp_client.start(
		&e.processes,
		program,
		args,
		source_path,
		process.Workspace_Tag(int(workspace.id)),
		e.model.allocator,
	)
	if !ok {
		return 0, false
	}
	e.lsp = session
	return e.lsp.process_id, true
}

diagnostics :: proc(e: ^Editor) -> []lsp_client.Diagnostic {
	return e.lsp.diagnostics[:]
}

request_completion :: proc(e: ^Editor) -> bool {
	return lsp_client.request_completion(&e.lsp)
}

completions :: proc(e: ^Editor) -> []lsp_client.Completion {
	return e.lsp.completions[:]
}

accept_completion :: proc(e: ^Editor, index: int) -> bool {
	focused := model.focused_buffer(&e.model)
	if focused == nil || index < 0 || index >= len(e.lsp.completions) {
		return false
	}
	item := e.lsp.completions[index]
	start := focused.text.cursor
	for start > 0 {
		ch := buffer.byte_at(&focused.text, start - 1)
		if !(ch == '_' || ch >= 'a' && ch <= 'z' || ch >= 'A' && ch <= 'Z' || ch >= '0' && ch <= '9') {
			break
		}
		start -= 1
	}
	buffer.delete_range(&focused.text, start, focused.text.cursor) or_return
	return buffer.insert(&focused.text, start, item.insert_text)
}

request_hover :: proc(e: ^Editor) -> bool {
	return lsp_client.request_hover(&e.lsp)
}

hover :: proc(e: ^Editor) -> string {
	return e.lsp.hover
}

@(private)
command_label :: proc(program: string, args: []string) -> string {
	b := strings.builder_make()
	strings.write_string(&b, program)
	for arg in args {
		strings.write_byte(&b, ' ')
		strings.write_string(&b, arg)
	}
	label := strings.clone(strings.to_string(b))
	strings.builder_destroy(&b)
	return label
}

// Writes the focused File Buffer back to its path. False for non-File Buffers or write errors.
save_focused :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .File {
		return false
	}
	contents := buffer.contents(&focused.text, context.temp_allocator)
	if os.write_entire_file(focused.path, contents) != nil {
		return false
	}
	refresh_git_observables(e, focused)
	return true
}
