package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:model"
import "libs:process"
import "libs:settings"

// `lsp.install-server`: installs a catalog Language Server in the background.
//   1. prepare: resolve the recipe's toolchain (npm, dotnet, go, python, cargo) and empty
//      `%LOCALAPPDATA%\volt\lsp\packages\<id>`,
//   2. run: the recipe's commands one after another as Owned Processes (output kept for the log),
//   3. shim: find the server program under the package and write a `.cmd` (Windows) or `sh` shim
//      for it into `%LOCALAPPDATA%\volt\lsp\bin`, where `resolve_language_server_program` looks,
//   4. start: clear the missing-server note and attach the focused File Buffer when it uses it.
// Rust reference: `editor-tool-install` (recipe, plan, shim). Archive recipes download a
// GitHub release (zip/vsix/tar.gz) with curl and unpack with tar (Windows 10+ ships both).

Install_Kind :: enum {
	None,
	Npm,
	Dotnet_Tool,
	Go,
	Pip,
	Cargo,
	Archive,
}

// A package-manager or archive recipe. `packages` holds the npm / pip package names, or the one
// dotnet tool, Go module or cargo crate. For `.Archive`, `url` is the download and `binary` is the
// optional relative path of the program inside the extract (empty: search like other recipes).
Install_Recipe :: struct {
	kind:       Install_Kind,
	packages:   []string,
	prerelease: bool,
	url:        string,
	binary:     string,
}

// One External Command of an install. `env_key` (when set) is added to the environment.
Install_Command :: struct {
	label:     string,
	program:   string,
	args:      []string,
	env_key:   string,
	env_value: string,
}

// Runtime state for a background install (named apart from `Picker_Source.Lsp_Install`).
Lsp_Install_State :: struct {
	active:      bool,
	process:     Owned_Process_Id,
	// Owned: catalog id, program the shim is named after, package directory.
	server_id:   string,
	program:     string,
	package_dir: string,
	// Owned (see `install_commands_destroy`); `step` is the one running.
	commands:    []Install_Command,
	step:        int,
	output:      [dynamic]u8,
}

// Program a recipe's commands start with.
install_toolchain :: proc(kind: Install_Kind) -> string {
	switch kind {
	case .None:
		return ""
	case .Npm:
		return "npm"
	case .Dotnet_Tool:
		return "dotnet"
	case .Go:
		return "go"
	case .Pip:
		return "python"
	case .Cargo:
		return "cargo"
	case .Archive:
		return "curl"
	}
	return ""
}

// The commands that install `recipe` into `package_dir`, starting with `toolchain` (a program
// name or the path found for `install_toolchain`). No toolchain is probed and nothing is run, so
// this is the pure half of the installer. Free with `install_commands_destroy`.
install_commands :: proc(
	recipe: Install_Recipe,
	package_dir, toolchain: string,
	allocator := context.allocator,
) -> []Install_Command {
	out := make([dynamic]Install_Command, allocator)
	joined := strings.join(recipe.packages, " ", context.temp_allocator)
	switch recipe.kind {
	case .None:
	case .Npm:
		append(&out, install_command(fmt.tprintf("npm install %s", joined), toolchain, {"install", "--prefix", package_dir}, recipe.packages, allocator = allocator))
	case .Dotnet_Tool:
		tool := recipe.packages[0] if len(recipe.packages) > 0 else ""
		extra := []string{"--prerelease"} if recipe.prerelease else nil
		append(&out, install_command(fmt.tprintf("dotnet tool install %s", tool), toolchain, {"tool", "install", tool, "--tool-path", package_dir}, extra, allocator = allocator))
	case .Go:
		module := recipe.packages[0] if len(recipe.packages) > 0 else ""
		append(&out, install_command(fmt.tprintf("go install %s", module), toolchain, {"install", module}, nil, "GOBIN", package_dir, allocator))
	case .Pip:
		venv := filepath.join({package_dir, ".venv"}, context.temp_allocator) or_else ""
		append(&out, install_command("python -m venv", toolchain, {"-m", "venv", venv}, nil, allocator = allocator))
		// The venv's own interpreter runs pip, so nothing lands in the system site-packages.
		python := install_venv_python(package_dir, context.temp_allocator)
		append(&out, install_command(fmt.tprintf("pip install %s", joined), python, {"-m", "pip", "install"}, recipe.packages, allocator = allocator))
	case .Cargo:
		krate := recipe.packages[0] if len(recipe.packages) > 0 else ""
		append(&out, install_command(fmt.tprintf("cargo install %s", krate), toolchain, {"install", "--root", package_dir, krate}, nil, allocator = allocator))
	case .Archive:
		file_name := filepath.base(recipe.url)
		if len(file_name) == 0 {
			file_name = "download.bin"
		}
		archive_path, _ := filepath.join({package_dir, file_name}, context.temp_allocator)
		append(
			&out,
			install_command(
				fmt.tprintf("curl %s", file_name),
				toolchain,
				{"-fsSL", "-o", archive_path, recipe.url},
				nil,
				allocator = allocator,
			),
		)
		lower := strings.to_lower(file_name, context.temp_allocator)
		if strings.has_suffix(lower, ".tar.gz") || strings.has_suffix(lower, ".tgz") {
			append(&out, install_command("tar extract", "tar", {"-xzf", archive_path, "-C", package_dir}, nil, allocator = allocator))
		} else if strings.has_suffix(lower, ".zip") || strings.has_suffix(lower, ".vsix") {
			append(&out, install_command("tar extract", "tar", {"-xf", archive_path, "-C", package_dir}, nil, allocator = allocator))
		} else if strings.has_suffix(lower, ".gz") {
			dest, _ := filepath.join({package_dir, recipe.binary if len(recipe.binary) > 0 else "bin"}, context.temp_allocator)
			when ODIN_OS == .Windows {
				append(&out, install_command(fmt.tprintf("gzip %s", filepath.base(dest)), "tar", {"-xzf", archive_path, "-C", package_dir}, nil, allocator = allocator))
			} else {
				append(&out, install_command(fmt.tprintf("gzip %s", filepath.base(dest)), "gzip", {"-dc", archive_path}, nil, allocator = allocator))
			}
		} else {
			append(&out, install_command("tar extract", "tar", {"-xf", archive_path, "-C", package_dir}, nil, allocator = allocator))
		}
	}
	return out[:]
}

install_commands_destroy :: proc(commands: []Install_Command, allocator := context.allocator) {
	for c in commands {
		delete(c.label, allocator)
		delete(c.program, allocator)
		for arg in c.args {
			delete(arg, allocator)
		}
		delete(c.args, allocator)
		delete(c.env_key, allocator)
		delete(c.env_value, allocator)
	}
	delete(commands, allocator)
}

@(private)
install_command :: proc(
	label, program: string,
	args, more: []string,
	env_key := "",
	env_value := "",
	allocator := context.allocator,
) -> Install_Command {
	all := make([]string, len(args) + len(more), allocator)
	for arg, i in args {
		all[i] = strings.clone(arg, allocator)
	}
	for arg, i in more {
		all[len(args) + i] = strings.clone(arg, allocator)
	}
	return {
		label = strings.clone(label, allocator),
		program = strings.clone(program, allocator),
		args = all,
		env_key = strings.clone(env_key, allocator),
		env_value = strings.clone(env_value, allocator),
	}
}

// The interpreter of the virtual environment `python -m venv` creates under `package_dir`.
install_venv_python :: proc(package_dir: string, allocator := context.allocator, windows := ODIN_OS == .Windows) -> string {
	parts := []string{package_dir, ".venv", "Scripts", "python.exe"} if windows else []string{package_dir, ".venv", "bin", "python"}
	path, _ := filepath.join(parts, allocator)
	return path
}

// File name of the shim for `program`: `<program>.cmd` on Windows unless it already has an extension.
install_shim_name :: proc(program: string, allocator := context.allocator, windows := ODIN_OS == .Windows) -> string {
	if windows && len(filepath.ext(program)) == 0 {
		return strings.concatenate({program, ".cmd"}, allocator)
	}
	return strings.clone(program, allocator)
}

// Text of a shim that runs `target` with the caller's arguments.
install_shim_contents :: proc(target: string, allocator := context.allocator, windows := ODIN_OS == .Windows) -> string {
	powershell := strings.equal_fold(filepath.ext(target), ".ps1")
	if windows {
		native, _ := strings.replace_all(target, "/", "\\", context.temp_allocator)
		if powershell {
			return fmt.aprintf("@echo off\r\npwsh -NoLogo -NoProfile -File \"%s\" %%*\r\n", native, allocator = allocator)
		}
		return fmt.aprintf("@echo off\r\n\"%s\" %%*\r\n", native, allocator = allocator)
	}
	if powershell {
		return fmt.aprintf("#!/bin/sh\nexec pwsh -NoLogo -NoProfile -File \"%s\" \"$@\"\n", target, allocator = allocator)
	}
	return fmt.aprintf("#!/bin/sh\nexec \"%s\" \"$@\"\n", target, allocator = allocator)
}

// Writes the shim for `program` into `bin_dir`; returns its path (temp allocator).
install_write_shim :: proc(bin_dir, program, target: string) -> (path: string, ok: bool) {
	if os.make_directory_all(bin_dir) != nil {
		return "", false
	}
	path = filepath.join({bin_dir, install_shim_name(program, context.temp_allocator)}, context.temp_allocator) or_else ""
	if len(path) == 0 {
		return "", false
	}
	if os.write_entire_file(path, transmute([]u8)install_shim_contents(target, context.temp_allocator)) != nil {
		return "", false
	}
	when ODIN_OS != .Windows {
		_ = os.chmod(path, {.Read_User, .Write_User, .Execute_User, .Read_Group, .Execute_Group, .Read_Other, .Execute_Other})
	}
	return path, true
}

// The installed `program` under `package_dir`: the usual bin directories first (npm's
// `node_modules/.bin`, a venv's `Scripts`), then a bounded search of the whole package.
install_find_binary :: proc(package_dir, program: string, allocator := context.allocator) -> (string, bool) {
	bins := [?][]string{
		{"node_modules", ".bin"},
		{"bin"},
		{".venv", "Scripts"},
		{".venv", "bin"},
		{},
	}
	for sub in bins {
		parts := make([dynamic]string, context.temp_allocator)
		append(&parts, package_dir)
		append(&parts, ..sub)
		dir, _ := filepath.join(parts[:], context.temp_allocator)
		if found, ok := find_under_dir(dir, program, allocator); ok {
			return found, true
		}
	}
	return install_search_tree(package_dir, program, 4, allocator)
}

@(private)
install_search_tree :: proc(dir, program: string, depth: int, allocator := context.allocator) -> (string, bool) {
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		return "", false
	}
	for name in exe_name_variants(program, context.temp_allocator) {
		for info in infos {
			if info.type != .Directory && strings.equal_fold(info.name, name) {
				return strings.clone(info.fullpath, allocator), true
			}
		}
	}
	if depth <= 0 {
		return "", false
	}
	for info in infos {
		if info.type == .Directory {
			if found, ok := install_search_tree(info.fullpath, program, depth - 1, allocator); ok {
				return found, true
			}
		}
	}
	return "", false
}

@(private)
install_recipes_equal :: proc(a, b: Install_Recipe) -> bool {
	if a.kind != b.kind || a.prerelease != b.prerelease || len(a.packages) != len(b.packages) || a.url != b.url || a.binary != b.binary {
		return false
	}
	for pkg, i in a.packages {
		if pkg != b.packages[i] {
			return false
		}
	}
	return true
}

// Joins `package_dir` with a recipe-relative path that may use `/` separators.
install_join_relative :: proc(package_dir, relative: string, allocator := context.allocator) -> string {
	parts := make([dynamic]string, context.temp_allocator)
	append(&parts, package_dir)
	for part in strings.split(relative, "/", context.temp_allocator) {
		if len(part) == 0 || part == "." {
			continue
		}
		append(&parts, part)
	}
	path, _ := filepath.join(parts[:], allocator)
	return path
}

// Prefer an explicit archive `binary` path; otherwise search the package tree for `program`.
install_resolve_package_binary :: proc(
	package_dir, program, relative: string,
	allocator := context.allocator,
) -> (
	string,
	bool,
) {
	if len(relative) > 0 {
		candidate := install_join_relative(package_dir, relative, allocator)
		if os.exists(candidate) {
			return candidate, true
		}
		delete(candidate, allocator)
	}
	return install_find_binary(package_dir, program, allocator)
}

// The catalog server whose id or program is id (any case).
language_server_by_id :: proc(id: string) -> (Language_Server_Spec, bool) {
	for spec in LANGUAGE_SERVERS {
		if strings.equal_fold(spec.id, id) || strings.equal_fold(spec.program, id) {
			return spec, true
		}
	}
	return {}, false
}

// The toolchain program for `kind`: PATH, then the tool's usual install directory (a GUI
// launch often lacks the entries a shell adds).
@(private)
install_resolve_toolchain :: proc(kind: Install_Kind, allocator := context.allocator) -> (string, bool) {
	name := install_toolchain(kind)
	candidates := []string{name}
	if kind == .Pip {
		candidates = []string{"python", "python3", "py"} if ODIN_OS == .Windows else []string{"python3", "python"}
	}
	for candidate in candidates {
		if found, ok := find_on_path(candidate, allocator); ok {
			// The Microsoft Store `python.exe` stub opens the Store instead of running Python.
			if strings.contains(found, "\\WindowsApps\\") {
				delete(found, allocator)
				continue
			}
			return found, true
		}
	}
	for dir in install_toolchain_dirs(kind, context.temp_allocator) {
		for candidate in candidates {
			if found, ok := find_under_dir(dir, candidate, allocator); ok {
				return found, true
			}
		}
	}
	return "", false
}

@(private)
install_toolchain_dirs :: proc(kind: Install_Kind, allocator := context.allocator) -> []string {
	dirs := make([dynamic]string, allocator)
	program_files, _ := os.lookup_env("ProgramFiles", context.temp_allocator)
	home, _ := os.lookup_env("USERPROFILE", context.temp_allocator)
	join :: proc(base: string, rest: ..string) -> string {
		parts := make([dynamic]string, context.temp_allocator)
		append(&parts, base)
		append(&parts, ..rest)
		path, _ := filepath.join(parts[:], context.temp_allocator)
		return path
	}
	#partial switch kind {
	case .Npm:
		if len(program_files) > 0 {
			append(&dirs, join(program_files, "nodejs"))
		}
	case .Dotnet_Tool:
		if len(program_files) > 0 {
			append(&dirs, join(program_files, "dotnet"))
		}
	case .Go:
		if len(program_files) > 0 {
			append(&dirs, join(program_files, "Go", "bin"))
		}
	case .Cargo:
		if len(home) > 0 {
			append(&dirs, join(home, ".cargo", "bin"))
		}
	}
	return dirs[:]
}

// Servers with an install recipe that Enter in the picker installs.
@(private)
fill_lsp_install_rows :: proc(e: ^Editor) {
	for spec in LANGUAGE_SERVERS {
		if spec.install.kind == .None {
			continue
		}
		_, installed := resolve_language_server_program(spec.program, spec.id, context.temp_allocator)
		label := picker_own_printf(
			e,
			"%s %s  (%s: %s)%s",
			GRAMMAR_INSTALLED_ICON if installed else GRAMMAR_MISSING_ICON,
			spec.id,
			install_toolchain(spec.install.kind),
			strings.join(spec.install.packages, " ", context.temp_allocator),
			"  installed: enter updates" if installed else "",
		)
		append(&e.picker.items, Picker_Row{label = label, path = picker_own(e, spec.id)})
	}
}

// lsp.install-server: installs the focused File Buffer's server when it has a recipe, else asks.
lsp_install_focused :: proc(e: ^Editor) -> bool {
	if focused := model.focused_buffer(&e.model); focused != nil && focused.kind == .File && len(focused.path) > 0 {
		if spec, found := language_server_for_path(focused.path); found && spec.install.kind != .None {
			return lsp_install_server(e, spec.id)
		}
	}
	return open_picker(e, .Lsp_Install)
}

// `:LspInstall [id]`.
lsp_install_by_name :: proc(e: ^Editor, name: string) -> bool {
	if len(name) == 0 {
		return lsp_install_focused(e)
	}
	return lsp_install_server(e, name)
}

lsp_install_server :: proc(e: ^Editor, id: string) -> bool {
	s := &e.lsp_install
	if s.active {
		log_message(e, fmt.tprintf("lsp install: still installing %s", s.server_id))
		return false
	}
	spec, found := language_server_by_id(id)
	if !found {
		log_message(e, fmt.tprintf("lsp install: %q is not a catalog language server", id))
		return false
	}
	if spec.install.kind == .None {
		log_message(e, fmt.tprintf("lsp install: %s has no install recipe; install %s yourself (on PATH or in %s)", spec.id, spec.program, settings.volt_lsp_bin_dir(context.temp_allocator)))
		return false
	}
	toolchain, toolchain_ok := install_resolve_toolchain(spec.install.kind, context.temp_allocator)
	if !toolchain_ok {
		lsp_install_report_failure(e, spec.id, fmt.tprintf("%s is not on PATH (needed to install %s)", install_toolchain(spec.install.kind), spec.id))
		return false
	}
	package_dir := settings.volt_lsp_package_dir(spec.id, context.temp_allocator)
	bin_dir := settings.volt_lsp_bin_dir(context.temp_allocator)
	if len(package_dir) == 0 || len(bin_dir) == 0 {
		lsp_install_report_failure(e, spec.id, "%LOCALAPPDATA% is not set")
		return false
	}
	// A failed install must not leave a half-built package that looks installed.
	_ = os.remove_all(package_dir)
	if os.make_directory_all(package_dir) != nil || os.make_directory_all(bin_dir) != nil {
		lsp_install_report_failure(e, spec.id, fmt.tprintf("cannot create %s", package_dir))
		return false
	}
	lsp_install_reset(e)
	s.server_id = strings.clone(spec.id, e.model.allocator)
	s.program = strings.clone(spec.program, e.model.allocator)
	s.package_dir = strings.clone(package_dir, e.model.allocator)
	s.commands = install_commands(spec.install, package_dir, toolchain, e.model.allocator)
	s.active = true
	s.step = 0
	if !lsp_install_launch(e) {
		return false
	}
	notify_simple(e, "lsp-install", .Info, fmt.tprintf("Installing %s", spec.id), s.commands[0].label, active = true, progress = true)
	log_message(e, fmt.tprintf("lsp install: %s: %s", spec.id, s.commands[0].label))
	return true
}

// Starts the command at `s.step`.
@(private)
lsp_install_launch :: proc(e: ^Editor) -> bool {
	s := &e.lsp_install
	command := s.commands[s.step]
	// The child inherits this process's environment as of CreateProcess: set the variable around it.
	previous, had := "", false
	if len(command.env_key) > 0 {
		previous, had = os.lookup_env(command.env_key, context.temp_allocator)
		_ = os.set_env(command.env_key, command.env_value)
	}
	id, ok := process.launch(&e.processes, {program = command.program, args = command.args, cwd = s.package_dir})
	if len(command.env_key) > 0 {
		if had {
			_ = os.set_env(command.env_key, previous)
		} else {
			_ = os.unset_env(command.env_key)
		}
	}
	if !ok {
		lsp_install_fail(e, fmt.tprintf("cannot run %s", command.program))
		return false
	}
	s.process = id
	clear(&s.output)
	if s.output.allocator.procedure == nil {
		s.output.allocator = e.model.allocator
	}
	return true
}

// Per frame: advances the install when the running command ends.
@(private)
lsp_install_poll :: proc(e: ^Editor) {
	s := &e.lsp_install
	if !s.active {
		return
	}
	lsp_install_drain(e)
	_, exited, code, known := process.query(&e.processes, s.process)
	if !known || !exited {
		return
	}
	lsp_install_drain(e)
	command := s.commands[s.step]
	if code != 0 {
		lsp_install_fail(e, fmt.tprintf("%s failed (exit %d): %s", command.label, code, install_output_tail(s.output[:], 600)))
		return
	}
	s.step += 1
	if s.step < len(s.commands) {
		if lsp_install_launch(e) {
			next := s.commands[s.step].label
			notify_simple(e, "lsp-install", .Info, fmt.tprintf("Installing %s", s.server_id), next, active = true, progress = true)
			log_message(e, fmt.tprintf("lsp install: %s: %s", s.server_id, next))
		}
		return
	}
	lsp_install_finish(e)
}

@(private)
lsp_install_drain :: proc(e: ^Editor) {
	s := &e.lsp_install
	if chunk, ok := process.drain(&e.processes, s.process, context.temp_allocator); ok && len(chunk) > 0 {
		append(&s.output, ..transmute([]u8)chunk)
	}
}

// Last `limit` bytes of `output`, trimmed (the error is at the end of a package manager's log).
@(private)
install_output_tail :: proc(output: []u8, limit: int) -> string {
	text := strings.trim_space(string(output))
	if len(text) > limit {
		text = text[len(text) - limit:]
	}
	return text
}

// After the last command: shim the program, then start the server where it is wanted.
@(private)
lsp_install_finish :: proc(e: ^Editor) {
	s := &e.lsp_install
	target, found := install_find_binary(s.package_dir, s.program, context.temp_allocator)
	if !found {
		lsp_install_fail(e, fmt.tprintf("installed, but %s was not found under %s", s.program, s.package_dir))
		return
	}
	bin_dir := settings.volt_lsp_bin_dir(context.temp_allocator)
	shim, shim_ok := install_write_shim(bin_dir, s.program, target)
	if !shim_ok {
		lsp_install_fail(e, fmt.tprintf("cannot write the shim for %s into %s", s.program, bin_dir))
		return
	}
	server_id := strings.clone(s.server_id, context.temp_allocator)
	ready := make([dynamic]string, context.temp_allocator)
	append(&ready, server_id)
	// One package can hold several servers (vscode-langservers-extracted: json, html, css).
	own := Install_Recipe{}
	if spec, ok := language_server_by_id(server_id); ok {
		own = spec.install
	}
	for spec in LANGUAGE_SERVERS {
		if spec.id == server_id || !install_recipes_equal(spec.install, own) {
			continue
		}
		if sibling, sibling_ok := install_find_binary(s.package_dir, spec.program, context.temp_allocator); sibling_ok {
			if _, written := install_write_shim(bin_dir, spec.program, sibling); written {
				append(&ready, spec.id)
			}
		}
	}
	for id in ready {
		lsp_clear_missing(e, id)
	}
	log_message(e, fmt.tprintf("lsp install: %s installed (%s -> %s)", server_id, shim, target))
	notify_simple(e, "lsp-install", .Success, fmt.tprintf("%s installed", server_id), shim)
	lsp_install_reset(e)
	// Start it for the focused file when that is what the install was for.
	if focused := model.focused_buffer(&e.model); focused != nil && focused.kind == .File && len(focused.path) > 0 {
		if spec, ok := language_server_for_path(focused.path); ok {
			for id in ready {
				if id == spec.id {
					lsp_attach_focused(e, force = false)
					break
				}
			}
		}
	}
}

@(private)
lsp_install_fail :: proc(e: ^Editor, reason: string) {
	id := strings.clone(e.lsp_install.server_id, context.temp_allocator)
	lsp_install_report_failure(e, id, reason)
	lsp_install_reset(e)
}

@(private)
lsp_install_report_failure :: proc(e: ^Editor, id, reason: string) {
	log_message(e, fmt.tprintf("lsp install %s: %s", id, reason))
	notify_simple(e, "lsp-install", .Error, fmt.tprintf("%s not installed", id), reason)
}

@(private)
lsp_install_reset :: proc(e: ^Editor) {
	s := &e.lsp_install
	delete(s.server_id, e.model.allocator)
	delete(s.program, e.model.allocator)
	delete(s.package_dir, e.model.allocator)
	install_commands_destroy(s.commands, e.model.allocator)
	output := s.output
	clear(&output)
	s^ = {
		output = output,
	}
}

@(private)
lsp_install_destroy :: proc(e: ^Editor) {
	lsp_install_reset(e)
	delete(e.lsp_install.output)
}
