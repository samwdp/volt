package lang

import "user:sdk"

ZIG_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/zig/highlights.scm", cstring)

@(private)
zig_extensions := [?]cstring{"zig"}

zig :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"zig",
		zig_extensions[:],
		"tree-sitter-zig",
		"tree_sitter_zig",
		ZIG_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}