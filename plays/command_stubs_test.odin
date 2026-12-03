package plays

import "core:strings"
import "core:testing"
import "core:time"
import "libs:editor"
import nfs "libs:editor/nerd_font_symbols"
import "libs:model"
import "libs:play"

// Plays for the commands that used to be `vim` package stubs: ACP client/session commands,
// browser, buffer close, hover, LSP navigation, quickfix, popup/icon pickers and workspace commands.

STUB_COMMANDS :: [?]string {
	"acp.dock.toggle",
	"acp.new-session",
	"acp.pick-client",
	"acp.pick-session",
	"browser.open",
	"browser.open-buffer",
	"browser.url",
	"buffer.close",
	"buffer.close-picker",
	"hover.toggle",
	"lsp.definition",
	"lsp.diagnostics",
	"lsp.implementation",
	"lsp.references",
	"picker.open-icon-fonts",
	"popup.toggle",
	"quickfix.next",
	"quickfix.open",
	"quickfix.previous",
	"quickfix.toggle-mark",
	"workspace.dashboard",
	"workspace.clone",
	"workspace.delete",
	"workspace.mark",
	"workspace.marked-1",
	"workspace.marked-2",
	"workspace.marked-3",
	"workspace.marked-4",
	"workspace.marks",
	"workspace.new",
	"workspace.save",
	"workspace.scratch",
	"workspace.search",
	"workspace.unmark",
	"workspace.window-down",
	"workspace.window-left",
	"workspace.window-right",
	"workspace.window-up",
}

@(test)
play_former_vim_stubs_are_real_editor_actions :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	for name in STUB_COMMANDS {
		play.assert_command_real(t, &p, name)
	}
	for package_name in ([?]string{"browser", "quickfix"}) {
		play.assert_package_active(t, &p, package_name)
	}
}

// --- Mark List ------------------------------------------------------------------------------

@(test)
play_workspace_marks_mark_unmark_jump_and_persist :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("marks_tree", {"alpha/a.txt", "beta/b.txt", "gamma/c.txt"})
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)
	alpha := play.fixture_path(root, "alpha")
	beta := play.fixture_path(root, "beta")
	gamma := play.fixture_path(root, "gamma")
	defer delete(alpha)
	defer delete(beta)
	defer delete(gamma)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	// The Default Workspace has no root to mark.
	play.run_command(&p, "workspace.mark")
	play.assert_message_count(t, &p, "workspace.mark needs a Project Workspace", 1)
	play.assert_marks(t, &p, {})

	for dir in ([?]string{alpha, beta, gamma}) {
		testing.expect(t, play.open_project_workspace(&p, dir), "project workspace should open")
		play.run_command(&p, "workspace.mark")
	}
	play.assert_marks(t, &p, {alpha, beta, gamma})
	// Marking twice keeps one entry.
	play.run_command(&p, "workspace.mark")
	play.assert_marks(t, &p, {alpha, beta, gamma})
	play.assert_file_text(t, p.app.editor.marks_path, strings.join({alpha, beta, gamma}, "\n", context.temp_allocator))

	// Slot jumps by command and by their bindings.
	play.run_command(&p, "workspace.marked-1")
	play.assert_project_workspace(t, &p, alpha)
	play.chord(&p, "ctrl+e")
	play.assert_project_workspace(t, &p, beta)
	play.chord(&p, "ctrl+o")
	play.assert_project_workspace(t, &p, gamma)
	// An empty slot logs and stays put.
	play.run_command(&p, "workspace.marked-4")
	play.assert_message_count(t, &p, "workspace marked slot 4 is empty", 1)
	play.assert_project_workspace(t, &p, gamma)

	play.run_command(&p, "workspace.unmark")
	play.assert_marks(t, &p, {alpha, beta})
	play.assert_file_text(t, p.app.editor.marks_path, strings.join({alpha, beta}, "\n", context.temp_allocator))

	// The marks picker lists the roots and opens the chosen one.
	testing.expect(t, play.run_command(&p, "workspace.marks"), "workspace.marks should run")
	play.assert_picker_focus(t, &p, .Marks)
	play.assert_picker_row_count(t, &p, 2)
	testing.expect(t, play.picker_select_label(&p, beta), "beta row should be reachable")
	play.chord(&p, "enter")
	play.assert_project_workspace(t, &p, beta)
}

// --- Pane and Dock navigation ---------------------------------------------------------------

@(test)
play_workspace_window_moves_between_panes_and_docks :: proc(t: ^testing.T) {
	path, wrote := play.write_fixture("window_nav.txt", "pane text\n")
	testing.expect(t, wrote, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "file should open")
	play.run_command(&p, "pane.split-vertical")
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)

	play.run_command(&p, "workspace.window-left")
	play.assert_pane_layout(t, &p, 2, 0, .Vertical)
	play.run_command(&p, "workspace.window-right")
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)
	// Side-by-side Panes have nothing above or below.
	play.run_command(&p, "workspace.window-up")
	play.run_command(&p, "workspace.window-down")
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)
	// Past the right edge without ACP sessions nothing happens.
	play.run_command(&p, "workspace.window-right")
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)
	play.assert_acp_dock_focus(t, &p, false)

	// Past the left edge the Workspace Dock takes focus; ctrl+l leaves it.
	play.run_command(&p, "workspace.window-left")
	play.run_command(&p, "workspace.window-left")
	play.assert_pane_layout(t, &p, 2, 0, .Vertical)
	play.assert_dock_focus(t, &p, true)
	play.chord(&p, "ctrl+l")
	play.assert_dock_focus(t, &p, false)

	// Stacked Panes use up and down.
	play.run_command(&p, "pane.close")
	play.run_command(&p, "pane.split-horizontal")
	play.assert_pane_layout(t, &p, 2, 1, .Horizontal)
	play.run_command(&p, "workspace.window-up")
	play.assert_pane_layout(t, &p, 2, 0, .Horizontal)
	play.chord(&p, "ctrl+j")
	play.assert_pane_layout(t, &p, 2, 1, .Horizontal)
}

@(test)
play_workspace_window_enters_and_leaves_popup :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.run_command(&p, "terminal.popup"), "terminal.popup should open")
	play.assert_terminal_popup(t, &p)
	// Terminal opens in Insert; window nav chords are Normal-only.
	testing.expect(t, play.chord(&p, "escape"), "escape -> Normal in terminal Popup")
	play.assert_mode(t, &p, .Normal)

	// Command path first: leave and re-enter the open Popup.
	testing.expect(t, play.run_command(&p, "workspace.window-up"), "window-up should leave Popup")
	play.assert_popup_open(t, &p, true)
	testing.expect(t, !editor.popup_focused(&p.app.editor), "Popup should not hold focus after window-up")
	testing.expect(t, play.run_command(&p, "workspace.window-down"), "window-down should enter Popup")
	play.assert_terminal_popup(t, &p)

	// Chord path: ctrl+k / ctrl+j match the Normal Popup bindings.
	testing.expect(t, play.chord(&p, "ctrl+k"), "ctrl+k should leave the Popup")
	play.assert_popup_open(t, &p, true)
	testing.expect(t, !editor.popup_focused(&p.app.editor), "Popup should not hold focus after ctrl+k")
	testing.expect(t, play.chord(&p, "ctrl+j"), "ctrl+j should enter the Popup")
	play.assert_terminal_popup(t, &p)

	// Left also leaves, matching Rust move_workspace_window.
	play.run_command(&p, "workspace.window-left")
	play.assert_popup_open(t, &p, true)
	testing.expect(t, !editor.popup_focused(&p.app.editor), "Popup should not hold focus after window-left")
	play.run_command(&p, "workspace.window-down")
	play.assert_terminal_popup(t, &p)
}

// --- Project discovery, worktrees, search, save, delete -------------------------------------

@(test)
play_workspace_new_lists_discovered_git_projects :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("new_projects", {"alpha/.git/HEAD", "nested/beta/.git/HEAD", "plain/file.txt"})
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)
	alpha := play.fixture_path(root, "alpha")
	beta := play.fixture_path(root, "nested/beta")
	defer delete(alpha)
	defer delete(beta)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)
	play.set_project_roots(&p, root)

	testing.expect(t, play.run_command(&p, "workspace.new"), "workspace.new should run")
	play.assert_picker_focus(t, &p, .Projects)
	// The scan runs in the background; the picker refreshes when it finishes.
	// Rows: "+ Create New", then the two discovered projects.
	testing.expect(t, play.wait_for_picker_rows(&p, 3, 8 * time.Second), "background scan should list both projects")
	play.assert_picker_row_count(t, &p, 3)
	play.assert_picker_row(t, &p, 0, editor.CREATE_NEW_WORKSPACE_LABEL)
	play.assert_picker_row_path(t, &p, 1, alpha)
	play.assert_picker_row_path(t, &p, 2, beta)
	testing.expect(t, play.picker_select_path(&p, beta), "beta row should be reachable")
	play.chord(&p, "enter")
	play.assert_project_workspace(t, &p, beta)
	play.assert_workspace_count(t, &p, 2)
}

@(test)
play_workspace_dashboard_search_and_save :: proc(t: ^testing.T) {
	root, path, made := play.make_git_worktree("notes.txt", "alpha line\nneedle here\nthird\n")
	testing.expect(t, made, "git worktree fixture should be created")
	if !made {
		return
	}
	defer delete(root)
	defer delete(path)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	// Both need a Project Workspace.
	play.run_command(&p, "workspace.dashboard")
	play.run_command(&p, "workspace.search")
	play.assert_message_count(t, &p, "workspace.dashboard needs a Project Workspace", 1)
	play.assert_message_count(t, &p, "workspace.search needs a Project Workspace", 1)
	play.assert_picker_closed(t, &p)

	testing.expect(t, play.open_project_workspace(&p, root), "worktree should open as a Project Workspace")

	// The dashboard lists "+ new worktree" then the git worktrees.
	testing.expect(t, play.run_command(&p, "workspace.dashboard"), "workspace.dashboard should run")
	play.assert_picker_focus(t, &p, .Worktrees)
	play.assert_picker_row_count(t, &p, 2)
	rows := editor.picker_rows(&p.app.editor)
	testing.expect_value(t, rows[0].label, editor.WORKTREE_CREATE_LABEL)
	testing.expectf(t, strings.has_prefix(rows[1].label, "main  "), "worktree row should name the branch, got %q", rows[1].label)
	play.chord(&p, "escape")
	play.assert_picker_closed(t, &p)

	// Search runs `rg --vimgrep` for the typed query in the background; selecting jumps to the line.
	testing.expect(t, play.run_command(&p, "workspace.search"), "workspace.search should run")
	play.assert_picker_focus(t, &p, .Search)
	play.assert_picker_row(t, &p, 0, "(type to search the project)")
	play.type_text(&p, "needle")
	testing.expect(t, play.wait_for_picker_label(&p, 0, "notes.txt:2:1: needle here", 8 * time.Second), "search should answer")
	play.assert_picker_row_count(t, &p, 1)
	play.assert_picker_row(t, &p, 0, "notes.txt:2:1: needle here")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_focus_buffer_named(t, &p, "notes.txt")
	play.assert_cursor(t, &p, 1, 0)

	// workspace.save writes only buffers that differ from disk.
	play.keys(&p, "A")
	play.type_text(&p, "!")
	play.chord(&p, "escape")
	play.run_command(&p, "workspace.save")
	play.assert_message_count(t, &p, "workspace.save: wrote 1 buffer(s)", 1)
	play.assert_file_text(t, path, "alpha line\nneedle here!\nthird\n")
	play.run_command(&p, "workspace.save")
	play.assert_message_count(t, &p, "workspace.save: wrote 0 buffer(s)", 1)
}

@(test)
play_workspace_delete_picker_and_dock :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("delete_tree", {"alpha/a.txt", "beta/b.txt"})
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)
	alpha := play.fixture_path(root, "alpha")
	beta := play.fixture_path(root, "beta")
	defer delete(alpha)
	defer delete(beta)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, alpha), "alpha should open")
	testing.expect(t, play.open_project_workspace(&p, beta), "beta should open")
	play.assert_workspace_count(t, &p, 3)

	// Outside the Dock the command asks which Project Workspace to close.
	testing.expect(t, play.run_command(&p, "workspace.delete"), "workspace.delete should run")
	play.assert_picker_focus(t, &p, .Delete_Workspaces)
	play.assert_picker_row_count(t, &p, 2)
	testing.expect(t, play.picker_select_label(&p, "alpha"), "alpha row should be reachable")
	play.chord(&p, "enter")
	play.assert_workspace_count(t, &p, 2)
	play.assert_project_workspace(t, &p, beta)

	// With the Dock focused it closes the active Workspace directly.
	play.run_command(&p, "workspace.dock.focus")
	play.run_command(&p, "workspace.delete")
	play.assert_workspace_count(t, &p, 1)
	play.assert_workspace(t, &p, "default", "")
}

// --- Buffers, popup, icon fonts, browser ----------------------------------------------------

@(test)
play_buffer_close_and_close_picker :: proc(t: ^testing.T) {
	path_a, wrote_a := play.write_fixture("close_a.txt", "a\n")
	path_b, wrote_b := play.write_fixture("close_b.txt", "b\n")
	testing.expect(t, wrote_a && wrote_b, "fixtures should be written")
	defer delete(path_a)
	defer delete(path_b)
	defer play.remove_fixture(path_a)
	defer play.remove_fixture(path_b)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path_a), "a should open")
	play.keys(&p, "i")
	play.assert_mode(t, &p, .Insert)
	// Closing the focused File Buffer falls back to the Scratch Buffer and returns to Normal mode.
	testing.expect(t, play.run_command(&p, "buffer.close"), "buffer.close should run")
	play.assert_no_buffer_named(t, &p, "close_a.txt")
	play.assert_focus_scratch(t, &p)
	play.assert_mode(t, &p, .Normal)

	// The last Buffer is replaced by a fresh Scratch Buffer.
	play.run_command(&p, "buffer.close")
	play.assert_focus_scratch(t, &p)
	play.assert_focus_buffer_named(t, &p, "*scratch*")

	// The picker closes any listed Buffer, not just the focused one.
	testing.expect(t, play.open_file(&p, path_a), "a should reopen")
	testing.expect(t, play.open_file(&p, path_b), "b should open")
	testing.expect(t, play.run_command(&p, "buffer.close-picker"), "buffer.close-picker should run")
	play.assert_picker_focus(t, &p, .Close_Buffers)
	play.assert_picker_row_count(t, &p, 3)
	testing.expect(t, play.picker_select_label(&p, "close_a.txt"), "a row should be reachable")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_no_buffer_named(t, &p, "close_a.txt")
	play.assert_focus_file(t, &p, path_b)
}

// Popup hosts multiple buffers; Ctrl+n/p cycle them (Rust popup.next/previous).
@(test)
play_popup_buffers_cycle_with_ctrl_n :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.run_command(&p, "help"), "help opens popup")
	play.assert_help_popup(t, &p)

	// Second host appends; active becomes the terminal.
	testing.expect(t, play.run_command(&p, "terminal.popup"), "terminal.popup")
	play.assert_terminal_popup(t, &p)
	workspace := model.active_workspace(&p.app.editor.model)
	testing.expect(t, workspace != nil, "workspace")
	testing.expect_value(t, len(workspace.popup.buffers), 2)

	help_id, term_id := model.Buffer_Id(0), model.Buffer_Id(0)
	for id in workspace.popup.buffers {
		if b := model.find_buffer(workspace, id); b != nil {
			if b.kind == .Help {
				help_id = id
			}
			if b.kind == .Terminal {
				term_id = id
			}
		}
	}
	testing.expect(t, help_id != 0 && term_id != 0, "help and terminal hosted")
	testing.expect_value(t, workspace.popup.buffer, term_id)

	testing.expect(t, play.chord(&p, "ctrl+n"), "ctrl+n cycles popup buffer")
	testing.expect_value(t, workspace.popup.buffer, help_id)
	play.assert_help_popup(t, &p)

	testing.expect(t, play.chord(&p, "ctrl+n"), "ctrl+n wraps to terminal")
	testing.expect_value(t, workspace.popup.buffer, term_id)
	play.assert_terminal_popup(t, &p)

	testing.expect(t, play.chord(&p, "ctrl+p"), "ctrl+p cycles backward")
	testing.expect_value(t, workspace.popup.buffer, help_id)
	play.assert_help_popup(t, &p)
}

@(test)
play_popup_window_toggle_and_icon_fonts :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	// Nothing to show yet.
	play.run_command(&p, "popup.toggle")
	play.assert_message_count(t, &p, "no popup window to show", 1)

	play.run_command(&p, "help")
	play.assert_help_popup(t, &p)
	play.run_command(&p, "popup.toggle")
	play.assert_popup_open(t, &p, false)
	play.run_command(&p, "popup.toggle")
	play.assert_popup_open(t, &p, true)
	play.assert_help_popup(t, &p)
	// Escape is sticky: Normal mode, popup stays open.
	play.chord(&p, "i")
	play.chord(&p, "escape")
	play.assert_popup_open(t, &p, true)
	play.assert_mode(t, &p, .Normal)
	play.run_command(&p, "popup.toggle")
	play.assert_popup_open(t, &p, false)

	// An open picker closes instead.
	play.run_command(&p, "picker.commands")
	play.assert_picker_focus(t, &p, .Commands)
	play.run_command(&p, "popup.toggle")
	play.assert_picker_closed(t, &p)

	testing.expect(t, play.run_command(&p, "picker.open-icon-fonts"), "picker.open-icon-fonts should run")
	play.assert_picker_focus(t, &p, .Icon_Fonts)
	testing.expect(t, len(editor.picker_rows(&p.app.editor)) > 100, "bundled icon symbols should be listed")
	testing.expect(t, play.type_text(&p, "COD_ACCOUNT"), "filter icons by name")
	testing.expect(t, len(editor.picker_rows(&p.app.editor)) >= 1, "COD_ACCOUNT matches")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_icon_copied(t, &p)
	testing.expect(t, play.clipboard_text() == nfs.COD_ACCOUNT, "copied glyph is COD_ACCOUNT")
}

@(test)
play_browser_commands_open_labeled_buffers :: proc(t: ^testing.T) {
	path, wrote := play.write_fixture("browser_page.html", "<p>hi</p>\n")
	testing.expect(t, wrote, "fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	// browser.url takes the first http(s) URL on the cursor line.
	play.run_command(&p, "browser.url")
	play.assert_message_count(t, &p, "browser.url: no URL on the cursor line", 1)
	play.keys(&p, "i")
	play.type_text(&p, "see (https://example.com/page) now")
	play.chord(&p, "escape")
	testing.expect(t, play.run_command(&p, "browser.url"), "browser.url should run")
	play.assert_focus_buffer_named(t, &p, "*browser: https://example.com/page*")
	play.assert_buffer_contains(t, &p, "URL: https://example.com/page")

	// The bookmark picker opens a browser Buffer for the chosen URL.
	testing.expect(t, play.run_command(&p, "browser.open"), "browser.open should run")
	play.assert_picker_focus(t, &p, .Bookmarks)
	play.assert_picker_row_count(t, &p, 3)
	testing.expect(t, play.picker_select_label(&p, "Volt docs"), "bookmark row should be reachable")
	play.chord(&p, "enter")
	play.assert_focus_buffer_named(t, &p, "*browser: https://samwdp.github.io/volt-docs/*")

	// browser.open-buffer browses the focused File Buffer; other Buffers are refused.
	play.run_command(&p, "browser.open-buffer")
	play.assert_message_count(t, &p, "browser.open-buffer needs a File Buffer", 1)
	testing.expect(t, play.open_file(&p, path), "file should open")
	play.run_command(&p, "browser.open-buffer")
	testing.expect(t, play.buffer_count_with_prefix(&p, "*browser: file:///") == 1, "file browser Buffer should exist")
	play.assert_buffer_contains(t, &p, "browser_page.html")
}

// --- LSP navigation, quickfix, hover --------------------------------------------------------

@(test)
play_lsp_navigation_without_session_logs :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	for name in ([?]string{"lsp.definition", "lsp.references", "lsp.implementation", "hover.toggle"}) {
		play.run_command(&p, name)
	}
	play.assert_message_count(t, &p, editor.LSP_NO_SESSION, 4)
	play.assert_hover_visible(t, &p, false)

	play.run_command(&p, "quickfix.next")
	play.run_command(&p, "quickfix.open")
	play.assert_message_count(t, &p, editor.QUICKFIX_EMPTY, 2)

	// Diagnostics still open a picker, with one inert row.
	testing.expect(t, play.run_command(&p, "lsp.diagnostics"), "lsp.diagnostics should run")
	play.assert_picker_focus(t, &p, .Diagnostics)
	play.assert_picker_row(t, &p, 0, "(no diagnostics)")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
}

@(test)
play_lsp_definition_references_implementation_diagnostics_hover :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("lsp_nav.odin", "pri\nline one\n  target here\nlast target\n")
	testing.expect(t, fixture_ok, "source fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the source fixture")
	_, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started, "Language Server Session should start through Process Registry")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_diagnostics(&p, 1, 8 * time.Second), "fixture server should publish a diagnostic")

	// definition: one Location jumps straight there.
	play.run_command(&p, "lsp.definition")
	testing.expect(t, play.wait_for_cursor(&p, 2, 1, 8 * time.Second), "definition should jump to (2, 1)")
	// implementation: a one-element list jumps too.
	play.run_command(&p, "lsp.implementation")
	testing.expect(t, play.wait_for_cursor(&p, 1, 2, 8 * time.Second), "implementation should jump to (1, 2)")

	// references: two Locations fill the quickfix list and open it.
	play.run_command(&p, "lsp.references")
	testing.expect(t, play.wait_for_picker(&p, .Quickfix, 8 * time.Second), "references should open the quickfix picker")
	play.assert_quickfix(t, &p, 2, -1, 0)
	play.assert_picker_row_count(t, &p, 2)
	play.assert_picker_row(t, &p, 0, "  lsp_nav.odin:1:1")
	play.assert_picker_row(t, &p, 1, "  lsp_nav.odin:4:3")

	// quickfix.toggle-mark marks the selected row.
	play.run_command(&p, "quickfix.toggle-mark")
	play.assert_quickfix(t, &p, 2, -1, 1)
	play.assert_picker_row(t, &p, 0, "* lsp_nav.odin:1:1")
	play.chord(&p, "down")
	play.chord(&p, "enter")
	play.assert_picker_closed(t, &p)
	play.assert_cursor(t, &p, 3, 2)
	play.assert_quickfix(t, &p, 2, 1, 1)

	// next / previous wrap around the list.
	play.run_command(&p, "quickfix.next")
	play.assert_cursor(t, &p, 0, 0)
	play.assert_quickfix(t, &p, 2, 0, 1)
	play.run_command(&p, "quickfix.previous")
	play.assert_cursor(t, &p, 3, 2)
	play.run_command(&p, "quickfix.open")
	play.assert_picker_focus(t, &p, .Quickfix)
	testing.expect(t, editor.picker_selected_index(&p.app.editor) == 1, "quickfix.open should select the current entry")
	play.chord(&p, "escape")

	// diagnostics: the published diagnostic is listed and selecting it jumps there.
	play.keys(&p, "G")
	testing.expect(t, play.run_command(&p, "lsp.diagnostics"), "lsp.diagnostics should run")
	play.assert_picker_focus(t, &p, .Diagnostics)
	play.assert_picker_row_count(t, &p, 1)
	play.assert_picker_row(t, &p, 0, "lsp_nav.odin:1:1 warning: fixture diagnostic")
	play.chord(&p, "enter")
	play.assert_cursor(t, &p, 0, 0)

	// hover.toggle requests hover; panel opens once the server answers (no blank card).
	play.run_command(&p, "hover.toggle")
	testing.expect(t, play.wait_for_hover(&p, "fixture hover", 8 * time.Second), "hover text should arrive")
	play.assert_hover_visible(t, &p, true)
	play.run_command(&p, "hover.toggle")
	play.assert_hover_visible(t, &p, false)
}

// --- ACP clients and sessions ---------------------------------------------------------------

@(test)
play_acp_pick_client_new_session_pick_session_and_dock_toggle :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.use_fixture_acp_client(&p), "fixture ACP client should be configured")

	// No connected buffer yet: pick-session needs a live agent.
	play.run_command(&p, "acp.pick-session")
	play.assert_message_count(t, &p, "acp: focus a connected ACP buffer first", 1)
	play.assert_picker_closed(t, &p)

	// pick-client lists the catalog and starts the chosen client.
	testing.expect(t, play.run_command(&p, "acp.pick-client"), "acp.pick-client should run")
	play.assert_picker_focus(t, &p, .Acp_Clients)
	play.assert_picker_row_count(t, &p, 1)
	play.assert_picker_row(t, &p, 0, "Fixture ACP")
	play.chord(&p, "enter")
	play.assert_acp_dock_entries(t, &p, {"Fixture ACP"}, active = 0)
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "first session should connect")

	// new-session reuses the picked client under a unique name.
	testing.expect(t, play.run_command(&p, "acp.new-session"), "acp.new-session should run")
	play.assert_acp_dock_entries(t, &p, {"Fixture ACP", "Fixture ACP 2"}, active = 1)
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "second session should connect")

	// pick-session lists agent-persisted sessions (`session/list`), not open buffers.
	testing.expect(t, play.run_command(&p, "acp.pick-session"), "acp.pick-session should run")
	testing.expect(t, play.wait_for_picker(&p, .Acp_Sessions, 8 * time.Second), "session/list should open the picker")
	play.assert_picker_row_count(t, &p, 3)
	play.assert_picker_row(t, &p, 0, "Current root (current)")
	play.assert_picker_row(t, &p, 1, "Saved Alpha")
	play.assert_picker_row_path(t, &p, 1, "saved-1")
	testing.expect(t, play.picker_select_label(&p, "Saved Alpha"), "saved session row should be reachable")
	play.chord(&p, "enter")
	testing.expect(t, play.wait_for_acp_text(&p, "Loaded saved-1", 8 * time.Second), "session/load should rewrite the transcript")
	play.assert_acp_buffer_focus(t, &p, "*acp [Saved Alpha]*")
	play.assert_acp_dock_entries(t, &p, {"Fixture ACP", "*acp [Saved Alpha]*"}, active = 1)

	// Sessions never open the Dock; dock.toggle shows and focuses it, then hides it.
	play.assert_acp_dock_open(t, &p, false)
	play.run_command(&p, "acp.dock.toggle")
	play.assert_acp_dock_open(t, &p, true)
	play.assert_acp_dock_focus(t, &p, true)
	play.run_command(&p, "acp.dock.toggle")
	play.assert_acp_dock_open(t, &p, false)
	play.assert_acp_dock_focus(t, &p, false)
	play.run_command(&p, "acp.dock.toggle")
	play.assert_acp_dock_open(t, &p, true)
	play.assert_acp_dock_focus(t, &p, true)

	// Past the right edge, window-right focuses the ACP Dock once sessions exist.
	play.chord(&p, "ctrl+h")
	play.assert_acp_dock_focus(t, &p, false)
	play.chord(&p, "ctrl+l")
	play.assert_acp_dock_focus(t, &p, true)
}
