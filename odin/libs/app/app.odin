// Package app wires the shell and the editor into the one production run loop.
// Both the volt executable and the Play harness drive this package.
package app

import "core:os"
import "core:strings"
import "libs:buffer"
import "libs:editor"
import "libs:host"
import "libs:input"
import "libs:model"
import "libs:shell"

MARGIN :: f32(8)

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
	if len(a.user.languages) > 0 {
		runtime_path := sibling_path(TREE_SITTER_RUNTIME)
		defer delete(runtime_path)
		grammars := grammar_dir != "" ? strings.clone(grammar_dir) : default_grammar_dir()
		defer delete(grammars)
		editor.set_syntax(&a.editor, runtime_path, grammars, a.user.languages, a.user.themes)
	}
	return a, nil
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
	for event in events {
		editor.handle_input(&a.editor, event)
	}
	editor.poll_streams(&a.editor)

	shell.begin_frame(&a.shell)
	draw_focused_buffer(a)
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
	for line in strings.split_lines_iterator(&remaining) {
		if focused.highlight_active {
			line_start := int(uintptr(raw_data(line)) - uintptr(raw_data(contents)))
			draw_highlighted_line(a, focused, line, line_start, y)
		} else {
			shell.draw_text(&a.shell, MARGIN, y, line)
		}
		y += shell.CELL_SIZE + 2
	}
}

// Draws `line` as runs of equal highlight color; unhighlighted bytes use the default text color.
@(private)
draw_highlighted_line :: proc(a: ^App, b: ^model.Buffer, line: string, line_start: int, y: f32) {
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
			shell.draw_text(&a.shell, x, y, line[run_start:i])
		}
		run_start = i
		run_color, run_has_color = color, has_color
	}
}

TREE_SITTER_RUNTIME :: "tree-sitter.dll"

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
