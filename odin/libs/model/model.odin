// Package model is the EditorModel: Window -> Workspace -> Pane/Popup -> Buffer.
// Popup is the overlay that holds a Command Stream. Picker Minor Mode comes later.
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
}

Pane :: struct {
	buffer: Buffer_Id,
}

// Overlay above the Panes. Focused while a Command Stream is showing.
Popup :: struct {
	open:    bool,
	focused: bool,
	title:   string,
	buffer:  Buffer_Id,
}

Workspace :: struct {
	id:          Workspace_Id,
	name:        string,
	// The Default Workspace has no project root and is not a Project Workspace.
	is_default:  bool,
	buffers:     [dynamic]Buffer,
	panes:       [dynamic]Pane,
	active_pane: int,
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
		for &b in workspace.buffers {
			buffer.destroy(&b.text)
			delete(b.name, m.allocator)
			delete(b.path, m.allocator)
			delete(b.highlights)
		}
		delete(workspace.buffers)
		delete(workspace.panes)
		delete(workspace.name, m.allocator)
		if len(workspace.popup.title) > 0 {
			delete(workspace.popup.title, m.allocator)
		}
	}
	delete(m.window.workspaces)
	m^ = {}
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
open_popup :: proc(m: ^EditorModel, w: ^Workspace, title: string, id: Buffer_Id) -> bool {
	if w == nil || find_buffer(w, id) == nil {
		return false
	}
	if len(w.popup.title) > 0 {
		delete(w.popup.title, m.allocator)
	}
	w.popup = {
		open    = true,
		focused = true,
		title   = strings.clone(title, m.allocator),
		buffer  = id,
	}
	return true
}

popup_focused :: proc(w: ^Workspace) -> bool {
	return w != nil && w.popup.open && w.popup.focused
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
