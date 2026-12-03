#+build !windows
package shell

import "libs:settings"

apply_window_effects :: proc(s: ^Shell, opts: settings.Options) -> bool {
	_ = s
	_ = opts
	return true
}

window_surface_opacity :: proc(opts: settings.Options) -> f32 {
	return clamp(opts.window_opacity, 0, 1)
}

window_surface_color :: proc(color: Color, opts: settings.Options) -> Color {
	opacity := window_surface_opacity(opts)
	out := color
	out.a = u8(clamp(f32(color.a) * opacity, 0, 255))
	return out
}

overlay_surface_color :: proc(color: Color, opts: settings.Options) -> Color {
	_ = opts
	return color
}
