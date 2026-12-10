package editor

import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:markdown"
import "libs:model"

// Markdown table editing on the focused Buffer (Rust `markdown_table.rs` call sites): typing,
// Backspace and Delete re-align the table, Enter adds a row, Tab moves between cells.

Markdown_Table_Op :: enum u8 {
	Format,
	Insert_Row,
	Insert_Tab,
	Normal_Tab,
}

@(private)
Markdown_Table_Block :: struct {
	start: int, // first buffer line
	row:   int, // cursor row within `lines`
	col:   int, // cursor rune column
	lines: []string,
}

// The run of `|…|` lines around the cursor of a Markdown Buffer, when Pretty is on.
@(private)
markdown_table_block :: proc(e: ^Editor, b: ^buffer.Buffer) -> (block: Markdown_Table_Block, ok: bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || &focused.text != b || focused.language != "markdown" || (focused.kind != .File && focused.kind != .Scratch) {
		return {}, false
	}
	if !markdown_pretty_enabled(e) || multicursor_active(e) {
		return {}, false
	}
	count := buffer.line_count(b)
	if count < 2 {
		return {}, false
	}
	cursor_line, cursor_byte := buffer.line_col(b, b.cursor)
	cursor_text := markdown_table_line(b, cursor_line)
	if !markdown.table_is_line(cursor_text) {
		return {}, false
	}
	start, end := cursor_line, cursor_line
	for start > 0 && markdown.table_is_line(markdown_table_line(b, start - 1)) {
		start -= 1
	}
	for end + 1 < count && markdown.table_is_line(markdown_table_line(b, end + 1)) {
		end += 1
	}
	lines := make([]string, end - start + 1, context.temp_allocator)
	for &line, i in lines {
		line = markdown_table_line(b, start + i)
	}
	cursor_byte = min(cursor_byte, len(cursor_text))
	return {start = start, row = cursor_line - start, col = utf8.rune_count(cursor_text[:cursor_byte]), lines = lines}, true
}

@(private)
markdown_table_line :: proc(b: ^buffer.Buffer, line: int) -> string {
	start := buffer.offset_of_line(b, line)
	text, _ := buffer.text_slice(b, start, buffer.line_end(b, start), context.temp_allocator)
	return text
}

// Runs `op` on the table under the cursor. False when the cursor is not in a table.
markdown_table_apply :: proc(e: ^Editor, b: ^buffer.Buffer, op: Markdown_Table_Op) -> bool {
	block := markdown_table_block(e, b) or_return
	edit: markdown.Table_Edit
	ok: bool
	switch op {
	case .Format:
		edit, ok = markdown.table_format(block.lines, block.row, block.col, context.temp_allocator)
	case .Insert_Row:
		edit, ok = markdown.table_insert_row(block.lines, block.row, block.col, context.temp_allocator)
	case .Insert_Tab:
		edit, ok = markdown.table_insert_tab(block.lines, block.row, block.col, context.temp_allocator)
	case .Normal_Tab:
		edit, ok = markdown.table_normal_tab(block.lines, block.row, block.col, context.temp_allocator)
	}
	if !ok {
		return false
	}
	start := buffer.offset_of_line(b, block.start)
	last := buffer.offset_of_line(b, block.start + len(block.lines) - 1)
	end := buffer.line_end(b, last)
	if original := strings.join(block.lines, "\n", context.temp_allocator); original != edit.text {
		grouped := b.grouping
		if !grouped {
			buffer.begin_group(b)
		}
		buffer.delete_range(b, start, end)
		buffer.insert(b, start, edit.text)
		if !grouped {
			buffer.end_group(b)
		}
	}
	line_start := buffer.offset_of_line(b, block.start + edit.cursor_row)
	line := markdown_table_line(b, block.start + edit.cursor_row)
	buffer.set_cursor(b, line_start + markdown_table_rune_byte(line, edit.cursor_col))
	return true
}

// Typed text in Insert mode: re-align unless a space is being typed inside a body cell.
markdown_table_after_text :: proc(e: ^Editor, b: ^buffer.Buffer, text: string) {
	block, ok := markdown_table_block(e, b)
	if !ok || markdown.table_defer_format(block.lines, block.row, block.col, text) {
		return
	}
	markdown_table_apply(e, b, .Format)
}

@(private)
markdown_table_rune_byte :: proc(line: string, col: int) -> int {
	n := 0
	for _, i in line {
		if n == col {
			return i
		}
		n += 1
	}
	return len(line)
}
