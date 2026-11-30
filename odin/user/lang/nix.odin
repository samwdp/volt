package lang

import "user:sdk"

NIX_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/nix/highlights.scm", cstring)

@(private)
nix_extensions := [?]cstring{"nix"}

nix :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"nix",
		nix_extensions[:],
		"tree-sitter-nix",
		"tree_sitter_nix",
		NIX_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}