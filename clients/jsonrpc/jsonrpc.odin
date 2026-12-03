// Package jsonrpc provides shared JSON-RPC 2.0 envelopes and LSP Content-Length framing.
package jsonrpc

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:strconv"
import "core:strings"

// How messages are delimited on the stream: LSP and DAP use `Content-Length` headers; ACP
// (Agent Client Protocol) sends one JSON object per line.
Framing :: enum {
	Content_Length,
	Line,
}

Parser :: struct {
	data:      [dynamic]u8,
	cursor:    int,
	allocator: runtime.Allocator,
	framing:   Framing,
}

init :: proc(p: ^Parser, allocator := context.allocator, framing := Framing.Content_Length) {
	p^ = {allocator = allocator, framing = framing}
	p.data.allocator = allocator
}

destroy :: proc(p: ^Parser) {
	delete(p.data)
	p^ = {}
}

feed :: proc(p: ^Parser, text: string) {
	append(&p.data, ..transmute([]u8)text)
}

// Drop JSON-RPC bodies larger than this so a multi-MB completion dump cannot freeze the UI on parse.
MAX_BODY_BYTES :: 1_048_576

// Returns one complete body. The caller owns `body`.
next :: proc(p: ^Parser, allocator := context.allocator) -> (body: string, ok: bool) {
	if p == nil || p.cursor >= len(p.data) {
		return "", false
	}
	if p.framing == .Line {
		return next_line(p, allocator)
	}
	remaining := string(p.data[p.cursor:])
	header_end := strings.index(remaining, "\r\n\r\n")
	if header_end < 0 {
		return "", false
	}
	content_length := -1
	for line in strings.split(remaining[:header_end], "\r\n", context.temp_allocator) {
		PREFIX :: "Content-Length:"
		if strings.has_prefix(line, PREFIX) {
			value := strings.trim_space(line[len(PREFIX):])
			n, parsed := strconv.parse_int(value)
			if !parsed || n < 0 {
				return "", false
			}
			content_length = n
		}
	}
	if content_length < 0 {
		return "", false
	}
	body_start := p.cursor + header_end + len("\r\n\r\n")
	body_end := body_start + content_length
	if body_end > len(p.data) {
		return "", false
	}
	oversized := content_length > MAX_BODY_BYTES
	if !oversized {
		body = strings.clone(string(p.data[body_start:body_end]), allocator)
	}
	p.cursor = body_end
	if p.cursor == len(p.data) {
		clear(&p.data)
		p.cursor = 0
	}
	if oversized {
		// Drop the frame and keep scanning so one huge completion cannot stall the stream.
		return next(p, allocator)
	}
	return body, true
}

// One newline-delimited message. Lines that are not JSON objects (a CLI banner or log line on
// stdout) are skipped.
@(private)
next_line :: proc(p: ^Parser, allocator := context.allocator) -> (body: string, ok: bool) {
	for p.cursor < len(p.data) {
		rest := string(p.data[p.cursor:])
		end := strings.index_byte(rest, '\n')
		if end < 0 {
			return "", false
		}
		line := strings.trim_space(rest[:end])
		found := strings.has_prefix(line, "{")
		if found {
			body = strings.clone(line, allocator)
		}
		p.cursor += end + 1
		if p.cursor == len(p.data) {
			clear(&p.data)
			p.cursor = 0
		}
		if found {
			return body, true
		}
	}
	return "", false
}

request :: proc(id: int, method, params_json: string, allocator := context.allocator, framing := Framing.Content_Length) -> string {
	body := fmt.aprintf(
		`{{"jsonrpc":"2.0","id":%d,"method":"%s","params":%s}}`,
		id,
		method,
		params_json,
		allocator = context.temp_allocator,
	)
	return frame(body, allocator, framing)
}

notification :: proc(method, params_json: string, allocator := context.allocator, framing := Framing.Content_Length) -> string {
	body := fmt.aprintf(
		`{{"jsonrpc":"2.0","method":"%s","params":%s}}`,
		method,
		params_json,
		allocator = context.temp_allocator,
	)
	return frame(body, allocator, framing)
}

frame :: proc(body: string, allocator := context.allocator, framing := Framing.Content_Length) -> string {
	if framing == .Line {
		return strings.concatenate({body, "\n"}, allocator)
	}
	return fmt.aprintf("Content-Length: %d\r\n\r\n%s", len(body), body, allocator = allocator)
}

decode :: proc(body: string, allocator := context.allocator) -> (json.Value, bool) {
	value, err := json.parse(body, .JSON, true, allocator)
	return value, err == nil
}

destroy_value :: proc(value: json.Value, allocator := context.allocator) {
	json.destroy_value(value, allocator)
}

// Response to a server-initiated request. `id_json` is the request id already encoded as JSON
// (a number or a quoted string); `result_json` is the encoded result.
response :: proc(id_json, result_json: string, allocator := context.allocator, framing := Framing.Content_Length) -> string {
	body := fmt.aprintf(
		`{{"jsonrpc":"2.0","id":%s,"result":%s}}`,
		id_json,
		result_json,
		allocator = context.temp_allocator,
	)
	return frame(body, allocator, framing)
}

// Writes `s` as a JSON string literal (RFC 8259 escaping; non-ASCII passes through as UTF-8).
write_quoted :: proc(b: ^strings.Builder, s: string) {
	hex := "0123456789abcdef"
	strings.write_byte(b, '"')
	for i in 0 ..< len(s) {
		c := s[i]
		switch c {
		case '"':
			strings.write_string(b, `\"`)
		case 0x5c: // backslash
			strings.write_string(b, `\\`)
		case '\n':
			strings.write_string(b, `\n`)
		case '\r':
			strings.write_string(b, `\r`)
		case '\t':
			strings.write_string(b, `\t`)
		case 0x00 ..< 0x20, 0x7f:
			strings.write_string(b, `\u00`)
			strings.write_byte(b, hex[c >> 4])
			strings.write_byte(b, hex[c & 0xf])
		case:
			strings.write_byte(b, c)
		}
	}
	strings.write_byte(b, '"')
}

// `s` as a JSON string literal.
quote :: proc(s: string, allocator := context.allocator) -> string {
	b := strings.builder_make(0, len(s) + 2, allocator)
	write_quoted(&b, s)
	return strings.to_string(b)
}
