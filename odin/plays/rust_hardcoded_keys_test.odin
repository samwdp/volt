package plays

import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:play"

// Keys the Rust shell handled in code rather than through plugin bindings.
@(test)
play_rust_hardcoded_vim_keys :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("hardcoded_keys.txt", "alpha beta gamma\nsecond line\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open file")
	play.frames(&p, 1)

	// g~w toggles case over a motion; gUiw / guiw upper/lower a word.
	play.keys(&p, "g~w")
	play.flush_keys(&p)
	play.assert_buffer_slice(t, &p, 0, 6, "ALPHA ")
	play.keys(&p, "guiw")
	play.flush_keys(&p)
	play.assert_buffer_slice(t, &p, 0, 6, "alpha ")
	play.keys(&p, "gUiw")
	play.flush_keys(&p)
	play.assert_buffer_slice(t, &p, 0, 6, "ALPHA ")
	play.keys(&p, "u")
	play.keys(&p, "u")
	play.keys(&p, "u")
	play.assert_buffer_slice(t, &p, 0, 6, "alpha ")

	// ge: back to the end of the previous word.
	play.keys(&p, "0ww")
	play.keys(&p, "ge")
	play.flush_keys(&p)
	play.assert_cursor(t, &p, 0, 9)

	// gv reselects the last Visual selection.
	play.keys(&p, "0vl")
	play.chord(&p, "escape")
	play.keys(&p, "j")
	play.keys(&p, "gv")
	play.flush_keys(&p)
	testing.expect(t, editor.mode(&p.app.editor) == .Visual, "gv restores Visual mode")
	play.assert_cursor(t, &p, 0, 1)
	play.chord(&p, "escape")
}

// Window keys: F2 splits, Tab in Normal mode cycles Panes, ctrl+q asks to quit.
@(test)
play_rust_hardcoded_window_keys :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("hardcoded_window.txt", "alpha\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open file")
	play.chord(&p, "f2")
	testing.expect_value(t, editor.pane_count(&p.app.editor), 2)
	active := editor.pane_active_index(&p.app.editor)
	play.chord(&p, "tab")
	testing.expect(t, editor.pane_active_index(&p.app.editor) != active, "tab cycles the focused Pane")
	play.chord(&p, "ctrl+q")
	testing.expect(t, !p.app.shell.running, "ctrl+q quits")
}

// Tab on the `:` line completes the command name and cycles; Shift+Tab goes back.
@(test)
play_ex_line_tab_completion :: proc(t: ^testing.T) {
	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	play.keys(&p, ":")
	play.type_text(&p, "vsp")
	play.chord(&p, "tab")
	prompt, _ := editor.vim_pending_prompt(&p.app.editor)
	testing.expect_value(t, prompt, ":vsplit")
	play.chord(&p, "enter")
	testing.expect_value(t, editor.pane_count(&p.app.editor), 2)

	play.keys(&p, ":")
	play.type_text(&p, "w")
	play.chord(&p, "tab")
	first, _ := editor.vim_pending_prompt(&p.app.editor)
	first = strings.clone(first, context.temp_allocator)
	play.chord(&p, "tab")
	second, _ := editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, first != second, "a second Tab moves to the next match")
	play.chord(&p, "shift+tab")
	back, _ := editor.vim_pending_prompt(&p.app.editor)
	testing.expect_value(t, back, first)
	play.chord(&p, "escape")
}
