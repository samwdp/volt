package user

import "user:sdk"

// The `vim` Builtin Plugin: modal motions, mode changes and Visual editing.

@(private)
vim_specs := [?]Command_Spec {
	{"vim.move-left", "Move left", "move_left"},
	{"vim.move-right", "Move right", "move_right"},
	{"vim.move-up", "Move up", "move_up"},
	{"vim.move-down", "Move down", "move_down"},
	{"vim.line-start", "Move to line start", "line_start"},
	{"vim.line-end", "Move to line end", "line_end"},
	{"vim.word-next", "Move to next word", "word_next"},
	{"vim.word-prev", "Move to previous word", "word_prev"},
	{"vim.word-end", "Move to word end", "word_end"},
	{"vim.buffer-top", "Move to buffer top", "buffer_top"},
	{"vim.buffer-bottom", "Move to buffer bottom", "buffer_bottom"},
	{"vim.enter-insert", "Insert before the cursor", "insert_before"},
	{"vim.append", "Insert after the cursor", "insert_after"},
	{"vim.insert-line-start", "Insert at line start", "insert_line_start"},
	{"vim.append-line-end", "Insert at line end", "insert_line_end"},
	{"vim.open-below", "Open a line below and insert", "open_below"},
	{"vim.delete-char", "Delete the character under the cursor", "delete_char"},
	{"vim.enter-visual", "Enter Visual mode", "visual_enter"},
	{"vim.enter-normal", "Return to Normal mode", "normal_enter"},
	{"vim.visual-delete", "Delete the Visual selection", "visual_delete"},
}

@(private)
// Leader key is Space, matching Rust `user/vim.rs` (`LEADER_KEY`).
vim_key_bindings := [?]sdk.Key_Binding {
	{chord = "h", command = "vim.move-left", scope = .Workspace, vim_mode = .Normal},
	{chord = "h", command = "vim.move-left", scope = .Workspace, vim_mode = .Visual},
	{chord = "l", command = "vim.move-right", scope = .Workspace, vim_mode = .Normal},
	{chord = "l", command = "vim.move-right", scope = .Workspace, vim_mode = .Visual},
	{chord = "k", command = "vim.move-up", scope = .Workspace, vim_mode = .Normal},
	{chord = "k", command = "vim.move-up", scope = .Workspace, vim_mode = .Visual},
	{chord = "j", command = "vim.move-down", scope = .Workspace, vim_mode = .Normal},
	{chord = "j", command = "vim.move-down", scope = .Workspace, vim_mode = .Visual},
	{chord = "0", command = "vim.line-start", scope = .Workspace, vim_mode = .Normal},
	{chord = "0", command = "vim.line-start", scope = .Workspace, vim_mode = .Visual},
	{chord = "$", command = "vim.line-end", scope = .Workspace, vim_mode = .Normal},
	{chord = "$", command = "vim.line-end", scope = .Workspace, vim_mode = .Visual},
	{chord = "w", command = "vim.word-next", scope = .Workspace, vim_mode = .Normal},
	{chord = "w", command = "vim.word-next", scope = .Workspace, vim_mode = .Visual},
	{chord = "b", command = "vim.word-prev", scope = .Workspace, vim_mode = .Normal},
	{chord = "b", command = "vim.word-prev", scope = .Workspace, vim_mode = .Visual},
	{chord = "e", command = "vim.word-end", scope = .Workspace, vim_mode = .Normal},
	{chord = "e", command = "vim.word-end", scope = .Workspace, vim_mode = .Visual},
	{chord = "g g", command = "vim.buffer-top", scope = .Workspace, vim_mode = .Normal},
	{chord = "g g", command = "vim.buffer-top", scope = .Workspace, vim_mode = .Visual},
	{chord = "G", command = "vim.buffer-bottom", scope = .Workspace, vim_mode = .Normal},
	{chord = "G", command = "vim.buffer-bottom", scope = .Workspace, vim_mode = .Visual},
	{chord = "i", command = "vim.enter-insert", scope = .Workspace, vim_mode = .Normal},
	{chord = "a", command = "vim.append", scope = .Workspace, vim_mode = .Normal},
	{chord = "I", command = "vim.insert-line-start", scope = .Workspace, vim_mode = .Normal},
	{chord = "A", command = "vim.append-line-end", scope = .Workspace, vim_mode = .Normal},
	{chord = "o", command = "vim.open-below", scope = .Workspace, vim_mode = .Normal},
	{chord = "x", command = "vim.delete-char", scope = .Workspace, vim_mode = .Normal},
	{chord = "v", command = "vim.enter-visual", scope = .Workspace, vim_mode = .Normal},
	{chord = "v", command = "vim.enter-normal", scope = .Workspace, vim_mode = .Visual},
	{chord = "escape", command = "vim.enter-normal", scope = .Workspace, vim_mode = .Visual},
	{chord = "escape", command = "vim.enter-normal", scope = .Workspace, vim_mode = .Insert},
	{chord = "d", command = "vim.visual-delete", scope = .Workspace, vim_mode = .Visual},
	{chord = "x", command = "vim.visual-delete", scope = .Workspace, vim_mode = .Visual},
	// Leader maps (Space …). Every command must already be registered by an auto_load package.
	{chord = "space w", command = "buffer.save", scope = .Workspace, vim_mode = .Normal},
	{chord = "space g s", command = "git.status", scope = .Workspace, vim_mode = .Normal},
	{chord = "space b b", command = "picker.buffers", scope = .Workspace, vim_mode = .Normal},
	{chord = "space p s", command = "workspace.switch", scope = .Workspace, vim_mode = .Normal},
	{chord = "space t d", command = "workspace.dock.toggle", scope = .Workspace, vim_mode = .Normal},
	{chord = "space o t", command = "terminal.popup", scope = .Workspace, vim_mode = .Normal},
	{chord = "space r p", command = "rainbow.parens.toggle", scope = .Workspace, vim_mode = .Normal},
	{chord = "space s p", command = "show-paren.toggle", scope = .Workspace, vim_mode = .Normal},
}

@(private)
vim_actions: [len(vim_specs)]sdk.Action

@(private)
vim_commands: [len(vim_specs)]sdk.Command

@(private)
build_vim_package :: proc "contextless" () -> sdk.Package {
	fill_commands(vim_specs[:], vim_commands[:], vim_actions[:])
	return sdk.make_package("vim", "Builtin: Vim modal editing", true, vim_commands[:], vim_key_bindings[:])
}
