package editor

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "core:time"
import "clients:rex_client"
import "libs:buffer"
import "libs:input"
import "libs:model"
import "libs:pty"

// Idle screen refresh. After a write, last_poll={} so the next poll pulls soon.
REX_POLL_INTERVAL :: 350 * time.Millisecond
REX_POLL_AFTER_WRITE :: 40 * time.Millisecond
// After resize, wait for the shell to redraw before format.vt (width-baked line dump).
REX_RESIZE_SETTLE :: 150 * time.Millisecond
// block_size is a ~100ms CLI spawn — never call it every frame.
REX_SIZE_CHECK_INTERVAL :: 2 * time.Second

// One Volt Buffer bound to a Rex server terminal block.
Rex_Terminal :: struct {
	open:       bool,
	workspace:  model.Workspace_Id,
	buffer:     model.Buffer_Id,
	session_id: string,
	block_id:   string,
	label:      string,
	grid:       pty.Grid,
	last_poll:  time.Time,
	resized_at: time.Time,
	last_size:  time.Time,
	cols:       int,
	rows:       int,
	owned:      bool,
	// Keystrokes coalesce here; writer thread drains so the UI never blocks on rex.
	pending:    strings.Builder,
	dirty:      bool,
	write_at:   time.Time, // last flush; shortens poll interval until echo arrives
}

rex_terminal_for_buffer :: proc(e: ^Editor, buffer_id: model.Buffer_Id) -> ^Rex_Terminal {
	for &term in e.rex_terminals {
		if term.open && term.buffer == buffer_id {
			return &term
		}
	}
	return nil
}

focused_rex_terminal :: proc(e: ^Editor) -> ^Rex_Terminal {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Rex {
		return nil
	}
	return rex_terminal_for_buffer(e, focused.id)
}

rex_terminal_focused :: proc(e: ^Editor) -> bool {
	return focused_rex_terminal(e) != nil
}

// Rex session label for a Workspace. Uses the project root so two worktrees both named
// "master" do not share one Rex session. Temp-owned; max 128 chars (Rex limit).
rex_session_label_for_workspace :: proc(workspace: ^model.Workspace) -> string {
	if workspace == nil {
		return "volt:default"
	}
	if len(workspace.root) > 0 {
		root := model.normalize_path(workspace.root, context.temp_allocator)
		if len(root) <= 128 {
			return root
		}
		// Keep a readable base + stable hash of the full root.
		base := filepath.base(root)
		h := rex_label_hash(root)
		label := fmt.tprintf("%s#%08x", base, h)
		if len(label) <= 128 {
			return label
		}
		return fmt.tprintf("#%08x", h)
	}
	if len(workspace.name) > 0 {
		return workspace.name
	}
	return "volt:default"
}

@(private)
rex_label_hash :: proc(s: string) -> u32 {
	h: u32 = 2166136261
	for i in 0 ..< len(s) {
		h ~= u32(s[i])
		h *= 16777619
	}
	return h
}

// Working directory for Rex shells: Project Workspace root, else editor cwd.
rex_workspace_cwd :: proc(e: ^Editor, workspace: ^model.Workspace) -> string {
	if workspace != nil && len(workspace.root) > 0 {
		return workspace.root
	}
	return terminal_working_dir(e)
}

// Resolves or creates the Rex session bound to `workspace`. Updates workspace.rex_session_id.
// When a session is newly created, `fresh_block_id` is its first shell (temp-owned by caller
// only if `fresh_ok`); otherwise fresh_block_id is empty.
ensure_workspace_rex_session :: proc(
	e: ^Editor,
	workspace: ^model.Workspace,
) -> (
	session_id: string,
	fresh_block_id: string,
	ok: bool,
) {
	if workspace == nil {
		return "", "", false
	}
	if !rex_client.available(context.temp_allocator) {
		log_message(e, "rex: Rex is not installed (rex not on PATH)")
		return "", "", false
	}
	label := rex_session_label_for_workspace(workspace)
	if len(workspace.rex_session_id) > 0 {
		blocks, list_ok := rex_client.list_session_blocks(
			workspace.rex_session_id,
			label,
			context.temp_allocator,
		)
		if list_ok {
			rex_client.destroy_blocks(blocks, context.temp_allocator)
			return workspace.rex_session_id, "", true
		}
		delete(workspace.rex_session_id, e.model.allocator)
		workspace.rex_session_id = ""
	}
	if found, found_ok := rex_client.find_session_by_label(label, context.temp_allocator); found_ok {
		defer rex_client.destroy_session_info(&found, context.temp_allocator)
		workspace.rex_session_id = strings.clone(found.session_id, e.model.allocator)
		return workspace.rex_session_id, "", true
	}
	cwd := rex_workspace_cwd(e, workspace)
	created, create_ok := rex_client.create_session(label = label, cwd = cwd, allocator = context.temp_allocator)
	if !create_ok {
		log_message(e, "rex: could not create session for this workspace")
		return "", "", false
	}
	workspace.rex_session_id = strings.clone(created.session_id, e.model.allocator)
	fresh := strings.clone(created.block_id, context.temp_allocator)
	rex_client.destroy_create_result(&created, context.temp_allocator)
	return workspace.rex_session_id, fresh, true
}

@(private)
rex_unique_name :: proc(workspace: ^model.Workspace, base: string) -> string {
	count := 0
	for &b in workspace.buffers {
		if b.kind == .Rex {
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

@(private)
rex_session_workspace :: proc(e: ^Editor, term: ^Rex_Terminal) -> ^model.Workspace {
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

@(private)
rex_session_buffer :: proc(e: ^Editor, term: ^Rex_Terminal) -> ^model.Buffer {
	workspace := rex_session_workspace(e, term)
	if workspace == nil {
		return nil
	}
	b := model.find_buffer(workspace, term.buffer)
	if b == nil || b.kind != .Rex {
		return nil
	}
	return b
}

// Opens a Rex block into a new Volt Rex Buffer. Claims ownership when possible.
open_rex_terminal :: proc(e: ^Editor, session_id, block_id, label: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if !rex_client.available(context.temp_allocator) {
		log_message(e, "rex: Rex is not installed (rex not on PATH)")
		return false
	}
	// Bind session to this Workspace when opening a block from it.
	if len(workspace.rex_session_id) == 0 || workspace.rex_session_id != session_id {
		delete(workspace.rex_session_id, e.model.allocator)
		workspace.rex_session_id = strings.clone(session_id, e.model.allocator)
	}
	if e.rex_terminals.allocator.procedure == nil {
		e.rex_terminals.allocator = e.model.allocator
	}
	cols, rows := terminal_view_cells(e)
	display_base := "*rex*"
	if len(label) > 0 {
		display_base = fmt.tprintf("*rex:%s*", label)
	}
	display_name := rex_unique_name(workspace, display_base)
	buffer_id := model.create_buffer(&e.model, workspace, display_name, .Rex)
	if !model.focus_buffer(workspace, buffer_id) {
		return false
	}
	term := Rex_Terminal {
		open       = true,
		workspace  = workspace.id,
		buffer     = buffer_id,
		session_id = strings.clone(session_id, e.model.allocator),
		block_id   = strings.clone(block_id, e.model.allocator),
		label      = strings.clone(label, e.model.allocator),
		cols       = cols,
		rows       = rows,
	}
	pty.init_grid(&term.grid, cols, rows, 2000, e.model.allocator)
	strings.builder_init(&term.pending, 0, 64, e.model.allocator)
	// request only — never take (stealing blanks Rex.app). Resize applies only when unowned/ours.
	term.owned = rex_client.own_block(session_id, block_id, "request")
	rex_sync_size(e, &term, force_refresh = true)
	if pty.cols(&term.grid) == 0 {
		log_message(e, "rex: attached but could not read terminal screen")
	}
	if b := model.find_buffer(workspace, buffer_id); b != nil {
		pty.sync_buffer_from_grid(&term.grid, &b.text)
	}
	append(&e.rex_terminals, term)
	e.vim.mode = .Insert
	e.vim.replace_mode = false
	return true
}

@(private)
rex_queue_write :: proc(term: ^Rex_Terminal, data: string) {
	if term == nil || len(data) == 0 {
		return
	}
	strings.write_string(&term.pending, data)
	// Safe local echo only at the CUP caret for plain text / backspace. Full format.vt
	// replaces the grid on the next poll, so completions stay correct.
	rex_local_echo(term, data)
	term.dirty = true
}

@(private)
rex_local_echo :: proc(term: ^Rex_Terminal, data: string) {
	if term == nil || len(data) == 0 {
		return
	}
	if data == "\x7f" || data == "\x08" {
		// Erase one cell left of the caret (DEL is ignored by the VT ground state).
		pty.feed(&term.grid, transmute([]u8)string("\x08 \x08"))
		return
	}
	// Printable only — skip ESC sequences (arrows, enter is \r which we still feed).
	for i in 0 ..< len(data) {
		ch := data[i]
		if ch < 0x20 && ch != '\r' && ch != '\t' {
			return
		}
		if ch == 0x7f {
			return
		}
	}
	pty.feed(&term.grid, transmute([]u8)data)
}

@(private)
rex_flush_pending :: proc(term: ^Rex_Terminal) {
	if term == nil || strings.builder_len(term.pending) == 0 {
		return
	}
	data := strings.clone(strings.to_string(term.pending), context.temp_allocator)
	strings.builder_reset(&term.pending)
	_ = rex_client.queue_write(term.session_id, term.block_id, data)
	term.dirty = true
	term.write_at = time.now()
	term.last_poll = {} // allow a near-term format pull for server echo
}

// Align local grid with the live Rex block. Resize only when unowned or we own it;
// otherwise match the owner's columns (format.vt is width-baked).
@(private)
rex_sync_size :: proc(e: ^Editor, term: ^Rex_Terminal, force_refresh := false) {
	if term == nil || !term.open {
		return
	}
	want_cols, want_rows := terminal_view_cells(e)
	sz, sz_ok := rex_client.block_size(term.session_id, term.block_id)
	term.last_size = time.now()
	can_resize := term.owned || (sz_ok && len(sz.owner) == 0)
	cols, rows := want_cols, want_rows
	if sz_ok && !can_resize {
		cols, rows = sz.columns, sz.rows
	} else if can_resize {
		if !sz_ok || sz.columns != want_cols || sz.rows != want_rows {
			_ = rex_client.resize(term.session_id, term.block_id, want_cols, want_rows)
			term.resized_at = time.now()
			time.sleep(REX_RESIZE_SETTLE)
		}
		cols, rows = want_cols, want_rows
	}
	changed := cols != term.cols || rows != term.rows
	term.cols = cols
	term.rows = rows
	if changed || force_refresh {
		_ = rex_refresh_grid(e, term)
	}
}

@(private)
rex_refresh_grid :: proc(e: ^Editor, term: ^Rex_Terminal) -> bool {
	if term == nil || !term.open {
		return false
	}
	content, ok := rex_client.format_vt(term.session_id, term.block_id, context.temp_allocator)
	if !ok {
		return false
	}
	defer delete(content, context.temp_allocator)
	cols := term.cols if term.cols > 0 else TERMINAL_DEFAULT_COLS
	rows := term.rows if term.rows > 0 else TERMINAL_DEFAULT_ROWS
	pty.destroy_grid(&term.grid)
	pty.init_grid(&term.grid, cols, rows, 2000, e.model.allocator)
	if len(content) > 0 {
		pty.feed(&term.grid, transmute([]u8)content)
	}
	// format.vt with extra_cursor ends in CUP — that is the real caret.
	term.last_poll = time.now()
	term.dirty = false
	return true
}

rex_attach_open_picker :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	if !rex_client.available(context.temp_allocator) {
		log_message(e, "rex: Rex is not installed (rex not on PATH)")
		return
	}
	_, _, ok := ensure_workspace_rex_session(e, workspace)
	if !ok {
		return
	}
	open_picker(e, .Rex_Blocks)
}

// Ensures this Workspace's Rex session exists, then opens a shell block in it only.
rex_new_session :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	session_id, fresh_block, ok := ensure_workspace_rex_session(e, workspace)
	if !ok {
		return
	}
	if len(fresh_block) > 0 {
		defer delete(fresh_block, context.temp_allocator)
		if open_rex_terminal(e, session_id, fresh_block, "shell") {
			return
		}
	}
	cwd := rex_workspace_cwd(e, workspace)
	shell_label := rex_next_shell_label(e, workspace, session_id)
	block_id, block_ok := rex_client.new_shell_block(
		session_id,
		shell_label,
		cwd,
		allocator = context.temp_allocator,
	)
	if block_ok {
		defer delete(block_id, context.temp_allocator)
		if open_rex_terminal(e, session_id, block_id, shell_label) {
			return
		}
	}
	log_message(e, "rex: could not open a shell block in this workspace session")
}

// Unique Rex block label for a new shell in this session (shell, shell-2, …).
@(private)
rex_next_shell_label :: proc(e: ^Editor, workspace: ^model.Workspace, session_id: string) -> string {
	n := 1
	if blocks, ok := rex_client.list_session_blocks(
		session_id,
		rex_session_label_for_workspace(workspace),
		context.temp_allocator,
	); ok {
		n = len(blocks) + 1
		rex_client.destroy_blocks(blocks, context.temp_allocator)
	}
	if n <= 1 {
		return "shell"
	}
	return fmt.tprintf("shell-%d", n)
}

// Picker rows: only blocks from this Workspace's Rex session.
fill_rex_block_rows :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	session_id := workspace.rex_session_id
	label := rex_session_label_for_workspace(workspace)
	if len(session_id) == 0 {
		if found, ok := rex_client.find_session_by_label(label, context.temp_allocator); ok {
			defer rex_client.destroy_session_info(&found, context.temp_allocator)
			session_id = found.session_id
			workspace.rex_session_id = strings.clone(found.session_id, e.model.allocator)
		}
	}
	if len(session_id) == 0 {
		msg := strings.clone("(no Rex session for this workspace — run rex.new)", e.model.allocator)
		append(&e.picker.owned, msg)
		append(&e.picker.items, Picker_Row{label = msg, line = -1, index = -1})
		return
	}
	blocks, ok := rex_client.list_session_blocks(session_id, label, e.model.allocator)
	if !ok {
		msg := strings.clone("(rex: could not list blocks for this workspace)", e.model.allocator)
		append(&e.picker.owned, msg)
		append(&e.picker.items, Picker_Row{label = msg, line = -1, index = -1})
		return
	}
	if len(blocks) == 0 {
		rex_client.destroy_blocks(blocks, e.model.allocator)
		msg := strings.clone("(no terminal blocks in this workspace session)", e.model.allocator)
		append(&e.picker.owned, msg)
		append(&e.picker.items, Picker_Row{label = msg, line = -1, index = -1})
		return
	}
	for block, i in blocks {
		base := block.label if len(block.label) > 0 else "shell"
		short := rex_client.short_block_id(block.block_id, context.temp_allocator)
		summary := rex_client.block_summary_line(block.session_id, block.block_id, context.temp_allocator)
		display: string
		if len(summary) > 0 {
			display = fmt.tprintf("%s · %s  %s", base, short, summary)
		} else {
			display = fmt.tprintf("%s · %s", base, short)
		}
		owned_label := strings.clone(display, e.model.allocator)
		owned_path := strings.clone(block.session_id, e.model.allocator)
		owned_preview := strings.clone(block.block_id, e.model.allocator)
		append(&e.picker.owned, owned_label)
		append(&e.picker.owned, owned_path)
		append(&e.picker.owned, owned_preview)
		append(
			&e.picker.items,
			Picker_Row {
				label = owned_label,
				path = owned_path,
				preview = owned_preview,
				index = i,
				line = 0,
			},
		)
	}
	rex_client.destroy_blocks(blocks, e.model.allocator)
}

select_rex_block_row :: proc(e: ^Editor, row: Picker_Row) -> bool {
	if row.line < 0 || len(row.path) == 0 || len(row.preview) == 0 {
		return true
	}
	return open_rex_terminal(e, row.path, row.preview, row.label)
}

rex_begin_normal :: proc(e: ^Editor) {
	term := focused_rex_terminal(e)
	if term == nil {
		return
	}
	pty.begin_normal(&term.grid)
	if b := rex_session_buffer(e, term); b != nil {
		pty.sync_buffer_from_grid(&term.grid, &b.text)
		lines := buffer.line_count(&b.text)
		page := page_lines(e)
		b.scroll_line = max(lines - page, 0)
		ensure_cursor_visible(e, b)
	}
}

rex_end_normal :: proc(e: ^Editor) {
	term := focused_rex_terminal(e)
	if term == nil {
		return
	}
	pty.end_normal(&term.grid)
	if b := rex_session_buffer(e, term); b != nil {
		b.scroll_line = 0
		_ = rex_refresh_grid(e, term)
		pty.sync_buffer_from_grid(&term.grid, &b.text)
	}
}

rex_enter_insert :: proc(e: ^Editor) -> bool {
	if !rex_terminal_focused(e) {
		return false
	}
	rex_end_normal(e)
	e.vim.mode = .Insert
	e.vim.replace_mode = false
	reset_vim_pending(e)
	return true
}

rex_blocks_edit :: proc(e: ^Editor) -> bool {
	return rex_terminal_focused(e) && e.vim.mode != .Insert
}

rex_put_yank :: proc(e: ^Editor) -> bool {
	term := focused_rex_terminal(e)
	if term == nil {
		return false
	}
	text, _ := register_for_put(e)
	if len(text) == 0 {
		return true
	}
	rex_end_normal(e)
	e.vim.mode = .Insert
	e.vim.replace_mode = false
	rex_queue_write(term, text)
	rex_flush_pending(term)
	return true
}

@(private)
rex_input :: proc(e: ^Editor, event: input.Event) -> bool {
	term := focused_rex_terminal(e)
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
		rex_queue_write(term, ev.text)
		rex_flush_pending(term) // don't wait for poll — writer thread owns the CLI spawn
		return true
	case input.Chord:
		if ev.key == input.KEY_ESCAPE && ev.mods == {} {
			rex_flush_pending(term)
			return false
		}
		if .Alt in ev.mods || .Ctrl in ev.mods {
			if .Ctrl in ev.mods &&
			   (ev.key == 'n' || ev.key == 'p') &&
			   model.popup_focused(model.active_workspace(&e.model)) {
				return false
			}
			bytes, is_terminal_key := pty.chord_bytes(ev, term.grid.app_cursor)
			if is_terminal_key {
				rex_flush_pending(term)
				rex_queue_write(term, bytes)
				rex_flush_pending(term)
				return true
			}
			return false
		}
		bytes, is_terminal_key := pty.chord_bytes(ev, term.grid.app_cursor)
		if is_terminal_key {
			rex_queue_write(term, bytes)
			rex_flush_pending(term)
			return true
		}
		return true
	}
	return false
}

@(private)
rex_remove_at :: proc(e: ^Editor, index: int) {
	if index < 0 || index >= len(e.rex_terminals) {
		return
	}
	term := &e.rex_terminals[index]
	rex_flush_pending(term)
	if term.owned {
		_ = rex_client.disown_block(term.session_id, term.block_id)
	}
	delete(term.session_id, e.model.allocator)
	delete(term.block_id, e.model.allocator)
	delete(term.label, e.model.allocator)
	strings.builder_destroy(&term.pending)
	pty.destroy_grid(&term.grid)
	ordered_remove(&e.rex_terminals, index)
}

close_rex_terminal_session :: proc(e: ^Editor, workspace: model.Workspace_Id, buffer: model.Buffer_Id) {
	for term, i in e.rex_terminals {
		if term.open && term.workspace == workspace && term.buffer == buffer {
			rex_remove_at(e, i)
			return
		}
	}
}

close_rex_terminals_for_workspace :: proc(e: ^Editor, workspace: model.Workspace_Id) {
	for i := len(e.rex_terminals) - 1; i >= 0; i -= 1 {
		if e.rex_terminals[i].workspace == workspace {
			rex_remove_at(e, i)
		}
	}
}

destroy_all_rex_terminals :: proc(e: ^Editor) {
	for i := len(e.rex_terminals) - 1; i >= 0; i -= 1 {
		rex_remove_at(e, i)
	}
	clear(&e.rex_terminals)
}

@(private)
maybe_resize_rex :: proc(e: ^Editor, term: ^Rex_Terminal) {
	if term == nil || !term.open {
		return
	}
	want_cols, want_rows := terminal_view_cells(e)
	if term.owned {
		if want_cols == term.cols && want_rows == term.rows {
			return
		}
		rex_sync_size(e, term, force_refresh = true)
		return
	}
	// Not owned: follow remote size rarely — block_size is a blocking ~100ms CLI spawn.
	if term.last_size != {} && time.since(term.last_size) < REX_SIZE_CHECK_INTERVAL {
		return
	}
	term.last_size = time.now()
	if sz, ok := rex_client.block_size(term.session_id, term.block_id); ok {
		if sz.columns != term.cols || sz.rows != term.rows {
			term.cols = sz.columns
			term.rows = sz.rows
			term.dirty = true
			term.last_poll = {}
		}
	}
}

@(private)
poll_rex_terminals :: proc(e: ^Editor) {
	focus := focused_rex_terminal(e)
	for i := 0; i < len(e.rex_terminals); {
		term := &e.rex_terminals[i]
		if !term.open {
			rex_remove_at(e, i)
			continue
		}
		b := rex_session_buffer(e, term)
		if b == nil {
			rex_remove_at(e, i)
			continue
		}
		this_focused := focus != nil && focus == term
		if this_focused {
			maybe_resize_rex(e, term)
			rex_flush_pending(term)
		}
		navigating := this_focused && (e.vim.mode == .Normal || e.vim.mode == .Visual)
		if navigating {
			i += 1
			continue
		}
		// Local echo already painted; wait for the writer to finish before replacing the grid.
		if strings.builder_len(term.pending) > 0 || rex_client.writes_pending() {
			i += 1
			continue
		}
		if term.resized_at != {} && time.since(term.resized_at) < REX_RESIZE_SETTLE {
			i += 1
			continue
		}
		interval := REX_POLL_INTERVAL
		if term.write_at != {} && time.since(term.write_at) < 500 * time.Millisecond {
			interval = REX_POLL_AFTER_WRITE
		}
		if time.since(term.last_poll) < interval {
			i += 1
			continue
		}
		if rex_refresh_grid(e, term) {
			if e.vim.mode == .Insert || !navigating {
				pty.sync_buffer_from_grid(&term.grid, &b.text)
			}
		}
		i += 1
	}
}
