package app

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:shell"
import "libs:ui"

// Floating overlays: autocomplete (Rust chrome.rs) and hover (Rust overlays.rs). Layout and data
// live here; every shape is a `libs/ui` widget.

OVERLAY_PAD :: f32(8)
AUTOCOMPLETE_MAX_COLS :: 56
AUTOCOMPLETE_MIN_COLS :: 12
AUTOCOMPLETE_DOCS_MIN_COLS :: 24
HOVER_MAX_COLS :: 72
HOVER_MAX_LINES :: 10
BUFFER_PANEL_MAX_LINES :: 6

@(private)
draw_overlays :: proc(a: ^App) {
	focused := editor.focused_buffer(&a.editor)
	if focused != nil && focused.kind != .Picker && !editor.picker_open(&a.editor) {
		draw_buffer_panel(a, focused)
		if editor.autocomplete_open(&a.editor) {
			draw_autocomplete(a, focused)
		}
		if editor.hover_visible(&a.editor) {
			draw_hover(a, focused)
		}
	}
	draw_notifications(a)
}

// Where floating popups may go: the pane, above the statusline.
@(private)
overlay_bounds :: proc(a: ^App) -> Rect {
	width, height := shell.output_size(&a.shell)
	return {0, 0, width, height - status_height(a)}
}

@(private)
display_col_at :: proc(b: ^buffer.Buffer, offset: int) -> int {
	col := 0
	for i in buffer.line_start(b, offset) ..< offset {
		ch := buffer.byte_at(b, i)
		switch {
		case ch == '\t':
			col += TAB_WIDTH - (col % TAB_WIDTH)
		case ch & 0xC0 == 0x80:
		case ch < 0x20 || ch == 0x7f:
			col += 2
		case:
			col += 1
		}
	}
	return col
}

@(private)
cell_origin :: proc(a: ^App, b: ^model.Buffer, offset: int) -> (x, y: f32, ok: bool) {
	line, _ := buffer.line_col(&b.text, offset)
	scroll := b.scroll_line
	page := visible_page_lines(a)
	if line < scroll || line >= scroll + page {
		return 0, 0, false
	}
	gutter := gutter_layout(a, scroll, page, buffer.line_count(&b.text), b.kind)
	if !b.line_wrap {
		x = gutter.text_x + f32(display_col_at(&b.text, offset)) * glyph_w(a)
		y = MARGIN + f32(line - scroll) * line_step(a)
		return x, y, true
	}
	width, _ := shell.output_size(&a.shell)
	wrap_cols := editor.wrap_columns_for_width(width, glyph_w(a), gutter.text_x)
	segs: [dynamic]editor.Wrap_Segment
	segs.allocator = context.temp_allocator
	visual := 0
	for row in scroll ..< line {
		text, _, row_ok := visible_line_text(&b.text, row)
		if !row_ok {
			return 0, 0, false
		}
		clear(&segs)
		editor.wrap_line_with_continuation(text, wrap_cols, &segs)
		visual += max(len(segs), 1)
	}
	text, line_start, line_ok := visible_line_text(&b.text, line)
	if !line_ok {
		return 0, 0, false
	}
	clear(&segs)
	editor.wrap_line_with_continuation(text, wrap_cols, &segs)
	col_byte := offset - line_start
	seg_i := editor.segment_index_for_rune(segs[:], editor.rune_index_for_byte(text, col_byte))
	if seg_i < 0 || seg_i >= len(segs) {
		seg_i = max(len(segs) - 1, 0)
	}
	visual += seg_i
	if visual >= page {
		return 0, 0, false
	}
	display := 0
	if len(segs) > 0 {
		display = editor.segment_display_col_for_byte(text, segs[seg_i], col_byte)
	}
	x = gutter.text_x + f32(display) * glyph_w(a)
	y = MARGIN + f32(visual) * line_step(a)
	return x, y, true
}

// --- Autocomplete ---------------------------------------------------------------------------

@(private)
autocomplete_icon_token :: proc(entry: editor.Autocomplete_Entry) -> string {
	#partial switch entry.provider {
	case .Lsp:
		return editor.lsp_kind_color_token(entry.kind)
	case .Snippets:
		return "syntax.special"
	case .Buffer:
		return "syntax.variable"
	case .Plugin:
		return "syntax.function"
	}
	return "ui.autocomplete.foreground"
}

// Icon uses the primary LSP kind token; trailing kind label uses the secondary (leftover theme keys).
@(private)
autocomplete_icon_color :: proc(a: ^App, entry: editor.Autocomplete_Entry, fallback: shell.Color) -> shell.Color {
	if entry.provider == .Lsp {
		return theme_color(a, editor.lsp_kind_color_token(entry.kind), fallback)
	}
	return theme_color(a, autocomplete_icon_token(entry), fallback)
}

@(private)
autocomplete_trailing_color :: proc(a: ^App, entry: editor.Autocomplete_Entry, fallback: shell.Color) -> shell.Color {
	if entry.provider == .Lsp {
		return theme_color(a, editor.lsp_kind_trailing_token(entry.kind), fallback)
	}
	return fallback
}

@(private)
draw_autocomplete :: proc(a: ^App, focused: ^model.Buffer) {
	e := &a.editor
	c := &a.ui
	p := c.style.autocomplete
	count := editor.autocomplete_match_count(e)
	if count == 0 {
		return
	}
	scroll := editor.autocomplete_scroll(e)
	selected := editor.autocomplete_selected(e)
	rows := min(count - scroll, editor.AUTOCOMPLETE_ROWS)
	if rows <= 0 {
		return
	}
	docs_focused := editor.autocomplete_docs_focused(e)
	cw := c.style.cell_w
	step := c.style.line_h

	items := make([dynamic]ui.List_Row, 0, rows, context.temp_allocator)
	label_cols := AUTOCOMPLETE_MIN_COLS
	detail_cols := 0
	kind_cols := 0
	for i in scroll ..< scroll + rows {
		entry, ok := editor.autocomplete_entry(e, i)
		if !ok {
			append(&items, ui.List_Row{})
			continue
		}
		icon, _ := utf8.decode_rune_in_string(entry.item_icon)
		row := ui.List_Row {
			icon       = icon if len(entry.item_icon) > 0 else 0,
			icon_color = autocomplete_icon_color(a, entry, p.foreground),
			label      = entry.label,
			detail     = entry.detail,
		}
		if len(entry.kind_label) > 0 {
			row.trailing = fmt.tprintf("(%s)", entry.kind_label)
			row.trailing_color = autocomplete_trailing_color(a, entry, p.muted)
			kind_cols = max(kind_cols, utf8.rune_count_in_string(row.trailing))
		}
		append(&items, row)
		head := ui.LIST_ICON_COLS + utf8.rune_count_in_string(entry.label)
		label_cols = max(label_cols, min(head, AUTOCOMPLETE_MAX_COLS))
		detail_cols = max(detail_cols, utf8.rune_count_in_string(entry.detail))
	}
	if detail_cols > 0 {
		detail_cols = min(detail_cols, max(AUTOCOMPLETE_MAX_COLS - label_cols - kind_cols, 8))
	}
	list_cols := label_cols + (detail_cols + 1 if detail_cols > 0 else 0) + kind_cols + 2
	list_w := f32(list_cols) * cw + 24

	docs_w: f32 = 0
	docs_body: [dynamic]string
	docs_body.allocator = context.temp_allocator
	if docs_focused {
		if entry, ok := editor.autocomplete_entry(e, selected); ok {
			append(&docs_body, fmt.tprintf("%s %s", entry.item_icon, entry.label))
			meta := entry.provider_label
			if len(entry.detail) > 0 {
				meta = fmt.tprintf("%s · %s", entry.provider_label, entry.detail)
			}
			append(&docs_body, meta)
			append(&docs_body, "")
			it := ui.wrap_iter(entry.documentation if len(entry.documentation) > 0 else "(no documentation)", AUTOCOMPLETE_DOCS_MIN_COLS)
			for line in ui.wrap_next(&it) {
				append(&docs_body, line)
				if len(docs_body) >= rows + 2 {
					break
				}
			}
			docs_cols := AUTOCOMPLETE_DOCS_MIN_COLS
			for line in docs_body {
				docs_cols = max(docs_cols, utf8.rune_count_in_string(line))
			}
			docs_w = f32(min(docs_cols, 48)) * cw + 20
		}
	}

	body_rows := max(rows, min(len(docs_body), rows + 2))
	h := f32(body_rows) * step + 18
	w := list_w + (1 + docs_w if docs_w > 0 else 0)

	anchor := min(e.autocomplete.anchor, focused.text.cursor)
	ax, ay, visible := cell_origin(a, focused, anchor)
	if !visible {
		return
	}
	x, y := ui.place_popup(c, ax, ay, w, h, overlay_bounds(a), false, 3)
	ui.panel(c, {x, y, w, h}, p, focused = docs_focused, accent_bar = true)
	ui.list(c, {x + 6, y + OVERLAY_PAD, list_w - 12, f32(rows) * step}, items[:], selected - scroll, p, label_cols - ui.LIST_ICON_COLS)

	if docs_w > 0 {
		ui.vline(c, x + list_w, y + 8, h - 16, p.border)
		ui.fill(c, {x + list_w + 1, y + 1, docs_w - 1, h - 2}, p.inset)
		doc_y := y + OVERLAY_PAD
		for line, i in docs_body {
			if i >= body_rows {
				break
			}
			ui.text(c, x + list_w + 11, doc_y, ui.clip_cols(line, 46), p.foreground if i == 0 else p.muted)
			doc_y += step
		}
	}
}

// --- Hover ----------------------------------------------------------------------------------

@(private)
draw_hover :: proc(a: ^App, focused: ^model.Buffer) {
	e := &a.editor
	c := &a.ui
	p := c.style.hover
	n := editor.hover_provider_count(e)
	if n == 0 {
		return
	}
	provider_ptr, ok := editor.hover_current_provider_ptr(e)
	if !ok {
		return
	}
	provider := provider_ptr^
	editor.ensure_hover_provider_spans(e, provider_ptr)
	width, _ := shell.output_size(&a.shell)
	cw := c.style.cell_w
	step := c.style.line_h
	max_cols := clamp(int((width - 2 * MARGIN - 24) / max(cw, 1)), 28, HOVER_MAX_COLS)

	lines: [dynamic]string
	lines.allocator = context.temp_allocator
	it := ui.wrap_iter(provider.text, max_cols)
	for line in ui.wrap_next(&it) {
		append(&lines, line)
		if len(lines) == HOVER_MAX_LINES {
			break
		}
	}
	if len(lines) == 0 {
		append(&lines, "No hover details")
	}

	tab_labels := make([dynamic]string, 0, n, context.temp_allocator)
	for i in 0 ..< n {
		tp, _ := editor.hover_provider_at(e, i)
		append(&tab_labels, fmt.tprintf("%s %s", tp.icon, tp.label))
	}
	widest := max(44, ui.cols_in(c, ui.tabs_width(c, tab_labels[:])))
	for line in lines {
		widest = max(widest, utf8.rune_count_in_string(line))
	}

	tabs_h := step + 10
	h := tabs_h + f32(len(lines) + 2) * step + 22
	w := f32(min(widest, max_cols)) * cw + 28

	ax, ay, visible := cell_origin(a, focused, focused.text.cursor)
	if !visible {
		return
	}
	x, y := ui.place_popup(c, ax, ay, w, h, overlay_bounds(a), true, 6)

	focused_panel := editor.hover_focused(e)
	ui.panel(c, {x, y, w, h}, p, focused = focused_panel)
	ui.fill_rounded(c, {x + 1, y + 1, w - 2, tabs_h}, max(c.style.radius - 1, 0), p.inset)
	ui.hline(c, x + 1, y + tabs_h, w - 2, p.border)
	ui.tabs(c, x + 10, y + 6, tab_labels[:], editor.hover_provider_index(e), p)

	title_y := y + tabs_h + 8
	token := hover_title_token(focused)
	title := fmt.tprintf("%s %s", provider.icon, token if len(token) > 0 else provider.label)
	ui.text(c, x + 12, title_y, ui.clip_cols(title, max_cols - 12), p.foreground)
	ui.text_right(c, x + w - 12, title_y, "Focused" if focused_panel else "Preview", p.muted)

	body_color := p.foreground
	#partial switch provider.id {
	case .Diagnostics:
		body_color = theme_color(a, "ui.diagnostic.error", p.foreground)
	case .Signature:
		// Active parameter prefers `ui.hover.signature.active_parameter` (often bold).
		body_color = theme_color_first(
			a,
			{"ui.hover.signature.active_parameter", "syntax.function"},
			p.foreground,
		)
	case .Plugin:
		body_color = theme_color(a, "syntax.special", p.foreground)
	case .Test:
		body_color = p.muted
	}
	// LSP / signature markdown: cached treesitter spans (Rust hover parity).
	use_spans := len(provider_ptr.spans) > 0
	row_y := title_y + step
	for line in lines {
		if len(line) > 0 {
			if use_spans {
				line_start := int(uintptr(raw_data(line)) - uintptr(raw_data(provider.text)))
				if line_start < 0 || line_start > len(provider.text) {
					line_start = 0
				}
				draw_spans_line(a, line, line_start, x + 12, row_y, body_color, provider_ptr.spans[:])
			} else {
				ui.text(c, x + 12, row_y, line, body_color)
			}
		}
		row_y += step
	}
	footer := "Esc returns to the buffer" if focused_panel else "Run hover.focus to enter the panel"
	ui.text(c, x + 12, row_y, footer, p.muted)
}

// --- Notifications (toast stack) -------------------------------------------------------------
// Rewrite choice: paint records hit rects on App once; mouse dismisses by key; browser hides
// under those rects. MVP click = dismiss (no Rust action-enum maze). Action/path hooks later.

// One drawn toast card. `key` views the notification center entry until that toast is cleared.
Toast_Hit :: struct {
	key:  string,
	rect: Rect,
}

// Window point at the middle of the toast with `key` (Plays aim clicks with it).
toast_point :: proc(a: ^App, key: string) -> (x, y: f32, ok: bool) {
	for hit in a.toast_hits {
		if hit.key == key {
			return hit.rect.x + hit.rect.w * 0.5, hit.rect.y + hit.rect.h * 0.5, true
		}
	}
	return 0, 0, false
}

@(private)
draw_notifications :: proc(a: ^App) {
	clear(&a.toast_hits)
	items := editor.notifications_visible(&a.editor)
	if len(items) == 0 {
		return
	}
	c := &a.ui
	p := c.style.notification
	width, height := shell.window_output_size(&a.shell)
	card_w := min(f32(42) * c.style.cell_w + 28, width * 0.42)
	card_w = max(card_w, f32(28) * c.style.cell_w)
	gap := f32(8)
	y := height - status_height(a) - gap

	for entry in items {
		t := ui.Toast {
			title    = entry.title,
			status   = editor.notification_status_text(entry),
			body     = entry.body_lines[:min(len(entry.body_lines), editor.NOTIFICATION_MAX_BODY_LINES)],
			progress = -1,
			accent   = theme_color(a, editor.notification_severity_token(entry.severity), p.accent),
		}
		if entry.progress.has {
			switch {
			case entry.progress.percentage >= 0:
				t.progress = f32(entry.progress.percentage) / 100
			case !entry.active:
				t.progress = 1
			case:
				t.progress = 1.0 / 3
			}
			t.progress_fill = theme_color(a, "ui.notification.progress.fill", t.accent)
		}
		card_h := ui.toast_height(c, t)
		y -= card_h + gap
		if y < 8 {
			break
		}
		r := Rect{width - card_w - 12, y, card_w, card_h}
		append(&a.toast_hits, Toast_Hit{key = entry.key, rect = r})
		ui.toast(c, r, t, p)
	}
}

@(private)
hover_title_token :: proc(focused: ^model.Buffer) -> string {
	b := &focused.text
	start := b.cursor
	for start > 0 {
		ch := buffer.byte_at(b, start - 1)
		if ch >= '0' && ch <= '9' || ch >= 'A' && ch <= 'Z' || ch >= 'a' && ch <= 'z' || ch == '_' {
			start -= 1
			continue
		}
		break
	}
	end := b.cursor
	n := buffer.length(b)
	for end < n {
		ch := buffer.byte_at(b, end)
		if ch >= '0' && ch <= '9' || ch >= 'A' && ch <= 'Z' || ch >= 'a' && ch <= 'z' || ch == '_' {
			end += 1
			continue
		}
		break
	}
	text, ok := buffer.text_slice(b, start, end, context.temp_allocator)
	return text if ok else ""
}

// --- Buffer panel (set by the owning plugin through the Host_Api) ---------------------------

@(private)
buffer_panel_height :: proc(a: ^App) -> f32 {
	focused := editor.focused_buffer(&a.editor)
	if focused == nil || len(focused.panel_text) == 0 {
		return 0
	}
	rows := min(strings.count(focused.panel_text, "\n") + 1, BUFFER_PANEL_MAX_LINES)
	return f32(rows + 1) * line_step(a) + 2 * OVERLAY_PAD
}

@(private)
draw_buffer_panel :: proc(a: ^App, focused: ^model.Buffer) {
	if len(focused.panel_text) == 0 {
		return
	}
	c := &a.ui
	p := c.style.picker
	width, height := shell.output_size(&a.shell)
	step := c.style.line_h
	h := buffer_panel_height(a)
	y := height - status_height(a) - h
	panel_bg := theme_color_first(a, {"ui.panel.background", "ui.picker.background"}, p.background)
	header_bg := theme_color_first(a, {"ui.panel.header.background", "ui.hover.header.background"}, panel_bg)
	ui.fill(c, {0, y, width, h}, panel_bg)
	ui.fill(c, {0, y, width, step + OVERLAY_PAD}, header_bg)
	ui.hline(c, 0, y, width, p.border)

	row_y := y + OVERLAY_PAD
	ui.text(c, MARGIN, row_y, focused.panel_title, p.muted)
	row_y += step
	remaining := focused.panel_text
	drawn := 0
	for line in strings.split_lines_iterator(&remaining) {
		if drawn == BUFFER_PANEL_MAX_LINES {
			break
		}
		ui.text(c, MARGIN, row_y, line, p.foreground)
		row_y += step
		drawn += 1
	}
}
