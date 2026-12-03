package editor

import "core:strings"
import "libs:settings"

// Theme picker (`picker.open-themes`). The App owns the loaded theme; the Editor only asks for a
// switch. Moving through the picker previews each theme, closing it without a choice restores the
// theme it opened with, and selecting a row keeps that theme and saves it for the next start.

Theme_State :: struct {
	// Id of the theme the App has loaded (owned); set through `set_active_theme`.
	active:     string,
	// Theme to load next frame (owned; empty when none) and whether to save it.
	request:    string,
	save:       bool,
	// While the picker previews: the theme to restore if it closes without a choice (owned).
	previewing: bool,
	original:   string,
	// Row of the current theme, selected when the picker opens.
	start:      int,
}

// The App reports which theme it loaded.
set_active_theme :: proc(e: ^Editor, id: string) {
	delete(e.themes.active, e.model.allocator)
	e.themes.active = strings.clone(id, e.model.allocator)
}

active_theme :: proc(e: ^Editor) -> string {
	return e.themes.active
}

// Asks the App to load `id` next frame; `save` keeps it as the saved theme.
request_theme :: proc(e: ^Editor, id: string, save: bool) {
	delete(e.themes.request, e.model.allocator)
	e.themes.request = strings.clone(id, e.model.allocator)
	e.themes.save = save
}

// The pending theme switch, if any. `id` is valid until the next Editor call.
take_theme_request :: proc(e: ^Editor) -> (id: string, save: bool, ok: bool) {
	if len(e.themes.request) == 0 {
		return "", false, false
	}
	id = strings.clone(e.themes.request, context.temp_allocator)
	save = e.themes.save
	delete(e.themes.request, e.model.allocator)
	e.themes.request = ""
	e.themes.save = false
	return id, save, true
}

@(private)
fill_theme_rows :: proc(e: ^Editor) {
	selected := 0
	for id, i in settings.theme_ids(context.temp_allocator) {
		path := picker_own_printf(e, "%s", id)
		label := path
		if id == e.themes.active {
			label = picker_own_printf(e, "%s  (current)", id)
			selected = i
		}
		append(&e.picker.items, Picker_Row{label = label, path = path, index = i})
	}
	e.themes.start = selected
}

// Selecting a row keeps the theme: no revert on close, and it is saved.
@(private)
select_theme_row :: proc(e: ^Editor, row: Picker_Row) -> bool {
	e.themes.previewing = false
	if len(row.path) == 0 {
		return false
	}
	request_theme(e, row.path, true)
	return true
}

// Per frame: previews the selected theme while the picker is open; restores on cancel.
@(private)
theme_preview_poll :: proc(e: ^Editor) {
	t := &e.themes
	showing := e.picker.open && e.picker.source == .Themes
	if !showing {
		if t.previewing {
			t.previewing = false
			if t.original != t.active {
				request_theme(e, t.original, false)
			}
		}
		return
	}
	if !t.previewing {
		t.previewing = true
		delete(t.original, e.model.allocator)
		t.original = strings.clone(t.active, e.model.allocator)
	}
	row, ok := picker_selected_row(e)
	if !ok || len(row.path) == 0 || row.path == t.active || row.path == t.request {
		return
	}
	request_theme(e, row.path, false)
}

@(private)
themes_destroy :: proc(e: ^Editor) {
	delete(e.themes.active, e.model.allocator)
	delete(e.themes.request, e.model.allocator)
	delete(e.themes.original, e.model.allocator)
	e.themes = {}
}
