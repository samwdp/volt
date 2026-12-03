package plays

import "core:testing"
import "libs:play"

// Visual Block (`ctrl+v`) operators edit the rectangle, not the char-wise span between its
// corners. Every Play selects the 2x2 block "bc" / "fg" with `ctrl+v j l` from line 0 column 1.

@(private = "file")
GRID :: "abcd\nefgh\nijkl"

// Opens a Play holding `text` with the cursor on line 0, column 1, in Normal mode.
@(private = "file")
open_grid :: proc(t: ^testing.T, p: ^play.Play, text := GRID) -> (ok: bool) {
	p^, ok = play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	play.keys(p, "i")
	play.type_text(p, text)
	play.chord(p, "escape")
	play.keys(p, "gg0l")
	play.assert_buffer_text(t, p, text)
	play.assert_mode(t, p, .Normal)
	play.assert_cursor(t, p, 0, 1)
	return
}

@(private = "file")
select_block :: proc(p: ^play.Play) {
	play.chord(p, "ctrl+v")
	play.keys(p, "jl")
}

@(test)
play_vim_block_delete_removes_only_the_rectangle :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_grid(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	select_block(&p)
	play.keys(&p, "d")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "ad\neh\nijkl")
	play.assert_cursor(t, &p, 0, 1)
	// One undo step brings back every row.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, GRID)

	// `x` is the same operator.
	play.keys(&p, "gg0l")
	select_block(&p)
	play.keys(&p, "x")
	play.assert_buffer_text(t, &p, "ad\neh\nijkl")
}

@(test)
play_vim_block_yank_puts_back_as_a_block :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_grid(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	select_block(&p)
	play.keys(&p, "y")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, GRID)
	play.assert_cursor(t, &p, 0, 1)

	// `p` puts the rows after the cursor column, one per line.
	play.keys(&p, "p")
	play.assert_buffer_text(t, &p, "abbccd\neffggh\nijkl")
	play.assert_cursor(t, &p, 0, 2)
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, GRID)

	// `P` puts at the cursor column.
	play.keys(&p, "gg0P")
	play.assert_buffer_text(t, &p, "bcabcd\nfgefgh\nijkl")
	play.keys(&p, "u")

	// Past the last line the block gets new lines, padded out to its column.
	play.keys(&p, "G$p")
	play.assert_buffer_text(t, &p, "abcd\nefgh\nijklbc\n    fg")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, GRID)

	// A deleted block is a block register too: `d` then `p` moves it.
	play.keys(&p, "gg0l")
	select_block(&p)
	play.keys(&p, "d")
	play.keys(&p, "p")
	play.assert_buffer_text(t, &p, "adbc\nehfg\nijkl")

	// `p` over a block replaces it with the block register ("bc" / "fg" still) and keeps the
	// replaced rectangle, which `P` then puts back where it was.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "ad\neh\nijkl")
	play.keys(&p, "gg0")
	play.chord(&p, "ctrl+v")
	play.keys(&p, "jp")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "bcd\nfgh\nijkl")
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "P")
	play.assert_buffer_text(t, &p, "abcd\nefgh\nijkl")
}

@(test)
play_vim_block_change_and_insert_type_on_every_row :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_grid(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	// `c` cuts the rectangle; the text typed on the first row lands on every row at Escape.
	select_block(&p)
	play.keys(&p, "c")
	play.assert_mode(t, &p, .Insert)
	play.assert_buffer_text(t, &p, "ad\neh\nijkl")
	play.type_text(&p, "XY")
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "aXYd\neXYh\nijkl")
	play.assert_cursor(t, &p, 0, 1)
	// The cut, the typing and the repeat are one undo step.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, GRID)

	// `I` inserts at the block's left edge on every row.
	play.keys(&p, "gg0l")
	select_block(&p)
	play.keys(&p, "I")
	play.assert_mode(t, &p, .Insert)
	play.assert_cursor(t, &p, 0, 1)
	play.type_text(&p, "XY")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "aXYbcd\neXYfgh\nijkl")
	play.assert_cursor(t, &p, 0, 1)
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, GRID)

	// `A` appends after the block's right edge on every row.
	play.keys(&p, "gg0l")
	select_block(&p)
	play.keys(&p, "A")
	play.assert_cursor(t, &p, 0, 3)
	play.type_text(&p, "XY")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "abcXYd\nefgXYh\nijkl")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, GRID)

	// A newline typed during the insert is not repeated (as in Vim).
	play.keys(&p, "gg0l")
	select_block(&p)
	play.keys(&p, "I")
	play.type_text(&p, "X\n")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "aX\nbcd\nefgh\nijkl")
}

@(test)
play_vim_block_insert_and_append_on_short_rows :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_grid(t, &p, "abcd\ne\nijkl")
	defer play.close(&p)
	if !ok {
		return
	}

	// `I` leaves rows that end before the block alone.
	play.chord(&p, "ctrl+v")
	play.keys(&p, "jjl")
	play.keys(&p, "I")
	play.type_text(&p, "|")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "a|bcd\ne\ni|jkl")
	play.keys(&p, "u")

	// `A` pads them with spaces up to the block's right edge.
	play.keys(&p, "gg0l")
	play.chord(&p, "ctrl+v")
	play.keys(&p, "jjl")
	play.keys(&p, "A")
	play.type_text(&p, "|")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "abc|d\ne  |\nijk|l")
}

@(test)
play_vim_block_replace_and_case_change_only_the_rectangle :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_grid(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	select_block(&p)
	play.keys(&p, "rx")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "axxd\nexxh\nijkl")
	play.assert_cursor(t, &p, 0, 1)
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, GRID)

	play.keys(&p, "gg0l")
	select_block(&p)
	play.keys(&p, "U")
	play.assert_buffer_text(t, &p, "aBCd\neFGh\nijkl")

	// `~` toggles just the rectangle: widen it one column so it covers "BCd" / "FGh".
	play.keys(&p, "gg0l")
	select_block(&p)
	play.keys(&p, "l~")
	play.assert_buffer_text(t, &p, "abcD\nefgH\nijkl")

	play.keys(&p, "gg0")
	play.chord(&p, "ctrl+v")
	play.keys(&p, "jlllU")
	play.assert_buffer_text(t, &p, "ABCD\nEFGH\nijkl")
	play.keys(&p, "gg0l")
	select_block(&p)
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "AbcD\nEfgH\nijkl")
	// One `u` in Normal mode undoes the whole block case change.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "ABCD\nEFGH\nijkl")
}
