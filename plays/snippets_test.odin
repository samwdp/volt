package plays

import "core:testing"
import "libs:play"

// The User Library's `todo` Snippet expands to `TODO($0): $1`: Insert Point 0 inside the
// parentheses, Insert Point 1 after the colon.

@(test)
play_snippets_package_loads :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_package_active(t, &p, "snippets")
	play.assert_command_registered(t, &p, "snippet.accept")
	play.assert_command_registered(t, &p, "snippet.next")
	play.assert_command_registered(t, &p, "snippet.previous")
	play.assert_command_registered(t, &p, "snippet.cancel")
}

@(test)
play_snippet_accept_enters_snippet_mode_at_first_insert_point :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.keys(&p, "i")
	play.type_text(&p, "todo")
	play.assert_snippet_offered(t, &p, 0, "todo")
	play.assert_snippet_mode(t, &p, false)

	testing.expect(t, play.accept_snippet(&p, 0), "accepting an offered Snippet should succeed")
	play.assert_buffer_text(t, &p, "TODO(): ")
	// `$0` is the first landing after accept.
	play.assert_cursor(t, &p, 0, 5)
	play.assert_snippet_mode(t, &p, true)
	play.assert_insert_point_count(t, &p, 2)
	play.assert_mode(t, &p, .Insert)
}

@(test)
play_snippet_mode_tab_walks_insert_points_and_leaves_after_last :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.keys(&p, "i")
	play.type_text(&p, "todo")
	play.accept_snippet(&p, 0)

	// Typing at `$0` pushes the later Insert Point along.
	play.type_text(&p, "me")
	play.assert_buffer_text(t, &p, "TODO(me): ")
	play.chord(&p, "tab")
	play.assert_cursor(t, &p, 0, 10)
	play.assert_snippet_mode(t, &p, true)
	play.type_text(&p, "x")
	play.assert_buffer_text(t, &p, "TODO(me): x")

	// Shift+Tab walks back to the previous Insert Point.
	play.chord(&p, "shift+tab")
	play.assert_cursor(t, &p, 0, 5)
	play.assert_snippet_mode(t, &p, true)

	// Tab past the highest Insert Point leaves Snippet Mode and returns to Insert.
	play.chord(&p, "tab")
	play.assert_cursor(t, &p, 0, 10)
	play.assert_snippet_mode(t, &p, true)
	play.chord(&p, "tab")
	play.assert_snippet_mode(t, &p, false)
	play.assert_mode(t, &p, .Insert)
	// Outside Snippet Mode Tab is the buffer plugin's tab again, typed where the cursor stopped.
	play.assert_buffer_text(t, &p, "TODO(me): x")
	play.chord(&p, "tab")
	play.assert_buffer_text(t, &p, "TODO(me): \tx")
}

@(test)
play_snippet_mode_escape_returns_to_insert :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.keys(&p, "i")
	play.type_text(&p, "todo")
	play.accept_snippet(&p, 0)
	play.assert_snippet_mode(t, &p, true)

	play.chord(&p, "escape")
	play.assert_snippet_mode(t, &p, false)
	play.assert_mode(t, &p, .Insert)
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
}

@(test)
play_snippet_mode_is_only_entered_from_insert :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	// Normal mode: no Snippet is offered or accepted, and Tab does not start Snippet Mode.
	play.assert_snippet_not_offered(t, &p)
	testing.expect(t, !play.accept_snippet(&p, 0), "Snippet accept outside Insert should fail")
	play.assert_snippet_mode(t, &p, false)
	play.chord(&p, "tab")
	play.assert_snippet_mode(t, &p, false)
	play.assert_mode(t, &p, .Normal)
}

@(test)
play_snippet_accept_command_binding :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.keys(&p, "i")
	play.type_text(&p, "tod")
	// A prefix of the trigger offers the Snippet too.
	play.assert_snippet_offered(t, &p, 0, "todo")
	testing.expect(t, play.run_command(&p, "snippet.accept"), "snippet.accept should run")
	play.assert_buffer_text(t, &p, "TODO(): ")
	play.assert_snippet_mode(t, &p, true)
	// Snippet Mode ends when the Buffer leaves Insert mode.
	play.chord(&p, "escape")
	play.chord(&p, "escape")
	play.assert_snippet_mode(t, &p, false)
}
