package plays

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:editor"
import "libs:play"

// Install recipes become the right External Commands (no toolchain is probed, nothing runs).
@(test)
play_lsp_install_recipes_become_commands :: proc(t: ^testing.T) {
	package_dir := "C:/pkg/ts"

	ts, ts_found := editor.language_server_by_id("typescript-language-server")
	testing.expect(t, ts_found && ts.install.kind == .Npm, "typescript-language-server installs with npm")
	commands := editor.install_commands(ts.install, package_dir, "npm", context.temp_allocator)
	testing.expect_value(t, len(commands), 1)
	testing.expect_value(t, commands[0].program, "npm")
	testing.expect_value(t, strings.join(commands[0].args, " ", context.temp_allocator), "install --prefix C:/pkg/ts typescript-language-server typescript")

	// Three servers, one package: json, html and css share vscode-langservers-extracted.
	for id in ([]string{"vscode-json-language-server", "vscode-html-language-server", "vscode-css-language-server"}) {
		spec, found := editor.language_server_by_id(id)
		testing.expect(t, found && spec.install.kind == .Npm && len(spec.install.packages) == 1 && spec.install.packages[0] == "vscode-langservers-extracted", id)
	}

	cs, _ := editor.language_server_by_id("csharp-ls")
	commands = editor.install_commands(cs.install, package_dir, "dotnet", context.temp_allocator)
	testing.expect_value(t, len(commands), 1)
	testing.expect_value(t, strings.join(commands[0].args, " ", context.temp_allocator), "tool install csharp-ls --tool-path C:/pkg/ts")

	pre := editor.Install_Recipe{kind = .Dotnet_Tool, packages = {"roslyn-language-server"}, prerelease = true}
	commands = editor.install_commands(pre, package_dir, "dotnet", context.temp_allocator)
	testing.expect_value(t, strings.join(commands[0].args, " ", context.temp_allocator), "tool install roslyn-language-server --tool-path C:/pkg/ts --prerelease")

	gopls, _ := editor.language_server_by_id("gopls")
	commands = editor.install_commands(gopls.install, package_dir, "go", context.temp_allocator)
	testing.expect_value(t, len(commands), 1)
	testing.expect_value(t, strings.join(commands[0].args, " ", context.temp_allocator), "install golang.org/x/tools/gopls@latest")
	testing.expect_value(t, commands[0].env_key, "GOBIN")
	testing.expect_value(t, commands[0].env_value, package_dir)

	jedi, _ := editor.language_server_by_id("jedi-language-server")
	commands = editor.install_commands(jedi.install, package_dir, "python", context.temp_allocator)
	testing.expect_value(t, len(commands), 2)
	venv, _ := filepath.join({package_dir, ".venv"}, context.temp_allocator)
	testing.expect_value(t, commands[0].program, "python")
	testing.expect_value(t, strings.join(commands[0].args, " ", context.temp_allocator), fmt.tprintf("-m venv %s", venv))
	testing.expect_value(t, commands[1].program, editor.install_venv_python(package_dir, context.temp_allocator))
	testing.expect_value(t, strings.join(commands[1].args, " ", context.temp_allocator), "-m pip install jedi-language-server")

	tombi, _ := editor.language_server_by_id("tombi")
	commands = editor.install_commands(tombi.install, package_dir, "cargo", context.temp_allocator)
	testing.expect_value(t, len(commands), 1)
	testing.expect_value(t, strings.join(commands[0].args, " ", context.temp_allocator), "install --root C:/pkg/ts tombi")

	// Catalog parity with Rust user/lsp.rs (40 servers).
	for id in ([]string{
		"sqls", "bufls", "texlab", "intelephense", "tailwindcss-language-server",
		"roslyn-language-server", "cmake-language-server", "makefile-language-server",
		"graphql-language-service", "perlnavigator", "terraform-ls", "jdtls",
		"kotlin-language-server", "nil", "r-language-server", "ruby-lsp", "metals",
		"sourcekit-lsp", "solc-lsp", "elixir-ls", "clojure-lsp", "xml-language-server",
		"powershell-editor-services", "copilot-language-server",
	}) {
		spec, found := editor.language_server_by_id(id)
		testing.expect(t, found, id)
		_ = spec
	}
	roslyn, _ := editor.language_server_by_id("roslyn-language-server")
	testing.expect(t, roslyn.enabled && roslyn.install.prerelease, "roslyn is the default C# server")
	csharp, _ := editor.language_server_by_id("csharp-ls")
	testing.expect(t, !csharp.enabled, "csharp-ls stays opt-in like Rust")

	for id in ([]string{"yaml-language-server", "bash-language-server"}) {
		spec, found := editor.language_server_by_id(id)
		testing.expect(t, found && spec.install.kind == .Npm, id)
	}
	// Release-archive servers have no recipe yet.
	for id in ([]string{"rust-analyzer", "ols", "clangd", "zls", "lua-language-server", "marksman"}) {
		spec, found := editor.language_server_by_id(id)
		testing.expect(t, found && spec.install.kind == .None, id)
	}
}

@(test)
play_lsp_install_shim_contents :: proc(t: ^testing.T) {
	windows := editor.install_shim_contents("C:/pkg/node_modules/.bin/tsserver.cmd", context.temp_allocator, windows = true)
	testing.expect_value(t, windows, "@echo off\r\n\"C:\\pkg\\node_modules\\.bin\\tsserver.cmd\" %*\r\n")
	powershell := editor.install_shim_contents("C:\\pkg\\Start.ps1", context.temp_allocator, windows = true)
	testing.expect_value(t, powershell, "@echo off\r\npwsh -NoLogo -NoProfile -File \"C:\\pkg\\Start.ps1\" %*\r\n")
	unix := editor.install_shim_contents("/pkg/bin/gopls", context.temp_allocator, windows = false)
	testing.expect_value(t, unix, "#!/bin/sh\nexec \"/pkg/bin/gopls\" \"$@\"\n")
	testing.expect_value(t, editor.install_shim_name("gopls", context.temp_allocator, windows = true), "gopls.cmd")
	testing.expect_value(t, editor.install_shim_name("tool.exe", context.temp_allocator, windows = true), "tool.exe")
	testing.expect_value(t, editor.install_shim_name("gopls", context.temp_allocator, windows = false), "gopls")
}

@(test)
play_grammar_compiler_arguments :: proc(t: ^testing.T) {
	msvc := editor.grammar_msvc_args("C:/g/src", "C:/grammars/libtree-sitter-x.dll", "tree_sitter_x", {"C:/g/src/scanner.cc"}, context.temp_allocator)
	joined := strings.join(msvc, " ", context.temp_allocator)
	testing.expect(t, strings.has_prefix(joined, "/nologo /LD /O2 "), joined)
	testing.expect(t, strings.contains(joined, "/IC:\\g\\src"), joined)
	testing.expect(t, strings.contains(joined, "C:\\g\\src\\parser.c"), joined)
	testing.expect(t, strings.contains(joined, "/TpC:\\g\\src\\scanner.cc"), joined)
	testing.expect(t, strings.contains(joined, "/FeC:\\grammars\\libtree-sitter-x.dll"), joined)
	testing.expect(t, strings.has_suffix(joined, "/link /EXPORT:tree_sitter_x"), joined)
	script := editor.grammar_msvc_script("C:\\vs\\vcvars64.bat", msvc, context.temp_allocator)
	testing.expect(t, strings.contains(script, "call \"C:\\vs\\vcvars64.bat\""), script)
	testing.expect(t, strings.contains(script, "\ncl \"/nologo\" \"/LD\" \"/O2\""), script)

	gnu := editor.grammar_gnu_args("src", "out.dll", false, {"src/scanner.c"}, context.temp_allocator)
	testing.expect_value(t, gnu[0], "-O2")
	testing.expect(t, strings.contains(strings.join(gnu, " ", context.temp_allocator), "-std=c11"), "C scanner uses c11")
	testing.expect_value(t, gnu[len(gnu) - 1], "out.dll")
}

// The install picker lists only servers with a recipe.
@(test)
play_lsp_install_picker_lists_recipes :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.run_command(&p, "lsp.install-picker"), "lsp.install-picker opens")
	testing.expect(t, editor.picker_open(&p.app.editor) && p.app.editor.picker.source == .Lsp_Install, "install picker is open")
	listed := make(map[string]bool, allocator = context.temp_allocator)
	for row in editor.picker_rows(&p.app.editor) {
		listed[row.path] = true
	}
	testing.expect(t, listed["gopls"] && listed["yaml-language-server"] && listed["tombi"], "servers with recipes are listed")
	testing.expect(t, !listed["rust-analyzer"] && !listed["ols"], "servers without a recipe are not listed")
	editor.close_picker(&p.app.editor)

	// No focused server with a recipe: lsp.install-server asks instead.
	testing.expect(t, play.run_command(&p, "lsp.install-server"), "lsp.install-server runs")
	testing.expect(t, p.app.editor.picker.source == .Lsp_Install && editor.picker_open(&p.app.editor), "picker opens without a focused server")
}

@(test)
play_lsp_install_without_recipe_logs_cleanly :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	editor.run_ex(&p.app.editor, ":LspInstall rust-analyzer")
	testing.expect(t, !p.app.editor.lsp_install.active, "nothing is installing")
	found := false
	for message in editor.messages(&p.app.editor) {
		found ||= strings.contains(message, "rust-analyzer has no install recipe")
	}
	testing.expect(t, found, "the missing recipe is logged")
	editor.run_ex(&p.app.editor, ":LspInstall no-such-server")
	found = false
	for message in editor.messages(&p.app.editor) {
		found ||= strings.contains(message, "is not a catalog language server")
	}
	testing.expect(t, found, "an unknown id is logged")
}

// A fake `npm` on PATH stands in for the network: it creates `node_modules/.bin/<program>.cmd`
// the way npm does. `behavior` is the batch body after `@echo off`.
when ODIN_OS == .Windows {
	@(private)
	Install_Fixture :: struct {
		root:      string,
		fake_bin:  string,
		old_path:  string,
		had_path:  bool,
		old_local: string,
		had_local: bool,
	}

	@(private)
	install_fixture_begin :: proc(t: ^testing.T, name, npm_body: string) -> (f: Install_Fixture, ok: bool) {
		root, root_ok := play.fixture_dir(name)
		if !root_ok {
			testing.expect(t, false, "fixture dir")
			return {}, false
		}
		f.root = root
		_ = os.remove_all(f.root)
		f.fake_bin = strings.join({f.root, "fake-bin"}, "/")
		_ = os.make_directory_all(f.fake_bin)
		npm := strings.join({f.fake_bin, "npm.cmd"}, "/")
		defer delete(npm)
		body := strings.concatenate({"@echo off\r\n", npm_body}, context.temp_allocator)
		testing.expect(t, os.write_entire_file(npm, transmute([]u8)body) == nil, "fake npm written")
		f.old_path, f.had_path = os.lookup_env("PATH", context.allocator)
		f.old_local, f.had_local = os.lookup_env("LOCALAPPDATA", context.allocator)
		return f, true
	}

	// After the Play opened (it reads its own paths at boot): PATH is the fake dir plus System32,
	// LOCALAPPDATA is the fixture, so the install cannot find a real server anywhere.
	@(private)
	install_fixture_isolate :: proc(f: ^Install_Fixture) {
		windir, _ := os.lookup_env("SystemRoot", context.temp_allocator)
		native, _ := strings.replace_all(f.fake_bin, "/", "\\", context.temp_allocator)
		_ = os.set_env("PATH", fmt.tprintf("%s;%s\\System32", native, windir))
		_ = os.set_env("LOCALAPPDATA", strings.join({f.root, "local"}, "/", context.temp_allocator))
	}

	@(private)
	install_fixture_end :: proc(f: ^Install_Fixture) {
		if f.had_path {
			_ = os.set_env("PATH", f.old_path)
		} else {
			_ = os.unset_env("PATH")
		}
		if f.had_local {
			_ = os.set_env("LOCALAPPDATA", f.old_local)
		} else {
			_ = os.unset_env("LOCALAPPDATA")
		}
		delete(f.old_path)
		delete(f.old_local)
		_ = os.remove_all(f.root)
		delete(f.fake_bin)
		delete(f.root)
	}

	@(private)
	wait_for_install :: proc(p: ^play.Play) -> bool {
		start := time.now()
		for time.since(start) < 30 * time.Second {
			play.frames(p, 1)
			if !p.app.editor.lsp_install.active {
				return true
			}
			time.sleep(20 * time.Millisecond)
		}
		return false
	}

	@(private)
	install_logged :: proc(p: ^play.Play, needle: string) -> bool {
		for message in editor.messages(&p.app.editor) {
			if strings.contains(message, needle) {
				return true
			}
		}
		return false
	}

	// prepare -> run -> shim -> resolve, with npm replaced by a script.
	@(test)
	play_lsp_install_npm_end_to_end :: proc(t: ^testing.T) {
		fixture, fixture_ok := install_fixture_begin(
			t,
			"lsp-install-npm",
			"mkdir \"%~3\\node_modules\\.bin\"\r\n" +
			"echo @echo off> \"%~3\\node_modules\\.bin\\yaml-language-server.cmd\"\r\n" +
			"echo echo fake yaml>> \"%~3\\node_modules\\.bin\\yaml-language-server.cmd\"\r\n" +
			"echo %* > \"%~3\\npm-args.txt\"\r\n",
		)
		if !fixture_ok {
			return
		}
		defer install_fixture_end(&fixture)

		p, ok := play.open()
		testing.expect(t, ok, "Play should open the editor")
		if !ok {
			return
		}
		defer play.close(&p)
		install_fixture_isolate(&fixture)

		editor.run_ex(&p.app.editor, ":LspInstall yaml-language-server")
		testing.expect(t, p.app.editor.lsp_install.active, "the install is running")
		testing.expect(t, wait_for_install(&p), "the install ends")
		testing.expectf(t, install_logged(&p, "yaml-language-server installed"), "success is logged: %v", editor.messages(&p.app.editor))

		local, _ := os.lookup_env("LOCALAPPDATA", context.temp_allocator)
		shim := strings.join({local, "volt", "lsp", "bin", "yaml-language-server.cmd"}, "/", context.temp_allocator)
		data, read_err := os.read_entire_file(shim, context.temp_allocator)
		testing.expect(t, read_err == nil, "the shim exists")
		text := string(data)
		testing.expect(t, strings.contains(text, "node_modules") && strings.contains(text, "yaml-language-server.cmd"), text)
		testing.expect(t, strings.has_prefix(text, "@echo off\r\n"), text)

		args, args_err := os.read_entire_file(strings.join({local, "volt", "lsp", "packages", "yaml-language-server", "npm-args.txt"}, "/", context.temp_allocator), context.temp_allocator)
		testing.expect(t, args_err == nil && strings.contains(string(args), "install --prefix") && strings.contains(string(args), "yaml-language-server"), "npm ran with the recipe's arguments")

		resolved, resolved_ok := editor.resolve_language_server_program("yaml-language-server", "yaml-language-server", context.temp_allocator)
		testing.expect(t, resolved_ok && strings.has_suffix(strings.to_lower(resolved, context.temp_allocator), "yaml-language-server.cmd"), resolved)
		testing.expect(t, strings.contains(strings.to_lower(resolved, context.temp_allocator), "lsp"), resolved)
	}

	@(test)
	play_lsp_install_failure_leaves_no_shim :: proc(t: ^testing.T) {
		fixture, fixture_ok := install_fixture_begin(t, "lsp-install-fail", "echo boom: registry unreachable\r\nexit /b 3\r\n")
		if !fixture_ok {
			return
		}
		defer install_fixture_end(&fixture)

		p, ok := play.open()
		testing.expect(t, ok, "Play should open the editor")
		if !ok {
			return
		}
		defer play.close(&p)
		install_fixture_isolate(&fixture)

		editor.run_ex(&p.app.editor, ":LspInstall bash-language-server")
		testing.expect(t, wait_for_install(&p), "the install ends")
		testing.expect(t, install_logged(&p, "failed (exit 3)") && install_logged(&p, "boom: registry unreachable"), "the failure and npm's output are logged")
		local, _ := os.lookup_env("LOCALAPPDATA", context.temp_allocator)
		testing.expect(t, !os.exists(strings.join({local, "volt", "lsp", "bin", "bash-language-server.cmd"}, "/", context.temp_allocator)), "no shim is written")
	}

	@(test)
	play_lsp_install_reports_missing_binary :: proc(t: ^testing.T) {
		fixture, fixture_ok := install_fixture_begin(t, "lsp-install-nobin", "exit /b 0\r\n")
		if !fixture_ok {
			return
		}
		defer install_fixture_end(&fixture)

		p, ok := play.open()
		testing.expect(t, ok, "Play should open the editor")
		if !ok {
			return
		}
		defer play.close(&p)
		install_fixture_isolate(&fixture)

		editor.run_ex(&p.app.editor, ":LspInstall bash-language-server")
		testing.expect(t, wait_for_install(&p), "the install ends")
		testing.expect(t, install_logged(&p, "bash-language-server was not found under"), "a package without the program is reported")
	}
}

@(test)
play_dap_install_picker_lists_recipes :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.run_command(&p, "dap.install-server"), "dap.install-server opens")
	testing.expect(t, editor.picker_open(&p.app.editor) && p.app.editor.picker.source == .Dap_Install, "dap install picker is open")
	listed := make(map[string]bool, allocator = context.temp_allocator)
	for row in editor.picker_rows(&p.app.editor) {
		listed[row.path] = true
	}
	testing.expect(t, listed["debugpy"], "debugpy recipe is listed")
	testing.expect(t, listed["codelldb"], "codelldb archive recipe is listed")
	testing.expect(t, listed["netcoredbg"], "netcoredbg archive recipe is listed")
	testing.expect(t, !listed["gdb"], "gdb has no install recipe and stays out of the picker")
	testing.expect(t, !listed["lldb"], "lldb has no install recipe and stays out of the picker")
	editor.close_picker(&p.app.editor)
}

@(test)
play_dap_catalog_resolves_providers :: proc(t: ^testing.T) {
	for id in ([]string{"debugpy", "codelldb", "gdb", "lldb", "sharpdbg", "netcoredbg"}) {
		spec, found := editor.debug_adapter_by_id(id)
		testing.expect(t, found, id)
		_ = spec
	}
	codelldb, _ := editor.debug_adapter_by_id("codelldb")
	testing.expect(t, codelldb.transport == .Tcp, "codelldb speaks DAP over TCP")
	testing.expect(t, codelldb.tcp_port == 13000, "codelldb default port")
	testing.expect(t, len(codelldb.args) >= 2 && codelldb.args[0] == "--port", "codelldb listens with --port")
	when len(editor.CODELLDB_URL) > 0 {
		testing.expect(t, codelldb.install.kind == .Archive, "codelldb installs from a GitHub release archive")
		testing.expect(t, strings.contains(codelldb.install.url, "codelldb"), codelldb.install.url)
		testing.expect(t, len(codelldb.install.binary) > 0, "codelldb archive names the adapter binary")
	}
	debugpy, _ := editor.debug_adapter_by_id("debugpy")
	testing.expect(t, debugpy.install.kind == .Pip, "debugpy still installs via pip")
	gdb, _ := editor.debug_adapter_by_id("gdb")
	testing.expect(t, gdb.install.kind == .None, "gdb is PATH-resolved, not installed by Volt")
}

@(test)
play_archive_install_commands_curl_then_tar :: proc(t: ^testing.T) {
	recipe := editor.Install_Recipe {
		kind = .Archive,
		url = "https://github.com/vadimcn/codelldb/releases/latest/download/codelldb-win32-x64.vsix",
		binary = "extension/adapter/codelldb.exe",
	}
	commands := editor.install_commands(recipe, "C:/pkg", "curl", context.temp_allocator)
	testing.expect(t, len(commands) == 2, "archive recipes are curl then tar")
	if len(commands) < 2 {
		return
	}
	testing.expect(t, commands[0].program == "curl", commands[0].program)
	testing.expect(t, commands[1].program == "tar", commands[1].program)
	joined0 := strings.join(commands[0].args, " ", context.temp_allocator)
	testing.expect(t, strings.contains(joined0, "codelldb-win32-x64.vsix"), joined0)
	joined1 := strings.join(commands[1].args, " ", context.temp_allocator)
	testing.expect(t, strings.contains(joined1, "-xf"), joined1)
}

@(test)
play_dap_install_unknown_id_logs_cleanly :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	editor.run_ex(&p.app.editor, ":DapInstall no-such-adapter")
	testing.expect(t, !p.app.editor.dap_install.active, "nothing is installing")
	found := false
	for message in editor.messages(&p.app.editor) {
		found ||= strings.contains(message, "is not a catalog debug adapter")
	}
	testing.expect(t, found, "an unknown id is logged")
}
