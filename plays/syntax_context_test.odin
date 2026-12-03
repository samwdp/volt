package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "libs:buffer"
import "libs:editor"
import "libs:play"

// Cursor deep inside a Rust impl/fn with the header scrolled away: sticky context names both
// blocks from the cursor ancestors. At the file top with the cursor on line 0 there is none.
@(test)
play_syntax_context_names_scrolled_blocks :: proc(t: ^testing.T) {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, "impl Demo {\n    pub fn render(&self, value: usize) -> usize {\n")
	for i in 0 ..< 60 {
		fmt.sbprintf(&sb, "        let v%d = value + %d;\n", i, i)
	}
	strings.write_string(&sb, "        value\n    }\n}\n")
	path, fixture_ok := play.write_fixture("context.rs", strings.to_string(sb))
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open the file")
	play.assert_highlight_active(t, &p)
	b := editor.focused_buffer(&p.app.editor)

	// Cursor on line 0: no sticky header when the viewport top is 0.
	labels := make([dynamic]editor.Context_Label, context.temp_allocator)
	editor.syntax_context(&p.app.editor, b, 0, &labels)
	testing.expect_value(t, len(labels), 0)

	// Place the cursor inside the fn body, then ask for headers scrolled above line 30.
	at := buffer.offset_of_line(&b.text, 30)
	testing.expect(t, at >= 0, "line 30 exists")
	buffer.set_cursor(&b.text, at + 8)
	clear(&labels)
	editor.syntax_context(&p.app.editor, b, 30, &labels)
	testing.expectf(t, len(labels) == 2, "two blocks: %v", labels[:])
	if len(labels) == 2 {
		testing.expectf(t, strings.has_suffix(labels[0].text, "impl Demo"), "outer: %q", labels[0].text)
		testing.expectf(t, strings.has_suffix(labels[1].text, "render(&self, value: usize)"), "inner: %q", labels[1].text)
		testing.expect_value(t, labels[1].start_line, 1)
		testing.expect_value(t, labels[1].end_line, 63)
		testing.expect_value(t, labels[0].end_line, 64)
	}
	b.scroll_line = 30
	play.frames(&p, 2)
}

// Ghost text follows the cursor: inside a nested for/fn it labels those closings; move out and
// the for ghost drops.
@(test)
play_syntax_ghost_follows_cursor :: proc(t: ^testing.T) {
	src := "fn render() {\n    for item in items {\n        draw(item);\n    }\n}\n"
	path, fixture_ok := play.write_fixture("ghost.rs", src)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open the file")
	play.assert_highlight_active(t, &p)
	b := editor.focused_buffer(&p.app.editor)

	// Cursor on `draw(item);` — both for and fn enclose it.
	at := buffer.offset_of_line(&b.text, 2)
	buffer.set_cursor(&b.text, at + 8)
	ghosts := make([dynamic]editor.Context_Label, context.temp_allocator)
	editor.syntax_ghost_lines(&p.app.editor, b, &ghosts)
	testing.expectf(t, len(ghosts) == 2, "for + fn: %v", ghosts[:])
	if len(ghosts) >= 2 {
		testing.expect_value(t, ghosts[0].end_line, 3)
		testing.expectf(t, strings.contains(ghosts[0].text, "for item in items"), "for: %q", ghosts[0].text)
		testing.expect_value(t, ghosts[1].end_line, 4)
		testing.expectf(t, strings.contains(ghosts[1].text, "render()"), "fn: %q", ghosts[1].text)
	}

	// Cursor on the for's closing `}` — still both (end == cursor, block-like closing).
	at = buffer.offset_of_line(&b.text, 3)
	buffer.set_cursor(&b.text, at)
	clear(&ghosts)
	editor.syntax_ghost_lines(&p.app.editor, b, &ghosts)
	testing.expectf(t, len(ghosts) >= 1, "closing for: %v", ghosts[:])
	found_for := false
	for g in ghosts {
		if strings.contains(g.text, "for item in items") {
			found_for = true
			testing.expect_value(t, g.end_line, 3)
		}
	}
	testing.expect(t, found_for, "for ghost on its closing line")

	// Cursor after the whole fn — nothing encloses it.
	at = buffer.offset_of_line(&b.text, 5)
	if at < 0 {
		at = buffer.length(&b.text)
	}
	buffer.set_cursor(&b.text, min(at, buffer.length(&b.text)))
	clear(&ghosts)
	editor.syntax_ghost_lines(&p.app.editor, b, &ghosts)
	testing.expectf(t, len(ghosts) == 0, "outside: %v", ghosts[:])

	play.frames(&p, 2)
}

// Single-line / non-block contexts never ghost (Rust regression: use_declaration).
@(test)
play_syntax_ghost_skips_use_and_single_line :: proc(t: ^testing.T) {
	src := "pub use buffer_kinds::{\n    CALCULATOR,\n};\n"
	path, fixture_ok := play.write_fixture("ghost_use.rs", src)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open the file")
	play.assert_highlight_active(t, &p)
	b := editor.focused_buffer(&p.app.editor)

	at := buffer.offset_of_line(&b.text, 2)
	buffer.set_cursor(&b.text, at)
	ghosts := make([dynamic]editor.Context_Label, context.temp_allocator)
	editor.syntax_ghost_lines(&p.app.editor, b, &ghosts)
	testing.expectf(t, len(ghosts) == 0, "use_declaration is not block-like: %v", ghosts[:])
}
