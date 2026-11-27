package user

import "user:sdk"

// The `undotree` Builtin Plugin: a Popup picker over the focused Buffer's undo history.

@(private)
undotree_specs := [?]Command_Spec{{"undo-tree.open", "Open the undo tree picker", "undo_tree_open"}}

@(private)
undotree_actions: [len(undotree_specs)]sdk.Action

@(private)
undotree_commands: [len(undotree_specs)]sdk.Command

@(private)
build_undotree_package :: proc "contextless" () -> sdk.Package {
	fill_commands(undotree_specs[:], undotree_commands[:], undotree_actions[:])
	return sdk.make_package("undotree", "Builtin: undo history picker", true, undotree_commands[:])
}