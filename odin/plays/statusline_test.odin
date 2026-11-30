package plays

import "core:strings"
import "core:testing"
import "libs:app"
import "libs:editor"
import "libs:play"

// The statusline shows the Workspace's git branch and the focused Buffer's language.
@(test)
play_statusline_segments :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.odin", "package main\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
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

	testing.expect(t, play.open_project_workspace(&p, root), "open the Worktree")
	testing.expect(t, play.open_file(&p, path), "open the file")
	left, right := app.statusline_text(p.app, context.temp_allocator)
	testing.expectf(t, strings.has_prefix(left, "NORMAL main.odin"), "left: %q", left)
	testing.expectf(t, strings.contains(right, "main"), "branch on the right: %q", right)
	testing.expectf(
		t,
		strings.contains(right, editor.language_icon("odin")),
		"language icon on the right: %q",
		right,
	)
	testing.expectf(t, strings.has_suffix(right, "1:1"), "cursor last: %q", right)
}
