package user

import "sdk"

// Native Image Buffer viewer: zoom + SVG source/rendered toggle.

@(private)
image_specs := [?]Command_Spec {
	{"image.zoom-in", "Zoom the active Image Buffer in", "image_zoom_in"},
	{"image.zoom-out", "Zoom the active Image Buffer out", "image_zoom_out"},
	{"image.zoom-reset", "Reset Image Buffer zoom to fit", "image_zoom_reset"},
	{"image.toggle-mode", "Toggle SVG Image Buffer between rendered and source", "image_toggle_mode"},
}

@(private)
image_key_bindings := [?]sdk.Key_Binding {
	kb("image.zoom-in", .Workspace, .Any, kc('=', MOD_CTRL)),
	kb("image.zoom-out", .Workspace, .Any, kc('-', MOD_CTRL)),
	kb("image.zoom-reset", .Workspace, .Any, kc('0', MOD_CTRL)),
	// calculator.evaluate shadows this inside calculator Buffers (Plugin_Buffer scope).
	kb("image.toggle-mode", .Workspace, .Any, kc('c', MOD_CTRL), kc('c', MOD_CTRL)),
}

@(private)
image_actions: [len(image_specs)]sdk.Action

@(private)
image_commands: [len(image_specs)]sdk.Command

@(private)
build_image_package :: proc "contextless" () -> sdk.Package {
	fill_commands(image_specs[:], image_commands[:], image_actions[:])
	return sdk.make_package(
		"image",
		"Builtin: native Image Buffer viewer",
		true,
		image_commands[:],
		image_key_bindings[:],
	)
}
