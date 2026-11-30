package plays

import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:play"

// Build output locations become quickfix entries (rustc, odin, msvc and gcc shapes); locations
// whose files do not exist are ignored.
@(test)
play_compile_output_fills_quickfix :: proc(t: ^testing.T) {
	src, ok1 := play.write_fixture("cq_main.rs", "fn main() {}\n")
	other, ok2 := play.write_fixture("cq_lib.odin", "package x\n")
	testing.expect(t, ok1 && ok2, "fixtures should be written")
	defer delete(src)
	defer delete(other)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	dir := src[:strings.last_index_byte(src, '/')]
	output := strings.concatenate(
		{
			"   Compiling demo v0.1.0\n",
			"error[E0425]: cannot find value `x` in this scope\n",
			"  --> cq_main.rs:3:9\n",
			dir,
			"/cq_lib.odin(7:2) Error: Undeclared name: y\n",
			"cq_lib.odin(9,4): error C2065: 'z': undeclared identifier\n",
			"missing.c:1:1: error: nothing here\n",
			"see https://example.com:443/path for details\n",
		},
		context.temp_allocator,
	)
	count := editor.compile_errors_to_quickfix(&p.app.editor, output, dir)
	testing.expect_value(t, count, 3)
	entries := editor.quickfix_entries(&p.app.editor)
	if len(entries) == 3 {
		testing.expect_value(t, entries[0].line, 2)
		testing.expect_value(t, entries[0].col, 8)
		testing.expect(t, strings.has_prefix(entries[0].text, "error[E0425]"), "rustc message comes from the line above")
		testing.expect_value(t, entries[1].line, 6)
		testing.expect_value(t, entries[1].col, 1)
		testing.expect_value(t, entries[2].line, 8)
		testing.expect_value(t, entries[2].col, 3)
	}
}
