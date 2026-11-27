// Package jsonrpc provides shared JSON-RPC 2.0 envelopes and LSP Content-Length framing.
package jsonrpc

import "base:runtime"
import json "core:encoding/json"
import "core:fmt"
import "core:strconv"
import "core:strings"

Parser :: struct {
	data:      [dynamic]u8,
	cursor:    int,
	allocator: runtime.Allocator,
}

init :: proc(p: ^Parser, allocator := context.allocator) {
	p^ = {allocator = allocator}
	p.data.allocator = allocator
}

destroy :: proc(p: ^Parser) {
	delete(p.data)
	p^ = {}
}

feed :: proc(p: ^Parser, text: string) {
	append(&p.data, ..transmute([]u8)text)
}

// Returns one complete body. The caller owns `body`.
next :: proc(p: ^Parser, allocator := context.allocator) -> (body: string, ok: bool) {
	if p == nil || p.cursor >= len(p.data) {
		return "", false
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
	body = strings.clone(string(p.data[body_start:body_end]), allocator)
	p.cursor = body_end
	if p.cursor == len(p.data) {
		clear(&p.data)
		p.cursor = 0
	}
	return body, true
}

request :: proc(id: int, method, params_json: string, allocator := context.allocator) -> string {
	body := fmt.aprintf(
		`{{"jsonrpc":"2.0","id":%d,"method":"%s","params":%s}}`,
		id,
		method,
		params_json,
		allocator = context.temp_allocator,
	)
	return frame(body, allocator)
}

notification :: proc(method, params_json: string, allocator := context.allocator) -> string {
	body := fmt.aprintf(
		`{{"jsonrpc":"2.0","method":"%s","params":%s}}`,
		method,
		params_json,
		allocator = context.temp_allocator,
	)
	return frame(body, allocator)
}

frame :: proc(body: string, allocator := context.allocator) -> string {
	return fmt.aprintf("Content-Length: %d\r\n\r\n%s", len(body), body, allocator = allocator)
}

decode :: proc(body: string, allocator := context.allocator) -> (json.Value, bool) {
	value, err := json.parse(body, .JSON, true, allocator)
	return value, err == nil
}

destroy_value :: proc(value: json.Value, allocator := context.allocator) {
	json.destroy_value(value, allocator)
}
