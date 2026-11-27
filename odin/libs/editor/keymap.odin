package editor

import "libs:input"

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
}

Modes :: bit_set[Mode]

// One key binding. `prefix` is the first key of a two-key sequence such as `gg` (0 for none).
Binding :: struct {
	modes:  Modes,
	prefix: rune,
	key:    rune,
	mods:   input.Modifiers,
	action: Action,
}

@(private = "file")
MOTION :: Modes{.Normal, .Visual}
@(private = "file")
ARROWS :: Modes{.Normal, .Visual, .Insert}

@(rodata)
DEFAULT_KEYMAP := [?]Binding {
	{modes = MOTION, key = 'h', action = .Move_Left},
	{modes = MOTION, key = 'l', action = .Move_Right},
	{modes = MOTION, key = 'k', action = .Move_Up},
	{modes = MOTION, key = 'j', action = .Move_Down},
	{modes = ARROWS, key = input.KEY_LEFT, action = .Move_Left},
	{modes = ARROWS, key = input.KEY_RIGHT, action = .Move_Right},
	{modes = ARROWS, key = input.KEY_UP, action = .Move_Up},
	{modes = ARROWS, key = input.KEY_DOWN, action = .Move_Down},
	{modes = MOTION, key = '0', action = .Line_Start},
	{modes = MOTION, key = '$', action = .Line_End},
	{modes = MOTION, key = 'w', action = .Word_Next},
	{modes = MOTION, key = 'b', action = .Word_Prev},
	{modes = MOTION, key = 'e', action = .Word_End},
	{modes = MOTION, prefix = 'g', key = 'g', action = .Buffer_Top},
	{modes = MOTION, key = 'G', action = .Buffer_Bottom},
	{modes = {.Normal}, key = 'i', action = .Insert_Before},
	{modes = {.Normal}, key = 'a', action = .Insert_After},
	{modes = {.Normal}, key = 'I', action = .Insert_Line_Start},
	{modes = {.Normal}, key = 'A', action = .Insert_Line_End},
	{modes = {.Normal}, key = 'o', action = .Open_Below},
	{modes = {.Normal}, key = 'x', action = .Delete_Char},
	{modes = {.Normal}, key = 'u', action = .Undo},
	{modes = {.Normal}, key = 'v', action = .Visual_Enter},
	{modes = {.Visual}, key = 'v', action = .Normal_Enter},
	{modes = {.Visual, .Insert}, key = input.KEY_ESCAPE, action = .Normal_Enter},
	{modes = {.Visual}, key = 'd', action = .Visual_Delete},
	{modes = {.Visual}, key = 'x', action = .Visual_Delete},
	{modes = {.Insert}, key = input.KEY_BACKSPACE, action = .Insert_Backspace},
	{modes = {.Insert}, key = input.KEY_ENTER, action = .Insert_Newline},
	{modes = {.Insert}, key = input.KEY_TAB, action = .Insert_Tab},
}

// Finds the binding for `chord` in `mode` after `prefix` (0 when no sequence is pending).
lookup :: proc(keymap: []Binding, mode: Mode, prefix: rune, chord: input.Chord) -> (Action, bool) {
	for binding in keymap {
		if mode in binding.modes &&
		   binding.prefix == prefix &&
		   binding.key == chord.key &&
		   binding.mods == chord.mods {
			return binding.action, true
		}
	}
	return {}, false
}

// True when `chord` starts a two-key sequence in `mode`.
is_prefix :: proc(keymap: []Binding, mode: Mode, chord: input.Chord) -> bool {
	if chord.mods != {} {
		return false
	}
	for binding in keymap {
		if mode in binding.modes && binding.prefix == chord.key {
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
