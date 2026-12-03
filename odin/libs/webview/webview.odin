// Package webview hosts web pages as child views of the editor window (ADR 0014). On Windows it
// drives the WebView2 runtime over COM directly; on Linux/macOS it loads vendor libvolt_webview
// (WebKitGTK / WKWebView). When the runtime or library is missing, hosts report Unavailable.
//
// The caller describes the wanted pages each frame (`sync`); the host creates, moves, shows,
// hides, navigates and destroys its views to match. Page activity comes back as `Event`s.
package webview

// Identifies a page: the editor's Workspace and Buffer ids.
Key :: struct {
	workspace: int,
	buffer:    int,
}

// Pixels of the renderer output (the host scales them to the window's client pixels).
Rect :: struct {
	x, y, w, h: i32,
}

// One wanted page. `nav_serial` changes when the caller picks a new `url`; the host navigates
// once per serial. A surface that is not `visible` keeps its page loaded but hidden.
Surface :: struct {
	key:        Key,
	url:        string,
	nav_serial: int,
	visible:    bool,
	rect:       Rect,
}

Op :: enum {
	Back,
	Forward,
	Reload,
	// Move keyboard focus into the page.
	Focus,
}

Event_Kind :: enum {
	// `text` is the page's new URL.
	Location,
	// `text` is the document title.
	Title,
	Loading_Started,
	Loading_Finished,
	Focus_Gained,
	Focus_Lost,
	// Esc pressed inside the page; the host already returned focus to the editor window.
	Escape,
	// The page asked for a new window; `text` is its URL (no window was opened).
	New_Window,
}

Event :: struct {
	kind: Event_Kind,
	key:  Key,
	// Owned by the event (context.allocator); free with `destroy_events`.
	text: string,
}

Status :: enum {
	// The runtime environment is being created.
	Starting,
	Ready,
	// No runtime, or it failed: `failure` says why. Terminal for this host.
	Unavailable,
}

destroy_events :: proc(events: ^[dynamic]Event) {
	for event in events {
		delete(event.text)
	}
	clear(events)
}
