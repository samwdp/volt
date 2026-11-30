package lang

import "user:sdk"

PHP_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/php/highlights.scm", cstring)

@(private)
php_extensions := [?]cstring{"php", "inc", "php4", "php5", "phtml", "ctp"}

php :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"php",
		php_extensions[:],
		"tree-sitter-php",
		"tree_sitter_php",
		PHP_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}