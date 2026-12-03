package plays

import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:play"

@(private = "file")
wait_text :: proc(p: ^play.Play, want: string, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		app.frame(p.app)
		if play.buffer_text(p) == want {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

@(private = "file")
wait_picker :: proc(p: ^play.Play, source: editor.Picker_Source, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		app.frame(p.app)
		if s, open := editor.picker_source(&p.app.editor); open && s == source {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

// Rename (through `:rename`), formatting, code actions (direct edit and lazily resolved) and
// document symbols against the fixture server.
@(test)
play_lsp_rename_format_actions_symbols :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("lsp_actions.odin", "pri x\nab\ncd\nef")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "fixture should open")
	_, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started && play.wait_for_diagnostics(&p, 1, 8 * time.Second), "server should be ready")

	editor.run_ex(&p.app.editor, "rename renamed")
	testing.expect(t, wait_text(&p, "renamed x\nab\ncd\nef", 8 * time.Second), "rename edits the Buffer")

	play.run_command(&p, "lsp.format")
	testing.expect(t, wait_text(&p, "// fmt\nrenamed x\nab\ncd\nef", 8 * time.Second), "format applies text edits")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "renamed x\nab\ncd\nef")

	play.run_command(&p, "lsp.code-actions")
	testing.expect(t, wait_picker(&p, .Lsp_Code_Actions, 8 * time.Second), "code actions open a picker")
	play.chord(&p, "enter")
	testing.expect(t, wait_text(&p, "// fixed\nrenamed x\nab\ncd\nef", 8 * time.Second), "an action with an edit applies it")

	play.run_command(&p, "lsp.code-actions")
	testing.expect(t, wait_picker(&p, .Lsp_Code_Actions, 8 * time.Second), "code actions open again")
	play.chord(&p, "down")
	play.chord(&p, "enter")
	testing.expect(t, wait_text(&p, "// lazy\n// fixed\nrenamed x\nab\ncd\nef", 8 * time.Second), "a lazy action is resolved, then applied")

	play.run_command(&p, "lsp.document-symbols")
	testing.expect(t, wait_picker(&p, .Lsp_Symbols, 8 * time.Second), "symbols open a picker")
	play.chord(&p, "down")
	play.chord(&p, "enter")
	play.assert_cursor(t, &p, 2, 1)
}

// Visual `space l f` formats the selected lines; lsp.log shows server stderr and log messages;
// lsp.stop ends the server.
@(test)
play_lsp_range_format_log_stop :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("lsp_lifecycle.odin", "aa\nbb\ncc\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "fixture should open")
	_, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started && play.wait_for_diagnostics(&p, 1, 8 * time.Second), "server should be ready")

	play.keys(&p, "jVj")
	play.keys(&p, " lf")
	testing.expect(t, wait_text(&p, "aa\n// range 1-2\nbb\ncc\n", 8 * time.Second), "range format edits from the selection start")
	play.assert_mode(t, &p, .Normal)

	play.run_command(&p, "lsp.log")
	start := time.now()
	for time.since(start) < 8 * time.Second && !strings.contains(play.buffer_text(&p), "fixture stderr line") {
		play.run_command(&p, "lsp.log")
		time.sleep(20 * time.Millisecond)
	}
	play.assert_buffer_contains(t, &p, "fixture stderr line")
	play.assert_buffer_contains(t, &p, "fixture log message")

	testing.expect(t, play.open_file(&p, path), "refocus the file")
	play.run_command(&p, "lsp.stop")
	testing.expect_value(t, editor.lsp_server_count(&p.app.editor), 0)
}

// The `=` operator and Visual `=` / `gq` format through the Language Server: `==` sends a
// rangeFormatting request for the cursor line, `2==` and `=ap` for the lines they cover, and Visual
// `=` / `gq` for the selected lines. The fixture answers by inserting "// range first-last" above
// the first line, so the inserted text proves both that the edit is applied and which lines were
// asked for. Without a server the keys say so instead of doing nothing.
@(test)
play_format_operator_uses_language_server :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("lsp_format_op.txt", "aa\nbb\ncc\n\ndd\nee\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "fixture should open")

	// A plain-text file has no configured server, so none starts on open: `==` reports why
	// nothing happened and leaves the text alone.
	play.keys(&p, "==")
	play.assert_message_count(t, &p, editor.LSP_NO_SESSION, 1)
	play.assert_buffer_text(t, &p, "aa\nbb\ncc\n\ndd\nee\n")

	_, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started && play.wait_for_diagnostics(&p, 1, 8 * time.Second), "server should be ready")

	// `==` on line 1 formats just that line.
	play.keys(&p, "j==")
	testing.expect(t, wait_text(&p, "aa\n// range 1-1\nbb\ncc\n\ndd\nee\n", 8 * time.Second), "== formats the cursor line")
	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, "aa\nbb\ncc\n\ndd\nee\n")

	// `2==` from line 0 formats lines 0-1.
	play.keys(&p, "gg2==")
	testing.expect(t, wait_text(&p, "// range 0-1\naa\nbb\ncc\n\ndd\nee\n", 8 * time.Second), "{count}== formats count lines")
	play.keys(&p, "u")

	// `=ap` on the first paragraph formats it and the blank line after it (lines 0-3).
	play.keys(&p, "gg=ap")
	testing.expect(t, wait_text(&p, "// range 0-3\naa\nbb\ncc\n\ndd\nee\n", 8 * time.Second), "=ap formats the paragraph")
	play.keys(&p, "u")

	// Visual `=` formats the selected lines and returns to Normal mode.
	play.keys(&p, "ggjVj=")
	testing.expect(t, wait_text(&p, "aa\n// range 1-2\nbb\ncc\n\ndd\nee\n", 8 * time.Second), "Visual = formats the selection")
	play.assert_mode(t, &p, .Normal)
	play.keys(&p, "u")

	// Visual `gq` does the same.
	play.keys(&p, "ggvjgq")
	testing.expect(t, wait_text(&p, "// range 0-1\naa\nbb\ncc\n\ndd\nee\n", 8 * time.Second), "Visual gq formats the selection")
	play.assert_mode(t, &p, .Normal)
}

// Real OLS advertises documentFormattingProvider only: lsp.format and == (fallback) must both
// rewrite messy Odin. == used to send rangeFormatting and die with -32601.
@(test)
play_ols_format_rewrites_messy_odin :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("ols_fmt_probe.odin", "package main\nmain::proc(){x:=1+2\n}\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "fixture should open")

	_, started := editor.start_language_server(&p.app.editor, "ols", nil, path, "", "ols", "odin")
	testing.expect(t, started, "ols should start")
	if !started {
		return
	}
	start := time.now()
	for time.since(start) < 12 * time.Second {
		app.frame(p.app)
		if editor.lsp_ready(&p.app.editor) {
			break
		}
		time.sleep(20 * time.Millisecond)
	}
	testing.expect(t, editor.lsp_ready(&p.app.editor), "ols session should be ready")

	before := strings.clone(play.buffer_text(&p))
	defer delete(before)
	play.run_command(&p, "lsp.format")
	testing.expectf(
		t,
		wait_text_changed(&p, before, 12 * time.Second),
		"lsp.format should change buffer; still %q; messages=%v",
		play.buffer_text(&p),
		editor.messages(&p.app.editor),
	)

	play.keys(&p, "u")
	play.assert_buffer_text(t, &p, before)
	play.keys(&p, "==")
	testing.expectf(
		t,
		wait_text_changed(&p, before, 12 * time.Second),
		"== should fall back to document format; still %q; messages=%v",
		play.buffer_text(&p),
		editor.messages(&p.app.editor),
	)
}

@(private = "file")
wait_text_changed :: proc(p: ^play.Play, before: string, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		app.frame(p.app)
		if play.buffer_text(p) != before {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}
