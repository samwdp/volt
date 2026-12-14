package editor

import "core:fmt"
import "core:strings"
import "libs:model"

// Editor actions of the commands that used to be vim package stubs. `apply` forwards them here;
// the owning Builtin Plugins (acp, browser, buffer, hover, lsp, picker, quickfix, workspace)
// name them from `Editor_Action` actions.
@(private)
apply_command_action :: proc(e: ^Editor, action: Action) {
	#partial switch action {
	case .Acp_Dock_Toggle:
		acp_dock_toggle(e)
	case .Acp_New_Session:
		acp_new_session(e)
	case .Acp_Pick_Client:
		open_picker(e, .Acp_Clients)
	case .Acp_Pick_Session:
		acp_pick_session(e)
	case .Browser_Open:
		browser_prompt_url(e, false)
	case .Browser_Navigate:
		browser_prompt_url(e, true)
	case .Browser_Back:
		browser_request(e, .Back, "browser.back")
	case .Browser_Forward:
		browser_request(e, .Forward, "browser.forward")
	case .Browser_Reload:
		browser_request(e, .Reload, "browser.reload")
	case .Browser_Focus:
		browser_request(e, .Focus_Page, "browser.focus")
	case .Browser_Bookmark_Add:
		browser_bookmark_add(e)
	case .Browser_Focus_Input:
		browser_focus_input(e)
	case .Browser_Dock_Toggle:
		browser_dock_toggle(e)
	case .Browser_Dock_Focus:
		browser_dock_focus(e)
	case .Browser_Dock_Leave:
		browser_dock_leave(e)
	case .Browser_Dock_Next:
		browser_dock_cycle(e, true)
	case .Browser_Dock_Previous:
		browser_dock_cycle(e, false)
	case .Browser_Dock_Open:
		browser_dock_open_active(e)
	case .Browser_Dock_Close:
		browser_dock_close_active(e)
	case .Browser_Open_Buffer:
		browser_open_buffer(e)
	case .Browser_Url:
		browser_url(e)
	case .Buffer_Close:
		buffer_close(e)
	case .Buffer_Close_Picker:
		open_picker(e, .Close_Buffers)
	case .Toggle_Line_Wrap:
		toggle_line_wrap(e)
	case .Hover_Toggle:
		hover_toggle(e)
	case .Hover_Focus:
		hover_focus(e)
	case .Hover_Next:
		hover_cycle(e, 1)
	case .Hover_Previous:
		hover_cycle(e, -1)
	case .Lsp_Definition:
		lsp_request_locations(e, .Definition)
	case .Lsp_Diagnostics:
		open_picker(e, .Diagnostics)
	case .Lsp_Implementation:
		lsp_request_locations(e, .Implementation)
	case .Lsp_References:
		lsp_request_locations(e, .References)
	case .Lsp_Start:
		lsp_start_focused(e)
	case .Lsp_Install_Server:
		lsp_install_focused(e)
	case .Lsp_Install_Picker:
		open_picker(e, .Lsp_Install)
	case .Dap_Install_Server:
		dap_install_open(e)
	case .Picker_Open_Icon_Fonts:
		open_picker(e, .Icon_Fonts)
	case .Picker_Open_Themes:
		if open_picker(e, .Themes) {
			picker_move(e, e.themes.start)
		}
	case .Theme_Reload:
		if len(e.themes.active) > 0 {
			request_theme(e, e.themes.active, false)
		}
	case .Popup_Toggle:
		popup_window_toggle(e)
	case .Quickfix_Next:
		quickfix_step(e, 1)
	case .Quickfix_Open:
		quickfix_open(e)
	case .Quickfix_Previous:
		quickfix_step(e, -1)
	case .Quickfix_Toggle_Mark:
		quickfix_toggle_mark(e)
	case .Workspace_Dashboard:
		workspace_dashboard(e)
	case .Workspace_Clone:
		workspace_clone(e)
	case .Workspace_Delete:
		workspace_delete(e)
	case .Workspace_Worktree_Remove:
		workspace_worktree_remove(e)
	case .Workspace_Mark:
		workspace_mark(e)
	case .Workspace_Marked_1:
		workspace_marked(e, 1)
	case .Workspace_Marked_2:
		workspace_marked(e, 2)
	case .Workspace_Marked_3:
		workspace_marked(e, 3)
	case .Workspace_Marked_4:
		workspace_marked(e, 4)
	case .Workspace_Marks:
		open_picker(e, .Marks)
	case .Workspace_New:
		open_picker(e, .Projects)
	case .Workspace_Save:
		workspace_save(e)
	case .Workspace_Scratch:
		_ = open_workspace_scratch(e)
	case .Workspace_Search:
		workspace_search(e)
	case .Workspace_Unmark:
		workspace_unmark(e)
	case .Workspace_Window_Down:
		workspace_window(e, .Down)
	case .Workspace_Window_Left:
		workspace_window(e, .Left)
	case .Workspace_Window_Right:
		workspace_window(e, .Right)
	case .Workspace_Window_Up:
		workspace_window(e, .Up)
	case .Rex_Attach:
		rex_attach_open_picker(e)
	case .Rex_New:
		rex_new_session(e)
	}
}

@(private)
destroy_commands_state :: proc(e: ^Editor) {
	allocator := e.model.allocator
	for root in e.marks {
		delete(root, allocator)
	}
	delete(e.marks)
	delete(e.marks_path, allocator)
	for root in e.project_roots {
		delete(root, allocator)
	}
	delete(e.project_roots)
	clear_acp_clients(e)
	delete(e.acp_clients)
	quickfix_clear(e)
	delete(e.quickfix.entries)
	delete(e.quickfix.title, allocator)
	e.marks = nil
	e.marks_path = ""
	e.project_roots = nil
	e.acp_clients = nil
	e.quickfix = {}
}

// Clones `text` into the picker's owned strings and returns the clone.
@(private)
picker_own :: proc(e: ^Editor, text: string) -> string {
	owned := strings.clone(text, e.model.allocator)
	append(&e.picker.owned, owned)
	return owned
}

// `fmt.aprintf` into the picker's owned strings.
@(private)
picker_own_printf :: proc(e: ^Editor, format: string, args: ..any) -> string {
	owned := fmt.aprintf(format, ..args, allocator = e.model.allocator)
	append(&e.picker.owned, owned)
	return owned
}

// Fills `e.picker.items` for the sources owned by the command plugins. Existing sources are filled
// by `open_picker` itself.
@(private)
fill_command_picker_rows :: proc(e: ^Editor, workspace: ^model.Workspace, source: Picker_Source) {
	placeholder := ""
	#partial switch source {
	case .Marks:
		placeholder = "(no marked workspaces)"
		fill_marks_rows(e)
	case .Projects:
		placeholder = "(no projects found)"
		fill_project_rows(e)
	case .Worktrees:
		placeholder = "(no worktrees)"
		fill_worktree_rows(e, workspace)
	case .Search:
		placeholder = "(nothing to search)"
		fill_search_rows(e, workspace)
	case .Close_Buffers:
		placeholder = "(no buffers)"
		for &b in workspace.buffers {
			if buffer_closable(b.kind) {
				append(&e.picker.items, make_buffer_picker_row(e, &b, dirty = true))
			}
		}
	case .Delete_Workspaces:
		placeholder = "(no project workspaces)"
		for &w, i in e.model.window.workspaces {
			if !w.is_default {
				append(
					&e.picker.items,
					Picker_Row{label = w.name, icon = SETI_FOLDER, workspace = i},
				)
			}
		}
	case .Diagnostics:
		placeholder = "(no diagnostics)"
		fill_diagnostic_rows(e)
	case .Quickfix:
		placeholder = "(quickfix list is empty)"
		fill_quickfix_rows(e)
	case .Icon_Fonts:
		placeholder = "(no icon fonts)"
		fill_icon_font_rows(e)
	case .Workspaces:
		// Filled here so a finished project scan can refill the open switcher.
		fill_workspace_switch_rows(e)
	case .Themes:
		placeholder = "(no themes in themes/)"
		fill_theme_rows(e)
	case .Grammars:
		placeholder = "(no languages registered)"
		fill_grammar_rows(e)
	case .Lsp_Install:
		placeholder = "(no language server has an install recipe)"
		fill_lsp_install_rows(e)
	case .Dap_Install:
		placeholder = "(no debug adapter has an install recipe)"
		fill_dap_install_rows(e)
	case .Dap_Configs:
		placeholder = "(no debug configurations)"
		fill_dap_config_rows(e)
	case .Acp_Clients:
		placeholder = "(no ACP clients)"
		fill_acp_client_rows(e)
	case .Acp_Sessions:
		placeholder = "(no ACP sessions)"
		fill_acp_session_rows(e)
	case .Acp_Permission:
		placeholder = "(no pending permission)"
		fill_acp_permission_rows(e)
	case .Acp_Modes:
		placeholder = "(the agent offers no modes)"
		fill_acp_mode_rows(e)
	case .Acp_Models:
		placeholder = "(the agent offers no models)"
		fill_acp_model_rows(e)
	case .Rex_Blocks:
		placeholder = "(no Rex blocks in this workspace)"
		fill_rex_block_rows(e)
	case .Acp_Slash:
		placeholder = "(no matching slash command)"
		fill_acp_slash_rows(e)
	case .Acp_File:
		placeholder = "(no matching files)"
		fill_acp_file_rows(e)
	case .Lsp_Code_Actions:
		placeholder = "(no code actions)"
		fill_lsp_action_rows(e)
	case .Lsp_Symbols:
		placeholder = "(no symbols)"
		fill_lsp_symbol_rows(e)
	case .Bookmarks:
		placeholder = "(no bookmarks)"
		fill_bookmark_rows(e)
	case .Git_Refs:
		placeholder = "(nothing to pick)"
		fill_git_ref_rows(e)
	case:
		return
	}
	if len(e.picker.items) == 0 {
		append(&e.picker.items, Picker_Row{label = placeholder, line = -1, index = -1})
	}
}

// Applies the selected row of a command-plugin picker. The picker is already closed.
@(private)
select_command_picker_row :: proc(e: ^Editor, source: Picker_Source, row: Picker_Row) -> bool {
	if row.divider {
		return true
	}
	if row.index == CREATE_NEW_WORKSPACE_INDEX {
		return begin_workspace_create(e)
	}
	if row.line < 0 {
		return true
	}
	#partial switch source {
	case .Marks, .Projects:
		return len(row.path) > 0 && open_project_workspace(e, row.path)
	case .Search, .Diagnostics:
		return open_location(e, row.path, row.line, row.col)
	case .Close_Buffers:
		return close_buffer_id(e, row.buffer)
	case .Delete_Workspaces:
		return close_workspace(e, row.workspace)
	case .Quickfix:
		return quickfix_jump(e, row.index)
	case .Icon_Fonts:
		if len(row.path) == 0 {
			return true
		}
		clipboard_write(e, row.path)
		log_message(e, strings.concatenate({"icon: copied ", row.label}, context.temp_allocator))
		return true
	case .Dap_Install:
		return len(row.path) > 0 && dap_install_adapter(e, row.path)
	case .Dap_Configs:
		return select_dap_config_row(e, row)
	case .Themes:
		return select_theme_row(e, row)
	case .Acp_Clients:
		return acp_start_client(e, row.index)
	case .Acp_Sessions:
		return acp_load_listed_session(e, row.path)
	case .Acp_Permission:
		return select_acp_permission_row(e, row.index)
	case .Acp_Modes:
		return select_acp_mode_row(e, row.index)
	case .Acp_Models:
		return select_acp_model_row(e, row.index)
	case .Acp_Slash:
		return select_acp_slash_row(e, row.index)
	case .Acp_File:
		return select_acp_file_row(e, row)
	case .Rex_Blocks:
		return select_rex_block_row(e, row)
	case .Lsp_Code_Actions:
		return select_lsp_action_row(e, row.index)
	case .Lsp_Symbols:
		return select_lsp_symbol_row(e, row)
	}
	return false
}

// Rebuilds the open picker's rows after the data behind them changed, keeping query and selection.
@(private)
picker_refill :: proc(e: ^Editor) {
	if !e.picker.open {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	query := strings.clone(e.picker.query, context.temp_allocator)
	selected := e.picker.selected
	clear(&e.picker.items)
	clear(&e.picker.rows)
	for label in e.picker.owned {
		delete(label, e.model.allocator)
	}
	clear(&e.picker.owned)
	fill_command_picker_rows(e, workspace, e.picker.source)
	set_picker_query(e, query)
	e.picker.selected = clamp(selected, 0, max(len(e.picker.rows) - 1, 0))
	ensure_picker_scroll(e)
	sync_picker_cursor(e)
}

// Case-insensitive comparison of two paths after slash normalization.
@(private)
paths_equal :: proc(a, b: string) -> bool {
	na := model.normalize_path(a, context.temp_allocator)
	nb := model.normalize_path(b, context.temp_allocator)
	return strings.equal_fold(na, nb)
}
