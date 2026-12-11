package app

import "core:unicode/utf8"
import "libs:buffer"
import "libs:editor"
import "libs:input"
import "libs:model"
import "libs:shell"

// Mouse (Rust `shell_state_events.rs`): the app owns the layout, so it resolves window pixels to
// a dock row, a Pane and a byte offset, then hands the result to the editor (`editor/mouse.odin`).
// Differences from Rust, on purpose:
// - double-click selects a word and triple-click a line (Rust: double-click = line);
// - a drag that leaves the Pane keeps selecting and scrolls the Pane while held there;
// - the wheel scrolls the Pane under the pointer without taking focus, and keeps touchpad
//   fractions instead of rounding them away (Rust rounds each event, so slow swipes did nothing).

WHEEL_LINES :: 3
// How often a drag held past a Pane edge scrolls it, in ms.
DRAG_SCROLL_MS :: u64(40)

Mouse_State :: struct {
	// A left-button drag started in a text Pane.
	dragging:       bool,
	pane:           int,
	buffer:         model.Buffer_Id,
	anchor:         int,
	unit:           editor.Mouse_Unit,
	// Last pointer position, for drag autoscroll.
	x, y:           f32,
	// Wheel steps not yet turned into whole lines.
	wheel:          f32,
	last_scroll_ms: u64,
	// The ACP section the drag started in (drags in an ACP Buffer map pixels to section text).
	acp_section:    editor.Acp_Section,
}

// Applies the mouse events from this frame's poll, then scrolls a drag held past a Pane edge.
@(private)
handle_mouse :: proc(a: ^App) {
	for m in shell.mouse_events(&a.shell) {
		switch m.kind {
		case .Down:
			if m.button == .Left {
				mouse_down(a, m)
			}
		case .Move:
			a.mouse.x, a.mouse.y = m.x, m.y
			if a.mouse.dragging {
				mouse_drag_to(a, m.x, m.y)
			}
		case .Up:
			if m.button == .Left {
				a.mouse.dragging = false
			}
		case .Wheel:
			mouse_wheel(a, m)
		}
	}
	mouse_drag_autoscroll(a)
}

@(private)
mouse_down :: proc(a: ^App, m: input.Mouse) {
	a.mouse.dragging = false
	e := &a.editor
	// One hit path: toast dismiss (last paint rects) → picker row accept → docks/panes.
	// Click on a toast dismisses it (MVP). Click on a picker row accepts like Enter.
	for i := 0; i < len(a.toast_hits); i += 1 {
		hit := a.toast_hits[i]
		if !rect_has(hit.rect, m.x, m.y) {
			continue
		}
		key := hit.key
		// Drop the hit before free — `Toast_Hit.key` views the notification entry.
		ordered_remove(&a.toast_hits, i)
		_ = editor.notification_clear(e, key)
		return
	}
	if editor.picker_open(e) {
		if row, ok := picker_row_at(a, m.x, m.y); ok {
			_ = editor.picker_activate_row(e, row)
		}
		return
	}
	ws_dock, acp_dock, browser_dock, area := layout_docks(a)
	panes_area, popup_area, show_popup := split_for_popup(a, area)
	if ws_dock.w > 0 && rect_has(ws_dock, m.x, m.y) {
		if workspace := model.active_workspace(&e.model); workspace != nil && workspace.popup.open {
			workspace.popup.focused = false
		}
		// Rows as draw_dock lays them out.
		step := line_step(a)
		first := ws_dock.y + MARGIN + step * 1.5
		if m.y >= first {
			editor.switch_workspace(e, int((m.y - first) / step))
		}
		return
	}
	if acp_dock.w > 0 && rect_has(acp_dock, m.x, m.y) {
		if workspace := model.active_workspace(&e.model); workspace != nil && workspace.popup.open {
			workspace.popup.focused = false
		}
		// Cards as draw_acp_dock lays them out: a click opens that session's ACP Buffer.
		if card, hit := acp_dock_card_at(acp_dock, line_step(a), editor.acp_dock_count(e), m.x, m.y); hit {
			if editor.acp_activate(e, card) {
				editor.acp_dock_focus(e)
			}
		}
		return
	}
	if browser_dock.w > 0 && rect_has(browser_dock, m.x, m.y) {
		if workspace := model.active_workspace(&e.model); workspace != nil && workspace.popup.open {
			workspace.popup.focused = false
		}
		step := line_step(a)
		first := browser_dock.y + MARGIN + step * 1.5
		if m.y >= first {
			editor.browser_dock_activate(e, int((m.y - first) / step))
		}
		return
	}
	// Rust `in_popup`: click in the bottom band focuses the docked popup.
	if show_popup && rect_has(popup_area, m.x, m.y) {
		if workspace := model.active_workspace(&e.model); workspace != nil {
			workspace.popup.focused = true
		}
		b := popup_buffer(a)
		if b == nil ||
		   b.kind == .Terminal ||
		   b.kind == .Rex ||
		   b.kind == .Picker ||
		   b.kind == .Browser ||
		   (b.kind == .Image && b.image_mode == .Rendered) {
			return
		}
		if b.kind == .Acp {
			mouse_down_acp(a, m, -1, popup_area, b)
			return
		}
		offset := text_offset_at(a, b, popup_area, m.x, m.y)
		unit := editor.Mouse_Unit.Char
		switch {
		case m.clicks >= 3:
			unit = .Line
		case m.clicks == 2:
			unit = .Word
		}
		if .Shift in m.mods && editor.mode(e) == .Visual {
			editor.mouse_select(e, editor.visual_anchor(e), offset, .Char)
		} else if unit == .Char {
			editor.mouse_place_cursor(e, offset)
		} else {
			editor.mouse_select(e, offset, offset, unit)
		}
		a.mouse = {
			dragging       = true,
			pane           = -1,
			buffer         = b.id,
			anchor         = offset,
			unit           = unit,
			x              = m.x,
			y              = m.y,
			wheel          = a.mouse.wheel,
			last_scroll_ms = shell.ticks_ms(),
		}
		return
	}
	index, r, ok := pane_at(a, panes_area, m.x, m.y)
	if !ok {
		return
	}
	editor.focus_pane(e, index)
	b := editor.focused_buffer(e)
	if b != nil && b.kind == .Acp {
		mouse_down_acp(a, m, index, r, b)
		return
	}
	if b != nil && b.kind == .Browser {
		// Header rows (URL/title): focus the inline URL input. Page body: focus the WebView.
		page := browser_page_rect(a, r)
		if m.y < f32(page.y) {
			browser_click_header(a)
		} else {
			editor.browser_focus_page(e)
		}
		return
	}
	if b == nil ||
	   b.kind == .Terminal ||
	   b.kind == .Rex ||
	   b.kind == .Picker ||
	   (b.kind == .Image && b.image_mode == .Rendered) {
		return
	}
	offset := text_offset_at(a, b, r, m.x, m.y)
	unit := editor.Mouse_Unit.Char
	switch {
	case m.clicks >= 3:
		unit = .Line
	case m.clicks == 2:
		unit = .Word
	}
	if .Shift in m.mods && editor.mode(e) == .Visual {
		// Shift+click extends the selection from its anchor.
		editor.mouse_select(e, editor.visual_anchor(e), offset, .Char)
	} else if unit == .Char {
		editor.mouse_place_cursor(e, offset)
	} else {
		editor.mouse_select(e, offset, offset, unit)
	}
	a.mouse = {
		dragging       = true,
		pane           = index,
		buffer         = b.id,
		anchor         = offset,
		unit           = unit,
		x              = m.x,
		y              = m.y,
		wheel          = a.mouse.wheel,
		last_scroll_ms = shell.ticks_ms(),
	}
}

// A click in an ACP Buffer: focuses the section under the pointer and maps the pixel to its text
// (the rows the painter last drew, see `Acp_Geometry`). A drag from here selects in Plan / Output,
// or in the Input as in any Buffer.
@(private)
mouse_down_acp :: proc(a: ^App, m: input.Mouse, pane: int, r: Rect, b: ^model.Buffer) {
	e := &a.editor
	session := editor.acp_focused_session(e)
	if session == nil {
		return
	}
	lx, ly := m.x - r.x, m.y - r.y
	section, found := editor.acp_section_at(session, lx, ly)
	if !found {
		return
	}
	anchor := 0
	unit := editor.Mouse_Unit.Char
	switch {
	case m.clicks >= 3:
		unit = .Line
	case m.clicks == 2:
		unit = .Word
	}
	if section == .Input {
		anchor = session.transcript_len + editor.acp_input_offset_at(session, editor.acp_input(e, session), lx, ly)
		if unit == .Char {
			// Char click enters Insert so Ctrl+Shift+V, `/`, and `@` hit the ACP input paths.
			editor.acp_input_enter_insert_at(e, anchor)
		} else {
			editor.acp_section_focus(e, .Input)
			editor.mouse_select(e, anchor, anchor, unit)
		}
	} else {
		offset, hit := editor.acp_read_offset_at(session, section, lx, ly)
		if !hit {
			editor.acp_section_focus(e, section)
			return
		}
		editor.acp_read_click(e, section, offset)
		anchor = offset
		unit = .Char
	}
	a.mouse = {
		dragging       = true,
		pane           = pane,
		buffer         = b.id,
		anchor         = anchor,
		unit           = unit,
		x              = m.x,
		y              = m.y,
		wheel          = a.mouse.wheel,
		last_scroll_ms = shell.ticks_ms(),
		acp_section    = section,
	}
}

// Extends an ACP drag to the text under window point (x, y) of the Pane `r`.
@(private)
acp_drag_to :: proc(a: ^App, r: Rect, x, y: f32) {
	e := &a.editor
	session := editor.acp_focused_session(e)
	if session == nil {
		a.mouse.dragging = false
		return
	}
	lx, ly := x - r.x, y - r.y
	section := a.mouse.acp_section
	if section == .Input {
		offset := session.transcript_len + editor.acp_input_offset_at(session, editor.acp_input(e, session), lx, ly)
		if offset != a.mouse.anchor || a.mouse.unit != .Char {
			editor.mouse_select(e, a.mouse.anchor, offset, a.mouse.unit)
		}
		return
	}
	if offset, hit := editor.acp_read_offset_at(session, section, lx, ly); hit {
		editor.acp_read_drag(e, section, a.mouse.anchor, offset)
	}
}

// Extends the drag selection to the text under (x, y), clamped to the Pane's rows.
@(private)
mouse_drag_to :: proc(a: ^App, x, y: f32) {
	e := &a.editor
	b := editor.focused_buffer(e)
	if b == nil || b.id != a.mouse.buffer {
		a.mouse.dragging = false
		return
	}
	_, _, _, area := layout_docks(a)
	panes_area, popup_area, show_popup := split_for_popup(a, area)
	r: Rect
	if a.mouse.pane < 0 {
		if !show_popup || !editor.popup_focused(e) {
			a.mouse.dragging = false
			return
		}
		r = popup_area
	} else {
		if editor.pane_active_index(e) != a.mouse.pane {
			a.mouse.dragging = false
			return
		}
		r = pane_rect(
			panes_area,
			a.mouse.pane,
			max(editor.pane_count(e), 1),
			editor.pane_split_orientation(e),
			editor.pane_active_index(e),
			editor.golden_ratio_panes_enabled(e),
		)
	}
	if b.kind == .Acp {
		acp_drag_to(a, r, x, y)
		return
	}
	offset := text_offset_at(a, b, r, x, y)
	if offset == a.mouse.anchor && a.mouse.unit == .Char {
		return
	}
	editor.mouse_select(e, a.mouse.anchor, offset, a.mouse.unit)
}

// While a drag is held above or below its Pane, scrolls one line per DRAG_SCROLL_MS and extends
// the selection to the newly shown edge line.
@(private)
mouse_drag_autoscroll :: proc(a: ^App) {
	if !a.mouse.dragging {
		return
	}
	e := &a.editor
	b := editor.focused_buffer(e)
	if b == nil || b.id != a.mouse.buffer {
		a.mouse.dragging = false
		return
	}
	_, _, _, area := layout_docks(a)
	panes_area, popup_area, show_popup := split_for_popup(a, area)
	r: Rect
	if a.mouse.pane < 0 {
		if !show_popup {
			return
		}
		r = popup_area
	} else {
		r = pane_rect(
			panes_area,
			a.mouse.pane,
			max(editor.pane_count(e), 1),
			editor.pane_split_orientation(e),
			editor.pane_active_index(e),
			editor.golden_ratio_panes_enabled(e),
		)
	}
	if b.kind == .Acp {
		mouse_drag_autoscroll_acp(a, r)
		return
	}
	delta := 0
	if a.mouse.y < r.y + MARGIN {
		delta = -1
	} else if a.mouse.y > r.y + r.h - status_height(a) {
		delta = 1
	}
	now := shell.ticks_ms()
	if delta == 0 || now - a.mouse.last_scroll_ms < DRAG_SCROLL_MS {
		return
	}
	a.mouse.last_scroll_ms = now
	if editor.scroll_buffer_view(e, b, delta) {
		mouse_drag_to(a, a.mouse.x, a.mouse.y)
	}
}

// A drag in Plan or Output held above or below its rows scrolls it, a row per DRAG_SCROLL_MS.
@(private)
mouse_drag_autoscroll_acp :: proc(a: ^App, r: Rect) {
	e := &a.editor
	session := editor.acp_focused_session(e)
	if session == nil || a.mouse.acp_section == .Input {
		return
	}
	body := session.geom.bodies[a.mouse.acp_section]
	ly := a.mouse.y - r.y
	step := session.geom.step
	delta := f32(0)
	if ly < body.y {
		delta = -step
	} else if ly > body.y + body.h {
		delta = step
	}
	now := shell.ticks_ms()
	if delta == 0 || now - a.mouse.last_scroll_ms < DRAG_SCROLL_MS {
		return
	}
	a.mouse.last_scroll_ms = now
	if editor.acp_wheel(session, a.mouse.acp_section, delta) {
		mouse_drag_to(a, a.mouse.x, a.mouse.y)
	}
}

@(private)
mouse_wheel :: proc(a: ^App, m: input.Mouse) {
	e := &a.editor
	a.mouse.wheel += m.wheel
	steps := int(a.mouse.wheel)
	if steps == 0 {
		return
	}
	a.mouse.wheel -= f32(steps)
	lines := -steps * WHEEL_LINES
	if editor.picker_open(e) {
		editor.picker_move(e, lines)
		return
	}
	_, _, _, area := layout_docks(a)
	panes_area, popup_area, show_popup := split_for_popup(a, area)
	// Wheel over the docked popup scrolls that Buffer; panes only live above it.
	if show_popup && rect_has(popup_area, m.x, m.y) {
		b := popup_buffer(a)
		if b == nil {
			return
		}
		#partial switch b.kind {
		case .Terminal, .Rex:
			if editor.popup_focused(e) {
				editor.terminal_wheel(e, lines)
			}
		case .Acp:
			if editor.popup_focused(e) {
				mouse_wheel_acp(a, m, popup_area, b, lines)
			}
		case .Picker, .Browser:
		case:
			editor.scroll_buffer_view(e, b, lines)
		}
		return
	}
	index, r, ok := pane_at(a, panes_area, m.x, m.y)
	if !ok {
		return
	}
	workspace := editor.active_workspace(e)
	b := model.find_buffer(workspace, workspace.panes[index].buffer)
	if b == nil {
		return
	}
	#partial switch b.kind {
	case .Terminal, .Rex:
		editor.terminal_wheel(e, lines)
	case .Acp:
		mouse_wheel_acp(a, m, r, b, lines)
	case .Picker, .Browser:
	case:
		editor.scroll_buffer_view(e, b, lines)
	}
}

// The wheel over an ACP Buffer scrolls the section under the pointer (Output when the pointer is
// on none), by the Output rows themselves — the Buffer's own scroll line plays no part. The
// Input keeps its caret in view and does not scroll with the wheel.
@(private)
mouse_wheel_acp :: proc(a: ^App, m: input.Mouse, r: Rect, b: ^model.Buffer, lines: int) {
	e := &a.editor
	session := editor.acp_focused_session(e)
	focused := editor.focused_buffer(e)
	if session == nil || focused == nil || focused.id != b.id {
		return
	}
	section, found := editor.acp_section_at(session, m.x - r.x, m.y - r.y)
	if !found {
		section = .Output
	}
	editor.acp_wheel(session, section, f32(lines) * session.geom.step)
}

// The Pane under (x, y) in `area`, with its rectangle.
@(private)
pane_at :: proc(a: ^App, area: Rect, x, y: f32) -> (index: int, r: Rect, ok: bool) {
	workspace := editor.active_workspace(&a.editor)
	if workspace == nil {
		return
	}
	count := max(len(workspace.panes), 1)
	active := workspace.active_pane
	golden := editor.golden_ratio_panes_enabled(&a.editor)
	for i in 0 ..< len(workspace.panes) {
		pr := pane_rect(area, i, count, workspace.split, active, golden)
		if rect_has(pr, x, y) {
			return i, pr, true
		}
	}
	return
}

@(private)
rect_has :: proc(r: Rect, x, y: f32) -> bool {
	return x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h
}

// Byte offset of the character under window point (x, y) in `b` drawn in Pane `r`. Points above
// or below the text rows clamp to the first or last visible row; left of the text, to column 0.
@(private)
text_offset_at :: proc(a: ^App, b: ^model.Buffer, r: Rect, x, y: f32) -> int {
	// Measure inside the Pane's viewport, as drawing does.
	enter_pane(a, r)
	defer shell.reset_viewport(&a.shell)
	page := visible_page_lines(a)
	total := buffer.line_count(&b.text)
	gutter := gutter_layout(a, b.scroll_line, page, total, b.kind)
	text_x := gutter.text_x
	if b.kind == .Directory {
		text_x += 2 * glyph_w(a)
	}
	step := line_step(a)
	visual_row := clamp(int((y - r.y - MARGIN) / step), 0, page - 1)
	col := max(int((x - r.x - text_x) / glyph_w(a)), 0)

	if !b.line_wrap {
		row := clamp(b.scroll_line + visual_row, 0, max(total - 1, 0))
		return line_offset_for_display(&b.text, row, 0, -1, col)
	}
	width, _ := shell.output_size(&a.shell)
	cols := editor.wrap_columns_for_width(width, glyph_w(a), gutter.text_x)
	segs: [dynamic]editor.Wrap_Segment
	segs.allocator = context.temp_allocator
	remaining := visual_row
	last := 0
	for row in b.scroll_line ..< total {
		line, start, ok := visible_line_text(&b.text, row)
		if !ok {
			break
		}
		clear(&segs)
		editor.wrap_line_with_continuation(line, cols, &segs)
		if remaining < len(segs) {
			seg := segs[remaining]
			return line_offset_for_display(&b.text, row, seg.start_byte, seg.end_byte, col)
		}
		remaining -= len(segs)
		last = start + len(line)
	}
	return last
}

// Byte offset on line `row` of the character at display column `col`, counted from byte
// `from` up to byte `to` (-1: the line end). Past the end it is the end.
@(private)
line_offset_for_display :: proc(b: ^buffer.Buffer, row, from, to, col: int) -> int {
	line, start, ok := visible_line_text(b, row)
	if !ok {
		return buffer.length(b)
	}
	end := len(line) if to < 0 else min(to, len(line))
	base := byte_col_to_display(line, from)
	i := from
	for i < end {
		_, size := utf8.decode_rune_in_string(line[i:])
		next := i + max(size, 1)
		if byte_col_to_display(line, next) - base > col {
			return start + i
		}
		i = next
	}
	return start + end
}

// Window point at the middle of ACP Dock card `index` (Plays aim clicks with it).
acp_dock_card_point :: proc(a: ^App, index: int) -> (x, y: f32) {
	_, dock, _, _ := layout_docks(a)
	step := line_step(a)
	return dock.x + dock.w * 0.5, acp_dock_card_top(dock, step, index) + acp_dock_card_h(step) * 0.5
}

// Window point of (`lx`, `ly`) in the focused Pane's own coordinates, where the ACP sections'
// `Acp_Geometry` lives.
acp_pane_point :: proc(a: ^App, lx, ly: f32) -> (x, y: f32) {
	r := focused_pane_rect(a)
	return r.x + lx, r.y + ly
}

// Window point at the middle of the text cell `col` on visual row `row` of Pane `pane` (Plays
// aim clicks with it).
cell_point :: proc(a: ^App, pane, row, col: int) -> (x, y: f32) {
	_, _, _, area := layout_docks(a)
	panes_area, _, _ := split_for_popup(a, area)
	active := editor.pane_active_index(&a.editor)
	r := pane_rect(
		panes_area,
		pane,
		max(editor.pane_count(&a.editor), 1),
		editor.pane_split_orientation(&a.editor),
		active,
		editor.golden_ratio_panes_enabled(&a.editor),
	)
	workspace := editor.active_workspace(&a.editor)
	text_x := f32(0)
	if workspace != nil && pane < len(workspace.panes) {
		if b := model.find_buffer(workspace, workspace.panes[pane].buffer); b != nil {
			enter_pane(a, r)
			text_x = gutter_layout(a, b.scroll_line, visible_page_lines(a), buffer.line_count(&b.text), b.kind).text_x
			shell.reset_viewport(&a.shell)
		}
	}
	return r.x + text_x + (f32(col) + 0.5) * glyph_w(a), r.y + MARGIN + (f32(row) + 0.5) * line_step(a)
}
