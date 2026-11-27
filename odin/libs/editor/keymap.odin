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

// One key binding resolved from a Plugin keybinding. `prefix` is the first key of a two-key
// sequence such as `g g` (0 for none).
Binding :: struct {
	modes:   Modes,
	scope:   sdk.Keymap_Scope,
	prefix:  rune,
	key:     rune,
	mods:    input.Modifiers,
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
		prefix, chord, ok := parse_binding_chord(kb.chord)
		if !ok {
			continue
		}
		append(
			&e.keymap,
			Binding {
				modes = modes_of(kb.vim_mode),
				scope = kb.scope,
				prefix = prefix,
				key = chord.key,
				mods = chord.mods,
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

// Parses "ctrl+s", "escape" or a two-key sequence "g g" into prefix and final chord.
@(private)
parse_binding_chord :: proc(spec: string) -> (prefix: rune, chord: input.Chord, ok: bool) {
	parts := strings.split(spec, " ", context.temp_allocator)
	switch len(parts) {
	case 1:
		chord = input.parse_chord(parts[0]) or_return
	case 2:
		first := input.parse_chord(parts[0]) or_return
		first = normalize_chord(first)
		if first.mods != {} {
			return 0, {}, false
		}
		prefix = first.key
		chord = input.parse_chord(parts[1]) or_return
	case:
		return 0, {}, false
	}
	return prefix, normalize_chord(chord), true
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

// Finds the command bound to `chord` in `mode` after `prefix` (0 when no sequence is pending).
lookup :: proc(keymap: []Binding, mode: Mode, minor: Minor_Mode, prefix: rune, chord: input.Chord) -> (string, bool) {
	// A fallthrough Minor Mode claims its own scope before the Workspace bindings.
	if scope, falls_through := fallthrough_scope(minor); falls_through {
		for binding in keymap {
			if binding.scope == scope &&
			   mode in binding.modes &&
			   binding.prefix == prefix &&
			   binding.key == chord.key &&
			   binding.mods == chord.mods {
				return binding.command, true
			}
		}
	}
	for binding in keymap {
		if mode in binding.modes &&
		   scope_active(binding.scope, minor) &&
		   binding.prefix == prefix &&
		   binding.key == chord.key &&
		   binding.mods == chord.mods {
			return binding.command, true
		}
	}
	return "", false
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

// True when `chord` starts a two-key sequence in `mode`.
is_prefix :: proc(keymap: []Binding, mode: Mode, minor: Minor_Mode, chord: input.Chord) -> bool {
	if chord.mods != {} {
		return false
	}
	for binding in keymap {
		if mode in binding.modes && scope_active(binding.scope, minor) && binding.prefix == chord.key {
			return true
		}
	}
	return false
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
