#+build windows
package shell

import "core:fmt"
import win "core:sys/windows"
import "libs:settings"
import sdl "vendor:sdl3"

// DWM system backdrop types (Win11 22H2+).
DWMSBT_NONE :: u32(1)
DWMSBT_MAINWINDOW :: u32(2) // mica
DWMSBT_TRANSIENTWINDOW :: u32(3) // acrylic / blur stand-in
DWMSBT_TABBEDWINDOW :: u32(4) // mica-tabbed

DWMWA_MICA_EFFECT :: win.DWORD(1029) // Win11 21H2 fallback

// Applies `window.opacity` / `window.transparency` / `window.blur` from settings.
apply_window_effects :: proc(s: ^Shell, opts: settings.Options) -> bool {
	if s.window == nil {
		return false
	}
	ok := true
	// With compositor materials, opacity tints *surfaces* (see surface_clear_alpha),
	// not the whole HWND — matching Rust editor-sdl window_effects.
	if opts.window_transparency == .None && opts.window_opacity < 1 {
		if !sdl.SetWindowOpacity(s.window, clamp(opts.window_opacity, 0.05, 1)) {
			fmt.eprintfln("shell: SetWindowOpacity failed: %s", sdl.GetError())
			ok = false
		}
	} else {
		_ = sdl.SetWindowOpacity(s.window, 1)
	}
	if !apply_dwm_transparency(s, opts.window_transparency) {
		ok = false
	}
	return ok
}

@(private)
hwnd_of :: proc(s: ^Shell) -> win.HWND {
	props := sdl.GetWindowProperties(s.window)
	if props == 0 {
		return nil
	}
	ptr := sdl.GetPointerProperty(props, sdl.PROP_WINDOW_WIN32_HWND_POINTER, nil)
	return win.HWND(uintptr(ptr))
}

@(private)
apply_dwm_transparency :: proc(s: ^Shell, kind: settings.Transparency) -> bool {
	hwnd := hwnd_of(s)
	if hwnd == nil {
		return kind == .None
	}
	dark: i32 = 1
	_ = win.DwmSetWindowAttribute(
		hwnd,
		win.DWORD(win.DWMWINDOWATTRIBUTE.DWMWA_USE_IMMERSIVE_DARK_MODE),
		&dark,
		size_of(dark),
	)
	margins := win.MARGINS{-1, -1, -1, -1}
	_ = win.DwmExtendFrameIntoClientArea(hwnd, &margins)

	backdrop: u32
	switch kind {
	case .None:
		backdrop = DWMSBT_NONE
	case .Blur, .Acrylic:
		backdrop = DWMSBT_TRANSIENTWINDOW
	case .Mica:
		backdrop = DWMSBT_MAINWINDOW
	case .Mica_Tabbed:
		backdrop = DWMSBT_TABBEDWINDOW
	}
	hr := win.DwmSetWindowAttribute(
		hwnd,
		win.DWORD(win.DWMWINDOWATTRIBUTE.DWMWA_SYSTEMBACKDROP_TYPE),
		&backdrop,
		size_of(backdrop),
	)
	if win.SUCCEEDED(hr) {
		return true
	}
	if kind == .Mica || kind == .Mica_Tabbed {
		enabled: i32 = 1
		hr = win.DwmSetWindowAttribute(hwnd, DWMWA_MICA_EFFECT, &enabled, size_of(enabled))
		if win.SUCCEEDED(hr) {
			return true
		}
	}
	if kind != .None {
		fmt.eprintfln(
			"shell: DWM backdrop %s unavailable (hr=0x%x)",
			settings.transparency_name(kind),
			u32(hr),
		)
		return false
	}
	return true
}

// Surface opacity for pane/chrome fills. Text stays fully opaque (Rust Surface mode).
window_surface_opacity :: proc(opts: settings.Options) -> f32 {
	return clamp(opts.window_opacity, 0, 1)
}

// Multiplies `color.a` by window.opacity for background fills only.
window_surface_color :: proc(color: Color, opts: settings.Options) -> Color {
	opacity := window_surface_opacity(opts)
	out := color
	out.a = u8(clamp(f32(color.a) * opacity, 0, 255))
	return out
}

// Overlay chrome (pickers) stays fully opaque so text does not muddy-stack.
overlay_surface_color :: proc(color: Color, opts: settings.Options) -> Color {
	_ = opts
	return color
}
