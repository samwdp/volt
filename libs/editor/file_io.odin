package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "clients:lsp_client"
import "libs:buffer"
import "libs:model"

// File Buffer load and save: the one place that knows about line endings, the saved generation
// (dirty tracking) and atomic writes.

// A Buffer in a specific Workspace.
Buffer_Ref :: struct {
	workspace: model.Workspace_Id,
	buffer:    model.Buffer_Id,
	// `text.edit_gen` the reference was taken at (0 when not tracked).
	gen:       u64,
}

// Loads `data` into File Buffer `b`: CRLF (and lone CR) normalize to `\n` via `buffer.load`
// (remembered so saving restores CRLF). Cursor starts at the top; Buffer is clean.
load_file_buffer :: proc(b: ^model.Buffer, data: string) {
	// Prefer CRLF on save when the file used `\r\n`; bare CR also counts as Windows-ish.
	b.crlf = strings.contains(data, "\r\n") || (strings.contains(data, "\r") && !strings.contains(data, "\n"))
	buffer.load(&b.text, data)
	buffer.set_cursor(&b.text, 0)
	b.saved_gen = b.text.edit_gen
}

// Writes File Buffer `b` to its path through a temp file and rename, so a failed write never
// truncates the original. Restores CRLF line endings. Marks the Buffer clean on success.
write_file_buffer :: proc(b: ^model.Buffer) -> bool {
	if b == nil || b.kind != .File || len(b.path) == 0 {
		return false
	}
	contents := buffer.contents(&b.text, context.temp_allocator)
	if b.crlf {
		contents, _ = strings.replace_all(contents, "\n", "\r\n", context.temp_allocator)
	}
	// Temp lives under the OS temp dir — never beside the file. A sibling `*.volt-save~`
	// trips Roslyn's project file watcher (and other LSPs) while the real path is renamed.
	temp_dir := os.temp_directory(context.temp_allocator) or_else "."
	temp := filepath.join(
		{temp_dir, fmt.tprintf("volt-save-%d-%s", int(b.id), filepath.base(b.path))},
		context.temp_allocator,
	) or_else fmt.tprintf("%s.volt-save~", b.path)
	if os.write_entire_file(temp, contents) != nil {
		os.remove(temp)
		return false
	}
	if os.rename(temp, b.path) != nil {
		os.remove(temp)
		// Rename can fail across volumes or on locked targets: fall back to a direct write.
		if os.write_entire_file(b.path, contents) != nil {
			return false
		}
	}
	b.saved_gen = b.text.edit_gen
	return true
}

// Whether File Buffer `b` differs from what was last loaded or saved.
buffer_modified :: proc(b: ^model.Buffer) -> bool {
	return model.buffer_dirty(b)
}

// File Buffers with unsaved edits, across every Workspace.
unsaved_buffer_count :: proc(e: ^Editor) -> int {
	count := 0
	for &w in e.model.window.workspaces {
		for &b in w.buffers {
			if model.buffer_dirty(&b) {
				count += 1
			}
		}
	}
	return count
}

// Window close with unsaved File Buffers: logs the warning and returns true (the caller keeps
// running). False when nothing is unsaved.
warn_unsaved_quit :: proc(e: ^Editor) -> bool {
	unsaved := unsaved_buffer_count(e)
	if unsaved == 0 {
		return false
	}
	log_message(e, fmt.tprintf(UNSAVED_QUIT_FMT, unsaved))
	return true
}

// Creates (if missing) and opens the file a Files picker query names, relative to the Project
// Workspace root: `notes/todo.md` makes `notes/` and an empty `todo.md`, then focuses it.
//
// Same outcome as Rust's `create_workspace_file_from_query`, with its gaps closed:
// - `\` is accepted as a separator, so a Windows path typed by habit lands in the same place.
// - Drive-relative paths (`C:foo`) and any `:` are refused as well as absolute ones; Rust's
//   `is_absolute` lets `C:foo` through and `join` then escapes the root.
// - A trailing separator (`notes/`) is refused instead of creating a file called `notes`.
// - An existing directory at the path is refused instead of failing in `File::create`.
// Validation and creation are split so the picker can close only once the path is accepted.

// Resolves a Files picker query to an absolute path under the Project Workspace root. A refusal
// logs why and returns false; the caller keeps the picker open so the query can be fixed.
workspace_file_path :: proc(e: ^Editor, query: string) -> (path, rel: string, ok: bool) {
	rel, _ = strings.replace_all(strings.trim_space(query), "\\", "/", context.temp_allocator)
	if len(rel) == 0 {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		log_message(e, "files: new files need a Project Workspace")
		return
	}
	if strings.has_prefix(rel, "/") || strings.contains_rune(rel, ':') {
		log_message(e, fmt.tprintf("files: path must be relative to the project: %s", rel))
		return
	}
	if strings.has_suffix(rel, "/") {
		log_message(e, fmt.tprintf("files: path must name a file: %s", rel))
		return
	}
	for part in strings.split(rel, "/", context.temp_allocator) {
		if part == ".." {
			log_message(e, fmt.tprintf("files: path must not contain `..`: %s", rel))
			return
		}
	}
	path = join_path(workspace.root, rel)
	if os.is_dir(path) {
		log_message(e, fmt.tprintf("files: %s is a directory", rel))
		return
	}
	return path, rel, true
}

// Creates `path` (and its parent directories) when missing, then opens it focused. An existing
// file (untracked, so not a picker row) is opened untouched, never truncated.
create_workspace_file :: proc(e: ^Editor, path, rel: string) -> bool {
	if !os.exists(path) {
		if dir := filepath.dir(path); len(dir) > 0 {
			if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) {
				log_message(e, fmt.tprintf("files: cannot create %s: %v", dir, err))
				return false
			}
		}
		if err := os.write_entire_file(path, []u8{}); err != nil {
			log_message(e, fmt.tprintf("files: cannot create %s: %v", rel, err))
			return false
		}
		log_message(e, fmt.tprintf("files: created %s", rel))
		lsp_notify_disk_changes(e, {lsp_client.File_Change{path = path, kind = .Created}})
	}
	return open_file(e, path)
}
