package editor

import "core:os"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:input"
import "libs:model"
import "libs:process"
import "libs:pty"

TERMINAL_SHELL_FALLBACK :: "nu" when ODIN_OS == .Windows else "/bin/sh"
TERMINAL_DEFAULT_COLS :: 80
TERMINAL_DEFAULT_ROWS :: 24

// Shell program for new ConPTY sessions: settings override, else platform fallback (nu on Windows).
terminal_shell_program :: proc(e: ^Editor) -> string {
	if e != nil && len(e.terminal_program) > 0 {
		return e.terminal_program
	}
	return TERMINAL_SHELL_FALLBACK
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

// Opens the terminal Buffer `name` on a ConPTY. Names containing "popup" use the Popup overlay;
// otherwise the active Pane hosts it. Starts in Insert so the shell is immediately usable;
// Escape returns to Normal for buffer-style navigation.
open_terminal :: proc(e: ^Editor, name: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	as_popup := strings.contains(strings.to_lower(name, context.temp_allocator), "popup")
	if e.terminal.open && owned_process_running(e, e.terminal.process) {
		if existing := model.find_buffer(workspace, e.terminal.buffer); existing != nil {
			if as_popup {
				ok := model.open_popup(&e.model, workspace, name, existing.id, .Terminal)
				if ok {
					e.vim.mode = .Insert
					terminal_end_normal(e)
				}
				return ok
			}
			ok := model.focus_buffer(workspace, existing.id)
			if ok {
				e.vim.mode = .Insert
				terminal_end_normal(e)
			}
			return ok
		}
	}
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
	display_name := name
	if as_popup && (name == "*terminal-popup*" || strings.has_prefix(name, "*terminal")) {
		display_name = "Terminal"
	}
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
	pty.destroy_terminal(&e.terminal)
	e.terminal = {
		open    = true,
		process = id,
		buffer  = buffer_id,
	}
	pty.init_terminal_grid(&e.terminal, cols, rows, e.model.allocator)
	e.vim.mode = .Insert
	e.vim.replace_mode = false
	return true
}

// The Owned Process behind the terminal, if one was started.
terminal_process :: proc(e: ^Editor) -> (Owned_Process_Id, bool) {
	return e.terminal.process, e.terminal.open
}

// Enter Normal: freeze a plain-text mirror of the viewport so Vim motions / Visual / yank work
// like any other Buffer. The VT grid still paints cells; sync pauses until Insert.
terminal_begin_normal :: proc(e: ^Editor) {
	if !e.terminal.open {
		return
	}
	e.terminal.g_pending = false
	pty.begin_normal(&e.terminal.grid)
	if workspace := model.active_workspace(&e.model); workspace != nil {
		if b := model.find_buffer(workspace, e.terminal.buffer); b != nil {
			pty.sync_buffer(&e.terminal, &b.text)
		}
	}
}

// Leave Normal: resume live PTY→Buffer sync and snap the view to the shell cursor.
terminal_end_normal :: proc(e: ^Editor) {
	if !e.terminal.open {
		return
	}
	e.terminal.g_pending = false
	pty.end_normal(&e.terminal.grid)
	if workspace := model.active_workspace(&e.model); workspace != nil {
		if b := model.find_buffer(workspace, e.terminal.buffer); b != nil {
			pty.sync_buffer(&e.terminal, &b.text)
		}
	}
}

// True when the focused Buffer is this editor's live terminal session.
terminal_focused :: proc(e: ^Editor) -> bool {
	focused := model.focused_buffer(&e.model)
	return focused != nil &&
		focused.kind == .Terminal &&
		e.terminal.open &&
		focused.id == e.terminal.buffer
}

// Normal/Visual browse the frozen text mirror — do not steal keys from the keymap.
terminal_navigating :: proc(e: ^Editor) -> bool {
	return terminal_focused(e) && (e.vim.mode == .Normal || e.vim.mode == .Visual)
}

// Terminal input: Insert forwards keys to the shell. Normal/Visual fall through to Vim so
// motions, Visual select, yank, leader and Global chords work like a regular Buffer.
@(private)
terminal_input :: proc(e: ^Editor, event: input.Event) -> bool {
	if e.vim.mode == .Normal || e.vim.mode == .Visual {
		return false
	}
	if e.vim.mode != .Insert {
		return false
	}
	switch ev in event {
	case input.Text:
		pty.send_text(&e.processes, &e.terminal, ev.text)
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
			bytes, is_terminal_key := pty.chord_bytes(ev, e.terminal.grid.app_cursor)
			if is_terminal_key {
				pty.send_text(&e.processes, &e.terminal, bytes)
				return true
			}
			return false
		}
		bytes, is_terminal_key := pty.chord_bytes(ev, e.terminal.grid.app_cursor)
		if is_terminal_key {
			pty.send_text(&e.processes, &e.terminal, bytes)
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
	if !terminal_focused(e) {
		return false
	}
	text, _ := register_for_put(e)
	if len(text) == 0 {
		return true
	}
	terminal_end_normal(e)
	e.vim.mode = .Insert
	e.vim.replace_mode = false
	pty.send_text(&e.processes, &e.terminal, text)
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
	if !terminal_focused(e) || e.vim.mode != .Normal || e.vim.operator != .None {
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
			lines = -(pty.rows(&e.terminal.grid) * count)
		case .Scroll_Half_Down:
			lines = -(max(pty.rows(&e.terminal.grid) / 2, 1) * count)
		case .Scroll_Line_Up:
			lines = count // ctrl+y: look further into history
		}
		moved = pty.scroll_normal_view(&e.terminal.grid, lines, scrolloff)
	case .Scroll_Page_Up, .Scroll_Half_Up:
		lines := 0
		#partial switch action {
		case .Scroll_Page_Up:
			lines = pty.rows(&e.terminal.grid) * count
		case .Scroll_Half_Up:
			lines = max(pty.rows(&e.terminal.grid) / 2, 1) * count
		}
		moved = pty.scroll_normal_view(&e.terminal.grid, lines, scrolloff)
	case:
		moved = pty.normal_motion(&e.terminal.grid, motion, count, scrolloff)
	}
	if moved {
		terminal_resync_mirror(e)
	}
	return true
}

@(private)
terminal_resync_mirror :: proc(e: ^Editor) {
	if workspace := model.active_workspace(&e.model); workspace != nil {
		if b := model.find_buffer(workspace, e.terminal.buffer); b != nil {
			pty.sync_buffer(&e.terminal, &b.text)
		}
	}
}

// Push the Buffer mirror cursor into the VT vi cursor (same viewport row/col).
@(private)
terminal_pull_vi_from_buffer :: proc(e: ^Editor) {
	if !e.terminal.open || !e.terminal.grid.normal {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	b := model.find_buffer(workspace, e.terminal.buffer)
	if b == nil {
		return
	}
	line, byte_col := buffer.line_col(&b.text, b.text.cursor)
	rows := pty.rows(&e.terminal.grid)
	if line < 0 || line >= rows {
		return
	}
	text := pty.line_plain(&e.terminal.grid, line, context.temp_allocator)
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
	g := &e.terminal.grid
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
	if !e.terminal.open {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	if b := model.find_buffer(workspace, e.terminal.buffer); b != nil {
		if pty.poll(&e.processes, &e.terminal) {
			// Freeze the mirror while navigating so cursor / Visual / yank stay stable.
			if e.vim.mode == .Insert || !terminal_focused(e) {
				pty.sync_buffer(&e.terminal, &b.text)
			}
		}
	}
	maybe_resize_terminal(e)
}

@(private)
terminal_view_cells :: proc(e: ^Editor) -> (cols, rows: int) {
	cols = e.viewport.wrap_cols if e.viewport.wrap_cols > 0 else TERMINAL_DEFAULT_COLS
	rows = e.viewport.page_lines if e.viewport.page_lines > 0 else TERMINAL_DEFAULT_ROWS
	return max(cols, 8), max(rows, 4)
}

@(private)
maybe_resize_terminal :: proc(e: ^Editor) {
	if !e.terminal.open {
		return
	}
	cols, rows := terminal_view_cells(e)
	if cols == pty.cols(&e.terminal.grid) && rows == pty.rows(&e.terminal.grid) {
		return
	}
	_ = pty.resize_session(&e.processes, &e.terminal, cols, rows)
}
