package plays

import "core:testing"
import "core:time"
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
