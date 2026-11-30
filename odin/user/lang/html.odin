package lang

import "user:sdk"

HTML_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/html/highlights.scm", cstring)

@(private)
html_extensions := [?]cstring{"html", "htm"}

html :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"html",
		html_extensions[:],
		"tree-sitter-html",
		"tree_sitter_html",
		HTML_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
