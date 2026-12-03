package plays

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:model"
import "libs:play"

@(test)
play_issues_package_create_and_board :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_package_active(t, &p, "issues")
	for name in ([?]string {
			"issues.open-board",
			"issues.create",
			"issues.scan",
			"issues.activate-line",
			"issues.capture-focused",
		}) {
		play.assert_command_real(t, &p, name)
	}

	play.run_command(&p, "issues.create")
	prompt, has := editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, has, "issues.create should open a title prompt")
	testing.expect(t, strings.contains(prompt, "Issue title"), "prompt label: %s", prompt)

	play.type_text(&p, "Ship MVP board")
	play.chord(&p, "enter")

	focused := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, focused != nil && focused.name == "*issues-board*", "board should open after create")
	play.assert_buffer_contains(t, &p, "ISS-")
	play.assert_buffer_contains(t, &p, "Ship MVP board")

	state := os.get_env("VOLT_STATE_DIR", context.temp_allocator)
	testing.expect(t, len(state) > 0, "Play should set VOLT_STATE_DIR")
	store, _ := filepath.join({state, "issues"}, context.temp_allocator)
	infos, err := os.read_all_directory_by_path(store, context.temp_allocator)
	testing.expect(t, err == nil, "issues store should exist under state dir")
	md := 0
	for info in infos {
		if strings.has_suffix(info.name, ".md") {
			md += 1
		}
	}
	testing.expect(t, md >= 1, "create should write at least one markdown Issue file")
}

@(test)
play_issues_scan_finds_todo :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("issues_scan", {"src/main.odin"})
	testing.expect(t, wrote, "fixture tree")
	defer delete(root)
	defer play.remove_fixture_tree(root)

	main_path := play.fixture_path(root, "src/main.odin")
	defer delete(main_path)
	testing.expect(t, os.write_entire_file(main_path, transmute([]u8)string("package main\n\n// TODO: wire board\n")) == nil, "write source")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "open project")
	play.run_command(&p, "issues.scan")
	play.run_command(&p, "issues.open-board")
	play.assert_buffer_contains(t, &p, "TODO")
}
