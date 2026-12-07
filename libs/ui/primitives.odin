package ui

import "core:unicode/utf8"
import "libs:shell"

ACCENT_BAR_W :: f32(5)
SELECTION_RADIUS_MAX :: 8

fill :: proc(c: ^Ctx, r: Rect, color: Color) {
	shell.fill_rect(c.shell, r.x, r.y, r.w, r.h, color)
}

fill_rounded :: proc(c: ^Ctx, r: Rect, radius: int, color: Color) {
	shell.fill_rounded_rect(c.shell, r.x, r.y, r.w, r.h, radius, color)
}

hline :: proc(c: ^Ctx, x, y, w: f32, color: Color) {
	shell.fill_rect(c.shell, x, y, w, 1, color)
}

vline :: proc(c: ^Ctx, x, y, h: f32, color: Color) {
	shell.fill_rect(c.shell, x, y, 1, h, color)
}

// Dims everything behind a modal.
scrim :: proc(c: ^Ctx) {
	w, h := shell.output_size(c.shell)
	shell.fill_rect(c.shell, 0, 0, w, h, c.style.scrim)
}

// Exactly one text row tall: extending past `y` or `y + line_h` paints over neighbouring rows'
// ascenders and descenders, because rows are drawn top-down.
row_band :: proc(c: ^Ctx, x, y, w: f32, color: Color) {
	shell.fill_rect(c.shell, x, y, w, c.style.line_h, color)
}

// Bordered rounded panel. A non-zero `p.accent` with `accent_bar` adds the left accent stripe.
panel :: proc(c: ^Ctx, r: Rect, p: Palette, focused := false, accent_bar := false) {
	radius := c.style.radius
	border := p.focus_border if focused && p.focus_border.a != 0 else p.border
	fill_rounded(c, {r.x - 1, r.y - 1, r.w + 2, r.h + 2}, radius, border)
	fill_rounded(c, r, radius, p.background)
	if accent_bar && p.accent.a != 0 {
		accent_stripe(c, r, radius, p.accent)
	}
}

accent_stripe :: proc(c: ^Ctx, r: Rect, radius: int, color: Color) {
	fill_rounded(c, {r.x, r.y, ACCENT_BAR_W, r.h}, radius, color)
	shell.fill_rect(c.shell, r.x + ACCENT_BAR_W - 1, r.y, 2, r.h, color)
}

// Selected list row: rounded band plus accent bar on the left edge.
selection_pill :: proc(c: ^Ctx, x, y, w: f32, p: Palette) {
	radius := min(c.style.radius, SELECTION_RADIUS_MAX)
	fill_rounded(c, {x, y, w, c.style.line_h}, radius, p.selection)
	shell.fill_rect(c.shell, x, y, ACCENT_BAR_W, c.style.line_h, p.accent)
}

text :: proc(c: ^Ctx, x, y: f32, s: string, color: Color) {
	shell.draw_text(c.shell, x, y, s, color)
}

// Draws `s` ending at `right`; returns its left edge.
text_right :: proc(c: ^Ctx, right, y: f32, s: string, color: Color) -> f32 {
	x := right - text_width(c, s)
	shell.draw_text(c.shell, x, y, s, color)
	return x
}

text_width :: proc(c: ^Ctx, s: string) -> f32 {
	return f32(utf8.rune_count_in_string(s)) * c.style.cell_w
}

// Whole columns of `w` pixels.
cols_in :: proc(c: ^Ctx, w: f32) -> int {
	return max(int(w / max(c.style.cell_w, 1)), 0)
}

// One icon cell, sized and centred on the cell grid.
glyph :: proc(c: ^Ctx, x, y: f32, r: rune, color: Color) {
	shell.draw_cell_glyph(c.shell, x, y, r, color)
}

// `fraction` in 0..1 fills from the left.
progress_bar :: proc(c: ^Ctx, r: Rect, fraction: f32, track, fill_color: Color) {
	radius := int(r.h / 2)
	fill_rounded(c, r, radius, track)
	w := r.w * clamp(fraction, 0, 1)
	if w > 0 {
		fill_rounded(c, {r.x, r.y, max(w, 1), r.h}, radius, fill_color)
	}
}
