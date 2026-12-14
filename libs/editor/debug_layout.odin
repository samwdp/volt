package editor

import "libs:model"

// Debug Layout: Breakpoints | editor | Locals (CONTEXT.md / Rust install_debug_layout).
// User pane splits stay capped at two; this path may open a third pane for Locals.

debug_install_layout :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.panes) == 0 {
		return false
	}
	if e.debug.layout_active {
		debug_refresh_surfaces(e)
		return true
	}

	editor_id := debug_layout_editor_buffer_id(e, workspace)
	if editor_id == model.NO_BUFFER {
		return false
	}
	bp := debug_ensure_surface(e, DEBUG_BREAKPOINTS_BUFFER, .Dap_Breakpoints)
	locals := debug_ensure_surface(e, DEBUG_LOCALS_BUFFER, .Dap_Locals)
	if bp == nil || locals == nil {
		return false
	}

	e.debug.layout_saved_count = len(workspace.panes)
	e.debug.layout_saved_active = workspace.active_pane
	e.debug.layout_saved_split = workspace.split
	for i in 0 ..< min(len(workspace.panes), MAX_PANES) {
		e.debug.layout_saved_buffers[i] = workspace.panes[i].buffer
	}
	e.debug.layout_created = 0

	// Ensure three panes; reuse existing ones first.
	for len(workspace.panes) < 3 {
		append(&workspace.panes, model.Pane{buffer = editor_id})
		e.debug.layout_created += 1
	}
	workspace.split = .Vertical
	workspace.panes[0].buffer = bp.id
	workspace.panes[1].buffer = editor_id
	workspace.panes[2].buffer = locals.id
	workspace.active_pane = 1
	_ = model.focus_buffer(workspace, editor_id)
	e.debug.layout_active = true
	debug_refresh_surfaces(e)
	return true
}

debug_teardown_layout :: proc(e: ^Editor) {
	if !e.debug.layout_active {
		return
	}
	workspace := model.active_workspace(&e.model)
	e.debug.layout_active = false
	if workspace == nil {
		e.debug.layout_created = 0
		return
	}
	// Drop panes we created for the layout (from the end).
	for e.debug.layout_created > 0 && len(workspace.panes) > 1 {
		pop(&workspace.panes)
		e.debug.layout_created -= 1
	}
	e.debug.layout_created = 0
	saved := e.debug.layout_saved_count
	if saved <= 0 {
		workspace.active_pane = 0
		workspace.split = .None if len(workspace.panes) < 2 else .Vertical
		return
	}
	for len(workspace.panes) < saved {
		append(&workspace.panes, model.Pane{buffer = e.debug.layout_saved_buffers[0]})
	}
	for len(workspace.panes) > saved {
		pop(&workspace.panes)
	}
	for i in 0 ..< saved {
		workspace.panes[i].buffer = e.debug.layout_saved_buffers[i]
	}
	workspace.active_pane = clamp(e.debug.layout_saved_active, 0, len(workspace.panes) - 1)
	workspace.split = e.debug.layout_saved_split if saved > 1 else .None
	if pane := model.active_pane(workspace); pane != nil {
		_ = model.focus_buffer(workspace, pane.buffer)
	}
}

@(private)
debug_layout_editor_buffer_id :: proc(e: ^Editor, workspace: ^model.Workspace) -> model.Buffer_Id {
	if pane := model.active_pane(workspace); pane != nil {
		if b := model.find_buffer(workspace, pane.buffer); b != nil && !debug_is_layout_side(b.kind) {
			return b.id
		}
	}
	for pane in workspace.panes {
		if b := model.find_buffer(workspace, pane.buffer); b != nil && !debug_is_layout_side(b.kind) {
			return b.id
		}
	}
	focused := model.focused_buffer(&e.model)
	if focused != nil && !debug_is_layout_side(focused.kind) {
		return focused.id
	}
	return model.NO_BUFFER
}

@(private)
debug_is_layout_side :: proc(kind: model.Buffer_Kind) -> bool {
	return kind == .Dap_Breakpoints || kind == .Dap_Locals
}

debug_layout_active :: proc(e: ^Editor) -> bool {
	return e.debug.layout_active
}

// Focuses the editor column of the Debug Layout so open_location does not clobber side panes.
debug_focus_editor_pane :: proc(e: ^Editor) {
	if !e.debug.layout_active {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	for pane, i in workspace.panes {
		if b := model.find_buffer(workspace, pane.buffer); b != nil && !debug_is_layout_side(b.kind) {
			workspace.active_pane = i
			return
		}
	}
}
