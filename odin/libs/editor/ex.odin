package editor

import "core:fmt"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:text/regex"
import "libs:buffer"
import "libs:model"

// The Vim command line (`:`). A small parser over what is used daily: line ranges, write/quit,
// edit, buffer delete, substitute, `set wrap`, `!cmd` and `:N`. Anything else is looked up as an
// editor command name (exact, else a unique prefix), so `:git.status` or `:workspace.sav` work.

EX_UNKNOWN_FMT :: "not an editor command: %s"

Quit_Request :: enum {
	None,
	// Quit unless File Buffers have unsaved edits (then warn).
	Quit,
	// Quit and discard unsaved edits.
	Force,
}

// Line range of a command (zero-based, inclusive); `set` is false when none was given.
@(private)
Ex_Range :: struct {
	first, last: int,
	set:         bool,
}

// `:` from Normal (empty line) or Visual (prefilled `'<,'>` for the selected lines).
@(private)
ex_start :: proc(e: ^Editor, b: ^buffer.Buffer) {
	clear(&e.vim.search_input)
	if e.vim.mode == .Visual {
		lo := min(e.vim.anchor, b.cursor)
		hi := max(e.vim.anchor, b.cursor)
		e.ex_visual_first, _ = buffer.line_col(b, lo)
		e.ex_visual_last, _ = buffer.line_col(b, hi)
		append(&e.vim.search_input, ..transmute([]u8)string("'<,'>"))
		exit_visual(e, b)
	}
	e.vim.pending_kind = .Ex_Command
}

// Enter on the command line.
@(private)
ex_commit :: proc(e: ^Editor) {
	line := strings.clone(string(e.vim.search_input[:]), context.temp_allocator)
	clear(&e.vim.search_input)
	e.vim.pending_kind = .None
	run_ex(e, line)
}

// Runs one command line. Exported for Plays and the command picker.
run_ex :: proc(e: ^Editor, text: string) {
	focused := model.focused_buffer(&e.model)
	line := strings.trim_space(text)
	line = strings.trim_left(line, ":")
	if len(line) == 0 || focused == nil {
		return
	}
	b := &focused.text
	rng, rest := ex_parse_range(e, b, line)
	rest = strings.trim_left_space(rest)
	if len(rest) == 0 {
		if rng.set {
			// `:42` jumps to line 42.
			move_to(e, b, first_non_blank(b, buffer.offset_of_line(b, rng.last)))
			ensure_cursor_visible(e, focused)
		}
		return
	}
	if rest[0] == '!' {
		ex_shell(e, strings.trim_space(rest[1:]))
		return
	}
	// Command name: letters (plus `.`/`-`/`_` for editor command names), then `!`, then the argument.
	name_end := 0
	for name_end < len(rest) && is_ex_name_byte(rest[name_end]) {
		name_end += 1
	}
	name := rest[:name_end]
	arg := rest[name_end:]
	bang := strings.has_prefix(arg, "!")
	if bang {
		arg = arg[1:]
	}
	arg = strings.trim_space(arg)

	switch name {
	case "w", "write":
		if len(arg) > 0 {
			log_message(e, "w: writing to another path is not supported; use :e to open it")
			return
		}
		save_focused(e)
	case "wa", "wall":
		workspace_save(e)
	case "q", "quit", "bd", "bdelete", "close":
		ex_close(e, focused, bang)
	case "wq", "x", "xit", "exit":
		if (focused.kind != .File && focused.kind != .Directory) || save_focused(e) {
			ex_close(e, model.focused_buffer(&e.model), bang)
		}
	case "qa", "qall", "quitall", "cq":
		e.quit_request = .Force if bang else .Quit
	case "wqa", "wqall", "xa", "xall":
		workspace_save(e)
		e.quit_request = .Force if bang else .Quit
	case "e", "edit":
		ex_edit(e, focused, arg, bang)
	case "s", "substitute":
		if !rng.set {
			line_no, _ := buffer.line_col(b, b.cursor)
			rng = {line_no, line_no, true}
		}
		ex_substitute(e, focused, rng, arg)
	case "rename", "LspRename":
		lsp_rename(e, arg)
	case "LspInstall", "lspinstall", "lsp-install":
		lsp_install_by_name(e, arg)
	case "DapInstall", "dapinstall", "dap-install":
		dap_install_by_name(e, arg)
	case "debug":
		debug_start(e, arg)
	case "DebugAttach", "debugattach":
		_ = debug_attach(e, arg)
	case "DebugWatch", "debugwatch":
		debug_expressions_add(e, arg)
	case "DebugEval", "debugeval":
		debug_eval(e, arg)
	case "DebugBpCondition", "debugbpcondition":
		debug_breakpoint_set_condition(e, arg)
	case "DebugBpHitCondition", "debugbphitcondition":
		debug_breakpoint_set_hit_condition(e, arg)
	case "DebugBpLogMessage", "debugbplogmessage":
		debug_breakpoint_set_log_message(e, arg)
	case "DbConnect", "dbconnect":
		db_connect_ex(e, arg)
	case "noh", "nohlsearch":
	case "set", "se":
		ex_set(e, focused, arg)
	case:
		if command, aliased := ex_alias(name); aliased {
			ex_run_alias(e, command, arg)
			return
		}
		ex_run_named(e, rest)
	}
}

// Vim-style names for picker and pane commands (Rust `user/commandline.rs`). One table instead of
// one registered command per spelling, so `:b`, `:ls` and `:buffers` cannot drift apart.
@(private)
ex_alias :: proc(name: string) -> (command: string, ok: bool) {
	switch name {
	case "b", "buffer", "buffers", "ls":
		return "picker.buffers", true
	case "files", "find", "fin":
		return "workspace.list-files", true
	case "projects", "project":
		return "workspace.switch", true
	case "search", "grep":
		return "workspace.search", true
	case "commands":
		return "picker.commands", true
	case "sp", "split":
		return "pane.split-horizontal", true
	case "vs", "vsplit":
		return "pane.split-vertical", true
	case "format", "fmt":
		return "lsp.format", true
	case "term", "terminal":
		return "terminal.popup", true
	}
	return "", false
}

// Runs an aliased command. An argument becomes the picker's query, so `:find main` and
// `:search TODO` open already filtered; `:b name` switches straight to the buffer when only one
// matches, as Vim's `:b` does.
@(private)
ex_run_alias :: proc(e: ^Editor, command, arg: string) {
	if !run_command(e, command) || len(arg) == 0 || !picker_open(e) {
		return
	}
	set_picker_query(e, arg)
	if e.picker.source == .Buffers && len(picker_rows(e)) == 1 {
		select_picker_row(e)
	}
}

@(private)
is_ex_name_byte :: proc(c: u8) -> bool {
	return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '.' || c == '-' || c == '_' || c >= '0' && c <= '9'
}

// Parses `%`, `'<,'>`, `N`, `N,M`, `.`, `$` and `.+N` / `$-N` at the start of `line`.
@(private)
ex_parse_range :: proc(e: ^Editor, b: ^buffer.Buffer, line: string) -> (rng: Ex_Range, rest: string) {
	rest = line
	last_line := buffer.line_count(b) - 1
	if strings.has_prefix(rest, "%") {
		return {0, last_line, true}, rest[1:]
	}
	if strings.has_prefix(rest, "'<,'>") {
		return {e.ex_visual_first, e.ex_visual_last, true}, rest[5:]
	}
	first, ok := ex_parse_address(b, &rest)
	if !ok {
		return {}, line
	}
	rng = {first, first, true}
	if strings.has_prefix(rest, ",") {
		rest = rest[1:]
		if second, second_ok := ex_parse_address(b, &rest); second_ok {
			rng.last = second
		}
	}
	rng.first = clamp(rng.first, 0, last_line)
	rng.last = clamp(rng.last, 0, last_line)
	if rng.last < rng.first {
		rng.first, rng.last = rng.last, rng.first
	}
	return rng, rest
}

// One address: a 1-based number, `.` or `$`, optionally followed by `+N` / `-N`.
@(private)
ex_parse_address :: proc(b: ^buffer.Buffer, s: ^string) -> (line: int, ok: bool) {
	rest := s^
	current, _ := buffer.line_col(b, b.cursor)
	switch {
	case strings.has_prefix(rest, "."):
		line, rest = current, rest[1:]
	case strings.has_prefix(rest, "$"):
		line, rest = buffer.line_count(b) - 1, rest[1:]
	case len(rest) > 0 && rest[0] >= '0' && rest[0] <= '9':
		n := 0
		for n < len(rest) && rest[n] >= '0' && rest[n] <= '9' {
			n += 1
		}
		value, _ := strconv.parse_int(rest[:n])
		line, rest = value - 1, rest[n:]
	case len(rest) > 0 && (rest[0] == '+' || rest[0] == '-'):
		line = current
	case:
		return 0, false
	}
	for len(rest) > 0 && (rest[0] == '+' || rest[0] == '-') {
		sign := 1 if rest[0] == '+' else -1
		rest = rest[1:]
		n := 0
		for n < len(rest) && rest[n] >= '0' && rest[n] <= '9' {
			n += 1
		}
		delta := 1
		if n > 0 {
			delta, _ = strconv.parse_int(rest[:n])
		}
		line += sign * delta
		rest = rest[n:]
	}
	s^ = rest
	return line, true
}

// `:q` / `:bd`: closes the Buffer; `!` discards unsaved edits without the second-close warning.
@(private)
ex_close :: proc(e: ^Editor, b: ^model.Buffer, force: bool) {
	workspace := model.active_workspace(&e.model)
	if b == nil || workspace == nil {
		return
	}
	if !buffer_closable(b.kind) {
		close_popup_focused(e)
		return
	}
	if force {
		e.close_confirm = {workspace.id, b.id, b.text.edit_gen}
	}
	close_buffer_id(e, b.id)
}

// `:e path` opens (relative paths resolve against the Project Workspace root, else the file's
// directory); `:e!` reloads the focused file from disk, dropping unsaved edits.
@(private)
ex_edit :: proc(e: ^Editor, focused: ^model.Buffer, arg: string, bang: bool) {
	if len(arg) == 0 {
		if focused.kind != .File {
			return
		}
		if model.buffer_dirty(focused) && !bang {
			log_message(e, fmt.tprintf(UNSAVED_CLOSE_FMT, focused.name))
			return
		}
		if data, ok := read_file_text(focused.path); ok {
			load_file_buffer(focused, data)
			refresh_highlight(e, focused)
		}
		return
	}
	path := arg
	if !filepath.is_abs(path) {
		base := ""
		if workspace := model.active_workspace(&e.model); workspace != nil && len(workspace.root) > 0 {
			base = workspace.root
		} else if focused.kind == .File {
			base = filepath.dir(focused.path)
		}
		if len(base) > 0 {
			path, _ = filepath.join({base, arg}, context.temp_allocator)
		}
	}
	if !open_file(e, path) {
		log_message(e, fmt.tprintf("e: cannot open %s", path))
	}
}

// `:set wrap` / `:set nowrap` (the only option worth a command today).
@(private)
ex_set :: proc(e: ^Editor, focused: ^model.Buffer, arg: string) {
	switch arg {
	case "wrap":
		focused.line_wrap = true
	case "nowrap":
		focused.line_wrap = false
	case "wrap!", "invwrap":
		focused.line_wrap = !focused.line_wrap
	case:
		log_message(e, fmt.tprintf("set: unknown option %s", arg))
	}
}

// `:!cmd`: runs `cmd` through the platform shell in a Command Stream Popup.
@(private)
ex_shell :: proc(e: ^Editor, command: string) {
	if len(command) == 0 {
		return
	}
	cwd := ""
	if workspace := model.active_workspace(&e.model); workspace != nil {
		cwd = workspace.root
	}
	when ODIN_OS == .Windows {
		launch_external_command(e, "cmd.exe", []string{"/C", command}, cwd)
	} else {
		launch_external_command(e, "/bin/sh", []string{"-c", command}, cwd)
	}
}

// An editor command by exact name, else by unique prefix.
@(private)
ex_run_named :: proc(e: ^Editor, text: string) {
	name := text
	if space := strings.index_byte(text, ' '); space >= 0 {
		name = text[:space]
	}
	match := ""
	matches := 0
	for cmd in e.commands {
		if cmd.name == name {
			run_command(e, cmd.name)
			return
		}
		if strings.has_prefix(cmd.name, name) {
			match = cmd.name
			matches += 1
		}
	}
	if matches == 1 {
		run_command(e, match)
		return
	}
	log_message(e, fmt.tprintf(EX_UNKNOWN_FMT, name))
}

// `:[range]s/pattern/replacement/[gi]`: regex substitution line by line. `&` and `\1`–`\9` in the
// replacement insert the match and its groups. Any delimiter works (`s#a#b#`). One undo step.
@(private)
ex_substitute :: proc(e: ^Editor, focused: ^model.Buffer, rng: Ex_Range, arg: string) {
	if len(arg) < 2 {
		log_message(e, "s: usage :s/pattern/replacement/[gi]")
		return
	}
	delim := arg[0]
	parts := split_unescaped(arg[1:], delim)
	if len(parts) < 1 || len(parts[0]) == 0 {
		log_message(e, "s: empty pattern")
		return
	}
	pattern := parts[0]
	replacement := parts[1] if len(parts) > 1 else ""
	flags_text := parts[2] if len(parts) > 2 else ""
	global := strings.contains_rune(flags_text, 'g')
	flags: regex.Flags
	if strings.contains_rune(flags_text, 'i') {
		flags += {.Case_Insensitive}
	}
	re, err := regex.create(pattern, flags, context.temp_allocator, context.temp_allocator)
	if err != nil {
		log_message(e, fmt.tprintf("s: bad pattern %s", pattern))
		return
	}
	b := &focused.text
	capture := regex.preallocate_capture(context.temp_allocator)
	anchored := strings.has_prefix(pattern, "^")
	replaced := 0
	buffer.begin_group(b)
	defer buffer.end_group(b)
	for line in rng.first ..= rng.last {
		start := buffer.offset_of_line(b, line)
		if start < 0 {
			break
		}
		text, _ := buffer.text_slice(b, start, buffer.line_end(b, start), context.temp_allocator)
		out := strings.builder_make(context.temp_allocator)
		at := 0
		changed := false
		for at <= len(text) {
			groups, ok := regex.match_with_preallocated_capture(re, text[at:], &capture, context.temp_allocator)
			if !ok {
				break
			}
			m_start := at + capture.pos[0][0]
			m_end := at + capture.pos[0][1]
			strings.write_string(&out, text[at:m_start])
			write_replacement(&out, replacement, capture.groups[:groups])
			changed = true
			replaced += 1
			if m_end == m_start {
				// Empty match: copy one character to make progress.
				if m_end < len(text) {
					strings.write_byte(&out, text[m_end])
				}
				at = m_end + 1
			} else {
				at = m_end
			}
			if !global || anchored {
				break
			}
		}
		if !changed {
			continue
		}
		if at < len(text) {
			strings.write_string(&out, text[at:])
		}
		buffer.delete_range(b, start, start + len(text))
		buffer.insert(b, start, strings.to_string(out))
	}
	if replaced == 0 {
		log_message(e, fmt.tprintf("s: pattern not found: %s", pattern))
		return
	}
	last := buffer.offset_of_line(b, rng.last)
	buffer.set_cursor(b, first_non_blank(b, max(last, 0)))
	settle_normal(e, b)
}

// Splits on unescaped `delim`; `\delim` becomes `delim`, other escapes stay for the regex.
@(private)
split_unescaped :: proc(s: string, delim: u8) -> []string {
	parts: [dynamic]string
	parts.allocator = context.temp_allocator
	cur := strings.builder_make(context.temp_allocator)
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == '\\' && i + 1 < len(s) && s[i + 1] == delim {
			strings.write_byte(&cur, delim)
			i += 1
			continue
		}
		if c == delim {
			append(&parts, strings.clone(strings.to_string(cur), context.temp_allocator))
			strings.builder_reset(&cur)
			continue
		}
		strings.write_byte(&cur, c)
	}
	append(&parts, strings.clone(strings.to_string(cur), context.temp_allocator))
	return parts[:]
}

@(private)
write_replacement :: proc(out: ^strings.Builder, replacement: string, groups: []string) {
	for i := 0; i < len(replacement); i += 1 {
		c := replacement[i]
		switch {
		case c == '&' && len(groups) > 0:
			strings.write_string(out, groups[0])
		case c == '\\' && i + 1 < len(replacement):
			next := replacement[i + 1]
			i += 1
			switch {
			case next >= '0' && next <= '9':
				if g := int(next - '0'); g < len(groups) {
					strings.write_string(out, groups[g])
				}
			case next == 'n':
				strings.write_byte(out, '\n')
			case next == 't':
				strings.write_byte(out, '\t')
			case:
				strings.write_byte(out, next)
			}
		case:
			strings.write_byte(out, c)
		}
	}
}

// Takes the pending quit request (the app acts on it after input).
take_quit_request :: proc(e: ^Editor) -> Quit_Request {
	request := e.quit_request
	e.quit_request = .None
	return request
}

// Ex names completed by Tab on the `:` line, besides the aliases and the editor commands.
@(private)
EX_NAMES := [?]string{"w", "write", "wa", "wall", "q", "quit", "bd", "bdelete", "close", "wq", "x", "xit", "exit", "qa", "qall", "quitall", "wqa", "xa", "e", "edit", "s", "substitute", "rename", "debug", "noh", "nohlsearch", "set"}

@(private)
EX_ALIAS_NAMES := [?]string{"b", "buffer", "buffers", "ls", "files", "find", "projects", "project", "search", "grep", "commands", "sp", "split", "vs", "vsplit", "format", "fmt", "term", "terminal"}

// Tab / Shift+Tab on the `:` line: cycles the command names that start with what was typed
// (Ex names and aliases first, then editor commands). Only the command name completes.
ex_complete :: proc(e: ^Editor, forward: bool) {
	typed := string(e.vim.search_input[:])
	if strings.contains_rune(typed, ' ') {
		return
	}
	if typed != e.vim.ex_complete_shown || len(e.vim.ex_complete_shown) == 0 {
		delete(e.vim.ex_complete_base)
		e.vim.ex_complete_base = strings.clone(typed)
		e.vim.ex_complete_index = -1
	}
	base := e.vim.ex_complete_base
	matches := make([dynamic]string, context.temp_allocator)
	for name in EX_NAMES {
		if strings.has_prefix(name, base) {
			append(&matches, name)
		}
	}
	for name in EX_ALIAS_NAMES {
		if strings.has_prefix(name, base) {
			append(&matches, name)
		}
	}
	for cmd in e.commands {
		if strings.has_prefix(cmd.name, base) {
			append(&matches, cmd.name)
		}
	}
	if len(matches) == 0 {
		return
	}
	n := len(matches)
	switch {
	case e.vim.ex_complete_index < 0:
		e.vim.ex_complete_index = 0 if forward else n - 1
	case forward:
		e.vim.ex_complete_index = (e.vim.ex_complete_index + 1) % n
	case:
		e.vim.ex_complete_index = (e.vim.ex_complete_index + n - 1) % n
	}
	choice := matches[e.vim.ex_complete_index]
	clear(&e.vim.search_input)
	append(&e.vim.search_input, ..transmute([]u8)choice)
	delete(e.vim.ex_complete_shown)
	e.vim.ex_complete_shown = strings.clone(choice)
}
