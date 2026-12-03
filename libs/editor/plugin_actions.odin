package editor

import "libs:buffer"

// Editor actions of the remaining Builtin Plugins (snippets, multicursor, pane, help, compile,
// rainbow_parens, show_paren, markdown_pretty, undotree). `apply` forwards them here.
@(private)
apply_plugin_action :: proc(e: ^Editor, b: ^buffer.Buffer, action: Action) {
	#partial switch action {
	case .Snippet_Accept:
		snippet_accept_first(e)
	case .Snippet_Next:
		snippet_next(e, b)
	case .Snippet_Previous:
		snippet_previous(e, b)
	case .Snippet_Cancel:
		snippet_leave(e)
	case .Multicursor_Add_Next:
		multicursor_add_next(e, b)
	case .Multicursor_Add_Previous:
		multicursor_add_previous(e, b)
	case .Multicursor_Select_All:
		multicursor_select_all(e, b)
	case .Multicursor_Clear:
		multicursor_clear(e)
	case .Pane_Split_Horizontal:
		pane_split(e, .Horizontal)
	case .Pane_Split_Vertical:
		pane_split(e, .Vertical)
	case .Pane_Close:
		pane_close(e)
	case .Pane_Focus_Next:
		pane_focus_next(e)
	case .Pane_Switch:
		pane_switch(e)
	case .Pane_Golden_Ratio_Toggle:
		golden_ratio_panes_toggle(e)
	case .Ui_Ligatures_Toggle:
		ligatures_toggle(e)
	case .Ui_Fps_Toggle:
		fps_overlay_toggle(e)
	case .Help_Open:
		open_help(e)
	case .Compile_Run:
		compile_run(e)
	case .Compile_Rerun:
		compile_rerun(e)
	case .Rainbow_Parens_Toggle:
		rainbow_parens_toggle(e)
	case .Show_Paren_Toggle:
		show_paren_toggle(e)
	case .Markdown_Pretty_Toggle:
		markdown_pretty_toggle(e)
	case .Undo_Tree_Open:
		open_picker(e, .Undo_Tree)
	case .Image_Zoom_In:
		_ = image_zoom_in(e)
	case .Image_Zoom_Out:
		_ = image_zoom_out(e)
	case .Image_Zoom_Reset:
		_ = image_zoom_reset(e)
	case .Image_Toggle_Mode:
		_ = image_toggle_mode(e)
	case .Pdf_Open_External:
		_ = pdf_open_external(e)
	case .Pdf_Next_Page:
		_ = pdf_next_page(e)
	case .Pdf_Previous_Page:
		_ = pdf_previous_page(e)
	}
}
