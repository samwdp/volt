// Package play drives the real editor on a hidden shell for Play tests (ADR 0013).
// Input goes through the shell's SDL event queue; asserts read explicit observables.
package play

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:git"
import "libs:host"
import "libs:input"
import "libs:model"
import "libs:shell"

// The App lives on the heap so its address never changes, however the Play value is copied
// (Plays pass `p` around by value; the editor may hand out pointers into the App).
Play :: struct {
	app: ^app.App,
}

// Opens the production app hidden, booted through the built `user.dll` like `volt` does, and renders one frame so the window is fully realized.
open :: proc() -> (p: Play, ok: bool) {
	err: app.Open_Error
	path := user_library_path(host.USER_LIBRARY_FILE)
	defer delete(path)
	p, err = open_with_user_library(path)
	return p, err == nil
}

// Like `open`, but boots through the User Library at `path` the way `volt` does.
// `grammar_dir` overrides where tree-sitter grammars are loaded from (default: the installed ones).
// Per-user state (saved theme, project cache) lives in a Play-only directory, emptied on open
// unless `keep_state` (to test what a restart restores).
open_with_user_library :: proc(path: string, grammar_dir := "", keep_state := false) -> (p: Play, err: app.Open_Error) {
	if state, ok := fixture_dir("state"); ok {
		if !keep_state {
			_ = os.remove(strings.concatenate({state, "/active-theme.txt"}, context.temp_allocator))
			_ = os.remove(strings.concatenate({state, "/projects.txt"}, context.temp_allocator))
			_ = os.remove(strings.concatenate({state, "/projects.json"}, context.temp_allocator))
			_ = os.remove(strings.concatenate({state, "/marked-workspaces.txt"}, context.temp_allocator))
			_ = os.remove(strings.concatenate({state, "/browser-bookmarks.json"}, context.temp_allocator))
		}
		_ = os.set_env("VOLT_STATE_DIR", state)
		// Never scan the real disk for projects: an empty root unless a Play sets its own.
		if empty, empty_ok := fixture_dir("no-projects"); empty_ok {
			_ = os.set_env("VOLT_PROJECT_ROOTS", empty)
			delete(empty)
		}
		delete(state)
	}
	options := shell.DEFAULT_OPTIONS
	options.title = "Volt Play"
	options.hidden = true
	// Browser Buffers stay text-only unless a Play opts into the real WebView2 host.
	if value, found := os.lookup_env("VOLT_PLAY_WEBVIEW", context.temp_allocator); found && value != "" && value != "0" {
		_ = os.set_env("VOLT_WEBVIEW", "1")
		options.hidden = false
	} else {
		_ = os.set_env("VOLT_WEBVIEW", "0")
	}

	p.app = new(app.App)
	if open_err := app.open(p.app, options, path, grammar_dir); open_err != nil {
		free(p.app)
		return {}, open_err
	}
	editor.set_clipboard(&p.app.editor, fake_clipboard_set, fake_clipboard_get, fake_clipboard_get_image)
	set_fake_clipboard("")
	clear_fake_clipboard_image()
	// Plays delete fixture files outright; they must not fill the real Recycle Bin.
	p.app.editor.oil.trash = false
	reset_command_state(&p)
	if !app.frame(p.app) {
		app.close(p.app)
		free(p.app)
		return {}, app.Shell_Open_Failed{}
	}
	return p, nil
}

// Path of a User Library built next to the running Play executable; caller owns it.
user_library_path :: proc(name := "") -> string {
	file := name if name != "" else host.USER_LIBRARY_FILE
	dir, err := os.get_executable_directory(context.allocator)
	if err != nil {
		return strings.clone(file)
	}
	defer delete(dir)
	path, _ := os.join_path({dir, file}, context.allocator)
	return path
}

assert_command_registered :: proc(t: ^testing.T, p: ^Play, name: string, loc := #caller_location) {
	_, found := host.find_command(&p.app.plugins, name)
	testing.expectf(t, found, "command %q should be registered", name, loc = loc)
}

assert_command_not_registered :: proc(t: ^testing.T, p: ^Play, name: string, loc := #caller_location) {
	_, found := host.find_command(&p.app.plugins, name)
	testing.expectf(t, !found, "command %q should not be registered", name, loc = loc)
}

assert_package_active :: proc(t: ^testing.T, p: ^Play, name: string, loc := #caller_location) {
	for active in p.app.plugins.packages {
		if active == name {
			return
		}
	}
	testing.expectf(t, false, "package %q should be active", name, loc = loc)
}

// Activates an opt-in User Library package and reinstalls Plugin commands/keybindings.
activate_package :: proc(p: ^Play, name: string) -> bool {
	if host.activate_package(&p.app.plugins, p.app.user.packages, name) != nil {
		return false
	}
	editor.install_plugins(&p.app.editor, &p.app.plugins)
	return app.frame(p.app)
}

// Opens `root` as a Project Workspace and focuses it.
open_project_workspace :: proc(p: ^Play, root: string) -> bool {
	return editor.open_project_workspace(&p.app.editor, root) && app.frame(p.app)
}

assert_project_workspace :: proc(t: ^testing.T, p: ^Play, root: string, loc := #caller_location) {
	workspace := editor.active_workspace(&p.app.editor)
	testing.expect(t, workspace != nil, "a Workspace should be active", loc = loc)
	if workspace == nil {
		return
	}
	testing.expect(t, !workspace.is_default, "active Workspace should be a Project Workspace", loc = loc)
	expected := model.normalize_path(root, context.temp_allocator)
	testing.expectf(
		t,
		workspace.root == expected,
		"Project Workspace root: expected %q, got %q",
		expected,
		workspace.root,
		loc = loc,
	)
}

assert_focus_git_status :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	testing.expect(t, focused.kind == .Git_Status, "focused Buffer should be git status", loc = loc)
	testing.expectf(t, focused.name == "*git-status*", "git status Buffer name: got %q", focused.name, loc = loc)
}

assert_git_fringe :: proc(
	t: ^testing.T,
	p: ^Play,
	line: int,
	expected: model.Git_Fringe_Kind,
	loc := #caller_location,
) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	actual := editor.git_fringe_kind(focused, line)
	testing.expectf(
		t,
		actual == expected,
		"git fringe line %d: expected %v, got %v",
		line,
		expected,
		actual,
		loc = loc,
	)
}

// First visible line of the focused Buffer's viewport.
scroll_line :: proc(p: ^Play) -> int {
	return editor.scroll_line(&p.app.editor)
}

// Visible text rows the editor viewport currently uses.
page_lines :: proc(p: ^Play) -> int {
	return editor.page_lines(&p.app.editor)
}

assert_scroll_line :: proc(t: ^testing.T, p: ^Play, expected: int, loc := #caller_location) {
	actual := scroll_line(p)
	testing.expectf(t, actual == expected, "scroll line: expected %d, got %d", expected, actual, loc = loc)
}

// Asserts the cursor line is on screen and at least `scrolloff` rows from each edge
// (except where the Buffer start/end limits scrolling).
assert_cursor_in_viewport :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	line, _, ok := editor.cursor(&p.app.editor)
	testing.expect(t, ok, "a Buffer should be focused", loc = loc)
	if !ok {
		return
	}
	top := scroll_line(p)
	bottom := top + page_lines(p) - 1
	testing.expectf(t, line >= top && line <= bottom, "cursor line %d outside viewport [%d, %d]", line, top, bottom, loc = loc)
}

assert_buffer_contains :: proc(t: ^testing.T, p: ^Play, needle: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	actual := buffer.contents(&focused.text)
	defer delete(actual)
	testing.expectf(
		t,
		strings.contains(actual, needle),
		"buffer should contain %q, got %q",
		needle,
		actual,
		loc = loc,
	)
}

assert_buffer_not_contains :: proc(t: ^testing.T, p: ^Play, needle: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	actual := buffer.contents(&focused.text)
	defer delete(actual)
	testing.expectf(
		t,
		!strings.contains(actual, needle),
		"buffer should not contain %q, got %q",
		needle,
		actual,
		loc = loc,
	)
}

// A committed git Worktree under the shared fixture directory. Caller owns `root` and `path`.
make_git_worktree :: proc(name, contents: string) -> (root, path: string, ok: bool) {
	stamp := time.to_unix_nanoseconds(time.now())
	dir_name := fmt.aprintf("git-wt-%s-%d", filepath.stem(name), stamp)
	defer delete(dir_name)
	root = fixture_dir(dir_name) or_return
	path = strings.join({root, name}, "/")
	if os.write_entire_file(path, contents) != nil {
		delete(path)
		delete(root)
		return "", "", false
	}
	if !git_setup(root, name) {
		os.remove_all(root)
		delete(path)
		delete(root)
		return "", "", false
	}
	return root, path, true
}

@(private)
git_setup :: proc(root, name: string) -> bool {
	return git.run(root, []string{"init", "-q", "-b", "main"}) &&
		git.run(root, []string{"config", "user.email", "volt@example.com"}) &&
		git.run(root, []string{"config", "user.name", "Volt Tests"}) &&
		git.run(root, []string{"add", name}) &&
		git.run(root, []string{"commit", "-qm", "init"})
}

remove_tree :: proc(path: string) -> bool {
	return os.remove_all(path) == nil
}

// Runs the Plugin command `name` through command dispatch, then one frame. False if unknown.
run_command :: proc(p: ^Play, name: string) -> bool {
	return editor.run_command(&p.app.editor, name) && app.frame(p.app)
}

assert_message_count :: proc(t: ^testing.T, p: ^Play, message: string, expected: int, loc := #caller_location) {
	count := 0
	for logged in editor.messages(&p.app.editor) {
		if logged == message {
			count += 1
		}
	}
	testing.expectf(t, count == expected, "message %q: expected %d, got %d", message, expected, count, loc = loc)
}

// Asserts the rendered left and right statusline text exported by the User Library.
assert_statusline :: proc(t: ^testing.T, p: ^Play, left, right: string, loc := #caller_location) {
	actual_left, actual_right := app.statusline_text(p.app)
	defer delete(actual_left)
	defer delete(actual_right)
	testing.expectf(
		t,
		actual_left == left && actual_right == right,
		"statusline: expected %q | %q, got %q | %q",
		left,
		right,
		actual_left,
		actual_right,
		loc = loc,
	)
}

assert_theme_token :: proc(t: ^testing.T, p: ^Play, token: string, rgba: u32, loc := #caller_location) {
	actual, ok := host.theme_color(&p.app.user, token)
	testing.expectf(t, ok, "theme token %q should be exported", token, loc = loc)
	testing.expectf(t, actual == rgba, "theme token %q: expected %x, got %x", token, rgba, actual, loc = loc)
}

close :: proc(p: ^Play) -> bool {
	if p.app == nil {
		return false
	}
	closed := app.close(p.app)
	free(p.app)
	p.app = nil
	return closed
}

is_open :: proc(p: ^Play) -> bool {
	// A Play that failed to open, or was closed, has no App.
	return p.app != nil && shell.is_open(&p.app.shell)
}

is_hidden :: proc(p: ^Play) -> bool {
	return p.app != nil && shell.is_hidden(&p.app.shell)
}

// Opens `path` into a File Buffer and focuses it, then runs one frame.
open_file :: proc(p: ^Play, path: string) -> bool {
	return editor.open_file(&p.app.editor, path) && app.frame(p.app)
}

// Writes `contents` to a fresh file named `name` in a shared fixture directory.
// Returns the path; caller owns it.
write_fixture :: proc(name, contents: string) -> (path: string, ok: bool) {
	return write_fixture_bytes(name, transmute([]u8)contents)
}

// Like `write_fixture`, but for raw bytes (PNG fixtures, …).
write_fixture_bytes :: proc(name: string, contents: []u8) -> (path: string, ok: bool) {
	temp, temp_err := os.temp_directory(context.allocator)
	if temp_err != nil {
		return "", false
	}
	defer delete(temp)
	dir := strings.join({temp, "volt-play"}, "/")
	defer delete(dir)
	if err := os.make_directory(dir); err != nil && err != .Exist {
		return "", false
	}
	path = strings.join({dir, name}, "/")
	if os.write_entire_file(path, contents) != nil {
		delete(path)
		return "", false
	}
	return path, true
}

// An empty directory named `name` in the shared fixture directory. Returns the path; caller owns it.
fixture_dir :: proc(name: string) -> (path: string, ok: bool) {
	temp, temp_err := os.temp_directory(context.allocator)
	if temp_err != nil {
		return "", false
	}
	defer delete(temp)
	path = strings.join({temp, "volt-play", name}, "/")
	if err := os.make_directory_all(path); err != nil && err != .Exist {
		delete(path)
		return "", false
	}
	return path, true
}

remove_fixture :: proc(path: string) -> bool {
	return os.remove(path) == nil
}

// Types `text` into the focused Buffer as committed text input, then runs one frame.
type_text :: proc(p: ^Play, text: string) -> bool {
	return shell.inject_text(&p.app.shell, text) && app.frame(p.app)
}

// Presses a key chord such as "ctrl+z", "escape", "G" or "shift+4", then runs one frame.
// Like a real keyboard, printable keys without ctrl/alt also queue their text input.
chord :: proc(p: ^Play, spec: string) -> bool {
	parsed := input.parse_chord(spec) or_return
	shell.inject_chord(&p.app.shell, parsed.key, parsed.mods) or_return
	if text, has_text := chord_text(parsed.key, parsed.mods); has_text {
		shell.inject_text(&p.app.shell, text) or_return
	}
	return app.frame(p.app)
}

// Presses each character of `sequence` as its own chord, e.g. keys(p, "gg0").
// Does not flush ambiguous prefixes between characters so `]q` / `gg` stay multi-key.
keys :: proc(p: ^Play, sequence: string) -> bool {
	for i in 0 ..< len(sequence) {
		chord(p, sequence[i:i + 1]) or_return
	}
	return true
}

// Fires a waiting short chord that is also a longer prefix (`]` vs `] q`), matching Rust's
// ambiguous-prefix timeout without sleeping wall-clock time.
flush_keys :: proc(p: ^Play) -> bool {
	editor.flush_ambiguous_keys(&p.app.editor)
	return app.frame(p.app)
}

mode :: proc(p: ^Play) -> editor.Mode {
	return editor.mode(&p.app.editor)
}

assert_mode :: proc(t: ^testing.T, p: ^Play, expected: editor.Mode, loc := #caller_location) {
	actual := mode(p)
	testing.expectf(t, actual == expected, "mode: expected %v, got %v", expected, actual, loc = loc)
}

// Asserts the zero-based line and byte column of the cursor in the focused Buffer.
assert_cursor :: proc(t: ^testing.T, p: ^Play, line, col: int, loc := #caller_location) {
	actual_line, actual_col, ok := editor.cursor(&p.app.editor)
	testing.expect(t, ok, "a Buffer should be focused", loc = loc)
	testing.expectf(
		t,
		actual_line == line && actual_col == col,
		"cursor: expected (%d, %d), got (%d, %d)",
		line,
		col,
		actual_line,
		actual_col,
		loc = loc,
	)
}

// Asserts the Visual selection covers bytes [start, end) and holds `expected`.
assert_selection :: proc(
	t: ^testing.T,
	p: ^Play,
	start, end: int,
	expected: string,
	loc := #caller_location,
) {
	actual_start, actual_end, ok := editor.visual_selection(&p.app.editor)
	testing.expect(t, ok, "a Visual selection should be active", loc = loc)
	testing.expectf(
		t,
		actual_start == start && actual_end == end,
		"selection: expected [%d, %d), got [%d, %d)",
		start,
		end,
		actual_start,
		actual_end,
		loc = loc,
	)
	assert_buffer_slice(t, p, actual_start, actual_end, expected, loc = loc)
}

assert_no_selection :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	_, _, ok := editor.visual_selection(&p.app.editor)
	testing.expect(t, !ok, "no Visual selection should be active", loc = loc)
}

// Copies bytes [start, end) of the focused Buffer; caller owns the string.
buffer_slice :: proc(
	p: ^Play,
	start, end: int,
	allocator := context.allocator,
) -> (
	text: string,
	ok: bool,
) {
	focused := editor.focused_buffer(&p.app.editor)
	if focused == nil {
		return "", false
	}
	return buffer.text_slice(&focused.text, start, end, allocator)
}

assert_focus_scratch :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	testing.expect(t, focused.kind == .Scratch, "focused Buffer should be a Scratch Buffer", loc = loc)
	testing.expect(
		t,
		editor.focus_in_default_workspace(&p.app.editor),
		"focused Buffer should be in the Default Workspace",
		loc = loc,
	)
}

assert_focus_file :: proc(t: ^testing.T, p: ^Play, path: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	testing.expect(t, focused.kind == .File, "focused Buffer should be a File Buffer", loc = loc)
	testing.expectf(
		t,
		focused.path == path,
		"File Buffer path: expected %q, got %q",
		path,
		focused.path,
		loc = loc,
	)
}

// Asserts the text currently on disk at `path`.
assert_file_text :: proc(t: ^testing.T, path, expected: string, loc := #caller_location) {
	data, err := os.read_entire_file(path, context.allocator)
	defer delete(data)
	testing.expectf(t, err == nil, "file %q should be readable", path, loc = loc)
	testing.expectf(
		t,
		string(data) == expected,
		"file %q: expected %q, got %q",
		path,
		expected,
		string(data),
		loc = loc,
	)
}

assert_buffer_slice :: proc(
	t: ^testing.T,
	p: ^Play,
	start, end: int,
	expected: string,
	loc := #caller_location,
) {
	actual, ok := buffer_slice(p, start, end)
	defer delete(actual)
	testing.expectf(t, ok, "buffer slice [%d, %d) should be in range", start, end, loc = loc)
	testing.expectf(
		t,
		actual == expected,
		"buffer slice [%d, %d): expected %q, got %q",
		start,
		end,
		expected,
		actual,
		loc = loc,
	)
}

// Launches an External Command through Process Launch and focuses its Command Stream Popup.
launch_external_command :: proc(
	p: ^Play,
	program: string,
	args: []string,
) -> (
	id: editor.Owned_Process_Id,
	ok: bool,
) {
	id = editor.launch_external_command(&p.app.editor, program, args) or_return
	ok = app.frame(p.app)
	return
}

// Pumps frames until the focused Command Stream contains `text`, or `timeout` elapses.
wait_for_stream :: proc(p: ^Play, text: string, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		focused := editor.focused_buffer(&p.app.editor)
		if focused != nil {
			actual := buffer.contents(&focused.text)
			defer delete(actual)
			if strings.contains(actual, text) {
				return true
			}
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

// Pumps frames until the Owned Process has exited, or `timeout` elapses.
wait_owned_process :: proc(p: ^Play, id: editor.Owned_Process_Id, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		if editor.owned_process_exited(&p.app.editor, id) {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

// Starts the repository fixture Language Server through Process Registry.
start_fixture_language_server :: proc(
	p: ^Play,
	source_path: string,
) -> (
	id: editor.Owned_Process_Id,
	ok: bool,
) {
	dir, err := os.get_executable_directory(context.temp_allocator)
	if err != nil {
		return 0, false
	}
	when ODIN_OS == .Windows {
		script, join_err := os.join_path({dir, "..", "fixtures", "lsp_server.ps1"}, context.temp_allocator)
		if join_err != nil {
			return 0, false
		}
		return editor.start_language_server(
			&p.app.editor,
			"powershell.exe",
			[]string{"-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script},
			source_path,
		)
	} else {
		script, join_err := os.join_path({dir, "..", "fixtures", "lsp_server.py"}, context.temp_allocator)
		if join_err != nil {
			return 0, false
		}
		return editor.start_language_server(
			&p.app.editor,
			"python3",
			[]string{script},
			source_path,
		)
	}
}

wait_for_diagnostics :: proc(p: ^Play, count: int, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		if len(editor.diagnostics(&p.app.editor)) == count {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

assert_diagnostic :: proc(
	t: ^testing.T,
	p: ^Play,
	index, line, end: int,
	message: string,
	loc := #caller_location,
) {
	items := editor.diagnostics(&p.app.editor)
	testing.expectf(t, index >= 0 && index < len(items), "diagnostic %d should exist", index, loc = loc)
	if index < 0 || index >= len(items) {
		return
	}
	item := items[index]
	ok := item.line == line && item.start == 0 && item.end == end && item.message == message
	testing.expectf(
		t,
		ok,
		"diagnostic %d: want line=%d start=0 end=%d message=%q; got line=%d start=%d end=%d message=%q",
		index,
		line,
		end,
		message,
		item.line,
		item.start,
		item.end,
		item.message,
		loc = loc,
	)
}

request_completion :: proc(p: ^Play) -> bool {
	return editor.request_completion(&p.app.editor)
}

wait_for_completions :: proc(p: ^Play, count: int, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		if len(editor.completions(&p.app.editor)) == count {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

assert_completion :: proc(
	t: ^testing.T,
	p: ^Play,
	index: int,
	label: string,
	loc := #caller_location,
) {
	items := editor.completions(&p.app.editor)
	testing.expectf(t, index >= 0 && index < len(items), "completion %d should exist", index, loc = loc)
	if index >= 0 && index < len(items) {
		testing.expectf(t, items[index].label == label, "completion %d should be %q", index, label, loc = loc)
	}
}

accept_completion :: proc(p: ^Play, index: int) -> bool {
	return editor.accept_completion(&p.app.editor, index)
}

request_hover :: proc(p: ^Play) -> bool {
	return editor.request_hover(&p.app.editor)
}

wait_for_hover :: proc(p: ^Play, text: string, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		hover := editor.hover(&p.app.editor)
		if hover == text || strings.contains(hover, text) {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

assert_hover :: proc(t: ^testing.T, p: ^Play, text: string, loc := #caller_location) {
	testing.expectf(t, editor.hover(&p.app.editor) == text, "hover should be %q", text, loc = loc)
}

// Pumps frames until a toast body line contains `text` (LSP `$/progress` and similar).
wait_for_notification_body :: proc(p: ^Play, text: string, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		if !app.frame(p.app) {
			return false
		}
		for entry in p.app.editor.notifications.entries {
			for line in entry.body_lines {
				if strings.contains(line, text) {
					return true
				}
			}
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

notification_progress_for_body :: proc(p: ^Play, text: string) -> (percentage: int, found: bool) {
	for entry in p.app.editor.notifications.entries {
		matched := false
		for line in entry.body_lines {
			if strings.contains(line, text) {
				matched = true
				break
			}
		}
		if !matched {
			continue
		}
		if !entry.progress.has {
			return -1, true
		}
		return entry.progress.percentage, true
	}
	return 0, false
}

assert_popup_focus :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, editor.popup_focused(&p.app.editor), "Popup should be focused", loc = loc)
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "Command Stream should be focused", loc = loc)
	if focused == nil {
		return
	}
	testing.expect(t, focused.kind == .Command_Stream, "focused Buffer should be the Command Stream", loc = loc)
}

// Asserts the terminal Buffer is showing in the focused Popup.
assert_terminal_popup :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, editor.popup_focused(&p.app.editor), "Popup should be focused", loc = loc)
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "the terminal Buffer should be focused", loc = loc)
	if focused != nil {
		testing.expect(t, focused.kind == .Terminal, "focused Buffer should be the terminal", loc = loc)
	}
}

// The Owned Process behind the terminal; false before one is started.
terminal_process :: proc(p: ^Play) -> (editor.Owned_Process_Id, bool) {
	return editor.terminal_process(&p.app.editor)
}

// Asserts a picker of `source` is open and holds Popup Minor Mode focus.
assert_picker_focus :: proc(t: ^testing.T, p: ^Play, source: editor.Picker_Source, loc := #caller_location) {
	testing.expect(t, editor.popup_focused(&p.app.editor), "Popup should be focused", loc = loc)
	testing.expect(t, editor.picker_open(&p.app.editor), "a picker should be open", loc = loc)
	actual, _ := editor.picker_source(&p.app.editor)
	testing.expectf(t, actual == source, "picker source: expected %v, got %v", source, actual, loc = loc)
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "the picker Buffer should be focused", loc = loc)
	if focused != nil {
		testing.expect(t, focused.kind == .Picker, "focused Buffer should be the picker", loc = loc)
	}
}

// Presses `down` until the picker row labeled `label` is selected. False if it never is.
picker_select_label :: proc(p: ^Play, label: string) -> bool {
	for _ in 0 ..< len(editor.picker_rows(&p.app.editor)) {
		if row, ok := editor.picker_selected_row(&p.app.editor); ok && picker_label_matches(row.label, label) {
			return true
		}
		chord(p, "down") or_return
	}
	row, ok := editor.picker_selected_row(&p.app.editor)
	return ok && picker_label_matches(row.label, label)
}

// Exact label, or basename-leading buffer rows (`name  kind | …`).
@(private)
picker_label_matches :: proc(row_label, want: string) -> bool {
	if row_label == want {
		return true
	}
	if !strings.has_prefix(row_label, want) {
		return false
	}
	rest := row_label[len(want):]
	return len(rest) > 0 && rest[0] == ' '
}

// Asserts no picker is open and the Popup no longer holds focus.
assert_picker_closed :: proc(t: ^testing.T, p: ^Play, loc := #caller_location) {
	testing.expect(t, !editor.picker_open(&p.app.editor), "no picker should be open", loc = loc)
	testing.expect(t, !editor.popup_focused(&p.app.editor), "Popup should not be focused", loc = loc)
}

assert_picker_row_count :: proc(t: ^testing.T, p: ^Play, expected: int, loc := #caller_location) {
	actual := len(editor.picker_rows(&p.app.editor))
	testing.expectf(t, actual == expected, "picker rows: expected %d, got %d", expected, actual, loc = loc)
}

// Asserts the path of the picker row at zero-based `index` (project rows carry their root).
assert_picker_row_path :: proc(t: ^testing.T, p: ^Play, index: int, path: string, loc := #caller_location) {
	rows := editor.picker_rows(&p.app.editor)
	if index < 0 || index >= len(rows) {
		testing.expectf(t, false, "picker row %d out of range (%d rows)", index, len(rows), loc = loc)
		return
	}
	testing.expectf(t, rows[index].path == path, "picker row %d: expected path %q, got %q", index, path, rows[index].path, loc = loc)
}

// Moves the picker selection to the row whose path is `path`.
picker_select_path :: proc(p: ^Play, path: string) -> bool {
	for _ in 0 ..< len(editor.picker_rows(&p.app.editor)) {
		if row, ok := editor.picker_selected_row(&p.app.editor); ok && row.path == path {
			return true
		}
		chord(p, "down") or_return
	}
	row, ok := editor.picker_selected_row(&p.app.editor)
	return ok && row.path == path
}

// Asserts the label of the picker row at zero-based `index`.
assert_picker_row :: proc(t: ^testing.T, p: ^Play, index: int, label: string, loc := #caller_location) {
	rows := editor.picker_rows(&p.app.editor)
	if index < 0 || index >= len(rows) {
		testing.expectf(t, false, "picker row %d out of range (%d rows)", index, len(rows), loc = loc)
		return
	}
	testing.expectf(
		t,
		picker_label_matches(rows[index].label, label),
		"picker row %d: expected %q, got %q",
		index,
		label,
		rows[index].label,
		loc = loc,
	)
}

// Asserts the label of the currently selected picker row.
assert_picker_selected :: proc(t: ^testing.T, p: ^Play, label: string, loc := #caller_location) {
	row, ok := editor.picker_selected_row(&p.app.editor)
	testing.expect(t, ok, "a picker row should be selected", loc = loc)
	testing.expectf(
		t,
		picker_label_matches(row.label, label),
		"selected picker row: expected %q, got %q",
		label,
		row.label,
		loc = loc,
	)
}

assert_picker_query :: proc(t: ^testing.T, p: ^Play, expected: string, loc := #caller_location) {
	actual := editor.picker_query(&p.app.editor)
	testing.expectf(t, actual == expected, "picker query: expected %q, got %q", expected, actual, loc = loc)
}

assert_picker_scroll :: proc(t: ^testing.T, p: ^Play, expected: int, loc := #caller_location) {
	actual := editor.picker_scroll(&p.app.editor)
	testing.expectf(t, actual == expected, "picker scroll: expected %d, got %d", expected, actual, loc = loc)
}

assert_stream_text :: proc(t: ^testing.T, p: ^Play, expected: string, loc := #caller_location) {
	assert_popup_focus(t, p, loc)
	assert_buffer_text(t, p, expected, loc)
}

assert_owned_process_running :: proc(
	t: ^testing.T,
	p: ^Play,
	id: editor.Owned_Process_Id,
	loc := #caller_location,
) {
	testing.expect(t, editor.owned_process_running(&p.app.editor, id), "Owned Process should be registered and running", loc = loc)
}

assert_owned_process_completed :: proc(
	t: ^testing.T,
	p: ^Play,
	id: editor.Owned_Process_Id,
	exit_code: int,
	loc := #caller_location,
) {
	testing.expect(
		t,
		editor.owned_process_completed(&p.app.editor, id, exit_code),
		"Owned Process should be registered and completed",
		loc = loc,
	)
}

assert_buffer_text :: proc(t: ^testing.T, p: ^Play, expected: string, loc := #caller_location) {
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "a Buffer should be focused", loc = loc)
	if focused == nil {
		return
	}
	assert_buffer_slice(t, p, 0, buffer.length(&focused.text), expected, loc = loc)
}

// The text input a keyboard would commit for this chord, if any.
@(private)
chord_text :: proc(key: rune, mods: input.Modifiers) -> (text: string, ok: bool) {
	if key < 0x20 || key > 0x7e || .Ctrl in mods || .Alt in mods {
		return "", false
	}
	c := u8(key)
	if .Shift in mods && c >= 'a' && c <= 'z' {
		c -= 'a' - 'A'
	}
	return strings.clone_from_bytes({c}, context.temp_allocator), true
}

// --- Clipboard ------------------------------------------------------------------------------

@(private)
fake_clipboard: string

@(private)
fake_clipboard_image: editor.Clipboard_Image
@(private)
fake_clipboard_image_set: bool

// Puts `text` on the Play clipboard, as if another program copied it.
// Heap memory: the clipboard outlives each test's tracking allocator.
set_fake_clipboard :: proc(text: string) {
	delete(fake_clipboard, runtime.heap_allocator())
	fake_clipboard = strings.clone(text, runtime.heap_allocator())
	clear_fake_clipboard_image()
}

// Puts a clipboard image on the Play clipboard (ACP paste). Heap memory.
set_fake_clipboard_image :: proc(name, mime_type, data_b64: string) {
	clear_fake_clipboard_image()
	fake_clipboard_image = {
		name = strings.clone(name, runtime.heap_allocator()),
		mime_type = strings.clone(mime_type, runtime.heap_allocator()),
		data_b64 = strings.clone(data_b64, runtime.heap_allocator()),
	}
	fake_clipboard_image_set = true
}

clear_fake_clipboard_image :: proc() {
	if fake_clipboard_image_set {
		delete(fake_clipboard_image.name, runtime.heap_allocator())
		delete(fake_clipboard_image.mime_type, runtime.heap_allocator())
		delete(fake_clipboard_image.data_b64, runtime.heap_allocator())
		fake_clipboard_image = {}
		fake_clipboard_image_set = false
	}
}

clipboard_text :: proc() -> string {
	return fake_clipboard
}

@(private)
fake_clipboard_set :: proc(text: string) -> bool {
	set_fake_clipboard(text)
	return true
}

@(private)
fake_clipboard_get :: proc(allocator: runtime.Allocator) -> string {
	return strings.clone(fake_clipboard, allocator)
}

@(private)
fake_clipboard_get_image :: proc(allocator: runtime.Allocator) -> (editor.Clipboard_Image, bool) {
	if !fake_clipboard_image_set {
		return {}, false
	}
	return editor.Clipboard_Image {
		name = strings.clone(fake_clipboard_image.name, allocator),
		mime_type = strings.clone(fake_clipboard_image.mime_type, allocator),
		data_b64 = strings.clone(fake_clipboard_image.data_b64, allocator),
	}, true
}

// Clicks the left button `clicks` times (2: double-click) on text cell (`row`, `col`) of Pane
// `pane` (`row` counts visible rows from the top), then runs one frame.
click :: proc(p: ^Play, pane, row, col: int, clicks := 1, mods: input.Modifiers = {}) -> bool {
	x, y := app.cell_point(p.app, pane, row, col)
	shell.inject_mouse(&p.app.shell, {kind = .Down, x = x, y = y, button = .Left, clicks = clicks, mods = mods})
	shell.inject_mouse(&p.app.shell, {kind = .Up, x = x, y = y, button = .Left})
	return app.frame(p.app)
}

// Left click at window point (`x`, `y`), then runs one frame.
click_at :: proc(p: ^Play, x, y: f32, clicks := 1) -> bool {
	shell.inject_mouse(&p.app.shell, {kind = .Down, x = x, y = y, button = .Left, clicks = clicks})
	shell.inject_mouse(&p.app.shell, {kind = .Up, x = x, y = y, button = .Left})
	return app.frame(p.app)
}

// Presses at window point (`x`, `y`), moves to (`to_x`, `to_y`) and releases.
drag_at :: proc(p: ^Play, x, y, to_x, to_y: f32) -> bool {
	shell.inject_mouse(&p.app.shell, {kind = .Down, x = x, y = y, button = .Left, clicks = 1})
	shell.inject_mouse(&p.app.shell, {kind = .Move, x = to_x, y = to_y})
	app.frame(p.app) or_return
	shell.inject_mouse(&p.app.shell, {kind = .Up, x = to_x, y = to_y, button = .Left})
	return app.frame(p.app)
}

// Turns the wheel `steps` notches (positive: up) at window point (`x`, `y`).
wheel_at :: proc(p: ^Play, x, y, steps: f32) -> bool {
	shell.inject_mouse(&p.app.shell, {kind = .Wheel, x = x, y = y, wheel = steps})
	return app.frame(p.app)
}

// Presses on (`row`, `col`), moves to (`to_row`, `to_col`) and releases, in Pane `pane`.
drag :: proc(p: ^Play, pane, row, col, to_row, to_col: int) -> bool {
	x, y := app.cell_point(p.app, pane, row, col)
	tx, ty := app.cell_point(p.app, pane, to_row, to_col)
	shell.inject_mouse(&p.app.shell, {kind = .Down, x = x, y = y, button = .Left, clicks = 1})
	shell.inject_mouse(&p.app.shell, {kind = .Move, x = tx, y = ty})
	app.frame(p.app) or_return
	shell.inject_mouse(&p.app.shell, {kind = .Up, x = tx, y = ty, button = .Left})
	return app.frame(p.app)
}

// Turns the wheel `steps` notches (positive: away, scrolling up) over Pane `pane`.
wheel :: proc(p: ^Play, pane: int, steps: f32) -> bool {
	x, y := app.cell_point(p.app, pane, 0, 0)
	shell.inject_mouse(&p.app.shell, {kind = .Wheel, x = x, y = y, wheel = steps})
	return app.frame(p.app)
}

// Runs `count` frames (layout-dependent state such as the viewport settles after one).
frames :: proc(p: ^Play, count: int) -> bool {
	for _ in 0 ..< count {
		app.frame(p.app) or_return
	}
	return true
}

// Text of the focused Buffer (temp memory).
buffer_text :: proc(p: ^Play) -> string {
	focused := editor.focused_buffer(&p.app.editor)
	if focused == nil {
		return ""
	}
	return buffer.contents(&focused.text, context.temp_allocator)
}

// Pumps frames until the open picker has `count` rows (background sources fill in later).
wait_for_picker_rows :: proc(p: ^Play, count: int, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		app.frame(p.app) or_return
		if editor.picker_open(&p.app.editor) && len(editor.picker_rows(&p.app.editor)) == count {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

// Pumps frames until picker row `index` has `label`.
wait_for_picker_label :: proc(p: ^Play, index: int, label: string, timeout: time.Duration) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		app.frame(p.app) or_return
		rows := editor.picker_rows(&p.app.editor)
		if editor.picker_open(&p.app.editor) && index < len(rows) && rows[index].label == label {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}
