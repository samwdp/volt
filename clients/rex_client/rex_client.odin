// Package rex_client talks to an installed Rex personal server via the `rex` CLI.
// Requires Rex on PATH. Control and terminal I/O go through `rex api call` / `rex send` /
// `rex new`; live paint uses polled `com.superlogical.terminal.format` (vt). Persistent
// WebSocket transport (rex.control.v1 / rex.data.terminal.v1) is deferred.
package rex_client

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import "libs:process"

CONTROL_SUBPROTOCOL :: "rex.control.v1"
DATA_TERMINAL_SUBPROTOCOL :: "rex.data.terminal.v1"

Session_Info :: struct {
	session_id: string,
	label:      string,
}

Block_Info :: struct {
	session_id:   string,
	block_id:     string,
	label:        string,
	session_label: string,
	creator_name: string,
	flavor:       string,
}

Create_Result :: struct {
	session_id: string,
	block_id:   string,
	window_id:  string,
}

Server_Info :: struct {
	ok:          bool,
	https_url:   string,
	api_revision: int,
	session_count: int,
	error:       string,
}

// True when the `rex` binary is on PATH.
available :: proc(allocator := context.temp_allocator) -> bool {
	text, code, ok := process.capture("rex", {"version"}, 5 * time.Second, allocator)
	if text != "" {
		delete(text, allocator)
	}
	return ok && code == 0
}

// Reads `rex server status` and optional Tailscale HTTPS URL.
server_info :: proc(allocator := context.allocator) -> Server_Info {
	info: Server_Info
	if !available(context.temp_allocator) {
		info.error = strings.clone("rex not found on PATH", allocator)
		return info
	}
	text, code, ok := process.capture("rex", {"server", "status", "--json"}, 8 * time.Second, context.temp_allocator)
	if !ok || code != 0 {
		// Older builds may lack --json; fall back to plain status + api call.
		if text != "" {
			delete(text, context.temp_allocator)
		}
		text, code, ok = process.capture("rex", {"api", "call", "server.status"}, 8 * time.Second, context.temp_allocator)
	}
	if !ok || code != 0 || len(text) == 0 {
		info.error = strings.clone("rex server unreachable (is the personal server running?)", allocator)
		if text != "" {
			delete(text, context.temp_allocator)
		}
		return info
	}
	defer delete(text, context.temp_allocator)
	root, err := json.parse(transmute([]u8)text, parse_integers = true)
	if err != nil {
		info.error = strings.clone("rex server status: bad JSON", allocator)
		return info
	}
	defer json.destroy_value(root)
	obj, is_obj := root.(json.Object)
	if !is_obj {
		info.error = strings.clone("rex server status: expected object", allocator)
		return info
	}
	info.ok = true
	if v, has := obj["api_revision"]; has {
		if n, is_n := v.(json.Integer); is_n {
			info.api_revision = int(n)
		}
	}
	if v, has := obj["session_count"]; has {
		if n, is_n := v.(json.Integer); is_n {
			info.session_count = int(n)
		}
	}
	if ts, has := obj["tailscale"]; has {
		if ts_obj, is_ts := ts.(json.Object); is_ts {
			if https, has_h := ts_obj["https"]; has_h {
				if https_obj, is_h := https.(json.Object); is_h {
					if url, has_u := https_obj["url"]; has_u {
						if s, is_s := url.(json.String); is_s {
							info.https_url = strings.clone(s, allocator)
						}
					}
				}
			}
		}
	}
	if env, has_env := os.lookup_env("REX_SERVER", context.temp_allocator); has_env && len(env) > 0 {
		if strings.has_prefix(env, "https://") || strings.has_prefix(env, "http://") {
			if info.https_url != "" {
				delete(info.https_url, allocator)
			}
			info.https_url = strings.clone(env, allocator)
		}
	}
	return info
}

destroy_server_info :: proc(info: ^Server_Info, allocator := context.allocator) {
	delete(info.https_url, allocator)
	delete(info.error, allocator)
	info^ = {}
}

// Runs `rex [-C CLIENT] api call METHOD [ARGS]` optionally scoped with `-s SESSION`.
// Caller owns `text` on success. Pass `client` (label or id) so session.create opens in Rex.app.
api_call :: proc(
	method: string,
	args_json := "",
	session_id := "",
	allocator := context.allocator,
	timeout := 12 * time.Second,
	client := "",
) -> (
	text: string,
	ok: bool,
) {
	argv: [dynamic]string
	argv.allocator = context.temp_allocator
	if len(client) > 0 {
		append(&argv, "-C", client)
	}
	append(&argv, "api", "call")
	if len(session_id) > 0 {
		append(&argv, "-s", session_id)
	}
	append(&argv, method)
	if len(args_json) > 0 {
		append(&argv, args_json)
	}
	out, code, ran := process.capture("rex", argv[:], timeout, allocator)
	if !ran || code != 0 {
		if out != "" {
			delete(out, allocator)
		}
		return "", false
	}
	return out, true
}

// Label or id of a connected Rex.app client (`kind=app`), else "". Temp-owned.
find_app_client :: proc(allocator := context.temp_allocator) -> string {
	text, code, ok := process.capture("rex", {"client", "ls", "--json"}, 8 * time.Second, context.temp_allocator)
	if !ok || code != 0 {
		if text != "" {
			delete(text, context.temp_allocator)
		}
		return ""
	}
	defer delete(text, context.temp_allocator)
	root, err := json.parse(transmute([]u8)text, parse_integers = true)
	if err != nil {
		return ""
	}
	defer json.destroy_value(root)
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return ""
	}
	clients_v, has := obj["clients"]
	if !has {
		return ""
	}
	clients, is_arr := clients_v.(json.Array)
	if !is_arr {
		return ""
	}
	for c in clients {
		co, is_c := c.(json.Object)
		if !is_c {
			continue
		}
		info_v, has_info := co["info"]
		if !has_info {
			continue
		}
		info, is_info := info_v.(json.Object)
		if !is_info {
			continue
		}
		if json_string(info, "kind") != "app" {
			continue
		}
		if lab := json_string(info, "label"); lab != "" {
			return strings.clone(lab, allocator)
		}
		if id := json_string(co, "client_id"); id != "" {
			return strings.clone(id, allocator)
		}
	}
	return ""
}

// Finds a session whose label equals `label` (exact).
find_session_by_label :: proc(
	label: string,
	allocator := context.allocator,
) -> (
	session: Session_Info,
	ok: bool,
) {
	if label == "" {
		return {}, false
	}
	sessions, list_ok := list_sessions(context.temp_allocator)
	if !list_ok {
		return {}, false
	}
	defer destroy_sessions(sessions, context.temp_allocator)
	for s in sessions {
		if s.label == label {
			return Session_Info {
					session_id = strings.clone(s.session_id, allocator),
					label = strings.clone(s.label, allocator),
				},
				true
		}
	}
	return {}, false
}

destroy_session_info :: proc(session: ^Session_Info, allocator := context.allocator) {
	delete(session.session_id, allocator)
	delete(session.label, allocator)
	session^ = {}
}

// Lists terminal blocks in one session only.
list_session_blocks :: proc(
	session_id: string,
	session_label := "",
	allocator := context.allocator,
) -> (
	blocks: []Block_Info,
	ok: bool,
) {
	if session_id == "" {
		return nil, false
	}
	view_text, view_ok := api_call("session.view", session_id = session_id, allocator = context.temp_allocator)
	if !view_ok {
		return nil, false
	}
	defer delete(view_text, context.temp_allocator)
	out: [dynamic]Block_Info
	out.allocator = allocator
	label := session_label
	collect_blocks_from_view(view_text, session_id, label, &out, allocator)
	return out[:], true
}

// Default interactive shell for Volt-created Rex terminals (nushell).
DEFAULT_SHELL :: "nu"

// Creates a detached shell block in an existing session.
new_shell_block :: proc(
	session_id: string,
	label := "shell",
	cwd := "",
	shell := DEFAULT_SHELL,
	allocator := context.allocator,
) -> (
	block_id: string,
	ok: bool,
) {
	if session_id == "" {
		return "", false
	}
	args: string
	if len(cwd) > 0 {
		args = fmt.tprintf(
			`{{"flavor":"com.superlogical.terminal.shell","label":%q,"options":{{"shell":%q,"cwd":%q}}}}`,
			label,
			shell,
			cwd,
		)
	} else {
		args = fmt.tprintf(
			`{{"flavor":"com.superlogical.terminal.shell","label":%q,"options":{{"shell":%q}}}}`,
			label,
			shell,
		)
	}
	text, call_ok := api_call("session.new_block", args, session_id, context.temp_allocator)
	if !call_ok {
		return "", false
	}
	defer delete(text, context.temp_allocator)
	root, err := json.parse(transmute([]u8)text, parse_integers = true)
	if err != nil {
		return "", false
	}
	defer json.destroy_value(root)
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return "", false
	}
	bid := json_string(obj, "block_id")
	if bid == "" {
		return "", false
	}
	return strings.clone(bid, allocator), true
}

list_sessions :: proc(allocator := context.allocator) -> (
	sessions: []Session_Info,
	ok: bool,
) {
	text, call_ok := api_call("session.list", allocator = context.temp_allocator)
	if !call_ok {
		return nil, false
	}
	defer delete(text, context.temp_allocator)
	root, err := json.parse(transmute([]u8)text, parse_integers = true)
	if err != nil {
		return nil, false
	}
	defer json.destroy_value(root)
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return nil, false
	}
	arr_v, has := obj["sessions"]
	if !has {
		return {}, true
	}
	arr, is_arr := arr_v.(json.Array)
	if !is_arr {
		return {}, true
	}
	out: [dynamic]Session_Info
	out.allocator = allocator
	for item in arr {
		item_obj, is_item := item.(json.Object)
		if !is_item {
			continue
		}
		sid := json_string(item_obj, "session_id")
		label := json_string(item_obj, "label")
		if sid == "" {
			continue
		}
		append(
			&out,
			Session_Info {
				session_id = strings.clone(sid, allocator),
				label = strings.clone(label, allocator),
			},
		)
	}
	return out[:], true
}

destroy_sessions :: proc(sessions: []Session_Info, allocator := context.allocator) {
	for s in sessions {
		delete(s.session_id, allocator)
		delete(s.label, allocator)
	}
	delete(sessions, allocator)
}

// Lists terminal blocks across every session (session label + block label).
list_terminal_blocks :: proc(allocator := context.allocator) -> (
	blocks: []Block_Info,
	ok: bool,
) {
	sessions, list_ok := list_sessions(context.temp_allocator)
	if !list_ok {
		return nil, false
	}
	defer destroy_sessions(sessions, context.temp_allocator)
	out: [dynamic]Block_Info
	out.allocator = allocator
	for session in sessions {
		view_text, view_ok := api_call("session.view", session_id = session.session_id, allocator = context.temp_allocator)
		if !view_ok {
			continue
		}
		collect_blocks_from_view(view_text, session.session_id, session.label, &out, allocator)
		delete(view_text, context.temp_allocator)
	}
	return out[:], true
}

destroy_blocks :: proc(blocks: []Block_Info, allocator := context.allocator) {
	for b in blocks {
		delete(b.session_id, allocator)
		delete(b.block_id, allocator)
		delete(b.label, allocator)
		delete(b.session_label, allocator)
		delete(b.creator_name, allocator)
		delete(b.flavor, allocator)
	}
	delete(blocks, allocator)
}

@(private)
collect_blocks_from_view :: proc(
	view_text: string,
	session_id: string,
	session_label: string,
	out: ^[dynamic]Block_Info,
	allocator: runtime.Allocator,
) {
	root, err := json.parse(transmute([]u8)view_text, parse_integers = true)
	if err != nil {
		return
	}
	defer json.destroy_value(root)
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return
	}
	windows_v, has_w := obj["windows"]
	if !has_w {
		return
	}
	windows, is_w := windows_v.(json.Array)
	if !is_w {
		return
	}
	for win in windows {
		win_obj, is_win := win.(json.Object)
		if !is_win {
			continue
		}
		layers_v, has_l := win_obj["layers"]
		if !has_l {
			continue
		}
		layers, is_l := layers_v.(json.Array)
		if !is_l {
			continue
		}
		for layer in layers {
			layer_obj, is_layer := layer.(json.Object)
			if !is_layer {
				continue
			}
			blocks_v, has_b := layer_obj["blocks"]
			if !has_b {
				continue
			}
			blocks, is_b := blocks_v.(json.Array)
			if !is_b {
				continue
			}
			for block in blocks {
				block_obj, is_block := block.(json.Object)
				if !is_block {
					continue
				}
				bid := json_string(block_obj, "block_id")
				if bid == "" {
					continue
				}
				creator := json_string(block_obj, "creator_name")
				if creator != "" && creator != "com.superlogical.terminal" {
					continue
				}
				append(
					out,
					Block_Info {
						session_id = strings.clone(session_id, allocator),
						block_id = strings.clone(bid, allocator),
						label = strings.clone(json_string(block_obj, "label"), allocator),
						session_label = strings.clone(session_label, allocator),
						creator_name = strings.clone(creator, allocator),
						flavor = strings.clone(json_string(block_obj, "flavor"), allocator),
					},
				)
			}
		}
	}
}

// Creates a new Rex session with one shell block via session.create (nu by default).
// Targets the connected Rex.app client when present so the session appears in the Rex UI.
create_session :: proc(
	label := "",
	cwd := "",
	shell := DEFAULT_SHELL,
	allocator := context.allocator,
) -> (
	result: Create_Result,
	ok: bool,
) {
	opts: string
	if len(cwd) > 0 {
		opts = fmt.tprintf(`{{"shell":%q,"cwd":%q}}`, shell, cwd)
	} else {
		opts = fmt.tprintf(`{{"shell":%q}}`, shell)
	}
	lab := label if len(label) > 0 else "volt"
	args := fmt.tprintf(
		`{{"label":%q,"initial_windows":[{{"layout":{{"block":{{"flavor":"com.superlogical.terminal.shell","label":"shell","options":%s}}}}}}]}}`,
		lab,
		opts,
	)
	// Create unowned (no -C). App-owned blocks ignore Volt resize until we steal the pane.
	// Best-effort session.select below still nudges Rex.app's sidebar when Remote Control is on.
	text, call_ok := api_call(
		"session.create",
		args,
		allocator = context.temp_allocator,
		timeout = 20 * time.Second,
	)
	if !call_ok {
		return {}, false
	}
	defer delete(text, context.temp_allocator)
	root, err := json.parse(transmute([]u8)text, parse_integers = true)
	if err != nil {
		return {}, false
	}
	defer json.destroy_value(root)
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return {}, false
	}
	sid := json_string(obj, "session_id")
	if sid == "" {
		return {}, false
	}
	result.session_id = strings.clone(sid, allocator)
	if windows_v, has := obj["initial_windows"]; has {
		if windows, is_arr := windows_v.(json.Array); is_arr && len(windows) > 0 {
			if win, is_win := windows[0].(json.Object); is_win {
				result.window_id = strings.clone(json_string(win, "window_id"), allocator)
				if bids_v, has_b := win["block_ids"]; has_b {
					if bids, is_b := bids_v.(json.Array); is_b && len(bids) > 0 {
						if bid, is_s := bids[0].(json.String); is_s {
							result.block_id = strings.clone(bid, allocator)
						}
					}
				}
			}
		}
	}
	ok = result.session_id != "" && result.block_id != ""
	if !ok {
		destroy_create_result(&result, allocator)
		return result, ok
	}
	if app := find_app_client(context.temp_allocator); len(app) > 0 {
		argv := []string{"-C", app, "do", "session.refresh"}
		refresh_out, _, _ := process.capture("rex", argv, 8 * time.Second, context.temp_allocator)
		if refresh_out != "" {
			delete(refresh_out, context.temp_allocator)
		}
		if result.session_id != "" {
			sel := fmt.tprintf("session_id=%s", result.session_id)
			sel_argv := []string{"-C", app, "do", "session.select", sel}
			sel_out, _, _ := process.capture("rex", sel_argv, 8 * time.Second, context.temp_allocator)
			if sel_out != "" {
				delete(sel_out, context.temp_allocator)
			}
		}
	}
	return result, ok
}

destroy_create_result :: proc(result: ^Create_Result, allocator := context.allocator) {
	delete(result.session_id, allocator)
	delete(result.block_id, allocator)
	delete(result.window_id, allocator)
	result^ = {}
}

// Claims the block for this client. `take` steals from another client; `request` only
// claims free blocks (safer when the Rex app still has the same pane open).
own_block :: proc(session_id, block_id: string, mode := "request") -> bool {
	if session_id == "" || block_id == "" {
		return false
	}
	args := fmt.tprintf(`{{"block_ids":[%q],"mode":%q}}`, block_id, mode)
	text, ok := api_call("session.own_block", args, session_id, context.temp_allocator)
	if text != "" {
		delete(text, context.temp_allocator)
	}
	return ok
}

disown_block :: proc(session_id, block_id: string) -> bool {
	if session_id == "" || block_id == "" {
		return false
	}
	args := fmt.tprintf(`{{"block_ids":[%q]}}`, block_id)
	text, ok := api_call("session.disown_block", args, session_id, context.temp_allocator)
	if text != "" {
		delete(text, context.temp_allocator)
	}
	return ok
}

resize :: proc(session_id, block_id: string, cols, rows: int) -> bool {
	if session_id == "" || block_id == "" || cols < 1 || rows < 1 {
		return false
	}
	args := fmt.tprintf(
		`{{"block_id":%q,"args":{{"columns":%d,"rows":%d}}}}`,
		block_id,
		cols,
		rows,
	)
	text, ok := api_call("com.superlogical.terminal.resize", args, session_id, context.temp_allocator)
	if text != "" {
		delete(text, context.temp_allocator)
	}
	return ok
}

Terminal_Size :: struct {
	columns: int,
	rows:    int,
	owner:   string, // empty when unowned
}

// Live block size. Resize only applies immediately when owner is empty or this client owns it.
block_size :: proc(session_id, block_id: string) -> (sz: Terminal_Size, ok: bool) {
	if session_id == "" || block_id == "" {
		return {}, false
	}
	args := fmt.tprintf(`{{"block_id":%q}}`, block_id)
	text, call_ok := api_call("com.superlogical.terminal.size", args, session_id, context.temp_allocator)
	if !call_ok {
		return {}, false
	}
	defer delete(text, context.temp_allocator)
	root, err := json.parse(transmute([]u8)text, parse_integers = true)
	if err != nil {
		return {}, false
	}
	defer json.destroy_value(root)
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return {}, false
	}
	sz.columns = json_int(obj, "columns")
	sz.rows = json_int(obj, "rows")
	sz.owner = json_string(obj, "owner")
	ok = sz.columns > 0 && sz.rows > 0
	return sz, ok
}

// Returns VT redraw bytes for the block screen+scrollback. Caller owns content.
// Always requests extra_cursor so the dump ends with CUP at the real caret.
format_vt :: proc(
	session_id, block_id: string,
	allocator := context.allocator,
	max_bytes := 983040,
) -> (
	content: string,
	ok: bool,
) {
	return format_content(session_id, block_id, "vt", allocator, max_bytes, extra_cursor = true)
}

// Plain-text screen (trim trailing blanks). Caller owns content.
format_text :: proc(
	session_id, block_id: string,
	allocator := context.allocator,
	max_bytes := 16384,
) -> (
	content: string,
	ok: bool,
) {
	return format_content(session_id, block_id, "text", allocator, max_bytes)
}

@(private)
json_int :: proc(obj: json.Object, key: string) -> int {
	v, has := obj[key]
	if !has {
		return 0
	}
	#partial switch n in v {
	case json.Integer:
		return int(n)
	case json.Float:
		return int(n)
	}
	return 0
}

@(private)
format_content :: proc(
	session_id, block_id, format: string,
	allocator := context.allocator,
	max_bytes := 983040,
	extra_cursor := false,
) -> (
	content: string,
	ok: bool,
) {
	if session_id == "" || block_id == "" {
		return "", false
	}
	// trim:true drops trailing blank padding. extra_cursor appends CUP for the real caret.
	args: string
	if extra_cursor {
		args = fmt.tprintf(
			`{{"block_id":%q,"args":{{"format":%q,"trim":true,"extra_cursor":true,"max_bytes":%d}}}}`,
			block_id,
			format,
			max_bytes,
		)
	} else {
		args = fmt.tprintf(
			`{{"block_id":%q,"args":{{"format":%q,"trim":true,"max_bytes":%d}}}}`,
			block_id,
			format,
			max_bytes,
		)
	}
	text, call_ok := api_call(
		"com.superlogical.terminal.format",
		args,
		session_id,
		context.temp_allocator,
		15 * time.Second,
	)
	if !call_ok {
		return "", false
	}
	defer delete(text, context.temp_allocator)
	root, err := json.parse(transmute([]u8)text, parse_integers = true)
	if err != nil {
		return "", false
	}
	defer json.destroy_value(root)
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return "", false
	}
	body := json_string(obj, "content")
	if body == "" {
		return "", true
	}
	return strings.clone(body, allocator), true
}

// Last 8 chars of a block id (stable short handle for pickers). Temp-owned when allocator is temp.
short_block_id :: proc(block_id: string, allocator := context.temp_allocator) -> string {
	if block_id == "" {
		return ""
	}
	id := block_id
	if i := strings.last_index_byte(id, ':'); i >= 0 {
		id = id[i + 1:]
	}
	if len(id) > 8 {
		id = id[len(id) - 8:]
	}
	return strings.clone(id, allocator)
}

// First non-empty screen line for picker titles. Temp-owned; empty when capture fails.
block_summary_line :: proc(
	session_id, block_id: string,
	allocator := context.temp_allocator,
	max_cols := 56,
) -> string {
	text, ok := format_text(session_id, block_id, context.temp_allocator, 8192)
	if !ok {
		return ""
	}
	defer delete(text, context.temp_allocator)
	line := ""
	for part in strings.split_lines(text, context.temp_allocator) {
		trimmed := strings.trim_space(part)
		if len(trimmed) == 0 {
			continue
		}
		line = trimmed
		break
	}
	if line == "" {
		return ""
	}
	// Collapse runs of spaces from fancy prompts.
	b := strings.builder_make(allocator)
	prev_space := false
	cols := 0
	for r in line {
		space := r == ' ' || r == '\t'
		if space {
			if prev_space {
				continue
			}
			strings.write_rune(&b, ' ')
			prev_space = true
		} else {
			strings.write_rune(&b, r)
			prev_space = false
		}
		cols += 1
		if cols >= max_cols {
			strings.write_string(&b, "…")
			break
		}
	}
	return strings.to_string(b)
}

// Types `data` into the terminal (may include escape sequences).
// Uses `terminal.write` (one rex api call) — faster than spawning `rex send` per keystroke.
// Blocks ~100ms for process spawn; prefer `queue_write` on the UI thread.
write_text :: proc(session_id, block_id, data: string) -> bool {
	if session_id == "" || block_id == "" || len(data) == 0 {
		return false
	}
	escaped, esc_ok := json_escape(data, context.temp_allocator)
	if !esc_ok {
		return false
	}
	args := fmt.tprintf(`{{"block_id":%q,"args":{{"data":%s}}}}`, block_id, escaped)
	out, ok := api_call(
		"com.superlogical.terminal.write",
		args,
		session_id,
		context.temp_allocator,
		4 * time.Second,
	)
	if out != "" {
		delete(out, context.temp_allocator)
	}
	return ok
}

@(private)
Write_Job :: struct {
	session_id: string,
	block_id:   string,
	data:       string,
}

@(private)
write_mu:       sync.Mutex
@(private)
write_cv:       sync.Cond
@(private)
write_q:        [dynamic]Write_Job
@(private)
write_thread:   ^thread.Thread
@(private)
write_stop:     bool
@(private)
write_inflight: int
@(private)
write_q_ready:  bool

// True while a background terminal.write is queued or running.
writes_pending :: proc() -> bool {
	sync.mutex_lock(&write_mu)
	n := len(write_q) + write_inflight
	sync.mutex_unlock(&write_mu)
	return n > 0
}

@(private)
ensure_write_worker :: proc() {
	sync.mutex_lock(&write_mu)
	defer sync.mutex_unlock(&write_mu)
	if !write_q_ready {
		write_q.allocator = runtime.heap_allocator()
		write_q_ready = true
	}
	if write_thread != nil {
		return
	}
	write_stop = false
	write_thread = thread.create_and_start(write_worker_loop)
}

// Queues `data` for a background `terminal.write`. Does not block the UI (~100ms CLI spawn).
queue_write :: proc(session_id, block_id, data: string) -> bool {
	if session_id == "" || block_id == "" || len(data) == 0 {
		return false
	}
	ensure_write_worker()
	job := Write_Job {
		session_id = strings.clone(session_id, runtime.heap_allocator()),
		block_id   = strings.clone(block_id, runtime.heap_allocator()),
		data       = strings.clone(data, runtime.heap_allocator()),
	}
	sync.mutex_lock(&write_mu)
	append(&write_q, job)
	sync.cond_signal(&write_cv)
	sync.mutex_unlock(&write_mu)
	return true
}

// Stops the background write worker. Safe to call more than once.
shutdown_writer :: proc() {
	sync.mutex_lock(&write_mu)
	if write_thread == nil {
		sync.mutex_unlock(&write_mu)
		return
	}
	write_stop = true
	sync.cond_signal(&write_cv)
	t := write_thread
	write_thread = nil
	sync.mutex_unlock(&write_mu)
	thread.join(t)
	thread.destroy(t)
	sync.mutex_lock(&write_mu)
	for &job in write_q {
		destroy_write_job(&job)
	}
	clear(&write_q)
	write_inflight = 0
	sync.mutex_unlock(&write_mu)
}

@(private)
destroy_write_job :: proc(job: ^Write_Job) {
	delete(job.session_id, runtime.heap_allocator())
	delete(job.block_id, runtime.heap_allocator())
	delete(job.data, runtime.heap_allocator())
	job^ = {}
}

@(private)
write_worker_loop :: proc() {
	context.allocator = runtime.heap_allocator()
	for {
		sync.mutex_lock(&write_mu)
		for len(write_q) == 0 && !write_stop {
			sync.cond_wait(&write_cv, &write_mu)
		}
		if write_stop && len(write_q) == 0 {
			sync.mutex_unlock(&write_mu)
			return
		}
		// Coalesce same-target writes into one CLI spawn.
		job := write_q[0]
		ordered_remove(&write_q, 0)
		for len(write_q) > 0 {
			next := write_q[0]
			if next.session_id != job.session_id || next.block_id != job.block_id {
				break
			}
			ordered_remove(&write_q, 0)
			merged := strings.concatenate({job.data, next.data}, runtime.heap_allocator())
			delete(job.data, runtime.heap_allocator())
			destroy_write_job(&next)
			job.data = merged
		}
		write_inflight += 1
		sync.mutex_unlock(&write_mu)

		_ = write_text(job.session_id, job.block_id, job.data)
		destroy_write_job(&job)

		sync.mutex_lock(&write_mu)
		write_inflight -= 1
		sync.mutex_unlock(&write_mu)
	}
}

// Sends a Rex key binding name (e.g. enter, ctrl+c, left).
send_key :: proc(session_id, block_id: string, keys: []string) -> bool {
	if session_id == "" || block_id == "" || len(keys) == 0 {
		return false
	}
	argv: [dynamic]string
	argv.allocator = context.temp_allocator
	append(&argv, "send-key", "-s", session_id, "-b", block_id)
	for key in keys {
		append(&argv, key)
	}
	text, code, ran := process.capture("rex", argv[:], 8 * time.Second, context.temp_allocator)
	if text != "" {
		delete(text, context.temp_allocator)
	}
	return ran && code == 0
}

@(private)
json_string :: proc(obj: json.Object, key: string) -> string {
	v, ok := obj[key]
	if !ok {
		return ""
	}
	s, is_s := v.(json.String)
	if !is_s {
		return ""
	}
	return s
}

@(private)
json_escape :: proc(s: string, allocator := context.temp_allocator) -> (string, bool) {
	// Odin %q is JSON-compatible for ordinary text and common escapes.
	return fmt.aprintf("%q", s, allocator = allocator), true
}
