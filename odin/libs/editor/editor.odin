// Package editor is the editor engine: it owns the EditorModel and turns input into edits.
package editor

import "libs:buffer"
import "libs:input"
import "libs:model"

SCRATCH_NAME :: "*scratch*"

Editor :: struct {
	model:  model.EditorModel,
	vim:    Vim,
	keymap: []Binding,
}

// Boots with the Default Workspace and a focused Scratch Buffer in its Pane, in Normal mode.
init :: proc(e: ^Editor, allocator := context.allocator) {
	e^ = {
		keymap = DEFAULT_KEYMAP[:],
	}
	model.init(&e.model, allocator)
	workspace := model.active_workspace(&e.model)
	id := model.create_buffer(&e.model, workspace, SCRATCH_NAME, .Scratch)
	model.focus_buffer(workspace, id)
}

destroy :: proc(e: ^Editor) {
	model.destroy(&e.model)
}

handle_input :: proc(e: ^Editor, event: input.Event) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	switch ev in event {
	case input.Text:
		handle_text(e, &focused.text, ev.text)
	case input.Chord:
		handle_chord(e, &focused.text, ev)
	}
}

focused_buffer :: proc(e: ^Editor) -> ^model.Buffer {
	return model.focused_buffer(&e.model)
}

mode :: proc(e: ^Editor) -> Mode {
	return e.vim.mode
}

// Zero-based line and byte column of the cursor in the focused Buffer.
cursor :: proc(e: ^Editor) -> (line, col: int, ok: bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return 0, 0, false
	}
	line, col = buffer.line_col(&focused.text, focused.text.cursor)
	return line, col, true
}

// Byte range [start, end) of the Visual selection in the focused Buffer; ok is false outside Visual.
visual_selection :: proc(e: ^Editor) -> (start, end: int, ok: bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return 0, 0, false
	}
	return selection(e, &focused.text)
}

// True when the focused Buffer lives in the Default Workspace.
focus_in_default_workspace :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	return workspace != nil && workspace.is_default && model.focused_buffer(&e.model) != nil
}
