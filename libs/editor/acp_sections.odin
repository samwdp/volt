package editor

import "core:fmt"
import "core:math"
import "core:strings"
import "core:time"
import "core:unicode/utf8"
import "clients:acp_client"
import "libs:buffer"
import nfs "libs:editor/nerd_font_symbols"
import "libs:input"
import "libs:model"

// ACP Buffer sections. The ACP Buffer is painted as Plan (when the agent sent one), Output (the
// chat), and Input (the typed prompt). The status strip under Input is chrome only — not a
// section (no focus, no cycle, no mouse hit). Input is the Buffer's own text, edited by the
// normal Vim engine. Plan and Output are read-only: they keep their own cursor and Visual
// selection and are navigated with a small Vim subset (h j k l w b e 0 $ gg G ctrl+d ctrl+u v V
// y yy). ctrl+n / ctrl+p and ctrl+tab move between sections (ctrl+j / ctrl+k stay pane moves).

Acp_Section :: enum {
	Input,
	Output,
	Plan,
}

// Section order on screen, top to bottom.
@(private)
ACP_SECTION_ORDER :: [3]Acp_Section{.Plan, .Output, .Input}

// Cursor and selection of a read-only section; offsets are bytes of the section text.
Acp_Read_View :: struct {
	cursor, anchor: int,
	selecting:      bool,
	linewise:       bool,
	// Wanted display column for vertical moves.
	want_col:       int,
	// First visible pixel row, kept by the painter so the cursor stays in view.
	scroll_px:      f32,
	// Output follows the tail until the user moves; `G` follows again.
	detached:       bool,
	// A first key waiting for its second: 'g' (gg) or 'y' (yy).
	pending:        rune,
	// The wheel scrolled the section away from its cursor: the painter stops pulling the cursor
	// back into view until the next key.
	free_scroll:    bool,
}

Acp_Block_Kind :: enum {
	Plain,
	User,
	Agent,
	Tool,
	// Text and diff lines the agent attached to the tool call above.
	Tool_Body,
	Tool_Diff,
	Notice,
	Permission,
	// An ACP Subagent header (`item` is its index in the client's subagents) and its body.
	Subagent,
	Subagent_Body,
}

// One painted block of a section text: bytes [start, end), rows [row_first, row_first+row_count).
Acp_Block :: struct {
	kind:      Acp_Block_Kind,
	start:     int,
	end:       int,
	row_first: int,
	row_count: int,
	// Index into the client's items (tool status) or, for Subagent blocks, its subagents; -1 when
	// the block has none.
	item:      int,
	// The next block continues this one (a tool title and its body): no gap between them.
	joined:    bool,
}

// A rectangle in the coordinates of the Pane the ACP Buffer is painted in.
Acp_Rect :: struct {
	x, y, w, h: f32,
}

// Where the painter put each section last frame; mouse and wheel read it back.
Acp_Geometry :: struct {
	valid:     bool,
	step, cw:  f32,
	// Text column of the sections and the width of a chat bubble.
	body_x:    f32,
	body_w:    f32,
	bubble_w:  f32,
	// Whole section (header included) and its rows area, per section; zero height: not painted.
	frames:    [Acp_Section]Acp_Rect,
	bodies:    [Acp_Section]Acp_Rect,
}

// One wrapped row of a block: bytes [start, end) of the section text.
Acp_Row :: struct {
	start, end: int,
	block:      int,
}

// Text of a read-only section with the wrapping the painter uses. Blocks are separated by one
// newline in `text`; wrapped rows of a block are contiguous.
Acp_Layout :: struct {
	text:   string,
	blocks: []Acp_Block,
	rows:   []Acp_Row,
}

ACP_DEFAULT_COLS :: 80
ACP_DEFAULT_BUBBLE_COLS :: 60
// Nest pad before tool body / diff rows (Rust `ACP_TOOL_NEST_PAD`).
ACP_TOOL_NEST_PAD :: "  "
// Lines of a tool call's text / diff the Output shows before "… N more lines".
ACP_TOOL_CONTENT_LINES :: 8
ACP_TOOL_DIFF_LINES :: 16
// Most rows the Input section grows to.
ACP_INPUT_MAX_ROWS :: 10

// Live spinner frame (Rust `SPINNER_FRAMES`). Layout rebuilds each paint so this animates.
acp_spinner_frame :: proc() -> string {
	frames := [6]string{"◜", "◠", "◝", "◞", "◡", "◟"}
	ms := time.to_unix_nanoseconds(time.now()) / 1_000_000
	return frames[int((ms / 120) % len(frames))]
}

// Status glyph for a tool-call title (Rust `acp_status_segments`).
acp_tool_status_glyph :: proc(status: string) -> string {
	switch status {
	case "completed":
		return nfs.FA_CHECK
	case "failed", "error":
		return nfs.COD_ERROR
	case "in_progress":
		return acp_spinner_frame()
	case "pending":
		return nfs.DEV_CIRCLECI
	}
	return nfs.COD_WARNING
}

// Status glyph for a Plan pane row. in_progress uses the same live spinner as tool calls.
acp_plan_status_glyph :: proc(status: string) -> string {
	switch status {
	case "completed":
		return nfs.MD_CHECKBOX_MARKED
	case "cancelled":
		return nfs.COD_CIRCLE_SLASH
	case "in_progress":
		return acp_spinner_frame()
	case "pending":
		return nfs.MD_CHECKBOX_BLANK_OUTLINE
	}
	return nfs.MD_CHECKBOX_BLANK_OUTLINE
}

// Kind glyph for a tool-call title (Rust `acp_tool_kind_icon`).
acp_tool_kind_glyph :: proc(kind: string) -> string {
	switch strings.to_lower(kind, context.temp_allocator) {
	case "read":
		return nfs.COD_NOTEBOOK
	case "edit":
		return nfs.COD_EDIT
	case "delete":
		return nfs.COD_DIFF_REMOVED
	case "move":
		return nfs.COD_ARROW_SWAP
	case "search":
		return nfs.COD_SEARCH
	case "execute":
		return nfs.COD_TERMINAL
	case "think":
		return nfs.COD_LIGHTBULB
	case "fetch":
		return nfs.COD_CLOUD_DOWNLOAD
	case "switch_mode", "switchmode":
		return nfs.COD_SYNC
	}
	return nfs.COD_TOOLS
}

@(private)
acp_prefix_nested_lines :: proc(text, prefix: string, allocator := context.temp_allocator) -> string {
	body := strings.trim_right_space(text)
	if len(body) == 0 {
		return ""
	}
	b := strings.builder_make(allocator)
	start := 0
	for start <= len(body) {
		nl := strings.index_byte(body[start:], '\n')
		line_end := len(body) if nl < 0 else start + nl
		strings.write_string(&b, prefix)
		strings.write_string(&b, body[start:line_end])
		if nl < 0 {
			break
		}
		strings.write_byte(&b, '\n')
		start = line_end + 1
		if start >= len(body) {
			break
		}
	}
	return strings.to_string(b)
}

// Plan text: the plan entries of the client, one per line, with status icons.
// Layout rebuilds each paint so in_progress rows animate via `acp_spinner_frame`.
acp_plan_text :: proc(client: ^acp_client.Session, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	for item in client.items {
		if item.kind != .Plan {
			continue
		}
		body := strings.trim_space(buffer.normalize_newlines(string(item.text[:]), allocator))
		if len(body) == 0 {
			continue
		}
		start := 0
		for start <= len(body) {
			nl := strings.index_byte(body[start:], '\n')
			line_end := len(body) if nl < 0 else start + nl
			line := strings.trim_right_space(body[start:line_end])
			if len(line) > 0 {
				if strings.builder_len(b) > 0 {
					strings.write_byte(&b, '\n')
				}
				status, content := acp_plan_line_parts(line)
				fmt.sbprintf(&b, "  %s %s", acp_plan_status_glyph(status), content)
			}
			if nl < 0 {
				break
			}
			start = line_end + 1
		}
	}
	return strings.to_string(b)
}

// Plan rows are `id\tstatus\tcontent` (or legacy `status\tcontent` / `[ ]` marks).
@(private)
acp_plan_line_parts :: proc(line: string) -> (status, content: string) {
	first := strings.index_byte(line, '\t')
	if first >= 0 {
		second := strings.index_byte(line[first + 1:], '\t')
		if second >= 0 {
			second += first + 1
			status = line[first + 1:second]
			content = line[second + 1:]
			if len(status) == 0 {
				status = "pending"
			}
			return status, content
		}
		status = line[:first]
		content = line[first + 1:]
		if len(status) == 0 {
			status = "pending"
		}
		return status, content
	}
	trimmed := strings.trim_left_space(line)
	switch {
	case strings.has_prefix(trimmed, "[x]"):
		return "completed", strings.trim_space(trimmed[len("[x]"):])
	case strings.has_prefix(trimmed, "[~]"):
		return "in_progress", strings.trim_space(trimmed[len("[~]"):])
	case strings.has_prefix(trimmed, "[ ]"):
		return "pending", strings.trim_space(trimmed[len("[ ]"):])
	}
	return "pending", trimmed
}

acp_has_plan :: proc(session: ^Acp_Session) -> bool {
	return len(acp_plan_text(&session.client)) > 0
}

// Header (+ optional body) for one ACP Subagent, interleaved at its announce point in Output.
@(private)
acp_append_subagent_blocks :: proc(
	sb: ^strings.Builder,
	blks: ^[dynamic]Acp_Block,
	rws: ^[dynamic]Acp_Row,
	subagent: acp_client.Subagent,
	index: int,
	wrap_cols: int,
	bubble_cols: int,
	allocator := context.temp_allocator,
) {
	append_piece :: proc(
		sb: ^strings.Builder,
		blks: ^[dynamic]Acp_Block,
		rws: ^[dynamic]Acp_Row,
		kind: Acp_Block_Kind,
		piece: string,
		cols: int,
		item_index: int,
		joined := false,
	) {
		if len(piece) == 0 {
			return
		}
		if len(blks^) > 0 {
			strings.write_byte(sb, '\n')
		}
		start := strings.builder_len(sb^)
		strings.write_string(sb, piece)
		block := Acp_Block {
			kind      = kind,
			start     = start,
			end       = start + len(piece),
			row_first = len(rws^),
			item      = item_index,
			joined    = joined,
		}
		append_wrapped_rows(rws, piece, start, cols, len(blks^))
		block.row_count = len(rws^) - block.row_first
		append(blks, block)
	}

	body := strings.trim_space(string(subagent.text[:]))
	show_body := subagent.expanded && len(body) > 0
	header := fmt.aprintf(
		"Subagent: %s %s",
		subagent.title,
		acp_client.subagent_fold_glyph(subagent.expanded),
		allocator = allocator,
	)
	append_piece(sb, blks, rws, .Subagent, header, wrap_cols, index, show_body)
	if show_body {
		append_piece(sb, blks, rws, .Subagent_Body, body, bubble_cols, index)
	}
}

// Builds the layout of a read-only section. Output blocks are the painted transcript entries
// (chat bubbles wrap at `bubble_cols`, the rest at `wrap_cols`).
acp_read_layout :: proc(
	session: ^Acp_Session,
	section: Acp_Section,
	allocator := context.temp_allocator,
) -> Acp_Layout {
	wrap_cols := session.wrap_cols if session.wrap_cols > 0 else ACP_DEFAULT_COLS
	bubble_cols := session.bubble_cols if session.bubble_cols > 0 else ACP_DEFAULT_BUBBLE_COLS
	text := strings.builder_make(allocator)
	blocks := make([dynamic]Acp_Block, allocator)
	rows := make([dynamic]Acp_Row, allocator)

	add :: proc(
		sb: ^strings.Builder,
		blks: ^[dynamic]Acp_Block,
		rws: ^[dynamic]Acp_Row,
		kind: Acp_Block_Kind,
		piece: string,
		cols: int,
		item_index: int,
		joined := false,
	) {
		if len(piece) == 0 {
			return
		}
		if len(blks^) > 0 {
			strings.write_byte(sb, '\n')
		}
		start := strings.builder_len(sb^)
		strings.write_string(sb, piece)
		block := Acp_Block {
			kind      = kind,
			start     = start,
			end       = start + len(piece),
			row_first = len(rws^),
			item      = item_index,
			joined    = joined,
		}
		append_wrapped_rows(rws, piece, start, cols, len(blks^))
		block.row_count = len(rws^) - block.row_first
		append(blks, block)
	}

	#partial switch section {
	case .Plan:
		add(&text, &blocks, &rows, .Plain, acp_plan_text(&session.client, allocator), wrap_cols, -1)
	case .Output:
		client := &session.client
		emitted := make([]bool, len(client.subagents), context.temp_allocator)
		for item, i in client.items {
			for subagent, si in client.subagents {
				if emitted[si] || subagent.at_item != i {
					continue
				}
				acp_append_subagent_blocks(
					&text, &blocks, &rows, subagent, si, wrap_cols, bubble_cols, allocator,
				)
				emitted[si] = true
			}
			switch item.kind {
			case .User:
				add(
					&text,
					&blocks,
					&rows,
					.User,
					strings.trim_space(buffer.normalize_newlines(string(item.text[:]), allocator)),
					bubble_cols,
					i,
				)
			case .Agent:
				add(
					&text,
					&blocks,
					&rows,
					.Agent,
					strings.trim_space(buffer.normalize_newlines(string(item.text[:]), allocator)),
					bubble_cols,
					i,
				)
			case .Tool:
				title := item.title if len(item.title) > 0 else "tool"
				status := item.status if len(item.status) > 0 else "pending"
				// Rust: status icon + kind icon + title (no bullet, no right-side status paint).
				title_line := fmt.aprintf(
					"%s %s %s",
					acp_tool_status_glyph(status),
					acp_tool_kind_glyph(item.tool_kind),
					title,
					allocator = allocator,
				)
				content := acp_clip_lines(string(item.content[:]), ACP_TOOL_CONTENT_LINES, allocator)
				diff := acp_clip_lines(string(item.diff[:]), ACP_TOOL_DIFF_LINES, allocator)
				if len(content) > 0 {
					content = acp_prefix_nested_lines(
						content,
						fmt.tprintf("%s%s ", ACP_TOOL_NEST_PAD, nfs.COD_CHEVRON_RIGHT),
						allocator,
					)
				}
				if len(diff) > 0 {
					diff = acp_prefix_nested_lines(diff, ACP_TOOL_NEST_PAD, allocator)
				}
				has_body := len(content) > 0 || len(diff) > 0
				add(&text, &blocks, &rows, .Tool, title_line, wrap_cols, i, has_body)
				add(&text, &blocks, &rows, .Tool_Body, content, wrap_cols, i, len(diff) > 0)
				add(&text, &blocks, &rows, .Tool_Diff, diff, wrap_cols, i)
			case .Notice:
				note := fmt.aprintf(
					"[%s]",
					strings.trim_space(buffer.normalize_newlines(string(item.text[:]), allocator)),
					allocator = allocator,
				)
				add(&text, &blocks, &rows, .Notice, note, wrap_cols, i)
			case .Thought, .Plan:
			}
		}
		if client.permission.active {
			note := fmt.aprintf("[permission needed: %s]", client.permission.title, allocator = allocator)
			add(&text, &blocks, &rows, .Permission, note, wrap_cols, -1)
		}
		for subagent, i in client.subagents {
			if emitted[i] {
				continue
			}
			acp_append_subagent_blocks(
				&text, &blocks, &rows, subagent, i, wrap_cols, bubble_cols, allocator,
			)
		}
	}
	return Acp_Layout{text = strings.to_string(text), blocks = blocks[:], rows = rows[:]}
}

// Splits `piece` (at byte `base` of the section text) into rows of at most `cols` display
// columns. Prefer word boundaries (same rules as Buffer soft-wrap); hard-break only when a
// single token is wider than `cols`. Newlines always end a row.
@(private)
append_wrapped_rows :: proc(rows: ^[dynamic]Acp_Row, piece: string, base, cols: int, block: int) {
	limit := max(cols, 1)
	line_start := 0
	i := 0
	for i <= len(piece) {
		at_end := i >= len(piece)
		nl_size := 0
		if !at_end {
			r, size := utf8.decode_rune_in_string(piece[i:])
			if r != '\n' {
				i += size
				continue
			}
			nl_size = size
		}
		line := piece[line_start:i]
		segs: [dynamic]Wrap_Segment
		segs.allocator = context.temp_allocator
		wrap_line_into(line, limit, limit, &segs, context.temp_allocator)
		for seg in segs {
			append(rows, Acp_Row{base + line_start + seg.start_byte, base + line_start + seg.end_byte, block})
		}
		if at_end {
			break
		}
		i += nl_size
		line_start = i
	}
}

// The first `limit` lines of `text`, then "… N more lines" when there are others.
@(private)
acp_clip_lines :: proc(text: string, limit: int, allocator := context.temp_allocator) -> string {
	// Tool payloads from Windows agents often keep CRLF. Paint expands leftover `\r` to `^M`.
	body := strings.trim_right_space(buffer.normalize_newlines(text, allocator))
	if len(body) == 0 {
		return ""
	}
	end := 0
	for _ in 0 ..< limit {
		nl := strings.index_byte(body[end:], '\n')
		if nl < 0 {
			return body
		}
		end += nl + 1
	}
	rest := strings.count(body[end:], "\n") + 1
	return fmt.aprintf("%s\n… %d more lines", body[:end - 1], rest, allocator = allocator)
}

// Rows `text` wraps into at `cols` columns (the Input section and its caret use the same rows as
// the read-only sections).
acp_wrap_rows :: proc(text: string, cols: int, allocator := context.temp_allocator) -> []Acp_Row {
	rows := make([dynamic]Acp_Row, allocator)
	append_wrapped_rows(&rows, text, 0, cols, 0)
	return rows[:]
}

// Painted height of one Output block: its rows, bubble padding and the gap to the next block.
acp_block_height :: proc(block: Acp_Block, step: f32) -> f32 {
	h := f32(block.row_count) * step
	gap := f32(0) if block.joined else f32(4)
	#partial switch block.kind {
	case .User, .Agent, .Subagent_Body:
		return h + 6 + 4
	case .Tool, .Tool_Body, .Tool_Diff, .Subagent:
		return h + 2 + gap
	}
	return h + 4
}

// Top of every Output block (relative to the first) and the total height.
acp_output_tops :: proc(layout: Acp_Layout, step: f32, allocator := context.temp_allocator) -> (tops: []f32, total: f32) {
	tops = make([]f32, len(layout.blocks), allocator)
	for block, i in layout.blocks {
		tops[i] = total
		total += acp_block_height(block, step)
	}
	return
}

// Text column of a block in the Output (user bubbles hug the right edge).
acp_block_text_x :: proc(geom: ^Acp_Geometry, kind: Acp_Block_Kind) -> f32 {
	if kind == .User {
		return geom.body_x + geom.body_w - geom.bubble_w
	}
	return geom.body_x
}

// Byte offset of the character under Pane point (x, y) in read-only `section`, as last painted.
// Points between rows or past a row's end land on the nearest character. False when the section
// was not painted or is empty.
acp_read_offset_at :: proc(session: ^Acp_Session, section: Acp_Section, x, y: f32) -> (offset: int, ok: bool) {
	geom := &session.geom
	if !geom.valid || section == .Input || geom.step <= 0 || geom.bodies[section].h <= 0 {
		return 0, false
	}
	layout := acp_read_layout(session, section)
	if len(layout.rows) == 0 {
		return 0, false
	}
	view := &session.views[section]
	body := geom.bodies[section]
	row_index := 0
	text_x := geom.body_x
	switch section {
	case .Plan:
		first := int(view.scroll_px / geom.step + 0.5)
		row_index = first + int(math.floor((y - body.y) / geom.step))
	case .Output:
		tops, _ := acp_output_tops(layout, geom.step)
		local := y - body.y + view.scroll_px
		block_index := 0
		for top, i in tops {
			if top <= local {
				block_index = i
			}
		}
		block := layout.blocks[block_index]
		within := int(math.floor((local - tops[block_index]) / geom.step))
		row_index = block.row_first + clamp(within, 0, block.row_count - 1)
		text_x = acp_block_text_x(geom, block.kind)
	case .Input:
	}
	row_index = clamp(row_index, 0, len(layout.rows) - 1)
	return acp_offset_in_row(layout.text, layout.rows[row_index], x - text_x, geom.cw), true
}

// Offset of the character at pixel `dx` into `row` (clamped onto a character of the row).
// Columns are display columns so a Tab covers the same cells as when drawn.
@(private)
acp_offset_in_row :: proc(text: string, row: Acp_Row, dx, cw: f32) -> int {
	target := max(int(math.floor(dx / max(cw, 1))), 0)
	offset := row.start
	col := 0
	for offset < row.end {
		r, size := utf8.decode_rune_in_string(text[offset:])
		width := display_columns_for_rune(r, col, TAB_WIDTH)
		if col + width > target {
			break
		}
		col += width
		offset += size
		if col >= target {
			break
		}
	}
	if row.end > row.start && offset >= row.end {
		return last_char_start(text[:row.end])
	}
	return offset
}

// The section whose frame holds Pane point (x, y); false outside all of them.
acp_section_at :: proc(session: ^Acp_Session, x, y: f32) -> (section: Acp_Section, ok: bool) {
	for candidate in Acp_Section {
		f := session.geom.frames[candidate]
		if f.h > 0 && x >= f.x && x < f.x + f.w && y >= f.y && y < f.y + f.h {
			return candidate, true
		}
	}
	return .Input, false
}

// Offset in the Input text under Pane point (x, y), as last painted.
acp_input_offset_at :: proc(session: ^Acp_Session, input_text: string, x, y: f32) -> int {
	geom := &session.geom
	if !geom.valid || geom.step <= 0 {
		return 0
	}
	cols := session.wrap_cols if session.wrap_cols > 0 else ACP_DEFAULT_COLS
	rows := acp_wrap_rows(input_text, cols)
	if len(rows) == 0 {
		return 0
	}
	row_index := clamp(session.input_first + int(math.floor((y - geom.bodies[.Input].y) / geom.step)), 0, len(rows) - 1)
	return acp_offset_in_row(input_text, rows[row_index], x - geom.body_x, geom.cw)
}

// Offset of the header of subagent `index` in the Output layout.
acp_subagent_block_offset :: proc(layout: Acp_Layout, index: int) -> (offset: int, ok: bool) {
	for block in layout.blocks {
		if block.kind == .Subagent && block.item == index {
			return block.start, true
		}
	}
	return 0, false
}

// Selected bytes [lo, hi) of read-only section `section` when it is in Visual mode.
acp_read_selection :: proc(session: ^Acp_Session, section: Acp_Section, text: string) -> (lo, hi: int, ok: bool) {
	view := &session.views[section]
	if section == .Input || !view.selecting || len(text) == 0 {
		return 0, 0, false
	}
	a, b := min(view.anchor, view.cursor), max(view.anchor, view.cursor)
	a, b = min(a, len(text)), min(b, len(text))
	if view.linewise {
		lo, _ = line_bounds(text, a)
		_, hi = line_bounds(text, b)
		return lo, hi, hi > lo
	}
	return a, min(rune_end(text, b), len(text)), true
}

// --- Section focus -------------------------------------------------------------------------

acp_section :: proc(session: ^Acp_Session) -> Acp_Section {
	return session.section
}

// Sections available now, top to bottom (Plan only while the agent has sent one).
@(private)
acp_sections_present :: proc(session: ^Acp_Session) -> [dynamic]Acp_Section {
	out := make([dynamic]Acp_Section, context.temp_allocator)
	for section in ACP_SECTION_ORDER {
		if section == .Plan && !acp_has_plan(session) {
			continue
		}
		append(&out, section)
	}
	return out
}

// Focuses `section` of the focused ACP Buffer. Leaving a read-only section drops its selection;
// entering one leaves Insert/Visual for Normal.
acp_section_focus :: proc(e: ^Editor, section: Acp_Section) -> bool {
	session := focused_acp_session(e)
	focused := model.focused_buffer(&e.model)
	if session == nil || focused == nil {
		return false
	}
	if section == .Plan && !acp_has_plan(session) {
		return false
	}
	acp_read_clear_selection(session)
	if section != .Input && e.vim.mode == .Insert {
		apply(e, &focused.text, .Normal_Enter)
	}
	if section != .Input && e.vim.mode == .Visual {
		exit_visual(e, &focused.text)
	}
	session.section = section
	e.acp_dock.focused = false
	if section == .Input {
		// Prompt edits stay after the transcript — never leave the cursor in program-owned text.
		floor := session.transcript_len
		if focused.text.cursor < floor {
			buffer.set_cursor(&focused.text, floor)
		}
		if e.vim.mode == .Visual && e.vim.anchor < floor {
			e.vim.anchor = floor
		}
	} else {
		view := &session.views[section]
		layout := acp_read_layout(session, section)
		view.cursor = clamp_cursor(layout.text, view.cursor)
		if section == .Output && !view.detached {
			view.cursor = last_char_start(layout.text)
		}
	}
	return true
}

// Click into Input: focus the section and enter Insert at `offset` so typing / paste / @ / slash work.
acp_input_enter_insert_at :: proc(e: ^Editor, offset: int) {
	session := focused_acp_session(e)
	focused := model.focused_buffer(&e.model)
	if session == nil || focused == nil {
		return
	}
	acp_read_clear_selection(session)
	session.section = .Input
	e.acp_dock.focused = false
	if e.vim.mode == .Visual {
		exit_visual(e, &focused.text)
	}
	floor := session.transcript_len
	enter_insert(e, &focused.text, max(offset, floor))
}

// Moves to the neighbouring section: `step` 1 is down (toward Input), -1 up. `wrap` cycles.
acp_section_step :: proc(e: ^Editor, step: int, wrap: bool) -> bool {
	session := focused_acp_session(e)
	if session == nil {
		return false
	}
	present := acp_sections_present(session)
	index := 0
	for section, i in present {
		if section == session.section {
			index = i
			break
		}
	}
	next := index + step
	if next < 0 || next >= len(present) {
		if !wrap {
			return false
		}
		next = (next + len(present)) % len(present)
	}
	return acp_section_focus(e, present[next])
}

// Drops the Visual selection and half-typed gg / yy of every read-only section.
@(private)
acp_read_clear_selection :: proc(session: ^Acp_Session) {
	for &view in session.views {
		view.selecting = false
		view.pending = 0
	}
}

// --- Read-only section keys ------------------------------------------------------------------

// Chords of a focused Plan/Output section. True when the chord was consumed; keys that edit text
// are swallowed (the section is read-only) and the insert keys move to Input. Leader chords,
// `:`, subagent keys and everything with ctrl/alt reach the normal keymap.
@(private)
acp_section_key :: proc(e: ^Editor, focused: ^model.Buffer, chord: input.Chord) -> bool {
	if focused.kind != .Acp || e.picker.open || e.acp_dock.focused {
		return false
	}
	session := focused_acp_session(e)
	if session == nil {
		return false
	}
	// ctrl+n / ctrl+p step sections in any non-Insert mode so Workspace ctrl+j / ctrl+k keep
	// moving Panes. Insert keeps autocomplete (ctrl+n / ctrl+p) and the command picker free.
	if e.vim.mode != .Insert &&
	   e.vim.pending_kind == .None &&
	   e.vim.pending_count == 0 &&
	   .Ctrl in chord.mods &&
	   (chord.mods - {.Shift, .Ctrl}) == {} {
		switch chord.key {
		case 'n':
			return acp_section_step(e, 1, wrap = true)
		case 'p':
			return acp_section_step(e, -1, wrap = true)
		}
	}
	if e.vim.mode == .Insert || e.vim.pending_kind != .None || e.vim.pending_count > 0 {
		return false
	}
	if session.section == .Input {
		return acp_input_escape(e, focused, chord)
	}
	if session.section == .Plan && !acp_has_plan(session) {
		session.section = .Input
		return false
	}
	section := session.section
	view := &session.views[section]
	view.free_scroll = false
	layout := acp_read_layout(session, section)
	text := layout.text

	if .Ctrl in chord.mods && (chord.mods - {.Shift, .Ctrl}) == {} {
		switch chord.key {
		case 'd':
			acp_read_page(session, section, layout, 1)
			return true
		case 'u':
			acp_read_page(session, section, layout, -1)
			return true
		}
		return false
	}
	if (chord.mods - {.Shift}) != {} {
		return false
	}
	key := chord.key

	pending := view.pending
	view.pending = 0
	if pending == 'g' && key == 'g' {
		view.detached = true
		acp_read_set(view, text, 0)
		view.want_col = 0
		return true
	}
	if pending == 'y' && key == 'y' {
		lo, hi := line_bounds(text, view.cursor)
		acp_read_yank(e, text[lo:hi], .Lines)
		return true
	}

	moved := false
	switch key {
	case 'h', input.KEY_LEFT:
		moved = true
		acp_read_set(view, text, prev_rune_in_line(text, view.cursor))
		view.want_col = acp_col_of(layout, view.cursor)
	case 'l', input.KEY_RIGHT:
		moved = true
		acp_read_set(view, text, next_rune_in_line(text, view.cursor))
		view.want_col = acp_col_of(layout, view.cursor)
	case 'j', input.KEY_DOWN:
		moved = true
		acp_read_vertical(view, layout, 1)
	case 'k', input.KEY_UP:
		moved = true
		acp_read_vertical(view, layout, -1)
	case '0', '^':
		moved = true
		lo, _ := line_bounds(text, view.cursor)
		acp_read_set(view, text, lo)
		view.want_col = 0
	case '$':
		moved = true
		_, hi := line_bounds(text, view.cursor)
		acp_read_set(view, text, hi)
		view.want_col = max(int)
	case 'w':
		moved = true
		acp_read_set(view, text, word_forward(text, view.cursor))
		view.want_col = acp_col_of(layout, view.cursor)
	case 'b':
		moved = true
		acp_read_set(view, text, word_backward(text, view.cursor))
		view.want_col = acp_col_of(layout, view.cursor)
	case 'e':
		moved = true
		acp_read_set(view, text, word_end_forward(text, view.cursor))
		view.want_col = acp_col_of(layout, view.cursor)
	case 'g':
		view.pending = 'g'
	case 'G':
		acp_read_set(view, text, last_char_start(text))
		view.want_col = acp_col_of(layout, view.cursor)
		view.detached = section != .Output
	case input.KEY_PAGEDOWN:
		moved = true
		acp_read_page(session, section, layout, 1)
	case input.KEY_PAGEUP:
		moved = true
		acp_read_page(session, section, layout, -1)
	case 'v', 'V':
		acp_read_visual(e, focused, view, key == 'V')
	case 'y':
		if view.selecting {
			if lo, hi, ok := acp_read_selection(session, section, text); ok {
				kind := Register_Kind.Lines if view.linewise else Register_Kind.Chars
				piece := text[lo:hi]
				if view.linewise {
					piece = strings.concatenate({piece, "\n"}, context.temp_allocator)
				}
				acp_read_yank(e, piece, kind)
			}
			acp_read_leave_visual(e, view)
		} else {
			view.pending = 'y'
		}
	case input.KEY_ESCAPE:
		acp_read_leave_visual(e, view)
	case 'i', 'a', 'I', 'A', 'o', 'O', 'c', 'C', 's', 'S':
		acp_focus_input(e)
	// Workspace chrome / search that must reach the keymap (not section motions).
	// `\` `|` splits, `-` `_` oil, `n` `N` `*` `#` search — same class as `/` `:` space.
	case ' ', ':', '[', ']', 'z', '/', '?', '\\', '|', '-', '_', 'n', 'N', '*', '#', input.KEY_TAB:
		return false
	case:
		// Read-only: unmapped printable keys (d, x, p, …) do nothing.
		if key < 0x21 || key > 0x7e {
			return false
		}
	}
	if moved && section == .Output {
		view.detached = true
	}
	return true
}

// Escape in Normal mode on the Input section moves up to Output (Rust's Esc-Esc: Insert Escape
// already left Insert, this is the second). Visual, pending operators, the Docks, the pickers
// and Minor Modes keep their own Escape.
@(private)
acp_input_escape :: proc(e: ^Editor, focused: ^model.Buffer, chord: input.Chord) -> bool {
	if chord.key != input.KEY_ESCAPE || chord.mods != {} || e.vim.mode != .Normal || e.vim.operator != .None {
		return false
	}
	if e.autocomplete.open || hover_visible(e) || active_minor_mode(e, focused) != .None {
		return false
	}
	return acp_section_focus(e, .Output)
}

@(private)
acp_read_visual :: proc(e: ^Editor, focused: ^model.Buffer, view: ^Acp_Read_View, linewise: bool) {
	if view.selecting && view.linewise == linewise {
		acp_read_leave_visual(e, view)
		return
	}
	if !view.selecting {
		view.anchor = view.cursor
	}
	view.selecting = true
	view.linewise = linewise
	e.vim.mode = .Visual
	e.vim.visual_linewise = linewise
	e.vim.visual_block = false
	e.vim.anchor = focused.text.cursor
}

@(private)
acp_read_leave_visual :: proc(e: ^Editor, view: ^Acp_Read_View) {
	view.selecting = false
	if e.vim.mode == .Visual {
		e.vim.mode = .Normal
		e.vim.visual_linewise = false
		e.vim.visual_block = false
	}
}

// --- Mouse ------------------------------------------------------------------------------------

// A click on read-only `section` at text `offset` (see `acp_read_offset_at`): focuses the section
// and puts its cursor there. In Output the click stops the tail-follow like any cursor move.
acp_read_click :: proc(e: ^Editor, section: Acp_Section, offset: int) -> bool {
	session := focused_acp_session(e)
	if session == nil || section == .Input {
		return false
	}
	if !acp_section_focus(e, section) {
		return false
	}
	view := &session.views[section]
	layout := acp_read_layout(session, section)
	view.cursor = clamp_cursor(layout.text, offset)
	view.want_col = acp_col_of(layout, view.cursor)
	view.free_scroll = false
	if section == .Output {
		view.detached = true
	}
	return true
}

// A drag that started at `anchor` reached `offset`: selects the characters between (Visual).
acp_read_drag :: proc(e: ^Editor, section: Acp_Section, anchor, offset: int) -> bool {
	session := focused_acp_session(e)
	focused := model.focused_buffer(&e.model)
	if session == nil || focused == nil || section == .Input || session.section != section {
		return false
	}
	view := &session.views[section]
	layout := acp_read_layout(session, section)
	target := clamp_cursor(layout.text, offset)
	if !view.selecting {
		if clamp_cursor(layout.text, anchor) == target {
			return false
		}
		view.selecting = true
		view.linewise = false
		e.vim.mode = .Visual
		e.vim.visual_linewise = false
		e.vim.visual_block = false
		e.vim.anchor = focused.text.cursor
	}
	view.anchor = clamp_cursor(layout.text, anchor)
	view.cursor = target
	view.want_col = acp_col_of(layout, target)
	view.free_scroll = false
	return true
}

// Scrolls read-only `section` by `delta_px` (positive: down) without moving its cursor. Output
// stops following the tail; scrolling down while it follows the tail has nothing to show.
acp_wheel :: proc(session: ^Acp_Session, section: Acp_Section, delta_px: f32) -> bool {
	if section == .Input || delta_px == 0 {
		return false
	}
	view := &session.views[section]
	if section == .Output && !view.detached && delta_px > 0 {
		return false
	}
	view.scroll_px = max(view.scroll_px + delta_px, 0)
	view.free_scroll = true
	if section == .Output {
		view.detached = true
	}
	return true
}

@(private)
acp_read_yank :: proc(e: ^Editor, text: string, kind: Register_Kind) {
	if len(text) == 0 {
		return
	}
	store_register(e, text, kind)
	log_message(e, fmt.tprintf("acp: yanked %d characters", len(text)))
}

// Puts the cursor at `offset`, clamped onto a character.
@(private)
acp_read_set :: proc(view: ^Acp_Read_View, text: string, offset: int) {
	view.cursor = clamp_cursor(text, offset)
}

@(private)
acp_col_of :: proc(layout: Acp_Layout, offset: int) -> int {
	if len(layout.rows) == 0 {
		return 0
	}
	row := layout.rows[acp_row_of(layout.rows, offset)]
	line := layout.text[row.start:row.end]
	return display_col_for_byte(line, min(offset, row.end) - row.start)
}

// Index of the wrapped row holding `offset` (the later row at a wrap boundary).
acp_row_of :: proc(rows: []Acp_Row, offset: int) -> int {
	found := 0
	for row, i in rows {
		if row.start <= offset {
			found = i
		} else {
			break
		}
	}
	return found
}

@(private)
acp_read_vertical :: proc(view: ^Acp_Read_View, layout: Acp_Layout, delta: int) {
	if len(layout.rows) == 0 {
		return
	}
	row := acp_row_of(layout.rows, view.cursor)
	next := clamp(row + delta, 0, len(layout.rows) - 1)
	acp_read_to_row(view, layout, next)
}

@(private)
acp_read_to_row :: proc(view: ^Acp_Read_View, layout: Acp_Layout, row_index: int) {
	row := layout.rows[row_index]
	line := layout.text[row.start:row.end]
	offset := row.start
	col := 0
	for offset < row.end && col < view.want_col {
		r, size := utf8.decode_rune_in_string(layout.text[offset:])
		width := display_columns_for_rune(r, col, TAB_WIDTH)
		if col + width > view.want_col {
			break
		}
		col += width
		offset += size
	}
	if len(line) > 0 && offset >= row.end {
		offset = last_char_start(layout.text[:row.end])
	}
	view.cursor = clamp_cursor(layout.text, offset)
}

@(private)
acp_read_page :: proc(session: ^Acp_Session, section: Acp_Section, layout: Acp_Layout, direction: int) {
	view := &session.views[section]
	if len(layout.rows) == 0 {
		return
	}
	half := max(session.view_rows[section] / 2, 1)
	row := acp_row_of(layout.rows, view.cursor)
	acp_read_to_row(view, layout, clamp(row + direction * half, 0, len(layout.rows) - 1))
	if section == .Output {
		view.detached = true
	}
}

// --- Text helpers (byte offsets, UTF-8) ------------------------------------------------------

// Bytes [start, end) of the newline-delimited line holding `offset` (`end` is before the newline).
@(private)
line_bounds :: proc(text: string, offset: int) -> (start, end: int) {
	off := min(max(offset, 0), len(text))
	start = strings.last_index_byte(text[:off], '\n') + 1
	nl := strings.index_byte(text[off:], '\n')
	end = len(text) if nl < 0 else off + nl
	return
}

@(private)
rune_end :: proc(text: string, offset: int) -> int {
	if offset >= len(text) {
		return len(text)
	}
	_, size := utf8.decode_rune_in_string(text[offset:])
	return offset + size
}

@(private)
last_char_start :: proc(text: string) -> int {
	if len(text) == 0 {
		return 0
	}
	_, size := utf8.decode_last_rune_in_string(text)
	return len(text) - size
}

// Cursor offsets rest on a character start; on a line end they back up to its last character.
@(private)
clamp_cursor :: proc(text: string, offset: int) -> int {
	off := min(max(offset, 0), len(text))
	for off > 0 && off < len(text) && !utf8.rune_start(text[off]) {
		off -= 1
	}
	start, end := line_bounds(text, off)
	if off >= end && end > start {
		return last_char_start(text[:end])
	}
	return off
}

@(private)
prev_rune_in_line :: proc(text: string, offset: int) -> int {
	start, _ := line_bounds(text, offset)
	if offset <= start {
		return offset
	}
	_, size := utf8.decode_last_rune_in_string(text[:offset])
	return offset - size
}

@(private)
next_rune_in_line :: proc(text: string, offset: int) -> int {
	_, end := line_bounds(text, offset)
	next := rune_end(text, offset)
	if next >= end {
		return offset
	}
	return next
}

@(private)
Word_Class :: enum {
	Space,
	Word,
	Punct,
}

@(private)
word_class :: proc(r: rune) -> Word_Class {
	switch r {
	case ' ', '\t', '\n', '\r':
		return .Space
	case '_', '0' ..= '9', 'a' ..= 'z', 'A' ..= 'Z':
		return .Word
	}
	if r > 0x7f {
		return .Word
	}
	return .Punct
}

@(private)
word_forward :: proc(text: string, offset: int) -> int {
	i := offset
	if i >= len(text) {
		return i
	}
	r, size := utf8.decode_rune_in_string(text[i:])
	class := word_class(r)
	i += size
	for class != .Space && i < len(text) {
		r, size = utf8.decode_rune_in_string(text[i:])
		if word_class(r) != class {
			break
		}
		i += size
	}
	for i < len(text) {
		r, size = utf8.decode_rune_in_string(text[i:])
		if word_class(r) != .Space {
			break
		}
		i += size
	}
	return min(i, last_char_start(text))
}

@(private)
word_backward :: proc(text: string, offset: int) -> int {
	i := offset
	for i > 0 {
		r, size := utf8.decode_last_rune_in_string(text[:i])
		if word_class(r) != .Space {
			break
		}
		i -= size
	}
	if i == 0 {
		return 0
	}
	r, _ := utf8.decode_last_rune_in_string(text[:i])
	class := word_class(r)
	for i > 0 {
		prev, size := utf8.decode_last_rune_in_string(text[:i])
		if word_class(prev) != class {
			break
		}
		i -= size
	}
	return i
}

@(private)
word_end_forward :: proc(text: string, offset: int) -> int {
	i := rune_end(text, offset)
	for i < len(text) {
		r, size := utf8.decode_rune_in_string(text[i:])
		if word_class(r) != .Space {
			break
		}
		i += size
	}
	if i >= len(text) {
		return last_char_start(text)
	}
	r, size := utf8.decode_rune_in_string(text[i:])
	class := word_class(r)
	last := i
	i += size
	for i < len(text) {
		r, size = utf8.decode_rune_in_string(text[i:])
		if word_class(r) != class {
			break
		}
		last = i
		i += size
	}
	return last
}
