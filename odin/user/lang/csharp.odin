package lang

import "user:sdk"

CSHARP_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/csharp/highlights.scm", cstring)

@(private)
csharp_extensions := [?]cstring{"cs"}

csharp :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"csharp",
		csharp_extensions[:],
		"tree-sitter-c-sharp",
		"tree_sitter_c_sharp",
		CSHARP_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}