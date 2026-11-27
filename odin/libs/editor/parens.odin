package editor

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
	b := &focused.text
	if offset < 0 || offset >= buffer.length(b) || !is_delimiter(buffer.byte_at(b, offset)) {
		return 0, false
	}
	stack := make([dynamic]u8, context.temp_allocator)
	for i in 0 ..< buffer.length(b) {
		c := buffer.byte_at(b, i)
		switch {
		case is_opener(c):
			if i == offset {
				return len(stack), true
			}
			append(&stack, c)
		case is_delimiter(c):
			if len(stack) > 0 && pair_of(stack[len(stack) - 1]) == c {
				pop(&stack)
			}
			if i == offset {
				return len(stack), true
			}
		}
	}
	return 0, false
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
