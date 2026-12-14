package editor

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:input"
import "libs:model"

Mode :: enum {
	Normal,
	Insert,
	Visual,
}

// Wanted column after `$`: vertical moves stay at end of line.
END_OF_LINE :: max(int)

// A key the next character (text input) completes: `f x`, `r x`, `m x`, `/ query <enter>`, …
Pending_Kind :: enum {
	None,
	Find_Forward,
	Find_Backward,
	Till_Forward,
	Till_Backward,
	Replace_Char,
	Visual_Replace_Char,
	Set_Mark,
	Goto_Mark,
	Goto_Mark_Line,
	Search_Forward,
	Search_Backward,
	Macro_Register,
	// `"`: the register name for the next yank, delete or put.
	Register_Name,
	// `:` command line being typed (text in `search_input`).
	Ex_Command,
	// One-line titled prompt (label in `Editor.line_prompt_label`; text in `search_input`).
	Line_Prompt,
	Inner_Object,
	Around_Object,
}

// An operator waiting for its motion (`d`, `c`, `y`, `gq`).
Operator :: enum {
	None,
	Delete,
	Change,
	Yank,
	Format,
	// `gu`, `gU`, `g~` over a motion or text object.
	Lowercase,
	Uppercase,
	Toggle_Case,
}

// What the last motion covered, so a pending operator knows its range.
Motion_Kind :: enum {
	None,
	// `[from, to)`
	Exclusive,
	// `[from, to]`
	Inclusive,
	// Whole lines from the one holding `from` to the one holding `to`.
	Linewise,
	// Exclusive, with Vim's `w` end-of-line special case.
	Word_Forward,
	// A characterwise text object: exactly `[from, to)`, with none of the line-edge adjustments
	// the motions get, so an operator acts on the same bytes Visual mode would select.
	Object,
	// The motion did not move (e.g. `f` found nothing); a pending operator is dropped.
	Failed,
}

Vim :: struct {
	mode:               Mode,
	// Sticky column restored by vertical motions.
	want_col:           int,
	// Visual selection anchor; the cursor is the other end.
	anchor:             int,
	// Incomplete multi-key chord (leader maps, `g g`, …).
	pending:            [MAX_CHORD_SEQ]input.Chord,
	pending_count:      int,
	// Exact short chord waiting while a longer binding still matches (`]` vs `] q`).
	ambiguous_command:  string,
	pending_started_ms: u64,
	// Monotonic ms clock for ambiguous/idle timeouts (advanced each frame / by Plays).
	clock_ms:           u64,
	// The key that just entered Insert mode; its matching text input is dropped.
	suppress_text:      rune,
	// Unnamed register (owned) and whether it holds whole lines.
	yank:               string,
	yank_kind:          Register_Kind,
	// A block `I` / `A` / `c` waiting for Escape to repeat its text on every row (vim_block.odin).
	block_insert:       Block_Insert,
	// Marks (`ma`, `'a`) are not stored here: each one lives in the Buffer that holds it
	// (`buffer.Mark`), so it follows edits and disappears with its Buffer. See vim_ops.odin.
	// What the next typed character completes.
	pending_kind:       Pending_Kind,
	// Operator waiting for a motion, and the cursor it started from.
	operator:           Operator,
	op_origin:          int,
	// Result of the last motion command.
	motion:             Motion_Kind,
	motion_target:      int,
	// Last `f`/`F`/`t`/`T`, for `;` and `,`.
	last_find_char:     rune,
	last_find_forward:  bool,
	last_find_till:     bool,
	// Last search (owned) and its direction, for `n` and `N`.
	search_query:       string,
	search_forward:     bool,
	// Query being typed after `/` or `?`.
	search_input:       [dynamic]u8,
	// Visual flavours; the mode stays `.Visual`.
	visual_linewise:    bool,
	visual_block:       bool,
	// Insert mode overwrites instead of inserting (`R`).
	replace_mode:       bool,
	// `:` line Tab completion: the typed prefix (owned), the completion shown, and its index.
	ex_complete_base:   string,
	ex_complete_shown:  string,
	ex_complete_index:  int,
	// The last Visual selection, for `gv` (recorded after each key while Visual).
	last_visual:        Last_Visual,
	// Count being typed (`3` of `3j`); 0 when none.
	count:              int,
	// Count typed before a pending operator (`2` of `2dw`).
	op_count:           int,
	// Lines a doubled operator (`3dd`) covers while it runs.
	line_count:         int,
	// Count for the text object whose `p`/`s`/`t` is awaited (`d2ap`, `2dap`, `v2as`).
	object_count:       int,
}

@(private)
vim_destroy :: proc(e: ^Editor) {
	delete(e.vim.yank)
	block_insert_reset(e)
	delete(e.vim.search_query)
	delete(e.vim.ex_complete_base)
	delete(e.vim.ex_complete_shown)
	delete(e.vim.search_input)
	e.vim.yank = ""
	e.vim.search_query = ""
	e.vim.search_input = nil
}

// Label for the statusline while Vim awaits a character, search query, or multi-key chord.
// False when idle.
vim_pending_prompt :: proc(e: ^Editor) -> (prompt: string, ok: bool) {
	switch e.vim.pending_kind {
	case .None:
		if e.vim.pending_count > 0 {
			return chord_sequence_prompt(e.vim.pending[:e.vim.pending_count]), true
		}
		if e.vim.count > 0 && e.vim.operator == .None {
			return fmt.tprintf("%d", e.vim.count), true
		}
		if e.vim.operator != .None {
			switch e.vim.operator {
			case .Delete:
				return "d", true
			case .Change:
				return "c", true
			case .Yank:
				return "y", true
			case .Format:
				return "=", true
			case .Lowercase:
				return "gu", true
			case .Uppercase:
				return "gU", true
			case .Toggle_Case:
				return "g~", true
			case .None:
			}
		}
		return "", false
	case .Find_Forward:
		return "f", true
	case .Find_Backward:
		return "F", true
	case .Till_Forward:
		return "t", true
	case .Till_Backward:
		return "T", true
	case .Replace_Char, .Visual_Replace_Char:
		return "r", true
	case .Set_Mark:
		return "m", true
	case .Goto_Mark:
		return "`", true
	case .Goto_Mark_Line:
		return "'", true
	case .Search_Forward:
		return strings.concatenate({"/", string(e.vim.search_input[:])}, context.temp_allocator), true
	case .Search_Backward:
		return strings.concatenate({"?", string(e.vim.search_input[:])}, context.temp_allocator), true
	case .Macro_Register:
		return "q", true
	case .Register_Name:
		return "\"", true
	case .Ex_Command:
		return strings.concatenate({":", string(e.vim.search_input[:])}, context.temp_allocator), true
	case .Line_Prompt:
		return strings.concatenate({e.line_prompt_label, string(e.vim.search_input[:])}, context.temp_allocator), true
	case .Inner_Object:
		return "i", true
	case .Around_Object:
		return "a", true
	}
	return "", false
}

@(private)
chord_sequence_prompt :: proc(keys: []input.Chord) -> string {
	parts := make([dynamic]string, 0, len(keys), context.temp_allocator)
	for chord in keys {
		append(&parts, chord_prompt_token(chord))
	}
	return strings.join(parts[:], " ", context.temp_allocator)
}

@(private)
chord_prompt_token :: proc(chord: input.Chord) -> string {
	key := chord.key
	name: string
	switch key {
	case ' ':
		name = "SPC"
	case input.KEY_ESCAPE:
		name = "ESC"
	case input.KEY_ENTER:
		name = "RET"
	case input.KEY_TAB:
		name = "TAB"
	case input.KEY_BACKSPACE:
		name = "BS"
	case:
		if key >= 'a' && key <= 'z' {
			if .Shift in chord.mods {
				name = strings.clone_from_bytes({u8(key - 'a' + 'A')}, context.temp_allocator)
			} else {
				name = strings.clone_from_bytes({u8(key)}, context.temp_allocator)
			}
		} else if key >= 0x20 && key <= 0x7e {
			name = strings.clone_from_bytes({u8(key)}, context.temp_allocator)
		} else {
			name = "?"
		}
	}
	if .Ctrl in chord.mods {
		return strings.concatenate({"C-", name}, context.temp_allocator)
	}
	if .Alt in chord.mods {
		return strings.concatenate({"M-", name}, context.temp_allocator)
	}
	return name
}

handle_text :: proc(e: ^Editor, b: ^buffer.Buffer, text: string) {
	suppressed := e.vim.suppress_text
	e.vim.suppress_text = 0
	if suppressed != 0 && len(text) == 1 && rune(text[0]) == suppressed {
		return
	}
	if e.vim.pending_kind != .None {
		pending_text(e, b, text)
		return
	}
	if e.vim.mode != .Insert {
		return
	}
	if e.vim.replace_mode {
		overwrite_text(b, text)
	} else {
		buffer.type_text(b, text)
	}
	// A closer typed at the start of a line moves it to its block's level (indent.odin).
	reindent_electric_closer(e, b, text)
	markdown_table_after_text(e, b, text)
}

// KEY_DOWN for Space/letters is followed by TEXT_INPUT; swallow that echo so it cannot
// append-insert or double-feed the leader sequence. Do NOT suppress while already awaiting a
// character (`f`/`t`/`r`/…): that TEXT_INPUT is the completion, not an echo.
@(private)
suppress_after_chord :: proc(e: ^Editor, chord: input.Chord, was_mode: Mode, was_pending_kind: Pending_Kind) {
	if chord.mods != {} || e.picker.open {
		return
	}
	key := chord.key
	// Still waiting on TEXT for an in-progress pending op: KEY_DOWN printables are ignored.
	if was_pending_kind != .None && e.vim.pending_kind != .None {
		return
	}
	// `a`/`i`/…: the KEY_DOWN that entered Insert must not also type via TEXT_INPUT.
	if was_mode != .Insert && e.vim.mode == .Insert {
		if key >= 0x20 && key <= 0x7e {
			e.vim.suppress_text = key
		}
		return
	}
	if key < 0x20 || key > 0x7e {
		return
	}
	// Entered a pending-kind wait (`f`/`t`/`r`/…) or a Normal/Visual chord/prefix: eat the echo.
	if e.vim.pending_kind != .None || e.vim.mode == .Normal || e.vim.mode == .Visual {
		e.vim.suppress_text = key
	}
}

handle_chord :: proc(e: ^Editor, raw: input.Chord, minor: Minor_Mode) {
	e.vim.suppress_text = 0
	chord := normalize_chord(raw)
	was_mode := e.vim.mode
	was_pending_kind := e.vim.pending_kind
	defer suppress_after_chord(e, chord, was_mode, was_pending_kind)

	// The git status, git view and commit message Buffers own some keys (see git_status.odin).
	if focused := model.focused_buffer(&e.model); focused != nil && git_buffer_key(e, focused, chord) {
		return
	}
	if focused := model.focused_buffer(&e.model); focused != nil && dap_buffer_key(e, focused, chord) {
		return
	}
	if focused := model.focused_buffer(&e.model); focused != nil && dotnet_buffer_key(e, focused, chord) {
		return
	}
	if focused := model.focused_buffer(&e.model); focused != nil && issues_buffer_key(e, focused, chord) {
		return
	}
	if focused := model.focused_buffer(&e.model); focused != nil && db_buffer_key(e, focused, chord) {
		return
	}

	// A read-only ACP section (Plan / Output) has its own cursor, Visual selection and yank.
	if focused := model.focused_buffer(&e.model); focused != nil && acp_section_key(e, focused, chord) {
		return
	}

	if e.vim.pending_kind != .None && !e.picker.open {
		handle_pending_chord(e, chord)
		return
	}

	had_pending := e.vim.pending_count > 0
	if chord.mods == {} && vim_take_count_digit(e, chord.key) {
		return
	}
	if chord.key == input.KEY_ESCAPE && chord.mods == {} {
		e.vim.count = 0
		e.vim.op_count = 0
	}
	if focused := model.focused_buffer(&e.model); focused != nil && e.vim.pending_count == 0 && case_operator_doubled(e, &focused.text, chord) {
		return
	}
	if chord.key == input.KEY_ESCAPE && chord.mods == {} && had_pending {
		clear_pending(e)
		e.vim.operator = .None
		return
	}
	// Overlay-scoped chords claim ahead of Workspace (so ctrl+p is not picker.commands).
	if e.vim.pending_count == 0 {
		if command, ok := autocomplete_binding(e, chord); ok {
			run_command(e, command)
			return
		}
		if command, ok := hover_binding(e, chord); ok {
			run_command(e, command)
			return
		}
		// Normal-mode Tab inside a Markdown table hops cells ahead of `pane.focus-next`.
		if chord.key == input.KEY_TAB && chord.mods == {} && e.vim.mode == .Normal && !e.picker.open {
			if focused := model.focused_buffer(&e.model); focused != nil && markdown_table_apply(e, &focused.text, .Normal_Tab) {
				return
			}
		}
	}
	// Picker owns Escape even when a Global vim binding also claims it.
	if e.picker.open && chord.key == input.KEY_ESCAPE && chord.mods == {} {
		clear_pending(e)
		close_picker(e)
		return
	}

	seq: [MAX_CHORD_SEQ]input.Chord
	n := e.vim.pending_count
	if n >= MAX_CHORD_SEQ {
		clear_pending(e)
		n = 0
	}
	for i in 0 ..< n {
		seq[i] = e.vim.pending[i]
	}
	seq[n] = chord
	n += 1
	keys := seq[:n]
	owner := ""
	if focused := model.focused_buffer(&e.model); focused != nil {
		owner = focused.plugin
	}

	continues := sequence_continues(e.keymap[:], e.vim.mode, minor, keys, owner)
	exact, exact_found := lookup_sequence(e.keymap[:], e.vim.mode, minor, keys, owner)
	if continues {
		e.vim.pending = seq
		e.vim.pending_count = n
		e.vim.pending_started_ms = e.vim.clock_ms
		// Exact short that is also a longer prefix waits for the ambiguous timeout.
		e.vim.ambiguous_command = exact_found ? exact : ""
		return
	}

	command, found := exact, exact_found
	clear_pending(e)
	if !found && had_pending {
		alone := []input.Chord{chord}
		alone_continues := sequence_continues(e.keymap[:], e.vim.mode, minor, alone, owner)
		alone_exact, alone_found := lookup_sequence(e.keymap[:], e.vim.mode, minor, alone, owner)
		if alone_continues {
			e.vim.pending[0] = chord
			e.vim.pending_count = 1
			e.vim.pending_started_ms = e.vim.clock_ms
			e.vim.ambiguous_command = alone_found ? alone_exact : ""
			return
		}
		command, found = alone_exact, alone_found
	}
	if !found {
		return
	}

	had_operator := e.vim.operator != .None
	e.vim.motion = .None
	vim_run_counted(e, command)
	if had_operator {
		if focused := model.focused_buffer(&e.model); focused != nil {
			finish_operator(e, &focused.text)
		}
	}
}

@(private)
clear_pending :: proc(e: ^Editor) {
	e.vim.pending = {}
	e.vim.pending_count = 0
	e.vim.ambiguous_command = ""
	e.vim.pending_started_ms = 0
}

// Matches Rust `DEFAULT_AMBIGUOUS_PREFIX_TIMEOUT_MS` / idle drop for incomplete prefixes.
AMBIGUOUS_PREFIX_MS :: u64(250)
SEQUENCE_IDLE_MS :: u64(1200)

// Advances the key-sequence clock and fires or drops a pending ambiguous/idle prefix.
tick_key_sequence :: proc(e: ^Editor, delta_ms: u64 = 16) {
	e.vim.clock_ms += delta_ms
	if e.vim.pending_count == 0 {
		return
	}
	elapsed := e.vim.clock_ms - e.vim.pending_started_ms
	if e.vim.ambiguous_command != "" {
		if elapsed >= AMBIGUOUS_PREFIX_MS {
			cmd := e.vim.ambiguous_command
			clear_pending(e)
			run_command(e, cmd)
		}
		return
	}
	if elapsed >= SEQUENCE_IDLE_MS {
		clear_pending(e)
	}
}

// Forces any waiting short chord to fire (Plays after a lone `]` / `g` that is also a prefix).
flush_ambiguous_keys :: proc(e: ^Editor) {
	if e.vim.pending_count == 0 {
		return
	}
	if e.vim.ambiguous_command != "" {
		need := AMBIGUOUS_PREFIX_MS + 1
		elapsed := e.vim.clock_ms - e.vim.pending_started_ms
		if elapsed < need {
			e.vim.clock_ms += need - elapsed
		}
		tick_key_sequence(e, 0)
		return
	}
	clear_pending(e)
}

// Drops every half-typed Vim command: chord prefix, operator, awaited character, search query.
@(private)
reset_vim_pending :: proc(e: ^Editor) {
	if e.vim.pending_kind == .Line_Prompt {
		e.line_prompt = .None
		delete(e.line_prompt_label, e.model.allocator)
		e.line_prompt_label = ""
	}
	clear_pending(e)
	e.vim.pending_kind = .None
	e.vim.operator = .None
	e.vim.count = 0
	e.vim.op_count = 0
	e.vim.object_count = 0
	e.registers.selected = 0
	e.vim.motion = .None
	clear(&e.vim.search_input)
}

// Chords while a character is awaited: printable keys wait for their text input; Escape cancels;
// Enter/Backspace edit a search query; anything else cancels.
@(private)
handle_pending_chord :: proc(e: ^Editor, chord: input.Chord) {
	kind := e.vim.pending_kind
	plain := chord.mods == {}
	if plain && chord.key == input.KEY_ESCAPE {
		reset_vim_pending(e)
		return
	}
	if kind == .Search_Forward || kind == .Search_Backward || kind == .Ex_Command || kind == .Line_Prompt {
		if plain && chord.key == input.KEY_ENTER {
			if kind == .Ex_Command {
				ex_commit(e)
			} else if kind == .Line_Prompt {
				line_prompt_commit(e)
			} else {
				commit_search(e)
			}
			return
		}
		if plain && chord.key == input.KEY_BACKSPACE {
			if len(e.vim.search_input) == 0 {
				reset_vim_pending(e)
				return
			}
			pop_last_rune(&e.vim.search_input)
			return
		}
		if kind == .Ex_Command && chord.key == input.KEY_TAB && chord.mods - {.Shift} == {} {
			ex_complete(e, .Shift not_in chord.mods)
			return
		}
		// Ctrl+V / Ctrl+Shift+V paste into the one-line prompt (`:`, `/`, `?`, and the `/` an
		// operator or Visual mode waits on), which stays open so Enter runs what was pasted.
		// Rust needed a separate paste hook per overlay (command line, input prompt); here every
		// prompt is `search_input`, so one branch covers them all.
		// (normalize_chord turns ctrl+shift+v into ctrl+`V`.)
		if (chord.key == 'v' || chord.key == 'V') && chord.mods == {.Ctrl} {
			append(&e.vim.search_input, ..transmute([]u8)prompt_paste_text(e))
			return
		}
	}
	if chord.key >= 0x20 && chord.key <= 0x7e && chord.mods - {.Shift} == {} {
		return
	}
	reset_vim_pending(e)
}

@(private)
pop_last_rune :: proc(bytes: ^[dynamic]u8) {
	for len(bytes) > 0 {
		last := pop(bytes)
		if last & 0xC0 != 0x80 {
			break
		}
	}
}

// True when Visual mode's anchor/cursor belong to `b` (the focused Buffer's text).
// Anchor is a bare byte offset — applying it to another Pane's Buffer paints a ghost selection.
@(private)
visual_owns_buffer :: proc(e: ^Editor, b: ^buffer.Buffer) -> bool {
	if e.vim.mode != .Visual || b == nil {
		return false
	}
	focused := model.focused_buffer(&e.model)
	return focused != nil && b == &focused.text
}

// Byte range [start, end) covered by the Visual selection (inclusive of the cursor character;
// whole lines including the trailing newline in line-wise Visual).
// Block Visual returns the char-wise span from the first to the last corner; the operators use
// block_spans and paint uses `selection_display_cols`, which both follow block_rect.
selection :: proc(e: ^Editor, b: ^buffer.Buffer) -> (start, end: int, ok: bool) {
	if !visual_owns_buffer(e, b) {
		return 0, 0, false
	}
	floor := insert_edit_floor(e)
	lo := max(min(e.vim.anchor, b.cursor), floor)
	hi := max(max(e.vim.anchor, b.cursor), floor)
	if e.vim.visual_linewise {
		start = max(buffer.line_start(b, lo), floor)
		end = buffer.line_end(b, hi)
		if end < buffer.length(b) {
			end += 1
		}
		return start, max(end, floor), true
	}
	return lo, max(buffer.next_char(b, hi), floor), true
}

// Display-column half-open range of the Visual selection on buffer line `row`.
// `line` is that row's text without the trailing newline. Handles char, line, and block Visual.
selection_display_cols :: proc(
	e: ^Editor,
	b: ^buffer.Buffer,
	row: int,
	line: string,
) -> (
	start_col, end_col: int,
	ok: bool,
) {
	if !visual_owns_buffer(e, b) {
		return 0, 0, false
	}
	if e.vim.visual_block {
		return block_selection_display_cols(e, b, row, line)
	}
	sel_start, sel_end, sel_ok := selection(e, b)
	if !sel_ok {
		return 0, 0, false
	}
	line_start := buffer.offset_of_line(b, row)
	if line_start < 0 {
		return 0, 0, false
	}
	line_end := line_start + len(line)
	if sel_end <= line_start || sel_start >= line_end {
		return 0, 0, false
	}
	rel_start := max(sel_start - line_start, 0)
	rel_end := min(sel_end, line_end) - line_start
	if rel_end <= rel_start {
		return 0, 0, false
	}
	start_col = display_col_for_byte(line, rel_start)
	end_col = display_col_for_byte(line, rel_end)
	return start_col, end_col, start_col < end_col
}

@(private)
block_selection_display_cols :: proc(
	e: ^Editor,
	b: ^buffer.Buffer,
	row: int,
	line: string,
) -> (
	start_col, end_col: int,
	ok: bool,
) {
	// The same rectangle the block operators edit (vim_block.odin), clipped to this line.
	rect := block_rect(e, b)
	if row < rect.first_row || row > rect.last_row {
		return 0, 0, false
	}
	start_col = rect.start_col
	end_col = rect.end_col
	line_disp := display_col_for_byte(line, len(line))
	start_col = min(start_col, line_disp)
	end_col = min(end_col, line_disp)
	return start_col, end_col, start_col < end_col
}

@(private)
line_text_no_nl :: proc(b: ^buffer.Buffer, row: int) -> (line: string, ok: bool) {
	start := buffer.offset_of_line(b, row)
	if start < 0 {
		return "", false
	}
	end := buffer.line_end(b, start)
	return buffer.text_slice(b, start, end, context.temp_allocator)
}

@(private)
display_col_for_byte :: proc(line: string, byte_col: int) -> int {
	col := 0
	i := 0
	limit := clamp(byte_col, 0, len(line))
	for i < limit {
		r, size := utf8.decode_rune_in_string(line[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			size = 1
		}
		if i + size > limit {
			break
		}
		col += display_columns_for_rune(r, col, TAB_WIDTH)
		i += size
	}
	return col
}

@(private)
apply :: proc(e: ^Editor, b: ^buffer.Buffer, action: Action) {
	// Terminal Normal: VT scrollback motions before Buffer mirror moves (Rust parity).
	if terminal_try_normal_motion(e, action) {
		return
	}
	switch action {
	case .Move_Left:
		if b.cursor > buffer.line_start(b, b.cursor) {
			motion_to(e, b, buffer.prev_char(b, b.cursor), .Exclusive)
		} else {
			motion_fail(e)
		}
	case .Move_Right:
		limit := buffer.line_end(b, b.cursor)
		if e.vim.mode != .Insert && e.vim.operator == .None {
			limit = last_char(b, b.cursor)
		}
		if b.cursor < limit {
			motion_to(e, b, buffer.next_char(b, b.cursor), .Exclusive)
		} else {
			motion_fail(e)
		}
	case .Move_Up:
		move_vertical(e, b, -1)
	case .Move_Down:
		move_vertical(e, b, 1)
	case .Line_Start:
		motion_to(e, b, buffer.line_start(b, b.cursor), .Exclusive)
	case .Line_First_Non_Blank:
		// Rust implements `^` three times (shell buffer, text buffer, input field; the input
		// copy counts any Unicode whitespace and can land past the line end on an all-blank
		// line). Here one helper, first_non_blank, serves cursor moves, Visual and operators
		// alike: motion_to applies the pending operator, so `d^`/`c^`/`y^` are
		// exclusive ranges between the cursor and the first non-blank in either direction,
		// and an all-blank line lands on its last character like Vim.
		motion_to(e, b, first_non_blank(b, b.cursor), .Exclusive)
	case .Line_End:
		motion_to(e, b, last_char(b, b.cursor), .Inclusive)
		if e.vim.operator == .None {
			e.vim.want_col = END_OF_LINE
		}
	case .Word_Next:
		motion_to(e, b, word_next(b, false), .Word_Forward)
	case .Word_Prev:
		motion_to(e, b, word_prev(b, false), .Exclusive)
	case .Word_End:
		motion_to(e, b, word_end(b, false), .Inclusive)
	case .Buffer_Top:
		motion_to(e, b, first_non_blank(b, 0), .Linewise)
	case .Buffer_Bottom:
		motion_to(e, b, first_non_blank(b, buffer.offset_of_line(b, buffer.line_count(b) - 1)), .Linewise)
	case .Insert_Before:
		// After an operator, `i` starts an inner text object (`diw`, `ci(`).
		if e.vim.operator != .None {
			e.vim.pending_kind = .Inner_Object
			return
		}
		if terminal_enter_insert(e) {
			return
		}
		enter_insert(e, b, b.cursor)
	case .Insert_After:
		if e.vim.operator != .None {
			e.vim.pending_kind = .Around_Object
			return
		}
		if terminal_enter_insert(e) {
			return
		}
		enter_insert(e, b, min(buffer.next_char(b, b.cursor), buffer.line_end(b, b.cursor)))
	case .Insert_Line_Start:
		// `I` in an ACP Buffer is acp.focus-input.
		if focused := model.focused_buffer(&e.model); focused != nil && focused.kind == .Acp {
			acp_focus_input(e)
			return
		}
		if terminal_enter_insert(e) {
			return
		}
		enter_insert(e, b, first_non_blank(b, b.cursor))
	case .Insert_Line_End:
		if terminal_enter_insert(e) {
			return
		}
		enter_insert(e, b, buffer.line_end(b, b.cursor))
	case .Open_Below:
		if terminal_enter_insert(e) {
			return
		}
		indent := open_line_indent(e, b, true)
		enter_insert(e, b, buffer.line_end(b, b.cursor))
		buffer.type_text(b, strings.concatenate({"\n", indent}, context.temp_allocator))
	case .Delete_Char:
		if terminal_blocks_edit(e) {
			return
		}
		if b.cursor < buffer.line_end(b, b.cursor) {
			end := buffer.next_char(b, b.cursor)
			yank_range(e, b, b.cursor, end)
			buffer.delete_range(b, b.cursor, end)
			settle_normal(e, b)
		}
	case .Undo:
		if terminal_blocks_edit(e) {
			return
		}
		buffer.undo(b)
		settle_normal(e, b)
	case .Visual_Enter:
		visual_toggle(e, b, false, false)
	case .Normal_Enter:
		// Escape from Insert keeps linked cursors for the next edit; Escape in Normal clears them.
		was_insert := e.vim.mode == .Insert
		if e.vim.mode != .Insert {
			multicursor_clear(e)
		}
		if e.vim.mode == .Insert {
			// A block `I` / `A` / `c` repeats its text on the other rows inside the same undo
			// group, then the cursor goes to the start of the text, as in Vim.
			landed, replayed := block_insert_finish(e, b)
			buffer.end_group(b)
			if replayed {
				buffer.set_cursor(b, landed)
			} else if b.cursor > buffer.line_start(b, b.cursor) {
				buffer.set_cursor(b, buffer.prev_char(b, b.cursor))
			}
		}
		e.vim.mode = .Normal
		e.vim.replace_mode = false
		e.vim.visual_linewise = false
		e.vim.visual_block = false
		reset_vim_pending(e)
		if terminal_focused(e) {
			terminal_begin_normal(e)
		}
		settle_normal(e, b)
		// Oil: leaving Insert applies create/rename/delete (Rust Escape → apply_directory_edit_queue).
		if was_insert {
			oil_maybe_apply(e, b)
			if focused := model.focused_buffer(&e.model); focused != nil {
				dap_locals_sync_draft_from_buffer(e, focused)
			}
		}
	case .Visual_Delete:
		if terminal_blocks_edit(e) {
			// Terminal mirror is read-only: yank then leave Visual (no delete).
			visual_yank(e, b)
			return
		}
		visual_delete(e, b)
	case .Insert_Backspace:
		if b.cursor > insert_edit_floor(e) {
			buffer.delete_range(b, buffer.prev_char(b, b.cursor), b.cursor)
			markdown_table_apply(e, b, .Format)
		}
	case .Insert_Delete:
		// Forward delete (the Delete key in Insert and Replace). It joins the next line when the
		// cursor is at a line end, like Rust's `delete_forward`. Rust has three copies of this
		// key (multicursor, input field, plain buffer); here one edit serves all three:
		// Multicursor Mode mirrors it at every linked cursor through its edit diff
		// (multicursor_after), and the ACP prompt is guarded by insert_edit_floor.
		if b.cursor >= insert_edit_floor(e) && b.cursor < buffer.length(b) {
			buffer.delete_range(b, b.cursor, buffer.next_char(b, b.cursor))
			markdown_table_apply(e, b, .Format)
		}
	case .Insert_Newline:
		if focused := model.focused_buffer(&e.model); focused != nil && dap_locals_commit_input(e, focused) {
			settle_normal(e, b)
		} else if !markdown_table_apply(e, b, .Insert_Row) {
			insert_newline_indented(e, b)
		}
	case .Insert_Tab:
		if !accept_inline_ghost(e) && !markdown_table_apply(e, b, .Insert_Tab) {
			insert_indent_unit(e, b)
		}
	case .Save:
		save_focused(e)
	case .Picker_Commands:
		open_picker(e, .Commands)
	case .Picker_Buffers:
		open_picker(e, .Buffers)
	case .Picker_Next:
		picker_move(e, 1)
	case .Picker_Prev:
		picker_move(e, -1)
	case .Picker_Select:
		select_picker_row(e)
	case .Picker_Close:
		if e.picker.open {
			close_picker(e)
		} else {
			// Docked popup is sticky (Rust `picker.cancel` with no picker): Escape enters
			// Normal mode and never closes the popup — `popup.toggle` does that.
			apply(e, b, .Normal_Enter)
		}
	case .Popup_Next:
		popup_cycle(e, true)
	case .Popup_Previous:
		popup_cycle(e, false)
	case .Oil_Open_Directory:
		// vim-oil `-`: from a Directory Buffer go up; from a File open its directory with the
		// cursor on the file; anything else lists the Workspace root.
		focused := model.focused_buffer(&e.model)
		switch {
		case focused != nil && focused.kind == .Directory:
			oil_open_parent(e)
		case focused != nil && focused.kind == .File && len(focused.path) > 0:
			oil_open_file_directory(e, focused.path)
		case:
			oil_open_root(e)
		}
	case .Oil_Open_Entry:
		oil_open_entry(e)
	case .Oil_Open_Parent:
		oil_open_parent(e)
	case .Oil_Open_Workspace:
		oil_open_workspace(e)
	case .Oil_Git_Worktree:
		oil_git_worktree_begin(e)
	case .Oil_Toggle_Hidden:
		oil_toggle_hidden(e)
	case .Oil_Cycle_Sort:
		oil_cycle_sort(e)
	case .Oil_Toggle_Trash:
		oil_toggle_trash(e)
	case .Oil_Open_External:
		oil_open_external(e)
	case .Oil_Preview:
		oil_preview(e)
	case .Oil_Open_Vertical_Split:
		oil_open_split(e, .Vertical)
	case .Oil_Open_Horizontal_Split:
		oil_open_split(e, .Horizontal)
	case .Oil_Refresh:
		oil_refresh(e)
	case .Oil_Show_Help:
		oil_show_help(e)
	case .Workspace_Next:
		cycle_project_workspace(e, true)
	case .Workspace_Previous:
		cycle_project_workspace(e, false)
	case .Workspace_Switch:
		open_picker(e, .Workspaces)
	case .Workspace_Close:
		// Frees the Buffer `b` points into when the active Workspace closes: nothing may touch it after.
		close_workspace(e, e.model.window.active_workspace)
	case .Workspace_List_Files:
		open_picker(e, .Files)
	case .Dock_Toggle:
		dock_toggle(e)
	case .Dock_Focus:
		dock_focus(e)
	case .Dock_Leave:
		dock_leave(e)
	case .Dock_Next:
		dock_cycle(e, true)
	case .Dock_Previous:
		dock_cycle(e, false)
	case .Acp_Dock_Focus:
		acp_dock_focus(e)
	case .Acp_Dock_Leave:
		acp_dock_leave(e)
	case .Acp_Dock_Next:
		acp_dock_cycle(e, true)
	case .Acp_Dock_Previous:
		acp_dock_cycle(e, false)
	case .Acp_Subagent_Next:
		acp_subagent_select(e, true)
	case .Acp_Subagent_Previous:
		acp_subagent_select(e, false)
	case .Acp_Subagent_Toggle:
		acp_subagent_toggle(e)
	case .Snippet_Accept,
	     .Snippet_Next,
	     .Snippet_Previous,
	     .Snippet_Cancel,
	     .Multicursor_Add_Next,
	     .Multicursor_Add_Previous,
	     .Multicursor_Select_All,
	     .Multicursor_Clear,
	     .Pane_Split_Horizontal,
	     .Pane_Split_Vertical,
	     .Pane_Close,
	     .Pane_Switch,
	     .Pane_Focus_Next,
	     .Pane_Golden_Ratio_Toggle,
	     .Ui_Ligatures_Toggle,
	     .Ui_Fps_Toggle,
	     .Help_Open,
	     .Compile_Run,
	     .Compile_Rerun,
	     .Rainbow_Parens_Toggle,
	     .Show_Paren_Toggle,
	     .Markdown_Pretty_Toggle,
	     .Undo_Tree_Open,
	     .Image_Zoom_In,
	     .Image_Zoom_Out,
	     .Image_Zoom_Reset,
	     .Image_Toggle_Mode,
	     .Pdf_Open_External,
	     .Pdf_Next_Page,
	     .Pdf_Previous_Page:
		apply_plugin_action(e, b, action)
	case .Vim_Noop ..= .Command_Line:
		apply_vim_action(e, b, action)
	case .Acp_Dock_Toggle ..= .Workspace_Window_Up:
		apply_command_action(e, action)
	case .Autocomplete_Trigger ..= .Db_Tables:
		apply_overlay_action(e, action)
	case .Rex_Attach, .Rex_New:
		apply_command_action(e, action)
	}
}

@(private)
enter_insert :: proc(e: ^Editor, b: ^buffer.Buffer, offset: int) {
	if terminal_focused(e) || rex_terminal_focused(e) {
		terminal_end_normal(e)
	}
	buffer.begin_group(b)
	buffer.set_cursor(b, max(offset, insert_edit_floor(e)))
	e.vim.mode = .Insert
}

// Vim `ge` / `gE`: the end of the previous word.
@(private)
word_end_backward :: proc(b: ^buffer.Buffer, big: bool) -> int {
	i := b.cursor
	if i <= 0 {
		return 0
	}
	start := class_at(b, i, big)
	if start != .Blank {
		for i > 0 && class_at(b, i, big) == start {
			i -= 1
		}
	}
	for i > 0 && class_at(b, i, big) == .Blank {
		i -= 1
	}
	return i
}

// Leaves Visual mode (any flavour) for Normal mode, keeping the cursor where it is.
@(private)
exit_visual :: proc(e: ^Editor, b: ^buffer.Buffer) {
	e.vim.mode = .Normal
	e.vim.visual_linewise = false
	e.vim.visual_block = false
	settle_normal(e, b)
}

// `v`, `V`, `ctrl+v`: enters that flavour of Visual mode, switches flavour, or leaves it when the
// same flavour is already active.
@(private)
visual_toggle :: proc(e: ^Editor, b: ^buffer.Buffer, linewise, block: bool) {
	if e.vim.mode == .Visual {
		if e.vim.visual_linewise == linewise && e.vim.visual_block == block {
			exit_visual(e, b)
			return
		}
	} else {
		e.vim.mode = .Visual
		e.vim.anchor = b.cursor
	}
	e.vim.visual_linewise = linewise
	e.vim.visual_block = block
}

// Overwrites the characters under the cursor with `text` (Replace mode).
@(private)
overwrite_text :: proc(b: ^buffer.Buffer, text: string) {
	for _ in text {
		if b.cursor < buffer.line_end(b, b.cursor) {
			buffer.delete_range(b, b.cursor, buffer.next_char(b, b.cursor))
		}
	}
	buffer.type_text(b, text)
}

// Records where the last motion landed. With an operator pending the cursor stays put and the
// operator consumes the range; otherwise the cursor moves.
@(private)
motion_to :: proc(e: ^Editor, b: ^buffer.Buffer, target: int, kind: Motion_Kind) {
	e.vim.motion = kind
	// ACP prompt lives after the program-owned transcript; motions (and pending operators) stay there.
	e.vim.motion_target = max(target, insert_edit_floor(e))
	if e.vim.operator != .None {
		return
	}
	move_to(e, b, clamp_to_mode(e, b, e.vim.motion_target))
}

@(private)
motion_fail :: proc(e: ^Editor) {
	e.vim.motion = .Failed
}

// Normal and Visual mode keep the cursor on a character; Insert mode may sit at a line end.
// ACP prompt editing never lands in the program-owned transcript (floor).
@(private)
clamp_to_mode :: proc(e: ^Editor, b: ^buffer.Buffer, target: int) -> int {
	floor := insert_edit_floor(e)
	offset := clamp(target, floor, buffer.length(b))
	if e.vim.mode == .Insert {
		return offset
	}
	return max(min(offset, last_char(b, offset)), floor)
}

// Moves to `offset` and remembers its column for later vertical moves.
@(private)
move_to :: proc(e: ^Editor, b: ^buffer.Buffer, offset: int) {
	buffer.set_cursor(b, clamp_to_mode(e, b, offset))
	_, e.vim.want_col = buffer.line_col(b, b.cursor)
}

// Keeps the cursor on a character (never on the line's '\n') and resets the wanted column.
@(private)
settle_normal :: proc(e: ^Editor, b: ^buffer.Buffer) {
	move_to(e, b, min(b.cursor, last_char(b, b.cursor)))
}

// Lowest offset Insert-mode Backspace and Delete may remove. An ACP Buffer is its program-owned
// transcript followed by the typed prompt, so these keys edit only the prompt (Rust keeps the
// prompt in a separate input field for the same reason). Every other Buffer starts at 0.
@(private)
insert_edit_floor :: proc(e: ^Editor) -> int {
	if session := focused_acp_session(e); session != nil {
		return session.transcript_len
	}
	if focused := model.focused_buffer(&e.model); focused != nil {
		if floor, ok := dap_locals_insert_floor(e, focused); ok {
			return floor
		}
	}
	return 0
}

@(private)
move_vertical :: proc(e: ^Editor, b: ^buffer.Buffer, delta: int) {
	line, _ := buffer.line_col(b, b.cursor)
	new_line := clamp(line + delta, 0, buffer.line_count(b) - 1)
	if new_line == line {
		motion_fail(e)
		return
	}
	start := buffer.offset_of_line(b, new_line)
	e.vim.motion = .Linewise
	e.vim.motion_target = start
	if e.vim.operator != .None {
		return
	}
	limit := buffer.line_end(b, start)
	if e.vim.mode != .Insert {
		limit = last_char(b, start)
	}
	col := min(e.vim.want_col, limit - start)
	buffer.set_cursor(b, start + col)
}

// Offset of the last character on the line containing `offset` (line start when empty).
@(private)
last_char :: proc(b: ^buffer.Buffer, offset: int) -> int {
	start := buffer.line_start(b, offset)
	end := buffer.line_end(b, offset)
	if end == start {
		return start
	}
	return buffer.prev_char(b, end)
}

@(private)
first_non_blank :: proc(b: ^buffer.Buffer, offset: int) -> int {
	i := buffer.line_start(b, offset)
	end := buffer.line_end(b, offset)
	for i < end && (buffer.byte_at(b, i) == ' ' || buffer.byte_at(b, i) == '\t') {
		i += 1
	}
	return min(i, last_char(b, offset))
}

@(private)
Char_Class :: enum {
	Blank,
	Punct,
	Word,
}

@(private)
char_class :: proc(c: u8) -> Char_Class {
	switch c {
	case ' ', '\t', '\n', '\r':
		return .Blank
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return .Word
	}
	return .Punct
}

// Class of the byte at `i`; with `big` (WORD motions) every non-blank byte is one class.
@(private)
class_at :: proc(b: ^buffer.Buffer, i: int, big := false) -> Char_Class {
	class := char_class(buffer.byte_at(b, i))
	if big && class != .Blank {
		return .Word
	}
	return class
}

// Vim `w`/`W`: start of the next word. Past the last word this is the buffer length; the
// caller clamps it for cursor moves.
@(private)
word_next :: proc(b: ^buffer.Buffer, big: bool) -> int {
	n := buffer.length(b)
	i := b.cursor
	if i >= n {
		return i
	}
	class := class_at(b, i, big)
	if class != .Blank {
		for i < n && class_at(b, i, big) == class {
			i += 1
		}
	}
	for i < n && class_at(b, i, big) == .Blank {
		i += 1
	}
	return i
}

// Vim `b`/`B`: start of the current or previous word.
@(private)
word_prev :: proc(b: ^buffer.Buffer, big: bool) -> int {
	i := b.cursor
	if i == 0 {
		return 0
	}
	i -= 1
	for i > 0 && class_at(b, i, big) == .Blank {
		i -= 1
	}
	class := class_at(b, i, big)
	for i > 0 && class_at(b, i - 1, big) == class {
		i -= 1
	}
	return i
}

// Vim `e`/`E`: end of the current or next word.
@(private)
word_end :: proc(b: ^buffer.Buffer, big: bool) -> int {
	n := buffer.length(b)
	i := b.cursor + 1
	for i < n && class_at(b, i, big) == .Blank {
		i += 1
	}
	if i >= n {
		return max(buffer.prev_char(b, n), b.cursor)
	}
	class := class_at(b, i, big)
	for i + 1 < n && class_at(b, i + 1, big) == class {
		i += 1
	}
	return i
}

// Replaces the register with a copy of `text`.
@(private)
set_register :: proc(e: ^Editor, text: string, linewise: bool) {
	store_register(e, text, .Lines if linewise else .Chars)
}

// Copies bytes [start, end) into the register as characterwise text.
@(private)
yank_range :: proc(e: ^Editor, b: ^buffer.Buffer, start, end: int) {
	text, _ := buffer.text_slice(b, start, end, context.temp_allocator)
	set_register(e, text, false)
	oil_yank_clear(e)
}

// A Visual selection as it last stood, for `gv`. `text` is only compared, never dereferenced.
Last_Visual :: struct {
	valid:          bool,
	text:           ^buffer.Buffer,
	anchor, cursor: int,
	linewise:       bool,
	block:          bool,
}
