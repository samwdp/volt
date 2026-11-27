// Package app wires the shell and the editor into the one production run loop.
// Both the volt executable and the Play harness drive this package.
package app

import "core:strings"
import "libs:buffer"
import "libs:editor"
import "libs:input"
import "libs:shell"

MARGIN :: f32(8)

App :: struct {
	shell:  shell.Shell,
	editor: editor.Editor,
}

open :: proc(options := shell.DEFAULT_OPTIONS) -> (a: App, ok: bool) {
	a.shell = shell.open(options) or_return
	editor.init(&a.editor)
	return a, true
}

close :: proc(a: ^App) -> bool {
	editor.destroy(&a.editor)
	return shell.close(&a.shell)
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
