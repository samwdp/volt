package user

import "core:fmt"
import "core:strings"
import "sdk"

// Authoring and display helpers for raw `sdk.Key_Chord` values. Key codes match `libs:input`
// (printable runes and KEY_* private-use values). Mod bits: Ctrl=1, Shift=2, Alt=4.

MOD_CTRL :: u32(1)
MOD_SHIFT :: u32(2)
MOD_ALT :: u32(4)

ESCAPE :: u32(0x1b)
BACKSPACE :: u32(0x08)
TAB :: u32(0x09)
ENTER :: u32(0x0d)
DELETE :: u32(0x7f)
LEFT :: u32(0xE000)
RIGHT :: u32(0xE001)
UP :: u32(0xE002)
DOWN :: u32(0xE003)
PAGEUP :: u32(0xE004)
PAGEDOWN :: u32(0xE005)
F1 :: u32(0xE010)
F2 :: u32(0xE011)
F3 :: u32(0xE012)
F4 :: u32(0xE013)
F5 :: u32(0xE014)
F6 :: u32(0xE015)
F7 :: u32(0xE016)
F8 :: u32(0xE017)
F9 :: u32(0xE018)
F10 :: u32(0xE019)
F11 :: u32(0xE01A)
F12 :: u32(0xE01B)

// One raw chord: `kc('n', MOD_CTRL)`, `kc(ESCAPE)`, `kc('g', MOD_SHIFT)`.
kc :: proc "contextless" (key: u32, mods: u32 = 0) -> sdk.Key_Chord {
	return {key = key, mods = mods}
}

// Builds a Key_Binding from raw chords. Example: `kb("picker.commands", .Workspace, .Any, kc('p', MOD_CTRL))`.
kb :: proc "contextless" (
	command: cstring,
	scope: sdk.Keymap_Scope,
	mode: sdk.Vim_Mode,
	chords: ..sdk.Key_Chord,
) -> sdk.Key_Binding {
	out := sdk.Key_Binding {
		command  = command,
		scope    = scope,
		vim_mode = mode,
	}
	n := min(len(chords), sdk.KEY_BINDING_MAX_CHORDS)
	for i in 0 ..< n {
		out.chords[i] = chords[i]
	}
	out.chord_count = u32(n)
	return out
}

// Friendly name for one raw chord (`ctrl+n`, `escape`, `G`). Inverse of the old string convention.
key_name :: proc(chord: sdk.Key_Chord, allocator := context.temp_allocator) -> string {
	parts := make([dynamic]string, allocator)
	if chord.mods & MOD_CTRL != 0 {
		append(&parts, "ctrl")
	}
	if chord.mods & MOD_ALT != 0 {
		append(&parts, "alt")
	}
	shift := chord.mods & MOD_SHIFT != 0
	key := chord.key
	token: string
	switch key {
	case ESCAPE:
		token = "escape"
	case BACKSPACE:
		token = "backspace"
	case TAB:
		token = "tab"
	case ENTER:
		token = "enter"
	case DELETE:
		token = "delete"
	case ' ':
		token = "space"
	case '+':
		token = "plus"
	case LEFT:
		token = "left"
	case RIGHT:
		token = "right"
	case UP:
		token = "up"
	case DOWN:
		token = "down"
	case PAGEUP:
		token = "pageup"
	case PAGEDOWN:
		token = "pagedown"
	case F1 ..= F12:
		token = fmt.tprintf("f%d", int(key - F1) + 1)
	case 'a' ..= 'z':
		if shift {
			token = strings.clone_from_bytes({u8(key - 'a' + 'A')}, allocator)
			shift = false
		} else {
			token = strings.clone_from_bytes({u8(key)}, allocator)
		}
	case 0x21 ..= 0x7e:
		token = strings.clone_from_bytes({u8(key)}, allocator)
	case:
		token = fmt.tprintf("U+%X", key)
	}
	if shift {
		append(&parts, "shift")
	}
	append(&parts, token)
	return strings.join(parts[:], "+", allocator)
}

// Friendly name for a binding's chord sequence (`space g s`, `ctrl+n`).
key_bind_name :: proc(binding: sdk.Key_Binding, allocator := context.temp_allocator) -> string {
	n := int(binding.chord_count)
	if n <= 0 {
		return ""
	}
	parts := make([dynamic]string, 0, n, allocator)
	for i in 0 ..< n {
		append(&parts, key_name(binding.chords[i], allocator))
	}
	return strings.join(parts[:], " ", allocator)
}
