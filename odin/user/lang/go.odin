package lang

import "user:sdk"

GO_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/go/highlights.scm", cstring)

@(private)
go_extensions := [?]cstring{"go"}

go :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"go",
		go_extensions[:],
		"tree-sitter-go",
		"tree_sitter_go",
		GO_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
