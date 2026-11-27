package plays

import "core:testing"
import "core:time"
import "libs:play"

@(test)
play_terminal_popup_pty :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_package_active(t, &p, "terminal")
	testing.expect(t, play.run_command(&p, "terminal.popup"), "terminal.popup should run")
	play.assert_terminal_popup(t, &p)

	id, tracked := play.terminal_process(&p)
	testing.expect(t, tracked, "terminal should be backed by an Owned Process")
	play.assert_owned_process_running(t, &p, id)

	// cmd consumes the caret, so only the command's output contains "volt-pty".
	testing.expect(t, play.type_text(&p, "echo volt-^pty"), "text should reach the terminal")
	testing.expect(t, play.chord(&p, "enter"), "enter should reach the terminal")
	testing.expect(
		t,
		play.wait_for_stream(&p, "volt-pty", 8 * time.Second),
		"terminal Buffer should show the command output",
	)
	play.assert_terminal_popup(t, &p)
	play.assert_owned_process_running(t, &p, id)
}
