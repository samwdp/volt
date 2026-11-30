package lang

import "user:sdk"

SOLIDITY_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/solidity/highlights.scm", cstring)

@(private)
solidity_extensions := [?]cstring{"sol"}

solidity :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"solidity",
		solidity_extensions[:],
		"tree-sitter-solidity",
		"tree_sitter_solidity",
		SOLIDITY_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
