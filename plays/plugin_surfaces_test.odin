package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:play"

@(test)
play_remaining_must_plugins_load_from_user_library :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	for name in ([?]string {
			"snippets",
			"multicursor",
			"pane",
			"help",
			"compile",
			"rainbow_parens",
			"show_paren",
			"markdown_pretty",
			"undotree",
		}) {
		play.assert_package_active(t, &p, name)
	}
	for command in ([?]string {
			"pane.split-horizontal",
			"pane.split-vertical",
			"pane.close",
			"pane.switch-split",
			"pane.golden-ratio-toggle",
			"ui.ligatures-toggle",
			"ui.fps-toggle",
			"help",
			"workspace.compile",
			"workspace.recompile",
			"workspace.reload-user-library",
			"rainbow.parens.toggle",
			"show-paren.toggle",
			"markdown.pretty.toggle",
			"undo-tree.open",
		}) {
		play.assert_command_registered(t, &p, command)
	}
}

@(test)
play_pane_split_close_and_switch :: proc(t: ^testing.T) {
	path, wrote := play.write_fixture("pane_split.txt", "pane text\n")
	testing.expect(t, wrote, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_pane_layout(t, &p, 1, 0, .None)
	// Closing the only Pane does nothing.
	play.run_command(&p, "pane.close")
	play.assert_pane_layout(t, &p, 1, 0, .None)

	testing.expect(t, play.open_file(&p, path), "file should open")
	play.run_command(&p, "pane.split-vertical")
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)
	play.assert_pane_buffer(t, &p, 0, "pane_split.txt")
	play.assert_pane_buffer(t, &p, 1, "pane_split.txt")

	// Show another Buffer in the new Pane through the Buffer picker.
	play.chord(&p, "f4")
	testing.expect(t, play.picker_select_label(&p, "*scratch*"), "scratch row should be reachable")
	play.chord(&p, "enter")
	play.assert_pane_buffer(t, &p, 0, "pane_split.txt")
	play.assert_pane_buffer(t, &p, 1, "*scratch*")

	// pane.switch-split swaps the Panes' positions; focus stays on the same Buffer.
	play.run_command(&p, "pane.switch-split")
	play.assert_pane_buffer(t, &p, 0, "*scratch*")
	play.assert_pane_buffer(t, &p, 1, "pane_split.txt")
	play.assert_pane_layout(t, &p, 2, 0, .Vertical)
	play.assert_focus_scratch(t, &p)

	// Two Panes at most (as in Rust): another split changes nothing.
	play.run_command(&p, "pane.split-horizontal")
	play.assert_pane_layout(t, &p, 2, 0, .Vertical)
	play.run_command(&p, "pane.close")
	play.assert_pane_layout(t, &p, 1, 0, .None)
}

@(test)
play_help_opens_popup_via_command_and_f1 :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, play.run_command(&p, "help"), "help should run")
	play.assert_help_popup(t, &p)
	play.assert_buffer_contains(t, &p, "https://samwdp.github.io/volt-docs/")

	// Escape closes the Popup and focus returns to the Scratch Buffer.
	play.chord(&p, "escape")
	play.assert_popup_closed(t, &p)
	play.assert_focus_scratch(t, &p)

	// The Global F1 binding opens it from anywhere.
	play.chord(&p, "f1")
	play.assert_help_popup(t, &p)
	play.chord(&p, "escape")
	play.assert_popup_closed(t, &p)
}

@(test)
play_undo_tree_picker_lists_history_and_reverts :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	// No history yet: a single inert row.
	testing.expect(t, play.run_command(&p, "undo-tree.open"), "undo-tree.open should run")
	play.assert_picker_focus(t, &p, .Undo_Tree)
	play.assert_picker_row_count(t, &p, 1)
	play.assert_picker_row(t, &p, 0, "No undo history")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)

	play.keys(&p, "i")
	play.type_text(&p, "one")
	play.chord(&p, "escape")
	play.keys(&p, "A")
	play.type_text(&p, " two")
	play.chord(&p, "escape")
	play.assert_buffer_text(t, &p, "one two")

	play.run_command(&p, "undo-tree.open")
	play.assert_picker_focus(t, &p, .Undo_Tree)
	play.assert_picker_row_count(t, &p, 2)
	play.assert_picker_row(t, &p, 0, "undo:1 insert \"one\"")
	play.assert_picker_row(t, &p, 1, "undo:2 insert \" two\"")

	// Selecting the first entry reverts the Buffer to the state after it.
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_focus_scratch(t, &p)
	play.assert_buffer_text(t, &p, "one")
}

@(test)
play_rainbow_parens_toggle_and_depth :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.keys(&p, "i")
	play.type_text(&p, "(a[b{c}])")
	play.chord(&p, "escape")

	play.assert_rainbow_parens(t, &p, true)
	play.assert_rainbow_depth(t, &p, 0, 0)
	play.assert_rainbow_depth(t, &p, 2, 1)
	play.assert_rainbow_depth(t, &p, 4, 2)
	play.assert_rainbow_depth(t, &p, 6, 2)
	play.assert_rainbow_depth(t, &p, 8, 0)
	play.assert_no_rainbow_depth(t, &p, 1)

	testing.expect(t, play.run_command(&p, "rainbow.parens.toggle"), "toggle should run")
	play.assert_rainbow_parens(t, &p, false)
	play.assert_no_rainbow_depth(t, &p, 0)
	play.run_command(&p, "rainbow.parens.toggle")
	play.assert_rainbow_parens(t, &p, true)
	play.assert_rainbow_depth(t, &p, 8, 0)
}

// Regression: Odin rune literals like kc(']') must not feed brackets into the rainbow stack
// (syntax.character spans; used to be skipped only while character mapped to syntax.string).
@(test)
play_rainbow_parens_skips_odin_rune_literal_brackets :: proc(t: ^testing.T) {
	src := "package x\nks := [?]int{\nkc(']'),\nkc('['),\n}\n"
	path, fixture_ok := play.write_fixture("rainbow_rune_brackets.odin", src)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the odin fixture")
	play.assert_language(t, &p, "odin")
	play.assert_highlight_active(t, &p)
	play.assert_rainbow_parens(t, &p, true)

	open_brace := strings.index(src, "{")
	close_brace := strings.last_index(src, "}")
	testing.expect(t, open_brace >= 0 && close_brace > open_brace, "fixture braces")
	play.assert_rainbow_depth(t, &p, open_brace, 0)
	play.assert_rainbow_depth(t, &p, close_brace, 0)
	// Brackets inside '…' must not register as delimiter sites.
	inner_close := strings.index(src, "']'")
	inner_open := strings.index(src, "'['")
	testing.expect(t, inner_close >= 0 && inner_open >= 0, "fixture rune literals")
	play.assert_no_rainbow_depth(t, &p, inner_close + 1) // the ] byte
	play.assert_no_rainbow_depth(t, &p, inner_open + 1) // the [ byte
}

@(test)
play_show_paren_matches_delimiters_and_toggles :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.keys(&p, "i")
	play.type_text(&p, "f(a[1], {b}) (")
	play.chord(&p, "escape")
	play.keys(&p, "gg")
	// On `f`: no delimiter there.
	play.assert_paren_state(t, &p, .None)

	// `l` onto `(` pairs it with its closing `)`, skipping nested brackets.
	play.keys(&p, "l")
	play.assert_show_paren(t, &p, true)
	play.assert_paren_match(t, &p, 1, 11)

	// On the closing `)` the partner is the opener.
	play.keys(&p, "$")
	play.keys(&p, "h")
	play.keys(&p, "h")
	play.assert_paren_match(t, &p, 11, 1)

	// The trailing `(` has no partner.
	play.keys(&p, "$")
	play.assert_paren_state(t, &p, .Mismatch)

	testing.expect(t, play.run_command(&p, "show-paren.toggle"), "toggle should run")
	play.assert_show_paren(t, &p, false)
	play.assert_paren_state(t, &p, .None)
	play.run_command(&p, "show-paren.toggle")
	play.assert_show_paren(t, &p, true)
	play.assert_paren_state(t, &p, .Mismatch)
}

@(private = "file")
write_build_script :: proc(root, output: string) -> bool {
	script := play.fixture_path(root, "build.ps1", context.temp_allocator)
	text := strings.concatenate({"Write-Output '", output, "'"}, context.temp_allocator)
	return os.write_entire_file(script, text) == nil
}

@(test)
play_compile_runs_build_command_and_recompile_reruns :: proc(t: ^testing.T) {
	root, made := play.fixture_dir("compile_plugin")
	testing.expect(t, made, "fixture directory should be created")
	defer delete(root)
	defer play.remove_fixture_tree(root)
	testing.expect(t, write_build_script(root, "compiled-ok"), "build script should be written")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	// The Default Workspace has no root, so there is nothing to build.
	play.run_command(&p, "workspace.compile")
	play.assert_popup_closed(t, &p)
	play.assert_message_count(t, &p, "compile needs a Project Workspace", 1)

	testing.expect(t, play.open_project_workspace(&p, root), "project workspace should open")
	testing.expect(t, play.run_command(&p, "workspace.compile"), "workspace.compile should run")
	testing.expect(t, play.wait_for_stream(&p, "compiled-ok", 15 * time.Second), "build output should stream")
	play.assert_popup_focus(t, &p)

	// The build script changes; recompile reruns the stored command and shows the new output.
	play.chord(&p, "escape")
	play.assert_popup_closed(t, &p)
	testing.expect(t, write_build_script(root, "recompiled-ok"), "build script should be rewritten")
	testing.expect(t, play.run_command(&p, "workspace.recompile"), "workspace.recompile should run")
	testing.expect(t, play.wait_for_stream(&p, "recompiled-ok", 15 * time.Second), "rerun output should stream")
	play.assert_popup_focus(t, &p)
}

@(test)
play_compile_without_build_marker_reports_and_does_not_open_popup :: proc(t: ^testing.T) {
	root, made := play.fixture_dir("compile_no_marker")
	testing.expect(t, made, "fixture directory should be created")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.open_project_workspace(&p, root)
	play.run_command(&p, "workspace.compile")
	play.assert_popup_closed(t, &p)
	before := strings.clone(p.app.last_staged_user_library)
	defer delete(before)
	testing.expect(t, play.run_command(&p, "workspace.reload-user-library"), "reload command should run")
	testing.expect(t, p.app.last_staged_user_library != before, "reload should stage a fresh User Library copy")
}
