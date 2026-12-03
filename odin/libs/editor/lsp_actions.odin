package editor

import json "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "clients:jsonrpc"
import "clients:lsp_client"
import "libs:buffer"
import "libs:model"

// Language Server actions beyond navigation and hover: rename (`:rename new`, prefilled by
// lsp.rename), formatting, code actions (picker; resolve and executeCommand when needed),
// document and workspace symbols (pickers), and server-initiated `workspace/applyEdit`.
// Requests go out through the client's generic path; answers are applied in `lsp_actions_poll`.

Lsp_Pending_Kind :: enum {
	Rename,
	Format,
	Code_Actions,
	Resolve,
	Execute,
	Document_Symbols,
	Workspace_Symbols,
}

Lsp_Pending :: struct {
	id:         int,
	server:     int,
	kind:       Lsp_Pending_Kind,
	// Format-on-save: write the Buffer again once the edits are in.
	save_after: bool,
}

// Rows of the Code Actions picker (owned strings).
Lsp_Action_Row :: struct {
	title:   string,
	raw:     string,
	edit:    string,
	command: string,
}

LSP_ACTION_NONE :: "lsp: no code actions here"

// lsp.rename: opens the command line with `rename <word under cursor>`.
@(private)
lsp_rename_prompt :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	word := ""
	if start, end, found := word_at(&focused.text, focused.text.cursor); found {
		word, _ = buffer.text_slice(&focused.text, start, end, context.temp_allocator)
	}
	clear(&e.vim.search_input)
	append(&e.vim.search_input, ..transmute([]u8)strings.concatenate({"rename ", word}, context.temp_allocator))
	e.vim.pending_kind = .Ex_Command
}

// `:rename new_name`
@(private)
lsp_rename :: proc(e: ^Editor, new_name: string) {
	if len(new_name) == 0 {
		log_message(e, "rename: usage :rename new_name")
		return
	}
	server, b, line, col := lsp_focused(e)
	if server == nil {
		log_message(e, lsp_unavailable_message(e))
		return
	}
	lsp_track(e, server, lsp_client.request_rename(&server.session, b.path, line, col, new_name), .Rename)
}

// lsp.format: formats the focused document with the Buffer's indent unit.
@(private)
lsp_format :: proc(e: ^Editor, save_after := false) {
	server, b, _, _ := lsp_focused(e)
	if server == nil {
		if !save_after {
			log_message(e, lsp_unavailable_message(e))
		}
		return
	}
	if !server.session.document_formatting {
		if !save_after {
			log_message(e, "format: language server does not support document formatting")
		}
		return
	}
	focused := model.focused_buffer(&e.model)
	ind := buffer_indent(e, focused)
	lsp_track(e, server, lsp_client.request_formatting(&server.session, b.path, ind.width, !ind.tabs), .Format)
	if save_after && len(e.lsp_pending) > 0 {
		e.lsp_pending[len(e.lsp_pending) - 1].save_after = true
	}
}

// lsp.format in Visual mode / `=` operator: rangeFormatting when the server has it, else the
// whole document (OLS and others only advertise documentFormattingProvider).
@(private)
lsp_format_lines :: proc(e: ^Editor, first, last: int) {
	server, b, _, _ := lsp_focused(e)
	if server == nil {
		log_message(e, lsp_unavailable_message(e))
		return
	}
	if !server.session.document_range_formatting {
		lsp_format(e)
		return
	}
	focused := model.focused_buffer(&e.model)
	ind := buffer_indent(e, focused)
	first_line, _ := buffer.line_col(&focused.text, first)
	last_line, _ := buffer.line_col(&focused.text, last)
	id := lsp_client.request_range_formatting(&server.session, b.path, first_line, last_line, ind.width, !ind.tabs)
	lsp_track(e, server, id, .Format)
}

// After a save: `[langs.<id>] format_on_save = true` formats and saves again.
@(private)
lsp_format_on_save :: proc(e: ^Editor, b: ^model.Buffer) {
	if lang, ok := lang_options(e, b); ok && lang.format_on_save {
		lsp_format(e, save_after = true)
	}
}

// lsp.code-actions: asks for actions at the cursor (with the diagnostics there) and lists them.
@(private)
lsp_code_actions :: proc(e: ^Editor) {
	server, b, line, col := lsp_focused(e)
	if server == nil {
		log_message(e, lsp_unavailable_message(e))
		return
	}
	// Diagnostics on the cursor line from every attached server, re-encoded for the request.
	workspace := model.active_workspace(&e.model)
	diags := strings.builder_make(context.temp_allocator)
	strings.write_byte(&diags, '[')
	first := true
	if workspace != nil {
		for &doc in e.lsp_documents {
			if doc.workspace != workspace.id || doc.buffer != b.id {
				continue
			}
			attached := lsp_server_by_serial(e, doc.server)
			if attached == nil {
				continue
			}
			for d in attached.session.diagnostics {
				if d.line > line || d.end_line < line || !lsp_client.uri_matches_path(d.uri, b.path) {
					continue
				}
				if !first {
					strings.write_byte(&diags, ',')
				}
				first = false
				fmt.sbprintf(
					&diags,
					`{{"range":{{"start":{{"line":%d,"character":%d}},"end":{{"line":%d,"character":%d}}}},"severity":%d,"message":`,
					d.line,
					d.start,
					d.end_line,
					d.end,
					int(d.severity),
				)
				jsonrpc.write_quoted(&diags, d.message)
				strings.write_byte(&diags, '}')
			}
		}
	}
	strings.write_byte(&diags, ']')
	id := lsp_client.request_code_actions(&server.session, b.path, line, col, strings.to_string(diags))
	lsp_track(e, server, id, .Code_Actions)
}

@(private)
lsp_document_symbols :: proc(e: ^Editor) {
	server, b, _, _ := lsp_focused(e)
	if server == nil {
		log_message(e, lsp_unavailable_message(e))
		return
	}
	lsp_track(e, server, lsp_client.request_document_symbols(&server.session, b.path), .Document_Symbols)
}

// Workspace symbols matching the word under the cursor (servers return nothing for "").
@(private)
lsp_workspace_symbols :: proc(e: ^Editor) {
	server, b, _, _ := lsp_focused(e)
	if server == nil {
		log_message(e, lsp_unavailable_message(e))
		return
	}
	focused := model.focused_buffer(&e.model)
	query := ""
	if start, end, found := word_at(&focused.text, focused.text.cursor); found {
		query, _ = buffer.text_slice(&focused.text, start, end, context.temp_allocator)
	}
	_ = b
	lsp_track(e, server, lsp_client.request_workspace_symbols(&server.session, query), .Workspace_Symbols)
}

@(private)
lsp_track :: proc(e: ^Editor, server: ^Lsp_Server, id: int, kind: Lsp_Pending_Kind) {
	if id == 0 {
		log_message(e, "lsp: request failed")
		return
	}
	if e.lsp_pending.allocator.procedure == nil {
		e.lsp_pending.allocator = e.model.allocator
	}
	append(&e.lsp_pending, Lsp_Pending{id = id, server = server.serial, kind = kind})
}

// Per frame: applies answers to the requests above and server `workspace/applyEdit` requests.
@(private)
lsp_actions_poll :: proc(e: ^Editor) {
	for &server in e.lsp_servers {
		requests: [dynamic]lsp_client.Server_Apply_Edit
		requests.allocator = context.temp_allocator
		lsp_client.take_apply_edits(&server.session, &requests)
		for request in requests {
			value, ok := jsonrpc.decode(request.edit, context.temp_allocator)
			applied := ok && lsp_apply_workspace_edit(e, &server.session, value)
			lsp_client.respond_raw(&server.session, request.id_json, `{"applied":true}` if applied else `{"applied":false}`)
		}
	}
	for i := len(e.lsp_pending) - 1; i >= 0; i -= 1 {
		pending := e.lsp_pending[i]
		server := lsp_server_by_serial(e, pending.server)
		if server == nil {
			unordered_remove(&e.lsp_pending, i)
			continue
		}
		body, arrived := lsp_client.take_response(&server.session, pending.id)
		if !arrived {
			continue
		}
		unordered_remove(&e.lsp_pending, i)
		lsp_handle_answer(e, server, pending.kind, body)
		if pending.save_after {
			if focused := model.focused_buffer(&e.model); focused != nil && model.buffer_dirty(focused) {
				write_file_buffer(focused)
			}
		}
	}
}

@(private)
lsp_handle_answer :: proc(e: ^Editor, server: ^Lsp_Server, kind: Lsp_Pending_Kind, body: string) {
	session := &server.session
	result, ok := lsp_client.response_result(body)
	switch kind {
	case .Rename:
		if !ok || !lsp_apply_workspace_edit(e, session, result) {
			log_message(e, "rename: the server made no changes")
		}
	case .Format:
		focused := model.focused_buffer(&e.model)
		if focused == nil {
			log_message(e, "format: nothing to change")
			return
		}
		if !ok {
			// Session messages already carry the LSP error (e.g. -32601); avoid a misleading
			// "nothing to change" when the server refused the request.
			return
		}
		edits := lsp_client.parse_text_edits(result)
		if len(edits) == 0 {
			return
		}
		files: [dynamic]lsp_client.File_Edit
		files.allocator = context.temp_allocator
		append(&files, lsp_client.File_Edit{uri = lsp_client.path_to_uri(focused.path, context.temp_allocator), edits = edits})
		lsp_apply_file_edits(e, session, files[:])
	case .Code_Actions:
		lsp_clear_action_rows(e)
		if ok {
			for action in lsp_client.parse_code_actions(result) {
				append(
					&e.lsp_action_rows,
					Lsp_Action_Row {
						title = strings.clone(action.title, e.model.allocator),
						raw = strings.clone(action.raw, e.model.allocator),
						edit = strings.clone(action.edit, e.model.allocator),
						command = strings.clone(action.command, e.model.allocator),
					},
				)
			}
		}
		if len(e.lsp_action_rows) == 0 {
			log_message(e, LSP_ACTION_NONE)
			return
		}
		e.lsp_action_server = server.serial
		open_picker(e, .Lsp_Code_Actions)
	case .Resolve:
		if !ok {
			log_message(e, "code action: the server could not resolve it")
			return
		}
		data, _ := json.marshal(result, allocator = context.temp_allocator)
		row := lsp_action_from_json(string(data))
		lsp_run_action(e, server, row, resolved = true)
	case .Execute:
	// Effects arrive as workspace/applyEdit requests.
	case .Document_Symbols, .Workspace_Symbols:
		lsp_clear_symbol_rows(e)
		if ok {
			focused := model.focused_buffer(&e.model)
			default_uri := lsp_client.path_to_uri(focused.path if focused != nil else "", context.temp_allocator)
			for s in lsp_client.parse_symbols(result, default_uri) {
				path := lsp_client.uri_to_path(s.uri, context.temp_allocator)
				indent := strings.repeat("  ", s.depth, context.temp_allocator)
				label := fmt.tprintf("%s%s  %s", indent, s.name, lsp_client.symbol_kind_label(s.kind))
				if kind == .Workspace_Symbols {
					label = fmt.tprintf("%s  %s:%d", label, path_base(path), s.line + 1)
				}
				append(
					&e.lsp_symbol_rows,
					Picker_Row {
						label = strings.clone(label, e.model.allocator),
						path = strings.clone(path, e.model.allocator),
						line = s.line,
						col = s.col,
						index = int(session.utf8_positions),
					},
				)
			}
		}
		if len(e.lsp_symbol_rows) == 0 {
			log_message(e, "lsp: no symbols")
			return
		}
		open_picker(e, .Lsp_Symbols)
	}
}

// Applies a chosen code action: its edit, then its command; an action with neither is resolved
// first (servers fill in the edit lazily).
@(private)
lsp_run_action :: proc(e: ^Editor, server: ^Lsp_Server, row: Lsp_Action_Row, resolved := false) {
	if len(row.edit) == 0 && len(row.command) == 0 && !resolved {
		lsp_track(e, server, lsp_client.resolve_code_action(&server.session, row.raw), .Resolve)
		return
	}
	if len(row.edit) > 0 {
		if value, ok := jsonrpc.decode(row.edit, context.temp_allocator); ok {
			lsp_apply_workspace_edit(e, &server.session, value)
		}
	}
	if len(row.command) > 0 {
		lsp_track(e, server, lsp_client.execute_command(&server.session, row.command), .Execute)
	}
}

@(private)
lsp_action_from_json :: proc(text: string) -> Lsp_Action_Row {
	value, ok := jsonrpc.decode(text, context.temp_allocator)
	if !ok {
		return {}
	}
	array := make(json.Array, 1, context.temp_allocator)
	array[0] = value
	actions := lsp_client.parse_code_actions(array)
	if len(actions) == 0 {
		return {}
	}
	a := actions[0]
	return {title = a.title, raw = a.raw, edit = a.edit, command = a.command}
}

@(private)
select_lsp_action_row :: proc(e: ^Editor, index: int) -> bool {
	server := lsp_server_by_serial(e, e.lsp_action_server)
	if server == nil || index < 0 || index >= len(e.lsp_action_rows) {
		return false
	}
	row := e.lsp_action_rows[index]
	// Copy out: the rows are rebuilt if the action triggers another request.
	copy_row := Lsp_Action_Row {
		title   = strings.clone(row.title, context.temp_allocator),
		raw     = strings.clone(row.raw, context.temp_allocator),
		edit    = strings.clone(row.edit, context.temp_allocator),
		command = strings.clone(row.command, context.temp_allocator),
	}
	lsp_run_action(e, server, copy_row)
	return true
}

@(private)
fill_lsp_action_rows :: proc(e: ^Editor) {
	for row, i in e.lsp_action_rows {
		append(&e.picker.items, Picker_Row{label = row.title, index = i})
	}
}

@(private)
fill_lsp_symbol_rows :: proc(e: ^Editor) {
	append(&e.picker.items, ..e.lsp_symbol_rows[:])
}

// Jumps to a symbol; `row.index` records whether its column is UTF-8 (else UTF-16).
@(private)
select_lsp_symbol_row :: proc(e: ^Editor, row: Picker_Row) -> bool {
	return lsp_open_location(e, row.path, row.line, row.col, row.index == 1)
}

// --- Applying edits -------------------------------------------------------------------------

@(private)
lsp_apply_workspace_edit :: proc(e: ^Editor, session: ^lsp_client.Session, edit: json.Value) -> bool {
	files, skipped := lsp_client.parse_workspace_edit(edit)
	if skipped > 0 {
		log_message(e, fmt.tprintf("lsp: skipped %d file create/rename/delete operation(s)", skipped))
	}
	if len(files) == 0 {
		return false
	}
	return lsp_apply_file_edits(e, session, files[:])
}

// Applies text edits per document: open Buffers change in place (one undo step each), other files
// are rewritten on disk. Columns convert from the server's encoding against the original lines.
@(private)
lsp_apply_file_edits :: proc(e: ^Editor, session: ^lsp_client.Session, files: []lsp_client.File_Edit) -> bool {
	changed_files := 0
	total := 0
	for file in files {
		if len(file.edits) == 0 {
			continue
		}
		path := lsp_client.uri_to_path(file.uri, context.temp_allocator)
		target := acp_find_file_buffer(e, path)
		original: string
		if target != nil {
			original = buffer.contents(&target.text, context.temp_allocator)
		} else if data, ok := read_file_text(path); ok {
			original = data
		} else {
			log_message(e, fmt.tprintf("lsp: cannot read %s", path))
			continue
		}
		line_starts := make([dynamic]int, context.temp_allocator)
		append(&line_starts, 0)
		for c, i in transmute([]u8)original {
			if c == '\n' {
				append(&line_starts, i + 1)
			}
		}
		Resolved :: struct {
			start, end: int,
			text:       string,
		}
		resolved := make([dynamic]Resolved, context.temp_allocator)
		for edit in file.edits {
			start := edit_offset(session, original, line_starts[:], edit.start_line, edit.start_col)
			end := edit_offset(session, original, line_starts[:], edit.end_line, edit.end_col)
			append(&resolved, Resolved{min(start, end), max(start, end), edit.new_text})
		}
		// Last first, so earlier offsets stay valid. Equal starts keep server order reversed.
		slice.stable_sort_by(resolved[:], proc(a, b: Resolved) -> bool {
			return a.start > b.start
		})
		if target != nil {
			b := &target.text
			cursor := b.cursor
			own_group := !b.grouping
			if own_group {
				buffer.begin_group(b)
			}
			for r in resolved {
				if r.end > r.start {
					buffer.delete_range(b, r.start, r.end)
				}
				if len(r.text) > 0 {
					buffer.insert(b, r.start, r.text)
				}
				if r.start < cursor {
					cursor = max(r.start, cursor + len(r.text) - (r.end - r.start))
				}
			}
			if own_group {
				buffer.end_group(b)
			}
			buffer.set_cursor(b, clamp(cursor, 0, buffer.length(b)))
		} else {
			text := original
			for r in resolved {
				text = strings.concatenate({text[:r.start], r.text, text[r.end:]}, context.temp_allocator)
			}
			if os.write_entire_file(path, text) != nil {
				log_message(e, fmt.tprintf("lsp: cannot write %s", path))
				continue
			}
		}
		changed_files += 1
		total += len(resolved)
	}
	if changed_files > 0 {
		log_message(e, fmt.tprintf("lsp: applied %d edit(s) in %d file(s)", total, changed_files))
	}
	return changed_files > 0
}

@(private)
edit_offset :: proc(session: ^lsp_client.Session, text: string, line_starts: []int, line, col: int) -> int {
	if line >= len(line_starts) {
		return len(text)
	}
	start := line_starts[line]
	end := len(text)
	if line + 1 < len(line_starts) {
		end = line_starts[line + 1] - 1
	}
	line_text := strings.trim_right(text[start:end], "\r")
	return start + lsp_client.to_byte_col(session, line_text, col)
}

@(private)
lsp_clear_action_rows :: proc(e: ^Editor) {
	for row in e.lsp_action_rows {
		delete(row.title, e.model.allocator)
		delete(row.raw, e.model.allocator)
		delete(row.edit, e.model.allocator)
		delete(row.command, e.model.allocator)
	}
	clear(&e.lsp_action_rows)
}

@(private)
lsp_clear_symbol_rows :: proc(e: ^Editor) {
	for row in e.lsp_symbol_rows {
		delete(row.label, e.model.allocator)
		delete(row.path, e.model.allocator)
	}
	clear(&e.lsp_symbol_rows)
}

@(private)
lsp_actions_destroy :: proc(e: ^Editor) {
	lsp_clear_action_rows(e)
	lsp_clear_symbol_rows(e)
	delete(e.lsp_action_rows)
	delete(e.lsp_symbol_rows)
	delete(e.lsp_pending)
}
