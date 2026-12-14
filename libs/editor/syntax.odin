package editor

import "core:fmt"
import "libs:buffer"
import "libs:model"
import "libs:syntax"
import "libs:theme"
import "user:sdk"

// Registers the User Library's languages and themes. The tree-sitter runtime is loaded from
// `runtime_path` and grammars from `grammar_dir`; either may be missing without failing boot.
set_syntax :: proc(e: ^Editor, runtime_path, grammar_dir, query_dir: string, languages: []sdk.Language, themes: []sdk.Theme) {
	syntax.destroy(&e.syntax)
	syntax.init(&e.syntax, runtime_path, grammar_dir, query_dir, languages, themes)
}

// Pushes TOML theme token colours+styles into the syntax service (preferred over User Library themes).
set_syntax_theme_overrides :: proc(e: ^Editor, tokens: map[string]theme.Token) {
	syntax.set_token_overrides(&e.syntax, tokens)
}

// Re-highlights a language-bound Buffer when its text changed since the last highlight.
refresh_highlight :: proc(e: ^Editor, b: ^model.Buffer) {
	if b.language == "" {
		return
	}
	if b.highlight_active && b.highlight_gen == b.text.edit_gen {
		return
	}
	contents := buffer.contents(&b.text)
	defer delete(contents)
	b.highlight_active = syntax.highlight_document(&e.syntax, document_key(e, b), b.language, contents, &b.highlights)
	b.highlight_gen = b.text.edit_gen
	if b.highlight_active {
		return
	}
	err := syntax.language_error(&e.syntax, b.language)
	if err == .None {
		return
	}
	key := fmt.tprintf("syntax.%s", b.language)
	if notification_has_key(e, key) {
		return
	}
	notify_simple(
		e,
		key,
		.Warning,
		fmt.tprintf("Tree-sitter: %s", b.language),
		fmt.tprintf("%v", err),
	)
}

// Language id bound to the focused Buffer, or empty.
focused_language :: proc(e: ^Editor) -> string {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return ""
	}
	return focused.language
}

// True when the focused Buffer's text has been highlighted by its grammar.
focused_highlight_active :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	return focused != nil && focused.highlight_active
}

// Theme token covering `offset` in the focused Buffer.
focused_token_at :: proc(e: ^Editor, offset: int) -> (token: string, ok: bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || !focused.highlight_active {
		return "", false
	}
	return syntax.token_at(focused.highlights[:], offset)
}

// True when every highlight span of the focused Buffer resolves to a color in the active theme.
// False when nothing is highlighted.
focused_theme_resolves :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	if focused == nil || !focused.highlight_active || len(focused.highlights) == 0 {
		return false
	}
	for span in focused.highlights {
		if _, ok := syntax.resolve_token(&e.syntax, span.token); !ok {
			return false
		}
	}
	return true
}

// Color (0xRRGGBBAA) that `offset` of `b` is highlighted with, if any.
highlight_color_at :: proc(e: ^Editor, b: ^model.Buffer, offset: int) -> (color: u32, ok: bool) {
	if !b.highlight_active {
		return 0, false
	}
	token := syntax.token_at(b.highlights[:], offset) or_return
	entry := syntax.resolve_token_cached(&e.syntax, token) or_return
	return entry.rgba, true
}

// Color runs covering absolute byte range [start, end) of `b` (draw path).
highlight_color_runs :: proc(
	e: ^Editor,
	b: ^model.Buffer,
	start, end: int,
	runs: ^[dynamic]syntax.Color_Run,
) {
	clear(runs)
	if !b.highlight_active || end <= start {
		return
	}
	syntax.color_runs_for_range(&e.syntax, b.highlights[:], start, end, runs)
}

// Color of `token` in the active theme.
resolve_theme_token :: proc(e: ^Editor, token: string) -> (color: u32, ok: bool) {
	entry := syntax.resolve_token_cached(&e.syntax, token) or_return
	return entry.rgba, true
}

// Key of a Buffer's kept parse: its Workspace and Buffer ids.
@(private)
document_key :: proc(e: ^Editor, b: ^model.Buffer) -> u64 {
	for &w in e.model.window.workspaces {
		for &other in w.buffers {
			if &other == b {
				return u64(w.id) << 32 | u64(b.id)
			}
		}
	}
	return u64(b.id)
}

// Per frame: drops kept parses of Buffers that closed.
@(private)
prune_syntax_documents :: proc(e: ^Editor) {
	for key in syntax.document_keys(&e.syntax) {
		alive := false
		for &w in e.model.window.workspaces {
			if u64(w.id) == key >> 32 {
				b := model.find_buffer(&w, model.Buffer_Id(key & 0xffff_ffff))
				alive = b != nil && len(b.language) > 0
				break
			}
		}
		if !alive {
			syntax.forget_document(&e.syntax, key)
		}
	}
}
