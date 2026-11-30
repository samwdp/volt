package lang

import "user:sdk"

TSX_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/tsx/highlights.scm", cstring)

@(private)
tsx_extensions := [?]cstring{"tsx"}

tsx :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"tsx",
		tsx_extensions[:],
		"tree-sitter-tsx",
		"tree_sitter_tsx",
		TSX_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
