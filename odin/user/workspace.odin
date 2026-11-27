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
