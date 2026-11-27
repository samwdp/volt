// Package play drives the real editor on a hidden shell for Play tests (ADR 0013).
package play

import "libs:shell"

Play :: struct {
	shell: shell.Shell,
}

// Opens the production shell hidden and renders one frame so the window is fully realized.
open :: proc() -> (p: Play, ok: bool) {
	options := shell.DEFAULT_OPTIONS
	options.title = "Volt Play"
	options.hidden = true

	p.shell = shell.open(options) or_return
	if !shell.frame(&p.shell) {
		shell.close(&p.shell)
		return {}, false
	}
	return p, true
}

close :: proc(p: ^Play) -> bool {
	return shell.close(&p.shell)
}

is_open :: proc(p: ^Play) -> bool {
	return shell.is_open(&p.shell)
}

is_hidden :: proc(p: ^Play) -> bool {
	return shell.is_hidden(&p.shell)
}
