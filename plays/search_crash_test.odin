package plays

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:editor"
import "libs:play"

// Regression: typing into workspace.search must not crash (leader s g → type).
@(test)
play_workspace_search_typing_does_not_crash :: proc(t: ^testing.T) {
	stamp := time.to_unix_nanoseconds(time.now())
	root, made := play.fixture_dir(fmt.tprintf("search-crash-%d", stamp))
	testing.expect(t, made, "fixture dir")
	if !made {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	notes := strings.concatenate({root, "/notes.txt"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(notes, "alpha line\nneedle here\nthird\n") == nil, "write notes")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "open project workspace")
	testing.expect(t, play.run_command(&p, "workspace.search"), "open search picker")
	play.assert_picker_focus(t, &p, .Search)
	play.assert_picker_row(t, &p, 0, "(type to search the project)")

	// Real keyboards send KEY_DOWN then TEXT. Printable KEY_DOWN must not run vim under Popup.
	testing.expect(t, play.keys(&p, "needle"), "type query via chords")
	play.assert_mode(t, &p, .Normal)
	testing.expect_value(t, p.app.editor.picker.source, editor.Picker_Source.Search)

	testing.expect(
		t,
		play.wait_for_picker_label(&p, 0, "notes.txt:2:1: needle here", 8 * time.Second),
		"search should answer",
	)
	testing.expect(t, play.frames(&p, 5), "frames after results")
	testing.expect(t, editor.picker_open(&p.app.editor), "picker still open")
}

// `a` is vim append — must stay a filter character in workspace.search (not enter Insert).
@(test)
play_workspace_search_printable_keys_do_not_run_vim :: proc(t: ^testing.T) {
	root, made := play.fixture_dir("search-vim-guard")
	testing.expect(t, made, "fixture dir")
	if !made {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)
	notes := strings.concatenate({root, "/notes.txt"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(notes, "alpha\n") == nil, "write notes")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "open project")
	testing.expect(t, play.run_command(&p, "workspace.search"), "open search")
	play.assert_picker_focus(t, &p, .Search)

	testing.expect(t, play.chord(&p, "a"), "type a")
	play.assert_mode(t, &p, .Normal)
	testing.expect_value(t, editor.picker_query(&p.app.editor), "a")
	testing.expect_value(t, p.app.editor.picker.source, editor.Picker_Source.Search)

	testing.expect(t, play.chord(&p, "i"), "type i")
	play.assert_mode(t, &p, .Normal)
	testing.expect_value(t, editor.picker_query(&p.app.editor), "ai")
}

// Broad single-letter query against a real tree must stay capped (Rust 48-line limit) and not hang.
@(test)
play_workspace_search_caps_broad_query :: proc(t: ^testing.T) {
	root := "P:/volt/odinrewrite/odin"
	testing.expect(t, os.is_dir(root), "odin tree present")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "open odin tree")
	testing.expect(t, play.chord(&p, "space"), "leader")
	testing.expect(t, play.chord(&p, "s"), "s")
	testing.expect(t, play.chord(&p, "g"), "g")
	play.assert_picker_focus(t, &p, .Search)

	testing.expect(t, play.chord(&p, "a"), "broad query")
	play.assert_mode(t, &p, .Normal)

	start := time.now()
	hit := false
	for time.since(start) < 8 * time.Second {
		testing.expect(t, play.frames(&p, 1), "pump")
		rows := editor.picker_rows(&p.app.editor)
		if len(rows) > 0 && rows[0].line >= 0 {
			hit = true
			testing.expect(
				t,
				len(rows) <= editor.SEARCH_MAX_ROWS,
				"row count capped at SEARCH_MAX_ROWS",
			)
			break
		}
		if !editor.picker_open(&p.app.editor) {
			testing.expect(t, false, "picker closed while searching")
			return
		}
	}
	testing.expect(t, hit, "capped search should return matches quickly")
	testing.expect(t, time.since(start) < 5 * time.Second, "broad query must not hang")
}
