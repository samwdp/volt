package ui

import "core:strings"
import "core:unicode/utf8"

// First `cols` runes of `s`.
clip_cols :: proc(s: string, cols: int) -> string {
	n := 0
	for _, i in s {
		if n == cols {
			return s[:i]
		}
		n += 1
	}
	return s
}

// Keeps the tail behind `...` so filenames stay visible.
truncate_keep_end :: proc(text: string, max_cols: int, allocator := context.allocator) -> string {
	if len(text) == 0 || max_cols <= 0 {
		return ""
	}
	n := utf8.rune_count_in_string(text)
	if n <= max_cols {
		return text
	}
	ellipsis :: "..."
	if max_cols <= len(ellipsis) {
		return ellipsis
	}
	skip := n - (max_cols - len(ellipsis))
	seen := 0
	start := 0
	for _, i in text {
		if seen == skip {
			start = i
			break
		}
		seen += 1
	}
	return strings.concatenate({ellipsis, text[start:]}, allocator)
}

// Full label, else fish-shrunk directories (`src/dir1/dir2/test.rs` -> `s/d/d/test.rs`), else
// `...tail`.
truncate_label :: proc(text: string, max_cols: int, allocator := context.allocator) -> string {
	if max_cols <= 0 {
		return ""
	}
	if utf8.rune_count_in_string(text) <= max_cols {
		return text
	}
	if shrunk, ok := shrink_path_directories(text, allocator); ok {
		if utf8.rune_count_in_string(shrunk) <= max_cols {
			return shrunk
		}
	}
	return truncate_keep_end(text, max_cols, allocator)
}

@(private)
shrink_path_directories :: proc(path: string, allocator := context.allocator) -> (string, bool) {
	backslash := strings.index_byte(path, '\\') >= 0
	slash := strings.index_byte(path, '/') >= 0
	if !backslash && !slash {
		return "", false
	}
	sep: u8 = '\\' if backslash && !slash else '/'
	raw := strings.split(path, "/" if sep == '/' else "\\", context.temp_allocator)
	segments := make([dynamic]string, 0, len(raw), context.temp_allocator)
	for part in raw {
		if len(part) > 0 {
			append(&segments, part)
		}
	}
	if len(segments) == 0 {
		return "", false
	}
	if len(segments) == 1 {
		return strings.clone(segments[0], allocator), true
	}
	b := strings.builder_make(allocator)
	for seg, i in segments {
		if i > 0 {
			strings.write_byte(&b, sep)
		}
		if i == len(segments) - 1 || strings.has_suffix(seg, ":") || seg == ".." {
			strings.write_string(&b, seg)
		} else {
			r, _ := utf8.decode_rune_in_string(seg)
			strings.write_rune(&b, r)
		}
	}
	return strings.to_string(b), true
}

// Word wrap over `\n`-separated text; markdown code-fence lines are dropped.
Wrap_Iter :: struct {
	text:  string,
	pos:   int,
	cols:  int,
	fresh: bool,
}

wrap_iter :: proc(text: string, cols: int) -> Wrap_Iter {
	return {text = text, cols = cols, fresh = true}
}

wrap_next :: proc(it: ^Wrap_Iter) -> (line: string, ok: bool) {
	for it.pos < len(it.text) {
		rest := it.text[it.pos:]
		newline := strings.index_byte(rest, '\n')
		raw := rest if newline < 0 else rest[:newline]
		consumed_line := len(raw) + (0 if newline < 0 else 1)
		if it.fresh && strings.has_prefix(strings.trim_left_space(raw), "```") {
			it.pos += consumed_line
			continue
		}
		logical := strings.trim_right(raw, "\r")
		if utf8.rune_count_in_string(logical) <= it.cols {
			it.pos += consumed_line
			it.fresh = true
			return logical, true
		}
		window := clip_cols(logical, it.cols)
		cut := strings.last_index_byte(window, ' ')
		if cut > 0 {
			it.pos += cut + 1
			it.fresh = false
			return window[:cut], true
		}
		it.pos += len(window)
		it.fresh = false
		return window, true
	}
	return "", false
}
