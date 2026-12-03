package plays

import "core:strings"
import "core:testing"
import "core:time"
import "libs:process"

when ODIN_OS == .Windows {
	STDIN_ECHO_PROGRAM :: "powershell.exe"
	STDIN_ECHO_ARGS :: []string {
		"-NoProfile",
		"-Command",
		"$t = [Console]::In.ReadLine(); [Console]::Out.WriteLine(\"echo:$t\"); [Console]::Out.Flush()",
	}
	STDIN_SLEEP_PROGRAM :: "powershell.exe"
	STDIN_SLEEP_ARGS :: []string{"-NoProfile", "-Command", "Start-Sleep -Seconds 30"}
} else {
	STDIN_ECHO_PROGRAM :: "/bin/sh"
	STDIN_ECHO_ARGS :: []string{"-c", "IFS= read -r t; printf 'echo:%s\\n' \"$t\""}
	STDIN_SLEEP_PROGRAM :: "/bin/sleep"
	STDIN_SLEEP_ARGS :: []string{"30"}
}

// Writer thread must deliver stdin to a reading child (guards against a dead/nil writer).
@(test)
play_process_stdin_writer_roundtrip :: proc(t: ^testing.T) {
	reg: process.Process_Registry
	process.init(&reg)
	defer process.destroy(&reg)

	id, launched := process.launch(
		&reg,
		process.Process_Launch {
			program = STDIN_ECHO_PROGRAM,
			args = STDIN_ECHO_ARGS,
			workspace = 1,
		},
	)
	testing.expect(t, launched, "echo child should launch")
	if !launched {
		return
	}
	testing.expect(t, process.write(&reg, id, "ping\n"), "queue ping")
	start := time.now()
	out := ""
	for time.since(start) < 5 * time.Second {
		chunk, _ := process.drain_stdout(&reg, id, context.temp_allocator)
		if len(chunk) > 0 {
			out = strings.concatenate({out, chunk}, context.temp_allocator)
			if strings.contains(out, "echo:ping") {
				return
			}
		}
		time.sleep(10 * time.Millisecond)
	}
	testing.expectf(t, false, "writer thread should deliver stdin; out=%q pending=%d", out, process.pending_stdin(&reg, id))
}

// A child that never reads stdin must not freeze the UI on write (AppHang path for dual LSP).
@(test)
play_process_write_does_not_block_when_stdin_full :: proc(t: ^testing.T) {
	reg: process.Process_Registry
	process.init(&reg)
	defer process.destroy(&reg)

	id, launched := process.launch(
		&reg,
		process.Process_Launch {
			program = STDIN_SLEEP_PROGRAM,
			args = STDIN_SLEEP_ARGS,
			workspace = 1,
		},
	)
	testing.expect(t, launched, "sleeper should launch")
	if !launched {
		return
	}

	// Fill well past the pipe buffer while the child never reads. Writer thread may block on
	// write; the UI-facing write() must still return immediately.
	chunk := strings.repeat("x", 64 * 1024, context.temp_allocator)
	start := time.now()
	for _ in 0 ..< 40 {
		ok := process.write(&reg, id, chunk)
		testing.expect(t, ok, "write should queue without blocking")
		if !ok {
			return
		}
	}
	elapsed := time.since(start)
	testing.expectf(
		t,
		elapsed < 2 * time.Second,
		"UI write path blocked for %v (writer thread should absorb WriteFile)",
		elapsed,
	)
}
