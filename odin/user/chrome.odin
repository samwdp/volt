package user

import "user:sdk"

// Shell chrome exports: statusline layout and theme colours (0xRRGGBBAA).
// The keymap export is the `key_bindings` of the packages.

@(private)
statusline_segments := [?]sdk.Statusline_Segment {
	{id = "mode", kind = .Mode, align = .Left},
	{id = "buffer", kind = .Buffer_Name, align = .Left},
	{id = "diagnostics", kind = .Diagnostics, align = .Left},
	{id = "branch", kind = .Git_Branch, align = .Right},
	{id = "lsp", kind = .Language_Server, align = .Right},
	{id = "language", kind = .Language, align = .Right},
	{id = "cursor", kind = .Cursor_Position, align = .Right},
}

@(private)
theme_tokens := [?]sdk.Theme_Token {
	{name = "ui.background", rgba = 0x181b22ff},
	{name = "ui.foreground", rgba = 0xd7dde8ff},
	{name = "ui.cursor", rgba = 0x6eaaffff},
	{name = "ui.selection", rgba = 0x374763ff},
	{name = "ui.current-line", rgba = 0x22262eff},
	{name = "ui.picker.background", rgba = 0x2a2d34ff},
	{name = "ui.picker.selection", rgba = 0x32353cff},
	{name = "ui.picker.border", rgba = 0x484b52ff},
	{name = "ui.popup.scrim", rgba = 0x00000099},
	{name = "ui.statusline.background", rgba = 0x2a2d34ff},
	{name = "ui.statusline.foreground", rgba = 0xd7dde8ff},
	{name = "git.fringe.added", rgba = 0x98c379ff},
	{name = "git.fringe.modified", rgba = 0xe5c07bff},
	{name = "git.fringe.removed", rgba = 0xe06c75ff},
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
