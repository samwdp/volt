#+build !windows
#+build !linux
#+build !darwin
package webview

// Unsupported OS: hosts are always Unavailable.

Host :: struct {
	failure: string,
}

create :: proc(parent: rawptr, user_data_dir: string) -> ^Host {
	_ = parent
	_ = user_data_dir
	h := new(Host)
	h.failure = "embedded browser unsupported on this OS"
	return h
}

destroy :: proc(h: ^Host) {
	free(h)
}

status :: proc(h: ^Host) -> Status {
	return .Unavailable
}

failure :: proc(h: ^Host) -> string {
	return h.failure
}

sync :: proc(h: ^Host, surfaces: []Surface, render_w, render_h: f32) {}

apply :: proc(h: ^Host, key: Key, op: Op) {}

focus_parent :: proc(h: ^Host) {}

drain :: proc(h: ^Host, out: ^[dynamic]Event) {}
