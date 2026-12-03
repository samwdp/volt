package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "clients:lsp_client"
import "libs:model"
import "libs:process"
import "libs:settings"

// One clear log when a catalog Language Server binary cannot be resolved.
LSP_MISSING_FMT :: "lsp: language server %q (%s) not found on PATH or in %%LOCALAPPDATA%%\\volt\\bin / lsp\\bin"
LSP_START_NEEDS_FILE :: "lsp.start needs a File Buffer"
LSP_NO_SERVER_FOR_FILE :: "lsp.start: no language server for this file"

// Built-in Language Server catalog (parity with Rust `user/lsp.rs`). A server starts when a
// File Buffer with a matching extension or file name opens and its program resolves; missing
// programs log once. Servers with `activation_markers` also need one of those files in an ancestor.
Language_Server_Spec :: struct {
	id:           string,
	language_id:  string,
	extensions:   []string,
	// Exact basenames (e.g. Makefile, CMakeLists.txt) matched when the extension alone is not enough.
	file_names:   []string,
	program:      string,
	args:         []string,
	// Files or `*.ext` globs marking the root; nearest ancestor wins.
	root_markers: []string,
	// When non-empty, the server only matches if an ancestor directory contains one of these.
	activation_markers: []string,
	// Per-extension languageId overrides, as "ext=id" pairs.
	language_ids: []string,
	enabled:      bool,
	// JSON object passed as initialize.initializationOptions (empty = omit).
	init_options: string,
	// How `lsp.install-server` fetches the server; `.None` when there is no simple package-manager
	// recipe (github release archives are not unpacked yet: rust-analyzer, marksman, elixir-ls, …).
	install:      Install_Recipe,
}

@(private)
LANGUAGE_SERVERS := [?]Language_Server_Spec {
	{id = "rust-analyzer", language_id = "rust", extensions = {"rs"}, program = "rust-analyzer", root_markers = {"Cargo.toml", "rust-project.json"}, enabled = true},
	{id = "marksman", language_id = "markdown", extensions = {"md", "markdown"}, program = "marksman", args = {"server"}, enabled = true},
	{id = "roslyn-language-server", install = {kind = .Dotnet_Tool, packages = {"roslyn-language-server"}, prerelease = true}, language_id = "csharp", extensions = {"cs", "razor", "cshtml"}, program = "roslyn-language-server", args = {"--stdio", "--autoLoadProjects"}, root_markers = {"*.sln", "*.slnx", "*.csproj"}, language_ids = {"razor=razor", "cshtml=razor"}, init_options = `{"autoLoadProjects":500}`, enabled = true},
	{id = "csharp-ls", install = {kind = .Dotnet_Tool, packages = {"csharp-ls"}}, language_id = "csharp", extensions = {"cs", "razor", "cshtml"}, program = "csharp-ls", args = {"--features", "razor-support,metadata-uris"}, root_markers = {"*.sln", "*.csproj"}, language_ids = {"razor=razor", "cshtml=razor"}, init_options = `{"experimental":{"csharp":{"metadataUris":true}}}`, enabled = false},
	{id = "typescript-language-server", install = {kind = .Npm, packages = {"typescript-language-server", "typescript"}}, language_id = "typescript", extensions = {"ts", "tsx", "js", "jsx"}, program = "typescript-language-server", args = {"--stdio"}, root_markers = {"package.json", "tsconfig.json", "jsconfig.json", "deno.json", "deno.jsonc"}, language_ids = {"tsx=typescriptreact", "js=javascript", "jsx=javascriptreact"}, enabled = true},
	{id = "vscode-json-language-server", install = {kind = .Npm, packages = {"vscode-langservers-extracted"}}, language_id = "json", extensions = {"json"}, program = "vscode-json-language-server", args = {"--stdio"}, enabled = true},
	{id = "vscode-html-language-server", install = {kind = .Npm, packages = {"vscode-langservers-extracted"}}, language_id = "html", extensions = {"html", "htm"}, program = "vscode-html-language-server", args = {"--stdio"}, root_markers = {"package.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", ".git"}, enabled = true},
	{id = "vscode-css-language-server", install = {kind = .Npm, packages = {"vscode-langservers-extracted"}}, language_id = "css", extensions = {"css", "scss"}, program = "vscode-css-language-server", args = {"--stdio"}, root_markers = {"package.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", ".git"}, language_ids = {"scss=scss"}, enabled = true},
	// After the main HTML/JS/TS servers so primary lookup prefers them; still co-attaches when markers hit.
	{id = "tailwindcss-language-server", install = {kind = .Npm, packages = {"@tailwindcss/language-server"}}, language_id = "html", extensions = {"html", "js", "jsx", "ts", "tsx"}, program = "tailwindcss-language-server", args = {"--stdio"}, root_markers = {"tailwind.config.js", "tailwind.config.cjs", "tailwind.config.mjs", "tailwind.config.ts", "tailwind.config.cts", "tailwind.config.mts", "node_modules/tailwindcss/package.json"}, activation_markers = {"tailwind.config.js", "tailwind.config.cjs", "tailwind.config.mjs", "tailwind.config.ts", "tailwind.config.cts", "tailwind.config.mts", "node_modules/tailwindcss/package.json"}, language_ids = {"js=javascript", "jsx=javascriptreact", "ts=typescript", "tsx=typescriptreact"}, enabled = true},
	// fallbackFlags cover bare trees with no compile_commands.json / compile_flags.txt (P:/testc).
	{id = "clangd", language_id = "cpp", extensions = {"c", "h", "cc", "cpp", "cxx", "hpp", "hh", "hxx"}, program = "clangd", root_markers = {"compile_commands.json", "compile_flags.txt", ".clangd", "CMakeLists.txt", "meson.build", "configure.ac"}, language_ids = {"c=c", "h=c"}, init_options = `{"fallbackFlags":["-Wall"]}`, enabled = true},
	{id = "jedi-language-server", install = {kind = .Pip, packages = {"jedi-language-server"}}, language_id = "python", extensions = {"py", "pyi"}, program = "jedi-language-server", root_markers = {"pyproject.toml", "pyrightconfig.json", "setup.py", "setup.cfg", "requirements.txt", "Pipfile"}, enabled = true},
	{id = "makefile-language-server", install = {kind = .Pip, packages = {"makefile-language-server"}}, language_id = "make", extensions = {"mk", "mak", "make"}, file_names = {"Makefile", "GNUmakefile", "makefile"}, program = "makefile-language-server", args = {"--stdio"}, root_markers = {"Makefile", "GNUmakefile", "makefile"}, enabled = true},
	{id = "zls", language_id = "zig", extensions = {"zig", "zon"}, program = "zls", root_markers = {"zls.json", "build.zig", "build.zig.zon"}, enabled = true},
	{id = "gopls", install = {kind = .Go, packages = {"golang.org/x/tools/gopls@latest"}}, language_id = "go", extensions = {"go"}, program = "gopls", root_markers = {"go.work", "go.mod", "go.sum"}, enabled = true},
	{id = "sqls", install = {kind = .Go, packages = {"github.com/sqls-server/sqls@latest"}}, language_id = "sql", extensions = {"sql"}, program = "sqls", root_markers = {".sqls.json", ".sqls.yaml", ".sqls.yml"}, enabled = true},
	{id = "ols", language_id = "odin", extensions = {"odin"}, program = "ols", root_markers = {"ols.json", "ols.toml"}, enabled = true},
	{id = "tombi", install = {kind = .Cargo, packages = {"tombi"}}, language_id = "toml", extensions = {"toml"}, program = "tombi", args = {"lsp"}, enabled = true},
	{id = "yaml-language-server", install = {kind = .Npm, packages = {"yaml-language-server"}}, language_id = "yaml", extensions = {"yaml", "yml"}, program = "yaml-language-server", args = {"--stdio"}, enabled = true},
	{id = "bash-language-server", install = {kind = .Npm, packages = {"bash-language-server"}}, language_id = "bash", extensions = {"sh", "bash", "zsh", "ksh", "ash", "dash", "mksh"}, program = "bash-language-server", args = {"start"}, enabled = true},
	{id = "cmake-language-server", install = {kind = .Pip, packages = {"cmake-language-server"}}, language_id = "cmake", extensions = {"cmake"}, file_names = {"CMakeLists.txt"}, program = "cmake-language-server", root_markers = {"CMakeLists.txt", "CMakePresets.json", "*.cmake"}, enabled = true},
	{id = "graphql-language-service", install = {kind = .Npm, packages = {"graphql-language-service-cli"}}, language_id = "graphql", extensions = {"gql", "graphql", "graphqls"}, program = "graphql-lsp", args = {"server", "-m", "stream"}, root_markers = {"package.json", ".graphqlrc", "graphql.config.js", "graphql.config.ts"}, enabled = true},
	{id = "terraform-ls", language_id = "terraform", extensions = {"tf", "tfvars", "tofu"}, program = "terraform-ls", args = {"serve"}, root_markers = {"*.tf", "*.tfvars", ".terraform.lock.hcl"}, language_ids = {"tfvars=terraform-vars"}, enabled = true},
	{id = "jdtls", language_id = "java", extensions = {"java", "jav", "pde"}, program = "jdtls", root_markers = {"pom.xml", "build.gradle", "build.gradle.kts"}, enabled = true},
	{id = "kotlin-language-server", language_id = "kotlin", extensions = {"kt", "kts"}, program = "kotlin-language-server", root_markers = {"settings.gradle", "settings.gradle.kts", "build.gradle", "build.gradle.kts"}, enabled = true},
	{id = "lua-language-server", language_id = "lua", extensions = {"lua", "rockspec"}, program = "lua-language-server", root_markers = {".luarc.json", ".luacheckrc", ".stylua.toml", "selene.toml", ".git"}, enabled = true},
	{id = "nil", language_id = "nix", extensions = {"nix"}, program = "nil", enabled = true},
	{id = "perlnavigator", install = {kind = .Npm, packages = {"perlnavigator-server"}}, language_id = "perl", extensions = {"pl", "pm", "t", "psgi"}, program = "perlnavigator", args = {"--stdio"}, enabled = true},
	{id = "intelephense", install = {kind = .Npm, packages = {"intelephense"}}, language_id = "php", extensions = {"php", "inc", "php4", "php5", "phtml", "ctp"}, program = "intelephense", args = {"--stdio"}, root_markers = {"composer.json", "index.php"}, enabled = true},
	{id = "r-language-server", language_id = "r", extensions = {"r"}, program = "R", args = {"--no-echo", "-e", "languageserver::run()"}, enabled = true},
	{id = "ruby-lsp", language_id = "ruby", extensions = {"rb", "rake", "irb", "gemspec", "rabl", "jbuilder", "jb", "podspec", "rjs", "rbi", "rbs"}, program = "ruby-lsp", root_markers = {"Gemfile", ".ruby-version"}, enabled = true},
	{id = "metals", language_id = "scala", extensions = {"scala", "sbt", "sc"}, program = "metals", root_markers = {"build.sbt", "build.sc", "build.gradle", "build.gradle.kts", "pom.xml", ".scala-build"}, enabled = true},
	{id = "sourcekit-lsp", language_id = "swift", extensions = {"swift", "swiftinterface"}, program = "sourcekit-lsp", root_markers = {"Package.swift"}, enabled = true},
	{id = "texlab", install = {kind = .Cargo, packages = {"texlab"}}, language_id = "latex", extensions = {"tex", "dtx", "ins", "sty", "cls", "rd", "bbx", "cbx"}, program = "texlab", enabled = true},
	{id = "solc-lsp", language_id = "solidity", extensions = {"sol"}, program = "solc", args = {"--lsp"}, root_markers = {"foundry.toml", "hardhat.config.js", "hardhat.config.ts", "truffle-config.js", "truffle-config.ts", "brownie-config.yaml", "brownie-config.yml"}, enabled = true},
	{id = "elixir-ls", language_id = "elixir", extensions = {"ex", "exs"}, program = "language_server.bat", root_markers = {"mix.exs", ".formatter.exs"}, enabled = true},
	{id = "clojure-lsp", language_id = "clojure", extensions = {"clj", "cljs", "cljc", "edn"}, program = "clojure-lsp", root_markers = {"deps.edn", "project.clj", "bb.edn", "build.boot", "shadow-cljs.edn"}, language_ids = {"edn=edn"}, enabled = true},
	{id = "bufls", install = {kind = .Go, packages = {"github.com/bufbuild/buf-language-server/cmd/bufls@latest"}}, language_id = "proto", extensions = {"proto"}, program = "bufls", args = {"serve"}, root_markers = {"buf.yaml", "buf.work.yaml", "buf.gen.yaml", "buf.lock"}, enabled = true},
	{id = "xml-language-server", language_id = "xml", extensions = {"xml", "svg", "xsd", "xslt", "xsl", "rng"}, program = "xml-language-server", args = {"--stdio"}, enabled = true},
	{id = "powershell-editor-services", language_id = "powershell", extensions = {"ps1", "psm1", "psd1"}, program = "powershell-editor-services", args = {"-Stdio", "-LogLevel", "Error", "-HostName", "volt", "-HostProfileId", "0", "-HostVersion", "1.0.0"}, root_markers = {"*.psd1", "PSScriptAnalyzerSettings.psd1"}, enabled = true},
	// Copilot is opt-in (Rust default off). Empty extensions: installable, no auto-attach until enabled with a file match set.
	{id = "copilot-language-server", install = {kind = .Npm, packages = {"@github/copilot-language-server"}}, language_id = "plaintext", program = "copilot-language-server", args = {"--stdio"}, init_options = `{"editorInfo":{"name":"Volt","version":"0"},"editorPluginInfo":{"name":"Volt Copilot","version":"0"}}`, enabled = false},
}

// lsp.start: start (or restart) every catalog server that matches the focused File Buffer.
@(private)
lsp_start_focused :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .File || len(focused.path) == 0 {
		log_message(e, LSP_START_NEEDS_FILE)
		return
	}
	if specs := language_servers_for_path(focused.path, context.temp_allocator); len(specs) == 0 {
		log_message(e, LSP_NO_SERVER_FOR_FILE)
		return
	}
	lsp_attach_focused(e, force = true)
}

// Attaches the focused File Buffer to every matching catalog server (e.g. HTML + Tailwind),
// starting each when none runs for its root (`force` restarts). Quiet when nothing matches.
@(private)
lsp_attach_focused :: proc(e: ^Editor, force: bool) -> bool {
	workspace := model.active_workspace(&e.model)
	focused := model.focused_buffer(&e.model)
	if workspace == nil || focused == nil || focused.kind != .File || len(focused.path) == 0 {
		return false
	}
	specs := language_servers_for_path(focused.path, context.temp_allocator)
	if len(specs) == 0 {
		return false
	}
	any_ok := false
	for spec in specs {
		if lsp_attach_spec(e, workspace, focused, spec, force) {
			any_ok = true
		}
	}
	return any_ok
}

// Starts or reuses one catalog server and attaches `focused` to it.
@(private)
lsp_attach_spec :: proc(
	e: ^Editor,
	workspace: ^model.Workspace,
	focused: ^model.Buffer,
	spec: Language_Server_Spec,
	force: bool,
) -> bool {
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
	} else if spec.id == "roslyn-language-server" || spec.id == "csharp-ls" {
		// Prefer a unique .sln over a nested .csproj (nearest-marker alone picks the project).
		root = csharp_language_server_root(focused.path, workspace.root, context.temp_allocator)
	}
	launch_args := spec.args
	solution_args: [dynamic]string
	solution_args.allocator = context.temp_allocator
	if spec.id == "csharp-ls" {
		for a in spec.args {
			append(&solution_args, a)
		}
		if sln, ok := unique_solution_in_dir(root); ok {
			append(&solution_args, "--solution", filepath.base(sln))
		}
		launch_args = solution_args[:]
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
		lsp_attach(e, server, workspace.id, focused, language_id)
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
	_, started := start_language_server(
		e,
		resolved,
		launch_args,
		focused.path,
		root,
		spec.id,
		language_id,
		spec.init_options,
	)
	if started {
		lsp_clear_missing(e, spec.id)
		if attached := lsp_find_server(e, spec.id, root, workspace.id); attached != nil {
			lsp_configure_session(e, attached, spec, root)
		}
	} else {
		log_message(e, fmt.tprintf("lsp: failed to launch %s (%s)", spec.id, resolved))
	}
	return started
}

// Session settings the server asks for after initialize (not a second config tree in the editor).
@(private)
lsp_configure_session :: proc(e: ^Editor, server: ^Lsp_Server, spec: Language_Server_Spec, root: string) {
	_ = e
	if spec.id == "csharp-ls" || spec.id == "roslyn-language-server" {
		if sln, ok := unique_solution_in_dir(root); ok {
			escaped, _ := strings.replace_all(sln, "\\", "\\\\", context.temp_allocator)
			escaped, _ = strings.replace_all(escaped, `"`, `\"`, context.temp_allocator)
			lsp_client.set_workspace_config(
				&server.session,
				"csharp",
				fmt.tprintf(`{"solutionPathOverride":"%s"}`, escaped),
			)
		}
	}
}

// Walk ancestors for a unique .sln/.slnx first; else normal markers / workspace / file dir.
csharp_language_server_root_for_test :: proc(file_path, workspace_root: string, allocator := context.allocator) -> string {
	return csharp_language_server_root(file_path, workspace_root, allocator)
}

@(private)
csharp_language_server_root :: proc(file_path, workspace_root: string, allocator := context.allocator) -> string {
	if sln_root, ok := find_unique_solution_root(file_path, workspace_root); ok {
		return strings.clone(sln_root, allocator)
	}
	return language_server_root(file_path, {"*.sln", "*.slnx", "*.csproj"}, allocator, workspace_root)
}

@(private)
find_unique_solution_root :: proc(file_path, workspace_root: string) -> (root: string, ok: bool) {
	cur := filepath.dir(file_path)
	for _ in 0 ..< 64 {
		if sln, found := unique_solution_in_dir(cur); found {
			_ = sln
			return cur, true
		}
		parent := filepath.dir(cur)
		if parent == "" || paths_equal(parent, cur) {
			break
		}
		cur = parent
	}
	if len(workspace_root) > 0 {
		if sln, found := unique_solution_in_dir(workspace_root); found {
			_ = sln
			return workspace_root, true
		}
		// Unique solution in an immediate child (e.g. solutions/App.sln) — only when exactly one.
		if child, found := unique_solution_child_dir(workspace_root); found {
			return child, true
		}
	}
	return "", false
}

@(private)
unique_solution_in_dir :: proc(dir: string) -> (path: string, ok: bool) {
	matches: [dynamic]string
	matches.allocator = context.temp_allocator
	for pattern in ([]string{"*.sln", "*.slnx"}) {
		glob, _ := filepath.join({dir, pattern}, context.temp_allocator)
		found, err := filepath.glob(glob, context.temp_allocator)
		if err != nil {
			continue
		}
		for m in found {
			append(&matches, m)
		}
	}
	if len(matches) != 1 {
		return "", false
	}
	return matches[0], true
}

@(private)
unique_solution_child_dir :: proc(root: string) -> (dir: string, ok: bool) {
	infos, err := os.read_all_directory_by_path(root, context.temp_allocator)
	if err != nil {
		return "", false
	}
	found := ""
	for info in infos {
		if info.type != .Directory {
			continue
		}
		child := join_path(root, info.name)
		if _, hit := unique_solution_in_dir(child); hit {
			if len(found) > 0 {
				return "", false
			}
			found = child
		}
	}
	return found, len(found) > 0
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

// First matching enabled catalog server (prefers servers without activation markers so
// HTML/TS stay primary when Tailwind also matches).
language_server_for_path :: proc(path: string) -> (Language_Server_Spec, bool) {
	specs := language_servers_for_path(path, context.temp_allocator)
	if len(specs) == 0 {
		return {}, false
	}
	for spec in specs {
		if len(spec.activation_markers) == 0 {
			return spec, true
		}
	}
	return specs[0], true
}

// Every enabled catalog server that matches `path` (activation markers included).
// Caller owns the slice when using a non-temp allocator.
language_servers_for_path :: proc(path: string, allocator := context.allocator) -> []Language_Server_Spec {
	base := filepath.base(path)
	ext := extension_of(path)
	out := make([dynamic]Language_Server_Spec, allocator)
	for spec in LANGUAGE_SERVERS {
		if !spec.enabled {
			continue
		}
		if len(spec.activation_markers) > 0 && !path_has_activation_marker(path, spec.activation_markers) {
			continue
		}
		matched := false
		if ext != "" {
			for candidate in spec.extensions {
				if strings.equal_fold(candidate, ext) {
					matched = true
					break
				}
			}
		}
		if !matched {
			for name in spec.file_names {
				if strings.equal_fold(name, base) {
					matched = true
					break
				}
			}
		}
		if matched {
			append(&out, spec)
		}
	}
	return out[:]
}

@(private)
path_has_activation_marker :: proc(file_path: string, markers: []string) -> bool {
	cur := filepath.dir(file_path)
	for _ in 0 ..< 64 {
		for marker in markers {
			if dir_has_marker(cur, marker) {
				return true
			}
		}
		parent := filepath.dir(cur)
		if parent == "" || paths_equal(parent, cur) {
			break
		}
		cur = parent
	}
	return false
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
	process.ensure_host_path_enriched()
	path_env, found := os.lookup_env("PATH", context.temp_allocator)
	if !found || path_env == "" {
		return "", false
	}
	path_sep := ";" when ODIN_OS == .Windows else ":"
	for dir in strings.split(path_env, path_sep, context.temp_allocator) {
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
