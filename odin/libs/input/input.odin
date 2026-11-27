// Package input defines the platform-neutral input events the shell feeds to the editor.
package input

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
