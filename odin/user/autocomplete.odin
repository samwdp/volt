package user

import "user:sdk"

// The `autocomplete` Builtin Plugin: LSP completions in an overlay at the cursor. ctrl+space opens
// it from Insert; ctrl+n / ctrl+p move, ctrl+y accepts and ctrl+e closes while it is open.

@(private)
autocomplete_specs := [?]Command_Spec {
	{"autocomplete.trigger", "Open multi-provider autocomplete at the cursor", "autocomplete_trigger"},
	{"autocomplete.next", "Select the next autocomplete suggestion", "autocomplete_next"},
	{"autocomplete.previous", "Select the previous autocomplete suggestion", "autocomplete_previous"},
	{"autocomplete.accept", "Insert the selected autocomplete suggestion", "autocomplete_accept"},
	{"autocomplete.cancel", "Close the autocomplete overlay", "autocomplete_cancel"},
	{"autocomplete.docs", "Toggle the autocomplete documentation panel", "autocomplete_docs"},
}

@(private)
autocomplete_key_bindings := [?]sdk.Key_Binding {
	{chord = "ctrl+space", command = "autocomplete.trigger", scope = .Global, vim_mode = .Insert},
	{chord = "ctrl+n", command = "autocomplete.next", scope = .Autocomplete, vim_mode = .Insert},
	{chord = "ctrl+p", command = "autocomplete.previous", scope = .Autocomplete, vim_mode = .Insert},
	{chord = "ctrl+y", command = "autocomplete.accept", scope = .Autocomplete, vim_mode = .Insert},
	{chord = "ctrl+e", command = "autocomplete.cancel", scope = .Autocomplete, vim_mode = .Insert},
	{chord = "tab", command = "autocomplete.docs", scope = .Autocomplete, vim_mode = .Insert},
}

@(private)
autocomplete_actions: [len(autocomplete_specs)]sdk.Action

@(private)
autocomplete_commands: [len(autocomplete_specs)]sdk.Command

@(private)
build_autocomplete_package :: proc "contextless" () -> sdk.Package {
	fill_commands(autocomplete_specs[:], autocomplete_commands[:], autocomplete_actions[:])
	return sdk.make_package(
		"autocomplete",
		"LSP completion integration",
		true,
		autocomplete_commands[:],
		autocomplete_key_bindings[:],
	)
}
