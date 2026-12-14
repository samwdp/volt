package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"
import "clients:acp_client"
import "libs:app"
import "libs:editor"
import "libs:play"

// Starts the fixture agent, waits for it to connect and returns the focused ACP session.
@(private)
connect_fixture :: proc(t: ^testing.T, p: ^play.Play, label: string) -> ^editor.Acp_Session {
	_, started := play.start_fixture_acp_agent(p, label)
	testing.expect(t, started, "ACP session should start")
	if !started {
		return nil
	}
	connected := play.wait_for_acp_text(p, "Fixture root reply", 8 * time.Second)
	testing.expect(t, connected, "session should connect")
	play.frames(p, 2)
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "the ACP Buffer should be focused")
	return session
}

// Sends `prompt` and waits until the agent's permission picker is up.
@(private)
prompt_until_permission :: proc(t: ^testing.T, p: ^play.Play, prompt: string) -> bool {
	play.run_command(p, "acp.focus-input")
	play.type_text(p, prompt)
	play.chord(p, "ctrl+enter")
	start := time.now()
	for time.since(start) < 8 * time.Second {
		app.frame(p.app)
		if source, open := editor.picker_source(&p.app.editor); open && source == .Acp_Permission {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, false, "the permission picker should open")
	return false
}

// Normal-mode Escape on Input is Rust's Esc-Esc: it walks up to Output. Insert Escape still only
// leaves Insert, and the ACP Dock keeps its own Escape.
@(test)
play_acp_escape_walks_up_to_output :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "Esc")
	if session == nil {
		return
	}

	play.assert_mode(t, &p, .Normal)
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.chord(&p, "escape")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	// Output is read-only: another Escape stays put.
	play.chord(&p, "escape")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)

	// Insert Escape leaves Insert and stays on Input; the next one climbs.
	play.keys(&p, "I")
	play.assert_mode(t, &p, .Insert)
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.chord(&p, "escape")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)

	// The kept binds still work: ctrl+tab cycles back, ctrl+l enters the Dock whose Escape is its own.
	play.chord(&p, "ctrl+tab")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.chord(&p, "ctrl+l")
	play.assert_acp_dock_focus(t, &p, true)
	play.chord(&p, "escape")
	play.assert_acp_dock_focus(t, &p, false)
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
}

// The Input grows with its text (up to 10 rows) and scrolls so the caret stays inside the box.
@(test)
play_acp_input_scrolls_to_keep_caret_in_box :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "Grow")
	if session == nil {
		return
	}

	visible_rows :: proc(session: ^editor.Acp_Session) -> int {
		return int(session.geom.bodies[.Input].h / max(session.geom.step, 1) + 0.5)
	}
	caret_row :: proc(p: ^play.Play, session: ^editor.Acp_Session) -> int {
		focused := editor.focused_buffer(&p.app.editor)
		input := editor.acp_input(&p.app.editor, session)
		rel := min(focused.text.cursor - session.transcript_len, len(input))
		return editor.acp_row_of(editor.acp_wrap_rows(input, session.wrap_cols), rel)
	}

	testing.expect(t, visible_rows(session) >= 2, "an empty Input shows two rows")
	play.keys(&p, "I")
	lines := make([dynamic]string, context.temp_allocator)
	for i in 0 ..< 14 {
		append(&lines, fmt.tprintf("line %d", i))
	}
	play.type_text(&p, strings.join(lines[:], "\n", context.temp_allocator))
	play.frames(&p, 2)

	visible := visible_rows(session)
	testing.expect(t, visible > 2 && visible <= editor.ACP_INPUT_MAX_ROWS, "the Input grows, up to the cap")
	row := caret_row(&p, session)
	testing.expectf(t, row == 13, "caret is on the last line: row %d", row)
	testing.expectf(
		t,
		row >= session.input_first && row < session.input_first + visible,
		"caret row %d is inside rows %d..%d",
		row,
		session.input_first,
		session.input_first + visible,
	)
	testing.expect(t, session.input_first > 0, "14 lines scroll the Input")

	// Back at the top the box scrolls back up with the caret.
	play.chord(&p, "escape")
	play.keys(&p, "gg")
	play.frames(&p, 2)
	testing.expect_value(t, caret_row(&p, session), 0)
	testing.expect_value(t, session.input_first, 0)
}

// Input wrap expands Tab to display columns like a normal Buffer (raw `\t` is one rune).
@(test)
play_acp_input_wrap_expands_tab :: proc(t: ^testing.T) {
	rows := editor.acp_wrap_rows("\thello", 8)
	testing.expect_value(t, len(rows), 2)
	testing.expect_value(t, rows[0].start, 0)
	testing.expect_value(t, rows[0].end, 5) // "\thell"
	testing.expect_value(t, rows[1].start, 5)
	testing.expect_value(t, rows[1].end, 6) // "o"
}

// Soft wrap prefers word boundaries; short words like "available" must not split mid-token.
@(test)
play_acp_wrap_keeps_words_intact :: proc(t: ^testing.T) {
	text := "Warning: Connected Connectors could not be loaded; existing local and self-hosted MCP servers remain available."
	rows := editor.acp_wrap_rows(text, 48)
	testing.expect(t, len(rows) > 1, "warning should wrap")
	word_start := strings.index(text, "available")
	testing.expect(t, word_start >= 0, "fixture contains available")
	word_end := word_start + len("available")
	intact := false
	for row in rows {
		if row.start <= word_start && row.end >= word_end {
			intact = true
			break
		}
	}
	testing.expect(t, intact, "available must sit on one wrapped row")
}

// A click on an ACP Dock card opens that session's Buffer and focuses the Dock.
@(test)
play_acp_dock_card_click_activates_session :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	if connect_fixture(t, &p, "First") == nil {
		return
	}
	if connect_fixture(t, &p, "Second") == nil {
		return
	}
	play.assert_acp_dock_entries(t, &p, {"First", "Second"}, active = 1)

	play.run_command(&p, "acp.dock.toggle")
	play.frames(&p, 2)
	testing.expect(t, editor.acp_dock_open(&p.app.editor), "the Dock is open")
	card, has_card := editor.acp_dock_card(&p.app.editor, 0)
	testing.expect(t, has_card, "card 0 exists")
	testing.expect_value(t, card.name, "First")
	testing.expect_value(t, card.client, "First")
	testing.expect(t, strings.has_prefix(card.status, "ready"), "the card shows the state")

	x, y := app.acp_dock_card_point(p.app, 0)
	play.click_at(&p, x, y)
	play.assert_acp_buffer_focus(t, &p, "First")
	play.assert_acp_dock_focus(t, &p, true)
	play.assert_acp_dock_entries(t, &p, {"First", "Second"}, active = 0)

	x, y = app.acp_dock_card_point(p.app, 1)
	play.click_at(&p, x, y)
	play.assert_acp_buffer_focus(t, &p, "Second")
	play.assert_acp_dock_entries(t, &p, {"First", "Second"}, active = 1)

	// Below the last card is nothing.
	_, below := app.acp_dock_card_point(p.app, 5)
	play.click_at(&p, x, below)
	play.assert_acp_buffer_focus(t, &p, "Second")
}

// Clicks focus the section under the pointer and map to the painted rows; a drag selects in Output;
// the wheel scrolls Output by pixels without touching the Buffer's own scroll line.
@(test)
play_acp_mouse_focus_select_and_wheel :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "Mouse")
	if session == nil {
		return
	}
	// Enough transcript that Output has something to scroll.
	for i in 0 ..< 40 {
		item: acp_client.Item
		item.kind = .Notice
		append(&item.text, ..transmute([]u8)fmt.tprintf("note %d", i))
		append(&session.client.items, item)
	}
	session.client.changed = true
	play.frames(&p, 3)

	geom := &session.geom
	testing.expect(t, geom.valid, "the painter recorded the section rectangles")
	out := geom.bodies[.Output]
	last_row_y := out.y + out.h - geom.step * 0.5
	col_x :: proc(geom: ^editor.Acp_Geometry, col: int) -> f32 {
		return geom.body_x + geom.cw * (f32(col) + 0.5)
	}

	// The last block (the fixture's subagent header, after the notes) is on the last row. Click
	// its third column: Output takes focus, the cursor lands on that character.
	layout := editor.acp_read_layout(session, .Output)
	last := layout.blocks[len(layout.blocks) - 1]
	last_text := layout.text[last.start:last.end]
	testing.expect(t, last.row_count == 1 && len(last_text) > 7, "the last block is one short row")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	x, y := app.acp_pane_point(p.app, col_x(geom, 2), last_row_y)
	play.click_at(&p, x, y)
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	view := &session.views[.Output]
	testing.expect(t, view.detached, "a click stops the tail-follow")
	testing.expect_value(t, view.cursor, last.start + 2)

	// Drag from the second to the seventh column of that row selects those characters in Visual.
	x, y = app.acp_pane_point(p.app, col_x(geom, 1), last_row_y)
	to_x, _ := app.acp_pane_point(p.app, col_x(geom, 6), last_row_y)
	play.drag_at(&p, x, y, to_x, y)
	play.assert_mode(t, &p, .Visual)
	layout = editor.acp_read_layout(session, .Output)
	lo, hi, selected := editor.acp_read_selection(session, .Output, layout.text)
	testing.expect(t, selected, "the drag selected text")
	if selected {
		testing.expect_value(t, layout.text[lo:hi], last_text[1:7])
	}

	// The wheel scrolls Output up by pixels; the cursor stays and the Buffer's scroll line is untouched.
	play.chord(&p, "escape")
	view.detached = false
	play.frames(&p, 2)
	before := view.scroll_px
	cursor := view.cursor
	buffer_scroll := editor.focused_buffer(&p.app.editor).scroll_line
	wx, wy := app.acp_pane_point(p.app, col_x(geom, 2), out.y + 10)
	play.wheel_at(&p, wx, wy, 1)
	testing.expect(t, view.detached, "the wheel pauses Output")
	testing.expect(t, view.free_scroll, "the wheel scrolls freely")
	testing.expect(t, view.scroll_px < before, "scrolled up")
	play.frames(&p, 2)
	testing.expect(t, view.scroll_px < before, "the painter keeps the wheel's position")
	testing.expect_value(t, view.cursor, cursor)
	testing.expect_value(t, editor.focused_buffer(&p.app.editor).scroll_line, buffer_scroll)
	after_up := view.scroll_px
	play.wheel_at(&p, wx, wy, -1)
	testing.expect(t, view.scroll_px > after_up, "scrolled back down")

	// A click on the Input box focuses Input and enters Insert (paste / @ / slash need Insert).
	ix, iy := app.acp_pane_point(p.app, col_x(geom, 0), geom.bodies[.Input].y + geom.step * 0.5)
	play.click_at(&p, ix, iy)
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.assert_mode(t, &p, .Insert)

	// Footer is status chrome only — not a navigable section (stay on Input after Input click).
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.assert_mode(t, &p, .Insert)
}

// Tool calls keep the text and diff the agent attached, the Output shows them under the tool title,
// and acp.permission-approve answers the picker (alt+y inside it).
@(test)
play_acp_tool_content_and_permission_approve :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("acp_tool.txt", "on disk")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "Tool")
	if session == nil || !prompt_until_permission(t, &p, path) {
		return
	}
	// Approve from inside the picker with the bound chord.
	play.chord(&p, "alt+y")
	testing.expect(t, play.wait_for_acp_text(&p, "permission: allow", 8 * time.Second), "the agent should see an allow")
	play.assert_picker_closed(t, &p)
	play.frames(&p, 2)

	session = editor.acp_focused_session(&p.app.editor)
	layout := editor.acp_read_layout(session, .Output)
	testing.expectf(t, strings.contains(layout.text, "Edit file"), "tool title: %q", layout.text)
	testing.expectf(t, strings.contains(layout.text, editor.FA_CHECK), "completed status icon: %q", layout.text)
	testing.expectf(t, strings.contains(layout.text, editor.acp_tool_kind_glyph("edit")), "edit kind icon: %q", layout.text)
	testing.expectf(t, strings.contains(layout.text, "Editing a.txt"), "tool text: %q", layout.text)
	testing.expectf(t, !strings.contains(layout.text, "• Edit file"), "no bullet title: %q", layout.text)
	testing.expectf(t, strings.contains(layout.text, "@@ a.txt"), "tool diff path: %q", layout.text)
	testing.expectf(t, strings.contains(layout.text, "-old line"), "tool diff removed: %q", layout.text)
	testing.expectf(t, strings.contains(layout.text, "+new line"), "tool diff added: %q", layout.text)
	testing.expect(t, !strings.contains(layout.text, "keep"), "unchanged diff lines are dropped")
	kinds: [editor.Acp_Block_Kind]int
	for block in layout.blocks {
		kinds[block.kind] += 1
	}
	testing.expect_value(t, kinds[.Tool], 1)
	testing.expect_value(t, kinds[.Tool_Body], 1)
	testing.expect_value(t, kinds[.Tool_Diff], 1)
	// The title, text and diff are painted as one group: no gap between them.
	for block, i in layout.blocks {
		if block.kind == .Tool || block.kind == .Tool_Body {
			testing.expectf(t, block.joined, "block %d (%v) joins the next", i, block.kind)
		}
	}
	// The footer's tool state follows the client item.
	for item in session.client.items {
		if item.kind == .Tool {
			testing.expect_value(t, item.status, "completed")
		}
	}
}

@(test)
play_acp_permission_deny_command :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("acp_deny.txt", "on disk")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	if connect_fixture(t, &p, "Deny") == nil || !prompt_until_permission(t, &p, path) {
		return
	}
	testing.expect(t, play.run_command(&p, "acp.permission-deny"), "the command runs")
	testing.expect(t, play.wait_for_acp_text(&p, "permission: cancelled", 8 * time.Second), "the agent should see a cancel")
	play.assert_picker_closed(t, &p)
	// Nothing is waiting any more: approving is refused, not a crash.
	play.run_command(&p, "acp.permission-approve")
	play.assert_picker_closed(t, &p)
}

// ACP Subagents are blocks of the Output section: `]` selects one (moving the Output cursor to its
// header), `za` folds it open and the body shows.
@(test)
play_acp_subagent_fold_visible_in_output :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "Sub")
	if session == nil {
		return
	}

	fold_closed := acp_client.subagent_fold_glyph(false)
	layout := editor.acp_read_layout(session, .Output)
	testing.expectf(
		t,
		strings.contains(layout.text, "Subagent: Investigator ") &&
		strings.contains(layout.text, fold_closed),
		"folded header: %q",
		layout.text,
	)
	testing.expect(t, !strings.contains(layout.text, "Nested fixture reply"), "a folded subagent hides its body")

	play.chord(&p, "]")
	play.flush_keys(&p)
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	layout = editor.acp_read_layout(session, .Output)
	offset, found := editor.acp_subagent_block_offset(layout, 0)
	testing.expect(t, found, "the subagent has a block")
	view := &session.views[.Output]
	testing.expect_value(t, view.cursor, offset)
	testing.expect(t, view.detached, "revealing a subagent stops the tail-follow")

	play.chord(&p, "z")
	play.chord(&p, "a")
	play.frames(&p, 2)
	fold_open := acp_client.subagent_fold_glyph(true)
	layout = editor.acp_read_layout(session, .Output)
	testing.expectf(
		t,
		strings.contains(layout.text, "Subagent: Investigator ") &&
		strings.contains(layout.text, fold_open),
		"open header: %q",
		layout.text,
	)
	testing.expectf(t, strings.contains(layout.text, "Investigate the failure."), "session_message body: %q", layout.text)
	testing.expectf(t, strings.contains(layout.text, "Nested fixture reply"), "open body: %q", layout.text)
	has_body := false
	for block in layout.blocks {
		has_body ||= block.kind == .Subagent_Body
	}
	testing.expect(t, has_body, "the body is its own block")
	offset, _ = editor.acp_subagent_block_offset(layout, 0)
	testing.expect_value(t, view.cursor, offset)
}

// The agent's modes and models are parsed; acp.cycle-mode and the pickers switch them.
@(test)
play_acp_modes_and_models :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "Modes")
	if session == nil {
		return
	}
	testing.expect_value(t, len(session.client.modes), 2)
	testing.expect_value(t, session.client.current_mode, "ask")
	testing.expect_value(t, len(session.client.models), 2)
	testing.expect_value(t, session.client.current_model, "fast")
	testing.expect_value(t, len(session.client.commands), 3)

	play.run_command(&p, "acp.cycle-mode")
	testing.expect_value(t, session.client.current_mode, "code")
	card, _ := editor.acp_dock_card(&p.app.editor, 0)
	testing.expectf(t, strings.has_suffix(card.status, "Code"), "the Dock card shows the mode: %q", card.status)

	testing.expect(t, play.run_command(&p, "acp.pick-mode"), "mode picker command runs")
	play.assert_picker_focus(t, &p, .Acp_Modes)
	play.assert_picker_row_count(t, &p, 2)
	testing.expect(t, play.picker_select_label(&p, "  Ask"), "the picker lists Ask")
	play.chord(&p, "enter")
	testing.expect_value(t, session.client.current_mode, "ask")

	testing.expect(t, play.run_command(&p, "acp.pick-model"), "model picker command runs")
	play.assert_picker_focus(t, &p, .Acp_Models)
	play.assert_picker_row_count(t, &p, 2)
	testing.expect(t, play.picker_select_label(&p, "  Deep"), "the picker lists Deep")
	play.chord(&p, "enter")
	testing.expect_value(t, session.client.current_model, "deep")
	play.assert_picker_closed(t, &p)
}

// Typing `/` in ACP input opens the slash-command picker (Rust maybe_open_acp_input_completion).
@(test)
play_acp_slash_opens_on_type :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	if connect_fixture(t, &p, "SlashAuto") == nil {
		return
	}

	play.run_command(&p, "acp.focus-input")
	play.type_text(&p, "/")
	play.assert_picker_focus(t, &p, .Acp_Slash)
	// Host /clear + /capabilities ahead of the fixture's three agent commands.
	play.assert_picker_row_count(t, &p, 5)

	play.type_text(&p, "rev")
	play.assert_picker_focus(t, &p, .Acp_Slash)
	play.assert_picker_row_count(t, &p, 1)
	testing.expect(t, play.picker_select_label(&p, "/review — Review the diff"), "filtered to /review")
	play.chord(&p, "enter")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), "/review ")
	play.assert_picker_closed(t, &p)
}

// acp.complete-slash completes the prompt's /command: one match at once, several through a picker.
@(test)
play_acp_complete_slash :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	if connect_fixture(t, &p, "Slash1") == nil {
		return
	}

	play.run_command(&p, "acp.focus-input")
	play.type_text(&p, "/rev")
	// Auto-open leaves the slash picker up; Escape closes it before the manual complete.
	play.assert_picker_focus(t, &p, .Acp_Slash)
	play.chord(&p, "escape")
	play.assert_picker_closed(t, &p)
	testing.expect(t, play.run_command(&p, "acp.complete-slash"), "command runs")
	play.assert_picker_closed(t, &p)
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), "/review ")
	play.assert_mode(t, &p, .Insert)

	// A new session starts with an empty prompt; "/" matches every command.
	if connect_fixture(t, &p, "Slash2") == nil {
		return
	}
	play.run_command(&p, "acp.focus-input")
	play.type_text(&p, "/")
	play.assert_picker_focus(t, &p, .Acp_Slash)
	play.assert_picker_row_count(t, &p, 5)
	testing.expect(t, play.picker_select_label(&p, "/run — Run it"), "the picker lists /run")
	play.chord(&p, "enter")
	session = editor.acp_focused_session(&p.app.editor)
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), "/run ")
}

// Host `/clear` and `/capabilities` still open the slash picker when the agent offers no commands.
@(test)
play_acp_slash_opens_with_host_commands_when_agent_empty :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "HostSlash")
	if session == nil {
		return
	}
	for &command in session.client.commands {
		delete(command.id, session.client.allocator)
		delete(command.name, session.client.allocator)
		delete(command.description, session.client.allocator)
	}
	clear(&session.client.commands)
	play.run_command(&p, "acp.focus-input")
	play.type_text(&p, "/")
	play.assert_picker_focus(t, &p, .Acp_Slash)
	play.assert_picker_row_count(t, &p, 2)
	testing.expect(t, play.picker_select_label(&p, "/clear — Start a new ACP session"), "host /clear")
	testing.expect(t, play.picker_select_label(&p, "/capabilities — Show ACP session capabilities"), "host /capabilities")
}

// Typing `@` in ACP input opens the file-mention picker of git-visible files.
@(test)
play_acp_file_mention_opens_on_at :: proc(t: ^testing.T) {
	root, fixture_path, fixture_ok := play.make_git_worktree("tracked.txt", "hello\n")
	defer delete(fixture_path)
	if !testing.expect(t, fixture_ok, "fixture git Worktree should be created") {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_project_workspace(&p, root), "should open Project Workspace")
	if connect_fixture(t, &p, "AtFile") == nil {
		return
	}

	play.run_command(&p, "acp.focus-input")
	play.type_text(&p, "@")
	play.assert_picker_focus(t, &p, .Acp_File)
	play.assert_picker_query(t, &p, "")
	testing.expect(t, play.picker_select_label(&p, "tracked.txt"), "lists tracked.txt")
	play.type_text(&p, "zzznomatch")
	play.assert_picker_focus(t, &p, .Acp_File)
	// Inline @ typing lives in the ACP input; picker.query must still mirror it for the `>` line.
	play.assert_picker_query(t, &p, "zzznomatch")
	for _ in 0..<10 {
		play.chord(&p, "backspace")
	}
	play.type_text(&p, "tracked")
	play.assert_picker_query(t, &p, "tracked")
	testing.expect(t, play.picker_select_label(&p, "tracked.txt"), "filter still lists tracked.txt")
	play.chord(&p, "enter")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), "@tracked.txt ")
	play.assert_picker_closed(t, &p)
}

// Ctrl+Shift+V pastes a clipboard image into the ACP input as an ![Image](acp-image:N) mention.
@(test)
play_acp_paste_image_into_input :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "PasteImg")
	if session == nil {
		return
	}

	play.set_fake_clipboard_image("shot", "image/png", "YWJjMTIz")
	play.run_command(&p, "acp.focus-input")
	testing.expect(t, play.chord(&p, "ctrl+shift+v"), "paste image")
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), "![shot](acp-image:0) ")
	testing.expect_value(t, len(session.pasted_images), 1)
	testing.expect_value(t, session.pasted_images[0].data_b64, "YWJjMTIz")
}

// acp.pick-session asks the focused agent for persisted sessions (`session/list`) and loads one.
@(test)
play_acp_pick_session_lists_and_loads_saved :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	session := connect_fixture(t, &p, "PickSaved")
	if session == nil {
		return
	}

	testing.expect(t, play.run_command(&p, "acp.pick-session"), "pick-session runs")
	testing.expect(t, play.wait_for_picker(&p, .Acp_Sessions, 8 * time.Second), "session/list opens picker")
	play.assert_picker_row_count(t, &p, 3)
	play.assert_picker_row(t, &p, 0, "Current root (current)")
	play.assert_picker_row(t, &p, 1, "Saved Alpha")
	play.assert_picker_row(t, &p, 2, "Saved Beta")
	play.assert_picker_row_path(t, &p, 2, "saved-2")

	testing.expect(t, play.picker_select_label(&p, "Saved Beta"), "select Saved Beta")
	play.chord(&p, "enter")
	testing.expect(t, play.wait_for_acp_text(&p, "Loaded saved-2", 8 * time.Second), "session/load lands")
	testing.expect_value(t, session.client.session_id, "saved-2")
	play.assert_acp_buffer_focus(t, &p, "*acp [Saved Beta]*")
}
