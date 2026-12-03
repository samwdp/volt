package user

import "sdk"

// The `dotnet` Builtin Plugin: NuGet list/search/add/update/delete via the `dotnet` CLI.
// Buffer-local keys (`g r`, `s`, `a`, `u`, `d`, Enter) live in libs/editor/dotnet.odin so they
// do not steal Normal-mode motions outside *dotnet-packages* / *dotnet-search*.

@(private)
dotnet_specs := [?]Command_Spec {
	{"dotnet.open", "Open the NuGet packages buffer for the workspace", "dotnet_open"},
	{"dotnet.refresh", "Refresh the focused NuGet buffer", "dotnet_refresh"},
	{"dotnet.search", "Search NuGet packages", "dotnet_search"},
	{"dotnet.add", "Install the package under the cursor", "dotnet_add"},
	{"dotnet.update", "Update the package under the cursor", "dotnet_update"},
	{"dotnet.delete", "Remove the package under the cursor", "dotnet_delete"},
	{"dotnet.activate", "Activate the package row under the cursor", "dotnet_activate"},
}

@(private)
dotnet_key_bindings := [?]sdk.Key_Binding {
	kb("dotnet.open", .Workspace, .Normal, kc(' '), kc('n'), kc('o')),
	kb("dotnet.search", .Workspace, .Normal, kc(' '), kc('n'), kc('s')),
}

@(private)
dotnet_actions: [len(dotnet_specs)]sdk.Action

@(private)
dotnet_commands: [len(dotnet_specs)]sdk.Command

@(private)
build_dotnet_package :: proc "contextless" () -> sdk.Package {
	fill_commands(dotnet_specs[:], dotnet_commands[:], dotnet_actions[:])
	return sdk.make_package(
		"dotnet",
		"NuGet package list, search, install, update, and delete",
		true,
		dotnet_commands[:],
		dotnet_key_bindings[:],
	)
}
