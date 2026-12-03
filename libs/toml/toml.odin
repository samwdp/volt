// Package toml parses TOML 1.0 documents into a value tree: tables, arrays of tables, dotted
// and quoted keys, basic/literal/multi-line strings with escapes, integers (decimal, hex, octal,
// binary, `_` separators), floats (incl. inf/nan), booleans, arrays and inline tables. Dates and
// times are kept as their source text (Volt's config has none). Errors carry line and column.
//
// Every allocation of a parse goes to the allocator passed to `parse`; free the whole tree with
// `destroy` (or use an arena and drop it).
package toml

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

Table :: struct {
	// Keys in document order, and their values.
	keys:   [dynamic]string,
	values: map[string]Value,
	// Line each key was written on (parallel to `keys`).
	key_lines: [dynamic]int,
	// Defined by a `[header]` or as a value (an implicit parent table can still be defined once).
	defined: bool,
	inline:  bool,
	// Line of the key or header that created it (for messages).
	line:    int,
}

Array :: struct {
	items:     [dynamic]Value,
	// Built by `[[header]]` (appendable) rather than written as a value.
	of_tables: bool,
}

// A date/time literal, kept as written.
Datetime :: distinct string

Value :: union {
	^Table,
	^Array,
	string,
	i64,
	f64,
	bool,
	Datetime,
}

Error :: struct {
	line, column: int,
	message:      string, // allocated with the parse allocator
}

// Parses `text`. On failure the partial tree is freed and `err` says where and why.
parse :: proc(text: string, allocator := context.allocator) -> (root: ^Table, err: Maybe(Error)) {
	context.allocator = allocator
	p := Parser{text = text, line = 1, line_start = 0}
	root = new_table(1)
	root.defined = true
	p.current = root
	if !parse_document(&p, root) {
		destroy(root)
		return nil, p.err
	}
	return root, nil
}

// Frees a parsed tree (with the allocator it was parsed with).
destroy :: proc(t: ^Table, allocator := context.allocator) {
	context.allocator = allocator
	destroy_table(t)
}

// --- Lookup ---------------------------------------------------------------------------------

// The value at a dotted path of bare keys (`"options.font"`); use `get_key` for keys with dots.
get :: proc(t: ^Table, path: string) -> (Value, bool) {
	cur := t
	rest := path
	for {
		dot := strings.index_byte(rest, '.')
		key := rest if dot < 0 else rest[:dot]
		v, ok := cur.values[key]
		if !ok {
			return nil, false
		}
		if dot < 0 {
			return v, true
		}
		sub, is_table := v.(^Table)
		if !is_table {
			return nil, false
		}
		cur = sub
		rest = rest[dot + 1:]
	}
}

// One key of `t`, taken literally (it may contain dots).
get_key :: proc(t: ^Table, key: string) -> (Value, bool) {
	v, ok := t.values[key]
	return v, ok
}

get_table :: proc(t: ^Table, path: string) -> (^Table, bool) {
	v, ok := get(t, path)
	if !ok {
		return nil, false
	}
	sub, is_table := v.(^Table)
	return sub, is_table
}

// Line `key` of `t` was written on (0 when unknown).
line_of :: proc(t: ^Table, key: string) -> int {
	for k, i in t.keys {
		if k == key {
			return t.key_lines[i]
		}
	}
	return 0
}

// Name of a value's type, for messages.
type_name :: proc(v: Value) -> string {
	switch x in v {
	case ^Table:
		return "table"
	case ^Array:
		return "array"
	case string:
		return "string"
	case i64:
		return "integer"
	case f64:
		return "float"
	case bool:
		return "boolean"
	case Datetime:
		return "datetime"
	}
	return "nothing"
}

// --- Parser ---------------------------------------------------------------------------------

@(private)
Parser :: struct {
	text:       string,
	pos:        int,
	line:       int,
	line_start: int,
	current:    ^Table,
	err:        Maybe(Error),
}

@(private)
new_table :: proc(line: int) -> ^Table {
	t := new(Table)
	t.keys = make([dynamic]string)
	t.key_lines = make([dynamic]int)
	t.values = make(map[string]Value)
	t.line = line
	return t
}

@(private)
destroy_value :: proc(v: Value) {
	switch x in v {
	case ^Table:
		destroy_table(x)
	case ^Array:
		for item in x.items {
			destroy_value(item)
		}
		delete(x.items)
		free(x)
	case string:
		delete(x)
	case Datetime:
		delete(string(x))
	case i64, f64, bool:
	}
}

@(private)
destroy_table :: proc(t: ^Table) {
	if t == nil {
		return
	}
	for key in t.keys {
		destroy_value(t.values[key])
		delete(key)
	}
	delete(t.keys)
	delete(t.key_lines)
	delete(t.values)
	free(t)
}

@(private)
fail :: proc(p: ^Parser, format: string, args: ..any) -> bool {
	if p.err == nil {
		p.err = Error{p.line, p.pos - p.line_start + 1, fmt.aprintf(format, ..args)}
	}
	return false
}

@(private)
peek :: proc(p: ^Parser, offset := 0) -> u8 {
	i := p.pos + offset
	return p.text[i] if i < len(p.text) else 0
}

@(private)
at_end :: proc(p: ^Parser) -> bool {
	return p.pos >= len(p.text)
}

@(private)
advance :: proc(p: ^Parser, n := 1) {
	for _ in 0 ..< n {
		if p.pos < len(p.text) && p.text[p.pos] == '\n' {
			p.line += 1
			p.line_start = p.pos + 1
		}
		p.pos += 1
	}
}

@(private)
skip_spaces :: proc(p: ^Parser) {
	for !at_end(p) && (peek(p) == ' ' || peek(p) == '\t') {
		advance(p)
	}
}

@(private)
skip_comment :: proc(p: ^Parser) {
	if peek(p) == '#' {
		for !at_end(p) && peek(p) != '\n' {
			advance(p)
		}
	}
}

// Spaces, newlines and comments (inside arrays).
@(private)
skip_blank :: proc(p: ^Parser) {
	for !at_end(p) {
		c := peek(p)
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			advance(p)
		} else if c == '#' {
			skip_comment(p)
		} else {
			break
		}
	}
}

// After a key/value or header: only a comment may follow on the line.
@(private)
expect_line_end :: proc(p: ^Parser) -> bool {
	skip_spaces(p)
	skip_comment(p)
	if peek(p) == '\r' {
		advance(p)
	}
	if at_end(p) {
		return true
	}
	if peek(p) != '\n' {
		return fail(p, "expected the end of the line, found %q", rune(peek(p)))
	}
	advance(p)
	return true
}

@(private)
parse_document :: proc(p: ^Parser, root: ^Table) -> bool {
	for {
		skip_blank(p)
		if at_end(p) {
			return true
		}
		if peek(p) == '[' {
			parse_header(p, root) or_return
		} else {
			parse_key_value(p, p.current) or_return
		}
		expect_line_end(p) or_return
	}
}

@(private)
is_bare :: proc(c: u8) -> bool {
	return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_' || c == '-'
}

// A dotted key: bare, "basic" or 'literal' parts. Parts are allocated.
@(private)
parse_key :: proc(p: ^Parser) -> (parts: [dynamic]string, ok: bool) {
	parts = make([dynamic]string, context.temp_allocator)
	for {
		skip_spaces(p)
		c := peek(p)
		switch {
		case c == '"':
			s := parse_basic_string(p) or_return
			append(&parts, s)
		case c == '\'':
			s := parse_literal_string(p) or_return
			append(&parts, s)
		case is_bare(c):
			start := p.pos
			for is_bare(peek(p)) {
				advance(p)
			}
			append(&parts, strings.clone(p.text[start:p.pos]))
		case:
			free_parts(parts[:])
			return nil, fail(p, "expected a key")
		}
		skip_spaces(p)
		if peek(p) != '.' {
			return parts, true
		}
		advance(p)
	}
}

@(private)
free_parts :: proc(parts: []string) {
	for part in parts {
		delete(part)
	}
}

// Walks/creates the tables for `parts[:len-1]` under `t`. `headers` allows reopening implicit
// tables and descending into the last table of an array of tables.
@(private)
descend :: proc(p: ^Parser, t: ^Table, parts: []string, line: int) -> (^Table, bool) {
	cur := t
	for part in parts {
		existing, found := cur.values[part]
		if !found {
			sub := new_table(line)
			append(&cur.keys, strings.clone(part))
			append(&cur.key_lines, line)
			cur.values[cur.keys[len(cur.keys) - 1]] = sub
			cur = sub
			continue
		}
		switch x in existing {
		case ^Table:
			if x.inline {
				return nil, fail(p, "cannot extend inline table %q", part)
			}
			cur = x
		case ^Array:
			if !x.of_tables || len(x.items) == 0 {
				return nil, fail(p, "key %q is an array, not a table", part)
			}
			cur = x.items[len(x.items) - 1].(^Table)
		case string, i64, f64, bool, Datetime:
			return nil, fail(p, "key %q is a %s, not a table", part, type_name(existing))
		}
	}
	return cur, true
}

@(private)
parse_header :: proc(p: ^Parser, root: ^Table) -> bool {
	line := p.line
	advance(p)
	array := peek(p) == '['
	if array {
		advance(p)
	}
	parts := parse_key(p) or_return
	defer free_parts(parts[:])
	if peek(p) != ']' || array && peek(p, 1) != ']' {
		return fail(p, "expected ']' to close the table header")
	}
	advance(p, 2 if array else 1)
	parent := descend(p, root, parts[:len(parts) - 1], line) or_return
	last := parts[len(parts) - 1]
	existing, found := parent.values[last]
	if array {
		arr: ^Array
		if !found {
			arr = new(Array)
			arr.items = make([dynamic]Value)
			arr.of_tables = true
			append(&parent.keys, strings.clone(last))
			append(&parent.key_lines, line)
			parent.values[parent.keys[len(parent.keys) - 1]] = arr
		} else if a, is_array := existing.(^Array); is_array && a.of_tables {
			arr = a
		} else {
			return fail(p, "%q is already defined as a %s", last, type_name(existing))
		}
		t := new_table(line)
		t.defined = true
		append(&arr.items, t)
		p.current = t
		return true
	}
	if !found {
		t := new_table(line)
		t.defined = true
		append(&parent.keys, strings.clone(last))
		append(&parent.key_lines, line)
		parent.values[parent.keys[len(parent.keys) - 1]] = t
		p.current = t
		return true
	}
	t, is_table := existing.(^Table)
	if !is_table || t.inline {
		return fail(p, "%q is already defined as a %s", last, type_name(existing))
	}
	if t.defined {
		return fail(p, "table [%s] is defined twice (first on line %d)", strings.join(parts[:], ".", context.temp_allocator), t.line)
	}
	t.defined = true
	p.current = t
	return true
}

@(private)
parse_key_value :: proc(p: ^Parser, t: ^Table) -> bool {
	line := p.line
	parts := parse_key(p) or_return
	defer free_parts(parts[:])
	if peek(p) != '=' {
		return fail(p, "expected '=' after the key")
	}
	advance(p)
	skip_spaces(p)
	value := parse_value(p) or_return
	parent, ok := descend(p, t, parts[:len(parts) - 1], line)
	if !ok {
		destroy_value(value)
		return false
	}
	last := parts[len(parts) - 1]
	if _, found := parent.values[last]; found {
		destroy_value(value)
		return fail(p, "key %q is defined twice", last)
	}
	if sub, is_table := value.(^Table); is_table {
		sub.line = line
	}
	append(&parent.keys, strings.clone(last))
	append(&parent.key_lines, line)
	parent.values[parent.keys[len(parent.keys) - 1]] = value
	return true
}

@(private)
parse_value :: proc(p: ^Parser) -> (Value, bool) {
	c := peek(p)
	switch {
	case c == '"':
		if peek(p, 1) == '"' && peek(p, 2) == '"' {
			s, ok := parse_multiline_basic(p)
			return s, ok
		}
		s, ok := parse_basic_string(p)
		return s, ok
	case c == '\'':
		if peek(p, 1) == '\'' && peek(p, 2) == '\'' {
			s, ok := parse_multiline_literal(p)
			return s, ok
		}
		s, ok := parse_literal_string(p)
		return s, ok
	case c == '[':
		return parse_array(p)
	case c == '{':
		return parse_inline_table(p)
	case strings.has_prefix(p.text[p.pos:], "true") && !is_bare(peek(p, 4)):
		advance(p, 4)
		return true, true
	case strings.has_prefix(p.text[p.pos:], "false") && !is_bare(peek(p, 5)):
		advance(p, 5)
		return false, true
	case c == '+' || c == '-' || c >= '0' && c <= '9' || c == 'i' || c == 'n':
		return parse_number_or_date(p)
	}
	if at_end(p) || c == '\n' || c == '\r' {
		return nil, fail(p, "expected a value")
	}
	return nil, fail(p, "unexpected %q where a value should start (strings need quotes)", rune(c))
}

@(private)
parse_number_or_date :: proc(p: ^Parser) -> (Value, bool) {
	start := p.pos
	for !at_end(p) {
		c := peek(p)
		if is_bare(c) || c == '.' || c == '+' || c == ':' || c == ' ' && is_date_space(p) {
			advance(p)
		} else {
			break
		}
	}
	raw := p.text[start:p.pos]
	// Dates: 1979-05-27, 07:32:00, 1979-05-27T07:32:00Z.
	if len(raw) >= 8 && (raw[4] == '-' || raw[2] == ':') {
		return Datetime(strings.clone(raw)), true
	}
	digits, _ := strings.remove_all(raw, "_", context.temp_allocator)
	switch digits {
	case "inf", "+inf":
		return math.inf_f64(1), true
	case "-inf":
		return math.inf_f64(-1), true
	case "nan", "+nan", "-nan":
		return math.nan_f64(), true
	}
	if strings.has_prefix(digits, "0x") || strings.has_prefix(digits, "0o") || strings.has_prefix(digits, "0b") {
		base := 16 if digits[1] == 'x' else 8 if digits[1] == 'o' else 2
		if n, ok := strconv.parse_i64_of_base(digits[2:], base); ok {
			return n, true
		}
		return nil, fail(p, "invalid number %q", raw)
	}
	if strings.contains_any(digits, ".eE") {
		if f, ok := strconv.parse_f64(digits); ok {
			return f, true
		}
		return nil, fail(p, "invalid float %q", raw)
	}
	if n, ok := strconv.parse_i64_of_base(digits, 10); ok {
		return n, true
	}
	return nil, fail(p, "invalid value %q (strings need quotes)", raw)
}

// A space inside a date-time (`1979-05-27 07:32:00`).
@(private)
is_date_space :: proc(p: ^Parser) -> bool {
	return p.pos >= 10 && p.text[p.pos - 3] == '-' && peek(p, 1) >= '0' && peek(p, 1) <= '9' && peek(p, 3) == ':'
}

@(private)
parse_basic_string :: proc(p: ^Parser) -> (string, bool) {
	advance(p) // "
	b := strings.builder_make()
	for {
		if at_end(p) || peek(p) == '\n' {
			strings.builder_destroy(&b)
			return "", fail(p, "unterminated string")
		}
		c := peek(p)
		if c == '"' {
			advance(p)
			return strings.to_string(b), true
		}
		if c == '\\' {
			if !parse_escape(p, &b) {
				strings.builder_destroy(&b)
				return "", false
			}
			continue
		}
		strings.write_byte(&b, c)
		advance(p)
	}
}

@(private)
parse_escape :: proc(p: ^Parser, b: ^strings.Builder) -> bool {
	advance(p) // backslash
	c := peek(p)
	advance(p)
	switch c {
	case 'n':
		strings.write_byte(b, '\n')
	case 't':
		strings.write_byte(b, '\t')
	case 'r':
		strings.write_byte(b, '\r')
	case 'b':
		strings.write_byte(b, '\b')
	case 'f':
		strings.write_byte(b, '\f')
	case 'e':
		strings.write_byte(b, 0x1b)
	case '"':
		strings.write_byte(b, '"')
	case '\\':
		strings.write_byte(b, '\\')
	case 'u', 'U':
		n := 4 if c == 'u' else 8
		if p.pos + n > len(p.text) {
			return fail(p, "short unicode escape")
		}
		code, ok := strconv.parse_u64_of_base(p.text[p.pos:p.pos + n], 16)
		if !ok || code > 0x10ffff {
			return fail(p, "invalid unicode escape")
		}
		advance(p, n)
		bytes, size := utf8.encode_rune(rune(code))
		strings.write_bytes(b, bytes[:size])
	case:
		return fail(p, "invalid escape '\\%c' (use '\\\\' for a backslash, or a 'literal string')", rune(c))
	}
	return true
}

@(private)
parse_literal_string :: proc(p: ^Parser) -> (string, bool) {
	advance(p)
	start := p.pos
	for !at_end(p) && peek(p) != '\'' && peek(p) != '\n' {
		advance(p)
	}
	if peek(p) != '\'' {
		return "", fail(p, "unterminated literal string")
	}
	s := strings.clone(p.text[start:p.pos])
	advance(p)
	return s, true
}

@(private)
parse_multiline_basic :: proc(p: ^Parser) -> (string, bool) {
	advance(p, 3)
	skip_first_newline(p)
	b := strings.builder_make()
	for {
		if at_end(p) {
			strings.builder_destroy(&b)
			return "", fail(p, "unterminated multi-line string")
		}
		if strings.has_prefix(p.text[p.pos:], `"""`) {
			// Up to two quotes may end the content right before the closing delimiter.
			extra := 0
			for extra < 2 && peek(p, 3 + extra) == '"' {
				extra += 1
			}
			for _ in 0 ..< extra {
				strings.write_byte(&b, '"')
			}
			advance(p, 3 + extra)
			return strings.to_string(b), true
		}
		if peek(p) == '\\' {
			// Line-ending backslash: trim the newline and the leading whitespace after it.
			i := p.pos + 1
			for i < len(p.text) && (p.text[i] == ' ' || p.text[i] == '\t') {
				i += 1
			}
			if i < len(p.text) && (p.text[i] == '\n' || p.text[i] == '\r') {
				advance(p, i - p.pos)
				skip_blank_lines(p)
				continue
			}
			if !parse_escape(p, &b) {
				strings.builder_destroy(&b)
				return "", false
			}
			continue
		}
		if peek(p) == '\r' && peek(p, 1) == '\n' {
			advance(p)
			continue
		}
		strings.write_byte(&b, peek(p))
		advance(p)
	}
}

@(private)
parse_multiline_literal :: proc(p: ^Parser) -> (string, bool) {
	advance(p, 3)
	skip_first_newline(p)
	start := p.pos
	end := strings.index(p.text[p.pos:], "'''")
	if end < 0 {
		return "", fail(p, "unterminated multi-line literal string")
	}
	end += p.pos
	// Up to two quotes may end the content right before the closing delimiter.
	for extra := 0; extra < 2 && end + 3 < len(p.text) && p.text[end + 3] == '\''; extra += 1 {
		end += 1
	}
	s, allocated := strings.replace_all(p.text[start:end], "\r\n", "\n")
	if !allocated {
		s = strings.clone(s)
	}
	advance(p, end + 3 - p.pos)
	return s, true
}

@(private)
skip_first_newline :: proc(p: ^Parser) {
	if peek(p) == '\r' && peek(p, 1) == '\n' {
		advance(p, 2)
	} else if peek(p) == '\n' {
		advance(p)
	}
}

@(private)
skip_blank_lines :: proc(p: ^Parser) {
	for !at_end(p) {
		c := peek(p)
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			advance(p)
		} else {
			break
		}
	}
}

@(private)
parse_array :: proc(p: ^Parser) -> (Value, bool) {
	advance(p) // [
	arr := new(Array)
	arr.items = make([dynamic]Value)
	for {
		skip_blank(p)
		if peek(p) == ']' {
			advance(p)
			return arr, true
		}
		item, ok := parse_value(p)
		if !ok {
			destroy_value(arr)
			return nil, false
		}
		append(&arr.items, item)
		skip_blank(p)
		if peek(p) == ',' {
			advance(p)
			continue
		}
		if peek(p) == ']' {
			advance(p)
			return arr, true
		}
		destroy_value(arr)
		return nil, fail(p, "expected ',' or ']' in the array")
	}
}

@(private)
parse_inline_table :: proc(p: ^Parser) -> (Value, bool) {
	advance(p) // {
	t := new_table(p.line)
	t.defined = true
	skip_spaces(p)
	if peek(p) == '}' {
		advance(p)
		t.inline = true
		return t, true
	}
	for {
		skip_spaces(p)
		if !parse_key_value(p, t) {
			destroy_table(t)
			return nil, false
		}
		skip_spaces(p)
		if peek(p) == ',' {
			advance(p)
			continue
		}
		if peek(p) == '}' {
			advance(p)
			t.inline = true
			return t, true
		}
		destroy_table(t)
		return nil, fail(p, "expected ',' or '}' in the inline table")
	}
}
