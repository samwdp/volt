package user

import "user:sdk"

// The `multicursor` Builtin Plugin: linked cursors on exact matches of the word under the cursor.
// `g n` / `g N` start Multicursor Mode; while it is active, bare `n` / `p` add the next / previous
// match instead of search-repeat / paste, and Escape in Normal mode clears it.

@(private)
multicursor_specs := [?]Command_Spec {
	{"multicursor.add-next-match", "Add a cursor at the next match", "multicursor_add_next"},
	{"multicursor.add-previous-match", "Add a cursor at the previous match", "multicursor_add_previous"},
	{"multicursor.select-all-matches", "Add cursors at every remaining match", "multicursor_select_all"},
	{"multicursor.clear", "Leave Multicursor Mode", "multicursor_clear"},
}

@(private)
multicursor_key_bindings := [?]sdk.Key_Binding {
	{chord = "g n", command = "multicursor.add-next-match", scope = .Workspace, vim_mode = .Normal},
	{chord = "g n", command = "multicursor.add-next-match", scope = .Workspace, vim_mode = .Visual},
	{chord = "g N", command = "multicursor.select-all-matches", scope = .Workspace, vim_mode = .Normal},
	{chord = "g N", command = "multicursor.select-all-matches", scope = .Workspace, vim_mode = .Visual},
	{chord = "n", command = "multicursor.add-next-match", scope = .Multicursor, vim_mode = .Normal},
	{chord = "n", command = "multicursor.add-next-match", scope = .Multicursor, vim_mode = .Visual},
	{chord = "p", command = "multicursor.add-previous-match", scope = .Multicursor, vim_mode = .Normal},
	{chord = "p", command = "multicursor.add-previous-match", scope = .Multicursor, vim_mode = .Visual},
	{chord = "escape", command = "multicursor.clear", scope = .Multicursor, vim_mode = .Normal},
}

@(private)
multicursor_actions: [len(multicursor_specs)]sdk.Action

@(private)
multicursor_commands: [len(multicursor_specs)]sdk.Command

@(private)
build_multicursor_package :: proc "contextless" () -> sdk.Package {
	fill_commands(multicursor_specs[:], multicursor_commands[:], multicursor_actions[:])
	return sdk.make_package(
		"multicursor",
		"Builtin: Multicursor Mode on exact matches",
		true,
		multicursor_commands[:],
		multicursor_key_bindings[:],
	)
}
