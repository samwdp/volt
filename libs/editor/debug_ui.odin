package editor

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "clients:dap_client"
import "libs:buffer"
import "libs:input"
import "libs:model"

// Debug surfaces. Debug Layout shows Breakpoints + Locals as dedicated Buffer kinds; *debug*
// remains a summary Scratch. MAX_USER_PANES is 2 — layout code may open a third pane.

DEBUG_BUFFER :: "*debug*"
DEBUG_BREAKPOINTS_BUFFER :: "*breakpoints*"
DEBUG_LOCALS_BUFFER :: "*locals*"
DEBUG_REPL_BUFFER :: "*dap-repl*"
DEBUG_LOG_BUFFER :: "*dap-log*"

DEBUG_LOCALS_SECTION :: "Locals"
DEBUG_EXPRESSIONS_SECTION :: "Expressions"

TOKEN_DEBUG_VAR_HEADER :: "debug.variable.header"
TOKEN_DEBUG_VAR_CHEVRON :: "debug.variable.chevron"
TOKEN_DEBUG_VAR_NAME :: "debug.variable.name"
TOKEN_DEBUG_VAR_VALUE :: "debug.variable.value"
TOKEN_DEBUG_VAR_TYPE :: "debug.variable.type"
TOKEN_DEBUG_VAR_ERROR :: "debug.variable.error"
TOKEN_DEBUG_VAR_WATCH :: "debug.variable.watch"
TOKEN_DEBUG_VAR_EMPTY :: "debug.variable.empty"
TOKEN_DEBUG_BP_PATH :: "debug.breakpoint.path"
TOKEN_DEBUG_BP_LINE :: "debug.breakpoint.line"
TOKEN_DEBUG_BP_EXTRA :: "debug.breakpoint.extra"
TOKEN_DEBUG_BP_EMPTY :: "debug.breakpoint.empty"

Debug_Local_Row_Kind :: enum {
	Header,
	Spacer,
	Empty,
	Variable,
	Watch,
	Input, // Expressions draft row: "> <draft>"
}

DEBUG_EXPR_PROMPT :: "> "

Debug_Local_Row :: struct {
	kind:      Debug_Local_Row_Kind,
	var_index: int, // into session.variables or watches
}

@(private)
debug_find_scratch :: proc(workspace: ^model.Workspace, name: string) -> model.Buffer_Id {
	for &other in workspace.buffers {
		if other.name == name {
			return other.id
		}
	}
	return model.NO_BUFFER
}

@(private)
debug_ensure_scratch :: proc(e: ^Editor, name: string) -> ^model.Buffer {
	return debug_ensure_surface(e, name, .Scratch)
}

debug_ensure_surface :: proc(e: ^Editor, name: string, kind: model.Buffer_Kind) -> ^model.Buffer {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return nil
	}
	id := debug_find_scratch(workspace, name)
	if id == model.NO_BUFFER {
		id = model.create_buffer(&e.model, workspace, name, kind)
	}
	b := model.find_buffer(workspace, id)
	if b != nil && b.kind != kind && (kind == .Dap_Locals || kind == .Dap_Breakpoints) {
		b.kind = kind
	}
	return b
}

// Opens `name` in the other pane when a split exists, otherwise focuses it in the active pane.
@(private)
debug_focus_surface :: proc(e: ^Editor, name: string) -> bool {
	kind: model.Buffer_Kind = .Scratch
	switch name {
	case DEBUG_LOCALS_BUFFER:
		kind = .Dap_Locals
	case DEBUG_BREAKPOINTS_BUFFER:
		kind = .Dap_Breakpoints
	}
	view := debug_ensure_surface(e, name, kind)
	workspace := model.active_workspace(&e.model)
	if view == nil || workspace == nil {
		return false
	}
	if e.debug.layout_active {
		// Prefer the matching layout pane.
		for &pane, i in workspace.panes {
			if pane.buffer == view.id {
				workspace.active_pane = i
				return model.focus_buffer(workspace, view.id)
			}
		}
		// Keep Breakpoints/Locals; show other surfaces (*debug*, REPL) in the editor column.
		debug_focus_editor_pane(e)
		if pane := model.active_pane(workspace); pane != nil {
			pane.buffer = view.id
		}
		return model.focus_buffer(workspace, view.id)
	}
	if len(workspace.panes) < MAX_USER_PANES {
		_ = pane_split(e, .Vertical)
	} else if len(workspace.panes) >= 2 {
		workspace.active_pane = 1 if workspace.active_pane == 0 else 0
	}
	if pane := model.active_pane(workspace); pane != nil {
		pane.buffer = view.id
	}
	return model.focus_buffer(workspace, view.id)
}

@(private)
debug_refresh_surfaces :: proc(e: ^Editor) {
	debug_fill_view(e)
	debug_fill_breakpoints(e)
	debug_fill_locals(e)
}

// Writes `*debug*`: stop reason, threads, stack, locals, watches, output tail.
@(private)
debug_fill_view :: proc(e: ^Editor) {
	s := e.debug.session
	view := debug_ensure_scratch(e, DEBUG_BUFFER)
	if s == nil || view == nil {
		return
	}
	b := strings.builder_make(context.temp_allocator)
	switch s.state {
	case .Stopped:
		fmt.sbprintf(&b, "Stopped: %s\n", s.stop_reason)
		if len(s.threads) > 0 {
			strings.write_string(&b, "\nThreads\n")
			for t in s.threads {
				mark := "  "
				if t.id == s.thread_id {
					mark = "> "
				}
				fmt.sbprintf(&b, "%s#%d %s\n", mark, t.id, t.name)
			}
		}
		strings.write_string(&b, "\nStack\n")
		for f, i in s.frames {
			mark := "  "
			if i == s.frame_index {
				mark = "> "
			}
			fmt.sbprintf(&b, "%s#%d %s  %s:%d\n", mark, i, f.name, filepath.base(f.path), f.line)
		}
		strings.write_string(&b, "\nLocals\n")
		debug_write_variables_plain(&b, s.variables[:])
		if len(e.debug.watches) > 0 || len(e.debug.watch_values) > 0 {
			strings.write_string(&b, "\nExpressions\n")
			for w, i in e.debug.watches {
				value := ""
				if i < len(e.debug.watch_values) {
					value = e.debug.watch_values[i]
				}
				fmt.sbprintf(&b, "  %s = %s\n", w, value if len(value) > 0 else "…")
			}
		}
	case .Ended:
		fmt.sbprintf(&b, "Ended (exit code %d)\n", s.exit_code)
	case .Starting, .Running:
		strings.write_string(&b, "Running\n")
	}
	output := dap_client.output_text(s)
	lines := strings.split_lines(strings.trim_right_space(output), context.temp_allocator)
	if len(output) > 0 {
		strings.write_string(&b, "\nOutput\n")
		for line in lines[max(len(lines) - 40, 0):] {
			fmt.sbprintf(&b, "  %s\n", line)
		}
	}
	buffer.load(&view.text, strings.to_string(b))
	buffer.set_cursor(&view.text, 0)
}

@(private)
debug_write_variables_plain :: proc(b: ^strings.Builder, variables: []dap_client.Variable) {
	for v in variables {
		indent := strings.repeat("  ", v.depth, context.temp_allocator)
		marker := "  "
		if v.ref > 0 {
			marker = "▾ " if v.expanded else "▸ "
		}
		if len(v.type) > 0 {
			fmt.sbprintf(b, "%s%s%s: %s  %s\n", indent, marker, v.name, v.value, v.type)
		} else {
			fmt.sbprintf(b, "%s%s%s: %s\n", indent, marker, v.name, v.value)
		}
	}
}

@(private)
debug_hl_write :: proc(b: ^model.Buffer, text: ^strings.Builder, s, token: string) {
	start := strings.builder_len(text^)
	strings.write_string(text, s)
	if len(token) > 0 && len(s) > 0 {
		append(
			&b.highlights,
			model.Highlight_Span{start = start, end = strings.builder_len(text^), token = token},
		)
	}
}

@(private)
debug_fill_breakpoints :: proc(e: ^Editor) {
	view := debug_ensure_surface(e, DEBUG_BREAKPOINTS_BUFFER, .Dap_Breakpoints)
	if view == nil {
		return
	}
	if view.highlights.allocator.procedure == nil {
		view.highlights.allocator = e.model.allocator
	}
	clear(&view.highlights)
	text := strings.builder_make(context.temp_allocator)
	count := 0
	workspace := model.active_workspace(&e.model)
	root := ""
	if workspace != nil {
		root = workspace.root
	}
	for path, list in e.debug.breakpoints {
		for bp in list {
			count += 1
			display := path
			if len(root) > 0 {
				if rel, err := filepath.rel(root, path, context.temp_allocator); err == nil {
					display = rel
				}
			}
			debug_hl_write(view, &text, display, TOKEN_DEBUG_BP_PATH)
			debug_hl_write(view, &text, fmt.tprintf(":%d", bp.line + 1), TOKEN_DEBUG_BP_LINE)
			if len(bp.condition) > 0 {
				debug_hl_write(view, &text, fmt.tprintf("  when %s", bp.condition), TOKEN_DEBUG_BP_EXTRA)
			}
			if len(bp.hit_condition) > 0 {
				debug_hl_write(view, &text, fmt.tprintf("  hit %s", bp.hit_condition), TOKEN_DEBUG_BP_EXTRA)
			}
			if len(bp.log_message) > 0 {
				debug_hl_write(view, &text, fmt.tprintf("  log %s", bp.log_message), TOKEN_DEBUG_BP_EXTRA)
			}
			strings.write_byte(&text, '\n')
		}
	}
	if count == 0 {
		debug_hl_write(view, &text, "No breakpoints.\n", TOKEN_DEBUG_BP_EMPTY)
	}
	line, _ := buffer.line_col(&view.text, view.text.cursor)
	buffer.load(&view.text, strings.to_string(text))
	total := buffer.line_count(&view.text)
	buffer.set_cursor(&view.text, buffer.offset_of_line(&view.text, min(line, max(total - 1, 0))))
	view.saved_gen = view.text.edit_gen
	view.highlight_active = true
	view.highlight_gen = view.text.edit_gen
}

@(private)
debug_fill_locals :: proc(e: ^Editor) {
	view := debug_ensure_surface(e, DEBUG_LOCALS_BUFFER, .Dap_Locals)
	if view == nil {
		return
	}
	if e.debug.local_rows.allocator.procedure == nil {
		e.debug.local_rows.allocator = e.model.allocator
	}
	if e.debug.expr_draft.allocator.procedure == nil {
		e.debug.expr_draft.allocator = e.model.allocator
	}
	// Keep in-progress typing across refreshes (stop_seq / expand). Only sync from the
	// buffer while Insert-editing the input row — otherwise a cleared draft is resurrected
	// from the stale `> …` line still in the buffer.
	line, col := buffer.line_col(&view.text, view.text.cursor)
	on_input := dap_locals_cursor_on_input(e, view)
	if e.vim.mode == .Insert && on_input {
		dap_locals_sync_draft_from_buffer(e, view)
	}
	clear(&e.debug.local_rows)
	if view.highlights.allocator.procedure == nil {
		view.highlights.allocator = e.model.allocator
	}
	clear(&view.highlights)
	text := strings.builder_make(context.temp_allocator)

	debug_hl_write(view, &text, DEBUG_LOCALS_SECTION, TOKEN_DEBUG_VAR_HEADER)
	strings.write_byte(&text, '\n')
	append(&e.debug.local_rows, Debug_Local_Row{kind = .Header})

	s := e.debug.session
	if s != nil && s.state == .Stopped && len(s.variables) > 0 {
		for v, i in s.variables {
			debug_write_variable_line(view, &text, v, false)
			append(&e.debug.local_rows, Debug_Local_Row{kind = .Variable, var_index = i})
		}
	} else {
		debug_hl_write(view, &text, "No locals.\n", TOKEN_DEBUG_VAR_EMPTY)
		append(&e.debug.local_rows, Debug_Local_Row{kind = .Empty})
	}

	strings.write_byte(&text, '\n')
	append(&e.debug.local_rows, Debug_Local_Row{kind = .Spacer})
	debug_hl_write(view, &text, DEBUG_EXPRESSIONS_SECTION, TOKEN_DEBUG_VAR_HEADER)
	strings.write_byte(&text, '\n')
	append(&e.debug.local_rows, Debug_Local_Row{kind = .Header})

	if s == nil || s.state != .Stopped {
		for w, i in e.debug.watches {
			debug_hl_write(view, &text, w, TOKEN_DEBUG_VAR_WATCH)
			debug_hl_write(view, &text, ": (not stopped)\n", TOKEN_DEBUG_VAR_EMPTY)
			append(&e.debug.local_rows, Debug_Local_Row{kind = .Watch, var_index = i})
		}
	} else {
		for w, i in e.debug.watches {
			value := ""
			if i < len(e.debug.watch_values) {
				value = e.debug.watch_values[i]
			}
			if len(value) == 0 {
				value = "…"
			}
			debug_hl_write(view, &text, w, TOKEN_DEBUG_VAR_WATCH)
			debug_hl_write(view, &text, ": ", "")
			err := strings.has_prefix(value, "error:")
			debug_hl_write(view, &text, value, TOKEN_DEBUG_VAR_ERROR if err else TOKEN_DEBUG_VAR_VALUE)
			strings.write_byte(&text, '\n')
			append(&e.debug.local_rows, Debug_Local_Row{kind = .Watch, var_index = i})
		}
	}

	// Always-visible input section at the bottom of Expressions.
	debug_hl_write(view, &text, DEBUG_EXPR_PROMPT, TOKEN_DEBUG_VAR_CHEVRON)
	debug_hl_write(view, &text, string(e.debug.expr_draft[:]), TOKEN_DEBUG_VAR_WATCH)
	strings.write_byte(&text, '\n')
	append(&e.debug.local_rows, Debug_Local_Row{kind = .Input})

	buffer.load(&view.text, strings.to_string(text))
	input_line := len(e.debug.local_rows) - 1
	if on_input {
		line = input_line
		col = max(col, len(DEBUG_EXPR_PROMPT))
	} else {
		line = min(line, max(input_line, 0))
	}
	start := buffer.offset_of_line(&view.text, line)
	end := buffer.line_end(&view.text, start)
	buffer.set_cursor(&view.text, min(start + max(col, 0), end))
	view.saved_gen = view.text.edit_gen
	view.highlight_active = true
	view.highlight_gen = view.text.edit_gen
}

@(private)
debug_write_variable_line :: proc(b: ^model.Buffer, text: ^strings.Builder, v: dap_client.Variable, watch: bool) {
	indent := strings.repeat("  ", v.depth, context.temp_allocator)
	debug_hl_write(b, text, indent, "")
	if v.ref > 0 {
		chev := "▾ " if v.expanded else "▸ "
		debug_hl_write(b, text, chev, TOKEN_DEBUG_VAR_CHEVRON)
	} else {
		debug_hl_write(b, text, "  ", "")
	}
	name_tok := TOKEN_DEBUG_VAR_WATCH if watch else TOKEN_DEBUG_VAR_NAME
	debug_hl_write(b, text, v.name, name_tok)
	debug_hl_write(b, text, ": ", "")
	debug_hl_write(b, text, v.value, TOKEN_DEBUG_VAR_VALUE)
	if len(v.type) > 0 {
		debug_hl_write(b, text, "  ", "")
		debug_hl_write(b, text, v.type, TOKEN_DEBUG_VAR_TYPE)
	}
	strings.write_byte(text, '\n')
}

@(private)
debug_fill_repl :: proc(e: ^Editor, append_line: string = "") {
	view := debug_ensure_scratch(e, DEBUG_REPL_BUFFER)
	if view == nil {
		return
	}
	if len(append_line) > 0 {
		existing := buffer.contents(&view.text, context.temp_allocator)
		if len(existing) > 0 && !strings.has_suffix(existing, "\n") {
			existing = strings.concatenate({existing, "\n"}, context.temp_allocator)
		}
		buffer.load(&view.text, strings.concatenate({existing, append_line, "\n"}, context.temp_allocator))
		buffer.set_cursor(&view.text, buffer.length(&view.text))
		return
	}
	if buffer.length(&view.text) == 0 {
		buffer.load(&view.text, "DAP REPL — type an expression and run dap.repl-submit (or Enter)\n")
		buffer.set_cursor(&view.text, buffer.length(&view.text))
	}
}

debug_view :: proc(e: ^Editor) -> bool {
	debug_fill_view(e)
	return debug_focus_surface(e, DEBUG_BUFFER)
}

debug_open_breakpoints :: proc(e: ^Editor) -> bool {
	debug_fill_breakpoints(e)
	return debug_focus_surface(e, DEBUG_BREAKPOINTS_BUFFER)
}

debug_open_locals :: proc(e: ^Editor) -> bool {
	debug_fill_locals(e)
	return debug_focus_surface(e, DEBUG_LOCALS_BUFFER)
}

debug_open_repl :: proc(e: ^Editor) -> bool {
	debug_fill_repl(e)
	return debug_focus_surface(e, DEBUG_REPL_BUFFER)
}

debug_open_log :: proc(e: ^Editor) -> bool {
	view := debug_ensure_scratch(e, DEBUG_LOG_BUFFER)
	if view == nil {
		return false
	}
	s := e.debug.session
	text := ""
	if s != nil {
		text = dap_client.output_text(s)
	}
	if len(text) == 0 {
		text = "(no DAP output yet)\n"
	}
	buffer.load(&view.text, text)
	return debug_focus_surface(e, DEBUG_LOG_BUFFER)
}

// Buffer-local keys for *locals* / *breakpoints* (git-status style).
dap_buffer_key :: proc(e: ^Editor, focused: ^model.Buffer, chord: input.Chord) -> bool {
	if e.picker.open || focused == nil {
		return false
	}
	if e.vim.mode == .Insert || e.vim.pending_kind != .None || e.vim.pending_count > 0 {
		return false
	}
	if (chord.mods - {.Shift}) != {} {
		return false
	}
	key := chord.key
	if .Shift in chord.mods && key >= 'a' && key <= 'z' {
		key -= 'a' - 'A'
	}
	#partial switch focused.kind {
	case .Dap_Locals:
		return dap_locals_key(e, focused, key)
	case .Dap_Breakpoints:
		return dap_breakpoints_key(e, focused, key)
	}
	return false
}

@(private)
dap_locals_key :: proc(e: ^Editor, b: ^model.Buffer, key: rune) -> bool {
	switch key {
	case input.KEY_ENTER:
		if dap_locals_cursor_on_input(e, b) {
			_ = dap_locals_commit_input(e, b)
			return true
		}
		dap_locals_activate_row(e, b)
		return true
	case input.KEY_TAB, ' ':
		dap_locals_activate_row(e, b)
		return true
	case 'a', 'A', 'i', 'I', 'o', 'O':
		dap_locals_focus_input(e, b, key == 'i' || key == 'I')
		return true
	case 'x':
		if dap_locals_cursor_on_input(e, b) {
			clear(&e.debug.expr_draft)
			debug_refresh_surfaces(e)
			dap_locals_focus_input(e, b, false)
			return true
		}
		debug_expressions_remove(e)
		return true
	case 'J', '~', 'D', 'C', '.', 'Y':
		return true // swallow edit motions — buffer is managed
	}
	return false
}

@(private)
dap_breakpoints_key :: proc(e: ^Editor, b: ^model.Buffer, key: rune) -> bool {
	switch key {
	case input.KEY_ENTER:
		debug_goto_breakpoint(e)
		return true
	case 'i', 'I', 'a', 'A', 'o', 'O', 'J', '~', 'D', 'C', '.', 'Y':
		return true
	}
	return false
}

@(private)
dap_locals_activate_row :: proc(e: ^Editor, b: ^model.Buffer) {
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	if line < 0 || line >= len(e.debug.local_rows) {
		return
	}
	row := e.debug.local_rows[line]
	switch row.kind {
	case .Variable:
		s := e.debug.session
		if s == nil || s.state != .Stopped {
			return
		}
		if row.var_index < 0 || row.var_index >= len(s.variables) {
			return
		}
		v := s.variables[row.var_index]
		if v.ref <= 0 {
			log_message(e, "debug: variable has no children")
			return
		}
		if v.expanded {
			_ = dap_client.collapse(s, v.ref)
			debug_refresh_surfaces(e)
		} else {
			_ = dap_client.expand(s, v.ref)
			debug_refresh_surfaces(e) // chevron flips now; children arrive on next stop_seq
		}
	case .Watch, .Input, .Empty:
		dap_locals_focus_input(e, b, false)
	case .Header:
		// Expressions header → input; Locals header stays put.
		start := buffer.offset_of_line(&b.text, line)
		text, _ := buffer.text_slice(&b.text, start, buffer.line_end(&b.text, start), context.temp_allocator)
		if text == DEBUG_EXPRESSIONS_SECTION {
			dap_locals_focus_input(e, b, false)
		}
	case .Spacer:
	}
}

@(private)
dap_locals_cursor_on_input :: proc(e: ^Editor, b: ^model.Buffer) -> bool {
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	return line >= 0 && line < len(e.debug.local_rows) && e.debug.local_rows[line].kind == .Input
}

@(private)
dap_locals_input_line :: proc(e: ^Editor) -> int {
	for row, i in e.debug.local_rows {
		if row.kind == .Input {
			return i
		}
	}
	return -1
}

// Reads the `> …` input row into expr_draft so refreshes keep mid-edit text.
dap_locals_sync_draft_from_buffer :: proc(e: ^Editor, b: ^model.Buffer) {
	if b == nil || b.kind != .Dap_Locals {
		return
	}
	if e.debug.expr_draft.allocator.procedure == nil {
		e.debug.expr_draft.allocator = e.model.allocator
	}
	line := dap_locals_input_line(e)
	if line < 0 {
		return
	}
	start := buffer.offset_of_line(&b.text, line)
	end := buffer.line_end(&b.text, start)
	text, _ := buffer.text_slice(&b.text, start, end, context.temp_allocator)
	if strings.has_prefix(text, DEBUG_EXPR_PROMPT) {
		text = text[len(DEBUG_EXPR_PROMPT):]
	}
	clear(&e.debug.expr_draft)
	append(&e.debug.expr_draft, ..transmute([]u8)text)
}

// Moves to the Expressions input row and enters Insert (end of draft, or start if `before`).
@(private)
dap_locals_focus_input :: proc(e: ^Editor, b: ^model.Buffer, before: bool) {
	dap_locals_sync_draft_from_buffer(e, b)
	debug_fill_locals(e)
	line := dap_locals_input_line(e)
	if line < 0 {
		return
	}
	start := buffer.offset_of_line(&b.text, line)
	prompt_end := start + len(DEBUG_EXPR_PROMPT)
	end := buffer.line_end(&b.text, start)
	at := prompt_end if before else end
	enter_insert(e, &b.text, clamp(at, prompt_end, end))
}

// Floor so Insert Backspace cannot erase the `> ` prompt.
dap_locals_insert_floor :: proc(e: ^Editor, b: ^model.Buffer) -> (floor: int, ok: bool) {
	if b == nil || b.kind != .Dap_Locals || !dap_locals_cursor_on_input(e, b) {
		return 0, false
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	start := buffer.offset_of_line(&b.text, line)
	return start + len(DEBUG_EXPR_PROMPT), true
}

// Commits the input row as a Watch Expression. True when the cursor was on the input row.
dap_locals_commit_input :: proc(e: ^Editor, b: ^model.Buffer) -> bool {
	if b == nil || b.kind != .Dap_Locals || !dap_locals_cursor_on_input(e, b) {
		return false
	}
	dap_locals_sync_draft_from_buffer(e, b)
	expr := strings.trim_space(string(e.debug.expr_draft[:]))
	if e.vim.mode == .Insert {
		e.vim.mode = .Normal
		e.vim.replace_mode = false
		reset_vim_pending(e)
	}
	clear(&e.debug.expr_draft)
	if len(expr) > 0 {
		debug_expressions_add(e, expr)
	}
	// Always rebuild so the input row shows empty `>` (add may no-op on duplicates).
	clear(&e.debug.expr_draft)
	debug_fill_locals(e)
	line := dap_locals_input_line(e)
	if line >= 0 {
		start := buffer.offset_of_line(&b.text, line)
		buffer.set_cursor(&b.text, start + len(DEBUG_EXPR_PROMPT))
		settle_normal(e, &b.text)
	}
	return true
}
