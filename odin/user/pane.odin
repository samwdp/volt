package user

import "sdk"

// The `pane` Builtin Plugin: split, close and swap the Panes of the active Workspace.

@(private)
pane_specs := [?]Command_Spec {
	{"pane.split-horizontal", "Split the active Pane horizontally", "pane_split_horizontal"},
	{"pane.split-vertical", "Split the active Pane vertically", "pane_split_vertical"},
	{"pane.close", "Close the focused Pane", "pane_close"},
	{"pane.switch-split", "Swap the focused Pane with the next one", "pane_switch"},
	{"pane.focus-next", "Focus the next Pane", "pane_focus_next"},
	{"pane.golden-ratio-toggle", "Toggle golden-ratio sizing for two Panes", "pane_golden_ratio_toggle"},
}

@(private)
pane_actions: [len(pane_specs)]sdk.Action

@(private)
pane_commands: [len(pane_specs)]sdk.Command

@(private)
build_pane_package :: proc "contextless" () -> sdk.Package {
	fill_commands(pane_specs[:], pane_commands[:], pane_actions[:])
	return sdk.make_package("pane", "Builtin: Pane layout and split commands", true, pane_commands[:])
}