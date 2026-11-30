package plays

import "core:testing"
import "libs:editor"
import "libs:play"

// `/` searches forward from the keyboard; `\` splits the Pane vertically, at most into two.
@(test)
play_slash_search_and_backslash_split :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("slash_split.txt", "alpha\nbeta gamma\nbeta again\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open file")
	play.frames(&p, 1)

	// `/` opens the search popup; typing lists the matching lines, nearest match selected.
	play.chord(&p, "/")
	testing.expect(t, editor.picker_open(&p.app.editor) && p.app.editor.picker.source == .Buffer_Search, "/ opens the search popup")
	play.type_text(&p, "beta")
	testing.expect_value(t, len(editor.picker_rows(&p.app.editor)), 2)
	play.chord(&p, "enter")
	testing.expect(t, !editor.picker_open(&p.app.editor), "enter closes the popup")
	play.assert_cursor(t, &p, 1, 0)
	play.keys(&p, "n")
	play.assert_cursor(t, &p, 2, 0)

	play.chord(&p, "\\")
	testing.expect_value(t, editor.pane_count(&p.app.editor), 2)
	// Two Panes at most: a second `\` changes nothing.
	play.chord(&p, "\\")
	testing.expect_value(t, editor.pane_count(&p.app.editor), 2)

	// `?` searches backward; Esc leaves the cursor alone.
	play.chord(&p, "?")
	play.type_text(&p, "alpha")
	play.chord(&p, "escape")
	play.assert_cursor(t, &p, 2, 0)
}

// Search ignores case unless the query has an uppercase letter (smartcase), and falls back to a
// fuzzy match within a line when nothing matches exactly. `/`, `n` and `*` share one matcher, so
// the popup lists exactly the stops `n` makes.
@(test)
play_search_ignores_case_and_falls_back_to_fuzzy :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture(
		"search_case_fuzzy.txt",
		"start\nFoo bar\nzip FOO\nfoo end\nthe handler runs\n",
	)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open file")
	play.frames(&p, 1)

	// `/foo` lists `Foo`, `FOO` and `foo`; Enter jumps to the nearest, `Foo` on line 2.
	play.chord(&p, "/")
	play.type_text(&p, "foo")
	testing.expect_value(t, len(editor.picker_rows(&p.app.editor)), 3)
	play.chord(&p, "enter")
	play.assert_cursor(t, &p, 1, 0)
	// `n` repeats without regard to case, and wraps.
	play.keys(&p, "n")
	play.assert_cursor(t, &p, 2, 4)
	play.keys(&p, "n")
	play.assert_cursor(t, &p, 3, 0)
	play.keys(&p, "N")
	play.assert_cursor(t, &p, 2, 4)
	play.keys(&p, "n")
	play.keys(&p, "n")
	play.assert_cursor(t, &p, 1, 0)

	// `*` on `Foo` also finds `FOO`, and the `n` after it does too.
	play.keys(&p, "*")
	play.assert_cursor(t, &p, 2, 4)
	play.keys(&p, "n")
	play.assert_cursor(t, &p, 3, 0)

	// Smartcase: an uppercase query matches case-sensitively, so `/FOO` lists one row.
	play.chord(&p, "/")
	play.type_text(&p, "FOO")
	testing.expect_value(t, len(editor.picker_rows(&p.app.editor)), 1)
	play.chord(&p, "enter")
	play.assert_cursor(t, &p, 2, 4)

	// No exact match: `hdlr` lists the fuzzy hit in `handler`, and Enter and `n` reach it.
	play.chord(&p, "/")
	play.type_text(&p, "hdlr")
	testing.expect_value(t, len(editor.picker_rows(&p.app.editor)), 1)
	play.chord(&p, "enter")
	play.assert_cursor(t, &p, 4, 4)
	play.keys(&p, "gg")
	play.keys(&p, "n")
	play.assert_cursor(t, &p, 4, 4)
}
