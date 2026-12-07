// Package ui draws Volt's chrome: panels, lists, tabs, toasts, carets, scrollbars and row bands.
// It sees geometry and resolved colours only — never App, editor state or theme token names —
// so every widget measures and looks the same wherever `app` uses it (ADR 0015).
package ui

import "libs:shell"

Color :: shell.Color

Rect :: struct {
	x, y, w, h: f32,
}

// Colours for one family of floating chrome (picker, autocomplete, hover, notification).
Palette :: struct {
	background:   Color,
	// Secondary surface inside a panel: hover tab header, autocomplete docs pane.
	inset:        Color,
	border:       Color,
	focus_border: Color,
	foreground:   Color,
	muted:        Color,
	title:        Color,
	selection:    Color,
	accent:       Color,
	// Progress-bar track.
	track:        Color,
}

// Metrics and colours resolved by `app` once per frame.
Style :: struct {
	cell_w, line_h: f32,
	radius:         int,
	caret_radius:   int,
	scrim:          Color,
	current_line:   Color,
	picker:         Palette,
	autocomplete:   Palette,
	hover:          Palette,
	notification:   Palette,
}

Ctx :: struct {
	shell: ^shell.Shell,
	style: Style,
}

rect_bottom :: proc(r: Rect) -> f32 {
	return r.y + r.h
}

rect_right :: proc(r: Rect) -> f32 {
	return r.x + r.w
}
