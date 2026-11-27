// Package app wires the shell and the editor into the one production run loop.
// Both the volt executable and the Play harness drive this package.
package app

import "core:fmt"
import "core:os"
import "core:strings"
import "libs:buffer"
import "libs:editor"
import "libs:host"
import "libs:input"
import "libs:model"
import "libs:shell"
import "user:sdk"

MARGIN :: f32(8)

// Emitted once the User Library packages are activated.
USER_LOADED_HOOK :: "user.loaded"

TREE_SITTER_RUNTIME :: "tree-sitter.dll"

App :: struct {
	shell:   shell.Shell,
	editor:  editor.Editor,
	user:    host.User_Library,
	plugins: host.Registry,
}

Shell_Open_Failed :: struct {}

Open_Error :: union {
	Shell_Open_Failed,
	host.Load_Error,
	host.Register_Error,
}

// Boots the app. With a `user_library` path, the User Library is loaded and its packages
// activated before the shell opens; any failure aborts boot with nothing loaded.
// Languages and themes from the User Library feed tree-sitter highlighting: the runtime is
// `tree-sitter.dll` next to the executable and grammars come from `grammar_dir` (default:
// `VOLT_GRAMMAR_DIR`, else `%LOCALAPPDATA%\volt\grammars`). Neither is required to boot.
open :: proc(options := shell.DEFAULT_OPTIONS, user_library := "", grammar_dir := "") -> (a: App, err: Open_Error) {
	if user_library != "" {
		a.user = host.load(user_library) or_return
		if reg_err := host.register_packages(&a.plugins, a.user.packages); reg_err != nil {
			release_user_library(&a)
			return {}, reg_err
		}
	}
	shell_ok: bool
	a.shell, shell_ok = shell.open(options)
	if !shell_ok {
		release_user_library(&a)
		return {}, Shell_Open_Failed{}
	}
	editor.init(&a.editor)
	if user_library != "" {
		editor.install_plugins(&a.editor, &a.plugins)
		editor.set_snippets(&a.editor, a.user.snippets)
		editor.emit_hook(&a.editor, USER_LOADED_HOOK)
	}
	if len(a.user.languages) > 0 {
		runtime_path := sibling_path(TREE_SITTER_RUNTIME)
		defer delete(runtime_path)
		grammars := grammar_dir != "" ? strings.clone(grammar_dir) : default_grammar_dir()
		defer delete(grammars)
		editor.set_syntax(&a.editor, runtime_path, grammars, a.user.languages, a.user.themes)
	}
	return a, nil
}

// Application Quit: tears down every Owned Process in one global sweep of the Process Registry.
quit :: proc(a: ^App) {
	editor.quit(&a.editor)
}

close :: proc(a: ^App) -> bool {
	editor.destroy(&a.editor)
	closed := shell.close(&a.shell)
	release_user_library(a)
	return closed
}

@(private)
release_user_library :: proc(a: ^App) {
	host.registry_destroy(&a.plugins)
	host.unload(&a.user)
}

// Runs one loop iteration: poll input, apply it to the editor, render. False once the shell stops.
frame :: proc(a: ^App) -> bool {
	events: [dynamic]input.Event
	defer delete(events)
	defer input.destroy_events(&events)

	running := shell.poll(&a.shell, &events)
	if !running {
		// The window asked to quit: Application Quit runs before the loop ends.
		quit(a)
	}
	for event in events {
		editor.handle_input(&a.editor, event)
	}
	editor.poll_streams(&a.editor)

	shell.begin_frame(&a.shell, theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND))
	draw_focused_buffer(a)
	draw_statusline(a)
	presented := shell.present(&a.shell)
	return running && presented
}

@(private)
draw_focused_buffer :: proc(a: ^App) {
	focused := editor.focused_buffer(&a.editor)
	if focused == nil {
		return
	}
	contents := buffer.contents(&focused.text)
	defer delete(contents)
	remaining := contents
	y := MARGIN
	fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	row := 0
	for line in strings.split_lines_iterator(&remaining) {
		defer row += 1
		if focused.kind == .Picker {
			if row == editor.picker_selected_index(&a.editor) {
				shell.draw_text(&a.shell, MARGIN, y, ">", fg)
			}
			shell.draw_text(&a.shell, MARGIN + 2 * shell.CELL_SIZE, y, line, fg)
		} else if focused.highlight_active {
			line_start := int(uintptr(raw_data(line)) - uintptr(raw_data(contents)))
			draw_highlighted_line(a, focused, line, line_start, y, fg)
		} else {
			shell.draw_text(&a.shell, MARGIN, y, line, fg)
		}
		y += shell.CELL_SIZE + 2
	}
}

// Draws `line` as runs of equal highlight color; unhighlighted bytes use the chrome foreground.
@(private)
draw_highlighted_line :: proc(a: ^App, b: ^model.Buffer, line: string, line_start: int, y: f32, fallback: shell.Color) {
	run_start := 0
	run_color, run_has_color := editor.highlight_color_at(&a.editor, b, line_start)
	for i in 1 ..= len(line) {
		color: u32
		has_color: bool
		if i < len(line) {
			color, has_color = editor.highlight_color_at(&a.editor, b, line_start + i)
			if color == run_color && has_color == run_has_color {
				continue
			}
		}
		x := MARGIN + f32(run_start) * shell.CELL_SIZE
		if run_has_color {
			shell.draw_text_colored(&a.shell, x, y, line[run_start:i], run_color)
		} else {
			shell.draw_text(&a.shell, x, y, line[run_start:i], fallback)
		}
		run_start = i
		run_color, run_has_color = color, has_color
	}
}

// Grammar install directory, mirroring the Rust editor: `VOLT_GRAMMAR_DIR`, else
// `%LOCALAPPDATA%\volt\grammars`. Caller owns the result.
default_grammar_dir :: proc() -> string {
	if override, found := os.lookup_env("VOLT_GRAMMAR_DIR", context.allocator); found && override != "" {
		return override
	}
	if local, found := os.lookup_env("LOCALAPPDATA", context.allocator); found && local != "" {
		defer delete(local)
		return strings.join({local, "volt", "grammars"}, "/")
	}
	return strings.clone("")
}

@(private)
sibling_path :: proc(name: string) -> string {
	dir, err := os.get_executable_directory(context.allocator)
	if err != nil {
		return strings.clone(name)
	}
	defer delete(dir)
	path, _ := os.join_path({dir, name}, context.allocator)
	return path
}

// A theme colour exported by the User Library, or `fallback` without one.
theme_color :: proc(a: ^App, token: string, fallback: shell.Color) -> shell.Color {
	if rgba, ok := host.theme_color(&a.user, token); ok {
		return shell.color_from_rgba(rgba)
	}
	return fallback
}

// Renders the exported statusline segments as left- and right-aligned text.
// Caller owns both strings.
statusline_text :: proc(a: ^App, allocator := context.allocator) -> (left, right: string) {
	left_builder := strings.builder_make(allocator)
	right_builder := strings.builder_make(allocator)
	for segment in sdk.chrome_statusline(a.user.chrome) {
		text := segment_text(a, segment)
		defer delete(text)
		out := &left_builder if segment.align == .Left else &right_builder
		if strings.builder_len(out^) > 0 {
			strings.write_byte(out, ' ')
		}
		strings.write_string(out, text)
	}
	return strings.to_string(left_builder), strings.to_string(right_builder)
}

@(private)
segment_text :: proc(a: ^App, segment: sdk.Statusline_Segment) -> string {
	focused := editor.focused_buffer(&a.editor)
	switch segment.kind {
	case .Text:
		return strings.clone(string(segment.text))
	case .Mode:
		switch editor.mode(&a.editor) {
		case .Normal:
			return strings.clone("NORMAL")
		case .Insert:
			return strings.clone("INSERT")
		case .Visual:
			return strings.clone("VISUAL")
		}
	case .Buffer_Name:
		if focused != nil {
			return strings.clone(focused.name)
		}
	case .Cursor_Position:
		if line, col, ok := editor.cursor(&a.editor); ok {
			return fmt.aprintf("%d:%d", line + 1, col + 1)
		}
	}
	return strings.clone("")
}

@(private)
draw_statusline :: proc(a: ^App) {
	left, right := statusline_text(a)
	defer delete(left)
	defer delete(right)
	width, height := shell.output_size(&a.shell)
	bar_height := shell.CELL_SIZE + 4
	y := height - bar_height
	shell.fill_rect(
		&a.shell,
		0,
		y,
		width,
		bar_height,
		theme_color(a, "ui.statusline.background", shell.DEFAULT_BACKGROUND),
	)
	fg := theme_color(a, "ui.statusline.foreground", shell.DEFAULT_FOREGROUND)
	shell.draw_text(&a.shell, MARGIN, y + 2, left, fg)
	right_x := width - MARGIN - f32(len(right)) * shell.CELL_SIZE
	shell.draw_text(&a.shell, right_x, y + 2, right, fg)
}
