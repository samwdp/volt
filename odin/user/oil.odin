package user

import "user:sdk"

// The `oil` Builtin Plugin: directory listings as Buffers. Rows are entries (directories end in
// `/`); chords open entries, walk to the parent, and open a directory as a Project Workspace.

@(private)
oil_specs := [?]Command_Spec {
	{"oil.open-directory", "List the Workspace root (or the working directory)", "oil_open_directory"},
	{"oil.open-entry", "Open the directory or file on the cursor row", "oil_open_entry"},
	{"oil.open-parent", "List the parent directory", "oil_open_parent"},
	{"oil.open-workspace", "Open the directory on the cursor row as a Project Workspace", "oil_open_workspace"},
}

@(private)
oil_key_bindings := [?]sdk.Key_Binding {
	{chord = "enter", command = "oil.open-entry", scope = .Workspace, vim_mode = .Normal},
	{chord = "-", command = "oil.open-parent", scope = .Workspace, vim_mode = .Normal},
	{chord = "g w", command = "oil.open-workspace", scope = .Workspace, vim_mode = .Normal},
}

@(private)
oil_actions: [len(oil_specs)]sdk.Action

@(private)
oil_commands: [len(oil_specs)]sdk.Command

@(private)
build_oil_package :: proc "contextless" () -> sdk.Package {
	fill_commands(oil_specs[:], oil_commands[:], oil_actions[:])
	return sdk.make_package("oil", "Builtin: directory listings", true, oil_commands[:], oil_key_bindings[:])
}
