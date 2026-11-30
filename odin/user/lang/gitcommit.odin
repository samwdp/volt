package lang

import "user:sdk"

GITCOMMIT_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/gitcommit/highlights.scm", cstring)

@(private)
gitcommit_extensions := [?]cstring{"gitcommit"}

// Captures from tree-sitter-gitcommit / Helix; keep aligned with Rust `user/lang/gitcommit.rs`.
@(private)
gitcommit_captures := [?]sdk.Capture_Mapping {
	{"comment", "syntax.comment"},
	{"comment.error", "syntax.comment.error"},
	{"markup.heading", "syntax.markup.heading"},
	{"markup.link", "syntax.markup.link"},
	{"keyword", "syntax.keyword"},
	{"string.special.path", "syntax.string.special.path"},
	{"string.special.url", "syntax.string.special.url"},
	{"punctuation.delimiter", "syntax.punctuation.delimiter"},
	{"punctuation.special", "syntax.punctuation.special"},
	{"function", "syntax.function"},
	{"variable.parameter", "syntax.variable.parameter"},
	{"label", "syntax.label"},
}

gitcommit :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"gitcommit",
		gitcommit_extensions[:],
		"tree-sitter-gitcommit",
		"tree_sitter_gitcommit",
		GITCOMMIT_HIGHLIGHT_QUERY,
		gitcommit_captures[:],
	)
}
