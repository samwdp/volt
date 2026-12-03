package editor

import "core:strings"
import "clients:dap_client"
import "libs:buffer"
import "libs:model"

// Editor-owned breakpoint: zero-based line plus optional DAP extras. The client only sees the
// wire form once a session syncs.

Debug_Breakpoint :: struct {
	line:          int,
	condition:     string,
	hit_condition: string,
	log_message:   string,
}

@(private)
debug_bp_free :: proc(bp: Debug_Breakpoint, allocator := context.allocator) {
	delete(bp.condition, allocator)
	delete(bp.hit_condition, allocator)
	delete(bp.log_message, allocator)
}

@(private)
debug_bp_clone :: proc(bp: Debug_Breakpoint, allocator := context.allocator) -> Debug_Breakpoint {
	return {
		line          = bp.line,
		condition     = strings.clone(bp.condition, allocator),
		hit_condition = strings.clone(bp.hit_condition, allocator),
		log_message   = strings.clone(bp.log_message, allocator),
	}
}

@(private)
debug_bp_wire :: proc(bps: []Debug_Breakpoint, allocator := context.allocator) -> []dap_client.Source_Breakpoint {
	out := make([]dap_client.Source_Breakpoint, len(bps), allocator)
	for bp, i in bps {
		out[i] = {
			line          = bp.line + 1,
			condition     = bp.condition,
			hit_condition = bp.hit_condition,
			log_message   = bp.log_message,
		}
	}
	return out
}

@(private)
debug_ensure_bp_map :: proc(e: ^Editor) {
	if e.debug.breakpoints == nil {
		e.debug.breakpoints = make(map[string][dynamic]Debug_Breakpoint, e.model.allocator)
	}
}

@(private)
debug_bp_list :: proc(e: ^Editor, path: string) -> ^[dynamic]Debug_Breakpoint {
	debug_ensure_bp_map(e)
	normalized := model.normalize_path(path, context.temp_allocator)
	if lines, found := &e.debug.breakpoints[normalized]; found {
		return lines
	}
	key := strings.clone(normalized, e.model.allocator)
	e.debug.breakpoints[key] = make([dynamic]Debug_Breakpoint, e.model.allocator)
	return &e.debug.breakpoints[key]
}

@(private)
debug_sync_path :: proc(e: ^Editor, path: string) {
	if e.debug.session == nil {
		return
	}
	normalized := model.normalize_path(path, context.temp_allocator)
	if list, found := e.debug.breakpoints[normalized]; found {
		dap_client.set_breakpoints(e.debug.session, normalized, debug_bp_wire(list[:], context.temp_allocator))
	} else {
		dap_client.set_breakpoints(e.debug.session, normalized, {})
	}
}

@(private)
debug_sync_all :: proc(e: ^Editor) {
	if e.debug.session == nil {
		return
	}
	for path, list in e.debug.breakpoints {
		dap_client.set_breakpoints(e.debug.session, path, debug_bp_wire(list[:], context.temp_allocator))
	}
}

@(private)
debug_find_bp_at_cursor :: proc(e: ^Editor) -> (path: string, index: int, ok: bool) {
	b := model.focused_buffer(&e.model)
	if b == nil || b.kind != .File || len(b.path) == 0 {
		return "", -1, false
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	path = model.normalize_path(b.path, context.temp_allocator)
	list, found := e.debug.breakpoints[path]
	if !found {
		return path, -1, false
	}
	for bp, i in list {
		if bp.line == line {
			return path, i, true
		}
	}
	return path, -1, false
}

// F9: toggles a breakpoint on the cursor line of the focused File Buffer.
debug_toggle_breakpoint :: proc(e: ^Editor) {
	b := model.focused_buffer(&e.model)
	if b == nil || b.kind != .File || len(b.path) == 0 {
		log_message(e, "debug: breakpoints go in file buffers")
		return
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	list := debug_bp_list(e, b.path)
	for bp, i in list {
		if bp.line == line {
			debug_bp_free(bp, e.model.allocator)
			ordered_remove(list, i)
			debug_sync_path(e, b.path)
			debug_refresh_surfaces(e)
			return
		}
	}
	append(list, Debug_Breakpoint{line = line})
	debug_sync_path(e, b.path)
	debug_refresh_surfaces(e)
}

// Removes the breakpoint on the cursor line (no-op when none).
debug_delete_breakpoint :: proc(e: ^Editor) {
	path, index, found := debug_find_bp_at_cursor(e)
	if !found || index < 0 {
		log_message(e, "debug: no breakpoint on this line")
		return
	}
	list := &e.debug.breakpoints[path]
	debug_bp_free(list[index], e.model.allocator)
	ordered_remove(list, index)
	debug_sync_path(e, path)
	debug_refresh_surfaces(e)
}

debug_breakpoint_set_condition :: proc(e: ^Editor, value: string) {
	debug_set_bp_extra(e, .Condition, value)
}

debug_breakpoint_set_hit_condition :: proc(e: ^Editor, value: string) {
	debug_set_bp_extra(e, .Hit, value)
}

debug_breakpoint_set_log_message :: proc(e: ^Editor, value: string) {
	debug_set_bp_extra(e, .Log, value)
}

@(private)
debug_set_bp_extra :: proc(e: ^Editor, which: enum {
		Condition,
		Hit,
		Log,
	}, value: string) {
	path, index, found := debug_find_bp_at_cursor(e)
	if !found {
		log_message(e, "debug: breakpoints go in file buffers")
		return
	}
	if index < 0 {
		// Create the breakpoint first, then attach the extra (Rust upserts the same way).
		list := debug_bp_list(e, path)
		b := model.focused_buffer(&e.model)
		line, _ := buffer.line_col(&b.text, b.text.cursor)
		append(list, Debug_Breakpoint{line = line})
		index = len(list) - 1
	}
	list := &e.debug.breakpoints[path]
	bp := &list[index]
	trimmed := strings.trim_space(value)
	switch which {
	case .Condition:
		delete(bp.condition, e.model.allocator)
		bp.condition = strings.clone(trimmed, e.model.allocator) if len(trimmed) > 0 else ""
	case .Hit:
		delete(bp.hit_condition, e.model.allocator)
		bp.hit_condition = strings.clone(trimmed, e.model.allocator) if len(trimmed) > 0 else ""
	case .Log:
		delete(bp.log_message, e.model.allocator)
		bp.log_message = strings.clone(trimmed, e.model.allocator) if len(trimmed) > 0 else ""
	}
	debug_sync_path(e, path)
	debug_refresh_surfaces(e)
}

debug_breakpoint_condition_prompt :: proc(e: ^Editor) {
	debug_bp_extra_prompt(e, "DebugBpCondition", .Condition)
}

debug_breakpoint_hit_condition_prompt :: proc(e: ^Editor) {
	debug_bp_extra_prompt(e, "DebugBpHitCondition", .Hit)
}

debug_breakpoint_log_message_prompt :: proc(e: ^Editor) {
	debug_bp_extra_prompt(e, "DebugBpLogMessage", .Log)
}

@(private)
debug_bp_extra_prompt :: proc(e: ^Editor, command: string, which: enum {
		Condition,
		Hit,
		Log,
	}) {
	path, index, found := debug_find_bp_at_cursor(e)
	current := ""
	if found && index >= 0 {
		bp := e.debug.breakpoints[path][index]
		switch which {
		case .Condition:
			current = bp.condition
		case .Hit:
			current = bp.hit_condition
		case .Log:
			current = bp.log_message
		}
	}
	clear(&e.vim.search_input)
	prefix := strings.concatenate({command, " "}, context.temp_allocator)
	append(&e.vim.search_input, ..transmute([]u8)prefix)
	append(&e.vim.search_input, ..transmute([]u8)current)
	e.vim.pending_kind = .Ex_Command
}

// Whether line `line` (zero-based) of `b` has a breakpoint; and whether the program is stopped there.
debug_line_marks :: proc(e: ^Editor, b: ^model.Buffer, line: int) -> (breakpoint, stopped: bool) {
	if b == nil || b.kind != .File || (len(e.debug.breakpoints) == 0 && len(e.debug.stopped_path) == 0) {
		return false, false
	}
	path := model.normalize_path(b.path, context.temp_allocator)
	if lines, found := e.debug.breakpoints[path]; found {
		for bp in lines {
			if bp.line == line {
				breakpoint = true
				break
			}
		}
	}
	stopped = line == e.debug.stopped_line && len(e.debug.stopped_path) > 0 && paths_equal(e.debug.stopped_path, path)
	return
}

debug_goto_breakpoint :: proc(e: ^Editor) {
	b := model.focused_buffer(&e.model)
	if b == nil || b.name != DEBUG_BREAKPOINTS_BUFFER {
		log_message(e, "debug: open *breakpoints* first")
		return
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	start := buffer.offset_of_line(&b.text, line)
	end := buffer.line_end(&b.text, start)
	text, _ := buffer.text_slice(&b.text, start, end, context.temp_allocator)
	// Rows look like: `path:line  [condition]`.
	path_end := strings.index_byte(text, ':')
	if path_end <= 0 {
		return
	}
	rest := text[path_end + 1:]
	num_end := 0
	for num_end < len(rest) && rest[num_end] >= '0' && rest[num_end] <= '9' {
		num_end += 1
	}
	if num_end == 0 {
		return
	}
	line_1based, ok := strconv_parse_positive(rest[:num_end])
	if !ok {
		return
	}
	open_location(e, strings.trim_space(text[:path_end]), line_1based - 1, 0)
}

@(private)
strconv_parse_positive :: proc(text: string) -> (int, bool) {
	n := 0
	if len(text) == 0 {
		return 0, false
	}
	for ch in text {
		if ch < '0' || ch > '9' {
			return 0, false
		}
		n = n * 10 + int(ch - '0')
	}
	return n, true
}
