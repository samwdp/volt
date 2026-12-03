// Package input defines the platform-neutral input events the shell feeds to the editor.
package input

import "core:fmt"
import "core:strconv"
import "core:strings"

Modifier :: enum {
	Ctrl,
	Shift,
	Alt,
}

Modifiers :: bit_set[Modifier]

// Committed text (typing, IME commit, paste-as-text). UTF-8; owned by the event.
Text :: struct {
	text: string,
}

KEY_BACKSPACE :: rune(0x08)
KEY_TAB :: rune(0x09)
KEY_ENTER :: rune(0x0d)
KEY_ESCAPE :: rune(0x1b)
KEY_DELETE :: rune(0x7f)
// Arrow keys use private-use runes so they never collide with printable keys.
KEY_LEFT :: rune(0xE000)
KEY_RIGHT :: rune(0xE001)
KEY_UP :: rune(0xE002)
KEY_DOWN :: rune(0xE003)
KEY_PAGEUP :: rune(0xE004)
KEY_PAGEDOWN :: rune(0xE005)
// Function keys F1..F12 are consecutive private-use runes.
KEY_F1 :: rune(0xE010)
KEY_F12 :: rune(0xE01B)

// A key press. `key` is the rune for printable keys (as reported by the platform, so it may be
// lowercase with .Shift held) or one of the KEY_* named keys.
Chord :: struct {
	key:  rune,
	mods: Modifiers,
}

// A mouse event in window pixels. Kept apart from `Event`: only the app, which knows the layout,
// can resolve it, so it never reaches the editor's key handling.
Mouse_Kind :: enum {
	Down,
	Up,
	Move,
	Wheel,
}

Mouse_Button :: enum {
	Left,
	Middle,
	Right,
}

Mouse :: struct {
	kind:   Mouse_Kind,
	x, y:   f32,
	button: Mouse_Button,
	// Consecutive clicks at one spot (2: double-click) for .Down.
	clicks: int,
	// Wheel steps for .Wheel, positive away from the user (scroll up); fractional on touchpads.
	wheel:  f32,
	mods:   Modifiers,
}

Event :: union {
	Text,
	Chord,
}

destroy_event :: proc(event: ^Event, allocator := context.allocator) {
	if text, is_text := event.(Text); is_text {
		delete(text.text, allocator)
	}
	event^ = nil
}

destroy_events :: proc(events: ^[dynamic]Event, allocator := context.allocator) {
	for &event in events {
		destroy_event(&event, allocator)
	}
	clear(events)
}

// Parses a chord spec such as "ctrl+z", "escape", "G" or "shift+4". Uppercase letters become the
// lowercase key with Shift held, like a real keyboard reports them.
parse_chord :: proc(spec: string) -> (chord: Chord, ok: bool) {
	if spec == "+" {
		return Chord{key = '+'}, true
	}
	if strings.has_suffix(spec, "++") {
		chord = parse_chord(strings.concatenate({spec[:len(spec) - 1], "plus"}, context.temp_allocator)) or_return
		return chord, true
	}
	parts := strings.split(spec, "+", context.temp_allocator)
	if len(parts) == 0 {
		return {}, false
	}
	for part in parts[:len(parts) - 1] {
		switch part {
		case "ctrl":
			chord.mods += {.Ctrl}
		case "shift":
			chord.mods += {.Shift}
		case "alt":
			chord.mods += {.Alt}
		case:
			return {}, false
		}
	}
	last := parts[len(parts) - 1]
	switch last {
	case "escape", "esc":
		chord.key = KEY_ESCAPE
		return chord, true
	case "backspace":
		chord.key = KEY_BACKSPACE
		return chord, true
	case "enter", "return":
		chord.key = KEY_ENTER
		return chord, true
	case "tab":
		chord.key = KEY_TAB
		return chord, true
	case "delete":
		chord.key = KEY_DELETE
		return chord, true
	case "space":
		chord.key = ' '
		return chord, true
	case "plus":
		chord.key = '+'
		return chord, true
	case "left":
		chord.key = KEY_LEFT
		return chord, true
	case "right":
		chord.key = KEY_RIGHT
		return chord, true
	case "up":
		chord.key = KEY_UP
		return chord, true
	case "down":
		chord.key = KEY_DOWN
		return chord, true
	case "pageup", "page-up":
		chord.key = KEY_PAGEUP
		return chord, true
	case "pagedown", "page-down":
		chord.key = KEY_PAGEDOWN
		return chord, true
	case "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12":
		number, _ := strconv.parse_int(last[1:])
		chord.key = KEY_F1 + rune(number - 1)
		return chord, true
	}
	if len(last) != 1 || last[0] < 0x20 || last[0] > 0x7e {
		return {}, false
	}
	chord.key = rune(last[0])
	if chord.key >= 'A' && chord.key <= 'Z' {
		chord.key += 'a' - 'A'
		chord.mods += {.Shift}
	}
	return chord, true
}

// Formats a chord as a parse_chord spec (`ctrl+n`, `escape`, `G`).
format_chord :: proc(chord: Chord, allocator := context.temp_allocator) -> string {
	parts := make([dynamic]string, allocator)
	if .Ctrl in chord.mods {
		append(&parts, "ctrl")
	}
	if .Alt in chord.mods {
		append(&parts, "alt")
	}
	shift := .Shift in chord.mods
	token: string
	switch chord.key {
	case KEY_ESCAPE:
		token = "escape"
	case KEY_BACKSPACE:
		token = "backspace"
	case KEY_TAB:
		token = "tab"
	case KEY_ENTER:
		token = "enter"
	case KEY_DELETE:
		token = "delete"
	case ' ':
		token = "space"
	case '+':
		token = "plus"
	case KEY_LEFT:
		token = "left"
	case KEY_RIGHT:
		token = "right"
	case KEY_UP:
		token = "up"
	case KEY_DOWN:
		token = "down"
	case KEY_PAGEUP:
		token = "pageup"
	case KEY_PAGEDOWN:
		token = "pagedown"
	case KEY_F1 ..= KEY_F12:
		token = fmt.tprintf("f%d", int(chord.key - KEY_F1) + 1)
	case 'a' ..= 'z':
		if shift {
			token = strings.clone_from_bytes({u8(chord.key - 'a' + 'A')}, allocator)
			shift = false
		} else {
			token = strings.clone_from_bytes({u8(chord.key)}, allocator)
		}
	case 0x21 ..= 0x7e:
		token = strings.clone_from_bytes({u8(chord.key)}, allocator)
	case:
		token = fmt.tprintf("U+%X", u32(chord.key))
	}
	if shift {
		append(&parts, "shift")
	}
	append(&parts, token)
	return strings.join(parts[:], "+", allocator)
}

// Formats a chord sequence (`space g s`).
format_chord_sequence :: proc(chords: []Chord, allocator := context.temp_allocator) -> string {
	if len(chords) == 0 {
		return ""
	}
	parts := make([dynamic]string, 0, len(chords), allocator)
	for chord in chords {
		append(&parts, format_chord(chord, allocator))
	}
	return strings.join(parts[:], " ", allocator)
}