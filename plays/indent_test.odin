package plays

import "core:testing"
import "libs:app"
import "libs:editor"
import "libs:play"

// Auto-indent, Tab and `o` follow the Buffer's indent unit; `gcc` toggles the language comment.
@(test)
play_indent_and_comments :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("indent.rs", "fn main() {}\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "fixture should open")
	testing.expect_value(t, editor.focused_buffer(&p.app.editor).language, "rust")

	// Enter between `{` and `}` opens an indented line and moves `}` below it.
	play.keys(&p, "f{a")
	play.chord(&p, "enter")
	play.type_text(&p, "let x = 1;")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "fn main() {\n    let x = 1;\n}\n")

	// `o` keeps the indentation; Tab inserts one unit.
	play.keys(&p, "o")
	play.chord(&p, "tab")
	play.type_text(&p, "y")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "fn main() {\n    let x = 1;\n        y\n}\n")

	// gcc comments the line with the language token; again uncomments.
	play.keys(&p, "gcc")
	play.assert_buffer_text(t, &p, "fn main() {\n    let x = 1;\n        // y\n}\n")
	play.keys(&p, "gcc")
	play.assert_buffer_text(t, &p, "fn main() {\n    let x = 1;\n        y\n}\n")

	// Real typing pauses after `g` (> ambiguous 250ms). Prefix must survive so `gcc` still runs.
	play.chord(&p, "g")
	for _ in 0 ..< 20 {
		editor.tick_key_sequence(&p.app.editor, 16)
		testing.expect(t, app.frame(p.app), "frame during g-prefix pause")
	}
	play.keys(&p, "cc")
	play.assert_buffer_text(t, &p, "fn main() {\n    let x = 1;\n        // y\n}\n")
	play.keys(&p, "gcc")
	play.assert_buffer_text(t, &p, "fn main() {\n    let x = 1;\n        y\n}\n")

	// Visual `gc` comments the selected lines with the language token.
	play.keys(&p, "kVgc")
	play.assert_buffer_text(t, &p, "fn main() {\n    // let x = 1;\n        y\n}\n")
	play.keys(&p, "Vgc")
	play.assert_buffer_text(t, &p, "fn main() {\n    let x = 1;\n        y\n}\n")

	// A tab-indented file keeps tabs even though the config says spaces for rust.
	tabbed, tab_ok := play.write_fixture("tabbed.rs", "fn a() {\n\tb();\n}\n")
	testing.expect(t, tab_ok, "fixture should be written")
	defer delete(tabbed)
	testing.expect(t, play.open_file(&p, tabbed), "tabbed fixture should open")
	play.keys(&p, "j")
	play.keys(&p, "o")
	play.type_text(&p, "c();")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "fn a() {\n\tb();\n\tc();\n}\n")
}

// Electric closers: `}` / `]` typed as a line's first non-blank character move that line to the
// indentation of its matching opener's line. One undo step with the typed text; `.` repeats it.
@(test)
play_electric_closer_reindents_line :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("electric.rs", "x\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "fixture should open")

	// Insert: Enter after `x` keeps four spaces; `}` then dedents to the `fn a() {` line.
	play.keys(&p, "O")
	play.type_text(&p, "fn a() {")
	play.chord(&p, "enter")
	play.type_text(&p, "x")
	play.chord(&p, "enter")
	play.assert_buffer_text(t, &p, "fn a() {\n    x\n    \nx\n")
	play.type_text(&p, "}")
	play.assert_buffer_text(t, &p, "fn a() {\n    x\n}\nx\n")
	play.assert_cursor(t, &p, 2, 1)
	// A closer that is not the first non-blank is left alone.
	play.chord(&p, "enter")
	play.type_text(&p, "    let v = [1, 2")
	play.type_text(&p, "]")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "fn a() {\n    x\n}\n    let v = [1, 2]\nx\n")
	// The whole Insert session, re-indent included, is one undo step.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "x\n")

	// Replace mode with `]`, then `.` repeats it (re-indent and all) on another line.
	nested, nested_ok := play.write_fixture(
		"electric_nested.rs",
		"fn b() {\n    let v = [\n        1,\n            q\n    let w = [\n        2,\n  q\n}\n",
	)
	testing.expect(t, nested_ok, "fixture should be written")
	defer delete(nested)
	testing.expect(t, play.open_file(&p, nested), "nested fixture should open")
	play.keys(&p, "jjj^R")
	play.type_text(&p, "]")
	play.chord(&p, "escape")
	play.assert_buffer_text(
		t,
		&p,
		"fn b() {\n    let v = [\n        1,\n    ]\n    let w = [\n        2,\n  q\n}\n",
	)
	play.keys(&p, "jjj^.")
	play.assert_buffer_text(
		t,
		&p,
		"fn b() {\n    let v = [\n        1,\n    ]\n    let w = [\n        2,\n    ]\n}\n",
	)
	play.keys(&p, "u")
	play.assert_buffer_text(
		t,
		&p,
		"fn b() {\n    let v = [\n        1,\n    ]\n    let w = [\n        2,\n  q\n}\n",
	)
}
