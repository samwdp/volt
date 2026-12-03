package pty

import "core:testing"

@(test)
grid_cr_rewrites_line :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 20, 4)
	defer destroy_grid(&g)
	feed(&g, transmute([]u8)string("abc\rX"))
	testing.expect_value(t, line_plain(&g, 0), "Xbc")
}

@(test)
grid_ed2_clears_screen :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 10, 3)
	defer destroy_grid(&g)
	feed(&g, transmute([]u8)string("hello"))
	feed(&g, transmute([]u8)string("\x1b[2J\x1b[H"))
	testing.expect_value(t, line_plain(&g, 0), "")
	c := cursor(&g)
	testing.expect_value(t, c.row, 0)
	testing.expect_value(t, c.col, 0)
}

// Cleared / never-written cells must be theme-default, not ANSI black (palette 0).
@(test)
grid_empty_cells_use_default_colors :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 8, 2)
	defer destroy_grid(&g)
	cell := cell_at(&g, 0, 0)
	testing.expect_value(t, cell.fg, COLOR_DEFAULT)
	testing.expect_value(t, cell.bg, COLOR_DEFAULT)
	feed(&g, transmute([]u8)string("hi\x1b[2J\x1b[H"))
	cleared := cell_at(&g, 0, 0)
	testing.expect_value(t, cleared.fg, COLOR_DEFAULT)
	testing.expect_value(t, cleared.bg, COLOR_DEFAULT)
	// Legacy zeroed storage still normalizes on read.
	g.cells[1] = {}
	legacy := cell_at(&g, 0, 1)
	testing.expect_value(t, legacy.bg, COLOR_DEFAULT)
	testing.expect_value(t, legacy.ch, ' ')
}

@(test)
grid_sgr_sets_fg :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 10, 2)
	defer destroy_grid(&g)
	feed(&g, transmute([]u8)string("\x1b[31mR\x1b[0m"))
	cell := cell_at(&g, 0, 0)
	testing.expect_value(t, cell.ch, 'R')
	testing.expect_value(t, cell.fg, Color(1))
}

@(test)
grid_wraps_at_margin :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 4, 3)
	defer destroy_grid(&g)
	feed(&g, transmute([]u8)string("abcdef"))
	testing.expect_value(t, line_plain(&g, 0), "abcd")
	testing.expect_value(t, line_plain(&g, 1), "ef")
}

@(test)
grid_utf8_one_cell :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 8, 2)
	defer destroy_grid(&g)
	// "✓" U+2713 = E2 9C 93
	feed(&g, transmute([]u8)string("\xe2\x9c\x93ok"))
	testing.expect_value(t, line_plain(&g, 0), "✓ok")
	testing.expect_value(t, cell_at(&g, 0, 0).ch, '✓')
	testing.expect_value(t, cursor(&g).col, 3)
}

@(test)
grid_utf8_split_across_chunks :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 8, 2)
	defer destroy_grid(&g)
	feed(&g, transmute([]u8)string("\xe2"))
	feed(&g, transmute([]u8)string("\x9c\x93"))
	testing.expect_value(t, cell_at(&g, 0, 0).ch, '✓')
	testing.expect_value(t, cursor(&g).col, 1)
}

@(test)
grid_wide_rune_uses_spacer :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 8, 2)
	defer destroy_grid(&g)
	// U+1F600 😀 is wide (emoji block).
	feed(&g, transmute([]u8)string("\xf0\x9f\x98\x80X"))
	testing.expect(t, .Wide in cell_at(&g, 0, 0).attr, "emoji should be Wide")
	testing.expect(t, .Spacer in cell_at(&g, 0, 1).attr, "next cell should be Spacer")
	testing.expect_value(t, cell_at(&g, 0, 2).ch, 'X')
	testing.expect_value(t, cursor(&g).col, 3)
}

@(test)
grid_normal_scrollback_nav :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 4, 2, 10)
	defer destroy_grid(&g)
	// Fill viewport then scroll a marker into history.
	feed(&g, transmute([]u8)string("AAAA\nBBBB\nCCCC"))
	testing.expect(t, len(g.scrollback) >= 1, "scrollback should hold the scrolled line")
	begin_normal(&g)
	testing.expect_value(t, display_offset(&g), 0)
	moved := normal_motion(&g, .Up, 5, 0)
	testing.expect(t, moved, "vi Up should move into scrollback")
	testing.expect(t, display_offset(&g) > 0, "view should scroll into history")
	// Viewport plain text must follow view_offset (not only the live screen).
	testing.expect_value(t, line_plain(&g, 0), "AAAA")
	end_normal(&g)
	testing.expect_value(t, display_offset(&g), 0)
}
