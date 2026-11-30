package lang

import "user:sdk"

ELIXIR_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/elixir/highlights.scm", cstring)

@(private)
elixir_extensions := [?]cstring{"ex", "exs"}

elixir :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"elixir",
		elixir_extensions[:],
		"tree-sitter-elixir",
		"tree_sitter_elixir",
		ELIXIR_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}