package ui

import "libs:shell"

SCROLLBAR_THUMB_W :: f32(4)
SCROLLBAR_INSET :: f32(8)
SCROLLBAR_MIN_THUMB_H :: f32(12)
SCROLLBAR_TICK_H :: f32(2)

// Overview mark on the track; `line` is placed proportionally to `total`.
Scroll_Tick :: struct {
	line:  int,
	color: Color,
}

// Thin rounded thumb sized to the visible share; ticks draw first so the thumb sits on top.
// Nothing draws when everything fits.
scrollbar :: proc(c: ^Ctx, x, track_y, track_h: f32, total, page, scroll: int, thumb: Color, ticks: []Scroll_Tick = nil) {
	max_scroll := total - page
	if max_scroll <= 0 || track_h <= 0 {
		return
	}
	for t in ticks {
		y := track_y + f32(t.line) / f32(max(total, 1)) * track_h
		shell.fill_rect(c.shell, x - 1, y, SCROLLBAR_THUMB_W + 2, SCROLLBAR_TICK_H, t.color)
	}
	thumb_h := clamp(track_h * f32(page) / f32(total), SCROLLBAR_MIN_THUMB_H, track_h)
	at := clamp(scroll, 0, max_scroll)
	thumb_y := track_y + (track_h - thumb_h) * f32(at) / f32(max_scroll)
	shell.fill_rounded_rect(c.shell, x, thumb_y, SCROLLBAR_THUMB_W, thumb_h, 2, thumb)
}
