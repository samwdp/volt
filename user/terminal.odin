package user

import "sdk"

// The `terminal` Builtin Plugin — parity with Rust `user/terminal.rs`:
// pane `terminal.open` (`*terminal*`) and popup `terminal.popup` (title "Terminal").
// Each open creates a new Terminal Buffer + ConPTY (many per Workspace).
// Shell program comes from `[terminal] program` in global.toml (default: nu on Windows).

@(private)
terminal_open_actions := [?]sdk.Action {
	{kind = .Open_Buffer, target = "*terminal*", detail = "terminal"},
	{kind = .Log_Message, target = "Terminal buffer opened from the user package."},
}

@(private)
terminal_popup_actions := [?]sdk.Action {
	{kind = .Open_Buffer, target = "*terminal-popup*", detail = "terminal"},
	{kind = .Log_Message, target = "Terminal popup opened from the user package."},
}

@(private)
terminal_commands: [2]sdk.Command

@(private)
terminal_key_bindings := [?]sdk.Key_Binding {
	kb("terminal.open", .Global, .Any, kc('`', MOD_CTRL)),
}

@(private)
build_terminal_package :: proc "contextless" () -> sdk.Package {
	terminal_commands[0] = sdk.command(
		"terminal.open",
		"Open a pane-hosted terminal",
		terminal_open_actions[:],
	)
	terminal_commands[1] = sdk.command(
		"terminal.popup",
		"Open a popup-hosted terminal",
		terminal_popup_actions[:],
	)
	return sdk.make_package(
		"terminal",
		"Builtin: terminal in Pane or Popup",
		true,
		terminal_commands[:],
		terminal_key_bindings[:],
	)
}
