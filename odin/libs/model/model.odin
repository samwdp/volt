// Package model is the EditorModel: Window -> Workspace -> Pane/Popup -> Buffer.
// Popup is a Minor Mode: the overlay above the Panes that holds a Command Stream, a picker or a terminal.
package model

import "base:runtime"
import "core:strings"
import "libs:buffer"

Buffer_Id :: distinct int
Workspace_Id :: distinct int

NO_BUFFER :: Buffer_Id(0)

Buffer_Kind :: enum {
	Scratch,
	File,
	Command_Stream,
	Picker,
	Terminal,
	// An oil listing of the directory at path: one entry per line, directories end in /.
	Directory,
	Git_Status,
	// A root Agent Client Protocol transcript. ACP Subagents render inside this Buffer.
	Acp,
	// The read-only help text shown in the Popup by the help command.
	Help,
}

Git_Fringe_Kind :: enum {
	None,
	Added,
	Modified,
	Removed,
}

// A highlighted byte range [start, end) and its theme token (a view into User Library memory).
Highlight_Span :: struct {
	start: int,
	end:   int,
	token: string,
}

Buffer :: struct {
	id:               Buffer_Id,
	name:             string,
	kind:             Buffer_Kind,
	// Backing file for a File Buffer; empty otherwise.
	path:             string,
	text:             buffer.Buffer,
	// Id of the grammar-backed language registered for this Buffer's path; empty when none.
	language:         string,
	// True once the language grammar parsed this Buffer and `highlights` reflects its text.
	highlight_active: bool,
	highlights:       [dynamic]Highlight_Span,
	// Hash of the text `highlights` was computed from.
	highlight_hash:   u64,
	// Per-line git fringe vs HEAD; empty when the Buffer is not a Project Workspace File.
	fringe:           [dynamic]Git_Fringe_Kind,
}

Pane :: struct {
	buffer: Buffer_Id,
}

// How a Workspace's Panes are laid out once it has been split.
Split_Orientation :: enum {
	None,
	// Panes stacked top to bottom.
	Horizontal,
	// Panes side by side.
	Vertical,
}

// What the Popup Minor Mode is showing.
Popup_Kind :: enum {
	Command_Stream,
	Picker,
	Terminal,
	Help,
}

// Overlay above the Panes. Focused while a Command Stream, picker or terminal is showing.
Popup :: struct {
	open:    bool,
	kind:    Popup_Kind,
	focused: bool,
	title:   string,
	buffer:  Buffer_Id,
}

Workspace :: struct {
	id:          Workspace_Id,
	name:        string,
	// The Default Workspace has no project root and is not a Project Workspace.
	is_default:  bool,
	// Normalized project root of a Project Workspace; empty for the Default Workspace.
	root:        string,
	buffers:     [dynamic]Buffer,
	panes:       [dynamic]Pane,
	active_pane: int,
	split:       Split_Orientation,
	next_buffer: Buffer_Id,
	popup:       Popup,
}

Window :: struct {
	workspaces:       [dynamic]Workspace,
	active_workspace: int,
}

EditorModel :: struct {
	window:         Window,
	next_workspace: Workspace_Id,
	allocator:      runtime.Allocator,
}

// Builds a Window holding the Default Workspace with one empty Pane.
init :: proc(m: ^EditorModel, allocator := context.allocator) {
	m^ = {
		allocator      = allocator,
		next_workspace = 1,
	}
	m.window.workspaces.allocator = allocator
	append(&m.window.workspaces, make_workspace(m, "default", true))
}

destroy :: proc(m: ^EditorModel) {
	for &workspace in m.window.workspaces {
		destroy_workspace(m, &workspace)
	}
	delete(m.window.workspaces)
	m^ = {}
}

// Removes the Project Workspace at `index` and frees it. The Default Workspace stays. The active
// Workspace stays active when another one closes; closing the active one activates the Workspace
// that took its place in Dock order (the previous one at the end).
close_workspace :: proc(m: ^EditorModel, index: int) -> bool {
	if index < 0 || index >= len(m.window.workspaces) || m.window.workspaces[index].is_default {
		return false
	}
	destroy_workspace(m, &m.window.workspaces[index])
	ordered_remove(&m.window.workspaces, index)
	switch {
	case index < m.window.active_workspace:
		m.window.active_workspace -= 1
	case index == m.window.active_workspace:
		m.window.active_workspace = min(index, len(m.window.workspaces) - 1)
	}
	return true
}

@(private)
destroy_workspace :: proc(m: ^EditorModel, workspace: ^Workspace) {
	for &b in workspace.buffers {
		buffer.destroy(&b.text)
		delete(b.name, m.allocator)
		delete(b.path, m.allocator)
		delete(b.highlights)
		delete(b.fringe)
	}
	delete(workspace.buffers)
	delete(workspace.panes)
	delete(workspace.name, m.allocator)
	delete(workspace.root, m.allocator)
	if len(workspace.popup.title) > 0 {
		delete(workspace.popup.title, m.allocator)
	}
}

active_workspace :: proc(m: ^EditorModel) -> ^Workspace {
	if m.window.active_workspace >= len(m.window.workspaces) {
		return nil
	}
	return &m.window.workspaces[m.window.active_workspace]
}

active_pane :: proc(w: ^Workspace) -> ^Pane {
	if w.active_pane >= len(w.panes) {
		return nil
	}
	return &w.panes[w.active_pane]
}

create_buffer :: proc(
	m: ^EditorModel,
	w: ^Workspace,
	name: string,
	kind: Buffer_Kind,
) -> Buffer_Id {
	w.next_buffer += 1
	b := Buffer {
		id   = w.next_buffer,
		name = strings.clone(name, m.allocator),
		kind = kind,
	}
	buffer.init(&b.text, m.allocator)
	b.fringe.allocator = m.allocator
	append(&w.buffers, b)
	return b.id
}

// Finds the File Buffer backed by `path`, or nil.
find_file_buffer :: proc(w: ^Workspace, path: string) -> ^Buffer {
	for &b in w.buffers {
		if b.kind == .File && b.path == path {
			return &b
		}
	}
	return nil
}

// Opens `id` in the Popup and focuses it. The Pane underneath stays as it was.
open_popup :: proc(
	m: ^EditorModel,
	w: ^Workspace,
	title: string,
	id: Buffer_Id,
	kind := Popup_Kind.Command_Stream,
) -> bool {
	if w == nil || find_buffer(w, id) == nil {
		return false
	}
	if len(w.popup.title) > 0 {
		delete(w.popup.title, m.allocator)
	}
	w.popup = {
		open    = true,
		kind    = kind,
		focused = true,
		title   = strings.clone(title, m.allocator),
		buffer  = id,
	}
	return true
}

popup_focused :: proc(w: ^Workspace) -> bool {
	return w != nil && w.popup.open && w.popup.focused
}

// Closes the Popup; focus returns to the active Pane. The Popup's Buffer stays in the Workspace.
close_popup :: proc(w: ^Workspace) {
	if w == nil {
		return
	}
	w.popup.open = false
	w.popup.focused = false
}

// Shows the buffer in the workspace's active Pane.
focus_buffer :: proc(w: ^Workspace, id: Buffer_Id) -> bool {
	pane := active_pane(w)
	if pane == nil || find_buffer(w, id) == nil {
		return false
	}
	pane.buffer = id
	return true
}

find_buffer :: proc(w: ^Workspace, id: Buffer_Id) -> ^Buffer {
	for &b in w.buffers {
		if b.id == id {
			return &b
		}
	}
	return nil
}

// The Buffer shown in the focused Popup, or else the active Pane of the active Workspace.
focused_buffer :: proc(m: ^EditorModel) -> ^Buffer {
	w := active_workspace(m)
	if w == nil {
		return nil
	}
	if w.popup.open && w.popup.focused {
		return find_buffer(w, w.popup.buffer)
	}
	pane := active_pane(w)
	if pane == nil || pane.buffer == NO_BUFFER {
		return nil
	}
	return find_buffer(w, pane.buffer)
}

@(private)
make_workspace :: proc(m: ^EditorModel, name: string, is_default: bool) -> Workspace {
	w := Workspace {
		id          = m.next_workspace,
		name        = strings.clone(name, m.allocator),
		is_default  = is_default,
		next_buffer = NO_BUFFER,
	}
	m.next_workspace += 1
	w.buffers.allocator = m.allocator
	w.panes.allocator = m.allocator
	append(&w.panes, Pane{})
	return w
}
