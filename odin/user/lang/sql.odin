package lang

import "user:sdk"

SQL_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/sql/highlights.scm", cstring)

@(private)
sql_extensions := [?]cstring{"sql"}

sql :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"sql",
		sql_extensions[:],
		"tree-sitter-sql",
		"tree_sitter_sql",
		SQL_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}