package app

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:shell"

// Floating overlays: autocomplete (Rust chrome.rs) and hover (Rust overlays.rs).

OVERLAY_PAD :: f32(8)
OVERLAY_GAP :: f32(6)
ACCENT_BAR_W :: f32(5)
AUTOCOMPLETE_MAX_COLS :: 56
AUTOCOMPLETE_MIN_COLS :: 12
AUTOCOMPLETE_DOCS_MIN_COLS :: 24
HOVER_MAX_COLS :: 72
HOVER_MAX_LINES :: 10
CALC_PANEL_MAX_LINES :: 6

@(private)
draw_overlays :: proc(a: ^App) {
	focused := editor.focused_buffer(&a.editor)
	if focused != nil && focused.kind != .Picker && !editor.picker_open(&a.editor) {
		draw_calculator_panel(a, focused)
		if editor.autocomplete_open(&a.editor) {
			draw_autocomplete(a, focused)
		}
		if editor.hover_visible(&a.editor) {
			draw_hover(a, focused)
		}
	}
	draw_notifications(a)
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

@(private)
place_panel :: proc(
	a: ^App,
	cx, cy, w, h: f32,
	prefer_above: bool,
	x_cells: int,
) -> (
	x, y: f32,
) {
	width, height := shell.output_size(&a.shell)
	limit_y := height - (line_step(a) + 4)
	step := line_step(a)
	below := cy + step + OVERLAY_GAP
	above := cy - h - OVERLAY_GAP
	switch {
	case prefer_above && above >= 8:
		y = above
	case below + h <= limit_y:
		y = below
	case above >= 8:
		y = above
	case:
		y = max(limit_y - h, 8)
	}
	preferred_x := cx - f32(x_cells) * glyph_w(a)
	x = clamp(preferred_x, 8, max(width - w - 8, 8))
	return
}

@(private)
draw_panel_frame :: proc(a: ^App, x, y, w, h: f32, background_token, border_token: string, accent: shell.Color = {}) {
	radius := a.settings.corner_radius
	border := theme_color(a, border_token, shell.DEFAULT_PICKER_SEL)
	background := theme_color(a, background_token, shell.DEFAULT_PICKER_BG)
	shell.fill_rounded_rect(&a.shell, x - 1, y - 1, w + 2, h + 2, radius, border)
	shell.fill_rounded_rect(&a.shell, x, y, w, h, radius, shell.overlay_surface_color(background, a.settings))
	if accent.a != 0 {
		shell.fill_rounded_rect(&a.shell, x, y, ACCENT_BAR_W, h, radius, accent)
		shell.fill_rect(&a.shell, x + ACCENT_BAR_W - 1, y, 2, h, accent)
	}
}

@(private)
draw_selection_row :: proc(a: ^App, x, y, w, h: f32, selection, accent: shell.Color) {
	radius := min(a.settings.corner_radius, 8)
	shell.fill_rounded_rect(&a.shell, x, y, w, h, radius, selection)
	shell.fill_rect(&a.shell, x, y, ACCENT_BAR_W, h, accent)
}

@(private)
clip_cols :: proc(s: string, cols: int) -> string {
	n := 0
	for _, i in s {
		if n == cols {
			return s[:i]
		}
		n += 1
	}
	return s
}

// Rust `truncate_text_to_width_preserving_end`: keep the tail so filenames stay visible.
@(private)
truncate_text_preserving_end :: proc(text: string, max_cols: int, allocator := context.allocator) -> string {
	if len(text) == 0 || max_cols <= 0 {
		return ""
	}
	n := utf8.rune_count_in_string(text)
	if n <= max_cols {
		return text
	}
	ellipsis := "..."
	ellipsis_cols := 3
	if max_cols <= ellipsis_cols {
		return ellipsis
	}
	keep := max_cols - ellipsis_cols
	// Walk from the end by runes to find the byte start of the kept suffix.
	skip := n - keep
	seen := 0
	start := 0
	for _, i in text {
		if seen == skip {
			start = i
			break
		}
		seen += 1
	}
	return strings.concatenate({ellipsis, text[start:]}, allocator)
}

@(private)
path_separator_for :: proc(path: string) -> u8 {
	if strings.index_byte(path, '\\') >= 0 && strings.index_byte(path, '/') < 0 {
		return '\\'
	}
	return '/'
}

@(private)
path_is_like :: proc(path: string) -> bool {
	return strings.index_byte(path, '/') >= 0 || strings.index_byte(path, '\\') >= 0
}

// Rust `shrink_path_directories`: `src/dir1/dir2/test.rs` → `s/d/d/test.rs`.
@(private)
shrink_path_directories :: proc(path_str: string, allocator := context.allocator) -> (string, bool) {
	if !path_is_like(path_str) {
		return "", false
	}
	sep := path_separator_for(path_str)
	sep_str := "/" if sep == '/' else "\\"
	raw := strings.split(path_str, sep_str, context.temp_allocator)
	segments := make([dynamic]string, 0, len(raw), context.temp_allocator)
	for part in raw {
		if len(part) == 0 {
			continue
		}
		append(&segments, part)
	}
	if len(segments) == 0 {
		return "", false
	}
	if len(segments) == 1 {
		return strings.clone(segments[0], allocator), true
	}
	b := strings.builder_make(allocator)
	for seg, i in segments {
		if i > 0 {
			strings.write_byte(&b, sep)
		}
		if i == len(segments) - 1 {
			strings.write_string(&b, seg)
		} else if strings.has_suffix(seg, ":") || seg == ".." {
			strings.write_string(&b, seg)
		} else {
			r, _ := utf8.decode_rune_in_string(seg)
			strings.write_rune(&b, r)
		}
	}
	return strings.to_string(b), true
}

// Rust default `PickerTruncateStrategy::Auto`: full label, else fish-shrink dirs, else `...tail`.
truncate_picker_label :: proc(text: string, max_cols: int, allocator := context.allocator) -> string {
	if max_cols <= 0 {
		return ""
	}
	if utf8.rune_count_in_string(text) <= max_cols {
		return text
	}
	if shrunk, ok := shrink_path_directories(text, allocator); ok {
		if utf8.rune_count_in_string(shrunk) <= max_cols {
			return shrunk
		}
	}
	return truncate_text_preserving_end(text, max_cols, allocator)
}

@(private)
Wrap_Iter :: struct {
	text:  string,
	pos:   int,
	cols:  int,
	fresh: bool,
}

@(private)
wrap_iter :: proc(text: string, cols: int) -> Wrap_Iter {
	return {text = text, cols = cols, fresh = true}
}

@(private)
wrap_next :: proc(it: ^Wrap_Iter) -> (line: string, ok: bool) {
	for it.pos < len(it.text) {
		rest := it.text[it.pos:]
		newline := strings.index_byte(rest, '\n')
		raw := rest if newline < 0 else rest[:newline]
		consumed_line := len(raw) + (0 if newline < 0 else 1)
		if it.fresh && strings.has_prefix(strings.trim_left_space(raw), "```") {
			it.pos += consumed_line
			continue
		}
		logical := strings.trim_right(raw, "\r")
		if utf8.rune_count_in_string(logical) <= it.cols {
			it.pos += consumed_line
			it.fresh = true
			return logical, true
		}
		window := clip_cols(logical, it.cols)
		cut := strings.last_index_byte(window, ' ')
		if cut > 0 {
			it.pos += cut + 1
			it.fresh = false
			return window[:cut], true
		}
		it.pos += len(window)
		it.fresh = false
		return window, true
	}
	return "", false
}

// --- Autocomplete ---------------------------------------------------------------------------

@(private)
draw_autocomplete :: proc(a: ^App, focused: ^model.Buffer) {
	e := &a.editor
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
	cw := glyph_w(a)
	step := line_step(a)

	label_cols := AUTOCOMPLETE_MIN_COLS
	detail_cols := 0
	kind_cols := 0
	for i in scroll ..< scroll + rows {
		entry, ok := editor.autocomplete_entry(e, i)
		if !ok {
			continue
		}
		head := utf8.rune_count_in_string(entry.item_icon) + 1 + utf8.rune_count_in_string(entry.label)
		label_cols = max(label_cols, min(head, AUTOCOMPLETE_MAX_COLS))
		detail_cols = max(detail_cols, utf8.rune_count_in_string(entry.detail))
		if len(entry.kind_label) > 0 {
			kind_cols = max(kind_cols, utf8.rune_count_in_string(entry.kind_label) + 2)
		}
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
			sb := strings.builder_make(context.temp_allocator)
			fmt.sbprintf(&sb, "%s %s", entry.item_icon, entry.label)
			append(&docs_body, strings.clone(strings.to_string(sb), context.temp_allocator))
			meta := entry.provider_label
			if len(entry.detail) > 0 {
				meta = fmt.tprintf("%s · %s", entry.provider_label, entry.detail)
			}
			append(&docs_body, meta)
			append(&docs_body, "")
			it := wrap_iter(entry.documentation if len(entry.documentation) > 0 else "(no documentation)", AUTOCOMPLETE_DOCS_MIN_COLS)
			for line in wrap_next(&it) {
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
	x, y := place_panel(a, ax, ay, w, h, false, 3)

	border_token := "ui.autocomplete.focused.border" if docs_focused else "ui.autocomplete.border"
	fg := theme_color(a, "ui.autocomplete.foreground", shell.DEFAULT_FOREGROUND)
	muted := theme_color(a, "ui.autocomplete.muted", fg)
	selection := theme_color(a, "ui.autocomplete.selection", shell.DEFAULT_PICKER_SEL)
	accent := theme_color(a, "ui.selection", selection)
	docs_bg := theme_color(a, "ui.autocomplete.documentation.background", shell.DEFAULT_PICKER_BG)
	draw_panel_frame(a, x, y, w, h, "ui.autocomplete.background", border_token, accent)

	if docs_w > 0 {
		shell.fill_rect(&a.shell, x + list_w, y + 8, 1, h - 16, theme_color(a, "ui.autocomplete.border", accent))
		shell.fill_rect(&a.shell, x + list_w + 1, y + 1, docs_w - 1, h - 2, shell.overlay_surface_color(docs_bg, a.settings))
	}

	row_y := y + OVERLAY_PAD
	for i in scroll ..< scroll + rows {
		entry, ok := editor.autocomplete_entry(e, i)
		if !ok {
			continue
		}
		if i == selected {
			draw_selection_row(a, x + 6, row_y - 2, list_w - 12, step, selection, accent)
		}
		icon_token := editor.lsp_kind_color_token(entry.kind) if entry.provider == .Lsp else "ui.autocomplete.foreground"
		if entry.provider == .Snippets {
			icon_token = "syntax.special"
		} else if entry.provider == .Buffer {
			icon_token = "syntax.variable"
		} else if entry.provider == .Calculator {
			icon_token = "syntax.function"
		}
		icon_color := theme_color(a, icon_token, fg)
		text_x := x + 10
		if len(entry.item_icon) > 0 {
			// Per-cell icon paint (sized + centered); label stays on the atlas path.
			r, _ := utf8.decode_rune_in_string(entry.item_icon)
			shell.draw_cell_glyph(&a.shell, text_x, row_y, r, icon_color)
			text_x += f32(utf8.rune_count_in_string(entry.item_icon) + 1) * cw
		}
		label := clip_cols(entry.label, max(label_cols - utf8.rune_count_in_string(entry.item_icon) - 1, 4))
		draw_plain_line(a, label, text_x, row_y, fg)
		label_w := f32(utf8.rune_count_in_string(label)) * cw
		if len(entry.detail) > 0 && detail_cols > 0 {
			detail := clip_cols(entry.detail, detail_cols)
			draw_plain_line(a, detail, text_x + label_w + cw, row_y, muted)
		}
		if len(entry.kind_label) > 0 {
			kind := fmt.tprintf("(%s)", entry.kind_label)
			kind_w := f32(utf8.rune_count_in_string(kind)) * cw
			draw_plain_line(a, kind, x + 10 + list_w - 24 - kind_w, row_y, icon_color)
		}
		row_y += step
	}

	if docs_w > 0 {
		doc_y := y + OVERLAY_PAD
		for line, i in docs_body {
			if i >= body_rows {
				break
			}
			color := fg if i == 0 else muted
			if len(line) > 0 {
				draw_plain_line(a, clip_cols(line, 46), x + list_w + 11, doc_y, color)
			}
			doc_y += step
		}
	}
}

// --- Hover ----------------------------------------------------------------------------------

@(private)
draw_hover :: proc(a: ^App, focused: ^model.Buffer) {
	e := &a.editor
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
	cw := glyph_w(a)
	step := line_step(a)
	max_cols := clamp(int((width - 2 * MARGIN - 24) / max(cw, 1)), 28, HOVER_MAX_COLS)

	lines: [dynamic]string
	lines.allocator = context.temp_allocator
	it := wrap_iter(provider.text, max_cols)
	for line in wrap_next(&it) {
		append(&lines, line)
		if len(lines) == HOVER_MAX_LINES {
			break
		}
	}
	if len(lines) == 0 {
		append(&lines, "No hover details")
	}

	widest := 44
	for line in lines {
		widest = max(widest, utf8.rune_count_in_string(line))
	}
	// Tabs row width
	tab_w := 0
	for i in 0 ..< n {
		if p, pok := editor.hover_provider_at(e, i); pok {
			tab_w += utf8.rune_count_in_string(p.icon) + 1 + utf8.rune_count_in_string(p.label) + 4
		}
	}
	widest = max(widest, tab_w)

	tabs_h := step + 10
	title_rows := 1
	footer_rows := 1
	body_rows := len(lines)
	h := tabs_h + f32(title_rows + body_rows + footer_rows) * step + 22
	w := f32(min(widest, max_cols)) * cw + 28

	ax, ay, visible := cell_origin(a, focused, focused.text.cursor)
	if !visible {
		return
	}
	x, y := place_panel(a, ax, ay, w, h, true, 6)

	focused_panel := editor.hover_focused(e)
	border_token := "ui.hover.focused.border" if focused_panel else "ui.hover.border"
	header_bg := theme_color(a, "ui.hover.header.background", shell.DEFAULT_PICKER_BG)
	fg := theme_color(a, "ui.hover.foreground", shell.DEFAULT_FOREGROUND)
	muted := theme_color(a, "ui.hover.muted", fg)
	tab_sel := theme_color(a, "ui.hover.selection", shell.DEFAULT_PICKER_SEL)
	border := theme_color(a, "ui.hover.border", shell.DEFAULT_PICKER_SEL)
	draw_panel_frame(a, x, y, w, h, "ui.hover.background", border_token)

	shell.fill_rounded_rect(&a.shell, x + 1, y + 1, w - 2, tabs_h, max(a.settings.corner_radius - 1, 0), shell.overlay_surface_color(header_bg, a.settings))
	shell.fill_rect(&a.shell, x + 1, y + tabs_h, w - 2, 1, border)

	tab_x := x + 10
	tab_y := y + 6
	idx := editor.hover_provider_index(e)
	for i in 0 ..< n {
		p, pok := editor.hover_provider_at(e, i)
		if !pok {
			continue
		}
		label := fmt.tprintf("%s %s", p.icon, p.label)
		tw := f32(utf8.rune_count_in_string(label)) * cw + 16
		if i == idx {
			shell.fill_rounded_rect(&a.shell, tab_x - 4, tab_y - 2, tw, step + 4, 5, tab_sel)
		}
		shell.draw_text(&a.shell, tab_x, tab_y, label, fg if i == idx else muted)
		tab_x += tw + 4
	}

	title_y := y + tabs_h + 8
	token := hover_title_token(focused)
	title := fmt.tprintf("%s %s", provider.icon, token if len(token) > 0 else provider.label)
	shell.draw_text(&a.shell, x + 12, title_y, clip_cols(title, max_cols - 12), fg)
	status := "Focused" if focused_panel else "Preview"
	status_w := f32(utf8.rune_count_in_string(status)) * cw
	shell.draw_text(&a.shell, x + w - status_w - 12, title_y, status, muted)

	body_color := fg
	#partial switch provider.id {
	case .Diagnostics:
		body_color = theme_color(a, "ui.diagnostic.error", fg)
	case .Signature:
		body_color = theme_color(a, "syntax.function", fg)
	case .Calculator:
		body_color = theme_color(a, "syntax.special", fg)
	case .Lsp:
		body_color = fg
	case .Test:
		body_color = muted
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
				draw_plain_line(a, line, x + 12, row_y, body_color)
			}
		}
		row_y += step
	}
	footer := "Esc returns to the buffer" if focused_panel else "Run hover.focus to enter the panel"
	draw_plain_line(a, footer, x + 12, row_y, muted)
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
	width, height := shell.window_output_size(&a.shell)
	cw := glyph_w(a)
	step := line_step(a)
	card_w := min(f32(42) * cw + 28, width * 0.42)
	card_w = max(card_w, f32(28) * cw)
	gap := f32(8)
	y := height - status_height(a) - gap

	bg := theme_color(a, "ui.notification.background", shell.DEFAULT_PICKER_BG)
	fg := theme_color(a, "ui.notification.foreground", shell.DEFAULT_FOREGROUND)
	title_c := theme_color(a, "ui.notification.title", fg)
	muted := theme_color(a, "ui.notification.muted", dim_color(fg, bg))
	border := theme_color(a, "ui.notification.border", shell.DEFAULT_PICKER_SEL)
	progress_bg := theme_color(a, "ui.notification.progress.background", dim_color(bg, shell.DEFAULT_BACKGROUND))
	default_info := theme_color(a, "ui.statusline.active", shell.DEFAULT_CURSOR)

	for entry in items {
		body_n := min(len(entry.body_lines), editor.NOTIFICATION_MAX_BODY_LINES)
		card_h := f32(1 + body_n) * step + 20
		if entry.progress.has {
			card_h += 10
		}
		y -= card_h + gap
		if y < 8 {
			break
		}
		x := width - card_w - 12
		append(&a.toast_hits, Toast_Hit{key = entry.key, rect = {x, y, card_w, card_h}})

		accent := theme_color(a, editor.notification_severity_token(entry.severity), default_info)
		radius := a.settings.corner_radius
		shell.fill_rounded_rect(&a.shell, x - 1, y - 1, card_w + 2, card_h + 2, radius, border)
		shell.fill_rounded_rect(&a.shell, x, y, card_w, card_h, radius, shell.overlay_surface_color(bg, a.settings))
		shell.fill_rounded_rect(&a.shell, x, y, ACCENT_BAR_W, card_h, radius, accent)
		shell.fill_rect(&a.shell, x + ACCENT_BAR_W - 1, y, 2, card_h, accent)

		title_y := y + 8
		title := clip_cols(entry.title, max(int((card_w - 28) / max(cw, 1)) - 8, 8))
		shell.draw_text(&a.shell, x + 14, title_y, title, title_c)
		if status := editor.notification_status_text(entry); len(status) > 0 {
			sw := f32(utf8.rune_count_in_string(status)) * cw
			shell.draw_text(&a.shell, x + card_w - sw - 12, title_y, status, accent)
		}
		row := title_y + step
		for line, i in entry.body_lines {
			if i >= body_n {
				break
			}
			color := fg if i == 0 else muted
			shell.draw_text(&a.shell, x + 14, row, clip_cols(line, max(int((card_w - 28) / max(cw, 1)), 8)), color)
			row += step
		}
		if entry.progress.has {
			bar_w := card_w - 28
			bar_x := x + 14
			bar_y := y + card_h - 10
			shell.fill_rounded_rect(&a.shell, bar_x, bar_y, bar_w, 4, 2, progress_bg)
			fill_w := bar_w / 3
			if entry.progress.percentage >= 0 {
				fill_w = max(bar_w * f32(entry.progress.percentage) / 100, 1)
			} else if !entry.active {
				fill_w = bar_w
			}
			fill := theme_color(a, "ui.notification.progress.fill", accent)
			if fill_w > 0 {
				shell.fill_rounded_rect(&a.shell, bar_x, bar_y, fill_w, 4, 2, fill)
			}
		}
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

// --- Calculator output panel ----------------------------------------------------------------

@(private)
calculator_panel_height :: proc(a: ^App) -> f32 {
	focused := editor.focused_buffer(&a.editor)
	if focused == nil || focused.kind != .Calculator {
		return 0
	}
	rows := min(strings.count(editor.calculator_text(&a.editor), "\n") + 1, CALC_PANEL_MAX_LINES)
	return f32(rows + 1) * line_step(a) + 2 * OVERLAY_PAD
}

@(private)
draw_calculator_panel :: proc(a: ^App, focused: ^model.Buffer) {
	if focused.kind != .Calculator {
		return
	}
	text := editor.calculator_text(&a.editor)
	width, height := shell.output_size(&a.shell)
	step := line_step(a)
	h := calculator_panel_height(a)
	y := height - (step + 4) - h
	x := f32(0)
	w := width
	background := theme_color(a, "ui.picker.background", shell.DEFAULT_PICKER_BG)
	shell.fill_rect(&a.shell, x, y, w, h, shell.overlay_surface_color(background, a.settings))
	shell.fill_rect(&a.shell, x, y, w, 1, theme_color(a, "ui.picker.border", shell.DEFAULT_PICKER_SEL))

	fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	muted := theme_color(a, "ui.picker.muted", fg)
	row_y := y + OVERLAY_PAD
	shell.draw_text(&a.shell, MARGIN, row_y, "Output  (ctrl+c ctrl+c evaluate, ctrl+tab switch)", muted)
	row_y += step
	remaining := text
	drawn := 0
	for line in strings.split_lines_iterator(&remaining) {
		if drawn == CALC_PANEL_MAX_LINES {
			break
		}
		if len(line) > 0 {
			shell.draw_text(&a.shell, MARGIN, row_y, line, fg)
		}
		row_y += step
		drawn += 1
	}
}
