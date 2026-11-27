package user

import "user:sdk"

// The `show_paren` Builtin Plugin: highlights the delimiter matching the one at the cursor.

@(private)
show_paren_specs := [?]Command_Spec{{"show-paren.toggle", "Toggle matching-delimiter highlighting", "show_paren_toggle"}}

@(private)
show_paren_actions: [len(show_paren_specs)]sdk.Action

@(private)
show_paren_commands: [len(show_paren_specs)]sdk.Command

@(private)
build_show_paren_package :: proc "contextless" () -> sdk.Package {
	fill_commands(show_paren_specs[:], show_paren_commands[:], show_paren_actions[:])
	return sdk.make_package("show_paren", "Builtin: matching delimiter highlighting", true, show_paren_commands[:])
}