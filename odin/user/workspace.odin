package user

import "user:sdk"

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
	{"workspace.search", "Search lines of the active Project Workspace files", "workspace_search"},
	{"workspace.save", "Save every modified File Buffer of the active Workspace", "workspace_save"},
	{"workspace.mark", "Add the active Project Workspace root to the Mark List", "workspace_mark"},
	{"workspace.unmark", "Remove the active Project Workspace root from the Mark List", "workspace_unmark"},
	{"workspace.marks", "Pick a marked Project Workspace", "workspace_marks"},
	{"workspace.marked-1", "Open the Project Workspace in Mark List slot 1", "workspace_marked_1"},
	{"workspace.marked-2", "Open the Project Workspace in Mark List slot 2", "workspace_marked_2"},
	{"workspace.marked-3", "Open the Project Workspace in Mark List slot 3", "workspace_marked_3"},
	{"workspace.marked-4", "Open the Project Workspace in Mark List slot 4", "workspace_marked_4"},
	{"workspace.window-left", "Focus the Pane to the left, else the Workspace Dock", "workspace_window_left"},
	{"workspace.window-right", "Focus the Pane to the right, else the ACP Dock", "workspace_window_right"},
	{"workspace.window-up", "Focus the Pane above", "workspace_window_up"},
	{"workspace.window-down", "Focus the Pane below", "workspace_window_down"},
}

@(private)
workspace_key_bindings := [?]sdk.Key_Binding {
	{chord = "g t", command = "workspace.next", scope = .Workspace, vim_mode = .Normal},
	{chord = "g T", command = "workspace.previous", scope = .Workspace, vim_mode = .Normal},
	{chord = "g x", command = "workspace.close", scope = .Workspace, vim_mode = .Normal},
	{chord = "ctrl+.", command = "workspace.list-files", scope = .Global, vim_mode = .Any},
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
