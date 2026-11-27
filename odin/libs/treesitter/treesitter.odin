// Package treesitter binds the tree-sitter C runtime over FFI (ADR 0011): the runtime shared
// library and each grammar shared library are loaded at run time, so a missing runtime or grammar
// degrades to "no highlighting" instead of failing the editor.
package treesitter

import "core:dynlib"
import "core:fmt"
import "core:strings"

Node :: struct {
	ctx:  [4]u32,
	id:   rawptr,
	tree: rawptr,
}

Query_Capture :: struct {
	node:  Node,
	index: u32,
}

Query_Match :: struct {
	id:            u32,
	pattern_index: u16,
	capture_count: u16,
	captures:      [^]Query_Capture,
}

Query_Error :: enum u32 {
	None,
	Syntax,
	Node_Type,
	Field,
	Capture,
	Structure,
	Language,
}

Parser :: distinct rawptr
Tree :: distinct rawptr
Query :: distinct rawptr
Query_Cursor :: distinct rawptr

// Procedure table over the runtime shared library. Names follow `ts_<field>`.
Runtime :: struct {
	handle:                  dynlib.Library,
	parser_new:              proc "c" () -> Parser,
	parser_delete:           proc "c" (parser: Parser),
	parser_set_language:     proc "c" (parser: Parser, language: rawptr) -> bool,
	parser_parse_string:     proc "c" (parser: Parser, old_tree: Tree, text: [^]u8, length: u32) -> Tree,
	tree_delete:             proc "c" (tree: Tree),
	tree_root_node:          proc "c" (tree: Tree) -> Node,
	query_new:               proc "c" (
		language: rawptr,
		source: [^]u8,
		length: u32,
		error_offset: ^u32,
		error_type: ^Query_Error,
	) -> Query,
	query_delete:            proc "c" (query: Query),
	query_capture_name:      proc "c" (query: Query, index: u32, length: ^u32) -> [^]u8,
	query_cursor_new:        proc "c" () -> Query_Cursor,
	query_cursor_delete:     proc "c" (cursor: Query_Cursor),
	query_cursor_exec:       proc "c" (cursor: Query_Cursor, query: Query, node: Node),
	query_cursor_next_capture: proc "c" (cursor: Query_Cursor, match: ^Query_Match, capture_index: ^u32) -> bool,
	node_start_byte:         proc "c" (node: Node) -> u32,
	node_end_byte:           proc "c" (node: Node) -> u32,
	language_abi_version:    proc "c" (language: rawptr) -> u32,
}

Error :: enum {
	None,
	Runtime_Not_Found,
	Runtime_Symbol_Missing,
	Grammar_Not_Installed,
	Grammar_Symbol_Missing,
	Grammar_Abi_Incompatible,
	Query_Invalid,
	Parse_Failed,
}

// A loaded grammar compiled with its highlight query.
Language :: struct {
	grammar: dynlib.Library,
	pointer: rawptr,
	query:   Query,
}

// A highlight capture over the byte range [start, end) of the parsed text.
Capture_Span :: struct {
	start:         int,
	end:           int,
	capture:       u32,
	pattern_index: u16,
}

// Loads the runtime shared library at `path`. Every procedure is required.
load_runtime :: proc(path: string) -> (rt: Runtime, err: Error) {
	handle, loaded := dynlib.load_library(path)
	if !loaded {
		return {}, .Runtime_Not_Found
	}
	rt.handle = handle
	bind :: proc(handle: dynlib.Library, name: string, slot: ^$T) -> bool {
		address, found := dynlib.symbol_address(handle, name)
		if found {
			slot^ = (T)(address)
		}
		return found
	}
	ok :=
		bind(handle, "ts_parser_new", &rt.parser_new) &&
		bind(handle, "ts_parser_delete", &rt.parser_delete) &&
		bind(handle, "ts_parser_set_language", &rt.parser_set_language) &&
		bind(handle, "ts_parser_parse_string", &rt.parser_parse_string) &&
		bind(handle, "ts_tree_delete", &rt.tree_delete) &&
		bind(handle, "ts_tree_root_node", &rt.tree_root_node) &&
		bind(handle, "ts_query_new", &rt.query_new) &&
		bind(handle, "ts_query_delete", &rt.query_delete) &&
		bind(handle, "ts_query_capture_name_for_id", &rt.query_capture_name) &&
		bind(handle, "ts_query_cursor_new", &rt.query_cursor_new) &&
		bind(handle, "ts_query_cursor_delete", &rt.query_cursor_delete) &&
		bind(handle, "ts_query_cursor_exec", &rt.query_cursor_exec) &&
		bind(handle, "ts_query_cursor_next_capture", &rt.query_cursor_next_capture) &&
		bind(handle, "ts_node_start_byte", &rt.node_start_byte) &&
		bind(handle, "ts_node_end_byte", &rt.node_end_byte) &&
		bind(handle, "ts_language_abi_version", &rt.language_abi_version)
	if !ok {
		dynlib.unload_library(handle)
		return {}, .Runtime_Symbol_Missing
	}
	return rt, nil
}

unload_runtime :: proc(rt: ^Runtime) {
	if rt.handle != nil {
		dynlib.unload_library(rt.handle)
	}
	rt^ = {}
}

is_loaded :: proc(rt: ^Runtime) -> bool {
	return rt.handle != nil
}

// Path of the grammar shared library `lib<library>.dll` under `grammar_dir`; caller owns it.
grammar_library_path :: proc(grammar_dir, library: string, allocator := context.allocator) -> string {
	return fmt.aprintf("%s/lib%s.dll", grammar_dir, library, allocator = allocator)
}

// Loads a grammar and compiles `highlight_query` against it.
open_language :: proc(
	rt: ^Runtime,
	grammar_dir, library, symbol, highlight_query: string,
) -> (
	lang: Language,
	err: Error,
) {
	path := grammar_library_path(grammar_dir, library)
	defer delete(path)
	handle, loaded := dynlib.load_library(path)
	if !loaded {
		return {}, .Grammar_Not_Installed
	}
	address, found := dynlib.symbol_address(handle, symbol)
	if !found {
		dynlib.unload_library(handle)
		return {}, .Grammar_Symbol_Missing
	}
	// Grammar entry points take no arguments and return the TSLanguage pointer.
	pointer := (proc "c" () -> rawptr)(address)()
	version := rt.language_abi_version(pointer)
	if version < 13 || version > 15 {
		dynlib.unload_library(handle)
		return {}, .Grammar_Abi_Incompatible
	}

	offset: u32
	query_error: Query_Error
	query := rt.query_new(pointer, raw_data(highlight_query), u32(len(highlight_query)), &offset, &query_error)
	if query == nil {
		dynlib.unload_library(handle)
		return {}, .Query_Invalid
	}
	return {grammar = handle, pointer = pointer, query = query}, nil
}

close_language :: proc(rt: ^Runtime, lang: ^Language) {
	if lang.query != nil {
		rt.query_delete(lang.query)
	}
	if lang.grammar != nil {
		dynlib.unload_library(lang.grammar)
	}
	lang^ = {}
}

// Parses `text` and returns every highlight capture in document order. Caller owns the slice.
capture_spans :: proc(
	rt: ^Runtime,
	lang: ^Language,
	text: string,
	allocator := context.allocator,
) -> (
	spans: []Capture_Span,
	err: Error,
) {
	parser := rt.parser_new()
	defer rt.parser_delete(parser)
	if !rt.parser_set_language(parser, lang.pointer) {
		return nil, .Grammar_Abi_Incompatible
	}
	tree := rt.parser_parse_string(parser, nil, raw_data(text), u32(len(text)))
	if tree == nil {
		return nil, .Parse_Failed
	}
	defer rt.tree_delete(tree)

	cursor := rt.query_cursor_new()
	defer rt.query_cursor_delete(cursor)
	rt.query_cursor_exec(cursor, lang.query, rt.tree_root_node(tree))

	out := make([dynamic]Capture_Span, allocator)
	match: Query_Match
	capture_index: u32
	for rt.query_cursor_next_capture(cursor, &match, &capture_index) {
		capture := match.captures[capture_index]
		append(
			&out,
			Capture_Span {
				start = int(rt.node_start_byte(capture.node)),
				end = int(rt.node_end_byte(capture.node)),
				capture = capture.index,
				pattern_index = match.pattern_index,
			},
		)
	}
	return out[:], nil
}

// Name of capture `index` in the language's highlight query (a view into runtime memory).
capture_name :: proc(rt: ^Runtime, lang: ^Language, index: u32) -> string {
	length: u32
	name := rt.query_capture_name(lang.query, index, &length)
	if name == nil {
		return ""
	}
	return strings.string_from_ptr(name, int(length))
}
