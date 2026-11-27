package plays

import "core:testing"
import "libs:play"

@(test)
play_picker_opens_with_popup_focus :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_focus_scratch(t, &p)
	play.assert_picker_closed(t, &p)

	// The Builtin picker Plugin binds ctrl+p to the command picker.
	testing.expect(t, play.chord(&p, "ctrl+p"), "chord should run")
	play.assert_picker_focus(t, &p, .Commands)
	play.assert_picker_row(t, &p, 0, "user.hello")
	play.assert_picker_row(t, &p, 1, "buffer.save")
	play.assert_picker_selected(t, &p, "user.hello")
}

@(test)
play_picker_navigates_rows :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	// Stops at the first row.
	play.chord(&p, "up")
	play.assert_picker_selected(t, &p, "user.hello")
	play.chord(&p, "down")
	play.assert_picker_selected(t, &p, "buffer.save")
	play.chord(&p, "ctrl+n")
	play.assert_picker_selected(t, &p, "buffer.undo")
	play.chord(&p, "j")
	play.assert_picker_selected(t, &p, "buffer.backspace")
	play.chord(&p, "k")
	play.assert_picker_selected(t, &p, "buffer.undo")
	play.chord(&p, "ctrl+p")
	play.assert_picker_selected(t, &p, "buffer.save")
	// Navigating never leaks into the Buffer underneath, and the picker keeps focus.
	play.assert_picker_focus(t, &p, .Commands)
	play.assert_mode(t, &p, .Normal)
}

@(test)
play_picker_select_runs_command :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	testing.expect(t, play.picker_select_label(&p, "vim.enter-insert"), "row should be reachable by navigation")
	play.assert_picker_selected(t, &p, "vim.enter-insert")

	// Selecting closes the picker and runs the command: Vim enters Insert mode on the Scratch Buffer.
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_focus_scratch(t, &p)
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "hi")
	play.assert_buffer_text(t, &p, "hi")
}

@(test)
play_picker_select_focuses_buffer :: proc(t: ^testing.T) {
	path, wrote := play.write_fixture("picker_buffers.txt", "from file\n")
	testing.expect(t, wrote, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "file should open")
	play.assert_focus_file(t, &p, path)

	play.chord(&p, "ctrl+b")
	play.assert_picker_focus(t, &p, .Buffers)
	play.assert_picker_row_count(t, &p, 2)
	play.assert_picker_row(t, &p, 0, "*scratch*")
	play.assert_picker_row(t, &p, 1, "picker_buffers.txt")

	// Selecting the Scratch Buffer row focuses it.
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_focus_scratch(t, &p)

	// Navigate to the File Buffer row and select it.
	play.chord(&p, "ctrl+b")
	play.chord(&p, "down")
	play.assert_picker_selected(t, &p, "picker_buffers.txt")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_focus_file(t, &p, path)
	play.assert_buffer_text(t, &p, "from file\n")
}

@(test)
play_picker_escape_closes_without_selecting :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	play.picker_select_label(&p, "vim.enter-insert")
	play.chord(&p, "escape")
	play.assert_picker_closed(t, &p)
	play.assert_focus_scratch(t, &p)
	play.assert_mode(t, &p, .Normal)

	// Reopening starts from the first row again.
	play.chord(&p, "ctrl+p")
	play.assert_picker_selected(t, &p, "user.hello")
}

@(test)
play_picker_inactive_without_user_library :: proc(t: ^testing.T) {
	// No Plugin bindings, so ctrl+p does nothing.
	p, err := play.open_with_user_library("")
	testing.expect_value(t, err, nil)
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	play.assert_picker_closed(t, &p)
}
