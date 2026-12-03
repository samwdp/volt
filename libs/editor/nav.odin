package editor

import "core:slice"
import "core:strings"
import "clients:lsp_client"
import "libs:buffer"
import "libs:model"

// Language Server navigation (definition, references, implementation, diagnostics), hover, the
// quickfix list and jumping to a location.

LSP_NO_SESSION :: "lsp: no language server session"
LSP_STARTING :: "lsp: language server is still starting"
QUICKFIX_EMPTY :: "quickfix list is empty"

Quickfix_Entry :: struct {
	// Owned.
	path:   string,
	line:   int,
	col:    int,
	marked: bool,
	// Owned; the diagnostic or match text shown in the list (may be empty).
	text:   string,
}

Quickfix :: struct {
	entries: [dynamic]Quickfix_Entry,
	// Index of the entry last jumped to; meaningful once `active`.
	index:   int,
	active:  bool,
	title:   string,
}

// --- Jumping --------------------------------------------------------------------------------

// Focuses the File Buffer for `path` (opening it if needed) and puts the cursor at the zero-based
// `line` and byte `col`. False if the file cannot be opened.
open_location :: proc(e: ^Editor, path: string, line, col: int) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(path) == 0 {
		return false
	}
	found := model.NO_BUFFER
	for &b in workspace.buffers {
		if b.kind == .File && paths_equal(b.path, path) {
			found = b.id
			break
		}
	}
	if found != model.NO_BUFFER {
		model.focus_buffer(workspace, found)
		reset_vim_pending(e)
	} else if !open_file(e, path) {
		return false
	}
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return false
	}
	b := &focused.text
	start := buffer.offset_of_line(b, line)
	if start < 0 {
		start = buffer.offset_of_line(b, buffer.line_count(b) - 1)
	}
	offset := min(start + max(col, 0), buffer.line_end(b, start))
	move_to(e, b, clamp_to_mode(e, b, offset))
	ensure_cursor_visible(e, focused)
	return true
}

// --- Language Server ------------------------------------------------------------------------

// Whether the focused Buffer is attached to an initialized Language Server Session.
lsp_ready :: proc(e: ^Editor) -> bool {
	session := focused_session(e)
	return session != nil && lsp_client.ready(session)
}

@(private)
lsp_request_locations :: proc(e: ^Editor, kind: lsp_client.Location_Kind) {
	server, b, line, col := lsp_focused(e)
	if server == nil {
		log_message(e, lsp_unavailable_message(e))
		return
	}
	e.lsp_wanted = kind
	e.lsp_wanted_server = server.serial
	e.lsp_seen = server.session.locations_seq
	if !lsp_client.request_locations(&server.session, kind, b.path, line, col) {
		e.lsp_wanted = .None
		log_message(e, "lsp: request failed")
	}
}

@(private)
location_kind_name :: proc(kind: lsp_client.Location_Kind) -> string {
	switch kind {
	case .Definition:
		return "definition"
	case .References:
		return "references"
	case .Implementation:
		return "implementation"
	case .None:
	}
	return ""
}

// Acts on a fresh navigation answer: one location jumps there; several fill the quickfix list and
// open it; none logs. Runs from `lsp_poll`.
@(private)
lsp_handle_locations :: proc(e: ^Editor) {
	if e.lsp_wanted == .None {
		return
	}
	server := lsp_server_by_serial(e, e.lsp_wanted_server)
	if server == nil {
		e.lsp_wanted = .None
		return
	}
	session := &server.session
	if session.locations_seq == e.lsp_seen || session.locations_kind != e.lsp_wanted {
		return
	}
	e.lsp_seen = session.locations_seq
	kind := e.lsp_wanted
	e.lsp_wanted = .None
	name := location_kind_name(kind)
	if len(session.locations) == 0 {
		log_message(e, strings.concatenate({"lsp: no ", name, " found"}, context.temp_allocator))
		return
	}
	// Copy out: opening a file attaches it and may grow the server list.
	utf8_positions := session.utf8_positions
	locations := make([]lsp_client.Location, len(session.locations), context.temp_allocator)
	for loc, i in session.locations {
		locations[i] = {uri = strings.clone(loc.uri, context.temp_allocator), line = loc.line, col = loc.col}
	}
	if kind == .Definition || len(locations) == 1 {
		if !lsp_open_location_uri(e, server, locations[0].uri, locations[0].line, locations[0].col, utf8_positions) {
			log_message(e, strings.concatenate({"lsp: cannot open ", locations[0].uri}, context.temp_allocator))
		}
		return
	}
	quickfix_clear(e)
	e.quickfix.title = strings.clone(name, e.model.allocator)
	for location in locations {
		path := lsp_client.uri_to_path(location.uri, context.temp_allocator)
		if !strings.has_prefix(location.uri, "file:") && len(path) == 0 {
			path = location.uri
		}
		quickfix_add(e, path, location.line, location.col)
	}
	quickfix_open(e)
}

// file:// opens on disk; csharp:/ and other schemes fetch text through the session first.
@(private)
lsp_open_location_uri :: proc(
	e: ^Editor,
	server: ^Lsp_Server,
	uri: string,
	line, col: int,
	utf8_positions: bool,
) -> bool {
	if strings.has_prefix(uri, "file:") || (!strings.contains(uri, ":/") && !strings.contains(uri, ":\\")) {
		path := lsp_client.uri_to_path(uri, context.temp_allocator)
		return lsp_open_location(e, path, line, col, utf8_positions)
	}
	e.lsp_external_line = line
	e.lsp_external_col = col
	e.lsp_external_utf8 = utf8_positions
	e.lsp_external_server = server.serial
	return lsp_client.request_external_document(&server.session, uri)
}

// Opens `path` at a server position, converting the column from UTF-16 when needed.
@(private)
lsp_open_location :: proc(e: ^Editor, path: string, line, col: int, utf8_positions: bool) -> bool {
	if !open_location(e, path, line, 0) {
		return false
	}
	if utf8_positions || col == 0 {
		return open_location(e, path, line, col)
	}
	focused := model.focused_buffer(&e.model)
	start := buffer.offset_of_line(&focused.text, line)
	if start < 0 {
		return true
	}
	text, _ := buffer.text_slice(&focused.text, start, buffer.line_end(&focused.text, start), context.temp_allocator)
	return open_location(e, path, line, lsp_client.utf16_to_byte(text, col))
}

// hover.toggle: hides the hover, or shows diagnostics under the cursor and requests the server's
// hover; the panel opens as soon as there is something to show.
@(private)
hover_toggle :: proc(e: ^Editor) {
	if e.hover_visible || e.hover_pending {
		hover_close(e)
		return
	}
	hover_request(e, show_now = true)
}

@(private)
hover_close :: proc(e: ^Editor) {
	e.hover_visible = false
	e.hover_pending = false
	e.hover_focused = false
	clear_hover_providers(e)
	delete(e.hover_text, e.model.allocator)
	e.hover_text = ""
	delete(e.hover_lsp_text, e.model.allocator)
	e.hover_lsp_text = ""
	delete(e.hover_signature_text, e.model.allocator)
	e.hover_signature_text = ""
}

// Diagnostics / calculator / token tabs show at once; LSP + signature merge in via `hover_poll`.
@(private)
hover_request :: proc(e: ^Editor, show_now: bool) -> bool {
	hover_close(e)
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return false
	}
	e.hover_anchor = Hover_Anchor{buffer = focused.id, cursor = focused.text.cursor}
	server, b, line, col := lsp_focused(e)
	if server != nil {
		e.hover_server = server.serial
		e.hover_seen_seq = server.session.hover_seq
		e.hover_sig_seen_seq = server.session.signature_seq
		requested := false
		if lsp_client.request_hover(&server.session, b.path, line, col) {
			requested = true
		}
		sig_line, sig_col := hover_signature_point(b, line, col)
		if lsp_client.request_signature_help(&server.session, b.path, sig_line, sig_col) {
			requested = true
		}
		e.hover_pending = requested
	}
	// Rebuild after pending is set so Diagnostics is not the default tab while we wait on LSP.
	hover_rebuild_providers(e, focused, "", "")
	hover_sync_text(e)
	if show_now && len(e.hover_providers) > 0 {
		e.hover_visible = true
	}
	if server == nil && len(e.hover_providers) == 0 {
		log_message(e, lsp_unavailable_message(e))
		return false
	}
	if len(e.hover_providers) > 0 {
		e.hover_visible = true
	}
	return e.hover_pending || e.hover_visible
}

@(private)
hover_signature_point :: proc(b: ^model.Buffer, line, col: int) -> (sig_line, sig_col: int) {
	sig_line, sig_col = line, col
	// If on an identifier, point just after the following `(` when present (Rust parity).
	start := buffer.offset_of_line(&b.text, line)
	end := buffer.line_end(&b.text, start)
	text, ok := buffer.text_slice(&b.text, start, end, context.temp_allocator)
	if !ok {
		return
	}
	i := min(col, len(text))
	for i < len(text) && (is_word_byte(text[i]) || text[i] == ':') {
		i += 1
	}
	for i < len(text) && text[i] == ' ' {
		i += 1
	}
	if i < len(text) && text[i] == '(' {
		sig_col = i + 1
	}
	return
}

severity_label :: proc(s: lsp_client.Severity) -> string {
	switch s {
	case .Error, .None:
		return "error"
	case .Warning:
		return "warning"
	case .Information:
		return "info"
	case .Hint:
		return "hint"
	}
	return "error"
}

// Picker order: Error, Warning, Info, Hint (Rust `lsp_diagnostic_severity_rank`).
@(private)
diagnostic_severity_rank :: proc(s: lsp_client.Severity) -> int {
	switch s {
	case .Error, .None:
		return 0
	case .Warning:
		return 1
	case .Information:
		return 2
	case .Hint:
		return 3
	}
	return 0
}

// Merges LSP hover / signature answers into provider tabs. Called from `lsp_poll`.
@(private)
hover_poll :: proc(e: ^Editor) {
	if !e.hover_pending && !e.hover_visible {
		return
	}
	server := lsp_server_by_serial(e, e.hover_server)
	if server == nil {
		e.hover_pending = false
		return
	}
	hover_changed := server.session.hover_seq != e.hover_seen_seq
	sig_changed := server.session.signature_seq != e.hover_sig_seen_seq
	if !hover_changed && !sig_changed {
		return
	}
	if hover_changed {
		e.hover_seen_seq = server.session.hover_seq
		delete(e.hover_lsp_text, e.model.allocator)
		e.hover_lsp_text = strings.clone(server.session.hover, e.model.allocator)
	}
	if sig_changed {
		e.hover_sig_seen_seq = server.session.signature_seq
		delete(e.hover_signature_text, e.model.allocator)
		e.hover_signature_text = strings.clone(server.session.signature, e.model.allocator)
	}
	// Signature can land first; keep pending until hover answers so the LSP tab can still win.
	// If no hover request is in flight (hover_id==0), signature alone clears pending.
	if hover_changed || server.session.hover_id == 0 {
		e.hover_pending = false
	}
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.id != e.hover_anchor.buffer {
		return
	}
	hover_rebuild_providers(e, focused, e.hover_lsp_text, e.hover_signature_text)
	hover_sync_text(e)
	e.hover_visible = len(e.hover_providers) > 0
	if !e.hover_visible && !e.hover_pending {
		log_message(e, "hover: nothing under the cursor")
	}
}

// Whether the hover overlay is showing. The text is `hover`; libs/app draws the panel at the cursor.
hover_visible :: proc(e: ^Editor) -> bool {
	return e.hover_visible
}

// Fills the Diagnostics picker from the active Workspace's servers only (never other Workspaces).
// Sorted Error→Warning→Info→Hint, then path, line, column, message (Rust diagnostics picker).
@(private)
fill_diagnostic_rows :: proc(e: ^Editor) {
	Row :: struct {
		label, icon, path: string,
		line, col, rank:   int,
		path_key:          string,
		message_key:       string,
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	rows := make([dynamic]Row, context.temp_allocator)
	for &server in e.lsp_servers {
		if server.workspace != workspace.id {
			continue
		}
		for d in server.session.diagnostics {
			path := picker_own(e, lsp_client.uri_to_path(d.uri, context.temp_allocator))
			// Drop publishDiagnostics that escaped this Workspace's root (e.g. ols on a sibling tree).
			if len(workspace.root) > 0 &&
			   !paths_equal(path, workspace.root) &&
			   !path_under(path, workspace.root) {
				continue
			}
			label := picker_own_printf(
				e,
				"%s:%d:%d %s: %s",
				path_base(path),
				d.line + 1,
				d.start + 1,
				severity_label(d.severity),
				d.message,
			)
			append(
				&rows,
				Row {
					label = label,
					icon = oil_file_icon(path),
					path = path,
					line = d.line,
					col = d.start,
					rank = diagnostic_severity_rank(d.severity),
					path_key = strings.to_lower(path, context.temp_allocator),
					message_key = strings.to_lower(d.message, context.temp_allocator),
				},
			)
		}
	}
	slice.sort_by(rows[:], proc(a, b: Row) -> bool {
		if a.rank != b.rank {
			return a.rank < b.rank
		}
		if a.path_key != b.path_key {
			return a.path_key < b.path_key
		}
		if a.line != b.line {
			return a.line < b.line
		}
		if a.col != b.col {
			return a.col < b.col
		}
		return a.message_key < b.message_key
	})
	for r in rows {
		append(
			&e.picker.items,
			Picker_Row{label = r.label, icon = r.icon, path = r.path, line = r.line, col = r.col},
		)
	}
}

// --- Quickfix -------------------------------------------------------------------------------

quickfix_entries :: proc(e: ^Editor) -> []Quickfix_Entry {
	return e.quickfix.entries[:]
}

// Index of the entry last jumped to, or -1 before any jump.
quickfix_index :: proc(e: ^Editor) -> int {
	return e.quickfix.index if e.quickfix.active else -1
}

quickfix_add :: proc(e: ^Editor, path: string, line, col: int, text := "") {
	append(
		&e.quickfix.entries,
		Quickfix_Entry {
			path = strings.clone(path, e.model.allocator),
			line = line,
			col = col,
			text = strings.clone(text, e.model.allocator),
		},
	)
}

quickfix_clear :: proc(e: ^Editor) {
	for entry in e.quickfix.entries {
		delete(entry.path, e.model.allocator)
		delete(entry.text, e.model.allocator)
	}
	clear(&e.quickfix.entries)
	delete(e.quickfix.title, e.model.allocator)
	e.quickfix.title = ""
	e.quickfix.index = 0
	e.quickfix.active = false
}

quickfix_jump :: proc(e: ^Editor, index: int) -> bool {
	if index < 0 || index >= len(e.quickfix.entries) {
		return false
	}
	e.quickfix.index = index
	e.quickfix.active = true
	entry := e.quickfix.entries[index]
	return open_location(e, entry.path, entry.line, entry.col)
}

@(private)
quickfix_step :: proc(e: ^Editor, delta: int) {
	count := len(e.quickfix.entries)
	if count == 0 {
		log_message(e, QUICKFIX_EMPTY)
		return
	}
	next: int
	switch {
	case !e.quickfix.active:
		next = 0 if delta > 0 else count - 1
	case:
		next = (e.quickfix.index + delta + count) % count
	}
	quickfix_jump(e, next)
}

@(private)
quickfix_open :: proc(e: ^Editor) {
	// Ctrl+Q on workspace.search: export current matches into the quickfix list (Rust extra keybind).
	if e.picker.open && e.picker.source == .Search {
		export_search_picker_to_quickfix(e)
	} else if e.picker.open && e.picker.source != .Quickfix {
		// Other pickers: swallow Ctrl+Q so Global editor.quit does not fire.
		return
	}
	if len(e.quickfix.entries) == 0 {
		log_message(e, QUICKFIX_EMPTY)
		return
	}
	if !open_picker(e, .Quickfix) {
		return
	}
	if e.quickfix.active && e.quickfix.index < len(e.picker.rows) {
		e.picker.selected = e.quickfix.index
		ensure_picker_scroll(e)
		sync_picker_cursor(e)
	}
}

// Replaces the quickfix list with the current workspace.search picker matches.
@(private)
export_search_picker_to_quickfix :: proc(e: ^Editor) {
	quickfix_clear(e)
	e.quickfix.title = strings.clone("workspace.search", e.model.allocator)
	for row in e.picker.rows {
		if row.line < 0 || len(row.path) == 0 {
			continue
		}
		text := row.label
		if at := strings.last_index(text, ": "); at >= 0 && at + 2 < len(text) {
			text = text[at + 2:]
		}
		quickfix_add(e, row.path, row.line, row.col, text)
	}
	e.quickfix.active = len(e.quickfix.entries) > 0
	e.quickfix.index = 0
}

// quickfix.toggle-mark: marks or unmarks the selected picker row, else the current entry.
@(private)
quickfix_toggle_mark :: proc(e: ^Editor) {
	target := -1
	if e.picker.open && e.picker.source == .Quickfix {
		if row, ok := picker_selected_row(e); ok && row.line >= 0 {
			target = row.index
		}
	} else if e.quickfix.active {
		target = e.quickfix.index
	}
	if target < 0 || target >= len(e.quickfix.entries) {
		return
	}
	e.quickfix.entries[target].marked = !e.quickfix.entries[target].marked
	picker_refill(e)
}

@(private)
fill_quickfix_rows :: proc(e: ^Editor) {
	for entry, i in e.quickfix.entries {
		mark := "* " if entry.marked else "  "
		label := picker_own_printf(e, "%s%s:%d:%d", mark, path_base(entry.path), entry.line + 1, entry.col + 1)
		if len(entry.text) > 0 {
			label = picker_own_printf(e, "%s %s", label, entry.text)
		}
		append(
			&e.picker.items,
			Picker_Row{
				label = label,
				icon = oil_file_icon(entry.path),
				path = entry.path,
				line = entry.line,
				col = entry.col,
				index = i,
			},
		)
	}
}

// Marked quickfix entries, for the shell and Plays.
quickfix_marked_count :: proc(e: ^Editor) -> int {
	count := 0
	for entry in e.quickfix.entries {
		if entry.marked {
			count += 1
		}
	}
	return count
}