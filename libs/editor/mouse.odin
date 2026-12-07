package editor

import "libs:buffer"
import "libs:model"

// Mouse: the app turns pixels into a Pane and a byte offset; these procs apply the result to the
// editor (Rust `shell_state_events.rs` mouse handling, reshaped):
// - a click focuses the Pane and places the cursor; Insert mode stays Insert;
// - a drag selects characterwise; a double-click selects the word and a triple-click the line,
//   and dragging after either extends by whole words or lines (Rust: double-click = line);
// - the wheel scrolls the Pane under the pointer without moving focus or the cursor.

Mouse_Unit :: enum {
	Char,
	Word,
	Line,
}

// Focuses Pane `index` of the active Workspace. Clears docked-popup focus (Rust
// `focus_runtime_pane`). A Visual selection on the Pane being left ends.
focus_pane :: proc(e: ^Editor, index: int) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || index < 0 || index >= len(workspace.panes) {
		return false
	}
	if workspace.popup.open {
		workspace.popup.focused = false
	}
	if index == workspace.active_pane {
		return true
	}
	if focused := model.focused_buffer(&e.model); focused != nil && e.vim.mode == .Visual {
		exit_visual(e, &focused.text)
	}
	workspace.active_pane = index
	return true
}

// Byte range of the unit holding `offset`: the word (or run of punctuation or blanks) for .Word,
// the line without its newline for .Line, one character for .Char.
mouse_unit_range :: proc(b: ^buffer.Buffer, at: int, unit: Mouse_Unit) -> (start, end: int) {
	n := buffer.length(b)
	offset := clamp(at, 0, n)
	switch unit {
	case .Char:
		return offset, buffer.next_char(b, offset) if offset < n else offset
	case .Line:
		return buffer.line_start(b, offset), buffer.line_end(b, offset)
	case .Word:
		line_start, line_end := buffer.line_start(b, offset), buffer.line_end(b, offset)
		if offset >= line_end {
			return offset, offset
		}
		class := class_at(b, offset)
		start, end = offset, offset
		for start > line_start && class_at(b, start - 1) == class {
			start -= 1
		}
		for end < line_end && class_at(b, end) == class {
			end += 1
		}
	}
	return
}

// A plain click: the cursor goes to `offset` in the focused Buffer. Visual mode ends.
mouse_place_cursor :: proc(e: ^Editor, offset: int) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	b := &focused.text
	if e.vim.mode == .Visual {
		e.vim.mode = .Normal
		e.vim.visual_linewise = false
		e.vim.visual_block = false
	}
	target := clamp(offset, 0, buffer.length(b))
	if e.vim.mode == .Insert {
		buffer.set_cursor(b, target)
		return
	}
	move_to(e, b, min(target, last_char(b, target)))
}

// Selects from the unit under `anchor` to the unit under `offset` (both ends inclusive), in
// Visual mode: linewise for .Line. An empty word selection (a click past the line end) just
// places the cursor.
mouse_select :: proc(e: ^Editor, anchor, offset: int, unit: Mouse_Unit) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	b := &focused.text
	if e.vim.mode == .Insert {
		buffer.end_group(b)
	}
	a_start, a_end := mouse_unit_range(b, anchor, unit)
	o_start, o_end := mouse_unit_range(b, offset, unit)
	if unit != .Line && a_start == a_end && o_start == o_end && a_start == o_start {
		mouse_place_cursor(e, offset)
		return
	}
	lo, hi := a_start, o_end
	if offset < anchor {
		lo, hi = a_end, o_start
	}
	e.vim.mode = .Visual
	e.vim.visual_linewise = unit == .Line
	e.vim.visual_block = false
	// Visual ends are inclusive: the last selected character, not one past it.
	last := proc(b: ^buffer.Buffer, end, start: int) -> int {
		return buffer.prev_char(b, end) if end > start else end
	}
	if offset < anchor {
		e.vim.anchor = last(b, lo, a_start)
		buffer.set_cursor(b, hi)
	} else {
		e.vim.anchor = lo
		buffer.set_cursor(b, last(b, hi, o_start))
	}
}

// Scrolls `b`'s view by `lines` (positive: down) without moving the cursor. Returns whether
// the view moved.
scroll_buffer_view :: proc(e: ^Editor, b: ^model.Buffer, lines: int) -> bool {
	if b == nil || lines == 0 {
		return false
	}
	before := b.scroll_line
	b.scroll_line = clamp(b.scroll_line + lines, 0, max_scroll_line(e, b))
	return b.scroll_line != before
}

// Terminal Normal/Visual: wheel scrolls the history Buffer like any other Buffer.
terminal_wheel :: proc(e: ^Editor, lines: int) -> bool {
	if rex := focused_rex_terminal(e); rex != nil {
		if !rex.grid.normal {
			return false
		}
		if b := rex_session_buffer(e, rex); b != nil {
			return scroll_buffer_view(e, b, lines)
		}
		return false
	}
	term := focused_terminal(e)
	if term == nil || !term.grid.normal {
		return false
	}
	b := terminal_session_buffer(e, term)
	if b == nil {
		return false
	}
	return scroll_buffer_view(e, b, lines)
}

// The fixed end of the Visual selection (the cursor is the other).
visual_anchor :: proc(e: ^Editor) -> int {
	return e.vim.anchor
}
