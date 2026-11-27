// Package settings loads Odin-tree config that lives next to the runnable build.
// Paths resolve under the Odin root (the directory that contains `config/`, `themes/`, `assets/`).
package settings

import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

// Subset of `config/global.toml` [options] that the Odin shell can apply today.
Options :: struct {
	scrolloff:             int,
	font_size:             int,
	line_height:           f32,
	cursor_roundness:      int,
	relative_line_numbers: bool,
	loaded_from:           string,
}

DEFAULT_OPTIONS :: Options {
	scrolloff = 5,
	font_size = 20,
	line_height = 1.0,
	cursor_roundness = 3,
	relative_line_numbers = true,
}

// Finds the Odin root: directory containing `config/global.toml`, walking from the
// executable directory upward. Empty when not found. Caller owns the result.
odin_root :: proc(allocator := context.allocator) -> string {
	dir, err := os.get_executable_directory(allocator)
	if err != nil {
		return ""
	}
	cur, clean_err := filepath.clean(dir, allocator)
	delete(dir)
	if clean_err != nil {
		return ""
	}
	for _ in 0 ..< 4 {
		candidate, join_err := filepath.join({cur, "config", "global.toml"}, allocator)
		if join_err != nil {
			delete(cur)
			return ""
		}
		exists := os.exists(candidate)
		delete(candidate)
		if exists {
			return cur
		}
		parent := parent_dir(cur, allocator)
		delete(cur)
		if parent == "" {
			return ""
		}
		cur = parent
	}
	delete(cur)
	return ""
}

// Absolute path under the Odin root. Caller owns the result.
path_under_root :: proc(parts: []string, allocator := context.allocator) -> string {
	root := odin_root(allocator)
	if root == "" {
		joined, _ := filepath.join(parts, allocator)
		return joined
	}
	defer delete(root)
	pieces := make([]string, 1 + len(parts), context.temp_allocator)
	pieces[0] = root
	for i in 0 ..< len(parts) {
		pieces[1 + i] = parts[i]
	}
	joined, _ := filepath.join(pieces, allocator)
	return joined
}

config_path :: proc(allocator := context.allocator) -> string {
	return path_under_root({"config", "global.toml"}, allocator)
}

theme_path :: proc(id: string, allocator := context.allocator) -> string {
	return path_under_root({"themes", strings.concatenate({id, ".toml"}, context.temp_allocator)}, allocator)
}

assets_dir :: proc(allocator := context.allocator) -> string {
	return path_under_root({"assets"}, allocator)
}

grammars_dir :: proc(allocator := context.allocator) -> string {
	if override, found := os.lookup_env("VOLT_GRAMMAR_DIR", allocator); found && override != "" {
		return override
	}
	if appdata, found := os.lookup_env("LOCALAPPDATA", allocator); found && appdata != "" {
		defer delete(appdata)
		joined, _ := filepath.join({appdata, "volt", "grammars"}, allocator)
		return joined
	}
	return strings.clone("", allocator)
}

// Reads `config/global.toml` when present. Missing file returns defaults.
load :: proc(allocator := context.allocator) -> Options {
	opts := DEFAULT_OPTIONS
	path := config_path(allocator)
	defer delete(path)
	if len(path) == 0 || !os.exists(path) {
		return opts
	}
	data, err := os.read_entire_file(path, allocator)
	if err != nil {
		return opts
	}
	defer delete(data)

	opts.loaded_from = strings.clone(path, allocator)
	text := string(data)
	in_options := false
	for line in strings.split_lines_iterator(&text) {
		trimmed := strings.trim_space(line)
		if len(trimmed) == 0 || strings.has_prefix(trimmed, "#") {
			continue
		}
		if strings.has_prefix(trimmed, "[") {
			in_options = trimmed == "[options]"
			continue
		}
		if !in_options {
			continue
		}
		eq := strings.index_byte(trimmed, '=')
		if eq <= 0 {
			continue
		}
		key := strings.trim_space(trimmed[:eq])
		value := strings.trim_space(trimmed[eq + 1:])
		if strings.has_prefix(key, "\"") && strings.has_suffix(key, "\"") && len(key) >= 2 {
			key = key[1:len(key) - 1]
		}
		if strings.has_prefix(value, "\"") && strings.has_suffix(value, "\"") && len(value) >= 2 {
			value = value[1:len(value) - 1]
		}
		switch key {
		case "scrolloff":
			if n, ok := strconv.parse_int(value); ok {
				opts.scrolloff = n
			}
		case "font_size":
			if n, ok := strconv.parse_int(value); ok {
				opts.font_size = n
			}
		case "line_height":
			if n, ok := strconv.parse_f32(value); ok {
				opts.line_height = n
			}
		case "cursor_roundness":
			if n, ok := strconv.parse_int(value); ok {
				opts.cursor_roundness = n
			}
		case "ui.line-number.relative":
			opts.relative_line_numbers = value == "true"
		}
	}
	return opts
}

destroy_options :: proc(opts: ^Options) {
	if len(opts.loaded_from) > 0 {
		delete(opts.loaded_from)
		opts.loaded_from = ""
	}
}

@(private)
parent_dir :: proc(path: string, allocator := context.allocator) -> string {
	cleaned := strings.trim_right(path, "/\\")
	idx := strings.last_index_any(cleaned, "/\\")
	if idx <= 0 {
		return ""
	}
	return strings.clone(cleaned[:idx], allocator)
}
