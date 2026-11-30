package lang

import "user:sdk"

CSS_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/css/highlights.scm", cstring)

@(private)
css_extensions := [?]cstring{"css"}

css :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"css",
		css_extensions[:],
		"tree-sitter-css",
		"tree_sitter_css",
		CSS_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
