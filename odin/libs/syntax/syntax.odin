// Package syntax is the highlight service: it maps file paths to User Library languages, drives
// tree-sitter (via libs/treesitter) to produce token spans, and resolves tokens through the
// User Library's themes. Missing runtime or grammar degrades to "language known, not highlighted".
package syntax

import "core:path/filepath"
import "core:strings"
import "libs:model"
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
}

// Views User Library memory (languages, themes); destroy before the User Library unloads.
Service :: struct {
	runtime:       treesitter.Runtime,
	runtime_error: treesitter.Error,
	grammar_dir:   string,
	entries:       [dynamic]Entry,
	themes:        []sdk.Theme,
	active_theme:  int,
}

// Loads the tree-sitter runtime from `runtime_path` (empty to skip) and registers `languages`.
// A runtime that fails to load is recorded, not fatal: languages still associate by extension.
init :: proc(s: ^Service, runtime_path, grammar_dir: string, languages: []sdk.Language, themes: []sdk.Theme) {
	s^ = {
		grammar_dir  = strings.clone(grammar_dir),
		themes       = themes,
		runtime_error = .Runtime_Not_Found,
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
	treesitter.unload_runtime(&s.runtime)
	s^ = {}
}

runtime_loaded :: proc(s: ^Service) -> bool {
	return treesitter.is_loaded(&s.runtime)
}

// Id of the language registered for `path`'s extension, matched case-insensitively.
language_for_path :: proc(s: ^Service, path: string) -> (id: string, ok: bool) {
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
// Captures without a theme-token mapping are dropped.
highlight :: proc(s: ^Service, language_id, text: string, spans: ^[dynamic]model.Highlight_Span) -> bool {
	clear(spans)
	entry := find_entry(s, language_id)
	if entry == nil || !ensure_loaded(s, entry) {
		return false
	}
	captures, err := treesitter.capture_spans(&s.runtime, &entry.lang, text)
	if err != nil {
		return false
	}
	defer delete(captures)
	for capture in captures {
		name := treesitter.capture_name(&s.runtime, &entry.lang, capture.capture)
		token, mapped := token_for_capture(entry.config, name)
		if mapped {
			append(spans, model.Highlight_Span{start = capture.start, end = capture.end, token = token})
		}
	}
	return true
}

// Token of the innermost span containing `offset`; for equal spans the later pattern wins.
token_at :: proc(spans: []model.Highlight_Span, offset: int) -> (token: string, ok: bool) {
	best := -1
	for span, i in spans {
		if offset < span.start || offset >= span.end {
			continue
		}
		if best < 0 || span.end - span.start <= spans[best].end - spans[best].start {
			best = i
		}
	}
	if best < 0 {
		return "", false
	}
	return spans[best].token, true
}

// Color (0xRRGGBBAA) of `token` in the active theme. A missing token falls back to its
// dotted parents, so `syntax.constant.builtin` resolves through `syntax.constant`.
resolve_token :: proc(s: ^Service, token: string) -> (color: u32, ok: bool) {
	if s.active_theme >= len(s.themes) {
		return 0, false
	}
	theme := s.themes[s.active_theme]
	name := token
	for {
		for entry in sdk.theme_tokens(theme) {
			if string(entry.name) == name {
				return entry.color, true
			}
		}
		dot := strings.last_index_byte(name, '.')
		if dot < 0 {
			return 0, false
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
	lang, err := treesitter.open_language(
		&s.runtime,
		s.grammar_dir,
		string(entry.config.grammar_library),
		string(entry.config.grammar_symbol),
		string(entry.config.highlight_query),
	)
	if err != nil {
		entry.state = .Unavailable
		entry.error = err
		return false
	}
	entry.lang = lang
	entry.state = .Ready
	return true
}

@(private)
token_for_capture :: proc(language: sdk.Language, capture: string) -> (token: string, ok: bool) {
	for mapping in sdk.language_capture_mappings(language) {
		if string(mapping.capture) == capture {
			return string(mapping.token), true
		}
	}
	return "", false
}
