#+build windows
package webview

import "base:runtime"
import "core:dynlib"
import "core:os"
import "core:path/filepath"
import "core:strings"
import win "core:sys/windows"

// WebView2 over COM, without the SDK (ADR 0014). The runtime environment comes from
// `WebView2Loader.dll` next to the executable when one is shipped, else straight from the
// installed Evergreen runtime's `EmbeddedBrowserWebView.dll` (the loader's own lookup: the
// `EBWebView` registry value of the runtime's EdgeUpdate client). Each page is a controller
// parented to the editor window; everything runs on the UI thread, and WebView2 callbacks arrive
// while SDL pumps window messages.

@(private)
HRESULT :: win.HRESULT
@(private)
S_OK :: HRESULT(0)
@(private)
E_NOINTERFACE :: HRESULT(-2147467262) // 0x80004002
@(private)
RPC_E_CHANGED_MODE :: HRESULT(-2147417850) // 0x80010106

@(private)
WEBVIEW2_CLIENT :: `SOFTWARE\Microsoft\EdgeUpdate\ClientState\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}`
@(private)
RRF_SUBKEY_WOW6432KEY :: 0x00020000
@(private)
KEY_EVENT_KIND_KEY_DOWN :: 0
@(private)
MOVE_FOCUS_REASON_PROGRAMMATIC :: 0

// --- COM surface (only the slots Volt calls are typed; vtable order follows WebView2.h) ---------

@(private)
IUnknown_Vtbl :: struct {
	QueryInterface: proc "system" (this: rawptr, riid: ^win.GUID, out: ^rawptr) -> HRESULT,
	AddRef:         proc "system" (this: rawptr) -> u32,
	Release:        proc "system" (this: rawptr) -> u32,
}

@(private)
Add_Handler :: proc "system" (this: rawptr, handler: ^Handler, token: ^i64) -> HRESULT

@(private)
Environment :: struct {
	vtbl: ^struct {
		using unknown:                IUnknown_Vtbl,
		CreateCoreWebView2Controller: proc "system" (this: ^Environment, parent: win.HWND, handler: ^Handler) -> HRESULT,
	},
}

@(private)
Controller :: struct {
	vtbl: ^struct {
		using unknown:                IUnknown_Vtbl,
		get_IsVisible:                rawptr,
		put_IsVisible:                proc "system" (this: ^Controller, visible: win.BOOL) -> HRESULT,
		get_Bounds:                   rawptr,
		put_Bounds:                   proc "system" (this: ^Controller, bounds: win.RECT) -> HRESULT,
		// ZoomFactor get/put, ZoomFactorChanged add/remove, SetBoundsAndZoomFactor.
		_zoom:                        [5]rawptr,
		MoveFocus:                    proc "system" (this: ^Controller, reason: i32) -> HRESULT,
		_move_focus_requested:        [2]rawptr,
		add_GotFocus:                 Add_Handler,
		remove_GotFocus:              rawptr,
		add_LostFocus:                Add_Handler,
		remove_LostFocus:             rawptr,
		add_AcceleratorKeyPressed:    Add_Handler,
		remove_AcceleratorKeyPressed: rawptr,
		// ParentWindow get/put, NotifyParentWindowPositionChanged.
		_parent:                      [3]rawptr,
		Close:                        proc "system" (this: ^Controller) -> HRESULT,
		get_CoreWebView2:             proc "system" (this: ^Controller, out: ^^WebView) -> HRESULT,
	},
}

@(private)
WebView :: struct {
	vtbl: ^struct {
		using unknown:                IUnknown_Vtbl,
		get_Settings:                 rawptr,
		get_Source:                   proc "system" (this: ^WebView, out: ^win.LPWSTR) -> HRESULT,
		Navigate:                     proc "system" (this: ^WebView, uri: win.LPCWSTR) -> HRESULT,
		NavigateToString:             rawptr,
		add_NavigationStarting:       Add_Handler,
		remove_NavigationStarting:    rawptr,
		_content_loading:             [2]rawptr,
		add_SourceChanged:            Add_Handler,
		remove_SourceChanged:         rawptr,
		_history_changed:             [2]rawptr,
		add_NavigationCompleted:      Add_Handler,
		remove_NavigationCompleted:   rawptr,
		// Frame navigation starting/completed, script dialogs, permissions, process failed.
		_frames_dialogs:              [10]rawptr,
		// Add/RemoveScriptToExecuteOnDocumentCreated, ExecuteScript, CapturePreview.
		_scripts:                     [4]rawptr,
		Reload:                       proc "system" (this: ^WebView) -> HRESULT,
		// PostWebMessageAsJson/String, WebMessageReceived add/remove.
		_messages:                    [4]rawptr,
		// CallDevToolsProtocolMethod, BrowserProcessId, CanGoBack, CanGoForward.
		_devtools_history:            [4]rawptr,
		GoBack:                       proc "system" (this: ^WebView) -> HRESULT,
		GoForward:                    proc "system" (this: ^WebView) -> HRESULT,
		// GetDevToolsProtocolEventReceiver, Stop.
		_receiver_stop:               [2]rawptr,
		add_NewWindowRequested:       Add_Handler,
		remove_NewWindowRequested:    rawptr,
		add_DocumentTitleChanged:     Add_Handler,
		remove_DocumentTitleChanged:  rawptr,
		get_DocumentTitle:            proc "system" (this: ^WebView, out: ^win.LPWSTR) -> HRESULT,
	},
}

@(private)
Accelerator_Args :: struct {
	vtbl: ^struct {
		using unknown:         IUnknown_Vtbl,
		get_KeyEventKind:      proc "system" (this: ^Accelerator_Args, out: ^i32) -> HRESULT,
		get_VirtualKey:        proc "system" (this: ^Accelerator_Args, out: ^u32) -> HRESULT,
		get_KeyEventLParam:    rawptr,
		get_PhysicalKeyStatus: rawptr,
		get_Handled:           rawptr,
		put_Handled:           proc "system" (this: ^Accelerator_Args, handled: win.BOOL) -> HRESULT,
	},
}

@(private)
New_Window_Args :: struct {
	vtbl: ^struct {
		using unknown: IUnknown_Vtbl,
		get_Uri:       proc "system" (this: ^New_Window_Args, out: ^win.LPWSTR) -> HRESULT,
		put_NewWindow: rawptr,
		get_NewWindow: rawptr,
		put_Handled:   proc "system" (this: ^New_Window_Args, handled: win.BOOL) -> HRESULT,
	},
}

@(private)
Create_Environment_Proc :: proc "system" (
	browser_folder: win.LPCWSTR,
	user_data_folder: win.LPCWSTR,
	options: rawptr,
	handler: ^Handler,
) -> HRESULT

// EmbeddedBrowserWebView.dll: (check running instance, runtime type 0 = installed, user data
// folder, options, handler).
@(private)
Create_Environment_Internal_Proc :: proc "system" (
	check_running_instance: bool,
	runtime_type: i32,
	user_data_folder: win.LPCWSTR,
	options: rawptr,
	handler: ^Handler,
) -> HRESULT

// --- Callback objects ---------------------------------------------------------------------------

@(private)
Handler_Kind :: enum {
	Environment_Created,
	Controller_Created,
	Extension_Added,
	Source_Changed,
	Title_Changed,
	Navigation_Starting,
	Navigation_Completed,
	New_Window,
	Accelerator_Key,
	Got_Focus,
	Lost_Focus,
}

// One COM callback object. It keeps its Host alive (refcount) so a late callback after `destroy`
// is still safe.
@(private)
Handler :: struct {
	vtbl: rawptr,
	refs: u32,
	kind: Handler_Kind,
	host: ^Host,
	key:  Key,
}

@(private)
Completed_Vtbl :: struct {
	using unknown: IUnknown_Vtbl,
	Invoke:        proc "system" (this: ^Handler, result: HRESULT, created: rawptr) -> HRESULT,
}

@(private)
Event_Vtbl :: struct {
	using unknown: IUnknown_Vtbl,
	Invoke:        proc "system" (this: ^Handler, sender: rawptr, args: rawptr) -> HRESULT,
}

@(private)
completed_vtbl := Completed_Vtbl {
	unknown = {handler_query_interface, handler_add_ref, handler_release},
	Invoke = handler_completed,
}

@(private)
event_vtbl := Event_Vtbl {
	unknown = {handler_query_interface, handler_add_ref, handler_release},
	Invoke = handler_event,
}

@(private)
IID_IUNKNOWN := win.GUID{0x00000000, 0x0000, 0x0000, {0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}}

@(private)
HANDLER_IIDS := [Handler_Kind]win.GUID {
	.Environment_Created  = {0x4e8a3389, 0xc9d8, 0x4bd2, {0xb6, 0xb5, 0x12, 0x4f, 0xee, 0x6c, 0xc1, 0x4d}},
	.Controller_Created   = {0x6c4819f3, 0xc9b7, 0x4260, {0x81, 0x27, 0xc9, 0xf5, 0xbd, 0xe7, 0xf6, 0x8c}},
	.Extension_Added      = {0xdf1aab27, 0x82b9, 0x4ab6, {0xaa, 0xe8, 0x01, 0x7a, 0x49, 0x39, 0x8c, 0x14}},
	.Source_Changed       = {0x3c067f9f, 0x5388, 0x4772, {0x8b, 0x48, 0x79, 0xf7, 0xef, 0x1a, 0xb3, 0x7c}},
	.Title_Changed        = {0xf5f2b923, 0x953e, 0x4042, {0x9f, 0x95, 0xf3, 0xa1, 0x18, 0xe1, 0xaf, 0xd4}},
	.Navigation_Starting  = {0x9adbe429, 0xf36d, 0x432b, {0x9d, 0xdc, 0xf8, 0x88, 0x1f, 0xbd, 0x76, 0xe3}},
	.Navigation_Completed = {0xd33a35bf, 0x1c49, 0x4f98, {0x93, 0xab, 0x00, 0x6e, 0x05, 0x33, 0xfe, 0x1c}},
	.New_Window           = {0xd4c185fe, 0xc81c, 0x4989, {0x97, 0xaf, 0x2d, 0x3f, 0xa7, 0xab, 0x56, 0x51}},
	.Accelerator_Key      = {0xb29c7e28, 0xfa79, 0x41a8, {0x8e, 0x44, 0x65, 0x81, 0x1c, 0x76, 0xdc, 0xb2}},
	.Got_Focus            = {0x05ea24bd, 0x6452, 0x4926, {0x90, 0x14, 0x4b, 0x82, 0xb4, 0x98, 0x13, 0x5d}},
	.Lost_Focus           = {0x05ea24bd, 0x6452, 0x4926, {0x90, 0x14, 0x4b, 0x82, 0xb4, 0x98, 0x13, 0x5d}},
}

@(private)
new_handler :: proc(h: ^Host, kind: Handler_Kind, key: Key) -> ^Handler {
	handler := new(Handler, h.ctx.allocator)
	handler.vtbl = &completed_vtbl if kind == .Environment_Created || kind == .Controller_Created || kind == .Extension_Added else &event_vtbl
	handler.refs = 1
	handler.kind = kind
	handler.host = h
	handler.key = key
	h.refs += 1
	return handler
}

@(private)
unknown_release :: proc "contextless" (object: rawptr) {
	if object != nil {
		(^^IUnknown_Vtbl)(object)^.Release(object)
	}
}

@(private)
handler_query_interface :: proc "system" (this: rawptr, riid: ^win.GUID, out: ^rawptr) -> HRESULT {
	handler := (^Handler)(this)
	if riid^ == IID_IUNKNOWN || riid^ == HANDLER_IIDS[handler.kind] {
		handler.refs += 1
		out^ = this
		return S_OK
	}
	out^ = nil
	return E_NOINTERFACE
}

@(private)
handler_add_ref :: proc "system" (this: rawptr) -> u32 {
	handler := (^Handler)(this)
	handler.refs += 1
	return handler.refs
}

@(private)
handler_release :: proc "system" (this: rawptr) -> u32 {
	handler := (^Handler)(this)
	handler.refs -= 1
	refs := handler.refs
	if refs == 0 {
		h := handler.host
		context = h.ctx
		free(handler, h.ctx.allocator)
		host_release(h)
	}
	return refs
}

@(private)
handler_completed :: proc "system" (this: ^Handler, result: HRESULT, created: rawptr) -> HRESULT {
	h := this.host
	context = h.ctx
	switch this.kind {
	case .Environment_Created:
		environment_created(h, result, (^Environment)(created))
	case .Controller_Created:
		controller_created(h, this.key, result, (^Controller)(created))
	case .Extension_Added:
		add_next_extension(h)
	case .Source_Changed, .Title_Changed, .Navigation_Starting, .Navigation_Completed, .New_Window, .Accelerator_Key, .Got_Focus, .Lost_Focus:
	}
	return S_OK
}

@(private)
handler_event :: proc "system" (this: ^Handler, sender: rawptr, args: rawptr) -> HRESULT {
	h := this.host
	context = h.ctx
	if h.dead {
		return S_OK
	}
	inst := find_instance(h, this.key)
	if inst == nil || inst.view == nil {
		return S_OK
	}
	switch this.kind {
	case .Environment_Created, .Controller_Created, .Extension_Added:
	case .Source_Changed:
		text: win.LPWSTR
		if inst.view.vtbl.get_Source(inst.view, &text) == S_OK {
			push_event(h, .Location, this.key, take_wide(text))
		}
	case .Title_Changed:
		text: win.LPWSTR
		if inst.view.vtbl.get_DocumentTitle(inst.view, &text) == S_OK {
			push_event(h, .Title, this.key, take_wide(text))
		}
	case .Navigation_Starting:
		push_event(h, .Loading_Started, this.key, "")
	case .Navigation_Completed:
		push_event(h, .Loading_Finished, this.key, "")
	case .New_Window:
		request := (^New_Window_Args)(args)
		text: win.LPWSTR
		url := ""
		if request.vtbl.get_Uri(request, &text) == S_OK {
			url = take_wide(text)
		}
		// Handled without a NewWindow: no popup window; the editor opens a Browser Buffer.
		request.vtbl.put_Handled(request, true)
		push_event(h, .New_Window, this.key, url)
	case .Accelerator_Key:
		key_args := (^Accelerator_Args)(args)
		kind: i32
		vk: u32
		if key_args.vtbl.get_KeyEventKind(key_args, &kind) != S_OK || kind != KEY_EVENT_KIND_KEY_DOWN {
			break
		}
		if key_args.vtbl.get_VirtualKey(key_args, &vk) != S_OK || vk != win.VK_ESCAPE {
			break
		}
		if win.GetKeyState(win.VK_CONTROL) < 0 || win.GetKeyState(win.VK_MENU) < 0 || win.GetKeyState(win.VK_SHIFT) < 0 {
			break
		}
		key_args.vtbl.put_Handled(key_args, true)
		focus_parent(h)
		push_event(h, .Escape, this.key, "")
	case .Got_Focus:
		inst.focused = true
		push_event(h, .Focus_Gained, this.key, "")
	case .Lost_Focus:
		inst.focused = false
		push_event(h, .Focus_Lost, this.key, "")
	}
	return S_OK
}

// UTF-8 copy of a CoTaskMem string, which is freed.
@(private)
take_wide :: proc(text: win.LPWSTR) -> string {
	if text == nil {
		return ""
	}
	out, _ := win.wstring_to_utf8(win.wstring(text), -1, context.allocator)
	win.CoTaskMemFree(text)
	return out
}

// --- Host ---------------------------------------------------------------------------------------

@(private)
Instance :: struct {
	key:            Key,
	controller:     ^Controller,
	view:           ^WebView,
	// CreateCoreWebView2Controller is in flight.
	creating:       bool,
	// What the caller wants (url owned).
	url:            string,
	nav_serial:     int,
	want_visible:   bool,
	want_bounds:    win.RECT,
	// What the controller currently has.
	visible:        bool,
	bounds:         win.RECT,
	applied_serial: int,
	focused:        bool,
	focus_pending:  bool,
}

Host :: struct {
	ctx:               runtime.Context,
	// The owner's reference plus one per live Handler.
	refs:              int,
	dead:              bool,
	parent:            win.HWND,
	status:            Status,
	failure:           string,
	user_data_dir:      string,
	extensions_loaded:  bool,
	pending_extensions: [dynamic]string,
	extension_profile7: rawptr,
	env:                ^Environment,
	instances:         [dynamic]^Instance,
	events:            [dynamic]Event,
}

// Starts a host whose pages are children of the window `parent` (an HWND), keeping browser
// profile data under `user_data_dir`. The runtime environment is created asynchronously; check
// `status`. A missing runtime leaves the host Unavailable with `failure` set.
create :: proc(parent: rawptr, user_data_dir: string) -> ^Host {
	h := new(Host)
	h.ctx = context
	h.refs = 1
	h.parent = win.HWND(parent)
	h.status = .Starting
	if h.parent == nil {
		fail(h, "no native window")
		return h
	}
	hr := win.CoInitializeEx(nil, .APARTMENTTHREADED)
	if hr == RPC_E_CHANGED_MODE {
		fail(h, "the UI thread is not a COM single-threaded apartment")
		return h
	}
	_ = os.make_directory_all(user_data_dir)
	h.user_data_dir = strings.clone(user_data_dir)
	data_dir := win.utf8_to_wstring(user_data_dir, context.temp_allocator)
	options := new_environment_options(user_data_dir)
	defer unknown_release(options)
	handler := new_handler(h, .Environment_Created, {})
	defer unknown_release(handler)
	result: HRESULT
	if create_proc, ok := loader_proc(); ok {
		result = create_proc(nil, data_dir, options, handler)
	} else if internal, internal_ok := runtime_proc(); internal_ok {
		result = internal(true, 0, data_dir, options, handler)
	} else {
		fail(h, "WebView2 runtime not installed")
		return h
	}
	if result != S_OK && h.status == .Starting {
		fail(h, "WebView2 environment creation failed")
	}
	return h
}

// Closes every page and releases the host. Late WebView2 callbacks still find it (dead) until the
// last one lets go.
destroy :: proc(h: ^Host) {
	if h == nil {
		return
	}
	for inst in h.instances {
		destroy_instance(h, inst)
	}
	clear(&h.instances)
	if h.env != nil {
		unknown_release(h.env)
		h.env = nil
	}
	destroy_events(&h.events)
	h.dead = true
	host_release(h)
}

@(private)
host_release :: proc(h: ^Host) {
	h.refs -= 1
	if h.refs > 0 {
		return
	}
	if h.extension_profile7 != nil {
		unknown_release(h.extension_profile7)
		h.extension_profile7 = nil
	}
	for dir in h.pending_extensions {
		delete(dir)
	}
	delete(h.pending_extensions)
	delete(h.instances)
	delete(h.events)
	delete(h.failure)
	delete(h.user_data_dir)
	free(h)
}

status :: proc(h: ^Host) -> Status {
	return h.status
}

failure :: proc(h: ^Host) -> string {
	return h.failure
}

@(private)
fail :: proc(h: ^Host, reason: string) {
	h.status = .Unavailable
	if len(h.failure) == 0 {
		h.failure = strings.clone(reason)
	}
}

// `WebView2Loader.dll` beside the executable, when shipped.
@(private)
loader_proc :: proc() -> (Create_Environment_Proc, bool) {
	exe_dir := filepath.dir(os.args[0])
	path, _ := filepath.join({exe_dir, "WebView2Loader.dll"}, context.temp_allocator)
	if !os.exists(path) {
		return nil, false
	}
	lib, ok := dynlib.load_library(path)
	if !ok {
		return nil, false
	}
	address, found := dynlib.symbol_address(lib, "CreateCoreWebView2EnvironmentWithOptions")
	if !found {
		return nil, false
	}
	return Create_Environment_Proc(address), true
}

// The installed Evergreen runtime's client DLL (kept loaded for the process lifetime).
@(private)
runtime_proc :: proc() -> (Create_Environment_Internal_Proc, bool) {
	arch: string
	#partial switch ODIN_ARCH {
	case .amd64:
		arch = "x64"
	case .arm64:
		arch = "arm64"
	case .i386:
		arch = "x86"
	case:
		return nil, false
	}
	Root :: struct {
		key:   win.HKEY,
		flags: win.DWORD,
	}
	roots := [?]Root{{win.HKEY_LOCAL_MACHINE, RRF_SUBKEY_WOW6432KEY}, {win.HKEY_CURRENT_USER, 0}}
	subkey := win.utf8_to_wstring(WEBVIEW2_CLIENT, context.temp_allocator)
	value := win.utf8_to_wstring("EBWebView", context.temp_allocator)
	for root in roots {
		buf: [1024]u16
		size := win.DWORD(size_of(buf))
		if win.RegGetValueW(root.key, subkey, value, win.RRF_RT_REG_SZ | root.flags, nil, &buf, &size) != 0 {
			continue
		}
		folder, _ := win.wstring_to_utf8(win.wstring(&buf[0]), -1, context.temp_allocator)
		path, _ := filepath.join({folder, "EBWebView", arch, "EmbeddedBrowserWebView.dll"}, context.temp_allocator)
		if !os.exists(path) {
			continue
		}
		lib, ok := dynlib.load_library(path)
		if !ok {
			continue
		}
		if address, found := dynlib.symbol_address(lib, "CreateWebViewEnvironmentWithOptionsInternal"); found {
			return Create_Environment_Internal_Proc(address), true
		}
	}
	return nil, false
}

@(private)
environment_created :: proc(h: ^Host, result: HRESULT, env: ^Environment) {
	if h.dead {
		return
	}
	if result != S_OK || env == nil {
		fail(h, "WebView2 environment creation failed")
		return
	}
	env.vtbl.AddRef(env)
	h.env = env
	h.status = .Ready
}

@(private)
controller_created :: proc(h: ^Host, key: Key, result: HRESULT, controller: ^Controller) {
	inst := find_instance(h, key) if !h.dead else nil
	if inst == nil || !inst.creating {
		// The page was dropped while its controller was being made.
		if result == S_OK && controller != nil {
			controller.vtbl.Close(controller)
		}
		return
	}
	inst.creating = false
	if result != S_OK || controller == nil {
		return
	}
	view: ^WebView
	if controller.vtbl.get_CoreWebView2(controller, &view) != S_OK || view == nil {
		controller.vtbl.Close(controller)
		return
	}
	controller.vtbl.AddRef(controller)
	inst.controller = controller
	inst.view = view
	inst.visible = true
	inst.bounds = {}
	token: i64
	subscribe :: proc(h: ^Host, add: Add_Handler, this: rawptr, kind: Handler_Kind, key: Key, token: ^i64) {
		handler := new_handler(h, kind, key)
		add(this, handler, token)
		unknown_release(handler)
	}
	subscribe(h, view.vtbl.add_SourceChanged, view, .Source_Changed, key, &token)
	subscribe(h, view.vtbl.add_DocumentTitleChanged, view, .Title_Changed, key, &token)
	subscribe(h, view.vtbl.add_NavigationStarting, view, .Navigation_Starting, key, &token)
	subscribe(h, view.vtbl.add_NavigationCompleted, view, .Navigation_Completed, key, &token)
	subscribe(h, view.vtbl.add_NewWindowRequested, view, .New_Window, key, &token)
	subscribe(h, controller.vtbl.add_GotFocus, controller, .Got_Focus, key, &token)
	subscribe(h, controller.vtbl.add_LostFocus, controller, .Lost_Focus, key, &token)
	subscribe(h, controller.vtbl.add_AcceleratorKeyPressed, controller, .Accelerator_Key, key, &token)
	load_profile_extensions(h, view)
	apply_state(h, inst)
}

@(private)
find_instance :: proc(h: ^Host, key: Key) -> ^Instance {
	for inst in h.instances {
		if inst.key == key {
			return inst
		}
	}
	return nil
}

@(private)
destroy_instance :: proc(h: ^Host, inst: ^Instance) {
	if inst.focused {
		focus_parent(h)
	}
	if inst.controller != nil {
		inst.controller.vtbl.Close(inst.controller)
		unknown_release(inst.view)
		unknown_release(inst.controller)
	}
	delete(inst.url)
	free(inst)
}

// Pushes the wanted bounds, visibility, URL and focus to a page's controller.
@(private)
apply_state :: proc(h: ^Host, inst: ^Instance) {
	c := inst.controller
	if c == nil {
		return
	}
	if inst.want_visible && inst.bounds != inst.want_bounds {
		c.vtbl.put_Bounds(c, inst.want_bounds)
		inst.bounds = inst.want_bounds
	}
	if inst.visible != inst.want_visible {
		if !inst.want_visible && inst.focused {
			focus_parent(h)
		}
		c.vtbl.put_IsVisible(c, win.BOOL(inst.want_visible))
		inst.visible = inst.want_visible
	}
	if inst.applied_serial != inst.nav_serial && len(inst.url) > 0 {
		inst.applied_serial = inst.nav_serial
		inst.view.vtbl.Navigate(inst.view, win.utf8_to_wstring(inst.url, context.temp_allocator))
	}
	if inst.focus_pending && inst.visible {
		inst.focus_pending = false
		c.vtbl.MoveFocus(c, MOVE_FOCUS_REASON_PROGRAMMATIC)
	}
}

// Reconciles the pages with `surfaces`: pages not listed are destroyed, listed ones are created
// (once first visible), moved, shown or hidden and navigated. `render_w`/`render_h` is the size
// the surface rects are measured in.
sync :: proc(h: ^Host, surfaces: []Surface, render_w, render_h: f32) {
	if h.status == .Unavailable {
		return
	}
	for i := len(h.instances) - 1; i >= 0; i -= 1 {
		inst := h.instances[i]
		listed := false
		for s in surfaces {
			if s.key == inst.key {
				listed = true
				break
			}
		}
		if !listed {
			destroy_instance(h, inst)
			ordered_remove(&h.instances, i)
		}
	}
	client: win.RECT
	win.GetClientRect(h.parent, &client)
	sx := f32(client.right - client.left) / render_w if render_w > 0 else 1
	sy := f32(client.bottom - client.top) / render_h if render_h > 0 else 1
	for s in surfaces {
		inst := find_instance(h, s.key)
		if inst == nil {
			inst = new(Instance)
			inst.key = s.key
			append(&h.instances, inst)
		}
		if inst.url != s.url {
			delete(inst.url)
			inst.url = strings.clone(s.url)
		}
		inst.nav_serial = s.nav_serial
		inst.want_visible = s.visible && s.rect.w > 0 && s.rect.h > 0
		inst.want_bounds = {
			left   = i32(f32(s.rect.x) * sx),
			top    = i32(f32(s.rect.y) * sy),
			right  = i32(f32(s.rect.x + s.rect.w) * sx),
			bottom = i32(f32(s.rect.y + s.rect.h) * sy),
		}
		if inst.controller == nil && !inst.creating && inst.want_visible && h.status == .Ready {
			handler := new_handler(h, .Controller_Created, inst.key)
			inst.creating = h.env.vtbl.CreateCoreWebView2Controller(h.env, h.parent, handler) == S_OK
			unknown_release(handler)
		}
		apply_state(h, inst)
	}
}

// Runs `op` on the page `key`. Focus waits for a page that is still being created or hidden.
apply :: proc(h: ^Host, key: Key, op: Op) {
	inst := find_instance(h, key)
	if inst == nil {
		return
	}
	if op == .Focus {
		inst.focus_pending = true
		apply_state(h, inst)
		return
	}
	if inst.view == nil {
		return
	}
	switch op {
	case .Back:
		inst.view.vtbl.GoBack(inst.view)
	case .Forward:
		inst.view.vtbl.GoForward(inst.view)
	case .Reload:
		inst.view.vtbl.Reload(inst.view)
	case .Focus:
	}
}

// Gives keyboard focus back to the editor window.
focus_parent :: proc(h: ^Host) {
	if h.parent != nil {
		win.SetFocus(h.parent)
	}
}

// Moves the pending page events into `out` (strings are owned by `out`).
drain :: proc(h: ^Host, out: ^[dynamic]Event) {
	append(out, ..h.events[:])
	clear(&h.events)
}

@(private)
push_event :: proc(h: ^Host, kind: Event_Kind, key: Key, text: string) {
	append(&h.events, Event{kind = kind, key = key, text = text if len(text) > 0 else ""})
}

// --- Environment options (browser extensions enabled) -------------------------------------------

@(private)
IID_ENV_OPTIONS := win.GUID{0x2fde08a8, 0x1e9a, 0x4766, {0x8c, 0x05, 0x95, 0xa9, 0xce, 0xb9, 0xd1, 0xc5}}
@(private)
IID_ENV_OPTIONS6 := win.GUID{0x57d29cc3, 0xc84f, 0x42a0, {0xb0, 0xe2, 0xef, 0xfb, 0xd5, 0xe1, 0x79, 0xde}}

@(private)
Env_Options_Vtbl :: struct {
	using unknown:                                IUnknown_Vtbl,
	get_AdditionalBrowserArguments:               proc "system" (this: ^Env_Options, value: ^win.LPWSTR) -> HRESULT,
	put_AdditionalBrowserArguments:               proc "system" (this: ^Env_Options, value: win.LPCWSTR) -> HRESULT,
	get_Language:                                 proc "system" (this: ^Env_Options, value: ^win.LPWSTR) -> HRESULT,
	put_Language:                                 proc "system" (this: ^Env_Options, value: win.LPCWSTR) -> HRESULT,
	get_TargetCompatibleBrowserVersion:           proc "system" (this: ^Env_Options, value: ^win.LPWSTR) -> HRESULT,
	put_TargetCompatibleBrowserVersion:           proc "system" (this: ^Env_Options, value: win.LPCWSTR) -> HRESULT,
	get_AllowSingleSignOnUsingOSPrimaryAccount:   proc "system" (this: ^Env_Options, allow: ^win.BOOL) -> HRESULT,
	put_AllowSingleSignOnUsingOSPrimaryAccount:   proc "system" (this: ^Env_Options, allow: win.BOOL) -> HRESULT,
}

@(private)
Env_Options6_Vtbl :: struct {
	using unknown:                   IUnknown_Vtbl,
	get_AreBrowserExtensionsEnabled: proc "system" (this: ^Env_Options6_Sub, value: ^win.BOOL) -> HRESULT,
	put_AreBrowserExtensionsEnabled: proc "system" (this: ^Env_Options6_Sub, value: win.BOOL) -> HRESULT,
}

@(private)
Env_Options6_Sub :: struct {
	vtbl:   ^Env_Options6_Vtbl,
	parent: ^Env_Options,
}

@(private)
Env_Options :: struct {
	vtbl:               ^Env_Options_Vtbl,
	opt6:               Env_Options6_Sub,
	refs:               u32,
	ctx:                runtime.Context,
	extensions_enabled: win.BOOL,
	additional_args:    string,
}

@(private)
env_options_vtbl := Env_Options_Vtbl {
	unknown                                    = {env_opt_qi, env_opt_add_ref, env_opt_release},
	get_AdditionalBrowserArguments             = env_opt_get_args,
	put_AdditionalBrowserArguments             = env_opt_put_args,
	get_Language                               = env_opt_get_empty,
	put_Language                               = env_opt_put_noop,
	get_TargetCompatibleBrowserVersion         = env_opt_get_version,
	put_TargetCompatibleBrowserVersion         = env_opt_put_noop,
	get_AllowSingleSignOnUsingOSPrimaryAccount = env_opt_get_sso,
	put_AllowSingleSignOnUsingOSPrimaryAccount = env_opt_put_sso,
}

@(private)
env_options6_vtbl := Env_Options6_Vtbl {
	unknown                         = {env_opt6_qi, env_opt6_add_ref, env_opt6_release},
	get_AreBrowserExtensionsEnabled = env_opt6_get_ext,
	put_AreBrowserExtensionsEnabled = env_opt6_put_ext,
}

@(private)
new_environment_options :: proc(user_data_dir: string) -> ^Env_Options {
	opt := new(Env_Options)
	opt.vtbl = &env_options_vtbl
	opt.opt6 = {vtbl = &env_options6_vtbl, parent = opt}
	opt.refs = 1
	opt.ctx = context
	opt.extensions_enabled = win.TRUE
	opt.additional_args = ""
	return opt
}

@(private)
IID_WEBVIEW2_13 := win.GUID{0xf75f09a8, 0x667e, 0x4983, {0x88, 0xd6, 0xc8, 0x77, 0x3f, 0x31, 0x5e, 0x84}}
@(private)
IID_PROFILE7 := win.GUID{0x7b4c7906, 0xa1aa, 0x4cb4, {0xb7, 0x23, 0xdb, 0x09, 0xf8, 0x13, 0xd5, 0x41}}

@(private)
WebView2_13 :: struct {
	vtbl: ^struct {
		_base:       [105]rawptr,
		get_Profile: proc "system" (this: rawptr, out: ^rawptr) -> HRESULT,
	},
}

@(private)
Profile7 :: struct {
	vtbl: ^struct {
		_base:               [22]rawptr,
		AddBrowserExtension: proc "system" (this: rawptr, folder: win.LPCWSTR, handler: rawptr) -> HRESULT,
	},
}

// Installs unpacked extensions from `<user_data_dir>/extensions/*` into the WebView2 profile via
// `ICoreWebView2_13::get_Profile` + `ICoreWebView2Profile7::AddBrowserExtension`.
@(private)
load_profile_extensions :: proc(h: ^Host, view: ^WebView) {
	if h.extensions_loaded || view == nil || len(h.user_data_dir) == 0 {
		return
	}
	h.extensions_loaded = true
	dirs := find_extension_dirs(h.user_data_dir, context.temp_allocator)
	if len(dirs) == 0 {
		return
	}
	wv13_raw: rawptr
	if view.vtbl.QueryInterface(view, &IID_WEBVIEW2_13, &wv13_raw) != S_OK || wv13_raw == nil {
		return
	}
	defer unknown_release(wv13_raw)
	wv13 := (^WebView2_13)(wv13_raw)
	profile_raw: rawptr
	if wv13.vtbl.get_Profile(wv13_raw, &profile_raw) != S_OK || profile_raw == nil {
		return
	}
	defer unknown_release(profile_raw)
	profile7_raw: rawptr
	if (^^IUnknown_Vtbl)(profile_raw)^.QueryInterface(profile_raw, &IID_PROFILE7, &profile7_raw) != S_OK || profile7_raw == nil {
		return
	}
	h.extension_profile7 = profile7_raw
	for dir in dirs {
		append(&h.pending_extensions, strings.clone(dir))
	}
	add_next_extension(h)
}

@(private)
add_next_extension :: proc(h: ^Host) {
	if h.dead || h.extension_profile7 == nil || len(h.pending_extensions) == 0 {
		if h.extension_profile7 != nil {
			unknown_release(h.extension_profile7)
			h.extension_profile7 = nil
		}
		return
	}
	dir := h.pending_extensions[0]
	ordered_remove(&h.pending_extensions, 0)
	defer delete(dir)
	wdir := win.utf8_to_wstring(dir, context.temp_allocator)
	handler := new_handler(h, .Extension_Added, {})
	profile7 := (^Profile7)(h.extension_profile7)
	hr := profile7.vtbl.AddBrowserExtension(h.extension_profile7, wdir, handler)
	unknown_release(handler)
	if hr != S_OK {
		add_next_extension(h)
	}
}

// Scans `<user_data_dir>/extensions/*` for unpacked extensions (dirs containing `manifest.json`,
// or Chrome/Edge profile layout `<ext-id>/<version>/manifest.json`).
@(private)
find_extension_dirs :: proc(user_data_dir: string, allocator := context.temp_allocator) -> []string {
	ext_root, _ := filepath.join({user_data_dir, "extensions"}, allocator)
	_ = os.make_directory_all(ext_root)
	entries, err := os.read_directory_by_path(ext_root, -1, allocator)
	if err != nil || len(entries) == 0 {
		return nil
	}
	dirs := make([dynamic]string, allocator)
	for entry in entries {
		if entry.type != .Directory {
			continue
		}
		manifest, _ := filepath.join({entry.fullpath, "manifest.json"}, allocator)
		if os.exists(manifest) {
			append(&dirs, entry.fullpath)
			continue
		}
		// Chrome/Edge profile layout: `<ext-id>/<version>/manifest.json`.
		sub_entries, sub_err := os.read_directory_by_path(entry.fullpath, -1, allocator)
		if sub_err != nil {
			continue
		}
		for sub in sub_entries {
			if sub.type != .Directory {
				continue
			}
			sub_manifest, _ := filepath.join({sub.fullpath, "manifest.json"}, allocator)
			if os.exists(sub_manifest) {
				append(&dirs, sub.fullpath)
				break
			}
		}
	}
	return dirs[:]
}

@(private)
co_task_mem_copy_utf8 :: proc(s: string) -> win.LPWSTR {
	w := win.utf8_to_utf16(s, context.temp_allocator)
	bytes := (len(w) + 1) * size_of(u16)
	mem := win.CoTaskMemAlloc(win.SIZE_T(bytes))
	if mem == nil {
		return nil
	}
	dst := ([^]u16)(mem)
	for ch, i in w {
		dst[i] = ch
	}
	dst[len(w)] = 0
	return win.LPWSTR(dst)
}

@(private)
env_opt_qi :: proc "system" (this: rawptr, riid: ^win.GUID, out: ^rawptr) -> HRESULT {
	opt := (^Env_Options)(this)
	if riid == nil || out == nil {
		return E_NOINTERFACE
	}
	if riid^ == IID_IUNKNOWN || riid^ == IID_ENV_OPTIONS {
		out^ = opt
		opt.refs += 1
		return S_OK
	}
	if riid^ == IID_ENV_OPTIONS6 {
		out^ = &opt.opt6
		opt.refs += 1
		return S_OK
	}
	out^ = nil
	return E_NOINTERFACE
}

@(private)
env_opt_add_ref :: proc "system" (this: rawptr) -> u32 {
	opt := (^Env_Options)(this)
	opt.refs += 1
	return opt.refs
}

@(private)
env_opt_release :: proc "system" (this: rawptr) -> u32 {
	opt := (^Env_Options)(this)
	opt.refs -= 1
	if opt.refs > 0 {
		return opt.refs
	}
	context = opt.ctx
	delete(opt.additional_args)
	free(opt)
	return 0
}

@(private)
env_opt_get_args :: proc "system" (this: ^Env_Options, value: ^win.LPWSTR) -> HRESULT {
	if value == nil {
		return E_NOINTERFACE
	}
	context = this.ctx
	value^ = co_task_mem_copy_utf8(this.additional_args)
	return S_OK
}

@(private)
env_opt_put_args :: proc "system" (this: ^Env_Options, value: win.LPCWSTR) -> HRESULT {
	return S_OK
}

@(private)
env_opt_get_version :: proc "system" (this: ^Env_Options, value: ^win.LPWSTR) -> HRESULT {
	if value != nil {
		context = this.ctx
		value^ = co_task_mem_copy_utf8("120.0.2210.55")
	}
	return S_OK
}

@(private)
env_opt_get_empty :: proc "system" (this: ^Env_Options, value: ^win.LPWSTR) -> HRESULT {
	if value != nil {
		value^ = nil
	}
	return S_OK
}

@(private)
env_opt_put_noop :: proc "system" (this: ^Env_Options, value: win.LPCWSTR) -> HRESULT {
	return S_OK
}

@(private)
env_opt_get_sso :: proc "system" (this: ^Env_Options, allow: ^win.BOOL) -> HRESULT {
	if allow != nil {
		allow^ = win.FALSE
	}
	return S_OK
}

@(private)
env_opt_put_sso :: proc "system" (this: ^Env_Options, allow: win.BOOL) -> HRESULT {
	return S_OK
}

@(private)
env_opt6_qi :: proc "system" (this: rawptr, riid: ^win.GUID, out: ^rawptr) -> HRESULT {
	sub := (^Env_Options6_Sub)(this)
	return env_opt_qi(sub.parent, riid, out)
}

@(private)
env_opt6_add_ref :: proc "system" (this: rawptr) -> u32 {
	sub := (^Env_Options6_Sub)(this)
	return env_opt_add_ref(sub.parent)
}

@(private)
env_opt6_release :: proc "system" (this: rawptr) -> u32 {
	sub := (^Env_Options6_Sub)(this)
	return env_opt_release(sub.parent)
}

@(private)
env_opt6_get_ext :: proc "system" (this: ^Env_Options6_Sub, value: ^win.BOOL) -> HRESULT {
	if value != nil {
		value^ = this.parent.extensions_enabled
	}
	return S_OK
}

@(private)
env_opt6_put_ext :: proc "system" (this: ^Env_Options6_Sub, value: win.BOOL) -> HRESULT {
	this.parent.extensions_enabled = value
	return S_OK
}
