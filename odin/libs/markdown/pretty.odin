// Package markdown plans Markdown Pretty overlays: conceal markers, swap glyphs, keep
// ordered-list numbers. Icon style is script-owned (`user.dll` / SDK Markdown_Pretty_Config);
// this package is the engine planner only.
package markdown

import "base:runtime"
import "core:path/filepath"
import "core:strings"
import "core:unicode/utf8"
import "user:sdk"

Conceal :: struct {
	start_col: int, // inclusive, rune columns
	end_col:   int, // exclusive
}

Icon :: struct {
	kind:  string,
	glyph: string,
	at_col: int,
}

Image_Kind :: enum u8 {
	None,
	Local,
	Data,
	Https,
	Unsupported,
}

// One `![alt](dest)` on a line. Strings owned by the Plan allocator when `kind != .None`.
Image :: struct {
	kind:          Image_Kind,
	alt:           string,
	dest:          string, // raw dest, or absolute local path when Local
	start_col:     int,
	end_col:       int,
}

Line_Plan :: struct {
	icons:           [dynamic]Icon,
	conceal:         [dynamic]Conceal,
	image:           Image,
	horizontal_rule: bool,
}

Plan :: struct {
	lines:   map[int]Line_Plan,
	enabled: bool,
}

Config :: struct {
	enabled:         bool,
	image_max_bytes: int,
	image_max_rows:  int,
	icons:           map[string]string,
}

// Empty style: Pretty on, no glyph swaps. Script layer fills icons via `config_from_sdk`.
default_config :: proc(allocator := context.allocator) -> Config {
	return {
		enabled = true,
		image_max_bytes = 10_000_000,
		image_max_rows = 24,
		icons = make(map[string]string, allocator),
	}
}

// Copies SDK Pretty config into an owned engine Config. Strings are cloned so the map survives
// User Library unload/reload. Caller destroys with `destroy_config`.
config_from_sdk :: proc(src: sdk.Markdown_Pretty_Config, allocator := context.allocator) -> Config {
	cfg: Config
	cfg.enabled = src.enabled
	cfg.image_max_bytes = int(src.image_max_bytes) if src.image_max_bytes > 0 else 10_000_000
	cfg.image_max_rows = int(src.image_max_rows) if src.image_max_rows > 0 else 24
	cfg.icons = make(map[string]string, allocator)
	for entry in sdk.markdown_pretty_icons(src) {
		kind := strings.clone(string(entry.node_kind), allocator)
		glyph := strings.clone(string(entry.icon), allocator)
		cfg.icons[kind] = glyph
	}
	return cfg
}

destroy_config :: proc(c: ^Config) {
	for kind, glyph in c.icons {
		delete(kind)
		delete(glyph)
	}
	delete(c.icons)
	c^ = {}
}

destroy_plan :: proc(p: ^Plan) {
	for _, &line in p.lines {
		alloc := line.icons.allocator
		if line.image.kind != .None {
			delete(line.image.alt, alloc)
			delete(line.image.dest, alloc)
		}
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

// Builds a Pretty plan for `text` (whole buffer). `buffer_path` resolves relative image dests.
// Caller owns the plan.
plan_text :: proc(
	text: string,
	cfg: Config,
	allocator := context.allocator,
	buffer_path := "",
) -> Plan {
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
		lp := scan_line(line, cfg, allocator, buffer_path)
		if len(lp.icons) > 0 || len(lp.conceal) > 0 || lp.horizontal_rule || lp.image.kind != .None {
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
scan_line :: proc(line: string, cfg: Config, allocator := context.allocator, buffer_path := "") -> Line_Plan {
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
	scan_image(line, cfg, allocator, buffer_path, &lp)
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
scan_image :: proc(line: string, cfg: Config, allocator: runtime.Allocator, buffer_path: string, lp: ^Line_Plan) {
	runes := make([dynamic]rune, context.temp_allocator)
	for r in line {
		append(&runes, r)
	}
	start := -1
	for i in 0 ..< len(runes) {
		if runes[i] == '!' && i + 1 < len(runes) && runes[i + 1] == '[' {
			start = i
			break
		}
	}
	if start < 0 {
		return
	}
	end, label_end, dest_start, ok := match_inline_link(runes[:], start + 1)
	if !ok {
		return
	}
	alt := runes_to_string(runes[start + 2:label_end], context.temp_allocator)
	dest_raw := strings.trim_space(runes_to_string(runes[dest_start + 1:end], context.temp_allocator))
	kind, dest := resolve_image_destination(dest_raw, buffer_path, allocator)
	lp.image = Image {
		kind = kind,
		alt = strings.clone(alt, allocator),
		dest = dest,
		start_col = start,
		end_col = end + 1,
	}
	if glyph, hit := cfg.icons["image"]; hit {
		append(&lp.icons, Icon{"image", glyph, start})
	}
	append(&lp.conceal, Conceal{start, end + 1})
}

@(private)
scan_links :: proc(line: string, cfg: Config, lp: ^Line_Plan) {
	glyph, ok := cfg.icons["inline_link"]
	if !ok {
		return
	}
	// `[label](url)` — conceal brackets/url, icon at `[`. Skip `![...](...)` images.
	runes := make([dynamic]rune, context.temp_allocator)
	for r in line {
		append(&runes, r)
	}
	i := 0
	for i < len(runes) {
		if runes[i] == '!' && i + 1 < len(runes) && runes[i + 1] == '[' {
			if end, _, _, link_ok := match_inline_link(runes[:], i + 1); link_ok {
				i = end + 1
				continue
			}
		}
		if runes[i] != '[' {
			i += 1
			continue
		}
		end, _, _, link_ok := match_inline_link(runes[:], i)
		if !link_ok {
			i += 1
			continue
		}
		close_br := -1
		for j in i + 1 ..= end {
			if runes[j] == ']' {
				close_br = j
				break
			}
		}
		append(&lp.icons, Icon{"inline_link", glyph, i})
		append(&lp.conceal, Conceal{i, i + 1}) // [
		if close_br > i {
			append(&lp.conceal, Conceal{close_br, end + 1}) // ](url)
		} else {
			append(&lp.conceal, Conceal{i + 1, end + 1})
		}
		i = end + 1
	}
}

// Matches `[label](dest)` starting at `start` (`[` index). Returns rune indices of `)`, label `]`, and `(`.
@(private)
match_inline_link :: proc(runes: []rune, start: int) -> (end, label_end, dest_start: int, ok: bool) {
	if start < 0 || start >= len(runes) || runes[start] != '[' {
		return
	}
	close_br := -1
	for j in start + 1 ..< len(runes) {
		if runes[j] == ']' {
			close_br = j
			break
		}
	}
	if close_br < 0 || close_br + 1 >= len(runes) || runes[close_br + 1] != '(' {
		return
	}
	close_paren := -1
	for j in close_br + 2 ..< len(runes) {
		if runes[j] == ')' {
			close_paren = j
			break
		}
	}
	if close_paren < 0 {
		return
	}
	return close_paren, close_br, close_br + 1, true
}

resolve_image_destination :: proc(
	raw: string,
	buffer_path: string,
	allocator := context.allocator,
) -> (kind: Image_Kind, dest: string) {
	trimmed := strings.trim_space(raw)
	if len(trimmed) == 0 {
		return .Unsupported, strings.clone(trimmed, allocator)
	}
	if strings.has_prefix(trimmed, "data:") {
		return .Data, strings.clone(trimmed, allocator)
	}
	if strings.has_prefix(trimmed, "https://") {
		return .Https, strings.clone(trimmed, allocator)
	}
	if strings.has_prefix(trimmed, "http://") {
		return .Unsupported, strings.clone(trimmed, allocator)
	}
	path := trimmed
	if strings.has_prefix(path, "./") || strings.has_prefix(path, ".\\") {
		path = path[2:]
	}
	if filepath.is_abs(path) {
		return .Local, strings.clone(path, allocator)
	}
	if len(buffer_path) > 0 {
		parent := filepath.dir(buffer_path)
		joined, err := filepath.join({parent, path}, allocator)
		if err == nil {
			return .Local, joined
		}
	}
	return .Local, strings.clone(path, allocator)
}

@(private)
runes_to_string :: proc(runes: []rune, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	for r in runes {
		strings.write_rune(&b, r)
	}
	return strings.to_string(b)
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

// Display byte range that inherits theme color from a source rune column.
Display_Chunk :: struct {
	start, end: int, // bytes in the display string
	source_col: int, // rune column in the source line
}

// Display text for a line. Anti-conceal → raw source. Ordered digits stay in the concealed output.
display_line :: proc(plan: Plan, line_index: int, source: string, anti_conceal: bool, allocator := context.allocator) -> string {
	return display_line_chunks(plan, line_index, source, anti_conceal, nil, allocator)
}

// Like `display_line`. When `chunks != nil`, fills source-column ownership for theme remapping.
display_line_chunks :: proc(
	plan: Plan,
	line_index: int,
	source: string,
	anti_conceal: bool,
	chunks: ^[dynamic]Display_Chunk,
	allocator := context.allocator,
) -> string {
	if chunks != nil {
		clear(chunks)
	}
	if anti_conceal || !plan.enabled {
		return identity_display_chunks(source, chunks, allocator)
	}
	lp, ok := plan.lines[line_index]
	if !ok {
		return identity_display_chunks(source, chunks, allocator)
	}
	// Image lines are painted as blits; display text stays empty (Rust paint parity).
	if lp.image.kind != .None {
		return strings.clone("", allocator)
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
		display := strings.to_string(b)
		if chunks != nil {
			append(chunks, Display_Chunk{start = 0, end = len(display), source_col = 0})
		}
		return display
	}
	return conceal_text_with_icons(source, lp.conceal[:], lp.icons[:], chunks, allocator)
}

@(private)
identity_display_chunks :: proc(
	source: string,
	chunks: ^[dynamic]Display_Chunk,
	allocator := context.allocator,
) -> string {
	display := strings.clone(source, allocator)
	if chunks == nil {
		return display
	}
	col := 0
	byte_i := 0
	for byte_i < len(source) {
		_, size := utf8.decode_rune_in_string(source[byte_i:])
		append(chunks, Display_Chunk{start = byte_i, end = byte_i + size, source_col = col})
		byte_i += size
		col += 1
	}
	return display
}

// Conceal ranges and place icons at their source columns so multi-link lines
// keep each link glyph beside its label instead of piling every icon at start.
// Each emitted slice records the source column that should supply its theme color
// (icons inherit the marker column they replace).
@(private)
conceal_text_with_icons :: proc(
	line: string,
	ranges: []Conceal,
	icons: []Icon,
	chunks: ^[dynamic]Display_Chunk,
	allocator := context.allocator,
) -> string {
	if len(ranges) == 0 && len(icons) == 0 {
		return identity_display_chunks(line, chunks, allocator)
	}
	runes := make([dynamic]rune, context.temp_allocator)
	for r in line {
		append(&runes, r)
	}
	hidden := make([]bool, len(runes), context.temp_allocator)
	for range in ranges {
		start := min(range.start_col, len(runes))
		end := min(range.end_col, len(runes))
		for col in start ..< end {
			hidden[col] = true
		}
	}
	// First icon wins per column (stable scan order).
	icon_at := make(map[int]string, context.temp_allocator)
	for icon in icons {
		if icon.at_col in icon_at {
			continue
		}
		icon_at[icon.at_col] = icon.glyph
	}
	b := strings.builder_make(allocator)
	append_chunk :: proc(chunks: ^[dynamic]Display_Chunk, start, end, source_col: int) {
		if chunks == nil || end <= start {
			return
		}
		if n := len(chunks); n > 0 && chunks[n - 1].source_col == source_col && chunks[n - 1].end == start {
			chunks[n - 1].end = end
			return
		}
		append(chunks, Display_Chunk{start = start, end = end, source_col = source_col})
	}
	for col in 0 ..< len(runes) {
		if glyph, ok := icon_at[col]; ok {
			start := strings.builder_len(b)
			strings.write_string(&b, glyph)
			strings.write_rune(&b, ' ')
			append_chunk(chunks, start, strings.builder_len(b), col)
			delete_key(&icon_at, col)
		}
		if !hidden[col] {
			start := strings.builder_len(b)
			strings.write_rune(&b, runes[col])
			append_chunk(chunks, start, strings.builder_len(b), col)
		}
	}
	for col, glyph in icon_at {
		start := strings.builder_len(b)
		strings.write_string(&b, glyph)
		strings.write_rune(&b, ' ')
		append_chunk(chunks, start, strings.builder_len(b), col)
	}
	return strings.to_string(b)
}

@(private)
conceal_text :: proc(line: string, ranges: []Conceal, allocator := context.allocator) -> string {
	return conceal_text_with_icons(line, ranges, nil, nil, allocator)
}
