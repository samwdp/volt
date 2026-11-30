package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "clients:dap_client"
import "libs:buffer"
import "libs:model"
import "libs:process"

// Debugging over the Debug Adapter Protocol. No launch file: `:debug <program> [args…]` starts
// the adapter for the program (`lldb-dap` for native code, `debugpy` for `.py`), with the
// breakpoints set so far. When the program stops, the editor jumps to the frame and `*debug*`
// shows why it stopped, the stack, the frame's locals and the program output.
// Keys: F5 start/continue · F8 pause · Ctrl+F5 stop · Ctrl+Shift+F5 restart · F9 breakpoint ·
// F10 next · F11 step in · Shift+F11 step out.

DEBUG_BUFFER :: "*debug*"

Debug_State :: struct {
	session:     ^dap_client.Session,
	// Breakpoint lines (zero-based) per normalized file path (owned keys).
	breakpoints: map[string][dynamic]int,
	// Where the program is stopped (owned path; line zero-based), shown in the gutter.
	stopped_path: string,
	stopped_line: int,
	seen_stop:   int,
	// Last `:debug` command line, offered again by F5 and relaunched by restart (owned).
	last:        string,
	// The adapter that `last` ran under (owned; empty: chosen by the program), so a restart
	// reuses exactly the same Debug Configuration rather than re-resolving it.
	last_adapter:      string,
	last_adapter_args: []string,
}

// Adapter command line for `program`.
@(private)
debug_adapter :: proc(program: string) -> (cmd: string, args: []string, ok: bool) {
	if strings.has_suffix(strings.to_lower(program, context.temp_allocator), ".py") {
		python := "python" when ODIN_OS == .Windows else "python3"
		args = make([]string, 2, context.temp_allocator)
		args[0], args[1] = "-m", "debugpy.adapter"
		return python, args, true
	}
	for name in ([]string{"lldb-dap", "lldb-vscode"}) {
		if path, found := find_on_path(name, context.temp_allocator); found {
			return path, nil, true
		}
	}
	return "", nil, false
}

// `:debug program args…`
debug_start :: proc(e: ^Editor, command_line: string) -> bool {
	return debug_start_with(e, "", nil, command_line)
}

// Like `debug_start`, with an explicit adapter command (empty: chosen by the program).
debug_start_with :: proc(e: ^Editor, adapter: string, adapter_args: []string, command_line: string) -> bool {
	parts := strings.fields(command_line, context.temp_allocator)
	if len(parts) == 0 {
		log_message(e, "debug: usage :debug <program> [args…]")
		return false
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	debug_stop(e)
	cwd := workspace.root
	if len(cwd) == 0 {
		cwd = os.get_working_directory(context.temp_allocator) or_else "."
	}
	program := parts[0]
	if !filepath.is_abs(program) {
		program = filepath.join({cwd, program}, context.temp_allocator) or_else program
	}
	if !os.exists(program) && os.exists(strings.concatenate({program, ".exe"}, context.temp_allocator)) {
		program = strings.concatenate({program, ".exe"}, context.temp_allocator)
	}
	cmd, args, found := debug_adapter(program)
	if len(adapter) > 0 {
		cmd, args, found = adapter, adapter_args, true
	}
	if !found {
		log_message(e, "debug: no debug adapter found (install lldb-dap, or debugpy for Python)")
		return false
	}
	launch := dap_client.Launch{program = program, args = parts[1:], cwd = cwd}
	if strings.has_suffix(program, ".py") {
		launch.extra = `"console":"internalConsole"`
	}
	session, ok := dap_client.start(&e.processes, cmd, args, launch, process.Workspace_Tag(int(workspace.id)), e.model.allocator)
	if !ok {
		log_message(e, fmt.tprintf("debug: cannot start %s", cmd))
		return false
	}
	e.debug.session = session
	e.debug.seen_stop = 0
	for path, lines in e.debug.breakpoints {
		dap_client.set_breakpoints(session, path, one_based(lines[:]))
	}
	debug_remember_launch(e, adapter, adapter_args, command_line)
	notify_simple(e, "debug", .Info, fmt.tprintf("Debugging %s", filepath.base(program)), cmd)
	return true
}

// Keeps what `debug.restart` needs to launch the same session again. The inputs may alias the
// old values (a restart passes them back in), so the new copies are made before the old are freed.
@(private)
debug_remember_launch :: proc(e: ^Editor, adapter: string, adapter_args: []string, command_line: string) {
	last := strings.clone(command_line, e.model.allocator)
	last_adapter := strings.clone(adapter, e.model.allocator)
	last_args := make([]string, len(adapter_args), e.model.allocator)
	for arg, i in adapter_args {
		last_args[i] = strings.clone(arg, e.model.allocator)
	}
	debug_forget_launch(e)
	e.debug.last, e.debug.last_adapter, e.debug.last_adapter_args = last, last_adapter, last_args
}

@(private)
debug_forget_launch :: proc(e: ^Editor) {
	delete(e.debug.last, e.model.allocator)
	delete(e.debug.last_adapter, e.model.allocator)
	for arg in e.debug.last_adapter_args {
		delete(arg, e.model.allocator)
	}
	delete(e.debug.last_adapter_args, e.model.allocator)
	e.debug.last, e.debug.last_adapter, e.debug.last_adapter_args = "", "", nil
}

@(private)
one_based :: proc(lines: []int) -> []int {
	out := make([]int, len(lines), context.temp_allocator)
	for line, i in lines {
		out[i] = line + 1
	}
	return out
}

// Ctrl+F5: ends the session (and the program).
debug_stop :: proc(e: ^Editor) {
	if e.debug.session == nil {
		return
	}
	dap_client.destroy(e.debug.session)
	e.debug.session = nil
	debug_clear_stopped(e)
}

@(private)
debug_clear_stopped :: proc(e: ^Editor) {
	delete(e.debug.stopped_path, e.model.allocator)
	e.debug.stopped_path = ""
}

// F5: continue when stopped; with no session, `:debug` prefilled with the last program.
debug_continue :: proc(e: ^Editor) {
	s := e.debug.session
	if s == nil {
		clear(&e.vim.search_input)
		append(&e.vim.search_input, ..transmute([]u8)strings.concatenate({"debug ", e.debug.last}, context.temp_allocator))
		e.vim.pending_kind = .Ex_Command
		return
	}
	debug_clear_stopped(e)
	dap_client.continue_(s)
}

// F8 / debug.pause: breaks into the running program. The adapter answers with a `stopped`
// event, and `debug_poll` handles it like a breakpoint hit: it jumps to the top frame, marks the
// gutter and fills `*debug*` with the stack and locals. Rust only sends the request; here a pause
// that cannot apply (no session, still starting, already stopped) says why in the log.
debug_pause :: proc(e: ^Editor) {
	s := e.debug.session
	switch {
	case s == nil:
		log_message(e, "debug: no session to pause")
	case s.state == .Stopped:
		log_message(e, "debug: the program is already stopped")
	case !dap_client.pause(s):
		log_message(e, "debug: the program is not running yet")
	}
}

// Ctrl+Shift+F5 / debug.restart: ends the session and launches the same program, arguments and
// adapter again; breakpoints are kept because the editor owns them (`e.debug.breakpoints`) and
// `debug_start_with` sends them all to the new session before it runs. Rust sends the DAP
// `restart` request when the adapter advertises it and only otherwise relaunches, so adapters
// differ in whether output, threads and breakpoints survive; one relaunch path behaves the same
// for every adapter. It also works after the program has ended (Rust needs a live session), so
// it doubles as "run it again".
debug_restart :: proc(e: ^Editor) -> bool {
	if len(e.debug.last) == 0 {
		log_message(e, "debug: nothing to restart (start with :debug <program> [args])")
		return false
	}
	// Temp copies: `debug_start_with` replaces the remembered launch it is handed.
	command_line := strings.clone(e.debug.last, context.temp_allocator)
	adapter := strings.clone(e.debug.last_adapter, context.temp_allocator)
	args := make([]string, len(e.debug.last_adapter_args), context.temp_allocator)
	for arg, i in e.debug.last_adapter_args {
		args[i] = strings.clone(arg, context.temp_allocator)
	}
	if !debug_start_with(e, adapter, args, command_line) {
		return false
	}
	// Drop the old stop from `*debug*` right away rather than at the next stop.
	debug_fill_view(e)
	return true
}

debug_step :: proc(e: ^Editor, kind: enum {
		Over,
		In,
		Out,
	}) {
	s := e.debug.session
	if s == nil || s.state != .Stopped {
		log_message(e, "debug: the program is not stopped")
		return
	}
	debug_clear_stopped(e)
	switch kind {
	case .Over:
		dap_client.next(s)
	case .In:
		dap_client.step_in(s)
	case .Out:
		dap_client.step_out(s)
	}
}

// F9: toggles a breakpoint on the cursor line of the focused File Buffer.
debug_toggle_breakpoint :: proc(e: ^Editor) {
	b := model.focused_buffer(&e.model)
	if b == nil || b.kind != .File || len(b.path) == 0 {
		log_message(e, "debug: breakpoints go in file buffers")
		return
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	path := model.normalize_path(b.path, context.temp_allocator)
	if e.debug.breakpoints == nil {
		e.debug.breakpoints = make(map[string][dynamic]int, e.model.allocator)
	}
	lines, found := &e.debug.breakpoints[path]
	if !found {
		key := strings.clone(path, e.model.allocator)
		e.debug.breakpoints[key] = make([dynamic]int, e.model.allocator)
		lines = &e.debug.breakpoints[key]
	}
	removed := false
	for l, i in lines {
		if l == line {
			ordered_remove(lines, i)
			removed = true
			break
		}
	}
	if !removed {
		append(lines, line)
	}
	if e.debug.session != nil {
		dap_client.set_breakpoints(e.debug.session, path, one_based(lines[:]))
	}
}

// Whether line `line` (zero-based) of `b` has a breakpoint; and whether the program is stopped there.
debug_line_marks :: proc(e: ^Editor, b: ^model.Buffer, line: int) -> (breakpoint, stopped: bool) {
	if b == nil || b.kind != .File || (len(e.debug.breakpoints) == 0 && len(e.debug.stopped_path) == 0) {
		return false, false
	}
	path := model.normalize_path(b.path, context.temp_allocator)
	if lines, found := e.debug.breakpoints[path]; found {
		for l in lines {
			if l == line {
				breakpoint = true
				break
			}
		}
	}
	stopped = line == e.debug.stopped_line && len(e.debug.stopped_path) > 0 && paths_equal(e.debug.stopped_path, path)
	return
}

// Per frame: reads the adapter; on a stop jumps to the frame and refreshes `*debug*`.
@(private)
debug_poll :: proc(e: ^Editor) {
	s := e.debug.session
	if s == nil {
		return
	}
	dap_client.poll(s)
	messages := make([dynamic]string, context.temp_allocator)
	dap_client.take_messages(s, &messages)
	for m in messages {
		log_message(e, m)
		notify_simple(e, "debug", .Error, "Debugger", m)
	}
	if s.state == .Stopped && s.stop_seq != e.debug.seen_stop {
		e.debug.seen_stop = s.stop_seq
		if len(s.frames) > 0 && len(s.frames[0].path) > 0 {
			top := s.frames[0]
			debug_clear_stopped(e)
			e.debug.stopped_path = model.normalize_path(top.path, e.model.allocator)
			e.debug.stopped_line = max(top.line - 1, 0)
			open_location(e, top.path, top.line - 1, max(top.col - 1, 0))
		}
		debug_fill_view(e)
	}
	if s.state == .Ended {
		code := s.exit_code
		debug_fill_view(e)
		debug_stop(e)
		notify_simple(e, "debug", .Info, fmt.tprintf("Debugging ended (exit code %d)", code), "*debug* has the output")
	}
}

// Writes `*debug*`: stop reason, stack, locals, output tail.
@(private)
debug_fill_view :: proc(e: ^Editor) {
	s := e.debug.session
	workspace := model.active_workspace(&e.model)
	if s == nil || workspace == nil {
		return
	}
	b := strings.builder_make(context.temp_allocator)
	switch s.state {
	case .Stopped:
		fmt.sbprintf(&b, "Stopped: %s\n\nStack\n", s.stop_reason)
		for f, i in s.frames {
			fmt.sbprintf(&b, "  #%d %s  %s:%d\n", i, f.name, filepath.base(f.path), f.line)
		}
		strings.write_string(&b, "\nLocals\n")
		for v in s.variables {
			if len(v.type) > 0 {
				fmt.sbprintf(&b, "  %s: %s = %s\n", v.name, v.type, v.value)
			} else {
				fmt.sbprintf(&b, "  %s = %s\n", v.name, v.value)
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
	id := model.NO_BUFFER
	for &other in workspace.buffers {
		if other.kind == .Scratch && other.name == DEBUG_BUFFER {
			id = other.id
			break
		}
	}
	if id == model.NO_BUFFER {
		id = model.create_buffer(&e.model, workspace, DEBUG_BUFFER, .Scratch)
	}
	view := model.find_buffer(workspace, id)
	buffer.load(&view.text, strings.to_string(b))
	buffer.set_cursor(&view.text, 0)
}

// debug.view: focuses `*debug*`.
debug_view :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == DEBUG_BUFFER {
			return model.focus_buffer(workspace, b.id)
		}
	}
	log_message(e, "debug: nothing to show yet")
	return false
}

@(private)
debug_destroy :: proc(e: ^Editor) {
	debug_stop(e)
	for path, lines in e.debug.breakpoints {
		delete(path, e.model.allocator)
		delete(lines)
	}
	delete(e.debug.breakpoints)
	debug_forget_launch(e)
	e.debug = {}
}
