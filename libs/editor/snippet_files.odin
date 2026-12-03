package editor

import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "libs:buffer"
import "libs:model"
import "libs:settings"
import "libs:syntax"
import "libs:treesitter"
import "user:sdk"

// Snippet files (Rust `user/snippets.rs`, `.vsnip`). Each file is one Snippet Definition:
//
//     name: csharp-ctor
//     trigger: ctor
//     target: enclosing class_declaration      (optional; `next <kind>` or `enclosing <kind>`)
//     maybe classname:                          (zero or more `each` / `maybe` projections)
//       path: name
//       line: ${name}
//     body:
//     public ${classname}($0)
//
// Projections read the syntax tree around the cursor: `each` emits one line per match of `path`
// (node kinds or field names separated by `/`) under the target node, `maybe` at most one.
// `${id}` in the body is the projection's text; a body line holding only `${id}` disappears
// when the projection is empty. `$${i}` numbers new Insert Points after the body's own.
//
// Compared with Rust:
// - files are read at run time from `<odin>/snippets/<language>/` and from your own
//   `<state dir>/snippets/<language>/` (Rust read one directory fixed at compile time), and
//   edits are picked up within a second without a restart;
// - `target:` is optional, so plain text Snippets need no syntax tree; a `snippets/all/` folder
//   offers Snippets in every language;
// - the syntax tree is read once, when a Snippet is accepted (Rust flattened the whole tree on
//   every keystroke that offered Snippets);
// - the body is de-indented and every line after the first takes the cursor line's indent.

SNIPPET_SCAN_MS :: u64(1000)
// Folder whose Snippets apply to every language.
SNIPPET_ALL_LANGUAGES :: "all"

Snippet_Target_Relation :: enum {
	None,
	Next,
	Enclosing,
}

Snippet_Projection :: struct {
	each: bool,
	id:   string,
	path: string,
	line: string,
}

// One loaded `.vsnip` file. Strings are owned (e.model.allocator).
Snippet_File :: struct {
	name, trigger, language: string,
	relation:                Snippet_Target_Relation,
	target_kind:             string,
	projections:             [dynamic]Snippet_Projection,
	body:                    [dynamic]string,
	// Body with every projection empty, offered in completion previews (owned C strings).
	static_body:             cstring,
	c_name, c_trigger, c_language: cstring,
}

Snippet_Files :: struct {
	files:   [dynamic]Snippet_File,
	// The User Library's Snippets, and those merged with the files (`Editor.snippets` views it).
	library: []sdk.Snippet,
	merged:  [dynamic]sdk.Snippet,
	// Folders and file times last loaded, to notice edits.
	stamp:   u64,
	next_ms: u64,
}

// Registers the User Library's Snippet Definitions and loads the snippet files.
set_snippets :: proc(e: ^Editor, snippets: []sdk.Snippet) {
	e.snippet_files.library = snippets
	snippets_reload(e)
}

// Per frame: reloads the snippet files when one was added, removed or edited.
snippets_poll :: proc(e: ^Editor) {
	sf := &e.snippet_files
	if e.vim.clock_ms < sf.next_ms {
		return
	}
	sf.next_ms = e.vim.clock_ms + SNIPPET_SCAN_MS
	if snippet_dirs_stamp() != sf.stamp {
		snippets_reload(e)
	}
}

snippet_dirs :: proc(allocator := context.temp_allocator) -> [2]string {
	dirs: [2]string
	dirs[0] = settings.path_under_root({"snippets"}, allocator)
	if state := settings.volt_state_dir(context.temp_allocator); len(state) > 0 {
		dirs[1], _ = filepath.join({state, "snippets"}, allocator)
	}
	return dirs
}

// Sum of file count and modification times over the snippet folders: changes on any edit.
@(private)
snippet_dirs_stamp :: proc() -> u64 {
	stamp: u64
	for dir in snippet_dirs() {
		if len(dir) == 0 {
			continue
		}
		languages, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil {
			continue
		}
		for language in languages {
			if language.type != .Directory {
				continue
			}
			files, ferr := os.read_all_directory_by_path(language.fullpath, context.temp_allocator)
			if ferr != nil {
				continue
			}
			for f in files {
				if strings.has_suffix(f.name, ".vsnip") {
					stamp += 1 + u64(f.modification_time._nsec)
				}
			}
		}
	}
	return stamp
}

snippets_reload :: proc(e: ^Editor) {
	sf := &e.snippet_files
	snippets_free_files(e)
	sf.stamp = snippet_dirs_stamp()
	for dir in snippet_dirs() {
		if len(dir) == 0 {
			continue
		}
		languages, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil {
			continue
		}
		for language in languages {
			if language.type != .Directory {
				continue
			}
			files, ferr := os.read_all_directory_by_path(language.fullpath, context.temp_allocator)
			if ferr != nil {
				continue
			}
			lang := "" if language.name == SNIPPET_ALL_LANGUAGES else language.name
			for f in files {
				if !strings.has_suffix(f.name, ".vsnip") {
					continue
				}
				data, read_err := os.read_entire_file(f.fullpath, context.temp_allocator)
				if read_err != nil {
					continue
				}
				file, problem := parse_vsnip(e, string(data), lang)
				if len(problem) > 0 {
					log_message(e, strings.concatenate({"snippet ", f.fullpath, ": ", problem}, context.temp_allocator))
					continue
				}
				append(&sf.files, file)
			}
		}
	}
	clear(&sf.merged)
	append(&sf.merged, ..sf.library)
	for &f in sf.files {
		append(&sf.merged, sdk.Snippet{name = f.c_name, trigger = f.c_trigger, language = f.c_language, body = f.static_body})
	}
	e.snippets = sf.merged[:]
}

@(private)
snippets_free_files :: proc(e: ^Editor) {
	a := e.model.allocator
	for &f in e.snippet_files.files {
		delete(f.name, a)
		delete(f.trigger, a)
		delete(f.language, a)
		delete(f.target_kind, a)
		for p in f.projections {
			delete(p.id, a)
			delete(p.path, a)
			delete(p.line, a)
		}
		delete(f.projections)
		for line in f.body {
			delete(line, a)
		}
		delete(f.body)
		delete(f.static_body, a)
		delete(f.c_name, a)
		delete(f.c_trigger, a)
		delete(f.c_language, a)
	}
	clear(&e.snippet_files.files)
}

snippets_destroy :: proc(e: ^Editor) {
	snippets_free_files(e)
	delete(e.snippet_files.files)
	delete(e.snippet_files.merged)
}

// Parses one `.vsnip` file; `problem` names what is wrong when it cannot be used.
@(private)
parse_vsnip :: proc(e: ^Editor, source: string, language: string) -> (f: Snippet_File, problem: string) {
	a := e.model.allocator
	lines := strings.split_lines(source, context.temp_allocator)
	name, trigger, target, body_found := "", "", "", false
	projections := make([dynamic]Snippet_Projection, context.temp_allocator)
	body := make([dynamic]string, context.temp_allocator)
	i := 0
	for i < len(lines) {
		line := strings.trim_right(lines[i], "\r")
		i += 1
		trimmed := strings.trim_space(line)
		switch {
		case len(trimmed) == 0:
		case strings.has_prefix(line, "name:"):
			name = strings.trim_space(line[5:])
		case strings.has_prefix(line, "trigger:"):
			trigger = strings.trim_space(line[8:])
		case strings.has_prefix(line, "target:"):
			target = strings.trim_space(line[7:])
		case strings.has_prefix(line, "each ") || strings.has_prefix(line, "maybe "):
			each := strings.has_prefix(line, "each ")
			id := strings.trim_space(strings.trim_suffix(strings.trim_space(line[5 if each else 6:]), ":"))
			if len(id) == 0 {
				return {}, "a projection has no id"
			}
			p := Snippet_Projection{each = each, id = id}
			for i < len(lines) {
				field := strings.trim_right(lines[i], "\r")
				if len(field) == 0 || (field[0] != ' ' && field[0] != '\t') {
					break
				}
				i += 1
				ft := strings.trim_space(field)
				switch {
				case strings.has_prefix(ft, "path:"):
					p.path = strings.trim_space(ft[5:])
				case strings.has_prefix(ft, "line:"):
					p.line = strings.trim_space(ft[5:])
				case:
					return {}, strings.concatenate({"unexpected projection field: ", ft}, context.temp_allocator)
				}
			}
			if len(p.path) == 0 || len(p.line) == 0 {
				return {}, strings.concatenate({"projection ", id, " needs path: and line:"}, context.temp_allocator)
			}
			append(&projections, p)
		case trimmed == "body:":
			body_found = true
			for i < len(lines) {
				append(&body, strings.trim_right(lines[i], "\r"))
				i += 1
			}
			for len(body) > 0 && len(strings.trim_space(body[len(body) - 1])) == 0 {
				pop(&body)
			}
		case:
			return {}, strings.concatenate({"unexpected line: ", line}, context.temp_allocator)
		}
	}
	switch {
	case len(name) == 0:
		return {}, "missing name:"
	case len(trigger) == 0:
		return {}, "missing trigger:"
	case !body_found:
		return {}, "missing body:"
	}
	relation := Snippet_Target_Relation.None
	kind := ""
	if len(target) > 0 {
		parts := strings.fields(target, context.temp_allocator)
		if len(parts) != 2 || (parts[0] != "next" && parts[0] != "enclosing") {
			return {}, "target: must be `next <node kind>` or `enclosing <node kind>`"
		}
		relation = .Next if parts[0] == "next" else .Enclosing
		kind = parts[1]
	}
	// De-indent the body.
	indent := max(int)
	for line in body {
		if len(strings.trim_space(line)) == 0 {
			continue
		}
		indent = min(indent, len(line) - len(strings.trim_left_space(line)))
	}
	f = Snippet_File {
		name        = strings.clone(name, a),
		trigger     = strings.clone(trigger, a),
		language    = strings.clone(language, a),
		relation    = relation,
		target_kind = strings.clone(kind, a),
	}
	f.projections.allocator = a
	f.body.allocator = a
	for p in projections {
		append(&f.projections, Snippet_Projection{each = p.each, id = strings.clone(p.id, a), path = strings.clone(p.path, a), line = strings.clone(p.line, a)})
	}
	for line in body {
		cut := min(indent, len(line)) if indent != max(int) else 0
		append(&f.body, strings.clone(line[cut:], a))
	}
	f.static_body = strings.clone_to_cstring(render_snippet_body(&f, nil), a)
	f.c_name = strings.clone_to_cstring(f.name, a)
	f.c_trigger = strings.clone_to_cstring(f.trigger, a)
	f.c_language = strings.clone_to_cstring(f.language, a)
	return f, ""
}

// The text of Snippet `snippet` accepted at the cursor of `focused`: a file Snippet with a
// target fills its projections from the syntax tree, then every line after the first takes the
// cursor line's indent. Temp memory.
snippet_body_at_cursor :: proc(e: ^Editor, focused: ^model.Buffer, snippet: sdk.Snippet) -> string {
	body := string(snippet.body)
	for &f in e.snippet_files.files {
		if f.c_name != snippet.name || f.c_language != snippet.language {
			continue
		}
		if f.relation != .None {
			if filled, ok := snippet_fill_from_tree(e, focused, &f); ok {
				body = filled
			}
		}
		break
	}
	line_start := buffer.line_start(&focused.text, focused.text.cursor)
	indent_end := line_start
	for indent_end < focused.text.cursor && (buffer.byte_at(&focused.text, indent_end) == ' ' || buffer.byte_at(&focused.text, indent_end) == '\t') {
		indent_end += 1
	}
	indent, _ := buffer.text_slice(&focused.text, line_start, indent_end, context.temp_allocator)
	if len(indent) == 0 || !strings.contains_rune(body, '\n') {
		return body
	}
	out, _ := strings.replace_all(body, "\n", strings.concatenate({"\n", indent}, context.temp_allocator), context.temp_allocator)
	return out
}

@(private)
snippet_fill_from_tree :: proc(e: ^Editor, focused: ^model.Buffer, f: ^Snippet_File) -> (string, bool) {
	nodes := make([dynamic]treesitter.Node_Info, context.temp_allocator)
	if !syntax.structure(&e.syntax, document_key(e, focused), &nodes) {
		return "", false
	}
	text := buffer.contents(&focused.text, context.temp_allocator)
	cursor := focused.text.cursor
	cursor_line, _ := buffer.line_col(&focused.text, cursor)
	target := -1
	for n, i in nodes {
		if n.kind != f.target_kind {
			continue
		}
		switch f.relation {
		case .Next:
			line, _ := buffer.line_col(&focused.text, n.start)
			if line >= cursor_line && (target < 0 || n.start < nodes[target].start) {
				target = i
			}
		case .Enclosing:
			if n.start <= cursor && cursor < n.end && (target < 0 || n.end - n.start < nodes[target].end - nodes[target].start) {
				target = i
			}
		case .None:
		}
	}
	if target < 0 {
		return "", false
	}
	values := make([]string, len(f.projections), context.temp_allocator)
	next_point := max_insert_point(f.body[:]) + 1
	for p, pi in f.projections {
		captures := snippet_capture(nodes[:], text, nodes[target], p)
		field := p.path[strings.last_index_byte(p.path, '/') + 1:]
		lines := make([dynamic]string, context.temp_allocator)
		for capture in captures {
			rendered, _ := strings.replace_all(p.line, strings.concatenate({"${", field, "}"}, context.temp_allocator), capture, context.temp_allocator)
			for strings.contains(rendered, "$${i}") {
				rendered, _ = strings.replace(rendered, "$${i}", strings.concatenate({"$", strconv.write_int(make([]u8, 20, context.temp_allocator), i64(next_point), 10)}, context.temp_allocator), 1, context.temp_allocator)
				next_point += 1
			}
			append(&lines, rendered)
		}
		values[pi] = strings.join(lines[:], "\n", context.temp_allocator)
	}
	return render_snippet_body(f, values), true
}

// Matches of projection `p` under `target` (Rust `capture_each` / `capture_maybe`).
@(private)
snippet_capture :: proc(nodes: []treesitter.Node_Info, text: string, target: treesitter.Node_Info, p: Snippet_Projection) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	segments := strings.split(p.path, "/", context.temp_allocator)
	matches :: proc(n: treesitter.Node_Info, segment: string) -> bool {
		return n.kind == segment || n.field == segment
	}
	under :: proc(n, parent: treesitter.Node_Info, exclusive: bool) -> bool {
		inside := n.start >= parent.start && n.end <= parent.end
		return inside && !(exclusive && n.start == parent.start && n.end == parent.end)
	}
	if !p.each && p.path == "returns" {
		// The declared return type: a `returns` field, else the first `type` before the parameters.
		params_start := max(int)
		for n in nodes {
			if under(n, target, false) && n.kind == "parameter_list" {
				params_start = min(params_start, n.start)
			}
		}
		for n in nodes {
			if under(n, target, false) && (n.field == "returns" || n.field == "type" && n.start < params_start) {
				value := text[n.start:n.end]
				if strings.trim_space(value) != "void" && len(strings.trim_space(value)) > 0 {
					append(&out, value)
				}
				break
			}
		}
		return out[:]
	}
	for root in nodes {
		if !under(root, target, false) || !matches(root, segments[0]) {
			continue
		}
		current := root
		found := true
		for segment in segments[1:] {
			next_found := false
			for n in nodes {
				if under(n, target, false) && under(n, current, true) && matches(n, segment) {
					current = n
					next_found = true
					break
				}
			}
			if !next_found {
				found = false
				break
			}
		}
		if found {
			append(&out, text[current.start:current.end])
			if !p.each {
				break
			}
		}
	}
	return out[:]
}

// The body with projection `values` (nil: all empty) in place of their `${id}` holes; a line
// that is only a hole is dropped when its value is empty. Temp memory.
@(private)
render_snippet_body :: proc(f: ^Snippet_File, values: []string) -> string {
	out := make([dynamic]string, context.temp_allocator)
	for line in f.body {
		trimmed := strings.trim_space(line)
		sole := -1
		for p, i in f.projections {
			if trimmed == strings.concatenate({"${", p.id, "}"}, context.temp_allocator) {
				sole = i
			}
		}
		if sole >= 0 {
			value := values[sole] if values != nil else ""
			if len(value) == 0 {
				continue
			}
			lead := line[:len(line) - len(strings.trim_left_space(line))]
			for v in strings.split_lines(value, context.temp_allocator) {
				append(&out, strings.concatenate({lead, v}, context.temp_allocator))
			}
			continue
		}
		rendered := line
		for p, i in f.projections {
			value := values[i] if values != nil else ""
			rendered, _ = strings.replace_all(rendered, strings.concatenate({"${", p.id, "}"}, context.temp_allocator), value, context.temp_allocator)
		}
		append(&out, rendered)
	}
	return strings.join(out[:], "\n", context.temp_allocator)
}

// Highest explicit `$N` Insert Point in `body` (`${id}` holes and `$${i}` markers excluded).
@(private)
max_insert_point :: proc(body: []string) -> int {
	best := -1
	for line in body {
		for i := 0; i < len(line); i += 1 {
			if line[i] != '$' || i + 1 >= len(line) {
				continue
			}
			if line[i + 1] == '$' || line[i + 1] == '{' {
				i += 1
				continue
			}
			j := i + 1
			for j < len(line) && line[j] >= '0' && line[j] <= '9' {
				j += 1
			}
			if j > i + 1 {
				n, _ := strconv.parse_int(line[i + 1:j])
				best = max(best, n)
			}
		}
	}
	return best
}
