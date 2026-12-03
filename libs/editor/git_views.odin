package editor

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:buffer"
import "libs:git"
import "libs:input"
import "libs:model"
import "libs:syntax"

// Git view Buffers (`*git-diff*`, `*git-log*`, `*git-stash*`): the output of one git command,
// coloured by line kind. `g` re-runs the command, `q` closes, Enter shows the commit or stash on
// the line. In a single-file diff `s` / `u` stage / unstage the hunk under the cursor.
//
// Also here: the commit message, streamed operations (push, pull, merge, …), the git editor
// bridge that lets git wait on a Buffer, and the branch / commit / remote picker.

Git_View :: struct {
	name:          string,
	args:          []string,
	empty_message: string,
	ok_codes:      []int,
}

@(private)
git_view_free :: proc(v: ^Git_View, allocator: runtime.Allocator) {
	delete(v.name, allocator)
	for a in v.args {
		delete(a, allocator)
	}
	delete(v.args, allocator)
	delete(v.empty_message, allocator)
	delete(v.ok_codes, allocator)
}

@(private)
git_views_destroy :: proc(e: ^Editor) {
	for &v in e.git.views {
		git_view_free(&v, e.model.allocator)
	}
	delete(e.git.views)
}

@(private)
git_find_view :: proc(e: ^Editor, name: string) -> ^Git_View {
	for &v in e.git.views {
		if v.name == name {
			return &v
		}
	}
	return nil
}

// Runs `args`, tolerating exit codes in `ok_codes` (`diff --no-index` exits 1 on a difference).
@(private)
git_view_output :: proc(root: string, args: []string, ok_codes: []int) -> (text: string, ok: bool) {
	captured, code, ran := git.command_code(root, args, context.temp_allocator)
	if !ran {
		return "", false
	}
	for c in ok_codes {
		if c == code {
			return captured, true
		}
	}
	return captured, code == 0
}

// Shows `git args` in the view Buffer `name` (reused), remembers the command and focuses it.
@(private)
git_open_view :: proc(e: ^Editor, name: string, args: []string, empty_message: string, ok_codes: []int = {0}) -> model.Buffer_Id {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.root) == 0 {
		return model.NO_BUFFER
	}
	alloc := e.model.allocator
	v := git_find_view(e, name)
	if v != nil {
		git_view_free(v, alloc)
		v^ = {}
	} else {
		append(&e.git.views, Git_View{})
		v = &e.git.views[len(e.git.views) - 1]
	}
	v.name = strings.clone(name, alloc)
	v.args = make([]string, len(args), alloc)
	for a, i in args {
		v.args[i] = strings.clone(a, alloc)
	}
	v.empty_message = strings.clone(empty_message, alloc)
	v.ok_codes = make([]int, len(ok_codes), alloc)
	copy(v.ok_codes, ok_codes)

	id := model.NO_BUFFER
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == name {
			id = b.id
			break
		}
	}
	if id == model.NO_BUFFER {
		id = model.create_buffer(&e.model, workspace, name, .Scratch)
	}
	if name == GIT_DIFF_NAME {
		// A whole-repository diff: hunk staging needs a single-file diff.
		delete(e.git.diff_path, e.model.allocator)
		e.git.diff_path = ""
		e.git.diff_buffer = id
	}
	b := model.find_buffer(workspace, id)
	git_view_fill(e, workspace.root, b, v)
	buffer.set_cursor(&b.text, 0)
	model.focus_buffer(workspace, id)
	return id
}

@(private)
git_view_fill :: proc(e: ^Editor, root: string, b: ^model.Buffer, v: ^Git_View) {
	output, ok := git_view_output(root, v.args, v.ok_codes)
	text := output
	switch {
	case !ok:
		text = fmt.tprintf("Git %s unavailable.\n%s\n", v.args[0], strings.trim_space(output))
	case len(strings.trim_space(output)) == 0:
		text = fmt.tprintf("%s\n", v.empty_message)
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	buffer.load(&b.text, text)
	buffer.set_cursor(&b.text, buffer.offset_of_line(&b.text, min(line, buffer.line_count(&b.text) - 1)))
	b.saved_gen = b.text.edit_gen
	git_view_highlight(b, v.name == GIT_LOG_NAME || v.name == GIT_STASH_NAME)
}

// Colours diff lines (+, -, @@, file headers, commit headers) or log lines (graph, hash,
// decorations, summary) with theme tokens; no grammar needed.
@(private)
git_view_highlight :: proc(b: ^model.Buffer, log_view: bool) {
	if b.highlights.allocator.procedure == nil {
		b.highlights.allocator = context.allocator
	}
	clear(&b.highlights)
	text := buffer.contents(&b.text, context.temp_allocator)
	offset := 0
	span :: proc(b: ^model.Buffer, start, end: int, token: string) {
		if end > start {
			append(&b.highlights, model.Highlight_Span{start = start, end = end, token = token})
		}
	}
	for line in strings.split_lines(text, context.temp_allocator) {
		start := offset
		offset += len(line) + 1
		if len(line) == 0 {
			continue
		}
		if log_view {
			// `* | abc1234 (HEAD -> main) summary` or `stash@{0}: summary` or `+ abc1234 summary`.
			i := 0
			for i < len(line) && strings.index_byte("*|/\\_ +-<>", line[i]) >= 0 {
				i += 1
			}
			span(b, start, start + i, TOKEN_SECTION_COUNT)
			word_end := i
			for word_end < len(line) && line[word_end] != ' ' {
				word_end += 1
			}
			span(b, start + i, start + word_end, TOKEN_COMMIT_HASH)
			rest := word_end
			if rest + 1 < len(line) && line[rest + 1] == '(' {
				if close := strings.index_byte(line[rest:], ')'); close >= 0 {
					span(b, start + rest + 1, start + rest + close + 1, TOKEN_HEADER_VALUE)
					rest += close + 1
				}
			}
			span(b, start + rest, start + len(line), TOKEN_COMMIT_SUMMARY)
			continue
		}
		switch {
		case strings.has_prefix(line, "diff --git") || strings.has_prefix(line, "index ") || strings.has_prefix(line, "--- ") || strings.has_prefix(line, "+++ ") || strings.has_prefix(line, "new file") || strings.has_prefix(line, "deleted file") || strings.has_prefix(line, "similarity") || strings.has_prefix(line, "rename "):
			span(b, start, start + len(line), TOKEN_HEADER_LABEL)
		case strings.has_prefix(line, "@@"):
			span(b, start, start + len(line), "syntax.diff.delta")
		case line[0] == '+':
			span(b, start, start + len(line), "syntax.diff.plus")
		case line[0] == '-':
			span(b, start, start + len(line), "syntax.diff.minus")
		case strings.has_prefix(line, "commit "):
			span(b, start, start + len(line), TOKEN_COMMIT_HASH)
		case strings.has_prefix(line, "Author:") || strings.has_prefix(line, "Date:") || strings.has_prefix(line, "Merge:"):
			span(b, start, start + len(line), TOKEN_MESSAGE)
		}
	}
	b.highlight_active = true
	b.highlight_gen = b.text.edit_gen
}

@(private)
git_open_log :: proc(e: ^Editor, refs: []string) {
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "log", "--no-color", "--oneline", "--decorate", "--graph", "-n", fmt.tprint(GIT_LOG_VIEW_LIMIT))
	append(&args, ..refs)
	git_open_view(e, GIT_LOG_NAME, args[:], "No commits to show.")
}

// A single-file diff, staged or not; its hunks can be staged with `s` / `u`.
@(private)
git_show_diff :: proc(e: ^Editor, workspace: ^model.Workspace, rel: string, cached: bool) {
	args := []string{"diff", "--no-color", "--cached", "--", rel} if cached else []string{"diff", "--no-color", "--", rel}
	empty := "No staged changes." if cached else "No unstaged changes."
	rel_copy := strings.clone(rel, context.temp_allocator)
	id := git_open_view(e, GIT_DIFF_NAME, args, empty)
	if id == model.NO_BUFFER {
		return
	}
	e.git.diff_path = strings.clone(rel_copy, e.model.allocator)
	e.git.diff_cached = cached
}

// Keys of the git view Buffers.
@(private)
git_view_key :: proc(e: ^Editor, b: ^model.Buffer, key: rune) -> bool {
	if b.kind != .Scratch {
		return false
	}
	v := git_find_view(e, b.name)
	if v == nil {
		return false
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	switch key {
	case 'g':
		git_view_fill(e, workspace.root, b, v)
		if b.name == GIT_DIFF_NAME && len(e.git.diff_path) > 0 {
			// Keep the hunk-staging target of a refreshed single-file diff.
			e.git.diff_buffer = b.id
		}
		return true
	case 'q':
		close_buffer_id(e, b.id)
		return true
	case 's', 'u':
		if b.name == GIT_DIFF_NAME && e.vim.mode == .Normal {
			git_diff_hunk_action(e, b, key == 'u')
			return true
		}
	case input.KEY_ENTER:
		line, _ := buffer.line_col(&b.text, b.text.cursor)
		text := strings.split_lines(buffer.contents(&b.text, context.temp_allocator), context.temp_allocator)
		if line >= len(text) {
			return false
		}
		l := text[line]
		if strings.has_prefix(l, "stash@{") {
			name, _, _ := strings.partition(l, ":")
			git_open_view(e, GIT_DIFF_NAME, {"stash", "show", "--no-color", "-p", name}, "No stash diff.")
			return true
		}
		if b.name == GIT_DIFF_NAME && !strings.has_prefix(l, "commit ") {
			return false
		}
		for word in strings.fields(l, context.temp_allocator) {
			if git.is_hash(word) {
				git_open_view(e, GIT_DIFF_NAME, {"show", "--no-color", word}, "No commit diff.")
				return true
			}
		}
	}
	return false
}

// `s` / `u` in a single-file diff: applies the hunk under the cursor to the index (reversed for `u`).
@(private)
git_diff_hunk_action :: proc(e: ^Editor, b: ^model.Buffer, unstage: bool) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	if len(e.git.diff_path) == 0 {
		git_report(e, .Warning, "git: hunks stage from a single-file diff (Tab on a file in the status)")
		return
	}
	if unstage != e.git.diff_cached {
		git_report(e, .Warning, "git: s stages hunks of the unstaged diff, u unstages hunks of the staged diff")
		return
	}
	text := buffer.contents(&b.text, context.temp_allocator)
	lines := strings.split_lines(text, context.temp_allocator)
	cursor_line, _ := buffer.line_col(&b.text, b.text.cursor)
	// File header: everything before the first hunk.
	first_hunk := -1
	for l, i in lines {
		if strings.has_prefix(l, "@@") {
			first_hunk = i
			break
		}
	}
	start := -1
	for i := min(cursor_line, len(lines) - 1); i >= 0; i -= 1 {
		if strings.has_prefix(lines[i], "@@") {
			start = i
			break
		}
	}
	if first_hunk < 0 || start < 0 {
		git_report(e, .Warning, "git: put the cursor on a hunk")
		return
	}
	end := start + 1
	for end < len(lines) && !strings.has_prefix(lines[end], "@@") && !strings.has_prefix(lines[end], "diff --git") {
		end += 1
	}
	patch := strings.builder_make(context.temp_allocator)
	for l in lines[:first_hunk] {
		strings.write_string(&patch, l)
		strings.write_byte(&patch, '\n')
	}
	for l in lines[start:end] {
		if len(l) == 0 && end == len(lines) {
			continue
		}
		strings.write_string(&patch, l)
		strings.write_byte(&patch, '\n')
	}
	tmp := filepath.join({os.temp_directory(context.temp_allocator) or_else ".", "volt-hunk.patch"}, context.temp_allocator) or_else ""
	if os.write_entire_file(tmp, transmute([]u8)strings.to_string(patch)) != nil {
		git_report(e, .Error, "git: cannot write the hunk patch")
		return
	}
	defer os.remove(tmp)
	args := []string{"apply", "--cached", "--recount", "--reverse", tmp} if unstage else []string{"apply", "--cached", "--recount", tmp}
	if !git_run(e, workspace.root, args) {
		return
	}
	// Show what is left of this diff, and keep the status current.
	git_show_diff(e, workspace, strings.clone(e.git.diff_path, context.temp_allocator), e.git.diff_cached)
	if diff := model.find_buffer(workspace, e.git.diff_buffer); diff != nil {
		buffer.set_cursor(&diff.text, buffer.offset_of_line(&diff.text, min(start, buffer.line_count(&diff.text) - 1)))
	}
	refresh_open_git_status(e)
}

// ---- Commit message ------------------------------------------------------------------------

@(private)
git_staged_description :: proc(code: u8) -> string {
	switch code {
	case 'A':
		return "new file"
	case 'C':
		return "copied"
	case 'D':
		return "deleted"
	case 'R':
		return "renamed"
	case 'T':
		return "typechange"
	}
	return "modified"
}

// The comment block under the message, as `git commit` writes it (Rust `commit_buffer_template`).
@(private)
git_commit_template :: proc(snap: ^Git_Snapshot) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "\n# Please enter the commit message for your changes. Lines starting with '#' will be ignored, and an empty message aborts the commit.\n")
	strings.write_string(&b, "# :w or ctrl+c ctrl+c commits; ctrl+c ctrl+k cancels.\n#\n")
	st := &snap.status
	if len(st.branch) > 0 {
		fmt.sbprintf(&b, "# On branch %s\n", st.branch)
	}
	if snap.has_head {
		if len(snap.upstream) > 0 {
			plural :: proc(n: int) -> string {return "commit" if n == 1 else "commits"}
			switch {
			case st.ahead == 0 && st.behind == 0:
				fmt.sbprintf(&b, "# Your branch is up to date with '%s'.\n", snap.upstream)
			case st.behind == 0:
				fmt.sbprintf(&b, "# Your branch is ahead of '%s' by %d %s.\n", snap.upstream, st.ahead, plural(st.ahead))
			case st.ahead == 0:
				fmt.sbprintf(&b, "# Your branch is behind '%s' by %d %s.\n", snap.upstream, st.behind, plural(st.behind))
			case:
				fmt.sbprintf(&b, "# Your branch and '%s' have diverged, and have %d and %d different commits each, respectively.\n", snap.upstream, st.ahead, st.behind)
			}
		}
	} else {
		strings.write_string(&b, "#\n# Initial commit\n")
	}
	strings.write_string(&b, "#\n# Changes to be committed:\n")
	if len(st.staged) == 0 {
		strings.write_string(&b, "#\t(use \"git restore --staged <file>...\" to unstage)\n#\t(no changes added to commit)\n")
	} else {
		staged := make([]git.Status_Entry, len(st.staged), context.temp_allocator)
		copy(staged, st.staged[:])
		for i in 1 ..< len(staged) {
			for j := i; j > 0 && staged[j].path < staged[j - 1].path; j -= 1 {
				staged[j], staged[j - 1] = staged[j - 1], staged[j]
			}
		}
		for entry in staged {
			fmt.sbprintf(&b, "#\t%s:   %s\n", git_staged_description(entry.index), entry.path)
		}
	}
	return strings.to_string(b)
}

// `c c`: opens `.git/COMMIT_EDITMSG` with the template; saving it commits.
@(private)
git_commit_start :: proc(e: ^Editor, workspace: ^model.Workspace) {
	snap := &e.git.snapshot
	if len(snap.git_dir) == 0 {
		git_report(e, .Error, "git: not a repository")
		return
	}
	path := filepath.join({snap.git_dir, "COMMIT_EDITMSG"}, context.temp_allocator) or_else ""
	template := git_commit_template(snap)
	// A merge or squash prepared a message: keep it above the template.
	for prepared in ([]string{"MERGE_MSG", "SQUASH_MSG"}) {
		if data, err := os.read_entire_file(filepath.join({snap.git_dir, prepared}, context.temp_allocator) or_else "", context.temp_allocator); err == nil {
			kept := strings.builder_make(context.temp_allocator)
			for l in strings.split_lines(string(data), context.temp_allocator) {
				if !strings.has_prefix(l, "#") {
					strings.write_string(&kept, l)
					strings.write_byte(&kept, '\n')
				}
			}
			template = strings.concatenate({strings.trim_right_space(strings.to_string(kept)), "\n", template}, context.temp_allocator)
			break
		}
	}
	if os.write_entire_file(path, transmute([]u8)template) != nil {
		git_report(e, .Error, "git: cannot write COMMIT_EDITMSG")
		return
	}
	git_open_message_file(e, path, template)
}

// Opens `path` in Normal mode at its top, showing `text` even if an older copy was open.
@(private)
git_open_message_file :: proc(e: ^Editor, path, text: string) {
	if !open_file(e, path) {
		git_report(e, .Error, fmt.tprintf("git: cannot open %s", path))
		return
	}
	if b := model.focused_buffer(&e.model); b != nil && b.kind == .File {
		buffer.load(&b.text, text)
		buffer.set_cursor(&b.text, 0)
		b.saved_gen = b.text.edit_gen
		// open_file already maps COMMIT_EDITMSG → gitcommit; re-highlight after the template load.
		if len(b.language) == 0 {
			if language, found := syntax.language_for_path(&e.syntax, b.path); found {
				b.language = language
			}
		}
		b.highlight_gen = 0
		refresh_highlight(e, b)
		e.vim.mode = .Normal
	}
}

@(private)
git_is_commit_message :: proc(b: ^model.Buffer) -> bool {
	path, _ := strings.replace_all(b.path, "\\", "/", context.temp_allocator)
	// Worktrees live under `.git/worktrees/<name>/COMMIT_EDITMSG` — match the basename only.
	return strings.has_suffix(path, "/COMMIT_EDITMSG") || strings.equal_fold(filepath.base(path), "COMMIT_EDITMSG")
}

// ctrl+c ctrl+c commits (saves) and ctrl+c ctrl+k cancels, in the commit message and in any
// file git is waiting on through the editor bridge. Works in every Vim mode.
@(private)
git_commit_buffer_key :: proc(e: ^Editor, b: ^model.Buffer, chord: input.Chord) -> bool {
	if b.kind != .File || !(git_is_commit_message(b) || git_is_bridge_file(e, b)) {
		e.git.ctrl_c_pending = false
		return false
	}
	key := chord.key
	if key >= 'A' && key <= 'Z' {
		key += 'a' - 'A'
	}
	// Accept Ctrl(+Shift); reject Alt chords. Exact `{.Ctrl}` missed Caps/Shift variants on some hosts.
	ctrl := .Ctrl in chord.mods && .Alt not_in chord.mods
	if e.git.ctrl_c_pending {
		e.git.ctrl_c_pending = false
		if ctrl && key == 'c' {
			e.vim.mode = .Normal
			save_focused(e)
			return true
		}
		if ctrl && key == 'k' {
			e.vim.mode = .Normal
			git_cancel_message(e, b)
			return true
		}
	}
	if ctrl && key == 'c' {
		e.git.ctrl_c_pending = true
		return true
	}
	return false
}

// Closes the message without committing (and tells a waiting git to give up).
@(private)
git_cancel_message :: proc(e: ^Editor, b: ^model.Buffer) {
	if git_is_bridge_file(e, b) {
		git_editor_bridge_answer(e, false)
	}
	b.saved_gen = b.text.edit_gen
	close_buffer_id(e, b.id)
	git_report(e, .Info, "git: commit cancelled")
	open_git_status(e)
}

// After a save: a file git is waiting on is handed back; `.git/COMMIT_EDITMSG` commits with it
// and closes. True when the save was one of those.
@(private)
git_commit_saved :: proc(e: ^Editor, b: ^model.Buffer) -> bool {
	if git_is_bridge_file(e, b) {
		git_editor_bridge_answer(e, true)
		close_buffer_id(e, b.id)
		return true
	}
	if !git_is_commit_message(b) {
		return false
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	path, _ := strings.replace_all(b.path, "\\", "/", context.temp_allocator)
	git_dir := path[:len(path) - len("/COMMIT_EDITMSG")]
	root := workspace.root
	if len(root) == 0 {
		root = git_dir[:len(git_dir) - len("/.git")]
	}
	message := strings.builder_make(context.temp_allocator)
	for l in strings.split_lines(buffer.contents(&b.text, context.temp_allocator), context.temp_allocator) {
		if !strings.has_prefix(strings.trim_left_space(l), "#") {
			strings.write_string(&message, l)
			strings.write_byte(&message, '\n')
		}
	}
	if len(strings.trim_space(strings.to_string(message))) == 0 {
		git_report(e, .Warning, "git: empty commit message; nothing committed")
		return true
	}
	if !git_run(e, root, {"commit", "--cleanup=strip", "-F", b.path}) {
		return true
	}
	subject, _ := git.command(root, {"log", "-1", "--format=%h %s"}, context.temp_allocator)
	git_report(e, .Success, fmt.tprintf("git: committed %s", strings.trim_space(subject)))
	close_buffer_id(e, b.id)
	for &other in workspace.buffers {
		if other.kind == .File {
			other.git_head_known = false
			other.fringe_gen = max(u64)
		}
	}
	open_git_status(e)
	return true
}

// ---- Streamed operations -------------------------------------------------------------------

// Runs `git args` in `root` with its output streamed into the Popup. On success the Popup
// closes and the status refreshes; on failure it stays open with git's message. `editor` lets
// git open files in the editor through the bridge; without it git gets an editor that accepts
// at once, so it never blocks on one nobody sees. `sequence_editor` (a shell command) rewrites a
// rebase todo instead of showing it.
//
// GIT_EDITOR and GIT_SEQUENCE_EDITOR in the environment beat `-c core.editor`, so they are set
// by a one-off `!` alias that git runs in its own sh (git for Windows ships sh).
@(private)
git_start_op :: proc(e: ^Editor, root: string, args: []string, editor := false, sequence_editor := "", then := Git_Op_Then.Refresh) -> bool {
	if e.git.op_alive {
		git_report(e, .Warning, "git: an operation is already running")
		return false
	}
	editor_cmd := "true"
	if editor {
		if bridge, ok := git_editor_bridge_prepare(e); ok {
			editor_cmd = bridge
		}
	}
	alias := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&alias, "alias.volt-run=!GIT_EDITOR='%s'", editor_cmd)
	if len(sequence_editor) > 0 {
		fmt.sbprintf(&alias, " GIT_SEQUENCE_EDITOR=\"%s\"", sequence_editor)
	}
	strings.write_string(&alias, " git")
	argv := make([dynamic]string, context.temp_allocator)
	append(&argv, "-c", strings.to_string(alias), "volt-run")
	append(&argv, ..args)
	id, ok := launch_external_command(e, "git", argv[:], root)
	if !ok {
		git_report(e, .Error, fmt.tprintf("git %s: cannot start", args[0]))
		return false
	}
	// Title the Popup with the git command itself, not the alias wrapper.
	if workspace := model.active_workspace(&e.model); workspace != nil && workspace.popup.open {
		delete(workspace.popup.title, e.model.allocator)
		joined := strings.join(args, " ", context.temp_allocator)
		workspace.popup.title = strings.concatenate({"git ", joined}, e.model.allocator)
	}
	e.git.op = id
	e.git.op_alive = true
	e.git.op_then = then
	if then != .Open_Workspace && then != .Finish_Clone {
		delete(e.git.op_open_path, e.model.allocator)
		delete(e.git.op_open_name, e.model.allocator)
		e.git.op_open_path = ""
		e.git.op_open_name = ""
		e.git.op_clone_bare = false
	}
	return true
}

// Per frame: refill a stale status Buffer once focused, drop an expired prefix hint, hand files
// to the editor bridge and finish operations that exited.
@(private)
git_remote_poll :: proc(e: ^Editor) {
	if e.git.stale {
		if focused := model.focused_buffer(&e.model); focused != nil && focused.kind == .Git_Status {
			if workspace := model.active_workspace(&e.model); workspace != nil {
				fill_git_status(e, workspace, focused.id)
			}
		}
	}
	if e.git.prefix != .None && e.vim.clock_ms > e.git.prefix_ms + GIT_PREFIX_TIMEOUT_MS {
		git_clear_prefix(e)
	}
	git_editor_bridge_poll(e)
	if !e.git.op_alive || !owned_process_exited(e, e.git.op) {
		return
	}
	e.git.op_alive = false
	git_editor_bridge_reset(e)
	workspace := model.active_workspace(&e.model)
	then := e.git.op_then
	e.git.op_then = .Refresh
	if owned_process_completed(e, e.git.op, 0) {
		// Rust RefreshGitStatusBuffersAndCloseBuffer: destroy the stream Buffer, not only the overlay.
		close_transient_stream(e)
		if then == .Open_Commit && workspace != nil {
			if ctx, ok := git_context(e); ok {
				git_changed(e, ctx)
				git_commit_start(e, ctx.workspace)
				return
			}
		}
		if then == .Open_Workspace && len(e.git.op_open_path) > 0 {
			path := strings.clone(e.git.op_open_path, context.temp_allocator)
			delete(e.git.op_open_path, e.model.allocator)
			delete(e.git.op_open_name, e.model.allocator)
			e.git.op_open_path = ""
			e.git.op_open_name = ""
			_ = open_project_workspace(e, path)
			return
		}
		if then == .Finish_Clone && len(e.git.op_open_path) > 0 {
			path := strings.clone(e.git.op_open_path, context.temp_allocator)
			bare := e.git.op_clone_bare
			delete(e.git.op_open_path, e.model.allocator)
			delete(e.git.op_open_name, e.model.allocator)
			e.git.op_open_path = ""
			e.git.op_open_name = ""
			e.git.op_clone_bare = false
			if bare {
				_ = git_run(
					e,
					path,
					{
						"config",
						"--replace-all",
						"remote.origin.fetch",
						"refs/heads/*:refs/remotes/origin/*",
					},
				)
			}
			_ = open_project_workspace(e, path)
			if bare {
				workspace_dashboard(e)
			}
			return
		}
		if then == .Rescan_Projects {
			project_discovery_for_picker(e)
		}
		if then == .Open_Worktree_Branches {
			open_worktree_branch_picker(e)
			return
		}
	} else {
		if then == .Open_Worktree_Branches {
			// Soft-fail like Rust: cached remotes / local branches still usable after auth/network miss.
			close_transient_stream(e)
			git_report(e, .Warning, "git: fetch --prune failed; listing branches from what is already fetched")
			open_worktree_branch_picker(e)
			return
		}
		git_report(e, .Error, "git: the operation failed; see its output")
	}
	delete(e.git.op_open_path, e.model.allocator)
	delete(e.git.op_open_name, e.model.allocator)
	e.git.op_open_path = ""
	e.git.op_open_name = ""
	e.git.op_clone_bare = false
	if workspace != nil {
		for &b in workspace.buffers {
			if b.kind == .File {
				b.git_head_known = false
				b.fringe_gen = max(u64)
			}
		}
		if ctx, ok := git_context(e); ok {
			git_reload_all_files(e, ctx)
			git_changed(e, ctx)
		}
	}
}

// ---- Git editor bridge ---------------------------------------------------------------------
//
// git runs `core.editor` with the file to edit and waits for it to exit. The bridge editor is a
// small sh script (git for Windows ships sh): it writes the file path to `<dir>/request` and
// waits for `<dir>/done`; `<dir>/abort` makes it fail so git gives up. The editor opens the file,
// and saving (or ctrl+c ctrl+c) answers done; cancelling or closing it unsaved answers abort.

// Writes the bridge script and clears old answers; returns the GIT_EDITOR command.
@(private)
git_editor_bridge_prepare :: proc(e: ^Editor) -> (string, bool) {
	if len(e.git.editor_dir) == 0 {
		temp := os.temp_directory(context.temp_allocator) or_else "."
		dir := fmt.tprintf("%s/volt-git-editor-%d", temp, os.get_pid())
		dir, _ = strings.replace_all(dir, "\\", "/", context.temp_allocator)
		if err := os.make_directory_all(dir); err != nil && err != .Exist {
			return "", false
		}
		e.git.editor_dir = strings.clone(dir, e.model.allocator)
	}
	git_editor_bridge_reset(e)
	d := e.git.editor_dir
	script := fmt.tprintf(`#!/bin/sh
# Volt git editor bridge: hands "$1" to the editor and waits for its answer.
case "$1" in
/*|?:*) file="$1" ;;
*) file="$(pwd -W 2>/dev/null || pwd)/$1" ;;
esac
printf '%%s' "$file" > "%s/request.tmp" && mv "%s/request.tmp" "%s/request"
while [ ! -e "%s/done" ]; do sleep 0.1; done
rm -f "%s/done"
if [ -e "%s/abort" ]; then rm -f "%s/abort"; exit 1; fi
`, d, d, d, d, d, d, d)
	path := git_bridge_path(e, "editor.sh")
	if os.write_entire_file(path, transmute([]u8)script) != nil {
		return "", false
	}
	return fmt.tprintf("sh \"%s\"", path), true
}

@(private)
git_bridge_path :: proc(e: ^Editor, name: string) -> string {
	return strings.concatenate({e.git.editor_dir, "/", name}, context.temp_allocator)
}

@(private)
git_is_bridge_file :: proc(e: ^Editor, b: ^model.Buffer) -> bool {
	return len(e.git.editor_file) > 0 && b.kind == .File && model.normalize_path(b.path, context.temp_allocator) == e.git.editor_file
}

// Clears leftover answers so the next request starts clean.
@(private)
git_editor_bridge_reset :: proc(e: ^Editor) {
	if len(e.git.editor_dir) == 0 {
		return
	}
	for name in ([]string{"request", "request.tmp", "done", "abort"}) {
		os.remove(git_bridge_path(e, name))
	}
	delete(e.git.editor_file, e.model.allocator)
	e.git.editor_file = ""
}

@(private)
git_editor_bridge_answer :: proc(e: ^Editor, accept: bool) {
	if !accept {
		_ = os.write_entire_file(git_bridge_path(e, "abort"), transmute([]u8)string("abort\n"))
	}
	_ = os.write_entire_file(git_bridge_path(e, "done"), transmute([]u8)string("done\n"))
	delete(e.git.editor_file, e.model.allocator)
	e.git.editor_file = ""
}

@(private)
git_editor_bridge_poll :: proc(e: ^Editor) {
	if len(e.git.editor_dir) == 0 || !e.git.op_alive {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	if len(e.git.editor_file) > 0 {
		// Closed without saving: git gives up.
		if model.find_file_buffer(workspace, e.git.editor_file) == nil {
			git_editor_bridge_answer(e, false)
		}
		return
	}
	request := git_bridge_path(e, "request")
	data, err := os.read_entire_file(request, context.temp_allocator)
	if err != nil {
		return
	}
	os.remove(request)
	path := strings.trim_space(string(data))
	if !filepath.is_abs(path) {
		path = filepath.join({workspace.root, path}, context.temp_allocator) or_else path
	}
	path = model.normalize_path(path, context.temp_allocator)
	text, read_err := os.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		git_editor_bridge_answer(e, false)
		return
	}
	e.git.editor_file = strings.clone(path, e.model.allocator)
	model.close_popup(workspace)
	git_open_message_file(e, path, string(text))
	git_report(e, .Info, "git is waiting: :w or ctrl+c ctrl+c to continue, ctrl+c ctrl+k to abort")
}

@(private)
git_editor_bridge_destroy :: proc(e: ^Editor) {
	if len(e.git.editor_dir) > 0 {
		git_editor_bridge_answer(e, false)
		delete(e.git.editor_dir, e.model.allocator)
	}
	delete(e.git.editor_file, e.model.allocator)
}

// ---- Ref picker ----------------------------------------------------------------------------

// What selecting a picked branch, commit or remote does.
Git_Ref_Action :: enum u8 {
	Checkout,
	Worktree,
	Merge,
	Merge_Edit,
	Merge_No_Commit,
	Merge_Squash,
	Merge_Preview,
	Rebase,
	Rebase_Interactive,
	Log,
	Push_Remote,
	Fetch_Remote,
	Cherry_Pick,
	Cherry_Pick_No_Commit,
	Revert,
	Revert_No_Commit,
	Reset_Mixed,
	Reset_Soft,
	Reset_Hard,
	Reset_Keep,
}

Git_Ref_Kind :: enum u8 {
	Branch,
	Commit,
	Remote,
}

@(private)
git_ref_kind :: proc(action: Git_Ref_Action) -> Git_Ref_Kind {
	#partial switch action {
	case .Push_Remote, .Fetch_Remote:
		return .Remote
	case .Cherry_Pick, .Cherry_Pick_No_Commit, .Revert, .Revert_No_Commit, .Reset_Mixed, .Reset_Soft, .Reset_Hard, .Reset_Keep:
		return .Commit
	}
	return .Branch
}

GIT_REF_TITLES := [Git_Ref_Action]string {
	.Checkout              = "git branches",
	.Worktree              = "git worktree (branch)",
	.Merge                 = "git merge",
	.Merge_Edit            = "git merge (edit message)",
	.Merge_No_Commit       = "git merge (no commit)",
	.Merge_Squash          = "git merge (squash)",
	.Merge_Preview         = "git merge (preview)",
	.Rebase                = "git rebase",
	.Rebase_Interactive    = "git rebase (interactive)",
	.Log                   = "git log (branch)",
	.Push_Remote           = "git push",
	.Fetch_Remote          = "git fetch",
	.Cherry_Pick           = "git cherry-pick",
	.Cherry_Pick_No_Commit = "git cherry-pick (apply)",
	.Revert                = "git revert",
	.Revert_No_Commit      = "git revert (no commit)",
	.Reset_Mixed           = "git reset (mixed)",
	.Reset_Soft            = "git reset (soft)",
	.Reset_Hard            = "git reset (hard)",
	.Reset_Keep            = "git reset (keep)",
}

@(private)
git_open_ref_picker :: proc(e: ^Editor, root: string, action: Git_Ref_Action) {
	e.git.ref_action = action
	if action != .Worktree {
		e.git.worktree_oil_buffer = 0
	}
	open_picker(e, .Git_Refs)
}

// Absolute git common dir for `root`, with a trailing `.git` stripped (bare stays as-is).
@(private)
git_common_dir :: proc(root: string, allocator := context.allocator) -> (string, bool) {
	out, ok := git.command(root, {"rev-parse", "--path-format=absolute", "--git-common-dir"}, context.temp_allocator)
	if !ok {
		out, ok = git.command(root, {"rev-parse", "--git-common-dir"}, context.temp_allocator)
	}
	if !ok {
		return "", false
	}
	path := strings.trim_space(out)
	if len(path) == 0 {
		return "", false
	}
	if !filepath.is_abs(path) {
		path = join_path(root, path)
	}
	base := path_base(strings.trim_right(path, "/\\"))
	if base == ".git" {
		cut := max(strings.last_index_byte(strings.trim_right(path, "/\\"), '/'), strings.last_index_byte(strings.trim_right(path, "/\\"), '\\'))
		if cut > 0 {
			return strings.clone(path[:cut], allocator), true
		}
	}
	return strings.clone(path, allocator), true
}

// Remote/local worktree branch pairs from already-fetched refs (no network).
// Do not `process.capture` a fetch here — that hides git output and breaks 1Password SSH auth
// (10s capture timeout + CREATE_NO_WINDOW). Use streamed `git_start_op` instead.
@(private)
git_remote_worktree_branches :: proc(root: string, allocator := context.allocator) -> [][2]string {
	local_set := make(map[string]bool, allocator = context.temp_allocator)
	if local_out, ok := git.command(root, {"branch", "--format=%(refname:short)"}, context.temp_allocator); ok {
		for l in strings.split_lines(local_out, context.temp_allocator) {
			name := strings.trim_space(l)
			if len(name) > 0 && name != "HEAD" {
				local_set[name] = true
			}
		}
	}
	remote_out, remote_ok := git.command(root, {"branch", "-r", "--format=%(refname:short)"}, context.temp_allocator)
	branches := make([dynamic][2]string, allocator)
	if remote_ok {
		for l in strings.split_lines(remote_out, context.temp_allocator) {
			remote := strings.trim_space(l)
			if len(remote) == 0 || strings.has_suffix(remote, "/HEAD") {
				continue
			}
			_, branch, split := git_split_ref(remote)
			if !split {
				continue
			}
			local := branch
			if local_set[branch] {
				local, _ = strings.replace_all(remote, "/", "-", context.temp_allocator)
			}
			append(&branches, [2]string{strings.clone(remote, allocator), strings.clone(local, allocator)})
		}
	}
	if len(branches) == 0 {
		for name in local_set {
			if name == "HEAD" {
				continue
			}
			owned := strings.clone(name, allocator)
			append(&branches, [2]string{owned, owned})
		}
	}
	return branches[:]
}

@(private)
open_worktree_branch_picker :: proc(e: ^Editor) {
	if e.git.worktree_oil_buffer == 0 {
		return
	}
	e.git.ref_action = .Worktree
	open_picker(e, .Git_Refs)
}

// Oil `g w n` / `oil.git-worktree`: start a worktree create from the focused Directory Buffer.
oil_git_worktree_begin :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Directory {
		git_report(e, .Error, "git: oil.git-worktree needs a directory listing")
		return false
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.root) == 0 {
		git_report(e, .Error, "git: no Project Workspace root")
		return false
	}
	e.git.worktree_oil_buffer = focused.id
	e.git.ref_action = .Worktree
	// One streamed fetch keeps progress visible and lets SSH agents prompt.
	if git_start_op(e, workspace.root, {"fetch", "--all", "--prune", "--progress"}, then = .Open_Worktree_Branches) {
		return true
	}
	open_worktree_branch_picker(e)
	return true
}

// Dashboard "+ new worktree": oil at common dir, streamed `fetch --all --prune` (SSH/1Password can
// prompt like status-buffer push), then the branch picker.
@(private)
open_git_worktree_dashboard_create :: proc(e: ^Editor, root: string) -> bool {
	base, ok := git_common_dir(root, context.temp_allocator)
	if !ok {
		base = root
	}
	_ = pane_split(e, .Vertical)
	if !open_directory(e, base) {
		git_report(e, .Error, fmt.tprintf("git: cannot open oil at %s", base))
		return false
	}
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Directory {
		return false
	}
	e.git.worktree_oil_buffer = focused.id
	e.git.ref_action = .Worktree
	// One streamed fetch (not per-remote capture): keeps progress visible and lets SSH agents prompt.
	if git_start_op(e, root, {"fetch", "--all", "--prune", "--progress"}, then = .Open_Worktree_Branches) {
		return true
	}
	open_worktree_branch_picker(e)
	return true
}

// Picker rows: branches (local first), recent commits or remotes. `path` holds the ref.
@(private)
fill_git_ref_rows :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.root) == 0 {
		return
	}
	root := workspace.root
	switch git_ref_kind(e.git.ref_action) {
	case .Branch:
		if e.git.ref_action == .Worktree && e.git.worktree_oil_buffer != 0 {
			for pair in git_remote_worktree_branches(root, context.temp_allocator) {
				remote := picker_own(e, pair[0])
				local := picker_own(e, pair[1])
				append(&e.picker.items, Picker_Row{
					label = remote,
					icon = GIT_ICON_BRANCH,
					path = remote,
					preview = local,
				})
			}
			break
		}
		args := []string{"branch", "--all", "--format=%(refname:short)"} if e.git.ref_action != .Checkout else []string{"branch", "--format=%(refname:short)"}
		out, _ := git.command(root, args, context.temp_allocator)
		for l in strings.split_lines(out, context.temp_allocator) {
			ref := strings.trim_space(l)
			if len(ref) == 0 || strings.has_suffix(ref, "/HEAD") || ref == "origin" {
				continue
			}
			owned := picker_own(e, ref)
			append(&e.picker.items, Picker_Row{label = owned, icon = GIT_ICON_BRANCH, path = owned})
		}
	case .Commit:
		out, _ := git.command(root, {"log", "-n", fmt.tprint(GIT_LOG_VIEW_LIMIT), "--oneline", "--no-decorate"}, context.temp_allocator)
		for entry in git.parse_log_oneline(out, context.temp_allocator) {
			append(&e.picker.items, Picker_Row{label = picker_own_printf(e, "%s %s", entry.hash, entry.summary), icon = GIT_ICON_COMMIT, path = picker_own(e, entry.hash)})
		}
	case .Remote:
		out, _ := git.command(root, {"remote"}, context.temp_allocator)
		for l in strings.split_lines(out, context.temp_allocator) {
			if remote := strings.trim_space(l); len(remote) > 0 {
				owned := picker_own(e, remote)
				append(&e.picker.items, Picker_Row{label = owned, icon = GIT_ICON_UP, path = owned})
			}
		}
	}
}

@(private)
git_ref_picker_title :: proc(e: ^Editor) -> string {
	return GIT_REF_TITLES[e.git.ref_action]
}

@(private)
select_git_ref_row :: proc(e: ^Editor, row: Picker_Row) -> bool {
	if len(row.path) == 0 {
		return true
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if e.git.ref_action == .Worktree && e.git.worktree_oil_buffer != 0 {
		local := row.preview if len(row.preview) > 0 else row.path
		finish_oil_worktree_branch_selection(e, e.git.worktree_oil_buffer, row.path, local, false)
		return true
	}
	git_ref_apply(e, workspace.root, e.git.ref_action, row.path)
	return true
}

// Applies `action` to the branch, commit or remote `ref`.
@(private)
git_ref_apply :: proc(e: ^Editor, root: string, action: Git_Ref_Action, ref: string) {
	ctx, ok := git_context(e)
	if !ok {
		return
	}
	switch action {
	case .Checkout:
		if git_run(e, root, {"checkout", ref}) {
			git_reload_all_files(e, ctx)
		}
		git_changed(e, ctx)
	case .Worktree:
		git_create_worktree(e, root, ref)
	case .Merge:
		git_start_op(e, root, {"merge", "--no-edit", ref})
	case .Merge_Edit:
		git_start_op(e, root, {"merge", "--no-commit", "--no-ff", ref}, then = .Open_Commit)
	case .Merge_No_Commit:
		git_start_op(e, root, {"merge", "--no-commit", "--no-ff", ref})
	case .Merge_Squash:
		git_start_op(e, root, {"merge", "--squash", ref}, then = .Open_Commit)
	case .Merge_Preview:
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color", fmt.tprintf("HEAD...%s", ref)}, "No changes to merge.", {0, 1})
	case .Rebase:
		git_start_op(e, root, {"rebase", ref}, editor = true)
	case .Rebase_Interactive:
		git_start_op(e, root, {"rebase", "-i", ref}, editor = true)
	case .Log:
		git_open_log(e, {ref})
	case .Push_Remote:
		git_start_op(e, root, {"push", "--progress", "--set-upstream", ref, e.git.snapshot.status.branch})
	case .Fetch_Remote:
		git_start_op(e, root, {"fetch", "--progress", ref})
	case .Cherry_Pick:
		git_start_op(e, root, {"cherry-pick", ref}, editor = true)
	case .Cherry_Pick_No_Commit:
		git_start_op(e, root, {"cherry-pick", "--no-commit", ref})
	case .Revert:
		git_start_op(e, root, {"revert", "--edit", ref}, editor = true)
	case .Revert_No_Commit:
		git_start_op(e, root, {"revert", "--no-commit", ref})
	case .Reset_Mixed:
		git_reset(e, ctx, ref, "--mixed")
	case .Reset_Soft:
		git_reset(e, ctx, ref, "--soft")
	case .Reset_Hard:
		git_reset(e, ctx, ref, "--hard")
	case .Reset_Keep:
		git_reset(e, ctx, ref, "--keep")
	}
}

// After oil branch pick: append a blank line, enter Insert, and wait for Esc → worktree add.
@(private)
finish_oil_worktree_branch_selection :: proc(
	e: ^Editor,
	buffer_id: model.Buffer_Id,
	remote_branch, local_branch: string,
	create_new_branch: bool,
) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	b := model.find_buffer(workspace, buffer_id)
	if b == nil || b.kind != .Directory {
		git_report(e, .Error, "git: oil listing missing for worktree path")
		return
	}
	buffer.set_cursor(&b.text, buffer.length(&b.text))
	buffer.insert(&b.text, b.text.cursor, "\n")
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	clear_pending_worktree(e)
	e.pending_worktree = {
		active = true,
		buffer = buffer_id,
		line = line,
		remote_branch = strings.clone(remote_branch, e.model.allocator),
		local_branch = strings.clone(local_branch, e.model.allocator),
		create_new_branch = create_new_branch,
	}
	e.git.worktree_oil_buffer = 0
	_ = model.focus_buffer(workspace, buffer_id)
	enter_insert(e, &b.text, b.text.cursor)
}

// `b w` / oil Esc: create a worktree at `dir` for the given branches and open it.
@(private)
git_create_worktree_at :: proc(
	e: ^Editor,
	root, remote_branch, local_branch, dir: string,
	create_new_branch: bool,
) -> bool {
	if os.exists(dir) {
		git_report(e, .Error, fmt.tprintf("git: worktree path already exists: %s", dir))
		return false
	}
	ok: bool
	if create_new_branch {
		ok = git_run(e, root, {"worktree", "add", "-b", local_branch, dir})
	} else if remote_branch == local_branch {
		ok = git_run(e, root, {"worktree", "add", dir, local_branch})
	} else {
		ok = git_run(e, root, {"worktree", "add", "--track", "-b", local_branch, dir, remote_branch})
	}
	if ok {
		git_report(e, .Success, fmt.tprintf("git: worktree %s", dir))
		open_project_workspace(e, dir)
	}
	return ok
}

// `b w`: a worktree for `ref` next to the repository (`<repo>-<branch>`), opened as a Workspace.
// A remote branch (`origin/x`) gets a local branch `x` tracking it.
@(private)
git_create_worktree :: proc(e: ^Editor, root, ref: string) {
	branch := ref
	remote_ref := false
	if out, ok := git.command(root, {"rev-parse", "--verify", "-q", fmt.tprintf("refs/heads/%s", ref)}, context.temp_allocator); !ok || len(out) == 0 {
		if _, rest, split := git_split_ref(ref); split {
			branch = rest
			remote_ref = true
		}
	}
	safe, _ := strings.replace_all(branch, "/", "-", context.temp_allocator)
	trimmed := strings.trim_right(root, "/\\")
	cut := max(strings.last_index_byte(trimmed, '/'), strings.last_index_byte(trimmed, '\\'))
	parent := trimmed[:max(cut, 0)]
	dir := fmt.tprintf("%s/%s-%s", parent, trimmed[cut + 1:], safe)
	remote := ref if remote_ref else branch
	local := branch
	_ = git_create_worktree_at(e, root, remote, local, dir, false)
}
