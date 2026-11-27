package user

import "user:sdk"

// The `compile` Builtin Plugin: build the Workspace into a Command Stream Popup. The build command
// is chosen by the Workspace root's marker file (see the editor's build command table).

@(private)
compile_specs := [?]Command_Spec {
	{"workspace.compile", "Run the build command of the Project Workspace in a popup", "compile_run"},
	{"workspace.recompile", "Re-run the last build command of the active Workspace", "compile_rerun"},
}

@(private)
compile_key_bindings := [?]sdk.Key_Binding {
	{chord = "shift+f5", command = "workspace.recompile", scope = .Global, vim_mode = .Any},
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