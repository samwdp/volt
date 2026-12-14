package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:model"

// C# / .NET launch prep: build the project, then point DAP at the entry DLL — never a `.cs` file.
// netcoredbg and sharpdbg fail at configurationDone when `program` is source (BAD_EXE_FORMAT).

Debug_Csharp_Project :: struct {
	path:          string, // absolute .csproj
	dir:           string,
	assembly_name: string, // from <AssemblyName>, else folder name / stem candidates
	output_type:   string, // Exe / WinExe / Library / …
	output_path:   string, // optional <OutputPath>
	is_exe:        bool,
}

debug_is_csharp_source :: proc(path: string) -> bool {
	ext := strings.to_lower(filepath.ext(path), context.temp_allocator)
	return ext == ".cs" || ext == ".csproj" || ext == ".fs" || ext == ".vb"
}

debug_is_dotnet_assembly :: proc(path: string) -> bool {
	ext := strings.to_lower(filepath.ext(path), context.temp_allocator)
	return ext == ".dll" || ext == ".exe"
}

debug_adapter_is_dotnet :: proc(adapter_id: string) -> bool {
	return strings.equal_fold(adapter_id, "netcoredbg") || strings.equal_fold(adapter_id, "sharpdbg")
}

// Rewrites `config` so launch uses a built assembly. Compiles when needed.
debug_prepare_csharp_launch :: proc(e: ^Editor, config: ^Debug_Configuration) -> bool {
	if debug_is_dotnet_assembly(config.program) {
		return true
	}
	workspace := model.active_workspace(&e.model)
	root := ""
	if workspace != nil {
		root = workspace.root
	}
	project, found := debug_find_csharp_project(config.program, root)
	if !found {
		log_message(e, "debug: no .csproj near the focused file (needed to build a DLL for netcoredbg/sharpdbg)")
		notify_simple(e, "debug", .Error, "Debugger", "Open a C# project file or set program to a built .dll")
		return false
	}
	if len(config.cwd) == 0 {
		config.cwd = strings.clone(root if len(root) > 0 else project.dir, context.temp_allocator)
	}
	if len(config.compile_command) == 0 {
		config.compile_command = debug_csharp_build_command(project.path, root, context.temp_allocator)
	}
	if len(config.compile_command) > 0 {
		if !debug_run_compile(e, config.compile_command, config.cwd) {
			return false
		}
		// compile_command consumed; avoid a second build in debug_start_configuration.
		config.compile_command = ""
	}
	dll, ok := debug_find_csharp_assembly(project)
	if !ok {
		log_message(
			e,
			fmt.tprintf(
				"debug: no entry DLL under %s\\bin after build (expected %s.dll)",
				project.dir,
				debug_csharp_assembly_stem(project),
			),
		)
		notify_simple(
			e,
			"debug",
			.Error,
			"Debugger",
			"Build produced no entry DLL — set program to bin/Debug/<tfm>/<name>.dll",
		)
		return false
	}
	config.program = dll
	if len(config.name) == 0 || debug_is_csharp_source(config.name) || config.name == "netcoredbg" || config.name == "sharpdbg" {
		config.name = filepath.base(dll)
	}
	if len(config.adapter_id) == 0 {
		// Prefer sharpdbg when on PATH (higher catalog preference); else netcoredbg.
		if launch := debug_resolve_adapter_id("sharpdbg"); launch.ok {
			config.adapter_id = "sharpdbg"
		} else {
			config.adapter_id = "netcoredbg"
		}
	}
	return true
}

@(private)
debug_csharp_build_command :: proc(project_path, workspace_root: string, allocator := context.allocator) -> string {
	if len(workspace_root) > 0 {
		if rel, err := filepath.rel(workspace_root, project_path, context.temp_allocator); err == nil {
			cleaned := strings.trim_left(rel, "./\\")
			if len(cleaned) == 0 || cleaned == filepath.base(project_path) {
				// Project file lives in the workspace root.
				return strings.clone("dotnet build", allocator)
			}
			return fmt.aprintf("dotnet build %s", cleaned, allocator = allocator)
		}
	}
	return fmt.aprintf("dotnet build %s", project_path, allocator = allocator)
}

@(private)
debug_csharp_assembly_stem :: proc(project: Debug_Csharp_Project) -> string {
	if len(project.assembly_name) > 0 {
		return project.assembly_name
	}
	return strings.trim_suffix(filepath.base(project.path), filepath.ext(project.path))
}

// Nearest .csproj walking from `hint` (file or project) toward `workspace_root`.
debug_find_csharp_project :: proc(hint, workspace_root: string) -> (Debug_Csharp_Project, bool) {
	start := hint
	if len(start) == 0 {
		start = workspace_root
	}
	if strings.has_suffix(strings.to_lower(start, context.temp_allocator), ".csproj") && os.exists(start) {
		return debug_parse_csharp_project(start), true
	}
	cur := start
	if !os.is_dir(cur) {
		cur = filepath.dir(cur)
	}
	for _ in 0 ..< 64 {
		if proj, ok := debug_unique_csproj_in_dir(cur); ok {
			return debug_parse_csharp_project(proj), true
		}
		parent := filepath.dir(cur)
		if parent == "" || parent == cur {
			break
		}
		if len(workspace_root) > 0 {
			norm_parent := model.normalize_path(parent, context.temp_allocator)
			norm_root := model.normalize_path(workspace_root, context.temp_allocator)
			if !strings.has_prefix(norm_parent, norm_root) && norm_parent != norm_root {
				break
			}
		}
		cur = parent
	}
	if len(workspace_root) > 0 {
		if proj, ok := debug_unique_csproj_in_dir(workspace_root); ok {
			return debug_parse_csharp_project(proj), true
		}
	}
	return {}, false
}

@(private)
debug_unique_csproj_in_dir :: proc(dir: string) -> (string, bool) {
	glob, _ := filepath.join({dir, "*.csproj"}, context.temp_allocator)
	found, err := filepath.glob(glob, context.temp_allocator)
	if err != nil || len(found) != 1 {
		return "", false
	}
	return found[0], true
}

@(private)
debug_parse_csharp_project :: proc(path: string) -> Debug_Csharp_Project {
	project := Debug_Csharp_Project {
		path = path,
		dir  = filepath.dir(path),
	}
	data, read_err := os.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return project
	}
	text := string(data)
	project.assembly_name = debug_csproj_tag(text, "AssemblyName")
	project.output_type = debug_csproj_tag(text, "OutputType")
	project.output_path = debug_csproj_tag(text, "OutputPath")
	ot := strings.to_lower(project.output_type, context.temp_allocator)
	project.is_exe = ot == "exe" || ot == "winexe" || len(project.output_type) == 0
	return project
}

@(private)
debug_csproj_tag :: proc(text, name: string) -> string {
	open := strings.concatenate({"<", name, ">"}, context.temp_allocator)
	close := strings.concatenate({"</", name, ">"}, context.temp_allocator)
	start := strings.index(text, open)
	if start < 0 {
		return ""
	}
	start += len(open)
	end := strings.index(text[start:], close)
	if end < 0 {
		return ""
	}
	return strings.trim_space(text[start:][:end])
}

// Candidate DLL basenames for an entry assembly (docs: AssemblyName, folder name, csproj stem).
@(private)
debug_csharp_dll_names :: proc(project: Debug_Csharp_Project, allocator := context.allocator) -> []string {
	names: [dynamic]string
	names.allocator = allocator
	stem := strings.trim_suffix(filepath.base(project.path), filepath.ext(project.path))
	folder := filepath.base(project.dir)
	if len(project.assembly_name) > 0 {
		append(&names, strings.concatenate({project.assembly_name, ".dll"}, allocator))
	}
	if len(folder) > 0 {
		append(&names, strings.concatenate({folder, ".dll"}, allocator))
	}
	if stem != folder {
		append(&names, strings.concatenate({stem, ".dll"}, allocator))
	}
	return names[:]
}

debug_find_csharp_assembly :: proc(project: Debug_Csharp_Project) -> (string, bool) {
	names := debug_csharp_dll_names(project, context.temp_allocator)
	roots: [dynamic]string
	roots.allocator = context.temp_allocator
	if len(project.output_path) > 0 {
		out := project.output_path
		if !filepath.is_abs(out) {
			out = filepath.join({project.dir, out}, context.temp_allocator) or_else out
		}
		append(&roots, out)
	}
	append(&roots, filepath.join({project.dir, "bin"}, context.temp_allocator) or_else "")
	matches: [dynamic]string
	matches.allocator = context.temp_allocator
	for root in roots {
		if len(root) == 0 || !os.exists(root) {
			continue
		}
		debug_collect_dlls(root, names, &matches)
	}
	if len(matches) == 0 {
		return "", false
	}
	// Prefer Debug over Release when both exist; otherwise first match.
	best := matches[0]
	best_score := debug_csharp_dll_score(best)
	for m in matches[1:] {
		score := debug_csharp_dll_score(m)
		if score > best_score {
			best = m
			best_score = score
		}
	}
	return best, true
}

@(private)
debug_csharp_dll_score :: proc(path: string) -> int {
	lower := strings.to_lower(path, context.temp_allocator)
	score := 0
	if strings.contains(lower, "\\debug\\") || strings.contains(lower, "/debug/") {
		score += 10
	}
	if strings.contains(lower, "\\release\\") || strings.contains(lower, "/release/") {
		score -= 5
	}
	return score
}

@(private)
debug_collect_dlls :: proc(dir: string, names: []string, out: ^[dynamic]string) {
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		return
	}
	for info in infos {
		path := filepath.join({dir, info.name}, context.temp_allocator) or_else ""
		if len(path) == 0 {
			continue
		}
		if info.type == .Directory {
			debug_collect_dlls(path, names, out)
			continue
		}
		base := info.name
		lower := strings.to_lower(base, context.temp_allocator)
		if strings.has_suffix(lower, ".refs.dll") || !strings.has_suffix(lower, ".dll") {
			continue
		}
		for name in names {
			if strings.equal_fold(base, name) {
				append(out, path)
				break
			}
		}
	}
}
