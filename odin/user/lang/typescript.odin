package lang

import "user:sdk"

TYPESCRIPT_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/typescript/highlights.scm", cstring)

@(private)
typescript_extensions := [?]cstring{"ts", "mts", "cts"}

typescript :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"typescript",
		typescript_extensions[:],
		"tree-sitter-typescript",
		"tree_sitter_typescript",
		TYPESCRIPT_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
