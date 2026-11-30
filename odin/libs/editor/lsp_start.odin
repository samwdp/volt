package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:model"
import "libs:settings"

// One clear log when a catalog Language Server binary cannot be resolved.
LSP_MISSING_FMT :: "lsp: language server %q (%s) not found on PATH or in %%LOCALAPPDATA%%\\volt\\bin / lsp\\bin"
LSP_START_NEEDS_FILE :: "lsp.start needs a File Buffer"
LSP_NO_SERVER_FOR_FILE :: "lsp.start: no language server for this file"

// Built-in Language Server catalog (the common subset of Rust user/lsp.rs). A server starts when a
// File Buffer with a matching extension opens and its program resolves; missing programs log once.
Language_Server_Spec :: struct {
	id:           string,
	language_id:  string,
	extensions:   []string,
	program:      string,
	args:         []string,
	// Files or `*.ext` globs marking the root; nearest ancestor wins.
	root_markers: []string,
	// Per-extension languageId overrides, as "ext=id" pairs.
	language_ids: []string,
	enabled:      bool,
	// How `lsp.install-server` fetches the server; `.None` when there is no simple recipe
	// (rust-analyzer, ols, clangd, zls, lua-language-server and marksman ship as release
	// archives, which the installer does not unpack yet).
	install:      Install_Recipe,
}

@(private)
LANGUAGE_SERVERS := [?]Language_Server_Spec {
	{id = "rust-analyzer", language_id = "rust", extensions = {"rs"}, program = "rust-analyzer", root_markers = {"Cargo.toml", "rust-project.json"}, enabled = true},
	{id = "ols", language_id = "odin", extensions = {"odin"}, program = "ols", root_markers = {"ols.json", "ols.toml"}, enabled = true},
	{id = "tombi", install = {kind = .Cargo, packages = {"tombi-cli"}}, language_id = "toml", extensions = {"toml"}, program = "tombi", args = {"lsp"}, enabled = true},
	{id = "marksman", language_id = "markdown", extensions = {"md", "markdown"}, program = "marksman", args = {"server"}, root_markers = {".git"}, enabled = true},
	{id = "typescript-language-server", install = {kind = .Npm, packages = {"typescript-language-server", "typescript"}}, language_id = "typescript", extensions = {"ts", "tsx", "js", "jsx"}, program = "typescript-language-server", args = {"--stdio"}, root_markers = {"package.json", "tsconfig.json", "jsconfig.json", "deno.json"}, language_ids = {"tsx=typescriptreact", "js=javascript", "jsx=javascriptreact"}, enabled = true},
	{id = "vscode-json-language-server", install = {kind = .Npm, packages = {"vscode-langservers-extracted"}}, language_id = "json", extensions = {"json"}, program = "vscode-json-language-server", args = {"--stdio"}, enabled = true},
	{id = "vscode-html-language-server", install = {kind = .Npm, packages = {"vscode-langservers-extracted"}}, language_id = "html", extensions = {"html", "htm"}, program = "vscode-html-language-server", args = {"--stdio"}, root_markers = {"package.json", ".git"}, enabled = true},
	{id = "vscode-css-language-server", install = {kind = .Npm, packages = {"vscode-langservers-extracted"}}, language_id = "css", extensions = {"css", "scss"}, program = "vscode-css-language-server", args = {"--stdio"}, language_ids = {"scss=scss"}, enabled = true},
	{id = "clangd", language_id = "cpp", extensions = {"c", "h", "cc", "cpp", "cxx", "hpp", "hh", "hxx"}, program = "clangd", root_markers = {"compile_commands.json", "compile_flags.txt", ".clangd", ".git"}, language_ids = {"c=c", "h=c"}, enabled = true},
	{id = "jedi-language-server", install = {kind = .Pip, packages = {"jedi-language-server"}}, language_id = "python", extensions = {"py", "pyi"}, program = "jedi-language-server", root_markers = {"pyproject.toml", "setup.py", "requirements.txt", ".git"}, enabled = true},
	{id = "zls", language_id = "zig", extensions = {"zig", "zon"}, program = "zls", root_markers = {"build.zig"}, enabled = true},
	{id = "gopls", install = {kind = .Go, packages = {"golang.org/x/tools/gopls@latest"}}, language_id = "go", extensions = {"go"}, program = "gopls", root_markers = {"go.work", "go.mod"}, enabled = true},
	{id = "yaml-language-server", install = {kind = .Npm, packages = {"yaml-language-server"}}, language_id = "yaml", extensions = {"yaml", "yml"}, program = "yaml-language-server", args = {"--stdio"}, enabled = true},
	{id = "bash-language-server", install = {kind = .Npm, packages = {"bash-language-server"}}, language_id = "shellscript", extensions = {"sh", "bash", "zsh"}, program = "bash-language-server", args = {"start"}, enabled = true},
	{id = "csharp-ls", install = {kind = .Dotnet_Tool, packages = {"csharp-ls"}}, language_id = "csharp", extensions = {"cs"}, program = "csharp-ls", root_markers = {"*.sln", "*.csproj"}, enabled = true},
	{id = "lua-language-server", language_id = "lua", extensions = {"lua"}, program = "lua-language-server", root_markers = {".luarc.json", ".git"}, enabled = true},
}

// lsp.start: start (or restart) the catalog server for the focused File Buffer.
@(private)
lsp_start_focused :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .File || len(focused.path) == 0 {
		log_message(e, LSP_START_NEEDS_FILE)
		return
	}
	if _, found := language_server_for_path(focused.path); !found {
		log_message(e, LSP_NO_SERVER_FOR_FILE)
		return
	}
	lsp_attach_focused(e, force = true)
}

// Attaches the focused File Buffer to its catalog server, starting the server when none runs for
// its root (`force` restarts it). Quietly does nothing for files no server handles.
@(private)
lsp_attach_focused :: proc(e: ^Editor, force: bool) -> bool {
	workspace := model.active_workspace(&e.model)
	focused := model.focused_buffer(&e.model)
	if workspace == nil || focused == nil || focused.kind != .File || len(focused.path) == 0 {
		return false
	}
	spec, found := language_server_for_path(focused.path)
	if !found {
		return false
	}
	if force {
		lsp_clear_stopped(e, spec.id)
	} else if lsp_is_stopped(e, spec.id) {
		return false
	}
	language_id := spec_language_id(spec, focused.path)
	root := language_server_root(focused.path, spec.root_markers, context.temp_allocator, workspace.root)
	if spec.id == "rust-analyzer" {
		// rust-analyzer loads the whole Cargo workspace from any member: root it there so every
		// crate shares one server instead of one process per crate.
		if cargo_root, ok := cargo_workspace_root(focused.path); ok {
			root = cargo_root
		}
	}
	server := lsp_find_server(e, spec.id, root, workspace.id)
	if server == nil {
		// A running server whose root already contains this file serves it too.
		for &candidate in e.lsp_servers {
			if candidate.workspace == workspace.id && candidate.server_id == spec.id && path_under(focused.path, candidate.root) {
				server = &candidate
				break
			}
		}
	}
	if server != nil && !force {
		_ = lsp_attach(e, server, workspace.id, focused, language_id)
		return true
	}
	if server != nil {
		root = strings.clone(server.root, context.temp_allocator)
	}
	resolved, ok := resolve_language_server_program(spec.program, spec.id, context.temp_allocator)
	if !ok {
		if force || !lsp_missing_already_logged(e, spec.id) {
			log_message(e, fmt.tprintf(LSP_MISSING_FMT, spec.id, spec.program))
			lsp_remember_missing(e, spec.id)
		}
		return false
	}
	_, started := start_language_server(e, resolved, spec.args, focused.path, root, spec.id, language_id)
	if started {
		lsp_clear_missing(e, spec.id)
	} else {
		log_message(e, fmt.tprintf("lsp: failed to launch %s (%s)", spec.id, resolved))
	}
	return started
}

// languageId for `path` under `spec` (extension override, else the server's language).
spec_language_id :: proc(spec: Language_Server_Spec, path: string) -> string {
	ext := extension_of(path)
	for pair in spec.language_ids {
		eq := strings.index_byte(pair, '=')
		if eq > 0 && strings.equal_fold(pair[:eq], ext) {
			return pair[eq + 1:]
		}
	}
	return spec.language_id
}

// Answer count of the focused Buffer's server navigation requests (Plays wait on it).
lsp_locations_seq :: proc(e: ^Editor) -> int {
	if session := focused_session(e); session != nil {
		return session.locations_seq
	}
	return 0
}

language_server_for_path :: proc(path: string) -> (Language_Server_Spec, bool) {
	ext := extension_of(path)
	if ext == "" {
		return {}, false
	}
	for spec in LANGUAGE_SERVERS {
		if !spec.enabled {
			continue
		}
		for candidate in spec.extensions {
			if strings.equal_fold(candidate, ext) {
				return spec, true
			}
		}
	}
	return {}, false
}

// PATH, then %LOCALAPPDATA%\volt\bin, volt\lsp\bin, volt\lsp\packages\<id>\...
resolve_language_server_program :: proc(
	program, server_id: string,
	allocator := context.allocator,
) -> (
	path: string,
	ok: bool,
) {
	if len(program) == 0 {
		return "", false
	}
	if strings.contains_any(program, "/\\") {
		if exe_candidate_exists(program) {
			return strings.clone(program, allocator), true
		}
		return "", false
	}
	// Prefer the resolved PATH hit (full path to .exe/.cmd/.bat) so CreateProcess does not
	// depend on a later PATH lookup that Plays may have mutated.
	if found, hit := find_on_path(program, allocator); hit {
		return found, true
	}
	if found, hit := find_under_dir(settings.volt_bin_dir(context.temp_allocator), program, allocator); hit {
		return found, true
	}
	if found, hit := find_under_dir(settings.volt_lsp_bin_dir(context.temp_allocator), program, allocator); hit {
		return found, true
	}
	package_dir := settings.volt_lsp_package_dir(server_id, context.temp_allocator)
	if found, hit := find_under_dir(package_dir, program, allocator); hit {
		return found, true
	}
	// Common install layout: packages/<id>/bin/<program>
	bin_under, _ := filepath.join({package_dir, "bin"}, context.temp_allocator)
	if found, hit := find_under_dir(bin_under, program, allocator); hit {
		return found, true
	}
	return "", false
}

@(private)
extension_of :: proc(path: string) -> string {
	base := filepath.base(path)
	dot := strings.last_index_byte(base, '.')
	if dot < 0 || dot + 1 >= len(base) {
		return ""
	}
	return base[dot + 1:]
}

// Nearest ancestor holding one of `markers` (`*.ext` globs allowed); else the Project Workspace
// root when the file is under it; else the file's directory.
@(private)
language_server_root :: proc(
	file_path: string,
	markers: []string,
	allocator := context.allocator,
	workspace_root := "",
) -> string {
	start := filepath.dir(file_path)
	cur := start
	for _ in 0 ..< 64 {
		for marker in markers {
			if dir_has_marker(cur, marker) {
				return strings.clone(cur, allocator)
			}
		}
		parent := filepath.dir(cur)
		if parent == "" || paths_equal(parent, cur) {
			break
		}
		cur = parent
	}
	if len(workspace_root) > 0 && path_under(file_path, workspace_root) {
		return strings.clone(workspace_root, allocator)
	}
	return strings.clone(start, allocator)
}

// Outermost ancestor `Cargo.toml` declaring `[workspace]` (stopping at a git root).
@(private)
cargo_workspace_root :: proc(file_path: string) -> (root: string, ok: bool) {
	cur := filepath.dir(file_path)
	for _ in 0 ..< 64 {
		manifest, _ := filepath.join({cur, "Cargo.toml"}, context.temp_allocator)
		if data, err := os.read_entire_file(manifest, context.temp_allocator); err == nil {
			if strings.contains(string(data), "[workspace]") {
				root, ok = strings.clone(cur, context.temp_allocator), true
			}
		}
		git, _ := filepath.join({cur, ".git"}, context.temp_allocator)
		if os.exists(git) {
			break
		}
		parent := filepath.dir(cur)
		if parent == "" || paths_equal(parent, cur) {
			break
		}
		cur = parent
	}
	return
}

@(private)
dir_has_marker :: proc(dir, marker: string) -> bool {
	candidate, _ := filepath.join({dir, marker}, context.temp_allocator)
	if !strings.contains_rune(marker, '*') {
		return os.exists(candidate)
	}
	matches, err := filepath.glob(candidate, context.temp_allocator)
	return err == nil && len(matches) > 0
}

@(private)
path_under :: proc(path, root: string) -> bool {
	if len(path) <= len(root) {
		return false
	}
	sep := path[len(root)]
	return paths_equal(path[:len(root)], root) && (sep == '/' || sep == '\\')
}

@(private)
find_on_path :: proc(program: string, allocator := context.allocator) -> (string, bool) {
	path_env, found := os.lookup_env("PATH", context.temp_allocator)
	if !found || path_env == "" {
		return "", false
	}
	for dir in strings.split(path_env, ";", context.temp_allocator) {
		trimmed := strings.trim_space(dir)
		if trimmed == "" {
			continue
		}
		if hit, ok := find_under_dir(trimmed, program, allocator); ok {
			return hit, true
		}
	}
	return "", false
}

@(private)
find_under_dir :: proc(dir, program: string, allocator := context.allocator) -> (string, bool) {
	if dir == "" {
		return "", false
	}
	candidates := exe_name_variants(program, context.temp_allocator)
	for name in candidates {
		path, _ := filepath.join({dir, name}, context.temp_allocator)
		if exe_candidate_exists(path) {
			return strings.clone(path, allocator), true
		}
	}
	return "", false
}

// On Windows a bare name (no extension) is not runnable through CreateProcess, so the
// extension-less candidate comes last (it is the only one elsewhere).
@(private)
exe_name_variants :: proc(program: string, allocator := context.allocator) -> []string {
	lower := strings.to_lower(program, context.temp_allocator)
	if strings.has_suffix(lower, ".exe") ||
	   strings.has_suffix(lower, ".cmd") ||
	   strings.has_suffix(lower, ".bat") {
		out := make([]string, 1, allocator)
		out[0] = program
		return out
	}
	when ODIN_OS == .Windows {
		out := make([]string, 3, allocator)
		out[0] = strings.concatenate({program, ".exe"}, allocator)
		out[1] = strings.concatenate({program, ".cmd"}, allocator)
		out[2] = strings.concatenate({program, ".bat"}, allocator)
		return out
	} else {
		out := make([]string, 1, allocator)
		out[0] = program
		return out
	}
}

@(private)
exe_candidate_exists :: proc(path: string) -> bool {
	return os.exists(path) && !os.is_dir(path)
}

@(private)
lsp_missing_already_logged :: proc(e: ^Editor, server_id: string) -> bool {
	for id in e.lsp_missing_ids {
		if id == server_id {
			return true
		}
	}
	return false
}

@(private)
lsp_remember_missing :: proc(e: ^Editor, server_id: string) {
	if lsp_missing_already_logged(e, server_id) {
		return
	}
	append(&e.lsp_missing_ids, strings.clone(server_id, e.model.allocator))
}

@(private)
lsp_clear_missing :: proc(e: ^Editor, server_id: string) {
	for id, i in e.lsp_missing_ids {
		if id == server_id {
			delete(id, e.model.allocator)
			ordered_remove(&e.lsp_missing_ids, i)
			return
		}
	}
}
