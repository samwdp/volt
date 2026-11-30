package plays

import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:play"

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
	play.chord(&p, "ctrl+tab")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	play.assert_mode(t, &p, .Normal)
	play.chord(&p, "ctrl+tab")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.chord(&p, "ctrl+k")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)

	// Select the first word of the Output text and yank it.
	layout := editor.acp_read_layout(session, .Output)
	words := strings.fields(layout.text, context.temp_allocator)
	testing.expect(t, len(words) > 0, "Output should hold the agent reply")
	if len(words) == 0 {
		return
	}
	play.keys(&p, "ggve")
	play.assert_mode(t, &p, .Visual)
	play.keys(&p, "y")
	play.assert_mode(t, &p, .Normal)

	// Read-only: edit keys do nothing in Output.
	before := layout.text
	play.keys(&p, "dd")
	layout = editor.acp_read_layout(session, .Output)
	testing.expect_value(t, layout.text, before)

	// The yank went through the registers: paste it into the Input section.
	play.chord(&p, "ctrl+tab")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.keys(&p, "p")
	testing.expect_value(t, editor.acp_input(&p.app.editor, session), words[0])

	// `i` in Output goes to Input in Insert (a bar caret).
	play.chord(&p, "ctrl+k")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Output)
	play.keys(&p, "i")
	testing.expect_value(t, editor.acp_section(session), editor.Acp_Section.Input)
	play.assert_mode(t, &p, .Insert)
	testing.expect_value(t, app.caret_shape(p.app), app.Caret_Shape.Bar)
	play.chord(&p, "escape")
	testing.expect_value(t, app.caret_shape(p.app), app.Caret_Shape.Block)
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
