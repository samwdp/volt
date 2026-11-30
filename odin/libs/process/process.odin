// Package process is the Process Registry. Process Launch is the only way to start an Owned Process.
package process

import "base:runtime"
import "core:os"
import "core:path/filepath"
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
	// Workspaces this Owned Process serves. Workspace Close removes one; none left ends it.
	tags:      [dynamic]Workspace_Tag,
	share_key: string,
	process:   win32.HANDLE,
	// Job Object holding the whole process tree; nil when the OS could not provide one.
	job:       win32.HANDLE,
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
		forget(r, &entry)
	}
	delete(r.entries)
	r^ = {}
}

// Application Quit: one global teardown of the whole Process Registry. Every Owned Process tree
// is killed and forgotten, whatever its tags, so the registry is empty afterwards (and reusable).
// Returns how many Owned Processes were still running.
quit :: proc(r: ^Process_Registry) -> (terminated: int) {
	if r == nil {
		return 0
	}
	for &entry in r.entries {
		observe_exit(&entry)
		if entry.running {
			terminated += 1
		}
		release(&entry)
		forget(r, &entry)
	}
	clear(&r.entries)
	return terminated
}

// Workspace Close: removes `tag` from every Owned Process carrying it and kills those left with
// no tag. A Share Key process tagged by other Workspaces survives. Terminated entries stay
// observable. Returns how many Owned Processes were killed.
close_workspace :: proc(r: ^Process_Registry, tag: Workspace_Tag) -> (terminated: int) {
	if r == nil || tag == 0 {
		return 0
	}
	for &entry in r.entries {
		index := tag_index(&entry, tag)
		if index < 0 {
			continue
		}
		ordered_remove(&entry.tags, index)
		if len(entry.tags) > 0 {
			continue
		}
		observe_exit(&entry)
		if entry.running {
			terminated += 1
		}
		release(&entry)
		if !entry.exited {
			entry.running = false
			entry.exited = true
			entry.exit_code = 1
		}
	}
	return terminated
}

// Number of Owned Processes in the Process Registry, running or not.
count :: proc(r: ^Process_Registry) -> int {
	return len(r.entries) if r != nil else 0
}

// True when the Owned Process is tagged with `tag`.
tagged :: proc(r: ^Process_Registry, id: Owned_Process_Id, tag: Workspace_Tag) -> bool {
	entry := find(r, id)
	return entry != nil && tag_index(entry, tag) >= 0
}

// Starts `spec` and registers the Owned Process. False when the program is empty or the OS spawn fails.
launch :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, ok: bool) {
	if r == nil || len(spec.program) == 0 {
		return 0, false
	}
	if shared, joined := join_shared(r, spec); joined {
		return shared, true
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
	if shared, joined := join_shared(r, spec); joined {
		return shared, true
	}
	when ODIN_OS != .Windows {
		return 0, false
	} else {
		return launch_pty_windows(r, spec, cols, rows)
	}
}

// Resizes a live terminal's ConPTY. No-op / false when the process is not a PTY.
resize_terminal :: proc(r: ^Process_Registry, id: Owned_Process_Id, cols, rows: int) -> bool {
	if r == nil {
		return false
	}
	when ODIN_OS != .Windows {
		return false
	} else {
		return resize_pty_windows(r, id, cols, rows)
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
// Stderr is drained so a noisy child cannot block: appended to `stderr_sink`, else discarded.
drain_stdout :: proc(
	r: ^Process_Registry,
	id: Owned_Process_Id,
	allocator := context.allocator,
	stderr_sink: ^[dynamic]u8 = nil,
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
	errors := stderr_sink if stderr_sink != nil else &discard
	when ODIN_OS == .Windows {
		read_pipe(entry.stdout, &chunk)
		read_pipe(entry.stderr, errors)
		if !entry.exited {
			observe_exit(entry)
			if entry.exited {
				read_pipe(entry.stdout, &chunk)
				read_pipe(entry.stderr, errors)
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

@(private)
tag_index :: proc(entry: ^Owned_Process, tag: Workspace_Tag) -> int {
	for existing, i in entry.tags {
		if existing == tag {
			return i
		}
	}
	return -1
}

// A launch carrying a Share Key joins the live Owned Process with that key instead of spawning:
// the Workspace gains a tag and the process lives until its last tag is removed.
@(private)
join_shared :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, joined: bool) {
	if len(spec.share_key) == 0 {
		return 0, false
	}
	for &entry in r.entries {
		if entry.share_key != spec.share_key {
			continue
		}
		observe_exit(&entry)
		if !entry.running {
			continue
		}
		if spec.workspace != 0 && tag_index(&entry, spec.workspace) < 0 {
			append(&entry.tags, spec.workspace)
		}
		return entry.id, true
	}
	return 0, false
}

// Adds a freshly spawned `entry` to the registry, tagged and keyed from `spec`.
@(private)
register :: proc(r: ^Process_Registry, spec: Process_Launch, entry: Owned_Process) -> Owned_Process_Id {
	registered := entry
	r.next_id += 1
	registered.id = r.next_id
	registered.tags.allocator = r.allocator
	if spec.workspace != 0 {
		append(&registered.tags, spec.workspace)
	}
	if len(spec.share_key) > 0 {
		registered.share_key = strings.clone(spec.share_key, r.allocator)
	}
	append(&r.entries, registered)
	return registered.id
}

// Frees what the registry allocated for `entry`.
@(private)
forget :: proc(r: ^Process_Registry, entry: ^Owned_Process) {
	delete(entry.tags)
	entry.tags = nil
	if len(entry.share_key) > 0 {
		delete(entry.share_key, r.allocator)
		entry.share_key = ""
	}
}

// Kills the Job Object tree (every descendant), then the root process.
@(private)
release :: proc(entry: ^Owned_Process) {
	when ODIN_OS == .Windows {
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

// Resolves a bare program name on PATH (PATHEXT) plus well-known ACP shims.
// Caller owns the result when `ok` (temp allocator when called from launch).
resolve_program :: proc(program: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	when ODIN_OS != .Windows {
		return program, len(program) > 0
	} else {
		if len(program) == 0 {
			return "", false
		}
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
		// Well-known Cursor Agent shim (GUI apps often miss the user PATH entry).
		if program == "agent" {
			if local, found := os.lookup_env("LOCALAPPDATA", context.temp_allocator); found && local != "" {
				candidate, _ := filepath.join({local, "cursor-agent", "agent.cmd"}, context.temp_allocator)
				if os.exists(candidate) {
					return strings.clone(candidate, allocator), true
				}
			}
		}
		return "", false
	}
}

@(private)
search_path_program :: proc(program: string, allocator := context.allocator) -> string {
	when ODIN_OS != .Windows {
		return ""
	} else {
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
		// Prefer exact name first, then each PATHEXT suffix.
		append(&exts, "")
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
}

@(private)
launch_windows :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, ok: bool) {
	when ODIN_OS != .Windows {
		return 0, false
	} else {
		resolved, resolved_ok := resolve_program(spec.program, context.temp_allocator)
		if !resolved_ok {
			return 0, false
		}
		program := resolved
		args := spec.args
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
			win32.CREATE_NO_WINDOW | win32.CREATE_SUSPENDED,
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
		// Adopted before it runs, so no descendant can escape the Job Object.
		job := job_adopt(pi.hProcess)
		win32.ResumeThread(pi.hThread)
		close_handle(pi.hThread)

		id = register(
			r,
			spec,
			Owned_Process {
				process = pi.hProcess,
				job = job,
				stdin = stdin_w,
				stdout = stdout_r,
				stderr = stderr_r,
				running = true,
			},
		)
		return id, true
	}
}
