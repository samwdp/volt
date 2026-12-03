package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:model"
import "libs:play"

@(test)
play_wrap_keeps_unbroken_words_together :: proc(t: ^testing.T) {
	segs: [dynamic]editor.Wrap_Segment
	defer delete(segs)
	editor.wrap_line_into("alpha betagamma delta", 10, 10, &segs)
	testing.expect_value(t, len(segs), 3)
	if len(segs) != 3 {
		return
	}
	testing.expect_value(t, segs[0].start_rune, 0)
	testing.expect_value(t, segs[0].end_rune, 6)
	testing.expect_value(t, segs[1].start_rune, 6)
	testing.expect_value(t, segs[1].end_rune, 16)
	testing.expect_value(t, segs[2].start_rune, 16)
	testing.expect_value(t, segs[2].end_rune, 21)
}

@(test)
play_wrap_hard_breaks_only_overlong_tokens :: proc(t: ^testing.T) {
	segs: [dynamic]editor.Wrap_Segment
	defer delete(segs)
	editor.wrap_line_into("short supercalifragilistic more", 10, 10, &segs)
	testing.expect(t, len(segs) >= 3, "overlong token needs multiple rows")
	if len(segs) < 3 {
		return
	}
	testing.expect_value(t, segs[0].end_rune, 6) // "short "
	// Remaining token wider than 10 must hard-break, not overflow past wrap width.
	second_w := segs[1].end_rune - segs[1].start_rune
	testing.expect(t, second_w <= 10, "hard-break stays within wrap cols")
}

@(test)
play_toggle_line_wrap_command :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_command_registered(t, &p, "buffer.toggle_line_wrap")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "Scratch should be focused")
	if focused == nil {
		return
	}
	testing.expect(t, focused.kind == model.Buffer_Kind.Scratch, "boot focuses Scratch")
	testing.expect(t, focused.line_wrap, "Scratch defaults to wrap on")

	testing.expect(t, play.run_command(&p, "buffer.toggle_line_wrap"))
	testing.expect(t, !focused.line_wrap, "toggle should turn wrap off")
	testing.expect(t, play.run_command(&p, "buffer.toggle_line_wrap"))
	testing.expect(t, focused.line_wrap, "toggle should turn wrap back on")
}

@(test)
play_wrap_cursor_stays_in_viewport_on_long_lines :: proc(t: ^testing.T) {
	b := strings.builder_make()
	for i in 0 ..< 40 {
		if i > 0 {
			strings.write_byte(&b, '\n')
		}
		fmt.sbprintf(&b, "line-%02d ", i)
		for _ in 0 ..< 20 {
			strings.write_string(&b, "wordchunk ")
		}
	}
	text := strings.to_string(b)
	defer delete(text)
	path, ok := play.write_fixture("wrap-long.txt", text)
	testing.expect(t, ok, "fixture should write")
	if !ok {
		return
	}
	defer delete(path)
	defer play.remove_fixture(path)

	p, opened := play.open()
	testing.expect(t, opened, "Play should open")
	if !opened {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "open wrapped fixture")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.line_wrap, "File Buffer wraps by default")

	play.keys(&p, "G")
	play.assert_cursor_in_viewport(t, &p)

	testing.expect(t, play.run_command(&p, "buffer.toggle_line_wrap"))
	testing.expect(t, focused != nil && !focused.line_wrap)
	play.assert_cursor_in_viewport(t, &p)

	testing.expect(t, play.run_command(&p, "buffer.toggle_line_wrap"))
	play.keys(&p, "gg")
	for _ in 0 ..< 15 {
		play.keys(&p, "j")
	}
	play.assert_cursor_in_viewport(t, &p)
}

@(test)
play_picker_defaults_wrap_off :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.run_command(&p, "picker.commands"), "open command picker")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == model.Buffer_Kind.Picker, "picker focuses Picker Buffer")
	if focused != nil {
		testing.expect(t, !focused.line_wrap, "Picker Buffer defaults wrap off")
	}
}
