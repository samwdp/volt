package plays

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:play"

@(test)
play_lsp_start_is_real_editor_action :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_command_real(t, &p, "lsp.start")
	play.run_command(&p, "lsp.start")
	play.assert_message_count(t, &p, editor.LSP_START_NEEDS_FILE, 1)
}

@(test)
play_lsp_start_reports_missing_or_starts :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("autostart_probe.rs", "fn main() {}\n")
	testing.expect(t, fixture_ok, "rust fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the rust fixture")
	play.run_command(&p, "lsp.start")

	if editor.lsp_ready(&p.app.editor) {
		testing.expect(t, true, "rust-analyzer resolved and session started")
		return
	}
	expected := fmt.tprintf(editor.LSP_MISSING_FMT, "rust-analyzer", "rust-analyzer")
	play.assert_message_count(t, &p, expected, 1)
}

@(test)
play_lsp_open_file_auto_starts_when_program_on_path :: proc(t: ^testing.T) {
	shim_dir, shim_ok := install_rust_analyzer_fixture_shim()
	testing.expect(t, shim_ok, "fixture rust-analyzer shim should install")
	if !shim_ok {
		return
	}
	defer os.remove_all(shim_dir)
	defer delete(shim_dir)

	old_path, had_path := os.lookup_env("PATH", context.allocator)
	defer if had_path {
		_ = os.set_env("PATH", old_path)
		delete(old_path)
	} else {
		_ = os.unset_env("PATH")
	}
	suffix := ""
	if had_path {
		suffix = old_path
	}
	new_path := strings.concatenate({shim_dir, ";", suffix})
	defer delete(new_path)
	testing.expect(t, os.set_env("PATH", new_path) == nil, "PATH should prepend shim dir")

	path, fixture_ok := play.write_fixture("autostart_shim.rs", "pri")
	testing.expect(t, fixture_ok, "rust fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "open_file should open the rust fixture")
	testing.expect(
		t,
		play.wait_for_diagnostics(&p, 1, 8 * time.Second),
		"open_file auto-start should reach the fixture Language Server",
	)
	play.assert_diagnostic(t, &p, 0, 0, 3, "fixture diagnostic")
	testing.expect(t, editor.lsp_ready(&p.app.editor), "Language Server Session should be live")
}

@(private)
install_rust_analyzer_fixture_shim :: proc() -> (dir: string, ok: bool) {
	exe_dir, err := os.get_executable_directory(context.temp_allocator)
	if err != nil {
		return "", false
	}
	script, join_err := os.join_path({exe_dir, "..", "fixtures", "lsp_server.ps1"}, context.temp_allocator)
	if join_err != nil {
		return "", false
	}
	temp, temp_err := os.temp_directory(context.allocator)
	if temp_err != nil {
		return "", false
	}
	defer delete(temp)
	dir = strings.join({temp, "volt-lsp-shim"}, "/")
	if mk := os.make_directory(dir); mk != nil && mk != .Exist {
		delete(dir)
		return "", false
	}
	cmd_path := strings.join({dir, "rust-analyzer.cmd"}, "/")
	defer delete(cmd_path)
	body := fmt.tprintf(
		"@echo off\r\npowershell.exe -NoProfile -ExecutionPolicy Bypass -File \"%s\" %%*\r\n",
		script,
	)
	if os.write_entire_file(cmd_path, transmute([]byte)body) != nil {
		_ = os.remove_all(dir)
		delete(dir)
		return "", false
	}
	return dir, true
}

// Regression: a second file of the same language joins the running server (no restart, both
// documents get diagnostics), server-to-client requests are answered, and `K` shows the hover
// panel with the diagnostic under the cursor plus the server hover.
@(test)
play_lsp_one_server_serves_many_files_and_hover_shows :: proc(t: ^testing.T) {
	shim_dir, shim_ok := install_rust_analyzer_fixture_shim()
	testing.expect(t, shim_ok, "fixture rust-analyzer shim should install")
	if !shim_ok {
		return
	}
	defer os.remove_all(shim_dir)
	defer delete(shim_dir)

	old_path, had_path := os.lookup_env("PATH", context.allocator)
	defer if had_path {
		_ = os.set_env("PATH", old_path)
		delete(old_path)
	} else {
		_ = os.unset_env("PATH")
	}
	new_path := strings.concatenate({shim_dir, ";", old_path if had_path else ""})
	defer delete(new_path)
	testing.expect(t, os.set_env("PATH", new_path) == nil, "PATH should prepend shim dir")

	first, first_ok := play.write_fixture("multi_a.rs", "pri")
	second, second_ok := play.write_fixture("multi_b.rs", "fn x() {}\n")
	testing.expect(t, first_ok && second_ok, "rust fixtures should be written")
	defer delete(first)
	defer delete(second)
	defer play.remove_fixture(first)
	defer play.remove_fixture(second)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, first), "first file should open")
	testing.expect(t, play.wait_for_diagnostics(&p, 1, 8 * time.Second), "first file should get diagnostics")
	testing.expect(t, play.open_file(&p, second), "second file should open")
	testing.expect(t, play.wait_for_diagnostics(&p, 2, 8 * time.Second), "both files should have diagnostics")
	testing.expect_value(t, editor.lsp_server_count(&p.app.editor), 1)

	testing.expect(t, play.open_file(&p, first), "first file should refocus")
	play.run_command(&p, "hover.toggle")
	shown := false
	start := time.now()
	for time.since(start) < 8 * time.Second {
		if !app.frame(p.app) {
			break
		}
		if editor.hover_visible(&p.app.editor) && strings.contains(editor.hover(&p.app.editor), "fixture hover") {
			shown = true
			break
		}
		time.sleep(10 * time.Millisecond)
	}
	testing.expectf(t, shown, "hover panel should show the server hover, got %q", editor.hover(&p.app.editor))
	testing.expect(
		t,
		strings.contains(editor.hover(&p.app.editor), "fixture diagnostic"),
		"hover should include the diagnostic under the cursor",
	)
	play.run_command(&p, "hover.toggle")
	play.assert_hover_visible(t, &p, false)
}
