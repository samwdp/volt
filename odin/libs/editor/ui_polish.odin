package editor

import "core:fmt"

// Session toggles for `[ui]` polish. Config reload resets these from settings; commands flip
// them for the running session without rewriting global.toml.

ligatures_enabled :: proc(e: ^Editor) -> bool {
	return e.ligatures
}

fps_overlay_enabled :: proc(e: ^Editor) -> bool {
	return e.show_fps
}

ligatures_toggle :: proc(e: ^Editor) {
	e.ligatures = !e.ligatures
	// Honest limit: shell draws via TTF_RenderText_Blended (no TextEngine / HB feature tags).
	// Preference is stored; kerning is the only wireable FreeType control without new deps.
	log_message(
		e,
		fmt.tprintf(
			"ligatures: %s (preference saved; liga/calt need TextEngine — kerning toggled only)",
			"on" if e.ligatures else "off",
		),
	)
}

fps_overlay_toggle :: proc(e: ^Editor) {
	e.show_fps = !e.show_fps
	log_message(e, "fps overlay: on" if e.show_fps else "fps overlay: off")
}

// Pushes `[ui]` Options into the session flags (boot + config hot-reload).
apply_ui_options :: proc(e: ^Editor, ligatures, show_fps, golden_ratio_panes: bool) {
	e.ligatures = ligatures
	e.show_fps = show_fps
	e.golden_ratio_panes = golden_ratio_panes
}
