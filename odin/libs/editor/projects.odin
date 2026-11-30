package editor

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:thread"
import "clients:jsonrpc"
import "libs:model"
import "libs:settings"

// Project discovery: git repositories and git worktrees under the project roots (config
// `[workspace] roots` / `depth`, default `P:\`, `W:\` and the home directory, 4 levels). The result
// is kept in `projects.json` in the state dir, in the same format the Rust editor writes, so both
// editors share one list: what either has found shows at once, and a background rescan refreshes
// it. `workspace.switch` lists the open Workspaces, then every known project; `workspace.new`
// lists the projects.

PROJECTS_FILE :: "projects.json"

Project_Kind :: enum {
	Git,
	Worktree,
}

Project :: struct {
	// All owned (by the scan or the Editor, see Project_Scan).
	name:            string,
	root:            string, // normalized (forward slashes)
	kind:            Project_Kind,
	repository_name: string,
	repository_root: string,
}

Project_Root :: struct {
	path:  string,
	depth: int,
}

Project_Scan :: struct {
	// Known projects (Editor allocator), shown immediately.
	cached:  [dynamic]Project,
	loaded:  bool,
	// Background scan (heap memory): `done` flips when `found` is complete.
	worker:  ^thread.Thread,
	done:    bool,
	found:   [dynamic]Project,
	roots:   []Project_Root,
}

@(private)
projects_path :: proc(allocator := context.allocator) -> string {
	dir := settings.volt_state_dir(context.temp_allocator)
	if len(dir) == 0 {
		return ""
	}
	return filepath.join({dir, PROJECTS_FILE}, allocator) or_else ""
}

// Known projects; the first call loads the saved list and starts a rescan.
@(private)
known_projects :: proc(e: ^Editor) -> []Project {
	ps := &e.projects
	if !ps.loaded {
		ps.loaded = true
		ps.cached.allocator = e.model.allocator
		load_projects(e)
	}
	if ps.worker == nil {
		project_scan_start(e)
	}
	return ps.cached[:]
}

@(private)
load_projects :: proc(e: ^Editor) {
	data, err := os.read_entire_file(projects_path(context.temp_allocator), context.temp_allocator)
	if err != nil {
		return
	}
	value, parse_err := json.parse(data, allocator = context.temp_allocator)
	if parse_err != nil {
		return
	}
	root, _ := value.(json.Object)
	list, _ := root["projects"].(json.Array)
	for item in list {
		obj, ok := item.(json.Object)
		if !ok {
			continue
		}
		get :: proc(obj: json.Object, key: string) -> string {
			s, _ := obj[key].(json.String)
			return string(s)
		}
		path := get(obj, "root")
		if len(path) == 0 || strings.contains(path, "$RECYCLE.BIN") {
			continue
		}
		append(
			&e.projects.cached,
			Project {
				name = strings.clone(get(obj, "name"), e.model.allocator),
				root = model.normalize_path(path, e.model.allocator),
				kind = .Worktree if get(obj, "kind") == "git_worktree" else .Git,
				repository_name = strings.clone(get(obj, "repository_name"), e.model.allocator),
				repository_root = model.normalize_path(get(obj, "repository_root"), e.model.allocator),
			},
		)
	}
}

// The configured roots (or the defaults).
@(private)
project_roots_list :: proc(e: ^Editor, allocator: runtime.Allocator) -> []Project_Root {
	depth := e.project_depth if e.project_depth > 0 else 4
	roots := make([dynamic]Project_Root, allocator)
	for root in e.project_roots {
		append(&roots, Project_Root{strings.clone(root, allocator), depth})
	}
	return roots[:]
}

@(private)
project_scan_start :: proc(e: ^Editor) {
	ps := &e.projects
	heap := runtime.heap_allocator()
	ps.roots = project_roots_list(e, heap)
	ps.found = make([dynamic]Project, heap)
	sync.atomic_store(&ps.done, false)
	ps.worker = thread.create_and_start_with_poly_data(ps, proc(ps: ^Project_Scan) {
		context.allocator = runtime.heap_allocator()
		for root in ps.roots {
			discover_projects(root.path, 0, root.depth, &ps.found)
		}
		slice.sort_by(ps.found[:], proc(a, b: Project) -> bool {
			la := strings.to_lower(a.name, context.temp_allocator)
			lb := strings.to_lower(b.name, context.temp_allocator)
			return la < lb if la != lb else a.root < b.root
		})
		sync.atomic_store(&ps.done, true)
	})
}

// Walks `dir` (scan thread; heap allocations). A directory with a `.git` directory is a repository,
// one with a `.git` file a worktree; neither is descended into.
@(private)
discover_projects :: proc(dir: string, depth, max_depth: int, found: ^[dynamic]Project) {
	normalized := model.normalize_path(dir, context.temp_allocator)
	marker := join_path(normalized, ".git")
	if info, err := os.stat(marker, context.temp_allocator); err == nil {
		name := path_base(strings.trim_right(normalized, "/"))
		p := Project{name = strings.clone(name), root = strings.clone(normalized)}
		if info.type == .Directory {
			p.repository_name = strings.clone(name)
			p.repository_root = strings.clone(normalized)
		} else {
			p.kind = .Worktree
			repo := worktree_repository_root(normalized, marker)
			if len(repo) == 0 {
				repo = normalized
			}
			p.repository_root = strings.clone(repo)
			p.repository_name = strings.clone(path_base(strings.trim_right(repo, "/")))
		}
		append(found, p)
		return
	}
	if depth >= max_depth {
		return
	}
	infos, err := os.read_all_directory_by_path(normalized, context.temp_allocator)
	if err != nil {
		return
	}
	for info in infos {
		if info.type != .Directory || skip_project_dir(info.name) {
			continue
		}
		discover_projects(join_path(normalized, info.name), depth + 1, max_depth, found)
	}
}

// A worktree's `.git` file names its git dir (`gitdir: <repo>/.git/worktrees/<name>`); that dir's
// `commondir` leads to the repository's `.git`, whose parent is the repository root.
@(private)
worktree_repository_root :: proc(root, marker: string) -> string {
	data, err := os.read_entire_file(marker, context.temp_allocator)
	if err != nil {
		return ""
	}
	gitdir := strings.trim_space(strings.trim_prefix(strings.trim_space(string(data)), "gitdir:"))
	if !filepath.is_abs(gitdir) {
		gitdir = join_path(root, gitdir)
	}
	common := gitdir
	if c, read_err := os.read_entire_file(join_path(gitdir, "commondir"), context.temp_allocator); read_err == nil {
		rel := strings.trim_space(string(c))
		common = rel if filepath.is_abs(rel) else join_path(gitdir, rel)
	}
	common = model.normalize_path(filepath.clean(common, context.temp_allocator) or_else common, context.temp_allocator)
	common = strings.trim_right(common, "/")
	if strings.has_suffix(common, "/.git") {
		return common[:len(common) - len("/.git")]
	}
	// A bare repository: the common dir is the repository.
	return common
}

// Per frame: adopts a finished scan, saves it and refreshes an open project picker.
@(private)
project_scan_poll :: proc(e: ^Editor) {
	ps := &e.projects
	if ps.worker == nil || !sync.atomic_load(&ps.done) {
		return
	}
	thread.join(ps.worker)
	thread.destroy(ps.worker)
	ps.worker = nil
	clear_projects(&ps.cached, e.model.allocator)
	for p in ps.found {
		append(&ps.cached, clone_project(p, e.model.allocator))
	}
	save_projects(e)
	free_scan(ps)
	if e.picker.open && (e.picker.source == .Projects || e.picker.source == .Workspaces) {
		picker_refill(e)
	}
}

// Writes `projects.json` (the Rust editor's format: version, fingerprint of roots, projects).
@(private)
save_projects :: proc(e: ^Editor) {
	path := projects_path(context.temp_allocator)
	if len(path) == 0 {
		return
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "{\n  \"version\": 1,\n  \"fingerprint\": {\n    \"roots\": [")
	for root, i in e.projects.roots {
		fmt.sbprintf(&b, "%s\n      [", "," if i > 0 else "")
		jsonrpc.write_quoted(&b, native_dir(root.path))
		fmt.sbprintf(&b, ", %d]", root.depth)
	}
	strings.write_string(&b, "\n    ]\n  },\n  \"projects\": [")
	for p, i in e.projects.cached {
		strings.write_string(&b, "," if i > 0 else "")
		strings.write_string(&b, "\n    {\"name\": ")
		jsonrpc.write_quoted(&b, p.name)
		strings.write_string(&b, ", \"root\": ")
		jsonrpc.write_quoted(&b, native_dir(p.root))
		fmt.sbprintf(&b, ", \"kind\": \"%s\", \"repository_name\": ", "git_worktree" if p.kind == .Worktree else "git")
		jsonrpc.write_quoted(&b, p.repository_name)
		strings.write_string(&b, ", \"repository_root\": ")
		jsonrpc.write_quoted(&b, native_dir(p.repository_root))
		strings.write_string(&b, "}")
	}
	strings.write_string(&b, "\n  ]\n}\n")
	_ = os.make_directory_all(filepath.dir(path))
	tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	if os.write_entire_file(tmp, transmute([]u8)strings.to_string(b)) == nil {
		_ = os.rename(tmp, path)
	}
}

// Windows paths as the Rust editor writes them (`P:\volt`, roots with a trailing `\`).
@(private)
native_dir :: proc(path: string) -> string {
	when ODIN_OS == .Windows {
		out, _ := strings.replace_all(path, "/", "\\", context.temp_allocator)
		if len(out) == 2 && out[1] == ':' {
			return strings.concatenate({out, "\\"}, context.temp_allocator)
		}
		return out
	} else {
		return path
	}
}

@(private)
clone_project :: proc(p: Project, allocator: runtime.Allocator) -> Project {
	return {
		name = strings.clone(p.name, allocator),
		root = strings.clone(p.root, allocator),
		kind = p.kind,
		repository_name = strings.clone(p.repository_name, allocator),
		repository_root = strings.clone(p.repository_root, allocator),
	}
}

@(private)
clear_projects :: proc(list: ^[dynamic]Project, allocator: runtime.Allocator) {
	for p in list {
		delete(p.name, allocator)
		delete(p.root, allocator)
		delete(p.repository_name, allocator)
		delete(p.repository_root, allocator)
	}
	clear(list)
}

@(private)
free_scan :: proc(ps: ^Project_Scan) {
	heap := runtime.heap_allocator()
	clear_projects(&ps.found, heap)
	delete(ps.found)
	for root in ps.roots {
		delete(root.path, heap)
	}
	delete(ps.roots, heap)
	ps.found = nil
	ps.roots = nil
}

@(private)
projects_destroy :: proc(e: ^Editor) {
	ps := &e.projects
	if ps.worker != nil {
		thread.join(ps.worker)
		thread.destroy(ps.worker)
		free_scan(ps)
	}
	clear_projects(&ps.cached, e.model.allocator)
	delete(ps.cached)
	ps^ = {}
}

// Picker detail for a project: kind and, for a worktree, its repository.
@(private)
project_label :: proc(e: ^Editor, p: Project, open: bool) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, p.name)
	strings.write_string(&b, "  ")
	if p.kind == .Worktree && p.repository_root != p.root {
		fmt.sbprintf(&b, "worktree of %s · ", p.repository_name)
	}
	strings.write_string(&b, native_dir(p.root))
	if open {
		strings.write_string(&b, " · open")
	}
	return picker_own(e, strings.to_string(b))
}

@(private)
workspace_open_for :: proc(e: ^Editor, root: string) -> (int, bool) {
	for &w, i in e.model.window.workspaces {
		if !w.is_default && len(w.root) > 0 && paths_equal(model.normalize_path(w.root, context.temp_allocator), root) {
			return i, true
		}
	}
	return -1, false
}

// workspace.new: every known project, open ones first.
@(private)
fill_project_rows :: proc(e: ^Editor) {
	projects := known_projects(e)
	for pass in 0 ..< 2 {
		for p in projects {
			_, open := workspace_open_for(e, p.root)
			if open != (pass == 0) {
				continue
			}
			label := project_label(e, p, open)
			append(&e.picker.items, Picker_Row{label = label, icon = SETI_FOLDER_GIT, path = picker_own(e, p.root), workspace = -1})
		}
	}
	if len(e.picker.items) == 0 && e.projects.worker != nil {
		append(&e.picker.items, Picker_Row{label = "(scanning for projects…)", line = -1, index = -1, workspace = -1})
	}
}

// workspace.switch: the open Workspaces, then every known project that is not open.
@(private)
fill_workspace_switch_rows :: proc(e: ^Editor) {
	for &w, i in e.model.window.workspaces {
		location := "default workspace" if w.is_default || len(w.root) == 0 else native_dir(w.root)
		label := picker_own(e, fmt.tprintf("%s  open · %s", w.name, location))
		append(&e.picker.items, Picker_Row{label = label, icon = SETI_FOLDER, workspace = i})
	}
	projects := known_projects(e)
	for p in projects {
		if _, open := workspace_open_for(e, p.root); open {
			continue
		}
		append(&e.picker.items, Picker_Row{label = project_label(e, p, false), icon = SETI_FOLDER_GIT, path = picker_own(e, p.root), workspace = -1})
	}
	if len(projects) == 0 && e.projects.worker != nil {
		append(&e.picker.items, Picker_Row{label = "(scanning for projects…)", line = -1, index = -1, workspace = -1})
	}
}
