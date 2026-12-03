package plays

import "core:testing"
import "libs:play"

// Dot repeat and macros replay recorded input through the editor's own input path.

@(private = "file")
open_with :: proc(t: ^testing.T, p: ^play.Play, text: string) -> (ok: bool) {
	p^, ok = play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	play.keys(p, "i")
	play.type_text(p, text)
	play.chord(p, "escape")
	play.keys(p, "gg0")
	play.assert_buffer_text(t, p, text)
	return
}

@(test)
play_vim_dot_repeat :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_with(t, &p, "a b c d e f\nfoo\nfoo\nfoo")
	if !ok {
		return
	}
	defer play.close(&p)

	// dw then . twice.
	play.keys(&p, "dw")
	play.keys(&p, "..")
	play.assert_buffer_text(t, &p, "d e f\nfoo\nfoo\nfoo")
	// Motions between repeats are not the change; 2. repeats twice.
	play.keys(&p, "w")
	play.keys(&p, "2.")
	play.assert_buffer_text(t, &p, "d \nfoo\nfoo\nfoo")

	// An Insert change: A! <esc>, then j. appends on the next line.
	play.keys(&p, "j")
	play.keys(&p, "A")
	play.type_text(&p, "!")
	play.chord(&p, "escape")
	play.keys(&p, "j")
	play.keys(&p, ".")
	play.assert_buffer_text(t, &p, "d \nfoo!\nfoo!\nfoo")

	// ciw with typed text repeats with the same text; undo is not a change to repeat.
	play.keys(&p, "j0")
	play.keys(&p, "ciw")
	play.type_text(&p, "bar")
	play.chord(&p, "escape")
	play.keys(&p, "u")
	play.keys(&p, ".")
	play.assert_buffer_text(t, &p, "d \nfoo!\nfoo!\nbar")
}

@(test)
play_vim_macros :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_with(t, &p, "x1\nx2\nx3\nx4")
	if !ok {
		return
	}
	defer play.close(&p)

	// Record: delete first char, add ";", go down.
	play.keys(&p, "qa")
	play.keys(&p, "x")
	play.keys(&p, "A")
	play.type_text(&p, ";")
	play.chord(&p, "escape")
	play.keys(&p, "j0")
	play.keys(&p, "q")
	play.assert_buffer_text(t, &p, "1;\nx2\nx3\nx4")

	play.keys(&p, "@a")
	play.assert_buffer_text(t, &p, "1;\n2;\nx3\nx4")
	// @@ replays the last macro; a count replays it more times.
	play.keys(&p, "@@")
	play.assert_buffer_text(t, &p, "1;\n2;\n3;\nx4")
	play.assert_mode(t, &p, .Normal)
}
