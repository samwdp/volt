package pty

import "core:testing"

// Sequences full-screen programs (vim, less, htop, reedline) rely on.

@(private = "file")
feed_s :: proc(g: ^Grid, s: string) {
	feed(g, transmute([]u8)s)
}

@(test)
grid_scroll_region_keeps_outside_rows :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 10, 4)
	defer destroy_grid(&g)
	feed_s(&g, "top\r\nr1\r\nr2\r\nbot")
	// Region rows 2..3 (1-based): a newline at its bottom scrolls only rows 1..2.
	feed_s(&g, "\x1b[2;3r\x1b[3;1H\nnew")
	testing.expect_value(t, line_plain(&g, 0), "top")
	testing.expect_value(t, line_plain(&g, 1), "r2")
	testing.expect_value(t, line_plain(&g, 2), "new")
	testing.expect_value(t, line_plain(&g, 3), "bot")
	testing.expect_value(t, len(g.scrollback), 0)
}

@(test)
grid_insert_delete_chars_and_lines :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 10, 3)
	defer destroy_grid(&g)
	feed_s(&g, "abcdef\x1b[1;3H\x1b[2@XY")
	testing.expect_value(t, line_plain(&g, 0), "abXYcdef")
	feed_s(&g, "\x1b[1;1H\x1b[3P")
	testing.expect_value(t, line_plain(&g, 0), "Ycdef")
	feed_s(&g, "\x1b[1;1H\x1b[2X")
	testing.expect_value(t, line_plain(&g, 0), "  def")
	feed_s(&g, "\x1b[2;1Hsecond\x1b[1;1H\x1b[L")
	testing.expect_value(t, line_plain(&g, 0), "")
	testing.expect_value(t, line_plain(&g, 1), "  def")
	testing.expect_value(t, line_plain(&g, 2), "second")
	feed_s(&g, "\x1b[M")
	testing.expect_value(t, line_plain(&g, 0), "  def")
}

@(test)
grid_alternate_screen_restores_primary :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 10, 3)
	defer destroy_grid(&g)
	feed_s(&g, "shell$")
	feed_s(&g, "\x1b[?1049h\x1b[Hvim UI")
	testing.expect_value(t, line_plain(&g, 0), "vim UI")
	feed_s(&g, "\x1b[?1049l")
	testing.expect_value(t, line_plain(&g, 0), "shell$")
	c := cursor(&g)
	testing.expect_value(t, c.col, 6)
}

@(test)
grid_answers_cursor_position_and_device_attributes :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 10, 3)
	defer destroy_grid(&g)
	feed_s(&g, "ab\x1b[6n\x1b[c")
	testing.expect_value(t, take_reply(&g, context.temp_allocator), "\x1b[1;3R\x1b[?62;22c")
	testing.expect_value(t, take_reply(&g, context.temp_allocator), "")
}

@(test)
grid_modes_and_colours :: proc(t: ^testing.T) {
	g: Grid
	init_grid(&g, 10, 2)
	defer destroy_grid(&g)
	feed_s(&g, "\x1b[?1h\x1b[?2004h")
	testing.expect(t, g.app_cursor && g.bracketed_paste, "DECCKM and bracketed paste on")
	feed_s(&g, "\x1b[38;5;196mA\x1b[38;2;1;2;3mB")
	testing.expect_value(t, cell_at(&g, 0, 0).fg, Color(196))
	testing.expect_value(t, cell_at(&g, 0, 1).fg, rgb_color(1, 2, 3))
	// ESC ( B (charset) prints nothing.
	feed_s(&g, "\x1b(BC")
	testing.expect_value(t, line_plain(&g, 0), "ABC")
}
