package ui

TOAST_PAD_X :: f32(14)
TOAST_PAD_Y :: f32(8)
TOAST_PROGRESS_H :: f32(10)

Toast :: struct {
	title:         string,
	// Right of the title, in `accent`.
	status:        string,
	// First line in foreground, the rest muted.
	body:          []string,
	// 0..1; < 0 = no progress bar.
	progress:      f32,
	accent:        Color,
	progress_fill: Color,
}

toast_height :: proc(c: ^Ctx, t: Toast) -> f32 {
	h := f32(1 + len(t.body)) * c.style.line_h + 20
	if t.progress >= 0 {
		h += TOAST_PROGRESS_H
	}
	return h
}

toast :: proc(c: ^Ctx, r: Rect, t: Toast, p: Palette) {
	panel(c, r, p)
	accent_stripe(c, r, c.style.radius, t.accent)
	cols := cols_in(c, r.w - 2 * TOAST_PAD_X)
	y := r.y + TOAST_PAD_Y
	text(c, r.x + TOAST_PAD_X, y, clip_cols(t.title, max(cols - 8, 8)), p.title)
	if len(t.status) > 0 {
		text_right(c, rect_right(r) - 12, y, t.status, t.accent)
	}
	for line, i in t.body {
		y += c.style.line_h
		text(c, r.x + TOAST_PAD_X, y, clip_cols(line, max(cols, 8)), p.foreground if i == 0 else p.muted)
	}
	if t.progress >= 0 {
		bar := Rect{r.x + TOAST_PAD_X, rect_bottom(r) - TOAST_PROGRESS_H, r.w - 2 * TOAST_PAD_X, 4}
		progress_bar(c, bar, t.progress, p.track, t.progress_fill)
	}
}
