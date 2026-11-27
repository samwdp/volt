// Package pty binds a pseudo-console Owned Process to a terminal Buffer.
// Output is appended as plain text: VT escape sequences and carriage returns are dropped.
package pty

import "libs:buffer"
import "libs:input"
import "libs:model"
import "libs:process"

@(private)
Vt_State :: enum {
	Ground,
	Escape,
	Csi,
	Osc,
	Osc_Escape,
}

Terminal :: struct {
	open:    bool,
	process: process.Owned_Process_Id,
	buffer:  model.Buffer_Id,
	// Escape-sequence parser state; sequences may straddle drained chunks.
	vt:      Vt_State,
}

// Appends any new terminal output onto `text`.
poll :: proc(registry: ^process.Process_Registry, term: ^Terminal, text: ^buffer.Buffer) {
	if !term.open || text == nil {
		return
	}
	chunk, drained := process.drain(registry, term.process, context.temp_allocator)
	if !drained || len(chunk) == 0 {
		return
	}
	plain := make([dynamic]u8, 0, len(chunk), context.temp_allocator)
	for i in 0 ..< len(chunk) {
		if ch := chunk[i]; strip(&term.vt, ch) {
			append(&plain, ch)
		}
	}
	if len(plain) > 0 {
		buffer.insert(text, buffer.length(text), string(plain[:]))
	}
}

// Sends committed text to the terminal.
send_text :: proc(registry: ^process.Process_Registry, term: ^Terminal, text: string) -> bool {
	return term.open && process.write(registry, term.process, text)
}

// Terminal input bytes for a key press. False for keys the terminal leaves to the keymap.
// Printable keys without ctrl/alt report false: their text arrives as a Text event.
chord_bytes :: proc(chord: input.Chord) -> (bytes: string, ok: bool) {
	switch chord.key {
	case input.KEY_ENTER:
		return "\r", true
	case input.KEY_BACKSPACE:
		return "\x7f", true
	case input.KEY_TAB:
		return "\t", true
	case input.KEY_ESCAPE:
		return "\x1b", true
	case input.KEY_DELETE:
		return "\x1b[3~", true
	case input.KEY_UP:
		return "\x1b[A", true
	case input.KEY_DOWN:
		return "\x1b[B", true
	case input.KEY_RIGHT:
		return "\x1b[C", true
	case input.KEY_LEFT:
		return "\x1b[D", true
	}
	if .Ctrl in chord.mods && .Alt not_in chord.mods && chord.key >= 'a' && chord.key <= 'z' {
		i := int(chord.key - 'a')
		return control_bytes[i:i + 1], true
	}
	return "", false
}

@(private)
control_bytes := "\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b\x0c\x0d\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a"

// True when `ch` is plain text to keep.
@(private)
strip :: proc(state: ^Vt_State, ch: u8) -> bool {
	switch state^ {
	case .Ground:
		switch ch {
		case 0x1b:
			state^ = .Escape
			return false
		case '\n', '\t':
			return true
		}
		return ch >= 0x20 && ch != 0x7f
	case .Escape:
		switch ch {
		case '[':
			state^ = .Csi
		case ']':
			state^ = .Osc
		case:
			state^ = .Ground
		}
	case .Csi:
		if ch >= 0x40 && ch <= 0x7e {
			state^ = .Ground
		}
	case .Osc:
		switch ch {
		case 0x07:
			state^ = .Ground
		case 0x1b:
			state^ = .Osc_Escape
		}
	case .Osc_Escape:
		state^ = .Ground
	}
	return false
}
