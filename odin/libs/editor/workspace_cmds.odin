package editor

import "core:os"
import "core:strconv"
import "core:strings"
import "libs:git"
import "libs:model"

// Workspace commands: the Mark List, project discovery, worktrees, project search, save-all,
// delete, and Pane/Dock navigation (`workspace.window-*`).

// Directory levels below a project root scanned for git projects.
PROJECT_SCAN_DEPTH :: 4
PROJECT_MAX_ROWS :: 5000
SEARCH_MAX_ROWS :: 20000
SEARCH_MAX_LABEL :: 160

// --- Mark List ------------------------------------------------------------------------------

// Persists the Mark List to `path` (one root per line) and replaces the in-memory list with the
// file's contents when it exists. An empty path keeps the list in memory only.
set_marks_path :: proc(e: ^Editor, path: string) {
	allocator := e.model.allocator
	delete(e.marks_path, allocator)
	e.marks_path = strings.clone(path, allocator)
	for root in e.marks {
		delete(root, allocator)
	}
	clear(&e.marks)
	if len(path) == 0 {
		return
	}
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return
	}
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		root := strings.trim_space(line)
		if len(root) > 0 && !mark_present(e, root) {
			append(&e.marks, model.normalize_path(root, allocator))
		}
	}
}

// Marked Project Workspace roots in slot order.
marks :: proc(e: ^Editor) -> []string {
	return e.marks[:]
}

@(private)
mark_index :: proc(e: ^Editor, root: string) -> int {
	for mark, i in e.marks {
		if paths_equal(mark, root) {
			return i
		}
	}
	return -1
}

@(private)
mark_present :: proc(e: ^Editor, root: string) -> bool {
	return mark_index(e, root) >= 0
}

@(private)
marks_save :: proc(e: ^Editor) {
	if len(e.marks_path) == 0 {
		return
	}
	text := strings.join(e.marks[:], "\n", context.temp_allocator)
	if err := os.write_entire_file(e.marks_path, text); err != nil {
		log_message(e, "workspace marks: cannot write the Mark List")
	}
}

// The active Project Workspace root, or "" (with a log line naming `command`) for the Default Workspace.
@(private)
active_project_root :: proc(e: ^Editor, command: string) -> string {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		log_message(e, strings.concatenate({command, " needs a Project Workspace"}, context.temp_allocator))
		return ""
	}
	return workspace.root
}

// workspace.mark: appends the active Project Workspace root to the Mark List.
@(private)
workspace_mark :: proc(e: ^Editor) {
	root := active_project_root(e, "workspace.mark")
	if root == "" || mark_present(e, root) {
		return
	}
	append(&e.marks, strings.clone(root, e.model.allocator))
	marks_save(e)
}

// workspace.unmark: drops the active Project Workspace root from the Mark List.
@(private)
workspace_unmark :: proc(e: ^Editor) {
	root := active_project_root(e, "workspace.unmark")
	if root == "" {
		return
	}
	index := mark_index(e, root)
	if index < 0 {
		return
	}
	delete(e.marks[index], e.model.allocator)
	ordered_remove(&e.marks, index)
	marks_save(e)
}

// workspace.marked-N: opens the Project Workspace in Mark List slot `slot` (1-based).
@(private)
workspace_marked :: proc(e: ^Editor, slot: int) {
	if slot < 1 || slot > len(e.marks) {
		log_message(e, strings.concatenate({"workspace marked slot ", slot_label(slot), " is empty"}, context.temp_allocator))
		return
	}
	root := strings.clone(e.marks[slot - 1], context.temp_allocator)
	if !open_project_workspace(e, root) {
		log_message(e, strings.concatenate({"workspace mark ", root, " cannot be opened"}, context.temp_allocator))
	}
}

@(private)
slot_label :: proc(slot: int) -> string {
	buf: [8]u8
	return strings.clone(strconv.write_int(buf[:], i64(slot), 10), context.temp_allocator)
}

@(private)
fill_marks_rows :: proc(e: ^Editor) {
	for root in e.marks {
		label := picker_own(e, root)
		append(&e.picker.items, Picker_Row{label = label, icon = SETI_FOLDER_GIT, path = label})
	}
}

// --- Project discovery ----------------------------------------------------------------------

// Directories `workspace.new` scans for git projects.
set_project_roots :: proc(e: ^Editor, roots: []string) {
	for root in e.project_roots {
		delete(root, e.model.allocator)
	}
	clear(&e.project_roots)
	for root in roots {
		append(&e.project_roots, strings.clone(root, e.model.allocator))
	}
}

@(private)
skip_project_dir :: proc(name: string) -> bool {
	return name == ".git" ||
		strings.has_prefix(name, "$") ||
		name == "node_modules" ||
		name == "target" ||
		name == "System Volume Information"
}

// --- Worktrees (workspace.dashboard) --------------------------------------------------------

@(private)
workspace_dashboard :: proc(e: ^Editor) {
	if active_project_root(e, "workspace.dashboard") == "" {
		return
	}
	open_picker(e, .Worktrees)
}

@(private)
fill_worktree_rows :: proc(e: ^Editor, workspace: ^model.Workspace) {
	if workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		return
	}
	output, ok := git.command(workspace.root, []string{"worktree", "list", "--porcelain"}, context.temp_allocator)
	if !ok {
		return
	}
	path, branch := "", ""
	text := output
	for line in strings.split_lines_iterator(&text) {
		switch {
		case strings.has_prefix(line, "worktree "):
			push_worktree_row(e, path, branch)
			path, branch = line[len("worktree "):], ""
		case strings.has_prefix(line, "branch "):
			branch = strings.trim_prefix(line[len("branch "):], "refs/heads/")
		}
	}
	push_worktree_row(e, path, branch)
}

@(private)
push_worktree_row :: proc(e: ^Editor, worktree, branch: string) {
	if len(worktree) == 0 {
		return
	}
	name := branch if len(branch) > 0 else "(detached)"
	label := picker_own_printf(e, "%s  %s", name, worktree)
	append(
		&e.picker.items,
		Picker_Row{label = label, icon = SETI_FOLDER_GIT, path = picker_own(e, worktree)},
	)
}

// Splits `s` at the first `sep`. False when `sep` does not occur.
@(private)
split_once :: proc(s: string, sep: byte) -> (head, tail: string, ok: bool) {
	i := strings.index_byte(s, sep)
	if i < 0 {
		return s, "", false
	}
	return s[:i], s[i + 1:], true
}

// --- Project search (workspace.search) ------------------------------------------------------

@(private)
workspace_search :: proc(e: ^Editor) {
	if active_project_root(e, "workspace.search") == "" {
		return
	}
	open_picker(e, .Search)
}

// One row per non-empty line of the Project Workspace's tracked text files: `rel:line: text`.
// Filtering the picker is the search.
@(private)
fill_search_rows :: proc(e: ^Editor, workspace: ^model.Workspace) {
	if workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		return
	}
	// Results come from a background `git grep` for the typed query (see search_async.odin).
	query := e.picker.query
	if len(strings.trim_space(query)) == 0 {
		append(&e.picker.items, Picker_Row{label = "(type to search the project)", line = -1, index = -1})
		return
	}
	if query != e.search.results_query {
		search_schedule(e, query)
		append(&e.picker.items, Picker_Row{label = "(searching…)", line = -1, index = -1})
		return
	}
	text := e.search.results
	for line in strings.split_lines_iterator(&text) {
		if len(e.picker.items) >= SEARCH_MAX_ROWS {
			break
		}
		rel, rest, found := split_once(line, ':')
		if !found {
			continue
		}
		number, content, has_content := split_once(rest, ':')
		line_number, parsed := strconv.parse_int(number)
		if !has_content || !parsed || line_number < 1 {
			continue
		}
		content = strings.trim_left_space(content)
		if len(content) > SEARCH_MAX_LABEL {
			cut := SEARCH_MAX_LABEL
			for cut > 0 && content[cut] & 0xC0 == 0x80 {
				cut -= 1
			}
			content = content[:cut]
		}
		label := picker_own_printf(e, "%s:%d: %s", rel, line_number, content)
		path := picker_own(e, join_path(workspace.root, rel))
		append(
			&e.picker.items,
			Picker_Row{label = label, icon = oil_file_icon(rel), path = path, line = line_number - 1},
		)
	}
}

// --- Save all / delete ----------------------------------------------------------------------

// workspace.save: writes every File Buffer of the active Workspace whose text differs from disk.
@(private)
workspace_save :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	saved := 0
	for &b in workspace.buffers {
		if b.kind != .File || len(b.path) == 0 {
			continue
		}
		if !model.buffer_dirty(&b) {
			continue
		}
		if !write_file_buffer(&b) {
			log_message(e, strings.concatenate({"workspace.save: cannot write ", b.path}, context.temp_allocator))
			continue
		}
		refresh_git_observables(e, &b)
		saved += 1
	}
	log_message(e, strings.concatenate({"workspace.save: wrote ", slot_label(saved), " buffer(s)"}, context.temp_allocator))
}

// workspace.delete: closes the active Project Workspace while the Dock is focused, else asks which
// Project Workspace to close.
@(private)
workspace_delete :: proc(e: ^Editor) {
	if e.dock.focused {
		if !close_workspace(e, e.model.window.active_workspace) {
			log_message(e, "workspace.delete needs a Project Workspace")
		}
		return
	}
	open_picker(e, .Delete_Workspaces)
}

// --- Pane / Dock navigation -----------------------------------------------------------------

Window_Direction :: enum {
	Left,
	Right,
	Up,
	Down,
}

// workspace.window-*: moves focus to the neighbouring Pane. Past the outer edge, Left enters the
// Workspace Dock and Right enters the ACP Dock (when it has sessions); Up and Down stop at the edge.
// An open Popup keeps focus.
@(private)
workspace_window :: proc(e: ^Editor, direction: Window_Direction) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || model.popup_focused(workspace) {
		return
	}
	sideways := direction == .Left || direction == .Right
	// In an ACP Buffer, Up and Down walk its sections (Plan, Output, Input) before leaving it.
	if !sideways && focused_acp_session(e) != nil && acp_section_step(e, 1 if direction == .Down else -1, wrap = false) {
		return
	}
	if workspace.split == (model.Split_Orientation.Vertical if sideways else model.Split_Orientation.Horizontal) {
		delta := 1 if direction == .Right || direction == .Down else -1
		next := workspace.active_pane + delta
		if next >= 0 && next < len(workspace.panes) {
			workspace.active_pane = next
			return
		}
	}
	#partial switch direction {
	case .Left:
		dock_focus(e)
	case .Right:
		acp_dock_focus(e)
	}
}
