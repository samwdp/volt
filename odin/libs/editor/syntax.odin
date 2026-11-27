package editor

import "libs:buffer"
import "libs:model"
import "libs:syntax"
import "user:sdk"

// Registers the User Library's languages and themes. The tree-sitter runtime is loaded from
// `runtime_path` and grammars from `grammar_dir`; either may be missing without failing boot.
set_syntax :: proc(e: ^Editor, runtime_path, grammar_dir: string, languages: []sdk.Language, themes: []sdk.Theme) {
	syntax.destroy(&e.syntax)
	syntax.init(&e.syntax, runtime_path, grammar_dir, languages, themes)
}

// Re-highlights a language-bound Buffer when its text changed since the last highlight.
refresh_highlight :: proc(e: ^Editor, b: ^model.Buffer) {
	if b.language == "" {
		return
	}
	contents := buffer.contents(&b.text)
	defer delete(contents)
	hash := fnv1a(contents)
	if b.highlight_active && hash == b.highlight_hash {
		return
	}
	b.highlight_active = syntax.highlight(&e.syntax, b.language, contents, &b.highlights)
	b.highlight_hash = hash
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
	return syntax.resolve_token(&e.syntax, token)
}

// Color of `token` in the active theme.
resolve_theme_token :: proc(e: ^Editor, token: string) -> (color: u32, ok: bool) {
	return syntax.resolve_token(&e.syntax, token)
}

@(private)
fnv1a :: proc(s: string) -> u64 {
	hash := u64(0xcbf29ce484222325)
	for c in transmute([]u8)s {
		hash = (hash ~ u64(c)) * 0x100000001b3
	}
	return hash
}
