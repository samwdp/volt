// Package buffer is the Odin-owned gap-buffer text store behind every editor Buffer.
// Offsets are byte offsets into UTF-8 text.
package buffer

import "base:runtime"
import "core:strings"

MIN_GROW :: 64

Buffer :: struct {
	data:      []u8,
	gap_start: int,
	gap_end:   int,
	cursor:    int,
	history:   [dynamic]Edit,
	// Edits sharing a group undo together. Outside begin_group/end_group every edit is its own group.
	group:     int,
	grouping:  bool,
	allocator: runtime.Allocator,
}

// One reversible change. `text` is owned by the edit; `cursor` is the cursor before the change.
Edit :: struct {
	kind:   Edit_Kind,
	offset: int,
	text:   string,
	cursor: int,
	group:  int,
}

Edit_Kind :: enum {
	Insert,
	Delete,
}

init :: proc(b: ^Buffer, allocator := context.allocator) {
	b^ = {
		allocator = allocator,
	}
	b.history.allocator = allocator
}

destroy :: proc(b: ^Buffer) {
	for edit in b.history {
		delete(edit.text, b.allocator)
	}
	delete(b.history)
	delete(b.data, b.allocator)
	b^ = {}
}

// Replaces all text with `s` as the baseline: history is dropped and the cursor lands at the end.
load :: proc(b: ^Buffer, s: string) {
	for edit in b.history {
		delete(edit.text, b.allocator)
	}
	clear(&b.history)
	delete(b.data, b.allocator)
	b.data = nil
	b.gap_start = 0
	b.gap_end = 0
	b.cursor = 0
	raw_insert(b, 0, s)
	b.cursor = len(s)
}

// Number of bytes of text (excluding the gap).
length :: proc(b: ^Buffer) -> int {
	return len(b.data) - (b.gap_end - b.gap_start)
}

// Copies bytes [start, end) into a new string owned by the caller.
text_slice :: proc(
	b: ^Buffer,
	start, end: int,
	allocator := context.allocator,
) -> (
	result: string,
	ok: bool,
) {
	if start < 0 || end < start || end > length(b) {
		return "", false
	}
	builder := strings.builder_make_len_cap(0, end - start, allocator)
	for i in start ..< end {
		strings.write_byte(&builder, byte_at(b, i))
	}
	return strings.to_string(builder), true
}

contents :: proc(b: ^Buffer, allocator := context.allocator) -> string {
	s, _ := text_slice(b, 0, length(b), allocator)
	return s
}

// Inserts `s` at byte `offset`. The cursor moves with the text when it sits at or after `offset`.
insert :: proc(b: ^Buffer, offset: int, s: string) -> bool {
	if offset < 0 || offset > length(b) {
		return false
	}
	record(b, .Insert, offset, s)
	raw_insert(b, offset, s)
	if b.cursor >= offset {
		b.cursor += len(s)
	}
	return true
}

// Removes bytes [start, end). The cursor follows the text it was after.
delete_range :: proc(b: ^Buffer, start, end: int) -> bool {
	removed := text_slice(b, start, end, b.allocator) or_return
	append(&b.history, Edit{kind = .Delete, offset = start, text = removed, cursor = b.cursor, group = next_group(b)})
	raw_remove(b, start, end)
	if b.cursor >= end {
		b.cursor -= end - start
	} else if b.cursor > start {
		b.cursor = start
	}
	return true
}

// Reverts the most recent edit group and restores the cursor it started from.
// False if nothing to undo.
undo :: proc(b: ^Buffer) -> bool {
	if len(b.history) == 0 {
		return false
	}
	group := b.history[len(b.history) - 1].group
	for len(b.history) > 0 && b.history[len(b.history) - 1].group == group {
		edit := pop(&b.history)
		switch edit.kind {
		case .Insert:
			raw_remove(b, edit.offset, edit.offset + len(edit.text))
		case .Delete:
			raw_insert(b, edit.offset, edit.text)
		}
		b.cursor = edit.cursor
		delete(edit.text, b.allocator)
	}
	return true
}

// The first edit of an undo group, as shown in undo history listings.
Group_Summary :: struct {
	kind: Edit_Kind,
	text: string,
}

// One summary per undo group in `history`, oldest first. Text views the buffer; it is valid until the next edit.
group_summaries :: proc(b: ^Buffer, allocator := context.allocator) -> []Group_Summary {
	summaries := make([dynamic]Group_Summary, allocator)
	last := -1
	for edit in b.history {
		if edit.group != last {
			append(&summaries, Group_Summary{kind = edit.kind, text = edit.text})
			last = edit.group
		}
	}
	return summaries[:]
}

// Edits until end_group undo as one step (e.g. a whole Insert-mode session).
begin_group :: proc(b: ^Buffer) {
	b.group += 1
	b.grouping = true
}

end_group :: proc(b: ^Buffer) {
	b.grouping = false
}

// Types `s` at the cursor and advances the cursor past it.
type_text :: proc(b: ^Buffer, s: string) -> bool {
	return insert(b, b.cursor, s)
}

// Moves the cursor, clamped to [0, length].
set_cursor :: proc(b: ^Buffer, offset: int) {
	b.cursor = clamp(offset, 0, length(b))
}

byte_at :: proc(b: ^Buffer, index: int) -> u8 {
	if index < b.gap_start {
		return b.data[index]
	}
	return b.data[index + (b.gap_end - b.gap_start)]
}

// Offset of the first byte of the line containing `offset`.
line_start :: proc(b: ^Buffer, offset: int) -> int {
	i := clamp(offset, 0, length(b))
	for i > 0 && byte_at(b, i - 1) != '\n' {
		i -= 1
	}
	return i
}

// Offset of the '\n' ending the line containing `offset`, or length when it is the last line.
line_end :: proc(b: ^Buffer, offset: int) -> int {
	n := length(b)
	i := clamp(offset, 0, n)
	for i < n && byte_at(b, i) != '\n' {
		i += 1
	}
	return i
}

// Zero-based line and byte column of `offset`.
line_col :: proc(b: ^Buffer, offset: int) -> (line, col: int) {
	start := line_start(b, offset)
	for i in 0 ..< start {
		if byte_at(b, i) == '\n' {
			line += 1
		}
	}
	return line, clamp(offset, 0, length(b)) - start
}

line_count :: proc(b: ^Buffer) -> int {
	line, _ := line_col(b, length(b))
	return line + 1
}

// Offset of the start of zero-based `line`, or -1 when out of range.
offset_of_line :: proc(b: ^Buffer, line: int) -> int {
	if line < 0 {
		return -1
	}
	if line == 0 {
		return 0
	}
	seen := 0
	for i in 0 ..< length(b) {
		if byte_at(b, i) == '\n' {
			seen += 1
			if seen == line {
				return i + 1
			}
		}
	}
	return -1
}

// Offset of the UTF-8 character after the one starting at `offset`.
next_char :: proc(b: ^Buffer, offset: int) -> int {
	n := length(b)
	i := min(offset + 1, n)
	for i < n && byte_at(b, i) & 0xC0 == 0x80 {
		i += 1
	}
	return i
}

// Offset of the UTF-8 character before `offset`.
prev_char :: proc(b: ^Buffer, offset: int) -> int {
	i := max(offset - 1, 0)
	for i > 0 && byte_at(b, i) & 0xC0 == 0x80 {
		i -= 1
	}
	return i
}

@(private)
record :: proc(b: ^Buffer, kind: Edit_Kind, offset: int, s: string) {
	text := strings.clone(s, b.allocator)
	append(&b.history, Edit{kind = kind, offset = offset, text = text, cursor = b.cursor, group = next_group(b)})
}

@(private)
next_group :: proc(b: ^Buffer) -> int {
	if !b.grouping {
		b.group += 1
	}
	return b.group
}

@(private)
raw_remove :: proc(b: ^Buffer, start, end: int) {
	move_gap(b, start)
	b.gap_end += end - start
}

@(private)
raw_insert :: proc(b: ^Buffer, offset: int, s: string) {
	reserve_gap(b, len(s))
	move_gap(b, offset)
	copy(b.data[b.gap_start:], s)
	b.gap_start += len(s)
}

@(private)
reserve_gap :: proc(b: ^Buffer, need: int) {
	if b.gap_end - b.gap_start >= need {
		return
	}
	old_cap := len(b.data)
	new_cap := max(old_cap * 2, old_cap + need + MIN_GROW)
	data := make([]u8, new_cap, b.allocator)
	copy(data, b.data[:b.gap_start])
	tail := old_cap - b.gap_end
	copy(data[new_cap - tail:], b.data[b.gap_end:])
	delete(b.data, b.allocator)
	b.data = data
	b.gap_end = new_cap - tail
}

@(private)
move_gap :: proc(b: ^Buffer, offset: int) {
	if offset < b.gap_start {
		n := b.gap_start - offset
		copy(b.data[b.gap_end - n:b.gap_end], b.data[offset:b.gap_start])
		b.gap_start -= n
		b.gap_end -= n
	} else if offset > b.gap_start {
		n := offset - b.gap_start
		copy(b.data[b.gap_start:b.gap_start + n], b.data[b.gap_end:b.gap_end + n])
		b.gap_start += n
		b.gap_end += n
	}
}
