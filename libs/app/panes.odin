package app

import "core:fmt"
import "core:math"
import "libs:editor"
import "libs:model"
import "libs:shell"
import "libs:ui"

// Window layout: the Workspace Dock (when open) on the left, then the active Workspace's Panes
// split side by side (Vertical) or stacked (Horizontal). Each Pane is drawn through a shell
// viewport, so the buffer drawing code below sees a window the size of its Pane.

DOCK_COLS :: 24
PANE_GAP :: f32(1)
GOLDEN_RATIO :: f32(1.61803398875)
// Debug Layout column weights (Rust DEBUG_LAYOUT_*_WEIGHT): Breakpoints | editor | Locals.
DEBUG_LAYOUT_WEIGHTS :: [3]f32{1, 3, 2}

@(private)
Rect :: ui.Rect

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

// Workspace dock (left), ACP dock + Browser dock (right), and the mid column left for Panes (+ docked popup).
@(private)
dock_and_panes :: proc(a: ^App) -> (dock, panes: Rect) {
	ws, _, _, mid := layout_docks(a)
	return ws, mid
}

@(private)
layout_docks :: proc(a: ^App) -> (workspace_dock, acp_dock, browser_dock, panes: Rect) {
	area := content_rect(a)
	left_w: f32 = 0
	acp_w: f32 = 0
	browser_w: f32 = 0
	dock_w := min(f32(DOCK_COLS) * glyph_w(a) + 2 * MARGIN, area.w / 3)
	if editor.dock_open(&a.editor) {
		left_w = dock_w
	}
	if editor.acp_dock_open(&a.editor) {
		acp_w = dock_w
	}
	if editor.browser_dock_open(&a.editor) {
		browser_w = dock_w
	}
	workspace_dock = {area.x, area.y, left_w, area.h}
	right_x := area.x + area.w
	acp_dock = {right_x - acp_w, area.y, acp_w, area.h}
	if acp_w > 0 {
		right_x -= acp_w + PANE_GAP
	}
	browser_dock = {right_x - browser_w, area.y, browser_w, area.h}
	if browser_w > 0 {
		right_x -= browser_w + PANE_GAP
	}
	panes_x := area.x + left_w + (PANE_GAP if left_w > 0 else 0)
	panes = {panes_x, area.y, max(right_x - panes_x, 0), area.h}
	return
}

// Rust `popup_window_height`: ~2/5 of content, min 4 rows, max content-1 row, snapped to row height.
@(private)
popup_window_height :: proc(content_height, line_height: f32) -> f32 {
	row := max(line_height, 1)
	if content_height <= row {
		return content_height
	}
	desired := max(content_height * 2 / 5, row * 4)
	max_h := max(content_height - row, row)
	clamped := min(desired, max_h)
	rows := max(int(clamped / row), 1)
	return f32(rows) * row
}

// Docked runtime popup (not the picker): reserve a bottom band and shrink the Pane area above.
// Mirrors Rust `frame.rs` pane_height / popup_height split.
@(private)
split_for_popup :: proc(a: ^App, area: Rect) -> (panes, popup: Rect, show_popup: bool) {
	if !editor.popup_open(&a.editor) || editor.picker_open(&a.editor) {
		return area, {}, false
	}
	ph := popup_window_height(area.h, line_step(a))
	if ph <= 0 || ph >= area.h {
		return area, {}, false
	}
	panes = {area.x, area.y, area.w, area.h - ph}
	popup = {area.x, area.y + panes.h, area.w, ph}
	return panes, popup, true
}

// Active Popup Buffer when the docked popup is open.
@(private)
popup_buffer :: proc(a: ^App) -> ^model.Buffer {
	workspace := editor.active_workspace(&a.editor)
	if workspace == nil || !workspace.popup.open {
		return nil
	}
	return model.find_buffer(workspace, workspace.popup.buffer)
}

// Focused of exactly two panes gets ~61.8% of the free axis (total minus gap).
golden_split_size :: proc(total: f32) -> f32 {
	free := max(total - PANE_GAP, 1)
	active := math.round(free / GOLDEN_RATIO)
	return clamp(active, 1, free - 1)
}

// Rectangle of Pane `index` of `count` in `area`. With exactly two panes and golden ratio on,
// the focused pane takes the larger share of width (vertical split) or height (horizontal).
// When `weights` has one entry per pane, sizes follow those ratios (Debug Layout uses 1:3:2).
@(private)
pane_rect :: proc(
	area: Rect,
	index, count: int,
	split: model.Split_Orientation,
	active: int = 0,
	golden: bool = false,
	weights: []f32 = nil,
) -> Rect {
	if count <= 1 {
		return area
	}
	if len(weights) == count {
		return pane_rect_weighted(area, index, count, split, weights)
	}
	if count == 2 && golden && active >= 0 && active <= 1 {
		#partial switch split {
		case .Horizontal:
			active_h := golden_split_size(area.h)
			first_h := active_h if active == 0 else area.h - PANE_GAP - active_h
			if index == 0 {
				return {area.x, area.y, area.w, first_h}
			}
			return {area.x, area.y + first_h + PANE_GAP, area.w, area.h - first_h - PANE_GAP}
		}
		active_w := golden_split_size(area.w)
		first_w := active_w if active == 0 else area.w - PANE_GAP - active_w
		if index == 0 {
			return {area.x, area.y, first_w, area.h}
		}
		return {area.x + first_w + PANE_GAP, area.y, area.w - first_w - PANE_GAP, area.h}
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

@(private)
pane_rect_weighted :: proc(
	area: Rect,
	index, count: int,
	split: model.Split_Orientation,
	weights: []f32,
) -> Rect {
	sum: f32 = 0
	for w in weights {
		sum += max(w, 0)
	}
	if sum <= 0 {
		sum = f32(count)
	}
	#partial switch split {
	case .Horizontal:
		free := max(area.h - PANE_GAP * f32(count - 1), 1)
		y := area.y
		for i in 0 ..< count {
			h := math.round(free * max(weights[i], 0) / sum)
			if i == count - 1 {
				h = area.y + area.h - y
			}
			if i == index {
				return {area.x, y, area.w, max(h, 1)}
			}
			y += h + PANE_GAP
		}
	}
	free := max(area.w - PANE_GAP * f32(count - 1), 1)
	x := area.x
	for i in 0 ..< count {
		w := math.round(free * max(weights[i], 0) / sum)
		if i == count - 1 {
			w = area.x + area.w - x
		}
		if i == index {
			return {x, area.y, max(w, 1), area.h}
		}
		x += w + PANE_GAP
	}
	return area
}

// Golden off + 1:3:2 weights while Debug Layout owns three panes.
@(private)
pane_rect_for_app :: proc(a: ^App, area: Rect, index, count: int, split: model.Split_Orientation, active: int) -> Rect {
	golden := editor.golden_ratio_panes_enabled(&a.editor)
	weights: []f32
	if editor.debug_layout_active(&a.editor) && count == 3 {
		golden = false
		w := DEBUG_LAYOUT_WEIGHTS
		weights = w[:]
	}
	return pane_rect(area, index, count, split, active, golden, weights)
}

// Points drawing at a Pane. The buffer drawing code reserves a statusline row at the bottom of
// its "window", so the viewport extends one statusline height below the Pane (clipped content
// never reaches it). When `bottom_limit` >= 0, the viewport must stay above that Y (popup band).
@(private)
enter_pane :: proc(a: ^App, r: Rect, bottom_limit: f32 = -1) {
	h := r.h + status_height(a)
	if bottom_limit >= 0 {
		h = min(h, max(bottom_limit - r.y, 0))
	}
	shell.set_viewport(&a.shell, r.x, r.y, r.w, h)
}

// Rust `popup_content_rect`: inset so the grip and rounded chrome stay outside the buffer.
@(private)
popup_content_rect :: proc(popup: Rect) -> Rect {
	return {popup.x + 6, popup.y + 14, max(popup.w - 12, 0), max(popup.h - 20, 0)}
}

// Rounded fill + top grip (Rust `render_runtime_popup_overlay`). Fill uses window surface
// opacity so acrylic/mica show through — same as panes, not opaque overlay chrome.
@(private)
draw_popup_chrome :: proc(a: ^App, popup: Rect) {
	bg := theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND)
	fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	radius := a.settings.corner_radius
	shell.fill_rounded_rect(
		&a.shell,
		popup.x,
		popup.y,
		popup.w,
		popup.h,
		radius,
		shell.window_surface_color(bg, a.settings),
	)
	grip_w := f32(32)
	grip_h := f32(4)
	grip_x := popup.x + popup.w / 2 - grip_w / 2
	grip_y := popup.y + 6
	grip := theme_color_first(a, {"ui.border", "ui.pane.separator"}, dim_color(fg, bg))
	shell.fill_rounded_rect(
		&a.shell,
		grip_x,
		grip_y,
		grip_w,
		grip_h,
		2,
		shell.window_surface_color(grip, a.settings),
	)
}

// Rectangle of the focused surface: docked popup band when it holds focus, else the active Pane
// above the popup (Rust `active_viewport_height`).
@(private)
focused_pane_rect :: proc(a: ^App) -> Rect {
	_, area := dock_and_panes(a)
	panes, popup, show_popup := split_for_popup(a, area)
	if show_popup && editor.popup_focused(&a.editor) {
		return popup
	}
	count := max(editor.pane_count(&a.editor), 1)
	active := editor.pane_active_index(&a.editor)
	return pane_rect_for_app(a, panes, active, count, editor.pane_split_orientation(&a.editor), active)
}

// Cursor for the buffer being drawn: only the focused Pane shows it.
@(private)
pane_cursor :: proc(a: ^App) -> (line, col: int, ok: bool) {
	if !a.drawing_focused_pane {
		return 0, 0, false
	}
	return editor.cursor(&a.editor)
}

// Draws the Dock, every Pane (the focused one last, with its overlays), the docked popup band,
// and the separators. Popup height matches Rust `popup_window_height` (~2/5).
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
	ws_dock, acp_dock, browser_dock, area := layout_docks(a)
	panes_area, popup_area, show_popup := split_for_popup(a, area)
	popup_focus := show_popup && editor.popup_focused(&a.editor)
	pane_bottom := panes_area.y + panes_area.h if show_popup else f32(-1)
	if ws_dock.w > 0 {
		draw_dock(a, ws_dock)
	}
	if acp_dock.w > 0 {
		draw_acp_dock(a, acp_dock)
	}
	if browser_dock.w > 0 {
		draw_browser_dock(a, browser_dock)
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
	pane_inactive := theme_color_first(a, {"ui.pane.inactive", "ui.background"}, theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND))
	pane_border := theme_color_first(a, {"ui.pane.border", "ui.border", "ui.pane.separator"}, separator)
	pane_active_border := theme_color_first(a, {"ui.pane.active-border", "ui.cursor"}, separator)
	for i in 0 ..< count {
		if i == active {
			continue
		}
		b := model.find_buffer(workspace, workspace.panes[i].buffer)
		if b == nil {
			continue
		}
		r := pane_rect_for_app(a, panes_area, i, count, workspace.split, active)
		shell.fill_rect(&a.shell, r.x, r.y, r.w, r.h, shell.window_surface_color(pane_inactive, a.settings))
		draw_pane_edge(a, r, pane_border)
		enter_pane(a, r, pane_bottom)
		a.drawing_focused_pane = false
		draw_pane_buffer(a, b)
		shell.reset_viewport(&a.shell)
	}
	// Active Pane always draws its own Buffer; the popup is a separate bottom band.
	active_buf: ^model.Buffer = nil
	if count > 0 {
		active_buf = model.find_buffer(workspace, workspace.panes[active].buffer)
	}
	if active_buf != nil {
		active_r := pane_rect_for_app(a, panes_area, active, max(count, 1), workspace.split, active)
		if count > 1 {
			draw_pane_edge(a, active_r, pane_active_border)
		}
		enter_pane(a, active_r, pane_bottom)
		a.drawing_focused_pane = !popup_focus
		draw_pane_buffer(a, active_buf)
		if !popup_focus {
			draw_multicursor_washes(a, active_buf)
			draw_secondary_carets(a, active_buf)
			draw_overlays(a)
		}
		shell.reset_viewport(&a.shell)
	} else if !show_popup {
		draw_overlays(a)
	}
	if show_popup {
		draw_popup_chrome(a, popup_area)
		if pb := popup_buffer(a); pb != nil {
			content := popup_content_rect(popup_area)
			enter_pane(a, content)
			a.drawing_focused_pane = popup_focus
			draw_pane_buffer(a, pb)
			if popup_focus {
				draw_multicursor_washes(a, pb)
				draw_secondary_carets(a, pb)
				draw_overlays(a)
			}
			shell.reset_viewport(&a.shell)
		}
	}
	// Separators between Panes and docks.
	if ws_dock.w > 0 {
		shell.fill_rect(&a.shell, ws_dock.x + ws_dock.w, ws_dock.y, PANE_GAP, ws_dock.h, separator)
	}
	if acp_dock.w > 0 {
		shell.fill_rect(&a.shell, acp_dock.x - PANE_GAP, acp_dock.y, PANE_GAP, acp_dock.h, separator)
	}
	if browser_dock.w > 0 {
		shell.fill_rect(&a.shell, browser_dock.x - PANE_GAP, browser_dock.y, PANE_GAP, browser_dock.h, separator)
	}
	for i in 1 ..< count {
		r := pane_rect_for_app(a, panes_area, i, count, workspace.split, active)
		if workspace.split == .Horizontal {
			shell.fill_rect(&a.shell, r.x, r.y - PANE_GAP, r.w, PANE_GAP, separator)
		} else {
			shell.fill_rect(&a.shell, r.x - PANE_GAP, r.y, PANE_GAP, r.h, separator)
		}
	}
}

// 1px inset edge so inactive/active pane borders stay visible without eating the separator gap.
@(private)
draw_pane_edge :: proc(a: ^App, r: Rect, color: shell.Color) {
	if r.w <= 2 || r.h <= 2 {
		return
	}
	shell.fill_rect(&a.shell, r.x, r.y, r.w, 1, color)
	shell.fill_rect(&a.shell, r.x, r.y + r.h - 1, r.w, 1, color)
	shell.fill_rect(&a.shell, r.x, r.y, 1, r.h, color)
	shell.fill_rect(&a.shell, r.x + r.w - 1, r.y, 1, r.h, color)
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
		shell.draw_text(&a.shell, r.x + MARGIN, y, ui.clip_cols(label, cols), fg if i == window.active_workspace else muted)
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
	total := editor.acp_dock_count(&a.editor)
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
		shell.draw_text(&a.shell, text_x, ct + 2, ui.clip_cols(card.name, text_cols), fg if i == active else muted)
		shell.draw_text(&a.shell, text_x, ct + 2 + step, ui.clip_cols(card.client, text_cols), muted)
		if len(card.status) > 0 {
			shell.draw_text(&a.shell, text_x, ct + 2 + step * 2, ui.clip_cols(card.status, cols - 2), muted)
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

// Browser Dock (right): open Browser Buffers (`browser/buffer.svg` / `browser/tab.svg`) and
// Bookmarks (`browser/bookmark.svg`) from `assets/browser/`.
@(private)
draw_browser_dock :: proc(a: ^App, r: Rect) {
	bg := theme_color_first(
		a,
		{"ui.browser-dock.background", "ui.workspace-dock.background", "ui.dock.background"},
		theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND),
	)
	fg := theme_color_first(
		a,
		{"ui.browser-dock.foreground", "ui.workspace-dock.foreground"},
		theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND),
	)
	muted := theme_color_first(a, {"ui.browser-dock.muted", "ui.workspace-dock.muted"}, dim_color(fg, bg))
	selection := theme_color_first(
		a,
		{"ui.browser-dock.selection", "ui.workspace-dock.selection", "ui.selection"},
		shell.DEFAULT_PICKER_SEL,
	)
	accent := theme_color_first(
		a,
		{"ui.browser-dock.accent", "ui.workspace-dock.accent", "ui.cursor"},
		shell.DEFAULT_CURSOR,
	)
	shell.fill_rect(&a.shell, r.x, r.y, r.w, r.h, bg)
	if editor.browser_dock_focused(&a.editor) {
		shell.fill_rect(&a.shell, r.x, r.y, 2, r.h, accent)
	}
	step := line_step(a)
	shell.draw_text(&a.shell, r.x + MARGIN, r.y + MARGIN, "Browser", muted)
	entries := editor.browser_dock_entries(&a.editor, context.temp_allocator)
	active := editor.browser_dock_active(&a.editor)
	icon_size := step * 0.85
	text_x := r.x + MARGIN + icon_size + 6
	cols := max(int((r.x + r.w - MARGIN - text_x) / max(glyph_w(a), 1)), 4)
	y := r.y + MARGIN + step * 1.5
	for entry, i in entries {
		if y + step > r.y + r.h {
			shell.draw_text(&a.shell, r.x + MARGIN, r.y + r.h - step, fmt.tprintf("+%d more", len(entries) - i), muted)
			break
		}
		if i == active {
			shell.fill_rounded_rect(&a.shell, r.x + 4, y - 2, r.w - 8, step, 4, selection)
			shell.fill_rect(&a.shell, r.x + 4, y - 2, 3, step, accent)
		}
		tint := fg if i == active else muted
		if len(entry.icon) > 0 {
			shell.draw_asset_icon(&a.shell, entry.icon, r.x + MARGIN + 2, y + (step - icon_size) * 0.5 - 2, icon_size, tint)
		}
		shell.draw_text(&a.shell, text_x, y, ui.clip_cols(entry.label, cols), tint)
		y += step
	}
}

// Multicursor Mode: translucent wash over every linked match (including the seed). Drawn after
// glyphs with an alpha colour so text stays readable — opaque `ui.selection` here blots glyphs.
@(private)
draw_multicursor_washes :: proc(a: ^App, b: ^model.Buffer) {
	starts, _, ok := editor.multicursor_carets(&a.editor)
	if !ok {
		return
	}
	span := editor.multicursor_span(&a.editor)
	if span <= 0 {
		return
	}
	color := theme_color(
		a,
		"ui.multicursor.match",
		theme_color(a, "ui.yank-flash", theme_color(a, "ui.show-paren.match", shell.DEFAULT_PICKER_SEL)),
	)
	cw, step := glyph_w(a), line_step(a)
	for start in starts {
		end := start + span
		sx, sy, sok := cell_origin(a, b, start)
		if !sok {
			continue
		}
		ex, ey, eok := cell_origin(a, b, end)
		if eok && ey == sy {
			shell.fill_rect(&a.shell, sx, sy, max(ex - sx, cw), step, color)
			continue
		}
		shell.fill_rect(&a.shell, sx, sy, f32(span) * cw, step, color)
	}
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
	secondary: ui.Caret_Shape = .Bar if shape == .Bar else .Outline
	for start, i in starts {
		if i == primary {
			continue
		}
		if x, y, visible := cell_origin(a, b, start + rel); visible {
			ui.caret(&a.ui, x, y, secondary, color)
		}
	}
}
