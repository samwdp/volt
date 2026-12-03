package editor

import "libs:buffer"
import "libs:model"

HELP_BUFFER_NAME :: "*help*"
HELP_DOCS_URL :: "https://samwdp.github.io/volt-docs/"
HELP_SEARCH_URL :: "https://samwdp.github.io/volt-docs/search?q="

HELP_TEXT :: `Volt help

Docs:   ` + HELP_DOCS_URL + `
Search: ` + HELP_SEARCH_URL + `<question>

Commands: ctrl+p opens the command picker.
Escape closes this popup.`

// help: shows the docs entry points in the Popup. The Buffer is created once and reused.
open_help :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	id := model.NO_BUFFER
	for &b in workspace.buffers {
		if b.kind == .Help {
			id = b.id
			break
		}
	}
	if id == model.NO_BUFFER {
		id = model.create_buffer(&e.model, workspace, HELP_BUFFER_NAME, .Help)
		buffer.load(&model.find_buffer(workspace, id).text, HELP_TEXT)
		buffer.set_cursor(&model.find_buffer(workspace, id).text, 0)
	}
	return model.open_popup(&e.model, workspace, "help", id, .Help)
}

// Closes the focused docked Popup when a command asks (Escape never calls this — popup is sticky).
close_popup_focused :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || !model.popup_focused(workspace) {
		return
	}
	model.close_popup(workspace)
}
