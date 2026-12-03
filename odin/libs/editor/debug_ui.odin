package editor

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "clients:dap_client"
import "libs:buffer"
import "libs:model"

// Debug surfaces are Scratch buffers (MAX_PANES is 2 — no Rust-style three-pane layout).
// Source stays focused; the other pane can show *debug* / *breakpoints* / *locals* / *dap-repl*.

DEBUG_BUFFER :: "*debug*"
DEBUG_BREAKPOINTS_BUFFER :: "*breakpoints*"
DEBUG_LOCALS_BUFFER :: "*locals*"
DEBUG_REPL_BUFFER :: "*dap-repl*"
DEBUG_LOG_BUFFER :: "*dap-log*"

@(private)
debug_find_scratch :: proc(workspace: ^model.Workspace, name: string) -> model.Buffer_Id {
	for &other in workspace.buffers {
		if other.kind == .Scratch && other.name == name {
			return other.id
		}
	}
	return model.NO_BUFFER
}

@(private)
debug_ensure_scratch :: proc(e: ^Editor, name: string) -> ^model.Buffer {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return nil
	}
	id := debug_find_scratch(workspace, name)
	if id == model.NO_BUFFER {
		id = model.create_buffer(&e.model, workspace, name, .Scratch)
	}
	return model.find_buffer(workspace, id)
}

// Opens `name` in the other pane when a split exists, otherwise focuses it in the active pane.
@(private)
debug_focus_surface :: proc(e: ^Editor, name: string) -> bool {
	view := debug_ensure_scratch(e, name)
	workspace := model.active_workspace(&e.model)
	if view == nil || workspace == nil {
		return false
	}
	if len(workspace.panes) < MAX_PANES {
		_ = pane_split(e, .Vertical)
	} else if len(workspace.panes) >= 2 {
		workspace.active_pane = 1 if workspace.active_pane == 0 else 0
	}
	if pane := model.active_pane(workspace); pane != nil {
		pane.buffer = view.id
	}
	return model.focus_buffer(workspace, view.id)
}

@(private)
debug_refresh_surfaces :: proc(e: ^Editor) {
	debug_fill_view(e)
	debug_fill_breakpoints(e)
	debug_fill_locals(e)
}

// Writes `*debug*`: stop reason, threads, stack, locals, watches, output tail.
@(private)
debug_fill_view :: proc(e: ^Editor) {
	s := e.debug.session
	view := debug_ensure_scratch(e, DEBUG_BUFFER)
	if s == nil || view == nil {
		return
	}
	b := strings.builder_make(context.temp_allocator)
	switch s.state {
	case .Stopped:
		fmt.sbprintf(&b, "Stopped: %s\n", s.stop_reason)
		if len(s.threads) > 0 {
			strings.write_string(&b, "\nThreads\n")
			for t in s.threads {
				mark := "  "
				if t.id == s.thread_id {
					mark = "> "
				}
				fmt.sbprintf(&b, "%s#%d %s\n", mark, t.id, t.name)
			}
		}
		strings.write_string(&b, "\nStack\n")
		for f, i in s.frames {
			mark := "  "
			if i == s.frame_index {
				mark = "> "
			}
			fmt.sbprintf(&b, "%s#%d %s  %s:%d\n", mark, i, f.name, filepath.base(f.path), f.line)
		}
		strings.write_string(&b, "\nLocals\n")
		debug_write_variables(&b, s.variables[:])
		if len(e.debug.watches) > 0 || len(e.debug.watch_values) > 0 {
			strings.write_string(&b, "\nWatches\n")
			for w, i in e.debug.watches {
				value := ""
				if i < len(e.debug.watch_values) {
					value = e.debug.watch_values[i]
				}
				fmt.sbprintf(&b, "  %s = %s\n", w, value if len(value) > 0 else "…")
			}
		}
	case .Ended:
		fmt.sbprintf(&b, "Ended (exit code %d)\n", s.exit_code)
	case .Starting, .Running:
		strings.write_string(&b, "Running\n")
	}
	output := dap_client.output_text(s)
	lines := strings.split_lines(strings.trim_right_space(output), context.temp_allocator)
	if len(output) > 0 {
		strings.write_string(&b, "\nOutput\n")
		for line in lines[max(len(lines) - 40, 0):] {
			fmt.sbprintf(&b, "  %s\n", line)
		}
	}
	buffer.load(&view.text, strings.to_string(b))
	buffer.set_cursor(&view.text, 0)
}

@(private)
debug_write_variables :: proc(b: ^strings.Builder, variables: []dap_client.Variable) {
	for v in variables {
		indent := strings.repeat("  ", v.depth + 1, context.temp_allocator)
		expand := ""
		if v.ref > 0 {
			expand = " ▸" if !v.expanded else " ▾"
		}
		if len(v.type) > 0 {
			fmt.sbprintf(b, "%s%s%s: %s = %s\n", indent, v.name, expand, v.type, v.value)
		} else {
			fmt.sbprintf(b, "%s%s%s = %s\n", indent, v.name, expand, v.value)
		}
	}
}

@(private)
debug_fill_breakpoints :: proc(e: ^Editor) {
	view := debug_ensure_scratch(e, DEBUG_BREAKPOINTS_BUFFER)
	if view == nil {
		return
	}
	b := strings.builder_make(context.temp_allocator)
	count := 0
	for path, list in e.debug.breakpoints {
		for bp in list {
			count += 1
			fmt.sbprintf(&b, "%s:%d", path, bp.line + 1)
			if len(bp.condition) > 0 {
				fmt.sbprintf(&b, "  when %s", bp.condition)
			}
			if len(bp.hit_condition) > 0 {
				fmt.sbprintf(&b, "  hit %s", bp.hit_condition)
			}
			if len(bp.log_message) > 0 {
				fmt.sbprintf(&b, "  log %s", bp.log_message)
			}
			strings.write_byte(&b, '\n')
		}
	}
	if count == 0 {
		strings.write_string(&b, "No breakpoints.\n")
	}
	buffer.load(&view.text, strings.to_string(b))
	buffer.set_cursor(&view.text, 0)
}

@(private)
debug_fill_locals :: proc(e: ^Editor) {
	view := debug_ensure_scratch(e, DEBUG_LOCALS_BUFFER)
	if view == nil {
		return
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "Locals\n")
	s := e.debug.session
	if s != nil && s.state == .Stopped {
		debug_write_variables(&b, s.variables[:])
	} else {
		strings.write_string(&b, "  No locals.\n")
	}
	strings.write_string(&b, "\nWatches\n")
	if len(e.debug.watches) == 0 {
		strings.write_string(&b, "  No watches — dap.expressions-add\n")
	} else {
		for w, i in e.debug.watches {
			value := ""
			if i < len(e.debug.watch_values) {
				value = e.debug.watch_values[i]
			}
			fmt.sbprintf(&b, "  %s = %s\n", w, value if len(value) > 0 else "…")
		}
	}
	buffer.load(&view.text, strings.to_string(b))
	buffer.set_cursor(&view.text, 0)
}

@(private)
debug_fill_repl :: proc(e: ^Editor, append_line: string = "") {
	view := debug_ensure_scratch(e, DEBUG_REPL_BUFFER)
	if view == nil {
		return
	}
	if len(append_line) > 0 {
		existing := buffer.contents(&view.text, context.temp_allocator)
		if len(existing) > 0 && !strings.has_suffix(existing, "\n") {
			existing = strings.concatenate({existing, "\n"}, context.temp_allocator)
		}
		buffer.load(&view.text, strings.concatenate({existing, append_line, "\n"}, context.temp_allocator))
		buffer.set_cursor(&view.text, buffer.length(&view.text))
		return
	}
	if buffer.length(&view.text) == 0 {
		buffer.load(&view.text, "DAP REPL — type an expression and run dap.repl-submit (or Enter)\n")
		buffer.set_cursor(&view.text, buffer.length(&view.text))
	}
}

debug_view :: proc(e: ^Editor) -> bool {
	debug_fill_view(e)
	return debug_focus_surface(e, DEBUG_BUFFER)
}

debug_open_breakpoints :: proc(e: ^Editor) -> bool {
	debug_fill_breakpoints(e)
	return debug_focus_surface(e, DEBUG_BREAKPOINTS_BUFFER)
}

debug_open_locals :: proc(e: ^Editor) -> bool {
	debug_fill_locals(e)
	return debug_focus_surface(e, DEBUG_LOCALS_BUFFER)
}

debug_open_repl :: proc(e: ^Editor) -> bool {
	debug_fill_repl(e)
	return debug_focus_surface(e, DEBUG_REPL_BUFFER)
}

debug_open_log :: proc(e: ^Editor) -> bool {
	view := debug_ensure_scratch(e, DEBUG_LOG_BUFFER)
	if view == nil {
		return false
	}
	s := e.debug.session
	text := ""
	if s != nil {
		text = dap_client.output_text(s)
	}
	if len(text) == 0 {
		text = "(no DAP output yet)\n"
	}
	buffer.load(&view.text, text)
	return debug_focus_surface(e, DEBUG_LOG_BUFFER)
}
