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

Point :: struct {
	row:    u32,
	column: u32,
}

Range :: struct {
	start_point: Point,
	end_point:   Point,
	start_byte:  u32,
	end_byte:    u32,
}

Input_Edit :: struct {
	start_byte:    u32,
	old_end_byte:  u32,
	new_end_byte:  u32,
	start_point:   Point,
	old_end_point: Point,
	new_end_point: Point,
}

Tree_Cursor :: struct {
	tree:    rawptr,
	id:      rawptr,
	ctx:     [3]u32,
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
	query_cursor_next_match: proc "c" (cursor: Query_Cursor, match: ^Query_Match) -> bool,
	query_cursor_next_capture: proc "c" (cursor: Query_Cursor, match: ^Query_Match, capture_index: ^u32) -> bool,
	node_start_byte:         proc "c" (node: Node) -> u32,
	node_end_byte:           proc "c" (node: Node) -> u32,
	language_abi_version:    proc "c" (language: rawptr) -> u32,
	tree_edit:               proc "c" (tree: Tree, edit: ^Input_Edit),
	tree_get_changed_ranges: proc "c" (old_tree, new_tree: Tree, length: ^u32) -> [^]Range,
	query_cursor_set_byte_range: proc "c" (cursor: Query_Cursor, start, end: u32) -> bool,
	// `ts_current_free`: frees memory tree-sitter hands out (changed ranges).
	free:                    ^proc "c" (ptr: rawptr),
	query_pattern_count:     proc "c" (query: Query) -> u32,
	query_predicates_for_pattern: proc "c" (query: Query, pattern: u32, step_count: ^u32) -> [^]Query_Predicate_Step,
	query_string_value_for_id: proc "c" (query: Query, id: u32, length: ^u32) -> [^]u8,
	node_descendant_for_byte_range: proc "c" (node: Node, start, end: u32) -> Node,
	node_parent:             proc "c" (node: Node) -> Node,
	node_type:               proc "c" (node: Node) -> cstring,
	node_is_null:            proc "c" (node: Node) -> bool,
	node_is_named:           proc "c" (node: Node) -> bool,
	tree_cursor_new:         proc "c" (node: Node) -> Tree_Cursor,
	tree_cursor_delete:      proc "c" (cursor: ^Tree_Cursor),
	tree_cursor_current_node: proc "c" (cursor: ^Tree_Cursor) -> Node,
	tree_cursor_current_field_name: proc "c" (cursor: ^Tree_Cursor) -> cstring,
	tree_cursor_goto_parent: proc "c" (cursor: ^Tree_Cursor) -> bool,
	tree_cursor_goto_next_sibling: proc "c" (cursor: ^Tree_Cursor) -> bool,
	tree_cursor_goto_first_child: proc "c" (cursor: ^Tree_Cursor) -> bool,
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

// A loaded grammar compiled with its highlight query (and optional injections query).
Language :: struct {
	grammar:    dynlib.Library,
	pointer:    rawptr,
	query:      Query,
	// Text predicates per query pattern (see predicates.odin).
	predicates: [][dynamic]Predicate,
	injections: Query,
	injection_predicates: [][dynamic]Predicate,
}

// One injected range: highlight `content` [start, end) as `language`.
Injection_Region :: struct {
	language: string,
	start:    int,
	end:      int,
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
		bind(handle, "ts_query_cursor_next_match", &rt.query_cursor_next_match) &&
		bind(handle, "ts_query_cursor_next_capture", &rt.query_cursor_next_capture) &&
		bind(handle, "ts_node_start_byte", &rt.node_start_byte) &&
		bind(handle, "ts_node_end_byte", &rt.node_end_byte) &&
		bind(handle, "ts_language_abi_version", &rt.language_abi_version) &&
		bind(handle, "ts_tree_edit", &rt.tree_edit) &&
		bind(handle, "ts_tree_get_changed_ranges", &rt.tree_get_changed_ranges) &&
		bind(handle, "ts_query_cursor_set_byte_range", &rt.query_cursor_set_byte_range) &&
		bind(handle, "ts_current_free", &rt.free) &&
		bind(handle, "ts_query_pattern_count", &rt.query_pattern_count) &&
		bind(handle, "ts_query_predicates_for_pattern", &rt.query_predicates_for_pattern) &&
		bind(handle, "ts_query_string_value_for_id", &rt.query_string_value_for_id) &&
		bind(handle, "ts_node_descendant_for_byte_range", &rt.node_descendant_for_byte_range) &&
		bind(handle, "ts_node_parent", &rt.node_parent) &&
		bind(handle, "ts_node_type", &rt.node_type) &&
		bind(handle, "ts_node_is_null", &rt.node_is_null) &&
		bind(handle, "ts_node_is_named", &rt.node_is_named) &&
		bind(handle, "ts_tree_cursor_new", &rt.tree_cursor_new) &&
		bind(handle, "ts_tree_cursor_delete", &rt.tree_cursor_delete) &&
		bind(handle, "ts_tree_cursor_current_node", &rt.tree_cursor_current_node) &&
		bind(handle, "ts_tree_cursor_current_field_name", &rt.tree_cursor_current_field_name) &&
		bind(handle, "ts_tree_cursor_goto_parent", &rt.tree_cursor_goto_parent) &&
		bind(handle, "ts_tree_cursor_goto_next_sibling", &rt.tree_cursor_goto_next_sibling) &&
		bind(handle, "ts_tree_cursor_goto_first_child", &rt.tree_cursor_goto_first_child)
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

// Shared library suffix of this platform.
LIBRARY_SUFFIX :: ".dll" when ODIN_OS == .Windows else ".dylib" when ODIN_OS == .Darwin else ".so"

// Path of the grammar shared library `lib<library><suffix>` under `grammar_dir`; caller owns it.
grammar_library_path :: proc(grammar_dir, library: string, allocator := context.allocator) -> string {
	return fmt.aprintf("%s/lib%s%s", grammar_dir, library, LIBRARY_SUFFIX, allocator = allocator)
}

// Where an installed grammar's own highlight query lives: `<grammar_dir>/<library>/highlights.scm`.
grammar_query_path :: proc(grammar_dir, library: string, allocator := context.allocator) -> string {
	return fmt.aprintf("%s/%s/highlights.scm", grammar_dir, library, allocator = allocator)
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
	lang = {grammar = handle, pointer = pointer, query = query}
	load_predicates(rt, &lang)
	return lang, nil
}

close_language :: proc(rt: ^Runtime, lang: ^Language) {
	free_predicates(lang)
	if lang.injections != nil {
		rt.query_delete(lang.injections)
	}
	if lang.query != nil {
		rt.query_delete(lang.query)
	}
	if lang.grammar != nil {
		dynlib.unload_library(lang.grammar)
	}
	lang^ = {}
}

// Attaches an injections query (may fail without unloading the grammar). Empty source is a no-op.
set_injections_query :: proc(rt: ^Runtime, lang: ^Language, source: string) -> Error {
	if len(source) == 0 || lang.pointer == nil {
		return .None
	}
	if lang.injections != nil {
		free_predicates_list(&lang.injection_predicates)
		rt.query_delete(lang.injections)
		lang.injections = nil
	}
	offset: u32
	query_error: Query_Error
	query := rt.query_new(lang.pointer, raw_data(source), u32(len(source)), &offset, &query_error)
	if query == nil {
		return .Query_Invalid
	}
	lang.injections = query
	load_predicates_into(rt, query, &lang.injection_predicates)
	return .None
}

// Injection regions from `doc` using the language's injections query (temp allocator ok).
injection_regions :: proc(
	rt: ^Runtime,
	lang: ^Language,
	doc: ^Document,
	text: string,
	allocator := context.allocator,
) -> []Injection_Region {
	if lang.injections == nil || doc.tree == nil {
		return nil
	}
	cursor := rt.query_cursor_new()
	defer rt.query_cursor_delete(cursor)
	rt.query_cursor_exec(cursor, lang.injections, rt.tree_root_node(doc.tree))
	out := make([dynamic]Injection_Region, allocator)
	match: Query_Match
	for rt.query_cursor_next_match(cursor, &match) {
		if !predicates_hold_for(rt, lang.injection_predicates, &match, text) {
			continue
		}
		lang_name := pattern_set_value(rt, lang.injections, u32(match.pattern_index), "injection.language")
		content_start, content_end := -1, -1
		for i in 0 ..< int(match.capture_count) {
			c := match.captures[i]
			name := injection_capture_name(rt, lang, c.index)
			switch name {
			case "injection.language":
				if len(lang_name) == 0 {
					start := int(rt.node_start_byte(c.node))
					end := int(rt.node_end_byte(c.node))
					if start <= end && end <= len(text) {
						lang_name = strings.trim_space(text[start:end])
					}
				}
			case "injection.content":
				content_start = int(rt.node_start_byte(c.node))
				content_end = int(rt.node_end_byte(c.node))
			}
		}
		if len(lang_name) == 0 || content_start < 0 || content_end <= content_start {
			continue
		}
		append(&out, Injection_Region{language = strings.clone(lang_name, allocator), start = content_start, end = content_end})
	}
	return out[:]
}

@(private)
injection_capture_name :: proc(rt: ^Runtime, lang: ^Language, index: u32) -> string {
	length: u32
	name := rt.query_capture_name(lang.injections, index, &length)
	if name == nil {
		return ""
	}
	return strings.string_from_ptr(name, int(length))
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
	doc: Document
	defer close_document(rt, &doc)
	parse(rt, lang, &doc, text) or_return
	return captures_in_range(rt, lang, &doc, text, 0, len(text), allocator), nil
}

// A parse kept between edits: its parser and tree.
Document :: struct {
	parser: Parser,
	tree:   Tree,
}

close_document :: proc(rt: ^Runtime, doc: ^Document) {
	if doc.tree != nil {
		rt.tree_delete(doc.tree)
	}
	if doc.parser != nil {
		rt.parser_delete(doc.parser)
	}
	doc^ = {}
}

// Parses `text` from scratch into `doc` (replacing its tree).
parse :: proc(rt: ^Runtime, lang: ^Language, doc: ^Document, text: string) -> Error {
	if doc.parser == nil {
		doc.parser = rt.parser_new()
		if !rt.parser_set_language(doc.parser, lang.pointer) {
			rt.parser_delete(doc.parser)
			doc.parser = nil
			return .Grammar_Abi_Incompatible
		}
	}
	tree := rt.parser_parse_string(doc.parser, nil, raw_data(text), u32(len(text)))
	if tree == nil {
		return .Parse_Failed
	}
	if doc.tree != nil {
		rt.tree_delete(doc.tree)
	}
	doc.tree = tree
	return nil
}

// Applies `edit` to the kept tree and reparses `text` (the edited document) incrementally.
// Appends the byte ranges whose syntax changed to `changed`.
reparse :: proc(rt: ^Runtime, doc: ^Document, edit: Input_Edit, text: string, changed: ^[dynamic][2]int) -> Error {
	if doc.tree == nil || doc.parser == nil {
		return .Parse_Failed
	}
	e := edit
	rt.tree_edit(doc.tree, &e)
	tree := rt.parser_parse_string(doc.parser, doc.tree, raw_data(text), u32(len(text)))
	if tree == nil {
		return .Parse_Failed
	}
	count: u32
	ranges := rt.tree_get_changed_ranges(doc.tree, tree, &count)
	for i in 0 ..< int(count) {
		append(changed, [2]int{int(ranges[i].start_byte), int(ranges[i].end_byte)})
	}
	if ranges != nil {
		rt.free^(ranges)
	}
	rt.tree_delete(doc.tree)
	doc.tree = tree
	return nil
}

// Highlight captures of matches that intersect bytes [start, end), in document order. `text` is
// the parsed text (for the query's text predicates).
captures_in_range :: proc(
	rt: ^Runtime,
	lang: ^Language,
	doc: ^Document,
	text: string,
	start, end: int,
	allocator := context.allocator,
) -> []Capture_Span {
	cursor := rt.query_cursor_new()
	defer rt.query_cursor_delete(cursor)
	rt.query_cursor_set_byte_range(cursor, u32(start), u32(end))
	rt.query_cursor_exec(cursor, lang.query, rt.tree_root_node(doc.tree))
	out := make([dynamic]Capture_Span, allocator)
	match: Query_Match
	capture_index: u32
	for rt.query_cursor_next_capture(cursor, &match, &capture_index) {
		if !predicates_hold(rt, lang, &match, text) {
			continue
		}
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
	return out[:]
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

// A syntax node enclosing a position: its node type (a view into the grammar's static names)
// and byte range.
Ancestor :: struct {
	kind:       string,
	start, end: int,
}

// Named nodes enclosing byte `at` in `doc`, innermost first, the root excluded.
ancestors_at :: proc(rt: ^Runtime, doc: ^Document, at: int, out: ^[dynamic]Ancestor) {
	if doc.tree == nil {
		return
	}
	root := rt.tree_root_node(doc.tree)
	node := rt.node_descendant_for_byte_range(root, u32(at), u32(at))
	for !rt.node_is_null(node) {
		parent := rt.node_parent(node)
		if rt.node_is_null(parent) {
			break
		}
		if rt.node_is_named(node) {
			append(out, Ancestor{kind = string(rt.node_type(node)), start = int(rt.node_start_byte(node)), end = int(rt.node_end_byte(node))})
		}
		node = parent
	}
}

// A named node of a parse, flattened: its type, the field it fills in its parent (empty when
// none), and its byte range. Strings view the grammar's static names.
Node_Info :: struct {
	kind:       string,
	field:      string,
	start, end: int,
}

// Every named node of `doc`, in document (pre-)order.
flatten :: proc(rt: ^Runtime, doc: ^Document, out: ^[dynamic]Node_Info) {
	if doc.tree == nil {
		return
	}
	cursor := rt.tree_cursor_new(rt.tree_root_node(doc.tree))
	defer rt.tree_cursor_delete(&cursor)
	for {
		node := rt.tree_cursor_current_node(&cursor)
		if rt.node_is_named(node) {
			append(out, Node_Info {
				kind = string(rt.node_type(node)),
				field = string(rt.tree_cursor_current_field_name(&cursor)),
				start = int(rt.node_start_byte(node)),
				end = int(rt.node_end_byte(node)),
			})
		}
		if rt.tree_cursor_goto_first_child(&cursor) {
			continue
		}
		for !rt.tree_cursor_goto_next_sibling(&cursor) {
			if !rt.tree_cursor_goto_parent(&cursor) {
				return
			}
		}
	}
}
