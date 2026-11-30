package lang

import "user:sdk"

GRAPHQL_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/graphql/highlights.scm", cstring)

@(private)
graphql_extensions := [?]cstring{"gql", "graphql", "graphqls"}

graphql :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"graphql",
		graphql_extensions[:],
		"tree-sitter-graphql",
		"tree_sitter_graphql",
		GRAPHQL_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}