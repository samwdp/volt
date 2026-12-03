package plays

import "core:os"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:git"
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
	play.assert_buffer_contains(t, &p, "  " + editor.GIT_ICON_MODIFIED + " main.txt")
}

@(test)
play_git_fringe_for_file_changed_before_open :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)
	testing.expect(t, os.write_entire_file(path, "hello\nworld\n") == nil, "fixture edit should be written")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "Play should open the Worktree as a Project Workspace")
	testing.expect(t, play.open_file(&p, path), "Play should open the tracked file")
	play.assert_git_fringe(t, &p, 0, .None)
	play.assert_git_fringe(t, &p, 1, .Added)
}

@(test)
play_git_fringe_for_workspace_below_repository_top :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)
	sub := strings.join({root, "sub"}, "/", context.temp_allocator)
	inner := strings.join({sub, "inner.txt"}, "/", context.temp_allocator)
	testing.expect(t, os.make_directory(sub) == nil, "fixture subdirectory should be created")
	testing.expect(t, os.write_entire_file(inner, "one\n") == nil, "fixture file should be written")
	testing.expect(t, git.run(root, []string{"add", "sub/inner.txt"}), "fixture file should be staged")
	testing.expect(t, git.run(root, []string{"commit", "-qm", "inner"}), "fixture file should be committed")
	testing.expect(t, os.write_entire_file(inner, "one\ntwo\n") == nil, "fixture edit should be written")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, sub), "Play should open the subdirectory as a Project Workspace")
	testing.expect(t, play.open_file(&p, inner), "Play should open the tracked file")
	play.assert_git_fringe(t, &p, 0, .None)
	play.assert_git_fringe(t, &p, 1, .Added)
}
