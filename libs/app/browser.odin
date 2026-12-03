package app

import "core:os"
import "core:path/filepath"
import "libs:editor"
import "libs:model"
import "libs:settings"
import "libs:shell"
import "libs:webview"

// Browser Buffers: each frame the WebView host is reconciled with the editor's Pages (ADR 0014).
// A page shows over the part of its Pane below the Buffer's header rows, in the active Workspace
// only, and is hidden while the picker covers Panes or a toast card intersects the page (last
// paint's `toast_hits`). A docked popup only shrinks the Pane band. The host starts with the first
// Browser Buffer; `VOLT_WEBVIEW=0` (or no WebView2 runtime) keeps the text-only fallback.

@(private)
browser_frame :: proc(a: ^App) {
	e := &a.editor
	editor.browser_prune(e)
	requests := make([dynamic]editor.Browser_Request, context.temp_allocator)
	editor.browser_take_requests(e, &requests)
	if a.browser == nil {
		if len(editor.browser_pages(e)) == 0 {
			return
		}
		if !browser_enabled() {
			editor.browser_set_live(e, false)
			return
		}
		data_dir, _ := filepath.join({settings.volt_state_dir(context.temp_allocator), "webview2"}, context.temp_allocator)
		a.browser = webview.create(shell.native_window(&a.shell), data_dir)
	}
	if webview.status(a.browser) == .Unavailable {
		if !a.browser_failure_logged {
			a.browser_failure_logged = true
			editor.browser_host_failed(e, webview.failure(a.browser))
		}
		editor.browser_set_live(e, false)
		return
	}
	editor.browser_set_live(e, true)
	browser_apply_events(a)
	width, height := shell.window_output_size(&a.shell)
	webview.sync(a.browser, browser_surfaces(a, context.temp_allocator), width, height)
	for r in requests {
		webview.apply(a.browser, browser_key(r.workspace, r.buffer), browser_op(r.op))
	}
}

// `VOLT_WEBVIEW=0` turns the embedded browser off.
browser_enabled :: proc() -> bool {
	value, found := os.lookup_env("VOLT_WEBVIEW", context.temp_allocator)
	return !found || value != "0"
}

@(private)
browser_key :: proc(workspace: model.Workspace_Id, id: model.Buffer_Id) -> webview.Key {
	return {int(workspace), int(id)}
}

@(private)
browser_op :: proc(op: editor.Browser_Op) -> webview.Op {
	switch op {
	case .Back:
		return .Back
	case .Forward:
		return .Forward
	case .Reload:
		return .Reload
	case .Focus_Page:
		return .Focus
	}
	return .Reload
}

// Applies what the pages reported since the last frame to the editor.
@(private)
browser_apply_events :: proc(a: ^App) {
	events := make([dynamic]webview.Event)
	defer delete(events)
	defer webview.destroy_events(&events)
	webview.drain(a.browser, &events)
	e := &a.editor
	for ev in events {
		w, b := model.Workspace_Id(ev.key.workspace), model.Buffer_Id(ev.key.buffer)
		switch ev.kind {
		case .Location:
			editor.browser_location_changed(e, w, b, ev.text)
		case .Title:
			editor.browser_title_changed(e, w, b, ev.text)
		case .Loading_Started:
			editor.browser_loading_changed(e, w, b, true)
		case .Loading_Finished:
			editor.browser_loading_changed(e, w, b, false)
		case .Focus_Gained:
			editor.browser_focus_changed(e, w, b, true)
		case .Focus_Lost, .Escape:
			editor.browser_focus_changed(e, w, b, false)
		case .New_Window:
			editor.browser_new_window(e, ev.text)
		}
	}
}

// Where the page of the Browser Buffer shown in Pane rectangle `r` goes: everything below the
// header rows.
browser_page_rect :: proc(a: ^App, r: Rect) -> webview.Rect {
	top := r.y + MARGIN + f32(editor.BROWSER_HEADER_ROWS) * line_step(a) + MARGIN / 2
	return {i32(r.x), i32(top), i32(r.w), max(i32(r.y + r.h - top), 0)}
}

// One Surface per Page: visible with its rect when a Pane of the active Workspace shows its
// Buffer and nothing covers the Panes, else hidden.
browser_surfaces :: proc(a: ^App, allocator := context.allocator) -> []webview.Surface {
	e := &a.editor
	pages := editor.browser_pages(e)
	out := make([]webview.Surface, len(pages), allocator)
	workspace := editor.active_workspace(e)
	// Picker covers Panes; a docked popup only shrinks the Pane band (Rust browser_sync_plan).
	covered := editor.picker_open(e)
	_, area := dock_and_panes(a)
	panes_area, _, _ := split_for_popup(a, area)
	for page, i in pages {
		s := &out[i]
		s.key = browser_key(page.workspace, page.buffer)
		s.url = page.url
		s.nav_serial = page.nav_serial
		if covered || workspace == nil || workspace.id != page.workspace {
			continue
		}
		count := len(workspace.panes)
		// The active Pane wins when several show the Buffer.
		pane := -1
		for p, index in workspace.panes {
			if p.buffer == page.buffer && (pane < 0 || index == workspace.active_pane) {
				pane = index
			}
		}
		if pane < 0 {
			continue
		}
		s.rect = browser_page_rect(
			a,
			pane_rect(
				panes_area,
				pane,
				max(count, 1),
				workspace.split,
				workspace.active_pane,
				editor.golden_ratio_panes_enabled(&a.editor),
			),
		)
		s.visible = s.rect.w > 0 && s.rect.h > 0
		if s.visible && toast_covers_browser(a, s.rect) {
			s.visible = false
		}
	}
	return out
}

@(private)
toast_covers_browser :: proc(a: ^App, page: webview.Rect) -> bool {
	pr := Rect{f32(page.x), f32(page.y), f32(page.w), f32(page.h)}
	for hit in a.toast_hits {
		if rects_intersect(pr, hit.rect) {
			return true
		}
	}
	return false
}

@(private)
rects_intersect :: proc(left, right: Rect) -> bool {
	return left.x < right.x + right.w &&
		left.x + left.w > right.x &&
		left.y < right.y + right.h &&
		left.y + left.h > right.y
}
