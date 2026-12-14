package editor

import "core:strings"
import "libs:buffer"
import "libs:model"

// The `rainbow_parens` and `show_paren` Builtin Plugins. Both default to enabled and toggle for
// the whole editor; the observables below are what a renderer reads to color delimiters.

Paren_Match_State :: enum {
	// Disabled, or the cursor is not at a delimiter.
	None,
	Match,
	// The delimiter has no partner (or the wrong one).
	Mismatch,
}

// Where show_paren found the partner of the delimiter at or just before the cursor.
Paren_Match :: struct {
	state:   Paren_Match_State,
	// Offset of the delimiter under or before the cursor, and of its partner (when matched).
	at:      int,
	partner: int,
}

rainbow_parens_enabled :: proc(e: ^Editor) -> bool {
	return !e.rainbow_parens_off
}

show_paren_enabled :: proc(e: ^Editor) -> bool {
	return !e.show_paren_off
}

rainbow_parens_toggle :: proc(e: ^Editor) {
	e.rainbow_parens_off = !e.rainbow_parens_off
}

show_paren_toggle :: proc(e: ^Editor) {
	e.show_paren_off = !e.show_paren_off
}

// Nesting depth of the delimiter at `offset` in the focused Buffer (the outermost is 0), when
// rainbow_parens is enabled and a matched or opening delimiter sits there.
rainbow_depth :: proc(e: ^Editor, offset: int) -> (depth: int, ok: bool) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || e.rainbow_parens_off {
		return 0, false
	}
	return paren_depth_at(focused, offset)
}

// Depth of the bracket at `offset` in `b` from its cached scan (no rainbow toggle check).
paren_depth_at :: proc(b: ^model.Buffer, offset: int) -> (depth: int, ok: bool) {
	ensure_paren_depths(b)
	items := b.paren_depths[:]
	lo, hi := 0, len(items)
	for lo < hi {
		mid := (lo + hi) / 2
		if items[mid][0] < offset {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	if lo < len(items) && items[lo][0] == offset {
		return items[lo][1], true
	}
	return 0, false
}

// One pass over the text per edit: brackets inside string or comment highlight spans are skipped,
// so `"("` in a string does not shift every colour after it.
@(private)
ensure_paren_depths :: proc(b: ^model.Buffer) {
	if b.paren_valid && b.paren_gen == b.text.edit_gen {
		return
	}
	b.paren_valid = true
	b.paren_gen = b.text.edit_gen
	if b.paren_depths.allocator.procedure == nil {
		b.paren_depths.allocator = b.text.allocator
	}
	clear(&b.paren_depths)
	text := buffer.contents(&b.text, context.temp_allocator)
	spans := b.highlights[:] if b.highlight_active else nil
	span_i := 0
	stack := make([dynamic]u8, context.temp_allocator)
	for i in 0 ..< len(text) {
		c := text[i]
		if !is_delimiter(c) {
			continue
		}
		for span_i < len(spans) && spans[span_i].end <= i {
			span_i += 1
		}
		if in_string_or_comment(spans, span_i, i) {
			continue
		}
		switch {
		case is_opener(c):
			append(&b.paren_depths, [2]int{i, len(stack)})
			append(&stack, c)
		case len(stack) > 0 && pair_of(stack[len(stack) - 1]) == c:
			pop(&stack)
			append(&b.paren_depths, [2]int{i, len(stack)})
		}
	}
}

// Whether a string/comment/rune span starting at or after index `from` (spans sorted by start)
// covers `at`. Rune literals (`syntax.character`) must skip too — otherwise `kc(']')` in Odin
// treats the bracket inside quotes as a real delimiter and breaks rainbow depths for the rest
// of the file.
@(private)
in_string_or_comment :: proc(spans: []model.Highlight_Span, from, at: int) -> bool {
	for j := from; j < len(spans) && spans[j].start <= at; j += 1 {
		span := spans[j]
		if at >= span.start && at < span.end &&
		   (strings.has_prefix(span.token, "syntax.string") ||
			   strings.has_prefix(span.token, "syntax.comment") ||
			   strings.has_prefix(span.token, "syntax.character")) {
			return true
		}
	}
	return false
}

// The delimiter at the cursor (else the one just before it) and its partner. State is `.None`
// while show_paren is disabled.
show_paren_match :: proc(e: ^Editor) -> Paren_Match {
	focused := model.focused_buffer(&e.model)
	if focused == nil || e.show_paren_off {
		return {}
	}
	b := &focused.text
	at := b.cursor
	if at >= buffer.length(b) || !is_delimiter(buffer.byte_at(b, at)) {
		at -= 1
		if at < 0 || !is_delimiter(buffer.byte_at(b, at)) {
			return {}
		}
	}
	c := buffer.byte_at(b, at)
	partner, found := find_partner(b, at, c)
	if !found {
		return {state = .Mismatch, at = at}
	}
	return {state = .Match, at = at, partner = partner}
}

@(private)
is_opener :: proc(c: u8) -> bool {
	return c == '(' || c == '[' || c == '{'
}

@(private)
is_delimiter :: proc(c: u8) -> bool {
	return is_opener(c) || c == ')' || c == ']' || c == '}'
}

// The matching delimiter byte for `c`.
@(private)
pair_of :: proc(c: u8) -> u8 {
	switch c {
	case '(':
		return ')'
	case '[':
		return ']'
	case '{':
		return '}'
	case ')':
		return '('
	case ']':
		return '['
	case '}':
		return '{'
	}
	return 0
}

// Scans from the delimiter at `at` for its partner, counting nested delimiters of the same kind.
@(private)
find_partner :: proc(b: ^buffer.Buffer, at: int, c: u8) -> (int, bool) {
	partner := pair_of(c)
	step := 1 if is_opener(c) else -1
	depth := 0
	for i := at; i >= 0 && i < buffer.length(b); i += step {
		switch buffer.byte_at(b, i) {
		case c:
			depth += 1
		case partner:
			depth -= 1
			if depth == 0 {
				return i, true
			}
		}
	}
	return 0, false
}
