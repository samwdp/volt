package plays

import "core:testing"
import "libs:editor"
import "libs:play"

@(test)
play_leader_space_g_s_opens_git_status :: proc(t: ^testing.T) {
	root, _, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "should open Project Workspace")
	testing.expect(t, play.chord(&p, "space"), "leader Space starts a sequence")
	testing.expect(t, play.chord(&p, "g"), "leader g continues")
	testing.expect(t, play.chord(&p, "s"), "leader s runs git.status")
	play.assert_focus_git_status(t, &p)
}

@(test)
play_ctrl_period_lists_workspace_files :: proc(t: ^testing.T) {
	root, _, fixture_ok := play.make_git_worktree("tracked.txt", "body\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "should open Project Workspace")
	testing.expect(t, play.chord(&p, "ctrl+."), "Ctrl+. should open the files picker")
	play.assert_picker_focus(t, &p, editor.Picker_Source.Files)
	play.assert_picker_row(t, &p, 0, "tracked.txt")
}
