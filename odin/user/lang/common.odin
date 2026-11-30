package lang

import "user:sdk"

// Shared capture → theme token map for grammars that use the usual tree-sitter capture set.
// Prefer this over per-language copies; language-specific maps only when captures diverge.
@(private)
standard_captures := [?]sdk.Capture_Mapping {
	{"attribute", "syntax.attribute"},
	{"comment", "syntax.comment"},
	{"constant", "syntax.constant"},
	{"constant.builtin", "syntax.constant.builtin"},
	{"constructor", "syntax.constructor"},
	{"function", "syntax.function"},
	{"function.builtin", "syntax.function.builtin"},
	{"function.method", "syntax.function.method"},
	{"keyword", "syntax.keyword"},
	{"keyword.conditional", "syntax.keyword"},
	{"keyword.conditional.ternary", "syntax.keyword"},
	{"keyword.directive", "syntax.keyword.directive"},
	{"keyword.import", "syntax.keyword"},
	{"keyword.modifier", "syntax.keyword"},
	{"keyword.operator", "syntax.operator"},
	{"keyword.return", "syntax.keyword"},
	{"keyword.type", "syntax.keyword"},
	{"label", "syntax.label"},
	{"module", "syntax.module"},
	{"number", "syntax.number"},
	{"operator", "syntax.operator"},
	{"property", "syntax.property"},
	{"punctuation.bracket", "syntax.punctuation.bracket"},
	{"punctuation.delimiter", "syntax.punctuation.delimiter"},
	{"punctuation.special", "syntax.punctuation.special"},
	{"string", "syntax.string"},
	{"string.escape", "syntax.string.escape"},
	{"string.special", "syntax.string.special"},
	{"string.special.url", "syntax.string.special"},
	{"tag", "syntax.tag"},
	{"tag.attribute", "syntax.tag.attribute"},
	{"tag.builtin", "syntax.tag"},
	{"tag.delimiter", "syntax.punctuation.bracket"},
	{"type", "syntax.type"},
	{"type.builtin", "syntax.type.builtin"},
	{"variable", "syntax.variable"},
	{"variable.builtin", "syntax.variable.builtin"},
	{"variable.member", "syntax.property"},
	{"variable.parameter", "syntax.variable"},
}

// Markdown captures: Helix/tree-sitter-markdown `markup.*` plus legacy Neovim `text.*`.
@(private)
markdown_captures := [?]sdk.Capture_Mapping {
	{"punctuation.delimiter", "syntax.punctuation.delimiter"},
	{"punctuation.special", "syntax.punctuation.special"},
	{"string.escape", "syntax.string.escape"},
	{"label", "syntax.label"},
	{"conceal", "syntax.conceal"},
	{"text.emphasis", "syntax.markup.italic"},
	{"text.literal", "syntax.markup.raw"},
	{"text.reference", "syntax.markup.link.label"},
	{"text.strong", "syntax.markup.strong"},
	{"text.title", "syntax.markup.heading"},
	{"text.uri", "syntax.markup.link.url"},
	{"markup.heading", "syntax.markup.heading"},
	{"markup.heading.1", "syntax.markup.heading.1"},
	{"markup.heading.2", "syntax.markup.heading.2"},
	{"markup.heading.3", "syntax.markup.heading.3"},
	{"markup.heading.4", "syntax.markup.heading.4"},
	{"markup.heading.5", "syntax.markup.heading.5"},
	{"markup.heading.6", "syntax.markup.heading.6"},
	{"markup.strong", "syntax.markup.strong"},
	{"markup.italic", "syntax.markup.italic"},
	{"markup.strikethrough", "syntax.markup.strikethrough"},
	{"markup.raw", "syntax.markup.raw"},
	{"markup.raw.block", "syntax.markup.raw.block"},
	{"markup.raw.inline", "syntax.markup.raw"},
	{"markup.link", "syntax.markup.link"},
	{"markup.link.url", "syntax.markup.link.url"},
	{"markup.link.label", "syntax.markup.link.label"},
	{"markup.link.text", "syntax.markup.link"},
	{"markup.list", "syntax.markup.list"},
	{"markup.list.checked", "syntax.markup.list.checked"},
	{"markup.list.unchecked", "syntax.markup.list.unchecked"},
	{"markup.quote", "syntax.markup.quote"},
}

standard_capture_mappings :: proc "contextless" () -> []sdk.Capture_Mapping {
	return standard_captures[:]
}

markdown_capture_mappings :: proc "contextless" () -> []sdk.Capture_Mapping {
	return markdown_captures[:]
}
