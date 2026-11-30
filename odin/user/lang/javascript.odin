package lang

import "user:sdk"

JAVASCRIPT_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/javascript/highlights.scm", cstring)

@(private)
javascript_extensions := [?]cstring{"js", "mjs", "cjs"}

javascript :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"javascript",
		javascript_extensions[:],
		"tree-sitter-javascript",
		"tree_sitter_javascript",
		JAVASCRIPT_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
