package editor

import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"

// Visual Block (`ctrl+v`) edits.
//
// A Block selection is a rectangle: rows `first_row..last_row` and the display columns
// `[start_col, end_col)`. One proc, block_rect, works that rectangle out, and both the painter
// (block_selection_display_cols) and every operator here use it, so an edit always changes
// exactly the cells that are highlighted. Rust measures the block's edits in chars, so with a Tab
// or a wide character on a row `d` removed other cells than the screen showed; here paint and
// edit both use display columns.
//
// The operators (`d`/`x`, `y`, `c`, `r`, `~`/`u`/`U`, `p`/`P`) run over the per-row byte spans
// of the rectangle, each as one undo step. `y`/`d`/`c` store the rows in the register with
// kind .Block, and `p` of a .Block register puts the rows back as a rectangle.
//
// `I`, `A` and `c` type on the first row only; Escape replays the typed text on the other rows
// (block_insert_finish), as Vim does. Unlike Rust, `I` skips rows too short to reach the block
// and `A` pads short rows with spaces up to the block's right edge (Vim's rules), and the replay
// is part of the same undo step as the typing, so one `u` takes back the whole block insert.

// The selected rectangle; columns are display columns, end exclusive.
Block_Rect :: struct {
	first_row, last_row: int,
	start_col, end_col:  int,
}

// One row of the rectangle as buffer bytes [start, end). `reaches` is false when the row ends
// before the block starts (then start == end == the row's end).
@(private)
Block_Span :: struct {
	start, end: int,
	reaches:    bool,
}

// Which key started a block insert; it decides what happens on rows too short for the block.
@(private)
Block_Insert_Kind :: enum u8 {
	// `I`: rows that do not reach into the block are left alone (Vim).
	Insert,
	// `c`: rows the block was cut from all end at or past its left edge; shorter ones are skipped.
	Change,
	// `A`: short rows are padded with spaces up to the block's right edge (Vim).
	Append,
}

// A block `I` / `A` / `c` waiting for Escape to replay the typed text on the other rows.
@(private)
Block_Insert :: struct {
	active:              bool,
	// Only compared, never dereferenced: the replay runs only on the Buffer it started in.
	text:                ^buffer.Buffer,
	// The undo group of the Insert session; another group means the session ended elsewhere.
	group:               int,
	first_row, last_row: int,
	// Display column the text goes in at on each row.
	col:                 int,
	kind:                Block_Insert_Kind,
	// The first row as it stood when typing began (owned), and where typing began in it.
	origin:              string,
	at:                  int,
}

// The rectangle between the Visual anchor and the cursor. The right edge includes the whole
// character under either end, so a Tab or wide character there is covered completely.
block_rect :: proc(e: ^Editor, b: ^buffer.Buffer) -> Block_Rect {
	a_row, a_byte := buffer.line_col(b, e.vim.anchor)
	c_row, c_byte := buffer.line_col(b, b.cursor)
	a_lo, a_hi := char_display_cols(b, a_row, a_byte)
	c_lo, c_hi := char_display_cols(b, c_row, c_byte)
	return Block_Rect {
		first_row = min(a_row, c_row),
		last_row = max(a_row, c_row),
		start_col = min(a_lo, c_lo),
		end_col = max(a_hi, c_hi),
	}
}

// Display columns [lo, hi) of the character at byte `byte_col` of row `row` (one column past
// the line end).
@(private)
char_display_cols :: proc(b: ^buffer.Buffer, row, byte_col: int) -> (lo, hi: int) {
	line, _ := line_text_no_nl(b, row)
	lo = display_col_for_byte(line, byte_col)
	hi = lo + 1
	if byte_col < len(line) {
		r, _ := utf8.decode_rune_in_string(line[byte_col:])
		hi = lo + max(display_columns_for_rune(r, lo, TAB_WIDTH), 1)
	}
	return
}

// Bytes of `line` whose characters overlap display columns [start_col, end_col).
@(private)
block_line_span :: proc(line: string, start_col, end_col: int) -> (start, end: int, reaches: bool) {
	col, i := 0, 0
	start = -1
	for i < len(line) && col < end_col {
		r, size := utf8.decode_rune_in_string(line[i:])
		width := display_columns_for_rune(r, col, TAB_WIDTH)
		if start < 0 && col + width > start_col {
			start = i
		}
		col += width
		i += size
	}
	if start < 0 {
		return len(line), len(line), false
	}
	return start, i, true
}

// Where text inserted at display column `col` goes in `line`: before the first character that
// starts at or after `col`, plus the spaces needed when the line is shorter than `col`.
@(private)
block_insert_point :: proc(line: string, col: int) -> (at, pad: int) {
	acc, i := 0, 0
	for i < len(line) && acc < col {
		r, size := utf8.decode_rune_in_string(line[i:])
		acc += display_columns_for_rune(r, acc, TAB_WIDTH)
		i += size
	}
	return i, max(col - acc, 0)
}

// The rectangle and its byte span on each row, top row first (temp memory).
@(private)
block_spans :: proc(e: ^Editor, b: ^buffer.Buffer) -> (rect: Block_Rect, spans: []Block_Span) {
	rect = block_rect(e, b)
	out := make([]Block_Span, rect.last_row - rect.first_row + 1, context.temp_allocator)
	for &span, i in out {
		row_start := buffer.offset_of_line(b, rect.first_row + i)
		line, _ := line_text_no_nl(b, rect.first_row + i)
		s, en, reaches := block_line_span(line, rect.start_col, rect.end_col)
		span = Block_Span{row_start + s, row_start + en, reaches}
	}
	return rect, out
}

// The rows of the block joined by newlines: how a .Block register holds them (and how they
// reach the clipboard, which other programs read as plain lines).
@(private)
block_register_text :: proc(b: ^buffer.Buffer, spans: []Block_Span) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for span, i in spans {
		if i > 0 {
			strings.write_byte(&sb, '\n')
		}
		text, _ := buffer.text_slice(b, span.start, span.end, context.temp_allocator)
		strings.write_string(&sb, text)
	}
	return strings.to_string(sb)
}

// Removes every row's span, bottom row first so the offsets above stay valid. The caller groups.
@(private)
block_remove_spans :: proc(b: ^buffer.Buffer, spans: []Block_Span) {
	#reverse for span in spans {
		if span.end > span.start {
			buffer.delete_range(b, span.start, span.end)
		}
	}
}

// Starts an undo group unless one is open (an Insert session); returns whether to close it.
@(private)
block_begin_group :: proc(b: ^buffer.Buffer) -> (own: bool) {
	if b.grouping {
		return false
	}
	buffer.begin_group(b)
	return true
}

// `d` / `x`: removes the rectangle into the register; the cursor goes to its top-left.
@(private)
block_delete :: proc(e: ^Editor, b: ^buffer.Buffer) {
	_, spans := block_spans(e, b)
	store_register(e, block_register_text(b, spans), .Block)
	own := block_begin_group(b)
	block_remove_spans(b, spans)
	if own {
		buffer.end_group(b)
	}
	buffer.set_cursor(b, spans[0].start)
	exit_visual(e, b)
}

// `y`: copies the rectangle; the cursor goes to its top-left.
@(private)
block_yank :: proc(e: ^Editor, b: ^buffer.Buffer) {
	_, spans := block_spans(e, b)
	store_register(e, block_register_text(b, spans), .Block)
	buffer.set_cursor(b, spans[0].start)
	exit_visual(e, b)
}

// `c` / `s`: removes the rectangle and types on its first row; Escape repeats the text on
// every row of the block.
@(private)
block_change :: proc(e: ^Editor, b: ^buffer.Buffer) {
	rect, spans := block_spans(e, b)
	store_register(e, block_register_text(b, spans), .Block)
	e.vim.visual_block = false
	e.vim.visual_linewise = false
	enter_insert(e, b, spans[0].start)
	block_remove_spans(b, spans)
	buffer.set_cursor(b, spans[0].start)
	block_insert_arm(e, b, rect, rect.start_col, .Change)
}

// `I` / `A`: types at the block's left edge (or just past its right edge) on the first row;
// Escape repeats the text on the other rows.
@(private)
block_insert_start :: proc(e: ^Editor, b: ^buffer.Buffer, append_after: bool) {
	rect := block_rect(e, b)
	col := rect.end_col if append_after else rect.start_col
	e.vim.visual_block = false
	e.vim.visual_linewise = false
	row_start := buffer.offset_of_line(b, rect.first_row)
	line, _ := line_text_no_nl(b, rect.first_row)
	at, pad := block_insert_point(line, col)
	enter_insert(e, b, row_start + at)
	if append_after && pad > 0 {
		buffer.type_text(b, strings.repeat(" ", pad, context.temp_allocator))
	}
	block_insert_arm(e, b, rect, col, .Append if append_after else .Insert)
}

// Remembers the first row as it is now so Escape can tell what was typed into it.
@(private)
block_insert_arm :: proc(e: ^Editor, b: ^buffer.Buffer, rect: Block_Rect, col: int, kind: Block_Insert_Kind) {
	block_insert_reset(e)
	line, _ := line_text_no_nl(b, rect.first_row)
	e.vim.block_insert = Block_Insert {
		active    = true,
		text      = b,
		group     = b.group,
		first_row = rect.first_row,
		last_row  = rect.last_row,
		col       = col,
		kind      = kind,
		origin    = strings.clone(line),
		at        = b.cursor - buffer.offset_of_line(b, rect.first_row),
	}
}

@(private)
block_insert_reset :: proc(e: ^Editor) {
	delete(e.vim.block_insert.origin)
	e.vim.block_insert = {}
}

// Escape from a block `I` / `A` / `c`: inserts what was typed on the first row into every other
// row of the block, inside the Insert session's undo group. The typed text is the first row now
// minus the row as it was; when it is not a plain insertion at the start point (a newline was
// typed, or text before it was deleted) nothing is repeated, as in Vim. Returns where the
// cursor belongs: the start of the inserted text on the first row.
@(private)
block_insert_finish :: proc(e: ^Editor, b: ^buffer.Buffer) -> (cursor: int, replayed: bool) {
	st := e.vim.block_insert
	if !st.active {
		return
	}
	defer block_insert_reset(e)
	if st.text != b || !b.grouping || b.group != st.group || st.first_row >= buffer.line_count(b) {
		return
	}
	row_start := buffer.offset_of_line(b, st.first_row)
	now, _ := line_text_no_nl(b, st.first_row)
	added := len(now) - len(st.origin)
	if added <= 0 || st.at > len(st.origin) || now[:st.at] != st.origin[:st.at] || now[st.at + added:] != st.origin[st.at:] {
		return
	}
	typed := strings.clone(now[st.at:st.at + added], context.temp_allocator)
	for row := min(st.last_row, buffer.line_count(b) - 1); row > st.first_row; row -= 1 {
		line, _ := line_text_no_nl(b, row)
		at, pad := block_insert_point(line, st.col)
		text := typed
		switch st.kind {
		case .Insert:
			if at >= len(line) {
				continue
			}
		case .Change:
			if pad > 0 {
				continue
			}
		case .Append:
			if pad > 0 {
				text = strings.concatenate({strings.repeat(" ", pad, context.temp_allocator), typed}, context.temp_allocator)
			}
		}
		buffer.insert(b, buffer.offset_of_line(b, row) + at, text)
	}
	return row_start + st.at, true
}

// Case change (`~`, `u`, `U`) or `r` over the rectangle, as one undo step.
@(private)
block_rewrite :: proc(e: ^Editor, b: ^buffer.Buffer, change: Case_Change, replace: rune = 0) {
	_, spans := block_spans(e, b)
	own := block_begin_group(b)
	#reverse for span in spans {
		if span.end <= span.start {
			continue
		}
		text, _ := buffer.text_slice(b, span.start, span.end, context.temp_allocator)
		out: string
		if replace != 0 {
			out = strings.repeat(rune_string(replace), utf8.rune_count_in_string(text), context.temp_allocator)
		} else {
			out = case_text(text, change)
		}
		if out != text {
			buffer.delete_range(b, span.start, span.end)
			buffer.insert(b, span.start, out)
		}
	}
	if own {
		buffer.end_group(b)
	}
	buffer.set_cursor(b, spans[0].start)
	exit_visual(e, b)
}

// `p` / `P` over a block: the rectangle is replaced by the register. A .Block register goes in
// as a rectangle at the block's top-left; any other register goes in once there. `p` keeps the
// removed rectangle in the register, `P` leaves the register alone.
@(private)
block_put_over :: proc(e: ^Editor, b: ^buffer.Buffer, keep_register: bool) {
	reg, kind := register_for_put(e)
	reg = strings.clone(reg, context.temp_allocator)
	rect, spans := block_spans(e, b)
	removed := block_register_text(b, spans)
	own := block_begin_group(b)
	block_remove_spans(b, spans)
	top_left := spans[0].start
	buffer.set_cursor(b, top_left)
	switch {
	case len(reg) == 0:
	case kind == .Block:
		block_put_rows(b, reg, rect.first_row, rect.start_col)
	case:
		buffer.insert(b, top_left, strings.trim_suffix(reg, "\n"))
	}
	if own {
		buffer.end_group(b)
	}
	if !keep_register {
		store_register(e, removed, .Block)
	}
	buffer.set_cursor(b, top_left)
	exit_visual(e, b)
}

// Normal-mode `p` / `P` of a .Block register: the rows go in as a rectangle starting after (or
// at) the cursor column, one per line from the cursor line down.
@(private)
block_put :: proc(e: ^Editor, b: ^buffer.Buffer, reg: string, after: bool) {
	row, byte_col := buffer.line_col(b, b.cursor)
	line, _ := line_text_no_nl(b, row)
	lo, hi := char_display_cols(b, row, byte_col)
	col := hi if after && len(line) > 0 else lo
	own := block_begin_group(b)
	block_put_rows(b, reg, row, col)
	if own {
		buffer.end_group(b)
	}
	at, _ := block_insert_point(line, col)
	buffer.set_cursor(b, buffer.offset_of_line(b, row) + at)
	settle_normal(e, b)
}

// Inserts the newline-separated rows of `reg` at display column `col` of consecutive lines from
// `first_row`, adding lines at the end of the Buffer when it runs out. Short lines are padded to
// `col`; when text follows the insertion, each row is padded to the block's width so the columns
// after it stay aligned (Vim's block put).
@(private)
block_put_rows :: proc(b: ^buffer.Buffer, reg: string, first_row, col: int) {
	rows := strings.split(reg, "\n", context.temp_allocator)
	width := 0
	for r in rows {
		width = max(width, display_col_for_byte(r, len(r)))
	}
	if missing := first_row + len(rows) - buffer.line_count(b); missing > 0 {
		buffer.insert(b, buffer.length(b), strings.repeat("\n", missing, context.temp_allocator))
	}
	#reverse for text, i in rows {
		row := first_row + i
		line, _ := line_text_no_nl(b, row)
		at, pad := block_insert_point(line, col)
		piece := text
		if at < len(line) {
			if fill := width - display_col_for_byte(text, len(text)); fill > 0 {
				piece = strings.concatenate({text, strings.repeat(" ", fill, context.temp_allocator)}, context.temp_allocator)
			}
		} else if len(text) == 0 {
			continue
		}
		if pad > 0 {
			piece = strings.concatenate({strings.repeat(" ", pad, context.temp_allocator), piece}, context.temp_allocator)
		}
		buffer.insert(b, buffer.offset_of_line(b, row) + at, piece)
	}
}
