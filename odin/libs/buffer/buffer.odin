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
	allocator: runtime.Allocator,
}

// One reversible change. `text` is owned by the edit; `cursor` is the cursor before the change.
Edit :: struct {
	kind:   Edit_Kind,
	offset: int,
	text:   string,
	cursor: int,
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
	append(&b.history, Edit{kind = .Delete, offset = start, text = removed, cursor = b.cursor})
	raw_remove(b, start, end)
	if b.cursor >= end {
		b.cursor -= end - start
	} else if b.cursor > start {
		b.cursor = start
	}
	return true
}

// Reverts the most recent edit and restores the cursor it started from. False if nothing to undo.
undo :: proc(b: ^Buffer) -> bool {
	edit := pop_safe(&b.history) or_return
	defer delete(edit.text, b.allocator)
	switch edit.kind {
	case .Insert:
		raw_remove(b, edit.offset, edit.offset + len(edit.text))
	case .Delete:
		raw_insert(b, edit.offset, edit.text)
	}
	b.cursor = edit.cursor
	return true
}

// Types `s` at the cursor and advances the cursor past it.
type_text :: proc(b: ^Buffer, s: string) -> bool {
	return insert(b, b.cursor, s)
}

@(private)
record :: proc(b: ^Buffer, kind: Edit_Kind, offset: int, s: string) {
	text := strings.clone(s, b.allocator)
	append(&b.history, Edit{kind = kind, offset = offset, text = text, cursor = b.cursor})
}

@(private)
raw_remove :: proc(b: ^Buffer, start, end: int) {
	move_gap(b, start)
	b.gap_end += end - start
}

@(private)
byte_at :: proc(b: ^Buffer, index: int) -> u8 {
	if index < b.gap_start {
		return b.data[index]
	}
	return b.data[index + (b.gap_end - b.gap_start)]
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
