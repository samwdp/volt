package lang

import "user:sdk"

MARKDOWN_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/markdown/highlights.scm", cstring)

@(private)
markdown_extensions := [?]cstring{"md", "markdown"}

markdown :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"markdown",
		markdown_extensions[:],
		"tree-sitter-markdown",
		"tree_sitter_markdown",
		MARKDOWN_HIGHLIGHT_QUERY,
		markdown_capture_mappings(),
	)
}
