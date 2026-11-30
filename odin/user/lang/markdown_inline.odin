package lang

import "core:c"
import "user:sdk"

MARKDOWN_INLINE_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/markdown-inline/highlights.scm", cstring)

// No file extensions: only reached through markdown injections.
markdown_inline :: proc "contextless" () -> sdk.Language {
	maps := markdown_capture_mappings()
	return {
		id = "markdown-inline",
		extensions = nil,
		extension_count = 0,
		grammar_library = "tree-sitter-markdown-inline",
		grammar_symbol = "tree_sitter_markdown_inline",
		highlight_query = MARKDOWN_INLINE_HIGHLIGHT_QUERY,
		capture_mappings = raw_data(maps),
		capture_map_count = c.size_t(len(maps)),
	}
}
