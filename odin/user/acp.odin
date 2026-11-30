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
	{"acp.subagent.toggle", "Toggle the selected ACP Subagent hunk between minimal and expanded", "acp_subagent_toggle"},
	{"acp.section.next", "Focus the next ACP Buffer section: Plan, Output, Input (ctrl+tab; ctrl+j walks down)", "acp_section_next"},
	{"acp.section.previous", "Focus the previous ACP Buffer section (ctrl+k walks up)", "acp_section_previous"},
	{"acp.dock.toggle", "Show or hide the ACP Dock", "acp_dock_toggle"},
	{"acp.new-session", "Start another ACP session with the last picked client", "acp_new_session"},
	{"acp.pick-client", "Pick an ACP client to start a session with", "acp_pick_client"},
	{"acp.pick-session", "Pick a saved ACP session from the focused agent (session/list)", "acp_pick_session"},
	{"acp.disconnect", "Disconnect the active ACP client", "acp_disconnect"},
	{"acp.focus-input", "Focus the ACP input and enter insert mode (also bound to `I` in an ACP buffer)", "acp_focus_input"},
	{"acp.send", "Send the typed ACP input as a prompt", "acp_send"},
	{"acp.cancel", "Ask the ACP agent to stop the running prompt (space a c)", "acp_cancel"},
	{"acp.permission-approve", "Approve the pending ACP permission request (first allow option; alt+y in its picker)", "acp_permission_approve"},
	{"acp.permission-deny", "Deny the pending ACP permission request (alt+n in its picker)", "acp_permission_deny"},
	{"acp.cycle-mode", "Switch the ACP agent to its next mode (space a t)", "acp_cycle_mode"},
	{"acp.pick-mode", "Pick an ACP agent mode (space a m)", "acp_pick_mode"},
	{"acp.pick-model", "Pick an ACP agent model (space a M)", "acp_pick_model"},
	{"acp.complete-slash", "Complete the /command the ACP prompt starts with (unbound by default)", "acp_complete_slash"},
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
	{chord = "z a", command = "acp.subagent.toggle", scope = .Workspace, vim_mode = .Normal},
	{chord = "ctrl+enter", command = "acp.send", scope = .Workspace, vim_mode = .Any},
	{chord = "space a p", command = "acp.pick-session", scope = .Workspace, vim_mode = .Any},
	{chord = "space a c", command = "acp.cancel", scope = .Workspace, vim_mode = .Normal},
	{chord = "space a t", command = "acp.cycle-mode", scope = .Workspace, vim_mode = .Normal},
	{chord = "space a m", command = "acp.pick-mode", scope = .Workspace, vim_mode = .Normal},
	{chord = "space a M", command = "acp.pick-model", scope = .Workspace, vim_mode = .Normal},
	// The permission picker owns every key while it is open; these two answer from inside it.
	{chord = "alt+y", command = "acp.permission-approve", scope = .Popup, vim_mode = .Any},
	{chord = "alt+n", command = "acp.permission-deny", scope = .Popup, vim_mode = .Any},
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
