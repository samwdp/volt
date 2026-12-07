package app

import "core:strings"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:shell"
import "libs:ui"

// Syntax context drawing (see editor/syntax_context.odin): sticky header + cursor-aware ghost text.

CONTEXT_HEADER_MAX :: 4
CONTEXT_SEPARATOR :: "  >  "

@(private)
draw_syntax_context :: proc(a: ^App, b: ^model.Buffer) {
	if b.kind != .File && b.kind != .Scratch {
		return
	}
	page := visible_page_lines(a)
	step := line_step(a)
	gw := glyph_w(a)
	width, _ := shell.output_size(&a.shell)
	ghost := theme_color_first(a, {"ui.ghost-text", "ui.modeline.muted"}, shell.DEFAULT_FOREGROUND)
	gutter := gutter_layout(a, b.scroll_line, page, buffer.line_count(&b.text), b.kind)

	// Ghost text for blocks enclosing this Buffer's cursor (drawn when the closing line is on screen).
	ghosts := make([dynamic]editor.Context_Label, context.temp_allocator)
	editor.syntax_ghost_lines(&a.editor, b, &ghosts)
	if len(ghosts) > 0 {
		if b.line_wrap {
			draw_syntax_ghost_wrapped(a, b, ghosts[:], gutter.text_x, ghost, page, step, gw, width)
		} else {
			for label in ghosts {
				row := label.end_line - b.scroll_line
				if row < 1 || row >= page {
					continue
				}
				line, _, ok := visible_line_text(&b.text, label.end_line)
				if !ok {
					continue
				}
				x := gutter.text_x + f32(byte_col_to_display(line, len(line)) + 1) * gw
				cols := int((width - x) / max(gw, 1))
				if cols > 4 {
					shell.draw_text(&a.shell, x, MARGIN + f32(row) * step, ui.clip_cols(label.text, cols), ghost)
				}
			}
		}
	}

	// Sticky header: cursor ancestors scrolled above the Pane top.
	labels := make([dynamic]editor.Context_Label, context.temp_allocator)
	editor.syntax_context(&a.editor, b, b.scroll_line, &labels)
	if len(labels) == 0 {
		return
	}
	first := max(len(labels) - CONTEXT_HEADER_MAX, 0)
	parts := make([dynamic]string, context.temp_allocator)
	for label in labels[first:] {
		append(&parts, label.text)
	}
	text := strings.join(parts[:], CONTEXT_SEPARATOR, context.temp_allocator)
	bg := theme_color_first(a, {"ui.headerline.background", "ui.current-line"}, shell.DEFAULT_CURRENT_LINE)
	fg := theme_color_first(a, {"ui.headerline", "ui.foreground"}, shell.DEFAULT_FOREGROUND)
	shell.fill_rect(&a.shell, 0, 0, width, MARGIN + step, bg)
	cols := int((width - 2 * MARGIN) / max(gw, 1))
	shell.draw_text(&a.shell, MARGIN, MARGIN, ui.clip_cols(text, cols), fg)
}

// Ghost after the last wrap segment of each closing line (Rust skips non-terminal segments).
@(private)
draw_syntax_ghost_wrapped :: proc(
	a: ^App,
	b: ^model.Buffer,
	ghosts: []editor.Context_Label,
	text_x: f32,
	color: shell.Color,
	page: int,
	step, gw, width: f32,
) {
	if len(ghosts) == 0 {
		return
	}
	by_line := make(map[int]string, context.temp_allocator)
	for label in ghosts {
		by_line[label.end_line] = label.text
	}
	wrap_cols := editor.wrap_columns_for_width(width, gw, text_x)
	segs: [dynamic]editor.Wrap_Segment
	segs.allocator = context.temp_allocator
	visual := 0
	total := buffer.line_count(&b.text)
	for row in b.scroll_line ..< total {
		if visual >= page {
			break
		}
		line, _, ok := visible_line_text(&b.text, row)
		if !ok {
			break
		}
		clear(&segs)
		editor.wrap_line_with_continuation(line, wrap_cols, &segs)
		seg_count := max(len(segs), 1)
		if text, hit := by_line[row]; hit {
			last_visual := visual + seg_count - 1
			if last_visual >= 1 && last_visual < page {
				last_seg_cols := 0
				if len(segs) > 0 {
					last := segs[len(segs) - 1]
					piece := line[last.start_byte:last.end_byte]
					last_seg_cols = byte_col_to_display(piece, len(piece))
				}
				x := text_x + f32(last_seg_cols + 1) * gw
				cols := int((width - x) / max(gw, 1))
				if cols > 4 {
					shell.draw_text(&a.shell, x, MARGIN + f32(last_visual) * step, ui.clip_cols(text, cols), color)
				}
			}
		}
		visual += seg_count
	}
}
