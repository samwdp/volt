package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:play"

@(private = "file")
mouse_fixture :: proc() -> (path: string, ok: bool) {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, "alpha beta gamma\nsecond line here\nthird\n")
	for i in 3 ..< 80 {
		fmt.sbprintf(&sb, "line %d\n", i)
	}
	return play.write_fixture("mouse.txt", strings.to_string(sb))
}

// Click places the cursor, double-click selects a word, triple-click a line, drag a range.
@(test)
play_mouse_click_and_select :: proc(t: ^testing.T) {
	path, fixture_ok := mouse_fixture()
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open the file")
	play.frames(&p, 1)

	play.click(&p, 0, 1, 7)
	play.assert_cursor(t, &p, 1, 7)
	testing.expect(t, editor.mode(&p.app.editor) == .Normal, "a click stays in Normal")

	// Double-click `beta`, delete it.
	play.click(&p, 0, 0, 7, clicks = 2)
	testing.expect(t, editor.mode(&p.app.editor) == .Visual, "double-click selects")
	play.keys(&p, "d")
	play.assert_buffer_slice(t, &p, 0, 12, "alpha  gamma")

	// Triple-click line 1, delete it.
	play.click(&p, 0, 1, 2, clicks = 3)
	play.keys(&p, "d")
	play.assert_buffer_slice(t, &p, 0, 19, "alpha  gamma\nthird\n")

	// Drag from `al` to `ga` (inclusive) on line 0, delete.
	play.drag(&p, 0, 0, 2, 0, 8)
	testing.expect(t, editor.mode(&p.app.editor) == .Visual, "a drag selects")
	play.keys(&p, "d")
	play.assert_buffer_slice(t, &p, 0, 8, "almma\nth")
}

// The wheel scrolls the Pane under the pointer without moving the cursor or focus.
@(test)
play_mouse_wheel_and_pane_focus :: proc(t: ^testing.T) {
	path, fixture_ok := mouse_fixture()
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open the file")
	play.frames(&p, 1)

	b := editor.focused_buffer(&p.app.editor)
	play.wheel(&p, 0, -2)
	testing.expect_value(t, b.scroll_line, 6)
	play.assert_cursor(t, &p, 0, 0)
	play.wheel(&p, 0, 0.5)
	testing.expect_value(t, b.scroll_line, 6)
	play.wheel(&p, 0, 0.5)
	testing.expect_value(t, b.scroll_line, 3)

	// Clicking scrolled text lands on the line shown there.
	play.click(&p, 0, 0, 0)
	play.assert_cursor(t, &p, 3, 0)

	// Two Panes: a click focuses the one it lands in.
	play.run_command(&p, "pane.split-vertical")
	play.frames(&p, 1)
	testing.expect_value(t, editor.pane_active_index(&p.app.editor), 1)
	play.click(&p, 0, 0, 0)
	testing.expect_value(t, editor.pane_active_index(&p.app.editor), 0)
}
