package lang

import "user:sdk"

POWERSHELL_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/powershell/highlights.scm", cstring)

@(private)
powershell_extensions := [?]cstring{"ps1", "psm1", "psd1"}

powershell :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"powershell",
		powershell_extensions[:],
		"tree-sitter-powershell",
		"tree_sitter_powershell",
		POWERSHELL_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}