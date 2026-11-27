// Package user is the User Library, built as a shared library loaded by the host over a C ABI (ADR 0011).
// Plugins are declared here as Plugin SDK packages; the host activates the `auto_load` ones at boot.
package user

import "core:c"
import "user:sdk"

@(export)
volt_user_abi_version :: proc "c" () -> u32 {
	return sdk.ABI_VERSION
}

@(export)
volt_user_packages :: proc "c" (count: ^c.size_t) -> [^]sdk.Package {
	build_packages()
	count^ = len(packages)
	return raw_data(packages[:])
}

@(export)
volt_user_chrome :: proc "c" () -> ^sdk.Chrome {
	return build_chrome()
}

@(private)
packages: [12]sdk.Package

@(private)
core_actions := [?]sdk.Action{{kind = .Log_Message, target = "Volt User Library loaded"}}

@(private)
core_commands: [1]sdk.Command

@(private)
core_key_bindings := [?]sdk.Key_Binding {
	{chord = "ctrl+alt+h", command = "user.hello", scope = .Global, vim_mode = .Any},
}

@(private)
core_hooks := [?]sdk.Hook_Declaration{{name = "user.loaded", description = "The User Library finished loading"}}

@(private)
core_hook_bindings := [?]sdk.Hook_Binding {
	{hook_name = "user.loaded", subscriber = "user.hello-on-load", command_name = "user.hello"},
}

@(private)
git_commands: [1]sdk.Command

@(private)
lsp_commands: [1]sdk.Command

@(private)
autocomplete_commands: [1]sdk.Command

@(private)
hover_commands: [1]sdk.Command

// Pointer fields need runtime addresses, so records are filled on each call (idempotent).
@(private)
build_packages :: proc "contextless" () {
	core_commands[0] = sdk.command("user.hello", "Log a greeting from the User Library", core_actions[:])
	git_commands[0] = sdk.command("git.status", "Open the git status buffer", nil)
	lsp_commands[0] = sdk.command("lsp.start", "Start the configured Language Server Session", nil)
	autocomplete_commands[0] = sdk.command("autocomplete.trigger", "Request LSP completions", nil)
	hover_commands[0] = sdk.command("hover.show", "Request LSP hover information", nil)
	packages[0] = sdk.make_package(
		"user-core",
		"Core User Library package",
		true,
		core_commands[:],
		core_key_bindings[:],
		core_hooks[:],
		core_hook_bindings[:],
	)
	packages[1] = build_buffer_package()
	packages[2] = build_vim_package()
	packages[3] = build_picker_package()
	packages[4] = build_oil_package()
	packages[5] = build_workspace_package()
	packages[6] = build_workspace_dock_package()
	packages[7] = sdk.make_package("lsp", "Language Server Session integration", true, lsp_commands[:])
	packages[8] = sdk.make_package(
		"autocomplete",
		"LSP completion integration",
		true,
		autocomplete_commands[:],
	)
	packages[9] = sdk.make_package("hover", "LSP hover integration", true, hover_commands[:])
	packages[10] = build_terminal_package()
	packages[11] = sdk.make_package("git", "Git integration (opt-in)", false, git_commands[:])
}
