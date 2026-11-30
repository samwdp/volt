package lang

import "user:sdk"

MAKE_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/make/highlights.scm", cstring)

@(private)
make_extensions := [?]cstring{"mk", "mak", "make"}

make :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"make",
		make_extensions[:],
		"tree-sitter-make",
		"tree_sitter_make",
		MAKE_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}