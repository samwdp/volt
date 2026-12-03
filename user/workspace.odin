package user

import "sdk"

// The `workspace` Builtin Plugin: Project Workspace cycling and switching. Cycling visits Project
// Workspaces only; the Default Workspace has no root and is reached through the Workspace Dock or
// the switch picker. `Ctrl+.` lists git-visible files of the active Project Workspace.

@(private)
workspace_specs := [?]Command_Spec {
	{"workspace.next", "Switch to the next Project Workspace", "workspace_next"},
	{"workspace.previous", "Switch to the previous Project Workspace", "workspace_previous"},
	{"workspace.switch", "Pick an open Workspace to switch to", "workspace_switch"},
	{"workspace.close", "Close the active Project Workspace and its Owned Processes", "workspace_close"},
	{"workspace.list-files", "List git-visible files in the active Project Workspace", "workspace_list_files"},
	{"workspace.new", "Pick a discovered project to open as a Project Workspace", "workspace_new"},
	{"workspace.delete", "Close the focused Project Workspace, or pick one to close", "workspace_delete"},
	{"workspace.dashboard", "Pick a git worktree of the active Project Workspace", "workspace_dashboard"},
	{"workspace.clone", "Clone a remote repository (bare or full) into an oil directory", "workspace_clone"},
	{"workspace.worktree-remove", "Force-remove the selected git worktree from the dashboard picker", "workspace_worktree_remove"},
	{"workspace.search", "Search lines of the active Project Workspace files", "workspace_search"},
	{"workspace.save", "Save every modified File Buffer of the active Workspace", "workspace_save"},
	{"workspace.scratch", "Focus the Workspace Scratch Buffer, creating it if missing", "workspace_scratch"},
	{"workspace.mark", "Add the active Project Workspace root to the Mark List", "workspace_mark"},
	{"workspace.unmark", "Remove the active Project Workspace root from the Mark List", "workspace_unmark"},
	{"workspace.marks", "Pick a marked Project Workspace", "workspace_marks"},
	{"workspace.marked-1", "Open the Project Workspace in Mark List slot 1", "workspace_marked_1"},
	{"workspace.marked-2", "Open the Project Workspace in Mark List slot 2", "workspace_marked_2"},
	{"workspace.marked-3", "Open the Project Workspace in Mark List slot 3", "workspace_marked_3"},
	{"workspace.marked-4", "Open the Project Workspace in Mark List slot 4", "workspace_marked_4"},
	{"workspace.window-left", "Focus the Pane to the left, else the Workspace Dock", "workspace_window_left"},
	{"workspace.window-right", "Focus the Pane to the right, else the ACP Dock", "workspace_window_right"},
	{"workspace.window-up", "Focus the Pane above, or leave the Popup", "workspace_window_up"},
	{"workspace.window-down", "Focus the Pane below, or enter the open Popup", "workspace_window_down"},
}

@(private)
workspace_key_bindings := [?]sdk.Key_Binding {
	kb("workspace.next", .Workspace, .Normal, kc('g'), kc('t')),
	kb("workspace.previous", .Workspace, .Normal, kc('g'), kc('t', MOD_SHIFT)),
	kb("workspace.close", .Workspace, .Normal, kc('g'), kc('x')),
	kb("workspace.list-files", .Global, .Any, kc('.', MOD_CTRL)),
	// workspace.switch: delete the selected open Workspace (Rust picker extra).
	kb("workspace.delete", .Popup, .Any, kc('d', MOD_CTRL)),
}

@(private)
workspace_actions: [len(workspace_specs)]sdk.Action

@(private)
workspace_commands: [len(workspace_specs)]sdk.Command

@(private)
build_workspace_package :: proc "contextless" () -> sdk.Package {
	fill_commands(workspace_specs[:], workspace_commands[:], workspace_actions[:])
	return sdk.make_package(
		"workspace",
		"Builtin: Project Workspace cycling and switching",
		true,
		workspace_commands[:],
		workspace_key_bindings[:],
	)
}
