package lsp_client

import json "core:encoding/json"
import "core:fmt"
import "core:strings"
import "clients:jsonrpc"
import "libs:process"

// Requests whose answers the editor consumes once (rename, formatting, code actions, symbols):
// `send_generic` remembers the id, the raw response body waits in `responses` until
// `take_response`, and the parsers below turn it into edits, actions or symbols.

Generic_Response :: struct {
	id:   int,
	// Owned.
	body: string,
}

// A `workspace/applyEdit` request: the editor applies `edit` and answers `id_json`.
Server_Apply_Edit :: struct {
	// Owned.
	id_json: string,
	// Owned. JSON of `params.edit`.
	edit:    string,
}

// One text replacement; positions are in the server's encoding (see `to_byte_col`).
Text_Edit :: struct {
	start_line, start_col: int,
	end_line, end_col:     int,
	new_text:              string,
}

// Edits for one document (views of the parsed JSON, valid in temp memory).
File_Edit :: struct {
	uri:   string,
	edits: [dynamic]Text_Edit,
}

Symbol :: struct {
	name:   string,
	detail: string,
	kind:   int,
	uri:    string,
	line:   int,
	col:    int,
	depth:  int,
}

Code_Action :: struct {
	title:   string,
	kind:    string,
	// JSON of the action itself (for codeAction/resolve) and of its edit / command (empty if none).
	raw:     string,
	edit:    string,
	command: string,
}

send_generic :: proc(session: ^Session, method, params: string) -> int {
	if !ready(session) {
		return 0
	}
	id := send_request(session, method, params)
	if id != 0 {
		append(&session.generic_ids, id)
	}
	return id
}

// The response body for request `id` (temp memory), once; false while it has not arrived.
take_response :: proc(session: ^Session, id: int) -> (body: string, ok: bool) {
	if session == nil {
		return "", false
	}
	for r, i in session.responses {
		if r.id == id {
			body = strings.clone(r.body, context.temp_allocator)
			delete(r.body, session.allocator)
			unordered_remove(&session.responses, i)
			return body, true
		}
	}
	return "", false
}

// Pending `workspace/applyEdit` requests, handed to the caller (temp memory).
take_apply_edits :: proc(session: ^Session, out: ^[dynamic]Server_Apply_Edit) {
	for request in session.apply_edits {
		append(out, Server_Apply_Edit{
			id_json = strings.clone(request.id_json, context.temp_allocator),
			edit = strings.clone(request.edit, context.temp_allocator),
		})
		delete(request.id_json, session.allocator)
		delete(request.edit, session.allocator)
	}
	clear(&session.apply_edits)
}

// Answers a server request with a raw JSON result.
respond_raw :: proc(session: ^Session, id_json, result_json: string) {
	process.write(session.registry, session.process_id, jsonrpc.response(id_json, result_json, context.temp_allocator))
}

// --- Request builders -----------------------------------------------------------------------

request_rename :: proc(session: ^Session, path: string, line, byte_col: int, new_name: string) -> int {
	params, ok := position_params(session, path, line, byte_col)
	if !ok {
		return 0
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, params[:len(params) - 1])
	strings.write_string(&b, `,"newName":`)
	jsonrpc.write_quoted(&b, new_name)
	strings.write_string(&b, `}`)
	return send_generic(session, "textDocument/rename", strings.to_string(b))
}

request_formatting :: proc(session: ^Session, path: string, tab_size: int, insert_spaces: bool) -> int {
	doc := find_document(session, path)
	if doc == nil {
		return 0
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, doc.uri)
	fmt.sbprintf(&b, `}},"options":{{"tabSize":%d,"insertSpaces":%v}}}}`, tab_size, insert_spaces)
	return send_generic(session, "textDocument/formatting", strings.to_string(b))
}

// Formats lines first..last (zero-based, inclusive).
request_range_formatting :: proc(session: ^Session, path: string, first, last, tab_size: int, insert_spaces: bool) -> int {
	doc := find_document(session, path)
	if doc == nil {
		return 0
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, doc.uri)
	fmt.sbprintf(
		&b,
		`}},"range":{{"start":{{"line":%d,"character":0}},"end":{{"line":%d,"character":0}}}},"options":{{"tabSize":%d,"insertSpaces":%v}}}}`,
		first,
		last + 1,
		tab_size,
		insert_spaces,
	)
	return send_generic(session, "textDocument/rangeFormatting", strings.to_string(b))
}

// Code actions at a position; `diagnostics_json` is a JSON array of the diagnostics there.
request_code_actions :: proc(session: ^Session, path: string, line, byte_col: int, diagnostics_json: string) -> int {
	doc := find_document(session, path)
	if doc == nil || !ready(session) {
		return 0
	}
	col := from_byte_col(session, line_of(doc.text, line), byte_col)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, doc.uri)
	fmt.sbprintf(
		&b,
		`}},"range":{{"start":{{"line":%d,"character":%d}},"end":{{"line":%d,"character":%d}}}},"context":{{"diagnostics":%s}}}}`,
		line,
		col,
		line,
		col,
		diagnostics_json if len(diagnostics_json) > 0 else "[]",
	)
	return send_generic(session, "textDocument/codeAction", strings.to_string(b))
}

resolve_code_action :: proc(session: ^Session, action_json: string) -> int {
	return send_generic(session, "codeAction/resolve", action_json)
}

execute_command :: proc(session: ^Session, command_json: string) -> int {
	// A Command is {title, command, arguments}; executeCommand takes {command, arguments}.
	value, ok := jsonrpc.decode(command_json, context.temp_allocator)
	if !ok {
		return 0
	}
	defer jsonrpc.destroy_value(value, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"command":`)
	jsonrpc.write_quoted(&b, json_string(value, "command"))
	if args, err := json.match(value, "arguments"); err == nil {
		data, _ := json.marshal(args, allocator = context.temp_allocator)
		strings.write_string(&b, `,"arguments":`)
		strings.write_string(&b, string(data))
	}
	strings.write_string(&b, `}`)
	return send_generic(session, "workspace/executeCommand", strings.to_string(b))
}

request_document_symbols :: proc(session: ^Session, path: string) -> int {
	doc := find_document(session, path)
	if doc == nil {
		return 0
	}
	return send_generic(session, "textDocument/documentSymbol", text_document_params(doc.uri))
}

request_workspace_symbols :: proc(session: ^Session, query: string) -> int {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"query":`)
	jsonrpc.write_quoted(&b, query)
	strings.write_string(&b, `}`)
	return send_generic(session, "workspace/symbol", strings.to_string(b))
}

// --- Parsers (results live in temp memory) -------------------------------------------------

// `result` of a response body, or false for errors / null.
response_result :: proc(body: string) -> (json.Value, bool) {
	value, ok := jsonrpc.decode(body, context.temp_allocator)
	if !ok {
		return nil, false
	}
	result, err := json.match(value, "result")
	if err != nil {
		return nil, false
	}
	if _, is_null := result.(json.Null); is_null {
		return nil, false
	}
	return result, true
}

// A WorkspaceEdit (`changes` map or `documentChanges` list) as per-document edits. File
// create/rename/delete operations are counted in `skipped`.
parse_workspace_edit :: proc(edit: json.Value) -> (files: [dynamic]File_Edit, skipped: int) {
	files.allocator = context.temp_allocator
	if changes, err := json.match(edit, "changes"); err == nil {
		if obj, ok := changes.(json.Object); ok {
			for uri, edits in obj {
				append(&files, File_Edit{uri = uri, edits = parse_text_edits(edits)})
			}
		}
	}
	if doc_changes, err := json.match(edit, "documentChanges"); err == nil {
		if arr, ok := doc_changes.(json.Array); ok {
			for change in arr {
				uri := json_string(change, "textDocument", "uri")
				if len(uri) == 0 {
					skipped += 1
					continue
				}
				edits, _ := json.match(change, "edits")
				append(&files, File_Edit{uri = uri, edits = parse_text_edits(edits)})
			}
		}
	}
	return
}

parse_text_edits :: proc(value: json.Value) -> [dynamic]Text_Edit {
	out: [dynamic]Text_Edit
	out.allocator = context.temp_allocator
	arr, ok := value.(json.Array)
	if !ok {
		return out
	}
	for item in arr {
		append(
			&out,
			Text_Edit {
				start_line = json_int(item, "range", "start", "line"),
				start_col = json_int(item, "range", "start", "character"),
				end_line = json_int(item, "range", "end", "line"),
				end_col = json_int(item, "range", "end", "character"),
				new_text = json_string(item, "newText"),
			},
		)
	}
	return out
}

// DocumentSymbol[] (nested, flattened with depth) or SymbolInformation[].
parse_symbols :: proc(result: json.Value, default_uri: string) -> [dynamic]Symbol {
	out: [dynamic]Symbol
	out.allocator = context.temp_allocator
	walk :: proc(out: ^[dynamic]Symbol, items: json.Value, uri: string, depth: int) {
		arr, ok := items.(json.Array)
		if !ok {
			return
		}
		for item in arr {
			s := Symbol {
				name   = json_string(item, "name"),
				detail = json_string(item, "detail"),
				kind   = json_int(item, "kind"),
				uri    = uri,
				depth  = depth,
			}
			if loc_uri := json_string(item, "location", "uri"); len(loc_uri) > 0 {
				s.uri = loc_uri
				s.line = json_int(item, "location", "range", "start", "line")
				s.col = json_int(item, "location", "range", "start", "character")
				if container := json_string(item, "containerName"); len(container) > 0 {
					s.detail = container
				}
			} else {
				s.line = json_int(item, "selectionRange", "start", "line")
				s.col = json_int(item, "selectionRange", "start", "character")
			}
			append(out, s)
			if children, err := json.match(item, "children"); err == nil {
				walk(out, children, uri, depth + 1)
			}
		}
	}
	walk(&out, result, default_uri, 0)
	return out
}

parse_code_actions :: proc(result: json.Value) -> [dynamic]Code_Action {
	out: [dynamic]Code_Action
	out.allocator = context.temp_allocator
	arr, ok := result.(json.Array)
	if !ok {
		return out
	}
	for item in arr {
		raw, _ := json.marshal(item, allocator = context.temp_allocator)
		action := Code_Action {
			title = json_string(item, "title"),
			kind  = json_string(item, "kind"),
			raw   = string(raw),
		}
		if edit, err := json.match(item, "edit"); err == nil {
			data, _ := json.marshal(edit, allocator = context.temp_allocator)
			action.edit = string(data)
		}
		command, cmd_err := json.match(item, "command")
		switch {
		case cmd_err == nil:
			if _, is_obj := command.(json.Object); is_obj {
				data, _ := json.marshal(command, allocator = context.temp_allocator)
				action.command = string(data)
			} else {
				// A bare Command: the item itself is {title, command, arguments}.
				action.command = string(raw)
			}
		}
		append(&out, action)
	}
	return out
}

// LSP SymbolKind as a short label.
symbol_kind_label :: proc(kind: int) -> string {
	LABELS := [?]string {
		"", "file", "module", "namespace", "package", "class", "method", "property", "field",
		"constructor", "enum", "interface", "fn", "var", "const", "string", "number", "bool",
		"array", "object", "key", "null", "enum member", "struct", "event", "operator", "type param",
	}
	return LABELS[kind] if kind >= 0 && kind < len(LABELS) else ""
}

// --- Internals ------------------------------------------------------------------------------

@(private)
store_generic_response :: proc(session: ^Session, id: int, body: string) {
	for pending, i in session.generic_ids {
		if pending == id {
			unordered_remove(&session.generic_ids, i)
			append(&session.responses, Generic_Response{id = id, body = strings.clone(body, session.allocator)})
			return
		}
	}
}

@(private)
queue_apply_edit :: proc(session: ^Session, id_json: string, value: json.Value) {
	edit, err := json.match(value, "params", "edit")
	text := "{}"
	if err == nil {
		data, _ := json.marshal(edit, allocator = context.temp_allocator)
		text = string(data)
	}
	append(&session.apply_edits, Server_Apply_Edit{
		id_json = strings.clone(id_json, session.allocator),
		edit = strings.clone(text, session.allocator),
	})
}

@(private)
destroy_generic :: proc(session: ^Session) {
	for r in session.responses {
		delete(r.body, session.allocator)
	}
	delete(session.responses)
	delete(session.generic_ids)
	for request in session.apply_edits {
		delete(request.id_json, session.allocator)
		delete(request.edit, session.allocator)
	}
	delete(session.apply_edits)
}
