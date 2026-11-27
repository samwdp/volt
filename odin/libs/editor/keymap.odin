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
	Insert_Newline,
	Insert_Tab,
	Save,
	Picker_Commands,
	Picker_Buffers,
	Picker_Next,
	Picker_Prev,
	Picker_Select,
	Picker_Close,
	Oil_Open_Directory,
	Oil_Open_Entry,
	Oil_Open_Parent,
	Oil_Open_Workspace,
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
	Help_Open,
	Compile_Run,
	Compile_Rerun,
	Rainbow_Parens_Toggle,
	Show_Paren_Toggle,
	Undo_Tree_Open,
}

Modes :: bit_set[Mode]

// Longest chord sequence a binding may declare (`space g s`, `g g`, …).
MAX_CHORD_SEQ :: 8

// One key binding resolved from a Plugin keybinding. `keys[0:n]` is the full chord sequence.
Binding :: struct {
	modes:   Modes,
	scope:   sdk.Keymap_Scope,
	keys:    [MAX_CHORD_SEQ]input.Chord,
	n:       int,
	command: string,
}

// Replaces the keymap with the bindings of the activated Plugin Packages. Specs that do not
// parse are skipped.
install_plugins :: proc(e: ^Editor, registry: ^host.Registry) {
	clear_plugins(e)
	for cmd in registry.commands {
		append(&e.commands, cmd)
	}
	for hb in registry.hook_bindings {
		append(&e.hook_bindings, hb)
	}
	for kb in registry.key_bindings {
		keys, n, ok := parse_binding_keys(kb.chord)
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
			},
		)
	}
}

@(private)
clear_plugins :: proc(e: ^Editor) {
	clear(&e.keymap)
	clear(&e.commands)
	clear(&e.hook_bindings)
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

// Parses "ctrl+s", "escape", "g g", or "space g s" into a chord sequence.
@(private)
parse_binding_keys :: proc(spec: string) -> (keys: [MAX_CHORD_SEQ]input.Chord, n: int, ok: bool) {
	parts := strings.split(spec, " ", context.temp_allocator)
	if len(parts) == 0 || len(parts) > MAX_CHORD_SEQ {
		return {}, 0, false
	}
	for part, i in parts {
		chord := input.parse_chord(part) or_return
		keys[i] = normalize_chord(chord)
	}
	return keys, len(parts), true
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
	// Fallthrough Minor Modes: their own scope wins, other chords reach the Workspace bindings.
	Snippet,
	Multicursor,
}

// True when a binding of `scope` applies under the active Minor Mode.
@(private)
scope_active :: proc(scope: sdk.Keymap_Scope, minor: Minor_Mode) -> bool {
	switch scope {
	case .Global:
		return true
	case .Workspace:
		return minor == .None || minor == .Snippet || minor == .Multicursor
	case .Popup:
		return minor == .Popup
	case .Workspace_Dock:
		return minor == .Workspace_Dock
	case .Acp_Dock:
		return minor == .Acp_Dock
	case .Snippet:
		return minor == .Snippet
	case .Multicursor:
		return minor == .Multicursor
	}
	return false
}

@(private)
binding_active :: proc(binding: Binding, mode: Mode, minor: Minor_Mode) -> bool {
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

// Exact command for the full sequence, preferring fallthrough Minor Mode scopes first.
lookup_sequence :: proc(
	keymap: []Binding,
	mode: Mode,
	minor: Minor_Mode,
	seq: []input.Chord,
) -> (
	string,
	bool,
) {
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
	for binding in keymap {
		if binding_active(binding, mode, minor) &&
		   binding.n == len(seq) &&
		   sequence_matches(binding, seq) {
			return binding.command, true
		}
	}
	return "", false
}

// True when some active binding continues past `seq` (longer match still possible).
sequence_continues :: proc(keymap: []Binding, mode: Mode, minor: Minor_Mode, seq: []input.Chord) -> bool {
	if len(seq) == 0 {
		return false
	}
	for binding in keymap {
		if !binding_active(binding, mode, minor) {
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
