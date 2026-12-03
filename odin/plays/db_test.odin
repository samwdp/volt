package plays

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:play"
import "libs:process"

@(private)
db_sqlite3_available :: proc() -> bool {
	_, _, ok := process.capture("sqlite3", {"-version"}, allocator = context.temp_allocator)
	return ok
}

@(private)
db_write_fixture :: proc(path: string) -> bool {
	sql := "CREATE TABLE IF NOT EXISTS items(id INTEGER PRIMARY KEY, name TEXT); DELETE FROM items; INSERT INTO items(name) VALUES('alpha'); INSERT INTO items(name) VALUES('beta');"
	_, code, ok := process.capture("sqlite3", {path, sql}, allocator = context.temp_allocator)
	return ok && code == 0
}

@(test)
play_db_package_registers_and_connect_prompt :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_package_active(t, &p, "db")
	for name in ([?]string{"db.connect", "db.open-query", "db.execute", "db.tables"}) {
		play.assert_command_real(t, &p, name)
	}

	play.run_command(&p, "db.connect")
	prompt, has := editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, has, "db.connect should open a path prompt")
	testing.expect(t, strings.contains(prompt, "SQLite"), "prompt should mention SQLite: %s", prompt)
}

@(test)
play_db_connect_execute_tables_with_fixture :: proc(t: ^testing.T) {
	if !db_sqlite3_available() {
		testing.expect(t, true, "skip: sqlite3 CLI not on PATH")
		return
	}

	root, wrote := play.fixture_tree("db_mvp", {"readme.txt"})
	testing.expect(t, wrote, "fixture tree")
	if !wrote {
		return
	}
	defer delete(root)
	defer play.remove_fixture_tree(root)

	db_path := play.fixture_path(root, "sample.db")
	defer delete(db_path)
	testing.expect(t, db_write_fixture(db_path), "create fixture .db via sqlite3")
	if !os.exists(db_path) {
		testing.expect(t, false, "fixture .db missing after create")
		return
	}

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "open project")

	editor.db_connect_ex(&p.app.editor, db_path)
	play.frames(&p, 1)

	focused := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, focused != nil && focused.name == "*db-query*", "connect should open *db-query*")
	if focused == nil {
		return
	}

	state := os.get_env("VOLT_STATE_DIR", context.temp_allocator)
	testing.expect(t, len(state) > 0, "Play should set VOLT_STATE_DIR")
	persisted, _ := filepath.join({state, "db-last-path"}, context.temp_allocator)
	data, err := os.read_entire_file(persisted, context.temp_allocator)
	testing.expect(t, err == nil, "last path should persist under state dir")
	testing.expect(t, strings.contains(string(data), "sample.db"), "persisted path should mention sample.db")

	buffer.load(&focused.text, "SELECT name FROM items ORDER BY id;")
	play.run_command(&p, "db.execute")
	play.frames(&p, 1)
	results := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, results != nil && results.name == "*db-results*", "execute should focus *db-results*")
	play.assert_buffer_contains(t, &p, "alpha")
	play.assert_buffer_contains(t, &p, "beta")

	play.run_command(&p, "db.tables")
	play.frames(&p, 1)
	tables := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, tables != nil && tables.name == "*db-tables*", "tables should focus *db-tables*")
	play.assert_buffer_contains(t, &p, "items")
}
