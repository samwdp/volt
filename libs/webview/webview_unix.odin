#+build linux, darwin
package webview

import "core:c"
import "core:dynlib"
import "core:os"
import "core:path/filepath"
import "core:strings"

// Loads vendor libvolt_webview next to the executable (built by build.sh).

Rect_C :: struct {
	x, y, w, h: i32,
}

Event_C :: struct {
	kind:      i32,
	workspace: i32,
	buffer:    i32,
	text:      cstring,
}

Host :: struct {
	raw:     rawptr,
	lib:     dynlib.Library,
	failure: string,
	ready:   bool,
	// Bound symbols
	create:       proc "c" (parent: rawptr, user_data_dir: cstring) -> rawptr,
	destroy_fn:   proc "c" (host: rawptr),
	ready_fn:     proc "c" (host: rawptr) -> c.int,
	failure_fn:   proc "c" (host: rawptr) -> cstring,
	sync_fn:      proc "c" (host: rawptr, workspace, buffer: c.int, url: cstring, nav_serial, visible: c.int, rect: Rect_C),
	back_fn:      proc "c" (host: rawptr, workspace, buffer: c.int),
	forward_fn:   proc "c" (host: rawptr, workspace, buffer: c.int),
	reload_fn:    proc "c" (host: rawptr, workspace, buffer: c.int),
	focus_fn:     proc "c" (host: rawptr, workspace, buffer: c.int),
	focus_parent: proc "c" (host: rawptr),
	poll_fn:      proc "c" (host: rawptr, out: [^]Event_C, max: c.int) -> c.int,
	free_fn:      proc "c" (p: rawptr),
}

when ODIN_OS == .Darwin {
	WEBVIEW_LIB_NAME :: "libvolt_webview.dylib"
} else {
	WEBVIEW_LIB_NAME :: "libvolt_webview.so"
}

create :: proc(parent: rawptr, user_data_dir: string) -> ^Host {
	h := new(Host)
	lib_path := sibling_lib(WEBVIEW_LIB_NAME)
	defer delete(lib_path)
	lib, ok := dynlib.load_library(lib_path)
	if !ok {
		h.failure = strings.clone("embedded browser: libvolt_webview missing (run ./build.sh)")
		return h
	}
	h.lib = lib
	if !bind(h) {
		dynlib.unload_library(lib)
		h.lib = {}
		h.failure = strings.clone("embedded browser: libvolt_webview symbols missing")
		return h
	}
	dir_c := strings.clone_to_cstring(user_data_dir, context.temp_allocator)
	h.raw = h.create(parent, dir_c)
	if h.raw == nil || h.ready_fn(h.raw) == 0 {
		msg := h.failure_fn(h.raw) if h.raw != nil else cstring("create failed")
		h.failure = strings.clone(string(msg))
		if h.raw != nil {
			h.destroy_fn(h.raw)
			h.raw = nil
		}
		return h
	}
	h.ready = true
	return h
}

destroy :: proc(h: ^Host) {
	if h == nil {
		return
	}
	if h.raw != nil && h.destroy_fn != nil {
		h.destroy_fn(h.raw)
	}
	if h.lib != {} {
		dynlib.unload_library(h.lib)
	}
	delete(h.failure)
	free(h)
}

status :: proc(h: ^Host) -> Status {
	if h == nil {
		return .Unavailable
	}
	if h.ready {
		return .Ready
	}
	if len(h.failure) > 0 {
		return .Unavailable
	}
	return .Starting
}

failure :: proc(h: ^Host) -> string {
	return h.failure if h != nil else ""
}

sync :: proc(h: ^Host, surfaces: []Surface, render_w, render_h: f32) {
	_ = render_w
	_ = render_h
	if h == nil || !h.ready || h.sync_fn == nil {
		return
	}
	for s in surfaces {
		url_c := strings.clone_to_cstring(s.url, context.temp_allocator)
		h.sync_fn(
			h.raw,
			c.int(s.key.workspace),
			c.int(s.key.buffer),
			url_c,
			c.int(s.nav_serial),
			1 if s.visible else 0,
			Rect_C{s.rect.x, s.rect.y, s.rect.w, s.rect.h},
		)
	}
}

apply :: proc(h: ^Host, key: Key, op: Op) {
	if h == nil || !h.ready {
		return
	}
	ws, buf := c.int(key.workspace), c.int(key.buffer)
	switch op {
	case .Back:
		h.back_fn(h.raw, ws, buf)
	case .Forward:
		h.forward_fn(h.raw, ws, buf)
	case .Reload:
		h.reload_fn(h.raw, ws, buf)
	case .Focus:
		h.focus_fn(h.raw, ws, buf)
	}
}

focus_parent :: proc(h: ^Host) {
	if h != nil && h.ready && h.focus_parent != nil {
		h.focus_parent(h.raw)
	}
}

drain :: proc(h: ^Host, out: ^[dynamic]Event) {
	if h == nil || !h.ready || h.poll_fn == nil {
		return
	}
	buf: [32]Event_C
	n := int(h.poll_fn(h.raw, raw_data(buf[:]), c.int(len(buf))))
	for i in 0 ..< n {
		ev := buf[i]
		text := ""
		if ev.text != nil {
			text = strings.clone(string(ev.text))
			h.free_fn(rawptr(ev.text))
		}
		append(out, Event {
			kind = event_kind(ev.kind),
			key = {int(ev.workspace), int(ev.buffer)},
			text = text,
		})
	}
}

@(private)
event_kind :: proc(k: i32) -> Event_Kind {
	switch k {
	case 1:
		return .Location
	case 2:
		return .Title
	case 3:
		return .Loading_Started
	case 4:
		return .Loading_Finished
	case 5:
		return .Focus_Gained
	case 6:
		return .Focus_Lost
	case 7:
		return .Escape
	case 8:
		return .New_Window
	}
	return .Location
}

@(private)
bind :: proc(h: ^Host) -> bool {
	set :: proc(lib: dynlib.Library, name: string, dest: ^$T) -> bool {
		ptr, found := dynlib.symbol_address(lib, name)
		if !found {
			return false
		}
		dest^ = auto_cast ptr
		return true
	}
	ok := true
	ok = ok && set(h.lib, "volt_webview_create", &h.create)
	ok = ok && set(h.lib, "volt_webview_destroy", &h.destroy_fn)
	ok = ok && set(h.lib, "volt_webview_ready", &h.ready_fn)
	ok = ok && set(h.lib, "volt_webview_failure", &h.failure_fn)
	ok = ok && set(h.lib, "volt_webview_sync", &h.sync_fn)
	ok = ok && set(h.lib, "volt_webview_back", &h.back_fn)
	ok = ok && set(h.lib, "volt_webview_forward", &h.forward_fn)
	ok = ok && set(h.lib, "volt_webview_reload", &h.reload_fn)
	ok = ok && set(h.lib, "volt_webview_focus", &h.focus_fn)
	ok = ok && set(h.lib, "volt_webview_focus_parent", &h.focus_parent)
	ok = ok && set(h.lib, "volt_webview_poll", &h.poll_fn)
	ok = ok && set(h.lib, "volt_webview_free", &h.free_fn)
	return ok
}

@(private)
sibling_lib :: proc(name: string) -> string {
	dir, err := os.get_executable_directory(context.allocator)
	if err != nil {
		return strings.clone(name)
	}
	defer delete(dir)
	path, _ := filepath.join({dir, name}, context.allocator)
	return path
}
