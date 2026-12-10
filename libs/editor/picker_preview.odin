package editor

import "core:fmt"
import "core:os"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:model"
import "libs:syntax"

// Rust `REPOSITORY_FILE_PREVIEW_MAX_LINES` — file/buffer body lines in the preview pane.
PICKER_PREVIEW_MAX_LINES :: 256
// Match-context radius for Search / Diagnostics / Buffer_Search (half of tall-pane budget).
PICKER_PREVIEW_CONTEXT_RADIUS :: 24

picker_source_shows_preview :: proc(source: Picker_Source) -> bool {
	#partial switch source {
	// Rust overlay `.with_preview()`: buffers, files, undo, search, diagnostics, LSP
	// locations (Odin uses Quickfix for defs/refs/impls), ACP permission.
	case .Buffers, .Close_Buffers, .Files, .Undo_Tree, .Search, .Diagnostics, .Quickfix,
	     .Buffer_Search, .Acp_Permission, .Acp_File, .Lsp_Symbols:
		return true
	}
	return false
}

@(private)
clear_picker_preview :: proc(e: ^Editor) {
	delete(e.picker.preview_text, e.model.allocator)
	e.picker.preview_text = ""
	e.picker.preview_body_start = 0
	e.picker.preview_language = ""
	e.picker.preview_selected = -1
	e.picker.preview_spans_ready = false
	delete(e.picker.preview_spans)
	e.picker.preview_spans = {}
}

// Rebuilds the selected row's preview text + treesitter spans when the selection moves.
refresh_picker_preview :: proc(e: ^Editor) {
	if !e.picker.open || !e.picker.show_preview {
		clear_picker_preview(e)
		return
	}
	selected := e.picker.selected
	if selected == e.picker.preview_selected && len(e.picker.preview_text) > 0 {
		return
	}
	clear_picker_preview(e)
	e.picker.preview_selected = selected
	row, ok := picker_selected_row(e)
	if !ok || row.divider {
		return
	}
	text, language, body_start := build_picker_preview(e, row)
	if len(text) == 0 {
		return
	}
	e.picker.preview_text = text
	e.picker.preview_language = language
	e.picker.preview_body_start = body_start
	highlight_picker_preview(e)
}

picker_preview_text :: proc(e: ^Editor) -> string {
	return e.picker.preview_text
}

picker_preview_spans :: proc(e: ^Editor) -> []model.Highlight_Span {
	if !e.picker.preview_spans_ready {
		return nil
	}
	return e.picker.preview_spans[:]
}

picker_preview_body_start :: proc(e: ^Editor) -> int {
	return e.picker.preview_body_start
}

picker_shows_preview :: proc(e: ^Editor) -> bool {
	return e.picker.open && e.picker.show_preview
}

@(private)
highlight_picker_preview :: proc(e: ^Editor) {
	e.picker.preview_spans_ready = false
	delete(e.picker.preview_spans)
	e.picker.preview_spans = {}
	text := e.picker.preview_text
	if len(text) == 0 {
		return
	}
	body := text[e.picker.preview_body_start:] if e.picker.preview_body_start <= len(text) else text
	if len(body) == 0 {
		return
	}
	language := e.picker.preview_language
	if len(language) == 0 {
		// Path header is line 0; use it for language_for_path when absolute.
		header_end := strings.index_byte(text, '\n')
		path := text if header_end < 0 else text[:header_end]
		if lang, ok := syntax.language_for_path(&e.syntax, path); ok {
			language = lang
		}
	}
	if len(language) == 0 {
		return
	}
	spans: [dynamic]model.Highlight_Span
	spans.allocator = e.model.allocator
	if !syntax.highlight(&e.syntax, language, body, &spans) {
		delete(spans)
		return
	}
	// Shift spans so absolute offsets match the full preview string (header + body).
	shift := e.picker.preview_body_start
	if shift > 0 {
		for &span in spans {
			span.start += shift
			span.end += shift
		}
	}
	e.picker.preview_spans = spans
	e.picker.preview_spans_ready = true
}

@(private)
build_picker_preview :: proc(e: ^Editor, row: Picker_Row) -> (text, language: string, body_start: int) {
	if len(row.preview) > 0 {
		return strings.clone(row.preview, e.model.allocator), "", 0
	}
	#partial switch e.picker.source {
	case .Buffers, .Close_Buffers:
		return buffer_picker_preview(e, row.buffer)
	case .Files, .Acp_File:
		return file_picker_preview(e, row.path)
	case .Search, .Diagnostics, .Quickfix, .Lsp_Symbols:
		if len(row.path) > 0 && row.line >= 0 {
			return file_context_preview(e, row.path, row.line)
		}
		return file_picker_preview(e, row.path)
	case .Buffer_Search:
		return buffer_context_preview(e, e.picker.target, row.line)
	case .Undo_Tree:
		return undo_tree_preview(e, row), "", 0
	case .Acp_Permission:
		for &session in e.acp_sessions {
			if session.client.process_id != e.acp_permission_session || !session.client.permission.active {
				continue
			}
			title := session.client.permission.title
			if len(title) > 0 {
				return strings.clone(title, e.model.allocator), "", 0
			}
		}
	}
	if len(row.path) > 0 {
		return file_picker_preview(e, row.path)
	}
	return "", "", 0
}

@(private)
buffer_picker_preview :: proc(e: ^Editor, id: model.Buffer_Id) -> (text, language: string, body_start: int) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return "", "", 0
	}
	b := model.find_buffer(workspace, id)
	if b == nil {
		return "", "", 0
	}
	sb := strings.builder_make(e.model.allocator)
	if len(b.path) > 0 {
		strings.write_string(&sb, b.path)
	} else {
		row, col := buffer.line_col(&b.text, b.text.cursor)
		fmt.sbprintf(
			&sb,
			"%s | row %d, col %d",
			buffer_kind_picker_label(b.kind),
			row + 1,
			col + 1,
		)
	}
	strings.write_byte(&sb, '\n')
	body_start = strings.builder_len(sb)
	line_count := buffer.line_count(&b.text)
	for i in 0 ..< min(line_count, PICKER_PREVIEW_MAX_LINES) {
		line := preview_buffer_line(&b.text, i)
		strings.write_string(&sb, strings.trim_right(line, "\r\n"))
		strings.write_byte(&sb, '\n')
	}
	language = b.language
	return strings.to_string(sb), language, body_start
}

@(private)
file_picker_preview :: proc(e: ^Editor, path: string) -> (text, language: string, body_start: int) {
	if len(path) == 0 {
		return "", "", 0
	}
	// Prefer an already-open File Buffer so unsaved edits show.
	if workspace := model.active_workspace(&e.model); workspace != nil {
		for &b in workspace.buffers {
			if b.kind == .File && len(b.path) > 0 && paths_equal(b.path, path) {
				return buffer_picker_preview(e, b.id)
			}
		}
	}
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return strings.clone(path, e.model.allocator), "", 0
	}
	if !is_mostly_utf8(data) {
		return strings.clone(path, e.model.allocator), "", 0
	}
	sb := strings.builder_make(e.model.allocator)
	strings.write_string(&sb, path)
	strings.write_byte(&sb, '\n')
	body_start = strings.builder_len(sb)
	append_preview_lines(&sb, string(data), PICKER_PREVIEW_MAX_LINES)
	if lang, found := syntax.language_for_path(&e.syntax, path); found {
		language = lang
	}
	return strings.to_string(sb), language, body_start
}

@(private)
file_context_preview :: proc(e: ^Editor, path: string, target_line: int) -> (text, language: string, body_start: int) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return strings.clone(path, e.model.allocator), "", 0
	}
	if !is_mostly_utf8(data) {
		return strings.clone(path, e.model.allocator), "", 0
	}
	lines := strings.split_lines(string(data), context.temp_allocator)
	sb := strings.builder_make(e.model.allocator)
	strings.write_string(&sb, path)
	strings.write_byte(&sb, '\n')
	body_start = strings.builder_len(sb)
	start := max(target_line - PICKER_PREVIEW_CONTEXT_RADIUS, 0)
	end := min(target_line + PICKER_PREVIEW_CONTEXT_RADIUS + 1, len(lines))
	for i in start ..< end {
		mark := '>' if i == target_line else ' '
		strings.write_byte(&sb, u8(mark))
		strings.write_byte(&sb, ' ')
		strings.write_string(&sb, fmt_int_pad4(i + 1))
		strings.write_byte(&sb, ' ')
		strings.write_string(&sb, strings.trim_right(lines[i], "\r"))
		strings.write_byte(&sb, '\n')
	}
	// Context markers break path-based treesitter; leave unhighlighted (Rust does the same).
	return strings.to_string(sb), "", body_start
}

@(private)
buffer_context_preview :: proc(e: ^Editor, id: model.Buffer_Id, target_line: int) -> (text, language: string, body_start: int) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return "", "", 0
	}
	b := model.find_buffer(workspace, id)
	if b == nil {
		return "", "", 0
	}
	sb := strings.builder_make(e.model.allocator)
	header := b.path if len(b.path) > 0 else b.name
	strings.write_string(&sb, header)
	strings.write_byte(&sb, '\n')
	body_start = strings.builder_len(sb)
	line_count := buffer.line_count(&b.text)
	start := max(target_line - PICKER_PREVIEW_CONTEXT_RADIUS, 0)
	end := min(target_line + PICKER_PREVIEW_CONTEXT_RADIUS + 1, line_count)
	for i in start ..< end {
		line := preview_buffer_line(&b.text, i)
		mark := '>' if i == target_line else ' '
		strings.write_byte(&sb, u8(mark))
		strings.write_byte(&sb, ' ')
		strings.write_string(&sb, fmt_int_pad4(i + 1))
		strings.write_byte(&sb, ' ')
		strings.write_string(&sb, strings.trim_right(line, "\r\n"))
		strings.write_byte(&sb, '\n')
	}
	return strings.to_string(sb), "", body_start
}

@(private)
undo_tree_preview :: proc(e: ^Editor, row: Picker_Row) -> string {
	if row.undo_steps < 0 {
		return strings.clone("Make an edit to populate the undo tree.", e.model.allocator)
	}
	return strings.clone(row.label, e.model.allocator)
}

@(private)
append_preview_lines :: proc(sb: ^strings.Builder, text: string, max_lines: int) {
	start := 0
	n := 0
	for i in 0 ..= len(text) {
		at_end := i == len(text)
		if !at_end && text[i] != '\n' {
			continue
		}
		line := text[start:i]
		if len(line) > 0 && line[len(line) - 1] == '\r' {
			line = line[:len(line) - 1]
		}
		strings.write_string(sb, line)
		strings.write_byte(sb, '\n')
		n += 1
		start = i + 1
		if n >= max_lines || at_end {
			break
		}
	}
}

@(private)
is_mostly_utf8 :: proc(data: []byte) -> bool {
	if len(data) == 0 {
		return true
	}
	// Reject NULs / high binary density like Rust preview UTF-8 fallback.
	nuls := 0
	for b in data[:min(len(data), 4096)] {
		if b == 0 {
			nuls += 1
		}
	}
	return nuls == 0 && utf8.valid_string(string(data))
}

@(private)
preview_buffer_line :: proc(b: ^buffer.Buffer, line: int) -> string {
	start := buffer.offset_of_line(b, line)
	if start < 0 {
		return ""
	}
	end := buffer.line_end(b, start)
	s, ok := buffer.text_slice(b, start, end, context.temp_allocator)
	if !ok {
		return ""
	}
	return s
}

@(private)
fmt_int_pad4 :: proc(n: int) -> string {
	return fmt.tprintf("%4d", n)
}
