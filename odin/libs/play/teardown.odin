package play

import "core:testing"
import "libs:app"
import "libs:editor"

// Application Quit: one global teardown of the Process Registry. True once it is empty.
application_quit :: proc(p: ^Play) -> bool {
	app.quit(&p.app)
	return editor.process_count(&p.app.editor) == 0
}

// Process Launch of an Owned Process carrying `share_key`, tagged to the active Workspace.
// No Popup opens; a second launch with the same Share Key joins the first.
launch_shared_process :: proc(
	p: ^Play,
	share_key, program: string,
	args: []string,
) -> (
	id: editor.Owned_Process_Id,
	ok: bool,
) {
	id = editor.launch_shared_process(&p.app.editor, share_key, program, args) or_return
	ok = app.frame(&p.app)
	return
}

assert_process_count :: proc(t: ^testing.T, p: ^Play, expected: int, loc := #caller_location) {
	actual := editor.process_count(&p.app.editor)
	testing.expectf(t, actual == expected, "Process Registry entries: expected %d, got %d", expected, actual, loc = loc)
}

// Asserts the Owned Process is not running: it exited, or Application Quit forgot it.
assert_owned_process_gone :: proc(
	t: ^testing.T,
	p: ^Play,
	id: editor.Owned_Process_Id,
	loc := #caller_location,
) {
	testing.expect(t, !editor.owned_process_running(&p.app.editor, id), "Owned Process should be gone", loc = loc)
}
