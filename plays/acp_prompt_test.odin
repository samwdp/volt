package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "clients:acp_client"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:play"

// A full ACP prompt cycle against the fixture agent: typed input is sent with ctrl+enter, the agent
// reads a file through the editor (seeing unsaved Buffer text), asks permission (answered in a
// picker), reports a tool call and ends the turn. Streaming never touches the input being typed.
@(test)
play_acp_prompt_permission_and_file_read :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("acp_read.txt", "on disk")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	// The file is open with an unsaved edit: the agent must read the Buffer, not the disk.
	testing.expect(t, play.open_file(&p, path), "fixture file should open")
	play.keys(&p, "A")
	play.type_text(&p, " edited")
	play.chord(&p, "escape")

	_, started := play.start_fixture_acp_agent(&p, "Agent")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")

	// Type the prompt (the fixture treats it as a path) and send it.
	play.run_command(&p, "acp.focus-input")
	play.type_text(&p, path)
	play.chord(&p, "ctrl+enter")

	// The permission picker opens; pick "Allow".
	opened := false
	start := time.now()
	for time.since(start) < 8 * time.Second {
		app.frame(p.app)
		if source, open := editor.picker_source(&p.app.editor); open && source == .Acp_Permission {
			opened = true
			break
		}
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, opened, "permission request should open a picker")
	if opened {
		app.frame(p.app)
		rows := editor.picker_rows(&p.app.editor)
		testing.expect(t, len(rows) >= 1, "permission picker should list options")
		if len(rows) >= 1 {
			testing.expectf(t, rows[0].label == "Allow", "option label should be the choice name, got %q", rows[0].label)
			testing.expectf(t, !strings.contains(rows[0].label, "Edit file"), "option label must not repeat the tool title: %q", rows[0].label)
		}
		preview := editor.picker_preview_text(&p.app.editor)
		testing.expectf(t, preview == "Edit file", "preview split should show the tool title, got %q", preview)
	}
	// While the picker is up, typing in the ACP input is unaffected by streamed text.
	play.chord(&p, "enter")

	testing.expect(t, play.wait_for_acp_text(&p, "permission: allow", 8 * time.Second), "the agent should see the choice")
	testing.expect(t, play.wait_for_acp_text(&p, "──── ready ·", 8 * time.Second), "the turn should end")
	target := editor.acp_buffer_by_name(&p.app.editor, "Agent")
	text := buffer.contents(&target.text, context.temp_allocator)
	testing.expectf(t, strings.contains(text, "## You\n"), "prompt echoed: %q", text)
	testing.expectf(t, strings.contains(text, "read: on disk edited"), "read saw the unsaved Buffer: %q", text)
	testing.expectf(t, strings.contains(text, "Edit file [completed]"), "tool call rendered: %q", text)
	testing.expectf(t, strings.contains(text, "──── ready ·"), "turn ended: %q", text)
	// The input region is empty again after sending.
	testing.expectf(t, strings.has_suffix(text, "ctrl+enter sends ────\n"), "input cleared: %q", text)
}

// Claude ACP advertises models via configOptions (category model), not models.availableModels.
@(test)
play_acp_config_options_fill_model_picker :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "Models")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "ACP session focused")
	if session == nil {
		return
	}
	testing.expectf(t, len(session.client.models) >= 3, "configOptions models: %d", len(session.client.models))
	testing.expect_value(t, session.client.model_config_id, "model")
	testing.expect_value(t, session.client.current_model, "fast")
	ids: [dynamic]string
	ids.allocator = context.temp_allocator
	for choice in session.client.models {
		append(&ids, choice.id)
	}
	joined := strings.join(ids[:], ",", context.temp_allocator)
	testing.expectf(t, strings.contains(joined, "fast"), "has fast: %s", joined)
	testing.expectf(t, strings.contains(joined, "deep"), "has deep: %s", joined)
	testing.expectf(t, strings.contains(joined, "default"), "has default: %s", joined)
}

// Cursor-style `cursor/update_todos` (request form) must update the Plan pane and answer the agent.
@(test)
play_acp_cursor_update_todos_marks_plan_complete :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "PlanTodos")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "session should connect")

	play.run_command(&p, "acp.focus-input")
	play.type_text(&p, "PLAN_TODOS")
	play.chord(&p, "ctrl+enter")

	testing.expect(t, play.wait_for_acp_text(&p, "plan todos updated", 8 * time.Second), "fixture should finish update_todos")
	session := editor.acp_focused_session(&p.app.editor)
	testing.expect(t, session != nil, "ACP session focused")
	if session == nil {
		return
	}
	plan := editor.acp_plan_text(&session.client, context.temp_allocator)
	testing.expectf(t, strings.contains(plan, "Fixture plan A"), "plan has A: %q", plan)
	testing.expectf(t, strings.contains(plan, "Fixture plan B"), "plan has B: %q", plan)
	// Both rows completed — no pending checkbox / spinner left.
	testing.expectf(t, !strings.contains(plan, "[ ]"), "no ASCII pending left: %q", plan)
	testing.expectf(t, !strings.contains(plan, "[~]"), "no ASCII in-progress left: %q", plan)
	display := acp_client.display_text(&session.client, context.temp_allocator)
	testing.expectf(t, strings.contains(display, "[x] Fixture plan A"), "A completed in transcript: %q", display)
	testing.expectf(t, strings.contains(display, "[x] Fixture plan B"), "B completed in transcript: %q", display)
}

// The real Cursor agent (`agent acp`) connects: it speaks newline-delimited JSON
// (set VOLT_PLAY_CURSOR=1; needs the agent installed and logged in).
@(test)
play_acp_cursor_agent_connects :: proc(t: ^testing.T) {
	if value, found := os.lookup_env("VOLT_PLAY_CURSOR", context.temp_allocator); !found || value != "1" {
		return
	}
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	// Through the client picker, as a user would: the first row is the fixture (or Grok).
	testing.expect(t, play.run_command(&p, "acp.pick-client"), "client picker opens")
	play.chord(&p, "enter")
	start := time.now()
	connected := false
	for time.since(start) < 60 * time.Second && !connected {
		play.frames(&p, 1)
		for &session in p.app.editor.acp_sessions {
			connected ||= session.client.connected
		}
		time.sleep(50 * time.Millisecond)
	}
	testing.expectf(t, connected, "connected; log %v", editor.messages(&p.app.editor))
}
