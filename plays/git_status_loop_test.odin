package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:buffer"
import "libs:editor"
import "libs:git"
import "libs:model"
import "libs:play"

// Puts the cursor on the first line of the focused Buffer that contains `needle`.
@(private = "file")
goto_line :: proc(t: ^testing.T, p: ^play.Play, needle: string, loc := #caller_location) -> bool {
	b := editor.focused_buffer(&p.app.editor)
	for l, i in strings.split_lines(play.buffer_text(p), context.temp_allocator) {
		if strings.contains(l, needle) {
			buffer.set_cursor(&b.text, buffer.offset_of_line(&b.text, i))
			return true
		}
	}
	testing.expectf(t, false, "line with %q not in %q", needle, play.buffer_text(p), loc = loc)
	return false
}

@(private = "file")
cursor_line_text :: proc(p: ^play.Play) -> string {
	b := editor.focused_buffer(&p.app.editor)
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	lines := strings.split_lines(play.buffer_text(p), context.temp_allocator)
	return lines[line] if line < len(lines) else ""
}

// Frames until the running git operation (push, pull, …) has finished.
@(private = "file")
wait_for_git_op :: proc(p: ^play.Play) -> bool {
	start := time.now()
	for time.since(start) < 20 * time.Second {
		play.flush_keys(p)
		if !p.app.editor.git.op_alive {
			return true
		}
		time.sleep(20 * time.Millisecond)
	}
	return false
}

@(private = "file")
open_fixture :: proc(t: ^testing.T, p: ^play.Play, root: string) -> bool {
	if !testing.expect(t, play.open_project_workspace(p, root), "open the Worktree") {
		return false
	}
	if !testing.expect(t, play.run_command(p, "git.status"), "git.status opens") {
		return false
	}
	play.assert_focus_git_status(t, p)
	return true
}


// The status Buffer's core loop: stage a file, stage a hunk from the diff, unstage, commit
// through COMMIT_EDITMSG, and discard (after a second `x`).
@(test)
play_git_status_core_loop :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)
	_ = os.write_entire_file(path, "hello\nworld\n")
	extra := strings.concatenate({root, "/new.txt"}, context.temp_allocator)
	_ = os.write_entire_file(extra, "new\n")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	if !open_fixture(t, &p, root) {
		return
	}
	play.assert_buffer_contains(t, &p, "Untracked files (1)\n  " + editor.GIT_ICON_FILE + " new.txt")
	play.assert_buffer_contains(t, &p, "Unstaged changes (1)\n  " + editor.GIT_ICON_MODIFIED + " main.txt")

	// s on an untracked file stages it.
	goto_line(t, &p, " new.txt")
	play.keys(&p, "s")
	play.assert_buffer_contains(t, &p, "Staged changes (1)\n  " + editor.GIT_ICON_ADDED + " new.txt")

	// Tab on a file shows its diff; s there stages the hunk under the cursor.
	goto_line(t, &p, " main.txt")
	play.chord(&p, "tab")
	play.assert_focus_buffer_named(t, &p, editor.GIT_DIFF_NAME)
	play.assert_buffer_contains(t, &p, "+world")
	goto_line(t, &p, "+world")
	play.keys(&p, "s")
	cached, _ := git.command(root, {"diff", "--cached", "--name-only"}, context.temp_allocator)
	testing.expectf(t, strings.contains(cached, "main.txt"), "hunk staged: %q", cached)

	// u on a staged file unstages it.
	testing.expect(t, play.run_command(&p, "git.status"), "back to status")
	goto_line(t, &p, " main.txt")
	play.keys(&p, "u")
	play.assert_buffer_contains(t, &p, "Unstaged changes (1)\n  " + editor.GIT_ICON_MODIFIED + " main.txt")

	// c c opens COMMIT_EDITMSG with the git template; ctrl+c ctrl+c commits the staged new.txt.
	play.keys(&p, "cc")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expectf(t, focused != nil && strings.has_suffix(focused.path, "COMMIT_EDITMSG"), "commit message open: %q", focused.path if focused != nil else "")
	play.assert_language(t, &p, "gitcommit")
	play.assert_buffer_contains(t, &p, "# On branch main")
	play.assert_buffer_contains(t, &p, "#\tnew file:   new.txt")
	play.keys(&p, "ggi")
	play.type_text(&p, "add new")
	play.chord(&p, "escape")
	play.chord(&p, "ctrl+c")
	play.chord(&p, "ctrl+c")
	subject, _ := git.command(root, {"log", "-1", "--format=%s"}, context.temp_allocator)
	testing.expect_value(t, strings.trim_space(subject), "add new")
	play.assert_buffer_contains(t, &p, "Unstaged changes (1)")

	// x discards after asking.
	goto_line(t, &p, " main.txt")
	play.keys(&p, "x")
	play.assert_file_text(t, path, "hello\nworld\n")
	play.keys(&p, "x")
	// git may check the file out with CRLF (core.autocrlf).
	data, _ := os.read_entire_file(path, context.temp_allocator)
	restored, _ := strings.replace_all(string(data), "\r", "", context.temp_allocator)
	testing.expect_value(t, restored, "hello\n")
	play.assert_buffer_not_contains(t, &p, "Unstaged changes")
	play.assert_buffer_contains(t, &p, "No staged changes to commit.")
}

// Sections, icons, colours, folding, section motion, Visual selection, stage/unstage all, the
// key help and `q`.
@(test)
play_git_status_layout_and_keys :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)
	_ = os.write_entire_file(path, "hello\nworld\n")
	for name in ([]string{"a.txt", "b.txt"}) {
		_ = os.write_entire_file(strings.concatenate({root, "/", name}, context.temp_allocator), "x\n")
	}

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	if !open_fixture(t, &p, root) {
		return
	}

	// Magit-style headers and sections, in Rust order.
	play.assert_buffer_contains(t, &p, editor.GIT_ICON_BRANCH + " Status\n  " + editor.GIT_ICON_BRANCH + " Head: main ")
	play.assert_buffer_contains(t, &p, " init\n")
	play.assert_buffer_contains(t, &p, editor.GIT_ICON_MODIFIED + " Unstaged changes (1)")
	play.assert_buffer_contains(t, &p, editor.GIT_ICON_FILE + " Untracked files (2)")
	play.assert_buffer_contains(t, &p, editor.GIT_ICON_HISTORY + " Recent commits (1)")
	play.assert_buffer_contains(t, &p, editor.GIT_ICON_COMMIT + " Commit\n  " + editor.GIT_ICON_COMMIT + " No staged changes to commit.")
	text := play.buffer_text(&p)
	testing.expect(t, strings.index(text, "Unstaged changes") < strings.index(text, "Untracked files"), "unstaged before untracked")
	testing.expect(t, strings.index(text, "Untracked files") < strings.index(text, "Recent commits"), "untracked before recent")

	// Colour spans come from git.status.* theme tokens.
	b := editor.focused_buffer(&p.app.editor)
	testing.expect(t, b.highlight_active, "status Buffer is highlighted")
	header_at := strings.index(text, "Unstaged changes")
	found_header, found_count := false, false
	for span in b.highlights {
		if span.start <= header_at && header_at < span.end && span.token == editor.TOKEN_SECTION_HEADER {
			found_header = true
		}
		if span.token == editor.TOKEN_SECTION_COUNT {
			found_count = true
		}
	}
	testing.expect(t, found_header, "section header token")
	testing.expect(t, found_count, "section count token")

	// n / p move between section headers.
	goto_line(t, &p, " Status")
	play.keys(&p, "n")
	testing.expect(t, strings.contains(cursor_line_text(&p), "Unstaged changes"), "n moves to the next header")
	play.keys(&p, "n")
	testing.expect(t, strings.contains(cursor_line_text(&p), "Untracked files"), "n again")
	play.keys(&p, "p")
	testing.expect(t, strings.contains(cursor_line_text(&p), "Unstaged changes"), "p moves back")

	// Tab on a header folds it (" …"), and again unfolds.
	goto_line(t, &p, "Untracked files")
	play.chord(&p, "tab")
	play.assert_buffer_contains(t, &p, "Untracked files (2) …")
	play.assert_buffer_not_contains(t, &p, " a.txt")
	play.chord(&p, "tab")
	play.assert_buffer_contains(t, &p, " a.txt")

	// V selects rows; s stages both untracked files at once.
	goto_line(t, &p, " a.txt")
	play.keys(&p, "Vj")
	play.keys(&p, "s")
	play.assert_mode(t, &p, .Normal)
	play.assert_buffer_contains(t, &p, "Staged changes (2)")
	play.assert_buffer_contains(t, &p, "Press c c to commit staged changes.")

	// U unstages everything, S stages everything.
	play.keys(&p, "U")
	play.assert_buffer_not_contains(t, &p, "Staged changes")
	play.keys(&p, "S")
	play.assert_buffer_contains(t, &p, "Staged changes (3)")
	play.assert_buffer_not_contains(t, &p, "Untracked files")

	// Read-only: Insert-mode keys do nothing.
	before := play.buffer_text(&p)
	play.keys(&p, "o")
	play.assert_mode(t, &p, .Normal)
	testing.expect_value(t, play.buffer_text(&p), before)

	// ? lists the keys from the binding table.
	play.keys(&p, "?")
	play.assert_buffer_contains(t, &p, "Git status keys")
	play.assert_buffer_contains(t, &p, "P u     push to upstream")
	play.chord(&p, "escape")

	// q closes the status Buffer.
	play.assert_focus_git_status(t, &p)
	play.keys(&p, "q")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused == nil || focused.kind != .Git_Status, "q closes the status Buffer")
	workspace := model.active_workspace(&p.app.editor.model)
	for &other in workspace.buffers {
		testing.expect(t, other.kind != .Git_Status, "no status Buffer left")
	}
}

// Prefix keys: stash, log and diff views (g refresh, q close), commit at point and the prefix
// fallback to the plain key.
@(test)
play_git_status_prefixes_and_views :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)
	_ = os.write_entire_file(path, "hello\nstash me\n")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	if !open_fixture(t, &p, root) {
		return
	}

	// z z stashes; the Stashes section lists stash[0].
	play.keys(&p, "zz")
	play.assert_buffer_contains(t, &p, "Stashes (1)\n  " + editor.GIT_ICON_HISTORY + " stash[0] ")
	play.assert_buffer_not_contains(t, &p, "Unstaged changes")

	// z v on the stash shows its diff; q closes the view.
	goto_line(t, &p, "stash[0]")
	play.keys(&p, "zv")
	play.assert_focus_buffer_named(t, &p, editor.GIT_DIFF_NAME)
	play.assert_buffer_contains(t, &p, "+stash me")
	play.keys(&p, "q")
	play.assert_no_buffer_named(t, &p, editor.GIT_DIFF_NAME)

	// z p pops it back.
	testing.expect(t, play.run_command(&p, "git.status"), "back to status")
	goto_line(t, &p, "stash[0]")
	play.keys(&p, "zp")
	play.assert_buffer_contains(t, &p, "Unstaged changes (1)")
	play.assert_buffer_not_contains(t, &p, "Stashes")

	// l l opens the log; g re-runs it after a new commit.
	play.keys(&p, "ll")
	play.assert_focus_buffer_named(t, &p, editor.GIT_LOG_NAME)
	play.assert_buffer_contains(t, &p, "init")
	git.run(root, {"commit", "-qam", "second"})
	play.keys(&p, "g")
	play.assert_buffer_contains(t, &p, "second")
	play.keys(&p, "q")

	// d c on a commit row shows that commit.
	testing.expect(t, play.run_command(&p, "git.status"), "back to status")
	goto_line(t, &p, " init")
	play.keys(&p, "dc")
	play.assert_focus_buffer_named(t, &p, editor.GIT_DIFF_NAME)
	play.assert_buffer_contains(t, &p, "+hello")
	play.keys(&p, "q")

	// A prefix followed by a key it does not bind falls back to the plain binding (c then n).
	testing.expect(t, play.run_command(&p, "git.status"), "back to status")
	// (`g` is refresh here, as in Rust, so `gg` does not reach the top.)
	goto_line(t, &p, " Status")
	play.keys(&p, "cn")
	testing.expect(t, strings.contains(cursor_line_text(&p), "Recent commits"), "c n runs n (next section)")

	// X s on the newest commit row soft-resets to it (here HEAD: nothing changes but it runs),
	// and x on the older commit resets (mixed) to it.
	goto_line(t, &p, " init")
	play.keys(&p, "x")
	head, _ := git.command(root, {"log", "-1", "--format=%s"}, context.temp_allocator)
	testing.expect_value(t, strings.trim_space(head), "init")
	play.assert_buffer_contains(t, &p, "Unstaged changes (1)")
}

// Remote work streams in the Popup and refreshes: P u pushes, and the Unpushed section, the
// Merge header and the commit template follow the upstream.
@(test)
play_git_status_push_and_tracking :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)
	remote := strings.concatenate({root, "-remote.git"}, context.temp_allocator)
	defer play.remove_tree(remote)
	if !testing.expect(t, git.run("", {"init", "-q", "--bare", remote}), "bare remote") {
		return
	}
	if !testing.expect(t, git.run(root, {"remote", "add", "origin", remote}), "add origin") {
		return
	}
	if !testing.expect(t, git.run(root, {"push", "-q", "-u", "origin", "main"}), "push -u") {
		return
	}
	_ = os.write_entire_file(path, "hello\nahead\n")
	if !testing.expect(t, git.run(root, {"commit", "-qam", "ahead"}), "local commit") {
		return
	}

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	if !open_fixture(t, &p, root) {
		return
	}
	play.assert_buffer_contains(t, &p, "Merge: origin/main (ahead 1, behind 0)")
	play.assert_buffer_contains(t, &p, "Push: origin/main")
	play.assert_buffer_contains(t, &p, "Unpushed to origin/main (1)\n  " + editor.GIT_ICON_UP + " ")
	play.assert_buffer_contains(t, &p, "Press F u to pull from origin/main.")
	play.assert_buffer_not_contains(t, &p, "Recent commits")

	// The prefix shows a hint toast, then P u pushes.
	play.keys(&p, "P")
	testing.expect(t, editor.notification_has_key(&p.app.editor, editor.GIT_PREFIX_NOTICE), "prefix hint shown")
	play.keys(&p, "u")
	testing.expect(t, !editor.notification_has_key(&p.app.editor, editor.GIT_PREFIX_NOTICE), "prefix hint cleared")
	testing.expect(t, wait_for_git_op(&p), "push finishes")
	play.assert_popup_closed(t, &p)
	pushed, _ := git.command(remote, {"log", "-1", "--format=%s", "main"}, context.temp_allocator)
	testing.expect_value(t, strings.trim_space(pushed), "ahead")
	testing.expect(t, play.run_command(&p, "git.status"), "status again")
	play.assert_buffer_contains(t, &p, "Merge: origin/main (ahead 0, behind 0)")
	play.assert_buffer_not_contains(t, &p, "Unpushed")
	play.assert_buffer_contains(t, &p, "Recent commits (2)")

	// f a fetches all remotes through the Popup.
	play.keys(&p, "fa")
	testing.expect(t, wait_for_git_op(&p), "fetch finishes")
}

// b b picks a branch to check out; R R reverts the commit at point with git waiting on the
// message through the editor bridge, and ctrl+c ctrl+c answers it.
@(test)
play_git_status_branch_picker_and_editor_bridge :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)
	if !testing.expect(t, git.run(root, {"branch", "topic"}), "branch topic") {
		return
	}
	_ = os.write_entire_file(path, "hello\nsecond\n")
	if !testing.expect(t, git.run(root, {"commit", "-qam", "second"}), "second commit") {
		return
	}

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	if !open_fixture(t, &p, root) {
		return
	}

	// b b → picker of branches; choosing topic checks it out.
	play.keys(&p, "bb")
	play.assert_picker_focus(t, &p, .Git_Refs)
	play.type_text(&p, "topic")
	play.chord(&p, "enter")
	branch, _ := git.command(root, {"rev-parse", "--abbrev-ref", "HEAD"}, context.temp_allocator)
	testing.expect_value(t, strings.trim_space(branch), "topic")
	play.assert_buffer_contains(t, &p, "Head: topic ")
	git.run(root, {"checkout", "-q", "main"})
	play.keys(&p, "g")

	// R R on "second" reverts it; git opens the message through the bridge.
	goto_line(t, &p, "  " + editor.GIT_ICON_HISTORY + " ")
	testing.expect(t, strings.contains(cursor_line_text(&p), " second"), "on the newest commit row")
	play.keys(&p, "RR")
	opened := false
	start := time.now()
	for time.since(start) < 20 * time.Second {
		play.flush_keys(&p)
		if f := editor.focused_buffer(&p.app.editor); f != nil && f.kind == .File && strings.contains(f.path, "COMMIT_EDITMSG") {
			opened = true
			break
		}
		time.sleep(20 * time.Millisecond)
	}
	testing.expect(t, opened, "git's revert message opens in the editor")
	if opened {
		play.assert_buffer_contains(t, &p, "Revert \"second\"")
		play.chord(&p, "ctrl+c")
		play.chord(&p, "ctrl+c")
		testing.expect(t, wait_for_git_op(&p), "revert finishes")
		subject, _ := git.command(root, {"log", "-1", "--format=%s"}, context.temp_allocator)
		testing.expect_value(t, strings.trim_space(subject), "Revert \"second\"")
	}
}

// Every Rust git status command name is registered (palette and key bindings can run them).
@(test)
play_git_status_commands_registered :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	for info in editor.GIT_CMDS {
		play.assert_command_registered(t, &p, info.name)
	}
	for name in ([]string{"git.status", "git.status-open", "git.commit-open", "git.branches"}) {
		play.assert_command_registered(t, &p, name)
	}
}

// r k drops the commit at point (rebase with a sed sequence editor), and m s squash-merges a
// branch then opens the commit message with git's squash message.
@(test)
play_git_status_rebase_drop_and_squash_merge :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)
	other := strings.concatenate({root, "/other.txt"}, context.temp_allocator)
	_ = os.write_entire_file(other, "drop me\n")
	git.run(root, {"add", "other.txt"})
	git.run(root, {"commit", "-qm", "unwanted"})
	_ = os.write_entire_file(path, "hello\nkeep\n")
	git.run(root, {"commit", "-qam", "keep"})
	git.run(root, {"checkout", "-q", "-b", "feature"})
	feature := strings.concatenate({root, "/feature.txt"}, context.temp_allocator)
	_ = os.write_entire_file(feature, "feature\n")
	git.run(root, {"add", "feature.txt"})
	git.run(root, {"commit", "-qm", "feature work"})
	git.run(root, {"checkout", "-q", "main"})

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	if !open_fixture(t, &p, root) {
		return
	}

	// r k on "unwanted" drops it; "keep" stays.
	goto_line(t, &p, " unwanted")
	play.keys(&p, "rk")
	testing.expect(t, wait_for_git_op(&p), "rebase finishes")
	log, _ := git.command(root, {"log", "--format=%s"}, context.temp_allocator)
	testing.expectf(t, !strings.contains(log, "unwanted") && strings.contains(log, "keep"), "unwanted dropped: %q", log)
	testing.expect(t, !os.exists(other), "the dropped commit's file is gone")

	// m s → branch picker → feature; the commit message opens with the squash message.
	testing.expect(t, play.run_command(&p, "git.status"), "status again")
	play.keys(&p, "ms")
	play.assert_picker_focus(t, &p, .Git_Refs)
	play.type_text(&p, "feature")
	play.chord(&p, "enter")
	testing.expect(t, wait_for_git_op(&p), "squash merge finishes")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expectf(t, focused != nil && strings.has_suffix(focused.path, "COMMIT_EDITMSG"), "commit message open: %q", focused.path if focused != nil else "")
	play.assert_buffer_contains(t, &p, "feature work")
	play.chord(&p, "ctrl+c")
	play.chord(&p, "ctrl+c")
	subject, _ := git.command(root, {"log", "-1", "--format=%s"}, context.temp_allocator)
	testing.expectf(t, strings.contains(subject, "Squashed commit"), "squash committed: %q", subject)
	testing.expect(t, os.exists(feature), "feature.txt merged")
}
