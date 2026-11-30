package user

import "user:sdk"

// The `compile` Builtin Plugin: build the Workspace into a Command Stream Popup. The build command
// is chosen by the Workspace root's marker file (see the editor's build command table).

@(private)
compile_specs := [?]Command_Spec {
	{"workspace.compile", "Run the build command of the Project Workspace in a popup", "compile_run"},
	{"workspace.recompile", "Re-run the last build command of the active Workspace", "compile_rerun"},
	{"debug.continue", "Continue the stopped program (no session: :debug <program> [args])", "debug_continue"},
	{"debug.stop", "Stop debugging and end the program", "debug_stop"},
	{"debug.toggle-breakpoint", "Toggle a breakpoint on the cursor line", "debug_toggle_breakpoint"},
	{"debug.step-over", "Run to the next line", "debug_step_over"},
	{"debug.step-in", "Step into the call on this line", "debug_step_in"},
	{"debug.step-out", "Run until the current function returns", "debug_step_out"},
	{"debug.view", "Show the stack, locals and output (*debug*)", "debug_view"},
	{"debug.pause", "Break into the running program and show where it is", "debug_pause"},
	{"debug.restart", "Restart the program with the same arguments (breakpoints kept)", "debug_restart"},
}

@(private)
compile_key_bindings := [?]sdk.Key_Binding {
	{chord = "shift+f5", command = "workspace.recompile", scope = .Global, vim_mode = .Any},
	// Debugging (Debug Adapter Protocol): `:debug <program> [args…]` starts a session.
	{chord = "f5", command = "debug.continue", scope = .Global, vim_mode = .Any},
	{chord = "ctrl+f5", command = "debug.stop", scope = .Global, vim_mode = .Any},
	// F8 pauses as in browser devtools (F6, VS Code's key, opens the theme picker here).
	{chord = "f8", command = "debug.pause", scope = .Global, vim_mode = .Any},
	{chord = "ctrl+shift+f5", command = "debug.restart", scope = .Global, vim_mode = .Any},
	{chord = "f9", command = "debug.toggle-breakpoint", scope = .Global, vim_mode = .Any},
	{chord = "f10", command = "debug.step-over", scope = .Global, vim_mode = .Any},
	{chord = "f11", command = "debug.step-in", scope = .Global, vim_mode = .Any},
	{chord = "shift+f11", command = "debug.step-out", scope = .Global, vim_mode = .Any},
}

@(private)
compile_actions: [len(compile_specs)]sdk.Action

@(private)
compile_commands: [len(compile_specs) + 1]sdk.Command

// Rebuilding a User Library is host-owned; the command only emits this hook.
@(private)
reload_actions := [?]sdk.Action{{kind = .Emit_Hook, target = "plugin.reload-user-library"}}

@(private)
build_compile_package :: proc "contextless" () -> sdk.Package {
	fill_commands(compile_specs[:], compile_commands[:len(compile_specs)], compile_actions[:])
	compile_commands[len(compile_specs)] = sdk.command(
		"workspace.reload-user-library",
		"Reload the running User Library after rebuilding it",
		reload_actions[:],
	)
	return sdk.make_package(
		"compile",
		"Builtin: Workspace build commands",
		true,
		compile_commands[:],
		compile_key_bindings[:],
	)
}