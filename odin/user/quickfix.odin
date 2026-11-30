package user

import "user:sdk"

// The `quickfix` Builtin Plugin: the list filled by Language Server references/implementations.

@(private)
quickfix_specs := [?]Command_Spec {
	{"quickfix.open", "Open the quickfix list in a picker", "quickfix_open"},
	{"quickfix.next", "Jump to the next quickfix entry", "quickfix_next"},
	{"quickfix.previous", "Jump to the previous quickfix entry", "quickfix_previous"},
	{"quickfix.toggle-mark", "Mark or unmark the selected quickfix entry", "quickfix_toggle_mark"},
}

@(private)
quickfix_actions: [len(quickfix_specs)]sdk.Action

@(private)
quickfix_commands: [len(quickfix_specs)]sdk.Command

@(private)
build_quickfix_package :: proc "contextless" () -> sdk.Package {
	fill_commands(quickfix_specs[:], quickfix_commands[:], quickfix_actions[:])
	return sdk.make_package("quickfix", "Builtin: quickfix list", true, quickfix_commands[:])
}
