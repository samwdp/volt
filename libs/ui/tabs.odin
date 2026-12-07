package ui

TAB_PAD_X :: f32(16)
TAB_GAP :: f32(4)

tab_width :: proc(c: ^Ctx, label: string) -> f32 {
	return text_width(c, label) + TAB_PAD_X
}

tabs_width :: proc(c: ^Ctx, labels: []string) -> f32 {
	w: f32
	for label, i in labels {
		w += tab_width(c, label) + (TAB_GAP if i > 0 else 0)
	}
	return w
}

// Pill tabs on one row; the `active` one gets the selection pill and full foreground.
tabs :: proc(c: ^Ctx, x, y: f32, labels: []string, active: int, p: Palette) {
	tx := x
	for label, i in labels {
		w := tab_width(c, label)
		if i == active {
			fill_rounded(c, {tx - 4, y - 2, w, c.style.line_h + 4}, 5, p.selection)
		}
		text(c, tx, y, label, p.foreground if i == active else p.muted)
		tx += w + TAB_GAP
	}
}
