package plays

import "core:testing"
import "libs:play"

// Registers and the clipboard (Plays use an in-memory clipboard, never the real one).

@(test)
play_registers_and_clipboard :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	play.keys(&p, "i")
	play.type_text(&p, "one two\nthree")
	play.chord(&p, "escape")
	play.keys(&p, "gg0")

	// A yank lands in the unnamed register and the clipboard.
	play.keys(&p, "yw")
	testing.expect_value(t, play.clipboard_text(), "one ")

	// "a holds its own copy; "_ discards without touching the unnamed register.
	play.keys(&p, "w")
	play.keys(&p, "\"ayw")
	play.keys(&p, "j0")
	play.keys(&p, "\"_dw")
	play.assert_buffer_text(t, &p, "one two\n")
	play.keys(&p, "\"ap")
	play.assert_buffer_text(t, &p, "one two\ntwo")

	// Text copied in another program is what `p` pastes.
	play.set_fake_clipboard("ext")
	play.keys(&p, "p")
	play.assert_buffer_text(t, &p, "one two\ntwoext")

	// After that, our own yanks win again.
	play.keys(&p, "0")
	play.keys(&p, "yl")
	play.keys(&p, "$p")
	play.assert_buffer_text(t, &p, "one two\ntwoextt")

	// ctrl+shift+v pastes the clipboard in Insert mode.
	play.set_fake_clipboard("PASTE")
	play.keys(&p, "A")
	play.chord(&p, "ctrl+shift+v")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "one two\ntwoexttPASTE")
}
