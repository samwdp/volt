package user

import "user:sdk"

// The `acp` Builtin Plugin owns ACP Dock and ACP Subagent navigation bindings.
@(private)
acp_specs := [?]Command_Spec {
	{"acp.dock.focus", "Focus the ACP Dock", "acp_dock_focus"},
	{"acp.dock.leave", "Return focus from the ACP Dock to its ACP Buffer", "acp_dock_leave"},
	{"acp.dock.next", "Focus the next root ACP Buffer", "acp_dock_next"},
	{"acp.dock.previous", "Focus the previous root ACP Buffer", "acp_dock_previous"},
	{"acp.subagent.next", "Select the next ACP Subagent region in the parent Buffer", "acp_subagent_next"},
	{"acp.subagent.previous", "Select the previous ACP Subagent region in the parent Buffer", "acp_subagent_previous"},
}

@(private)
acp_key_bindings := [?]sdk.Key_Binding {
	{chord = "ctrl+l", command = "acp.dock.focus", scope = .Workspace, vim_mode = .Normal},
	{chord = "ctrl+h", command = "acp.dock.leave", scope = .Acp_Dock, vim_mode = .Any},
	{chord = "escape", command = "acp.dock.leave", scope = .Acp_Dock, vim_mode = .Any},
	{chord = "j", command = "acp.dock.next", scope = .Acp_Dock, vim_mode = .Any},
	{chord = "k", command = "acp.dock.previous", scope = .Acp_Dock, vim_mode = .Any},
	{chord = "]", command = "acp.subagent.next", scope = .Workspace, vim_mode = .Normal},
	{chord = "[", command = "acp.subagent.previous", scope = .Workspace, vim_mode = .Normal},
}

@(private)
acp_actions: [len(acp_specs)]sdk.Action

@(private)
acp_commands: [len(acp_specs)]sdk.Command

@(private)
build_acp_package :: proc "contextless" () -> sdk.Package {
	fill_commands(acp_specs[:], acp_commands[:], acp_actions[:])
	return sdk.make_package(
		"acp",
		"Builtin: Agent Client Protocol Dock and ACP Subagent navigation",
		true,
		acp_commands[:],
		acp_key_bindings[:],
	)
}
