package main

import "core:fmt"
import "core:os"
import "core:strings"
import "libs:app"
import "libs:editor"
import "libs:host"
import "libs:input"
import "libs:pty"
import "libs:settings"
import "libs:shell"

USER_LIBRARY_NAME :: host.USER_LIBRARY_FILE

main :: proc() {
	hidden := false
	open_terminal := false
	user_library := ""
	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "--shell-hidden":
			hidden = true
		case "--open-terminal":
			open_terminal = true
		case "--user-library":
			if i + 1 >= len(args) {
				fmt.eprintln("volt: --user-library needs a path")
				os.exit(2)
			}
			i += 1
			user_library = args[i]
		case:
			fmt.eprintfln("volt: unknown argument %q", args[i])
			os.exit(2)
		}
	}
	if user_library == "" {
		if env, found := os.lookup_env("VOLT_USER_LIBRARY", context.allocator); found && env != "" {
			user_library = env
		} else {
			user_library = default_user_library()
		}
	}

	options := shell.DEFAULT_OPTIONS
	options.hidden = hidden

	a: app.App
	err := app.open(&a, options, user_library)
	if err != nil {
		report_open_error(err)
		os.exit(1)
	}
	defer app.close(&a)
	editor.seed_scratch_welcome(&a.editor)
	if root, ok := app.resolve_default_user_workspace(); ok {
		defer delete(root)
		_ = editor.open_project_workspace(&a.editor, root)
		fmt.printfln("volt: User Source Tree workspace %s", root)
	}
	fmt.printfln(
		"volt: User Library ABI v%d loaded, %d packages, %d commands active",
		a.user.abi_version,
		len(a.user.packages),
		len(a.plugins.commands),
	)
	if a.settings.loaded_from != "" {
		fmt.printfln(
			"volt: settings from %s (font=%q size=%d theme=%s)",
			a.settings.loaded_from,
			a.settings.font,
			a.settings.font_size,
			a.theme.id,
		)
	} else {
		fmt.println("volt: settings: no global.toml found under config/ or themes/")
	}
	if a.shell.font_path != "" {
		fmt.printfln("volt: font loaded from %s", a.shell.font_path)
	} else {
		fmt.println("volt: font not loaded (SDL debug text)")
	}
	fmt.printfln(
		"volt: icon fonts loaded=%d (assets/font NFM+FA… + system symbols)",
		shell.icon_font_count(&a.shell),
	)
	fmt.printfln("volt: theme %q tokens=%d", a.theme.id, len(a.theme.tokens))
	fmt.printfln(
		"volt: chrome cursor_r=%d corner_r=%d transparency=%s opacity=%.2f",
		a.settings.cursor_roundness,
		a.settings.corner_radius,
		settings.transparency_name(a.settings.window_transparency),
		a.settings.window_opacity,
	)

	if open_terminal {
		if !editor.run_command(&a.editor, "terminal.open") {
			fmt.eprintln("volt: terminal.open failed")
			os.exit(1)
		}
		fmt.println("volt: terminal.open via --open-terminal")
	}

	if hidden {
		// One-frame smoke path: render once and exit.
		if !app.frame(&a) {
			os.exit(1)
		}
		for message in editor.messages(&a.editor) {
			fmt.printfln("volt: %s", message)
		}
		fmt.println("volt: hidden shell rendered one frame")
		return
	}

	// Settle ConPTY, then optional boot command for glyph checks (`VOLT_TERMINAL_BOOT=nu`).
	// SDL TEXT_INPUT strips CR — type text, then Enter as a KEY_DOWN chord a few frames later.
	boot := os.get_env("VOLT_TERMINAL_BOOT", context.temp_allocator)
	boot_phase := 0
	boot_start_ms := shell.ticks_ms()
	dump_done := false
	for app.frame(&a) {
		if !open_terminal || len(boot) == 0 {
			continue
		}
		elapsed := shell.ticks_ms() - boot_start_ms
		if boot_phase == 0 && elapsed >= 750 {
			_ = shell.inject_text(&a.shell, boot)
			boot_phase = 1
			fmt.printfln("volt: terminal boot type %q", boot)
		} else if boot_phase == 1 && elapsed >= 900 {
			_ = shell.inject_chord(&a.shell, input.KEY_ENTER, {})
			boot_phase = 2
			fmt.println("volt: terminal boot enter")
		} else if boot_phase == 2 && !dump_done && elapsed >= 2000 {
			dump_env := os.get_env("VOLT_TERMINAL_DUMP", context.temp_allocator)
			if dump_env == "1" {
				ready := terminal_grid_has_user(&a) || terminal_grid_has_non_ascii(&a)
				if ready || elapsed >= 25000 {
					dump_terminal_cells(&a)
					dump_done = true
				}
			} else {
				dump_done = true
			}
		}
	}
}

terminal_grid_has_non_ascii :: proc(a: ^app.App) -> bool {
	term := editor.focused_terminal(&a.editor)
	if term == nil {
		return false
	}
	g := &term.grid
	for row in 0 ..< pty.rows(g) {
		for col in 0 ..< pty.cols(g) {
			ch := pty.cell_display(g, row, col).ch
			if ch > 0x7f {
				return true
			}
		}
	}
	return false
}

terminal_grid_has_user :: proc(a: ^app.App) -> bool {
	term := editor.focused_terminal(&a.editor)
	if term == nil {
		return false
	}
	g := &term.grid
	for row in 0 ..< pty.rows(g) {
		line := pty.line_plain(g, row, context.temp_allocator)
		if strings.contains(line, "sam") {
			return true
		}
	}
	return false
}

dump_terminal_cells :: proc(a: ^app.App) {
	term := editor.focused_terminal(&a.editor)
	if term == nil {
		fmt.println("volt: cell_dump no focused terminal")
		return
	}
	g := &term.grid
	esc := 0
	c0 := 0
	fmt.println("volt: cell_dump begin")
	for row in 0 ..< pty.rows(g) {
		line := strings.builder_make(context.temp_allocator)
		for col in 0 ..< pty.cols(g) {
			ch := pty.cell_display(g, row, col).ch
			if ch == 0 {
				strings.write_byte(&line, ' ')
				continue
			}
			if ch == 0x1b {
				esc += 1
				strings.write_string(&line, "{ESC}")
				continue
			}
			if ch < 0x20 || ch == 0x7f {
				c0 += 1
				fmt.sbprintf(&line, "{%02X}", u8(ch))
				continue
			}
			if ch > 0x7f {
				fmt.sbprintf(&line, "[U+%04X]", u32(ch))
				covered := shell.covers_glyph(&a.shell, ch)
				fmt.printfln(
					"volt: cell U+%04X covers=%v row=%d col=%d",
					u32(ch),
					covered,
					row,
					col,
				)
			}
			strings.write_rune(&line, ch)
		}
		trimmed := strings.trim_right_space(strings.to_string(line))
		if len(trimmed) > 0 {
			fmt.printfln("volt: R%d %s", row, trimmed)
		}
	}
	fmt.printfln("volt: cell_dump esc=%d c0=%d icons=%d", esc, c0, shell.icon_font_count(&a.shell))
}

default_user_library :: proc() -> string {
	dir, err := os.get_executable_directory(context.allocator)
	if err != nil {
		return USER_LIBRARY_NAME
	}
	path, _ := os.join_path({dir, USER_LIBRARY_NAME}, context.allocator)
	return path
}

report_open_error :: proc(err: app.Open_Error) {
	switch e in err {
	case app.Shell_Open_Failed:
		fmt.eprintln("volt: failed to open the shell")
	case host.Load_Error:
		fmt.eprintfln("volt: %s", host.load_error_message(e))
	case host.Register_Error:
		fmt.eprintfln("volt: User Library packages failed to register: %v", e)
	}
}
