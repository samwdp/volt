package play

import "core:os"
import "core:strings"
import "core:testing"
import "libs:app"
import "libs:editor"
import "libs:model"

// Builds a fresh directory tree `name` in the shared fixture directory. Each entry of `files` is
// a relative path (`/`-separated) whose file holds its own base name. Returns the normalized
// root; caller owns it.
fixture_tree :: proc(name: string, files: []string) -> (root: string, ok: bool) {
	temp, temp_err := os.temp_directory(context.allocator)
	if temp_err != nil {
		return "", false
	}
	defer delete(temp)
	raw := strings.join({temp, "volt-play", name}, "/")
	defer delete(raw)
	root = model.normalize_path(raw)
	os.remove_all(root)
	if err := os.make_directory_all(root); err != nil && err != .Exist {
		delete(root)
		return "", false
	}
	for rel in files {
		path := fixture_path(root, rel, context.temp_allocator)
		if slash := strings.last_index_byte(path, '/'); slash > 0 {
			if err := os.make_directory_all(path[:slash]); err != nil && err != .Exist {
				delete(root)
				return "", false
			}
		}
		base := path[strings.last_index_byte(path, '/') + 1:]
		if os.write_entire_file(path, base) != nil {
			delete(root)
			return "", false
		}
	}
	return root, true
}

remove_fixture_tree :: proc(root: string) -> bool {
	return os.remove_all(root) == nil
}

// `rel` below the normalized `root`.
fixture_path :: proc(root, rel: string, allocator := context.allocator) -> string {
	normalized := model.normalize_path(root, context.temp_allocator)
	return strings.concatenate({normalized, "/", rel}, allocator)
}

// Shows the oil listing of `path` in the active Workspace, then runs one frame.
open_directory :: proc(p: ^Play, path: string) -> bool {
	return editor.open_directory(&p.app.editor, path) && app.frame(&p.app)
}

assert_focus_directory :: proc(t: ^testing.T, p: ^Play, path: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	expected := model.normalize_path(path, context.temp_allocator)
	testing.expect(t, focused.kind == .Directory, "focused Buffer should be a Directory Buffer", loc = loc)
	testing.expectf(t, focused.path == expected, "Directory path: expected %q, got %q", expected, focused.path, loc = loc)
}

// Asserts the active Workspace's name and root. An empty `root` means the Default Workspace
// (no project root); otherwise it must be a Project Workspace rooted at `root`.
assert_workspace :: proc(t: ^testing.T, p: ^Play, name, root: string, loc := #caller_location) {
	workspace := model.active_workspace(&p.app.editor.model)
	testing.expect(t, workspace != nil, "a Workspace should be active", loc = loc)
	if workspace == nil {
		return
	}
	testing.expectf(t, workspace.name == name, "Workspace name: expected %q, got %q", name, workspace.name, loc = loc)
	if root == "" {
		testing.expect(t, workspace.is_default, "active Workspace should be the Default Workspace", loc = loc)
		testing.expectf(t, workspace.root == "", "Default Workspace has no root, got %q", workspace.root, loc = loc)
		return
	}
	expected := model.normalize_path(root, context.temp_allocator)
	testing.expect(t, !workspace.is_default, "active Workspace should be a Project Workspace", loc = loc)
	testing.expectf(t, workspace.root == expected, "Workspace root: expected %q, got %q", expected, workspace.root, loc = loc)
}

assert_workspace_count :: proc(t: ^testing.T, p: ^Play, expected: int, loc := #caller_location) {
	actual := editor.workspace_count(&p.app.editor)
	testing.expectf(t, actual == expected, "Workspace count: expected %d, got %d", expected, actual, loc = loc)
}

// Asserts whether the Workspace Dock Minor Mode holds focus.
assert_dock_focus :: proc(t: ^testing.T, p: ^Play, focused: bool, loc := #caller_location) {
	actual := editor.dock_focused(&p.app.editor)
	testing.expectf(t, actual == focused, "Workspace Dock focused: expected %v, got %v", focused, actual, loc = loc)
}

// Asserts the Dock lists `names` in order and marks the Workspace at index `active`.
assert_dock_entries :: proc(t: ^testing.T, p: ^Play, names: []string, active: int, loc := #caller_location) {
	workspaces := p.app.editor.model.window.workspaces[:]
	testing.expectf(t, len(workspaces) == len(names), "Dock entries: expected %d, got %d", len(names), len(workspaces), loc = loc)
	for workspace, i in workspaces {
		if i >= len(names) {
			break
		}
		testing.expectf(t, workspace.name == names[i], "Dock entry %d: expected %q, got %q", i, names[i], workspace.name, loc = loc)
	}
	actual := p.app.editor.model.window.active_workspace
	testing.expectf(t, actual == active, "active Dock entry: expected %d, got %d", active, actual, loc = loc)
}
