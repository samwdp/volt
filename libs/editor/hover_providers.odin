package editor

import "core:fmt"
import "core:strings"
import "libs:buffer"
import "libs:model"
import "libs:syntax"

// Multi-provider hover tabs (Rust `user/hover.rs` providers() order): LSP, Signature,
// Diagnostics, Plugin (completion source docs), Token. DB omitted.

Hover_Provider_Id :: enum u8 {
	Lsp,
	Signature,
	Diagnostics,
	Plugin,
	Test,
}

Hover_Provider_Content :: struct {
	id:    Hover_Provider_Id,
	label: string, // static or User Library memory
	icon:  string, // static or User Library memory
	text:  string, // owned
	// Ephemeral markdown highlight for LSP/Signature tabs (filled on first paint).
	spans:       [dynamic]model.Highlight_Span,
	spans_ready: bool,
}

HOVER_LINE_LIMIT :: 10

hover_provider_count :: proc(e: ^Editor) -> int {
	return len(e.hover_providers)
}

hover_provider_index :: proc(e: ^Editor) -> int {
	return e.hover_provider_index
}

hover_current_provider :: proc(e: ^Editor) -> (Hover_Provider_Content, bool) {
	p, ok := hover_current_provider_ptr(e)
	if !ok {
		return {}, false
	}
	return p^, true
}

hover_current_provider_ptr :: proc(e: ^Editor) -> (^Hover_Provider_Content, bool) {
	if e.hover_provider_index < 0 || e.hover_provider_index >= len(e.hover_providers) {
		return nil, false
	}
	return &e.hover_providers[e.hover_provider_index], true
}

hover_provider_at :: proc(e: ^Editor, i: int) -> (Hover_Provider_Content, bool) {
	if i < 0 || i >= len(e.hover_providers) {
		return {}, false
	}
	return e.hover_providers[i], true
}

// Lazily highlights LSP/Signature markdown once per provider text (paint path).
ensure_hover_provider_spans :: proc(e: ^Editor, p: ^Hover_Provider_Content) {
	if p == nil || p.spans_ready {
		return
	}
	p.spans_ready = true
	if p.id != .Lsp && p.id != .Signature {
		return
	}
	if len(p.text) == 0 {
		return
	}
	spans: [dynamic]model.Highlight_Span
	spans.allocator = e.model.allocator
	if !syntax.highlight(&e.syntax, "markdown", p.text, &spans) {
		delete(spans)
		return
	}
	p.spans = spans
}

hover_focused :: proc(e: ^Editor) -> bool {
	return e.hover_focused
}

@(private)
clear_hover_providers :: proc(e: ^Editor) {
	for &p in e.hover_providers {
		delete(p.text, e.model.allocator)
		delete(p.spans)
		p.spans = {}
		p.spans_ready = false
	}
	clear(&e.hover_providers)
	e.hover_provider_index = 0
}

@(private)
append_hover_provider :: proc(e: ^Editor, id: Hover_Provider_Id, label, icon, text: string) {
	if len(strings.trim_space(text)) == 0 {
		return
	}
	append(
		&e.hover_providers,
		Hover_Provider_Content {
			id = id,
			label = label,
			icon = icon,
			text = strings.clone(text, e.model.allocator),
		},
	)
}

// Rebuilds provider tabs in Rust providers() order (empty tabs omitted).
@(private)
hover_rebuild_providers :: proc(e: ^Editor, focused: ^model.Buffer, lsp_text, signature_text: string) {
	prev_id: Hover_Provider_Id
	had_prev := false
	if p, ok := hover_current_provider(e); ok {
		prev_id = p.id
		had_prev = true
	}
	clear_hover_providers(e)
	if focused == nil {
		return
	}

	append_hover_provider(e, .Lsp, "LSP", ICON_METHOD, lsp_text)
	append_hover_provider(e, .Signature, "Signature", ICON_SIGNATURE, signature_text)
	append_hover_provider(e, .Diagnostics, "Diagnostics", ICON_ALERT, hover_diagnostics_text(e, focused))

	if source := plugin_completion_source(e, focused); source != nil {
		token := hover_token_at_cursor(focused)
		for item in source.items {
			if string(item.insert_text) == token {
				sb := strings.builder_make(context.temp_allocator)
				fmt.sbprintf(&sb, "%s %s\n%s\n\n%s", source.icon, item.label, item.detail, item.documentation)
				append_hover_provider(e, .Plugin, source.label, source.icon, strings.to_string(sb))
				break
			}
		}
	}

	append_hover_provider(e, .Test, "Token", ICON_INFO, hover_test_text(focused))

	if len(e.hover_providers) == 0 {
		return
	}
	// Prefer LSP / Signature when the server just answered; otherwise keep the prior tab.
	prefer := [?]Hover_Provider_Id{.Lsp, .Signature}
	for want in prefer {
		text := lsp_text if want == .Lsp else signature_text
		if len(strings.trim_space(text)) == 0 {
			continue
		}
		for p, i in e.hover_providers {
			if p.id == want {
				e.hover_provider_index = i
				return
			}
		}
	}
	if had_prev {
		for p, i in e.hover_providers {
			if p.id == prev_id {
				e.hover_provider_index = i
				return
			}
		}
	}
	// While waiting on the Language Server, prefer Token over Diagnostics so a squiggle
	// under the cursor does not look like "LSP only reports errors".
	if e.hover_pending {
		for p, i in e.hover_providers {
			if p.id == .Test {
				e.hover_provider_index = i
				return
			}
		}
	}
	e.hover_provider_index = 0
}

@(private)
hover_diagnostics_text :: proc(e: ^Editor, focused: ^model.Buffer) -> string {
	sb := strings.builder_make(context.temp_allocator)
	diags: [dynamic]Buffer_Diagnostic
	diags.allocator = context.temp_allocator
	buffer_diagnostics(e, focused, &diags)
	line, col := buffer.line_col(&focused.text, focused.text.cursor)
	for d in diags {
		before := line < d.line || line == d.line && col < d.start
		after := line > d.end_line || line == d.end_line && col > max(d.end, d.start + 1)
		if before || after {
			continue
		}
		if strings.builder_len(sb) > 0 {
			strings.write_byte(&sb, '\n')
		}
		fmt.sbprintf(&sb, "%s %s: %s", ICON_ALERT, severity_label(d.severity), d.message)
	}
	return strings.to_string(sb)
}

@(private)
hover_token_at_cursor :: proc(focused: ^model.Buffer) -> string {
	b := &focused.text
	start := word_start(b)
	end := b.cursor
	for end < buffer.length(b) && is_word_byte(buffer.byte_at(b, end)) {
		end += 1
	}
	// Expand left fully for hover token.
	for start > 0 && is_word_byte(buffer.byte_at(b, start - 1)) {
		start -= 1
	}
	text, ok := buffer.text_slice(b, start, max(end, b.cursor), context.temp_allocator)
	return text if ok else ""
}

@(private)
hover_test_text :: proc(focused: ^model.Buffer) -> string {
	line, col := buffer.line_col(&focused.text, focused.text.cursor)
	token := hover_token_at_cursor(focused)
	sb := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(
		&sb,
		"%s %s\nline %d  col %d\ntoken: %s",
		ICON_INFO,
		focused.name if len(focused.name) > 0 else focused.path,
		line + 1,
		col + 1,
		token if len(token) > 0 else "(none)",
	)
	// Rust hover Token tab: theme token + tree-sitter capture under the symbol.
	offset := hover_token_start_offset(focused)
	if span, ok := syntax.span_at(focused.highlights[:], offset); ok {
		if len(span.token) > 0 {
			fmt.sbprintf(&sb, "\nTheme color: %s", span.token)
		}
		if len(span.capture) > 0 {
			if strings.has_prefix(span.capture, "@") {
				fmt.sbprintf(&sb, "\nTree-sitter token: %s", span.capture)
			} else {
				fmt.sbprintf(&sb, "\nTree-sitter token: @%s", span.capture)
			}
		}
	}
	return strings.to_string(sb)
}

@(private)
hover_token_start_offset :: proc(focused: ^model.Buffer) -> int {
	return word_start(&focused.text)
}

hover_focus :: proc(e: ^Editor) {
	if !e.hover_visible {
		return
	}
	e.hover_focused = true
}

hover_cycle :: proc(e: ^Editor, delta: int) {
	n := len(e.hover_providers)
	if !e.hover_visible || n == 0 {
		return
	}
	e.hover_provider_index = (e.hover_provider_index + delta + n) % n
	e.hover_focused = true
}

// Sync `hover_text` from the current provider for callers still using `hover()`.
@(private)
hover_sync_text :: proc(e: ^Editor) {
	delete(e.hover_text, e.model.allocator)
	e.hover_text = ""
	if p, ok := hover_current_provider(e); ok {
		e.hover_text = strings.clone(p.text, e.model.allocator)
	}
}
