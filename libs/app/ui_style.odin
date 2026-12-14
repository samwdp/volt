package app

import "core:strings"
import "libs:shell"
import "libs:ui"

// Theme tokens -> `ui.Style`, once per frame. The only place chrome token names meet `libs/ui`.
@(private)
refresh_ui :: proc(a: ^App) {
	fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	selection := theme_color(a, "ui.selection", shell.DEFAULT_PICKER_SEL)
	picker_accent := theme_color_first(a, {"ui.picker.highlight", "ui.selection"}, selection)
	a.ui = {
		shell = &a.shell,
		style = {
			cell_w = glyph_w(a),
			line_h = line_step(a),
			radius = a.settings.corner_radius,
			caret_radius = a.settings.cursor_roundness,
			scrim = theme_color(a, "ui.popup.scrim", shell.DEFAULT_SCRIM),
			current_line = theme_color(a, "ui.current-line", shell.DEFAULT_CURRENT_LINE),
			picker = palette_for(a, "ui.picker", fg, picker_accent),
			autocomplete = palette_for(a, "ui.autocomplete", fg, selection),
			hover = palette_for(a, "ui.hover", fg, selection),
			notification = notification_palette(a, fg),
		},
	}
}

// `<family>.background` / `.border` / `.focused.border` / `.foreground` / `.muted` /
// `.selection`; the accent stripe is the shared `ui.selection`.
@(private)
palette_for :: proc(a: ^App, family: string, fg, accent: shell.Color) -> ui.Palette {
	tok :: proc(family, part: string) -> string {
		return strings.concatenate({family, part}, context.temp_allocator)
	}
	surface :: proc(a: ^App, token: string) -> shell.Color {
		return shell.overlay_surface_color(theme_color(a, token, shell.DEFAULT_PICKER_BG), a.settings)
	}
	p: ui.Palette
	p.background = surface(a, tok(family, ".background"))
	p.inset = p.background
	p.border = theme_color(a, tok(family, ".border"), shell.DEFAULT_PICKER_SEL)
	p.focus_border = theme_color(a, tok(family, ".focused.border"), p.border)
	p.foreground = theme_color(a, tok(family, ".foreground"), fg)
	p.muted = theme_color(a, tok(family, ".muted"), p.foreground)
	p.title = p.foreground
	p.selection = theme_color(a, tok(family, ".selection"), shell.DEFAULT_PICKER_SEL)
	p.accent = accent
	switch family {
	case "ui.hover":
		p.inset = surface(a, "ui.hover.header.background")
	case "ui.autocomplete":
		p.inset = surface(a, "ui.autocomplete.documentation.background")
	case "ui.picker":
		// Secondary labels prefer `ui.picker.subtle` when authored.
		p.muted = theme_color_first(a, {"ui.picker.subtle", "ui.picker.muted"}, p.muted)
	}
	return p
}

@(private)
notification_palette :: proc(a: ^App, fg: shell.Color) -> ui.Palette {
	p := palette_for(a, "ui.notification", fg, theme_color(a, "ui.statusline.active", shell.DEFAULT_CURSOR))
	bg := theme_color(a, "ui.notification.background", shell.DEFAULT_PICKER_BG)
	p.muted = theme_color(a, "ui.notification.muted", dim_color(p.foreground, bg))
	p.title = theme_color(a, "ui.notification.title", p.foreground)
	p.track = theme_color(a, "ui.notification.progress.background", dim_color(bg, shell.DEFAULT_BACKGROUND))
	return p
}
