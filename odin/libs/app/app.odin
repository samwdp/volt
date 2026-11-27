// Package app wires the shell and the editor into the one production run loop.
// Both the volt executable and the Play harness drive this package.
package app

import "core:strings"
import "libs:buffer"
import "libs:editor"
import "libs:host"
import "libs:input"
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
		shell.draw_text(&a.shell, MARGIN, y, line)
		y += shell.CELL_SIZE + 2
	}
}
