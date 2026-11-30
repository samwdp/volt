package lang

import "user:sdk"

LUA_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/lua/highlights.scm", cstring)

@(private)
lua_extensions := [?]cstring{"lua", "rockspec"}

lua :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"lua",
		lua_extensions[:],
		"tree-sitter-lua",
		"tree_sitter_lua",
		LUA_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}