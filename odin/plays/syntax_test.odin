package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:play"

RUST_SOURCE :: "fn main() {\n    let s = \"hi\"; // note\n}\n"

@(private)
open_user_play :: proc(t: ^testing.T, grammar_dir := "") -> (p: play.Play, ok: bool) {
	path := play.user_library_path()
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
	testing.expect(t, len(p.app.user.languages) >= 4, "User Library should export languages")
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
	// gruvbox-dark.toml (TOML overrides User Library): keyword=yellow, string.escape=green
	play.assert_theme_color(t, &p, "syntax.keyword", 0xfabd2fff)
	play.assert_theme_color(t, &p, "syntax.string.escape", 0xb8bb26ff)
	// Unlisted children fall back to their dotted parent (string = green-dark).
	play.assert_theme_color(t, &p, "syntax.string.missing-child", 0x98971aff)
}

@(test)
play_token_hover_shows_treesitter_match :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("hover_token.rs", RUST_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the file path")
	play.assert_language(t, &p, "rust")
	play.assert_highlight_active(t, &p)

	main_off := strings.index(RUST_SOURCE, "main")
	testing.expect(t, main_off >= 0, "fixture should contain main")
	play.assert_token_at(t, &p, main_off, "syntax.function")

	// Land on `main` (word after `fn`).
	play.keys(&p, "w")
	play.assert_cursor(t, &p, 0, 3)

	testing.expect(t, play.chord(&p, "K"), "K should toggle hover")
	testing.expect(
		t,
		play.wait_for_hover(&p, "Tree-sitter token: @function", 2 * time.Second),
		"Token hover should show the tree-sitter capture",
	)
	hover := editor.hover(&p.app.editor)
	testing.expect(
		t,
		strings.contains(hover, "Theme color: syntax.function"),
		"Token hover should show the theme token",
	)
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

ODIN_SOURCE :: "package main\n\nmain :: proc() {\n\tfmt.println(\"hi\") // note\n}\n"

MARKDOWN_SOURCE :: "# Title\n\nHello **bold** and `code`.\n\n```odin\nx := 1\n```\n"

@(test)
play_highlight_markdown_file :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("highlight.md", MARKDOWN_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the markdown fixture")
	play.assert_language(t, &p, "markdown")
	play.assert_highlight_active(t, &p)
	// Helix capture → syntax.markup.* (fallback or explicit mapping)
	play.assert_token_at(t, &p, strings.index(MARKDOWN_SOURCE, "Title"), "syntax.markup.heading.1")
}

@(test)
play_highlight_odin_file :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("highlight.odin", ODIN_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the odin fixture")
	play.assert_language(t, &p, "odin")
	play.assert_highlight_active(t, &p)
	play.assert_token_at(t, &p, strings.index(ODIN_SOURCE, "package"), "syntax.keyword")
	play.assert_token_at(t, &p, strings.index(ODIN_SOURCE, "proc"), "syntax.keyword")
	play.assert_token_at(t, &p, strings.index(ODIN_SOURCE, "\"hi\""), "syntax.string")
	play.assert_token_at(t, &p, strings.index(ODIN_SOURCE, "// note"), "syntax.comment")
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

// Nav must not re-hash / re-highlight / re-git every j/k. Old path: multi-second (git show +
// full FNV + full contents copy per key). Budget is generous for SDL frames but fails old path.
NAV_JK_BUDGET :: 2 * time.Second
NAV_JK_LINES :: 2000
NAV_JK_STEPS :: 200

@(test)
play_nav_jk_highlighted_budget :: proc(t: ^testing.T) {
	body := strings.builder_make()
	defer strings.builder_destroy(&body)
	for i in 0 ..< NAV_JK_LINES {
		fmt.sbprintf(&body, "fn f%d() {{ let x = %d; }}\n", i, i)
	}
	source := strings.to_string(body)
	path, fixture_ok := play.write_fixture("nav_budget.rs", source)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the large fixture")
	play.assert_language(t, &p, "rust")
	play.assert_highlight_active(t, &p)
	play.keys(&p, "gg")

	start := time.tick_now()
	for _ in 0 ..< NAV_JK_STEPS {
		testing.expect(t, play.keys(&p, "j"))
	}
	for _ in 0 ..< NAV_JK_STEPS {
		testing.expect(t, play.keys(&p, "k"))
	}
	elapsed := time.tick_since(start)
	testing.expectf(
		t,
		elapsed < NAV_JK_BUDGET,
		"200×j + 200×k on %d-line highlighted file took %v (budget %v); nav must skip rehighlight/re-git",
		NAV_JK_LINES,
		elapsed,
		NAV_JK_BUDGET,
	)
	play.assert_cursor(t, &p, 0, 0)
}
