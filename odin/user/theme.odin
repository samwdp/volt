package user

import "core:c"
import "user:lang"
import "user:sdk"

@(export)
volt_user_languages :: proc "c" (count: ^c.size_t) -> [^]sdk.Language {
	languages[0] = lang.rust()
	count^ = len(languages)
	return raw_data(languages[:])
}

@(export)
volt_user_themes :: proc "c" (count: ^c.size_t) -> [^]sdk.Theme {
	themes[0] = sdk.make_theme("volt-dark", volt_dark_tokens[:])
	count^ = len(themes)
	return raw_data(themes[:])
}

@(private)
languages: [1]sdk.Language

@(private)
themes: [1]sdk.Theme

// Every `syntax.*` token a language capture mapping can produce must be defined here.
@(private)
volt_dark_tokens := [?]sdk.Theme_Token {
	{"syntax.attribute", 0xf9e2afff},
	{"syntax.comment", 0x6c7086ff},
	{"syntax.constant", 0xfab387ff},
	{"syntax.constant.builtin", 0xfab387ff},
	{"syntax.function", 0x89b4faff},
	{"syntax.function.macro", 0x94e2d5ff},
	{"syntax.keyword", 0xcba6f7ff},
	{"syntax.property", 0x89dcebff},
	{"syntax.punctuation.bracket", 0x9399b2ff},
	{"syntax.punctuation.delimiter", 0x9399b2ff},
	{"syntax.string", 0xa6e3a1ff},
	{"syntax.type", 0xf9e2afff},
	{"syntax.type.builtin", 0xf9e2afff},
	{"syntax.variable.builtin", 0xf38ba8ff},
}
