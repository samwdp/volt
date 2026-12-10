#+build windows
package editor

import "core:strings"
import win "core:sys/windows"

// Windows platform layer for Oil and Pdf external actions. oil_unix.odin provides the same procs.

// Moves `path` to the Recycle Bin via the shell file operation (with undo).
oil_trash_platform :: proc(path: string) -> bool {
	native, _ := strings.replace_all(path, "/", "\\", context.temp_allocator)
	// pFrom is a list of paths, each NUL-terminated, ending with an extra NUL.
	from := win.utf8_to_utf16(native, context.temp_allocator)
	list := make([]u16, len(from) + 2, context.temp_allocator)
	copy(list, from)
	op := win.SHFILEOPSTRUCTW {
		wFunc  = win.FO_DELETE,
		pFrom  = cstring16(raw_data(list)),
		fFlags = win.FOF_ALLOWUNDO | win.FOF_NOCONFIRMATION | win.FOF_SILENT | win.FOF_NOERRORUI,
	}
	return win.SHFileOperationW(&op) == 0 && !op.fAnyOperationsAborted
}

// Opens `path` with the shell's default handler (Explorer).
open_external_platform :: proc(path: string) -> bool {
	native, _ := strings.replace_all(path, "/", "\\", context.temp_allocator)
	result := win.ShellExecuteW(
		nil,
		win.utf8_to_wstring("open"),
		win.utf8_to_wstring(native),
		nil,
		nil,
		win.SW_SHOWNORMAL,
	)
	return uintptr(rawptr(result)) > 32
}
