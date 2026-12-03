package user

import "sdk"

// The `buffer` Builtin Plugin: text editing and file commands that work in any Vim mode
// (saving, undo, Insert-mode editing keys, arrow movement).

@(private)
Command_Spec :: struct {
	name:        cstring,
	description: cstring,
	// Name of the editor action the command runs.
	action:      cstring,
}

@(private)
buffer_specs := [?]Command_Spec {
	{"buffer.save", "Write the focused File Buffer to disk", "save"},
	{"buffer.undo", "Undo the last edit", "undo"},
	{"buffer.backspace", "Delete the character before the cursor", "insert_backspace"},
	{"buffer.delete-forward", "Delete the character under the cursor", "insert_delete"},
	{"buffer.newline", "Insert a line break", "insert_newline"},
	{"buffer.tab", "Insert a tab", "insert_tab"},
	{"buffer.cursor-left", "Move the cursor left", "move_left"},
	{"buffer.cursor-right", "Move the cursor right", "move_right"},
	{"buffer.cursor-up", "Move the cursor up", "move_up"},
	{"buffer.cursor-down", "Move the cursor down", "move_down"},
	{"buffer.page-down", "Move the cursor down one page", "scroll_page_down"},
	{"buffer.page-up", "Move the cursor up one page", "scroll_page_up"},
	{"buffer.close", "Close the focused Buffer", "buffer_close"},
	{"buffer.close-picker", "Pick a Buffer to close", "buffer_close_picker"},
	{"buffer.toggle_line_wrap", "Toggle soft line wrap on the focused Buffer", "toggle_line_wrap"},
	{"syntax.install-grammar", "Install (clone and compile) the tree-sitter grammar of this buffer's language", "syntax_install_grammar"},
	{"syntax.grammars", "Pick a tree-sitter grammar to install or update", "syntax_grammars"},
	{"syntax.update-grammars", "Fetch and rebuild every installed tree-sitter grammar", "syntax_update_grammars"},
}

@(private)
buffer_key_bindings := [?]sdk.Key_Binding {
	kb("buffer.save", .Workspace, .Any, kc('s', MOD_CTRL)),
	kb("buffer.backspace", .Workspace, .Insert, kc(BACKSPACE)),
	kb("buffer.delete-forward", .Workspace, .Insert, kc(DELETE)),
	kb("buffer.newline", .Workspace, .Insert, kc(ENTER)),
	kb("buffer.tab", .Workspace, .Insert, kc(TAB)),
	kb("buffer.cursor-left", .Workspace, .Any, kc(LEFT)),
	kb("buffer.cursor-right", .Workspace, .Any, kc(RIGHT)),
	kb("buffer.cursor-up", .Workspace, .Any, kc(UP)),
	kb("buffer.cursor-down", .Workspace, .Any, kc(DOWN)),
	// PageDown/PageUp move one page in every mode, like ctrl+f/ctrl+b. Rust scrolls the view
	// and leaves the cursor behind; moving the cursor (the view follows through scrolloff)
	// keeps the two together, so the next key edits what is on screen. The picker and the
	// Terminal Buffer catch these keys before the keymap, so they keep their own paging.
	kb("buffer.page-down", .Workspace, .Any, kc(PAGEDOWN)),
	kb("buffer.page-up", .Workspace, .Any, kc(PAGEUP)),
}

@(private)
buffer_actions: [len(buffer_specs)]sdk.Action

@(private)
buffer_commands: [len(buffer_specs)]sdk.Command

// Fills `commands` and `actions` from `specs`; one `Editor_Action` per command.
@(private)
fill_commands :: proc "contextless" (specs: []Command_Spec, commands: []sdk.Command, actions: []sdk.Action) {
	for spec, i in specs {
		actions[i] = {
			kind   = .Editor_Action,
			target = spec.action,
		}
		commands[i] = sdk.command(spec.name, spec.description, actions[i:i + 1])
	}
}

@(private)
build_buffer_package :: proc "contextless" () -> sdk.Package {
	fill_commands(buffer_specs[:], buffer_commands[:], buffer_actions[:])
	return sdk.make_package(
		"buffer",
		"Builtin: text editing and file commands",
		true,
		buffer_commands[:],
		buffer_key_bindings[:],
	)
}
