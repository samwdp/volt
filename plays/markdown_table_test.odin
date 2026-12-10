package plays

import "core:testing"
import "libs:play"

@(test)
play_markdown_table_formats_while_typing_and_navigates :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("table.md", "| a | b |\n|---|---|\n| c | d |\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open markdown")
	play.assert_language(t, &p, "markdown")
	play.assert_markdown_pretty(t, &p, true)

	// Typing in a cell re-aligns the whole table; a space inside a cell survives.
	play.keys(&p, "jj$h")
	play.keys(&p, "i")
	play.type_text(&p, " ")
	play.type_text(&p, "long")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "| a   | b      |\n| --- | ------ |\n| c   | d long |\n")

	// Normal-mode Tab wraps from the last body cell to the header's first cell.
	play.chord(&p, "tab")
	play.assert_cursor(t, &p, 0, 2)

	// Insert-mode Enter on the header adds an empty row below the delimiter.
	play.keys(&p, "i")
	play.chord(&p, "enter")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "| a   | b      |\n| --- | ------ |\n|     |        |\n| c   | d long |\n")
}
