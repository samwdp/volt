package editor

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:buffer"
import "libs:git"
import "libs:input"
import "libs:model"
import nfs "libs:editor/nerd_font_symbols"

// The `*git-status*` Buffer: a magit-style view of the repository built from one snapshot.
// Sections (in order): Status headers, In progress, Staged, Unstaged, Untracked, Stashes,
// Unpulled, Unpushed, Remote, Recent commits, Commit. Tab folds a section (or shows the diff of
// the row); Enter opens the row; `?` lists every key. Keys and prefixes live in GIT_BINDINGS
// (git_keys.odin), which also drives the `?` help and the prefix hint.

GIT_DIFF_NAME :: "*git-diff*"
GIT_LOG_NAME :: "*git-log*"
GIT_STASH_NAME :: "*git-stash*"
GIT_HELP_NAME :: "*git-help*"
// Recent commits shown in the status Buffer and commits offered by pickers.
GIT_LOG_LIMIT :: 10
GIT_LOG_VIEW_LIMIT :: 200

// Nerd Font codicons used by the status Buffer (same glyphs as the Rust editor).
GIT_ICON_BRANCH :: nfs.DEV_GIT_BRANCH
GIT_ICON_ADDED :: nfs.COD_DIFF_ADDED
GIT_ICON_MODIFIED :: nfs.COD_DIFF_MODIFIED
GIT_ICON_REMOVED :: nfs.COD_DIFF_REMOVED
GIT_ICON_RENAMED :: nfs.COD_DIFF_RENAMED
GIT_ICON_COPIED :: nfs.COD_ARROW_SWAP
GIT_ICON_UPDATED :: nfs.COD_SYNC
GIT_ICON_FILE :: nfs.COD_FILE
GIT_ICON_HISTORY :: nfs.COD_HISTORY
GIT_ICON_LOADING :: nfs.COD_LOADING
GIT_ICON_CHECK :: nfs.COD_CHECK
GIT_ICON_COMMIT :: nfs.COD_GIT_COMMIT
GIT_ICON_DOWN :: nfs.COD_ARROW_DOWN
GIT_ICON_UP :: nfs.COD_ARROW_UP
GIT_ICON_TAG :: nfs.COD_TAG

// Theme tokens (themes/*.toml `git.status.*`).
TOKEN_SECTION_HEADER :: "git.status.section.header"
TOKEN_SECTION_COUNT :: "git.status.section.count"
TOKEN_HEADER_LABEL :: "git.status.header.label"
TOKEN_HEADER_VALUE :: "git.status.header.value"
TOKEN_HEADER_HASH :: "git.status.header.hash"
TOKEN_HEADER_SUMMARY :: "git.status.header.summary"
TOKEN_IN_PROGRESS :: "git.status.in-progress"
TOKEN_ENTRY_ADDED :: "git.status.entry.added"
TOKEN_ENTRY_MODIFIED :: "git.status.entry.modified"
TOKEN_ENTRY_DELETED :: "git.status.entry.deleted"
TOKEN_ENTRY_RENAMED :: "git.status.entry.renamed"
TOKEN_ENTRY_COPIED :: "git.status.entry.copied"
TOKEN_ENTRY_UPDATED :: "git.status.entry.updated"
TOKEN_ENTRY_CHANGED :: "git.status.entry.changed"
TOKEN_ENTRY_UNTRACKED :: "git.status.entry.untracked"
TOKEN_ENTRY_PATH :: "git.status.entry.path"
TOKEN_COMMIT_HASH :: "git.status.commit.hash"
TOKEN_COMMIT_SUMMARY :: "git.status.commit.summary"
TOKEN_STASH_NAME :: "git.status.stash.name"
TOKEN_STASH_SUMMARY :: "git.status.stash.summary"
TOKEN_COMMAND :: "git.status.command"
TOKEN_MESSAGE :: "git.status.message"

Git_Section_Id :: enum u8 {
	Headers,
	In_Progress,
	Staged,
	Unstaged,
	Untracked,
	Stashes,
	Unpulled,
	Unpushed,
	Remote,
	Recent,
	Commit,
}

// What a row stands for, and so what the keys do on it.
Git_Row_Action :: enum u8 {
	None,
	// `detail` is a path relative to the root.
	Stage_File,
	Unstage_File,
	// `detail` is a commit id.
	Show_Commit,
	// `detail` is a stash name (`stash@{0}`).
	Show_Stash,
	Commit_Open,
}

Git_Row_Kind :: enum u8 {
	Spacer,
	Header,
	Item,
}

// One line of the status Buffer.
Git_Row :: struct {
	kind:    Git_Row_Kind,
	section: Git_Section_Id,
	action:  Git_Row_Action,
	// Path, commit id or stash name (arena memory); empty when none.
	detail:  string,
	// The index status letter of a staged row ('A' for an added file).
	code:    u8,
}

// A piece of a rendered line and its theme token.
Git_Seg :: struct {
	text:  string,
	token: string,
}

Git_Item :: struct {
	segs:   [dynamic]Git_Seg,
	action: Git_Row_Action,
	detail: string,
	code:   u8,
}

Git_Section :: struct {
	id:    Git_Section_Id,
	title: [dynamic]Git_Seg,
	items: [dynamic]Git_Item,
}

// Everything the status Buffer shows, read in one refresh.
Git_Snapshot :: struct {
	root:        string,
	git_dir:     string,
	status:      git.Repo_Status,
	head:        git.Log_Entry,
	has_head:    bool,
	upstream:    string,
	push_remote: string,
	tag:         string,
	recent:      [dynamic]git.Log_Entry,
	unpulled:    [dynamic]git.Log_Entry,
	unpushed:    [dynamic]git.Log_Entry,
	stashes:     [dynamic]git.Stash_Entry,
	in_progress: [dynamic]string,
}

// What a running git operation does when it exits successfully.
Git_Op_Then :: enum u8 {
	Refresh,
	// `merge --squash` and `merge --no-commit --edit`: open the commit message next.
	Open_Commit,
	// `git init` after "+ Create New": open the new directory as a Project Workspace.
	Open_Workspace,
	// `git worktree remove`: refresh status and rescan discovered projects.
	Rescan_Projects,
	// Dashboard "+ new worktree": after streamed `fetch --prune`, open the branch picker.
	Open_Worktree_Branches,
	// `workspace.clone`: after streamed clone, configure bare fetch + open workspace/dashboard.
	Finish_Clone,
}

Git_State :: struct {
	// Holds the snapshot, sections and rows; reset on every refresh.
	arena:            virtual.Arena,
	arena_ready:      bool,
	snapshot:         Git_Snapshot,
	has_snapshot:     bool,
	sections:         [dynamic]Git_Section,
	// One entry per line of the status Buffer.
	rows:             [dynamic]Git_Row,
	// The status Buffer the rows describe, and its text generation after the last fill.
	status_workspace: model.Workspace_Id,
	status_buffer:    model.Buffer_Id,
	status_gen:       u64,
	// The repository changed while the status Buffer was not focused; refill when it is.
	stale:            bool,
	// Folded sections; kept across refreshes like magit.
	collapsed:        bit_set[Git_Section_Id],
	// Pending prefix key (`c`, `P`, `f`, …) and when it was pressed (`Vim.clock_ms`).
	prefix:           Git_Prefix,
	prefix_ms:        u64,
	// Destructive command waiting for its key again on the same rows and status text.
	confirm_cmd:      Git_Cmd,
	confirm_line:     int,
	confirm_gen:      u64,
	// The diff Buffer, the file it shows (relative, owned) and whether it is the staged diff;
	// only set by a single-file diff, which is what hunk staging needs.
	diff_buffer:      model.Buffer_Id,
	diff_path:        string,
	diff_cached:      bool,
	// The git command behind each git view Buffer (diff, log, stash), so `g` can re-run it.
	views:            [dynamic]Git_View,
	// Running streamed git operation (push, pull, merge, …).
	op:               Owned_Process_Id,
	op_alive:         bool,
	op_then:          Git_Op_Then,
	// Owned path/name for `Open_Workspace` / `Finish_Clone` after a successful streamed op.
	op_open_path:     string,
	op_open_name:     string,
	// `Finish_Clone`: bare clone needs fetch refspec + dashboard.
	op_clone_bare:    bool,
	// Ref picker (branches or commits) and what selecting a row does.
	ref_action:       Git_Ref_Action,
	// Non-zero while `+ new worktree` oil flow owns the branch picker (oil Directory Buffer id).
	worktree_oil_buffer: model.Buffer_Id,
	// First ctrl+c of the commit buffer's ctrl+c ctrl+c / ctrl+c ctrl+k.
	ctrl_c_pending:   bool,
	// Git editor bridge: request directory (owned) and the file git is waiting on (owned).
	editor_dir:       string,
	editor_file:      string,
}

@(private)
git_arena_allocator :: proc(e: ^Editor) -> runtime.Allocator {
	if !e.git.arena_ready {
		_ = virtual.arena_init_growing(&e.git.arena)
		e.git.arena_ready = true
	}
	return virtual.arena_allocator(&e.git.arena)
}

@(private)
git_state_destroy :: proc(e: ^Editor) {
	if e.git.arena_ready {
		virtual.arena_destroy(&e.git.arena)
	}
	delete(e.git.diff_path, e.model.allocator)
	git_views_destroy(e)
	git_editor_bridge_destroy(e)
	e.git = {}
}

// Reads the whole repository state for `root`. Strings live in the git arena.
@(private)
git_read_snapshot :: proc(root: string, allocator: runtime.Allocator) -> (snap: Git_Snapshot, err: string, ok: bool) {
	context.allocator = allocator
	snap.root = strings.clone(root)
	status_text, status_ok := git.command(root, {"status", "--porcelain=v1", "--branch", "-uall", "-z"})
	if !status_ok {
		return snap, strings.trim_space(status_text), false
	}
	snap.status = git.parse_status(status_text)
	if log_text, log_ok := git.command(root, {"log", "-n", fmt.tprint(GIT_LOG_LIMIT), "--oneline", "--no-decorate"}); log_ok {
		snap.recent = git.parse_log_oneline(log_text)
	}
	if len(snap.recent) > 0 {
		snap.head = snap.recent[0]
		snap.has_head = true
	}
	snap.upstream = snap.status.upstream
	if len(snap.status.branch) > 0 {
		ref := strings.concatenate({"refs/heads/", snap.status.branch}, context.temp_allocator)
		if refs, refs_ok := git.command(root, {"for-each-ref", "--format=%(upstream:short)%00%(push:short)", ref}); refs_ok {
			up, _, push := strings.partition(strings.trim_space(refs), "\x00")
			if len(snap.upstream) == 0 {
				snap.upstream = up
			}
			snap.push_remote = push
		}
	}
	if len(snap.push_remote) == 0 {
		snap.push_remote = snap.upstream
	}
	if tag, tag_ok := git.command(root, {"describe", "--tags", "--abbrev=0"}); tag_ok {
		snap.tag = strings.trim_space(tag)
	}
	if stash, stash_ok := git.command(root, {"stash", "list"}); stash_ok {
		snap.stashes = git.parse_stash_list(stash)
	}
	if dir, dir_ok := git.command(root, {"rev-parse", "--absolute-git-dir"}); dir_ok {
		snap.git_dir = strings.trim_space(dir)
		snap.in_progress = git.in_progress(snap.git_dir)
	}
	snap.unpulled.allocator = allocator
	snap.unpushed.allocator = allocator
	if snap.has_head && len(snap.upstream) > 0 {
		// One walk for both sides: `<` commits are only upstream, `>` only local.
		range := strings.concatenate({snap.upstream, "...HEAD"}, context.temp_allocator)
		if both, both_ok := git.command(root, {"log", "--left-right", "--oneline", "--no-decorate", range}); both_ok {
			for line in strings.split_lines(both, context.temp_allocator) {
				if len(line) < 3 {
					continue
				}
				hash, _, summary := strings.partition(line[1:], " ")
				entry := git.Log_Entry{hash, summary}
				if line[0] == '<' {
					append(&snap.unpulled, entry)
				} else {
					append(&snap.unpushed, entry)
				}
			}
		}
	}
	// Never under-count against the lists just read (Rust parity).
	snap.status.ahead = max(snap.status.ahead, len(snap.unpushed))
	snap.status.behind = max(snap.status.behind, len(snap.unpulled))
	return snap, "", true
}

@(private)
git_seg :: proc(segs: ^[dynamic]Git_Seg, text, token: string) {
	append(segs, Git_Seg{text, token})
}

@(private)
git_entry_style :: proc(code: u8) -> (icon, token: string) {
	switch code {
	case 'A':
		return GIT_ICON_ADDED, TOKEN_ENTRY_ADDED
	case 'D':
		return GIT_ICON_REMOVED, TOKEN_ENTRY_DELETED
	case 'M':
		return GIT_ICON_MODIFIED, TOKEN_ENTRY_MODIFIED
	case 'R':
		return GIT_ICON_RENAMED, TOKEN_ENTRY_RENAMED
	case 'C':
		return GIT_ICON_COPIED, TOKEN_ENTRY_COPIED
	case 'U':
		return GIT_ICON_UPDATED, TOKEN_ENTRY_UPDATED
	}
	return GIT_ICON_MODIFIED, TOKEN_ENTRY_CHANGED
}

@(private)
git_section_icon :: proc(id: Git_Section_Id) -> string {
	switch id {
	case .Headers:
		return GIT_ICON_BRANCH
	case .In_Progress:
		return GIT_ICON_LOADING
	case .Staged:
		return GIT_ICON_CHECK
	case .Unstaged:
		return GIT_ICON_MODIFIED
	case .Untracked:
		return GIT_ICON_FILE
	case .Stashes, .Recent:
		return GIT_ICON_HISTORY
	case .Unpulled, .Remote:
		return GIT_ICON_DOWN
	case .Unpushed:
		return GIT_ICON_UP
	case .Commit:
		return GIT_ICON_COMMIT
	}
	return GIT_ICON_COMMIT
}

// `icon Title (n)` with the count highlighted; `count < 0` leaves it out.
@(private)
git_new_section :: proc(id: Git_Section_Id, title: string, count := -1) -> Git_Section {
	s := Git_Section{id = id}
	git_seg(&s.title, fmt.aprintf("%s %s", git_section_icon(id), title), TOKEN_SECTION_HEADER)
	if count >= 0 {
		git_seg(&s.title, " (", TOKEN_SECTION_HEADER)
		git_seg(&s.title, fmt.aprint(count), TOKEN_SECTION_COUNT)
		git_seg(&s.title, ")", TOKEN_SECTION_HEADER)
	}
	return s
}

// `icon label` + segments: the common shape of every item line.
@(private)
git_item :: proc(icon, icon_token: string, action := Git_Row_Action.None, detail := "", code: u8 = 0) -> Git_Item {
	item := Git_Item{action = action, detail = detail, code = code}
	git_seg(&item.segs, icon, icon_token)
	git_seg(&item.segs, " ", "")
	return item
}

@(private)
git_commit_items :: proc(s: ^Git_Section, icon: string, entries: []git.Log_Entry) {
	for entry in entries {
		item := git_item(icon, TOKEN_COMMIT_HASH, .Show_Commit, entry.hash)
		git_seg(&item.segs, entry.hash, TOKEN_COMMIT_HASH)
		git_seg(&item.segs, " ", "")
		git_seg(&item.segs, entry.summary, TOKEN_COMMIT_SUMMARY)
		append(&s.items, item)
	}
}

// The section tree, ported from the Rust `status_sections` (same order, titles, icons and
// visibility rules). Allocates in the current context allocator (the git arena).
@(private)
git_build_sections :: proc(snap: ^Git_Snapshot) -> [dynamic]Git_Section {
	sections: [dynamic]Git_Section
	st := &snap.status

	headers := git_new_section(.Headers, "Status")
	{
		item := git_item(GIT_ICON_BRANCH, TOKEN_HEADER_LABEL)
		git_seg(&item.segs, "Head:", TOKEN_HEADER_LABEL)
		git_seg(&item.segs, " ", "")
		switch {
		case len(st.branch) > 0 && snap.has_head:
			git_seg(&item.segs, st.branch, TOKEN_HEADER_VALUE)
			git_seg(&item.segs, " ", "")
			git_seg(&item.segs, snap.head.hash, TOKEN_HEADER_HASH)
			git_seg(&item.segs, " ", "")
			git_seg(&item.segs, snap.head.summary, TOKEN_HEADER_SUMMARY)
		case len(st.branch) > 0:
			git_seg(&item.segs, st.branch, TOKEN_HEADER_VALUE)
		case snap.has_head:
			git_seg(&item.segs, snap.head.hash, TOKEN_HEADER_HASH)
			git_seg(&item.segs, " ", "")
			git_seg(&item.segs, snap.head.summary, TOKEN_HEADER_SUMMARY)
		case:
			git_seg(&item.segs, "<unknown>", TOKEN_HEADER_VALUE)
		}
		append(&headers.items, item)
	}
	if len(snap.upstream) > 0 {
		item := git_item(GIT_ICON_DOWN, TOKEN_HEADER_LABEL)
		git_seg(&item.segs, "Merge:", TOKEN_HEADER_LABEL)
		git_seg(&item.segs, " ", "")
		git_seg(&item.segs, snap.upstream, TOKEN_HEADER_VALUE)
		git_seg(&item.segs, " (ahead ", "")
		git_seg(&item.segs, fmt.aprint(st.ahead), TOKEN_SECTION_COUNT)
		git_seg(&item.segs, ", behind ", "")
		git_seg(&item.segs, fmt.aprint(st.behind), TOKEN_SECTION_COUNT)
		git_seg(&item.segs, ")", "")
		append(&headers.items, item)
	}
	if len(snap.push_remote) > 0 {
		item := git_item(GIT_ICON_UP, TOKEN_HEADER_LABEL)
		git_seg(&item.segs, "Push:", TOKEN_HEADER_LABEL)
		git_seg(&item.segs, " ", "")
		git_seg(&item.segs, snap.push_remote, TOKEN_HEADER_VALUE)
		append(&headers.items, item)
	}
	if len(snap.tag) > 0 {
		item := git_item(GIT_ICON_TAG, TOKEN_HEADER_LABEL)
		git_seg(&item.segs, "Tag:", TOKEN_HEADER_LABEL)
		git_seg(&item.segs, " ", "")
		git_seg(&item.segs, snap.tag, TOKEN_HEADER_VALUE)
		append(&headers.items, item)
	}
	append(&sections, headers)

	if len(snap.in_progress) > 0 {
		s := git_new_section(.In_Progress, "In progress")
		for line in snap.in_progress {
			item := git_item(GIT_ICON_LOADING, TOKEN_IN_PROGRESS)
			git_seg(&item.segs, line, TOKEN_IN_PROGRESS)
			append(&s.items, item)
		}
		append(&sections, s)
	}
	if len(st.staged) > 0 {
		s := git_new_section(.Staged, "Staged changes", len(st.staged))
		for entry in st.staged {
			icon, token := git_entry_style(entry.index)
			item := git_item(icon, token, .Unstage_File, entry.path, entry.index)
			git_seg(&item.segs, entry.path, TOKEN_ENTRY_PATH)
			append(&s.items, item)
		}
		append(&sections, s)
	}
	if len(st.unstaged) > 0 {
		s := git_new_section(.Unstaged, "Unstaged changes", len(st.unstaged))
		for entry in st.unstaged {
			icon, token := git_entry_style(entry.worktree)
			item := git_item(icon, token, .Stage_File, entry.path, entry.worktree)
			git_seg(&item.segs, entry.path, TOKEN_ENTRY_PATH)
			append(&s.items, item)
		}
		append(&sections, s)
	}
	if len(st.untracked) > 0 {
		s := git_new_section(.Untracked, "Untracked files", len(st.untracked))
		for path in st.untracked {
			item := git_item(GIT_ICON_FILE, TOKEN_ENTRY_UNTRACKED, .Stage_File, path, '?')
			git_seg(&item.segs, path, TOKEN_ENTRY_PATH)
			append(&s.items, item)
		}
		append(&sections, s)
	}
	if len(snap.stashes) > 0 {
		s := git_new_section(.Stashes, "Stashes", len(snap.stashes))
		for entry in snap.stashes {
			item := git_item(GIT_ICON_HISTORY, TOKEN_STASH_NAME, .Show_Stash, entry.name)
			git_seg(&item.segs, git_stash_display_name(entry.name), TOKEN_STASH_NAME)
			git_seg(&item.segs, " ", "")
			git_seg(&item.segs, entry.summary, TOKEN_STASH_SUMMARY)
			append(&s.items, item)
		}
		append(&sections, s)
	}
	if len(snap.upstream) > 0 && len(snap.unpulled) > 0 {
		s := git_new_section(.Unpulled, fmt.aprintf("Unpulled from %s", snap.upstream), len(snap.unpulled))
		git_commit_items(&s, GIT_ICON_DOWN, snap.unpulled[:])
		append(&sections, s)
	}
	if len(snap.upstream) > 0 && len(snap.unpushed) > 0 {
		s := git_new_section(.Unpushed, fmt.aprintf("Unpushed to %s", snap.upstream), len(snap.unpushed))
		git_commit_items(&s, GIT_ICON_UP, snap.unpushed[:])
		append(&sections, s)
	}
	if len(snap.upstream) > 0 {
		s := git_new_section(.Remote, "Remote")
		item := git_item(GIT_ICON_DOWN, TOKEN_COMMAND)
		git_seg(&item.segs, fmt.aprintf("Press F u to pull from %s.", snap.upstream), TOKEN_COMMAND)
		append(&s.items, item)
		append(&sections, s)
	}
	// Recent commits only when there is no tracking list to show instead.
	tracking_lists := len(snap.upstream) > 0 && (len(snap.unpulled) > 0 || len(snap.unpushed) > 0)
	if len(snap.recent) > 0 && !tracking_lists {
		s := git_new_section(.Recent, "Recent commits", len(snap.recent))
		git_commit_items(&s, GIT_ICON_HISTORY, snap.recent[:])
		append(&sections, s)
	}
	commit := git_new_section(.Commit, "Commit")
	if len(st.staged) == 0 {
		item := git_item(GIT_ICON_COMMIT, TOKEN_MESSAGE)
		git_seg(&item.segs, "No staged changes to commit.", TOKEN_MESSAGE)
		append(&commit.items, item)
	} else {
		item := git_item(GIT_ICON_COMMIT, TOKEN_COMMAND, .Commit_Open)
		git_seg(&item.segs, "Press c c to commit staged changes.", TOKEN_COMMAND)
		append(&commit.items, item)
	}
	append(&sections, commit)
	return sections
}

// `stash@{0}` → `stash[0]`.
@(private)
git_stash_display_name :: proc(name: string) -> string {
	if strings.has_prefix(name, "stash@{") && strings.has_suffix(name, "}") {
		return fmt.aprintf("stash[%s]", name[len("stash@{"):len(name) - 1])
	}
	return name
}

// Writes the sections into the status Buffer: text, one Git_Row per line and the colour spans.
// Folded sections show their header followed by " …".
@(private)
git_render_status :: proc(e: ^Editor, b: ^model.Buffer) {
	allocator := git_arena_allocator(e)
	e.git.rows = make([dynamic]Git_Row, allocator)
	text := strings.builder_make(context.temp_allocator)
	if b.highlights.allocator.procedure == nil {
		b.highlights.allocator = e.model.allocator
	}
	clear(&b.highlights)
	write :: proc(b: ^model.Buffer, text: ^strings.Builder, seg: Git_Seg) {
		start := strings.builder_len(text^)
		strings.write_string(text, seg.text)
		if len(seg.token) > 0 && len(seg.text) > 0 {
			append(&b.highlights, model.Highlight_Span{start = start, end = strings.builder_len(text^), token = seg.token})
		}
	}
	for &section, i in e.git.sections {
		if i > 0 {
			strings.write_byte(&text, '\n')
			append(&e.git.rows, Git_Row{kind = .Spacer, section = section.id})
		}
		for seg in section.title {
			write(b, &text, seg)
		}
		folded := section.id in e.git.collapsed
		if folded {
			write(b, &text, {" …", TOKEN_SECTION_COUNT})
		}
		strings.write_byte(&text, '\n')
		append(&e.git.rows, Git_Row{kind = .Header, section = section.id})
		if folded {
			continue
		}
		for item in section.items {
			strings.write_string(&text, "  ")
			for seg in item.segs {
				write(b, &text, seg)
			}
			strings.write_byte(&text, '\n')
			append(&e.git.rows, Git_Row{.Item, section.id, item.action, item.detail, item.code})
		}
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	buffer.load(&b.text, strings.to_string(text))
	buffer.set_cursor(&b.text, buffer.offset_of_line(&b.text, min(line, max(len(e.git.rows) - 1, 0))))
	b.saved_gen = b.text.edit_gen
	b.highlight_active = true
	b.highlight_gen = b.text.edit_gen
	e.git.status_gen = b.text.edit_gen
}

// Re-reads the repository and redraws the status Buffer `id` of `workspace`.
@(private)
fill_git_status :: proc(e: ^Editor, workspace: ^model.Workspace, id: model.Buffer_Id) {
	b := model.find_buffer(workspace, id)
	if b == nil {
		return
	}
	allocator := git_arena_allocator(e)
	free_all(allocator)
	e.git.rows = {}
	e.git.sections = {}
	e.git.has_snapshot = false
	e.git.status_workspace = workspace.id
	e.git.status_buffer = id
	e.git.stale = false
	message := ""
	if workspace.is_default || len(workspace.root) == 0 {
		message = "Git status requires a Project Workspace.\n"
	} else if snap, err, ok := git_read_snapshot(workspace.root, allocator); !ok {
		message = fmt.tprintf("Git status unavailable.\n%s\n", err)
	} else {
		e.git.snapshot = snap
		e.git.has_snapshot = true
		context.allocator = allocator
		e.git.sections = git_build_sections(&e.git.snapshot)
	}
	if len(message) > 0 {
		clear(&b.highlights)
		b.highlight_active = false
		buffer.load(&b.text, message)
		buffer.set_cursor(&b.text, 0)
		b.saved_gen = b.text.edit_gen
		e.git.status_gen = b.text.edit_gen
		return
	}
	git_render_status(e, b)
}

// Redraws from the kept snapshot (folding), without running git.
@(private)
git_rerender_status :: proc(e: ^Editor, b: ^model.Buffer) {
	if !e.git.has_snapshot {
		return
	}
	git_render_status(e, b)
}

// The row under the cursor of the status Buffer; a None row when there is none.
@(private)
git_cursor_row :: proc(e: ^Editor, b: ^model.Buffer) -> (row: Git_Row, line: int) {
	line, _ = buffer.line_col(&b.text, b.text.cursor)
	if b.kind == .Git_Status && line < len(e.git.rows) {
		row = e.git.rows[line]
	}
	return
}

// Rows of the Visual selection (whole lines), or just the cursor row in Normal mode.
@(private)
git_selected_rows :: proc(e: ^Editor, b: ^model.Buffer) -> (rows: []Git_Row, visual: bool) {
	cursor_line, _ := buffer.line_col(&b.text, b.text.cursor)
	lo, hi := cursor_line, cursor_line
	if e.vim.mode == .Visual {
		anchor_line, _ := buffer.line_col(&b.text, e.vim.anchor)
		lo, hi = min(anchor_line, cursor_line), max(anchor_line, cursor_line)
		visual = true
	}
	if b.kind != .Git_Status || lo >= len(e.git.rows) {
		return nil, visual
	}
	return e.git.rows[lo:min(hi + 1, len(e.git.rows))], visual
}

// Paths of the selected rows whose action is `action`, deduplicated, in Buffer order.
@(private)
git_selected_paths :: proc(e: ^Editor, b: ^model.Buffer, action: Git_Row_Action) -> (paths: [dynamic]string, visual: bool) {
	rows: []Git_Row
	rows, visual = git_selected_rows(e, b)
	paths.allocator = context.temp_allocator
	outer: for row in rows {
		if row.action != action {
			continue
		}
		for p in paths {
			if p == row.detail {
				continue outer
			}
		}
		append(&paths, row.detail)
	}
	return
}

// Moves to the next / previous section header.
@(private)
git_move_section :: proc(e: ^Editor, b: ^model.Buffer, forward: bool) {
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	step := 1 if forward else -1
	for i := line + step; i >= 0 && i < len(e.git.rows); i += step {
		if e.git.rows[i].kind == .Header {
			buffer.set_cursor(&b.text, buffer.offset_of_line(&b.text, i))
			return
		}
	}
}

// Tab on a header: fold or unfold that section.
@(private)
git_toggle_section :: proc(e: ^Editor, b: ^model.Buffer, row: Git_Row) {
	e.git.collapsed ~= {row.section}
	git_rerender_status(e, b)
}

// The status Buffer of the active Workspace, or nil.
@(private)
find_git_status_buffer :: proc(w: ^model.Workspace) -> ^model.Buffer {
	for &b in w.buffers {
		if b.kind == .Git_Status {
			return &b
		}
	}
	return nil
}

// Refreshes the status Buffer of the active Workspace when it is on screen; otherwise marks it
// stale so it refreshes when focused (a save elsewhere must not wait on a full git snapshot).
@(private)
refresh_open_git_status :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	existing := find_git_status_buffer(workspace)
	if existing == nil {
		return
	}
	if focused := model.focused_buffer(&e.model); focused == nil || focused.id != existing.id {
		e.git.stale = true
		return
	}
	fill_git_status(e, workspace, existing.id)
}

// The rows must describe `b`: another Workspace's status Buffer, or edits, refill first.
@(private)
git_ensure_rows :: proc(e: ^Editor, b: ^model.Buffer) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	if e.git.status_workspace != workspace.id || e.git.status_buffer != b.id || e.git.status_gen != b.text.edit_gen {
		fill_git_status(e, workspace, b.id)
	}
}

// Runs git in `root`; a failure (with git's own message) is reported.
@(private)
git_run :: proc(e: ^Editor, root: string, args: []string) -> bool {
	output, ok := git.command(root, args, context.temp_allocator)
	if !ok {
		git_report(e, .Error, fmt.tprintf("git %s: %s", args[0], strings.trim_space(output)))
	}
	return ok
}

// Writes `text` to the log and shows it as a toast (replacing the previous git toast).
@(private)
git_report :: proc(e: ^Editor, severity: Notification_Severity, text: string) {
	log_message(e, text)
	title, _, body := strings.partition(text, "\n")
	notify_simple(e, "git", severity, title, body)
}

// After a discard: an open File Buffer of `rel` reloads from disk (it would show stale text).
@(private)
reload_open_file :: proc(e: ^Editor, workspace: ^model.Workspace, root, rel: string) {
	path := model.normalize_path(filepath.join({root, rel}, context.temp_allocator) or_else "", context.temp_allocator)
	if b := model.find_file_buffer(workspace, path); b != nil {
		if data, err := os.read_entire_file(path, context.temp_allocator); err == nil {
			buffer.load(&b.text, string(data))
			b.saved_gen = b.text.edit_gen
			refresh_git_observables(e, b)
		}
	}
}

// Keys of the status Buffer, git view Buffers and the commit message (Normal and Visual mode
// unless noted). True when handled; every other key goes to Vim as usual.
@(private)
git_buffer_key :: proc(e: ^Editor, focused: ^model.Buffer, chord: input.Chord) -> bool {
	if e.picker.open {
		return false
	}
	if git_commit_buffer_key(e, focused, chord) {
		return true
	}
	if e.vim.mode == .Insert || e.vim.pending_kind != .None || e.vim.pending_count > 0 {
		return false
	}
	if (chord.mods - {.Shift}) != {} {
		return false
	}
	key := chord.key
	if .Shift in chord.mods && key >= 'a' && key <= 'z' {
		key -= 'a' - 'A'
	}
	if focused.kind == .Git_Status {
		return git_status_key(e, focused, key)
	}
	return git_view_key(e, focused, key)
}

// Keys that would edit the read-only status Buffer.
@(private)
git_status_swallows :: proc(key: rune) -> bool {
	switch key {
	case 'i', 'I', 'a', 'A', 'o', 'O', 'J', '~', 'D', 'C', '.', 'Y':
		return true
	}
	return false
}

@(private)
git_status_key :: proc(e: ^Editor, b: ^model.Buffer, key: rune) -> bool {
	git_ensure_rows(e, b)
	// `V` stays Visual Line (selecting rows for s/u/x), as in the Rust editor.
	if key == 'V' {
		git_clear_prefix(e)
		return false
	}
	if cmd, found := git_lookup_key(e, key); found {
		git_execute(e, cmd)
		return true
	}
	if prefix, is_prefix := git_prefix_for_key(key); is_prefix {
		git_set_prefix(e, prefix)
		return true
	}
	row, _ := git_cursor_row(e, b)
	switch key {
	case input.KEY_TAB:
		if row.kind == .Header {
			git_toggle_section(e, b, row)
		} else {
			git_execute(e, .Diff_Dwim)
		}
		return true
	case input.KEY_ENTER:
		git_open_row(e, b, row)
		return true
	case '=':
		git_execute(e, .Diff_Dwim)
		return true
	case '?':
		git_open_help(e)
		return true
	}
	return git_status_swallows(key)
}

// Enter: a file opens, a commit or stash shows its diff, a header folds, the commit line commits.
@(private)
git_open_row :: proc(e: ^Editor, b: ^model.Buffer, row: Git_Row) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	switch row.action {
	case .Stage_File, .Unstage_File:
		open_file(e, filepath.join({workspace.root, row.detail}, context.temp_allocator) or_else "")
	case .Show_Commit:
		git_open_view(e, GIT_DIFF_NAME, {"show", "--no-color", row.detail}, "No commit diff.")
	case .Show_Stash:
		git_open_view(e, GIT_DIFF_NAME, {"stash", "show", "--no-color", "-p", row.detail}, "No stash diff.")
	case .Commit_Open:
		git_execute(e, .Commit)
	case .None:
		if row.kind == .Header {
			git_toggle_section(e, b, row)
		}
	}
}

// `refresh_git_observables` after a save also redraws the status Buffer.
open_git_status :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	id: model.Buffer_Id
	if existing := find_git_status_buffer(workspace); existing != nil {
		id = existing.id
	} else {
		id = model.create_buffer(&e.model, workspace, GIT_STATUS_NAME, .Git_Status)
	}
	fill_git_status(e, workspace, id)
	return model.focus_buffer(workspace, id)
}
