// Package acp_client owns one root ACP Session over shared JSON-RPC and Process Registry.
// ACP Subagents are associated with that root and never become independent Dock entries.
package acp_client

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:strings"
import "clients:jsonrpc"
import "libs:process"

Subagent :: struct {
	session_id: string,
	title:      string,
	text:       string,
}

Session :: struct {
	registry:          ^process.Process_Registry,
	process_id:        process.Owned_Process_Id,
	rpc:               jsonrpc.Parser,
	next_id:           int,
	initialize_id:     int,
	new_session_id:    int,
	connected:         bool,
	session_id:        string,
	root_text:         string,
	subagents:         [dynamic]Subagent,
	selected_subagent: int,
	changed:           bool,
	allocator:         runtime.Allocator,
}

start :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	cwd: string,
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
	}) or_return
	session = {
		registry = registry,
		process_id = process_id,
		selected_subagent = -1,
		allocator = allocator,
	}
	session.subagents.allocator = allocator
	jsonrpc.init(&session.rpc, allocator)
	params := `{"protocolVersion":1,"clientCapabilities":{"subagents":{}},"clientInfo":{"name":"volt","version":"odin"}}`
	session.initialize_id = send_request(&session, "initialize", params)
	if session.initialize_id == 0 {
		destroy(&session)
		return {}, false
	}
	// Keep the working directory until initialize completes.
	session.root_text = strings.clone(cwd, allocator)
	return session, true
}

destroy :: proc(session: ^Session) {
	if session == nil {
		return
	}
	if session.registry != nil && session.process_id != 0 {
		process.terminate(session.registry, session.process_id)
	}
	delete(session.session_id, session.allocator)
	delete(session.root_text, session.allocator)
	for subagent in session.subagents {
		delete(subagent.session_id, session.allocator)
		delete(subagent.title, session.allocator)
		delete(subagent.text, session.allocator)
	}
	delete(session.subagents)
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

display_text :: proc(session: ^Session, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, session.root_text)
	for subagent in session.subagents {
		if strings.builder_len(b) > 0 {
			strings.write_string(&b, "\n\n")
		}
		strings.write_string(&b, "## ACP Subagent: ")
		strings.write_string(&b, subagent.title)
		if len(subagent.text) > 0 {
			strings.write_byte(&b, '\n')
			strings.write_string(&b, subagent.text)
		}
	}
	return strings.to_string(b)
}

select_subagent :: proc(session: ^Session, forward: bool) -> bool {
	if session == nil || len(session.subagents) == 0 {
		return false
	}
	if session.selected_subagent < 0 {
		session.selected_subagent = 0 if forward else len(session.subagents) - 1
	} else if forward {
		session.selected_subagent = (session.selected_subagent + 1) % len(session.subagents)
	} else {
		session.selected_subagent = (session.selected_subagent - 1 + len(session.subagents)) % len(session.subagents)
	}
	return true
}

selected_subagent_title :: proc(session: ^Session) -> string {
	if session == nil ||
	   session.selected_subagent < 0 ||
	   session.selected_subagent >= len(session.subagents) {
		return ""
	}
	return session.subagents[session.selected_subagent].title
}

selected_subagent_offset :: proc(session: ^Session) -> int {
	if session == nil ||
	   session.selected_subagent < 0 ||
	   session.selected_subagent >= len(session.subagents) {
		return 0
	}
	offset := len(session.root_text)
	for subagent, i in session.subagents {
		if offset > 0 {
			offset += len("\n\n")
		}
		if i == session.selected_subagent {
			return offset
		}
		offset += len("## ACP Subagent: ") + len(subagent.title)
		if len(subagent.text) > 0 {
			offset += 1 + len(subagent.text)
		}
	}
	return 0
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
handle_body :: proc(session: ^Session, body: string) {
	value, decoded := jsonrpc.decode(body, context.temp_allocator)
	if !decoded {
		return
	}
	defer jsonrpc.destroy_value(value, context.temp_allocator)

	id := json_int(value, "id")
	if id == session.initialize_id {
		cwd := session.root_text
		params := fmt.aprintf(
			`{{"cwd":%q,"mcpServers":[]}}`,
			cwd,
			allocator = context.temp_allocator,
		)
		delete(session.root_text, session.allocator)
		session.root_text = ""
		session.new_session_id = send_request(session, "session/new", params)
		return
	}
	if id == session.new_session_id {
		session_id := json_string(value, "result", "sessionId")
		if len(session_id) > 0 {
			session.session_id = strings.clone(session_id, session.allocator)
			session.connected = true
		}
		return
	}
	if json_string(value, "method") != "session/update" {
		return
	}
	update_kind := json_string(value, "params", "update", "sessionUpdate")
	event_session := json_string(value, "params", "sessionId")
	switch update_kind {
	case "agent_message_chunk":
		text := json_string(value, "params", "update", "content", "text")
		if len(text) == 0 {
			return
		}
		if event_session == session.session_id {
			append_owned(&session.root_text, text, session.allocator)
		} else if child := find_subagent(session, event_session); child != nil {
			append_owned(&child.text, text, session.allocator)
		}
		session.changed = true
	case "subagent_update":
		child_id := json_string(value, "params", "update", "sessionId")
		if len(child_id) == 0 || find_subagent(session, child_id) != nil {
			return
		}
		title := json_string(value, "params", "update", "title")
		if len(title) == 0 {
			title = child_id
		}
		append(&session.subagents, Subagent {
			session_id = strings.clone(child_id, session.allocator),
			title = strings.clone(title, session.allocator),
		})
		session.changed = true
	}
}

@(private)
find_subagent :: proc(session: ^Session, id: string) -> ^Subagent {
	for &subagent in session.subagents {
		if subagent.session_id == id {
			return &subagent
		}
	}
	return nil
}

@(private)
append_owned :: proc(dst: ^string, text: string, allocator: runtime.Allocator) {
	next := strings.concatenate({dst^, text}, allocator)
	delete(dst^, allocator)
	dst^ = next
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
	return string(text) if ok else ""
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
	return int(number) if ok else 0
}
