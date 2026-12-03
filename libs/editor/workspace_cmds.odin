package editor

import "core:os"
import "core:strconv"
import "core:strings"
import "libs:buffer"
import "libs:git"
import "libs:model"

// Workspace commands: the Mark List, project discovery, worktrees, project search, save-all,
// delete, and Pane/Dock navigation (`workspace.window-*`).

// Directory levels below a project root scanned for git projects.
PROJECT_SCAN_DEPTH :: 4
PROJECT_MAX_ROWS :: 5000
// Total match rows / stdout lines (Rust `WORKSPACE_SEARCH_OUTPUT_LIMIT`). Per-file `--max-count`
// alone is not enough: a one-letter query across a big tree still floods stdout and OOMs.
SEARCH_MAX_ROWS :: 48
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
	// Roots changed: drop freshness and retarget any in-flight walk (Rust fingerprint mismatch).
	e.projects.completed_at = 0
	if e.projects.worker != nil {
		e.projects.rescan_again = true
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

// --- Clone (workspace.clone) ----------------------------------------------------------------

// URL → bare? → oil parent + directory name → streamed `git clone` → open workspace / dashboard.
@(private)
workspace_clone :: proc(e: ^Editor) {
	clear_pending_clone(e)
	e.vim.pending_kind = .Line_Prompt
	e.line_prompt = .Workspace_Clone_Url
	delete(e.line_prompt_label, e.model.allocator)
	e.line_prompt_label = strings.clone("Git URL: ", e.model.allocator)
	clear(&e.vim.search_input)
}

@(private)
workspace_clone_url_submit :: proc(e: ^Editor, text: string) {
	url := strings.trim_space(text)
	if len(url) == 0 {
		log_message(e, "workspace.clone: URL required")
		return
	}
	clear_pending_clone(e)
	e.pending_clone.url = strings.clone(url, e.model.allocator)
	e.vim.pending_kind = .Line_Prompt
	e.line_prompt = .Workspace_Clone_Bare
	delete(e.line_prompt_label, e.model.allocator)
	e.line_prompt_label = strings.clone("Bare repository? [y/N]: ", e.model.allocator)
	clear(&e.vim.search_input)
}

@(private)
workspace_clone_bare_submit :: proc(e: ^Editor, text: string) {
	answer := strings.to_lower(strings.trim_space(text), context.temp_allocator)
	bare := answer == "y" || answer == "yes"
	if len(e.pending_clone.url) == 0 {
		log_message(e, "workspace.clone: URL missing")
		clear_pending_clone(e)
		return
	}
	e.pending_clone.bare = bare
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
		cwd, err := os.get_working_directory(context.temp_allocator)
		if err != nil || len(cwd) == 0 {
			log_message(e, "workspace.clone: no project root configured")
			clear_pending_clone(e)
			return
		}
		root = cwd
	}
	if !open_directory(e, root) {
		log_message(e, "workspace.clone: cannot open oil listing")
		clear_pending_clone(e)
		return
	}
	workspace := model.active_workspace(&e.model)
	focused := model.focused_buffer(&e.model)
	if workspace == nil || focused == nil || focused.kind != .Directory {
		log_message(e, "workspace.clone: oil listing missing")
		clear_pending_clone(e)
		return
	}
	suggested := clone_default_name(e.pending_clone.url)
	buffer.set_cursor(&focused.text, buffer.length(&focused.text))
	buffer.insert(&focused.text, focused.text.cursor, "\n")
	if len(suggested) > 0 {
		buffer.insert(&focused.text, focused.text.cursor, suggested)
	}
	line, _ := buffer.line_col(&focused.text, focused.text.cursor)
	e.pending_clone.active = true
	e.pending_clone.buffer = focused.id
	e.pending_clone.line = line
	enter_insert(e, &focused.text, focused.text.cursor)
}

@(private)
clone_default_name :: proc(url: string) -> string {
	s := strings.trim_right(strings.trim_space(url), "/")
	if len(s) == 0 {
		return ""
	}
	cut := max(strings.last_index_byte(s, '/'), strings.last_index_byte(s, '\\'))
	if cut < 0 {
		cut = strings.last_index_byte(s, ':')
	}
	name := s[cut + 1:] if cut >= 0 else s
	name = strings.trim_suffix(name, ".git")
	return name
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
	append(
		&e.picker.items,
		Picker_Row{
			label = picker_own(e, WORKTREE_CREATE_LABEL),
			icon = SETI_FOLDER_GIT,
			index = WORKTREE_CREATE_INDEX,
			workspace = -1,
		},
	)
	output, ok := git.command(workspace.root, []string{"worktree", "list", "--porcelain"}, context.temp_allocator)
	if !ok {
		return
	}
	path, branch := "", ""
	bare := false
	text := output
	for line in strings.split_lines_iterator(&text) {
		switch {
		case strings.has_prefix(line, "worktree "):
			if !bare {
				push_worktree_row(e, path, branch)
			}
			path, branch, bare = line[len("worktree "):], "", false
		case strings.has_prefix(line, "branch "):
			branch = strings.trim_prefix(line[len("branch "):], "refs/heads/")
		case line == "bare" || strings.has_prefix(line, "bare "):
			bare = true
		}
	}
	if !bare {
		push_worktree_row(e, path, branch)
	}
}

@(private)
push_worktree_row :: proc(e: ^Editor, worktree, branch: string) {
	if len(worktree) == 0 {
		return
	}
	name := branch if len(branch) > 0 else path_base(worktree)
	if len(name) == 0 {
		name = "(detached)"
	}
	normalized := model.normalize_path(worktree, context.temp_allocator)
	_, open := workspace_open_for(e, normalized)
	label: string
	if open {
		label = picker_own_printf(e, "%s  %s · open", name, native_dir(worktree))
	} else {
		label = picker_own_printf(e, "%s  %s", name, native_dir(worktree))
	}
	append(
		&e.picker.items,
		Picker_Row{label = label, icon = SETI_FOLDER_GIT, path = picker_own(e, normalized), workspace = -1},
	)
}

// workspace.worktree-remove / Ctrl+d on workspace.dashboard: force-remove the selected worktree.
@(private)
workspace_worktree_remove :: proc(e: ^Editor) {
	if !e.picker.open || e.picker.source != .Worktrees {
		return
	}
	row, ok := picker_selected_row(e)
	if !ok || row.divider || row.index == WORKTREE_CREATE_INDEX || len(row.path) == 0 {
		return
	}
	path := strings.clone(row.path, context.temp_allocator)
	close_picker(e)
	// Close any open Project Workspace rooted at this worktree first.
	for i := len(e.model.window.workspaces) - 1; i >= 0; i -= 1 {
		w := &e.model.window.workspaces[i]
		if w.is_default || len(w.root) == 0 {
			continue
		}
		if paths_equal(model.normalize_path(w.root, context.temp_allocator), path) {
			_ = close_workspace(e, i)
		}
	}
	repo := ""
	if workspace := model.active_workspace(&e.model); workspace != nil && !workspace.is_default && len(workspace.root) > 0 {
		repo = workspace.root
	}
	if len(repo) == 0 {
		cut := max(strings.last_index_byte(path, '/'), strings.last_index_byte(path, '\\'))
		if cut > 0 {
			repo = path[:cut]
		}
	}
	if len(repo) == 0 {
		log_message(e, "workspace.worktree-remove: no repository root")
		return
	}
	_ = git_start_op(e, repo, {"worktree", "remove", "--force", path}, then = .Rescan_Projects)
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

// One row per match from background `rg --vimgrep` (or `grep -R` fallback). See search_async.odin.
@(private)
fill_search_rows :: proc(e: ^Editor, workspace: ^model.Workspace) {
	if workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		return
	}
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
		rel, line_number, col, content, ok := parse_search_match_line(line, query, e.search.results_rg)
		if !ok {
			continue
		}
		if len(content) > SEARCH_MAX_LABEL {
			cut := SEARCH_MAX_LABEL
			for cut > 0 && content[cut] & 0xC0 == 0x80 {
				cut -= 1
			}
			content = content[:cut]
		}
		label := picker_own_printf(e, "%s:%d:%d: %s", rel, line_number, col + 1, content)
		path := picker_own(e, join_path(workspace.root, rel))
		append(
			&e.picker.items,
			Picker_Row{label = label, icon = oil_file_icon(rel), path = path, line = line_number - 1, col = col},
		)
	}
}

// Parses `rg --vimgrep` (`path:line:col:text`) or grep (`path:line:text`) output.
@(private)
parse_search_match_line :: proc(line, query: string, from_rg: bool) -> (rel: string, line_number, col: int, content: string, ok: bool) {
	if len(line) == 0 {
		return
	}
	path, rest, found := split_once(line, ':')
	if !found {
		return
	}
	if strings.has_prefix(path, `.\`) {
		path = path[2:]
	} else if strings.has_prefix(path, "./") {
		path = path[2:]
	}
	number, after_num, has_num := split_once(rest, ':')
	parsed_line, parsed := strconv.parse_int(number)
	if !has_num || !parsed || parsed_line < 1 {
		return
	}
	rel = path
	line_number = parsed_line
	if from_rg {
		col_text, body, has_col := split_once(after_num, ':')
		col_num, col_ok := strconv.parse_int(col_text)
		if has_col && col_ok && col_num >= 1 {
			content = strings.trim_left_space(body)
			col = col_num - 1
			ok = true
			return
		}
		// Malformed vimgrep: treat remainder as grep-style text.
		content = strings.trim_left_space(after_num)
	} else {
		content = strings.trim_left_space(after_num)
	}
	col = search_match_column(content, query)
	ok = true
	return
}

@(private)
search_match_column :: proc(line_text, query: string) -> int {
	if len(query) == 0 {
		return 0
	}
	lower_line := strings.to_lower(line_text, context.temp_allocator)
	lower_query := strings.to_lower(query, context.temp_allocator)
	if at := strings.index(lower_line, lower_query); at >= 0 {
		return at
	}
	return 0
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

// workspace.delete: from workspace.switch, closes the selected open Workspace (Ctrl+d); while the
// Dock is focused, closes the active Project Workspace; otherwise opens the delete picker.
// On workspace.dashboard, Ctrl+d routes to worktree remove (Rust picker extra).
@(private)
workspace_delete :: proc(e: ^Editor) {
	if e.picker.open {
		if e.picker.source == .Worktrees {
			workspace_worktree_remove(e)
			return
		}
		// Rust workspace.switch extra: only open-workspace rows delete; Create New / projects noop.
		if e.picker.source == .Workspaces {
			if row, ok := picker_selected_row(e); ok && !row.divider && row.workspace >= 0 {
				index := row.workspace
				close_picker(e)
				_ = close_workspace(e, index)
			}
		}
		return
	}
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
// Workspace Dock and Right enters the ACP Dock (when it has sessions). An open Popup takes Down
// focus from a Pane and releases it on Up or Left (Rust `move_workspace_window`).
@(private)
workspace_window :: proc(e: ^Editor, direction: Window_Direction) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	if workspace.popup.open {
		if model.popup_focused(workspace) {
			if direction == .Up || direction == .Left {
				workspace.popup.focused = false
			}
			return
		}
		if direction == .Down {
			workspace.popup.focused = true
			e.dock.focused = false
			e.acp_dock.focused = false
			return
		}
	}
	sideways := direction == .Left || direction == .Right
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
