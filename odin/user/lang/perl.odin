package lang

import "user:sdk"

PERL_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/perl/highlights.scm", cstring)

@(private)
perl_extensions := [?]cstring{"pl", "pm", "t", "psgi"}

perl :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"perl",
		perl_extensions[:],
		"tree-sitter-perl",
		"tree_sitter_perl",
		PERL_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}