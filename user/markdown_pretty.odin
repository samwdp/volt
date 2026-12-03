package user

import "sdk"

// The `markdown_pretty` Builtin Plugin: conceal Markdown markers and swap NFM glyphs.
// Ordered lists keep digits and use the numbered-list icon (not a bullet).
// Icon map lives here (script/config); engine planner in `libs:markdown` only consumes it.

@(export)
volt_user_markdown_pretty :: proc "c" () -> ^sdk.Markdown_Pretty_Config {
	ensure_markdown_pretty_config()
	return &markdown_pretty_config
}

@(private)
markdown_pretty_icons := [?]sdk.Markdown_Pretty_Icon {
	{"atx_h1_marker", sdk.FA_CIRCLE_DOT},
	{"atx_h2_marker", sdk.FA_CIRCLE_THIN},
	{"atx_h3_marker", sdk.FA_DIAMOND},
	{"atx_h4_marker", sdk.OCT_DIAMOND},
	{"atx_h5_marker", sdk.MD_PAN_RIGHT},
	{"atx_h6_marker", sdk.FA_ANGLES_RIGHT},
	{"list_marker_minus", sdk.MD_MINUS},
	{"list_marker_plus", sdk.MD_PLUS},
	{"list_marker_star", sdk.MD_STAR},
	{"list_marker_dot", sdk.MD_CIRCLE_SMALL},
	{"list_marker_parenthesis", sdk.MD_FORMAT_LIST_NUMBERED},
	{"list_marker_minus", sdk.MD_FORMAT_LIST_BULLETED},
	{"list_marker_plus", sdk.MD_FORMAT_LIST_BULLETED},
	{"list_marker_star", sdk.MD_FORMAT_LIST_BULLETED},
	{"list_marker_dot", sdk.MD_FORMAT_LIST_NUMBERED},
	{"list_marker_parenthesis", sdk.MD_FORMAT_LIST_NUMBERED},
	{"task_list_marker_unchecked", sdk.MD_CHECKBOX_BLANK_OUTLINE},
	{"task_list_marker_checked", sdk.MD_CHECKBOX_MARKED},
	{"thematic_break", sdk.OCT_HORIZONTAL_RULE},
	{"inline_link", sdk.MD_LINK},
	{"image", sdk.MD_IMAGE},
	{"full_reference_link", sdk.MD_LINK},
	{"collapsed_reference_link", sdk.MD_LINK},
	{"shortcut_link", sdk.MD_LINK},
	{"uri_autolink", sdk.MD_LINK},
	{"email_autolink", sdk.MD_LINK},
}

@(private)
markdown_pretty_config: sdk.Markdown_Pretty_Config

@(private)
markdown_pretty_config_ready: bool

@(private)
ensure_markdown_pretty_config :: proc "contextless" () {
	if markdown_pretty_config_ready {
		return
	}
	markdown_pretty_config = sdk.make_markdown_pretty_config(true, markdown_pretty_icons[:])
	markdown_pretty_config_ready = true
}

@(private)
markdown_pretty_specs := [?]Command_Spec {
	{
		"markdown.pretty.toggle",
		"Toggle Markdown Pretty conceal and icons",
		"markdown_pretty_toggle",
	},
}

@(private)
markdown_pretty_actions: [len(markdown_pretty_specs)]sdk.Action

@(private)
markdown_pretty_commands: [len(markdown_pretty_specs)]sdk.Command

@(private)
build_markdown_pretty_package :: proc "contextless" () -> sdk.Package {
	ensure_markdown_pretty_config()
	fill_commands(
		markdown_pretty_specs[:],
		markdown_pretty_commands[:],
		markdown_pretty_actions[:],
	)
	return sdk.make_package(
		"markdown_pretty",
		"Builtin: Markdown Pretty conceal and icons",
		true,
		markdown_pretty_commands[:],
	)
}
