package plays

import "core:testing"
import "libs:editor"
import "libs:play"

// The `:` command line: ranges, substitute, write/close, line jumps and command-name fallback.

@(test)
play_ex_command_line :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("ex.txt", "foo bar foo\nfoo\nbaz\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "Play should open the file")

	// Typed through the real prompt: `:s/foo/X/` replaces the first match on the line.
	play.keys(&p, ":")
	play.type_text(&p, "s/foo/X/")
	play.chord(&p, "enter")
	play.assert_buffer_text(t, &p, "X bar foo\nfoo\nbaz\n")

	// `%s` with `g`, groups and `&`.
	editor.run_ex(&p.app.editor, "%s/(fo)o/<\\1&>/g")
	play.assert_buffer_text(t, &p, "X bar <fofoo>\n<fofoo>\nbaz\n")

	// `:3` jumps; `:w` writes; Escape cancels a half-typed line.
	editor.run_ex(&p.app.editor, "3")
	play.assert_cursor(t, &p, 2, 0)
	editor.run_ex(&p.app.editor, "w")
	play.assert_file_text(t, path, "X bar <fofoo>\n<fofoo>\nbaz\n")
	play.keys(&p, ":")
	play.type_text(&p, "q")
	play.chord(&p, "escape")
	play.assert_focus_file(t, &p, path)

	// Visual `:` prefills `'<,'>` for the selected lines.
	play.keys(&p, "gg")
	play.flush_keys(&p)
	play.keys(&p, "Vj:")
	play.type_text(&p, "s/^/# /")
	play.chord(&p, "enter")
	play.assert_buffer_text(t, &p, "# X bar <fofoo>\n# <fofoo>\nbaz\n")

	// Unknown names fall back to editor commands by unique prefix.
	editor.run_ex(&p.app.editor, "nosuchthing")
	play.assert_message_count(t, &p, "not an editor command: nosuchthing", 1)

	// `:q` on a modified Buffer warns; `:q!` discards.
	editor.run_ex(&p.app.editor, "q")
	play.assert_focus_file(t, &p, path)
	editor.run_ex(&p.app.editor, "q!")
	play.assert_focus_kind(t, &p, .Scratch)
	play.assert_file_text(t, path, "X bar <fofoo>\n<fofoo>\nbaz\n")
}

// Vim-style aliases: `:b name` jumps straight to the one matching buffer, `:ls` opens the buffer
// picker, `:vs` splits, `:commands` opens the command picker filtered by its argument.
@(test)
play_ex_aliases :: proc(t: ^testing.T) {
	alpha, alpha_ok := play.write_fixture("alias_alpha.txt", "alpha\n")
	beta, beta_ok := play.write_fixture("alias_beta.txt", "beta\n")
	testing.expect(t, alpha_ok && beta_ok, "fixtures should be written")
	defer delete(alpha)
	defer delete(beta)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, alpha), "open alpha")
	testing.expect(t, play.open_file(&p, beta), "open beta")
	play.assert_focus_file(t, &p, beta)

	editor.run_ex(&p.app.editor, "b alias_alpha")
	play.frames(&p, 1)
	play.assert_focus_file(t, &p, alpha)
	testing.expect(t, !editor.picker_open(&p.app.editor), "a single match switches without a picker")

	editor.run_ex(&p.app.editor, "ls")
	testing.expect(t, editor.picker_open(&p.app.editor) && p.app.editor.picker.source == .Buffers, ":ls opens the buffer picker")
	play.chord(&p, "escape")

	editor.run_ex(&p.app.editor, "commands split")
	testing.expect(t, editor.picker_open(&p.app.editor) && p.app.editor.picker.source == .Commands, ":commands opens the command picker")
	testing.expect_value(t, editor.picker_query(&p.app.editor), "split")
	play.chord(&p, "escape")

	panes := len(editor.active_workspace(&p.app.editor).panes)
	editor.run_ex(&p.app.editor, "vs")
	testing.expect_value(t, len(editor.active_workspace(&p.app.editor).panes), panes + 1)
}
