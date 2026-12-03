package plays

import "core:testing"
import "core:time"
import "libs:play"

@(test)
play_command_stream :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	// Echo, then stay alive so the Command Stream is live while the Owned Process is still registered.
	id, launched := play.launch_external_command(
		&p,
		"cmd.exe",
		[]string{"/c", "echo volt-stream& ping -n 4 127.0.0.1 >nul"},
	)
	testing.expect(t, launched, "Play should launch the External Command")

	testing.expect(
		t,
		play.wait_for_stream(&p, "volt-stream", 8 * time.Second),
		"Command Stream should receive live output",
	)
	play.assert_popup_focus(t, &p)
	play.assert_owned_process_running(t, &p, id)

	testing.expect(t, play.wait_owned_process(&p, id, 8 * time.Second), "Owned Process should complete")
	play.assert_owned_process_completed(t, &p, id, 0)
	play.assert_popup_focus(t, &p)
	play.assert_stream_text(t, &p, "volt-stream\r\n")
}
