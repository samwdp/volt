package app

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"
import "libs:editor"
import "libs:settings"
import "libs:shell"
import "libs:theme"

// The App owns the loaded theme. The theme picked last is saved in `active-theme.txt` under the
// state dir and restored at start; the theme file is watched so edits show without a restart.

ACTIVE_THEME_FILE :: "active-theme.txt"
THEME_WATCH_MS :: u64(500)

Theme_Watch :: struct {
	path:     string, // owned; the loaded theme's file
	modified: time.Time,
	next_ms:  u64,
}

@(private)
theme_state_path :: proc(allocator := context.allocator) -> string {
	dir := settings.volt_state_dir(context.temp_allocator)
	if len(dir) == 0 {
		return ""
	}
	return filepath.join({dir, ACTIVE_THEME_FILE}, allocator) or_else ""
}

// The saved theme when its file still exists (a stale entry is removed), else the config's.
@(private)
startup_theme_id :: proc(a: ^App) -> string {
	state := theme_state_path(context.temp_allocator)
	if data, err := os.read_entire_file(state, context.temp_allocator); err == nil {
		id := strings.trim_space(string(data))
		if len(id) > 0 && os.exists(settings.theme_path(id, context.temp_allocator)) {
			return id
		}
		_ = os.remove(state)
	}
	return a.settings.theme_id
}

// Loads theme `id` and makes it current. False (and the current theme kept) when it has no file.
@(private)
apply_theme :: proc(a: ^App, id: string, save: bool) -> bool {
	path := settings.theme_path(id, context.temp_allocator)
	if !os.exists(path) {
		editor.notify_simple(&a.editor, "theme", .Error, fmt.tprintf("theme %q not found", id), path)
		return false
	}
	loaded := theme.load(id)
	if !theme_usable(a, &loaded) {
		return false
	}
	theme.destroy(&a.theme)
	a.theme = loaded
	theme_loaded(a)
	if save {
		if state := theme_state_path(context.temp_allocator); len(state) > 0 {
			_ = os.make_directory_all(filepath.dir(state))
			if err := os.write_entire_file(state, transmute([]u8)fmt.tprintf("%s\n", id)); err != nil {
				editor.notify_simple(&a.editor, "theme", .Warning, "theme not saved", state)
			}
		}
	}
	return true
}

// After a (re)load: syntax colours follow the theme and the watch moves to its file.
@(private)
theme_loaded :: proc(a: ^App) {
	editor.set_syntax_theme_overrides(&a.editor, a.theme.tokens)
	editor.set_active_theme(&a.editor, a.theme.id)
	delete(a.theme_watch.path)
	a.theme_watch.path = settings.theme_path(a.theme.id)
	a.theme_watch.modified, _ = os.modification_time_by_path(a.theme_watch.path)
}

// Per frame: applies the Editor's theme request and reloads the theme when its file changes.
@(private)
theme_poll :: proc(a: ^App) {
	if id, save, ok := editor.take_theme_request(&a.editor); ok {
		apply_theme(a, id, save)
	}
	now := shell.ticks_ms()
	if now < a.theme_watch.next_ms || len(a.theme_watch.path) == 0 {
		return
	}
	a.theme_watch.next_ms = now + THEME_WATCH_MS
	modified, err := os.modification_time_by_path(a.theme_watch.path)
	if err != nil || modified == a.theme_watch.modified {
		return
	}
	a.theme_watch.modified = modified
	loaded := theme.load(a.theme.id)
	if !theme_usable(a, &loaded) {
		return
	}
	theme.destroy(&a.theme)
	a.theme = loaded
	theme_loaded(a)
	editor.notify_simple(&a.editor, "theme", .Info, fmt.tprintf("theme %s reloaded", a.theme.id))
}

// A theme with no usable tokens (a syntax error) is dropped, keeping the current colours; skipped
// entries are reported but the theme applies.
@(private)
theme_usable :: proc(a: ^App, loaded: ^theme.Theme) -> bool {
	if len(loaded.tokens) == 0 {
		problem := loaded.problem if len(loaded.problem) > 0 else "no [tokens]"
		editor.notify_simple(&a.editor, "theme", .Error, fmt.tprintf("theme %s not applied", loaded.id), problem)
		theme.destroy(loaded)
		return false
	}
	if len(loaded.problem) > 0 {
		editor.notify_simple(&a.editor, "theme", .Warning, fmt.tprintf("theme %s: some entries skipped", loaded.id), loaded.problem)
	}
	return true
}
