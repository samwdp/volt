package ui

POPUP_GAP :: f32(6)
POPUP_EDGE :: f32(8)

// Puts a `w` x `h` popup beside the anchor cell at (`ax`, `ay`) inside `bounds`: below the cell,
// or above with `prefer_above`, flipping when the preferred side does not fit. `shift_cols`
// moves it left so its text lines up with the anchor.
place_popup :: proc(c: ^Ctx, ax, ay, w, h: f32, bounds: Rect, prefer_above: bool, shift_cols := 0) -> (x, y: f32) {
	top := bounds.y + POPUP_EDGE
	bottom := rect_bottom(bounds)
	below := ay + c.style.line_h + POPUP_GAP
	above := ay - h - POPUP_GAP
	switch {
	case prefer_above && above >= top:
		y = above
	case below + h <= bottom:
		y = below
	case above >= top:
		y = above
	case:
		y = max(bottom - h, top)
	}
	left := bounds.x + POPUP_EDGE
	x = clamp(ax - f32(shift_cols) * c.style.cell_w, left, max(rect_right(bounds) - w - POPUP_EDGE, left))
	return
}
