package editor

import "core:unicode"
import "core:unicode/utf8"
import "libs:buffer"

// The one matcher behind every in-Buffer search: the `/` `?` popup rows, the inline `/` prompt
// (`d/foo`), `n`, `N`, `*` and `#`. Rust kept three copies of this logic (the popup's
// `vim_search_entries`, `search_buffer` for n/N, and the char helpers in vim_motion.rs) and they
// disagreed: the popup matched per line while `n` ran its fuzzy fallback across the whole buffer,
// so a fuzzy hit could span many lines and the row `n` landed on was not one the popup had listed.
// Here both ask `search_hits`, so whatever the popup lists is exactly what `n` walks through.
//
// Rules:
// - Smartcase: a query with no uppercase letter ignores case; one with an uppercase letter is
//   case-sensitive. (Rust's `search_is_case_sensitive` always said false, so `/Foo` could not
//   tell `Foo` from `foo`.)
// - Exact first: every substring match on every line.
// - Fuzzy fallback, only when nothing in the Buffer matches exactly: the query's characters in
//   order within one line (`hdlr` finds `handler`). Each line gives at most one hit, its tightest
//   window (leftmost on a tie). Rust listed one row per start position, so a single line could
//   fill the popup with near-identical rows.

Search_Pattern :: struct {
	text:           string,
	case_sensitive: bool,
}

// One match: where it starts (line, byte column, buffer offset) and how many bytes it covers.
Search_Hit :: struct {
	line:   int,
	col:    int,
	offset: int,
	len:    int,
}

// Smartcase: case matters only when the query has an uppercase letter.
search_pattern :: proc(query: string) -> Search_Pattern {
	for r in query {
		if unicode.is_upper(r) {
			return {text = query, case_sensitive = true}
		}
	}
	return {text = query, case_sensitive = false}
}

@(private)
search_fold_byte :: #force_inline proc(c: u8, case_sensitive: bool) -> u8 {
	if !case_sensitive && c >= 'A' && c <= 'Z' {
		return c + ('a' - 'A')
	}
	return c
}

@(private)
search_fold_rune :: #force_inline proc(r: rune, case_sensitive: bool) -> rune {
	return case_sensitive ? r : unicode.to_lower(r)
}

// Exact match of the pattern at byte `col` of `line`. ASCII letters fold; other bytes compare
// as they are, which is safe in UTF-8 because folding never touches bytes >= 0x80.
@(private)
search_exact_at :: proc(line: string, col: int, p: Search_Pattern) -> bool {
	n := len(p.text)
	if n == 0 || col < 0 || col + n > len(line) {
		return false
	}
	for k in 0 ..< n {
		if search_fold_byte(line[col + k], p.case_sensitive) != search_fold_byte(p.text[k], p.case_sensitive) {
			return false
		}
	}
	return true
}

// Tightest fuzzy window on `line`: the query's runes in order, compared rune by rune so a
// multi-byte character is never split. Greedy matching from a fixed start gives the shortest
// window for that start; the shortest over all starts wins.
@(private)
search_fuzzy_line :: proc(line: string, p: Search_Pattern) -> (col, length: int, ok: bool) {
	first, first_size := utf8.decode_rune_in_string(p.text)
	if first_size == 0 {
		return 0, 0, false
	}
	first = search_fold_rune(first, p.case_sensitive)
	best_len := max(int)
	for start := 0; start < len(line); {
		r, size := utf8.decode_rune_in_string(line[start:])
		if search_fold_rune(r, p.case_sensitive) == first {
			at := start + size
			matched := true
			for want in p.text[first_size:] {
				target := search_fold_rune(want, p.case_sensitive)
				found := false
				for at < len(line) {
					c, csize := utf8.decode_rune_in_string(line[at:])
					at += csize
					if search_fold_rune(c, p.case_sensitive) == target {
						found = true
						break
					}
				}
				if !found {
					matched = false
					break
				}
			}
			if !matched {
				// No later start can finish either: the tail is the same or shorter.
				break
			}
			if at - start < best_len {
				best_len = at - start
				col = start
				ok = true
			}
		}
		start += size
	}
	return col, best_len if ok else 0, ok
}

// Every hit of `query` in the Buffer, in order, at most `limit`. Exact matches when there are
// any; otherwise fuzzy ones, and `fuzzy` says so. Allocated in the temp allocator.
search_hits :: proc(b: ^buffer.Buffer, query: string, limit := max(int)) -> (hits: [dynamic]Search_Hit, fuzzy: bool) {
	hits = make([dynamic]Search_Hit, context.temp_allocator)
	if len(query) == 0 || limit <= 0 {
		return hits, false
	}
	p := search_pattern(query)
	lines := buffer.line_count(b)
	for line in 0 ..< lines {
		content, ok := line_text_no_nl(b, line)
		if !ok {
			continue
		}
		start := buffer.offset_of_line(b, line)
		// One hit per match, so a second match on a line is reachable too.
		for col := 0; col + len(p.text) <= len(content); col += 1 {
			if search_exact_at(content, col, p) {
				append(&hits, Search_Hit{line = line, col = col, offset = start + col, len = len(p.text)})
				if len(hits) >= limit {
					return hits, false
				}
				col += len(p.text) - 1
			}
		}
	}
	if len(hits) > 0 {
		return hits, false
	}
	for line in 0 ..< lines {
		content, ok := line_text_no_nl(b, line)
		if !ok {
			continue
		}
		if col, length, found := search_fuzzy_line(content, p); found {
			append(&hits, Search_Hit{line = line, col = col, offset = buffer.offset_of_line(b, line) + col, len = length})
			if len(hits) >= limit {
				break
			}
		}
	}
	return hits, true
}

// The hit `n` / `N` land on: the first one at or after `from` going forward (the first in the
// Buffer when none is), or the last one before `from` going backward (the last in the Buffer
// when none is), the same wrap the popup uses to pick its selected row.
@(private)
search_find :: proc(b: ^buffer.Buffer, query: string, from: int, forward: bool) -> (int, bool) {
	hits, _ := search_hits(b, query)
	if len(hits) == 0 {
		return 0, false
	}
	if forward {
		for hit in hits {
			if hit.offset >= from {
				return hit.offset, true
			}
		}
		return hits[0].offset, true
	}
	#reverse for hit in hits {
		if hit.offset < from {
			return hit.offset, true
		}
	}
	return hits[len(hits) - 1].offset, true
}
