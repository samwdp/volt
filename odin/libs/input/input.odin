// Package input defines the platform-neutral input events the shell feeds to the editor.
package input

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
// Function keys F1..F12 are consecutive private-use runes.
KEY_F1 :: rune(0xE010)
KEY_F12 :: rune(0xE01B)

// A key press. `key` is the rune for printable keys (as reported by the platform, so it may be
// lowercase with .Shift held) or one of the KEY_* named keys.
Chord :: struct {
	key:  rune,
	mods: Modifiers,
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