#+build windows
package process

import "core:os"
import "core:strings"
import "core:unicode/utf16"
import win32 "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

// Match Rust editor-terminal: ConPTY children must not inherit host TERM=dumb
// (Cursor agent shells, CI, redirected stdio) or starship/nu disable rich prompts.
TERMINAL_TERM :: "xterm-256color"
TERMINAL_COLORTERM :: "truecolor"
TERMINAL_TERM_PROGRAM :: "volt"
TERMINAL_TERM_PROGRAM_VERSION :: "odin"

@(private)
HPCON :: win32.HANDLE

@(private)
PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE :: uint(0x00020016)

@(private)
STARTUPINFOEXW :: struct {
	StartupInfo:     win32.STARTUPINFOW,
	lpAttributeList: rawptr,
}

@(private, default_calling_convention = "system")
foreign kernel32 {
	CreatePseudoConsole :: proc(size: win32.COORD, input, output: win32.HANDLE, flags: u32, pc: ^HPCON) -> i32 ---
	ResizePseudoConsole :: proc(pc: HPCON, size: win32.COORD) -> i32 ---
	ClosePseudoConsole :: proc(pc: HPCON) ---
	InitializeProcThreadAttributeList :: proc(list: rawptr, count: u32, flags: u32, size: ^uint) -> win32.BOOL ---
	UpdateProcThreadAttribute :: proc(list: rawptr, flags: u32, attribute: uint, value: rawptr, size: uint, previous: rawptr, return_size: ^uint) -> win32.BOOL ---
	DeleteProcThreadAttributeList :: proc(list: rawptr) ---
}

// UTF-16 environment block for CreateProcessW (CREATE_UNICODE_ENVIRONMENT):
// KEY=VAL\0 ... \0. Overrides TERM* so shells see a real VT terminal.
@(private)
make_terminal_env_block :: proc(allocator := context.allocator) -> []u16 {
	entries, err := os.environ(context.temp_allocator)
	if err != nil {
		entries = {}
	}
	filtered: [dynamic]string
	filtered.allocator = context.temp_allocator
	for e in entries {
		eq := strings.index_byte(e, '=')
		if eq <= 0 {
			continue
		}
		key := e[:eq]
		upper := strings.to_upper(key, context.temp_allocator)
		switch upper {
		case "SHLVL", "TERM", "COLORTERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION":
			continue
		}
		append(&filtered, e)
	}
	append(&filtered, strings.concatenate({"TERM=", TERMINAL_TERM}, context.temp_allocator))
	append(&filtered, strings.concatenate({"COLORTERM=", TERMINAL_COLORTERM}, context.temp_allocator))
	append(&filtered, strings.concatenate({"TERM_PROGRAM=", TERMINAL_TERM_PROGRAM}, context.temp_allocator))
	append(
		&filtered,
		strings.concatenate({"TERM_PROGRAM_VERSION=", TERMINAL_TERM_PROGRAM_VERSION}, context.temp_allocator),
	)

	// Encode each KEY=VAL as UTF-16 + NUL, then a final NUL for the block.
	block: [dynamic]u16
	block.allocator = allocator
	for e in filtered {
		buf := make([]u16, len(e) + 1, context.temp_allocator)
		written := utf16.encode_string(buf, e)
		append(&block, ..buf[:written])
		append(&block, 0)
	}
	append(&block, 0)
	return block[:]
}

// Resizes an existing ConPTY. False when the id is not a live terminal process.
resize_pty_windows :: proc(r: ^Process_Registry, id: Owned_Process_Id, cols, rows: int) -> bool {
	entry := find(r, id)
	if entry == nil || entry.pty == nil || !entry.running {
		return false
	}
	size := win32.COORD{X = i16(max(cols, 1)), Y = i16(max(rows, 1))}
	return ResizePseudoConsole(entry.pty, size) >= 0
}

@(private)
close_pseudo_console :: proc(pc: win32.HANDLE) {
	ClosePseudoConsole(pc)
}

// Spawns `spec` attached to a new pseudo console of `cols` x `rows`. Output carries VT sequences.
@(private)
launch_pty_windows :: proc(r: ^Process_Registry, spec: Process_Launch, cols, rows: int) -> (id: Owned_Process_Id, ok: bool) {
	resolved, resolved_ok := resolve_program(spec.program, context.temp_allocator)
	if !resolved_ok {
		return 0, false
	}
	program := resolved
	args := spec.args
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

	in_r, in_w, out_r, out_w: win32.HANDLE
	if win32.CreatePipe(&in_r, &in_w, nil, 0) == false {
		return 0, false
	}
	if win32.CreatePipe(&out_r, &out_w, nil, 0) == false {
		close_handle(in_r)
		close_handle(in_w)
		return 0, false
	}
	pc: HPCON
	size := win32.COORD {
		X = i16(cols),
		Y = i16(rows),
	}
	created_pc := CreatePseudoConsole(size, in_r, out_w, 0, &pc)
	// The pseudo console holds its own duplicates of these ends.
	close_handle(in_r)
	close_handle(out_w)
	if created_pc < 0 {
		close_handle(in_w)
		close_handle(out_r)
		return 0, false
	}

	list_size: uint
	InitializeProcThreadAttributeList(nil, 1, 0, &list_size)
	list := make([]u8, list_size, context.temp_allocator)
	si: STARTUPINFOEXW
	si.lpAttributeList = raw_data(list)
	attached :=
		InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, &list_size) == true &&
		UpdateProcThreadAttribute(
			si.lpAttributeList,
			0,
			PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
			pc,
			size_of(HPCON),
			nil,
			nil,
		) == true
	if !attached {
		ClosePseudoConsole(pc)
		close_handle(in_w)
		close_handle(out_r)
		return 0, false
	}
	defer DeleteProcThreadAttributeList(si.lpAttributeList)

	// Invalid std handles stop the child inheriting the host's redirected stdio instead of the pseudo console.
	si.StartupInfo = {
		cb         = size_of(STARTUPINFOEXW),
		dwFlags    = win32.STARTF_USESTDHANDLES,
		hStdInput  = win32.INVALID_HANDLE_VALUE,
		hStdOutput = win32.INVALID_HANDLE_VALUE,
		hStdError  = win32.INVALID_HANDLE_VALUE,
	}
	command_w := win32.utf8_to_wstring(line)
	cwd_w: win32.wstring
	if spec.cwd != "" {
		native, _ := strings.replace_all(spec.cwd, "/", "\\", context.temp_allocator)
		cwd_w = win32.utf8_to_wstring(native)
	}
	env_w := make_terminal_env_block(context.temp_allocator)
	pi: win32.PROCESS_INFORMATION
	if win32.CreateProcessW(
		   nil,
		   auto_cast command_w,
		   nil,
		   nil,
		   win32.FALSE,
		   win32.EXTENDED_STARTUPINFO_PRESENT |
		   win32.CREATE_SUSPENDED |
		   win32.CREATE_UNICODE_ENVIRONMENT,
		   raw_data(env_w),
		   cwd_w,
		   &si.StartupInfo,
		   &pi,
	   ) ==
	   false {
		ClosePseudoConsole(pc)
		close_handle(in_w)
		close_handle(out_r)
		return 0, false
	}
	// Adopted before it runs, so no descendant can escape the Job Object.
	job := job_adopt(pi.hProcess)
	win32.ResumeThread(pi.hThread)
	close_handle(pi.hThread)

	id = register(
		r,
		spec,
		Owned_Process{process = pi.hProcess, job = job, stdin = in_w, stdout = out_r, pty = pc, running = true},
	)
	return id, true
}
