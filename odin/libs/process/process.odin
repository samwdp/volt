// Package process is the Process Registry. Process Launch is the only way to start an Owned Process.
package process

import "base:runtime"
import "core:strings"
import "core:time"
import win32 "core:sys/windows"

// Primary key of an Owned Process in the Process Registry.
Owned_Process_Id :: distinct int

// Workspace tag stored on an Owned Process.
Workspace_Tag :: distinct int

// Process Launch description. Empty share_key means the process is not shared.
Process_Launch :: struct {
	program:   string,
	args:      []string,
	workspace: Workspace_Tag,
	share_key: string,
	// Working directory of the process; empty inherits the editor's.
	cwd:       string,
}

Process_Registry :: struct {
	entries:   [dynamic]Owned_Process,
	next_id:   Owned_Process_Id,
	allocator: runtime.Allocator,
}

Owned_Process :: struct {
	id:        Owned_Process_Id,
	workspace: Workspace_Tag,
	share_key: string,
	process:   win32.HANDLE,
	stdin:     win32.HANDLE,
	stdout:    win32.HANDLE,
	stderr:    win32.HANDLE,
	// Pseudo console of a terminal; nil for pipe-backed processes.
	pty:       win32.HANDLE,
	running:   bool,
	exited:    bool,
	exit_code: int,
}

init :: proc(r: ^Process_Registry, allocator := context.allocator) {
	r^ = {
		allocator = allocator,
	}
	r.entries.allocator = allocator
}

destroy :: proc(r: ^Process_Registry) {
	for &entry in r.entries {
		release(&entry)
		if len(entry.share_key) > 0 {
			delete(entry.share_key, r.allocator)
		}
	}
	delete(r.entries)
	r^ = {}
}

// Starts `spec` and registers the Owned Process. False when the program is empty or the OS spawn fails.
launch :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, ok: bool) {
	if r == nil || len(spec.program) == 0 {
		return 0, false
	}
	when ODIN_OS != .Windows {
		return 0, false
	} else {
		return launch_windows(r, spec)
	}
}

// Starts `spec` on a pseudo console of `cols` x `rows` and registers the Owned Process.
// `write` feeds its terminal input; `drain` returns its terminal output, VT sequences included.
launch_terminal :: proc(
	r: ^Process_Registry,
	spec: Process_Launch,
	cols := 80,
	rows := 24,
) -> (
	id: Owned_Process_Id,
	ok: bool,
) {
	if r == nil || len(spec.program) == 0 {
		return 0, false
	}
	when ODIN_OS != .Windows {
		return 0, false
	} else {
		return launch_pty_windows(r, spec, cols, rows)
	}
}

// Runs `program` to completion and returns combined stdout/stderr. Not an Owned Process.
capture :: proc(
	program: string,
	args: []string,
	timeout := 10 * time.Second,
	allocator := context.allocator,
) -> (
	text: string,
	exit_code: int,
	ok: bool,
) {
	r: Process_Registry
	init(&r, allocator)
	defer destroy(&r)
	id := launch(&r, {program = program, args = args}) or_return
	builder := strings.builder_make(allocator)
	start := time.now()
	for time.since(start) < timeout {
		chunk := drain(&r, id, allocator) or_return
		if len(chunk) > 0 {
			strings.write_string(&builder, chunk)
			delete(chunk, allocator)
		}
		_, exited, code, found := query(&r, id)
		if found && exited {
			chunk = drain(&r, id, allocator) or_return
			if len(chunk) > 0 {
				strings.write_string(&builder, chunk)
				delete(chunk, allocator)
			}
			return strings.to_string(builder), code, true
		}
		time.sleep(5 * time.Millisecond)
	}
	strings.builder_destroy(&builder)
	return "", -1, false
}

// Reads newly available stdout and stderr and updates the exited flag. `text` is owned by the caller.
drain :: proc(
	r: ^Process_Registry,
	id: Owned_Process_Id,
	allocator := context.allocator,
) -> (
	text: string,
	ok: bool,
) {
	entry := find(r, id)
	if entry == nil {
		return "", false
	}
	chunk: [dynamic]u8
	chunk.allocator = allocator
	when ODIN_OS == .Windows {
		read_pipe(entry.stdout, &chunk)
		read_pipe(entry.stderr, &chunk)
		if !entry.exited {
			observe_exit(entry)
			if entry.exited {
				read_pipe(entry.stdout, &chunk)
				read_pipe(entry.stderr, &chunk)
				close_pipes(entry)
			}
		}
	}
	if len(chunk) == 0 {
		delete(chunk)
		return "", true
	}
	text = strings.clone_from_bytes(chunk[:], allocator)
	delete(chunk)
	return text, true
}

// Writes bytes to an Owned Process stdin. The Process Registry remains sole owner of the pipe.
write :: proc(r: ^Process_Registry, id: Owned_Process_Id, text: string) -> bool {
	entry := find(r, id)
	if entry == nil || !entry.running || entry.stdin == nil {
		return false
	}
	when ODIN_OS != .Windows {
		return false
	} else {
		offset := 0
		for offset < len(text) {
			written: u32
			remaining := len(text) - offset
			if win32.WriteFile(
				entry.stdin,
				raw_data(text[offset:]),
				u32(remaining),
				&written,
				nil,
			) == false || written == 0 {
				return false
			}
			offset += int(written)
		}
		return true
	}
}

// Reads protocol stdout without mixing stderr into the byte stream.
// Stderr is drained and discarded so a noisy child cannot block.
drain_stdout :: proc(
	r: ^Process_Registry,
	id: Owned_Process_Id,
	allocator := context.allocator,
) -> (
	text: string,
	ok: bool,
) {
	entry := find(r, id)
	if entry == nil {
		return "", false
	}
	chunk: [dynamic]u8
	chunk.allocator = allocator
	discard: [dynamic]u8
	discard.allocator = context.temp_allocator
	defer delete(discard)
	when ODIN_OS == .Windows {
		read_pipe(entry.stdout, &chunk)
		read_pipe(entry.stderr, &discard)
		if !entry.exited {
			observe_exit(entry)
			if entry.exited {
				read_pipe(entry.stdout, &chunk)
				read_pipe(entry.stderr, &discard)
				close_pipes(entry)
			}
		}
	}
	if len(chunk) == 0 {
		delete(chunk)
		return "", true
	}
	text = strings.clone_from_bytes(chunk[:], allocator)
	delete(chunk)
	return text, true
}

// Terminates one Owned Process and keeps its final state observable in the registry.
terminate :: proc(r: ^Process_Registry, id: Owned_Process_Id) -> bool {
	entry := find(r, id)
	if entry == nil {
		return false
	}
	release(entry)
	entry.running = false
	entry.exited = true
	entry.exit_code = 1
	return true
}

// Last observed state. Call drain to refresh output and the exited flag.
query :: proc(
	r: ^Process_Registry,
	id: Owned_Process_Id,
) -> (
	running, exited: bool,
	exit_code: int,
	ok: bool,
) {
	entry := find(r, id)
	if entry == nil {
		return false, false, 0, false
	}
	return entry.running, entry.exited, entry.exit_code, true
}

@(private)
find :: proc(r: ^Process_Registry, id: Owned_Process_Id) -> ^Owned_Process {
	for &entry in r.entries {
		if entry.id == id {
			return &entry
		}
	}
	return nil
}

// Terminates the root process. Job-object tree kill belongs to Application Quit (#112).
@(private)
release :: proc(entry: ^Owned_Process) {
	when ODIN_OS == .Windows {
		if entry.process != nil {
			win32.TerminateProcess(entry.process, 1)
			win32.WaitForSingleObject(entry.process, 2000)
			win32.CloseHandle(entry.process)
			entry.process = nil
		}
		close_pipes(entry)
	}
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
	when ODIN_OS != .Windows {
		return nil, nil, false
	} else {
		sa := win32.SECURITY_ATTRIBUTES {
			nLength        = size_of(win32.SECURITY_ATTRIBUTES),
			bInheritHandle = true,
		}
		if win32.CreatePipe(&read, &write, &sa, 0) == false {
			return nil, nil, false
		}
		if win32.SetHandleInformation(read, win32.HANDLE_FLAG_INHERIT, 0) == false {
			close_handle(read)
			close_handle(write)
			return nil, nil, false
		}
		return read, write, true
	}
}

@(private)
close_handle :: proc(handle: win32.HANDLE) {
	when ODIN_OS == .Windows {
		if handle != nil && handle != win32.INVALID_HANDLE_VALUE {
			win32.CloseHandle(handle)
		}
	}
}

@(private)
close_pipes :: proc(entry: ^Owned_Process) {
	when ODIN_OS == .Windows {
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
}

@(private)
open_input_pipe :: proc() -> (read, write: win32.HANDLE, ok: bool) {
	when ODIN_OS != .Windows {
		return nil, nil, false
	} else {
		sa := win32.SECURITY_ATTRIBUTES {
			nLength        = size_of(win32.SECURITY_ATTRIBUTES),
			bInheritHandle = true,
		}
		if win32.CreatePipe(&read, &write, &sa, 0) == false {
			return nil, nil, false
		}
		if win32.SetHandleInformation(write, win32.HANDLE_FLAG_INHERIT, 0) == false {
			close_handle(read)
			close_handle(write)
			return nil, nil, false
		}
		return read, write, true
	}
}

@(private)
read_pipe :: proc(handle: win32.HANDLE, dst: ^[dynamic]u8) {
	when ODIN_OS == .Windows {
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
}

@(private)
observe_exit :: proc(entry: ^Owned_Process) {
	when ODIN_OS == .Windows {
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
}

@(private)
launch_windows :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, ok: bool) {
	when ODIN_OS != .Windows {
		return 0, false
	} else {
		argv := make([dynamic]string, 0, 1 + len(spec.args), context.temp_allocator)
		append(&argv, spec.program)
		append(&argv, ..spec.args)
		line := quote_command(argv[:])
		defer delete(line)

		stdin_r, stdin_w, stdin_ok := open_input_pipe()
		if !stdin_ok {
			return 0, false
		}
		stdout_r, stdout_w, stdout_ok := open_pipe()
		if !stdout_ok {
			close_handle(stdin_r)
			close_handle(stdin_w)
			return 0, false
		}
		stderr_r, stderr_w, stderr_ok := open_pipe()
		if !stderr_ok {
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
			win32.CREATE_NO_WINDOW,
			nil,
			cwd_w,
			&si,
			&pi,
		)
		close_handle(stdin_r)
		close_handle(stdout_w)
		close_handle(stderr_w)
		if created == false {
			close_handle(stdin_w)
			close_handle(stdout_r)
			close_handle(stderr_r)
			return 0, false
		}
		close_handle(pi.hThread)

		r.next_id += 1
		share_key := ""
		if len(spec.share_key) > 0 {
			share_key = strings.clone(spec.share_key, r.allocator)
		}
		append(
			&r.entries,
			Owned_Process {
				id        = r.next_id,
				workspace = spec.workspace,
				share_key = share_key,
				process   = pi.hProcess,
				stdin     = stdin_w,
				stdout    = stdout_r,
				stderr    = stderr_r,
				running   = true,
			},
		)
		return r.next_id, true
	}
}
