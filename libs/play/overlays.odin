package play

import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:model"

// Play helpers for the autocomplete overlay, the hover panel and the calculator.

// Pumps frames until the autocomplete overlay is open, or `timeout` elapses.
wait_for_autocomplete :: proc(p: ^Play, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		if editor.autocomplete_open(&p.app.editor) {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

assert_autocomplete_closed :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, !editor.autocomplete_open(&p.app.editor), "autocomplete should be closed", loc = loc)
}

// Asserts the open overlay's visible match labels (in order) and the selected row.
assert_autocomplete :: proc(
	t: ^testing.T,
	p: ^Play,
	labels: []string,
	selected: int,
	loc := #caller_location,
) {
	e := &p.app.editor
	testing.expect(t, editor.autocomplete_open(e), "autocomplete should be open", loc = loc)
	testing.expectf(
		t,
		editor.autocomplete_match_count(e) == len(labels),
		"autocomplete match count: expected %d, got %d",
		len(labels),
		editor.autocomplete_match_count(e),
		loc = loc,
	)
	for label, i in labels {
		actual := editor.autocomplete_label(e, i)
		testing.expectf(t, actual == label, "autocomplete match %d: expected %q, got %q", i, label, actual, loc = loc)
	}
	testing.expectf(
		t,
		editor.autocomplete_selected(e) == selected,
		"autocomplete selected: expected %d, got %d",
		selected,
		editor.autocomplete_selected(e),
		loc = loc,
	)
}

// Asserts the kind of the focused Buffer.
assert_focus_kind :: proc(t: ^testing.T, p: ^Play, kind: model.Buffer_Kind, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused != nil {
		testing.expectf(t, focused.kind == kind, "focused kind: expected %v, got %v", kind, focused.kind, loc = loc)
	}
}

// Asserts the calculator Output Buffer text.
assert_calculator_output :: proc(t: ^testing.T, p: ^Play, expected: string, loc := #caller_location) {
	output := editor.calculator_output(&p.app.editor)
	testing.expect(t, output != nil, "calculator Output Buffer should exist", loc = loc)
	if output == nil {
		return
	}
	actual := buffer.contents(&output.text, context.temp_allocator)
	testing.expectf(t, actual == expected, "calculator output: expected %q, got %q", expected, actual, loc = loc)
	testing.expectf(
		t,
		editor.calculator_text(&p.app.editor) == expected,
		"calculator panel text should match the Output Buffer",
		loc = loc,
	)
}

// Replaces the calculator Input text and runs one frame.
set_calculator_input :: proc(p: ^Play, text: string) -> bool {
	workspace := model.active_workspace(&p.app.editor.model)
	if workspace == nil {
		return false
	}
	for &b in workspace.buffers {
		if b.kind == .Calculator {
			buffer.load(&b.text, text)
			return app.frame(p.app)
		}
	}
	return false
}

// True when the focused Buffer's text ends with `suffix`.
focused_text_has_suffix :: proc(p: ^Play, suffix: string) -> bool {
	focused := editor.focused_buffer(&p.app.editor)
	if focused == nil {
		return false
	}
	return strings.has_suffix(buffer.contents(&focused.text, context.temp_allocator), suffix)
}
