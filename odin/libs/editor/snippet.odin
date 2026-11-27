package editor

import "core:slice"
import "core:strings"
import "libs:buffer"
import "libs:model"
import "user:sdk"

// Snippet Mode: the Minor Mode entered from Insert when a Snippet is accepted. It visits the
// expansion's Insert Points in numeric order; Tab past the last one leaves it.
Snippet_State :: struct {
	active:  bool,
	// The Buffer the Snippet was expanded into.
	buffer:  model.Buffer_Id,
	// Absolute byte offsets of the Insert Points, in visiting order (`$0` first).
	points:  [dynamic]int,
	current: int,
}

// Registers the User Library's Snippet Definitions (views into User Library memory).
set_snippets :: proc(e: ^Editor, snippets: []sdk.Snippet) {
	e.snippets = snippets
}

snippet_mode_active :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	return focused != nil && snippet_mode_valid(e, focused)
}

insert_point_count :: proc(e: ^Editor) -> int {
	return len(e.snippet.points) if snippet_mode_active(e) else 0
}

// Snippets offered for the word before the cursor in the focused Buffer, in definition order.
// A trigger is offered while the typed prefix is a (non-empty) prefix of it. Caller owns the slice.
snippet_matches :: proc(e: ^Editor, allocator := context.temp_allocator) -> []sdk.Snippet {
	matches := make([dynamic]sdk.Snippet, allocator)
	focused := model.focused_buffer(&e.model)
	// Multicursor Mode offers no Snippets.
	if focused == nil || e.vim.mode != .Insert || e.multicursor.active {
		return matches[:]
	}
	start := snippet_prefix_start(&focused.text)
	prefix := buffer.text_slice(&focused.text, start, focused.text.cursor, context.temp_allocator) or_else ""
	if prefix == "" {
		return matches[:]
	}
	for snippet in e.snippets {
		language := string(snippet.language)
		if language != "" && language != focused.language {
			continue
		}
		if strings.has_prefix(string(snippet.trigger), prefix) {
			append(&matches, snippet)
		}
	}
	return matches[:]
}

// Accepts the offered Snippet at `index`: replaces the typed prefix with the expansion (Insert
// Point markers removed) and, when it has Insert Points, enters Snippet Mode at the first one.
// Only possible from Insert mode.
accept_snippet :: proc(e: ^Editor, index: int) -> bool {
	matches := snippet_matches(e)
	focused := model.focused_buffer(&e.model)
	if focused == nil || index < 0 || index >= len(matches) {
		return false
	}
	text, points := expand_snippet_body(string(matches[index].body), context.temp_allocator)
	b := &focused.text
	start := snippet_prefix_start(b)
	buffer.delete_range(b, start, b.cursor) or_return
	buffer.insert(b, start, text) or_return
	// Insert grows the text under the cursor, so re-place it explicitly.
	end := start + len(text)
	clear(&e.snippet.points)
	e.snippet.active = false
	if len(points) == 0 {
		buffer.set_cursor(b, end)
		return true
	}
	for point in points {
		append(&e.snippet.points, start + point)
	}
	e.snippet.active = true
	e.snippet.buffer = focused.id
	e.snippet.current = 0
	buffer.set_cursor(b, e.snippet.points[0])
	return true
}

// snippet.accept: accepts the first offered Snippet.
snippet_accept_first :: proc(e: ^Editor) {
	accept_snippet(e, 0)
}

// snippet.next: moves to the next Insert Point; past the last one, leaves Snippet Mode.
snippet_next :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if !e.snippet.active {
		return
	}
	e.snippet.current += 1
	if e.snippet.current >= len(e.snippet.points) {
		snippet_leave(e)
		return
	}
	buffer.set_cursor(b, e.snippet.points[e.snippet.current])
}

// snippet.previous: moves to the previous Insert Point, stopping at the first.
snippet_previous :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if !e.snippet.active {
		return
	}
	e.snippet.current = max(e.snippet.current - 1, 0)
	buffer.set_cursor(b, e.snippet.points[e.snippet.current])
}

// snippet.cancel: leaves Snippet Mode; the Buffer stays in Insert.
snippet_leave :: proc(e: ^Editor) {
	e.snippet.active = false
	clear(&e.snippet.points)
}

// Snippet Mode only lives while its Buffer is focused in Insert mode.
@(private)
snippet_mode_valid :: proc(e: ^Editor, focused: ^model.Buffer) -> bool {
	if !e.snippet.active {
		return false
	}
	if e.vim.mode != .Insert || focused.id != e.snippet.buffer {
		snippet_leave(e)
		return false
	}
	return true
}

// Shifts the remaining Insert Points after an edit changed the Buffer length from `before_len`
// with the cursor at `before_cursor`, so Tab still lands where the user expects.
@(private)
snippet_track_edit :: proc(e: ^Editor, b: ^buffer.Buffer, before_len, before_cursor: int) {
	if !e.snippet.active {
		return
	}
	delta := buffer.length(b) - before_len
	if delta == 0 {
		return
	}
	pos := min(before_cursor, b.cursor)
	for &point in e.snippet.points {
		if point > pos {
			point = max(point + delta, pos)
		}
	}
}

// Offset where the word being typed starts: trigger characters are letters, digits, `_` and `/`.
@(private)
snippet_prefix_start :: proc(b: ^buffer.Buffer) -> int {
	start := b.cursor
	for start > 0 {
		ch := buffer.byte_at(b, start - 1)
		if !(ch == '_' || ch == '/' || ch >= 'a' && ch <= 'z' || ch >= 'A' && ch <= 'Z' || ch >= '0' && ch <= '9') {
			break
		}
		start -= 1
	}
	return start
}

// Removes `$N` markers from `body`; returns the text and the marker offsets (into that text)
// ordered by marker number, `$0` first. A repeated number keeps its first occurrence.
@(private)
expand_snippet_body :: proc(body: string, allocator := context.temp_allocator) -> (text: string, points: []int) {
	Marker :: struct {
		number: int,
		offset: int,
	}
	out := strings.builder_make(allocator)
	markers := make([dynamic]Marker, context.temp_allocator)
	i := 0
	for i < len(body) {
		if body[i] == '$' && i + 1 < len(body) && body[i + 1] >= '0' && body[i + 1] <= '9' {
			j := i + 1
			number := 0
			for j < len(body) && body[j] >= '0' && body[j] <= '9' {
				number = number * 10 + int(body[j] - '0')
				j += 1
			}
			seen := false
			for marker in markers {
				seen ||= marker.number == number
			}
			if !seen {
				append(&markers, Marker{number, strings.builder_len(out)})
			}
			i = j
			continue
		}
		strings.write_byte(&out, body[i])
		i += 1
	}
	slice.sort_by(markers[:], proc(a, b: Marker) -> bool {
		return a.number < b.number
	})
	ordered := make([]int, len(markers), allocator)
	for marker, k in markers {
		ordered[k] = marker.offset
	}
	return strings.to_string(out), ordered
}
