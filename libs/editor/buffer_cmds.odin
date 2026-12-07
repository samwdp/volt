package editor

import "core:fmt"
import "core:strings"
import "libs:editor/nerd_font_symbols"
import "libs:model"
import "libs:process"

UNSAVED_CLOSE_FMT :: "%s has unsaved changes: save it, or close again to discard them"
UNSAVED_QUIT_FMT :: "%d buffer(s) have unsaved changes: save them, or close the window again to quit"

// Buffer and Popup commands: `buffer.close`, `buffer.close-picker`, `buffer.toggle_line_wrap`,
// `popup.toggle` and the icon symbol picker (search → clipboard).

// buffer.toggle_line_wrap: flips soft wrap on the focused Buffer.
@(private)
toggle_line_wrap :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	focused.line_wrap = !focused.line_wrap
	ensure_cursor_visible(e, focused)
}

// Every Buffer kind is closable (Rust buffer.close closes the active Buffer).
@(private)
buffer_closable :: proc(kind: model.Buffer_Kind) -> bool {
	_ = kind
	return true
}

// buffer.close: closes the focused Buffer of any kind.
@(private)
buffer_close :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	close_buffer_id(e, focused.id)
}

// Closes Buffer `id` of the active Workspace and frees it. Panes showing it fall back to the
// previous closable Buffer (else the next, else a fresh Scratch Buffer), and Vim returns to Normal
// mode. Pointers into the Workspace's Buffers are invalid afterwards.
close_buffer_id :: proc(e: ^Editor, id: model.Buffer_Id) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	closing := model.find_buffer(workspace, id)
	if closing == nil {
		return false
	}
	kind := closing.kind
	// Unsaved edits: the first close warns, closing the same Buffer again discards them.
	// The confirmation only covers the edits that were warned about.
	confirm := Buffer_Ref{workspace.id, id, closing.text.edit_gen}
	if model.buffer_dirty(closing) && e.close_confirm != confirm {
		e.close_confirm = confirm
		log_message(e, fmt.tprintf(UNSAVED_CLOSE_FMT, closing.name))
		return false
	}
	e.close_confirm = {}
	index := -1
	for &b, i in workspace.buffers {
		if b.id == id {
			index = i
			break
		}
	}
	fallback := model.NO_BUFFER
	for i := index - 1; i >= 0 && fallback == model.NO_BUFFER; i -= 1 {
		if workspace.buffers[i].id != id && workspace.buffers[i].kind != .Picker {
			fallback = workspace.buffers[i].id
		}
	}
	for i := index + 1; i < len(workspace.buffers) && fallback == model.NO_BUFFER; i += 1 {
		if workspace.buffers[i].id != id && workspace.buffers[i].kind != .Picker {
			fallback = workspace.buffers[i].id
		}
	}
	if fallback == model.NO_BUFFER {
		fallback = model.create_buffer(&e.model, workspace, SCRATCH_NAME, .Scratch)
	}
	if e.snippet.active && e.snippet.buffer == id {
		snippet_leave(e)
	}
	if e.multicursor.active && e.multicursor.buffer == id {
		multicursor_clear(e)
	}
	e.vim.mode = .Normal
	e.vim.replace_mode = false
	e.vim.visual_linewise = false
	e.vim.visual_block = false
	reset_vim_pending(e)
	if kind == .Picker && e.picker.open {
		// Drop picker UI state; the Buffer itself is removed below.
		clear_picker_rows(e)
		e.picker.open = false
		e.picker.restore_active = false
		delete(e.picker.restore_title)
		e.picker.restore_title = ""
	}
	// Kill the ConPTY when closing a live terminal Buffer (Rust close_terminal_buffer).
	if kind == .Terminal {
		close_terminal_session(e, workspace.id, id)
	}
	if kind == .Rex {
		close_rex_terminal_session(e, workspace.id, id)
	}
	if e.stream.open && e.stream.buffer == id {
		process.terminate(&e.processes, e.stream.process)
		e.stream = {}
	}
	// End the ACP agent session bound to this Buffer (Rust close_acp_buffer).
	if kind == .Acp {
		close_acp_buffer_session(e, workspace.id, id)
	}
	return model.remove_buffer(&e.model, workspace, id, fallback)
}

// Releases the ACP session for `buffer` if one is live, and fixes ACP Dock focus.
@(private)
close_acp_buffer_session :: proc(e: ^Editor, workspace: model.Workspace_Id, buffer: model.Buffer_Id) {
	index := -1
	for session, i in e.acp_sessions {
		if session.workspace == workspace && session.buffer == buffer {
			index = i
			break
		}
	}
	if index < 0 {
		return
	}
	acp_dock_forget_global(e, index)
	acp_session_release(e, &e.acp_sessions[index])
	ordered_remove(&e.acp_sessions, index)
	acp_dock_sync_active(e)
}

// popup.toggle: hides the open Popup, or shows the last Popup again. A picker Popup is not
// restored: its rows are gone once it closes. Hosted multi-buffer list is kept.
@(private)
popup_window_toggle :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	if workspace.popup.open {
		if e.picker.open {
			close_picker(e)
		} else {
			model.close_popup(workspace)
		}
		return
	}
	popup := workspace.popup
	if len(popup.buffers) == 0 {
		log_message(e, "no popup window to show")
		return
	}
	active := popup.buffer
	found := false
	for id in popup.buffers {
		if id == active && model.find_buffer(workspace, id) != nil {
			found = true
			break
		}
	}
	if !found {
		for id in popup.buffers {
			if model.find_buffer(workspace, id) != nil {
				active = id
				found = true
				break
			}
		}
	}
	if !found {
		log_message(e, "no popup window to show")
		return
	}
	workspace.popup.buffer = active
	if b := model.find_buffer(workspace, active); b != nil {
		workspace.popup.kind = model.popup_kind_for_buffer(b.kind)
	}
	workspace.popup.open = true
	workspace.popup.focused = true
}

// Whether the active Workspace's Popup is showing.
popup_open :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	return workspace != nil && workspace.popup.open
}

// Rust `popup.next` / `popup.previous`: picker rows when open, else cycle hosted Popup buffers.
@(private)
popup_cycle :: proc(e: ^Editor, forward: bool) {
	if e.picker.open {
		picker_move(e, 1 if forward else -1)
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil || !model.popup_focused(workspace) {
		return
	}
	_ = model.cycle_popup_buffer(workspace, forward)
}

@(private)
fill_icon_font_rows :: proc(e: ^Editor) {
	for symbol in nerd_font_symbols.ICON_SYMBOLS {
		// `glyph`/`name` are package constants — valid for the picker's life without cloning.
		label := picker_own_printf(
			e,
			"%s  (%s | %s)",
			symbol.name,
			nerd_font_symbols.icon_category_label(symbol.category),
			icon_codepoint_label(symbol.glyph),
		)
		append(&e.picker.items, Picker_Row{label = label, icon = symbol.glyph, path = symbol.glyph})
	}
}

@(private)
icon_codepoint_label :: proc(glyph: string) -> string {
	parts := make([dynamic]string, context.temp_allocator)
	for r in glyph {
		append(&parts, fmt.tprintf("U+%04X", r))
	}
	return strings.join(parts[:], " ", context.temp_allocator)
}
