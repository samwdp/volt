package app

import "core:strings"
import "core:unicode/utf8"
import "clients:lsp_client"
import "libs:editor"
import "libs:model"
import "libs:shell"
import "libs:ui"

// Language Server diagnostics on the focused Buffer: an underline under each range and the most
// severe message of a line as end-of-line virtual text.

DIAGNOSTIC_UNDERLINE_H :: f32(2)

// Diagnostics of `b` for this frame (temp memory).
@(private)
frame_diagnostics :: proc(a: ^App, b: ^model.Buffer) -> []editor.Buffer_Diagnostic {
	out: [dynamic]editor.Buffer_Diagnostic
	out.allocator = context.temp_allocator
	editor.buffer_diagnostics(&a.editor, b, &out)
	return out[:]
}

@(private)
diagnostic_color :: proc(a: ^App, s: lsp_client.Severity) -> shell.Color {
	switch s {
	case .Warning:
		return theme_color(a, "ui.diagnostic.warning", shell.Color{0xe5, 0xc0, 0x7b, 0xff})
	case .Information:
		return theme_color(a, "ui.diagnostic.info", shell.Color{0x61, 0xaf, 0xef, 0xff})
	case .Hint:
		return theme_color_first(
			a,
			{"ui.diagnostic.hint", "ui.diagnostic.info"},
			shell.Color{0x56, 0xb6, 0xc2, 0xff},
		)
	case .Error, .None:
	}
	return theme_color(a, "ui.diagnostic.error", shell.Color{0xe0, 0x6c, 0x75, 0xff})
}

// Draws diagnostics for buffer line `row` on the visual segment `line[seg_start:seg_end]` at `y`.
// `last_segment` is the segment that ends the line: it carries the end-of-line message.
@(private)
draw_line_diagnostics :: proc(
	a: ^App,
	diags: []editor.Buffer_Diagnostic,
	row: int,
	line: string,
	seg_start, seg_end: int,
	text_x, y: f32,
	last_segment: bool,
) {
	if len(diags) == 0 {
		return
	}
	piece := line[seg_start:seg_end]
	cell := glyph_w(a)
	underline_y := y + line_step(a) - DIAGNOSTIC_UNDERLINE_H
	worst := -1
	for d, i in diags {
		if row < d.line || row > d.end_line {
			continue
		}
		start := d.start if row == d.line else 0
		end := d.end if row == d.end_line else len(line)
		start = clamp(start, 0, len(line))
		end = clamp(end, start, len(line))
		zero_width := end == start
		if row == d.line && (worst < 0 || severity_rank(d.severity) < severity_rank(diags[worst].severity)) {
			worst = i
		}
		// Clip to this segment; a zero-width range at end of line marks the cell after the text.
		if start > seg_end || end < seg_start || (start == seg_end && !(zero_width && last_segment)) {
			continue
		}
		s := max(start, seg_start) - seg_start
		x0 := text_x + f32(byte_col_to_display(piece, s)) * cell
		x1 := text_x + f32(byte_col_to_display(piece, min(end, seg_end) - seg_start)) * cell
		if x1 - x0 < cell {
			x1 = x0 + cell
		}
		shell.fill_rect(&a.shell, x0, underline_y, x1 - x0, DIAGNOSTIC_UNDERLINE_H, diagnostic_color(a, d.severity))
	}
	if !last_segment || worst < 0 {
		return
	}
	width, _ := shell.output_size(&a.shell)
	x := text_x + f32(byte_col_to_display(piece, len(piece)) + 3) * cell
	cols := int((width - x - MARGIN) / max(cell, 1))
	if cols < 4 {
		return
	}
	message := first_line(diags[worst].message)
	icon := editor.COD_ERROR
	switch diags[worst].severity {
	case .Warning:
		icon = editor.COD_WARNING
	case .Information, .Hint:
		icon = editor.MD_LSP
	case .Error, .None:
	}
	text := strings.concatenate({icon, " ", message}, context.temp_allocator)
	if utf8.rune_count_in_string(text) > cols {
		text = strings.concatenate({ui.clip_cols(text, cols - 1), "…"}, context.temp_allocator)
	}
	color := diagnostic_color(a, diags[worst].severity)
	shell.draw_text(&a.shell, x, y, text, dim_color(color, theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND)))
}

@(private)
severity_rank :: proc(s: lsp_client.Severity) -> int {
	return 0 if s == .None else int(s)
}

@(private)
first_line :: proc(s: string) -> string {
	if nl := strings.index_byte(s, '\n'); nl >= 0 {
		return strings.trim_right(s[:nl], "\r")
	}
	return s
}

// --- Brackets -------------------------------------------------------------------------------

@(private)
is_bracket :: proc(c: u8) -> bool {
	switch c {
	case '(', ')', '[', ']', '{', '}':
		return true
	}
	return false
}

// Theme colour for bracket nesting `depth` (`rainbow.paren.depth.1` … `.9`, cycling).
@(private)
rainbow_color :: proc(a: ^App, depth: int, fallback: shell.Color) -> shell.Color {
	TOKENS := [9]string {
		"rainbow.paren.depth.1",
		"rainbow.paren.depth.2",
		"rainbow.paren.depth.3",
		"rainbow.paren.depth.4",
		"rainbow.paren.depth.5",
		"rainbow.paren.depth.6",
		"rainbow.paren.depth.7",
		"rainbow.paren.depth.8",
		"rainbow.paren.depth.9",
	}
	if c, ok := optional_theme_color(a, TOKENS[depth % 9]); ok {
		return c
	}
	return fallback
}

// Background under the bracket at the cursor and its partner (red when unmatched), for the part
// of line `line` (starting at buffer offset `line_start`) shown as segment [seg_start, seg_end).
@(private)
draw_paren_match :: proc(a: ^App, m: editor.Paren_Match, line: string, line_start, seg_start, seg_end: int, text_x, y: f32) {
	if m.state == .None {
		return
	}
	color: shell.Color
	if m.state == .Match {
		color = theme_color(a, "ui.show-paren.match", shell.Color{0x3a, 0x5a, 0x9a, 0xff})
	} else {
		// No partner: prefer rainbow unmatched/mismatched tokens, then show-paren fallback.
		color = theme_color_first(
			a,
			{"rainbow.paren.unmatched", "rainbow.paren.mismatched", "ui.show-paren.mismatch"},
			shell.Color{0xe0, 0x6c, 0x75, 0xff},
		)
	}
	piece := line[seg_start:seg_end]
	offsets := [2]int{m.at, m.partner if m.state == .Match else -1}
	for offset in offsets {
		col := offset - line_start
		if offset < 0 || col < seg_start || col >= seg_end {
			continue
		}
		x := text_x + f32(byte_col_to_display(piece, col - seg_start)) * glyph_w(a)
		shell.fill_rect(&a.shell, x, y, glyph_w(a), line_step(a), color)
	}
}
