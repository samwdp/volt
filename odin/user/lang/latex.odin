package lang

import "user:sdk"

LATEX_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/latex/highlights.scm", cstring)

@(private)
latex_extensions := [?]cstring{"tex", "sty", "cls", "ltx"}

latex :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"latex",
		latex_extensions[:],
		"tree-sitter-latex",
		"tree_sitter_latex",
		LATEX_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}
