#+build windows
// Windows platform layer for the Process Registry: Win32 pipes, Job Objects, and ConPTY terminals.
// Implements the `platform_*` contract used by process.odin (see its header).
package process

import "core:os"
import "core:path/filepath"
import "core:strings"
import win32 "core:sys/windows"

// Pipe buffer hint so full-document LSP didChange fits more often before the outbox kicks in.
PIPE_BUFFER_HINT :: 256 * 1024

// Win32 handles of an Owned Process. `job` holds the whole process tree (nil when the OS could not
// provide one). `pty` is set only for terminals (ConPTY).
Owned_Process_Native :: struct {
	process: win32.HANDLE,
	job:     win32.HANDLE,
	stdin:   win32.HANDLE,
	stdout:  win32.HANDLE,
	stderr:  win32.HANDLE,
	pty:     win32.HANDLE,
}

Stdin_Handle :: win32.HANDLE
Stream_Handle :: win32.HANDLE

platform_handle_valid :: proc(handle: Stdin_Handle) -> bool {
	return handle != nil
}

platform_launch :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, ok: bool) {
	return launch_windows(r, spec)
}

platform_launch_terminal :: proc(
	r: ^Process_Registry,
	spec: Process_Launch,
	cols, rows: int,
) -> (
	id: Owned_Process_Id,
	ok: bool,
) {
	return launch_pty_windows(r, spec, cols, rows)
}

platform_resize_terminal :: proc(r: ^Process_Registry, id: Owned_Process_Id, cols, rows: int) -> bool {
	return resize_pty_windows(r, id, cols, rows)
}

platform_resolve_program :: proc(program: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	if len(program) == 0 {
		return "", false
	}
	// GUI hosts often lack fnm/nvm Node on PATH; enrich once before lookup.
	ensure_host_path_enriched()
	// Absolute / relative path with separators: use as-is when the file exists.
	if strings.contains_any(program, "/\\") || (len(program) >= 2 && program[1] == ':') {
		native, _ := strings.replace_all(program, "/", "\\", context.temp_allocator)
		if os.exists(native) {
			return strings.clone(native, allocator), true
		}
		return "", false
	}
	if found := search_path_program(program, allocator); found != "" {
		return found, true
	}
	// Well-known Grok / legacy agent shims (GUI apps often miss the user PATH entry).
	if program == "grok" || program == "agent" {
		if local, found := os.lookup_env("LOCALAPPDATA", context.temp_allocator); found && local != "" {
			shim := "grok.cmd" if program == "grok" else "agent.cmd"
			candidate, _ := filepath.join({local, "cursor-agent", shim}, context.temp_allocator)
			if os.exists(candidate) {
				return strings.clone(candidate, allocator), true
			}
		}
		if home, found := os.lookup_env("USERPROFILE", context.temp_allocator); found && home != "" {
			names: []string
			if program == "grok" {
				names = {"grok.cmd", "grok.exe", "agent-host.exe"}
			} else {
				names = {"agent.cmd", "agent.exe"}
			}
			for name in names {
				candidate, _ := filepath.join({home, ".grok", "bin", name}, context.temp_allocator)
				if os.exists(candidate) {
					return strings.clone(candidate, allocator), true
				}
			}
		}
	}
	return "", false
}

platform_observe_exit :: proc(entry: ^Owned_Process) {
	if entry.exited || entry.process == nil {
		return
	}
	if win32.WaitForSingleObject(entry.process, 0) != win32.WAIT_OBJECT_0 {
		return
	}
	code: u32
	if win32.GetExitCodeProcess(entry.process, &code) == true {
		entry.exit_code = int(code)
	} else {
		entry.exit_code = -1
	}
	entry.exited = true
	entry.running = false
	win32.CloseHandle(entry.process)
	entry.process = nil
}

// Terminates the process tree without closing pipes yet (writer may still hold stdin).
platform_kill_tree :: proc(entry: ^Owned_Process) {
	if entry.job != nil {
		job_kill(entry.job)
	} else if entry.process != nil {
		win32.TerminateProcess(entry.process, 1)
	}
}

// Kills the process tree, waits briefly, then closes every handle.
platform_release :: proc(entry: ^Owned_Process) {
	if entry.job != nil {
		job_kill(entry.job)
		entry.job = nil
	}
	if entry.process != nil {
		win32.TerminateProcess(entry.process, 1)
		win32.WaitForSingleObject(entry.process, 2000)
		win32.CloseHandle(entry.process)
		entry.process = nil
	}
	platform_close_pipes(entry)
}

platform_close_pipes :: proc(entry: ^Owned_Process) {
	if entry.stdin != nil {
		win32.CloseHandle(entry.stdin)
		entry.stdin = nil
	}
	if entry.stdout != nil {
		win32.CloseHandle(entry.stdout)
		entry.stdout = nil
	}
	if entry.stderr != nil {
		win32.CloseHandle(entry.stderr)
		entry.stderr = nil
	}
	// After the output end is closed, so the pseudo console cannot block on unread output.
	if entry.pty != nil {
		close_pseudo_console(entry.pty)
		entry.pty = nil
	}
}

// Reads whatever is buffered on a pipe without blocking.
platform_read_available :: proc(handle: Stream_Handle, dst: ^[dynamic]u8) {
	read_pipe(handle, dst)
}

// Writes all of `data` to a pipe. Runs on the stdin writer thread only.
platform_write_blocking :: proc(handle: Stdin_Handle, data: []u8) {
	if handle == nil || len(data) == 0 {
		return
	}
	offset := 0
	for offset < len(data) {
		written: u32
		remaining := len(data) - offset
		if win32.WriteFile(handle, raw_data(data[offset:]), u32(remaining), &written, nil) == false || written == 0 {
			return
		}
		offset += int(written)
	}
}

@(private)
search_path_program :: proc(program: string, allocator := context.allocator) -> string {
	path_env, ok := os.lookup_env("PATH", context.temp_allocator)
	if !ok || path_env == "" {
		return ""
	}
	pathext, ext_ok := os.lookup_env("PATHEXT", context.temp_allocator)
	if !ext_ok || pathext == "" {
		pathext = ".COM;.EXE;.BAT;.CMD"
	}
	exts: [dynamic]string
	exts.allocator = context.temp_allocator
	// PATHEXT first (cmd.exe / CreateProcess rules). Bare name last: Node/fnm ship
	// extensionless `npm`/`npx` bash shims beside `npm.cmd`/`npx.cmd`; picking the
	// shim makes CreateProcess fail with a useless "not recognized" style error.
	for part in strings.split(pathext, ";", context.temp_allocator) {
		e := strings.trim_space(part)
		if len(e) == 0 {
			continue
		}
		if e[0] != '.' {
			e = strings.concatenate({".", e}, context.temp_allocator)
		}
		append(&exts, strings.to_upper(e, context.temp_allocator))
	}
	append(&exts, "")
	for dir in strings.split(path_env, ";", context.temp_allocator) {
		d := strings.trim_space(dir)
		if len(d) == 0 {
			continue
		}
		for ext in exts {
			name := program if ext == "" else strings.concatenate({program, ext}, context.temp_allocator)
			candidate, _ := filepath.join({d, name}, context.temp_allocator)
			if os.exists(candidate) {
				return strings.clone(candidate, allocator)
			}
		}
	}
	return ""
}

@(private)
launch_windows :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, ok: bool) {
	resolved, resolved_ok := platform_resolve_program(spec.program, context.temp_allocator)
	if !resolved_ok {
		return 0, false
	}
	program := resolved
	args := spec.args
	// npm.cmd lifecycle scripts need sibling node.exe on a short PATH.
	previous_path, had_path := "", false
	path_overridden := false
	if sibling := sibling_node_path_for_program(resolved, context.temp_allocator); len(sibling) > 0 {
		previous_path, had_path = os.lookup_env("PATH", context.temp_allocator)
		_ = os.set_env("PATH", sibling)
		path_overridden = true
	}
	// Batch files need cmd.exe when stdin/stdout are redirected pipes.
	lower := strings.to_lower(program, context.temp_allocator)
	if strings.has_suffix(lower, ".cmd") || strings.has_suffix(lower, ".bat") {
		wrapped := make([]string, 2 + len(spec.args), context.temp_allocator)
		wrapped[0] = "/c"
		wrapped[1] = program
		for a, i in spec.args {
			wrapped[2 + i] = a
		}
		program = "cmd.exe"
		args = wrapped
	}
	argv := make([dynamic]string, 0, 1 + len(args), context.temp_allocator)
	append(&argv, program)
	append(&argv, ..args)
	line := quote_command(argv[:])
	defer delete(line)

	stdin_r, stdin_w, stdin_ok := open_input_pipe()
	if !stdin_ok {
		if path_overridden {
			restore_host_path(previous_path, had_path)
		}
		return 0, false
	}
	stdout_r, stdout_w, stdout_ok := open_pipe()
	if !stdout_ok {
		if path_overridden {
			restore_host_path(previous_path, had_path)
		}
		close_handle(stdin_r)
		close_handle(stdin_w)
		return 0, false
	}
	stderr_r, stderr_w, stderr_ok := open_pipe()
	if !stderr_ok {
		if path_overridden {
			restore_host_path(previous_path, had_path)
		}
		close_handle(stdin_r)
		close_handle(stdin_w)
		close_handle(stdout_r)
		close_handle(stdout_w)
		return 0, false
	}

	command_w := win32.utf8_to_wstring(line)
	cwd_w: win32.wstring
	if spec.cwd != "" {
		native, _ := strings.replace_all(spec.cwd, "/", "\\", context.temp_allocator)
		cwd_w = win32.utf8_to_wstring(native)
	}
	si := win32.STARTUPINFOW {
		cb         = size_of(win32.STARTUPINFOW),
		dwFlags    = win32.STARTF_USESTDHANDLES,
		hStdInput  = stdin_r,
		hStdOutput = stdout_w,
		hStdError  = stderr_w,
	}
	pi: win32.PROCESS_INFORMATION
	created := win32.CreateProcessW(
		nil,
		auto_cast command_w,
		nil,
		nil,
		win32.TRUE,
		win32.CREATE_NO_WINDOW | win32.CREATE_SUSPENDED,
		nil,
		cwd_w,
		&si,
		&pi,
	)
	if path_overridden {
		restore_host_path(previous_path, had_path)
	}
	close_handle(stdin_r)
	close_handle(stdout_w)
	close_handle(stderr_w)
	if created == false {
		close_handle(stdin_w)
		close_handle(stdout_r)
		close_handle(stderr_r)
		return 0, false
	}
	// Adopted before it runs, so no descendant can escape the Job Object.
	job := job_adopt(pi.hProcess)
	win32.ResumeThread(pi.hThread)
	close_handle(pi.hThread)

	id = register(
		r,
		spec,
		Owned_Process {
			native = {
				process = pi.hProcess,
				job = job,
				stdin = stdin_w,
				stdout = stdout_r,
				stderr = stderr_r,
			},
			running = true,
		},
	)
	return id, true
}

@(private)
quote_command :: proc(args: []string) -> string {
	b := strings.builder_make()
	for arg, i in args {
		if i > 0 {
			strings.write_byte(&b, ' ')
		}
		write_quoted_arg(&b, arg)
	}
	line := strings.clone(strings.to_string(b))
	strings.builder_destroy(&b)
	return line
}

@(private)
write_quoted_arg :: proc(b: ^strings.Builder, arg: string) {
	plain := len(arg) > 0
	if plain {
		for ch in arg {
			if ch == ' ' || ch == '\t' || ch == '"' {
				plain = false
				break
			}
		}
	}
	if plain {
		strings.write_string(b, arg)
		return
	}

	strings.write_byte(b, '"')
	slashes := 0
	for ch in arg {
		if ch == '\\' {
			slashes += 1
			continue
		}
		if ch == '"' {
			for _ in 0 ..< slashes * 2 + 1 {
				strings.write_byte(b, '\\')
			}
			strings.write_byte(b, '"')
			slashes = 0
			continue
		}
		for _ in 0 ..< slashes {
			strings.write_byte(b, '\\')
		}
		slashes = 0
		strings.write_rune(b, ch)
	}
	for _ in 0 ..< slashes * 2 {
		strings.write_byte(b, '\\')
	}
	strings.write_byte(b, '"')
}

@(private)
open_pipe :: proc() -> (read, write: win32.HANDLE, ok: bool) {
	sa := win32.SECURITY_ATTRIBUTES {
		nLength        = size_of(win32.SECURITY_ATTRIBUTES),
		bInheritHandle = true,
	}
	if win32.CreatePipe(&read, &write, &sa, PIPE_BUFFER_HINT) == false {
		return nil, nil, false
	}
	if win32.SetHandleInformation(read, win32.HANDLE_FLAG_INHERIT, 0) == false {
		close_handle(read)
		close_handle(write)
		return nil, nil, false
	}
	return read, write, true
}

@(private)
close_handle :: proc(handle: win32.HANDLE) {
	if handle != nil && handle != win32.INVALID_HANDLE_VALUE {
		win32.CloseHandle(handle)
	}
}

@(private)
open_input_pipe :: proc() -> (read, write: win32.HANDLE, ok: bool) {
	sa := win32.SECURITY_ATTRIBUTES {
		nLength        = size_of(win32.SECURITY_ATTRIBUTES),
		bInheritHandle = true,
	}
	if win32.CreatePipe(&read, &write, &sa, PIPE_BUFFER_HINT) == false {
		return nil, nil, false
	}
	if win32.SetHandleInformation(write, win32.HANDLE_FLAG_INHERIT, 0) == false {
		close_handle(read)
		close_handle(write)
		return nil, nil, false
	}
	return read, write, true
}

@(private)
read_pipe :: proc(handle: win32.HANDLE, dst: ^[dynamic]u8) {
	if handle == nil {
		return
	}
	for {
		available: u32
		if win32.PeekNamedPipe(handle, nil, 0, nil, &available, nil) == false {
			return
		}
		if available == 0 {
			return
		}
		buf: [512]u8
		want := available if available < len(buf) else u32(len(buf))
		n: u32
		if win32.ReadFile(handle, raw_data(buf[:]), want, &n, nil) == false || n == 0 {
			return
		}
		append(dst, ..buf[:int(n)])
	}
}
