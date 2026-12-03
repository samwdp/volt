package plays

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:buffer"
import "libs:editor"
import "libs:git"
import "libs:model"
import "libs:play"

@(private = "file")
wait_for_worktree_fetch :: proc(p: ^play.Play) -> bool {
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

// Dashboard "+ new worktree": oil at common dir, streamed fetch, branch pick → path → Esc adds.
@(test)
play_worktree_dashboard_create_oil_flow :: proc(t: ^testing.T) {
	root, path, made := play.make_git_worktree("notes.txt", "hello\n")
	testing.expect(t, made, "git worktree fixture should be created")
	if !made {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	// A second local branch: `main` is already checked out, so worktree add needs another ref.
	testing.expect(t, git.run(root, {"branch", "topic"}), "create topic branch")

	testing.expect(t, play.open_project_workspace(&p, root), "open Project Workspace")
	testing.expect(t, play.run_command(&p, "workspace.dashboard"), "workspace.dashboard")
	play.assert_picker_focus(t, &p, .Worktrees)
	play.chord(&p, "enter") // "+ new worktree"

	testing.expect(t, p.app.editor.git.worktree_oil_buffer != 0, "oil buffer tracked for worktree flow")
	// Streamed fetch --prune (same path as status push) then branch picker.
	testing.expect(t, wait_for_worktree_fetch(&p), "fetch --prune finishes")
	testing.expect(t, play.wait_for_picker(&p, .Git_Refs, 5 * time.Second), "branch picker after fetch")
	rows := editor.picker_rows(&p.app.editor)
	topic_idx := -1
	for row, i in rows {
		if row.path == "topic" || row.label == "topic" {
			topic_idx = i
			break
		}
	}
	testing.expect(t, topic_idx >= 0, "topic branch in worktree picker")
	p.app.editor.picker.selected = topic_idx

	oil_id := p.app.editor.git.worktree_oil_buffer
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	testing.expect(t, p.app.editor.pending_worktree.active, "pending worktree after branch pick")
	testing.expect_value(t, p.app.editor.pending_worktree.buffer, oil_id)
	play.assert_mode(t, &p, .Insert)

	wt_name := "feature-wt"
	play.type_text(&p, wt_name)
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == .Directory, "typing into oil listing")
	listing := ""
	oil_dir := ""
	if focused != nil {
		listing = buffer.contents(&focused.text, context.temp_allocator)
		oil_dir = strings.clone(focused.path)
		testing.expectf(t, strings.contains(listing, wt_name), "typed path in oil, got %q", listing)
	}
	defer delete(oil_dir)
	play.chord(&p, "escape")

	testing.expect(t, !p.app.editor.pending_worktree.active, "pending cleared after Esc")
	wt_path := fmt.tprintf("%s/%s", oil_dir, wt_name)
	msgs := editor.messages(&p.app.editor)
	testing.expectf(t, os.exists(wt_path), "worktree missing. path=%q listing=%q msgs=%v", wt_path, listing, msgs)
	defer play.remove_tree(wt_path)
	ws := model.active_workspace(&p.app.editor.model)
	testing.expect(t, ws != nil && strings.contains(ws.root, wt_name), "new worktree workspace focused")
}
