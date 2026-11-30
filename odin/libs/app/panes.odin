package app

import "core:fmt"
import "libs:editor"
import "libs:model"
import "libs:shell"

// Window layout: the Workspace Dock (when open) on the left, then the active Workspace's Panes
// split side by side (Vertical) or stacked (Horizontal). Each Pane is drawn through a shell
// viewport, so the buffer drawing code below sees a window the size of its Pane.

DOCK_COLS :: 24
PANE_GAP :: f32(1)

@(private)
Rect :: struct {
	x, y, w, h: f32,
}

// Area above the statusline.
@(private)
content_rect :: proc(a: ^App) -> Rect {
	width, height := shell.window_output_size(&a.shell)
	return {0, 0, width, height - status_height(a)}
}

@(private)
status_height :: proc(a: ^App) -> f32 {
	return line_step(a) + 4
}

// Workspace dock (left), ACP dock (right), and the area left for Panes.
@(private)
dock_and_panes :: proc(a: ^App) -> (dock, panes: Rect) {
	ws, _, mid := layout_docks(a)
	return ws, mid
}

@(private)
layout_docks :: proc(a: ^App) -> (workspace_dock, acp_dock, panes: Rect) {
	area := content_rect(a)
	left_w: f32 = 0
	right_w: f32 = 0
	if editor.dock_open(&a.editor) {
		left_w = min(f32(DOCK_COLS) * glyph_w(a) + 2 * MARGIN, area.w / 3)
	}
	if editor.acp_dock_open(&a.editor) {
		right_w = min(f32(DOCK_COLS) * glyph_w(a) + 2 * MARGIN, area.w / 3)
	}
	workspace_dock = {area.x, area.y, left_w, area.h}
	acp_dock = {area.x + area.w - right_w, area.y, right_w, area.h}
	panes = {area.x + left_w + (PANE_GAP if left_w > 0 else 0), area.y, area.w - left_w - right_w - (PANE_GAP if left_w > 0 else 0) - (PANE_GAP if right_w > 0 else 0), area.h}
	return
}

// Rectangle of Pane `index` of `count` in `area`.
@(private)
pane_rect :: proc(area: Rect, index, count: int, split: model.Split_Orientation) -> Rect {
	if count <= 1 {
		return area
	}
	n := f32(count)
	#partial switch split {
	case .Horizontal:
		h := (area.h - PANE_GAP * (n - 1)) / n
		return {area.x, area.y + f32(index) * (h + PANE_GAP), area.w, h}
	}
	w := (area.w - PANE_GAP * (n - 1)) / n
	return {area.x + f32(index) * (w + PANE_GAP), area.y, w, area.h}
}

// Points drawing at a Pane. The buffer drawing code reserves a statusline row at the bottom of
// its "window", so the viewport extends one statusline height below the Pane (clipped content
// never reaches it).
@(private)
enter_pane :: proc(a: ^App, r: Rect) {
	shell.set_viewport(&a.shell, r.x, r.y, r.w, r.h + status_height(a))
}

// Rectangle of the focused Pane.
@(private)
focused_pane_rect :: proc(a: ^App) -> Rect {
	_, area := dock_and_panes(a)
	return pane_rect(area, editor.pane_active_index(&a.editor), max(editor.pane_count(&a.editor), 1), editor.pane_split_orientation(&a.editor))
}

// Cursor for the buffer being drawn: only the focused Pane shows it.
@(private)
pane_cursor :: proc(a: ^App) -> (line, col: int, ok: bool) {
	if !a.drawing_focused_pane {
		return 0, 0, false
	}
	return editor.cursor(&a.editor)
}

// Draws the Dock, every Pane (the focused one last, with its overlays) and the separators.
@(private)
draw_workspace :: proc(a: ^App) {
	if editor.picker_open(&a.editor) {
		// The picker takes the whole window.
		if focused := editor.focused_buffer(&a.editor); focused != nil {
			draw_picker(a, focused)
		}
		draw_notifications(a)
		return
	}
	ws_dock, acp_dock, area := layout_docks(a)
	if ws_dock.w > 0 {
		draw_dock(a, ws_dock)
	}
	if acp_dock.w > 0 {
		draw_acp_dock(a, acp_dock)
	}
	workspace := editor.active_workspace(&a.editor)
	if workspace == nil {
		return
	}
	count := len(workspace.panes)
	active := workspace.active_pane
	separator := theme_color_first(a, {"ui.pane.separator", "ui.border"}, dim_color(
		theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND),
		theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND),
	))
	for i in 0 ..< count {
		if i == active {
			continue
		}
		b := model.find_buffer(workspace, workspace.panes[i].buffer)
		if b == nil {
			continue
		}
		r := pane_rect(area, i, count, workspace.split)
		enter_pane(a, r)
		a.drawing_focused_pane = false
		draw_pane_buffer(a, b)
		shell.reset_viewport(&a.shell)
	}
	if focused := editor.focused_buffer(&a.editor); focused != nil {
		enter_pane(a, pane_rect(area, active, max(count, 1), workspace.split))
		a.drawing_focused_pane = true
		draw_pane_buffer(a, focused)
		draw_secondary_carets(a, focused)
		draw_overlays(a)
		shell.reset_viewport(&a.shell)
	} else {
		draw_overlays(a)
	}
	// Separators between Panes and docks.
	if ws_dock.w > 0 {
		shell.fill_rect(&a.shell, ws_dock.x + ws_dock.w, ws_dock.y, PANE_GAP, ws_dock.h, separator)
	}
	if acp_dock.w > 0 {
		shell.fill_rect(&a.shell, acp_dock.x - PANE_GAP, acp_dock.y, PANE_GAP, acp_dock.h, separator)
	}
	for i in 1 ..< count {
		r := pane_rect(area, i, count, workspace.split)
		if workspace.split == .Horizontal {
			shell.fill_rect(&a.shell, r.x, r.y - PANE_GAP, r.w, PANE_GAP, separator)
		} else {
			shell.fill_rect(&a.shell, r.x - PANE_GAP, r.y, PANE_GAP, r.h, separator)
		}
	}
}

// The Workspace Dock: one row per open Workspace, the active one highlighted; a brighter edge
// while the Dock has focus.
@(private)
draw_dock :: proc(a: ^App, r: Rect) {
	bg := theme_color_first(a, {"ui.dock.background", "ui.gutter"}, theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND))
	fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	muted := dim_color(fg, bg)
	selection := theme_color_first(a, {"ui.dock.selection", "ui.selection"}, shell.DEFAULT_PICKER_SEL)
	shell.fill_rect(&a.shell, r.x, r.y, r.w, r.h, bg)
	if editor.dock_focused(&a.editor) {
		accent := theme_color(a, "ui.cursor", shell.DEFAULT_CURSOR)
		shell.fill_rect(&a.shell, r.x + r.w - 2, r.y, 2, r.h, accent)
	}
	step := line_step(a)
	shell.draw_text(&a.shell, r.x + MARGIN, r.y + MARGIN, "WORKSPACES", muted)
	y := r.y + MARGIN + step * 1.5
	cols := max(int((r.w - 2 * MARGIN) / max(glyph_w(a), 1)), 4)
	window := &a.editor.model.window
	for &w, i in window.workspaces {
		if y + step > r.y + r.h {
			break
		}
		if i == window.active_workspace {
			shell.fill_rect(&a.shell, r.x + 3, y - 1, r.w - 6, step + 2, selection)
		}
		label := w.name
		if w.is_default {
			label = "default"
		}
		shell.draw_text(&a.shell, r.x + MARGIN, y, clip_cols(label, cols), fg if i == window.active_workspace else muted)
		y += step
	}
}

// ACP Dock (right): one card per root ACP session (Rust render_acp_dock).
@(private)
draw_acp_dock :: proc(a: ^App, r: Rect) {
	bg := theme_color_first(
		a,
		{"ui.acp-dock.background", "ui.workspace-dock.background", "ui.dock.background"},
		theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND),
	)
	fg := theme_color_first(
		a,
		{"ui.acp-dock.foreground", "ui.workspace-dock.foreground"},
		theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND),
	)
	muted := theme_color_first(a, {"ui.acp-dock.muted", "ui.workspace-dock.muted"}, dim_color(fg, bg))
	selection := theme_color_first(
		a,
		{"ui.acp-dock.selection", "ui.workspace-dock.selection", "ui.selection"},
		shell.DEFAULT_PICKER_SEL,
	)
	accent := theme_color_first(
		a,
		{"ui.acp-dock.accent", "ui.workspace-dock.accent", "ui.cursor"},
		shell.DEFAULT_CURSOR,
	)
	shell.fill_rect(&a.shell, r.x, r.y, r.w, r.h, bg)
	if editor.acp_dock_focused(&a.editor) {
		shell.fill_rect(&a.shell, r.x, r.y, 2, r.h, accent)
	}
	step := line_step(a)
	shell.draw_text(&a.shell, r.x + MARGIN, r.y + MARGIN, "ACP", muted)
	cols := max(int((r.w - 2 * MARGIN) / max(glyph_w(a), 1)), 4)
	total := len(a.editor.acp_sessions)
	active := editor.acp_dock_active(&a.editor)
	separator := dim_color(muted, bg)
	card_h := acp_dock_card_h(step)
	for i in 0 ..< total {
		ct := acp_dock_card_top(r, step, i)
		if !acp_dock_card_fits(r, step, i) {
			shell.draw_text(&a.shell, r.x + MARGIN, r.y + r.h - step, fmt.tprintf("+%d more", total - i), muted)
			break
		}
		card, _ := editor.acp_dock_card(&a.editor, i)
		if i == active {
			shell.fill_rounded_rect(&a.shell, r.x + 4, ct, r.w - 8, card_h, 6, selection)
			shell.fill_rect(&a.shell, r.x + 4, ct, 3, card_h, accent)
		}
		// Client logo (Rust dock card): one text line tall, right edge of the card.
		text_cols := cols - 2
		if logo := editor.acp_dock_logo(&a.editor, i); len(logo) > 0 {
			text_cols = cols - 5
			shell.draw_asset_icon(
				&a.shell,
				logo,
				r.x + r.w - MARGIN - step - 4,
				ct + 2,
				step,
				fg if i == active else muted,
			)
		}
		// Session name, the client it runs, then its state (and mode).
		text_x := r.x + MARGIN + 4
		shell.draw_text(&a.shell, text_x, ct + 2, clip_cols(card.name, text_cols), fg if i == active else muted)
		shell.draw_text(&a.shell, text_x, ct + 2 + step, clip_cols(card.client, text_cols), muted)
		if len(card.status) > 0 {
			shell.draw_text(&a.shell, text_x, ct + 2 + step * 2, clip_cols(card.status, cols - 2), muted)
		}
		if i + 1 < total {
			shell.fill_rect(&a.shell, r.x + MARGIN, ct + card_h + ACP_DOCK_CARD_GAP * 0.5, r.w - 2 * MARGIN, 1, separator)
		}
	}
}

// ACP Dock card geometry, shared by the painter and the mouse hit-test: three text lines (session,
// client, state) per card, a gap with a thin separator between cards.
ACP_DOCK_CARD_GAP :: f32(8)

@(private)
acp_dock_card_h :: proc(step: f32) -> f32 {
	return step * 3 + 6
}

// Top of card `i` in the Dock rectangle `r`.
@(private)
acp_dock_card_top :: proc(r: Rect, step: f32, i: int) -> f32 {
	return r.y + MARGIN + step * 1.5 + f32(i) * (acp_dock_card_h(step) + ACP_DOCK_CARD_GAP)
}

// Cards that do not fit are summarised as "+N more" and cannot be clicked.
@(private)
acp_dock_card_fits :: proc(r: Rect, step: f32, i: int) -> bool {
	return acp_dock_card_top(r, step, i) + acp_dock_card_h(step) <= r.y + r.h
}

// The card under window point (x, y): the card and the gap below it count.
@(private)
acp_dock_card_at :: proc(r: Rect, step: f32, count: int, x, y: f32) -> (index: int, ok: bool) {
	if !rect_has(r, x, y) {
		return 0, false
	}
	first := acp_dock_card_top(r, step, 0)
	if y < first {
		return 0, false
	}
	i := int((y - first) / (acp_dock_card_h(step) + ACP_DOCK_CARD_GAP))
	if i >= count || !acp_dock_card_fits(r, step, i) {
		return 0, false
	}
	return i, true
}

// Multicursor Mode: every linked cursor other than the primary one. Outlined cell in Normal /
// Visual, bar in Insert (same shape switch as the primary caret).
@(private)
draw_secondary_carets :: proc(a: ^App, b: ^model.Buffer) {
	starts, primary, ok := editor.multicursor_carets(&a.editor)
	if !ok || primary >= len(starts) {
		return
	}
	rel := b.text.cursor - starts[primary]
	shape := caret_shape(a)
	color := caret_color(a, shape)
	w, h := glyph_w(a), line_step(a)
	if shape == .Bar {
		w = caret_bar_width(a)
	}
	for start, i in starts {
		if i == primary {
			continue
		}
		x, y, visible := cell_origin(a, b, start + rel)
		if !visible {
			continue
		}
		if shape == .Bar {
			shell.fill_rounded_rect(&a.shell, x, y, w, h, a.settings.cursor_roundness, color)
			continue
		}
		shell.fill_rect(&a.shell, x, y, w, 1, color)
		shell.fill_rect(&a.shell, x, y + h - 1, w, 1, color)
		shell.fill_rect(&a.shell, x, y, 1, h, color)
		shell.fill_rect(&a.shell, x + w - 1, y, 1, h, color)
	}
}
