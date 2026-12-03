package editor

import "core:unicode"
import "core:unicode/utf8"
import "libs:buffer"

// Soft-wrap display map and segments. Matches Rust `LineCharMap` / `wrap_line_segments`
// (word-prefer break, hard char fallback). No full-buffer wrap cache for v1.

TAB_WIDTH :: 4
// Extra indent applied to continuation rows when shrinking wrap width (Rust parity).
WRAP_INDENT_SIZE :: 4

Wrap_Segment :: struct {
	start_rune: int,
	end_rune:   int,
	start_byte: int,
	end_byte:   int,
}

// Per-rune layout for one logical line: byte offsets, cumulative display cols, whitespace flags.
Line_Char_Map :: struct {
	bytes:            [dynamic]int,
	whitespace:       [dynamic]bool,
	display_columns:  [dynamic]int,
}

line_char_map_build :: proc(line: string, tab_width := TAB_WIDTH, allocator := context.allocator) -> Line_Char_Map {
	tw := tab_width if tab_width > 0 else TAB_WIDTH
	m: Line_Char_Map
	m.bytes.allocator = allocator
	m.whitespace.allocator = allocator
	m.display_columns.allocator = allocator
	display_col := 0
	i := 0
	for i < len(line) {
		r, size := utf8.decode_rune_in_string(line[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			size = 1
		}
		append(&m.bytes, i)
		append(&m.whitespace, unicode.is_white_space(r))
		append(&m.display_columns, display_col)
		display_col += display_columns_for_rune(r, display_col, tw)
		i += size
	}
	append(&m.bytes, len(line))
	append(&m.display_columns, display_col)
	return m
}

line_char_map_destroy :: proc(m: ^Line_Char_Map) {
	// Temp-arena maps are reclaimed with the arena; deleting them is a bad free.
	if m.bytes.allocator.procedure == context.temp_allocator.procedure {
		m^ = {}
		return
	}
	delete(m.bytes)
	delete(m.whitespace)
	delete(m.display_columns)
	m^ = {}
}

line_char_map_len :: proc(m: ^Line_Char_Map) -> int {
	return len(m.whitespace)
}

display_col_at :: proc(m: ^Line_Char_Map, column: int) -> int {
	n := line_char_map_len(m)
	index := clamp(column, 0, n)
	if index < len(m.display_columns) {
		return m.display_columns[index]
	}
	if len(m.display_columns) > 0 {
		return m.display_columns[len(m.display_columns) - 1]
	}
	return 0
}

display_cols_between :: proc(m: ^Line_Char_Map, start_col, end_col: int) -> int {
	return max(display_col_at(m, end_col) - display_col_at(m, start_col), 0)
}

// Display cells for one rune (tabs expand from `display_col`; BOM / ZWJ / variation selectors = 0).
// Shared by wrap, vim, and buffer paint so caret and glyphs stay on one grid.
display_columns_for_rune :: proc(r: rune, display_col, tab_width: int) -> int {
	if is_zero_width_display_rune(r) {
		return 0
	}
	if r == '\t' {
		remainder := display_col % tab_width
		if remainder == 0 {
			return tab_width
		}
		return tab_width - remainder
	}
	if ascii_control_caret(r) || is_wide_display_rune(r) {
		return 2
	}
	return 1
}

is_zero_width_display_rune :: proc(r: rune) -> bool {
	u := u32(r)
	return (u >= 0x200C && u <= 0x200D) ||
		u == 0xFEFF ||
		(u >= 0xFE00 && u <= 0xFE0F) ||
		(u >= 0xE0100 && u <= 0xE01EF)
}

@(private)
is_wide_display_rune :: proc(r: rune) -> bool {
	u := u32(r)
	return (u >= 0x1F000 && u <= 0x1FAFF) || (u >= 0x2600 && u <= 0x27BF)
}

@(private)
ascii_control_caret :: proc(r: rune) -> bool {
	if r == '\t' || r == '\n' {
		return false
	}
	return (r >= 0 && r <= 0x1f) || r == 0x7f
}

// Available wrap columns after the gutter (`gutter_text_x` is the text origin in px).
wrap_columns_for_width :: proc(width_px, cell_w, gutter_text_x: f32) -> int {
	cw := max(cell_w, 1)
	available := max(width_px - gutter_text_x - cw, cw)
	return max(int(available / cw), 1)
}

// Word-prefer wrap into `out`. Clears `out` first. Empty line yields one empty segment.
wrap_line_into :: proc(
	line: string,
	first_cols, cont_cols: int,
	out: ^[dynamic]Wrap_Segment,
	allocator := context.allocator,
) {
	clear(out)
	m := line_char_map_build(line, TAB_WIDTH, allocator)
	defer line_char_map_destroy(&m)
	wrap_map_into(&m, first_cols, cont_cols, out)
}

// Rust continuation shrink: continuation width loses leading indent + WRAP_INDENT_SIZE.
wrap_line_with_continuation :: proc(
	line: string,
	wrap_cols: int,
	out: ^[dynamic]Wrap_Segment,
	indent_size := WRAP_INDENT_SIZE,
	allocator := context.allocator,
) {
	leading := leading_whitespace_cols(line, TAB_WIDTH)
	cont := max(wrap_cols - (leading + indent_size), 1)
	wrap_line_into(line, max(wrap_cols, 1), cont, out, allocator)
}

wrap_map_into :: proc(m: ^Line_Char_Map, first_cols, cont_cols: int, out: ^[dynamic]Wrap_Segment) {
	first := max(first_cols, 1)
	cont := max(cont_cols, 1)
	n := line_char_map_len(m)
	if n == 0 {
		append(out, Wrap_Segment{})
		return
	}
	start := 0
	max_cols := first
	for start < n {
		remaining := display_cols_between(m, start, n)
		if remaining <= max_cols {
			append(out, make_segment(m, start, n))
			break
		}
		wrap_limit := start
		for wrap_limit < n && display_cols_between(m, start, wrap_limit + 1) <= max_cols {
			wrap_limit += 1
		}
		if wrap_limit == start {
			wrap_limit = min(start + 1, n)
		}
		// Prefer the last whitespace after content starts so the next word moves whole.
		// Leading whitespace in the window is not a break (keeps tabs with their word).
		// Tokens wider than max_cols hard-break at wrap_limit (never overflow the row).
		content_start := start
		for content_start < wrap_limit && m.whitespace[content_start] {
			content_start += 1
		}
		break_at := -1
		for idx := wrap_limit - 1; idx >= content_start; idx -= 1 {
			if m.whitespace[idx] {
				break_at = idx + 1
				break
			}
		}
		end := break_at if break_at >= 0 else wrap_limit
		if end <= start {
			end = wrap_limit
		}
		append(out, make_segment(m, start, end))
		start = end
		max_cols = cont
	}
	if len(out^) == 0 {
		append(out, Wrap_Segment{})
	}
}

@(private)
make_segment :: proc(m: ^Line_Char_Map, start, end: int) -> Wrap_Segment {
	n := line_char_map_len(m)
	s := clamp(start, 0, n)
	e := clamp(end, 0, n)
	start_byte := m.bytes[s] if s < len(m.bytes) else 0
	end_byte := m.bytes[e] if e < len(m.bytes) else (m.bytes[len(m.bytes) - 1] if len(m.bytes) > 0 else 0)
	return {start_rune = s, end_rune = e, start_byte = start_byte, end_byte = end_byte}
}

segment_index_for_rune :: proc(segments: []Wrap_Segment, rune_col: int) -> int {
	if len(segments) == 0 {
		return 0
	}
	for seg, index in segments {
		if rune_col < seg.end_rune || index == len(segments) - 1 {
			return index
		}
	}
	return len(segments) - 1
}

segment_index_for_byte :: proc(segments: []Wrap_Segment, byte_col: int) -> int {
	if len(segments) == 0 {
		return 0
	}
	for seg, index in segments {
		if byte_col < seg.end_byte || index == len(segments) - 1 {
			return index
		}
	}
	return len(segments) - 1
}

// Display columns from segment start to `byte_col` on `line` (tabs/controls expanded).
segment_display_col_for_byte :: proc(line: string, seg: Wrap_Segment, byte_col: int) -> int {
	limit := clamp(byte_col, seg.start_byte, seg.end_byte)
	col := 0
	i := seg.start_byte
	for i < limit && i < len(line) {
		r, size := utf8.decode_rune_in_string(line[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			size = 1
		}
		if i + size > limit {
			break
		}
		col += display_columns_for_rune(r, col, TAB_WIDTH)
		i += size
	}
	return col
}

// Rune index of the byte offset on `line` (clamped to the line).
rune_index_for_byte :: proc(line: string, byte_col: int) -> int {
	limit := clamp(byte_col, 0, len(line))
	rune_i := 0
	i := 0
	for i < limit {
		_, size := utf8.decode_rune_in_string(line[i:])
		if size < 1 {
			size = 1
		}
		if i + size > limit {
			break
		}
		i += size
		rune_i += 1
	}
	return rune_i
}

leading_whitespace_cols :: proc(line: string, tab_width := TAB_WIDTH) -> int {
	tw := tab_width if tab_width > 0 else TAB_WIDTH
	columns := 0
	for r in line {
		if !unicode.is_white_space(r) {
			return columns
		}
		if r == '\t' {
			columns += tw
		} else {
			columns += 1
		}
	}
	return columns
}

// Visual row count for one logical line at `wrap_cols` (at least 1).
row_count_for_line :: proc(line: string, wrap_cols: int, allocator := context.allocator) -> int {
	segs: [dynamic]Wrap_Segment
	segs.allocator = allocator
	wrap_line_with_continuation(line, wrap_cols, &segs, WRAP_INDENT_SIZE, allocator)
	n := max(len(segs), 1)
	if allocator.procedure != context.temp_allocator.procedure {
		delete(segs)
	}
	return n
}

// Owns a temporary line slice from the text Buffer for wrap math.
@(private)
buffer_line_text :: proc(b: ^buffer.Buffer, line: int, allocator := context.allocator) -> string {
	start := buffer.offset_of_line(b, line)
	if start < 0 {
		return ""
	}
	end := buffer.line_end(b, start)
	s, ok := buffer.text_slice(b, start, end, allocator)
	if !ok {
		return ""
	}
	return s
}
