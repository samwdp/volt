package play

import "core:testing"
import "libs:editor"
import "libs:syntax"

// Language id the focused Buffer is bound to ("" when none).
language :: proc(p: ^Play) -> string {
	return editor.focused_language(&p.app.editor)
}

// True once tree-sitter has highlighted the focused Buffer.
highlight_active :: proc(p: ^Play) -> bool {
	return editor.focused_highlight_active(&p.app.editor)
}

// Theme token covering byte `offset` of the focused Buffer.
token_at :: proc(p: ^Play, offset: int) -> (token: string, ok: bool) {
	return editor.focused_token_at(&p.app.editor, offset)
}

// True when the tree-sitter runtime shared library loaded.
syntax_runtime_loaded :: proc(p: ^Play) -> bool {
	return syntax.runtime_loaded(&p.app.editor.syntax)
}

assert_language :: proc(t: ^testing.T, p: ^Play, expected: string, loc := #caller_location) {
	actual := language(p)
	testing.expectf(t, actual == expected, "language id: expected %q, got %q", expected, actual, loc = loc)
}

assert_highlight_active :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, highlight_active(p), "highlight should be active for the focused Buffer", loc = loc)
}

assert_highlight_inactive :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, !highlight_active(p), "highlight should not be active for the focused Buffer", loc = loc)
}

// Asserts byte `offset` of the focused Buffer is highlighted as theme token `expected`.
assert_token_at :: proc(t: ^testing.T, p: ^Play, offset: int, expected: string, loc := #caller_location) {
	actual, ok := token_at(p, offset)
	testing.expectf(t, ok, "offset %d should be highlighted", offset, loc = loc)
	testing.expectf(t, actual == expected, "token at %d: expected %q, got %q", offset, expected, actual, loc = loc)
}

// Asserts every highlight token of the focused Buffer resolves to a color in the active theme.
assert_theme_resolves :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(
		t,
		editor.focused_theme_resolves(&p.app.editor),
		"every highlight token should resolve in the active theme",
		loc = loc,
	)
}

// Asserts `token` resolves in the active theme to `color` (0xRRGGBBAA).
assert_theme_color :: proc(t: ^testing.T, p: ^Play, token: string, color: u32, loc := #caller_location) {
	actual, ok := editor.resolve_theme_token(&p.app.editor, token)
	testing.expectf(t, ok, "token %q should resolve in the active theme", token, loc = loc)
	testing.expectf(t, actual == color, "color of %q: expected %#08x, got %#08x", token, color, actual, loc = loc)
}
