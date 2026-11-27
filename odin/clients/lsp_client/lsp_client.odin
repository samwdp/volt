// Package lsp_client owns one Language Server Session over shared JSON-RPC and Process Registry.
package lsp_client

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "clients:jsonrpc"
import "libs:process"

Diagnostic :: struct {
	line:      int,
	start:     int,
	end:       int,
	message:   string,
}

Completion :: struct {
	label:       string,
	insert_text: string,
}

Session :: struct {
	registry:       ^process.Process_Registry,
	process_id:     process.Owned_Process_Id,
	rpc:            jsonrpc.Parser,
	next_id:        int,
	initialize_id:  int,
	completion_id:  int,
	hover_id:       int,
	initialized:    bool,
	diagnostics:    [dynamic]Diagnostic,
	completions:    [dynamic]Completion,
	hover:          string,
	document_uri:   string,
	document_text:  string,
	document_line:  int,
	document_col:   int,
	allocator:      runtime.Allocator,
}

start :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	source_path: string,
	workspace: process.Workspace_Tag,
	allocator := context.allocator,
) -> (session: Session, ok: bool) {
	if registry == nil {
		return {}, false
	}
	process_id := process.launch(registry, {
		program = program,
		args = args,
		workspace = workspace,
		share_key = "language-server",
	}) or_return
	session = {
		registry = registry,
		process_id = process_id,
		allocator = allocator,
	}
	session.diagnostics.allocator = allocator
	session.completions.allocator = allocator
	jsonrpc.init(&session.rpc, allocator)
	source, read_err := os.read_entire_file(source_path, context.temp_allocator)
	if read_err != nil {
		destroy(&session)
		return {}, false
	}
	uri_path, uri_allocated := strings.replace_all(source_path, "\\", "/", context.temp_allocator)
	if uri_allocated {
		defer delete(uri_path, context.temp_allocator)
	}
	session.document_uri = strings.concatenate({"file:///", uri_path}, allocator)
	session.document_text = strings.clone(string(source), allocator)
	for ch in string(source) {
		if ch == '\n' {
			session.document_line += 1
			session.document_col = 0
		} else {
			session.document_col += 1
		}
	}

	session.initialize_id = send_request(&session, "initialize", `{}`)
	if session.initialize_id == 0 {
		destroy(&session)
		return {}, false
	}
	return session, true
}

destroy :: proc(session: ^Session) {
	if session == nil {
		return
	}
	if session.registry != nil && session.process_id != 0 {
		process.terminate(session.registry, session.process_id)
	}
	clear_diagnostics(session)
	clear_completions(session)
	delete(session.diagnostics)
	delete(session.completions)
	delete(session.hover, session.allocator)
	delete(session.document_uri, session.allocator)
	delete(session.document_text, session.allocator)
	jsonrpc.destroy(&session.rpc)
	session^ = {}
}

poll :: proc(session: ^Session) {
	if session == nil || session.registry == nil {
		return
	}
	text, ok := process.drain_stdout(session.registry, session.process_id, context.temp_allocator)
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

request_completion :: proc(session: ^Session) -> bool {
	if session == nil || session.registry == nil {
		return false
	}
	clear_completions(session)
	params := fmt.aprintf(
		`{{"textDocument":{{"uri":%q}},"position":{{"line":%d,"character":%d}}}}`,
		session.document_uri,
		session.document_line,
		session.document_col,
		allocator = context.temp_allocator,
	)
	session.completion_id = send_request(
		session,
		"textDocument/completion",
		params,
	)
	return session.completion_id != 0
}

request_hover :: proc(session: ^Session) -> bool {
	if session == nil || session.registry == nil {
		return false
	}
	delete(session.hover, session.allocator)
	session.hover = ""
	params := fmt.aprintf(
		`{{"textDocument":{{"uri":%q}},"position":{{"line":%d,"character":%d}}}}`,
		session.document_uri,
		session.document_line,
		session.document_col,
		allocator = context.temp_allocator,
	)
	session.hover_id = send_request(
		session,
		"textDocument/hover",
		params,
	)
	return session.hover_id != 0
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

	if method := json_string(value, "method"); method == "textDocument/publishDiagnostics" {
		read_diagnostics(session, value)
		return
	}
	id := json_int(value, "id")
	if id == session.initialize_id {
		session.initialized = true
		send_notification(session, "initialized", `{}`)
		params := fmt.aprintf(
			`{{"textDocument":{{"uri":%q,"languageId":"odin","version":1,"text":%q}}}}`,
			session.document_uri,
			session.document_text,
			allocator = context.temp_allocator,
		)
		send_notification(
			session,
			"textDocument/didOpen",
			params,
		)
	} else if id == session.completion_id {
		read_completions(session, value)
	} else if id == session.hover_id {
		if text := json_string(value, "result", "contents", "value"); len(text) > 0 {
			session.hover = strings.clone(text, session.allocator)
		}
	}
}

@(private)
read_diagnostics :: proc(session: ^Session, root: json.Value) {
	clear_diagnostics(session)
	value, err := json.match(root, "params", "diagnostics")
	if err != nil {
		return
	}
	items, is_array := value.(json.Array)
	if !is_array {
		return
	}
	for item in items {
		message := json_string(item, "message")
		append(&session.diagnostics, Diagnostic {
			line = json_int(item, "range", "start", "line"),
			start = json_int(item, "range", "start", "character"),
			end = json_int(item, "range", "end", "character"),
			message = strings.clone(message, session.allocator),
		})
	}
}

@(private)
read_completions :: proc(session: ^Session, root: json.Value) {
	clear_completions(session)
	value, err := json.match(root, "result")
	if err != nil {
		return
	}
	items, is_array := value.(json.Array)
	if !is_array {
		return
	}
	for item in items {
		label := json_string(item, "label")
		insert_text := json_string(item, "insertText")
		if len(insert_text) == 0 {
			insert_text = label
		}
		append(&session.completions, Completion {
			label = strings.clone(label, session.allocator),
			insert_text = strings.clone(insert_text, session.allocator),
		})
	}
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
	number, ok := value.(json.Integer)
	if !ok {
		return 0
	}
	return int(number)
}

@(private)
clear_diagnostics :: proc(session: ^Session) {
	for item in session.diagnostics {
		delete(item.message, session.allocator)
	}
	clear(&session.diagnostics)
}

@(private)
clear_completions :: proc(session: ^Session) {
	for item in session.completions {
		delete(item.label, session.allocator)
		delete(item.insert_text, session.allocator)
	}
	clear(&session.completions)
}
