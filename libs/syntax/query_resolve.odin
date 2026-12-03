package syntax

import "core:os"
import "core:path/filepath"
import "core:strings"

// Flattens nvim-treesitter `; inherits: a,b` directives the same way Rust
// `resolve_bundled_query_source` does: pull each inherited `highlights.scm` from
// `query_dir/<lang>/`, recurse, then append this file's body.

@(private)
resolve_bundled_highlight :: proc(query_dir, language_id: string, allocator := context.allocator) -> (text: string, ok: bool) {
	return resolve_bundled_query(query_dir, language_id, "highlights.scm", allocator)
}

@(private)
resolve_bundled_query :: proc(query_dir, language_id, file_name: string, allocator := context.allocator) -> (text: string, ok: bool) {
	if len(query_dir) == 0 || len(language_id) == 0 || len(file_name) == 0 {
		return "", false
	}
	stack := make([dynamic]string, context.temp_allocator)
	return resolve_bundled_query_rec(query_dir, language_id, file_name, &stack, allocator)
}

@(private)
resolve_bundled_query_rec :: proc(
	query_dir, language_id, file_name: string,
	stack: ^[dynamic]string,
	allocator := context.allocator,
) -> (
	text: string,
	ok: bool,
) {
	key := strings.concatenate({language_id, "/", file_name}, context.temp_allocator)
	for id in stack {
		if id == key {
			return "", false
		}
	}
	path := filepath.join({query_dir, language_id, file_name}, context.temp_allocator) or_else ""
	raw, read_err := os.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return "", false
	}
	append(stack, key)
	defer pop(stack)
	return resolve_query_source(string(raw), query_dir, file_name, stack, allocator)
}

// Resolves inherits in `raw` against `query_dir`. No inherits → clone of body.
@(private)
resolve_query_source :: proc(
	raw, query_dir, file_name: string,
	stack: ^[dynamic]string,
	allocator := context.allocator,
) -> (
	text: string,
	ok: bool,
) {
	inherited, body := parse_query_inherits(raw, context.temp_allocator)
	if len(inherited) == 0 {
		return strings.clone(body, allocator), true
	}
	if len(query_dir) == 0 {
		return strings.clone(body, allocator), true
	}
	parts := make([dynamic]string, context.temp_allocator)
	for lang in inherited {
		part, part_ok := resolve_bundled_query_rec(query_dir, lang, file_name, stack, context.temp_allocator)
		if !part_ok {
			return "", false
		}
		append(&parts, part)
	}
	if len(body) > 0 {
		append(&parts, body)
	}
	return strings.join(parts[:], "\n", allocator), true
}

// Splits `; inherits: a, b` lines from the query body (Rust `parse_query_inherits`).
@(private)
parse_query_inherits :: proc(source: string, allocator := context.allocator) -> (inherited: []string, body: string) {
	langs := make([dynamic]string, allocator)
	body_lines := make([dynamic]string, context.temp_allocator)
	had_trailing := strings.has_suffix(source, "\n")
	for line in strings.split_lines(source, context.temp_allocator) {
		trimmed := strings.trim_left_space(line)
		if strings.has_prefix(trimmed, "; inherits:") {
			inherit := strings.trim_prefix(trimmed, "; inherits:")
			for part in strings.split(inherit, ",", context.temp_allocator) {
				name := strings.trim_space(part)
				if len(name) == 0 {
					continue
				}
				dup := false
				for existing in langs {
					if existing == name {
						dup = true
						break
					}
				}
				if !dup {
					append(&langs, strings.clone(name, allocator))
				}
			}
			continue
		}
		append(&body_lines, line)
	}
	joined := strings.join(body_lines[:], "\n", allocator)
	if had_trailing && !strings.has_suffix(joined, "\n") {
		joined = strings.concatenate({joined, "\n"}, allocator)
	}
	return langs[:], joined
}
