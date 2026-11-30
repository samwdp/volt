package play

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:host"
import "libs:model"
import "user:sdk"

// Play helpers for the workspace marks, project discovery, quickfix/LSP navigation, hover, browser,
// buffer-close and ACP client commands.

// Points the Mark List at a fresh fixture file and clears the project roots, so Plays never touch
// the real `config/marks.txt` or scan real drives. Called by every Play on open.
@(private)
reset_command_state :: proc(p: ^Play) {
	if path, ok := write_fixture("marks.txt", ""); ok {
		editor.set_marks_path(&p.app.editor, path)
		delete(path)
	}
	editor.set_project_roots(&p.app.editor, nil)
}

// The directories `workspace.new` scans for git projects.
set_project_roots :: proc(p: ^Play, roots: ..string) {
	editor.set_project_roots(&p.app.editor, roots)
}

// Replaces the ACP client catalog with the repository fixture agent, labeled "Fixture ACP".
use_fixture_acp_client :: proc(p: ^Play) -> bool {
	dir, err := os.get_executable_directory(context.temp_allocator)
	if err != nil {
		return false
	}
	script, join_err := os.join_path({dir, "..", "fixtures", "acp_agent.ps1"}, context.temp_allocator)
	if join_err != nil {
		return false
	}
	client := editor.Acp_Client {
		id      = "fixture",
		label   = "Fixture ACP",
		program = "powershell.exe",
		args    = {"-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script},
	}
	editor.set_acp_clients(&p.app.editor, {client})
	return true
}

// Asserts the command is registered and runs an editor action (not a stub log message).
assert_command_real :: proc(t: ^testing.T, p: ^Play, name: string, loc := #caller_location) {
	cmd, found := host.find_command(&p.app.plugins, name)
	testing.expectf(t, found, "command %q should be registered", name, loc = loc)
	if !found {
		return
	}
	testing.expectf(t, len(cmd.actions) > 0, "command %q should have an action", name, loc = loc)
	for action in cmd.actions {
		testing.expectf(
			t,
			action.kind == sdk.Action_Kind.Editor_Action,
			"command %q should run an Editor_Action, got %v",
			name,
			action.kind,
			loc = loc,
		)
	}
}

assert_marks :: proc(t: ^testing.T, p: ^Play, roots: []string, loc := #caller_location) {
	actual := editor.marks(&p.app.editor)
	testing.expectf(t, len(actual) == len(roots), "Mark List: expected %d roots, got %v", len(roots), actual, loc = loc)
	if len(actual) != len(roots) {
		return
	}
	for root, i in roots {
		expected := model.normalize_path(root, context.temp_allocator)
		testing.expectf(t, actual[i] == expected, "mark %d: expected %q, got %q", i, expected, actual[i], loc = loc)
	}
}

assert_focus_buffer_named :: proc(t: ^testing.T, p: ^Play, name: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused != nil {
		testing.expectf(t, focused.name == name, "focused Buffer: expected %q, got %q", name, focused.name, loc = loc)
	}
}

// Asserts the active Workspace has no Buffer named `name`.
assert_no_buffer_named :: proc(t: ^testing.T, p: ^Play, name: string, loc := #caller_location) {
	workspace := model.active_workspace(&p.app.editor.model)
	if workspace == nil {
		return
	}
	for &b in workspace.buffers {
		testing.expectf(t, b.name != name, "Buffer %q should be closed", name, loc = loc)
	}
}

// Pumps frames until the cursor sits at (`line`, `col`), or `timeout` elapses.
wait_for_cursor :: proc(p: ^Play, line, col: int, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		if actual_line, actual_col, ok := editor.cursor(&p.app.editor); ok && actual_line == line && actual_col == col {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

// Pumps frames until a picker of `source` is open, or `timeout` elapses.
wait_for_picker :: proc(p: ^Play, source: editor.Picker_Source, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		if actual, open := editor.picker_source(&p.app.editor); open && actual == source {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

// Pumps frames until the Language Server session has answered with `count` navigation locations.
wait_for_location_answer :: proc(p: ^Play, timeout: time.Duration) -> bool {
	start := time.now()
	seen := editor.lsp_locations_seq(&p.app.editor)
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		if editor.lsp_locations_seq(&p.app.editor) != seen {
			// One more frame lets the editor act on the answer.
			return app.frame(p.app)
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

assert_quickfix :: proc(
	t: ^testing.T,
	p: ^Play,
	count, index, marked: int,
	loc := #caller_location,
) {
	actual_count := len(editor.quickfix_entries(&p.app.editor))
	actual_index := editor.quickfix_index(&p.app.editor)
	actual_marked := editor.quickfix_marked_count(&p.app.editor)
	testing.expectf(t, actual_count == count, "quickfix count: expected %d, got %d", count, actual_count, loc = loc)
	testing.expectf(t, actual_index == index, "quickfix index: expected %d, got %d", index, actual_index, loc = loc)
	testing.expectf(t, actual_marked == marked, "quickfix marked: expected %d, got %d", marked, actual_marked, loc = loc)
}

assert_hover_visible :: proc(t: ^testing.T, p: ^Play, visible: bool, loc := #caller_location) {
	actual := editor.hover_visible(&p.app.editor)
	testing.expectf(t, actual == visible, "hover visible: expected %v, got %v", visible, actual, loc = loc)
}

assert_popup_open :: proc(t: ^testing.T, p: ^Play, open: bool, loc := #caller_location) {
	actual := editor.popup_open(&p.app.editor)
	testing.expectf(t, actual == open, "Popup open: expected %v, got %v", open, actual, loc = loc)
}

assert_icon_font_chosen :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, len(editor.icon_font(&p.app.editor)) > 0, "an icon font should have been chosen", loc = loc)
}

// Asserts the ACP Dock open flag.
assert_acp_dock_open :: proc(t: ^testing.T, p: ^Play, open: bool, loc := #caller_location) {
	actual := p.app.editor.acp_dock.open
	testing.expectf(t, actual == open, "ACP Dock open: expected %v, got %v", open, actual, loc = loc)
}

// Number of Buffers in the active Workspace whose name has `prefix`.
buffer_count_with_prefix :: proc(p: ^Play, prefix: string) -> int {
	workspace := model.active_workspace(&p.app.editor.model)
	if workspace == nil {
		return 0
	}
	count := 0
	for &b in workspace.buffers {
		if strings.has_prefix(b.name, prefix) {
			count += 1
		}
	}
	return count
}
