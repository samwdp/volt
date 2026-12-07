package user

import "sdk"

// The `rex` Builtin Plugin — Volt as a Rex client front.
// One named Rex session per Workspace (label = workspace name). Attach only lists
// blocks from that session. Requires Rex installed and a personal server running.

@(private)
rex_specs := [?]Command_Spec {
	{"rex.attach", "Attach a Rex terminal block from this workspace's session", "rex_attach"},
	{"rex.new", "Open a new Rex shell in this workspace's session", "rex_new"},
}

@(private)
rex_key_bindings := [?]sdk.Key_Binding {
	kb("rex.new", .Global, .Any, kc('`', MOD_CTRL | MOD_SHIFT)),
	kb("rex.attach", .Workspace, .Normal, kc(' '), kc('o'), kc('r')),
}

@(private)
rex_actions: [len(rex_specs)]sdk.Action

@(private)
rex_commands: [len(rex_specs)]sdk.Command

@(private)
build_rex_package :: proc "contextless" () -> sdk.Package {
	fill_commands(rex_specs[:], rex_commands[:], rex_actions[:])
	return sdk.make_package(
		"rex",
		"Builtin: Rex terminal client (workspace-scoped sessions)",
		true,
		rex_commands[:],
		rex_key_bindings[:],
	)
}
