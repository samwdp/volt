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
	{"picker.open-icon-fonts", "Pick a bundled icon font", "picker_open_icon_fonts"},
	{"picker.open-themes", "Pick a colour theme (moving previews it)", "picker_open_themes"},
	{"theme.reload", "Reload the current theme file", "theme_reload"},
	{"picker.toggle-popup-window", "Show or hide the Popup window", "picker_toggle_popup_window"},
	{"popup.next", "Cycle to the next popup buffer (or picker row)", "popup_next"},
	{"popup.previous", "Cycle to the previous popup buffer (or picker row)", "popup_previous"},
}

@(private)
picker_key_bindings := [?]sdk.Key_Binding {
	{chord = "f3", command = "picker.commands", scope = .Global, vim_mode = .Any},
	{chord = "f4", command = "picker.buffers", scope = .Global, vim_mode = .Any},
	{chord = "f6", command = "picker.open-themes", scope = .Global, vim_mode = .Any},
	{chord = "alt+x", command = "picker.commands", scope = .Workspace, vim_mode = .Normal},
	{chord = "ctrl+p", command = "picker.commands", scope = .Workspace, vim_mode = .Any},
	// Match Rust: arrows navigate the picker; Ctrl+n/p are popup.next/previous (picker or hosts).
	{chord = "down", command = "picker.next", scope = .Popup, vim_mode = .Any},
	{chord = "up", command = "picker.prev", scope = .Popup, vim_mode = .Any},
	{chord = "ctrl+n", command = "popup.next", scope = .Popup, vim_mode = .Any},
	{chord = "ctrl+p", command = "popup.previous", scope = .Popup, vim_mode = .Any},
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
