package play

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:model"

// Starts the repository fixture ACP agent through Process Registry.
start_fixture_acp_agent :: proc(
	p: ^Play,
	label: string,
	protocol_version: editor.Acp_Protocol_Preference = .Auto,
) -> (
	id: editor.Owned_Process_Id,
	ok: bool,
) {
	dir, err := os.get_executable_directory(context.temp_allocator)
	if err != nil {
		return 0, false
	}
	script, join_err := os.join_path({dir, "..", "fixtures", "acp_agent.ps1"}, context.temp_allocator)
	if join_err != nil {
		return 0, false
	}
	cwd, cwd_err := os.get_working_directory(context.temp_allocator)
	if cwd_err != nil {
		return 0, false
	}
	id = editor.start_acp_session(
		&p.app.editor,
		label,
		"powershell.exe",
		[]string{"-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script},
		cwd,
		"",
		"fixture",
		label,
		protocol_version,
	) or_return
	ok = app.frame(p.app)
	return
}

wait_for_acp_text :: proc(p: ^Play, text: string, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		focused := editor.focused_buffer(&p.app.editor)
		if focused != nil && focused.kind == .Acp {
			actual := buffer.contents(&focused.text, context.temp_allocator)
			if strings.contains(actual, text) {
				return true
			}
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

assert_acp_buffer_text :: proc(
	t: ^testing.T,
	p: ^Play,
	name, expected: string,
	loc := #caller_location,
) {
	target := editor.acp_buffer_by_name(&p.app.editor, name)
	testing.expectf(t, target != nil, "ACP Buffer %q should exist", name, loc = loc)
	if target == nil {
		return
	}
	actual := buffer.contents(&target.text, context.temp_allocator)
	testing.expectf(t, actual == expected, "ACP Buffer %q text: expected %q, got %q", name, expected, actual, loc = loc)
}

assert_acp_dock_entries :: proc(
	t: ^testing.T,
	p: ^Play,
	names: []string,
	active: int,
	loc := #caller_location,
) {
	labels := editor.acp_dock_labels(&p.app.editor, context.temp_allocator)
	testing.expectf(t, len(labels) == len(names), "ACP Dock entries: expected %d, got %d", len(names), len(labels), loc = loc)
	for label, i in labels {
		if i >= len(names) {
			break
		}
		testing.expectf(t, label == names[i], "ACP Dock entry %d: expected %q, got %q", i, names[i], label, loc = loc)
	}
	testing.expectf(t, p.app.editor.acp_dock.active == active, "active ACP Dock entry: expected %d, got %d", active, p.app.editor.acp_dock.active, loc = loc)
}

assert_acp_dock_focus :: proc(t: ^testing.T, p: ^Play, focused: bool, loc := #caller_location) {
	actual := editor.acp_dock_focused(&p.app.editor)
	testing.expectf(t, actual == focused, "ACP Dock focused: expected %v, got %v", focused, actual, loc = loc)
}

assert_acp_buffer_focus :: proc(t: ^testing.T, p: ^Play, name: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "an ACP Buffer should be focused", loc = loc)
	if focused != nil {
		testing.expect(t, focused.kind == model.Buffer_Kind.Acp, "focused Buffer should be an ACP Buffer", loc = loc)
		testing.expectf(t, focused.name == name, "focused ACP Buffer: expected %q, got %q", name, focused.name, loc = loc)
	}
}

assert_acp_subagent_focus :: proc(t: ^testing.T, p: ^Play, title: string, loc := #caller_location) {
	actual := editor.acp_selected_subagent_title(&p.app.editor)
	testing.expectf(t, actual == title, "selected ACP Subagent: expected %q, got %q", title, actual, loc = loc)
}
