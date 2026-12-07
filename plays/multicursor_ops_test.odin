package plays

import "core:slice"
import "core:testing"
import "libs:editor"
import "libs:play"

@(private = "file")
seed_three_foos :: proc(p: ^play.Play) {
	play.keys(p, "i")
	play.type_text(p, "foo bar\nfoo baz\nfoo qux")
	play.chord(p, "escape")
	play.keys(p, "gg0")
	play.flush_keys(p)
	play.keys(p, "gN")
}

// Linked match starts (sorted) and span must follow the text, or the wash and carets drift.
@(private = "file")
expect_matches :: proc(t: ^testing.T, p: ^play.Play, want: []int, span: int, loc := #caller_location) {
	starts, _, ok := editor.multicursor_carets(&p.app.editor)
	testing.expect(t, ok, "Multicursor Mode should stay active", loc = loc)
	got := slice.clone(starts, context.temp_allocator)
	slice.sort(got)
	testing.expectf(t, slice.equal(got, want), "match starts %v, want %v", got, want, loc = loc)
	testing.expect_value(t, editor.multicursor_span(&p.app.editor), span, loc = loc)
}

@(test)
play_multicursor_mirrors_cw :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	seed_three_foos(&p)
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)

	play.keys(&p, "cw")
	play.type_text(&p, "aa")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "aa bar\naa baz\naa qux")
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)
	expect_matches(t, &p, {0, 7, 14}, 2)
}

@(test)
play_multicursor_tracks_retyped_word :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	seed_three_foos(&p)
	play.keys(&p, "cw")
	expect_matches(t, &p, {0, 5, 10}, 0)
	play.type_text(&p, "hello")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "hello bar\nhello baz\nhello qux")
	expect_matches(t, &p, {0, 10, 20}, 5)

	play.keys(&p, "b")
	play.keys(&p, "cw")
	play.type_text(&p, "world")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "world bar\nworld baz\nworld qux")
	expect_matches(t, &p, {0, 10, 20}, 5)
}

@(test)
play_multicursor_mirrors_caw :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	seed_three_foos(&p)
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)

	// `caw` eats the trailing space with the word; every linked match mirrors.
	play.keys(&p, "caw")
	play.type_text(&p, "aa")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "aabar\naabaz\naaqux")
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)
	expect_matches(t, &p, {0, 6, 12}, 2)
}

@(test)
play_multicursor_mirrors_dw :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	seed_three_foos(&p)
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)

	play.keys(&p, "dw")
	play.assert_buffer_text(t, &p, "bar\nbaz\nqux")
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)
	expect_matches(t, &p, {0, 4, 8}, 0)
}

@(test)
play_multicursor_mirrors_append :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	seed_three_foos(&p)
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)

	play.keys(&p, "e")
	play.keys(&p, "a")
	play.type_text(&p, "!")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "foo! bar\nfoo! baz\nfoo! qux")
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)
	expect_matches(t, &p, {0, 9, 18}, 4)
}
