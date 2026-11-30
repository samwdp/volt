package user

import "user:sdk"

// The `markdown_pretty` Builtin Plugin: conceal Markdown markers and swap NFM glyphs.
// Ordered lists keep digits and use the numbered-list icon (not a bullet).

@(private)
markdown_pretty_specs := [?]Command_Spec {
	{"markdown.pretty.toggle", "Toggle Markdown Pretty conceal and icons", "markdown_pretty_toggle"},
}

@(private)
markdown_pretty_actions: [len(markdown_pretty_specs)]sdk.Action

@(private)
markdown_pretty_commands: [len(markdown_pretty_specs)]sdk.Command

@(private)
build_markdown_pretty_package :: proc "contextless" () -> sdk.Package {
	fill_commands(markdown_pretty_specs[:], markdown_pretty_commands[:], markdown_pretty_actions[:])
	return sdk.make_package(
		"markdown_pretty",
		"Builtin: Markdown Pretty conceal and icons",
		true,
		markdown_pretty_commands[:],
	)
}
