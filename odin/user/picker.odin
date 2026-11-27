package user

import "user:sdk"

// The `picker` Builtin Plugin: command and buffer pickers in Popup Minor Mode.
// Opening a picker focuses the Popup; the Popup-scoped bindings navigate, select and close it.

@(private)
picker_specs := [?]Command_Spec {
	{"picker.commands", "Pick a command to run", "picker_commands"},
	{"picker.buffers", "Pick a buffer to focus", "picker_buffers"},
	{"picker.next", "Select the next picker row", "picker_next"},
	{"picker.prev", "Select the previous picker row", "picker_prev"},
	{"picker.select", "Apply the selected picker row", "picker_select"},
	{"picker.close", "Close the picker", "picker_close"},
}

@(private)
picker_key_bindings := [?]sdk.Key_Binding {
	{chord = "ctrl+p", command = "picker.commands", scope = .Workspace, vim_mode = .Any},
	{chord = "ctrl+b", command = "picker.buffers", scope = .Workspace, vim_mode = .Any},
	{chord = "down", command = "picker.next", scope = .Popup, vim_mode = .Any},
	{chord = "ctrl+n", command = "picker.next", scope = .Popup, vim_mode = .Any},
	{chord = "j", command = "picker.next", scope = .Popup, vim_mode = .Any},
	{chord = "up", command = "picker.prev", scope = .Popup, vim_mode = .Any},
	{chord = "ctrl+p", command = "picker.prev", scope = .Popup, vim_mode = .Any},
	{chord = "k", command = "picker.prev", scope = .Popup, vim_mode = .Any},
	{chord = "enter", command = "picker.select", scope = .Popup, vim_mode = .Any},
	{chord = "escape", command = "picker.close", scope = .Popup, vim_mode = .Any},
}

@(private)
picker_actions: [len(picker_specs)]sdk.Action

@(private)
picker_commands: [len(picker_specs)]sdk.Command

@(private)
build_picker_package :: proc "contextless" () -> sdk.Package {
	fill_commands(picker_specs[:], picker_commands[:], picker_actions[:])
	return sdk.make_package(
		"picker",
		"Builtin: command and buffer pickers",
		true,
		picker_commands[:],
		picker_key_bindings[:],
	)
}
