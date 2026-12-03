package user

import "sdk"

// The `issues` Builtin Plugin: Issue Board under the state dir's `issues/` folder.

@(private)
issues_specs := [?]Command_Spec {
	{"issues.open-board", "Open the Issue Board", "issues_open_board"},
	{"issues.create", "Create an Issue from a title prompt", "issues_create"},
	{"issues.scan", "Scan the workspace for TODO/FIXME comments", "issues_scan"},
	{"issues.activate-line", "Open the Issue under the board cursor", "issues_activate_line"},
	{"issues.capture-focused", "Capture TODO/FIXME comments in the focused file", "issues_capture_focused"},
	{"issues.place", "Place a Code Reference (MVP stub)", "issues_place"},
	{"issues.jump-refs", "Jump to Code References (MVP stub)", "issues_jump_refs"},
	{"issues.open-from-ref", "Open Issue from Code Reference (MVP stub)", "issues_open_from_ref"},
}

@(private)
issues_key_bindings := [?]sdk.Key_Binding {
	kb("issues.open-board", .Workspace, .Normal, kc(' '), kc('i'), kc('b')),
	kb("issues.create", .Workspace, .Normal, kc(' '), kc('i'), kc('c')),
	kb("issues.scan", .Workspace, .Normal, kc(' '), kc('i'), kc('s')),
	kb("issues.activate-line", .Workspace, .Normal, kc(' '), kc('i'), kc('o')),
	kb("issues.open-from-ref", .Workspace, .Normal, kc(' '), kc('i'), kc('f')),
	kb("issues.jump-refs", .Workspace, .Normal, kc(' '), kc('i'), kc('j')),
	kb("issues.place", .Workspace, .Normal, kc(' '), kc('i'), kc('p')),
}

@(private)
issues_actions: [len(issues_specs)]sdk.Action

@(private)
issues_commands: [len(issues_specs)]sdk.Command

@(private)
build_issues_package :: proc "contextless" () -> sdk.Package {
	fill_commands(issues_specs[:], issues_commands[:], issues_actions[:])
	return sdk.make_package(
		"issues",
		"Issue Board, create, and TODO/FIXME scan",
		true,
		issues_commands[:],
		issues_key_bindings[:],
	)
}
