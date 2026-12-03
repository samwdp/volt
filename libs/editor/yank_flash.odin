package editor

import "libs:buffer"

// Yank Flash: a yank (`yiw`, `yy`, `y$`, Visual `y`) briefly tints the text it copied, so the
// copy is visible without moving the cursor. The tint fades out rather than cutting off, and an
// edit to the buffer drops it at once so it never tints text that has since moved.
YANK_FLASH_MS :: 240

Yank_Flash :: struct {
	// The yanked buffer; only compared, never dereferenced.
	text:       ^buffer.Buffer,
	// Yanked bytes [start, end) and the buffer's edit generation when they were yanked.
	start, end: int,
	edit_gen:   u64,
	started_ms: u64,
	active:     bool,
}

@(private)
start_yank_flash :: proc(e: ^Editor, b: ^buffer.Buffer, start, end: int) {
	if end <= start {
		return
	}
	e.yank_flash = Yank_Flash {
		text       = b,
		start      = start,
		end        = end,
		edit_gen   = b.edit_gen,
		started_ms = e.vim.clock_ms,
		active     = true,
	}
}

// How strongly the flash still shows on `b`: 1 just after the yank, falling to 0 over
// YANK_FLASH_MS. 0 when `b` holds no flash or was edited since.
yank_flash_strength :: proc(e: ^Editor, b: ^buffer.Buffer) -> f32 {
	f := &e.yank_flash
	if !f.active || f.text != b {
		return 0
	}
	elapsed := e.vim.clock_ms - f.started_ms
	if b.edit_gen != f.edit_gen || elapsed >= YANK_FLASH_MS {
		f.active = false
		return 0
	}
	t := f32(elapsed) / YANK_FLASH_MS
	// Ease out: holds near full strength, then falls away.
	return 1 - t * t
}

// Display-column half-open range of the flash on buffer line `row` (`line` without its newline).
yank_flash_display_cols :: proc(
	e: ^Editor,
	b: ^buffer.Buffer,
	row: int,
	line: string,
) -> (
	start_col, end_col: int,
	ok: bool,
) {
	f := &e.yank_flash
	if !f.active || f.text != b {
		return 0, 0, false
	}
	line_start := buffer.offset_of_line(b, row)
	if line_start < 0 {
		return 0, 0, false
	}
	line_end := line_start + len(line)
	if f.end <= line_start || f.start > line_end {
		return 0, 0, false
	}
	rel_start := max(f.start - line_start, 0)
	rel_end := min(f.end, line_end) - line_start
	start_col = display_col_for_byte(line, rel_start)
	end_col = display_col_for_byte(line, rel_end)
	// A yanked newline (line-wise yank, or a range across lines) shows as one cell past the end.
	if f.end > line_end {
		end_col += 1
	}
	return start_col, end_col, start_col < end_col
}
