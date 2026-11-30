package lang

import "user:sdk"

// Bundled highlights query (same asset the Rust tree uses), embedded at build time.
JSON_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/json/highlights.scm", cstring)

@(private)
json_extensions := [?]cstring{"json"}

@(private)
json_captures := [?]sdk.Capture_Mapping {
	{"boolean", "syntax.constant.builtin"},
	{"comment", "syntax.comment"},
	{"constant.builtin", "syntax.constant.builtin"},
	{"number", "syntax.number"},
	{"property", "syntax.property"},
	{"punctuation.bracket", "syntax.punctuation.bracket"},
	{"punctuation.delimiter", "syntax.punctuation.delimiter"},
	{"string", "syntax.string"},
	{"string.escape", "syntax.string.escape"},
}

// The JSON registration. Arrays stay package-level so pointers remain valid while the library is loaded.
json :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"json",
		json_extensions[:],
		"tree-sitter-json",
		"tree_sitter_json",
		JSON_HIGHLIGHT_QUERY,
		json_captures[:],
	)
}
