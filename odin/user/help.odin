package user

import "user:sdk"

// The `help` Builtin Plugin: F1 opens the docs entry points in the Popup.

@(private)
help_specs := [?]Command_Spec{{"help", "Show the Volt docs entry points in the Popup", "help_open"}}

@(private)
help_key_bindings := [?]sdk.Key_Binding {
	// Change this chord for a different help shortcut.
	{chord = "f1", command = "help", scope = .Global, vim_mode = .Any},
}

@(private)
help_actions: [len(help_specs)]sdk.Action

@(private)
help_commands: [len(help_specs)]sdk.Command

@(private)
build_help_package :: proc "contextless" () -> sdk.Package {
	fill_commands(help_specs[:], help_commands[:], help_actions[:])
	return sdk.make_package("help", "Builtin: docs help popup", true, help_commands[:], help_key_bindings[:])
}