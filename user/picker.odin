package user

import "sdk"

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
	{"picker.open-icon-fonts", "Search icons; Enter copies the glyph to the clipboard", "picker_open_icon_fonts"},
	{"picker.open-themes", "Pick a colour theme (moving previews it)", "picker_open_themes"},
	{"theme.reload", "Reload the current theme file", "theme_reload"},
	{"popup.toggle", "Show or hide the Popup window", "popup_toggle"},
	{"popup.next", "Cycle to the next popup buffer (or picker row)", "popup_next"},
	{"popup.previous", "Cycle to the previous popup buffer (or picker row)", "popup_previous"},
}

@(private)
picker_key_bindings := [?]sdk.Key_Binding {
	kb("picker.commands", .Global, .Any, kc(F3)),
	kb("picker.buffers", .Global, .Any, kc(F4)),
	kb("picker.open-themes", .Global, .Any, kc(F6)),
	kb("picker.commands", .Workspace, .Normal, kc('x', MOD_ALT)),
	kb("picker.commands", .Workspace, .Any, kc('p', MOD_CTRL)),
	// Match Rust: arrows navigate the picker; Ctrl+n/p are popup.next/previous (picker or hosts).
	kb("picker.next", .Popup, .Any, kc(DOWN)),
	kb("picker.prev", .Popup, .Any, kc(UP)),
	kb("popup.next", .Popup, .Any, kc('n', MOD_CTRL)),
	kb("popup.previous", .Popup, .Any, kc('p', MOD_CTRL)),
	kb("picker.select", .Popup, .Any, kc(ENTER)),
	kb("picker.close", .Popup, .Any, kc(ESCAPE)),
	// workspace.search: export matches to quickfix; other pickers swallow so Global quit does not fire.
	kb("quickfix.open", .Popup, .Any, kc('q', MOD_CTRL)),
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
