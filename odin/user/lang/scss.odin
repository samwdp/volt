package lang

import "user:sdk"

SCSS_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/scss/highlights.scm", cstring)

@(private)
scss_extensions := [?]cstring{"scss"}

scss :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"scss",
		scss_extensions[:],
		"tree-sitter-scss",
		"tree_sitter_scss",
		SCSS_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}