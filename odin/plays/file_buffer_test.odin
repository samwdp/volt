package plays

import "core:testing"
import "libs:play"

@(test)
play_file_open :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("open.txt", "line one\nline two\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the file path")
	play.assert_focus_file(t, &p, path)
	play.assert_buffer_text(t, &p, "line one\nline two\n")
	play.assert_buffer_slice(t, &p, 5, 8, "one")
}

@(test)
play_file_open_missing :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("missing.txt", "")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	testing.expect(t, play.remove_fixture(path), "fixture should be removed")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	testing.expect(t, !play.open_file(&p, path), "missing file should not open")
	play.assert_focus_scratch(t, &p)
}

@(test)
play_file_edit_save_reopen :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("save.txt", "hello")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	{
		p, ok := play.open()
		testing.expect(t, ok, "Play should open the editor")
		defer play.close(&p)

		testing.expect(t, play.open_file(&p, path), "Play should open the file path")
		play.assert_buffer_text(t, &p, "hello")

		testing.expect(t, play.keys(&p, "i"), "Play should enter Insert")
		play.type_text(&p, " volt")
		play.chord(&p, "escape")
		play.assert_buffer_text(t, &p, "hello volt")
		// Unsaved edits are not on disk yet.
		play.assert_file_text(t, path, "hello")

		testing.expect(t, play.chord(&p, "ctrl+s"), "Play should send ctrl+s")
		play.assert_file_text(t, path, "hello volt")
	}

	// A fresh editor reopening the path shows the saved text.
	p, ok := play.open()
	testing.expect(t, ok, "Play should reopen the editor")
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should reopen the file path")
	play.assert_focus_file(t, &p, path)
	play.assert_buffer_text(t, &p, "hello volt")
	play.assert_buffer_slice(t, &p, 6, 10, "volt")
}

@(test)
play_file_load_not_undoable :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("undo.txt", "keep")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the file path")
	play.keys(&p, "i")
	play.type_text(&p, "!")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "keep!")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "keep")
	// Loaded text is the baseline, not an edit.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "keep")
}
