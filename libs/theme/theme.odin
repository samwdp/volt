// Package theme loads TOML theme files from the Odin themes/ directory.
package theme

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "libs:settings"
import "libs:shell"
import "libs:toml"

DEFAULT_THEME_ID :: "gruvbox-dark"

Theme :: struct {
	id:      string,
	name:    string,
	tokens:  map[string]u32, // token -> 0xRRGGBBAA
	// Why the file could not be used, or which entries were skipped (owned; empty when fine).
	problem: string,
}

destroy :: proc(t: ^Theme) {
	delete(t.id)
	delete(t.name)
	for key in t.tokens {
		delete(key)
	}
	delete(t.tokens)
	delete(t.problem)
	t^ = {}
}

// Loads `themes/<id>.toml` (default gruvbox-dark). Missing file yields empty tokens.
load :: proc(id := DEFAULT_THEME_ID, allocator := context.allocator) -> Theme {
	theme_id := id if id != "" else DEFAULT_THEME_ID
	path := settings.theme_path(theme_id, allocator)
	defer delete(path)
	t: Theme
	t.id = strings.clone(theme_id, allocator)
	t.name = strings.clone(theme_id, allocator)
	t.tokens = make(map[string]u32, allocator)
	if len(path) == 0 || !os.exists(path) {
		return t
	}
	data, err := os.read_entire_file(path, allocator)
	if err != nil {
		t.problem = fmt.aprintf("%s: cannot read the file", path, allocator = allocator)
		return t
	}
	defer delete(data)
	parse_theme_toml(string(data), &t, allocator)
	return t
}

// Theme ids available in `themes/`.
list_ids :: proc(allocator := context.allocator) -> []string {
	return settings.theme_ids(allocator)
}

color :: proc(t: ^Theme, token: string) -> (shell.Color, bool) {
	rgba, ok := t.tokens[token]
	if !ok {
		return {}, false
	}
	return shell.color_from_rgba(rgba), true
}

// `id`/`name`, a `[pallet]` (or `[palette]`) of named colours, and `[tokens]` whose values are
// `#rrggbb[aa]` or `pallet.<name>` (a `;style` suffix is ignored). A syntax error leaves no tokens;
// a bad colour or unknown palette name skips that token. Both are reported in `problem`.
@(private)
parse_theme_toml :: proc(text: string, t: ^Theme, allocator := context.allocator) {
	root, parse_err := toml.parse(text, context.temp_allocator)
	if e, failed := parse_err.?; failed {
		t.problem = fmt.aprintf("line %d, column %d: %s", e.line, e.column, e.message, allocator = allocator)
		return
	}
	problems := make([dynamic]string, context.temp_allocator)
	if id, ok := root.values["id"].(string); ok {
		delete(t.id, allocator)
		t.id = strings.clone(id, allocator)
	}
	if name, ok := root.values["name"].(string); ok {
		delete(t.name, allocator)
		t.name = strings.clone(name, allocator)
	}
	palette := make(map[string]u32, context.temp_allocator)
	table, has_palette := root.values["pallet"].(^toml.Table)
	if !has_palette {
		table, has_palette = root.values["palette"].(^toml.Table)
	}
	if has_palette {
		for key, i in table.keys {
			value, is_string := table.values[key].(string)
			rgba, ok := parse_hex_color(value)
			if !is_string || !ok {
				append(&problems, fmt.tprintf("line %d: pallet.%s is not a #rrggbb colour", table.key_lines[i], key))
				continue
			}
			palette[key] = rgba
		}
	}
	if tokens, ok := root.values["tokens"].(^toml.Table); ok {
		for key, i in tokens.keys {
			value, is_string := tokens.values[key].(string)
			rgba, resolved := resolve_token_value(value, palette)
			if !is_string || !resolved {
				append(&problems, fmt.tprintf("line %d: token %q: %q is not a colour or known pallet name", tokens.key_lines[i], key, value))
				continue
			}
			t.tokens[strings.clone(key, allocator)] = rgba
		}
	}
	if len(problems) > 0 {
		t.problem = strings.join(problems[:], "; ", allocator)
	}
}

@(private)
resolve_token_value :: proc(value: string, palette: map[string]u32) -> (u32, bool) {
	// "pallet.foreground;bold" → take colour part only.
	base := value
	if semi := strings.index_byte(base, ';'); semi >= 0 {
		base = base[:semi]
	}
	base = strings.trim_space(base)
	if strings.has_prefix(base, "pallet.") || strings.has_prefix(base, "palette.") {
		name := base[strings.index_byte(base, '.') + 1:]
		rgba, ok := palette[name]
		return rgba, ok
	}
	if strings.has_prefix(base, "#") {
		return parse_hex_color(base)
	}
	return 0, false
}

@(private)
parse_hex_color :: proc(value: string) -> (u32, bool) {
	hex := strings.trim_space(value)
	if strings.has_prefix(hex, "#") {
		hex = hex[1:]
	}
	n := len(hex)
	if n != 6 && n != 8 {
		return 0, false
	}
	rgb, ok := strconv.parse_u64_of_base(hex[:min(n, 6)], 16)
	if !ok {
		return 0, false
	}
	alpha: u64 = 0xff
	if n == 8 {
		a, aok := strconv.parse_u64_of_base(hex[6:], 16)
		if !aok {
			return 0, false
		}
		alpha = a
	}
	return u32(rgb << 8) | u32(alpha), true
}
