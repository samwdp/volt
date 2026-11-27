// Package editor is the editor engine: it owns the EditorModel and turns input into edits.
package editor

import "core:os"
import "core:path/filepath"
import "core:strings"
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
		} else if ev.key == 's' && ev.mods == {.Ctrl} {
			save_focused(e)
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

// Opens `path` into a File Buffer in the active Workspace and focuses it.
// An already-open path is refocused without reloading. False if the file cannot be read.
open_file :: proc(e: ^Editor, path: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if existing := model.find_file_buffer(workspace, path); existing != nil {
		return model.focus_buffer(workspace, existing.id)
	}
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return false
	}
	id := model.create_buffer(&e.model, workspace, filepath.base(path), .File)
	b := model.find_buffer(workspace, id)
	b.path = strings.clone(path, e.model.allocator)
	buffer.load(&b.text, string(data))
	return model.focus_buffer(workspace, id)
}

// Writes the focused File Buffer back to its path. False for non-File Buffers or write errors.
save_focused :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .File {
		return false
	}
	contents := buffer.contents(&focused.text, context.temp_allocator)
	return os.write_entire_file(focused.path, contents) == nil
}