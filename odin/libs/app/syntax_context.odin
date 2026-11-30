package app

import "core:strings"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:shell"

// Syntax context drawing (see editor/syntax_context.odin): a sticky header over the Pane's first
// row naming the blocks scrolled out above it, and ghost text after visible closing lines whose
// block header is off screen.

CONTEXT_HEADER_MAX :: 4
CONTEXT_SEPARATOR :: "  >  "

@(private)
draw_syntax_context :: proc(a: ^App, b: ^model.Buffer) {
	if b.kind != .File && b.kind != .Scratch {
		return
	}
	labels := make([dynamic]editor.Context_Label, context.temp_allocator)
	editor.syntax_context(&a.editor, b, b.scroll_line, &labels)
	if len(labels) == 0 {
		return
	}
	step := line_step(a)
	gw := glyph_w(a)
	width, _ := shell.output_size(&a.shell)
	ghost := theme_color_first(a, {"ui.ghost-text", "ui.modeline.muted"}, shell.DEFAULT_FOREGROUND)

	// Ghost text after closing lines (unwrapped Panes: wrapped rows move the line ends).
	if !b.line_wrap {
		page := visible_page_lines(a)
		gutter := gutter_layout(a, b.scroll_line, page, buffer.line_count(&b.text), b.kind)
		for label in labels {
			row := label.end_line - b.scroll_line
			if row < 1 || row >= page {
				continue
			}
			line, _, ok := visible_line_text(&b.text, label.end_line)
			if !ok || !editor.context_closing_line(line) {
				continue
			}
			x := gutter.text_x + f32(byte_col_to_display(line, len(line)) + 2) * gw
			cols := int((width - x) / max(gw, 1))
			if cols > 4 {
				shell.draw_text(&a.shell, x, MARGIN + f32(row) * step, clip_cols(label.text, cols), ghost)
			}
		}
	}

	// Sticky header: the innermost few blocks, outermost first.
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
	shell.draw_text(&a.shell, MARGIN, MARGIN, clip_cols(text, cols), fg)
}
