package editor

import "core:reflect"
import "core:strings"
import "libs:host"
import "libs:input"
import "user:sdk"

// Built-in editor operations. Plugin Packages name them from `Editor_Action` actions
// (snake_case, e.g. `move_left`) and bind chords to the commands that run them.
Action :: enum {
	Move_Left,
	Move_Right,
	Move_Up,
	Move_Down,
	Line_Start,
	// `^`: the first non-blank of the line. A separate action (not a flag on Line_Start) so
	// `0` and `^` stay distinct commands that keymaps and operators (`d^`, `c^`) name directly.
	Line_First_Non_Blank,
	Line_End,
	Word_Next,
	Word_Prev,
	Word_End,
	Buffer_Top,
	Buffer_Bottom,
	Insert_Before,
	Insert_After,
	Insert_Line_Start,
	Insert_Line_End,
	Open_Below,
	Delete_Char,
	Undo,
	Visual_Enter,
	Normal_Enter,
	Visual_Delete,
	Insert_Backspace,
	Insert_Delete,
	Insert_Newline,
	Insert_Tab,
	Save,
	Picker_Commands,
	Picker_Buffers,
	Picker_Next,
	Picker_Prev,
	Picker_Select,
	Picker_Close,
	// Popup Minor Mode: cycle hosted Popup buffers (picker rows when a picker is open).
	Popup_Next,
	Popup_Previous,
	Oil_Open_Directory,
	Oil_Open_Entry,
	Oil_Open_Parent,
	Oil_Open_Workspace,
	Oil_Git_Worktree,
	Oil_Toggle_Hidden,
	Oil_Cycle_Sort,
	Oil_Toggle_Trash,
	Oil_Open_External,
	Oil_Preview,
	Oil_Open_Vertical_Split,
	Oil_Open_Horizontal_Split,
	Oil_Refresh,
	Oil_Show_Help,
	Workspace_Next,
	Workspace_Previous,
	Workspace_Switch,
	Workspace_Close,
	Workspace_List_Files,
	Dock_Toggle,
	Dock_Focus,
	Dock_Leave,
	Dock_Next,
	Dock_Previous,
	Acp_Dock_Focus,
	Acp_Dock_Leave,
	Acp_Dock_Next,
	Acp_Dock_Previous,
	Acp_Subagent_Next,
	Acp_Subagent_Previous,
	Acp_Subagent_Toggle,
	Snippet_Accept,
	Snippet_Next,
	Snippet_Previous,
	Snippet_Cancel,
	Multicursor_Add_Next,
	Multicursor_Add_Previous,
	Multicursor_Select_All,
	Multicursor_Clear,
	Pane_Split_Horizontal,
	Pane_Split_Vertical,
	Pane_Close,
	Pane_Switch,
	Pane_Focus_Next,
	Pane_Golden_Ratio_Toggle,
	Ui_Ligatures_Toggle,
	Ui_Fps_Toggle,
	Help_Open,
	Compile_Run,
	Compile_Rerun,
	Rainbow_Parens_Toggle,
	Show_Paren_Toggle,
	Markdown_Pretty_Toggle,
	Undo_Tree_Open,
	Image_Zoom_In,
	Image_Zoom_Out,
	Image_Zoom_Reset,
	Image_Toggle_Mode,
	Pdf_Open_External,
	Pdf_Next_Page,
	Pdf_Previous_Page,
	// Vim editing (handled in vim_ops.odin).
	Vim_Noop,
	Open_Above,
	Redo,
	Delete_Char_Before,
	Delete_Line_End,
	Change_Line_End,
	Substitute_Char,
	Substitute_Line,
	Yank_Line,
	Put_After,
	Put_Before,
	Enter_Visual_Line,
	Enter_Visual_Block,
	Enter_Replace_Mode,
	Replace_Char,
	Toggle_Case,
	Big_Word_Next,
	Big_Word_Prev,
	Big_Word_End,
	Paragraph_Forward,
	Paragraph_Backward,
	Sentence_Forward,
	Sentence_Backward,
	Match_Pair,
	Scroll_Page_Down,
	Scroll_Page_Up,
	Scroll_Half_Down,
	Scroll_Half_Up,
	Scroll_Line_Up,
	Screen_Top,
	Screen_Middle,
	Screen_Bottom,
	Start_Find_Forward,
	Start_Find_Backward,
	Start_Till_Forward,
	Start_Till_Backward,
	Repeat_Find_Next,
	Repeat_Find_Previous,
	Set_Mark,
	Goto_Mark,
	Goto_Mark_Line,
	Start_Search_Forward,
	Start_Search_Backward,
	Search_Word_Forward,
	Search_Word_Backward,
	Repeat_Search_Next,
	Repeat_Search_Previous,
	Start_Delete_Operator,
	Start_Change_Operator,
	Start_Yank_Operator,
	Start_Format_Operator,
	Start_Lowercase_Operator,
	Start_Uppercase_Operator,
	Start_Toggle_Case_Operator,
	Word_End_Backward,
	Word_End_Backward_Big,
	Visual_Reselect,
	Quit,
	Picker_Keybindings,
	Visual_Yank,
	Visual_Change,
	Visual_Put_After,
	Visual_Put_Before,
	Visual_Swap_Anchor,
	Visual_Indent,
	Visual_Outdent,
	Visual_Lowercase,
	Visual_Uppercase,
	Visual_Toggle_Case,
	Visual_Join,
	Visual_Format,
	Visual_Replace_Char,
	Visual_Block_Insert,
	Visual_Block_Append,
	Visual_Move_Down,
	Visual_Move_Up,
	Visual_Toggle_Comment,
	Start_Inner_Object,
	Start_Around_Object,
	Macro_Record,
	Repeat_Change,
	Select_Register,
	Paste_Clipboard,
	Acp_Send,
	Toggle_Line_Comment,
	Lsp_Rename,
	Lsp_Format,
	Lsp_Code_Actions,
	Lsp_Document_Symbols,
	Lsp_Workspace_Symbols,
	Lsp_Stop,
	Syntax_Install_Grammar,
	Syntax_Grammars,
	Syntax_Update_Grammars,
	Debug_Continue,
	Debug_Stop,
	Debug_Toggle_Breakpoint,
	Debug_Step_Over,
	Debug_Step_In,
	Debug_Step_Out,
	Debug_View,
	Debug_Pause,
	Debug_Restart,
	Debug_Start_Last,
	Debug_Start_Recent,
	Debug_Start_Picker,
	Debug_Log,
	Debug_Breakpoints,
	Debug_Locals,
	Debug_Repl,
	Debug_Delete_Breakpoint,
	Debug_Expressions_Add,
	Debug_Expressions_Remove,
	Debug_Eval,
	Debug_Eval_At_Point,
	Debug_Switch_Thread,
	Debug_Switch_Stack_Frame,
	Debug_Breakpoint_Condition,
	Debug_Breakpoint_Hit_Condition,
	Debug_Breakpoint_Log_Message,
	Debug_Toggle_Variable,
	Debug_Goto_Breakpoint,
	Debug_Attach,
	Debug_Start_Codelldb,
	Debug_Start_Gdb,
	Debug_Start_Sharpdbg,
	Debug_Start_Debugpy,
	Debug_Start_Netcoredbg,
	Debug_Start_Lldb,
	Lsp_Restart,
	Lsp_Log,
	Acp_Cancel,
	Macro_Playback,
	Center_Current_Line,
	Current_Line_Top,
	Current_Line_Bottom,
	Command_Line,
	// Commands that used to be vim package stubs (handled in commands.odin).
	Acp_Dock_Toggle,
	Acp_New_Session,
	Acp_Pick_Client,
	Acp_Pick_Session,
	Browser_Open,
	Browser_Open_Buffer,
	Browser_Url,
	Browser_Navigate,
	Browser_Back,
	Browser_Forward,
	Browser_Reload,
	Browser_Focus,
	Browser_Bookmark_Add,
	Browser_Focus_Input,
	Browser_Dock_Toggle,
	Browser_Dock_Focus,
	Browser_Dock_Leave,
	Browser_Dock_Next,
	Browser_Dock_Previous,
	Browser_Dock_Open,
	Browser_Dock_Close,
	Buffer_Close,
	Buffer_Close_Picker,
	Toggle_Line_Wrap,
	Hover_Toggle,
	Hover_Focus,
	Hover_Next,
	Hover_Previous,
	Lsp_Definition,
	Lsp_Diagnostics,
	Lsp_Implementation,
	Lsp_References,
	Lsp_Start,
	Lsp_Install_Server,
	Lsp_Install_Picker,
	Dap_Install_Server,
	Picker_Open_Icon_Fonts,
	Picker_Open_Themes,
	Theme_Reload,
	Popup_Toggle,
	Quickfix_Next,
	Quickfix_Open,
	Quickfix_Previous,
	Quickfix_Toggle_Mark,
	Workspace_Dashboard,
	Workspace_Clone,
	Workspace_Delete,
	Workspace_Worktree_Remove,
	Workspace_Mark,
	Workspace_Marked_1,
	Workspace_Marked_2,
	Workspace_Marked_3,
	Workspace_Marked_4,
	Workspace_Marks,
	Workspace_New,
	Workspace_Save,
	Workspace_Scratch,
	Workspace_Search,
	Workspace_Unmark,
	Workspace_Window_Down,
	Workspace_Window_Left,
	Workspace_Window_Right,
	Workspace_Window_Up,
	// Overlay and plugin commands (handled in overlays.odin / acp.odin).
	Autocomplete_Trigger,
	Autocomplete_Next,
	Autocomplete_Previous,
	Autocomplete_Accept,
	Autocomplete_Cancel,
	Autocomplete_Docs,
	Acp_Disconnect,
	Acp_Focus_Input,
	Acp_Subagent_Toggle_Overlay,
	Acp_Section_Next,
	Acp_Section_Previous,
	Acp_Permission_Approve,
	Acp_Permission_Deny,
	Acp_Cycle_Mode,
	Acp_Pick_Mode,
	Acp_Pick_Model,
	Acp_Complete_Slash,
	// NuGet package manager (dotnet.odin).
	Dotnet_Open,
	Dotnet_Refresh,
	Dotnet_Search,
	Dotnet_Add,
	Dotnet_Update,
	Dotnet_Delete,
	Dotnet_Activate,
	// Issue board (issues.odin).
	Issues_Open_Board,
	Issues_Create,
	Issues_Scan,
	Issues_Activate_Line,
	Issues_Capture_Focused,
	Issues_Place,
	Issues_Jump_Refs,
	Issues_Open_From_Ref,
	// SQLite client (db.odin) — sqlite3 CLI MVP.
	Db_Connect,
	Db_Open_Query,
	Db_Execute,
	Db_Tables,
	// Rex terminal plugin (workspace-scoped session).
	Rex_Attach,
	Rex_New,
}

Modes :: bit_set[Mode]

// Longest chord sequence a binding may declare (`space g s`, `g g`, …).
MAX_CHORD_SEQ :: sdk.KEY_BINDING_MAX_CHORDS

// One key binding resolved from a Plugin keybinding. `keys[0:n]` is the full chord sequence.
Binding :: struct {
	modes:   Modes,
	scope:   sdk.Keymap_Scope,
	keys:    [MAX_CHORD_SEQ]input.Chord,
	n:       int,
	command: string,
	// Declaring package: a `.Plugin_Buffer` binding applies only in Buffers it owns.
	package_name: string,
}

// Replaces the keymap with the bindings of the activated Plugin Packages. Empty chord
// sequences are skipped.
install_plugins :: proc(e: ^Editor, registry: ^host.Registry) {
	clear_plugins(e)
	for cmd in registry.commands {
		append(&e.commands, cmd)
	}
	for hb in registry.hook_bindings {
		append(&e.hook_bindings, hb)
	}
	for source in registry.completion_sources {
		append(&e.completion_sources, source)
	}
	for kb in registry.key_bindings {
		keys, n, ok := chords_from_abi(kb.chords, kb.chord_count)
		if !ok {
			continue
		}
		append(
			&e.keymap,
			Binding {
				modes = modes_of(kb.vim_mode),
				scope = kb.scope,
				keys = keys,
				n = n,
				command = kb.command,
				package_name = kb.package_name,
			},
		)
	}
}

// Overlay rows and the keymap view User Library memory: drop them before a reload unmaps it.
@(private)
clear_plugins :: proc(e: ^Editor) {
	autocomplete_close(e)
	hover_close(e)
	clear(&e.keymap)
	clear(&e.commands)
	clear(&e.hook_bindings)
	clear(&e.completion_sources)
}

@(private)
modes_of :: proc(vim_mode: sdk.Vim_Mode) -> Modes {
	switch vim_mode {
	case .Any:
		return {.Normal, .Insert, .Visual}
	case .Normal:
		return {.Normal}
	case .Insert:
		return {.Insert}
	case .Visual:
		return {.Visual}
	}
	return {}
}

// Converts ABI key chords into editor chords. False when the sequence is empty or too long.
@(private)
chords_from_abi :: proc(
	raw: [sdk.KEY_BINDING_MAX_CHORDS]sdk.Key_Chord,
	count: u32,
) -> (
	keys: [MAX_CHORD_SEQ]input.Chord,
	n: int,
	ok: bool,
) {
	if count == 0 || int(count) > MAX_CHORD_SEQ {
		return {}, 0, false
	}
	for i in 0 ..< int(count) {
		mods: input.Modifiers
		if raw[i].mods & 1 != 0 {
			mods += {.Ctrl}
		}
		if raw[i].mods & 2 != 0 {
			mods += {.Shift}
		}
		if raw[i].mods & 4 != 0 {
			mods += {.Alt}
		}
		keys[i] = normalize_chord(input.Chord{key = rune(raw[i].key), mods = mods})
	}
	return keys, int(count), true
}

// Resolves the Plugin action name `name` (any case) to a built-in editor Action.
action_from_name :: proc(name: string) -> (Action, bool) {
	for value in Action {
		if strings.equal_fold(reflect.enum_string(value), name) {
			return value, true
		}
	}
	return {}, false
}

// The Minor Mode that currently claims chords ahead of the Workspace bindings.
Minor_Mode :: enum {
	None,
	Popup,
	Workspace_Dock,
	Acp_Dock,
	Browser_Dock,
	// Fallthrough Minor Modes: their own scope wins, other chords reach the Workspace bindings.
	Snippet,
	Multicursor,
	Oil,
}

// True when a binding of `scope` applies under the active Minor Mode.
@(private)
scope_active :: proc(scope: sdk.Keymap_Scope, minor: Minor_Mode) -> bool {
	switch scope {
	case .Global:
		return true
	case .Workspace:
		// Popup overlays prefer their own chords (Escape, ctrl+n) but Workspace vim still runs
		// underneath — Rust stacks Popup + Workspace scopes the same way.
		return minor == .None ||
			minor == .Snippet ||
			minor == .Multicursor ||
			minor == .Oil ||
			minor == .Popup
	case .Popup:
		return minor == .Popup
	case .Workspace_Dock:
		return minor == .Workspace_Dock
	case .Acp_Dock:
		return minor == .Acp_Dock
	case .Browser_Dock:
		return minor == .Browser_Dock
	case .Snippet:
		return minor == .Snippet
	case .Multicursor:
		return minor == .Multicursor
	case .Oil:
		return minor == .Oil
	case .Autocomplete:
		// Resolved by `autocomplete_binding` while the overlay is open, never by the minor-mode lookup.
		return false
	case .Hover:
		// Resolved by `hover_binding` while the overlay is open, never by the minor-mode lookup.
		return false
	case .Plugin_Buffer:
		// Also needs the focused Buffer's owner: see `binding_active`.
		return scope_active(.Workspace, minor)
	}
	return false
}

// `owner` is the package owning the focused Buffer (empty for editor-owned Buffers).
@(private)
binding_active :: proc(binding: Binding, mode: Mode, minor: Minor_Mode, owner: string) -> bool {
	if binding.scope == .Plugin_Buffer && (owner == "" || binding.package_name != owner) {
		return false
	}
	return mode in binding.modes && scope_active(binding.scope, minor)
}

@(private)
chords_equal :: proc(a, b: input.Chord) -> bool {
	return a.key == b.key && a.mods == b.mods
}

@(private)
sequence_matches :: proc(binding: Binding, seq: []input.Chord) -> bool {
	if binding.n < len(seq) {
		return false
	}
	for chord, i in seq {
		if !chords_equal(binding.keys[i], chord) {
			return false
		}
	}
	return true
}

// Exact command for the full sequence.
// Prefer the active Minor Mode's own scope (Popup/Dock/…) over Global, so e.g. Escape
// closes a picker instead of running a Global `vim.enter-normal` binding.
lookup_sequence :: proc(
	keymap: []Binding,
	mode: Mode,
	minor: Minor_Mode,
	seq: []input.Chord,
	owner := "",
) -> (
	string,
	bool,
) {
	if owner != "" {
		for binding in keymap {
			if binding.scope == .Plugin_Buffer &&
			   binding_active(binding, mode, minor, owner) &&
			   binding.n == len(seq) &&
			   sequence_matches(binding, seq) {
				return binding.command, true
			}
		}
	}
	if scope, falls_through := fallthrough_scope(minor); falls_through {
		for binding in keymap {
			if binding.scope == scope &&
			   mode in binding.modes &&
			   binding.n == len(seq) &&
			   sequence_matches(binding, seq) {
				return binding.command, true
			}
		}
	}
	if preferred, ok := preferred_scope(minor); ok {
		for binding in keymap {
			if binding.scope == preferred &&
			   mode in binding.modes &&
			   binding.n == len(seq) &&
			   sequence_matches(binding, seq) {
				return binding.command, true
			}
		}
	}
	for binding in keymap {
		if binding_active(binding, mode, minor, owner) &&
		   binding.n == len(seq) &&
		   sequence_matches(binding, seq) {
			return binding.command, true
		}
	}
	return "", false
}

@(private)
preferred_scope :: proc(minor: Minor_Mode) -> (sdk.Keymap_Scope, bool) {
	#partial switch minor {
	case .Popup:
		return .Popup, true
	case .Workspace_Dock:
		return .Workspace_Dock, true
	case .Acp_Dock:
		return .Acp_Dock, true
	case .Browser_Dock:
		return .Browser_Dock, true
	}
	return {}, false
}

// True when some active binding continues past `seq` (longer match still possible).
sequence_continues :: proc(keymap: []Binding, mode: Mode, minor: Minor_Mode, seq: []input.Chord, owner := "") -> bool {
	if len(seq) == 0 {
		return false
	}
	for binding in keymap {
		if !binding_active(binding, mode, minor, owner) {
			continue
		}
		if binding.n > len(seq) && sequence_matches(binding, seq) {
			return true
		}
	}
	return false
}

// The scope a fallthrough Minor Mode claims ahead of the Workspace bindings.
@(private)
fallthrough_scope :: proc(minor: Minor_Mode) -> (sdk.Keymap_Scope, bool) {
	#partial switch minor {
	case .Snippet:
		return .Snippet, true
	case .Multicursor:
		return .Multicursor, true
	case .Oil:
		return .Oil, true
	}
	return {}, false
}

// Folds Shift into printable keys so bindings can name `G` or `$` directly, whether the platform
// reported `g`+Shift or an already-shifted keycode.
normalize_chord :: proc(chord: input.Chord) -> input.Chord {
	c := chord
	if c.key < 0x21 || c.key > 0x7e || .Shift not_in c.mods {
		return c
	}
	if c.key >= 'a' && c.key <= 'z' {
		c.key -= 'a' - 'A'
	}
	c.mods -= {.Shift}
	return c
}

// Picker rows for every key binding: chord, command and where it applies (F7).
@(private)
fill_keybinding_rows :: proc(e: ^Editor) {
	for &b in e.keymap {
		modes := "any"
		switch {
		case b.modes == {.Normal}:
			modes = "normal"
		case b.modes == {.Insert}:
			modes = "insert"
		case b.modes == {.Visual}:
			modes = "visual"
		}
		scope := strings.to_lower(reflect.enum_string(b.scope), context.temp_allocator)
		label := picker_own_printf(e, "%-16s %-36s %s, %s", chord_sequence_prompt(b.keys[:b.n]), b.command, modes, scope)
		append(&e.picker.items, Picker_Row{label = label, command = b.command})
	}
}
