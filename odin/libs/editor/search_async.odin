package editor

import "core:strings"
import "libs:model"
import "libs:process"

// Work that used to freeze the UI now runs in the background:
//   - `workspace.search` runs `git grep` for the typed query (debounced) as an Owned Process and
//     replaces the rows when it finishes, instead of listing every line of the project.
//   - `workspace.new` shows the last project scan at once (cached on disk) while a thread rescans
//     the roots; the picker refreshes when the scan is done.

SEARCH_DEBOUNCE_MS :: u64(150)

Search_State :: struct {
	// Query waiting for its debounce (owned) and when it may start.
	query:         string,
	due_ms:        u64,
	scheduled:     bool,
	// Running `git grep` and the query it answers (owned).
	process:       Owned_Process_Id,
	running:       bool,
	running_query: string,
	output:        [dynamic]u8,
	// Output of the last finished search and its query (owned).
	results:       string,
	results_query: string,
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
		if owned_process_exited(e, s.process) {
			if chunk, ok := process.drain_stdout(&e.processes, s.process, context.temp_allocator); ok && len(chunk) > 0 {
				append(&s.output, ..transmute([]u8)chunk)
			}
			s.running = false
			delete(s.results, e.model.allocator)
			delete(s.results_query, e.model.allocator)
			s.results = strings.clone(string(s.output[:]), e.model.allocator)
			s.results_query = s.running_query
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
	id, ok := process.launch(
		&e.processes,
		{
			program = "git",
			args = []string{"grep", "-n", "-I", "--no-color", "-F", "-i", "-e", s.query, "--"},
			workspace = process.Workspace_Tag(int(workspace.id)),
			cwd = workspace.root,
		},
	)
	if !ok {
		return
	}
	s.process = id
	s.running = true
	s.running_query = strings.clone(s.query, e.model.allocator)
	if s.output.allocator.procedure == nil {
		s.output.allocator = e.model.allocator
	}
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
