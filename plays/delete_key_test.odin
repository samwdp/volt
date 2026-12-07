package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"
import "clients:acp_client"
import "libs:editor"
import "libs:play"

// The Delete key in Insert and Replace mode removes the character under the cursor and joins
// the next line at a line end.
@(test)
play_delete_key_forward_deletes_in_insert_and_replace :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	play.keys(&p, "i")
	play.type_text(&p, "abc\ndef")
	play.chord(&p, "escape")
	play.keys(&p, "gg0i")
	play.chord(&p, "delete")
	play.assert_buffer_text(t, &p, "bc\ndef")
	play.assert_cursor(t, &p, 0, 0)
	play.assert_mode(t, &p, .Insert)

	// At the line end Delete joins the next line.
	play.chord(&p, "right")
	play.chord(&p, "right")
	play.chord(&p, "delete")
	play.assert_buffer_text(t, &p, "bcdef")
	play.assert_cursor(t, &p, 0, 2)

	// At the end of the Buffer there is nothing to delete.
	play.chord(&p, "right")
	play.chord(&p, "right")
	play.chord(&p, "right")
	play.chord(&p, "delete")
	play.assert_buffer_text(t, &p, "bcdef")
	play.chord(&p, "escape")

	// Replace mode: Delete removes the character under the cursor too.
	play.keys(&p, "0R")
	play.chord(&p, "delete")
	play.assert_buffer_text(t, &p, "cdef")
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
}

// With linked cursors, Delete removes the character under every cursor in one undo step.
@(test)
play_delete_key_mirrors_at_every_multicursor :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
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
	play.keys(&p, "gN")
	testing.expect_value(t, editor.multicursor_count(&p.app.editor), 3)

	play.keys(&p, "i")
	play.chord(&p, "delete")
	play.assert_buffer_text(t, &p, "oo bar\noo baz\nxfoo oo")
	play.chord(&p, "escape")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "foo bar\nfoo baz\nxfoo foo")
	play.chord(&p, "escape")
}

// In an ACP Buffer, Backspace and Delete edit only the typed prompt, never the transcript.
@(test)
play_delete_key_edits_only_the_acp_prompt :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	_, started := play.start_fixture_acp_agent(&p, "First")
	testing.expect(t, started, "ACP session should start")
	if !started {
		return
	}
	sub_closed := fmt.aprintf("## ACP Subagent: Investigator %s", acp_client.subagent_fold_glyph(false))
	defer delete(sub_closed)
	testing.expect(
		t,
		play.wait_for_acp_text(&p, sub_closed, 8 * time.Second),
		"fixture traffic should appear in the ACP Buffer",
	)
	transcript := strings.concatenate(
		{
			"Fixture root reply\n\n",
			sub_closed,
			fmt.tprintf(editor.ACP_INPUT_HEADER_FMT, "ready"),
		},
		context.temp_allocator,
	)

	play.keys(&p, "Gi")
	play.type_text(&p, "ab")
	play.chord(&p, "left")
	play.chord(&p, "left")
	// At the prompt start Backspace would eat the transcript's header line; it is refused.
	play.chord(&p, "backspace")
	play.assert_acp_buffer_text(t, &p, "First", strings.concatenate({transcript, "ab"}, context.temp_allocator))
	play.chord(&p, "delete")
	play.assert_acp_buffer_text(t, &p, "First", strings.concatenate({transcript, "b"}, context.temp_allocator))
	play.chord(&p, "escape")
}
