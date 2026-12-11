package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:model"
import "libs:play"
import "libs:shell"
import "libs:webview"

// The one Page's Surface (these Plays show one Browser Buffer at a time).
@(private = "file")
only_surface :: proc(t: ^testing.T, p: ^play.Play, loc := #caller_location) -> (webview.Rect, bool, bool) {
	surfaces := app.browser_surfaces(p.app, context.temp_allocator)
	testing.expectf(t, len(surfaces) == 1, "one browser surface expected, got %d", len(surfaces), loc = loc)
	if len(surfaces) != 1 {
		return {}, false, false
	}
	return surfaces[0].rect, surfaces[0].visible, true
}

// A Browser Buffer's page follows the Pane layout, hides under the picker and Popups and when
// its Buffer leaves the Pane, and is dropped with the Buffer. Without WebView2 (Plays run with
// VOLT_WEBVIEW=0) the Buffer keeps its text fallback and page operations are refused.
@(test)
play_browser_page_lifecycle_and_layout :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	// The bookmark picker is also the URL prompt: a typed host opens as https.
	testing.expect(t, play.run_command(&p, "browser.open"), "browser.open should run")
	play.type_text(&p, "example.com")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	play.assert_focus_buffer_named(t, &p, "*browser: https://example.com*")
	play.assert_focus_kind(t, &p, .Browser)
	play.assert_buffer_contains(t, &p, "URL: https://example.com")
	play.assert_buffer_contains(t, &p, editor.BROWSER_NOTE)
	testing.expect(t, !editor.browser_live(&p.app.editor), "no WebView host in Plays")

	width, height := shell.window_output_size(&p.app.shell)
	s, visible, found := only_surface(t, &p)
	if !found {
		return
	}
	testing.expect(t, visible, "page visible in the focused Pane")
	testing.expectf(t, s.x == 0 && s.w == i32(width), "page spans the Pane width: %v (window %v)", s, width)
	testing.expectf(t, s.y > 0 && s.y + s.h < i32(height), "page sits below the header and above the statusline: %v", s)
	full_w := s.w

	// Split: focused Pane takes the golden (~61.8%) share, so the page narrows but stays > half.
	testing.expect(t, play.run_command(&p, "pane.split-vertical"), "split")
	s, visible, _ = only_surface(t, &p)
	testing.expectf(t, visible && s.w < full_w, "page shrinks with the split: %v", s)
	testing.expectf(t, s.w > full_w * 55 / 100, "focused golden share: %v of %v", s.w, full_w)

	// The picker covers Panes; a docked popup only shrinks the Pane band (Rust layout).
	testing.expect(t, play.run_command(&p, "browser.open"), "picker opens")
	_, visible, _ = only_surface(t, &p)
	testing.expect(t, !visible, "page hidden under the picker")
	play.chord(&p, "escape")
	play.frames(&p, 1)
	s, visible, _ = only_surface(t, &p)
	testing.expect(t, visible, "page visible again after the picker")
	pane_h := s.h
	testing.expect(t, play.run_command(&p, "help"), "help popup")
	s, visible, _ = only_surface(t, &p)
	testing.expect(t, visible, "page stays visible above the docked help Popup")
	testing.expectf(t, s.h < pane_h, "page height shrinks for the popup band: was %v now %v", pane_h, s.h)
	// Docked popup is sticky: Escape stays in Normal; popup.toggle hides it.
	testing.expect(t, play.run_command(&p, "popup.toggle"), "popup.toggle closes help")
	play.frames(&p, 1)
	play.assert_popup_closed(t, &p)
	play.assert_focus_kind(t, &p, .Browser)

	// Entering Insert hands the keyboard to the page instead of editing the header.
	before := play.buffer_text(&p)
	play.keys(&p, "o")
	play.type_text(&p, "typed")
	play.frames(&p, 1)
	testing.expect(t, editor.mode(&p.app.editor) == .Normal, "Insert is refused in a Browser Buffer")
	testing.expect(t, play.buffer_text(&p) == before, "header text stays as it was")

	// Page operations need a WebView.
	play.run_command(&p, "browser.back")
	play.assert_message_count(t, &p, "browser.back: no embedded WebView", 1)

	// browser.navigate / space o n: same Buffer, typed URL (bookmark picker as prompt).
	testing.expect(t, play.run_command(&p, "browser.navigate"), "browser.navigate")
	play.type_text(&p, "localhost:8080/x")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	play.assert_focus_buffer_named(t, &p, "*browser: http://localhost:8080/x*")
	testing.expect(t, play.buffer_count_with_prefix(&p, "*browser: ") == 1, "navigate reuses the Buffer")
	pages := editor.browser_pages(&p.app.editor)
	testing.expect(t, len(pages) == 1 && pages[0].nav_serial == 2, "navigation bumps the serial once")

	// Closing the Buffer drops its page.
	testing.expect(t, play.run_command(&p, "buffer.close"), "buffer.close")
	play.frames(&p, 1)
	testing.expect(t, len(editor.browser_pages(&p.app.editor)) == 0, "page dropped with its Buffer")
	testing.expect(t, len(app.browser_surfaces(p.app, context.temp_allocator)) == 0, "no surfaces left")
}

// Full-width page: a toast card from the last paint hides the intersecting surface.
@(test)
play_browser_hides_under_toast :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.run_command(&p, "browser.open"), "browser.open")
	play.type_text(&p, "example.com")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	_, visible, found := only_surface(t, &p)
	if !found {
		return
	}
	testing.expect(t, visible, "page visible before toast")

	editor.notify_simple(&p.app.editor, "browser-toast", .Info, "Cover", "hide page")
	play.frames(&p, 1)
	testing.expect(t, len(p.app.toast_hits) > 0, "toast rect recorded")
	play.frames(&p, 1)
	_, visible, _ = only_surface(t, &p)
	testing.expect(t, !visible, "page hidden under toast")

	_ = editor.notification_clear(&p.app.editor, "browser-toast")
	clear(&p.app.toast_hits)
	play.frames(&p, 1)
	_, visible, _ = only_surface(t, &p)
	testing.expect(t, visible, "page visible after toast cleared")
}

// Bookmarks persist in the state dir's `browser-bookmarks.json` in the Rust editor's format and
// lead the picker ahead of the built-in ones.
@(test)
play_browser_bookmarks_persist :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)
	state := os.get_env("VOLT_STATE_DIR", context.temp_allocator)
	path := strings.concatenate({state, "/", editor.BOOKMARKS_FILE_NAME}, context.temp_allocator)
	rust := `{"version": 1, "bookmarks": [{"name": "Example", "url": "https://example.com"}, {"name": " ", "url": "https://skipped"}]}`
	testing.expect(t, os.write_entire_file(path, transmute([]u8)rust) == nil, "Rust bookmark file written")

	testing.expect(t, play.run_command(&p, "browser.open"), "browser.open")
	play.assert_picker_row_count(t, &p, 4)
	testing.expect(t, play.picker_select_label(&p, "Example"), "saved bookmark listed")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	play.assert_focus_buffer_named(t, &p, "*browser: https://example.com*")

	// bookmark-add saves under the title (the URL while untitled); an existing URL is renamed.
	editor.browser_title_changed(&p.app.editor, model.active_workspace(&p.app.editor.model).id, model.focused_buffer(&p.app.editor.model).id, "Example Domain")
	testing.expect(t, play.run_command(&p, "browser.bookmark-add"), "bookmark-add")
	saved := editor.load_bookmarks(path)
	testing.expectf(t, len(saved) == 1 && saved[0].name == "Example Domain" && saved[0].url == "https://example.com", "renamed in place: %v", saved)

	testing.expect(t, play.run_command(&p, "browser.open"), "browser.open")
	play.type_text(&p, "docs.rs")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	testing.expect(t, play.run_command(&p, "browser.bookmark-add"), "bookmark-add")
	saved = editor.load_bookmarks(path)
	testing.expectf(t, len(saved) == 2 && saved[1].url == "https://docs.rs" && saved[1].name == "https://docs.rs", "appended: %v", saved)
	data, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expectf(t, strings.contains(string(data), `"version": 1`), "Rust format kept: %s", data)
}

// The real WebView2 host (set VOLT_PLAY_WEBVIEW=1; needs the WebView2 runtime and a desktop): a
// page loads, reports its title and location, and is torn down with its Buffer.
@(test)
play_browser_webview2_live :: proc(t: ^testing.T) {
	if value, found := os.lookup_env("VOLT_PLAY_WEBVIEW", context.temp_allocator); !found || value != "1" {
		return
	}
	page, wrote := play.write_fixture("webview_page.html", "<!doctype html><title>Volt Play Page</title><a href=\"#next\">next</a>\n")
	testing.expect(t, wrote, "fixture should be written")
	defer delete(page)
	defer play.remove_fixture(page)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, page), "fixture opens")
	testing.expect(t, play.run_command(&p, "browser.open-buffer"), "browser.open-buffer")
	titled := false
	for start := time.now(); !titled && time.since(start) < 30 * time.Second; {
		app.frame(p.app)
		pages := editor.browser_pages(&p.app.editor)
		titled = len(pages) == 1 && pages[0].title == "Volt Play Page" && !pages[0].loading
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, editor.browser_live(&p.app.editor), "WebView2 host is live")
	testing.expect(t, titled, "page loads and reports its title")
	play.assert_buffer_contains(t, &p, "Title: Volt Play Page")

	testing.expect(t, play.run_command(&p, "browser.reload"), "reload runs")
	testing.expect(t, play.run_command(&p, "browser.focus"), "focus runs")
	testing.expect(t, play.run_command(&p, "buffer.close"), "buffer.close")
	play.frames(&p, 2)
	testing.expect(t, len(editor.browser_pages(&p.app.editor)) == 0, "page dropped with its Buffer")
}

@(test)
play_browser_dock_and_url_input :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	// Open two Browser Buffers.
	testing.expect(t, play.run_command(&p, "browser.open"), "browser.open 1")
	play.type_text(&p, "example.com")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	play.assert_focus_buffer_named(t, &p, "*browser: https://example.com*")

	// Inline URL input section: `i` focuses URL bar, Ctrl+u clears, type new URL, Enter navigates.
	play.keys(&p, "i")
	play.frames(&p, 1)
	testing.expect(t, editor.browser_input_focused(&p.app.editor), "i focuses inline URL input")
	testing.expect(t, editor.mode(&p.app.editor) == .Insert, "URL input enters Insert mode")
	play.chord(&p, "ctrl+u")
	play.type_text(&p, "odin-lang.org")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	testing.expect(t, !editor.browser_input_focused(&p.app.editor), "Enter exits URL input")
	testing.expect(t, editor.mode(&p.app.editor) == .Normal, "Enter returns to Normal mode")
	play.assert_focus_buffer_named(t, &p, "*browser: https://odin-lang.org*")

	// Esc cancels inline URL input without changing the URL.
	testing.expect(t, play.run_command(&p, "browser.focus-input"), "browser.focus-input")
	play.chord(&p, "ctrl+u")
	play.type_text(&p, "ignored.example")
	play.chord(&p, "escape")
	play.frames(&p, 1)
	testing.expect(t, !editor.browser_input_focused(&p.app.editor), "Esc exits URL input")
	play.assert_focus_buffer_named(t, &p, "*browser: https://odin-lang.org*")

	// Open a second Browser Buffer so the dock has 2 buffers + built-in bookmarks.
	testing.expect(t, play.run_command(&p, "browser.open"), "browser.open 2")
	play.type_text(&p, "example.org")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	play.assert_focus_buffer_named(t, &p, "*browser: https://example.org*")

	// Toggle Browser Dock open and verify asset icons (`browser/buffer.svg`, `browser/tab.svg`, `browser/bookmark.svg`).
	testing.expect(t, play.run_command(&p, "browser.dock"), "browser.dock opens dock")
	play.frames(&p, 1)
	testing.expect(t, editor.browser_dock_open(&p.app.editor), "dock is open")
	testing.expect(t, editor.browser_dock_focused(&p.app.editor), "dock is focused")
	entries := editor.browser_dock_entries(&p.app.editor, context.temp_allocator)
	testing.expect(t, len(entries) >= 3, "dock lists 2 buffers + bookmarks")
	if len(entries) >= 3 {
		testing.expect(t, entries[0].icon == "browser/buffer.svg", "unfocused browser buffer uses buffer.svg")
		testing.expect(t, entries[1].icon == "browser/tab.svg", "focused browser buffer uses tab.svg")
		testing.expect(t, entries[2].icon == "browser/bookmark.svg", "bookmark uses bookmark.svg")
	}

	// `j` moves selection, `enter` switches to first buffer and leaves dock focus.
	play.keys(&p, "j")
	testing.expect(t, editor.browser_dock_active(&p.app.editor) == 1, "j moves to entry 1")
	play.keys(&p, "k")
	testing.expect(t, editor.browser_dock_active(&p.app.editor) == 0, "k moves back to entry 0")
	play.chord(&p, "enter")
	play.frames(&p, 1)
	testing.expect(t, !editor.browser_dock_focused(&p.app.editor), "Enter leaves dock focus")
	play.assert_focus_buffer_named(t, &p, "*browser: https://odin-lang.org*")

	// Re-focus dock and close selected Browser Buffer with Ctrl+d.
	testing.expect(t, play.run_command(&p, "browser.dock.focus"), "browser.dock.focus")
	play.chord(&p, "ctrl+d")
	play.frames(&p, 1)
	testing.expect(t, len(editor.browser_pages(&p.app.editor)) == 1, "Ctrl+d closes selected browser buffer")

	// Esc leaves dock focus; browser.dock toggles it closed.
	play.chord(&p, "escape")
	testing.expect(t, !editor.browser_dock_focused(&p.app.editor), "Esc leaves dock focus")
	testing.expect(t, play.run_command(&p, "browser.dock"), "browser.dock closes dock")
	testing.expect(t, !editor.browser_dock_open(&p.app.editor), "dock is closed")
}
