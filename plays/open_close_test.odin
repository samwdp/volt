package plays

import "core:testing"
import "core:time"
import "libs:play"

@(test)
play_open_close :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the hidden shell")
	testing.expect(t, play.is_open(&p), "Play should report the shell as open")
	testing.expect(t, play.is_hidden(&p), "Play shell should be hidden")

	testing.expect(t, play.close(&p), "Play should close the shell cleanly")
	testing.expect(t, !play.is_open(&p), "Play should report the shell as closed")
}

// Application Quit must cancel an in-flight project discovery walk. Without cancel,
// `projects_destroy` joined a multi-drive scan and froze the UI on window close.
@(test)
play_close_while_project_scan_running :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	// Keep the warm scan in flight: one more frame, then close immediately.
	testing.expect(t, play.frames(&p, 1), "frame while scan may still be walking")
	start := time.now()
	testing.expect(t, play.close(&p), "close should succeed while project scan runs")
	elapsed := time.since(start)
	testing.expectf(
		t,
		elapsed < 3 * time.Second,
		"close joined project scan too long: %v (cancel missing?)",
		elapsed,
	)
}
