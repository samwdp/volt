package buffer

import "core:testing"

@(private = "file")
expect_contents :: proc(t: ^testing.T, b: ^Buffer, expected: string, loc := #caller_location) {
	actual := contents(b)
	defer delete(actual)
	testing.expectf(t, actual == expected, "expected %q, got %q", expected, actual, loc = loc)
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
char_steps_skip_utf8_continuations :: proc(t: ^testing.T) {
	b: Buffer
	init(&b)
	defer destroy(&b)

	type_text(&b, "aéb")
	testing.expect_value(t, next_char(&b, 1), 3)
	testing.expect_value(t, prev_char(&b, 3), 1)
	testing.expect_value(t, next_char(&b, 3), 4)
}
