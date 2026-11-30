package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:play"

// Scrolled inside a Rust impl and fn, the context names both blocks, outermost first, with the
// line each one closes on; at the top of the file there is none.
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

	labels := make([dynamic]editor.Context_Label, context.temp_allocator)
	editor.syntax_context(&p.app.editor, b, 0, &labels)
	testing.expect_value(t, len(labels), 0)

	editor.syntax_context(&p.app.editor, b, 30, &labels)
	testing.expectf(t, len(labels) == 2, "two blocks: %v", labels[:])
	if len(labels) == 2 {
		testing.expectf(t, strings.has_suffix(labels[0].text, "impl Demo"), "outer: %q", labels[0].text)
		testing.expectf(t, strings.has_suffix(labels[1].text, "render(&self, value: usize)"), "inner: %q", labels[1].text)
		testing.expect_value(t, labels[1].start_line, 1)
		testing.expect_value(t, labels[1].end_line, 63)
		testing.expect_value(t, labels[0].end_line, 64)
	}
	// Drawing with the context on screen does not disturb the frame.
	b.scroll_line = 30
	play.frames(&p, 2)
}
