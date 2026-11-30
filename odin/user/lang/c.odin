package lang

import "user:sdk"

C_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/c/highlights.scm", cstring)

@(private)
c_extensions := [?]cstring{"c", "h"}

c :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"c",
		c_extensions[:],
		"tree-sitter-c",
		"tree_sitter_c",
		C_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
