package editor

import "core:encoding/json"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:input"
import "libs:model"

// Browser Buffers. Each one is a Page the App's WebView host renders over the Pane (ADR 0014).
// The editor owns what a Page should show (its URL, title, the operations asked of it) and the
// App reconciles the host with it every frame, so a Page lives exactly as long as its Buffer.
// Without a WebView host the Buffer text (URL, title and BROWSER_NOTE) is all there is.

BROWSER_NOTE :: "No embedded WebView is available (WebView2 runtime missing or disabled); this Buffer only records the target."

// Header rows of a Browser Buffer (URL and title); the page covers the rows below them.
BROWSER_HEADER_ROWS :: 2

BOOKMARKS_FILE_NAME :: "browser-bookmarks.json"
BOOKMARKS_FILE_VERSION :: 1

Bookmark :: struct {
	name: string,
	url:  string,
}

// Offered after the saved bookmarks.
BUILTIN_BOOKMARKS := [?]Bookmark {
	{"Volt docs", HELP_DOCS_URL},
	{"Volt docs search", HELP_SEARCH_URL},
	{"Volt repository", "https://github.com/samwdp/volt"},
}

Browser_Op :: enum {
	Back,
	Forward,
	Reload,
	// Give the page keyboard focus.
	Focus_Page,
}

Browser_Page :: struct {
	workspace:  model.Workspace_Id,
	buffer:     model.Buffer_Id,
	// Current location (owned): what the editor asked for, then whatever the page reports.
	url:        string,
	title:      string,
	loading:    bool,
	// Bumped when the editor picks a URL; the host navigates when it differs from the last
	// serial it applied. Location reports from the page do not bump it.
	nav_serial: int,
}

Browser_Request :: struct {
	workspace: model.Workspace_Id,
	buffer:    model.Buffer_Id,
	op:        Browser_Op,
}

Browser_Dock :: struct {
	open:    bool,
	focused: bool,
	active:  int,
}

Browser_Dock_Entry_Kind :: enum {
	Buffer,
	Bookmark,
}

Browser_Dock_Entry :: struct {
	kind:   Browser_Dock_Entry_Kind,
	label:  string,
	url:    string,
	// Asset path relative to assets/ (`browser/buffer.svg`, `browser/tab.svg`, `browser/bookmark.svg`).
	icon:   string,
	buffer: model.Buffer_Id,
}

Browser_State :: struct {
	pages:          [dynamic]Browser_Page,
	// Operations for the host, drained by the App each frame.
	requests:       [dynamic]Browser_Request,
	// A WebView host renders the Pages; false keeps the text-only fallback.
	live:           bool,
	// Keyboard focus is inside a page (the editor sees no keys until Esc).
	page_focused:   bool,
	// Inline URL input section in the focused Browser Buffer (`I` / `browser.focus-input`).
	input_focused:  bool,
	input_buf:      [dynamic]u8,
	dock:           Browser_Dock,
	bookmarks_path: string,
}

@(private)
browser_destroy :: proc(e: ^Editor) {
	for &page in e.browser.pages {
		browser_page_free(e, &page)
	}
	delete(e.browser.pages)
	delete(e.browser.requests)
	delete(e.browser.input_buf)
	delete(e.browser.bookmarks_path, e.model.allocator)
	e.browser = {}
}

@(private)
browser_page_free :: proc(e: ^Editor, page: ^Browser_Page) {
	delete(page.url, e.model.allocator)
	delete(page.title, e.model.allocator)
}

// Where bookmarks persist (the Rust editor's `browser-bookmarks.json` in the state dir).
set_bookmarks_path :: proc(e: ^Editor, path: string) {
	delete(e.browser.bookmarks_path, e.model.allocator)
	e.browser.bookmarks_path = strings.clone(path, e.model.allocator)
}

// Name of the browser Buffer for `url`.
browser_buffer_name :: proc(url: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({"*browser: ", url, "*"}, allocator)
}

// Adds `https://` to a bare host; keeps URLs that already have a scheme.
normalize_browser_url :: proc(raw: string, allocator := context.temp_allocator) -> string {
	url := strings.trim_space(raw)
	if len(url) == 0 || strings.contains(url, "://") || strings.has_prefix(url, "about:") || strings.has_prefix(url, "data:") {
		return strings.clone(url, allocator)
	}
	if strings.has_prefix(url, "localhost") || strings.has_prefix(url, "127.0.0.1") {
		return strings.concatenate({"http://", url}, allocator)
	}
	return strings.concatenate({"https://", url}, allocator)
}

// True for picker input that reads as a URL rather than a bookmark filter.
@(private)
looks_like_url :: proc(text: string) -> bool {
	t := strings.trim_space(text)
	if len(t) == 0 || strings.contains_any(t, " \t") {
		return false
	}
	return strings.contains(t, "://") || strings.contains_rune(t, '.') || strings.has_prefix(t, "localhost")
}

// The Pages, in creation order (read by the App to reconcile the WebView host).
browser_pages :: proc(e: ^Editor) -> []Browser_Page {
	return e.browser.pages[:]
}

// Moves the pending host operations into `out` (caller's allocator) and clears them.
browser_take_requests :: proc(e: ^Editor, out: ^[dynamic]Browser_Request) {
	append(out, ..e.browser.requests[:])
	clear(&e.browser.requests)
}

// The App reports whether a WebView host renders the Pages; the Buffer text follows.
browser_set_live :: proc(e: ^Editor, live: bool) {
	if e.browser.live == live {
		return
	}
	e.browser.live = live
	if !live {
		e.browser.page_focused = false
	}
	for &page in e.browser.pages {
		browser_refresh(e, &page)
	}
}

// Logs why the WebView host could not start (the Buffers keep their text fallback).
browser_host_failed :: proc(e: ^Editor, reason: string) {
	log_message(e, strings.concatenate({"browser: no embedded WebView (", reason, ")"}, context.temp_allocator))
}

browser_live :: proc(e: ^Editor) -> bool {
	return e.browser.live
}

browser_page_focused :: proc(e: ^Editor) -> bool {
	return e.browser.page_focused
}

@(private)
find_page :: proc(e: ^Editor, workspace: model.Workspace_Id, id: model.Buffer_Id) -> ^Browser_Page {
	for &page in e.browser.pages {
		if page.workspace == workspace && page.buffer == id {
			return &page
		}
	}
	return nil
}

@(private)
workspace_by_id :: proc(e: ^Editor, id: model.Workspace_Id) -> ^model.Workspace {
	for &w in e.model.window.workspaces {
		if w.id == id {
			return &w
		}
	}
	return nil
}

// The Page shown by the focused Buffer, if it is a Browser Buffer.
@(private)
focused_page :: proc(e: ^Editor) -> ^Browser_Page {
	workspace := model.active_workspace(&e.model)
	focused := model.focused_buffer(&e.model)
	if workspace == nil || focused == nil || focused.kind != .Browser {
		return nil
	}
	return find_page(e, workspace.id, focused.id)
}

// Drops Pages whose Buffer (or Workspace) is gone, however it was closed. The host destroys the
// matching WebViews on its next sync.
browser_prune :: proc(e: ^Editor) {
	for i := len(e.browser.pages) - 1; i >= 0; i -= 1 {
		page := &e.browser.pages[i]
		w := workspace_by_id(e, page.workspace)
		if w != nil && model.find_buffer(w, page.buffer) != nil {
			continue
		}
		browser_page_free(e, page)
		ordered_remove(&e.browser.pages, i)
	}
	if len(e.browser.pages) == 0 {
		e.browser.page_focused = false
	}
}

// Rewrites the Browser Buffer's name and header text from its Page.
@(private)
browser_refresh :: proc(e: ^Editor, page: ^Browser_Page) {
	w := workspace_by_id(e, page.workspace)
	if w == nil {
		return
	}
	b := model.find_buffer(w, page.buffer)
	if b == nil {
		return
	}
	name := browser_buffer_name(page.url)
	if b.name != name {
		delete(b.name, e.model.allocator)
		b.name = strings.clone(name, e.model.allocator)
	}
	editing_url := e.browser.input_focused && focused_page(e) == page
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, "URL: ")
	if editing_url {
		strings.write_string(&sb, string(e.browser.input_buf[:]))
	} else {
		strings.write_string(&sb, page.url)
		if page.loading {
			strings.write_string(&sb, "  (loading)")
		}
	}
	strings.write_string(&sb, "\nTitle: ")
	strings.write_string(&sb, page.title)
	strings.write_string(&sb, "\n")
	if !e.browser.live {
		strings.write_string(&sb, "\n")
		strings.write_string(&sb, BROWSER_NOTE)
		strings.write_string(&sb, "\n")
	}
	cursor := len("URL: ") + len(e.browser.input_buf) if editing_url else b.text.cursor
	buffer.load(&b.text, strings.to_string(sb))
	buffer.set_cursor(&b.text, min(cursor, max(buffer.length(&b.text) - 1, 0)))
}

// Surfaces the browser Buffer for `url` in the active Pane (an existing one for the same URL is
// reused).
@(private)
open_browser_buffer :: proc(e: ^Editor, raw_url: string) -> bool {
	workspace := model.active_workspace(&e.model)
	url := normalize_browser_url(raw_url)
	if workspace == nil || len(url) == 0 {
		return false
	}
	name := browser_buffer_name(url)
	id := model.NO_BUFFER
	for &b in workspace.buffers {
		if b.kind == .Browser && b.name == name {
			id = b.id
			break
		}
	}
	if id == model.NO_BUFFER {
		id = model.create_buffer(&e.model, workspace, name, .Browser)
		append(&e.browser.pages, Browser_Page{workspace = workspace.id, buffer = id, nav_serial = 1, url = strings.clone(url, e.model.allocator)})
		browser_refresh(e, &e.browser.pages[len(e.browser.pages) - 1])
	}
	reset_vim_pending(e)
	return model.focus_buffer(workspace, id)
}

// Points the Page at `raw_url` (an editor navigation: the host loads it).
@(private)
browser_navigate_page :: proc(e: ^Editor, page: ^Browser_Page, raw_url: string) -> bool {
	url := normalize_browser_url(raw_url)
	if len(url) == 0 {
		return false
	}
	delete(page.url, e.model.allocator)
	page.url = strings.clone(url, e.model.allocator)
	page.nav_serial += 1
	browser_refresh(e, page)
	return true
}

// Opens `url` in the picker's target Browser Buffer when it still exists, else in a new one.
@(private)
browser_open_url :: proc(e: ^Editor, url: string, target: model.Buffer_Id) -> bool {
	if workspace := model.active_workspace(&e.model); workspace != nil && target != model.NO_BUFFER {
		if page := find_page(e, workspace.id, target); page != nil {
			browser_navigate_page(e, page, url)
			return model.focus_buffer(workspace, target)
		}
	}
	return open_browser_buffer(e, url)
}

// Queues `op` for the focused Browser Buffer's page.
@(private)
browser_request :: proc(e: ^Editor, op: Browser_Op, command: string) {
	page := focused_page(e)
	if page == nil {
		log_message(e, strings.concatenate({command, " needs a browser Buffer"}, context.temp_allocator))
		return
	}
	if !e.browser.live {
		log_message(e, strings.concatenate({command, ": no embedded WebView"}, context.temp_allocator))
		return
	}
	append(&e.browser.requests, Browser_Request{page.workspace, page.buffer, op})
}

// Entering Insert in a Browser Buffer hands the keyboard to the page instead (`i`, `a`, `o`,
// Enter …); the header text is not editable unless the URL input section is focused (`I`).
@(private)
browser_after_input :: proc(e: ^Editor, id_before: model.Buffer_Id, edit_gen_before: u64) {
	page := focused_page(e)
	if page == nil {
		e.browser.input_focused = false
		return
	}
	if e.browser.input_focused {
		return
	}
	focused := model.focused_buffer(&e.model)
	if e.vim.mode == .Insert {
		e.vim.mode = .Normal
		if e.browser.live {
			append(&e.browser.requests, Browser_Request{page.workspace, page.buffer, .Focus_Page})
		}
	}
	if focused.id == id_before && focused.text.edit_gen != edit_gen_before {
		browser_refresh(e, page)
	}
}

// --- Host reports -------------------------------------------------------------------------------

// The page moved to `url` on its own (link, redirect, history).
browser_location_changed :: proc(e: ^Editor, workspace: model.Workspace_Id, id: model.Buffer_Id, url: string) {
	page := find_page(e, workspace, id)
	if page == nil || len(url) == 0 || page.url == url {
		return
	}
	delete(page.url, e.model.allocator)
	page.url = strings.clone(url, e.model.allocator)
	browser_refresh(e, page)
}

browser_title_changed :: proc(e: ^Editor, workspace: model.Workspace_Id, id: model.Buffer_Id, title: string) {
	page := find_page(e, workspace, id)
	if page == nil || page.title == title {
		return
	}
	delete(page.title, e.model.allocator)
	page.title = strings.clone(strings.trim_space(title), e.model.allocator)
	browser_refresh(e, page)
}

browser_loading_changed :: proc(e: ^Editor, workspace: model.Workspace_Id, id: model.Buffer_Id, loading: bool) {
	page := find_page(e, workspace, id)
	if page == nil || page.loading == loading {
		return
	}
	page.loading = loading
	browser_refresh(e, page)
}

// The page took keyboard focus (a click, or Focus_Page): its Pane becomes the focused one.
browser_focus_changed :: proc(e: ^Editor, workspace: model.Workspace_Id, id: model.Buffer_Id, focused: bool) {
	e.browser.page_focused = focused
	if !focused {
		return
	}
	w := model.active_workspace(&e.model)
	if w == nil || w.id != workspace {
		return
	}
	for pane, i in w.panes {
		if pane.buffer == id {
			w.active_pane = i
			break
		}
	}
}

// The page asked for a new window: it opens in a new Browser Buffer instead.
browser_new_window :: proc(e: ^Editor, url: string) {
	open_browser_buffer(e, url)
}

// --- Bookmarks ----------------------------------------------------------------------------------

// Saved bookmarks from `path` (Rust format: `{"version":1,"bookmarks":[{"name","url"}]}`).
// Missing, unreadable or other-version files read as empty.
load_bookmarks :: proc(path: string, allocator := context.temp_allocator) -> []Bookmark {
	out := make([dynamic]Bookmark, allocator)
	if len(path) == 0 {
		return out[:]
	}
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return out[:]
	}
	value, parse_err := json.parse(data, allocator = context.temp_allocator)
	if parse_err != .None {
		return out[:]
	}
	root, is_object := value.(json.Object)
	if !is_object {
		return out[:]
	}
	if version, ok := root["version"].(json.Float); !ok || version != BOOKMARKS_FILE_VERSION {
		if version_int, int_ok := root["version"].(json.Integer); !int_ok || version_int != BOOKMARKS_FILE_VERSION {
			return out[:]
		}
	}
	entries, is_array := root["bookmarks"].(json.Array)
	if !is_array {
		return out[:]
	}
	for entry in entries {
		object, entry_ok := entry.(json.Object)
		if !entry_ok {
			continue
		}
		name, _ := object["name"].(json.String)
		url, _ := object["url"].(json.String)
		name = strings.trim_space(name)
		url = strings.trim_space(url)
		if len(name) > 0 && len(url) > 0 {
			append(&out, Bookmark{strings.clone(name, allocator), strings.clone(url, allocator)})
		}
	}
	return out[:]
}

// Adds (or renames, when the URL is already saved) a bookmark in `path`; written atomically.
save_bookmark :: proc(path, raw_name, raw_url: string) -> bool {
	name := strings.trim_space(raw_name)
	url := strings.trim_space(raw_url)
	if len(path) == 0 || len(name) == 0 || len(url) == 0 {
		return false
	}
	bookmarks := make([dynamic]Bookmark, context.temp_allocator)
	append(&bookmarks, ..load_bookmarks(path))
	found := false
	for &b in bookmarks {
		if b.url == url {
			b.name = name
			found = true
		}
	}
	if !found {
		append(&bookmarks, Bookmark{name, url})
	}
	Entry :: struct {
		name: string `json:"name"`,
		url:  string `json:"url"`,
	}
	File :: struct {
		version:   int `json:"version"`,
		bookmarks: []Entry `json:"bookmarks"`,
	}
	entries := make([]Entry, len(bookmarks), context.temp_allocator)
	for b, i in bookmarks {
		entries[i] = {b.name, b.url}
	}
	encoded, marshal_err := json.marshal(File{BOOKMARKS_FILE_VERSION, entries}, {pretty = true}, context.temp_allocator)
	if marshal_err != nil {
		return false
	}
	_ = os.make_directory_all(filepath.dir(path))
	tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	if os.write_entire_file(tmp, encoded) != nil {
		_ = os.remove(tmp)
		return false
	}
	if os.rename(tmp, path) != nil {
		_ = os.remove(tmp)
		return false
	}
	return true
}

// browser.bookmark-add: saves the focused page under its title (its URL when untitled).
@(private)
browser_bookmark_add :: proc(e: ^Editor) {
	page := focused_page(e)
	if page == nil {
		log_message(e, "browser.bookmark-add needs a browser Buffer")
		return
	}
	name := page.title if len(page.title) > 0 else page.url
	if !save_bookmark(e.browser.bookmarks_path, name, page.url) {
		log_message(e, "browser.bookmark-add: could not save the bookmark")
		return
	}
	log_message(e, strings.concatenate({"bookmarked ", name}, context.temp_allocator))
}

@(private)
fill_bookmark_rows :: proc(e: ^Editor) {
	saved := load_bookmarks(e.browser.bookmarks_path)
	for b in saved {
		append(&e.picker.items, Picker_Row{label = picker_own(e, b.name), path = picker_own(e, b.url)})
	}
	builtin: for b in BUILTIN_BOOKMARKS {
		for s in saved {
			if s.url == b.url {
				continue builtin
			}
		}
		append(&e.picker.items, Picker_Row{label = b.name, path = b.url})
	}
}

// The bookmark picker doubles as the URL prompt: input that reads as a URL, or input no bookmark
// matches, is opened as typed; otherwise the selected bookmark opens.
@(private)
select_bookmark :: proc(e: ^Editor, query: string, row: Picker_Row, has_row: bool, target: model.Buffer_Id) -> bool {
	if looks_like_url(query) || ((!has_row || row.line < 0) && len(strings.trim_space(query)) > 0) {
		return browser_open_url(e, query, target)
	}
	if !has_row || row.line < 0 {
		return true
	}
	return browser_open_url(e, row.path, target)
}

// browser.open (new Buffer) / browser.navigate (the focused Browser Buffer).
// Public so the App can open the same URL prompt from a header click.
browser_prompt_url :: proc(e: ^Editor, navigate: bool) {
	open_bookmark_picker(e, navigate)
}

@(private)
open_bookmark_picker :: proc(e: ^Editor, navigate: bool) {
	target := model.NO_BUFFER
	if navigate {
		page := focused_page(e)
		if page == nil {
			log_message(e, "browser.navigate needs a browser Buffer")
			return
		}
		target = page.buffer
	}
	if open_picker(e, .Bookmarks) {
		e.picker.target = target
	}
}

// Hands the keyboard to the focused page (same as Insert in a Browser Buffer).
browser_focus_page :: proc(e: ^Editor) {
	browser_request(e, .Focus_Page, "browser.focus")
}

// browser.open-buffer: browses the focused File Buffer as a `file:///` URL.
@(private)
browser_open_buffer :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .File {
		log_message(e, "browser.open-buffer needs a File Buffer")
		return
	}
	path := model.normalize_path(focused.path, context.temp_allocator)
	open_browser_buffer(e, strings.concatenate({"file:///", path}, context.temp_allocator))
}

// browser.url: browses the first http(s) URL on the cursor's line.
@(private)
browser_url :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return
	}
	b := &focused.text
	line, ok := buffer.text_slice(
		b,
		buffer.line_start(b, b.cursor),
		buffer.line_end(b, b.cursor),
		context.temp_allocator,
	)
	start := -1
	if ok {
		for scheme in ([?]string{"https://", "http://"}) {
			if i := strings.index(line, scheme); i >= 0 && (start < 0 || i < start) {
				start = i
			}
		}
	}
	if start < 0 {
		log_message(e, "browser.url: no URL on the cursor line")
		return
	}
	end := start
	for end < len(line) && !strings.contains_rune(" \t\"'<>()[]", rune(line[end])) {
		end += 1
	}
	open_browser_buffer(e, line[start:end])
}

// --- Inline URL input section -------------------------------------------------------------------

browser_input_focused :: proc(e: ^Editor) -> bool {
	return e.browser.input_focused
}

// browser.focus-input: focuses the inline URL bar on row 0 of the focused Browser Buffer.
browser_focus_input :: proc(e: ^Editor) {
	page := focused_page(e)
	if page == nil {
		log_message(e, "browser.focus-input needs a browser Buffer")
		return
	}
	e.browser.input_focused = true
	e.vim.mode = .Insert
	clear(&e.browser.input_buf)
	append(&e.browser.input_buf, ..transmute([]u8)page.url)
	browser_refresh(e, page)
}

// What a Browser Buffer's header draws: the URL (or the text being typed while the input section
// has focus), the page title, and whether the input section is focused / the page is loading.
browser_header :: proc(e: ^Editor, b: ^model.Buffer) -> (text, title: string, editing, loading, ok: bool) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || b == nil || b.kind != .Browser {
		return
	}
	page := find_page(e, workspace.id, b.id)
	if page == nil {
		return
	}
	focused := model.focused_buffer(&e.model)
	editing = e.browser.input_focused && focused != nil && focused.id == b.id
	text = string(e.browser.input_buf[:]) if editing else page.url
	title = page.title
	loading = page.loading
	ok = true
	return
}

@(private)
browser_input :: proc(e: ^Editor, event: input.Event) -> bool {
	if e.picker.open || e.dock.focused || e.acp_dock.focused || e.browser.dock.focused {
		return false
	}
	if !e.browser.input_focused {
		if e.vim.mode != .Normal || e.vim.pending_kind != .None {
			return false
		}
		switch ev in event {
		case input.Chord:
			if (ev.key == 'i' && ev.mods == {}) || (ev.key == 'I' && (ev.mods == {} || ev.mods == {.Shift})) {
				browser_focus_input(e)
				return true
			}
		case input.Text:
			if ev.text == "i" || ev.text == "I" {
				browser_focus_input(e)
				return true
			}
		}
		return false
	}
	page := focused_page(e)
	if page == nil {
		e.browser.input_focused = false
		return false
	}
	switch ev in event {
	case input.Text:
		if len(ev.text) > 0 {
			append(&e.browser.input_buf, ..transmute([]u8)ev.text)
			browser_refresh(e, page)
		}
		return true
	case input.Chord:
		if ev.key == input.KEY_ESCAPE && ev.mods == {} {
			e.browser.input_focused = false
			e.vim.mode = .Normal
			browser_refresh(e, page)
			return true
		}
		if ev.key == input.KEY_ENTER && (ev.mods == {} || ev.mods == {.Ctrl}) {
			url := strings.clone(string(e.browser.input_buf[:]), context.temp_allocator)
			e.browser.input_focused = false
			e.vim.mode = .Normal
			if len(strings.trim_space(url)) > 0 {
				browser_navigate_page(e, page, url)
			} else {
				browser_refresh(e, page)
			}
			return true
		}
		if ev.key == input.KEY_BACKSPACE && ev.mods == {} {
			if len(e.browser.input_buf) > 0 {
				_, size := utf8.decode_last_rune(e.browser.input_buf[:])
				resize(&e.browser.input_buf, max(len(e.browser.input_buf) - max(size, 1), 0))
				browser_refresh(e, page)
			}
			return true
		}
		if (ev.key == 'u' || ev.key == 'w') && ev.mods == {.Ctrl} {
			clear(&e.browser.input_buf)
			browser_refresh(e, page)
			return true
		}
		return true
	}
	return false
}

// --- Browser Dock -------------------------------------------------------------------------------

browser_dock_open :: proc(e: ^Editor) -> bool {
	return e.browser.dock.open
}

browser_dock_focused :: proc(e: ^Editor) -> bool {
	return e.browser.dock.focused
}

browser_dock_active :: proc(e: ^Editor) -> int {
	entries := browser_dock_entries(e, context.temp_allocator)
	if len(entries) == 0 {
		e.browser.dock.active = 0
		return 0
	}
	e.browser.dock.active = clamp(e.browser.dock.active, 0, len(entries) - 1)
	return e.browser.dock.active
}

// Lists open Browser Buffers in the active Workspace (`browser/buffer.svg` / `browser/tab.svg`)
// followed by saved + built-in Bookmarks (`browser/bookmark.svg`).
browser_dock_entries :: proc(e: ^Editor, allocator := context.temp_allocator) -> []Browser_Dock_Entry {
	out := make([dynamic]Browser_Dock_Entry, allocator)
	workspace := model.active_workspace(&e.model)
	focused := model.focused_buffer(&e.model)
	focused_id := focused.id if focused != nil else model.NO_BUFFER
	if workspace != nil {
		for page in e.browser.pages {
			if page.workspace != workspace.id {
				continue
			}
			if model.find_buffer(workspace, page.buffer) == nil {
				continue
			}
			label := page.title if len(page.title) > 0 else page.url
			icon := "browser/tab.svg" if page.buffer == focused_id else "browser/buffer.svg"
			append(&out, Browser_Dock_Entry{
				kind   = .Buffer,
				label  = label,
				url    = page.url,
				icon   = icon,
				buffer = page.buffer,
			})
		}
	}
	saved := load_bookmarks(e.browser.bookmarks_path, allocator)
	for b in saved {
		append(&out, Browser_Dock_Entry{
			kind   = .Bookmark,
			label  = b.name,
			url    = b.url,
			icon   = "browser/bookmark.svg",
			buffer = model.NO_BUFFER,
		})
	}
	builtin: for b in BUILTIN_BOOKMARKS {
		for s in saved {
			if s.url == b.url {
				continue builtin
			}
		}
		append(&out, Browser_Dock_Entry{
			kind   = .Bookmark,
			label  = b.name,
			url    = b.url,
			icon   = "browser/bookmark.svg",
			buffer = model.NO_BUFFER,
		})
	}
	return out[:]
}

browser_dock_toggle :: proc(e: ^Editor) {
	e.browser.dock.open = !e.browser.dock.open
	if !e.browser.dock.open {
		e.browser.dock.focused = false
		return
	}
	entries := browser_dock_entries(e, context.temp_allocator)
	e.browser.dock.focused = len(entries) > 0
	if e.browser.dock.focused {
		e.browser.dock.active = clamp(e.browser.dock.active, 0, len(entries) - 1)
	}
}

browser_dock_focus :: proc(e: ^Editor) {
	entries := browser_dock_entries(e, context.temp_allocator)
	e.browser.dock.open = true
	if len(entries) == 0 {
		e.browser.dock.focused = false
		return
	}
	e.browser.dock.focused = true
	e.browser.dock.active = clamp(e.browser.dock.active, 0, len(entries) - 1)
}

browser_dock_leave :: proc(e: ^Editor) {
	e.browser.dock.focused = false
}

browser_dock_cycle :: proc(e: ^Editor, forward: bool) {
	entries := browser_dock_entries(e, context.temp_allocator)
	if len(entries) == 0 {
		e.browser.dock.active = 0
		return
	}
	n := len(entries)
	cur := clamp(e.browser.dock.active, 0, n - 1)
	e.browser.dock.active = (cur + 1) % n if forward else (cur - 1 + n) % n
}

browser_dock_activate :: proc(e: ^Editor, index: int) -> bool {
	entries := browser_dock_entries(e, context.temp_allocator)
	if index < 0 || index >= len(entries) {
		return false
	}
	e.browser.dock.active = index
	entry := entries[index]
	e.browser.dock.focused = false
	if entry.kind == .Buffer {
		if workspace := model.active_workspace(&e.model); workspace != nil {
			return model.focus_buffer(workspace, entry.buffer)
		}
		return false
	}
	return open_browser_buffer(e, entry.url)
}

browser_dock_open_active :: proc(e: ^Editor) {
	_ = browser_dock_activate(e, browser_dock_active(e))
}

browser_dock_close_active :: proc(e: ^Editor) {
	entries := browser_dock_entries(e, context.temp_allocator)
	if len(entries) == 0 {
		return
	}
	idx := clamp(e.browser.dock.active, 0, len(entries) - 1)
	entry := entries[idx]
	if entry.kind != .Buffer {
		return
	}
	_ = close_buffer_id(e, entry.buffer)
	browser_prune(e)
	remaining := browser_dock_entries(e, context.temp_allocator)
	if len(remaining) == 0 {
		e.browser.dock.active = 0
		e.browser.dock.focused = false
	} else {
		e.browser.dock.active = clamp(e.browser.dock.active, 0, len(remaining) - 1)
	}
}
