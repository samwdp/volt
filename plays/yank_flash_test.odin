package plays

import "core:testing"
import "libs:editor"
import "libs:play"

// A yank tints exactly what it copied, fades out, and an edit drops the tint at once.
@(test)
play_yank_flash_tints_the_yank_then_fades :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)
	e := &p.app.editor
	b := &editor.focused_buffer(e).text

	play.keys(&p, "i")
	play.type_text(&p, "hello world\nsecond")
	play.chord(&p, "escape")
	play.keys(&p, "gg0")
	play.flush_keys(&p)
	testing.expect_value(t, editor.yank_flash_strength(e, b), f32(0))

	// `yiw` tints the word, not the line.
	play.keys(&p, "yiw")
	testing.expect(t, editor.yank_flash_strength(e, b) > 0, "yiw starts the flash")
	sc, ec, on := editor.yank_flash_display_cols(e, b, 0, "hello world")
	testing.expect(t, on && sc == 0 && ec == 5, "the flash covers `hello`")
	_, _, second := editor.yank_flash_display_cols(e, b, 1, "second")
	testing.expect(t, !second, "the next line is not tinted")

	// It fades, then ends.
	full := editor.yank_flash_strength(e, b)
	editor.tick_key_sequence(e, editor.YANK_FLASH_MS / 2)
	half := editor.yank_flash_strength(e, b)
	testing.expectf(t, half > 0 && half < full, "fades: %v then %v", full, half)
	editor.tick_key_sequence(e, editor.YANK_FLASH_MS)
	testing.expect_value(t, editor.yank_flash_strength(e, b), f32(0))

	// `yy` tints the whole line and its newline.
	play.keys(&p, "yy")
	sc, ec, on = editor.yank_flash_display_cols(e, b, 0, "hello world")
	testing.expect(t, on && sc == 0 && ec == 12, "yy covers the line and its newline")

	// An edit (here `P`, which moves the yanked text down) drops the flash.
	play.keys(&p, "P")
	testing.expect_value(t, editor.yank_flash_strength(e, b), f32(0))

	// A delete is not a yank: no flash.
	play.keys(&p, "dd")
	testing.expect_value(t, editor.yank_flash_strength(e, b), f32(0))
}
