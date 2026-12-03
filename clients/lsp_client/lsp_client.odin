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
import "core:time"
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
	// Owned raw CompletionItem JSON when resolve may fill docs/edits; empty if unused.
	raw:           string,
}

// One `workspace/configuration` section this session answers with (owned JSON object text).
Workspace_Config :: struct {
	section: string,
	json:    string,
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
	// Bumps on every pull-diagnostic request for this document; stale answers are dropped.
	diag_pull_seq: int,
	// Needs a pull after didChange; drained by `flush_scheduled_diagnostics` (debounced).
	diag_dirty: bool,
}

// Dynamic `textDocument/diagnostic` registration from `client/registerCapability` (Roslyn).
Diagnostic_Registration :: struct {
	// Owned. Registration id from the server.
	id:         string,
	// Owned. Optional provider identifier sent back on pull; empty omits the field.
	identifier: string,
}

// One in-flight `textDocument/diagnostic` request belonging to a pull group.
Pending_Diag_Request :: struct {
	request_id: int,
	seq:        int,
	// Owned. Document uri the answer updates.
	uri:        string,
}

// Merges answers from every registered diagnostic provider for one document pull.
Diagnostic_Pull_Group :: struct {
	seq:       int,
	// Owned.
	uri:       string,
	remaining: int,
	items:     [dynamic]Diagnostic,
	// True when any provider returned a full report (not `kind: unchanged`).
	replaced:  bool,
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
	// `textDocumentSync.change == 2` (Incremental). Otherwise didChange sends full text only.
	incremental_sync:  bool,
	// `textDocumentSync.save.includeText` — didSave must carry the saved content (LSP 3.17).
	save_include_text: bool,
	// From initialize capabilities (true / options object both count as supported).
	document_formatting:       bool,
	document_range_formatting: bool,
	documents:         [dynamic]Document,
	// Dynamic pull-diagnostic providers (Roslyn); empty means push-only / not registered yet.
	diagnostic_registrations: [dynamic]Diagnostic_Registration,
	// Set by registerCapability / diagnostic/refresh / projectInitializationComplete.
	diagnostic_refresh_requested: bool,
	// Unix-ms deadline for debounced dirty-doc pulls; 0 when idle.
	diag_pull_due_ms: i64,
	pending_diag_requests: [dynamic]Pending_Diag_Request,
	pending_diag_groups:   [dynamic]Diagnostic_Pull_Group,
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
	// Active `$/progress` tracks keyed by token (begin/report until end).
	progress_tracks:   [dynamic]Progress_Track,
	// Queued work-done progress updates for the editor toast stack; drained by the caller.
	progress_notifications: [dynamic]Progress_Notification,
	// The server's stderr plus its logMessage/showMessage text, newest last (`lsp.log`); the
	// oldest half is dropped past LOG_MAX bytes.
	log:               [dynamic]u8,
	// Requests sent with `send_generic` (rename, formatting, code actions, symbols, …) and their
	// raw response bodies once they arrive; see lsp_requests.odin.
	generic_ids:       [dynamic]int,
	responses:         [dynamic]Generic_Response,
	// `workspace/applyEdit` requests from the server, waiting for the editor.
	apply_edits:       [dynamic]Server_Apply_Edit,
	// Sections answered on `workspace/configuration` (clangd fallback still applies when empty).
	workspace_configs: [dynamic]Workspace_Config,
	// External / showDocument / inline completion (see lsp_external.odin).
	external_id:       int,
	external_uri:      string,
	external_source:   string,
	external_ready:    bool,
	show_documents:    [dynamic]Show_Document,
	inline_completion_id:      int,
	inline_completion_text:    string,
	inline_completion_command: string,
	inline_completion_ready:   bool,
	completion_resolve_id:     int,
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
	init_options := "",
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
	session.diagnostic_registrations.allocator = allocator
	session.pending_diag_requests.allocator = allocator
	session.pending_diag_groups.allocator = allocator
	session.diagnostics.allocator = allocator
	session.completions.allocator = allocator
	session.locations.allocator = allocator
	session.messages.allocator = allocator
	session.progress_tracks.allocator = allocator
	session.progress_notifications.allocator = allocator
	session.log.allocator = allocator
	session.generic_ids.allocator = allocator
	session.responses.allocator = allocator
	session.apply_edits.allocator = allocator
	session.completion_triggers.allocator = allocator
	session.workspace_configs.allocator = allocator
	session.show_documents.allocator = allocator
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
	if len(init_options) > 0 {
		strings.write_string(&b, `,"initializationOptions":`)
		strings.write_string(&b, init_options)
	}
	strings.write_string(&b, `}`)
	session.initialize_id = send_request(&session, "initialize", strings.to_string(b))
	if session.initialize_id == 0 {
		destroy(&session)
		return {}, false
	}
	return session, true
}

@(private)
// Advertises pull diagnostics, snippets, resolve, watched-files (static only — Volt pushes
// changes itself), showDocument, and inlineCompletion. `didChangeWatchedFiles.dynamicRegistration`
// stays false on purpose: claiming it without installing watchers made Roslyn skip its own.
CLIENT_CAPABILITIES :: `{"general":{"positionEncodings":["utf-8","utf-16"]},"workspace":{"configuration":true,"workspaceFolders":true,"applyEdit":true,"workspaceEdit":{"documentChanges":true},"symbol":{},"didChangeWatchedFiles":{"dynamicRegistration":false,"relativePatternSupport":true}},"window":{"workDoneProgress":true,"showDocument":{"support":true}},"textDocument":{"synchronization":{"didSave":true,"dynamicRegistration":false},"publishDiagnostics":{"relatedInformation":false},"diagnostic":{"dynamicRegistration":true,"relatedDocumentSupport":false},"completion":{"completionItem":{"snippetSupport":true,"documentationFormat":["markdown","plaintext"],"resolveSupport":{"properties":["documentation","detail","additionalTextEdits"]}}},"inlineCompletion":{"dynamicRegistration":false},"hover":{"contentFormat":["markdown","plaintext"]},"signatureHelp":{"signatureInformation":{"documentationFormat":["markdown","plaintext"],"parameterInformation":{"labelOffsetSupport":true},"activeParameterSupport":true}},"definition":{"linkSupport":true},"implementation":{"linkSupport":true},"references":{},"rename":{"prepareSupport":false},"formatting":{},"rangeFormatting":{},"documentSymbol":{"hierarchicalDocumentSymbolSupport":true},"codeAction":{"codeActionLiteralSupport":{"codeActionKind":{"valueSet":["","quickfix","refactor","refactor.extract","refactor.inline","refactor.rewrite","source","source.organizeImports","source.fixAll"]}},"resolveSupport":{"properties":["edit"]},"dataSupport":true}}}`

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
	clear_progress_notifications(session)
	clear_progress_tracks(session)
	clear_diagnostic_registrations(session)
	clear_pending_diag_pulls(session)
	clear_workspace_configs(session)
	for item in session.show_documents {
		delete(item.url, session.allocator)
	}
	clear(&session.show_documents)
	delete(session.diagnostic_registrations)
	delete(session.pending_diag_requests)
	delete(session.pending_diag_groups)
	delete(session.diagnostics)
	delete(session.completions)
	delete(session.locations)
	delete(session.messages)
	delete(session.progress_tracks)
	delete(session.progress_notifications)
	delete(session.workspace_configs)
	delete(session.show_documents)
	destroy_generic(session)
	delete(session.completion_triggers)
	delete(session.hover, session.allocator)
	delete(session.signature, session.allocator)
	delete(session.external_uri, session.allocator)
	delete(session.external_source, session.allocator)
	delete(session.inline_completion_text, session.allocator)
	delete(session.inline_completion_command, session.allocator)
	delete(session.root_uri, session.allocator)
	jsonrpc.destroy(&session.rpc)
	session^ = {}
}

// Replaces or adds the JSON object answered for `section` on `workspace/configuration`.
set_workspace_config :: proc(session: ^Session, section, json_object: string) {
	if session == nil || len(section) == 0 {
		return
	}
	for &entry in session.workspace_configs {
		if entry.section == section {
			delete(entry.json, session.allocator)
			entry.json = strings.clone(json_object if len(json_object) > 0 else "null", session.allocator)
			return
		}
	}
	append(
		&session.workspace_configs,
		Workspace_Config {
			section = strings.clone(section, session.allocator),
			json = strings.clone(json_object if len(json_object) > 0 else "null", session.allocator),
		},
	)
}

@(private)
clear_workspace_configs :: proc(session: ^Session) {
	for entry in session.workspace_configs {
		delete(entry.section, session.allocator)
		delete(entry.json, session.allocator)
	}
	clear(&session.workspace_configs)
}

@(private)
workspace_config_json :: proc(session: ^Session, section: string) -> string {
	if len(section) == 0 {
		return ""
	}
	for entry in session.workspace_configs {
		if entry.section == section || strings.has_prefix(section, strings.concatenate({entry.section, "."}, context.temp_allocator)) {
			return entry.json
		}
	}
	return ""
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

// didChange when `text` differs from the server's copy. Full-document replace (Incremental =
// whole-range; Full = bare text) so a missed send cannot poison later edits. Send succeeds
// before local text/version advance.
change_document :: proc(session: ^Session, path, text: string) -> bool {
	doc := find_document(session, path)
	if doc == nil {
		return false
	}
	if text == doc.text {
		return true
	}
	if !doc.opened {
		// didOpen (sent after initialize) carries the latest text.
		delete(doc.text, session.allocator)
		doc.text = strings.clone(text, session.allocator)
		return true
	}
	next_version := doc.version + 1
	changes := content_change_json(session, doc.text, text)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, doc.uri)
	fmt.sbprintf(&b, `,"version":%d},"contentChanges":%s}`, next_version, changes)
	if !send_notification(session, "textDocument/didChange", strings.to_string(b)) {
		return false
	}
	delete(doc.text, session.allocator)
	doc.text = strings.clone(text, session.allocator)
	doc.version = next_version
	// Debounced pull — per-keystroke `textDocument/diagnostic` exits Roslyn on real solutions.
	schedule_document_diagnostics(session, path)
	return true
}

save_document :: proc(session: ^Session, path: string) -> bool {
	doc := find_document(session, path)
	if doc == nil || !doc.opened {
		return false
	}
	params: string
	if session.save_include_text {
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, `{"textDocument":{"uri":`)
		jsonrpc.write_quoted(&b, doc.uri)
		strings.write_string(&b, `},"text":`)
		jsonrpc.write_quoted(&b, doc.text)
		strings.write_string(&b, `}`)
		params = strings.to_string(b)
	} else {
		params = text_document_params(doc.uri)
	}
	if !send_notification(session, "textDocument/didSave", params) {
		return false
	}
	doc.diag_dirty = false
	request_document_diagnostics(session, path)
	return true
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

// Pulls `textDocument/diagnostic` for every registered provider on `path` (no-op until Roslyn
// registers pull diagnostics). Answers merge into `session.diagnostics` for that uri.
request_document_diagnostics :: proc(session: ^Session, path: string) -> bool {
	if !ready(session) || len(session.diagnostic_registrations) == 0 {
		return false
	}
	doc := find_document(session, path)
	if doc == nil || !doc.opened {
		return false
	}
	doc.diag_pull_seq += 1
	seq := doc.diag_pull_seq
	group := Diagnostic_Pull_Group {
		seq = seq,
		uri = strings.clone(doc.uri, session.allocator),
	}
	group.items.allocator = session.allocator
	append(&session.pending_diag_groups, group)
	group_index := len(session.pending_diag_groups) - 1
	for reg in session.diagnostic_registrations {
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, `{"textDocument":{"uri":`)
		jsonrpc.write_quoted(&b, doc.uri)
		strings.write_string(&b, `}`)
		if len(reg.identifier) > 0 {
			strings.write_string(&b, `,"identifier":`)
			jsonrpc.write_quoted(&b, reg.identifier)
		}
		strings.write_string(&b, `}`)
		id := send_request(session, "textDocument/diagnostic", strings.to_string(b))
		if id == 0 {
			continue
		}
		append(
			&session.pending_diag_requests,
			Pending_Diag_Request {
				request_id = id,
				seq = seq,
				uri = strings.clone(doc.uri, session.allocator),
			},
		)
		session.pending_diag_groups[group_index].remaining += 1
	}
	if session.pending_diag_groups[group_index].remaining == 0 {
		delete_diag_pull_group(session, &session.pending_diag_groups[group_index])
		ordered_remove(&session.pending_diag_groups, group_index)
		return false
	}
	return true
}

DIAG_PULL_DEBOUNCE_MS :: i64(250)

@(private)
now_ms :: proc() -> i64 {
	return time.to_unix_nanoseconds(time.now()) / 1_000_000
}

// Marks `path` dirty and (re)arms the debounce timer. No-op until pull providers exist.
schedule_document_diagnostics :: proc(session: ^Session, path: string) {
	if session == nil || len(session.diagnostic_registrations) == 0 {
		return
	}
	doc := find_document(session, path)
	if doc == nil || !doc.opened {
		return
	}
	doc.diag_dirty = true
	session.diag_pull_due_ms = now_ms() + DIAG_PULL_DEBOUNCE_MS
}

// Pulls every dirty document once the debounce deadline passes.
flush_scheduled_diagnostics :: proc(session: ^Session) {
	if session == nil || session.diag_pull_due_ms == 0 {
		return
	}
	if now_ms() < session.diag_pull_due_ms {
		return
	}
	session.diag_pull_due_ms = 0
	if len(session.diagnostic_registrations) == 0 {
		return
	}
	for &doc in session.documents {
		if !doc.diag_dirty || !doc.opened {
			continue
		}
		doc.diag_dirty = false
		request_document_diagnostics(session, uri_to_path(doc.uri, context.temp_allocator))
	}
}

// Drains `diagnostic_refresh_requested` and pulls every open document (after capability
// registration or Roslyn project init).
refresh_pull_diagnostics_if_needed :: proc(session: ^Session) {
	flush_scheduled_diagnostics(session)
	if session == nil || !session.diagnostic_refresh_requested {
		return
	}
	session.diagnostic_refresh_requested = false
	session.diag_pull_due_ms = 0
	if len(session.diagnostic_registrations) == 0 {
		return
	}
	for &doc in session.documents {
		doc.diag_dirty = false
		if doc.opened {
			request_document_diagnostics(session, uri_to_path(doc.uri, context.temp_allocator))
		}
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
	if doc.opened {
		request_document_diagnostics(session, uri_to_path(doc.uri, context.temp_allocator))
	}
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
		if take_pending_diag_response(session, id, value) {
			return
		}
		if handle_external_response(session, id, value) {
			return
		}
		if handle_inline_completion_response(session, id, value) {
			return
		}
		if handle_completion_resolve_response(session, id, value) {
			return
		}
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
	session.incremental_sync = text_document_sync_is_incremental(value)
	session.save_include_text = text_document_sync_save_include_text(value)
	session.document_formatting = capability_enabled(value, "result", "capabilities", "documentFormattingProvider")
	session.document_range_formatting = capability_enabled(value, "result", "capabilities", "documentRangeFormattingProvider")
	if triggers, err := json.match(value, "result", "capabilities", "completionProvider", "triggerCharacters"); err == nil {
		if arr, is_array := triggers.(json.Array); is_array {
			for t in arr {
				if str, is_string := t.(json.String); is_string && len(str) == 1 {
					append(&session.completion_triggers, str[0])
				}
			}
		}
	}
	// Static pull diagnostics (no registerCapability): seed one provider so we still pull.
	if capability_enabled(value, "result", "capabilities", "diagnosticProvider") && len(session.diagnostic_registrations) == 0 {
		identifier := json_string(value, "result", "capabilities", "diagnosticProvider", "identifier")
		append(
			&session.diagnostic_registrations,
			Diagnostic_Registration {
				id = strings.clone("static", session.allocator),
				identifier = strings.clone(identifier, session.allocator),
			},
		)
		session.diagnostic_refresh_requested = true
	}
	send_notification(session, "initialized", `{}`)
	for &doc in session.documents {
		if !doc.opened {
			send_did_open(session, &doc)
		}
	}
}

// `textDocumentSync` may be a bare kind (1 Full / 2 Incremental) or `{change: kind, ...}`.
@(private)
text_document_sync_is_incremental :: proc(value: json.Value) -> bool {
	sync, err := json.match(value, "result", "capabilities", "textDocumentSync")
	if err != nil {
		return false
	}
	#partial switch s in sync {
	case json.Integer:
		return int(s) == 2
	case json.Float:
		return int(s) == 2
	case json.Object:
		return json_int(sync, "change") == 2
	}
	return false
}

// True when `textDocumentSync.save` is `{includeText: true}` (LSP SaveOptions).
@(private)
text_document_sync_save_include_text :: proc(value: json.Value) -> bool {
	sync, err := json.match(value, "result", "capabilities", "textDocumentSync")
	if err != nil {
		return false
	}
	if _, is_object := sync.(json.Object); !is_object {
		return false
	}
	save, save_err := json.match(sync, "save")
	if save_err != nil {
		return false
	}
	if _, is_save_object := save.(json.Object); !is_save_object {
		return false
	}
	flag, flag_err := json.match(save, "includeText")
	if flag_err != nil {
		return false
	}
	included, is_bool := flag.(json.Boolean)
	return is_bool && bool(included)
}

// LSP capability flags are either `true` or an options object.
@(private)
capability_enabled :: proc(value: json.Value, path: ..string) -> bool {
	args := make([]json.Match_Key_Variant, len(path), context.temp_allocator)
	for key, i in path {
		args[i] = key
	}
	cap, err := json.match(value, ..args)
	if err != nil {
		return false
	}
	if flag, is_bool := cap.(json.Boolean); is_bool {
		return flag
	}
	if _, is_object := cap.(json.Object); is_object {
		return true
	}
	return false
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
	if method == "client/registerCapability" || method == "client/unregisterCapability" {
		apply_diagnostic_capability_registration(session, method, value)
	} else if method == "workspace/diagnostic/refresh" {
		session.diagnostic_refresh_requested = true
	} else if method == "window/showDocument" {
		queue_show_document(session, value)
		process.write(session.registry, session.process_id, jsonrpc.response(id_json, `{"success":true}`, context.temp_allocator))
		return
	}
	result := "null"
	if method == "workspace/configuration" {
		// Prefer session configs; clangd keeps a built-in fallback so bare trees still analyze.
		items_val, items_err := json.match(value, "params", "items")
		b := strings.builder_make(context.temp_allocator)
		strings.write_byte(&b, '[')
		if items_err == nil {
			if arr, ok := items_val.(json.Array); ok {
				for item, i in arr {
					if i > 0 {
						strings.write_byte(&b, ',')
					}
					section := json_string(item, "section")
					if cfg := workspace_config_json(session, section); len(cfg) > 0 {
						strings.write_string(&b, cfg)
					} else if section == "clangd" || strings.has_prefix(section, "clangd.") {
						strings.write_string(&b, `{"fallbackFlags":["-Wall"]}`)
					} else {
						strings.write_string(&b, "null")
					}
				}
			}
		}
		strings.write_byte(&b, ']')
		result = strings.to_string(b)
	} else if method == "workspace/workspaceFolders" {
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, `[{"uri":`)
		jsonrpc.write_quoted(&b, session.root_uri)
		strings.write_string(&b, `,"name":"root"}]`)
		result = strings.to_string(b)
	} else if method == "window/workDoneProgress/create" {
		// rust-analyzer (and others) create tokens before `$/progress`; ACK with null.
		result = "null"
	}
	process.write(session.registry, session.process_id, jsonrpc.response(id_json, result, context.temp_allocator))
}

@(private)
handle_notification :: proc(session: ^Session, method: string, value: json.Value) {
	switch method {
	case "textDocument/publishDiagnostics":
		read_diagnostics(session, value)
	case "workspace/projectInitializationComplete":
		// Roslyn: project system ready; pull diagnostics now that semantic analysis works.
		session.diagnostic_refresh_requested = true
	case "$/progress":
		handle_progress_notification(session, value)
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

// Hard cap so a JSX `<` dump (thousands of tags) cannot freeze the UI cloning strings.
MAX_COMPLETION_ITEMS :: 400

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
	if len(items) > MAX_COMPLETION_ITEMS {
		// Truncated client-side: treat as incomplete so typing can refresh a tighter list.
		session.completions_incomplete = true
	}
	for item in items {
		if len(session.completions) >= MAX_COMPLETION_ITEMS {
			break
		}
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
		raw := ""
		// Keep the item when the server may fill docs/edits on resolve (`data` present or docs empty).
		if _, data_err := json.match(item, "data"); data_err == nil || len(docs) == 0 {
			if data, marshal_err := json.marshal(item, allocator = context.temp_allocator); marshal_err == nil {
				raw = string(data)
			}
		}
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
				raw = strings.clone(raw, session.allocator),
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

@(private)
apply_diagnostic_capability_registration :: proc(session: ^Session, method: string, root: json.Value) {
	if method == "client/registerCapability" {
		regs, err := json.match(root, "params", "registrations")
		if err != nil {
			return
		}
		arr, is_array := regs.(json.Array)
		if !is_array {
			return
		}
		changed := false
		for item in arr {
			if json_string(item, "method") != "textDocument/diagnostic" {
				continue
			}
			id := json_string(item, "id")
			if len(id) == 0 {
				continue
			}
			identifier := json_string(item, "registerOptions", "identifier")
			// Replace an existing id (re-register) instead of duplicating.
			for &reg in session.diagnostic_registrations {
				if reg.id == id {
					delete(reg.identifier, session.allocator)
					reg.identifier = strings.clone(identifier, session.allocator)
					changed = true
					id = ""
					break
				}
			}
			if len(id) == 0 {
				continue
			}
			append(
				&session.diagnostic_registrations,
				Diagnostic_Registration {
					id = strings.clone(id, session.allocator),
					identifier = strings.clone(identifier, session.allocator),
				},
			)
			changed = true
		}
		if changed {
			session.diagnostic_refresh_requested = true
		}
		return
	}
	// Spec spelling is "unregisterations"; tolerate "unregistrations".
	unregs, err := json.match(root, "params", "unregisterations")
	if err != nil {
		unregs, err = json.match(root, "params", "unregistrations")
	}
	if err != nil {
		return
	}
	arr, is_array := unregs.(json.Array)
	if !is_array {
		return
	}
	changed := false
	for item in arr {
		id := json_string(item, "id")
		if len(id) == 0 {
			continue
		}
		for i := len(session.diagnostic_registrations) - 1; i >= 0; i -= 1 {
			if session.diagnostic_registrations[i].id != id {
				continue
			}
			delete(session.diagnostic_registrations[i].id, session.allocator)
			delete(session.diagnostic_registrations[i].identifier, session.allocator)
			ordered_remove(&session.diagnostic_registrations, i)
			changed = true
		}
	}
	if changed {
		session.diagnostic_refresh_requested = true
	}
}

@(private)
take_pending_diag_response :: proc(session: ^Session, id: int, root: json.Value) -> bool {
	pending_index := -1
	for pending, i in session.pending_diag_requests {
		if pending.request_id == id {
			pending_index = i
			break
		}
	}
	if pending_index < 0 {
		return false
	}
	pending := session.pending_diag_requests[pending_index]
	ordered_remove(&session.pending_diag_requests, pending_index)

	group_index := -1
	for group, i in session.pending_diag_groups {
		if group.seq == pending.seq && group.uri == pending.uri {
			group_index = i
			break
		}
	}
	delete(pending.uri, session.allocator)
	if group_index < 0 {
		return true
	}
	group := &session.pending_diag_groups[group_index]
	if result, err := json.match(root, "result"); err == nil {
		append_document_diagnostic_items(session, group, result)
	}
	group.remaining -= 1
	if group.remaining > 0 {
		return true
	}
	// Apply only if this pull is still the latest for the document.
	apply := false
	if doc := find_document_by_uri(session, group.uri); doc != nil && doc.diag_pull_seq == group.seq {
		apply = true
	}
	if apply {
		// `unchanged` from every provider must not wipe the last full report.
		if group.replaced || len(group.items) > 0 {
			clear_diagnostics(session, group.uri)
			session.diagnostics_seq += 1
			for item in group.items {
				append(&session.diagnostics, item)
			}
			clear(&group.items)
		}
	}
	delete_diag_pull_group(session, group)
	ordered_remove(&session.pending_diag_groups, group_index)
	return true
}

@(private)
append_document_diagnostic_items :: proc(session: ^Session, group: ^Diagnostic_Pull_Group, result: json.Value) {
	if _, is_null := result.(json.Null); is_null {
		return
	}
	kind := json_string(result, "kind")
	if kind == "unchanged" {
		return
	}
	group.replaced = true
	items_val, err := json.match(result, "items")
	if err != nil {
		return
	}
	items, is_array := items_val.(json.Array)
	if !is_array {
		return
	}
	for item in items {
		severity := json_int(item, "severity")
		append(
			&group.items,
			Diagnostic {
				uri = strings.clone(group.uri, session.allocator),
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

@(private)
find_document_by_uri :: proc(session: ^Session, uri: string) -> ^Document {
	if session == nil {
		return nil
	}
	for &doc in session.documents {
		if doc.uri == uri {
			return &doc
		}
	}
	return nil
}

@(private)
clear_diagnostic_registrations :: proc(session: ^Session) {
	for reg in session.diagnostic_registrations {
		delete(reg.id, session.allocator)
		delete(reg.identifier, session.allocator)
	}
	clear(&session.diagnostic_registrations)
}

@(private)
clear_pending_diag_pulls :: proc(session: ^Session) {
	for pending in session.pending_diag_requests {
		delete(pending.uri, session.allocator)
	}
	clear(&session.pending_diag_requests)
	for &group in session.pending_diag_groups {
		delete_diag_pull_group(session, &group)
	}
	clear(&session.pending_diag_groups)
}

@(private)
delete_diag_pull_group :: proc(session: ^Session, group: ^Diagnostic_Pull_Group) {
	delete(group.uri, session.allocator)
	for item in group.items {
		delete(item.uri, session.allocator)
		delete(item.message, session.allocator)
	}
	delete(group.items)
	group^ = {}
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
		delete(item.raw, session.allocator)
	}
	clear(&session.completions)
}

// Asks the server to fill documentation / additionalTextEdits for completions[index].
request_resolve_completion :: proc(session: ^Session, index: int) -> bool {
	if !ready(session) || index < 0 || index >= len(session.completions) {
		return false
	}
	raw := session.completions[index].raw
	if len(raw) == 0 {
		return false
	}
	session.completion_resolve_id = send_request(session, "completionItem/resolve", raw)
	return session.completion_resolve_id != 0
}

@(private)
handle_completion_resolve_response :: proc(session: ^Session, id: int, root: json.Value) -> bool {
	if id == 0 || id != session.completion_resolve_id {
		return false
	}
	session.completion_resolve_id = 0
	result, err := json.match(root, "result")
	if err != nil {
		return true
	}
	label := json_string(result, "label")
	target := -1
	for item, i in session.completions {
		if len(label) > 0 && item.label == label {
			target = i
			break
		}
		if len(item.raw) > 0 && target < 0 {
			target = i // fallback: first resolvable item if label missing
		}
	}
	if target < 0 && len(session.completions) == 1 {
		target = 0
	}
	if target < 0 {
		return true
	}
	item := &session.completions[target]
	if docs := completion_documentation(result, context.temp_allocator); len(docs) > 0 {
		delete(item.documentation, session.allocator)
		item.documentation = strings.clone(docs, session.allocator)
	}
	if detail := first_line(json_string(result, "detail")); len(detail) > 0 {
		delete(item.detail, session.allocator)
		item.detail = strings.clone(detail, session.allocator)
	}
	insert := json_string(result, "textEdit", "newText")
	if len(insert) == 0 {
		insert = json_string(result, "insertText")
	}
	if len(insert) > 0 {
		delete(item.insert_text, session.allocator)
		item.insert_text = strings.clone(insert, session.allocator)
	}
	session.completions_seq += 1
	return true
}
