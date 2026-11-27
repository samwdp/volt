package user

import "user:sdk"

// The `rainbow_parens` Builtin Plugin: depth-colored delimiters, toggled for the editor.

@(private)
rainbow_parens_specs := [?]Command_Spec {
	{"rainbow.parens.toggle", "Toggle rainbow delimiter highlighting", "rainbow_parens_toggle"},
}

@(private)
rainbow_parens_actions: [len(rainbow_parens_specs)]sdk.Action

@(private)
rainbow_parens_commands: [len(rainbow_parens_specs)]sdk.Command

@(private)
build_rainbow_parens_package :: proc "contextless" () -> sdk.Package {
	fill_commands(rainbow_parens_specs[:], rainbow_parens_commands[:], rainbow_parens_actions[:])
	return sdk.make_package(
		"rainbow_parens",
		"Builtin: rainbow delimiter highlighting",
		true,
		rainbow_parens_commands[:],
	)
}