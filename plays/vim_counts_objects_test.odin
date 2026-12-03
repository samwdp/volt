package plays

import "core:testing"
import "libs:play"

// Operator + text object (`diw`, `ci(`, `da"`) and counts (`3j`, `3x`, `2dw`, `d2w`, `2dd`, `3G`).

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
play_vim_operator_text_objects :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_with(t, &p, "alpha beta gamma\ncall(one, two) \"quoted text\"")
	if !ok {
		return
	}
	defer play.close(&p)

	// diw on "beta" removes the word, keeps the spaces.
	play.keys(&p, "w")
	play.keys(&p, "diw")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "alpha  gamma\ncall(one, two) \"quoted text\"")

	// daw on "alpha" removes the word and its trailing space.
	play.keys(&p, "0")
	play.keys(&p, "daw")
	play.assert_buffer_text(t, &p, "gamma\ncall(one, two) \"quoted text\"")

	// ci( replaces the arguments and leaves Insert mode inside the parens.
	play.keys(&p, "j0")
	play.keys(&p, "fo")
	play.keys(&p, "ci(")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "x")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "gamma\ncall(x) \"quoted text\"")

	// da" removes the quoted string with its quotes; yi( yanks without changing the text.
	play.keys(&p, "fq")
	play.keys(&p, "da\"")
	play.assert_buffer_text(t, &p, "gamma\ncall(x) ")
	play.keys(&p, "0")
	play.keys(&p, "fx")
	play.keys(&p, "yi(")
	play.assert_buffer_text(t, &p, "gamma\ncall(x) ")
	play.assert_mode(t, &p, .Normal)
}

@(test)
play_vim_counts :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_with(t, &p, "one two three four five\nl2\nl3\nl4\nl5\nl6")
	if !ok {
		return
	}
	defer play.close(&p)

	play.keys(&p, "3j")
	play.assert_cursor(t, &p, 3, 0)
	play.keys(&p, "gg")
	play.flush_keys(&p)
	play.assert_cursor(t, &p, 0, 0)

	// 3x deletes three characters as one undo step.
	play.keys(&p, "3x")
	play.assert_buffer_text(t, &p, " two three four five\nl2\nl3\nl4\nl5\nl6")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "one two three four five\nl2\nl3\nl4\nl5\nl6")

	// 2dw and d2w both delete two words.
	play.keys(&p, "0")
	play.keys(&p, "2dw")
	play.assert_buffer_text(t, &p, "three four five\nl2\nl3\nl4\nl5\nl6")
	play.keys(&p, "d2w")
	play.assert_buffer_text(t, &p, "five\nl2\nl3\nl4\nl5\nl6")

	// 2dd deletes two lines; 3G jumps to line 3; 10 (count with a zero) clamps 10j to the end.
	play.keys(&p, "2dd")
	play.assert_buffer_text(t, &p, "l3\nl4\nl5\nl6")
	play.keys(&p, "3G")
	play.assert_cursor(t, &p, 2, 0)
	play.keys(&p, "gg")
	play.flush_keys(&p)
	play.keys(&p, "10j")
	play.assert_cursor(t, &p, 3, 0)

	// Escape drops a half-typed count.
	play.keys(&p, "gg")
	play.flush_keys(&p)
	play.keys(&p, "5")
	play.chord(&p, "escape")
	play.keys(&p, "j")
	play.assert_cursor(t, &p, 1, 0)
}
