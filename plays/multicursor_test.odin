package plays

import "core:strings"
import "core:testing"
import "libs:app"
import "libs:editor"
import "libs:play"

// Types `text` in Insert mode, returns to Normal mode and moves to the top of the Buffer.
@(private = "file")
seed :: proc(p: ^play.Play, text: string) {
	play.keys(p, "i")
	play.type_text(p, text)
	play.chord(p, "escape")
	play.keys(p, "gg")
}

@(test)
play_multicursor_package_loads :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_package_active(t, &p, "multicursor")
	play.assert_command_registered(t, &p, "multicursor.add-next-match")
	play.assert_command_registered(t, &p, "multicursor.add-previous-match")
	play.assert_command_registered(t, &p, "multicursor.select-all-matches")
	play.assert_command_registered(t, &p, "multicursor.clear")
}

@(test)
play_multicursor_gn_seeds_then_adds_next_exact_match :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	seed(&p, "Volt is a new editor. Volt does things like Emacs + vim")
	play.assert_multicursor_inactive(t, &p)

	// The first `g n` seeds Multicursor Mode with the word under the cursor.
	play.keys(&p, "gn")
	play.assert_multicursor(t, &p, 1)
	play.assert_multicursor_needle(t, &p, "Volt")
	play.assert_mode(t, &p, .Normal)
	left, _ := app.statusline_text(p.app, context.temp_allocator)
	testing.expectf(t, strings.has_prefix(left, "MULTICURSOR"), "mode chip: %q", left)

	// The second adds the next exact match; the new cursor is the primary one.
	play.keys(&p, "gn")
	play.assert_multicursor(t, &p, 2)
	play.assert_cursor(t, &p, 0, 22)
}

@(test)
play_multicursor_seeds_from_end_of_word :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	seed(&p, "alpha beta alpha")
	play.keys(&p, "$")
	// Cursor sits past the last character; Multicursor Mode still seeds on that word.
	play.keys(&p, "gn")
	play.assert_multicursor(t, &p, 1)
	play.assert_multicursor_needle(t, &p, "alpha")
}

@(test)
play_multicursor_mode_chords_n_and_p_add_matches :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	seed(&p, "test\nalpha\ntest\nbeta\ntest")
	// Outside Multicursor Mode `n` and `p` are not claimed by the plugin.
	play.keys(&p, "np")
	play.assert_multicursor_inactive(t, &p)
	play.assert_cursor(t, &p, 0, 0)

	play.keys(&p, "jjgn")
	play.assert_multicursor(t, &p, 1)
	play.assert_cursor(t, &p, 2, 0)

	// While active, bare `n` adds the next match and `p` the previous one (wrapping around).
	play.keys(&p, "n")
	play.assert_multicursor(t, &p, 2)
	play.assert_cursor(t, &p, 4, 0)
	play.keys(&p, "p")
	play.assert_multicursor(t, &p, 3)
	play.assert_cursor(t, &p, 0, 0)
	// Every match already has a cursor: more chords add nothing.
	play.keys(&p, "n")
	play.assert_multicursor(t, &p, 3)
}

@(test)
play_multicursor_other_chords_fall_through_to_workspace :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	seed(&p, "test\nalpha\ntest")
	play.keys(&p, "gn")
	play.assert_multicursor(t, &p, 1)

	// `l` still moves the cursor; Multicursor Mode only claims its own chords.
	play.keys(&p, "l")
	play.assert_cursor(t, &p, 0, 1)
	play.assert_multicursor(t, &p, 1)
}

@(test)
play_multicursor_select_all_matches :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	seed(&p, "test\nalpha\ntest\nbeta\ntest\ntesting")
	// `g N` adds a cursor at every exact match: `testing` is a different word.
	play.keys(&p, "gN")
	play.assert_multicursor(t, &p, 3)
	play.assert_multicursor_needle(t, &p, "test")
}

@(test)
play_multicursor_escape_clears_in_normal_mode :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	seed(&p, "test\nalpha\ntest")
	play.keys(&p, "gn")
	play.keys(&p, "n")
	play.assert_multicursor(t, &p, 2)

	play.chord(&p, "escape")
	play.assert_multicursor_inactive(t, &p)
	// `n` is inert again.
	play.keys(&p, "n")
	play.assert_multicursor_inactive(t, &p)
}

@(test)
play_multicursor_visual_exit_clears_and_visual_chords_work :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	seed(&p, "test\nalpha\ntest")
	play.keys(&p, "v")
	play.assert_mode(t, &p, .Visual)
	play.keys(&p, "gn")
	play.assert_multicursor(t, &p, 1)
	play.keys(&p, "n")
	play.assert_multicursor(t, &p, 2)

	// Leaving Visual mode back to Normal clears Multicursor Mode.
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
	play.assert_multicursor_inactive(t, &p)
}

@(test)
play_multicursor_needs_a_word_under_cursor :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	seed(&p, "  ")
	play.keys(&p, "gn")
	play.assert_multicursor_inactive(t, &p)
}

// Edits at the primary cursor are mirrored at every linked match, as one undo step: change a
// word with `ciw`, append in Insert, delete with `x`; Escape in Normal leaves the mode.
@(test)
play_multicursor_mirrors_edits :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	play.keys(&p, "i")
	play.type_text(&p, "foo bar\nfoo baz\nxfoo foo")
	play.chord(&p, "escape")
	play.keys(&p, "gg")
	play.flush_keys(&p)
	play.keys(&p, "0")

	// Seed on `foo`, add every whole-word match (`xfoo` is not one).
	play.keys(&p, "gN")
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)

	play.keys(&p, "ciw")
	play.type_text(&p, "qux")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "qux bar\nqux baz\nxfoo qux")
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)

	// Append after the word on every cursor, then delete one character on every cursor.
	play.keys(&p, "a")
	play.type_text(&p, "!")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "qux! bar\nqux! baz\nxfoo qux!")
	play.keys(&p, "x")
	play.assert_buffer_text(t, &p, "qux bar\nqux baz\nxfoo qux")

	// One undo reverts the mirrored `x` everywhere.
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "qux! bar\nqux! baz\nxfoo qux!")

	play.chord(&p, "escape")
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 0)
}
