#+build darwin, linux
// POSIX platform core for the Process Registry, shared by the macOS and Linux layers:
// fork/exec with a process group, pipes, pseudo terminals, and waitpid.
// Implements the `platform_*` contract used by process.odin (see its header).
// Per-OS constants live in platform_darwin.odin and platform_linux.odin.
package process

import "core:c"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sys/posix"
import "core:time"

// libc ioctl for TIOCSWINSZ / TIOCSCTTY (not wrapped uniformly in core:sys/posix).
foreign import libc "system:c"

foreign libc {
	ioctl :: proc(fd: c.int, request: c.ulong, #c_vararg args: ..any) -> c.int ---
}

Winsize :: struct {
	ws_row:    u16,
	ws_col:    u16,
	ws_xpixel: u16,
	ws_ypixel: u16,
}

INVALID_FD :: posix.FD(-1)

// POSIX handles of an Owned Process. Pipe-backed processes use stdin/stdout/stderr; a terminal
// uses one pty master for stdin and stdout and has no stderr.
Owned_Process_Native :: struct {
	pid:    int,
	pgid:   int,
	stdin:  posix.FD,
	stdout: posix.FD,
	stderr: posix.FD,
	// Master side of a pseudo terminal; INVALID_FD for pipe-backed processes.
	pty:    posix.FD,
}

Stdin_Handle :: posix.FD
Stream_Handle :: posix.FD

platform_handle_valid :: proc(handle: Stdin_Handle) -> bool {
	return handle >= 0
}

platform_launch :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, ok: bool) {
	return launch_unix(r, spec)
}

platform_launch_terminal :: proc(
	r: ^Process_Registry,
	spec: Process_Launch,
	cols, rows: int,
) -> (
	id: Owned_Process_Id,
	ok: bool,
) {
	return launch_pty_unix(r, spec, cols, rows)
}

platform_resize_terminal :: proc(r: ^Process_Registry, id: Owned_Process_Id, cols, rows: int) -> bool {
	entry := find(r, id)
	if entry == nil || entry.pty < 0 {
		return false
	}
	return apply_winsize(entry.pty, cols, rows)
}

platform_resolve_program :: proc(program: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	if len(program) == 0 {
		return "", false
	}
	if strings.contains(program, "/") {
		if os.exists(program) {
			return strings.clone(program, allocator), true
		}
		return "", false
	}
	if found := search_path_program(program, allocator); found != "" {
		return found, true
	}
	return "", false
}

// Named for node_env.odin, which asks the platform layer for a program on PATH.
search_path_program :: proc(program: string, allocator := context.allocator) -> string {
	path_env, ok := os.lookup_env("PATH", context.temp_allocator)
	if !ok || path_env == "" {
		return ""
	}
	for dir in strings.split(path_env, ":", context.temp_allocator) {
		d := strings.trim_space(dir)
		if len(d) == 0 {
			continue
		}
		candidate, _ := filepath.join({d, program}, context.temp_allocator)
		if os.exists(candidate) {
			return strings.clone(candidate, allocator)
		}
	}
	return ""
}

platform_observe_exit :: proc(entry: ^Owned_Process) {
	if entry.exited || entry.pid <= 0 {
		return
	}
	status: c.int
	w := posix.waitpid(posix.pid_t(entry.pid), &status, {.NOHANG})
	if w <= 0 {
		return
	}
	if posix.WIFEXITED(status) {
		entry.exit_code = int(posix.WEXITSTATUS(status))
	} else if posix.WIFSIGNALED(status) {
		entry.exit_code = 128 + int(posix.WTERMSIG(status))
	} else {
		entry.exit_code = -1
	}
	entry.exited = true
	entry.running = false
	entry.pid = 0
}

// Terminates the process group (SIGTERM, then SIGKILL) without closing pipes yet.
platform_kill_tree :: proc(entry: ^Owned_Process) {
	if entry.pgid > 0 {
		_ = posix.kill(posix.pid_t(-entry.pgid), .SIGTERM)
		time.sleep(50 * time.Millisecond)
		_ = posix.kill(posix.pid_t(-entry.pgid), .SIGKILL)
	} else if entry.pid > 0 {
		_ = posix.kill(posix.pid_t(entry.pid), .SIGTERM)
		time.sleep(50 * time.Millisecond)
		_ = posix.kill(posix.pid_t(entry.pid), .SIGKILL)
	}
}

platform_release :: proc(entry: ^Owned_Process) {
	platform_kill_tree(entry)
	if entry.pid > 0 {
		status: c.int
		_ = posix.waitpid(posix.pid_t(entry.pid), &status, {})
		entry.pid = 0
	}
	platform_close_pipes(entry)
}

platform_close_pipes :: proc(entry: ^Owned_Process) {
	if entry.pty >= 0 {
		// stdin/stdout alias the master; close once.
		close_fd(entry.pty)
		entry.pty = INVALID_FD
		entry.stdin = INVALID_FD
		entry.stdout = INVALID_FD
		entry.stderr = INVALID_FD
		return
	}
	close_fd(entry.stdin)
	close_fd(entry.stdout)
	close_fd(entry.stderr)
	entry.stdin = INVALID_FD
	entry.stdout = INVALID_FD
	entry.stderr = INVALID_FD
}

// Reads whatever is buffered on a non-blocking fd.
platform_read_available :: proc(fd: Stream_Handle, dst: ^[dynamic]u8) {
	if fd < 0 {
		return
	}
	buf: [512]u8
	for {
		n := posix.read(fd, raw_data(buf[:]), len(buf))
		if n <= 0 {
			return
		}
		append(dst, ..buf[:int(n)])
	}
}

// Writes all of `data` to an fd. Runs on the stdin writer thread only.
platform_write_blocking :: proc(fd: Stdin_Handle, data: []u8) {
	if fd < 0 || len(data) == 0 {
		return
	}
	offset := 0
	for offset < len(data) {
		remaining := len(data) - offset
		n := posix.write(fd, raw_data(data[offset:]), uint(remaining))
		if n <= 0 {
			return
		}
		offset += int(n)
	}
}

@(private)
launch_unix :: proc(r: ^Process_Registry, spec: Process_Launch) -> (id: Owned_Process_Id, ok: bool) {
	resolved, resolved_ok := platform_resolve_program(spec.program, context.temp_allocator)
	if !resolved_ok {
		return 0, false
	}

	stdin_r, stdin_w, stdin_ok := open_pipe_unix(.Input)
	if !stdin_ok {
		return 0, false
	}
	stdout_r, stdout_w, stdout_ok := open_pipe_unix(.Output)
	if !stdout_ok {
		close_fd(stdin_r)
		close_fd(stdin_w)
		return 0, false
	}
	stderr_r, stderr_w, stderr_ok := open_pipe_unix(.Output)
	if !stderr_ok {
		close_fd(stdin_r)
		close_fd(stdin_w)
		close_fd(stdout_r)
		close_fd(stdout_w)
		return 0, false
	}

	argv := make_argv(resolved, spec.args, context.temp_allocator)
	cwd_c: cstring
	if spec.cwd != "" {
		cwd_c = strings.clone_to_cstring(spec.cwd, context.temp_allocator)
	}

	pid := posix.fork()
	if pid < 0 {
		close_fd(stdin_r)
		close_fd(stdin_w)
		close_fd(stdout_r)
		close_fd(stdout_w)
		close_fd(stderr_r)
		close_fd(stderr_w)
		return 0, false
	}
	if pid == 0 {
		// Child: own process group so kill(-pgid) reaps the tree.
		_ = posix.setpgid(0, 0)
		if cwd_c != nil {
			_ = posix.chdir(cwd_c)
		}
		_ = posix.dup2(stdin_r, 0)
		_ = posix.dup2(stdout_w, 1)
		_ = posix.dup2(stderr_w, 2)
		close_fd(stdin_r)
		close_fd(stdin_w)
		close_fd(stdout_r)
		close_fd(stdout_w)
		close_fd(stderr_r)
		close_fd(stderr_w)
		_ = posix.execve(argv[0], raw_data(argv), posix.environ)
		posix._exit(127)
	}

	_ = posix.setpgid(pid, pid)
	close_fd(stdin_r)
	close_fd(stdout_w)
	close_fd(stderr_w)
	set_cloexec(stdin_w)
	set_cloexec(stdout_r)
	set_cloexec(stderr_r)
	set_nonblock(stdout_r)
	set_nonblock(stderr_r)

	id = register(
		r,
		spec,
		Owned_Process {
			native = {
				pid = int(pid),
				pgid = int(pid),
				stdin = stdin_w,
				stdout = stdout_r,
				stderr = stderr_r,
				pty = INVALID_FD,
			},
			running = true,
		},
	)
	return id, true
}

@(private)
launch_pty_unix :: proc(
	r: ^Process_Registry,
	spec: Process_Launch,
	cols, rows: int,
) -> (
	id: Owned_Process_Id,
	ok: bool,
) {
	resolved, resolved_ok := platform_resolve_program(spec.program, context.temp_allocator)
	if !resolved_ok {
		return 0, false
	}

	master := posix.posix_openpt({.RDWR, .NOCTTY})
	if master < 0 {
		return 0, false
	}
	if posix.grantpt(master) != .OK || posix.unlockpt(master) != .OK {
		close_fd(master)
		return 0, false
	}
	slave_name := posix.ptsname(master)
	if slave_name == nil {
		close_fd(master)
		return 0, false
	}
	slave := posix.open(slave_name, {.RDWR, .NOCTTY})
	if slave < 0 {
		close_fd(master)
		return 0, false
	}

	argv := make_argv(resolved, spec.args, context.temp_allocator)
	cwd_c: cstring
	if spec.cwd != "" {
		cwd_c = strings.clone_to_cstring(spec.cwd, context.temp_allocator)
	}

	pid := posix.fork()
	if pid < 0 {
		close_fd(master)
		close_fd(slave)
		return 0, false
	}
	if pid == 0 {
		close_fd(master)
		_ = posix.setsid()
		_ = ioctl(c.int(slave), TIOCSCTTY, c.int(0))
		_ = posix.dup2(slave, 0)
		_ = posix.dup2(slave, 1)
		_ = posix.dup2(slave, 2)
		if slave > 2 {
			close_fd(slave)
		}
		if cwd_c != nil {
			_ = posix.chdir(cwd_c)
		}
		_ = posix.setenv("TERM", TERMINAL_TERM, b32(true))
		_ = posix.setenv("COLORTERM", TERMINAL_COLORTERM, b32(true))
		_ = posix.setenv("TERM_PROGRAM", TERMINAL_TERM_PROGRAM, b32(true))
		_ = posix.setenv("TERM_PROGRAM_VERSION", TERMINAL_TERM_PROGRAM_VERSION, b32(true))
		_ = posix.unsetenv("SHLVL")
		_ = posix.execve(argv[0], raw_data(argv), posix.environ)
		posix._exit(127)
	}

	close_fd(slave)
	_ = posix.setpgid(pid, pid)
	set_cloexec(master)
	set_nonblock(master)
	apply_winsize(master, cols, rows)

	id = register(
		r,
		spec,
		Owned_Process {
			native = {
				pid = int(pid),
				pgid = int(pid),
				stdin = master,
				stdout = master,
				stderr = INVALID_FD,
				pty = master,
			},
			running = true,
		},
	)
	return id, true
}

apply_winsize :: proc(fd: posix.FD, cols, rows: int) -> bool {
	if fd < 0 || cols <= 0 || rows <= 0 {
		return false
	}
	ws := Winsize {
		ws_row = u16(rows),
		ws_col = u16(cols),
	}
	return ioctl(c.int(fd), TIOCSWINSZ, &ws) == 0
}

Pipe_Kind :: enum {
	Input, // parent writes, child reads
	Output, // child writes, parent reads
}

open_pipe_unix :: proc(kind: Pipe_Kind) -> (read, write: posix.FD, ok: bool) {
	fds: [2]posix.FD
	if posix.pipe(&fds) != .OK {
		return INVALID_FD, INVALID_FD, false
	}
	read, write = fds[0], fds[1]
	switch kind {
	case .Input:
		set_cloexec(write)
	case .Output:
		set_cloexec(read)
	}
	return read, write, true
}

close_fd :: proc(fd: posix.FD) {
	if fd >= 0 {
		posix.close(fd)
	}
}

set_cloexec :: proc(fd: posix.FD) {
	if fd < 0 {
		return
	}
	flags := posix.fcntl(fd, .GETFD)
	if flags != -1 {
		_ = posix.fcntl(fd, .SETFD, flags | i32(posix.FD_CLOEXEC))
	}
}

set_nonblock :: proc(fd: posix.FD) {
	if fd < 0 {
		return
	}
	flags := posix.fcntl(fd, .GETFL)
	if flags != -1 {
		_ = posix.fcntl(fd, .SETFL, flags | i32(posix.O_NONBLOCK))
	}
}

make_argv :: proc(program: string, args: []string, allocator := context.allocator) -> []cstring {
	out := make([]cstring, 1 + len(args) + 1, allocator)
	out[0] = strings.clone_to_cstring(program, allocator)
	for a, i in args {
		out[1 + i] = strings.clone_to_cstring(a, allocator)
	}
	out[1 + len(args)] = nil
	return out
}
