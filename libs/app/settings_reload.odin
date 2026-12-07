package app

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "libs:editor"
import "libs:settings"
import "libs:shell"

// Poll interval for config/global.toml (same cadence as theme files).
SETTINGS_WATCH_MS :: u64(500)

Settings_Watch :: struct {
	path:     string, // owned; config/global.toml
	modified: time.Time,
	next_ms:  u64,
}

// Arms the watch on the loaded settings file (or clears it when none was found).
@(private)
settings_watch_arm :: proc(a: ^App) {
	delete(a.settings_watch.path)
	a.settings_watch.path = ""
	a.settings_watch.modified = {}
	if len(a.settings.loaded_from) == 0 {
		return
	}
	a.settings_watch.path = strings.clone(a.settings.loaded_from)
	a.settings_watch.modified, _ = os.modification_time_by_path(a.settings_watch.path)
}

// Pushes `[[acp.clients]]` into the editor catalog. Empty config restores built-in defaults.
@(private)
apply_acp_clients_runtime :: proc(a: ^App) {
	if len(a.settings.acp_clients) == 0 {
		editor.set_acp_clients(&a.editor, {})
		return
	}
	clients := make([]editor.Acp_Client, len(a.settings.acp_clients), context.temp_allocator)
	for c, i in a.settings.acp_clients {
		pref := editor.Acp_Protocol_Preference.Auto
		switch c.protocol_version {
		case 1:
			pref = .V1
		case 2:
			pref = .V2
		}
		clients[i] = {
			id = c.id,
			label = c.label,
			program = c.program,
			args = c.args[:],
			logo = c.logo,
			protocol_version = pref,
		}
	}
	editor.set_acp_clients(&a.editor, clients)
}

// Re-applies Options that need an explicit push into the shell/editor (live-read fields skip this).
@(private)
apply_settings_runtime :: proc(a: ^App) {
	if !shell.set_font(
		&a.shell,
		a.settings.font,
		a.settings.font_size,
		a.settings.line_height,
		a.settings.emoji_font,
		a.settings.emoji_font_size,
	) {
		fmt.eprintfln(
			"app: font %q (size %d) failed to load; using SDL debug text",
			a.settings.font,
			a.settings.font_size,
		)
	}
	_ = shell.apply_window_effects(&a.shell, a.settings)
	delete(a.editor.terminal_program, a.editor.model.allocator)
	a.editor.terminal_program = ""
	if len(a.settings.terminal_program) > 0 {
		a.editor.terminal_program = strings.clone(a.settings.terminal_program, a.editor.model.allocator)
	}
	editor.set_terminal_args(&a.editor, a.settings.terminal_args[:])
	editor.set_lang_options(&a.editor, a.settings.langs[:])
	editor.apply_ui_options(
		&a.editor,
		a.settings.ligatures,
		a.settings.show_fps,
		a.settings.golden_ratio_panes,
	)
	shell.apply_ligatures(&a.shell, a.settings.ligatures)
	apply_acp_clients_runtime(a)
	configure_workspace_commands(a)
	if len(a.settings.warnings) > 0 {
		body := a.settings.warnings[0]
		if len(a.settings.warnings) > 1 {
			body = fmt.tprintf("%s (and %d more in the message log)", body, len(a.settings.warnings) - 1)
		}
		title := fmt.tprintf("config: %d problem(s) in %s", len(a.settings.warnings), a.settings.loaded_from)
		editor.notify_simple(&a.editor, "config", .Warning, title, body)
		for w in a.settings.warnings {
			editor.log_config_problem(&a.editor, w)
		}
	}
}

// Per frame: reloads config/global.toml when its mtime changes and re-applies runtime settings.
@(private)
settings_poll :: proc(a: ^App) {
	now := shell.ticks_ms()
	if now < a.settings_watch.next_ms || len(a.settings_watch.path) == 0 {
		return
	}
	a.settings_watch.next_ms = now + SETTINGS_WATCH_MS
	modified, err := os.modification_time_by_path(a.settings_watch.path)
	if err != nil || modified == a.settings_watch.modified {
		return
	}
	a.settings_watch.modified = modified
	loaded := settings.load()
	settings.destroy_options(&a.settings)
	a.settings = loaded
	settings_watch_arm(a)
	apply_settings_runtime(a)
	editor.notify_simple(&a.editor, "config", .Info, "settings reloaded", a.settings.loaded_from)
}
