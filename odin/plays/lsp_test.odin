package plays

import "core:strings"
import "core:testing"
import "core:time"
import "clients:lsp_client"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:play"

@(test)
play_lsp_diagnostics_completion_and_hover :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("lsp_fixture.odin", "pri")
	testing.expect(t, fixture_ok, "source fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the source fixture")
	id, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started, "Language Server Session should start through Process Registry")
	if !started {
		return
	}
	play.assert_owned_process_running(t, &p, id)

	testing.expect(
		t,
		play.wait_for_diagnostics(&p, 1, 8 * time.Second),
		"fixture server should publish one diagnostic",
	)
	play.assert_diagnostic(t, &p, 0, 0, 3, "fixture diagnostic")

	// Files open with the cursor at the top; complete the word at the end of the line.
	play.chord(&p, "A")
	testing.expect(t, play.request_completion(&p), "completion request should be sent")
	testing.expect(
		t,
		play.wait_for_completions(&p, 3, 8 * time.Second),
		"fixture server should return three completions",
	)
	play.assert_completion(t, &p, 0, "print")
	testing.expect(t, play.accept_completion(&p, 0), "completion should be accepted")
	play.assert_buffer_text(t, &p, "print")

	testing.expect(t, play.request_hover(&p), "hover request should be sent")
	testing.expect(
		t,
		play.wait_for_hover(&p, "fixture hover", 8 * time.Second),
		"fixture server hover should become observable",
	)
	play.assert_hover(t, &p, "fixture hover")
}

@(test)
play_lsp_work_done_progress_toasts :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("lsp_progress.odin", "pri")
	testing.expect(t, fixture_ok, "source fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the source fixture")
	id, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started, "Language Server Session should start through Process Registry")
	if !started {
		return
	}
	play.assert_owned_process_running(t, &p, id)

	testing.expect(
		t,
		play.wait_for_diagnostics(&p, 1, 8 * time.Second),
		"fixture server should publish diagnostics before progress asserts",
	)
	testing.expect(
		t,
		play.wait_for_notification_body(&p, "Indexed workspace", 8 * time.Second),
		"fixture server should publish indexing progress end",
	)
	testing.expect(
		t,
		play.wait_for_notification_body(&p, "Roots Scanned", 8 * time.Second),
		"fixture server should publish a second progress toast",
	)
	pct, found := play.notification_progress_for_body(&p, "Indexed workspace")
	testing.expect(t, found, "indexing end toast should remain visible briefly")
	testing.expectf(t, pct == 58, "indexing progress should keep last percentage, got %d", pct)
	roots_pct, roots_found := play.notification_progress_for_body(&p, "Roots Scanned")
	testing.expect(t, roots_found, "roots progress toast should remain visible briefly")
	testing.expectf(t, roots_pct == 40, "roots progress should keep last percentage, got %d", roots_pct)
}

// Save must flush didChange before didSave so the server sees the written text
// (handle_input save runs before lsp_poll in the same frame).
@(test)
play_lsp_save_flushes_did_change_before_did_save :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("lsp_save_sync.odin", "package demo\n")
	testing.expect(t, fixture_ok, "source fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the source fixture")
	id, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started, "Language Server Session should start through Process Registry")
	if !started {
		return
	}
	play.assert_owned_process_running(t, &p, id)

	session: ^lsp_client.Session
	for &server in p.app.editor.lsp_servers {
		if server.session.process_id == id {
			session = &server.session
			break
		}
	}
	testing.expect(t, session != nil, "fixture session should exist")
	if session == nil {
		return
	}

	ready := false
	start := time.now()
	for time.since(start) < 8 * time.Second {
		if !app.frame(p.app) {
			break
		}
		if lsp_client.ready(session) && len(session.documents) > 0 {
			ready = true
			break
		}
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, ready, "fixture session should initialize and track the open document")
	if !ready {
		return
	}

	focused := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, focused != nil && focused.kind == .File, "focused File Buffer")
	if focused == nil {
		return
	}

	before := strings.clone(session.documents[0].text, context.temp_allocator)
	testing.expect(t, len(before) > 0, "session should track the open document text")

	marker :: "SAVE_SYNC_MARKER\n"
	testing.expect(t, buffer.insert(&focused.text, buffer.length(&focused.text), marker), "edit without lsp_poll")
	testing.expect(t, !strings.contains(before, "SAVE_SYNC_MARKER"), "pre-save server copy must lack the edit")
	testing.expect(
		t,
		session.documents[0].text == before,
		"edit without lsp_poll must leave the session copy stale",
	)

	testing.expect(t, editor.save_focused(&p.app.editor), "save should write and notify LSP")

	after := session.documents[0].text
	testing.expect(
		t,
		strings.contains(after, "SAVE_SYNC_MARKER"),
		"didChange must flush before didSave so the session copy matches the saved Buffer",
	)
	testing.expect(
		t,
		after == buffer.contents(&focused.text, context.temp_allocator),
		"session document text must match Buffer after save",
	)
}
