// Package play drives the real editor on a hidden shell for Play tests (ADR 0013).
// Input goes through the shell's SDL event queue; asserts read explicit observables.
package play

import "core:os"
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

// Opens `path` into a File Buffer and focuses it, then runs one frame.
open_file :: proc(p: ^Play, path: string) -> bool {
	return editor.open_file(&p.app.editor, path) && app.frame(&p.app)
}

// Writes `contents` to a fresh file named `name` in a shared fixture directory.
// Returns the path; caller owns it.
write_fixture :: proc(name, contents: string) -> (path: string, ok: bool) {
	temp, temp_err := os.temp_directory(context.allocator)
	if temp_err != nil {
		return "", false
	}
	defer delete(temp)
	dir := strings.join({temp, "volt-play"}, "/")
	defer delete(dir)
	if err := os.make_directory(dir); err != nil && err != .Exist {
		return "", false
	}
	path = strings.join({dir, name}, "/")
	if os.write_entire_file(path, contents) != nil {
		delete(path)
		return "", false
	}
	return path, true
}

remove_fixture :: proc(path: string) -> bool {
	return os.remove(path) == nil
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

assert_focus_file :: proc(t: ^testing.T, p: ^Play, path: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	testing.expect(t, focused.kind == .File, "focused Buffer should be a File Buffer", loc = loc)
	testing.expectf(
		t,
		focused.path == path,
		"File Buffer path: expected %q, got %q",
		path,
		focused.path,
		loc = loc,
	)
}

// Asserts the text currently on disk at `path`.
assert_file_text :: proc(t: ^testing.T, path, expected: string, loc := #caller_location) {
	data, err := os.read_entire_file(path, context.allocator)
	defer delete(data)
	testing.expectf(t, err == nil, "file %q should be readable", path, loc = loc)
	testing.expectf(
		t,
		string(data) == expected,
		"file %q: expected %q, got %q",
		path,
		expected,
		string(data),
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
