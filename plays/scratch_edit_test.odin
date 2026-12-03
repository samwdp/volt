package plays

import "core:testing"
import "libs:editor"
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
play_scratch_welcome_matches_rust :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	editor.seed_scratch_welcome(&p.app.editor)
	play.assert_buffer_text(t, &p, editor.SCRATCH_WELCOME)
}

@(test)
play_scratch_type :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	testing.expect(t, play.keys(&p, "i"), "Play should send i")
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

	// Each Insert session is one undo step, however many text inputs it took.
	play.keys(&p, "i")
	play.type_text(&p, "hel")
	play.type_text(&p, "lo")
	play.chord(&p, "escape")
	play.keys(&p, "a")
	play.type_text(&p, " volt")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "hello volt")

	testing.expect(t, play.keys(&p, "u"), "Play should send u")
	play.assert_buffer_slice(t, &p, 0, 5, "hello")
	play.assert_buffer_text(t, &p, "hello")

	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "")

	// Undo on an empty history is a no-op.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "")
}
