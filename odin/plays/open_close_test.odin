package plays

import "core:testing"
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
