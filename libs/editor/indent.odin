package editor

import "core:strings"
import "libs:buffer"
import "libs:model"
import "libs:settings"

// Indentation and comments per language. A Buffer's indent unit comes from its own text when it
// is clearly tab- or space-indented, else from `[langs.<id>]` in the config, else 4 spaces. That
// keeps existing files consistent even when the config disagrees with a project's style.

Indent :: struct {
	tabs:  bool,
	width: int,
	// The text one level inserts ("\t" or `width` spaces); static.
	unit:  string,
}

// Copies the `[langs]` table from settings (owned by the Editor).
set_lang_options :: proc(e: ^Editor, langs: []settings.Lang_Options) {
	clear_lang_options(e)
	if e.langs.allocator.procedure == nil {
		e.langs.allocator = e.model.allocator
	}
	for l in langs {
		copy := l
		copy.id = strings.clone(l.id, e.model.allocator)
		append(&e.langs, copy)
	}
}

@(private)
clear_lang_options :: proc(e: ^Editor) {
	for l in e.langs {
		delete(l.id, e.model.allocator)
	}
	clear(&e.langs)
}

@(private)
lang_options :: proc(e: ^Editor, b: ^model.Buffer) -> (settings.Lang_Options, bool) {
	if b == nil || len(b.language) == 0 {
		return {}, false
	}
	for l in e.langs {
		if l.id == b.language {
			return l, true
		}
	}
	return {}, false
}

SPACES := "                "

// The indent unit for `b`.
buffer_indent :: proc(e: ^Editor, b: ^model.Buffer) -> Indent {
	// Scratch and other non-file Buffers keep plain tabs.
	if b.kind != .File {
		return {tabs = true, width = 4, unit = "	"}
	}
	width := 4
	tabs := false
	if lang, ok := lang_options(e, b); ok {
		width = lang.indent if lang.indent > 0 else 4
		tabs = lang.use_tabs
	}
	// The file's own style wins: count tab- and space-indented lines (first 2000).
	tab_lines, space_lines := 0, 0
	at_line_start := true
	lines := 0
	n := buffer.length(&b.text)
	for i in 0 ..< n {
		c := buffer.byte_at(&b.text, i)
		if at_line_start {
			if c == '\t' {
				tab_lines += 1
			} else if c == ' ' && i + 1 < n && buffer.byte_at(&b.text, i + 1) == ' ' {
				space_lines += 1
			}
		}
		at_line_start = c == '\n'
		if c == '\n' {
			lines += 1
			if lines > 2000 {
				break
			}
		}
	}
	if tab_lines > space_lines {
		tabs = true
	} else if space_lines > tab_lines {
		tabs = false
	}
	width = clamp(width, 1, len(SPACES))
	return {tabs = tabs, width = width, unit = "\t" if tabs else SPACES[:width]}
}

// Line comment token for the Buffer's language (`//` when it has no language); empty when the
// language has no line comments.
comment_token :: proc(b: ^model.Buffer) -> string {
	switch b.language {
	case "python", "toml", "yaml", "bash", "sh", "shellscript", "make", "makefile", "nu", "r", "ruby", "perl",
	     "dockerfile", "cmake", "nix", "elixir", "julia", "gitcommit", "gitignore", "powershell":
		return "#"
	case "lua", "sql", "haskell", "ada", "elm":
		return "--"
	case "lisp", "commonlisp", "clojure", "scheme", "racket", "ini":
		return ";"
	case "markdown", "html", "xml", "json", "diff", "text":
		return ""
	}
	return "//"
}

// Enter in Insert mode: keeps the current line's indentation, adds one level after an opening
// bracket (or a Python `:`), and between a bracket pair puts the closer on its own line.
@(private)
insert_newline_indented :: proc(e: ^Editor, b: ^buffer.Buffer) {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .File {
		buffer.type_text(b, "\n")
		return
	}
	ind := buffer_indent(e, focused)
	start := buffer.line_start(b, b.cursor)
	before, _ := buffer.text_slice(b, start, b.cursor, context.temp_allocator)
	leading := leading_whitespace(before)
	trimmed := strings.trim_right_space(before)
	opener: u8 = 0
	if len(trimmed) > 0 {
		last := trimmed[len(trimmed) - 1]
		if last == '{' || last == '(' || last == '[' || last == ':' && focused.language == "python" {
			opener = last
		}
	}
	// Drop trailing spaces left on the line being split.
	if trail := len(before) - len(trimmed); trail > 0 && len(trimmed) > 0 {
		buffer.delete_range(b, b.cursor - trail, b.cursor)
	}
	if opener == 0 {
		buffer.type_text(b, strings.concatenate({"\n", leading}, context.temp_allocator))
		return
	}
	inner := strings.concatenate({"\n", leading, ind.unit}, context.temp_allocator)
	if b.cursor < buffer.length(b) && buffer.byte_at(b, b.cursor) == pair_of(opener) {
		buffer.type_text(b, inner)
		cursor := b.cursor
		buffer.type_text(b, strings.concatenate({"\n", leading}, context.temp_allocator))
		buffer.set_cursor(b, cursor)
		return
	}
	buffer.type_text(b, inner)
}

// Tab in Insert mode: one indent unit.
@(private)
insert_indent_unit :: proc(e: ^Editor, b: ^buffer.Buffer) {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		buffer.type_text(b, "\t")
		return
	}
	buffer.type_text(b, buffer_indent(e, focused).unit)
}

// Indentation `o` / `O` start with: the current line's, plus a level below an opening bracket.
@(private)
open_line_indent :: proc(e: ^Editor, b: ^buffer.Buffer, below: bool) -> string {
	focused := model.focused_buffer(&e.model)
	start := buffer.line_start(b, b.cursor)
	line, _ := buffer.text_slice(b, start, buffer.line_end(b, b.cursor), context.temp_allocator)
	leading := leading_whitespace(line)
	if focused == nil || !below {
		return leading
	}
	trimmed := strings.trim_right_space(line)
	if len(trimmed) > 0 {
		last := trimmed[len(trimmed) - 1]
		if last == '{' || last == '(' || last == '[' || last == ':' && focused.language == "python" {
			return strings.concatenate({leading, buffer_indent(e, focused).unit}, context.temp_allocator)
		}
	}
	return leading
}

@(private)
leading_whitespace :: proc(line: string) -> string {
	i := 0
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
		i += 1
	}
	return line[:i]
}

// Toggles the language's line comment on lines first..last (offsets of their starts): all
// commented → uncomment, else comment every non-empty line at its first non-blank. One undo step.
@(private)
toggle_comment_lines :: proc(e: ^Editor, b: ^buffer.Buffer, first, last: int) {
	focused := model.focused_buffer(&e.model)
	token := comment_token(focused) if focused != nil else "//"
	if len(token) == 0 {
		log_message(e, "comment: this language has no line comments")
		return
	}
	all_commented := true
	any_text := false
	scan := first
	for {
		if !line_is_empty(b, scan) {
			any_text = true
			if !matches_at(b, first_non_blank_raw(b, scan), token) {
				all_commented = false
			}
		}
		if scan >= last {
			break
		}
		scan = buffer.line_end(b, scan) + 1
	}
	uncomment := any_text && all_commented
	with_space := strings.concatenate({token, " "}, context.temp_allocator)
	own_group := !b.grouping
	if own_group {
		buffer.begin_group(b)
	}
	line := last
	for {
		if !line_is_empty(b, line) {
			at := first_non_blank_raw(b, line)
			if uncomment {
				width := len(token)
				if matches_at(b, at + width, " ") {
					width += 1
				}
				buffer.delete_range(b, at, at + width)
			} else {
				buffer.insert(b, at, with_space)
			}
		}
		if line <= first {
			break
		}
		line = buffer.line_start(b, line - 1)
	}
	if own_group {
		buffer.end_group(b)
	}
}

// `gcc`: toggles the language line-comment token on the cursor line (a count covers that many).
@(private)
toggle_line_comment :: proc(e: ^Editor, b: ^buffer.Buffer) {
	first := buffer.line_start(b, b.cursor)
	last := first
	line, _ := buffer.line_col(b, b.cursor)
	if e.vim.line_count > 1 {
		end := min(line + e.vim.line_count - 1, buffer.line_count(b) - 1)
		last = buffer.offset_of_line(b, end)
	}
	toggle_comment_lines(e, b, first, last)
	buffer.set_cursor(b, first_non_blank(b, first))
}

// Electric closers: typing `}`, `]` or `)` as the first non-blank character of a line (Insert
// or Replace) moves that line to the indentation of the line holding its matching opener.
//
// Rust (`format_current_line_indent`) guesses the level from the previous non-blank line: its
// indent, plus one unit if it ends in `{`/`[`, minus one unit for the closer. That guess is wrong
// whenever the previous line is not the block's last statement at block depth (a wrapped
// expression, a half-indented comment, a file mixing widths) and it rewrites the indent with the
// configured unit even in a file that uses another. Here the closer is paired with its real
// opener through the Buffer's bracket scan (`ensure_paren_depths`, which already skips brackets
// in strings and comments for rainbow parens) and that opener line's leading whitespace is
// copied byte for byte, so the result is always the block's own level in the file's own style.
// `)` is included because pairing with the opener makes it as safe as `}`; Rust's heuristic could
// not do that. An unmatched closer, or one whose opener is on the same line, is left alone.
//
// The edit lands inside the Insert session's undo group (enter_insert), so `u` removes the
// typed text and the re-indent together, and `.` replays it because dot-repeat replays the
// recorded input events. Multicursor Mode is skipped: it mirrors the primary edit at every
// linked match by diffing the Buffer, and an edit before the match would end the mode (Rust
// skips it there too).
@(private)
reindent_electric_closer :: proc(e: ^Editor, b: ^buffer.Buffer, text: string) {
	if len(text) != 1 || text[0] != '}' && text[0] != ']' && text[0] != ')' {
		return
	}
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .File || &focused.text != b || multicursor_active(e) {
		return
	}
	closer := b.cursor - 1
	if closer < 0 || buffer.byte_at(b, closer) != text[0] {
		return
	}
	start := buffer.line_start(b, closer)
	have, _ := buffer.text_slice(b, start, closer, context.temp_allocator)
	if len(leading_whitespace(have)) != len(have) {
		return // something other than whitespace precedes the closer
	}
	opener, found := matching_opener(focused, closer)
	if !found {
		return
	}
	opener_start := buffer.line_start(b, opener)
	if opener_start == start {
		return
	}
	opener_line, _ := buffer.text_slice(b, opener_start, opener, context.temp_allocator)
	want := leading_whitespace(opener_line)
	if want == have {
		return
	}
	own_group := !b.grouping
	if own_group {
		buffer.begin_group(b)
	}
	if len(have) > 0 {
		buffer.delete_range(b, start, closer)
	}
	if len(want) > 0 {
		buffer.insert(b, start, want)
	}
	if own_group {
		buffer.end_group(b)
	}
}

// The opener paired with the closing bracket at `closer`, from the cached bracket scan: walking
// back from the closer, the first bracket at the same depth is its opener (everything nested in
// between is deeper). False when the closer is unmatched or sits in a string or comment.
@(private)
matching_opener :: proc(b: ^model.Buffer, closer: int) -> (int, bool) {
	ensure_paren_depths(b)
	items := b.paren_depths[:]
	k := -1
	for item, i in items {
		if item[0] == closer {
			k = i
			break
		}
		if item[0] > closer {
			break
		}
	}
	if k < 0 {
		return 0, false
	}
	depth := items[k][1]
	for j := k - 1; j >= 0; j -= 1 {
		if items[j][1] == depth {
			at := items[j][0]
			if pair_of(buffer.byte_at(&b.text, at)) == buffer.byte_at(&b.text, closer) {
				return at, true
			}
			return 0, false
		}
	}
	return 0, false
}
