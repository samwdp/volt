// Package user is the User Library, built as a shared library loaded by the host over a C ABI (ADR 0011).
// Plugins are declared here as Plugin SDK packages; the host activates the `auto_load` ones at boot.
package user

import "core:c"
import "sdk"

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
packages: [32]sdk.Package

@(private)
core_actions := [?]sdk.Action{{kind = .Log_Message, target = "Volt User Library loaded"}}

@(private)
core_commands: [1]sdk.Command

@(private)
core_key_bindings := [?]sdk.Key_Binding {
	kb("user.hello", .Global, .Any, kc('h', MOD_CTRL | MOD_ALT)),
}

@(private)
core_hooks := [?]sdk.Hook_Declaration{{name = "user.loaded", description = "The User Library finished loading"}}

@(private)
core_hook_bindings := [?]sdk.Hook_Binding {
	{hook_name = "user.loaded", subscriber = "user.hello-on-load", command_name = "user.hello"},
}

// Pointer fields need runtime addresses, so records are filled on each call (idempotent).
@(private)
build_packages :: proc "contextless" () {
	core_commands[0] = sdk.command("user.hello", "Log a greeting from the User Library", core_actions[:])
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
	packages[7] = build_lsp_package()
	packages[8] = build_autocomplete_package()
	packages[9] = build_hover_package()
	packages[10] = build_terminal_package()
	packages[11] = build_acp_package()
	packages[12] = build_git_package()
	packages[13] = build_snippets_package()
	packages[14] = build_multicursor_package()
	packages[15] = build_pane_package()
	packages[16] = build_help_package()
	packages[17] = build_compile_package()
	packages[18] = build_rainbow_parens_package()
	packages[19] = build_show_paren_package()
	packages[20] = build_markdown_pretty_package()
	packages[21] = build_undotree_package()
	packages[22] = build_browser_package()
	packages[23] = build_quickfix_package()
	packages[24] = build_image_package()
	packages[25] = build_pdf_package()
	packages[26] = build_calculator_package()
	packages[27] = build_dotnet_package()
	packages[28] = build_issues_package()
	packages[29] = build_db_package()
	packages[30] = build_ui_package()
	packages[31] = build_rex_package()
}
