// Package play drives the real editor on a hidden shell for Play tests (ADR 0013).
// Input goes through the shell's SDL event queue; asserts read explicit observables.
package play

import "core:strings"
import "core:testing"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:input"
import "libs:shell"

Play :: struct {
	app: app.App,
}

// Opens the production app hidden and renders one frame so the window is fully realized.
open :: proc() -> (p: Play, ok: bool) {
	options := shell.DEFAULT_OPTIONS
	options.title = "Volt Play"
	options.hidden = true

	p.app = app.open(options) or_return
	if !app.frame(&p.app) {
		app.close(&p.app)
		return {}, false
	}
	return p, true
}

close :: proc(p: ^Play) -> bool {
	return app.close(&p.app)
}

is_open :: proc(p: ^Play) -> bool {
	return shell.is_open(&p.app.shell)
}

is_hidden :: proc(p: ^Play) -> bool {
	return shell.is_hidden(&p.app.shell)
}

// Types `text` into the focused Buffer as committed text input, then runs one frame.
type_text :: proc(p: ^Play, text: string) -> bool {
	return shell.inject_text(&p.app.shell, text) && app.frame(&p.app)
}

// Presses a key chord such as "ctrl+z", then runs one frame.
chord :: proc(p: ^Play, spec: string) -> bool {
	key, mods := parse_chord(spec) or_return
	return shell.inject_chord(&p.app.shell, key, mods) && app.frame(&p.app)
}

// Copies bytes [start, end) of the focused Buffer; caller owns the string.
buffer_slice :: proc(
	p: ^Play,
	start, end: int,
	allocator := context.allocator,
) -> (
	text: string,
	ok: bool,
) {
	focused := editor.focused_buffer(&p.app.editor)
	if focused == nil {
		return "", false
	}
	return buffer.text_slice(&focused.text, start, end, allocator)
}

assert_focus_scratch :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	testing.expect(t, focused.kind == .Scratch, "focused Buffer should be a Scratch Buffer", loc = loc)
	testing.expect(
		t,
		editor.focus_in_default_workspace(&p.app.editor),
		"focused Buffer should be in the Default Workspace",
		loc = loc,
	)
}

assert_buffer_slice :: proc(
	t: ^testing.T,
	p: ^Play,
	start, end: int,
	expected: string,
	loc := #caller_location,
) {
	actual, ok := buffer_slice(p, start, end)
	defer delete(actual)
	testing.expectf(t, ok, "buffer slice [%d, %d) should be in range", start, end, loc = loc)
	testing.expectf(
		t,
		actual == expected,
		"buffer slice [%d, %d): expected %q, got %q",
		start,
		end,
		expected,
		actual,
		loc = loc,
	)
}

assert_buffer_text :: proc(t: ^testing.T, p: ^Play, expected: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	assert_buffer_slice(t, p, 0, buffer.length(&focused.text), expected, loc = loc)
}

@(private)
parse_chord :: proc(spec: string) -> (key: rune, mods: input.Modifiers, ok: bool) {
	parts := strings.split(spec, "+", context.temp_allocator)
	if len(parts) == 0 {
		return 0, {}, false
	}
	for part in parts[:len(parts) - 1] {
		switch part {
		case "ctrl":
			mods += {.Ctrl}
		case "shift":
			mods += {.Shift}
		case "alt":
			mods += {.Alt}
		case:
			return 0, {}, false
		}
	}
	last := parts[len(parts) - 1]
	if len(last) != 1 {
		return 0, {}, false
	}
	return rune(last[0]), mods, true
}
