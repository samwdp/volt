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

// A key press. `key` is the lowercase rune for printable keys or a control rune such as '\b'.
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
