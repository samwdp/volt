package user

import "sdk"

// The `hover` Builtin Plugin: multi-provider hover overlay in Rust providers() order
// (LSP, Signature, Diagnostics, Calculator, Token). ctrl+n / ctrl+p use Hover scope so they beat
// Workspace picker.commands (also on ctrl+p).

@(private)
hover_specs := [?]Command_Spec {
	{"hover.toggle", "Toggle hover information at the cursor", "hover_toggle"},
	{"hover.focus", "Focus the hover overlay", "hover_focus"},
	{"hover.next", "Select the next hover provider tab", "hover_next"},
	{"hover.previous", "Select the previous hover provider tab", "hover_previous"},
}

@(private)
hover_key_bindings := [?]sdk.Key_Binding {
	kb("hover.next", .Hover, .Any, kc('n', MOD_CTRL)),
	kb("hover.previous", .Hover, .Any, kc('p', MOD_CTRL)),
	kb("hover.focus", .Hover, .Any, kc(TAB)),
}

@(private)
hover_actions: [len(hover_specs)]sdk.Action

@(private)
hover_commands: [1 + len(hover_specs)]sdk.Command

@(private)
build_hover_package :: proc "contextless" () -> sdk.Package {
	hover_commands[0] = sdk.command("hover.show", "Request hover information", nil)
	fill_commands(hover_specs[:], hover_commands[1:], hover_actions[:])
	return sdk.make_package(
		"hover",
		"Multi-provider hover overlay",
		true,
		hover_commands[:],
		hover_key_bindings[:],
	)
}
