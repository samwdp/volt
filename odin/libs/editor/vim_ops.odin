package editor

import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:input"
import "libs:model"

// Vim editing actions beyond the basic motions in vim.odin: registers, operators, Visual
// flavours, marks, search, find, and the remaining motions.
@(private)
apply_vim_action :: proc(e: ^Editor, b: ^buffer.Buffer, action: Action) {
	// Terminal Normal page/half/line scrolls hit apply_vim_action, not apply().
	if terminal_try_normal_motion(e, action) {
		return
	}
	#partial switch action {
	case .Vim_Noop:
	// `g`-prefix and other bindings with no editor effect.
	case .Command_Line:
		ex_start(e, b)
	case .Macro_Record:
		macro_record_toggle(e)
	case .Macro_Playback:
		macro_playback_start(e)
	case .Repeat_Change:
		repeat_change(e)
	case .Select_Register:
		select_register_start(e)
	case .Toggle_Line_Comment:
		toggle_line_comment(e, b)
	case .Lsp_Rename:
		lsp_rename_prompt(e)
	case .Lsp_Format:
		if e.vim.mode == .Visual {
			first, last := visual_line_bounds(e, b)
			exit_visual(e, b)
			lsp_format_lines(e, first, last)
		} else {
			lsp_format(e)
		}
	case .Lsp_Stop:
		lsp_stop_focused(e)
	case .Syntax_Install_Grammar:
		grammar_install_focused(e)
	case .Syntax_Grammars:
		open_picker(e, .Grammars)
	case .Syntax_Update_Grammars:
		grammar_update_installed(e)
	case .Debug_Continue:
		debug_continue(e)
	case .Debug_Stop:
		debug_stop(e)
	case .Debug_Toggle_Breakpoint:
		debug_toggle_breakpoint(e)
	case .Debug_Step_Over:
		debug_step(e, .Over)
	case .Debug_Step_In:
		debug_step(e, .In)
	case .Debug_Step_Out:
		debug_step(e, .Out)
	case .Debug_View:
		debug_view(e)
	case .Debug_Pause:
		debug_pause(e)
	case .Debug_Restart:
		debug_restart(e)
	case .Debug_Start_Last:
		_ = debug_start_last(e)
	case .Debug_Start_Recent:
		_ = debug_start_recent(e)
	case .Debug_Start_Picker:
		_ = debug_start_picker(e)
	case .Debug_Log:
		_ = debug_open_log(e)
	case .Debug_Breakpoints:
		_ = debug_open_breakpoints(e)
	case .Debug_Locals:
		_ = debug_open_locals(e)
	case .Debug_Repl:
		_ = debug_open_repl(e)
	case .Debug_Delete_Breakpoint:
		debug_delete_breakpoint(e)
	case .Debug_Expressions_Add:
		debug_expressions_add_prompt(e)
	case .Debug_Expressions_Remove:
		debug_expressions_remove(e)
	case .Debug_Eval:
		debug_eval_prompt(e)
	case .Debug_Eval_At_Point:
		debug_eval_at_point(e)
	case .Debug_Switch_Thread:
		_ = debug_switch_thread(e)
	case .Debug_Switch_Stack_Frame:
		_ = debug_switch_stack_frame(e)
	case .Debug_Breakpoint_Condition:
		debug_breakpoint_condition_prompt(e)
	case .Debug_Breakpoint_Hit_Condition:
		debug_breakpoint_hit_condition_prompt(e)
	case .Debug_Breakpoint_Log_Message:
		debug_breakpoint_log_message_prompt(e)
	case .Debug_Toggle_Variable:
		debug_toggle_variable(e)
	case .Debug_Goto_Breakpoint:
		debug_goto_breakpoint(e)
	case .Debug_Attach:
		debug_attach_prompt(e)
	case .Debug_Start_Codelldb:
		_ = debug_start_named_adapter(e, "codelldb")
	case .Debug_Start_Gdb:
		_ = debug_start_named_adapter(e, "gdb")
	case .Debug_Start_Sharpdbg:
		_ = debug_start_named_adapter(e, "sharpdbg")
	case .Debug_Start_Debugpy:
		_ = debug_start_named_adapter(e, "debugpy")
	case .Debug_Start_Netcoredbg:
		_ = debug_start_named_adapter(e, "netcoredbg")
	case .Debug_Start_Lldb:
		_ = debug_start_named_adapter(e, "lldb")
	case .Lsp_Restart:
		lsp_restart_focused(e)
	case .Lsp_Log:
		lsp_show_log(e)
	case .Lsp_Code_Actions:
		lsp_code_actions(e)
	case .Lsp_Document_Symbols:
		lsp_document_symbols(e)
	case .Lsp_Workspace_Symbols:
		lsp_workspace_symbols(e)
	case .Acp_Send:
		acp_send(e)
	case .Acp_Cancel:
		acp_cancel(e)
	case .Paste_Clipboard:
		if e.vim.mode == .Insert {
			if image, ok := clipboard_image(e, context.temp_allocator); ok {
				if acp_paste_image_into_input(e, image.name, image.mime_type, image.data_b64) {
					break
				}
			}
			buffer.type_text(b, clipboard_paste_text(e))
		}

	// Editing.
	case .Open_Above:
		if terminal_enter_insert(e) {
			return
		}
		indent := open_line_indent(e, b, false)
		start := buffer.line_start(b, b.cursor)
		enter_insert(e, b, start)
		if start > 0 {
			// The new line goes in after the line above, so it is plainly new text before this
			// line, and a mark on this line moves down with it even when the line is empty.
			buffer.insert(b, start - 1, strings.concatenate({"\n", indent}, context.temp_allocator))
		} else {
			buffer.type_text(b, strings.concatenate({indent, "\n"}, context.temp_allocator))
		}
		buffer.set_cursor(b, start + len(indent))
	case .Redo:
		if terminal_blocks_edit(e) {
			return
		}
		buffer.redo(b)
		settle_normal(e, b)
	case .Delete_Char_Before:
		if terminal_blocks_edit(e) {
			return
		}
		floor := insert_edit_floor(e)
		if b.cursor > max(buffer.line_start(b, b.cursor), floor) {
			start := buffer.prev_char(b, b.cursor)
			if start >= floor {
				yank_range(e, b, start, b.cursor)
				buffer.delete_range(b, start, b.cursor)
			}
		}
		settle_normal(e, b)
	case .Delete_Line_End:
		if terminal_blocks_edit(e) {
			return
		}
		end := buffer.line_end(b, b.cursor)
		if b.cursor < end {
			yank_range(e, b, b.cursor, end)
			buffer.delete_range(b, b.cursor, end)
		}
		settle_normal(e, b)
	case .Change_Line_End:
		if terminal_enter_insert(e) {
			return
		}
		start := b.cursor
		end := buffer.line_end(b, start)
		if start < end {
			yank_range(e, b, start, end)
		}
		enter_insert(e, b, start)
		if start < end {
			buffer.delete_range(b, start, end)
		}
	case .Substitute_Char:
		if terminal_enter_insert(e) {
			return
		}
		start := b.cursor
		end := buffer.line_end(b, start)
		enter_insert(e, b, start)
		if start < end {
			next := buffer.next_char(b, start)
			yank_range(e, b, start, next)
			buffer.delete_range(b, start, next)
		}
	case .Substitute_Line:
		if terminal_enter_insert(e) {
			return
		}
		start := buffer.line_start(b, b.cursor)
		end := buffer.line_end(b, start)
		yank_lines(e, b, start, end)
		enter_insert(e, b, start)
		if start < end {
			buffer.delete_range(b, start, end)
		}
	case .Yank_Line:
		first, last_end := buffer.line_start(b, b.cursor), buffer.line_end(b, b.cursor)
		yank_lines(e, b, first, last_end)
		start_yank_flash(e, b, first, min(last_end + 1, buffer.length(b)))
	case .Put_After:
		if terminal_put_yank(e) {
			return
		}
		put_register(e, b, true)
	case .Put_Before:
		if terminal_put_yank(e) {
			return
		}
		put_register(e, b, false)
	case .Toggle_Case:
		if terminal_blocks_edit(e) {
			return
		}
		toggle_case_char(e, b)
	case .Replace_Char:
		if terminal_enter_insert(e) {
			return
		}
		e.vim.pending_kind = .Replace_Char
	case .Enter_Replace_Mode:
		if terminal_enter_insert(e) {
			e.vim.replace_mode = true
			return
		}
		enter_insert(e, b, b.cursor)
		e.vim.replace_mode = true

	// Visual flavours.
	case .Enter_Visual_Line:
		visual_toggle(e, b, true, false)
	case .Enter_Visual_Block:
		visual_toggle(e, b, false, true)

	// Motions.
	case .Big_Word_Next:
		motion_to(e, b, word_next(b, true), .Word_Forward)
	case .Big_Word_Prev:
		motion_to(e, b, word_prev(b, true), .Exclusive)
	case .Big_Word_End:
		motion_to(e, b, word_end(b, true), .Inclusive)
	case .Paragraph_Forward:
		motion_to(e, b, paragraph_forward(b), .Exclusive)
	case .Paragraph_Backward:
		motion_to(e, b, paragraph_backward(b), .Exclusive)
	case .Sentence_Forward:
		motion_to(e, b, sentence_forward(b), .Exclusive)
	case .Sentence_Backward:
		motion_to(e, b, sentence_backward(b), .Exclusive)
	case .Match_Pair:
		if target, ok := match_pair_target(b, b.cursor); ok {
			motion_to(e, b, target, .Inclusive)
		} else {
			motion_fail(e)
		}
	// Page scrolls move the cursor by the visible rows; the viewport follows via scrolloff.
	case .Scroll_Page_Down:
		move_vertical(e, b, page_lines(e))
	case .Scroll_Page_Up:
		move_vertical(e, b, -page_lines(e))
	case .Scroll_Half_Down:
		scroll_half_page(e, b, 1)
	case .Scroll_Half_Up:
		scroll_half_page(e, b, -1)
	case .Scroll_Line_Up:
		// `ctrl+y`: scroll the view up one line; the cursor only moves to stay inside scrolloff.
		if view := view_buffer(e, b); view != nil {
			if delta := scroll_view_by(e, view, -1); delta != 0 {
				move_vertical(e, b, delta)
			}
		} else {
			move_vertical(e, b, -1)
		}
	case .Screen_Top:
		goto_screen_line(e, b, 0)
	case .Screen_Middle:
		goto_screen_line(e, b, 1)
	case .Screen_Bottom:
		goto_screen_line(e, b, 2)
	case .Current_Line_Top:
		if view := view_buffer(e, b); view != nil {
			position_cursor_line(e, view, 0)
		}
	case .Center_Current_Line:
		if view := view_buffer(e, b); view != nil {
			position_cursor_line(e, view, (page_lines(e) - 1) / 2)
		}
	case .Current_Line_Bottom:
		if view := view_buffer(e, b); view != nil {
			position_cursor_line(e, view, page_lines(e) - 1)
		}

	// Find on the line.
	case .Start_Find_Forward:
		e.vim.pending_kind = .Find_Forward
	case .Start_Find_Backward:
		e.vim.pending_kind = .Find_Backward
	case .Start_Till_Forward:
		e.vim.pending_kind = .Till_Forward
	case .Start_Till_Backward:
		e.vim.pending_kind = .Till_Backward
	case .Repeat_Find_Next:
		repeat_find(e, b, false)
	case .Repeat_Find_Previous:
		repeat_find(e, b, true)

	// Marks.
	case .Set_Mark:
		e.vim.pending_kind = .Set_Mark
	case .Goto_Mark:
		e.vim.pending_kind = .Goto_Mark
	case .Goto_Mark_Line:
		e.vim.pending_kind = .Goto_Mark_Line

	// Search.
	case .Start_Search_Forward, .Start_Search_Backward:
		forward := action == .Start_Search_Forward
		// With an operator pending (`d/foo`) the inline prompt keeps the motion; otherwise the
		// search popup lists the matches as you type.
		if e.vim.operator == .None && e.vim.mode != .Visual && e.recorder.replaying == 0 && buffer_search_open(e, forward) {
			return
		}
		e.vim.pending_kind = .Search_Forward if forward else .Search_Backward
		clear(&e.vim.search_input)
	case .Search_Word_Forward:
		search_word(e, b, true)
	case .Search_Word_Backward:
		search_word(e, b, false)
	case .Repeat_Search_Next:
		do_search(e, b, e.vim.search_forward)
	case .Repeat_Search_Previous:
		do_search(e, b, !e.vim.search_forward)

	// Operators.
	case .Start_Delete_Operator:
		if terminal_blocks_edit(e) {
			return
		}
		start_operator(e, b, .Delete)
	case .Start_Change_Operator:
		if terminal_blocks_edit(e) {
			return
		}
		start_operator(e, b, .Change)
	case .Start_Yank_Operator:
		start_operator(e, b, .Yank)
	case .Start_Format_Operator:
		if terminal_blocks_edit(e) {
			return
		}
		start_operator(e, b, .Format)
	case .Start_Lowercase_Operator:
		if terminal_blocks_edit(e) {
			return
		}
		start_operator(e, b, .Lowercase)
	case .Start_Uppercase_Operator:
		if terminal_blocks_edit(e) {
			return
		}
		start_operator(e, b, .Uppercase)
	case .Start_Toggle_Case_Operator:
		if terminal_blocks_edit(e) {
			return
		}
		start_operator(e, b, .Toggle_Case)
	case .Word_End_Backward:
		motion_to(e, b, word_end_backward(b, false), .Inclusive)
	case .Word_End_Backward_Big:
		motion_to(e, b, word_end_backward(b, true), .Inclusive)
	case .Visual_Reselect:
		visual_reselect(e, b)
	case .Quit:
		e.quit_request = .Quit
	case .Picker_Keybindings:
		open_picker(e, .Keybindings)

	// Visual operations.
	case .Visual_Yank:
		visual_yank(e, b)
	case .Visual_Change:
		if terminal_blocks_edit(e) {
			visual_yank(e, b)
			_ = terminal_enter_insert(e)
			return
		}
		visual_change(e, b)
	case .Visual_Put_After:
		if terminal_put_yank(e) {
			return
		}
		visual_put(e, b, false)
	case .Visual_Put_Before:
		if terminal_put_yank(e) {
			return
		}
		visual_put(e, b, true)
	case .Visual_Swap_Anchor:
		if e.vim.mode == .Visual {
			previous := e.vim.anchor
			e.vim.anchor = b.cursor
			move_to(e, b, previous)
		}
	case .Visual_Indent:
		if terminal_blocks_edit(e) {
			return
		}
		visual_shift(e, b, true)
	case .Visual_Outdent:
		if terminal_blocks_edit(e) {
			return
		}
		visual_shift(e, b, false)
	case .Visual_Lowercase:
		if terminal_blocks_edit(e) {
			return
		}
		visual_case(e, b, .Lower)
	case .Visual_Uppercase:
		if terminal_blocks_edit(e) {
			return
		}
		visual_case(e, b, .Upper)
	case .Visual_Toggle_Case:
		if terminal_blocks_edit(e) {
			return
		}
		visual_case(e, b, .Toggle)
	case .Visual_Join:
		if terminal_blocks_edit(e) {
			return
		}
		visual_join(e, b)
	case .Visual_Format:
		// Visual `=` / `gq`: formats every line the selection touches, like `space l f`.
		if e.vim.mode == .Visual {
			first, last := visual_line_bounds(e, b)
			exit_visual(e, b)
			format_lines(e, b, first, last)
		}
	case .Visual_Replace_Char:
		if e.vim.mode == .Visual {
			e.vim.pending_kind = .Visual_Replace_Char
		}
	case .Visual_Block_Insert:
		visual_block_enter(e, b, false)
	case .Visual_Block_Append:
		visual_block_enter(e, b, true)
	case .Visual_Move_Down:
		visual_move_lines(e, b, true)
	case .Visual_Move_Up:
		visual_move_lines(e, b, false)
	case .Visual_Toggle_Comment:
		visual_toggle_comment(e, b)
	case .Start_Inner_Object:
		if e.vim.mode == .Visual {
			e.vim.pending_kind = .Inner_Object
		}
	case .Start_Around_Object:
		if e.vim.mode == .Visual {
			e.vim.pending_kind = .Around_Object
		}
	}
}

// --- Pending characters -------------------------------------------------------------------

// Text input while a character (or search query) is awaited.
@(private)
pending_text :: proc(e: ^Editor, b: ^buffer.Buffer, text: string) {
	kind := e.vim.pending_kind
	if kind == .Search_Forward || kind == .Search_Backward || kind == .Ex_Command || kind == .Line_Prompt {
		append(&e.vim.search_input, ..transmute([]u8)text)
		return
	}
	r, _ := utf8.decode_rune_in_string(text)
	e.vim.pending_kind = .None
	e.vim.motion = .None
	if r == utf8.RUNE_ERROR {
		finish_operator(e, b)
		return
	}
	#partial switch kind {
	case .Find_Forward:
		start_find(e, b, r, true, false)
	case .Find_Backward:
		start_find(e, b, r, false, false)
	case .Till_Forward:
		start_find(e, b, r, true, true)
	case .Till_Backward:
		start_find(e, b, r, false, true)
	case .Replace_Char:
		replace_char(e, b, r)
	case .Visual_Replace_Char:
		visual_replace(e, b, r)
	case .Set_Mark:
		set_mark(e, b, r)
	case .Goto_Mark:
		goto_mark(e, b, r, false)
	case .Goto_Mark_Line:
		goto_mark(e, b, r, true)
	case .Inner_Object, .Around_Object:
		count := max(e.vim.object_count, 1)
		e.vim.object_count = 0
		select_object(e, b, r, kind == .Around_Object, count)
	case .Macro_Register:
		macro_register(e, r)
		return
	case .Register_Name:
		select_register(e, r)
		return
	}
	finish_operator(e, b)
}

// Enter after `/` or `?`: runs the typed query (or the previous one when empty).
@(private)
commit_search :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	forward := e.vim.pending_kind == .Search_Forward
	e.vim.pending_kind = .None
	if focused == nil {
		reset_vim_pending(e)
		return
	}
	if len(e.vim.search_input) > 0 {
		delete(e.vim.search_query)
		e.vim.search_query = strings.clone(string(e.vim.search_input[:]))
	}
	clear(&e.vim.search_input)
	e.vim.search_forward = forward
	e.vim.motion = .None
	do_search(e, &focused.text, forward)
	finish_operator(e, &focused.text)
}

@(private)
rune_string :: proc(r: rune) -> string {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_rune(&sb, r)
	return strings.to_string(sb)
}

// Replaces text [start, end) with `text` as one undo step.
@(private)
replace_range :: proc(b: ^buffer.Buffer, start, end: int, text: string) {
	buffer.begin_group(b)
	if end > start {
		buffer.delete_range(b, start, end)
	}
	if len(text) > 0 {
		buffer.insert(b, start, text)
	}
	buffer.end_group(b)
}

@(private)
replace_char :: proc(e: ^Editor, b: ^buffer.Buffer, r: rune) {
	start := b.cursor
	if start < buffer.line_end(b, start) {
		replace_range(b, start, buffer.next_char(b, start), rune_string(r))
	}
	buffer.set_cursor(b, start)
	settle_normal(e, b)
	oil_maybe_apply(e, b)
}

@(private)
toggle_case_char :: proc(e: ^Editor, b: ^buffer.Buffer) {
	start := b.cursor
	if start >= buffer.line_end(b, start) {
		return
	}
	next := buffer.next_char(b, start)
	c := buffer.byte_at(b, start)
	if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') {
		flipped := [1]u8{c ~ 0x20}
		replace_range(b, start, next, string(flipped[:]))
	}
	buffer.set_cursor(b, next)
	settle_normal(e, b)
}

// --- Registers ----------------------------------------------------------------------------

// Yanks the whole lines from `first` to the end of the line ending at `last_end`, newline included.
@(private)
yank_lines :: proc(e: ^Editor, b: ^buffer.Buffer, first, last_end: int) {
	text, _ := buffer.text_slice(b, first, last_end, context.temp_allocator)
	set_register(e, strings.concatenate({text, "\n"}, context.temp_allocator), true)
}

@(private)
put_register :: proc(e: ^Editor, b: ^buffer.Buffer, after: bool) {
	selected := e.registers.selected
	reg, kind := register_for_put(e)
	if listing := oil_buffer_of(e, b); listing != nil && selected == 0 && len(e.oil_yank) > 0 && reg == e.vim.yank {
		oil_paste_yank(e, listing)
		settle_normal(e, b)
		return
	}
	if len(reg) == 0 {
		return
	}
	if kind == .Block {
		block_put(e, b, reg, after)
		return
	}
	linewise := kind == .Lines
	n := buffer.length(b)
	if linewise {
		target: int
		if after {
			line_end := buffer.line_end(b, b.cursor)
			if line_end >= n {
				// Last line has no trailing newline: add one before the put lines.
				text := strings.concatenate({"\n", strings.trim_suffix(reg, "\n")}, context.temp_allocator)
				buffer.insert(b, n, text)
				target = n + 1
			} else {
				buffer.insert(b, line_end + 1, reg)
				target = line_end + 1
			}
		} else {
			target = buffer.line_start(b, b.cursor)
			buffer.insert(b, target, reg)
		}
		buffer.set_cursor(b, first_non_blank(b, target))
		settle_normal(e, b)
		oil_maybe_apply(e, b)
		return
	}
	pos := b.cursor
	if after && pos < buffer.line_end(b, pos) {
		pos = buffer.next_char(b, pos)
	}
	buffer.insert(b, pos, reg)
	if strings.contains_rune(reg, '\n') {
		buffer.set_cursor(b, pos)
	} else {
		buffer.set_cursor(b, buffer.prev_char(b, pos + len(reg)))
	}
	settle_normal(e, b)
	oil_maybe_apply(e, b)
}

// --- Operators ----------------------------------------------------------------------------

// `d`, `c`, `y`, `gq`: waits for a motion. The same operator again (`dd`) works on the line.
@(private)
start_operator :: proc(e: ^Editor, b: ^buffer.Buffer, op: Operator) {
	if e.vim.mode == .Visual {
		return
	}
	if e.vim.operator == .None {
		e.vim.operator = op
		e.vim.op_origin = b.cursor
		return
	}
	pending := e.vim.operator
	e.vim.operator = .None
	if pending == op {
		origin := e.vim.op_origin
		operate_lines(e, b, op, origin, origin, count_lines_end(e, b, origin))
	}
}

// Runs the pending operator over the range the last motion produced. Does nothing while a
// character is still awaited, and drops the operator when the motion did not run or failed.
@(private)
finish_operator :: proc(e: ^Editor, b: ^buffer.Buffer) {
	op := e.vim.operator
	if op == .None || e.vim.pending_kind != .None {
		return
	}
	e.vim.operator = .None
	kind := e.vim.motion
	if kind == .None || kind == .Failed {
		return
	}
	run_operator(e, b, op, e.vim.op_origin, e.vim.motion_target, kind)
}

@(private)
run_operator :: proc(e: ^Editor, b: ^buffer.Buffer, op: Operator, origin, target: int, kind: Motion_Kind) {
	// `=` is linewise whatever the motion (`=w` formats the cursor line, as in Vim).
	if kind == .Linewise || op == .Format {
		operate_lines(e, b, op, origin, min(origin, target), max(origin, target))
		return
	}
	n := buffer.length(b)
	start := min(origin, target)
	end := max(origin, target)
	#partial switch kind {
	case .Inclusive:
		if end < n && buffer.byte_at(b, end) != '\n' {
			end = buffer.next_char(b, end)
		}
	case .Word_Forward:
		if op == .Change && target > origin && class_at(b, origin) != .Blank {
			// `cw` on a word acts like `ce`: it does not eat the whitespace after it.
			class := class_at(b, origin)
			end = origin
			for end < n && class_at(b, end) == class {
				end += 1
			}
		} else if target > origin && buffer.line_start(b, target) > buffer.line_start(b, origin) {
			// `dw` on the last word of a line stops at the end of that word.
			for end > start && class_at(b, end - 1) == .Blank {
				end -= 1
			}
		}
	case .Exclusive:
		// An exclusive motion that ends in column 0 stops at the end of the previous line.
		if end > start && end == buffer.line_start(b, end) && buffer.byte_at(b, end - 1) == '\n' {
			end -= 1
		}
	}
	switch op {
	case .Delete:
		if terminal_blocks_edit(e) {
			if end > start {
				yank_range(e, b, start, end)
				start_yank_flash(e, b, start, end)
			}
			buffer.set_cursor(b, start)
			settle_normal(e, b)
			return
		}
		if end > start {
			yank_range(e, b, start, end)
			buffer.delete_range(b, start, end)
		}
		buffer.set_cursor(b, start)
		settle_normal(e, b)
	case .Yank:
		if end > start {
			yank_range(e, b, start, end)
			start_yank_flash(e, b, start, end)
		}
		buffer.set_cursor(b, start)
		settle_normal(e, b)
	case .Change:
		if terminal_blocks_edit(e) {
			if end > start {
				yank_range(e, b, start, end)
			}
			_ = terminal_enter_insert(e)
			return
		}
		if end > start {
			yank_range(e, b, start, end)
		}
		enter_insert(e, b, start)
		if end > start {
			buffer.delete_range(b, start, end)
		}
	case .Lowercase, .Uppercase, .Toggle_Case:
		if terminal_blocks_edit(e) {
			buffer.set_cursor(b, start)
			settle_normal(e, b)
			return
		}
		case_range(b, start, end, case_change_of(op))
		buffer.set_cursor(b, start)
		settle_normal(e, b)
	case .Format:
	// Unreachable: Format is always routed to operate_lines above.
	case .None:
		buffer.set_cursor(b, start)
		settle_normal(e, b)
	}
}

// Applies `op` to whole lines: from the line holding `start` to the one holding `end`.
@(private)
operate_lines :: proc(e: ^Editor, b: ^buffer.Buffer, op: Operator, origin, start, end: int) {
	n := buffer.length(b)
	first := buffer.line_start(b, start)
	last_end := buffer.line_end(b, end)
	switch op {
	case .Yank:
		yank_lines(e, b, first, last_end)
		if listing := oil_buffer_of(e, b); listing != nil {
			oil_yank_capture(e, listing, first, last_end)
		} else {
			oil_yank_clear(e)
		}
		start_yank_flash(e, b, first, min(last_end + 1, buffer.length(b)))
		buffer.set_cursor(b, start)
		settle_normal(e, b)
	case .Delete:
		yank_lines(e, b, first, last_end)
		if listing := oil_buffer_of(e, b); listing != nil {
			oil_yank_capture(e, listing, first, last_end)
		} else {
			oil_yank_clear(e)
		}
		if terminal_blocks_edit(e) {
			start_yank_flash(e, b, first, min(last_end + 1, buffer.length(b)))
			buffer.set_cursor(b, first_non_blank(b, first))
			settle_normal(e, b)
			return
		}
		del_start := first
		del_end := last_end
		if last_end < n {
			del_end = last_end + 1
		} else if first > 0 {
			del_start = first - 1
		}
		buffer.delete_range(b, del_start, del_end)
		buffer.set_cursor(b, first_non_blank(b, min(del_start, buffer.length(b))))
		settle_normal(e, b)
		oil_maybe_apply(e, b)
	case .Change:
		yank_lines(e, b, first, last_end)
		if terminal_blocks_edit(e) {
			_ = terminal_enter_insert(e)
			return
		}
		enter_insert(e, b, first)
		if last_end > first {
			buffer.delete_range(b, first, last_end)
		}
	case .Lowercase, .Uppercase, .Toggle_Case:
		if terminal_blocks_edit(e) {
			buffer.set_cursor(b, first)
			settle_normal(e, b)
			return
		}
		case_range(b, first, last_end, case_change_of(op))
		buffer.set_cursor(b, first)
		settle_normal(e, b)
	case .Format:
		if terminal_blocks_edit(e) {
			return
		}
		format_lines(e, b, first, last_end)
	case .None:
		buffer.set_cursor(b, first)
		settle_normal(e, b)
	}
}

// The formatting operator (`==`, `{count}==`, `=ap`, `=j`, Visual `=` / `gq`): asks the focused
// Buffer's Language Server to format the lines from the one holding `first` to the one holding
// `last` (textDocument/rangeFormatting through lsp_format_lines). Servers that only advertise
// documentFormattingProvider (OLS) fall back to formatting the whole document — same practical
// outcome as Rust's workspace.format path. Edits arrive asynchronously as one undo step; with no
// server the statusline says why instead of the keys silently doing nothing.
@(private)
format_lines :: proc(e: ^Editor, b: ^buffer.Buffer, first, last: int) {
	buffer.set_cursor(b, first_non_blank(b, buffer.line_start(b, first)))
	settle_normal(e, b)
	lsp_format_lines(e, first, last)
}

// --- Motions ------------------------------------------------------------------------------

@(private)
goto_screen_line :: proc(e: ^Editor, b: ^buffer.Buffer, which: int) {
	lines := buffer.line_count(b)
	line := 0
	if view := view_buffer(e, b); view != nil {
		line = screen_target_line(e, view, which)
	} else {
		switch which {
		case 1:
			line = (lines - 1) / 2
		case 2:
			line = lines - 1
		}
	}
	line = clamp(line, 0, lines - 1)
	motion_to(e, b, first_non_blank(b, buffer.offset_of_line(b, line)), .Linewise)
}

@(private)
line_is_empty :: proc(b: ^buffer.Buffer, line_start: int) -> bool {
	return buffer.line_end(b, line_start) == line_start
}

// Vim `}`: the next empty line after the current paragraph (buffer end when there is none).
@(private)
paragraph_forward :: proc(b: ^buffer.Buffer) -> int {
	n := buffer.length(b)
	line := buffer.line_start(b, b.cursor)
	for line < n && line_is_empty(b, line) {
		line += 1
	}
	for {
		end := buffer.line_end(b, line)
		if end == line {
			return line
		}
		if end >= n {
			return n
		}
		line = end + 1
	}
	return n
}

// Vim `{`: the previous empty line before the current paragraph (buffer start when none).
@(private)
paragraph_backward :: proc(b: ^buffer.Buffer) -> int {
	line := buffer.line_start(b, b.cursor)
	for line > 0 && line_is_empty(b, line) {
		line = buffer.line_start(b, line - 1)
	}
	for line > 0 {
		line = buffer.line_start(b, line - 1)
		if line_is_empty(b, line) {
			return line
		}
	}
	return 0
}

// A sentence starts at the first non-blank after `.`, `!` or `?` plus whitespace, or after a
// blank line.
@(private)
is_sentence_start :: proc(b: ^buffer.Buffer, i: int) -> bool {
	if class_at(b, i) == .Blank {
		return false
	}
	if i == 0 {
		return true
	}
	k := i - 1
	if class_at(b, k) != .Blank {
		return false
	}
	newlines := 0
	for k >= 0 && class_at(b, k) == .Blank {
		if buffer.byte_at(b, k) == '\n' {
			newlines += 1
		}
		k -= 1
	}
	if k < 0 || newlines >= 2 {
		return true
	}
	c := buffer.byte_at(b, k)
	return c == '.' || c == '!' || c == '?'
}

@(private)
sentence_forward :: proc(b: ^buffer.Buffer) -> int {
	n := buffer.length(b)
	for i := b.cursor + 1; i < n; i += 1 {
		if is_sentence_start(b, i) {
			return i
		}
	}
	return n
}

@(private)
sentence_backward :: proc(b: ^buffer.Buffer) -> int {
	for i := b.cursor - 1; i >= 0; i -= 1 {
		if is_sentence_start(b, i) {
			return i
		}
	}
	return 0
}

@(private)
bracket_partner :: proc(c: u8) -> (partner: u8, forward: bool) {
	switch c {
	case '(':
		return ')', true
	case '[':
		return ']', true
	case '{':
		return '}', true
	case ')':
		return '(', false
	case ']':
		return '[', false
	case '}':
		return '{', false
	}
	return 0, false
}

// Vim `%`: the bracket matching the first bracket at or after `from` on its line.
@(private)
match_pair_target :: proc(b: ^buffer.Buffer, from: int) -> (target: int, ok: bool) {
	end := buffer.line_end(b, from)
	i := from
	for i < end {
		if partner, _ := bracket_partner(buffer.byte_at(b, i)); partner != 0 {
			break
		}
		i += 1
	}
	if i >= end {
		return 0, false
	}
	open := buffer.byte_at(b, i)
	partner, forward := bracket_partner(open)
	depth := 0
	if forward {
		for j := i; j < buffer.length(b); j += 1 {
			c := buffer.byte_at(b, j)
			if c == open {
				depth += 1
			} else if c == partner {
				depth -= 1
				if depth == 0 {
					return j, true
				}
			}
		}
	} else {
		for j := i; j >= 0; j -= 1 {
			c := buffer.byte_at(b, j)
			if c == open {
				depth += 1
			} else if c == partner {
				depth -= 1
				if depth == 0 {
					return j, true
				}
			}
		}
	}
	return 0, false
}

// --- Find on the line ---------------------------------------------------------------------

@(private)
matches_at :: proc(b: ^buffer.Buffer, i: int, s: string) -> bool {
	if len(s) == 0 || i < 0 || i + len(s) > buffer.length(b) {
		return false
	}
	for k in 0 ..< len(s) {
		if buffer.byte_at(b, i + k) != s[k] {
			return false
		}
	}
	return true
}

// The offset `f`/`F`/`t`/`T` lands on. A repeated `t`/`T` skips a character adjacent to the cursor.
@(private)
find_char_target :: proc(
	b: ^buffer.Buffer,
	r: rune,
	forward, till, repeat: bool,
) -> (
	target: int,
	ok: bool,
) {
	s := rune_string(r)
	line_start := buffer.line_start(b, b.cursor)
	line_end := buffer.line_end(b, b.cursor)
	if forward {
		i := buffer.next_char(b, b.cursor)
		if till && repeat {
			i = buffer.next_char(b, i)
		}
		for i < line_end {
			if matches_at(b, i, s) {
				return till ? buffer.prev_char(b, i) : i, true
			}
			i = buffer.next_char(b, i)
		}
		return 0, false
	}
	if b.cursor <= line_start {
		return 0, false
	}
	i := buffer.prev_char(b, b.cursor)
	if till && repeat {
		if i <= line_start {
			return 0, false
		}
		i = buffer.prev_char(b, i)
	}
	for {
		if matches_at(b, i, s) {
			return till ? buffer.next_char(b, i) : i, true
		}
		if i <= line_start {
			return 0, false
		}
		i = buffer.prev_char(b, i)
	}
	return 0, false
}

@(private)
do_find :: proc(e: ^Editor, b: ^buffer.Buffer, r: rune, forward, till, repeat: bool) {
	target, ok := find_char_target(b, r, forward, till, repeat)
	if !ok {
		motion_fail(e)
		return
	}
	motion_to(e, b, target, forward ? Motion_Kind.Inclusive : Motion_Kind.Exclusive)
}

@(private)
start_find :: proc(e: ^Editor, b: ^buffer.Buffer, r: rune, forward, till: bool) {
	e.vim.last_find_char = r
	e.vim.last_find_forward = forward
	e.vim.last_find_till = till
	do_find(e, b, r, forward, till, false)
}

@(private)
repeat_find :: proc(e: ^Editor, b: ^buffer.Buffer, reverse: bool) {
	if e.vim.last_find_char == 0 {
		motion_fail(e)
		return
	}
	forward := e.vim.last_find_forward != reverse
	do_find(e, b, e.vim.last_find_char, forward, e.vim.last_find_till, true)
}

// --- Marks --------------------------------------------------------------------------------

// A mark is owned by the Buffer it was set in (`buffer.Mark`, a line and column), not by a global
// table of offsets. The Buffer moves it when whole lines are added or removed above it and puts
// it back on undo, and it is freed with the Buffer, so a mark whose Buffer was closed simply no
// longer exists. Vim state therefore only needs to find which Buffer holds a name.
//
// Rust keeps one global `{buffer_id, point}` per name: the point drifts as lines are inserted
// above it, and the id dangles after the Buffer closes. Like Rust (and unlike Vim's per-file
// lowercase marks), a name is unique across all Buffers of all Workspaces, so `'a` from another
// Buffer or Workspace returns to where `ma` was typed.

// `m{name}`: moves mark `name` to the cursor of `b`, taking it away from any other Buffer.
@(private)
set_mark :: proc(e: ^Editor, b: ^buffer.Buffer, name: rune) {
	for &workspace in e.model.window.workspaces {
		for &other in workspace.buffers {
			buffer.remove_mark(&other.text, name)
		}
	}
	buffer.set_mark(b, name, b.cursor)
}

// The Workspace (index) and Buffer holding mark `name`, and where the mark sits in it.
@(private)
find_mark :: proc(e: ^Editor, name: rune) -> (workspace: int, owner: ^model.Buffer, offset: int, ok: bool) {
	for &candidate_workspace, i in e.model.window.workspaces {
		for &candidate in candidate_workspace.buffers {
			if at, found := buffer.mark_offset(&candidate.text, name); found {
				return i, &candidate, at, true
			}
		}
	}
	return 0, nil, 0, false
}

// `` `{name} `` (exact) and `'{name}` (`linewise`, first non-blank), in Normal and Visual mode.
// A mark in `b` is an ordinary motion, so operators and Visual mode work over it. A mark in
// another Buffer switches to its Workspace and focuses that Buffer first (a jump, not a motion:
// an operator or Visual selection cannot span two Buffers, so those fail instead). An unknown
// mark fails and leaves the cursor alone.
@(private)
goto_mark :: proc(e: ^Editor, b: ^buffer.Buffer, name: rune, linewise: bool) {
	index, owner, offset, ok := find_mark(e, name)
	if !ok {
		motion_fail(e)
		return
	}
	if &owner.text != b {
		if e.vim.operator != .None || e.vim.mode != .Normal {
			motion_fail(e)
			return
		}
		if current := model.active_workspace(&e.model); current != nil && model.popup_focused(current) {
			model.close_popup(current)
		}
		switch_workspace(e, index)
		if !model.focus_buffer(model.active_workspace(&e.model), owner.id) {
			motion_fail(e)
			return
		}
	}
	text := &owner.text
	target := first_non_blank(text, offset) if linewise else offset
	motion_to(e, text, target, .Linewise if linewise else .Exclusive)
	if e.vim.operator == .None {
		ensure_cursor_visible(e, owner)
	}
}

// --- Search -------------------------------------------------------------------------------

// `search_find` (search_match.odin) is the matcher shared with the `/` popup: smartcase,
// exact first, fuzzy within a line when nothing matches exactly.
@(private)
do_search :: proc(e: ^Editor, b: ^buffer.Buffer, forward: bool) {
	if len(e.vim.search_query) == 0 {
		motion_fail(e)
		return
	}
	from := forward ? b.cursor + 1 : b.cursor
	target, ok := search_find(b, e.vim.search_query, from, forward)
	if !ok {
		motion_fail(e)
		return
	}
	motion_to(e, b, target, .Exclusive)
}

// `*` / `#`: searches for the word under (or after) the cursor.
@(private)
search_word :: proc(e: ^Editor, b: ^buffer.Buffer, forward: bool) {
	line_start := buffer.line_start(b, b.cursor)
	line_end := buffer.line_end(b, b.cursor)
	i := b.cursor
	for i < line_end && class_at(b, i) != .Word {
		i += 1
	}
	if i >= line_end {
		motion_fail(e)
		return
	}
	ws := i
	for ws > line_start && class_at(b, ws - 1) == .Word {
		ws -= 1
	}
	we := i
	for we < line_end && class_at(b, we) == .Word {
		we += 1
	}
	word, _ := buffer.text_slice(b, ws, we, context.temp_allocator)
	delete(e.vim.search_query)
	// Lowercased so smartcase treats it as case-insensitive: `*` on `Foo` also finds `foo` and
	// `FOO` (Vim's `*` ignores smartcase too), and `n` / `N` repeat it the same way.
	e.vim.search_query = strings.to_lower(word)
	e.vim.search_forward = forward
	target, ok := search_find(b, e.vim.search_query, forward ? we : ws, forward)
	if !ok {
		motion_fail(e)
		return
	}
	motion_to(e, b, target, .Exclusive)
}

// --- Visual operations --------------------------------------------------------------------

// Block Visual (`ctrl+v`): the Visual operators below hand it to vim_block.odin, which edits the
// rectangle instead of the char-wise span selection() returns.
@(private)
visual_is_block :: proc(e: ^Editor) -> bool {
	return e.vim.mode == .Visual && e.vim.visual_block
}

// Text of [start, end) for a register; line-wise text always ends with a newline.
@(private)
register_text :: proc(b: ^buffer.Buffer, start, end: int, linewise: bool) -> string {
	text, _ := buffer.text_slice(b, start, end, context.temp_allocator)
	if linewise && !strings.has_suffix(text, "\n") {
		return strings.concatenate({text, "\n"}, context.temp_allocator)
	}
	return text
}

// Deletion range for a selection; a line-wise selection of the last line also takes the newline
// before it so no empty line is left behind.
@(private)
deletion_range :: proc(e: ^Editor, b: ^buffer.Buffer, start, end: int) -> (del_start: int, from_end: bool) {
	if e.vim.visual_linewise && end > start && end == buffer.length(b) && start > 0 && buffer.byte_at(b, end - 1) != '\n' {
		return start - 1, true
	}
	return start, false
}

@(private)
visual_delete :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if visual_is_block(e) {
		block_delete(e, b)
		return
	}
	start, end, ok := selection(e, b)
	if !ok {
		return
	}
	cursor_to := start
	if end > start {
		set_register(e, register_text(b, start, end, e.vim.visual_linewise), e.vim.visual_linewise)
		del_start, _ := deletion_range(e, b, start, end)
		buffer.delete_range(b, del_start, end)
		cursor_to = del_start
	}
	buffer.set_cursor(b, cursor_to)
	exit_visual(e, b)
}

@(private)
visual_yank :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if visual_is_block(e) {
		block_yank(e, b)
		return
	}
	start, end, ok := selection(e, b)
	if !ok {
		return
	}
	set_register(e, register_text(b, start, end, e.vim.visual_linewise), e.vim.visual_linewise)
	start_yank_flash(e, b, start, end)
	buffer.set_cursor(b, min(e.vim.anchor, b.cursor))
	exit_visual(e, b)
}

@(private)
visual_change :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if visual_is_block(e) {
		block_change(e, b)
		return
	}
	start, end, ok := selection(e, b)
	if !ok {
		return
	}
	linewise := e.vim.visual_linewise
	set_register(e, register_text(b, start, end, linewise), linewise)
	if linewise && end > start && buffer.byte_at(b, end - 1) == '\n' {
		end -= 1
	}
	e.vim.visual_linewise = false
	e.vim.visual_block = false
	enter_insert(e, b, start)
	if end > start {
		buffer.delete_range(b, start, end)
	}
}

// `p` / `P` over a selection: replaces it with the register. `p` stores the replaced text in the
// register; `P` leaves the register alone.
@(private)
visual_put :: proc(e: ^Editor, b: ^buffer.Buffer, keep_register: bool) {
	if visual_is_block(e) {
		block_put_over(e, b, keep_register)
		return
	}
	start, end, ok := selection(e, b)
	if !ok {
		return
	}
	reg, reg_kind := register_for_put(e)
	reg_lines := reg_kind == .Lines
	sel_lines := e.vim.visual_linewise
	removed := register_text(b, start, end, sel_lines)
	del_start, from_end := deletion_range(e, b, start, end)

	buffer.begin_group(b)
	if end > del_start {
		buffer.delete_range(b, del_start, end)
	}
	cursor_to := del_start
	if len(reg) > 0 {
		text := reg
		if sel_lines && !reg_lines {
			text = strings.concatenate({reg, "\n"}, context.temp_allocator)
		}
		if from_end {
			text = strings.concatenate({"\n", strings.trim_suffix(text, "\n")}, context.temp_allocator)
			cursor_to = del_start + 1
		}
		buffer.insert(b, del_start, text)
	}
	buffer.end_group(b)

	if !keep_register {
		set_register(e, removed, sel_lines)
	}
	buffer.set_cursor(b, cursor_to)
	exit_visual(e, b)
}

// Start of the first and start of the last line touched by the selection.
@(private)
visual_line_bounds :: proc(e: ^Editor, b: ^buffer.Buffer) -> (first, last: int) {
	lo := min(e.vim.anchor, b.cursor)
	hi := max(e.vim.anchor, b.cursor)
	return buffer.line_start(b, lo), buffer.line_start(b, hi)
}

// `>` / `<`: indents or outdents every selected line by one tab (outdent also strips up to four spaces).
@(private)
visual_shift :: proc(e: ^Editor, b: ^buffer.Buffer, indent: bool) {
	if e.vim.mode != .Visual {
		return
	}
	first, last := visual_line_bounds(e, b)
	unit := "\t"
	width := 4
	if focused := model.focused_buffer(&e.model); focused != nil {
		ind := buffer_indent(e, focused)
		unit, width = ind.unit, ind.width
	}
	buffer.begin_group(b)
	line := last
	for {
		if indent {
			if !line_is_empty(b, line) {
				buffer.insert(b, line, unit)
			}
		} else if buffer.byte_at(b, line) == '\t' && !line_is_empty(b, line) {
			buffer.delete_range(b, line, line + 1)
		} else {
			count := 0
			end := buffer.line_end(b, line)
			for line + count < end && count < width && buffer.byte_at(b, line + count) == ' ' {
				count += 1
			}
			if count > 0 {
				buffer.delete_range(b, line, line + count)
			}
		}
		if line <= first {
			break
		}
		line = buffer.line_start(b, line - 1)
	}
	buffer.end_group(b)
	buffer.set_cursor(b, first_non_blank(b, first))
	exit_visual(e, b)
}

@(private)
Case_Change :: enum {
	Lower,
	Upper,
	Toggle,
}

@(private)
visual_case :: proc(e: ^Editor, b: ^buffer.Buffer, change: Case_Change) {
	if visual_is_block(e) {
		block_rewrite(e, b, change)
		return
	}
	start, end, ok := selection(e, b)
	if !ok {
		return
	}
	case_range(b, start, end, change)
	buffer.set_cursor(b, start)
	exit_visual(e, b)
}

@(private)
case_change_of :: proc(op: Operator) -> Case_Change {
	#partial switch op {
	case .Lowercase:
		return .Lower
	case .Uppercase:
		return .Upper
	}
	return .Toggle
}

// `guu`, `gUU`, `g~~` (and `gugu`, via start_operator): the case operator's own last key applies
// it to whole lines.
@(private)
case_operator_doubled :: proc(e: ^Editor, b: ^buffer.Buffer, chord: input.Chord) -> bool {
	key: rune
	#partial switch e.vim.operator {
	case .Lowercase:
		key = 'u'
	case .Uppercase:
		key = 'U'
	case .Toggle_Case:
		key = '~'
	case:
		return false
	}
	if chord.key != key || (chord.mods - input.Modifiers{.Shift}) != {} {
		return false
	}
	op := e.vim.operator
	e.vim.operator = .None
	origin := e.vim.op_origin
	operate_lines(e, b, op, origin, origin, count_lines_end(e, b, origin))
	return true
}

// Changes the letter case of bytes [start, end) as one edit.
@(private)
case_range :: proc(b: ^buffer.Buffer, start, end: int, change: Case_Change) {
	if end <= start {
		return
	}
	text, _ := buffer.text_slice(b, start, end, context.temp_allocator)
	if out := case_text(text, change); out != text {
		replace_range(b, start, end, out)
	}
}

// `text` with its ASCII letters' case changed (temp memory).
@(private)
case_text :: proc(text: string, change: Case_Change) -> string {
	out := make([]u8, len(text), context.temp_allocator)
	for i in 0 ..< len(text) {
		c := text[i]
		is_lower := c >= 'a' && c <= 'z'
		is_upper := c >= 'A' && c <= 'Z'
		switch change {
		case .Lower:
			if is_upper {
				c += 'a' - 'A'
			}
		case .Upper:
			if is_lower {
				c -= 'a' - 'A'
			}
		case .Toggle:
			if is_lower || is_upper {
				c ~= 0x20
			}
		}
		out[i] = c
	}
	return string(out)
}

// `gv`: selects the last Visual selection of this Buffer again.
@(private)
visual_reselect :: proc(e: ^Editor, b: ^buffer.Buffer) {
	last := e.vim.last_visual
	if !last.valid || last.text != b {
		return
	}
	n := buffer.length(b)
	e.vim.mode = .Visual
	e.vim.anchor = clamp(last.anchor, 0, n)
	e.vim.visual_linewise = last.linewise
	e.vim.visual_block = last.block
	buffer.set_cursor(b, clamp(last.cursor, 0, n))
}

// Joins the selected lines (the current and next line when one is selected) with single spaces.
@(private)
visual_join :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if e.vim.mode != .Visual {
		return
	}
	first, last := visual_line_bounds(e, b)
	first_line, _ := buffer.line_col(b, first)
	last_line, _ := buffer.line_col(b, last)
	joins := max(last_line - first_line, 1)
	join_at := first
	buffer.begin_group(b)
	for _ in 0 ..< joins {
		end := buffer.line_end(b, first)
		if end >= buffer.length(b) {
			break
		}
		next := end + 1
		for next < buffer.length(b) && (buffer.byte_at(b, next) == ' ' || buffer.byte_at(b, next) == '\t') {
			next += 1
		}
		need_space :=
			next < buffer.length(b) &&
			buffer.byte_at(b, next) != '\n' &&
			end > first &&
			class_at(b, end - 1) != .Blank
		buffer.delete_range(b, end, next)
		if need_space {
			buffer.insert(b, end, " ")
		}
		join_at = end
	}
	buffer.end_group(b)
	buffer.set_cursor(b, join_at)
	exit_visual(e, b)
}

// `J` / `K` in Visual mode: moves the selected lines down or up one line.
@(private)
visual_move_lines :: proc(e: ^Editor, b: ^buffer.Buffer, down: bool) {
	if e.vim.mode != .Visual {
		return
	}
	first, last := visual_line_bounds(e, b)
	last_end := buffer.line_end(b, last)
	if down {
		if last_end >= buffer.length(b) {
			return
		}
		next_end := buffer.line_end(b, last_end + 1)
		next_text, _ := buffer.text_slice(b, last_end + 1, next_end, context.temp_allocator)
		shift := len(next_text) + 1
		cursor_to := b.cursor + shift
		buffer.begin_group(b)
		buffer.delete_range(b, last_end, next_end)
		buffer.insert(b, first, strings.concatenate({next_text, "\n"}, context.temp_allocator))
		buffer.end_group(b)
		e.vim.anchor += shift
		buffer.set_cursor(b, cursor_to)
		return
	}
	if first == 0 {
		return
	}
	prev := buffer.line_start(b, first - 1)
	prev_text, _ := buffer.text_slice(b, prev, first - 1, context.temp_allocator)
	shift := first - prev
	cursor_to := b.cursor - shift
	buffer.begin_group(b)
	buffer.delete_range(b, prev, first)
	buffer.insert(b, last_end - shift, strings.concatenate({"\n", prev_text}, context.temp_allocator))
	buffer.end_group(b)
	e.vim.anchor -= shift
	buffer.set_cursor(b, cursor_to)
}

// `g c` in Visual mode: toggles the language line-comment token on the selected lines.
@(private)
visual_toggle_comment :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if e.vim.mode != .Visual {
		return
	}
	first, last := visual_line_bounds(e, b)
	toggle_comment_lines(e, b, first, last)
	buffer.set_cursor(b, first)
	exit_visual(e, b)
}

// Offset of the first non-blank on the line starting at `line` (the line end when all blank).
@(private)
first_non_blank_raw :: proc(b: ^buffer.Buffer, line: int) -> int {
	i := line
	end := buffer.line_end(b, line)
	for i < end && (buffer.byte_at(b, i) == ' ' || buffer.byte_at(b, i) == '\t') {
		i += 1
	}
	return i
}

// `I` / `A` in Visual mode. In Block Visual they insert on every row of the block
// (block_insert_start); in char and line Visual, Insert mode starts at the start (or just after
// the end) of the selection and edits only that line.
@(private)
visual_block_enter :: proc(e: ^Editor, b: ^buffer.Buffer, append_after: bool) {
	if e.vim.mode != .Visual {
		return
	}
	if e.vim.visual_block {
		block_insert_start(e, b, append_after)
		return
	}
	lo := min(e.vim.anchor, b.cursor)
	hi := max(e.vim.anchor, b.cursor)
	linewise := e.vim.visual_linewise
	e.vim.visual_linewise = false
	e.vim.visual_block = false
	if append_after {
		at := min(buffer.next_char(b, hi), buffer.line_end(b, hi))
		if linewise {
			at = buffer.line_end(b, hi)
		}
		enter_insert(e, b, at)
		return
	}
	enter_insert(e, b, linewise ? buffer.line_start(b, lo) : lo)
}

@(private)
visual_replace :: proc(e: ^Editor, b: ^buffer.Buffer, r: rune) {
	if visual_is_block(e) {
		block_rewrite(e, b, .Toggle, r)
		return
	}
	start, end, ok := selection(e, b)
	if !ok {
		return
	}
	text, _ := buffer.text_slice(b, start, end, context.temp_allocator)
	sb := strings.builder_make(context.temp_allocator)
	for c in text {
		if c == '\n' {
			strings.write_byte(&sb, '\n')
		} else {
			strings.write_rune(&sb, r)
		}
	}
	replace_range(b, start, end, strings.to_string(sb))
	buffer.set_cursor(b, start)
	exit_visual(e, b)
}

// --- Visual text objects ------------------------------------------------------------------

@(private)
select_visual_range :: proc(e: ^Editor, b: ^buffer.Buffer, start, last: int) {
	// Operator pending (`diw`, `ci"`): the object is the operator's range. An empty inner object
	// (`ci(` on `()`) is a zero-width range at `start`, so `c` still enters Insert there.
	if e.vim.operator != .None && e.vim.mode != .Visual {
		e.vim.op_origin = start
		if last < start {
			e.vim.motion_target = start
			e.vim.motion = .Exclusive
		} else {
			e.vim.motion_target = last
			e.vim.motion = .Inclusive
		}
		return
	}
	if last < start {
		return
	}
	e.vim.anchor = start
	move_to(e, b, last)
}

// Characterwise object over `[start, end)` (`is`, `at`, `iw`, …). With an operator it is an
// .Object motion, which run_operator takes as-is: an inclusive motion would refuse to step past a
// final newline (`dit` on a multi-line `<div>` kept the newline before `</div>` while `vitd`
// removed it). Visual mode selects the same bytes, ending on `end - 1`.
@(private)
select_char_range :: proc(e: ^Editor, b: ^buffer.Buffer, start, end: int) {
	if e.vim.operator != .None && e.vim.mode != .Visual {
		e.vim.op_origin = start
		e.vim.motion_target = max(start, end)
		e.vim.motion = .Object
		return
	}
	if end <= start {
		return
	}
	e.vim.anchor = start
	// Not move_to: it keeps the cursor off a '\n', and the object may end on one (`vit` on a
	// multi-line element selects the newline before the closing tag).
	buffer.set_cursor(b, end - 1)
	_, e.vim.want_col = buffer.line_col(b, b.cursor)
}

// Linewise object (`ip`/`ap`) over lines `first`..`last`. With an operator it is a .Linewise
// motion, so it runs through operate_lines exactly like `dd`/`yy` (linewise register, whole
// lines removed). In Visual mode it switches to line Visual, as `vip` does in Vim.
@(private)
select_line_range :: proc(e: ^Editor, b: ^buffer.Buffer, first, last: int) {
	first_off := buffer.offset_of_line(b, first)
	last_off := buffer.offset_of_line(b, last)
	if e.vim.operator != .None && e.vim.mode != .Visual {
		e.vim.op_origin = first_off
		e.vim.motion_target = last_off
		e.vim.motion = .Linewise
		return
	}
	e.vim.visual_linewise = true
	e.vim.visual_block = false
	e.vim.anchor = first_off
	move_to(e, b, last_off)
}

// `count` is the count typed around the object (`d2ap`, `2dap`, `v2is`, `d3iw`); the word,
// paragraph, sentence and tag objects use it, the delimiter objects ignore it.
@(private)
select_object :: proc(e: ^Editor, b: ^buffer.Buffer, r: rune, around: bool, count := 1) {
	switch r {
	case 'p':
		if first, last, ok := paragraph_object(b, b.cursor, around, count); ok {
			select_line_range(e, b, first, last)
		}
	case 's':
		if start, end, ok := sentence_object(b, b.cursor, around, count); ok {
			select_char_range(e, b, start, end)
		}
	case 't':
		if start, end, ok := tag_object(b, b.cursor, around, count); ok {
			select_char_range(e, b, start, end)
		}
	case 'w', 'W':
		select_word_object(e, b, around, r == 'W', count)
	case '(', ')', 'b':
		select_pair_object(e, b, '(', ')', around)
	case '{', '}', 'B':
		select_pair_object(e, b, '{', '}', around)
	case '[', ']':
		select_pair_object(e, b, '[', ']', around)
	case '<', '>':
		select_pair_object(e, b, '<', '>', around)
	case '"', '\'', '`':
		select_quote_object(e, b, u8(r), around)
	}
}

// `iw`/`aw` with a count, as in Vim: for `iw` every run of word characters, punctuation or
// whitespace is one unit (`d3iw` on "one two three" removes "one two"); for `aw` each unit is a
// word plus the whitespace after it (`d2aw` removes "one two "). When no whitespace follows the
// last word, `aw` takes the whitespace before the first one instead. The object stays on the
// cursor's line.
@(private)
select_word_object :: proc(e: ^Editor, b: ^buffer.Buffer, around, big: bool, count := 1) {
	line_start := buffer.line_start(b, b.cursor)
	line_end := buffer.line_end(b, b.cursor)
	if b.cursor >= line_end {
		return
	}
	run_end :: proc(b: ^buffer.Buffer, i, line_end: int, big: bool) -> int {
		class := class_at(b, i, big)
		j := i + 1
		for j < line_end && class_at(b, j, big) == class {
			j += 1
		}
		return j
	}
	class := class_at(b, b.cursor, big)
	start := b.cursor
	for start > line_start && class_at(b, start - 1, big) == class {
		start -= 1
	}
	end := start
	// `aw` units are two runs (word + blanks, or blanks + word); `iw` units are one run.
	runs := around ? 2 * max(count, 1) : max(count, 1)
	for _ in 0 ..< runs {
		if end >= line_end {
			break
		}
		end = run_end(b, end, line_end, big)
	}
	if around && class != .Blank && class_at(b, end - 1, big) != .Blank {
		for start > line_start && class_at(b, start - 1, big) == .Blank {
			start -= 1
		}
	}
	select_char_range(e, b, start, end)
}

@(private)
select_pair_object :: proc(e: ^Editor, b: ^buffer.Buffer, open, close: u8, around: bool) {
	n := buffer.length(b)
	open_at := -1
	if buffer.byte_at(b, b.cursor) == open {
		open_at = b.cursor
	} else {
		depth := 0
		start := buffer.byte_at(b, b.cursor) == close ? b.cursor - 1 : b.cursor
		for j := start; j >= 0; j -= 1 {
			c := buffer.byte_at(b, j)
			if c == close {
				depth += 1
			} else if c == open {
				if depth == 0 {
					open_at = j
					break
				}
				depth -= 1
			}
		}
	}
	if open_at < 0 {
		return
	}
	close_at := -1
	depth := 0
	for j := open_at + 1; j < n; j += 1 {
		c := buffer.byte_at(b, j)
		if c == open {
			depth += 1
		} else if c == close {
			if depth == 0 {
				close_at = j
				break
			}
			depth -= 1
		}
	}
	if close_at < 0 {
		return
	}
	if around {
		select_visual_range(e, b, open_at, close_at)
	} else {
		select_visual_range(e, b, open_at + 1, close_at - 1)
	}
}

@(private)
select_quote_object :: proc(e: ^Editor, b: ^buffer.Buffer, quote: u8, around: bool) {
	line_start := buffer.line_start(b, b.cursor)
	line_end := buffer.line_end(b, b.cursor)
	open_at := -1
	for i in line_start ..< line_end {
		if buffer.byte_at(b, i) != quote {
			continue
		}
		if open_at < 0 {
			open_at = i
			continue
		}
		if open_at <= b.cursor && b.cursor <= i {
			if around {
				select_visual_range(e, b, open_at, i)
			} else {
				select_visual_range(e, b, open_at + 1, i - 1)
			}
			return
		}
		open_at = -1
	}
}

// `ctrl+d` / `ctrl+u`: move the cursor half a page, then centre its line in the Pane (the
// view `zz` gives). Rust gets this by binding each chord to two commands
// ([scroll-half-page-*, center-current-line]), so any other binding of the scroll command
// (or a user keymap that copies only the first) loses the centring. Here the centring is part
// of the Action itself: every binding, Normal and Visual alike, and every repeat of a count
// (`3 ctrl+d` runs the Action three times) ends with the cursor line centred. Terminals handle
// these Actions on their own path (terminal.odin) and are not affected.
@(private)
scroll_half_page :: proc(e: ^Editor, b: ^buffer.Buffer, direction: int) {
	move_vertical(e, b, direction * max(page_lines(e) / 2, 1))
	if view := view_buffer(e, b); view != nil {
		position_cursor_line(e, view, (page_lines(e) - 1) / 2)
	}
}
