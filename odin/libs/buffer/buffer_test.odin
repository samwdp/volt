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
