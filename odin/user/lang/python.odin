package lang

import "user:sdk"

PYTHON_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/python/highlights.scm", cstring)

@(private)
python_extensions := [?]cstring{"py"}

python :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"python",
		python_extensions[:],
		"tree-sitter-python",
		"tree_sitter_python",
		PYTHON_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
