package editor

import "core:strings"
import "libs:buffer"
import "libs:model"
import "libs:syntax"
import "libs:treesitter"

// Syntax context (Rust `treesittercontext_headerline.rs`, `_ghosttext.rs`, `_shared.rs`): labels
// for the blocks (functions, types, loops, conditionals) whose header has scrolled above the top
// of a Pane. The app shows them two ways:
// - a sticky header: the enclosing blocks, outermost first, joined by `>`;
// - ghost text after a block's closing line (`}`), naming the block it closes.
// Rust built the header from the cursor's blocks and ghost text from the cursor's blocks too, so
// both went stale while scrolling with the wheel; here both describe what the Pane shows (the
// blocks around its top line), and come from one walk up the syntax tree.

Context_Label :: struct {
	// Lines of the block's header and its last line.
	start_line, end_line: int,
	// Icon and summary, e.g. "󰊕 render(value: usize)" (temp memory).
	text:                 string,
}

// Labels for the blocks enclosing line `top_line` of `b` that start above it, outermost first.
// Empty without a syntax tree or at the top of the file.
syntax_context :: proc(e: ^Editor, b: ^model.Buffer, top_line: int, out: ^[dynamic]Context_Label) {
	if b == nil || top_line <= 0 || !b.highlight_active {
		return
	}
	line_start := buffer.offset_of_line(&b.text, top_line)
	if line_start < 0 {
		return
	}
	// The first non-blank byte, so a blank line between blocks still finds its enclosing one.
	at := line_start
	line_end := buffer.line_end(&b.text, line_start)
	for at < line_end && (buffer.byte_at(&b.text, at) == ' ' || buffer.byte_at(&b.text, at) == '\t') {
		at += 1
	}
	nodes := make([dynamic]treesitter.Ancestor, context.temp_allocator)
	if !syntax.ancestors(&e.syntax, document_key(e, b), at, &nodes) {
		return
	}
	#reverse for node in nodes {
		start_line, _ := buffer.line_col(&b.text, node.start)
		if start_line >= top_line {
			continue
		}
		end_line, _ := buffer.line_col(&b.text, max(node.end - 1, node.start))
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
	if context_loop_kind(kind) || context_branch_kind(kind) {
		return h, true
	}
	// Other named nodes (declarations, assignments) only when they open a block of their own.
	if strings.has_suffix(strings.trim_space(header), "{") {
		return h, true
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
	for prefix in ([]string{"if", "else", "match", "switch", "case", "try", "catch", "finally"}) {
		if strings.has_prefix(kind, prefix) {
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
