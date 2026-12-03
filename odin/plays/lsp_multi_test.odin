package plays

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:editor"
import "libs:play"

// HTML with a Tailwind config matches both the HTML server and Tailwind (Rust multi-session).
@(test)
play_lsp_html_matches_html_and_tailwind :: proc(t: ^testing.T) {
	root, root_ok := play.fixture_dir("lsp-multi-html")
	testing.expect(t, root_ok, "fixture dir")
	if !root_ok {
		return
	}
	defer os.remove_all(root)
	defer delete(root)

	_ = os.make_directory_all(root)
	config, _ := filepath.join({root, "tailwind.config.js"}, context.temp_allocator)
	html, _ := filepath.join({root, "index.html"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(config, transmute([]u8)string("module.exports = {}\n")) == nil)
	testing.expect(t, os.write_entire_file(html, transmute([]u8)string("<div class=\"p-4\"></div>\n")) == nil)

	specs := editor.language_servers_for_path(html, context.temp_allocator)
	ids := make([dynamic]string, context.temp_allocator)
	for spec in specs {
		append(&ids, spec.id)
	}
	testing.expect(t, len(specs) >= 2, "html+tailwind both match")
	testing.expect(t, slice_contains(ids[:], "vscode-html-language-server"), "html server matches")
	testing.expect(t, slice_contains(ids[:], "tailwindcss-language-server"), "tailwind matches with config")

	primary, ok := editor.language_server_for_path(html)
	testing.expect(t, ok && primary.id == "vscode-html-language-server", "primary stays the HTML server")
}

@(test)
play_lsp_ts_matches_typescript_and_tailwind :: proc(t: ^testing.T) {
	root, root_ok := play.fixture_dir("lsp-multi-ts")
	testing.expect(t, root_ok, "fixture dir")
	if !root_ok {
		return
	}
	defer os.remove_all(root)
	defer delete(root)

	_ = os.make_directory_all(root)
	config, _ := filepath.join({root, "tailwind.config.ts"}, context.temp_allocator)
	tsx, _ := filepath.join({root, "App.tsx"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(config, transmute([]u8)string("export default {}\n")) == nil)
	testing.expect(t, os.write_entire_file(tsx, transmute([]u8)string("export const App = () => <div className=\"p-2\" />\n")) == nil)

	specs := editor.language_servers_for_path(tsx, context.temp_allocator)
	ids := make([dynamic]string, context.temp_allocator)
	for spec in specs {
		append(&ids, spec.id)
	}
	testing.expect(t, slice_contains(ids[:], "typescript-language-server"), "typescript matches")
	testing.expect(t, slice_contains(ids[:], "tailwindcss-language-server"), "tailwind matches tsx with config")

	primary, ok := editor.language_server_for_path(tsx)
	testing.expect(t, ok && primary.id == "typescript-language-server", "primary stays typescript")
}

@(test)
play_lsp_html_without_tailwind_config_skips_tailwind :: proc(t: ^testing.T) {
	root, root_ok := play.fixture_dir("lsp-multi-html-plain")
	testing.expect(t, root_ok, "fixture dir")
	if !root_ok {
		return
	}
	defer os.remove_all(root)
	defer delete(root)

	_ = os.make_directory_all(root)
	html, _ := filepath.join({root, "index.html"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(html, transmute([]u8)string("<p></p>\n")) == nil)

	specs := editor.language_servers_for_path(html, context.temp_allocator)
	for spec in specs {
		testing.expect(t, spec.id != "tailwindcss-language-server", "no tailwind without config")
	}
	testing.expect(t, len(specs) >= 1, "html server still matches")
}

// Both shims start when an HTML file opens under a Tailwind project.
@(test)
play_lsp_open_html_starts_html_and_tailwind :: proc(t: ^testing.T) {
	shim_dir, shim_ok := install_dual_lsp_shims({"vscode-html-language-server", "tailwindcss-language-server"})
	testing.expect(t, shim_ok, "dual shims")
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
	suffix := old_path if had_path else ""
	new_path := strings.concatenate({shim_dir, ";", suffix}, context.temp_allocator)
	testing.expect(t, os.set_env("PATH", new_path) == nil)

	root, root_ok := play.fixture_dir("lsp-multi-attach")
	testing.expect(t, root_ok, "fixture dir")
	if !root_ok {
		return
	}
	defer os.remove_all(root)
	defer delete(root)
	_ = os.make_directory_all(root)
	config, _ := filepath.join({root, "tailwind.config.js"}, context.temp_allocator)
	html, _ := filepath.join({root, "index.html"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(config, transmute([]u8)string("module.exports = {}\n")) == nil)
	testing.expect(t, os.write_entire_file(html, transmute([]u8)string("<div class=\"p-4\"></div>\n")) == nil)

	p, ok := play.open()
	testing.expect(t, ok, "Play opens")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, html), "open html")
	play.run_command(&p, "lsp.start")
	start := time.now()
	for time.since(start) < 8 * time.Second {
		play.frames(&p, 1)
		if editor.lsp_server_count(&p.app.editor) >= 2 {
			break
		}
		time.sleep(20 * time.Millisecond)
	}
	testing.expectf(
		t,
		editor.lsp_server_count(&p.app.editor) >= 2,
		"expected html+tailwind sessions, got %d; messages=%v",
		editor.lsp_server_count(&p.app.editor),
		editor.messages(&p.app.editor),
	)
}

@(private)
slice_contains :: proc(items: []string, want: string) -> bool {
	for item in items {
		if item == want {
			return true
		}
	}
	return false
}

@(private)
install_dual_lsp_shims :: proc(names: []string) -> (dir: string, ok: bool) {
	exe_dir, err := os.get_executable_directory(context.temp_allocator)
	if err != nil {
		return "", false
	}
	script := ""
	for candidate in ([]string{
		filepath.join({exe_dir, "..", "fixtures", "lsp_server.ps1"}, context.temp_allocator) or_else "",
		filepath.join({exe_dir, "..", "..", "fixtures", "lsp_server.ps1"}, context.temp_allocator) or_else "",
		filepath.join({exe_dir, "fixtures", "lsp_server.ps1"}, context.temp_allocator) or_else "",
	}) {
		if len(candidate) > 0 && os.exists(candidate) {
			script = candidate
			break
		}
	}
	if len(script) == 0 {
		return "", false
	}
	temp, temp_err := os.temp_directory(context.allocator)
	if temp_err != nil {
		return "", false
	}
	defer delete(temp)
	dir = strings.join({temp, "volt-lsp-dual-shim"}, "/")
	if mk := os.make_directory(dir); mk != nil && mk != .Exist {
		delete(dir)
		return "", false
	}
	for name in names {
		cmd_path := strings.join({dir, strings.concatenate({name, ".cmd"}, context.temp_allocator)}, "/")
		body := fmt.tprintf(
			"@echo off\r\npowershell.exe -NoProfile -ExecutionPolicy Bypass -File \"%s\" %%*\r\n",
			script,
		)
		if os.write_entire_file(cmd_path, transmute([]u8)body) != nil {
			_ = os.remove_all(dir)
			delete(dir)
			return "", false
		}
		delete(cmd_path)
	}
	return dir, true
}
