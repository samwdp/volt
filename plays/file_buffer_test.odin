package plays

import "core:fmt"
import "core:testing"
import "libs:editor"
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

		// Files open with the cursor at the top; append after the text.
		testing.expect(t, play.keys(&p, "A"), "Play should enter Insert at the line end")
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
	play.keys(&p, "A")
	play.type_text(&p, "!")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "keep!")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "keep")
	// Loaded text is the baseline, not an edit.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "keep")
}

// CRLF files edit as `\n` text and save back with their CRLF line endings; the Buffer tracks
// unsaved edits, and closing a modified Buffer needs a second close to discard them.
@(test)
play_file_crlf_round_trip_dirty_and_close_guard :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("crlf.txt", "one\r\ntwo\r\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the CRLF file")
	play.assert_buffer_text(t, &p, "one\ntwo\n")
	testing.expect(t, !editor.buffer_modified(editor.focused_buffer(&p.app.editor)), "fresh file is clean")

	// `$` lands on the last character, not on a hidden `\r`.
	play.chord(&p, "$")
	play.assert_cursor(t, &p, 0, 2)
	play.keys(&p, "A")
	play.type_text(&p, "!")
	play.chord(&p, "escape")
	testing.expect(t, editor.buffer_modified(editor.focused_buffer(&p.app.editor)), "edit marks it modified")

	// First close warns and keeps the Buffer; saving clears the flag and restores CRLF.
	play.run_command(&p, "buffer.close")
	play.assert_focus_file(t, &p, path)
	play.assert_message_count(t, &p, fmt.tprintf(editor.UNSAVED_CLOSE_FMT, "crlf.txt"), 1)
	play.chord(&p, "ctrl+s")
	play.assert_file_text(t, path, "one!\r\ntwo\r\n")
	testing.expect(t, !editor.buffer_modified(editor.focused_buffer(&p.app.editor)), "save marks it clean")

	// A second edit, then two closes: the second discards.
	play.keys(&p, "A")
	play.type_text(&p, "?")
	play.chord(&p, "escape")
	play.run_command(&p, "buffer.close")
	play.assert_focus_file(t, &p, path)
	play.run_command(&p, "buffer.close")
	play.assert_focus_kind(t, &p, .Scratch)
	play.assert_file_text(t, path, "one!\r\ntwo\r\n")
}
