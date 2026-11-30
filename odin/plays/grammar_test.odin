package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:editor"
import "libs:play"
import "libs:settings"
import "libs:syntax"
import "libs:treesitter"

// A grammar's own `highlights.scm` next to it wins over the built-in query, and its text
// predicates filter captures.
@(test)
play_upstream_query_with_predicates :: proc(t: ^testing.T) {
	installed := settings.grammars_dir(context.temp_allocator)
	source_lib := treesitter.grammar_library_path(installed, "tree-sitter-rust", context.temp_allocator)
	data, read_err := os.read_entire_file(source_lib, context.temp_allocator)
	if read_err != nil {
		testing.expectf(t, false, "the rust grammar should be installed at %s", source_lib)
		return
	}
	dir, dir_ok := play.fixture_dir("grammar-upstream")
	testing.expect(t, dir_ok, "fixture dir")
	defer delete(dir)
	defer play.remove_tree(dir)
	_ = os.write_entire_file(treesitter.grammar_library_path(dir, "tree-sitter-rust", context.temp_allocator), data)
	query := treesitter.grammar_query_path(dir, "tree-sitter-rust", context.temp_allocator)
	_ = os.make_directory_all(strings.trim_suffix(query, "/highlights.scm"))
	_ = os.write_entire_file(query, transmute([]u8)string(`
((identifier) @constant (#match? @constant "^[A-Z][A-Z_]+$"))
((identifier) @keyword (#eq? @keyword "special"))
((identifier) @function (#any-of? @function "alpha" "beta"))
((identifier) @string (#not-match? @string "^[A-Za-z_]"))
`))
	source := "fn f() { let FOO = special; let bar = alpha; beta; gamma; }\n"
	path, fixture_ok := play.write_fixture("upstream.rs", source)
	testing.expect(t, fixture_ok, "fixture file")
	defer delete(path)

	p, ok := open_user_play(t, dir)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open")
	play.assert_highlight_active(t, &p)
	testing.expect(t, syntax.uses_upstream_query(&p.app.editor.syntax, "rust"), "the installed highlights.scm is used")
	play.assert_token_at(t, &p, strings.index(source, "FOO"), "syntax.constant")
	play.assert_token_at(t, &p, strings.index(source, "special"), "syntax.keyword")
	play.assert_token_at(t, &p, strings.index(source, "alpha"), "syntax.function")
	play.assert_token_at(t, &p, strings.index(source, "beta"), "syntax.function")
	_, gamma := editor.focused_token_at(&p.app.editor, strings.index(source, "gamma"))
	testing.expect(t, !gamma, "gamma matches no predicate")
	_, bar := editor.focused_token_at(&p.app.editor, strings.index(source, "bar"))
	testing.expect(t, !bar, "bar is not all-caps")
}

// syntax.install-grammar clones and compiles a grammar (network; set VOLT_PLAY_NETWORK=1).
@(test)
play_install_grammar_from_network :: proc(t: ^testing.T) {
	if value, found := os.lookup_env("VOLT_PLAY_NETWORK", context.temp_allocator); !found || value != "1" {
		return
	}
	dir, dir_ok := play.fixture_dir("grammar-install")
	testing.expect(t, dir_ok, "fixture dir")
	defer delete(dir)
	defer play.remove_tree(dir)
	path, fixture_ok := play.write_fixture("install.json", "{\"a\": [1, true, \"s\"]}\n")
	testing.expect(t, fixture_ok, "fixture file")
	defer delete(path)

	p, ok := open_user_play(t, dir)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open")
	testing.expect(t, !editor.focused_highlight_active(&p.app.editor), "no grammar yet")
	testing.expect(t, play.run_command(&p, "syntax.install-grammar"), "install starts")
	start := time.now()
	for time.since(start) < 180 * time.Second && !editor.focused_highlight_active(&p.app.editor) {
		play.frames(&p, 1)
		time.sleep(100 * time.Millisecond)
	}
	testing.expectf(t, editor.focused_highlight_active(&p.app.editor), "installed and highlighting; log: %v", editor.messages(&p.app.editor))
	play.assert_token_at(t, &p, strings.index("{\"a\": [1, true, \"s\"]}\n", "true"), "syntax.constant.builtin")
}

// syntax.grammars lists every registered language and marks the installed grammars.
@(test)
play_grammar_picker_lists_languages :: proc(t: ^testing.T) {
	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.run_command(&p, "syntax.grammars"), "syntax.grammars opens")
	testing.expect(t, editor.picker_open(&p.app.editor) && p.app.editor.picker.source == .Grammars, "grammar picker is open")
	rust_label := ""
	for row in editor.picker_rows(&p.app.editor) {
		if row.path == "rust" {
			rust_label = row.label
		}
	}
	testing.expectf(t, strings.contains(rust_label, "installed"), "rust is listed as installed: %q", rust_label)
}
