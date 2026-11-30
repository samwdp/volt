package lang

import "user:sdk"

// Same grammar as javascript; query is javascript's highlights (inherits ecma + jsx tags).
JSX_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/javascript/highlights.scm", cstring)

@(private)
jsx_extensions := [?]cstring{"jsx"}

jsx :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"jsx",
		jsx_extensions[:],
		"tree-sitter-javascript",
		"tree_sitter_javascript",
		JSX_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
