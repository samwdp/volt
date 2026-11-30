package lang

import "user:sdk"

BASH_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/bash/highlights.scm", cstring)

@(private)
bash_extensions := [?]cstring{"sh", "bash", "zsh", "ksh", "ash", "dash", "mksh"}

bash :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"bash",
		bash_extensions[:],
		"tree-sitter-bash",
		"tree_sitter_bash",
		BASH_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}