// Package acp_client owns one root ACP Session over shared JSON-RPC and Process Registry.
// ACP Subagents are associated with that root and never become independent Dock entries.
//
// The session keeps the transcript as items (user prompts, agent text, thoughts, tool calls, the
// plan) and renders it with `display_text`. Agent-to-client requests are never left unanswered:
// permission requests wait in `permission` for the editor's choice, file reads and writes are
// queued in `requests` for the editor (which owns unsaved buffer text), and anything else gets a
// "method not found" error.
package acp_client

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:strings"
import "clients:jsonrpc"
import "libs:buffer"
import nfs "libs:editor/nerd_font_symbols"
import "libs:process"

Item_Kind :: enum {
	User,
	Agent,
	Thought,
	Tool,
	Plan,
	Notice,
}

// One transcript entry. `text` grows as chunks stream in.
Item :: struct {
	kind:   Item_Kind,
	text:   [dynamic]u8,
	// Tool calls: id, title and status (pending / in_progress / completed / failed).
	id:     string,
	title:  string,
	status: string,
	// ACP toolCall.kind (read/edit/search/execute/…); drives the kind icon in Output.
	tool_kind: string,
	// Tool calls: the text content the agent attached, and its file edits as diff lines
	// (`@@ path`, then `-old` / `+new` lines). Both are replaced by each update that carries content.
	content: [dynamic]u8,
	diff:    [dynamic]u8,
}

// A mode, model or slash command the agent offers.
Choice :: struct {
	id:          string,
	name:        string,
	description: string,
}

Subagent :: struct {
	session_id: string,
	title:      string,
	text:       [dynamic]u8,
	expanded:   bool,
	// `session.items` length when this child was announced; Output interleaves the region there.
	at_item:    int,
	// Foreground snapshot from child `state_update` / parent `subagent_update.state` (running/idle/…).
	state:      string,
}

// Fold marker for an ACP Subagent header (chevron right = folded, down = open).
subagent_fold_glyph :: proc(expanded: bool) -> string {
	return nfs.COD_CHEVRON_DOWN if expanded else nfs.COD_CHEVRON_RIGHT
}

Permission_Option :: struct {
	id:   string,
	name: string,
	kind: string,
}

// A `session/request_permission` waiting for the user.
Permission :: struct {
	active:  bool,
	// JSON-encoded request id to answer.
	id_json: string,
	title:   string,
	options: [dynamic]Permission_Option,
}

// A file request the editor answers (it knows unsaved Buffer text).
Agent_Request :: struct {
	id_json: string,
	method:  string,
	path:    string,
	// fs/read_text_file: 1-based first line and line limit (0 = whole file).
	line:    int,
	limit:   int,
	// fs/write_text_file
	content: string,
}

State :: enum {
	Connecting,
	Ready,
	Working,
	Failed,
}

// One row from `session/list` (agent-persisted history the user can `session/load`).
Saved_Session :: struct {
	id:         string,
	title:      string,
	cwd:        string,
	updated_at: string,
}

// Catalog `protocol_version`: Auto prefers 2 then falls back to 1; V1/V2 pin initialize.
Protocol_Preference :: enum u8 {
	Auto = 0,
	V1   = 1,
	V2   = 2,
}

Session :: struct {
	registry:          ^process.Process_Registry,
	process_id:        process.Owned_Process_Id,
	rpc:               jsonrpc.Parser,
	next_id:           int,
	initialize_id:     int,
	new_session_id:    int,
	prompt_id:         int,
	list_id:           int,
	load_id:           int,
	connected:         bool,
	state:             State,
	session_id:        string,
	cwd:               string,
	// Negotiated wire version after initialize (1 or 2); 0 until then.
	protocol_version:  int,
	protocol_pref:     Protocol_Preference,
	tried_v1_fallback: bool,
	// Launch params kept for Auto→v1 reconnect after a failed v2 initialize.
	program:           string,
	args:              [dynamic]string,
	workspace_tag:     process.Workspace_Tag,
	// From initialize: load/resume and list support.
	can_load_session:  bool,
	can_list_sessions: bool,
	items:             [dynamic]Item,
	subagents:         [dynamic]Subagent,
	selected_subagent: int,
	permission:        Permission,
	// What the agent offered in `session/new` and later updates; `current_*` hold the choice's id.
	modes:             [dynamic]Choice,
	current_mode:      string,
	models:            [dynamic]Choice,
	current_model:     string,
	// Non-empty when models came from `configOptions` (Claude ACP): switch via set_config_option.
	model_config_id:   string,
	commands:          [dynamic]Choice,
	requests:          [dynamic]Agent_Request,
	// Latest `session/list` result; `listed_ready` is set once for the editor to open a picker.
	listed:            [dynamic]Saved_Session,
	listed_ready:      bool,
	// Errors and stop reasons for the editor log; drained by the caller.
	messages:          [dynamic]string,
	changed:           bool,
	allocator:         runtime.Allocator,
}

CLIENT_CAPABILITIES_V1 :: `{"fs":{"readTextFile":true,"writeTextFile":true},"terminal":false,"subagents":{}}`
CLIENT_CAPABILITIES_V2 :: `{"session":{}}`
CLIENT_INFO_V2 :: `{"name":"volt","title":"Volt","version":"odin"}`

start :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	cwd: string,
	workspace: process.Workspace_Tag,
	protocol_pref: Protocol_Preference = .Auto,
	allocator := context.allocator,
) -> (
	session: Session,
	ok: bool,
) {
	if registry == nil {
		return {}, false
	}
	process_id := process.launch(registry, {program = program, args = args, workspace = workspace, cwd = cwd}) or_return
	session = {
		registry          = registry,
		process_id        = process_id,
		selected_subagent = -1,
		allocator         = allocator,
		cwd               = strings.clone(cwd, allocator),
		protocol_pref     = protocol_pref,
		program           = strings.clone(program, allocator),
		workspace_tag     = workspace,
	}
	session.items.allocator = allocator
	session.subagents.allocator = allocator
	session.requests.allocator = allocator
	session.messages.allocator = allocator
	session.permission.options.allocator = allocator
	session.modes.allocator = allocator
	session.models.allocator = allocator
	session.commands.allocator = allocator
	session.listed.allocator = allocator
	session.args.allocator = allocator
	for arg in args {
		append(&session.args, strings.clone(arg, allocator))
	}
	// ACP over stdio is newline-delimited JSON (no Content-Length headers).
	jsonrpc.init(&session.rpc, allocator, .Line)
	init_version := 1 if protocol_pref == .V1 else 2
	if !send_initialize(&session, init_version) {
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
	a := session.allocator
	delete(session.session_id, a)
	delete(session.cwd, a)
	delete(session.program, a)
	for arg in session.args {
		delete(arg, a)
	}
	delete(session.args)
	for &item in session.items {
		delete_item(session, &item)
	}
	delete(session.items)
	for &subagent in session.subagents {
		delete(subagent.session_id, a)
		delete(subagent.title, a)
		delete(subagent.state, a)
		delete(subagent.text)
	}
	delete(session.subagents)
	clear_choices(session, &session.modes)
	delete(session.modes)
	delete(session.current_mode, a)
	clear_choices(session, &session.models)
	delete(session.models)
	delete(session.current_model, a)
	delete(session.model_config_id, a)
	clear_choices(session, &session.commands)
	delete(session.commands)
	clear_listed(session)
	delete(session.listed)
	clear_permission(session)
	delete(session.permission.options)
	for request in session.requests {
		delete_request(session, request)
	}
	delete(session.requests)
	for msg in session.messages {
		delete(msg, a)
	}
	delete(session.messages)
	jsonrpc.destroy(&session.rpc)
	session^ = {}
}

poll :: proc(session: ^Session) {
	if session == nil || session.registry == nil || session.process_id == 0 {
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

// --- Prompting ------------------------------------------------------------------------------

// One block of a multi-part `session/prompt` (text, pasted image, or @ file link).
Prompt_Block :: struct {
	kind:     enum {
		Text,
		Image,
		Resource_Link,
	},
	text:     string, // Text body, image display name, or resource link name.
	mime:     string, // image/* when Kind is Image.
	data_b64: string, // base64 image bytes when Kind is Image.
	uri:      string, // file://… when Kind is Resource_Link.
}

// Sends a user prompt. False when the session is not connected or already working.
prompt :: proc(session: ^Session, text: string) -> bool {
	return prompt_blocks(session, {Prompt_Block{kind = .Text, text = text}})
}

// Sends a multi-block prompt (text + images). The transcript User item is the joined text parts
// plus `[image:name]` markers for image blocks.
prompt_blocks :: proc(session: ^Session, blocks: []Prompt_Block) -> bool {
	if session == nil || !session.connected || session.state == .Working || len(blocks) == 0 {
		return false
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"sessionId":`)
	jsonrpc.write_quoted(&b, session.session_id)
	strings.write_string(&b, `,"prompt":[`)
	display := strings.builder_make(context.temp_allocator)
	for block, i in blocks {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		switch block.kind {
		case .Text:
			strings.write_string(&b, `{"type":"text","text":`)
			jsonrpc.write_quoted(&b, block.text)
			strings.write_byte(&b, '}')
			strings.write_string(&display, block.text)
		case .Image:
			strings.write_string(&b, `{"type":"image","data":`)
			jsonrpc.write_quoted(&b, block.data_b64)
			strings.write_string(&b, `,"mimeType":`)
			jsonrpc.write_quoted(&b, block.mime)
			strings.write_string(&b, `,"uri":`)
			uri := fmt.tprintf("volt://agent/pasted-image?name=%s", block.text)
			jsonrpc.write_quoted(&b, uri)
			strings.write_byte(&b, '}')
			strings.write_string(&display, fmt.tprintf("[image:%s]", block.text))
		case .Resource_Link:
			strings.write_string(&b, `{"type":"resource_link","uri":`)
			jsonrpc.write_quoted(&b, block.uri)
			strings.write_string(&b, `,"name":`)
			jsonrpc.write_quoted(&b, block.text)
			strings.write_byte(&b, '}')
			strings.write_string(&display, block.text)
		}
	}
	strings.write_string(&b, `]}`)
	id := send_request(session, "session/prompt", strings.to_string(b))
	if id == 0 {
		return false
	}
	session.prompt_id = id
	session.state = .Working
	item := push_item(session, .User)
	append(&item.text, ..transmute([]u8)strings.to_string(display))
	session.changed = true
	return true
}

// Asks the agent to stop the running prompt (`session/cancel`); a pending permission is cancelled.
cancel :: proc(session: ^Session) -> bool {
	if session == nil || !session.connected || session.state != .Working {
		return false
	}
	if session.permission.active {
		answer_permission(session, "")
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"sessionId":`)
	jsonrpc.write_quoted(&b, session.session_id)
	strings.write_string(&b, `}`)
	message := jsonrpc.notification("session/cancel", strings.to_string(b), context.temp_allocator, .Line)
	return process.write(session.registry, session.process_id, message)
}

// Answers the pending permission request with option `option_id`; empty cancels it.
answer_permission :: proc(session: ^Session, option_id: string) {
	if session == nil || !session.permission.active {
		return
	}
	result: string
	if len(option_id) == 0 {
		result = `{"outcome":{"outcome":"cancelled"}}`
	} else {
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, `{"outcome":{"outcome":"selected","optionId":`)
		jsonrpc.write_quoted(&b, option_id)
		strings.write_string(&b, `}}`)
		result = strings.to_string(b)
	}
	respond(session, session.permission.id_json, result)
	notice := fmt.tprintf("%s: %s", session.permission.title, "allowed" if len(option_id) > 0 else "denied")
	for option in session.permission.options {
		if option.id == option_id {
			notice = fmt.tprintf("%s: %s", session.permission.title, option.name)
		}
	}
	item := push_item(session, .Notice)
	append(&item.text, ..transmute([]u8)notice)
	clear_permission(session)
	session.changed = true
}

// Answers an agent request with a JSON result.
respond :: proc(session: ^Session, id_json, result_json: string) {
	process.write(session.registry, session.process_id, jsonrpc.response(id_json, result_json, context.temp_allocator, .Line))
}

// Answers an agent request with a JSON-RPC error.
respond_error :: proc(session: ^Session, id_json: string, code: int, message: string) {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, `{{"jsonrpc":"2.0","id":%s,"error":{{"code":%d,"message":`, id_json, code)
	jsonrpc.write_quoted(&b, message)
	strings.write_string(&b, `}}`)
	process.write(session.registry, session.process_id, jsonrpc.frame(strings.to_string(b), context.temp_allocator, .Line))
}

// Hands queued file requests to the editor; the caller answers each and frees nothing.
take_requests :: proc(session: ^Session, out: ^[dynamic]Agent_Request) {
	for request in session.requests {
		append(
			out,
			Agent_Request {
				id_json = strings.clone(request.id_json, context.temp_allocator),
				method = strings.clone(request.method, context.temp_allocator),
				path = strings.clone(request.path, context.temp_allocator),
				line = request.line,
				limit = request.limit,
				content = strings.clone(request.content, context.temp_allocator),
			},
		)
		delete_request(session, request)
	}
	clear(&session.requests)
}

take_messages :: proc(session: ^Session, out: ^[dynamic]string) {
	for msg in session.messages {
		append(out, strings.clone(msg, context.temp_allocator))
		delete(msg, session.allocator)
	}
	clear(&session.messages)
}

// --- Rendering ------------------------------------------------------------------------------

display_text :: proc(session: ^Session, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	switch session.state {
	case .Connecting:
		strings.write_string(&b, "Connecting to the agent…\n")
	case .Failed:
		strings.write_string(&b, "The agent did not start a session.\n")
	case .Ready, .Working:
	}
	for &item in session.items {
		text := string(item.text[:])
		switch item.kind {
		case .User:
			strings.write_string(&b, "\n## You\n")
			strings.write_string(&b, text)
			strings.write_string(&b, "\n\n## Agent\n")
		case .Agent:
			strings.write_string(&b, text)
		case .Thought:
			strings.write_string(&b, "\n> ")
			strings.write_string(&b, strings.trim_space(text))
			strings.write_byte(&b, '\n')
		case .Tool:
			fmt.sbprintf(&b, "\n%s [%s]\n", item.title, item.status if len(item.status) > 0 else "pending")
		case .Plan:
			strings.write_string(&b, "\nPlan:\n")
			// Buffer transcript keeps ASCII marks; the Plan pane paints nerd-font icons.
			start := 0
			for start <= len(text) {
				nl := strings.index_byte(text[start:], '\n')
				line_end := len(text) if nl < 0 else start + nl
				line := strings.trim_right_space(text[start:line_end])
				if len(line) > 0 {
					entry := parse_plan_line(line)
					mark := "[ ]"
					switch entry.status {
					case "completed", "cancelled":
						mark = "[x]"
					case "in_progress":
						mark = "[~]"
					}
					fmt.sbprintf(&b, "  %s %s\n", mark, entry.content)
				}
				if nl < 0 {
					break
				}
				start = line_end + 1
			}
		case .Notice:
			strings.write_string(&b, "\n[")
			strings.write_string(&b, text)
			strings.write_string(&b, "]\n")
		}
	}
	if session.permission.active {
		fmt.sbprintf(&b, "\n[permission needed: %s]\n", session.permission.title)
	}
	for subagent in session.subagents {
		if strings.builder_len(b) > 0 {
			strings.write_string(&b, "\n\n")
		}
		strings.write_string(&b, "## ACP Subagent: ")
		strings.write_string(&b, subagent.title)
		strings.write_string(&b, " ")
		strings.write_string(&b, subagent_fold_glyph(subagent.expanded))
		if subagent.expanded && len(subagent.text) > 0 {
			strings.write_byte(&b, '\n')
			strings.write_string(&b, string(subagent.text[:]))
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

toggle_selected_subagent :: proc(session: ^Session) -> bool {
	if session == nil || session.selected_subagent < 0 || session.selected_subagent >= len(session.subagents) {
		return false
	}
	session.subagents[session.selected_subagent].expanded = !session.subagents[session.selected_subagent].expanded
	session.changed = true
	return true
}

selected_subagent_title :: proc(session: ^Session) -> string {
	if session == nil || session.selected_subagent < 0 || session.selected_subagent >= len(session.subagents) {
		return ""
	}
	return session.subagents[session.selected_subagent].title
}

// Offset of the selected subagent's header in `display_text`.
selected_subagent_offset :: proc(session: ^Session) -> int {
	title := selected_subagent_title(session)
	if len(title) == 0 {
		return 0
	}
	text := display_text(session, context.temp_allocator)
	header := strings.concatenate({"## ACP Subagent: ", title}, context.temp_allocator)
	return max(strings.index(text, header), 0)
}

// --- Modes, models and slash commands ---------------------------------------------------------

// Asks the agent to switch to mode `mode_id` (an id from `modes`). The current mode follows the
// agent's `current_mode_update`, but is set at once so the footer does not lag a round trip.
// Asks the agent for persisted sessions under `session.cwd` (`session/list`). Results land in
// `session.listed` with `listed_ready` set once for the editor.
list_sessions :: proc(session: ^Session) -> bool {
	if session == nil || !session.connected {
		return false
	}
	// Rust always sends `session/list` when the user asks; capability flags are advisory.
	// Agents that lack the method answer with an error that lands in `messages`.
	if session.list_id != 0 {
		return false
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"cwd":`)
	jsonrpc.write_quoted(&b, session.cwd)
	strings.write_byte(&b, '}')
	session.list_id = send_request(session, "session/list", strings.to_string(b))
	return session.list_id != 0
}

// Reloads an agent-persisted session into this connection.
// v1: `session/load`. v2: `session/resume` with `replayFrom: {type:"start"}`.
// History arrives as `session/update` while the request is in flight; the transcript is cleared first.
load_session :: proc(session: ^Session, target_id: string) -> bool {
	if session == nil || !session.connected || len(target_id) == 0 {
		return false
	}
	// Same as list: send the request; a missing capability becomes an agent error message.
	if session.load_id != 0 || session.prompt_id != 0 {
		return false
	}
	if target_id == session.session_id {
		return true
	}
	clear_transcript(session)
	replace_string(session, &session.session_id, target_id)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"sessionId":`)
	jsonrpc.write_quoted(&b, target_id)
	strings.write_string(&b, `,"cwd":`)
	jsonrpc.write_quoted(&b, session.cwd)
	strings.write_string(&b, `,"mcpServers":[]`)
	method := "session/load"
	if session.protocol_version >= 2 {
		method = "session/resume"
		strings.write_string(&b, `,"replayFrom":{"type":"start"}`)
	}
	strings.write_byte(&b, '}')
	session.load_id = send_request(session, method, strings.to_string(b))
	if session.load_id == 0 {
		return false
	}
	session.state = .Working
	session.changed = true
	return true
}

set_mode :: proc(session: ^Session, mode_id: string) -> bool {
	if session == nil || !session.connected || find_choice(session.modes[:], mode_id) < 0 {
		return false
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"sessionId":`)
	jsonrpc.write_quoted(&b, session.session_id)
	strings.write_string(&b, `,"modeId":`)
	jsonrpc.write_quoted(&b, mode_id)
	strings.write_string(&b, `}`)
	if send_request(session, "session/set_mode", strings.to_string(b)) == 0 {
		return false
	}
	replace_string(session, &session.current_mode, mode_id)
	session.changed = true
	return true
}

// Asks the agent to switch to model `model_id` (an id from `models`).
// Claude ACP (and current ACP) advertise models via `configOptions`; those use
// `session/set_config_option`. Legacy agents still use `session/set_model`.
set_model :: proc(session: ^Session, model_id: string) -> bool {
	if session == nil || !session.connected || find_choice(session.models[:], model_id) < 0 {
		return false
	}
	b := strings.builder_make(context.temp_allocator)
	if len(session.model_config_id) > 0 {
		strings.write_string(&b, `{"sessionId":`)
		jsonrpc.write_quoted(&b, session.session_id)
		strings.write_string(&b, `,"configId":`)
		jsonrpc.write_quoted(&b, session.model_config_id)
		// v2 requires a type discriminator on the value payload (`type:"id"` for select values).
		if session.protocol_version >= 2 {
			strings.write_string(&b, `,"type":"id"`)
		}
		strings.write_string(&b, `,"value":`)
		jsonrpc.write_quoted(&b, model_id)
		strings.write_byte(&b, '}')
		if send_request(session, "session/set_config_option", strings.to_string(b)) == 0 {
			return false
		}
	} else {
		strings.write_string(&b, `{"sessionId":`)
		jsonrpc.write_quoted(&b, session.session_id)
		strings.write_string(&b, `,"modelId":`)
		jsonrpc.write_quoted(&b, model_id)
		strings.write_string(&b, `}`)
		if send_request(session, "session/set_model", strings.to_string(b)) == 0 {
			return false
		}
	}
	replace_string(session, &session.current_model, model_id)
	session.changed = true
	return true
}

// The mode after the current one (wrapping); false when the agent offers fewer than two.
next_mode :: proc(session: ^Session) -> (id: string, ok: bool) {
	if session == nil || len(session.modes) < 2 {
		return "", false
	}
	current := find_choice(session.modes[:], session.current_mode)
	return session.modes[(current + 1) % len(session.modes)].id, true
}

// Display name of choice `id` ("" when unknown).
choice_name :: proc(choices: []Choice, id: string) -> string {
	if index := find_choice(choices, id); index >= 0 {
		return choices[index].name if len(choices[index].name) > 0 else choices[index].id
	}
	return ""
}

find_choice :: proc(choices: []Choice, id: string) -> int {
	for choice, i in choices {
		if choice.id == id {
			return i
		}
	}
	return -1
}

// --- Internals ------------------------------------------------------------------------------

@(private)
clear_listed :: proc(session: ^Session) {
	a := session.allocator
	for entry in session.listed {
		delete(entry.id, a)
		delete(entry.title, a)
		delete(entry.cwd, a)
		delete(entry.updated_at, a)
	}
	clear(&session.listed)
	session.listed_ready = false
}

clear_transcript :: proc(session: ^Session) {
	for &item in session.items {
		delete_item(session, &item)
	}
	clear(&session.items)
	a := session.allocator
	for &subagent in session.subagents {
		delete(subagent.session_id, a)
		delete(subagent.title, a)
		delete(subagent.state, a)
		delete(subagent.text)
	}
	clear(&session.subagents)
	session.selected_subagent = -1
}

read_listed_sessions :: proc(session: ^Session, value: json.Value) {
	clear_listed(session)
	sessions, err := json.match(value, "result", "sessions")
	if err != nil {
		return
	}
	arr, ok := sessions.(json.Array)
	if !ok {
		return
	}
	a := session.allocator
	for entry in arr {
		id := json_string(entry, "sessionId")
		if len(id) == 0 {
			continue
		}
		title := json_string(entry, "title")
		if len(title) == 0 {
			title = fmt.tprintf("Session %s", id)
		}
		append(
			&session.listed,
			Saved_Session {
				id = strings.clone(id, a),
				title = strings.clone(title, a),
				cwd = strings.clone(json_string(entry, "cwd"), a),
				updated_at = strings.clone(json_string(entry, "updatedAt"), a),
			},
		)
	}
}

clear_choices :: proc(session: ^Session, choices: ^[dynamic]Choice) {
	for choice in choices {
		delete(choice.id, session.allocator)
		delete(choice.name, session.allocator)
		delete(choice.description, session.allocator)
	}
	clear(choices)
}

@(private)
replace_string :: proc(session: ^Session, target: ^string, value: string) {
	if target^ == value {
		return
	}
	copy := strings.clone(value, session.allocator)
	delete(target^, session.allocator)
	target^ = copy
}

// Replaces `choices` with the array at `path` of `value`; `id_key` names each entry's id field.
@(private)
read_choices :: proc(session: ^Session, choices: ^[dynamic]Choice, value: json.Value, id_key: string, path: ..string) {
	array, err := json.match(value, ..match_keys(path))
	if err != nil {
		return
	}
	entries, is_array := array.(json.Array)
	if !is_array {
		return
	}
	clear_choices(session, choices)
	for entry in entries {
		id := json_string(entry, id_key)
		if len(id) == 0 {
			continue
		}
		append(
			choices,
			Choice {
				id = strings.clone(id, session.allocator),
				name = strings.clone(json_string(entry, "name"), session.allocator),
				description = strings.clone(json_string(entry, "description"), session.allocator),
			},
		)
	}
}

@(private)
match_keys :: proc(keys: []string) -> []json.Match_Key_Variant {
	args := make([]json.Match_Key_Variant, len(keys), context.temp_allocator)
	for key, i in keys {
		args[i] = key
	}
	return args
}

// Reads modes, models and the current picks out of a `session/new` / `session/load` result.
@(private)
read_session_options :: proc(session: ^Session, value: json.Value) {
	read_choices(session, &session.modes, value, "id", "result", "modes", "availableModes")
	read_choices(session, &session.models, value, "modelId", "result", "models", "availableModels")
	replace_string(session, &session.model_config_id, "")
	if mode := json_string(value, "result", "modes", "currentModeId"); len(mode) > 0 {
		replace_string(session, &session.current_mode, mode)
	}
	if model := json_string(value, "result", "models", "currentModelId"); len(model) > 0 {
		replace_string(session, &session.current_model, model)
	}
	// Modern agents (Claude ACP) put the model picker in configOptions, not models.*.
	read_config_option_models(session, value, "result", "configOptions")
}

// Fills `session.models` from a `configOptions` select with category/id "model".
@(private)
read_config_option_models :: proc(session: ^Session, value: json.Value, path: ..string) {
	matched, err := json.match(value, ..match_keys(path))
	if err != nil {
		return
	}
	arr, ok := matched.(json.Array)
	if !ok {
		return
	}
	for option in arr {
		category := json_string(option, "category")
		id := json_string(option, "id")
		type := json_string(option, "type")
		if type != "select" {
			continue
		}
		if category != "model" && id != "model" {
			continue
		}
		entries, entries_ok := json.match(option, "options")
		if entries_ok != nil {
			continue
		}
		opts, is_arr := entries.(json.Array)
		if !is_arr {
			continue
		}
		clear_choices(session, &session.models)
		for entry in opts {
			value_id := json_string(entry, "value")
			if len(value_id) == 0 {
				continue
			}
			append(
				&session.models,
				Choice {
					id = strings.clone(value_id, session.allocator),
					name = strings.clone(json_string(entry, "name"), session.allocator),
					description = strings.clone(json_string(entry, "description"), session.allocator),
				},
			)
		}
		config_id := id if len(id) > 0 else "model"
		replace_string(session, &session.model_config_id, config_id)
		if current := json_string(option, "currentValue"); len(current) > 0 {
			replace_string(session, &session.current_model, current)
		}
		return
	}
}

// Replaces a tool call's content and diff with the `content` array of an update.
@(private)
read_tool_content :: proc(item: ^Item, value: json.Value) {
	content, err := json.match(value, "params", "update", "content")
	if err != nil {
		return
	}
	entries, is_array := content.(json.Array)
	if !is_array {
		return
	}
	clear(&item.content)
	clear(&item.diff)
	for entry in entries {
		switch json_string(entry, "type") {
		case "content":
			text := json_string(entry, "content", "text")
			if len(text) == 0 {
				continue
			}
			// Same LF-only rule as File buffers: leftover `\r` paints as caret `^M` in Output.
			text = buffer.normalize_newlines(strings.trim_right_space(text), context.temp_allocator)
			if len(text) == 0 {
				continue
			}
			if len(item.content) > 0 {
				append(&item.content, '\n')
			}
			append(&item.content, ..transmute([]u8)text)
		case "diff":
			append_diff(&item.diff, json_string(entry, "path"), json_string(entry, "oldText"), json_string(entry, "newText"))
		case "terminal":
			if len(item.content) > 0 {
				append(&item.content, '\n')
			}
			append(&item.content, ..transmute([]u8)string("(terminal output)"))
		}
	}
}

// `@@ path`, then the lines that differ: the common leading and trailing lines are dropped, the
// old middle is shown as `-` lines and the new middle as `+` lines.
@(private)
append_diff :: proc(out: ^[dynamic]u8, path, old_text, new_text: string) {
	old_lines := strings.split_lines(old_text, context.temp_allocator)
	new_lines := strings.split_lines(new_text, context.temp_allocator)
	if len(old_text) == 0 {
		old_lines = nil
	}
	if len(new_text) == 0 {
		new_lines = nil
	}
	head := 0
	for head < len(old_lines) && head < len(new_lines) && old_lines[head] == new_lines[head] {
		head += 1
	}
	tail := 0
	for tail < len(old_lines) - head && tail < len(new_lines) - head &&
	    old_lines[len(old_lines) - 1 - tail] == new_lines[len(new_lines) - 1 - tail] {
		tail += 1
	}
	if len(out) > 0 {
		append(out, '\n')
	}
	header := fmt.tprintf("@@ %s", path if len(path) > 0 else "(file)")
	append(out, ..transmute([]u8)header)
	for line in old_lines[head:len(old_lines) - tail] {
		append(out, '\n', '-')
		append(out, ..transmute([]u8)line)
	}
	for line in new_lines[head:len(new_lines) - tail] {
		append(out, '\n', '+')
		append(out, ..transmute([]u8)line)
	}
}

@(private)
send_request :: proc(session: ^Session, method, params: string) -> int {
	session.next_id += 1
	message := jsonrpc.request(session.next_id, method, params, context.temp_allocator, .Line)
	if !process.write(session.registry, session.process_id, message) {
		return 0
	}
	return session.next_id
}

@(private)
push_item :: proc(session: ^Session, kind: Item_Kind) -> ^Item {
	append(&session.items, Item{kind = kind})
	item := &session.items[len(session.items) - 1]
	item.text.allocator = session.allocator
	item.content.allocator = session.allocator
	item.diff.allocator = session.allocator
	return item
}

// The last item when it has `kind` (streamed chunks extend it), else a new one.
@(private)
tail_item :: proc(session: ^Session, kind: Item_Kind) -> ^Item {
	if n := len(session.items); n > 0 && session.items[n - 1].kind == kind {
		return &session.items[n - 1]
	}
	return push_item(session, kind)
}

@(private)
delete_item :: proc(session: ^Session, item: ^Item) {
	delete(item.text)
	delete(item.content)
	delete(item.diff)
	delete(item.id, session.allocator)
	delete(item.title, session.allocator)
	delete(item.status, session.allocator)
	delete(item.tool_kind, session.allocator)
}

@(private)
delete_request :: proc(session: ^Session, request: Agent_Request) {
	a := session.allocator
	delete(request.id_json, a)
	delete(request.method, a)
	delete(request.path, a)
	delete(request.content, a)
}

@(private)
clear_permission :: proc(session: ^Session) {
	a := session.allocator
	delete(session.permission.id_json, a)
	delete(session.permission.title, a)
	for option in session.permission.options {
		delete(option.id, a)
		delete(option.name, a)
		delete(option.kind, a)
	}
	clear(&session.permission.options)
	session.permission.id_json = ""
	session.permission.title = ""
	session.permission.active = false
}

@(private)
push_message :: proc(session: ^Session, text: string) {
	append(&session.messages, strings.clone(text, session.allocator))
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
			handle_agent_request(session, method, id_to_json(id), value)
		} else if method == "session/update" {
			handle_update(session, value)
		} else {
			// Cursor (and other agents) also fire extension notifications with no id.
			handle_agent_notification(session, method, value)
		}
		return
	}
	id := json_int(value, "id")
	if _, failed := root["error"]; failed {
		push_message(session, fmt.tprintf("acp: %s", json_string(value, "error", "message")))
		if id == session.initialize_id {
			if try_v1_fallback(session) {
				return
			}
			session.initialize_id = 0
			session.state = .Failed
			session.changed = true
			return
		}
		if id == session.list_id {
			session.list_id = 0
		}
		if id == session.load_id {
			session.load_id = 0
			session.state = .Ready
			session.changed = true
		}
		return
	}
	switch {
	case id == 0:
	case id == session.initialize_id:
		handle_initialize_result(session, value)
	case id == session.new_session_id:
		session_id := json_string(value, "result", "sessionId")
		if len(session_id) > 0 {
			session.session_id = strings.clone(session_id, session.allocator)
			session.connected = true
			session.state = .Ready
			read_session_options(session, value)
		} else {
			session.state = .Failed
		}
		session.changed = true
	case id == session.list_id:
		session.list_id = 0
		read_listed_sessions(session, value)
		session.listed_ready = true
		session.changed = true
	case id == session.load_id:
		session.load_id = 0
		// v2 resume stays Working until state_update idle (and replay_complete for history).
		if session.protocol_version < 2 {
			session.state = .Ready
		}
		read_session_options(session, value)
		if session.permission.active {
			clear_permission(session)
		}
		session.changed = true
	case id == session.prompt_id:
		session.prompt_id = 0
		if session.protocol_version >= 2 {
			// v2: prompt result is an ack; Ready/Working come from state_update.
			session.changed = true
			return
		}
		session.state = .Ready
		if reason := json_string(value, "result", "stopReason"); len(reason) > 0 && reason != "end_turn" {
			item := push_item(session, .Notice)
			append(&item.text, ..transmute([]u8)fmt.tprintf("stopped: %s", reason))
		}
		if session.permission.active {
			clear_permission(session)
		}
		session.changed = true
	}
}

@(private)
send_initialize :: proc(session: ^Session, version: int) -> bool {
	params: string
	if version >= 2 {
		params = fmt.tprintf(
			`{{"protocolVersion":2,"capabilities":%s,"info":%s}}`,
			CLIENT_CAPABILITIES_V2,
			CLIENT_INFO_V2,
		)
	} else {
		params = fmt.tprintf(
			`{{"protocolVersion":1,"clientCapabilities":%s,"clientInfo":{{"name":"volt","version":"odin"}}}}`,
			CLIENT_CAPABILITIES_V1,
		)
	}
	session.initialize_id = send_request(session, "initialize", params)
	return session.initialize_id != 0
}

@(private)
try_v1_fallback :: proc(session: ^Session) -> bool {
	if session.protocol_pref != .Auto || session.tried_v1_fallback {
		return false
	}
	session.tried_v1_fallback = true
	push_message(session, "acp: v2 initialize failed; reconnecting with protocolVersion 1")
	if session.registry != nil && session.process_id != 0 {
		process.terminate(session.registry, session.process_id)
		session.process_id = 0
	}
	jsonrpc.destroy(&session.rpc)
	jsonrpc.init(&session.rpc, session.allocator, .Line)
	session.next_id = 0
	session.initialize_id = 0
	process_id, ok := process.launch(
		session.registry,
		{
			program = session.program,
			args = session.args[:],
			workspace = session.workspace_tag,
			cwd = session.cwd,
		},
	)
	if !ok {
		session.state = .Failed
		session.changed = true
		return true
	}
	session.process_id = process_id
	if !send_initialize(session, 1) {
		session.state = .Failed
		session.changed = true
	}
	return true
}

@(private)
handle_initialize_result :: proc(session: ^Session, value: json.Value) {
	negotiated := json_int(value, "result", "protocolVersion")
	if negotiated == 0 {
		negotiated = 1
	}
	switch session.protocol_pref {
	case .V2:
		if negotiated != 2 {
			push_message(session, fmt.tprintf("acp: agent negotiated protocolVersion %d; catalog pinned 2", negotiated))
			session.state = .Failed
			session.changed = true
			return
		}
	case .V1:
		if negotiated != 1 {
			push_message(session, fmt.tprintf("acp: agent negotiated protocolVersion %d; catalog pinned 1", negotiated))
			session.state = .Failed
			session.changed = true
			return
		}
	case .Auto:
	}
	session.protocol_version = negotiated
	if negotiated >= 2 {
		// v2: baseline `capabilities.session` covers resume + list.
		_, sess_err := json.match(value, "result", "capabilities", "session")
		session.can_load_session = sess_err == nil
		session.can_list_sessions = sess_err == nil
	} else {
		session.can_load_session = json_bool(value, "result", "agentCapabilities", "loadSession")
		_, list_err := json.match(value, "result", "agentCapabilities", "sessionCapabilities", "list")
		session.can_list_sessions = list_err == nil
		// Peer claimed v1 but omitted agentCapabilities (v2-shaped body): Auto reconnects with v1 init.
		if session.protocol_pref == .Auto && !session.tried_v1_fallback {
			_, caps_err := json.match(value, "result", "agentCapabilities")
			if caps_err != nil {
				if try_v1_fallback(session) {
					return
				}
			}
		}
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"cwd":`)
	jsonrpc.write_quoted(&b, session.cwd)
	strings.write_string(&b, `,"mcpServers":[]}`)
	session.new_session_id = send_request(session, "session/new", strings.to_string(b))
}

@(private)
handle_agent_request :: proc(session: ^Session, method, id_json: string, value: json.Value) {
	a := session.allocator
	switch method {
	case "session/request_permission":
		if session.permission.active {
			// One at a time: refuse overlapping requests rather than lose the first.
			respond(session, id_json, `{"outcome":{"outcome":"cancelled"}}`)
			return
		}
		clear_permission(session)
		session.permission.active = true
		session.permission.id_json = strings.clone(id_json, a)
		title := json_string(value, "params", "toolCall", "title")
		session.permission.title = strings.clone(title if len(title) > 0 else "tool call", a)
		if options, err := json.match(value, "params", "options"); err == nil {
			if arr, ok := options.(json.Array); ok {
				for option in arr {
					append(
						&session.permission.options,
						Permission_Option {
							id = strings.clone(json_string(option, "optionId"), a),
							name = strings.clone(json_string(option, "name"), a),
							kind = strings.clone(json_string(option, "kind"), a),
						},
					)
				}
			}
		}
		session.changed = true
	case "fs/read_text_file", "fs/write_text_file":
		append(
			&session.requests,
			Agent_Request {
				id_json = strings.clone(id_json, a),
				method = strings.clone(method, a),
				path = strings.clone(json_string(value, "params", "path"), a),
				line = json_int(value, "params", "line"),
				limit = json_int(value, "params", "limit"),
				content = strings.clone(json_string(value, "params", "content"), a),
			},
		)
	case "cursor/update_todos", "_cursor/update_todos":
		handle_cursor_update_todos(session, value, id_json)
	case "ext_method":
		// ACP wraps vendor methods: params.method + params.params.
		inner := json_string(value, "params", "method")
		if inner == "cursor/update_todos" || inner == "_cursor/update_todos" {
			handle_cursor_update_todos_nested(session, value, id_json)
		} else {
			respond(session, id_json, "null")
		}
	case "cursor/create_plan", "_cursor/create_plan":
		// Apply todos into the Plan pane and accept so Cursor keeps streaming updates.
		// (Picker UX can replace this auto-accept later.)
		apply_cursor_plan_request(session, value)
		respond(session, id_json, `{"outcome":{"outcome":"accepted"}}`)
	case "cursor/task", "_cursor/task", "cursor/generate_image", "_cursor/generate_image", "cursor/ask_question", "_cursor/ask_question":
		// Unblock the agent; richer UX lands separately.
		respond(session, id_json, cursor_extension_ack(method))
	case:
		respond_error(session, id_json, -32601, fmt.tprintf("method not found: %s", method))
	}
}

@(private)
handle_agent_notification :: proc(session: ^Session, method: string, value: json.Value) {
	switch method {
	case "cursor/update_todos", "_cursor/update_todos":
		handle_cursor_update_todos(session, value, "")
	case "ext_notification":
		inner := json_string(value, "params", "method")
		if inner == "cursor/update_todos" || inner == "_cursor/update_todos" {
			handle_cursor_update_todos_nested(session, value, "")
		}
	case "cursor/task", "_cursor/task", "cursor/generate_image", "_cursor/generate_image":
		// Fire-and-forget: nothing to paint yet beyond ignoring.
	}
}

@(private)
cursor_extension_ack :: proc(method: string) -> string {
	switch method {
	case "cursor/generate_image", "_cursor/generate_image":
		return `{"outcome":{"outcome":"generated"}}`
	case "cursor/task", "_cursor/task":
		return `{"outcome":{"outcome":"completed"}}`
	case "cursor/ask_question", "_cursor/ask_question":
		return `{"outcome":{"outcome":"cancelled"}}`
	}
	return `{"outcome":{"outcome":"accepted"}}`
}

@(private)
handle_update :: proc(session: ^Session, value: json.Value) {
	update_kind := json_string(value, "params", "update", "sessionUpdate")
	event_session := json_string(value, "params", "sessionId")
	is_root := event_session == session.session_id
	switch update_kind {
	case "agent_message_chunk", "agent_thought_chunk":
		text := json_string(value, "params", "update", "content", "text")
		if len(text) == 0 {
			return
		}
		if is_root {
			kind := Item_Kind.Agent if update_kind == "agent_message_chunk" else Item_Kind.Thought
			item := tail_item(session, kind)
			append(&item.text, ..transmute([]u8)text)
		} else if child := find_subagent(session, event_session); child != nil {
			append_subagent_text(child, text)
		}
	case "session_message", "session_message_chunk":
		// Claude ACP reports delegated tasks / child replies as session-directed messages.
		apply_session_message(session, value, update_kind == "session_message_chunk")
	case "tool_call", "tool_call_update":
		if !is_root {
			// Child tool traffic stays inside the fold, not the parent stream.
			if child := find_subagent(session, event_session); child != nil {
				append_subagent_tool_update(child, value, update_kind == "tool_call")
			}
			break
		}
		id := json_string(value, "params", "update", "toolCallId")
		item := find_tool(session, id)
		if item == nil {
			item = push_item(session, .Tool)
			item.id = strings.clone(id, session.allocator)
		}
		if title := json_string(value, "params", "update", "title"); len(title) > 0 {
			delete(item.title, session.allocator)
			item.title = strings.clone(title, session.allocator)
		}
		if status := json_string(value, "params", "update", "status"); len(status) > 0 {
			delete(item.status, session.allocator)
			item.status = strings.clone(status, session.allocator)
		}
		if kind := json_string(value, "params", "update", "kind"); len(kind) > 0 {
			delete(item.tool_kind, session.allocator)
			item.tool_kind = strings.clone(kind, session.allocator)
		}
		read_tool_content(item, value)
	case "current_mode_update":
		if mode := json_string(value, "params", "update", "currentModeId"); len(mode) > 0 {
			replace_string(session, &session.current_mode, mode)
		}
	case "available_commands_update":
		read_choices(session, &session.commands, value, "name", "params", "update", "availableCommands")
	case "config_option_update":
		// Full configOptions array replacement (Claude ACP model list refresh).
		read_config_option_models(session, value, "params", "update", "configOptions")
	case "plan", "plan_update":
		item := plan_item(session)
		clear(&item.text)
		// v1 `plan` uses update.entries; v2 `plan_update` uses update.plan.entries.
		entries, err := json.match(value, "params", "update", "entries")
		if err != nil {
			entries, err = json.match(value, "params", "update", "plan", "entries")
		}
		if err == nil {
			if arr, ok := entries.(json.Array); ok {
				// id\tstatus\tcontent per line; Plan pane formats icons (and a live spinner) at paint.
				for entry in arr {
					append_plan_entry(
						item,
						json_string(entry, "id"),
						normalize_plan_status(json_string(entry, "status")),
						json_string(entry, "content"),
					)
				}
			}
		}
	case "state_update":
		if is_root {
			apply_state_update(session, value)
		} else if child := find_subagent(session, event_session); child != nil {
			apply_subagent_state(session, child, json_string(value, "params", "update", "state"))
		}
	case "replay_complete":
		// End of session/resume history replay; Ready follows from state_update idle, but
		// clear Working if the agent already acked resume without a further state_update.
		if session.load_id == 0 && session.state == .Working && session.prompt_id == 0 {
			session.state = .Ready
			session.changed = true
		}
	case "subagent_update":
		apply_subagent_update(session, value)
	case:
		return
	}
	session.changed = true
}

// v2 foreground snapshot: running/requires_action → Working; idle → Ready (+ optional stop notice).
@(private)
apply_state_update :: proc(session: ^Session, value: json.Value) {
	state := json_string(value, "params", "update", "state")
	switch state {
	case "running", "requires_action", "unknown":
		session.state = .Working
	case "idle":
		session.state = .Ready
		if reason := json_string(value, "params", "update", "stopReason"); len(reason) > 0 && reason != "end_turn" {
			item := push_item(session, .Notice)
			append(&item.text, ..transmute([]u8)fmt.tprintf("stopped: %s", reason))
		}
		if session.permission.active {
			clear_permission(session)
		}
	}
}

// First `subagent_update` announces a child; later ones patch title/state without moving ownership.
@(private)
apply_subagent_update :: proc(session: ^Session, value: json.Value) {
	child_id := json_string(value, "params", "update", "sessionId")
	if len(child_id) == 0 {
		return
	}
	title := json_string(value, "params", "update", "title")
	state := json_string(value, "params", "update", "state", "state")
	if child := find_subagent(session, child_id); child != nil {
		if len(title) > 0 {
			replace_string(session, &child.title, title)
		}
		if len(state) > 0 {
			apply_subagent_state(session, child, state)
		}
		return
	}
	if len(title) == 0 {
		title = child_id
	}
	subagent := Subagent {
		session_id = strings.clone(child_id, session.allocator),
		title      = strings.clone(title, session.allocator),
		at_item    = len(session.items),
		expanded   = state == "running" || state == "requires_action",
	}
	subagent.text.allocator = session.allocator
	if len(state) > 0 {
		subagent.state = strings.clone(state, session.allocator)
	}
	append(&session.subagents, subagent)
}

@(private)
apply_subagent_state :: proc(session: ^Session, child: ^Subagent, state: string) {
	if child == nil || len(state) == 0 {
		return
	}
	replace_string(session, &child.state, state)
	// Idle ends this bout of work (association stays); collapse so the parent stream stays readable.
	if state == "idle" {
		child.expanded = false
	} else if state == "running" || state == "requires_action" {
		child.expanded = true
	}
}

// Parent/child session-directed messages (Claude Task tool). Chunks append; a content array upsert
// appends joined text when present (metadata-only upserts are ignored).
@(private)
apply_session_message :: proc(session: ^Session, value: json.Value, is_chunk: bool) {
	text: string
	if is_chunk {
		text = json_string(value, "params", "update", "content", "text")
	} else {
		content, err := json.match(value, "params", "update", "content")
		if err != nil {
			return
		}
		arr, ok := content.(json.Array)
		if !ok {
			return
		}
		text = join_content_block_text(arr, context.temp_allocator)
	}
	if len(text) == 0 {
		return
	}
	event_session := json_string(value, "params", "sessionId")
	if event_session == session.session_id {
		recipient := json_string(value, "params", "update", "recipientSessionId")
		item := push_item(session, .Notice)
		if len(recipient) > 0 {
			if child := find_subagent(session, recipient); child != nil {
				append(&item.text, ..transmute([]u8)fmt.tprintf("→ %s: %s", child.title, text))
				return
			}
			append(&item.text, ..transmute([]u8)fmt.tprintf("→ %s: %s", recipient, text))
			return
		}
		append(&item.text, ..transmute([]u8)text)
		return
	}
	if child := find_subagent(session, event_session); child != nil {
		append_subagent_text(child, text)
	}
}

@(private)
join_content_block_text :: proc(arr: json.Array, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	for entry in arr {
		piece := json_string(entry, "text")
		if len(piece) == 0 {
			continue
		}
		if strings.builder_len(b) > 0 {
			strings.write_byte(&b, '\n')
		}
		strings.write_string(&b, piece)
	}
	return strings.to_string(b)
}

@(private)
append_subagent_text :: proc(child: ^Subagent, text: string) {
	if child == nil || len(text) == 0 {
		return
	}
	if len(child.text) > 0 && child.text[len(child.text) - 1] != '\n' {
		append(&child.text, '\n')
	}
	append(&child.text, ..transmute([]u8)text)
}

// Compact tool lines inside a child fold (title on create; content text on later updates).
@(private)
append_subagent_tool_update :: proc(child: ^Subagent, value: json.Value, is_new: bool) {
	if child == nil {
		return
	}
	if is_new {
		title := json_string(value, "params", "update", "title")
		if len(title) == 0 {
			title = "tool"
		}
		status := json_string(value, "params", "update", "status")
		line := title
		if len(status) > 0 {
			line = fmt.tprintf("%s (%s)", title, status)
		}
		if len(child.text) > 0 {
			append(&child.text, '\n')
		}
		append(&child.text, ..transmute([]u8)line)
	}
	content, err := json.match(value, "params", "update", "content")
	if err != nil {
		return
	}
	arr, ok := content.(json.Array)
	if !ok {
		return
	}
	for entry in arr {
		piece: string
		switch json_string(entry, "type") {
		case "content":
			piece = json_string(entry, "content", "text")
		case "":
			piece = json_string(entry, "text")
		}
		if len(piece) == 0 {
			continue
		}
		piece = buffer.normalize_newlines(strings.trim_right_space(piece), context.temp_allocator)
		if len(piece) == 0 {
			continue
		}
		if len(child.text) > 0 {
			append(&child.text, '\n')
		}
		append(&child.text, ..transmute([]u8)piece)
	}
}

// Plan rows are stored as `id\tstatus\tcontent\n` so cursor/update_todos can merge by id.
@(private)
Plan_Entry :: struct {
	id, status, content: string,
}

@(private)
plan_item :: proc(session: ^Session) -> ^Item {
	for &item in session.items {
		if item.kind == .Plan {
			return &item
		}
	}
	return push_item(session, .Plan)
}

@(private)
normalize_plan_status :: proc(status: string) -> string {
	switch status {
	case "in_progress", "completed", "cancelled":
		return status
	case "pending", "":
		return "pending"
	}
	return status
}

@(private)
append_plan_entry :: proc(item: ^Item, id, status, content: string) {
	line := fmt.tprintf("%s\t%s\t%s\n", id, status, content)
	append(&item.text, ..transmute([]u8)line)
}

@(private)
parse_plan_line :: proc(line: string) -> Plan_Entry {
	entry := Plan_Entry {
		status  = "pending",
		content = line,
	}
	first := strings.index_byte(line, '\t')
	if first < 0 {
		return entry
	}
	second := strings.index_byte(line[first + 1:], '\t')
	if second < 0 {
		// Legacy `status\tcontent` from the first icon patch.
		entry.status = normalize_plan_status(line[:first])
		entry.content = line[first + 1:]
		return entry
	}
	second += first + 1
	entry.id = line[:first]
	entry.status = normalize_plan_status(line[first + 1:second])
	entry.content = line[second + 1:]
	return entry
}

@(private)
read_plan_entries :: proc(item: ^Item, allocator := context.temp_allocator) -> [dynamic]Plan_Entry {
	out := make([dynamic]Plan_Entry, allocator)
	body := string(item.text[:])
	start := 0
	for start <= len(body) {
		nl := strings.index_byte(body[start:], '\n')
		line_end := len(body) if nl < 0 else start + nl
		line := strings.trim_right_space(body[start:line_end])
		if len(line) > 0 {
			append(&out, parse_plan_line(line))
		}
		if nl < 0 {
			break
		}
		start = line_end + 1
	}
	return out
}

@(private)
write_plan_entries :: proc(item: ^Item, entries: []Plan_Entry) {
	clear(&item.text)
	for entry in entries {
		append_plan_entry(item, entry.id, entry.status, entry.content)
	}
}

@(private)
todo_id_of :: proc(todo: json.Value) -> string {
	id := json_string(todo, "id")
	if len(id) == 0 {
		id = json_string(todo, "cursorTodoId")
	}
	return id
}

@(private)
cursor_todos_array :: proc(value: json.Value, keys: ..string) -> (json.Array, bool) {
	args := match_keys(keys)
	matched, err := json.match(value, ..args)
	if err != nil {
		return nil, false
	}
	arr, ok := matched.(json.Array)
	return arr, ok
}

@(private)
handle_cursor_update_todos :: proc(session: ^Session, value: json.Value, id_json: string) {
	apply_cursor_todos(session, value, "params")
	if len(id_json) > 0 {
		respond(session, id_json, cursor_todos_accepted_json(session))
	}
}

@(private)
handle_cursor_update_todos_nested :: proc(session: ^Session, value: json.Value, id_json: string) {
	// ext_method / ext_notification: todos live under params.params.
	apply_cursor_todos(session, value, "params", "params")
	if len(id_json) > 0 {
		respond(session, id_json, cursor_todos_accepted_json(session))
	}
}

@(private)
apply_cursor_todos :: proc(session: ^Session, value: json.Value, keys: ..string) {
	todos_keys := make([]string, len(keys) + 1, context.temp_allocator)
	copy(todos_keys, keys)
	todos_keys[len(keys)] = "todos"
	arr, ok := cursor_todos_array(value, ..todos_keys)
	if !ok {
		if len(keys) > 0 {
			// Missing merge/todos still answers so Cursor does not hang.
			session.changed = true
		}
		return
	}
	merge_keys := make([]string, len(keys) + 1, context.temp_allocator)
	copy(merge_keys, keys)
	merge_keys[len(keys)] = "merge"
	// Missing merge replaces the whole plan (Cursor / Volt docs).
	merge := false
	merge_args := match_keys(merge_keys)
	if _, err := json.match(value, ..merge_args); err == nil {
		merge = json_bool(value, ..merge_keys)
	}
	item := plan_item(session)
	entries := read_plan_entries(item)
	if !merge {
		clear(&entries)
	}
	for todo in arr {
		id := todo_id_of(todo)
		status := normalize_plan_status(json_string(todo, "status"))
		content := json_string(todo, "content")
		replaced := false
		if len(id) > 0 {
			for &entry in entries {
				if entry.id == id {
					entry.status = status
					if len(content) > 0 {
						entry.content = content
					}
					replaced = true
					break
				}
			}
		}
		if !replaced {
			append(&entries, Plan_Entry{id = id, status = status, content = content})
		}
	}
	write_plan_entries(item, entries[:])
	session.changed = true
}

@(private)
apply_cursor_plan_request :: proc(session: ^Session, value: json.Value) {
	item := plan_item(session)
	clear(&item.text)
	if todos, ok := cursor_todos_array(value, "params", "todos"); ok {
		for todo in todos {
			append_plan_entry(
				item,
				todo_id_of(todo),
				normalize_plan_status(json_string(todo, "status")),
				json_string(todo, "content"),
			)
		}
	}
	if phases, err := json.match(value, "params", "phases"); err == nil {
		if arr, ok := phases.(json.Array); ok {
			for phase in arr {
				name := json_string(phase, "name")
				phase_todos, has_todos := cursor_todos_array(phase, "todos")
				if !has_todos {
					continue
				}
				for todo in phase_todos {
					content := json_string(todo, "content")
					if len(name) > 0 {
						content = fmt.tprintf("%s: %s", name, content)
					}
					append_plan_entry(
						item,
						todo_id_of(todo),
						normalize_plan_status(json_string(todo, "status")),
						content,
					)
				}
			}
		}
	}
	// System notice in Output from name / overview / plan markdown.
	parts: [dynamic]string
	parts.allocator = context.temp_allocator
	if name := json_string(value, "params", "name"); len(name) > 0 {
		append(&parts, name)
	}
	if overview := json_string(value, "params", "overview"); len(overview) > 0 {
		append(&parts, overview)
	}
	if plan := json_string(value, "params", "plan"); len(plan) > 0 {
		append(&parts, plan)
	}
	if len(parts) > 0 {
		notice := push_item(session, .Notice)
		append(&notice.text, ..transmute([]u8)strings.join(parts[:], "\n\n", context.temp_allocator))
	}
	session.changed = true
}

@(private)
cursor_todos_accepted_json :: proc(session: ^Session) -> string {
	item := plan_item(session)
	entries := read_plan_entries(item)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"outcome":{"outcome":"accepted","todos":[`)
	for entry, i in entries {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		strings.write_string(&b, `{"id":`)
		jsonrpc.write_quoted(&b, entry.id)
		strings.write_string(&b, `,"content":`)
		jsonrpc.write_quoted(&b, entry.content)
		strings.write_string(&b, `,"status":`)
		jsonrpc.write_quoted(&b, entry.status)
		strings.write_byte(&b, '}')
	}
	strings.write_string(&b, `]}}`)
	return strings.to_string(b)
}

@(private)
find_tool :: proc(session: ^Session, id: string) -> ^Item {
	if len(id) == 0 {
		return nil
	}
	for &item in session.items {
		if item.kind == .Tool && item.id == id {
			return &item
		}
	}
	return nil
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
id_to_json :: proc(id: json.Value) -> string {
	#partial switch v in id {
	case json.Integer:
		return fmt.tprintf("%d", v)
	case json.Float:
		return fmt.tprintf("%d", i64(v))
	case json.String:
		return jsonrpc.quote(string(v), context.temp_allocator)
	}
	return "null"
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
	#partial switch number in value {
	case json.Integer:
		return int(number)
	case json.Float:
		return int(number)
	}
	return 0
}

@(private)
json_bool :: proc(root: json.Value, keys: ..string) -> bool {
	args := make([]json.Match_Key_Variant, len(keys), context.temp_allocator)
	for key, i in keys {
		args[i] = key
	}
	value, err := json.match(root, ..args)
	if err != nil {
		return false
	}
	flag, ok := value.(json.Boolean)
	return ok && bool(flag)
}
