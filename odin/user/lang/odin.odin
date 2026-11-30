package lang

import "user:sdk"

// Bundled highlights query (same asset the Rust tree uses).
ODIN_HIGHLIGHT_QUERY :: `; Preprocs
[
  (calling_convention)
  (tag)
] @keyword.directive

; Includes
[
  "import"
  "package"
] @keyword.import

; Keywords
[
  "foreign"
  "using"
  "defer"
  "cast"
  "transmute"
  "auto_cast"
  "map"
  "bit_set"
  "matrix"
] @keyword

[
  "struct"
  "enum"
  "union"
  "bit_field"
] @keyword.type

"proc" @keyword.function

[
  "return"
  "or_return"
] @keyword.return

[
  "distinct"
  "dynamic"
] @keyword.modifier

; Conditionals
[
  "if"
  "else"
  "when"
  "switch"
  "case"
  "where"
  "break"
  "or_break"
  "or_continue"
  (fallthrough_statement)
] @keyword.conditional

((ternary_expression
  [
    "?"
    ":"
    "if"
    "else"
    "when"
  ] @keyword.conditional.ternary)
  (#set! priority 105))

; Repeats
[
  "for"
  "do"
  "continue"
] @keyword.repeat

; Variables
(identifier) @variable

; Namespaces
(package_declaration
  (identifier) @module)

(import_declaration
  alias: (identifier) @module)

(foreign_block
  (identifier) @module)

(using_statement
  (identifier) @module)

; Parameters
(parameter
  (identifier) @variable.parameter
  ":"
  "="?
  (identifier)? @constant)

(default_parameter
  (identifier) @variable.parameter
  ":=")

(named_type
  (identifier) @variable.parameter)

(call_expression
  argument: (identifier) @variable.parameter
  "=")

; Functions
(procedure_declaration
  (identifier) @type)

(procedure_declaration
  (identifier) @function
  (procedure
    (block)))

(procedure_declaration
  (identifier) @function
  (procedure
    (uninitialized)))

(overloaded_procedure_declaration
  (identifier) @function)

(call_expression
  function: (identifier) @function.call)

; Types
(type
  (identifier) @type)

((type
  (identifier) @type.builtin)
  (#any-of? @type.builtin
    "bool" "byte" "b8" "b16" "b32" "b64" "int" "i8" "i16" "i32" "i64" "i128" "uint" "u8" "u16" "u32"
    "u64" "u128" "uintptr" "i16le" "i32le" "i64le" "i128le" "u16le" "u32le" "u64le" "u128le" "i16be"
    "i32be" "i64be" "i128be" "u16be" "u32be" "u64be" "u128be" "float" "double" "f16" "f32" "f64"
    "f16le" "f32le" "f64le" "f16be" "f32be" "f64be" "complex32" "complex64" "complex128"
    "complex_float" "complex_double" "quaternion64" "quaternion128" "quaternion256" "rune" "string"
    "cstring" "rawptr" "typeid" "any"))

"..." @type.builtin

(struct_declaration
  (identifier) @type
  "::")

(enum_declaration
  (identifier) @type
  "::")

(union_declaration
  (identifier) @type
  "::")

(bit_field_declaration
  (identifier) @type
  "::")

(const_declaration
  (identifier) @type
  "::"
  [
    (array_type)
    (distinct_type)
    (bit_set_type)
    (pointer_type)
  ])

(struct
  .
  (identifier) @type)

(field_type
  .
  (identifier) @module
  "."
  (identifier) @type)

(bit_set_type
  (identifier) @type
  ";")

(procedure_type
  (parameters
    (parameter
      (identifier) @type)))

(polymorphic_parameters
  (identifier) @type)

((identifier) @type
  (#lua-match? @type "^[_A-Z][_a-zA-Z0-9]*$")
  (#not-has-parent? @type parameter procedure_declaration call_expression))

; Fields
(member_expression
  "."
  (identifier) @variable.member)

(struct_type
  "{"
  (identifier) @variable.member)

(struct_field
  (identifier) @variable.member
  "="?)

(field
  (identifier) @variable.member)

; Constants
((identifier) @constant
  (#lua-match? @constant "^_*[A-Z][A-Z0-9_]*$")
  (#not-has-parent? @constant type parameter))

(member_expression
  .
  "."
  (identifier) @constant)

(enum_declaration
  "{"
  (identifier) @constant)

; Macros
((call_expression
  function: (identifier) @function.macro)
  (#lua-match? @function.macro "^_*[A-Z][A-Z0-9_]*$"))

; Attributes
(attribute
  (identifier) @attribute
  "="?)

; Labels
(label_statement
  (identifier) @label
  ":")

; Literals
(number) @number

(float) @number.float

(string) @string

(character) @character

(escape_sequence) @string.escape

(boolean) @boolean

[
  (uninitialized)
  (nil)
] @constant.builtin

((identifier) @variable.builtin
  (#any-of? @variable.builtin "context" "self"))

; Operators
[
  ":="
  "="
  "+"
  "-"
  "*"
  "/"
  "%"
  "%%"
  ">"
  ">="
  "<"
  "<="
  "=="
  "!="
  "~="
  "|"
  "~"
  "&"
  "&~"
  "<<"
  ">>"
  "||"
  "&&"
  "!"
  "^"
  ".."
  "+="
  "-="
  "*="
  "/="
  "%="
  "&="
  "|="
  "^="
  "<<="
  ">>="
  "||="
  "&&="
  "&~="
  "..="
  "..<"
  "?"
] @operator

[
  "or_else"
  "in"
  "not_in"
] @keyword.operator

; Punctuation
[
  "{"
  "}"
] @punctuation.bracket

[
  "("
  ")"
] @punctuation.bracket

[
  "["
  "]"
] @punctuation.bracket

[
  "::"
  "->"
  "."
  ","
  ":"
  ";"
] @punctuation.delimiter

[
  "@"
  "$"
] @punctuation.special

; Comments
[
  (comment)
  (block_comment)
] @comment @spell
`

@(private)
odin_extensions := [?]cstring{"odin"}

@(private)
odin_captures := [?]sdk.Capture_Mapping {
	{"attribute", "syntax.attribute"},
	{"boolean", "syntax.constant.builtin"},
	{"character", "syntax.string"},
	{"comment", "syntax.comment"},
	{"constant", "syntax.constant"},
	{"constant.builtin", "syntax.constant.builtin"},
	{"function", "syntax.function"},
	{"function.call", "syntax.function"},
	{"function.macro", "syntax.function.macro"},
	{"keyword", "syntax.keyword"},
	{"keyword.conditional", "syntax.keyword"},
	{"keyword.conditional.ternary", "syntax.keyword"},
	{"keyword.directive", "syntax.keyword"},
	{"keyword.function", "syntax.keyword"},
	{"keyword.import", "syntax.keyword"},
	{"keyword.modifier", "syntax.keyword"},
	{"keyword.operator", "syntax.operator"},
	{"keyword.repeat", "syntax.keyword"},
	{"keyword.return", "syntax.keyword"},
	{"keyword.type", "syntax.keyword"},
	{"label", "syntax.label"},
	{"module", "syntax.module"},
	{"number", "syntax.constant"},
	{"number.float", "syntax.constant"},
	{"operator", "syntax.operator"},
	{"punctuation.bracket", "syntax.punctuation.bracket"},
	{"punctuation.delimiter", "syntax.punctuation.delimiter"},
	{"punctuation.special", "syntax.punctuation.delimiter"},
	{"string", "syntax.string"},
	{"string.escape", "syntax.string"},
	{"type", "syntax.type"},
	{"type.builtin", "syntax.type.builtin"},
	{"variable", "syntax.variable"},
	{"variable.builtin", "syntax.variable.builtin"},
	{"variable.member", "syntax.property"},
	{"variable.parameter", "syntax.variable"},
}

// The Odin registration. Arrays stay package-level so pointers remain valid while the library is loaded.
odin :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"odin",
		odin_extensions[:],
		"tree-sitter-odin",
		"tree_sitter_odin",
		ODIN_HIGHLIGHT_QUERY,
		odin_captures[:],
	)
}
