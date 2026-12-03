package play

import "core:testing"
import "libs:editor"

// Asserts Multicursor Mode is active with `count` linked cursors.
assert_multicursor :: proc(t: ^testing.T, p: ^Play, count: int, loc := #caller_location) {
	testing.expect(t, editor.multicursor_active(&p.app.editor), "Multicursor Mode should be active", loc = loc)
	actual := editor.multicursor_count(&p.app.editor)
	testing.expectf(t, actual == count, "multicursor count: expected %d, got %d", count, actual, loc = loc)
}

assert_multicursor_inactive :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, !editor.multicursor_active(&p.app.editor), "Multicursor Mode should be inactive", loc = loc)
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 0, loc = loc)
}

assert_multicursor_needle :: proc(t: ^testing.T, p: ^Play, needle: string, loc := #caller_location) {
	actual := editor.multicursor_needle(&p.app.editor)
	testing.expectf(t, actual == needle, "multicursor needle: expected %q, got %q", needle, actual, loc = loc)
}
