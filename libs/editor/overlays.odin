package editor

import "clients:lsp_client"
import "core:strings"
import "libs:buffer"
import "libs:input"
import "libs:model"

// Autocomplete overlay state and the hover panel anchor. The Odin shell (libs/app) draws both from
// the read-only accessors below; nothing here allocates per frame.

// Rows the autocomplete list shows at once.
AUTOCOMPLETE_ROWS :: 8
// Most matches kept per filter pass (servers can answer with thousands).
AUTOCOMPLETE_MAX_MATCHES :: 400

Autocomplete_State :: struct {
	open:         bool,
	// A completion request is in flight; `autocomplete_poll` merges LSP when it answers.
	pending:      bool,
	buffer:       model.Buffer_Id,
	// Serial of the Lsp_Server the request went to.
	server:       int,
	// `lsp.completions_seq` when the request was sent.
	seen_seq:     int,
	// Byte offset where the word being completed starts.
	anchor:       int,
	selected:     int,
	scroll:       int,
	docs_focused: bool,
	// Merged multi-provider rows (owned strings).
	entries:      [dynamic]Autocomplete_Entry,
	// Buffer length, cursor and edit generation seen after the last input event.
	last_length:  int,
	last_cursor:  int,
	last_gen:     u64,
	last_buffer:  model.Buffer_Id,
}

// Where the hover was requested; moving the cursor or switching Buffers dismisses it.
Hover_Anchor :: struct {
	buffer: model.Buffer_Id,
	cursor: int,
}

// --- Dispatch -------------------------------------------------------------------------------

// Editor actions of the autocomplete and acp plugin commands added after the vim stubs.
@(private)
apply_overlay_action :: proc(e: ^Editor, action: Action) {
	#partial switch action {
	case .Autocomplete_Trigger:
		autocomplete_trigger(e)
	case .Autocomplete_Next:
		autocomplete_step(e, 1)
	case .Autocomplete_Previous:
		autocomplete_step(e, -1)
	case .Autocomplete_Accept:
		autocomplete_accept(e)
	case .Autocomplete_Cancel:
		autocomplete_close(e)
	case .Autocomplete_Docs:
		autocomplete_toggle_docs(e)
	case .Hover_Focus:
		hover_focus(e)
	case .Hover_Next:
		hover_cycle(e, 1)
	case .Hover_Previous:
		hover_cycle(e, -1)
	case .Acp_Disconnect:
		acp_disconnect(e)
	case .Acp_Focus_Input:
		acp_focus_input(e)
	case .Acp_Subagent_Toggle_Overlay:
		acp_subagent_toggle(e)
	case .Acp_Section_Next:
		acp_section_command(e, 1)
	case .Acp_Section_Previous:
		acp_section_command(e, -1)
	case .Acp_Permission_Approve:
		acp_permission_approve(e)
	case .Acp_Permission_Deny:
		acp_permission_deny(e)
	case .Acp_Cycle_Mode:
		acp_cycle_mode(e)
	case .Acp_Pick_Mode:
		acp_pick_option(e, .Acp_Modes)
	case .Acp_Pick_Model:
		acp_pick_option(e, .Acp_Models)
	case .Acp_Complete_Slash:
		acp_complete_slash(e)
	case .Dotnet_Open:
		dotnet_open(e)
	case .Dotnet_Refresh:
		dotnet_refresh(e)
	case .Dotnet_Search:
		dotnet_search_prompt(e)
	case .Dotnet_Add:
		dotnet_add(e)
	case .Dotnet_Update:
		dotnet_update(e)
	case .Dotnet_Delete:
		dotnet_delete(e)
	case .Dotnet_Activate:
		dotnet_activate(e)
	case .Issues_Open_Board:
		issues_open_board(e)
	case .Issues_Create:
		issues_create_prompt(e)
	case .Issues_Scan:
		issues_scan(e)
	case .Issues_Activate_Line:
		issues_activate_line(e)
	case .Issues_Capture_Focused:
		issues_capture_focused(e)
	case .Issues_Place:
		issues_place(e)
	case .Issues_Jump_Refs:
		issues_jump_refs(e)
	case .Issues_Open_From_Ref:
		issues_open_from_ref(e)
	case .Db_Connect:
		db_connect(e)
	case .Db_Open_Query:
		db_open_query(e)
	case .Db_Execute:
		db_execute(e)
	case .Db_Tables:
		db_tables(e)
	}
}

// --- Autocomplete ---------------------------------------------------------------------------

autocomplete_open :: proc(e: ^Editor) -> bool {
	return e.autocomplete.open
}

autocomplete_match_count :: proc(e: ^Editor) -> int {
	return len(e.autocomplete.entries)
}

// Label of the `i`-th visible match.
autocomplete_label :: proc(e: ^Editor, i: int) -> string {
	if entry, ok := autocomplete_entry(e, i); ok {
		return entry.label
	}
	return ""
}

// Detail (signature or type) of the `i`-th visible match; empty when none.
autocomplete_detail :: proc(e: ^Editor, i: int) -> string {
	if entry, ok := autocomplete_entry(e, i); ok {
		return entry.detail
	}
	return ""
}

autocomplete_selected :: proc(e: ^Editor) -> int {
	return e.autocomplete.selected
}

autocomplete_scroll :: proc(e: ^Editor) -> int {
	return e.autocomplete.scroll
}

// autocomplete.trigger: asks the language server for completions at the cursor; the list opens
// once the answer arrives (`autocomplete_poll`). Buffers with a plugin completion source use it only.
@(private)
autocomplete_trigger :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || e.vim.mode != .Insert {
		return
	}
	autocomplete_close(e)
	e.autocomplete.anchor = word_start(&focused.text)
	e.autocomplete.buffer = focused.id
	if plugin_completion_source(e, focused) == nil {
		_ = autocomplete_request(e, .Invoked, 0)
	}
	autocomplete_rebuild_entries(e, focused)
	e.autocomplete.open = len(e.autocomplete.entries) > 0 || e.autocomplete.pending
	if !e.autocomplete.open {
		log_message(e, "autocomplete: no suggestions")
	}
}

@(private)
autocomplete_toggle_docs :: proc(e: ^Editor) {
	if !e.autocomplete.open {
		return
	}
	e.autocomplete.docs_focused = !e.autocomplete.docs_focused
}

// Sends a completion request for the focused Buffer. Quiet: false when there is no ready server.
@(private)
autocomplete_request :: proc(e: ^Editor, trigger: lsp_client.Completion_Trigger, trigger_char: u8) -> bool {
	server, b, line, col := lsp_focused(e)
	if server == nil {
		return false
	}
	state := &e.autocomplete
	state.server = server.serial
	state.seen_seq = server.session.completions_seq
	if !lsp_client.request_completion(&server.session, b.path, line, col, trigger, trigger_char) {
		return false
	}
	state.pending = true
	state.buffer = b.id
	if !state.open {
		state.anchor = word_start(&b.text)
	}
	return true
}

// Applies a fresh completion answer: (re)filters and opens the list when anything matches. Runs
// from `lsp_poll` right after the session read the answer, before anything draws.
// Local providers (plugin sources) keep an open list with server == 0; only pending LSP waits need a server.
autocomplete_poll :: proc(e: ^Editor) {
	state := &e.autocomplete
	if !state.pending && !state.open {
		return
	}
	server := lsp_server_by_serial(e, state.server)
	if server == nil {
		if state.pending {
			autocomplete_close(e)
		}
		return
	}
	if server.session.completions_seq == state.seen_seq {
		return
	}
	state.seen_seq = server.session.completions_seq
	state.pending = false
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.id != state.buffer || e.vim.mode != .Insert {
		autocomplete_close(e)
		return
	}
	autocomplete_rebuild_entries(e, focused)
	state.open = len(state.entries) > 0
}

// After each input event: opens completion while typing an identifier or a server trigger
// character (`.`, `:`, …), keeps an open list filtered to the word at the cursor, asks again when
// the server said its list was incomplete, and closes when Insert ends or the cursor leaves the word.
autocomplete_after_input :: proc(e: ^Editor) {
	state := &e.autocomplete
	focused := model.focused_buffer(&e.model)
	plugin_source := plugin_completion_source(e, focused)
	completable := focused != nil && (focused.kind == .File || plugin_source != nil)
	if !completable || e.vim.mode != .Insert {
		if state.open || state.pending {
			autocomplete_close(e)
		}
		if focused != nil {
			autocomplete_remember(state, &focused.text)
			state.last_buffer = focused.id
		}
		return
	}
	b := &focused.text
	// One or more characters were just typed at the cursor (never on the first event after focus
	// moved here: the remembered sizes belong to another Buffer).
	same_buffer := focused.id == state.last_buffer
	typed :=
		same_buffer &&
		b.edit_gen != state.last_gen &&
		buffer.length(b) > state.last_length &&
		b.cursor > state.last_cursor
	moved := b.cursor != state.last_cursor || buffer.length(b) != state.last_length
	prev: u8 = 0
	if b.cursor > 0 {
		prev = buffer.byte_at(b, b.cursor - 1)
	}
	autocomplete_remember(state, b)
	state.last_buffer = focused.id
	if focused.id != state.buffer && (state.open || state.pending) {
		autocomplete_close(e)
	}
	session := focused_session(e)
	trigger_char := typed && lsp_client.is_completion_trigger(session, prev)

	if state.open || state.pending {
		if !moved {
			return
		}
		if trigger_char {
			// `foo.` / `a::`: a new member list starts after the trigger.
			autocomplete_close(e)
			e.autocomplete.anchor = word_start(b)
			e.autocomplete.buffer = focused.id
			_ = autocomplete_request(e, .Character, prev)
			autocomplete_rebuild_entries(e, focused)
			e.autocomplete.open = len(e.autocomplete.entries) > 0 || e.autocomplete.pending
			return
		}
		if b.cursor >= state.anchor && word_start(b) == state.anchor {
			if state.open {
				autocomplete_refilter(e, focused)
			}
			if typed && session != nil && session.completions_incomplete && !state.pending {
				autocomplete_request(e, .Incomplete, 0)
			} else if state.open && len(state.entries) == 0 && !state.pending {
				autocomplete_close(e)
			}
			return
		}
		// The cursor left the word being completed: start over for the word now at the cursor.
		autocomplete_close(e)
	}
	if !typed {
		return
	}
	clear_inline_ghost(e)
	if trigger_char || is_word_byte(prev) {
		e.autocomplete.anchor = word_start(b)
		e.autocomplete.buffer = focused.id
		// Plugin completions are local; never ask a language server.
		if plugin_source == nil {
			if trigger_char {
				_ = autocomplete_request(e, .Character, prev)
			} else {
				_ = autocomplete_request(e, .Invoked, 0)
			}
		}
		autocomplete_rebuild_entries(e, focused)
		e.autocomplete.open = len(e.autocomplete.entries) > 0 || e.autocomplete.pending
	}
	if !e.autocomplete.open {
		_ = request_inline_ghost(e)
	}
}

@(private)
autocomplete_remember :: proc(state: ^Autocomplete_State, b: ^buffer.Buffer) {
	state.last_length = buffer.length(b)
	state.last_cursor = b.cursor
	state.last_gen = b.edit_gen
}

autocomplete_close :: proc(e: ^Editor) {
	state := &e.autocomplete
	state.open = false
	state.pending = false
	state.docs_focused = false
	state.buffer = model.NO_BUFFER
	state.server = 0
	state.seen_seq = 0
	state.selected = 0
	state.scroll = 0
	clear_autocomplete_entries(e)
}

@(private)
autocomplete_step :: proc(e: ^Editor, delta: int) {
	state := &e.autocomplete
	count := len(state.entries)
	if !state.open || count == 0 {
		return
	}
	state.selected = (state.selected + delta + count) % count
	if state.selected < state.scroll {
		state.scroll = state.selected
	} else if state.selected >= state.scroll + AUTOCOMPLETE_ROWS {
		state.scroll = state.selected - AUTOCOMPLETE_ROWS + 1
	}
	autocomplete_resolve_selected(e)
}

@(private)
autocomplete_resolve_selected :: proc(e: ^Editor) {
	state := &e.autocomplete
	if !state.open || state.selected < 0 || state.selected >= len(state.entries) {
		return
	}
	entry := state.entries[state.selected]
	if entry.provider != .Lsp || entry.lsp_index < 0 {
		return
	}
	server := lsp_server_by_serial(e, state.server)
	if server == nil {
		return
	}
	_ = lsp_client.request_resolve_completion(&server.session, entry.lsp_index)
}

// autocomplete.accept: inserts the selected completion in place of the typed word and closes.
@(private)
autocomplete_accept :: proc(e: ^Editor) {
	state := &e.autocomplete
	if !state.open || state.selected < 0 || state.selected >= len(state.entries) {
		return
	}
	entry := state.entries[state.selected]
	// Clone fields before close frees the entry storage.
	insert := strings.clone(entry.insert_text, context.temp_allocator)
	has_edit := entry.has_edit
	edit_start := entry.edit_start
	edit_end := entry.edit_end
	provider := entry.provider
	label := strings.clone(entry.label, context.temp_allocator)
	autocomplete_close(e)
	if provider == .Snippets {
		// Prefer snippet accept path when label matches a snippet name.
		for snippet, i in snippet_matches(e) {
			if string(snippet.name) == label {
				_ = accept_snippet(e, i)
				return
			}
		}
	}
	accept_completion_text(e, insert, has_edit, edit_start, edit_end)
}

// Rebuilds merged provider entries for the current prefix.
@(private)
autocomplete_refilter :: proc(e: ^Editor, focused: ^model.Buffer) {
	autocomplete_rebuild_entries(e, focused)
	e.autocomplete.open = len(e.autocomplete.entries) > 0 || e.autocomplete.pending
}

// Chord bound at Autocomplete scope while the overlay is open (Insert only); wins over Workspace
// bindings such as ctrl+n and ctrl+y.
@(private)
autocomplete_binding :: proc(e: ^Editor, chord: input.Chord) -> (command: string, found: bool) {
	if !e.autocomplete.open || e.vim.mode != .Insert {
		return "", false
	}
	for binding in e.keymap {
		if binding.scope == .Autocomplete &&
		   .Insert in binding.modes &&
		   binding.n == 1 &&
		   chords_equal(binding.keys[0], chord) {
			return binding.command, true
		}
	}
	return "", false
}

// Chord bound at Hover scope while the overlay is open; wins over Workspace ctrl+p (picker.commands).
@(private)
hover_binding :: proc(e: ^Editor, chord: input.Chord) -> (command: string, found: bool) {
	if !e.hover_visible {
		return "", false
	}
	for binding in e.keymap {
		if binding.scope == .Hover &&
		   e.vim.mode in binding.modes &&
		   binding.n == 1 &&
		   chords_equal(binding.keys[0], chord) {
			return binding.command, true
		}
	}
	return "", false
}

// Offset where the identifier ending at the cursor starts.
@(private)
word_start :: proc(b: ^buffer.Buffer) -> int {
	start := b.cursor
	for start > 0 && is_word_byte(buffer.byte_at(b, start - 1)) {
		start -= 1
	}
	return start
}

@(private)
lower_ascii :: proc(ch: u8) -> u8 {
	return ch + ('a' - 'A') if ch >= 'A' && ch <= 'Z' else ch
}

// `prefix` must already be lower-case.
@(private)
has_prefix_fold :: proc(label: string, prefix: []u8) -> bool {
	if len(label) < len(prefix) {
		return false
	}
	for ch, i in prefix {
		if lower_ascii(label[i]) != ch {
			return false
		}
	}
	return true
}

@(private)
is_subsequence_fold :: proc(label: string, prefix: []u8) -> bool {
	at := 0
	for i in 0 ..< len(label) {
		if at < len(prefix) && lower_ascii(label[i]) == prefix[at] {
			at += 1
		}
	}
	return at == len(prefix)
}

// --- Hover ----------------------------------------------------------------------------------

// Dismisses the hover once the cursor moved or another Buffer took focus.
hover_after_input :: proc(e: ^Editor) {
	if !e.hover_visible && !e.hover_pending {
		return
	}
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.id != e.hover_anchor.buffer || focused.text.cursor != e.hover_anchor.cursor {
		hover_close(e)
	}
}