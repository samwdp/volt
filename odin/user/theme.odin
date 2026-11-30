package user

import "core:c"
import "user:lang"
import "user:sdk"

@(export)
volt_user_languages :: proc "c" (count: ^c.size_t) -> [^]sdk.Language {
	languages[0] = lang.rust()
	languages[1] = lang.odin()
	languages[2] = lang.json()
	languages[3] = lang.toml()
	languages[4] = lang.markdown()
	languages[5] = lang.markdown_inline()
	languages[6] = lang.javascript()
	languages[7] = lang.jsx()
	languages[8] = lang.typescript()
	languages[9] = lang.tsx()
	languages[10] = lang.python()
	languages[11] = lang.go()
	languages[12] = lang.c()
	languages[13] = lang.cpp()
	languages[14] = lang.yaml()
	languages[15] = lang.html()
	languages[16] = lang.css()
	languages[17] = lang.bash()
	languages[18] = lang.lua()
	languages[19] = lang.java()
	languages[20] = lang.csharp()
	languages[21] = lang.php()
	languages[22] = lang.ruby()
	languages[23] = lang.sql()
	languages[24] = lang.xml()
	languages[25] = lang.powershell()
	languages[26] = lang.make()
	languages[27] = lang.cmake()
	languages[28] = lang.proto()
	languages[29] = lang.zig()
	languages[30] = lang.nix()
	languages[31] = lang.kotlin()
	languages[32] = lang.swift()
	languages[33] = lang.scala()
	languages[34] = lang.elixir()
	languages[35] = lang.graphql()
	languages[36] = lang.hcl()
	languages[37] = lang.terraform()
	languages[38] = lang.scss()
	languages[39] = lang.vim()
	languages[40] = lang.perl()
	languages[41] = lang.r()
	languages[42] = lang.clojure()
	languages[43] = lang.latex()
	languages[44] = lang.razor()
	languages[45] = lang.solidity()
	languages[46] = lang.diff()
	languages[47] = lang.gitcommit()
	count^ = len(languages)
	return raw_data(languages[:])
}

@(export)
volt_user_themes :: proc "c" (count: ^c.size_t) -> [^]sdk.Theme {
	themes[0] = sdk.make_theme("gruvbox-dark", volt_dark_tokens[:])
	count^ = len(themes)
	return raw_data(themes[:])
}

@(private)
languages: [48]sdk.Language

@(private)
themes: [1]sdk.Theme

// Fallback `syntax.*` tokens matching odin/themes/gruvbox-dark.toml (host prefers TOML overrides).
@(private)
volt_dark_tokens := [?]sdk.Theme_Token {
	{"syntax.attribute", 0x83a598ff},
	{"syntax.comment", 0x928374ff},
	{"syntax.constant", 0xd3869bff},
	{"syntax.constant.builtin", 0xd3869bff},
	{"syntax.constructor", 0x8ec07cff},
	{"syntax.diff.plus", 0xb8bb26ff},
	{"syntax.diff.minus", 0xfb4934ff},
	{"syntax.function", 0x83a598ff},
	{"syntax.function.builtin", 0x83a598ff},
	{"syntax.function.macro", 0xfe8019ff},
	{"syntax.function.method", 0x83a598ff},
	{"syntax.keyword", 0xfabd2fff},
	{"syntax.keyword.directive", 0xfabd2fff},
	{"syntax.label", 0xfb4934ff},
	{"syntax.module", 0xd79921ff},
	{"syntax.number", 0xd3869bff},
	{"syntax.operator", 0xfe8019ff},
	{"syntax.property", 0xd3869bff},
	{"syntax.punctuation.bracket", 0xebdbb2ff},
	{"syntax.punctuation.delimiter", 0xebdbb2ff},
	{"syntax.punctuation.special", 0xfe8019ff},
	{"syntax.string", 0x98971aff},
	{"syntax.string.escape", 0xfe8019ff},
	{"syntax.string.special", 0xfe8019ff},
	{"syntax.string.special.path", 0xb8bb26ff},
	{"syntax.string.special.url", 0xb8bb26ff},
	{"syntax.tag", 0xfb4934ff},
	{"syntax.tag.attribute", 0x83a598ff},
	{"syntax.text.emphasis", 0xfb4934ff},
	{"syntax.text.literal", 0x98971aff},
	{"syntax.text.reference", 0x83a598ff},
	{"syntax.text.strong", 0x8ec07cff},
	{"syntax.text.title", 0xfabd2fff},
	{"syntax.text.uri", 0x98971aff},
	{"syntax.type", 0xfabd2fff},
	{"syntax.type.builtin", 0xd79921ff},
	{"syntax.variable", 0xebdbb2ff},
	{"syntax.variable.builtin", 0xd3869bff},
	{"syntax.variable.parameter", 0xd3869bff},
	{"syntax.markup.heading", 0xebdbb2ff},
	{"syntax.markup.link", 0x83a598ff},
	{"syntax.comment.error", 0xfb4934ff},
}
