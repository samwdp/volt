package sdk

import "core:c"

// Syntax and theme exports of the User Library (ADR 0011). Both lists are optional exports:
// a library without them registers no languages and no themes. Adding them does not change any
// existing layout, so ABI_VERSION is unchanged.
LANGUAGES_SYMBOL :: "volt_user_languages"
THEMES_SYMBOL :: "volt_user_themes"

// Returns the language list and writes its length to `count`. Memory is owned by the User Library.
Languages_Proc :: #type proc "c" (count: ^c.size_t) -> [^]Language
// Returns the theme list and writes its length to `count`. Memory is owned by the User Library.
Themes_Proc :: #type proc "c" (count: ^c.size_t) -> [^]Theme

// Maps a tree-sitter highlight capture (e.g. `keyword`) to a theme token (e.g. `syntax.keyword`).
Capture_Mapping :: struct {
	capture: cstring,
	token:   cstring,
}

// A grammar-backed language. The grammar shared library is `lib<grammar_library>.<ext>` in the
// grammar directory and exports `grammar_symbol`; the highlight query is source text owned here.
Language :: struct {
	id:                cstring,
	extensions:        [^]cstring,
	extension_count:   c.size_t,
	grammar_library:   cstring,
	grammar_symbol:    cstring,
	highlight_query:   cstring,
	capture_mappings:  [^]Capture_Mapping,
	capture_map_count: c.size_t,
}

// A theme token name and its color as 0xRRGGBBAA.
Theme_Token :: struct {
	name:  cstring,
	color: u32,
}

Theme :: struct {
	name:        cstring,
	tokens:      [^]Theme_Token,
	token_count: c.size_t,
}

make_language :: proc "contextless" (
	id: cstring,
	extensions: []cstring,
	grammar_library, grammar_symbol, highlight_query: cstring,
	capture_mappings: []Capture_Mapping,
) -> Language {
	return {
		id = id,
		extensions = raw_data(extensions),
		extension_count = c.size_t(len(extensions)),
		grammar_library = grammar_library,
		grammar_symbol = grammar_symbol,
		highlight_query = highlight_query,
		capture_mappings = raw_data(capture_mappings),
		capture_map_count = c.size_t(len(capture_mappings)),
	}
}

make_theme :: proc "contextless" (name: cstring, tokens: []Theme_Token) -> Theme {
	return {name = name, tokens = raw_data(tokens), token_count = c.size_t(len(tokens))}
}

language_extensions :: proc "contextless" (l: Language) -> []cstring {
	return l.extensions[:l.extension_count]
}

language_capture_mappings :: proc "contextless" (l: Language) -> []Capture_Mapping {
	return l.capture_mappings[:l.capture_map_count]
}

theme_tokens :: proc "contextless" (t: Theme) -> []Theme_Token {
	return t.tokens[:t.token_count]
}
