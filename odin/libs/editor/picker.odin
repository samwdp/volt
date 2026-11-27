package editor

import "core:strings"
import "libs:buffer"
import "libs:model"

// What a picker lists and what selecting a row does.
Picker_Source :: enum {
	// Registered Plugin commands; selecting a row runs the command.
	Commands,
	// Scratch and File Buffers of the active Workspace; selecting a row focuses the Buffer.
	Buffers,
	// Open Workspaces in Workspace Dock order; selecting a row switches to it.
	Workspaces,
}

// One selectable row. `label` views User Library or model memory, valid while the picker is open.
Picker_Row :: struct {
	label:   string,
	// Command to run when selected (Commands source).
	command: string,
	// Buffer to focus when selected (Buffers source).
	buffer:  model.Buffer_Id,
	// Index of the Workspace to switch to (Workspaces source).
	workspace: int,
}

// Picker state. A picker lives in the Popup Minor Mode: its row labels are the lines of a
// Picker Buffer, so the Popup renders like any other Buffer.
Picker :: struct {
	open:     bool,
	source:   Picker_Source,
	rows:     [dynamic]Picker_Row,
	selected: int,
	buffer:   model.Buffer_Id,
}

PICKER_BUFFER_NAME :: "*picker*"

// Opens a picker of `source` in the Popup and focuses it with the first row selected.
open_picker :: proc(e: ^Editor, source: Picker_Source) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	clear(&e.picker.rows)
	title: string
	switch source {
	case .Commands:
		title = "commands"
		for cmd in e.commands {
			append(&e.picker.rows, Picker_Row{label = cmd.name, command = cmd.name})
		}
	case .Buffers:
		title = "buffers"
		for &b in workspace.buffers {
			if b.kind == .Scratch || b.kind == .File {
				append(&e.picker.rows, Picker_Row{label = b.name, buffer = b.id})
			}
		}
	case .Workspaces:
		title = "workspaces"
		for &w, i in e.model.window.workspaces {
			append(&e.picker.rows, Picker_Row{label = w.name, workspace = i})
		}
	}

	id := picker_buffer(e, workspace)
	text := picker_text(e.picker.rows[:])
	defer delete(text)
	picker_buf := model.find_buffer(workspace, id)
	buffer.load(&picker_buf.text, text)

	if !model.open_popup(&e.model, workspace, title, id, .Picker) {
		return false
	}
	e.picker.open = true
	e.picker.source = source
	e.picker.selected = 0
	e.picker.buffer = id
	sync_picker_cursor(e)
	return true
}

// Moves the selection by `delta` rows, stopping at the first and last row.
picker_move :: proc(e: ^Editor, delta: int) {
	if !e.picker.open || len(e.picker.rows) == 0 {
		return
	}
	e.picker.selected = clamp(e.picker.selected + delta, 0, len(e.picker.rows) - 1)
	sync_picker_cursor(e)
}

// Closes the picker without selecting; focus returns to the Pane underneath.
close_picker :: proc(e: ^Editor) {
	if !e.picker.open {
		return
	}
	model.close_popup(model.active_workspace(&e.model))
	clear(&e.picker.rows)
	e.picker.open = false
}

// Closes the picker and applies the selected row: runs its command or focuses its Buffer.
// False when nothing is selected.
select_picker_row :: proc(e: ^Editor) -> bool {
	row, ok := picker_selected_row(e)
	if !ok {
		return false
	}
	source := e.picker.source
	close_picker(e)
	switch source {
	case .Commands:
		return run_command(e, row.command)
	case .Buffers:
		return model.focus_buffer(model.active_workspace(&e.model), row.buffer)
	case .Workspaces:
		return model.switch_workspace(&e.model, row.workspace)
	}
	return false
}

picker_open :: proc(e: ^Editor) -> bool {
	return e.picker.open
}

picker_source :: proc(e: ^Editor) -> (Picker_Source, bool) {
	return e.picker.source, e.picker.open
}

picker_rows :: proc(e: ^Editor) -> []Picker_Row {
	return e.picker.rows[:]
}

picker_selected_row :: proc(e: ^Editor) -> (Picker_Row, bool) {
	if !e.picker.open || e.picker.selected >= len(e.picker.rows) {
		return {}, false
	}
	return e.picker.rows[e.picker.selected], true
}

picker_selected_index :: proc(e: ^Editor) -> int {
	return e.picker.selected
}

// The Workspace's Picker Buffer, created on first use and reused afterwards.
@(private)
picker_buffer :: proc(e: ^Editor, workspace: ^model.Workspace) -> model.Buffer_Id {
	for &b in workspace.buffers {
		if b.kind == .Picker {
			return b.id
		}
	}
	return model.create_buffer(&e.model, workspace, PICKER_BUFFER_NAME, .Picker)
}

// Row labels, one per line.
@(private)
picker_text :: proc(rows: []Picker_Row) -> string {
	b := strings.builder_make()
	for row, i in rows {
		if i > 0 {
			strings.write_byte(&b, '\n')
		}
		strings.write_string(&b, row.label)
	}
	return strings.to_string(b)
}

// Keeps the Picker Buffer's cursor on the selected row's line.
@(private)
sync_picker_cursor :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	b := model.find_buffer(workspace, e.picker.buffer)
	if b == nil {
		return
	}
	if offset := buffer.offset_of_line(&b.text, e.picker.selected); offset >= 0 {
		buffer.set_cursor(&b.text, offset)
	}
}
