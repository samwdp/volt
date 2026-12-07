package user

import "sdk"

// The `acp` Builtin Plugin owns ACP Dock and ACP Subagent navigation bindings.
@(private)
acp_specs := [?]Command_Spec {
	{"acp.dock.focus", "Focus the ACP Dock", "acp_dock_focus"},
	{"acp.dock.leave", "Return focus from the ACP Dock to its ACP Buffer", "acp_dock_leave"},
	{"acp.dock.next", "Focus the next root ACP Buffer", "acp_dock_next"},
	{"acp.dock.previous", "Focus the previous root ACP Buffer", "acp_dock_previous"},
	{
		"acp.subagent.next",
		"Select the next ACP Subagent region in the parent Buffer",
		"acp_subagent_next",
	},
	{
		"acp.subagent.previous",
		"Select the previous ACP Subagent region in the parent Buffer",
		"acp_subagent_previous",
	},
	{
		"acp.subagent.toggle",
		"Toggle the selected ACP Subagent hunk between minimal and expanded",
		"acp_subagent_toggle",
	},
	{
		"acp.section.next",
		"Focus the next ACP Buffer section: Plan, Output, Input (ctrl+n; ctrl+tab also cycles)",
		"acp_section_next",
	},
	{
		"acp.section.previous",
		"Focus the previous ACP Buffer section (ctrl+p)",
		"acp_section_previous",
	},
	{"acp.dock.toggle", "Show or hide the ACP Dock", "acp_dock_toggle"},
	{
		"acp.new-session",
		"Start another ACP session with the last picked client",
		"acp_new_session",
	},
	{"acp.pick-client", "Pick an ACP client to start a session with", "acp_pick_client"},
	{
		"acp.pick-session",
		"Pick a saved ACP session from the focused agent (session/list)",
		"acp_pick_session",
	},
	{"acp.disconnect", "Disconnect the active ACP client", "acp_disconnect"},
	{
		"acp.focus-input",
		"Focus the ACP input and enter insert mode (also bound to `I` in an ACP buffer)",
		"acp_focus_input",
	},
	{"acp.send", "Send the typed ACP input as a prompt", "acp_send"},
	{"acp.cancel", "Ask the ACP agent to stop the running prompt (space a c)", "acp_cancel"},
	{
		"acp.permission-approve",
		"Approve the pending ACP permission request (first allow option; alt+y in its picker)",
		"acp_permission_approve",
	},
	{
		"acp.permission-deny",
		"Deny the pending ACP permission request (alt+n in its picker)",
		"acp_permission_deny",
	},
	{"acp.cycle-mode", "Switch the ACP agent to its next mode (space a t)", "acp_cycle_mode"},
	{"acp.pick-mode", "Pick an ACP agent mode (space a m)", "acp_pick_mode"},
	{"acp.pick-model", "Pick an ACP agent model (space a M)", "acp_pick_model"},
	{
		"acp.complete-slash",
		"Complete the /command the ACP prompt starts with (unbound by default)",
		"acp_complete_slash",
	},
}

@(private)
acp_key_bindings := [?]sdk.Key_Binding {
	kb("acp.dock.focus", .Workspace, .Normal, kc('l', MOD_CTRL)),
	kb("acp.dock.leave", .Acp_Dock, .Any, kc('h', MOD_CTRL)),
	kb("acp.dock.leave", .Acp_Dock, .Any, kc(ESCAPE)),
	kb("acp.dock.next", .Acp_Dock, .Any, kc('j')),
	kb("acp.dock.previous", .Acp_Dock, .Any, kc('k')),
	kb("acp.subagent.next", .Workspace, .Normal, kc(']')),
	kb("acp.subagent.previous", .Workspace, .Normal, kc('[')),
	kb("acp.subagent.toggle", .Workspace, .Normal, kc('z'), kc('a')),
	kb("acp.section.next", .Workspace, .Any, kc(TAB, MOD_CTRL)),
	kb("acp.send", .Workspace, .Any, kc(ENTER, MOD_CTRL)),
	kb("acp.send", .Workspace, .Any, kc('c', MOD_CTRL)),
	kb("acp.pick-session", .Workspace, .Any, kc(' '), kc('a'), kc('p')),
	kb("acp.cancel", .Workspace, .Normal, kc(' '), kc('a'), kc('c')),
	kb("acp.cycle-mode", .Workspace, .Normal, kc(' '), kc('a'), kc('t')),
	kb("acp.pick-mode", .Workspace, .Normal, kc(' '), kc('a'), kc('m')),
	kb("acp.pick-model", .Workspace, .Normal, kc(' '), kc('a'), kc('m', MOD_SHIFT)),
	// The permission picker owns every key while it is open; these two answer from inside it.
	kb("acp.permission-approve", .Popup, .Any, kc('y', MOD_ALT)),
	kb("acp.permission-deny", .Popup, .Any, kc('n', MOD_ALT)),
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
