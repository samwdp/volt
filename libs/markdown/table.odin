package markdown

import "core:strings"
import "core:unicode/utf8"

// Markdown table formatting and cell navigation (Rust `markdown_table.rs`). Works on the
// contiguous block of `|…|` lines around the cursor; columns are rune columns. Every string
// and slice comes from the caller's allocator (the editor passes the temp allocator).

Table_Align :: enum u8 {
	None,
	Left,
	Right,
	Center,
}

Table_Row :: struct {
	prefix:       string,
	cells:        [dynamic]string,
	is_delimiter: bool,
	aligns:       [dynamic]Table_Align,
}

Table :: struct {
	rows:         [dynamic]Table_Row,
	column_count: int,
}

Table_Target :: struct {
	row:    int,
	cell:   int,
	offset: int,
}

// Replacement for the block: `text` covers every block line (joined by '\n', no trailing
// newline) and the cursor lands at block-relative `cursor_row`, rune column `cursor_col`.
Table_Edit :: struct {
	text:       string,
	cursor_row: int,
	cursor_col: int,
}

// Splits `|a|b|` (optionally indented) into its leading whitespace and raw cells.
table_parse_line :: proc(
	line: string,
	allocator := context.allocator,
) -> (
	prefix: string,
	cells: [dynamic]string,
	ok: bool,
) {
	trimmed_end := strings.trim_right_space(line)
	body := strings.trim_left_space(trimmed_end)
	prefix = trimmed_end[:len(trimmed_end) - len(body)]
	if !strings.has_prefix(body, "|") || !strings.has_suffix(body, "|") || utf8.rune_count(body) < 3 {
		return "", nil, false
	}
	cells = make([dynamic]string, allocator)
	inner := body[1:len(body) - 1]
	for part in strings.split_iterator(&inner, "|") {
		append(&cells, part)
	}
	return prefix, cells, len(cells) > 0
}

table_is_line :: proc(line: string) -> bool {
	_, _, ok := table_parse_line(line, context.temp_allocator)
	return ok
}

// A table from `lines` (one contiguous run of table lines). Needs a header, a delimiter row
// with at least one `--` cell, and two or more columns.
table_detect :: proc(lines: []string, allocator := context.allocator) -> (table: Table, ok: bool) {
	if len(lines) < 2 {
		return {}, false
	}
	table.rows = make([dynamic]Table_Row, allocator)
	for line in lines {
		prefix, cells := table_parse_line(line, allocator) or_return
		table.column_count = max(table.column_count, len(cells))
		append(&table.rows, Table_Row{prefix = prefix, cells = cells})
	}
	if table.column_count < 2 || !table_is_delimiter_candidate(table.rows[1].cells[:]) {
		return {}, false
	}
	delim := &table.rows[1]
	delim.is_delimiter = true
	delim.aligns = make([dynamic]Table_Align, allocator)
	for i in 0 ..< table.column_count {
		append(&delim.aligns, table_cell_align(delim.cells[i] if i < len(delim.cells) else ""))
	}
	return table, true
}

@(private)
table_cell_align :: proc(cell: string) -> Table_Align {
	t := strings.trim_space(cell)
	left := strings.has_prefix(t, ":")
	right := strings.has_suffix(t, ":")
	switch {
	case left && right && len(t) >= 2:
		return .Center
	case left:
		return .Left
	case right:
		return .Right
	}
	return .None
}

@(private)
table_is_delimiter_candidate :: proc(cells: []string) -> bool {
	has_content, has_bootstrap := false, false
	for cell in cells {
		t := strings.trim_space(cell)
		if len(t) == 0 {
			continue
		}
		has_content = true
		t = strings.trim_prefix(t, ":")
		t = strings.trim_suffix(t, ":")
		if len(t) == 0 || strings.trim_left(t, "-") != "" {
			return false
		}
		if len(t) >= 2 {
			has_bootstrap = true
		}
	}
	return has_content && has_bootstrap
}

@(private)
table_cell :: proc(row: Table_Row, i: int) -> string {
	return strings.trim_space(row.cells[i]) if i < len(row.cells) else ""
}

// Column widths in runes; at least 3 so the delimiter row's `---` lines up with the cells.
table_widths :: proc(table: Table, allocator := context.allocator) -> []int {
	widths := make([]int, table.column_count, allocator)
	for &w in widths {
		w = 3
	}
	for row in table.rows {
		if row.is_delimiter {
			continue
		}
		for i in 0 ..< table.column_count {
			widths[i] = max(widths[i], utf8.rune_count(table_cell(row, i)))
		}
	}
	return widths
}

table_render :: proc(table: Table, widths: []int, allocator := context.allocator) -> string {
	sb := strings.builder_make(allocator)
	for row, r in table.rows {
		if r > 0 {
			strings.write_byte(&sb, '\n')
		}
		strings.write_string(&sb, row.prefix)
		for width, c in widths {
			strings.write_string(&sb, "| ")
			if row.is_delimiter {
				align := row.aligns[c] if c < len(row.aligns) else .None
				dashes := width
				if align == .Left || align == .Center {
					strings.write_byte(&sb, ':')
					dashes -= 1
				}
				if align == .Right || align == .Center {
					dashes -= 1
				}
				for _ in 0 ..< dashes {
					strings.write_byte(&sb, '-')
				}
				if align == .Right || align == .Center {
					strings.write_byte(&sb, ':')
				}
			} else {
				content := table_cell(row, c)
				strings.write_string(&sb, content)
				for _ in 0 ..< width - utf8.rune_count(content) {
					strings.write_byte(&sb, ' ')
				}
			}
			strings.write_byte(&sb, ' ')
		}
		strings.write_byte(&sb, '|')
	}
	return strings.to_string(sb)
}

// Cell under rune column `col` of block row `row` (its source text is `line`).
table_cursor_target :: proc(table: Table, row: int, line: string, col: int) -> (target: Table_Target, ok: bool) {
	if row < 0 || row >= len(table.rows) {
		return {}, false
	}
	prefix, cells := table_parse_line(line, context.temp_allocator) or_return
	column := utf8.rune_count(prefix)
	for i in 0 ..< table.column_count {
		column += 1
		cell := cells[i] if i < len(cells) else ""
		cell_start := column
		cell_end := cell_start + utf8.rune_count(cell)
		editable_start, editable_len := table_editable_bounds(cell, cell_start, cell_end)
		if col <= cell_start {
			return {row, i, 0}, true
		}
		if col <= cell_end {
			return {row, i, clamp(col - editable_start, 0, editable_len)}, true
		}
		column = cell_end
		if col <= column + 1 {
			return {row, min(i + 1, table.column_count - 1), 0}, true
		}
	}
	return {row, table.column_count - 1, 0}, true
}

@(private)
table_editable_bounds :: proc(cell: string, cell_start, cell_end: int) -> (start, length: int) {
	trimmed := strings.trim_space(cell)
	if len(trimmed) == 0 {
		return min(cell_start + 1, cell_end) if cell_start < cell_end else cell_start, 0
	}
	leading := utf8.rune_count(cell[:len(cell) - len(strings.trim_left_space(cell))])
	return cell_start + leading, utf8.rune_count(trimmed)
}

// Rune column of `target` in the rendered table.
table_target_col :: proc(table: Table, widths: []int, target: Table_Target) -> (row, col: int) {
	row = clamp(target.row, 0, len(table.rows) - 1)
	cell := clamp(target.cell, 0, table.column_count - 1)
	r := table.rows[row]
	column := utf8.rune_count(r.prefix)
	for width, i in widths {
		column += 1
		editable_start := column + 1
		editable_len := width if r.is_delimiter else utf8.rune_count(table_cell(r, i))
		if i == cell {
			return row, editable_start + min(target.offset, editable_len)
		}
		column = editable_start + width + 1
	}
	return row, utf8.rune_count(r.prefix)
}

@(private)
table_edit :: proc(table: Table, target: Table_Target, allocator := context.allocator) -> Table_Edit {
	widths := table_widths(table, allocator)
	row, col := table_target_col(table, widths, target)
	return {text = table_render(table, widths, allocator), cursor_row = row, cursor_col = col}
}

// Re-aligns the table, keeping the cursor in its cell.
table_format :: proc(
	lines: []string,
	row, col: int,
	allocator := context.allocator,
) -> (
	edit: Table_Edit,
	ok: bool,
) {
	table := table_detect(lines, allocator) or_return
	target := table_cursor_target(table, row, lines[row], col) or_return
	return table_edit(table, target, allocator), true
}

// Space typed inside a body cell: formatting now would trim it away before the next word.
table_defer_format :: proc(lines: []string, row, col: int, text: string) -> bool {
	if len(text) == 0 || strings.trim_left(text, " ") != "" {
		return false
	}
	table, ok := table_detect(lines, context.temp_allocator)
	if !ok {
		return false
	}
	target, found := table_cursor_target(table, row, lines[row], col)
	return found && !table.rows[target.row].is_delimiter
}

// Enter: a new empty row below the cursor row (below the delimiter from the header).
table_insert_row :: proc(
	lines: []string,
	row, col: int,
	allocator := context.allocator,
) -> (
	edit: Table_Edit,
	ok: bool,
) {
	table := table_detect(lines, allocator) or_return
	current := table_cursor_target(table, row, lines[row], col) or_return
	after := max(current.row, 1)
	new_row := Table_Row {
		prefix = table.rows[after].prefix,
		cells  = make([dynamic]string, table.column_count, allocator),
	}
	inject_at(&table.rows, after + 1, new_row)
	return table_edit(table, {after + 1, 0, 0}, allocator), true
}

// Insert-mode Tab: next cell, or a new column past the last one.
table_insert_tab :: proc(
	lines: []string,
	row, col: int,
	allocator := context.allocator,
) -> (
	edit: Table_Edit,
	ok: bool,
) {
	table := table_detect(lines, allocator) or_return
	current := table_cursor_target(table, row, lines[row], col) or_return
	if current.cell + 1 < table.column_count {
		return table_edit(table, {current.row, current.cell + 1, 0}, allocator), true
	}
	table.column_count += 1
	for &r in table.rows {
		resize(&r.cells, table.column_count)
		if r.is_delimiter {
			resize(&r.aligns, table.column_count)
		}
	}
	return table_edit(table, {current.row, table.column_count - 1, 0}, allocator), true
}

// Normal-mode Tab: next body cell, wrapping to the first.
table_normal_tab :: proc(
	lines: []string,
	row, col: int,
	allocator := context.allocator,
) -> (
	edit: Table_Edit,
	ok: bool,
) {
	table := table_detect(lines, allocator) or_return
	current := table_cursor_target(table, row, lines[row], col) or_return
	targets := make([dynamic]Table_Target, context.temp_allocator)
	for r, ri in table.rows {
		if !r.is_delimiter {
			for c in 0 ..< table.column_count {
				append(&targets, Table_Target{ri, c, 0})
			}
		}
	}
	next := targets[0]
	for t, i in targets {
		if t.row == current.row && t.cell == current.cell {
			next = targets[(i + 1) % len(targets)]
			break
		}
		if t.row > current.row || (t.row == current.row && t.cell > current.cell) {
			next = t
			break
		}
	}
	return table_edit(table, next, allocator), true
}
