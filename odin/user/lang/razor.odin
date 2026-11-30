package lang

import "user:sdk"

RAZOR_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/razor/highlights.scm", cstring)

@(private)
razor_extensions := [?]cstring{"cshtml", "razor"}

razor :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"razor",
		razor_extensions[:],
		"tree-sitter-razor",
		"tree_sitter_razor",
		RAZOR_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
