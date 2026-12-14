package editor

import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:git"
import "libs:input"
import "libs:model"

// What a picker lists and what selecting a row does.
Picker_Source :: enum {
	// Registered Plugin commands; selecting a row runs the command.
	Commands,
	// Scratch, File, Browser, Terminal and ACP Buffers of the active Workspace; selecting focuses.
	Buffers,
	// Open Workspaces in Workspace Dock order; selecting a row switches to it.
	Workspaces,
	// Edit groups of the focused Buffer's undo history; selecting a row reverts to that state.
	Undo_Tree,
	// Git-visible files of the active Project Workspace; selecting a row opens the File Buffer.
	Files,
	// The Mark List; selecting a row opens that Project Workspace.
	Marks,
	// Git projects discovered under the project roots; selecting a row opens a Project Workspace.
	Projects,
	// Git worktrees of the active Project Workspace; selecting a row opens one as a Workspace.
	Worktrees,
	// Every line of the Project Workspace's tracked files; the filter is the search.
	Search,
	// Closable Buffers of the active Workspace; selecting a row closes that Buffer.
	Close_Buffers,
	// Open Project Workspaces; selecting a row closes that Workspace.
	Delete_Workspaces,
	// Language Server diagnostics; selecting a row jumps to it.
	Diagnostics,
	// The quickfix list; selecting a row jumps to it. `quickfix.toggle-mark` marks rows.
	Quickfix,
	// Bundled Nerd Font symbols; selecting a row copies the glyph to the clipboard.
	Icon_Fonts,
	// Themes in `themes/`; moving previews, selecting keeps and saves the theme.
	Themes,
	// ACP client catalog; selecting a row starts a session with that client.
	Acp_Clients,
	// Open ACP sessions; selecting a row focuses that ACP Buffer.
	Acp_Sessions,
	// Options of an agent's permission request; closing without a choice denies it.
	Acp_Permission,
	// Modes and models the focused ACP session's agent offers; selecting a row switches to it.
	Acp_Modes,
	Acp_Models,
	// Slash commands matching the prompt's `/token`; selecting a row completes it.
	Acp_Slash,
	// Git-visible files for an `@` mention in the ACP input; selecting inserts `@path `.
	Acp_File,
	// Language Server code actions at the cursor; selecting one applies it.
	Lsp_Code_Actions,
	// Document or workspace symbols; selecting one jumps to it.
	Lsp_Symbols,
	// Browser bookmarks; selecting a row opens a browser Buffer for the URL.
	Bookmarks,
	// Registered tree-sitter languages, installed ones marked; selecting a row installs (or
	// updates) that grammar.
	Grammars,
	// Catalog Language Servers that have an install recipe; selecting a row installs (or updates)
	// that server.
	Lsp_Install,
	// Catalog Debug Adapters that have an install recipe; selecting a row installs (or updates)
	// that adapter.
	Dap_Install,
	// Debug launch configs (project / recent / inferred); selecting starts that session.
	Dap_Configs,
	// Every active key binding (chord, command, mode); selecting a row runs the command.
	Keybindings,
	// Git branches, commits or remotes; selecting a row applies `Editor.git.ref_action`.
	Git_Refs,
	// `/` and `?`: lines of the target Buffer matching the query; selecting jumps to the match.
	Buffer_Search,
	// Rex terminal blocks in this Workspace's Rex session only.
	Rex_Blocks,
}

// Sentinel `index` for the "+ Create New" row in workspace.switch / workspace.new.
CREATE_NEW_WORKSPACE_INDEX :: -3
CREATE_NEW_WORKSPACE_LABEL :: "+ Create New"
// Sentinel for "+ new worktree" in workspace.dashboard.
WORKTREE_CREATE_INDEX :: -4
WORKTREE_CREATE_LABEL :: "+ new worktree"

// One selectable row. `label` views User Library or model memory, valid while the picker is open.
Picker_Row :: struct {
	label:     string,
	// Optional static seti/codicon fringe glyph (not owned).
	icon:      string,
	// Command to run when selected (Commands source).
	command:   string,
	// Buffer to focus when selected (Buffers source).
	buffer:    model.Buffer_Id,
	// Index of the Workspace to switch to (Workspaces source).
	workspace: int,
	// Edit groups to undo to reach this row's state; -1 for a row that does nothing (Undo_Tree source).
	undo_steps: int,
	// Absolute path to open when selected (Files source and the sources below).
	path:      string,
	// Zero-based position in `path` (Search, Diagnostics); `line` -1 marks an inert row.
	line:      int,
	col:       int,
	// Source-specific index: quickfix entry, ACP client or session; CREATE_NEW_WORKSPACE_INDEX for create.
	index:     int,
	// Non-selectable horizontal rule between open and unopened workspace sections.
	divider:   bool,
	// Optional preview body (owned via `Picker.owned` or static). Empty → host builds from path/buffer.
	preview:   string,
}

// Picker state. Rows are the filtered view; `items` is the full unfiltered list.
Picker :: struct {
	open:      bool,
	source:    Picker_Source,
	items:     [dynamic]Picker_Row,
	rows:      [dynamic]Picker_Row,
	selected:  int,
	scroll:    int,
	page_size: int,
	query:     string,
	buffer:    model.Buffer_Id,
	// The Buffer an Undo_Tree picker was opened for.
	target:    model.Buffer_Id,
	// Row labels / paths the picker allocated itself.
	owned:     [dynamic]string,
	// Hosted Popup state under a picker overlay (multi-buffer restore on close).
	restore_active: bool,
	restore_buffer: model.Buffer_Id,
	restore_kind:   model.Popup_Kind,
	restore_title:  string,
	// Preview pane (Rust `show_preview` overlays): cached text + optional treesitter spans.
	show_preview:          bool,
	preview_selected:      int,
	preview_text:          string,
	preview_body_start:    int, // byte offset of first content line after optional path header
	preview_language:      string, // static language id for highlight; empty → path lookup
	preview_spans:         [dynamic]model.Highlight_Span,
	preview_spans_ready:   bool,
}

PICKER_BUFFER_NAME :: "*picker*"
DEFAULT_PICKER_PAGE :: 12

// Opens a picker of `source` in the Popup and focuses it with the first row selected.
open_picker :: proc(e: ^Editor, source: Picker_Source) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	clear_picker_rows(e)
	title: string
	switch source {
	case .Commands:
		title = "commands"
		for cmd in e.commands {
			label := cmd.name
			// Skip empty or name-echo descriptions so the picker never shows `foo  foo`.
			if len(cmd.description) > 0 && cmd.description != cmd.name {
				label = picker_own_printf(e, "%s  %s", cmd.name, cmd.description)
			}
			append(&e.picker.items, Picker_Row{label = label, command = cmd.name})
		}
	case .Buffers:
		title = "buffers"
		for &b in workspace.buffers {
			if b.kind == .Scratch ||
			   b.kind == .File ||
			   b.kind == .Image ||
			   b.kind == .Pdf ||
			   b.kind == .Browser ||
			   b.kind == .Terminal ||
			   b.kind == .Rex ||
			   b.kind == .Acp {
				append(&e.picker.items, make_buffer_picker_row(e, &b, dirty = false))
			}
		}
	case .Workspaces:
		title = "workspaces"
		project_discovery_for_picker(e)
	case .Undo_Tree:
		title = "undo tree"
		if pane := model.active_pane(workspace); pane != nil {
			e.picker.target = pane.buffer
			if target := model.find_buffer(workspace, pane.buffer); target != nil {
				fill_undo_tree_rows(e, &target.text)
			}
		}
		if len(e.picker.items) == 0 {
			append(&e.picker.items, Picker_Row{label = UNDO_TREE_EMPTY_LABEL, undo_steps = -1})
		}
	case .Files:
		title = "files"
		fill_workspace_file_rows(e, workspace)
		if len(e.picker.items) == 0 {
			label := strings.clone("(no files)", e.model.allocator)
			append(&e.picker.owned, label)
			append(&e.picker.items, Picker_Row{label = label})
		}
	case .Marks:
		title = "marks"
	case .Projects:
		title = "projects"
		project_discovery_for_picker(e)
	case .Worktrees:
		title = "worktrees"
	case .Search:
		title = "search"
	case .Close_Buffers:
		title = "close buffer"
	case .Delete_Workspaces:
		title = "delete workspace"
	case .Diagnostics:
		title = "diagnostics"
	case .Quickfix:
		title = "quickfix"
	case .Icon_Fonts:
		title = "icons"
	case .Themes:
		title = "themes"
	case .Acp_Clients:
		title = "acp clients"
	case .Acp_Sessions:
		title = "ACP Sessions"
	case .Acp_Permission:
		title = "agent asks permission"
	case .Acp_Modes:
		title = "acp modes"
	case .Acp_Models:
		title = "acp models"
	case .Acp_Slash:
		title = "acp slash commands"
	case .Acp_File:
		title = "acp files"
	case .Lsp_Code_Actions:
		title = "code actions"
	case .Lsp_Symbols:
		title = "symbols"
	case .Bookmarks:
		title = "bookmarks"
	case .Grammars:
		title = "tree-sitter grammars"
	case .Lsp_Install:
		title = "install language server"
	case .Dap_Install:
		title = "install debug adapter"
	case .Dap_Configs:
		title = "debug configurations"
	case .Buffer_Search:
		title = "Search /" if e.buffer_search.forward else "Search ?"
	case .Keybindings:
		title = "key bindings"
		fill_keybinding_rows(e)
	case .Git_Refs:
		title = git_ref_picker_title(e)
	case .Rex_Blocks:
		title = "rex blocks"
	}
	fill_command_picker_rows(e, workspace, source)

	id := picker_buffer(e, workspace)
	// Stash hosted Popup so Escape can restore multi-buffer hosts (Rust picker overlay).
	delete(e.picker.restore_title)
	e.picker.restore_title = ""
	e.picker.restore_active = false
	if workspace.popup.open && workspace.popup.kind != .Picker && len(workspace.popup.buffers) > 0 {
		e.picker.restore_active = true
		e.picker.restore_buffer = workspace.popup.buffer
		e.picker.restore_kind = workspace.popup.kind
		e.picker.restore_title = strings.clone(workspace.popup.title)
	}
	if !model.open_popup(&e.model, workspace, title, id, .Picker) {
		return false
	}
	e.picker.open = true
	e.picker.source = source
	e.picker.buffer = id
	e.picker.page_size = DEFAULT_PICKER_PAGE
	e.picker.show_preview = picker_source_shows_preview(source)
	clear_picker_preview(e)
	set_picker_query(e, "")
	refresh_picker_preview(e)
	return true
}

// Moves the selection by `delta` rows within the filtered list; keeps the row on-screen.
// Dividers are skipped so j/k and arrows never land on the section rule.
// Edges wrap (Ctrl+P on first → last, Ctrl+N on last → first), matching Rust PickerSession.
picker_move :: proc(e: ^Editor, delta: int) {
	if !e.picker.open || len(e.picker.rows) == 0 {
		return
	}
	n := len(e.picker.rows)
	step := 1 if delta > 0 else -1
	steps := abs(delta)
	next := e.picker.selected
	for _ in 0 ..< steps {
		candidate := next
		moved := false
		for _ in 0 ..< n {
			candidate += step
			if candidate < 0 {
				candidate = n - 1
			} else if candidate >= n {
				candidate = 0
			}
			if !e.picker.rows[candidate].divider {
				next = candidate
				moved = true
				break
			}
		}
		if !moved {
			break
		}
	}
	e.picker.selected = next
	ensure_picker_scroll(e)
	sync_picker_cursor(e)
	refresh_picker_preview(e)
}

// Pages the selection by roughly one visible window.
picker_page :: proc(e: ^Editor, delta_pages: int) {
	step := e.picker.page_size if e.picker.page_size > 0 else DEFAULT_PICKER_PAGE
	picker_move(e, delta_pages * step)
}

// Closes the picker without selecting; restores hosted Popup buffers when present.
close_picker :: proc(e: ^Editor) {
	if !e.picker.open {
		return
	}
	workspace := model.active_workspace(&e.model)
	clear_picker_rows(e)
	e.picker.open = false
	if workspace == nil {
		return
	}
	if e.picker.restore_active && len(workspace.popup.buffers) > 0 {
		active := e.picker.restore_buffer
		found := false
		for id in workspace.popup.buffers {
			if id == active {
				found = true
				break
			}
		}
		if !found {
			active = workspace.popup.buffers[len(workspace.popup.buffers) - 1]
		}
		if len(workspace.popup.title) > 0 {
			delete(workspace.popup.title, e.model.allocator)
		}
		workspace.popup.open = true
		workspace.popup.focused = true
		workspace.popup.buffer = active
		workspace.popup.kind = e.picker.restore_kind
		workspace.popup.title = strings.clone(e.picker.restore_title, e.model.allocator)
	} else {
		model.close_popup(workspace)
	}
	delete(e.picker.restore_title)
	e.picker.restore_title = ""
	e.picker.restore_active = false
}

// Selects filtered row `index` and accepts it (Enter). Used by mouse row clicks.
// False when the picker is closed, the index is out of range, or the row is a divider.
picker_activate_row :: proc(e: ^Editor, index: int) -> bool {
	if !e.picker.open || index < 0 || index >= len(e.picker.rows) {
		return false
	}
	if e.picker.rows[index].divider {
		return false
	}
	e.picker.selected = index
	ensure_picker_scroll(e)
	sync_picker_cursor(e)
	refresh_picker_preview(e)
	return select_picker_row(e)
}

// Closes the picker and applies the selected row: runs its command or focuses its Buffer.
// False when nothing is selected.
select_picker_row :: proc(e: ^Editor) -> bool {
	row, ok := picker_selected_row(e)
	if e.picker.open && e.picker.source == .Bookmarks {
		// The bookmark picker is also the URL prompt: the query matters even without a row.
		query := strings.clone(e.picker.query, context.temp_allocator)
		target := e.picker.target
		row.path = strings.clone(row.path, context.temp_allocator)
		close_picker(e)
		return select_bookmark(e, query, row, ok, target)
	}
	if e.picker.open && e.picker.source == .Files && (!ok || len(row.path) == 0) {
		// No file matches (or only the `(no files)` placeholder): the query is a path to create.
		// Rust wires this as a per-picker `submit_action` fallback on every overlay; only the
		// Files picker needs it, so it lives here. Unlike Rust, a refused path leaves the picker
		// open with the query intact so it can be corrected; the reason is logged.
		query := strings.clone(e.picker.query, context.temp_allocator)
		if len(strings.trim_space(query)) == 0 {
			return false
		}
		path, rel, valid := workspace_file_path(e, query)
		if !valid {
			return false
		}
		close_picker(e)
		return create_workspace_file(e, path, rel)
	}
	if !ok {
		return false
	}
	source := e.picker.source
	target := e.picker.target
	query := strings.clone(e.picker.query, context.temp_allocator)
	// Rows view memory the picker frees on close; keep what the selection needs.
	row.label = strings.clone(row.label, context.temp_allocator)
	row.path = strings.clone(row.path, context.temp_allocator)
	row.preview = strings.clone(row.preview, context.temp_allocator)
	close_picker(e)
	switch source {
	case .Commands:
		return run_command(e, row.command)
	case .Buffers:
		return model.focus_buffer(model.active_workspace(&e.model), row.buffer)
	case .Workspaces:
		if row.divider {
			return true
		}
		if row.index == CREATE_NEW_WORKSPACE_INDEX {
			return begin_workspace_create(e)
		}
		// Open Workspaces switch; known projects open as a Project Workspace.
		if row.workspace >= 0 {
			return switch_workspace(e, row.workspace)
		}
		return len(row.path) > 0 && open_project_workspace(e, row.path)
	case .Undo_Tree:
		return row.undo_steps < 0 || undo_tree_revert(e, target, row.undo_steps)
	case .Files:
		return len(row.path) > 0 && open_file(e, row.path)
	case .Worktrees:
		if row.index == WORKTREE_CREATE_INDEX {
			root := active_project_root(e, "workspace.dashboard")
			if len(root) == 0 {
				return false
			}
			return open_git_worktree_dashboard_create(e, root)
		}
		return len(row.path) > 0 && open_project_workspace(e, row.path)
	case .Marks, .Projects, .Search, .Close_Buffers, .Delete_Workspaces, .Diagnostics, .Quickfix,
	     .Icon_Fonts, .Themes, .Acp_Clients, .Acp_Sessions, .Acp_Permission, .Acp_Modes, .Acp_Models, .Acp_Slash,
	     .Acp_File, .Lsp_Code_Actions, .Lsp_Symbols, .Bookmarks, .Dap_Install, .Dap_Configs, .Rex_Blocks:
		return select_command_picker_row(e, source, row)
	case .Grammars:
		return len(row.path) > 0 && grammar_install(e, row.path)
	case .Lsp_Install:
		return len(row.path) > 0 && lsp_install_server(e, row.path)
	case .Buffer_Search:
		return select_buffer_search_row(e, row, query, target)
	case .Keybindings:
		return run_command(e, row.command)
	case .Git_Refs:
		return select_git_ref_row(e, row)
	}
	return false
}

// Appends UTF-8 text to the filter query and refilters.
picker_append_query :: proc(e: ^Editor, text: string) {
	if !e.picker.open || len(text) == 0 {
		return
	}
	combined := strings.concatenate({e.picker.query, text}, e.model.allocator)
	delete(e.picker.query, e.model.allocator)
	e.picker.query = combined
	refilter_picker(e)
}

// Deletes the last character of the filter query.
picker_backspace_query :: proc(e: ^Editor) {
	if !e.picker.open || len(e.picker.query) == 0 {
		return
	}
	q := e.picker.query
	// Drop last UTF-8 codepoint.
	i := len(q)
	for i > 0 {
		i -= 1
		if q[i] < 0x80 || q[i] >= 0xc0 {
			break
		}
	}
	set_picker_query(e, q[:i])
}

picker_query :: proc(e: ^Editor) -> string {
	return e.picker.query
}

picker_scroll :: proc(e: ^Editor) -> int {
	return e.picker.scroll
}

// Visible row capacity used when scrolling; updated by the shell each frame.
picker_set_page_size :: proc(e: ^Editor, page_size: int) {
	if page_size > 0 {
		e.picker.page_size = page_size
		ensure_picker_scroll(e)
	}
}

@(private)
set_picker_query :: proc(e: ^Editor, query: string) {
	delete(e.picker.query, e.model.allocator)
	e.picker.query = strings.clone(query, e.model.allocator)
	refilter_picker(e)
}

@(private)
refilter_picker :: proc(e: ^Editor) {
	if e.picker.source == .Buffer_Search {
		// The query is the search, not a filter over fixed rows.
		fill_buffer_search_rows(e)
		refresh_picker_buffer(e)
		sync_picker_cursor(e)
		refresh_picker_preview(e)
		return
	}
	if e.picker.source == .Search && e.picker.query != e.search.results_query && !e.search_refilling {
		// Project search runs per query: start it and show the placeholder until it answers.
		e.search_refilling = true
		picker_refill(e)
		e.search_refilling = false
		return
	}
	// Acp_Slash / Acp_File: items are already filtered from the ACP input; picker.query is only
	// mirrored so the `>` line can show the typed fragment (refiltering would drop placeholders).
	if e.picker.source == .Acp_Slash || e.picker.source == .Acp_File {
		clear(&e.picker.rows)
		append(&e.picker.rows, ..e.picker.items[:])
		e.picker.selected = first_selectable_picker_row(e)
		e.picker.scroll = 0
		refresh_picker_buffer(e)
		sync_picker_cursor(e)
		refresh_picker_preview(e)
		return
	}
	clear(&e.picker.rows)
	q := strings.to_lower(e.picker.query, context.temp_allocator)
	if len(strings.trim_space(q)) == 0 {
		append(&e.picker.rows, ..e.picker.items[:])
	} else {
		// Best matches first; equal scores keep the source order. Dividers never match a query.
		Scored :: struct {
			score: int,
			index: int,
		}
		scored: [dynamic]Scored
		scored.allocator = context.temp_allocator
		for item, i in e.picker.items {
			if item.divider {
				continue
			}
			if score, ok := picker_score(item.label, q); ok {
				append(&scored, Scored{score, i})
			}
		}
		slice.stable_sort_by(scored[:], proc(a, b: Scored) -> bool {
			return a.score > b.score
		})
		for s in scored {
			append(&e.picker.rows, e.picker.items[s.index])
		}
	}
	e.picker.selected = first_selectable_picker_row(e)
	e.picker.scroll = 0
	refresh_picker_buffer(e)
	sync_picker_cursor(e)
	refresh_picker_preview(e)
}

@(private)
first_selectable_picker_row :: proc(e: ^Editor) -> int {
	for row, i in e.picker.rows {
		if !row.divider {
			return i
		}
	}
	return 0
}

@(private)
picker_label_matches :: proc(label, query_lower: string) -> bool {
	_, ok := picker_score(label, query_lower)
	return ok
}

// fzy-style score of `label` for a lower-case query. Every space-separated term must match as a
// subsequence (runes, so non-ASCII queries work); contiguous substrings, matches at word starts
// (after / \ _ - . space, or a lower→upper change) and early matches score higher, gaps cost.
picker_score :: proc(label, query_lower: string) -> (score: int, ok: bool) {
	lower := strings.to_lower(label, context.temp_allocator)
	label_runes := utf8.string_to_runes(label, context.temp_allocator)
	lower_runes := utf8.string_to_runes(lower, context.temp_allocator)
	if len(label_runes) != len(lower_runes) {
		// Case mapping changed the length: fall back to the lower-case text for boundaries.
		label_runes = lower_runes
	}
	for term in strings.fields(query_lower, context.temp_allocator) {
		term_runes := utf8.string_to_runes(term, context.temp_allocator)
		s, matched := score_term(label_runes, lower_runes, lower, term, term_runes)
		if !matched {
			return 0, false
		}
		score += s
	}
	return score, true
}

@(private)
score_term :: proc(original, lower: []rune, lower_text, term: string, term_runes: []rune) -> (score: int, ok: bool) {
	// Contiguous substring: the strongest signal, best at a word start and near the front.
	if at := strings.index(lower_text, term); at >= 0 {
		rune_at := utf8.rune_count_in_string(lower_text[:at])
		score = 1000 + 10 * len(term_runes) - min(rune_at, 100)
		if rune_at == 0 || is_word_start(original, rune_at) {
			score += 200
		}
		return score, true
	}
	// Subsequence: greedy left-to-right with bonuses.
	qi := 0
	prev := -2
	for r, i in lower {
		if qi >= len(term_runes) {
			break
		}
		if r != term_runes[qi] {
			continue
		}
		bonus := 10
		if i == prev + 1 {
			bonus += 15
		}
		if i == 0 || is_word_start(original, i) {
			bonus += 25
		}
		if prev >= 0 {
			bonus -= min(i - prev - 1, 10)
		}
		score += bonus
		prev = i
		qi += 1
	}
	return score, qi == len(term_runes)
}

@(private)
is_word_start :: proc(original: []rune, i: int) -> bool {
	if i <= 0 || i >= len(original) {
		return i == 0
	}
	before := original[i - 1]
	switch before {
	case '/', '\\', '_', '-', '.', ' ', ':', '(':
		return true
	}
	return before >= 'a' && before <= 'z' && original[i] >= 'A' && original[i] <= 'Z'
}

@(private)
ensure_picker_scroll :: proc(e: ^Editor) {
	page := e.picker.page_size if e.picker.page_size > 0 else DEFAULT_PICKER_PAGE
	if e.picker.selected < e.picker.scroll {
		e.picker.scroll = e.picker.selected
	}
	if e.picker.selected >= e.picker.scroll + page {
		e.picker.scroll = e.picker.selected - page + 1
	}
	if e.picker.scroll < 0 {
		e.picker.scroll = 0
	}
}

@(private)
refresh_picker_buffer :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	picker_buf := model.find_buffer(workspace, e.picker.buffer)
	if picker_buf == nil {
		return
	}
	text := picker_text(e.picker.rows[:])
	defer delete(text)
	buffer.load(&picker_buf.text, text)
}

@(private)
fill_workspace_file_rows :: proc(e: ^Editor, workspace: ^model.Workspace) {
	if workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		return
	}
	output, ok := git.command(workspace.root, []string{"ls-files", "-z"}, context.temp_allocator)
	if !ok {
		return
	}
	start := 0
	for i in 0 ..= len(output) {
		at_end := i == len(output)
		if !at_end && output[i] != 0 {
			continue
		}
		rel := output[start:i]
		start = i + 1
		if len(rel) == 0 {
			continue
		}
		abs := strings.clone(join_path(workspace.root, rel), e.model.allocator)
		label := strings.clone(rel, e.model.allocator)
		append(&e.picker.owned, abs)
		append(&e.picker.owned, label)
		append(&e.picker.items, Picker_Row{label = label, icon = oil_file_icon(rel), path = abs})
		if at_end {
			break
		}
	}
}

// Seti fringe for a buffer row (language glyph, else kind/file-name seti).
picker_buffer_icon :: proc(b: ^model.Buffer) -> string {
	if b == nil {
		return SETI_DEFAULT
	}
	if b.kind == .Terminal || b.kind == .Rex {
		return SETI_SHELL
	}
	if b.kind == .Acp {
		return SETI_DEFAULT
	}
	if icon := language_icon(b.language); len(icon) > 0 {
		return icon
	}
	if b.kind == .Scratch || len(b.name) == 0 {
		return SETI_DEFAULT
	}
	return oil_file_icon(b.name)
}

// Basename label + `kind | parent | row,col` detail (Rust buffer / buffers.close pickers).
// When `dirty`, appends `modified` / `clean` like the close-buffer picker.
@(private)
make_buffer_picker_row :: proc(e: ^Editor, b: ^model.Buffer, dirty: bool) -> Picker_Row {
	label := path_base(b.name) if len(b.name) > 0 else "(unnamed)"
	if len(b.path) > 0 {
		label = path_base(b.path)
	}
	kind := buffer_kind_picker_label(b.kind)
	row, col := buffer.line_col(&b.text, b.text.cursor)
	detail: string
	if len(b.path) > 0 {
		parent := filepath.dir(b.path)
		detail = picker_own_printf(e, "%s  %s | %s | row %d, col %d", label, kind, native_dir(parent), row + 1, col + 1)
	} else {
		detail = picker_own_printf(e, "%s  %s | row %d, col %d", label, kind, row + 1, col + 1)
	}
	if dirty {
		state := "modified" if model.buffer_dirty(b) else "clean"
		detail = picker_own_printf(e, "%s | %s", detail, state)
	}
	return Picker_Row{label = detail, icon = picker_buffer_icon(b), buffer = b.id}
}

@(private)
buffer_kind_picker_label :: proc(kind: model.Buffer_Kind) -> string {
	#partial switch kind {
	case .File:
		return "file"
	case .Scratch:
		return "scratch"
	case .Browser:
		return "browser"
	case .Image:
		return "image"
	case .Pdf:
		return "pdf"
	case .Terminal:
		return "terminal"
	case .Rex:
		return "rex"
	case .Acp:
		return "acp"
	case .Directory:
		return "directory"
	case .Git_Status:
		return "git"
	case .Dap_Breakpoints, .Dap_Locals:
		return "debug"
	case .Help:
		return "help"
	case:
		return "buffer"
	}
}

picker_open :: proc(e: ^Editor) -> bool {
	return e.picker.open
}

picker_source :: proc(e: ^Editor) -> (Picker_Source, bool) {
	return e.picker.source, e.picker.open
}

picker_rows :: proc(e: ^Editor) -> []Picker_Row {
	return e.picker.rows[:]
}

picker_selected_row :: proc(e: ^Editor) -> (Picker_Row, bool) {
	if !e.picker.open || e.picker.selected >= len(e.picker.rows) {
		return {}, false
	}
	return e.picker.rows[e.picker.selected], true
}

picker_selected_index :: proc(e: ^Editor) -> int {
	return e.picker.selected
}

// Drops the rows and frees the labels the picker owns.
@(private)
clear_picker_rows :: proc(e: ^Editor) {
	clear(&e.picker.items)
	clear(&e.picker.rows)
	for label in e.picker.owned {
		delete(label, e.model.allocator)
	}
	clear(&e.picker.owned)
	delete(e.picker.query, e.model.allocator)
	e.picker.query = ""
	e.picker.selected = 0
	e.picker.scroll = 0
	e.picker.show_preview = false
	clear_picker_preview(e)
}

// The Workspace's Picker Buffer, created on first use and reused afterwards.
@(private)
picker_buffer :: proc(e: ^Editor, workspace: ^model.Workspace) -> model.Buffer_Id {
	for &b in workspace.buffers {
		if b.kind == .Picker {
			return b.id
		}
	}
	return model.create_buffer(&e.model, workspace, PICKER_BUFFER_NAME, .Picker)
}

// Row labels, one per line.
@(private)
picker_text :: proc(rows: []Picker_Row) -> string {
	b := strings.builder_make()
	for row, i in rows {
		if i > 0 {
			strings.write_byte(&b, '\n')
		}
		strings.write_string(&b, row.label)
	}
	return strings.to_string(b)
}

// Keeps the Picker Buffer's cursor on the selected row's line.
@(private)
sync_picker_cursor :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	b := model.find_buffer(workspace, e.picker.buffer)
	if b == nil {
		return
	}
	if offset := buffer.offset_of_line(&b.text, e.picker.selected); offset >= 0 {
		buffer.set_cursor(&b.text, offset)
	}
}

// True when `chord` is a picker navigation / submit / close key (not query text).
// Printable letters including j/k are NOT consumed — they type into the filter.
picker_consumes_chord :: proc(e: ^Editor, chord: input.Chord) -> bool {
	if !e.picker.open {
		return false
	}
	if chord.mods == {} {
		switch chord.key {
		case input.KEY_ESCAPE, input.KEY_ENTER, input.KEY_BACKSPACE:
			return true
		case input.KEY_UP, input.KEY_DOWN, input.KEY_TAB:
			return true
		case input.KEY_PAGEUP, input.KEY_PAGEDOWN:
			return true
		}
	}
	if .Ctrl in chord.mods {
		switch chord.key {
		case 'n', 'p':
			return true
		}
	}
	return false
}
