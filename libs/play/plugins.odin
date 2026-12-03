package play

import "core:testing"
import "libs:app"
import "libs:editor"
import "libs:model"

// Play helpers for the remaining Builtin Plugins: snippets, multicursor, pane, help, compile,
// rainbow_parens, show_paren, markdown_pretty and undotree.

// Accepts the offered Snippet at `index` and runs one frame. False when it is not offered.
accept_snippet :: proc(p: ^Play, index: int) -> bool {
	return editor.accept_snippet(&p.app.editor, index) && app.frame(p.app)
}

assert_snippet_offered :: proc(t: ^testing.T, p: ^Play, index: int, name: string, loc := #caller_location) {
	matches := editor.snippet_matches(&p.app.editor)
	if index < 0 || index >= len(matches) {
		testing.expectf(t, false, "Snippet %d should be offered (%d offered)", index, len(matches), loc = loc)
		return
	}
	actual := string(matches[index].name)
	testing.expectf(t, actual == name, "offered Snippet %d: expected %q, got %q", index, name, actual, loc = loc)
}

assert_snippet_not_offered :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	matches := editor.snippet_matches(&p.app.editor)
	testing.expectf(t, len(matches) == 0, "no Snippet should be offered, got %d", len(matches), loc = loc)
}

assert_snippet_mode :: proc(t: ^testing.T, p: ^Play, active: bool, loc := #caller_location) {
	actual := editor.snippet_mode_active(&p.app.editor)
	testing.expectf(t, actual == active, "Snippet Mode: expected %v, got %v", active, actual, loc = loc)
}

assert_insert_point_count :: proc(t: ^testing.T, p: ^Play, expected: int, loc := #caller_location) {
	actual := editor.insert_point_count(&p.app.editor)
	testing.expectf(t, actual == expected, "Insert Points: expected %d, got %d", expected, actual, loc = loc)
}

assert_pane_layout :: proc(
	t: ^testing.T,
	p: ^Play,
	count, active: int,
	orientation: model.Split_Orientation,
	loc := #caller_location,
) {
	actual_count := editor.pane_count(&p.app.editor)
	actual_active := editor.pane_active_index(&p.app.editor)
	actual_orientation := editor.pane_split_orientation(&p.app.editor)
	testing.expectf(t, actual_count == count, "pane count: expected %d, got %d", count, actual_count, loc = loc)
	testing.expectf(t, actual_active == active, "active pane: expected %d, got %d", active, actual_active, loc = loc)
	testing.expectf(
		t,
		actual_orientation == orientation,
		"split orientation: expected %v, got %v",
		orientation,
		actual_orientation,
		loc = loc,
	)
}

// Asserts the name of the Buffer shown in Pane `index`.
assert_pane_buffer :: proc(t: ^testing.T, p: ^Play, index: int, name: string, loc := #caller_location) {
	actual := editor.pane_buffer_name(&p.app.editor, index)
	testing.expectf(t, actual == name, "pane %d Buffer: expected %q, got %q", index, name, actual, loc = loc)
}

// Asserts the help Buffer is showing in the focused Popup.
assert_help_popup :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, editor.popup_focused(&p.app.editor), "Popup should be focused", loc = loc)
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "the help Buffer should be focused", loc = loc)
	if focused != nil {
		testing.expect(t, focused.kind == .Help, "focused Buffer should be the help Buffer", loc = loc)
	}
}

assert_popup_closed :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, !editor.popup_focused(&p.app.editor), "Popup should not be focused", loc = loc)
}

assert_rainbow_parens :: proc(t: ^testing.T, p: ^Play, enabled: bool, loc := #caller_location) {
	actual := editor.rainbow_parens_enabled(&p.app.editor)
	testing.expectf(t, actual == enabled, "rainbow_parens enabled: expected %v, got %v", enabled, actual, loc = loc)
}

// Asserts the nesting depth rainbow_parens gives the delimiter at `offset`.
assert_rainbow_depth :: proc(t: ^testing.T, p: ^Play, offset, depth: int, loc := #caller_location) {
	actual, ok := editor.rainbow_depth(&p.app.editor, offset)
	testing.expectf(t, ok, "offset %d should have a rainbow depth", offset, loc = loc)
	testing.expectf(t, actual == depth, "rainbow depth at %d: expected %d, got %d", offset, depth, actual, loc = loc)
}

assert_no_rainbow_depth :: proc(t: ^testing.T, p: ^Play, offset: int, loc := #caller_location) {
	_, ok := editor.rainbow_depth(&p.app.editor, offset)
	testing.expectf(t, !ok, "offset %d should have no rainbow depth", offset, loc = loc)
}

assert_show_paren :: proc(t: ^testing.T, p: ^Play, enabled: bool, loc := #caller_location) {
	actual := editor.show_paren_enabled(&p.app.editor)
	testing.expectf(t, actual == enabled, "show_paren enabled: expected %v, got %v", enabled, actual, loc = loc)
}

// Asserts show_paren links the delimiter at `at` to the one at `partner`.
assert_paren_match :: proc(t: ^testing.T, p: ^Play, at, partner: int, loc := #caller_location) {
	match := editor.show_paren_match(&p.app.editor)
	testing.expectf(t, match.state == .Match, "show_paren state: expected Match, got %v", match.state, loc = loc)
	testing.expectf(
		t,
		match.at == at && match.partner == partner,
		"show_paren pair: expected %d <-> %d, got %d <-> %d",
		at,
		partner,
		match.at,
		match.partner,
		loc = loc,
	)
}

assert_paren_state :: proc(t: ^testing.T, p: ^Play, expected: editor.Paren_Match_State, loc := #caller_location) {
	actual := editor.show_paren_match(&p.app.editor).state
	testing.expectf(t, actual == expected, "show_paren state: expected %v, got %v", expected, actual, loc = loc)
}

assert_markdown_pretty :: proc(t: ^testing.T, p: ^Play, enabled: bool, loc := #caller_location) {
	actual := editor.markdown_pretty_enabled(&p.app.editor)
	testing.expectf(t, actual == enabled, "markdown_pretty enabled: expected %v, got %v", enabled, actual, loc = loc)
}