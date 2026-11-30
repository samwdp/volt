package lang

import "user:sdk"

VIM_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/vim/highlights.scm", cstring)

@(private)
vim_extensions := [?]cstring{"vim"}

vim :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"vim",
		vim_extensions[:],
		"tree-sitter-vim",
		"tree_sitter_vim",
		VIM_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}