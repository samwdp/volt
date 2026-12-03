package editor

import "core:strings"
import "libs:buffer"
import "libs:model"
import "libs:syntax"
import "libs:treesitter"

// Syntax context (Rust `treesittercontext_headerline.rs`, `_ghosttext.rs`, `_shared.rs`): labels
// for the blocks enclosing the Buffer cursor.
// - Sticky header: cursor ancestors whose header scrolled above the Pane top, outermost first.
// - Ghost text: cursor ancestors that still close at/after the cursor line, drawn after that
//   closing line (innermost wins when several share an end line).
// Improvements over Rust: live highlight tree (no cold reparse), prefix kind match (no
// `format_*` as `for`), control-flow header trim, wrap-pane ghost draw, sql/toml skip.

Context_Label :: struct {
	// Lines of the block's header and its last line.
	start_line, end_line: int,
	// Icon and summary, e.g. "󰊕 render(value: usize)" (temp memory).
	text:                 string,
}

// Languages whose trees are too noisy for sticky/ghost context (Rust `context_queries_enabled`).
@(private)
context_queries_enabled :: proc(language: string) -> bool {
	return language != "sql" && language != "toml"
}

@(private)
context_ancestors_at_cursor :: proc(
	e: ^Editor,
	b: ^model.Buffer,
	out: ^[dynamic]treesitter.Ancestor,
) -> bool {
	if b == nil || !b.highlight_active || !context_queries_enabled(b.language) {
		return false
	}
	return syntax.ancestors(&e.syntax, document_key(e, b), b.text.cursor, out)
}

@(private)
context_node_lines :: proc(b: ^model.Buffer, node: treesitter.Ancestor) -> (start_line, end_line: int) {
	start_line, _ = buffer.line_col(&b.text, node.start)
	end_line, _ = buffer.line_col(&b.text, max(node.end - 1, node.start))
	return
}

// Sticky-header labels: cursor ancestors that start above `viewport_top`, outermost first.
syntax_context :: proc(e: ^Editor, b: ^model.Buffer, viewport_top: int, out: ^[dynamic]Context_Label) {
	if b == nil || viewport_top <= 0 {
		return
	}
	nodes := make([dynamic]treesitter.Ancestor, context.temp_allocator)
	if !context_ancestors_at_cursor(e, b, &nodes) {
		return
	}
	#reverse for node in nodes {
		start_line, end_line := context_node_lines(b, node)
		if start_line >= viewport_top {
			continue
		}
		header, ok := line_text_no_nl(&b.text, start_line)
		if !ok {
			continue
		}
		text, labelled := context_label(header, node.kind)
		if !labelled {
			continue
		}
		// One header line can hold several nodes (`impl X {` + its declaration list).
		if n := len(out); n > 0 && out[n - 1].start_line == start_line {
			continue
		}
		append(out, Context_Label{start_line = start_line, end_line = end_line, text = text})
	}
}

// Ghost labels for blocks enclosing the cursor (Rust `build_ghost_text_lines` / `should_render_context`).
// One label per end line; innermost ancestor wins.
syntax_ghost_lines :: proc(e: ^Editor, b: ^model.Buffer, out: ^[dynamic]Context_Label) {
	if b == nil {
		return
	}
	nodes := make([dynamic]treesitter.Ancestor, context.temp_allocator)
	if !context_ancestors_at_cursor(e, b, &nodes) {
		return
	}
	cursor_line, _ := buffer.line_col(&b.text, b.text.cursor)
	cursor_line_text, _ := line_text_no_nl(&b.text, cursor_line)
	seen_ends := make(map[int]bool, context.temp_allocator)
	for node in nodes {
		start_line, end_line := context_node_lines(b, node)
		if !context_should_render_ghost(start_line, end_line, cursor_line, cursor_line_text, node.kind) {
			continue
		}
		if seen_ends[end_line] {
			continue
		}
		header, ok := line_text_no_nl(&b.text, start_line)
		if !ok {
			continue
		}
		text, labelled := context_label(header, node.kind)
		if !labelled {
			continue
		}
		seen_ends[end_line] = true
		append(out, Context_Label{start_line = start_line, end_line = end_line, text = text})
	}
}

// Rust `should_render_context`: keep blocks that close at/after the cursor; on the cursor line
// only a real block-closing line of a multi-line block-like node.
@(private)
context_should_render_ghost :: proc(
	start_line, end_line, cursor_line: int,
	cursor_line_text, kind: string,
) -> bool {
	if end_line < cursor_line {
		return false
	}
	if end_line > cursor_line {
		return true
	}
	return start_line < end_line && context_closing_line(cursor_line_text) && context_block_like_kind(kind)
}

// True when `line` (without its newline) closes a block, so ghost text after it reads naturally.
context_closing_line :: proc(line: string) -> bool {
	t := strings.trim_left_space(line)
	return strings.has_prefix(t, "}") || strings.has_prefix(t, "</") || strings.has_prefix(t, "end") || t == ")" || t == "]"
}

// "icon summary" for a block of node type `kind` whose header line is `header`.
context_label :: proc(header, kind: string) -> (string, bool) {
	summary, ok := context_summary(header, kind)
	if !ok {
		return "", false
	}
	return strings.concatenate({context_icon(kind, summary), " ", summary}, context.temp_allocator), true
}

@(private)
context_summary :: proc(header, kind: string) -> (string, bool) {
	if context_ignored_kind(kind) {
		return "", false
	}
	h := strings.trim_space(header)
	if brace := strings.index_byte(h, '{'); brace >= 0 {
		h = h[:brace]
	}
	h = collapse_spaces(h)
	if len(h) == 0 {
		return "", false
	}
	switch {
	case context_function_kind(kind):
		if signature, ok := context_signature(h); ok {
			return signature, true
		}
		return h, true
	}
	if named, ok := context_named(h, {"class", "struct", "interface", "enum", "trait", "impl", "namespace", "module"}); ok {
		return named, true
	}
	if context_loop_kind(kind) {
		if cf, ok := context_control_flow(h, {"for", "while", "loop", "do"}); ok {
			return cf, true
		}
		return h, true
	}
	if context_branch_kind(kind) {
		if cf, ok := context_control_flow(
			h,
			{"else if", "if", "else", "match", "switch", "case", "default", "try", "catch", "finally"},
		); ok {
			return cf, true
		}
		return h, true
	}
	// Other named nodes (declarations, assignments) only when they open a block of their own.
	if strings.has_suffix(strings.trim_space(header), "{") {
		return h, true
	}
	return "", false
}

// Slice from the first matched keyword through the (brace-trimmed) header, e.g.
// `} else if value < 0 {` → `else if value < 0`.
@(private)
context_control_flow :: proc(header: string, keywords: []string) -> (string, bool) {
	lower := strings.to_lower(header, context.temp_allocator)
	for keyword in keywords {
		start := strings.index(lower, keyword)
		if start < 0 {
			continue
		}
		summary := collapse_spaces(strings.trim_space(header[start:]))
		if brace := strings.index_byte(summary, '{'); brace >= 0 {
			summary = collapse_spaces(strings.trim_space(summary[:brace]))
		}
		if len(summary) > 0 {
			return summary, true
		}
	}
	return "", false
}

// `name(args)` from a function header: modifiers, return types and qualifiers dropped.
@(private)
context_signature :: proc(h: string) -> (string, bool) {
	open := strings.index_byte(h, '(')
	if open < 0 {
		return "", false
	}
	close := strings.index_byte(h[open:], ')')
	if close < 0 {
		return "", false
	}
	prefix := strings.trim_right_space(h[:open])
	name := prefix
	if space := strings.last_index_any(name, " \t"); space >= 0 {
		name = name[space + 1:]
	}
	if i := strings.last_index(name, "::"); i >= 0 {
		name = name[i + 2:]
	}
	if i := strings.last_index_byte(name, '.'); i >= 0 {
		name = name[i + 1:]
	}
	// Odin: `render :: proc(...)` names the procedure before `::`.
	if name == "proc" || name == "func" || name == "fn" || name == "function" {
		if i := strings.index(prefix, "::"); i >= 0 {
			name = strings.trim_space(prefix[:i])
		}
	}
	if len(name) == 0 {
		return "", false
	}
	return strings.concatenate({name, h[open:open + close + 1]}, context.temp_allocator), true
}

@(private)
context_named :: proc(h: string, keywords: []string) -> (string, bool) {
	words := strings.fields(h, context.temp_allocator)
	for word, i in words {
		for keyword in keywords {
			if word == keyword && i + 1 < len(words) {
				return strings.concatenate({keyword, " ", words[i + 1]}, context.temp_allocator), true
			}
		}
	}
	return "", false
}

@(private)
collapse_spaces :: proc(s: string) -> string {
	return strings.join(strings.fields(s, context.temp_allocator), " ", context.temp_allocator)
}

@(private)
context_icon :: proc(kind, summary: string) -> string {
	switch {
	case strings.contains(kind, "class") || strings.has_prefix(summary, "class "):
		return CTX_COD_SYMBOL_CLASS
	case strings.contains(kind, "interface") || strings.has_prefix(summary, "interface "):
		return CTX_COD_SYMBOL_INTERFACE
	case strings.contains(kind, "enum") || strings.has_prefix(summary, "enum "):
		return CTX_COD_SYMBOL_ENUM
	case strings.contains(kind, "struct") || strings.has_prefix(summary, "struct ") || strings.has_prefix(summary, "impl "):
		return CTX_COD_SYMBOL_STRUCTURE
	case strings.contains(kind, "namespace") || strings.has_prefix(summary, "namespace ") || strings.has_prefix(summary, "module "):
		return CTX_COD_SYMBOL_NAMESPACE
	case context_loop_kind(kind):
		return CTX_MD_REPEAT
	case context_branch_kind(kind):
		return CTX_MD_SOURCE_BRANCH
	}
	return CTX_COD_SYMBOL_METHOD
}

@(private)
context_function_kind :: proc(kind: string) -> bool {
	return strings.contains(kind, "function") || strings.contains(kind, "method") || strings.contains(kind, "constructor") || strings.contains(kind, "procedure")
}

@(private)
context_loop_kind :: proc(kind: string) -> bool {
	return strings.has_prefix(kind, "for") || strings.has_prefix(kind, "while") || strings.has_prefix(kind, "loop") || strings.has_prefix(kind, "do_")
}

@(private)
context_branch_kind :: proc(kind: string) -> bool {
	for prefix in ([]string{"if", "else", "match", "switch", "case", "default", "try", "catch", "finally"}) {
		if strings.has_prefix(kind, prefix) {
			return true
		}
	}
	return false
}

// Kinds that own a multi-line body worth labeling on the closing line (Rust `is_block_like_kind`,
// but prefix-matched so `format_*` is not a loop).
@(private)
context_block_like_kind :: proc(kind: string) -> bool {
	if context_function_kind(kind) || context_loop_kind(kind) || context_branch_kind(kind) {
		return true
	}
	for needle in ([]string{"class", "struct", "interface", "enum", "trait", "impl", "namespace", "module"}) {
		if strings.contains(kind, needle) {
			return true
		}
	}
	return false
}

@(private)
context_ignored_kind :: proc(kind: string) -> bool {
	switch kind {
	case "block", "compound_statement", "statement_block", "declaration_list", "source_file", "program", "document", "body", "parameters", "parameter_list", "arguments", "argument_list", "field_declaration_list":
		return true
	}
	return false
}

// Codicon / Material symbols (Nerd Font) for the block kinds.
@(private)
CTX_COD_SYMBOL_CLASS :: "\ueb5b"
@(private)
CTX_COD_SYMBOL_INTERFACE :: "\ueb61"
@(private)
CTX_COD_SYMBOL_ENUM :: "\uea95"
@(private)
CTX_COD_SYMBOL_STRUCTURE :: "\uea91"
@(private)
CTX_COD_SYMBOL_NAMESPACE :: "\uea8b"
@(private)
CTX_COD_SYMBOL_METHOD :: "\uea8c"
@(private)
CTX_MD_REPEAT :: "\U000f0456"
@(private)
CTX_MD_SOURCE_BRANCH :: "\U000f062c"
