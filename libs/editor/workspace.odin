package editor

import "core:os"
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
	if !model.cycle_dock_workspace(&e.model, forward) {
		return false
	}
	acp_dock_sync_active(e)
	return true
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
	if !model.cycle_project_workspace(&e.model, forward) {
		return false
	}
	acp_dock_sync_active(e)
	return true
}

// Switches the active Workspace and rebinds ACP Dock selection to that Workspace's sessions.
switch_workspace :: proc(e: ^Editor, index: int) -> bool {
	if !model.switch_workspace(&e.model, index) {
		return false
	}
	acp_dock_sync_active(e)
	return true
}

// Ensures the Workspace has a `*scratch*` Scratch Buffer; creates one when missing. Returns its id.
ensure_workspace_scratch :: proc(e: ^Editor, workspace: ^model.Workspace) -> model.Buffer_Id {
	if workspace == nil {
		return model.NO_BUFFER
	}
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == SCRATCH_NAME {
			return b.id
		}
	}
	return model.create_buffer(&e.model, workspace, SCRATCH_NAME, .Scratch)
}

// Focuses the active Workspace's `*scratch*` Buffer, creating it when the user closed the last one.
open_workspace_scratch :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	id := ensure_workspace_scratch(e, workspace)
	return id != model.NO_BUFFER && model.focus_buffer(workspace, id)
}

// Opens `root` as a Project Workspace (reusing an open one with the same root), switches to it, and
// shows an oil listing of the root in its Pane. A new Workspace always gets a Scratch Buffer.
open_project_workspace :: proc(e: ^Editor, root: string) -> bool {
	_, created := model.open_project_workspace(&e.model, root)
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if created {
		_ = ensure_workspace_scratch(e, workspace)
	}
	acp_dock_sync_active(e)
	return open_directory(e, workspace.root)
}

// Oil "+ new worktree": Esc on the typed directory line runs `git worktree add` (Rust pending_worktree).
Pending_Worktree :: struct {
	active:            bool,
	buffer:            model.Buffer_Id,
	line:              int,
	remote_branch:     string, // owned
	local_branch:      string, // owned
	create_new_branch: bool,
}

clear_pending_worktree :: proc(e: ^Editor) {
	delete(e.pending_worktree.remote_branch, e.model.allocator)
	delete(e.pending_worktree.local_branch, e.model.allocator)
	e.pending_worktree = {}
}

// `workspace.clone`: after URL + bare prompts, Esc on the typed oil directory line runs `git clone`.
Pending_Clone :: struct {
	active: bool,
	buffer: model.Buffer_Id,
	line:   int,
	url:    string, // owned
	bare:   bool,
}

clear_pending_clone :: proc(e: ^Editor) {
	delete(e.pending_clone.url, e.model.allocator)
	e.pending_clone = {}
}

// "+ Create New" from workspace.switch / workspace.new: oil at the first project root; creating
// one directory there runs `git init` and opens it as a Project Workspace (Rust workspace.create).
@(private)
begin_workspace_create :: proc(e: ^Editor) -> bool {
	root := ""
	if len(e.project_roots) > 0 {
		root = e.project_roots[0]
	} else {
		roots := project_roots_list(e, context.temp_allocator)
		if len(roots) > 0 {
			root = roots[0].path
		}
	}
	if len(root) == 0 {
		log_message(e, "workspace.create: no project root configured")
		return false
	}
	e.pending_workspace_create = true
	return open_directory(e, root)
}

@(private)
start_workspace_git_init :: proc(e: ^Editor, path: string) {
	delete(e.git.op_open_path, e.model.allocator)
	delete(e.git.op_open_name, e.model.allocator)
	e.git.op_open_path = strings.clone(path, e.model.allocator)
	e.git.op_open_name = strings.clone(path_base(path), e.model.allocator)
	if !git_start_op(e, path, {"init"}, then = .Open_Workspace) {
		delete(e.git.op_open_path, e.model.allocator)
		delete(e.git.op_open_name, e.model.allocator)
		e.git.op_open_path = ""
		e.git.op_open_name = ""
	}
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
		target.oil_hidden = e.oil.show_hidden
		target.oil_sort = e.oil.sort
	}
	listing := oil_listing(infos, target.oil_hidden, target.oil_sort)
	buffer.load(&target.text, listing)
	buffer.set_cursor(&target.text, 0)
	delete(target.listing, e.model.allocator)
	target.listing = strings.clone(listing, e.model.allocator)
	target.saved_gen = target.text.edit_gen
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
	entry = oil_strip_icon(entry)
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
	entry = oil_strip_icon(entry)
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

// Lists the directory holding `file` and puts the cursor on the file's row.
oil_open_file_directory :: proc(e: ^Editor, file: string) -> bool {
	current := model.normalize_path(file, context.temp_allocator)
	dir, has_parent := parent_path(current)
	if !has_parent || !open_directory(e, dir) {
		return false
	}
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return true
	}
	name := path_base(current)
	text := buffer.contents(&focused.text, context.temp_allocator)
	at := 0
	for line in strings.split_lines(text, context.temp_allocator) {
		entry := oil_strip_icon(line)
		entry = strings.trim_right(entry, "/")
		if entry == name {
			buffer.set_cursor(&focused.text, at)
			break
		}
		at += len(line) + 1
	}
	return true
}
