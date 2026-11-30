package lang

import "user:sdk"

DIFF_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/diff/highlights.scm", cstring)

@(private)
diff_extensions := [?]cstring{"diff", "patch"}

diff :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"diff",
		diff_extensions[:],
		"tree-sitter-diff",
		"tree_sitter_diff",
		DIFF_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
