package plays

import "core:os"
import "core:strings"
import "core:testing"
import "libs:app"
import "libs:editor"
import "libs:play"

@(test)
play_picker_opens_with_popup_focus :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_focus_scratch(t, &p)
	play.assert_picker_closed(t, &p)

	// The Builtin picker Plugin binds ctrl+p to the command picker.
	testing.expect(t, play.chord(&p, "ctrl+p"), "chord should run")
	play.assert_picker_focus(t, &p, .Commands)
	play.assert_picker_row(t, &p, 0, "user.hello")
	play.assert_picker_row(t, &p, 1, "buffer.save")
	play.assert_picker_selected(t, &p, "user.hello")
}

@(test)
play_picker_navigates_rows :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	// Nav is arrows / Ctrl+n/p only — j/k type into the filter. Edges wrap.
	rows := editor.picker_rows(&p.app.editor)
	testing.expect(t, len(rows) > 1, "command picker should have rows")
	last_label := ""
	for i := len(rows) - 1; i >= 0; i -= 1 {
		if !rows[i].divider {
			last_label = rows[i].label
			break
		}
	}
	testing.expect(t, len(last_label) > 0, "picker should end on a selectable row")

	play.chord(&p, "ctrl+p")
	play.assert_picker_selected(t, &p, last_label)
	play.chord(&p, "ctrl+n")
	play.assert_picker_selected(t, &p, "user.hello")
	play.chord(&p, "down")
	play.assert_picker_selected(t, &p, "buffer.save")
	play.chord(&p, "ctrl+n")
	play.assert_picker_selected(t, &p, "buffer.undo")
	play.chord(&p, "ctrl+p")
	play.assert_picker_selected(t, &p, "buffer.save")
	play.assert_picker_focus(t, &p, .Commands)
	play.assert_mode(t, &p, .Normal)
}

@(test)
play_picker_select_runs_command :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	testing.expect(t, play.picker_select_label(&p, "vim.enter-insert"), "row should be reachable by navigation")
	play.assert_picker_selected(t, &p, "vim.enter-insert")

	// Selecting closes the picker and runs the command: Vim enters Insert mode on the Scratch Buffer.
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_focus_scratch(t, &p)
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "hi")
	play.assert_buffer_text(t, &p, "hi")
}

// Click on a command-picker row accepts it (same as Enter) — palette-style, not select-then-confirm.
@(test)
play_picker_row_click_accepts :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, play.chord(&p, "ctrl+p"), "open commands picker")
	play.assert_picker_focus(t, &p, .Commands)
	testing.expect(t, play.picker_select_label(&p, "vim.enter-insert"), "row reachable")
	play.frames(&p, 1)

	idx := editor.picker_selected_index(&p.app.editor)
	x, y, hit := app.picker_row_point(p.app, idx)
	testing.expect(t, hit, "selected row on-screen")
	testing.expect(t, play.click_at(&p, x, y), "click row")
	play.assert_picker_closed(t, &p)
	play.assert_mode(t, &p, .Insert)
}

@(test)
play_picker_select_focuses_buffer :: proc(t: ^testing.T) {
	path, wrote := play.write_fixture("picker_buffers.txt", "from file\n")
	testing.expect(t, wrote, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "file should open")
	play.assert_focus_file(t, &p, path)

	play.chord(&p, "f4")
	play.assert_picker_focus(t, &p, .Buffers)
	play.assert_picker_row_count(t, &p, 2)
	play.assert_picker_row(t, &p, 0, "*scratch*")
	play.assert_picker_row(t, &p, 1, "picker_buffers.txt")

	// Selecting the Scratch Buffer row focuses it.
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_focus_scratch(t, &p)

	// Navigate to the File Buffer row and select it.
	play.chord(&p, "f4")
	play.chord(&p, "down")
	play.assert_picker_selected(t, &p, "picker_buffers.txt")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_focus_file(t, &p, path)
	play.assert_buffer_text(t, &p, "from file\n")
}

@(test)
play_picker_escape_closes_without_selecting :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	play.picker_select_label(&p, "vim.enter-insert")
	play.chord(&p, "escape")
	play.assert_picker_closed(t, &p)
	play.assert_focus_scratch(t, &p)
	play.assert_mode(t, &p, .Normal)

	// Reopening starts from the first row again.
	play.chord(&p, "ctrl+p")
	play.assert_picker_selected(t, &p, "user.hello")
}

@(test)
play_picker_inactive_without_user_library :: proc(t: ^testing.T) {
	// No Plugin bindings, so ctrl+p does nothing.
	p, err := play.open_with_user_library("")
	testing.expect_value(t, err, nil)
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	play.assert_picker_closed(t, &p)
}

@(test)
play_picker_typing_filters_rows :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	play.assert_picker_focus(t, &p, .Commands)
	play.assert_picker_query(t, &p, "")

	testing.expect(t, play.type_text(&p, "buffer.save"), "typing should filter")
	play.assert_picker_query(t, &p, "buffer.save")
	play.assert_picker_row_count(t, &p, 1)
	play.assert_picker_selected(t, &p, "buffer.save")

	play.chord(&p, "backspace")
	play.assert_picker_query(t, &p, "buffer.sav")
	testing.expect(t, len(editor.picker_rows(&p.app.editor)) >= 1, "partial query still matches")

	play.chord(&p, "escape")
	play.assert_picker_closed(t, &p)
}

@(test)
play_picker_filter_accepts_j_and_k :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	play.assert_picker_selected(t, &p, "user.hello")
	// Real key: KEY_DOWN then TEXT. Must not run vim/picker motion binds.
	testing.expect(t, play.chord(&p, "j"), "j chord should reach the filter")
	testing.expect(t, play.chord(&p, "k"), "k chord should reach the filter")
	play.assert_picker_query(t, &p, "jk")
	// Selection stays on the first filtered row — j/k must not move it.
	play.assert_picker_focus(t, &p, .Commands)

	play.chord(&p, "escape")
	play.assert_picker_closed(t, &p)
}

@(test)
play_picker_scroll_follows_selection :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.chord(&p, "ctrl+p")
	play.assert_picker_focus(t, &p, .Commands)
	play.assert_picker_scroll(t, &p, 0)

	for _ in 0 ..< 5 {
		play.chord(&p, "down")
	}
	// Draw overwrites page_size from panel height each frame; set after moves.
	editor.picker_set_page_size(&p.app.editor, 3)
	play.assert_picker_scroll(t, &p, 3)

	play.chord(&p, "escape")
	play.assert_picker_closed(t, &p)
}

// Clears the picker filter query through real Backspace presses.
@(private = "file")
clear_picker_query :: proc(p: ^play.Play, query: string) {
	for _ in 0 ..< len(query) {
		play.chord(p, "backspace")
	}
}

// Files picker (ctrl+.): a query that matches no file creates it under the project root and opens
// it focused; absolute and `..` paths are refused with a log message and the picker stays open.
@(test)
play_files_picker_creates_file_from_unmatched_query :: proc(t: ^testing.T) {
	root, fixture_path, fixture_ok := play.make_git_worktree("tracked.txt", "hello\n")
	defer delete(fixture_path)
	if !testing.expect(t, fixture_ok, "fixture git Worktree should be created") {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	p, ok := play.open()
	if !testing.expect(t, ok, "Play should open through the User Library") {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_project_workspace(&p, root), "should open Project Workspace")

	testing.expect(t, play.chord(&p, "ctrl+."), "ctrl+. should open the files picker")
	play.assert_picker_focus(t, &p, .Files)

	// `..` escapes the root: refused, logged, picker kept open with the query.
	play.type_text(&p, "../escape.md")
	play.chord(&p, "enter")
	play.assert_message_count(t, &p, "files: path must not contain `..`: ../escape.md", 1)
	play.assert_picker_focus(t, &p, .Files)
	play.assert_picker_query(t, &p, "../escape.md")
	clear_picker_query(&p, "../escape.md")

	// Absolute paths are refused the same way.
	play.type_text(&p, "/abs.md")
	play.chord(&p, "enter")
	play.assert_message_count(t, &p, "files: path must be relative to the project: /abs.md", 1)
	play.assert_picker_focus(t, &p, .Files)
	clear_picker_query(&p, "/abs.md")

	// A relative path matching no file creates its directories and an empty file, then opens it.
	play.type_text(&p, "notes/todo.md")
	play.assert_picker_row_count(t, &p, 0)
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	// Project Workspace roots are stored with `/` separators.
	slash_root, _ := strings.replace_all(root, "\\", "/", context.temp_allocator)
	created := strings.concatenate({slash_root, "/notes/todo.md"}, context.temp_allocator)
	testing.expect(t, os.is_dir(strings.concatenate({root, "/notes"}, context.temp_allocator)), "notes/ should exist")
	play.assert_file_text(t, created, "")
	play.assert_focus_file(t, &p, created)
	play.assert_message_count(t, &p, "files: created notes/todo.md", 1)
}

// Files picker: when the query matches a row, Enter opens that row and creates nothing.
@(test)
play_files_picker_enter_on_match_opens_row :: proc(t: ^testing.T) {
	root, fixture_path, fixture_ok := play.make_git_worktree("tracked.txt", "hello\n")
	defer delete(fixture_path)
	if !testing.expect(t, fixture_ok, "fixture git Worktree should be created") {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	p, ok := play.open()
	if !testing.expect(t, ok, "Play should open through the User Library") {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_project_workspace(&p, root), "should open Project Workspace")

	testing.expect(t, play.chord(&p, "ctrl+."), "ctrl+. should open the files picker")
	play.type_text(&p, "track")
	play.assert_picker_row(t, &p, 0, "tracked.txt")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	tracked, _ := strings.replace_all(fixture_path, "\\", "/", context.temp_allocator)
	play.assert_focus_file(t, &p, tracked)
	testing.expect(t, !os.exists(strings.concatenate({root, "/track"}, context.temp_allocator)), "no file should be created")
}

@(test)
play_files_picker_preview_shows_file_body :: proc(t: ^testing.T) {
	root, fixture_path, fixture_ok := play.make_git_worktree("preview.rs", "fn main() {\n\tprintln!(\"hi\");\n}\n")
	defer delete(fixture_path)
	if !testing.expect(t, fixture_ok, "fixture git Worktree should be created") {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	p, ok := play.open()
	if !testing.expect(t, ok, "Play should open through the User Library") {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_project_workspace(&p, root), "should open Project Workspace")

	testing.expect(t, play.chord(&p, "ctrl+."), "ctrl+. should open the files picker")
	play.assert_picker_focus(t, &p, .Files)
	testing.expect(t, editor.picker_shows_preview(&p.app.editor), "files picker should show preview")
	play.type_text(&p, "preview")
	play.assert_picker_row(t, &p, 0, "preview.rs")
	editor.refresh_picker_preview(&p.app.editor)
	preview := editor.picker_preview_text(&p.app.editor)
	testing.expect(t, strings.contains(preview, "preview.rs"), "preview should header with path")
	testing.expect(t, strings.contains(preview, "fn main()"), "preview should include file body")
	testing.expect(t, strings.contains(preview, "println!"), "preview should keep later lines")
}

// Rust Auto truncate: fit full → fish-shrink dirs → keep filename tail.
@(test)
play_truncate_picker_label_matches_rust_auto :: proc(t: ^testing.T) {
	path := "src/dir1/dir2/test.rs"
	testing.expect_value(t, app.truncate_picker_label(path, 40, context.temp_allocator), path)
	testing.expect_value(t, app.truncate_picker_label(path, 14, context.temp_allocator), "s/d/d/test.rs")
	testing.expect_value(t, app.truncate_picker_label(path, 11, context.temp_allocator), ".../test.rs")
}
