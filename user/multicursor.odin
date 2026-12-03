package user

import "sdk"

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
	kb("multicursor.add-next-match", .Workspace, .Normal, kc('g'), kc('n')),
	kb("multicursor.add-next-match", .Workspace, .Visual, kc('g'), kc('n')),
	kb("multicursor.select-all-matches", .Workspace, .Normal, kc('g'), kc('n', MOD_SHIFT)),
	kb("multicursor.select-all-matches", .Workspace, .Visual, kc('g'), kc('n', MOD_SHIFT)),
	kb("multicursor.add-next-match", .Multicursor, .Normal, kc('n')),
	kb("multicursor.add-next-match", .Multicursor, .Visual, kc('n')),
	kb("multicursor.add-previous-match", .Multicursor, .Normal, kc('p')),
	kb("multicursor.add-previous-match", .Multicursor, .Visual, kc('p')),
	kb("multicursor.clear", .Multicursor, .Normal, kc(ESCAPE)),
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
