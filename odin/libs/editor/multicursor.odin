package editor

import "libs:buffer"
import "libs:model"

// Multicursor Mode: the Minor Mode active while linked multicursors exist on the focused Buffer.
// Each cursor sits on an exact (whole-word) match of `needle`; the newest one is the primary
// cursor. While active, `n` / `p` add the next / previous match instead of search-repeat / paste.
Multicursor_State :: struct {
	active:  bool,
	buffer:  model.Buffer_Id,
	// The word the cursors are linked to; owned.
	needle:  string,
	// Start offsets of the matches that have a cursor, oldest first.
	ranges:  [dynamic]int,
	// Index into `ranges` of the primary cursor.
	primary: int,
	// Column of the primary cursor inside its match.
	col:     int,
}

multicursor_active :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	return focused != nil && multicursor_valid(e, focused)
}

// Number of linked cursors; zero outside Multicursor Mode.
multicursor_count :: proc(e: ^Editor) -> int {
	return len(e.multicursor.ranges) if multicursor_active(e) else 0
}

multicursor_needle :: proc(e: ^Editor) -> string {
	return e.multicursor.needle if multicursor_active(e) else ""
}

// multicursor.add-next-match: seeds Multicursor Mode from the word under the cursor, or else adds
// a cursor at the next match after the primary one (wrapping around the Buffer).
multicursor_add_next :: proc(e: ^Editor, b: ^buffer.Buffer) {
	// A fresh seed is the whole action: it leaves one cursor on the word under the cursor.
	active, seeded := multicursor_seed(e, b)
	if !active || seeded {
		return
	}
	if next, found := multicursor_find(e, b, true); found {
		multicursor_push(e, b, next)
	}
}

// multicursor.add-previous-match: adds a cursor at the previous match before the primary one.
// Does nothing outside Multicursor Mode.
multicursor_add_previous :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if !e.multicursor.active {
		return
	}
	if previous, found := multicursor_find(e, b, false); found {
		multicursor_push(e, b, previous)
	}
}

// multicursor.select-all-matches: a cursor on every exact match of the word.
multicursor_select_all :: proc(e: ^Editor, b: ^buffer.Buffer) {
	if active, _ := multicursor_seed(e, b); !active {
		return
	}
	for {
		next, found := multicursor_find(e, b, true)
		if !found {
			return
		}
		multicursor_push(e, b, next)
	}
}

// Leaves Multicursor Mode; the primary cursor stays where it is.
multicursor_clear :: proc(e: ^Editor) {
	e.multicursor.active = false
	if len(e.multicursor.needle) > 0 {
		delete(e.multicursor.needle)
	}
	e.multicursor.needle = ""
	clear(&e.multicursor.ranges)
	e.multicursor.primary = 0
}

// Multicursor Mode only lives while its Buffer is focused.
@(private)
multicursor_valid :: proc(e: ^Editor, focused: ^model.Buffer) -> bool {
	if !e.multicursor.active {
		return false
	}
	if focused.id != e.multicursor.buffer {
		multicursor_clear(e)
		return false
	}
	return true
}

// Starts Multicursor Mode on the word under the cursor unless it is already active.
@(private)
multicursor_seed :: proc(e: ^Editor, b: ^buffer.Buffer) -> (active, seeded: bool) {
	state := &e.multicursor
	if state.active {
		return true, false
	}
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return false, false
	}
	start, end, found := word_at(b, b.cursor)
	if !found {
		return false, false
	}
	state.active = true
	state.buffer = focused.id
	state.needle = buffer.text_slice(b, start, end) or_else ""
	clear(&state.ranges)
	append(&state.ranges, start)
	state.primary = 0
	state.col = b.cursor - start
	return true, true
}

@(private)
multicursor_push :: proc(e: ^Editor, b: ^buffer.Buffer, start: int) {
	state := &e.multicursor
	append(&state.ranges, start)
	state.primary = len(state.ranges) - 1
	buffer.set_cursor(b, start + min(state.col, len(state.needle) - 1))
}

// The nearest match without a cursor: after the primary one when `forward`, before it otherwise,
// wrapping around the Buffer.
@(private)
multicursor_find :: proc(e: ^Editor, b: ^buffer.Buffer, forward: bool) -> (int, bool) {
	state := &e.multicursor
	needle := state.needle
	n := buffer.length(b)
	primary := state.ranges[state.primary]
	origin := primary + len(needle) if forward else primary
	// Walk every start offset once, starting next to the primary match.
	for step in 0 ..< n {
		offset := (origin + step) % n if forward else ((origin - 1 - step) % n + n) % n
		if !match_at(b, offset, needle) {
			continue
		}
		taken := false
		for existing in state.ranges {
			taken ||= existing == offset
		}
		if !taken {
			return offset, true
		}
	}
	return 0, false
}

// True when `needle` occurs at `offset` as a whole word.
@(private)
match_at :: proc(b: ^buffer.Buffer, offset: int, needle: string) -> bool {
	n := buffer.length(b)
	if offset < 0 || offset + len(needle) > n {
		return false
	}
	for i in 0 ..< len(needle) {
		if buffer.byte_at(b, offset + i) != needle[i] {
			return false
		}
	}
	if offset > 0 && is_word_byte(buffer.byte_at(b, offset - 1)) {
		return false
	}
	end := offset + len(needle)
	return !(end < n && is_word_byte(buffer.byte_at(b, end)))
}

// Byte range of the identifier word containing `offset`, if the cursor is on one.
@(private)
word_at :: proc(b: ^buffer.Buffer, offset: int) -> (start, end: int, found: bool) {
	n := buffer.length(b)
	if offset < 0 || offset >= n || !is_word_byte(buffer.byte_at(b, offset)) {
		return 0, 0, false
	}
	start, end = offset, offset + 1
	for start > 0 && is_word_byte(buffer.byte_at(b, start - 1)) {
		start -= 1
	}
	for end < n && is_word_byte(buffer.byte_at(b, end)) {
		end += 1
	}
	return start, end, true
}

@(private)
is_word_byte :: proc(c: u8) -> bool {
	return c == '_' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c >= 0x80
}
