package user

import "sdk"

// The `oil` Builtin Plugin: directory listings as Buffers. Rows are entries (directories end in
// `/`). Edit in Insert then Escape to create/rename; `dd` deletes; `yy`/`p` copies across dirs.

@(private)
oil_specs := [?]Command_Spec {
	{"oil.open-directory", "List the Workspace root (or the working directory)", "oil_open_directory"},
	{"oil.open-entry", "Open the directory or file on the cursor row", "oil_open_entry"},
	{"oil.open-parent", "List the parent directory", "oil_open_parent"},
	{"oil.open-workspace", "Open the directory on the cursor row as a Project Workspace", "oil_open_workspace"},
	{"oil.git-worktree", "Create a git worktree from this oil listing (pick a branch, type the dirname)", "oil_git_worktree"},
	{"oil.preview-entry", "Show the entry in the next Pane, keeping focus on the listing", "oil_preview"},
	{"oil.open-vertical-split", "Open the entry in a vertical split", "oil_open_vertical_split"},
	{"oil.open-horizontal-split", "Open the entry in a horizontal split", "oil_open_horizontal_split"},
	{"oil.toggle-hidden", "Show or hide dot entries in this listing", "oil_toggle_hidden"},
	{"oil.cycle-sort", "Sort by name, name descending, or most recent first", "oil_cycle_sort"},
	{"oil.toggle-trash", "Send deletes to the Recycle Bin, or delete permanently", "oil_toggle_trash"},
	{"oil.open-external", "Open the entry with the program Windows associates with it", "oil_open_external"},
	{"oil.refresh", "Re-read the listing from disk", "oil_refresh"},
	{"oil.show-help", "Show the oil keys", "oil_show_help"},
}

@(private)
oil_key_bindings := [?]sdk.Key_Binding {
	kb("oil.open-entry", .Oil, .Normal, kc(ENTER)),
	// `-` lives in vim.odin as oil.open-directory (contextual: parent while listing).
	kb("oil.open-workspace", .Oil, .Normal, kc('g'), kc('w')),
	kb("oil.git-worktree", .Oil, .Normal, kc('g'), kc('w'), kc('n')),
	kb("oil.preview-entry", .Oil, .Normal, kc('g'), kc('p')),
	kb("oil.open-vertical-split", .Oil, .Normal, kc('\\', MOD_CTRL)),
	kb("oil.open-horizontal-split", .Oil, .Normal, kc('|', MOD_CTRL)),
	kb("oil.toggle-hidden", .Oil, .Normal, kc('g'), kc('.')),
	kb("oil.cycle-sort", .Oil, .Normal, kc('g'), kc('s')),
	kb("oil.toggle-trash", .Oil, .Normal, kc('g'), kc('\\')),
	kb("oil.open-external", .Oil, .Normal, kc('g'), kc('o')),
	kb("oil.refresh", .Oil, .Normal, kc('g'), kc('r', MOD_SHIFT)),
	kb("oil.show-help", .Oil, .Normal, kc('g'), kc('?')),
}

@(private)
oil_actions: [len(oil_specs)]sdk.Action

@(private)
oil_commands: [len(oil_specs)]sdk.Command

@(private)
build_oil_package :: proc "contextless" () -> sdk.Package {
	fill_commands(oil_specs[:], oil_commands[:], oil_actions[:])
	return sdk.make_package("oil", "Builtin: directory listings", true, oil_commands[:], oil_key_bindings[:])
}
