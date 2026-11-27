package plays

import "core:strings"
import "core:testing"
import "libs:app"
import "libs:play"

RUST_SOURCE :: "fn main() {\n    let s = \"hi\"; // note\n}\n"

@(private)
open_user_play :: proc(t: ^testing.T, grammar_dir := "") -> (p: play.Play, ok: bool) {
	path := play.user_library_path("user.dll")
	defer delete(path)
	err: app.Open_Error
	p, err = play.open_with_user_library(path, grammar_dir)
	testing.expect_value(t, err, nil)
	return p, err == nil
}

@(test)
play_highlight_rust_file :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("highlight.rs", RUST_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	// treesitter/lang and themes come from the User Library path.
	testing.expect_value(t, len(p.app.user.languages), 1)
	testing.expect_value(t, len(p.app.user.themes), 1)
	testing.expect(t, play.syntax_runtime_loaded(&p), "tree-sitter runtime should load next to the executable")

	testing.expect(t, play.open_file(&p, path), "Play should open the file path")
	play.assert_language(t, &p, "rust")
	play.assert_highlight_active(t, &p)

	play.assert_token_at(t, &p, strings.index(RUST_SOURCE, "fn"), "syntax.keyword")
	play.assert_token_at(t, &p, strings.index(RUST_SOURCE, "main"), "syntax.function")
	play.assert_token_at(t, &p, strings.index(RUST_SOURCE, "let"), "syntax.keyword")
	play.assert_token_at(t, &p, strings.index(RUST_SOURCE, "\"hi\""), "syntax.string")
	play.assert_token_at(t, &p, strings.index(RUST_SOURCE, "// note"), "syntax.comment")

	play.assert_theme_resolves(t, &p)
	play.assert_theme_color(t, &p, "syntax.keyword", 0xcba6f7ff)
	// Unlisted children fall back to their dotted parent.
	play.assert_theme_color(t, &p, "syntax.string.escape", 0xa6e3a1ff)
}

@(test)
play_highlight_follows_edits :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("edit.rs", "fn a() {}\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the file path")
	play.assert_token_at(t, &p, 3, "syntax.function")

	play.keys(&p, "gg0i")
	play.type_text(&p, "pub ")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "pub fn a() {}\n")
	play.assert_highlight_active(t, &p)
	play.assert_token_at(t, &p, 0, "syntax.keyword")
	play.assert_token_at(t, &p, 7, "syntax.function")
}

@(test)
play_language_without_grammar_is_inactive :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("nogrammar.rs", RUST_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	empty_dir, dir_ok := play.fixture_dir("no-grammars")
	testing.expect(t, dir_ok, "empty grammar directory should be created")
	defer delete(empty_dir)

	p, ok := open_user_play(t, empty_dir)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the file path")
	// The language still associates by extension; only highlighting is unavailable.
	play.assert_language(t, &p, "rust")
	play.assert_highlight_inactive(t, &p)
	play.assert_buffer_text(t, &p, RUST_SOURCE)
}

@(test)
play_plain_file_has_no_language :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("plain.txt", "fn main() {}\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the file path")
	play.assert_language(t, &p, "")
	play.assert_highlight_inactive(t, &p)
}

@(test)
play_no_user_library_has_no_languages :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("bare.rs", RUST_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	// Empty path skips User Library load (unlike play.open, which always loads user.dll).
	p, err := play.open_with_user_library("")
	testing.expect_value(t, err, nil)
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the file path")
	play.assert_language(t, &p, "")
	play.assert_highlight_inactive(t, &p)
}
