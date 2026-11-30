package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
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
	// While the picker is up, typing in the ACP input is unaffected by streamed text.
	play.chord(&p, "enter")

	testing.expect(t, play.wait_for_acp_text(&p, "permission: allow", 8 * time.Second), "the agent should see the choice")
	testing.expect(t, play.wait_for_acp_text(&p, "──── ready ·", 8 * time.Second), "the turn should end")
	target := editor.acp_buffer_by_name(&p.app.editor, "Agent")
	text := buffer.contents(&target.text, context.temp_allocator)
	testing.expectf(t, strings.contains(text, "## You\n"), "prompt echoed: %q", text)
	testing.expectf(t, strings.contains(text, "read: on disk edited"), "read saw the unsaved Buffer: %q", text)
	testing.expectf(t, strings.contains(text, "• Edit file [completed]"), "tool call rendered: %q", text)
	testing.expectf(t, strings.contains(text, "──── ready ·"), "turn ended: %q", text)
	// The input region is empty again after sending.
	testing.expectf(t, strings.has_suffix(text, "ctrl+enter sends ────\n"), "input cleared: %q", text)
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
	// Through the client picker, as a user would: the first row is Cursor Agent.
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
