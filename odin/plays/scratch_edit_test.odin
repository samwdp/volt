package plays

import "core:testing"
import "libs:play"

@(test)
play_scratch_focus :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	play.assert_focus_scratch(t, &p)
	play.assert_buffer_text(t, &p, "")
}

@(test)
play_scratch_type :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	play.type_text(&p, "hello")
	play.assert_buffer_slice(t, &p, 0, 5, "hello")

	play.type_text(&p, " volt")
	play.assert_buffer_slice(t, &p, 0, 5, "hello")
	play.assert_buffer_slice(t, &p, 5, 10, " volt")
	play.assert_buffer_text(t, &p, "hello volt")
}

@(test)
play_scratch_undo :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	play.type_text(&p, "hello")
	play.type_text(&p, " volt")
	play.assert_buffer_text(t, &p, "hello volt")

	testing.expect(t, play.chord(&p, "ctrl+z"), "Play should send ctrl+z")
	play.assert_buffer_slice(t, &p, 0, 5, "hello")
	play.assert_buffer_text(t, &p, "hello")

	testing.expect(t, play.chord(&p, "ctrl+z"), "Play should send ctrl+z")
	play.assert_buffer_text(t, &p, "")

	// Undo on an empty history is a no-op.
	testing.expect(t, play.chord(&p, "ctrl+z"), "Play should send ctrl+z")
	play.assert_buffer_text(t, &p, "")
}
