package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:model"
import "libs:process"
import "libs:syntax"
import "libs:treesitter"

// `syntax.install-grammar`: installs the focused Buffer's tree-sitter grammar in the background.
//   1. `git clone --depth 1` the grammar repository into a temp directory,
//   1b. when it ships `grammar.js` but no `src/parser.c`, run `tree-sitter generate` (CLI on PATH),
//   2. compile `src/parser.c` (+ `src/scanner.c`/`.cc`) into `lib<grammar><suffix>` in the grammar
//      directory: `CC` when set; else on Windows MSVC (`cl.exe` on PATH, or Visual Studio found by
//      vswhere and set up through `vcvars64.bat`); else gcc, else clang,
//   3. copy the repository's `queries/highlights.scm` next to it, so highlighting uses the
//      grammar's own query (with its text predicates) instead of the small built-in one,
//   4. reload the language: open Buffers highlight at once.
// Each step's output goes to the log when it fails.

// Grammars outside github.com/tree-sitter/<library>.
@(private)
GRAMMAR_REPOS := [?][2]string {
	{"tree-sitter-odin", "https://github.com/tree-sitter-grammars/tree-sitter-odin"},
	{"tree-sitter-toml", "https://github.com/tree-sitter-grammars/tree-sitter-toml"},
	{"tree-sitter-yaml", "https://github.com/tree-sitter-grammars/tree-sitter-yaml"},
	{"tree-sitter-markdown", "https://github.com/tree-sitter-grammars/tree-sitter-markdown"},
	{"tree-sitter-lua", "https://github.com/tree-sitter-grammars/tree-sitter-lua"},
	{"tree-sitter-make", "https://github.com/tree-sitter-grammars/tree-sitter-make"},
	{"tree-sitter-zig", "https://github.com/tree-sitter-grammars/tree-sitter-zig"},
	{"tree-sitter-kotlin", "https://github.com/fwcd/tree-sitter-kotlin"},
	{"tree-sitter-swift", "https://github.com/alex-pinkus/tree-sitter-swift"},
	{"tree-sitter-nix", "https://github.com/nix-community/tree-sitter-nix"},
	{"tree-sitter-elixir", "https://github.com/elixir-lang/tree-sitter-elixir"},
	{"tree-sitter-sql", "https://github.com/DerekStride/tree-sitter-sql"},
	{"tree-sitter-cmake", "https://github.com/uyha/tree-sitter-cmake"},
	{"tree-sitter-proto", "https://github.com/treywood/tree-sitter-proto"},
	{"tree-sitter-graphql", "https://github.com/bkegley/tree-sitter-graphql"},
	{"tree-sitter-hcl", "https://github.com/tree-sitter-grammars/tree-sitter-hcl"},
	{"tree-sitter-scss", "https://github.com/serenadeai/tree-sitter-scss"},
	{"tree-sitter-vim", "https://github.com/tree-sitter-grammars/tree-sitter-vim"},
	{"tree-sitter-r", "https://github.com/r-lib/tree-sitter-r"},
	{"tree-sitter-perl", "https://github.com/tree-sitter-perl/tree-sitter-perl"},
	{"tree-sitter-powershell", "https://github.com/airbus-cert/tree-sitter-powershell"},
	{"tree-sitter-xml", "https://github.com/tree-sitter-grammars/tree-sitter-xml"},
	{"tree-sitter-tsx", "https://github.com/tree-sitter/tree-sitter-typescript"},
	{"tree-sitter-typescript", "https://github.com/tree-sitter/tree-sitter-typescript"},
	{"tree-sitter-clojure", "https://github.com/sogaiu/tree-sitter-clojure"},
	{"tree-sitter-latex", "https://github.com/latex-lsp/tree-sitter-latex"},
	{"tree-sitter-razor", "https://github.com/tris203/tree-sitter-razor"},
	{"tree-sitter-solidity", "https://github.com/JoranHonig/tree-sitter-solidity"},
	{"tree-sitter-diff", "https://github.com/tree-sitter-grammars/tree-sitter-diff"},
	{"tree-sitter-gitcommit", "https://github.com/gbprod/tree-sitter-gitcommit"},
	{"tree-sitter-markdown-inline", "https://github.com/tree-sitter-grammars/tree-sitter-markdown"},
}

// Parser root inside the cloned repo when it is not `src/` or `<library>/src/`.
@(private)
GRAMMAR_SRC := [?][2]string {
	{"tree-sitter-typescript", "typescript/src"},
	{"tree-sitter-tsx", "tsx/src"},
	{"tree-sitter-markdown", "tree-sitter-markdown/src"},
	{"tree-sitter-markdown-inline", "tree-sitter-markdown-inline/src"},
}

Grammar_Step :: enum {
	Idle,
	Clone,
	// `tree-sitter generate`, when the repository ships `grammar.js` but no `src/parser.c`.
	Generate,
	Compile,
}

// Windows C toolchain found once per session (owned strings), kept across installs.
Msvc_Probe :: struct {
	probed: bool,
	// `cl.exe` found on PATH, else empty.
	cl:     string,
	// `vcvars64.bat` of the newest Visual Studio with the C++ tools (via vswhere), else empty.
	vcvars: string,
}

Grammar_Install :: struct {
	step:      Grammar_Step,
	process:   Owned_Process_Id,
	output:    [dynamic]u8,
	// Owned: language id, grammar library name, grammar directory, clone directory.
	language:  string,
	library:   string,
	dir:       string,
	clone:     string,
	// `tree-sitter generate` already ran for this install (it runs once).
	generated: bool,
	msvc:      Msvc_Probe,
}

@(private)
grammar_repo :: proc(library: string) -> string {
	for pair in GRAMMAR_REPOS {
		if pair[0] == library {
			return pair[1]
		}
	}
	return fmt.tprintf("https://github.com/tree-sitter/%s", library)
}

// syntax.install-grammar for the focused Buffer's language.
grammar_install_focused :: proc(e: ^Editor) -> bool {
	b := model.focused_buffer(&e.model)
	if b == nil || len(b.language) == 0 {
		log_message(e, "grammar: this buffer has no language")
		return false
	}
	return grammar_install(e, b.language)
}

grammar_install :: proc(e: ^Editor, language: string) -> bool {
	g := &e.grammar
	if g.step != .Idle {
		log_message(e, fmt.tprintf("grammar: still installing %s", g.language))
		return false
	}
	library, dir, ok := syntax.grammar_of(&e.syntax, language)
	if !ok || len(dir) == 0 {
		log_message(e, fmt.tprintf("grammar: no grammar is registered for %s", language))
		return false
	}
	clone := filepath.join({os.temp_directory(context.temp_allocator) or_else ".", fmt.tprintf("volt-grammar-%s", library)}, context.temp_allocator) or_else ""
	_ = os.remove_all(clone)
	grammar_reset(e)
	g.language = strings.clone(language, e.model.allocator)
	g.library = strings.clone(library, e.model.allocator)
	g.dir = strings.clone(dir, e.model.allocator)
	g.clone = strings.clone(clone, e.model.allocator)
	if !grammar_launch(e, .Clone, "git", {"clone", "--depth", "1", grammar_repo(library), clone}, "") {
		return false
	}
	notify_simple(e, "grammar", .Info, fmt.tprintf("Installing %s grammar", language), grammar_repo(library), active = true, progress = true)
	return true
}

@(private)
grammar_launch :: proc(e: ^Editor, step: Grammar_Step, program: string, args: []string, cwd: string) -> bool {
	g := &e.grammar
	id, ok := process.launch(&e.processes, {program = program, args = args, cwd = cwd})
	if !ok {
		grammar_fail(e, fmt.tprintf("cannot run %s", program))
		return false
	}
	g.step = step
	g.process = id
	clear(&g.output)
	if g.output.allocator.procedure == nil {
		g.output.allocator = e.model.allocator
	}
	return true
}

// Per frame: advances the install when a step's process ends.
@(private)
grammar_install_poll :: proc(e: ^Editor) {
	g := &e.grammar
	if g.step == .Idle {
		return
	}
	if chunk, ok := process.drain(&e.processes, g.process, context.temp_allocator); ok && len(chunk) > 0 {
		append(&g.output, ..transmute([]u8)chunk)
	}
	_, exited, code, known := process.query(&e.processes, g.process)
	if !known || !exited {
		return
	}
	if code != 0 {
		label := "compile"
		#partial switch g.step {
		case .Clone:
			label = "git clone"
		case .Generate:
			label = "tree-sitter generate"
		}
		grammar_fail(e, fmt.tprintf("%s failed: %s", label, strings.trim_space(string(g.output[:]))))
		return
	}
	switch g.step {
	case .Idle:
	case .Clone, .Generate:
		grammar_compile(e)
	case .Compile:
		grammar_finish(e)
	}
}

@(private)
grammar_src_subdir :: proc(library: string) -> string {
	for pair in GRAMMAR_SRC {
		if pair[0] == library {
			return pair[1]
		}
	}
	return ""
}

@(private)
grammar_compile :: proc(e: ^Editor) {
	g := &e.grammar
	// Some repositories hold several grammars (`tree-sitter-markdown/tree-sitter-markdown`,
	// or typescript's `typescript/src` and `tsx/src`).
	root := g.clone
	src := ""
	if sub := grammar_src_subdir(g.library); len(sub) > 0 {
		src = filepath.join({g.clone, sub}, context.temp_allocator) or_else ""
	}
	if len(src) == 0 || !os.exists(filepath.join({src, "parser.c"}, context.temp_allocator) or_else "") {
		if nested := filepath.join({g.clone, g.library}, context.temp_allocator) or_else ""; os.exists(filepath.join({nested, "src", "parser.c"}, context.temp_allocator) or_else "") {
			root = nested
		}
		src = filepath.join({root, "src"}, context.temp_allocator) or_else ""
	} else {
		root = filepath.dir(src)
	}
	if !os.exists(filepath.join({src, "parser.c"}, context.temp_allocator) or_else "") {
		// Some repositories commit only `grammar.js`: generate the parser first.
		dir := grammar_generate_dir(g)
		if g.generated || len(dir) == 0 {
			grammar_fail(e, "the repository has no src/parser.c")
			return
		}
		cli, cli_ok := find_on_path("tree-sitter", context.temp_allocator)
		if !cli_ok {
			grammar_fail(e, "the repository has no src/parser.c and the tree-sitter CLI (tree-sitter generate) is not on PATH")
			return
		}
		g.generated = true
		grammar_launch(e, .Generate, cli, {"generate"}, dir)
		return
	}
	_ = os.make_directory_all(g.dir)
	out := treesitter.grammar_library_path(g.dir, g.library, context.temp_allocator)
	cxx := os.exists(filepath.join({src, "scanner.cc"}, context.temp_allocator) or_else "")
	scanners := make([dynamic]string, context.temp_allocator)
	for scanner in ([]string{"scanner.c", "scanner.cc"}) {
		if path := filepath.join({src, scanner}, context.temp_allocator) or_else ""; os.exists(path) {
			append(&scanners, path)
		}
	}
	compiler: string
	args: []string
	tool := ""
	if kind, program, vcvars := grammar_toolchain(e); kind != .Gnu {
		tool = "MSVC cl.exe" if kind == .Msvc else "MSVC cl.exe (vcvars64)"
		symbol := syntax.grammar_symbol_of(&e.syntax, g.language)
		msvc := grammar_msvc_args(src, out, symbol, scanners[:], context.temp_allocator)
		compiler, args = program, msvc
		if kind == .Msvc_Vcvars {
			// cl.exe needs the Visual Studio environment: a batch file sets it up and runs cl.
			script := filepath.join({g.clone, "volt_build.bat"}, context.temp_allocator) or_else ""
			if os.write_entire_file(script, transmute([]u8)grammar_msvc_script(vcvars, msvc, context.temp_allocator)) != nil {
				grammar_fail(e, "cannot write the Visual Studio build script")
				return
			}
			compiler, args = script, nil
		}
	} else {
		compiler = grammar_compiler(cxx)
		tool = compiler
		args = grammar_gnu_args(src, out, cxx, scanners[:], context.temp_allocator)
	}
	// The query goes in first: if compiling fails, the old library keeps working with it either way.
	query := filepath.join({root, "queries", "highlights.scm"}, context.temp_allocator) or_else ""
	if data, err := os.read_entire_file(query, context.temp_allocator); err == nil {
		target := treesitter.grammar_query_path(g.dir, g.library, context.temp_allocator)
		_ = os.make_directory_all(filepath.dir(target))
		_ = os.write_entire_file(target, data)
	}
	log_message(e, fmt.tprintf("grammar %s: compiling with %s", g.language, tool))
	grammar_launch(e, .Compile, compiler, args, root)
}

// Where `tree-sitter generate` runs: the directory of the grammar's `grammar.js` (the typescript
// sub-grammar dir, `<library>/`, or the repository root), else empty.
@(private)
grammar_generate_dir :: proc(g: ^Grammar_Install) -> string {
	candidates := make([dynamic]string, context.temp_allocator)
	if sub := grammar_src_subdir(g.library); len(sub) > 0 {
		append(&candidates, filepath.dir(filepath.join({g.clone, sub}, context.temp_allocator) or_else ""))
	}
	append(&candidates, filepath.join({g.clone, g.library}, context.temp_allocator) or_else "")
	append(&candidates, g.clone)
	for dir in candidates {
		if len(dir) > 0 && os.exists(filepath.join({dir, "grammar.js"}, context.temp_allocator) or_else "") {
			return dir
		}
	}
	return ""
}

// `gcc`/`clang` arguments: shared library `out` from `src/parser.c` and the scanner.
grammar_gnu_args :: proc(src, out: string, cxx: bool, scanners: []string, allocator := context.allocator) -> []string {
	args := make([dynamic]string, allocator)
	append(&args, "-O2", "-shared", "-fPIC", "-I", src)
	if !cxx {
		append(&args, "-std=c11")
	}
	append(&args, filepath.join({src, "parser.c"}, allocator) or_else "")
	append(&args, ..scanners)
	append(&args, "-o", out)
	return args[:]
}

// `cl.exe /nologo /LD /O2` arguments: the DLL `out` from `src/parser.c` and the scanner. C++
// scanners (`.cc`) need `/Tp`, which cl does not infer from the extension. Old grammars lack
// `__declspec(dllexport)`, so the language function is exported explicitly.
grammar_msvc_args :: proc(src, out, symbol: string, scanners: []string, allocator := context.allocator) -> []string {
	native :: proc(path: string, allo := context.allocator) -> string {
		replaced, _ := strings.replace_all(path, "/", "\\", allo)
		return replaced
	}
	args := make([dynamic]string, allocator)
	append(&args, "/nologo", "/LD", "/O2")
	append(&args, strings.concatenate({"/I", native(src, allocator)}, allocator))
	append(&args, native(filepath.join({src, "parser.c"}, allocator) or_else "", allocator))
	for scanner in scanners {
		if strings.has_suffix(scanner, ".cc") {
			append(&args, strings.concatenate({"/Tp", native(scanner, allocator)}, allocator))
		} else {
			append(&args, native(scanner, allocator))
		}
	}
	append(&args, strings.concatenate({"/Fe", native(out, allocator)}, allocator))
	append(&args, "/link")
	if len(symbol) > 0 {
		append(&args, strings.concatenate({"/EXPORT:", symbol}, allocator))
	}
	return args[:]
}

// Batch file that loads the Visual Studio environment (`vcvars`) and runs `cl` with `args`.
grammar_msvc_script :: proc(vcvars: string, args: []string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, "@echo off\r\n")
	fmt.sbprintf(&b, "call \"%s\" >nul\r\nif errorlevel 1 exit /b 1\r\ncl", vcvars)
	for arg in args {
		fmt.sbprintf(&b, " \"%s\"", arg)
	}
	strings.write_string(&b, "\r\nexit /b %errorlevel%\r\n")
	return strings.to_string(b)
}

Grammar_Toolchain :: enum {
	// gcc / clang (or `CC`).
	Gnu,
	// `cl.exe` already runs (PATH).
	Msvc,
	// `cl.exe` after `vcvars64.bat`.
	Msvc_Vcvars,
}

// Windows: MSVC when `cl.exe` is on PATH or vswhere finds Visual Studio's C++ tools and `CC` is
// not set; otherwise gcc/clang. Other systems always use the GNU-style compilers.
@(private)
grammar_toolchain :: proc(e: ^Editor) -> (kind: Grammar_Toolchain, program, vcvars: string) {
	when ODIN_OS != .Windows {
		return .Gnu, "", ""
	} else {
		if value, found := os.lookup_env("CC", context.temp_allocator); found && len(value) > 0 {
			return .Gnu, "", ""
		}
		m := &e.grammar.msvc
		if !m.probed {
			m.probed = true
			if cl, ok := find_on_path("cl", e.model.allocator); ok {
				m.cl = cl
			} else {
				m.vcvars = grammar_find_vcvars(e.model.allocator)
			}
		}
		if len(m.cl) > 0 {
			return .Msvc, m.cl, ""
		}
		if len(m.vcvars) > 0 {
			return .Msvc_Vcvars, "", m.vcvars
		}
		return .Gnu, "", ""
	}
}

// `vcvars64.bat` of the newest Visual Studio that has the C++ tools, else empty.
@(private)
grammar_find_vcvars :: proc(allocator := context.allocator) -> string {
	files, _ := os.lookup_env("ProgramFiles(x86)", context.temp_allocator)
	if len(files) == 0 {
		return strings.clone("", allocator)
	}
	vswhere := filepath.join({files, "Microsoft Visual Studio", "Installer", "vswhere.exe"}, context.temp_allocator) or_else ""
	if !os.exists(vswhere) {
		return strings.clone("", allocator)
	}
	text, code, ok := process.capture(vswhere, {"-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64", "-property", "installationPath"}, allocator = context.temp_allocator)
	if !ok || code != 0 {
		return strings.clone("", allocator)
	}
	install := strings.trim_space(text)
	if newline := strings.index_byte(install, '\n'); newline >= 0 {
		install = strings.trim_space(install[:newline])
	}
	if len(install) == 0 {
		return strings.clone("", allocator)
	}
	bat := filepath.join({install, "VC", "Auxiliary", "Build", "vcvars64.bat"}, context.temp_allocator) or_else ""
	if !os.exists(bat) {
		return strings.clone("", allocator)
	}
	return strings.clone(bat, allocator)
}

// `CC` (or `CXX` for C++ scanners), else gcc/g++, else clang/clang++.
@(private)
grammar_compiler :: proc(cxx: bool) -> string {
	if value, found := os.lookup_env("CXX" if cxx else "CC", context.temp_allocator); found && len(value) > 0 {
		return value
	}
	gnu := "g++" if cxx else "gcc"
	if path, ok := find_on_path(gnu, context.temp_allocator); ok {
		return path
	}
	return "clang++" if cxx else "clang"
}

@(private)
grammar_finish :: proc(e: ^Editor) {
	g := &e.grammar
	language := strings.clone(g.language, context.temp_allocator)
	syntax.reload_language(&e.syntax, language)
	for &w in e.model.window.workspaces {
		for &b in w.buffers {
			if b.language == language {
				b.highlight_active = false
				b.highlight_gen = max(u64)
			}
		}
	}
	_ = os.remove_all(g.clone)
	// cl.exe leaves an import library and export file next to the DLL.
	stem := strings.trim_suffix(treesitter.grammar_library_path(g.dir, g.library, context.temp_allocator), treesitter.LIBRARY_SUFFIX)
	for extra in ([]string{".lib", ".exp"}) {
		if path := strings.concatenate({stem, extra}, context.temp_allocator); os.exists(path) {
			_ = os.remove(path)
		}
	}
	query := "its own highlights.scm" if os.exists(treesitter.grammar_query_path(g.dir, g.library, context.temp_allocator)) else "the built-in query"
	notify_simple(e, "grammar", .Success, fmt.tprintf("%s grammar installed", language), fmt.tprintf("Highlighting with %s", query))
	notify_simple(e, fmt.tprintf("syntax.%s", language), .Success, fmt.tprintf("Tree-sitter: %s", language), "installed")
	grammar_reset(e)
	grammar_next(e)
}

@(private)
grammar_fail :: proc(e: ^Editor, reason: string) {
	g := &e.grammar
	log_message(e, fmt.tprintf("grammar %s: %s", g.language, reason))
	notify_simple(e, "grammar", .Error, fmt.tprintf("%s grammar not installed", g.language), reason)
	if len(g.clone) > 0 {
		_ = os.remove_all(g.clone)
	}
	grammar_reset(e)
	grammar_next(e)
}

@(private)
grammar_reset :: proc(e: ^Editor) {
	g := &e.grammar
	delete(g.language, e.model.allocator)
	delete(g.library, e.model.allocator)
	delete(g.dir, e.model.allocator)
	delete(g.clone, e.model.allocator)
	output := g.output
	clear(&output)
	msvc := g.msvc
	g^ = {
		output = output,
		msvc   = msvc,
	}
}

@(private)
grammar_destroy :: proc(e: ^Editor) {
	grammar_reset(e)
	delete(e.grammar.output)
	delete(e.grammar.msvc.cl, e.model.allocator)
	delete(e.grammar.msvc.vcvars, e.model.allocator)
	for language in e.grammar_queue {
		delete(language, e.model.allocator)
	}
	delete(e.grammar_queue)
}

// Picker rows: every registered language, installed grammars marked with a check.
@(private)
fill_grammar_rows :: proc(e: ^Editor) {
	for id in syntax.language_ids(&e.syntax) {
		installed := grammar_installed(e, id)
		label := picker_own_printf(e, "%s %s%s", GRAMMAR_INSTALLED_ICON if installed else GRAMMAR_MISSING_ICON, id, "  (installed: enter updates)" if installed else "")
		append(&e.picker.items, Picker_Row{label = label, path = picker_own(e, id)})
	}
}

@(private)
grammar_installed :: proc(e: ^Editor, language: string) -> bool {
	library, dir, ok := syntax.grammar_of(&e.syntax, language)
	return ok && len(dir) > 0 && os.exists(treesitter.grammar_library_path(dir, library, context.temp_allocator))
}

// syntax.update-grammars: fetches and rebuilds every installed grammar, one after another
// (Rust `treesitter.recompile-installed` only rebuilt the sources it already had).
grammar_update_installed :: proc(e: ^Editor) -> bool {
	count := 0
	for id in syntax.language_ids(&e.syntax) {
		if grammar_installed(e, id) {
			append(&e.grammar_queue, strings.clone(id, e.model.allocator))
			count += 1
		}
	}
	if count == 0 {
		log_message(e, "grammar: no installed grammars to update")
		return false
	}
	if e.grammar.step == .Idle {
		grammar_next(e)
	}
	return true
}

// Starts the next queued install, if any and none is running.
@(private)
grammar_next :: proc(e: ^Editor) {
	for e.grammar.step == .Idle && len(e.grammar_queue) > 0 {
		language := e.grammar_queue[0]
		ordered_remove(&e.grammar_queue, 0)
		defer delete(language, e.model.allocator)
		grammar_install(e, language)
	}
}

@(private)
GRAMMAR_INSTALLED_ICON :: "\uf00c"
@(private)
GRAMMAR_MISSING_ICON :: "\uf067"
