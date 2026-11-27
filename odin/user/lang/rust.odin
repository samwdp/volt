// Package lang holds the User Library's tree-sitter language registrations (treesitter/lang).
package lang

import "user:sdk"

RUST_HIGHLIGHT_QUERY :: `
[
  "as" "async" "await" "break" "const" "continue" "dyn" "else" "enum" "extern" "fn" "for"
  "if" "impl" "in" "let" "loop" "match" "mod" "move" "pub" "ref" "return" "static" "struct"
  "trait" "type" "unsafe" "use" "where" "while"
] @keyword

(mutable_specifier) @keyword
(self) @variable.builtin
(crate) @keyword

(line_comment) @comment
(block_comment) @comment

[(string_literal) (raw_string_literal) (char_literal)] @string
[(integer_literal) (float_literal)] @constant
(boolean_literal) @constant.builtin

(primitive_type) @type.builtin
(type_identifier) @type

(function_item name: (identifier) @function)
(call_expression function: (identifier) @function)
(call_expression function: (field_expression field: (field_identifier) @function))
(macro_invocation macro: (identifier) @function.macro)
(field_identifier) @property
(attribute_item) @attribute

[ "(" ")" "[" "]" "{" "}" ] @punctuation.bracket
[ "," ";" ":" ] @punctuation.delimiter
`

@(private)
rust_extensions := [?]cstring{"rs"}

@(private)
rust_captures := [?]sdk.Capture_Mapping {
	{"attribute", "syntax.attribute"},
	{"comment", "syntax.comment"},
	{"constant", "syntax.constant"},
	{"constant.builtin", "syntax.constant.builtin"},
	{"function", "syntax.function"},
	{"function.macro", "syntax.function.macro"},
	{"keyword", "syntax.keyword"},
	{"property", "syntax.property"},
	{"punctuation.bracket", "syntax.punctuation.bracket"},
	{"punctuation.delimiter", "syntax.punctuation.delimiter"},
	{"string", "syntax.string"},
	{"type", "syntax.type"},
	{"type.builtin", "syntax.type.builtin"},
	{"variable.builtin", "syntax.variable.builtin"},
}

// The Rust registration. The backing arrays are package-level so the pointers stay valid for as
// long as the User Library is loaded.
rust :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"rust",
		rust_extensions[:],
		"tree-sitter-rust",
		"tree_sitter_rust",
		RUST_HIGHLIGHT_QUERY,
		rust_captures[:],
	)
}
