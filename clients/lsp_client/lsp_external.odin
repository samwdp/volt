package lsp_client

import json "core:encoding/json"
import "core:strings"
import "clients:jsonrpc"

// Non-file document text fetched for go-to-definition into framework / generated sources.
External_Document :: struct {
	uri:    string,
	source: string,
}

// Queued `window/showDocument` HTTP(S) URL for the editor (Copilot sign-in, docs).
Show_Document :: struct {
	url: string,
}

// Ghost-text inline completion (Copilot and similar).
Inline_Completion :: struct {
	insert_text: string,
	command:     string, // optional JSON command to run on accept; may be empty
}

// Asks for document text: `workspace/textDocumentContent` first, then `csharp/metadata` for
// `csharp:/` URIs. One pending fetch at a time; answer lands in `take_external_document`.
request_external_document :: proc(session: ^Session, uri: string) -> bool {
	if !ready(session) || len(uri) == 0 {
		return false
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"textDocument":{"uri":`)
	jsonrpc.write_quoted(&b, uri)
	strings.write_string(&b, `}}`)
	params := strings.to_string(b)
	method := "workspace/textDocumentContent"
	if strings.has_prefix(uri, "csharp:/") {
		method = "csharp/metadata"
	}
	id := send_request(session, method, params)
	if id == 0 {
		return false
	}
	delete(session.external_uri, session.allocator)
	session.external_uri = strings.clone(uri, session.allocator)
	session.external_id = id
	return true
}

take_external_document :: proc(session: ^Session) -> (doc: External_Document, ok: bool) {
	if session == nil || !session.external_ready {
		return {}, false
	}
	session.external_ready = false
	doc = {
		uri    = strings.clone(session.external_uri, context.temp_allocator),
		source = strings.clone(session.external_source, context.temp_allocator),
	}
	delete(session.external_source, session.allocator)
	session.external_source = ""
	return doc, len(doc.source) > 0 || len(doc.uri) > 0
}

take_show_documents :: proc(session: ^Session, out: ^[dynamic]Show_Document) {
	if session == nil {
		return
	}
	for item in session.show_documents {
		append(out, Show_Document{url = strings.clone(item.url, context.temp_allocator)})
		delete(item.url, session.allocator)
	}
	clear(&session.show_documents)
}

request_inline_completion :: proc(session: ^Session, path: string, line, byte_col: int) -> bool {
	params, ok := position_params(session, path, line, byte_col)
	if !ok {
		return false
	}
	session.inline_completion_id = send_request(session, "textDocument/inlineCompletion", params)
	return session.inline_completion_id != 0
}

take_inline_completion :: proc(session: ^Session) -> (item: Inline_Completion, ok: bool) {
	if session == nil || !session.inline_completion_ready {
		return {}, false
	}
	session.inline_completion_ready = false
	item = {
		insert_text = strings.clone(session.inline_completion_text, context.temp_allocator),
		command     = strings.clone(session.inline_completion_command, context.temp_allocator),
	}
	delete(session.inline_completion_text, session.allocator)
	delete(session.inline_completion_command, session.allocator)
	session.inline_completion_text = ""
	session.inline_completion_command = ""
	return item, len(item.insert_text) > 0
}

// Runs the inline completion's accept command when the server provided one.
notify_inline_completion_accepted :: proc(session: ^Session, command_json: string) -> bool {
	if !ready(session) || len(command_json) == 0 {
		return false
	}
	return send_generic(session, "workspace/executeCommand", command_json) != 0
}

@(private)
handle_external_response :: proc(session: ^Session, id: int, root: json.Value) -> bool {
	if id == 0 || id != session.external_id {
		return false
	}
	session.external_id = 0
	delete(session.external_source, session.allocator)
	session.external_source = ""
	session.external_ready = true
	result, err := json.match(root, "result")
	if err != nil {
		return true
	}
	#partial switch value in result {
	case json.String:
		session.external_source = strings.clone(string(value), session.allocator)
	case json.Object:
		source := json_string(result, "source")
		if len(source) == 0 {
			source = json_string(result, "text")
		}
		session.external_source = strings.clone(source, session.allocator)
		if uri := json_string(result, "uri"); len(uri) > 0 {
			delete(session.external_uri, session.allocator)
			session.external_uri = strings.clone(uri, session.allocator)
		}
	}
	return true
}

@(private)
handle_inline_completion_response :: proc(session: ^Session, id: int, root: json.Value) -> bool {
	if id == 0 || id != session.inline_completion_id {
		return false
	}
	session.inline_completion_id = 0
	delete(session.inline_completion_text, session.allocator)
	delete(session.inline_completion_command, session.allocator)
	session.inline_completion_text = ""
	session.inline_completion_command = ""
	session.inline_completion_ready = true
	result, err := json.match(root, "result")
	if err != nil {
		return true
	}
	items_val := result
	if top, is_arr := result.(json.Array); is_arr {
		if len(top) == 0 {
			return true
		}
		items_val = top[0]
	} else if _, is_obj := result.(json.Object); is_obj {
		if items, items_err := json.match(result, "items"); items_err == nil {
			if listed, ok := items.(json.Array); ok && len(listed) > 0 {
				items_val = listed[0]
			} else {
				return true
			}
		}
	} else {
		return true
	}
	insert := json_string(items_val, "insertText")
	if len(insert) == 0 {
		insert = json_string(items_val, "text")
	}
	session.inline_completion_text = strings.clone(insert, session.allocator)
	if cmd, cmd_err := json.match(items_val, "command"); cmd_err == nil {
		if data, marshal_err := json.marshal(cmd, allocator = context.temp_allocator); marshal_err == nil {
			// wrap as executeCommand params when it is a Command object
			if json_string(cmd, "command") != "" {
				b := strings.builder_make(context.temp_allocator)
				strings.write_string(&b, `{"command":`)
				jsonrpc.write_quoted(&b, json_string(cmd, "command"))
				if args, args_err := json.match(cmd, "arguments"); args_err == nil {
					strings.write_string(&b, `,"arguments":`)
					arg_data, _ := json.marshal(args, allocator = context.temp_allocator)
					strings.write_string(&b, string(arg_data))
				}
				strings.write_byte(&b, '}')
				session.inline_completion_command = strings.clone(strings.to_string(b), session.allocator)
			} else {
				session.inline_completion_command = strings.clone(string(data), session.allocator)
			}
		}
	}
	return true
}

@(private)
queue_show_document :: proc(session: ^Session, root: json.Value) {
	uri := json_string(root, "params", "uri")
	if !(strings.has_prefix(uri, "http://") || strings.has_prefix(uri, "https://")) {
		return
	}
	append(&session.show_documents, Show_Document{url = strings.clone(uri, session.allocator)})
}
