package user

import "user:sdk"

// The `git` Builtin Plugin: status/fringe usefulness for a Project Workspace Worktree.
// Opt-in (`auto_load = false`); activate it when a git Worktree is the Workspace root.

@(private)
git_status_actions := [?]sdk.Action {
	{kind = .Open_Buffer, target = "*git-status*", detail = "git-status"},
}

@(private)
git_commands: [1]sdk.Command

@(private)
build_git_package :: proc "contextless" () -> sdk.Package {
	git_commands[0] = sdk.command("git.status", "Open the git status buffer", git_status_actions[:])
	return sdk.make_package("git", "Git integration (opt-in)", false, git_commands[:])
}
