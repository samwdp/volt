package editor

import "core:strings"
import "libs:model"
import "libs:process"

// Work that used to freeze the UI now runs in the background:
//   - `workspace.search` runs `rg --vimgrep` for the typed query (debounced) as an Owned Process
//     and replaces the rows when it finishes; falls back to `grep -R` when `rg` is missing.
//   - `workspace.new` shows the last project scan at once (cached on disk) while a thread rescans
//     the roots; the picker refreshes when the scan is done.

SEARCH_DEBOUNCE_MS :: u64(150)

Search_State :: struct {
	// Query waiting for its debounce (owned) and when it may start.
	query:         string,
	due_ms:        u64,
	scheduled:     bool,
	// Running search process and the query it answers (owned).
	process:       Owned_Process_Id,
	running:       bool,
	running_query: string,
	output:        [dynamic]u8,
	// Output of the last finished search and its query (owned).
	results:       string,
	results_query: string,
	// True when the finished results came from `rg --vimgrep` (path:line:col:text).
	results_rg:    bool,
	// True while the current launch is the rg attempt (fallback to grep on launch failure / empty).
	trying_rg:     bool,
}

// Called whenever the Search picker's query changes.
@(private)
search_schedule :: proc(e: ^Editor, query: string) {
	s := &e.search
	if query == s.query && s.scheduled {
		return
	}
	delete(s.query, e.model.allocator)
	s.query = strings.clone(query, e.model.allocator)
	s.due_ms = e.vim.clock_ms + SEARCH_DEBOUNCE_MS
	s.scheduled = len(strings.trim_space(query)) > 0 && query != s.results_query
}

// Per frame: starts a due search, collects output, refreshes the picker when one finishes.
@(private)
search_poll :: proc(e: ^Editor) {
	s := &e.search
	if s.running {
		if chunk, ok := process.drain_stdout(&e.processes, s.process, context.temp_allocator); ok && len(chunk) > 0 {
			append(&s.output, ..transmute([]u8)chunk)
		}
		// Rust `collect_search_output_stops_after_limit`: stop reading and kill once we have
		// enough lines. Leaving rg run to EOF on a one-letter query OOMs the UI thread.
		hit_limit := search_output_line_count(s.output[:]) >= SEARCH_MAX_ROWS
		if hit_limit && !owned_process_exited(e, s.process) {
			process.terminate(&e.processes, s.process)
		}
		if owned_process_exited(e, s.process) || hit_limit {
			if !hit_limit {
				if chunk, ok := process.drain_stdout(&e.processes, s.process, context.temp_allocator); ok && len(chunk) > 0 {
					append(&s.output, ..transmute([]u8)chunk)
				}
			}
			was_rg := s.trying_rg
			exit_ok := hit_limit ||
				owned_process_completed(e, s.process, 0) ||
				owned_process_completed(e, s.process, 1)
			// rg missing (launch succeeded but binary error) or empty with nonzero: try grep.
			if was_rg && !exit_ok && len(s.output) == 0 {
				s.running = false
				delete(s.running_query, e.model.allocator)
				query := strings.clone(s.query, e.model.allocator)
				s.running_query = query
				clear(&s.output)
				if search_launch_grep(e, query) {
					return
				}
				delete(s.running_query, e.model.allocator)
				s.running_query = ""
				return
			}
			s.running = false
			s.trying_rg = false
			delete(s.results, e.model.allocator)
			delete(s.results_query, e.model.allocator)
			s.results = strings.clone(search_output_trim_lines(s.output[:], SEARCH_MAX_ROWS), e.model.allocator)
			s.results_query = s.running_query
			s.results_rg = was_rg
			s.running_query = ""
			clear(&s.output)
			if e.picker.open && e.picker.source == .Search && e.picker.query == s.results_query {
				picker_refill(e)
			}
		}
	}
	if !s.scheduled || e.vim.clock_ms < s.due_ms {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.root) == 0 {
		s.scheduled = false
		return
	}
	if s.running {
		// A newer query supersedes the running one.
		process.terminate(&e.processes, s.process)
		s.running = false
		delete(s.running_query, e.model.allocator)
		s.running_query = ""
		clear(&s.output)
	}
	s.scheduled = false
	query := s.query
	if search_launch_rg(e, query) {
		return
	}
	_ = search_launch_grep(e, query)
}

@(private)
search_launch_rg :: proc(e: ^Editor, query: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	id, ok := process.launch(
		&e.processes,
		{
			program = "rg",
			args = []string{
				"--vimgrep",
				"--no-heading",
				"--color",
				"never",
				"--fixed-strings",
				"--ignore-case",
				"--max-count",
				"48",
				"--",
				query,
				".",
			},
			workspace = process.Workspace_Tag(int(workspace.id)),
			cwd = workspace.root,
		},
	)
	if !ok {
		return false
	}
	s := &e.search
	s.process = id
	s.running = true
	s.trying_rg = true
	s.running_query = strings.clone(query, e.model.allocator)
	if s.output.allocator.procedure == nil {
		s.output.allocator = e.model.allocator
	}
	return true
}

@(private)
search_launch_grep :: proc(e: ^Editor, query: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	id, ok := process.launch(
		&e.processes,
		{
			program = "grep",
			args = []string{
				"-R",
				"-n",
				"-F",
				"--binary-files=without-match",
				"--exclude-dir=.git",
				"-i",
				"-m",
				"48",
				"--",
				query,
				".",
			},
			workspace = process.Workspace_Tag(int(workspace.id)),
			cwd = workspace.root,
		},
	)
	if !ok {
		return false
	}
	s := &e.search
	s.process = id
	s.running = true
	s.trying_rg = false
	if len(s.running_query) == 0 {
		s.running_query = strings.clone(query, e.model.allocator)
	}
	if s.output.allocator.procedure == nil {
		s.output.allocator = e.model.allocator
	}
	return true
}

@(private)
search_destroy :: proc(e: ^Editor) {
	s := &e.search
	delete(s.query, e.model.allocator)
	delete(s.running_query, e.model.allocator)
	delete(s.results, e.model.allocator)
	delete(s.results_query, e.model.allocator)
	delete(s.output)
	s^ = {}
}

@(private)
search_output_line_count :: proc(bytes: []u8) -> int {
	n := 0
	for b in bytes {
		if b == '\n' {
			n += 1
		}
	}
	// No trailing newline still counts the last partial line.
	if len(bytes) > 0 && bytes[len(bytes) - 1] != '\n' {
		n += 1
	}
	return n
}

// First `limit` lines of `bytes` (no trailing partial beyond the limit).
@(private)
search_output_trim_lines :: proc(bytes: []u8, limit: int) -> string {
	if limit <= 0 || len(bytes) == 0 {
		return ""
	}
	n := 0
	for i in 0 ..< len(bytes) {
		if bytes[i] != '\n' {
			continue
		}
		n += 1
		if n >= limit {
			return string(bytes[:i + 1])
		}
	}
	return string(bytes)
}
