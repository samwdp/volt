// Package process is the Process Registry. Process Launch is the only way to start an Owned Process.
package process

import "base:runtime"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import win32 "core:sys/windows"

// Match Rust editor-terminal: PTY children must not inherit host TERM=dumb
// (Cursor agent shells, CI, redirected stdio) or starship/nu disable rich prompts.
TERMINAL_TERM :: "xterm-256color"
TERMINAL_COLORTERM :: "truecolor"
TERMINAL_TERM_PROGRAM :: "volt"
TERMINAL_TERM_PROGRAM_VERSION :: "odin"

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
	// Protects stdin_pending steal/append so the UI thread never WriteFile-blocks.
	stdin_mu:    sync.Mutex,
	stdin_writer: ^thread.Thread,
	stdin_stop:  bool,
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
	// Bytes waiting for the stdin writer thread. UI never blocks on a full pipe.
	stdin_pending: [dynamic]u8,
	running:   bool,
	exited:    bool,
	exit_code: int,
}

// Soft cap on queued stdin. Past this, write fails instead of growing forever when a child stalls.
STDIN_PENDING_MAX :: 8 * 1024 * 1024
// Hint for CreatePipe so full-document LSP didChange fits more often before the outbox kicks in.
PIPE_BUFFER_HINT :: 256 * 1024

init :: proc(r: ^Process_Registry, allocator := context.allocator) {
	r^ = {
		allocator = allocator,
	}
	r.entries.allocator = allocator
	start_stdin_writer(r)
}

destroy :: proc(r: ^Process_Registry) {
	// Kill children before joining the writer so a WriteFile stuck on a full pipe unblocks.
	for &entry in r.entries {
		kill_process_tree(&entry)
	}
	stop_stdin_writer(r)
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
		kill_process_tree(&entry)
	}
	stop_stdin_writer(r)
	for &entry in r.entries {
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
	when ODIN_OS == .Windows {
		return launch_windows(r, spec)
	} else {
		return launch_unix(r, spec)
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
	when ODIN_OS == .Windows {
		return launch_pty_windows(r, spec, cols, rows)
	} else {
		return launch_pty_unix(r, spec, cols, rows)
	}
}

// Resizes a live terminal PTY. No-op / false when the process is not a PTY.
resize_terminal :: proc(r: ^Process_Registry, id: Owned_Process_Id, cols, rows: int) -> bool {
	if r == nil {
		return false
	}
	when ODIN_OS == .Windows {
		return resize_pty_windows(r, id, cols, rows)
	} else {
		return resize_pty_unix(r, id, cols, rows)
	}
}

// Runs `program` to completion and returns combined stdout/stderr. Not an Owned Process.
capture :: proc(
	program: string,
	args: []string,
	timeout := 10 * time.Second,
	allocator := context.allocator,
	cwd := "",
) -> (
	text: string,
	exit_code: int,
	ok: bool,
) {
	r: Process_Registry
	init(&r, allocator)
	defer destroy(&r)
	id := launch(&r, {program = program, args = args, cwd = cwd}) or_return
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
	} else {
		read_fd_nonblock(entry.stdout, &chunk)
		read_fd_nonblock(entry.stderr, &chunk)
	}
	if !entry.exited {
		observe_exit(entry)
		if entry.exited {
			when ODIN_OS == .Windows {
				read_pipe(entry.stdout, &chunk)
				read_pipe(entry.stderr, &chunk)
			} else {
				read_fd_nonblock(entry.stdout, &chunk)
				read_fd_nonblock(entry.stderr, &chunk)
			}
			close_pipes(entry)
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

// Queues bytes for an Owned Process stdin. The writer thread performs the write off the UI thread
// so a stalled child (slow LSP) cannot freeze input.
write :: proc(r: ^Process_Registry, id: Owned_Process_Id, text: string) -> bool {
	entry := find(r, id)
	if entry == nil || !entry.running || !stdin_open(entry) {
		return false
	}
	if len(text) == 0 {
		return true
	}
	sync.mutex_lock(&r.stdin_mu)
	defer sync.mutex_unlock(&r.stdin_mu)
	if len(entry.stdin_pending) + len(text) > STDIN_PENDING_MAX {
		return false
	}
	append(&entry.stdin_pending, ..transmute([]u8)text)
	return true
}

// Bytes still waiting to reach the child (Plays assert the outbox stays bounded / drains).
pending_stdin :: proc(r: ^Process_Registry, id: Owned_Process_Id) -> int {
	entry := find(r, id)
	if entry == nil {
		return 0
	}
	sync.mutex_lock(&r.stdin_mu)
	n := len(entry.stdin_pending)
	sync.mutex_unlock(&r.stdin_mu)
	return n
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
	} else {
		read_fd_nonblock(entry.stdout, &chunk)
		read_fd_nonblock(entry.stderr, errors)
	}
	if !entry.exited {
		observe_exit(entry)
		if entry.exited {
			when ODIN_OS == .Windows {
				read_pipe(entry.stdout, &chunk)
				read_pipe(entry.stderr, errors)
			} else {
				read_fd_nonblock(entry.stdout, &chunk)
				read_fd_nonblock(entry.stderr, errors)
			}
			close_pipes(entry)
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
	registered.stdin_pending.allocator = r.allocator
	if spec.workspace != 0 {
		append(&registered.tags, spec.workspace)
	}
	if len(spec.share_key) > 0 {
		registered.share_key = strings.clone(spec.share_key, r.allocator)
	}
	sync.mutex_lock(&r.stdin_mu)
	append(&r.entries, registered)
	sync.mutex_unlock(&r.stdin_mu)
	return registered.id
}

// Frees what the registry allocated for `entry`.
@(private)
forget :: proc(r: ^Process_Registry, entry: ^Owned_Process) {
	delete(entry.tags)
	entry.tags = nil
	sync.mutex_lock(&r.stdin_mu)
	delete(entry.stdin_pending)
	entry.stdin_pending = nil
	sync.mutex_unlock(&r.stdin_mu)
	if len(entry.share_key) > 0 {
		delete(entry.share_key, r.allocator)
		entry.share_key = ""
	}
}

// Kills the process tree, then closes pipes.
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
	} else {
		release_unix(entry)
	}
}

@(private)
stdin_open :: proc(entry: ^Owned_Process) -> bool {
	when ODIN_OS == .Windows {
		return entry.stdin != nil
	} else {
		return entry.stdin >= 0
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

when ODIN_OS == .Windows {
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
	} else {
		close_pipes_unix(entry)
	}
}

when ODIN_OS == .Windows {
	Stdin_Job :: struct {
		handle: win32.HANDLE,
		data:   [dynamic]u8,
	}
} else {
	Stdin_Job :: struct {
		handle: posix.FD,
		data:   [dynamic]u8,
	}
}

@(private)
start_stdin_writer :: proc(r: ^Process_Registry) {
	if r.stdin_writer != nil {
		return
	}
	r.stdin_stop = false
	r.stdin_writer = thread.create_and_start_with_poly_data(r, stdin_writer_loop)
}

@(private)
stop_stdin_writer :: proc(r: ^Process_Registry) {
	if r.stdin_writer == nil {
		return
	}
	sync.atomic_store(&r.stdin_stop, true)
	thread.join(r.stdin_writer)
	thread.destroy(r.stdin_writer)
	r.stdin_writer = nil
}

// Terminates the process tree without closing pipes yet (writer may still hold stdin).
@(private)
kill_process_tree :: proc(entry: ^Owned_Process) {
	when ODIN_OS == .Windows {
		if entry.job != nil {
			job_kill(entry.job)
		} else if entry.process != nil {
			win32.TerminateProcess(entry.process, 1)
		}
	} else {
		kill_process_tree_unix(entry)
	}
}

// Steals pending stdin off each live process and blocks on write here — never on the UI thread.
@(private)
stdin_writer_loop :: proc(r: ^Process_Registry) {
	context.allocator = runtime.heap_allocator()
	for !sync.atomic_load(&r.stdin_stop) {
		jobs: [dynamic]Stdin_Job
		jobs.allocator = context.allocator
		sync.mutex_lock(&r.stdin_mu)
		for &entry in r.entries {
			if len(entry.stdin_pending) == 0 || !stdin_open(&entry) || !entry.running {
				continue
			}
			job := Stdin_Job {
				handle = entry.stdin,
				data   = entry.stdin_pending,
			}
			entry.stdin_pending = {}
			entry.stdin_pending.allocator = r.allocator
			append(&jobs, job)
		}
		sync.mutex_unlock(&r.stdin_mu)

		for &job in jobs {
			when ODIN_OS == .Windows {
				write_stdin_blocking(job.handle, job.data[:])
			} else {
				write_fd_blocking(job.handle, job.data[:])
			}
			delete(job.data)
		}
		delete(jobs)
		time.sleep(1 * time.Millisecond)
	}
}

when ODIN_OS == .Windows {
	@(private)
	write_stdin_blocking :: proc(handle: win32.HANDLE, data: []u8) {
		if handle == nil || len(data) == 0 {
			return
		}
		offset := 0
		for offset < len(data) {
			written: u32
			remaining := len(data) - offset
			if win32.WriteFile(
				handle,
				raw_data(data[offset:]),
				u32(remaining),
				&written,
				nil,
			) == false || written == 0 {
				return
			}
			offset += int(written)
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
	} else {
		observe_exit_unix(entry)
	}
}

// Resolves a bare program name on PATH (PATHEXT on Windows) plus well-known ACP shims.
// Caller owns the result when `ok` (temp allocator when called from launch).
resolve_program :: proc(program: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	when ODIN_OS == .Windows {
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
	} else {
		return resolve_program_unix(program, allocator)
	}
}

when ODIN_OS == .Windows {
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
