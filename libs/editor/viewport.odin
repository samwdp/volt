package editor

import "libs:buffer"
import "libs:model"

// Page size used before the shell reports one (matches the old cursor-only scroll step).
FALLBACK_PAGE_LINES :: 20
FALLBACK_WRAP_COLS :: 80

// Vertical viewport metrics supplied by the shell each frame.
Viewport :: struct {
	// Visible text rows (floor of the drawable height over the line step).
	page_lines: int,
	// Lines kept between the cursor and the top/bottom edge (settings `scrolloff`).
	scrolloff:  int,
	// Soft-wrap column budget from the last frame's gutter layout.
	wrap_cols:  int,
}

// Records the visible row count, `scrolloff` and wrap width. Re-clamps the focused Buffer only
// when those metrics change (not every frame).
set_viewport :: proc(e: ^Editor, page_lines, scrolloff: int, cols := 0) {
	kept := e.viewport.wrap_cols
	page := max(page_lines, 1)
	so := max(scrolloff, 0)
	wrap := max(cols, 1) if cols > 0 else max(kept, 1)
	if wrap < 1 {
		wrap = FALLBACK_WRAP_COLS
	}
	if page == e.viewport.page_lines && so == e.viewport.scrolloff && wrap == e.viewport.wrap_cols {
		return
	}
	e.viewport = {
		page_lines = page,
		scrolloff  = so,
		wrap_cols  = wrap,
	}
	if focused := model.focused_buffer(&e.model); focused != nil {
		ensure_cursor_visible(e, focused)
	}
}

// Visible text rows, falling back before the shell has reported a size.
page_lines :: proc(e: ^Editor) -> int {
	if e.viewport.page_lines > 0 {
		return e.viewport.page_lines
	}
	return FALLBACK_PAGE_LINES
}

wrap_cols :: proc(e: ^Editor) -> int {
	if e.viewport.wrap_cols > 0 {
		return e.viewport.wrap_cols
	}
	return FALLBACK_WRAP_COLS
}

// `scrolloff` capped like Rust: at most half the visible rows (minus the cursor row).
effective_scrolloff :: proc(e: ^Editor) -> int {
	return min(e.viewport.scrolloff, (page_lines(e) - 1) / 2)
}

// First visible line of the focused Buffer.
scroll_line :: proc(e: ^Editor) -> int {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return 0
	}
	return focused.scroll_line
}

// Highest first-visible line that still fills the page (0 when the Buffer fits).
max_scroll_line :: proc(e: ^Editor, b: ^model.Buffer) -> int {
	lines := buffer.line_count(&b.text)
	page := page_lines(e)
	if !b.line_wrap || lines == 0 {
		return max(lines - page, 0)
	}
	cols := wrap_cols(e)
	rows := 0
	top := lines
	for i := lines - 1; i >= 0; i -= 1 {
		line_text := buffer_line_text(&b.text, i, context.temp_allocator)
		r := row_count_for_line(line_text, cols, context.temp_allocator)
		if rows + r > page {
			break
		}
		rows += r
		top = i
	}
	return min(top, lines - 1)
}

// Scrolls `b` so its cursor sits at least `scrolloff` lines from the top and bottom edges.
// With `line_wrap`, accounts for visual rows of wrapped lines between scroll and cursor.
ensure_cursor_visible :: proc(e: ^Editor, b: ^model.Buffer) {
	if b == nil {
		return
	}
	lines := buffer.line_count(&b.text)
	if lines == 0 {
		b.scroll_line = 0
		return
	}
	cursor, _ := buffer.line_col(&b.text, b.text.cursor)

	if !b.line_wrap {
		ensure_cursor_visible_logical(e, b, cursor, lines)
		return
	}

	page := page_lines(e)
	so := effective_scrolloff(e)
	cols := wrap_cols(e)
	scroll := b.scroll_line
	if cursor < scroll {
		scroll = max(cursor - so, 0)
	}
	offset := cursor_viewport_offset_from(b, scroll, cursor, cols)
	for offset < so && scroll > 0 {
		scroll -= 1
		offset = cursor_viewport_offset_from(b, scroll, cursor, cols)
	}
	bottom_limit := page - 1 - so
	for offset > bottom_limit && scroll < cursor {
		line_text := buffer_line_text(&b.text, scroll, context.temp_allocator)
		offset -= row_count_for_line(line_text, cols, context.temp_allocator)
		scroll += 1
	}
	b.scroll_line = clamp(scroll, 0, max_scroll_line(e, b))
}

@(private)
ensure_cursor_visible_logical :: proc(e: ^Editor, b: ^model.Buffer, cursor, lines: int) {
	page := page_lines(e)
	so := effective_scrolloff(e)
	scroll := b.scroll_line
	if cursor < scroll + so {
		scroll = cursor - so
	}
	if cursor > scroll + page - 1 - so {
		// Near the buffer end there are no lines left to keep below the cursor.
		scroll = min(cursor - (page - 1 - so), max_scroll_line(e, b))
		scroll = max(scroll, cursor - (page - 1))
	}
	b.scroll_line = clamp(scroll, 0, max(lines - 1, 0))
}

// Visual rows from `scroll` to the cursor segment. Temp-allocator only; no delete.
@(private)
cursor_viewport_offset_from :: proc(b: ^model.Buffer, scroll, cursor_line, cols: int) -> int {
	if cursor_line < scroll {
		return 0
	}
	offset := 0
	for line_index in scroll ..< cursor_line {
		line_text := buffer_line_text(&b.text, line_index, context.temp_allocator)
		offset += row_count_for_line(line_text, cols, context.temp_allocator)
	}
	line_text := buffer_line_text(&b.text, cursor_line, context.temp_allocator)
	segs: [dynamic]Wrap_Segment
	segs.allocator = context.temp_allocator
	wrap_line_with_continuation(line_text, cols, &segs)
	_, byte_col := buffer.line_col(&b.text, b.text.cursor)
	rune_col := rune_index_for_byte(line_text, byte_col)
	return offset + segment_index_for_rune(segs[:], rune_col)
}

// `zt` / `zz` / `zb`: puts the cursor line `offset` rows below the top of the viewport.
@(private)
position_cursor_line :: proc(e: ^Editor, b: ^model.Buffer, offset: int) {
	cursor, _ := buffer.line_col(&b.text, b.text.cursor)
	b.scroll_line = clamp(cursor - offset, 0, max_scroll_line(e, b))
	ensure_cursor_visible(e, b)
}

// The model Buffer behind text buffer `b` when it is the focused one.
@(private)
view_buffer :: proc(e: ^Editor, b: ^buffer.Buffer) -> ^model.Buffer {
	focused := model.focused_buffer(&e.model)
	if focused == nil || &focused.text != b {
		return nil
	}
	return focused
}

// Absolute buffer line for Vim `H` (0), `M` (1) or `L` (2) within the visible rows.
@(private)
screen_target_line :: proc(e: ^Editor, b: ^model.Buffer, which: int) -> int {
	lines := buffer.line_count(&b.text)
	top := clamp(b.scroll_line, 0, max(lines - 1, 0))
	bottom := min(top + page_lines(e) - 1, lines - 1)
	so := effective_scrolloff(e)
	switch which {
	case 0:
		if top > 0 {
			return min(top + so, bottom)
		}
		return top
	case 1:
		return top + (bottom - top) / 2
	}
	if bottom < lines - 1 {
		return max(bottom - so, top)
	}
	return bottom
}

// Viewport-only scroll (`ctrl+y`): moves `scroll_line` by `delta` and returns how many lines the
// cursor must move to stay `scrolloff` inside the new viewport.
@(private)
scroll_view_by :: proc(e: ^Editor, b: ^model.Buffer, delta: int) -> int {
	b.scroll_line = clamp(b.scroll_line + delta, 0, max_scroll_line(e, b))
	so := effective_scrolloff(e)
	cursor, _ := buffer.line_col(&b.text, b.text.cursor)
	lines := buffer.line_count(&b.text)
	target := cursor
	if b.scroll_line > 0 && cursor < b.scroll_line + so {
		target = b.scroll_line + so
	}
	bottom_limit := b.scroll_line + page_lines(e) - 1 - so
	if b.scroll_line < max_scroll_line(e, b) && cursor > bottom_limit {
		target = bottom_limit
	}
	return clamp(target, 0, lines - 1) - cursor
}
