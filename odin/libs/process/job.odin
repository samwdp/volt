#+build windows
package process

import win32 "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

@(private)
JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE :: u32(0x2000)

@(private)
JOB_OBJECT_EXTENDED_LIMIT_INFORMATION_CLASS :: i32(9)

@(private)
Job_Basic_Limit :: struct {
	per_process_user_time_limit: i64,
	per_job_user_time_limit:     i64,
	limit_flags:                 u32,
	minimum_working_set_size:    uint,
	maximum_working_set_size:    uint,
	active_process_limit:        u32,
	affinity:                    uint,
	priority_class:              u32,
	scheduling_class:            u32,
}

@(private)
Job_Extended_Limit :: struct {
	basic:                    Job_Basic_Limit,
	io_counters:              [6]u64,
	process_memory_limit:     uint,
	job_memory_limit:         uint,
	peak_process_memory_used: uint,
	peak_job_memory_used:     uint,
}

#assert(size_of(Job_Extended_Limit) == 144 || size_of(uint) == 4)

@(private, default_calling_convention = "system")
foreign kernel32 {
	CreateJobObjectW :: proc(attributes: ^win32.SECURITY_ATTRIBUTES, name: win32.LPCWSTR) -> win32.HANDLE ---
	SetInformationJobObject :: proc(job: win32.HANDLE, class: i32, info: rawptr, size: u32) -> win32.BOOL ---
	AssignProcessToJobObject :: proc(job, process: win32.HANDLE) -> win32.BOOL ---
	TerminateJobObject :: proc(job: win32.HANDLE, exit_code: u32) -> win32.BOOL ---
}

// A Job Object that kills every process in it when terminated or closed, so an Owned Process
// is a tree root: descendants (OpenConsole, cmd, language server children) die with it.
// nil when the OS refuses; the root process is still terminated directly.
@(private)
job_create :: proc() -> win32.HANDLE {
	job := CreateJobObjectW(nil, nil)
	if job == nil {
		return nil
	}
	limits := Job_Extended_Limit {
		basic = {limit_flags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE},
	}
	if SetInformationJobObject(
		   job,
		   JOB_OBJECT_EXTENDED_LIMIT_INFORMATION_CLASS,
		   &limits,
		   size_of(Job_Extended_Limit),
	   ) ==
	   false {
		win32.CloseHandle(job)
		return nil
	}
	return job
}

// Puts `process` into a fresh Job Object. nil when no job could be created or joined.
@(private)
job_adopt :: proc(process: win32.HANDLE) -> win32.HANDLE {
	job := job_create()
	if job == nil {
		return nil
	}
	if AssignProcessToJobObject(job, process) == false {
		win32.CloseHandle(job)
		return nil
	}
	return job
}

// Kills the whole tree and closes the Job Object.
@(private)
job_kill :: proc(job: win32.HANDLE) {
	if job == nil {
		return
	}
	TerminateJobObject(job, 1)
	win32.CloseHandle(job)
}
