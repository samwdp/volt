package lang

import "user:sdk"

SWIFT_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/swift/highlights.scm", cstring)

@(private)
swift_extensions := [?]cstring{"swift", "swiftinterface"}

swift :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"swift",
		swift_extensions[:],
		"tree-sitter-swift",
		"tree_sitter_swift",
		SWIFT_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}