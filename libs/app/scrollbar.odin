package app

import "libs:buffer"
import "clients:lsp_client"
import "libs:model"
import "libs:shell"
import "libs:ui"

// Buffer scrollbar (Rust `editor-ui` `paint_scrollbar_thumb`) on the right edge of a pane that can
// scroll. Beyond Rust, the track also carries overview ticks for errors and warnings, so problems
// off screen are visible at a glance without opening the diagnostics list.
@(private)
draw_scrollbar :: proc(a: ^App, b: ^model.Buffer) {
	if b.kind == .Picker || b.kind == .Terminal || b.kind == .Rex || b.kind == .Acp ||
	   (b.kind == .Image && b.image_mode == .Rendered) {
		return
	}
	page := visible_page_lines(a)
	total := buffer.line_count(&b.text)
	if total <= page {
		return
	}
	// Warnings first so errors on the same row win.
	ticks: [dynamic]ui.Scroll_Tick
	ticks.allocator = context.temp_allocator
	diags := frame_diagnostics(a, b)
	for want in ([]lsp_client.Severity{.Warning, .Error}) {
		color := diagnostic_color(a, want)
		for d in diags {
			if d.severity == want {
				append(&ticks, ui.Scroll_Tick{line = d.line, color = color})
			}
		}
	}
	thumb := theme_color_first(a, {"ui.scrollbar", "ui.modeline.muted"}, shell.DEFAULT_FOREGROUND)
	thumb.a = 120
	width, _ := shell.output_size(&a.shell)
	ui.scrollbar(&a.ui, width - ui.SCROLLBAR_INSET, MARGIN, f32(page) * line_step(a), total, page, b.scroll_line, thumb, ticks[:])
}
