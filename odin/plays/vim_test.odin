package plays

import "core:testing"
import "libs:play"

@(private = "file")
SAMPLE :: "hello world\n  foo.bar baz\n\nlast line"

// Opens a Play and loads SAMPLE through Insert mode, leaving the cursor at (0, 0) in Normal mode.
@(private = "file")
open_sample :: proc(t: ^testing.T) -> (p: play.Play, ok: bool) {
	p, ok = play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	play.keys(&p, "i")
	play.type_text(&p, SAMPLE)
	play.chord(&p, "escape")
	play.keys(&p, "gg0")
	play.assert_buffer_text(t, &p, SAMPLE)
	play.assert_mode(t, &p, .Normal)
	play.assert_cursor(t, &p, 0, 0)
	return
}

@(test)
play_vim_boots_in_normal :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	play.assert_mode(t, &p, .Normal)
	play.assert_cursor(t, &p, 0, 0)

	// Normal mode does not insert typed text.
	play.keys(&p, "q")
	play.assert_buffer_text(t, &p, "")
}

@(test)
play_vim_normal_hjkl :: proc(t: ^testing.T) {
	p, ok := open_sample(t)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "l")
	play.assert_cursor(t, &p, 0, 1)
	play.keys(&p, "lll")
	play.assert_cursor(t, &p, 0, 4)
	play.keys(&p, "h")
	play.assert_cursor(t, &p, 0, 3)

	play.keys(&p, "j")
	play.assert_cursor(t, &p, 1, 3)
	// Empty line clamps to column 0, then the wanted column comes back.
	play.keys(&p, "j")
	play.assert_cursor(t, &p, 2, 0)
	play.keys(&p, "j")
	play.assert_cursor(t, &p, 3, 3)
	play.keys(&p, "j")
	play.assert_cursor(t, &p, 3, 3)
	play.keys(&p, "kkk")
	play.assert_cursor(t, &p, 0, 3)
	play.keys(&p, "k")
	play.assert_cursor(t, &p, 0, 3)

	play.keys(&p, "hhhhhh")
	play.assert_cursor(t, &p, 0, 0)

	play.chord(&p, "right")
	play.assert_cursor(t, &p, 0, 1)
	play.chord(&p, "down")
	play.assert_cursor(t, &p, 1, 1)
	play.chord(&p, "left")
	play.assert_cursor(t, &p, 1, 0)
	play.chord(&p, "up")
	play.assert_cursor(t, &p, 0, 0)
}

@(test)
play_vim_normal_line_motions :: proc(t: ^testing.T) {
	p, ok := open_sample(t)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "$")
	play.assert_cursor(t, &p, 0, 10)
	// `$` sticks to end of line across vertical moves.
	play.keys(&p, "j")
	play.assert_cursor(t, &p, 1, 12)
	play.keys(&p, "0")
	play.assert_cursor(t, &p, 1, 0)
	play.keys(&p, "G")
	play.assert_cursor(t, &p, 3, 0)
	play.keys(&p, "gg")
	play.assert_cursor(t, &p, 0, 0)
}

@(test)
play_vim_normal_word_motions :: proc(t: ^testing.T) {
	p, ok := open_sample(t)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "w")
	play.assert_cursor(t, &p, 0, 6)
	play.keys(&p, "w")
	play.assert_cursor(t, &p, 1, 2)
	play.keys(&p, "w")
	play.assert_cursor(t, &p, 1, 5)
	play.keys(&p, "w")
	play.assert_cursor(t, &p, 1, 6)
	play.keys(&p, "e")
	play.assert_cursor(t, &p, 1, 8)
	play.keys(&p, "b")
	play.assert_cursor(t, &p, 1, 6)
	play.keys(&p, "bb")
	play.assert_cursor(t, &p, 1, 2)
	play.keys(&p, "b")
	play.assert_cursor(t, &p, 0, 6)
}

@(test)
play_vim_insert_entry_exit :: proc(t: ^testing.T) {
	p, ok := open_sample(t)
	defer play.close(&p)
	if !ok {
		return
	}

	// `i` inserts before the cursor; its own text input is not inserted.
	play.keys(&p, "wi")
	play.assert_mode(t, &p, .Insert)
	play.assert_cursor(t, &p, 0, 6)
	play.type_text(&p, "big ")
	play.assert_cursor(t, &p, 0, 10)
	play.assert_buffer_slice(t, &p, 0, 16, "hello big world\n")
	// Escape returns to Normal and steps back onto the last inserted character.
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
	play.assert_cursor(t, &p, 0, 9)

	// `a` appends after the cursor character.
	play.keys(&p, "0a")
	play.assert_mode(t, &p, .Insert)
	play.assert_cursor(t, &p, 0, 1)
	play.chord(&p, "escape")
	play.assert_cursor(t, &p, 0, 0)

	// `A` appends at end of line; `I` inserts at the first non-blank.
	play.keys(&p, "A")
	play.assert_mode(t, &p, .Insert)
	play.assert_cursor(t, &p, 0, 15)
	play.type_text(&p, "!")
	play.chord(&p, "escape")
	play.assert_cursor(t, &p, 0, 15)
	play.keys(&p, "jI")
	play.assert_cursor(t, &p, 1, 2)
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)

	// `o` opens a line below; enter and backspace edit inside Insert mode.
	play.keys(&p, "ko")
	play.assert_mode(t, &p, .Insert)
	play.assert_cursor(t, &p, 1, 0)
	play.type_text(&p, "ab")
	play.chord(&p, "enter")
	play.type_text(&p, "cd")
	play.chord(&p, "backspace")
	play.assert_cursor(t, &p, 2, 1)
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
	play.assert_cursor(t, &p, 2, 0)
	play.assert_buffer_slice(t, &p, 0, 22, "hello big world!\nab\nc\n")

	// The whole Insert session undoes as one step.
	play.keys(&p, "u")
	play.assert_buffer_slice(t, &p, 0, 19, "hello big world!\n  ")
}

@(test)
play_vim_visual_entry_exit :: proc(t: ^testing.T) {
	p, ok := open_sample(t)
	defer play.close(&p)
	if !ok {
		return
	}

	play.assert_no_selection(t, &p)
	play.keys(&p, "v")
	play.assert_mode(t, &p, .Visual)
	play.assert_selection(t, &p, 0, 1, "h")
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
	play.assert_no_selection(t, &p)
	play.assert_cursor(t, &p, 0, 0)

	// `v` toggles Visual off again; the cursor keeps where the motion left it.
	play.keys(&p, "vll")
	play.assert_mode(t, &p, .Visual)
	play.keys(&p, "v")
	play.assert_mode(t, &p, .Normal)
	play.assert_no_selection(t, &p)
	play.assert_cursor(t, &p, 0, 2)
	play.assert_buffer_text(t, &p, SAMPLE)
}

@(test)
play_vim_visual_selection :: proc(t: ^testing.T) {
	p, ok := open_sample(t)
	defer play.close(&p)
	if !ok {
		return
	}

	// The selection grows with motions and includes the cursor character.
	play.keys(&p, "v")
	play.keys(&p, "e")
	play.assert_cursor(t, &p, 0, 4)
	play.assert_selection(t, &p, 0, 5, "hello")
	play.keys(&p, "w")
	play.assert_selection(t, &p, 0, 7, "hello w")
	// Moving back across the anchor selects backwards from it.
	play.keys(&p, "0")
	play.assert_selection(t, &p, 0, 1, "h")
	play.keys(&p, "j")
	play.assert_cursor(t, &p, 1, 0)
	play.assert_selection(t, &p, 0, 13, "hello world\n ")
	play.chord(&p, "escape")

	// `d` deletes the selection, returns to Normal and leaves the cursor at its start.
	play.keys(&p, "ggwvlld")
	play.assert_mode(t, &p, .Normal)
	play.assert_no_selection(t, &p)
	play.assert_cursor(t, &p, 0, 6)
	play.assert_buffer_slice(t, &p, 0, 9, "hello ld\n")

	// Selecting backwards with `b` then `x` deletes the same way.
	play.keys(&p, "$vbx")
	play.assert_mode(t, &p, .Normal)
	play.assert_cursor(t, &p, 0, 5)
	play.assert_buffer_slice(t, &p, 0, 7, "hello \n")

	play.keys(&p, "uu")
	play.assert_buffer_text(t, &p, SAMPLE)
}

@(test)
play_vim_normal_x_and_undo :: proc(t: ^testing.T) {
	p, ok := open_sample(t)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "x")
	play.assert_buffer_slice(t, &p, 0, 5, "ello ")
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "$x")
	play.assert_buffer_slice(t, &p, 0, 10, "ello worl\n")
	play.assert_cursor(t, &p, 0, 8)

	play.keys(&p, "u")
	play.assert_buffer_slice(t, &p, 0, 11, "ello world\n")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)
}
