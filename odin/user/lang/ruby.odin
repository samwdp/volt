package lang

import "user:sdk"

RUBY_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/ruby/highlights.scm", cstring)

@(private)
ruby_extensions := [?]cstring{"rb", "rake", "irb", "gemspec", "rabl", "jbuilder", "jb", "podspec", "rjs", "rbi", "rbs"}

ruby :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"ruby",
		ruby_extensions[:],
		"tree-sitter-ruby",
		"tree_sitter_ruby",
		RUBY_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}