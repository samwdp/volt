package editor

import "core:strings"
import "libs:buffer"
import "libs:model"

// Vim counts: digits typed before a command (`3j`, `5x`, `2dw`, `d3w`, `3dd`, `12G`). A count
// typed before an operator multiplies with one typed after it.

MAX_COUNT :: 99999

// Takes a count digit in Normal/Visual when no key sequence is half-typed. `0` only extends a
// count (alone it is the line-start motion).
@(private)
vim_take_count_digit :: proc(e: ^Editor, key: rune) -> bool {
	if e.vim.mode == .Insert || e.vim.pending_count > 0 || e.picker.open {
		return false
	}
	if key >= '1' && key <= '9' || key == '0' && e.vim.count > 0 {
		e.vim.count = min(e.vim.count * 10 + int(key - '0'), MAX_COUNT)
		return true
	}
	return false
}

// Runs `command` honouring the pending count. Without a count it is a plain run_command.
@(private)
vim_run_counted :: proc(e: ^Editor, command: string) {
	count := e.vim.count
	e.vim.count = 0
	e.vim.object_count = 0
	if count == 0 && e.vim.op_count == 0 {
		run_command(e, command)
		return
	}
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		run_command(e, command)
		return
	}
	b := &focused.text
	// `2dw`: the count waits for the motion.
	if is_operator_command(command) && e.vim.operator == .None {
		run_command(e, command)
		if e.vim.operator != .None {
			e.vim.op_count = max(count, 1)
		}
		return
	}
	total := max(count, 1)
	if e.vim.operator != .None {
		total *= max(e.vim.op_count, 1)
		e.vim.op_count = 0
	}
	switch {
	case (command == "vim.goto-last-line" || command == "vim.goto-first-line") && count > 0:
		// `12G` / `12gg`: line 12.
		line := clamp(total - 1, 0, buffer.line_count(b) - 1)
		motion_to(e, b, first_non_blank(b, buffer.offset_of_line(b, line)), .Linewise)
	case is_operator_command(command) || command == "vim.toggle-line-comment":
		// `3dd`: the doubled operator covers `total` lines.
		e.vim.line_count = total
		run_command(e, command)
		e.vim.line_count = 0
	case is_repeatable_command(command):
		own_group := !b.grouping && e.vim.operator == .None
		if own_group {
			buffer.begin_group(b)
		}
		for i in 0 ..< total {
			run_command(e, command)
			if e.vim.motion == .Failed {
				break
			}
			// Operator pending: motions measure from the cursor, so step it along the motion.
			if e.vim.operator != .None && i + 1 < total && e.vim.motion != .None {
				b.cursor = clamp(e.vim.motion_target, 0, buffer.length(b))
			}
		}
		if own_group {
			buffer.end_group(b)
		}
	case:
		run_command(e, command)
		// `d2ap` / `2dap` / `v2as`: `i`/`a` only starts the object, so the count is kept for
		// the object character that arrives next (pending_text hands it to select_object).
		if e.vim.pending_kind == .Inner_Object || e.vim.pending_kind == .Around_Object {
			e.vim.object_count = total
		}
	}
}

@(private)
is_operator_command :: proc(command: string) -> bool {
	return strings.has_prefix(command, "vim.start-") && strings.has_suffix(command, "-operator")
}

// Commands that `N` repeats N times: motions and the small edits Vim counts.
@(private)
is_repeatable_command :: proc(command: string) -> bool {
	if strings.has_prefix(command, "vim.move-") {
		return !strings.has_prefix(command, "vim.move-screen-")
	}
	switch command {
	case "vim.delete-char",
	     "vim.delete-char-before",
	     "vim.put-after",
	     "vim.put-before",
	     "vim.undo",
	     "vim.redo",
	     "vim.repeat-find-next",
	     "vim.repeat-find-previous",
	     "vim.repeat-search-next",
	     "vim.repeat-search-previous",
	     "vim.search-word-forward",
	     "vim.search-word-backward",
	     "vim.toggle-case",
	     "vim.scroll-line-up",
	     "vim.scroll-line-down",
	     "vim.scroll-half-page-down",
	     "vim.scroll-half-page-up",
	     "vim.join-lines",
	     "vim.repeat-change":
		return true
	}
	return false
}

// Last line offset a linewise operator covers from `origin` when `line_count` lines are asked.
@(private)
count_lines_end :: proc(e: ^Editor, b: ^buffer.Buffer, origin: int) -> int {
	if e.vim.line_count <= 1 {
		return origin
	}
	line, _ := buffer.line_col(b, origin)
	last := min(line + e.vim.line_count - 1, buffer.line_count(b) - 1)
	return buffer.offset_of_line(b, last)
}
