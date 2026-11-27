package user

import "user:sdk"

// Shell chrome exports: statusline layout and theme colours (0xRRGGBBAA).
// The keymap export is the `key_bindings` of the packages.

@(private)
statusline_segments := [?]sdk.Statusline_Segment {
	{id = "mode", kind = .Mode, align = .Left},
	{id = "buffer", kind = .Buffer_Name, align = .Left},
	{id = "cursor", kind = .Cursor_Position, align = .Right},
}

@(private)
theme_tokens := [?]sdk.Theme_Token {
	{name = "ui.background", rgba = 0x1e1e2eff},
	{name = "ui.foreground", rgba = 0xcdd6f4ff},
	{name = "ui.statusline.background", rgba = 0x313244ff},
	{name = "ui.statusline.foreground", rgba = 0xcdd6f4ff},
	{name = "git.fringe.added", rgba = 0xa6e3a1ff},
	{name = "git.fringe.modified", rgba = 0xf9e2afff},
	{name = "git.fringe.removed", rgba = 0xf38ba8ff},
}

@(private)
chrome: sdk.Chrome

@(private)
build_chrome :: proc "contextless" () -> ^sdk.Chrome {
	chrome = {
		statusline        = raw_data(statusline_segments[:]),
		statusline_count  = len(statusline_segments),
		theme_tokens      = raw_data(theme_tokens[:]),
		theme_token_count = len(theme_tokens),
	}
	return &chrome
}
