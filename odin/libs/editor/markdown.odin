package editor

import "core:unicode/utf8"
import "libs:buffer"
import "libs:markdown"
import "libs:model"
import "libs:syntax"
import "user:sdk"

// Markdown Pretty: conceal markers / swap NFM glyphs. Style (icon map) comes from the
// User Library script layer; this file is engine glue around `libs:markdown`.

markdown_pretty_enabled :: proc(e: ^Editor) -> bool {
	return !e.markdown_pretty_off
}

markdown_pretty_toggle :: proc(e: ^Editor) {
	e.markdown_pretty_off = !e.markdown_pretty_off
}

// Replaces the editor's owned Pretty style from a User Library export.
set_markdown_pretty_config :: proc(e: ^Editor, src: sdk.Markdown_Pretty_Config) {
	markdown.destroy_config(&e.markdown_pretty_cfg)
	e.markdown_pretty_cfg = markdown.config_from_sdk(src, e.model.allocator)
}

// One-shot Pretty plan for a buffer paint pass. Destroy with `markdown_pretty_paint_end`.
Markdown_Pretty_Paint :: struct {
	active:      bool,
	plan:        markdown.Plan,
	cursor_line: int,
	visual_lo:   int,
	visual_hi:   int,
}

markdown_pretty_paint_begin :: proc(
	e: ^Editor,
	b: ^model.Buffer,
	allocator := context.allocator,
) -> Markdown_Pretty_Paint {
	out: Markdown_Pretty_Paint
	out.cursor_line = -1
	out.visual_lo = -1
	out.visual_hi = -1
	if e.markdown_pretty_off || b == nil || b.language != "markdown" {
		return out
	}
	cfg := e.markdown_pretty_cfg
	if !cfg.enabled {
		return out
	}
	text := buffer.contents(&b.text, context.temp_allocator)
	out.plan = markdown.plan_text(text, cfg, allocator, b.path)
	out.active = out.plan.enabled
	if focused := model.focused_buffer(&e.model); focused != nil && focused.id == b.id {
		out.cursor_line, _ = buffer.line_col(&b.text, b.text.cursor)
		if e.vim.mode == .Visual {
			lo := min(e.vim.anchor, b.text.cursor)
			hi := max(e.vim.anchor, b.text.cursor)
			out.visual_lo, _ = buffer.line_col(&b.text, lo)
			out.visual_hi, _ = buffer.line_col(&b.text, hi)
		}
	}
	return out
}

markdown_pretty_paint_end :: proc(paint: ^Markdown_Pretty_Paint) {
	if paint.active {
		markdown.destroy_plan(&paint.plan)
	}
	paint^ = {}
}

// Display text for one line. Caller owns the string when `transformed` is true.
markdown_pretty_paint_line :: proc(
	paint: Markdown_Pretty_Paint,
	line_index: int,
	source: string,
	allocator := context.allocator,
) -> (display: string, transformed: bool) {
	if !paint.active {
		return source, false
	}
	anti := markdown.line_is_anti_concealed(paint.cursor_line, paint.visual_lo, paint.visual_hi, line_index)
	out := markdown.display_line(paint.plan, line_index, source, anti, allocator)
	return out, out != source
}

// Pretty display plus theme spans remapped from the source line (Rust paint parity).
// Spans are relative to `display` (line_start 0 for `draw_spans_line`). Icons inherit the
// marker column's theme token.
markdown_pretty_paint_line_colored :: proc(
	paint: Markdown_Pretty_Paint,
	b: ^model.Buffer,
	line_index: int,
	source: string,
	line_start: int,
	allocator := context.allocator,
) -> (display: string, spans: []model.Highlight_Span, transformed: bool) {
	if !paint.active || b == nil {
		return source, nil, false
	}
	anti := markdown.line_is_anti_concealed(paint.cursor_line, paint.visual_lo, paint.visual_hi, line_index)
	chunks: [dynamic]markdown.Display_Chunk
	chunks.allocator = context.temp_allocator
	painted := markdown.display_line_chunks(paint.plan, line_index, source, anti, &chunks, allocator)
	transformed = painted != source
	if !transformed || !b.highlight_active || len(chunks) == 0 {
		return painted, nil, transformed
	}
	out := make([dynamic]model.Highlight_Span, allocator)
	col_offsets := rune_byte_offsets(source, context.temp_allocator)
	for chunk in chunks {
		if chunk.end <= chunk.start {
			continue
		}
		src_byte := line_start
		if chunk.source_col >= 0 && chunk.source_col < len(col_offsets) {
			src_byte = line_start + col_offsets[chunk.source_col]
		} else if chunk.source_col >= len(col_offsets) {
			src_byte = line_start + len(source)
		}
		token, ok := syntax.token_at(b.highlights[:], src_byte)
		if !ok {
			continue
		}
		if n := len(out); n > 0 && out[n - 1].token == token && out[n - 1].end == chunk.start {
			out[n - 1].end = chunk.end
			continue
		}
		append(&out, model.Highlight_Span{start = chunk.start, end = chunk.end, token = token})
	}
	return painted, out[:], transformed
}

@(private)
rune_byte_offsets :: proc(text: string, allocator := context.allocator) -> []int {
	out := make([dynamic]int, allocator)
	i := 0
	for i < len(text) {
		append(&out, i)
		_, size := utf8.decode_rune_in_string(text[i:])
		i += size
	}
	return out[:]
}

// Image plan for a pretty line when Pretty is active and the line is not anti-concealed.
markdown_pretty_line_image :: proc(
	paint: Markdown_Pretty_Paint,
	line_index: int,
) -> (image: markdown.Image, ok: bool) {
	if !paint.active {
		return {}, false
	}
	if markdown.line_is_anti_concealed(paint.cursor_line, paint.visual_lo, paint.visual_hi, line_index) {
		return {}, false
	}
	lp, found := paint.plan.lines[line_index]
	if !found || lp.image.kind == .None {
		return {}, false
	}
	return lp.image, true
}

markdown_pretty_image_max_rows :: proc(e: ^Editor) -> int {
	rows := e.markdown_pretty_cfg.image_max_rows
	return rows if rows > 0 else 24
}

markdown_pretty_image_max_bytes :: proc(e: ^Editor) -> int {
	n := e.markdown_pretty_cfg.image_max_bytes
	return n if n > 0 else 10_000_000
}

// Visual rows for an inline image (Rust `markdown_inline_image_rows`).
markdown_pretty_image_rows :: proc(
	image_w, image_h: int,
	pane_width_px: int,
	line_height: int,
	max_rows: int,
) -> int {
	lh := max(line_height, 1)
	pw := max(pane_width_px, 1)
	scaled_h := image_h
	if image_w > 0 {
		scaled_h = int((i64(image_h) * i64(pw)) / i64(image_w))
	}
	rows := max((scaled_h + lh - 1) / lh, 1)
	cap_rows := max(max_rows, 1)
	return min(rows, cap_rows)
}
