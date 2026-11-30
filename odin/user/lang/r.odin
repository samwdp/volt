package lang

import "user:sdk"

R_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/r/highlights.scm", cstring)

@(private)
r_extensions := [?]cstring{"r"}

r :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"r",
		r_extensions[:],
		"tree-sitter-r",
		"tree_sitter_r",
		R_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}