package user

import "sdk"

// The `ui` Builtin Plugin: ligatures preference and FPS overlay toggles.

@(private)
ui_specs := [?]Command_Spec {
	{"ui.ligatures-toggle", "Toggle ligature preference (kerning; liga needs TextEngine)", "ui_ligatures_toggle"},
	{"ui.fps-toggle", "Toggle the on-screen FPS overlay", "ui_fps_toggle"},
}

@(private)
ui_actions: [len(ui_specs)]sdk.Action

@(private)
ui_commands: [len(ui_specs)]sdk.Command

@(private)
build_ui_package :: proc "contextless" () -> sdk.Package {
	fill_commands(ui_specs[:], ui_commands[:], ui_actions[:])
	return sdk.make_package("ui", "Builtin: UI polish toggles", true, ui_commands[:])
}
