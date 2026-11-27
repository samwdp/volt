package editor

import "core:os"
import "core:slice"
import "core:strings"
import "libs:buffer"
import "libs:model"

// The Workspace Dock: the vertical list of open Workspaces. While focused it is its own Minor
// Mode, so its chords (j/k) cycle Workspaces without claiming Popup bindings.
Dock :: struct {
	open:    bool,
	focused: bool,
}

// --- Workspace Dock -------------------------------------------------------------------------

dock_toggle :: proc(e: ^Editor) {
	e.dock.open = !e.dock.open
	e.dock.focused = e.dock.open
}

// Shows the Dock and gives it focus.
dock_focus :: proc(e: ^Editor) {
	e.dock.open = true
	e.dock.focused = true
}

// Returns focus to the Workspace; the Dock stays visible.
dock_leave :: proc(e: ^Editor) {
	e.dock.focused = false
}

// Cycles through every open Workspace (the Default Workspace included), wrapping.
dock_cycle :: proc(e: ^Editor, forward: bool) -> bool {
	return model.cycle_dock_workspace(&e.model, forward)
}

dock_open :: proc(e: ^Editor) -> bool {
	return e.dock.open
}

dock_focused :: proc(e: ^Editor) -> bool {
	return e.dock.focused
}

// --- Workspaces -----------------------------------------------------------------------------

// Cycles through Project Workspaces only; the Default Workspace is not part of the cycle.
active_workspace :: proc(e: ^Editor) -> ^model.Workspace {
	return model.active_workspace(&e.model)
}

cycle_project_workspace :: proc(e: ^Editor, forward: bool) -> bool {
	return model.cycle_project_workspace(&e.model, forward)
}

// Opens `root` as a Project Workspace (reusing an open one with the same root), switches to it, and
// shows an oil listing of the root in its Pane.
open_project_workspace :: proc(e: ^Editor, root: string) -> bool {
	model.open_project_workspace(&e.model, root)
	workspace := model.active_workspace(&e.model)
	return open_directory(e, workspace.root)
}

workspace_count :: proc(e: ^Editor) -> int {
	return model.workspace_count(&e.model)
}

// --- oil ------------------------------------------------------------------------------------

// Shows the oil listing of `path` in the active Workspace's Pane. A directory already listed
// there is refreshed and refocused. False if `path` cannot be read.
open_directory :: proc(e: ^Editor, path: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	normalized := model.normalize_path(path, context.temp_allocator)
	infos, err := os.read_all_directory_by_path(normalized, context.temp_allocator)
	if err != nil {
		return false
	}
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {
		if (a.type == .Directory) != (b.type == .Directory) {
			return a.type == .Directory
		}
		return strings.compare(a.name, b.name) < 0
	})
	listing := strings.builder_make(context.temp_allocator)
	for info in infos {
		if strings.has_prefix(info.name, ".") {
			continue
		}
		if strings.builder_len(listing) > 0 {
			strings.write_byte(&listing, '\n')
		}
		strings.write_string(&listing, info.name)
		if info.type == .Directory {
			strings.write_byte(&listing, '/')
		}
	}

	target: ^model.Buffer
	for &b in workspace.buffers {
		if b.kind == .Directory && b.path == normalized {
			target = &b
			break
		}
	}
	if target == nil {
		name := strings.concatenate({path_base(normalized), "/"}, context.temp_allocator)
		id := model.create_buffer(&e.model, workspace, name, .Directory)
		target = model.find_buffer(workspace, id)
		target.path = strings.clone(normalized, e.model.allocator)
	}
	buffer.load(&target.text, strings.to_string(listing))
	buffer.set_cursor(&target.text, 0)
	return model.focus_buffer(workspace, target.id)
}

// oil.open-directory: the active Workspace's root, else the process working directory.
oil_open_root :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if workspace.root != "" {
		return open_directory(e, workspace.root)
	}
	cwd, err := os.get_working_directory(context.temp_allocator)
	return err == nil && open_directory(e, cwd)
}

// oil.open-entry: descends into the directory row under the cursor, or opens the file row.
oil_open_entry :: proc(e: ^Editor) -> bool {
	dir, entry, ok := oil_entry_under_cursor(e)
	if !ok || entry == "" {
		return false
	}
	if strings.has_suffix(entry, "/") {
		return open_directory(e, join_path(dir, entry[:len(entry) - 1]))
	}
	return open_file(e, join_path(dir, entry))
}

// oil.open-parent: lists the parent of the focused listing, or of the focused file.
oil_open_parent :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	if focused == nil || (focused.kind != .Directory && focused.kind != .File) {
		return false
	}
	current := model.normalize_path(focused.path, context.temp_allocator)
	parent, has_parent := parent_path(current)
	if !has_parent {
		return false
	}
	return open_directory(e, parent)
}

// oil.open-workspace: opens the directory row under the cursor (or, on a file row, the listed
// directory itself) as a Project Workspace.
oil_open_workspace :: proc(e: ^Editor) -> bool {
	dir, entry, ok := oil_entry_under_cursor(e)
	if !ok {
		return false
	}
	root := dir
	if strings.has_suffix(entry, "/") {
		root = join_path(dir, entry[:len(entry) - 1])
	}
	return open_project_workspace(e, root)
}

// The listed directory and the entry text on the cursor's line of the focused Directory Buffer.
@(private)
oil_entry_under_cursor :: proc(e: ^Editor) -> (dir, entry: string, ok: bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Directory {
		return "", "", false
	}
	start := buffer.line_start(&focused.text, focused.text.cursor)
	end := buffer.line_end(&focused.text, focused.text.cursor)
	entry, ok = buffer.text_slice(&focused.text, start, end, context.temp_allocator)
	return focused.path, entry, ok
}

@(private)
join_path :: proc(dir, name: string) -> string {
	if strings.has_suffix(dir, "/") {
		return strings.concatenate({dir, name}, context.temp_allocator)
	}
	return strings.concatenate({dir, "/", name}, context.temp_allocator)
}

@(private)
path_base :: proc(path: string) -> string {
	if i := strings.last_index_byte(path, '/'); i >= 0 && i + 1 < len(path) {
		return path[i + 1:]
	}
	return path
}

// Parent directory of the normalized `path`; false at a filesystem root.
@(private)
parent_path :: proc(path: string) -> (string, bool) {
	i := strings.last_index_byte(path, '/')
	switch {
	case i < 0:
		return "", false
	case i == 0:
		return path == "/" ? "" : "/", path != "/"
	case i == 2 && path[1] == ':':
		return path[:3], len(path) > 3
	}
	return path[:i], true
}
