package app

import "libs:buffer"
import "clients:lsp_client"
import "libs:model"
import "libs:shell"

// Buffer scrollbar (Rust `editor-ui` `paint_scrollbar_thumb`): a thin rounded thumb on the right
// edge of a pane that can scroll, sized to the visible share of the file. Beyond Rust, the track
// also carries overview ticks for errors and warnings, so problems off screen are visible at a
// glance without opening the diagnostics list.
SCROLLBAR_THUMB_W :: f32(4)
SCROLLBAR_INSET :: f32(8)
SCROLLBAR_MIN_THUMB_H :: f32(12)
SCROLLBAR_TICK_H :: f32(2)

@(private)
draw_scrollbar :: proc(a: ^App, b: ^model.Buffer) {
	if b.kind == .Picker || b.kind == .Terminal || b.kind == .Acp ||
	   (b.kind == .Image && b.image_mode == .Rendered) {
		return
	}
	page := visible_page_lines(a)
	total := buffer.line_count(&b.text)
	max_scroll := total - page
	if max_scroll <= 0 {
		return
	}
	width, _ := shell.output_size(&a.shell)
	track_y := f32(MARGIN)
	track_h := f32(page) * line_step(a)
	if track_h <= 0 {
		return
	}
	x := width - SCROLLBAR_INSET

	// Overview ticks under the thumb: warnings first so errors on the same row win.
	diags := frame_diagnostics(a, b)
	for pass in 0 ..< 2 {
		want := lsp_client.Severity.Warning if pass == 0 else lsp_client.Severity.Error
		color := diagnostic_color(a, want)
		for d in diags {
			if d.severity != want {
				continue
			}
			y := track_y + f32(d.line) / f32(max(total, 1)) * track_h
			shell.fill_rect(&a.shell, x - 1, y, SCROLLBAR_THUMB_W + 2, SCROLLBAR_TICK_H, color)
		}
	}

	thumb_h := clamp(track_h * f32(page) / f32(total), SCROLLBAR_MIN_THUMB_H, track_h)
	scroll := clamp(b.scroll_line, 0, max_scroll)
	thumb_y := track_y + (track_h - thumb_h) * f32(scroll) / f32(max_scroll)
	color := theme_color_first(a, {"ui.scrollbar", "ui.modeline.muted"}, shell.DEFAULT_FOREGROUND)
	color.a = 120
	shell.fill_rounded_rect(&a.shell, x, thumb_y, SCROLLBAR_THUMB_W, thumb_h, 2, color)
}
