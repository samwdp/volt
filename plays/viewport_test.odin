package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:play"

@(private = "file")
TALL_LINES :: 200

@(private = "file")
tall_text :: proc() -> string {
	b := strings.builder_make()
	// No trailing newline, so the buffer has exactly TALL_LINES lines.
	for i in 0 ..< TALL_LINES {
		if i > 0 {
			strings.write_byte(&b, '\n')
		}
		fmt.sbprintf(&b, "line %d", i)
	}
	return strings.to_string(b)
}

// Opens a 200-line File Buffer with the cursor at (0, 0).
@(private = "file")
open_tall :: proc(t: ^testing.T, p: ^play.Play, name: string) -> (path: string, ok: bool) {
	text := tall_text()
	defer delete(text)
	path, ok = play.write_fixture(name, text)
	testing.expect(t, ok, "tall fixture should be written")
	if !ok {
		return
	}
	p^, ok = play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		delete(path)
		return
	}
	testing.expect(t, play.open_file(p, path), "Play should open the tall file")
	play.keys(p, "gg")
	play.assert_cursor(t, p, 0, 0)
	play.assert_scroll_line(t, p, 0)
	return path, true
}

@(test)
play_viewport_scroll_follows_cursor_past_page :: proc(t: ^testing.T) {
	p: play.Play
	path, ok := open_tall(t, &p, "viewport-follow.txt")
	if !ok {
		return
	}
	defer delete(path)
	defer play.remove_fixture(path)
	defer play.close(&p)

	page := play.page_lines(&p)
	testing.expect(t, page > 4 && page < TALL_LINES, "page should fit inside the tall file")
	so := editor.effective_scrolloff(&p.app.editor)

	// Moving down within the page minus scrolloff does not scroll.
	for _ in 0 ..< page - 1 - so {
		play.keys(&p, "j")
	}
	play.assert_scroll_line(t, &p, 0)

	// One more line crosses the bottom scrolloff margin and scrolls by one.
	play.keys(&p, "j")
	play.assert_scroll_line(t, &p, 1)
	play.assert_cursor_in_viewport(t, &p)

	// Jumping to the end scrolls to show the cursor, at the last page.
	play.keys(&p, "G")
	play.assert_cursor(t, &p, TALL_LINES - 1, 0)
	play.assert_scroll_line(t, &p, TALL_LINES - page)
	play.assert_cursor_in_viewport(t, &p)

	// Going back to the top restores scroll 0.
	play.keys(&p, "gg")
	play.assert_scroll_line(t, &p, 0)
}

@(test)
play_viewport_scrolloff_keeps_margin_when_moving_up :: proc(t: ^testing.T) {
	p: play.Play
	path, ok := open_tall(t, &p, "viewport-up.txt")
	if !ok {
		return
	}
	defer delete(path)
	defer play.remove_fixture(path)
	defer play.close(&p)

	so := editor.effective_scrolloff(&p.app.editor)
	play.keys(&p, "G")
	last_scroll := play.scroll_line(&p)
	// Move up until the cursor reaches the top scrolloff margin; the view must then scroll up.
	for _ in 0 ..< play.page_lines(&p) - 1 - so {
		play.keys(&p, "k")
	}
	play.assert_scroll_line(t, &p, last_scroll)
	play.keys(&p, "k")
	play.assert_scroll_line(t, &p, last_scroll - 1)
}

@(test)
play_viewport_zt_zz_zb_and_screen_motions :: proc(t: ^testing.T) {
	p: play.Play
	path, ok := open_tall(t, &p, "viewport-z.txt")
	if !ok {
		return
	}
	defer delete(path)
	defer play.remove_fixture(path)
	defer play.close(&p)

	page := play.page_lines(&p)
	so := editor.effective_scrolloff(&p.app.editor)

	// Cursor on line 100 (0-based).
	for _ in 0 ..< 100 {
		play.keys(&p, "j")
	}
	play.assert_cursor(t, &p, 100, 0)

	// zt: cursor line at the top, minus scrolloff.
	play.keys(&p, "zt")
	play.assert_scroll_line(t, &p, 100 - so)
	// H / L land on the scrolloff margins.
	play.keys(&p, "H")
	play.assert_cursor(t, &p, 100, 0)
	play.keys(&p, "L")
	play.assert_cursor(t, &p, 100 - so + page - 1 - so, 0)

	// zz centers the cursor line.
	play.keys(&p, "H")
	play.keys(&p, "zz")
	cursor_line, _, _ := editor.cursor(&p.app.editor)
	testing.expect(t, play.scroll_line(&p) == cursor_line - (page - 1) / 2, "zz should center the cursor line")

	// zb puts the cursor line at the bottom, minus scrolloff.
	play.keys(&p, "zb")
	play.assert_scroll_line(t, &p, cursor_line - (page - 1 - so))
	play.assert_cursor_in_viewport(t, &p)

	// M: middle of the visible rows.
	play.keys(&p, "M")
	scroll := play.scroll_line(&p)
	play.assert_cursor(t, &p, scroll + (page - 1) / 2, 0)
}

@(test)
play_viewport_page_scroll_advances_view :: proc(t: ^testing.T) {
	p: play.Play
	path, ok := open_tall(t, &p, "viewport-page.txt")
	if !ok {
		return
	}
	defer delete(path)
	defer play.remove_fixture(path)
	defer play.close(&p)

	page := play.page_lines(&p)
	play.chord(&p, "ctrl+f")
	play.assert_cursor(t, &p, page, 0)
	testing.expect(t, play.scroll_line(&p) > 0, "ctrl+f should advance the viewport")
	play.assert_cursor_in_viewport(t, &p)

	play.chord(&p, "ctrl+b")
	play.assert_cursor(t, &p, 0, 0)
	play.assert_scroll_line(t, &p, 0)
}

// PageDown/PageUp page a File Buffer like ctrl+f/ctrl+b in Normal, Visual and Insert mode.
@(test)
play_viewport_pagedown_pageup_keys_page_the_buffer :: proc(t: ^testing.T) {
	p: play.Play
	path, ok := open_tall(t, &p, "viewport-page-keys.txt")
	if !ok {
		return
	}
	defer delete(path)
	defer play.remove_fixture(path)
	defer play.close(&p)

	page := play.page_lines(&p)
	play.chord(&p, "pagedown")
	play.assert_cursor(t, &p, page, 0)
	testing.expect(t, play.scroll_line(&p) > 0, "PageDown should advance the viewport")
	play.assert_cursor_in_viewport(t, &p)
	play.chord(&p, "pageup")
	play.assert_cursor(t, &p, 0, 0)
	play.assert_scroll_line(t, &p, 0)

	// Visual mode: the selection grows by a page and Visual stays on.
	play.keys(&p, "v")
	play.chord(&p, "pagedown")
	play.assert_mode(t, &p, .Visual)
	play.assert_cursor(t, &p, page, 0)
	play.chord(&p, "pageup")
	play.assert_cursor(t, &p, 0, 0)
	play.chord(&p, "escape")

	// Insert mode (Rust pages here too): the cursor moves and Insert stays on.
	play.keys(&p, "i")
	play.chord(&p, "pagedown")
	play.assert_mode(t, &p, .Insert)
	play.assert_cursor(t, &p, page, 0)
	play.assert_cursor_in_viewport(t, &p)
	play.chord(&p, "escape")
}

// Gutter width must not track the visible max line number — scrolling across 99↔100
// used to widen the gutter by one cell and shove the text column sideways (Rust keeps
// a fixed 5-cell number slot).
@(test)
play_viewport_gutter_width_stable_across_digit_boundary :: proc(t: ^testing.T) {
	p: play.Play
	path, ok := open_tall(t, &p, "viewport-gutter.txt")
	if !ok {
		return
	}
	defer delete(path)
	defer play.remove_fixture(path)
	defer play.close(&p)

	play.keys(&p, "gg")
	for _ in 0 ..< 50 {
		play.keys(&p, "j")
	}
	play.assert_cursor(t, &p, 50, 0)
	cols_two_digit := editor.wrap_cols(&p.app.editor)

	play.keys(&p, "G")
	play.assert_cursor(t, &p, TALL_LINES - 1, 0)
	testing.expect(t, play.scroll_line(&p) + play.page_lines(&p) > 100, "viewport should include 3-digit lines")
	cols_three_digit := editor.wrap_cols(&p.app.editor)

	testing.expect_value(t, cols_three_digit, cols_two_digit)
}

// `ctrl+d` / `ctrl+u` move half a page and centre the cursor line, like `zz` (Rust binds each
// chord to scroll-half-page + center-current-line). Without the centring the view only follows
// through scrolloff and the cursor sits on the bottom (or top) scrolloff edge.
@(test)
play_viewport_half_page_scroll_centres_cursor_line :: proc(t: ^testing.T) {
	p: play.Play
	path, ok := open_tall(t, &p, "viewport-half.txt")
	if !ok {
		return
	}
	defer delete(path)
	defer play.remove_fixture(path)
	defer play.close(&p)

	page := play.page_lines(&p)
	half := max(page / 2, 1)
	centre := (page - 1) / 2
	testing.expect(t, editor.effective_scrolloff(&p.app.editor) < centre, "scrolloff edge must differ from the centre")

	// Normal mode: each ctrl+d moves half a page and the view's top line puts the cursor mid-Pane.
	play.chord(&p, "ctrl+d")
	play.assert_cursor(t, &p, half, 0)
	play.assert_scroll_line(t, &p, max(half - centre, 0))
	play.chord(&p, "ctrl+d")
	play.assert_cursor(t, &p, 2 * half, 0)
	play.assert_scroll_line(t, &p, 2 * half - centre)
	play.chord(&p, "ctrl+d")
	play.assert_cursor(t, &p, 3 * half, 0)
	play.assert_scroll_line(t, &p, 3 * half - centre)

	// Same view as `zz` on that line.
	play.keys(&p, "zt")
	play.keys(&p, "zz")
	play.assert_scroll_line(t, &p, 3 * half - centre)

	// ctrl+u centres upward too.
	play.chord(&p, "ctrl+u")
	play.assert_cursor(t, &p, 2 * half, 0)
	play.assert_scroll_line(t, &p, 2 * half - centre)

	// A count repeats the half-page move; the view ends centred.
	play.keys(&p, "2")
	play.chord(&p, "ctrl+d")
	play.assert_cursor(t, &p, 4 * half, 0)
	play.assert_scroll_line(t, &p, 4 * half - centre)

	// Visual mode: the selection grows and the view centres the same way.
	play.keys(&p, "v")
	play.chord(&p, "ctrl+d")
	play.assert_mode(t, &p, .Visual)
	play.assert_cursor(t, &p, 5 * half, 0)
	play.assert_scroll_line(t, &p, 5 * half - centre)
	play.chord(&p, "ctrl+u")
	play.assert_mode(t, &p, .Visual)
	play.assert_cursor(t, &p, 4 * half, 0)
	play.assert_scroll_line(t, &p, 4 * half - centre)
	play.chord(&p, "escape")
}

@(test)
play_viewport_wrapped_eof_keeps_cursor_visible :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok)
	if !ok {
		return
	}
	defer play.close(&p)

	// Build a file where wrapped lines near the bottom add 4 extra visual rows.
	page := play.page_lines(&p)
	cols := editor.wrap_cols(&p.app.editor)
	total := page + 20
	long_2x := strings.repeat("a", cols + 10)
	defer delete(long_2x)
	long_3x := strings.repeat("b", cols * 2 + 10)
	defer delete(long_3x)

	sb := strings.builder_make()
	defer strings.builder_destroy(&sb)
	for i in 0 ..< total {
		if i > 0 {
			strings.write_byte(&sb, '\n')
		}
		switch i {
		case total - 15, total - 13:
			strings.write_string(&sb, long_2x)
		case total - 8:
			strings.write_string(&sb, long_3x)
		case:
			strings.write_string(&sb, "short")
		}
	}
	text := strings.to_string(sb)
	path, wrote := play.write_fixture("viewport_wrapped_eof.txt", text)
	testing.expect(t, wrote)
	if !wrote {
		return
	}
	defer delete(path)
	testing.expect(t, play.open_file(&p, path))
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.line_wrap)

	play.keys(&p, "G")
	play.assert_cursor(t, &p, total - 1, 0)
	// Logical max scroll would be total - page; with +4 wrapped visual rows, scroll must advance by 4
	// so the last line and cursor remain inside the visible page.
	testing.expect_value(t, play.scroll_line(&p), total - page + 4)
}
