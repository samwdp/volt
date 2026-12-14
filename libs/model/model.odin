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
	// A Rex-server terminal block streamed into Volt (requires Rex installed).
	Rex,
	// An oil listing of the directory at path: one entry per line, directories end in /.
	Directory,
	Git_Status,
	// DAP Debug Layout side panes (Breakpoints / Locals+Expressions).
	Dap_Breakpoints,
	Dap_Locals,
	// A root Agent Client Protocol transcript. ACP Subagents render inside this Buffer.
	Acp,
	// The read-only help text shown in the Popup by the help command.
	Help,
	// A web page: its header (URL, title) is text; the page itself is a WebView over the Pane.
	Browser,
	// Raster or SVG image: painted centered in the Pane (SVG source mode is plain text).
	Image,
	// PDF stub Buffer: path + open-externally hint; page preview later (pdftocairo).
	Pdf,
}

Image_Format :: enum u8 {
	None,
	Raster,
	Svg,
}

Image_Mode :: enum u8 {
	Rendered,
	Source,
}

Git_Fringe_Kind :: enum {
	None,
	Added,
	Modified,
	Removed,
}

// A highlighted byte range [start, end) and its theme token (a view into User Library memory).
// `capture` is the raw tree-sitter capture name (no leading `@`); empty for non-syntax spans.
// `pattern_index` is the highlight-query pattern that produced the span; equal-width ties keep
// higher indices (later / more specific patterns such as JSX `@tag.attribute` over ECMA
// `@variable.member`) so attribute colors stay stable across a prop list.
Highlight_Span :: struct {
	start:         int,
	end:           int,
	token:         string,
	capture:       string,
	pattern_index: u16,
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
	// `text.edit_gen` when `highlights` was last built.
	highlight_gen:    u64,
	// Per-line git fringe vs HEAD; empty when the Buffer is not a Project Workspace File.
	fringe:           [dynamic]Git_Fringe_Kind,
	// `text.edit_gen` when `fringe` was last built.
	fringe_gen:       u64,
	// The file's text at git HEAD (owned), fetched once and reused for every fringe rebuild;
	// `git_head_known` false means not fetched yet, `git_head_tracked` false means not in HEAD.
	git_head:         string,
	git_head_known:   bool,
	git_head_tracked: bool,
	// Bracket nesting for rainbow parens: (offset, depth) of every bracket outside strings and
	// comments, sorted by offset; rebuilt when `text.edit_gen` passes `paren_gen`.
	paren_depths:     [dynamic][2]int,
	paren_gen:        u64,
	paren_valid:      bool,
	// First visible buffer line; kept within `scrolloff` of the cursor by the editor viewport.
	scroll_line:      int,
	// Soft wrap for Scratch/File/Help by default; Picker/Terminal/Directory stay false.
	line_wrap:        bool,
	// File Buffer read from a CRLF file: text holds `\n`, saving writes `\r\n` back.
	crlf:             bool,
	// `text.edit_gen` when the File Buffer last matched its file (load or save).
	saved_gen:        u64,
	// Directory Buffer: the listing as loaded (owned); saving applies the edit against it.
	listing:          string,
	// Directory Buffer: dot entries are listed, and the row order.
	oil_hidden:       bool,
	oil_sort:         Oil_Sort,
	// Image Buffer viewer state (ignored for other kinds).
	image_format:     Image_Format,
	image_mode:       Image_Mode,
	image_zoom:       f32,
	image_w:          int,
	image_h:          int,
	// Pdf Buffer: 1-based page cursor for future preview (stubs bump this today).
	pdf_page:         int,
	pdf_page_count:   int,
	// Package that created this Buffer through the Plugin SDK Host_Api (owned); empty otherwise.
	plugin:           string,
	// Panel the owning package shows under this Buffer while focused (owned); hidden when empty.
	panel_title:      string,
	panel_text:       string,
}

// Row order of an oil listing; directories always come first.
Oil_Sort :: enum u8 {
	Name,
	Name_Desc,
	// Most recently modified first: what you just touched is at the top.
	Recent,
}

// A File Buffer with edits not yet written to its file, or a Directory Buffer with edits not yet
// applied.
buffer_dirty :: proc(b: ^Buffer) -> bool {
	return b != nil && (b.kind == .File || b.kind == .Directory) && b.text.edit_gen != b.saved_gen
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
// `buffers` holds hosted Buffers (Rust Popup::buffers); `buffer` is the active one.
// Picker overlays set `buffer` to the picker without clearing `buffers`.
Popup :: struct {
	open:    bool,
	kind:    Popup_Kind,
	focused: bool,
	title:   string,
	buffer:  Buffer_Id,
	buffers: [dynamic]Buffer_Id,
}

Workspace :: struct {
	id:          Workspace_Id,
	name:        string,
	// The Default Workspace has no project root and is not a Project Workspace.
	is_default:  bool,
	// Normalized project root of a Project Workspace; empty for the Default Workspace.
	root:        string,
	// Rex session id for this Workspace (one named session per Workspace). Empty until bound.
	rex_session_id: string,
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
destroy_buffer :: proc(m: ^EditorModel, b: ^Buffer) {
	buffer.destroy(&b.text)
	delete(b.name, m.allocator)
	delete(b.path, m.allocator)
	delete(b.highlights)
	delete(b.fringe)
	delete(b.git_head, m.allocator)
	delete(b.paren_depths)
	delete(b.listing, m.allocator)
	delete(b.plugin, m.allocator)
	delete(b.panel_title, m.allocator)
	delete(b.panel_text, m.allocator)
}

// Removes Buffer `id` from `w` and frees it. Panes showing it switch to `fallback`; a Popup showing
// it closes. Pointers into `w.buffers` are invalid afterwards. False for an unknown id.
remove_buffer :: proc(m: ^EditorModel, w: ^Workspace, id: Buffer_Id, fallback: Buffer_Id) -> bool {
	if w == nil {
		return false
	}
	for &b, i in w.buffers {
		if b.id != id {
			continue
		}
		destroy_buffer(m, &b)
		ordered_remove(&w.buffers, i)
		for &pane in w.panes {
			if pane.buffer == id {
				pane.buffer = fallback
			}
		}
		popup_remove_buffer(w, id)
		return true
	}
	return false
}

@(private)
destroy_workspace :: proc(m: ^EditorModel, workspace: ^Workspace) {
	for &b in workspace.buffers {
		destroy_buffer(m, &b)
	}
	delete(workspace.buffers)
	delete(workspace.panes)
	delete(workspace.name, m.allocator)
	delete(workspace.root, m.allocator)
	delete(workspace.rex_session_id, m.allocator)
	if len(workspace.popup.title) > 0 {
		delete(workspace.popup.title, m.allocator)
	}
	delete(workspace.popup.buffers)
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
		id        = w.next_buffer,
		name      = strings.clone(name, m.allocator),
		kind      = kind,
		line_wrap = default_line_wrap(kind),
	}
	buffer.init(&b.text, m.allocator)
	b.fringe.allocator = m.allocator
	append(&w.buffers, b)
	return b.id
}

@(private)
default_line_wrap :: proc(kind: Buffer_Kind) -> bool {
	#partial switch kind {
	case .Scratch, .File, .Help:
		return true
	}
	return false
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

// Finds a path-backed Buffer (File, Image, or Pdf), or nil.
find_path_buffer :: proc(w: ^Workspace, path: string) -> ^Buffer {
	for &b in w.buffers {
		if (b.kind == .File || b.kind == .Image || b.kind == .Pdf) && b.path == path {
			return &b
		}
	}
	return nil
}

// Opens `id` in the Popup and focuses it. Non-picker kinds append to the hosted list
// (Rust `open_popup_buffer`); Picker only claims focus/active without wiping hosts.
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
	ensure_popup_buffers(w, m.allocator)
	if len(w.popup.title) > 0 {
		delete(w.popup.title, m.allocator)
	}
	w.popup.open = true
	w.popup.kind = kind
	w.popup.focused = true
	w.popup.title = strings.clone(title, m.allocator)
	w.popup.buffer = id
	if kind != .Picker {
		popup_add_buffer(w, id)
	}
	return true
}

popup_focused :: proc(w: ^Workspace) -> bool {
	return w != nil && w.popup.open && w.popup.focused
}

// Closes the Popup overlay; hosted Buffers stay in the list for toggle-restore.
close_popup :: proc(w: ^Workspace) {
	if w == nil {
		return
	}
	w.popup.open = false
	w.popup.focused = false
}

// Cycles the active Popup Buffer. False when the Popup is closed or has no hosts.
cycle_popup_buffer :: proc(w: ^Workspace, forward: bool) -> bool {
	if w == nil || !w.popup.open || len(w.popup.buffers) == 0 {
		return false
	}
	n := len(w.popup.buffers)
	cur := 0
	for id, i in w.popup.buffers {
		if id == w.popup.buffer {
			cur = i
			break
		}
	}
	next := (cur + 1) % n if forward else (cur + n - 1) % n
	w.popup.buffer = w.popup.buffers[next]
	if b := find_buffer(w, w.popup.buffer); b != nil {
		w.popup.kind = popup_kind_for_buffer(b.kind)
	}
	return true
}

@(private)
ensure_popup_buffers :: proc(w: ^Workspace, allocator: runtime.Allocator) {
	if w.popup.buffers.allocator.procedure == nil {
		w.popup.buffers.allocator = allocator
	}
}

@(private)
popup_add_buffer :: proc(w: ^Workspace, id: Buffer_Id) {
	for existing in w.popup.buffers {
		if existing == id {
			return
		}
	}
	append(&w.popup.buffers, id)
}

@(private)
popup_remove_buffer :: proc(w: ^Workspace, id: Buffer_Id) {
	for existing, i in w.popup.buffers {
		if existing != id {
			continue
		}
		ordered_remove(&w.popup.buffers, i)
		if w.popup.buffer == id {
			if len(w.popup.buffers) == 0 {
				w.popup.open = false
				w.popup.focused = false
				w.popup.buffer = NO_BUFFER
			} else {
				idx := min(i, len(w.popup.buffers) - 1)
				w.popup.buffer = w.popup.buffers[idx]
				if b := find_buffer(w, w.popup.buffer); b != nil {
					w.popup.kind = popup_kind_for_buffer(b.kind)
				}
			}
		}
		return
	}
	if w.popup.buffer == id {
		w.popup.open = false
		w.popup.focused = false
		w.popup.buffer = NO_BUFFER
	}
}

popup_kind_for_buffer :: proc(kind: Buffer_Kind) -> Popup_Kind {
	#partial switch kind {
	case .Terminal, .Rex:
		return .Terminal
	case .Help:
		return .Help
	case .Picker:
		return .Picker
	}
	return .Command_Stream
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
	w.popup.buffers.allocator = m.allocator
	append(&w.panes, Pane{})
	return w
}
