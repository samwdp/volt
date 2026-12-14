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
	// Draft text for the Expressions input row (owned bytes; no `> ` prefix).
	expr_draft: [dynamic]u8,
	// Pending attach process id from `:DebugAttach`.
	attach_pid: int,
	// Rows for `Picker_Source.Dap_Configs` (owned configs; cleared when the picker closes/selects).
	pending_configs: [dynamic]Debug_Configuration,
	// Debug Layout: three-pane Breakpoints | editor | Locals (Rust install_debug_layout).
	layout_active:        bool,
	layout_created:       int, // panes appended for the layout
	layout_saved_count:   int,
	layout_saved_active:  int,
	layout_saved_split:   model.Split_Orientation,
	layout_saved_buffers: [MAX_PANES]model.Buffer_Id,
	// Parallel to *locals* lines for Enter / expand (like git status rows).
	local_rows: [dynamic]Debug_Local_Row,
}

Debug_Adapter_Launch :: struct {
	cmd:       string,
	args:      []string,
	transport: dap_client.Transport,
	tcp_host:  string,
	tcp_port:  int,
	ok:        bool,
}

// Adapter command line for `program`, chosen from the DAP catalog by extension then PATH fallbacks.
@(private)
debug_adapter :: proc(program: string) -> Debug_Adapter_Launch {
	if spec, found := debug_adapter_for_program(program); found {
		if launch := debug_launch_from_spec(spec); launch.ok {
			return launch
		}
		// Preferred adapter missing: try other catalog entries that claim the same extension.
		ext := strings.trim_left(strings.to_lower(filepath.ext(program), context.temp_allocator), ".")
		for other in DEBUG_ADAPTERS {
			if other.id == spec.id {
				continue
			}
			for candidate in other.extensions {
				if candidate == ext {
					if launch := debug_launch_from_spec(other); launch.ok {
						return launch
					}
					break
				}
			}
		}
	}
	// Extensionless native programs: lldb → codelldb → gdb.
	ext := strings.trim_left(strings.to_lower(filepath.ext(program), context.temp_allocator), ".")
	if len(ext) == 0 {
		for id in ([]string{"lldb", "codelldb", "gdb"}) {
			spec, found := debug_adapter_by_id(id)
			if !found {
				continue
			}
			if launch := debug_launch_from_spec(spec); launch.ok {
				return launch
			}
		}
	}
	return {}
}

@(private)
debug_resolve_adapter_id :: proc(adapter_id: string) -> Debug_Adapter_Launch {
	spec, found := debug_adapter_by_id(adapter_id)
	if !found {
		return {}
	}
	return debug_launch_from_spec(spec)
}

@(private)
debug_launch_from_spec :: proc(spec: Debug_Adapter_Spec) -> Debug_Adapter_Launch {
	launch: Debug_Adapter_Launch
	launch.transport = .Tcp if spec.transport == .Tcp else .Stdio
	launch.tcp_host = spec.tcp_host if len(spec.tcp_host) > 0 else "127.0.0.1"
	launch.tcp_port = spec.tcp_port if spec.tcp_port > 0 else 13000
	args := make([]string, len(spec.args), context.temp_allocator)
	for arg, i in spec.args {
		args[i] = arg
	}
	launch.args = args

	if spec.id == "debugpy" {
		py_args := make([]string, 2, context.temp_allocator)
		py_args[0], py_args[1] = "-m", "debugpy.adapter"
		launch.args = py_args
		if py, found := resolve_debug_adapter_program(spec.program, spec.id, context.temp_allocator); found {
			lower := strings.to_lower(py, context.temp_allocator)
			if strings.has_suffix(lower, "python") || strings.has_suffix(lower, "python.exe") {
				launch.cmd = py
				launch.ok = true
				return launch
			}
			pkg := settings.volt_dap_package_dir(spec.id, context.temp_allocator)
			venv_py := install_venv_python(pkg, context.temp_allocator)
			if os.exists(venv_py) {
				launch.cmd = venv_py
				launch.ok = true
				return launch
			}
		}
		launch.cmd = "python" when ODIN_OS == .Windows else "python3"
		launch.ok = true
		return launch
	}

	if path, found := resolve_debug_adapter_program(spec.program, spec.id, context.temp_allocator); found {
		launch.cmd = path
		launch.ok = true
		return launch
	}
	return {}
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
	config := configuration
	needs_csharp :=
		debug_is_csharp_source(config.program) ||
		(debug_adapter_is_dotnet(config.adapter_id) && !debug_is_dotnet_assembly(config.program)) ||
		(debug_adapter_is_dotnet(adapter) && !debug_is_dotnet_assembly(config.program))
	if needs_csharp {
		if !debug_prepare_csharp_launch(e, &config) {
			return false
		}
	}
	if len(config.compile_command) > 0 {
		if !debug_run_compile(e, config.compile_command, config.cwd) {
			return false
		}
	}
	debug_stop(e)
	resolved: Debug_Adapter_Launch
	explicit_adapter := len(adapter) > 0 || len(config.adapter_id) > 0
	if len(adapter) > 0 {
		resolved = {
			cmd = adapter,
			args = adapter_args,
			transport = .Stdio,
			ok = true,
		}
		if spec, found := debug_adapter_by_id(adapter); found {
			if launch := debug_launch_from_spec(spec); launch.ok {
				resolved = launch
			} else {
				resolved.ok = false
				resolved.transport = .Tcp if spec.transport == .Tcp else .Stdio
				resolved.tcp_host = spec.tcp_host if len(spec.tcp_host) > 0 else "127.0.0.1"
				resolved.tcp_port = spec.tcp_port if spec.tcp_port > 0 else 13000
				if len(adapter_args) == 0 && len(spec.args) > 0 {
					args := make([]string, len(spec.args), context.temp_allocator)
					for arg, i in spec.args {
						args[i] = arg
					}
					resolved.args = args
				}
			}
		}
	} else if len(config.adapter_id) > 0 {
		resolved = debug_resolve_adapter_id(config.adapter_id)
	}
	if !resolved.ok && !explicit_adapter {
		resolved = debug_adapter(config.program)
	}
	if !resolved.ok {
		wanted := adapter if len(adapter) > 0 else config.adapter_id
		if len(wanted) > 0 {
			log_message(
				e,
				fmt.tprintf(
					"debug: adapter %q not found (install via dap.install-server, or put it on PATH)",
					wanted,
				),
			)
		} else {
			log_message(e, "debug: no debug adapter found (install via dap.install-server: debugpy, codelldb, netcoredbg; or put gdb/lldb-dap/sharpdbg on PATH)")
		}
		return false
	}
	tag := process.Workspace_Tag(int(workspace.id))
	ok: bool
	session: ^dap_client.Session
	switch config.request {
	case .Launch:
		launch := dap_client.Launch {
			program = config.program,
			args    = config.args,
			cwd     = config.cwd,
		}
		if strings.has_suffix(config.program, ".py") {
			launch.extra = `"console":"internalConsole"`
		}
		if debug_is_dotnet_assembly(config.program) || debug_adapter_is_dotnet(config.adapter_id) || debug_adapter_is_dotnet(adapter) {
			launch.type = "coreclr"
		}
		if resolved.transport == .Tcp {
			session, ok = dap_client.start_tcp(
				&e.processes,
				resolved.cmd,
				resolved.args,
				resolved.tcp_host,
				resolved.tcp_port,
				launch,
				tag,
				e.model.allocator,
			)
		} else {
			session, ok = dap_client.start(&e.processes, resolved.cmd, resolved.args, launch, tag, e.model.allocator)
		}
	case .Attach:
		pid := config.process_id
		if pid == 0 {
			pid = e.debug.attach_pid
		}
		if pid == 0 {
			log_message(e, "debug: attach needs a process id (:DebugAttach <pid>)")
			return false
		}
		attach := dap_client.Attach{process_id = pid, cwd = config.cwd}
		if resolved.transport == .Tcp {
			session, ok = dap_client.start_attach_tcp(
				&e.processes,
				resolved.cmd,
				resolved.args,
				resolved.tcp_host,
				resolved.tcp_port,
				attach,
				tag,
				e.model.allocator,
			)
		} else {
			session, ok = dap_client.start_attach(
				&e.processes,
				resolved.cmd,
				resolved.args,
				attach,
				tag,
				e.model.allocator,
			)
		}
	}
	if !ok {
		log_message(e, fmt.tprintf("debug: cannot start %s", resolved.cmd))
		return false
	}
	e.debug.session = session
	e.debug.seen_stop = 0
	e.debug.seen_eval = 0
	debug_sync_all(e)
	command_line := command_line_override
	if len(command_line) == 0 {
		command_line = debug_command_line_from_config(config, context.temp_allocator)
	}
	remembered_adapter := adapter if len(adapter) > 0 else config.adapter_id
	debug_remember_launch(e, remembered_adapter, resolved.args, command_line)
	debug_history_record(
		e,
		config.adapter_id if len(config.adapter_id) > 0 else filepath.base(resolved.cmd),
		resolved.args,
		config,
	)
	notify_simple(
		e,
		"debug",
		.Info,
		fmt.tprintf("Debugging %s", filepath.base(config.program if len(config.program) > 0 else "attach")),
		resolved.cmd,
	)
	_ = debug_install_layout(e)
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
		debug_teardown_layout(e)
		return
	}
	dap_client.destroy(e.debug.session)
	e.debug.session = nil
	debug_clear_stopped(e)
	debug_teardown_layout(e)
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
	debug_clear_pending_configs(e)
	for record in e.debug.history {
		append(&e.debug.pending_configs, debug_config_clone(record.configuration, e.model.allocator))
	}
	if len(e.debug.pending_configs) == 1 {
		config := debug_config_clone(e.debug.pending_configs[0], context.temp_allocator)
		debug_clear_pending_configs(e)
		return debug_start_configuration(e, config)
	}
	return open_picker(e, .Dap_Configs)
}

debug_start_picker :: proc(e: ^Editor) -> bool {
	debug_clear_pending_configs(e)
	candidates := debug_collect_candidates(e, context.temp_allocator)
	for c in candidates {
		append(&e.debug.pending_configs, debug_config_clone(c.configuration, e.model.allocator))
	}
	if len(e.debug.pending_configs) == 0 {
		clear(&e.vim.search_input)
		append(&e.vim.search_input, ..transmute([]u8)string("debug "))
		e.vim.pending_kind = .Ex_Command
		log_message(e, "debug: no configs — enter :debug <program> [args…]")
		return true
	}
	if len(e.debug.pending_configs) == 1 {
		config := debug_config_clone(e.debug.pending_configs[0], context.temp_allocator)
		debug_clear_pending_configs(e)
		return debug_start_configuration(e, config)
	}
	return open_picker(e, .Dap_Configs)
}

@(private)
debug_clear_pending_configs :: proc(e: ^Editor) {
	for c in e.debug.pending_configs {
		debug_config_free(c, e.model.allocator)
	}
	clear(&e.debug.pending_configs)
}

fill_dap_config_rows :: proc(e: ^Editor) {
	for config, i in e.debug.pending_configs {
		label := picker_own_printf(e, "%s  %s", config.name, config.program)
		append(&e.picker.items, Picker_Row{label = label, index = i, line = 0})
	}
}

select_dap_config_row :: proc(e: ^Editor, row: Picker_Row) -> bool {
	if row.index < 0 || row.index >= len(e.debug.pending_configs) {
		debug_clear_pending_configs(e)
		return false
	}
	config := debug_config_clone(e.debug.pending_configs[row.index], context.temp_allocator)
	debug_clear_pending_configs(e)
	return debug_start_configuration(e, config)
}

// Starts with a catalog adapter id. Uses the focused file when present; otherwise opens `:debug `.
debug_start_named_adapter :: proc(e: ^Editor, adapter_id: string) -> bool {
	spec, found := debug_adapter_by_id(adapter_id)
	if !found {
		log_message(e, fmt.tprintf("debug: unknown adapter %q", adapter_id))
		return false
	}
	b := model.focused_buffer(&e.model)
	if b != nil && b.kind == .File && len(b.path) > 0 {
		workspace := model.active_workspace(&e.model)
		cwd := ""
		if workspace != nil {
			cwd = workspace.root
		}
		config := Debug_Configuration {
			name       = spec.id,
			request    = .Launch,
			program    = b.path,
			cwd        = cwd,
			adapter_id = spec.id,
		}
		return debug_start_configuration(e, config)
	}
	clear(&e.vim.search_input)
	append(&e.vim.search_input, ..transmute([]u8)string("debug "))
	e.vim.pending_kind = .Ex_Command
	log_message(e, fmt.tprintf("debug: set adapter %s — enter a program", spec.id))
	// Remember adapter for the forthcoming `:debug` via last_adapter so restart/continue paths can reuse it.
	delete(e.debug.last_adapter, e.model.allocator)
	e.debug.last_adapter = strings.clone(spec.id, e.model.allocator)
	return true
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
	if launch := debug_adapter(program if len(program) > 0 else "a.out"); !launch.ok {
		log_message(e, "debug: no adapter for attach")
		return false
	}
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
	idx := len(e.debug.watches) - 1
	if b := model.focused_buffer(&e.model); b != nil && (b.kind == .Dap_Locals || b.name == DEBUG_LOCALS_BUFFER) {
		line, _ := buffer.line_col(&b.text, b.text.cursor)
		if line >= 0 && line < len(e.debug.local_rows) {
			row := e.debug.local_rows[line]
			if row.kind == .Watch && row.var_index >= 0 && row.var_index < len(e.debug.watches) {
				idx = row.var_index
			}
		}
	}
	delete(e.debug.watches[idx], e.model.allocator)
	ordered_remove(&e.debug.watches, idx)
	if idx < len(e.debug.watch_values) {
		delete(e.debug.watch_values[idx], e.model.allocator)
		ordered_remove(&e.debug.watch_values, idx)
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
	if b == nil {
		return
	}
	if b.kind == .Dap_Locals || b.name == DEBUG_LOCALS_BUFFER {
		dap_locals_activate_row(e, b)
		return
	}
	if b.name != DEBUG_BUFFER {
		log_message(e, "debug: put the cursor on a locals row")
		return
	}
	line, _ := buffer.line_col(&b.text, b.text.cursor)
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
		if trimmed == "Expressions" || trimmed == "Watches" || trimmed == "Stack" || trimmed == "Threads" || trimmed == "Output" {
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
		location_changed := false
		if len(s.frames) > 0 {
			frame := s.frames[s.frame_index]
			if len(frame.path) > 0 {
				path := model.normalize_path(frame.path, e.model.allocator)
				line := max(frame.line - 1, 0)
				if path != e.debug.stopped_path || line != e.debug.stopped_line {
					debug_clear_stopped(e)
					e.debug.stopped_path = path
					e.debug.stopped_line = line
					location_changed = true
					debug_focus_editor_pane(e)
					open_location(e, frame.path, line, max(frame.col - 1, 0))
				} else {
					delete(path, e.model.allocator)
				}
			}
		}
		if location_changed {
			debug_reevaluate_watches(e)
		}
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
	debug_clear_pending_configs(e)
	delete(e.debug.pending_configs)
	delete(e.debug.local_rows)
	delete(e.debug.expr_draft)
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
