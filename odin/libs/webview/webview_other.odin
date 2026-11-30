#+build !windows
package webview

// No embedded browser off Windows yet: hosts are always Unavailable.

Host :: struct {
	failure: string,
}

create :: proc(parent: rawptr, user_data_dir: string) -> ^Host {
	h := new(Host)
	h.failure = "embedded browser needs WebView2 (Windows)"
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
