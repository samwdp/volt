package editor

import "core:fmt"
import "core:os"
import "core:strings"
import "libs:process"
import "libs:settings"

// `dap.install-server`: installs a catalog Debug Adapter (same package-manager / archive recipes as LSP).
// Shims land in `%LOCALAPPDATA%\volt\dap\bin`.

Debug_Transport :: enum {
	Stdio,
	Tcp,
}

Debug_Adapter_Spec :: struct {
	id:          string,
	program:     string,
	args:        []string,
	extensions:  []string,
	preference:  int,
	transport:   Debug_Transport,
	tcp_host:    string,
	tcp_port:    int,
	install:     Install_Recipe,
}

// Platform assets for archive recipes (parity with Rust `user/dap.rs` + Samsung netcoredbg).
when ODIN_OS == .Windows {
	when ODIN_ARCH == .amd64 {
		CODELLDB_URL :: "https://github.com/vadimcn/codelldb/releases/latest/download/codelldb-win32-x64.vsix"
		CODELLDB_BIN :: "extension/adapter/codelldb.exe"
		NETCOREDBG_URL :: "https://github.com/Samsung/netcoredbg/releases/latest/download/netcoredbg-win-x64.zip"
	} else when ODIN_ARCH == .arm64 {
		CODELLDB_URL :: "https://github.com/vadimcn/codelldb/releases/latest/download/codelldb-win32-arm64.vsix"
		CODELLDB_BIN :: "extension/adapter/codelldb.exe"
		NETCOREDBG_URL :: "https://github.com/Samsung/netcoredbg/releases/latest/download/netcoredbg-win-arm64.zip"
	} else {
		CODELLDB_URL :: ""
		CODELLDB_BIN :: ""
		NETCOREDBG_URL :: ""
	}
} else when ODIN_OS == .Linux {
	when ODIN_ARCH == .amd64 {
		CODELLDB_URL :: "https://github.com/vadimcn/codelldb/releases/latest/download/codelldb-linux-x64.vsix"
		CODELLDB_BIN :: "extension/adapter/codelldb"
		NETCOREDBG_URL :: "https://github.com/Samsung/netcoredbg/releases/latest/download/netcoredbg-linux-amd64.tar.gz"
	} else when ODIN_ARCH == .arm64 {
		CODELLDB_URL :: "https://github.com/vadimcn/codelldb/releases/latest/download/codelldb-linux-arm64.vsix"
		CODELLDB_BIN :: "extension/adapter/codelldb"
		NETCOREDBG_URL :: "https://github.com/Samsung/netcoredbg/releases/latest/download/netcoredbg-linux-arm64.tar.gz"
	} else {
		CODELLDB_URL :: ""
		CODELLDB_BIN :: ""
		NETCOREDBG_URL :: ""
	}
} else when ODIN_OS == .Darwin {
	when ODIN_ARCH == .amd64 {
		CODELLDB_URL :: "https://github.com/vadimcn/codelldb/releases/latest/download/codelldb-darwin-x64.vsix"
		CODELLDB_BIN :: "extension/adapter/codelldb"
		NETCOREDBG_URL :: "https://github.com/Samsung/netcoredbg/releases/latest/download/netcoredbg-osx-amd64.tar.gz"
	} else when ODIN_ARCH == .arm64 {
		CODELLDB_URL :: "https://github.com/vadimcn/codelldb/releases/latest/download/codelldb-darwin-arm64.vsix"
		CODELLDB_BIN :: "extension/adapter/codelldb"
		NETCOREDBG_URL :: "https://github.com/Samsung/netcoredbg/releases/latest/download/netcoredbg-osx-arm64.tar.gz"
	} else {
		CODELLDB_URL :: ""
		CODELLDB_BIN :: ""
		NETCOREDBG_URL :: ""
	}
} else {
	CODELLDB_URL :: ""
	CODELLDB_BIN :: ""
	NETCOREDBG_URL :: ""
}

DEBUG_ADAPTERS := [?]Debug_Adapter_Spec {
	{
		id = "debugpy",
		program = "debugpy",
		extensions = {"py"},
		preference = 100,
		install = {kind = .Pip, packages = {"debugpy"}},
	},
	{
		id = "codelldb",
		program = "codelldb",
		args = {"--port", "13000"},
		extensions = {"rs"},
		preference = 100,
		transport = .Tcp,
		tcp_host = "127.0.0.1",
		tcp_port = 13000,
		install = {
			kind = .Archive if len(CODELLDB_URL) > 0 else .None,
			url = CODELLDB_URL,
			binary = CODELLDB_BIN,
		},
	},
	{
		id = "gdb",
		program = "gdb",
		args = {"-i=dap"},
		extensions = {"rs", "c", "cpp", "cc", "h", "hpp"},
		preference = 50,
	},
	{
		id = "lldb",
		program = "lldb-dap",
		extensions = {"rs", "c", "cpp", "cc", "h", "hpp"},
		preference = 80,
	},
	{
		id = "sharpdbg",
		program = "sharpdbg",
		args = {"--interpreter=vscode"},
		extensions = {"cs"},
		preference = 100,
	},
	{
		id = "netcoredbg",
		program = "netcoredbg",
		extensions = {"cs", "dll"},
		preference = 90,
		install = {
			kind = .Archive if len(NETCOREDBG_URL) > 0 else .None,
			url = NETCOREDBG_URL,
		},
	},
}

// Runtime state for a background DAP install (named apart from `Picker_Source.Dap_Install`).
Dap_Install_State :: struct {
	active:      bool,
	process:     Owned_Process_Id,
	adapter_id:  string,
	program:     string,
	binary_rel:  string,
	package_dir: string,
	commands:    []Install_Command,
	step:        int,
	output:      [dynamic]u8,
}

debug_adapter_by_id :: proc(id: string) -> (Debug_Adapter_Spec, bool) {
	for spec in DEBUG_ADAPTERS {
		if strings.equal_fold(spec.id, id) || strings.equal_fold(spec.program, id) {
			return spec, true
		}
	}
	return {}, false
}

// Highest-preference catalog adapter whose extensions match `program`.
debug_adapter_for_program :: proc(program: string) -> (Debug_Adapter_Spec, bool) {
	ext := strings.trim_left(strings.to_lower(filepath_ext(program), context.temp_allocator), ".")
	if len(ext) == 0 {
		return {}, false
	}
	best: Debug_Adapter_Spec
	found := false
	for spec in DEBUG_ADAPTERS {
		for candidate in spec.extensions {
			if candidate != ext {
				continue
			}
			if !found || spec.preference > best.preference {
				best = spec
				found = true
			}
			break
		}
	}
	return best, found
}

@(private)
filepath_ext :: proc(path: string) -> string {
	for i := len(path) - 1; i >= 0; i -= 1 {
		switch path[i] {
		case '.', '\\', '/':
			if path[i] == '.' {
				return path[i:]
			}
			return ""
		}
	}
	return ""
}

// True when the adapter's program is on PATH or under the managed dap package/bin dirs.
resolve_debug_adapter_program :: proc(program, adapter_id: string, allocator := context.allocator) -> (string, bool) {
	if found, ok := find_on_path(program, allocator); ok {
		return found, true
	}
	// lldb catalog id resolves either binary name.
	if adapter_id == "lldb" {
		if found, ok := find_on_path("lldb-vscode", allocator); ok {
			return found, true
		}
	}
	if found, ok := find_under_dir(settings.volt_dap_bin_dir(context.temp_allocator), program, allocator); ok {
		return found, true
	}
	package_dir := settings.volt_dap_package_dir(adapter_id, context.temp_allocator)
	spec, _ := debug_adapter_by_id(adapter_id)
	if found, ok := install_resolve_package_binary(package_dir, program, spec.install.binary, allocator); ok {
		return found, true
	}
	// Pip debugpy: prefer the venv interpreter (used as `python -m debugpy.adapter`).
	if adapter_id == "debugpy" {
		py := install_venv_python(package_dir, allocator)
		if os.exists(py) {
			return py, true
		}
	}
	return "", false
}

@(private)
fill_dap_install_rows :: proc(e: ^Editor) {
	for spec in DEBUG_ADAPTERS {
		if spec.install.kind == .None {
			continue
		}
		_, installed := resolve_debug_adapter_program(spec.program, spec.id, context.temp_allocator)
		recipe_label := ""
		switch spec.install.kind {
		case .None:
		case .Npm, .Dotnet_Tool, .Go, .Pip, .Cargo:
			recipe_label = fmt.tprintf(
				"%s: %s",
				install_toolchain(spec.install.kind),
				strings.join(spec.install.packages, " ", context.temp_allocator),
			)
		case .Archive:
			recipe_label = fmt.tprintf("archive: %s", filepath_base_name(spec.install.url))
		}
		label := picker_own_printf(
			e,
			"%s %s  (%s)%s",
			GRAMMAR_INSTALLED_ICON if installed else GRAMMAR_MISSING_ICON,
			spec.id,
			recipe_label,
			"  installed: enter updates" if installed else "",
		)
		append(&e.picker.items, Picker_Row{label = label, path = picker_own(e, spec.id)})
	}
}

@(private)
filepath_base_name :: proc(path: string) -> string {
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' || path[i] == '\\' {
			return path[i + 1:]
		}
	}
	return path
}

dap_install_open :: proc(e: ^Editor) -> bool {
	return open_picker(e, .Dap_Install)
}

// `:DapInstall [id]`.
dap_install_by_name :: proc(e: ^Editor, name: string) -> bool {
	if len(name) == 0 {
		return dap_install_open(e)
	}
	return dap_install_adapter(e, name)
}

dap_install_adapter :: proc(e: ^Editor, id: string) -> bool {
	s := &e.dap_install
	if s.active {
		log_message(e, fmt.tprintf("dap install: still installing %s", s.adapter_id))
		return false
	}
	spec, found := debug_adapter_by_id(id)
	if !found {
		log_message(e, fmt.tprintf("dap install: %q is not a catalog debug adapter", id))
		return false
	}
	if spec.install.kind == .None {
		log_message(e, fmt.tprintf("dap install: %s has no install recipe; install %s yourself (on PATH or in %s)", spec.id, spec.program, settings.volt_dap_bin_dir(context.temp_allocator)))
		return false
	}
	if spec.install.kind == .Archive && len(spec.install.url) == 0 {
		dap_install_report_failure(e, spec.id, "no archive asset for this OS/arch")
		return false
	}
	toolchain, toolchain_ok := install_resolve_toolchain(spec.install.kind, context.temp_allocator)
	if !toolchain_ok {
		dap_install_report_failure(e, spec.id, fmt.tprintf("%s is not on PATH (needed to install %s)", install_toolchain(spec.install.kind), spec.id))
		return false
	}
	package_dir := settings.volt_dap_package_dir(spec.id, context.temp_allocator)
	bin_dir := settings.volt_dap_bin_dir(context.temp_allocator)
	if len(package_dir) == 0 || len(bin_dir) == 0 {
		dap_install_report_failure(e, spec.id, "%LOCALAPPDATA% is not set")
		return false
	}
	_ = os.remove_all(package_dir)
	if os.make_directory_all(package_dir) != nil || os.make_directory_all(bin_dir) != nil {
		dap_install_report_failure(e, spec.id, fmt.tprintf("cannot create %s", package_dir))
		return false
	}
	dap_install_reset(e)
	s.adapter_id = strings.clone(spec.id, e.model.allocator)
	s.program = strings.clone(spec.program, e.model.allocator)
	s.binary_rel = strings.clone(spec.install.binary, e.model.allocator)
	s.package_dir = strings.clone(package_dir, e.model.allocator)
	s.commands = install_commands(spec.install, package_dir, toolchain, e.model.allocator)
	s.active = true
	s.step = 0
	if !dap_install_launch(e) {
		return false
	}
	notify_simple(e, "dap-install", .Info, fmt.tprintf("Installing %s", spec.id), s.commands[0].label, active = true, progress = true)
	log_message(e, fmt.tprintf("dap install: %s: %s", spec.id, s.commands[0].label))
	return true
}

@(private)
dap_install_launch :: proc(e: ^Editor) -> bool {
	s := &e.dap_install
	command := s.commands[s.step]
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
		dap_install_fail(e, fmt.tprintf("cannot run %s", command.program))
		return false
	}
	s.process = id
	clear(&s.output)
	if s.output.allocator.procedure == nil {
		s.output.allocator = e.model.allocator
	}
	return true
}

@(private)
dap_install_poll :: proc(e: ^Editor) {
	s := &e.dap_install
	if !s.active {
		return
	}
	dap_install_drain(e)
	_, exited, code, known := process.query(&e.processes, s.process)
	if !known || !exited {
		return
	}
	dap_install_drain(e)
	command := s.commands[s.step]
	if code != 0 {
		dap_install_fail(e, fmt.tprintf("%s failed (exit %d): %s", command.label, code, install_output_tail(s.output[:], 600)))
		return
	}
	s.step += 1
	if s.step < len(s.commands) {
		if dap_install_launch(e) {
			next := s.commands[s.step].label
			notify_simple(e, "dap-install", .Info, fmt.tprintf("Installing %s", s.adapter_id), next, active = true, progress = true)
			log_message(e, fmt.tprintf("dap install: %s: %s", s.adapter_id, next))
		}
		return
	}
	dap_install_finish(e)
}

@(private)
dap_install_drain :: proc(e: ^Editor) {
	s := &e.dap_install
	if chunk, ok := process.drain(&e.processes, s.process, context.temp_allocator); ok && len(chunk) > 0 {
		append(&s.output, ..transmute([]u8)chunk)
	}
}

@(private)
dap_install_finish :: proc(e: ^Editor) {
	s := &e.dap_install
	bin_dir := settings.volt_dap_bin_dir(context.temp_allocator)
	shim := ""
	if target, found := install_resolve_package_binary(s.package_dir, s.program, s.binary_rel, context.temp_allocator); found {
		written: bool
		shim, written = install_write_shim(bin_dir, s.program, target)
		if !written {
			dap_install_fail(e, fmt.tprintf("cannot write the shim for %s into %s", s.program, bin_dir))
			return
		}
	} else if s.adapter_id == "debugpy" {
		// Pip layout: adapter is `venv/python -m debugpy.adapter`; no standalone binary required.
		py := install_venv_python(s.package_dir, context.temp_allocator)
		if !os.exists(py) {
			dap_install_fail(e, fmt.tprintf("installed, but venv python was not found under %s", s.package_dir))
			return
		}
		shim = py
	} else {
		dap_install_fail(e, fmt.tprintf("installed, but %s was not found under %s", s.program, s.package_dir))
		return
	}
	adapter_id := strings.clone(s.adapter_id, context.temp_allocator)
	log_message(e, fmt.tprintf("dap install: %s installed (%s)", adapter_id, shim))
	notify_simple(e, "dap-install", .Success, fmt.tprintf("%s installed", adapter_id), shim)
	dap_install_reset(e)
}

@(private)
dap_install_fail :: proc(e: ^Editor, reason: string) {
	id := strings.clone(e.dap_install.adapter_id, context.temp_allocator)
	dap_install_report_failure(e, id, reason)
	dap_install_reset(e)
}

@(private)
dap_install_report_failure :: proc(e: ^Editor, id, reason: string) {
	log_message(e, fmt.tprintf("dap install %s: %s", id, reason))
	notify_simple(e, "dap-install", .Error, fmt.tprintf("%s not installed", id), reason)
}

@(private)
dap_install_reset :: proc(e: ^Editor) {
	s := &e.dap_install
	delete(s.adapter_id, e.model.allocator)
	delete(s.program, e.model.allocator)
	delete(s.binary_rel, e.model.allocator)
	delete(s.package_dir, e.model.allocator)
	install_commands_destroy(s.commands, e.model.allocator)
	output := s.output
	clear(&output)
	s^ = {
		output = output,
	}
}

@(private)
dap_install_destroy :: proc(e: ^Editor) {
	dap_install_reset(e)
	delete(e.dap_install.output)
}
