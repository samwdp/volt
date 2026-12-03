package user

import "sdk"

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
	{"dap.install-server", "Pick a Debug Adapter to install or update", "dap_install_server"},
	{"dap.start-last", "Relaunch the last Debug Session", "debug_start_last"},
	{"dap.start-recent", "Pick a recent Debug Session", "debug_start_recent"},
	{"dap.start", "Pick a Debug Configuration (or :debug <program>)", "debug_start_picker"},
	{"dap.start-codelldb", "Start a Debug Session with the codelldb adapter", "debug_start_codelldb"},
	{"dap.start-gdb", "Start a Debug Session with the gdb adapter", "debug_start_gdb"},
	{"dap.start-sharpdbg", "Start a Debug Session with the sharpdbg adapter", "debug_start_sharpdbg"},
	{"dap.start-debugpy", "Start a Debug Session with the debugpy adapter", "debug_start_debugpy"},
	{"dap.start-netcoredbg", "Start a Debug Session with the netcoredbg adapter", "debug_start_netcoredbg"},
	{"dap.start-lldb", "Start a Debug Session with the lldb-dap adapter", "debug_start_lldb"},
	{"dap.log", "Open the DAP transport log", "debug_log"},
	{"dap.breakpoints", "Open the Breakpoints list (*breakpoints*)", "debug_breakpoints"},
	{"dap.locals", "Open Locals (*debug-locals*)", "debug_locals"},
	{"dap.repl", "Open the DAP REPL", "debug_repl"},
	{"dap.delete-breakpoint", "Delete the Breakpoint on the cursor line", "debug_delete_breakpoint"},
	{"dap.expressions-add", "Add a watch expression (:DebugWatch)", "debug_expressions_add"},
	{"dap.expressions-remove", "Remove the last watch expression", "debug_expressions_remove"},
	{"dap.eval", "Evaluate an expression (:DebugEval)", "debug_eval"},
	{"dap.eval-at-point", "Evaluate the word under the cursor", "debug_eval_at_point"},
	{"dap.switch-thread", "Switch the stopped thread", "debug_switch_thread"},
	{"dap.switch-stack-frame", "Switch the selected stack frame", "debug_switch_stack_frame"},
	{"dap.breakpoint-condition", "Set a Breakpoint condition (:DebugBpCondition)", "debug_breakpoint_condition"},
	{"dap.breakpoint-hit-condition", "Set a Breakpoint hit condition", "debug_breakpoint_hit_condition"},
	{"dap.breakpoint-log-message", "Set a Breakpoint log message", "debug_breakpoint_log_message"},
	{"dap.toggle-variable", "Expand or collapse the variable under the cursor", "debug_toggle_variable"},
	{"dap.goto-breakpoint", "Jump to the Breakpoint under the cursor in *breakpoints*", "debug_goto_breakpoint"},
	{"dap.attach", "Attach to a process (:DebugAttach <pid>)", "debug_attach"},
}

@(private)
compile_key_bindings := [?]sdk.Key_Binding {
	kb("workspace.recompile", .Global, .Any, kc(F5, MOD_SHIFT)),
	// Debugging (Debug Adapter Protocol): `:debug <program> [args…]` starts a session.
	kb("debug.continue", .Global, .Any, kc(F5)),
	kb("debug.stop", .Global, .Any, kc(F5, MOD_CTRL)),
	// F8 pauses as in browser devtools (F6, VS Code's key, opens the theme picker here).
	kb("debug.pause", .Global, .Any, kc(F8)),
	kb("debug.restart", .Global, .Any, kc(F5, MOD_CTRL | MOD_SHIFT)),
	kb("debug.toggle-breakpoint", .Global, .Any, kc(F9)),
	kb("debug.step-over", .Global, .Any, kc(F10)),
	kb("debug.step-in", .Global, .Any, kc(F11)),
	kb("debug.step-out", .Global, .Any, kc(F11, MOD_SHIFT)),
	kb("dap.install-server", .Workspace, .Normal, kc(' '), kc('d'), kc('i')),
	kb("dap.start-last", .Workspace, .Normal, kc(' '), kc('d'), kc('l')),
	kb("dap.breakpoints", .Workspace, .Normal, kc(' '), kc('d'), kc('b')),
	kb("dap.expressions-add", .Workspace, .Normal, kc(' '), kc('d'), kc('w')),
	kb("dap.eval", .Workspace, .Normal, kc(' '), kc('d'), kc('e')),
	kb("dap.repl", .Workspace, .Normal, kc(' '), kc('d'), kc('r')),
	kb("dap.log", .Workspace, .Normal, kc(' '), kc('d'), kc('L', MOD_SHIFT)),
	kb("dap.attach", .Workspace, .Normal, kc(' '), kc('d'), kc('a')),
	kb("dap.breakpoint-condition", .Workspace, .Normal, kc(' '), kc('d'), kc('c')),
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