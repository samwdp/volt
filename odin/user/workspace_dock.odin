package user

import "user:sdk"

// The `workspace_dock` Builtin Plugin: the vertical list of open Workspaces. Focusing it enters
// the Workspace Dock Minor Mode, whose chords override the Workspace (Vim) bindings.

@(private)
workspace_dock_specs := [?]Command_Spec {
	{"workspace.dock.toggle", "Show or hide the Workspace Dock", "dock_toggle"},
	{"workspace.dock.focus", "Show the Workspace Dock and focus it", "dock_focus"},
	{"workspace.dock.leave", "Return focus from the Workspace Dock to the Workspace", "dock_leave"},
	{"workspace.dock.next", "Switch to the next Workspace in the Dock", "dock_next"},
	{"workspace.dock.previous", "Switch to the previous Workspace in the Dock", "dock_previous"},
}

@(private)
workspace_dock_key_bindings := [?]sdk.Key_Binding {
	{chord = "ctrl+h", command = "workspace.dock.focus", scope = .Workspace, vim_mode = .Normal},
	{chord = "j", command = "workspace.dock.next", scope = .Workspace_Dock, vim_mode = .Any},
	{chord = "k", command = "workspace.dock.previous", scope = .Workspace_Dock, vim_mode = .Any},
	{chord = "escape", command = "workspace.dock.leave", scope = .Workspace_Dock, vim_mode = .Any},
	{chord = "ctrl+l", command = "workspace.dock.leave", scope = .Workspace_Dock, vim_mode = .Any},
	{chord = "ctrl+d", command = "workspace.delete", scope = .Workspace_Dock, vim_mode = .Any},
}

@(private)
workspace_dock_actions: [len(workspace_dock_specs)]sdk.Action

@(private)
workspace_dock_commands: [len(workspace_dock_specs)]sdk.Command

@(private)
build_workspace_dock_package :: proc "contextless" () -> sdk.Package {
	fill_commands(workspace_dock_specs[:], workspace_dock_commands[:], workspace_dock_actions[:])
	return sdk.make_package(
		"workspace_dock",
		"Builtin: Workspace Dock Minor Mode",
		true,
		workspace_dock_commands[:],
		workspace_dock_key_bindings[:],
	)
}
