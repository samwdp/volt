// Package app wires the shell and the editor into the one production run loop.
// Both the volt executable and the Play harness drive this package.
package app

import "core:fmt"
import "core:strings"
import "libs:buffer"
import "libs:editor"
import "libs:host"
import "libs:input"
import "libs:shell"
import "user:sdk"

MARGIN :: f32(8)

// Emitted once the User Library packages are activated.
USER_LOADED_HOOK :: "user.loaded"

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
open :: proc(options := shell.DEFAULT_OPTIONS, user_library := "") -> (a: App, err: Open_Error) {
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
		editor.emit_hook(&a.editor, USER_LOADED_HOOK)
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
	for line in strings.split_lines_iterator(&remaining) {
		shell.draw_text(&a.shell, MARGIN, y, line, theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND))
		y += shell.CELL_SIZE + 2
	}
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