package lang

import "user:sdk"

SCALA_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/scala/highlights.scm", cstring)

@(private)
scala_extensions := [?]cstring{"scala", "sbt", "sc"}

scala :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"scala",
		scala_extensions[:],
		"tree-sitter-scala",
		"tree_sitter_scala",
		SCALA_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}