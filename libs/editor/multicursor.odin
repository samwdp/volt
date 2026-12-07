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
	// Current length of each linked region (the needle, plus edits made through it).
	span:    int,
	// Text and edit generation before the input event being handled (temp memory).
	snapshot:     string,
	snapshot_gen: u64,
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

// Byte length of each linked match (needle length, then edits through the primary cursor).
multicursor_span :: proc(e: ^Editor) -> int {
	return e.multicursor.span if multicursor_active(e) else 0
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
	e.multicursor.span = 0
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
	state.span = end - start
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
// Sitting just past a word (EOL / after the last character) still counts, like Vim `*`.
@(private)
word_at :: proc(b: ^buffer.Buffer, offset: int) -> (start, end: int, found: bool) {
	n := buffer.length(b)
	if n == 0 {
		return 0, 0, false
	}
	at := offset
	if at >= n ||
	   at > 0 && !is_word_byte(buffer.byte_at(b, at)) && is_word_byte(buffer.byte_at(b, at - 1)) {
		at -= 1
	}
	if at < 0 || at >= n || !is_word_byte(buffer.byte_at(b, at)) {
		return 0, 0, false
	}
	start, end = at, at + 1
	for start > 0 && is_word_byte(buffer.byte_at(b, start - 1)) {
		start -= 1
	}
	for end < n && is_word_byte(buffer.byte_at(b, end)) {
		end += 1
	}
	return start, end, true
}

is_word_byte :: proc(c: u8) -> bool {
	return c == '_' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c >= 0x80
}

// --- Editing ------------------------------------------------------------------------------------
// Every input event while Multicursor Mode is active is diffed against the text before it. When
// the single edit it made lies inside the primary cursor's match, the same edit (same relative
// position, same removed and inserted text) is replayed at every other match, last to first so
// offsets stay valid, as part of the same undo step. This covers typing, Backspace, `x`, `cw`, …
// without per-command code. An edit outside the match ends Multicursor Mode.

@(private)
multicursor_before :: proc(e: ^Editor) {
	state := &e.multicursor
	state.snapshot = ""
	focused := model.focused_buffer(&e.model)
	if focused == nil || !multicursor_valid(e, focused) {
		return
	}
	state.snapshot = buffer.contents(&focused.text, context.temp_allocator)
	state.snapshot_gen = focused.text.edit_gen
}

@(private)
multicursor_after :: proc(e: ^Editor) {
	state := &e.multicursor
	before := state.snapshot
	state.snapshot = ""
	focused := model.focused_buffer(&e.model)
	if len(before) == 0 && state.snapshot_gen == 0 || focused == nil || !multicursor_valid(e, focused) {
		return
	}
	b := &focused.text
	if b.edit_gen == state.snapshot_gen {
		return
	}
	after := buffer.contents(b, context.temp_allocator)
	prefix := 0
	for prefix < len(before) && prefix < len(after) && before[prefix] == after[prefix] {
		prefix += 1
	}
	suffix := 0
	for suffix < len(before) - prefix && suffix < len(after) - prefix &&
	    before[len(before) - 1 - suffix] == after[len(after) - 1 - suffix] {
		suffix += 1
	}
	removed := before[prefix:len(before) - suffix]
	inserted := after[prefix:len(after) - suffix]
	delta := len(inserted) - len(removed)

	match_start := state.ranges[state.primary]
	match_end := match_start + state.span
	edit_end := prefix + len(removed)
	// Overlap the linked match, or append at its end (`a` / `A` / `cw` trailing). Strictly
	// before or after ends Multicursor Mode. Operators like `caw` / `dw` may extend past the
	// word and still belong.
	if edit_end < match_start || prefix > match_end {
		multicursor_clear(e)
		return
	}
	rel := prefix - match_start

	// Mirror at the other matches, highest offset first. Offsets are pre-edit; those after the
	// primary edit move by `delta` first.
	starts := make([]int, len(state.ranges), context.temp_allocator)
	for start, i in state.ranges {
		starts[i] = start
	}
	sorted := make([dynamic]int, context.temp_allocator)
	for i in 0 ..< len(starts) {
		append(&sorted, i)
	}
	// Indices by start, descending.
	for i in 1 ..< len(sorted) {
		for j := i; j > 0 && starts[sorted[j]] > starts[sorted[j - 1]]; j -= 1 {
			sorted[j], sorted[j - 1] = sorted[j - 1], sorted[j]
		}
	}
	was_grouping := b.grouping
	b.grouping = true // join the primary edit's undo group
	cursor := b.cursor
	applied := make([]bool, len(starts), context.temp_allocator)
	applied[state.primary] = true
	for i in sorted {
		if i == state.primary {
			continue
		}
		at := starts[i] + rel
		if starts[i] > match_start {
			at += delta
		}
		if at < 0 || at + len(removed) > buffer.length(b) {
			continue
		}
		if len(removed) > 0 {
			existing, _ := buffer.text_slice(b, at, at + len(removed), context.temp_allocator)
			if existing != removed {
				continue
			}
			buffer.delete_range(b, at, at + len(removed))
		}
		if len(inserted) > 0 {
			buffer.insert(b, at, inserted)
		}
		applied[i] = true
		if at < cursor {
			cursor += delta
		}
	}
	b.grouping = was_grouping
	buffer.set_cursor(b, cursor)

	// Every linked match took the same edit at the same relative offset, so transform the match
	// in match-relative coordinates once. An edit at or inside the start keeps the start (typing
	// into an emptied match grows it); one beginning before the start pulls it back to the edit.
	new_start := min(rel, 0)
	new_end := state.span + delta
	if state.span <= rel + len(removed) {
		new_end = rel + len(inserted)
	}
	clear(&state.ranges)
	primary := 0
	for i in 0 ..< len(starts) {
		if !applied[i] {
			continue
		}
		shift := 0
		for j in 0 ..< len(starts) {
			if applied[j] && starts[j] < starts[i] {
				shift += delta
			}
		}
		if i == state.primary {
			primary = len(state.ranges)
		}
		append(&state.ranges, starts[i] + shift + new_start)
	}
	state.primary = primary
	state.span = max(new_end - new_start, 0)
	state.snapshot_gen = b.edit_gen
}

// Start offsets of the linked cursors' matches (for drawing secondary carets) and the primary
// cursor's column inside its match.
multicursor_carets :: proc(e: ^Editor) -> (starts: []int, primary: int, ok: bool) {
	if !multicursor_active(e) {
		return nil, 0, false
	}
	return e.multicursor.ranges[:], e.multicursor.primary, true
}
