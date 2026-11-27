#+build windows
package process

import win32 "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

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
	ClosePseudoConsole :: proc(pc: HPCON) ---
	InitializeProcThreadAttributeList :: proc(list: rawptr, count: u32, flags: u32, size: ^uint) -> win32.BOOL ---
	UpdateProcThreadAttribute :: proc(list: rawptr, flags: u32, attribute: uint, value: rawptr, size: uint, previous: rawptr, return_size: ^uint) -> win32.BOOL ---
	DeleteProcThreadAttributeList :: proc(list: rawptr) ---
}

@(private)
close_pseudo_console :: proc(pc: win32.HANDLE) {
	ClosePseudoConsole(pc)
}

// Spawns `spec` attached to a new pseudo console of `cols` x `rows`. Output carries VT sequences.
@(private)
launch_pty_windows :: proc(r: ^Process_Registry, spec: Process_Launch, cols, rows: int) -> (id: Owned_Process_Id, ok: bool) {
	argv := make([dynamic]string, 0, 1 + len(spec.args), context.temp_allocator)
	append(&argv, spec.program)
	append(&argv, ..spec.args)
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
	pi: win32.PROCESS_INFORMATION
	if win32.CreateProcessW(
		   nil,
		   auto_cast command_w,
		   nil,
		   nil,
		   win32.FALSE,
		   win32.EXTENDED_STARTUPINFO_PRESENT | win32.CREATE_SUSPENDED,
		   nil,
		   nil,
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
