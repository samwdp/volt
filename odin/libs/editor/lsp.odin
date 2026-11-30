package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "clients:lsp_client"
import "libs:buffer"
import "libs:model"
import "libs:process"

// Language Server Sessions: one server process per (catalog id, root, Workspace). Every File
// Buffer the catalog matches is attached as a document of its server; edits stream to the server
// as full-text didChange once per frame, so diagnostics stay current without a request.

Lsp_Server :: struct {
	// Stable handle; slots in `lsp_servers` move when servers are removed.
	serial:    int,
	// Catalog id (owned); empty for ad-hoc servers started by `start_language_server`.
	server_id: string,
	// Normalized root (owned).
	root:      string,
	workspace: model.Workspace_Id,
	session:   lsp_client.Session,
	// Toast already flipped to "ready" after initialize.
	toast_ready: bool,
}

// A File Buffer attached to a server.
Lsp_Document :: struct {
	workspace:  model.Workspace_Id,
	buffer:     model.Buffer_Id,
	server:     int,
	// `buffer.edit_gen` the server last saw.
	synced_gen: u64,
}

// A diagnostic on the focused Buffer with byte columns (converted from the server encoding).
Buffer_Diagnostic :: struct {
	line:     int,
	start:    int,
	end_line: int,
	end:      int,
	severity: lsp_client.Severity,
	message:  string,
}

// --- Lifecycle ------------------------------------------------------------------------------

// Starts a server for `root` and attaches `source_path` to it. Used by `lsp.start`, auto-start
// and Plays (with an explicit program). `cwd` empty uses the file's directory as root.
start_language_server :: proc(
	e: ^Editor,
	program: string,
	args: []string,
	source_path: string,
	cwd := "",
	server_id := "",
	language_id := "plaintext",
) -> (
	Owned_Process_Id,
	bool,
) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return 0, false
	}
	root := cwd if len(cwd) > 0 else filepath.dir(source_path)
	if existing := lsp_find_server(e, server_id, root, workspace.id); existing != nil {
		lsp_stop_server(e, existing.serial)
	}
	session, ok := lsp_client.start(
		&e.processes,
		program,
		args,
		root,
		process.Workspace_Tag(int(workspace.id)),
		e.model.allocator,
	)
	if !ok {
		return 0, false
	}
	e.lsp_next_serial += 1
	append(
		&e.lsp_servers,
		Lsp_Server {
			serial = e.lsp_next_serial,
			server_id = strings.clone(server_id, e.model.allocator),
			root = strings.clone(root, e.model.allocator),
			workspace = workspace.id,
			session = session,
		},
	)
	serial := e.lsp_next_serial
	server := &e.lsp_servers[len(e.lsp_servers) - 1]
	process_id := server.session.process_id
	label := server_id if len(server_id) > 0 else filepath.base(program)
	notify_simple(
		e,
		fmt.tprintf("lsp.%d", serial),
		.Info,
		fmt.tprintf("Starting %s", label),
		root,
		active = true,
		progress = true,
	)
	// Attach every open File Buffer this server serves (restart re-opens them all). Buffers taken
	// from another server may leave it with no documents; those servers are stopped below.
	left: [dynamic]int
	left.allocator = context.temp_allocator
	for &b in workspace.buffers {
		if b.kind != .File || len(b.path) == 0 {
			continue
		}
		lang := language_id
		if !lsp_client.paths_equal(b.path, source_path) {
			spec, found := language_server_for_path(b.path)
			if len(server_id) == 0 || !found || spec.id != server_id || !path_under(b.path, root) {
				continue
			}
			lang = spec_language_id(spec, b.path)
		}
		if previous := lsp_attach(e, server, workspace.id, &b, lang); previous != 0 {
			append(&left, previous)
		}
	}
	if model.find_file_buffer(workspace, source_path) == nil {
		// Plays may start a server for a file not open in a Buffer: send the disk text.
		if text, read_ok := read_file_text(source_path); read_ok {
			lsp_client.open_document(&server.session, source_path, language_id, text)
		}
	}
	for previous in left {
		if old := lsp_server_by_serial(e, previous); old != nil && previous != serial && len(old.session.documents) == 0 {
			lsp_stop_server(e, previous)
		}
	}
	return process_id, true
}

// Attaches `b` to `server` (one server per Buffer). Returns the serial of the server it moved
// away from, which no longer has the document open, or 0.
@(private)
lsp_attach :: proc(
	e: ^Editor,
	server: ^Lsp_Server,
	workspace: model.Workspace_Id,
	b: ^model.Buffer,
	language_id: string,
) -> (
	previous: int,
) {
	text := buffer.contents(&b.text, context.temp_allocator)
	for &doc in e.lsp_documents {
		if doc.workspace != workspace || doc.buffer != b.id {
			continue
		}
		if doc.server == server.serial {
			return 0
		}
		if old := lsp_server_by_serial(e, doc.server); old != nil {
			lsp_client.close_document(&old.session, b.path)
			previous = doc.server
		}
		doc.server = server.serial
		doc.synced_gen = b.text.edit_gen
		lsp_client.open_document(&server.session, b.path, language_id, text)
		return previous
	}
	lsp_client.open_document(&server.session, b.path, language_id, text)
	append(&e.lsp_documents, Lsp_Document{workspace = workspace, buffer = b.id, server = server.serial, synced_gen = b.text.edit_gen})
	return 0
}

// Ends one server and forgets its documents.
@(private)
lsp_stop_server :: proc(e: ^Editor, serial: int) {
	for i := len(e.lsp_documents) - 1; i >= 0; i -= 1 {
		if e.lsp_documents[i].server == serial {
			unordered_remove(&e.lsp_documents, i)
		}
	}
	for &server, i in e.lsp_servers {
		if server.serial != serial {
			continue
		}
		lsp_client.destroy(&server.session)
		delete(server.server_id, e.model.allocator)
		delete(server.root, e.model.allocator)
		ordered_remove(&e.lsp_servers, i)
		break
	}
	autocomplete_close(e)
	e.hover_visible = false
	e.hover_pending = false
}

// Ends every server of Workspace `id` (or every server when `all`).
@(private)
lsp_stop_workspace :: proc(e: ^Editor, id: model.Workspace_Id, all := false) {
	for i := len(e.lsp_servers) - 1; i >= 0; i -= 1 {
		if all || e.lsp_servers[i].workspace == id {
			lsp_stop_server(e, e.lsp_servers[i].serial)
		}
	}
}

@(private)
lsp_destroy_all :: proc(e: ^Editor) {
	lsp_stop_workspace(e, 0, all = true)
	delete(e.lsp_servers)
	delete(e.lsp_documents)
	e.lsp_servers = nil
	e.lsp_documents = nil
}

// Per frame: read server output, stream edits, drop closed Buffers and dead servers.
@(private)
lsp_poll :: proc(e: ^Editor) {
	for i := len(e.lsp_servers) - 1; i >= 0; i -= 1 {
		server := &e.lsp_servers[i]
		lsp_client.poll(&server.session)
		msgs: [dynamic]string
		msgs.allocator = context.temp_allocator
		lsp_client.take_messages(&server.session, &msgs)
		for msg in msgs {
			log_message(e, msg)
		}
		if server.session.initialized && !server.toast_ready {
			server.toast_ready = true
			label := server.server_id if len(server.server_id) > 0 else "language server"
			notify_simple(
				e,
				fmt.tprintf("lsp.%d", server.serial),
				.Success,
				fmt.tprintf("%s ready", label),
				server.root,
				active = false,
			)
		}
		if owned_process_exited(e, server.session.process_id) {
			name := server.server_id if len(server.server_id) > 0 else "language server"
			log_message(e, fmt.tprintf("lsp: %s exited; run lsp.start to restart it", name))
			notify_simple(
				e,
				fmt.tprintf("lsp.%d", server.serial),
				.Error,
				fmt.tprintf("%s exited", name),
				"Run lsp.start to restart it",
			)
			lsp_stop_server(e, server.serial)
		}
	}
	for i := len(e.lsp_documents) - 1; i >= 0; i -= 1 {
		doc := &e.lsp_documents[i]
		server := lsp_server_by_serial(e, doc.server)
		b := lsp_document_buffer(e, doc^)
		if server == nil {
			unordered_remove(&e.lsp_documents, i)
			continue
		}
		if b == nil {
			// Buffer closed. The path is gone with it, so match by what the session still tracks.
			lsp_close_orphans(e, server)
			unordered_remove(&e.lsp_documents, i)
			continue
		}
		if b.text.edit_gen != doc.synced_gen {
			lsp_client.change_document(&server.session, b.path, buffer.contents(&b.text, context.temp_allocator))
			doc.synced_gen = b.text.edit_gen
		}
	}
	lsp_handle_locations(e)
	lsp_actions_poll(e)
	autocomplete_poll(e)
	hover_poll(e)
}

// didClose for session documents no open Buffer of its Workspace still shows.
@(private)
lsp_close_orphans :: proc(e: ^Editor, server: ^Lsp_Server) {
	workspace := lsp_workspace(e, server.workspace)
	for i := len(server.session.documents) - 1; i >= 0; i -= 1 {
		path := lsp_client.uri_to_path(server.session.documents[i].uri, context.temp_allocator)
		if workspace == nil || model.find_file_buffer(workspace, path) == nil {
			lsp_client.close_document(&server.session, path)
		}
	}
}

// didSave for a File Buffer just written.
@(private)
lsp_saved :: proc(e: ^Editor, b: ^model.Buffer) {
	if server, _ := lsp_for_buffer(e, b); server != nil {
		lsp_client.save_document(&server.session, b.path)
	}
}

// --- Lookup ---------------------------------------------------------------------------------

@(private)
lsp_find_server :: proc(e: ^Editor, server_id, root: string, workspace: model.Workspace_Id) -> ^Lsp_Server {
	for &server in e.lsp_servers {
		if server.workspace == workspace && server.server_id == server_id && paths_equal(server.root, root) {
			return &server
		}
	}
	return nil
}

@(private)
lsp_server_by_serial :: proc(e: ^Editor, serial: int) -> ^Lsp_Server {
	for &server in e.lsp_servers {
		if server.serial == serial {
			return &server
		}
	}
	return nil
}

@(private)
lsp_workspace :: proc(e: ^Editor, id: model.Workspace_Id) -> ^model.Workspace {
	for &w in e.model.window.workspaces {
		if w.id == id {
			return &w
		}
	}
	return nil
}

@(private)
lsp_document_buffer :: proc(e: ^Editor, doc: Lsp_Document) -> ^model.Buffer {
	workspace := lsp_workspace(e, doc.workspace)
	if workspace == nil {
		return nil
	}
	return model.find_buffer(workspace, doc.buffer)
}

// The server `b` (in the active Workspace) is attached to.
@(private)
lsp_for_buffer :: proc(e: ^Editor, b: ^model.Buffer) -> (^Lsp_Server, ^Lsp_Document) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || b == nil {
		return nil, nil
	}
	for &doc in e.lsp_documents {
		if doc.workspace == workspace.id && doc.buffer == b.id {
			return lsp_server_by_serial(e, doc.server), &doc
		}
	}
	return nil, nil
}

// The focused File Buffer's server with the server's copy brought up to date, plus the request
// position (zero-based line, byte column). Nil when the Buffer has no server.
@(private)
lsp_focused :: proc(e: ^Editor) -> (server: ^Lsp_Server, b: ^model.Buffer, line, col: int) {
	b = model.focused_buffer(&e.model)
	if b == nil || b.kind != .File {
		return nil, b, 0, 0
	}
	doc: ^Lsp_Document
	server, doc = lsp_for_buffer(e, b)
	if server == nil || !lsp_client.ready(&server.session) {
		return nil, b, 0, 0
	}
	if b.text.edit_gen != doc.synced_gen {
		lsp_client.change_document(&server.session, b.path, buffer.contents(&b.text, context.temp_allocator))
		doc.synced_gen = b.text.edit_gen
	}
	line, col = buffer.line_col(&b.text, b.text.cursor)
	return server, b, line, col
}

// Why the focused Buffer cannot take a request: its server is still starting, or it has none.
@(private)
lsp_unavailable_message :: proc(e: ^Editor) -> string {
	if session := focused_session(e); session != nil && lsp_client.running(session) && !session.initialized {
		return LSP_STARTING
	}
	return LSP_NO_SESSION
}

// Session of the focused Buffer (nil when none): what Plays and overlays read results from.
@(private)
focused_session :: proc(e: ^Editor) -> ^lsp_client.Session {
	b := model.focused_buffer(&e.model)
	server, _ := lsp_for_buffer(e, b)
	if server == nil {
		return nil
	}
	return &server.session
}

// --- Queries for the shell and Plays --------------------------------------------------------

// Every diagnostic the focused Buffer's server published (all documents, server encoding).
diagnostics :: proc(e: ^Editor) -> []lsp_client.Diagnostic {
	if session := focused_session(e); session != nil {
		return session.diagnostics[:]
	}
	return nil
}

// Diagnostics for `b` with byte columns, appended to `out` (temp-friendly; messages are views).
buffer_diagnostics :: proc(e: ^Editor, b: ^model.Buffer, out: ^[dynamic]Buffer_Diagnostic) {
	if b == nil || b.kind != .File {
		return
	}
	server, _ := lsp_for_buffer(e, b)
	if server == nil {
		return
	}
	session := &server.session
	for d in session.diagnostics {
		if !lsp_client.uri_matches_path(d.uri, b.path) {
			continue
		}
		append(
			out,
			Buffer_Diagnostic {
				line = d.line,
				start = lsp_byte_col(session, &b.text, d.line, d.start),
				end_line = d.end_line,
				end = lsp_byte_col(session, &b.text, d.end_line, d.end),
				severity = d.severity,
				message = d.message,
			},
		)
	}
}

@(private)
lsp_byte_col :: proc(session: ^lsp_client.Session, b: ^buffer.Buffer, line, col: int) -> int {
	start := buffer.offset_of_line(b, line)
	if start < 0 {
		return col
	}
	text, ok := buffer.text_slice(b, start, buffer.line_end(b, start), context.temp_allocator)
	if !ok {
		return col
	}
	return lsp_client.to_byte_col(session, text, col)
}

request_completion :: proc(e: ^Editor) -> bool {
	server, b, line, col := lsp_focused(e)
	if server == nil {
		return false
	}
	return lsp_client.request_completion(&server.session, b.path, line, col)
}

completions :: proc(e: ^Editor) -> []lsp_client.Completion {
	if session := focused_session(e); session != nil {
		return session.completions[:]
	}
	return nil
}

accept_completion :: proc(e: ^Editor, index: int) -> bool {
	items := completions(e)
	if index < 0 || index >= len(items) {
		return false
	}
	item := items[index]
	return accept_completion_text(e, item.insert_text, item.has_edit, item.edit_start, item.edit_end)
}

// Inserts `insert_text`, replacing the word (or LSP edit range) before the cursor.
accept_completion_text :: proc(e: ^Editor, insert_text: string, has_edit: bool, edit_start, edit_end: int) -> bool {
	focused := model.focused_buffer(&e.model)
	if focused == nil || len(insert_text) == 0 {
		return false
	}
	b := &focused.text
	cursor := b.cursor
	start := word_start(b)
	end := cursor
	if has_edit {
		session := focused_session(e)
		line_start := buffer.line_start(b, cursor)
		line_text, _ := buffer.text_slice(b, line_start, buffer.line_end(b, cursor), context.temp_allocator)
		start = min(line_start + lsp_client.to_byte_col(session, line_text, edit_start), cursor)
		end = max(cursor, line_start + lsp_client.to_byte_col(session, line_text, edit_end))
	}
	own_group := !b.grouping
	if own_group {
		buffer.begin_group(b)
	}
	defer if own_group {
		buffer.end_group(b)
	}
	if end > start {
		buffer.delete_range(b, start, end) or_return
	}
	buffer.insert(b, start, insert_text) or_return
	buffer.set_cursor(b, start + len(insert_text))
	return true
}

// Requests hover at the cursor; the panel opens when the answer arrives (`hover_poll`).
request_hover :: proc(e: ^Editor) -> bool {
	return hover_request(e, show_now = false)
}

// The hover panel text: diagnostics under the cursor, then the server's hover.
hover :: proc(e: ^Editor) -> string {
	return e.hover_text
}

@(private)
read_file_text :: proc(path: string) -> (string, bool) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return "", false
	}
	return string(data), true
}

// Live Language Server Sessions across Workspaces (Plays assert one server serves many files).
lsp_server_count :: proc(e: ^Editor) -> int {
	return len(e.lsp_servers)
}
