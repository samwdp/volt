package editor

import "libs:buffer"

// Vim text objects for prose and markup: `ip`/`ap` (paragraph), `is`/`as` (sentence) and
// `it`/`at` (tag). select_object (vim_ops.odin) routes `p`, `s` and `t` here; each finder only
// computes a range and select_object hands it to the same seam the word and bracket objects use,
// so `d`/`c`/`y`/`gu`/… and Visual mode all work without per-object code.
//
// How this differs from Rust (editor-buffer/src/objects.rs):
// - Paragraphs are linewise. Rust returns a character range that stops before the last line's
//   newline, so `yip` then `p` pasted mid-line and `dap` left an empty line behind. Here the
//   range is reported as a .Linewise motion, which runs through operate_lines like `dd`: the
//   register is marked linewise, `p` puts whole lines, and `vip` switches Visual to line mode.
// - On a blank line Rust jumped to the next paragraph. Here the blank run is itself the object,
//   like Vim: `dip` on blank lines removes just the blank lines, `dap` the blanks plus the
//   paragraph after them. A count walks runs the same way, so `d2ap` removes two paragraphs
//   and their trailing blank lines.
// - Sentences are found by scanning only the paragraph around the cursor; Rust collected every
//   sentence in the whole buffer on each keypress.
// - Tags work in any buffer. Rust only matched tags when the language id was html/xml/jsx/tsx,
//   so `dit` did nothing in a scratch buffer, Markdown or a Vue/PHP template. A tag still needs
//   its name directly after `<` (`a < b` is not a tag), which keeps code false positives rare.
//   A count selects the N-th enclosing element (`d2it`), which Rust ignored. Names are compared
//   in place on the buffer bytes instead of copying the whole buffer into a char array, and the
//   element is found in one backward and one forward pass from the cursor (see tag_object).
// - `it` is exactly the bytes between the tags, with an operator and in Visual mode alike, so
//   `dit` on a multi-line element leaves "<div></div>" as Rust does.

// Bytes scanned for one tag before giving up, so a stray `<` cannot walk the whole buffer.
@(private = "file")
TAG_MAX_LEN :: 4096

// A line holding only spaces/tabs (or nothing) separates paragraphs, as in Vim's `ip`.
@(private = "file")
line_blank :: proc(b: ^buffer.Buffer, line: int) -> bool {
	start := buffer.offset_of_line(b, line)
	end := buffer.line_end(b, start)
	for i in start ..< end {
		switch buffer.byte_at(b, i) {
		case ' ', '\t', '\r':
		case:
			return false
		}
	}
	return true
}

// Last line of the run of lines (all blank or all non-blank) that `line` belongs to.
@(private = "file")
run_end :: proc(b: ^buffer.Buffer, line: int) -> int {
	lines := buffer.line_count(b)
	blank := line_blank(b, line)
	last := line
	for last + 1 < lines && line_blank(b, last + 1) == blank {
		last += 1
	}
	return last
}

// `ip` / `ap`: first and last line of `count` paragraphs from the cursor. A paragraph unit is a
// run of non-blank lines or a run of blank lines; `ap` adds the run after each unit (the trailing
// blank lines of a paragraph, or the paragraph after a blank run). When a paragraph has no blank
// lines after it (end of buffer), `ap` takes the blank lines before it instead.
@(private)
paragraph_object :: proc(b: ^buffer.Buffer, cursor: int, around: bool, count: int) -> (first, last: int, ok: bool) {
	lines := buffer.line_count(b)
	if lines == 0 {
		return 0, 0, false
	}
	first, _ = buffer.line_col(b, cursor)
	start_blank := line_blank(b, first)
	for first > 0 && line_blank(b, first - 1) == start_blank {
		first -= 1
	}
	last = first - 1
	took_trailing := false
	for i in 0 ..< max(count, 1) {
		if last + 1 >= lines {
			if i == 0 {
				return 0, 0, false
			}
			break
		}
		last = run_end(b, last + 1)
		if around && last + 1 < lines {
			took_trailing = took_trailing || !line_blank(b, last) // trailing blanks after text
			last = run_end(b, last + 1)
		}
	}
	if around && !start_blank && !took_trailing {
		for first > 0 && line_blank(b, first - 1) {
			first -= 1
		}
	}
	return first, last, true
}

// True when `i` begins a blank-line gap: a newline whose next line holds only spaces/tabs.
@(private = "file")
at_paragraph_gap :: proc(b: ^buffer.Buffer, i, n: int) -> bool {
	if buffer.byte_at(b, i) != '\n' {
		return false
	}
	j := i + 1
	for j < n {
		switch buffer.byte_at(b, j) {
		case ' ', '\t', '\r':
			j += 1
			continue
		case '\n':
			return true
		}
		return false
	}
	return true
}

@(private = "file")
skip_blank :: proc(b: ^buffer.Buffer, i, n: int) -> int {
	j := i
	for j < n && class_at(b, j) == .Blank {
		j += 1
	}
	return j
}

// Exclusive end of the sentence starting at `start`: after `.`, `!` or `?` (plus any closing
// `)`, `]`, `"` or `'`) followed by whitespace, at a blank-line gap, or at the buffer end.
@(private = "file")
sentence_end :: proc(b: ^buffer.Buffer, start, n: int) -> int {
	i := start
	for i < n {
		c := buffer.byte_at(b, i)
		if at_paragraph_gap(b, i, n) {
			break
		}
		if c == '.' || c == '!' || c == '?' {
			j := i + 1
			for j < n {
				switch buffer.byte_at(b, j) {
				case ')', ']', '"', '\'':
					j += 1
					continue
				}
				break
			}
			if j >= n || class_at(b, j) == .Blank {
				return j
			}
		}
		i += 1
	}
	for i > start && class_at(b, i - 1) == .Blank {
		i -= 1
	}
	return i
}

// White space `as` may take around a sentence: spaces, tabs and line breaks, like Rust's
// is_whitespace (`das` on "One.\nTwo." leaves "Two."), but never the newline that opens a
// blank line, so `as` cannot swallow the blank lines between paragraphs in either direction.
@(private = "file")
sentence_space :: proc(b: ^buffer.Buffer, i, n: int) -> bool {
	switch buffer.byte_at(b, i) {
	case ' ', '\t', '\r':
		return true
	case '\n':
		line, _ := buffer.line_col(b, i)
		return !line_blank(b, line) && !at_paragraph_gap(b, i, n)
	}
	return false
}

// `is` / `as`: the [start, end) range of `count` sentences from the one under the cursor. With
// the cursor on whitespace between sentences the next sentence is used. `as` adds the white
// space after the last sentence (line breaks included), or before the first one when none follows.
@(private)
sentence_object :: proc(b: ^buffer.Buffer, cursor: int, around: bool, count: int) -> (start, end: int, ok: bool) {
	n := buffer.length(b)
	if n == 0 {
		return 0, 0, false
	}
	// Start scanning at the first line of the cursor's paragraph: a sentence never crosses a
	// blank line, so that line always begins one.
	line, _ := buffer.line_col(b, cursor)
	if !line_blank(b, line) {
		for line > 0 && !line_blank(b, line - 1) {
			line -= 1
		}
	}
	start = skip_blank(b, buffer.offset_of_line(b, line), n)
	if start >= n {
		return 0, 0, false
	}
	end = sentence_end(b, start, n)
	for cursor >= end {
		next := skip_blank(b, end, n)
		if next >= n {
			break
		}
		start = next
		end = sentence_end(b, start, n)
	}
	for _ in 1 ..< max(count, 1) {
		next := skip_blank(b, end, n)
		if next >= n {
			break
		}
		end = sentence_end(b, next, n)
	}
	if around {
		trailing := end
		for trailing < n && sentence_space(b, trailing, n) {
			trailing += 1
		}
		if trailing > end {
			end = trailing
		} else {
			for start > 0 && sentence_space(b, start - 1, n) {
				start -= 1
			}
		}
	}
	return start, end, end > start
}

@(private = "file")
Tag :: struct {
	start, end:           int, // `<` and one past `>`
	name_start, name_end: int,
	closing, self_closing: bool,
}

@(private = "file")
is_tag_name_byte :: proc(c: u8, first: bool) -> bool {
	switch c {
	case 'a' ..= 'z', 'A' ..= 'Z', '_', ':', 0x80 ..= 0xff:
		return true
	case '0' ..= '9', '-', '.':
		return !first
	}
	return false
}

// Parses `<name …>`, `</name>` or `<name …/>` at `at`. Quoted attribute values and JSX `{…}`
// expressions may hold `>`; a `<` inside the tag means it was not a tag after all.
@(private = "file")
parse_tag :: proc(b: ^buffer.Buffer, at, n: int) -> (tag: Tag, ok: bool) {
	if at >= n || buffer.byte_at(b, at) != '<' {
		return
	}
	i := at + 1
	if i < n && buffer.byte_at(b, i) == '/' {
		tag.closing = true
		i += 1
	}
	if i >= n || !is_tag_name_byte(buffer.byte_at(b, i), true) {
		return
	}
	tag.name_start = i
	for i < n && is_tag_name_byte(buffer.byte_at(b, i), false) {
		i += 1
	}
	tag.name_end = i
	quote: u8
	braces := 0
	for ; i < n; i += 1 {
		if i - at > TAG_MAX_LEN {
			return
		}
		c := buffer.byte_at(b, i)
		switch {
		case quote != 0:
			if c == quote {
				quote = 0
			}
		case braces > 0:
			if c == '{' {
				braces += 1
			} else if c == '}' {
				braces -= 1
			}
		case c == '"' || c == '\'':
			quote = c
		case c == '{':
			braces = 1
		case c == '<':
			return
		case c == '>':
			tag.start = at
			tag.end = i + 1
			tag.self_closing = !tag.closing && i > tag.name_end && buffer.byte_at(b, i - 1) == '/'
			return tag, true
		}
	}
	return
}

@(private = "file")
same_tag_name :: proc(b: ^buffer.Buffer, x, y: Tag) -> bool {
	if x.name_end - x.name_start != y.name_end - y.name_start {
		return false
	}
	for k in 0 ..< x.name_end - x.name_start {
		if buffer.byte_at(b, x.name_start + k) != buffer.byte_at(b, y.name_start + k) {
			return false
		}
	}
	return true
}


// Index of the innermost tag in `stack` named like `tag`, or -1.
@(private = "file")
find_tag :: proc(b: ^buffer.Buffer, stack: []Tag, tag: Tag) -> int {
	#reverse for t, k in stack {
		if same_tag_name(b, t, tag) {
			return k
		}
	}
	return -1
}

// Walks forward and yields the closing tags that no element after the start point opened,
// innermost first: those are the closes of the elements enclosing the start point. An element
// left open inside (`<br>`, `<li>` without `</li>`, `List<T>` in code) is dropped when an outer
// close is matched, so it never forces a scan of its own.
@(private = "file")
Close_Scan :: struct {
	i, n:  int,
	opens: [dynamic]Tag,
}

@(private = "file")
next_unmatched_close :: proc(b: ^buffer.Buffer, s: ^Close_Scan) -> (close: Tag, ok: bool) {
	for s.i < s.n {
		if buffer.byte_at(b, s.i) != '<' {
			s.i += 1
			continue
		}
		tag, is_tag := parse_tag(b, s.i, s.n)
		if !is_tag {
			s.i += 1
			continue
		}
		s.i = tag.end
		switch {
		case tag.self_closing:
		case !tag.closing:
			append(&s.opens, tag)
		case:
			k := find_tag(b, s.opens[:], tag)
			if k < 0 {
				return tag, true
			}
			resize(&s.opens, k)
		}
	}
	return
}

// `it` / `at`: the contents (or the whole element, tags included) of the `count`-th element
// enclosing the cursor, innermost first. The cursor may sit on either tag of the element.
//
// One pass in each direction from the cursor: backward, closes are stacked and each open either
// balances one (an element that ends before the cursor) or encloses the cursor; forward, the
// first unmatched close is the one an enclosing open must name. An enclosing open whose name does
// not match (a void or unclosed element) is skipped. Each byte is read at most once per side,
// so even a buffer full of `List<T>` or `<br>` costs O(n), not a forward search per `<`.
@(private)
tag_object :: proc(b: ^buffer.Buffer, cursor: int, around: bool, count: int) -> (start, end: int, ok: bool) {
	n := buffer.length(b)
	if n == 0 {
		return 0, 0, false
	}
	at := min(cursor, n - 1)
	// Split point: tags ending at or before it are scanned backward, the rest forward. A cursor
	// on an opening tag counts as inside that element, on a closing tag as inside its element.
	split := at
	for s := at; s >= 0 && at - s <= TAG_MAX_LEN; s -= 1 {
		if buffer.byte_at(b, s) != '<' {
			continue
		}
		if tag, is_tag := parse_tag(b, s, n); is_tag && tag.end > at {
			split = tag.closing ? tag.start : tag.end
		}
		break
	}

	forward := Close_Scan{i = split, n = n}
	defer delete(forward.opens)
	closes: [dynamic]Tag
	defer delete(closes)
	pending: Tag
	have_pending := false
	found := 0
	for s := split - 1; s >= 0; s -= 1 {
		if buffer.byte_at(b, s) != '<' {
			continue
		}
		tag, is_tag := parse_tag(b, s, n)
		if !is_tag || tag.end > split || tag.self_closing {
			continue
		}
		if tag.closing {
			append(&closes, tag)
			continue
		}
		if k := find_tag(b, closes[:], tag); k >= 0 {
			resize(&closes, k)
			continue
		}
		if !have_pending {
			pending, have_pending = next_unmatched_close(b, &forward)
			if !have_pending {
				return 0, 0, false
			}
		}
		if !same_tag_name(b, tag, pending) {
			continue
		}
		found += 1
		if found >= max(count, 1) {
			if around {
				return tag.start, pending.end, true
			}
			return tag.end, pending.start, true
		}
		have_pending = false
	}
	return 0, 0, false
}
