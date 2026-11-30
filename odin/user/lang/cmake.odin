package lang

import "user:sdk"

CMAKE_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/cmake/highlights.scm", cstring)

@(private)
cmake_extensions := [?]cstring{"cmake"}

cmake :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"cmake",
		cmake_extensions[:],
		"tree-sitter-cmake",
		"tree_sitter_cmake",
		CMAKE_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}