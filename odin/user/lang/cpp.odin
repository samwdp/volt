package lang

import "user:sdk"

CPP_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/cpp/highlights.scm", cstring)

@(private)
cpp_extensions := [?]cstring{"cc", "cpp", "cxx", "hpp", "hh", "hxx"}

cpp :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"cpp",
		cpp_extensions[:],
		"tree-sitter-cpp",
		"tree_sitter_cpp",
		CPP_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
