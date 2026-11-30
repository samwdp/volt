package lang

import "user:sdk"

HCL_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/hcl/highlights.scm", cstring)

@(private)
hcl_extensions := [?]cstring{"hcl", "nomad"}

hcl :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"hcl",
		hcl_extensions[:],
		"tree-sitter-hcl",
		"tree_sitter_hcl",
		HCL_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}