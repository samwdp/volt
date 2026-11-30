package lang

import "user:sdk"

KOTLIN_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/kotlin/highlights.scm", cstring)

@(private)
kotlin_extensions := [?]cstring{"kt", "kts"}

kotlin :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"kotlin",
		kotlin_extensions[:],
		"tree-sitter-kotlin",
		"tree_sitter_kotlin",
		KOTLIN_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}