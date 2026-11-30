package user

import "user:sdk"

// The `git` Builtin Plugin: the magit-style `*git-status*` Buffer and its commands.
// Keys inside the status Buffer (prefixes such as `c c`, `P u`, `z z`) are handled by the host
// (libs/editor/git_keys.odin); press `?` there for the list. Every command below can also be run
// from the command picker or bound to a key.

@(private)
git_status_actions := [?]sdk.Action {
	{kind = .Open_Buffer, target = "*git-status*", detail = "git-status"},
}

// Name, description, and the host action that runs it (the command's own name).
@(private)
git_specs := [?]Command_Spec {
	{"git.status.refresh", "Refreshes the git status buffer", "git.status.refresh"},
	{"git.status.next-section", "Moves to the next git status section", "git.status.next-section"},
	{"git.status.previous-section", "Moves to the previous git status section", "git.status.previous-section"},
	{"git.status.stage", "Stages the file under the cursor or the selection, or everything", "git.status.stage"},
	{"git.status.stage-all", "Stages all unstaged changes", "git.status.stage-all"},
	{"git.status.unstage", "Unstages the file under the cursor or the selection", "git.status.unstage"},
	{"git.status.unstage-all", "Unstages all staged changes", "git.status.unstage-all"},
	{"git.status.discard-or-reset", "Discards the changes of the file under the cursor; on a commit, resets to it", "git.status.discard-or-reset"},
	{"git.status.close", "Closes the active git buffer", "git.status.close"},
	{"git.status.help", "Lists the git status keys", "git.status.help"},
	{"git.status.cherry-open", "Shows commits not yet in upstream", "git.status.cherry-open"},
	{"git.status.apply-commit", "Applies the commit under the cursor without committing", "git.status.apply-commit"},
	{"git.status.commit", "Opens the commit message for the staged changes", "git.status.commit"},
	{"git.commit-open", "Opens the commit message for the staged changes", "git.status.commit"},
	{"git.status.push-pushremote", "Pushes to the push remote", "git.status.push-pushremote"},
	{"git.status.push-upstream", "Pushes to the upstream remote", "git.status.push-upstream"},
	{"git.status.fetch-pushremote", "Fetches from the push remote", "git.status.fetch-pushremote"},
	{"git.status.fetch-upstream", "Fetches from the upstream remote", "git.status.fetch-upstream"},
	{"git.status.fetch-all", "Fetches from all remotes", "git.status.fetch-all"},
	{"git.status.pull-upstream", "Pulls from the upstream remote", "git.status.pull-upstream"},
	{"git.status.branches", "Picks a branch to check out", "git.status.branches"},
	{"git.branches", "Picks a branch to check out", "git.status.branches"},
	{"git.worktree.create", "Creates a git worktree for a branch and opens it", "git.worktree.create"},
	{"git.status.merge", "Merges a branch, or continues a merge in progress", "git.status.merge"},
	{"git.status.merge-edit", "Merges a branch and edits the commit message", "git.status.merge-edit"},
	{"git.status.merge-no-commit", "Merges a branch without committing", "git.status.merge-no-commit"},
	{"git.status.merge-squash", "Squash merges a branch", "git.status.merge-squash"},
	{"git.status.merge-preview", "Shows what merging a branch would change", "git.status.merge-preview"},
	{"git.status.merge-abort", "Aborts the merge in progress", "git.status.merge-abort"},
	{"git.status.rebase-pushremote", "Rebases onto the push remote", "git.status.rebase-pushremote"},
	{"git.status.rebase-upstream", "Rebases onto upstream", "git.status.rebase-upstream"},
	{"git.status.rebase-onto", "Rebases onto a branch, or edits the todo of a rebase in progress", "git.status.rebase-onto"},
	{"git.status.rebase-interactive", "Starts an interactive rebase onto a branch", "git.status.rebase-interactive"},
	{"git.status.rebase-continue", "Continues the current rebase", "git.status.rebase-continue"},
	{"git.status.rebase-skip", "Skips the current rebase commit", "git.status.rebase-skip"},
	{"git.status.rebase-abort", "Aborts the current rebase", "git.status.rebase-abort"},
	{"git.status.rebase-autosquash", "Rebases onto upstream folding in fixup! and squash! commits", "git.status.rebase-autosquash"},
	{"git.status.rebase-edit-commit", "Rebases to stop at the commit under the cursor", "git.status.rebase-edit-commit"},
	{"git.status.rebase-reword", "Rebases to reword the commit under the cursor", "git.status.rebase-reword"},
	{"git.status.rebase-remove-commit", "Rebases to drop the commit under the cursor", "git.status.rebase-remove-commit"},
	{"git.status.diff-dwim", "Shows the most relevant diff for the row under the cursor", "git.status.diff-dwim"},
	{"git.status.diff-staged", "Shows the staged diff", "git.status.diff-staged"},
	{"git.status.diff-unstaged", "Shows the unstaged diff", "git.status.diff-unstaged"},
	{"git.diff", "Shows the working tree diff against HEAD", "git.diff"},
	{"git.status.diff-commit", "Shows the commit under the cursor, or HEAD", "git.status.diff-commit"},
	{"git.status.diff-stash", "Shows the stash under the cursor", "git.status.diff-stash"},
	{"git.status.diff-range", "Diffs the selected commits", "git.status.diff-range"},
	{"git.status.diff-paths", "Diffs the selected files against HEAD", "git.status.diff-paths"},
	{"git.log", "Opens the git log buffer", "git.log"},
	{"git.status.log-head", "Shows HEAD history", "git.status.log-head"},
	{"git.status.log-related", "Shows the branch, upstream and push remote history", "git.status.log-related"},
	{"git.status.log-other", "Shows the history of another branch", "git.status.log-other"},
	{"git.status.log-branches", "Shows the history of all local branches", "git.status.log-branches"},
	{"git.status.log-all-branches", "Shows the history of local and remote branches", "git.status.log-all-branches"},
	{"git.status.log-all", "Shows the complete history", "git.status.log-all"},
	{"git.status.stash-both", "Stashes index and worktree", "git.status.stash-both"},
	{"git.status.stash-index", "Stashes the index only", "git.status.stash-index"},
	{"git.status.stash-worktree", "Stashes the worktree, keeping the index", "git.status.stash-worktree"},
	{"git.status.stash-keep-index", "Stashes while keeping the index", "git.status.stash-keep-index"},
	{"git.status.stash-apply", "Applies the stash under the cursor", "git.status.stash-apply"},
	{"git.status.stash-pop", "Pops the stash under the cursor", "git.status.stash-pop"},
	{"git.status.stash-drop", "Drops the stash under the cursor", "git.status.stash-drop"},
	{"git.status.stash-show", "Shows the stash under the cursor", "git.status.stash-show"},
	{"git.stash-list", "Opens the git stash list buffer", "git.stash-list"},
	{"git.status.cherry-pick", "Cherry-picks a commit, or continues a sequence in progress", "git.status.cherry-pick"},
	{"git.status.cherry-pick-apply", "Applies a commit without committing, or aborts a sequence", "git.status.cherry-pick-apply"},
	{"git.status.cherry-pick-skip", "Skips the current cherry-pick or revert commit", "git.status.cherry-pick-skip"},
	{"git.status.revert", "Reverts a commit, or continues a sequence in progress", "git.status.revert"},
	{"git.status.revert-no-commit", "Reverts without committing, or aborts a sequence", "git.status.revert-no-commit"},
	{"git.status.revert-skip", "Skips the current revert or cherry-pick commit", "git.status.revert-skip"},
	{"git.status.revert-abort", "Aborts the current revert or cherry-pick", "git.status.revert-abort"},
	{"git.status.reset-mixed", "Resets to a commit, keeping changes unstaged", "git.status.reset-mixed"},
	{"git.status.reset-soft", "Resets to a commit, keeping changes staged", "git.status.reset-soft"},
	{"git.status.reset-hard", "Resets to a commit, discarding changes", "git.status.reset-hard"},
	{"git.status.reset-keep", "Resets to a commit, keeping local changes", "git.status.reset-keep"},
	{"git.status.reset-index", "Resets the index to HEAD", "git.status.reset-index"},
	{"git.status.reset-worktree", "Resets tracked files in the worktree to the index", "git.status.reset-worktree"},
	{"git.status.checkout-file", "Restores the file under the cursor from HEAD", "git.status.checkout-file"},
}

@(private)
git_actions: [len(git_specs)]sdk.Action

// `git.status` and `git.status-open` open the Buffer; the rest run host git commands.
@(private)
git_commands: [len(git_specs) + 2]sdk.Command

@(private)
build_git_package :: proc "contextless" () -> sdk.Package {
	git_commands[0] = sdk.command("git.status", "Open the git status buffer", git_status_actions[:])
	git_commands[1] = sdk.command("git.status-open", "Open the git status buffer", git_status_actions[:])
	fill_commands(git_specs[:], git_commands[2:], git_actions[:])
	return sdk.make_package("git", "Magit-style git workflows surfaced as buffers", true, git_commands[:])
}
