package plays

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"
import "clients:acp_client"
import "libs:app"
import "libs:editor"
import "libs:play"
import "libs:ui"

// ctrl+tab walks the ACP Buffer's sections, Output is read-only with its own cursor, and a Visual
// selection there yanks the text the user sees through the normal register / clipboard path.
@(test)
play_acp_sections_navigate_select_and_yank :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "Sections")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "the ACP Buffer should be focused")
	if session == nil {
		return
	}

	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	// Cycle order: Plan, Output, Input (footer is chrome, not a section).
	play.chord(&p, "ctrl+tab")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	play.assert_mode(t, &p, .Normal)
	play.chord(&p, "ctrl+tab")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.chord(&p, "ctrl+p")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)

	// Select the first word of the Output text and yank it.
	// Clone before any paint/chord — acp_read_layout uses temp_allocator.
	layout := editor.acp_read_layout(session, .Output)
	before := strings.clone(layout.text)
	defer delete(before)
	words := strings.fields(before, context.temp_allocator)
	testing.expect(t, len(words) > 0, "Output should hold the agent reply")
	if len(words) == 0 {
		return
	}
	first_word := strings.clone(words[0])
	defer delete(first_word)
	play.keys(&p, "ggve")
	play.assert_mode(t, &p, .Visual)
	play.keys(&p, "y")
	play.assert_mode(t, &p, .Normal)

	// Read-only: edit keys do nothing in Output.
	play.keys(&p, "dd")
	layout = editor.acp_read_layout(session, .Output)
	testing.expect_value(t, layout.text, before)

	// The yank went through the registers: paste it into the Input section.
	play.chord(&p, "ctrl+tab")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.keys(&p, "p")
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), first_word)

	// `i` in Output goes to Input in Insert (a bar caret).
	play.chord(&p, "ctrl+p")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	play.keys(&p, "i")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.assert_mode(t, &p, .Insert)
	testing.expect_value(t, app.caret_shape(p.app), ui.Caret_Shape.Bar)
	play.chord(&p, "escape")
	testing.expect_value(t, app.caret_shape(p.app), ui.Caret_Shape.Block)
}

// ctrl+j / ctrl+k keep moving Panes inside an ACP Buffer; section steps use ctrl+n / ctrl+p.
@(test)
play_acp_ctrl_jk_moves_panes_not_sections :: proc(t: ^testing.T) {
	path, wrote := play.write_fixture("acp_pane_move.txt", "sibling\n")
	testing.expect(t, wrote, "fixture file")
	if !wrote {
		return
	}
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "PaneMove")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "the ACP Buffer should be focused")
	if session == nil {
		return
	}

	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.chord(&p, "ctrl+n")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	play.chord(&p, "ctrl+p")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)

	play.run_command(&p, "pane.split-horizontal")
	testing.expect(t, play.open_file(&p, path), "open sibling file in the new Pane")
	play.assert_pane_layout(t, &p, 2, 1, .Horizontal)
	play.chord(&p, "ctrl+k")
	play.assert_pane_layout(t, &p, 2, 0, .Horizontal)
	testing.expect(t, editor.acp_focused_session(&p.app.editor) == session, "focus returned to ACP")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.chord(&p, "ctrl+j")
	play.assert_pane_layout(t, &p, 2, 1, .Horizontal)
	testing.expect(t, editor.acp_focused_session(&p.app.editor) == nil, "ctrl+j left the ACP Pane")
}

// Unfocused ACP panes keep section chrome. Looking up by focus alone fell back to the plain
// Buffer painter and leaked `![Image](acp-image:N)` tokens into the split.
@(test)
play_acp_unfocused_split_keeps_session_chrome :: proc(t: ^testing.T) {
	path, wrote := play.write_fixture("acp_split_sibling.txt", "sibling\n")
	testing.expect(t, wrote, "fixture file")
	if !wrote {
		return
	}
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "SplitChrome")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "the ACP Buffer should be focused")
	if session == nil {
		return
	}
	acp_buffer := session.buffer
	play.frames(&p, 1)
	testing.expect(t, session.geom.valid, "focused paint records geometry")

	// Split first (both Panes show ACP), then open a file in the focused Pane.
	play.run_command(&p, "pane.split-vertical")
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)
	testing.expect(t, play.open_file(&p, path), "open sibling file in the new Pane")
	play.assert_pane_buffer(t, &p, 0, "SplitChrome")
	play.assert_pane_buffer(t, &p, 1, "acp_split_sibling.txt")
	testing.expect(t, editor.acp_focused_session(&p.app.editor) == nil, "focus left the ACP Buffer")
	testing.expect(t, editor.acp_session_for_buffer(&p.app.editor, acp_buffer) == session, "session still keyed by Buffer")

	session.geom.valid = false
	play.frames(&p, 2)
	testing.expect(t, session.geom.valid, "unfocused ACP Pane still paints section chrome")
	testing.expect(t, session.geom.frames[.Output].h > 0, "Output frame stays laid out")
	testing.expect(t, session.geom.frames[.Input].h > 0, "Input frame stays laid out")
}

// ACP Input is a normal editable Buffer: Visual select/delete edits only the prompt, `gg` stays
// after the transcript, and an empty line does not invent junk bytes.
@(test)
play_acp_input_acts_like_buffer :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "InputEdit")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	if !play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second) {
		testing.expect(t, false, "session should connect")
		return
	}
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "the ACP Buffer should be focused")
	if session == nil {
		return
	}

	floor := session.transcript_len
	play.keys(&p, "i")
	play.type_text(&p, "hello\n\nworld")
	play.chord(&p, "escape")
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), "hello\n\nworld")

	// Empty middle line: cursor sits on '\n' but the Buffer text stays clean (no tofu byte).
	play.keys(&p, "ggj")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "focused Buffer")
	if focused == nil {
		return
	}
	testing.expect(t, focused.text.cursor >= floor, "cursor stays in the prompt")
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), "hello\n\nworld")

	// `gg` must not jump into the transcript.
	play.keys(&p, "gg")
	testing.expect_value(t, focused.text.cursor, floor)

	// Visual delete of the first word leaves the rest of the prompt; transcript length unchanged.
	play.keys(&p, "ved")
	testing.expect_value(t, session.transcript_len, floor)
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), "\n\nworld")
}

// Frame loop must Free_All the default temp arena. Without that, ACP paint scratch grows forever
// (multi‑GB RSS / pagefile thrash). After many paints, capacity should stay near one backing block.
@(test)
play_acp_temp_arena_stays_bounded_across_frames :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "TempArena")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "the ACP Buffer should be focused")
	if session == nil {
		return
	}

	// Heavy layout: many tool rows so each paint allocates wrap/scratch like a real session.
	for i in 0 ..< 40 {
		item: acp_client.Item
		item.kind = .Tool
		item.title = strings.clone("read", session.client.allocator)
		item.status = strings.clone("completed", session.client.allocator)
		item.tool_kind = strings.clone("read", session.client.allocator)
		item.content.allocator = session.client.allocator
		append(&item.content, ..transmute([]u8)fmt.tprintf("line %d of tool output that wraps a bit\n", i))
		append(&session.client.items, item)
	}
	session.client.changed = true

	play.chord(&p, "ctrl+p")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	testing.expect(t, play.frames(&p, 2), "settle paint")

	arena := &runtime.global_default_temp_allocator_data.arena
	baseline := arena.total_capacity
	testing.expect(t, play.frames(&p, 240), "many ACP paint frames")
	// free_all keeps the first block; capacity must not keep growing across frames.
	testing.expect(
		t,
		arena.total_capacity <= baseline + 8 * runtime.Megabyte,
		fmt.tprintf(
			"temp arena grew across frames: baseline=%d after=%d used=%d",
			baseline,
			arena.total_capacity,
			arena.total_used,
		),
	)
}

// Windows tool payloads often arrive as CRLF. File buffers strip `\r` on load; ACP tool content
// used to keep it, so Output paint expanded C0 `\r` to caret `^M` at each line end.
@(test)
play_acp_tool_content_strips_crlf_so_output_has_no_caret_m :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "ToolCRLF")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "the ACP Buffer should be focused")
	if session == nil {
		return
	}

	item: acp_client.Item
	item.kind = .Tool
	item.title = strings.clone("search", session.client.allocator)
	item.status = strings.clone("completed", session.client.allocator)
	item.tool_kind = strings.clone("search", session.client.allocator)
	item.content.allocator = session.client.allocator
	append(&item.content, ..transmute([]u8)string("mapOptions: IAzureMapOptions }\r\nclassName=\"w-full\"\r"))
	append(&session.client.items, item)
	session.client.changed = true

	layout := editor.acp_read_layout(session, .Output)
	testing.expectf(t, strings.contains(layout.text, "mapOptions: IAzureMapOptions }"), "tool body kept: %q", layout.text)
	testing.expectf(t, !strings.contains_rune(layout.text, '\r'), "layout must not keep CR (paint would show ^M): %q", layout.text)
	testing.expectf(t, strings.contains(layout.text, "className=\"w-full\""), "second CRLF line kept: %q", layout.text)
}

// Plan/Output used to swallow printable keys not on a short allowlist, so Workspace binds
// like `\` (pane.split-vertical) / `|` (split-horizontal) never reached the keymap.
@(test)
play_acp_output_passes_split_keybinds :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "SplitKeys")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "the ACP Buffer should be focused")
	if session == nil {
		return
	}

	play.chord(&p, "ctrl+p")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	play.assert_mode(t, &p, .Normal)
	play.assert_pane_layout(t, &p, 1, 0, .None)

	testing.expect(t, play.chord(&p, "\\"), `\\ should reach pane.split-vertical`)
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)

	// Max two Panes: close the new one, then `|` must also reach the keymap.
	play.run_command(&p, "pane.close")
	play.assert_pane_layout(t, &p, 1, 0, .None)
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	testing.expect(t, play.chord(&p, "|"), `| should reach pane.split-horizontal`)
	play.assert_pane_layout(t, &p, 2, 1, .Horizontal)
}
