package pty

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:strings"
import "core:unicode/utf8"

// Cell colour: 0–255 are the xterm palette (0–15 the ANSI colours the theme may restyle),
// `COLOR_RGB | 0xRRGGBB` is truecolour, `COLOR_DEFAULT` lets the theme pick.
Color :: distinct u32
COLOR_DEFAULT :: Color(0xFFFF_FFFF)
COLOR_RGB :: Color(0x0100_0000)

rgb_color :: proc(r, g, b: int) -> Color {
	return COLOR_RGB | Color(u32(clamp(r, 0, 255)) << 16 | u32(clamp(g, 0, 255)) << 8 | u32(clamp(b, 0, 255)))
}

is_rgb :: proc(c: Color) -> bool {
	return c != COLOR_DEFAULT && c & COLOR_RGB != 0
}

Attr :: enum u8 {
	Bold,
	Inverse,
	Underline,
	Wide, // glyph spans two cells; next cell is Spacer
	Spacer, // continuation of a Wide glyph; skip when drawing text
}

Cell :: struct {
	ch:   rune,
	fg:   Color,
	bg:   Color,
	attr: bit_set[Attr; u8],
}

// Blank / erased cell. Must use COLOR_DEFAULT — a zero Cell is ANSI black (palette index 0),
// which paints an opaque black slab over the editor pane (mica) instead of the theme surface.
EMPTY_CELL :: Cell{ch = 0, fg = COLOR_DEFAULT, bg = COLOR_DEFAULT}

Cursor :: struct {
	row, col: int,
	visible:  bool,
}

Parse_State :: enum {
	Ground,
	Escape,
	Escape_Intermediate, // ESC ( C / ESC % G — swallow one final byte
	Csi,
	Osc,
	Osc_St,
}

// Screen + scrollback cell grid. Source of truth for the terminal; Buffer is a plain mirror.
Grid :: struct {
	cols, rows:  int,
	cells:       []Cell, // len = cols * rows (viewport)
	scrollback:  [dynamic][]Cell,
	scroll_max:  int,
	cursor:      Cursor,
	saved:       Cursor,
	// Normal-mode (vi) cursor in absolute history coords: row 0 = oldest scrollback line.
	vi:            Cursor,
	// Rows scrolled up from the live bottom (0 = prompt). Max = len(scrollback).
	view_offset: int,
	normal:      bool,
	pen_fg:      Color,
	pen_bg:      Color,
	pen_attr:    bit_set[Attr; u8],
	wrap:        bool,
	state:       Parse_State,
	csi:         [dynamic]u8,
	osc:         [dynamic]u8,
	// Incomplete UTF-8 sequence spanning drain chunks (Ground only).
	utf8_pending: [4]u8,
	utf8_n:       int,
	damage:      [dynamic]bool, // len = rows
	// Scroll region (DECSTBM), zero-based inclusive rows.
	top, bottom:  int,
	// Alternate screen (?1049 / ?1047 / ?47): the primary cells wait here while it is active.
	alt_active:   bool,
	primary:      []Cell,
	alt_saved:    Cursor,
	// DECCKM: arrow keys send `ESC O x` instead of `ESC [ x`.
	app_cursor:   bool,
	// ?2004: pasted text is wrapped in `ESC [200~` … `ESC [201~`.
	bracketed_paste: bool,
	// Replies the terminal owes the program (DSR, DA); written back by the PTY layer.
	reply:        [dynamic]u8,
	allocator:   runtime.Allocator,
}

init_grid :: proc(g: ^Grid, cols, rows: int, scrollback := 2000, allocator := context.allocator) {
	g^ = {
		cols = max(cols, 1),
		rows = max(rows, 1),
		scroll_max = max(scrollback, 0),
		cursor = {visible = true},
		saved = {visible = true},
		pen_fg = COLOR_DEFAULT,
		pen_bg = COLOR_DEFAULT,
		wrap = true,
		allocator = allocator,
	}
	g.cells = make([]Cell, g.cols * g.rows, allocator)
	g.scrollback.allocator = allocator
	g.csi.allocator = allocator
	g.osc.allocator = allocator
	g.damage = make([dynamic]bool, g.rows, allocator)
	g.reply.allocator = allocator
	g.bottom = g.rows - 1
	clear_viewport(g)
	mark_all_damaged(g)
}

destroy_grid :: proc(g: ^Grid) {
	if g == nil {
		return
	}
	delete(g.cells, g.allocator)
	delete(g.primary, g.allocator)
	delete(g.reply)
	for row in g.scrollback {
		delete(row, g.allocator)
	}
	delete(g.scrollback)
	delete(g.csi)
	delete(g.osc)
	delete(g.damage)
	g^ = {}
}

cols :: proc(g: ^Grid) -> int {
	return g.cols if g != nil else 0
}

rows :: proc(g: ^Grid) -> int {
	return g.rows if g != nil else 0
}

cursor :: proc(g: ^Grid) -> Cursor {
	return g.cursor if g != nil else {}
}

cell_at :: proc(g: ^Grid, row, col: int) -> Cell {
	if g == nil || row < 0 || col < 0 || row >= g.rows || col >= g.cols {
		return Cell{ch = ' ', fg = COLOR_DEFAULT, bg = COLOR_DEFAULT}
	}
	return normalize_cell(g.cells[row * g.cols + col])
}

// Absolute line count: scrollback + live viewport.
history_lines :: proc(g: ^Grid) -> int {
	if g == nil {
		return 0
	}
	return len(g.scrollback) + g.rows
}

max_display_offset :: proc(g: ^Grid) -> int {
	if g == nil {
		return 0
	}
	return len(g.scrollback)
}

display_offset :: proc(g: ^Grid) -> int {
	return g.view_offset if g != nil else 0
}

// Absolute row for viewport row `view_row` under the current view_offset.
abs_row_for_view :: proc(g: ^Grid, view_row: int) -> int {
	if g == nil {
		return 0
	}
	base := history_lines(g) - g.rows - g.view_offset
	return base + view_row
}

// Cell at an absolute history row (0 = oldest).
cell_at_abs :: proc(g: ^Grid, abs_row, col: int) -> Cell {
	if g == nil || col < 0 || col >= g.cols {
		return Cell{ch = ' ', fg = COLOR_DEFAULT, bg = COLOR_DEFAULT}
	}
	sb := len(g.scrollback)
	if abs_row < 0 {
		return Cell{ch = ' ', fg = COLOR_DEFAULT, bg = COLOR_DEFAULT}
	}
	if abs_row < sb {
		row := g.scrollback[abs_row]
		if col >= len(row) {
			return Cell{ch = ' ', fg = COLOR_DEFAULT, bg = COLOR_DEFAULT}
		}
		return normalize_cell(row[col])
	}
	return cell_at(g, abs_row - sb, col)
}

// Unwritten cells and Wide spacers: ch==0. Spacers keep pen colours; blank cells use theme defaults
// (never palette 0 / black — that is what a zeroed Cell looks like after slice.zero).
@(private)
normalize_cell :: proc(c: Cell) -> Cell {
	if c.ch != 0 {
		return c
	}
	if .Spacer in c.attr {
		return c
	}
	out := c
	out.ch = ' '
	// Legacy zeroed cells (fg/bg == 0) and EMPTY_CELL both become theme defaults.
	if out.fg == 0 || out.fg == COLOR_DEFAULT {
		out.fg = COLOR_DEFAULT
	}
	if out.bg == 0 || out.bg == COLOR_DEFAULT {
		out.bg = COLOR_DEFAULT
	}
	return out
}

// Cell for a painted viewport row (applies display_offset into scrollback).
cell_display :: proc(g: ^Grid, view_row, col: int) -> Cell {
	return cell_at_abs(g, abs_row_for_view(g, view_row), col)
}

// Enter Normal: vi cursor on the live shell cursor; view pinned to the bottom.
begin_normal :: proc(g: ^Grid) {
	if g == nil {
		return
	}
	g.normal = true
	g.view_offset = 0
	g.vi = {
		row = len(g.scrollback) + g.cursor.row,
		col = g.cursor.col,
		visible = true,
	}
	clamp_vi(g)
}

// Leave Normal: snap view to the live prompt.
end_normal :: proc(g: ^Grid) {
	if g == nil {
		return
	}
	g.normal = false
	g.view_offset = 0
	g.vi = g.cursor
	g.vi.row = len(g.scrollback) + g.cursor.row
}

// Vi cursor mapped into the current viewport, or false when scrolled off-screen.
vi_viewport :: proc(g: ^Grid) -> (row, col: int, ok: bool) {
	if g == nil || !g.normal {
		return 0, 0, false
	}
	view_row := g.vi.row - abs_row_for_view(g, 0)
	if view_row < 0 || view_row >= g.rows {
		return 0, 0, false
	}
	return view_row, g.vi.col, true
}

Normal_Motion :: enum {
	Up,
	Down,
	Left,
	Right,
	Line_Start,
	Line_End,
	First_Line,
	Last_Line,
	Page_Up,
	Page_Down,
}

// Apply one Normal-mode motion on the history grid; returns true when the view or vi moved.
normal_motion :: proc(g: ^Grid, motion: Normal_Motion, count := 1, scrolloff := 0) -> bool {
	if g == nil || !g.normal {
		return false
	}
	before_row, before_col, before_off := g.vi.row, g.vi.col, g.view_offset
	n := max(count, 1)
	switch motion {
	case .Up:
		g.vi.row -= n
	case .Down:
		g.vi.row += n
	case .Left:
		g.vi.col -= n
	case .Right:
		g.vi.col += n
	case .Line_Start:
		g.vi.col = 0
	case .Line_End:
		g.vi.col = g.cols - 1
	case .First_Line:
		g.vi.row = 0
		g.vi.col = 0
	case .Last_Line:
		g.vi.row = history_lines(g) - 1
		g.vi.col = 0
	case .Page_Up:
		g.vi.row -= n * max(g.rows - 1, 1)
	case .Page_Down:
		g.vi.row += n * max(g.rows - 1, 1)
	}
	clamp_vi(g)
	apply_scrolloff(g, scrolloff)
	return before_row != g.vi.row || before_col != g.vi.col || before_off != g.view_offset
}

// Scroll the viewport while keeping the vi cursor fixed on screen (ctrl+u/d style).
scroll_normal_view :: proc(g: ^Grid, lines: int, scrolloff := 0) -> bool {
	if g == nil || !g.normal || lines == 0 {
		return false
	}
	before := g.view_offset
	// Positive lines look further up into history (match Alacritty Delta sign).
	g.view_offset = math.clamp(g.view_offset + lines, 0, max_display_offset(g))
	g.vi.row = math.clamp(g.vi.row - (g.view_offset - before), 0, history_lines(g) - 1)
	apply_scrolloff(g, scrolloff)
	return g.view_offset != before
}

@(private)
clamp_vi :: proc(g: ^Grid) {
	g.vi.row = math.clamp(g.vi.row, 0, max(history_lines(g) - 1, 0))
	g.vi.col = math.clamp(g.vi.col, 0, max(g.cols - 1, 0))
	g.vi.visible = true
}

@(private)
apply_scrolloff :: proc(g: ^Grid, scrolloff: int) {
	if g.rows <= 0 {
		return
	}
	max_off := min(scrolloff, max(g.rows - 1, 0) / 2)
	view_row := g.vi.row - abs_row_for_view(g, 0)
	if view_row < max_off {
		delta := max_off - view_row
		g.view_offset = math.clamp(g.view_offset + delta, 0, max_display_offset(g))
	} else if view_row > g.rows - 1 - max_off {
		delta := view_row - (g.rows - 1 - max_off)
		g.view_offset = math.clamp(g.view_offset - delta, 0, max_display_offset(g))
	}
}

// Plain text for a painted viewport row (respects view_offset / scrollback).
line_plain :: proc(g: ^Grid, row: int, allocator := context.allocator) -> string {
	if g == nil || row < 0 || row >= g.rows {
		return ""
	}
	return line_plain_abs(g, abs_row_for_view(g, row), allocator)
}

// Plain text for an absolute history row (0 = oldest scrollback line).
line_plain_abs :: proc(g: ^Grid, abs_row: int, allocator := context.allocator) -> string {
	if g == nil || abs_row < 0 || abs_row >= history_lines(g) {
		return ""
	}
	b := strings.builder_make(allocator)
	end := g.cols
	for end > 0 {
		ch := cell_at_abs(g, abs_row, end - 1).ch
		if ch != ' ' && ch != 0 {
			break
		}
		end -= 1
	}
	for col in 0 ..< end {
		cell := cell_at_abs(g, abs_row, col)
		if .Spacer in cell.attr {
			continue
		}
		ch := cell.ch if cell.ch != 0 else ' '
		strings.write_rune(&b, ch)
	}
	return strings.to_string(b)
}

damaged :: proc(g: ^Grid) -> bool {
	if g == nil {
		return false
	}
	for d in g.damage {
		if d {
			return true
		}
	}
	return false
}

take_damage :: proc(g: ^Grid, out: ^[dynamic]int) {
	clear(out)
	if g == nil {
		return
	}
	for d, i in g.damage {
		if d {
			append(out, i)
			g.damage[i] = false
		}
	}
}

clear_damage :: proc(g: ^Grid) {
	if g == nil {
		return
	}
	for i in 0 ..< len(g.damage) {
		g.damage[i] = false
	}
}

resize_grid :: proc(g: ^Grid, cols, rows: int) {
	if g == nil {
		return
	}
	nc, nr := max(cols, 1), max(rows, 1)
	if nc == g.cols && nr == g.rows {
		return
	}
	g.cells = resized_cells(g, g.cells, nc, nr)
	if g.alt_active {
		g.primary = resized_cells(g, g.primary, nc, nr)
	}
	g.cols = nc
	g.rows = nr
	g.top = 0
	g.bottom = nr - 1
	g.cursor.row = math.clamp(g.cursor.row, 0, nr - 1)
	g.cursor.col = math.clamp(g.cursor.col, 0, nc - 1)
	clear(&g.damage)
	for _ in 0 ..< nr {
		append(&g.damage, false)
	}
	mark_all_damaged(g)
}

// `cells` (current size) copied into a new nc x nr screen; frees the old one.
@(private)
resized_cells :: proc(g: ^Grid, cells: []Cell, nc, nr: int) -> []Cell {
	next := make([]Cell, nc * nr, g.allocator)
	for &cell in next {
		cell = EMPTY_CELL
	}
	for r in 0 ..< min(g.rows, nr) {
		for c in 0 ..< min(g.cols, nc) {
			next[r * nc + c] = cells[r * g.cols + c]
		}
	}
	delete(cells, g.allocator)
	return next
}

@(private)
utf8_seq_len :: proc(b: u8) -> int {
	switch {
	case b < 0x80:
		return 1
	case b < 0xc0:
		return 1 // stray continuation
	case b < 0xe0:
		return 2
	case b < 0xf0:
		return 3
	case b < 0xf8:
		return 4
	}
	return 1
}

// Parse VT bytes into the grid. Chunk-safe. Decodable UTF-8 (icons, CJK) land as one cell.
feed :: proc(g: ^Grid, bytes: []u8) {
	if g == nil || len(bytes) == 0 {
		return
	}
	defer {
		g.view_offset = min(g.view_offset, max_display_offset(g))
		if g.normal {
			clamp_vi(g)
		}
	}
	i := 0
	for i < len(bytes) {
		if g.state != .Ground {
			feed_byte(g, bytes[i])
			i += 1
			continue
		}
		if g.utf8_n > 0 {
			g.utf8_pending[g.utf8_n] = bytes[i]
			g.utf8_n += 1
			i += 1
			need := utf8_seq_len(g.utf8_pending[0])
			if g.utf8_n < need {
				continue
			}
			r, size := utf8.decode_rune(g.utf8_pending[:g.utf8_n])
			if r != utf8.RUNE_ERROR {
				put_rune(g, r)
			} else if size > 0 {
				// Invalid lead — drop one byte and retry remaining pending.
				copy(g.utf8_pending[:], g.utf8_pending[1:g.utf8_n])
				g.utf8_n -= 1
				continue
			}
			g.utf8_n = 0
			continue
		}
		ch := bytes[i]
		switch ch {
		case 0x1b, 0x08, 0x09, '\n', 0x0b, 0x0c, '\r', 0x07:
			feed_byte(g, ch)
			i += 1
		case:
			if ch < 0x20 || ch == 0x7f {
				i += 1
				continue
			}
			need := utf8_seq_len(ch)
			remain := len(bytes) - i
			if need > 1 && remain < need {
				copy(g.utf8_pending[:], bytes[i:i + remain])
				g.utf8_n = remain
				return
			}
			r, size := utf8.decode_rune(bytes[i:])
			if r == utf8.RUNE_ERROR {
				i += 1
				continue
			}
			put_rune(g, r)
			i += size
		}
	}
}

@(private)
feed_byte :: proc(g: ^Grid, ch: u8) {
	switch g.state {
	case .Ground:
		g.utf8_n = 0
		switch ch {
		case 0x1b:
			g.state = .Escape
		case 0x08: // BS
			move_col(g, -1)
		case 0x09: // HT
			tab(g)
		case '\n', 0x0b, 0x0c:
			index(g)
		case '\r':
			g.cursor.col = 0
			damage_row(g, g.cursor.row)
		case 0x07: // BEL
		case:
			if ch >= 0x20 && ch != 0x7f {
				put_rune(g, rune(ch))
			}
		}
	case .Escape:
		switch ch {
		case '[':
			clear(&g.csi)
			g.state = .Csi
		case ']':
			clear(&g.osc)
			g.state = .Osc
		case '7':
			g.saved = g.cursor
			g.state = .Ground
		case '8':
			g.cursor = g.saved
			clamp_cursor(g)
			damage_row(g, g.cursor.row)
			g.state = .Ground
		case 'D':
			index(g)
			g.state = .Ground
		case 'M':
			reverse_index(g)
			g.state = .Ground
		case 'E':
			g.cursor.col = 0
			index(g)
			g.state = .Ground
		case '=', '>':
			// DECKPAM / DECKPNM — consume, do not print.
			g.state = .Ground
		case '(', ')', '*', '+':
			// Charset designate ESC ( C — wait one more final byte.
			g.state = .Escape_Intermediate
		case '%':
			g.state = .Escape_Intermediate
		case 'P', 'X', '^', '_':
			// DCS / SOS / PM / APC — ignore until ST (ESC \).
			clear(&g.osc)
			g.state = .Osc
			append(&g.osc, ch) // mark; bytes ignored until BEL/ST
		case '\\':
			// Lone ST — ignore.
			g.state = .Ground
		case:
			// Unknown ESC sequence: drop ESC, re-process this byte in Ground
			// (do not leave ESC stranded as a printable cell).
			g.state = .Ground
			feed_byte(g, ch)
			return
		}
	case .Escape_Intermediate:
		// Charset / encoding final — discard.
		g.state = .Ground
	case .Csi:
		if ch >= 0x40 && ch <= 0x7e {
			exec_csi(g, string(g.csi[:]), ch)
			clear(&g.csi)
			g.state = .Ground
		} else {
			append(&g.csi, ch)
		}
	case .Osc:
		switch ch {
		case 0x07:
			clear(&g.osc)
			g.state = .Ground
		case 0x1b:
			g.state = .Osc_St
		case:
			append(&g.osc, ch)
		}
	case .Osc_St:
		clear(&g.osc)
		g.state = .Ground
	}
}

@(private)
exec_csi :: proc(g: ^Grid, body: string, final: u8) {
	priv := false
	secondary := false
	params_s := body
	if len(params_s) > 0 && params_s[0] == '?' {
		priv = true
		params_s = params_s[1:]
	} else if len(params_s) > 0 && (params_s[0] == '>' || params_s[0] == '=') {
		secondary = true
		params_s = params_s[1:]
	}
	params := parse_params(params_s)
	n := param_at(params, 0, 1)
	switch final {
	case 'r':
		// DECSTBM: scroll region, cursor home.
		if !priv {
			top := param_at(params, 0, 1) - 1
			bottom := param_at(params, 1, g.rows) - 1
			if top < bottom && bottom < g.rows {
				g.top, g.bottom = top, bottom
			} else {
				g.top, g.bottom = 0, g.rows - 1
			}
			g.cursor.row, g.cursor.col = 0, 0
		}
	case '@':
		insert_chars(g, n)
	case 'P':
		delete_chars(g, n)
	case 'X':
		erase_range(g, g.cursor.row, g.cursor.col, g.cursor.row, min(g.cursor.col + n, g.cols) - 1)
	case 'L':
		insert_lines(g, n)
	case 'M':
		delete_lines(g, n)
	case 's':
		if !priv {
			g.saved = g.cursor
		}
	case 'u':
		g.cursor = g.saved
		clamp_cursor(g)
		damage_row(g, g.cursor.row)
	case 'n':
		// DSR: 5 = status, 6 = cursor position (shells such as reedline wait for this).
		switch param_at(params, 0, 0) {
		case 5:
			append(&g.reply, ..transmute([]u8)string("\x1b[0n"))
		case 6:
			pos := fmt.tprintf("\x1b[%d;%dR", g.cursor.row + 1, g.cursor.col + 1)
			append(&g.reply, ..transmute([]u8)pos)
		}
	case 'c':
		// Device attributes: a VT220-class terminal.
		if secondary {
			append(&g.reply, ..transmute([]u8)string("\x1b[>1;10;0c"))
		} else if param_at(params, 0, 0) == 0 {
			append(&g.reply, ..transmute([]u8)string("\x1b[?62;22c"))
		}
	case 'A':
		move_row(g, -n)
	case 'B':
		move_row(g, n)
	case 'C':
		move_col(g, n)
	case 'D':
		move_col(g, -n)
	case 'E':
		move_row(g, n)
		g.cursor.col = 0
	case 'F':
		move_row(g, -n)
		g.cursor.col = 0
	case 'G':
		g.cursor.col = math.clamp(param_at(params, 0, 1) - 1, 0, g.cols - 1)
		damage_row(g, g.cursor.row)
	case 'H', 'f':
		row := param_at(params, 0, 1) - 1
		col := param_at(params, 1, 1) - 1
		g.cursor.row = math.clamp(row, 0, g.rows - 1)
		g.cursor.col = math.clamp(col, 0, g.cols - 1)
		damage_row(g, g.cursor.row)
	case 'J':
		erase_display(g, param_at(params, 0, 0))
	case 'K':
		erase_line(g, param_at(params, 0, 0))
	case 'S':
		for _ in 0 ..< n {
			scroll_up(g)
		}
	case 'T':
		for _ in 0 ..< n {
			scroll_down(g)
		}
	case 'd':
		g.cursor.row = math.clamp(param_at(params, 0, 1) - 1, 0, g.rows - 1)
		damage_row(g, g.cursor.row)
	case 'm':
		if !priv {
			apply_sgr(g, params)
		}
	case 'h', 'l':
		if priv {
			for mode in params {
				set_private_mode(g, mode, final == 'h')
			}
		}
	}
}

@(private)
parse_params :: proc(body: string) -> []int {
	if len(body) == 0 {
		return {}
	}
	parts := strings.split(body, ";", context.temp_allocator)
	out := make([]int, len(parts), context.temp_allocator)
	for part, i in parts {
		if len(part) == 0 {
			out[i] = 0
			continue
		}
		n := 0
		for ch in part {
			if ch < '0' || ch > '9' {
				break
			}
			n = n * 10 + int(ch - '0')
		}
		out[i] = n
	}
	return out
}

@(private)
param_at :: proc(params: []int, i, default: int) -> int {
	if i >= len(params) {
		return default
	}
	if params[i] == 0 && default != 0 {
		return default
	}
	return params[i]
}

@(private)
apply_sgr :: proc(g: ^Grid, params: []int) {
	if len(params) == 0 {
		reset_pen(g)
		return
	}
	i := 0
	for i < len(params) {
		p := params[i]
		switch p {
		case 0:
			reset_pen(g)
		case 1:
			g.pen_attr += {.Bold}
		case 4:
			g.pen_attr += {.Underline}
		case 7:
			g.pen_attr += {.Inverse}
		case 22:
			g.pen_attr -= {.Bold}
		case 24:
			g.pen_attr -= {.Underline}
		case 27:
			g.pen_attr -= {.Inverse}
		case 30 ..= 37:
			g.pen_fg = Color(p - 30)
		case 39:
			g.pen_fg = COLOR_DEFAULT
		case 40 ..= 47:
			g.pen_bg = Color(p - 40)
		case 49:
			g.pen_bg = COLOR_DEFAULT
		case 90 ..= 97:
			g.pen_fg = Color(p - 90 + 8)
		case 100 ..= 107:
			g.pen_bg = Color(p - 100 + 8)
		case 38, 48:
			// 38/48 ; 5 ; n  (256-colour palette) or 38/48 ; 2 ; r ; g ; b (truecolour), stored as is.
			is_fg := p == 38
			if i + 2 < len(params) && params[i + 1] == 5 {
				c := Color(u32(math.clamp(params[i + 2], 0, 255)))
				if is_fg {
					g.pen_fg = c
				} else {
					g.pen_bg = c
				}
				i += 2
			} else if i + 4 < len(params) && params[i + 1] == 2 {
				c := rgb_color(params[i + 2], params[i + 3], params[i + 4])
				if is_fg {
					g.pen_fg = c
				} else {
					g.pen_bg = c
				}
				i += 4
			}
		}
		i += 1
	}
}

@(private)
reset_pen :: proc(g: ^Grid) {
	g.pen_fg = COLOR_DEFAULT
	g.pen_bg = COLOR_DEFAULT
	g.pen_attr = {}
}

// Terminal cell width: 0 = combining/ignored, 1 = normal, 2 = East-Asian / emoji wide.
rune_cell_width :: proc(r: rune) -> int {
	if r == 0 || r == utf8.RUNE_ERROR {
		return 0
	}
	if r < 0x20 || r == 0x7f {
		return 0
	}
	if r < 0x7f {
		return 1
	}
	// Combining marks / zero-width.
	switch {
	case r >= 0x0300 && r <= 0x036F,
	     r >= 0x1AB0 && r <= 0x1AFF,
	     r >= 0x1DC0 && r <= 0x1DFF,
	     r >= 0x20D0 && r <= 0x20FF,
	     r >= 0xFE00 && r <= 0xFE0F,
	     r >= 0xFE20 && r <= 0xFE2F,
	     r == 0x200B,
	     r == 0x200C,
	     r == 0x200D,
	     r == 0x2060,
	     r == 0xFEFF:
		return 0
	}
	// Wide: CJK, fullwidth forms, emoji blocks commonly used in prompts.
	switch {
	case r >= 0x1100 && r <= 0x115F,
	     r >= 0x2329 && r <= 0x232A,
	     r >= 0x2E80 && r <= 0xA4CF,
	     r >= 0xAC00 && r <= 0xD7A3,
	     r >= 0xF900 && r <= 0xFAFF,
	     r >= 0xFE10 && r <= 0xFE19,
	     r >= 0xFE30 && r <= 0xFE6F,
	     r >= 0xFF00 && r <= 0xFF60,
	     r >= 0xFFE0 && r <= 0xFFE6,
	     r >= 0x1F300 && r <= 0x1FAFF,
	     r >= 0x20000 && r <= 0x3FFFD:
		return 2
	}
	return 1
}

@(private)
put_rune :: proc(g: ^Grid, r: rune) {
	width := rune_cell_width(r)
	if width == 0 {
		return
	}
	if g.cursor.col >= g.cols {
		if g.wrap {
			g.cursor.col = 0
			index(g)
		} else {
			g.cursor.col = g.cols - 1
		}
	}
	attr := g.pen_attr
	if width == 2 {
		attr += {.Wide}
	}
	idx := g.cursor.row * g.cols + g.cursor.col
	g.cells[idx] = Cell{ch = r, fg = g.pen_fg, bg = g.pen_bg, attr = attr}
	damage_row(g, g.cursor.row)
	g.cursor.col += 1
	if width == 2 && g.cursor.col < g.cols {
		sidx := g.cursor.row * g.cols + g.cursor.col
		g.cells[sidx] = Cell {
			ch   = 0,
			fg   = g.pen_fg,
			bg   = g.pen_bg,
			attr = g.pen_attr + {.Spacer},
		}
		g.cursor.col += 1
	} else if width == 2 {
		// No room for spacer: stay on last column (soft clip).
	}
}

@(private)
index :: proc(g: ^Grid) {
	if g.cursor.row == g.bottom {
		scroll_up(g)
		return
	}
	if g.cursor.row + 1 < g.rows {
		g.cursor.row += 1
		damage_row(g, g.cursor.row)
	}
}

@(private)
reverse_index :: proc(g: ^Grid) {
	if g.cursor.row == g.top {
		scroll_down(g)
		return
	}
	if g.cursor.row > 0 {
		g.cursor.row -= 1
		damage_row(g, g.cursor.row)
	}
}

@(private)
scroll_up :: proc(g: ^Grid) {
	if g.top != 0 || g.bottom != g.rows - 1 || g.alt_active {
		// Inside a scroll region (or the alternate screen) lines leave without scrollback.
		shift_region_up(g, g.top, g.bottom, 1)
		return
	}
	if g.scroll_max > 0 {
		saved := make([]Cell, g.cols, g.allocator)
		copy(saved, g.cells[:g.cols])
		append(&g.scrollback, saved)
		for len(g.scrollback) > g.scroll_max {
			oldest := pop_front(&g.scrollback)
			delete(oldest, g.allocator)
		}
	}
	copy(g.cells, g.cells[g.cols:])
	for i in (g.rows - 1) * g.cols ..< g.rows * g.cols {
		g.cells[i] = {}
	}
	mark_all_damaged(g)
}

@(private)
scroll_down :: proc(g: ^Grid) {
	shift_region_down(g, g.top, g.bottom, 1)
}

// Moves rows (top, bottom] up by `n` inside [top, bottom]; blank rows enter at the bottom.
@(private)
shift_region_up :: proc(g: ^Grid, top, bottom, n: int) {
	n := n
	n = min(n, bottom - top + 1)
	if n <= 0 {
		return
	}
	copy(g.cells[top * g.cols:(bottom + 1 - n) * g.cols], g.cells[(top + n) * g.cols:(bottom + 1) * g.cols])
	for i in (bottom + 1 - n) * g.cols ..< (bottom + 1) * g.cols {
		g.cells[i] = {}
	}
	mark_all_damaged(g)
}

// Moves rows [top, bottom) down by `n` inside [top, bottom]; blank rows enter at the top.
@(private)
shift_region_down :: proc(g: ^Grid, top, bottom, n: int) {
	n := n
	n = min(n, bottom - top + 1)
	if n <= 0 {
		return
	}
	copy(g.cells[(top + n) * g.cols:(bottom + 1) * g.cols], g.cells[top * g.cols:(bottom + 1 - n) * g.cols])
	for i in top * g.cols ..< (top + n) * g.cols {
		g.cells[i] = {}
	}
	mark_all_damaged(g)
}

// IL / DL: insert or delete lines at the cursor row, inside the scroll region.
@(private)
insert_lines :: proc(g: ^Grid, n: int) {
	if g.cursor.row < g.top || g.cursor.row > g.bottom {
		return
	}
	shift_region_down(g, g.cursor.row, g.bottom, n)
	g.cursor.col = 0
}

@(private)
delete_lines :: proc(g: ^Grid, n: int) {
	if g.cursor.row < g.top || g.cursor.row > g.bottom {
		return
	}
	shift_region_up(g, g.cursor.row, g.bottom, n)
	g.cursor.col = 0
}

// ICH / DCH: insert blanks at, or delete characters from, the cursor; the rest of the line shifts.
@(private)
insert_chars :: proc(g: ^Grid, n: int) {
	row := g.cells[g.cursor.row * g.cols:(g.cursor.row + 1) * g.cols]
	col := min(g.cursor.col, g.cols - 1)
	n := n
	n = min(n, g.cols - col)
	copy(row[col + n:], row[col:g.cols - n])
	for i in col ..< col + n {
		row[i] = {}
	}
	damage_row(g, g.cursor.row)
}

@(private)
delete_chars :: proc(g: ^Grid, n: int) {
	row := g.cells[g.cursor.row * g.cols:(g.cursor.row + 1) * g.cols]
	col := min(g.cursor.col, g.cols - 1)
	n := n
	n = min(n, g.cols - col)
	copy(row[col:], row[col + n:])
	for i in g.cols - n ..< g.cols {
		row[i] = {}
	}
	damage_row(g, g.cursor.row)
}

// DEC private modes the editor acts on.
@(private)
set_private_mode :: proc(g: ^Grid, mode: int, on: bool) {
	switch mode {
	case 1:
		g.app_cursor = on
	case 7:
		g.wrap = on
	case 25:
		g.cursor.visible = on
	case 47, 1047, 1049:
		if on == g.alt_active {
			return
		}
		if on {
			if mode == 1049 {
				g.alt_saved = g.cursor
			}
			g.primary = g.cells
			g.cells = make([]Cell, g.cols * g.rows, g.allocator)
			g.alt_active = true
		} else {
			delete(g.cells, g.allocator)
			g.cells = g.primary
			g.primary = nil
			g.alt_active = false
			if mode == 1049 {
				g.cursor = g.alt_saved
				clamp_cursor(g)
			}
		}
		g.top, g.bottom = 0, g.rows - 1
		mark_all_damaged(g)
	case 2004:
		g.bracketed_paste = on
	}
}

// Takes the bytes the terminal must send back to the program.
take_reply :: proc(g: ^Grid, allocator := context.allocator) -> string {
	if len(g.reply) == 0 {
		return ""
	}
	text := strings.clone(string(g.reply[:]), allocator)
	clear(&g.reply)
	return text
}

@(private)
erase_display :: proc(g: ^Grid, mode: int) {
	switch mode {
	case 0:
		erase_range(g, g.cursor.row, g.cursor.col, g.rows - 1, g.cols - 1)
	case 1:
		erase_range(g, 0, 0, g.cursor.row, g.cursor.col)
	case 2, 3:
		clear_viewport(g)
		if mode == 3 {
			for row in g.scrollback {
				delete(row, g.allocator)
			}
			clear(&g.scrollback)
		}
	}
	mark_all_damaged(g)
}

@(private)
erase_line :: proc(g: ^Grid, mode: int) {
	switch mode {
	case 0:
		erase_range(g, g.cursor.row, g.cursor.col, g.cursor.row, g.cols - 1)
	case 1:
		erase_range(g, g.cursor.row, 0, g.cursor.row, g.cursor.col)
	case 2:
		erase_range(g, g.cursor.row, 0, g.cursor.row, g.cols - 1)
	}
	damage_row(g, g.cursor.row)
}

@(private)
erase_range :: proc(g: ^Grid, r0, c0, r1, c1: int) {
	for r in r0 ..= r1 {
		start := 0 if r > r0 else c0
		end := g.cols - 1 if r < r1 else c1
		for c in start ..= end {
			g.cells[r * g.cols + c] = EMPTY_CELL
		}
		damage_row(g, r)
	}
}

@(private)
clear_viewport :: proc(g: ^Grid) {
	for &cell in g.cells {
		cell = EMPTY_CELL
	}
}

@(private)
move_row :: proc(g: ^Grid, delta: int) {
	g.cursor.row = math.clamp(g.cursor.row + delta, 0, g.rows - 1)
	damage_row(g, g.cursor.row)
}

@(private)
move_col :: proc(g: ^Grid, delta: int) {
	g.cursor.col = math.clamp(g.cursor.col + delta, 0, g.cols - 1)
	damage_row(g, g.cursor.row)
}

@(private)
tab :: proc(g: ^Grid) {
	next := ((g.cursor.col / 8) + 1) * 8
	if next >= g.cols {
		next = g.cols - 1
	}
	g.cursor.col = next
	damage_row(g, g.cursor.row)
}

@(private)
clamp_cursor :: proc(g: ^Grid) {
	g.cursor.row = math.clamp(g.cursor.row, 0, g.rows - 1)
	g.cursor.col = math.clamp(g.cursor.col, 0, g.cols - 1)
}

@(private)
damage_row :: proc(g: ^Grid, row: int) {
	if row >= 0 && row < len(g.damage) {
		g.damage[row] = true
	}
}

@(private)
mark_all_damaged :: proc(g: ^Grid) {
	for i in 0 ..< len(g.damage) {
		g.damage[i] = true
	}
}

@(private)
pop_front :: proc(rows: ^[dynamic][]Cell) -> []Cell {
	if len(rows) == 0 {
		return nil
	}
	first := rows[0]
	ordered_remove(rows, 0)
	return first
}
