package lang

import "user:sdk"

// Bundled highlights query (same asset the Rust tree uses), embedded at build time.
TOML_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/toml/highlights.scm", cstring)

@(private)
toml_extensions := [?]cstring{"toml"}

@(private)
toml_captures := [?]sdk.Capture_Mapping {
	{"boolean", "syntax.constant.builtin"},
	{"comment", "syntax.comment"},
	{"number", "syntax.number"},
	{"number.float", "syntax.number"},
	{"operator", "syntax.operator"},
	{"property", "syntax.property"},
	{"punctuation.bracket", "syntax.punctuation.bracket"},
	{"punctuation.delimiter", "syntax.punctuation.delimiter"},
	{"string", "syntax.string"},
	{"string.escape", "syntax.string.escape"},
	{"string.special", "syntax.string.special"},
}

// The TOML registration. Arrays stay package-level so pointers remain valid while the library is loaded.
toml :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"toml",
		toml_extensions[:],
		"tree-sitter-toml",
		"tree_sitter_toml",
		TOML_HIGHLIGHT_QUERY,
		toml_captures[:],
	)
}
