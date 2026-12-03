package plays

import "core:strings"
import "core:testing"
import "core:unicode/utf8"
import "libs:app"
import "libs:editor"
import nfs "libs:editor/nerd_font_symbols"
import "libs:play"
import "libs:shell"

// Oil / modeline / picker glyphs must resolve through the bundled icon font stack.
@(test)
play_icon_glyphs_covered :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, shell.icon_font_count(&p.app.shell) >= 1, "bundled icon fonts loaded")
	glyphs := [?]string {
		editor.SETI_FOLDER,
		editor.SETI_DEFAULT,
		editor.SETI_RUST,
		editor.SETI_JS,
		editor.COD_FILETYPE,
		editor.DEV_GIT_BRANCH,
		editor.COD_ARROW_UP,
		editor.COD_ARROW_DOWN,
		editor.COD_ERROR,
		editor.COD_WARNING,
		editor.COD_LOADING,
		editor.COD_TERMINAL,
		editor.FA_CHECK,
		editor.DEV_CIRCLECI,
		editor.MD_LSP,
		nfs.COD_DIFF_ADDED,
		nfs.SETI_JAVASCRIPT,
		nfs.CUSTOM_FOLDER,
		editor.oil_file_icon("main.odin"),
		editor.oil_file_icon("lib.rs"),
		editor.oil_file_icon("app.js"),
		editor.oil_directory_icon(".git"),
		editor.language_icon("rust"),
		editor.language_icon("odin"),
	}
	testing.expect_value(t, editor.oil_file_icon("app.js"), nfs.SETI_JAVASCRIPT)
	testing.expect_value(t, editor.FA_CHECK, nfs.FA_CHECK)
	for g in glyphs {
		r, _ := utf8.decode_rune_in_string(g)
		testing.expectf(
			t,
			shell.covers_glyph(&p.app.shell, r),
			"icon U+%X (%q) must be in NFM/assets",
			u32(r),
			g,
		)
	}
}

// File buffer modeline carries language + git branch glyphs (not plain ASCII only).
@(test)
play_statusline_icons :: proc(t: ^testing.T) {
	root, path, fixture_ok := play.make_git_worktree("main.odin", "package main\n")
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "open the Worktree")
	testing.expect(t, play.open_file(&p, path), "open the file")
	left, right := app.statusline_text(p.app, context.temp_allocator)
	testing.expectf(t, strings.has_prefix(left, "NORMAL main.odin"), "left: %q", left)
	testing.expectf(t, strings.contains(right, editor.DEV_GIT_BRANCH), "git icon: %q", right)
	testing.expectf(t, strings.contains(right, editor.COD_ARROW_UP), "git up: %q", right)
	testing.expectf(t, strings.contains(right, editor.language_icon("odin")), "lang icon: %q", right)
	testing.expectf(t, strings.has_suffix(right, "1:1"), "cursor last: %q", right)
}
