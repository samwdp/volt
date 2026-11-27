// Package editor is the editor engine: it owns the EditorModel and turns input into edits.
package editor

import "libs:buffer"
import "libs:input"
import "libs:model"

SCRATCH_NAME :: "*scratch*"

Editor :: struct {
	model: model.EditorModel,
}

// Boots with the Default Workspace and a focused Scratch Buffer in its Pane.
init :: proc(e: ^Editor, allocator := context.allocator) {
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
	#partial switch ev in event {
	case input.Text:
		buffer.type_text(&focused.text, ev.text)
	case input.Chord:
		if ev.key == 'z' && ev.mods == {.Ctrl} {
			buffer.undo(&focused.text)
		}
	}
}

focused_buffer :: proc(e: ^Editor) -> ^model.Buffer {
	return model.focused_buffer(&e.model)
}

// True when the focused Buffer lives in the Default Workspace.
focus_in_default_workspace :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	return workspace != nil && workspace.is_default && model.focused_buffer(&e.model) != nil
}
