package user

import "user:sdk"

// The `terminal` Builtin Plugin: a shell on a pseudo console, hosted in the Popup.
// While the terminal is focused, typed text and terminal keys go to the shell.

@(private)
terminal_popup_actions := [?]sdk.Action{{kind = .Open_Buffer, target = "*terminal-popup*", detail = "terminal"}}

@(private)
terminal_commands: [1]sdk.Command

@(private)
build_terminal_package :: proc "contextless" () -> sdk.Package {
	terminal_commands[0] = sdk.command(
		"terminal.popup",
		"Open a popup-hosted terminal",
		terminal_popup_actions[:],
	)
	return sdk.make_package("terminal", "Builtin: terminal in the Popup", true, terminal_commands[:])
}
