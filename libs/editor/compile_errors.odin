package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "libs:buffer"
import "libs:model"

// Build output to quickfix: when a `workspace.compile` process exits, every `path:line:col`,
// `path(line,col)` or `path(line)` location in its output whose file exists becomes a quickfix
// entry carrying the diagnostic line. Covers rustc/cargo (`--> src/x.rs:3:5`), odin
// (`x.odin(3:5) Error:`), msvc (`x.cpp(3,5): error`), tsc, gcc/clang and go.

// Build whose output is parsed when its process exits.
Compile_Watch :: struct {
	active:  bool,
	process: Owned_Process_Id,
	buffer:  model.Buffer_Id,
	// Owned. Relative paths in the output resolve against it.
	root:    string,
}

@(private)
compile_watch :: proc(e: ^Editor, process: Owned_Process_Id, root: string) {
	delete(e.compile_watch.root, e.model.allocator)
	e.compile_watch = {
		active  = true,
		process = process,
		buffer  = e.stream.buffer,
		root    = strings.clone(root, e.model.allocator),
	}
}

// Called each frame: once the build exits, fills quickfix from its output and, on success for a
// User Library workspace, hot-reloads the rebuilt DLL.
@(private)
compile_watch_poll :: proc(e: ^Editor) {
	w := &e.compile_watch
	if !w.active || !owned_process_exited(e, w.process) {
		return
	}
	w.active = false
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	b := model.find_buffer(workspace, w.buffer)
	if b == nil {
		return
	}
	// The stream may hold output not yet drained into the Buffer: poll it once more.
	poll_command_stream(e)
	root := w.root
	success := owned_process_completed(e, w.process, 0)
	found := compile_errors_to_quickfix(e, buffer.contents(&b.text, context.temp_allocator), root)
	if success && e.hot_reload_after_compile != nil {
		_ = e.hot_reload_after_compile(e.hot_reload_after_compile_ctx, root)
	}
	if found == 0 {
		if !success {
			log_message(e, "compile: finished with errors, no locations in the output")
		} else {
			log_message(e, "compile: finished, no locations in the output")
		}
		return
	}
	log_message(e, fmt.tprintf("compile: %d location(s) in quickfix (space q o lists them, ]q steps)", found))
}

// Parses `output` into the quickfix list (replacing it). Returns the number of entries.
compile_errors_to_quickfix :: proc(e: ^Editor, output, root: string) -> int {
	quickfix_clear(e)
	e.quickfix.title = strings.clone("compile", e.model.allocator)
	last_message := ""
	count := 0
	for raw in strings.split_lines(output, context.temp_allocator) {
		line := strings.trim_right(raw, "\r")
		trimmed := strings.trim_space(line)
		if strings.has_prefix(trimmed, "error") || strings.has_prefix(trimmed, "warning") {
			last_message = trimmed
		}
		path, row, col, ok := find_location(trimmed)
		if !ok {
			continue
		}
		full := path
		if !filepath.is_abs(path) {
			full, _ = filepath.join({root, path}, context.temp_allocator)
		}
		if !os.exists(full) || os.is_dir(full) {
			continue
		}
		message := trimmed
		if strings.has_prefix(trimmed, "-->") && len(last_message) > 0 {
			// rustc prints the message on the line above the location.
			message = last_message
		}
		if quickfix_has(e, full, row - 1, col - 1) {
			continue
		}
		quickfix_add(e, full, row - 1, max(col - 1, 0), message)
		count += 1
	}
	return count
}

@(private)
quickfix_has :: proc(e: ^Editor, path: string, line, col: int) -> bool {
	for entry in e.quickfix.entries {
		if entry.line == line && entry.col == col && paths_equal(entry.path, path) {
			return true
		}
	}
	return false
}

// First `path:L:C`, `path:L`, `path(L,C)`, `path(L:C)` or `path(L)` in `line` (1-based numbers).
@(private)
find_location :: proc(line: string) -> (path: string, row, col: int, ok: bool) {
	text := strings.trim_left(line, "-> ")
	for start := 0; start < len(text); start += 1 {
		// Candidate paths start at the line start or after a space/quote.
		if start > 0 && !(text[start - 1] == ' ' || text[start - 1] == '\'' || text[start - 1] == '"') {
			continue
		}
		end := start
		// A drive letter's colon is part of the path.
		if end + 2 < len(text) && is_alpha(text[end]) && text[end + 1] == ':' && (text[end + 2] == '\\' || text[end + 2] == '/') {
			end += 2
		}
		for end < len(text) && !strings.contains_rune(" \t:()'\"", rune(text[end])) {
			end += 1
		}
		candidate := text[start:end]
		if end >= len(text) || !strings.contains_rune(candidate, '.') {
			continue
		}
		rest := text[end:]
		switch rest[0] {
		case ':':
			r, n := leading_int(rest[1:])
			if n == 0 {
				continue
			}
			c := 1
			if after := rest[1 + n:]; len(after) > 1 && after[0] == ':' {
				if value, m := leading_int(after[1:]); m > 0 {
					c = value
				}
			}
			return candidate, r, c, true
		case '(':
			r, n := leading_int(rest[1:])
			if n == 0 {
				continue
			}
			c := 1
			after := rest[1 + n:]
			if len(after) > 1 && (after[0] == ',' || after[0] == ':') {
				if value, m := leading_int(after[1:]); m > 0 {
					c = value
				}
			}
			return candidate, r, c, true
		}
	}
	return "", 0, 0, false
}

@(private)
leading_int :: proc(s: string) -> (value, n: int) {
	for n < len(s) && s[n] >= '0' && s[n] <= '9' {
		n += 1
	}
	if n == 0 {
		return 0, 0
	}
	value, _ = strconv.parse_int(s[:n])
	return value, n
}

@(private)
is_alpha :: proc(c: u8) -> bool {
	return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z'
}
