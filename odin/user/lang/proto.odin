package lang

import "user:sdk"

PROTO_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/proto/highlights.scm", cstring)

@(private)
proto_extensions := [?]cstring{"proto"}

proto :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"proto",
		proto_extensions[:],
		"tree-sitter-proto",
		"tree_sitter_proto",
		PROTO_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}