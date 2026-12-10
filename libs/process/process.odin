// Package process is the Process Registry. Process Launch is the only way to start an Owned Process.
//
// Platform layers: this file holds the registry and public API and never touches the OS directly.
// It calls the `platform_*` procs and uses the `Owned_Process_Native`, `Stream_Handle` and
// `Stdin_Handle` types, which each platform layer defines with the same names:
//   platform_windows.odin                        #+build windows
//   platform_posix.odin                          #+build darwin, linux (shared POSIX core)
//   platform_darwin.odin / platform_linux.odin   per-OS constants and details
package process

import "base:runtime"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"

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
	entries:      [dynamic]Owned_Process,
	next_id:      Owned_Process_Id,
	allocator:    runtime.Allocator,
	// Protects stdin_pending steal/append so the UI thread never blocks on a full pipe.
	stdin_mu:     sync.Mutex,
	stdin_writer: ^thread.Thread,
	stdin_stop:   bool,
}

Owned_Process :: struct {
	id:        Owned_Process_Id,
	// Workspaces this Owned Process serves. Workspace Close removes one; none left ends it.
	tags:      [dynamic]Workspace_Tag,
	share_key: string,
	// OS handles and pid; the layout is defined by the platform layer.
	using native: Owned_Process_Native,
	// Bytes waiting for the stdin writer thread. UI never blocks on a full pipe.
	stdin_pending: [dynamic]u8,
	running:   bool,
	exited:    bool,
	exit_code: int,
}

Stdin_Job :: struct {
	handle: Stdin_Handle,
	data:   [dynamic]u8,
}

// Soft cap on queued stdin. Past this, write fails instead of growing forever when a child stalls.
STDIN_PENDING_MAX :: 8 * 1024 * 1024

init :: proc(r: ^Process_Registry, allocator := context.allocator) {
	r^ = {
		allocator = allocator,
	}
	r.entries.allocator = allocator
	start_stdin_writer(r)
}

destroy :: proc(r: ^Process_Registry) {
	// Kill children before joining the writer so a blocked write unblocks.
	for &entry in r.entries {
		platform_kill_tree(&entry)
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
		platform_kill_tree(&entry)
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
	return platform_launch(r, spec)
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
	return platform_launch_terminal(r, spec, cols, rows)
}

// Resizes a live terminal PTY. No-op / false when the process is not a PTY.
resize_terminal :: proc(r: ^Process_Registry, id: Owned_Process_Id, cols, rows: int) -> bool {
	if r == nil {
		return false
	}
	return platform_resize_terminal(r, id, cols, rows)
}

// Resolves a bare program name on PATH (and platform shims). Caller owns the result when `ok`.
resolve_program :: proc(program: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	return platform_resolve_program(program, allocator)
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
	platform_read_available(entry.stdout, &chunk)
	platform_read_available(entry.stderr, &chunk)
	if !entry.exited {
		observe_exit(entry)
		if entry.exited {
			platform_read_available(entry.stdout, &chunk)
			platform_read_available(entry.stderr, &chunk)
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
	platform_read_available(entry.stdout, &chunk)
	platform_read_available(entry.stderr, errors)
	if !entry.exited {
		observe_exit(entry)
		if entry.exited {
			platform_read_available(entry.stdout, &chunk)
			platform_read_available(entry.stderr, errors)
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
	platform_release(entry)
}

@(private)
close_pipes :: proc(entry: ^Owned_Process) {
	platform_close_pipes(entry)
}

@(private)
observe_exit :: proc(entry: ^Owned_Process) {
	platform_observe_exit(entry)
}

@(private)
stdin_open :: proc(entry: ^Owned_Process) -> bool {
	return platform_handle_valid(entry.stdin)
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

// Steals pending stdin off each live process and writes it here — never on the UI thread.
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
			platform_write_blocking(job.handle, job.data[:])
			delete(job.data)
		}
		delete(jobs)
		time.sleep(1 * time.Millisecond)
	}
}
