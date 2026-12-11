// Package editor is the editor engine: it owns the EditorModel and the Process Registry.
package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:unicode/utf8"
import "clients:lsp_client"
import "clients:rex_client"
import "libs:buffer"
import "libs:command_stream"
import "libs:host"
import "libs:input"
import "libs:markdown"
import "libs:model"
import "libs:settings"
import "libs:process"
import "libs:pty"
import "libs:syntax"
import "user:sdk"

SCRATCH_NAME :: "*scratch*"

Owned_Process_Id :: process.Owned_Process_Id

Editor :: struct {
	model:         model.EditorModel,
	vim:           Vim,
	// The text the last yank copied, tinted briefly (yank_flash.odin).
	yank_flash:    Yank_Flash,
	// The `/` / `?` search popup (buffer_search.odin).
	buffer_search: Buffer_Search,
	// Oil defaults for new listings and whether deletes go to the Recycle Bin (oil.odin).
	oil:           Oil_Options,
	// Resolved from the activated Plugin Packages by install_plugins; empty without them.
	keymap:        [dynamic]Binding,
	commands:      [dynamic]host.Registered_Command,
	hook_bindings: [dynamic]host.Registered_Hook_Binding,
	completion_sources: [dynamic]host.Registered_Completion_Source,
	hook_depth:    int,
	messages:      [dynamic]string,
	processes:     process.Process_Registry,
	stream:        command_stream.Stream,
	syntax:        syntax.Service,
	// Language Server Sessions (one per catalog id, root and Workspace) and attached Buffers.
	lsp_servers:     [dynamic]Lsp_Server,
	lsp_documents:   [dynamic]Lsp_Document,
	lsp_next_serial: int,
	picker:        Picker,
	// Browser Buffers' Pages and the requests for the App's WebView host.
	browser:       Browser_State,
	// Live ConPTY sessions (many Terminal buffers per Workspace).
	terminals:        [dynamic]pty.Terminal,
	// Live Rex terminal buffers (one Rex session per Workspace; many blocks).
	rex_terminals:    [dynamic]Rex_Terminal,
	// ConPTY program from settings (owned). Empty → platform default in open_terminal.
	terminal_program: string,
	terminal_args:    [dynamic]string,
	dock:          Dock,
	acp_sessions:  [dynamic]Acp_Session,
	acp_dock:      Acp_Dock,
	snippets:      []sdk.Snippet,
	// Snippet files loaded at run time, merged into `snippets` (snippet_files.odin).
	snippet_files: Snippet_Files,
	snippet:       Snippet_State,
	multicursor:   Multicursor_State,
	// The last build command run per Workspace (compile plugin).
	compile_last:  map[Workspace_Id]Compile_Entry,
	// rainbow_parens, show_paren, and markdown_pretty default to enabled; these record the toggles.
	rainbow_parens_off:  bool,
	show_paren_off:      bool,
	markdown_pretty_off: bool,
	// Shell polish from `[ui]` (toggles flip session state; config reload resets from file).
	ligatures:           bool,
	show_fps:            bool,
	golden_ratio_panes:  bool,
	// Script-owned Pretty style copied from the User Library (icons map owned here).
	markdown_pretty_cfg: markdown.Config,
	// Visible rows and scrolloff reported by the shell; each Buffer owns its `scroll_line`.
	viewport:           Viewport,
	// Mark List: normalized Project Workspace roots (owned), persisted to `marks_path` when set.
	marks:              [dynamic]string,
	marks_path:         string,
	// Directories scanned for git projects by `workspace.new` (owned).
	project_roots:      [dynamic]string,
	// How deep project discovery looks under each root (0: 4).
	project_depth:      int,
	// ACP client catalog override (owned); empty means DEFAULT_ACP_CLIENTS.
	acp_clients:        [dynamic]Acp_Client,
	// Catalog index `acp.new-session` starts; set by `acp.pick-client`.
	acp_client_index:   int,
	// Process id of the ACP session whose `session/list` result the Acp_Sessions picker shows.
	acp_list_owner:     process.Owned_Process_Id,
	quickfix:           Quickfix,
	// Navigation request awaiting its answer, and the last answer already handled.
	lsp_wanted:         lsp_client.Location_Kind,
	lsp_wanted_server:  int,
	lsp_seen:           int,
	// Pending jump into a fetched non-file URI (csharp:/ metadata, …).
	lsp_external_server: int,
	lsp_external_line:   int,
	lsp_external_col:    int,
	lsp_external_utf8:   bool,
	// Copilot-style ghost text (owned); no background worker — refresh from the session poll.
	inline_ghost:        string,
	inline_ghost_command: string,
	inline_ghost_server: int,
	inline_ghost_seq:    int,
	// Catalog ids already logged as missing this session (owned); avoids spam on open_file.
	lsp_missing_ids:    [dynamic]string,
	// Servers stopped with `lsp.stop` (owned ids): no autostart until `lsp.start`.
	lsp_stopped_ids:    [dynamic]string,
	hover_visible:        bool,
	hover_pending:        bool,
	hover_focused:        bool,
	hover_seen_seq:       int,
	hover_sig_seen_seq:   int,
	hover_server:         int,
	hover_anchor:         Hover_Anchor,
	// Current provider body (owned); kept in sync with hover_providers[index].
	hover_text:           string,
	hover_providers:      [dynamic]Hover_Provider_Content,
	hover_provider_index: int,
	// Last LSP / signature payloads (owned) used when rebuilding tabs.
	hover_lsp_text:       string,
	hover_signature_text: string,
	// Background project search and project scan.
	search:             Search_State,
	search_refilling:   bool,
	projects:           Project_Scan,
	// Theme picker preview and the theme switch the App applies next frame.
	themes:             Theme_State,
	// Statusline git branch, re-read every few seconds.
	branch_cache:       Branch_Cache,
	// Git status rows, diff Buffer and running push/pull.
	git:                Git_State,
	// Running `syntax.install-grammar`.
	grammar:            Grammar_Install,
	// Languages waiting to install after the current one (owned): syntax.update-grammars.
	grammar_queue:      [dynamic]string,
	// Running `lsp.install-server`.
	lsp_install:        Lsp_Install_State,
	// Running `dap.install-server`.
	dap_install:        Dap_Install_State,
	// Debug Adapter session and breakpoints.
	debug:              Debug_State,
	// `[langs]` from the config (owned ids).
	langs:              [dynamic]settings.Lang_Options,
	// Language Server action requests awaiting answers, and the pickers they fill.
	lsp_pending:        [dynamic]Lsp_Pending,
	lsp_action_rows:    [dynamic]Lsp_Action_Row,
	lsp_action_server:  int,
	lsp_symbol_rows:    [dynamic]Picker_Row,
	// Build whose output becomes quickfix entries when it exits.
	compile_watch:      Compile_Watch,
	// Dirty Buffer whose close was refused once; closing it again discards its edits.
	close_confirm:      Buffer_Ref,
	// Oil save that deletes entries, waiting for a second `:w` of the same text.
	oil_confirm:        Buffer_Ref,
	// Absolute paths from the last oil `yy`/`dd` (FS copy target for `p` in another listing).
	oil_yank:           [dynamic]Oil_Yank_Entry,
	// "+ Create New" from workspace.switch/new: next sole directory create runs `git init`.
	pending_workspace_create: bool,
	// "+ new worktree" oil flow: Esc on the typed directory line runs `git worktree add`.
	pending_worktree:         Pending_Worktree,
	// `workspace.clone` oil flow: Esc on the typed directory line runs `git clone`.
	pending_clone:            Pending_Clone,
	// Dot repeat and macro recording.
	recorder:           Recorder,
	registers:          Registers,
	// Visual lines when `:` was pressed (for `'<,'>`), and a `:qa` waiting for the app.
	ex_visual_first:    int,
	ex_visual_last:     int,
	quit_request:       Quit_Request,
	// ACP session (by process) whose permission request the picker shows.
	acp_permission_session: Owned_Process_Id,
	// ACP session (by process) whose modes, models or slash commands a picker lists.
	acp_picker_session: Owned_Process_Id,
	clipboard:          Clipboard,
	// Name of the last command run (a view of the registered command name).
	last_command:       string,
	autocomplete:       Autocomplete_State,
	// Toast stack (LSP load status, grammar misses, …).
	notifications:      Notification_Center,
	// NuGet package list/search rows (dotnet.odin).
	dotnet:             Dotnet_State,
	dotnet_prefix:      u8,
	// Issue board rows (issues.odin).
	issues:             Issues_State,
	// SQLite connection path (db.odin).
	db:                 Db_State,
	// Active one-line prompt (Line_Prompt pending).
	line_prompt:        Line_Prompt_Kind,
	line_prompt_label:  string,
	// Last icon font picked by `picker.open-icon-fonts` (owned).
	// Host-owned User Library reload (App). Nil when the editor has no host.
	reload_user_library:     proc(data: rawptr) -> bool,
	reload_user_library_ctx: rawptr,
	// After a successful user-library workspace compile: stage + hot-reload.
	hot_reload_after_compile:     proc(data: rawptr, workspace_root: string) -> bool,
	hot_reload_after_compile_ctx: rawptr,
}

SCRATCH_WELCOME :: "This buffer is for text that is not saved\nTo create a file, visit it with ‘CTRL .’ and enter text in its buffer."

// Boots with the Default Workspace and a focused Scratch Buffer in its Pane, in Normal mode.
init :: proc(e: ^Editor, allocator := context.allocator) {
	e^ = {}
	model.init(&e.model, allocator)
	process.init(&e.processes, allocator)
	workspace := model.active_workspace(&e.model)
	id := model.create_buffer(&e.model, workspace, SCRATCH_NAME, .Scratch)
	model.focus_buffer(workspace, id)
	e.oil = OIL_DEFAULTS
	e.ligatures = true
	e.show_fps = false
	e.golden_ratio_panes = true
}

// Fills the focused Scratch Buffer with the Rust-parity welcome text (cursor at start).
seed_scratch_welcome :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Scratch || focused.name != SCRATCH_NAME {
		return
	}
	buffer.load(&focused.text, SCRATCH_WELCOME)
	buffer.set_cursor(&focused.text, 0)
}

destroy :: proc(e: ^Editor) {
	quit(e)
	delete(e.keymap)
	delete(e.commands)
	delete(e.hook_bindings)
	delete(e.completion_sources)
	for message in e.messages {
		delete(message)
	}
	delete(e.messages)
	notifications_destroy(&e.notifications, e.model.allocator)
	clear_picker_rows(e)
	delete(e.picker.items)
	delete(e.picker.rows)
	delete(e.picker.owned)
	syntax.destroy(&e.syntax)
	lsp_destroy_all(e)
	delete(e.hover_text, e.model.allocator)
	delete(e.hover_lsp_text, e.model.allocator)
	delete(e.hover_signature_text, e.model.allocator)
	delete(e.inline_ghost, e.model.allocator)
	delete(e.inline_ghost_command, e.model.allocator)
	clear_hover_providers(e)
	delete(e.hover_providers)
	for id in e.lsp_missing_ids {
		delete(id, e.model.allocator)
	}
	delete(e.lsp_missing_ids)
	for id in e.lsp_stopped_ids {
		delete(id, e.model.allocator)
	}
	delete(e.lsp_stopped_ids)
	clear_autocomplete_entries(e)
	delete(e.autocomplete.entries)
	dotnet_state_destroy(e)
	issues_state_destroy(e)
	db_state_destroy(e)
	delete(e.line_prompt_label, e.model.allocator)
	for &session in e.acp_sessions {
		acp_session_release(e, &session)
	}
	delete(e.acp_sessions)
	destroy_commands_state(e)
	clear_pending_worktree(e)
	clear_pending_clone(e)
	delete(e.snippet.points)
	multicursor_clear(e)
	delete(e.multicursor.ranges)
	destroy_compile(e)
	delete(e.compile_watch.root, e.model.allocator)
	markdown.destroy_config(&e.markdown_pretty_cfg)
	lsp_actions_destroy(e)
	clear_lang_options(e)
	delete(e.langs)
	search_destroy(e)
	themes_destroy(e)
	branch_cache_destroy(e)
	git_state_destroy(e)
	grammar_destroy(e)
	lsp_install_destroy(e)
	dap_install_destroy(e)
	snippets_destroy(e)
	debug_destroy(e)
	browser_destroy(e)
	projects_destroy(e)
	process.destroy(&e.processes)
	destroy_all_terminals(e)
	delete(e.terminals)
	destroy_all_rex_terminals(e)
	delete(e.rex_terminals)
	rex_client.shutdown_writer()
	delete(e.terminal_program, e.model.allocator)
	set_terminal_args(e, {})
	delete(e.terminal_args)
	vim_destroy(e)
	recorder_destroy(e)
	registers_destroy(e)
	oil_yank_clear(e)
	delete(e.oil_yank)
	model.destroy(&e.model)
}

handle_input :: proc(e: ^Editor, event: input.Event) {
	record_before(e, event)
	multicursor_before(e)
	handle_input_event(e, event)
	multicursor_after(e)
	record_after(e)
}

@(private)
handle_input_event :: proc(e: ^Editor, event: input.Event) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	if focused.kind == .Terminal && focused_terminal(e) != nil && terminal_input(e, event) {
		return
	}
	if focused.kind == .Rex && focused_rex_terminal(e) != nil && rex_input(e, event) {
		return
	}
	if focused.kind == .Browser && browser_input(e, event) {
		return
	}
	minor := active_minor_mode(e, focused)
	before_len, before_cursor := buffer.length(&focused.text), focused.text.cursor
	before_id, before_gen := focused.id, focused.text.edit_gen
	defer browser_after_input(e, before_id, before_gen)
	acp_inline := e.picker.open && (e.picker.source == .Acp_Slash || e.picker.source == .Acp_File)
	switch ev in event {
	case input.Text:
		if e.picker.open && !acp_inline {
			// Picker filter must receive typed characters even when a KEY_DOWN also queued.
			e.vim.suppress_text = 0
			picker_append_query(e, ev.text)
			break
		}
		if consume_suppressed_text(e, ev.text) {
			break
		}
		// Acp_Slash / Acp_File are inline: keep typing into the ACP input while the picker is focused.
		if acp_inline {
			if session := acp_picker_target(e); session != nil {
				if target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer); target != nil {
					was_mode := e.vim.mode
					e.vim.mode = .Insert
					handle_text(e, &target.text, ev.text)
					e.vim.mode = was_mode if was_mode != .Insert else .Insert
					maybe_open_acp_input_completion(e)
					break
				}
			}
		}
		if e.vim.mode != .Insert {
			// `f`/`t`/`r`/search wait on TEXT; leader maps and motions use chords. Some platforms
			// only deliver TEXT_INPUT for Space/letters — route those through the chord path.
			if e.vim.pending_kind != .None {
				handle_text(e, &focused.text, ev.text)
			} else {
				handle_text_as_chords(e, ev.text, minor)
			}
		} else if minor == .None || minor == .Snippet || minor == .Multicursor || minor == .Oil {
			handle_text(e, &focused.text, ev.text)
		}
		maybe_open_acp_input_completion(e)
	case input.Chord:
		if ev.key == input.KEY_ESCAPE && ev.mods == {} {
			// Esc dismisses the hover panel (and still reaches Vim).
			hover_close(e)
		}
		if e.picker.open &&
		   ev.key == input.KEY_BACKSPACE &&
		   ev.mods == {} &&
		   !acp_inline {
			picker_backspace_query(e)
			break
		}
		if acp_inline &&
		   ev.key == input.KEY_BACKSPACE &&
		   ev.mods == {} {
			if session := acp_picker_target(e); session != nil {
				if target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer); target != nil {
					was_mode := e.vim.mode
					e.vim.mode = .Insert
					apply(e, &target.text, .Insert_Backspace)
					e.vim.mode = was_mode if was_mode != .Insert else .Insert
					maybe_open_acp_input_completion(e)
					break
				}
			}
		}
		if e.picker.open &&
		   ev.key == input.KEY_ESCAPE &&
		   ev.mods == {} {
			close_picker(e)
			break
		}
		if e.picker.open && ev.mods == {} {
			if ev.key == input.KEY_PAGEDOWN {
				picker_page(e, 1)
				break
			}
			if ev.key == input.KEY_PAGEUP {
				picker_page(e, -1)
				break
			}
		}
		// Filter pickers: printable KEY_DOWN must not run Workspace vim (`a`/`i`/`d`/…).
		// TEXT_INPUT alone updates the query (Rust overlay input). Ctrl/Alt chords still bind.
		if e.picker.open && !acp_inline {
			norm := normalize_chord(ev)
			if (norm.mods - {.Shift}) == {} && norm.key >= 0x20 && norm.key <= 0x7e {
				break
			}
		}
		handle_chord(e, ev, minor)
		if e.picker.open && picker_consumes_chord(e, normalize_chord(ev)) {
			e.vim.suppress_text = ev.mods == {} ? ev.key : 0
		}
	}
	// A command may have created Buffers or changed focus: re-resolve the focused Buffer.
	if focused = model.focused_buffer(&e.model); focused != nil {
		if e.snippet.active && focused.id == e.snippet.buffer {
			snippet_track_edit(e, &focused.text, before_len, before_cursor)
		}
		ensure_cursor_visible(e, focused)
		if e.vim.mode == .Visual {
			e.vim.last_visual = {
				valid    = true,
				text     = &focused.text,
				anchor   = e.vim.anchor,
				cursor   = focused.text.cursor,
				linewise = e.vim.visual_linewise,
				block    = e.vim.visual_block,
			}
		}
	}
	autocomplete_after_input(e)
	hover_after_input(e)
}

@(private)
consume_suppressed_text :: proc(e: ^Editor, text: string) -> bool {
	if e.vim.suppress_text == 0 || len(text) != 1 {
		return false
	}
	if rune(text[0]) != e.vim.suppress_text {
		return false
	}
	e.vim.suppress_text = 0
	return true
}

// Feeds each ASCII command character through the chord path (leader maps, motions, `a`/`i`, …).
// TEXT_INPUT alone is the chord — there is no follow-up echo to suppress.
@(private)
handle_text_as_chords :: proc(e: ^Editor, text: string, minor: Minor_Mode) {
	i := 0
	for i < len(text) {
		r, size := utf8.decode_rune_in_string(text[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			size = 1
		}
		i += size
		if r < 0x20 || r > 0x7e {
			continue
		}
		handle_chord(e, input.Chord{key = r}, minor)
	}
	e.vim.suppress_text = 0
}

// The Minor Mode claiming chords: Popup while it holds focus (or a Command Stream is focused),
// else a focused Dock, else none.
// Pane Terminal stays Workspace-scoped so Global Escape enters Normal. Popup Terminal uses
// Popup mode (ctrl+n cycles hosts); Escape is routed to Normal in Picker_Close.
active_minor_mode :: proc(e: ^Editor, focused: ^model.Buffer) -> Minor_Mode {
	if focused.kind == .Command_Stream ||
	   model.popup_focused(model.active_workspace(&e.model)) {
		return .Popup
	}
	if focused.kind == .Terminal || focused.kind == .Rex {
		return .None
	}
	if e.dock.focused {
		return .Workspace_Dock
	}
	if e.acp_dock.focused {
		return .Acp_Dock
	}
	if e.browser.dock.focused {
		return .Browser_Dock
	}
	if snippet_mode_valid(e, focused) {
		return .Snippet
	}
	if multicursor_valid(e, focused) {
		return .Multicursor
	}
	if focused.kind == .Directory {
		return .Oil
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

// Opens `path` into a File / Image / Pdf Buffer in the active Workspace and focuses it.
// An already-open path is refocused without reloading. False if the file cannot be read.
open_file :: proc(e: ^Editor, path: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if existing := model.find_path_buffer(workspace, path); existing != nil {
		return model.focus_buffer(workspace, existing.id)
	}
	if format, ok := image_format_for_path(path); ok {
		return open_image_file(e, path, format)
	}
	if is_pdf_path(path) {
		return open_pdf_file(e, path)
	}
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return false
	}
	id := model.create_buffer(&e.model, workspace, filepath.base(path), .File)
	b := model.find_buffer(workspace, id)
	b.path = strings.clone(path, e.model.allocator)
	load_file_buffer(b, string(data))
	if language, found := syntax.language_for_path(&e.syntax, path); found {
		b.language = language
		refresh_highlight(e, b)
		key := fmt.tprintf("syntax.%s", language)
		if !b.highlight_active && !notification_has_key(e, key) {
			err := syntax.language_error(&e.syntax, language)
			detail := "grammar missing or failed to load"
			if err != .None {
				detail = fmt.tprintf("%v", err)
			}
			notify_simple(e, key, .Warning, fmt.tprintf("No highlight: %s", language), detail)
		}
	}
	refresh_git_fringe(e, b)
	// Drop half-typed Vim commands so a pending `/` or `f` from the previous Buffer cannot
	// swallow typing in the newly focused File Buffer.
	reset_vim_pending(e)
	if !model.focus_buffer(workspace, id) {
		return false
	}
	lsp_attach_focused(e, force = false)
	return true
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

// Destroys the live Command Stream Buffer (Rust streamed CloseBuffer). Overlay hosts drop it too.
@(private)
close_transient_stream :: proc(e: ^Editor) {
	if !e.stream.open {
		return
	}
	workspace := model.active_workspace(&e.model)
	id := e.stream.buffer
	e.stream = {}
	if workspace == nil || id == model.NO_BUFFER {
		return
	}
	fallback := model.NO_BUFFER
	if pane := model.active_pane(workspace); pane != nil && pane.buffer != id {
		fallback = pane.buffer
	}
	if fallback == model.NO_BUFFER {
		for &b in workspace.buffers {
			if b.id != id && b.kind != .Picker && b.kind != .Command_Stream {
				fallback = b.id
				break
			}
		}
	}
	if fallback == model.NO_BUFFER {
		fallback = model.create_buffer(&e.model, workspace, SCRATCH_NAME, .Scratch)
	}
	_ = model.remove_buffer(&e.model, workspace, id, fallback)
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

owned_process_exit_code :: proc(e: ^Editor, id: Owned_Process_Id) -> (code: int, ok: bool) {
	_, exited, exit_code, found := process.query(&e.processes, id)
	return exit_code, found && exited
}

owned_process_completed :: proc(e: ^Editor, id: Owned_Process_Id, exit_code: int) -> bool {
	_, exited, code, ok := process.query(&e.processes, id)
	return ok && exited && code == exit_code
}

// Pulls live Command Stream and terminal output into their Buffers.
poll_streams :: proc(e: ^Editor) {
	// Syntax and git fringe follow the focused Buffer once per frame (not per input event), so a
	// burst of typed characters costs one rebuild. Both skip when the text did not change.
	if focused := model.focused_buffer(&e.model); focused != nil {
		refresh_highlight(e, focused)
		refresh_git_fringe(e, focused)
	}
	lsp_poll(e)
	poll_acp(e)
	poll_terminal(e)
	poll_rex_terminals(e)
	poll_command_stream(e)
	compile_watch_poll(e)
	search_poll(e)
	project_scan_tick(e)
	project_scan_poll(e)
	theme_preview_poll(e)
	prune_syntax_documents(e)
	git_remote_poll(e)
	grammar_install_poll(e)
	lsp_install_poll(e)
	dap_install_poll(e)
	debug_poll(e)
	_ = notifications_prune(e)
}

// Appends new Command Stream output to its Buffer.
@(private)
poll_command_stream :: proc(e: ^Editor) {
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
	if focused != nil && focused.kind == .Directory {
		return oil_save(e, focused)
	}
	if focused == nil || focused.kind != .File {
		return false
	}
	if !write_file_buffer(focused) {
		log_message(e, strings.concatenate({"save: cannot write ", focused.path}, context.temp_allocator))
		return false
	}
	if git_commit_saved(e, focused) {
		return true
	}
	refresh_git_observables(e, focused)
	lsp_saved(e, focused)
	lsp_format_on_save(e, focused)
	return true
}
