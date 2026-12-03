package buffer

import "core:testing"

@(private = "file")
expect_contents :: proc(t: ^testing.T, b: ^Buffer, expected: string, loc := #caller_location) {
	actual := contents(b)
	defer delete(actual)
	testing.expectf(t, actual == expected, "expected %q, got %q", expected, actual, loc = loc)
}

@(test)
load_and_insert_strip_crlf_so_caret_m_never_lands_in_text :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	load(&b, "alpha\r\n\r\nbeta\r")
	expect_contents(t, &b, "alpha\n\nbeta\n")
	testing.expect(t, insert(&b, length(&b), "\r\ngamma"))
	// insert also normalizes: leading `\r\n` → `\n` before gamma
	expect_contents(t, &b, "alpha\n\nbeta\n\ngamma")
}

@(test)
load_strips_utf8_bom_so_wrap_caret_and_paint_share_grid :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	// `dotnet new console` writes EF BB BF before Console.WriteLine.
	load(&b, "\uFEFFConsole.WriteLine();\r\n")
	expect_contents(t, &b, "Console.WriteLine();\n")
}

@(test)
insert_in_middle_moves_gap :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	testing.expect(t, insert(&b, 0, "held"))
	testing.expect(t, insert(&b, 2, "llo wor"))
	expect_contents(t, &b, "hello world")
	testing.expect(t, insert(&b, 0, ">> "))
	expect_contents(t, &b, ">> hello world")
	testing.expect(t, !insert(&b, 99, "x"), "out of range insert is rejected")
}

@(test)
grows_past_initial_capacity :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	for _ in 0 ..< 100 {
		testing.expect(t, type_text(&b, "0123456789"))
	}
	testing.expect_value(t, length(&b), 1000)
}

@(test)
undo_reverts_insert_and_delete :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	type_text(&b, "hello")
	type_text(&b, " world")
	testing.expect(t, delete_range(&b, 0, 6))
	expect_contents(t, &b, "world")
	testing.expect_value(t, b.cursor, 5)

	testing.expect(t, undo(&b))
	expect_contents(t, &b, "hello world")
	testing.expect_value(t, b.cursor, 11)

	testing.expect(t, undo(&b))
	expect_contents(t, &b, "hello")
	testing.expect_value(t, b.cursor, 5)

	testing.expect(t, undo(&b))
	expect_contents(t, &b, "")
	testing.expect(t, !undo(&b), "nothing left to undo")
}

@(test)
load_replaces_text_and_drops_history :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	testing.expect(t, type_text(&b, "old"))
	load(&b, "fresh")
	expect_contents(t, &b, "fresh")
	testing.expect_value(t, b.cursor, 5)
	testing.expect(t, !undo(&b), "loaded text is the baseline")
	testing.expect(t, type_text(&b, "!"))
	expect_contents(t, &b, "fresh!")
}

@(test)
undo_reverts_a_group_as_one_step :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	type_text(&b, "a")
	begin_group(&b)
	type_text(&b, "b")
	type_text(&b, "cd")
	delete_range(&b, 2, 3)
	end_group(&b)
	type_text(&b, "e")
	expect_contents(t, &b, "abde")

	testing.expect(t, undo(&b))
	expect_contents(t, &b, "abd")
	testing.expect(t, undo(&b))
	expect_contents(t, &b, "a")
	testing.expect_value(t, b.cursor, 1)
	testing.expect(t, undo(&b))
	expect_contents(t, &b, "")
}

@(test)
line_queries :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	type_text(&b, "ab\n\ncde")
	testing.expect_value(t, line_count(&b), 3)
	testing.expect_value(t, line_start(&b, 6), 4)
	testing.expect_value(t, line_end(&b, 0), 2)
	testing.expect_value(t, line_end(&b, 5), 7)
	testing.expect_value(t, offset_of_line(&b, 1), 3)
	testing.expect_value(t, offset_of_line(&b, 2), 4)
	testing.expect_value(t, offset_of_line(&b, 3), -1)
	line, col := line_col(&b, 6)
	testing.expect_value(t, line, 2)
	testing.expect_value(t, col, 2)
}

@(test)
line_index_tracks_insert_delete_undo :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	testing.expect_value(t, line_count(&b), 1)
	testing.expect_value(t, b.edit_gen, 0)

	type_text(&b, "a\nb\nc")
	testing.expect_value(t, line_count(&b), 3)
	testing.expect(t, b.edit_gen > 0)
	testing.expect_value(t, offset_of_line(&b, 1), 2)
	testing.expect_value(t, offset_of_line(&b, 2), 4)

	testing.expect(t, insert(&b, 2, "X\n"))
	testing.expect_value(t, line_count(&b), 4)
	expect_contents(t, &b, "a\nX\nb\nc")
	testing.expect_value(t, offset_of_line(&b, 1), 2)
	testing.expect_value(t, offset_of_line(&b, 2), 4)
	testing.expect_value(t, offset_of_line(&b, 3), 6)

	// Delete "\nX\nb" → "a\nc"
	testing.expect(t, delete_range(&b, 1, 5))
	expect_contents(t, &b, "a\nc")
	testing.expect_value(t, line_count(&b), 2)
	testing.expect_value(t, offset_of_line(&b, 1), 2)

	testing.expect(t, undo(&b))
	expect_contents(t, &b, "a\nX\nb\nc")
	testing.expect_value(t, line_count(&b), 4)
}

@(test)
line_index_scales_to_many_lines :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	N :: 10_000
	for i in 0 ..< N {
		testing.expect(t, type_text(&b, "x\n"))
		_ = i
	}
	testing.expect_value(t, line_count(&b), N + 1)
	testing.expect_value(t, offset_of_line(&b, 0), 0)
	testing.expect_value(t, offset_of_line(&b, N - 1), 2 * (N - 1))
	testing.expect_value(t, offset_of_line(&b, N), 2 * N)
	line, col := line_col(&b, 2 * N)
	testing.expect_value(t, line, N)
	testing.expect_value(t, col, 0)
}

@(test)
char_steps_skip_utf8_continuations :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	type_text(&b, "aéb")
	testing.expect_value(t, next_char(&b, 1), 3)
	testing.expect_value(t, prev_char(&b, 3), 1)
	testing.expect_value(t, next_char(&b, 3), 4)
}

@(test)
redo_reapplies_undone_groups :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	testing.expect(t, !redo(&b), "nothing to redo yet")
	type_text(&b, "hello")
	begin_group(&b)
	type_text(&b, " big")
	type_text(&b, " world")
	end_group(&b)
	delete_range(&b, 0, 6)
	expect_contents(t, &b, "big world")

	undo(&b)
	undo(&b)
	expect_contents(t, &b, "hello")

	testing.expect(t, redo(&b))
	expect_contents(t, &b, "hello big world")
	testing.expect_value(t, b.cursor, 15)
	testing.expect(t, redo(&b))
	expect_contents(t, &b, "big world")
	testing.expect_value(t, b.cursor, 9)
	testing.expect(t, !redo(&b), "redo stack is empty")

	// Redone edits are undoable again.
	testing.expect(t, undo(&b))
	expect_contents(t, &b, "hello big world")
}

@(test)
new_edit_clears_redo :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	type_text(&b, "a")
	type_text(&b, "b")
	undo(&b)
	type_text(&b, "c")
	testing.expect(t, !redo(&b), "a new edit discards the redo stack")
	expect_contents(t, &b, "ac")
}