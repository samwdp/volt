// Package dap_client speaks the Debug Adapter Protocol to one adapter process over stdio or TCP
// (Content-Length framing, shared with the LSP client). It drives launch or attach, syncs
// breakpoints (with condition / hit / logpoint fields), and on every stop fetches threads,
// the selected stack frame and its locals. Evaluate / expand / thread and frame switches are
// async: the caller polls, then reads the updated session fields.
package dap_client

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:time"
import "clients:jsonrpc"
import "libs:process"

Transport :: enum {
	Stdio,
	Tcp,
}

TCP_CONNECT_TIMEOUT :: 5 * time.Second
TCP_CONNECT_RETRY :: 50 * time.Millisecond

State :: enum {
	// Waiting for the initialize/launch (or attach) handshake.
	Starting,
	Running,
	Stopped,
	// The debuggee or the adapter ended.
	Ended,
}

Request_Kind :: enum {
	Launch,
	Attach,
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
	// 0 for the scope's direct children; deeper after expand.
	depth: int,
	// Non-zero: children can be fetched with `expand`.
	ref:   int,
	// True once this ref's children were requested (keeps the tree open across steps when possible).
	expanded: bool,
}

Thread :: struct {
	id:   int,
	name: string,
}

// One source breakpoint as sent to `setBreakpoints` (one-based line).
Source_Breakpoint :: struct {
	line:           int,
	condition:      string,
	hit_condition:  string,
	log_message:    string,
}

Launch :: struct {
	program: string,
	args:    []string,
	cwd:     string,
	// DAP `type` field (empty → "volt"). Use "coreclr" for netcoredbg/sharpdbg.
	type:    string,
	// Adapter-specific extra launch fields as a JSON object body without braces (may be empty).
	extra:   string,
}

Attach :: struct {
	process_id: int,
	cwd:        string,
	extra:      string,
}

Eval_Result :: struct {
	expression: string,
	result:     string,
	type:       string,
	ref:        int,
	ok:         bool,
}

Session :: struct {
	registry:     ^process.Process_Registry,
	process_id:   process.Owned_Process_Id,
	transport:    Transport,
	tcp:          net.TCP_Socket,
	tcp_open:     bool,
	rpc:          jsonrpc.Parser,
	allocator:    runtime.Allocator,
	seq:          int,
	state:        State,
	request_kind: Request_Kind,
	launch:       Launch, // owned copy until sent
	attach:       Attach, // owned copy until sent
	// Commands of requests in flight, by seq.
	pending:      map[int]string,
	// Extra payload for in-flight requests (owned), keyed by seq: evaluate expression, expand ref, …
	pending_detail: map[int]string,
	// Breakpoints per path (one-based), sent after `initialized` and on every change.
	breakpoints:  map[string][dynamic]Source_Breakpoint,
	configured:   bool,
	thread_id:    int,
	frame_index:  int,
	stop_reason:  string,
	frames:       [dynamic]Frame,
	variables:    [dynamic]Variable,
	threads:      [dynamic]Thread,
	// Bumps each time frames/variables are refreshed after a stop (or frame switch).
	stop_seq:     int,
	// Bumps when threads are refreshed.
	threads_seq:  int,
	// Last evaluate result; bumps `eval_seq`.
	eval:         Eval_Result,
	eval_seq:     int,
	// Program output (stdout/stderr/console categories) and adapter errors.
	output:       [dynamic]u8,
	// Errors to surface (failed requests); drained by the caller.
	messages:     [dynamic]string,
	exit_code:    int,
}

// Starts the adapter `program args` over stdio and sends `initialize`; the launch goes out when it answers.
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
	return start_with_transport(registry, program, args, .Stdio, "", 0, launch, {}, .Launch, workspace, allocator)
}

// Like `start`, but the DAP framing runs over TCP after the adapter process is launched.
start_tcp :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	host: string,
	port: int,
	launch: Launch,
	workspace: process.Workspace_Tag,
	allocator := context.allocator,
) -> (
	session: ^Session,
	ok: bool,
) {
	return start_with_transport(registry, program, args, .Tcp, host, port, launch, {}, .Launch, workspace, allocator)
}

// Like `start`, but sends `attach` after initialize (processId + optional extra fields).
start_attach :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	attach: Attach,
	workspace: process.Workspace_Tag,
	allocator := context.allocator,
) -> (
	session: ^Session,
	ok: bool,
) {
	return start_with_transport(registry, program, args, .Stdio, "", 0, {}, attach, .Attach, workspace, allocator)
}

start_attach_tcp :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	host: string,
	port: int,
	attach: Attach,
	workspace: process.Workspace_Tag,
	allocator := context.allocator,
) -> (
	session: ^Session,
	ok: bool,
) {
	return start_with_transport(registry, program, args, .Tcp, host, port, {}, attach, .Attach, workspace, allocator)
}

@(private)
start_with_transport :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	transport: Transport,
	host: string,
	port: int,
	launch: Launch,
	attach: Attach,
	kind: Request_Kind,
	workspace: process.Workspace_Tag,
	allocator: runtime.Allocator,
) -> (
	session: ^Session,
	ok: bool,
) {
	cwd := launch.cwd if kind == .Launch else attach.cwd
	session, ok = begin(registry, program, args, cwd, workspace, transport, host, port, allocator)
	if !ok {
		return nil, false
	}
	session.request_kind = kind
	if kind == .Launch {
		session.launch = {
			program = strings.clone(launch.program, allocator),
			cwd     = strings.clone(launch.cwd, allocator),
			type    = strings.clone(launch.type, allocator),
			extra   = strings.clone(launch.extra, allocator),
			args    = make([]string, len(launch.args), allocator),
		}
		for arg, i in launch.args {
			session.launch.args[i] = strings.clone(arg, allocator)
		}
	} else {
		session.attach = {
			process_id = attach.process_id,
			cwd        = strings.clone(attach.cwd, allocator),
			extra      = strings.clone(attach.extra, allocator),
		}
	}
	request(
		session,
		"initialize",
		`{"clientID":"volt","clientName":"Volt","adapterID":"volt","linesStartAt1":true,"columnsStartAt1":true,"pathFormat":"path","supportsRunInTerminalRequest":false,"supportsVariableType":true}`,
	)
	return session, true
}

@(private)
begin :: proc(
	registry: ^process.Process_Registry,
	program: string,
	args: []string,
	cwd: string,
	workspace: process.Workspace_Tag,
	transport: Transport,
	host: string,
	port: int,
	allocator: runtime.Allocator,
) -> (
	session: ^Session,
	ok: bool,
) {
	id := process.launch(registry, {program = program, args = args, workspace = workspace, cwd = cwd}) or_return
	session = new(Session, allocator)
	session.registry = registry
	session.process_id = id
	session.transport = transport
	session.allocator = allocator
	session.pending = make(map[int]string, allocator)
	session.pending_detail = make(map[int]string, allocator)
	session.breakpoints = make(map[string][dynamic]Source_Breakpoint, allocator)
	session.frames.allocator = allocator
	session.variables.allocator = allocator
	session.threads.allocator = allocator
	session.output.allocator = allocator
	session.messages.allocator = allocator
	jsonrpc.init(&session.rpc, allocator)
	if transport == .Tcp {
		sock, connected := dial_tcp_retry(host if len(host) > 0 else "127.0.0.1", port if port > 0 else 13000)
		if !connected {
			process.terminate(registry, id)
			jsonrpc.destroy(&session.rpc)
			free(session, allocator)
			return nil, false
		}
		_ = net.set_blocking(sock, false)
		session.tcp = sock
		session.tcp_open = true
	}
	return session, true
}

@(private)
dial_tcp_retry :: proc(host: string, port: int) -> (net.TCP_Socket, bool) {
	deadline := time.tick_now()
	for time.tick_since(deadline) < TCP_CONNECT_TIMEOUT {
		sock, err := net.dial_tcp(host, port)
		if err == nil {
			return sock, true
		}
		time.sleep(TCP_CONNECT_RETRY)
	}
	return 0, false
}

destroy :: proc(s: ^Session) {
	if s == nil {
		return
	}
	context.allocator = s.allocator
	if s.state != .Ended {
		request(s, "disconnect", `{"terminateDebuggee":true}`)
	}
	if s.tcp_open {
		net.close(s.tcp)
		s.tcp_open = false
	}
	process.terminate(s.registry, s.process_id)
	jsonrpc.destroy(&s.rpc)
	for _, command in s.pending {
		delete(command)
	}
	delete(s.pending)
	for _, detail in s.pending_detail {
		delete(detail)
	}
	delete(s.pending_detail)
	for path, bps in s.breakpoints {
		delete(path)
		delete(bps)
	}
	delete(s.breakpoints)
	clear_stop(s)
	clear_threads(s)
	delete(s.frames)
	delete(s.variables)
	delete(s.threads)
	delete(s.output)
	for m in s.messages {
		delete(m)
	}
	delete(s.messages)
	free_launch(s)
	free_attach(s)
	delete(s.stop_reason)
	delete(s.eval.expression)
	delete(s.eval.result)
	delete(s.eval.type)
	free(s)
}

@(private)
free_launch :: proc(s: ^Session) {
	delete(s.launch.program)
	delete(s.launch.cwd)
	delete(s.launch.type)
	delete(s.launch.extra)
	for arg in s.launch.args {
		delete(arg)
	}
	delete(s.launch.args)
	s.launch = {}
}

@(private)
free_attach :: proc(s: ^Session) {
	delete(s.attach.cwd)
	delete(s.attach.extra)
	s.attach = {}
}

// Reads adapter output and handles every complete message.
poll :: proc(s: ^Session) {
	context.allocator = s.allocator
	text := ""
	ok := false
	if s.transport == .Tcp && s.tcp_open {
		text, ok = recv_tcp_available(s)
	} else {
		text, ok = process.drain_stdout(s.registry, s.process_id, context.temp_allocator, &s.output)
	}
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
		if s.tcp_open {
			net.close(s.tcp)
			s.tcp_open = false
		}
	}
}

@(private)
recv_tcp_available :: proc(s: ^Session) -> (string, bool) {
	buf: [8192]u8
	n, err := net.recv_tcp(s.tcp, buf[:])
	if err == .Would_Block || err == .Timeout {
		return "", true
	}
	if err != nil || n == 0 {
		s.state = .Ended
		if s.tcp_open {
			net.close(s.tcp)
			s.tcp_open = false
		}
		return "", true
	}
	return strings.clone_from_bytes(buf[:n], context.temp_allocator), true
}

// Replaces the breakpoints of `path` and tells the adapter once configured.
set_breakpoints :: proc(s: ^Session, path: string, bps: []Source_Breakpoint) {
	context.allocator = s.allocator
	key := path
	if existing, found := s.breakpoints[path]; found {
		clear(&existing)
		append(&existing, ..bps)
		s.breakpoints[path] = existing
	} else {
		list := make([dynamic]Source_Breakpoint)
		append(&list, ..bps)
		key = strings.clone(path)
		s.breakpoints[key] = list
	}
	if s.configured {
		send_breakpoints(s, key)
	}
}

// Convenience: lines only (no condition / hit / log).
set_breakpoint_lines :: proc(s: ^Session, path: string, lines: []int) {
	bps := make([]Source_Breakpoint, len(lines), context.temp_allocator)
	for line, i in lines {
		bps[i] = {line = line}
	}
	set_breakpoints(s, path, bps)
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

// Asks the adapter to break into the running program. False when not `.Running`.
pause :: proc(s: ^Session) -> bool {
	if s.state != .Running {
		return false
	}
	request(s, "pause", fmt.tprintf(`{{"threadId":%d}}`, s.thread_id if s.thread_id != 0 else 1))
	return true
}

// One-shot evaluate in the selected frame (`context` is DAP's evaluate context: repl/watch/hover/clipboard).
evaluate :: proc(s: ^Session, expression: string, eval_context := "repl") -> bool {
	if s.state != .Stopped || len(strings.trim_space(expression)) == 0 {
		return false
	}
	frame_id := 0
	if s.frame_index >= 0 && s.frame_index < len(s.frames) {
		frame_id = s.frames[s.frame_index].id
	} else if len(s.frames) > 0 {
		frame_id = s.frames[0].id
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"expression":`)
	jsonrpc.write_quoted(&b, expression)
	fmt.sbprintf(&b, `,"frameId":%d,"context":`, frame_id)
	jsonrpc.write_quoted(&b, eval_context)
	strings.write_byte(&b, '}')
	seq := request(s, "evaluate", strings.to_string(b))
	s.pending_detail[seq] = strings.clone(expression, s.allocator)
	return true
}

// Fetches children of `variables_reference` and appends them under the matching variable.
expand :: proc(s: ^Session, variables_reference: int) -> bool {
	if s.state != .Stopped || variables_reference <= 0 {
		return false
	}
	for &v in s.variables {
		if v.ref == variables_reference {
			if v.expanded {
				return true
			}
			v.expanded = true
			break
		}
	}
	seq := request(s, "variables", fmt.tprintf(`{{"variablesReference":%d}}`, variables_reference))
	s.pending_detail[seq] = fmt.aprintf("expand:%d", variables_reference, allocator = s.allocator)
	return true
}

// Removes children of `variables_reference` from the locals list and clears its expanded flag.
collapse :: proc(s: ^Session, variables_reference: int) -> bool {
	if s.state != .Stopped || variables_reference <= 0 {
		return false
	}
	parent_i := -1
	parent_depth := 0
	for v, i in s.variables {
		if v.ref == variables_reference {
			if !v.expanded {
				return true
			}
			parent_i = i
			parent_depth = v.depth
			break
		}
	}
	if parent_i < 0 {
		return false
	}
	s.variables[parent_i].expanded = false
	start := parent_i + 1
	end := start
	for end < len(s.variables) && s.variables[end].depth > parent_depth {
		end += 1
	}
	if end > start {
		for i in start ..< end {
			delete(s.variables[i].name, s.allocator)
			delete(s.variables[i].value, s.allocator)
			delete(s.variables[i].type, s.allocator)
		}
		old := s.variables[:]
		kept := make([dynamic]Variable, 0, len(old) - (end - start), s.allocator)
		append(&kept, ..old[:start])
		append(&kept, ..old[end:])
		delete(s.variables)
		s.variables = kept
	}
	s.stop_seq += 1
	return true
}

// Asks the adapter for its thread list.
refresh_threads :: proc(s: ^Session) {
	request(s, "threads", `{}`)
}

// Selects a thread and re-fetches its stack (keeps the session stopped).
select_thread :: proc(s: ^Session, thread_id: int) -> bool {
	if s.state != .Stopped || thread_id == 0 {
		return false
	}
	s.thread_id = thread_id
	s.frame_index = 0
	request(s, "stackTrace", fmt.tprintf(`{{"threadId":%d,"startFrame":0,"levels":50}}`, s.thread_id))
	return true
}

// Selects a stack frame and re-fetches its scopes/locals.
select_frame :: proc(s: ^Session, frame_index: int) -> bool {
	if s.state != .Stopped || frame_index < 0 || frame_index >= len(s.frames) {
		return false
	}
	s.frame_index = frame_index
	clear_variables(s)
	request(s, "scopes", fmt.tprintf(`{{"frameId":%d}}`, s.frames[frame_index].id))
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
	write_framed(s, jsonrpc.frame(body, context.temp_allocator))
	s.pending[s.seq] = strings.clone(command, s.allocator)
	return s.seq
}

@(private)
write_framed :: proc(s: ^Session, framed: string) {
	if s.transport == .Tcp && s.tcp_open {
		data := transmute([]u8)framed
		for len(data) > 0 {
			n, err := net.send_tcp(s.tcp, data)
			if err != nil || n <= 0 {
				s.state = .Ended
				return
			}
			data = data[n:]
		}
		return
	}
	process.write(s.registry, s.process_id, framed)
}

@(private)
send_breakpoints :: proc(s: ^Session, path: string) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"source":{"path":`)
	jsonrpc.write_quoted(&b, native_path(path))
	strings.write_string(&b, `},"breakpoints":[`)
	for bp, i in s.breakpoints[path] {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		fmt.sbprintf(&b, `{{"line":%d`, bp.line)
		if len(bp.condition) > 0 {
			strings.write_string(&b, `,"condition":`)
			jsonrpc.write_quoted(&b, bp.condition)
		}
		if len(bp.hit_condition) > 0 {
			strings.write_string(&b, `,"hitCondition":`)
			jsonrpc.write_quoted(&b, bp.hit_condition)
		}
		if len(bp.log_message) > 0 {
			strings.write_string(&b, `,"logMessage":`)
			jsonrpc.write_quoted(&b, bp.log_message)
		}
		strings.write_byte(&b, '}')
	}
	strings.write_string(&b, `]}`)
	request(s, "setBreakpoints", strings.to_string(b))
}

@(private)
send_launch :: proc(s: ^Session) {
	b := strings.builder_make(context.temp_allocator)
	type_name := s.launch.type if len(s.launch.type) > 0 else "volt"
	strings.write_string(&b, `{"name":"volt","type":`)
	jsonrpc.write_quoted(&b, type_name)
	strings.write_string(&b, `,"request":"launch","program":`)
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
send_attach :: proc(s: ^Session) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"name":"volt","type":"volt","request":"attach"`)
	if s.attach.process_id != 0 {
		fmt.sbprintf(&b, `,"processId":%d`, s.attach.process_id)
	}
	if len(s.attach.cwd) > 0 {
		strings.write_string(&b, `,"cwd":`)
		jsonrpc.write_quoted(&b, native_path(s.attach.cwd))
	}
	if len(s.attach.extra) > 0 {
		strings.write_byte(&b, ',')
		strings.write_string(&b, s.attach.extra)
	}
	strings.write_byte(&b, '}')
	request(s, "attach", strings.to_string(b))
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
		detail := s.pending_detail[seq]
		delete_key(&s.pending, seq)
		delete_key(&s.pending_detail, seq)
		defer {
			delete(command, s.allocator)
			delete(detail, s.allocator)
		}
		if !json_bool(value, "success") {
			message := json_string(value, "message")
			if more := json_string(value, "body", "error", "format"); len(more) > 0 {
				message = more
			}
			if command == "evaluate" {
				delete(s.eval.expression)
				delete(s.eval.result)
				delete(s.eval.type)
				s.eval = {
					expression = strings.clone(detail if len(detail) > 0 else "", s.allocator),
					result     = strings.clone(message if len(message) > 0 else "evaluate failed", s.allocator),
					ok         = false,
				}
				s.eval_seq += 1
			} else {
				append(&s.messages, fmt.aprintf("debug %s: %s", command, message, allocator = s.allocator))
			}
			if command == "launch" || command == "attach" || command == "initialize" {
				s.state = .Ended
			}
			return
		}
		handle_response(s, command, detail, value)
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
		write_framed(s, jsonrpc.frame(reply, context.temp_allocator))
	}
}

@(private)
handle_response :: proc(s: ^Session, command, detail: string, value: json.Value) {
	switch command {
	case "initialize":
		switch s.request_kind {
		case .Launch:
			send_launch(s)
			free_launch(s)
		case .Attach:
			send_attach(s)
			free_attach(s)
		}
	case "stackTrace":
		clear_frames(s)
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
		if s.frame_index >= len(s.frames) {
			s.frame_index = 0
		}
		if len(s.frames) > 0 {
			request(s, "scopes", fmt.tprintf(`{{"frameId":%d}}`, s.frames[s.frame_index].id))
		} else {
			clear_variables(s)
			s.stop_seq += 1
		}
	case "scopes":
		scopes, _ := json_array(value, "body", "scopes")
		for scope in scopes {
			if json_bool(scope, "expensive") {
				continue
			}
			if ref := json_int(scope, "variablesReference"); ref > 0 {
				seq := request(s, "variables", fmt.tprintf(`{{"variablesReference":%d}}`, ref))
				s.pending_detail[seq] = strings.clone("root", s.allocator)
				return
			}
		}
		clear_variables(s)
		s.stop_seq += 1
	case "variables":
		items, _ := json_array(value, "body", "variables")
		if strings.has_prefix(detail, "expand:") {
			ref, _ := strconv.parse_int(detail[len("expand:"):])
			parent_depth := 0
			insert_at := len(s.variables)
			for v, i in s.variables {
				if v.ref == ref {
					parent_depth = v.depth
					insert_at = i + 1
					// Skip past any already-inserted children.
					for insert_at < len(s.variables) && s.variables[insert_at].depth > parent_depth {
						insert_at += 1
					}
					break
				}
			}
			children := make([dynamic]Variable, context.temp_allocator)
			for v in items {
				append(
					&children,
					Variable {
						name = strings.clone(json_string(v, "name"), s.allocator),
						value = strings.clone(json_string(v, "value"), s.allocator),
						type = strings.clone(json_string(v, "type"), s.allocator),
						depth = parent_depth + 1,
						ref = json_int(v, "variablesReference"),
					},
				)
			}
			inject_variables(s, insert_at, children[:])
			s.stop_seq += 1
			return
		}
		clear_variables(s)
		for v in items {
			append(
				&s.variables,
				Variable {
					name = strings.clone(json_string(v, "name"), s.allocator),
					value = strings.clone(json_string(v, "value"), s.allocator),
					type = strings.clone(json_string(v, "type"), s.allocator),
					ref = json_int(v, "variablesReference"),
				},
			)
		}
		s.stop_seq += 1
	case "evaluate":
		delete(s.eval.expression)
		delete(s.eval.result)
		delete(s.eval.type)
		s.eval = {
			expression = strings.clone(detail, s.allocator),
			result     = strings.clone(json_string(value, "body", "result"), s.allocator),
			type       = strings.clone(json_string(value, "body", "type"), s.allocator),
			ref        = json_int(value, "body", "variablesReference"),
			ok         = true,
		}
		s.eval_seq += 1
	case "threads":
		clear_threads(s)
		threads, _ := json_array(value, "body", "threads")
		for t in threads {
			append(
				&s.threads,
				Thread {
					id = json_int(t, "id"),
					name = strings.clone(json_string(t, "name"), s.allocator),
				},
			)
		}
		s.threads_seq += 1
	}
}

@(private)
inject_variables :: proc(s: ^Session, at: int, children: []Variable) {
	if len(children) == 0 {
		return
	}
	old := s.variables[:]
	new_list := make([dynamic]Variable, 0, len(old) + len(children), s.allocator)
	append(&new_list, ..old[:at])
	append(&new_list, ..children)
	append(&new_list, ..old[at:])
	delete(s.variables)
	s.variables = new_list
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
		s.frame_index = 0
		refresh_threads(s)
		request(s, "stackTrace", fmt.tprintf(`{{"threadId":%d,"startFrame":0,"levels":50}}`, s.thread_id))
	case "continued":
		s.state = .Running
	case "thread":
		if s.thread_id == 0 {
			s.thread_id = json_int(value, "body", "threadId")
		}
		refresh_threads(s)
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
clear_frames :: proc(s: ^Session) {
	for f in s.frames {
		delete(f.name, s.allocator)
		delete(f.path, s.allocator)
	}
	clear(&s.frames)
}

@(private)
clear_variables :: proc(s: ^Session) {
	for v in s.variables {
		delete(v.name, s.allocator)
		delete(v.value, s.allocator)
		delete(v.type, s.allocator)
	}
	clear(&s.variables)
}

@(private)
clear_threads :: proc(s: ^Session) {
	for t in s.threads {
		delete(t.name, s.allocator)
	}
	clear(&s.threads)
}

@(private)
clear_stop :: proc(s: ^Session) {
	clear_frames(s)
	clear_variables(s)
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
