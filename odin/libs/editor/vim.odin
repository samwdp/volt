package editor

import "libs:buffer"
import "libs:input"

Mode :: enum {
	Normal,
	Insert,
	Visual,
}

// Wanted column after `$`: vertical moves stay at end of line.
END_OF_LINE :: max(int)

Vim :: struct {
	mode:          Mode,
	// Sticky column restored by vertical motions.
	want_col:      int,
	// Visual selection anchor; the cursor is the other end.
	anchor:        int,
	// Incomplete multi-key chord (leader maps, `g g`, …).
	pending:       [MAX_CHORD_SEQ]input.Chord,
	pending_count: int,
	// The key that just entered Insert mode; its matching text input is dropped.
	suppress_text: rune,
}

handle_text :: proc(e: ^Editor, b: ^buffer.Buffer, text: string) {
	suppressed := e.vim.suppress_text
	e.vim.suppress_text = 0
	if e.vim.mode != .Insert {
		return
	}
	if suppressed != 0 && len(text) == 1 && rune(text[0]) == suppressed {
		return
	}
	buffer.type_text(b, text)
}

handle_chord :: proc(e: ^Editor, raw: input.Chord, minor: Minor_Mode) {
	e.vim.suppress_text = 0
	chord := normalize_chord(raw)

	had_pending := e.vim.pending_count > 0
	if chord.key == input.KEY_ESCAPE && chord.mods == {} && had_pending {
		clear_pending(e)
		return
	}

	seq: [MAX_CHORD_SEQ]input.Chord
	n := e.vim.pending_count
	if n >= MAX_CHORD_SEQ {
		clear_pending(e)
		n = 0
	}
	for i in 0 ..< n {
		seq[i] = e.vim.pending[i]
	}
	seq[n] = chord
	n += 1
	keys := seq[:n]

	if sequence_continues(e.keymap[:], e.vim.mode, minor, keys) {
		e.vim.pending = seq
		e.vim.pending_count = n
		return
	}

	command, found := lookup_sequence(e.keymap[:], e.vim.mode, minor, keys)
	clear_pending(e)
	if !found && had_pending {
		alone := []input.Chord{chord}
		if sequence_continues(e.keymap[:], e.vim.mode, minor, alone) {
			e.vim.pending[0] = chord
			e.vim.pending_count = 1
			return
		}
		command, found = lookup_sequence(e.keymap[:], e.vim.mode, minor, alone)
	}
	if !found {
		return
	}

	was := e.vim.mode
	run_command(e, command)
	if was != .Insert && e.vim.mode == .Insert && chord.mods == {} {
		e.vim.suppress_text = chord.key
	}
}

@(private)
clear_pending :: proc(e: ^Editor) {
	e.vim.pending = {}
	e.vim.pending_count = 0
}
// Byte range [start, end) covered by the Visual selection (inclusive of the cursor character).
selection :: proc(e: ^Editor, b: ^buffer.Buffer) -> (start, end: int, ok: bool) {
	if e.vim.mode != .Visual {
		return 0, 0, false
	}
	lo := min(e.vim.anchor, b.cursor)
	hi := max(e.vim.anchor, b.cursor)
	return lo, buffer.next_char(b, hi), true
}

@(private)
apply :: proc(e: ^Editor, b: ^buffer.Buffer, action: Action) {
	switch action {
	case .Move_Left:
		if b.cursor > buffer.line_start(b, b.cursor) {
			move_to(e, b, buffer.prev_char(b, b.cursor))
		}
	case .Move_Right:
		limit := buffer.line_end(b, b.cursor)
		if e.vim.mode != .Insert {
			limit = last_char(b, b.cursor)
		}
		if b.cursor < limit {
			move_to(e, b, buffer.next_char(b, b.cursor))
		}
	case .Move_Up:
		move_vertical(e, b, -1)
	case .Move_Down:
		move_vertical(e, b, 1)
	case .Line_Start:
		move_to(e, b, buffer.line_start(b, b.cursor))
	case .Line_End:
		buffer.set_cursor(b, last_char(b, b.cursor))
		e.vim.want_col = END_OF_LINE
	case .Word_Next:
		move_to(e, b, word_next(b))
	case .Word_Prev:
		move_to(e, b, word_prev(b))
	case .Word_End:
		move_to(e, b, word_end(b))
	case .Buffer_Top:
		move_to(e, b, first_non_blank(b, 0))
	case .Buffer_Bottom:
		move_to(e, b, first_non_blank(b, buffer.offset_of_line(b, buffer.line_count(b) - 1)))
	case .Insert_Before:
		enter_insert(e, b, b.cursor)
	case .Insert_After:
		enter_insert(e, b, min(buffer.next_char(b, b.cursor), buffer.line_end(b, b.cursor)))
	case .Insert_Line_Start:
		enter_insert(e, b, first_non_blank(b, b.cursor))
	case .Insert_Line_End:
		enter_insert(e, b, buffer.line_end(b, b.cursor))
	case .Open_Below:
		enter_insert(e, b, buffer.line_end(b, b.cursor))
		buffer.type_text(b, "\n")
	case .Delete_Char:
		if b.cursor < buffer.line_end(b, b.cursor) {
			buffer.delete_range(b, b.cursor, buffer.next_char(b, b.cursor))
			settle_normal(e, b)
		}
	case .Undo:
		buffer.undo(b)
		settle_normal(e, b)
	case .Visual_Enter:
		e.vim.mode = .Visual
		e.vim.anchor = b.cursor
	case .Normal_Enter:
		multicursor_clear(e)
		if e.vim.mode == .Insert {
			buffer.end_group(b)
			if b.cursor > buffer.line_start(b, b.cursor) {
				buffer.set_cursor(b, buffer.prev_char(b, b.cursor))
			}
		}
		e.vim.mode = .Normal
		settle_normal(e, b)
	case .Visual_Delete:
		start, end, _ := selection(e, b)
		if end > start {
			buffer.delete_range(b, start, end)
		}
		buffer.set_cursor(b, start)
		e.vim.mode = .Normal
		settle_normal(e, b)
	case .Insert_Backspace:
		if b.cursor > 0 {
			buffer.delete_range(b, buffer.prev_char(b, b.cursor), b.cursor)
		}
	case .Insert_Newline:
		buffer.type_text(b, "\n")
	case .Insert_Tab:
		buffer.type_text(b, "\t")
	case .Save:
		save_focused(e)
	case .Picker_Commands:
		open_picker(e, .Commands)
	case .Picker_Buffers:
		open_picker(e, .Buffers)
	case .Picker_Next:
		picker_move(e, 1)
	case .Picker_Prev:
		picker_move(e, -1)
	case .Picker_Select:
		select_picker_row(e)
	case .Picker_Close:
		if e.picker.open {
			close_picker(e)
		} else {
			close_popup_focused(e)
		}
	case .Oil_Open_Directory:
		oil_open_root(e)
	case .Oil_Open_Entry:
		oil_open_entry(e)
	case .Oil_Open_Parent:
		oil_open_parent(e)
	case .Oil_Open_Workspace:
		oil_open_workspace(e)
	case .Workspace_Next:
		cycle_project_workspace(e, true)
	case .Workspace_Previous:
		cycle_project_workspace(e, false)
	case .Workspace_Switch:
		open_picker(e, .Workspaces)
	case .Workspace_Close:
		// Frees the Buffer `b` points into when the active Workspace closes: nothing may touch it after.
		close_workspace(e, e.model.window.active_workspace)
	case .Workspace_List_Files:
		open_picker(e, .Files)
	case .Dock_Toggle:
		dock_toggle(e)
	case .Dock_Focus:
		dock_focus(e)
	case .Dock_Leave:
		dock_leave(e)
	case .Dock_Next:
		dock_cycle(e, true)
	case .Dock_Previous:
		dock_cycle(e, false)
	case .Acp_Dock_Focus:
		acp_dock_focus(e)
	case .Acp_Dock_Leave:
		acp_dock_leave(e)
	case .Acp_Dock_Next:
		acp_dock_cycle(e, true)
	case .Acp_Dock_Previous:
		acp_dock_cycle(e, false)
	case .Acp_Subagent_Next:
		acp_subagent_select(e, true)
	case .Acp_Subagent_Previous:
		acp_subagent_select(e, false)
	case .Snippet_Accept,
	     .Snippet_Next,
	     .Snippet_Previous,
	     .Snippet_Cancel,
	     .Multicursor_Add_Next,
	     .Multicursor_Add_Previous,
	     .Multicursor_Select_All,
	     .Multicursor_Clear,
	     .Pane_Split_Horizontal,
	     .Pane_Split_Vertical,
	     .Pane_Close,
	     .Pane_Switch,
	     .Help_Open,
	     .Compile_Run,
	     .Compile_Rerun,
	     .Rainbow_Parens_Toggle,
	     .Show_Paren_Toggle,
	     .Undo_Tree_Open:
		apply_plugin_action(e, b, action)
	}
}

@(private)
enter_insert :: proc(e: ^Editor, b: ^buffer.Buffer, offset: int) {
	buffer.begin_group(b)
	buffer.set_cursor(b, offset)
	e.vim.mode = .Insert
}

// Moves to `offset` and remembers its column for later vertical moves.
@(private)
move_to :: proc(e: ^Editor, b: ^buffer.Buffer, offset: int) {
	buffer.set_cursor(b, offset)
	_, e.vim.want_col = buffer.line_col(b, b.cursor)
}

// Keeps the cursor on a character (never on the line's '\n') and resets the wanted column.
@(private)
settle_normal :: proc(e: ^Editor, b: ^buffer.Buffer) {
	move_to(e, b, min(b.cursor, last_char(b, b.cursor)))
}

@(private)
move_vertical :: proc(e: ^Editor, b: ^buffer.Buffer, delta: int) {
	line, _ := buffer.line_col(b, b.cursor)
	start := buffer.offset_of_line(b, line + delta)
	if start < 0 {
		return
	}
	limit := buffer.line_end(b, start)
	if e.vim.mode != .Insert {
		limit = last_char(b, start)
	}
	col := min(e.vim.want_col, limit - start)
	buffer.set_cursor(b, start + col)
}

// Offset of the last character on the line containing `offset` (line start when empty).
@(private)
last_char :: proc(b: ^buffer.Buffer, offset: int) -> int {
	start := buffer.line_start(b, offset)
	end := buffer.line_end(b, offset)
	if end == start {
		return start
	}
	return buffer.prev_char(b, end)
}

@(private)
first_non_blank :: proc(b: ^buffer.Buffer, offset: int) -> int {
	i := buffer.line_start(b, offset)
	end := buffer.line_end(b, offset)
	for i < end && (buffer.byte_at(b, i) == ' ' || buffer.byte_at(b, i) == '\t') {
		i += 1
	}
	return min(i, last_char(b, offset))
}

@(private)
Char_Class :: enum {
	Blank,
	Punct,
	Word,
}

@(private)
char_class :: proc(c: u8) -> Char_Class {
	switch c {
	case ' ', '\t', '\n', '\r':
		return .Blank
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return .Word
	}
	return .Punct
}

@(private)
class_at :: proc(b: ^buffer.Buffer, i: int) -> Char_Class {
	return char_class(buffer.byte_at(b, i))
}

// Vim `w`: start of the next word, or the last character when there is none.
@(private)
word_next :: proc(b: ^buffer.Buffer) -> int {
	n := buffer.length(b)
	i := b.cursor
	if i >= n {
		return i
	}
	class := class_at(b, i)
	if class != .Blank {
		for i < n && class_at(b, i) == class {
			i += 1
		}
	}
	for i < n && class_at(b, i) == .Blank {
		i += 1
	}
	if i >= n {
		return buffer.prev_char(b, n)
	}
	return i
}

// Vim `b`: start of the current or previous word.
@(private)
word_prev :: proc(b: ^buffer.Buffer) -> int {
	i := b.cursor
	if i == 0 {
		return 0
	}
	i -= 1
	for i > 0 && class_at(b, i) == .Blank {
		i -= 1
	}
	class := class_at(b, i)
	for i > 0 && class_at(b, i - 1) == class {
		i -= 1
	}
	return i
}

// Vim `e`: end of the current or next word.
@(private)
word_end :: proc(b: ^buffer.Buffer) -> int {
	n := buffer.length(b)
	i := b.cursor + 1
	for i < n && class_at(b, i) == .Blank {
		i += 1
	}
	if i >= n {
		return max(buffer.prev_char(b, n), b.cursor)
	}
	class := class_at(b, i)
	for i + 1 < n && class_at(b, i + 1) == class {
		i += 1
	}
	return i
}
