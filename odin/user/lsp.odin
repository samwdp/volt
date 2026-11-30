package user

import "user:sdk"

// The `lsp` Builtin Plugin: Language Server lifecycle and navigation.

@(private)
lsp_specs := [?]Command_Spec {
	{"lsp.start", "Start the configured Language Server Session", "lsp_start"},
	{"lsp.definition", "Jump to the definition under the cursor", "lsp_definition"},
	{"lsp.references", "List references to the symbol under the cursor", "lsp_references"},
	{"lsp.implementation", "Jump to the implementation of the symbol under the cursor", "lsp_implementation"},
	{"lsp.diagnostics", "Pick a Language Server diagnostic", "lsp_diagnostics"},
	{"lsp.rename", "Rename the symbol under the cursor (opens :rename)", "lsp_rename"},
	{"lsp.format", "Format the document with the Language Server", "lsp_format"},
	{"lsp.code-actions", "Pick a code action at the cursor", "lsp_code_actions"},
	{"lsp.document-symbols", "Pick a symbol of this document", "lsp_document_symbols"},
	{"lsp.workspace-symbols", "Pick a workspace symbol matching the word under the cursor", "lsp_workspace_symbols"},
	{"lsp.stop", "Stop the focused buffer's Language Server (no autostart until lsp.start)", "lsp_stop"},
	{"lsp.restart", "Restart the focused buffer's Language Server", "lsp_restart"},
	{"lsp.log", "Show the Language Server log (stderr and server messages)", "lsp_log"},
	{"lsp.install-server", "Install the focused buffer's Language Server (or pick one to install)", "lsp_install_server"},
	{"lsp.install-picker", "Pick a Language Server to install or update", "lsp_install_picker"},
}

@(private)
lsp_key_bindings := [?]sdk.Key_Binding {
	{chord = "ctrl+space", command = "lsp.code-actions", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l r", command = "lsp.rename", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l f", command = "lsp.format", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l f", command = "lsp.format", scope = .Workspace, vim_mode = .Visual},
	{chord = "space l R", command = "lsp.restart", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l l", command = "lsp.log", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l i", command = "lsp.install-server", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l I", command = "lsp.install-picker", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l a", command = "lsp.code-actions", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l s", command = "lsp.document-symbols", scope = .Workspace, vim_mode = .Normal},
	{chord = "space l S", command = "lsp.workspace-symbols", scope = .Workspace, vim_mode = .Normal},
}

@(private)
lsp_actions: [len(lsp_specs)]sdk.Action

@(private)
lsp_commands: [len(lsp_specs)]sdk.Command

@(private)
build_lsp_package :: proc "contextless" () -> sdk.Package {
	fill_commands(lsp_specs[:], lsp_commands[:], lsp_actions[:])
	return sdk.make_package("lsp", "Language Server Session integration", true, lsp_commands[:], lsp_key_bindings[:])
}
