package lang

import "user:sdk"

XML_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/xml/highlights.scm", cstring)

@(private)
xml_extensions := [?]cstring{"xml", "svg", "xsd", "xslt", "xsl", "rng", "csproj"}

xml :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"xml",
		xml_extensions[:],
		"tree-sitter-xml",
		"tree_sitter_xml",
		XML_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}