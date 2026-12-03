package user

import "sdk"

// The `db` Builtin Plugin: lean SQLite client via the `sqlite3` CLI.
// Space c * (not Space d — DAP owns that). Ctrl+Enter executes only inside *db-query*.

@(private)
db_specs := [?]Command_Spec {
	{"db.connect", "Connect to a SQLite database (prompt for path)", "db_connect"},
	{"db.open-query", "Open the *db-query* Scratch buffer", "db_open_query"},
	{"db.execute", "Run the *db-query* buffer against the connected database", "db_execute"},
	{"db.tables", "List tables in the connected database", "db_tables"},
}

@(private)
db_key_bindings := [?]sdk.Key_Binding {
	kb("db.connect", .Workspace, .Normal, kc(' '), kc('c'), kc('c')),
	kb("db.open-query", .Workspace, .Normal, kc(' '), kc('c'), kc('q')),
	kb("db.execute", .Workspace, .Normal, kc(' '), kc('c'), kc('x')),
	kb("db.tables", .Workspace, .Normal, kc(' '), kc('c'), kc('t')),
}

@(private)
db_actions: [len(db_specs)]sdk.Action

@(private)
db_commands: [len(db_specs)]sdk.Command

@(private)
build_db_package :: proc "contextless" () -> sdk.Package {
	fill_commands(db_specs[:], db_commands[:], db_actions[:])
	return sdk.make_package(
		"db",
		"SQLite query Scratch via sqlite3 CLI (MVP)",
		true,
		db_commands[:],
		db_key_bindings[:],
	)
}
