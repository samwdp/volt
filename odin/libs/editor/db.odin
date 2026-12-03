package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:buffer"
import "libs:input"
import "libs:model"
import "libs:process"
import "libs:settings"

// SQLite MVP via the `sqlite3` CLI on PATH (no linked lib — Odin has no core:sqlite here).
// One connection path, one query Scratch, one results Scratch. Not the Rust multi-buffer dashboard.

DB_QUERY_NAME :: "*db-query*"
DB_RESULTS_NAME :: "*db-results*"
DB_TABLES_NAME :: "*db-tables*"
DB_LAST_PATH_FILE :: "db-last-path"

DB_QUERY_SEED :: "-- Connected SQLite query Scratch.\n-- Ctrl+Enter or Space c x runs the whole buffer.\nSELECT 1 AS ok;\n"

Db_State :: struct {
	path: string, // owned; empty when disconnected
}

db_state_destroy :: proc(e: ^Editor) {
	delete(e.db.path, e.model.allocator)
	e.db.path = ""
}

@(private)
db_last_path_file :: proc(allocator := context.allocator) -> string {
	state := settings.volt_state_dir(context.temp_allocator)
	if len(state) == 0 {
		return ""
	}
	return filepath.join({state, DB_LAST_PATH_FILE}, allocator) or_else ""
}

@(private)
db_load_persisted_path :: proc(e: ^Editor) {
	if len(e.db.path) > 0 {
		return
	}
	file := db_last_path_file(context.temp_allocator)
	if len(file) == 0 || !os.exists(file) {
		return
	}
	data, err := os.read_entire_file(file, context.temp_allocator)
	if err != nil {
		return
	}
	path := strings.trim_space(string(data))
	if len(path) == 0 {
		return
	}
	e.db.path = strings.clone(path, e.model.allocator)
}

@(private)
db_persist_path :: proc(e: ^Editor) {
	file := db_last_path_file(context.temp_allocator)
	if len(file) == 0 || len(e.db.path) == 0 {
		return
	}
	dir := filepath.dir(file)
	if len(dir) > 0 && !os.exists(dir) {
		_ = os.make_directory_all(dir)
	}
	_ = os.write_entire_file(file, transmute([]u8)e.db.path)
}

@(private)
db_find_or_create :: proc(e: ^Editor, name: string) -> ^model.Buffer {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return nil
	}
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == name {
			return &b
		}
	}
	id := model.create_buffer(&e.model, workspace, name, .Scratch)
	return model.find_buffer(workspace, id)
}

@(private)
db_fill_buffer :: proc(_e: ^Editor, b: ^model.Buffer, text: string) {
	buffer.load(&b.text, text)
	buffer.set_cursor(&b.text, 0)
}

@(private)
db_run_sqlite :: proc(_e: ^Editor, args: []string) -> (stdout: string, code: int, ok: bool) {
	text, exit_code, ran := process.capture(
		"sqlite3",
		args,
		allocator = context.temp_allocator,
		cwd = "",
	)
	return text, exit_code, ran
}

@(private)
db_ensure_connected :: proc(e: ^Editor) -> bool {
	db_load_persisted_path(e)
	if len(e.db.path) == 0 {
		log_message(e, "db: not connected — run db.connect or :DbConnect <path>")
		notify_simple(e, "db", .Warning, "db", "not connected")
		return false
	}
	return true
}

@(private)
db_set_path :: proc(e: ^Editor, path: string) -> bool {
	trimmed := strings.trim_space(path)
	if len(trimmed) == 0 {
		log_message(e, "db.connect: path must not be empty")
		return false
	}
	// Probe with a trivial query so a missing sqlite3 CLI fails loudly.
	text, code, ok := db_run_sqlite(e, {trimmed, "SELECT 1;"})
	if !ok {
		log_message(e, "db.connect: sqlite3 CLI unavailable (is `sqlite3` on PATH?)")
		notify_simple(e, "db", .Error, "db", "sqlite3 CLI unavailable")
		return false
	}
	if code != 0 {
		msg := first_nonempty_line(text)
		if len(msg) == 0 {
			msg = fmt.tprintf("sqlite3 exit %d", code)
		}
		log_message(e, strings.concatenate({"db.connect: ", msg}, context.temp_allocator))
		notify_simple(e, "db", .Error, "db", msg)
		return false
	}
	delete(e.db.path, e.model.allocator)
	e.db.path = strings.clone(trimmed, e.model.allocator)
	db_persist_path(e)
	notify_simple(e, "db", .Info, "db", fmt.tprintf("connected %s", e.db.path))
	return true
}

@(private)
db_open_query_buffer :: proc(e: ^Editor) -> ^model.Buffer {
	b := db_find_or_create(e, DB_QUERY_NAME)
	if b == nil {
		return nil
	}
	if buffer.length(&b.text) == 0 {
		seed := DB_QUERY_SEED
		if len(e.db.path) > 0 {
			seed = fmt.tprintf(
				"-- Connected: %s\n-- Ctrl+Enter or Space c x runs the whole buffer.\nSELECT 1 AS ok;\n",
				e.db.path,
			)
		}
		db_fill_buffer(e, b, seed)
	}
	workspace := model.active_workspace(&e.model)
	model.focus_buffer(workspace, b.id)
	return b
}

db_connect_prompt :: proc(e: ^Editor) {
	db_load_persisted_path(e)
	clear(&e.vim.search_input)
	if len(e.db.path) > 0 {
		append(&e.vim.search_input, ..transmute([]u8)e.db.path)
	}
	e.vim.pending_kind = .Line_Prompt
	e.line_prompt = .Db_Connect
	delete(e.line_prompt_label, e.model.allocator)
	e.line_prompt_label = strings.clone("SQLite path: ", e.model.allocator)
}

@(private)
db_connect_submit :: proc(e: ^Editor, path: string) {
	if !db_set_path(e, path) {
		return
	}
	_ = db_open_query_buffer(e)
}

// :DbConnect [path] — empty path opens the prompt (or reconnects the persisted path).
db_connect_ex :: proc(e: ^Editor, arg: string) {
	trimmed := strings.trim_space(arg)
	if len(trimmed) == 0 {
		db_load_persisted_path(e)
		if len(e.db.path) > 0 {
			if db_set_path(e, e.db.path) {
				_ = db_open_query_buffer(e)
			}
			return
		}
		db_connect_prompt(e)
		return
	}
	if db_set_path(e, trimmed) {
		_ = db_open_query_buffer(e)
	}
}

db_connect :: proc(e: ^Editor) {
	db_connect_prompt(e)
}

db_open_query :: proc(e: ^Editor) {
	if !db_ensure_connected(e) {
		db_connect_prompt(e)
		return
	}
	_ = db_open_query_buffer(e)
}

db_execute :: proc(e: ^Editor) {
	if !db_ensure_connected(e) {
		return
	}
	query_buf := db_find_or_create(e, DB_QUERY_NAME)
	if query_buf == nil {
		log_message(e, "db.execute: no workspace")
		return
	}
	// Prefer focused *db-query*; otherwise use the Scratch even if another buffer is focused.
	focused := model.focused_buffer(&e.model)
	src := query_buf
	if focused != nil && focused.kind == .Scratch && focused.name == DB_QUERY_NAME {
		src = focused
	}
	sql := strings.trim_space(buffer.contents(&src.text, context.temp_allocator))
	if len(sql) == 0 {
		log_message(e, "db.execute: query buffer is empty")
		return
	}
	text, code, ok := db_run_sqlite(e, {e.db.path, "-header", "-column", sql})
	results := db_find_or_create(e, DB_RESULTS_NAME)
	if results == nil {
		return
	}
	lines := make([dynamic]string, context.temp_allocator)
	append(&lines, fmt.tprintf("-- %s", e.db.path))
	if !ok {
		append(&lines, "sqlite3 CLI unavailable (is `sqlite3` on PATH?)")
		db_fill_buffer(e, results, strings.join(lines[:], "\n", context.temp_allocator))
		notify_simple(e, "db", .Error, "db", "sqlite3 CLI unavailable")
		return
	}
	if code != 0 {
		append(&lines, fmt.tprintf("error (exit %d)", code))
	}
	body := strings.trim_right_space(text)
	if len(body) == 0 {
		if code == 0 {
			append(&lines, "(ok, no rows)")
		}
	} else {
		append(&lines, body)
	}
	db_fill_buffer(e, results, strings.join(lines[:], "\n", context.temp_allocator))
	workspace := model.active_workspace(&e.model)
	model.focus_buffer(workspace, results.id)
	if code == 0 {
		notify_simple(e, "db", .Info, "db", "query ok")
	} else {
		notify_simple(e, "db", .Error, "db", fmt.tprintf("exit %d", code))
	}
}

db_tables :: proc(e: ^Editor) {
	if !db_ensure_connected(e) {
		return
	}
	text, code, ok := db_run_sqlite(
		e,
		{
			e.db.path,
			"-header",
			"-column",
			"SELECT name AS table_name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name;",
		},
	)
	b := db_find_or_create(e, DB_TABLES_NAME)
	if b == nil {
		return
	}
	lines := make([dynamic]string, context.temp_allocator)
	append(&lines, fmt.tprintf("-- tables in %s", e.db.path))
	if !ok {
		append(&lines, "sqlite3 CLI unavailable (is `sqlite3` on PATH?)")
	} else if code != 0 {
		append(&lines, fmt.tprintf("error (exit %d)", code))
		if body := strings.trim_right_space(text); len(body) > 0 {
			append(&lines, body)
		}
	} else {
		body := strings.trim_right_space(text)
		if len(body) == 0 {
			append(&lines, "(no tables)")
		} else {
			append(&lines, body)
		}
	}
	db_fill_buffer(e, b, strings.join(lines[:], "\n", context.temp_allocator))
	workspace := model.active_workspace(&e.model)
	model.focus_buffer(workspace, b.id)
}

// Buffer-local Ctrl+Enter on *db-query* (avoids stealing ACP's global Ctrl+Enter).
db_buffer_key :: proc(e: ^Editor, b: ^model.Buffer, chord: input.Chord) -> bool {
	if b.kind != .Scratch || b.name != DB_QUERY_NAME {
		return false
	}
	if chord.key == input.KEY_ENTER && chord.mods == {.Ctrl} {
		db_execute(e)
		return true
	}
	return false
}
