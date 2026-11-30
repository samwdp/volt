// Package dap_client speaks the Debug Adapter Protocol to one adapter process over stdio
// (Content-Length framing, shared with the LSP client). It drives the usual launch handshake
// (initialize → launch → `initialized` → breakpoints → configurationDone) and, whenever the
// debuggee stops, fetches the stack and the top frame's locals so the editor can show them.
package dap_client

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:strings"
import "clients:jsonrpc"
import "libs:process"

State :: enum {
	// Waiting for the initialize/launch handshake.
	Starting,
	Running,
	Stopped,
	// The debuggee or the adapter ended.
	Ended,
}

Frame :: struct {
	id:   int,
	name: string,
	path: string,
	// One-based, as the protocol reports them.
	line: int,
	col:  int,
}

Variable :: struct {
	name:  string,
	value: string,
	type:  string,
	// 0 for the scope's direct children.
	depth: int,
}

Launch :: struct {
	program: string,
	args:    []string,
	cwd:     string,
	// Adapter-specific extra launch fields as a JSON object body without braces (may be empty).
	extra:   string,
}

Session :: struct {
	registry:     ^process.Process_Registry,
	process_id:   process.Owned_Process_Id,
	rpc:          jsonrpc.Parser,
	allocator:    runtime.Allocator,
	seq:          int,
	state:        State,
	launch:       Launch, // owned copy until sent
	// Commands of requests in flight, by seq.
	pending:      map[int]string,
	// Breakpoint lines per path (one-based), sent after `initialized` and on every change.
	breakpoints:  map[string][dynamic]int,
	configured:   bool,
	thread_id:    int,
	stop_reason:  string,
	frames:       [dynamic]Frame,
	variables:    [dynamic]Variable,
	// Bumps each time frames/variables are refreshed after a stop.
	stop_seq:     int,
	// Program output (stdout/stderr/console categories) and adapter errors.
	output:       [dynamic]u8,
	// Errors to surface (failed requests); drained by the caller.
	messages:     [dynamic]string,
	exit_code:    int,
}

// Starts the adapter `program args` and sends `initialize`; the launch goes out when it answers.
start :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	launch: Launch,
	workspace: process.Workspace_Tag,
	allocator := context.allocator,
) -> (
	session: ^Session,
	ok: bool,
) {
	id := process.launch(registry, {program = program, args = args, workspace = workspace, cwd = launch.cwd}) or_return
	session = new(Session, allocator)
	session.registry = registry
	session.process_id = id
	session.allocator = allocator
	session.pending = make(map[int]string, allocator)
	session.breakpoints = make(map[string][dynamic]int, allocator)
	session.frames.allocator = allocator
	session.variables.allocator = allocator
	session.output.allocator = allocator
	session.messages.allocator = allocator
	jsonrpc.init(&session.rpc, allocator)
	session.launch = {
		program = strings.clone(launch.program, allocator),
		cwd     = strings.clone(launch.cwd, allocator),
		extra   = strings.clone(launch.extra, allocator),
		args    = make([]string, len(launch.args), allocator),
	}
	for arg, i in launch.args {
		session.launch.args[i] = strings.clone(arg, allocator)
	}
	request(
		session,
		"initialize",
		`{"clientID":"volt","clientName":"Volt","adapterID":"volt","linesStartAt1":true,"columnsStartAt1":true,"pathFormat":"path","supportsRunInTerminalRequest":false,"supportsVariableType":true}`,
	)
	return session, true
}

destroy :: proc(s: ^Session) {
	if s == nil {
		return
	}
	context.allocator = s.allocator
	if s.state != .Ended {
		request(s, "disconnect", `{"terminateDebuggee":true}`)
	}
	process.terminate(s.registry, s.process_id)
	jsonrpc.destroy(&s.rpc)
	for _, command in s.pending {
		delete(command)
	}
	delete(s.pending)
	for path, lines in s.breakpoints {
		delete(path)
		delete(lines)
	}
	delete(s.breakpoints)
	clear_stop(s)
	delete(s.frames)
	delete(s.variables)
	delete(s.output)
	for m in s.messages {
		delete(m)
	}
	delete(s.messages)
	free_launch(s)
	delete(s.stop_reason)
	free(s)
}

@(private)
free_launch :: proc(s: ^Session) {
	delete(s.launch.program)
	delete(s.launch.cwd)
	delete(s.launch.extra)
	for arg in s.launch.args {
		delete(arg)
	}
	delete(s.launch.args)
	s.launch = {}
}

// Reads adapter output and handles every complete message.
poll :: proc(s: ^Session) {
	context.allocator = s.allocator
	text, ok := process.drain_stdout(s.registry, s.process_id, context.temp_allocator, &s.output)
	if ok && len(text) > 0 {
		jsonrpc.feed(&s.rpc, text)
		for {
			body, complete := jsonrpc.next(&s.rpc, context.temp_allocator)
			if !complete {
				break
			}
			handle(s, body)
		}
	}
	if _, exited, _, known := process.query(s.registry, s.process_id); known && exited && s.state != .Ended {
		s.state = .Ended
	}
}

// Replaces the breakpoints of `path` (one-based lines) and tells the adapter once configured.
set_breakpoints :: proc(s: ^Session, path: string, lines: []int) {
	context.allocator = s.allocator
	key := path
	if existing, found := s.breakpoints[path]; found {
		clear(&existing)
		append(&existing, ..lines)
		s.breakpoints[path] = existing
	} else {
		list := make([dynamic]int)
		append(&list, ..lines)
		key = strings.clone(path)
		s.breakpoints[key] = list
	}
	if s.configured {
		send_breakpoints(s, key)
	}
}

continue_ :: proc(s: ^Session) {
	thread_request(s, "continue")
}

next :: proc(s: ^Session) {
	thread_request(s, "next")
}

step_in :: proc(s: ^Session) {
	thread_request(s, "stepIn")
}

step_out :: proc(s: ^Session) {
	thread_request(s, "stepOut")
}

// Asks the adapter to break into the running program. The state stays `.Running` until the
// adapter answers with a `stopped` event (reason "pause"), which fetches the stack like any
// other stop, so the editor needs no pause-specific path. False when the program is not
// running (still starting, already stopped or ended), so the caller can say so instead of
// sending a request the adapter would reject. With no `thread` event seen yet the request
// names thread 1, as Rust does: the DAP field is required and single-threaded adapters
// (and debugpy's main thread) use 1.
pause :: proc(s: ^Session) -> bool {
	if s.state != .Running {
		return false
	}
	request(s, "pause", fmt.tprintf(`{{"threadId":%d}}`, s.thread_id if s.thread_id != 0 else 1))
	return true
}

// Text of the program output so far.
output_text :: proc(s: ^Session) -> string {
	return string(s.output[:])
}

take_messages :: proc(s: ^Session, out: ^[dynamic]string) {
	for m in s.messages {
		append(out, strings.clone(m, context.temp_allocator))
		delete(m, s.allocator)
	}
	clear(&s.messages)
}

@(private)
thread_request :: proc(s: ^Session, command: string) {
	if s.state != .Stopped {
		return
	}
	s.state = .Running
	request(s, command, fmt.tprintf(`{{"threadId":%d}}`, s.thread_id))
}

@(private)
request :: proc(s: ^Session, command, arguments: string) -> int {
	s.seq += 1
	body := fmt.tprintf(`{{"seq":%d,"type":"request","command":"%s","arguments":%s}}`, s.seq, command, arguments)
	process.write(s.registry, s.process_id, jsonrpc.frame(body, context.temp_allocator))
	s.pending[s.seq] = strings.clone(command, s.allocator)
	return s.seq
}

@(private)
send_breakpoints :: proc(s: ^Session, path: string) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"source":{"path":`)
	jsonrpc.write_quoted(&b, native_path(path))
	strings.write_string(&b, `},"breakpoints":[`)
	for line, i in s.breakpoints[path] {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		fmt.sbprintf(&b, `{{"line":%d}}`, line)
	}
	strings.write_string(&b, `]}`)
	request(s, "setBreakpoints", strings.to_string(b))
}

@(private)
send_launch :: proc(s: ^Session) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"name":"volt","type":"volt","request":"launch","program":`)
	jsonrpc.write_quoted(&b, native_path(s.launch.program))
	strings.write_string(&b, `,"cwd":`)
	jsonrpc.write_quoted(&b, native_path(s.launch.cwd))
	strings.write_string(&b, `,"args":[`)
	for arg, i in s.launch.args {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		jsonrpc.write_quoted(&b, arg)
	}
	strings.write_string(&b, `],"stopOnEntry":false`)
	if len(s.launch.extra) > 0 {
		strings.write_byte(&b, ',')
		strings.write_string(&b, s.launch.extra)
	}
	strings.write_byte(&b, '}')
	request(s, "launch", strings.to_string(b))
}

@(private)
handle :: proc(s: ^Session, body: string) {
	value, err := json.parse_string(body, allocator = context.temp_allocator)
	if err != nil {
		return
	}
	switch json_string(value, "type") {
	case "response":
		seq := json_int(value, "request_seq")
		command := s.pending[seq]
		delete_key(&s.pending, seq)
		defer delete(command, s.allocator)
		if !json_bool(value, "success") {
			message := json_string(value, "message")
			if detail := json_string(value, "body", "error", "format"); len(detail) > 0 {
				message = detail
			}
			append(&s.messages, fmt.aprintf("debug %s: %s", command, message, allocator = s.allocator))
			if command == "launch" || command == "initialize" {
				s.state = .Ended
			}
			return
		}
		handle_response(s, command, value)
	case "event":
		handle_event(s, json_string(value, "event"), value)
	case "request":
		// Reverse requests (runInTerminal, startDebugging) are not supported: answer so the
		// adapter does not wait.
		seq := json_int(value, "seq")
		s.seq += 1
		reply := fmt.tprintf(
			`{{"seq":%d,"type":"response","request_seq":%d,"success":false,"command":"%s","message":"not supported"}}`,
			s.seq,
			seq,
			json_string(value, "command"),
		)
		process.write(s.registry, s.process_id, jsonrpc.frame(reply, context.temp_allocator))
	}
}

@(private)
handle_response :: proc(s: ^Session, command: string, value: json.Value) {
	switch command {
	case "initialize":
		send_launch(s)
		free_launch(s)
	case "stackTrace":
		clear_stop(s)
		frames, _ := json_array(value, "body", "stackFrames")
		for f in frames {
			append(
				&s.frames,
				Frame {
					id = json_int(f, "id"),
					name = strings.clone(json_string(f, "name"), s.allocator),
					path = strings.clone(json_string(f, "source", "path"), s.allocator),
					line = json_int(f, "line"),
					col = json_int(f, "column"),
				},
			)
		}
		if len(s.frames) > 0 {
			request(s, "scopes", fmt.tprintf(`{{"frameId":%d}}`, s.frames[0].id))
		} else {
			s.stop_seq += 1
		}
	case "scopes":
		// The first scope that is cheap to read (Locals, usually).
		scopes, _ := json_array(value, "body", "scopes")
		for scope in scopes {
			if json_bool(scope, "expensive") {
				continue
			}
			if ref := json_int(scope, "variablesReference"); ref > 0 {
				request(s, "variables", fmt.tprintf(`{{"variablesReference":%d}}`, ref))
				return
			}
		}
		s.stop_seq += 1
	case "variables":
		items, _ := json_array(value, "body", "variables")
		for v in items {
			append(
				&s.variables,
				Variable {
					name = strings.clone(json_string(v, "name"), s.allocator),
					value = strings.clone(json_string(v, "value"), s.allocator),
					type = strings.clone(json_string(v, "type"), s.allocator),
				},
			)
		}
		s.stop_seq += 1
	}
}

@(private)
handle_event :: proc(s: ^Session, event: string, value: json.Value) {
	switch event {
	case "initialized":
		for path in s.breakpoints {
			send_breakpoints(s, path)
		}
		request(s, "setExceptionBreakpoints", `{"filters":[]}`)
		request(s, "configurationDone", `{}`)
		s.configured = true
		s.state = .Running
	case "stopped":
		s.state = .Stopped
		if id := json_int(value, "body", "threadId"); id != 0 {
			s.thread_id = id
		}
		delete(s.stop_reason, s.allocator)
		s.stop_reason = strings.clone(json_string(value, "body", "reason"), s.allocator)
		request(s, "stackTrace", fmt.tprintf(`{{"threadId":%d,"startFrame":0,"levels":50}}`, s.thread_id))
	case "continued":
		s.state = .Running
	case "thread":
		if s.thread_id == 0 {
			s.thread_id = json_int(value, "body", "threadId")
		}
	case "output":
		text := json_string(value, "body", "output")
		if json_string(value, "body", "category") != "telemetry" {
			append(&s.output, ..transmute([]u8)text)
		}
	case "exited":
		s.exit_code = json_int(value, "body", "exitCode")
	case "terminated":
		s.state = .Ended
		clear_stop(s)
	}
}

@(private)
clear_stop :: proc(s: ^Session) {
	for f in s.frames {
		delete(f.name, s.allocator)
		delete(f.path, s.allocator)
	}
	clear(&s.frames)
	for v in s.variables {
		delete(v.name, s.allocator)
		delete(v.value, s.allocator)
		delete(v.type, s.allocator)
	}
	clear(&s.variables)
}

// Adapters match source paths as the compiler wrote them: native separators on Windows.
@(private)
native_path :: proc(path: string) -> string {
	when ODIN_OS == .Windows {
		out, _ := strings.replace_all(path, "/", "\\", context.temp_allocator)
		return out
	} else {
		return path
	}
}

// --- JSON helpers -------------------------------------------------------------------------

@(private)
json_at :: proc(root: json.Value, keys: ..string) -> (json.Value, bool) {
	cur := root
	for key in keys {
		obj, ok := cur.(json.Object)
		if !ok {
			return nil, false
		}
		cur, ok = obj[key]
		if !ok {
			return nil, false
		}
	}
	return cur, true
}

@(private)
json_string :: proc(root: json.Value, keys: ..string) -> string {
	v, _ := json_at(root, ..keys)
	s, _ := v.(json.String)
	return string(s)
}

@(private)
json_int :: proc(root: json.Value, keys: ..string) -> int {
	v, _ := json_at(root, ..keys)
	#partial switch n in v {
	case json.Integer:
		return int(n)
	case json.Float:
		return int(n)
	}
	return 0
}

@(private)
json_bool :: proc(root: json.Value, keys: ..string) -> bool {
	v, _ := json_at(root, ..keys)
	b, _ := v.(json.Boolean)
	return bool(b)
}

@(private)
json_array :: proc(root: json.Value, keys: ..string) -> (json.Array, bool) {
	v, _ := json_at(root, ..keys)
	a, ok := v.(json.Array)
	return a, ok
}
