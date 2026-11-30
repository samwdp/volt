package lang

import "user:sdk"

CLOJURE_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/clojure/highlights.scm", cstring)

@(private)
clojure_extensions := [?]cstring{"clj", "cljs", "cljc", "edn"}

clojure :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"clojure",
		clojure_extensions[:],
		"tree-sitter-clojure",
		"tree_sitter_clojure",
		CLOJURE_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
