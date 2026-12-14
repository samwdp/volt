// Package syntax is the highlight service: it maps file paths to User Library languages, drives
// tree-sitter (via libs/treesitter) to produce token spans, and resolves tokens through the
// User Library's themes. Missing runtime or grammar degrades to "language known, not highlighted".
package syntax

import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "libs:model"
import "libs:theme"
import "libs:treesitter"
import "user:sdk"

Load_State :: enum {
	Unloaded,
	Ready,
	Unavailable,
}

@(private)
Entry :: struct {
	config: sdk.Language,
	lang:   treesitter.Language,
	state:  Load_State,
	error:  treesitter.Error,
	// Highlighting with the grammar's installed upstream `highlights.scm`.
	upstream_query: bool,
}

// Views User Library memory (languages, themes); destroy before the User Library unloads.
// `overrides` holds TOML theme token → colour+style (preferred over User Library themes).
Service :: struct {
	runtime:         treesitter.Runtime,
	runtime_error:   treesitter.Error,
	grammar_dir:     string,
	// Bundled nvim-style queries (`assets/grammars/queries`); used to flatten `; inherits:`.
	query_dir:       string,
	entries:         [dynamic]Entry,
	themes:          []sdk.Theme,
	active_theme:    int,
	overrides:       map[string]theme.Token,
	// Resolved token → colour+style; cleared when overrides/theme change.
	token_color_cache: map[string]theme.Token,
	// Interned `syntax.{capture}` fallbacks (Highlight_Span tokens must outlive the frame).
	fallback_tokens: map[string]string,
	// Kept parses per Buffer (see `highlight_document`), keyed by the caller.
	documents:       map[u64]Document,
}

// A Buffer's parse between edits: the tree, the text it was parsed from (owned) and its language.
@(private)
Document :: struct {
	language: string, // view of the language entry's id
	parse:    treesitter.Document,
	text:     [dynamic]u8,
}

// One contiguous highlight color over absolute bytes [start, end).
Color_Run :: struct {
	start: int,
	end:   int,
	rgba:  u32,
	style: theme.Style,
	ok:    bool,
}

// Loads the tree-sitter runtime from `runtime_path` (empty to skip) and registers `languages`.
// A runtime that fails to load is recorded, not fatal: languages still associate by extension.
// `query_dir` is `assets/grammars/queries` (may be empty); used to flatten `; inherits:`.
init :: proc(s: ^Service, runtime_path, grammar_dir, query_dir: string, languages: []sdk.Language, themes: []sdk.Theme) {
	s^ = {
		grammar_dir  = strings.clone(grammar_dir),
		query_dir    = strings.clone(query_dir),
		themes       = themes,
		runtime_error = .Runtime_Not_Found,
		overrides    = make(map[string]theme.Token),
		token_color_cache = make(map[string]theme.Token),
		fallback_tokens = make(map[string]string),
		documents    = make(map[u64]Document),
	}
	if runtime_path != "" {
		rt, err := treesitter.load_runtime(runtime_path)
		s.runtime = rt
		s.runtime_error = err
	}
	for language in languages {
		append(&s.entries, Entry{config = language})
	}
}

destroy :: proc(s: ^Service) {
	for &entry in s.entries {
		if entry.state == .Ready {
			treesitter.close_language(&s.runtime, &entry.lang)
		}
	}
	delete(s.entries)
	delete(s.grammar_dir)
	delete(s.query_dir)
	clear_overrides(s)
	delete(s.overrides)
	clear(&s.token_color_cache)
	delete(s.token_color_cache)
	for key, value in s.fallback_tokens {
		delete(key)
		delete(value)
	}
	delete(s.fallback_tokens)
	for key in document_keys(s) {
		forget_document(s, key)
	}
	delete(s.documents)
	treesitter.unload_runtime(&s.runtime)
	s^ = {}
}

// Replaces token colour+style overrides (typically TOML `syntax.*` / `ui.*`). Keys are cloned.
set_token_overrides :: proc(s: ^Service, tokens: map[string]theme.Token) {
	clear_overrides(s)
	if s.overrides == nil {
		s.overrides = make(map[string]theme.Token)
	}
	for key, entry in tokens {
		s.overrides[strings.clone(key)] = entry
	}
	clear(&s.token_color_cache)
}

@(private)
clear_overrides :: proc(s: ^Service) {
	if s.overrides == nil {
		return
	}
	for key in s.overrides {
		delete(key)
	}
	clear(&s.overrides)
}

runtime_loaded :: proc(s: ^Service) -> bool {
	return treesitter.is_loaded(&s.runtime)
}

// Id of the language registered for `path`'s extension (or a known extension-less basename),
// matched case-insensitively.
language_for_path :: proc(s: ^Service, path: string) -> (id: string, ok: bool) {
	base := filepath.base(path)
	// Git message files have no extension; Rust sets language_id explicitly on the commit Buffer.
	switch {
	case strings.equal_fold(base, "COMMIT_EDITMSG"),
	     strings.equal_fold(base, "MERGE_MSG"),
	     strings.equal_fold(base, "SQUASH_MSG"),
	     strings.equal_fold(base, "TAG_EDITMSG"):
		if find_entry(s, "gitcommit") != nil {
			return "gitcommit", true
		}
	}
	ext := filepath.ext(path)
	if len(ext) < 2 {
		return "", false
	}
	for entry in s.entries {
		for registered in sdk.language_extensions(entry.config) {
			if strings.equal_fold(string(registered), ext[1:]) {
				return string(entry.config.id), true
			}
		}
	}
	return "", false
}

// Whether the grammar for `language_id` is loaded and usable. Loads it on first use.
language_ready :: proc(s: ^Service, language_id: string) -> bool {
	entry := find_entry(s, language_id)
	return entry != nil && ensure_loaded(s, entry)
}

// Why `language_id` cannot highlight; `.None` when it can or is unknown.
language_error :: proc(s: ^Service, language_id: string) -> treesitter.Error {
	entry := find_entry(s, language_id)
	if entry == nil {
		return .None
	}
	ensure_loaded(s, entry)
	return entry.error
}

// Highlights `text` as `language_id`, replacing `spans`. False when the language cannot highlight.
// Captures without a theme-token mapping are dropped. Spans are sorted by start. Injected
// languages (markdown fences, HTML script/style, …) are highlighted too.
highlight :: proc(s: ^Service, language_id, text: string, spans: ^[dynamic]model.Highlight_Span) -> bool {
	return highlight_with_depth(s, language_id, text, spans, 0)
}

// Like `highlight`, but keeps the parse of document `key` between calls: an edit since the last
// call becomes one tree-sitter edit (the bytes between the common prefix and suffix of the old
// and new text), the tree is reparsed incrementally, and only the ranges whose syntax changed are
// queried again. The other spans are kept (shifted past the edit). Typing in a large file costs
// about as much as the lines it touches.
highlight_document :: proc(s: ^Service, key: u64, language_id, text: string, spans: ^[dynamic]model.Highlight_Span) -> bool {
	entry := find_entry(s, language_id)
	if entry == nil || !ensure_loaded(s, entry) {
		forget_document(s, key)
		clear(spans)
		return false
	}
	doc, found := &s.documents[key]
	if !found || doc.language != string(entry.config.id) {
		forget_document(s, key)
		s.documents[key] = Document{language = string(entry.config.id)}
		doc = &s.documents[key]
		if treesitter.parse(&s.runtime, &entry.lang, &doc.parse, text) != nil {
			forget_document(s, key)
			clear(spans)
			return false
		}
		clear(spans)
		captures := treesitter.captures_in_range(&s.runtime, &entry.lang, &doc.parse, text, 0, len(text), context.temp_allocator)
		append_spans(s, entry, captures, 0, len(text), spans)
		append_injections(s, entry, &doc.parse, text, spans, 0)
		sort_spans(spans[:])
		remember_text(doc, text)
		return true
	}
	old := string(doc.text[:])
	if old == text {
		return true
	}
	edit := text_edit(old, text)
	changed := make([dynamic][2]int, context.temp_allocator)
	if treesitter.reparse(&s.runtime, &doc.parse, edit, text, &changed) != nil {
		forget_document(s, key)
		return highlight_document(s, key, language_id, text, spans)
	}
	// Injections can touch the whole buffer; with an injections query, re-query everything
	// against the already-incremental tree (still cheap vs a full reparse).
	if entry.lang.injections != nil {
		clear(spans)
		captures := treesitter.captures_in_range(&s.runtime, &entry.lang, &doc.parse, text, 0, len(text), context.temp_allocator)
		append_spans(s, entry, captures, 0, len(text), spans)
		append_injections(s, entry, &doc.parse, text, spans, 0)
		sort_spans(spans[:])
		remember_text(doc, text)
		return true
	}
	// The region to query again: the edited bytes plus what tree-sitter reports as changed,
	// widened to whole lines.
	lo, hi := int(edit.start_byte), int(edit.new_end_byte)
	for r in changed {
		lo = min(lo, r[0])
		hi = max(hi, r[1])
	}
	for lo > 0 && text[lo - 1] != '\n' {
		lo -= 1
	}
	for hi < len(text) && text[hi] != '\n' {
		hi += 1
	}
	// A capture reaching outside the region (a block comment that now runs to the end) replaces
	// old spans there too: widen to its extent and query again until the region covers them all.
	captures: []treesitter.Capture_Span
	for {
		captures = treesitter.captures_in_range(&s.runtime, &entry.lang, &doc.parse, text, lo, hi, context.temp_allocator)
		wide_lo, wide_hi := lo, hi
		for c in captures {
			wide_lo = min(wide_lo, c.start)
			wide_hi = max(wide_hi, c.end)
		}
		if wide_lo == lo && wide_hi == hi {
			break
		}
		lo, hi = wide_lo, wide_hi
	}
	// Keep spans clear of the edit and the region (moved to new offsets); drop the rest.
	delta := int(edit.new_end_byte) - int(edit.old_end_byte)
	kept := 0
	for span in spans {
		moved := span
		switch {
		case span.end <= int(edit.start_byte):
		case span.start >= int(edit.old_end_byte):
			moved.start += delta
			moved.end += delta
		case:
			continue
		}
		if moved.end > lo && moved.start < hi {
			continue
		}
		spans[kept] = moved
		kept += 1
	}
	resize(spans, kept)
	append_spans(s, entry, captures, lo, hi, spans)
	sort_spans(spans[:])
	remember_text(doc, text)
	return true
}

// The grammar library name of `language_id` (`tree-sitter-rust`) and where grammars live.
grammar_of :: proc(s: ^Service, language_id: string) -> (library, grammar_dir: string, ok: bool) {
	entry := find_entry(s, language_id)
	if entry == nil {
		return "", "", false
	}
	return string(entry.config.grammar_library), s.grammar_dir, true
}

// The exported language function of `language_id`'s grammar (`tree_sitter_rust`), or empty.
grammar_symbol_of :: proc(s: ^Service, language_id: string) -> string {
	entry := find_entry(s, language_id)
	if entry == nil {
		return ""
	}
	return string(entry.config.grammar_symbol)
}

// Forgets a language's load result so the next highlight loads it again (after an install).
reload_language :: proc(s: ^Service, language_id: string) {
	entry := find_entry(s, language_id)
	if entry == nil {
		return
	}
	for key, doc in s.documents {
		if doc.language == language_id {
			forget_document(s, key)
		}
	}
	if entry.state == .Ready {
		treesitter.close_language(&s.runtime, &entry.lang)
	}
	entry.state = .Unloaded
	entry.error = .None
	entry.upstream_query = false
}

// True when the language highlights with its grammar's upstream query.
uses_upstream_query :: proc(s: ^Service, language_id: string) -> bool {
	entry := find_entry(s, language_id)
	return entry != nil && entry.upstream_query
}

// Drops the kept parse of document `key` (its Buffer closed or lost its language).
forget_document :: proc(s: ^Service, key: u64) {
	if doc, found := &s.documents[key]; found {
		treesitter.close_document(&s.runtime, &doc.parse)
		delete(doc.text)
		delete_key(&s.documents, key)
	}
}

// Keys of the kept documents (temp memory), for pruning closed Buffers.
document_keys :: proc(s: ^Service) -> []u64 {
	keys := make([dynamic]u64, context.temp_allocator)
	for key in s.documents {
		append(&keys, key)
	}
	return keys[:]
}

@(private)
remember_text :: proc(doc: ^Document, text: string) {
	clear(&doc.text)
	append(&doc.text, ..transmute([]u8)text)
}

// The single edit turning `old` into `new`: the bytes between their common prefix and suffix.
@(private)
text_edit :: proc(old, new: string) -> treesitter.Input_Edit {
	prefix := 0
	limit := min(len(old), len(new))
	for prefix < limit && old[prefix] == new[prefix] {
		prefix += 1
	}
	suffix := 0
	for suffix < limit - prefix && old[len(old) - 1 - suffix] == new[len(new) - 1 - suffix] {
		suffix += 1
	}
	point :: proc(text: string, offset: int) -> treesitter.Point {
		row, line_start := 0, 0
		for i in 0 ..< offset {
			if text[i] == '\n' {
				row += 1
				line_start = i + 1
			}
		}
		return {u32(row), u32(offset - line_start)}
	}
	return {
		start_byte = u32(prefix),
		old_end_byte = u32(len(old) - suffix),
		new_end_byte = u32(len(new) - suffix),
		start_point = point(new, prefix),
		old_end_point = point(old, len(old) - suffix),
		new_end_point = point(new, len(new) - suffix),
	}
}

// Appends the themed spans of `captures` that overlap [lo, hi).
@(private)
append_spans :: proc(
	s: ^Service,
	entry: ^Entry,
	captures: []treesitter.Capture_Span,
	lo, hi: int,
	spans: ^[dynamic]model.Highlight_Span,
) {
	for capture in captures {
		if capture.end <= lo || capture.start >= hi {
			continue
		}
		name := treesitter.capture_name(&s.runtime, &entry.lang, capture.capture)
		// Helix/Neovim inject spellcheck regions; never theme them.
		if name == "spell" || name == "nospell" || strings.has_prefix(name, "_") {
			continue
		}
		token, mapped := token_for_capture(entry.config, name)
		if !mapped {
			token = intern_fallback_token(s, name)
			// Keep only fallbacks that resolve in the active theme (parent walk allowed).
			if _, ok := resolve_token(s, token); !ok {
				continue
			}
		}
		append(spans, model.Highlight_Span {
			start = capture.start,
			end = capture.end,
			token = token,
			capture = name,
			pattern_index = capture.pattern_index,
		})
	}
}

@(private)
sort_spans :: proc(spans: []model.Highlight_Span) {
	slice.sort_by(spans, proc(a, b: model.Highlight_Span) -> bool {
		if a.start != b.start {
			return a.start < b.start
		}
		aw := a.end - a.start
		bw := b.end - b.start
		if aw != bw {
			// Narrower first so later equal-size still wins in token_at scan order.
			return aw < bw
		}
		// Equal range: keep lower pattern_index earlier so the later / more specific
		// pattern (e.g. jsx `@tag.attribute` after ecma `@variable.member`) wins.
		return a.pattern_index < b.pattern_index
	})
}

// Innermost span containing `offset`; for equal spans the later pattern wins.
span_at :: proc(spans: []model.Highlight_Span, offset: int) -> (span: model.Highlight_Span, ok: bool) {
	// Spans sorted by start: only indices with start <= offset can contain offset.
	lo, hi := 0, len(spans)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if spans[mid].start <= offset {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	best := -1
	for i in 0 ..< lo {
		candidate := spans[i]
		if offset >= candidate.end {
			continue
		}
		if best < 0 || span_preferred(candidate, spans[best]) {
			best = i
		}
	}
	if best < 0 {
		return {}, false
	}
	return spans[best], true
}

// Token of the innermost span containing `offset`; for equal spans the later pattern wins.
token_at :: proc(spans: []model.Highlight_Span, offset: int) -> (token: string, ok: bool) {
	span := span_at(spans, offset) or_return
	return span.token, true
}

// True when `a` should beat `b` at the same offset: narrower wins; equal width prefers the
// later highlight-query pattern (JSX attribute over plain property_identifier).
@(private)
span_preferred :: proc(a, b: model.Highlight_Span) -> bool {
	aw := a.end - a.start
	bw := b.end - b.start
	if aw != bw {
		return aw < bw
	}
	return a.pattern_index >= b.pattern_index
}

// Color runs covering [range_start, range_end). Walks only overlapping spans.
color_runs_for_range :: proc(
	s: ^Service,
	spans: []model.Highlight_Span,
	range_start, range_end: int,
	runs: ^[dynamic]Color_Run,
) {
	clear(runs)
	if range_end <= range_start {
		return
	}
	i := first_overlap_index(spans, range_start)
	if i < 0 {
		append(runs, Color_Run{start = range_start, end = range_end, ok = false})
		return
	}

	bounds := make([dynamic]int, context.temp_allocator)
	append(&bounds, range_start, range_end)
	for j := i; j < len(spans); j += 1 {
		span := spans[j]
		if span.start >= range_end {
			break
		}
		if span.end <= range_start {
			continue
		}
		if span.start > range_start && span.start < range_end {
			append(&bounds, span.start)
		}
		if span.end > range_start && span.end < range_end {
			append(&bounds, span.end)
		}
	}
	slice.sort(bounds[:])

	prev := range_start
	for b in bounds {
		if b <= prev {
			continue
		}
		if b > range_end {
			break
		}
		token, hit := token_at_overlapping(spans, i, prev, range_end)
		run := Color_Run{start = prev, end = b}
		if hit {
			if entry, ok := resolve_token_cached(s, token); ok {
				run.rgba = entry.rgba
				run.style = entry.style
				run.ok = true
			}
		}
		append(runs, run)
		prev = b
	}
	if prev < range_end {
		token, hit := token_at_overlapping(spans, i, prev, range_end)
		run := Color_Run{start = prev, end = range_end}
		if hit {
			if entry, ok := resolve_token_cached(s, token); ok {
				run.rgba = entry.rgba
				run.style = entry.style
				run.ok = true
			}
		}
		append(runs, run)
	}
}

// Colour+style of `token`. Prefers TOML overrides, then the active User Library theme (plain style).
// Missing tokens fall back to dotted parents (`syntax.constant.builtin` → `syntax.constant`).
resolve_token :: proc(s: ^Service, token: string) -> (entry: theme.Token, ok: bool) {
	if resolved, hit := resolve_override(s, token); hit {
		return resolved, true
	}
	if s.active_theme >= len(s.themes) {
		return {}, false
	}
	sdk_theme := s.themes[s.active_theme]
	name := token
	for {
		for tok in sdk.theme_tokens(sdk_theme) {
			if string(tok.name) == name {
				return theme.Token{rgba = tok.rgba}, true
			}
		}
		dot := strings.last_index_byte(name, '.')
		if dot < 0 {
			return {}, false
		}
		name = name[:dot]
	}
}

// Like resolve_token but memoizes hits in `token_color_cache`.
resolve_token_cached :: proc(s: ^Service, token: string) -> (entry: theme.Token, ok: bool) {
	if s.token_color_cache != nil {
		if cached, hit := s.token_color_cache[token]; hit {
			return cached, true
		}
	}
	resolved, hit := resolve_token(s, token)
	if hit {
		if s.token_color_cache == nil {
			s.token_color_cache = make(map[string]theme.Token)
		}
		s.token_color_cache[token] = resolved
	}
	return resolved, hit
}

@(private)
resolve_override :: proc(s: ^Service, token: string) -> (entry: theme.Token, ok: bool) {
	if len(s.overrides) == 0 {
		return {}, false
	}
	name := token
	for {
		if resolved, hit := s.overrides[name]; hit {
			return resolved, true
		}
		dot := strings.last_index_byte(name, '.')
		if dot < 0 {
			return {}, false
		}
		name = name[:dot]
	}
}

active_theme_name :: proc(s: ^Service) -> string {
	if s.active_theme >= len(s.themes) {
		return ""
	}
	return string(s.themes[s.active_theme].name)
}

@(private)
find_entry :: proc(s: ^Service, language_id: string) -> ^Entry {
	for &entry in s.entries {
		if string(entry.config.id) == language_id {
			return &entry
		}
	}
	return nil
}

@(private)
ensure_loaded :: proc(s: ^Service, entry: ^Entry) -> bool {
	switch entry.state {
	case .Ready:
		return true
	case .Unavailable:
		return false
	case .Unloaded:
	}
	if !runtime_loaded(s) {
		entry.state = .Unavailable
		entry.error = s.runtime_error
		return false
	}
	// Query preference: installed upstream → bundled assets (with `; inherits:` flatten) →
	// User Library embed (also flattened when possible).
	library := string(entry.config.grammar_library)
	symbol := string(entry.config.grammar_symbol)
	lang: treesitter.Language
	err: treesitter.Error = .Query_Invalid
	upstream_path := treesitter.grammar_query_path(s.grammar_dir, library, context.temp_allocator)
	if upstream, read_err := os.read_entire_file(upstream_path, context.temp_allocator); read_err == nil {
		stack := make([dynamic]string, context.temp_allocator)
		query, resolved := resolve_query_source(string(upstream), s.query_dir, "highlights.scm", &stack, context.temp_allocator)
		if !resolved {
			query = string(upstream)
		}
		lang, err = treesitter.open_language(&s.runtime, s.grammar_dir, library, symbol, query)
		entry.upstream_query = err == nil
	}
	if err == .Query_Invalid {
		// User Library query first (so jsx can embed javascript's `inherits: ecma,jsx`).
		embedded := string(entry.config.highlight_query)
		stack := make([dynamic]string, context.temp_allocator)
		query, resolved := resolve_query_source(embedded, s.query_dir, "highlights.scm", &stack, context.temp_allocator)
		if !resolved {
			query = embedded
		}
		lang, err = treesitter.open_language(&s.runtime, s.grammar_dir, library, symbol, query)
	}
	if err == .Query_Invalid {
		if bundled, ok := resolve_bundled_highlight(s.query_dir, string(entry.config.id), context.temp_allocator); ok {
			lang, err = treesitter.open_language(&s.runtime, s.grammar_dir, library, symbol, bundled)
		}
	}
	if err != nil {
		entry.state = .Unavailable
		entry.error = err
		return false
	}
	entry.lang = lang
	entry.state = .Ready
	attach_injections(s, entry)
	return true
}

MAX_INJECTION_DEPTH :: 8

@(private)
attach_injections :: proc(s: ^Service, entry: ^Entry) {
	source, ok := resolve_bundled_query(s.query_dir, string(entry.config.id), "injections.scm", context.temp_allocator)
	if !ok || len(strings.trim_space(source)) == 0 {
		return
	}
	_ = treesitter.set_injections_query(&s.runtime, &entry.lang, source)
}

// Resolves injection language names (`js` → `javascript`, `markdown_inline` → `markdown-inline`).
@(private)
resolve_injection_language :: proc(s: ^Service, raw: string) -> (id: string, ok: bool) {
	name := strings.trim_space(raw)
	if len(name) == 0 {
		return "", false
	}
	if find_entry(s, name) != nil {
		return name, true
	}
	lower := strings.to_lower(name, context.temp_allocator)
	aliases := [?][2]string {
		{"js", "javascript"},
		{"jsx", "jsx"},
		{"ts", "typescript"},
		{"tsx", "tsx"},
		{"md", "markdown"},
		{"markdown_inline", "markdown-inline"},
		{"markdown-inline", "markdown-inline"},
		{"py", "python"},
		{"rs", "rust"},
		{"sh", "bash"},
		{"shell", "bash"},
		{"zsh", "bash"},
		{"yml", "yaml"},
		{"csharp", "csharp"},
		{"c#", "csharp"},
		{"cs", "csharp"},
		{"c++", "cpp"},
		{"hpp", "cpp"},
		{"cc", "cpp"},
	}
	for pair in aliases {
		if lower == pair[0] || name == pair[0] {
			if find_entry(s, pair[1]) != nil {
				return pair[1], true
			}
		}
	}
	if find_entry(s, lower) != nil {
		return lower, true
	}
	return "", false
}

@(private)
append_injections :: proc(
	s: ^Service,
	host: ^Entry,
	doc: ^treesitter.Document,
	text: string,
	spans: ^[dynamic]model.Highlight_Span,
	depth: int,
) {
	if depth >= MAX_INJECTION_DEPTH || doc == nil || doc.tree == nil {
		return
	}
	regions := treesitter.injection_regions(&s.runtime, &host.lang, doc, text, context.temp_allocator)
	for region in regions {
		lang_id, ok := resolve_injection_language(s, region.language)
		if !ok {
			continue
		}
		if lang_id == string(host.config.id) && region.start == 0 && region.end == len(text) {
			continue
		}
		if region.start < 0 || region.end > len(text) || region.end <= region.start {
			continue
		}
		chunk := text[region.start:region.end]
		injected := make([dynamic]model.Highlight_Span, context.temp_allocator)
		if !highlight_with_depth(s, lang_id, chunk, &injected, depth + 1) {
			continue
		}
		for span in injected {
			append(spans, model.Highlight_Span {
				start = span.start + region.start,
				end = span.end + region.start,
				token = span.token,
				capture = span.capture,
				pattern_index = span.pattern_index,
			})
		}
	}
}

@(private)
highlight_with_depth :: proc(
	s: ^Service,
	language_id, text: string,
	spans: ^[dynamic]model.Highlight_Span,
	depth: int,
) -> bool {
	clear(spans)
	entry := find_entry(s, language_id)
	if entry == nil || !ensure_loaded(s, entry) {
		return false
	}
	doc: treesitter.Document
	defer treesitter.close_document(&s.runtime, &doc)
	if treesitter.parse(&s.runtime, &entry.lang, &doc, text) != nil {
		return false
	}
	captures := treesitter.captures_in_range(&s.runtime, &entry.lang, &doc, text, 0, len(text), context.temp_allocator)
	append_spans(s, entry, captures, 0, len(text), spans)
	append_injections(s, entry, &doc, text, spans, depth)
	sort_spans(spans[:])
	return true
}

@(private)
token_for_capture :: proc(language: sdk.Language, capture: string) -> (token: string, ok: bool) {
	// Exact match first, then dotted parents (`keyword.import` → `keyword`) so nvim-style
	// captures still hit the shared standard map.
	name := capture
	for {
		for mapping in sdk.language_capture_mappings(language) {
			if string(mapping.capture) == name {
				return string(mapping.token), true
			}
		}
		dot := strings.last_index_byte(name, '.')
		if dot < 0 {
			return "", false
		}
		name = name[:dot]
	}
}

// Rust-style fallback: theme token `syntax.{capture}` (parents resolve in resolve_token).
@(private)
intern_fallback_token :: proc(s: ^Service, capture: string) -> string {
	if existing, hit := s.fallback_tokens[capture]; hit {
		return existing
	}
	token := strings.concatenate({"syntax.", capture})
	s.fallback_tokens[strings.clone(capture)] = token
	return token
}


// First span overlapping [range_start, +inf). Bisect by start, walk back open spans only.
@(private)
first_overlap_index :: proc(spans: []model.Highlight_Span, range_start: int) -> int {
	if len(spans) == 0 {
		return -1
	}
	lo, hi := 0, len(spans)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if spans[mid].start < range_start {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	i := lo
	for i > 0 && spans[i - 1].end > range_start {
		i -= 1
	}
	for i < len(spans) && spans[i].end <= range_start {
		i += 1
	}
	if i >= len(spans) {
		return -1
	}
	return i
}

// Innermost token at `offset` among spans from `start_i` that can cover the range.
@(private)
token_at_overlapping :: proc(
	spans: []model.Highlight_Span,
	start_i: int,
	offset, range_end: int,
) -> (
	token: string,
	ok: bool,
) {
	best := -1
	for i := start_i; i < len(spans); i += 1 {
		span := spans[i]
		if span.start >= range_end {
			break
		}
		if span.start > offset {
			break
		}
		if offset >= span.end {
			continue
		}
		if best < 0 || span_preferred(span, spans[best]) {
			best = i
		}
	}
	if best < 0 {
		return "", false
	}
	return spans[best].token, true
}

// Named syntax nodes enclosing byte `at` in the kept parse of document `key`, innermost first.
// False when the document has no parse (no grammar, or never highlighted). Offsets refer to the
// text last highlighted, which matches the Buffer after each frame's refresh.
ancestors :: proc(s: ^Service, key: u64, at: int, out: ^[dynamic]treesitter.Ancestor) -> bool {
	doc, found := &s.documents[key]
	if !found || doc.parse.tree == nil {
		return false
	}
	treesitter.ancestors_at(&s.runtime, &doc.parse, clamp(at, 0, len(doc.text)), out)
	return true
}

// Ids of the registered languages, in registration order (views of User Library memory; the
// slice is temp memory).
language_ids :: proc(s: ^Service) -> []string {
	ids := make([dynamic]string, context.temp_allocator)
	for &entry in s.entries {
		append(&ids, string(entry.config.id))
	}
	return ids[:]
}

// Every named node of the kept parse of document `key`, in document order (for structure-aware
// Snippets). False when the document has no parse.
structure :: proc(s: ^Service, key: u64, out: ^[dynamic]treesitter.Node_Info) -> bool {
	doc, found := &s.documents[key]
	if !found || doc.parse.tree == nil {
		return false
	}
	treesitter.flatten(&s.runtime, &doc.parse, out)
	return true
}
