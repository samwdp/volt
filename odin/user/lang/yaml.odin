package lang

import "user:sdk"

YAML_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/yaml/highlights.scm", cstring)

@(private)
yaml_extensions := [?]cstring{"yaml", "yml"}

yaml :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"yaml",
		yaml_extensions[:],
		"tree-sitter-yaml",
		"tree_sitter_yaml",
		YAML_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
