// Package buffer is the Odin-owned gap-buffer text store behind every editor Buffer.
// Offsets are byte offsets into UTF-8 text.
package buffer

import "base:runtime"
import "core:slice"
import "core:strings"

MIN_GROW :: 64

Buffer :: struct {
	data:       []u8,
	gap_start:  int,
	gap_end:    int,
	cursor:     int,
	history:    [dynamic]Edit,
	// Undone edits, newest undo last; cleared by any new edit.
	redo_stack: [dynamic]Edit,
	// Edits sharing a group undo together. Outside begin_group/end_group every edit is its own group.
	group:      int,
	grouping:   bool,
	// Byte offset of each line start; always at least `[0]`.
	line_starts: [dynamic]int,
	// Bumped on every text mutation (insert/delete/undo/redo/load).
	edit_gen:   u64,
	// Named positions (Vim marks) that follow the text as it changes; see `set_mark`.
	marks:      [dynamic]Mark,
	allocator:  runtime.Allocator,
}

// One reversible change. `text` is owned by the edit; `cursor` is the cursor before the change.
Edit :: struct {
	kind:   Edit_Kind,
	offset: int,
	text:   string,
	cursor: int,
	// Cursor after the change; where redo leaves the cursor.
	after:  int,
	group:  int,
	// Marks as they stood before this edit's group began (first edit of a group only); undo
	// puts them back, the way Vim's undo restores marks.
	marks:  []Mark,
}

Edit_Kind :: enum {
	Insert,
	Delete,
}

// A named position kept by the Buffer itself, as a line and byte column (like Vim). Every text
// change (typed, undone, redone or program-owned) goes through `raw_insert`/`raw_remove`, which
// move a mark's line only when whole lines are added or removed before it; edits inside a line
// (`r`, `~`, `cw`) or a line split after it leave the mark where it was. Undo restores marks.
// (Rust stores a fixed line/column point that drifts off its line as soon as lines are added
// above it.)
Mark :: struct {
	name: rune,
	line: int,
	col:  int,
}

init :: proc(b: ^Buffer, allocator := context.allocator) {
	b^ = {
		allocator = allocator,
	}
	b.history.allocator = allocator
	b.redo_stack.allocator = allocator
	b.line_starts.allocator = allocator
	b.marks.allocator = allocator
	append(&b.line_starts, 0)
}

destroy :: proc(b: ^Buffer) {
	for edit in b.history {
		free_edit(b, edit)
	}
	delete(b.history)
	clear_redo(b)
	delete(b.redo_stack)
	delete(b.line_starts)
	delete(b.marks)
	delete(b.data, b.allocator)
	b^ = {}
}

// UTF-8 BOM (`U+FEFF`) plus `\r\n` / lone `\r` → `\n`. Buffers store LF only; File Buffers
// remember CRLF for save. BOM must go: wrap treats it as width 0 while raw paint used width 1,
// so `dotnet new` files ghosted a second glyph under the block caret on soft-wrapped File buffers.
normalize_newlines :: proc(s: string, allocator := context.allocator) -> string {
	text := s
	if len(text) >= 3 && text[0] == 0xef && text[1] == 0xbb && text[2] == 0xbf {
		text = text[3:]
	}
	if !strings.contains_rune(text, '\r') {
		return text
	}
	b := strings.builder_make_len_cap(0, len(text), allocator)
	i := 0
	for i < len(text) {
		if text[i] == '\r' {
			if i + 1 < len(text) && text[i + 1] == '\n' {
				i += 1
			}
			strings.write_byte(&b, '\n')
			i += 1
			continue
		}
		strings.write_byte(&b, text[i])
		i += 1
	}
	return strings.to_string(b)
}

// Replaces all text with `s` as the baseline: history is dropped and the cursor lands at the end.
load :: proc(b: ^Buffer, s: string) {
	for edit in b.history {
		free_edit(b, edit)
	}
	clear(&b.history)
	clear_redo(b)
	delete(b.data, b.allocator)
	b.data = nil
	b.gap_start = 0
	b.gap_end = 0
	b.cursor = 0
	clear(&b.line_starts)
	append(&b.line_starts, 0)
	// Marks keep their line and column across a reload, as Vim keeps them over `:e!`.
	kept := slice.clone(b.marks[:], context.temp_allocator)
	text := normalize_newlines(s, context.temp_allocator)
	raw_insert(b, 0, text)
	copy(b.marks[:], kept)
	b.cursor = len(text)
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
	if start == end {
		return "", true
	}
	gap := b.gap_end - b.gap_start
	if end <= b.gap_start {
		return strings.clone(string(b.data[start:end]), allocator), true
	}
	if start >= b.gap_start {
		a := start + gap
		c := end + gap
		return strings.clone(string(b.data[a:c]), allocator), true
	}
	builder := strings.builder_make_len_cap(0, end - start, allocator)
	strings.write_string(&builder, string(b.data[start:b.gap_start]))
	strings.write_string(&builder, string(b.data[b.gap_end:end + gap]))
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
	text := normalize_newlines(s, context.temp_allocator)
	record(b, .Insert, offset, text)
	raw_insert(b, offset, text)
	if b.cursor >= offset {
		b.cursor += len(text)
	}
	b.history[len(b.history) - 1].after = b.cursor
	return true
}

// Removes bytes [start, end). The cursor follows the text it was after.
delete_range :: proc(b: ^Buffer, start, end: int) -> bool {
	removed := text_slice(b, start, end, b.allocator) or_return
	clear_redo(b)
	group := next_group(b)
	append(&b.history, Edit{kind = .Delete, offset = start, text = removed, cursor = b.cursor, group = group, marks = mark_snapshot(b, group)})
	raw_remove(b, start, end)
	if b.cursor >= end {
		b.cursor -= end - start
	} else if b.cursor > start {
		b.cursor = start
	}
	b.history[len(b.history) - 1].after = b.cursor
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
		restore_marks(b, edit.marks)
		append(&b.redo_stack, edit)
	}
	return true
}

// Re-applies the most recently undone edit group and restores the cursor it ended at.
// False if nothing to redo.
redo :: proc(b: ^Buffer) -> bool {
	if len(b.redo_stack) == 0 {
		return false
	}
	group := b.redo_stack[len(b.redo_stack) - 1].group
	for len(b.redo_stack) > 0 && b.redo_stack[len(b.redo_stack) - 1].group == group {
		edit := pop(&b.redo_stack)
		switch edit.kind {
		case .Insert:
			raw_insert(b, edit.offset, edit.text)
		case .Delete:
			raw_remove(b, edit.offset, edit.offset + len(edit.text))
		}
		b.cursor = edit.after
		append(&b.history, edit)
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
	line, _ := line_col(b, offset)
	return offset_of_line(b, line)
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

// Zero-based line and byte column of `offset`. O(log lines) via line_starts.
line_col :: proc(b: ^Buffer, offset: int) -> (line, col: int) {
	n := length(b)
	off := clamp(offset, 0, n)
	line = line_index_of(b, off)
	start := offset_of_line(b, line)
	return line, off - start
}

line_count :: proc(b: ^Buffer) -> int {
	return len(b.line_starts)
}

// Offset of the start of zero-based `line`, or -1 when out of range.
offset_of_line :: proc(b: ^Buffer, line: int) -> int {
	if line < 0 || line >= len(b.line_starts) {
		return -1
	}
	return b.line_starts[line]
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

// Places mark `name` at `offset`, replacing an earlier mark of that name in this Buffer.
set_mark :: proc(b: ^Buffer, name: rune, offset: int) {
	line, col := line_col(b, offset)
	for &m in b.marks {
		if m.name == name {
			m.line, m.col = line, col
			return
		}
	}
	append(&b.marks, Mark{name, line, col})
}

// Where mark `name` sits now, clamped to the text (its line may have become shorter or gone).
// False when this Buffer does not hold it.
mark_offset :: proc(b: ^Buffer, name: rune) -> (offset: int, ok: bool) {
	for m in b.marks {
		if m.name == name {
			start := b.line_starts[clamp(m.line, 0, len(b.line_starts) - 1)]
			return min(start + m.col, line_end(b, start)), true
		}
	}
	return 0, false
}

// Drops mark `name` from this Buffer (no-op when absent).
remove_mark :: proc(b: ^Buffer, name: rune) {
	for m, i in b.marks {
		if m.name == name {
			unordered_remove(&b.marks, i)
			return
		}
	}
}

@(private)
clear_redo :: proc(b: ^Buffer) {
	for edit in b.redo_stack {
		free_edit(b, edit)
	}
	clear(&b.redo_stack)
}

@(private)
free_edit :: proc(b: ^Buffer, edit: Edit) {
	delete(edit.text, b.allocator)
	delete(edit.marks, b.allocator)
}

// A copy of the marks for the first edit of `group` (nil for later edits of the group, or when
// the Buffer holds no marks).
@(private)
mark_snapshot :: proc(b: ^Buffer, group: int) -> []Mark {
	if len(b.marks) == 0 || (len(b.history) > 0 && b.history[len(b.history) - 1].group == group) {
		return nil
	}
	return slice.clone(b.marks[:], b.allocator)
}

// Puts back the marks of a snapshot. A mark set since then keeps its place, and one that has
// left this Buffer (moved by `m` elsewhere) is not brought back.
@(private)
restore_marks :: proc(b: ^Buffer, saved: []Mark) {
	for s in saved {
		for &m in b.marks {
			if m.name == s.name {
				m = s
			}
		}
	}
}

@(private)
record :: proc(b: ^Buffer, kind: Edit_Kind, offset: int, s: string) {
	clear_redo(b)
	text := strings.clone(s, b.allocator)
	group := next_group(b)
	append(&b.history, Edit{kind = kind, offset = offset, text = text, cursor = b.cursor, group = group, marks = mark_snapshot(b, group)})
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
	if end > start {
		if len(b.marks) > 0 {
			shift_marks_remove(b, start, end)
		}
		line_starts_remove(b, start, end)
		b.edit_gen += 1
	}
	move_gap(b, start)
	b.gap_end += end - start
}

@(private)
raw_insert :: proc(b: ^Buffer, offset: int, s: string) {
	if len(s) > 0 && len(b.marks) > 0 {
		shift_marks_insert(b, offset, s)
	}
	reserve_gap(b, len(s))
	move_gap(b, offset)
	copy(b.data[b.gap_start:], s)
	b.gap_start += len(s)
	if len(s) > 0 {
		line_starts_insert(b, offset, s)
		b.edit_gen += 1
	}
}

// Before `s` goes in at `offset`: marks on later lines move down by its newlines. A mark on the
// line being inserted into stays there (a split keeps the line's head, as in Vim), except when
// whole lines go in before a non-empty line's text (`O`, linewise `P`, undoing `dd`): then the
// line's text, and its mark, move down.
@(private)
shift_marks_insert :: proc(b: ^Buffer, offset: int, s: string) {
	added := strings.count(s, "\n")
	if added == 0 {
		return
	}
	line, col := line_col(b, offset)
	empty := col == 0 && line_end(b, offset) == offset
	push_line := col == 0 && !empty && s[len(s) - 1] == '\n'
	for &m in b.marks {
		if m.line > line || (m.line == line && push_line) {
			m.line += added
		}
	}
}

// Before [start, end) is removed: marks after the range move up by its newlines. A mark on the
// range's last line, past the removed part, joins the first line after the kept head; one on a
// removed line lands at the start of the range.
@(private)
shift_marks_remove :: proc(b: ^Buffer, start, end: int) {
	first, first_col := line_col(b, start)
	last, last_col := line_col(b, end)
	if first == last {
		return
	}
	for &m in b.marks {
		switch {
		case m.line > last:
			m.line -= last - first
		case m.line == last && m.col >= last_col:
			m.line, m.col = first, first_col + m.col - last_col
		case m.line > first:
			m.line, m.col = first, first_col
		}
	}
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

// Largest i with line_starts[i] <= offset.
@(private)
line_index_of :: proc(b: ^Buffer, offset: int) -> int {
	lo, hi := 0, len(b.line_starts)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if b.line_starts[mid] <= offset {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	return max(lo - 1, 0)
}

@(private)
line_starts_insert :: proc(b: ^Buffer, offset: int, s: string) {
	for i in 0 ..< len(b.line_starts) {
		if b.line_starts[i] > offset {
			b.line_starts[i] += len(s)
		}
	}
	for p in 0 ..< len(s) {
		if s[p] != '\n' {
			continue
		}
		new_start := offset + p + 1
		idx := len(b.line_starts)
		for i in 0 ..< len(b.line_starts) {
			if b.line_starts[i] > new_start {
				idx = i
				break
			}
		}
		inject_at(&b.line_starts, idx, new_start)
	}
}

@(private)
line_starts_remove :: proc(b: ^Buffer, start, end: int) {
	delta := end - start
	i := 1
	for i < len(b.line_starts) {
		ls := b.line_starts[i]
		if ls > start && ls <= end {
			ordered_remove(&b.line_starts, i)
			continue
		}
		if ls > end {
			b.line_starts[i] -= delta
		}
		i += 1
	}
}

// Replaces [start, end) with `s` outside undo history (program-owned text such as an ACP
// transcript). History is dropped, since its offsets would no longer line up. A cursor after the
// range moves with the text; one inside it lands at the end of the new text.
replace_untracked :: proc(b: ^Buffer, start, end: int, s: string) -> bool {
	n := length(b)
	if start < 0 || end < start || end > n {
		return false
	}
	text := normalize_newlines(s, context.temp_allocator)
	cursor := b.cursor
	raw_remove(b, start, end)
	raw_insert(b, start, text)
	for edit in b.history {
		free_edit(b, edit)
	}
	clear(&b.history)
	clear_redo(b)
	switch {
	case cursor >= end:
		b.cursor = cursor + len(text) - (end - start)
	case cursor > start:
		b.cursor = start + len(text)
	case:
		b.cursor = cursor
	}
	return true
}
