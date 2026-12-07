package ui

import "core:unicode/utf8"
import "libs:shell"

// Normal/Visual draw a Block over the cell (glyph inverted); Insert draws a Bar and leaves the
// glyph alone. Outline marks secondary multicursor carets in Normal/Visual.
Caret_Shape :: enum {
	Block,
	Bar,
	Outline,
}

// Bar is a quarter cell, at least 2px.
caret_width :: proc(c: ^Ctx, shape: Caret_Shape) -> f32 {
	if shape == .Bar {
		return max(f32(int(c.style.cell_w) / 4), 2)
	}
	return c.style.cell_w
}

// `glyph_text` is repainted in `glyph_color` on a Block; control runes are skipped (SDL tofu).
caret :: proc(c: ^Ctx, x, y: f32, shape: Caret_Shape, color: Color, glyph_text := "", glyph_color := Color{}) {
	w, h := caret_width(c, shape), c.style.line_h
	if shape == .Outline {
		shell.fill_rect(c.shell, x, y, w, 1, color)
		shell.fill_rect(c.shell, x, y + h - 1, w, 1, color)
		shell.fill_rect(c.shell, x, y, 1, h, color)
		shell.fill_rect(c.shell, x + w - 1, y, 1, h, color)
		return
	}
	shell.fill_rounded_rect(c.shell, x, y, w, h, c.style.caret_radius, color)
	if shape == .Block && len(glyph_text) > 0 {
		r, _ := utf8.decode_rune_in_string(glyph_text)
		if r >= 0x20 && r != 0x7f && r != utf8.RUNE_ERROR {
			shell.draw_text(c.shell, x, y, glyph_text, glyph_color)
		}
	}
}
