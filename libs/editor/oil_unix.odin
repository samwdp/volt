#+build !windows
package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sys/posix"
import "core:time"

// Opens `path` with the platform default handler (`xdg-open` on Linux, `open` on macOS).
oil_open_external_unix :: proc(path: string) -> bool {
	program := "xdg-open"
	when ODIN_OS == .Darwin {
		program = "open"
	}
	prog_c := strings.clone_to_cstring(program, context.temp_allocator)
	path_c := strings.clone_to_cstring(path, context.temp_allocator)
	argv := [?]cstring{prog_c, path_c, nil}
	pid := posix.fork()
	if pid < 0 {
		return false
	}
	if pid == 0 {
		_ = posix.setsid()
		_ = posix.execvp(prog_c, raw_data(argv[:]))
		posix._exit(127)
	}
	// Reap later via SIGCHLD default; do not block the UI on the helper.
	return true
}

// Best-effort trash without a GUI prompt: XDG Trash on Linux, ~/.Trash on macOS.
oil_trash_unix :: proc(path: string) -> bool {
	if len(path) == 0 || !os.exists(path) {
		return false
	}
	trash_dir := unix_trash_dir(context.temp_allocator)
	if trash_dir == "" {
		return false
	}
	files_dir := trash_dir
	info_dir := ""
	when ODIN_OS != .Darwin {
		files_dir, _ = filepath.join({trash_dir, "files"}, context.temp_allocator)
		info_dir, _ = filepath.join({trash_dir, "info"}, context.temp_allocator)
		if !ensure_dir(files_dir) || !ensure_dir(info_dir) {
			return false
		}
	} else {
		if !ensure_dir(files_dir) {
			return false
		}
	}
	base := filepath.base(path)
	dest, _ := filepath.join({files_dir, base}, context.temp_allocator)
	if os.exists(dest) {
		stamp := fmt.tprintf("%s-%v", base, time.now()._nsec)
		dest, _ = filepath.join({files_dir, stamp}, context.temp_allocator)
		base = filepath.base(dest)
	}
	from_c := strings.clone_to_cstring(path, context.temp_allocator)
	to_c := strings.clone_to_cstring(dest, context.temp_allocator)
	if posix.rename(from_c, to_c) != 0 {
		return false
	}
	if info_dir != "" {
		info_name := strings.concatenate({base, ".trashinfo"}, context.temp_allocator)
		info_path, _ := filepath.join({info_dir, info_name}, context.temp_allocator)
		body := fmt.tprintf("[Trash Info]\nPath=%s\nDeletionDate=%s\n", path, time_iso_basic())
		_ = os.write_entire_file(info_path, transmute([]byte)body)
	}
	return true
}

@(private)
unix_trash_dir :: proc(allocator := context.allocator) -> string {
	when ODIN_OS == .Darwin {
		home, ok := os.lookup_env("HOME", context.temp_allocator)
		if !ok || home == "" {
			return ""
		}
		joined, _ := filepath.join({home, ".Trash"}, allocator)
		return joined
	} else {
		if data, ok := os.lookup_env("XDG_DATA_HOME", context.temp_allocator); ok && data != "" {
			joined, _ := filepath.join({data, "Trash"}, allocator)
			return joined
		}
		home, ok := os.lookup_env("HOME", context.temp_allocator)
		if !ok || home == "" {
			return ""
		}
		joined, _ := filepath.join({home, ".local", "share", "Trash"}, allocator)
		return joined
	}
}

@(private)
ensure_dir :: proc(path: string) -> bool {
	if os.exists(path) {
		return true
	}
	return os.make_directory(path) == nil
}

@(private)
time_iso_basic :: proc() -> string {
	t := time.now()
	y, mo, d := time.date(t)
	h, mi, s := time.clock(t)
	return fmt.tprintf("%04d%02d%02dT%02d%02d%02d", y, int(mo), d, h, mi, s)
}

// Unix platform layer for Oil and Pdf external actions. oil_windows.odin provides the same procs.

oil_trash_platform :: proc(path: string) -> bool {
	return oil_trash_unix(path)
}

open_external_platform :: proc(path: string) -> bool {
	return oil_open_external_unix(path)
}
