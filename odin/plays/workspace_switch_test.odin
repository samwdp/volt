package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:play"

@(private = "file")
picker_has_path :: proc(p: ^play.Play, path: string) -> bool {
	for row in editor.picker_rows(&p.app.editor) {
		if row.path == path {
			return true
		}
	}
	return false
}

@(private = "file")
picker_label_of :: proc(p: ^play.Play, path: string) -> string {
	for row in editor.picker_rows(&p.app.editor) {
		if row.path == path {
			return row.label
		}
	}
	return ""
}

// workspace.switch lists the open Workspaces, the projects saved in `projects.json` (the file the
// Rust editor writes too) at once, and what the background scan finds: repositories and worktrees
// with their repository. Choosing a project opens it; the scan result is saved back.
@(test)
play_workspace_switch_lists_saved_and_discovered :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree(
		"switch_projects",
		{
			"scan/repo/.git/HEAD",
			"scan/repo/.git/worktrees/feature/commondir",
			"scan/repo-feature/README.md",
			"elsewhere/saved/README.md",
		},
	)
	testing.expect(t, wrote, "fixture tree should be written")
	if !wrote {
		return
	}
	defer delete(root)
	defer play.remove_fixture_tree(root)
	scan := strings.concatenate({root, "/scan"}, context.temp_allocator)
	repo := strings.concatenate({scan, "/repo"}, context.temp_allocator)
	feature := strings.concatenate({scan, "/repo-feature"}, context.temp_allocator)
	saved := strings.concatenate({root, "/elsewhere/saved"}, context.temp_allocator)
	// A worktree: `.git` is a file naming its git dir; `commondir` leads back to the repository.
	_ = os.write_entire_file(strings.concatenate({repo, "/.git/worktrees/feature/commondir"}, context.temp_allocator), "../..\n")
	_ = os.write_entire_file(strings.concatenate({feature, "/.git"}, context.temp_allocator), strings.concatenate({"gitdir: ", repo, "/.git/worktrees/feature\n"}, context.temp_allocator))

	// projects.json as the Rust editor saves it (Windows paths), with a project outside the roots.
	path := play.user_library_path("user.dll")
	defer delete(path)
	{
		first, err := play.open_with_user_library(path)
		testing.expect(t, err == nil, "Play should open")
		play.close(&first)
	}
	state := os.get_env("VOLT_STATE_DIR", context.temp_allocator)
	saved_native, _ := strings.replace_all(saved, "/", "\\\\", context.temp_allocator)
	json := strings.concatenate(
		{
			`{"version":1,"fingerprint":{"roots":[]},"projects":[{"name":"saved","root":"`,
			saved_native,
			`","kind":"git","repository_name":"saved","repository_root":"`,
			saved_native,
			`"}]}`,
		},
		context.temp_allocator,
	)
	testing.expect(t, os.write_entire_file(strings.concatenate({state, "/projects.json"}, context.temp_allocator), json) == nil, "seed projects.json")

	p, err := play.open_with_user_library(path, keep_state = true)
	testing.expect(t, err == nil, "Play should reopen")
	defer play.close(&p)
	play.set_project_roots(&p, scan)

	testing.expect(t, play.run_command(&p, "workspace.switch"), "workspace.switch opens")
	testing.expect(t, picker_has_path(&p, saved), "the saved project shows before any scan")
	start := time.now()
	for time.since(start) < 8 * time.Second && !picker_has_path(&p, feature) {
		app.frame(p.app)
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, picker_has_path(&p, repo), "the scan finds the repository")
	testing.expect(t, picker_has_path(&p, feature), "the scan finds the worktree")
	label := picker_label_of(&p, feature)
	testing.expectf(t, strings.contains(label, "worktree of repo"), "worktree label: %q", label)

	// The scan replaced the list and saved it in the shared format.
	data, _ := os.read_entire_file(strings.concatenate({state, "/projects.json"}, context.temp_allocator), context.temp_allocator)
	testing.expectf(t, strings.contains(string(data), `"kind": "git_worktree"`), "saved: %s", string(data))

	testing.expect(t, play.picker_select_path(&p, repo), "repo row reachable")
	play.chord(&p, "enter")
	play.assert_project_workspace(t, &p, repo)

	testing.expect(t, play.run_command(&p, "workspace.switch"), "workspace.switch opens again")
	open_label := ""
	for row in editor.picker_rows(&p.app.editor) {
		if row.workspace >= 0 && strings.contains(row.label, "repo") {
			open_label = row.label
		}
	}
	testing.expectf(t, strings.contains(open_label, "open"), "the open workspace leads: %q", open_label)
	testing.expect(t, !picker_has_path(&p, repo), "an open project is listed once, as a workspace")
}
