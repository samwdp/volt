package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:time"
import "libs:buffer"
import "libs:input"
import "libs:model"
import "libs:settings"

// Workspace Issue Board: markdown Issues under the state dir's `issues/` folder.
// Plain Scratch buffer + commands — no hook bus, no section-tree host.

ISSUES_BOARD_NAME :: "*issues-board*"
ISSUES_STORE_NAME :: "issues"

// Shared one-line prompt kinds (vim Pending_Kind.Line_Prompt).
Line_Prompt_Kind :: enum {
	None,
	Issues_Create,
	Dotnet_Search,
	Db_Connect,
	Workspace_Clone_Url,
	Workspace_Clone_Bare,
}

Issue_Status :: enum {
	Open,
	Planning,
	In_Progress,
	Closed,
}

Issue :: struct {
	id:         string,
	title:      string,
	status:     Issue_Status,
	opened_at:  string,
	closed_at:  string,
	file_name:  string,
	body:       string,
}

Issues_State :: struct {
	// Issue ids parallel to selectable board rows (owned).
	board_ids:   [dynamic]string,
	show_closed: bool,
}

issues_state_destroy :: proc(e: ^Editor) {
	for id in e.issues.board_ids {
		delete(id, e.model.allocator)
	}
	delete(e.issues.board_ids)
}

@(private)
issues_store_dir :: proc(allocator := context.allocator) -> string {
	state := settings.volt_state_dir(context.temp_allocator)
	if len(state) == 0 {
		return ""
	}
	path, _ := filepath.join({state, ISSUES_STORE_NAME}, allocator)
	return path
}

@(private)
issues_ensure_store :: proc() -> (dir: string, ok: bool) {
	dir = issues_store_dir(context.temp_allocator)
	if len(dir) == 0 {
		return "", false
	}
	if os.exists(dir) {
		return dir, true
	}
	if err := os.make_directory_all(dir); err != nil {
		return "", false
	}
	return dir, true
}

@(private)
issue_status_label :: proc(s: Issue_Status) -> string {
	switch s {
	case .Open:
		return "Open"
	case .Planning:
		return "Planning"
	case .In_Progress:
		return "In Progress"
	case .Closed:
		return "Closed"
	}
	return "Open"
}

@(private)
issue_status_parse :: proc(raw: string) -> Issue_Status {
	switch strings.trim_space(raw) {
	case "Planning":
		return .Planning
	case "In Progress", "InProgress":
		return .In_Progress
	case "Closed":
		return .Closed
	}
	return .Open
}

@(private)
issues_utc_now :: proc(allocator := context.allocator) -> string {
	t := time.now()
	year, month, day := time.date(t)
	hour, minute, second := time.clock(t)
	return fmt.aprintf(
		"%04d-%02d-%02dT%02d:%02d:%02dZ",
		year,
		int(month),
		day,
		hour,
		minute,
		second,
		allocator = allocator,
	)
}

@(private)
issues_slugify :: proc(title: string, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	last_dash := true
	n := 0
	for r in title {
		if n >= 48 {
			break
		}
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			strings.write_rune(&b, r)
			last_dash = false
			n += 1
		} else if r >= 'A' && r <= 'Z' {
			strings.write_rune(&b, r + 32)
			last_dash = false
			n += 1
		} else if !last_dash {
			strings.write_rune(&b, '-')
			last_dash = true
			n += 1
		}
	}
	out := strings.to_string(b)
	for strings.has_suffix(out, "-") {
		out = out[:len(out) - 1]
	}
	return out
}

@(private)
issues_next_id :: proc(dir: string, allocator := context.allocator) -> string {
	max_n := 0
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err == nil {
		for info in infos {
			if info.type != .Regular || !strings.has_suffix(info.name, ".md") {
				continue
			}
			path, _ := filepath.join({dir, info.name}, context.temp_allocator)
			if issue, ok := issues_parse_file(path, info.name); ok {
				if n, n_ok := issues_id_number(issue.id); n_ok && n > max_n {
					max_n = n
				}
				issues_free(issue)
			}
		}
	}
	return fmt.aprintf("ISS-%03d", max_n + 1, allocator = allocator)
}

@(private)
issues_id_number :: proc(id: string) -> (int, bool) {
	rest := id
	if strings.has_prefix(rest, "ISS-") || strings.has_prefix(rest, "iss-") {
		rest = rest[4:]
	}
	return strconv.parse_int(rest)
}

@(private)
issues_free :: proc(issue: Issue) {
	delete(issue.id)
	delete(issue.title)
	delete(issue.opened_at)
	delete(issue.closed_at)
	delete(issue.file_name)
	delete(issue.body)
}

@(private)
issues_render :: proc(issue: Issue, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, "---\n")
	fmt.sbprintf(&b, "id: %s\n", issue.id)
	fmt.sbprintf(&b, "title: %s\n", issue.title)
	fmt.sbprintf(&b, "status: %s\n", issue_status_label(issue.status))
	fmt.sbprintf(&b, "opened_at: %s\n", issue.opened_at)
	if len(issue.closed_at) > 0 {
		fmt.sbprintf(&b, "closed_at: %s\n", issue.closed_at)
	} else {
		strings.write_string(&b, "closed_at:\n")
	}
	strings.write_string(&b, "code_references:\n  []\n---\n\n")
	strings.write_string(&b, issue.body)
	if len(issue.body) > 0 && !strings.has_suffix(issue.body, "\n") {
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

@(private)
issues_parse_file :: proc(path, file_name: string) -> (Issue, bool) {
	data, read_err := os.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return {}, false
	}
	text := string(data)
	trimmed := strings.trim_left_space(text)
	if !strings.has_prefix(trimmed, "---") {
		return {}, false
	}
	rest := trimmed[3:]
	end := strings.index(rest, "\n---")
	if end < 0 {
		return {}, false
	}
	front := rest[:end]
	body := strings.trim_left(rest[end + 4:], "\n")
	issue: Issue
	issue.file_name = strings.clone(file_name)
	issue.body = strings.clone(body)
	issue.status = .Open
	for raw in strings.split_lines(front, context.temp_allocator) {
		line := strings.trim_right_space(raw)
		if strings.has_prefix(line, "id:") {
			issue.id = strings.clone(strings.trim_space(line[3:]))
		} else if strings.has_prefix(line, "title:") {
			issue.title = strings.clone(strings.trim_space(line[6:]))
		} else if strings.has_prefix(line, "status:") {
			issue.status = issue_status_parse(line[7:])
		} else if strings.has_prefix(line, "opened_at:") {
			issue.opened_at = strings.clone(strings.trim_space(line[10:]))
		} else if strings.has_prefix(line, "closed_at:") {
			v := strings.trim_space(line[10:])
			if len(v) > 0 {
				issue.closed_at = strings.clone(v)
			}
		}
	}
	if len(issue.id) == 0 || len(issue.title) == 0 {
		issues_free(issue)
		return {}, false
	}
	return issue, true
}

@(private)
issues_list :: proc(allocator := context.allocator) -> []Issue {
	dir, ok := issues_ensure_store()
	out := make([dynamic]Issue, allocator)
	if !ok {
		return out[:]
	}
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		return out[:]
	}
	for info in infos {
		if info.type != .Regular || !strings.has_suffix(info.name, ".md") {
			continue
		}
		path, _ := filepath.join({dir, info.name}, context.temp_allocator)
		if issue, parsed := issues_parse_file(path, info.name); parsed {
			append(&out, issue)
		}
	}
	// Sort by id number ascending.
	for i in 0 ..< len(out) {
		for j in i + 1 ..< len(out) {
			ni, _ := issues_id_number(out[i].id)
			nj, _ := issues_id_number(out[j].id)
			if nj < ni {
				out[i], out[j] = out[j], out[i]
			}
		}
	}
	return out[:]
}

@(private)
issues_save :: proc(issue: Issue) -> bool {
	dir, ok := issues_ensure_store()
	if !ok {
		return false
	}
	path, _ := filepath.join({dir, issue.file_name}, context.temp_allocator)
	text := issues_render(issue, context.temp_allocator)
	return os.write_entire_file(path, transmute([]u8)text) == nil
}

@(private)
issues_find_or_create_board :: proc(e: ^Editor) -> ^model.Buffer {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return nil
	}
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == ISSUES_BOARD_NAME {
			return &b
		}
	}
	id := model.create_buffer(&e.model, workspace, ISSUES_BOARD_NAME, .Scratch)
	return model.find_buffer(workspace, id)
}

@(private)
issues_clear_board_ids :: proc(e: ^Editor) {
	for id in e.issues.board_ids {
		delete(id, e.model.allocator)
	}
	clear(&e.issues.board_ids)
}

issues_open_board :: proc(e: ^Editor) {
	b := issues_find_or_create_board(e)
	if b == nil {
		log_message(e, "issues.open-board: no workspace")
		return
	}
	workspace := model.active_workspace(&e.model)
	model.focus_buffer(workspace, b.id)
	issues_render_board(e, b)
}

@(private)
issues_render_board :: proc(e: ^Editor, b: ^model.Buffer) {
	issues_clear_board_ids(e)
	all := issues_list(context.temp_allocator)
	defer for issue in all {
		issues_free(issue)
	}
	lines := make([dynamic]string, context.temp_allocator)
	append(&lines, "Issue Board")
	append(&lines, "Space i c create · Space i s scan · Enter open")
	append(&lines, "")
	shown := 0
	for issue in all {
		if !e.issues.show_closed && issue.status == .Closed {
			continue
		}
		append(&lines, fmt.tprintf("%s  [%s]  %s", issue.id, issue_status_label(issue.status), issue.title))
		append(&e.issues.board_ids, strings.clone(issue.id, e.model.allocator))
		shown += 1
	}
	if shown == 0 {
		append(&lines, "No active Issues. Use issues.create or issues.scan.")
	}
	joined := strings.join(lines[:], "\n", context.temp_allocator)
	buffer.load(&b.text, joined)
	buffer.set_cursor(&b.text, 0)
}

issues_create_prompt :: proc(e: ^Editor) {
	if _, ok := issues_ensure_store(); !ok {
		log_message(e, "issues.create: no state dir (set VOLT_STATE_DIR)")
		return
	}
	clear(&e.vim.search_input)
	e.vim.pending_kind = .Line_Prompt
	e.line_prompt = .Issues_Create
	delete(e.line_prompt_label, e.model.allocator)
	e.line_prompt_label = strings.clone("Issue title: ", e.model.allocator)
}

@(private)
issues_create_submit :: proc(e: ^Editor, title: string) {
	trimmed := strings.trim_space(title)
	if len(trimmed) == 0 {
		log_message(e, "issues.create: title must not be empty")
		return
	}
	dir, ok := issues_ensure_store()
	if !ok {
		log_message(e, "issues.create: cannot create store")
		return
	}
	id := issues_next_id(dir, context.temp_allocator)
	slug := issues_slugify(trimmed, context.temp_allocator)
	file_name: string
	if len(slug) == 0 {
		file_name = fmt.tprintf("%s.md", id)
	} else {
		file_name = fmt.tprintf("%s-%s.md", id, slug)
	}
	issue := Issue {
		id        = strings.clone(id),
		title     = strings.clone(trimmed),
		status    = .Open,
		opened_at = issues_utc_now(),
		file_name = strings.clone(file_name),
	}
	defer issues_free(issue)
	if !issues_save(issue) {
		log_message(e, "issues.create: write failed")
		return
	}
	notify_simple(e, "issues", .Info, "issues", fmt.tprintf("created %s", id))
	issues_open_board(e)
}

issues_scan :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.root) == 0 {
		log_message(e, "issues.scan: open a Project Workspace first")
		return
	}
	dir, ok := issues_ensure_store()
	if !ok {
		log_message(e, "issues.scan: no state dir")
		return
	}
	created := 0
	issues_scan_dir(e, workspace.root, workspace.root, dir, &created, 0)
	notify_simple(e, "issues", .Info, "issues", fmt.tprintf("scan created %d issue(s)", created))
	if focused := model.focused_buffer(&e.model); focused != nil && focused.name == ISSUES_BOARD_NAME {
		issues_render_board(e, focused)
	} else if created > 0 {
		issues_open_board(e)
	}
}

@(private)
issues_scan_dir :: proc(e: ^Editor, root, dir: string, store: string, created: ^int, depth: int) {
	if depth > 6 || created^ >= 40 {
		return
	}
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		return
	}
	for info in infos {
		name := info.name
		if name == ".git" || name == "node_modules" || name == "target" || name == "build" || name == "issues" {
			continue
		}
		path, _ := filepath.join({dir, name}, context.temp_allocator)
		if info.type == .Directory {
			issues_scan_dir(e, root, path, store, created, depth + 1)
			continue
		}
		if info.type != .Regular {
			continue
		}
		if !issues_scan_ext(name) {
			continue
		}
		data, read_err := os.read_entire_file(path, context.temp_allocator)
		if read_err != nil {
			continue
		}
		rel, rel_err := filepath.rel(root, path, context.temp_allocator)
		if rel_err != nil {
			rel = path
		}
		for raw, line_i in strings.split_lines(string(data), context.temp_allocator) {
			marker, title, hit := issues_parse_todo_line(raw)
			if !hit {
				continue
			}
			full_title := fmt.tprintf("%s: %s (%s:%d)", marker, title, rel, line_i + 1)
			id := issues_next_id(store, context.temp_allocator)
			slug := issues_slugify(full_title, context.temp_allocator)
			file_name := fmt.tprintf("%s-%s.md", id, slug) if len(slug) > 0 else fmt.tprintf("%s.md", id)
			issue := Issue {
				id        = strings.clone(id),
				title     = strings.clone(full_title),
				status    = .Open,
				opened_at = issues_utc_now(),
				file_name = strings.clone(file_name),
				body      = strings.clone(fmt.tprintf("Captured from `%s` line %d.\n", rel, line_i + 1)),
			}
			if issues_save(issue) {
				created^ += 1
			}
			issues_free(issue)
			if created^ >= 40 {
				return
			}
		}
	}
}

@(private)
issues_scan_ext :: proc(name: string) -> bool {
	lower := strings.to_lower(name, context.temp_allocator)
	for ext in ([?]string{".odin", ".rs", ".go", ".ts", ".tsx", ".js", ".jsx", ".py", ".c", ".h", ".cpp", ".cs", ".md"}) {
		if strings.has_suffix(lower, ext) {
			return true
		}
	}
	return false
}

@(private)
issues_parse_todo_line :: proc(line: string) -> (marker, title: string, ok: bool) {
	trimmed := strings.trim_space(line)
	// Strip common line-comment prefixes.
	rest := trimmed
	for prefix in ([?]string{"//", "#", "--", ";"}) {
		if strings.has_prefix(rest, prefix) {
			rest = strings.trim_space(rest[len(prefix):])
			break
		}
	}
	marker = ""
	after: string
	if strings.has_prefix(rest, "TODO") {
		marker = "TODO"
		after = rest[4:]
	} else if strings.has_prefix(rest, "FIXME") {
		marker = "FIXME"
		after = rest[5:]
	} else {
		return "", "", false
	}
	after = strings.trim_left_space(after)
	if strings.has_prefix(after, ":") {
		after = strings.trim_left_space(after[1:])
	}
	title = after
	if len(title) == 0 {
		title = marker
	}
	return marker, title, true
}

issues_activate_line :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.name != ISSUES_BOARD_NAME {
		log_message(e, "issues.activate-line: focus *issues-board* first")
		return
	}
	line, _ := buffer.line_col(&focused.text, focused.text.cursor)
	row := line - 3 // header, help, blank
	if row < 0 || row >= len(e.issues.board_ids) {
		log_message(e, "issues.activate-line: no issue on this line")
		return
	}
	id := e.issues.board_ids[row]
	dir := issues_store_dir(context.temp_allocator)
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		return
	}
	for info in infos {
		if !strings.has_suffix(info.name, ".md") {
			continue
		}
		path, _ := filepath.join({dir, info.name}, context.temp_allocator)
		if issue, parsed := issues_parse_file(path, info.name); parsed {
			match := issue.id == id
			issues_free(issue)
			if match {
				_ = open_file(e, path)
				return
			}
		}
	}
	log_message(e, fmt.tprintf("issues: %s not found on disk", id))
}

issues_capture_focused :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .File || len(focused.path) == 0 {
		log_message(e, "issues.capture-focused: focus a file buffer")
		return
	}
	workspace := model.active_workspace(&e.model)
	root := ""
	if workspace != nil {
		root = workspace.root
	}
	dir, ok := issues_ensure_store()
	if !ok {
		log_message(e, "issues.capture-focused: no state dir")
		return
	}
	text := buffer.contents(&focused.text, context.temp_allocator)
	rel := focused.path
	if len(root) > 0 {
		if r, err := filepath.rel(root, focused.path, context.temp_allocator); err == nil {
			rel = r
		}
	}
	created := 0
	for raw, line_i in strings.split_lines(text, context.temp_allocator) {
		marker, title, hit := issues_parse_todo_line(raw)
		if !hit {
			continue
		}
		full_title := fmt.tprintf("%s: %s (%s:%d)", marker, title, rel, line_i + 1)
		id := issues_next_id(dir, context.temp_allocator)
		slug := issues_slugify(full_title, context.temp_allocator)
		file_name := fmt.tprintf("%s-%s.md", id, slug) if len(slug) > 0 else fmt.tprintf("%s.md", id)
		issue := Issue {
			id        = strings.clone(id),
			title     = strings.clone(full_title),
			status    = .Open,
			opened_at = issues_utc_now(),
			file_name = strings.clone(file_name),
			body      = strings.clone(fmt.tprintf("Captured from `%s` line %d.\n", rel, line_i + 1)),
		}
		if issues_save(issue) {
			created += 1
		}
		issues_free(issue)
	}
	notify_simple(e, "issues", .Info, "issues", fmt.tprintf("captured %d from focused file", created))
	if created > 0 {
		issues_open_board(e)
	}
}

// Lean stubs: place / jump-refs / open-from-ref remain command-reachable but only notify.
issues_place :: proc(e: ^Editor) {
	log_message(e, "issues.place: MVP — open the issue file and edit Code References there")
}

issues_jump_refs :: proc(e: ^Editor) {
	log_message(e, "issues.jump-refs: MVP — use issues.activate-line to open the issue file")
}

issues_open_from_ref :: proc(e: ^Editor) {
	log_message(e, "issues.open-from-ref: MVP — scan/create covers TODO capture for now")
}

line_prompt_commit :: proc(e: ^Editor) {
	text := string(e.vim.search_input[:])
	kind := e.line_prompt
	reset_vim_pending(e)
	e.line_prompt = .None
	delete(e.line_prompt_label, e.model.allocator)
	e.line_prompt_label = ""
	switch kind {
	case .Issues_Create:
		issues_create_submit(e, text)
	case .Dotnet_Search:
		dotnet_run_search(e, text)
	case .Db_Connect:
		db_connect_submit(e, text)
	case .Workspace_Clone_Url:
		workspace_clone_url_submit(e, text)
	case .Workspace_Clone_Bare:
		workspace_clone_bare_submit(e, text)
	case .None:
	}
}

// Enter on *issues-board* opens the Issue under the cursor.
issues_buffer_key :: proc(e: ^Editor, b: ^model.Buffer, chord: input.Chord) -> bool {
	if b.kind != .Scratch || b.name != ISSUES_BOARD_NAME {
		return false
	}
	if e.vim.mode != .Normal || chord.mods != {} {
		return false
	}
	if chord.key == input.KEY_ENTER {
		issues_activate_line(e)
		return true
	}
	return false
}
