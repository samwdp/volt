package plays

import "core:testing"
import "libs:play"

@(test)
play_git_status_fringe_after_save :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	// git stays opt-in; this Play activates the Builtin Plugin.
	testing.expect(t, play.activate_package(&p, "git"), "git package should activate")
	play.assert_package_active(t, &p, "git")
	play.assert_command_registered(t, &p, "git.status")

	testing.expect(t, play.open_project_workspace(&p, root), "Play should open the Worktree as a Project Workspace")
	play.assert_project_workspace(t, &p, root)

	testing.expect(t, play.open_file(&p, path), "Play should open the tracked file")
	play.assert_focus_file(t, &p, path)
	play.assert_buffer_text(t, &p, "hello\n")
	play.assert_git_fringe(t, &p, 0, .None)

	testing.expect(t, play.run_command(&p, "git.status"), "git.status should open")
	play.assert_focus_git_status(t, &p)
	play.assert_buffer_not_contains(t, &p, "modified main.txt")

	testing.expect(t, play.open_file(&p, path), "Play should refocus the File Buffer")
	testing.expect(t, play.keys(&p, "ggA"), "Play should append on the first line")
	play.type_text(&p, " volt")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "hello volt\n")
	play.assert_file_text(t, path, "hello\n")
	play.assert_git_fringe(t, &p, 0, .Modified)

	testing.expect(t, play.chord(&p, "ctrl+s"), "Play should save")
	play.assert_file_text(t, path, "hello volt\n")
	play.assert_git_fringe(t, &p, 0, .Modified)

	testing.expect(t, play.run_command(&p, "git.status"), "git.status should refresh")
	play.assert_focus_git_status(t, &p)
	play.assert_buffer_contains(t, &p, "Unstaged changes (1)")
	play.assert_buffer_contains(t, &p, "modified main.txt")
}
