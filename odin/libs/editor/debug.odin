package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:time"
import "clients:dap_client"
import "libs:buffer"
import "libs:model"
import "libs:process"
import "libs:settings"

// Debugging over the Debug Adapter Protocol.
//
// Odin shape (learning from the Rust shell's 2k-line god module):
// - `dap_client` owns protocol only
// - this file owns session lifecycle + watches/eval/thread/frame
// - breakpoints / project configs / surfaces live in sibling files
// - language compile steps hang off config.compile, never the start path
// - restart always relaunches (no adapter capability fork); pause stays gated
// - F5 dual-duties in one command (no separate Dap keymap scope)
//
// Keys: F5 start/continue · F8 pause · Ctrl+F5 stop · Ctrl+Shift+F5 restart · F9 breakpoint ·
// F10 next · F11 step in · Shift+F11 step out.

Debug_State :: struct {
	session:     ^dap_client.Session,
	// Breakpoint lines (zero-based) per normalized file path (owned keys + owned extras).
	breakpoints: map[string][dynamic]Debug_Breakpoint,
	// Where the program is stopped (owned path; line zero-based), shown in the gutter.
	stopped_path: string,
	stopped_line: int,
	seen_stop:   int,
	seen_eval:   int,
	// Last `:debug` command line, offered again by F5 and relaunched by restart (owned).
	last:        string,
	// The adapter that `last` ran under (owned; empty: chosen by the program).
	last_adapter:      string,
	last_adapter_args: []string,
	last_config:       Debug_Configuration,
	last_config_owned: bool,
	history:           [dynamic]Debug_Start_Record,
	// Watch expressions (owned) and last evaluated values (owned, parallel).
	watches:       [dynamic]string,
	watch_values:  [dynamic]string,
	watch_pending: int,
	// Pending attach process id from `:DebugAttach`.
	attach_pid: int,
}

// Adapter command line for `program`.
@(private)
debug_adapter :: proc(program: string) -> (cmd: string, args: []string, ok: bool) {
	if strings.has_suffix(strings.to_lower(program, context.temp_allocator), ".py") {
		args = make([]string, 2, context.temp_allocator)
		args[0], args[1] = "-m", "debugpy.adapter"
		if py, found := resolve_debug_adapter_program("debugpy", "debugpy", context.temp_allocator); found {
			if strings.has_suffix(strings.to_lower(py, context.temp_allocator), "python") ||
			   strings.has_suffix(strings.to_lower(py, context.temp_allocator), "python.exe") {
				return py, args, true
			}
			pkg := settings.volt_dap_package_dir("debugpy", context.temp_allocator)
			venv_py := install_venv_python(pkg, context.temp_allocator)
			if os.exists(venv_py) {
				return venv_py, args, true
			}
		}
		python := "python" when ODIN_OS == .Windows else "python3"
		return python, args, true
	}
	if strings.has_suffix(strings.to_lower(program, context.temp_allocator), ".dll") ||
	   strings.has_suffix(strings.to_lower(program, context.temp_allocator), ".cs") {
		for name in ([]string{"netcoredbg", "sharpdbg"}) {
			if path, found := resolve_debug_adapter_program(name, name, context.temp_allocator); found {
				if name == "sharpdbg" {
					sharp := make([]string, 1, context.temp_allocator)
					sharp[0] = "--interpreter=vscode"
					return path, sharp, true
				}
				return path, nil, true
			}
		}
	}
	for name in ([]string{"lldb-dap", "lldb-vscode", "gdb"}) {
		if path, found := find_on_path(name, context.temp_allocator); found {
			if name == "gdb" {
				gdb := make([]string, 1, context.temp_allocator)
				gdb[0] = "-i=dap"
				return path, gdb, true
			}
			return path, nil, true
		}
	}
	return "", nil, false
}

@(private)
debug_resolve_adapter_id :: proc(adapter_id: string) -> (cmd: string, args: []string, ok: bool) {
	switch adapter_id {
	case "debugpy":
		return debug_adapter("x.py")
	case "lldb", "lldb-dap":
		if path, found := find_on_path("lldb-dap", context.temp_allocator); found {
			return path, nil, true
		}
		if path, found := find_on_path("lldb-vscode", context.temp_allocator); found {
			return path, nil, true
		}
	case "gdb":
		if path, found := find_on_path("gdb", context.temp_allocator); found {
			gdb := make([]string, 1, context.temp_allocator)
			gdb[0] = "-i=dap"
			return path, gdb, true
		}
	case "netcoredbg", "sharpdbg":
		if path, found := resolve_debug_adapter_program(adapter_id, adapter_id, context.temp_allocator); found {
			if adapter_id == "sharpdbg" {
				sharp := make([]string, 1, context.temp_allocator)
				sharp[0] = "--interpreter=vscode"
				return path, sharp, true
			}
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
	config := Debug_Configuration {
		name    = filepath.base(program),
		request = .Launch,
		program = program,
		cwd     = cwd,
		args    = parts[1:],
	}
	return debug_start_configuration(e, config, adapter, adapter_args, command_line)
}

debug_start_configuration :: proc(
	e: ^Editor,
	configuration: Debug_Configuration,
	adapter := "",
	adapter_args: []string = nil,
	command_line_override := "",
) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if len(configuration.compile_command) > 0 {
		if !debug_run_compile(e, configuration.compile_command, configuration.cwd) {
			return false
		}
	}
	debug_stop(e)
	cmd, args, found := "", []string{}, false
	if len(adapter) > 0 {
		cmd, args, found = adapter, adapter_args, true
	} else if len(configuration.adapter_id) > 0 {
		cmd, args, found = debug_resolve_adapter_id(configuration.adapter_id)
	}
	if !found {
		cmd, args, found = debug_adapter(configuration.program)
	}
	if !found {
		log_message(e, "debug: no debug adapter found (install lldb-dap, gdb, debugpy, or netcoredbg)")
		return false
	}
	tag := process.Workspace_Tag(int(workspace.id))
	ok: bool
	session: ^dap_client.Session
	switch configuration.request {
	case .Launch:
		launch := dap_client.Launch {
			program = configuration.program,
			args    = configuration.args,
			cwd     = configuration.cwd,
		}
		if strings.has_suffix(configuration.program, ".py") {
			launch.extra = `"console":"internalConsole"`
		}
		session, ok = dap_client.start(&e.processes, cmd, args, launch, tag, e.model.allocator)
	case .Attach:
		pid := configuration.process_id
		if pid == 0 {
			pid = e.debug.attach_pid
		}
		if pid == 0 {
			log_message(e, "debug: attach needs a process id (:DebugAttach <pid>)")
			return false
		}
		session, ok = dap_client.start_attach(
			&e.processes,
			cmd,
			args,
			{process_id = pid, cwd = configuration.cwd},
			tag,
			e.model.allocator,
		)
	}
	if !ok {
		log_message(e, fmt.tprintf("debug: cannot start %s", cmd))
		return false
	}
	e.debug.session = session
	e.debug.seen_stop = 0
	e.debug.seen_eval = 0
	debug_sync_all(e)
	command_line := command_line_override
	if len(command_line) == 0 {
		command_line = debug_command_line_from_config(configuration, context.temp_allocator)
	}
	debug_remember_launch(e, adapter if len(adapter) > 0 else configuration.adapter_id, args, command_line)
	debug_history_record(e, configuration.adapter_id if len(configuration.adapter_id) > 0 else filepath.base(cmd), args, configuration)
	notify_simple(e, "debug", .Info, fmt.tprintf("Debugging %s", filepath.base(configuration.program if len(configuration.program) > 0 else "attach")), cmd)
	debug_refresh_surfaces(e)
	return true
}

@(private)
debug_command_line_from_config :: proc(c: Debug_Configuration, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, c.program)
	for arg in c.args {
		strings.write_byte(&b, ' ')
		strings.write_string(&b, arg)
	}
	return strings.to_string(b)
}

@(private)
debug_run_compile :: proc(e: ^Editor, command, cwd: string) -> bool {
	log_message(e, fmt.tprintf("debug: compile: %s", command))
	parts := strings.fields(command, context.temp_allocator)
	if len(parts) == 0 {
		return false
	}
	// Capture with an explicit cwd (process.capture always uses the editor cwd).
	id, ok := process.launch(&e.processes, {program = parts[0], args = parts[1:], cwd = cwd})
	if !ok {
		log_message(e, fmt.tprintf("debug: cannot run compile command %s", parts[0]))
		return false
	}
	builder := strings.builder_make(context.temp_allocator)
	for {
		if chunk, got := process.drain(&e.processes, id, context.temp_allocator); got && len(chunk) > 0 {
			strings.write_string(&builder, chunk)
		}
		_, exited, code, known := process.query(&e.processes, id)
		if known && exited {
			if chunk, got := process.drain(&e.processes, id, context.temp_allocator); got && len(chunk) > 0 {
				strings.write_string(&builder, chunk)
			}
			output := strings.to_string(builder)
			if code != 0 {
				log_message(e, fmt.tprintf("debug: compile failed (%d): %s", code, output))
				notify_simple(e, "debug", .Error, "Compile failed", output)
				return false
			}
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
}

// Keeps what `debug.restart` needs to launch the same session again.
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

// Ctrl+F5: ends the session (and the program).
debug_stop :: proc(e: ^Editor) {
	if e.debug.session == nil {
		return
	}
	dap_client.destroy(e.debug.session)
	e.debug.session = nil
	debug_clear_stopped(e)
	debug_refresh_surfaces(e)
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

debug_restart :: proc(e: ^Editor) -> bool {
	if e.debug.last_config_owned {
		config := debug_config_clone(e.debug.last_config, context.temp_allocator)
		adapter := strings.clone(e.debug.last_adapter, context.temp_allocator)
		args := make([]string, len(e.debug.last_adapter_args), context.temp_allocator)
		for arg, i in e.debug.last_adapter_args {
			args[i] = strings.clone(arg, context.temp_allocator)
		}
		command_line := strings.clone(e.debug.last, context.temp_allocator)
		if !debug_start_configuration(e, config, adapter, args, command_line) {
			return false
		}
		debug_fill_view(e)
		return true
	}
	if len(e.debug.last) == 0 {
		log_message(e, "debug: nothing to restart (start with :debug <program> [args])")
		return false
	}
	command_line := strings.clone(e.debug.last, context.temp_allocator)
	adapter := strings.clone(e.debug.last_adapter, context.temp_allocator)
	args := make([]string, len(e.debug.last_adapter_args), context.temp_allocator)
	for arg, i in e.debug.last_adapter_args {
		args[i] = strings.clone(arg, context.temp_allocator)
	}
	if !debug_start_with(e, adapter, args, command_line) {
		return false
	}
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

debug_start_last :: proc(e: ^Editor) -> bool {
	return debug_restart(e)
}

debug_start_recent :: proc(e: ^Editor) -> bool {
	if len(e.debug.history) == 0 {
		log_message(e, "debug: no recent sessions")
		return false
	}
	// Picker_Source.Dap_Configs is not wired yet.
	log_message(e, "debug: recent session picker not wired")
	return false
}

debug_start_picker :: proc(e: ^Editor) -> bool {
	log_message(e, "debug: config picker not wired")
	return false
}

debug_attach_prompt :: proc(e: ^Editor) {
	clear(&e.vim.search_input)
	append(&e.vim.search_input, ..transmute([]u8)string("DebugAttach "))
	e.vim.pending_kind = .Ex_Command
}

debug_attach :: proc(e: ^Editor, arg: string) -> bool {
	pid, ok := strconv.parse_int(strings.trim_space(arg))
	if !ok || pid <= 0 {
		log_message(e, "debug: usage :DebugAttach <pid>")
		return false
	}
	e.debug.attach_pid = pid
	workspace := model.active_workspace(&e.model)
	cwd := ""
	if workspace != nil {
		cwd = workspace.root
	}
	config := Debug_Configuration {
		name       = fmt.tprintf("attach %d", pid),
		request    = .Attach,
		cwd        = cwd,
		process_id = pid,
	}
	b := model.focused_buffer(&e.model)
	program := ""
	if b != nil && b.kind == .File {
		program = b.path
	}
	cmd, args, found := debug_adapter(program if len(program) > 0 else "a.out")
	if !found {
		log_message(e, "debug: no adapter for attach")
		return false
	}
	_ = cmd
	_ = args
	return debug_start_configuration(e, config)
}

// --- watches / eval / variables / threads -------------------------------------------------------

debug_expressions_add_prompt :: proc(e: ^Editor) {
	clear(&e.vim.search_input)
	append(&e.vim.search_input, ..transmute([]u8)string("DebugWatch "))
	e.vim.pending_kind = .Ex_Command
}

debug_expressions_add :: proc(e: ^Editor, expression: string) {
	trimmed := strings.trim_space(expression)
	if len(trimmed) == 0 {
		log_message(e, "debug: usage :DebugWatch <expression>")
		return
	}
	for existing in e.debug.watches {
		if existing == trimmed {
			log_message(e, "debug: watch already present")
			return
		}
	}
	if e.debug.watches.allocator.procedure == nil {
		e.debug.watches.allocator = e.model.allocator
		e.debug.watch_values.allocator = e.model.allocator
	}
	append(&e.debug.watches, strings.clone(trimmed, e.model.allocator))
	append(&e.debug.watch_values, strings.clone("", e.model.allocator))
	debug_reevaluate_watches(e)
	debug_refresh_surfaces(e)
}

debug_expressions_remove :: proc(e: ^Editor) {
	if len(e.debug.watches) == 0 {
		log_message(e, "debug: no watches")
		return
	}
	last := pop(&e.debug.watches)
	delete(last, e.model.allocator)
	if len(e.debug.watch_values) > 0 {
		value := pop(&e.debug.watch_values)
		delete(value, e.model.allocator)
	}
	debug_refresh_surfaces(e)
}

debug_eval_prompt :: proc(e: ^Editor) {
	clear(&e.vim.search_input)
	append(&e.vim.search_input, ..transmute([]u8)string("DebugEval "))
	e.vim.pending_kind = .Ex_Command
}

debug_eval :: proc(e: ^Editor, expression: string) {
	trimmed := strings.trim_space(expression)
	if len(trimmed) == 0 {
		log_message(e, "debug: usage :DebugEval <expression>")
		return
	}
	s := e.debug.session
	if s == nil || s.state != .Stopped {
		log_message(e, "debug: evaluate needs a stopped session")
		return
	}
	if !dap_client.evaluate(s, trimmed, "repl") {
		log_message(e, "debug: cannot evaluate")
	}
}

debug_eval_at_point :: proc(e: ^Editor) {
	b := model.focused_buffer(&e.model)
	if b == nil {
		return
	}
	word := ""
	if start, end, found := word_at(&b.text, b.text.cursor); found {
		word, _ = buffer.text_slice(&b.text, start, end, context.temp_allocator)
	}
	if len(word) == 0 {
		log_message(e, "debug: no expression under the cursor")
		return
	}
	debug_eval(e, word)
}

debug_repl_submit :: proc(e: ^Editor) {
	b := model.focused_buffer(&e.model)
	if b == nil || b.name != DEBUG_REPL_BUFFER {
		debug_open_repl(e)
		b = model.focused_buffer(&e.model)
		if b == nil {
			return
		}
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	start := buffer.offset_of_line(&b.text, line)
	end := buffer.line_end(&b.text, start)
	text, _ := buffer.text_slice(&b.text, start, end, context.temp_allocator)
	text = strings.trim_space(text)
	if len(text) == 0 || strings.has_prefix(text, "DAP REPL") {
		log_message(e, "debug: type an expression on a REPL line")
		return
	}
	debug_eval(e, text)
}

debug_toggle_variable :: proc(e: ^Editor) {
	s := e.debug.session
	if s == nil || s.state != .Stopped {
		log_message(e, "debug: no stopped session")
		return
	}
	b := model.focused_buffer(&e.model)
	if b == nil || (b.name != DEBUG_LOCALS_BUFFER && b.name != DEBUG_BUFFER) {
		log_message(e, "debug: put the cursor on a locals row")
		return
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
	// Count Locals rows only (skip headers). Match by walking visible variable lines.
	idx := -1
	seen := -1
	start_looking := false
	total := buffer.line_count(&b.text)
	for row in 0 ..< total {
		off := buffer.offset_of_line(&b.text, row)
		end := buffer.line_end(&b.text, off)
		text, _ := buffer.text_slice(&b.text, off, end, context.temp_allocator)
		trimmed := strings.trim_space(text)
		if trimmed == "Locals" {
			start_looking = true
			continue
		}
		if !start_looking {
			continue
		}
		if trimmed == "Watches" || trimmed == "Stack" || trimmed == "Threads" || trimmed == "Output" {
			break
		}
		if len(trimmed) == 0 {
			continue
		}
		seen += 1
		if row == line {
			idx = seen
			break
		}
	}
	if idx < 0 || idx >= len(s.variables) {
		log_message(e, "debug: no expandable variable on this line")
		return
	}
	v := s.variables[idx]
	if v.ref <= 0 {
		log_message(e, "debug: variable has no children")
		return
	}
	_ = dap_client.expand(s, v.ref)
}

debug_switch_thread :: proc(e: ^Editor) -> bool {
	s := e.debug.session
	if s == nil || s.state != .Stopped {
		log_message(e, "debug: no stopped session")
		return false
	}
	if len(s.threads) == 0 {
		dap_client.refresh_threads(s)
		log_message(e, "debug: refreshing threads…")
		return false
	}
	log_message(e, "debug: thread picker not wired")
	return false
}

debug_switch_stack_frame :: proc(e: ^Editor) -> bool {
	s := e.debug.session
	if s == nil || s.state != .Stopped || len(s.frames) == 0 {
		log_message(e, "debug: no stack frames")
		return false
	}
	log_message(e, "debug: stack frame picker not wired")
	return false
}

@(private)
debug_reevaluate_watches :: proc(e: ^Editor) {
	s := e.debug.session
	if s == nil || s.state != .Stopped || len(e.debug.watches) == 0 {
		return
	}
	e.debug.watch_pending = 0
	for w in e.debug.watches {
		if dap_client.evaluate(s, w, "watch") {
			e.debug.watch_pending += 1
		}
	}
}

@(private)
debug_apply_eval :: proc(e: ^Editor) {
	s := e.debug.session
	if s == nil || s.eval_seq == e.debug.seen_eval {
		return
	}
	e.debug.seen_eval = s.eval_seq
	expr := s.eval.expression
	result := s.eval.result
	if !s.eval.ok {
		result = strings.concatenate({"error: ", result}, context.temp_allocator)
	}
	// Update a matching watch value when present.
	for w, i in e.debug.watches {
		if w == expr {
			for len(e.debug.watch_values) <= i {
				append(&e.debug.watch_values, strings.clone("", e.model.allocator))
			}
			delete(e.debug.watch_values[i], e.model.allocator)
			e.debug.watch_values[i] = strings.clone(result, e.model.allocator)
			if e.debug.watch_pending > 0 {
				e.debug.watch_pending -= 1
			}
			debug_refresh_surfaces(e)
			return
		}
	}
	line := fmt.tprintf("%s => %s", expr, result)
	debug_fill_repl(e, line)
	notify_simple(e, "debug", .Info if s.eval.ok else .Error, "Evaluate", line)
	debug_refresh_surfaces(e)
}

// Per frame: reads the adapter; on a stop jumps to the frame and refreshes surfaces.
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
	debug_apply_eval(e)
	if s.state == .Stopped && s.stop_seq != e.debug.seen_stop {
		e.debug.seen_stop = s.stop_seq
		if len(s.frames) > 0 {
			frame := s.frames[s.frame_index]
			if len(frame.path) > 0 {
				debug_clear_stopped(e)
				e.debug.stopped_path = model.normalize_path(frame.path, e.model.allocator)
				e.debug.stopped_line = max(frame.line - 1, 0)
				open_location(e, frame.path, frame.line - 1, max(frame.col - 1, 0))
			}
		}
		debug_reevaluate_watches(e)
		debug_refresh_surfaces(e)
	}
	if s.state == .Ended {
		code := s.exit_code
		debug_fill_view(e)
		debug_stop(e)
		notify_simple(e, "debug", .Info, fmt.tprintf("Debugging ended (exit code %d)", code), "*debug* has the output")
	}
}

@(private)
debug_destroy :: proc(e: ^Editor) {
	debug_stop(e)
	for path, list in e.debug.breakpoints {
		delete(path, e.model.allocator)
		for bp in list {
			debug_bp_free(bp, e.model.allocator)
		}
		delete(list)
	}
	delete(e.debug.breakpoints)
	debug_forget_launch(e)
	if e.debug.last_config_owned {
		debug_config_free(e.debug.last_config, e.model.allocator)
	}
	for record in e.debug.history {
		debug_record_free(record, e.model.allocator)
	}
	delete(e.debug.history)
	for w in e.debug.watches {
		delete(w, e.model.allocator)
	}
	delete(e.debug.watches)
	for v in e.debug.watch_values {
		delete(v, e.model.allocator)
	}
	delete(e.debug.watch_values)
	e.debug = {}
}
