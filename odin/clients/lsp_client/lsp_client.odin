// Package lsp_client owns one Language Server Session over shared JSON-RPC and Process Registry.
// A Session is one server process for one root; it tracks every document the editor opened in it
// (didOpen / didChange / didSave / didClose) and keeps the latest answer per request kind.
package lsp_client

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "clients:jsonrpc"
import "libs:process"

Severity :: enum {
	None,
	Error,
	Warning,
	Information,
	Hint,
}

// Columns are in the server's position encoding (see `Session.utf8_positions`); convert with
// `to_byte_col` against the line text before using them as byte offsets.
Diagnostic :: struct {
	// Owned.
	uri:      string,
	line:     int,
	start:    int,
	end_line: int,
	end:      int,
	severity: Severity,
	// Owned.
	message:  string,
}

Completion :: struct {
	label:         string,
	insert_text:   string,
	// What the typed prefix is matched against (`filterText`, else the label).
	filter_text:   string,
	// Server relevance key (`sortText`, else the label); `completions` is sorted by it.
	sort_text:     string,
	// One-line signature or type shown next to the label (may be empty).
	detail:        string,
	// Markdown/plain docs from the server (may be empty).
	documentation: string,
	// LSP CompletionItemKind (1..=25); 0 when absent.
	kind:          int,
	// `textEdit` replace range on the request line, as server columns; `has_edit` false when absent.
	has_edit:      bool,
	edit_start:    int,
	edit_end:      int,
}

// Why a completion request was sent (LSP CompletionTriggerKind).
Completion_Trigger :: enum {
	Invoked = 1,
	Character = 2,
	Incomplete = 3,
}

// Which navigation request produced `Session.locations`.
Location_Kind :: enum {
	None,
	Definition,
	References,
	Implementation,
}

// A zero-based position in the document `uri` names. `col` is in the server's encoding.
Location :: struct {
	uri:  string,
	line: int,
	col:  int,
}

Document :: struct {
	// Owned.
	uri:         string,
	// Owned.
	language_id: string,
	// Owned. The server's copy of the text (last didOpen/didChange).
	text:        string,
	version:     int,
	// didOpen sent (it waits for the initialize answer).
	opened:      bool,
}

Session :: struct {
	registry:          ^process.Process_Registry,
	process_id:        process.Owned_Process_Id,
	rpc:               jsonrpc.Parser,
	next_id:           int,
	initialize_id:     int,
	completion_id:     int,
	hover_id:          int,
	signature_id:      int,
	definition_id:     int,
	references_id:     int,
	implementation_id: int,
	initialized:       bool,
	// Server accepted UTF-8 positions; otherwise columns are UTF-16 code units (the LSP default).
	utf8_positions:    bool,
	documents:         [dynamic]Document,
	// Every published diagnostic, across documents.
	diagnostics:       [dynamic]Diagnostic,
	diagnostics_seq:   int,
	completions:       [dynamic]Completion,
	// Bumps on every completion response (even an empty one) so callers can notice a fresh answer.
	completions_seq:   int,
	// The last answer was a partial list: typing more should ask again.
	completions_incomplete: bool,
	// Characters that open completion (from the server's completionProvider), e.g. "." and ":".
	completion_triggers: [dynamic]u8,
	// Result of the last definition/references/implementation request. `locations_seq` bumps on
	// every response (even an empty one) so callers can notice a fresh answer.
	locations:         [dynamic]Location,
	locations_kind:    Location_Kind,
	locations_seq:     int,
	hover:             string,
	// Bumps on every hover response (even empty) so the UI can wait without a blank panel.
	hover_seq:         int,
	signature:         string,
	signature_seq:     int,
	// Server errors and showMessage warnings for the editor to surface; drained by the caller.
	messages:          [dynamic]string,
	// The server's stderr plus its logMessage/showMessage text, newest last (`lsp.log`); the
	// oldest half is dropped past LOG_MAX bytes.
	log:               [dynamic]u8,
	// Requests sent with `send_generic` (rename, formatting, code actions, symbols, …) and their
	// raw response bodies once they arrive; see lsp_requests.odin.
	generic_ids:       [dynamic]int,
	responses:         [dynamic]Generic_Response,
	// `workspace/applyEdit` requests from the server, waiting for the editor.
	apply_edits:       [dynamic]Server_Apply_Edit,
	root_uri:          string,
	allocator:         runtime.Allocator,
}

// Launches `program` as an Owned Process and sends `initialize` for `root`. Documents are added
// with `open_document`; their didOpen goes out once the server answers.
start :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	root: string,
	workspace: process.Workspace_Tag,
	allocator := context.allocator,
) -> (
	session: Session,
	ok: bool,
) {
	if registry == nil {
		return {}, false
	}
	process_id := process.launch(registry, {program = program, args = args, workspace = workspace, cwd = root}) or_return
	session = {
		registry  = registry,
		process_id = process_id,
		allocator = allocator,
	}
	session.documents.allocator = allocator
	session.diagnostics.allocator = allocator
	session.completions.allocator = allocator
	session.locations.allocator = allocator
	session.messages.allocator = allocator
	session.log.allocator = allocator
	session.generic_ids.allocator = allocator
	session.responses.allocator = allocator
	session.apply_edits.allocator = allocator
	session.completion_triggers.allocator = allocator
	jsonrpc.init(&session.rpc, allocator)
	session.root_uri = path_to_uri(root, allocator)

	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"processId":null,"clientInfo":{"name":"volt"},"rootUri":`)
	jsonrpc.write_quoted(&b, session.root_uri)
	strings.write_string(&b, `,"rootPath":`)
	jsonrpc.write_quoted(&b, root)
	strings.write_string(&b, `,"workspaceFolders":[{"uri":`)
	jsonrpc.write_quoted(&b, session.root_uri)
	strings.write_string(&b, `,"name":`)
	jsonrpc.write_quoted(&b, filepath.base(root))
	strings.write_string(&b, `}],"capabilities":`)
	strings.write_string(&b, CLIENT_CAPABILITIES)
	strings.write_string(&b, `}`)
	session.initialize_id = send_request(&session, "initialize", strings.to_string(b))
	if session.initialize_id == 0 {
		destroy(&session)
		return {}, false
	}
	return session, true
}

@(private)
CLIENT_CAPABILITIES :: `{"general":{"positionEncodings":["utf-8","utf-16"]},"workspace":{"configuration":true,"workspaceFolders":true,"applyEdit":true,"workspaceEdit":{"documentChanges":true},"symbol":{}},"window":{"workDoneProgress":false},"textDocument":{"synchronization":{"didSave":true,"dynamicRegistration":false},"publishDiagnostics":{"relatedInformation":false},"completion":{"completionItem":{"snippetSupport":false}},"hover":{"contentFormat":["markdown","plaintext"]},"definition":{"linkSupport":true},"implementation":{"linkSupport":true},"references":{},"rename":{"prepareSupport":false},"formatting":{},"rangeFormatting":{},"documentSymbol":{"hierarchicalDocumentSymbolSupport":true},"codeAction":{"codeActionLiteralSupport":{"codeActionKind":{"valueSet":["","quickfix","refactor","refactor.extract","refactor.inline","refactor.rewrite","source","source.organizeImports","source.fixAll"]}},"resolveSupport":{"properties":["edit"]},"dataSupport":true}}}`

destroy :: proc(session: ^Session) {
	if session == nil {
		return
	}
	if session.registry != nil && session.process_id != 0 {
		if session.initialized {
			// Best effort: a clean exit lets servers flush caches before the Job Object reaps them.
			send_request(session, "shutdown", "null")
			send_notification(session, "exit", "null")
		}
		process.terminate(session.registry, session.process_id)
	}
	for &doc in session.documents {
		delete_document(session, &doc)
	}
	delete(session.documents)
	delete(session.log)
	clear_diagnostics(session, "")
	clear_completions(session)
	clear_locations(session)
	clear_messages(session)
	delete(session.diagnostics)
	delete(session.completions)
	delete(session.locations)
	delete(session.messages)
	destroy_generic(session)
	delete(session.completion_triggers)
	delete(session.hover, session.allocator)
	delete(session.signature, session.allocator)
	delete(session.root_uri, session.allocator)
	jsonrpc.destroy(&session.rpc)
	session^ = {}
}

running :: proc(session: ^Session) -> bool {
	return session != nil && session.registry != nil && session.process_id != 0
}

// Running and past the initialize handshake: requests may be sent.
ready :: proc(session: ^Session) -> bool {
	return running(session) && session.initialized
}

poll :: proc(session: ^Session) {
	if !running(session) {
		return
	}
	before := len(session.log)
	text, ok := process.drain_stdout(session.registry, session.process_id, context.temp_allocator, &session.log)
	if len(session.log) != before {
		trim_log(session)
	}
	if !ok || len(text) == 0 {
		return
	}
	jsonrpc.feed(&session.rpc, text)
	for {
		body, complete := jsonrpc.next(&session.rpc, context.temp_allocator)
		if !complete {
			break
		}
		handle_body(session, body)
	}
}

// --- Documents ------------------------------------------------------------------------------

has_document :: proc(session: ^Session, path: string) -> bool {
	return find_document(session, path) != nil
}

// Tracks `path` in this session with `text` as its contents. didOpen goes out now, or once the
// server has initialized. Already-open documents only sync their text.
open_document :: proc(session: ^Session, path, language_id, text: string) -> bool {
	if !running(session) {
		return false
	}
	if doc := find_document(session, path); doc != nil {
		return change_document(session, path, text)
	}
	append(
		&session.documents,
		Document {
			uri = path_to_uri(path, session.allocator),
			language_id = strings.clone(language_id if len(language_id) > 0 else "plaintext", session.allocator),
			text = strings.clone(text, session.allocator),
			version = 1,
		},
	)
	if session.initialized {
		return send_did_open(session, &session.documents[len(session.documents) - 1])
	}
	return true
}

// Full-text didChange when `text` differs from the server's copy.
change_document :: proc(session: ^Session, path, text: string) -> bool {
	doc := find_document(session, path)
	if doc == nil {
		return false
	}
	if text == doc.text {
		return true
	}
	delete(doc.text, session.allocator)
	doc.text = strings.clone(text, session.allocator)
	doc.version += 1
	if !doc.opened {
		// didOpen (sent after initialize) carries the latest text.
		return true
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, doc.uri)
	fmt.sbprintf(&b, `,"version":%d}},"contentChanges":[{{"text":`, doc.version)
	jsonrpc.write_quoted(&b, doc.text)
	strings.write_string(&b, `}]}`)
	return send_notification(session, "textDocument/didChange", strings.to_string(b))
}

save_document :: proc(session: ^Session, path: string) -> bool {
	doc := find_document(session, path)
	if doc == nil || !doc.opened {
		return false
	}
	return send_notification(session, "textDocument/didSave", text_document_params(doc.uri))
}

close_document :: proc(session: ^Session, path: string) {
	for &doc, i in session.documents {
		if !uri_matches_path(doc.uri, path) {
			continue
		}
		if doc.opened {
			send_notification(session, "textDocument/didClose", text_document_params(doc.uri))
		}
		clear_diagnostics(session, doc.uri)
		delete_document(session, &doc)
		ordered_remove(&session.documents, i)
		return
	}
}

// --- Requests -------------------------------------------------------------------------------
// Positions are zero-based line and byte column in the document's current text; the session
// converts them to the server's encoding.

request_completion :: proc(
	session: ^Session,
	path: string,
	line, byte_col: int,
	trigger := Completion_Trigger.Invoked,
	trigger_char: u8 = 0,
) -> bool {
	params, ok := position_params(session, path, line, byte_col)
	if !ok {
		return false
	}
	// The previous list stays readable until the answer replaces it (an open overlay indexes it).
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, params[:len(params) - 1])
	if trigger == .Character && trigger_char != 0 {
		strings.write_string(&b, `,"context":{"triggerKind":2,"triggerCharacter":`)
		jsonrpc.write_quoted(&b, string([]u8{trigger_char}))
		strings.write_string(&b, `}}`)
	} else {
		fmt.sbprintf(&b, `,"context":{{"triggerKind":%d}}}}`, int(trigger))
	}
	session.completion_id = send_request(session, "textDocument/completion", strings.to_string(b))
	return session.completion_id != 0
}

// Whether `c` is one of the server's completion trigger characters.
is_completion_trigger :: proc(session: ^Session, c: u8) -> bool {
	if session == nil {
		return false
	}
	for t in session.completion_triggers {
		if t == c {
			return true
		}
	}
	return false
}

request_hover :: proc(session: ^Session, path: string, line, byte_col: int) -> bool {
	params, ok := position_params(session, path, line, byte_col)
	if !ok {
		return false
	}
	delete(session.hover, session.allocator)
	session.hover = ""
	session.hover_id = send_request(session, "textDocument/hover", params)
	return session.hover_id != 0
}

request_signature_help :: proc(session: ^Session, path: string, line, byte_col: int) -> bool {
	params, ok := position_params(session, path, line, byte_col)
	if !ok {
		return false
	}
	delete(session.signature, session.allocator)
	session.signature = ""
	session.signature_id = send_request(session, "textDocument/signatureHelp", params)
	return session.signature_id != 0
}

// Sends definition / references / implementation. The answer lands in `locations` (with
// `locations_kind == kind`) and bumps `locations_seq`.
request_locations :: proc(session: ^Session, kind: Location_Kind, path: string, line, byte_col: int) -> bool {
	params, ok := position_params(session, path, line, byte_col)
	if !ok {
		return false
	}
	clear_locations(session)
	session.locations_kind = .None
	method: string
	switch kind {
	case .Definition:
		method = "textDocument/definition"
	case .References:
		method = "textDocument/references"
		params = strings.concatenate(
			{params[:len(params) - 1], `,"context":{"includeDeclaration":true}}`},
			context.temp_allocator,
		)
	case .Implementation:
		method = "textDocument/implementation"
	case .None:
		return false
	}
	id := send_request(session, method, params)
	switch kind {
	case .Definition:
		session.definition_id = id
	case .References:
		session.references_id = id
	case .Implementation:
		session.implementation_id = id
	case .None:
	}
	return id != 0
}

// --- Positions ------------------------------------------------------------------------------

// Server column (in this session's encoding) on `line_text` as a byte offset into it.
to_byte_col :: proc(session: ^Session, line_text: string, col: int) -> int {
	if session != nil && session.utf8_positions {
		return clamp(col, 0, len(line_text))
	}
	return utf16_to_byte(line_text, col)
}

// Byte offset on `line_text` as a column in this session's encoding.
from_byte_col :: proc(session: ^Session, line_text: string, byte_col: int) -> int {
	if session != nil && session.utf8_positions {
		return clamp(byte_col, 0, len(line_text))
	}
	return byte_to_utf16(line_text, byte_col)
}

utf16_to_byte :: proc(line: string, col: int) -> int {
	units := 0
	for r, i in line {
		if units >= col {
			return i
		}
		units += 2 if r > 0xFFFF else 1
	}
	return len(line)
}

byte_to_utf16 :: proc(line: string, byte_col: int) -> int {
	limit := clamp(byte_col, 0, len(line))
	units := 0
	for r, i in line {
		if i >= limit {
			break
		}
		units += 2 if r > 0xFFFF else 1
	}
	return units
}

// --- URIs -----------------------------------------------------------------------------------

// Filesystem path a `file://` URI names (percent-escapes decoded). Caller owns the result.
uri_to_path :: proc(uri: string, allocator := context.allocator) -> string {
	rest := uri
	if strings.has_prefix(rest, "file://") {
		rest = rest[len("file://"):]
	}
	b := strings.builder_make(allocator)
	for i := 0; i < len(rest); i += 1 {
		if rest[i] == '%' && i + 2 < len(rest) && hex_value(rest[i + 1]) >= 0 && hex_value(rest[i + 2]) >= 0 {
			strings.write_byte(&b, u8(hex_value(rest[i + 1]) * 16 + hex_value(rest[i + 2])))
			i += 2
			continue
		}
		strings.write_byte(&b, rest[i])
	}
	decoded := strings.to_string(b)
	// `/C:/x` → `C:/x` (checked after decoding: servers send `/c%3A/x`).
	if len(decoded) >= 3 && decoded[0] == '/' && decoded[2] == ':' {
		trimmed := strings.clone(decoded[1:], allocator)
		delete(decoded, allocator)
		return trimmed
	}
	return decoded
}

// `file:///` URI for an absolute path; reserved bytes are percent-encoded.
path_to_uri :: proc(path: string, allocator := context.allocator) -> string {
	hex := "0123456789ABCDEF"
	b := strings.builder_make(allocator)
	strings.write_string(&b, "file://")
	if !strings.has_prefix(path, "/") {
		strings.write_byte(&b, '/')
	}
	for i in 0 ..< len(path) {
		c := path[i]
		switch c {
		case '\\':
			strings.write_byte(&b, '/')
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '.', '_', '~', '/', ':':
			strings.write_byte(&b, c)
		case:
			strings.write_byte(&b, '%')
			strings.write_byte(&b, hex[c >> 4])
			strings.write_byte(&b, hex[c & 0xf])
		}
	}
	return strings.to_string(b)
}

// Whether `uri` names `path` (case-insensitive drive/letters on Windows, either slash).
uri_matches_path :: proc(uri, path: string) -> bool {
	decoded := uri_to_path(uri, context.temp_allocator)
	return paths_equal(decoded, path)
}

paths_equal :: proc(a, b: string) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i in 0 ..< len(a) {
		x, y := a[i], b[i]
		if x == '\\' {x = '/'}
		if y == '\\' {y = '/'}
		when ODIN_OS == .Windows {
			if x >= 'A' && x <= 'Z' {x += 32}
			if y >= 'A' && y <= 'Z' {y += 32}
		}
		if x != y {
			return false
		}
	}
	return true
}

// --- Internals ------------------------------------------------------------------------------

@(private)
find_document :: proc(session: ^Session, path: string) -> ^Document {
	if session == nil {
		return nil
	}
	for &doc in session.documents {
		if uri_matches_path(doc.uri, path) {
			return &doc
		}
	}
	return nil
}

@(private)
delete_document :: proc(session: ^Session, doc: ^Document) {
	delete(doc.uri, session.allocator)
	delete(doc.language_id, session.allocator)
	delete(doc.text, session.allocator)
	doc^ = {}
}

@(private)
text_document_params :: proc(uri: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, uri)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

@(private)
send_did_open :: proc(session: ^Session, doc: ^Document) -> bool {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, doc.uri)
	strings.write_string(&b, `,"languageId":`)
	jsonrpc.write_quoted(&b, doc.language_id)
	fmt.sbprintf(&b, `,"version":%d,"text":`, doc.version)
	jsonrpc.write_quoted(&b, doc.text)
	strings.write_string(&b, `}}`)
	doc.opened = send_notification(session, "textDocument/didOpen", strings.to_string(b))
	return doc.opened
}

// `{"textDocument":{"uri":…},"position":{…}}` for a request against an open document.
@(private)
position_params :: proc(session: ^Session, path: string, line, byte_col: int) -> (string, bool) {
	// Requests before the initialize answer break the protocol (rust-analyzer exits on them).
	if !running(session) || !session.initialized {
		return "", false
	}
	doc := find_document(session, path)
	if doc == nil {
		return "", false
	}
	col := from_byte_col(session, line_of(doc.text, line), byte_col)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, doc.uri)
	fmt.sbprintf(&b, `}},"position":{{"line":%d,"character":%d}}}}`, line, col)
	return strings.to_string(b), true
}

// Zero-based `line` of `text` without its terminator ("" past the end).
@(private)
line_of :: proc(text: string, line: int) -> string {
	rest := text
	for _ in 0 ..< line {
		nl := strings.index_byte(rest, '\n')
		if nl < 0 {
			return ""
		}
		rest = rest[nl + 1:]
	}
	if nl := strings.index_byte(rest, '\n'); nl >= 0 {
		rest = rest[:nl]
	}
	return strings.trim_right(rest, "\r")
}

@(private)
hex_value :: proc(c: u8) -> int {
	switch c {
	case '0' ..= '9':
		return int(c - '0')
	case 'a' ..= 'f':
		return int(c - 'a') + 10
	case 'A' ..= 'F':
		return int(c - 'A') + 10
	}
	return -1
}

@(private)
send_request :: proc(session: ^Session, method, params: string) -> int {
	session.next_id += 1
	message := jsonrpc.request(session.next_id, method, params, context.temp_allocator)
	if !process.write(session.registry, session.process_id, message) {
		return 0
	}
	return session.next_id
}

@(private)
send_notification :: proc(session: ^Session, method, params: string) -> bool {
	message := jsonrpc.notification(method, params, context.temp_allocator)
	return process.write(session.registry, session.process_id, message)
}

@(private)
handle_body :: proc(session: ^Session, body: string) {
	value, decoded := jsonrpc.decode(body, context.temp_allocator)
	if !decoded {
		return
	}
	defer jsonrpc.destroy_value(value, context.temp_allocator)

	root, is_object := value.(json.Object)
	if !is_object {
		return
	}
	if method := json_string(value, "method"); len(method) > 0 {
		if id, has_id := root["id"]; has_id {
			answer_server_request(session, method, id, value)
		} else {
			handle_notification(session, method, value)
		}
		return
	}

	id := json_int(value, "id")
	if id == 0 {
		return
	}
	if _, failed := root["error"]; failed {
		code := json_int(value, "error", "code")
		// RequestCancelled / ContentModified are routine; anything else is worth surfacing.
		if code != -32800 && code != -32801 {
			message := json_string(value, "error", "message")
			push_message(session, fmt.tprintf("lsp: request failed (%d) %s", code, message))
		}
	}
	switch id {
	case session.initialize_id:
		on_initialized(session, value)
	case session.completion_id:
		read_completions(session, value)
	case session.definition_id:
		read_locations(session, value, .Definition)
	case session.references_id:
		read_locations(session, value, .References)
	case session.implementation_id:
		read_locations(session, value, .Implementation)
	case session.hover_id:
		read_hover(session, value)
	case session.signature_id:
		read_signature_help(session, value)
	case:
		store_generic_response(session, id, body)
	}
}

@(private)
on_initialized :: proc(session: ^Session, value: json.Value) {
	if _, err := json.match(value, "result"); err != nil {
		push_message(session, "lsp: server failed to initialize")
		return
	}
	session.initialized = true
	session.utf8_positions = json_string(value, "result", "capabilities", "positionEncoding") == "utf-8"
	if triggers, err := json.match(value, "result", "capabilities", "completionProvider", "triggerCharacters"); err == nil {
		if arr, is_array := triggers.(json.Array); is_array {
			for t in arr {
				if str, is_string := t.(json.String); is_string && len(str) == 1 {
					append(&session.completion_triggers, str[0])
				}
			}
		}
	}
	send_notification(session, "initialized", `{}`)
	for &doc in session.documents {
		if !doc.opened {
			send_did_open(session, &doc)
		}
	}
}

// Server→client requests must be answered or some servers stall (rust-analyzer waits on
// workspace/configuration). Configuration gets one null per item; everything else gets null.
@(private)
answer_server_request :: proc(session: ^Session, method: string, id: json.Value, value: json.Value) {
	id_json: string
	#partial switch v in id {
	case json.Integer:
		id_json = fmt.tprintf("%d", v)
	case json.Float:
		id_json = fmt.tprintf("%d", i64(v))
	case json.String:
		id_json = jsonrpc.quote(string(v), context.temp_allocator)
	case:
		id_json = "null"
	}
	if method == "workspace/applyEdit" {
		// The editor applies it next frame and answers then.
		queue_apply_edit(session, id_json, value)
		return
	}
	result := "null"
	if method == "workspace/configuration" {
		count := 0
		if items, err := json.match(value, "params", "items"); err == nil {
			if arr, ok := items.(json.Array); ok {
				count = len(arr)
			}
		}
		b := strings.builder_make(context.temp_allocator)
		strings.write_byte(&b, '[')
		for i in 0 ..< count {
			if i > 0 {
				strings.write_byte(&b, ',')
			}
			strings.write_string(&b, "null")
		}
		strings.write_byte(&b, ']')
		result = strings.to_string(b)
	} else if method == "workspace/workspaceFolders" {
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, `[{"uri":`)
		jsonrpc.write_quoted(&b, session.root_uri)
		strings.write_string(&b, `,"name":"root"}]`)
		result = strings.to_string(b)
	}
	process.write(session.registry, session.process_id, jsonrpc.response(id_json, result, context.temp_allocator))
}

@(private)
handle_notification :: proc(session: ^Session, method: string, value: json.Value) {
	switch method {
	case "textDocument/publishDiagnostics":
		read_diagnostics(session, value)
	case "window/showMessage":
		// 1 Error, 2 Warning; info/log chatter stays out of the editor log.
		if kind := json_int(value, "params", "type"); kind == 1 || kind == 2 {
			push_message(session, fmt.tprintf("lsp: %s", json_string(value, "params", "message")))
		}
		append_log(session, json_string(value, "params", "message"))
	case "window/logMessage":
		append_log(session, json_string(value, "params", "message"))
	}
}

LOG_MAX :: 256 * 1024

@(private)
append_log :: proc(session: ^Session, text: string) {
	if len(text) == 0 {
		return
	}
	append(&session.log, ..transmute([]u8)text)
	if text[len(text) - 1] != '\n' {
		append(&session.log, '\n')
	}
	trim_log(session)
}

@(private)
trim_log :: proc(session: ^Session) {
	if len(session.log) <= LOG_MAX {
		return
	}
	drop := len(session.log) - LOG_MAX / 2
	copy(session.log[:], session.log[drop:])
	resize(&session.log, len(session.log) - drop)
}

// The server's log text (stderr and log/show messages); valid until the next poll.
log_text :: proc(session: ^Session) -> string {
	return string(session.log[:])
}

@(private)
push_message :: proc(session: ^Session, text: string) {
	append(&session.messages, strings.clone(text, session.allocator))
}

// Hands queued server messages to the caller, who logs them; the session forgets them.
take_messages :: proc(session: ^Session, out: ^[dynamic]string) {
	for msg in session.messages {
		append(out, strings.clone(msg, context.temp_allocator))
	}
	clear_messages(session)
}

@(private)
clear_messages :: proc(session: ^Session) {
	for msg in session.messages {
		delete(msg, session.allocator)
	}
	clear(&session.messages)
}

@(private)
read_diagnostics :: proc(session: ^Session, root: json.Value) {
	uri := json_string(root, "params", "uri")
	clear_diagnostics(session, uri)
	session.diagnostics_seq += 1
	value, err := json.match(root, "params", "diagnostics")
	if err != nil {
		return
	}
	items, is_array := value.(json.Array)
	if !is_array {
		return
	}
	for item in items {
		severity := json_int(item, "severity")
		append(
			&session.diagnostics,
			Diagnostic {
				uri = strings.clone(uri, session.allocator),
				line = json_int(item, "range", "start", "line"),
				start = json_int(item, "range", "start", "character"),
				end_line = json_int(item, "range", "end", "line"),
				end = json_int(item, "range", "end", "character"),
				severity = Severity(severity) if severity >= 1 && severity <= 4 else .Error,
				message = strings.clone(json_string(item, "message"), session.allocator),
			},
		)
	}
}

// Reads a Location, Location[] or LocationLink[] result (or null) into `locations`.
@(private)
read_locations :: proc(session: ^Session, root: json.Value, kind: Location_Kind) {
	clear_locations(session)
	session.locations_kind = kind
	session.locations_seq += 1
	value, err := json.match(root, "result")
	if err != nil {
		return
	}
	#partial switch result in value {
	case json.Array:
		for item in result {
			append_location(session, item)
		}
	case json.Object:
		append_location(session, value)
	}
}

@(private)
append_location :: proc(session: ^Session, item: json.Value) {
	uri := json_string(item, "uri")
	line := json_int(item, "range", "start", "line")
	col := json_int(item, "range", "start", "character")
	if len(uri) == 0 {
		// LocationLink
		uri = json_string(item, "targetUri")
		line = json_int(item, "targetSelectionRange", "start", "line")
		col = json_int(item, "targetSelectionRange", "start", "character")
	}
	if len(uri) == 0 {
		return
	}
	append(&session.locations, Location{uri = strings.clone(uri, session.allocator), line = line, col = col})
}

@(private)
clear_locations :: proc(session: ^Session) {
	for item in session.locations {
		delete(item.uri, session.allocator)
	}
	clear(&session.locations)
}

@(private)
read_completions :: proc(session: ^Session, root: json.Value) {
	clear_completions(session)
	session.completions_seq += 1
	session.completions_incomplete = false
	value, err := json.match(root, "result")
	if err != nil {
		return
	}
	items: json.Array
	#partial switch result in value {
	case json.Array:
		items = result
	case json.Object:
		// CompletionList: { isIncomplete, items: [...] } — what OLS / rust-analyzer send.
		if incomplete, inc_err := json.match(value, "isIncomplete"); inc_err == nil {
			if flag, is_bool := incomplete.(json.Boolean); is_bool {
				session.completions_incomplete = bool(flag)
			}
		}
		listed, list_err := json.match(value, "items")
		if list_err != nil {
			return
		}
		arr, is_array := listed.(json.Array)
		if !is_array {
			return
		}
		items = arr
	case:
		return
	}
	for item in items {
		label := json_string(item, "label")
		if len(label) == 0 {
			continue
		}
		edit_text := json_string(item, "textEdit", "newText")
		has_edit := false
		edit_start, edit_end := 0, 0
		if len(edit_text) > 0 {
			// TextEdit has `range`; InsertReplaceEdit has `insert` / `replace`.
			range_key := "range"
			if _, range_err := json.match(item, "textEdit", "range"); range_err != nil {
				range_key = "replace"
			}
			if json_int(item, "textEdit", range_key, "start", "line") == json_int(item, "textEdit", range_key, "end", "line") {
				has_edit = true
				edit_start = json_int(item, "textEdit", range_key, "start", "character")
				edit_end = json_int(item, "textEdit", range_key, "end", "character")
			}
		}
		insert_text := edit_text
		if len(insert_text) == 0 {
			insert_text = json_string(item, "insertText")
		}
		if len(insert_text) == 0 {
			insert_text = label
		}
		filter := json_string(item, "filterText")
		sort_key := json_string(item, "sortText")
		docs := completion_documentation(item, context.temp_allocator)
		append(
			&session.completions,
			Completion {
				label = strings.clone(label, session.allocator),
				insert_text = strings.clone(insert_text, session.allocator),
				filter_text = strings.clone(filter if len(filter) > 0 else label, session.allocator),
				sort_text = strings.clone(sort_key if len(sort_key) > 0 else label, session.allocator),
				detail = strings.clone(first_line(json_string(item, "detail")), session.allocator),
				documentation = strings.clone(docs, session.allocator),
				kind = json_int(item, "kind"),
				has_edit = has_edit,
				edit_start = edit_start,
				edit_end = edit_end,
			},
		)
	}
	slice.stable_sort_by(session.completions[:], proc(a, b: Completion) -> bool {
		return a.sort_text < b.sort_text
	})
}

@(private)
first_line :: proc(s: string) -> string {
	if nl := strings.index_byte(s, '\n'); nl >= 0 {
		return s[:nl]
	}
	return s
}

// Hover contents may be MarkupContent, a MarkedString, or MarkedString[].
@(private)
read_hover :: proc(session: ^Session, root: json.Value) {
	delete(session.hover, session.allocator)
	session.hover = ""
	session.hover_seq += 1
	contents, err := json.match(root, "result", "contents")
	if err != nil {
		return
	}
	text := strings.trim_space(hover_contents_text(contents, context.temp_allocator))
	if len(text) > 0 {
		session.hover = strings.clone(text, session.allocator)
	}
}

@(private)
read_signature_help :: proc(session: ^Session, root: json.Value) {
	delete(session.signature, session.allocator)
	session.signature = ""
	session.signature_seq += 1
	result, err := json.match(root, "result")
	if err != nil {
		return
	}
	sigs, sig_err := json.match(result, "signatures")
	if sig_err != nil {
		return
	}
	arr, is_array := sigs.(json.Array)
	if !is_array || len(arr) == 0 {
		return
	}
	active := json_int(result, "activeSignature")
	if active < 0 || active >= len(arr) {
		active = 0
	}
	label := json_string(arr[active], "label")
	docs := json_string(arr[active], "documentation")
	if len(docs) == 0 {
		docs = json_string(arr[active], "documentation", "value")
	}
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, label)
	if len(docs) > 0 {
		strings.write_string(&sb, "\n\n")
		strings.write_string(&sb, docs)
	}
	text := strings.trim_space(strings.to_string(sb))
	if len(text) > 0 {
		session.signature = strings.clone(text, session.allocator)
	}
}

@(private)
hover_contents_text :: proc(contents: json.Value, allocator := context.allocator) -> string {
	#partial switch c in contents {
	case json.String:
		return strings.clone(string(c), allocator)
	case json.Object:
		return strings.clone(json_string(contents, "value"), allocator)
	case json.Array:
		parts := make([dynamic]string, 0, len(c), context.temp_allocator)
		for item in c {
			part := hover_contents_text(item, context.temp_allocator)
			if len(part) > 0 {
				append(&parts, part)
			}
		}
		return strings.join(parts[:], "\n\n", allocator)
	}
	return ""
}

@(private)
json_string :: proc(root: json.Value, keys: ..string) -> string {
	args := make([]json.Match_Key_Variant, len(keys), context.temp_allocator)
	for key, i in keys {
		args[i] = key
	}
	value, err := json.match(root, ..args)
	if err != nil {
		return ""
	}
	text, ok := value.(json.String)
	if !ok {
		return ""
	}
	return string(text)
}

@(private)
json_int :: proc(root: json.Value, keys: ..string) -> int {
	args := make([]json.Match_Key_Variant, len(keys), context.temp_allocator)
	for key, i in keys {
		args[i] = key
	}
	value, err := json.match(root, ..args)
	if err != nil {
		return 0
	}
	#partial switch number in value {
	case json.Integer:
		return int(number)
	case json.Float:
		return int(number)
	}
	return 0
}

// Drops diagnostics for `uri`, or every diagnostic when `uri` is empty.
@(private)
clear_diagnostics :: proc(session: ^Session, uri: string) {
	for i := len(session.diagnostics) - 1; i >= 0; i -= 1 {
		item := session.diagnostics[i]
		if len(uri) > 0 && item.uri != uri {
			continue
		}
		delete(item.uri, session.allocator)
		delete(item.message, session.allocator)
		ordered_remove(&session.diagnostics, i)
	}
}

@(private)
completion_documentation :: proc(item: json.Value, allocator := context.allocator) -> string {
	// documentation?: string | MarkupContent
	if text := json_string(item, "documentation"); len(text) > 0 {
		return text
	}
	if text := json_string(item, "documentation", "value"); len(text) > 0 {
		return text
	}
	return ""
}

@(private)
clear_completions :: proc(session: ^Session) {
	for item in session.completions {
		delete(item.label, session.allocator)
		delete(item.insert_text, session.allocator)
		delete(item.filter_text, session.allocator)
		delete(item.sort_text, session.allocator)
		delete(item.detail, session.allocator)
		delete(item.documentation, session.allocator)
	}
	clear(&session.completions)
}
