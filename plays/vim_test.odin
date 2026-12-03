package plays

import "core:strings"
import "core:testing"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:play"

@(private = "file")
SAMPLE :: "hello world\n  foo.bar baz\n\nlast line"

// Opens a Play and loads SAMPLE through Insert mode, leaving the cursor at (0, 0) in Normal mode.
@(private = "file")
open_sample :: proc(t: ^testing.T, p: ^play.Play) -> (ok: bool) {
	p^, ok = play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	play.keys(p, "i")
	play.type_text(p, SAMPLE)
	play.chord(p, "escape")
	play.keys(p, "gg0")
	play.assert_buffer_text(t, p, SAMPLE)
	play.assert_mode(t, p, .Normal)
	play.assert_cursor(t, p, 0, 0)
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
	p: play.Play
	ok := open_sample(t, &p)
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
	p: play.Play
	ok := open_sample(t, &p)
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
	p: play.Play
	ok := open_sample(t, &p)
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
	p: play.Play
	ok := open_sample(t, &p)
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
	p: play.Play
	ok := open_sample(t, &p)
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
play_vim_visual_selection_paint_cols :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}
	focused := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, focused != nil, "focused buffer")
	if focused == nil {
		return
	}
	line0, line_ok := buffer.text_slice(
		&focused.text,
		0,
		buffer.line_end(&focused.text, 0),
		context.temp_allocator,
	)
	testing.expect(t, line_ok)

	// Char Visual: `ve` selects "hello" → display cols [0, 5).
	play.keys(&p, "ve")
	sc, ec, ok_cols := editor.selection_display_cols(&p.app.editor, &focused.text, 0, line0)
	testing.expect(t, ok_cols, "char visual should paint")
	testing.expect_value(t, sc, 0)
	testing.expect_value(t, ec, 5)
	play.chord(&p, "escape")

	// Line Visual: whole first line.
	play.keys(&p, "V")
	sc, ec, ok_cols = editor.selection_display_cols(&p.app.editor, &focused.text, 0, line0)
	testing.expect(t, ok_cols, "line visual should paint")
	testing.expect_value(t, sc, 0)
	testing.expect_value(t, ec, len("hello world"))
	play.chord(&p, "escape")

	// Block Visual: `ctrl+v` then `jl` — cols across two lines.
	play.chord(&p, "ctrl+v")
	play.keys(&p, "jl")
	sc, ec, ok_cols = editor.selection_display_cols(&p.app.editor, &focused.text, 0, line0)
	testing.expect(t, ok_cols, "block visual row 0 should paint")
	testing.expect(t, ec > sc, "block visual width > 0")
	line1_start := buffer.offset_of_line(&focused.text, 1)
	line1, line1_ok := buffer.text_slice(
		&focused.text,
		line1_start,
		buffer.line_end(&focused.text, line1_start),
		context.temp_allocator,
	)
	testing.expect(t, line1_ok)
	sc1, ec1, ok1 := editor.selection_display_cols(&p.app.editor, &focused.text, 1, line1)
	testing.expect(t, ok1, "block visual row 1 should paint")
	testing.expect_value(t, sc1, sc)
	testing.expect_value(t, ec1, ec)
}

// Visual selection is keyed to the focused Buffer. An inactive split must not paint the
// global Visual anchor against its own cursor (ghost highlight on the other Pane).
@(test)
play_vim_visual_selection_stays_in_active_pane :: proc(t: ^testing.T) {
	left_path, left_ok := play.write_fixture("vis_left.odin", "package user\nleft line two\n")
	testing.expect(t, left_ok, "left fixture")
	defer delete(left_path)
	defer play.remove_fixture(left_path)
	right_path, right_ok := play.write_fixture("vis_right.odin", "package buffer\nright alpha\nright beta\nright gamma\n")
	testing.expect(t, right_ok, "right fixture")
	defer delete(right_path)
	defer play.remove_fixture(right_path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, left_path), "open left")
	testing.expect(t, play.run_command(&p, "pane.split-vertical"), "split")
	testing.expect(t, play.open_file(&p, right_path), "open right in active pane")
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)
	play.assert_pane_buffer(t, &p, 0, "vis_left.odin")
	play.assert_pane_buffer(t, &p, 1, "vis_right.odin")

	workspace := model.active_workspace(&p.app.editor.model)
	testing.expect(t, workspace != nil, "workspace")
	left := model.find_buffer(workspace, workspace.panes[0].buffer)
	right := model.find_buffer(workspace, workspace.panes[1].buffer)
	testing.expect(t, left != nil && right != nil, "both pane buffers")
	if left == nil || right == nil {
		return
	}

	// Select a block in the right Pane (lines 1-2).
	play.keys(&p, "jVj")
	play.assert_mode(t, &p, .Visual)

	right_line, right_line_ok := buffer.text_slice(
		&right.text,
		buffer.offset_of_line(&right.text, 1),
		buffer.line_end(&right.text, buffer.offset_of_line(&right.text, 1)),
		context.temp_allocator,
	)
	testing.expect(t, right_line_ok, "right line 1")
	_, _, right_sel := editor.selection_display_cols(&p.app.editor, &right.text, 1, right_line)
	testing.expect(t, right_sel, "active pane should paint Visual selection")

	left_line, left_line_ok := buffer.text_slice(
		&left.text,
		0,
		buffer.line_end(&left.text, 0),
		context.temp_allocator,
	)
	testing.expect(t, left_line_ok, "left line 0")
	_, _, left_sel := editor.selection_display_cols(&p.app.editor, &left.text, 0, left_line)
	testing.expect(t, !left_sel, "inactive pane must not paint Visual selection")
}

@(test)
play_vim_visual_selection :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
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
	p: play.Play
	ok := open_sample(t, &p)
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

// Opens a Play with `text` in the buffer, cursor at (0, 0) in Normal mode.
@(private = "file")
open_text :: proc(t: ^testing.T, p: ^play.Play, text: string) -> (ok: bool) {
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
	play.assert_cursor(t, p, 0, 0)
	return
}

// Undoes with `undos` (a run of `u`), then returns the cursor home: undo restores the cursor to
// where the undone edit began.
@(private = "file")
undo_home :: proc(p: ^play.Play, undos: string) {
	play.keys(p, undos)
	play.keys(p, "gg0")
}

@(test)
play_vim_open_line_above_and_redo :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "O")
	play.assert_mode(t, &p, .Insert)
	play.assert_cursor(t, &p, 0, 0)
	play.type_text(&p, "top")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 16, "top\nhello world\n")
	play.assert_cursor(t, &p, 0, 2)

	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)
	play.chord(&p, "ctrl+r")
	play.assert_buffer_slice(t, &p, 0, 16, "top\nhello world\n")
	// Nothing left to redo.
	play.chord(&p, "ctrl+r")
	play.assert_buffer_slice(t, &p, 0, 16, "top\nhello world\n")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)

	// A new edit discards the redo stack.
	play.keys(&p, "xu")
	play.keys(&p, "x")
	play.chord(&p, "ctrl+r")
	play.assert_buffer_slice(t, &p, 0, 5, "ello ")
}

@(test)
play_vim_yank_and_put :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	// `yy` + `p` puts the line below; `P` puts it above.
	play.keys(&p, "yyp")
	play.assert_buffer_slice(t, &p, 0, 24, "hello world\nhello world\n")
	play.assert_cursor(t, &p, 1, 0)
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)
	play.keys(&p, "jP")
	play.assert_buffer_slice(t, &p, 0, 38, "hello world\nhello world\n  foo.bar baz\n")
	undo_home(&p, "u")

	// `dd` + `p` moves a line down.
	play.keys(&p, "ddp")
	play.assert_buffer_slice(t, &p, 0, 26, "  foo.bar baz\nhello world\n")
	play.assert_cursor(t, &p, 1, 0)
	undo_home(&p, "uu")
	play.assert_buffer_text(t, &p, SAMPLE)

	// Characterwise: `x` then `p` puts after the cursor character.
	play.keys(&p, "xp")
	play.assert_buffer_slice(t, &p, 0, 11, "ehllo world")
	play.assert_cursor(t, &p, 0, 1)
	undo_home(&p, "uu")
	play.assert_buffer_text(t, &p, SAMPLE)

	// Putting on the last line (no trailing newline) adds the missing newline.
	play.keys(&p, "Gyyp")
	play.assert_buffer_slice(t, &p, 27, 46, "last line\nlast line")
	play.assert_cursor(t, &p, 4, 0)
}

@(test)
play_vim_operators_with_motions :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "dw")
	play.assert_buffer_slice(t, &p, 0, 6, "world\n")
	undo_home(&p, "u")
	play.keys(&p, "de")
	play.assert_buffer_slice(t, &p, 0, 6, " world")
	undo_home(&p, "u")
	play.keys(&p, "d$")
	play.assert_buffer_slice(t, &p, 0, 2, "\n ")
	undo_home(&p, "u")
	play.keys(&p, "wD")
	play.assert_buffer_slice(t, &p, 0, 7, "hello \n")
	play.assert_cursor(t, &p, 0, 5)
	undo_home(&p, "u")

	// The last word of a line keeps the newline: `dw` stops at the end of the word.
	play.keys(&p, "wdw")
	play.assert_buffer_slice(t, &p, 0, 7, "hello \n")
	undo_home(&p, "u")

	// `d` + backward motion; `d` + vertical motion is line-wise.
	play.keys(&p, "$db")
	play.assert_buffer_slice(t, &p, 0, 8, "hello d\n")
	undo_home(&p, "u")
	play.keys(&p, "dj")
	play.assert_buffer_slice(t, &p, 0, 10, "\nlast line")
	undo_home(&p, "u")

	// `dd` removes the line; on the last line it also drops the newline before it.
	play.keys(&p, "dd")
	play.assert_buffer_slice(t, &p, 0, 14, "  foo.bar baz\n")
	undo_home(&p, "u")
	play.keys(&p, "Gdd")
	play.assert_buffer_text(t, &p, "hello world\n  foo.bar baz\n")
	play.assert_cursor(t, &p, 2, 0)
	undo_home(&p, "u")

	// Yank leaves the text; the cursor goes to the start of the range.
	play.keys(&p, "wyb")
	play.assert_buffer_text(t, &p, SAMPLE)
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "$p")
	play.assert_buffer_slice(t, &p, 0, 17, "hello worldhello ")
	undo_home(&p, "u")

	// Escape cancels a pending operator.
	play.keys(&p, "d")
	play.chord(&p, "escape")
	play.keys(&p, "w")
	play.assert_buffer_text(t, &p, SAMPLE)
	play.assert_cursor(t, &p, 0, 6)
}

@(test)
play_vim_change_and_substitute :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	// `cw` changes the word without eating the space after it; the `w` key is not inserted.
	play.keys(&p, "cw")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "X")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 8, "X world\n")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)

	play.keys(&p, "cc")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "Z")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 15, "Z\n  foo.bar baz")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)

	play.keys(&p, "wC")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "there")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 12, "hello there\n")
	undo_home(&p, "u")

	play.keys(&p, "sH")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 12, "Hello world\n")
	undo_home(&p, "u")
	play.keys(&p, "Sx")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 16, "x\n  foo.bar baz\n")
	undo_home(&p, "u")

	// `ct` + char: the pending character completes the motion, then Insert mode starts.
	play.keys(&p, "ctw")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "A")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 8, "Aworld\n ")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)
}

@(test)
play_vim_small_edits :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "lX")
	play.assert_buffer_slice(t, &p, 0, 10, "ello world")
	play.assert_cursor(t, &p, 0, 0)
	undo_home(&p, "u")

	play.keys(&p, "rj")
	play.assert_buffer_slice(t, &p, 0, 11, "jello world")
	play.assert_cursor(t, &p, 0, 0)
	undo_home(&p, "u")

	play.keys(&p, "~")
	play.assert_buffer_slice(t, &p, 0, 11, "Hello world")
	play.assert_cursor(t, &p, 0, 1)
	undo_home(&p, "u")

	// Replace mode overwrites; Escape steps back onto the last replaced character.
	play.keys(&p, "R")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "HE")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 11, "HEllo world")
	play.assert_cursor(t, &p, 0, 1)
	play.assert_mode(t, &p, .Normal)
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)
	// Back to plain inserting after leaving Replace mode.
	play.keys(&p, "i")
	play.type_text(&p, "+")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 12, "+hello world")
}

@(test)
play_vim_find_and_repeat :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "fo")
	play.assert_cursor(t, &p, 0, 4)
	play.keys(&p, ";")
	play.assert_cursor(t, &p, 0, 7)
	play.keys(&p, ",")
	play.assert_cursor(t, &p, 0, 4)
	play.keys(&p, "0to")
	play.assert_cursor(t, &p, 0, 3)
	play.keys(&p, ";")
	play.assert_cursor(t, &p, 0, 6)
	play.keys(&p, "$Fo")
	play.assert_cursor(t, &p, 0, 7)
	play.keys(&p, "To")
	play.assert_cursor(t, &p, 0, 5)
	// Not found: the cursor stays; the typed character is not run as a command.
	play.keys(&p, "0fz")
	play.assert_cursor(t, &p, 0, 0)
	play.assert_buffer_text(t, &p, SAMPLE)

	play.keys(&p, "dfo")
	play.assert_buffer_slice(t, &p, 0, 6, " world")
	undo_home(&p, "u")
	play.keys(&p, "dtw")
	play.assert_buffer_slice(t, &p, 0, 6, "world\n")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)
}

@(test)
play_vim_marks :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "jlma")
	play.assert_cursor(t, &p, 1, 1)
	play.keys(&p, "gg")
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "`a")
	play.assert_cursor(t, &p, 1, 1)
	play.keys(&p, "gg'a")
	play.assert_cursor(t, &p, 1, 2)
	// Unset marks do nothing.
	play.keys(&p, "gg`z")
	play.assert_cursor(t, &p, 0, 0)
	// An operator over a mark motion.
	play.keys(&p, "d`a")
	play.assert_buffer_slice(t, &p, 0, 5, " foo.")
}

@(test)
play_vim_search :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_text(t, &p, "foo bar foo baz foo")
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "/")
	play.keys(&p, "baz")
	play.chord(&p, "enter")
	play.assert_cursor(t, &p, 0, 12)
	// `n` repeats (wrapping), `N` goes the other way.
	play.keys(&p, "n")
	play.assert_cursor(t, &p, 0, 12)
	play.keys(&p, "/")
	play.keys(&p, "foo")
	play.chord(&p, "enter")
	play.assert_cursor(t, &p, 0, 16)
	play.keys(&p, "n")
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "N")
	play.assert_cursor(t, &p, 0, 16)
	play.keys(&p, "?")
	play.keys(&p, "bar")
	play.chord(&p, "enter")
	play.assert_cursor(t, &p, 0, 4)

	// `*` and `#` search for the word under the cursor.
	play.keys(&p, "0*")
	play.assert_cursor(t, &p, 0, 8)
	play.keys(&p, "*")
	play.assert_cursor(t, &p, 0, 16)
	play.keys(&p, "#")
	play.assert_cursor(t, &p, 0, 8)

	// Escape abandons a search without moving.
	play.keys(&p, "/")
	play.keys(&p, "bar")
	play.chord(&p, "escape")
	play.assert_cursor(t, &p, 0, 8)
	play.assert_mode(t, &p, .Normal)
	// An operator takes a search as its motion.
	play.keys(&p, "0d")
	play.keys(&p, "/")
	play.keys(&p, "bar")
	play.chord(&p, "enter")
	play.assert_buffer_text(t, &p, "bar foo baz foo")
}

@(test)
play_vim_big_word_paragraph_and_screen_motions :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "j")
	play.keys(&p, "W")
	play.assert_cursor(t, &p, 1, 2)
	play.keys(&p, "W")
	play.assert_cursor(t, &p, 1, 10)
	play.keys(&p, "B")
	play.assert_cursor(t, &p, 1, 2)
	play.keys(&p, "E")
	play.assert_cursor(t, &p, 1, 8)

	play.keys(&p, "gg}")
	play.assert_cursor(t, &p, 2, 0)
	play.keys(&p, "G{")
	play.assert_cursor(t, &p, 2, 0)
	play.keys(&p, "gg")

	play.keys(&p, "L")
	play.assert_cursor(t, &p, 3, 0)
	play.keys(&p, "H")
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "M")
	play.assert_cursor(t, &p, 1, 2)
	play.chord(&p, "ctrl+f")
	play.assert_cursor(t, &p, 3, 2)
	play.chord(&p, "ctrl+b")
	play.assert_cursor(t, &p, 0, 2)
	play.chord(&p, "ctrl+d")
	play.assert_cursor(t, &p, 3, 2)
	play.chord(&p, "ctrl+u")
	play.assert_cursor(t, &p, 0, 2)
}

@(test)
play_vim_match_pair_and_sentences :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_text(t, &p, "f(a[1], (b))")
	if !ok {
		play.close(&p)
		return
	}
	play.keys(&p, "%")
	play.assert_cursor(t, &p, 0, 11)
	play.keys(&p, "%")
	play.assert_cursor(t, &p, 0, 1)
	// The first bracket at or after the cursor is used.
	play.keys(&p, "0l%")
	play.assert_cursor(t, &p, 0, 11)
	play.keys(&p, "0ld%")
	play.assert_buffer_text(t, &p, "f")
	play.assert_cursor(t, &p, 0, 0)
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, "f(a[1], (b))")
	play.keys(&p, "0fb")
	play.assert_cursor(t, &p, 0, 9)
	play.keys(&p, "l%")
	play.assert_cursor(t, &p, 0, 8)
	play.close(&p)

	q: play.Play
	ok2 := open_text(t, &q, "One. Two three. Four")
	defer play.close(&q)
	if !ok2 {
		return
	}
	play.keys(&q, ")")
	play.assert_cursor(t, &q, 0, 5)
	play.keys(&q, ")")
	play.assert_cursor(t, &q, 0, 16)
	play.keys(&q, "(")
	play.assert_cursor(t, &q, 0, 5)
	play.keys(&q, "l(")
	play.assert_cursor(t, &q, 0, 5)
}

@(test)
play_vim_visual_yank_put_and_modes :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "vey")
	play.assert_mode(t, &p, .Normal)
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "$p")
	play.assert_buffer_slice(t, &p, 0, 16, "hello worldhello")
	undo_home(&p, "u")

	// `p` over a selection replaces it with the register.
	play.keys(&p, "vey")
	play.keys(&p, "wvep")
	play.assert_buffer_slice(t, &p, 0, 12, "hello hello\n")
	play.assert_mode(t, &p, .Normal)
	// ...and the replaced text becomes the register.
	play.keys(&p, "$p")
	play.assert_buffer_slice(t, &p, 0, 16, "hello helloworld")
	undo_home(&p, "uu")
	play.assert_buffer_text(t, &p, SAMPLE)

	play.keys(&p, "vlo")
	play.assert_cursor(t, &p, 0, 0)
	play.assert_selection(t, &p, 0, 2, "he")
	play.chord(&p, "escape")

	// Line-wise Visual.
	play.keys(&p, "V")
	play.assert_mode(t, &p, .Visual)
	play.assert_selection(t, &p, 0, 12, "hello world\n")
	play.keys(&p, "j")
	play.assert_selection(t, &p, 0, 26, "hello world\n  foo.bar baz\n")
	play.keys(&p, "d")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "\nlast line")
	undo_home(&p, "u")
	play.keys(&p, "Vy")
	play.keys(&p, "jp")
	play.assert_buffer_slice(t, &p, 0, 38, "hello world\n  foo.bar baz\nhello world\n")
	undo_home(&p, "u")
	// `V` again leaves Visual mode; `v` switches flavour.
	play.keys(&p, "VV")
	play.assert_mode(t, &p, .Normal)
	play.keys(&p, "Vv")
	play.assert_mode(t, &p, .Visual)
	play.assert_selection(t, &p, 0, 1, "h")
	play.chord(&p, "escape")
	play.chord(&p, "ctrl+v")
	play.assert_mode(t, &p, .Visual)
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
	play.assert_no_selection(t, &p)
}

@(test)
play_vim_visual_edits :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "vec")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "X")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 8, "X world\n")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, SAMPLE)

	play.keys(&p, "veU")
	play.assert_buffer_slice(t, &p, 0, 11, "HELLO world")
	play.assert_mode(t, &p, .Normal)
	play.keys(&p, "gg0veu")
	play.assert_buffer_slice(t, &p, 0, 11, "hello world")
	play.keys(&p, "gg0ve~")
	play.assert_buffer_slice(t, &p, 0, 11, "HELLO world")
	undo_home(&p, "uuu")
	play.assert_buffer_text(t, &p, SAMPLE)

	play.keys(&p, "v>")
	play.assert_buffer_slice(t, &p, 0, 12, "\thello world")
	play.keys(&p, "v<")
	play.assert_buffer_slice(t, &p, 0, 11, "hello world")
	undo_home(&p, "uu")

	play.keys(&p, "vlrx")
	play.assert_buffer_slice(t, &p, 0, 11, "xxllo world")
	undo_home(&p, "u")

	play.keys(&p, "vjgJ")
	play.assert_buffer_slice(t, &p, 0, 24, "hello world foo.bar baz\n")
	undo_home(&p, "u")

	play.keys(&p, "VJ")
	play.assert_buffer_slice(t, &p, 0, 26, "  foo.bar baz\nhello world\n")
	play.assert_mode(t, &p, .Visual)
	play.keys(&p, "K")
	play.assert_buffer_slice(t, &p, 0, 26, "hello world\n  foo.bar baz\n")
	play.chord(&p, "escape")
	undo_home(&p, "uu")

	play.keys(&p, "Vgc")
	play.assert_buffer_slice(t, &p, 0, 15, "// hello world\n")
	play.keys(&p, "Vgc")
	play.assert_buffer_slice(t, &p, 0, 12, "hello world\n")
	undo_home(&p, "uu")
	play.assert_buffer_text(t, &p, SAMPLE)

	// Text objects.
	play.keys(&p, "viw")
	play.assert_selection(t, &p, 0, 5, "hello")
	play.chord(&p, "escape")
	play.keys(&p, "gg0vaw")
	play.assert_selection(t, &p, 0, 6, "hello ")
	play.chord(&p, "escape")

	// Visual format with no Language Server leaves Visual mode without editing (see
	// play_format_operator_uses_language_server for the formatting itself).
	play.keys(&p, "gg0vl=")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, SAMPLE)
}

@(test)
play_vim_soft_commands :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_sample(t, &p)
	defer play.close(&p)
	if !ok {
		return
	}

	// Macros are soft no-ops that swallow the register name.
	play.keys(&p, "qa")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, SAMPLE)
	play.keys(&p, "@a")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, SAMPLE)
	// View-only commands do nothing to the text or cursor.
	play.keys(&p, "zz")
	play.keys(&p, "zt")
	play.keys(&p, "zb")
	play.assert_cursor(t, &p, 0, 0)
	// `gq` with no Language Server changes nothing.
	play.keys(&p, "gqj")
	play.assert_buffer_text(t, &p, SAMPLE)
	// `:` opens the command line (see ex_command_test.odin); Escape leaves it untouched.
	play.keys(&p, ":")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, SAMPLE)
}

// `^` goes to the first non-blank and `0` to column 0, as motions, in Visual and under
// operators (`d^` deletes back to the first non-blank only; `c^` changes the same span).
@(test)
play_vim_caret_first_non_blank :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_text(t, &p, "    foo bar\n\t  x\n   ")
	defer play.close(&p)
	if !ok {
		return
	}

	// Normal: `^` lands on 'f', `0` on column 0, and `^` from the left moves forward.
	play.keys(&p, "$^")
	play.assert_cursor(t, &p, 0, 4)
	play.keys(&p, "0")
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "^")
	play.assert_cursor(t, &p, 0, 4)
	// Mixed tab and space indent; an all-blank line lands on its last character.
	play.keys(&p, "j^")
	play.assert_cursor(t, &p, 1, 3)
	play.keys(&p, "j^")
	play.assert_cursor(t, &p, 2, 2)

	// Visual: `^` extends the selection back to the first non-blank, not column 0.
	play.keys(&p, "gg$v^")
	play.assert_mode(t, &p, .Visual)
	play.assert_cursor(t, &p, 0, 4)
	play.assert_selection(t, &p, 4, 11, "foo bar")
	play.chord(&p, "escape")

	// `d^` from the end deletes back to 'f' only (exclusive: the last char stays).
	play.keys(&p, "$d^")
	play.assert_mode(t, &p, .Normal)
	play.assert_cursor(t, &p, 0, 4)
	play.assert_buffer_slice(t, &p, 0, 6, "    r\n")
	play.keys(&p, "u")
	play.assert_buffer_slice(t, &p, 0, 12, "    foo bar\n")

	// `c^` changes the same span and enters Insert at the first non-blank.
	play.keys(&p, "gg$c^")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "baz")
	play.chord(&p, "escape")
	play.assert_buffer_slice(t, &p, 0, 9, "    bazr\n")
}

// Marks belong to the Buffer they were set in. `'a` typed in another Buffer focuses the marked
// Buffer on the marked line; the mark keeps its line when lines are opened above it; an operator
// cannot reach into another Buffer; and closing the marked Buffer makes `'a` a no-op.
@(test)
play_vim_marks_jump_across_buffers :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)
	if !ok {
		return
	}
	B_TEXT :: "alpha\nbeta\ngamma\ndelta\nepsilon\n"
	a_path, a_ok := play.write_fixture("marks_across_a.txt", "one\ntwo\n  three\nfour\n")
	b_path, b_ok := play.write_fixture("marks_across_b.txt", B_TEXT)
	defer {
		play.remove_fixture(a_path)
		play.remove_fixture(b_path)
		delete(a_path)
		delete(b_path)
	}
	testing.expect(t, a_ok && b_ok, "fixtures should be written")
	if !a_ok || !b_ok {
		return
	}

	// `ma` on line 2 of A, at the end of "  three".
	testing.expect(t, play.open_file(&p, a_path), "A should open")
	play.keys(&p, "gg0jj$ma")
	play.assert_cursor(t, &p, 2, 6)

	// From B, `'a` returns to A on the marked line's first non-blank; `` `a `` to the exact spot.
	testing.expect(t, play.open_file(&p, b_path), "B should open")
	play.keys(&p, "G")
	play.keys(&p, "'a")
	play.assert_focus_file(t, &p, a_path)
	play.assert_cursor(t, &p, 2, 2)
	play.open_file(&p, b_path)
	play.keys(&p, "`a")
	play.assert_focus_file(t, &p, a_path)
	play.assert_cursor(t, &p, 2, 6)

	// A line opened above the mark pushes it down with its text (Rust's fixed point would not).
	play.keys(&p, "ggO")
	play.type_text(&p, "zero")
	play.chord(&p, "escape")
	play.open_file(&p, b_path)
	play.keys(&p, "'a")
	play.assert_focus_file(t, &p, a_path)
	play.assert_cursor(t, &p, 3, 2)
	// Deleting the line above pulls it back up.
	play.keys(&p, "ggdd")
	play.keys(&p, "G`a")
	play.assert_cursor(t, &p, 2, 6)

	// An operator over a mark in another Buffer is cancelled: B stays focused and unchanged.
	play.open_file(&p, b_path)
	play.keys(&p, "gg")
	play.keys(&p, "d'a")
	play.assert_focus_file(t, &p, b_path)
	play.assert_buffer_text(t, &p, B_TEXT)
	// So is a Visual selection: B stays focused, still selecting.
	play.keys(&p, "v'a")
	play.assert_focus_file(t, &p, b_path)
	play.assert_mode(t, &p, .Visual)
	play.chord(&p, "escape")

	// Setting the same name in B moves the mark there.
	play.keys(&p, "jmaG'a")
	play.assert_focus_file(t, &p, b_path)
	play.assert_cursor(t, &p, 1, 0)

	// Put it back in A, then close A: `'a` from B does nothing.
	play.open_file(&p, a_path)
	play.keys(&p, "ma")
	play.chord(&p, "ctrl+s")
	play.chord(&p, "space")
	play.keys(&p, "bd")
	play.assert_no_buffer_named(t, &p, "marks_across_a.txt")
	play.open_file(&p, b_path)
	play.keys(&p, "ggjj")
	play.keys(&p, "'a")
	play.assert_focus_file(t, &p, b_path)
	play.assert_cursor(t, &p, 2, 0)
}

// A mark keeps its exact place through edits inside its line (`r`, `~`, `cw`), comes back on
// undo, stays on its line when that line is split after it, and moves down when a line is opened
// above it, even an empty one. `'`/`` ` `` are motions in Visual mode too.
@(test)
play_vim_marks_keep_their_place_through_edits :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_text(t, &p, "hello world\n  foo bar\n")
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "jwma")
	play.assert_cursor(t, &p, 1, 2)
	play.keys(&p, "rXgg`a")
	play.assert_cursor(t, &p, 1, 2)
	play.keys(&p, "~gg`a")
	play.assert_cursor(t, &p, 1, 2)
	play.keys(&p, "cw")
	play.type_text(&p, "quux")
	play.chord(&p, "escape")
	play.keys(&p, "gg`a")
	play.assert_cursor(t, &p, 1, 2)
	play.assert_buffer_text(t, &p, "hello world\n  quux bar\n")
	play.keys(&p, "uuugg`a")
	play.assert_buffer_text(t, &p, "hello world\n  foo bar\n")
	play.assert_cursor(t, &p, 1, 2)

	// A mark on an empty line stays there when the line is split.
	play.keys(&p, "ggdG")
	play.keys(&p, "i")
	play.type_text(&p, "one")
	play.chord(&p, "enter")
	play.chord(&p, "enter")
	play.type_text(&p, "three")
	play.chord(&p, "escape")
	play.keys(&p, "ggjma")
	play.keys(&p, "A")
	play.type_text(&p, "x")
	play.chord(&p, "enter")
	play.type_text(&p, "y")
	play.chord(&p, "escape")
	play.keys(&p, "gg'a")
	play.assert_buffer_text(t, &p, "one\nx\ny\nthree")
	play.assert_cursor(t, &p, 1, 0)
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "one\n\nthree")

	// Deleting the line above pulls it up; undo puts it back.
	play.keys(&p, "ggdd")
	play.keys(&p, "G'a")
	play.assert_cursor(t, &p, 0, 0)
	play.keys(&p, "uG'a")
	play.assert_buffer_text(t, &p, "one\n\nthree")
	play.assert_cursor(t, &p, 1, 0)

	// `O` on the empty marked line pushes the mark down with it.
	play.keys(&p, "O")
	play.type_text(&p, "new")
	play.chord(&p, "escape")
	play.keys(&p, "gg'a")
	play.assert_buffer_text(t, &p, "one\nnew\n\nthree")
	play.assert_cursor(t, &p, 2, 0)

	// Visual mode: `` `a `` extends the selection to the mark, and an operator acts on it.
	play.keys(&p, "ggV`a")
	play.assert_mode(t, &p, .Visual)
	play.assert_cursor(t, &p, 2, 0)
	play.keys(&p, "d")
	play.assert_buffer_text(t, &p, "three")
}

// `ip`/`ap` are linewise: `yip` yanks whole lines, `dap` takes the trailing blank lines (or the
// leading ones for the last paragraph), a count covers several paragraphs, `vip` selects lines.
@(test)
play_vim_paragraph_objects :: proc(t: ^testing.T) {
	TEXT :: "p1a\np1b\n\np2\n\np3a\np3b\n\np4"
	p: play.Play
	ok := open_text(t, &p, TEXT)
	defer play.close(&p)
	if !ok {
		return
	}

	// vip selects the paragraph's lines; d removes them.
	play.keys(&p, "vipd")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "\np2\n\np3a\np3b\n\np4")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, TEXT)

	// yip yanks linewise: p at the end puts the two lines below the last one.
	play.keys(&p, "jyip")
	play.assert_buffer_text(t, &p, TEXT)
	play.keys(&p, "Gp")
	play.assert_buffer_text(t, &p, "p1a\np1b\n\np2\n\np3a\np3b\n\np4\np1a\np1b")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, TEXT)

	// dap removes the paragraph and its trailing blank line.
	play.keys(&p, "dap")
	play.assert_buffer_text(t, &p, "p2\n\np3a\np3b\n\np4")
	undo_home(&p, "u")

	// d2ap removes two paragraphs with their blank lines.
	play.keys(&p, "jd2ap")
	play.assert_buffer_text(t, &p, "p3a\np3b\n\np4")

	// cip empties the paragraph's lines into one line and enters Insert.
	play.keys(&p, "jcip")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "X")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "X\n\np4")

	// The last paragraph has no blank line after it, so dap takes the one before it.
	play.keys(&p, "Gdap")
	play.assert_buffer_text(t, &p, "X")
}

// `is`/`as`: the sentence under the cursor, with `as` taking its trailing spaces (or the
// leading ones at the end of a line); a count covers several sentences.
@(test)
play_vim_sentence_objects :: proc(t: ^testing.T) {
	TEXT :: "One two. Three four! Five six?"
	p: play.Play
	ok := open_text(t, &p, TEXT)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "fTcis")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "X")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "One two. X Five six?")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, TEXT)

	play.keys(&p, "d2as")
	play.assert_buffer_text(t, &p, "Five six?")
	undo_home(&p, "u")

	play.keys(&p, "fTdas")
	play.assert_buffer_text(t, &p, "One two. Five six?")

	// vas on the last sentence takes the space before it.
	play.keys(&p, "fFvasd")
	play.assert_buffer_text(t, &p, "One two.")
}

// `it`/`at` work in any buffer (Rust only matched tags in html/xml/jsx/tsx): `dit` empties the
// element, `dat` removes it, `cit` on an empty element types inside it, `vit` selects the
// contents, and `d2it` reaches the element around the innermost one.
@(test)
play_vim_tag_objects :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_text(t, &p, "<a>x</a>")
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "fxdit")
	play.assert_buffer_text(t, &p, "<a></a>")
	play.keys(&p, "cit")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "y")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "<a>y</a>")
	play.keys(&p, "dat")
	play.assert_buffer_text(t, &p, "")

	play.keys(&p, "i")
	play.type_text(&p, "<div><b>bold</b> tail</div>")
	play.chord(&p, "escape")
	play.keys(&p, "0fovitd")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "<div><b></b> tail</div>")
	undo_home(&p, "u")
	play.keys(&p, "fod2it")
	play.assert_buffer_text(t, &p, "<div></div>")
}

// `it` on an element that spans lines is exactly the bytes between the tags, with an operator
// and in Visual mode alike: `dit` and `vitd` both leave "<div></div>", and so does `d2it` for
// the outer element. A void `<br>` and a `List<T>` before the cursor are not taken as enclosing.
@(test)
play_vim_tag_objects_multiline :: proc(t: ^testing.T) {
	TEXT :: "<div>\nfoo\n</div>"
	p: play.Play
	ok := open_text(t, &p, TEXT)
	defer play.close(&p)
	if !ok {
		return
	}

	play.keys(&p, "jdit")
	play.assert_buffer_text(t, &p, "<div></div>")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, TEXT)
	play.keys(&p, "jvitd")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_text(t, &p, "<div></div>")
	undo_home(&p, "u")

	// The cursor on the closing tag counts as inside the element.
	play.keys(&p, "Gdat")
	play.assert_buffer_text(t, &p, "")

	play.keys(&p, "i")
	play.type_text(&p, "<ul>\n<li>one</li>\n<li><br>List<T> x</li>\n</ul>")
	play.chord(&p, "escape")
	play.keys(&p, "gg0jjfxd2it")
	play.assert_buffer_text(t, &p, "<ul></ul>")
	undo_home(&p, "u")
	play.keys(&p, "jjfxdit")
	play.assert_buffer_text(t, &p, "<ul>\n<li>one</li>\n<li></li>\n</ul>")
}

// `as` takes a line break after the sentence (as Rust does), but never a blank line between
// paragraphs; with no white space after it, it takes the white space before.
@(test)
play_vim_sentence_object_line_breaks :: proc(t: ^testing.T) {
	p: play.Play
	ok := open_text(t, &p, "One.\nTwo.")
	defer play.close(&p)
	if !ok {
		return
	}
	play.keys(&p, "das")
	play.assert_buffer_text(t, &p, "Two.")
	play.keys(&p, "u")

	play.keys(&p, "ggdG")
	play.keys(&p, "i")
	play.type_text(&p, "A.\n\nB.")
	play.chord(&p, "escape")
	play.keys(&p, "Gdas")
	play.assert_buffer_text(t, &p, "A.\n\n")
	undo_home(&p, "u")
	play.keys(&p, "das")
	play.assert_buffer_text(t, &p, "\n\nB.")
}

// Word objects take a count, as in Vim: `iw` counts words and the white space between them as
// units, `aw` counts words with their trailing white space.
@(test)
play_vim_word_objects_count :: proc(t: ^testing.T) {
	TEXT :: "one two three four"
	p: play.Play
	ok := open_text(t, &p, TEXT)
	defer play.close(&p)
	if !ok {
		return
	}
	play.keys(&p, "d3iw")
	play.assert_buffer_text(t, &p, " three four")
	undo_home(&p, "u")
	play.keys(&p, "d2aw")
	play.assert_buffer_text(t, &p, "three four")
	undo_home(&p, "u")
	play.keys(&p, "2daw")
	play.assert_buffer_text(t, &p, "three four")
	undo_home(&p, "u")
	// Last words with nothing after them: aw takes the space before.
	play.keys(&p, "wwd2aw")
	play.assert_buffer_text(t, &p, "one two")
	undo_home(&p, "u")
	play.keys(&p, "wv2iwd")
	play.assert_buffer_text(t, &p, "one three four")
	undo_home(&p, "u")
	play.assert_buffer_text(t, &p, TEXT)
}

// Ctrl+V / Ctrl+Shift+V paste the clipboard into the `:` line and the inline `/` prompt; the
// prompt stays open and Enter runs it. Only the first line of a multi-line copy goes in.
@(test)
play_vim_prompt_paste_clipboard :: proc(t: ^testing.T) {
	target, target_ok := play.write_fixture("prompt_paste_target.txt", "pasted target\n")
	testing.expect(t, target_ok, "fixture should be written")
	defer delete(target)

	p: play.Play
	ok := open_text(t, &p, "foo bar foo baz foo")
	defer play.close(&p)
	if !ok {
		return
	}
	prompt := proc(p: ^play.Play) -> string {
		return string(p.app.editor.vim.search_input[:])
	}

	// `d/` + ctrl+v: the operator's inline prompt takes the clipboard (its trailing newline
	// dropped), stays open, and Enter runs the motion.
	play.set_fake_clipboard("baz\n")
	play.keys(&p, "d")
	play.keys(&p, "/")
	play.chord(&p, "ctrl+v")
	testing.expect_value(t, prompt(&p), "baz")
	testing.expect_value(t, p.app.editor.vim.pending_kind, editor.Pending_Kind.Search_Forward)
	play.chord(&p, "enter")
	play.assert_buffer_text(t, &p, "baz foo")

	// Visual `/` + ctrl+shift+v: appends to what was already typed; the selection grows to the
	// match.
	play.set_fake_clipboard("oo")
	play.keys(&p, "0v")
	play.keys(&p, "/")
	play.type_text(&p, "f")
	play.chord(&p, "ctrl+shift+v")
	testing.expect_value(t, prompt(&p), "foo")
	play.chord(&p, "enter")
	play.assert_mode(t, &p, .Visual)
	play.assert_cursor(t, &p, 0, 4)
	play.chord(&p, "escape")

	// `:e ` + ctrl+v: a two-line copy pastes only its first line; Enter opens that path.
	play.set_fake_clipboard(strings.concatenate({target, "\nsecond line"}, context.temp_allocator))
	play.keys(&p, ":")
	play.type_text(&p, "e ")
	play.chord(&p, "ctrl+v")
	testing.expect_value(t, prompt(&p), strings.concatenate({"e ", target}, context.temp_allocator))
	testing.expect_value(t, p.app.editor.vim.pending_kind, editor.Pending_Kind.Ex_Command)
	play.chord(&p, "enter")
	play.assert_focus_file(t, &p, target)
	play.assert_buffer_text(t, &p, "pasted target\n")
}
