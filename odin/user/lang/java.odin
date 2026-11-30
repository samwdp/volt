package lang

import "user:sdk"

JAVA_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/java/highlights.scm", cstring)

@(private)
java_extensions := [?]cstring{"java", "jav", "pde"}

java :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"java",
		java_extensions[:],
		"tree-sitter-java",
		"tree_sitter_java",
		JAVA_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}