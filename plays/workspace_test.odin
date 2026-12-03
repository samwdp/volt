package plays

import "core:strings"
import "core:testing"
import "libs:buffer"
import "libs:editor"
import "libs:play"

// A directory tree for Plays: `alpha/a.txt`, `alpha/b.txt`, `beta/b.txt` and `top.txt` under a fresh root.
@(private = "file")
tree :: proc(name: string) -> (root: string, ok: bool) {
	return play.fixture_tree(name, {"alpha/a.txt", "alpha/b.txt", "beta/b.txt", "top.txt"})
}

// Opens the root's listing, then `alpha` (line 0) and `beta` (line 1) as Project Workspaces.
// Leaves `alpha` active with the Default Workspace plus two Project Workspaces open.
@(private = "file")
open_alpha_and_beta :: proc(p: ^play.Play, root: string) -> bool {
	play.open_directory(p, root) or_return
	play.chord(p, "j") or_return
	play.keys(p, "gw") or_return
	play.chord(p, "-") or_return
	return play.keys(p, "gw")
}

@(test)
play_oil_lists_and_navigates_directories :: proc(t: ^testing.T) {
	root, wrote := tree("oil_nav")
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, play.open_directory(&p, root), "directory should open")
	play.assert_focus_directory(t, &p, root)
	// Directories first, with a trailing slash; then files. Icons are draw-time only.
	play.assert_buffer_text(t, &p, "alpha/\nbeta/\ntop.txt")
	play.assert_workspace(t, &p, "default", "")

	// oil.open-entry on a directory row descends into it.
	play.chord(&p, "enter")
	play.assert_focus_directory(t, &p, play.fixture_path(root, "alpha", context.temp_allocator))
	play.assert_buffer_text(t, &p, "a.txt\nb.txt")

	// oil.open-parent returns to the listing.
	play.chord(&p, "-")
	play.assert_focus_directory(t, &p, root)

	// oil.open-entry on a file row opens a File Buffer.
	play.keys(&p, "jj")
	play.assert_cursor(t, &p, 2, 0)
	play.chord(&p, "enter")
	play.assert_focus_file(t, &p, play.fixture_path(root, "top.txt", context.temp_allocator))
	play.assert_buffer_text(t, &p, "top.txt")
	play.assert_workspace(t, &p, "default", "")
}

@(test)
play_oil_opens_project_workspace :: proc(t: ^testing.T) {
	root, wrote := tree("oil_project")
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_workspace(t, &p, "default", "")
	play.assert_workspace_count(t, &p, 1)

	play.open_directory(&p, root)
	play.chord(&p, "j")
	play.assert_cursor(t, &p, 1, 0)

	// oil.open-workspace turns the `beta/` row into a Project Workspace and switches to it.
	play.keys(&p, "gw")
	beta := play.fixture_path(root, "beta", context.temp_allocator)
	play.assert_workspace(t, &p, "beta", beta)
	play.assert_workspace_count(t, &p, 2)
	play.assert_focus_directory(t, &p, beta)
	play.assert_buffer_text(t, &p, "b.txt")
	testing.expect(t, workspace_has_scratch(&p), "new Project Workspace ships with *scratch*")

	// Opening the same root again reuses the existing Project Workspace.
	play.chord(&p, "-")
	play.chord(&p, "j")
	play.keys(&p, "gw")
	play.assert_workspace(t, &p, "beta", beta)
	play.assert_workspace_count(t, &p, 2)
}

@(private = "file")
workspace_has_scratch :: proc(p: ^play.Play) -> bool {
	workspace := editor.active_workspace(&p.app.editor)
	if workspace == nil {
		return false
	}
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == editor.SCRATCH_NAME {
			return true
		}
	}
	return false
}

// workspace.scratch focuses *scratch*; after the user closes it, the command recreates it.
@(test)
play_workspace_scratch_creates_and_refocuses :: proc(t: ^testing.T) {
	root, wrote := tree("ws_scratch")
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	alpha := play.fixture_path(root, "alpha", context.temp_allocator)
	testing.expect(t, play.open_project_workspace(&p, alpha), "open project workspace")
	testing.expect(t, workspace_has_scratch(&p), "scratch exists on create")

	testing.expect(t, play.run_command(&p, "workspace.scratch"), "workspace.scratch focuses")
	play.assert_focus_buffer_named(t, &p, editor.SCRATCH_NAME)
	play.assert_focus_kind(t, &p, .Scratch)

	testing.expect(t, play.run_command(&p, "buffer.close"), "close scratch")
	testing.expect(t, !workspace_has_scratch(&p), "scratch gone after close")

	testing.expect(t, play.run_command(&p, "workspace.scratch"), "workspace.scratch recreates")
	testing.expect(t, workspace_has_scratch(&p), "scratch recreated")
	play.assert_focus_buffer_named(t, &p, editor.SCRATCH_NAME)
}

@(test)
play_workspace_cycling_skips_default :: proc(t: ^testing.T) {
	root, wrote := tree("cycle_projects")
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	// With no Project Workspace, cycling is a no-op on the Default Workspace.
	play.keys(&p, "gt")
	play.assert_workspace(t, &p, "default", "")

	testing.expect(t, open_alpha_and_beta(&p, root), "Project Workspaces should open")
	alpha := play.fixture_path(root, "alpha", context.temp_allocator)
	beta := play.fixture_path(root, "beta", context.temp_allocator)
	play.assert_workspace_count(t, &p, 3)
	play.assert_workspace(t, &p, "alpha", alpha)

	// Project cycling visits only Project Workspaces and wraps without touching the Default one.
	play.keys(&p, "gt")
	play.assert_workspace(t, &p, "beta", beta)
	play.keys(&p, "gt")
	play.assert_workspace(t, &p, "alpha", alpha)
	play.keys(&p, "gT")
	play.assert_workspace(t, &p, "beta", beta)
	play.keys(&p, "gT")
	play.assert_workspace(t, &p, "alpha", alpha)
	play.assert_focus_directory(t, &p, alpha)
}

@(test)
play_cycling_from_default_enters_project_workspaces :: proc(t: ^testing.T) {
	root, wrote := tree("cycle_from_default")
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, open_alpha_and_beta(&p, root), "Project Workspaces should open")
	// The Dock reaches the Default Workspace; project cycling then enters the first or last Project.
	play.chord(&p, "ctrl+h")
	play.chord(&p, "j")
	play.assert_workspace(t, &p, "default", "")
	play.chord(&p, "escape")
	play.keys(&p, "gt")
	play.assert_workspace(t, &p, "beta", play.fixture_path(root, "beta", context.temp_allocator))

	play.chord(&p, "ctrl+h")
	play.chord(&p, "k")
	play.assert_workspace(t, &p, "default", "")
	play.chord(&p, "escape")
	play.keys(&p, "gT")
	play.assert_workspace(t, &p, "alpha", play.fixture_path(root, "alpha", context.temp_allocator))
}

@(test)
play_workspace_dock_cycles_workspaces :: proc(t: ^testing.T) {
	root, wrote := tree("dock_cycle")
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, open_alpha_and_beta(&p, root), "Project Workspaces should open")
	alpha := play.fixture_path(root, "alpha", context.temp_allocator)
	beta := play.fixture_path(root, "beta", context.temp_allocator)

	// The Dock lists the Default Workspace first, then the Project Workspaces in open order.
	play.assert_dock_focus(t, &p, false)
	play.assert_dock_entries(t, &p, {"default", "beta", "alpha"}, active = 2)

	// ctrl+h enters the Dock Minor Mode.
	play.chord(&p, "ctrl+h")
	play.assert_dock_focus(t, &p, true)
	// While focused, j/k cycle Workspaces instead of moving the cursor, and wrap.
	play.assert_cursor(t, &p, 0, 0)
	play.chord(&p, "j")
	play.assert_workspace(t, &p, "default", "")
	play.assert_dock_entries(t, &p, {"default", "beta", "alpha"}, active = 0)
	play.chord(&p, "j")
	play.assert_workspace(t, &p, "beta", beta)
	play.chord(&p, "k")
	play.assert_workspace(t, &p, "default", "")
	play.chord(&p, "k")
	play.assert_workspace(t, &p, "alpha", alpha)
	play.assert_dock_focus(t, &p, true)

	// Leaving the Dock restores Workspace bindings: j moves the cursor again.
	play.chord(&p, "escape")
	play.assert_dock_focus(t, &p, false)
	play.assert_cursor(t, &p, 0, 0)
	play.chord(&p, "j")
	play.assert_cursor(t, &p, 1, 0)
	play.assert_dock_focus(t, &p, false)
	play.assert_workspace(t, &p, "alpha", alpha)
}

@(test)
play_workspace_dock_overrides_vim_bindings :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	// A lone Default Workspace: the Dock focuses but there is nothing to cycle to.
	testing.expect(t, play.run_command(&p, "workspace.dock.focus"), "dock focus command should run")
	play.assert_dock_focus(t, &p, true)
	play.chord(&p, "j")
	play.assert_workspace(t, &p, "default", "")
	// Dock bindings override Vim: `i` does not enter Insert mode.
	play.chord(&p, "i")
	play.assert_mode(t, &p, .Normal)
	play.assert_dock_entries(t, &p, {"default"}, active = 0)

	testing.expect(t, play.run_command(&p, "workspace.dock.leave"), "dock leave command should run")
	play.assert_dock_focus(t, &p, false)
	play.chord(&p, "i")
	play.assert_mode(t, &p, .Insert)
}

@(test)
play_workspace_switch_picker :: proc(t: ^testing.T) {
	root, wrote := tree("switch_picker")
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, open_alpha_and_beta(&p, root), "Project Workspaces should open")
	testing.expect(t, play.run_command(&p, "workspace.switch"), "switch command should run")
	play.assert_picker_focus(t, &p, .Workspaces)
	// Open Workspaces first (then known projects; none under the Play's empty roots).
	rows := editor.picker_rows(&p.app.editor)
	testing.expect(t, len(rows) >= 3, "three open workspaces")
	for name, i in ([]string{"default", "beta", "alpha"}) {
		if i < len(rows) {
			testing.expectf(t, strings.has_prefix(rows[i].label, name) && rows[i].workspace >= 0, "row %d: %q", i, rows[i].label)
		}
	}

	play.chord(&p, "down")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_workspace(t, &p, "beta", play.fixture_path(root, "beta", context.temp_allocator))
}

@(test)
play_workspace_commands_inactive_without_user_library :: proc(t: ^testing.T) {
	p, err := play.open_with_user_library("")
	testing.expect_value(t, err, nil)
	defer play.close(&p)

	play.chord(&p, "ctrl+h")
	play.assert_dock_focus(t, &p, false)
	testing.expect(t, !play.run_command(&p, "workspace.next"), "no Plugin registers workspace.next")
	play.assert_workspace(t, &p, "default", "")
}

// workspace.clone: URL prompt → bare prompt → oil listing with suggested name.
@(test)
play_workspace_clone_prompts_oil :: proc(t: ^testing.T) {
	root, wrote := tree("clone_prompts")
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	clear(&p.app.editor.project_roots)
	append(&p.app.editor.project_roots, strings.clone(root, p.app.editor.model.allocator))
	testing.expect(t, play.run_command(&p, "workspace.clone"), "workspace.clone should run")
	testing.expect_value(t, p.app.editor.vim.pending_kind, editor.Pending_Kind.Line_Prompt)
	testing.expect_value(t, p.app.editor.line_prompt, editor.Line_Prompt_Kind.Workspace_Clone_Url)

	testing.expect(t, play.type_text(&p, "https://example.com/org/demo.git"), "type URL")
	testing.expect(t, play.chord(&p, "enter"), "submit URL")
	testing.expect_value(t, p.app.editor.line_prompt, editor.Line_Prompt_Kind.Workspace_Clone_Bare)

	testing.expect(t, play.type_text(&p, "n"), "not bare")
	testing.expect(t, play.chord(&p, "enter"), "submit bare")
	play.assert_focus_directory(t, &p, root)
	testing.expect(t, p.app.editor.pending_clone.active, "pending clone armed")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == .Directory, "oil Directory focused")
	if focused != nil {
		text := buffer.contents(&focused.text, context.temp_allocator)
		testing.expect(t, strings.contains(text, "demo"), "suggested clone name from URL")
	}
	play.assert_mode(t, &p, .Insert)
}
