package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:buffer"
import "libs:git"
import "libs:model"

// Git status keys, ported from the Rust `feature_spec` (user/git.rs). One table drives the key
// dispatch, the prefix hint toast, the `?` help Buffer and the `git.status.*` commands.
//
// A prefix key (c P f F b d l z m r A R X) waits GIT_PREFIX_TIMEOUT_MS for its second key; a
// second key the prefix does not know falls back to the plain binding, as in Rust. The revert
// prefix moved from `V` to `R` (`R R` reverts) because `V` is Visual Line: Rust's `V` reached
// Visual Line too, so its revert prefix was unreachable.

GIT_PREFIX_TIMEOUT_MS :: 1200
GIT_PREFIX_NOTICE :: "git.prefix"

Git_Prefix :: enum u8 {
	None,
	Commit,
	Push,
	Fetch,
	Pull,
	Branch,
	Diff,
	Log,
	Stash,
	Merge,
	Rebase,
	Cherry_Pick,
	Revert,
	Reset,
}

Git_Prefix_Info :: struct {
	key:   rune,
	label: string,
}

GIT_PREFIXES := [Git_Prefix]Git_Prefix_Info {
	.None        = {0, ""},
	.Commit      = {'c', "Commit"},
	.Push        = {'P', "Push"},
	.Fetch       = {'f', "Fetch"},
	.Pull        = {'F', "Pull"},
	.Branch      = {'b', "Branch"},
	.Diff        = {'d', "Diff"},
	.Log         = {'l', "Log"},
	.Stash       = {'z', "Stash"},
	.Merge       = {'m', "Merge"},
	.Rebase      = {'r', "Rebase"},
	.Cherry_Pick = {'A', "Cherry-pick"},
	.Revert      = {'R', "Revert"},
	.Reset       = {'X', "Reset"},
}

Git_Cmd :: enum u8 {
	Refresh,
	Next_Section,
	Previous_Section,
	Stage,
	Stage_All,
	Unstage,
	Unstage_All,
	Discard,
	Close,
	Help,
	Cherry_Open,
	Apply_Commit,
	Commit,
	Push_Pushremote,
	Push_Upstream,
	Fetch_Pushremote,
	Fetch_Upstream,
	Fetch_All,
	Pull_Upstream,
	Branches,
	Worktree_Create,
	Merge,
	Merge_Edit,
	Merge_No_Commit,
	Merge_Squash,
	Merge_Preview,
	Merge_Abort,
	Rebase_Pushremote,
	Rebase_Upstream,
	Rebase_Onto,
	Rebase_Interactive,
	Rebase_Continue,
	Rebase_Skip,
	Rebase_Abort,
	Rebase_Autosquash,
	Rebase_Edit_Commit,
	Rebase_Reword,
	Rebase_Remove_Commit,
	Diff_Dwim,
	Diff_Staged,
	Diff_Unstaged,
	Diff_Worktree,
	Diff_Commit,
	Diff_Stash,
	Diff_Range,
	Diff_Paths,
	Log_Current,
	Log_Head,
	Log_Related,
	Log_Other,
	Log_Branches,
	Log_All_Branches,
	Log_All,
	Stash_Both,
	Stash_Index,
	Stash_Worktree,
	Stash_Keep_Index,
	Stash_Apply,
	Stash_Pop,
	Stash_Drop,
	Stash_Show,
	Stash_List,
	Cherry_Pick,
	Cherry_Pick_Apply,
	Cherry_Pick_Skip,
	Revert,
	Revert_No_Commit,
	Revert_Skip,
	Revert_Abort,
	Reset_Mixed,
	Reset_Soft,
	Reset_Hard,
	Reset_Keep,
	Reset_Index,
	Reset_Worktree,
	Checkout_File,
}

Git_Cmd_Info :: struct {
	// Command name (same as the Rust editor); `user/git.odin` registers each one.
	name:        string,
	label:       string,
	description: string,
}

GIT_CMDS := [Git_Cmd]Git_Cmd_Info {
	.Refresh              = {"git.status.refresh", "refresh status", "Refreshes the git status buffer."},
	.Next_Section         = {"git.status.next-section", "next section", "Moves to the next git status section."},
	.Previous_Section     = {"git.status.previous-section", "previous section", "Moves to the previous git status section."},
	.Stage                = {"git.status.stage", "stage file / stage all", "Stages the file under the cursor (or the selection), or all if none is selected."},
	.Stage_All            = {"git.status.stage-all", "stage all", "Stages all unstaged changes."},
	.Unstage              = {"git.status.unstage", "unstage file", "Unstages the file under the cursor (or the selection)."},
	.Unstage_All          = {"git.status.unstage-all", "unstage all", "Unstages all staged changes."},
	.Discard              = {"git.status.discard-or-reset", "discard file(s)", "Discards the changes of the file under the cursor or the selection (press x twice); on a commit, resets to it."},
	.Close                = {"git.status.close", "close", "Closes the active git buffer."},
	.Help                 = {"git.status.help", "keys", "Lists the git status keys."},
	.Cherry_Open          = {"git.status.cherry-open", "cherry", "Shows commits not yet in upstream (git cherry -v)."},
	.Apply_Commit         = {"git.status.apply-commit", "apply commit at point", "Applies the commit under the cursor without committing."},
	.Commit               = {"git.status.commit", "open commit buffer", "Opens the commit message for the staged changes."},
	.Push_Pushremote      = {"git.status.push-pushremote", "push to pushremote", "Pushes to the push remote."},
	.Push_Upstream        = {"git.status.push-upstream", "push to upstream", "Pushes to the upstream remote."},
	.Fetch_Pushremote     = {"git.status.fetch-pushremote", "fetch pushremote", "Fetches from the push remote."},
	.Fetch_Upstream       = {"git.status.fetch-upstream", "fetch upstream", "Fetches from the upstream remote."},
	.Fetch_All            = {"git.status.fetch-all", "fetch all", "Fetches from all remotes."},
	.Pull_Upstream        = {"git.status.pull-upstream", "pull upstream", "Pulls from the upstream remote."},
	.Branches             = {"git.status.branches", "checkout branch", "Opens the branch picker; selecting a branch checks it out."},
	.Worktree_Create      = {"git.worktree.create", "create worktree", "Creates a git worktree for a branch and opens it as a Project Workspace."},
	.Merge                = {"git.status.merge", "merge / continue", "Merges a branch, or continues a merge in progress."},
	.Merge_Edit           = {"git.status.merge-edit", "merge edit", "Merges and edits the commit message."},
	.Merge_No_Commit      = {"git.status.merge-no-commit", "merge no-commit", "Merges without committing."},
	.Merge_Squash         = {"git.status.merge-squash", "merge squash", "Squash merges a branch, then opens the commit message."},
	.Merge_Preview        = {"git.status.merge-preview", "merge preview", "Shows what merging a branch would change."},
	.Merge_Abort          = {"git.status.merge-abort", "merge abort", "Aborts the merge in progress."},
	.Rebase_Pushremote    = {"git.status.rebase-pushremote", "rebase pushremote", "Rebases onto the push remote."},
	.Rebase_Upstream      = {"git.status.rebase-upstream", "rebase upstream", "Rebases onto upstream."},
	.Rebase_Onto          = {"git.status.rebase-onto", "rebase onto / edit todo", "Rebases onto a branch, or edits the todo of a rebase in progress."},
	.Rebase_Interactive   = {"git.status.rebase-interactive", "rebase interactive", "Starts an interactive rebase onto a branch."},
	.Rebase_Continue      = {"git.status.rebase-continue", "rebase continue", "Continues the current rebase."},
	.Rebase_Skip          = {"git.status.rebase-skip", "rebase skip", "Skips the current rebase commit."},
	.Rebase_Abort         = {"git.status.rebase-abort", "rebase abort", "Aborts the current rebase."},
	.Rebase_Autosquash    = {"git.status.rebase-autosquash", "rebase autosquash", "Interactive rebase onto upstream with fixup! and squash! commits folded in."},
	.Rebase_Edit_Commit   = {"git.status.rebase-edit-commit", "rebase edit commit", "Rebases to stop at the commit under the cursor for editing."},
	.Rebase_Reword        = {"git.status.rebase-reword", "rebase reword", "Rebases to reword the commit under the cursor."},
	.Rebase_Remove_Commit = {"git.status.rebase-remove-commit", "rebase drop commit", "Rebases to drop the commit under the cursor."},
	.Diff_Dwim            = {"git.status.diff-dwim", "diff dwim", "Shows the most relevant diff for the row under the cursor."},
	.Diff_Staged          = {"git.status.diff-staged", "diff staged", "Shows the staged diff."},
	.Diff_Unstaged        = {"git.status.diff-unstaged", "diff unstaged", "Shows the unstaged diff."},
	.Diff_Worktree        = {"git.diff", "diff worktree", "Shows the working tree diff against HEAD."},
	.Diff_Commit          = {"git.status.diff-commit", "diff commit", "Shows the commit under the cursor (or HEAD)."},
	.Diff_Stash           = {"git.status.diff-stash", "diff stash", "Shows the stash under the cursor."},
	.Diff_Range           = {"git.status.diff-range", "diff range", "Diffs the selected commits (or the commit under the cursor against HEAD)."},
	.Diff_Paths           = {"git.status.diff-paths", "diff paths", "Diffs the selected files against HEAD."},
	.Log_Current          = {"git.log", "open log buffer", "Opens the git log buffer."},
	.Log_Head             = {"git.status.log-head", "log head", "Shows HEAD history."},
	.Log_Related          = {"git.status.log-related", "log related", "Shows the history of the branch, its upstream and push remote."},
	.Log_Other            = {"git.status.log-other", "log other", "Shows the history of another branch."},
	.Log_Branches         = {"git.status.log-branches", "log branches", "Shows the history of all local branches."},
	.Log_All_Branches     = {"git.status.log-all-branches", "log all branches", "Shows the history of local and remote branches."},
	.Log_All              = {"git.status.log-all", "log all", "Shows the complete history."},
	.Stash_Both           = {"git.status.stash-both", "stash both", "Stashes index and worktree."},
	.Stash_Index          = {"git.status.stash-index", "stash index", "Stashes the index only."},
	.Stash_Worktree       = {"git.status.stash-worktree", "stash worktree", "Stashes the worktree, keeping the index."},
	.Stash_Keep_Index     = {"git.status.stash-keep-index", "stash keep index", "Stashes while keeping the index."},
	.Stash_Apply          = {"git.status.stash-apply", "stash apply", "Applies the stash under the cursor."},
	.Stash_Pop            = {"git.status.stash-pop", "stash pop", "Pops the stash under the cursor."},
	.Stash_Drop           = {"git.status.stash-drop", "stash drop", "Drops the stash under the cursor (press k twice)."},
	.Stash_Show           = {"git.status.stash-show", "stash show", "Shows the stash under the cursor."},
	.Stash_List           = {"git.stash-list", "open stash list", "Opens the git stash list buffer."},
	.Cherry_Pick          = {"git.status.cherry-pick", "cherry-pick / continue", "Cherry-picks the commit under the cursor (or a picked one), or continues a sequence in progress."},
	.Cherry_Pick_Apply    = {"git.status.cherry-pick-apply", "apply / abort", "Applies the commit under the cursor without committing, or aborts a sequence in progress."},
	.Cherry_Pick_Skip     = {"git.status.cherry-pick-skip", "cherry-pick skip", "Skips the current cherry-pick or revert commit."},
	.Revert               = {"git.status.revert", "revert / continue", "Reverts the commit under the cursor (or a picked one), or continues a sequence in progress."},
	.Revert_No_Commit     = {"git.status.revert-no-commit", "revert no-commit / abort", "Reverts without committing, or aborts a sequence in progress."},
	.Revert_Skip          = {"git.status.revert-skip", "revert skip", "Skips the current revert or cherry-pick commit."},
	.Revert_Abort         = {"git.status.revert-abort", "revert abort", "Aborts the current revert or cherry-pick."},
	.Reset_Mixed          = {"git.status.reset-mixed", "reset mixed", "Resets to the commit under the cursor (or a picked one), keeping changes unstaged."},
	.Reset_Soft           = {"git.status.reset-soft", "reset soft", "Resets to the commit, keeping changes staged."},
	.Reset_Hard           = {"git.status.reset-hard", "reset hard", "Resets to the commit, discarding changes (press h twice)."},
	.Reset_Keep           = {"git.status.reset-keep", "reset keep", "Resets to the commit, keeping local changes."},
	.Reset_Index          = {"git.status.reset-index", "reset index", "Resets the index to HEAD (unstages everything)."},
	.Reset_Worktree       = {"git.status.reset-worktree", "reset worktree", "Resets tracked files in the worktree to the index (press w twice)."},
	.Checkout_File        = {"git.status.checkout-file", "checkout file", "Restores the file under the cursor from HEAD (press f twice)."},
}

Git_Binding :: struct {
	prefix: Git_Prefix,
	key:    rune,
	cmd:    Git_Cmd,
}

// Same chords as the Rust editor (revert prefix on `R`, see above).
GIT_BINDINGS := [?]Git_Binding {
	{.Commit, 'c', .Commit},
	{.Push, 'p', .Push_Pushremote},
	{.Push, 'u', .Push_Upstream},
	{.Fetch, 'p', .Fetch_Pushremote},
	{.Fetch, 'u', .Fetch_Upstream},
	{.Fetch, 'a', .Fetch_All},
	{.Pull, 'u', .Pull_Upstream},
	{.Branch, 'b', .Branches},
	{.Branch, 'w', .Worktree_Create},
	{.Merge, 'm', .Merge},
	{.Merge, 'e', .Merge_Edit},
	{.Merge, 'n', .Merge_No_Commit},
	{.Merge, 's', .Merge_Squash},
	{.Merge, 'p', .Merge_Preview},
	{.Merge, 'a', .Merge_Abort},
	{.Rebase, 'p', .Rebase_Pushremote},
	{.Rebase, 'u', .Rebase_Upstream},
	{.Rebase, 'e', .Rebase_Onto},
	{.Rebase, 'i', .Rebase_Interactive},
	{.Rebase, 'r', .Rebase_Continue},
	{.Rebase, 's', .Rebase_Skip},
	{.Rebase, 'a', .Rebase_Abort},
	{.Rebase, 'f', .Rebase_Autosquash},
	{.Rebase, 'm', .Rebase_Edit_Commit},
	{.Rebase, 'w', .Rebase_Reword},
	{.Rebase, 'k', .Rebase_Remove_Commit},
	{.Diff, 'd', .Diff_Dwim},
	{.Diff, 's', .Diff_Staged},
	{.Diff, 'u', .Diff_Unstaged},
	{.Diff, 'w', .Diff_Worktree},
	{.Diff, 'c', .Diff_Commit},
	{.Diff, 't', .Diff_Stash},
	{.Diff, 'r', .Diff_Range},
	{.Diff, 'p', .Diff_Paths},
	{.Log, 'l', .Log_Current},
	{.Log, 'h', .Log_Head},
	{.Log, 'u', .Log_Related},
	{.Log, 'o', .Log_Other},
	{.Log, 'L', .Log_Branches},
	{.Log, 'b', .Log_All_Branches},
	{.Log, 'a', .Log_All},
	{.Stash, 'z', .Stash_Both},
	{.Stash, 'i', .Stash_Index},
	{.Stash, 'w', .Stash_Worktree},
	{.Stash, 'x', .Stash_Keep_Index},
	{.Stash, 'a', .Stash_Apply},
	{.Stash, 'p', .Stash_Pop},
	{.Stash, 'k', .Stash_Drop},
	{.Stash, 'v', .Stash_Show},
	{.Stash, 'l', .Stash_List},
	{.Cherry_Pick, 'A', .Cherry_Pick},
	{.Cherry_Pick, 'a', .Cherry_Pick_Apply},
	{.Cherry_Pick, 's', .Cherry_Pick_Skip},
	{.Revert, 'R', .Revert},
	{.Revert, 'v', .Revert_No_Commit},
	{.Revert, 's', .Revert_Skip},
	{.Revert, 'a', .Revert_Abort},
	{.Reset, 'm', .Reset_Mixed},
	{.Reset, 's', .Reset_Soft},
	{.Reset, 'h', .Reset_Hard},
	{.Reset, 'k', .Reset_Keep},
	{.Reset, 'i', .Reset_Index},
	{.Reset, 'w', .Reset_Worktree},
	{.Reset, 'f', .Checkout_File},
	{.None, 'g', .Refresh},
	{.None, 'n', .Next_Section},
	{.None, 'p', .Previous_Section},
	{.None, 'S', .Stage_All},
	{.None, 's', .Stage},
	{.None, 'u', .Unstage},
	{.None, 'U', .Unstage_All},
	{.None, 'Y', .Cherry_Open},
	{.None, 'a', .Apply_Commit},
	{.None, 'x', .Discard},
	{.None, 'q', .Close},
}

@(private)
git_find_binding :: proc(prefix: Git_Prefix, key: rune) -> (Git_Cmd, bool) {
	for binding in GIT_BINDINGS {
		if binding.prefix == prefix && binding.key == key {
			return binding.cmd, true
		}
	}
	return {}, false
}

@(private)
git_prefix_for_key :: proc(key: rune) -> (Git_Prefix, bool) {
	for info, prefix in GIT_PREFIXES {
		if prefix != .None && info.key == key {
			return prefix, true
		}
	}
	return .None, false
}

// The command for `key` after the pending prefix (falling back to the plain binding).
// Consumes the prefix.
@(private)
git_lookup_key :: proc(e: ^Editor, key: rune) -> (Git_Cmd, bool) {
	prefix := e.git.prefix
	if prefix != .None && e.vim.clock_ms > e.git.prefix_ms + GIT_PREFIX_TIMEOUT_MS {
		prefix = .None
	}
	git_clear_prefix(e)
	if prefix != .None {
		if cmd, found := git_find_binding(prefix, key); found {
			return cmd, true
		}
	}
	return git_find_binding(.None, key)
}

@(private)
git_set_prefix :: proc(e: ^Editor, prefix: Git_Prefix) {
	e.git.prefix = prefix
	e.git.prefix_ms = e.vim.clock_ms
	// The hint: every second key of this prefix, like a which-key popup.
	lines: [dynamic]string
	lines.allocator = context.temp_allocator
	line := strings.builder_make(context.temp_allocator)
	for binding in GIT_BINDINGS {
		if binding.prefix != prefix {
			continue
		}
		if strings.builder_len(line) > 48 {
			append(&lines, strings.clone(strings.to_string(line), context.temp_allocator))
			strings.builder_reset(&line)
		}
		if strings.builder_len(line) > 0 {
			strings.write_string(&line, " · ")
		}
		fmt.sbprintf(&line, "%c %s", binding.key, GIT_CMDS[binding.cmd].label)
	}
	if strings.builder_len(line) > 0 {
		append(&lines, strings.to_string(line))
	}
	notify(e, {key = GIT_PREFIX_NOTICE, severity = .Info, title = fmt.tprintf("git %s …", GIT_PREFIXES[prefix].label), body_lines = lines[:], active = true})
}

@(private)
git_clear_prefix :: proc(e: ^Editor) {
	e.git.prefix = .None
	notification_remove(e, GIT_PREFIX_NOTICE)
}

// Drops the toast with `key`, if shown.
@(private)
notification_remove :: proc(e: ^Editor, key: string) {
	center := &e.notifications
	for i := len(center.entries) - 1; i >= 0; i -= 1 {
		if center.entries[i].key == key {
			notification_free_entry(&center.entries[i], e.model.allocator)
			ordered_remove(&center.entries, i)
			center.revision += 1
		}
	}
}

// `Editor_Action` targets named like a git command run it (see user/git.odin).
@(private)
git_run_named :: proc(e: ^Editor, name: string) -> bool {
	for info, cmd in GIT_CMDS {
		if info.name == name {
			git_execute(e, cmd)
			return true
		}
	}
	return false
}

// What a command needs: the root, the status Buffer when focused, and the row under the cursor.
Git_Context :: struct {
	workspace: ^model.Workspace,
	root:      string,
	status:    ^model.Buffer,
	row:       Git_Row,
	line:      int,
}

@(private)
git_context :: proc(e: ^Editor) -> (ctx: Git_Context, ok: bool) {
	ctx.workspace = model.active_workspace(&e.model)
	if ctx.workspace == nil || ctx.workspace.is_default || len(ctx.workspace.root) == 0 {
		git_report(e, .Warning, "git: open a Project Workspace first")
		return ctx, false
	}
	ctx.root = ctx.workspace.root
	if focused := model.focused_buffer(&e.model); focused != nil && focused.kind == .Git_Status {
		ctx.status = focused
		git_ensure_rows(e, focused)
		ctx.row, ctx.line = git_cursor_row(e, focused)
	} else if existing := find_git_status_buffer(ctx.workspace); existing != nil &&
	   (e.git.stale || !e.git.has_snapshot || e.git.status_workspace != ctx.workspace.id) {
		fill_git_status(e, ctx.workspace, existing.id)
	}
	if !e.git.has_snapshot || e.git.status_workspace != ctx.workspace.id {
		// No status Buffer: read a snapshot so upstream and branch are known.
		allocator := git_arena_allocator(e)
		free_all(allocator)
		e.git.rows = {}
		e.git.sections = {}
		e.git.status_workspace = ctx.workspace.id
		e.git.status_buffer = model.NO_BUFFER
		snap, _, snap_ok := git_read_snapshot(ctx.root, allocator)
		e.git.snapshot = snap
		e.git.has_snapshot = snap_ok
	}
	return ctx, true
}

// A destructive command runs on its second press over the same rows of the same status text.
@(private)
git_confirmed :: proc(e: ^Editor, ctx: Git_Context, cmd: Git_Cmd, what: string) -> bool {
	gen := ctx.status.text.edit_gen if ctx.status != nil else 0
	if e.git.confirm_cmd == cmd && e.git.confirm_line == ctx.line + 1 && e.git.confirm_gen == gen {
		e.git.confirm_line = 0
		return true
	}
	e.git.confirm_cmd = cmd
	e.git.confirm_line = ctx.line + 1
	e.git.confirm_gen = gen
	key := rune(0)
	for binding in GIT_BINDINGS {
		if binding.cmd == cmd {
			key = binding.key
		}
	}
	git_report(e, .Warning, fmt.tprintf("git: %s? press %c again", what, key))
	return false
}

// After a repository change: status redraws, File Buffers re-read HEAD for the fringe.
@(private)
git_changed :: proc(e: ^Editor, ctx: Git_Context) {
	for &b in ctx.workspace.buffers {
		if b.kind == .File {
			b.git_head_known = false
			b.fringe_gen = max(u64)
		}
	}
	if ctx.status != nil {
		fill_git_status(e, ctx.workspace, ctx.status.id)
	} else {
		refresh_open_git_status(e)
	}
}

@(private)
git_leave_visual :: proc(e: ^Editor, ctx: Git_Context, visual: bool) {
	if visual && ctx.status != nil {
		exit_visual(e, &ctx.status.text)
	}
}

@(private)
git_commit_at_point :: proc(ctx: Git_Context) -> (string, bool) {
	if ctx.row.action == .Show_Commit {
		return ctx.row.detail, true
	}
	return "", false
}

@(private)
git_stash_at_point :: proc(e: ^Editor, ctx: Git_Context) -> (string, bool) {
	if ctx.row.action == .Show_Stash {
		return ctx.row.detail, true
	}
	git_report(e, .Warning, "git: no stash selected")
	return "", false
}

@(private)
git_sequence_in_progress :: proc(ctx: Git_Context, snap: ^Git_Snapshot) -> (kind: string, ok: bool) {
	if len(snap.git_dir) == 0 {
		return "", false
	}
	if os.is_file(filepath.join({snap.git_dir, "CHERRY_PICK_HEAD"}, context.temp_allocator) or_else "") {
		return "cherry-pick", true
	}
	if os.is_file(filepath.join({snap.git_dir, "REVERT_HEAD"}, context.temp_allocator) or_else "") {
		return "revert", true
	}
	return "", false
}

@(private)
git_marker :: proc(snap: ^Git_Snapshot, name: string) -> bool {
	if len(snap.git_dir) == 0 {
		return false
	}
	path := filepath.join({snap.git_dir, name}, context.temp_allocator) or_else ""
	return os.exists(path)
}

@(private)
git_rebase_in_progress :: proc(snap: ^Git_Snapshot) -> bool {
	return git_marker(snap, "rebase-merge") || git_marker(snap, "rebase-apply")
}

// `origin/main` → ("origin", "main").
@(private)
git_split_ref :: proc(ref: string) -> (remote, branch: string, ok: bool) {
	slash := strings.index_byte(ref, '/')
	if slash <= 0 || slash == len(ref) - 1 {
		return "", "", false
	}
	return ref[:slash], ref[slash + 1:], true
}

// The remote `P p` / `f p` use: branch.<b>.pushRemote, remote.pushDefault, branch.<b>.remote,
// then the remote part of the push or upstream ref (Rust `git_push_remote_name`).
@(private)
git_push_remote_name :: proc(ctx: Git_Context, snap: ^Git_Snapshot) -> (string, bool) {
	branch := snap.status.branch
	if len(branch) > 0 {
		keys := [?]string {
			fmt.tprintf("branch.%s.pushRemote", branch),
			"remote.pushDefault",
			fmt.tprintf("branch.%s.remote", branch),
		}
		for key in keys {
			if value, ok := git.command(ctx.root, {"config", "--get", key}, context.temp_allocator); ok {
				v := strings.trim_space(value)
				if len(v) > 0 && v != "." {
					return v, true
				}
			}
		}
	}
	for ref in ([]string{snap.push_remote, snap.upstream}) {
		if remote, _, ok := git_split_ref(ref); ok {
			return remote, true
		}
	}
	return "", false
}

// Runs one git status command. Errors are reported as toasts (and logged).
git_execute :: proc(e: ^Editor, cmd: Git_Cmd) {
	ctx, ok := git_context(e)
	if !ok {
		return
	}
	snap := &e.git.snapshot
	if cmd != .Discard && cmd != .Reset_Hard && cmd != .Reset_Worktree && cmd != .Checkout_File && cmd != .Stash_Drop {
		e.git.confirm_line = 0
	}
	switch cmd {
	case .Refresh:
		git_changed(e, ctx)
	case .Next_Section, .Previous_Section:
		if ctx.status != nil {
			git_move_section(e, ctx.status, cmd == .Next_Section)
		}
	case .Close:
		if focused := model.focused_buffer(&e.model); focused != nil {
			close_buffer_id(e, focused.id)
		}
	case .Help:
		git_open_help(e)
	case .Stage:
		if ctx.status == nil {
			git_stage_all(e, ctx, snap)
			return
		}
		paths, visual := git_selected_paths(e, ctx.status, .Stage_File)
		switch {
		case len(paths) > 0:
			args := make([dynamic]string, context.temp_allocator)
			append(&args, "add", "--")
			append(&args, ..paths[:])
			git_run(e, ctx.root, args[:])
			git_leave_visual(e, ctx, visual)
			git_changed(e, ctx)
		case visual:
			git_report(e, .Warning, "git: no stageable files selected")
		case ctx.row.kind == .Header && ctx.row.section == .Untracked:
			args := make([dynamic]string, context.temp_allocator)
			append(&args, "add", "--")
			append(&args, ..snap.status.untracked[:])
			git_run(e, ctx.root, args[:])
			git_changed(e, ctx)
		case ctx.row.kind == .Header && ctx.row.section == .Unstaged:
			git_run(e, ctx.root, {"add", "--update"})
			git_changed(e, ctx)
		case:
			git_stage_all(e, ctx, snap)
		}
	case .Stage_All:
		git_stage_all(e, ctx, snap)
	case .Unstage:
		if ctx.status == nil {
			return
		}
		paths, visual := git_selected_paths(e, ctx.status, .Unstage_File)
		switch {
		case len(paths) > 0:
			args := make([dynamic]string, context.temp_allocator)
			if snap.has_head {
				append(&args, "reset", "-q", "--")
			} else {
				append(&args, "rm", "--cached", "-q", "--")
			}
			append(&args, ..paths[:])
			git_run(e, ctx.root, args[:])
			git_leave_visual(e, ctx, visual)
			git_changed(e, ctx)
		case visual:
			git_report(e, .Warning, "git: no staged files selected")
		case ctx.row.kind == .Header && ctx.row.section == .Staged:
			git_unstage_all(e, ctx, snap)
		}
	case .Unstage_All:
		git_unstage_all(e, ctx, snap)
	case .Discard:
		git_discard(e, ctx)
	case .Cherry_Open:
		if len(snap.upstream) == 0 {
			git_report(e, .Warning, "git: no upstream configured for cherry")
			return
		}
		git_open_view(e, GIT_LOG_NAME, {"cherry", "-v", snap.upstream}, "No cherry commits.")
	case .Apply_Commit:
		git_commit_action_at_point(e, ctx, .Cherry_Pick_No_Commit)
	case .Commit:
		if len(snap.status.staged) == 0 && !git_marker(snap, "MERGE_HEAD") {
			git_report(e, .Warning, "git: no staged changes to commit")
			return
		}
		git_commit_start(e, ctx.workspace)
	case .Push_Pushremote:
		if len(snap.status.branch) == 0 {
			git_report(e, .Warning, "git: push requires a current branch")
			return
		}
		if remote, found := git_push_remote_name(ctx, snap); found {
			git_start_op(e, ctx.root, {"push", "--progress", "--set-upstream", remote, snap.status.branch})
		} else {
			git_open_ref_picker(e, ctx.root, .Push_Remote)
		}
	case .Push_Upstream:
		remote, branch, found := git_split_ref(snap.upstream)
		if !found {
			git_report(e, .Warning, "git: no upstream configured for push")
			return
		}
		git_start_op(e, ctx.root, {"push", "--progress", remote, fmt.tprintf("HEAD:%s", branch)})
	case .Fetch_Pushremote:
		if remote, found := git_push_remote_name(ctx, snap); found {
			git_start_op(e, ctx.root, {"fetch", "--progress", remote})
		} else {
			git_open_ref_picker(e, ctx.root, .Fetch_Remote)
		}
	case .Fetch_Upstream:
		remote, _, found := git_split_ref(snap.upstream)
		if !found {
			git_report(e, .Warning, "git: no upstream configured for fetch")
			return
		}
		git_start_op(e, ctx.root, {"fetch", "--progress", remote})
	case .Fetch_All:
		git_start_op(e, ctx.root, {"fetch", "--all", "--progress"})
	case .Pull_Upstream:
		remote, branch, found := git_split_ref(snap.upstream)
		if !found {
			git_report(e, .Warning, "git: no upstream configured for pull")
			return
		}
		git_start_op(e, ctx.root, {"pull", "--progress", remote, branch})
	case .Branches:
		git_open_ref_picker(e, ctx.root, .Checkout)
	case .Worktree_Create:
		git_open_ref_picker(e, ctx.root, .Worktree)
	case .Merge:
		if git_marker(snap, "MERGE_HEAD") {
			git_start_op(e, ctx.root, {"merge", "--continue"}, editor = true)
		} else {
			git_open_ref_picker(e, ctx.root, .Merge)
		}
	case .Merge_Edit:
		git_open_ref_picker(e, ctx.root, .Merge_Edit)
	case .Merge_No_Commit:
		git_open_ref_picker(e, ctx.root, .Merge_No_Commit)
	case .Merge_Squash:
		git_open_ref_picker(e, ctx.root, .Merge_Squash)
	case .Merge_Preview:
		git_open_ref_picker(e, ctx.root, .Merge_Preview)
	case .Merge_Abort:
		if !git_marker(snap, "MERGE_HEAD") {
			git_report(e, .Warning, "git: no merge in progress")
			return
		}
		git_start_op(e, ctx.root, {"merge", "--abort"})
	case .Rebase_Pushremote, .Rebase_Upstream:
		if git_rebase_in_progress(snap) {
			git_report(e, .Warning, "git: rebase already in progress")
			return
		}
		target := snap.push_remote if cmd == .Rebase_Pushremote else snap.upstream
		if len(target) == 0 {
			git_report(e, .Warning, "git: no push-remote configured for rebase" if cmd == .Rebase_Pushremote else "git: no upstream configured for rebase")
			return
		}
		git_start_op(e, ctx.root, {"rebase", target}, editor = true)
	case .Rebase_Onto:
		if git_rebase_in_progress(snap) {
			git_start_op(e, ctx.root, {"rebase", "--edit-todo"}, editor = true)
		} else {
			git_open_ref_picker(e, ctx.root, .Rebase)
		}
	case .Rebase_Interactive:
		if git_rebase_in_progress(snap) {
			git_report(e, .Warning, "git: rebase already in progress")
			return
		}
		git_open_ref_picker(e, ctx.root, .Rebase_Interactive)
	case .Rebase_Continue, .Rebase_Skip, .Rebase_Abort:
		if !git_rebase_in_progress(snap) {
			git_report(e, .Warning, "git: no rebase in progress")
			return
		}
		flag := "--continue" if cmd == .Rebase_Continue else ("--skip" if cmd == .Rebase_Skip else "--abort")
		git_start_op(e, ctx.root, {"rebase", flag}, editor = cmd == .Rebase_Continue)
	case .Rebase_Autosquash:
		if git_rebase_in_progress(snap) {
			git_report(e, .Warning, "git: rebase already in progress")
			return
		}
		if len(snap.upstream) == 0 {
			git_report(e, .Warning, "git: no upstream configured for autosquash")
			return
		}
		git_start_op(e, ctx.root, {"rebase", "-i", "--autosquash", snap.upstream}, editor = true)
	case .Rebase_Edit_Commit, .Rebase_Reword, .Rebase_Remove_Commit:
		commit, found := git_commit_at_point(ctx)
		if !found {
			git_report(e, .Warning, "git: put the cursor on a commit")
			return
		}
		if git_rebase_in_progress(snap) {
			git_report(e, .Warning, "git: rebase already in progress")
			return
		}
		verb := "edit" if cmd == .Rebase_Edit_Commit else ("reword" if cmd == .Rebase_Reword else "drop")
		git_rebase_rewrite(e, ctx.root, commit, verb)
	case .Diff_Dwim:
		git_diff_dwim(e, ctx)
	case .Diff_Staged:
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color", "--cached"}, "No staged changes.")
	case .Diff_Unstaged:
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color"}, "No unstaged changes.")
	case .Diff_Worktree:
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color", "HEAD"}, "No working tree changes.")
	case .Diff_Commit:
		commit, found := git_commit_at_point(ctx)
		if !found {
			commit = snap.head.hash if snap.has_head else "HEAD"
		}
		git_open_view(e, GIT_DIFF_NAME, {"show", "--no-color", commit}, "No commit diff.")
	case .Diff_Stash:
		if stash, found := git_stash_at_point(e, ctx); found {
			git_open_view(e, GIT_DIFF_NAME, {"stash", "show", "--no-color", "-p", stash}, "No stash diff.")
		}
	case .Diff_Range:
		git_diff_range(e, ctx)
	case .Diff_Paths:
		git_diff_paths(e, ctx)
	case .Log_Current:
		git_open_log(e, {})
	case .Log_Head:
		git_open_log(e, {"HEAD"})
	case .Log_Related:
		refs := make([dynamic]string, context.temp_allocator)
		append(&refs, snap.status.branch if len(snap.status.branch) > 0 else "HEAD")
		for ref in ([]string{snap.upstream, snap.push_remote}) {
			if len(ref) > 0 && !slice_contains(refs[:], ref) {
				append(&refs, ref)
			}
		}
		git_open_log(e, refs[:])
	case .Log_Other:
		git_open_ref_picker(e, ctx.root, .Log)
	case .Log_Branches:
		git_open_log(e, {"--branches"})
	case .Log_All_Branches:
		git_open_log(e, {"--branches", "--remotes"})
	case .Log_All:
		git_open_log(e, {"--all"})
	case .Stash_Both:
		git_stash_run(e, ctx, {"stash", "push"})
	case .Stash_Index:
		git_stash_run(e, ctx, {"stash", "push", "--staged"})
	case .Stash_Worktree, .Stash_Keep_Index:
		git_stash_run(e, ctx, {"stash", "push", "--keep-index"})
	case .Stash_Apply, .Stash_Pop, .Stash_Drop:
		stash, found := git_stash_at_point(e, ctx)
		if !found {
			return
		}
		if cmd == .Stash_Drop && !git_confirmed(e, ctx, cmd, fmt.tprintf("drop %s", stash)) {
			return
		}
		verb := "apply" if cmd == .Stash_Apply else ("pop" if cmd == .Stash_Pop else "drop")
		git_stash_run(e, ctx, {"stash", verb, stash})
	case .Stash_Show:
		if stash, found := git_stash_at_point(e, ctx); found {
			git_open_view(e, GIT_DIFF_NAME, {"stash", "show", "--no-color", "-p", stash}, "No stash diff.")
		}
	case .Stash_List:
		git_open_view(e, GIT_STASH_NAME, {"stash", "list"}, "No stashes.")
	case .Cherry_Pick:
		if kind, busy := git_sequence_in_progress(ctx, snap); busy {
			git_start_op(e, ctx.root, {kind, "--continue"}, editor = true)
		} else {
			git_commit_action_at_point(e, ctx, .Cherry_Pick)
		}
	case .Cherry_Pick_Apply:
		if kind, busy := git_sequence_in_progress(ctx, snap); busy {
			git_start_op(e, ctx.root, {kind, "--abort"})
		} else {
			git_commit_action_at_point(e, ctx, .Cherry_Pick_No_Commit)
		}
	case .Cherry_Pick_Skip, .Revert_Skip, .Revert_Abort:
		kind, busy := git_sequence_in_progress(ctx, snap)
		if !busy {
			git_report(e, .Warning, "git: no cherry-pick or revert in progress")
			return
		}
		git_start_op(e, ctx.root, {kind, "--abort" if cmd == .Revert_Abort else "--skip"})
	case .Revert:
		if kind, busy := git_sequence_in_progress(ctx, snap); busy {
			git_start_op(e, ctx.root, {kind, "--continue"}, editor = true)
		} else {
			git_commit_action_at_point(e, ctx, .Revert)
		}
	case .Revert_No_Commit:
		if kind, busy := git_sequence_in_progress(ctx, snap); busy {
			git_start_op(e, ctx.root, {kind, "--abort"})
		} else {
			git_commit_action_at_point(e, ctx, .Revert_No_Commit)
		}
	case .Reset_Mixed:
		git_commit_action_at_point(e, ctx, .Reset_Mixed)
	case .Reset_Soft:
		git_commit_action_at_point(e, ctx, .Reset_Soft)
	case .Reset_Keep:
		git_commit_action_at_point(e, ctx, .Reset_Keep)
	case .Reset_Hard:
		if commit, found := git_commit_at_point(ctx); found {
			if git_confirmed(e, ctx, cmd, fmt.tprintf("reset --hard to %s, discarding changes", commit)) {
				git_reset(e, ctx, commit, "--hard")
			}
		} else {
			git_open_ref_picker(e, ctx.root, .Reset_Hard)
		}
	case .Reset_Index:
		git_unstage_all(e, ctx, snap)
	case .Reset_Worktree:
		if git_confirmed(e, ctx, cmd, "discard every unstaged change to tracked files") {
			git_run(e, ctx.root, {"checkout", "--", "."})
			git_reload_all_files(e, ctx)
			git_changed(e, ctx)
		}
	case .Checkout_File:
		if ctx.row.action != .Stage_File && ctx.row.action != .Unstage_File || ctx.row.code == '?' {
			git_report(e, .Warning, "git: put the cursor on a tracked file")
			return
		}
		if git_confirmed(e, ctx, cmd, fmt.tprintf("restore %s from HEAD", ctx.row.detail)) {
			git_run(e, ctx.root, {"checkout", "HEAD", "--", ctx.row.detail})
			reload_open_file(e, ctx.workspace, ctx.root, ctx.row.detail)
			git_changed(e, ctx)
		}
	}
}

@(private)
slice_contains :: proc(list: []string, value: string) -> bool {
	for item in list {
		if item == value {
			return true
		}
	}
	return false
}

@(private)
git_stage_all :: proc(e: ^Editor, ctx: Git_Context, snap: ^Git_Snapshot) {
	if len(snap.status.unstaged) == 0 && len(snap.status.untracked) == 0 {
		git_report(e, .Warning, "git: no unstaged changes to stage")
		return
	}
	git_run(e, ctx.root, {"add", "-A"})
	git_changed(e, ctx)
}

@(private)
git_unstage_all :: proc(e: ^Editor, ctx: Git_Context, snap: ^Git_Snapshot) {
	if len(snap.status.staged) == 0 {
		git_report(e, .Warning, "git: no staged changes to unstage")
		return
	}
	if snap.has_head {
		git_run(e, ctx.root, {"reset", "-q"})
	} else {
		git_run(e, ctx.root, {"rm", "--cached", "-r", "-q", "."})
	}
	git_changed(e, ctx)
}

@(private)
git_stash_run :: proc(e: ^Editor, ctx: Git_Context, args: []string) {
	if git_run(e, ctx.root, args) {
		git_reload_all_files(e, ctx)
	}
	git_changed(e, ctx)
}

@(private)
git_reset :: proc(e: ^Editor, ctx: Git_Context, commit, mode: string) {
	if git_run(e, ctx.root, {"reset", mode, commit}) {
		git_reload_all_files(e, ctx)
	}
	git_changed(e, ctx)
}

// Open File Buffers without unsaved edits re-read the disk (after stash, reset, checkout).
@(private)
git_reload_all_files :: proc(e: ^Editor, ctx: Git_Context) {
	for &b in ctx.workspace.buffers {
		if b.kind != .File || model.buffer_dirty(&b) {
			continue
		}
		if data, err := os.read_entire_file(b.path, context.temp_allocator); err == nil {
			if buffer.contents(&b.text, context.temp_allocator) != string(data) {
				buffer.load(&b.text, string(data))
				b.saved_gen = b.text.edit_gen
			}
		}
	}
}

// `x`: discard the selected files' changes (second press), or reset to the commit at point.
@(private)
git_discard :: proc(e: ^Editor, ctx: Git_Context) {
	if ctx.status == nil {
		return
	}
	rows, visual := git_selected_rows(e, ctx.status)
	targets := make([dynamic]Git_Row, context.temp_allocator)
	outer: for row in rows {
		if row.action != .Stage_File && row.action != .Unstage_File {
			continue
		}
		for t in targets {
			if t.detail == row.detail {
				continue outer
			}
		}
		append(&targets, row)
	}
	if len(targets) == 0 {
		if visual {
			git_report(e, .Warning, "git: no discardable files selected")
			return
		}
		if commit, found := git_commit_at_point(ctx); found {
			git_reset(e, ctx, commit, "--mixed")
		}
		return
	}
	what := fmt.tprintf("discard changes to %s", targets[0].detail) if len(targets) == 1 else fmt.tprintf("discard changes to %d files", len(targets))
	if !git_confirmed(e, ctx, .Discard, what) {
		return
	}
	for t in targets {
		switch {
		case t.code == '?':
			path := filepath.join({ctx.root, t.detail}, context.temp_allocator) or_else ""
			if os.remove_all(path) != nil {
				git_report(e, .Error, fmt.tprintf("git: cannot delete %s", t.detail))
			}
		case t.action == .Unstage_File && t.code == 'A':
			// A new file only in the index: drop it from index and disk.
			git_run(e, ctx.root, {"rm", "-f", "-q", "--", t.detail})
		case t.action == .Unstage_File:
			git_run(e, ctx.root, {"checkout", "HEAD", "--", t.detail})
		case:
			git_run(e, ctx.root, {"checkout", "--", t.detail})
		}
		reload_open_file(e, ctx.workspace, ctx.root, t.detail)
	}
	git_leave_visual(e, ctx, visual)
	git_changed(e, ctx)
}

// Tab / `d d`: the diff that fits the row under the cursor (Rust `diff_git_dwim`).
@(private)
git_diff_dwim :: proc(e: ^Editor, ctx: Git_Context) {
	row := ctx.row
	switch {
	case row.action == .Show_Commit:
		git_open_view(e, GIT_DIFF_NAME, {"show", "--no-color", row.detail}, "No commit diff.")
	case row.action == .Show_Stash:
		git_open_view(e, GIT_DIFF_NAME, {"stash", "show", "--no-color", "-p", row.detail}, "No stash diff.")
	case row.action == .Unstage_File:
		git_show_diff(e, ctx.workspace, row.detail, true)
	case row.action == .Stage_File && row.code == '?':
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color", "--no-index", "--", "/dev/null", row.detail}, "No untracked diff.", {0, 1})
	case row.action == .Stage_File:
		git_show_diff(e, ctx.workspace, row.detail, false)
	case row.kind == .Header && row.section == .Staged:
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color", "--cached"}, "No staged changes.")
	case row.kind == .Header && (row.section == .Unstaged || row.section == .Untracked):
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color"}, "No unstaged changes.")
	case:
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color", "HEAD"}, "No working tree changes.")
	}
}

// `d r`: the selected commits' combined change, or the commit at point against HEAD.
@(private)
git_diff_range :: proc(e: ^Editor, ctx: Git_Context) {
	if ctx.status == nil {
		return
	}
	rows, visual := git_selected_rows(e, ctx.status)
	newest, oldest := "", ""
	for row in rows {
		if row.action == .Show_Commit {
			if len(newest) == 0 {
				newest = row.detail
			}
			oldest = row.detail
		}
	}
	if len(newest) == 0 {
		git_report(e, .Warning, "git: put the cursor on a commit")
		return
	}
	git_leave_visual(e, ctx, visual)
	if visual && oldest != newest {
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color", fmt.tprintf("%s~1", oldest), newest}, "No changes in range.")
	} else {
		git_open_view(e, GIT_DIFF_NAME, {"diff", "--no-color", newest, "HEAD"}, "No changes since the commit.")
	}
}

// `d p`: the selected files (or the file at point) against HEAD.
@(private)
git_diff_paths :: proc(e: ^Editor, ctx: Git_Context) {
	if ctx.status == nil {
		return
	}
	rows, visual := git_selected_rows(e, ctx.status)
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "diff", "--no-color", "HEAD", "--")
	for row in rows {
		if (row.action == .Stage_File || row.action == .Unstage_File) && !slice_contains(args[4:], row.detail) {
			append(&args, row.detail)
		}
	}
	if len(args) == 4 {
		git_report(e, .Warning, "git: no files selected")
		return
	}
	git_leave_visual(e, ctx, visual)
	git_open_view(e, GIT_DIFF_NAME, args[:], "No changes.")
}

// Commit-row actions fall back to a commit picker when the cursor is not on a commit.
@(private)
git_commit_action_at_point :: proc(e: ^Editor, ctx: Git_Context, action: Git_Ref_Action) {
	if commit, found := git_commit_at_point(ctx); found {
		git_ref_apply(e, ctx.root, action, commit)
	} else {
		git_open_ref_picker(e, ctx.root, action)
	}
}

// `r m` / `r w` / `r k`: an interactive rebase from the commit's parent whose todo has the
// commit's `pick` turned into `verb`, written by sed as the sequence editor (no todo to edit).
@(private)
git_rebase_rewrite :: proc(e: ^Editor, root, commit, verb: string) {
	short := commit[:min(7, len(commit))]
	sed := fmt.tprintf("sed -i -e 's/^pick %s/%s %s/'", short, verb, short)
	base := fmt.tprintf("%s~1", commit)
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "rebase", "-i")
	if _, has_parent := git.command(root, {"rev-parse", "--verify", "-q", base}, context.temp_allocator); has_parent {
		append(&args, base)
	} else {
		append(&args, "--root")
	}
	git_start_op(e, root, args[:], editor = verb == "reword", sequence_editor = sed)
}

// `?`: every git status key, generated from the tables, in the Popup.
@(private)
git_open_help :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	text := strings.builder_make(context.temp_allocator)
	strings.write_string(&text, "Git status keys\n\n")
	strings.write_string(&text, "  Tab     fold section / diff of the row\n")
	strings.write_string(&text, "  Enter   open file, show commit or stash\n")
	strings.write_string(&text, "  V       select rows (s, u, x act on the selection)\n")
	strings.write_string(&text, "  ?       this list\n")
	for binding in GIT_BINDINGS {
		if binding.prefix == .None {
			fmt.sbprintf(&text, "  %c       %s\n", binding.key, GIT_CMDS[binding.cmd].label)
		}
	}
	for info, prefix in GIT_PREFIXES {
		if prefix == .None {
			continue
		}
		fmt.sbprintf(&text, "\n%s (%c)\n", info.label, info.key)
		for binding in GIT_BINDINGS {
			if binding.prefix == prefix {
				fmt.sbprintf(&text, "  %c %c     %s\n", info.key, binding.key, GIT_CMDS[binding.cmd].label)
			}
		}
	}
	strings.write_string(&text, "\nGit views (diff, log, stash): g refresh · q close · Enter show the commit or stash · s/u stage/unstage the hunk (single-file diff)\n")
	strings.write_string(&text, "Commit message: :w or ctrl+c ctrl+c commits · ctrl+c ctrl+k cancels\n")
	id := model.NO_BUFFER
	for &b in workspace.buffers {
		if b.kind == .Help && b.name == GIT_HELP_NAME {
			id = b.id
		}
	}
	if id == model.NO_BUFFER {
		id = model.create_buffer(&e.model, workspace, GIT_HELP_NAME, .Help)
	}
	b := model.find_buffer(workspace, id)
	buffer.load(&b.text, strings.to_string(text))
	buffer.set_cursor(&b.text, 0)
	model.open_popup(&e.model, workspace, "git keys", id, .Help)
}
