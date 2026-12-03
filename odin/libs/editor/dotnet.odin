package editor

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "libs:buffer"
import "libs:input"
import "libs:model"
import "libs:process"

// NuGet package list/search via the `dotnet` CLI. Plain Scratch buffers — no section-tree host.

DOTNET_PACKAGES_NAME :: "*dotnet-packages*"
DOTNET_SEARCH_NAME :: "*dotnet-search*"

Dotnet_Row :: struct {
	id:      string,
	version: string,
	project: string,
}

Dotnet_State :: struct {
	rows:     [dynamic]Dotnet_Row,
	projects: [dynamic]string,
	query:    string,
}

dotnet_state_destroy :: proc(e: ^Editor) {
	dotnet_clear_rows(e)
	delete(e.dotnet.query, e.model.allocator)
	e.dotnet.query = ""
	delete(e.dotnet.rows)
	delete(e.dotnet.projects)
}

@(private)
dotnet_clear_rows :: proc(e: ^Editor) {
	for row in e.dotnet.rows {
		delete(row.id, e.model.allocator)
		delete(row.version, e.model.allocator)
		delete(row.project, e.model.allocator)
	}
	clear(&e.dotnet.rows)
	for p in e.dotnet.projects {
		delete(p, e.model.allocator)
	}
	clear(&e.dotnet.projects)
}

@(private)
dotnet_workspace_root :: proc(e: ^Editor) -> string {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.root) == 0 {
		return ""
	}
	return workspace.root
}

@(private)
dotnet_run :: proc(e: ^Editor, args: []string) -> (stdout: string, code: int, ok: bool) {
	root := dotnet_workspace_root(e)
	text, exit_code, ran := process.capture("dotnet", args, allocator = context.temp_allocator, cwd = root)
	return text, exit_code, ran
}

@(private)
dotnet_find_or_create :: proc(e: ^Editor, name: string) -> ^model.Buffer {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return nil
	}
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == name {
			return &b
		}
	}
	id := model.create_buffer(&e.model, workspace, name, .Scratch)
	return model.find_buffer(workspace, id)
}

@(private)
dotnet_fill_buffer :: proc(e: ^Editor, b: ^model.Buffer, lines: []string) {
	joined := strings.join(lines, "\n", context.temp_allocator)
	buffer.load(&b.text, joined)
	buffer.set_cursor(&b.text, 0)
}

dotnet_open :: proc(e: ^Editor) {
	b := dotnet_find_or_create(e, DOTNET_PACKAGES_NAME)
	if b == nil {
		log_message(e, "dotnet.open: no workspace")
		return
	}
	workspace := model.active_workspace(&e.model)
	model.focus_buffer(workspace, b.id)
	dotnet_refresh(e)
}

dotnet_refresh :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	if focused.name == DOTNET_SEARCH_NAME {
		dotnet_run_search(e, e.dotnet.query)
		return
	}
	if focused.name != DOTNET_PACKAGES_NAME {
		b := dotnet_find_or_create(e, DOTNET_PACKAGES_NAME)
		if b == nil {
			return
		}
		workspace := model.active_workspace(&e.model)
		model.focus_buffer(workspace, b.id)
		focused = b
	}
	text, code, ok := dotnet_run(e, {"package", "list", "--format", "json"})
	dotnet_clear_rows(e)
	lines := make([dynamic]string, context.temp_allocator)
	if !ok {
		append(&lines, "dotnet CLI unavailable (is `dotnet` on PATH?)")
		dotnet_fill_buffer(e, focused, lines[:])
		notify_simple(e, "dotnet", .Error, "dotnet", "CLI unavailable")
		return
	}
	if code != 0 {
		append(&lines, fmt.tprintf("dotnet package list failed (exit %d)", code))
		if first := first_nonempty_line(text); len(first) > 0 {
			append(&lines, first)
		}
		dotnet_fill_buffer(e, focused, lines[:])
		return
	}
	if !dotnet_parse_list(e, text, &lines) {
		append(&lines, "could not parse package list JSON")
		if first := first_nonempty_line(text); len(first) > 0 {
			append(&lines, first)
		}
	}
	if len(lines) == 0 {
		append(&lines, "No top-level NuGet packages found.")
		append(&lines, "Open a Project Workspace with a .csproj, then press g r.")
	}
	dotnet_fill_buffer(e, focused, lines[:])
}

@(private)
dotnet_parse_list :: proc(e: ^Editor, text: string, lines: ^[dynamic]string) -> bool {
	value, err := json.parse(transmute([]u8)text, allocator = context.temp_allocator, parse_integers = true)
	if err != nil {
		return false
	}
	root, is_obj := value.(json.Object)
	if !is_obj {
		return false
	}
	projects_val, ok := root["projects"]
	if !ok {
		return false
	}
	projects, is_arr := projects_val.(json.Array)
	if !is_arr {
		return false
	}
	for proj_val in projects {
		proj, is_proj := proj_val.(json.Object)
		if !is_proj {
			continue
		}
		path := json_string(proj, "path")
		if len(path) == 0 {
			path = "(project)"
		}
		append(&e.dotnet.projects, strings.clone(path, e.model.allocator))
		append(lines, path)
		frameworks_val, has_fw := proj["frameworks"]
		fw_arr: json.Array
		if has_fw {
			fw_arr, _ = frameworks_val.(json.Array)
		}
		any_pkg := false
		for fw_val in fw_arr {
			fw, is_fw := fw_val.(json.Object)
			if !is_fw {
				continue
			}
			pkgs_val, has_pkgs := fw["topLevelPackages"]
			if !has_pkgs {
				continue
			}
			pkgs, is_pkgs := pkgs_val.(json.Array)
			if !is_pkgs {
				continue
			}
			for pkg_val in pkgs {
				pkg, is_pkg := pkg_val.(json.Object)
				if !is_pkg {
					continue
				}
				id := json_string(pkg, "id")
				if len(id) == 0 {
					continue
				}
				ver := json_string(pkg, "resolvedVersion")
				if len(ver) == 0 {
					ver = json_string(pkg, "requestedVersion")
				}
				if len(ver) == 0 {
					ver = "?"
				}
				append(
					&e.dotnet.rows,
					Dotnet_Row {
						id = strings.clone(id, e.model.allocator),
						version = strings.clone(ver, e.model.allocator),
						project = strings.clone(path, e.model.allocator),
					},
				)
				append(lines, fmt.tprintf("  %s  %s", id, ver))
				any_pkg = true
			}
		}
		if !any_pkg {
			append(lines, "  (no top-level packages)")
		}
		append(lines, "")
	}
	return true
}

dotnet_search_prompt :: proc(e: ^Editor) {
	clear(&e.vim.search_input)
	e.vim.pending_kind = .Line_Prompt
	e.line_prompt = .Dotnet_Search
	delete(e.line_prompt_label, e.model.allocator)
	e.line_prompt_label = strings.clone("NuGet search: ", e.model.allocator)
}

@(private)
dotnet_run_search :: proc(e: ^Editor, query: string) {
	b := dotnet_find_or_create(e, DOTNET_SEARCH_NAME)
	if b == nil {
		return
	}
	workspace := model.active_workspace(&e.model)
	model.focus_buffer(workspace, b.id)
	delete(e.dotnet.query, e.model.allocator)
	e.dotnet.query = strings.clone(query, e.model.allocator)
	dotnet_clear_rows(e)
	lines := make([dynamic]string, context.temp_allocator)
	trimmed := strings.trim_space(query)
	if len(trimmed) == 0 {
		append(&lines, "Enter a search query (press s from *dotnet-packages*).")
		dotnet_fill_buffer(e, b, lines[:])
		return
	}
	text, code, ok := dotnet_run(e, {"package", "search", trimmed, "--format", "json"})
	if !ok {
		append(&lines, "dotnet CLI unavailable")
		dotnet_fill_buffer(e, b, lines[:])
		return
	}
	if code != 0 {
		append(&lines, fmt.tprintf("search failed (exit %d)", code))
		if first := first_nonempty_line(text); len(first) > 0 {
			append(&lines, first)
		}
		dotnet_fill_buffer(e, b, lines[:])
		return
	}
	append(&lines, fmt.tprintf("Search: %s", trimmed))
	append(&lines, "")
	if !dotnet_parse_search(e, text, &lines) {
		append(&lines, "could not parse search JSON")
	}
	if len(e.dotnet.rows) == 0 {
		append(&lines, "(no packages)")
	}
	dotnet_fill_buffer(e, b, lines[:])
}

@(private)
dotnet_parse_search :: proc(e: ^Editor, text: string, lines: ^[dynamic]string) -> bool {
	value, err := json.parse(transmute([]u8)text, allocator = context.temp_allocator, parse_integers = true)
	if err != nil {
		return false
	}
	root, is_obj := value.(json.Object)
	if !is_obj {
		return false
	}
	results_val, ok := root["searchResult"]
	if !ok {
		return false
	}
	results, is_arr := results_val.(json.Array)
	if !is_arr {
		return false
	}
	for src_val in results {
		src, is_src := src_val.(json.Object)
		if !is_src {
			continue
		}
		pkgs_val, has_pkgs := src["packages"]
		if !has_pkgs {
			continue
		}
		pkgs, is_pkgs := pkgs_val.(json.Array)
		if !is_pkgs {
			continue
		}
		for pkg_val in pkgs {
			pkg, is_pkg := pkg_val.(json.Object)
			if !is_pkg {
				continue
			}
			id := json_string(pkg, "id")
			if len(id) == 0 {
				continue
			}
			ver := json_string(pkg, "latestVersion")
			if len(ver) == 0 {
				ver = json_string(pkg, "version")
			}
			if len(ver) == 0 {
				ver = "?"
			}
			append(
				&e.dotnet.rows,
				Dotnet_Row {
					id = strings.clone(id, e.model.allocator),
					version = strings.clone(ver, e.model.allocator),
				},
			)
			append(lines, fmt.tprintf("%s  %s", id, ver))
		}
	}
	return true
}

@(private)
dotnet_row_under_cursor :: proc(e: ^Editor) -> (Dotnet_Row, bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || (focused.name != DOTNET_PACKAGES_NAME && focused.name != DOTNET_SEARCH_NAME) {
		return {}, false
	}
	line, _ := buffer.line_col(&focused.text, focused.text.cursor)
	// Packages buffer: project headers + indented package lines. Map package lines onto rows.
	if focused.name == DOTNET_PACKAGES_NAME {
		pkg_index := 0
		text := buffer.contents(&focused.text, context.temp_allocator)
		for raw, i in strings.split_lines(text, context.temp_allocator) {
			if i > line {
				break
			}
			if strings.has_prefix(raw, "  ") && !strings.has_prefix(raw, "  (") {
				if i == line {
					if pkg_index < len(e.dotnet.rows) {
						return e.dotnet.rows[pkg_index], true
					}
					return {}, false
				}
				pkg_index += 1
			}
		}
		return {}, false
	}
	// Search buffer: header lines then one row per package line starting after the blank.
	text := buffer.contents(&focused.text, context.temp_allocator)
	row_i := 0
	for raw, i in strings.split_lines(text, context.temp_allocator) {
		if i < 2 {
			continue
		}
		if len(strings.trim_space(raw)) == 0 || strings.has_prefix(raw, "(") {
			continue
		}
		if i == line {
			if row_i < len(e.dotnet.rows) {
				return e.dotnet.rows[row_i], true
			}
			return {}, false
		}
		row_i += 1
	}
	return {}, false
}

dotnet_add :: proc(e: ^Editor) {
	row, ok := dotnet_row_under_cursor(e)
	if !ok || len(row.id) == 0 {
		log_message(e, "dotnet.add: no package under cursor")
		return
	}
	dotnet_mutate(e, "add", row)
}

dotnet_update :: proc(e: ^Editor) {
	row, ok := dotnet_row_under_cursor(e)
	if !ok || len(row.id) == 0 {
		log_message(e, "dotnet.update: no package under cursor")
		return
	}
	dotnet_mutate(e, "update", row)
}

dotnet_delete :: proc(e: ^Editor) {
	row, ok := dotnet_row_under_cursor(e)
	if !ok || len(row.id) == 0 {
		log_message(e, "dotnet.delete: no package under cursor")
		return
	}
	dotnet_mutate(e, "remove", row)
}

dotnet_activate :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	if focused.name == DOTNET_SEARCH_NAME {
		dotnet_add(e)
		return
	}
	dotnet_update(e)
}

@(private)
dotnet_mutate :: proc(e: ^Editor, verb: string, row: Dotnet_Row) {
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "package", verb)
	project := row.project
	if len(project) == 0 {
		if len(e.dotnet.projects) == 1 {
			project = e.dotnet.projects[0]
		} else if len(e.dotnet.projects) > 1 {
			// Lean: first project; status tells the user which.
			project = e.dotnet.projects[0]
			notify_simple(e, "dotnet", .Info, "dotnet", fmt.tprintf("using %s", project))
		}
	}
	if len(project) > 0 {
		append(&args, "--project", project)
	}
	append(&args, row.id)
	_, code, ok := dotnet_run(e, args[:])
	if !ok {
		notify_simple(e, "dotnet", .Error, "dotnet", "CLI unavailable")
		return
	}
	if code != 0 {
		notify_simple(e, "dotnet", .Error, "dotnet", fmt.tprintf("%s %s failed (exit %d)", verb, row.id, code))
	} else {
		notify_simple(e, "dotnet", .Info, "dotnet", fmt.tprintf("%s %s", verb, row.id))
	}
	// After install from search, show packages list.
	if verb == "add" {
		dotnet_open(e)
		return
	}
	dotnet_refresh(e)
}

// Buffer-local keys for *dotnet-packages* / *dotnet-search* (avoids stealing vim motions globally).
dotnet_buffer_key :: proc(e: ^Editor, b: ^model.Buffer, chord: input.Chord) -> bool {
	if b.kind != .Scratch || (b.name != DOTNET_PACKAGES_NAME && b.name != DOTNET_SEARCH_NAME) {
		return false
	}
	if e.vim.mode != .Normal || chord.mods != {} {
		return false
	}
	// Pending `g` prefix for `g r`.
	if e.dotnet_prefix == 'g' {
		e.dotnet_prefix = 0
		if chord.key == 'r' {
			dotnet_refresh(e)
			return true
		}
		return false
	}
	switch chord.key {
	case 'g':
		e.dotnet_prefix = 'g'
		return true
	case 's':
		if b.name == DOTNET_PACKAGES_NAME {
			dotnet_search_prompt(e)
			return true
		}
	case 'a':
		dotnet_add(e)
		return true
	case 'u':
		if b.name == DOTNET_PACKAGES_NAME {
			dotnet_update(e)
			return true
		}
	case 'd':
		if b.name == DOTNET_PACKAGES_NAME {
			dotnet_delete(e)
			return true
		}
	case input.KEY_ENTER:
		dotnet_activate(e)
		return true
	}
	return false
}

@(private)
json_string :: proc(obj: json.Object, key: string) -> string {
	v, ok := obj[key]
	if !ok {
		return ""
	}
	s, is_str := v.(json.String)
	if !is_str {
		return ""
	}
	return s
}

@(private)
first_nonempty_line :: proc(text: string) -> string {
	for line in strings.split_lines(text, context.temp_allocator) {
		t := strings.trim_space(line)
		if len(t) > 0 {
			return t
		}
	}
	return ""
}
