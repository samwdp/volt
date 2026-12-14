package editor

import "libs:model"

// The `pane` Builtin Plugin's operations on the active Workspace's Panes.

// Ordinary splits stay at two Panes. Debug Layout may use three (Breakpoints | editor | Locals).
MAX_PANES :: 3
MAX_USER_PANES :: 2

// Splits the active Pane: a new Pane showing the same Buffer is added and focused. With two
// Panes already open nothing changes (Debug Layout owns the third). False when no Pane was added.
pane_split :: proc(e: ^Editor, orientation: model.Split_Orientation) -> bool {
	workspace := model.active_workspace(&e.model)
	pane := model.active_pane(workspace) if workspace != nil else nil
	if pane == nil || len(workspace.panes) >= MAX_USER_PANES {
		return false
	}
	if e.debug.layout_active {
		log_message(e, "debug: pane splits blocked while the Debug Layout is active")
		return false
	}
	append(&workspace.panes, model.Pane{buffer = pane.buffer})
	workspace.active_pane = len(workspace.panes) - 1
	workspace.split = orientation
	return true
}

// Closes the active Pane; the previous one takes focus. The last Pane cannot be closed.
pane_close :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.panes) < 2 {
		return
	}
	ordered_remove(&workspace.panes, workspace.active_pane)
	workspace.active_pane = clamp(workspace.active_pane - 1, 0, len(workspace.panes) - 1)
	if len(workspace.panes) == 1 {
		workspace.split = .None
	}
}

// Swaps the active Pane with the next one (wrapping); focus stays on the same Buffer.
pane_switch :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.panes) < 2 {
		return
	}
	other := (workspace.active_pane + 1) % len(workspace.panes)
	workspace.panes[workspace.active_pane], workspace.panes[other] =
		workspace.panes[other], workspace.panes[workspace.active_pane]
	workspace.active_pane = other
}

// Moves focus to the next Pane (wrapping); the layout stays as it is.
pane_focus_next :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.panes) < 2 {
		return
	}
	focus_pane(e, (workspace.active_pane + 1) % len(workspace.panes))
}

pane_count :: proc(e: ^Editor) -> int {
	workspace := model.active_workspace(&e.model)
	return len(workspace.panes) if workspace != nil else 0
}

pane_active_index :: proc(e: ^Editor) -> int {
	workspace := model.active_workspace(&e.model)
	return workspace.active_pane if workspace != nil else 0
}

pane_split_orientation :: proc(e: ^Editor) -> model.Split_Orientation {
	workspace := model.active_workspace(&e.model)
	return workspace.split if workspace != nil else .None
}

golden_ratio_panes_enabled :: proc(e: ^Editor) -> bool {
	return e.golden_ratio_panes
}

golden_ratio_panes_toggle :: proc(e: ^Editor) {
	e.golden_ratio_panes = !e.golden_ratio_panes
	log_message(e, "golden-ratio panes: on" if e.golden_ratio_panes else "golden-ratio panes: off")
}

// Name of the Buffer shown in Pane `index` of the active Workspace; empty when out of range.
pane_buffer_name :: proc(e: ^Editor, index: int) -> string {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || index < 0 || index >= len(workspace.panes) {
		return ""
	}
	if b := model.find_buffer(workspace, workspace.panes[index].buffer); b != nil {
		return b.name
	}
	return ""
}
