package editor

import "core:fmt"
import "core:os"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:input"
import "libs:model"
import "libs:process"
import "libs:pty"

TERMINAL_DEFAULT_COLS :: 80
TERMINAL_DEFAULT_ROWS :: 24

// Platform default when settings leave terminal.program empty.
terminal_shell_fallback :: proc() -> string {
	when ODIN_OS == .Windows {
		return "nu"
	} else {
		if shell, ok := os.lookup_env("SHELL", context.temp_allocator); ok && shell != "" {
			return shell
		}
		return "/bin/sh"
	}
}

// Shell program for new PTY sessions: settings override, else platform fallback.
terminal_shell_program :: proc(e: ^Editor) -> string {
	if e != nil && len(e.terminal_program) > 0 {
		return e.terminal_program
	}
	return terminal_shell_fallback()
}

// Working directory for a new terminal: active Project Workspace root, else the editor cwd.
terminal_working_dir :: proc(e: ^Editor) -> string {
	if workspace := model.active_workspace(&e.model); workspace != nil && len(workspace.root) > 0 {
		return workspace.root
	}
	dir, err := os.get_working_directory(context.temp_allocator)
	if err != nil {
		return ""
	}
	return dir
}

// `[terminal] args` from the config, passed to the shell (owned).
set_terminal_args :: proc(e: ^Editor, args: []string) {
	for arg in e.terminal_args {
		delete(arg, e.model.allocator)
	}
	clear(&e.terminal_args)
	if e.terminal_args.allocator.procedure == nil {
		e.terminal_args.allocator = e.model.allocator
	}
	for arg in args {
		append(&e.terminal_args, strings.clone(arg, e.model.allocator))
	}
}

// A config problem found at startup, kept in the message log.
log_config_problem :: proc(e: ^Editor, problem: string) {
	log_message(e, strings.concatenate({"config: ", problem}, context.temp_allocator))
}

// Unique Buffer name for a new Terminal in `workspace` (temp-owned).
@(private)
terminal_unique_name :: proc(workspace: ^model.Workspace, base: string) -> string {
	count := 0
	for &b in workspace.buffers {
		if b.kind == .Terminal {
			count += 1
		}
	}
	ordinal := count + 1
	if ordinal == 1 {
		return base
	}
	if strings.has_prefix(base, "*") && strings.has_suffix(base, "*") && len(base) >= 2 {
		inner := base[1:len(base) - 1]
		return fmt.tprintf("*%s-%d*", inner, ordinal)
	}
	return fmt.tprintf("%s %d", base, ordinal)
}

// Live session for `(workspace, buffer)`, or nil.
find_terminal :: proc(e: ^Editor, workspace: model.Workspace_Id, buffer: model.Buffer_Id) -> ^pty.Terminal {
	for &term in e.terminals {
		if term.open && term.workspace == workspace && term.buffer == buffer {
			return &term
		}
	}
	return nil
}

// Session for a Terminal Buffer id (any Workspace), or nil. Paint paths use this so an
// unfocused split still draws the VT grid — `focused_terminal` alone falls back to the
// plain Buffer mirror and drops ANSI colors.
terminal_for_buffer :: proc(e: ^Editor, buffer_id: model.Buffer_Id) -> ^pty.Terminal {
	for &term in e.terminals {
		if term.open && term.buffer == buffer_id {
			return &term
		}
	}
	return nil
}

// Session bound to the focused Terminal Buffer, or nil.
focused_terminal :: proc(e: ^Editor) -> ^pty.Terminal {
	focused := model.focused_buffer(&e.model)
	workspace := model.active_workspace(&e.model)
	if focused == nil || workspace == nil || focused.kind != .Terminal {
		return nil
	}
	return find_terminal(e, workspace.id, focused.id)
}

// Opens a new terminal Buffer `name` on a ConPTY. Always creates a fresh session — many
// Terminal buffers per Workspace are allowed. Names containing "popup" use the Popup overlay;
// otherwise the active Pane hosts it. Starts in Insert so the shell is immediately usable;
// Escape returns to Normal for buffer-style navigation.
open_terminal :: proc(e: ^Editor, name: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if e.terminals.allocator.procedure == nil {
		e.terminals.allocator = e.model.allocator
	}
	as_popup := strings.contains(strings.to_lower(name, context.temp_allocator), "popup")
	cols, rows := terminal_view_cells(e)
	id := process.launch_terminal(
		&e.processes,
		{
			program = terminal_shell_program(e),
			args = e.terminal_args[:],
			workspace = process.Workspace_Tag(int(workspace.id)),
			cwd = terminal_working_dir(e),
		},
		cols,
		rows,
	) or_return
	display_base := name
	if as_popup && (name == "*terminal-popup*" || strings.has_prefix(name, "*terminal")) {
		display_base = "Terminal"
	}
	display_name := terminal_unique_name(workspace, display_base)
	buffer_id := model.create_buffer(&e.model, workspace, display_name, .Terminal)
	ok: bool
	if as_popup {
		ok = model.open_popup(&e.model, workspace, display_name, buffer_id, .Terminal)
	} else {
		ok = model.focus_buffer(workspace, buffer_id)
	}
	if !ok {
		process.terminate(&e.processes, id)
		return false
	}
	term := pty.Terminal {
		open      = true,
		process   = id,
		workspace = workspace.id,
		buffer    = buffer_id,
	}
	pty.init_terminal_grid(&term, cols, rows, e.model.allocator)
	append(&e.terminals, term)
	e.vim.mode = .Insert
	e.vim.replace_mode = false
	return true
}

// The Owned Process behind the focused terminal, if one is focused and live.
terminal_process :: proc(e: ^Editor) -> (Owned_Process_Id, bool) {
	if term := focused_terminal(e); term != nil {
		return term.process, true
	}
	return 0, false
}

// True when any live terminal session remains.
terminal_any_open :: proc(e: ^Editor) -> bool {
	for &term in e.terminals {
		if term.open {
			return true
		}
	}
	return false
}

// Enter Normal: freeze a plain-text mirror of the viewport so Vim motions / Visual / yank work
// like any other Buffer. The VT grid still paints cells; sync pauses until Insert.
terminal_begin_normal :: proc(e: ^Editor) {
	term := focused_terminal(e)
	if term == nil {
		return
	}
	term.g_pending = false
	pty.begin_normal(&term.grid)
	if b := terminal_session_buffer(e, term); b != nil {
		pty.sync_buffer(term, &b.text)
	}
}

// Leave Normal: resume live PTY→Buffer sync and snap the view to the shell cursor.
terminal_end_normal :: proc(e: ^Editor) {
	term := focused_terminal(e)
	if term == nil {
		return
	}
	term.g_pending = false
	pty.end_normal(&term.grid)
	if b := terminal_session_buffer(e, term); b != nil {
		pty.sync_buffer(term, &b.text)
	}
}

// True when the focused Buffer is a live terminal session.
terminal_focused :: proc(e: ^Editor) -> bool {
	return focused_terminal(e) != nil
}

// Workspace that owns `term`, or nil.
@(private)
terminal_session_workspace :: proc(e: ^Editor, term: ^pty.Terminal) -> ^model.Workspace {
	if term == nil || !term.open {
		return nil
	}
	for &workspace in e.model.window.workspaces {
		if workspace.id == term.workspace {
			return &workspace
		}
	}
	return nil
}

// Terminal Buffer for `term` in its owning Workspace; requires kind .Terminal.
@(private)
terminal_session_buffer :: proc(e: ^Editor, term: ^pty.Terminal) -> ^model.Buffer {
	workspace := terminal_session_workspace(e, term)
	if workspace == nil {
		return nil
	}
	b := model.find_buffer(workspace, term.buffer)
	if b == nil || b.kind != .Terminal {
		return nil
	}
	return b
}

// Removes the session at `index` after destroying its grid (process already stopped or not).
@(private)
terminal_remove_at :: proc(e: ^Editor, index: int) {
	if index < 0 || index >= len(e.terminals) {
		return
	}
	pty.destroy_terminal(&e.terminals[index])
	ordered_remove(&e.terminals, index)
}

// Drops the live session for `(workspace, buffer)` and kills its ConPTY.
close_terminal_session :: proc(e: ^Editor, workspace: model.Workspace_Id, buffer: model.Buffer_Id) {
	for term, i in e.terminals {
		if !term.open || term.workspace != workspace || term.buffer != buffer {
			continue
		}
		process.terminate(&e.processes, term.process)
		terminal_remove_at(e, i)
		return
	}
}

// Drops every live session tagged to `workspace` (after processes for that tag are closed).
close_terminals_for_workspace :: proc(e: ^Editor, workspace: model.Workspace_Id) {
	for i := len(e.terminals) - 1; i >= 0; i -= 1 {
		if e.terminals[i].workspace == workspace {
			terminal_remove_at(e, i)
		}
	}
}

// Drops every terminal session (Application Quit).
destroy_all_terminals :: proc(e: ^Editor) {
	for i := len(e.terminals) - 1; i >= 0; i -= 1 {
		terminal_remove_at(e, i)
	}
	clear(&e.terminals)
}

// Normal/Visual browse the frozen text mirror — do not steal keys from the keymap.
terminal_navigating :: proc(e: ^Editor) -> bool {
	return terminal_focused(e) && (e.vim.mode == .Normal || e.vim.mode == .Visual)
}

// Terminal input: Insert forwards keys to the shell. Normal/Visual fall through to Vim so
// motions, Visual select, yank, leader and Global chords work like a regular Buffer.
@(private)
terminal_input :: proc(e: ^Editor, event: input.Event) -> bool {
	term := focused_terminal(e)
	if term == nil {
		return false
	}
	if e.vim.mode == .Normal || e.vim.mode == .Visual {
		return false
	}
	if e.vim.mode != .Insert {
		return false
	}
	switch ev in event {
	case input.Text:
		pty.send_text(&e.processes, term, ev.text)
		return true
	case input.Chord:
		if ev.key == input.KEY_ESCAPE && ev.mods == {} {
			// Let the keymap enter Normal; do not forward Esc to the shell.
			return false
		}
		// Alt/Ctrl chords that are not PTY keys reach Global/Workspace binds even in Insert.
		if .Alt in ev.mods || .Ctrl in ev.mods {
			// Popup hosts: ctrl+n / ctrl+p cycle buffers (Rust popup.next/previous) — never PTY.
			if .Ctrl in ev.mods &&
			   (ev.key == 'n' || ev.key == 'p') &&
			   model.popup_focused(model.active_workspace(&e.model)) {
				return false
			}
			bytes, is_terminal_key := pty.chord_bytes(ev, term.grid.app_cursor)
			if is_terminal_key {
				pty.send_text(&e.processes, term, bytes)
				return true
			}
			return false
		}
		bytes, is_terminal_key := pty.chord_bytes(ev, term.grid.app_cursor)
		if is_terminal_key {
			pty.send_text(&e.processes, term, bytes)
			return true
		}
		// Printable keys arrive again as Text.
		return true
	}
	return false
}

// True when a Vim edit would mutate terminal text (read-only mirror). Yank / Visual / motions OK.
terminal_blocks_edit :: proc(e: ^Editor) -> bool {
	return terminal_focused(e) && e.vim.mode != .Insert
}

// `p` / `P` on a terminal: paste the put register into the PTY (Rust put_yank parity).
terminal_put_yank :: proc(e: ^Editor) -> bool {
	term := focused_terminal(e)
	if term == nil {
		return false
	}
	text, _ := register_for_put(e)
	if len(text) == 0 {
		return true
	}
	terminal_end_normal(e)
	e.vim.mode = .Insert
	e.vim.replace_mode = false
	pty.send_text(&e.processes, term, text)
	return true
}

// Enter Insert on a terminal without mutating the frozen mirror (i/a/A/I/o/O/s/S parity).
terminal_enter_insert :: proc(e: ^Editor) -> bool {
	if !terminal_focused(e) {
		return false
	}
	terminal_end_normal(e)
	e.vim.mode = .Insert
	e.vim.replace_mode = false
	reset_vim_pending(e)
	return true
}

// Map a Vim motion Action onto the VT Normal grid (scrollback-aware). False when Visual,
// an operator is pending, or the Action is not a terminal motion (fall through to Buffer vim).
terminal_try_normal_motion :: proc(e: ^Editor, action: Action) -> bool {
	term := focused_terminal(e)
	if term == nil || e.vim.mode != .Normal || e.vim.operator != .None {
		return false
	}
	motion, ok := terminal_motion_for_action(action)
	if !ok {
		return false
	}
	// Word/find motions may have moved the Buffer mirror; re-anchor vi before VT scroll.
	terminal_pull_vi_from_buffer(e)
	count := e.vim.count if e.vim.count > 0 else 1
	e.vim.count = 0
	scrolloff := e.viewport.scrolloff
	moved := false
	#partial switch action {
	case .Scroll_Page_Down, .Scroll_Half_Down, .Scroll_Line_Up:
		// ctrl+d / page: scroll the view; sign matches Alacritty (positive = history).
		lines := 0
		#partial switch action {
		case .Scroll_Page_Down:
			lines = -(pty.rows(&term.grid) * count)
		case .Scroll_Half_Down:
			lines = -(max(pty.rows(&term.grid) / 2, 1) * count)
		case .Scroll_Line_Up:
			lines = count // ctrl+y: look further into history
		}
		moved = pty.scroll_normal_view(&term.grid, lines, scrolloff)
	case .Scroll_Page_Up, .Scroll_Half_Up:
		lines := 0
		#partial switch action {
		case .Scroll_Page_Up:
			lines = pty.rows(&term.grid) * count
		case .Scroll_Half_Up:
			lines = max(pty.rows(&term.grid) / 2, 1) * count
		}
		moved = pty.scroll_normal_view(&term.grid, lines, scrolloff)
	case:
		moved = pty.normal_motion(&term.grid, motion, count, scrolloff)
	}
	if moved {
		terminal_resync_mirror(e)
	}
	return true
}

@(private)
terminal_resync_mirror :: proc(e: ^Editor) {
	term := focused_terminal(e)
	if term == nil {
		return
	}
	if b := terminal_session_buffer(e, term); b != nil {
		pty.sync_buffer(term, &b.text)
	}
}

// Push the Buffer mirror cursor into the VT vi cursor (same viewport row/col).
@(private)
terminal_pull_vi_from_buffer :: proc(e: ^Editor) {
	term := focused_terminal(e)
	if term == nil || !term.grid.normal {
		return
	}
	b := terminal_session_buffer(e, term)
	if b == nil {
		return
	}
	line, byte_col := buffer.line_col(&b.text, b.text.cursor)
	rows := pty.rows(&term.grid)
	if line < 0 || line >= rows {
		return
	}
	text := pty.line_plain(&term.grid, line, context.temp_allocator)
	col := 0
	i := 0
	limit := clamp(byte_col, 0, len(text))
	for i < limit {
		_, size := utf8.decode_rune_in_string(text[i:])
		if size <= 0 {
			break
		}
		if i + size > limit {
			break
		}
		col += 1
		i += size
	}
	g := &term.grid
	g.vi.row = pty.abs_row_for_view(g, line)
	g.vi.col = clamp(col, 0, max(pty.cols(g) - 1, 0))
	g.vi.visible = true
}

@(private)
terminal_motion_for_action :: proc(action: Action) -> (pty.Normal_Motion, bool) {
	#partial switch action {
	case .Move_Up:
		return .Up, true
	case .Move_Down:
		return .Down, true
	case .Move_Left:
		return .Left, true
	case .Move_Right:
		return .Right, true
	case .Line_Start, .Line_First_Non_Blank:
		return .Line_Start, true
	case .Line_End:
		return .Line_End, true
	case .Buffer_Top:
		return .First_Line, true
	case .Buffer_Bottom:
		return .Last_Line, true
	case .Scroll_Page_Up:
		return .Page_Up, true
	case .Scroll_Page_Down:
		return .Page_Down, true
	case .Scroll_Half_Up:
		return .Page_Up, true
	case .Scroll_Half_Down:
		return .Page_Down, true
	case .Scroll_Line_Up:
		return .Up, true
	}
	return .Up, false
}

@(private)
poll_terminal :: proc(e: ^Editor) {
	focus_ws := model.Workspace_Id(0)
	focus_buf := model.NO_BUFFER
	if focused := focused_terminal(e); focused != nil {
		focus_ws = focused.workspace
		focus_buf = focused.buffer
	}
	for i := 0; i < len(e.terminals); {
		term := &e.terminals[i]
		if !term.open {
			terminal_remove_at(e, i)
			continue
		}
		b := terminal_session_buffer(e, term)
		if b == nil {
			// Buffer gone without close_terminal_session — drop the orphan session.
			process.terminate(&e.processes, term.process)
			terminal_remove_at(e, i)
			continue
		}
		this_focused := term.workspace == focus_ws && term.buffer == focus_buf
		if pty.poll(&e.processes, term) {
			// Freeze the mirror only while this session is focused in Normal/Visual.
			navigating := this_focused && (e.vim.mode == .Normal || e.vim.mode == .Visual)
			if e.vim.mode == .Insert || !navigating {
				pty.sync_buffer(term, &b.text)
			}
		}
		if this_focused {
			maybe_resize_terminal(e, term)
		}
		i += 1
	}
}

@(private)
terminal_view_cells :: proc(e: ^Editor) -> (cols, rows: int) {
	cols = e.viewport.wrap_cols if e.viewport.wrap_cols > 0 else TERMINAL_DEFAULT_COLS
	rows = e.viewport.page_lines if e.viewport.page_lines > 0 else TERMINAL_DEFAULT_ROWS
	return max(cols, 8), max(rows, 4)
}

@(private)
maybe_resize_terminal :: proc(e: ^Editor, term: ^pty.Terminal) {
	if term == nil || !term.open {
		return
	}
	cols, rows := terminal_view_cells(e)
	if cols == pty.cols(&term.grid) && rows == pty.rows(&term.grid) {
		return
	}
	_ = pty.resize_session(&e.processes, term, cols, rows)
}
