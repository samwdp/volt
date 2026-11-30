// Package markdown plans Markdown Pretty overlays: conceal markers, swap glyphs, keep
// ordered-list numbers (unlike the Rust user map that painted `list_marker_dot` as a bullet).
package markdown

import "core:strings"
import "core:unicode/utf8"
import "libs:editor/nerd_font_symbols"

Conceal :: struct {
	start_col: int, // inclusive, rune columns
	end_col:   int, // exclusive
}

Icon :: struct {
	kind:  string,
	glyph: string,
	at_col: int,
}

Line_Plan :: struct {
	icons:           [dynamic]Icon,
	conceal:         [dynamic]Conceal,
	horizontal_rule: bool,
}

Plan :: struct {
	lines:   map[int]Line_Plan,
	enabled: bool,
}

Config :: struct {
	enabled: bool,
	icons:   map[string]string,
}

// Default icon map. Ordered lists use the numbered glyph; unordered use bulleted.
// Digits of `1.` / `1)` stay visible (see `scan_list`).
default_icons :: proc(allocator := context.allocator) -> map[string]string {
	m := make(map[string]string, allocator)
	m["atx_h1_marker"] = nerd_font_symbols.MD_FORMAT_HEADER_1
	m["atx_h2_marker"] = nerd_font_symbols.MD_FORMAT_HEADER_2
	m["atx_h3_marker"] = nerd_font_symbols.MD_FORMAT_HEADER_3
	m["atx_h4_marker"] = nerd_font_symbols.MD_FORMAT_HEADER_4
	m["atx_h5_marker"] = nerd_font_symbols.MD_FORMAT_HEADER_5
	m["atx_h6_marker"] = nerd_font_symbols.MD_FORMAT_HEADER_6
	m["list_marker_minus"] = nerd_font_symbols.MD_FORMAT_LIST_BULLETED
	m["list_marker_plus"] = nerd_font_symbols.MD_FORMAT_LIST_BULLETED
	m["list_marker_star"] = nerd_font_symbols.MD_FORMAT_LIST_BULLETED
	m["list_marker_dot"] = nerd_font_symbols.MD_FORMAT_LIST_NUMBERED
	m["list_marker_parenthesis"] = nerd_font_symbols.MD_FORMAT_LIST_NUMBERED
	m["task_list_marker_unchecked"] = nerd_font_symbols.MD_CHECKBOX_BLANK_OUTLINE
	m["task_list_marker_checked"] = nerd_font_symbols.MD_CHECKBOX_MARKED
	m["thematic_break"] = nerd_font_symbols.OCT_HORIZONTAL_RULE
	m["inline_link"] = nerd_font_symbols.MD_LINK
	m["image"] = nerd_font_symbols.MD_IMAGE
	return m
}

default_config :: proc(allocator := context.allocator) -> Config {
	return {enabled = true, icons = default_icons(allocator)}
}

destroy_config :: proc(c: ^Config) {
	delete(c.icons)
	c^ = {}
}

destroy_plan :: proc(p: ^Plan) {
	for _, &line in p.lines {
		delete(line.icons)
		delete(line.conceal)
	}
	delete(p.lines)
	p^ = {}
}

line_is_anti_concealed :: proc(cursor_line: int, visual_lo, visual_hi: int, line_index: int) -> bool {
	if cursor_line >= 0 && cursor_line == line_index {
		return true
	}
	if visual_lo >= 0 && line_index >= visual_lo && line_index <= visual_hi {
		return true
	}
	return false
}

// Builds a Pretty plan for `text` (whole buffer). Caller owns the plan.
plan_text :: proc(text: string, cfg: Config, allocator := context.allocator) -> Plan {
	p: Plan
	p.lines = make(map[int]Line_Plan, allocator)
	p.enabled = cfg.enabled
	if !cfg.enabled {
		return p
	}
	line_index := 0
	start := 0
	for i in 0 ..= len(text) {
		at_end := i == len(text)
		if !at_end && text[i] != '\n' {
			continue
		}
		line := text[start:i]
		if strings.has_suffix(line, "\r") {
			line = line[:len(line) - 1]
		}
		lp := scan_line(line, cfg, allocator)
		if len(lp.icons) > 0 || len(lp.conceal) > 0 || lp.horizontal_rule {
			p.lines[line_index] = lp
		} else {
			delete(lp.icons)
			delete(lp.conceal)
		}
		line_index += 1
		start = i + 1
		if at_end {
			break
		}
	}
	return p
}

@(private)
scan_line :: proc(line: string, cfg: Config, allocator := context.allocator) -> Line_Plan {
	lp: Line_Plan
	lp.icons.allocator = allocator
	lp.conceal.allocator = allocator
	trimmed := strings.trim_left_space(line)
	indent := rune_count(line) - rune_count(trimmed)

	if is_thematic_break(trimmed) {
		if glyph, ok := cfg.icons["thematic_break"]; ok {
			lp.horizontal_rule = true
			append(&lp.conceal, Conceal{0, rune_count(line)})
			append(&lp.icons, Icon{"thematic_break", glyph, 0})
		}
		return lp
	}

	if level, marker_len, ok := atx_heading(trimmed); ok {
		kind := heading_kind(level)
		if glyph, hit := cfg.icons[kind]; hit {
			spaces := leading_spaces(trimmed[marker_len:])
			append(&lp.conceal, Conceal{indent, indent + marker_len + spaces})
			append(&lp.icons, Icon{kind, glyph, indent})
		}
	}

	scan_list(line, trimmed, indent, cfg, &lp)
	scan_links(line, cfg, &lp)
	return lp
}

// Unordered: conceal `- `/`* `/`+ ` → bullet icon.
// Ordered: keep digits; conceal only `.`/`)` (+ trailing space); numbered icon at indent.
@(private)
scan_list :: proc(line, trimmed: string, indent: int, cfg: Config, lp: ^Line_Plan) {
	kind, marker_len, ordered, ok := list_marker(trimmed)
	if !ok {
		return
	}
	glyph, hit := cfg.icons[kind]
	if !hit {
		return
	}
	consumed := marker_len
	if ordered {
		digits := digits_len(trimmed)
		// Conceal only `.`/`)`; digits and trailing space stay → "1. item" paints as "1 item".
		append(&lp.conceal, Conceal{indent + digits, indent + digits + 1})
		append(&lp.icons, Icon{kind, glyph, indent})
	} else {
		append(&lp.conceal, Conceal{indent, indent + marker_len})
		append(&lp.icons, Icon{kind, glyph, indent})
	}
	after := trimmed[byte_index_at_rune(trimmed, consumed):]
	task := strings.trim_left_space(after)
	lead := rune_count(after) - rune_count(task)
	if task_kind, task_len, task_ok := task_marker(task); task_ok {
		if task_glyph, task_hit := cfg.icons[task_kind]; task_hit {
			at := indent + consumed + lead
			append(&lp.conceal, Conceal{at, at + task_len})
			append(&lp.icons, Icon{task_kind, task_glyph, at})
		}
	}
	_ = line
}

@(private)
digits_len :: proc(trimmed: string) -> int {
	n := 0
	for r in trimmed {
		if r < '0' || r > '9' {
			return n
		}
		n += 1
	}
	return n
}

@(private)
scan_links :: proc(line: string, cfg: Config, lp: ^Line_Plan) {
	glyph, ok := cfg.icons["inline_link"]
	if !ok {
		return
	}
	// `[label](url)` — conceal brackets/url, icon at `[`.
	runes := make([dynamic]rune, context.temp_allocator)
	for r in line {
		append(&runes, r)
	}
	i := 0
	for i < len(runes) {
		if runes[i] != '[' {
			i += 1
			continue
		}
		close_br := -1
		for j in i + 1 ..< len(runes) {
			if runes[j] == ']' {
				close_br = j
				break
			}
		}
		if close_br < 0 || close_br + 1 >= len(runes) || runes[close_br + 1] != '(' {
			i += 1
			continue
		}
		close_paren := -1
		for j in close_br + 2 ..< len(runes) {
			if runes[j] == ')' {
				close_paren = j
				break
			}
		}
		if close_paren < 0 {
			i += 1
			continue
		}
		append(&lp.icons, Icon{"inline_link", glyph, i})
		append(&lp.conceal, Conceal{i, i + 1}) // [
		append(&lp.conceal, Conceal{close_br, close_paren + 1}) // ](url)
		i = close_paren + 1
	}
}

@(private)
list_marker :: proc(trimmed: string) -> (kind: string, marker_len: int, ordered: bool, ok: bool) {
	if len(trimmed) == 0 {
		return
	}
	r0, _ := utf8.decode_rune_in_string(trimmed)
	switch r0 {
	case '-', '+', '*':
		rest := trimmed[utf8.rune_size(r0):]
		if len(rest) == 0 || rest[0] == ' ' {
			kind = "list_marker_minus" if r0 == '-' else "list_marker_plus" if r0 == '+' else "list_marker_star"
			marker_len = 1 + (1 if len(rest) > 0 && rest[0] == ' ' else 0)
			return kind, marker_len, false, true
		}
	case '0' ..= '9':
		d := digits_len(trimmed)
		after := trimmed[byte_index_at_rune(trimmed, d):]
		if len(after) == 0 {
			return
		}
		term, size := utf8.decode_rune_in_string(after)
		rest := after[size:]
		if (term == '.' || term == ')') && (len(rest) == 0 || rest[0] == ' ') {
			kind = "list_marker_dot" if term == '.' else "list_marker_parenthesis"
			marker_len = d + 1 + (1 if len(rest) > 0 && rest[0] == ' ' else 0)
			return kind, marker_len, true, true
		}
	}
	return
}

@(private)
task_marker :: proc(trimmed: string) -> (kind: string, n: int, ok: bool) {
	if strings.has_prefix(trimmed, "[ ]") {
		return "task_list_marker_unchecked", 3, true
	}
	if strings.has_prefix(strings.to_lower(trimmed, context.temp_allocator), "[x]") {
		return "task_list_marker_checked", 3, true
	}
	return
}

@(private)
atx_heading :: proc(trimmed: string) -> (level, marker_len: int, ok: bool) {
	level = 0
	for r in trimmed {
		if r == '#' && level < 6 {
			level += 1
		} else {
			break
		}
	}
	if level == 0 {
		return
	}
	rest := trimmed[byte_index_at_rune(trimmed, level):]
	if len(rest) == 0 || rest[0] == ' ' {
		return level, level, true
	}
	return
}

@(private)
heading_kind :: proc(level: int) -> string {
	switch level {
	case 1:
		return "atx_h1_marker"
	case 2:
		return "atx_h2_marker"
	case 3:
		return "atx_h3_marker"
	case 4:
		return "atx_h4_marker"
	case 5:
		return "atx_h5_marker"
	case:
		return "atx_h6_marker"
	}
}

@(private)
is_thematic_break :: proc(trimmed: string) -> bool {
	if len(trimmed) < 3 {
		return false
	}
	ch := trimmed[0]
	if ch != '-' && ch != '*' && ch != '_' {
		return false
	}
	count := 0
	for r in trimmed {
		if r == rune(ch) {
			count += 1
		} else if r != ' ' {
			return false
		}
	}
	return count >= 3
}

@(private)
leading_spaces :: proc(s: string) -> int {
	n := 0
	for r in s {
		if r != ' ' {
			break
		}
		n += 1
	}
	return n
}

@(private)
rune_count :: proc(s: string) -> int {
	return utf8.rune_count_in_string(s)
}

@(private)
byte_index_at_rune :: proc(s: string, col: int) -> int {
	if col <= 0 {
		return 0
	}
	n := 0
	for i := 0; i < len(s); {
		if n == col {
			return i
		}
		_, size := utf8.decode_rune_in_string(s[i:])
		i += size
		n += 1
	}
	return len(s)
}

// Display text for a line. Anti-conceal → raw source. Ordered digits stay in the concealed output.
display_line :: proc(plan: Plan, line_index: int, source: string, anti_conceal: bool, allocator := context.allocator) -> string {
	if anti_conceal || !plan.enabled {
		return strings.clone(source, allocator)
	}
	lp, ok := plan.lines[line_index]
	if !ok {
		return strings.clone(source, allocator)
	}
	if lp.horizontal_rule {
		glyph := "─"
		if len(lp.icons) > 0 {
			glyph = lp.icons[0].glyph
		}
		b := strings.builder_make(allocator)
		for _ in 0 ..< 24 {
			strings.write_string(&b, glyph)
		}
		return strings.to_string(b)
	}
	concealed := conceal_text(source, lp.conceal[:], context.temp_allocator)
	prefix := icon_prefix(lp, context.temp_allocator)
	if len(prefix) == 0 {
		return strings.clone(concealed, allocator)
	}
	return strings.concatenate({prefix, concealed}, allocator)
}

@(private)
icon_prefix :: proc(lp: Line_Plan, allocator := context.allocator) -> string {
	if len(lp.icons) == 0 {
		return ""
	}
	// Sort by column; one glyph per column.
	icons := make([dynamic]Icon, allocator)
	append(&icons, ..lp.icons[:])
	for i in 0 ..< len(icons) {
		for j in i + 1 ..< len(icons) {
			if icons[j].at_col < icons[i].at_col {
				icons[i], icons[j] = icons[j], icons[i]
			}
		}
	}
	b := strings.builder_make(allocator)
	seen_col := -1
	for icon in icons {
		if icon.at_col == seen_col {
			continue
		}
		seen_col = icon.at_col
		strings.write_string(&b, icon.glyph)
		strings.write_rune(&b, ' ')
	}
	return strings.to_string(b)
}

@(private)
conceal_text :: proc(line: string, ranges: []Conceal, allocator := context.allocator) -> string {
	if len(ranges) == 0 {
		return line
	}
	runes := make([dynamic]rune, context.temp_allocator)
	for r in line {
		append(&runes, r)
	}
	sorted := make([dynamic]Conceal, context.temp_allocator)
	append(&sorted, ..ranges)
	for i in 0 ..< len(sorted) {
		for j in i + 1 ..< len(sorted) {
			if sorted[j].start_col < sorted[i].start_col {
				sorted[i], sorted[j] = sorted[j], sorted[i]
			}
		}
	}
	b := strings.builder_make(allocator)
	col := 0
	for range in sorted {
		start := min(range.start_col, len(runes))
		end := min(range.end_col, len(runes))
		for col < start {
			strings.write_rune(&b, runes[col])
			col += 1
		}
		if end > col {
			col = end
		}
	}
	for col < len(runes) {
		strings.write_rune(&b, runes[col])
		col += 1
	}
	return strings.to_string(b)
}
