package editor

import "clients:lsp_client"
import "core:strings"
import "libs:buffer"
import "libs:host"
import "libs:model"

// Multi-provider autocomplete (Rust backends parity): LSP, snippets, buffer words, plugin sources.
// Database provider omitted until Odin has a DB service. `source` or-group: first non-empty wins;
// snippets always merge.

Autocomplete_Provider :: enum u8 {
	Lsp,
	Snippets,
	Buffer,
	// A User Library package's `Completion_Source` for the focused Buffer.
	Plugin,
}

Autocomplete_Entry :: struct {
	label:         string,
	insert_text:   string,
	filter_text:   string,
	detail:        string,
	documentation: string,
	kind:          int, // LSP CompletionItemKind; 0 = none
	kind_label:    string, // static literal or User Library memory
	item_icon:     string, // static Codicon / NFM glyph or User Library memory
	provider:      Autocomplete_Provider,
	provider_label: string, // static or User Library memory
	has_edit:      bool,
	edit_start:    int,
	edit_end:      int,
	score:         int,
	// Index into the session completion list for `completionItem/resolve`; -1 if none.
	lsp_index:     int,
}

// Codicon PUA glyphs (NFM) — same codepoints as Rust `nerd_font_symbols/cod.rs`.
ICON_TEXT :: "\ueb69"
ICON_METHOD :: "\uea8c"
ICON_FIELD :: "\ueb5f"
ICON_VARIABLE :: "\uea88"
ICON_CLASS :: "\ueb5b"
ICON_INTERFACE :: "\ueb61"
ICON_NAMESPACE :: "\uea8b"
ICON_PROPERTY :: "\ueb65"
ICON_ENUM :: "\uea95"
ICON_KEYWORD :: "\ueb62"
ICON_SNIPPET :: "\ueb66"
ICON_FILE :: "\uea7b"
ICON_FOLDER :: "\uea83"
ICON_CONSTANT :: "\ueb5d"
ICON_STRUCT :: "\uea91"
ICON_NUMERIC :: "\uea90"
ICON_COLOR :: "\ueb5c"
ICON_EVENT :: "\uea86"
ICON_OPERATOR :: "\ueb64"
ICON_PARAMETER :: "\uea92"
ICON_RULER :: "\uea96"
ICON_ENUM_MEMBER :: "\ueb5e"
ICON_REFERENCES :: "\ueb36"
ICON_INFO :: "\uea74"
ICON_ALERT :: "\uea6c"
ICON_SIGNATURE :: "\uf12b"

@(private)
clear_autocomplete_entries :: proc(e: ^Editor) {
	alloc := e.model.allocator
	for entry in e.autocomplete.entries {
		delete(entry.label, alloc)
		delete(entry.insert_text, alloc)
		delete(entry.filter_text, alloc)
		delete(entry.detail, alloc)
		delete(entry.documentation, alloc)
	}
	clear(&e.autocomplete.entries)
}

@(private)
clone_entry_field :: proc(e: ^Editor, s: string) -> string {
	return strings.clone(s, e.model.allocator)
}

@(private)
append_entry :: proc(e: ^Editor, entry: Autocomplete_Entry) {
	entry := entry
	entry.label = clone_entry_field(e, entry.label)
	entry.insert_text = clone_entry_field(e, entry.insert_text)
	entry.filter_text = clone_entry_field(e, entry.filter_text if len(entry.filter_text) > 0 else entry.label)
	entry.detail = clone_entry_field(e, entry.detail)
	entry.documentation = clone_entry_field(e, entry.documentation)
	if entry.provider != .Lsp {
		entry.lsp_index = -1
	}
	append(&e.autocomplete.entries, entry)
}

// Rebuilds visible entries from every provider for the current prefix (Rust merge order).
// Buffers with a plugin source never take LSP: stale OLS completions must not steal the source or-group.
@(private)
autocomplete_rebuild_entries :: proc(e: ^Editor, focused: ^model.Buffer) {
	clear_autocomplete_entries(e)
	e.autocomplete.selected = 0
	e.autocomplete.scroll = 0
	if focused == nil {
		return
	}
	word_prefix := autocomplete_word_prefix(focused)
	snip_prefix := autocomplete_snippet_prefix(focused)
	source_filled := false

	if source := plugin_completion_source(e, focused); source != nil {
		// The plugin owns the source or-group.
		n := collect_plugin_entries(e, source, word_prefix)
		if n > 0 {
			source_filled = true
		}
	} else {
		// LSP (source or-group). While a request is in flight, reserve the group so buffer
		// words do not steal the list before the server answers.
		n_lsp := collect_lsp_entries(e, word_prefix)
		if n_lsp > 0 || e.autocomplete.pending {
			source_filled = true
		}
	}
	// Snippets (always — no or_group)
	collect_snippet_entries(e, focused, snip_prefix)
	// Buffer words (source) — only when the primary source provider is empty
	if !source_filled {
		collect_buffer_entries(e, focused, word_prefix)
	}

	sort_autocomplete_entries(e)
	if len(e.autocomplete.entries) > AUTOCOMPLETE_MAX_MATCHES {
		for i in AUTOCOMPLETE_MAX_MATCHES ..< len(e.autocomplete.entries) {
			entry := e.autocomplete.entries[i]
			delete(entry.label, e.model.allocator)
			delete(entry.insert_text, e.model.allocator)
			delete(entry.filter_text, e.model.allocator)
			delete(entry.detail, e.model.allocator)
			delete(entry.documentation, e.model.allocator)
		}
		resize(&e.autocomplete.entries, AUTOCOMPLETE_MAX_MATCHES)
	}
}

@(private)
autocomplete_word_prefix :: proc(focused: ^model.Buffer) -> string {
	b := &focused.text
	start := word_start(b)
	text, ok := buffer.text_slice(b, start, b.cursor, context.temp_allocator)
	return text if ok else ""
}

@(private)
autocomplete_snippet_prefix :: proc(focused: ^model.Buffer) -> string {
	b := &focused.text
	start := snippet_prefix_start(b)
	text, ok := buffer.text_slice(b, start, b.cursor, context.temp_allocator)
	return text if ok else ""
}

@(private)
prefix_matches :: proc(filter, prefix: string) -> bool {
	if len(prefix) == 0 {
		return true
	}
	buf := make([]u8, len(prefix), context.temp_allocator)
	for i in 0 ..< len(prefix) {
		buf[i] = lower_ascii(prefix[i])
	}
	return has_prefix_fold(filter, buf)
}

@(private)
collect_lsp_entries :: proc(e: ^Editor, prefix: string) -> int {
	before := len(e.autocomplete.entries)
	pbuf: []u8
	if len(prefix) > 0 {
		pbuf = make([]u8, len(prefix), context.temp_allocator)
		for i in 0 ..< len(prefix) {
			pbuf[i] = lower_ascii(prefix[i])
		}
	}
	// Prefer the session that owns the in-flight / open autocomplete request.
	items: []lsp_client.Completion
	if server := lsp_server_by_serial(e, e.autocomplete.server); server != nil {
		items = server.session.completions[:]
	} else {
		items = completions(e)
	}
	for item, item_index in items {
		if len(e.autocomplete.entries)-before >= AUTOCOMPLETE_MAX_MATCHES {
			break
		}
		// Match filterText or label (some servers leave filterText empty / odd).
		filter := item.filter_text if len(item.filter_text) > 0 else item.label
		if len(pbuf) > 0 &&
		   !has_prefix_fold(filter, pbuf) &&
		   !has_prefix_fold(item.label, pbuf) &&
		   !is_subsequence_fold(filter, pbuf) &&
		   !is_subsequence_fold(item.label, pbuf) {
			continue
		}
		kind := item.kind
		pref := len(pbuf) == 0 || has_prefix_fold(filter, pbuf) || has_prefix_fold(item.label, pbuf)
		append_entry(
			e,
			Autocomplete_Entry {
				label = item.label,
				insert_text = item.insert_text,
				filter_text = filter,
				detail = item.detail,
				documentation = item.documentation,
				kind = kind,
				kind_label = lsp_kind_label(kind),
				item_icon = lsp_kind_icon(kind),
				provider = .Lsp,
				provider_label = "LSP",
				has_edit = item.has_edit,
				edit_start = item.edit_start,
				edit_end = item.edit_end,
				score = 200 + (50 if pref else 0),
				lsp_index = item_index,
			},
		)
	}
	return len(e.autocomplete.entries) - before
}

@(private)
collect_snippet_entries :: proc(e: ^Editor, focused: ^model.Buffer, prefix: string) {
	if e.multicursor.active || e.vim.mode != .Insert {
		return
	}
	for snippet in e.snippets {
		language := string(snippet.language)
		if language != "" && language != focused.language {
			continue
		}
		trigger := string(snippet.trigger)
		if len(prefix) > 0 && !strings.has_prefix(trigger, prefix) && !strings.has_prefix(string(snippet.name), prefix) {
			continue
		}
		if len(prefix) == 0 {
			continue // snippets need a typed prefix (Rust trigger match)
		}
		body, _ := expand_snippet_body(string(snippet.body), context.temp_allocator)
		append_entry(
			e,
			Autocomplete_Entry {
				label = string(snippet.name),
				insert_text = body,
				filter_text = trigger,
				detail = trigger,
				documentation = body,
				kind_label = "Snippet",
				item_icon = ICON_SNIPPET,
				provider = .Snippets,
				provider_label = "Snippets",
				score = 90,
			},
		)
	}
}

@(private)
collect_plugin_entries :: proc(e: ^Editor, source: ^host.Registered_Completion_Source, prefix: string) -> int {
	before := len(e.autocomplete.entries)
	for item in source.items {
		label, insert := string(item.label), string(item.insert_text)
		// Already typed the full insert token — do not reopen on accept.
		if len(prefix) > 0 && insert == prefix {
			continue
		}
		if len(prefix) > 0 && !strings.has_prefix(insert, prefix) && !strings.has_prefix(label, prefix) {
			continue
		}
		append_entry(
			e,
			Autocomplete_Entry {
				label = label,
				insert_text = insert,
				filter_text = insert,
				detail = string(item.detail),
				documentation = string(item.documentation),
				kind_label = string(item.kind),
				item_icon = source.icon,
				provider = .Plugin,
				provider_label = source.label,
				score = 80,
			},
		)
	}
	return len(e.autocomplete.entries) - before
}

@(private)
collect_buffer_entries :: proc(e: ^Editor, focused: ^model.Buffer, prefix: string) {
	if len(prefix) == 0 {
		return
	}
	b := &focused.text
	freq: map[string]int
	defer delete(freq)
	freq.allocator = context.temp_allocator
	// Scan buffer for word tokens.
	i := 0
	n := buffer.length(b)
	for i < n {
		ch := buffer.byte_at(b, i)
		if !is_word_byte(ch) {
			i += 1
			continue
		}
		start := i
		for i < n && is_word_byte(buffer.byte_at(b, i)) {
			i += 1
		}
		token, ok := buffer.text_slice(b, start, i, context.temp_allocator)
		if !ok || len(token) < 2 {
			continue
		}
		if token == prefix {
			continue
		}
		pbuf := make([]u8, len(prefix), context.temp_allocator)
		for j in 0 ..< len(prefix) {
			pbuf[j] = lower_ascii(prefix[j])
		}
		if !has_prefix_fold(token, pbuf) {
			continue
		}
		freq[token] = freq[token] + 1
	}
	for token, count in freq {
		append_entry(
			e,
			Autocomplete_Entry {
				label = token,
				insert_text = token,
				filter_text = token,
				detail = "",
				documentation = "",
				kind_label = "Text",
				item_icon = ICON_TEXT,
				provider = .Buffer,
				provider_label = "Buffer",
				score = count * 100,
			},
		)
	}
}

@(private)
sort_autocomplete_entries :: proc(e: ^Editor) {
	entries := e.autocomplete.entries[:]
	// Stable insertion sort: provider order already roughly correct; score desc within.
	for i in 1 ..< len(entries) {
		j := i
		for j > 0 {
			a, b := entries[j - 1], entries[j]
			swap := false
			if a.provider != b.provider {
				// Keep append order across providers.
				break
			}
			if a.score < b.score {
				swap = true
			} else if a.score == b.score && a.insert_text > b.insert_text {
				swap = true
			}
			if !swap {
				break
			}
			entries[j - 1], entries[j] = b, a
			j -= 1
		}
	}
}

lsp_kind_label :: proc(kind: int) -> string {
	switch kind {
	case 1:
		return "Text"
	case 2:
		return "Method"
	case 3:
		return "Function"
	case 4:
		return "Constructor"
	case 5:
		return "Field"
	case 6:
		return "Variable"
	case 7:
		return "Class"
	case 8:
		return "Interface"
	case 9:
		return "Module"
	case 10:
		return "Property"
	case 11:
		return "Unit"
	case 12:
		return "Value"
	case 13:
		return "Enum"
	case 14:
		return "Keyword"
	case 15:
		return "Snippet"
	case 16:
		return "Color"
	case 17:
		return "File"
	case 18:
		return "Reference"
	case 19:
		return "Folder"
	case 20:
		return "Enum Member"
	case 21:
		return "Constant"
	case 22:
		return "Struct"
	case 23:
		return "Event"
	case 24:
		return "Operator"
	case 25:
		return "Type Parameter"
	}
	return ""
}

lsp_kind_icon :: proc(kind: int) -> string {
	switch kind {
	case 1:
		return ICON_TEXT
	case 2, 3, 4:
		return ICON_METHOD
	case 5:
		return ICON_FIELD
	case 6:
		return ICON_VARIABLE
	case 7:
		return ICON_CLASS
	case 8:
		return ICON_INTERFACE
	case 9:
		return ICON_NAMESPACE
	case 10:
		return ICON_PROPERTY
	case 11:
		return ICON_RULER
	case 12:
		return ICON_NUMERIC
	case 13:
		return ICON_ENUM
	case 14:
		return ICON_KEYWORD
	case 15:
		return ICON_SNIPPET
	case 16:
		return ICON_COLOR
	case 17:
		return ICON_FILE
	case 18:
		return ICON_REFERENCES
	case 19:
		return ICON_FOLDER
	case 20:
		return ICON_ENUM_MEMBER
	case 21:
		return ICON_CONSTANT
	case 22:
		return ICON_STRUCT
	case 23:
		return ICON_EVENT
	case 24:
		return ICON_OPERATOR
	case 25:
		return ICON_PARAMETER
	}
	return ICON_METHOD
}

// Static candidate chains so paint can `theme_color_first` without stack slice returns.
@(private)
LSP_KIND_TOKENS_TEXT := [?]string{"syntax.lsp.type.comment", "ui.autocomplete.foreground"}
@(private)
LSP_KIND_TOKENS_METHOD := [?]string{"syntax.lsp.type.method", "syntax.function.method"}
@(private)
LSP_KIND_TOKENS_FUNCTION := [?]string{"syntax.lsp.type.function", "syntax.lsp.type.macro", "syntax.function"}
@(private)
LSP_KIND_TOKENS_CONSTRUCTOR := [?]string{"syntax.lsp.type.method", "syntax.constructor"}
@(private)
LSP_KIND_TOKENS_FIELD := [?]string{"syntax.lsp.type.property", "syntax.field"}
@(private)
LSP_KIND_TOKENS_VARIABLE := [?]string{"syntax.lsp.type.variable", "syntax.lsp.type.parameter", "syntax.variable"}
@(private)
LSP_KIND_TOKENS_CLASS := [?]string{"syntax.lsp.type.class", "syntax.lsp.type.type", "syntax.type"}
@(private)
LSP_KIND_TOKENS_INTERFACE := [?]string{"syntax.lsp.type.interface", "syntax.lsp.type.type", "syntax.type"}
@(private)
LSP_KIND_TOKENS_MODULE := [?]string{"syntax.lsp.type.namespace", "syntax.namespace", "syntax.module"}
@(private)
LSP_KIND_TOKENS_PROPERTY := [?]string{"syntax.lsp.type.property", "syntax.lsp.type.decorator", "syntax.property"}
@(private)
LSP_KIND_TOKENS_VALUE := [?]string{"syntax.constant.numeric", "syntax.number"}
@(private)
LSP_KIND_TOKENS_ENUM := [?]string{"syntax.lsp.type.enum", "syntax.lsp.type.type", "syntax.type"}
@(private)
LSP_KIND_TOKENS_KEYWORD := [?]string{"syntax.keyword", "syntax.lsp.type.modifier.java"}
@(private)
LSP_KIND_TOKENS_SNIPPET := [?]string{"syntax.special", "ui.autocomplete.foreground"}
@(private)
LSP_KIND_TOKENS_COLOR := [?]string{"syntax.lsp.type.decorator", "syntax.special"}
@(private)
LSP_KIND_TOKENS_PATH := [?]string{"syntax.string"}
@(private)
LSP_KIND_TOKENS_REFERENCE := [?]string{"syntax.lsp.type.type", "syntax.type"}
@(private)
LSP_KIND_TOKENS_ENUM_MEMBER := [?]string{"syntax.lsp.type.enumMember", "syntax.constant"}
@(private)
LSP_KIND_TOKENS_CONSTANT := [?]string{"syntax.constant", "syntax.lsp.type.macro"}
@(private)
LSP_KIND_TOKENS_STRUCT := [?]string{"syntax.lsp.type.struct", "syntax.lsp.type.type", "syntax.structure"}
@(private)
LSP_KIND_TOKENS_EVENT := [?]string{"syntax.special"}
@(private)
LSP_KIND_TOKENS_OPERATOR := [?]string{"syntax.operator"}
@(private)
LSP_KIND_TOKENS_TYPE_PARAM := [?]string {
	"syntax.lsp.type.typeParameter",
	"syntax.lsp.type.parameter",
	"syntax.lsp.type.type",
}
@(private)
LSP_KIND_TOKENS_DEFAULT := [?]string{"ui.autocomplete.foreground"}

// Primary theme token for an LSP CompletionItemKind (first hit in `lsp_kind_color_tokens`).
lsp_kind_color_token :: proc(kind: int) -> string {
	tokens := lsp_kind_color_tokens(kind)
	return tokens[0]
}

// Secondary token for autocomplete trailing kind label (so fallback `syntax.lsp.type.*` keys paint).
lsp_kind_trailing_token :: proc(kind: int) -> string {
	tokens := lsp_kind_color_tokens(kind)
	if len(tokens) > 1 {
		return tokens[1]
	}
	return tokens[0]
}

// Theme token candidates for an LSP CompletionItemKind. Index 0 = icon; index 1 = trailing label.
lsp_kind_color_tokens :: proc(kind: int) -> []string {
	switch kind {
	case 1:
		return LSP_KIND_TOKENS_TEXT[:]
	case 2:
		return LSP_KIND_TOKENS_METHOD[:]
	case 3:
		return LSP_KIND_TOKENS_FUNCTION[:]
	case 4:
		return LSP_KIND_TOKENS_CONSTRUCTOR[:]
	case 5:
		return LSP_KIND_TOKENS_FIELD[:]
	case 6:
		return LSP_KIND_TOKENS_VARIABLE[:]
	case 7:
		return LSP_KIND_TOKENS_CLASS[:]
	case 8:
		return LSP_KIND_TOKENS_INTERFACE[:]
	case 9:
		return LSP_KIND_TOKENS_MODULE[:]
	case 10:
		return LSP_KIND_TOKENS_PROPERTY[:]
	case 11, 12:
		return LSP_KIND_TOKENS_VALUE[:]
	case 13:
		return LSP_KIND_TOKENS_ENUM[:]
	case 14:
		return LSP_KIND_TOKENS_KEYWORD[:]
	case 15:
		return LSP_KIND_TOKENS_SNIPPET[:]
	case 16:
		return LSP_KIND_TOKENS_COLOR[:]
	case 17, 19:
		return LSP_KIND_TOKENS_PATH[:]
	case 18:
		return LSP_KIND_TOKENS_REFERENCE[:]
	case 20:
		return LSP_KIND_TOKENS_ENUM_MEMBER[:]
	case 21:
		return LSP_KIND_TOKENS_CONSTANT[:]
	case 22:
		return LSP_KIND_TOKENS_STRUCT[:]
	case 23:
		return LSP_KIND_TOKENS_EVENT[:]
	case 24:
		return LSP_KIND_TOKENS_OPERATOR[:]
	case 25:
		return LSP_KIND_TOKENS_TYPE_PARAM[:]
	}
	return LSP_KIND_TOKENS_DEFAULT[:]
}

// Public accessors used by libs/app draw.
autocomplete_entry :: proc(e: ^Editor, i: int) -> (Autocomplete_Entry, bool) {
	if i < 0 || i >= len(e.autocomplete.entries) {
		return {}, false
	}
	return e.autocomplete.entries[i], true
}

autocomplete_docs_focused :: proc(e: ^Editor) -> bool {
	return e.autocomplete.docs_focused
}
