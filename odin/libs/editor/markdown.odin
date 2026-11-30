package editor

import "libs:buffer"
import "libs:markdown"
import "libs:model"

// Markdown Pretty: conceal markers / swap NFM glyphs. Ordered lists keep their digits
// (Rust user map painted `list_marker_dot` as a bullet — fixed here).

markdown_pretty_enabled :: proc(e: ^Editor) -> bool {
	return !e.markdown_pretty_off
}

markdown_pretty_toggle :: proc(e: ^Editor) {
	e.markdown_pretty_off = !e.markdown_pretty_off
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
	cfg := markdown.default_config(context.temp_allocator)
	defer markdown.destroy_config(&cfg)
	text := buffer.contents(&b.text, context.temp_allocator)
	out.plan = markdown.plan_text(text, cfg, allocator)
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
