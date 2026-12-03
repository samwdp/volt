package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "clients:lsp_client"
import "libs:buffer"
import "libs:model"

// Oil edit-to-apply: a Directory Buffer is editable text. Changes apply when leaving Insert
// (Escape → Normal), on line delete (`dd`), on directory paste (`p` of a yanked entry), and on
// `:w`. The listing as loaded is the snapshot; applying compares entry names:
//   - names only in the edit are created (`name/` makes a directory; `a/b.txt` makes parents),
//   - names only in the snapshot are deleted,
//   - when as many names were removed as added, they pair up in order as renames/moves.
// Permanent deletes via `:w` still ask once; Escape/`dd` apply immediately (Recycle Bin when
// trash is on). `yy` then `p` in another listing copies by basename (Rust parity).

Oil_Op :: enum {
	Create_File,
	Create_Dir,
	Delete,
	Rename,
}

Oil_Action :: struct {
	op:     Oil_Op,
	from:   string, // absolute (temp memory)
	to:     string,
	is_dir: bool,
}

// One yanked oil entry (absolute path) for FS copy on `p`.
Oil_Yank_Entry :: struct {
	path:   string, // owned
	is_dir: bool,
}

// Entry names of a listing: trimmed non-empty lines.
@(private)
oil_names :: proc(text: string) -> [dynamic]string {
	names := make([dynamic]string, context.temp_allocator)
	for line in strings.split_lines(text, context.temp_allocator) {
		name := oil_strip_icon(strings.trim_space(line))
		if len(name) > 0 && name != "../" && name != ".." {
			append(&names, name)
		}
	}
	return names
}

@(private)
contains_name :: proc(names: []string, name: string) -> bool {
	for n in names {
		if n == name {
			return true
		}
	}
	return false
}

// The filesystem changes that turn `before` into `after` under `dir`; an error text when the edit
// cannot be applied (duplicates, a file renamed to a directory path, names leaving `dir`).
oil_plan :: proc(dir, before, after: string) -> (actions: [dynamic]Oil_Action, err: string) {
	actions = make([dynamic]Oil_Action, context.temp_allocator)
	old := oil_names(before)
	new := oil_names(after)
	for name, i in new {
		if contains_name(new[:i], name) {
			return actions, fmt.tprintf("duplicate entry %q", name)
		}
		clean := strings.trim_right(name, "/")
		bad := len(clean) == 0 || filepath.is_abs(clean) || strings.contains_any(clean, ":\\")
		for part in strings.split(clean, "/", context.temp_allocator) {
			bad ||= part == ".." || part == "." || len(part) == 0
		}
		if bad {
			return actions, fmt.tprintf("invalid entry %q", name)
		}
	}
	removed := make([dynamic]string, context.temp_allocator)
	added := make([dynamic]string, context.temp_allocator)
	for name in old {
		if !contains_name(new[:], name) {
			append(&removed, name)
		}
	}
	for name in new {
		if !contains_name(old[:], name) {
			append(&added, name)
		}
	}
	full :: proc(dir, name: string) -> string {
		return join_path(dir, strings.trim_right(name, "/"))
	}
	renames := len(removed) if len(removed) > 0 && len(removed) == len(added) else 0
	for i in 0 ..< renames {
		src_dir := strings.has_suffix(removed[i], "/")
		if !src_dir && strings.has_suffix(added[i], "/") {
			return actions, fmt.tprintf("cannot move file %q to directory path %q", removed[i], added[i])
		}
		append(&actions, Oil_Action{op = .Rename, from = full(dir, removed[i]), to = full(dir, added[i]), is_dir = src_dir})
	}
	for name in removed[renames:] {
		append(&actions, Oil_Action{op = .Delete, from = full(dir, name), is_dir = strings.has_suffix(name, "/")})
	}
	for name in added[renames:] {
		is_dir := strings.has_suffix(name, "/")
		append(&actions, Oil_Action{op = .Create_Dir if is_dir else .Create_File, to = full(dir, name), is_dir = is_dir})
	}
	return actions, ""
}

// Runs `actions` in order; stops at the first failure and returns its message.
oil_apply_actions :: proc(actions: []Oil_Action, trash := false) -> string {
	for a in actions {
		switch a.op {
		case .Rename:
			if os.exists(a.to) {
				return fmt.tprintf("cannot move %s: %s exists", a.from, a.to)
			}
			_ = os.make_directory_all(filepath.dir(a.to))
			if os.rename(a.from, a.to) != nil {
				return fmt.tprintf("cannot move %s", a.from)
			}
		case .Delete:
			failed: bool
			if trash {
				failed = !oil_trash(a.from)
			} else {
				failed = os.remove_all(a.from) != nil if a.is_dir else os.remove(a.from) != nil
			}
			if failed {
				return fmt.tprintf("cannot delete %s", a.from)
			}
		case .Create_Dir:
			if err := os.make_directory_all(a.to); err != nil && err != .Exist {
				return fmt.tprintf("cannot create %s", a.to)
			}
		case .Create_File:
			if os.exists(a.to) {
				return fmt.tprintf("cannot create %s: it exists", a.to)
			}
			_ = os.make_directory_all(filepath.dir(a.to))
			if os.write_entire_file(a.to, []u8{}) != nil {
				return fmt.tprintf("cannot create %s", a.to)
			}
		}
	}
	return ""
}

oil_yank_clear :: proc(e: ^Editor) {
	for entry in e.oil_yank {
		delete(entry.path)
	}
	clear(&e.oil_yank)
}

// Remembers absolute paths for the yanked oil lines so `p` in another listing can FS-copy them.
@(private)
oil_yank_capture :: proc(e: ^Editor, b: ^model.Buffer, first, last_end: int) {
	oil_yank_clear(e)
	if b == nil || b.kind != .Directory || len(b.path) == 0 {
		return
	}
	text, ok := buffer.text_slice(&b.text, first, last_end, context.temp_allocator)
	if !ok {
		return
	}
	for line in strings.split_lines(text, context.temp_allocator) {
		name := oil_strip_icon(strings.trim_space(line))
		if len(name) == 0 || name == "../" || name == ".." {
			continue
		}
		is_dir := strings.has_suffix(name, "/")
		abs := join_path(b.path, strings.trim_right(name, "/"))
		if !os.exists(abs) {
			continue
		}
		append(&e.oil_yank, Oil_Yank_Entry{path = strings.clone(abs), is_dir = is_dir || os.is_dir(abs)})
	}
}

@(private)
oil_copy_recursive :: proc(from, to: string) -> string {
	if os.is_dir(from) {
		if err := os.make_directory_all(to); err != nil && err != .Exist {
			return fmt.tprintf("cannot create %s", to)
		}
		infos, err := os.read_all_directory_by_path(from, context.temp_allocator)
		if err != nil {
			return fmt.tprintf("cannot read %s", from)
		}
		for info in infos {
			src := join_path(from, info.name)
			dst := join_path(to, info.name)
			if msg := oil_copy_recursive(src, dst); len(msg) > 0 {
				return msg
			}
		}
		return ""
	}
	_ = os.make_directory_all(filepath.dir(to))
	data, err := os.read_entire_file(from, context.temp_allocator)
	if err != nil {
		return fmt.tprintf("cannot read %s", from)
	}
	if os.write_entire_file(to, data) != nil {
		return fmt.tprintf("cannot copy to %s", to)
	}
	return ""
}

// Copies yanked oil entries into the focused Directory Buffer's root (basename only).
@(private)
oil_paste_yank :: proc(e: ^Editor, b: ^model.Buffer) -> bool {
	if b == nil || b.kind != .Directory || len(e.oil_yank) == 0 {
		return false
	}
	for entry in e.oil_yank {
		name := path_base(entry.path)
		if len(name) == 0 {
			log_message(e, fmt.tprintf("oil: cannot copy %s: missing name", entry.path))
			return false
		}
		dest := join_path(b.path, name)
		if os.exists(dest) {
			log_message(e, fmt.tprintf("oil: copy target %s already exists", dest))
			return false
		}
		if msg := oil_copy_recursive(entry.path, dest); len(msg) > 0 {
			log_message(e, strings.concatenate({"oil: ", msg}, context.temp_allocator))
			return false
		}
	}
	cursor := b.text.cursor
	path := strings.clone(b.path, context.temp_allocator)
	open_directory(e, path)
	if focused := model.focused_buffer(&e.model); focused != nil {
		buffer.set_cursor(&focused.text, min(cursor, buffer.length(&focused.text)))
	}
	log_message(e, fmt.tprintf("oil: copied %d entr%s", len(e.oil_yank), "y" if len(e.oil_yank) == 1 else "ies"))
	return true
}

// Esc after workspace.clone prompts: typed oil line → `git clone`.
@(private)
oil_apply_pending_clone :: proc(e: ^Editor, b: ^model.Buffer) -> bool {
	if !e.pending_clone.active || e.pending_clone.buffer != b.id {
		return false
	}
	url := strings.clone(e.pending_clone.url, context.temp_allocator)
	bare := e.pending_clone.bare
	line := e.pending_clone.line
	clear_pending_clone(e)
	lines := strings.split_lines(buffer.contents(&b.text, context.temp_allocator), context.temp_allocator)
	name := ""
	if line >= 0 && line < len(lines) {
		name = oil_strip_icon(strings.trim_space(lines[line]))
		name = strings.trim_right(name, "/")
	}
	if len(name) == 0 {
		git_report(e, .Error, "workspace.clone: directory name is required")
		return true
	}
	dir := name if filepath.is_abs(name) else join_path(b.path, name)
	if os.exists(dir) {
		git_report(e, .Error, fmt.tprintf("workspace.clone: path already exists: %s", dir))
		return true
	}
	parent := b.path
	dest := dir
	args: [dynamic]string
	args.allocator = context.temp_allocator
	append(&args, "clone")
	if bare {
		append(&args, "--bare")
	}
	append(&args, "--progress", url, dest)
	delete(e.git.op_open_path, e.model.allocator)
	delete(e.git.op_open_name, e.model.allocator)
	e.git.op_open_path = strings.clone(dest, e.model.allocator)
	e.git.op_open_name = strings.clone(path_base(dest), e.model.allocator)
	e.git.op_clone_bare = bare
	if !git_start_op(e, parent, args[:], then = .Finish_Clone) {
		delete(e.git.op_open_path, e.model.allocator)
		delete(e.git.op_open_name, e.model.allocator)
		e.git.op_open_path = ""
		e.git.op_open_name = ""
		e.git.op_clone_bare = false
	}
	return true
}

// Esc after "+ new worktree" branch pick: typed oil line → `git worktree add`.
@(private)
oil_apply_pending_worktree :: proc(e: ^Editor, b: ^model.Buffer) -> bool {
	if !e.pending_worktree.active || e.pending_worktree.buffer != b.id {
		return false
	}
	pending := e.pending_worktree
	remote := strings.clone(pending.remote_branch, context.temp_allocator)
	local := strings.clone(pending.local_branch, context.temp_allocator)
	create_new := pending.create_new_branch
	line := pending.line
	clear_pending_worktree(e)
	lines := strings.split_lines(buffer.contents(&b.text, context.temp_allocator), context.temp_allocator)
	name := ""
	if line >= 0 && line < len(lines) {
		name = oil_strip_icon(strings.trim_space(lines[line]))
		name = strings.trim_right(name, "/")
	}
	if len(name) == 0 {
		git_report(e, .Error, "git: worktree directory name is required")
		return true
	}
	workspace := model.active_workspace(&e.model)
	root := workspace.root if workspace != nil else ""
	if len(root) == 0 {
		git_report(e, .Error, "git: no Project Workspace for worktree add")
		return true
	}
	dir := name if filepath.is_abs(name) else join_path(b.path, name)
	_ = git_create_worktree_at(e, root, remote, local, dir, create_new)
	return true
}

// Applies dirty oil edits. When `confirm_deletes` is true and trash is off, the first call with
// deletes only warns (second identical `:w` applies). Escape/`dd` pass false.
@(private)
oil_apply_now :: proc(e: ^Editor, b: ^model.Buffer, confirm_deletes: bool) -> bool {
	if b == nil || b.kind != .Directory {
		return false
	}
	if oil_apply_pending_clone(e, b) {
		return true
	}
	if oil_apply_pending_worktree(e, b) {
		return true
	}
	after := buffer.contents(&b.text, context.temp_allocator)
	actions, err := oil_plan(b.path, b.listing, after)
	if len(err) > 0 {
		log_message(e, strings.concatenate({"oil: ", err}, context.temp_allocator))
		return false
	}
	if len(actions) == 0 {
		b.saved_gen = b.text.edit_gen
		return true
	}
	workspace := model.active_workspace(&e.model)
	confirm := Buffer_Ref{workspace.id if workspace != nil else 0, b.id, b.text.edit_gen}
	deletes := 0
	first_delete := ""
	for a in actions {
		if a.op == .Delete {
			if deletes == 0 {
				first_delete = path_base(a.from)
			}
			deletes += 1
		}
	}
	if confirm_deletes && deletes > 0 && !e.oil.trash && e.oil_confirm != confirm {
		e.oil_confirm = confirm
		more := fmt.tprintf(" and %d more", deletes - 1) if deletes > 1 else ""
		log_message(e, fmt.tprintf("oil: this deletes %s%s. :w again to apply", first_delete, more))
		return false
	}
	e.oil_confirm = {}
	failure := oil_apply_actions(actions[:], e.oil.trash)
	if len(failure) == 0 && deletes > 0 && e.oil.trash {
		more := fmt.tprintf(" and %d more", deletes - 1) if deletes > 1 else ""
		log_message(e, fmt.tprintf("oil: moved %s%s to the Recycle Bin", first_delete, more))
	}
	cursor := b.text.cursor
	path := strings.clone(b.path, context.temp_allocator)
	open_directory(e, path)
	if focused := model.focused_buffer(&e.model); focused != nil {
		buffer.set_cursor(&focused.text, min(cursor, buffer.length(&focused.text)))
	}
	if len(failure) > 0 {
		log_message(e, strings.concatenate({"oil: ", failure}, context.temp_allocator))
		return false
	}
	lsp_notify_oil_actions(e, actions[:])
	log_message(e, fmt.tprintf("oil: applied %d change(s)", len(actions)))
	maybe_finish_workspace_create(e, actions[:])
	return true
}

@(private)
lsp_notify_oil_actions :: proc(e: ^Editor, actions: []Oil_Action) {
	changes: [dynamic]lsp_client.File_Change
	changes.allocator = context.temp_allocator
	for a in actions {
		switch a.op {
		case .Create_File, .Create_Dir:
			append(&changes, lsp_client.File_Change{path = a.to, kind = .Created})
		case .Delete:
			append(&changes, lsp_client.File_Change{path = a.from, kind = .Deleted})
		case .Rename:
			append(&changes, lsp_client.File_Change{path = a.from, kind = .Deleted})
			append(&changes, lsp_client.File_Change{path = a.to, kind = .Created})
		}
	}
	lsp_notify_disk_changes(e, changes[:])
}

// After "+ Create New": a sole Create_Dir triggers `git init` and opens the new Project Workspace.
@(private)
maybe_finish_workspace_create :: proc(e: ^Editor, actions: []Oil_Action) {
	if !e.pending_workspace_create {
		return
	}
	if len(actions) != 1 || actions[0].op != .Create_Dir {
		return
	}
	e.pending_workspace_create = false
	start_workspace_git_init(e, actions[0].to)
}

// True when `b` is the text of the focused Directory Buffer.
@(private)
oil_buffer_of :: proc(e: ^Editor, b: ^buffer.Buffer) -> ^model.Buffer {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Directory || &focused.text != b {
		return nil
	}
	return focused
}

// Applies oil edits after Insert→Normal, `dd`, `r`, or a text paste into a listing.
@(private)
oil_maybe_apply :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if listing := oil_buffer_of(e, b); listing != nil {
		oil_apply_now(e, listing, false)
	}
}

// `:w` in a Directory Buffer. True when the listing was applied (or had nothing to apply).
oil_save :: proc(e: ^Editor, b: ^model.Buffer) -> bool {
	return oil_apply_now(e, b, true)
}
