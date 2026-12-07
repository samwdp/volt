package ui

LIST_PAD_X :: f32(8)
LIST_ICON_COLS :: 2

List_Row :: struct {
	// 0 = no icon.
	icon:           rune,
	icon_color:     Color,
	label:          string,
	// Muted, after the label.
	detail:         string,
	// Right-aligned.
	trailing:       string,
	trailing_color: Color,
	divider:        bool,
}

// Rows top-down in `r`, one `line_h` each, until `r` is full. `selected` indexes `rows`
// (-1 = none). `label_cols` caps the label (0 = all the room left); detail gets what remains
// before `trailing`.
list :: proc(c: ^Ctx, r: Rect, rows: []List_Row, selected: int, p: Palette, label_cols := 0) {
	step := c.style.line_h
	cw := c.style.cell_w
	y := r.y
	for row, i in rows {
		if y + step > rect_bottom(r) {
			break
		}
		if row.divider {
			hline(c, r.x + LIST_PAD_X, y + step * 0.5, r.w - 2 * LIST_PAD_X, p.border)
			y += step
			continue
		}
		if i == selected {
			selection_pill(c, r.x, y, r.w, p)
		}
		x := r.x + LIST_PAD_X
		right := rect_right(r) - LIST_PAD_X
		if len(row.trailing) > 0 {
			right = text_right(c, right, y, row.trailing, row.trailing_color) - cw
		}
		if row.icon != 0 {
			glyph(c, x, y, row.icon, row.icon_color)
			x += LIST_ICON_COLS * cw
		}
		cols := cols_in(c, right - x)
		if label_cols > 0 {
			cols = min(cols, label_cols)
		}
		label := clip_cols(row.label, cols)
		text(c, x, y, label, p.foreground)
		if len(row.detail) > 0 {
			x += text_width(c, label) + cw
			if detail_cols := cols_in(c, right - x); detail_cols > 0 {
				text(c, x, y, clip_cols(row.detail, detail_cols), p.muted)
			}
		}
		y += step
	}
}
