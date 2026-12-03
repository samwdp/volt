package sdk

import "core:c"

// Markdown Pretty config exported by the User Library. Optional: a library without it leaves
// Pretty enabled with an empty icon map (engine still plans, but paints no glyph swaps).
// Adding this export does not change existing layouts, so ABI_VERSION is unchanged.
MARKDOWN_PRETTY_SYMBOL :: "volt_user_markdown_pretty"

// Returns Pretty config owned by the User Library (valid until unload).
Markdown_Pretty_Proc :: #type proc "c" () -> ^Markdown_Pretty_Config

// One treesitter node kind → icon glyph entry.
Markdown_Pretty_Icon :: struct {
	node_kind: cstring,
	icon:      cstring,
}

// Script-owned Pretty settings the engine consumes when planning overlays.
Markdown_Pretty_Config :: struct {
	enabled:              bool,
	kill_switch_enabled:  bool,
	kill_switch_max_lines: c.size_t,
	kill_switch_max_bytes: c.size_t,
	image_max_bytes:      c.size_t,
	image_max_rows:       c.size_t,
	icons:                [^]Markdown_Pretty_Icon,
	icon_count:           c.size_t,
}

make_markdown_pretty_config :: proc "contextless" (
	enabled: bool,
	icons: []Markdown_Pretty_Icon,
	kill_switch_enabled := false,
	kill_switch_max_lines: c.size_t = 20_000,
	kill_switch_max_bytes: c.size_t = 2_000_000,
	image_max_bytes: c.size_t = 10_000_000,
	image_max_rows: c.size_t = 24,
) -> Markdown_Pretty_Config {
	return {
		enabled = enabled,
		kill_switch_enabled = kill_switch_enabled,
		kill_switch_max_lines = kill_switch_max_lines,
		kill_switch_max_bytes = kill_switch_max_bytes,
		image_max_bytes = image_max_bytes,
		image_max_rows = image_max_rows,
		icons = raw_data(icons),
		icon_count = c.size_t(len(icons)),
	}
}

markdown_pretty_icons :: proc "contextless" (cfg: Markdown_Pretty_Config) -> []Markdown_Pretty_Icon {
	return cfg.icons[:cfg.icon_count]
}
