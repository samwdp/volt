package app

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import "clients:acp_client"
import "libs:editor"
import nfs "libs:editor/nerd_font_symbols"
import "libs:model"
import "libs:shell"

// ACP buffer paint: Plan and Output panels of chat bubbles, tool calls with their bodies, ACP
// Subagents, the Input box and a footer. Every section's rectangle is recorded on the Session
// (`Acp_Geometry`) so the mouse maps pixels back to the same rows that were painted.

// Rust `ACP_CHAT_BUBBLE_NUM/DEN` = 3/4 of wrap cols (min 8).
ACP_BUBBLE_FRAC :: f32(0.75)
ACP_PANEL_PAD :: f32(10)
ACP_GAP :: f32(8)

// Colors every ACP painter shares.
@(private)
Acp_Colors :: struct {
	panel, fg, muted, accent, success, warning, error_c: shell.Color,
}

@(private)
draw_focused_acp :: proc(a: ^App, focused: ^model.Buffer) {
	session := editor.acp_focused_session(&a.editor)
	if session == nil {
		draw_focused_buffer_wrapped(a, focused)
		return
	}

	width, height := shell.output_size(&a.shell)
	status_h := line_step(a) + 4
	limit_y := height - status_h
	cw := glyph_w(a)
	step := line_step(a)
	// Plan/Output chat radius gated by `acp.chat.rounded`; Input always uses corner_radius.
	chat_radius := a.settings.corner_radius if a.settings.acp_chat_rounded else 0
	input_radius := a.settings.corner_radius

	bg := theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND)
	fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	muted := theme_color_first(a, {"ui.acp-dock.muted", "ui.foreground.muted"}, dim_color(fg, bg))
	accent := theme_color_first(a, {"ui.acp-dock.accent", "ui.cursor"}, shell.DEFAULT_CURSOR)
	panel := blend_color(bg, fg, 0.06)
	header_bg := blend_color(panel, fg, 0.08)
	border := theme_color_first(a, {"ui.border", "ui.picker.border"}, dim_color(fg, bg))
	colors := Acp_Colors {
		panel   = panel,
		fg      = fg,
		muted   = muted,
		accent  = accent,
		success = theme_color(a, "git.status.entry.added", shell.Color{0x6c, 0xc1, 0x76, 0xff}),
		warning = theme_color(a, "ui.notification.warning", shell.Color{0xd1, 0x9a, 0x66, 0xff}),
		error_c = theme_color(a, "ui.notification.error", shell.Color{0xe0, 0x6b, 0x75, 0xff}),
	}

	panel_x := MARGIN
	panel_w := width - 2 * MARGIN
	body_x := panel_x + ACP_PANEL_PAD
	body_w := panel_w - 2 * ACP_PANEL_PAD
	wrap_cols := max(int(body_w / max(cw, 1)), 12)
	bubble_cols := max(int(f32(wrap_cols) * ACP_BUBBLE_FRAC), 8)
	bubble_w := f32(bubble_cols) * cw

	// The painter owns the wrap widths; the section keys (editor) read them back from the Session.
	session.wrap_cols = wrap_cols
	session.bubble_cols = bubble_cols
	active := a.drawing_focused_pane
	section := session.section
	if !active {
		section = .Input
	}

	// Top to bottom: Plan, Output (takes what is left), Input, footer.
	plan_layout := editor.acp_read_layout(session, .Plan)
	plan_rows := min(len(plan_layout.rows), 8)
	plan_chrome := f32(0)
	plan_h := f32(0)
	if plan_rows > 0 {
		plan_chrome = step + 8
		plan_h = plan_chrome + f32(plan_rows) * step
	}
	plan_y := MARGIN
	output_y := plan_y + plan_h + (ACP_GAP if plan_rows > 0 else 0)

	input_text := editor.acp_input(&a.editor, session)
	input_all := editor.acp_wrap_rows(input_text, wrap_cols)
	input_chrome := step + 10
	footer_h := step + 8
	footer_y := limit_y - footer_h
	// The Input grows with its text up to ACP_INPUT_MAX_ROWS, but never squeezes Output below four rows.
	room := footer_y - ACP_GAP - (output_y + step * 4 + ACP_GAP)
	most_rows := max(int((room - input_chrome) / step), 1)
	input_rows := clamp(len(input_all), min(2, most_rows), min(editor.ACP_INPUT_MAX_ROWS, most_rows))
	input_h := input_chrome + f32(input_rows) * step
	input_y := footer_y - ACP_GAP - input_h
	output_h := max(input_y - ACP_GAP - output_y, step * 4)

	// Scroll the Input so its caret stays inside the box.
	first_row := clamp(session.input_first, 0, max(len(input_all) - input_rows, 0))
	if active && section == .Input {
		if rel, ok := acp_input_caret_rel(a, focused, session, input_text); ok {
			caret_row := editor.acp_row_of(input_all, rel)
			if caret_row < first_row {
				first_row = caret_row
			}
			if caret_row >= first_row + input_rows {
				first_row = caret_row - input_rows + 1
			}
		}
	}
	session.input_first = clamp(first_row, 0, max(len(input_all) - input_rows, 0))

	session.view_rows[.Plan] = plan_rows
	session.view_rows[.Output] = max(int((output_h - step - 12) / max(step, 1)), 1)
	session.geom = {
		valid    = true,
		step     = step,
		cw       = cw,
		body_x   = body_x,
		body_w   = body_w,
		bubble_w = bubble_w,
	}
	if plan_rows > 0 {
		session.geom.frames[.Plan] = {panel_x, plan_y, panel_w, plan_h}
		session.geom.bodies[.Plan] = {body_x, plan_y + plan_chrome, body_w, f32(plan_rows) * step}
	}
	session.geom.frames[.Output] = {panel_x, output_y, panel_w, output_h}
	session.geom.bodies[.Output] = {body_x, output_y + step + 8, body_w, output_h - step - 12}
	session.geom.frames[.Input] = {panel_x, input_y, panel_w, input_h}
	session.geom.bodies[.Input] = {body_x, input_y + input_chrome, body_w, f32(input_rows) * step}

	title_cols := max(int((panel_w - 24) / max(cw, 1)), 8)
	output_title := acp_output_title(&session.client)
	if session.views[.Output].detached {
		output_title = fmt.tprintf("%s · paused", output_title)
	}

	if plan_rows > 0 {
		draw_acp_section_frame(
			a, panel_x, plan_y, panel_w, plan_h, panel, header_bg, border, chat_radius, "Plan", fg,
			accent if section == .Plan else border,
		)
		draw_acp_plan(a, session, plan_layout, body_x, plan_y + plan_chrome, cw, step, muted, panel, accent, section == .Plan)
	}

	draw_acp_section_frame(
		a, panel_x, output_y, panel_w, output_h, panel, header_bg, border, chat_radius,
		clip_cols(output_title, title_cols), fg, accent if section == .Output else border,
	)
	draw_acp_output(
		a, session, panel_x, body_x, output_y + step + 8, panel_w, body_w, output_h - step - 12, bubble_w, cw, step,
		chat_radius, colors, section == .Output,
	)

	draw_acp_section_frame(
		a, panel_x, input_y, panel_w, input_h, panel, header_bg, border, input_radius,
		clip_cols(acp_input_title(&session.client), title_cols), fg, accent if section == .Input else border,
	)
	draw_acp_input_body(
		a, focused, session, input_text, input_all, session.input_first, input_rows, body_x, input_y + input_chrome,
		cw, step, fg, panel, accent, active && section == .Input,
	)

	shell.fill_rounded_rect(
		&a.shell, panel_x, footer_y, panel_w, footer_h, max(input_radius - 2, 0),
		shell.overlay_surface_color(header_bg, a.settings),
	)
	footer_x := body_x
	if len(session.logo) > 0 {
		shell.draw_asset_icon(&a.shell, session.logo, body_x, footer_y + (footer_h - step) * 0.5, step, fg)
		footer_x += step + 6
	}
	footer_cols := max(int((panel_x + panel_w - ACP_PANEL_PAD - footer_x) / max(cw, 1)), 8)
	footer_color := muted
	switch {
	case session.client.state == .Failed:
		footer_color = colors.error_c
	case session.client.permission.active:
		footer_color = colors.warning
	}
	shell.draw_text(&a.shell, footer_x, footer_y + 4, clip_cols(acp_footer_text(a, session), footer_cols), footer_color)
}

@(private)
draw_acp_section_frame :: proc(
	a: ^App,
	x, y, w, h: f32,
	panel, header, border: shell.Color,
	radius: int,
	title: string,
	fg: shell.Color,
	edge: shell.Color,
) {
	shell.fill_rounded_rect(&a.shell, x, y, w, h, radius, shell.overlay_surface_color(panel, a.settings))
	// The section holding focus gets an accent edge (`edge` is the border colour for the others).
	if edge != border {
		shell.fill_rect(&a.shell, x + 2, y, w - 4, 1, edge)
		shell.fill_rect(&a.shell, x + 2, y + h - 1, w - 4, 1, edge)
		shell.fill_rect(&a.shell, x, y + 2, 1, h - 4, edge)
		shell.fill_rect(&a.shell, x + w - 1, y + 2, 1, h - 4, edge)
	}
	header_h := line_step(a) + 6
	shell.fill_rounded_rect(
		&a.shell, x + 1, y + 1, w - 2, header_h, max(radius - 1, 0), shell.overlay_surface_color(header, a.settings),
	)
	shell.fill_rect(&a.shell, x + 4, y + header_h, w - 8, 1, border)
	shell.draw_text(&a.shell, x + 12, y + 4, title, fg)
}

// One wrapped row of a read-only section with the Visual selection behind it and the caret on
// top. `sel_lo..sel_hi` and `caret` are byte offsets of the section text (caret -1: none).
@(private)
draw_acp_read_row :: proc(
	a: ^App,
	layout: editor.Acp_Layout,
	row: editor.Acp_Row,
	x, y, cw, step: f32,
	color, sel_color: shell.Color,
	sel_lo, sel_hi, caret: int,
) {
	text := layout.text
	if sel_hi > sel_lo {
		lo := max(sel_lo, row.start)
		hi := min(sel_hi, row.end)
		// A selected line break shows as one extra cell.
		extra := 0
		if sel_hi > row.end && sel_lo <= row.end && row.end < len(text) && text[row.end] == '\n' {
			extra = 1
		}
		if hi > lo || extra > 0 {
			lo = min(lo, row.end)
			skipped := utf8.rune_count_in_string(text[row.start:lo])
			cells := utf8.rune_count_in_string(text[lo:max(hi, lo)]) + extra
			shell.fill_rect(&a.shell, x + f32(skipped) * cw, y - 1, f32(cells) * cw, step + 2, sel_color)
		}
	}
	shell.draw_text(&a.shell, x, y, text[row.start:row.end], color)
	if caret >= row.start && (caret < row.end || (row.start == row.end && caret == row.start)) {
		col := utf8.rune_count_in_string(text[row.start:caret])
		ch := " "
		if caret < row.end {
			_, size := utf8.decode_rune_in_string(text[caret:])
			ch = text[caret:caret + size]
		}
		draw_caret(a, x + f32(col) * cw, y, ch)
	}
}

@(private)
draw_acp_plan :: proc(
	a: ^App,
	session: ^editor.Acp_Session,
	layout: editor.Acp_Layout,
	x, y, cw, step: f32,
	color, panel, accent: shell.Color,
	focused: bool,
) {
	view := &session.views[.Plan]
	visible := session.view_rows[.Plan]
	first := int(view.scroll_px / max(step, 1) + 0.5)
	if focused && !view.free_scroll && len(layout.rows) > 0 {
		current := editor.acp_row_of(layout.rows, view.cursor)
		if current < first {
			first = current
		}
		if current >= first + visible {
			first = current - visible + 1
		}
	}
	first = clamp(first, 0, max(len(layout.rows) - visible, 0))
	view.scroll_px = f32(first) * step
	sel_lo, sel_hi, _ := editor.acp_read_selection(session, .Plan, layout.text)
	sel_color := blend_color(panel, accent, 0.35)
	caret := view.cursor if focused else -1
	for i in 0 ..< visible {
		if first + i >= len(layout.rows) {
			break
		}
		draw_acp_read_row(
			a, layout, layout.rows[first + i], x, y + f32(i) * step, cw, step, color, sel_color, sel_lo, sel_hi, caret,
		)
	}
}

// One frame of the spinner shown beside a running tool call (Rust `SPINNER_FRAMES`).
@(private)
acp_spinner :: proc() -> string {
	frames := [6]string{"◜", "◠", "◝", "◞", "◡", "◟"}
	return frames[int((shell.ticks_ms() / 120) % len(frames))]
}

// Status glyph for a tool-call row (Rust `acp_status_segments`): icons, never `[completed]` text.
@(private)
acp_tool_status_icon :: proc(status: string, colors: Acp_Colors) -> (icon: string, color: shell.Color) {
	switch status {
	case "completed":
		return nfs.FA_CHECK, colors.success
	case "failed", "error":
		return nfs.COD_ERROR, colors.error_c
	case "in_progress":
		return acp_spinner(), colors.accent
	case "pending":
		return nfs.DEV_CIRCLECI, colors.muted
	}
	return nfs.COD_WARNING, colors.warning
}

// Color of a diff row from the first character of its line (`+` added, `-` removed, `@` hunk).
@(private)
acp_diff_color :: proc(text: string, row: editor.Acp_Row, colors: Acp_Colors) -> shell.Color {
	line := strings.last_index_byte(text[:row.start], '\n') + 1
	if line < len(text) {
		switch text[line] {
		case '+':
			return colors.success
		case '-':
			return colors.error_c
		case '@':
			return colors.accent
		}
	}
	return colors.muted
}

// The Output section: transcript blocks from the shared layout (so painted rows and the section
// cursor agree), scrolled to follow the tail until the section cursor moves or the wheel scrolls.
@(private)
draw_acp_output :: proc(
	a: ^App,
	session: ^editor.Acp_Session,
	panel_x, x, y, panel_w, w, h, bubble_w, cw, step: f32,
	radius: int,
	colors: Acp_Colors,
	focused: bool,
) {
	layout := editor.acp_read_layout(session, .Output)
	if len(layout.blocks) == 0 {
		return
	}
	view := &session.views[.Output]
	client := &session.client

	tops, total := editor.acp_output_tops(layout, step)
	max_scroll := max(total - h, 0)

	if !view.detached {
		_, size := utf8.decode_last_rune_in_string(layout.text)
		view.cursor = max(len(layout.text) - size, 0)
	}
	cursor := min(view.cursor, max(len(layout.text) - 1, 0))
	if !view.detached {
		view.scroll_px = max_scroll
	} else if focused && !view.free_scroll {
		current := editor.acp_row_of(layout.rows, cursor)
		row := layout.rows[current]
		line_top := tops[row.block] + f32(current - layout.blocks[row.block].row_first) * step
		if line_top < view.scroll_px {
			view.scroll_px = line_top
		}
		if line_top + step > view.scroll_px + h {
			view.scroll_px = line_top + step - h
		}
	}
	view.scroll_px = clamp(view.scroll_px, 0, max_scroll)

	sel_lo, sel_hi, _ := editor.acp_read_selection(session, .Output, layout.text)
	sel_color := blend_color(colors.panel, colors.accent, 0.35)
	caret := cursor if focused else -1
	shell.set_clip(&a.shell, panel_x + 1, y, panel_w - 2, h)
	defer shell.clear_clip(&a.shell)

	for block, i in layout.blocks {
		top := y + tops[i] - view.scroll_px
		height := editor.acp_block_height(block, step)
		if top + height < y {
			continue
		}
		if top > y + h {
			break
		}
		color := colors.fg
		text_x := editor.acp_block_text_x(&session.geom, block.kind)
		bubble_h := f32(block.row_count) * step
		switch block.kind {
		case .User:
			fill := blend_color(colors.panel, colors.accent, 0.24)
			shell.fill_rounded_rect(
				&a.shell, text_x - 6, top, bubble_w + 12, bubble_h, min(radius, 18),
				shell.overlay_surface_color(fill, a.settings),
			)
			color = colors.accent
		case .Agent:
			fill := blend_color(colors.panel, colors.muted, 0.16)
			shell.fill_rounded_rect(
				&a.shell, x - 6, top, bubble_w + 12, bubble_h, min(radius, 18),
				shell.overlay_surface_color(fill, a.settings),
			)
		case .Subagent_Body:
			fill := blend_color(colors.panel, colors.accent, 0.08)
			shell.fill_rounded_rect(
				&a.shell, x - 6, top, bubble_w + 12, bubble_h, min(radius, 18),
				shell.overlay_surface_color(fill, a.settings),
			)
		case .Subagent:
			fill := blend_color(colors.panel, colors.accent, 0.14)
			shell.fill_rounded_rect(
				&a.shell, x - 6, top - 1, w + 12, bubble_h + 2, min(radius, 8),
				shell.overlay_surface_color(fill, a.settings),
			)
			if block.item == client.selected_subagent {
				shell.fill_rect(&a.shell, x - 6, top - 1, 3, bubble_h + 2, colors.accent)
			}
			color = colors.accent
		case .Notice, .Tool_Body:
			color = colors.muted
		case .Permission:
			color = colors.warning
		case .Tool, .Tool_Diff, .Plain:
		}
		for row_index in 0 ..< block.row_count {
			row := layout.rows[block.row_first + row_index]
			row_color := color
			if block.kind == .Tool_Diff {
				row_color = acp_diff_color(layout.text, row, colors)
			}
			draw_acp_read_row(
				a, layout, row, text_x, top + f32(row_index) * step, cw, step, row_color, sel_color, sel_lo, sel_hi, caret,
			)
		}
		if block.kind == .Tool && block.item >= 0 && block.item < len(client.items) {
			status := client.items[block.item].status
			if len(status) == 0 {
				status = "pending"
			}
			icon, status_c := acp_tool_status_icon(status, colors)
			r, _ := utf8.decode_rune_in_string(icon)
			shell.draw_cell_glyph(&a.shell, x + w - cw, top, r, status_c)
		}
	}
}

// Prompt body: the visible wrapped rows, the Visual selection wash (absolute Buffer offsets →
// input-relative) and the shared caret. Same editing surface as a normal Buffer; only the chrome
// differs.
@(private)
draw_acp_input_body :: proc(
	a: ^App,
	focused: ^model.Buffer,
	session: ^editor.Acp_Session,
	text: string,
	rows: []editor.Acp_Row,
	first, visible: int,
	x, y: f32,
	cw, step: f32,
	color, panel, accent: shell.Color,
	draw_caret_here: bool,
) {
	sel_lo, sel_hi := 0, 0
	if draw_caret_here {
		if s, e, ok := editor.selection(&a.editor, &focused.text); ok {
			floor := session.transcript_len
			sel_lo = max(s, floor) - floor
			sel_hi = max(e, floor) - floor
		}
	}
	sel_color := blend_color(panel, accent, 0.35)
	layout := editor.Acp_Layout {
		text = text,
		rows = rows,
	}
	for i in 0 ..< visible {
		if first + i >= len(rows) {
			break
		}
		draw_acp_read_row(a, layout, rows[first + i], x, y + f32(i) * step, cw, step, color, sel_color, sel_lo, sel_hi, -1)
	}
	if !draw_caret_here {
		return
	}
	rel, ok := acp_input_caret_rel(a, focused, session, text)
	if !ok {
		return
	}
	row_index := editor.acp_row_of(rows, rel)
	if row_index < first || row_index >= first + visible {
		return
	}
	row := rows[row_index]
	col := utf8.rune_count_in_string(text[row.start:min(rel, len(text))])
	ch := " "
	if rel < len(text) {
		r, size := utf8.decode_rune_in_string(text[rel:])
		if size > 0 && r >= 0x20 && r != 0x7f && r != utf8.RUNE_ERROR {
			ch = text[rel:rel + size]
		}
	}
	draw_caret(a, x + f32(col) * cw, y + f32(row_index - first) * step, ch)
}

// Where the caret sits in the Input text (byte offset), or false when it is hidden: the cursor is
// still in the transcript, or the empty prompt is not in Insert. Normal/Visual rest on the last
// glyph (not past the end), like the main buffer caret.
@(private)
acp_input_caret_rel :: proc(
	a: ^App,
	focused: ^model.Buffer,
	session: ^editor.Acp_Session,
	input: string,
) -> (
	rel: int,
	ok: bool,
) {
	cursor := focused.text.cursor
	if cursor < session.transcript_len {
		return 0, false
	}
	rel = min(cursor - session.transcript_len, len(input))
	if len(input) == 0 && editor.mode(&a.editor) != .Insert {
		return 0, false
	}
	if editor.mode(&a.editor) != .Insert && rel > 0 && rel >= len(input) {
		_, size := utf8.decode_last_rune_in_string(input)
		rel -= size
	}
	return rel, true
}

@(private)
acp_output_title :: proc(client: ^acp_client.Session) -> string {
	switch client.state {
	case .Connecting:
		return "Output · connecting"
	case .Working:
		// The tool call that is running now, when there is one.
		for i := len(client.items) - 1; i >= 0; i -= 1 {
			item := &client.items[i]
			if item.kind == .Tool && item.status == "in_progress" {
				return fmt.tprintf("Output · running %s %s", item.title if len(item.title) > 0 else "tool", acp_spinner())
			}
		}
		return "Output · working"
	case .Failed:
		return "Output · failed"
	case .Ready:
		return "Output"
	}
	return "Output"
}

@(private)
acp_input_title :: proc(client: ^acp_client.Session) -> string {
	switch client.state {
	case .Working:
		return "Input · ctrl+enter send · space a c cancels"
	case .Connecting:
		return "Input · waiting for agent"
	case .Failed:
		return "Input · agent failed"
	case .Ready:
		return "Input · ctrl+enter sends"
	}
	return "Input"
}

// Footer line: which agent this is, its state, the mode and model in use, and the key that
// matters now (cancel while working, approve/deny while it waits for permission).
@(private)
acp_footer_text :: proc(a: ^App, session: ^editor.Acp_Session) -> string {
	client := &session.client
	state := ""
	switch client.state {
	case .Connecting:
		state = "connecting…"
	case .Working:
		state = "working"
	case .Failed:
		state = "session failed"
	case .Ready:
		state = "ready"
	}
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "%s · %s", editor.acp_session_label(&a.editor, session), state)
	if mode := acp_client.choice_name(client.modes[:], client.current_mode); len(mode) > 0 {
		fmt.sbprintf(&b, " · mode %s", mode)
	}
	if name := acp_client.choice_name(client.models[:], client.current_model); len(name) > 0 {
		fmt.sbprintf(&b, " · %s", name)
	}
	switch {
	case client.permission.active:
		strings.write_string(&b, " — permission: alt+y allow, alt+n deny")
	case client.state == .Working:
		strings.write_string(&b, " — space a c cancels")
	}
	return strings.to_string(b)
}
